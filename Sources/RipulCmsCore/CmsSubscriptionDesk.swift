import Foundation

/// A purchase as the store describes it.
public struct CmsPurchase: Equatable, Sendable {
    /// This payment's own id, and the id of the subscription's first.
    public var id: String
    public var original: String
    public var product: String
    /// A first purchase, not a renewal or a change of plan.
    public var first: Bool
    /// The account it was stamped with when it was bought.
    public var stamped: String?
    /// The store's signed copy, for a server that checks that.
    public var signed: String
    /// Refunded or run out. It is sent so the server has it; its answer says nothing about now.
    public var ended: Bool
    public var bought: Date
    public var group: String?

    public init(id: String, original: String, product: String, first: Bool, stamped: String? = nil, signed: String = "",
                ended: Bool = false, bought: Date, group: String? = nil) {
        self.id = id
        self.original = original
        self.product = product
        self.first = first
        self.stamped = stamped
        self.signed = signed
        self.ended = ended
        self.bought = bought
        self.group = group
    }
}

public enum CmsPurchaseResult: Equatable, Sendable {
    case bought(CmsPurchase)
    /// Somebody has to approve it first. The store hands it over when they have.
    case waiting
    case cancelled
    case failed(String)
}

/// The store an app sells through. `RipulSubscriptions` has the App Store's.
public protocol CmsSubscriptionStore: Sendable {
    /// What the site's rows call it: `apple`, `google`.
    var name: String { get }
    /// These products as the store describes them to this person. Throws when it can't be reached.
    func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product]
    /// What it will charge this person for again; nil when it couldn't say.
    func renewing() async -> [CmsSubscriptions.Renewing]?
    /// `offer` is the site's row. With an `offer_id` the plan is bought at that offer of the store's, and `signed` is the
    /// server's signature for it (`key_id`, `nonce`, `signature`, `timestamp`), where the store asks for one.
    func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult
    /// Purchases that haven't been closed.
    func open() async -> [CmsPurchase]
    /// Purchases the store hands over by itself from now on: approvals, renewals, refunds.
    func handedOver() -> AsyncStream<CmsPurchase>
    /// What the person has now, the newest of each group. `asking` checks with the store first, which may ask for a password.
    func owned(asking: Bool) async throws -> [CmsPurchase]
    /// Tells the store the purchase has been delivered. It never hands it over again.
    func close(_ purchase: CmsPurchase) async
    /// The store's own page for changing or ending a subscription.
    func manage() async
    /// The store's own page for a code somebody was given. What it buys is handed over like any other purchase.
    func redeem() async
}

extension CmsSubscriptionStore {
    public func redeem() async {}
}

/// Who began each purchase on this phone and what it is to be credited to, kept between openings.
public struct CmsPurchaseMemory: Codable, Equatable, Sendable {
    struct Begun: Codable, Equatable, Sendable {
        var product: String
        var account: String
        var credit: [String: CmsJSON]
        var at: Date
        var purchase: String?
    }
    var begun: [Begun] = []
    /// Purchases the server says are another account's. Sent again only when somebody asks.
    var held: [String] = []

    public init() {}

    mutating func begin(_ product: String, account: String, credit: [String: CmsJSON], at: Date) {
        begun.removeAll { $0.product == product && $0.account == account && $0.purchase == nil }
        begun.append(Begun(product: product, account: account, credit: credit, at: at))
        begun = begun.suffix(20)
    }

    /// The store has just answered the buying of `product` with this purchase. A change of plan can come back as the payment
    /// somebody made long ago, for the plan they are leaving, which `claim` would never take for this one.
    mutating func took(_ purchase: CmsPurchase, for product: String, account: String) {
        guard let i = begun.lastIndex(where: { $0.purchase == nil && $0.product == product && $0.account == account }) else { return }
        begun[i].purchase = purchase.id
    }

    /// What this purchase was begun as. The first time it is seen, it takes the newest unclaimed beginning of its product,
    /// so an offer opened later never takes the credit.
    mutating func claim(_ purchase: CmsPurchase) -> Begun? {
        if let mine = begun.last(where: { $0.purchase == purchase.id }) { return mine }
        guard let i = begun.lastIndex(where: { $0.purchase == nil && $0.product == purchase.product && $0.at <= purchase.bought.addingTimeInterval(60) })
        else { return nil }
        begun[i].purchase = purchase.id
        return begun[i]
    }
}

/// The order of a purchase: check it won't be a second bill, take the payment, put it on the server's record, and only
/// then tell the store it was delivered.
///
/// A payment is closed on the server's definite answer and nothing else. Until then the store keeps it, through the app
/// closing or a new phone, and it is sent again: a little later, when the app opens or comes back, at sign-in, and on Restore.
@MainActor
public final class CmsSubscriptionDesk {
    public typealias Row = CmsSubscriptions.Row

    public enum Phase: String, Sendable {
        case idle, buying, confirming
        /// Somebody has to approve it.
        case waiting
        /// Paid, and the server hasn't answered. It is sent again by itself.
        case kept
        case done, failed
    }

    /// Why it failed, for a site that has its own words for it.
    public enum Reason: String, Sendable {
        case signedOut = "signed_out", secondBill = "second_bill", elsewhere, unknown, unavailable, offer, store, refused
        case otherAccount = "other_account", nothing
    }

    /// The site's server, as the desk needs it.
    public struct Server {
        /// Who is signed in, nil when nobody is.
        public var account: @MainActor () -> String?
        /// Puts a purchase on record. Nil when there was no answer.
        public var confirm: @MainActor (CmsPurchase, Row) async -> CmsJSON?
        /// What the person may use now. Nil when it couldn't be read.
        public var entitlements: @MainActor () async -> [Row]?
        /// Signs one of the store's offers for this purchase by this person: the product, the offer and their stamp. Nil
        /// for a server that signs none.
        public var sign: (@MainActor (_ product: String, _ offer: String, _ stamp: String?) async -> Row?)?

        public init(account: @escaping @MainActor () -> String?, confirm: @escaping @MainActor (CmsPurchase, Row) async -> CmsJSON?,
                    entitlements: @escaping @MainActor () async -> [Row]?,
                    sign: (@MainActor (_ product: String, _ offer: String, _ stamp: String?) async -> Row?)? = nil) {
            self.account = account
            self.confirm = confirm
            self.entitlements = entitlements
            self.sign = sign
        }
    }

    public private(set) var phase = Phase.idle
    public private(set) var reason: Reason?
    public private(set) var message: String?
    /// The product the phase is about.
    public private(set) var product: String?
    /// The server's last answer, nil until there is one.
    public private(set) var entitlements: [Row]?
    public private(set) var memory: CmsPurchaseMemory

    public var changed: @MainActor () -> Void = {}
    public var remember: @MainActor (CmsPurchaseMemory) -> Void = { _ in }
    /// How long to wait before sending an unanswered purchase again: longer each time.
    public var pauses: [TimeInterval] = [60, 300, 900, 3600]

    private let store: CmsSubscriptionStore
    private let server: Server
    private let now: () -> Date
    private var sending: Set<String> = []
    /// Every purchase seen here and not closed. A store may hand one over as the app opens and leave it off its own
    /// list from then on (Apple's test store does), and it would be forgotten until the app was opened again.
    private var inHand: [CmsPurchase] = []
    private var listening: Task<Void, Never>?
    private var again: Task<Void, Never>?
    private var tries = 0

    public init(store: CmsSubscriptionStore, server: Server, memory: CmsPurchaseMemory = .init(), now: @escaping () -> Date = Date.init) {
        self.store = store
        self.server = server
        self.memory = memory
        self.now = now
    }

    deinit {
        listening?.cancel()
        again?.cancel()
    }

    public var isBusy: Bool { phase == .buying || phase == .confirming }

    /// `host:store_state`, but for how the list of plans stands, which the page's own reading knows.
    public var row: Row {
        ["phase": .string(phase.rawValue), "busy": .bool(isBusy), "reason": reason.map { .string($0.rawValue) } ?? .null,
         "message": message.map(CmsJSON.string) ?? .null]
    }

    private func turn(_ phase: Phase, _ reason: Reason? = nil, _ message: String? = nil) {
        self.phase = phase
        self.reason = reason
        self.message = message
        changed()
    }

    // MARK: Buying

    /// Buys one of the plans on offer. `credit` is what the offer was, so the server can say which one sold it. With it the
    /// server is told `offer_id`, the store's offer it was bought at, and when they were paying already `change_to`, the plan
    /// they chose: the store may then answer with a payment the server has, and only its renewal is new.
    public func buy(_ target: CmsSubscriptions.Renewing, offer: Row = [:], credit: Row = [:]) async {
        guard !isBusy else { return }
        let unanswered = phase == .kept ? product : nil
        product = target.product
        guard let account = server.account() else { return turn(.failed, .signedOut, Self.signInFirst) }
        turn(.buying)
        // Paid for already, and the server hasn't answered: that payment is sent again, and nothing is bought.
        for product in [unanswered, target.product] {
            if let paid = await paid(product) { return await sendAgain(paid) }
        }
        // What they have already is on the server's record. With no answer from it, they may be paying in another store.
        if entitlements == nil { await read() }
        let elsewhere = entitlements?.first {
            let other = CmsSubscriptions.text($0["store"])
            return CmsSubscriptions.isOn($0["active"]) && !other.isEmpty && other != store.name
        }.map { CmsSubscriptions.text($0["store"]) }
        let renewing = entitlements == nil ? nil : await store.renewing()
        switch CmsSubscriptions.check(target, renewing: renewing, elsewhere: elsewhere) {
        case .allow: break
        case .secondBill:
            return turn(.failed, .secondBill, "You already have a subscription that renews separately. Cancel it first, so you’re not charged twice.")
        case .elsewhere:
            return turn(.failed, .elsewhere, "You pay for this through another store. Change your plan there, so you’re not charged twice.")
        case .unknown:
            return turn(.failed, .unknown, "We couldn’t check that a new plan won’t charge you twice. Check your connection and try again.")
        }
        var offer = offer, credit = credit
        let deal = CmsSubscriptions.text(offer["offer_id"])
        if !deal.isEmpty {
            // A signature is for one purchase by one person and doesn't last, so it is asked for now and not with the plans.
            if let sign = server.sign {
                guard let signed = await sign(target.product, deal, stamp), !signed.isEmpty else {
                    return turn(.failed, .offer, "We couldn’t get this offer just now. Check your connection and try again.")
                }
                // Signed for whoever asked. Somebody else signing in meanwhile starts again.
                guard server.account() == account else { return turn(.idle) }
                offer["signed"] = .object(signed)
            }
            credit["offer_id"] = .string(deal)
        }
        if renewing?.isEmpty == false { credit["change_to"] = .string(target.product) }
        memory.begin(target.product, account: account, credit: credit, at: now())
        remember(memory)
        switch await store.buy(target.product, stamp: stamp, offer: offer) {
        case .cancelled: turn(.idle)
        case .waiting: turn(.waiting, nil, "Waiting for approval. You’ll have it as soon as somebody says yes.")
        case .failed(let why): turn(.failed, .store, why)
        case .bought(let purchase):
            memory.took(purchase, for: target.product, account: account)
            show(await send(purchase, asked: true) { self.turn(.confirming) })
        }
    }

    /// The store's own page for a code. What it buys is handed over by the store, and sent like an approval.
    public func redeem() async {
        guard server.account() != nil else { return turn(.failed, .signedOut, Self.signInFirst) }
        await store.redeem()
    }

    /// Somebody asks again about a payment the server hasn't answered for.
    public func askAgain() async {
        guard !isBusy, phase == .kept else { return }
        guard let product else { return await restore() }
        turn(.confirming)
        if let paid = await paid(product) { return await sendAgain(paid) }
        // It has been answered for in the meantime.
        await read()
        turn(.idle)
    }

    /// A payment for this product that hasn't been closed.
    private func paid(_ product: String?) async -> CmsPurchase? {
        guard let product else { return nil }
        return await unclosed().first { $0.product == product && !$0.ended }
    }

    private func unclosed() async -> [CmsPurchase] {
        let listed = await store.open()
        return listed + inHand.filter { mine in !listed.contains { $0.id == mine.id } }
    }

    private func sendAgain(_ purchase: CmsPurchase) async {
        product = purchase.product
        show(await send(purchase, asked: true) { self.turn(.confirming) })
    }

    private static let signInFirst = "Sign in first, so your plan is yours wherever you use it."

    /// What a purchase by this person is stamped with: the server's, so it knows whose it is whoever sends it.
    private var stamp: String? {
        entitlements?.lazy.map { CmsSubscriptions.text($0["account_stamp"]) }.first { !$0.isEmpty }
    }

    // MARK: Sending

    private enum Sent { case outcome(CmsSubscriptions.Outcome, String?), notNow }

    /// Puts one purchase on the server's record, and closes it when the answer is definite. `asked`: somebody here wants
    /// it sent now, so it is theirs.
    private func send(_ purchase: CmsPurchase, asked: Bool, starting: () -> Void = {}) async -> Sent {
        if !inHand.contains(where: { $0.id == purchase.id }) { inHand.append(purchase) }
        guard let account = server.account(), !sending.contains(purchase.id) else { return .notNow }
        let before = memory
        let begun = memory.claim(purchase)
        if memory != before { remember(memory) }
        if !asked {
            guard !memory.held.contains(purchase.id),
                  CmsSubscriptions.maySendUnasked(first: purchase.first, stamped: purchase.stamped, mine: stamp, begunBy: begun?.account, account: account)
            else { return .notNow }
        }
        sending.insert(purchase.id)
        defer { sending.remove(purchase.id) }
        starting()
        // Somebody else's offer sold them nothing: only the buyer's own credit goes with it.
        let answer = CmsSubscriptions.outcome(await server.confirm(purchase, begun?.account == account ? begun?.credit ?? [:] : [:]))
        // Whoever is here now didn't ask. The purchase is as it was, and is sent again for them.
        guard server.account() == account else { return .notNow }
        switch answer.outcome {
        case .granted, .refused:
            await store.close(purchase)
            inHand.removeAll { $0.id == purchase.id }
            memory.held.removeAll { $0 == purchase.id }
            remember(memory)
            if answer.outcome == .granted { await read(stale: true) }
        case .otherAccount:
            if !memory.held.contains(purchase.id) { memory.held.append(purchase.id) }
            remember(memory)
        case .retry:
            sendAgainLater()
        }
        return .outcome(answer.outcome, answer.message)
    }

    private func show(_ sent: Sent) {
        switch sent {
        case .notNow: turn(.kept, nil, "Payment received. We’re still confirming it.")
        case .outcome(.granted, let said): turn(.done, nil, said)
        case .outcome(.refused, let said): turn(.failed, .refused, said ?? "This purchase couldn’t be used.")
        case .outcome(.otherAccount, let said): turn(.failed, .otherAccount, said ?? "This subscription belongs to another account. Sign in with that one to use it.")
        case .outcome(.retry, _): turn(.kept, nil, "Payment received. We’re still confirming it.")
        }
    }

    private func sendAgainLater() {
        guard again == nil, !pauses.isEmpty else { return }
        let pause = pauses[min(tries, pauses.count - 1)]
        tries += 1
        again = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.again = nil
            await self.sendOpen()
        }
    }

    /// Sends every purchase that hasn't been closed: when the app opens or comes back, and at sign-in.
    public func sendOpen() async {
        for purchase in await unclosed() { await handOver(purchase) }
    }

    private func handOver(_ purchase: CmsPurchase) async {
        let sent = await send(purchase, asked: false)
        guard case .outcome(let outcome, _) = sent else { return }
        if outcome != .retry { tries = 0 }
        guard !purchase.ended else { return }
        if purchase.product == product, phase == .waiting || phase == .kept {
            // Somebody is looking at a purchase that was waiting.
            show(sent)
        } else if phase == .idle, outcome == .retry, memory.begun.contains(where: { $0.purchase == purchase.id && $0.account == server.account() }) {
            // They paid before the app was closed, and there's still no answer. They're told that, not offered it again.
            product = purchase.product
            show(sent)
        }
    }

    /// Hears about approvals, renewals and refunds, from now until `stop`. Only a site that sells asks for this.
    public func listen() {
        guard listening == nil else { return }
        let stream = store.handedOver()
        listening = Task { [weak self] in
            for await purchase in stream {
                guard let self else { return }
                await self.handOver(purchase)
            }
        }
    }

    public func stop() {
        listening?.cancel()
        listening = nil
        again?.cancel()
        again = nil
    }

    // MARK: Restoring, managing, reading

    /// Restore Purchases: what the store says the person has, sent as theirs.
    public func restore() async {
        guard !isBusy else { return }
        product = nil
        guard server.account() != nil else { return turn(.failed, .signedOut, Self.signInFirst) }
        turn(.confirming)
        var owned = try? await store.owned(asking: true)
        if owned == nil { owned = try? await store.owned(asking: false) }
        guard let owned else {
            return turn(.failed, .unavailable, "We couldn’t reach the store. Check your connection and try again.")
        }
        var worst: Sent?
        for purchase in owned where !purchase.ended {
            let sent = await send(purchase, asked: true)
            if case .outcome(.granted, _) = sent { return show(sent) }
            if worst == nil { worst = sent }
        }
        if let worst { show(worst) } else { turn(.failed, .nothing, "There’s nothing to restore on this account.") }
    }

    public func manage() async {
        await store.manage()
        await read(stale: true)
    }

    /// Reads what the person may use. With no answer the last one stands, unless it is `stale`: something has just changed
    /// it, and somebody who has paid isn't told no.
    public func read(stale: Bool = false) async {
        guard let account = server.account() else { return forget() }
        let rows = await server.entitlements()
        guard server.account() == account, rows != nil || stale else { return }
        entitlements = rows
        changed()
    }

    /// Starts with the answer kept from last time, while it is still good.
    public func start(with kept: [Row]) {
        guard entitlements == nil else { return }
        entitlements = kept
        changed()
    }

    /// Somebody signed out: nothing about them stays on screen. Their open purchases stay in the store.
    public func forget() {
        entitlements = nil
        product = nil
        turn(.idle)
    }

    /// The page is done with what it was told.
    public func settle() {
        if !isBusy, phase != .waiting, phase != .kept { turn(.idle) }
    }
}
