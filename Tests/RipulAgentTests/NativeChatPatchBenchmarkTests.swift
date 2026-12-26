import XCTest
import QuartzCore
@testable import RipulAgentCore
@testable import RipulCmsUI

/// Measuring, on purpose (`RIPUL_PATCH_BENCH=1`): what one streamed update costs the
/// store in a long chat, by kind, and how much of it is the row builder. On Peter's
/// iPhone 17 Pro Max at 255 rows an update took about 3.9 ms in the store
/// (11 November 2026).
@MainActor
final class NativeChatPatchBenchmarkTests: XCTestCase {
    private static func tool(_ id: String, at ms: Double, status: String = "pending") -> [String: Any] {
        ["messageId": id, "chatId": "bench", "role": "assistant", "content": "", "timestamp": ms,
         "toolCall": ["id": id, "toolName": "Bash", "label": "Run", "rendererName": "Bash:ls", "status": status]]
    }

    private static func chat(turns: Int) -> [[String: Any]] {
        var entries: [[String: Any]] = []
        var t = 1_000_000.0
        for turn in 0..<turns {
            entries.append(["messageId": "u\(turn)", "chatId": "bench", "role": "user", "content": "Question \(turn) about the chat.", "timestamp": t])
            t += 1000
            for call in 0..<3 {
                entries.append(tool("t\(turn)-\(call)", at: t, status: "success"))
                t += 1000
            }
            entries.append(["messageId": "a\(turn)", "chatId": "bench", "role": "assistant",
                            "content": String(repeating: "A reply with some length to it. ", count: 12), "timestamp": t])
            t += 1000
        }
        return entries
    }

    private func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    func testWhatAStreamedUpdateCostsTheStore() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RIPUL_PATCH_BENCH"] == "1", "a measuring run, on purpose")
        let store = NativeChatMessageStore()
        let entries = Self.chat(turns: 60)
        store.applyBackfill(entries, chatId: "bench")
        print("[PATCHBENCH] messages=\(store.messages.count) rows=\(store.rows.count)")
        var t = (entries.last?["timestamp"] as? Double ?? 0) + 1000
        // The turn in progress: a question, then tools arriving and finishing, then text.
        store.applyPatch([["messageId": "live-u", "chatId": "bench", "role": "user", "content": "Go on.", "timestamp": t]], chatId: "bench")
        t += 1000

        var add: [Double] = [], finish: [Double] = [], stream: [Double] = []
        for i in 0..<40 {
            let id = "live-t\(i)"
            var started = CACurrentMediaTime()
            store.applyPatch([Self.tool(id, at: t)], chatId: "bench")
            add.append((CACurrentMediaTime() - started) * 1000)
            started = CACurrentMediaTime()
            store.applyPatch([Self.tool(id, at: t, status: "success")], chatId: "bench")
            finish.append((CACurrentMediaTime() - started) * 1000)
            t += 1000
        }
        let replyAt = t
        for i in 0..<40 {
            let started = CACurrentMediaTime()
            store.applyPatch([["messageId": "live-a", "chatId": "bench", "role": "assistant",
                               "content": String(repeating: "Streaming words. ", count: 10 + i), "timestamp": replyAt]], chatId: "bench")
            stream.append((CACurrentMediaTime() - started) * 1000)
        }
        print(String(format: "[PATCHBENCH] rows=%d  tool arrives %.3f ms  tool finishes %.3f ms  text grows %.3f ms (medians of 40)",
                     store.rows.count, median(add), median(finish), median(stream)))

        // The row builder alone, as a finishing tool calls it.
        var build: [Double] = []
        let messages = store.messages, rows = store.rows
        for _ in 0..<40 {
            let started = CACurrentMediaTime()
            _ = NativeChatMessageStore.buildRowsWithDirtyIds(from: messages, previousRows: rows, dirtyMessageIds: [messages.last!.id])
            build.append((CACurrentMediaTime() - started) * 1000)
        }
        // Every row compared in full with an equal copy held apart (what finding the
        // changed rows costs), and the maps the builder makes of the previous rows.
        let copy = rows.map { row -> NativeChatRow in row }
        var rowsCompare: [Double] = [], maps: [Double] = []
        for _ in 0..<40 {
            var started = CACurrentMediaTime()
            var differing = 0
            for (a, b) in zip(copy, rows) where a != b { differing += 1 }
            rowsCompare.append((CACurrentMediaTime() - started) * 1000)
            started = CACurrentMediaTime()
            var byId: [String: NativeChatRow] = [:]
            var groupByCallIds: [[String]: NativeChatToolGroup] = [:]
            for row in rows {
                byId[row.id] = row
                if case .toolGroup(let group) = row { groupByCallIds[group.allCallIds] = group }
            }
            maps.append((CACurrentMediaTime() - started) * 1000)
            XCTAssertEqual(differing, 0)
        }
        print(String(format: "[PATCHBENCH] buildRowsWithDirtyIds %.3f ms  every row compared %.3f ms  previous-row maps %.3f ms (medians of 40)",
                     median(build), median(rowsCompare), median(maps)))
    }
}
