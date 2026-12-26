import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI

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

        let sharedAskedOfYou = PendingAgentQuestion(
            chatId: "cli_shared_1", questionId: "cli_ask_user_shared_0", title: "WAC", question: "Pick default role?",
            blocking: 1, createdAt: 1000, expiresAt: nil,
            discussionThreadId: "thr_shared_1", discussionMessageCount: 2
        )
        XCTAssertTrue(sharedAskedOfYou.canDiscuss)

        let mention = PendingAgentQuestion(
            chatId: "cli_1", questionId: "m1", title: "Orch", question: "@george check this",
            blocking: 0, createdAt: 1000, expiresAt: nil, kind: "mention"
        )
        XCTAssertFalse(mention.canDiscuss)

        let macDialog = PendingAgentQuestion(
            chatId: "mac-dialog:mac-studio", questionId: "d1", title: "Mac Studio", question: "Allow?",
            blocking: 1, createdAt: 1000, expiresAt: nil
        )
        XCTAssertFalse(macDialog.canDiscuss)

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

    func testRoomTopicsDecodingOrderingAndStreamRouting() throws {
        let json = """
        {
          "threads": [
            {
              "id": "thr_closed",
              "chatId": "room_31project",
              "anchorKind": "topic",
              "title": "Old roll",
              "summary": "Landed cleanly",
              "status": "closed",
              "messageCount": 4,
              "createdAt": 1000,
              "updatedAt": 9000
            },
            {
              "id": "thr_live",
              "chatId": "room_31project",
              "anchorKind": "topic",
              "title": "Dashboard freshness",
              "summary": "Option B 1-5 min",
              "defaultAgentKey": "agent:mac-studio/cli_coord",
              "defaultAgentTitle": "3.1 coordinator",
              "status": "open",
              "messageCount": 5,
              "createdAt": 1000,
              "updatedAt": 4000,
              "activeState": "working",
              "activeGoal": "Checking BigQuery view"
            },
            {
              "id": "thr_pinned",
              "chatId": "room_31project",
              "anchorKind": "topic",
              "title": "B60 tax repair",
              "summary": "Running in batches",
              "defaultAgentKey": "agent:mac-studio/cli_coord",
              "defaultAgentTitle": "3.1 coordinator",
              "pinned": true,
              "status": "open",
              "messageCount": 12,
              "createdAt": 1000,
              "updatedAt": 2000,
              "lastSenderName": "George"
            },
            {
              "id": "thr_forked_topic",
              "chatId": "room_31project",
              "anchorKind": "topic",
              "title": "Holiday redesign",
              "defaultAgentKey": "agent:mac-studio/cli_coord",
              "defaultAgentTitle": "3.1 coordinator",
              "status": "open",
              "contextMode": "forked",
              "workerChatId": "cli_fork_holiday",
              "messageCount": 3,
              "createdAt": 1000,
              "updatedAt": 5000
            }
          ]
        }
        """
        let decoded = try XCTUnwrap(QuestionThreadRules.decodeListResponse(Data(json.utf8)))
        let openOrdered = QuestionThreadRules.roomTopics(from: decoded, includeClosed: false)
        XCTAssertEqual(openOrdered.map(\.id), ["thr_pinned", "thr_live", "thr_forked_topic"])

        let allOrdered = QuestionThreadRules.roomTopics(from: decoded, includeClosed: true)
        XCTAssertEqual(allOrdered.map(\.id), ["thr_pinned", "thr_live", "thr_forked_topic", "thr_closed"])

        let pinned = openOrdered[0]
        XCTAssertTrue(pinned.isRoomTopic)
        XCTAssertTrue(pinned.isPinned)
        XCTAssertEqual(pinned.defaultAgentChatId, "cli_coord")
        XCTAssertEqual(pinned.streamChatId, "cli_coord")
        XCTAssertEqual(pinned.summary, "Running in batches")
        XCTAssertEqual(pinned.lastSenderName, "George")

        let req = QuestionThreadOpenRequest(record: pinned)
        XCTAssertEqual(req.threadId, "thr_pinned")
        XCTAssertEqual(req.questionId, "")
        XCTAssertEqual(req.question, "")

        let forked = openOrdered[2]
        XCTAssertEqual(forked.streamChatId, "cli_fork_holiday")

        let rawFeedMsg: [String: Any] = [
            "messageId": "user_msg_feed_1",
            "chatId": "room_31project",
            "role": "user",
            "content": "Where is B60?",
            "timestamp": 1700000001000.0,
            "isRoom": true,
            "filedTopic": ["threadId": "thr_pinned", "title": "B60 tax repair"],
        ]
        let parsedFeed = try XCTUnwrap(NativeChatMessageStore.parseMessage(rawFeedMsg))
        XCTAssertEqual(parsedFeed.filedTopicId, "thr_pinned")
        XCTAssertEqual(parsedFeed.filedTopicTitle, "B60 tax repair")
    }

    @MainActor
    func testRoomTopicsControllerPushPopAndBarSnapshot() throws {
        let controller = RoomTopicsController()
        controller.setRoom("room_nav_test", tokenProvider: nil)
        XCTAssertTrue(controller.barSnapshot.isRoom)
        XCTAssertFalse(controller.barSnapshot.hasActiveTopic)

        // Without push host attached, openTopic declines so callers fall back cleanly.
        let feedReq = QuestionThreadOpenRequest(
            chatId: "room_nav_test",
            questionId: "",
            title: "B60 tax repair",
            question: "",
            threadId: "thr_nav_1"
        )
        XCTAssertFalse(controller.openTopic(feedReq))

        // With push host attached, openTopic pushes in-place and updates the bar snapshot.
        controller.isPushNavigationAttached = true
        XCTAssertTrue(controller.openTopic(feedReq))
        XCTAssertEqual(controller.activeTopic?.threadId, "thr_nav_1")
        XCTAssertTrue(controller.barSnapshot.hasActiveTopic)
        XCTAssertEqual(controller.barSnapshot.activeTopicTitle, "B60 tax repair")

        let loadedRecord = QuestionThreadRecord(
            id: "thr_nav_1",
            chatId: "room_nav_test",
            machineId: nil,
            anchorKind: "topic",
            anchorId: nil,
            title: "B60 tax repair (updated)",
            summary: "Batch 10 live",
            defaultAgentKey: "agent:mac-studio/cli_coord",
            defaultAgentTitle: "3.1 coordinator",
            pinned: true,
            status: "open",
            contextMode: "shared",
            workerChatId: nil,
            forkedAt: nil,
            forkStrategy: nil,
            messageCount: 5,
            createdAt: 1000,
            updatedAt: 2000,
            closedAt: nil,
            lastMessagePreview: nil,
            lastSenderKind: nil,
            lastSenderName: nil,
            activeState: nil,
            activeGoal: nil
        )
        controller.syncActiveTopicRecord(loadedRecord)
        XCTAssertEqual(controller.barSnapshot.activeTopicTitle, "B60 tax repair (updated)")
        XCTAssertEqual(controller.barSnapshot.activeTopicSummary, "Batch 10 live")
        XCTAssertEqual(controller.barSnapshot.activeTopicAgentTitle, "3.1 coordinator")
        XCTAssertTrue(controller.barSnapshot.activeTopicCanFork)
        XCTAssertFalse(controller.barSnapshot.activeTopicForked)

        // Switching to All feed from inside a pushed topic pops cleanly and switches mode.
        controller.selectViewMode(.feed)
        XCTAssertNil(controller.activeTopic)
        XCTAssertFalse(controller.barSnapshot.hasActiveTopic)
        XCTAssertEqual(controller.effectiveMode, .feed)
    }

    @MainActor
    func testRoomTopicsControllerStagedSlideAndResponseCache() async throws {
        let controller = RoomTopicsController()
        controller.setRoom("room_slide_test", tokenProvider: nil)
        controller.isPushNavigationAttached = true
        controller.isSlideHostAttached = true

        let record = QuestionThreadRecord(
            id: "thr_slide_1",
            chatId: "room_slide_test",
            anchorKind: "topic",
            title: "Smooth slide topic",
            summary: "Pre-seeded summary",
            defaultAgentKey: "agent:mac-studio/cli_coord",
            defaultAgentTitle: "3.1 coordinator",
            status: "open",
            messageCount: 1,
            createdAt: 1000,
            updatedAt: 2000
        )
        let msg = QuestionThreadMessage(
            id: "tm_cached_1",
            threadId: "thr_slide_1",
            seq: 1,
            senderKind: "agent",
            senderId: "cli_coord",
            senderName: "3.1 coordinator",
            body: "Already cached before slide.",
            inReplyTo: nil,
            deliveryState: nil,
            deliveryDetail: nil,
            deliveryGoal: nil,
            createdAt: 1500,
            updatedAt: 1500
        )
        let response = QuestionThreadResponse(thread: record, messages: [msg], question: nil)
        controller.cacheResponse(response)
        let cached = try XCTUnwrap(controller.cachedEntry(for: "thr_slide_1"))
        XCTAssertEqual(cached.response.messages.count, 1)
        XCTAssertEqual(cached.response.messages[0].id, "tm_cached_1")

        // When the GPU slide host is attached, pushing starts the slide gate and
        // waits for commitTopicBarTransition() before morphing the top bar.
        controller.pushTopic(record)
        XCTAssertEqual(controller.activeTopic?.threadId, "thr_slide_1")
        XCTAssertTrue(controller.isTopicSlidingIn)
        XCTAssertFalse(controller.lastTopicTransitionWasPop)
        XCTAssertFalse(controller.barSnapshot.hasActiveTopic)

        controller.commitTopicBarTransition()
        XCTAssertTrue(controller.barSnapshot.hasActiveTopic)
        XCTAssertEqual(controller.barSnapshot.activeTopicTitle, "Smooth slide topic")

        // Suspended waiters resume as soon as finishTopicSlideIn() runs.
        var resumed = false
        let waiter = Task { @MainActor in
            await controller.waitForSlideSettle()
            resumed = true
        }
        await Task.yield()
        XCTAssertFalse(resumed)
        controller.finishTopicSlideIn()
        await waiter.value
        XCTAssertTrue(resumed)
        XCTAssertFalse(controller.isTopicSlidingIn)

        // Popping marks the reverse transition direction and clears active topic.
        controller.popTopic()
        XCTAssertTrue(controller.lastTopicTransitionWasPop)
        XCTAssertNil(controller.activeTopic)
        XCTAssertFalse(controller.barSnapshot.hasActiveTopic)

        // Invalidation drops cached entry, and switching rooms clears cache.
        controller.invalidateCachedResponse(for: "thr_slide_1")
        XCTAssertNil(controller.cachedEntry(for: "thr_slide_1"))

        controller.cacheResponse(response)
        XCTAssertNotNil(controller.cachedEntry(for: "thr_slide_1"))
        controller.setRoom("room_other", tokenProvider: nil)
        XCTAssertNil(controller.cachedEntry(for: "thr_slide_1"))
    }

    func testComposerChromeLayoutGuardsAgainstStaleNavigationFrameBelowBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 669, height: 678)
        let safeBottom: CGFloat = 21
        let contentBottomInset: CGFloat = 62

        // Live navigation frame inside bounds stays untouched.
        let liveNav = CGRect(x: 138, y: 595, width: 393, height: 62)
        XCTAssertEqual(
            ComposerChromeLayout.resolvedNavigationFrame(liveNav, in: bounds, safeBottom: safeBottom, contentBottomInset: contentBottomInset),
            liveNav
        )

        // Stale navigation frame measured from a taller window (e.g. open Duo upright 951pt)
        // falls back to contentBottomInset above safeBottom instead of collapsing behind the bar.
        let staleNav = CGRect(x: 138, y: 868, width: 393, height: 62)
        let resolved = ComposerChromeLayout.resolvedNavigationFrame(staleNav, in: bounds, safeBottom: safeBottom, contentBottomInset: contentBottomInset)
        XCTAssertEqual(resolved.minY, bounds.maxY - safeBottom - contentBottomInset)
        let placement = ComposerChromeLayout.placement(
            bounds: bounds, safeBottom: safeBottom, safeLeading: 0,
            navigation: resolved, progress: 0, bounce: 0, keyboardInset: safeBottom
        )
        XCTAssertEqual(placement.bottom, -(safeBottom + contentBottomInset + 8))
    }

    @MainActor
    func testThreadPaginationDecodingMergeAndLoadMoreCount() throws {
        let json = """
        {
          "thread": {
            "id": "thr_long",
            "chatId": "room_31project",
            "anchorKind": "topic",
            "title": "3.1 builds and test list",
            "status": "open",
            "messageCount": 213,
            "createdAt": 1000,
            "updatedAt": 9000
          },
          "messages": [
            {
              "id": "tm_14",
              "threadId": "thr_long",
              "seq": 14,
              "senderKind": "human",
              "senderId": "user_peter",
              "senderName": "Peter",
              "body": "Window start",
              "createdAt": 2000,
              "updatedAt": 2000
            },
            {
              "id": "tm_213",
              "threadId": "thr_long",
              "seq": 213,
              "senderKind": "agent",
              "senderId": "agent:mac/cli_coord",
              "senderName": "3.1 coordinator",
              "body": "Latest reply",
              "createdAt": 9000,
              "updatedAt": 9000
            }
          ],
          "question": null,
          "hasOlder": true,
          "olderCount": 13
        }
        """
        let decoded = try XCTUnwrap(QuestionThreadRules.decodeResponse(Data(json.utf8)))
        XCTAssertEqual(decoded.hasOlder, true)
        XCTAssertEqual(decoded.olderCount, 13)
        XCTAssertEqual(decoded.messages.map(\.seq), [14, 213])

        // Prepending an older page puts seq 1..13 ahead of seq 14..213 without duplicates.
        let olderMsg = QuestionThreadMessage(
            id: "tm_1",
            threadId: "thr_long",
            seq: 1,
            senderKind: "human",
            senderId: "user_peter",
            senderName: "Peter",
            body: "Oldest message",
            inReplyTo: nil,
            deliveryState: nil,
            deliveryDetail: nil,
            deliveryGoal: nil,
            createdAt: 1000,
            updatedAt: 1000
        )
        let expanded = QuestionThreadRules.prependOlderPage(existing: decoded.messages, olderPage: [olderMsg, decoded.messages[0]])
        XCTAssertEqual(expanded.map(\.seq), [1, 14, 213])

        // A background refresh returning only the newest window (seq 15..214) preserves earlier pages (seq 1, 14).
        let newestMsg = QuestionThreadMessage(
            id: "tm_214",
            threadId: "thr_long",
            seq: 214,
            senderKind: "agent",
            senderId: "agent:mac/cli_coord",
            senderName: "3.1 coordinator",
            body: "Follow-up reply",
            inReplyTo: nil,
            deliveryState: nil,
            deliveryDetail: nil,
            deliveryGoal: nil,
            createdAt: 9500,
            updatedAt: 9500
        )
        let merged = QuestionThreadRules.mergeLatestWindow(
            existing: expanded,
            incoming: [decoded.messages[1], newestMsg],
            existingOlderCount: 0,
            incomingOlderCount: 14
        )
        XCTAssertEqual(merged.messages.map(\.seq), [1, 14, 213, 214])
        XCTAssertEqual(merged.olderCount, 0)

        // If a burst > 200 leaves a gap between existing.last and incoming.first, snap cleanly to the new tail.
        let farFutureMsg = QuestionThreadMessage(
            id: "tm_500",
            threadId: "thr_long",
            seq: 500,
            senderKind: "agent",
            senderId: "agent:mac/cli_coord",
            senderName: "3.1 coordinator",
            body: "Far newer message",
            inReplyTo: nil,
            deliveryState: nil,
            deliveryDetail: nil,
            deliveryGoal: nil,
            createdAt: 50_000,
            updatedAt: 50_000
        )
        let gapped = QuestionThreadRules.mergeLatestWindow(
            existing: expanded,
            incoming: [farFutureMsg],
            existingOlderCount: 0,
            incomingOlderCount: 499
        )
        XCTAssertEqual(gapped.messages.map(\.seq), [500])
        XCTAssertEqual(gapped.olderCount, 499)

        // NativeChatMessageStore forwards truncatedCount for the "Load N more messages" banner.
        let store = NativeChatMessageStore()
        let projected = QuestionThreadRules.nativeChatMessages(from: decoded.messages, chatId: "room_31project")
        store.applyMessages(projected, chatId: "room_31project", loadingState: .ready, truncatedCount: 13)
        XCTAssertEqual(store.truncatedCount, 13)

        // Filed room feed messages are never split across parts (avoiding duplicate "Filed to …" pills).
        var tallFiled = NativeChatMessage(
            id: "user_msg_tall_filed",
            chatId: "room_31project",
            role: .user,
            content: Array(repeating: "Line of text for a tall message.", count: 80).joined(separator: "\n\n"),
            status: "completed",
            method: "user-message",
            timestamp: 9000
        )
        tallFiled.filedTopicId = "thr_long"
        tallFiled.filedTopicTitle = "3.1 builds and test list"
        XCTAssertFalse(NativeChatMessageParts.splittable(tallFiled))
    }
}
