import XCTest
@testable import RipulAgent

@MainActor
final class QuestionThreadTests: XCTestCase {
    func testDecodesThreadResponseAndLiveCardSnapshot() throws {
        let json = """
        {
          "thread": {
            "id": "thr_abc123",
            "chatId": "cli_orch",
            "machineId": "mac-studio",
            "anchorKind": "question",
            "anchorId": "cli_ask_user_1_0",
            "title": "Release timing",
            "status": "open",
            "messageCount": 2,
            "createdAt": 1700000000000,
            "updatedAt": 1700000005000
          },
          "messages": [
            {
              "id": "tm_1",
              "threadId": "thr_abc123",
              "seq": 1,
              "senderKind": "human",
              "senderId": "user_1",
              "senderName": "Peter Maude",
              "body": "How does 3.1 affect Android?",
              "deliveryState": "working",
              "deliveryGoal": "Checking Android compat",
              "createdAt": 1700000001000,
              "updatedAt": 1700000002000
            },
            {
              "id": "tm_2",
              "threadId": "thr_abc123",
              "seq": 2,
              "senderKind": "agent",
              "senderId": "cli_orch",
              "senderName": "Release coordinator",
              "body": "Android 3.0 ignores new fields safely.",
              "inReplyTo": "tm_1",
              "createdAt": 1700000004000,
              "updatedAt": 1700000004000
            }
          ],
          "question": {
            "questionId": "cli_ask_user_1_0",
            "chatId": "cli_orch",
            "chatTitle": "Release coordinator",
            "question": "Ship in 3.1 or 3.2?",
            "header": "Release timing",
            "options": [
              { "label": "Ship in 3.1", "description": "Current cut" },
              { "label": "Hold for 3.2", "description": "Extra soak time" }
            ],
            "multiSelect": false,
            "allowsText": true,
            "decision": { "level": "release", "title": "Pay breakdown timing" },
            "project": "wac 3.1",
            "formThreadId": "cli-question-1-0",
            "formActionId": "cli-action-1-0",
            "machineId": "mac-studio",
            "closed": false
          }
        }
        """
        let decoded = try XCTUnwrap(QuestionThreadRules.decodeResponse(Data(json.utf8)))
        XCTAssertEqual(decoded.thread.id, "thr_abc123")
        XCTAssertEqual(decoded.thread.messageCount, 2)
        XCTAssertEqual(decoded.messages.count, 2)
        XCTAssertTrue(decoded.messages[0].isHuman)
        XCTAssertTrue(decoded.messages[0].isInFlight)
        XCTAssertEqual(QuestionThreadRules.deliveryStatusText(for: decoded.messages[0]), "Working: Checking Android compat")
        XCTAssertTrue(decoded.messages[1].isAgent)
        XCTAssertFalse(decoded.messages[1].isInFlight)

        let card = try XCTUnwrap(decoded.question)
        XCTAssertEqual(card.options?.count, 2)
        XCTAssertEqual(card.decision?.level, "release")
        let pending = card.asPendingQuestion()
        XCTAssertEqual(pending.threadId, "cli-question-1-0")
        XCTAssertEqual(pending.actionId, "cli-action-1-0")
        XCTAssertTrue(pending.canDiscuss)
    }

    func testDiscussEligibilityExcludesPermissionsAndSecrets() {
        let regular = PendingAgentQuestion(
            chatId: "cli_1", questionId: "cli_ask_user_x_0", title: "Orch", question: "Pick one?",
            blocking: 1, createdAt: 1000, expiresAt: nil,
            options: [PendingQuestionOption(label: "A", description: nil)],
            threadId: "t1", actionId: "a1",
            discussionThreadId: "thr_1", discussionMessageCount: 3
        )
        XCTAssertTrue(regular.canDiscuss)
        XCTAssertEqual(QuestionThreadRules.discussButtonLabel(count: regular.discussionMessageCount), "Discuss · 3")
        XCTAssertEqual(QuestionThreadRules.discussButtonLabel(count: nil), "Discuss")
        XCTAssertEqual(QuestionThreadRules.inChatDiscussLabel(count: 3, completed: false), "Discuss · 3")
        XCTAssertEqual(QuestionThreadRules.inChatDiscussLabel(count: 3, completed: true), "Discussion · 3")
        XCTAssertEqual(QuestionThreadRules.inChatDiscussLabel(count: nil, completed: false), "Discuss before answering")
        XCTAssertEqual(QuestionThreadRules.inChatDiscussLabel(count: 0, completed: true), "Discussion thread")

        let permission = PendingAgentQuestion(
            chatId: "cli_1", questionId: "owner_browser_access_1", title: "Orch", question: "Allow folder?",
            blocking: 1, createdAt: 1000, expiresAt: nil,
            answerPolicy: "owner",
            options: [PendingQuestionOption(label: "Allow", description: nil)]
        )
        XCTAssertFalse(permission.canDiscuss)

        let secret = PendingAgentQuestion(
            chatId: "cli_1", questionId: "owner_browser_access_secret_1", title: "Orch", question: "Enter token",
            blocking: 1, createdAt: 1000, expiresAt: nil,
            allowsText: true, passwordInput: true, threadId: "t1", actionId: "a1"
        )
        XCTAssertFalse(secret.canDiscuss)
    }

    func testProjectsThreadMessagesIntoNativeChatMessageStore() {
        let messages = [
            QuestionThreadMessage(
                id: "tm_1", threadId: "thr_1", seq: 1,
                senderKind: "human", senderId: "user_me", senderName: "Peter Maude",
                body: "What about Android?", inReplyTo: nil,
                deliveryState: "working", deliveryDetail: nil, deliveryGoal: "Checking Android",
                createdAt: 1000, updatedAt: 1001
            ),
            QuestionThreadMessage(
                id: "tm_2", threadId: "thr_1", seq: 2,
                senderKind: "agent", senderId: "cli_orch", senderName: "",
                body: "Android is safe.", inReplyTo: "tm_1",
                deliveryState: nil, deliveryDetail: nil, deliveryGoal: nil,
                createdAt: 2000, updatedAt: 2000
            ),
            QuestionThreadMessage(
                id: "tm_3", threadId: "thr_1", seq: 3,
                senderKind: "system", senderId: "system", senderName: "System",
                body: "Updated the question card above.", inReplyTo: nil,
                deliveryState: nil, deliveryDetail: nil, deliveryGoal: nil,
                createdAt: 3000, updatedAt: 3000
            ),
        ]

        XCTAssertEqual(QuestionThreadRules.activeWorkingStatus(for: messages), "Working: Checking Android")
        XCTAssertEqual(QuestionThreadRules.activeWorkingStatus(for: [], sending: true), "Sending…")
        XCTAssertNil(QuestionThreadRules.activeWorkingStatus(for: [], sending: false))

        let native = QuestionThreadRules.nativeChatMessages(
            from: messages,
            chatId: "cli_orch",
            agentName: "Release coordinator",
            currentUserId: "user_me"
        )
        XCTAssertEqual(native.count, 3)
        XCTAssertEqual(native[0].role, .user)
        XCTAssertEqual(native[0].chatId, "cli_orch")
        XCTAssertEqual(native[0].deliveryStatus, "Working: Checking Android")
        XCTAssertTrue(native[0].isOwnMessage)

        XCTAssertEqual(native[1].role, .assistant)
        XCTAssertEqual(native[1].senderLabel, "Release coordinator")
        XCTAssertEqual(native[1].method, "llmRequest")

        XCTAssertEqual(native[2].method, "system-status")
        XCTAssertEqual(native[2].systemStatus?.message, "Updated the question card above.")

        let store = NativeChatMessageStore()
        store.applyMessages(native, chatId: "cli_orch", loadingState: .ready)
        XCTAssertEqual(store.currentChatId, "cli_orch")
        XCTAssertEqual(store.loadingState, .ready)
        XCTAssertEqual(store.rows.count, 3)
        guard case .user(let u) = store.rows[0],
              case .assistant(let a) = store.rows[1],
              case .systemStatus(let s) = store.rows[2] else {
            return XCTFail("Expected [.user, .assistant, .systemStatus] rows, got \(store.rows)")
        }
        XCTAssertEqual(u.id, "tm_1")
        XCTAssertEqual(a.id, "tm_2")
        XCTAssertEqual(s.id, "tm_3")
    }

    func testParsesSidebarThreadIdAndPublishesLiveStreamBusUpdates() throws {
        let raw: [String: Any] = [
            "messageId": "cli_stream_toolcall_t1",
            "chatId": "cli_orch",
            "role": "assistant",
            "content": "",
            "method": "Bash",
            "status": "running",
            "timestamp": 1700000003000.0,
            "hiddenInChat": true,
            "sidebarThreadId": "thr_live_1",
        ]
        let parsed = try XCTUnwrap(NativeChatMessageStore.parseMessage(raw))
        XCTAssertTrue(parsed.hiddenInChat)
        XCTAssertEqual(parsed.sidebarThreadId, "thr_live_1")

        var received: [NativeChatMessage] = []
        let token = ThreadLiveStreamBus.shared.subscribe { threadId, rows in
            if threadId == "thr_live_1" { received = rows }
        }
        defer {
            ThreadLiveStreamBus.shared.unsubscribe(token)
            ThreadLiveStreamBus.shared.clear(threadId: "thr_live_1")
        }
        ThreadLiveStreamBus.shared.publish(threadId: "thr_live_1", messages: [parsed])
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received[0].id, "cli_stream_toolcall_t1")
        XCTAssertEqual(ThreadLiveStreamBus.shared.messages(for: "thr_live_1").count, 1)

        let deepLinkReq = QuestionThreadOpenRequest(
            chatId: "cli_orch",
            questionId: "",
            title: "Release timing",
            question: "",
            threadId: "thr_live_1"
        )
        XCTAssertEqual(deepLinkReq.id, "thr_live_1")
        XCTAssertEqual(deepLinkReq.threadId, "thr_live_1")
    }

    func testActiveThreadBarSelectionOrderingAndFormatting() throws {
        let json = """
        {
          "threads": [
            {
              "id": "thr_empty",
              "chatId": "cli_orch",
              "anchorKind": "question",
              "anchorId": "q_empty",
              "title": "Empty draft",
              "status": "open",
              "messageCount": 0,
              "createdAt": 1000,
              "updatedAt": 9999
            },
            {
              "id": "thr_closed",
              "chatId": "cli_orch",
              "anchorKind": "question",
              "anchorId": "q_closed",
              "title": "Answered card",
              "status": "closed",
              "messageCount": 4,
              "createdAt": 1000,
              "updatedAt": 9999,
              "lastMessagePreview": "Done",
              "lastSenderKind": "agent"
            },
            {
              "id": "thr_idle_newer",
              "chatId": "cli_orch",
              "anchorKind": "question",
              "anchorId": "q_idle",
              "title": "Threads v2",
              "status": "open",
              "messageCount": 6,
              "createdAt": 1000,
              "updatedAt": 8000,
              "lastMessagePreview": "Carry on\\nwith the bar",
              "lastSenderKind": "human"
            },
            {
              "id": "thr_working",
              "chatId": "cli_orch",
              "anchorKind": "question",
              "anchorId": "q_work",
              "title": "Deploy plan",
              "status": "open",
              "messageCount": 2,
              "createdAt": 1000,
              "updatedAt": 5000,
              "lastMessagePreview": "Check tests",
              "lastSenderKind": "human",
              "activeState": "working",
              "activeGoal": "Running Vitest"
            }
          ]
        }
        """
        let decoded = try XCTUnwrap(QuestionThreadRules.decodeListResponse(Data(json.utf8)))
        let active = QuestionThreadRules.activeThreads(from: decoded)
        XCTAssertEqual(active.map(\.id), ["thr_working", "thr_idle_newer"])
        XCTAssertEqual(QuestionThreadRules.activeThreadSubtitle(for: active[0]), "Working: Running Vitest")
        XCTAssertEqual(QuestionThreadRules.activeThreadSubtitle(for: active[1]), "You: Carry on with the bar")

        let req = QuestionThreadOpenRequest(record: active[0])
        XCTAssertEqual(req.threadId, "thr_working")
        XCTAssertEqual(req.questionId, "q_work")
        XCTAssertEqual(req.title, "Deploy plan")
        XCTAssertEqual(req.initialTab, .discussion)
    }

    func testTabTitleFormattingForQuestionAndDiscussionTabs() {
        XCTAssertEqual(QuestionThreadRules.questionTabTitle(updated: false, answered: false, withdrawn: false), "Question")
        XCTAssertEqual(QuestionThreadRules.questionTabTitle(updated: true, answered: false, withdrawn: false), "Question •")
        XCTAssertEqual(QuestionThreadRules.questionTabTitle(updated: false, answered: true, withdrawn: false), "Question ✓")
        XCTAssertEqual(QuestionThreadRules.questionTabTitle(updated: false, answered: false, withdrawn: true), "Question")
        XCTAssertEqual(QuestionThreadRules.discussionTabTitle(messageCount: 0), "Discussion")
        XCTAssertEqual(QuestionThreadRules.discussionTabTitle(messageCount: 19), "Discussion · 19")
    }

    func testDecodesForkedContextMetadataAndStreamChatRouting() throws {
        let json = """
        {
          "threads": [
            {
              "id": "thr_shared",
              "chatId": "cli_parent",
              "anchorKind": "question",
              "anchorId": "q_1",
              "title": "Shared thread",
              "status": "open",
              "contextMode": "shared",
              "messageCount": 2,
              "createdAt": 1000,
              "updatedAt": 2000
            },
            {
              "id": "thr_forked_native",
              "chatId": "cli_parent",
              "anchorKind": "question",
              "anchorId": "q_2",
              "title": "Deep dive",
              "status": "open",
              "contextMode": "forked",
              "workerChatId": "cli_worker_123",
              "forkedAt": 2500,
              "forkStrategy": "native-fork",
              "messageCount": 3,
              "createdAt": 1000,
              "updatedAt": 3000
            },
            {
              "id": "thr_forked_briefed",
              "chatId": "cli_parent",
              "anchorKind": "question",
              "anchorId": "q_3",
              "title": "Agy dive",
              "status": "open",
              "contextMode": "forked",
              "workerChatId": "cli_worker_456",
              "forkStrategy": "briefed-fresh",
              "messageCount": 1,
              "createdAt": 1000,
              "updatedAt": 2800
            }
          ]
        }
        """
        let decoded = try XCTUnwrap(QuestionThreadRules.decodeListResponse(Data(json.utf8)))
        XCTAssertEqual(decoded.count, 3)

        XCTAssertFalse(decoded[0].isForked)
        XCTAssertEqual(decoded[0].streamChatId, "cli_parent")
        XCTAssertEqual(decoded[0].forkStrategyBadge, "Isolated")

        XCTAssertTrue(decoded[1].isForked)
        XCTAssertEqual(decoded[1].workerChatId, "cli_worker_123")
        XCTAssertEqual(decoded[1].streamChatId, "cli_worker_123")
        XCTAssertEqual(decoded[1].forkStrategyBadge, "Full copy")

        XCTAssertTrue(decoded[2].isForked)
        XCTAssertEqual(decoded[2].streamChatId, "cli_worker_456")
        XCTAssertEqual(decoded[2].forkStrategyBadge, "Briefed")
    }
}
