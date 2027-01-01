import Foundation
import RipulCmsCore
#if canImport(UIKit)
import UIKit
#endif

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

/// `{ store: 'choose' }` on a plan, `{ store: 'purchase' }`, `{ store: 'offer' }`, `{ store: 'redeem' }`,
/// `{ store: 'restore' }`, `{ store: 'manage' }` and `{ store: 'retry' }`. `plan` names the plan to choose or buy: unset is
/// the row's own, or the one that is chosen.
package enum CmsStoreAction: Equatable {
    case choose(String), purchase(String), restore, manage
    /// Opens the paywall for an occasion the server knows, whatever the person has. A page of its own for one says so itself
    /// (`CmsPage.sells`).
    case offer(placement: String, source: String)
    /// The store's own page for a code.
    case redeem
    /// Tries again what didn't get an answer: a payment being confirmed, or plans that didn't load.
    case retry

    init?(_ o: [String: CmsJSON]) {
        let plan = o.string("plan").flatMap { $0.isEmpty ? nil : $0 } ?? "{product_id}"
        switch o.string("store") {
        case "choose"?: self = .choose(plan)
        case "purchase"?: self = .purchase(plan)
        case "restore"?: self = .restore
        case "manage"?: self = .manage
        case "redeem"?: self = .redeem
        case "offer"?:
            func said(_ key: String) -> String? { o.string(key).flatMap { $0.isEmpty ? nil : $0 } }
            self = .offer(placement: said("placement") ?? "in_app", source: said("source") ?? "")
        case "retry"?: self = .retry
        default: return nil
        }
    }
}

/// `needs: { entitlement, source?, placement?, grantedBy? }` on an action: it goes ahead for somebody entitled, and opens
/// the paywall, told what was wanted, for somebody who isn't.
package struct CmsNeed: Equatable {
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
    /// The page they are buying on: the paywall, or one that sells for an occasion of its own.
    private var sellingPage: String
    private var plans: [CmsJSON]?
    private var offering: Row = [:]
    private var products: [CmsSubscriptions.Product]?
    private var failed = false
    private var offers: [Row] = []
    private var loading: Task<Void, Never>?
    /// What they could use when that was last known.
    private var had: Set<String>?
    private var readAt = Date.distantPast
    /// How long to wait before each time the store is asked again for prices it didn't give, in seconds.
    var pauses: [Double] = [1.5, 3, 5, 10]
    /// The paywall that is opening has its plans and prices already.
    private var isRead = false
    /// How long a paywall that opens by itself lets what follows a save settle, and how long it may take in all, in seconds.
    var itself = (settles: 1.0, takes: 6.0)
    /// Whether nothing is open over the pages (`CmsMoment`). A check says so itself.
    var isQuiet: @MainActor () -> Bool = { CmsMoment.isQuiet }

    init(site: CmsSubscriptions, setup: CmsSellingSetup?, runtime: CmsRuntime) {
        self.site = site
        self.runtime = runtime
        sellingPage = site.paywall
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
            },
            sign: site.signature.map { slug in { [weak runtime] in await runtime?.selling?.signature(slug, product: $0, offer: $1, stamp: $2) } }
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
        if case .openPage(site.paywall, _, _, _)? = wanted.action?.inner { next?.action = nil }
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

    /// Opens what the lock was on: a page, or a form for them to fill in. A change to a record isn't made by itself after
    /// a purchase: that waits for a tap.
    private func carryOn(_ wanted: Next) {
        guard let runtime else { return }
        if let page = wanted.page { return runtime.navigate(toPage: page.pageSlug, params: page.params) }
        guard let action = wanted.action else { return }
        switch action.inner {
        case .openPage, .openTab, .openModal, .openWeb, .openFile, .openSidebar:
            CmsItemActionRunner().perform(action, label: "", row: wanted.row, query: wanted.query, runtime: runtime, openURL: { _ in })
        case .openForm(let form):
            runtime.formAsked.value = .init(mutation: form.mutationSlug, pressed: form, row: wanted.row)
        case .run(let mutation, let inputs, _) where inputs.isEmpty:
            let form = CmsSiteLinks.Form(mutation: mutation)
            if CmsSiteLinks.presents(form, runtime.mutationDefs[mutation]) != nil { runtime.formAsked.value = form }
        default: break
        }
    }

    // MARK: The paywall

    /// The paywall page is about to open: what is on offer is read afresh, so a change on the server shows at once.
    func opening(on page: String? = nil) {
        if !fromLock {
            ask = Ask()
            next = nil
        }
        fromLock = false
        sellingPage = page ?? site.paywall
        desk.settle()
        if !isRead { load() }
        isRead = false
    }

    /// Opens the paywall without a tap (`CmsAfterOffer`). It is never shown to somebody who has the plan, or while nobody
    /// can say; nor with a payment waiting; nor more often than the offer allows; nor over what they have gone on to
    /// meanwhile. It opens with its plans and prices in it. `otherwise` runs where there is nothing to show them.
    func offerItself(_ offer: CmsAfterOffer, otherwise: @escaping @MainActor () -> Void) {
        guard store != nil, pretend == nil, !desk.isBusy, desk.phase != .waiting, desk.phase != .kept, let runtime, let account = self.account(),
              CmsSubscriptions.answer(desk.entitlements?.map(CmsJSON.object), key: offer.unless) == .no else { return otherwise() }
        let its = Ask(source: offer.source, placement: offer.placement), begun = Date()
        ask = its
        next = nil
        load()
        let reading = loading
        Task {
            // What closes or opens after the save goes first, while the plans are read.
            try? await Task.sleep(nanoseconds: UInt64(itself.settles * 1_000_000_000))
            let page = runtime.currentPageSlug, isClear = await CmsMoment.comes(within: itself.takes - itself.settles, isQuiet: isQuiet)
            await reading?.value
            // They have gone on to something else, or it took too long: the moment has passed.
            guard isClear, ask == its, loading == reading, runtime.currentPageSlug == page, page != site.paywall, isQuiet(),
                  Date().timeIntervalSince(begun) < itself.takes else { return }
            let key = CmsSubscriptions.text(offering["key"]), name = key.isEmpty ? offer.placement : key
            let shown = CmsSellingMemory.shown(account: account, cmsId: runtime.cmsId)
            guard !offers.isEmpty, CmsSubscriptions.mayShowItself(offering, shown: shown[name] ?? []) else { return otherwise() }
            fromLock = true
            isRead = true
            runtime.navigate(toPage: site.paywall)
            CmsSellingMemory.keep(shown.merging([name: (shown[name] ?? []) + [begun]]) { _, new in new }, account: account, cmsId: runtime.cmsId)
            guard let seen = offer.seen else { return }
            _ = await runtime.runMutationResult(seen, params: CmsRuntime.textParams(asked.merging(["offer": .string(key)]) { _, new in new }))
        }
    }

    /// A page is about to open, whatever asked for it. For one that sells for an occasion of its own (`CmsPage.sells`), what
    /// is on offer for that is read afresh.
    func opening(_ slug: String, among pages: [CmsPage]) {
        if let page = pages.first(where: { $0.slug == slug }) { opening(page) }
    }

    func opening(_ page: CmsPage) {
        guard let its = ask(of: page) else { return }
        ask = its
        next = nil
        fromLock = true
        opening(on: page.slug)
    }

    /// The same, for a page that is on screen by another way than being opened: a tab's own, one being designed, or one
    /// somebody has come back to from the paywall. Coming back from anywhere else keeps the plan they had chosen.
    func shown(_ page: CmsPage) {
        if let its = ask(of: page), sellingPage != page.slug || ask != its { opening(page) }
    }

    /// The paywall is told what opened it, so nothing it says itself counts.
    private func ask(of page: CmsPage) -> Ask? {
        guard page.slug != site.paywall, let o = page.sells?.objectValue, let placement = o.string("placement"), !placement.isEmpty else { return nil }
        return Ask(source: o.string("source") ?? "", placement: placement)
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

    /// What the paywall is open for, as the site's queries are told it.
    private var asked: Row { ["placement": .string(ask.placement), "entitlement": .string(ask.entitlement), "source": .string(ask.source)] }

    /// The server's signature for one of the store's offers, for this purchase by this person.
    private func signature(_ slug: String, product: String, offer: String, stamp: String?) async -> Row? {
        if pretend != nil { return ["sample": .bool(true)] }
        let about: Row = ["product_id": .string(product), "offer_id": .string(offer), "account_stamp": .string(stamp ?? "")]
        return await runtime?.readAside(slug, params: CmsRuntime.textParams(asked.merging(about) { _, new in new }))?.first
    }

    private func load() {
        loading?.cancel()
        readAt = Date()
        plans = nil
        products = nil
        offering = [:]
        failed = false
        runtime?.setSelectedRows(CmsSubscriptions.offersQuery, rows: [])
        publish()
        let told = CmsRuntime.textParams(asked)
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
        state["opens_it"] = .bool(CmsSubscriptions.opens(plan, ask.entitlement))
        runtime.setHostQuery(CmsSubscriptions.stateQuery, rows: [state])
    }

    // MARK: Buying

    func perform(_ action: CmsStoreAction, row: Row?) {
        if case .offer(let placement, let source) = action {
            next = nil
            ask = Ask(source: source, placement: placement)
            fromLock = true
            runtime?.navigate(toPage: site.paywall)
            return
        }
        guard store != nil else {
            // What somebody pays Apple for can still be changed: Apple's page for it isn't the app's.
            if case .manage = action { Task { await desk.manage() } }
            else { runtime?.showWarning("You can’t buy or change a plan here. Open the app itself to do that.") }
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
        case .redeem:
            if pretend != nil { runtime?.showNotice(CmsSubscriptions.sampleBuy) } else { Task { await desk.redeem() } }
        case .offer: break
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
        let has = desk.entitlements.map { Set($0.filter { CmsSubscriptions.isOn($0["active"]) }.map { CmsSubscriptions.text($0["key"]) }) }
        // Bought here, or on another phone: a page may name their plan, or show what it opens, by a read of its own.
        if let had, let has, had != has { runtime?.askAgain(keepingChoices: true) }
        if let has { had = has }
        guard desk.phase == .done, let runtime else { return }
        if keeps, let account = account(), let rows = desk.entitlements { CmsSellingMemory.keep(rows, account: account, cmsId: runtime.cmsId) }
        let wanted = next, said = desk.message
        next = nil
        // One approved hours later finds them somewhere else, and leaves them there.
        let watching = runtime.close(page: sellingPage)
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

/// An app that can't take a payment. Somebody can still be paying Apple for what it opens (in another app of the site's), and
/// Apple has one page for all of that.
struct CmsNoStore: CmsSubscriptionStore {
    let name = ""
    func products(_ ids: [String]) async throws -> [CmsSubscriptions.Product] { [] }
    func renewing() async -> [CmsSubscriptions.Renewing]? { nil }
    func buy(_ product: String, stamp: String?, offer: CmsSubscriptions.Row) async -> CmsPurchaseResult { .cancelled }
    func open() async -> [CmsPurchase] { [] }
    func handedOver() -> AsyncStream<CmsPurchase> { AsyncStream { $0.finish() } }
    func owned(asking: Bool) async throws -> [CmsPurchase] { [] }
    func close(_ purchase: CmsPurchase) async {}
    @MainActor func manage() async {
        #if canImport(UIKit)
        if let page = URL(string: "https://apps.apple.com/account/subscriptions") { _ = await UIApplication.shared.open(page) }
        #endif
    }
}

/// What is kept on the phone for a site that sells: who began each purchase, and the last answer about what the person
/// may use, for when there is no signal.
enum CmsSellingMemory {
    struct Kept: Codable { var account: String; var rows: [CmsSubscriptions.Row]; var at: Date }

    private static let writes = DispatchQueue(label: "ripul.cms.selling", qos: .utility)
    private static func purchasesKey(_ cmsId: String) -> String { "ripul.cms.purchases:\(cmsId)" }
    private static func shownKey(_ account: String, _ cmsId: String) -> String { "ripul.cms.offered:\(cmsId):\(account)" }
    private static func entitlementsKey(_ cmsId: String) -> String { "ripul.cms.entitlements:\(cmsId)" }

    static func purchases(_ cmsId: String) -> CmsPurchaseMemory { read(purchasesKey(cmsId)) ?? .init() }

    static func keep(_ memory: CmsPurchaseMemory, cmsId: String) { write(memory, purchasesKey(cmsId)) }

    /// When each offer opened by itself for this person, by its key.
    static func shown(account: String, cmsId: String) -> [String: [Date]] { read(shownKey(account, cmsId)) ?? [:] }

    static func keep(_ shown: [String: [Date]], account: String, cmsId: String) { write(shown, shownKey(account, cmsId)) }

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
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil } // main-thread-ok: once as a site that sells opens, and as a paywall opens by itself, a few hundred bytes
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
