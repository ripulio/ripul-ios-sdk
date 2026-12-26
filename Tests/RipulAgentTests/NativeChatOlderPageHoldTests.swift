import XCTest
import Combine
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A page of older messages that arrives while the chat list moves with rows still above
/// the reader waits for the list's rest (`NativeChatMessageStore.holdsOlderPages`): on
/// Peter's Duo (12 November 2026) a page applied mid-coast cost the frame it landed in,
/// the patch 11-13 ms. Held, it changes nothing until let go; let go, the messages are
/// the ones applied at once would have made; and only a page of new, older messages waits.
@MainActor
final class NativeChatOlderPageHoldTests: XCTestCase {
    private func message(_ id: String, at ms: Double, role: String = "assistant") -> [String: Any] {
        ["messageId": id, "chatId": "c", "role": role, "content": "Text \(id)", "timestamp": ms]
    }

    private func chat() -> NativeChatMessageStore {
        let store = NativeChatMessageStore()
        store.applyBackfill((0..<20).map { message("m\($0)", at: 10_000 + Double($0) * 100) }, truncatedCount: 30, chatId: "c")
        return store
    }

    private var olderPage: [[String: Any]] {
        (0..<15).map { message("old\($0)", at: 1_000 + Double($0) * 100) }
    }

    func testAnOlderPageWaitsWhileTheListHoldsAndLandsWhenLetGo() {
        let store = chat()
        var holds = true
        store.holdsOlderPages = { holds }
        let before = store.messages
        store.applyPatch(olderPage, truncatedCount: 15, chatId: "c")
        XCTAssertEqual(store.messages, before, "held: nothing changes")
        XCTAssertTrue(store.hasHeldOlderPages)
        XCTAssertEqual(store.truncatedCount, 30, "the count waits with the page")

        holds = false
        store.releaseHeldOlderPages()
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.truncatedCount, 15)

        let control = chat()
        control.applyPatch(olderPage, truncatedCount: 15, chatId: "c")
        XCTAssertEqual(store.messages, control.messages, "let go, the messages a page applied at once makes")
        XCTAssertEqual(store.rows, control.rows)
        XCTAssertEqual(store.messages.first?.id, "old0")
    }

    func testOnlyAPageOfNewOlderMessagesWaits() {
        let store = chat()
        store.holdsOlderPages = { true }
        // A change to a message already held is applied at once.
        store.applyPatch([message("m19", at: 11_900).merging(["content": "Edited"]) { $1 }], chatId: "c")
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.last?.content, "Edited")
        // So is a new message at the end, and a page with one newer message in it.
        store.applyPatch([message("m20", at: 12_000)], chatId: "c")
        XCTAssertEqual(store.messages.last?.id, "m20")
        store.applyPatch(olderPage + [message("late", at: 20_000)], chatId: "c")
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.first?.id, "old0")
        XCTAssertEqual(store.messages.last?.id, "late")
    }

    func testNothingWaitsWithoutAListThatAsks() {
        let store = chat()
        store.applyPatch(olderPage, truncatedCount: 15, chatId: "c")
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.first?.id, "old0")
    }

    func testAHeldPageIsDroppedWhenTheChatStartsAgain() {
        let store = chat()
        store.holdsOlderPages = { true }
        store.applyPatch(olderPage, truncatedCount: 15, chatId: "c")
        XCTAssertTrue(store.hasHeldOlderPages)
        store.applyBackfill((0..<5).map { message("n\($0)", at: 50_000 + Double($0)) }, chatId: "other")
        XCTAssertFalse(store.hasHeldOlderPages, "a page for the chat as it was is not applied to the new one")
        store.releaseHeldOlderPages()
        XCTAssertEqual(store.messages.map(\.id), (0..<5).map { "n\($0)" })
    }

    func testAHistoryPageWaitsDespiteOldLiveRecordsAndKeepsChronologicalOrder() {
        let start = message("start", at: 100).merging(["method": "start"]) { $1 }
        let stray = message("old-live", at: 500)
        let tail = (0..<20).map { message("m\($0)", at: 10_000 + Double($0) * 100) }
        let store = NativeChatMessageStore()
        store.applyBackfill([start, stray] + tail, truncatedCount: 30, chatId: "c", historyWindowStart: 10_000)
        store.holdsOlderPages = { true }
        let before = store.messages, rows = store.rows
        var publications = 0
        let subscription = store.rowsDidChange.sink { _ in publications += 1 }
        defer { subscription.cancel() }
        store.applyPatch(olderPage, truncatedCount: 15, chatId: "c", historyWindowStart: 1_000)
        XCTAssertTrue(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages, before)
        XCTAssertEqual(store.rows, rows)
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(store.truncatedCount, 30)

        store.releaseHeldOlderPages()
        let reference = NativeChatMessageStore()
        reference.applyBackfill([start, stray] + tail + olderPage, truncatedCount: 15, chatId: "c")
        XCTAssertEqual(store.messages, reference.messages, "A held history page is not necessarily a strict prepend")
        XCTAssertEqual(store.rows, reference.rows)
        XCTAssertEqual(store.rowStarts, reference.rowStarts)
        for msg in reference.messages {
            XCTAssertEqual(store.resolveNativeRowId(forWebRowId: msg.id), reference.resolveNativeRowId(forWebRowId: msg.id))
        }
    }

    func testHeldWindowsAdvanceAtReleaseAndAnOlderReceiptCannotMoveThemForward() {
        let store = NativeChatMessageStore()
        store.applyBackfill([message("start", at: 100), message("tail", at: 10_000)],
                            truncatedCount: 40, chatId: "c", historyWindowStart: 10_000)
        var calls = 0
        store.holdsOlderPages = { calls += 1; return true }
        store.applyPatch([message("a", at: 8_500)], truncatedCount: 30, chatId: "c", historyWindowStart: 8_000)
        // A later delivery can fill a hole in a still-held page. It must not
        // publish mid-coast, or restore a newer cursor when finally applied.
        store.applyPatch([message("b", at: 8_200)], truncatedCount: 30, chatId: "c", historyWindowStart: 8_100)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(store.messages.count, 2)
        store.releaseHeldOlderPages()
        store.applyPatch([message("inside-window", at: 8_050)], truncatedCount: 30, chatId: "c")
        XCTAssertEqual(calls, 2, "A record inside the now loaded window is not a new older page")
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertTrue(store.messages.contains { $0.id == "inside-window" })
        store.applyPatch([message("older", at: 7_000)], truncatedCount: 20, chatId: "c", historyWindowStart: 7_000)
        XCTAssertEqual(calls, 3)
        XCTAssertTrue(store.hasHeldOlderPages)
        store.releaseHeldOlderPages()
    }

    func testAWindowDoesNotDelayLiveEditsRemovalsOrMixedUpdates() {
        let store = NativeChatMessageStore()
        store.applyBackfill([message("start", at: 100), message("tail", at: 10_000)],
                            truncatedCount: 30, chatId: "c", historyWindowStart: 10_000)
        var calls = 0
        store.holdsOlderPages = { calls += 1; return true }
        store.applyPatch([message("start", at: 100).merging(["content": "Changed"]) { $1 }],
                         truncatedCount: 30, chatId: "c")
        XCTAssertEqual(store.messages.first?.content, "Changed")
        store.applyPatch([message("older", at: 1_000), message("new", at: 12_000)],
                         truncatedCount: 29, chatId: "c")
        store.applyPatch([], removedIds: ["older"], truncatedCount: 29, chatId: "c")
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.map(\.id), ["start", "tail", "new"])
    }

    func testReplacingTheChatDropsItsWindowAndHeldPages() {
        let store = NativeChatMessageStore()
        store.applyBackfill([message("start", at: 100), message("tail", at: 10_000)],
                            truncatedCount: 30, chatId: "c", historyWindowStart: 10_000)
        store.holdsOlderPages = { true }
        store.applyPatch(olderPage, truncatedCount: 15, chatId: "c", historyWindowStart: 1_000)
        XCTAssertTrue(store.hasHeldOlderPages)
        store.applyBackfill([message("replacement", at: 500)], truncatedCount: 10, chatId: "c")
        store.releaseHeldOlderPages()
        store.applyPatch([message("new", at: 600)], truncatedCount: 10, chatId: "c")
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.map(\.id), ["replacement", "new"])
    }

    func testInvalidWindowMetadataFallsBackToTheExistingHistoryRule() {
        for invalid in [Double.nan, Double.infinity, -Double.infinity] {
            let store = NativeChatMessageStore()
            store.applyBackfill([message("tail", at: 10_000)], truncatedCount: 30, chatId: "c", historyWindowStart: invalid)
            store.holdsOlderPages = { true }
            store.applyPatch(olderPage, truncatedCount: 15, chatId: "c")
            XCTAssertTrue(store.hasHeldOlderPages)
            store.releaseHeldOlderPages()
        }
    }

    #if DEBUG
    func testTheComparedTimestampsSurviveTheRetainedMarkLimit() {
        let store = NativeChatMessageStore()
        store.applyBackfill([message("start", at: 1_797_241_922_613)], truncatedCount: 6_085, chatId: "c")
        store.holdsOlderPages = { true }
        store.applyPatch([message("page", at: 1_797_294_404_108)], truncatedCount: 6_000, chatId: "c")
        let retained = String(store.lastPatchRoutingMark.prefix(100))
        XCTAssertEqual(retained, store.lastPatchRoutingMark)
        XCTAssertTrue(retained.contains("not-strictly-older"))
        XCTAssertTrue(retained.contains("before=1797241922613"))
        XCTAssertTrue(retained.contains("reject=1797294404108"))
        XCTAssertTrue(retained.contains("cb=1 held=0"))
    }
    #endif

    func testAHeldPageLandsByItselfIfNothingLetsItGo() {
        let store = chat()
        store.holdsOlderPages = { true }
        store.applyPatch(olderPage, truncatedCount: 15, chatId: "c")
        XCTAssertTrue(store.hasHeldOlderPages)
        let landed = expectation(description: "the fallback lets the page go")
        DispatchQueue.main.asyncAfter(deadline: .now() + NativeChatMessageStore.olderPageHoldLimit + 0.2) {
            landed.fulfill()
        }
        wait(for: [landed], timeout: NativeChatMessageStore.olderPageHoldLimit + 2)
        XCTAssertFalse(store.hasHeldOlderPages)
        XCTAssertEqual(store.messages.first?.id, "old0")
    }
}
