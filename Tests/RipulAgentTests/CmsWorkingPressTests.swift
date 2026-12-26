import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A press whose change is being saved is working until the row its control shows has changed.
@MainActor
final class CmsWorkingPressTests: XCTestCase {
    private func runtime(_ answer: @escaping () async throws -> CmsClient.MutationRunResult) -> CmsRuntime {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(true)
        let client = CmsClient(config: CmsClientConfig(getToken: { "t" }, baseUrl: "https://example.invalid"))
        let runtime = CmsRuntime(cmsId: "cms_working_test", client: client, connectivity: connectivity,
                                 outboxDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        runtime.mutationDefs["finish"] = try! JSONDecoder().decode(CmsMutationDef.self, from: Data(
            #"{"slug":"finish","sql":"UPDATE x SET y = 1","invalidateQueries":["host:clock"],"action":{"enabled":true,"operation":"custom"}}"#.utf8))
        runtime.mutationExecutor = { _, _ in try await answer() }
        runtime.setHostQuery("host:clock", rows: [["state": .string("Started")]])
        return runtime
    }

    func testItWaitsForTheRowThatShowsTheChange() async throws {
        let runtime = runtime { .init(affectedRows: 1) }, runner = CmsItemActionRunner()
        let press = Task { await runner.execute("finish", params: [:], runtime: runtime, shownBy: "host:clock") }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(runner.working, "finish", "saved, and the row still says it runs")
        runtime.setHostQuery("host:clock", rows: [["state": .string("Ended")]])
        let refusal = await press.value
        XCTAssertNil(refusal)
        XCTAssertNil(runner.working)
    }

    func testARefusalEndsItAtOnceAndNothingToWaitForDoesToo() async {
        let refused = runtime { throw CmsClientError.http(422, #"{"error":"Not now"}"#) }, runner = CmsItemActionRunner()
        let refusal = await runner.execute("finish", params: [:], runtime: refused, shownBy: "host:clock")
        XCTAssertEqual(refusal, "Not now")
        XCTAssertEqual(runner.failure, "Not now")
        XCTAssertNil(runner.working)

        let saved = runtime { .init(affectedRows: 1) }, started = Date()
        _ = await runner.execute("finish", params: [:], runtime: saved, shownBy: "host:another")
        XCTAssertNil(runner.working)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "a query the mutation doesn't refresh isn't waited for")
    }
}
