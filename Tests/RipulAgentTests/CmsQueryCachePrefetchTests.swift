import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulRepoNavigator

@MainActor
final class CmsQueryCachePrefetchTests: XCTestCase {
    private func makeRuntime() -> CmsRuntime {
        let client = CmsClient(config: CmsClientConfig(getToken: { "test-token" }))
        let runtime = CmsRuntime(cmsId: "cms_test", client: client)
        runtime.prefetchIdleDelayMs = 0
        return runtime
    }

    private func paramText(_ params: [String: CmsJSON]?, _ key: String) -> String {
        guard let raw = params?[key] else { return "" }
        if let wrapped = raw.objectValue?["value"] { return wrapped.displayString }
        return raw.displayString
    }

    private func waitUntil(
        timeout: TimeInterval = 2.0,
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testMultiKeyCacheServesRevisitedEntitySynchronouslyWithoutRefetch() async {
        let runtime = makeRuntime()
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        runtime.cacheClock = { now }

        runtime.queryDefs = [
            "jobs": CmsQueryDef(slug: "jobs", sql: "SELECT id FROM jobs", cache: .init(staleTimeMs: 120_000)),
            "job_hub": CmsQueryDef(
                slug: "job_hub",
                sql: "SELECT * FROM job_hub WHERE id = @id",
                paramSources: ["id": CmsQueryParamSource(sourceQuerySlug: "jobs", column: "id")],
                cache: .init(staleTimeMs: 120_000)
            ),
        ]

        var calls: [String] = []
        runtime.queryExecutor = { _, slug, params in
            let id = self.paramText(params, "id")
            calls.append("\(slug):\(id)")
            return CmsQueryResult(
                rows: [["id": .string(id), "title": .string("Job \(id)")]],
                schema: []
            )
        }

        // Load Job A
        runtime.setSelectedRows("jobs", rows: [["id": .string("A")]])
        runtime.ensureLoaded("job_hub")
        await waitUntil {
            if case .ok(let res) = runtime.state(for: "job_hub") { return res.rows.first?["id"] == .string("A") }
            return false
        }
        XCTAssertEqual(calls, ["job_hub:A"])

        // Switch to Job B (0ms debounce for single-row navigation!)
        runtime.setSelectedRows("jobs", rows: [["id": .string("B")]])
        await waitUntil {
            if case .ok(let res) = runtime.state(for: "job_hub") { return res.rows.first?["id"] == .string("B") }
            return false
        }
        XCTAssertEqual(calls, ["job_hub:A", "job_hub:B"])

        // Switch back to Job A within staleTimeMs -> synchronous frame-0 hit, 0 network calls!
        now = now.addingTimeInterval(30)
        runtime.setSelectedRows("jobs", rows: [["id": .string("A")]])
        guard case .ok(let instant) = runtime.state(for: "job_hub") else {
            return XCTFail("Expected synchronous cache hit for Job A, got \(runtime.state(for: "job_hub"))")
        }
        XCTAssertEqual(instant.rows.first?["title"], .string("Job A"))
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(calls, ["job_hub:A", "job_hub:B"])
    }

    func testStaleWhileRevalidateKeepsRowsVisibleAndSkipsRedrawWhenUnchanged() async {
        let runtime = makeRuntime()
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        runtime.cacheClock = { now }

        runtime.queryDefs = [
            "money_summary": CmsQueryDef(
                slug: "money_summary",
                sql: "SELECT 1",
                cache: .init(staleTimeMs: 60_000)
            ),
        ]

        var callCount = 0
        var amount = "100.00"
        runtime.queryExecutor = { _, _, _ in
            callCount += 1
            return CmsQueryResult(rows: [["free_money": .string(amount)]], schema: [])
        }

        runtime.ensureLoaded("money_summary")
        await waitUntil { callCount == 1 }
        let versionAfterFirst = runtime.queryVersion(for: "money_summary")

        // Advance past staleTimeMs and revisit — cached row stays visible (never .loading),
        // revalidates silently, and does NOT bump queryVersion when rows are identical!
        now = now.addingTimeInterval(120)
        runtime.ensureLoaded("money_summary")
        guard case .ok(let immediate) = runtime.state(for: "money_summary") else {
            return XCTFail("Expected warm SWR rows to remain visible during revalidation")
        }
        XCTAssertEqual(immediate.rows.first?["free_money"], .string("100.00"))
        await waitUntil { callCount == 2 }
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(runtime.queryVersion(for: "money_summary"), versionAfterFirst, "Identical revalidation should not trigger redraw")

        // Advance past staleTimeMs again with changed server data -> version bumps & updates!
        now = now.addingTimeInterval(120)
        amount = "250.00"
        runtime.ensureLoaded("money_summary")
        await waitUntil {
            if case .ok(let r) = runtime.state(for: "money_summary") {
                return r.rows.first?["free_money"] == .string("250.00")
            }
            return false
        }
        XCTAssertEqual(callCount, 3)
        XCTAssertGreaterThan(runtime.queryVersion(for: "money_summary"), versionAfterFirst)
    }

    func testParentRowsPrefetchWarmsAllChildrenAndRespectsMaxItemsCap() async {
        let runtime = makeRuntime()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        runtime.cacheClock = { now }

        runtime.queryDefs = [
            "my_job_totals": CmsQueryDef(slug: "my_job_totals", sql: "SELECT id FROM jobs", cache: .init(staleTimeMs: 180_000)),
            "job_hub": CmsQueryDef(
                slug: "job_hub",
                sql: "SELECT * FROM job_hub WHERE id = @id",
                paramSources: ["id": CmsQueryParamSource(sourceQuerySlug: "my_job_totals", column: "id")],
                cache: .init(staleTimeMs: 180_000),
                prefetch: .init(mode: "parent-rows", maxItems: 5, concurrency: 2)
            ),
            "too_many_children": CmsQueryDef(
                slug: "too_many_children",
                sql: "SELECT * FROM x WHERE id = @id",
                paramSources: ["id": CmsQueryParamSource(sourceQuerySlug: "my_job_totals", column: "id")],
                cache: .init(staleTimeMs: 180_000),
                prefetch: .init(mode: "parent-rows", maxItems: 2, concurrency: 2)
            ),
        ]

        var fetchedHubs = Set<String>()
        var capViolated = false
        runtime.queryExecutor = { _, slug, params in
            if slug == "my_job_totals" {
                return CmsQueryResult(
                    rows: [
                        ["id": .string("101"), "name": .string("Corner Shop")],
                        ["id": .string("102"), "name": .string("Costa")],
                        ["id": .string("103"), "name": .string("Asda")],
                    ],
                    schema: []
                )
            }
            if slug == "too_many_children" {
                capViolated = true
            }
            let id = self.paramText(params, "id")
            fetchedHubs.insert(id)
            return CmsQueryResult(rows: [["id": .string(id), "name": .string("Hub \(id)")]], schema: [])
        }

        runtime.ensureLoaded("my_job_totals")
        await waitUntil { fetchedHubs == ["101", "102", "103"] }
        XCTAssertFalse(capViolated, "3 parent rows exceeds maxItems: 2, so too_many_children must not prefetch")

        // Select job 103 — even BEFORE calling ensureLoaded("job_hub"), state(for:) is already .ok!
        runtime.setSelectedRows("my_job_totals", rows: [["id": .string("103")]])
        guard case .ok(let frame0) = runtime.state(for: "job_hub") else {
            return XCTFail("Expected frame-0 prefetched hit for job 103")
        }
        XCTAssertEqual(frame0.rows.first?["name"], .string("Hub 103"))

        // Calling ensureLoaded promotes cleanly with zero extra network requests.
        var extraCalls = 0
        runtime.queryExecutor = { _, _, _ in
            extraCalls += 1
            return CmsQueryResult(rows: [], schema: [])
        }
        runtime.ensureLoaded("job_hub")
        try? await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertEqual(extraCalls, 0)
    }

    func testOnBootPrefetchChainsIntoParentRowsAndInvalidationDiscardsStalePrefetch() async {
        let runtime = makeRuntime()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        runtime.cacheClock = { now }

        runtime.queryDefs = [
            "home_records": CmsQueryDef(slug: "home_records", sql: "SELECT 1"),
            "my_job_totals": CmsQueryDef(
                slug: "my_job_totals",
                sql: "SELECT id FROM jobs",
                cache: .init(staleTimeMs: 180_000),
                prefetch: .init(mode: "on-boot", concurrency: 2)
            ),
            "job_hub": CmsQueryDef(
                slug: "job_hub",
                sql: "SELECT * FROM job_hub WHERE id = @id",
                paramSources: ["id": CmsQueryParamSource(sourceQuerySlug: "my_job_totals", column: "id")],
                cache: .init(staleTimeMs: 180_000),
                prefetch: .init(mode: "parent-rows", maxItems: 8, concurrency: 2)
            ),
        ]

        var generation = 1
        var hubCalls = 0
        runtime.queryExecutor = { _, slug, params in
            if slug == "home_records" {
                return CmsQueryResult(rows: [["ok": .bool(true)]], schema: [])
            }
            if slug == "my_job_totals" {
                return CmsQueryResult(rows: [["id": .string("55")]], schema: [])
            }
            if slug == "job_hub" {
                hubCalls += 1
                let id = self.paramText(params, "id")
                let g = generation
                return CmsQueryResult(rows: [["id": .string(id), "rev": .number(Double(g))]], schema: [])
            }
            return CmsQueryResult(rows: [], schema: [])
        }

        // Loading Home triggers on-boot prefetch of my_job_totals -> chains to job_hub(55)!
        runtime.ensureLoaded("home_records")
        await waitUntil { hubCalls == 1 }

        runtime.setSelectedRows("my_job_totals", rows: [["id": .string("55")]])
        runtime.ensureLoaded("job_hub")
        guard case .ok(let warm) = runtime.state(for: "job_hub") else {
            return XCTFail("Expected chained on-boot -> parent-rows cache hit")
        }
        XCTAssertEqual(warm.rows.first?["rev"], .number(1))

        // Invalidate after a mutation -> busts cache, keeps warm row visible while refetching,
        // and updates cleanly to rev 2!
        generation = 2
        runtime.invalidate("job_hub")
        if case .ok(let stillVisible) = runtime.state(for: "job_hub") {
            XCTAssertEqual(stillVisible.rows.first?["rev"], .number(1))
        } else {
            XCTFail("invalidate() on an active query must not flash blank .loading")
        }
        await waitUntil {
            if case .ok(let updated) = runtime.state(for: "job_hub") {
                return updated.rows.first?["rev"] == .number(2)
            }
            return false
        }
        XCTAssertEqual(hubCalls, 2)

        // Pull-to-refresh busts all caches & fetches rev 3
        generation = 3
        runtime.refreshLoadedQueries()
        await waitUntil {
            if case .ok(let refreshed) = runtime.state(for: "job_hub") {
                return refreshed.rows.first?["rev"] == .number(3)
            }
            return false
        }
        XCTAssertEqual(hubCalls, 3)
    }

    func testQueryDefCodableRoundTripsCacheAndPrefetch() throws {
        let json = """
        {
          "slug": "my_calendar",
          "sql": "SELECT @from, @to",
          "paramSources": {
            "from": { "parameter": { "id": "range", "kind": "datePredicate", "projection": "range", "toParam": "to" }, "debounceMs": 0 }
          },
          "cache": { "staleTimeMs": 300000 },
          "prefetch": { "mode": "adjacent-periods", "before": 2, "after": 1, "onBoot": true, "defaultPeriod": "thisMonth", "concurrency": 2 }
        }
        """
        let decoded = try JSONDecoder().decode(CmsQueryDef.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.cache?.staleTimeMs, 300_000)
        XCTAssertEqual(decoded.prefetch?.mode, "adjacent-periods")
        XCTAssertEqual(decoded.prefetch?.before, 2)
        XCTAssertEqual(decoded.prefetch?.after, 1)
        XCTAssertEqual(decoded.prefetch?.onBoot, true)
        XCTAssertEqual(decoded.prefetch?.defaultPeriod, "thisMonth")
        XCTAssertEqual(decoded.prefetch?.concurrency, 2)
    }

    func testDatePredicateShiftRangeHandlesPeriodsAndRejectsSentinels() {
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2026-12-01", to: "2027-01-01", step: -1),
            CmsDateBounds(from: "2026-11-01", to: "2026-12-01")
        )
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2026-12-01", to: "2027-01-01", step: 1),
            CmsDateBounds(from: "2027-01-01", to: "2027-02-01")
        )
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2024-03-01", to: "2024-04-01", step: -1),
            CmsDateBounds(from: "2024-02-01", to: "2024-03-01")
        )
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2026-10-01", to: "2027-01-01", step: 1),
            CmsDateBounds(from: "2027-01-01", to: "2027-04-01")
        )
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2026-01-01", to: "2027-01-01", step: -1),
            CmsDateBounds(from: "2025-01-01", to: "2026-01-01")
        )
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2026-12-14", to: "2026-12-21", step: -1),
            CmsDateBounds(from: "2026-12-07", to: "2026-12-14")
        )
        XCTAssertEqual(
            CmsDatePredicate.shiftRange(from: "2026-12-20", to: "2026-12-21", step: 1),
            CmsDateBounds(from: "2026-12-21", to: "2026-12-22")
        )
        XCTAssertNil(CmsDatePredicate.shiftRange(from: CmsDatePredicate.dateMin, to: "2026-12-01", step: -1))
        XCTAssertNil(CmsDatePredicate.shiftRange(from: "2026-12-01", to: CmsDatePredicate.dateMax, step: 1))
        XCTAssertNil(CmsDatePredicate.shiftRange(from: "2026-12-01", to: "2027-01-01", step: 0))
    }

    func testAdjacentPeriodsPrefetchesNeighborsRollsOnCacheHitAndExposesAdjacentCachedRows() async {
        let runtime = makeRuntime()
        runtime.queryDefs = [
            "my_calendar": CmsQueryDef(
                slug: "my_calendar",
                sql: "SELECT * FROM cal WHERE day >= @from AND day < @to AND (@jobs IS NULL OR job = @jobs)",
                paramSources: [
                    "from": CmsQueryParamSource(
                        debounceMs: 0,
                        parameter: .init(id: "range", kind: "datePredicate", projection: "range", toParam: "to")
                    ),
                    "jobs": CmsQueryParamSource(sourceQuerySlug: "job_filter", column: "value", debounceMs: 0, optional: true),
                ],
                cache: .init(staleTimeMs: 300_000),
                prefetch: .init(mode: "adjacent-periods", concurrency: 2, before: 1, after: 1)
            ),
        ]

        var calls: [String] = []
        runtime.queryExecutor = { _, slug, params in
            let from = self.paramText(params, "from")
            let jobs = self.paramText(params, "jobs")
            calls.append("\(slug):\(from):\(jobs)")
            let ym = String(from.prefix(7))
            return CmsQueryResult(rows: [["day": .string("\(ym)-15")]], schema: [])
        }

        runtime.setSelectedRows("job_filter", rows: [["value": .string("42")]])
        runtime.setParameter("range", value: .object([
            "operator": .string("between"),
            "start": .string("2026-12-01"),
            "end": .string("2026-12-31"),
        ]))
        runtime.ensureLoaded("my_calendar")

        // December + Nov (-1) + Jan (+1) run; no recursive cascade beyond +-1.
        await waitUntil { calls.count >= 3 }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(calls.count, 3)
        XCTAssertTrue(calls.contains("my_calendar:2026-12-01:42"))
        XCTAssertTrue(calls.contains("my_calendar:2026-11-01:42"))
        XCTAssertTrue(calls.contains("my_calendar:2027-01-01:42"))

        // Calendar pager cache-peek sees Nov & Jan rows without any network fetch.
        let adjForDec = runtime.adjacentCachedRows(for: "my_calendar").compactMap { $0["day"]?.stringValue }.sorted()
        XCTAssertEqual(adjForDec, ["2026-11-15", "2027-01-15"])

        // Swipe to November -> instant synchronous frame-0 cache hit, AND rolls forward to prefetch October!
        runtime.setParameter("range", value: .object([
            "operator": .string("between"),
            "start": .string("2026-11-01"),
            "end": .string("2026-11-30"),
        ]))
        guard case .ok(let nov) = runtime.state(for: "my_calendar") else {
            return XCTFail("Expected synchronous cache hit on November transition")
        }
        XCTAssertEqual(nov.rows.first?["day"], .string("2026-11-15"))

        await waitUntil { calls.count >= 4 }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(calls.count, 4)
        XCTAssertTrue(calls.contains("my_calendar:2026-10-01:42"))
        let adjForNov = runtime.adjacentCachedRows(for: "my_calendar").compactMap { $0["day"]?.stringValue }.sorted()
        XCTAssertEqual(adjForNov, ["2026-10-15", "2026-12-15"])
    }

    func testAdjacentPeriodsOnBootWarmsDefaultPeriodAndChainsOneHop() async {
        let runtime = makeRuntime()
        runtime.queryDefs = [
            "home_cards": CmsQueryDef(slug: "home_cards", sql: "SELECT 1"),
            "my_calendar": CmsQueryDef(
                slug: "my_calendar",
                sql: "SELECT * FROM cal WHERE day >= @from AND day < @to AND (@jobs IS NULL OR job = @jobs)",
                paramSources: [
                    "from": CmsQueryParamSource(
                        debounceMs: 0,
                        optional: true,
                        parameter: .init(id: "range", kind: "datePredicate", projection: "range", toParam: "to")
                    ),
                    "jobs": CmsQueryParamSource(sourceQuerySlug: "job_filter", column: "value", debounceMs: 0, optional: true),
                ],
                cache: .init(staleTimeMs: 300_000),
                prefetch: .init(mode: "adjacent-periods", concurrency: 2, before: 1, after: 1, onBoot: true, defaultPeriod: "thisMonth")
            ),
        ]

        var calendarMonths: [String] = []
        runtime.queryExecutor = { _, slug, params in
            if slug == "my_calendar" {
                calendarMonths.append(self.paramText(params, "from"))
            }
            return CmsQueryResult(rows: [["ok": .bool(true)]], schema: [])
        }

        runtime.ensureLoaded("home_cards")
        await waitUntil { calendarMonths.count >= 3 }
        try? await Task.sleep(nanoseconds: 50_000_000)
        // Current month + prev + next = exactly 3 calls (no infinite recursion).
        XCTAssertEqual(calendarMonths.count, 3)
        let sorted = calendarMonths.sorted()
        XCTAssertLessThan(sorted[0], sorted[1])
        XCTAssertLessThan(sorted[1], sorted[2])
    }

    private func makeRuntime(session: CmsLaunchSession) -> CmsRuntime {
        var config = CmsClientConfig(getToken: { "test-token" })
        config.launchSession = session
        let runtime = CmsRuntime(cmsId: "cms_site", client: CmsClient(config: config))
        runtime.prefetchIdleDelayMs = 0
        return runtime
    }

    func testQueryDefCodableAndSiteCacheProjectRoundTripPersist() throws {
        let json = """
        {
          "slug": "my_jobs",
          "sql": "SELECT id, name FROM jobs",
          "cache": { "staleTimeMs": 180000, "persist": "device", "persistMaxAgeMs": 604800000 }
        }
        """
        let decoded = try JSONDecoder().decode(CmsQueryDef.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.cache?.staleTimeMs, 180_000)
        XCTAssertEqual(decoded.cache?.persist, "device")
        XCTAssertEqual(decoded.cache?.persistMaxAgeMs, 604_800_000)

        let id = "cms_persist_proj"
        let rawSite: [String: Any] = [
            "cmsDefinitionId": id,
            "cms": [
                "pages": [] as [[String: Any]],
                "queries": [
                    [
                        "slug": "my_jobs",
                        "cache": ["staleTimeMs": 180_000, "persist": "device", "persistMaxAgeMs": 604_800_000],
                    ],
                    [
                        "slug": "estimate_home",
                        "cache": ["staleTimeMs": 0, "persist": "none"],
                    ],
                ] as [[String: Any]],
            ],
        ]
        struct ProjectedSite: Decodable {
            struct Body: Decodable { let queries: [CmsQueryDef] }
            let cms: Body
        }
        let projected = try CmsSiteCache.project(rawSite, expected: id)
        let site = try JSONDecoder().decode(ProjectedSite.self, from: projected)
        let jobs = try XCTUnwrap(site.cms.queries.first(where: { $0.slug == "my_jobs" }))
        XCTAssertEqual(jobs.cache?.persist, "device")
        XCTAssertEqual(jobs.cache?.persistMaxAgeMs, 604_800_000)
        let estimate = try XCTUnwrap(site.cms.queries.first(where: { $0.slug == "estimate_home" }))
        XCTAssertEqual(estimate.cache?.persist, "none")
    }

    func testDevicePersistedQueryHydratesAcrossFreshRuntimeRevalidatesAndSkipsRedrawWhenUnchanged() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cms-persist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshots = CmsQuerySnapshotCache(directory: dir)
        let sites = CmsSiteCache(directory: dir)
        let sessionA = try await CmsLaunchSession.start(
            origin: "https://site.example",
            cacheScopeKey: "user-1",
            sites: sites,
            snapshots: snapshots
        )

        let jobsDef = CmsQueryDef(
            slug: "my_jobs",
            sql: "SELECT id, name FROM jobs",
            cache: .init(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 604_800_000)
        )
        let sensitiveDef = CmsQueryDef(
            slug: "estimate_home",
            sql: "SELECT tax_code FROM tax",
            cache: .init(staleTimeMs: 0, persist: "none")
        )

        // Session 1: populate disk cache for my_jobs, and also run sensitive estimate_home (must NOT persist).
        let runtime1 = makeRuntime(session: sessionA)
        runtime1.queryDefs = ["my_jobs": jobsDef, "estimate_home": sensitiveDef]
        runtime1.queryExecutor = { _, slug, _ in
            if slug == "my_jobs" {
                return CmsQueryResult(rows: [["id": .string("1"), "name": .string("Corner Shop")]], schema: [])
            }
            return CmsQueryResult(rows: [["tax_code": .string("1257L")]], schema: [])
        }
        runtime1.ensureLoaded("my_jobs")
        runtime1.ensureLoaded("estimate_home")
        await waitUntil {
            if case .ok = runtime1.state(for: "my_jobs"),
               case .ok = runtime1.state(for: "estimate_home") { return true }
            return false
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await snapshots.flush()

        // Session 2 (cold app restart, same account): fresh runtime + gated network.
        let sessionB = try await CmsLaunchSession.start(
            origin: "https://site.example",
            cacheScopeKey: "user-1",
            sites: sites,
            snapshots: snapshots
        )
        let runtime2 = makeRuntime(session: sessionB)
        runtime2.queryDefs = ["my_jobs": jobsDef, "estimate_home": sensitiveDef]

        var releaseJobsNetwork: CheckedContinuation<CmsQueryResult, Error>?
        runtime2.queryExecutor = { _, slug, _ in
            if slug == "my_jobs" {
                return try await withCheckedThrowingContinuation { cont in
                    releaseJobsNetwork = cont
                }
            }
            // Keep sensitive query pending indefinitely to verify it never hydrates from disk.
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CmsQueryResult(rows: [], schema: [])
        }

        runtime2.ensureLoaded("my_jobs")
        runtime2.ensureLoaded("estimate_home")
        await waitUntil {
            if case .ok(let res) = runtime2.state(for: "my_jobs") {
                return res.rows.first?["name"] == .string("Corner Shop")
            }
            return false
        }
        // Sensitive query with persist: "none" must stay .loading and NEVER hydrate from disk.
        if case .loading = runtime2.state(for: "estimate_home") {
            // expected
        } else {
            XCTFail("Expected estimate_home (persist: none) to stay .loading, got \(runtime2.state(for: "estimate_home"))")
        }

        // Identical fresh network reply must NOT bump queryVersion (zero extra redraw).
        let versionAfterHydrate = runtime2.queryVersion(for: "my_jobs")
        releaseJobsNetwork?.resume(returning: CmsQueryResult(rows: [["id": .string("1"), "name": .string("Corner Shop")]], schema: []))
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(runtime2.queryVersion(for: "my_jobs"), versionAfterHydrate)
    }

    func testDevicePersistedQueryPurgesOnInvalidationSignOutAndAccountSwitch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cms-persist-purge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshots = CmsQuerySnapshotCache(directory: dir)
        let sites = CmsSiteCache(directory: dir)
        let jobsDef = CmsQueryDef(
            slug: "my_jobs",
            sql: "SELECT id, name FROM jobs",
            cache: .init(staleTimeMs: 180_000, persist: "device", persistMaxAgeMs: 604_800_000)
        )

        // Populate disk cache for user-A.
        let session1 = try await CmsLaunchSession.start(origin: "https://site.example", cacheScopeKey: "user-A", sites: sites, snapshots: snapshots)
        let runtime1 = makeRuntime(session: session1)
        runtime1.queryDefs = ["my_jobs": jobsDef]
        runtime1.queryExecutor = { _, _, _ in CmsQueryResult(rows: [["name": .string("UserA Job")]], schema: []) }
        runtime1.ensureLoaded("my_jobs")
        await waitUntil {
            if case .ok = runtime1.state(for: "my_jobs") { return true }
            return false
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await snapshots.flush()

        // 1. Account switch to user-B must NEVER read user-A's persisted snapshot.
        let sessionB = try await CmsLaunchSession.start(origin: "https://site.example", cacheScopeKey: "user-B", sites: sites, snapshots: snapshots)
        let runtimeB = makeRuntime(session: sessionB)
        runtimeB.queryDefs = ["my_jobs": jobsDef]
        runtimeB.queryExecutor = { _, _, _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CmsQueryResult(rows: [], schema: [])
        }
        runtimeB.ensureLoaded("my_jobs")
        try? await Task.sleep(nanoseconds: 60_000_000)
        if case .ok = runtimeB.state(for: "my_jobs") {
            XCTFail("Account switch must never hydrate previous user's persisted query")
        }

        // 2. Populate for user-B, then invalidate("my_jobs") -> disk snapshot survives
        // while refetching (for offline resilience), and writes through on fresh response.
        let runtimeB2 = makeRuntime(session: sessionB)
        runtimeB2.queryDefs = ["my_jobs": jobsDef]
        runtimeB2.queryExecutor = { _, _, _ in CmsQueryResult(rows: [["name": .string("UserB Job")]], schema: []) }
        runtimeB2.ensureLoaded("my_jobs")
        await waitUntil {
            if case .ok = runtimeB2.state(for: "my_jobs") { return true }
            return false
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await snapshots.flush()

        // Invalidate with a permanently pending refetch -> prior persisted snapshot stays available offline.
        runtimeB2.queryExecutor = { _, _, _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CmsQueryResult(rows: [], schema: [])
        }
        runtimeB2.invalidate("my_jobs")
        try? await Task.sleep(nanoseconds: 50_000_000)
        await snapshots.flush()

        let runtimeB3 = makeRuntime(session: sessionB)
        runtimeB3.queryDefs = ["my_jobs": jobsDef]
        runtimeB3.queryExecutor = { _, _, _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CmsQueryResult(rows: [], schema: [])
        }
        runtimeB3.ensureLoaded("my_jobs")
        await waitUntil {
            if case .ok(let res) = runtimeB3.state(for: "my_jobs") {
                return res.rows.first?["name"] == .string("UserB Job")
            }
            return false
        }
        guard case .ok(let persistedBeforeFresh) = runtimeB3.state(for: "my_jobs"),
              persistedBeforeFresh.rows.first?["name"] == .string("UserB Job") else {
            return XCTFail("Invalidated query must keep persisted disk snapshot until fresh data writes through")
        }

        // Write-through: when fresh data arrives, it overwrites the disk snapshot in place.
        runtimeB2.queryExecutor = { _, _, _ in CmsQueryResult(rows: [["name": .string("UserB Job Updated")]], schema: []) }
        runtimeB2.invalidate("my_jobs")
        await waitUntil {
            if case .ok(let res) = runtimeB2.state(for: "my_jobs") {
                return res.rows.first?["name"] == .string("UserB Job Updated")
            }
            return false
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await snapshots.flush()

        let runtimeB3b = makeRuntime(session: sessionB)
        runtimeB3b.queryDefs = ["my_jobs": jobsDef]
        runtimeB3b.queryExecutor = { _, _, _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CmsQueryResult(rows: [], schema: [])
        }
        runtimeB3b.ensureLoaded("my_jobs")
        await waitUntil {
            if case .ok(let res) = runtimeB3b.state(for: "my_jobs") {
                return res.rows.first?["name"] == .string("UserB Job Updated")
            }
            return false
        }
        guard case .ok(let writtenThrough) = runtimeB3b.state(for: "my_jobs"),
              writtenThrough.rows.first?["name"] == .string("UserB Job Updated") else {
            return XCTFail("Fresh response after invalidate must write through to persisted disk snapshot")
        }

        // 3. Populate again, then sign out (sessionB.close()) -> fresh session for user-B must NOT see old data.
        let runtimeB4 = makeRuntime(session: sessionB)
        runtimeB4.queryDefs = ["my_jobs": jobsDef]
        runtimeB4.queryExecutor = { _, _, _ in CmsQueryResult(rows: [["name": .string("UserB SignedIn")]], schema: []) }
        runtimeB4.ensureLoaded("my_jobs")
        await waitUntil {
            if case .ok = runtimeB4.state(for: "my_jobs") { return true }
            return false
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await snapshots.flush()

        try await sessionB.close()
        let sessionBReauth = try await CmsLaunchSession.start(origin: "https://site.example", cacheScopeKey: "user-B", sites: sites, snapshots: snapshots)
        let runtimeB5 = makeRuntime(session: sessionBReauth)
        runtimeB5.queryDefs = ["my_jobs": jobsDef]
        runtimeB5.queryExecutor = { _, _, _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return CmsQueryResult(rows: [], schema: [])
        }
        runtimeB5.ensureLoaded("my_jobs")
        try? await Task.sleep(nanoseconds: 60_000_000)
        if case .ok = runtimeB5.state(for: "my_jobs") {
            XCTFail("Sign-out must purge persisted snapshots from disk")
        }
    }

    /// Back to a period before another had been read: what was on its way for the other never takes its place. A month showed one day's rows.
    func testWhatWasOnItsWayForAnotherPeriodDoesNotReplaceTheOnePutBack() async {
        let runtime = makeRuntime()
        runtime.queryDefs = ["visits": CmsQueryDef(
            slug: "visits", sql: "SELECT * FROM visits WHERE day >= @from AND day < @to",
            paramSources: ["from": CmsQueryParamSource(debounceMs: 0, parameter: .init(id: "period", kind: "datePredicate", projection: "range", toParam: "to"))]
        )]
        var held: CheckedContinuation<Void, Never>?, hold = true
        runtime.queryExecutor = { _, _, params in
            let from = self.paramText(params, "from")
            if from.hasSuffix("31"), hold { await withCheckedContinuation { held = $0 } }
            return CmsQueryResult(rows: [["from": .string(from)]], schema: [])
        }
        func period(_ start: String) {
            runtime.setParameter("period", value: .object(["operator": .string("between"), "start": .string(start), "end": .string("2037-12-31")]))
        }
        func shown() -> String? {
            guard case .ok(let result) = runtime.state(for: "visits") else { return nil }
            return result.rows.first?["from"]?.stringValue
        }
        period("2037-12-01")
        runtime.ensureLoaded("visits")
        await waitUntil { shown() == "2037-12-01" }
        period("2037-12-31")
        await waitUntil { held != nil }
        period("2037-12-01")
        held?.resume()
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(shown(), "2037-12-01")
        // Asked for again, it is read again: nothing is left thinking that it is on its way.
        hold = false
        period("2037-12-31")
        await waitUntil { shown() == "2037-12-31" }
        XCTAssertEqual(shown(), "2037-12-31")
    }

    /// A record's details go while another's are read. Back to the first before those came, it is read again and stays.
    func testARecordPutBackBeforeAnotherCameIsShownAgain() async {
        let runtime = makeRuntime()
        runtime.queryDefs = ["job_hub": CmsQueryDef(
            slug: "job_hub", sql: "SELECT * FROM job_hub WHERE id = @id",
            paramSources: ["id": CmsQueryParamSource(sourceQuerySlug: "my_jobs", column: "id", debounceMs: 0, optional: false)]
        )]
        var held: CheckedContinuation<Void, Never>?
        runtime.queryExecutor = { _, _, params in
            let id = self.paramText(params, "id")
            if id == "B" { await withCheckedContinuation { held = $0 } }
            return CmsQueryResult(rows: [["id": .string(id)]], schema: [])
        }
        func shown() -> String? {
            guard case .ok(let result) = runtime.state(for: "job_hub") else { return nil }
            return result.rows.first?["id"]?.stringValue
        }
        runtime.setSelectedRows("my_jobs", rows: [["id": .string("A")]])
        runtime.ensureLoaded("job_hub")
        await waitUntil { shown() == "A" }
        runtime.setSelectedRows("my_jobs", rows: [["id": .string("B")]])
        await waitUntil { held != nil }
        XCTAssertNil(shown())
        runtime.setSelectedRows("my_jobs", rows: [["id": .string("A")]])
        await waitUntil { shown() == "A" }
        held?.resume()
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(shown(), "A")
    }

    func testSelfFoldAndFilterParamChangesKeepListRowsVisibleWhileEntityDetailClears() async {
        let runtime = makeRuntime()
        runtime.queryDefs = [
            "records_list": CmsQueryDef(
                slug: "records_list",
                sql: "SELECT * FROM records WHERE folds = @folds AND job = @jobs",
                paramSources: [
                    "folds": CmsQueryParamSource(sourceQuerySlug: "records_list", column: "folds", debounceMs: 0, optional: true),
                    "jobs": CmsQueryParamSource(sourceQuerySlug: "records_jobs", column: "value", debounceMs: 0, optional: true),
                ],
                cache: .init(staleTimeMs: 300_000)
            ),
            "job_hub": CmsQueryDef(
                slug: "job_hub",
                sql: "SELECT * FROM job_hub WHERE id = @id",
                paramSources: [
                    "id": CmsQueryParamSource(sourceQuerySlug: "my_jobs", column: "id", debounceMs: 0, optional: false),
                ],
                cache: .init(staleTimeMs: 180_000)
            ),
        ]

        var releaseFoldRefetch: CheckedContinuation<CmsQueryResult, Error>?
        var releaseEntityRefetch: CheckedContinuation<CmsQueryResult, Error>?
        var listCalls = 0
        var hubCalls = 0

        runtime.queryExecutor = { _, slug, params in
            if slug == "records_list" {
                listCalls += 1
                if listCalls == 1 {
                    return CmsQueryResult(rows: [["id": .string("week-1"), "folds": .string("w1")], ["id": .string("shift-1")]], schema: [])
                }
                return try await withCheckedThrowingContinuation { cont in
                    releaseFoldRefetch = cont
                }
            }
            if slug == "job_hub" {
                hubCalls += 1
                let id = self.paramText(params, "id")
                if hubCalls == 1 {
                    return CmsQueryResult(rows: [["id": .string(id), "name": .string("Corner Shop")]], schema: [])
                }
                return try await withCheckedThrowingContinuation { cont in
                    releaseEntityRefetch = cont
                }
            }
            return CmsQueryResult(rows: [], schema: [])
        }

        // 1. Load records_list, then fold a week closed (changes self-referencing @folds param).
        runtime.ensureLoaded("records_list")
        await waitUntil {
            if case .ok(let r) = runtime.state(for: "records_list") { return r.rows.count == 2 }
            return false
        }
        runtime.setSelectedRows("records_list", rows: [["folds": .string("w1")]])
        // Existing rows MUST remain visible (never flash .loading skeleton) while folded rows compute.
        guard case .ok(let kept) = runtime.state(for: "records_list") else {
            return XCTFail("Folding a week must not flash .loading, got \(runtime.state(for: "records_list"))")
        }
        XCTAssertEqual(kept.rows.count, 2)
        await waitUntil { releaseFoldRefetch != nil }
        releaseFoldRefetch?.resume(returning: CmsQueryResult(rows: [["id": .string("week-1"), "folds": .string("")]], schema: []))
        await waitUntil {
            if case .ok(let r) = runtime.state(for: "records_list") { return r.rows.count == 1 }
            return false
        }

        // 2. Switching a required single-row master->detail entity (Job A -> uncached Job B) DOES clear to .loading.
        runtime.setSelectedRows("my_jobs", rows: [["id": .string("A")]])
        runtime.ensureLoaded("job_hub")
        await waitUntil {
            if case .ok(let r) = runtime.state(for: "job_hub") { return r.rows.first?["id"] == .string("A") }
            return false
        }
        runtime.setSelectedRows("my_jobs", rows: [["id": .string("B")]])
        guard case .loading = runtime.state(for: "job_hub") else {
            return XCTFail("Expected uncached master->detail switch to clear to .loading, got \(runtime.state(for: "job_hub"))")
        }
        await waitUntil { releaseEntityRefetch != nil }
        releaseEntityRefetch?.resume(returning: CmsQueryResult(rows: [["id": .string("B"), "name": .string("Costa")]], schema: []))
        await waitUntil {
            if case .ok(let r) = runtime.state(for: "job_hub") { return r.rows.first?["id"] == .string("B") }
            return false
        }
    }
}
