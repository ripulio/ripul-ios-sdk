import XCTest
import RipulCmsCore
import RipulTestSupport

/// Selling subscriptions from a site, against the table the web shares: `cmsSubscriptions.cases.json`
/// (cmsSubscriptions.test.ts).
final class CmsSubscriptionsTests: XCTestCase {
    private typealias Rules = CmsSubscriptions

    private func json(_ any: Any?) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any ?? NSNull(), options: .fragmentsAllowed))
    }

    private func cases(_ part: String, atLeast count: Int, _ check: (String, [String: CmsJSON]) throws -> Void) throws {
        let table = try RepositoryFixtures.sharedTable("cmsSubscriptions.cases.json", from: #filePath)
        let list = try XCTUnwrap(json(table[part]).arrayValue, part)
        XCTAssertGreaterThanOrEqual(list.count, count, part)
        for item in list {
            let c = try XCTUnwrap(item.objectValue)
            try check(c["name"]?.stringValue ?? part, c)
        }
    }

    private func firstPrice(_ p: [String: CmsJSON]) -> Rules.FirstPrice {
        .init(trial: p["trial"]?.stringValue, words: p["firstOffer"]?.stringValue, saving: p["firstSaving"]?.doubleValue.map { Int($0) })
    }

    private func products(_ v: CmsJSON?) throws -> [Rules.Product]? {
        try v?.arrayValue?.map { item in
            let p = try XCTUnwrap(item.objectValue)
            return Rules.Product(id: try XCTUnwrap(p["id"]?.stringValue), price: try XCTUnwrap(p["price"]?.stringValue),
                                 amount: try XCTUnwrap(p["amount"]?.doubleValue), currency: try XCTUnwrap(p["currency"]?.stringValue),
                                 period: try XCTUnwrap(Rules.Product.Period(rawValue: p["period"]?.stringValue ?? "")),
                                 periodCount: Int(try XCTUnwrap(p["periodCount"]?.doubleValue)),
                                 perMonth: p["perMonth"]?.stringValue, first: firstPrice(p),
                                 deals: Dictionary(uniqueKeysWithValues: (p["deals"]?.arrayValue ?? []).compactMap(\.objectValue).map { ($0["id"]?.stringValue ?? "", firstPrice($0)) }))
        }
    }

    func testWhoMayUseWhat() throws {
        try cases("entitled", atLeast: 13) { name, c in
            let answer = Rules.answer(c["rows"]?.arrayValue, key: c["key"]?.stringValue ?? "", granted: c["granted"])
            XCTAssertEqual(answer.rawValue, c["answer"]?.stringValue, name)
        }
    }

    func testWhetherAPlanOpensWhatWasTapped() throws {
        try cases("opens", atLeast: 7) { name, c in
            XCTAssertEqual(Rules.opens(c["plan"]?.objectValue, c["key"]?.stringValue ?? ""), c["opens"]?.boolValue, name)
        }
    }

    func testTheLastAnswerWithNoSignal() throws {
        let clock = ISO8601DateFormatter()
        try cases("kept", atLeast: 7) { name, c in
            let checked = try XCTUnwrap(clock.date(from: c["checkedAt"]?.stringValue ?? ""), name)
            let now = try XCTUnwrap(clock.date(from: c["now"]?.stringValue ?? ""), name)
            let rows = try XCTUnwrap(c["rows"]?.arrayValue).compactMap(\.objectValue)
            XCTAssertEqual(Rules.stillGood(rows, checkedAt: checked, now: now, hours: c["hours"]?.doubleValue ?? 72), c["kept"]?.boolValue, name)
        }
    }

    func testALineOfAnOffer() throws {
        try cases("lines", atLeast: 11) { name, c in
            XCTAssertEqual(Rules.line(c["line"], offer: c["offer"]?.objectValue ?? [:]), c["said"]?.stringValue, name)
        }
    }

    func testThePlansThatCanBeBought() throws {
        try cases("offers", atLeast: 15) { name, c in
            let rows = Rules.offers(c["plans"]?.arrayValue ?? [], products: try products(c["products"]) ?? [], first: c["first"])
            let want = c["rows"]?.arrayValue ?? []
            XCTAssertEqual(rows.count, want.count, name)
            for (row, expected) in zip(rows, want) {
                for (column, value) in expected.objectValue ?? [:] { XCTAssertEqual(row[column] ?? .null, value, "\(name): \(column)") }
            }
            XCTAssertEqual(rows.filter { $0["is_default"] == .bool(true) }.count, rows.isEmpty ? 0 : 1, name)
        }
    }

    func testHowMuchLessTheFirstPriceIs() throws {
        func price(_ v: CmsJSON?) throws -> (amount: Double, period: Rules.Product.Period, count: Int) {
            let p = try XCTUnwrap(v?.objectValue)
            return (try XCTUnwrap(p["amount"]?.doubleValue), try XCTUnwrap(Rules.Product.Period(rawValue: p["period"]?.stringValue ?? "")), Int(p["count"]?.doubleValue ?? 0))
        }
        try cases("savings", atLeast: 8) { name, c in
            XCTAssertEqual(Rules.firstSaving(try price(c["first"]), plan: try price(c["plan"])), c["percent"]?.doubleValue.map { Int($0) }, name)
        }
    }

    func testTheServersAnswerToAPurchase() throws {
        try cases("confirm", atLeast: 6) { name, c in
            let answer = Rules.outcome(c["result"])
            XCTAssertEqual(answer.outcome.rawValue, c["outcome"]?.stringValue, name)
            XCTAssertEqual(answer.message, c["message"]?.stringValue, name)
        }
    }

    /// How often an offer may open by itself, as the site's server put it: numbers, or words with a number in them.
    func testHowOftenAnOfferOpensByItself() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func may(_ limits: CmsSubscriptions.Row, _ hoursAgo: Double...) -> Bool {
            CmsSubscriptions.mayShowItself(limits, shown: hoursAgo.map { now.addingTimeInterval(-$0 * 3600) }, now: now)
        }
        XCTAssertTrue(may([:], 0, 1, 2), "no limits")
        XCTAssertTrue(may(["cooldown_hours": .number(24)]))
        XCTAssertFalse(may(["cooldown_hours": .number(24)], 90, 23))
        XCTAssertTrue(may(["cooldown_hours": .string("24")], 90, 24))
        XCTAssertFalse(may(["max_impressions": .number(2)], 90, 80))
        XCTAssertTrue(may(["max_impressions": .number(3), "cooldown_hours": .null], 90, 80))
        XCTAssertTrue(may(["max_impressions": .number(0), "cooldown_hours": .number(0)], 0), "nought is no limit, as an empty box is")
    }

    func testBeforeBuying() throws {
        func renewing(_ v: CmsJSON?) -> Rules.Renewing? {
            v?.objectValue.map { Rules.Renewing(product: $0["product"]?.stringValue ?? "", group: $0["group"]?.stringValue) }
        }
        try cases("check", atLeast: 8) { name, c in
            let target = try XCTUnwrap(renewing(c["target"]), name)
            let check = Rules.check(target, renewing: c["renewing"]?.arrayValue?.compactMap(renewing), elsewhere: c["elsewhere"]?.stringValue)
            XCTAssertEqual(check.rawValue, c["check"]?.stringValue, name)
        }
    }

    func testAPurchaseNobodyHereJustMade() throws {
        try cases("unasked", atLeast: 7) { name, c in
            let p = try XCTUnwrap(c["purchase"]?.objectValue, name)
            let send = Rules.maySendUnasked(first: p["first"]?.boolValue ?? false, stamped: p["stamped"]?.stringValue, mine: p["mine"]?.stringValue,
                                            begunBy: p["begunBy"]?.stringValue, account: p["account"]?.stringValue ?? "")
            XCTAssertEqual(send, c["send"]?.boolValue, name)
        }
    }

    func testHowTheListStands() throws {
        try cases("plans", atLeast: 5) { name, c in
            XCTAssertEqual(Rules.plansState(c["plans"]?.arrayValue, products: try products(c["products"])).rawValue, c["state"]?.stringValue, name)
        }
    }

    func testWhileASiteIsBeingDesigned() throws {
        try cases("samples", atLeast: 5) { name, c in
            let made = Rules.sampleProducts(c["plans"]?.arrayValue ?? []) { String(format: "%.2f", $0) }
            let want = c["products"]?.arrayValue?.compactMap(\.objectValue) ?? []
            XCTAssertEqual(made.count, want.count, name)
            for (product, expected) in zip(made, want) {
                XCTAssertEqual(product.id, expected["id"]?.stringValue, name)
                XCTAssertEqual(product.price, expected["price"]?.stringValue, name)
                XCTAssertEqual(product.amount, expected["amount"]?.doubleValue, name)
                XCTAssertEqual(product.period.rawValue, expected["period"]?.stringValue, name)
                XCTAssertEqual(Double(product.periodCount), expected["periodCount"]?.doubleValue, name)
                XCTAssertEqual(product.perMonth, expected["perMonth"]?.stringValue, name)
                XCTAssertEqual(product.first, firstPrice(expected), name)
                for deal in expected["deals"]?.arrayValue?.compactMap(\.objectValue) ?? [] { XCTAssertEqual(product.deals[deal["id"]?.stringValue ?? ""], firstPrice(deal), name) }
            }
        }
        let table = try RepositoryFixtures.sharedTable("cmsSubscriptions.cases.json", from: #filePath)
        XCTAssertEqual(Rules.samplePlans, try json(table["samplePlans"]).arrayValue)
        XCTAssertEqual(Rules.sampleOffering, try json(table["sampleOffering"]).objectValue)
        XCTAssertEqual(Rules.sampleBuy, table["sampleBuy"] as? String)
    }

    func testASiteThatCannotSellSellsNothing() throws {
        let site: [String: Any] = ["catalogue": "plans", "entitlements": "my_entitlements", "confirm": "confirm_purchase", "paywall": "premium"]
        let read = try XCTUnwrap(Rules(json(site)))
        XCTAssertEqual(read.paywall, "premium")
        XCTAssertNil(read.offering)
        XCTAssertEqual(read.keepOfflineHours, 72)
        XCTAssertEqual(Rules(try json(site.merging(["keepOfflineHours": 24]) { $1 }))?.keepOfflineHours, 24)
        for missing in site.keys { XCTAssertNil(Rules(try json(site.filter { $0.key != missing })), missing) }
        XCTAssertNil(Rules(nil))
    }
}
