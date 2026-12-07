import XCTest
@testable import RipulAgent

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
