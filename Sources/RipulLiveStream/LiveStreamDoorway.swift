import Darwin
import Foundation

/// One of the system's own ports, in front of one of Network.framework's on
/// this device: whoever comes from outside meets the system's TCP, and their
/// bytes are passed on as they are. What crosses is the session's TLS, which
/// starts and ends beyond this; nothing here can read it.
///
/// Network.framework does TCP inside the program, and on a network that loses
/// packets it recovers badly. From a Mac to an iPhone 12 that lost 1% of them,
/// 40 ms there and back (24 December 2026), it sent 40% of its bytes again and
/// carried 0.3 Mbit/s: a screen showed no picture after the first. The
/// system's TCP carried 14 to 19, and the same screen ran at 29 pictures a
/// second, 43 ms old.
final class LiveStreamDoorway: @unchecked Sendable {
    /// What has been written and has not gone out, at most: the rest waits with the sender, which
    /// counts it, and sends no picture into a queue.
    private static let mostUnsent: Int32 = 16_384
    /// How long the other direction may go on once one has ended: a goodbye still crosses.
    private static let lingering: TimeInterval = 3

    let port: UInt16
    private let most: Int
    private let listening: Int32
    private let queue = DispatchQueue(label: "io.ripul.livestream.doorway")
    private var source: DispatchSourceRead?
    private var passages = 0

    /// A port on every interface, of either family; nil when the system has none to give. Nobody is
    /// let in before `open`, and no more than `most` at once.
    init?(most: Int) {
        let made = socket(AF_INET6, SOCK_STREAM, 0)
        guard made >= 0 else { return nil }
        var off: Int32 = 0
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                setsockopt(made, IPPROTO_IPV6, IPV6_V6ONLY, &off, 4) == 0 && bind(made, $0, length) == 0
                    && listen(made, 16) == 0 && getsockname(made, $0, &length) == 0
            }
        }
        guard bound, fcntl(made, F_SETFL, O_NONBLOCK) == 0 else {
            Darwin.close(made)
            return nil
        }
        listening = made
        port = UInt16(bigEndian: address.sin6_port)
        self.most = most
    }

    /// Lets people in, to `inner` on this device.
    func open(to inner: UInt16) {
        let source = DispatchSource.makeReadSource(fileDescriptor: listening, queue: queue)
        source.setEventHandler { [weak self] in self?.admit(to: inner) }
        source.setCancelHandler { [listening] in Darwin.close(listening) }
        queue.sync { self.source = source }
        source.resume()
    }

    /// Nobody else comes in. Those who have go on until either end closes.
    func close() {
        queue.async {
            if let source = self.source { source.cancel() } else { Darwin.close(self.listening) }
            self.source = nil
        }
    }

    private func admit(to inner: UInt16) {
        while true {
            let outside = accept(listening, nil, nil)
            guard outside >= 0 else {
                if errno == EINTR { continue }
                return
            }
            guard passages < most, let passage = Passage(outside: outside, to: inner) else {
                Darwin.close(outside)
                continue
            }
            passages += 1
            passage.start { [queue] in queue.async { self.passages -= 1 } }
        }
    }

    // MARK: One connection

    private final class Passage: @unchecked Sendable {
        private let outside: Int32
        private let inside: Int32
        private let lock = NSLock()
        private var ended = 0
        private var whenOver: (() -> Void)?

        init?(outside: Int32, to port: UInt16) {
            let made = socket(AF_INET, SOCK_STREAM, 0)
            guard made >= 0 else { return nil }
            var on: Int32 = 1, few: Int32 = 65_536, unsent = LiveStreamDoorway.mostUnsent
            for descriptor in [outside, made] {
                setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
                setsockopt(descriptor, IPPROTO_TCP, TCP_NODELAY, &on, 4)
            }
            // The listening socket didn't wait; these do.
            _ = fcntl(outside, F_SETFL, fcntl(outside, F_GETFL) & ~O_NONBLOCK)
            setsockopt(made, SOL_SOCKET, SO_RCVBUF, &few, 4)
            setsockopt(outside, IPPROTO_TCP, TCP_NOTSENT_LOWAT, &unsent, 4)
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
            let joined = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
            guard joined else {
                Darwin.close(made)
                return nil
            }
            self.outside = outside
            inside = made
        }

        /// A thread each way, asleep until there are bytes: a session's pictures one way, hands and
        /// answers the other.
        func start(_ whenOver: @escaping () -> Void) {
            self.whenOver = whenOver
            for (from, to) in [(inside, outside), (outside, inside)] {
                let thread = Thread { self.pass(from: from, to: to) }
                thread.name = "io.ripul.livestream.doorway"
                thread.qualityOfService = .userInteractive
                thread.stackSize = 512 * 1024
                thread.start()
            }
        }

        private func pass(from: Int32, to: Int32) {
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: 16_384, alignment: 16)
            defer { buffer.deallocate() }
            var isWhole = false
            reading: while true {
                let count = read(from, buffer, 16_384)
                if count < 0, errno == EINTR { continue }
                isWhole = count == 0
                guard count > 0 else { break }
                var written = 0
                while written < count {
                    // Until what was written before has nearly all gone out (`mostUnsent`).
                    var ready = pollfd(fd: to, events: Int16(POLLOUT), revents: 0)
                    let answer = poll(&ready, 1, -1)
                    if answer < 0, errno == EINTR { continue }
                    let more = write(to, buffer + written, count - written)
                    if more < 0, errno == EINTR { continue }
                    guard more > 0 else { break reading }
                    written += more
                }
            }
            end(from: from, to: to, isWhole: isWhole)
        }

        /// One way is over. What was written still goes out, and the other way has a moment to finish.
        private func end(from: Int32, to: Int32, isWhole: Bool) {
            lock.lock()
            defer { lock.unlock() }
            ended += 1
            if ended == 2 {
                Darwin.close(outside)
                Darwin.close(inside)
                whenOver?()
                whenOver = nil
                return
            }
            guard isWhole else {
                shutdown(outside, SHUT_RDWR)
                shutdown(inside, SHUT_RDWR)
                return
            }
            shutdown(to, SHUT_WR)
            DispatchQueue.global().asyncAfter(deadline: .now() + LiveStreamDoorway.lingering) {
                self.lock.withLock {
                    guard self.ended < 2 else { return }
                    shutdown(self.outside, SHUT_RDWR)
                    shutdown(self.inside, SHUT_RDWR)
                }
            }
        }
    }
}
