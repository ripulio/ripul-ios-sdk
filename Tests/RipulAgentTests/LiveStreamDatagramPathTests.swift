import XCTest
@testable import RipulAgentCore
@testable import RipulLiveStream

/// The path over real sockets on this Mac: two ends that find each other,
/// carry pictures and input, and notice when the other has gone.
final class LiveStreamDatagramPathTests: XCTestCase {
    /// Both ends, what they tell each other handed straight across (through a relay when there is one).
    private final class Pair: @unchecked Sendable {
        private(set) var source: LiveStreamDatagramPath!
        private(set) var viewer: LiveStreamDatagramPath?
        let lock = NSLock()
        var states: [String] = [], viewerStates: [String] = []
        var pictures: [(micros: UInt64, at: TimeInterval)] = []
        var messages: [String] = []
        var told: [[String: Any]] = []
        var refreshes = 0
        var delivered: UInt64 = 0
        let opened = XCTestExpectation(description: "both ends open")
        private let pictureQueue = DispatchQueue(label: "viewer.pictures")
        private let relay: LiveStreamLossyRelay?
        /// The ends have no network in common: what an offer names leads nowhere, and how the internet
        /// sees each end is said a moment later.
        var hasOnlyOutside = false
        /// Changes what crosses the channel, to see how the other end takes it.
        var meddle: ((_ fromSource: Bool, _ message: [String: Any]) -> [String: Any]?)?

        init(relay: LiveStreamLossyRelay? = nil) {
            self.relay = relay
            opened.expectedFulfillmentCount = 2
        }

        func start() {
            source = LiveStreamDatagramPath(asksOutside: false) { [weak self] in self?.cross($0, fromSource: true) }
            source.onState = { [weak self] state in
                guard let self else { return }
                self.lock.withLock { self.states.append("\(state)") }
                if state.isOpen { self.opened.fulfill() }
            }
            source.onMessage = { [weak self] kind, payload in
                self?.lock.withLock { self?.messages.append("\(kind):\(String(decoding: payload, as: UTF8.self))") }
            }
            source.onNeedsRefresh = { [weak self] _ in self?.lock.withLock { self?.refreshes += 1 } }
            source.onDelivered = { [weak self] micros in self?.lock.withLock { self?.delivered = micros } }
            source.start()
        }

        private func cross(_ original: [String: Any], fromSource: Bool) {
            lock.withLock { told.append(original) }
            guard var message = meddle.map({ $0(fromSource, original) }) ?? original else { return }
            // Only the relay's port leads anywhere.
            if let relay, let key = ["offer", "answer"].first(where: { message[$0] != nil }), var place = message[key] as? [String: Any] {
                let port = UInt16((place["port"] as? NSNumber)?.intValue ?? 0)
                if fromSource { relay.setSource(port: port) } else { relay.setViewer(port: port) }
                place["port"] = Int(fromSource ? relay.portForViewer : relay.portForSource)
                place["addresses"] = hasOnlyOutside ? [String]() : ["127.0.0.1"]
                message[key] = place
                if hasOnlyOutside {
                    let candidate = ["candidate": ["host": "127.0.0.1", "port": place["port"] ?? 0]]
                    DispatchQueue.global().asyncAfter(deadline: .now() + (fromSource ? 0.03 : 0.08)) { [weak self] in
                        if fromSource { self?.viewer?.heard(candidate) } else { self?.source.heard(candidate) }
                    }
                }
            }
            if fromSource {
                if let viewer { return viewer.heard(message) }
                viewer = .answering(message, asksOutside: false, queue: pictureQueue) { [weak self] in self?.cross($0, fromSource: false) }
                viewer?.onState = { [weak self] state in
                    guard let self else { return }
                    self.lock.withLock { self.viewerStates.append("\(state)") }
                    if state.isOpen { self.opened.fulfill() }
                }
                viewer?.onPicture = { [weak self] picture in
                    self?.lock.withLock { self?.pictures.append((picture.micros, LiveStreamDatagramPath.now())) }
                }
                viewer?.start()
            } else {
                source.heard(message)
            }
        }

        @discardableResult
        func input(_ text: String) -> Bool {
            guard let viewer else { return false }
            return viewer.queue.sync { viewer.send(message: LiveStreamMessage.mouse.rawValue, payload: Data(text.utf8)) }
        }

        func stop() {
            source.close("done")
            viewer?.close("done")
        }

        func waitForPictures(_ count: Int, _ seconds: TimeInterval) -> [(micros: UInt64, at: TimeInterval)] {
            let deadline = Date().addingTimeInterval(seconds)
            while lock.withLock({ pictures.count }) < count, Date() < deadline { usleep(5_000) }
            return lock.withLock { pictures }
        }
    }

    func testBothEndsFindEachOtherAndCarryPicturesAndInput() {
        let pair = Pair()
        let began = LiveStreamDatagramPath.now()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        XCTAssertLessThan(LiveStreamDatagramPath.now() - began, 1.5, "Finding each other on one Mac should be quick")
        pair.source.pace(from: 20_000_000, ceiling: 20_000_000)
        for index in 1...30 {
            pair.source.send(.init(micros: UInt64(index), follows: index == 1 ? nil : UInt64(index - 1),
                                   payload: Data(repeating: UInt8(index), count: 9_000)))
            pair.input("move \(index)")
            usleep(8_000)
        }
        XCTAssertEqual(pair.waitForPictures(30, 3).map(\.micros), (1...30).map { UInt64($0) })
        let deadline = Date().addingTimeInterval(2)
        while pair.lock.withLock({ pair.messages.count < 30 || pair.delivered < 30 }), Date() < deadline { usleep(5_000) }
        XCTAssertEqual(pair.lock.withLock { pair.messages }, (1...30).map { "15:move \($0)" }, "Input, once each and in order")
        XCTAssertEqual(pair.lock.withLock { pair.delivered }, 30, "The source knows what the viewer has")
        XCTAssertTrue(pair.source.reading.isOpen)
        XCTAssertGreaterThan(pair.source.reading.roundTrip, 0)
        pair.stop()
    }

    /// The first picture of a path follows one that went by the channel, and waits until that has been shown.
    func testAPictureWaitsForTheOneThatCameByTheChannel() {
        let pair = Pair()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        pair.source.send(.init(micros: 101, follows: 100, payload: Data(repeating: 1, count: 3_000)))
        usleep(150_000)
        XCTAssertTrue(pair.lock.withLock { pair.pictures.isEmpty })
        pair.viewer?.queue.sync { pair.viewer?.noteShown(100) }
        XCTAssertEqual(pair.waitForPictures(1, 2).map(\.micros), [101])
        pair.stop()
    }

    /// A picture that waits for one the viewer never had, with nothing else to send: quiet, but not gone.
    /// Each end still answers.
    func testAPictureThatWaitsDoesNotCloseThePath() {
        let pair = Pair()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        pair.source.send(.init(micros: 101, follows: 100, payload: Data(repeating: 1, count: 3_000)))
        usleep(2_400_000)
        XCTAssertTrue(pair.source.reading.isOpen, "\(pair.lock.withLock { pair.states })")
        XCTAssertTrue(pair.viewer?.reading.isOpen ?? false)
        pair.viewer?.queue.sync { pair.viewer?.noteShown([98, 99, 100]) }
        XCTAssertEqual(pair.waitForPictures(1, 2).map(\.micros), [101])
        pair.stop()
    }

    /// A second path in one session, after the first was lost: the source codes from a picture the
    /// viewer had long before, by the first path. Told what has been shown, the new path knows it.
    func testANewPathIsToldWhatHasBeenShown() {
        let pair = Pair()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        pair.viewer?.queue.sync { pair.viewer?.noteShown((1...900).map { UInt64($0) }) }
        pair.source.send(.init(micros: 1_000, follows: 40, refresh: true, payload: Data(repeating: 1, count: 3_000)))
        XCTAssertEqual(pair.waitForPictures(1, 2).map(\.micros), [1_000])
        pair.stop()
    }

    func testTCPDeliveryIsReportedWithoutWaitingForAKeepalive() {
        let pair = Pair()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        let reported = expectation(description: "TCP delivery promptly reported")
        pair.source.queue.async {
            pair.source.onDelivered = { micros in if micros == 100 { reported.fulfill() } }
        }
        // Let opening's acknowledgements settle, then hand the channel's
        // decoded picture to the path queue. Its idle keepalive is a second away.
        let reportedFromChannel = expectation(description: "channel delivered")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            pair.viewer?.queue.async {
                pair.viewer?.noteShown(100)
                reportedFromChannel.fulfill()
            }
        }
        wait(for: [reportedFromChannel], timeout: 1)
        wait(for: [reported], timeout: 0.25)
        pair.stop()
    }

    func testAnEndThatGoesIsNoticed() {
        let pair = Pair()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        // Gone without a word: its goodbye never crosses.
        pair.meddle = { fromSource, message in fromSource ? message : nil }
        pair.viewer?.close("gone")
        // With pictures on their way, a second is enough to tell.
        let began = Date()
        pair.source.send(.init(micros: 1, follows: nil, payload: Data(count: 2_000)))
        while pair.source.reading.isOpen, Date().timeIntervalSince(began) < 5 { usleep(10_000) }
        XCTAssertFalse(pair.source.reading.isOpen)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2.5)
        pair.stop()
    }

    /// The path dies in the middle of a drag: between what the source took from it and what the
    /// viewer has left to send again, every event is there once.
    func testInputCutShortCanBeFinishedOverTheChannel() async throws {
        let relay = try LiveStreamLossyRelay(.init(delay: 0.01))
        let pair = Pair(relay: relay)
        pair.start()
        await fulfillment(of: [pair.opened], timeout: 5)
        for index in 0..<20 {
            XCTAssertTrue(pair.input("\(index)"))
            try await Task.sleep(nanoseconds: 4_000_000)
        }
        relay.cut(true)
        for index in 20..<30 { pair.input("\(index)") }
        try await Task.sleep(nanoseconds: 60_000_000)
        let viewer = try XCTUnwrap(pair.viewer)
        let left = viewer.queue.sync { () -> [(identity: UInt64, kind: UInt8, payload: Data)] in
            viewer.closeNow("cut")
            return viewer.unfinished
        }
        XCTAssertFalse(viewer.queue.sync { viewer.send(message: 15, payload: Data()) }, "Nothing goes into a closed path")
        let taken = await pair.source.closeCountingMessages()
        // What it took, less the probes that opened the path, then what is left from there on.
        let first = pair.lock.withLock { pair.messages }.map { String($0.dropFirst(3)) }
        let rest = left.filter { $0.identity >= taken }.map { String(decoding: $0.payload, as: UTF8.self) }
        XCTAssertEqual(first + rest, (0..<30).map(String.init))
        XCTAssertGreaterThanOrEqual(first.count, 18)
        XCTAssertGreaterThanOrEqual(rest.count, 10)
        relay.close()
    }

    func testAGoodbyeOverTheChannelClosesTheOtherEnd() {
        let pair = Pair()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        pair.viewer?.close("had enough")
        let deadline = Date().addingTimeInterval(1)
        while pair.source.reading.isOpen, Date() < deadline { usleep(5_000) }
        XCTAssertEqual(pair.lock.withLock { pair.states.last }, "closed(\"had enough\")")
        pair.stop()
    }

    /// Whoever sits on the way can't open a path without its key, and names are never looked up.
    func testAWrongKeyOrAStrangeAddressLeadsNowhere() {
        let pair = Pair()
        pair.meddle = { fromSource, message in
            guard fromSource, var offer = message["offer"] as? [String: Any] else { return message }
            offer["key"] = Data(repeating: 9, count: 32).base64EncodedString()
            offer["addresses"] = ["127.0.0.1", "example.com", "", "999.1.1.1"]
            return ["offer": offer]
        }
        pair.start()
        usleep(900_000)
        XCTAssertFalse(pair.source.reading.isOpen)
        XCTAssertFalse(pair.viewer?.reading.isOpen ?? false)
        XCTAssertFalse(LiveStreamDatagramPath.isAddress("example.com"))
        XCTAssertTrue(LiveStreamDatagramPath.isAddress("192.168.0.4") && LiveStreamDatagramPath.isAddress("fd7a:115c:a1e0::1"))
        pair.stop()
        XCTAssertNil(LiveStreamDatagramPath.answering(["offer": ["port": 1]], asksOutside: false, queue: .main) { _ in })
        XCTAssertNil(LiveStreamDatagramPath.answering(["offer": ["key": "short"]], asksOutside: false, queue: .main) { _ in })
    }

    /// Two homes, or a home and a phone's network: each router drops what comes from anywhere it hasn't
    /// been sent to from inside, and the two ends know of each other only how the internet sees them.
    func testTwoRoutersThatLetNobodyInAreOpenedFromBothSides() throws {
        let relay = try LiveStreamLossyRelay(.init(delay: 0.015, strangersDropped: true))
        let pair = Pair(relay: relay)
        pair.hasOnlyOutside = true
        let began = LiveStreamDatagramPath.now()
        pair.start()
        wait(for: [pair.opened], timeout: 4)
        let took = LiveStreamDatagramPath.now() - began
        print("PATH through two routers open in \(Int(took * 1000)) ms")
        XCTAssertLessThan(took, 0.6)
        pair.source.send(.init(micros: 1, follows: nil, payload: Data(count: 9_000)))
        XCTAssertEqual(pair.waitForPictures(1, 2).map(\.micros), [1])
        XCTAssertTrue(pair.input("through"))
        let deadline = Date().addingTimeInterval(2)
        while pair.lock.withLock({ pair.messages.isEmpty }), Date() < deadline { usleep(5_000) }
        XCTAssertEqual(pair.lock.withLock { pair.messages }, ["15:through"])
        pair.stop()
        relay.close()
    }

    func testAPathWithAKeyThatCantBeUsedGivesUp() {
        let path = LiveStreamDatagramPath(key: Data(), asksOutside: false) { message in
            XCTAssertEqual(Array(message.keys), ["closed"], "It has nothing to offer")
        }
        let closed = expectation(description: "closed")
        path.onState = { if case .closed = $0 { closed.fulfill() } }
        path.start()
        wait(for: [closed], timeout: 1)
        XCTAssertFalse(path.reading.isOpen)
    }

    /// Real sockets, real timers, 2% lost and 60 ms there and back: nearly every picture arrives, soon.
    func testPicturesCrossALossyNetwork() throws {
        let relay = try LiveStreamLossyRelay(.init(loss: 0.02, delay: 0.03))
        let pair = Pair(relay: relay)
        pair.start()
        wait(for: [pair.opened], timeout: 5)
        pair.source.pace(from: 10_000_000, ceiling: 20_000_000)
        pair.source.now(moving: true)
        var sent: [UInt64: TimeInterval] = [:], last: UInt64?, asked = 0
        var told: [Double] = []
        pair.source.queue.sync { pair.source.onTarget = { told.append($0) } }
        for index in 1...180 {
            let refresh = pair.lock.withLock { () -> Bool in defer { asked = pair.refreshes }; return pair.refreshes > asked }
            let follows = refresh ? pair.lock.withLock { pair.delivered } : last
            let micros = UInt64(index)
            sent[micros] = LiveStreamDatagramPath.now()
            pair.source.send(.init(micros: micros, follows: follows, refresh: refresh, payload: Data(count: 8_000)))
            last = micros
            usleep(16_000)
        }
        let arrived = pair.waitForPictures(180, 1.5)
        let delays = arrived.compactMap { picture in sent[picture.micros].map { (picture.at - $0) * 1000 } }.sorted()
        let reading = pair.source.reading
        print("PATH loss=2% rtt=60 delivered=\(arrived.count)/180 median=\(Int(delays[delays.count / 2])) p95=\(Int(delays[delays.count * 95 / 100])) worst=\(Int(delays.last!)) lost=\(reading.lost) repaired=\(reading.repaired) refreshes=\(reading.refreshes) rtt=\(Int(reading.roundTrip * 1000))")
        XCTAssertGreaterThan(arrived.count, 165)
        XCTAssertEqual(arrived.last?.micros, 180)
        XCTAssertEqual(arrived.map(\.micros), arrived.map(\.micros).sorted())
        XCTAssertLessThan(delays[delays.count / 2], 60)
        XCTAssertLessThan(delays[delays.count * 95 / 100], 220)
        // What the spares take is taken off what the pictures may.
        XCTAssertGreaterThan(reading.spareShare, 0.05)
        XCTAssertGreaterThan(pair.viewer?.reading.mended ?? 0, 0)
        let forPictures = pair.source.queue.sync { told.last ?? 0 }
        XCTAssertGreaterThan(forPictures, 0)
        XCTAssertLessThan(forPictures, reading.target * 0.95)
        pair.stop()
        relay.close()
    }
}
