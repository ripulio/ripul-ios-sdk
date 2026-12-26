import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulLiveStream

final class LiveStreamDatagramFlightTests: XCTestCase {
    private typealias Flight = LiveStreamDatagramFlight<Int>

    private func packet(_ number: UInt64, _ sent: TimeInterval) -> LiveStreamDatagramRate.Packet {
        .init(number: number, bytes: 100, sent: sent, total: number * 100)
    }

    /// Against a dictionary that does the same the slow way: sent, answered in ranges that repeat and
    /// come late, given up from the oldest, forgotten with time, with gaps in the numbers.
    func testAgreesWithTheSlowWay() {
        for seed in 1...20 {
            var random = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
            func roll(_ below: Int) -> Int {
                random ^= random << 13; random ^= random >> 7; random ^= random << 17
                return Int(random % UInt64(below))
            }
            var flight = Flight(), waiting: [UInt64: TimeInterval] = [:], lost: [UInt64: TimeInterval] = [:]
            var next = UInt64(roll(5000)), now = 0.0, sent: [UInt64] = []
            for _ in 0..<4000 {
                now += Double(roll(10)) / 1000
                switch roll(10) {
                case 0..<6:
                    if roll(50) == 0 { next += UInt64(roll(3)) }
                    let wants = roll(4) > 0
                    flight.sent(packet(next, now), fragments: [Int(next)], wantsAnswer: wants)
                    if wants { waiting[next] = now }
                    sent.append(next)
                    next += 1
                case 6, 7:
                    guard !sent.isEmpty else { continue }
                    // A few ranges, newest first, that may reach back far beyond what is still waiting.
                    var ranges: [ClosedRange<UInt64>] = [], top = sent[sent.count - 1 - roll(min(20, sent.count))]
                    for _ in 0...roll(3) {
                        let low = top - min(top, UInt64(roll(40)))
                        ranges.append(low...top)
                        guard low > 5 else { break }
                        top = low - 2 - UInt64(roll(3))
                    }
                    let (had, mistaken) = flight.answered(ranges)
                    let expected = waiting.keys.filter { number in ranges.contains { $0.contains(number) } }.sorted()
                    let late = lost.keys.filter { number in ranges.contains { $0.contains(number) } }.sorted()
                    XCTAssertEqual(had.map(\.packet.number), expected)
                    XCTAssertEqual(had.flatMap(\.fragments), expected.map { Int($0) })
                    XCTAssertEqual(mistaken.map(\.packet.number), late)
                    expected.forEach { waiting[$0] = nil }
                    late.forEach { lost[$0] = nil }
                case 8:
                    if let oldest = flight.oldest {
                        flight.giveUpOldest()
                        lost[oldest.packet.number] = waiting.removeValue(forKey: oldest.packet.number)
                    }
                default:
                    flight.forget(before: now - 3, lostBefore: now - 1)
                    waiting = waiting.filter { $0.value >= now - 3 }
                    lost = lost.filter { $0.value >= now - 1 }
                }
                XCTAssertEqual(flight.oldest?.packet.number, waiting.keys.min())
                XCTAssertEqual(Set(flight.lost.keys), Set(lost.keys))
            }
            var all: [UInt64] = []
            flight.forEach { all.append($0.packet.number); return true }
            XCTAssertEqual(all, waiting.keys.sorted())
            for number in sent.suffix(100) { XCTAssertEqual(flight.packet(number)?.number, number) }
        }
    }

    func testAPacketFromLongAgoIsNotMistakenForANewOne() {
        var flight = Flight()
        for number in 0..<300 { flight.sent(packet(UInt64(number), 0), fragments: [], wantsAnswer: false) }
        XCTAssertNil(flight.packet(10), "Its place has been taken by a later one")
        XCTAssertEqual(flight.packet(299)?.number, 299)
        XCTAssertNil(flight.oldest)
    }
}
