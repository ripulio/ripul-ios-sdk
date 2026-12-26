import Darwin
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulLiveStream

final class LiveStreamDoorwayTests: XCTestCase {
    private static var openFiles: Int { (0..<Int32(getdtablesize())).filter { fcntl($0, F_GETFD) != -1 }.count }

    private func session(most: TimeInterval = 5) async throws -> (viewer: LiveStreamChannel, source: LiveStreamChannel) {
        let listener = LiveStreamListener()
        let port = try await listener.start()
        async let accepted = listener.accept(timeout: most)
        let (viewer, _) = try await LiveStreamClient.connect(to: ["127.0.0.1"], port: port, key: listener.key,
                                                             session: listener.session, timeout: most)
        return (viewer, try await accepted.channel)
    }

    /// Pictures of every size one way and input the other, at once: every byte arrives, in order.
    func testWhatCrossesArrivesWholeBothWays() async throws {
        try XCTSkipUnless(LiveStreamListener.usesDoorway)
        let (viewer, source) = try await session()
        func payload(_ index: Int) -> Data { Data((0..<(index * 7_919 % 250_000)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ index) }) }
        async let pictures: Void = {
            for index in 0..<60 {
                let (type, data) = try await viewer.receive()
                XCTAssertEqual(type, .video)
                XCTAssertEqual(data, payload(index), "picture \(index)")
            }
        }()
        async let input: Void = {
            for index in 0..<400 {
                let (_, data) = try await source.receive()
                XCTAssertEqual(data, Data("move \(index)".utf8))
            }
        }()
        for index in 0..<60 { source.enqueue(.video, payload(index)) }
        for index in 0..<400 { viewer.enqueue(.mouse, Data("move \(index)".utf8)) }
        _ = try await (pictures, input)
        viewer.close()
        source.close()
    }

    /// A viewer that reads slowly: what waits, waits with the sender, where it is counted.
    func testASlowReaderHoldsTheSenderBack() async throws {
        try XCTSkipUnless(LiveStreamListener.usesDoorway)
        let (viewer, source) = try await session()
        let whole = 40 * 250_000
        for _ in 0..<40 { source.enqueue(.video, Data(count: 250_000)) }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertGreaterThan(source.pendingBytes, whole / 3, "Of 10 MB nobody reads")
        for _ in 0..<40 { _ = try await viewer.receive() }
        XCTAssertEqual(source.pendingBytes, 0)
        viewer.close()
        source.close()
    }

    /// Whichever end goes, the other hears of it, a goodbye crosses first, and nothing is left open.
    func testEitherEndClosesTheOther() async throws {
        try XCTSkipUnless(LiveStreamListener.usesDoorway)
        // The first of anything opens files of the system's own.
        let warm = try await session()
        warm.viewer.close()
        warm.source.close()
        try await Task.sleep(nanoseconds: 300_000_000)
        let before = Self.openFiles
        for round in 0..<6 {
            let (viewer, source) = try await session()
            let (leaving, left) = round % 2 == 0 ? (source, viewer) : (viewer, source)
            // A viewer may send only so much at once.
            let size = round % 2 == 0 ? 200_000 : LiveStreamWire.maxToApp
            leaving.enqueue(.video, Data(count: size))
            try await leaving.send(.bye, json: ["reason": "done \(round)"])
            leaving.close()
            let (first, picture) = try await left.receive()
            XCTAssertEqual(first, .video)
            XCTAssertEqual(picture.count, size)
            let (second, bye) = try await left.receive()
            XCTAssertEqual(second, .bye)
            XCTAssertEqual(LiveStreamWire.json(bye)["reason"] as? String, "done \(round)")
            do {
                _ = try await left.receive()
                XCTFail("The other end has gone")
            } catch {}
            left.close()
        }
        let deadline = Date().addingTimeInterval(5)
        while Self.openFiles > before + 1, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertLessThanOrEqual(Self.openFiles, before + 1, "Sockets were left open")
    }

    /// No more than a few at once, and nobody before or after.
    func testOnlyAFewAreLetIn() throws {
        func knock(_ port: UInt16) -> Int32 {
            let made = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
            let joined = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            if joined != 0 { Darwin.close(made); return -1 }
            var wait = timeval(tv_sec: 0, tv_usec: 300_000)
            setsockopt(made, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            return made
        }
        /// Still there after 0.3 s, or shown out.
        func isIn(_ made: Int32) -> Bool {
            var byte: UInt8 = 0
            return recv(made, &byte, 1, 0) < 0 && errno == EAGAIN
        }
        let inner = try XCTUnwrap(LiveStreamDoorway(most: 0)), doorway = try XCTUnwrap(LiveStreamDoorway(most: 2))
        doorway.open(to: inner.port)
        let callers = (0..<3).map { _ in knock(doorway.port) }
        XCTAssertEqual(callers.map(isIn), [true, true, false])
        callers.forEach { Darwin.close($0) }
        doorway.close()
        usleep(100_000)
        XCTAssertEqual(knock(doorway.port), -1, "Closed")
        inner.close()
    }
}
