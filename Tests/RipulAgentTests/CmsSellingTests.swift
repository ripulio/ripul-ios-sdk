import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore

/// A site that sells, in the runtime: a lock, what the paywall draws, a purchase, and what opens after it. The store and
/// the site's server are stand-ins; the rules themselves are in CmsSubscriptionsTests and CmsSubscriptionDeskTests.
@MainActor
final class CmsSellingTests: XCTestCase {
    private final class Shop: CmsSubscriptionStore, @unchecked Sendable {
        let name = "apple"
        var bought: [String] = []
        var offered: [CmsSubscriptions.Row] = []
        var closed: [String] = []
        var asked: [[String]] = []

        /// How many times it is asked before it has an answer, as Apple's can be just after the app opens.
        var emptyAnswers = 0

        func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] {
            asked.append(ids)
            if asked.count <= emptyAnswers { return [] }
            return ids.map { .init(id: $0, price: $0 == "pro_year" ? "£39.99" : "£4.99", amount: $0 == "pro_year" ? 39.99 : 4.99,
                                   currency: "GBP", period: $0 == "pro_year" ? .year : .month, periodCount: 1,
                                   deals: $0 == "pro_year" ? [:] : ["stay": .init(words: "£2.49 a month for 3 months", saving: 50)], group: "1") }
        }
        func renewing() async -> [CmsSubscriptions.Renewing]? { [] }
        func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult {
            bought.append(product)
            offered.append(offer)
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

    // MARK: An occasion, and an offer for one person

    private func page(_ slug: String, sells: String) -> CmsPage {
        var page = CmsPage(id: slug, slug: slug, title: slug, bodyType: "blocks")
        page.sells = json(sells)
        return page
    }

    /// Somebody about to leave comes to a page that says itself what it sells for, with an offer the server makes them and
    /// the store prices.
    func testAPageForAnOccasionSellsAtTheOfferTheServerMade() async {
        let signs = site.replacingOccurrences(of: #""paywall""#, with: #""signature": "sign_offer", "paywall""#)
        runtime.sell(CmsSubscriptions(json(signs)))
        server["plans"] = rows(#"[{ "product_id": "pro_month", "offer_id": "stay", "title": "Stay with us", "button": "Stay for {first_saving_percent}% off", "entitlements": ["reports_export"] }]"#)
        server["my_entitlements"] = rows(#"[{ "key": "reports_export", "active": true, "store": "apple", "account_stamp": "A-7" }]"#)
        server["sign_offer"] = rows(#"[{ "key_id": "K", "nonce": "n", "signature": "s", "timestamp": 1 }]"#)
        // Words of its own for the terms win over the plan's, so this offering has none.
        server["offering"] = rows(#"[{ "headline": "Before you go" }]"#)
        var left: [String] = []
        runtime.closePushedPage = { left.append($0); return true }
        await ready()
        runtime.selling?.opening(page("stay", sells: #"{ "placement": "cancellation", "source": "account" }"#))
        await wait("the offer is drawn") { state["plans"] == .string("ready") }
        XCTAssertEqual(["placement", "source", "entitlement"].map { said("plans", $0) }, [.string("cancellation"), .string("account"), .string("")])
        XCTAssertEqual(state["button"], .string("Stay for 50% off"))
        XCTAssertEqual(state["terms"], .string("£2.49 a month for 3 months, then £4.99 a month"))
        XCTAssertNil(told["sign_offer"], "nothing is signed for somebody who is only looking")

        tap(#"{ "store": "purchase" }"#)
        await wait("bought") { !left.isEmpty }
        XCTAssertEqual(["product_id", "offer_id", "account_stamp", "placement"].map { said("sign_offer", $0) },
                       [.string("pro_month"), .string("stay"), .string("A-7"), .string("cancellation")])
        XCTAssertEqual(shop.offered.first?["signed"]?.objectValue?["key_id"], .string("K"))
        XCTAssertEqual(said("confirm_purchase", "offer_id"), .string("stay"))
        XCTAssertEqual(left, ["stay"], "the page they bought on closes, not the paywall")
        XCTAssertFalse(offers.contains { $0["signed"] != nil }, "a signature is never among what a page can draw")
    }

    /// Back from the small print the plan they chose is still chosen. Back from the paywall the page is about its own
    /// occasion again. A tab's own page is never opened, only shown.
    func testComingBackToAPageForAnOccasion() async {
        await ready()
        let payday = page("payday", sells: #"{ "placement": "payday" }"#)
        runtime.selling?.shown(payday)
        await wait("the plans are drawn") { offers.count == 2 }
        XCTAssertEqual(said("plans", "placement"), .string("payday"))
        tap(#"{ "store": "choose" }"#, row: offers[0])
        runtime.selling?.shown(payday)
        XCTAssertEqual(state["name"], .string("Monthly"))

        runtime.navigate(toPage: "premium")
        await wait("the paywall has its own") { said("plans", "placement") == .string("in_app") }
        runtime.selling?.shown(payday)
        await wait("asked again") { said("plans", "placement") == .string("payday") }

        // The paywall is told what opened it, whatever it says itself.
        runtime.navigate(toPage: "premium")
        runtime.selling?.opening(page("premium", sells: #"{ "placement": "payday" }"#))
        await wait("asked for itself") { said("plans", "placement") == .string("in_app") }
    }

    /// A page can name somebody's plan by a read of its own, so what has been read is read again once it changes.
    func testWhatIsOnScreenIsReadAgainWhenTheirPlanChanges() async {
        server["me"] = rows(#"[{ "plan": "Basic" }]"#)
        runtime.ensureLoaded("me")
        await wait("it is read") { !shown("me").isEmpty }
        await ready()
        runtime.navigate(toPage: "premium")
        await wait("the plans are priced") { offers.count == 2 }
        XCTAssertEqual(shown("me").first?["plan"], .string("Basic"))
        server["me"] = rows(#"[{ "plan": "Premium" }]"#)
        tap(#"{ "store": "purchase" }"#)
        await wait("read again") { shown("me").first?["plan"] == .string("Premium") }
    }

    /// A block that shows only while a query has rows (payday's time left, on a page opened from an email) is hidden until it
    /// has been read, so it says what to read.
    func testAHiddenBlockSaysWhichQueryItWaitsFor() async {
        server["payday_offer"] = rows(#"[{ "id": "7" }]"#)
        let when = json(#"{ "rows": "payday_offer" }"#).objectValue
        XCTAssertFalse(runtime.conditionHolds(when))
        XCTAssertEqual(runtime.unread(when), "payday_offer")
        runtime.ensureLoaded("payday_offer")
        await wait("it is read") { runtime.conditionHolds(when) }
        XCTAssertNil(runtime.unread(when))
        XCTAssertNil(runtime.unread(json(#"{ "entitled": "reports_export" }"#).objectValue), "what somebody may use is read anyway")
    }

    func testWithNoPageOfItsOwnAnOccasionOpensThePaywall() async {
        await ready()
        tap(#"{ "store": "offer", "placement": "onboarding" }"#)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium")
        await wait("the plans are asked for") { said("plans", "placement") == .string("onboarding") }
        // Opened again by its own tab or row, it is about nothing in particular.
        runtime.navigate(toPage: "premium")
        await wait("asked again") { said("plans", "placement") == .string("in_app") }
    }

    // MARK: By itself

    private let offered = #"{ "placement": "in_app", "source": "visits", "when": "result.offer", "unless": "reports_export", "seen": "offer_seen" }"#

    /// Saves a visit on a site where that can be followed by the paywall, and waits until what follows it has had its turn.
    private func save(_ answer: String = #"{ "offer": true }"#, instead: @escaping @MainActor () -> Void = {}) async {
        runtime.selling?.itself.settles = 0.05
        let offer = CmsAfterOffer(json(offered), result: json(answer))
        guard let offer else { return instead() }
        runtime.selling?.offerItself(offer, otherwise: instead)
        try? await Task.sleep(nanoseconds: 200_000_000)
    }

    /// After a save the server marks, the paywall opens with its plans and prices in it, the server is told, and the
    /// offer's own limits hold it back the next time. A tap still opens it.
    func testThePaywallOpensByItselfWhenTheServerSaysSo() async throws {
        server["offering"] = rows(#"[{ "key": "standard", "headline": "Get your reports", "cooldown_hours": 24 }]"#)
        runtime.mutationDefs["save_visit"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        { "slug": "save_visit", "action": { "enabled": true, "operation": "custom", "inputs": [], "after": { "offer": \(offered) } } }
        """.utf8))
        runtime.mutationExecutor = { [unowned self] slug, params in
            told[slug] = params ?? [:]
            return CmsClient.MutationRunResult(affectedRows: 1, result: json(#"{ "offer": true }"#))
        }
        await ready()
        runtime.selling?.itself.settles = 0.05
        _ = await runtime.runMutationResult("save_visit", params: nil)
        await wait("it opens") { runtime.pendingNavigation?.pageSlug == "premium" }
        XCTAssertEqual(offers.count, 2, "with its plans in it")
        XCTAssertEqual(shop.asked.count, 1, "which are not read again as it opens")
        XCTAssertEqual(["placement", "source", "entitlement"].map { said("plans", $0) }, [.string("in_app"), .string("visits"), .string("")])
        await wait("the server is told") { said("offer_seen", "offer") == .string("standard") }

        runtime.pendingNavigation = nil
        var instead = 0
        await save { instead += 1 }
        XCTAssertNil(runtime.pendingNavigation, "not again within a day")
        XCTAssertEqual(instead, 1, "so the question about the app has its turn")
        tap(export)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium", "a tap opens it all the same")
    }

    /// The form a save came from can still be sliding away once the plans are read. It waits for that, and not for ever.
    func testThePaywallWaitsForWhatIsStillClosing() async {
        await ready()
        var looks = 0
        runtime.selling?.isQuiet = { looks += 1; return looks > 2 }
        await save()
        XCTAssertNil(runtime.pendingNavigation, "not over it")
        await wait("it opens once the page is clear") { runtime.pendingNavigation?.pageSlug == "premium" }

        runtime.pendingNavigation = nil
        runtime.selling?.isQuiet = { false }
        runtime.selling?.itself.takes = 0.3
        await save()
        try? await Task.sleep(nanoseconds: 400_000_000)
        runtime.selling?.isQuiet = { true }
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(runtime.pendingNavigation, "what they have open themselves is left alone, and the moment passes")
    }

    /// Never for somebody who has it, while nobody can say, where nothing can be bought or is on offer, or over what they
    /// have gone on to.
    func testThePaywallKeepsAwayWhereItIsNotWanted() async {
        var instead = 0
        server["my_entitlements"] = nil
        runtime.sell(nil)
        runtime.sell(CmsSubscriptions(json(site)))
        await save { instead += 1 }
        XCTAssertEqual(instead, 1, "nobody can say what they have")
        server["my_entitlements"] = []
        await runtime.selling?.catchUp()
        await ready()
        await save(#"{ "offer": false }"#) { instead += 1 }
        await save("{}") { instead += 1 }
        XCTAssertEqual(instead, 3, "the server didn't say so")
        server["plans"] = []
        await save { instead += 1 }
        XCTAssertEqual(instead, 4, "nothing is on offer")
        server["plans"] = rows(monthAndYear)

        runtime.selling?.itself.settles = 0.05
        runtime.selling?.offerItself(CmsAfterOffer(json(offered), result: json(#"{ "offer": true }"#))!) { instead += 1 }
        try? await Task.sleep(nanoseconds: 20_000_000)
        tap(export)
        runtime.pendingNavigation = nil
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(runtime.pendingNavigation, "they opened it themselves, for something else")
        XCTAssertEqual(said("plans", "entitlement"), .string("reports_export"))
        XCTAssertEqual(instead, 4, "and nothing is asked over it")

        server["my_entitlements"] = rows(#"[{ "key": "reports_export", "active": true }]"#)
        await runtime.selling?.catchUp()
        await save { instead += 1 }
        XCTAssertNil(runtime.pendingNavigation, "they have it")
        XCTAssertEqual(instead, 5)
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

    /// A form that was tapped is put before them, as the press had it. Nothing is saved by itself.
    func testAFormThatWasTappedOpensAfterBuying() async throws {
        runtime.mutationDefs = try ["add_many", "share"].reduce(into: [:]) { defs, slug in
            let action = slug == "share" ? #"{ "enabled": true }"# : #"{ "enabled": true, "form": {}, "inputs": [{ "name": "days", "type": "string" }] }"#
            defs[slug] = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{ "slug": "\#(slug)", "action": \#(action) }"#.utf8))
        }
        let needs = #""needs": { "entitlement": "reports_export" }"#, day: [String: CmsJSON] = ["day": .string("2026-12-28")]
        let its = #"{ "mutationSlug": "add_many", "values": { "days": "{day}" } }"#
        let presses: [(String, CmsSiteLinks.Form?)] = [
            (#"{ "run": "add_many", \#(needs) }"#, .init(mutation: "add_many")),
            (#"{ "open": { "form": \#(its) }, \#(needs) }"#, .init(mutation: "add_many", pressed: CmsRowFormSpec(json(its)), row: day)),
            (#"{ "run": "add_many", "inputs": { "days": "{day}" }, \#(needs) }"#, nil), // it would open without its day
            (#"{ "run": "share", \#(needs) }"#, nil), // it asks for nothing, so it would be done at once
        ]
        runtime.closePushedPage = { _ in true }
        for (press, form) in presses {
            runtime.sell(nil)
            forget()
            server["my_entitlements"] = []
            told = [:]
            shop.closed = []
            runtime.formAsked.value = nil
            runtime.sell(CmsSubscriptions(json(site)))
            await wait("what they may use is read") { runtime.conditionHolds(json(#"{ "entitled": "reports_export", "is": "no" }"#).objectValue) }
            tap(press, row: day)
            await wait("the plans are priced") { !offers.isEmpty }
            XCTAssertNil(runtime.formAsked.value, "not before they have bought: \(press)")
            tap(#"{ "store": "purchase" }"#, row: offers[0])
            await wait("it is theirs") { shop.closed == ["t1"] && state["phase"] == .string("idle") }
            XCTAssertEqual(runtime.formAsked.value, form, press)
            XCTAssertNil(told["add_many"] ?? told["share"], "nothing is saved: \(press)")
        }

        // Somebody who pays, tapping before the app knows: the form opens as soon as it does, and no paywall.
        runtime.sell(nil)
        forget()
        server["my_entitlements"] = nil
        runtime.formAsked.value = nil
        runtime.pendingNavigation = nil
        runtime.sell(CmsSubscriptions(json(site)))
        server["my_entitlements"] = rows(#"[{ "key": "*", "active": 1 }]"#)
        tap(#"{ "run": "add_many", \#(needs) }"#)
        await wait("the form opens") { runtime.formAsked.value == .init(mutation: "add_many") }
        XCTAssertNil(runtime.pendingNavigation)
    }

    /// A row's form, or the page in its place, can need a plan. A row can open itself, and one that is only read is open to all.
    func testARowsFormCanNeedAPlan() async throws {
        let spec = try XCTUnwrap(CmsRowFormSpec(json(#"""
        { "mutationSlug": "edit", "variants": [
          { "when": { "column": "kind", "equals": "old" }, "mutationSlug": "fill_in", "values": { "id": "{id}" },
            "readOnly": { "when": { "column": "shut", "equals": "yes" } },
            "needs": { "entitlement": "reports_export", "source": "records", "grantedBy": "opens" } },
          { "when": { "column": "kind", "equals": "elsewhere" }, "opens": { "page": "records_export" }, "needs": { "entitlement": "reports_export" } }] }
        """#)))
        func opens(_ row: String) -> String? { CmsRecordFormRequest.opening(spec, row: json(row).objectValue!, runtime: runtime)?.spec.mutationSlug }
        await wait("what they may use is read") { runtime.conditionHolds(json(#"{ "entitled": "reports_export", "is": "no" }"#).objectValue) }
        XCTAssertEqual(opens(#"{ "kind": "new", "id": 1 }"#), "edit")
        XCTAssertEqual(opens(#"{ "kind": "old", "id": 2, "opens": "*" }"#), "fill_in", "a row that opens itself")
        XCTAssertEqual(opens(#"{ "kind": "old", "id": 3, "shut": "yes" }"#), "fill_in", "to be read")
        XCTAssertNil(runtime.pendingNavigation)
        XCTAssertNil(opens(#"{ "kind": "elsewhere" }"#))
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium", "a page in its place too")
        runtime.pendingNavigation = nil
        XCTAssertNil(opens(#"{ "kind": "old", "id": 4 }"#))
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "premium")
        await wait("the plans are priced") { !offers.isEmpty && said("offering", "source") == .string("records") }

        runtime.closePushedPage = { _ in true }
        tap(#"{ "store": "purchase" }"#, row: offers[0])
        await wait("the form is asked for") { runtime.formAsked.value != nil }
        XCTAssertEqual(runtime.formAsked.value?.pressed, spec)
        XCTAssertEqual(runtime.formAsked.value?.row?["id"], .number(4), "the row they tapped")
        XCTAssertEqual(opens(#"{ "kind": "old", "id": 4 }"#), "fill_in")
        runtime.pendingNavigation = nil
        XCTAssertNil(opens(#"{ "kind": "elsewhere" }"#))
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "records_export")
    }

    /// A list where a plan has to open some of the choices, and a row can open itself. Those out of reach say so, and none is
    /// chosen for anybody.
    func testAChoiceTheirPlanDoesNotHaveIsMarkedAndNotChosenForThem() async throws {
        func field(_ more: String) throws -> CmsActionInputDef {
            try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"""
            { "name": "job", "type": "string", "required": true, "unavailable": { "label": "Premium", "symbol": "crown.fill" },
              "optionsQuery": { "querySlug": "jobs", "valueColumn": "id", "labelColumn": "name", \#(more),
                "needs": { "entitlement": "reports_export", "grantedBy": "opens" } } }
            """#.utf8))
        }
        let first = try field(#""defaultChoice": "first""#), jobs = rows(#"[{ "id": 1, "name": "Mine" }, { "id": 2, "name": "Theirs", "opens": "*" }, { "id": 3, "name": "Part", "opens": "payslips,reports_export" }]"#)
        func marks() -> [String?] {
            runtime.marked(CmsDropdownChoice.options(rows: jobs, query: first.optionsQuery!), of: first).map { $0.mark?.string("symbol") }
        }
        func chosen(_ field: CmsActionInputDef, _ list: [[String: CmsJSON]]) -> CmsFormSteps.WhenOne {
            CmsFormSteps.whenOne(field.optionsQuery!, .rows(list), optional: false, offline: false) { runtime.lacking(field.optionsQuery!, $0) != nil }
        }
        runtime.sell(nil)
        server["my_entitlements"] = nil
        runtime.sell(CmsSubscriptions(json(site)))
        XCTAssertEqual(marks(), [nil, nil, nil], "not while nobody can say")
        XCTAssertEqual(chosen(first, jobs), .init(hide: false, value: "1"))
        server["my_entitlements"] = []
        await runtime.selling?.catchUp()
        XCTAssertEqual(marks(), ["crown.fill", nil, nil])
        XCTAssertEqual(chosen(first, jobs), .init(hide: false, value: "2"), "the first one they can have")
        XCTAssertEqual(chosen(first, [jobs[0]]), .init(hide: false, value: nil), "none, when they can have none")
        let only = try field(#""whenOne": "select""#), pick = try field(#""whenOne": "pick""#)
        XCTAssertEqual(chosen(only, [jobs[0], jobs[1]]), .init(hide: false, value: "2"))
        XCTAssertEqual(chosen(pick, [jobs[0], jobs[1]]), .init(hide: false, value: nil), "the other one is there to be seen")
        XCTAssertEqual(chosen(pick, [jobs[1]]), .init(hide: true, value: "2"))
        let menu = runtime.marked(CmsDropdownChoice.options(rows: jobs, query: first.optionsQuery!), of: first)
        XCTAssertEqual(menu.map(\.menuLabel), ["Mine · Premium", "Theirs", "Part"])

        server["my_entitlements"] = rows(#"[{ "key": "*", "active": 1 }]"#)
        await runtime.selling?.catchUp()
        XCTAssertEqual(marks(), [nil, nil, nil])
        XCTAssertEqual(chosen(first, jobs), .init(hide: false, value: "1"))
    }

    /// Plans at two levels: the paywall says so while the one that is chosen wouldn't open what somebody tapped.
    func testACheaperPlanSaysItDoesNotOpenWhatWasTapped() async {
        server["plans"] = rows("""
        [{ "product_id": "basic_month", "title": "Basic", "is_default": true, "entitlements": ["overtime"] },
         { "product_id": "pro_month", "title": "Pro", "entitlements": ["overtime", "reports_export"] }]
        """)
        await ready()
        tap(export)
        await wait("the plans are priced") { offers.count == 2 }
        XCTAssertEqual([state["entitlement"], state["opens_it"]], [.string("reports_export"), .bool(false)])
        tap(#"{ "store": "choose" }"#, row: offers[1])
        XCTAssertEqual([state["name"], state["opens_it"]], [.string("Pro"), .bool(true)])

        // Opened about nothing in particular, any plan will do.
        tap(#"{ "store": "offer", "placement": "in_app" }"#)
        await wait("the plans are priced again") { said("plans", "placement") == .string("in_app") && offers.count == 2 }
        tap(#"{ "store": "choose" }"#, row: offers[0])
        XCTAssertEqual([state["name"], state["entitlement"], state["opens_it"]], [.string("Basic"), .null, .bool(true)])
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
        // Changing a plan is Apple's page, which needs no store of the app's own.
        plain.notice = nil
        CmsItemActionRunner().perform(action(#"{ "store": "manage" }"#), label: "", row: nil, query: nil, runtime: plain, openURL: { _ in })
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(plain.notice, "nobody is sent to the app they are in")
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
            let menu = CmsButtonMenu(json(#"{ "items": [{ "label": "Multi-add", "mutationSlug": "multi_add", "actionType": "mutation", "needs": { "entitlement": "\#(plan)" }, "unavailable": { "label": "Premium", "symbol": "crown.fill", "image": "https://example.test/crown.png" } }] }"#),
                                     conditionHolds: { self.runtime.conditionHolds($0) })
            XCTAssertEqual(menu?.items.first?.badgeLabel, badge, plan)
            XCTAssertEqual(menu?.items.first?.badgeImage, badge.map { _ in "https://example.test/crown.png" }, "the site's own picture of it")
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
