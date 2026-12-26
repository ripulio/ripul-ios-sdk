import XCTest
@testable import RipulAgentCore

final class NativeChatCostTests: XCTestCase {
    func testParsesWireSummaryAndFormatsCompactAndDetailed() {
        let wire: [String: Any] = [
            "totalUsd": 0.1894,
            "turnCount": 3,
            "apiCallCount": 10,
            "inputTokens": 40,
            "outputTokens": 4693,
            "cacheReadTokens": 533_994,
            "cacheWriteTokens": 159_241,
            "source": "host",
            "hasUnpricedCalls": false,
        ]
        let summary = NativeChatCostSummary(wire: wire, chatId: "cli_1234")
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.compactText, "$0.19")
        XCTAssertEqual(summary?.detailedText, "$0.1894")
        XCTAssertEqual(summary?.totalTokens, 697_968)
        XCTAssertEqual(summary?.expandedMetadataText, "$0.19 chat total · 10 calls · 698k tokens")
        XCTAssertEqual(summary?.bubbleMetadataValue, "$0.1894 (10 calls)")
    }

    func testSubCentAndLargeFormatting() {
        XCTAssertEqual(NativeChatCostSummary.formatCompact(0.0042), "<$0.01")
        XCTAssertEqual(NativeChatCostSummary.formatDetailed(0.0042), "$0.0042")
        XCTAssertEqual(NativeChatCostSummary.formatCompact(12.345), "$12.35")
        XCTAssertEqual(NativeChatCostSummary.formatDetailed(12.345), "$12.35")
    }

    @MainActor
    func testStoreTracksPerChatCanonicalKeysAndClears() {
        let store = NativeChatCostStore()
        store.apply(wire: ["totalUsd": 0.25, "apiCallCount": 4], chatId: "cli_abc")
        XCTAssertEqual(store.current?.totalUsd, 0.25)
        XCTAssertEqual(store.summary(for: "cli_abc")?.apiCallCount, 4)

        // Switching to an unpriced chat clears `current` without erasing cached chat `cli_abc`
        store.apply(wire: nil, chatId: "cli_other")
        XCTAssertEqual(store.summary(for: "cli_abc")?.totalUsd, 0.25)
        XCTAssertNil(store.summary(for: "cli_other"))
    }

    func testSubscriptionSummaryDisplaysWeeklyPercentAndTokens() {
        let futureReset = Date().timeIntervalSince1970 + 3 * 24 * 3600
        let wire: [String: Any] = [
            "totalUsd": 0.0,
            "billingMode": "subscription",
            "turnCount": 4,
            "apiCallCount": 48,
            "inputTokens": 40_000,
            "outputTokens": 12_000,
            "cacheReadTokens": 1_148_000,
            "cacheWriteTokens": 0,
            "source": "host",
            "rateLimit": [
                "weeklyUsedPercent": 42.3,
                "fiveHourUsedPercent": 18.0,
                "windowLabel": "Gemini · Weekly limit",
                "resetsAt": futureReset,
                "plan": "pro",
            ],
        ]
        let summary = NativeChatCostSummary(wire: wire, chatId: "cli_agy_1")
        XCTAssertNotNil(summary)
        XCTAssertEqual(summary?.billingMode, .subscription)
        XCTAssertEqual(summary?.hasDisplayableContent, true)
        XCTAssertEqual(summary?.compactText, "42% wk")
        XCTAssertEqual(summary?.expandedIconName, "speedometer")
        XCTAssertEqual(summary?.bubbleMetadataLabel, "Chat usage")
        XCTAssertEqual(summary?.bubbleMetadataValue, "42% weekly · 1.2M tokens (48 calls)")
        XCTAssertTrue(summary?.expandedMetadataText.contains("42% Gemini weekly") == true)
        XCTAssertTrue(summary?.expandedMetadataText.contains("18% 5h") == true)
        XCTAssertTrue(summary?.expandedMetadataText.contains("1.2M tokens") == true)
        XCTAssertTrue(summary?.expandedMetadataText.contains("48 calls") == true)
    }

    func testSubscriptionFallbackAndFreeLocalModelDisplayTokens() {
        let subCold = NativeChatCostSummary(
            wire: [
                "totalUsd": 0,
                "billingMode": "subscription",
                "apiCallCount": 14,
                "inputTokens": 34_091,
                "cacheReadTokens": 509_696,
                "outputTokens": 1_556,
            ],
            chatId: "cli_codex_1"
        )
        XCTAssertNotNil(subCold)
        XCTAssertEqual(subCold?.compactText, "545k tok")
        XCTAssertEqual(subCold?.expandedMetadataText, "545k tokens · 14 calls")

        let local = NativeChatCostSummary(
            wire: [
                "totalUsd": 0,
                "billingMode": "free",
                "apiCallCount": 3,
                "inputTokens": 8_000,
                "outputTokens": 400,
            ],
            chatId: "cli_local_1"
        )
        XCTAssertNotNil(local)
        XCTAssertEqual(local?.compactText, "8k tok")
        XCTAssertEqual(local?.expandedIconName, "cpu")
        XCTAssertEqual(local?.expandedMetadataText, "8k tokens · 3 calls (local)")
    }
}
