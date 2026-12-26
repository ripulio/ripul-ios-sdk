import XCTest
import QuartzCore
@testable import RipulAgentCore
@testable import RipulLiveStream
@testable import RipulUI

@MainActor
final class NativeChatOlderPageReuseTests: XCTestCase {
    private func message(_ id: String, at time: Double, role: String = "assistant", text: String = "Reply") -> [String: Any] {
        ["messageId": id, "chatId": "c", "role": role, "content": text, "timestamp": time]
    }

    private func tool(_ id: String, at time: Double) -> [String: Any] {
        ["messageId": id, "chatId": "c", "role": "assistant", "content": "", "timestamp": time,
         "toolCall": ["id": id, "toolName": "Read", "label": "Read", "rendererName": "Read", "status": "success"]]
    }

    private func withIncrementalRows(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let keys = [NativeChatPerformance.allKey, NativeChatPerformance.key(.incrementalRows),
                    NativeChatPerformance.key(.splitTallMessages)]
        let saved = keys.map { defaults.object(forKey: $0) }
        let previous = NativeChatPerformance.debugReuseOlderPageRows
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            NativeChatPerformance.notifyChanged()
            NativeChatPerformance.debugReuseOlderPageRows = previous
        }
        for key in keys { defaults.set(true, forKey: key) }
        NativeChatPerformance.notifyChanged()
        try body()
    }

    private func pair(_ entries: [[String: Any]], windowStart: Double? = nil) -> (NativeChatMessageStore, NativeChatMessageStore) {
        let candidate = NativeChatMessageStore(), control = NativeChatMessageStore()
        candidate.applyBackfill(entries, truncatedCount: 100, chatId: "c", historyWindowStart: windowStart)
        control.applyBackfill(entries, truncatedCount: 100, chatId: "c", historyWindowStart: windowStart)
        return (candidate, control)
    }

    private func apply(_ entries: [[String: Any]], to candidate: NativeChatMessageStore,
                       control: NativeChatMessageStore, removing: [String] = [], knownDirty: Bool = false,
                       windowStart: Double? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        let before = Dictionary(uniqueKeysWithValues: candidate.rows.map { ($0.id, $0) })
        NativeChatPerformance.debugReuseOlderPageRows = false
        control.applyPatch(entries, removedIds: removing, truncatedCount: 50, chatId: "c", historyWindowStart: windowStart)
        NativeChatPerformance.debugReuseOlderPageRows = true
        candidate.applyPatch(entries, removedIds: removing, truncatedCount: 50, chatId: "c", historyWindowStart: windowStart)
        XCTAssertEqual(candidate.messages, control.messages, file: file, line: line)
        XCTAssertEqual(candidate.rows, control.rows, file: file, line: line)
        XCTAssertEqual(candidate.rowStarts, control.rowStarts, file: file, line: line)
        XCTAssertEqual(candidate.truncatedCount, control.truncatedCount, file: file, line: line)
        for row in control.rows {
            XCTAssertEqual(candidate.resolveWebRowId(forNativeRowId: row.id),
                           control.resolveWebRowId(forNativeRowId: row.id), file: file, line: line)
        }
        for message in control.messages {
            XCTAssertEqual(candidate.resolveNativeRowId(forWebRowId: message.id),
                           control.resolveNativeRowId(forWebRowId: message.id), file: file, line: line)
        }
        if knownDirty {
            let changed = Set(candidate.rows.filter { before[$0.id] != $0 }.map(\.id))
            let removed = Set(before.keys).subtracting(candidate.rows.map(\.id))
            XCTAssertEqual(candidate.lastChangedRowIds, changed.union(removed),
                           "Older pages must preserve exact dirty-row information", file: file, line: line)
        }
    }

    func testOlderPagesKeepToolBoundariesGapsAndSubsequentStreamingIdentical() {
        withIncrementalRows {
            let (candidate, control) = pair([
                tool("head-1", at: 10_000_000), tool("head-2", at: 10_000_001),
                message("question", at: 10_000_100, role: "user"),
                tool("kept", at: 10_000_101), message("reply", at: 10_000_200)
            ])
            // Unsorted history, equal timestamps, a gap, and a tool group that joins
            // the existing first group. Its stable ID must not be stolen by a new group.
            apply([tool("boundary", at: 9_999_999),
                   message("old-q", at: 1_000, role: "user"),
                   tool("tie-a", at: 2_000), tool("tie-b", at: 2_000),
                   message("old-a", at: 3_000)],
                  to: candidate, control: control, knownDirty: true)
            XCTAssertFalse(candidate.lastChangedRowIds?.contains("toolGroup:kept") ?? true)
            XCTAssertEqual(candidate.messages.filter { $0.timestamp == 2_000 }.map(\.id), ["tie-a", "tie-b"])

            apply([message("earlier", at: 500, role: "user"), tool("earlier-tool", at: 600)],
                  to: candidate, control: control, knownDirty: true)
            // Row-start message indices must still be correct for later tail updates.
            apply([message("stream", at: 11_000_000, text: "One")], to: candidate, control: control)
            apply([message("stream", at: 11_000_000, text: "One two three")], to: candidate, control: control)
            XCTAssertGreaterThan(candidate.tailRebuildCount, 0)
        }
    }

    func testMixedPatchesTimestampChangesAndDuplicateIdsMatchTheOriginalPath() {
        withIncrementalRows {
            let (candidate, control) = pair([
                message("first", at: 10_000, role: "user"), tool("tool", at: 11_000),
                message("last", at: 12_000)
            ])
            apply([message("older", at: 9_000), message("last", at: 12_000, text: "Edited")],
                  to: candidate, control: control)
            apply([message("equal", at: 9_000), message("first", at: 20_000, role: "user")],
                  to: candidate, control: control)
            apply([message("past", at: 8_000)], to: candidate, control: control, removing: ["tool"])
            apply([message("duplicate", at: 7_000, text: "First copy"),
                   message("duplicate", at: 6_000, text: "Final copy")],
                  to: candidate, control: control, knownDirty: true)
            XCTAssertEqual(candidate.messages.first?.content, "Final copy")
        }
    }

    func testOlderWindowPagesMergeAroundStrayRecordsAndKeepTheUnchangedRows() {
        withIncrementalRows {
            var start = message("start", at: 100)
            start["method"] = "start"
            var hidden = message("hidden-stray", at: 2_000)
            hidden["hiddenInChat"] = true
            let (candidate, control) = pair([
                start, tool("stray-tool", at: 1_500), hidden,
                message("window-question", at: 10_000_000, role: "user"),
                tool("kept", at: 10_000_001), message("reply", at: 10_000_002)
            ], windowStart: 10_000_000)
            apply([tool("boundary", at: 9_999_999), tool("older-tool", at: 1_000),
                   message("equal-to-stray", at: 1_500), tool("equal-to-hidden", at: 2_000),
                   message("old-question", at: 3_000, role: "user")],
                  to: candidate, control: control, knownDirty: true, windowStart: 1_000)
            XCTAssertEqual(candidate.messages.filter { $0.timestamp == 1_500 }.map(\.id),
                           ["stray-tool", "equal-to-stray"], "Existing equal timestamps stay before new ones")
            XCTAssertFalse(candidate.lastChangedRowIds?.contains("toolGroup:kept") ?? true)

            apply([tool("earlier-tool", at: 500), message("equal-to-start", at: 100)],
                  to: candidate, control: control, knownDirty: true, windowStart: 100)
            XCTAssertEqual(candidate.messages.filter { $0.timestamp == 100 }.map(\.id), ["start", "equal-to-start"])
            apply([message("stream", at: 11_000_000, text: "One")], to: candidate, control: control)
            apply([message("stream", at: 11_000_000, text: "One two")], to: candidate, control: control)
            XCTAssertGreaterThan(candidate.tailRebuildCount, 0)
        }
    }

    func testOlderWindowPagesWithoutAStableSuffixAndWithDuplicatesMatchFullRebuilds() {
        withIncrementalRows {
            let (candidate, control) = pair([message("start", at: 100), tool("stray", at: 200)],
                                             windowStart: 10_000)
            // The page can follow all retained records. There is no suffix to keep.
            apply([tool("older", at: 800), tool("older-2", at: 900)],
                  to: candidate, control: control, knownDirty: true, windowStart: 800)
            apply([message("duplicate", at: 600, text: "First copy"),
                   message("duplicate", at: 500, text: "Final copy")],
                  to: candidate, control: control, knownDirty: true, windowStart: 500)
            XCTAssertEqual(candidate.messages.first { $0.id == "duplicate" }?.content, "Final copy")
        }
    }

    func testPrependingAtDifferentRowBoundariesKeepsRowsAndLinksIdentical() {
        func entry(_ id: String, at time: Double, kind: Int) -> [String: Any] {
            var result = message(id, at: time)
            switch kind % 8 {
            case 0: result = tool(id, at: time)
            case 1:
                result = tool(id, at: time)
                result["thinking"] = ["content": "Planning the tool", "isStreaming": false]
            case 2:
                result = message(id, at: time, role: "user",
                                 text: String(repeating: "A long paragraph in this question. ", count: 300))
            case 3: result["hiddenInChat"] = true
            case 4: result["mergedIntoQuestionId"] = "question"
            case 5: result["method"] = "cli.compact"
            case 6:
                result["method"] = "user-note"
                result["thinking"] = ["content": "Thinking before the note", "isStreaming": false]
            default: break
            }
            return result
        }
        withIncrementalRows {
            for kind in 0..<16 {
                let oldRecord = kind >= 8 ? [entry("retained-start", at: 100, kind: kind)] : []
                let entries = oldRecord + (0..<18).map { entry("m\($0)", at: 10_000_000 + Double($0), kind: kind + $0) }
                let (candidate, control) = pair(entries, windowStart: oldRecord.isEmpty ? nil : 10_000_000)
                for page in 0..<5 {
                    let older = (0..<6).reversed().map {
                        entry("p\(page)-\($0)", at: 9_000_000 - Double(page) * 100_000 + Double($0), kind: page + $0)
                    }
                    apply(older, to: candidate, control: control, knownDirty: true,
                          windowStart: 9_000_000 - Double(page) * 100_000)
                }
                apply([message("stream", at: 11_000_000, text: "Still streaming")], to: candidate, control: control)
                apply([message("stream", at: 11_000_000, text: "Still streaming correctly")], to: candidate, control: control)
            }
        }
    }

    func testMissingBoundaryAndGeneratedIdCollisionsUseFullRebuildSemantics() {
        withIncrementalRows {
            let (tools, originalTools) = pair([tool("one", at: 10_000), tool("two", at: 11_000)])
            apply([tool("older", at: 9_000)], to: tools, control: originalTools, knownDirty: true)

            let (zeroTime, originalZeroTime) = pair([
                message("zero", at: 0, role: "user"), tool("tool", at: 1), message("reply", at: 2)
            ])
            apply([message("negative", at: -1_000, role: "user")],
                  to: zeroTime, control: originalZeroTime, knownDirty: true)

            let (collision, originalCollision) = pair([
                message("first", at: 10_000, role: "user"), tool("kept", at: 11_000), message("last", at: 12_000)
            ])
            apply([message("toolGroup:kept", at: 9_000)], to: collision, control: originalCollision)
            XCTAssertNil(collision.rowStarts, "Duplicate generated row IDs retain the full builder's fallback")
            apply([message("earlier", at: 8_000)], to: collision, control: originalCollision)

            let (windowCollision, originalWindowCollision) = pair([
                message("start", at: 100), message("first", at: 10_000, role: "user"),
                tool("kept", at: 11_000), message("last", at: 12_000)
            ], windowStart: 10_000)
            apply([message("toolGroup:kept", at: 9_000)],
                  to: windowCollision, control: originalWindowCollision, windowStart: 9_000)
            XCTAssertNil(windowCollision.rowStarts)
        }
    }

    func testWhatAnOlderPageCostsTheStore() throws {
        try benchmarkOlderPage(withOldStartRecord: false)
    }

    func testWhatAnOlderWindowPageCostsTheStore() throws {
        try benchmarkOlderPage(withOldStartRecord: true)
    }

    private func benchmarkOlderPage(withOldStartRecord: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RIPUL_PATCH_BENCH"] == "1", "Explicit measuring run")
        withIncrementalRows {
            var entries: [[String: Any]] = []
            for turn in 0..<120 {
                let time = 1_000_000 + Double(turn) * 10_000
                entries.append(message("q\(turn)", at: time, role: "user"))
                for call in 0..<3 { entries.append(tool("t\(turn)-\(call)", at: time + Double(call + 1))) }
                entries.append(message("a\(turn)", at: time + 5,
                                       text: String(repeating: "A paragraph of unchanged history. ", count: 12)))
            }
            if withOldStartRecord {
                var start = message("retained-start", at: 100)
                start["method"] = "start"
                entries.insert(start, at: 0)
            }
            let page = (0..<30).reversed().map { tool("old\($0)", at: 1_000 + Double($0)) }
            var old: [Double] = [], reused: [Double] = []
            var oldParts: [(parseMs: Double, mergeMs: Double, rowsMs: Double)] = []
            var reusedParts: [(parseMs: Double, mergeMs: Double, rowsMs: Double)] = []
            for round in 0..<20 {
                for enabled in (round % 2 == 0 ? [false, true] : [true, false]) {
                    let store = NativeChatMessageStore()
                    store.applyBackfill(entries, truncatedCount: 100, chatId: "c",
                                        historyWindowStart: withOldStartRecord ? 1_000_000 : nil)
                    NativeChatPerformance.debugReuseOlderPageRows = enabled
                    let start = CACurrentMediaTime()
                    store.applyPatch(page, truncatedCount: 50, chatId: "c", historyWindowStart: 1_000)
                    let elapsed = (CACurrentMediaTime() - start) * 1_000
                    if enabled {
                        reused.append(elapsed)
                        reusedParts.append(store.lastPatchTimings)
                    } else {
                        old.append(elapsed)
                        oldParts.append(store.lastPatchTimings)
                    }
                }
            }
            let mode = withOldStartRecord ? "after retained start" : "strict prepend"
            print(String(format: "[OLDERPAGEBENCH] %@: original %.3f ms, reuse %.3f ms (interleaved medians)",
                         mode, old.sorted()[old.count / 2], reused.sorted()[reused.count / 2]))
            func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
            for (label, parts) in [("original", oldParts), ("reuse", reusedParts)] {
                print(String(format: "[OLDERPAGEBENCH] %@ parse %.3f ms, merge %.3f ms, rows %.3f ms",
                             label, median(parts.map(\.parseMs)), median(parts.map(\.mergeMs)), median(parts.map(\.rowsMs))))
            }
        }
    }
}
