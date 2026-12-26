import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Coming back to the app, and midnight passing with it open: what is old on the page is read again.
@MainActor
final class CmsReturnTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_700_000_000)
    private var asked: [String] = []
    private var fails: Set<String> = []

    private func runtime() -> CmsRuntime {
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        let runtime = CmsRuntime(cmsId: "cms_return", client: CmsClient(config: CmsClientConfig(getToken: { "token" })), connectivity: connectivity)
        runtime.cacheClock = { [unowned self] in now }
        runtime.queryDefs = [
            "orders": CmsQueryDef(slug: "orders", cache: .init(staleTimeMs: 60_000)),
            "totals": CmsQueryDef(slug: "totals", cache: .init(staleTimeMs: 300_000)),
            "shops": CmsQueryDef(slug: "shops"),
            "elsewhere": CmsQueryDef(slug: "elsewhere", cache: .init(staleTimeMs: 60_000)),
        ]
        runtime.queryExecutor = { [unowned self] _, slug, _ in
            asked.append(slug)
            if fails.contains(slug) { throw URLError(.badServerResponse) }
            return CmsQueryResult(rows: [["id": .number(Double(asked.count))]], schema: [])
        }
        return runtime
    }

    private func page() throws -> CmsPage {
        try JSONDecoder().decode(CmsPage.self, from: Data(#"""
        {"id":"p","slug":"home","title":"Home","bodyType":"blocks","blocks":{"layout":"list","items":[
          {"id":"a","type":"simpleCalendar","props":{"querySlug":"orders","periodReport":{"titleQuery":"totals"}}},
          {"id":"b","type":"cards","props":{"visibleWhen":{"rows":"shops"},"items":[]}}]}}
        """#.utf8))
    }

    private func settle(_ runtime: CmsRuntime, _ count: Int) async {
        for _ in 0..<200 where asked.count < count { try? await Task.sleep(nanoseconds: 10_000_000) }
        try? await Task.sleep(nanoseconds: 40_000_000)
    }

    private func opened() async throws -> (CmsRuntime, CmsPage) {
        let runtime = runtime(), page = try page()
        for slug in ["orders", "totals", "shops", "elsewhere"] { runtime.ensureLoaded(slug) }
        await settle(runtime, 4)
        XCTAssertEqual(Set(asked), ["orders", "totals", "shops", "elsewhere"])
        asked = []
        return (runtime, page)
    }

    func testOnlyWhatIsOldOnThePageIsReadAgain() async throws {
        let (runtime, page) = try await opened()
        now += 30
        runtime.cameBack(to: page)
        await settle(runtime, 1)
        XCTAssertEqual(asked, [], "half a minute is nothing")
        now += 60
        runtime.cameBack(to: page)
        guard case .ok = runtime.state(for: "orders") else { return XCTFail("what it had goes on being shown") }
        await settle(runtime, 1)
        XCTAssertEqual(asked, ["orders"], "the calendar's own, and neither the title's, which may be five minutes old, nor another page's")
        now += 3_600
        asked = []
        runtime.cameBack(to: page)
        await settle(runtime, 2)
        XCTAssertEqual(Set(asked), ["orders", "totals"], "one that says nothing of its age is left alone")
    }

    func testMidnightMakesEverythingOld() async throws {
        let (runtime, page) = try await opened()
        now += 1
        runtime.cameBack(to: page, newDay: true)
        await settle(runtime, 2)
        XCTAssertEqual(Set(asked), ["orders", "totals"])
        asked = []
        runtime.ensureLoaded("elsewhere")
        await settle(runtime, 1)
        XCTAssertEqual(asked, ["elsewhere"], "another page's, as it is opened")
    }

    /// Work under way is often a view's rows, and it may have ended on another phone.
    func testAViewIsAsOldAsItsBaseQueryMayBe() async throws {
        let runtime = runtime()
        for (slug, base) in [("running", "orders"), ("names", "shops")] {
            runtime.viewDefs[slug] = try JSONDecoder().decode(CmsViewDef.self, from: Data(#"{"slug":"\#(slug)","base":"\#(base)","key":"id"}"#.utf8))
        }
        runtime.viewExecutor = { [unowned self] _, slug, _ in
            asked.append(slug)
            let id = asked.count, line = #"{"type":"base","key":"id","schema":[],"rows":[{"id":\#(id)}]}"#
            return AsyncThrowingStream { stream in
                for text in [line, #"{"type":"end"}"#] { stream.yield(try! JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8))) }
                stream.finish()
            }
        }
        let page = try JSONDecoder().decode(CmsPage.self, from: Data(#"""
        {"id":"p","slug":"clock","title":"Clock","bodyType":"blocks","blocks":{"layout":"list","items":[
          {"id":"a","type":"cards","props":{"querySlug":"running"}},{"id":"b","type":"cards","props":{"querySlug":"names"}}]}}
        """#.utf8))
        for slug in ["running", "names"] { runtime.ensureLoaded(slug) }
        await settle(runtime, 2)
        XCTAssertEqual(runtime.rowsShown("running")?.first?["id"], .number(1))
        now += 30
        runtime.cameBack(to: page)
        runtime.ensureLoaded("running")
        await settle(runtime, 2)
        XCTAssertEqual(asked, ["running", "names"], "half a minute is nothing")
        now += 60
        runtime.cameBack(to: page)
        XCTAssertEqual(runtime.rowsShown("running")?.first?["id"], .number(1), "what it had goes on being shown")
        // Several blocks show it, and it is asked for once.
        runtime.ensureLoaded("running")
        await settle(runtime, 3)
        XCTAssertEqual(asked, ["running", "names", "running"], "and one whose base says nothing of its age is left alone")
        XCTAssertEqual(runtime.rowsShown("running")?.first?["id"], .number(3))
        runtime.cameBack(to: page, newDay: true)
        await settle(runtime, 4)
        XCTAssertEqual(asked, ["running", "names", "running", "running"])
    }

    func testWhatCouldNotBeReadIsTriedAgain() async throws {
        fails = ["shops"]
        let runtime = runtime(), page = try page()
        runtime.ensureLoaded("shops")
        await settle(runtime, 1)
        guard case .error = runtime.state(for: "shops") else { return XCTFail("it failed") }
        fails = []
        runtime.cameBack(to: page)
        await settle(runtime, 2)
        guard case .ok = runtime.state(for: "shops") else { return XCTFail("tried again") }
    }

    /// A file's signed address may have run out while its form was open: the list is read now, and the form shows what came.
    func testAChoiceListCanBeReadNow() async throws {
        let runtime = runtime(), params: [String: CmsJSON] = ["order": .number(7)]
        let first = await runtime.freshOptions("shops", params: params), second = await runtime.freshOptions("shops", params: params)
        XCTAssertEqual([first?.first?["id"], second?.first?["id"]], [.number(1), .number(2)], "never from what was kept")
        guard case .ok(let shown) = runtime.optionList("shops", params: params) else { return XCTFail("it is on screen") }
        XCTAssertEqual(shown.rows.first?["id"], .number(2))
        fails = ["shops"]
        let none = await runtime.freshOptions("shops", params: params)
        XCTAssertNil(none)
        guard case .ok = runtime.optionList("shops", params: params) else { return XCTFail("what was there stays") }
    }

    func testComingBackIsNotEveryChangeOfPhase() {
        var state = CmsReturn(today: Date(timeIntervalSince1970: 1_700_000_000), zone: TimeZone(identifier: "UTC")!)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let soon = Date(timeIntervalSince1970: 1_700_000_600), tomorrow = Date(timeIntervalSince1970: 1_700_090_000)
        XCTAssertNil(state.moved(to: .active, now: soon, calendar: calendar), "as the app opens")
        XCTAssertNil(state.moved(to: .inactive, now: soon, calendar: calendar))
        XCTAssertNil(state.moved(to: .active, now: soon, calendar: calendar), "a notification pulled down and let go")
        XCTAssertNil(state.moved(to: .background, now: soon, calendar: calendar))
        XCTAssertEqual(state.moved(to: .active, now: soon, calendar: calendar), .back)
        XCTAssertNil(state.midnight(now: soon, calendar: calendar))
        XCTAssertEqual(state.midnight(now: tomorrow, calendar: calendar), .newDay)
        XCTAssertNil(state.midnight(now: tomorrow, calendar: calendar), "once")
        XCTAssertEqual(state.today, tomorrow)
        _ = state.moved(to: .background, now: tomorrow, calendar: calendar)
        let after = tomorrow.addingTimeInterval(86_400)
        XCTAssertNil(state.midnight(now: after, calendar: calendar), "nobody is looking")
        XCTAssertEqual(state.moved(to: .active, now: after, calendar: calendar), .newDay)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        XCTAssertEqual(state.midnight(now: after, calendar: calendar), .newDay, "after a flight, the day being the same")
        XCTAssertNil(state.midnight(now: after, calendar: calendar), "once")
    }
}
