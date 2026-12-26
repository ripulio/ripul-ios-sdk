import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A coding agent's sign-in notice in a chat (NativeAgentSignIn): which agent and Mac its
/// buttons are for, the account link Sign in opens, and the buttons going once the chat
/// has been sent on. Peter, 11 November 2026: "a card in chat (for all sign ins)".
final class NativeAgentSignInTests: XCTestCase {
    private func json(_ payload: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
    }

    func testAntigravityNoticeOpensItsAccountsOnThatMac() throws {
        let signIn = try XCTUnwrap(NativeAgentSignIn(rawJson: json([
            "method": "cli.agentSignIn", "agent": "antigravity", "machineId": "machine-mini",
            "hostChatId": "cli_70477933", "prompt": "Review the dock", "failedAt": 5,
        ])))
        XCTAssertEqual(signIn.agentName, "Antigravity")
        XCTAssertFalse(signIn.resolved)
        let link = try XCTUnwrap(signIn.accountLink)
        XCTAssertEqual(link.scheme, "ripul")
        XCTAssertEqual(link.host, "agent-account")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items, ["agent": "antigravity", "machine": "machine-mini", "chat": "cli_70477933", "action": "sign-in"])
    }

    func testClaudesOwnNoticeUsesItsOwnLinkWithTheProfile() throws {
        let signIn = try XCTUnwrap(NativeAgentSignIn(rawJson: json([
            "method": "cli.claudeSignIn", "machineId": "machine-studio", "hostChatId": "chat-1", "profile": "backup", "reason": "Not logged in",
        ])))
        XCTAssertEqual(signIn.agent, "claude")
        let link = try XCTUnwrap(signIn.accountLink)
        XCTAssertEqual(link.host, "claude-account")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items, ["machine": "machine-studio", "chat": "chat-1", "profile": "backup", "action": "sign-in"])
    }

    func testTheButtonsGoOnceTheChatWasSentOn() throws {
        let sent = try XCTUnwrap(NativeAgentSignIn(rawJson: json([
            "method": "cli.agentSignIn", "agent": "codex", "machineId": "machine-mini", "resolution": ["at": 9, "sent": "message"],
        ])))
        XCTAssertTrue(sent.resolved)
        let open = try XCTUnwrap(NativeAgentSignIn(rawJson: json([
            "method": "cli.agentSignIn", "agent": "codex", "machineId": "machine-mini", "resolution": NSNull(),
        ])))
        XCTAssertFalse(open.resolved, "a null resolution is no resolution")
    }

    func testANoticeWithoutAKnownAgentOrMacHasNoButtons() {
        XCTAssertNil(NativeAgentSignIn(rawJson: nil))
        XCTAssertNil(NativeAgentSignIn(rawJson: "not json"))
        XCTAssertNil(NativeAgentSignIn(rawJson: json(["method": "cli.agentSignIn", "agent": "gemini", "machineId": "m"])))
        XCTAssertNil(NativeAgentSignIn(rawJson: json(["method": "cli.agentSignIn", "agent": "codex"])), "no Mac to open")
        XCTAssertNil(NativeAgentSignIn(rawJson: json(["method": "cli.claudeLimit", "machineId": "m"])), "a limit is not a sign-in")
    }
}
