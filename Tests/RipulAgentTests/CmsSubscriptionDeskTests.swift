import XCTest
@testable import RipulCmsCore

/// The order of a purchase, against a store and a server that do as they are told.
@MainActor
final class CmsSubscriptionDeskTests: XCTestCase {
    private final class Shop: CmsSubscriptionStore, @unchecked Sendable {
        let name = "apple"
        var log: [String] = []
        var result = CmsPurchaseResult.cancelled
        var renews: [CmsSubscriptions.Renewing]? = []
        var unclosed: [CmsPurchase] = []
        var has: [CmsPurchase] = []
        var reachable = true
        var stamp: String?
        var offered: CmsSubscriptions.Row = [:]
        private var hand: AsyncStream<CmsPurchase>.Continuation?

        func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] { [] }
        func renewing() async -> [CmsSubscriptions.Renewing]? { renews }
        func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult {
            log.append("buy \(product)")
            self.stamp = stamp
            offered = offer
            if case .bought(let p) = result { unclosed.append(p) }
            return result
        }
        func open() async -> [CmsPurchase] { unclosed }
        func handedOver() -> AsyncStream<CmsPurchase> { AsyncStream { hand = $0 } }
        func give(_ p: CmsPurchase) { hand?.yield(p) }
        func owned(asking: Bool) async throws -> [CmsPurchase] {
            log.append(asking ? "ask the store" : "read the phone")
            if asking, !reachable { throw CocoaError(.featureUnsupported) }
            return has
        }
        func close(_ p: CmsPurchase) async {
            log.append("close \(p.id)")
            unclosed.removeAll { $0.id == p.id }
        }
        func manage() async { log.append("manage") }
        func redeem() async { log.append("redeem") }
    }

    private var shop: Shop!
    private var account: String? = "7"
    private var answers: [CmsJSON?] = []
    private var sent: [(id: String, credit: CmsSubscriptions.Row)] = []
    private var open: [CmsSubscriptions.Row]? = []
    private var kept: CmsPurchaseMemory?
    private var signature: CmsSubscriptions.Row?

    override func setUp() async throws {
        shop = Shop()
        account = "7"
        answers = []
        sent = []
        open = []
        kept = nil
        signature = nil
    }

    private func desk(_ memory: CmsPurchaseMemory = .init(), signs: Bool = false) -> CmsSubscriptionDesk {
        let desk = CmsSubscriptionDesk(store: shop, server: .init(
            account: { [unowned self] in account },
            confirm: { [unowned self] purchase, credit in
                shop.log.append("confirm \(purchase.id)")
                sent.append((purchase.id, credit))
                await Task.yield()
                return answers.isEmpty ? nil : answers.removeFirst()
            },
            entitlements: { [unowned self] in open },
            sign: signs ? { [unowned self] product, offer, stamp in
                shop.log.append("sign \(offer) of \(product) for \(stamp ?? "nobody")")
                return signature
            } : nil), memory: memory)
        desk.pauses = []
        desk.remember = { [unowned self] in kept = $0 }
        return desk
    }

    private func purchase(_ id: String = "t1", product: String = "pro", first: Bool = true, stamped: String? = nil, ended: Bool = false) -> CmsPurchase {
        CmsPurchase(id: id, original: "t1", product: product, first: first, stamped: stamped, ended: ended, bought: Date(), group: "1")
    }

    private let pro = CmsSubscriptions.Renewing(product: "pro", group: "1")
    private func said(_ outcome: String, _ message: String? = nil) -> CmsJSON {
        .object(["outcome": .string(outcome), "message": message.map(CmsJSON.string) ?? .null])
    }

    func testThePurchaseIsOnRecordBeforeItIsClosed() async {
        shop.result = .bought(purchase())
        answers = [said("granted")]
        open = [["key": .string("*"), "active": .bool(true)]]
        let desk = desk()
        await desk.buy(pro, credit: ["offering_key": .string("payday")])
        XCTAssertEqual(shop.log, ["buy pro", "confirm t1", "close t1"])
        XCTAssertEqual(desk.phase, .done)
        XCTAssertEqual(sent.first?.credit, ["offering_key": .string("payday")])
        XCTAssertEqual(CmsSubscriptions.answer(desk.entitlements?.map(CmsJSON.object), key: "reports"), .yes)
    }

    // MARK: An offer for one person

    private let stay: CmsSubscriptions.Row = ["product_id": .string("pro"), "offer_id": .string("stay")]
    private let mine: CmsSubscriptions.Row = ["key": .string("*"), "active": .bool(true), "account_stamp": .string("A-7")]

    func testAnOfferIsSignedAsSomebodyBuysAndTheServerIsToldWhichItWas() async {
        shop.result = .bought(purchase())
        answers = [said("granted")]
        open = [mine]
        signature = ["key_id": .string("K"), "nonce": .string("n")]
        let desk = desk(signs: true)
        await desk.buy(pro, offer: stay, credit: ["offering_key": .string("leaving")])
        XCTAssertEqual(shop.log, ["sign stay of pro for A-7", "buy pro", "confirm t1", "close t1"])
        XCTAssertEqual(shop.offered["signed"], .object(["key_id": .string("K"), "nonce": .string("n")]))
        XCTAssertEqual(sent.first?.credit, ["offering_key": .string("leaving"), "offer_id": .string("stay")])
    }

    func testWithNoSignatureNothingIsBought() async {
        shop.result = .bought(purchase())
        let desk = desk(signs: true)
        await desk.buy(pro, offer: stay)
        XCTAssertEqual(shop.log, ["sign stay of pro for nobody"], "never the plan at its full price instead")
        XCTAssertEqual(desk.phase, .failed)
        XCTAssertEqual(desk.reason, .offer)
    }

    func testAPlanWithNoOfferIsNeverSigned() async {
        shop.result = .cancelled
        await desk(signs: true).buy(pro, offer: ["product_id": .string("pro")])
        XCTAssertEqual(shop.log, ["buy pro"])
    }

    /// Somebody who pays already takes an offer to stay: the store answers with the payment the server has had for months.
    func testAChangeOfPlanIsToldAsOneAndCreditedToThisOffer() async {
        shop.renews = [pro]
        var old = purchase()
        old.bought = Date().addingTimeInterval(-90 * 86_400)
        shop.result = .bought(old)
        answers = [said("granted"), said("granted")]
        open = [mine]
        var memory = CmsPurchaseMemory()
        memory.begin("pro", account: "7", credit: ["offering_key": .string("sign-up")], at: old.bought)
        _ = memory.claim(old)
        let desk = desk(memory)
        await desk.buy(pro, offer: stay, credit: ["offering_key": .string("leaving")])
        XCTAssertEqual(sent.last?.credit, ["offering_key": .string("leaving"), "offer_id": .string("stay"), "change_to": .string("pro")])
        XCTAssertEqual(desk.phase, .done)

        // Another plan, from the next payment on: what comes back is still the payment for the one they have.
        let yearly = CmsSubscriptions.Renewing(product: "pro_year", group: pro.group)
        await desk.buy(yearly, offer: ["product_id": .string("pro_year")], credit: ["offering_key": .string("longer")])
        XCTAssertEqual(sent.last?.id, old.id)
        XCTAssertEqual(sent.last?.credit, ["offering_key": .string("longer"), "change_to": .string("pro_year")])
    }

    func testACodeIsForSomebodySignedIn() async {
        account = nil
        let desk = desk()
        await desk.redeem()
        XCTAssertEqual(desk.reason, .signedOut)
        account = "7"
        await desk.redeem()
        XCTAssertEqual(shop.log, ["redeem"])
    }

    func testWithNoAnswerThePaymentIsKeptAndSentAgain() async {
        shop.result = .bought(purchase())
        let desk = desk()
        await desk.buy(pro)
        XCTAssertEqual(desk.phase, .kept)
        XCTAssertEqual(shop.log, ["buy pro", "confirm t1"])
        answers = [said("granted")]
        await desk.sendOpen()
        XCTAssertEqual(shop.log.suffix(2), ["confirm t1", "close t1"])
        XCTAssertEqual(desk.phase, .done, "whoever was waiting is told")
    }

    func testNothingIsBoughtWhileAPaymentHasNoAnswer() async {
        shop.result = .bought(purchase())
        let desk = desk()
        await desk.buy(pro)
        await desk.buy(pro)
        await desk.buy(.init(product: "other", group: "1"))
        XCTAssertEqual(shop.log, ["buy pro", "confirm t1", "confirm t1", "confirm t1"], "paid once, whichever button is pressed")
        XCTAssertEqual(desk.phase, .kept)
        answers = [said("granted")]
        await desk.askAgain()
        XCTAssertEqual(shop.log.suffix(2), ["confirm t1", "close t1"])
        XCTAssertEqual(desk.phase, .done)
    }

    func testSomebodyWhoPaidBeforeTheAppClosedIsToldSo() async {
        shop.result = .bought(purchase())
        await desk().buy(pro, credit: ["offering_key": .string("first")])
        let reopened = desk(kept ?? .init())
        await reopened.sendOpen()
        XCTAssertEqual(reopened.phase, .kept)
        // They press the button all the same.
        answers = [said("granted")]
        await reopened.buy(pro, credit: ["offering_key": .string("second")])
        XCTAssertEqual(shop.log.filter { $0.hasPrefix("buy") }, ["buy pro"])
        XCTAssertEqual(sent.last?.credit, ["offering_key": .string("first")], "the offer that sold it")
        XCTAssertEqual(reopened.phase, .done)
    }

    /// Apple's test store hands an unfinished payment over as the app opens, and then has none on its list.
    func testAPaymentHandedOverOnceIsNotForgotten() async {
        let desk = desk()
        desk.listen()
        shop.give(purchase())
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(sent.count, 1)
        let listed = await shop.open()
        XCTAssertEqual(listed, [])
        answers = [said("granted")]
        await desk.sendOpen()
        XCTAssertEqual(shop.log, ["confirm t1", "confirm t1", "close t1"])
        await desk.sendOpen()
        XCTAssertEqual(sent.count, 2, "closed, so it is done with")
        desk.stop()
    }

    func testARenewalWithNoAnswerIsNotNews() async {
        shop.unclosed = [purchase("t2", first: false)]
        let desk = desk()
        await desk.sendOpen()
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(desk.phase, .idle)
    }

    func testAnAnswerNobodyAgreedNeverClosesAPayment() async {
        shop.result = .bought(purchase())
        answers = [.object(["success": .bool(true)])]
        let desk = desk()
        await desk.buy(pro)
        XCTAssertFalse(shop.log.contains("close t1"))
        XCTAssertEqual(desk.phase, .kept)
    }

    func testARefusalIsClosedAndSaysWhy() async {
        shop.result = .bought(purchase())
        answers = [said("refused", "This plan has ended.")]
        let desk = desk()
        await desk.buy(pro)
        XCTAssertEqual(shop.log.last, "close t1")
        XCTAssertEqual(desk.phase, .failed)
        XCTAssertEqual(desk.reason, .refused)
        XCTAssertEqual(desk.message, "This plan has ended.")
    }

    func testAnotherAccountsIsLeftAloneUntilSomebodyAsks() async {
        shop.result = .bought(purchase())
        answers = [said("other_account"), said("granted")]
        let desk = desk()
        await desk.buy(pro)
        XCTAssertEqual(desk.reason, .otherAccount)
        await desk.sendOpen()
        XCTAssertEqual(sent.count, 1, "not sent again by itself")
        // Nor after the app is opened again.
        await self.desk(kept ?? .init()).sendOpen()
        XCTAssertEqual(sent.count, 1)
        shop.has = shop.unclosed
        await desk.restore()
        XCTAssertEqual(desk.phase, .done)
        XCTAssertEqual(shop.log.last, "close t1")
    }

    func testASecondBillIsRefusedBeforeAnyPayment() async {
        for (renews, reason) in [([CmsSubscriptions.Renewing(product: "old", group: "2")], CmsSubscriptionDesk.Reason.secondBill), (nil, .unknown)] {
            shop.renews = renews
            let desk = desk()
            await desk.buy(pro)
            XCTAssertEqual(desk.reason, reason)
            XCTAssertEqual(shop.log, [])
        }
    }

    func testSomebodyWhoPaysThroughAnotherStoreIsToldSo() async {
        open = [["key": .string("basic"), "active": .bool(true), "store": .string("google")]]
        let desk = desk()
        await desk.read()
        await desk.buy(pro)
        XCTAssertEqual(desk.reason, .elsewhere)
        XCTAssertEqual(shop.log, [])
        open = [["key": .string("basic"), "active": .bool(true), "store": .string("apple")]]
        await desk.read()
        await desk.buy(pro)
        XCTAssertEqual(shop.log, ["buy pro"], "a change of plan in this store is for the store")
    }

    func testNothingIsBoughtUntilWhatTheyHaveIsKnown() async {
        open = nil
        let desk = desk()
        await desk.buy(pro)
        XCTAssertEqual(desk.reason, .unknown)
        XCTAssertEqual(shop.log, [], "they may be paying in another store")
    }

    func testSomebodySignedOutIsAskedToSignIn() async {
        account = nil
        let desk = desk()
        await desk.buy(pro)
        XCTAssertEqual(desk.reason, .signedOut)
        await desk.restore()
        XCTAssertEqual(desk.reason, .signedOut)
        XCTAssertEqual(shop.log, [])
    }

    func testSomebodyWhoHasPaidIsNeverToldNoBecauseAReadFailed() async {
        shop.result = .bought(purchase())
        answers = [said("granted")]
        let desk = desk()
        await desk.read()
        XCTAssertEqual(desk.entitlements, [])
        open = nil
        await desk.buy(pro)
        XCTAssertEqual(desk.phase, .done)
        XCTAssertNil(desk.entitlements, "nobody can say until it is read")
    }

    func testCancellingLeavesNothingBehind() async {
        let desk = desk()
        await desk.buy(pro)
        XCTAssertEqual(desk.phase, .idle)
        XCTAssertNil(desk.message)
        XCTAssertTrue(sent.isEmpty)
    }

    func testAnApprovalThatComesLateGoesToWhoeverAsked() async {
        shop.result = .waiting
        let desk = desk()
        await desk.buy(pro, credit: ["offering_key": .string("first")])
        XCTAssertEqual(desk.phase, .waiting)
        // Somebody else signs in before the yes.
        account = "8"
        desk.forget()
        shop.unclosed = [purchase()]
        await desk.sendOpen()
        XCTAssertTrue(sent.isEmpty, "it would give them what the other paid for")
        account = "7"
        answers = [said("granted")]
        await desk.sendOpen()
        XCTAssertEqual(sent.first?.credit, ["offering_key": .string("first")])
        XCTAssertEqual(shop.log.last, "close t1")
    }

    func testAPurchaseStampedForSomebodyElseWaitsForThem() async {
        open = [["key": .string("a"), "active": .bool(false), "account_stamp": .string("AA")]]
        shop.unclosed = [purchase(stamped: "bb")]
        let desk = desk()
        await desk.sendOpen()
        XCTAssertTrue(sent.isEmpty, "nobody has said who is here yet")
        await desk.read()
        await desk.sendOpen()
        XCTAssertTrue(sent.isEmpty)
        shop.unclosed = [purchase(stamped: "aa")]
        await desk.sendOpen()
        XCTAssertEqual(sent.count, 1)
        shop.result = .cancelled
        await desk.buy(.init(product: "other", group: "1"))
        XCTAssertEqual(shop.stamp, "AA", "and what they buy is stamped as theirs")
    }

    func testAnOfferOpenedLaterNeverTakesTheCredit() async {
        shop.result = .bought(purchase())
        await desk().buy(pro, credit: ["offering_key": .string("first")])
        // They look at another plan, and leave it. Then the first has its answer.
        shop.result = .cancelled
        let reopened = desk(kept ?? .init())
        await reopened.buy(.init(product: "other", group: "1"), credit: ["offering_key": .string("second")])
        await reopened.sendOpen()
        XCTAssertEqual(sent.map { $0.credit["offering_key"] }, [.string("first"), .string("first")])
    }

    func testOnePurchaseHandedOverTwiceIsSentOnce() async {
        shop.unclosed = [purchase()]
        answers = [said("granted"), said("granted")]
        let desk = desk()
        async let one: Void = desk.sendOpen()
        async let two: Void = desk.sendOpen()
        _ = await (one, two)
        XCTAssertEqual(sent.count, 1)
    }

    func testSigningOutWhileItIsSentClosesNothing() async {
        shop.unclosed = [purchase()]
        let desk = CmsSubscriptionDesk(store: shop, server: .init(
            account: { [unowned self] in account },
            confirm: { [unowned self] _, _ in account = nil; return said("granted") },
            entitlements: { [] }))
        await desk.sendOpen()
        XCTAssertEqual(shop.log, [])
        XCTAssertEqual(shop.unclosed.count, 1)
    }

    func testARenewalTheStoreHandsOverIsSentAndNobodyIsTold() async {
        answers = [said("granted"), said("granted")]
        let desk = desk()
        desk.listen()
        shop.give(purchase("t2", first: false))
        shop.give(purchase("t3", first: false, ended: true))
        for _ in 0..<200 where shop.log.count < 4 { await Task.yield() }
        XCTAssertEqual(shop.log, ["confirm t2", "close t2", "confirm t3", "close t3"])
        XCTAssertEqual(desk.phase, .idle)
        desk.stop()
    }

    func testRestoring() async {
        let desk = desk()
        await desk.restore()
        XCTAssertEqual(desk.reason, .nothing)
        shop.reachable = false
        shop.has = [purchase()]
        answers = [said("granted")]
        await desk.restore()
        XCTAssertEqual(shop.log.suffix(4), ["ask the store", "read the phone", "confirm t1", "close t1"])
        XCTAssertEqual(desk.phase, .done)
    }

    func testAFailedReadKeepsTheLastAnswer() async {
        open = [["key": .string("*"), "active": .bool(true)]]
        let desk = desk()
        await desk.read()
        open = nil
        await desk.read()
        XCTAssertEqual(desk.entitlements?.count, 1)
        account = nil
        await desk.read()
        XCTAssertNil(desk.entitlements, "signing out leaves nothing")
    }
}
