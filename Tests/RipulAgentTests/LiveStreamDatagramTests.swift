import Foundation
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulLiveStream
@testable import RipulUI

/// Virtual time only. Both directions independently lose, duplicate, reorder
/// and serialize packets; queue capacity is expressed as seconds of link time.
private final class DatagramNetwork {
    struct Event { let time: Double; let toViewer: Bool; let data: Data }
    struct Random {
        var state: UInt64
        mutating func unit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
    }
    let source: LiveStreamDatagramLink
    let viewer: LiveStreamDatagramLink
    var now = 0.0
    var random = Random(state: 42)
    var loss = 0.0
    var jitter = 0.0
    var duplication = 0.0
    var oneWay = 0.010
    var bandwidth = 100_000_000.0
    var maximumQueue = 0.150
    var outage: Range<Double>?
    var dropNextSource = false
    var events: [Event] = []
    var busy = [0.0, 0.0]
    var delivered: [(identity: UInt64, time: Double, delay: Double, refresh: Bool)] = []
    var made: [UInt64: Double] = [:]
    var pictureSizes: [UInt64: Int] = [:]
    var receivedBytes: [(time: Double, count: Int)] = []
    var identity: UInt64 = 0
    var wantsRefresh = false
    var previous: UInt64?
    var answerRefresh = true
    init(roundTrip: Double = 0.020) throws {
        oneWay = roundTrip / 2
        let key = Data(repeating: 77, count: 32)
        source = try LiveStreamDatagramLink(key: key, side: .source, initialRoundTrip: roundTrip)
        viewer = try LiveStreamDatagramLink(key: key, side: .viewer, initialRoundTrip: roundTrip)
        source.onNeedsRefresh = { [weak self] _ in if self?.answerRefresh == true { self?.wantsRefresh = true } }
        viewer.onPicture = { [weak self] picture in
            guard let self else { return }
            if let size = self.pictureSizes[picture.micros] {
                XCTAssertEqual(picture.payload, Data(repeating: UInt8(truncatingIfNeeded: picture.micros), count: size))
            }
            self.delivered.append((picture.micros, self.now, self.now - (self.made[picture.micros] ?? self.now), picture.refresh || picture.follows == nil))
        }
    }
    func picture(bytes: Int, keyframe: Bool = false) {
        identity += 1
        let refresh = wantsRefresh
        wantsRefresh = false
        let follows = keyframe ? nil : (refresh ? source.peerLastDelivered : previous)
        made[identity] = now
        pictureSizes[identity] = bytes
        XCTAssertTrue(source.send(picture: .init(micros: identity, follows: follows, refresh: refresh,
            payload: Data(repeating: UInt8(truncatingIfNeeded: identity), count: bytes)), now: now))
        previous = identity
    }
    func enqueue(_ data: Data, toViewer: Bool) {
        XCTAssertLessThanOrEqual(data.count, 1200)
        if toViewer && dropNextSource { dropNextSource = false; return }
        if outage?.contains(now) == true || random.unit() < loss { return }
        let direction = toViewer ? 0 : 1
        let departure = max(now, busy[direction]) + Double(data.count) * 8 / bandwidth
        if departure - now > maximumQueue { return }
        busy[direction] = departure
        let arrival = max(now, departure + oneWay + (random.unit() * 2 - 1) * jitter)
        events.append(.init(time: arrival, toViewer: toViewer, data: data))
        if random.unit() < duplication { events.append(.init(time: arrival + random.unit() * 0.020, toViewer: toViewer, data: data)) }
    }
    func step() {
        let due = events.filter { $0.time <= now }.sorted { $0.time < $1.time }
        events.removeAll { $0.time <= now }
        for event in due {
            if event.toViewer {
                receivedBytes.append((now, event.data.count))
                viewer.received(event.data, now: now)
            } else { source.received(event.data, now: now) }
        }
        for data in source.poll(now: now).datagrams { enqueue(data, toViewer: true) }
        for data in viewer.poll(now: now).datagrams { enqueue(data, toViewer: false) }
        now += 0.001
    }
    func run(until end: Double, producing: ((DatagramNetwork) -> Void)? = nil) {
        while now < end - 0.000_000_1 { producing?(self); step() }
    }
    func stream(seconds: Double) {
        var next = now
        let end = now + seconds
        run(until: end) { network in
            if network.now + 0.000_000_1 >= next {
                network.picture(bytes: 5000 + Int(network.random.unit() * 20_001))
                next += 1.0 / 60
            }
        }
    }
    func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[min(values.count - 1, Int(Double(values.count - 1) * fraction))]
    }
    func verifyOrderAndReplacements(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(delivered.map(\.identity), delivered.map(\.identity).sorted(), file: file, line: line)
        XCTAssertEqual(Set(delivered.map(\.identity)).count, delivered.count, file: file, line: line)
        var last: UInt64 = 0
        for frame in delivered {
            if frame.identity != last + 1 { XCTAssertTrue(frame.refresh, "A skipped dependency needs a refresh", file: file, line: line) }
            last = frame.identity
        }
        XCTAssertEqual(delivered.last?.identity, identity, file: file, line: line)
    }
}

final class LiveStreamDatagramTests: XCTestCase {
    func testCleanTenSeconds() throws {
        let network = try DatagramNetwork()
        network.stream(seconds: 10)
        network.run(until: 10.2)
        network.verifyOrderAndReplacements()
        XCTAssertEqual(network.delivered.count, 600)
        XCTAssertEqual(network.source.stats.packetsRepaired, 0)
        let delay = network.percentile(network.delivered.map(\.delay), 0.95)
        print("DATAGRAM clean delivered=\(network.delivered.count) p95_ms=\(delay * 1000) repaired=\(network.source.stats.packetsRepaired)")
        XCTAssertLessThan(delay, network.oneWay + 0.012)
    }

    func testIndependentLossBothDirections() throws {
        for loss in [0.01, 0.03] {
            let network = try DatagramNetwork(roundTrip: 0.080)
            network.loss = loss; network.jitter = 0.002; network.duplication = 0.01
            network.stream(seconds: 10)
            network.run(until: 11) { network in
                if network.wantsRefresh { network.picture(bytes: 15_000) }
            }
            network.verifyOrderAndReplacements()
            let delay = network.percentile(network.delivered.map(\.delay), 0.95)
            print("DATAGRAM loss=\(loss) delivered=\(network.delivered.count)/\(network.identity) p95_ms=\(delay * 1000) lost=\(network.source.stats.packetsLost) repaired=\(network.source.stats.packetsRepaired) refreshes=\(network.source.stats.refreshesAsked)")
            XCTAssertLessThan(delay, 0.040 + 1.5 * 0.080 + 0.025)
        }
    }

    func testLastPacketLostThenSilence() throws {
        let network = try DatagramNetwork(roundTrip: 0.080)
        network.answerRefresh = false
        network.dropNextSource = true
        network.picture(bytes: 700)
        network.run(until: 2)
        XCTAssertEqual(network.delivered.map(\.identity), [1])
        XCTAssertGreaterThan(network.source.stats.packetsRepaired, 0)
        print("DATAGRAM tail_loss delay_ms=\(network.delivered.first!.delay * 1000)")
    }

    func testOutageRecovery() throws {
        let network = try DatagramNetwork(roundTrip: 0.080)
        network.outage = 2..<2.3
        network.stream(seconds: 5)
        network.run(until: 5.5) { network in if network.wantsRefresh { network.picture(bytes: 12_000) } }
        network.verifyOrderAndReplacements()
        let first = try XCTUnwrap(network.delivered.first { $0.time >= 2.3 })
        print("DATAGRAM outage recovery_ms=\((first.time - 2.3) * 1000)")
        XCTAssertLessThan(first.time - 2.3, 0.080 + 0.150)
    }

    func testTwoThousandReliableMessages() throws {
        let network = try DatagramNetwork(roundTrip: 0.080)
        network.loss = 0.20; network.duplication = 0.10; network.jitter = 0.020
        var received: [Int] = []
        var reverse: [Int] = []
        network.viewer.onMessage = { kind, bytes in
            XCTAssertEqual(kind, 7)
            received.append(Int(String(decoding: bytes, as: UTF8.self))!)
        }
        network.source.onMessage = { _, bytes in reverse.append(Int(String(decoding: bytes, as: UTF8.self))!) }
        for index in 0..<2000 {
            XCTAssertTrue(network.source.send(message: 7, payload: Data(String(index).utf8), now: 0))
            XCTAssertTrue(network.viewer.send(message: 9, payload: Data(String(index).utf8), now: 0))
        }
        network.run(until: 20)
        XCTAssertEqual(received, Array(0..<2000))
        XCTAssertEqual(reverse, Array(0..<2000))
        XCTAssertEqual(network.source.stats.messagesWaiting, 0)
        XCTAssertEqual(network.viewer.stats.messagesWaiting, 0)
        print("DATAGRAM messages forward=\(received.count) reverse=\(reverse.count) loss=20% duplicate=10% jitter_ms=20")
    }

    func testMaximumMessagesAndTCPDependency() throws {
        let network = try DatagramNetwork()
        var received: [Data] = []
        network.viewer.onMessage = { _, data in received.append(data) }
        let large = Data(repeating: 13, count: 65_536)
        XCTAssertTrue(network.source.send(message: 1, payload: large, now: 0))
        XCTAssertTrue(network.source.send(message: 1, payload: Data(), now: 0))
        XCTAssertFalse(network.source.send(message: 1, payload: large + Data([1]), now: 0))
        XCTAssertTrue(network.source.send(picture: .init(micros: 2, follows: 1, payload: Data([2])), now: 0))
        network.run(until: 0.1)
        XCTAssertNil(network.viewer.lastDelivered)
        network.viewer.noteDelivered(micros: 1)
        XCTAssertEqual(network.viewer.lastDelivered, 2)
        network.run(until: 1)
        XCTAssertEqual(received, [large, Data()])
    }

    func testRefreshDependencyHistoryAndCancellation() throws {
        let network = try DatagramNetwork()
        network.viewer.noteDelivered(micros: 1)
        network.viewer.noteDelivered(micros: 2)
        XCTAssertTrue(network.source.send(picture: .init(micros: 4, follows: 1, refresh: true, payload: Data([4])), now: 0))
        network.run(until: 0.1)
        XCTAssertEqual(network.viewer.lastDelivered, 4)
        XCTAssertTrue(network.source.send(picture: .init(micros: 5, follows: 4, payload: Data(repeating: 0, count: 8000)), now: 0.1))
        XCTAssertEqual(network.source.queuedBytes, 8000)
        network.source.dropUnsent()
        XCTAssertEqual(network.source.queuedBytes, 0)
        XCTAssertTrue(network.source.send(picture: .init(micros: 6, follows: nil, payload: Data(repeating: 0, count: 8 * 1024 * 1024)), now: 0.1))
        _ = network.source.poll(now: 0.1)
        network.source.dropUnsent()
        XCTAssertGreaterThan(network.source.queuedBytes, 0)
        network.source.cancelPictures(olderThan: 7)
        XCTAssertEqual(network.source.queuedBytes, 0)
        XCTAssertFalse(network.source.send(picture: .init(micros: 7, follows: 7, payload: Data()), now: 0.1))
    }

    func testWakeDeadlinesDriveTailRepairWithoutBusyPolling() throws {
        let key = Data(repeating: 31, count: 32)
        let source = try LiveStreamDatagramLink(key: key, side: .source, initialRoundTrip: 0.020)
        let viewer = try LiveStreamDatagramLink(key: key, side: .viewer, initialRoundTrip: 0.020)
        _ = source.send(picture: .init(micros: 1, follows: nil, payload: Data([7])), now: 0)
        // Drop the entire first transmission, then advance only to wake deadlines.
        var result = source.poll(now: 0)
        var now = 0.0
        var calls = 0
        while viewer.lastDelivered == nil && now < 1 {
            now = try XCTUnwrap(result.wake)
            calls += 1
            result = source.poll(now: now)
            for packet in result.datagrams { viewer.received(packet, now: now + 0.010) }
            for packet in viewer.poll(now: now + 0.015).datagrams { source.received(packet, now: now + 0.025) }
        }
        XCTAssertEqual(viewer.lastDelivered, 1)
        XCTAssertLessThan(calls, 10)
        let blocked = try LiveStreamDatagramLink(key: key, side: .source)
        for _ in 0..<200 { _ = blocked.send(message: 1, payload: Data([1]), now: 0) }
        // The first 128 messages fill the receive window. Remaining messages
        // must wait for feedback rather than schedule a microsecond spin.
        var tick = 0
        while blocked.queuedBytes > 72 && tick < 500 {
            _ = blocked.poll(now: Double(tick) / 1000)
            tick += 1
        }
        XCTAssertEqual(blocked.queuedBytes, 72)
        let idleTime = Double(tick) / 1000
        let idle = blocked.poll(now: idleTime)
        XCTAssertTrue(idle.datagrams.isEmpty)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(idle.wake), idleTime + 0.005)
    }

    func testFragmentedMessageWithLossAndReordering() throws {
        let network = try DatagramNetwork(roundTrip: 0.080)
        network.loss = 0.20; network.duplication = 0.20; network.jitter = 0.015
        let payload = Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0) })
        var messages: [Data] = []
        network.viewer.onMessage = { _, data in messages.append(data) }
        _ = network.source.send(message: 1, payload: payload, now: 0)
        _ = network.source.send(message: 1, payload: Data([9]), now: 0)
        network.run(until: 3)
        XCTAssertEqual(messages, [payload, Data([9])])
    }

    func testAcknowledgementDeadlineAndTCPDeliveryReport() throws {
        let key = Data(repeating: 12, count: 32)
        let source = try LiveStreamDatagramLink(key: key, side: .source)
        let viewer = try LiveStreamDatagramLink(key: key, side: .viewer)
        _ = source.send(picture: .init(micros: 1, follows: nil, payload: Data([1])), now: 0)
        let packet = try XCTUnwrap(source.poll(now: 0).datagrams.first)
        viewer.received(packet, now: 0.010)
        let result = viewer.poll(now: 0.010)
        XCTAssertFalse(result.datagrams.isEmpty)
        for packet in result.datagrams { source.received(packet, now: 0.020) }
        XCTAssertEqual(source.peerLastDelivered, 1)
        viewer.noteDelivered(micros: 100)
        for packet in viewer.poll(now: 0.021).datagrams { source.received(packet, now: 0.031) }
        XCTAssertEqual(source.peerLastDelivered, 100, "TCP can advance beyond the newest UDP picture")
        _ = source.send(picture: .init(micros: 101, follows: 100, payload: Data([1])), now: 0.032)
        for packet in source.poll(now: 0.032).datagrams { viewer.received(packet, now: 0.042) }
        let pending = viewer.poll(now: 0.042)
        if pending.datagrams.isEmpty { XCTAssertLessThanOrEqual(try XCTUnwrap(pending.wake), 0.052) }
    }

    func testIncompletePictureCountIsBoundedAndRefreshResumes() throws {
        let key = Data(repeating: 15, count: 32)
        let source = try LiveStreamDatagramLink(key: key, side: .source)
        let viewer = try LiveStreamDatagramLink(key: key, side: .viewer)
        // Each picture needs its missing predecessor. Keeping just the newest
        // 120 means advancing TCP to 1 cannot resurrect the discarded chain.
        for identity in 2...123 {
            let now = Double(identity) / 1000
            _ = source.send(picture: .init(micros: UInt64(identity), follows: UInt64(identity - 1), payload: Data([1])), now: now)
            for packet in source.poll(now: now).datagrams { viewer.received(packet, now: now) }
        }
        viewer.noteDelivered(micros: 1)
        XCTAssertEqual(viewer.lastDelivered, 1)
        _ = source.send(picture: .init(micros: 124, follows: 1, refresh: true, payload: Data([2])), now: 0.2)
        for packet in source.poll(now: 0.2).datagrams { viewer.received(packet, now: 0.2) }
        XCTAssertEqual(viewer.lastDelivered, 124)
        viewer.noteDelivered(micros: 1)
        XCTAssertEqual(viewer.lastDelivered, 124)
    }

    func testOldMistakenLossDoesNotEraseANewLoss() throws {
        let key = Data(repeating: 24, count: 32)
        let source = try LiveStreamDatagramLink(key: key, side: .source)
        let viewer = try LiveStreamDatagramSeal(key: key, side: .viewer)
        func acknowledge(_ range: ClosedRange<UInt64>, at now: Double) throws {
            var body = Data()
            body.datagramAppend(range.upperBound)
            body.datagramAppend(0, bytes: 4)
            body.datagramAppend(UInt64(now * 1_000_000))
            body.datagramAppend(1000)
            body.append(0); body.datagramAppend(0)
            body.datagramAppend(0) // Ordered message watermark is still zero.
            body.append(1); body.datagramAppend(range.lowerBound); body.datagramAppend(range.upperBound)
            var frames = Data([1]); frames.datagramFrame(1, body)
            source.received(try viewer.seal(frames), now: now)
        }
        for _ in 0..<4 { _ = source.send(message: 1, payload: Data([1]), now: 0) }
        XCTAssertEqual(source.poll(now: 0).datagrams.count, 4)
        try acknowledge(1...3, at: 0.02) // Packet zero is taken for lost.
        XCTAssertEqual(source.stats.packetsLost, 1)
        for _ in 0..<4 { _ = source.send(message: 1, payload: Data([1]), now: 1.2) }
        XCTAssertEqual(source.poll(now: 1.2).datagrams.count, 4)
        try acknowledge(5...7, at: 1.22) // A genuinely new loss, packet four.
        XCTAssertEqual(source.stats.fractionLost, 1.0 / 100, accuracy: 0.0001, "One of so few isn't one in four")
        try acknowledge(0...0, at: 1.23) // The old loss's one-second window has expired.
        XCTAssertEqual(source.stats.packetsLost, 1)
        XCTAssertEqual(source.stats.packetsMistaken, 1)
        XCTAssertEqual(source.stats.fractionLost, 1.0 / 100, accuracy: 0.0001,
                       "A late old packet must not cancel a recent different packet's loss")
    }

    /// Four mistakes made it wait longer, both by packets and by time; once the link behaves, both go
    /// all the way back.
    func testPatienceWearsOffWhole() throws {
        let key = Data(repeating: 25, count: 32)
        let source = try LiveStreamDatagramLink(key: key, side: .source)
        let viewer = try LiveStreamDatagramSeal(key: key, side: .viewer)
        func acknowledge(_ range: ClosedRange<UInt64>, at now: Double) throws {
            var body = Data()
            body.datagramAppend(range.upperBound)
            body.datagramAppend(0, bytes: 4)
            body.datagramAppend(UInt64(now * 1_000_000))
            body.datagramAppend(1000)
            body.append(0); body.datagramAppend(0)
            body.datagramAppend(0)
            body.append(1); body.datagramAppend(range.lowerBound); body.datagramAppend(range.upperBound)
            var frames = Data([1]); frames.datagramFrame(1, body)
            source.received(try viewer.seal(frames), now: now)
        }
        for _ in 0..<8 { _ = source.send(message: 1, payload: Data([1]), now: 0) }
        XCTAssertEqual(source.poll(now: 0).datagrams.count, 8)
        try acknowledge(4...7, at: 0.02)
        XCTAssertGreaterThan(source.stats.packetsLost, 0)
        for late in 0..<4 { try acknowledge(UInt64(late)...UInt64(late), at: 0.03 + Double(late) / 1000) }
        XCTAssertGreaterThan(source.patience, 3)
        XCTAssertGreaterThan(source.patientDelay, 0.2)
        for second in 1...40 { _ = source.poll(now: Double(second)) }
        XCTAssertEqual(source.patience, 3)
        XCTAssertEqual(source.patientDelay, 0.125)
    }

    func testRateControllerOnChangingCapacity() throws {
        let network = try DatagramNetwork(roundTrip: 0.040)
        network.bandwidth = 3_000_000
        let rate = LiveStreamDatagramRate(initialBitsPerSecond: 1_000_000, ceilingBitsPerSecond: 8_000_000)
        var samples: [(time: Double, queue: Double, target: Double)] = []
        network.source.onAcknowledgement = { acknowledgement in
            rate.acknowledged(acknowledgement, now: network.now, lossFraction: network.source.stats.fractionLost, moving: true)
            samples.append((network.now, rate.queueing, rate.target))
        }
        var next = 0.0
        network.run(until: 50) { network in
            network.bandwidth = network.now >= 12 && network.now < 26 ? 1_000_000 : 3_000_000
            network.source.pacingBitsPerSecond = rate.target * 1.2
            if network.now >= next {
                network.source.dropUnsent()
                network.picture(bytes: max(1, Int(rate.target / 8 / 60)))
                next += 1.0 / 60
            }
        }
        for (start, end, capacity) in [(8.0, 12.0, 3_000_000.0), (22, 26, 1_000_000), (46, 50, 3_000_000)] {
            let values = samples.filter { $0.time >= start && $0.time < end }
            let queue = network.percentile(values.map(\.queue), 0.5)
            let bytes = network.receivedBytes.filter { $0.time >= start && $0.time < end }.reduce(0) { $0 + $1.count }
            let utilization = Double(bytes) * 8 / (end - start) / capacity
            print("DATAGRAM capacity=\(capacity) window=\(start)-\(end) median_queue_ms=\(queue * 1000) utilization=\(utilization) target=\(network.percentile(values.map(\.target), 0.5))")
            XCTAssertLessThan(queue, 0.040)
            XCTAssertGreaterThanOrEqual(utilization, 0.70)
        }
    }

    /// A screen's pictures over a link of a given size: an opening burst, then as many bits as the
    /// rate allows, or fewer when the picture has less to say. Returns what became of it.
    private func screen(capacity: Double, loss: Double = 0, roundTrip: Double = 0.030, queue: Double = 0.200, from initial: Double = 1_500_000,
                        ceiling: Double = 8_000_000, seconds: Double = 20, opening: Int = 120_000,
                        wants: @escaping (Double) -> Double = { _ in .infinity })
    throws -> (rate: LiveStreamDatagramRate, network: DatagramNetwork, samples: [(time: Double, queue: Double, target: Double, loss: Double)]) {
        let network = try DatagramNetwork(roundTrip: roundTrip)
        network.bandwidth = capacity; network.loss = loss; network.maximumQueue = queue
        let rate = LiveStreamDatagramRate(initialBitsPerSecond: initial, ceilingBitsPerSecond: ceiling)
        var samples: [(time: Double, queue: Double, target: Double, loss: Double)] = []
        network.source.onAcknowledgement = { acknowledgement in
            rate.acknowledged(acknowledgement, now: network.now, lossFraction: network.source.stats.fractionLost, moving: true)
            samples.append((network.now, rate.queueing, rate.target, network.source.stats.fractionLost))
        }
        var next = 0.0, first = true
        network.run(until: seconds) { network in
            network.source.pacingBitsPerSecond = max(rate.target * 2.5, 2_500_000)
            network.source.steadyBitsPerSecond = rate.target * 1.25
            guard network.now >= next else { return }
            next += 1.0 / 30
            // As the Mac does: a picture waits while the last ones still have to go out.
            guard first || network.source.queuedBytes < max(12_000, Int(rate.target / 160)), rate.queueing < 0.2 else { return }
            let forPictures = rate.target * 0.95 * (1 - network.source.stats.spareShare)
            network.picture(bytes: first ? opening : max(200, Int(min(forPictures, wants(network.now)) / 8 / 30)))
            first = false
        }
        return (rate, network, samples)
    }

    /// A link of 5 Mbit/s that loses a few packets in a hundred was held at a sixth of itself, since the
    /// opening burst's cuts went below it and nothing rose again.
    private func usesALink(losing loss: Double) throws {
        let (rate, network, samples) = try screen(capacity: 5_000_000, loss: loss)
        let late = samples.filter { $0.time > 10 }
        let bytes = network.receivedBytes.filter { $0.time > 10 }.reduce(0) { $0 + $1.count }
        let used = Double(bytes) * 8 / 10 / 5_000_000, queue = network.percentile(late.map(\.queue), 0.5)
        let soon = samples.last { $0.time < 4 }?.target ?? 0
        print("RATE loss=\(loss) used=\(used) median_queue_ms=\(queue * 1000) target=\(rate.target) at_4s=\(soon) lowest=\(samples.map(\.target).min()!)")
        XCTAssertGreaterThan(used, 0.6)
        XCTAssertLessThan(queue, 0.040)
        XCTAssertGreaterThan(soon, 2_000_000)
    }
    func testALinkThatLosesNothingIsUsed() throws { try usesALink(losing: 0) }
    func testALinkThatLosesTwoInAHundredIsUsed() throws { try usesALink(losing: 0.02) }
    func testALinkThatLosesThreeOrFourInAHundredIsUsed() throws { try usesALink(losing: 0.035) }

    /// A link that holds hardly anything, sent whole pictures far faster than it goes: seven packets in
    /// ten were thrown away, each repair as fast as the first, and no picture ever arrived.
    func testABurstThatIsMostlyThrownAwayIsSentSlower() throws {
        let network = try DatagramNetwork(roundTrip: 0.040)
        network.bandwidth = 20_000_000
        network.maximumQueue = 0.008
        network.source.pacingBitsPerSecond = 100_000_000
        var next = 0.2, first: Double?
        network.run(until: 8) { network in
            if network.wantsRefresh { network.picture(bytes: 100_000, keyframe: true) }
            if network.now >= next {
                network.picture(bytes: 100_000, keyframe: network.delivered.isEmpty)
                next += 1
            }
            if first == nil, !network.delivered.isEmpty { first = network.now }
        }
        let delays = network.delivered.map(\.delay)
        print("PACE short queue first=\(first ?? -1) delivered=\(network.delivered.count)/\(network.identity) median_ms=\(network.percentile(delays, 0.5) * 1000) worst_ms=\((delays.max() ?? 0) * 1000) lost=\(network.source.stats.packetsLost) of \(network.source.stats.packetsSent) pace=\(network.source.pace)")
        XCTAssertLessThan(first ?? .infinity, 0.9)
        XCTAssertGreaterThanOrEqual(network.delivered.count, 7)
        XCTAssertLessThan(network.percentile(delays, 0.5), 0.140)
        XCTAssertLessThan(Double(network.source.stats.packetsLost), 0.25 * Double(network.source.stats.packetsSent))
    }

    /// A link that loses three in ten whatever it is given is not sent less for it.
    func testLossThatIsTheLinksOwnDoesNotSlowIt() throws {
        for loss in [0.035, 0.12, 0.30] {
            let network = try DatagramNetwork(roundTrip: 0.040)
            network.loss = loss
            network.source.pacingBitsPerSecond = 40_000_000
            var next = 0.0, paces: [Double] = []
            network.run(until: 10) { network in
                if network.wantsRefresh { network.picture(bytes: 20_000, keyframe: true) }
                if network.now >= next {
                    network.picture(bytes: 20_000, keyframe: network.delivered.isEmpty)
                    next += 1.0 / 30
                    paces.append(network.source.pace)
                }
            }
            let full = Double(paces.filter { $0 > 25_000_000 }.count) / Double(paces.count)
            print("PACE own loss=\(loss) at full pace \(full) of the time, lowest \(paces.min()!)")
            XCTAssertGreaterThan(full, 0.75, "loss \(loss)")
        }
    }

    /// Slowed by a bad moment, the pace comes back once the link is itself again.
    func testThePaceComesBack() throws {
        let network = try DatagramNetwork(roundTrip: 0.040)
        network.source.pacingBitsPerSecond = 40_000_000
        // A neighbour's download, say, leaves a tenth of the link and room for hardly a packet.
        network.bandwidth = 4_000_000
        network.maximumQueue = 0.004
        var next = 0.0
        network.run(until: 12) { network in
            if network.now >= 1.5 {
                network.bandwidth = 100_000_000
                network.maximumQueue = 0.150
            }
            if network.wantsRefresh { network.picture(bytes: 20_000, keyframe: true) }
            if network.now >= next {
                network.picture(bytes: 20_000, keyframe: network.delivered.isEmpty)
                next += 1.0 / 30
            }
            if network.now < 1.5, network.now > 1.4 { XCTAssertLessThan(network.source.pace, 20_000_000) }
        }
        print("PACE after a bad moment \(network.source.pace)")
        XCTAssertEqual(network.source.pace, 40_000_000, accuracy: 1)
    }

    /// A router that throws away what it has no room for before much of it has waited: a queue is
    /// never seen for what it is, so loss is the sign.
    func testALinkThatKeepsAShortQueueIsNotFlooded() throws {
        let (_, network, samples) = try screen(capacity: 3_000_000, queue: 0.040)
        let late = samples.filter { $0.time > 8 }
        let bytes = network.receivedBytes.filter { $0.time > 8 }.reduce(0) { $0 + $1.count }
        let used = Double(bytes) * 8 / 12 / 3_000_000
        let lost = network.percentile(late.map(\.loss), 0.5)
        print("RATE short queue used=\(used) median_loss=\(lost) target=\(network.percentile(late.map(\.target), 0.5))")
        XCTAssertGreaterThan(used, 0.5)
        XCTAssertLessThan(lost, 0.10)
    }

    /// Little moves for a while, and the target climbs past what the link carries, which nothing has
    /// shown; then everything moves. The queue goes again quickly, and the rate lands near the link's.
    func testMuchMovementAfterLittle() throws {
        let (_, network, samples) = try screen(capacity: 3_000_000, seconds: 20, wants: { $0 < 10 ? 300_000 : .infinity })
        XCTAssertGreaterThan(samples.last { $0.time < 10 }?.target ?? 0, 4_000_000, "It climbs while nothing is in the way")
        let waiting = samples.filter { $0.time > 11.5 && $0.queue > 0.060 }.count, all = samples.filter { $0.time > 11.5 }.count
        let lowest = samples.filter { $0.time > 10 }.map(\.target).min()!, settled = network.percentile(samples.filter { $0.time > 12 }.map(\.target), 0.5)
        print("RATE after little: waiting \(waiting) of \(all), lowest=\(lowest) settled=\(settled)")
        XCTAssertLessThan(Double(waiting), Double(all) * 0.25)
        XCTAssertGreaterThan(lowest, 1_400_000)
        XCTAssertGreaterThan(settled, 2_000_000)
    }

    /// What a step of sharpening showed the link to carry is where movement starts.
    func testARaiseIsKeptWithinTheCeiling() {
        let rate = LiveStreamDatagramRate(initialBitsPerSecond: 1_500_000, ceilingBitsPerSecond: 10_000_000)
        rate.raise(to: 6_000_000)
        XCTAssertEqual(rate.target, 6_000_000)
        rate.raise(to: 2_000_000)
        XCTAssertEqual(rate.target, 6_000_000)
        rate.raise(to: .infinity)
        XCTAssertEqual(rate.target, 6_000_000)
        rate.raise(to: 90_000_000)
        XCTAssertEqual(rate.target, 10_000_000)
    }

    /// A radio that looks away for a tenth of a second now and then, and a busy Mac that wakes late:
    /// single packets come very late, others in between don't, and the rate stays where it was. The
    /// same packets all late are a queue.
    func testLatePacketsAreNotAQueue() {
        func run(late: (Int) -> Bool) -> LiveStreamDatagramRate {
            let rate = LiveStreamDatagramRate(initialBitsPerSecond: 20_000_000, ceilingBitsPerSecond: 20_000_000)
            var arrived = 0.0
            for index in 0..<1000 {
                let sent = Double(index) * 0.010
                // Nothing overtakes: the one after a late one waits for it.
                arrived = max(arrived, sent + 0.020 + (index > 100 && late(index) ? 0.090 : 0))
                rate.acknowledged(.init(largest: .init(number: UInt64(index), bytes: 10_000, sent: sent, total: UInt64(index + 1) * 10_000),
                    arrivedMicros: UInt64((arrived + 500) * 1_000_000), totalBytes: UInt64(index + 1) * 10_000, lastDelivered: nil),
                    now: arrived + 0.020, lossFraction: 0, moving: true)
            }
            return rate
        }
        XCTAssertEqual(run { $0 % 25 == 0 }.target, 20_000_000, "One in twenty-five late, and those right behind it")
        let waiting = run { _ in true }
        XCTAssertLessThan(waiting.target, 12_000_000)
        XCTAssertEqual(waiting.capacity, 0, "It delivered all it was given, so what it carries isn't known")
    }

    func testRateDoesNotTreatAnIdleSourceAsCapacity() {
        let rate = LiveStreamDatagramRate(initialBitsPerSecond: 3_000_000, ceilingBitsPerSecond: 10_000_000)
        for index in 0..<100 {
            let sent = Double(index) * 0.1
            rate.acknowledged(.init(largest: .init(number: UInt64(index), bytes: 100, sent: sent, total: UInt64(index * 100)),
                arrivedMicros: UInt64((sent + 1000.02) * 1_000_000), totalBytes: UInt64(index * 100), lastDelivered: nil),
                now: sent + 0.04, lossFraction: 0.01, moving: false)
        }
        XCTAssertEqual(rate.target, 3_000_000)
        XCTAssertLessThan(rate.queueing, 0.000_01)
    }

    func testSealWindowAndHostileDatagrams() throws {
        let key = Data(repeating: 9, count: 32)
        let source = try LiveStreamDatagramSeal(key: key, side: .source)
        let viewer = try LiveStreamDatagramSeal(key: key, side: .viewer)
        let wrong = try LiveStreamDatagramSeal(key: Data(repeating: 8, count: 32), side: .viewer)
        XCTAssertThrowsError(try LiveStreamDatagramSeal(key: Data(), side: .source))
        XCTAssertThrowsError(try source.seal(Data(repeating: 0, count: 1177)))
        let packets = try (0..<5000).map { _ in try source.seal(Data([1, 2, 3])) }
        XCTAssertNotNil(viewer.open(packets[3000]))
        XCTAssertNotNil(viewer.open(packets[999]))
        XCTAssertNil(viewer.open(packets[999]))
        XCTAssertNil(wrong.open(packets[3001]))
        var changed = packets[3001]; changed[12] ^= 1
        XCTAssertNil(viewer.open(changed))
        XCTAssertNotNil(viewer.open(packets[3001]))
        XCTAssertNotNil(viewer.open(packets[4999]))
        XCTAssertNil(viewer.open(packets[0]))
        let link = try LiveStreamDatagramLink(key: key, side: .viewer)
        var callbacks = 0
        link.onPicture = { _ in callbacks += 1 }; link.onMessage = { _, _ in callbacks += 1 }
        var random = DatagramNetwork.Random(state: 91)
        let transaction = LiveStreamSTUN.request().transaction
        let parser = try LiveStreamDatagramLink(key: key, side: .viewer)
        parser.onPicture = { _ in XCTFail("Random plaintext delivered a picture") }
        parser.onMessage = { _, _ in XCTFail("Random plaintext delivered a message") }
        for index in 0..<100_000 {
            let length = Int(random.unit() * 1280)
            var bytes = Data((0..<length).map { _ in UInt8(random.unit() * 256) })
            if index % 4 == 0 { bytes = Data(packets[index % packets.count].prefix(index % 27)) }
            link.received(bytes, now: Double(index) / 1000)
            if index % 20 == 0 {
                parser.received(try source.seal(Data(bytes.prefix(1176))), now: Double(index) / 1000)
            }
            if index % 10 == 0 {
                let length = bytes.count - bytes.count % 4
                var header = Data([1, 1]); header.datagramAppend(UInt64(length), bytes: 2)
                header.append(contentsOf: [0x21, 0x12, 0xa4, 0x42]); header.append(transaction)
                bytes = header + bytes.prefix(length)
            }
            _ = LiveStreamSTUN.mappedAddress(in: bytes, transaction: transaction)
            _ = LiveStreamSTUN.isMessage(bytes)
        }
        XCTAssertNil(link.lastHeard)
        XCTAssertEqual(callbacks, 0)
        XCTAssertEqual(link.stats.packetsSent, 0)
        print("DATAGRAM hostile_inputs=100000 no_callbacks=true")
    }

    func testSTUNIPv4IPv6PaddingAndFallback() {
        let request = LiveStreamSTUN.request()
        XCTAssertTrue(LiveStreamSTUN.isMessage(request.message))
        XCTAssertNil(LiveStreamSTUN.mappedAddress(in: request.message, transaction: request.transaction))
        let mask = [UInt8]([0x21, 0x12, 0xa4, 0x42]) + request.transaction
        func reply(family: UInt8, address: [UInt8], obscured: Bool) -> Data {
            var value = Data([0, family]); value.datagramAppend(UInt64(3478 ^ (obscured ? 0x2112 : 0)), bytes: 2)
            value.append(contentsOf: address.enumerated().map { $0.element ^ (obscured ? mask[$0.offset] : 0) })
            var attributes = Data([0x80, 0x22, 0, 1, 65, 0, 0, 0])
            attributes.datagramAppend(obscured ? 0x0020 : 1, bytes: 2)
            attributes.datagramAppend(UInt64(value.count), bytes: 2); attributes.append(value)
            var message = Data([1, 1]); message.datagramAppend(UInt64(attributes.count), bytes: 2)
            message.append(contentsOf: mask.prefix(4)); message.append(request.transaction); message.append(attributes)
            return message
        }
        for obscured in [false, true] {
            let ipv4 = reply(family: 1, address: [192, 0, 2, 1], obscured: obscured)
            XCTAssertEqual(LiveStreamSTUN.mappedAddress(in: ipv4, transaction: request.transaction)?.host, "192.0.2.1")
            XCTAssertEqual(LiveStreamSTUN.mappedAddress(in: ipv4, transaction: request.transaction)?.port, 3478)
            let ipv6 = reply(family: 2, address: [0x20, 1, 0xd, 0xb8] + Array(repeating: 0, count: 11) + [1], obscured: obscured)
            XCTAssertEqual(LiveStreamSTUN.mappedAddress(in: ipv6, transaction: request.transaction)?.host, "2001:db8::1")
            for count in 0..<ipv6.count { XCTAssertNil(LiveStreamSTUN.mappedAddress(in: ipv6.prefix(count), transaction: request.transaction)) }
        }
    }

    func testRealDualStackSocketsFiveHundredEachWay() throws {
        let queue = DispatchQueue(label: "LiveStreamDatagramTests.socket")
        let done = expectation(description: "500 datagrams in each direction")
        done.expectedFulfillmentCount = 2
        try queue.sync {
            let first = try LiveStreamDatagramSocket(queue: queue)
            let second = try LiveStreamDatagramSocket(queue: queue)
            let firstAddress = try XCTUnwrap(LiveStreamDatagramSocket.Address(host: "127.0.0.1", port: first.localPort))
            let secondAddress = try XCTUnwrap(LiveStreamDatagramSocket.Address(host: "::1", port: second.localPort))
            var firstCount = 0; var secondCount = 0
            // A bounded ping-pong keeps this a socket test, not a kernel-buffer benchmark.
            first.onReceive = { data, _ in
                firstCount += 1
                if firstCount == 500 { first.close(); done.fulfill() }
                else { XCTAssertTrue(first.send(data, to: secondAddress)) }
            }
            second.onReceive = { data, _ in
                secondCount += 1
                XCTAssertTrue(second.send(data, to: firstAddress))
                if secondCount == 500 { second.close(); done.fulfill() }
            }
            XCTAssertTrue(first.send(Data(repeating: 42, count: 1000), to: secondAddress))
        }
        wait(for: [done], timeout: 5)
    }

    func testFragmentAndSealThroughput() throws {
        let source = try LiveStreamDatagramLink(key: Data(repeating: 1, count: 32), side: .source)
        source.pacingBitsPerSecond = 100_000_000
        let start = ProcessInfo.processInfo.systemUptime
        var packets = 0
        var now = 0.0
        for index in 0..<600 {
            _ = source.send(picture: .init(micros: UInt64(index), follows: nil,
                payload: Data(repeating: 0, count: 20_000_000 / 8 / 60)), now: now)
            while source.queuedBytes > 0 {
                packets += source.poll(now: now).datagrams.count
                now += 0.001
            }
            now = Double(index + 1) / 60
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("DATAGRAM throughput packets=\(packets) seconds=\(elapsed) packets_per_second=\(Double(packets) / elapsed) source_mbit=20")
        XCTAssertGreaterThan(packets, 24_000)
    }
}
