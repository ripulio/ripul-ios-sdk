import Foundation
import RipulCmsCore

/// What an app gives the engine so a site can sell through it (`CmsClientConfig.selling`).
public struct CmsSellingSetup {
    /// The store. Nil in an app that can't take a payment: the site's pages still draw, and buying says so.
    public var store: CmsSubscriptionStore?
    /// Who is signed in, nil when nobody is. It is kept beside a purchase begun on this phone, so that one is never sent
    /// as somebody else's.
    public var account: @MainActor () -> String?
    /// Stands in for the site's server, where its paywall is being designed.
    var pretend: CmsPretendServer?

    public init(store: CmsSubscriptionStore?, account: @escaping @MainActor () -> String?) {
        self.store = store
        self.account = account
    }

    /// For a screen where a site is being designed: its own plans, or two made up when it offers none, at sample prices.
    /// Whoever is there starts with no plan, or with `theirOwn` what the site's server says they have. "Buying" one opens
    /// what it opens, and "managing" it ends it. No money, no store and no record of the site's.
    @MainActor public static func samples(theirOwn: Bool = false) -> Self {
        let server = CmsPretendServer(opens: theirOwn ? nil : [])
        var setup = Self(store: CmsSampleStore(server: server), account: { "sample" })
        setup.pretend = server
        return setup
    }
}

/// What somebody has bought on a screen where nothing is for sale.
@MainActor final class CmsPretendServer {
    /// Nil until something is bought there, when the site's own server is asked.
    var opens: [CmsSubscriptions.Row]?
    init(opens: [CmsSubscriptions.Row]?) { self.opens = opens }
}

/// A store with sample prices, that takes no money.
struct CmsSampleStore: CmsSubscriptionStore {
    let server: CmsPretendServer
    let name = "sample"
    func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] { [] }
    func renewing() async -> [CmsSubscriptions.Renewing]? { [] }
    func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult {
        let opens = CmsSubscriptions.listed(offer["entitlements"])
        await MainActor.run {
            server.opens = (opens.isEmpty ? [CmsSubscriptions.everything] : opens).map { ["key": .string($0), "active": .bool(true), "store": .string("sample")] }
        }
        return .bought(CmsPurchase(id: UUID().uuidString, original: "sample", product: product, first: true, bought: Date()))
    }
    func open() async -> [CmsPurchase] { [] }
    func handedOver() -> AsyncStream<CmsPurchase> { AsyncStream { $0.finish() } }
    func owned(asking: Bool) async throws -> [CmsPurchase] { [] }
    func close(_ purchase: CmsPurchase) async {}
    func manage() async { await MainActor.run { server.opens = [] } }
}

/// `{ store: 'choose' }` on a plan, `{ store: 'purchase' }`, `{ store: 'restore' }`, `{ store: 'manage' }` and
/// `{ store: 'retry' }`. `plan` names the plan to choose or buy: unset is the row's own, or the one that is chosen.
enum CmsStoreAction: Equatable {
    case choose(String), purchase(String), restore, manage
    /// Tries again what didn't get an answer: a payment being confirmed, or plans that didn't load.
    case retry

    init?(_ o: [String: CmsJSON]) {
        let plan = o.string("plan").flatMap { $0.isEmpty ? nil : $0 } ?? "{product_id}"
        switch o.string("store") {
        case "choose"?: self = .choose(plan)
        case "purchase"?: self = .purchase(plan)
        case "restore"?: self = .restore
        case "manage"?: self = .manage
        case "retry"?: self = .retry
        default: return nil
        }
    }
}

/// `needs: { entitlement, source?, placement?, grantedBy? }` on an action: it goes ahead for somebody entitled, and opens
/// the paywall, told what was wanted, for somebody who isn't.
struct CmsNeed: Equatable {
    var entitlement: String
    /// What was tapped, for a server that chooses its offer by it.
    var source: String?
    var placement: String?
    /// The column of the row that lists what the record itself opens.
    var grantedBy: String?

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let entitlement = o.string("entitlement"), !entitlement.isEmpty else { return nil }
        self.entitlement = entitlement
        source = o.string("source")
        placement = o.string("placement")
        grantedBy = o.string("grantedBy")
    }
}

/// A site's subscriptions while it is open: its plans with the store's prices, what the person may use, and the purchase
/// they are making, each published as rows any block can draw (`host:store_offers`, `host:entitlements`, `host:store_state`).
@MainActor
final class CmsSelling {
    typealias Row = CmsSubscriptions.Row

    /// What the paywall was opened for. The server chooses its offer by it.
    private struct Ask: Equatable { var entitlement = "", source = "", placement = "in_app" }
    /// What the person was doing when a lock stopped them: an action, or opening a page that says itself what it needs.
    private struct Next { var need: CmsNeed; var action: CmsCardAction?; var row: Row?; var query: String?; var page: CmsRuntime.PageNavigation? }

    let site: CmsSubscriptions
    private let store: CmsSubscriptionStore?
    private let desk: CmsSubscriptionDesk
    private let account: @MainActor () -> String?
    private let pretend: CmsPretendServer?
    /// Whether anything about this person's plan is kept on the phone.
    private let keeps: Bool
    private weak var runtime: CmsRuntime?
    private var ask = Ask()
    private var next: Next?
    private var fromLock = false
    private var plans: [CmsJSON]?
    private var offering: Row = [:]
    private var products: [CmsSubscriptions.Product]?
    private var failed = false
    private var offers: [Row] = []
    private var loading: Task<Void, Never>?
    private var readAt = Date.distantPast
    /// How long to wait before each time the store is asked again for prices it didn't give, in seconds.
    var pauses: [Double] = [1.5, 3, 5, 10]

    init(site: CmsSubscriptions, setup: CmsSellingSetup?, runtime: CmsRuntime) {
        self.site = site
        self.runtime = runtime
        let cmsId = runtime.cmsId, keeps = setup != nil && setup?.pretend == nil
        self.keeps = keeps
        let account: @MainActor () -> String? = setup?.account ?? { nil }
        store = setup?.store
        self.account = account
        let pretend = setup?.pretend
        self.pretend = pretend
        desk = CmsSubscriptionDesk(store: setup?.store ?? CmsNoStore(), server: .init(
            account: account,
            confirm: { [weak runtime] purchase, credit in
                if pretend != nil { return .object(["outcome": .string("granted"), "message": .string(CmsSubscriptions.sampleBuy)]) }
                var told = credit.filter { $0.value.objectValue == nil && $0.value.arrayValue == nil }
                told.merge(purchase.told(store: setup?.store?.name ?? "")) { _, own in own }
                // No answer and a refusal to answer are the same here: the payment is kept and sent again.
                guard case .success(let result)? = await runtime?.runMutationResult(site.confirm, params: CmsRuntime.textParams(told)) else { return nil }
                return result
            },
            entitlements: { [weak runtime] in
                if let opens = pretend?.opens { return opens }
                return await runtime?.readAside(site.entitlements)
            }
        ), memory: keeps ? CmsSellingMemory.purchases(cmsId) : .init())
        if keeps { desk.remember = { CmsSellingMemory.keep($0, cmsId: cmsId) } }
        desk.changed = { [weak self] in self?.changed() }
    }

    /// The site has opened: what the person may use, then any purchase the server never answered for.
    func start() {
        if keeps, let account = account(), let kept = CmsSellingMemory.entitlements(site, account: account, cmsId: runtime?.cmsId ?? "") {
            desk.start(with: kept)
        }
        publish()
        Task { await catchUp() }
        if store != nil { desk.listen() }
    }

    /// The app has come back, or somebody has signed in.
    func catchUp() async {
        await desk.read()
        if keeps, let account = account(), let rows = desk.entitlements, let cmsId = runtime?.cmsId {
            CmsSellingMemory.keep(rows, account: account, cmsId: cmsId)
        }
        if store != nil { await desk.sendOpen() }
    }

    func stop() {
        loading?.cancel()
        desk.stop()
    }

    // MARK: The lock

    private func answer(_ need: CmsNeed, row: Row?) -> CmsSubscriptions.Answer {
        answer(need, granted: need.grantedBy.flatMap { CmsPrimitives.rowValue(row, $0) })
    }

    func answer(_ need: CmsNeed, granted: CmsJSON?) -> CmsSubscriptions.Answer {
        CmsSubscriptions.answer(desk.entitlements?.map(CmsJSON.object), key: need.entitlement, granted: granted)
    }

    /// Whether an action may go ahead now. When it may not, the paywall opens. When nobody can say, it is asked again
    /// first: somebody who may be paying isn't shown a paywall because a read failed.
    func allows(_ need: CmsNeed, row: Row?, then action: CmsCardAction?, query: String?) -> Bool {
        allows(Next(need: need, action: action, row: row, query: query))
    }

    /// Whether a page may open now (`CmsPage.needs`).
    func allows(_ need: CmsNeed, page: CmsRuntime.PageNavigation) -> Bool {
        allows(Next(need: need, page: page))
    }

    private func allows(_ wanted: Next) -> Bool {
        switch answer(wanted.need, row: wanted.row) {
        case .yes: return true
        case .no: offer(wanted)
        case .unknown:
            Task {
                await desk.read()
                switch answer(wanted.need, row: wanted.row) {
                case .yes: carryOn(wanted)
                case .no: offer(wanted)
                case .unknown: runtime?.showWarning("We couldn’t check your plan. Check your connection and try again.")
                }
            }
        }
        return false
    }

    private func offer(_ wanted: Next) {
        next = wanted
        // A card that says something is locked opens the paywall itself. That is not what they were doing.
        if case .openPage(site.paywall, _, _)? = wanted.action { next?.action = nil }
        runtime?.navigate(toPage: about(wanted.need))
    }

    /// The paywall for a field in a form. It opens over a form that is a page, which is there again afterwards. Over one
    /// in a sheet it is drawn by the form, since a page would open behind it.
    func offer(for need: CmsNeed) { offer(Next(need: need)) }
    func offerInPlace(for need: CmsNeed) {
        next = nil
        _ = about(need)
        opening()
    }

    /// Notes what the paywall is about to open for, and answers its page.
    private func about(_ need: CmsNeed) -> String {
        ask = Ask(entitlement: need.entitlement, source: need.source ?? "", placement: need.placement ?? "feature_gate")
        fromLock = true
        return site.paywall
    }

    /// Opens what the lock was on. A change to a record isn't made by itself after a purchase: that waits for a tap.
    private func carryOn(_ wanted: Next) {
        guard let runtime else { return }
        if let page = wanted.page { return runtime.navigate(toPage: page.pageSlug, params: page.params) }
        guard let action = wanted.action else { return }
        switch action {
        case .openPage, .openTab, .openModal, .openWeb, .openFile, .openSidebar:
            CmsItemActionRunner().perform(action, label: "", row: wanted.row, query: wanted.query, runtime: runtime, openURL: { _ in })
        default: break
        }
    }

    // MARK: The paywall

    /// The paywall page is about to open: what is on offer is read afresh, so a change on the server shows at once.
    func opening() {
        if !fromLock {
            ask = Ask()
            next = nil
        }
        fromLock = false
        desk.settle()
        load()
    }

    /// A page asks for one of these rows. The plans are read for the first that wants them, and again for one opened a
    /// while later by another way than a lock (a link, a tab).
    func wanted(_ slug: String) {
        guard slug != CmsSubscriptions.entitlementsQuery, !desk.isBusy else { return }
        if loading == nil || Date().timeIntervalSince(readAt) > 300 { load() }
    }

    static func owns(_ slug: String) -> Bool {
        [CmsSubscriptions.offersQuery, CmsSubscriptions.entitlementsQuery, CmsSubscriptions.stateQuery].contains(slug)
    }

    /// Somebody chose another plan: the words beside it are about that one.
    func chosen() { publish() }

    private func load() {
        loading?.cancel()
        readAt = Date()
        plans = nil
        products = nil
        offering = [:]
        failed = false
        runtime?.setSelectedRows(CmsSubscriptions.offersQuery, rows: [])
        publish()
        let told = CmsRuntime.textParams(["placement": .string(ask.placement), "entitlement": .string(ask.entitlement), "source": .string(ask.source)])
        loading = Task { [weak self, site, store] in
            guard let runtime = self?.runtime else { return }
            let about = site.offering.map { slug in Task { await runtime.readAside(slug, params: told) } }
            var plans = await runtime.readAside(site.catalogue, params: told)
            var offering = await about?.value?.first ?? [:]
            guard !Task.isCancelled, let self else { return }
            if pretend != nil {
                if plans?.isEmpty != false { plans = CmsSubscriptions.samplePlans.compactMap(\.objectValue) }
                if CmsSubscriptions.text(offering["headline"]).isEmpty { offering.merge(CmsSubscriptions.sampleOffering) { _, sample in sample } }
                self.plans = plans?.map(CmsJSON.object)
                self.offering = offering
                products = CmsSubscriptions.sampleProducts(self.plans ?? []) { $0.formatted(.currency(code: "GBP")) }
                return publish()
            }
            self.plans = plans?.map(CmsJSON.object)
            self.offering = offering
            failed = plans == nil
            publish()
            let ids = (plans ?? []).map { CmsSubscriptions.text($0["product_id"]) }.filter { !$0.isEmpty }
            guard !ids.isEmpty else { return }
            var products = try? await store?.products(ids)
            // A store's first answers after the app opens can be empty ones, so it is asked again, a little later each
            // time. Halfway the page says the plans didn't load. They still appear by themselves when they come.
            for (i, pause) in pauses.enumerated() where store != nil && products?.isEmpty != false {
                if i == pauses.count / 2 {
                    self.products = []
                    publish()
                }
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                guard !Task.isCancelled else { return }
                products = try? await store?.products(ids)
            }
            guard !Task.isCancelled else { return }
            self.products = products ?? []
            publish()
        }
    }

    /// The plan somebody chose, or the one the offer starts on.
    private var chosenPlan: Row? {
        let picked = runtime?.selectedRow(CmsSubscriptions.offersQuery)?["product_id"]
        return offers.first { $0["product_id"] == picked } ?? offers.first { $0["is_default"] == .bool(true) }
    }

    private func publish() {
        guard let runtime else { return }
        offers = products.map { CmsSubscriptions.offers(plans ?? [], products: $0, first: offering["default_product_id"]) } ?? []
        let plan = chosenPlan
        runtime.setHostQuery(CmsSubscriptions.offersQuery, rows: offers.map {
            $0.merging(["chosen": .bool($0["product_id"] == plan?["product_id"])]) { _, chosen in chosen }
        })
        // No answer isn't the same as nothing: until there is one, nobody can say what is locked.
        if let open = desk.entitlements { runtime.setHostQuery(CmsSubscriptions.entitlementsQuery, rows: open) }
        else { runtime.setHostQueryWaiting(CmsSubscriptions.entitlementsQuery) }

        // The chosen plan's row, the offer's own words about it, and how the purchase stands.
        var state = plan ?? [:]
        state.merge(offering.mapValues { value -> CmsJSON in
            guard case .string = value else { return value }
            return CmsSubscriptions.line(value, offer: plan ?? [:]).map(CmsJSON.string) ?? .null
        }) { _, offer in offer }
        state.merge(desk.row) { _, own in own }
        let plansState = store == nil ? .noStore : failed ? .unavailable : CmsSubscriptions.plansState(plans, products: products)
        state["plans"] = .string(plansState.rawValue)
        state["entitlement"] = ask.entitlement.isEmpty ? .null : .string(ask.entitlement)
        state["source"] = ask.source.isEmpty ? .null : .string(ask.source)
        // Whether the plan that is chosen opens what was tapped, so a cheaper one can say that it doesn't.
        let opens = CmsSubscriptions.listed(plan?["entitlements"])
        state["opens_it"] = .bool(plan == nil || ask.entitlement.isEmpty || opens.contains(ask.entitlement) || opens.contains(CmsSubscriptions.everything))
        runtime.setHostQuery(CmsSubscriptions.stateQuery, rows: [state])
    }

    // MARK: Buying

    func perform(_ action: CmsStoreAction, row: Row?) {
        guard store != nil else {
            runtime?.showWarning("You can’t buy or change a plan here. Open the app itself to do that.")
            return
        }
        switch action {
        case .choose(let named):
            if !desk.isBusy, let plan = self.plan(named, row: row) { runtime?.setSelectedRows(CmsSubscriptions.offersQuery, rows: [plan]) }
        case .purchase(let named):
            guard let offer = self.plan(named, row: row) ?? chosenPlan,
                  let product = products?.first(where: { $0.id == CmsSubscriptions.text(offer["product_id"]) }) else { return }
            let credit = offering["credit"]?.objectValue ?? [:]
            Task { await desk.buy(.init(product: product.id, group: product.group), offer: offer, credit: credit) }
        case .restore: Task { await desk.restore() }
        case .manage: Task { await desk.manage() }
        case .retry:
            let kept = desk.phase == .kept
            if kept { Task { await desk.askAgain() } }
            if !kept || offers.isEmpty { load() }
        }
    }

    private func plan(_ named: String, row: Row?) -> Row? {
        let id = CmsPrimitives.fill(named) { column, _ in CmsPrimitives.text(CmsPrimitives.rowValue(row, column)) } ?? ""
        return offers.first { CmsSubscriptions.text($0["product_id"]) == id }
    }

    private func changed() {
        publish()
        guard desk.phase == .done, let runtime else { return }
        if keeps, let account = account(), let rows = desk.entitlements { CmsSellingMemory.keep(rows, account: account, cmsId: runtime.cmsId) }
        let wanted = next, said = desk.message
        next = nil
        // One approved hours later finds them somewhere else, and leaves them there.
        let watching = runtime.close(page: site.paywall)
        desk.settle()
        if let said { runtime.showNotice(said) }
        if watching, let wanted, answer(wanted.need, row: wanted.row) == .yes { carryOn(wanted) }
    }
}

extension CmsPurchase {
    /// What the site's `confirm` is told about a purchase.
    func told(store: String) -> CmsSubscriptions.Row {
        ["store": .string(store), "transaction_id": .string(id), "original_transaction_id": .string(original), "product_id": .string(product),
         "signed_purchase": .string(signed), "first": .bool(first), "ended": .bool(ended)]
    }
}

/// An app that can't take a payment.
struct CmsNoStore: CmsSubscriptionStore {
    let name = ""
    func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] { [] }
    func renewing() async -> [CmsSubscriptions.Renewing]? { nil }
    func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult { .cancelled }
    func open() async -> [CmsPurchase] { [] }
    func handedOver() -> AsyncStream<CmsPurchase> { AsyncStream { $0.finish() } }
    func owned(asking: Bool) async throws -> [CmsPurchase] { [] }
    func close(_ purchase: CmsPurchase) async {}
    func manage() async {}
}

/// What is kept on the phone for a site that sells: who began each purchase, and the last answer about what the person
/// may use, for when there is no signal.
enum CmsSellingMemory {
    struct Kept: Codable { var account: String; var rows: [CmsSubscriptions.Row]; var at: Date }

    private static let writes = DispatchQueue(label: "ripul.cms.selling", qos: .utility)
    private static func purchasesKey(_ cmsId: String) -> String { "ripul.cms.purchases:\(cmsId)" }
    private static func entitlementsKey(_ cmsId: String) -> String { "ripul.cms.entitlements:\(cmsId)" }

    static func purchases(_ cmsId: String) -> CmsPurchaseMemory { read(purchasesKey(cmsId)) ?? .init() }

    static func keep(_ memory: CmsPurchaseMemory, cmsId: String) { write(memory, purchasesKey(cmsId)) }

    /// The last answer for this person, while it may still be used.
    static func entitlements(_ site: CmsSubscriptions, account: String, cmsId: String, now: Date = Date()) -> [CmsSubscriptions.Row]? {
        guard let kept: Kept = read(entitlementsKey(cmsId)), kept.account == account,
              CmsSubscriptions.stillGood(kept.rows, checkedAt: kept.at, now: now, hours: site.keepOfflineHours) else { return nil }
        return kept.rows
    }

    static func keep(_ rows: [CmsSubscriptions.Row], account: String, cmsId: String) {
        write(Kept(account: account, rows: rows, at: Date()), entitlementsKey(cmsId))
    }

    private static func read<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil } // main-thread-ok: once as a site that sells opens, a few hundred bytes
        return try? JSONDecoder().decode(T.self, from: data) // main-thread-ok: as above
    }

    /// In order, and off the main thread.
    private static func write<T: Encodable>(_ value: T, _ key: String) {
        writes.async {
            guard let data = try? JSONEncoder().encode(value) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
