import WebKit
import XCTest
@testable import RipulAgentCore

@MainActor
final class SessionListDropoutCacheTests: XCTestCase {
    private final class WebLoader: NSObject, WKNavigationDelegate {
        var completion: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { completion?() }
    }

    private func webFixture(_ bridge: AgentBridge, script: String) async -> WKWebView {
        let web = WKWebView()
        let loader = WebLoader()
        let loaded = expectation(description: "Fixture ready")
        loader.completion = { loaded.fulfill() }
        web.navigationDelegate = loader
        web.loadHTMLString("<script>\(script)</script>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: 10)
        bridge.attach(to: web)
        return web
    }

    private func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
    }
    private func session(
        _ id: String,
        provider: String = "claude-cli",
        machineId: String = "mac-a",
        lastModified: TimeInterval = 1_700_000_000
    ) -> RemoteSessionInfo {
        RemoteSessionInfo(
            id: "\(provider):\(id)",
            sourceChatId: id,
            displayName: "Chat \(id)",
            createdAt: Date(timeIntervalSince1970: lastModified - 60),
            lastModified: Date(timeIntervalSince1970: lastModified),
            isRunning: false,
            projectName: "ripul",
            cwd: "/work/ripul",
            gitBranch: "main",
            messageCount: 4,
            provider: provider,
            providerLabel: provider == "claude-cli" ? "Claude" : "Codex",
            model: nil,
            hostChatId: "cli_\(id)",
            machineId: machineId
        )
    }

    private func machine(_ id: String, name: String, online: Bool = true) throws -> RemoteMachine {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = formatter.string(from: online ? Date() : Date(timeIntervalSinceNow: -3600))
        let raw: [String: Any] = [
            "machineId": id,
            "displayName": name,
            "userId": "u1",
            "roomId": "room-\(id)",
            "registeredAt": stamp,
            "lastSeenAt": stamp,
            "meta": ["hostKind": "native", "caps": "cli"],
        ]
        return try JSONDecoder().decode(RemoteMachine.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    func testUnansweredScanPreservesCachedBucketAndSchedulesRetry() {
        let cached = [session("1"), session("2"), session("3")]
        let answer = AgentBridge.RemoteSessionsScanAnswer(sessions: [], answered: false)

        let rec = RipulSessionListModel.reconcileMachineBucket(
            previous: cached,
            answer: answer,
            recentlyArchivedIds: [],
            hasPendingShrink: false
        )

        XCTAssertEqual(rec.outcome, .keepPrevious)
        XCTAssertTrue(rec.needsRetry)
        XCTAssertFalse(rec.isConfirmationRetry)
    }

    func testPartialHostScanRetainsFailedProviderRowsAndUpdatesHealthyProviders() {
        let claude1 = session("c1", provider: "claude-cli")
        let claude2 = session("c2", provider: "claude-cli")
        let oldCodex = session("x1", provider: "codex-shared-cli")
        let freshCodex = session("x2", provider: "codex-shared-cli")

        let answer = AgentBridge.RemoteSessionsScanAnswer(
            sessions: [freshCodex],
            answered: true,
            failedProviders: ["claude-cli"]
        )

        let rec = RipulSessionListModel.reconcileMachineBucket(
            previous: [claude1, claude2, oldCodex],
            answer: answer,
            recentlyArchivedIds: [claude2.id],
            hasPendingShrink: false
        )

        guard case .replacePartial(let merged) = rec.outcome else {
            return XCTFail("Expected replacePartial, got \(rec.outcome)")
        }
        XCTAssertEqual(Set(merged.map(\.id)), [freshCodex.id, claude1.id])
        XCTAssertTrue(rec.needsRetry)
        XCTAssertFalse(rec.isConfirmationRetry)
    }

    func testSuddenLargeShrinkIsHeldForOneConfirmationScanThenCommitted() {
        let cached = (0..<12).map { session("s\($0)") }
        let brandNew = session("new-1")
        let shrunken = [cached[0], cached[1], brandNew]
        let answer = AgentBridge.RemoteSessionsScanAnswer(sessions: shrunken, answered: true)

        // First sighting holds missing cached rows while surfacing the new row.
        let first = RipulSessionListModel.reconcileMachineBucket(
            previous: cached,
            answer: answer,
            recentlyArchivedIds: [],
            hasPendingShrink: false
        )
        guard case .holdPendingShrink(let held) = first.outcome else {
            return XCTFail("Expected holdPendingShrink, got \(first.outcome)")
        }
        XCTAssertEqual(held.count, 13, "Should keep all 12 cached rows plus the brand-new row")
        XCTAssertTrue(first.needsRetry)
        XCTAssertTrue(first.isConfirmationRetry)

        // Second sighting (confirmation scan) commits the smaller authoritative list.
        let confirmed = RipulSessionListModel.reconcileMachineBucket(
            previous: held,
            answer: answer,
            recentlyArchivedIds: [],
            hasPendingShrink: true
        )
        XCTAssertEqual(confirmed.outcome, .replaceClean(shrunken))
        XCTAssertFalse(confirmed.needsRetry)
    }

    func testLocalArchivesAndSmallListsAndCatalogReplacementBypassShrinkDebounce() {
        let cached = (0..<10).map { session("s\($0)") }
        let archivedIds = Set(cached.dropFirst(2).map(\.id))
        let remaining = Array(cached.prefix(2))
        let answer = AgentBridge.RemoteSessionsScanAnswer(sessions: remaining, answered: true)

        // Locally archived rows explain the drop -> commit immediately.
        let afterArchive = RipulSessionListModel.reconcileMachineBucket(
            previous: cached,
            answer: answer,
            recentlyArchivedIds: archivedIds,
            hasPendingShrink: false
        )
        XCTAssertEqual(afterArchive.outcome, .replaceClean(remaining))

        // Replacing a D1 catalog seed -> commit live list immediately.
        let replacingSeed = RipulSessionListModel.reconcileMachineBucket(
            previous: cached,
            answer: answer,
            recentlyArchivedIds: [],
            hasPendingShrink: false,
            skipShrinkDebounce: true
        )
        XCTAssertEqual(replacingSeed.outcome, .replaceClean(remaining))

        // Small cached list (< 8 rows) dropping to empty commits immediately.
        let small = (0..<4).map { session("sm\($0)") }
        let empty = RipulSessionListModel.reconcileMachineBucket(
            previous: small,
            answer: AgentBridge.RemoteSessionsScanAnswer(sessions: [], answered: true),
            recentlyArchivedIds: [],
            hasPendingShrink: false
        )
        XCTAssertEqual(empty.outcome, .replaceClean([]))
    }

    func testMergeCatalogSeedFillsOnlyMissingEnabledMachines() {
        let existingA = [session("live-a", machineId: "mac-a")]
        var buckets: [String: [RemoteSessionInfo]] = ["mac-a": existingA]

        let catalogRows = [
            session("cat-a", machineId: "mac-a"),
            session("cat-b1", machineId: "mac-b"),
            session("cat-b2", machineId: "mac-b"),
            session("cat-archived", machineId: "mac-b"),
            session("cat-disabled", machineId: "mac-disabled"),
            session("cat-answered", machineId: "mac-c"),
        ]

        let seeded = RipulSessionListModel.mergeCatalogSeed(
            catalogRows,
            into: &buckets,
            enabledMachineIds: ["mac-a", "mac-b", "mac-c"],
            answeredMachineIds: ["mac-c"],
            recentlyArchivedIds: ["claude-cli:cat-archived"]
        )

        XCTAssertEqual(seeded, ["mac-b"])
        XCTAssertEqual(buckets["mac-a"]?.map(\.id), ["claude-cli:live-a"], "Existing cached bucket must not be overwritten")
        XCTAssertEqual(buckets["mac-b"]?.map(\.id), ["claude-cli:cat-b1", "claude-cli:cat-b2"])
        XCTAssertNil(buckets["mac-disabled"])
        XCTAssertNil(buckets["mac-c"], "Live-answered machine must not be seeded from catalog")
    }

    func testRemoteSessionScanBucketPersistenceAndDeterministicFlatten() async throws {
        let cache = UserDefaultsSessionCache(suiteName: "io.ripul.tests.macbuckets.\(UUID().uuidString)")
        let macA = try machine("mac-a", name: "Studio")
        let macB = try machine("mac-b", name: "MacBook")

        let ownerRow = session("shared-1", machineId: "mac-a", lastModified: 1_700_000_500)
        let echoRow = RemoteSessionInfo(
            id: ownerRow.id,
            sourceChatId: ownerRow.sourceChatId,
            displayName: "Echo",
            createdAt: ownerRow.createdAt,
            lastModified: nil,
            isRunning: false,
            projectName: nil,
            cwd: nil,
            gitBranch: nil,
            messageCount: nil,
            provider: nil,
            providerLabel: nil,
            model: nil,
            hostChatId: nil,
            machineId: "mac-a"
        )
        let macBRow = session("only-b", machineId: "mac-b")

        let buckets: [String: [RemoteSessionInfo]] = [
            "mac-a": [ownerRow],
            "mac-b": [echoRow, macBRow],
        ]
        RemoteSessionScan.saveCachedBuckets(buckets, cache: cache)
        await eventually {
            !RemoteSessionScan.loadCachedBuckets(cache: cache).isEmpty
        }
        let restored = RemoteSessionScan.loadCachedBuckets(cache: cache)
        XCTAssertEqual(restored["mac-a"]?.map(\.id), [ownerRow.id])
        XCTAssertEqual(restored["mac-b"]?.map(\.id), [echoRow.id, macBRow.id])

        let flat = RemoteSessionScan.flattenBuckets(restored, machines: [macA, macB])
        XCTAssertEqual(flat.sessions.count, 2)
        XCTAssertEqual(flat.machineNames[ownerRow.id], "Studio")
        XCTAssertEqual(flat.machineNames[macBRow.id], "MacBook")
    }

    func testLoadRemoteSessionsPreservesCachedRowsOnTimeoutAndQuietlyRetries() async throws {
        let cache = UserDefaultsSessionCache(suiteName: "io.ripul.tests.e2e.dropout.\(UUID().uuidString)")
        let macA = try machine("mac-a", name: "Studio")
        let macB = try machine("mac-b", name: "MacBook")
        RemoteMachine.saveToCache([macA, macB], cache: cache)

        let cachedBuckets: [String: [RemoteSessionInfo]] = [
            "mac-a": [session("a1", machineId: "mac-a", lastModified: 1_700_000_100)],
            "mac-b": [
                session("b1", machineId: "mac-b", lastModified: 1_700_000_200),
                session("b2", machineId: "mac-b", lastModified: 1_700_000_300),
            ],
        ]
        if let encoded = try? JSONEncoder().encode(cachedBuckets) {
            cache.set(encoded, forKey: "ripulRemoteSessionsByMachineIdV2")
        }
        let initialUnified = UnifiedSession.build(
            from: cachedBuckets.values.flatMap { $0 },
            localSessions: [],
            machineNames: [
                "claude-cli:a1": "Studio",
                "claude-cli:b1": "MacBook",
                "claude-cli:b2": "MacBook",
            ]
        )
        UnifiedSession.saveToCache(initialUnified, cache: cache)

        let bridge = AgentBridge()
        bridge.sessions = []
        let web = await webFixture(bridge, script: """
            window.__macBCalls = 0;
            window.__ripulListRemoteSessions = async (machineId) => {
                if (machineId === 'mac-a') {
                    return {
                        sessions: [
                            { id: 'claude-cli:a1', sourceChatId: 'a1', displayName: 'Chat a1', createdAt: 1700000040000, lastModified: 1700000100000, isRunning: false, provider: 'claude-cli', machineId: 'mac-a' },
                            { id: 'claude-cli:a2', sourceChatId: 'a2', displayName: 'Chat a2', createdAt: 1700000050000, lastModified: 1700000400000, isRunning: false, provider: 'claude-cli', machineId: 'mac-a' }
                        ]
                    };
                }
                window.__macBCalls += 1;
                if (window.__macBCalls === 1) {
                    return { sessions: [], error: 'Error: Request timed out after 10000ms' };
                }
                return {
                    sessions: [
                        { id: 'claude-cli:b1', sourceChatId: 'b1', displayName: 'Chat b1', createdAt: 1700000140000, lastModified: 1700000200000, isRunning: false, provider: 'claude-cli', machineId: 'mac-b' },
                        { id: 'claude-cli:b2', sourceChatId: 'b2', displayName: 'Chat b2', createdAt: 1700000240000, lastModified: 1700000300000, isRunning: false, provider: 'claude-cli', machineId: 'mac-b' },
                        { id: 'claude-cli:b3', sourceChatId: 'b3', displayName: 'Chat b3', createdAt: 1700000340000, lastModified: 1700000500000, isRunning: false, provider: 'claude-cli', machineId: 'mac-b' }
                    ]
                };
            };
            """)

        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        XCTAssertEqual(Set(model.unifiedSessions.map(\.id)), ["claude-cli:a1", "claude-cli:b1", "claude-cli:b2"])

        // Pass 1: mac-a answers with a1+a2; mac-b times out. mac-b's cached rows must NOT drop!
        await model.loadRemoteSessions(force: true)
        await eventually {
            Set(model.unifiedSessions.map(\.id)) == ["claude-cli:a1", "claude-cli:a2", "claude-cli:b1", "claude-cli:b2"]
        }
        XCTAssertEqual(
            Set(model.unifiedSessions.map(\.id)),
            ["claude-cli:a1", "claude-cli:a2", "claude-cli:b1", "claude-cli:b2"],
            "Timed-out Mac must preserve its cached rows instead of dropping them"
        )

        // Wait for the automatic quiet retry (~3.5s) to heal mac-b and surface b3.
        await eventually(timeout: 7) {
            Set(model.unifiedSessions.map(\.id)) == ["claude-cli:a1", "claude-cli:a2", "claude-cli:b1", "claude-cli:b2", "claude-cli:b3"]
        }
        XCTAssertEqual(
            Set(model.unifiedSessions.map(\.id)),
            ["claude-cli:a1", "claude-cli:a2", "claude-cli:b1", "claude-cli:b2", "claude-cli:b3"]
        )
        withExtendedLifetime(web) {}
    }

    func testLoadRemoteSessionsSeedsColdCacheFromCatalogWhenBusyMacTimesOut() async throws {
        let cache = UserDefaultsSessionCache(suiteName: "io.ripul.tests.e2e.catalog.\(UUID().uuidString)")
        let macA = try machine("mac-a", name: "Studio")
        let macB = try machine("mac-b", name: "MacBook")
        RemoteMachine.saveToCache([macA, macB], cache: cache)

        let bridge = AgentBridge()
        bridge.sessions = []
        let web = await webFixture(bridge, script: """
            window.__ripulQueryChatCatalog = async () => ({
                sessions: [
                    { id: 'claude-cli:a1', sourceChatId: 'a1', displayName: 'Catalog a1', createdAt: 1700000040000, lastModified: 1700000100000, isRunning: false, provider: 'claude-cli', machineId: 'mac-a' },
                    { id: 'claude-cli:b1', sourceChatId: 'b1', displayName: 'Catalog b1', createdAt: 1700000140000, lastModified: 1700000200000, isRunning: false, provider: 'claude-cli', machineId: 'mac-b' }
                ],
                next: null
            });
            window.__ripulListRemoteSessions = async (machineId) => {
                if (machineId === 'mac-a') {
                    return {
                        sessions: [
                            { id: 'claude-cli:a1', sourceChatId: 'a1', displayName: 'Live a1', createdAt: 1700000040000, lastModified: 1700000150000, isRunning: true, provider: 'claude-cli', machineId: 'mac-a' }
                        ]
                    };
                }
                return { sessions: [], error: 'Error: Request timed out after 10000ms' };
            };
            """)

        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        XCTAssertTrue(model.unifiedSessions.isEmpty)

        await model.loadRemoteSessions(force: true)
        await eventually {
            Set(model.unifiedSessions.map(\.id)) == ["claude-cli:a1", "claude-cli:b1"]
                && model.unifiedSessions.first(where: { $0.id == "claude-cli:a1" })?.runningOnHost == true
        }
        XCTAssertEqual(Set(model.unifiedSessions.map(\.id)), ["claude-cli:a1", "claude-cli:b1"])
        XCTAssertEqual(model.unifiedSessions.first(where: { $0.id == "claude-cli:a1" })?.title, "Live a1")
        XCTAssertEqual(model.unifiedSessions.first(where: { $0.id == "claude-cli:b1" })?.title, "Catalog b1")
        withExtendedLifetime(web) {}
    }

    func testCrossProviderMoveCollapsesDuplicatesAcrossFlattenReconcileAndUnifiedBuild() {
        let movedUuid = "282e1c80-a301-4188-b124-672c5560b2a5"
        let oldClaude = session(movedUuid, provider: "claude-cli", machineId: "mac-a", lastModified: 1_798_372_446)
        let newAgy = session(movedUuid, provider: "antigravity-cli", machineId: "mac-a", lastModified: 1_798_374_827)

        // 1. flatten(newest:older:) drops older-provider row when newest holds the moved provider.
        let flattened = RipulSessionListModel.flatten(
            newest: ["mac-a": [newAgy]],
            older: ["mac-a": [oldClaude]],
            archived: []
        )
        XCTAssertEqual(flattened.sessions.map(\.id), [newAgy.id])
        XCTAssertTrue(flattened.olderOnly.isEmpty)

        // 2. Partial host scan with failed old provider never retains the moved chat under the old provider.
        let partial = RipulSessionListModel.reconcileMachineBucket(
            previous: [oldClaude],
            answer: AgentBridge.RemoteSessionsScanAnswer(
                sessions: [newAgy],
                answered: true,
                failedProviders: ["claude-cli"]
            ),
            recentlyArchivedIds: [],
            hasPendingShrink: false
        )
        guard case .replacePartial(let mergedPartial) = partial.outcome else {
            return XCTFail("Expected replacePartial, got \(partial.outcome)")
        }
        XCTAssertEqual(mergedPartial.map(\.id), [newAgy.id])

        // 3. UnifiedSession.build and deduplicatingById collapse cross-provider twins on the same machine,
        //    preferring the live tab's provider / newest activity.
        let built = UnifiedSession.build(
            from: [oldClaude, newAgy],
            localSessions: [],
            machineNames: [oldClaude.id: "Studio", newAgy.id: "Studio"]
        )
        XCTAssertEqual(built.map(\.id), [newAgy.id])

        // 4. RemoteSessionScan.flattenBuckets (Mac host Agents list) collapses cross-provider twins too.
        let macFlat = RemoteSessionScan.flattenBuckets(
            ["mac-a": [oldClaude, newAgy]],
            machines: []
        )
        XCTAssertEqual(macFlat.sessions.map(\.id), [newAgy.id])
    }
}
