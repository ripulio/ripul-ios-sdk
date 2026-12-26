import XCTest
@testable import RipulAgentCore

final class ClaudeRateLimitFollowUpTests: XCTestCase {
    func testDecodesRateLimitedChatPayload() {
        let nowMs: Double = 1_764_461_314_000
        let wakeMs: Double = 1_764_465_000_000
        let dict: [String: Any] = [
            "chatId": "cli_11111111-1111-4111-8111-111111111111",
            "sessionId": "11111111-1111-4111-8111-111111111111",
            "title": "Release iOS build",
            "projectName": "ripul",
            "gitBranch": "main",
            "model": "claude-opus-5-5",
            "failedAt": nowMs,
            "reason": "You've hit your weekly limit · resets Dec 1 at 10pm",
            "resume": "resend",
            "scheduledWakeAt": wakeMs,
        ]
        let chat = ClaudeRateLimitedChat.from(dict: dict)
        XCTAssertNotNil(chat)
        XCTAssertEqual(chat?.chatId, "cli_11111111-1111-4111-8111-111111111111")
        XCTAssertEqual(chat?.title, "Release iOS build")
        XCTAssertEqual(chat?.projectName, "ripul")
        XCTAssertEqual(chat?.gitBranch, "main")
        XCTAssertEqual(chat?.resume, "resend")
        XCTAssertEqual(chat?.failedAt.timeIntervalSince1970 ?? 0, nowMs / 1000, accuracy: 0.001)
        XCTAssertEqual(chat?.scheduledWakeAt?.timeIntervalSince1970 ?? 0, wakeMs / 1000, accuracy: 0.001)
    }

    func testRejectsMissingChatIdAndAppliesFallbackTitle() {
        XCTAssertNil(ClaudeRateLimitedChat.from(dict: ["title": "Missing id"]))
        let chat = ClaudeRateLimitedChat.from(dict: ["chatId": "cli_abc", "title": "   ", "reason": ""])
        XCTAssertEqual(chat?.title, "Claude chat")
        XCTAssertEqual(chat?.reason, "Claude reached its usage limit.")
        XCTAssertEqual(chat?.resume, "continue")
    }

    func testDecodesResumeOutcome() {
        let outcome = ClaudeResumeRateLimitedOutcome.from(dict: [
            "chatId": "cli_abc",
            "status": "resumed",
            "sent": "continue",
            "cancelledSchedule": true,
        ])
        XCTAssertEqual(outcome?.chatId, "cli_abc")
        XCTAssertEqual(outcome?.status, "resumed")
        XCTAssertEqual(outcome?.sent, "continue")
        XCTAssertEqual(outcome?.cancelledSchedule, true)
    }
}
