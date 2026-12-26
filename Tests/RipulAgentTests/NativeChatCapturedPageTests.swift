import XCTest
import Combine
@testable import RipulAgentCore
@testable import RipulUI

/// Opt-in replay of locally retained wire input. User chat contents must never be
/// checked into the repository or printed by a failed equality assertion.
@MainActor
final class NativeChatCapturedPageTests: XCTestCase {
    private struct Page {
        let entries: [[String: Any]]
        let truncatedCount: Int
    }

    func testCapturedHistoryWaitsThroughTheHoldAndMatchesImmediateApplication() throws {
        try replay(withOldStartRecord: false)
    }

    func testCapturedHistoryStillWaitsWithDuosOldStartRecord() throws {
        try replay(withOldStartRecord: true)
    }

    private func replay(withOldStartRecord: Bool) throws {
        let originalReuse = NativeChatPerformance.debugReuseOlderPageRows
        defer { NativeChatPerformance.debugReuseOlderPageRows = originalReuse }
        NativeChatPerformance.debugReuseOlderPageRows = true
        let path = ProcessInfo.processInfo.environment["RIPUL_OLDER_PAGE_CAPTURE"] ?? ""
        try XCTSkipIf(path.isEmpty, "Set RIPUL_OLDER_PAGE_CAPTURE to a local wire capture")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let capture = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(capture["schema"] as? Int, 1)
        XCTAssertEqual(capture["truncated"] as? Bool, false)
        let errors = try XCTUnwrap(capture["errors"] as? [Any])
        XCTAssertTrue(errors.isEmpty, "A capture with errors cannot establish input parity")
        let chatId = try XCTUnwrap(capture["chatId"] as? String)
        let events = try XCTUnwrap(capture["events"] as? [[String: Any]])
        XCTAssertGreaterThan(events.count, 1, "A seed and at least one older page are required")
        var pages: [Page] = []
        var ids = Set<String>()
        var previousFirst = Double.infinity
        for event in events {
            let wire = try XCTUnwrap(event["wire"] as? [String: Any])
            XCTAssertEqual(wire["kind"] as? String, "patch")
            XCTAssertTrue(wire["chatId"] as? String == chatId)
            let removed = try XCTUnwrap(wire["removedIds"] as? [String])
            XCTAssertTrue(removed.isEmpty, "This replay requires older-page input without removals")
            let entries = try XCTUnwrap(wire["messages"] as? [[String: Any]])
            XCTAssertFalse(entries.isEmpty)
            var first = Double.infinity
            for entry in entries {
                let id = try XCTUnwrap(entry["messageId"] as? String)
                XCTAssertFalse(id.isEmpty)
                XCTAssertTrue(ids.insert(id).inserted, "Captured pages must contain distinct message IDs")
                let time = try XCTUnwrap(entry["timestamp"] as? NSNumber).doubleValue
                XCTAssertLessThan(time, previousFirst, "Each captured page must precede the previous page")
                first = min(first, time)
            }
            previousFirst = first
            pages.append(Page(entries: entries, truncatedCount: try XCTUnwrap(wire["truncatedCount"] as? Int)))
        }
        let seed = try XCTUnwrap(pages.first)
        // Exact metadata observed on Duo; no private text or tool payload is
        // added to the repository. Its timestamp predates the loaded window.
        let start: [[String: Any]] = withOldStartRecord ? [[
            "messageId": "retained-start", "chatId": chatId, "role": "assistant",
            "method": "start", "status": "pending", "content": "Retained start record",
            "timestamp": 1_797_241_922_613.0,
        ]] : []
        func window(_ page: Page) -> Double? {
            withOldStartRecord ? page.entries.compactMap { ($0["timestamp"] as? NSNumber)?.doubleValue }.min() : nil
        }
        let held = NativeChatMessageStore(), immediate = NativeChatMessageStore()
        for store in [held, immediate] {
            store.applyBackfill(start + seed.entries, truncatedCount: seed.truncatedCount, chatId: chatId,
                                historyWindowStart: window(seed))
        }
        let initialMessages = held.messages, initialRows = held.rows
        var holds = true
        var callbackCalls = 0
        held.holdsOlderPages = {
            callbackCalls += 1
            return holds
        }
        var publications = 0
        let subscription = held.rowsDidChange.sink { _ in publications += 1 }
        defer { subscription.cancel() }

        for (index, page) in pages.dropFirst().enumerated() {
            held.applyPatch(page.entries, truncatedCount: page.truncatedCount, chatId: chatId,
                            historyWindowStart: window(page))
            XCTAssertTrue(held.hasHeldOlderPages)
            XCTAssertTrue(held.messages == initialMessages, "Captured content changed before rest")
            XCTAssertTrue(held.rows == initialRows, "Captured rows changed before rest")
            XCTAssertEqual(held.truncatedCount, seed.truncatedCount)
            NativeChatPerformance.debugReuseOlderPageRows = false
            immediate.applyPatch(page.entries, truncatedCount: page.truncatedCount, chatId: chatId,
                                 historyWindowStart: window(page))
            NativeChatPerformance.debugReuseOlderPageRows = true
            let timing = immediate.lastPatchTimings
            print(String(format: "[CAPTUREDPAGE] page=%d messages=%d parse=%.3f merge=%.3f rows=%.3f ms (local replay, not device timing)",
                         index + 1, page.entries.count, timing.parseMs, timing.mergeMs, timing.rowsMs))
        }
        XCTAssertEqual(callbackCalls, pages.count - 1)
        XCTAssertEqual(publications, 0, "The coast must not publish held history")

        holds = false
        held.releaseHeldOlderPages()
        XCTAssertFalse(held.hasHeldOlderPages)
        XCTAssertEqual(callbackCalls, pages.count - 1, "Explicit release must not ask the list to hold again")
        XCTAssertGreaterThan(publications, 0)
        XCTAssertTrue(held.messages == immediate.messages, "Released messages differ from immediate application")
        XCTAssertTrue(held.rows == immediate.rows, "Released rows differ from immediate application")
        XCTAssertTrue(held.rowStarts == immediate.rowStarts, "Row boundaries differ after release")
        XCTAssertEqual(held.truncatedCount, immediate.truncatedCount)
        XCTAssertEqual(held.messages.count, ids.count + start.count, "Every captured message must survive the replay")
        let full = NativeChatMessageStore()
        full.applyBackfill(start + pages.flatMap(\.entries), chatId: chatId)
        XCTAssertTrue(held.messages == full.messages, "History after stray old records must remain chronologically ordered")
        for message in held.messages {
            XCTAssertTrue(held.resolveNativeRowId(forWebRowId: message.id)
                          == immediate.resolveNativeRowId(forWebRowId: message.id),
                          "A captured message links to a different native row after release")
        }
    }
}
