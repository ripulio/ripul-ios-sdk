import XCTest
@testable import RipulAgent
@testable import RipulCmsCore

/// A site that sells, in the runtime: a lock, what the paywall draws, a purchase, and what opens after it. The store and
/// the site's server are stand-ins; the rules themselves are in CmsSubscriptionsTests and CmsSubscriptionDeskTests.
@MainActor
final class CmsSellingTests: XCTestCase {
    private final class Shop: CmsSubscriptionStore, @unchecked Sendable {
        let name = "apple"
        var bought: [String] = []
        var closed: [String] = []
        var asked: [[String]] = []

        /// How many times it is asked before it has an answer, as Apple's can be just after the app opens.
        var emptyAnswers = 0

        func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] {
            asked.append(ids)
            if asked.count <= emptyAnswers { return [] }
            return ids.map { .init(id: $0, price: $0 == "pro_year" ? "£39.99" : "£4.99", amount: $0 == "pro_year" ? 39.99 : 4.99,
                                   currency: "GBP", period: $0 == "pro_year" ? .year : .month, periodCount: 1, group: "1") }
        }
        func renewing() async -> [CmsSubscriptions.Renewing]? { [] }
        func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult {
            bought.append(product)
            return .bought(CmsPurchase(id: "t1", original: "t1", product: product, first: true, signed: "signed", bought: Date()))
        }
        func open() async -> [CmsPurchase] { [] }
        func handedOver() -> AsyncStream<CmsPurchase> { AsyncStream { $0.finish() } }
        func owned(asking: Bool) async throws -> [CmsPurchase] { [] }
        func close(_ purchase: CmsPurchase) async { closed.append(purchase.id) }
        func manage() async {}
    }

    /// One for each test: an answer is written to the phone off the main thread, and would be the next test's too.
    private let cmsId = "cms_selling_\(UUID().uuidString)"
    private var shop: Shop!
    private var runtime: CmsRuntime!
    /// What the site's server answers, by query. A missing one can't be read.
    private var server: [String: [[String: CmsJSON]]] = [:]
    private var told: [String: [String: CmsJSON]] = [:]

    private func json(_ text: String) -> CmsJSON { try! JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }
    private func rows(_ text: String) -> [[String: CmsJSON]] { json(text).arrayValue!.map { $0.objectValue! } }
    private func action(_ text: String) -> CmsCardAction { CmsCardAction(json(text))! }

    private let site = """
    { "catalogue": "plans", "offering": "offering", "entitlements": "my_entitlements", "confirm": "confirm_purchase", "paywall": "premium" }
    """
    private let monthAndYear = """
    [{ "product_id": "pro_month", "title": "Monthly", "entitlements": ["reports_export"] },
     { "product_id": "pro_year", "title": "Yearly", "badge": "Save {saving_percent}%", "is_default": true, "entitlements": ["reports_export"] }]
    """

    override func setUp() async throws {
        forget()
        shop = Shop()
        told = [:]
        server = ["my_entitlements": [], "plans": rows(monthAndYear),
                  "offering": rows(#"[{ "headline": "Get your reports", "terms": "{price} a {period}", "credit": { "offering_key": "payday", "variant_key": "B" } }]"#)]
        var config = CmsClientConfig(getToken: { "test-token" })
        config.selling = CmsSellingSetup(store: shop, account: { "7" })
        runtime = CmsRuntime(cmsId: cmsId, client: CmsClient(config: config))
        runtime.queryExecutor = { [unowned self] _, slug, params in
            told[slug] = params ?? [:]
            guard let rows = server[slug] else { throw URLError(.notConnectedToInternet) }
            return CmsQueryResult(rows: rows, schema: [])
        }
        runtime.mutationExecutor = { [unowned self] slug, params in
            told[slug] = params ?? [:]
            server["my_entitlements"] = rows(#"[{ "key": "reports_export", "active": true, "store": "apple" }]"#)
            return CmsClient.MutationRunResult(affectedRows: 1, result: json(#"{ "outcome": "granted" }"#))
        }
        runtime.sell(CmsSubscriptions(json(site)))
    }

    override func tearDown() async throws {
        runtime.sell(nil)
        forget()
    }

    private func forget() {
        for key in ["ripul.cms.purchases:", "ripul.cms.entitlements:"] { UserDefaults.standard.removeObject(forKey: key + cmsId) }
    }

    private func wait(_ what: String, line: UInt = #line, for done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), "never: \(what)", line: line)
    }

    private func shown(_ slug: String) -> [[String: CmsJSON]] {
        if case .ok(let result) = runtime.state(for: slug) { return result.rows }
        return []
    }
    private var state: [String: CmsJSON] { shown(CmsSubscriptions.stateQuery).first ?? [:] }
    private var offers: [[String: CmsJSON]] { shown(CmsSubscriptions.offersQuery) }
    private func said(_ query: String, _ param: String) -> CmsJSON? { told[query]?[param].flatMap { $0.objectValue?["value"] ?? $0 } }

    private func tap(_ text: String, row: [String: CmsJSON]? = nil) {
        CmsItemActionRunner().perform(action(text), label: "Export", row: row, query: nil, runtime: runtime, openURL: { _ in })
    }
    private let export = #"{ "open": { "page": "records_export" }, "needs": { "entitlement": "reports_export", "source": "records" } }"#

    /// Nobody has answered yet, then the server has.
    private func ready() async {
        await wait("what they may use is read") { if case .ok = runtime.state(for: CmsSubscriptions.entitlementsQuery) { return true } else { return false } }
    }

    // MARK: The lock

    func testALockOpensThePaywallAndWhatItWasOnOpensAfterBuying() async {
        await ready()
        tap(export)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium")
        await wait("the plans are priced") { offers.count == 2 }
        XCTAssertEqual(said("plans", "entitlement"), .string("reports_export"))
        XCTAssertEqual(said("offering", "source"), .string("records"), "the server is told what was tapped")
        XCTAssertEqual(offers.map { $0["price"] }, [.string("£4.99"), .string("£39.99")], "the store's price, never the site's")
        XCTAssertEqual(offers.last?["badge"], .string("Save 33%"))
        XCTAssertEqual(state["headline"], .string("Get your reports"))
        XCTAssertEqual(state["terms"], .string("£39.99 a year"), "about the plan that is chosen")
        XCTAssertEqual(state["plans"], .string("ready"))

        XCTAssertEqual(offers.map { $0["chosen"] }, [.bool(false), .bool(true)], "it starts on the server's own choice")
        XCTAssertEqual(state["name"], .string("Yearly"), "the page's row is about the plan that is chosen")

        tap(#"{ "store": "choose" }"#, row: offers[0])
        XCTAssertEqual(offers.map { $0["chosen"] }, [.bool(true), .bool(false)])
        XCTAssertEqual(state["terms"], .string("£4.99 a month"))

        var closed: [String] = []
        runtime.closePushedPage = { closed.append($0); return true }
        tap(#"{ "store": "purchase" }"#)
        await wait("what was locked opens") { runtime.pendingNavigation?.pageSlug == "records_export" }
        XCTAssertEqual(shop.bought, ["pro_month"])
        XCTAssertEqual(shop.closed, ["t1"])
        XCTAssertEqual(closed, ["premium"])
        XCTAssertEqual(said("confirm_purchase", "offering_key"), .string("payday"), "the server knows which offer sold it")
        XCTAssertEqual(said("confirm_purchase", "signed_purchase"), .string("signed"))

        runtime.pendingNavigation = nil
        tap(export)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "records_export", "open from now on")
    }

    func testSomebodyWhoMovedOnIsLeftWhereTheyAre() async {
        await ready()
        tap(export)
        await wait("the plans are priced") { !offers.isEmpty }
        runtime.closePushedPage = { _ in false }
        runtime.pendingNavigation = nil
        tap(#"{ "store": "purchase" }"#, row: offers[0])
        await wait("it is theirs") { shop.closed == ["t1"] && state["phase"] == .string("idle") }
        XCTAssertNil(runtime.pendingNavigation)
    }

    func testNobodyIsShownAPaywallBecauseAReadFailed() async {
        runtime.sell(nil)
        server["my_entitlements"] = nil
        runtime.sell(CmsSubscriptions(json(site)))
        tap(export)
        await wait("they are told it couldn't be checked") { runtime.notice?.warning != nil }
        XCTAssertNil(runtime.pendingNavigation)
        XCTAssertTrue(runtime.conditionHolds(json(#"{ "entitled": "reports_export", "is": "unknown" }"#).objectValue))
        XCTAssertFalse(runtime.conditionHolds(json(#"{ "entitled": "reports_export", "is": "no" }"#).objectValue))
        // Asked again, and answered: the tap that was waiting goes ahead.
        server["my_entitlements"] = rows(#"[{ "key": "*", "active": 1 }]"#)
        tap(export)
        await wait("the page opens") { runtime.pendingNavigation?.pageSlug == "records_export" }
    }

    /// A card that says something is locked opens the paywall itself, and says what for.
    func testAWayIntoThePaywallSaysWhatItIsForAndNothingMoreOpensAfterwards() async {
        await ready()
        tap(#"{ "open": { "page": "premium" }, "needs": { "entitlement": "reports_export", "source": "add_job" } }"#)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium")
        await wait("the plans are priced") { !offers.isEmpty }
        XCTAssertEqual(said("plans", "entitlement"), .string("reports_export"))
        XCTAssertEqual(said("plans", "placement"), .string("feature_gate"))
        var closed: [String] = []
        runtime.closePushedPage = { closed.append($0); return true }
        runtime.pendingNavigation = nil
        tap(#"{ "store": "purchase" }"#, row: offers[0])
        await wait("the paywall closes") { closed == ["premium"] }
        XCTAssertNil(runtime.pendingNavigation, "it isn't opened again")
    }

    func testWhatARecordOpensByItselfNeedsNoPlan() async {
        await ready()
        let shared = #"{ "open": { "page": "job" }, "needs": { "entitlement": "pay_estimates", "grantedBy": "opens" } }"#
        tap(shared, row: ["opens": .string("pay_estimates, holiday")])
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "job")
        tap(shared, row: ["opens": .string("holiday")])
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium")
    }

    /// A form's field: in its place for everybody, and neither required nor sent until their plan has it.
    func testAFieldTheirPlanDoesNotHaveIsNeitherRequiredNorSent() async throws {
        await ready()
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(#"""
        [{ "name": "day", "type": "string", "required": true },
         { "name": "expenses", "type": "string", "required": true, "needs": { "entitlement": "shift_expenses" } },
         { "name": "tips", "type": "string", "needs": { "entitlement": "tips", "grantedBy": "job.opens" } }]
        """#.utf8))
        let selling = try XCTUnwrap(runtime.selling)
        XCTAssertEqual(CmsActionForm.locked(inputs) { selling.answer($0, granted: nil) }, ["expenses", "tips"])
        // Their employer's job opens tips whatever they pay for.
        let locked = CmsActionForm.locked(inputs) { selling.answer($0, granted: $0.grantedBy == nil ? nil : .string("tips, rota")) }
        XCTAssertEqual(locked, ["expenses"])
        let checked = CmsActionForm.validate(inputs.filter { !locked.contains($0.name) }, draft: ["day": .text("Monday"), "expenses": .text("12")])
        XCTAssertEqual(checked.missing, [])
        XCTAssertNil(checked.values["expenses"])

        // What a record already has stays: leaving it out of an edit could take it away.
        for (value, holds) in [("null", false), ("false", false), ("\"\"", false), ("[]", false), ("true", true), ("0", true), ("\"12\"", true), ("[{}]", true)] {
            XCTAssertEqual(CmsActionForm.holds(inputs[1], json(value)), holds, value)
        }
        XCTAssertFalse(CmsActionForm.holds(inputs[1], nil))
        // A yes or no can arrive as text, filled from a row's own columns.
        let guest = CmsActionInputDef(name: "guest", type: "boolean")
        for (value, holds) in [("true", true), ("1", true), ("\"true\"", true), ("false", false), ("0", false), ("\"false\"", false), ("null", false)] {
            XCTAssertEqual(CmsActionForm.holds(guest, json(value)), holds, value)
        }

        server["my_entitlements"] = nil
        runtime.sell(nil)
        runtime.sell(CmsSubscriptions(json(site)))
        XCTAssertEqual(CmsActionForm.locked(inputs) { runtime.selling!.answer($0, granted: nil) }, [], "nothing locks because a read failed")
    }

    // MARK: The paywall

    func testAChangeOnTheServerShowsTheNextTimeItOpens() async {
        await ready()
        tap(export)
        await wait("the plans are priced") { offers.count == 2 }
        server["plans"] = rows(#"[{ "product_id": "pro_month", "title": "Just this month", "entitlements": ["reports_export"] }]"#)
        server["offering"] = rows(#"[{ "headline": "One month, no more" }]"#)
        runtime.navigate(toPage: "premium")
        XCTAssertEqual(state["plans"], .string("loading"), "last time's plans are never shown as today's")
        await wait("today's offer") { offers.map { $0["name"] } == [.string("Just this month")] }
        XCTAssertEqual(state["headline"], .string("One month, no more"))
        XCTAssertEqual(said("plans", "entitlement"), .string(""), "opened from a menu, for nothing in particular")
    }

    func testPlansThatDoNotLoadCanBeAskedForAgain() async {
        await ready()
        server["plans"] = nil
        runtime.navigate(toPage: "premium")
        await wait("it says so") { state["plans"] == .string("unavailable") }
        server["plans"] = rows(monthAndYear)
        tap(#"{ "store": "retry" }"#)
        await wait("they are there") { offers.count == 2 }
    }

    /// Apple's store can have nothing to say in the first seconds after an app opens. The plans come when it does.
    func testAStoreThatIsSlowToStartIsAskedAgain() async {
        await ready()
        shop.emptyAnswers = 3
        runtime.selling?.pauses = [0.01, 0.01, 0.3, 0.01]
        runtime.navigate(toPage: "premium")
        await wait("the page says so meanwhile") { state["plans"] == .string("unavailable") }
        await wait("and they appear by themselves") { offers.count == 2 && state["plans"] == .string("ready") }
        XCTAssertEqual(shop.asked.count, 4, "and it is left alone once it has answered")
    }

    /// The same site opened where nothing can be bought: a browser of the site, or somebody else's app.
    func testWithNoStoreThePagesDrawAndNothingIsBought() async {
        let plain = CmsRuntime(cmsId: cmsId, client: CmsClient(config: CmsClientConfig(getToken: { "test-token" })))
        plain.queryExecutor = runtime.queryExecutor
        plain.sell(CmsSubscriptions(json(site)))
        defer { plain.sell(nil) }
        plain.navigate(toPage: "premium")
        CmsItemActionRunner().perform(action(#"{ "store": "purchase", "plan": "pro_month" }"#), label: "", row: nil, query: nil, runtime: plain, openURL: { _ in })
        await wait("they are told where to buy") { plain.notice?.warning != nil }
        guard case .ok(let state) = plain.state(for: CmsSubscriptions.stateQuery) else { return XCTFail("the page still draws") }
        XCTAssertEqual(state.rows.first?["plans"], .string("no_store"))
        XCTAssertEqual(shop.bought, [])
    }

    /// Where a site is designed there is no store, and here no server either: the whole paywall can be seen and tried.
    func testWhileItIsDesignedNothingIsBoughtAndEverythingCanBeTried() async {
        runtime.sell(nil)
        server = [:]
        told = [:]
        var config = CmsClientConfig(getToken: { "test-token" })
        config.selling = .samples()
        let phone = CmsRuntime(cmsId: cmsId, client: CmsClient(config: config))
        phone.queryExecutor = runtime.queryExecutor
        phone.mutationExecutor = runtime.mutationExecutor
        phone.closePushedPage = { _ in true }
        runtime = phone
        phone.sell(CmsSubscriptions(json(site)))
        await ready()
        tap(export)
        XCTAssertEqual(phone.pendingNavigation?.pageSlug, "premium", "a lock shows as one")
        await wait("the samples") { offers.count == 2 }
        XCTAssertEqual(offers.map { $0["name"] }, [.string("Yearly"), .string("Monthly")])
        XCTAssertEqual(state["button"], .string("Start 7 days free"))
        XCTAssertEqual(state["headline"], CmsSubscriptions.sampleOffering["headline"])

        tap(#"{ "store": "purchase" }"#)
        await wait("what was locked opens") { phone.pendingNavigation?.pageSlug == "records_export" }
        await wait("they are told it was a sample") { phone.notice?.message == CmsSubscriptions.sampleBuy }
        XCTAssertNil(told["confirm_purchase"], "the site's server hears of no purchase")
        let kept = UserDefaults.standard.data(forKey: "ripul.cms.entitlements:" + cmsId).map { String(decoding: $0, as: UTF8.self) } ?? ""
        XCTAssertFalse(kept.contains("sample"), "and the phone keeps none")

        tap(#"{ "store": "manage" }"#)
        await wait("ended, to try it again") { phone.conditionHolds(json(#"{ "entitled": "reports_export", "is": "no" }"#).objectValue) }
    }

    /// The site as one of its members sees it: their own locks, and a store that takes nothing.
    func testAMembersOwnLocksShowWhenSomebodyLooksAsThem() async {
        runtime.sell(nil)
        server["my_entitlements"] = rows(#"[{ "key": "calendar_share", "active": true, "store": "apple" }]"#)
        var config = CmsClientConfig(getToken: { "test-token" })
        config.selling = CmsSellingSetup(store: shop, account: { "7" })
        config.keepsNothing = true
        let phone = CmsRuntime(cmsId: cmsId, client: CmsClient(config: config))
        phone.queryExecutor = runtime.queryExecutor
        runtime = phone
        phone.sell(CmsSubscriptions(json(site)))
        await ready()
        XCTAssertTrue(phone.conditionHolds(json(#"{ "entitled": "calendar_share" }"#).objectValue))
        XCTAssertTrue(phone.conditionHolds(json(#"{ "entitled": "reports_export", "is": "no" }"#).objectValue))
        phone.navigate(toPage: "premium")
        await wait("the site's own plans") { offers.count == 2 }
        XCTAssertEqual(offers.map { $0["price"] }, [.string("£4.99"), .string("£39.99")])
        XCTAssertEqual(shop.asked, [], "the real store is asked nothing")
    }

    func testASiteThatSellsNothingLocksNothing() {
        runtime.sell(nil)
        tap(export)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "records_export")
    }

    // MARK: Reading the site

    func testActions() {
        XCTAssertEqual(action(#"{ "store": "purchase", "plan": "{product_id}" }"#), .store(.purchase("{product_id}")))
        XCTAssertEqual(action(#"{ "store": "choose" }"#), .store(.choose("{product_id}")), "the row it is on")
        XCTAssertEqual(action(#"{ "store": "restore" }"#), .store(.restore))
        XCTAssertNil(CmsCardAction(json(#"{ "store": "steal" }"#)))
        XCTAssertNil(CmsCardAction(json(#"{ "needs": { "entitlement": "x" } }"#)), "a need with nothing to do")

        let gated = action(#"{ "run": "send_report", "needs": { "entitlement": "reports_export" } }"#)
        XCTAssertEqual(gated.mutation, "send_report", "a press on it still shows it working")
        XCTAssertFalse(action(#"{ "open": { "host": "share" }, "needs": { "entitlement": "x" } }"#).available(hostActions: []))

        let button = CmsTabBarFeature(json(#"{ "label": "Add", "open": { "page": "add" }, "needs": { "entitlement": "many_jobs" } }"#))
        guard case .card(.gated(let need, _))? = button?.act else { return XCTFail("the feature button keeps what it needs") }
        XCTAssertEqual(need.entitlement, "many_jobs")
        XCTAssertEqual(button?.act?.kind, "open")
        XCTAssertEqual(CmsSwipe.action(json(#"{ "run": "copy_day", "needs": { "entitlement": "many" } }"#).objectValue!)?.mutation, "copy_day")
        guard case .gated? = CmsSwipe.action(json(#"{ "run": "copy_day", "needs": { "entitlement": "many" } }"#).objectValue!) else { return XCTFail("a swipe keeps what it needs") }
        XCTAssertEqual(CmsCardAction(menuRow: json(#"{ "actionType": "navigatePage", "targetPageSlug": "import", "needs": { "entitlement": "many" } }"#).objectValue!),
                       .gated(CmsNeed(json(#"{ "entitlement": "many" }"#))!, .openPage("import", params: [:])))
    }

    /// Cards, primitives, any block's `visibleWhen` and a menu's `availableWhen` read the one rule.
    func testEveryKindOfConditionCanAskWhatThePersonMayUse() async {
        server["my_entitlements"] = rows(#"[{ "key": "calendar_share", "active": true }]"#)
        runtime.sell(nil)
        runtime.sell(CmsSubscriptions(json(site)))
        await ready()
        let cases: [(String, Bool)] = [
            (#"{ "entitled": "calendar_share" }"#, true),
            (#"{ "entitled": "calendar_share", "is": "no" }"#, false),
            (#"{ "entitled": "reports_export" }"#, false),
            (#"{ "entitled": "reports_export", "is": "no" }"#, true),
        ]
        for (text, holds) in cases {
            let condition = json(text)
            XCTAssertEqual(runtime.conditionHolds(condition.objectValue), holds, text)
            XCTAssertEqual(CmsCardCondition(condition)?.holds(row: nil, rows: { self.shown($0) }), holds, "a card's: \(text)")
            XCTAssertEqual(CmsPrimitives.holds(condition, row: nil, rows: { .ready(self.shown($0)) }), holds, "a layout's: \(text)")
            let menu = CmsButtonMenu(json(#"{ "items": [{ "label": "Share", "pageSlug": "share", "actionType": "navigatePage", "availableWhen": \#(text), "unavailable": { "label": "Premium" } }] }"#),
                                     conditionHolds: { self.runtime.conditionHolds($0) })
            XCTAssertEqual(menu?.items.first?.badgeLabel, holds ? nil : "Premium", "a menu's: \(text)")
        }
        // A menu row that needs a plan says so by itself, and keeps its own action: that opens the paywall.
        for (plan, badge) in [("calendar_share", nil), ("reports_export", "Premium")] as [(String, String?)] {
            let menu = CmsButtonMenu(json(#"{ "items": [{ "label": "Multi-add", "mutationSlug": "multi_add", "actionType": "mutation", "needs": { "entitlement": "\#(plan)" }, "unavailable": { "label": "Premium", "symbol": "crown.fill" } }] }"#),
                                     conditionHolds: { self.runtime.conditionHolds($0) })
            XCTAssertEqual(menu?.items.first?.badgeLabel, badge, plan)
            XCTAssertEqual(menu?.items.first?.action?.string("mutationSlug"), "multi_add")
        }
        XCTAssertEqual(CmsPrimitives.querySlugs(json(#"{ "kind": "text", "text": "Locked", "when": { "entitled": "x", "is": "no" } }"#)),
                       [CmsSubscriptions.entitlementsQuery], "so it draws again the moment they have it")
    }

    /// The copy an app keeps, for opening with no signal, still knows what is sold.
    func testTheKeptCopyKeepsWhatIsSold() throws {
        let definition: [String: Any] = [
            "cmsDefinitionId": cmsId, "portalConfig": ["subscriptions": try JSONSerialization.jsonObject(with: Data(site.utf8))],
            "cms": ["pages": [["id": "p1", "slug": "home", "title": "Home", "bodyType": "blocks", "body": "", "requiresAuth": false]]]
        ]
        let kept = try CmsSiteCache.project(definition, expected: cmsId)
        XCTAssertEqual(CmsSubscriptions(try XCTUnwrap(CmsPortalConfig.read(from: kept)).subscriptions), CmsSubscriptions(json(site)))
    }

    /// With no signal the last answer stands, for the person it was about and nobody else.
    func testTheLastAnswerIsKeptForThePersonItWasAbout() async throws {
        await ready()
        let bought = rows(#"[{ "key": "reports_export", "active": true }]"#)
        CmsSellingMemory.keep(bought, account: "7", cmsId: cmsId)
        let rules = try XCTUnwrap(CmsSubscriptions(json(site)))
        await wait("it is written") { CmsSellingMemory.entitlements(rules, account: "7", cmsId: cmsId) == bought }
        XCTAssertNil(CmsSellingMemory.entitlements(rules, account: "8", cmsId: cmsId))
        XCTAssertNil(CmsSellingMemory.entitlements(rules, account: "7", cmsId: cmsId, now: Date().addingTimeInterval(73 * 3600)), "72 hours, then nobody can say")
    }
}
