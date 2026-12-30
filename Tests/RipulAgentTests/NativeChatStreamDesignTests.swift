import XCTest
import SwiftUI
#if os(iOS)
import UIKit
#endif
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI

final class NativeChatStreamDesignTests: XCTestCase {

    private func makeToolMsg(
        _ id: String,
        label: String,
        toolName: String? = nil,
        rendererName: String? = nil,
        status: String = "completed",
        timestamp: Double,
        thinking: String? = nil,
        taskStatus: String? = nil,
        agentCommsTarget: String? = nil
    ) -> [String: Any] {
        var toolCall: [String: Any] = [
            "id": id,
            "toolName": toolName ?? label,
            "label": label,
            "rendererName": rendererName ?? label,
            "status": status,
        ]
        if let taskStatus {
            toolCall["detail"] = [
                "id": id,
                "toolName": toolName ?? label,
                "status": taskStatus,
                "timestamp": timestamp,
                "arguments": "{}",
                "diagnostics": "{}",
                "task": [
                    "id": "task-\(id)",
                    "type": "local_bash",
                    "title": label,
                    "status": taskStatus,
                    "entries": [] as [[String: Any]],
                    "totalCount": 0,
                    "synthetic": false,
                ] as [String: Any],
            ] as [String: Any]
        }
        if let agentCommsTarget {
            toolCall["agentComms"] = [
                "kind": "send",
                "verb": "Message to",
                "target": ["name": agentCommsTarget],
                "status": ["text": "Replied", "tone": "ok"],
                "sent": "Checking status",
                "reply": "All good",
                "details": [] as [[String: Any]],
            ] as [String: Any]
        }
        var msg: [String: Any] = [
            "messageId": id,
            "chatId": "chat-design",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "content": "",
            "status": status,
            "timestamp": timestamp,
            "toolCall": toolCall,
        ]
        if let thinking {
            msg["thinking"] = ["content": thinking, "isStreaming": false] as [String: Any]
        }
        return msg
    }

    private func makeThinkingMsg(_ id: String, content: String, timestamp: Double, isStreaming: Bool = false) -> [String: Any] {
        [
            "messageId": id,
            "chatId": "chat-design",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "content": "",
            "status": isStreaming ? "pending" : "success",
            "timestamp": timestamp,
            "thinking": ["content": content, "isStreaming": isStreaming] as [String: Any],
        ]
    }

    @MainActor
    func testCompletedRegularToolsHaveNilStripStatusWhileTasksBusyAndErrorsKeepStatus() {
        let store = NativeChatMessageStore()
        store.applyBackfill([
            makeToolMsg("t-read", label: "Read file", status: "completed", timestamp: 1_000),
            makeToolMsg("t-git", label: "Git + Head", status: "success", timestamp: 2_000),
            makeToolMsg("t-run", label: "Run tests", status: "running", timestamp: 3_000),
            makeToolMsg("t-err", label: "Lint", status: "error", timestamp: 4_000),
            makeToolMsg("t-bg", label: "Background shell", status: "completed", timestamp: 5_000, taskStatus: "completed"),
        ], chatId: "chat-design")

        guard case .toolGroup(let group) = store.rows.first else {
            return XCTFail("Expected single toolGroup row")
        }
        let statusByLabel = Dictionary(uniqueKeysWithValues: group.tools.map { ($0.label, $0.status) })
        XCTAssertNil(statusByLabel["Read file"] ?? nil, "Completed ordinary tools must not leak a status indicator")
        XCTAssertNil(statusByLabel["Git + Head"] ?? nil, "Succeeded ordinary tools must not leak a status indicator")
        XCTAssertEqual(statusByLabel["Run tests"] ?? nil, "running", "Busy tools must keep their active indicator")
        XCTAssertEqual(statusByLabel["Lint"] ?? nil, "error", "Failed tools must keep their error indicator")
        XCTAssertEqual(statusByLabel["Background shell"] ?? nil, "completed", "Background task chips keep task lifecycle status")
    }

    @MainActor
    func testNativeStripHoldsRepeatsButShowsNewGroupsCountsAndStatusImmediately() async throws {
        let messages = NativeChatMessageStore()
        let strip = NativeToolStripStore()
        strip.present { _ in }
        defer { strip.hide() }
        let now = Date().timeIntervalSince1970 * 1000
        var calls = [
            makeToolMsg("a", label: "Read", timestamp: now),
            makeToolMsg("b", label: "Edit", timestamp: now + 1),
        ]
        func sync() {
            messages.applyBackfill(calls, chatId: "chat-design")
            guard case .toolGroup(let group) = messages.rows.first else { return XCTFail("Missing tool group") }
            NativeChatRowStateRegistry.syncToolStripStore(strip, with: group)
        }
        sync()
        XCTAssertEqual(strip.display?.tools.map(\.id), ["b", "a"])
        calls.append(makeToolMsg("a2", label: "Read", status: "running", timestamp: now + 2))
        sync()
        XCTAssertEqual(strip.display?.tools.map(\.id), ["b", "a"])
        XCTAssertEqual(strip.display?.tools.last?.count, 2)
        XCTAssertEqual(strip.display?.tools.last?.status, "running")
        XCTAssertEqual(strip.latestGroup?.callIdsByToolId["a"]?.last, "a2")

        calls.append(makeToolMsg("c", label: "Search", timestamp: now + 3))
        sync()
        XCTAssertEqual(strip.display?.tools.map(\.id), ["c", "b", "a"])
        try await Task.sleep(for: .milliseconds(200))
        calls.append(makeToolMsg("b2", label: "Edit", timestamp: now + 4))
        sync()
        XCTAssertEqual(strip.display?.tools.map(\.count), [1, 2, 2])
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(strip.display?.tools.map(\.id), ["c", "b", "a"], "Each arrival restarts the quiet period")

        calls[2] = makeToolMsg("a2", label: "Read", timestamp: now + 2)
        sync()
        XCTAssertNil(strip.display?.tools.last?.status)
        XCTAssertEqual(strip.display?.tools.map(\.id), ["c", "b", "a"])
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(strip.display?.tools.map(\.id), ["b", "c", "a"], "Finishing a call must not restart the delay")
        XCTAssertEqual(strip.display?.tools, strip.latestGroup?.tools)
    }

    @MainActor
    func testFoldedAndHiddenModesCoalescePayslipAuditStyleWorkLadderChronologically() {
        let store = NativeChatMessageStore()
        let t0: Double = 10_000
        let messages: [[String: Any]] = [
            // Burst 1: 5 initial tools
            makeToolMsg("c1", label: "List files", timestamp: t0 + 100),
            makeToolMsg("c2", label: "Grep", timestamp: t0 + 200),
            makeToolMsg("c3", label: "Read file", timestamp: t0 + 300),
            makeToolMsg("c4", label: "Grep", timestamp: t0 + 400),
            makeToolMsg("c5", label: "Git status", timestamp: t0 + 500),
            // Thinking + Read file x2
            makeThinkingMsg("th1", content: "Check payslip model.", timestamp: t0 + 600),
            makeToolMsg("c6", label: "Read file", timestamp: t0 + 700),
            makeToolMsg("c7", label: "Read file", timestamp: t0 + 800),
            // Thinking + Read file x2
            makeThinkingMsg("th2", content: "Check helper calculations.", timestamp: t0 + 900),
            makeToolMsg("c8", label: "Read file", timestamp: t0 + 1_000),
            makeToolMsg("c9", label: "Read file", timestamp: t0 + 1_100),
            // Thinking + Git + Head x2
            makeThinkingMsg("th3", content: "Inspect recent commits.", timestamp: t0 + 1_200),
            makeToolMsg("c10", label: "Git + Head", timestamp: t0 + 1_300),
            makeToolMsg("c11", label: "Git + Head", timestamp: t0 + 1_400),
            // Thinking + 2 tool calls
            makeThinkingMsg("th4", content: "Verify schedule and diff.", timestamp: t0 + 1_500),
            makeToolMsg("c12", label: "Ripul schedule", timestamp: t0 + 1_600),
            makeToolMsg("c13", label: "Git diff", timestamp: t0 + 1_700),
            // Thinking + Ripul schedule + 3 peer agent messages
            makeThinkingMsg("th5", content: "Notify peer agents with findings.", timestamp: t0 + 1_800),
            makeToolMsg("c14", label: "Ripul schedule", timestamp: t0 + 1_900),
            makeToolMsg("m1", label: "Send to agent", timestamp: t0 + 2_000, agentCommsTarget: "Wac 3.1 test lab handover"),
            makeToolMsg("m2", label: "Send to agent", timestamp: t0 + 2_100, agentCommsTarget: "WAC 3.1.4 calendar holiday-overtime display review"),
            makeToolMsg("m3", label: "Send to agent", timestamp: t0 + 2_200, agentCommsTarget: "Code review request for WAC Rails hotfix"),
            // Burst 2 after the 3 comms cards: Thinking + 5 tools + trailing Thinking
            makeThinkingMsg("th6", content: "Verify remaining payslip cases.", timestamp: t0 + 2_300),
            makeToolMsg("c15", label: "Read file", timestamp: t0 + 2_400),
            makeToolMsg("c16", label: "Grep", timestamp: t0 + 2_500),
            makeToolMsg("c17", label: "Read file", timestamp: t0 + 2_600),
            makeToolMsg("c18", label: "Bash", timestamp: t0 + 2_700),
            makeToolMsg("c19", label: "Read file", timestamp: t0 + 2_800),
            makeThinkingMsg("th7", content: "Summarizing audit results.", timestamp: t0 + 2_900),
        ]

        store.applyBackfill(messages, chatId: "chat-design")
        // Open mode keeps all 14 chronological rows intact
        let openRows = NativeChatPresentationFilter.visibleRows(store.rows, presentation: .default, thinkingMode: .open)
        XCTAssertEqual(openRows.count, store.rows.count)
        XCTAssertGreaterThanOrEqual(openRows.count, 13)

        // Folded mode collapses the 14-row ladder into exactly 2 calm work bursts!
        let folded = NativeChatPresentationFilter.filter(store.rows, presentation: .default, thinkingMode: .folded)
        XCTAssertEqual(folded.rows.count, 2, "Expected 2 coalesced work bursts split cleanly at the comms cards")

        guard case .toolGroup(let burst1) = folded.rows[0],
              case .toolGroup(let burst2) = folded.rows[1] else {
            return XCTFail("Expected two .toolGroup rows")
        }

        // Burst 1 contains all 14 pre-comms tool calls (Read file deduplicated to 5!), 5 folded thoughts, and all 3 comms cards
        XCTAssertEqual(burst1.tools.reduce(0) { $0 + $1.count }, 14)
        XCTAssertEqual(burst1.tools.first(where: { $0.label == "Read file" })?.count, 5)
        XCTAssertEqual(burst1.tools.first(where: { $0.label == "Git + Head" })?.count, 2)
        XCTAssertEqual(burst1.tools.first(where: { $0.label == "Ripul schedule" })?.count, 2)
        XCTAssertEqual(burst1.foldedThinking.count, 5)
        XCTAssertEqual(burst1.foldedThinking[0].nextActivityLabel, "Read file")
        XCTAssertEqual(burst1.foldedThinking[2].nextActivityLabel, "Git + Head")
        XCTAssertEqual(burst1.agentComms.map(\.presentation.target.name), [
            "Wac 3.1 test lab handover",
            "WAC 3.1.4 calendar holiday-overtime display review",
            "Code review request for WAC Rails hotfix",
        ])

        // Burst 2 stays strictly below the 3 comms cards with 5 tools and 2 folded thoughts
        XCTAssertEqual(burst2.tools.reduce(0) { $0 + $1.count }, 5)
        XCTAssertEqual(burst2.foldedThinking.count, 2)
        XCTAssertTrue(burst2.agentComms.isEmpty)

        // Incremental dirty-row mapping routes absorbed IDs to their coalesced host row
        XCTAssertEqual(folded.sourceToEmittedId["th3"], folded.rows[0].id)
        XCTAssertEqual(folded.sourceToEmittedId["toolGroup:c10"], folded.rows[0].id)
        XCTAssertEqual(folded.sourceToEmittedId["th7"], folded.rows[1].id)

        // None mode drops all thinking and still coalesces into the same 2 clean tool groups
        let hidden = NativeChatPresentationFilter.visibleRows(store.rows, presentation: .default, thinkingMode: .none)
        XCTAssertEqual(hidden.count, 2)
        if case .toolGroup(let h1) = hidden[0], case .toolGroup(let h2) = hidden[1] {
            XCTAssertTrue(h1.foldedThinking.isEmpty)
            XCTAssertEqual(h1.tools.reduce(0) { $0 + $1.count }, 14)
            XCTAssertEqual(h1.agentComms.count, 3)
            XCTAssertTrue(h2.foldedThinking.isEmpty)
            XCTAssertEqual(h2.tools.reduce(0) { $0 + $1.count }, 5)
        } else {
            XCTFail("Expected two merged tool groups in .none mode")
        }
    }

    @MainActor
    func testStandaloneSingleThinkingRowStaysStandaloneInFoldedMode() {
        let store = NativeChatMessageStore()
        store.applyBackfill([
            [
                "messageId": "a-1",
                "chatId": "chat-design",
                "role": "assistant",
                "content": "Here is the result.",
                "timestamp": 1_000.0,
            ],
            makeThinkingMsg("th-solo", content: "Deciding what to check next.", timestamp: 2_000),
        ], chatId: "chat-design")

        let folded = NativeChatPresentationFilter.visibleRows(store.rows, presentation: .default, thinkingMode: .folded)
        XCTAssertEqual(folded.count, 2)
        guard case .thinking(let msg) = folded[1] else {
            return XCTFail("Expected isolated thinking row to remain standalone .thinking")
        }
        XCTAssertEqual(msg.id, "th-solo")
    }

    func testFixedRowHeightReturnsNilWhenToolGroupHasFoldedThinking() {
        let plain = NativeChatToolGroup(
            id: "g-1",
            chatId: "chat",
            updatedAt: 1_000,
            tools: [NativeToolStripItem(id: "t1", label: "Read file", count: 2, rendererName: "Read", symbol: "eye")],
            callIdsByToolId: ["t1": ["t1"]],
            taskRuns: [],
            agentComms: [],
            calls: [],
            allCallIds: ["t1"]
        )
        XCTAssertEqual(NativeChatListRowSizing.fixedRowHeight(for: .toolGroup(plain), rowState: 0), 44)

        let withFoldedThinking = NativeChatToolGroup(
            id: "g-2",
            chatId: "chat",
            updatedAt: 1_000,
            tools: plain.tools,
            callIdsByToolId: plain.callIdsByToolId,
            taskRuns: [],
            agentComms: [],
            calls: [],
            allCallIds: ["t1"],
            foldedThinking: [NativeChatThinkingStep(id: "th-1", content: "Inspecting.", isStreaming: false)]
        )
        XCTAssertNil(NativeChatListRowSizing.fixedRowHeight(for: .toolGroup(withFoldedThinking), rowState: 0))
    }

    #if os(iOS)
    @MainActor
    func testMaxWidthCapLayoutHugsShortLabelInsteadOfStretchingTo240() {
        let shortHost = UIHostingController(
            rootView: HStack(spacing: 0) {
                MaxWidthCapLayout(maxWidth: 240) {
                    Text("Read file").font(.caption.weight(.medium)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        )
        let shortTextHost = UIHostingController(
            rootView: MaxWidthCapLayout(maxWidth: 240) {
                Text("Read file").font(.caption.weight(.medium)).lineLimit(1)
            }
        )
        let shortSize = shortTextHost.sizeThatFits(in: CGSize(width: 400, height: 44))
        XCTAssertLessThan(shortSize.width, 110, "Short label must hug content tightly, never stretch to 240pt (got \(shortSize.width))")
        XCTAssertGreaterThan(shortSize.width, 30)
        _ = shortHost

        let longTextHost = UIHostingController(
            rootView: MaxWidthCapLayout(maxWidth: 240) {
                Text("Running an extremely long background command description that clearly exceeds two hundred and forty points")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
        )
        let longSize = longTextHost.sizeThatFits(in: CGSize(width: 400, height: 44))
        XCTAssertLessThanOrEqual(longSize.width, 240.5, "Long label must cap cleanly at 240pt")
        XCTAssertGreaterThan(longSize.width, 200)
    }

    @MainActor
    func testBadgedAndUnbadgedActivityPillsShareIdenticalHeight() {
        let singleTool = NativeToolStripStore()
        singleTool.receive([
            "ownerId": "o", "chatId": "c", "groupId": "g-unbadged",
            "updatedAt": Date().timeIntervalSince1970 * 1000,
            "tools": [["id": "t1", "label": "Milestone", "count": 1, "symbol": "wrench.and.screwdriver"]],
        ])
        let badgedTool = NativeToolStripStore()
        badgedTool.receive([
            "ownerId": "o", "chatId": "c", "groupId": "g-badged",
            "updatedAt": Date().timeIntervalSince1970 * 1000,
            "tools": [["id": "t2", "label": "Edit file", "count": 2, "symbol": "pencil"]],
        ])

        func measureButtonHeight(_ view: some View) -> CGFloat {
            let host = UIHostingController(rootView: view.fixedSize())
            return host.sizeThatFits(in: CGSize(width: 400, height: 100)).height
        }

        let unbadgedPill = measureButtonHeight(
            Button(action: {}) {
                HStack(spacing: 6) {
                    Image(systemName: "wrench.and.screwdriver")
                    MaxWidthCapLayout(maxWidth: 240) { Text("Milestone").ripulText().lineLimit(1) }
                }
                .frame(minHeight: 18)
            }
            .modifier(ToolStripButtonStyle())
        )
        let badgedPill = measureButtonHeight(
            Button(action: {}) {
                HStack(spacing: 6) {
                    Image(systemName: "pencil")
                    MaxWidthCapLayout(maxWidth: 240) { Text("Edit file").ripulText().lineLimit(1) }
                    NativeActivityCountBadge(count: 2)
                }
                .frame(minHeight: 18)
            }
            .modifier(ToolStripButtonStyle())
        )
        let thinkingPill = measureButtonHeight(
            NativeThinkingPillButton(stepCount: 10, isStreaming: false, isExpanded: false, surface: .canvas, action: {})
        )
        XCTAssertEqual(unbadgedPill, badgedPill, accuracy: 0.5, "Badged and unbadged tool pills must have identical height")
        XCTAssertEqual(unbadgedPill, thinkingPill, accuracy: 0.5, "Thinking pill with badge must match tool pill height")
        _ = (singleTool, badgedTool)
    }
    #endif

    // MARK: - Foldable Working Screenshots & Mid-Turn Status Updates

    private func makeUserMsg(_ id: String, content: String, timestamp: Double) -> [String: Any] {
        [
            "messageId": id,
            "chatId": "chat-design",
            "role": "user",
            "method": "user-message",
            "content": content,
            "timestamp": timestamp,
            "isOwnMessage": true,
        ]
    }

    private func makeAssistantTextMsg(
        _ id: String,
        content: String,
        timestamp: Double,
        isMidTurnUpdate: Bool = false,
        isFinalReply: Bool = false
    ) -> [String: Any] {
        [
            "messageId": id,
            "chatId": "chat-design",
            "role": "assistant",
            "method": "askUser",
            "content": content,
            "timestamp": timestamp,
            "isMidTurnUpdate": isMidTurnUpdate,
            "isFinalReply": isFinalReply,
        ]
    }

    private func makeImageCardMsg(
        _ id: String,
        imageId: String,
        timestamp: Double,
        isWorkingImages: Bool? = nil
    ) -> [String: Any] {
        var msg: [String: Any] = [
            "messageId": id,
            "chatId": "chat-design",
            "role": "assistant",
            "method": "respondToUser",
            "content": "",
            "timestamp": timestamp,
            "imageAttachments": [
                [
                    "id": imageId,
                    "mediaType": "image/png",
                    "url": "https://example.com/\(imageId).png",
                    "name": "\(imageId).png",
                ] as [String: Any],
            ],
        ]
        if let isWorkingImages {
            msg["isWorkingImages"] = isWorkingImages
        }
        return msg
    }

    @MainActor
    func testSteeredMidTurnReplyStaysOpenWhileWorkingScreenshotsAndUpdatesFoldIntoOneBurst() {
        let store = NativeChatMessageStore()
        let t0: Double = 50_000
        let messages: [[String: Any]] = [
            // Peter steers a question mid-turn while the agent is testing
            makeUserMsg("u-1131", content: "Where are we now, happy for you to keep going?", timestamp: t0 + 100),
            makeThinkingMsg("th-1", content: "Peter wants a status summary.", timestamp: t0 + 200),
            // Agent's first reply after Peter's steered message (must stay protected as a direct reply!)
            makeAssistantTextMsg(
                "cli_stream_message_reply",
                content: "Testing 3.1.2 (414) is passing everywhere so far.",
                timestamp: t0 + 300,
                isMidTurnUpdate: true
            ),
            // 27 minutes of unbroken work: tools, Read working screenshots, routine updates, thinking
            makeToolMsg("t-1", label: "Bash", timestamp: t0 + 400),
            makeToolMsg("t-2", label: "Read", timestamp: t0 + 450),
            makeImageCardMsg("cli_tool_images_t-2", imageId: "shot-1", timestamp: t0 + 500, isWorkingImages: true),
            makeAssistantTextMsg(
                "cli_stream_message_u1",
                content: "Android 17 saved that repeated shift without asking.",
                timestamp: t0 + 600,
                isMidTurnUpdate: true
            ),
            makeToolMsg("t-3", label: "Read", timestamp: t0 + 700),
            makeImageCardMsg("cli_tool_images_t-3", imageId: "shot-2", timestamp: t0 + 750, isWorkingImages: true),
            makeThinkingMsg("th-2", content: "Checking the server rule next.", timestamp: t0 + 800),
            makeAssistantTextMsg(
                "cli_stream_message_u2",
                content: "Moving the entry to a free day keeps its 8 hours.",
                timestamp: t0 + 900,
                isMidTurnUpdate: true
            ),
            makeToolMsg("t-4", label: "Read", timestamp: t0 + 1_000),
            // Legacy card without explicit isWorkingImages still classifies via cli_tool_images_ prefix
            makeImageCardMsg("cli_tool_images_t-4", imageId: "shot-3", timestamp: t0 + 1_050),
            // Peter asks again later; agent writes a quick status line, runs a tool, then ends turn
            makeUserMsg("u-1159", content: "Did you get my request for a summary?", timestamp: t0 + 2_000),
            makeAssistantTextMsg(
                "cli_stream_message_u3",
                content: "Yes, I'll answer it properly now.",
                timestamp: t0 + 2_100,
                isMidTurnUpdate: true
            ),
            makeToolMsg("t-5", label: "Ripul schedule", timestamp: t0 + 2_200),
            makeAssistantTextMsg(
                "chat_completion_final",
                content: "Here is the full summary brought up to date.",
                timestamp: t0 + 2_300,
                isFinalReply: true
            ),
        ]

        store.applyBackfill(messages, chatId: "chat-design")

        // When all three inline panel kinds are folded, the chat collapses to:
        // u-1131 -> th-1 (standalone) -> steered reply -> ONE calm work burst -> u-1159 -> burst -> final reply
        let folded = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: .default,
            thinkingMode: .folded,
            workingImagesMode: .folded,
            statusUpdatesMode: .folded
        )

        // Direct steered reply and final completion are NOT classified as working updates
        XCTAssertFalse(folded.workingUpdateRowIds.contains("cli_stream_message_reply"))
        XCTAssertFalse(folded.workingUpdateRowIds.contains("chat_completion_final"))
        // Routine mid-turn updates (and the pre-completion line in turn 2) ARE working updates
        XCTAssertEqual(folded.workingUpdateRowIds, ["cli_stream_message_u1", "cli_stream_message_u2", "cli_stream_message_u3"])
        // All 3 working screenshots (including the legacy prefix-only card) ARE working images
        XCTAssertEqual(folded.workingImageRowIds, ["cli_tool_images_t-2", "cli_tool_images_t-3", "cli_tool_images_t-4"])

        // Verify the emitted row sequence
        XCTAssertEqual(folded.rows.count, 7)
        XCTAssertEqual(folded.rows[0].id, "u-1131")
        XCTAssertEqual(folded.rows[1].id, "th-1")
        XCTAssertEqual(folded.rows[2].id, "cli_stream_message_reply")
        guard case .toolGroup(let mainBurst) = folded.rows[3] else {
            return XCTFail("Expected single coalesced work burst after steered reply")
        }
        XCTAssertEqual(mainBurst.tools.reduce(0) { $0 + $1.count }, 4)
        XCTAssertEqual(mainBurst.foldedThinking.count, 1)
        XCTAssertEqual(mainBurst.totalFoldedScreenshotCount, 3)
        XCTAssertEqual(mainBurst.foldedUpdates.count, 2)
        XCTAssertEqual(folded.sourceToEmittedId["cli_tool_images_t-3"], folded.rows[3].id)
        XCTAssertEqual(folded.sourceToEmittedId["cli_stream_message_u2"], folded.rows[3].id)

        XCTAssertEqual(folded.rows[4].id, "u-1159")
        guard case .toolGroup(let secondBurst) = folded.rows[5] else {
            return XCTFail("Expected coalesced work burst before final completion")
        }
        XCTAssertEqual(secondBurst.foldedUpdates.count, 1)
        XCTAssertEqual(secondBurst.foldedUpdates[0].id, "cli_stream_message_u3")
        XCTAssertEqual(secondBurst.tools.reduce(0) { $0 + $1.count }, 1)
        XCTAssertEqual(folded.rows[6].id, "chat_completion_final")
    }

    @MainActor
    func testIndependentMixesAndDeliberatePresentImagesProtection() {
        let store = NativeChatMessageStore()
        let t0: Double = 80_000
        let messages: [[String: Any]] = [
            makeUserMsg("u-1", content: "Compare these screens", timestamp: t0 + 100),
            makeThinkingMsg("th-1", content: "Opening the emulator capture.", timestamp: t0 + 200),
            makeToolMsg("t-1", label: "Read", timestamp: t0 + 300),
            makeImageCardMsg("cli_tool_images_t-1", imageId: "working-1", timestamp: t0 + 400, isWorkingImages: true),
            makeAssistantTextMsg("upd-1", content: "Captured the screen, preparing comparison.", timestamp: t0 + 500, isMidTurnUpdate: true),
            makeToolMsg("t-2", label: "Present images", timestamp: t0 + 600),
            // Deliberate presentImages card: isWorkingImages == false must NEVER fold or hide!
            makeImageCardMsg("cli_tool_images_t-2", imageId: "presented-1", timestamp: t0 + 700, isWorkingImages: false),
            makeAssistantTextMsg("final-1", content: "Here is the comparison.", timestamp: t0 + 800, isFinalReply: true),
        ]
        store.applyBackfill(messages, chatId: "chat-design")

        // Mix 1: ONLY working screenshots folded; thinking and status updates stay open
        let onlyScreenshotsFolded = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: .default,
            thinkingMode: .open,
            workingImagesMode: .folded,
            statusUpdatesMode: .open
        )
        XCTAssertEqual(onlyScreenshotsFolded.workingImageRowIds, ["cli_tool_images_t-1"])
        XCTAssertFalse(onlyScreenshotsFolded.workingImageRowIds.contains("cli_tool_images_t-2"))
        // Expected rows: u-1, th-1 (open), toolGroup(t-1 + 1 folded screenshot), upd-1 (open), toolGroup(t-2), presented image (open!), final-1
        XCTAssertEqual(onlyScreenshotsFolded.rows.count, 7)
        XCTAssertEqual(onlyScreenshotsFolded.rows[1].id, "th-1")
        if case .toolGroup(let g1) = onlyScreenshotsFolded.rows[2] {
            XCTAssertEqual(g1.totalFoldedScreenshotCount, 1)
            XCTAssertTrue(g1.foldedThinking.isEmpty)
            XCTAssertTrue(g1.foldedUpdates.isEmpty)
        } else {
            XCTFail("Expected tool group with folded working screenshot")
        }
        XCTAssertEqual(onlyScreenshotsFolded.rows[3].id, "upd-1")
        XCTAssertEqual(onlyScreenshotsFolded.rows[5].id, "cli_tool_images_t-2", "Deliberate presentImages card must stay open")

        // Mix 2: Working screenshots hidden (.none), updates folded, thinking open
        let hiddenImagesFoldedUpdates = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: .default,
            thinkingMode: .open,
            workingImagesMode: .none,
            statusUpdatesMode: .folded
        )
        // t-1 + hidden working-1 + folded upd-1 + t-2 coalesce into ONE toolGroup right between th-1 and presented-1!
        XCTAssertEqual(hiddenImagesFoldedUpdates.rows.count, 5)
        XCTAssertEqual(hiddenImagesFoldedUpdates.rows[0].id, "u-1")
        XCTAssertEqual(hiddenImagesFoldedUpdates.rows[1].id, "th-1")
        if case .toolGroup(let merged) = hiddenImagesFoldedUpdates.rows[2] {
            XCTAssertEqual(merged.tools.reduce(0) { $0 + $1.count }, 2)
            XCTAssertTrue(merged.foldedScreenshots.isEmpty)
            XCTAssertEqual(merged.foldedUpdates.count, 1)
            XCTAssertEqual(merged.foldedUpdates[0].nextActivityLabel, "Present images")
        } else {
            XCTFail("Expected merged tool group with hidden screenshot and folded update")
        }
        XCTAssertEqual(hiddenImagesFoldedUpdates.rows[3].id, "cli_tool_images_t-2", "Deliberate presentImages must never be hidden")
        XCTAssertEqual(hiddenImagesFoldedUpdates.rows[4].id, "final-1")
    }
}
