import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

@MainActor
final class CmsOfflineOutboxTests: XCTestCase {

    private func makeTestRuntime(
        connectivity: CmsConnectivityMonitor,
        outboxDir: URL
    ) -> CmsRuntime {
        let client = CmsClient(config: CmsClientConfig(
            getToken: { nil },
            baseUrl: "https://offline-test.invalid",
            origin: "https://offline-test.invalid"
        ))
        return CmsRuntime(cmsId: "cms_offline_test", client: client, connectivity: connectivity, outboxDirectory: outboxDir)
    }

    func testOfflineSpecParsesQueueCreatesLinksAndOptimistic() throws {
        let raw = Data("""
        {
          "slug": "start_work",
          "name": "Clock in",
          "invalidateQueries": ["running_work"],
          "action": {
            "enabled": true,
            "operation": "custom",
            "offline": {
              "mode": "queue",
              "stampParam": "at",
              "queuedMessage": "Saved offline",
              "creates": { "entity": "active_work", "responseIdPath": "id" },
              "optimistic": [{
                "targetQuery": "running_work",
                "op": "upsert",
                "matchColumn": "id",
                "fields": {
                  "id": "{tempId}",
                  "job_id": "{job_id}",
                  "state": "Started",
                  "started_at": "{at}"
                },
                "lookup": {
                  "query": "directory",
                  "matchColumn": "id",
                  "fromParam": "job_id",
                  "copy": { "job": "name", "hourly": "rate_text" }
                }
              }]
            }
          }
        }
        """.utf8)
        let def = try JSONDecoder().decode(CmsMutationDef.self, from: raw)
        let spec = try XCTUnwrap(CmsActionOfflineSpec(def.action?.offline))
        XCTAssertTrue(spec.isQueueable)
        XCTAssertEqual(spec.stampParam, "at")
        XCTAssertEqual(spec.creates?.entity, "active_work")
        XCTAssertEqual(spec.creates?.responseIdPath, "id")
        XCTAssertEqual(spec.optimistic.count, 1)
        XCTAssertEqual(spec.optimistic[0].lookup?.query, "directory")
        // Every key of action.offline may be kept with the site's public definition.
        XCTAssertTrue(CmsPublicField.validates(try JSONSerialization.jsonObject(with: raw)))
    }

    func testOfflineLifecycleQueuesWithTempIdChainingOptimisticOverlaysPersistenceAndFifoReplay() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)

        // Seed cached directory query (online).
        runtime.queryDefs = [
            "directory": CmsQueryDef(slug: "directory", cache: CmsQueryCachePolicy(staleTimeMs: 300_000)),
            "running_work": CmsQueryDef(slug: "running_work", cache: CmsQueryCachePolicy(staleTimeMs: 60_000)),
        ]
        runtime.queryExecutor = { _, slug, _ in
            if slug == "directory" {
                return CmsQueryResult(rows: [[
                    "id": .number(7),
                    "name": .string("Harbour Cafe"),
                    "rate_text": .string("£12.50/hr"),
                ]], schema: [])
            }
            return CmsQueryResult(rows: [], schema: [])
        }
        runtime.ensureLoaded("directory")
        try await Task.sleep(nanoseconds: 80_000_000)

        // Register chained offline-capable mutations.
        let startDef = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "start_work",
          "name": "Clock in",
          "invalidateQueries": ["running_work"],
          "action": {
            "enabled": true,
            "after": { "open": { "page": "clock_page" } },
            "offline": {
              "mode": "queue",
              "stampParam": "at",
              "creates": { "entity": "active_work", "responseIdPath": "id" },
              "optimistic": [{
                "targetQuery": "running_work",
                "op": "upsert",
                "matchColumn": "id",
                "fields": { "id": "{tempId}", "job_id": "{job_id}", "state": "Started", "started_at": "{at}" },
                "lookup": {
                  "query": "directory",
                  "matchColumn": "id",
                  "fromParam": "job_id",
                  "copy": { "job": "name", "hourly": "rate_text" }
                }
              }]
            }
          }
        }
        """.utf8))
        let breakStartDef = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "pause_work",
          "name": "Start break",
          "invalidateQueries": ["running_work"],
          "action": {
            "enabled": true,
            "offline": {
              "mode": "queue",
              "stampParam": "at",
              "creates": { "entity": "active_pause", "responseIdPath": "id" },
              "links": [{ "param": "id", "entity": "active_work" }],
              "optimistic": [{
                "targetQuery": "running_work",
                "op": "patch",
                "matchColumn": "id",
                "matchParam": "id",
                "fields": { "state": "Break", "break_id": "{tempId}", "live.break_started_at": "{at}" }
              }]
            }
          }
        }
        """.utf8))
        let breakEndDef = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "resume_work",
          "name": "Back to work",
          "invalidateQueries": ["running_work"],
          "action": {
            "enabled": true,
            "offline": {
              "mode": "queue",
              "stampParam": "at",
              "links": [
                { "param": "id", "entity": "active_work" },
                { "param": "break_id", "entity": "active_pause" }
              ],
              "optimistic": [{
                "targetQuery": "running_work",
                "op": "patch",
                "matchColumn": "id",
                "matchParam": "id",
                "fields": { "state": "Started", "break_id": null, "live.break_started_at": null }
              }]
            }
          }
        }
        """.utf8))
        let stopDef = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "stop_work",
          "name": "Clock out",
          "invalidateQueries": ["running_work"],
          "action": {
            "enabled": true,
            "offline": {
              "mode": "queue",
              "stampParam": "at",
              "links": [{ "param": "id", "entity": "active_work" }],
              "optimistic": [{
                "targetQuery": "running_work",
                "op": "patch",
                "matchColumn": "id",
                "matchParam": "id",
                "fields": { "state": "Ended", "ended_at": "{at}" }
              }]
            }
          }
        }
        """.utf8))
        runtime.mutationDefs = [
            "start_work": startDef,
            "pause_work": breakStartDef,
            "resume_work": breakEndDef,
            "stop_work": stopDef,
        ]

        // Go offline and run the entire lifecycle.
        connectivity.setTestingOverride(false)

        let r1 = await runtime.runMutation("start_work", params: ["job_id": .number(7)])
        guard case .done = r1 else { return XCTFail("Expected offline start_work to queue") }
        XCTAssertEqual(runtime.outbox.pendingCount, 1)
        XCTAssertEqual(runtime.pendingAfter?.after.openPage, "clock_page")

        guard case .ok(let afterStart) = runtime.state(for: "running_work"),
              let row1 = afterStart.rows.first else {
            return XCTFail("Expected optimistic running_work row after offline start")
        }
        XCTAssertEqual(row1["id"], .number(-1000))
        XCTAssertEqual(row1["state"], .string("Started"))
        XCTAssertEqual(row1["job"], .string("Harbour Cafe"))
        XCTAssertEqual(row1["hourly"], .string("£12.50/hr"))
        XCTAssertEqual(row1["_offline_pending"], .bool(true))

        _ = await runtime.runMutation("pause_work", params: ["id": .number(-1000)])
        guard case .ok(let afterBreak) = runtime.state(for: "running_work"),
              let row2 = afterBreak.rows.first else { return XCTFail("Expected row after break") }
        XCTAssertEqual(row2["state"], .string("Break"))
        XCTAssertEqual(row2["break_id"], .number(-1001))

        _ = await runtime.runMutation("resume_work", params: ["id": .number(-1000), "break_id": .number(-1001)])
        guard case .ok(let afterResume) = runtime.state(for: "running_work"),
              let row3 = afterResume.rows.first else { return XCTFail("Expected row after resume") }
        XCTAssertEqual(row3["state"], .string("Started"))
        XCTAssertNil(row3["break_id"])

        _ = await runtime.runMutation("stop_work", params: ["id": .number(-1000)])
        guard case .ok(let afterStop) = runtime.state(for: "running_work"),
              let row4 = afterStop.rows.first else { return XCTFail("Expected row after stop") }
        XCTAssertEqual(row4["state"], .string("Ended"))
        XCTAssertEqual(runtime.outbox.pendingCount, 4)

        // Verify disk persistence survives app relaunch.
        await runtime.outbox.waitForPersistence()
        let reloadedOutbox = CmsOfflineOutbox(scopeKey: "site-cms_offline_test", baseDirectory: tempDir)
        await reloadedOutbox.restore()
        XCTAssertEqual(reloadedOutbox.items.map(\.mutationSlug), ["start_work", "pause_work", "resume_work", "stop_work"])

        // Reconnect and verify strict FIFO replay with temp-ID substitution.
        var replayed: [(String, [String: CmsJSON])] = []
        runtime.mutationExecutor = { slug, params in
            let p = params ?? [:]
            replayed.append((slug, p))
            switch slug {
            case "start_work":
                return CmsClient.MutationRunResult(affectedRows: 1, warning: nil, result: .object(["id": .number(9001)]))
            case "pause_work":
                return CmsClient.MutationRunResult(affectedRows: 1, warning: nil, result: .object(["id": .number(5001)]))
            default:
                return CmsClient.MutationRunResult(affectedRows: 1, warning: nil, result: .object(["ok": .bool(true)]))
            }
        }

        connectivity.setTestingOverride(true)
        await runtime.drainOfflineOutbox()

        XCTAssertEqual(runtime.outbox.items.count, 0)
        XCTAssertEqual(replayed.map(\.0), ["start_work", "pause_work", "resume_work", "stop_work"])
        XCTAssertNotNil(replayed[0].1["at"])
        XCTAssertEqual(replayed[1].1["id"], .number(9001))
        XCTAssertEqual(replayed[2].1["id"], .number(9001))
        XCTAssertEqual(replayed[2].1["break_id"], .number(5001))
        XCTAssertEqual(replayed[3].1["id"], .number(9001))
    }

    /// Somebody looking at the site who will sign out again (`CmsClientConfig.keepsNothing`): what waits is
    /// kept for the site, so the next to sign in would send it as themselves.
    func testAChangeIsMadeNowOrRefusedForSomebodyWhoWillSignOut() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-nothing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clockIn = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{"slug":"clock_in","action":{"enabled":true,"offline":{"mode":"queue"}}}"#.utf8))
        func runtime(_ connectivity: CmsConnectivityMonitor, keepsNothing: Bool) -> CmsRuntime {
            var config = CmsClientConfig(getToken: { nil }, baseUrl: "https://offline-test.invalid", origin: "https://offline-test.invalid")
            config.keepsNothing = keepsNothing
            let runtime = CmsRuntime(cmsId: "cms_keeps_nothing", client: CmsClient(config: config), connectivity: connectivity, outboxDirectory: dir)
            runtime.mutationDefs = ["clock_in": clockIn]
            return runtime
        }
        let away = CmsConnectivityMonitor(startMonitoring: false)
        away.setTestingOverride(false)

        // The usual app: it waits, on the disk, for a connection.
        let usual = runtime(away, keepsNothing: false)
        usual.mutationExecutor = { _, _ in throw URLError(.notConnectedToInternet) }
        guard case .done = await usual.runMutation("clock_in", params: nil) else { return XCTFail("it is queued") }
        XCTAssertEqual(usual.outbox.pendingCount, 1)
        try await Task.sleep(for: .milliseconds(200))

        func file() throws -> Data? { try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first.map { try Data(contentsOf: $0) } }
        await usual.outbox.waitForPersistence()
        let waiting = try XCTUnwrap(file(), "it is on the disk")

        // Somebody signed in for a look sends nothing that waited, and leaves nothing waiting.
        let sent = Sent(), here = CmsConnectivityMonitor(startMonitoring: false)
        here.setTestingOverride(true)
        let visitor = runtime(here, keepsNothing: true)
        visitor.mutationExecutor = { slug, _ in await sent.add(slug); throw URLError(.notConnectedToInternet) }
        try await Task.sleep(for: .milliseconds(200))
        let before = await sent.slugs
        XCTAssertEqual(before, [], "nobody else's change is sent as them")
        XCTAssertEqual(visitor.outbox.pendingCount, 0)
        guard case .failed = await visitor.runMutation("clock_in", params: nil) else { return XCTFail("with no connection it is refused") }
        XCTAssertEqual(visitor.outbox.pendingCount, 0, "and not kept for the next to sign in")
        let after = await sent.slugs
        XCTAssertEqual(after, ["clock_in"], "it was tried, once")
        await visitor.outbox.waitForPersistence()
        XCTAssertEqual(try file(), waiting, "and what was waiting is still there, with nothing of theirs beside it")
    }

    private actor Sent {
        var slugs: [String] = []
        func add(_ slug: String) { slugs.append(slug) }
    }

    func testServerRefusalMarksItemFailedAndDiscardRemovesLinkedDownstream() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-fail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outbox = CmsOfflineOutbox(scopeKey: "fail-test", baseDirectory: tempDir)
        let createSpec = CmsActionOfflineSpec(mode: "queue", creates: .init(entity: "shift", responseIdPath: "id"))
        let linkSpec = CmsActionOfflineSpec(mode: "queue", links: [.init(param: "id", entity: "shift")])

        let (first, _) = outbox.enqueue(slug: "create_shift", displayName: "Start", params: [:], spec: createSpec, invalidateQueries: ["running"])
        _ = outbox.enqueue(slug: "end_shift", displayName: "End", params: ["id": .number(-1000)], spec: linkSpec, invalidateQueries: ["running"])

        await outbox.drain(
            executor: { _, _ in
                throw CmsClientError.http(422, #"{"error":"Shift overlaps existing entry"}"#)
            },
            onItemSynced: { _, _ in XCTFail("Should not sync failed item") }
        )

        XCTAssertEqual(outbox.items.count, 2)
        XCTAssertEqual(outbox.failedCount, 1)
        XCTAssertEqual(outbox.items[0].status.failureMessage, "Shift overlaps existing entry")

        // Discarding the failed root item also discards its linked downstream item.
        outbox.discardItem(first.id)
        XCTAssertTrue(outbox.items.isEmpty)
    }

    func testOfflineReadFallbackPreservesCachedRowsAcrossNetworkFailure() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-read-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.queryDefs = [
            "shifts": CmsQueryDef(slug: "shifts", cache: CmsQueryCachePolicy(staleTimeMs: 0)),
        ]
        var shouldFail = false
        runtime.queryExecutor = { _, _, _ in
            if shouldFail { throw URLError(.notConnectedToInternet) }
            return CmsQueryResult(rows: [["id": .number(1), "title": .string("Morning")]], schema: [])
        }

        runtime.ensureLoaded("shifts")
        try await Task.sleep(nanoseconds: 80_000_000)
        guard case .ok(let initial) = runtime.state(for: "shifts") else {
            return XCTFail("Expected initial cached rows")
        }
        XCTAssertEqual(initial.rows.count, 1)

        // Force a network failure on refresh: rows must remain visible, not replaced by .error!
        shouldFail = true
        runtime.invalidate("shifts")
        try await Task.sleep(nanoseconds: 80_000_000)
        guard case .ok(let afterFail) = runtime.state(for: "shifts") else {
            return XCTFail("Expected cached rows to survive offline refresh failure")
        }
        XCTAssertEqual(afterFail.rows.first?["title"], .string("Morning"))
        XCTAssertFalse(connectivity.isOnline)
    }

    func testPrejoinedViewMarksPendingSourcesReadyAndUpgradesPartialFallbackOnReconnect() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("view-partial-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        let rolesView = try JSONDecoder().decode(CmsViewDef.self, from: Data("""
        { "slug": "job_roles_all", "base": "my_jobs_pay", "key": "id", "sources": [{ "alias": "job_role", "query": "my_roles" }] }
        """.utf8))
        runtime.viewDefs = ["job_roles_all": rolesView]

        var returnPartial = true
        runtime.viewExecutor = { _, _, _ in
            let payload: CmsJSON = returnPartial
                ? .object([
                    "ok": .bool(true),
                    "partial": .bool(true),
                    "rows": .array([.object(["id": .string("workplace-21"), "job_id": .number(21), "name": .string("Corner Shop")])])
                ])
                : .object([
                    "ok": .bool(true),
                    "rows": .array([
                        .object(["id": .string("workplace-21:r1"), "job_id": .number(21), "name": .string("Corner Shop"), "role_name": .string("Accountant")]),
                        .object(["id": .string("workplace-21:r2"), "job_id": .number(21), "name": .string("Corner Shop"), "role_name": .string("Supervisor")])
                    ])
                ])
            return AsyncThrowingStream { continuation in
                continuation.yield(payload)
                continuation.finish()
            }
        }

        // First open gets a partial offline fallback (jobs only).
        runtime.ensureLoaded("job_roles_all")
        try await Task.sleep(nanoseconds: 80_000_000)
        guard case .ok(let degraded) = runtime.state(for: "job_roles_all") else {
            return XCTFail("Expected partial fallback rows to render")
        }
        XCTAssertEqual(degraded.rows.count, 1)
        XCTAssertEqual(runtime.viewSourceStatus("job_roles_all", row: degraded.rows[0], alias: "job_role"), .ready)

        // When online returns, ensureLoaded upgrades the partial view to full expanded roles.
        returnPartial = false
        runtime.ensureLoaded("job_roles_all")
        try await Task.sleep(nanoseconds: 80_000_000)
        guard case .ok(let upgraded) = runtime.state(for: "job_roles_all") else {
            return XCTFail("Expected upgraded role rows")
        }
        XCTAssertEqual(upgraded.rows.count, 2)
        XCTAssertEqual(upgraded.rows[0]["role_name"], .string("Accountant"))
        XCTAssertEqual(runtime.viewSourceStatus("job_roles_all", row: upgraded.rows[0], alias: "job_role"), .ready)

        // A later partial fallback during refresh must NOT overwrite complete rows.
        returnPartial = true
        runtime.invalidate("job_roles_all")
        try await Task.sleep(nanoseconds: 80_000_000)
        guard case .ok(let preserved) = runtime.state(for: "job_roles_all") else {
            return XCTFail("Expected complete rows to remain preserved")
        }
        XCTAssertEqual(preserved.rows.count, 2)
    }

    func testOptionalWhenNoneHidePickerHidesSilentlyOfflineAndUsesFriendlyMessage() async throws {
        let query = try JSONDecoder().decode(CmsActionOptionsQuery.self, from: Data("""
        { "querySlug": "planned_shift_near", "valueColumn": "id", "labelColumn": "label", "whenNone": "hide" }
        """.utf8))

        // Optional whenNone:"hide" lookup hides silently when offline on error.
        let offlineOptional = CmsFormSteps.whenOne(query, .error, optional: true, offline: true)
        XCTAssertTrue(offlineOptional.hide)
        XCTAssertEqual(offlineOptional.value, .some(nil))

        // Online errors and required fields still surface the error with retry.
        XCTAssertFalse(CmsFormSteps.whenOne(query, .error, optional: true, offline: false).hide)
        XCTAssertFalse(CmsFormSteps.whenOne(query, .error, optional: false, offline: true).hide)

        // ensureOptionList offline reports a clean message (never raw NSURLErrorDomain) and clears on reconnect.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("opt-offline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.queryExecutor = { _, _, _ in throw URLError(.notConnectedToInternet) }

        runtime.ensureOptionList("planned_shift_near", params: ["job_id": .number(21)])
        try await Task.sleep(nanoseconds: 80_000_000)
        guard case .error(let msg) = runtime.optionList("planned_shift_near", params: ["job_id": .number(21)]) else {
            return XCTFail("Expected friendly offline error")
        }
        XCTAssertFalse(msg.contains("NSURLErrorDomain"))
        XCTAssertTrue(msg.lowercased().contains("offline"))

        let asked = runtime.optionListGeneration
        connectivity.setTestingOverride(true)
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertGreaterThan(runtime.optionListGeneration, asked, "an open form asks again")
        if case .error = runtime.optionList("planned_shift_near", params: ["job_id": .number(21)]) {
            XCTFail("Expected failed option list error to clear on reconnect")
        }
    }

    func testASaveRefusedWhileOnlineIsKeptForItsDetailsAndAsksForNothing() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("refused-online-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(true)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.mutationDefs["add_shift"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"""
        { "slug": "add_shift", "name": "Add shift", "action": { "enabled": true, "offline": { "mode": "queue" } } }
        """#.utf8))
        runtime.mutationExecutor = { _, _ in throw CmsClientError.mutationFailed(message: "There is a shift then already.", diagnostics: [:]) }

        let outcome = await runtime.runMutation("add_shift", params: ["job_id": .number(42)])
        guard case .failed(let words) = outcome else { return XCTFail("Expected the refusal to reach the form") }
        XCTAssertEqual(words, "There is a shift then already.")
        XCTAssertEqual(runtime.outbox.errorLog.map(\.phase), [.onlineSave])
        XCTAssertEqual(runtime.outbox.unresolvedErrorCount, 0, "the form has said so, and nothing is waiting")
    }

    func testSyncErrorsRetainDetailedDiagnosticsAcrossRetryDiscardAndRestart() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sync-errors-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)

        runtime.mutationDefs["add_shift"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "add_shift",
          "name": "Add shift",
          "action": {
            "enabled": true,
            "offline": {
              "mode": "queue",
              "creates": { "entity": "shift", "responseIdPath": "id" },
              "queuedMessage": "Shift saved offline"
            }
          }
        }
        """.utf8))

        // 1. Direct failure on a non-queueable mutation while offline is recorded in errorLog.
        runtime.mutationDefs["edit_shift"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "edit_shift",
          "name": "Edit shift",
          "action": { "enabled": true }
        }
        """.utf8))
        runtime.mutationExecutor = { _, _ in throw URLError(.notConnectedToInternet) }
        let editOutcome = await runtime.runMutation("edit_shift", params: [
            "id": .number(77),
            "notes": .string("Private manager note")
        ])
        if case .failed = editOutcome {} else { XCTFail("Expected non-queueable edit_shift to fail offline") }
        XCTAssertEqual(runtime.outbox.errorLog.count, 1)
        XCTAssertEqual(runtime.outbox.errorLog.first?.phase, .offlineSave)
        XCTAssertEqual(runtime.outbox.errorLog.first?.diagnostics.paramSummary["notes"], "<redacted>")
        XCTAssertEqual(runtime.outbox.errorLog.first?.diagnostics.paramSummary["id"], "77")

        // 2. Queue add_shift offline, then reconnect and fail replay with structured diagnostics.
        let addOutcome = await runtime.runMutation("add_shift", params: [
            "job_id": .number(42),
            "starts_at": .string("2026-12-21T09:00:00Z"),
            "notes": .string("Secret shift note")
        ])
        if case .done = addOutcome {} else { XCTFail("Expected add_shift to queue offline") }
        let queuedItemId = try XCTUnwrap(runtime.outbox.items.first?.id)

        var shouldFail = true
        runtime.mutationExecutor = { _, _ in
            if shouldFail {
                throw CmsClientError.mutationFailed(
                    message: "Check the entered values.",
                    diagnostics: [
                        "errorDomain": .string("CmsApiOperationRunner.Failure"),
                        "errorCode": .string("invalidInput"),
                        "httpStatus": .number(422),
                        "operationStep": .string("form (function: calendar_prepare_new)"),
                        "rawDetail": .string("Check the entry")
                    ]
                )
            }
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(9001)]))
        }

        connectivity.setTestingOverride(true)
        await runtime.drainOfflineOutbox()
        XCTAssertEqual(runtime.outbox.failedCount, 1)
        XCTAssertEqual(runtime.outbox.errorLog.count, 2)
        let replayErr = try XCTUnwrap(runtime.outbox.latestError(forQueueItemId: queuedItemId))
        XCTAssertEqual(replayErr.phase, .outboxReplay)
        XCTAssertEqual(replayErr.diagnostics.httpStatus, 422)
        XCTAssertEqual(replayErr.diagnostics.operationStep, "form (function: calendar_prepare_new)")
        XCTAssertEqual(replayErr.diagnostics.rawDetail, "Check the entry")
        XCTAssertEqual(replayErr.diagnostics.paramSummary["notes"], "<redacted>")
        XCTAssertFalse(replayErr.resolved)
        let report = replayErr.diagnostics.formattedReport(for: replayErr)
        XCTAssertTrue(report.contains("calendar_prepare_new"))
        XCTAssertTrue(report.contains("<redacted>"))
        XCTAssertFalse(report.contains("Secret shift note"))

        // 3. Retry and succeed -> error remains retained for inspection, marked resolved.
        shouldFail = false
        runtime.outbox.retryItem(queuedItemId)
        await runtime.drainOfflineOutbox()
        XCTAssertEqual(runtime.outbox.items.count, 0)
        XCTAssertEqual(runtime.outbox.errorLog.count, 2)
        XCTAssertEqual(runtime.outbox.latestError(forQueueItemId: queuedItemId)?.resolved, true)
        XCTAssertEqual(runtime.outbox.unresolvedErrorCount, 1)

        // 4. Error log survives restart via disk persistence until cleared.
        await runtime.outbox.waitForPersistence()
        let restored = CmsOfflineOutbox(scopeKey: "site-cms_offline_test", baseDirectory: tempDir)
        await restored.restore()
        XCTAssertEqual(restored.errorLog.count, 2)
        XCTAssertEqual(restored.latestError(forQueueItemId: queuedItemId)?.diagnostics.operationStep, "form (function: calendar_prepare_new)")

        restored.clearErrorLog()
        XCTAssertTrue(restored.errorLog.isEmpty)
    }

    func testScopedOptimisticOverlaysProjectOfflineShiftIntoRecordsListAndCalendar() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("scoped-shift-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outbox = CmsOfflineOutbox(scopeKey: "site-test-scoped", baseDirectory: tempDir)
        let specJson = try JSONDecoder().decode(CmsJSON.self, from: Data("""
        {
          "mode": "queue",
          "creates": { "entity": "shift", "responseIdPath": "id" },
          "optimistic": [
            {
              "targetQuery": "records_list",
              "op": "append",
              "matchColumn": "record_id",
              "scope": {
                "dateColumn": "day",
                "fromParam": "from",
                "toParam": "to",
                "filterColumn": "job_id",
                "filterParam": "jobs",
                "statusColumn": "report_status",
                "statusParam": "statuses"
              },
              "insertOrder": { "column": "wac_in_at", "direction": "desc" },
              "lookups": [
                {
                  "query": "my_jobs",
                  "matchColumn": "id",
                  "fromParam": "job_id",
                  "copy": { "job": "name", "brand": "brand", "job_color": "color", "tile_icon": "icon" }
                },
                {
                  "query": "job_roles_all",
                  "matchColumn": "id",
                  "fromParam": "pick",
                  "copy": { "list_role": "role_name", "role": "role_name" }
                }
              ],
              "fields": {
                "id": "{tempId}",
                "record_id": "offline-shift-{tempId}",
                "row_kind": "entry",
                "opens_record": false,
                "day": "{starts_at|yyyy-MM-dd}",
                "date_weekday": "{starts_at|EEE:upper}",
                "date_number": "{starts_at|d}",
                "job_id": "{job_id}",
                "wac_in_at": "{starts_at}",
                "wac_out_at": "{ends_at}",
                "hours": "{hours(starts_at,ends_at,breaks)}",
                "entry_title": "{duration(starts_at,ends_at,breaks)}",
                "entry_detail": "{starts_at|HH:mm} - {ends_at|HH:mm}",
                "entry_job": "{join( • ,lookup.job,lookup.list_role)}",
                "list_badge": "Pending sync",
                "kind": "{ifFuture(starts_at,scheduled,regular)}",
                "report_status": "{ifFuture(starts_at,scheduled,worked)}"
              }
            },
            {
              "targetQuery": "my_calendar",
              "op": "append",
              "matchColumn": "record_id",
              "scope": { "dateColumn": "day", "fromParam": "from", "toParam": "to", "filterColumn": "job_id", "filterParam": "jobs" },
              "fields": {
                "id": "{tempId}",
                "record_id": "offline-shift-{tempId}",
                "day": "{starts_at|yyyy-MM-dd}",
                "job_id": "{job_id}",
                "marker_key": "{str(job_id)}",
                "hours": "{hours(starts_at,ends_at,breaks)}",
                "kind": "{ifFuture(starts_at,scheduled,regular)}",
                "report_status": "{ifFuture(starts_at,scheduled,worked)}"
              }
            }
          ]
        }
        """.utf8))
        let spec = try XCTUnwrap(CmsActionOfflineSpec(specJson))
        let now = try XCTUnwrap(CmsOfflineOutbox.parseISO8601("2026-12-21T18:00:00Z", timeZone: TimeZone(secondsFromGMT: 0)!))
        outbox.enqueue(
            slug: "add_shift",
            displayName: "Add shift",
            params: [
                "job_id": .object(["type": .string("integer"), "value": .number(42)]),
                "pick": .object(["type": .string("string"), "value": .string("workplace-42:role-bar")]),
                "starts_at": .object(["type": .string("timestamp"), "value": .string("2026-12-21T09:00:00Z")]),
                "ends_at": .object(["type": .string("timestamp"), "value": .string("2026-12-21T17:00:00Z")]),
                "breaks": .object(["type": .string("list"), "value": .array([
                    .object(["is_paid_break": .bool(false), "total_break_time": .number(1800)])
                ])])
            ],
            spec: spec,
            invalidateQueries: ["records_list", "my_calendar"],
            now: now
        )

        let lookup: (String) -> [[String: CmsJSON]] = { slug in
            switch slug {
            case "my_jobs":
                return [["id": .number(42), "name": .string("Corner Shop"), "brand": .string("tesco"), "color": .string("#00539F"), "icon": .string("briefcase.fill")]]
            case "job_roles_all":
                return [["id": .string("workplace-42:role-bar"), "role_name": .string("Bar manager")]]
            default:
                return []
            }
        }

        // Base records_list has a week fold header followed by an earlier shift on the same day.
        let baseRecords = CmsQueryResult(rows: [
            ["record_id": .string("week-this"), "row_kind": .string("fold"), "heading": .string("This week")],
            ["record_id": .string("wac-1"), "row_kind": .string("entry"), "day": .string("2026-12-21"), "wac_in_at": .string("2026-12-21T06:00:00Z")]
        ], schema: [])

        let decParams: [String: CmsJSON] = [
            "from": .object(["type": .string("date"), "value": .string("2026-12-01")]),
            "to": .object(["type": .string("date"), "value": .string("2027-01-01")]),
            "jobs": .object(["type": .string("string"), "value": .string("42")]),
            "statuses": .object(["type": .string("string"), "value": .string("worked,scheduled")])
        ]
        let decRecords = outbox.applyOptimisticOverlays(
            to: "records_list",
            base: baseRecords,
            activeParams: decParams,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: lookup
        )
        XCTAssertEqual(decRecords.rows.count, 3)
        // Fold header stays at index 0; new 09:00 shift inserts at index 1 ahead of 06:00 shift.
        XCTAssertEqual(decRecords.rows[0]["row_kind"]?.stringValue, "fold")
        let inserted = decRecords.rows[1]
        XCTAssertEqual(inserted["record_id"]?.stringValue, "offline-shift--1000")
        XCTAssertEqual(inserted["row_kind"]?.stringValue, "entry")
        XCTAssertEqual(inserted["opens_record"]?.boolValue, false)
        XCTAssertEqual(inserted["day"]?.stringValue, "2026-12-21")
        XCTAssertEqual(inserted["date_weekday"]?.stringValue, "MON")
        XCTAssertEqual(inserted["date_number"]?.stringValue, "21")
        XCTAssertEqual(inserted["hours"]?.doubleValue, 7.5)
        XCTAssertEqual(inserted["entry_title"]?.stringValue, "7h 30m")
        XCTAssertEqual(inserted["entry_detail"]?.stringValue, "09:00 - 17:00")
        XCTAssertEqual(inserted["entry_job"]?.stringValue, "Corner Shop • Bar manager")
        XCTAssertEqual(inserted["list_badge"]?.stringValue, "Pending sync")
        XCTAssertEqual(inserted["kind"]?.stringValue, "regular")
        XCTAssertEqual(inserted["report_status"]?.stringValue, "worked")

        // Out-of-range month (November) must NOT include the December offline shift.
        let novParams: [String: CmsJSON] = [
            "from": .object(["type": .string("date"), "value": .string("2026-11-01")]),
            "to": .object(["type": .string("date"), "value": .string("2026-12-01")]),
            "jobs": .object(["type": .string("string"), "value": .string("42")])
        ]
        let novCalendar = outbox.applyOptimisticOverlays(
            to: "my_calendar",
            base: CmsQueryResult(rows: [], schema: []),
            activeParams: novParams,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: lookup
        )
        XCTAssertTrue(novCalendar.rows.isEmpty)

        // December calendar includes the shift with day, kind, marker_key, and hours.
        let decCalendar = outbox.applyOptimisticOverlays(
            to: "my_calendar",
            base: CmsQueryResult(rows: [], schema: []),
            activeParams: decParams,
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: lookup
        )
        XCTAssertEqual(decCalendar.rows.count, 1)
        XCTAssertEqual(decCalendar.rows[0]["day"]?.stringValue, "2026-12-21")
        XCTAssertEqual(decCalendar.rows[0]["kind"]?.stringValue, "regular")
        XCTAssertEqual(decCalendar.rows[0]["marker_key"]?.stringValue, "42")
        XCTAssertEqual(decCalendar.rows[0]["hours"]?.doubleValue, 7.5)
        XCTAssertNotNil(decCalendar.rows[0]["_offline_queue_id"]?.stringValue)
        XCTAssertEqual(decCalendar.rows[0]["_offline_mutation"]?.stringValue, "add_shift")
    }

    func testOfflineQueuedItemCanBeOpenedEditedAndDeletedInPlace() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("offline-edit-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)

        let addShiftDef = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "add_shift",
          "name": "Add shift",
          "invalidateQueries": ["records_list", "my_calendar"],
          "action": {
            "enabled": true,
            "operation": "custom",
            "inputs": [
              { "name": "job_id", "type": "integer", "required": true },
              { "name": "starts_at", "type": "timestamp", "required": true },
              { "name": "ends_at", "type": "timestamp", "required": true },
              { "name": "breaks", "type": "list", "required": false },
              { "name": "notes", "type": "string", "required": false }
            ],
            "offline": {
              "mode": "queue",
              "stampParam": "client_created_at",
              "creates": { "entity": "shift", "responseIdPath": "id" },
              "optimistic": [
                {
                  "targetQuery": "records_list",
                  "op": "append",
                  "matchColumn": "record_id",
                  "fields": {
                    "id": "{tempId}",
                    "record_id": "offline-shift-{tempId}",
                    "opens_record": true,
                    "day": "{starts_at|yyyy-MM-dd}",
                    "wac_in_at": "{starts_at}",
                    "wac_out_at": "{ends_at}",
                    "hours": "{hours(starts_at,ends_at,breaks)}",
                    "notes": "{notes}"
                  }
                },
                {
                  "targetQuery": "my_calendar",
                  "op": "append",
                  "matchColumn": "record_id",
                  "fields": {
                    "id": "{tempId}",
                    "record_id": "offline-shift-{tempId}",
                    "day": "{starts_at|yyyy-MM-dd}",
                    "hours": "{hours(starts_at,ends_at,breaks)}"
                  }
                }
              ]
            }
          }
        }
        """.utf8))
        let inputs = try XCTUnwrap(addShiftDef.action?.inputs)
        runtime.mutationDefs["add_shift"] = addShiftDef
        runtime.queryDefs["records_list"] = CmsQueryDef(slug: "records_list")
        runtime.queryDefs["my_calendar"] = CmsQueryDef(slug: "my_calendar")

        let initialTyped = CmsActionForm.typedParams(inputs, values: [
            "job_id": .number(42),
            "starts_at": .string("2026-12-21T09:00:00Z"),
            "ends_at": .string("2026-12-21T17:00:00Z"),
            "breaks": .array([.object(["is_paid_break": .bool(false), "total_break_time": .number(1800)])]),
            "notes": .string("Opening shift")
        ])

        let outcome = await runtime.runMutation("add_shift", params: initialTyped)
        guard case .done = outcome else {
            XCTFail("Expected offline shift to queue cleanly")
            return
        }
        XCTAssertEqual(runtime.outbox.items.count, 1)
        let queueId = runtime.outbox.items[0].id
        let stampedAt = runtime.outbox.items[0].params["client_created_at"]
        XCTAssertNotNil(stampedAt)

        // Build overlay row and verify it carries _offline_queue_id & _offline_mutation.
        let overlaidRecords = runtime.outbox.applyOptimisticOverlays(
            to: "records_list",
            base: CmsQueryResult(rows: [], schema: []),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: { _ in [] }
        )
        XCTAssertEqual(overlaidRecords.rows.count, 1)
        let row = overlaidRecords.rows[0]
        XCTAssertEqual(row["_offline_queue_id"]?.stringValue, queueId.uuidString)
        XCTAssertEqual(row["_offline_mutation"]?.stringValue, "add_shift")

        // Open the offline shift via CmsRecordFormRequest.offlineQueuedItem.
        let request = try XCTUnwrap(CmsRecordFormRequest.offlineQueuedItem(from: row, runtime: runtime))
        let custom = try XCTUnwrap(request.custom)
        XCTAssertEqual(request.spec.mutationSlug, "add_shift")
        XCTAssertEqual(custom.deleteLabel, "Delete")
        XCTAssertTrue(custom.editableValues)
        XCTAssertNotNil(custom.onDelete)

        // Hydrate into a form draft and confirm list + timestamp + scalar values round-trip.
        let draft = CmsActionForm.draft(custom.inputs, values: custom.values)
        XCTAssertEqual(CmsActionForm.listItems(draft["breaks"]).count, 1)
        XCTAssertEqual(draft["notes"], CmsActionForm.Draft.text("Opening shift"))

        // Save an updated shift on a new day (Dec 22, 6h, no breaks, updated note).
        let updatedTyped = CmsActionForm.typedParams(inputs, values: [
            "job_id": .number(42),
            "starts_at": .string("2026-12-22T10:00:00Z"),
            "ends_at": .string("2026-12-22T16:00:00Z"),
            "breaks": .array([]),
            "notes": .string("Moved to Tuesday")
        ])
        let saveRefusal = await custom.onSave(updatedTyped)
        XCTAssertNil(saveRefusal)
        XCTAssertEqual(runtime.outbox.items.count, 1)
        XCTAssertEqual(runtime.outbox.items[0].id, queueId)
        // Non-input stamped param must be preserved across edits.
        XCTAssertEqual(runtime.outbox.items[0].params["client_created_at"], stampedAt)

        let afterEdit = runtime.outbox.applyOptimisticOverlays(
            to: "records_list",
            base: CmsQueryResult(rows: [], schema: []),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: { _ in [] }
        )
        XCTAssertEqual(afterEdit.rows.count, 1)
        XCTAssertEqual(afterEdit.rows[0]["day"]?.stringValue, "2026-12-22")
        XCTAssertEqual(afterEdit.rows[0]["hours"]?.doubleValue, 6.0)
        XCTAssertEqual(afterEdit.rows[0]["notes"]?.stringValue, "Moved to Tuesday")

        // Delete the queued offline shift via onDelete.
        let deleteRefusal = await custom.onDelete?([:])
        XCTAssertNil(deleteRefusal)
        XCTAssertTrue(runtime.outbox.items.isEmpty)

        // A stale editor opened before sync/delete refuses gracefully.
        let staleSaveRefusal = await custom.onSave(updatedTyped)
        XCTAssertNotNil(staleSaveRefusal)
    }

    /// Started and finished with no signal. Once the start is in, the record has the server's number, and the finish
    /// that still waits has to be drawn on it: under the phone's number it would look like it was still running.
    func testAFinishStillWaitingIsDrawnOnceTheRecordHasItsOwnNumber() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-number-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.queryDefs = ["running_work": CmsQueryDef(slug: "running_work")]
        var server: [[String: CmsJSON]] = []
        runtime.queryExecutor = { _, _, _ in CmsQueryResult(rows: server, schema: []) }
        for (slug, offline) in [
            "start_work": #""creates": { "entity": "active_work", "responseIdPath": "id" }, "optimistic": [{ "targetQuery": "running_work", "op": "upsert", "matchColumn": "id", "fields": { "id": "{tempId}", "state": "Started" } }]"#,
            "stop_work": #""links": [{ "param": "id", "entity": "active_work" }], "optimistic": [{ "targetQuery": "running_work", "op": "patch", "matchColumn": "id", "matchParam": "id", "fields": { "state": "Ended" } }]"#,
        ] {
            runtime.mutationDefs[slug] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
            { "slug": "\(slug)", "name": "\(slug)", "invalidateQueries": ["running_work"],
              "action": { "enabled": true, "offline": { "mode": "queue", \(offline) } } }
            """.utf8))
        }
        runtime.ensureLoaded("running_work")
        try await Task.sleep(nanoseconds: 80_000_000)
        func shown() -> String {
            guard case .ok(let now) = runtime.state(for: "running_work"), let state = now.rows.first?["state"] else { return "nothing" }
            return CmsCards.text(state)
        }

        connectivity.setTestingOverride(false)
        _ = await runtime.runMutation("start_work", params: [:])
        let temporary = try XCTUnwrap(runtime.outbox.items.first?.tempId)
        _ = await runtime.runMutation("stop_work", params: ["id": .number(Double(temporary))])
        XCTAssertEqual(shown(), "Ended")

        // The start is in and the server reads the record back as running, while the finish is on its way.
        var seen: [String] = [], stops: [CmsJSON?] = []
        runtime.mutationExecutor = { slug, params in
            if slug == "start_work" {
                server = [["id": .number(9001), "state": .string("Started")]]
                return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(9001)]))
            }
            stops.append(params?["id"])
            for _ in 0..<20 {
                seen.append(shown())
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            server = [["id": .number(9001), "state": .string("Ended")]]
            return CmsClient.MutationRunResult(affectedRows: 1, result: nil)
        }
        connectivity.setTestingOverride(true)
        await runtime.drainOfflineOutbox()
        XCTAssertEqual(stops, [.number(9001)])
        XCTAssertEqual(Set(seen), ["Ended"], "\(seen)")
    }

    /// The start got through and the read after it didn't, as with a weak signal: the record is there, under its own number.
    func testARecordThatIsInStaysWhenTheServerCannotBeRead() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-settled-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.queryDefs = ["running_work": CmsQueryDef(slug: "running_work")]
        var readable = true
        runtime.queryExecutor = { _, _, _ in
            guard readable else { throw URLError(.timedOut) }
            return CmsQueryResult(rows: [], schema: [])
        }
        runtime.mutationDefs["start_work"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        { "slug": "start_work", "name": "Start", "invalidateQueries": ["running_work"],
          "action": { "enabled": true, "offline": { "mode": "queue", "creates": { "entity": "active_work", "responseIdPath": "id" },
            "optimistic": [{ "targetQuery": "running_work", "op": "upsert", "matchColumn": "id", "fields": { "id": "{tempId}", "state": "Started" } }] } } }
        """.utf8))
        runtime.mutationExecutor = { _, _ in CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(9001)])) }
        runtime.ensureLoaded("running_work")
        try await Task.sleep(nanoseconds: 80_000_000)
        connectivity.setTestingOverride(false)
        _ = await runtime.runMutation("start_work", params: [:])

        readable = false
        connectivity.setTestingOverride(true)
        await runtime.drainOfflineOutbox()
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertTrue(runtime.outbox.items.isEmpty)
        guard case .ok(let now) = runtime.state(for: "running_work") else { return XCTFail("The record went") }
        XCTAssertEqual(now.rows, [["id": .number(9001), "state": .string("Started")]])
    }

    func testALateReadOfTheQueueNeverSendsAChangeTwice() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("late-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let spec = CmsActionOfflineSpec(mode: "queue")
        let outbox = CmsOfflineOutbox(scopeKey: "late", baseDirectory: dir)
        let (item, _) = outbox.enqueue(slug: "add", displayName: "Add", params: [:], spec: spec, invalidateQueries: [])
        await outbox.waitForPersistence()
        let file = dir.appendingPathComponent("late.json")
        let before = try Data(contentsOf: file)
        var sent = 0
        let send: (String, [String: CmsJSON]) async throws -> CmsClient.MutationRunResult = { _, _ in
            sent += 1
            return CmsClient.MutationRunResult(affectedRows: 1, result: nil)
        }
        await outbox.drain(executor: send, onItemSynced: { _, _ in })
        await outbox.waitForPersistence()
        // The read that began as the app opened ends now, with the queue as it was then.
        try before.write(to: file)
        await outbox.restore()
        XCTAssertTrue(outbox.items.isEmpty)
        await outbox.drain(executor: send, onItemSynced: { _, _ in })
        XCTAssertEqual(sent, 1)
        // The next time the app opens, what is on disk is read.
        let next = CmsOfflineOutbox(scopeKey: "late", baseDirectory: dir)
        await next.restore()
        XCTAssertEqual(next.items.map(\.id), [item.id])
    }

    /// The request went and no answer came, for a save that looks at what is there first (`connection` in what the host says of it).
    /// It waits as one made with no signal does, with the time it was pressed, and is sent again by itself until it is answered.
    func testASaveWhoseAnswerWasLostWaitsAsOneMadeWithNoSignal() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("lost-answer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.retryDelaysNs = [30_000_000, 30_000_000, 30_000_000]
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.mutationDefs["clock_in"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"""
        { "slug": "clock_in", "name": "Clock in", "action": { "enabled": true, "offline": {
            "mode": "queue", "stampParam": "at", "queuedMessage": "Clocked in. It will sync." } } }
        """#.utf8))
        var sent = [[String: CmsJSON]]()
        runtime.mutationExecutor = { _, params in
            sent.append(params ?? [:])
            if sent.count < 3 {
                try await Task.sleep(nanoseconds: 60_000_000)
                throw CmsClientError.mutationFailed(message: "No answer. Press again.", diagnostics: ["connection": .bool(true), "unsure": .bool(true)])
            }
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(77)]))
        }
        let pressed = Date()
        let outcome = await runtime.runMutation("clock_in", params: ["job_id": .number(1)])
        guard case .done(_, let said) = outcome else { return XCTFail("It should wait: \(outcome)") }
        XCTAssertEqual(said, "Clocked in. It will sync.")
        let waiting = try XCTUnwrap(runtime.outbox.items.first)
        XCTAssertLessThan(waiting.createdAt.timeIntervalSince(pressed), 0.05, "when it was pressed, not when it was given up on")
        let stamp = try XCTUnwrap(waiting.params["at"])
        for _ in 0..<200 where !runtime.outbox.items.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(runtime.outbox.items.isEmpty)
        XCTAssertEqual(sent.count, 3, "asked again by itself, though the last may have arrived")
        XCTAssertEqual(sent.map { $0["at"] }, [nil, stamp, stamp])
        XCTAssertEqual(runtime.outbox.unresolvedErrorCount, 0)
    }

    /// One that can't wait says so in its own words, and what the page shows is read again: it may have got through. So does one that
    /// got an answer that settled nothing.
    func testAPageIsReadAgainAfterASaveThatMayHaveGotThrough() async throws {
        for (diagnostics, again) in [(["connection": CmsJSON.bool(true)], true), (["unsure": .bool(true)], true), (["errorCode": .string("refused")], false)] {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("unsure-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let connectivity = CmsConnectivityMonitor(startMonitoring: false)
            connectivity.retryDelaysNs = []
            let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
            runtime.queryDefs = ["bills": CmsQueryDef(slug: "bills", cache: CmsQueryCachePolicy(staleTimeMs: 300_000))]
            runtime.mutationDefs["add_bill"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"""
            { "slug": "add_bill", "name": "Add bill", "invalidateQueries": ["bills"], "action": { "enabled": true } }
            """#.utf8))
            var asked = 0
            runtime.queryExecutor = { _, _, _ in
                asked += 1
                return CmsQueryResult(rows: [["id": .number(Double(asked))]], schema: [])
            }
            runtime.mutationExecutor = { _, _ in
                throw CmsClientError.mutationFailed(message: "No answer. Press Save again.", diagnostics: diagnostics)
            }
            runtime.ensureLoaded("bills")
            for asForm in [false, true] {
                try await Task.sleep(nanoseconds: 60_000_000)
                let before = asked
                if asForm {
                    guard case .failure(let refusal) = await runtime.runMutationResult("add_bill", params: [:]) else { return XCTFail("It has nowhere to wait") }
                    XCTAssertEqual(refusal.message, "No answer. Press Save again.")
                } else {
                    guard case .failed(let said) = await runtime.runMutation("add_bill", params: [:]) else { return XCTFail("It has nowhere to wait") }
                    XCTAssertEqual(said, "No answer. Press Save again.")
                }
                try await Task.sleep(nanoseconds: 60_000_000)
                XCTAssertEqual(asked - before, again ? 1 : 0, "\(diagnostics)")
            }
            XCTAssertTrue(runtime.outbox.items.isEmpty)
        }
    }

    func testPreSendErrorClassificationAndTransientReconnectAutoRetry() async throws {
        // Strictly pre-send errors never reached the server.
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.notConnectedToInternet)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.cannotFindHost)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.dnsLookupFailed)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.cannotConnectToHost)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.dataNotAllowed)))
        // Mid-flight drops MUST NOT be treated as pre-send (server may have committed).
        XCTAssertFalse(CmsOfflineError.isPreSendNetworkError(URLError(.timedOut)))
        XCTAssertFalse(CmsOfflineError.isPreSendNetworkError(URLError(.networkConnectionLost)))

        // A transient DNS failure right after reconnect keeps the item pending and
        // automatically retries until it syncs cleanly.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("retry-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.outboxTransientRetryDelaysNs = [20_000_000, 40_000_000]

        runtime.mutationDefs["add_shift"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "add_shift",
          "name": "Add shift",
          "action": {
            "enabled": true,
            "offline": { "mode": "queue", "creates": { "entity": "shift", "responseIdPath": "id" } }
          }
        }
        """.utf8))

        var attempts = 0
        runtime.mutationExecutor = { _, _ in
            attempts += 1
            if attempts == 1 {
                throw URLError(.cannotFindHost)
            }
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(77)]))
        }

        _ = await runtime.runMutation("add_shift", params: ["job_id": .number(1)])
        XCTAssertEqual(runtime.outbox.items.count, 1)

        connectivity.setTestingOverride(true)
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(runtime.outbox.items.isEmpty)
        XCTAssertEqual(runtime.outbox.unresolvedErrorCount, 0)
    }

    func testViewClearsPreviousRowsWhenServerReturnsAuthoritativeEmptyAndPreservesOnPartial() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("view-empty-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(true)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)

        let viewDef = try JSONDecoder().decode(CmsViewDef.self, from: Data("""
        { "slug": "running_shift", "base": "current_shift", "key": "id", "sources": [] }
        """.utf8))
        runtime.viewDefs["running_shift"] = viewDef

        var reply: CmsJSON = .object([
            "ok": .bool(true),
            "rows": .array([.object(["id": .number(42), "state": .string("Ended"), "worked_time": .string("3 mins")])])
        ])
        runtime.viewExecutor = { _, _, _ in
            let current = reply
            return AsyncThrowingStream { continuation in
                continuation.yield(current)
                continuation.finish()
            }
        }

        runtime.ensureLoaded("running_shift")
        try await Task.sleep(nanoseconds: 100_000_000)
        guard case .ok(let initial) = runtime.state(for: "running_shift") else {
            return XCTFail("Expected initial running_shift row")
        }
        XCTAssertEqual(initial.rows.count, 1)

        // A partial/degraded answer preserves existing complete rows.
        reply = .object(["ok": .bool(true), "partial": .bool(true), "rows": .array([])])
        runtime.invalidate("running_shift")
        try await Task.sleep(nanoseconds: 100_000_000)
        guard case .ok(let afterPartial) = runtime.state(for: "running_shift") else {
            return XCTFail("Expected rows preserved on partial response")
        }
        XCTAssertEqual(afterPartial.rows.count, 1)

        // A clean authoritative empty reply clears running_shift back to [].
        reply = .object(["ok": .bool(true), "rows": .array([])])
        runtime.invalidate("running_shift")
        try await Task.sleep(nanoseconds: 100_000_000)
        guard case .ok(let cleared) = runtime.state(for: "running_shift") else {
            return XCTFail("Expected clean empty state")
        }
        XCTAssertTrue(cleared.rows.isEmpty)
    }

    func testDuplicateAndBackToBackOnlineMutationsCoalesceAndSerializeWithoutOverlap() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dedup-main-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(true)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)

        var active = 0
        var maxConcurrent = 0
        var executed: [String] = []
        runtime.mutationExecutor = { slug, _ in
            active += 1
            maxConcurrent = max(maxConcurrent, active)
            executed.append(slug)
            try await Task.sleep(nanoseconds: 80_000_000)
            active -= 1
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["ok": .bool(true)]))
        }

        let sameParams: [String: CmsJSON] = ["job_id": .number(543159), "assignment": .string("direct.abc")]
        let first = Task { @MainActor in await runtime.runMutation("wac_in", params: sameParams) }
        try await Task.sleep(nanoseconds: 10_000_000)
        let duplicate = Task { @MainActor in await runtime.runMutation("wac_in", params: sameParams) }
        let distinct = Task { @MainActor in await runtime.runMutation("wac_out", params: ["id": .number(1)]) }

        let results = (await first.value, await duplicate.value, await distinct.value)
        guard case .done = results.0, case .done = results.1, case .done = results.2 else {
            return XCTFail("Expected all calls to succeed without concurrent-save conflict")
        }
        XCTAssertEqual(executed, ["wac_in", "wac_out"])
        XCTAssertEqual(maxConcurrent, 1)
        XCTAssertTrue(runtime.outbox.errorLog.isEmpty)
    }

    func testOfflineQueuedItemOpensFromACalendarDaysDetails() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("offline-edit-day-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)

        let addShiftDef = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "add_shift",
          "name": "Add shift",
          "invalidateQueries": ["records_list", "my_calendar_details"],
          "action": {
            "enabled": true,
            "operation": "custom",
            "inputs": [
              { "name": "job_id", "type": "integer", "required": true },
              { "name": "starts_at", "type": "timestamp", "required": true },
              { "name": "ends_at", "type": "timestamp", "required": true },
              { "name": "breaks", "type": "list", "required": false },
              { "name": "notes", "type": "string", "required": false }
            ],
            "offline": {
              "mode": "queue",
              "stampParam": "client_created_at",
              "creates": { "entity": "shift", "responseIdPath": "id" },
              "optimistic": [
                {
                  "targetQuery": "records_list",
                  "op": "append",
                  "matchColumn": "record_id",
                  "fields": {
                    "id": "{tempId}",
                    "record_id": "offline-shift-{tempId}",
                    "opens_record": true,
                    "day": "{starts_at|yyyy-MM-dd}",
                    "started_at": "{starts_at}",
                    "ended_at": "{ends_at}",
                    "hours": "{hours(starts_at,ends_at,breaks)}",
                    "notes": "{notes}"
                  }
                },
                {
                  "targetQuery": "my_calendar_details",
                  "op": "append",
                  "matchColumn": "record_id",
                  "fields": {
                    "id": "{tempId}",
                    "record_id": "offline-shift-{tempId}",
                    "day": "{starts_at|yyyy-MM-dd}",
                    "hours": "{hours(starts_at,ends_at,breaks)}"
                  }
                }
              ]
            }
          }
        }
        """.utf8))
        let inputs = try XCTUnwrap(addShiftDef.action?.inputs)
        runtime.mutationDefs["add_shift"] = addShiftDef
        runtime.queryDefs["records_list"] = CmsQueryDef(slug: "records_list")
        runtime.queryDefs["my_calendar_details"] = CmsQueryDef(slug: "my_calendar_details")

        let initialTyped = CmsActionForm.typedParams(inputs, values: [
            "job_id": .number(42),
            "starts_at": .string("2026-12-21T09:00:00Z"),
            "ends_at": .string("2026-12-21T17:00:00Z"),
            "breaks": .array([.object(["is_paid_break": .bool(false), "total_break_time": .number(1800)])]),
            "notes": .string("Opening shift")
        ])

        let outcome = await runtime.runMutation("add_shift", params: initialTyped)
        guard case .done = outcome else {
            XCTFail("Expected offline shift to queue cleanly")
            return
        }
        XCTAssertEqual(runtime.outbox.items.count, 1)
        let queueId = runtime.outbox.items[0].id
        let stampedAt = runtime.outbox.items[0].params["client_created_at"]
        XCTAssertNotNil(stampedAt)

        // Overlay rows for both Records and Calendar details carry _offline_queue_id.
        let overlaidDetails = runtime.outbox.applyOptimisticOverlays(
            to: "my_calendar_details",
            base: CmsQueryResult(rows: [], schema: []),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: { _ in [] }
        )
        XCTAssertEqual(overlaidDetails.rows.count, 1)
        let detailRow = overlaidDetails.rows[0]
        XCTAssertEqual(detailRow["_offline_queue_id"]?.stringValue, queueId.uuidString)
        XCTAssertEqual(detailRow["_offline_mutation"]?.stringValue, "add_shift")

        // Calendar dayDetails.canOpen must allow opening queued rows even when onlyWhen fails.
        let dayDetailsJson = try JSONDecoder().decode(CmsJSON.self, from: Data("""
        {
          "row": { "title": "{day}" },
          "rowTap": {
            "form": {
              "mutationSlug": "sample_edit_shift",
              "onlyWhen": { "column": "sample_editor", "in": ["shift"] }
            }
          }
        }
        """.utf8))
        let dayConfig = try XCTUnwrap(CmsCalendarDayDetails.Config(dayDetailsJson))
        XCTAssertTrue(dayConfig.canOpen(detailRow))
        XCTAssertFalse(dayConfig.canOpen(["id": .number(999), "day": .string("2026-12-21")]))

        // Open the queued shift via CmsRecordFormRequest.offlineQueuedItem.
        let request = try XCTUnwrap(CmsRecordFormRequest.offlineQueuedItem(from: detailRow, runtime: runtime))
        let custom = try XCTUnwrap(request.custom)
        XCTAssertEqual(request.spec.mutationSlug, "add_shift")
        XCTAssertEqual(custom.deleteLabel, "Delete")
        XCTAssertTrue(custom.editableValues)
        XCTAssertNotNil(custom.onDelete)

        // Hydrate into a form draft and confirm list + timestamp + scalar values round-trip.
        let draft = CmsActionForm.draft(custom.inputs, values: custom.values)
        XCTAssertEqual(CmsActionForm.listItems(draft["breaks"]).count, 1)
        XCTAssertEqual(draft["notes"], CmsActionForm.Draft.text("Opening shift"))

        // Save an updated shift on a new day (Dec 22, 6h, no breaks, updated note).
        let updatedTyped = CmsActionForm.typedParams(inputs, values: [
            "job_id": .number(42),
            "starts_at": .string("2026-12-22T10:00:00Z"),
            "ends_at": .string("2026-12-22T16:00:00Z"),
            "breaks": .array([]),
            "notes": .string("Moved to Tuesday")
        ])
        let saveRefusal = await custom.onSave(updatedTyped)
        XCTAssertNil(saveRefusal)
        XCTAssertEqual(runtime.outbox.items.count, 1)
        XCTAssertEqual(runtime.outbox.items[0].id, queueId)
        XCTAssertEqual(runtime.outbox.items[0].params["client_created_at"], stampedAt)

        let afterEdit = runtime.outbox.applyOptimisticOverlays(
            to: "records_list",
            base: CmsQueryResult(rows: [], schema: []),
            timeZone: TimeZone(secondsFromGMT: 0)!,
            cacheLookup: { _ in [] }
        )
        XCTAssertEqual(afterEdit.rows.count, 1)
        XCTAssertEqual(afterEdit.rows[0]["day"]?.stringValue, "2026-12-22")
        XCTAssertEqual(afterEdit.rows[0]["hours"]?.doubleValue, 6.0)
        XCTAssertEqual(afterEdit.rows[0]["notes"]?.stringValue, "Moved to Tuesday")

        // Delete the queued offline shift via onDelete.
        let deleteRefusal = await custom.onDelete?([:])
        XCTAssertNil(deleteRefusal)
        XCTAssertTrue(runtime.outbox.items.isEmpty)

        // A stale editor opened before sync/delete refuses gracefully.
        let staleSaveRefusal = await custom.onSave(updatedTyped)
        XCTAssertNotNil(staleSaveRefusal)
    }

    func testPersistedShiftsAndOptionListRolesSurviveInvalidateAndColdOfflineRelaunch() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("offline-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshots = CmsQuerySnapshotCache(directory: tempDir)
        let scope = "offline-relaunch-scope-\(UUID().uuidString)"
        let launch1 = try await CmsLaunchSession.start(origin: "https://offline-test.invalid", cacheScopeKey: scope, snapshots: snapshots)

        let connectivity1 = CmsConnectivityMonitor(startMonitoring: false)
        var config1 = CmsClientConfig(getToken: { nil }, baseUrl: "https://offline-test.invalid", origin: "https://offline-test.invalid")
        config1.launchSession = launch1
        let runtime1 = CmsRuntime(cmsId: "cms_offline_test", client: CmsClient(config: config1), connectivity: connectivity1, outboxDirectory: tempDir)

        runtime1.queryDefs = [
            "my_shifts": CmsQueryDef(slug: "my_shifts", cache: CmsQueryCachePolicy(staleTimeMs: 300_000, persist: "device", persistMaxAgeMs: 2_592_000_000)),
            "my_jobs_pay": CmsQueryDef(slug: "my_jobs_pay", cache: CmsQueryCachePolicy(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 2_592_000_000)),
            "my_roles": CmsQueryDef(slug: "my_roles", cache: CmsQueryCachePolicy(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 2_592_000_000)),
            "shift_role_options": CmsQueryDef(slug: "shift_role_options", cache: CmsQueryCachePolicy(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 2_592_000_000)),
        ]
        let rolesView = try JSONDecoder().decode(CmsViewDef.self, from: Data("""
        { "slug": "job_roles_all", "base": "my_jobs_pay", "key": "id", "sources": [{ "alias": "job_role", "query": "my_roles" }] }
        """.utf8))
        runtime1.viewDefs = ["job_roles_all": rolesView]
        let expandedRoles = CmsQueryResult(rows: [
            ["id": .string("1:r1"), "job_id": .number(1), "name": .string("Cafe"), "role_name": .string("Barista")],
            ["id": .string("1:r2"), "job_id": .number(1), "name": .string("Cafe"), "role_name": .string("Supervisor")],
        ], schema: [])
        runtime1.queryExecutor = { _, slug, _ in
            if slug == "my_shifts" {
                return CmsQueryResult(rows: [["id": .number(42), "title": .string("Late shift")]], schema: [])
            }
            if slug == "shift_role_options" {
                return expandedRoles
            }
            return CmsQueryResult(rows: [], schema: [])
        }

        runtime1.viewExecutor = { _, slug, _ in
            let rows = slug == "job_roles_all" ? expandedRoles.rows : []
            return AsyncThrowingStream { continuation in
                continuation.yield(.object(["ok": .bool(true), "rows": .array(rows.map(CmsJSON.object))]))
                continuation.finish()
            }
        }

        // Load online through startViewRun (proving pre-joined whole-JSON views actually persist
        // to disk rather than tripping a false source failure!), then invalidate and flush.
        runtime1.ensureLoaded("my_shifts")
        runtime1.ensureLoaded("job_roles_all")
        runtime1.ensureOptionList("shift_role_options", params: ["job_id": .number(1)])
        try await Task.sleep(nanoseconds: 150_000_000)
        guard case .ok(let liveViewRoles) = runtime1.state(for: "job_roles_all") else {
            return XCTFail("Expected live job_roles_all view rows")
        }
        XCTAssertEqual(liveViewRoles.rows.count, 2)
        XCTAssertEqual(runtime1.viewSourceStatus("job_roles_all", row: liveViewRoles.rows[0], alias: "job_role"), .ready)
        await snapshots.flush()
        runtime1.invalidate("my_shifts")
        try await Task.sleep(nanoseconds: 100_000_000)
        await snapshots.flush()

        // Simulate app kill + cold relaunch while offline (even before NWPathMonitor reports unsatisfied).
        let launch2 = try await CmsLaunchSession.start(origin: "https://offline-test.invalid", cacheScopeKey: scope, snapshots: snapshots)
        let connectivity2 = CmsConnectivityMonitor(startMonitoring: false)
        // Intentionally leave connectivity2.isOnline == true to test cold-boot race before NWPathMonitor fires!
        var config2 = CmsClientConfig(getToken: { nil }, baseUrl: "https://offline-test.invalid", origin: "https://offline-test.invalid")
        config2.launchSession = launch2
        let runtime2 = CmsRuntime(cmsId: "cms_offline_test", client: CmsClient(config: config2), connectivity: connectivity2, outboxDirectory: tempDir)
        runtime2.queryDefs = runtime1.queryDefs
        runtime2.viewDefs = runtime1.viewDefs
        runtime2.queryExecutor = { _, _, _ in throw URLError(.notConnectedToInternet) }
        runtime2.viewExecutor = { _, _, _ in
            AsyncThrowingStream { continuation in
                continuation.finish(throwing: URLError(.notConnectedToInternet))
            }
        }

        runtime2.ensureLoaded("my_shifts")
        runtime2.ensureLoaded("job_roles_all")
        runtime2.ensureOptionList("shift_role_options", params: ["job_id": .number(1)])
        try await Task.sleep(nanoseconds: 250_000_000)

        guard case .ok(let shifts) = runtime2.state(for: "my_shifts") else {
            return XCTFail("Expected persisted shifts to load after offline relaunch")
        }
        XCTAssertEqual(shifts.rows.first?["title"], .string("Late shift"))

        guard case .ok(let viewRoles) = runtime2.state(for: "job_roles_all") else {
            return XCTFail("Expected persisted job_roles_all view (zero-param Add Shift picker) to load after offline relaunch")
        }
        XCTAssertEqual(viewRoles.rows.count, 2)
        XCTAssertEqual(viewRoles.rows.last?["role_name"], .string("Supervisor"))

        guard case .ok(let optRoles) = runtime2.optionList("shift_role_options", params: ["job_id": .number(1)]) else {
            return XCTFail("Expected persisted shift_role_options (parameterized role picker) to load after offline relaunch")
        }
        XCTAssertEqual(optRoles.rows.count, 2)
    }

    func testPrejoinedViewOfflinePartialFallbackDoesNotPoisonCacheAndUpgradesOnReconnect() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("view-partial-ios-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshots = CmsQuerySnapshotCache(directory: tempDir)
        let scope = "partial-view-scope-\(UUID().uuidString)"
        let launch = try await CmsLaunchSession.start(origin: "https://offline-test.invalid", cacheScopeKey: scope, snapshots: snapshots)

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        var config = CmsClientConfig(getToken: { nil }, baseUrl: "https://offline-test.invalid", origin: "https://offline-test.invalid")
        config.launchSession = launch
        let runtime = CmsRuntime(cmsId: "cms_offline_test", client: CmsClient(config: config), connectivity: connectivity, outboxDirectory: tempDir)

        runtime.queryDefs = [
            "my_jobs_pay": CmsQueryDef(slug: "my_jobs_pay", cache: CmsQueryCachePolicy(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 604_800_000)),
            "my_roles": CmsQueryDef(slug: "my_roles", cache: CmsQueryCachePolicy(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 604_800_000)),
        ]
        let rolesView = try JSONDecoder().decode(CmsViewDef.self, from: Data("""
        { "slug": "job_roles_all", "base": "my_jobs_pay", "key": "id", "sources": [{ "alias": "job_role", "query": "my_roles" }] }
        """.utf8))
        runtime.viewDefs = ["job_roles_all": rolesView]

        var returnPartial = true
        runtime.viewExecutor = { _, _, _ in
            let payload: CmsJSON = returnPartial
                ? .object([
                    "ok": .bool(true),
                    "partial": .bool(true),
                    "rows": .array([.object(["id": .string("workplace-21"), "job_id": .number(21), "name": .string("Corner Shop")])])
                ])
                : .object([
                    "ok": .bool(true),
                    "rows": .array([
                        .object(["id": .string("workplace-21:r1"), "job_id": .number(21), "name": .string("Corner Shop"), "role_name": .string("Accountant")]),
                        .object(["id": .string("workplace-21:r2"), "job_id": .number(21), "name": .string("Corner Shop"), "role_name": .string("Supervisor")])
                    ])
                ])
            return AsyncThrowingStream { continuation in
                continuation.yield(payload)
                continuation.finish()
            }
        }

        // 1. Cold open offline with no disk cache: partial jobs-only fallback renders,
        //    but must NOT be persisted to disk.
        connectivity.setTestingOverride(false)
        runtime.ensureLoaded("job_roles_all")
        try await Task.sleep(nanoseconds: 120_000_000)
        await snapshots.flush()
        guard case .ok(let degraded) = runtime.state(for: "job_roles_all") else {
            return XCTFail("Expected partial fallback rows to render offline")
        }
        XCTAssertEqual(degraded.rows.count, 1)
        let persistedAfterPartial = await snapshots.loadPersisted(launch.id, cmsId: "cms_offline_test", querySlug: "job_roles_all", hash: "", maxAge: 86_400, allowExpired: true)
        XCTAssertNil(persistedAfterPartial, "Partial degraded fallback must never be saved to disk")

        // 2. Connectivity returns -> handleReconnect automatically upgrades partial view
        //    to full expanded roles AND saves them to disk.
        returnPartial = false
        connectivity.setTestingOverride(true)
        try await Task.sleep(nanoseconds: 180_000_000)
        await snapshots.flush()
        guard case .ok(let upgraded) = runtime.state(for: "job_roles_all") else {
            return XCTFail("Expected upgraded role rows after reconnect")
        }
        XCTAssertEqual(upgraded.rows.count, 2)
        XCTAssertEqual(upgraded.rows[0]["role_name"], .string("Accountant"))
        let persistedComplete = await snapshots.loadPersisted(launch.id, cmsId: "cms_offline_test", querySlug: "job_roles_all", hash: "", maxAge: 86_400, allowExpired: true)
        XCTAssertEqual(persistedComplete?.rows.count, 2)

        // 3. A subsequent partial offline refresh must NOT overwrite the complete rows
        //    in memory OR on disk.
        returnPartial = true
        runtime.invalidate("job_roles_all")
        try await Task.sleep(nanoseconds: 120_000_000)
        await snapshots.flush()
        guard case .ok(let preserved) = runtime.state(for: "job_roles_all") else {
            return XCTFail("Expected complete role rows to survive a partial refresh")
        }
        XCTAssertEqual(preserved.rows.count, 2)
        let persistedStillComplete = await snapshots.loadPersisted(launch.id, cmsId: "cms_offline_test", querySlug: "job_roles_all", hash: "", maxAge: 86_400, allowExpired: true)
        XCTAssertEqual(persistedStillComplete?.rows.count, 2)
    }

    func testPreSendNetworkErrorDoesNotLockOperationRunnerAndAutoRetriesOnReconnect() async throws {
        // Strictly pre-send errors never reached the server.
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.notConnectedToInternet)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.cannotFindHost)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.dnsLookupFailed)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.cannotConnectToHost)))
        XCTAssertTrue(CmsOfflineError.isPreSendNetworkError(URLError(.dataNotAllowed)))
        // Mid-flight drops MUST NOT be treated as pre-send (server may have committed).
        XCTAssertFalse(CmsOfflineError.isPreSendNetworkError(URLError(.timedOut)))
        XCTAssertFalse(CmsOfflineError.isPreSendNetworkError(URLError(.networkConnectionLost)))

        // 1. Verify CmsOperationSteps releases the write lock on pre-send errors so the
        // very next retry succeeds without throwing Failure.uncertain or Failure.blocked,
        // while a mid-flight timeout still locks and throws Failure.uncertain.
        var sendAttempts = 0
        let host = CmsApiOperationRunner.Host(origin: "test") { _ in
            sendAttempts += 1
            if sendAttempts == 1 { throw URLError(.cannotFindHost) }
            if sendAttempts == 2 { return ["ok": .bool(true)] }
            throw URLError(.timedOut)
        }
        let planJson = try JSONDecoder().decode(CmsJSON.self, from: Data("""
        {
          "schemaVersion": 1,
          "slug": "write_shift",
          "kind": "write",
          "inputs": [{ "name": "id", "type": "integer", "required": true }],
          "allowedOrigins": ["test"],
          "conflictLock": { "scope": "edit", "partition": "shifts", "exactKey": { "ref": "$input.id" } },
          "steps": [
            { "id": "create", "kind": "http", "method": "POST", "originId": "test", "path": "/api/v1/shifts.json", "body": { "id": { "ref": "$input.id" } }, "successPath": "ok" }
          ],
          "output": true
        }
        """.utf8))
        var config = CmsClientConfig(getToken: { nil })
        config.operationHost = host
        let opRuntime = CmsRuntime(cmsId: "cms_op_presend", client: CmsClient(config: config))
        try opRuntime.bindOperations([planJson], sessions: nil, functions: nil)
        let runner = try XCTUnwrap(opRuntime.operationRunner)

        do {
            _ = try await runner.run("write_shift", inputs: ["id": .number(42)], writing: true)
            XCTFail("Expected pre-send URLError(.cannotFindHost)")
        } catch let urlErr as URLError {
            XCTAssertEqual(urlErr.code, .cannotFindHost)
        }
        // Retry immediately succeeds (proving the write lock was NOT left stuck!).
        let retried = try await runner.run("write_shift", inputs: ["id": .number(42)], writing: true)
        XCTAssertEqual(retried, .bool(true))
        XCTAssertEqual(sendAttempts, 2)

        // Mid-flight timeout STILL throws Failure.uncertain and locks the write scope.
        do {
            _ = try await runner.run("write_shift", inputs: ["id": .number(42)], writing: true)
            XCTFail("Expected Failure.uncertain on mid-flight timeout")
        } catch {
            XCTAssertEqual(error as? CmsApiOperationRunner.Failure, .uncertain)
        }
        do {
            _ = try await runner.run("write_shift", inputs: ["id": .number(42)], writing: true)
            XCTFail("Expected Failure.blocked after uncertain timeout")
        } catch {
            XCTAssertEqual(error as? CmsApiOperationRunner.Failure, .blocked)
        }

        // 2. Verify CmsRuntime automatically retries after a transient DNS failure on reconnect.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("retry-ios-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(false)
        let runtime = makeTestRuntime(connectivity: connectivity, outboxDir: tempDir)
        runtime.outboxTransientRetryDelaysNs = [20_000_000, 40_000_000]

        runtime.mutationDefs["add_shift"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "add_shift",
          "name": "Add shift",
          "action": {
            "enabled": true,
            "offline": { "mode": "queue", "creates": { "entity": "shift", "responseIdPath": "id" } }
          }
        }
        """.utf8))

        var mutAttempts = 0
        runtime.mutationExecutor = { _, _ in
            mutAttempts += 1
            if mutAttempts == 1 {
                throw URLError(.cannotFindHost)
            }
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["id": .number(77)]))
        }

        _ = await runtime.runMutation("add_shift", params: ["job_id": .number(1)])
        XCTAssertEqual(runtime.outbox.items.count, 1)

        connectivity.setTestingOverride(true)
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(mutAttempts, 2)
        XCTAssertTrue(runtime.outbox.items.isEmpty)
        XCTAssertEqual(runtime.outbox.unresolvedErrorCount, 0)
    }

    func testPersistedViewClearsInMemoryAndDiskWhenServerAuthoritativelyReturnsEmpty() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("view-empty-ios-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let snapshots = CmsQuerySnapshotCache(directory: tempDir)
        let sites = CmsSiteCache(directory: tempDir)
        let session = try await CmsLaunchSession.start(origin: "https://example.invalid", cacheScopeKey: "user-1", sites: sites, snapshots: snapshots)

        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(true)
        var config = CmsClientConfig(getToken: { nil })
        config.launchSession = session
        let runtime = CmsRuntime(cmsId: "cms_view_empty", client: CmsClient(config: config), connectivity: connectivity, outboxDirectory: tempDir)

        let baseDef = try JSONDecoder().decode(CmsQueryDef.self, from: Data("""
        { "slug": "current_shift", "cache": { "staleTimeMs": 15000, "persist": "device", "persistMaxAgeMs": 604800000 } }
        """.utf8))
        let viewDef = try JSONDecoder().decode(CmsViewDef.self, from: Data("""
        { "slug": "running_shift", "base": "current_shift", "key": "id", "sources": [] }
        """.utf8))
        runtime.queryDefs["current_shift"] = baseDef
        runtime.viewDefs["running_shift"] = viewDef

        var reply: CmsJSON = .object([
            "ok": .bool(true),
            "rows": .array([.object(["id": .number(42), "state": .string("Ended"), "worked_time": .string("3 mins")])])
        ])
        runtime.viewExecutor = { _, _, _ in
            let current = reply
            return AsyncThrowingStream { continuation in
                continuation.yield(current)
                continuation.finish()
            }
        }

        // 1. Load an active/ended shift and persist it to disk.
        runtime.ensureLoaded("running_shift")
        try await Task.sleep(nanoseconds: 120_000_000)
        await snapshots.flush()
        guard case .ok(let initial) = runtime.state(for: "running_shift") else {
            return XCTFail("Expected initial running_shift row")
        }
        XCTAssertEqual(initial.rows.count, 1)

        // 2. Partial/degraded response keeps complete rows intact.
        reply = .object(["ok": .bool(true), "partial": .bool(true), "rows": .array([])])
        runtime.invalidate("running_shift")
        try await Task.sleep(nanoseconds: 120_000_000)
        guard case .ok(let afterPartial) = runtime.state(for: "running_shift") else {
            return XCTFail("Expected complete rows preserved on partial response")
        }
        XCTAssertEqual(afterPartial.rows.count, 1)

        // 3. Clean authoritative empty response clears both in-memory state and disk cache.
        reply = .object(["ok": .bool(true), "rows": .array([])])
        runtime.invalidate("running_shift")
        try await Task.sleep(nanoseconds: 120_000_000)
        await snapshots.flush()
        guard case .ok(let cleared) = runtime.state(for: "running_shift") else {
            return XCTFail("Expected cleared empty running_shift")
        }
        XCTAssertTrue(cleared.rows.isEmpty)

        // 4. Cold-boot offline into a fresh runtime MUST see [] from disk, never resurrecting "3 mins".
        connectivity.setTestingOverride(false)
        let relaunched = CmsRuntime(cmsId: "cms_view_empty", client: CmsClient(config: config), connectivity: connectivity, outboxDirectory: tempDir)
        relaunched.queryDefs["current_shift"] = baseDef
        relaunched.viewDefs["running_shift"] = viewDef
        relaunched.viewExecutor = { _, _, _ in
            AsyncThrowingStream { continuation in
                continuation.finish(throwing: URLError(.notConnectedToInternet))
            }
        }
        relaunched.ensureLoaded("running_shift")
        try await Task.sleep(nanoseconds: 120_000_000)
        guard case .ok(let offlineReload) = relaunched.state(for: "running_shift") else {
            return XCTFail("Expected persisted empty snapshot offline")
        }
        XCTAssertTrue(offlineReload.rows.isEmpty)
        try await session.close()
    }
}
