import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulThemeKit
@testable import RipulUI

/// Which tall messages split into parts, and what each part carries (`splitTallMessages`).
/// On Peter's Duo (23 November 2026) a relayed agent task split into parts that didn't line up,
/// with its avatar at the first join and its delivery note under every part.
final class NativeChatMessagePartsTests: XCTestCase {
    /// Paragraphs, lists, tables and code: well over the split threshold at a phone's width.
    private let tall: String = (1...24).map { i -> String in
        switch i % 6 {
        case 2: return "Steps:\n\n- one item that runs on a while\n- another item\n- a third"
        case 4: return "| Arm | Busy ms |\n|---|---|\n| a | 200 |\n| b | 207 |"
        case 5: return "```swift\nlet value = measure(row: 1, width: 440) // a line of code\n```"
        default: return "**Finding \(i).** " + String(repeating: "A sentence long enough to wrap at a phone's width. ", count: 4)
        }
    }.joined(separator: "\n\n")

    private func message(_ id: String, own: Bool = true, group: Bool = false) -> NativeChatMessage {
        var m = NativeChatMessage(id: id, chatId: "c", role: .user, content: tall, timestamp: 1)
        m.isOwnMessage = own
        m.isGroupChat = group
        return m
    }

    func testOwnTallMessageSplitsAndOnlyTheLastPartCarriesItsDeliveryNote() {
        var m = message("own")
        m.deliveryStatus = "Steered into the running task."
        let parts = NativeChatMessageParts.split(m)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.filter { $0.deliveryStatus != nil }.map(\.id), [parts.last!.id])
        XCTAssertEqual(parts.map(\.content).joined(separator: "\n\n"), tall)
    }

    func testIncomingGroupAndQuotedMessagesSplitWithHeaderOnFirstAndDeliveryOnLast() {
        var task = message("task", own: false, group: true)
        task.senderLabel = "Chat loading performance (sent a task)"
        task.deliveryStatus = "The reply goes back to Chat loading performance automatically."
        task.replyQuote = NativeReplyQuote(
            correlationId: "orig_1",
            senderDisplayName: "Fixture agent",
            excerpt: "Earlier message."
        )
        let taskParts = NativeChatMessageParts.split(task)
        XCTAssertGreaterThan(taskParts.count, 1)
        XCTAssertEqual(taskParts.filter { $0.replyQuote != nil }.map(\.id), [taskParts.first!.id])
        XCTAssertEqual(taskParts.filter { $0.deliveryStatus != nil }.map(\.id), [taskParts.last!.id])
        XCTAssertEqual(taskParts.map(\.content).joined(separator: "\n\n"), tall)

        var person = message("person", own: false, group: true)
        person.senderLabel = "A person"
        XCTAssertGreaterThan(NativeChatMessageParts.split(person).count, 1)

        var roomPost = message("room", own: false, group: true)
        roomPost.isRoom = true
        roomPost.senderLabel = "Room agent"
        let roomParts = NativeChatMessageParts.split(roomPost)
        XCTAssertGreaterThan(roomParts.count, 1)
        XCTAssertEqual(roomParts.map(\.content).joined(separator: "\n\n"), tall)
    }

    func testFinalizedAssistantMessageSplitsWhileStreamingStaysWhole() {
        var assistant = NativeChatMessage(id: "asst_1", chatId: "c", role: .assistant, content: tall, timestamp: 100)
        assistant.status = "streaming"
        assistant.thinking = "Reasoning step"
        assistant.deliveryStatus = "Delivered back to parent"
        XCTAssertEqual(NativeChatMessageParts.split(assistant).map(\.id), ["asst_1"], "Streaming assistant message must stay whole")

        assistant.status = "completed"
        assistant.isThinkingStreaming = true
        XCTAssertEqual(NativeChatMessageParts.split(assistant).map(\.id), ["asst_1"], "Message with streaming thinking must stay whole")

        assistant.isThinkingStreaming = false
        let parts = NativeChatMessageParts.split(assistant)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertEqual(parts.filter { $0.thinking != nil }.map(\.id), [parts.first!.id])
        XCTAssertEqual(parts.filter { $0.deliveryStatus != nil }.map(\.id), [parts.last!.id])
        XCTAssertEqual(parts.map(\.content).joined(separator: "\n\n"), tall)
        XCTAssertEqual(parts.first?.wholeMessage.id, "asst_1")
    }

    @MainActor
    func testStoreKeepsStreamingAssistantWholeAndSplitsOnCompletionWithWebRowIdMapping() {
        let store = NativeChatMessageStore()
        let wireStreaming: [String: Any] = [
            "messageId": "asst_stream",
            "chatId": "cli_test",
            "role": "assistant",
            "content": tall,
            "status": "streaming",
            "timestamp": 1000,
        ]
        store.applyAdd(wireStreaming)
        XCTAssertEqual(store.rows.map(\.id), ["asst_stream"])

        // Token patch while still streaming stays a single row.
        var wireMore = wireStreaming
        wireMore["content"] = tall + "\n\nExtra streamed paragraph."
        store.applyPatch([wireMore], chatId: "cli_test")
        XCTAssertEqual(store.rows.map(\.id), ["asst_stream"])

        // Finalizing transitions cleanly to split parts and maps web/native row IDs both ways.
        var wireDone = wireMore
        wireDone["status"] = "completed"
        store.applyPatch([wireDone], chatId: "cli_test")
        XCTAssertGreaterThan(store.rows.count, 1)
        XCTAssertEqual(store.rows.first?.id, "asst_stream#p0")
        XCTAssertEqual(store.resolveNativeRowId(forWebRowId: "asst_stream"), "asst_stream#p0")
        XCTAssertEqual(store.resolveWebRowId(forNativeRowId: store.rows.last!.id), "asst_stream")
    }

    /// A split message reads as one bubble only while each part is as wide as the part above it. On
    /// Peter's Duo (22 December 2026) a schedule's message had its list in half the width of its
    /// opening line: the avatar beside the last part took the other half of the row. So each part is
    /// drawn here by the row the chat draws it with, from what the page sends, and the bubble's edges
    /// are compared on the two sides of every join.
    @available(iOS 17.0, macOS 14.0, *)
    @MainActor
    func testEveryPartOfASplitMessageHasTheSameEdges() throws {
        let agent: [String: Any] = ["agentId": "cli_other", "title": "Build checker"]
        let kinds: [(name: String, chatId: String, wire: [String: Any])] = [
            ("own", "cli_1", ["role": "user", "isOwnMessage": true]),
            ("own, in a shared chat", "cli_1",
             ["role": "user", "isOwnMessage": true, "isGroupChat": true, "senderLabel": "Peter Maude", "senderUserId": "user_peter"]),
            ("another person, in a shared chat", "cli_1",
             ["role": "user", "isOwnMessage": false, "isGroupChat": true, "senderLabel": "Eden Heath", "senderUserId": "user_eden"]),
            ("a schedule", "cli_1",
             ["role": "user", "isOwnMessage": false, "isGroupChat": true, "senderLabel": "Morning triage \u{00B7} Schedule",
              "deliveryStatus": "Sent by a schedule, not typed by anyone."]),
            ("another chat", "cli_1",
             ["role": "user", "isOwnMessage": false, "isGroupChat": true, "senderLabel": "Build checker", "senderAgent": agent]),
            ("a notice", "cli_1",
             ["role": "user", "isOwnMessage": false, "isGroupChat": true, "senderLabel": "Answer", "senderNotice": "answer"]),
            ("own, in a room", "room_leads",
             ["role": "user", "isOwnMessage": true, "isRoom": true, "isGroupChat": true, "senderLabel": "Peter Maude", "senderUserId": "user_peter"]),
            ("another chat, in a room", "room_leads",
             ["role": "user", "isOwnMessage": false, "isRoom": true, "isGroupChat": true, "senderLabel": "Build checker", "senderAgent": agent]),
            ("a reply", "cli_1", ["role": "assistant", "status": "completed"]),
        ]
        // The chat's width on a phone, and on an open Duo.
        for width in [CGFloat(416), 643] {
            for kind in kinds {
                let store = NativeChatMessageStore()
                var wire = kind.wire
                wire["messageId"] = "tall"
                wire["chatId"] = kind.chatId
                wire["content"] = tall
                wire["timestamp"] = 1_000.0
                store.applyBackfill([wire], chatId: kind.chatId)
                XCTAssertGreaterThan(store.rows.count, 1, "\(kind.name): the message must be split for its joins to be checked")
                let parts = try store.rows.map { row in
                    try XCTUnwrap(DrawnRow(row, store: store, width: width), "\(kind.name) at \(width): \(row.id) was not drawn")
                }
                for (above, below) in zip(parts, parts.dropFirst()) {
                    let join = "\(kind.name) at \(Int(width)) pt, \(above.id) to \(below.id)"
                    let upper = try XCTUnwrap(above.edges(atBottom: true), "\(join): nothing drawn above the join")
                    let lower = try XCTUnwrap(below.edges(atBottom: false), "\(join): nothing drawn below the join")
                    XCTAssertEqual(lower.lowerBound, upper.lowerBound, accuracy: 1, "\(join): the left edge moves")
                    XCTAssertEqual(lower.upperBound, upper.upperBound, accuracy: 1, "\(join): the right edge moves")
                }
            }
        }
    }

    /// A chat row drawn at the chat's width on nothing, so that whatever isn't clear is what it paints
    /// (a reply's card is only a faint tint).
    @available(iOS 17.0, macOS 14.0, *)
    @MainActor
    private struct DrawnRow {
        let id: String
        private let image: CGImage
        private let bytes: [UInt8]

        init?(_ row: NativeChatRow, store: NativeChatMessageStore, width: CGFloat) {
            let renderer = ImageRenderer(content: NativeChatRowContainerView(
                row: row, isToolbarOpen: false, isHighlighted: false,
                store: store, bridge: nil, actions: NativeChatRowActions()
            ).frame(width: width))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            guard let context = CGContext(
                data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            id = row.id
            self.image = image
            self.bytes = bytes
        }

        /// The left and right edges, in points, of what the row's last or first line of pixels paints.
        func edges(atBottom: Bool) -> ClosedRange<CGFloat>? {
            let y = atBottom ? image.height - 1 : 0
            let painted = (0..<image.width).filter { bytes[(y * image.width + $0) * 4 + 3] > 0 }
            guard let left = painted.first, let right = painted.last else { return nil }
            return CGFloat(left)...CGFloat(right + 1)
        }
    }

    func testOwnMessageInAGroupStillSplits() {
        XCTAssertGreaterThan(NativeChatMessageParts.split(message("mine", group: true)).count, 1)
    }

    func testMessagesWithMoreThanWordsStayWhole() {
        var tagged = message("tagged")
        tagged.contextTags = [NativeContextTag(tagName: "file", label: "a.swift", content: "x")]
        XCTAssertEqual(NativeChatMessageParts.split(tagged).count, 1)
        var noted = message("noted")
        noted.isNote = true
        XCTAssertEqual(NativeChatMessageParts.split(noted).count, 1)
    }

    func testCompletedNonInteractiveAskUserCompletionSplitsWhileInteractiveQuestionsStayWhole() {
        // Persisted LLM completions (`*_llm_*_completion`) arrive from ThreadService/forwarder as
        // `askUser` actions with `enableChatInput: true`, `expectsResponse: true`, `responseKey: nil`,
        // and no options/inputs/tables/permission chrome. They render plain Markdown from
        // `askUser.question` and must split instead of forming monolithic 2,500+ pt rows (~96 ms layout).
        let plainCompletion = NativeAskUser(
            question: tall,
            options: [],
            multiSelect: false,
            severity: nil,
            expectsResponse: true,
            enableChatInput: true,
            completed: true,
            responseKey: nil
        )
        let completionMsg = NativeChatMessage(
            id: "chat_llm_1796724092992_completion",
            chatId: "c",
            role: .assistant,
            content: "",
            status: "completed",
            method: "askUser",
            askUser: plainCompletion,
            timestamp: 200
        )
        let parts = NativeChatMessageParts.split(completionMsg)
        XCTAssertGreaterThan(parts.count, 1, "Tall persisted askUser completion must split into parts")
        XCTAssertTrue(parts.allSatisfy { $0.askUser == nil }, "Split completion parts render plain Markdown via content")
        XCTAssertEqual(parts.map(\.content).joined(separator: "\n\n"), tall)
        XCTAssertEqual(parts.first?.wholeMessage.askUser?.question, tall, "wholeMessage preserves full askUser for copy/reply")

        // Real interactive questions (with options, Discuss responseKey, recorded answer, or permission) stay whole.
        let interactive = NativeAskUser(
            question: tall,
            options: [NativeAskUser.Option(label: "Yes", value: "yes")],
            multiSelect: false,
            severity: nil,
            expectsResponse: true,
            completed: false
        )
        let interactiveMsg = NativeChatMessage(
            id: "ask_interactive",
            chatId: "c",
            role: .assistant,
            content: "",
            method: "askUser",
            askUser: interactive,
            timestamp: 201
        )
        XCTAssertEqual(NativeChatMessageParts.split(interactiveMsg).count, 1)

        let discussable = NativeAskUser(
            question: tall,
            options: [],
            multiSelect: false,
            severity: nil,
            expectsResponse: true,
            enableChatInput: true,
            completed: false,
            responseKey: "q_discuss_123"
        )
        let discussableMsg = NativeChatMessage(
            id: "ask_discussable",
            chatId: "c",
            role: .assistant,
            content: "",
            method: "askUser",
            askUser: discussable,
            timestamp: 202
        )
        XCTAssertEqual(NativeChatMessageParts.split(discussableMsg).count, 1)

        let answered = NativeAskUser(
            question: tall,
            options: [],
            multiSelect: false,
            severity: nil,
            expectsResponse: false,
            completed: true,
            answer: "Proceed"
        )
        let answeredMsg = NativeChatMessage(
            id: "ask_answered",
            chatId: "c",
            role: .assistant,
            content: "",
            method: "askUser",
            askUser: answered,
            timestamp: 203
        )
        XCTAssertEqual(NativeChatMessageParts.split(answeredMsg).count, 1)
    }
}
