import Foundation
import Darwin

/// A small UDP adapter. Create, send, change callbacks and close on `queue`;
/// its receive callback runs there too. The link itself knows nothing of it.
public final class LiveStreamDatagramSocket {
    public struct Address: Hashable {
        public let host: String
        public let port: UInt16
        private let bytes: Data

        /// Resolution may block; construct addresses off the main thread.
        /// getaddrinfo also synthesizes NAT64 destinations on IPv6-only networks.
        public init?(host: String, port: UInt16) {
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_DGRAM
            hints.ai_protocol = IPPROTO_UDP
            hints.ai_flags = AI_DEFAULT
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, String(port), &hints, &result) == 0, let first = result else { return nil }
            defer { freeaddrinfo(first) }
            var current: UnsafeMutablePointer<addrinfo>? = first
            while let entry = current {
                if let address = entry.pointee.ai_addr,
                   let resolved = Self(address, length: entry.pointee.ai_addrlen) {
                    self = resolved
                    return
                }
                current = entry.pointee.ai_next
            }
            return nil
        }

        fileprivate init?(_ pointer: UnsafePointer<sockaddr>, length: socklen_t) {
            var address = sockaddr_in6()
            if Int32(pointer.pointee.sa_family) == AF_INET, length >= MemoryLayout<sockaddr_in>.size {
                let ipv4 = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in.self).pointee
                address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                address.sin6_family = sa_family_t(AF_INET6)
                address.sin6_port = ipv4.sin_port
                var mapped = [UInt8](repeating: 0, count: 16)
                mapped[10] = 255; mapped[11] = 255
                withUnsafeBytes(of: ipv4.sin_addr) { mapped.replaceSubrange(12..<16, with: $0) }
                withUnsafeMutableBytes(of: &address.sin6_addr) { $0.copyBytes(from: mapped) }
            } else if Int32(pointer.pointee.sa_family) == AF_INET6, length >= MemoryLayout<sockaddr_in6>.size {
                address = UnsafeRawPointer(pointer).assumingMemoryBound(to: sockaddr_in6.self).pointee
                address.sin6_flowinfo = 0
            } else { return nil }
            port = UInt16(bigEndian: address.sin6_port)
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let success = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in6>.size), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0
                }
            }
            guard success else { return nil }
            host = String(cString: name)
            bytes = withUnsafeBytes(of: address) { Data($0) }
        }

        fileprivate func withAddress<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
            // Data's storage need not be aligned for sockaddr_in6.
            var address = sockaddr_in6()
            _ = withUnsafeMutableBytes(of: &address) { bytes.copyBytes(to: $0) }
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(bytes.count)) }
            }
        }
    }

    public let localPort: UInt16
    public var onReceive: ((Data, Address) -> Void)?
    /// After every packet that was waiting has gone to `onReceive`: they come a dozen or more at a
    /// time, and what follows from them (an answer, a timer) is done once.
    public var onBatch: (() -> Void)?
    private var descriptor: Int32
    private var source: DispatchSourceRead?
    private var buffer = [UInt8](repeating: 0, count: 65_536)
    /// The last sender as the system gave it. The next packet is nearly always from the same one, and
    /// its address needn't be written out again.
    private var lastSender: (raw: sockaddr_in6, address: Address)?

    public init(port: UInt16 = 0, queue: DispatchQueue) throws {
        let descriptor = Darwin.socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        self.descriptor = descriptor
        do {
            var disabled: Int32 = 0
            var enabled: Int32 = 1
            guard setsockopt(descriptor, IPPROTO_IPV6, IPV6_V6ONLY, &disabled, 4) == 0,
                  setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, 4) == 0,
                  fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            var buffer: Int32 = 2 * 1024 * 1024
            _ = setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &buffer, 4)
            _ = setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &buffer, 4)
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
            let success = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
                }
            }
            guard success else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            localPort = UInt16(bigEndian: address.sin6_port)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.receive() }
        // Closing here, after pending handlers finish, avoids reusing a file
        // descriptor while Dispatch still has an event for the old socket.
        source.setCancelHandler { Darwin.close(descriptor) }
        self.source = source
        source.resume()
    }

    @discardableResult public func send(_ data: Data, to address: Address) -> Bool {
        guard descriptor >= 0, data.count <= 65_507 else { return false }
        return address.withAddress { address, length in
            data.withUnsafeBytes { Darwin.sendto(descriptor, $0.baseAddress, $0.count, 0, address, length) == data.count }
        }
    }

    public func close() {
        descriptor = -1
        source?.cancel()
        source = nil
        onReceive = nil
        onBatch = nil
    }

    deinit { source?.cancel() }

    private func receive() {
        guard descriptor >= 0 else { return }
        var received = false
        // Yield after a bounded batch so incoming traffic cannot starve sends.
        for _ in 0..<256 {
            var address = sockaddr_in6()
            var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
            let count = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(descriptor, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard count >= 0 else {
                if errno == EINTR { continue }
                break
            }
            if let sender = sender(&address, length: length) {
                received = true
                onReceive?(Data(buffer.prefix(count)), sender)
            }
            if descriptor < 0 { return }
        }
        if received { onBatch?() }
    }

    private func sender(_ address: inout sockaddr_in6, length: socklen_t) -> Address? {
        if var last = lastSender?.raw, memcmp(&last, &address, MemoryLayout<sockaddr_in6>.size) == 0 { return lastSender?.address }
        let made = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Address($0, length: length) }
        }
        if let made { lastSender = (address, made) }
        return made
    }
}
