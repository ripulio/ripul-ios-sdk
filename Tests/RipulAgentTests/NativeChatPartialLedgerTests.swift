import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// The ledger finds the heights and positions again only for the rows a streamed update
/// changed or added, and for the rows a measurement or a missing slot touched
/// (`NativeChatWindowModel.updateRows`, `rebuild(changedIndices:)`). Whatever the
/// sequence, it must hold what a ledger rebuilding every row holds: random rows,
/// changed, added, measured and found without slots as the owned list does, compared
/// after every step.
final class NativeChatPartialLedgerTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func same(_ partial: NativeChatWindowModel, _ full: NativeChatWindowModel, _ step: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(partial.descriptors, full.descriptors, "descriptors after \(step)", file: file, line: line)
        XCTAssertEqual(partial.heights, full.heights, "heights after \(step)", file: file, line: line)
        XCTAssertEqual(partial.prefix, full.prefix, "positions after \(step)", file: file, line: line)
        XCTAssertEqual(partial.totalHeight, full.totalHeight, "total height after \(step)", file: file, line: line)
        XCTAssertEqual(partial.structureGeneration, full.structureGeneration, "structure after \(step)", file: file, line: line)
        let count = full.descriptors.count
        guard count > 0 else { return }
        for range in [0..<count, 0..<min(count, 3), max(0, count - 4)..<count, (count / 2)..<count] where !range.isEmpty {
            let a = partial.geometry(for: range), b = full.geometry(for: range)
            XCTAssertEqual(a.top, b.top, "band \(range) top after \(step)", file: file, line: line)
            XCTAssertEqual(a.bottom, b.bottom, "band \(range) bottom after \(step)", file: file, line: line)
            XCTAssertEqual(a.totalHeight, b.totalHeight, "band \(range) total after \(step)", file: file, line: line)
        }
        for index in 0..<count {
            XCTAssertEqual(partial.hasSlot(at: index), full.hasSlot(at: index), "slot \(index) after \(step)", file: file, line: line)
        }
    }

    func testPartialRebuildsHoldWhatFullRebuildsHold() {
        for seed in 1...16 {
            var random = Seeded(state: UInt64(seed) &* 7919)
            var partial = NativeChatWindowModel(layout: .init(width: 390))
            var full = NativeChatWindowModel(layout: .init(width: 390))
            full.partialRebuilds = false
            let kinds = ["user", "assistant", "tools", "gap"]
            var rows: [NativeChatWindowModel.Descriptor] = (0..<Int.random(in: 20...60, using: &random)).map {
                .init(id: "r\($0)", revision: 1, kind: kinds[$0 % kinds.count], estimate: CGFloat(30 + ($0 * 13) % 90))
            }
            partial.update(rows)
            full.update(rows)
            var revision: UInt64 = 1
            var next = rows.count
            for step in 0..<200 {
                let label = "seed \(seed) step \(step)"
                switch Int.random(in: 0..<10, using: &random) {
                case 0, 1, 2:
                    // A row changed where it is: a new revision.
                    let index = Int.random(in: 0..<rows.count, using: &random)
                    revision &+= 1
                    let old = rows[index]
                    rows[index] = .init(id: old.id, revision: revision, kind: old.kind, estimate: old.estimate)
                    partial.updateRows(changed: [(index, rows[index])], appended: [])
                    full.update(rows)
                case 3, 4:
                    // Rows added at the end, sometimes with the last row changed too.
                    var changed: [(index: Int, descriptor: NativeChatWindowModel.Descriptor)] = []
                    if Bool.random(using: &random), let last = rows.indices.last {
                        revision &+= 1
                        let old = rows[last]
                        rows[last] = .init(id: old.id, revision: revision, kind: old.kind, estimate: old.estimate)
                        changed.append((last, rows[last]))
                    }
                    var added: [NativeChatWindowModel.Descriptor] = []
                    for _ in 0..<Int.random(in: 1...3, using: &random) {
                        added.append(.init(id: "r\(next)", revision: 1, kind: kinds[next % kinds.count], estimate: CGFloat(40 + next % 70)))
                        next += 1
                    }
                    rows.append(contentsOf: added)
                    partial.updateRows(changed: changed, appended: added)
                    full.update(rows)
                case 5, 6, 7:
                    // Mounted rows measured, a batch at a time.
                    let indices = (0..<Int.random(in: 1...4, using: &random)).map { _ in Int.random(in: 0..<rows.count, using: &random) }
                    let batch = indices.map { (partial.key(for: rows[$0]), CGFloat(Int.random(in: 20...300, using: &random))) }
                    let fullBatch = indices.enumerated().map { (full.key(for: rows[$0.element]), batch[$0.offset].1) }
                    partial.measure(batch)
                    full.measure(fullBatch)
                case 8:
                    // A mounted row with no slot.
                    let index = Int.random(in: 0..<rows.count, using: &random)
                    partial.setNoSlot([partial.key(for: rows[index])])
                    full.setNoSlot([full.key(for: rows[index])])
                default:
                    // Something only a full update does: a row removed.
                    if rows.count > 5 {
                        rows.remove(at: Int.random(in: 0..<rows.count, using: &random))
                        partial.update(rows)
                        full.update(rows)
                    }
                }
                same(partial, full, label)
            }
        }
    }

    func testAnUpdateTouchesOnlyItsRow() {
        var subject = NativeChatWindowModel(layout: .init(width: 390))
        let rows: [NativeChatWindowModel.Descriptor] = (0..<300).map { .init(id: "r\($0)", revision: 1, kind: "message", estimate: 80) }
        subject.update(rows)
        let before = subject.heights
        subject.updateRows(changed: [(299, .init(id: "r299", revision: 2, kind: "message", estimate: 120))], appended: [])
        XCTAssertEqual(Array(subject.heights.prefix(299)), Array(before.prefix(299)))
        XCTAssertEqual(subject.heights[299], 120, "a new revision, never measured, takes its own estimate, as a full rebuild gives it")
        XCTAssertEqual(subject.totalHeight, CGFloat(299) * 80 + 120 + CGFloat(299) * subject.configuration.spacing)
        // Measured, the row's height moves only the positions after it.
        subject.measure(200, for: subject.key(for: subject.descriptors[150]))
        XCTAssertEqual(subject.prefix[150], before.prefix(150).reduce(0) { $0 + $1 + subject.configuration.spacing })
        XCTAssertEqual(subject.heights[150], 200)
    }
}
