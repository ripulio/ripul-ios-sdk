import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A change near the end rebuilds the rows from there and keeps the rest
/// (`NativeChatMessageStore.rebuildRows`). Whatever the change, the rows must be the
/// rows a full rebuild makes from the same messages and the same previous rows: random
/// chats, changed the ways a working agent and the page change them, compared after
/// every change.
@MainActor
final class NativeChatTailRebuildTests: XCTestCase {
    /// A small, seeded generator, so a failure can be run again.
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

    private func tool(_ id: String, at ms: Double, status: String, thinking: String? = nil) -> [String: Any] {
        var entry: [String: Any] = ["messageId": id, "chatId": "c", "role": "assistant", "content": "", "timestamp": ms,
                                    "toolCall": ["id": id, "toolName": "Bash", "label": "Run", "rendererName": "Bash:ls", "status": status]]
        if let thinking { entry["thinking"] = ["content": thinking, "isStreaming": false] }
        return entry
    }

    private func check(_ store: NativeChatMessageStore, against previous: [NativeChatRow], _ step: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let full = NativeChatMessageStore.buildRowsWithDirtyIds(from: store.messages, previousRows: previous, dirtyMessageIds: nil).rows
        XCTAssertEqual(store.rows.map(\.id), full.map(\.id), "row ids after \(step)", file: file, line: line)
        XCTAssertEqual(store.rows, full, "rows after \(step)", file: file, line: line)
        if let starts = store.rowStarts {
            XCTAssertEqual(starts.count, store.rows.count, "a start for every row after \(step)", file: file, line: line)
            XCTAssertEqual(starts, NativeChatMessageStore.buildRowsAndStarts(from: store.messages).starts,
                           "starts after \(step)", file: file, line: line)
        }
    }

    func testEveryChangeMakesTheRowsAFullRebuildMakes() {
        for seed in 1...12 {
            var random = Seeded(state: UInt64(seed))
            let store = NativeChatMessageStore()
            var t = 1_000_000.0
            var entries: [[String: Any]] = []
            for turn in 0..<8 {
                entries.append(["messageId": "u\(turn)", "chatId": "c", "role": "user", "content": "Question \(turn)", "timestamp": t])
                t += 1000
                for call in 0..<Int.random(in: 1...4, using: &random) {
                    entries.append(tool("t\(turn)-\(call)", at: t, status: "success"))
                    t += 1000
                }
                entries.append(["messageId": "a\(turn)", "chatId": "c", "role": "assistant", "content": "Answer \(turn)", "timestamp": t])
                t += 1000
            }
            store.applyBackfill(entries, chatId: "c")

            var openTools: [String] = []
            var streaming: (id: String, at: Double, words: Int)? = nil
            for step in 0..<120 {
                let previous = store.rows
                let label = "seed \(seed) step \(step)"
                switch Int.random(in: 0..<10, using: &random) {
                case 0:
                    // A question, sometimes after more than an hour.
                    t += Bool.random(using: &random) ? 4_000_000 : 1000
                    store.applyPatch([["messageId": "q\(step)", "chatId": "c", "role": "user", "content": "More", "timestamp": t]], chatId: "c")
                    streaming = nil
                case 1, 2, 3:
                    // A tool starts, sometimes with thinking.
                    t += 1000
                    let id = "x\(step)"
                    openTools.append(id)
                    let thinking = Int.random(in: 0..<4, using: &random) == 0 ? "Thinking about it" : nil
                    store.applyPatch([tool(id, at: t, status: "pending", thinking: thinking)], chatId: "c")
                    streaming = nil
                case 4, 5:
                    // A tool finishes.
                    if let id = openTools.randomElement(using: &random), let index = store.messages.firstIndex(where: { $0.id == id }) {
                        openTools.removeAll { $0 == id }
                        store.applyPatch([tool(id, at: store.messages[index].timestamp, status: "success")], chatId: "c")
                    }
                case 6, 7:
                    // A reply streams.
                    if var current = streaming {
                        current.words += 3
                        streaming = current
                    } else {
                        t += 1000
                        streaming = ("r\(step)", t, 2)
                    }
                    if let current = streaming {
                        store.applyPatch([["messageId": current.id, "chatId": "c", "role": "assistant",
                                           "content": String(repeating: "word ", count: current.words), "timestamp": current.at]], chatId: "c")
                    }
                case 8:
                    // Something the chat does not show, or a status, between tools.
                    t += 1000
                    let kind = Int.random(in: 0..<3, using: &random)
                    let entry: [String: Any]
                    switch kind {
                    case 0: entry = ["messageId": "h\(step)", "chatId": "c", "role": "assistant", "content": "hidden", "timestamp": t, "hiddenInChat": true]
                    case 1: entry = ["messageId": "m\(step)", "chatId": "c", "role": "assistant", "content": "", "method": "cli.compact", "timestamp": t]
                    default: entry = ["messageId": "n\(step)", "chatId": "c", "role": "user", "content": "A note", "method": "user-note", "timestamp": t]
                    }
                    store.applyPatch([entry], chatId: "c")
                    streaming = nil
                default:
                    // One added the other way.
                    t += 1000
                    store.applyAdd(["messageId": "d\(step)", "chatId": "c", "role": "assistant", "content": "Done \(step)", "timestamp": t])
                    streaming = nil
                }
                check(store, against: previous, label)
            }
            XCTAssertGreaterThan(store.tailRebuildCount, 20, "seed \(seed): the changes near the end rebuilt only the end")
        }
    }

    func testAToolFinishingRebuildsOnlyTheEnd() {
        let store = NativeChatMessageStore()
        var entries: [[String: Any]] = []
        for turn in 0..<30 {
            entries.append(["messageId": "u\(turn)", "chatId": "c", "role": "user", "content": "Q", "timestamp": Double(turn) * 10_000 + 1])
            entries.append(tool("t\(turn)", at: Double(turn) * 10_000 + 2, status: "success"))
            entries.append(["messageId": "a\(turn)", "chatId": "c", "role": "assistant", "content": "A", "timestamp": Double(turn) * 10_000 + 3])
        }
        store.applyBackfill(entries, chatId: "c")
        let before = store.rows
        store.applyPatch([tool("live", at: 400_000, status: "pending")], chatId: "c")
        store.applyPatch([tool("live", at: 400_000, status: "success")], chatId: "c")
        XCTAssertEqual(store.tailRebuildCount, 2)
        XCTAssertEqual(Array(store.rows.prefix(before.count)), before, "the rows before the change are the same rows")
        XCTAssertEqual(store.rows.count, before.count + 1)
    }
}
