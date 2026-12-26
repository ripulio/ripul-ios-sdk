import XCTest
import Combine
@testable import RipulAgentCore

/// While the owned list takes rows from `rowsDidChange`, a streamed update reaches it
/// without announcing a change to the store's observers, so the chat view's body does
/// not run for it; a change to what that body draws still announces (11 November 2026:
/// each update ran the whole chat view twice, 20-55 ms on an iPhone 17 Pro Max).
@MainActor
final class NativeChatRowFeedTests: XCTestCase {
    private func counted(_ store: NativeChatMessageStore) -> (announced: () -> Int, rows: () -> Int, cancel: () -> Void) {
        var announced = 0, rows = 0
        let a = store.objectWillChange.sink { announced += 1 }
        let r = store.rowsDidChange.sink { rows += 1 }
        return ({ announced }, { rows }, { a.cancel(); r.cancel() })
    }

    func testARowOnlyUpdateReachesTheListWithoutAnnouncing() {
        let store = NativeChatMessageStore()
        store.applyBackfill([
            ["messageId": "m1", "content": "One", "timestamp": 1000.0],
            ["messageId": "m2", "content": "Two", "timestamp": 2000.0],
        ], chatId: "chat")
        store.announcesRowChanges = false
        let count = counted(store)
        defer { count.cancel() }

        store.applyPatch([["messageId": "m3", "content": "Three", "timestamp": 3000.0]], chatId: "chat")
        store.applyPatch([["messageId": "m3", "content": "Three, longer", "timestamp": 3000.0]], chatId: "chat")

        XCTAssertEqual(store.rows.count, 3)
        XCTAssertEqual(count.rows(), 2, "each update reaches the list")
        XCTAssertLessThanOrEqual(count.announced(), 1, "row-only updates announce nothing (at most the first, setting the baseline)")
    }

    func testWhatTheChatViewDrawsStillAnnounces() {
        let store = NativeChatMessageStore()
        store.applyBackfill([["messageId": "m1", "content": "One", "timestamp": 1000.0]], chatId: "chat")
        store.announcesRowChanges = false
        // The baseline: the first update after the switch.
        store.applyPatch([["messageId": "m2", "content": "Two", "timestamp": 2000.0]], chatId: "chat")
        let count = counted(store)
        defer { count.cancel() }

        store.applyLoadingState(.loading, chatId: "chat")
        XCTAssertEqual(count.announced(), 1, "a loading change announces")

        store.applyBackfill([["messageId": "x1", "content": "Other chat", "timestamp": 1000.0]], chatId: "other")
        XCTAssertEqual(count.announced(), 2, "another chat announces")

        // How many older messages are left reaches the load-more banner with the rows
        // (`rowsDidChange`), not as an announcement: the chat view's body draws no count.
        let rowsBefore = count.rows()
        store.applyPatch([["messageId": "x0", "content": "Older", "timestamp": 500.0]], truncatedCount: 4, chatId: "other")
        XCTAssertEqual(count.announced(), 2, "a page of older rows and its count announce nothing")
        XCTAssertEqual(count.rows(), rowsBefore + 1, "and reach the list")
        XCTAssertEqual(store.truncatedCount, 4)
    }

    func testEveryChangeAnnouncesUnlessAListTakesTheRows() {
        let store = NativeChatMessageStore()
        store.applyBackfill([["messageId": "m1", "content": "One", "timestamp": 1000.0]], chatId: "chat")
        let count = counted(store)
        defer { count.cancel() }
        store.applyPatch([["messageId": "m2", "content": "Two", "timestamp": 2000.0]], chatId: "chat")
        store.applyPatch([["messageId": "m3", "content": "Three", "timestamp": 3000.0]], chatId: "chat")
        XCTAssertEqual(count.announced(), 2)
        XCTAssertEqual(count.rows(), 2)
    }

    func testMessagesUpdatesGivesTheMessagesAfterEachChange() {
        let store = NativeChatMessageStore()
        var seen: [[String]] = []
        let observation = store.messagesUpdates.sink { seen.append($0.map(\.id)) }
        defer { observation.cancel() }
        store.applyBackfill([["messageId": "m1", "content": "One", "timestamp": 1000.0]], chatId: "chat")
        store.applyPatch([["messageId": "m2", "content": "Two", "timestamp": 2000.0]], chatId: "chat")
        XCTAssertEqual(seen.first, [], "the current messages on subscribing, as $messages gave them")
        XCTAssertEqual(seen.last, ["m1", "m2"])
    }
}
