import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

@available(iOS 26.0, macOS 26.0, *)
@MainActor
final class RipulRecentSessionsCmsAdapterTests: XCTestCase {
    private func makeSession(
        id: String,
        title: String,
        lastUsed: Date
    ) -> UnifiedSession {
        let chat = ChatSession(
            id: "cli_\(id)",
            sourceChatId: "cli_\(id)",
            displayName: title,
            createdAt: lastUsed
        )
        return UnifiedSession(
            id: "claude-cli:\(id)",
            title: title,
            lastUsed: lastUsed,
            gitBranch: "main",
            messageCount: 4,
            projectName: "ripul",
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6",
            machineName: "Studio",
            machineId: "studio",
            matchKeys: ["claude-cli:\(id)", "cli_\(id)"],
            runningOnHost: false,
            ripulSession: chat
        )
    }

    private func makeFixture() -> (RipulRecentSessionsCmsAdapter, RipulSessionListModel, AgentBridge, RipulSessionCache) {
        let suiteName = "RipulRecentSessionsCmsAdapterTests.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suiteName)
        let bridge = AgentBridge()
        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        let adapter = RipulRecentSessionsCmsAdapter()
        return (adapter, model, bridge, cache)
    }

    func testBuildFilteredRowsMatchesCanonicalKeysKeepsPinnedAndInvalidatesCache() {
        let (adapter, model, bridge, cache) = makeFixture()
        let baseTime = Date(timeIntervalSince1970: 1_794_400_000)
        let s1 = makeSession(id: "alpha", title: "Alpha Chat", lastUsed: baseTime.addingTimeInterval(-120))
        let s2 = makeSession(id: "beta", title: "Beta Chat", lastUsed: baseTime.addingTimeInterval(-60))
        let s3 = makeSession(id: "gamma", title: "Gamma Chat", lastUsed: baseTime)
        model.setUnifiedSessionsForTesting([s1, s2, s3])

        // Pin alpha: `buildRecentRows` excludes pinned chats, while `buildFilteredRows` keeps them and sorts pinned first.
        bridge.sessionList.pinnedChatKeys = ["cli_alpha"]

        let recentRows = adapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 10, now: baseTime)
        XCTAssertEqual(recentRows.compactMap { $0["title"]?.stringValue }, ["Gamma Chat", "Beta Chat"])

        let filtered = adapter.buildFilteredRows(
            onlyChatIds: ["cli_alpha", "cli_beta"],
            model: model,
            bridge: bridge,
            cache: cache,
            now: baseTime
        )
        XCTAssertEqual(filtered.compactMap { $0["title"]?.stringValue }, ["Alpha Chat", "Beta Chat"])

        // Changing onlyChatIds invalidates the cached rows immediately.
        let narrowed = adapter.buildFilteredRows(
            onlyChatIds: ["cli_gamma"],
            model: model,
            bridge: bridge,
            cache: cache,
            now: baseTime
        )
        XCTAssertEqual(narrowed.compactMap { $0["title"]?.stringValue }, ["Gamma Chat"])

        // Empty filter returns empty rows cleanly.
        let empty = adapter.buildFilteredRows(
            onlyChatIds: [],
            model: model,
            bridge: bridge,
            cache: cache,
            now: baseTime
        )
        XCTAssertTrue(empty.isEmpty)
    }

    private func nextTurn() async {
        await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
    }

    func testLiveActivityOfAShownChatRefreshesItsRowOnlyWhileObserved() async {
        let (adapter, model, bridge, cache) = makeFixture()
        let base = Date(timeIntervalSince1970: 1_794_400_000)
        model.setUnifiedSessionsForTesting([makeSession(id: "alpha", title: "Alpha", lastUsed: base)])
        func run(_ id: String) {
            bridge.sessionList.latestActivityByChatId["cli_alpha"] = .toolStart(
                toolName: "Bash", toolId: id, toolLabel: "Run", toolDetail: id)
        }

        adapter.observeLive(true, model: model, bridge: bridge)
        // Building the rows says which chats are shown: they are followed from the next turn.
        _ = adapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 5, now: base)
        await nextTurn()
        _ = adapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 5, now: base)

        let shown = adapter.revision, arranged = adapter.arrangeCountForTesting
        run("one")
        await nextTurn()
        XCTAssertGreaterThan(adapter.revision, shown, "a tool shows in its row")
        _ = adapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 5, now: base)
        XCTAssertEqual(adapter.arrangeCountForTesting, arranged, "without arranging every chat again")

        let beforeUnread = adapter.revision
        bridge.sessionList.unreadChatIds = ["cli_alpha"]
        await nextTurn()
        XCTAssertGreaterThan(adapter.revision, beforeUnread)

        adapter.observeLive(false, model: model, bridge: bridge)
        let hidden = adapter.revision
        bridge.sessionList.unreadChatIds = []
        await nextTurn()
        XCTAssertEqual(adapter.revision, hidden, "a hidden Home does no work")
    }

    func testHandleActionAcceptsBothGenericAndHomeSessionActions() {
        let (adapter, model, bridge, cache) = makeFixture()
        let baseTime = Date(timeIntervalSince1970: 1_794_400_000)
        let s1 = makeSession(id: "alpha", title: "Alpha Chat", lastUsed: baseTime)
        model.setUnifiedSessionsForTesting([s1])

        let rows = adapter.buildFilteredRows(
            onlyChatIds: ["cli_alpha"],
            model: model,
            bridge: bridge,
            cache: cache,
            now: baseTime
        )
        guard let rowId = rows.first?["id"]?.stringValue else {
            return XCTFail("Expected id on filtered row")
        }

        var opened: [(String, String?)] = []
        let handledGeneric = adapter.handleAction(
            "sessions.rowAction",
            params: ["verb": .string("open"), "id": .string(rowId)],
            model: model,
            bridge: bridge,
            onOpenChat: { id, machine in opened.append((id, machine)) }
        )
        XCTAssertTrue(handledGeneric)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened[0].0, rowId)
        XCTAssertEqual(opened[0].1, "studio")

        let handledHome = adapter.handleAction(
            "home.recentSessionAction",
            params: ["verb": .string("open"), "id": .string(rowId)],
            model: model,
            bridge: bridge,
            onOpenChat: { id, machine in opened.append((id, machine)) }
        )
        XCTAssertTrue(handledHome)
        XCTAssertEqual(opened.count, 2)

        let unhandled = adapter.handleAction(
            "specialists.open",
            params: ["id": .string("spec_1")],
            model: model,
            bridge: bridge,
            onOpenChat: { id, machine in opened.append((id, machine)) }
        )
        XCTAssertFalse(unhandled)
        XCTAssertEqual(opened.count, 2)
    }
}
