import XCTest
import SwiftUI
@testable import RipulAgentCore

@MainActor
final class NativeQuestionAnswerNoticeTests: XCTestCase {
    func testDecodesStructuredQuestionAnswerSurvivesBackfillAndNeverSplits() throws {
        let store = NativeChatMessageStore()
        let row: [String: Any] = [
            "messageId": "user_msg_browser_access_sandsend_1",
            "role": "user",
            "method": "user-message",
            "content": "The answer to your earlier question \"Should we enable Ask us?\" came in from Peter Maude: \"Turn it on now\". Carry on with what you were doing.",
            "senderLabel": "Answer",
            "senderNotice": "answer",
            "isGroupChat": true,
            "isOwnMessage": false,
            "deliveryStatus": "Waiting for the agent to finish its current task",
            "questionAnswer": [
                "kind": "question",
                "outcome": "answered",
                "responseKey": "cli_ask_user_7f3a",
                "header": "Ask us",
                "question": "The live website includes a floating **Ask us** booking assistant (`agentChat`), which defaults to off on iOS (`showsShellChat: false`). Should we enable it in the Sandsend iOS app?",
                "answer": "Turn it on now",
                "answerDescription": "Show the floating Ask us assistant on iOS.",
                "answeredBy": "Peter Maude",
                "answeredByUserId": "human-user_1",
                "showAnsweredBy": false,
            ],
        ]

        store.applyBackfill([row], chatId: "cli_test")
        let message = try XCTUnwrap(store.messages.first)
        let notice = try XCTUnwrap(message.questionAnswer)

        XCTAssertEqual(message.senderNotice, .answer)
        XCTAssertEqual(message.deliveryStatus, "Waiting for the agent to finish its current task")
        XCTAssertEqual(notice.kind, .question)
        XCTAssertEqual(notice.outcome, .answered)
        XCTAssertEqual(notice.responseKey, "cli_ask_user_7f3a")
        XCTAssertEqual(notice.header, "Ask us")
        XCTAssertEqual(notice.quoteEyebrow, "Ask us · Question")
        XCTAssertTrue(notice.isLongQuestion)
        XCTAssertEqual(notice.answer, "Turn it on now")
        XCTAssertEqual(notice.answerDescription, "Show the floating Ask us assistant on iOS.")
        XCTAssertFalse(notice.showsAttribution)
        XCTAssertNil(notice.statusBadge)
        XCTAssertFalse(notice.showsMetaRow)
        XCTAssertFalse(NativeChatMessageParts.splittable(message), "Structured Answer notices must stay whole")
        XCTAssertEqual(store.rows, [.user(message)])
    }

    func testDecodesMultiSelectDecisionApprovalAndRejectsInvalidPayloads() throws {
        let multi = try XCTUnwrap(NativeQuestionAnswerNotice(dict: [
            "kind": "question",
            "outcome": "answered",
            "responseKey": "cli_ask_user_multi",
            "header": "Release QA",
            "question": "Which surfaces should we verify?",
            "answer": "iPhone OTA, Catalyst Mac",
            "answers": ["iPhone OTA", "Catalyst Mac"],
            "answeredBy": "Eden Clarke",
            "showAnsweredBy": true,
            "decision": [
                "level": "release",
                "label": "Decision · Release",
                "title": "QA surface scope",
            ],
        ]))

        XCTAssertEqual(multi.answers, ["iPhone OTA", "Catalyst Mac"])
        XCTAssertFalse(multi.isLongQuestion)
        XCTAssertTrue(multi.showsAttribution)
        XCTAssertEqual(multi.statusBadge?.label, "Decision · Release")
        XCTAssertEqual(multi.statusBadge?.isDecision, true)
        XCTAssertTrue(multi.showsMetaRow)

        let denied = try XCTUnwrap(NativeQuestionAnswerNotice(dict: [
            "kind": "approval",
            "outcome": "denied",
            "header": "Claude asks",
            "question": "Run git push --force?",
            "answer": "No",
        ]))
        XCTAssertEqual(denied.tabLabel, "Approval")
        XCTAssertEqual(denied.tabSymbol, "xmark.shield.fill")
        XCTAssertEqual(denied.heroSymbol, "xmark")
        XCTAssertEqual(denied.statusBadge?.label, "Denied")

        XCTAssertNil(NativeQuestionAnswerNotice(dict: ["kind": "unknown", "outcome": "answered", "answer": "Yes"]))
        XCTAssertNil(NativeQuestionAnswerNotice(dict: ["kind": "question", "outcome": "answered", "answer": "   "]))
    }

    #if os(macOS)
    func testQuestionAnswerCardSizesCleanlyAtPhoneWidth() {
        let sandsend = NativeQuestionAnswerNotice(
            kind: .question,
            outcome: .answered,
            responseKey: "cli_ask_user_7f3a",
            header: "Ask us",
            question: "The live website includes a floating **Ask us** booking assistant (`agentChat`), which defaults to off on iOS (`showsShellChat: false`). Should we enable it in the Sandsend iOS app?",
            answer: "Turn it on now",
            answerDescription: "Show the floating Ask us assistant on iOS.",
            answeredBy: "Peter Maude",
            showAnsweredBy: false
        )
        let multiWithMeta = NativeQuestionAnswerNotice(
            kind: .question,
            outcome: .answered,
            responseKey: "cli_ask_user_multi",
            header: "Release QA",
            question: "Which surfaces should we verify before cutting 3.2?",
            answer: "iPhone OTA, Catalyst Mac, Web Portal",
            answers: ["iPhone OTA", "Catalyst Mac", "Web Portal"],
            answeredBy: "Eden Clarke",
            showAnsweredBy: true,
            decision: .init(level: "release", label: "Decision · Release")
        )

        func measure(_ notice: NativeQuestionAnswerNotice, deliveryStatus: String? = nil) -> CGSize {
            let view = NativeQuestionAnswerNoticeCard(
                notice: notice,
                deliveryStatus: deliveryStatus,
                isHighlighted: false,
                hasTopSenderTab: true,
                onJumpToQuestion: { _ in },
                onToggleToolbar: { _ in }
            ).frame(width: 340)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 340, height: 1200)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }

        let compactSize = measure(sandsend)
        let queuedSize = measure(sandsend, deliveryStatus: "Waiting for the agent to finish its current task")
        let multiSize = measure(multiWithMeta)

        XCTAssertGreaterThan(compactSize.height, 90)
        XCTAssertLessThan(compactSize.height, 260)
        XCTAssertGreaterThan(queuedSize.height, compactSize.height + 20)
        XCTAssertGreaterThan(multiSize.height, 110)
        XCTAssertLessThan(multiSize.height, 280)
    }
    #endif
}
