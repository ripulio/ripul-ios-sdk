import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

final class NativeChatStandaloneThinkingTests: XCTestCase {
    private func toolRow(_ id: String, name: String, timestamp: Double, thinking: String? = nil) -> [String: Any] {
        var row: [String: Any] = [
            "messageId": id,
            "chatId": "chat",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "content": "",
            "status": "success",
            "timestamp": timestamp,
            "toolCall": [
                "id": id,
                "toolName": name,
                "label": name,
                "rendererName": name,
                "status": "completed",
            ] as [String: Any],
        ]
        if let thinking {
            row["thinking"] = ["content": thinking, "isStreaming": false] as [String: Any]
        }
        return row
    }

    @MainActor
    func testStandaloneCliThinkingWithToolStatusMethodNeverProducesPhantomToolGroup() {
        let store = NativeChatMessageStore()
        let before = toolRow("call-1", name: "Read", timestamp: 1_000)
        let standalone: [String: Any] = [
            "messageId": "cli_thinking_agy_step_20_45_13eq73m",
            "chatId": "chat",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "status": "success",
            "summary": "llmRequest.toolStatus",
            "content": "",
            "timestamp": 2_000.0,
            "thinking": [
                "content": "I'm thinking through how to approach this.\n\n\n",
                "isStreaming": false,
            ] as [String: Any],
        ]
        let after = toolRow("call-2", name: "Bash", timestamp: 3_000)

        store.applyBackfill([before, standalone, after], chatId: "chat")

        XCTAssertEqual(
            store.rows.map(\.id),
            ["toolGroup:call-1", "cli_thinking_agy_step_20_45_13eq73m", "toolGroup:call-2"]
        )
        guard case .thinking(let msg) = store.rows[1] else {
            return XCTFail("Expected standalone .thinking row, got \(store.rows[1])")
        }
        XCTAssertFalse(msg.isToolRow)
        XCTAssertEqual(msg.thinking, "I'm thinking through how to approach this.\n\n\n")
        XCTAssertEqual(
            store.resolveWebRowId(forNativeRowId: "cli_thinking_agy_step_20_45_13eq73m"),
            "thinking_cli_thinking_agy_step_20_45_13eq73m"
        )
    }

    @MainActor
    func testNonCliThinkingToolStatusRowWithoutToolCallRendersOnlyThinking() {
        let store = NativeChatMessageStore()
        let completionThinking: [String: Any] = [
            "messageId": "chat_llm_4",
            "chatId": "chat",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "status": "success",
            "content": "",
            "timestamp": 1_000.0,
            "thinking": [
                "content": "Checking final response before replying.",
                "isStreaming": false,
            ] as [String: Any],
        ]

        store.applyBackfill([completionThinking], chatId: "chat")

        XCTAssertEqual(store.rows.map(\.id), ["chat_llm_4"])
        guard case .thinking(let msg) = store.rows[0] else {
            return XCTFail("Expected .thinking row, got \(store.rows[0])")
        }
        XCTAssertFalse(msg.isToolRow)
    }

    @MainActor
    func testEmptyCliThinkingRowIsDroppedInsteadOfRenderingToolOrAssistantBubble() {
        let store = NativeChatMessageStore()
        let emptyThinking: [String: Any] = [
            "messageId": "cli_thinking_agy_step_21_0_empty",
            "chatId": "chat",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "status": "success",
            "content": "",
            "timestamp": 1_000.0,
        ]

        store.applyBackfill([emptyThinking], chatId: "chat")

        XCTAssertTrue(store.rows.isEmpty, "Empty cli_thinking_ row must not render a tool chip or empty bubble")
    }

    @MainActor
    func testToolAttachedThinkingStillRendersThinkingPeerAndToolGroup() {
        let store = NativeChatMessageStore()
        let toolWithThinking = toolRow("call-1", name: "Read", timestamp: 1_000, thinking: "Inspecting file first.")

        store.applyBackfill([toolWithThinking], chatId: "chat")

        XCTAssertEqual(store.rows.map(\.id), ["thinking:call-1", "toolGroup:call-1"])
        guard case .thinking(let msg) = store.rows[0] else { return XCTFail("Expected thinking peer") }
        XCTAssertTrue(msg.isToolRow)
        guard case .toolGroup(let group) = store.rows[1] else { return XCTFail("Expected tool group") }
        XCTAssertEqual(group.tools.map(\.label), ["Read"])
    }

    @MainActor
    func testStreamingUpdateToStandaloneCliThinkingUpdatesInPlaceWithoutToolGroup() {
        let store = NativeChatMessageStore()
        let initial: [String: Any] = [
            "messageId": "cli_thinking_agy_step_20_10_abc",
            "chatId": "chat",
            "role": "assistant",
            "method": "llmRequest.toolStatus",
            "status": "pending",
            "content": "",
            "timestamp": 1_000.0,
            "thinking": ["content": "First step", "isStreaming": true] as [String: Any],
        ]

        store.applyBackfill([initial], chatId: "chat")
        store.applyUpdate([
            "messageId": "cli_thinking_agy_step_20_10_abc",
            "chatId": "chat",
            "timestamp": 1_000.0,
            "thinking": ["content": "First step, then second step.", "isStreaming": false] as [String: Any],
        ])

        XCTAssertEqual(store.rows.map(\.id), ["cli_thinking_agy_step_20_10_abc"])
        guard case .thinking(let msg) = store.rows[0] else { return XCTFail("Expected standalone thinking row") }
        XCTAssertEqual(msg.thinking, "First step, then second step.")
        XCTAssertFalse(msg.isThinkingStreaming)
    }
}
