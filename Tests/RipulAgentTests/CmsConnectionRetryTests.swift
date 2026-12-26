import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A request can fail while the system says the phone is connected: a weak signal, or a server that is away for a
/// moment. The system then has no change to report when requests work again.
@MainActor
final class CmsConnectionRetryTests: XCTestCase {
    private func makeRuntime(_ connectivity: CmsConnectivityMonitor) async throws -> CmsRuntime {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("retry-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let client = CmsClient(config: CmsClientConfig(getToken: { nil }, baseUrl: "https://retry-test.invalid",
                                                       origin: "https://retry-test.invalid"))
        let runtime = CmsRuntime(cmsId: "cms_retry_test", client: client, connectivity: connectivity, outboxDirectory: dir)
        runtime.mutationDefs["add_visit"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        { "slug": "add_visit", "name": "Add visit", "action": { "enabled": true, "offline": { "mode": "queue" } } }
        """.utf8))
        // What an earlier launch left waiting is read and sent as a runtime opens. Let that pass before the test's own.
        await runtime.outbox.restore()
        try await Task.sleep(nanoseconds: 50_000_000)
        return runtime
    }

    private func settle(within seconds: TimeInterval = 2, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testASaveThatFailedGoesUpByItselfThoughTheSystemSawNoChange() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.retryDelaysNs = [20_000_000, 40_000_000]
        let runtime = try await makeRuntime(connectivity)
        var sends = 0
        runtime.mutationExecutor = { _, _ in
            sends += 1
            if sends < 3 { throw URLError(.cannotConnectToHost) }
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(7)]))
        }

        _ = await runtime.runMutation("add_visit", params: [:])
        XCTAssertFalse(connectivity.isOnline)
        XCTAssertEqual(runtime.outbox.items.count, 1)

        try await settle { runtime.outbox.items.isEmpty }
        XCTAssertTrue(runtime.outbox.items.isEmpty)
        XCTAssertEqual(sends, 3)
        XCTAssertTrue(connectivity.isOnline)
    }

    func testTheAppStopsTryingByItselfAndThePersonStartsItAgain() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.retryDelaysNs = [10_000_000, 10_000_000]
        let runtime = try await makeRuntime(connectivity)
        var sends = 0, up = false
        runtime.mutationExecutor = { _, _ in
            sends += 1
            guard up else { throw URLError(.cannotFindHost) }
            return CmsClient.MutationRunResult(affectedRows: 1, result: nil)
        }

        _ = await runtime.runMutation("add_visit", params: [:])
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(sends, 3)
        XCTAssertFalse(connectivity.isOnline)
        XCTAssertEqual(runtime.outbox.items.count, 1)

        up = true
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(sends, 3)
        runtime.tryAgain()
        try await settle { runtime.outbox.items.isEmpty }
        XCTAssertTrue(runtime.outbox.items.isEmpty)
        XCTAssertEqual(sends, 4)
        XCTAssertTrue(connectivity.isOnline)
    }

    /// The server may have a change whose answer was lost, and would then have it twice.
    func testAChangeTheServerMayHaveIsNotSentOverAndOver() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.retryDelaysNs = [10_000_000, 10_000_000, 10_000_000, 10_000_000]
        let runtime = try await makeRuntime(connectivity)
        var sends = 0
        runtime.mutationExecutor = { _, _ in
            sends += 1
            throw URLError(sends == 1 ? .notConnectedToInternet : .timedOut)
        }

        _ = await runtime.runMutation("add_visit", params: [:])
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(sends, 2)
        XCTAssertEqual(runtime.outbox.items.count, 1)

        runtime.tryAgain()
        try await settle { sends == 3 }
        XCTAssertEqual(sends, 3)
    }

    func testARefreshAsksTheServerThoughTheAppThinksItHasNoSignal() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.retryDelaysNs = []
        let runtime = try await makeRuntime(connectivity)
        runtime.queryDefs = ["visits": CmsQueryDef(slug: "visits", cache: CmsQueryCachePolicy(persist: "device"))]
        var up = true, title = "Morning"
        runtime.queryExecutor = { _, _, _ in
            guard up else { throw URLError(.timedOut) }
            return CmsQueryResult(rows: [["title": .string(title)]], schema: [])
        }
        runtime.ensureLoaded("visits")
        try await settle { if case .ok = runtime.state(for: "visits") { return true } else { return false } }

        up = false
        runtime.invalidate("visits")
        try await settle { !connectivity.isOnline }
        XCTAssertFalse(connectivity.isOnline)

        up = true
        title = "Evening"
        runtime.refreshLoadedQueries()
        XCTAssertTrue(connectivity.isOnline)
        try await settle {
            guard case .ok(let now) = runtime.state(for: "visits") else { return false }
            return now.rows.first?["title"] == .string("Evening")
        }
        guard case .ok(let now) = runtime.state(for: "visits") else { return XCTFail("The rows went") }
        XCTAssertEqual(now.rows.first?["title"], .string("Evening"))
    }

    /// The connection is given a moment to settle when it comes back. Anything that loaded in that moment used to
    /// call off the step that sends what waits.
    func testAnAnswerWhileTheConnectionSettlesStillSendsWhatWaits() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.liveReconnectSettleNs = 60_000_000_000
        let runtime = try await makeRuntime(connectivity)
        var sends = 0
        runtime.mutationExecutor = { _, _ in
            sends += 1
            return CmsClient.MutationRunResult(affectedRows: 1, result: nil)
        }
        connectivity.applySystemStatus(false)
        _ = await runtime.runMutation("add_visit", params: [:])
        XCTAssertEqual(sends, 0)
        XCTAssertEqual(runtime.outbox.items.count, 1)

        connectivity.applySystemStatus(true)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(sends, 0)
        connectivity.noteNetworkSuccess()
        try await settle { runtime.outbox.items.isEmpty }
        XCTAssertEqual(sends, 1)
        XCTAssertTrue(runtime.outbox.items.isEmpty)
    }

    /// With the system saying there is no connection, trying again is left to its next word.
    func testNothingIsTriedWhileTheSystemSaysThereIsNoConnection() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.retryDelaysNs = [10_000_000]
        let runtime = try await makeRuntime(connectivity)
        connectivity.applySystemStatus(false)
        connectivity.noteNetworkFailure()
        runtime.tryAgain()
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertFalse(connectivity.isOnline)
        XCTAssertEqual(connectivity.reconnectCount, 0)
    }

    /// One query's server is away and the other's answers. Were each answer a reconnection, it would ask for both
    /// again at once, and so on without a pause.
    func testOneServerAwayAndAnotherAnsweringNeverAskWithoutAPause() async throws {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = try await makeRuntime(connectivity)
        runtime.queryDefs = [
            "away": CmsQueryDef(slug: "away"),
            "fine": CmsQueryDef(slug: "fine", cache: CmsQueryCachePolicy(persist: "device")),
        ]
        var asked: [String: Int] = [:]
        runtime.queryExecutor = { _, slug, _ in
            asked[slug, default: 0] += 1
            try await Task.sleep(nanoseconds: slug == "away" ? 1_000_000 : 15_000_000)
            if slug == "away" { throw CmsClientError.http(503, "") }
            return CmsQueryResult(rows: [["id": .number(1)]], schema: [])
        }
        runtime.ensureLoaded("away")
        runtime.ensureLoaded("fine")
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertLessThan(asked["away", default: 0], 4, "\(asked)")
        XCTAssertLessThan(asked["fine", default: 0], 4, "\(asked)")
    }
}
