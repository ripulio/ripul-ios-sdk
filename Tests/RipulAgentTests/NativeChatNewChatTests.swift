import XCTest
@testable import RipulAgentCore

/// Which rows landing in an empty list are a new chat's first messages, which come up from
/// under the composer, and which a history that has loaded, which is placed at its end
/// (`NativeChatNewChat`, 22 December 2026).
@MainActor
final class NativeChatNewChatTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func rows(_ messages: [(role: String, secondsAgo: Double)]) -> [NativeChatRow] {
        let store = NativeChatMessageStore()
        store.applyBackfill(messages.enumerated().map { index, message in
            ["messageId": "m\(index)", "chatId": "chat", "role": message.role, "kind": message.role,
             "content": "Message \(index)", "status": "complete",
             "timestamp": (now.timeIntervalSince1970 - message.secondsAgo) * 1000, "isOwnMessage": message.role == "user"]
        }, chatId: "chat")
        return store.rows
    }

    func testAMessageJustSentStartsAChat() {
        XCTAssertTrue(NativeChatNewChat.isStarting(rows([("user", 0.4)]), hasOlder: false, now: now))
        XCTAssertTrue(NativeChatNewChat.isStarting(rows([("user", 6), ("assistant", 1)]), hasOlder: false, now: now))
    }

    func testAHistoryDoesNot() {
        // However fresh its newest message is, its first is old.
        XCTAssertFalse(NativeChatNewChat.isStarting(rows([("user", 7200), ("assistant", 7100), ("user", 1)]),
                                                    hasOlder: false, now: now))
        // All fresh, but not the chat's first: there are more to load above.
        XCTAssertFalse(NativeChatNewChat.isStarting(rows([("user", 2)]), hasOlder: true, now: now))
        XCTAssertFalse(NativeChatNewChat.isStarting([], hasOlder: false, now: now))
    }

    func testANoticeKeepingAnotherTimeIsNotTheChatsStart() {
        let message = rows([("user", 1)])
        let gap = NativeChatRow.gap(NativeChatGap(id: "g", text: "Yesterday", timestamp: 1_797_900_000_000))
        XCTAssertTrue(NativeChatNewChat.isStarting([gap] + message, hasOlder: false, now: now))
        XCTAssertFalse(NativeChatNewChat.isStarting([gap], hasOlder: false, now: now), "nobody has said anything yet")
    }
}
