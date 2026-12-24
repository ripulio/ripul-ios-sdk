import RipulCmsCore
import RipulSubscriptions
import StoreKit
import StoreKitTest
import XCTest

/// `CmsAppStore` against Apple's own test store (Membership.storekit): what it says of each plan, and what becomes of a
/// payment. The order of a purchase is CmsSubscriptionDeskTests'.
@MainActor
final class AppStoreTests: XCTestCase {
    private var session: SKTestSession!
    private var key: MuseumOfferKey!
    private let store = CmsAppStore()
    private let monthly = "museum.member.monthly", yearly = "museum.member.yearly", patron = "museum.patron.yearly"
    private let stamp = "6d757365-756d-4000-8000-000000000009"

    override func setUp() async throws {
        key = MuseumOfferKey()
        session = try SKTestSession(contentsOf: key.configuration(Bundle(for: Self.self)))
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.askToBuyEnabled = false
    }

    override func tearDown() async throws {
        session.resetToDefaultState()
        session.clearTransactions()
    }

    private func plan(_ id: String) async throws -> CmsSubscriptions.Product {
        let found = try await store.products([id])
        return try XCTUnwrap(found.first, id)
    }

    private func bought(_ id: String, line: UInt = #line) async throws -> CmsPurchase {
        guard case .bought(let purchase) = await store.buy(id, stamp: stamp, offer: [:]) else {
            XCTFail("\(id) wasn’t bought", line: line)
            throw CancellationError()
        }
        return purchase
    }

    func testAPlanIsWhatAppleSaysOfItToThisPerson() async throws {
        let year = try await plan(yearly)
        XCTAssertEqual(year, .init(id: yearly, price: "£39.99", amount: 39.99, currency: "GBP", period: .year, periodCount: 1,
                                   perMonth: "£3.33", first: .init(trial: "7 days"), group: "22000001"))
        let month = try await plan(monthly)
        XCTAssertEqual(month.first, .init(words: "£0.99 a month for 3 months", saving: 80))
        XCTAssertEqual(month.deals, ["stay": .init(words: "£2.49 a month for 3 months", saving: 50)])
        XCTAssertNil(month.perMonth, "it is a month already")
        let all = try await store.products([yearly, "museum.unknown", patron])
        XCTAssertEqual(Set(all.map(\.id)), [yearly, patron], "one Apple doesn’t know is left out")
    }

    func testATrialIsPromisedOnlyToSomebodyWhoCanStillHaveOne() async throws {
        await store.close(try await bought(yearly))
        let after = try await plan(yearly)
        XCTAssertNil(after.first.trial)
        let other = try await plan(monthly)
        XCTAssertEqual(other.first, .init(), "one offer in a group, once")
    }

    // MARK: An offer for one person

    /// As the server signs it for this iPhone's test store: iOS 26's takes one signed text, and the ones before it four parts.
    private func signed(_ offer: String) throws -> CmsJSON {
        let app = Bundle.main.bundleIdentifier ?? "", row: [String: Any]
        if #available(iOS 26.0, *) { row = try key.signs(offer, of: monthly, in: app) } else { row = try key.signsInParts(offer, of: monthly, for: stamp, in: app) }
        return try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: row))
    }

    func testAnOfferForOnePersonIsBoughtWithTheServersSignature() async throws {
        // Apple makes these to people who have a plan, or had one. This one has run out: somebody who has it still would get
        // the offer from their next payment on, which the test store doesn't show.
        await store.close(try await bought(monthly))
        try session.expireSubscription(productIdentifier: monthly)
        let taken = await store.buy(monthly, stamp: stamp, offer: ["offer_id": .string("stay"), "signed": try signed("stay")])
        guard case .bought(let purchase) = taken else { return XCTFail("\(taken)") }
        XCTAssertEqual(purchase.product, monthly)
        XCTAssertEqual(purchase.stamped, stamp)
        let paid = try XCTUnwrap(session.allTransactions().first { String($0.identifier) == purchase.id })
        XCTAssertEqual(paid.productIdentifier, monthly)
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, String(transaction.id) == purchase.id else { continue }
            XCTAssertEqual(transaction.offerID, "stay")
            XCTAssertEqual(transaction.price, Decimal(string: "2.49"))
            return
        }
        XCTFail("the store has no record of it")
    }

    /// One signed wrongly gets Apple's own alert, so it is among the checks on screen (MembershipChecks).
    func testAnOfferNobodySignedOrAppleDoesNotHaveBuysNothing() async throws {
        await store.close(try await bought(monthly))
        let unsigned = await store.buy(monthly, stamp: stamp, offer: ["offer_id": .string("stay"), "signed": .null])
        let gone = await store.buy(monthly, stamp: stamp, offer: ["offer_id": .string("half-term"), "signed": try signed("half-term")])
        for taken in [unsigned, gone] {
            guard case .failed(let said) = taken else { return XCTFail("\(taken)") }
            XCTAssertFalse(said.isEmpty)
        }
        XCTAssertEqual(session.allTransactions().count, 1, "never the plan at its full price instead")
    }

    func testAPurchaseIsStampedAndStaysOpenUntilItIsClosed() async throws {
        let purchase = try await bought(yearly)
        XCTAssertEqual(purchase.stamped, stamp)
        XCTAssertTrue(purchase.first)
        XCTAssertFalse(purchase.ended)
        XCTAssertEqual(purchase.signed.split(separator: ".").count, 3, "Apple’s signed copy, for the server")
        let open = await store.open()
        XCTAssertEqual(open.map(\.id), [purchase.id])
        await store.close(purchase)
        let left = await store.open()
        XCTAssertEqual(left, [])
        let owned = try await store.owned(asking: true)
        XCTAssertEqual(owned.map(\.product), [yearly], "closed, and still theirs")
    }

    func testASecondBillIsSeenBeforeItHappens() async throws {
        let purchase = try await bought(yearly)
        let renewing = await store.renewing()
        XCTAssertEqual(renewing, [.init(product: yearly, group: "22000001")])
        XCTAssertEqual(CmsSubscriptions.check(.init(product: patron, group: "22000002"), renewing: renewing), .secondBill)
        XCTAssertEqual(CmsSubscriptions.check(.init(product: monthly, group: "22000001"), renewing: renewing), .allow, "Apple changes that one over")
        try session.disableAutoRenewForTransaction(identifier: UInt(purchase.id)!)
        // Apple's own copy catches up in its own time.
        for _ in 0..<50 {
            if await store.renewing() == [] { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("one that is ending still counts as renewing")
    }

    func testAChangeOfPlanIsNotAFirstPurchase() async throws {
        await store.close(try await bought(monthly))
        let change = try await bought(yearly)
        XCTAssertFalse(change.first)
    }

    func testAnApprovalArrivesByItself() async throws {
        session.askToBuyEnabled = true
        let arrived = expectation(description: "the purchase is handed over")
        let hearing = Task { [store] in
            for await purchase in store.handedOver() where purchase.product == "museum.member.yearly" && !purchase.ended {
                arrived.fulfill()
                return
            }
        }
        let asked = await store.buy(yearly, stamp: stamp, offer: [:])
        XCTAssertEqual(asked, .waiting)
        let waiting = try XCTUnwrap(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: waiting.identifier)
        await fulfillment(of: [arrived], timeout: 15)
        hearing.cancel()
    }

    func testARefundIsAPurchaseThatHasEnded() async throws {
        let purchase = try await bought(yearly)
        await store.close(purchase)
        try session.refundTransaction(identifier: UInt(purchase.id)!)
        for _ in 0..<50 {
            if try await store.owned(asking: false).isEmpty { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("still theirs after a refund")
    }

    func testAFailureIsSaidInWordsAndNothingIsBought() async throws {
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        do {
            _ = try await store.products([yearly])
            XCTFail("the store couldn’t be reached")
        } catch {}
        guard case .failed(let said) = await store.buy(yearly, stamp: nil, offer: [:]) else { return XCTFail("nothing could be bought") }
        XCTAssertFalse(said.isEmpty)
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        let back = try await plan(yearly)
        XCTAssertEqual(back.price, "£39.99")
    }
}
