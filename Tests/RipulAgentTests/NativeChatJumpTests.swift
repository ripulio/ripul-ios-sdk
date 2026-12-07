import XCTest
import Combine
@testable import RipulAgent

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
}
