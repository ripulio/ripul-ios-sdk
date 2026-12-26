import XCTest
import Combine
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A jump to one message in Native Chat (`NativeChatMessageStore.jump`): a project's question or decision opens its
/// chat at the question (Peter, 25 November 2026: "it's not getting me anywhere near where the question is"). The page
/// stops its own chat while Native Chat draws, so the native list shows the message itself, paging older history in
/// a page at a time as each arrives.
@MainActor
final class NativeChatJumpTests: XCTestCase {
    private func message(_ id: String, at ms: Double, role: String = "assistant") -> [String: Any] {
        ["messageId": id, "chatId": "c", "role": role, "content": "Text \(id)", "timestamp": ms]
    }

    private var bag = Set<AnyCancellable>()
    private var commands: [NativeChatScrollCommand] = []
    private var pagesAsked: [String] = []

    private func chat(truncatedCount: Int = 30) -> NativeChatMessageStore {
        let store = NativeChatMessageStore()
        store.applyBackfill((0..<20).map { message("m\($0)", at: 10_000 + Double($0) * 100) },
                            truncatedCount: truncatedCount, chatId: "c")
        store.scrollCommands.sink { [weak self] in self?.commands.append($0) }.store(in: &bag)
        store.requestOlderPage = { [weak self] in self?.pagesAsked.append($0) }
        return store
    }

    override func setUp() {
        super.setUp()
        bag = []
        commands = []
        pagesAsked = []
    }

    func testALoadedMessageIsShownAtOnce() {
        let store = chat()
        store.jump(toMessageId: "m3")
        XCTAssertEqual(commands, [.message(id: "m3", highlight: true)])
        XCTAssertEqual(pagesAsked, [], "nothing to page in")
    }

    func testOlderPagesAreAskedForOneAtATimeUntilTheMessageArrives() {
        let store = chat()
        store.jump(toMessageId: "question")
        XCTAssertEqual(pagesAsked, ["c"], "one older page asked for")
        XCTAssertEqual(commands, [])

        // A new message at the end is not the page: nothing more is asked.
        store.applyPatch([message("m20", at: 12_000)], truncatedCount: 30, chatId: "c")
        XCTAssertEqual(pagesAsked, ["c"])

        // An older page without it: the next one is asked for.
        store.applyPatch((0..<10).map { message("old\($0)", at: 5_000 + Double($0) * 100) }, truncatedCount: 20, chatId: "c")
        XCTAssertEqual(pagesAsked, ["c", "c"])
        XCTAssertEqual(commands, [])

        // The page with it: shown, highlighted, and the jump is over.
        store.applyPatch([message("question", at: 1_000, role: "assistant")] + (0..<9).map { message("older\($0)", at: 2_000 + Double($0)) },
                         truncatedCount: 10, chatId: "c")
        XCTAssertEqual(commands, [.message(id: "question", highlight: true)])
        store.applyPatch([message("m21", at: 13_000)], truncatedCount: 5, chatId: "c")
        XCTAssertEqual(pagesAsked.count, 2, "no page asked for once it was shown")
        XCTAssertEqual(commands.count, 1)
    }

    func testAJumpStopsWhenAllOfTheChatIsHereWithoutIt() {
        let store = chat(truncatedCount: 0)
        store.jump(toMessageId: "gone")
        XCTAssertEqual(pagesAsked, [], "nothing older to ask for")
        store.applyPatch([message("gone", at: 20_000)], truncatedCount: 0, chatId: "c")
        XCTAssertEqual(commands, [], "the jump had ended: a later message of that id is not jumped to")
    }

    func testAJumpStopsWhenAnotherChatIsOpened() {
        let store = chat()
        store.jump(toMessageId: "question")
        store.applyBackfill([message("question", at: 1_000)], truncatedCount: 0, chatId: "other")
        XCTAssertEqual(commands, [], "the message of that id in another chat is not the one asked for")
    }

    func testTimestampFallbackLandsWhenCorrelationIdDiffers() {
        let store = chat(truncatedCount: 0)
        // Stored anchor had `user_msg_3` at ts 10_300, while loaded tail holds `cli_import_user_3` at ts 10_350.
        store.applyBackfill([
            message("cli_import_user_3", at: 10_350, role: "user"),
            message("m4", at: 10_400, role: "assistant"),
        ], truncatedCount: 0, chatId: "c")
        store.jump(toMessageId: "user_msg_3", ts: 10_300)
        XCTAssertEqual(commands, [.message(id: "cli_import_user_3", highlight: true)])
        XCTAssertEqual(pagesAsked, [])
    }

    func testTimestampOnlyJumpPagesOlderHistoryUntilTimestampIsCovered() {
        let store = chat(truncatedCount: 20)
        store.jump(toMessageId: nil, ts: 2_500)
        XCTAssertEqual(pagesAsked, ["c"])
        XCTAssertEqual(commands, [])

        // Page arrives with earliest ts 5_000 > 2_500 -> keeps paging even if truncatedCount stays 20 when first message ID changes.
        store.applyPatch((0..<5).map { message("mid\($0)", at: 5_000 + Double($0) * 100) }, truncatedCount: 20, chatId: "c")
        XCTAssertEqual(pagesAsked, ["c", "c"])
        XCTAssertEqual(commands, [])

        // Older page reaches past ts 2_500.
        store.applyPatch([
            message("target", at: 2_400, role: "user"),
            message("after", at: 2_800, role: "assistant"),
        ], truncatedCount: 5, chatId: "c")
        XCTAssertEqual(commands, [.message(id: "target", highlight: true)])
    }

    func testJumpWithExpectedChatIdsWaitsForTargetChatInsteadOfCancellingOnPreviousChat() {
        let store = chat(truncatedCount: 0) // Currently viewing chat "c" (fully loaded)
        store.jump(toMessageId: "reply_msg", ts: 2_000, expectedChatIds: ["cli_busy", "remote_tab"])
        // Must not ask old chat "c" for pages and must not cancel when "c" is fully loaded.
        XCTAssertEqual(pagesAsked, [])
        XCTAssertEqual(commands, [])

        // Target chat "busy" (canonical match for "cli_busy") backfills its recent tail.
        let busyTail = (0..<5).map { [
            "messageId": "recent\($0)", "chatId": "busy", "role": "assistant",
            "content": "Recent \($0)", "timestamp": 20_000 + Double($0) * 100,
        ] as [String: Any] }
        store.applyBackfill(busyTail, truncatedCount: 40, chatId: "busy")
        XCTAssertEqual(pagesAsked, ["busy"])
        XCTAssertEqual(commands, [])

        // Older page brings the exact target reply message.
        store.applyPatch([
            ["messageId": "reply_msg", "chatId": "busy", "role": "assistant", "content": "Which option?", "timestamp": 2_000],
        ], truncatedCount: 20, chatId: "busy")
        XCTAssertEqual(commands, [.message(id: "reply_msg", highlight: true)])
        XCTAssertEqual(store.pendingScrollToMessage?.rowId, "reply_msg")
        XCTAssertEqual(store.pendingScrollToMessage?.chatId, "busy")
    }

    func testJumpWakesWhenLoadingStateTransitionsToReady() {
        let store = NativeChatMessageStore()
        store.scrollCommands.sink { [weak self] in self?.commands.append($0) }.store(in: &bag)
        store.requestOlderPage = { [weak self] in self?.pagesAsked.append($0) }
        store.applyBackfill([message("m1", at: 10_000)], truncatedCount: 30, chatId: "c", loadingState: .loading)

        store.jump(toMessageId: "old_q", ts: 1_000)
        XCTAssertEqual(pagesAsked, [], "waits while initial backfill is still loading")

        store.applyLoadingState(.ready, chatId: "c")
        XCTAssertEqual(pagesAsked, ["c"], "immediately pages older history once loading finishes")
    }

    func testJumpWithIdAndTimestampPagesPastNearBoundaryBeforeTimestampFallback() {
        let store = chat(truncatedCount: 15)
        // Loaded tail starts at 10_000; target id sits at 9_000 while ts is 10_500 (within 5s skew).
        store.jump(toMessageId: "exact_reply", ts: 10_500)
        // Because earliestTs (10_000) > ts - 5_000 (5_500) and truncatedCount > 0, it pages for exact_reply first.
        XCTAssertEqual(pagesAsked, ["c"])
        XCTAssertEqual(commands, [])

        store.applyPatch([message("exact_reply", at: 9_000)], truncatedCount: 5, chatId: "c")
        XCTAssertEqual(commands, [.message(id: "exact_reply", highlight: true)])
    }

    func testTimestampJumpFallsBackToFirstRowWhenChatFullyLoadedNewerThanTarget() {
        let store = chat(truncatedCount: 0) // Earliest message is m0 at 10_000
        store.jump(toMessageId: nil, ts: 1_000)
        XCTAssertEqual(commands, [.message(id: "m0", highlight: true)])
    }
}
