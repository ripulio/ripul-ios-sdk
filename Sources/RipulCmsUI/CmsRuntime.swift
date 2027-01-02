import Combine
import Foundation
import OSLog
import Observation
import SwiftUI

/// Lightweight `@Observable` drag-coordination channel shared by sibling CMS
/// blocks (e.g. a draggable `richList` and a `filterBar` whose category pills
/// become drop targets). Kept off `CmsRuntime`'s `@Published` properties so
/// starting/ending a drag invalidates only the blocks that read `dragChannel`.
@MainActor
@Observable
public final class CmsDragChannel {
    public var activeGroups: Set<String> = []

    public init() {}

    public func setDragging(_ active: Bool, group: String) {
        guard !group.isEmpty else { return }
        if active {
            if !activeGroups.contains(group) { activeGroups.insert(group) }
        } else {
            if activeGroups.contains(group) { activeGroups.remove(group) }
        }
    }

    public func isDragging(group: String) -> Bool {
        !group.isEmpty && activeGroups.contains(group)
    }
}

private struct CmsHostRefreshActionKey: EnvironmentKey {
    static let defaultValue: (@MainActor () async -> Void)? = nil
}

private struct CmsScrollPerfPathKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var cmsHostRefreshAction: (@MainActor () async -> Void)? {
        get { self[CmsHostRefreshActionKey.self] }
        set { self[CmsHostRefreshActionKey.self] = newValue }
    }

    var cmsScrollPerfPath: String? {
        get { self[CmsScrollPerfPathKey.self] }
        set { self[CmsScrollPerfPathKey.self] = newValue }
    }

}

/// Page-scoped runtime state for the native CMS renderer — the Swift twin of
/// the web's BlockDataContext (query cache + paramSources resolution) +
/// QuerySelectionContext (row selection) + ParameterContext (named typed
/// filter variables). One instance per rendered page.
///
/// Reactive model: control blocks write selections / parameters; the runtime
/// walks the query definitions' `paramSources`, re-resolves bind params for
/// affected queries, and re-runs them after the source-configured debounce
/// (default 300 ms, mirroring the web). Old rows stay visible while a refetch
/// is in flight.
@MainActor
public final class CmsRuntime: ObservableObject {
    public enum QueryState {
        case idle
        case loading
        /// Blocked on an unresolved param — carries the human-readable reason.
        case waiting(String)
        case ok(CmsQueryResult)
        case error(String)
    }

    public let cmsId: String
    public let client: CmsClient
    public let connectivity: CmsConnectivityMonitor
    public let outbox: CmsOfflineOutbox
    @Published public var showOfflineQueueSheet: Bool = false
    /// Viewport-pinned batch action bar published by a `scroll: "page"` `richList`
    /// while local multi-select has selected rows or an in-flight batch operation.
    @Published public var floatingBatchBar: CmsFloatingBatchBar? = nil
    /// Optional mutation executor hook for unit tests; defaults to `client.runSavedMutationResult`.
    public var mutationExecutor: ((String, [String: CmsJSON]?) async throws -> CmsClient.MutationRunResult)?
    /// Optional view executor hook for unit tests; defaults to `client.runView`.
    public var viewExecutor: ((String, String, [String: CmsJSON]?) -> AsyncThrowingStream<CmsJSON, Error>)?
    private var baseQueryResults: [String: CmsQueryResult] = [:]
    private var baseQueryHashes: [String: String] = [:]
    /// Views whose current in-memory rows came from a degraded/partial fallback (e.g. soft-failed offline probe).
    private var partialViews: Set<String> = []
    /// When each view was last asked for (`isOldView`).
    private var viewsAsked: [String: Date] = [:]
    private var connectivitySub: AnyCancellable?
    private var launchBindSub: AnyCancellable?
    private var pagesAskedSub: AnyCancellable?
    /// Retry backoff delays (nanoseconds) when an automatic outbox drain while
    /// online pauses on a transient network error (e.g. DNS still settling right
    /// after Wi-Fi reconnect). Overridable in tests.
    public var outboxTransientRetryDelaysNs: [UInt64] = [2_000_000_000, 5_000_000_000, 10_000_000_000]
    private var outboxRetryTask: Task<Void, Never>?
    private var outboxRetryAttempt: Int = 0
    /// In-flight direct online mutations keyed by `(slug, params)` so rapid
    /// duplicate taps coalesce onto the same request instead of racing a
    /// single-writer backend/workspace lock.
    private var inFlightMutationOutcomes: [String: (UUID, Task<MutationOutcome, Never>)] = [:]
    private var inFlightMutationResults: [String: (UUID, Task<Result<CmsJSON?, CmsMutationRefusal>, Never>)] = [:]
    /// Tail task serializing distinct back-to-back direct online mutations FIFO
    /// so overlapping saves cannot collide with a workspace single-writer lock.
    private var activeDirectMutationTask: Task<Void, Never>?
    private var activeDirectMutationToken: UUID?

    /// What the host app does for a card's `open: { host: <name> }` (`CmsAppView(hostActions:)`).
    public var hostActions: [String: @MainActor () -> Void] = [:]
    /// Parameterised host action handler for `open: { host, params }`, `actionButton` `actionType: "hostAction"`,
    /// and `section.headerAction` / `headerStepper`.
    public var onHostAction: (@MainActor (_ name: String, _ params: [String: CmsJSON]) -> Void)?
    /// Native SwiftUI views supplied by the embedding host app for `hostSlot` blocks, keyed by `slotKey`.
    public var hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:]
    /// Lightweight cross-block drag-coordination channel (not `@Published`).
    public let dragChannel = CmsDragChannel()
    /// Live badge values supplied by the host shell (`CmsShellChrome.badges`),
    /// resolved by `@host.<key>` template tokens on nav items and tabs.
    @Published public var hostBadges: [String: String] = [:]

    /// Generic user-customisable section state (fold / hide / reorder) for keyed `section` blocks.
    @Published public var sectionOrder: [String] = []
    @Published public var hiddenSections: Set<String> = []
    @Published public var foldedSections: Set<String> = []
    @Published public var showingSectionEditor: Bool = false
    /// Optional host callback notified whenever the user folds, hides, reorders, or resets sections.
    public var onSectionLayoutChange: (@MainActor (_ order: [String], _ hidden: Set<String>, _ folded: Set<String>) -> Void)?
    /// Optional `UserDefaults` key prefix for standalone section layout persistence when no host callback manages it.
    public var sectionLayoutStoragePrefix: String?
    /// Tracks which `sectionKey`s have already loaded their persisted fold state.
    private var loadedFoldKeys: Set<String> = []
    /// Non-published cache of `UserDefaults`-persisted initial fold states so reads inside `body`
    /// never mutate `@Published var foldedSections`.
    private var storedFoldDefaults: [String: Bool] = [:]
    /// Keys whose fold state has been explicitly decided by user tap or host layout, overriding `defaultCollapsed`.
    private var explicitFoldKeys: Set<String> = []
    private final class SectionFoldListenerBox {
        weak var owner: AnyObject?
        let onWillToggle: @MainActor (_ sectionKey: String, _ willFold: Bool) -> Void
        init(owner: AnyObject, onWillToggle: @escaping @MainActor (_ sectionKey: String, _ willFold: Bool) -> Void) {
            self.owner = owner
            self.onWillToggle = onWillToggle
        }
    }
    private var sectionFoldListeners: [ObjectIdentifier: SectionFoldListenerBox] = [:]

    public static func isHostQuery(_ slug: String) -> Bool {
        slug.hasPrefix("host:")
    }

    public func canHandleHostAction(_ name: String) -> Bool {
        name == "cms.editSections" || hostActions[name] != nil || onHostAction != nil
    }

    /// Resolve card slots once, just as for a host sheet. Only mutations
    /// need the wire format with each value wrapped in a type descriptor.
    func invokeCardHostAction(_ name: String, params: [String: CmsJSON], row: [String: CmsJSON]?) {
        invokeHostAction(name, params: CmsCards.resolvedInputs(params, row: row))
    }

    public func invokeHostAction(_ name: String, params: [String: CmsJSON] = [:], row: [String: CmsJSON]? = nil) {
        if name == "cms.editSections" {
            if let onHostAction {
                onHostAction(name, params)
            } else {
                showingSectionEditor = true
            }
            return
        }
        if let zeroArg = hostActions[name], params.isEmpty {
            zeroArg()
            return
        }
        if let handler = onHostAction {
            var merged: [String: CmsJSON] = [:]
            for (k, raw) in params {
                let v: CmsJSON
                if let obj = raw.objectValue, obj["type"] != nil, let inner = obj["value"] {
                    v = inner
                } else {
                    v = raw
                }
                if let row, case .string(let s) = v, s.contains("{") {
                    let filled = CmsPrimitives.fill(s) { col, _ in CmsPrimitives.text(CmsPrimitives.rowValue(row, col)) } ?? ""
                    merged[k] = .string(filled)
                } else {
                    merged[k] = v
                }
            }
            handler(name, merged)
            return
        }
        hostActions[name]?()
    }

    /// What the site sells (`portalConfig.subscriptions`). Nil for one that sells nothing.
    private(set) var selling: CmsSelling?

    /// The site's subscriptions, as the loader read them. The same ones again change nothing. Looking at a site as
    /// somebody who will sign out again shows their own locks, sells nothing and keeps nothing.
    func sell(_ site: CmsSubscriptions?) {
        guard site != selling?.site else { return }
        selling?.stop()
        selling = site.map { CmsSelling(site: $0, setup: client.keepsNothing ? .samples(theirOwn: true) : client.selling, runtime: self) }
        selling?.start()
    }

    /// Whether an action that needs an entitlement may go ahead now. When it may not, the site's paywall opens, and
    /// `action` is carried on with after a purchase. The site's server still refuses what an account can't do.
    func allows(_ need: CmsNeed, row: [String: CmsJSON]?, then action: CmsCardAction?, query: String?) -> Bool {
        selling?.allows(need, row: row, then: action, query: query) ?? true
    }

    /// One read of a saved query for the engine itself, shown by no block. Nil when it failed.
    func readAside(_ slug: String, params: [String: CmsJSON]? = nil) async -> [[String: CmsJSON]]? {
        try? await executeSavedQuery(slug, params: params).rows
    }

    /// Rows only the app can give, which it hasn't yet: not the same as none.
    func setHostQueryWaiting(_ slug: String) {
        if case .loading = queryStorage[slug] ?? .idle { return }
        setQueryState(slug, .loading, bumpVersion: true)
    }

    /// Publishes live in-memory rows for a `host:<slug>` query without firing a network request.
    /// Avoids publishing when the rows are unchanged so idle ticks trigger zero SwiftUI redraws.
    public func setHostQuery(_ slug: String, rows: [[String: CmsJSON]]) {
        if case .ok(let existing) = queryStorage[slug], existing.rows == rows {
            return
        }
        setQueryState(slug, .ok(CmsQueryResult(rows: rows, schema: [])), bumpVersion: true)
    }

    /// Bulk-applies host-supplied query datasets (`host:<slug>` -> rows), mutating only
    /// the per-slug `@Observable` slots whose rows actually changed so unrelated sections
    /// on the page never invalidate.
    public func applyHostData(_ datasets: [String: [[String: CmsJSON]]]) {
        for (slug, rows) in datasets {
            if case .ok(let existing) = queryStorage[slug], existing.rows == rows {
                continue
            }
            setQueryState(slug, .ok(CmsQueryResult(rows: rows, schema: [])), bumpVersion: true)
        }
    }

    /// Monotonic version counter per query slug — lets display blocks skip expensive
    /// tree diffing when an unrelated query updates. Subscribes only to `slug`'s slot.
    public func queryVersion(for slug: String) -> Int {
        querySlot(for: slug).version
    }

    public func isSectionFolded(_ key: String, defaultCollapsed: Bool = false) -> Bool {
        if explicitFoldKeys.contains(key) {
            return foldedSections.contains(key)
        }
        if !loadedFoldKeys.contains(key), let prefix = sectionLayoutStoragePrefix {
            loadedFoldKeys.insert(key)
            let udKey = "\(prefix).folded.\(key)"
            if UserDefaults.standard.object(forKey: udKey) != nil {
                storedFoldDefaults[key] = UserDefaults.standard.bool(forKey: udKey)
            }
        }
        if let stored = storedFoldDefaults[key] {
            return stored
        }
        return foldedSections.contains(key) || defaultCollapsed
    }

    func addSectionFoldListener(
        owner: AnyObject,
        onWillToggle: @escaping @MainActor (_ sectionKey: String, _ willFold: Bool) -> Void
    ) {
        sectionFoldListeners[ObjectIdentifier(owner)] = SectionFoldListenerBox(owner: owner, onWillToggle: onWillToggle)
    }

    func removeSectionFoldListener(owner: AnyObject) {
        sectionFoldListeners.removeValue(forKey: ObjectIdentifier(owner))
    }

    private func notifyWillToggleSectionFold(_ key: String, willFold: Bool) {
        guard !sectionFoldListeners.isEmpty else { return }
        var deadKeys: [ObjectIdentifier] = []
        let snapshot = Array(sectionFoldListeners)
        for (id, box) in snapshot {
            if box.owner == nil {
                deadKeys.append(id)
            } else {
                box.onWillToggle(key, willFold)
            }
        }
        for id in deadKeys { sectionFoldListeners.removeValue(forKey: id) }
    }

    public func toggleSectionFold(_ key: String, defaultCollapsed: Bool = false) {
        let currentlyFolded = isSectionFolded(key, defaultCollapsed: defaultCollapsed)
        let willFold = !currentlyFolded
        notifyWillToggleSectionFold(key, willFold: willFold)
        let foldedMembershipChanges = willFold != foldedSections.contains(key)
        if !foldedMembershipChanges {
            objectWillChange.send()
        }
        explicitFoldKeys.insert(key)
        loadedFoldKeys.insert(key)
        storedFoldDefaults.removeValue(forKey: key)
        if willFold {
            foldedSections.insert(key)
        } else {
            foldedSections.remove(key)
        }
        if let prefix = sectionLayoutStoragePrefix {
            UserDefaults.standard.set(willFold, forKey: "\(prefix).folded.\(key)")
        }
        onSectionLayoutChange?(sectionOrder, hiddenSections, foldedSections)
    }

    public func applySectionLayout(order: [String], hidden: Set<String>, folded: Set<String>) {
        if sectionOrder != order { sectionOrder = order }
        if hiddenSections != hidden { hiddenSections = hidden }
        if foldedSections != folded { foldedSections = folded }
        loadedFoldKeys.formUnion(order)
        loadedFoldKeys.formUnion(folded)
        explicitFoldKeys.formUnion(order)
        explicitFoldKeys.formUnion(folded)
    }

    public func applySectionOrder(_ order: [String]) {
        if sectionOrder != order { sectionOrder = order }
        loadedFoldKeys.formUnion(order)
        explicitFoldKeys.formUnion(order)
    }

    public func applyHiddenSections(_ hidden: Set<String>) {
        if hiddenSections != hidden { hiddenSections = hidden }
    }

    public func applyFoldedSections(_ folded: Set<String>) {
        if foldedSections != folded { foldedSections = folded }
        loadedFoldKeys.formUnion(folded)
        explicitFoldKeys.formUnion(folded)
    }

    public func isSectionHidden(_ block: CmsBlock) -> Bool {
        guard let key = block.props.string("sectionKey"), !key.isEmpty else { return false }
        return hiddenSections.contains(key)
    }

    /// Orders blocks that declare `sectionKey` according to `sectionOrder` while keeping
    /// unkeyed blocks (e.g. greeting header at top, Edit button at bottom) in place.
    public func orderedBlockItems(_ items: [CmsBlock]) -> [CmsBlock] {
        guard !sectionOrder.isEmpty else { return items }
        var keyedIndices: [Int] = []
        var keyedBlocks: [CmsBlock] = []
        for (idx, block) in items.enumerated() {
            if let key = block.props.string("sectionKey"), !key.isEmpty {
                keyedIndices.append(idx)
                keyedBlocks.append(block)
            }
        }
        guard keyedBlocks.count > 1 else { return items }
        let rank: [String: Int] = Dictionary(uniqueKeysWithValues: sectionOrder.enumerated().map { ($1, $0) })
        let sorted = keyedBlocks.enumerated().sorted { lhs, rhs in
            let lk = lhs.element.props.string("sectionKey") ?? ""
            let rk = rhs.element.props.string("sectionKey") ?? ""
            let lr = rank[lk] ?? (sectionOrder.count + lhs.offset)
            let rr = rank[rk] ?? (sectionOrder.count + rhs.offset)
            return lr < rr
        }.map(\.element)
        var result = items
        for (slotIdx, block) in zip(keyedIndices, sorted) {
            result[slotIdx] = block
        }
        return result
    }

    /// Query metadata (paramSources) — set by the page loader from the
    /// fetched definition before any block renders.
    public var queryDefs: [String: CmsQueryDef] = [:]
    /// The site's views (`CmsDefinition.views`), by slug. A view's slug works
    /// wherever a query's does (CmsViews.swift).
    public var viewDefs: [String: CmsViewDef] = [:]
    /// Each loaded view's rows and per-row source statuses, as they stream in.
    @Published private(set) var viewResults: [String: CmsViewResult] = [:]
    /// Shared column views (columnViewRef target), keyed by slug — set by the
    /// loader from the definition; blocks resolve their `columnViewRef`.
    public var columnViews: [String: CmsColumnView] = [:]
    /// Shared card views (cardViewRef target), keyed by slug — set by the
    /// loader; the grid's cards projection resolves its `cardViewRef`.
    public var cardViews: [String: CmsCardView] = [:]
    /// The signed-in member (role, email), when known — nav visibility, the
    /// account menu and the bell's read records read it.
    @Published public var membership: CmsPortalMembership?
    /// The owner path (admin fetch) or a member allowed to design: sees every
    /// nav item, as a designer does on the web.
    public var canDesign = false
    /// Title of every page the visitor can open, by slug — links that name a
    /// page (a notification's, an account menu entry) read and check it here.
    public var pageTitles: [String: String] = [:]
    /// The pages this visitor may open, by slug: what a Page tabs tab can show under it.
    var pagesOnOffer: [String: CmsPage] = [:]
    /// An `agentChat` with `fab` on this page: the page draws its floating
    /// button. Registered by the block while it is on screen.
    @Published public var floatingChat: CmsBlock?
    /// The shell's floating chat, which an app with no shell (CmsAppView)
    /// keeps on every tab, as the web's pill is on every page. A page's own
    /// floating chat comes first.
    @Published public var shellChat: CmsBlock?
    /// The shell's chat is in the tab bar's bottom accessory (iOS 26): the
    /// floating button is not drawn for it.
    @Published public var shellChatInAccessory = false
    /// The accessory's tap: CmsAppView presents the shell's chat.
    @Published public var shellChatOpen = false
    /// Blocks each Page tabs block hides (closed tabs) and floats (a chat as
    /// the floating button), by block id or slug — pageTabsStore.ts. Hidden
    /// blocks stay mounted, so they keep what they loaded.
    @Published public private(set) var tabsHidden: [String: Set<String>] = [:]
    @Published public private(set) var tabsFloating: [String: Set<String>] = [:]

    public func setTabsHidden(_ owner: String, _ refs: Set<String>) {
        if tabsHidden[owner] != refs { tabsHidden[owner] = refs.isEmpty ? nil : refs }
    }

    public func setTabsFloating(_ owner: String, _ refs: Set<String>) {
        if tabsFloating[owner] != refs { tabsFloating[owner] = refs.isEmpty ? nil : refs }
    }

    func isTabHidden(_ block: CmsBlock) -> Bool {
        tabsHidden.values.contains { $0.contains(block.id) || (block.slug.map($0.contains) ?? false) }
    }

    package func isTabFloating(_ block: CmsBlock) -> Bool {
        tabsFloating.values.contains { $0.contains(block.id) || (block.slug.map($0.contains) ?? false) }
    }

    /// The page's chat blocks by slug, registered while on screen, so a block
    /// can ask one (askChat) wherever it sits.
    public var chatBlocks: [String: CmsBlock] = [:]

    /// A question for one of the page's chats: it opens in a fresh
    /// conversation that sends the prompt at once (the web's askChat).
    public struct ChatAsk: Identifiable {
        public let id = UUID()
        public let block: CmsBlock
        public let prompt: String
    }
    @Published public var chatAsk: ChatAsk?

    /// Ask the chat block `slug` a question. False when no such chat is on the page.
    @discardableResult
    public func ask(chat slug: String, prompt: String) -> Bool {
        guard let block = chatBlocks[slug], !prompt.isEmpty, !client.keepsNothing else { return false }
        chatAsk = ChatAsk(block: block, prompt: prompt)
        return true
    }

    /// A top bar with `menuButton` is hosting the shell sidebar's drawer.
    @Published public var barHostsMenu = false
    /// Host hook for the account menu's Sign out; nil hides the item.
    public var onSignOut: (() -> Void)?
    /// The site's own sign-in by an emailed code, when its site key's
    /// `portalAuth` is 'email' (CmsSiteSignIn.swift): made by the loader.
    @Published public internal(set) var siteSignIn: CmsSiteSignIn?
    /// Ask for the sign-in sheet (CmsSiteSignInViews.swift), then open
    /// `returnTo` once signed in: a page that needs a signed-in member.
    @Published public var signInRequest: CmsSignInRequest?
    /// Counts sign-ins and sign-outs that changed who the person is, once the
    /// loader has read their pages again: the app's tabs and stacks follow it.
    @Published public internal(set) var signInGeneration = 0

    /// The booking routes for this site, as the signed-in person.
    public var bookings: CmsBookingsClient? {
        guard let signIn = siteSignIn else { return nil }
        return CmsBookingsClient(site: cmsId, token: { await MainActor.run { signIn.token() } })
    }
    /// Saved mutations, keyed by slug — set by the loader; action blocks run them.
    public var mutationDefs: [String: CmsMutationDef] = [:]
    /// Site table schemas (`CmsDefinition.tables`), keyed by slug — drives native editing forms on grids/fieldGrids.
    public var tableDefs: [String: CmsTableDef] = [:]
    /// Reference-counted set of `watchQuerySlug` values currently observed by mounted `modal` / drawer blocks.
    @Published var watchedSelectionQueries: [String: Int] = [:]

    func registerWatchedSelectionQuery(_ slug: String) {
        guard !slug.isEmpty else { return }
        watchedSelectionQueries[slug, default: 0] += 1
    }

    func unregisterWatchedSelectionQuery(_ slug: String) {
        guard !slug.isEmpty, let count = watchedSelectionQueries[slug] else { return }
        if count <= 1 { watchedSelectionQueries.removeValue(forKey: slug) }
        else { watchedSelectionQueries[slug] = count - 1 }
    }

    func isSelectionQueryWatched(_ slug: String) -> Bool {
        !slug.isEmpty && (watchedSelectionQueries[slug] ?? 0) > 0
    }
    /// Site calculation functions (`CmsDefinition.functions`), keyed by slug —
    /// record forms evaluate `fn.<slug>(...)` against them off the main thread.
    public var functionDefs: [String: CmsFunctionDef] = [:]
    /// The site's Home Screen widgets, as it declares them (CmsWidgetSync).
    let widgets = CurrentValueSubject<[CmsJSON], Never>([])
    /// A tap on one of them that asks for an action, and when the site says that applies (`CmsWidgetPresser`).
    /// `ours`: from one of the app's own notifications, which no other app can send.
    let widgetPress = CurrentValueSubject<(link: CmsWidgetLink, when: CmsJSON?, ours: Bool, late: Bool)?, Never>(nil)
    func setWidgets(_ declared: [CmsJSON]?) {
        if widgets.value != declared ?? [] { widgets.send(declared ?? []) }
    }
    public private(set) var operationRunner: CmsApiOperationRunner?

    /// Install the same operation contract from admin and visitor definitions.
    /// A page without a host transport cannot dispatch any device operation.
    func bindOperations(_ operations: [CmsJSON]?, sessions: [CmsJSON]?, functions: [CmsFunctionDef]?) throws {
        operationRunner = nil
        guard let host = client.operationHost, operations != nil || sessions != nil else { return }
        var runner = try CmsApiOperationRunner(functions: functions ?? [], apiOperations: operations ?? [],
                                               recordEditSessions: sessions ?? [], host: host) { [weak self] slugs in
            await MainActor.run { [weak self] in
                for slug in slugs { self?.invalidate(slug) }
            }
        }
        for mutation in mutationDefs.values {
            if let slug = mutation.action?.form?.editSessionSlug {
                try runner.checkBinding(slug, mutation: mutation.slug)
            }
        }
        runner.state = host.libraries.state(for: cmsId, plans: operations ?? [], sessions: sessions ?? [],
                                            functions: functions ?? [])
        operationRunner = runner
    }
    /// Page-scoped shared column definitions (columnDefsRef target), keyed by
    /// block slug — populated at page-display time from the page's columnDefs
    /// blocks. Native twin of the web's GridApiRegistry pub-sub at render time.
    public var columnDefs: [String: [CmsJSON]] = [:]
    /// Portal theme — `color.*` tokens resolve against it. Set by the loader.
    /// Published, so a colour-scheme change redraws every block that reads it
    /// (before it was, only views that happened to redraw for another reason
    /// followed, and a screen was left half light, half dark).
    @Published public var theme = CmsPortalTheme(config: nil)
    /// Raw portal theme config, kept so the runtime can recompute `theme`
    /// when the OS color scheme changes (system mode follows `effectiveDark`).
    /// It is the site's as it is on `platform`; `useTheme` sets it.
    @Published public package(set) var themeConfig: CmsPortalThemeConfig?
    /// The theme as the site has it, with what it says of every platform.
    package private(set) var siteTheme: CmsPortalThemeConfig?
    /// Whose version of the theme is drawn: the iPhone's own, but in an editor that shows another's.
    package private(set) var platform = CmsThemePlatform.ios
    /// How wide the screen is that its pages are drawn on, once one of them has said (`updateWidth`).
    private var pageWidth: CGFloat?
    /// The widths at which a layout drawn here changes size.
    private var layoutWidths: Set<Double> = []
    private var fontsSub: AnyCancellable?
    /// What this site calls its product, its assistant, clocking in and clocking out. Set by the loader.
    @Published public internal(set) var words = CmsSiteWords()
    /// The app this runs in, when it is one of the site's own (`portalConfig.apps`).
    public internal(set) var siteApp: CmsSiteApp?
    /// First-run CMS onboarding flow (`portalConfig.onboarding`).
    @Published public internal(set) var siteOnboarding: CmsSiteOnboarding?
    /// Called by `CmsAppView` when a button or card completes onboarding.
    var onCompleteOnboarding: ((String?, String?) -> Void)?
    /// Called by `CmsAppView` when a button or card replays onboarding.
    var onResetOnboarding: (() -> Void)?
    /// What an address opens in it (`portalConfig.links`).
    var siteLinks = CmsSiteLinks()
    /// The form an address has asked for, over the page it opened, or the one somebody pressed and has now bought
    /// (`CmsWidgetPresser`).
    let formAsked = CurrentValueSubject<CmsSiteLinks.Form?, Never>(nil)
    /// Notifications at a person's own places (`portalConfig.placeReminders`): nil until the site is read, `null` for one
    /// with none.
    let placeReminders = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// Notifications before something of a person's own (`portalConfig.reminders`), as `placeReminders`.
    let reminders = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// What is copied into the person's calendar (`portalConfig.calendarCopies`), as `placeReminders`.
    let calendarCopies = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// What an app of the same name before this one left on the phone (`portalConfig.earlierApp`), as `placeReminders`.
    let earlierApp = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// What the notifications the site's server sends do (`portalConfig.notifications`), as `placeReminders`.
    let notifications = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// What the site runs by itself (`portalConfig.autoRuns`), as `placeReminders`.
    let autoRuns = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// Client-side analytics, crash reporting, in-app messaging and attribution (`portalConfig.analytics`).
    let analytics = CurrentValueSubject<CmsJSON?, Never>(nil)
    /// Page slug emitted whenever a page finishes loading on screen (consumed by `CmsAnalyticsSync`).
    let pageOpenedSubject = PassthroughSubject<String, Never>()
    struct AnalyticsMutationOutcome {
        let slug: String
        let succeeded: Bool
        let params: [String: CmsJSON]?
        let errorMessage: String?
    }
    /// Emitted when a user-triggered mutation succeeds or fails (consumed by `CmsAnalyticsSync`).
    let mutationOutcomeSubject = PassthroughSubject<AnalyticsMutationOutcome, Never>()
    /// Who is signed in, for what belongs to one person on this phone. Nil when nobody is, or the app doesn't say.
    @MainActor var person: String? { client.account?() ?? client.selling?.account() ?? siteSignIn?.email }
    /// Where this runtime resolves its palette and font family from (`.site` default, or `.host` to follow `RipulTheme`).
    @Published public var themeSource: CmsThemeSource = .site
    /// Current effective dark-mode flag (OS color scheme) for system-mode themes.
    public private(set) var effectiveDark: Bool = false
    private var isRaised = false

    /// What this person chose for the site, light, dark or as the phone is. Nil until they do.
    @Published public private(set) var chosenColorMode: CmsColorMode?
    /// The site's theme as it is drawn here: in the mode this person chose, where the site lets them.
    public var drawnTheme: CmsPortalThemeConfig? { themeConfig?.drawn(in: chosenColorMode) }

    /// Recompute the portal theme from the current config, OS color-scheme, and theme source.
    @MainActor
    public func rebuildTheme() {
        theme = CmsPortalTheme(config: drawnTheme, effectiveDark: effectiveDark, source: themeSource, isRaised: isRaised, platform: platform)
        // A font the site names may still be on its way here. Any other's coming, as in a list to choose from, is nothing to its pages.
        if fontsSub == nil {
            // perf-ok: a font has come that these pages wait for, once for each
            fontsSub = NotificationCenter.default.publisher(for: CmsFontLibrary.didChange).sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let font = CmsFontLibrary.arrival(note), self.theme.picker.waits(for: font) else { return }
                    self.rebuildTheme()
                }
            }
        }
    }

    /// Draws what the app shows by itself, such as a form of its own (`CmsActionForm.localEditor`), as the site's pages are
    /// drawn, before any of them has been read. A page sets it by itself.
    @MainActor
    public func useTheme(_ config: CmsPortalThemeConfig?) {
        siteTheme = config
        themeConfig = config?.on(platform).at(width: pageWidth ?? RipulScreenMeasures.viewportWidth)
        rebuildTheme()
    }

    /// The screen is this wide: an iPhone Duo was opened or shut, or a phone in Sites is another model. Drawn again only where the
    /// theme has something of another size there.
    @MainActor
    package func updateWidth(_ width: CGFloat) {
        guard width > 0, pageWidth != width else { return }
        let was = pageWidth ?? width
        pageWidth = width
        if let now = siteTheme?.on(platform).at(width: width), now.semantic != themeConfig?.semantic || now.components != themeConfig?.components {
            themeConfig = now
            rebuildTheme()
        } else if layoutWidths.contains(where: { (was < $0) != (width < $0) }) {
            objectWillChange.send()
        }
    }

    /// Something drawn here has another size on a screen narrower than these (a layout's `sizeBelow`).
    @MainActor
    func sizesChange(at widths: [Double]) {
        layoutWidths.formUnion(widths)
    }

    /// Draw the theme as another platform has it: its fonts, and what the site says is different there.
    @MainActor
    package func show(as platform: CmsThemePlatform) {
        guard self.platform != platform else { return }
        self.platform = platform
        useTheme(siteTheme)
    }

    /// The page is on something that stands over others (`cmsIsRaised`), which only the app's own colours mind.
    @MainActor
    func updateRaised(_ isRaised: Bool) {
        guard self.isRaised != isRaised else { return }
        self.isRaised = isRaised
        if themeSource == .host { rebuildTheme() }
    }

    /// Draw the site in what this person chose, or as it starts when they haven't.
    @MainActor
    func updateColorMode(_ chosen: CmsColorMode?) {
        guard chosenColorMode != chosen else { return }
        chosenColorMode = chosen
        rebuildTheme()
    }

    /// Recompute the portal theme with the current OS color-scheme.
    @MainActor
    public func updateEffectiveDark(_ effectiveDark: Bool) {
        guard self.effectiveDark != effectiveDark else { return }
        self.effectiveDark = effectiveDark
        rebuildTheme()
    }

    /// Resolve a colour value: theme token or CSS literal.
    public func color(_ value: String?) -> Color? {
        theme.resolve(value)
    }

    /// Text's colour: the value, else the site's text colour (never the system's black).
    public func textColor(_ value: String?) -> Color {
        theme.textColor(value)
    }

    /// Resolve a background fill: `color.gradient` → brand gradient, else a colour.
    public func fill(_ value: String?) -> AnyShapeStyle? {
        theme.fill(value)
    }

    /// Resolve a corner radius: `radius.*` token or CSS length.
    public func radius(_ value: String?) -> CGFloat? {
        theme.radius(value)
    }

    fileprivate enum RowsPresence: Equatable {
        case notLoaded
        case empty
        case nonEmpty
    }

    /// Per-query `@Observable` slot so SwiftUI views reading `state(for: slug)` or
    /// `queryVersion(for: slug)` subscribe ONLY to that slug instead of every query
    /// on the page via `CmsRuntime.objectWillChange`.
    @MainActor
    @Observable
    fileprivate final class QuerySlot {
        var state: QueryState = .idle
        var version: Int = 0
        var rowsPresence: RowsPresence = .notLoaded
        /// Rows kept from the last visit, shown while the first read runs (`CmsLaunchSession`).
        var preview: CmsQueryResult?
    }

    @MainActor
    @Observable
    fileprivate final class QueryDirectoryVersion {
        var version: Int = 0
    }

    private var queryStorage: [String: QueryState] = [:]
    private var querySlots: [String: QuerySlot] = [:]
    private let queryDirectoryVersion = QueryDirectoryVersion()
    /// Emits the slug of a query whenever its state changes, without broadcasting
    /// `CmsRuntime.objectWillChange` across every view observing the runtime.
    public let queriesDidChange = PassthroughSubject<String, Never>()
    /// Emits each query a mutation invalidated, loaded or not (Home Screen widgets).
    let queryInvalidated = PassthroughSubject<String, Never>()
    /// The row of the side a form turned to, for the card it was opened from (`row.flip`).
    let cardTurned = PassthroughSubject<[String: CmsJSON], Never>()

    /// Snapshot of all query states on this runtime. Diagnostics views reading the
    /// whole map subscribe to key additions via `queryDirectoryVersion`; display blocks
    /// should read `state(for:)` / `queryVersion(for:)` for per-slug tracking.
    public var queries: [String: QueryState] {
        _ = queryDirectoryVersion.version
        return queryStorage
    }

    private func querySlot(for slug: String) -> QuerySlot {
        if let existing = querySlots[slug] { return existing }
        let created = QuerySlot()
        if let existingState = queryStorage[slug] {
            created.state = existingState
            if case .ok(let res) = existingState {
                created.rowsPresence = res.rows.isEmpty ? .empty : .nonEmpty
            }
        }
        querySlots[slug] = created
        return created
    }

    private func setQueryState(_ slug: String, _ newState: QueryState, bumpVersion: Bool = false) {
        let isNewKey = queryStorage[slug] == nil
        queryStorage[slug] = newState
        let slot = querySlot(for: slug)
        slot.state = newState
        let nextPresence: RowsPresence = {
            if case .ok(let res) = newState {
                return res.rows.isEmpty ? .empty : .nonEmpty
            }
            return .notLoaded
        }()
        if slot.rowsPresence != nextPresence {
            slot.rowsPresence = nextPresence
        }
        if bumpVersion {
            slot.version += 1
        }
        if isNewKey {
            queryDirectoryVersion.version += 1
        }
        queriesDidChange.send(slug)
    }

    private let paint = CmsInitialPaint()
    private var previewReads = Set<String>()

    /// Back to never having run: the next block that asks for it starts a fresh read.
    private func forgetQueryState(_ slug: String) {
        guard queryStorage.removeValue(forKey: slug) != nil else { return }
        let slot = querySlot(for: slug)
        slot.state = .idle
        slot.rowsPresence = .notLoaded
        slot.version += 1
        queryDirectoryVersion.version += 1
        queriesDidChange.send(slug)
    }

    // MARK: - Multi-key session cache & declarative prefetch

    private struct CachedQueryEntry {
        let result: CmsQueryResult
        let fetchedAt: Date
        var lastAccessedAt: Date
    }

    /// Per-session in-memory LRU cache keyed by `querySlug -> paramsHash -> entry`.
    /// Keeps parameterized detail results warm across master→detail switches so
    /// revisiting an entity renders on frame 0 without flashing `.loading`.
    private var resultCache: [String: [String: CachedQueryEntry]] = [:]
    private static let maxCachedEntries = 128
    /// Monotonic invalidation counter per query slug. Prefetches and background
    /// revalidations capture the epoch before calling the network and discard
    /// stale replies if the slug was invalidated mid-flight.
    private var invalidationEpoch: [String: Int] = [:]
    /// Per-slug tick bumped when an adjacent-period neighbor prefetch populates the
    /// session cache for an active query so calendar pagers paint neighbor pages off-screen.
    @Published public private(set) var adjacentCacheTick: [String: Int] = [:]
    /// In-flight background prefetch tasks keyed by `"\(slug)#\(hash)"` so
    /// foreground `startRun` joins an active prefetch instead of sending a duplicate.
    private var prefetchTasks: [String: Task<CmsQueryResult?, Never>] = [:]
    /// Scheduled batch prefetch tasks keyed by parent slug or `"__boot__"`.
    private var prefetchBatchTasks: [String: Task<Void, Never>] = [:]
    private var bootPrefetchScheduled = false
    /// Injectable clock for deterministic unit tests (defaults to `Date.init`).
    var cacheClock: () -> Date = Date.init
    /// Idle settle delay before background prefetch queues start (0 in fast unit tests).
    var prefetchIdleDelayMs: UInt64 = 150
    /// Optional test seam overriding `client.runSavedQuery` for deterministic cache/prefetch tests.
    var queryExecutor: ((_ cmsId: String, _ querySlug: String, _ params: [String: CmsJSON]?) async throws -> CmsQueryResult)?

    private func executeSavedQuery(_ querySlug: String, params: [String: CmsJSON]?) async throws -> CmsQueryResult {
        if let queryExecutor {
            return try await queryExecutor(cmsId, querySlug, params)
        }
        return try await client.runSavedQuery(cmsId: cmsId, querySlug: querySlug, params: params)
    }

    /// A preview is never an input, selection, navigation condition or write receipt.
    func previewRows(_ slug: String) -> [[String: CmsJSON]]? {
        guard client.launchSession?.isActive == true, case .loading = state(for: slug) else { return nil }
        return querySlot(for: slug).preview?.rows
    }

    private func setPreview(_ slug: String, _ rows: CmsQueryResult?) {
        let slot = querySlot(for: slug)
        if slot.preview != nil || rows != nil { slot.preview = rows }
    }

    func preflight(_ plan: CmsPagePreflight) {
        guard client.launchSession?.isActive == true else { return }
        let initial = plan.queries.filter { slug in
            guard queryDefs[slug] != nil, viewDefs[slug] == nil, case .idle = state(for: slug) else { return false }
            if case .waiting = resolveParams(for: slug) { return false }
            return true
        }
        paint.begin(initial)
        for name in plan.queries where queryDefs[name] != nil || viewDefs[name] != nil {
            ensureLoaded(name)
        }
    }
    /// Another one whenever `theme` is, and never without it. Counted by itself, it was already the next while the colours were
    /// still the last: iOS 27.2 draws rows in that moment, when the phone turns light or dark, and they passed for up to date
    /// from then on (dark words on dark cards in the site editor on Peter's Duo, 28 December 2026).
    public var themeVersion: Int { theme.version }
    /// A choice list's rows for one set of its params (`optionsQuery.params`),
    /// keyed by `optionListKey`: run once and shared, so a form row that SwiftUI
    /// rebuilds while the request is out joins it rather than sending another.
    /// (A Form row on iPhone restarted its task every frame and sent 120 a
    /// second, each cancelled before it came back, 30 October 2026.)
    @Published public private(set) var optionLists: [String: QueryState] = [:]
    @Published private(set) var optionListGeneration = 0
    private var optionRequests = [String: UUID]()
    /// Lists last read before a write: their rows stay on screen until they have been read again.
    private var staleOptions = Set<String>()
    private var optionChanges: AnyCancellable?
    private var choiceQueries = Set<String>()

    func registerChoiceQuery(_ slug: String) {
        choiceQueries.insert(slug)
    }

    /// After a write every choice is read again. A form is often still open then, so its choices
    /// keep the rows they have meanwhile. A session that has ended leaves none.
    private func resetChoices() {
        let open = !client.resources.isClosed
        invalidateOptions(keepingRows: open)
        if !open { clearAllCaches() }
        for slug in choiceQueries {
            clearCache(for: slug)
            if open, case .ok = queryStorage[slug] {
                runQuery(slug, bypassCache: true)
                continue
            }
            _ = nextRun(slug)
            forgetQueryState(slug)
            if open { ensureLoaded(slug) }
        }
    }

    func invalidateOptions(_ slug: String? = nil, keepingRows: Bool = false) {
        let keys = optionLists.keys.filter { key in slug.map { key.hasPrefix($0 + "?") } ?? true }
        guard !keys.isEmpty else { return }
        for key in keys {
            optionRequests[key] = nil
            if keepingRows, case .ok = optionLists[key] {
                staleOptions.insert(key)
            } else {
                staleOptions.remove(key)
                optionLists[key] = nil
            }
        }
        optionListGeneration &+= 1
    }
    /// Selected rows per query slug. Control blocks also publish their output
    /// rows here under their block slug (calendar bounds, etc.).
    @Published public private(set) var selections: [String: [[String: CmsJSON]]] = [:]
    /// Named shared parameters — open JSON values shaped by their kind.
    @Published public private(set) var parameters: [String: CmsJSON] = [:]
    /// Active grid-view state per target grid slug — the native twin of the
    /// GridApiRegistry channel: a gridViewSwitcher writes a saved view's
    /// state snapshot; the grid block reads and honours what it can.
    @Published public private(set) var gridViewStates: [String: CmsJSON] = [:]
    /// Active view ID per target grid slug — set by the view switcher when a
    /// view is applied. The inspector uses this to route edits into the correct
    /// view definition (so changes persist across view switches).
    @Published public private(set) var gridViewActiveIds: [String: String] = [:]

    public func setGridViewActiveId(_ gridSlug: String, id: String) {
        gridViewActiveIds[gridSlug] = id
    }

    // MARK: - Design mode

    /// Edit/design mode — when true, every block renders selection chrome
    /// and taps select instead of interacting (the runtime IS the canvas —
    /// no forked designer surface). Toggled from `CmsPageView` and only
    /// offered when the loader produced a `CmsDesignController` (the caller
    /// may design: owner, or a portal member with `canDesign`).
    @Published public var isDesignMode = false
    /// The block selected for inspection — drives the inspector sheet.
    @Published public var selectedBlockId: String?
    /// What somebody is changing in the editor, there for them whether or not it would be (`CmsBlockPlaces.hold`). Nil
    /// everywhere else.
    @Published var held: CmsBlockPlaces.Held?
    /// Every form is a page of the app's while the site is changed in it (`CmsBlockPlaces.formsArePages`).
    @Published var formsArePages = false
    /// A form's buttons look as they do once it is filled in, whatever is on it: for a drawing of it (`CmsSpecimens`).
    var showsFormsReady = false
    /// It is this block, or something in it.
    func isHeld(_ block: CmsBlock) -> Bool { held.map { $0.blockId == block.id || $0.within.contains(block.id) } ?? false }

    /// Page-level slide-in drawer request — a sidebar layout's burger opens
    /// its column here; CmsPageView owns the overlay so the drawer covers
    /// the viewport (a block-scoped overlay would scroll with the page).
    public struct DrawerRequest {
        public enum Edge { case leading, trailing }
        public let edge: Edge
        public let slot: CmsPageBlocks
        /// Optional header title (modal drawers show title + close).
        public let title: String?
        /// Authored panel width; the overlay caps it to the viewport.
        public let width: CGFloat?
        /// Fired on ANY close route (scrim, drag, navigation) — the modal
        /// block clears its watched selection here.
        public let onDismiss: (() -> Void)?

        public init(edge: Edge, slot: CmsPageBlocks, title: String? = nil,
                    width: CGFloat? = nil, onDismiss: (() -> Void)? = nil) {
            self.edge = edge
            self.slot = slot
            self.title = title
            self.width = width
            self.onDismiss = onDismiss
        }
    }
    @Published public var openDrawer: DrawerRequest?

    /// A choice list's choice, kept here by its slug so every copy of the
    /// list (the page's offstage one that publishes at load, the drawer's)
    /// shows and keeps the same choice.
    public struct ChoiceState: Equatable {
        public var selection: [String]
        public var range: [String]?
        /// Last complete query result, shared by the drawer and its offscreen copy.
        var knownOptionIDs: Set<String>? = nil
    }
    @Published public var listChoices: [String: ChoiceState] = [:]
    /// What was left in the lists that remember it (`CmsRememberedChoice`), as each is first shown. Not published: it is only read then.
    var rememberedChoices: [String: CmsRememberedChoice] = [:]

    /// A short note at the foot of the page: a form's `successMessage`, and
    /// a run's `warning` (a follow-up call that failed) beside it.
    public struct Notice: Equatable {
        public var message: String?
        public var warning: String?
    }
    @Published public var notice: Notice?
    private var noticeStamp = 0

    /// The success message; a warning already showing stays beside it.
    /// Set by `CmsAppView`: pushes a record form opened as a page onto the
    /// selected tab's stack (CmsMasthead.swift); false where it can't (a host
    /// tab), and the form opens as a sheet instead.
    var pushFormPage: ((UUID, @escaping () -> AnyView) -> Bool)?
    /// Forms left to finish later.
    private(set) lazy var keptForms = CmsKeptFormShelf(runtime: self)
    #if os(iOS)
    private lazy var permissions = CmsPermissionsShelf(runtime: self)
    #endif
    /// Pops a pushed record form, and the steps pushed after it.
    var closeFormPage: ((UUID, String?) -> Void)?
    var returnToPushedPage: ((String) -> Bool)?
    /// Leaves the page on top of the stack when it is this one, and says whether it was.
    var closePushedPage: ((String) -> Bool)?
    /// Set by `CmsAppView`: one of the site's pages as a view, for a form in a sheet to show over itself.
    var drawnPage: ((String) -> AnyView?)?

    /// Pop back to a specific pushed page in the active CMS app stack.
    /// Returns false if the destination is absent or a form is in the way.
    @discardableResult
    public func returnToPage(_ slug: String) -> Bool {
        returnToPushedPage?(slug) ?? false
    }
    /// A form switching presentation belongs to the stack, since its source
    /// card, row or tab bar button can disappear while the form is pushed.
    @Published var switchedForm: CmsRecordFormRequest?
    /// The pushed forms' views, by their route's id.
    var formPages: [UUID: () -> AnyView] = [:]

    public func showNotice(_ text: String) {
        guard !text.isEmpty else { return }
        DispatchQueue.main.async {
            withAnimation { self.notice = Notice(message: text, warning: self.notice?.warning) }
            self.scheduleNoticeEnd()
        }
    }

    /// A run's warning: shown at once, beside any message, and longer (6 s).
    public func showWarning(_ text: String) {
        guard !text.isEmpty else { return }
        DispatchQueue.main.async {
            withAnimation { self.notice = Notice(message: self.notice?.message, warning: text) }
            self.scheduleNoticeEnd()
        }
    }

    private func scheduleNoticeEnd() {
        noticeStamp += 1
        let stamp = noticeStamp
        let seconds: Double = notice?.warning != nil ? 6 : 3
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if self.noticeStamp == stamp { withAnimation { self.notice = nil } }
        }
    }

    /// `openSidebar`: the current page's side region on that edge (`left`,
    /// the default, or `right`) as a drawer, as the edge swipe opens it.
    /// Nothing when the page has no region there.
    public func openSidebar(edge: String?) {
        let leading = edge != "right"
        guard let slot = leading ? edgeSwipeLeftSlot : edgeSwipeRightSlot else { return }
        openDrawer = .init(edge: leading ? .leading : .trailing, slot: slot)
    }

    /// Close the drawer through the one path that honours its dismiss hook:
    /// it springs to its edge (from wherever it is, mid-drag included), then
    /// goes.
    public func closeDrawer() {
        guard openDrawer != nil else { return }
        #if os(iOS)
        if let controller = drawerTrack.controller {
            drawerTrack.grab()
            drawerTrack.settle(open: false, width: controller.width) { [weak self] in self?.finishClosingDrawer() }
            return
        }
        #endif
        finishClosingDrawer()
    }

    /// The drawer has reached its edge: SwiftUI removes it.
    func finishClosingDrawer() {
        guard let dismissed = openDrawer else { return }
        openDrawer = nil
        drawerTrack.progress = 0
        dismissed.onDismiss?()
    }

    /// Where the drawer is. Not published: a finger moves it in UIKit, and
    /// SwiftUI hears only that it opened (`openDrawer`) and that it closed.
    public let drawerTrack = CmsDrawerTrack()

    /// An edge pan has taken hold: the drawer appears at its edge, placed by
    /// the finger from here on (`dragDrawer`, `releaseDrawer`).
    func beginInteractiveDrawer(edge: DrawerRequest.Edge, slot: CmsPageBlocks) {
        drawerTrack.grab()
        drawerTrack.progress = 0
        drawerTrack.startsInteractive = true
        openDrawer = .init(edge: edge, slot: slot)
    }

    /// How far the drawer is pulled, in points along its width.
    func dragDrawer(pulled: CGFloat, edge: DrawerRequest.Edge) {
        drawerTrack.drag(to: pulled / drawerWidth(edge))
    }

    /// The opening finger lifts, `velocity` points a second toward open.
    func releaseDrawer(velocity: CGFloat, edge: DrawerRequest.Edge) {
        drawerTrack.release(velocity: velocity, width: drawerWidth(edge)) { [weak self] in self?.finishClosingDrawer() }
    }

    /// The drawer's width: its view's once made, else its region's.
    func drawerWidth(_ edge: DrawerRequest.Edge) -> CGFloat {
        #if os(iOS)
        if let width = drawerTrack.controller?.width { return width }
        #endif
        return (edge == .leading ? edgeSwipeLeftWidth : edgeSwipeRightWidth) ?? CmsDrawerOverlay.panelWidth
    }

    // MARK: - Page navigation (native routing)

    /// In-portal navigation request — nav blocks publish, `CmsPageView`
    /// consumes (swaps the rendered page; the runtime and its
    /// selections/parameters survive, the web's SPA reading).
    public struct PageNavigation: Equatable {
        public let pageSlug: String
        public let params: [String: String]
        public init(pageSlug: String, params: [String: String] = [:]) {
            self.pageSlug = pageSlug
            self.params = params
        }
    }
    @Published public var pendingNavigation: PageNavigation?

    /// Native host screen navigation request — nav blocks with `hostRoute`
    /// publish here; `CmsAppView` selects that host screen's tab or pushes it.
    public struct HostNavigation: Equatable {
        public let route: String
        public let params: [String: String]
        public init(route: String, params: [String: String] = [:]) {
            self.route = route
            self.params = params
        }
    }
    @Published public var pendingHostNavigation: HostNavigation?
    @Published public var pendingPop: UUID?

    /// Optional one-shot request to scroll a `richList` row into view (e.g. an
    /// initially expanded tool call inside `ToolCallDetailsSheet`).
    public struct ScrollToRowRequest: Equatable {
        public let rowId: String
        public let token: String
        /// It is moved no further than it takes to see all of it, and not at all when it is in sight. Otherwise it goes to
        /// the top.
        public let isBroughtIntoSight: Bool
        /// As seen from the top of the page: its rows are others now, and where the ones before had been left says nothing.
        public let isFromTop: Bool
        public init(rowId: String, token: String, isBroughtIntoSight: Bool = false, isFromTop: Bool = false) {
            self.rowId = rowId
            self.token = token
            self.isBroughtIntoSight = isBroughtIntoSight
            self.isFromTop = isFromTop
        }

        /// Where a page that is at `now` goes for a row at `row` of it, or nil when it stays where it is. `top` and `foot`
        /// are what lies over the page at its ends.
        func offset(for row: ClosedRange<CGFloat>, now: CGFloat, height: CGFloat, of whole: CGFloat, top: CGFloat = 0, foot: CGFloat = 0) -> CGFloat? {
            let start = isFromTop ? -top : now
            let room: CGFloat = 12, seen = (start + top)...max(start + top, start + height - foot)
            var to = row.lowerBound - top - room
            if isBroughtIntoSight {
                if seen.contains(row.lowerBound), seen.contains(row.upperBound) { return start == now ? nil : start }
                // One taller than the screen is seen from its top.
                if row.upperBound > seen.upperBound, row.upperBound - row.lowerBound + 2 * room < seen.upperBound - seen.lowerBound { to = row.upperBound + foot + room - height }
            }
            return min(max(-top, whole + foot - height), max(-top, to))
        }

        #if os(iOS)
        @MainActor
        func offset(for row: CGRect, in scroller: UIScrollView) -> CGFloat? {
            let edge = scroller.adjustedContentInset
            return offset(for: row.minY...max(row.minY, row.maxY), now: scroller.contentOffset.y, height: scroller.bounds.height, of: scroller.contentSize.height, top: edge.top, foot: edge.bottom)
        }
        #endif
    }
    @Published public var scrollToRow: ScrollToRowRequest?

    public func popPage() {
        closeDrawer()
        pendingPop = UUID()
    }

    /// Closes a page that is done with, as the paywall is once somebody has bought. False when it isn't the one on top:
    /// they have moved on.
    func close(page slug: String) -> Bool {
        if let closePushedPage { return closePushedPage(slug) }
        guard currentPageSlug == slug else { return false }
        popPage()
        return true
    }

    /// A run whose mutation has an `action.after` (a countdown, a summary, a
    /// page): CmsAppView draws it (CmsMutationAfterOverlay) and clears it.
    public struct PendingAfter: Identifiable, Equatable {
        public let id = UUID()
        public let after: CmsMutationAfter
        public let result: CmsJSON?
        /// What was sent, by input.
        var sent: [String: CmsJSON] = [:]
        /// What goes last, once the steps are done: the paywall (`after.offer`), or else the question about the app
        /// (`after.askForReview`).
        var offer: CmsAfterOffer?
        var review: CmsReviewRequest?
    }
    @Published public var pendingAfter: PendingAfter?
    /// The countdown, rounding or summary after a run is on screen, or about to be: a record that opens by itself
    /// when it is ready for review (CmsReviewLauncher) waits for it.
    @Published var showingAfter = false
    /// Whether something here draws the countdown (CmsMutationAfterOverlay).
    var drawsAfter = false
    /// A payment an action waits for (CmsPayments.swift), and whether something here shows one (`CmsPaymentStep`).
    @Published var payment: Payment?
    var drawsPayments = false
    #if os(iOS)
    /// On a phone in Sites, where what this opens over everything is drawn. Nil in an app of its own, where iOS opens it.
    weak var phoneLayer: RipulPhoneLayer?
    #endif
    /// What a run changed, to be read again once its countdown covers the page.
    private var underCover: [String] = []
    /// Draws one of the site's pages for a sheet, set by the app that holds the pages (CmsAppView).
    var sitePage: ((String) -> AnyView)?

    #if os(iOS)
    /// Files chosen on the form being saved now.
    var waitingFiles: CmsWaitingFiles?
    #endif

    private func announceAfter(_ slug: String, result: CmsJSON?, sent: [String: CmsJSON]?) {
        #if os(iOS)
        if let files = waitingFiles, files.mutation == slug {
            waitingFiles = nil
            Task { await send(files, savedAs: result) }
        }
        #endif
        let after = mutationDefs[slug]?.action?.after
        let offer = CmsAfterOffer(after?.objectValue?["offer"], result: result)
        let review = CmsReviewRequest(after?.objectValue?["askForReview"], result: result, app: siteApp)
        if let steps = CmsMutationAfter(after) {
            pendingAfter = PendingAfter(after: steps, result: result, sent: (sent ?? [:]).mapValues { $0.objectValue?["value"] ?? $0 }, offer: offer, review: review)
        } else {
            endWith(offer, review)
        }
    }
    /// What a run changed is read again: at once, or behind the countdown that is about to come up. A page that read itself again
    /// while the countdown slid over it was seen emptying.
    private func readAgain(_ def: CmsMutationDef?) {
        let changed = def?.invalidateQueries ?? []
        guard drawsAfter, CmsMutationAfter(def?.action?.after)?.countdown != nil else {
            for querySlug in changed { invalidate(querySlug) }
            return
        }
        underCover += changed
        // Should it not come up after all.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.pageCovered()
        }
    }

    func pageCovered() {
        let changed = underCover
        underCover = []
        for querySlug in changed { invalidate(querySlug) }
    }

    /// Slug of the page currently rendered — drives nav active states.
    @Published public var currentPageSlug: String?
    /// Shell pattern: the routed page rendered inside the shell page's
    /// `pageOutlet` block. nil = no shell active (page renders standalone)
    /// or the shell itself is the active page.
    @Published public var outletPage: CmsPage?
    /// Current page's native sidebar affordances (page settings). Set with
    /// currentPageSlug before the page renders.
    public var pageSidebarIcon = false
    public var pageSidebarEdgeSwipe = true
    /// Sidebar slots registered for edge swipe — the sidebar layout
    /// publishes them as it renders; CmsPageView overlays screen-edge
    /// strips (content-level gestures lose the touch competition against
    /// nested scroll views). Cleared on page swap.
    @Published public var edgeSwipeLeftSlot: CmsPageBlocks?
    @Published public var edgeSwipeRightSlot: CmsPageBlocks?
    /// Which sidebar layout registered each slot: a layout releases only
    /// its own registration (a copy replaced as a page first loads used to
    /// clear its successor's equal slot as it disappeared).
    public var edgeSwipeLeftOwner: UUID?
    public var edgeSwipeRightOwner: UUID?
    /// The registered regions' drawer widths (the sidebar layout's
    /// `drawerWidth` on this screen, else its `sidebarWidth`s); nil = the drawer's default.
    public var edgeSwipeLeftWidth: CGFloat?
    public var edgeSwipeRightWidth: CGFloat?
    /// Left-edge recognizer status for the runtime inspector.
    @Published public var leftEdgeDebug: String = "not installed"

    /// Grid-view request (`<gridSlug>` + view id) — the native reading of
    /// the `?view=` deep-link param and the `switchGridView` nav action.
    /// The matching gridViewSwitcher consumes and clears it.
    public struct GridViewRequest: Equatable {
        public let gridId: String
        public let viewId: String
    }
    @Published public var gridViewRequest: GridViewRequest?

    /// Navigate to a portal page, optionally carrying a `<gridSlug>:<viewId>`
    /// view ref (the web's grid-view deep link) and optional route params.
    public func navigate(toPage slug: String, viewRef: String? = nil, params: [String: String] = [:]) {
        if let viewRef {
            let parts = viewRef.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                gridViewRequest = GridViewRequest(gridId: parts[0], viewId: parts[1])
            }
        }
        closeDrawer()
        if let selling, slug == selling.site.paywall { selling.opening() }
        pendingNavigation = PageNavigation(pageSlug: slug, params: params)
    }

    /// Mark the site's onboarding flow complete on this device and enter the site,
    /// optionally opening a page (with `@query.column` templates resolved) or tab.
    public func completeOnboarding(page: String? = nil, tab: String? = nil) {
        let resolvedPage = page.flatMap { CmsSiteOnboarding.resolveTargetSlug(resolveTemplate($0)) }
        let resolvedTab = tab.flatMap { CmsSiteOnboarding.resolveTargetSlug(resolveTemplate($0)) }
        closeDrawer()
        onCompleteOnboarding?(resolvedPage, resolvedTab)
    }

    /// Clear onboarding completion on this device and replay from `siteOnboarding.pageSlug`.
    public func resetOnboarding() {
        closeDrawer()
        onResetOnboarding?()
    }

    /// Navigate to a registered native host screen (`CmsHostScreen`).
    public func navigate(toHost route: String, params: [String: String] = [:]) {
        guard !route.isEmpty else { return }
        closeDrawer()
        pendingHostNavigation = HostNavigation(route: route, params: params)
    }

    public func setGridViewState(_ gridSlug: String, state: CmsJSON?) {
        if let state {
            gridViewStates[gridSlug] = state
        } else {
            gridViewStates.removeValue(forKey: gridSlug)
        }
    }

    /// View-state keys that are applied separately (sort, filter, query override)
    /// and are NOT merged into the block's visual props — mirrors
    /// CmsAgGridBlock.viewExcludedKeys.
    private static let agGridViewExcludedKeys: Set<String> = [
        "tableSlug", "querySlug", "editMutationSlug", "insertMutationSlug",
        "deleteMutationSlug", "filterModel", "sortModel", "columnOrder",
    ]

    /// Effective display props for a block: base props with the active view
    /// state merged on top, exactly as the renderer sees them. Only agGrid
    /// blocks carry view state; all others return base props unchanged.
    public func effectiveDisplayProps(for block: CmsBlock) -> [String: CmsJSON] {
        guard block.type == "agGrid" else { return block.props }
        let outputSlug = block.slug ?? block.id
        guard let viewState = gridViewStates[outputSlug]?.objectValue else { return block.props }
        var merged = block.props
        for (key, value) in viewState where !Self.agGridViewExcludedKeys.contains(key) {
            merged[key] = value
        }
        return merged
    }

    /// True when an agGrid block has an active saved-view override — used by
    /// the inspector to signal that displayed props reflect the view, not just
    /// the base block.
    public func hasActiveViewState(for block: CmsBlock) -> Bool {
        guard block.type == "agGrid" else { return false }
        return gridViewStates[block.slug ?? block.id] != nil
    }

    /// Patch one key in the active view state for the given grid slug — used
    /// by the inspector to make edits visible immediately when a view is active
    /// (the view state overrides the base block's prop; without this the edit
    /// snaps back because the view's old value wins the merge).
    public func updateViewStateProp(_ slug: String, key: String, value: CmsJSON?) {
        guard var state = gridViewStates[slug]?.objectValue else { return }
        if let value { state[key] = value } else { state.removeValue(forKey: key) }
        gridViewStates[slug] = .object(state)
    }

    /// Active read-query override per target grid slug — the native twin of the
    /// gridViewSwitcher's `queryOverride` channel. Kept separate from
    /// `gridViewStates` so it never leaks into the captured view-state blob;
    /// blank/absent = the grid keeps its authored base `querySlug`.
    @Published public private(set) var gridQueryOverrides: [String: String] = [:]

    /// Re-bind (or clear) a grid's read query — set by a gridViewSwitcher when
    /// a view carries its own `querySlug` and `switchesQuery` is on. The grid's
    /// editing (table / mutations) stays on its base binding, like the web.
    public func setGridQueryOverride(_ gridSlug: String, querySlug: String?) {
        if let querySlug, !querySlug.isEmpty {
            gridQueryOverrides[gridSlug] = querySlug
        } else {
            gridQueryOverrides.removeValue(forKey: gridSlug)
        }
    }

    /// Last successfully-applied param hash per query, to skip no-op refetches.
    private var appliedParamsHash: [String: String] = [:]
    private var debounceTasks: [String: Task<Void, Never>] = [:]
    /// Last seen result schema per slug — types selection-sourced params.
    private var schemas: [String: [CmsQueryResultColumn]] = [:]

    public init(cmsId: String, client: CmsClient,
                connectivity: CmsConnectivityMonitor = .shared,
                outboxDirectory: URL? = nil) {
        self.cmsId = cmsId
        self.client = client
        self.connectivity = connectivity
        let scope = client.launchSession?.scopeDigest ?? "site-\(cmsId)"
        self.outbox = CmsOfflineOutbox(scopeKey: scope, baseDirectory: outboxDirectory)
        outbox.isKept = !client.keepsNothing
        // The initial page may already exist when the host binds its resources.
        // Follow the current resource so changes from retired revisions are ignored.
        let choices = client.launchSession?.didBind.prepend(())
            .map { client.resources.changes }
            .switchToLatest()
            .eraseToAnyPublisher() ?? client.resources.changes.eraseToAnyPublisher()
        optionChanges = choices.sink { [weak self] in
            Task { @MainActor in self?.resetChoices() }
        }
        connectivitySub = connectivity.$reconnectCount.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in await self?.handleReconnect() }
        }
        launchBindSub = client.launchSession?.didBind.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.connectivity.isOnline, self.outbox.pendingCount > 0 else { return }
                await self.drainOfflineOutbox()
            }
        }
        pagesAskedSub = client.launchSession?.pagesAsked.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.askAgain(keepingChoices: true) }
        }
        // Restore persisted parameter values (the user's last filter
        // settings) — the runtime is rebuilt per page entry, so without this
        // every visit resets controls like the calendar predicate.
        if client.launchSession == nil, !client.keepsNothing, let data = UserDefaults.standard.data(forKey: Self.parametersKey(cmsId)),
           let restored = try? JSONDecoder().decode([String: CmsJSON].self, from: data) {
            parameters = restored
        }
        Task { @MainActor [weak self] in
            await self?.restoreOfflineOutbox()
        }
    }

    private func restoreOfflineOutbox() async {
        guard !client.keepsNothing else { return }
        await outbox.restore()
        let slugs = outbox.affectedQuerySlugs
        if !slugs.isEmpty {
            reapplyOptimisticOverlays(for: slugs)
        }
        if connectivity.isOnline, outbox.pendingCount > 0 {
            await drainOfflineOutbox()
        }
    }

    private func cachedRowsLookup(_ slug: String) -> [[String: CmsJSON]] {
        if let base = baseQueryResults[slug] { return base.rows }
        if case .ok(let res) = queryStorage[slug] { return res.rows }
        if let warm = peekCachedResult(for: slug) { return warm.rows }
        if let anyCached = resultCache[slug]?.values.first { return anyCached.result.rows }
        return []
    }

    private func activeParamsDictionary(for querySlug: String) -> [String: CmsJSON]? {
        guard !Self.isHostQuery(querySlug), viewDefs[querySlug] == nil else { return nil }
        if case .ready(let params) = resolveParams(for: querySlug) {
            return params
        }
        return nil
    }

    private func overlayedResult(
        for querySlug: String,
        base: CmsQueryResult,
        params: [String: CmsJSON]? = nil
    ) -> CmsQueryResult {
        let activeParams = params ?? activeParamsDictionary(for: querySlug)
        return outbox.applyOptimisticOverlays(
            to: querySlug,
            base: base,
            activeParams: activeParams
        ) { [weak self] slug in
            self?.cachedRowsLookup(slug) ?? []
        }
    }

    private func publishResolved(
        _ querySlug: String,
        base: CmsQueryResult,
        hash: String? = nil,
        params: [String: CmsJSON]? = nil
    ) {
        baseQueryResults[querySlug] = base
        if let hash { baseQueryHashes[querySlug] = hash }
        let resolved = overlayedResult(for: querySlug, base: base, params: params)
        let unchanged: Bool = {
            if let hash, appliedParamsHash[querySlug] != hash { return false }
            guard case .ok(let prior) = queryStorage[querySlug] else { return false }
            return prior == resolved
        }()
        if !unchanged {
            schemas[querySlug] = resolved.schema
            if let hash { appliedParamsHash[querySlug] = hash }
            setQueryState(querySlug, .ok(resolved), bumpVersion: true)
            reconcileSelections(for: querySlug, rows: resolved.rows)
        }
    }

    private func reapplyOptimisticOverlays(for slugs: Set<String>) {
        for slug in slugs {
            let warmBase = baseQueryResults[slug] ?? peekCachedResult(for: slug)
            let isLoaded = queryStorage[slug] != nil
            guard warmBase != nil || isLoaded else {
                if outbox.hasOptimisticRules(for: slug) {
                    querySlot(for: slug).version += 1
                    queriesDidChange.send(slug)
                }
                continue
            }
            let base = warmBase ?? CmsQueryResult(rows: [], schema: [])
            let resolved = overlayedResult(for: slug, base: base)
            schemas[slug] = resolved.schema
            setQueryState(slug, .ok(resolved), bumpVersion: true)
            reconcileSelections(for: slug, rows: resolved.rows)
        }
    }

    /// Replays queued offline mutations in FIFO order and refreshes affected
    /// queries once each server write is acknowledged.
    public func drainOfflineOutbox() async {
        guard connectivity.isOnline, !client.resources.isClosed else { return }
        if let reason = client.readOnlyReason, !reason.isEmpty { return }
        outboxRetryTask?.cancel()
        outboxRetryTask = nil
        await outbox.drain(
            isOnline: connectivity.isOnline,
            reconnectCount: connectivity.reconnectCount,
            executor: { [weak self] slug, params in
                guard let self else { throw CancellationError() }
                return try await self.executeSavedMutation(slug, params: params)
            },
            onItemSynced: { [weak self] item, _ in
                guard let self else { return }
                self.connectivity.noteNetworkSuccess()
                var touched = Set(item.invalidateQueries)
                for rule in item.optimistic { touched.insert(rule.targetQuery) }
                for slug in Set(item.optimistic.map(\.targetQuery)) {
                    guard let base = self.baseQueryResults[slug] ?? self.peekCachedResult(for: slug) else { continue }
                    self.baseQueryResults[slug] = self.outbox.settled(item, in: slug, base: base, activeParams: self.activeParamsDictionary(for: slug)) { [weak self] in
                        self?.cachedRowsLookup($0) ?? []
                    }
                }
                self.reapplyOptimisticOverlays(for: touched)
                for slug in touched { self.invalidate(slug) }
            }
        )
        if outbox.pendingCount == 0 || !outbox.lastDrainHitNetworkError {
            outboxRetryAttempt = 0
        } else if connectivity.isOnline, connectivity.isRetrying || outboxRetryAttempt >= outboxTransientRetryDelaysNs.count {
            // Not a connection that is still settling: it is down, whatever the system says of it.
            connectivity.noteNetworkFailure()
        } else if connectivity.isOnline {
            let delay = outboxTransientRetryDelaysNs[outboxRetryAttempt]
            outboxRetryAttempt += 1
            outboxRetryTask = Task { @MainActor [weak self] in
                if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
                guard !Task.isCancelled, let self, self.connectivity.isOnline, self.outbox.pendingCount > 0 else { return }
                await self.drainOfflineOutbox()
            }
        }
    }

    /// Updates a pending or failed queued offline mutation's parameters in place,
    /// re-projects optimistic query overlays immediately (including moving the
    /// row if its date or filter attributes changed), and retries draining if online.
    @discardableResult
    public func updateOfflineOutboxItem(_ id: UUID, params: [String: CmsJSON]) -> CmsOfflineOutbox.UpdateResult {
        let result = outbox.updateItem(id, params: params)
        if case .updated(let touched) = result {
            reapplyOptimisticOverlays(for: touched)
            if connectivity.isOnline, outbox.pendingCount > 0 {
                Task { @MainActor [weak self] in await self?.drainOfflineOutbox() }
            }
        }
        return result
    }

    /// Discards a failed or unwanted queued offline mutation (plus any queued
    /// operations linked to its temporary ID) and restores clean query state.
    public func discardOfflineOutboxItem(_ id: UUID) {
        let touched = outbox.discardItem(id)
        reapplyOptimisticOverlays(for: touched)
        if connectivity.isOnline {
            for slug in touched { invalidate(slug) }
        }
    }

    /// The person came back to the app, refreshed, or opened the list of what waits: a connection that failed is
    /// tried now, and what waits goes with it.
    public func tryAgain() {
        connectivity.tryAgain()
        guard connectivity.isOnline, outbox.pendingCount > 0 else { return }
        outboxRetryAttempt = 0
        Task { @MainActor [weak self] in await self?.drainOfflineOutbox() }
    }

    private func handleReconnect() async {
        outboxRetryAttempt = 0
        if outbox.pendingCount > 0, !(connectivity.isRetrying && outbox.lastDrainMayHaveArrived) {
            await drainOfflineOutbox()
        }
        // Retry any queries that failed or degraded while offline, plus revalidate persisted queries.
        for (slug, state) in queryStorage {
            if case .error = state {
                runQuery(slug, bypassCache: true)
            } else if partialViews.contains(slug) {
                runQuery(slug, bypassCache: true)
            } else if shouldPersist(slug) {
                runQuery(slug)
            }
        }
        // Clear failed option lists so open forms re-query online automatically.
        var clearedOptionErrors = false
        for (key, state) in optionLists {
            if case .error = state {
                optionLists.removeValue(forKey: key)
                clearedOptionErrors = true
            }
        }
        if clearedOptionErrors { optionListGeneration += 1 }
    }

    private static func parametersKey(_ cmsId: String) -> String {
        "io.ripul.cms.parameters.\(cmsId)"
    }

    public func schema(for querySlug: String) -> [CmsQueryResultColumn]? {
        schemas[querySlug]
    }

    public func state(for querySlug: String) -> QueryState {
        let active = querySlot(for: querySlug).state
        switch active {
        case .idle:
            if let warm = peekCachedResult(for: querySlug) {
                return .ok(overlayedResult(for: querySlug, base: warm))
            }
            if outbox.items.contains(where: { $0.optimistic.contains { $0.targetQuery == querySlug } }) {
                return .ok(overlayedResult(for: querySlug, base: CmsQueryResult(rows: [], schema: [])))
            }
            return .idle
        default:
            return active
        }
    }

    /// Pure read-only lookup of a warm cached entry for `querySlug`'s currently
    /// resolved params so pushed views render on frame 0 even before `.onAppear`.
    private func peekCachedResult(for querySlug: String) -> CmsQueryResult? {
        guard !Self.isHostQuery(querySlug), viewDefs[querySlug] == nil,
              client.launchSession?.isActive != false,
              let byHash = resultCache[querySlug], !byHash.isEmpty else { return nil }
        switch resolveParams(for: querySlug) {
        case .waiting: return nil
        case .static: return byHash[""]?.result
        case .ready(let params): return byHash[Self.stableHash(params)]?.result
        }
    }

    /// Pure read-only cache peek for adjacent periods (`offsets`, default `[-1, 1]`)
    /// of a `datePredicate`-parameterized query. Never triggers a network fetch;
    /// lets calendar pagers render cached previous/next month decorations mid-swipe.
    public func adjacentCachedRows(for querySlug: String, offsets: [Int] = [-1, 1]) -> [[String: CmsJSON]] {
        guard !querySlug.isEmpty,
              !Self.isHostQuery(querySlug),
              viewDefs[querySlug] == nil,
              let def = queryDefs[querySlug],
              let pair = dateRangeParamPair(for: def),
              case .ready(let activeParams) = resolveParams(for: querySlug),
              let from = Self.typedParamStringValue(activeParams[pair.fromParam]),
              let to = Self.typedParamStringValue(activeParams[pair.toParam]) else {
            return []
        }
        let byHash = resultCache[querySlug]
        let hasOptimistic = outbox.hasOptimisticRules(for: querySlug)
        guard (byHash?.isEmpty == false) || hasOptimistic else { return [] }
        var merged: [[String: CmsJSON]] = []
        for offset in offsets {
            guard let shifted = CmsDatePredicate.shiftRange(from: from, to: to, step: offset) else { continue }
            var shiftedParams = activeParams
            shiftedParams[pair.fromParam] = CmsParameterKinds.typedParam(shifted.from, type: "date")
            shiftedParams[pair.toParam] = CmsParameterKinds.typedParam(shifted.to, type: "date")
            let base = byHash?[Self.stableHash(shiftedParams)]?.result ?? CmsQueryResult(rows: [], schema: [])
            let resolved = hasOptimistic
                ? overlayedResult(for: querySlug, base: base, params: shiftedParams)
                : base
            if !resolved.rows.isEmpty {
                merged.append(contentsOf: resolved.rows)
            }
        }
        return merged
    }

    /// How old the site lets a query's rows be. A view's may be as old as its base query's.
    private func staleTimeSeconds(for querySlug: String) -> TimeInterval {
        guard let ms = queryDefs[viewDefs[querySlug]?.base ?? querySlug]?.cache?.staleTimeMs, ms.isFinite, ms > 0 else { return 0 }
        return min(ms, 86_400_000) / 1000.0
    }

    /// Whether a view was last read longer ago than that. It isn't in `resultCache`, whose entries know their age.
    private func isOldView(_ slug: String) -> Bool {
        let staleTime = staleTimeSeconds(for: slug)
        return staleTime > 0 && cacheClock().timeIntervalSince(viewsAsked[slug] ?? .distantPast) >= staleTime
    }

    private func cachedEntry(for querySlug: String, hash: String) -> (entry: CachedQueryEntry, isFresh: Bool)? {
        guard client.launchSession?.isActive != false,
              var entry = resultCache[querySlug]?[hash] else { return nil }
        let now = cacheClock()
        entry.lastAccessedAt = now
        resultCache[querySlug]?[hash] = entry
        let staleTime = staleTimeSeconds(for: querySlug)
        let isFresh = staleTime > 0 && now.timeIntervalSince(entry.fetchedAt) < staleTime
        return (entry, isFresh)
    }

    private func storeCacheEntry(for querySlug: String, hash: String, result: CmsQueryResult) {
        let now = cacheClock()
        resultCache[querySlug, default: [:]][hash] = CachedQueryEntry(
            result: result,
            fetchedAt: now,
            lastAccessedAt: now
        )
        evictCacheIfNeeded()
    }

    private func evictCacheIfNeeded() {
        var total = 0
        for bucket in resultCache.values { total += bucket.count }
        guard total > Self.maxCachedEntries else { return }
        while total > Self.maxCachedEntries {
            var oldestKey: (slug: String, hash: String)?
            var oldestTime = Date.distantFuture
            for (slug, bucket) in resultCache {
                for (hash, entry) in bucket where entry.lastAccessedAt < oldestTime {
                    oldestTime = entry.lastAccessedAt
                    oldestKey = (slug, hash)
                }
            }
            guard let victim = oldestKey else { break }
            resultCache[victim.slug]?.removeValue(forKey: victim.hash)
            if resultCache[victim.slug]?.isEmpty == true {
                resultCache.removeValue(forKey: victim.slug)
            }
            total -= 1
        }
    }

    private func shouldPersist(_ querySlug: String) -> Bool {
        if queryDefs[querySlug]?.cache?.persist == "device" { return true }
        if let view = viewDefs[querySlug] {
            guard queryDefs[view.base]?.cache?.persist == "device" else { return false }
            let explicitlyDisabled = view.queries.contains { queryDefs[$0]?.cache?.persist == "none" }
            return !explicitlyDisabled
        }
        return false
    }

    private func persistMaxAge(_ querySlug: String) -> TimeInterval {
        if let ms = queryDefs[querySlug]?.cache?.persistMaxAgeMs, ms.isFinite {
            return max(60, min(30 * 86_400, ms / 1000))
        }
        if let view = viewDefs[querySlug] {
            let ages = view.queries.compactMap { queryDefs[$0]?.cache?.persistMaxAgeMs }.filter(\.isFinite)
            if let best = ages.max() {
                return max(60, min(30 * 86_400, best / 1000))
            }
        }
        return 7 * 86_400
    }

    private func clearCache(for querySlug: String) {
        invalidationEpoch[querySlug, default: 0] += 1
        let prefix = querySlug + "#"
        for key in Array(prefetchTasks.keys) where key.hasPrefix(prefix) {
            prefetchTasks.removeValue(forKey: key)?.cancel()
        }
        prefetchBatchTasks.removeValue(forKey: querySlug)?.cancel()
        prefetchBatchTasks.removeValue(forKey: "adjacent:\(querySlug)")?.cancel()
        resultCache.removeValue(forKey: querySlug)
        appliedParamsHash.removeValue(forKey: querySlug)
        // Keep persisted disk snapshots intact across invalidations/refreshes so
        // offline relaunches always have saved data; fresh online fetches overwrite
        // them in place (write-through), and sign-out / 401 wipes them.
    }

    // MARK: - Whose rows these are

    /// On a site that signs people in by an emailed code: their address, or nil for a visitor. In an app that signs people in itself each of them has a
    /// session, and a runtime, of their own.
    private var readAs: String?

    /// What was in use as somebody else took over, until it is asked for again as them.
    private var leftBehind: Set<String>?

    /// Somebody else is using the site from now on, or nobody signed in is. What was read, chosen and offered until now is forgotten at once, before the
    /// site is asked for anything as them: an answer still on its way comes to nothing, and what waits for a connection stays with whoever made it. The
    /// same person read again keeps everything. `personChanged` goes on from here, once it is known how the site takes them.
    func putAwayWhatOthersRead(than person: String?) {
        let person = person?.lowercased()
        guard person != readAs else { return }
        let wasVisitor = readAs == nil
        readAs = person
        // The same save, made by two people, is two saves.
        inFlightMutationOutcomes = [:]
        inFlightMutationResults = [:]
        keptForms.putAway()
        outbox.handOver(to: outboxScope(person))
        // What a visitor was shown is nobody's in particular, and somebody who signs in half way through booking goes on from where they were.
        guard !wasVisitor else { return leftBehind = leftBehind ?? [] }
        let asked = queryStorage.keys.filter { !Self.isHostQuery($0) }
        for task in debounceTasks.values { task.cancel() }
        debounceTasks = [:]
        clearAllCaches()
        baseQueryResults = [:]
        baseQueryHashes = [:]
        viewResults = [:]
        viewsAsked = [:]
        runHashes = [:]
        for slug in asked {
            _ = nextRun(slug)
            forgetQueryState(slug)
        }
        invalidateOptions()
        // Chosen rows are theirs as much as the rows they came from, and so is what a list on the page was left at.
        let lists = Set(listChoices.keys)
        selections = selections.filter { Self.isHostQuery($0.key) || !asked.contains($0.key) && !lists.contains($0.key) }
        listChoices = [:]
        rememberedChoices = [:]
        lastMutationConflict = nil
        leftBehind = (leftBehind ?? []).union(asked)
        departures += 1
    }

    /// It is known who is using the site and how it takes them: what is in use is asked for as them, and what waits of theirs goes up. Android's twin is
    /// `CmsRuntime.personChanged`.
    func personChanged(to person: String?) async {
        putAwayWhatOthersRead(than: person)
        guard leftBehind != nil else { return }
        await outbox.restoreKept()
        guard person?.lowercased() == readAs, let asked = leftBehind else { return }
        leftBehind = nil
        reapplyOptimisticOverlays(for: outbox.affectedQuerySlugs)
        // Rows still shown are a visitor's: they stay until this person's are in.
        askAgain(keepingChoices: true)
        for slug in asked { ensureLoaded(slug) }
        // On its own: the page doesn't wait for it.
        if outbox.pendingCount > 0 { Task { [weak self] in await self?.drainOfflineOutbox() } }
    }

    /// Goes up by one as somebody who was signed in has gone, for what is kept of theirs outside the pages (the widgets' rows).
    @Published public internal(set) var departures = 0

    /// Whether a save is still for whoever is using the site. One a visitor pressed goes on as whoever signed in: it was their own.
    private func isHere(_ person: String?) -> Bool { person == nil || person == readAs }

    /// A save whose maker has gone isn't made as the next one: it waits for them, where it can wait.
    private func putAside(_ slug: String, def: CmsMutationDef?, spec: CmsActionOfflineSpec?, params: [String: CmsJSON]?, pressed: Date,
                          for person: String?) async -> Bool {
        guard let spec, spec.isQueueable, outbox.isKept else { return false }
        await outbox.enqueue(for: outboxScope(person), slug: slug, displayName: def?.name.flatMap { $0.isEmpty ? nil : $0 } ?? slug,
                             params: params, spec: spec, invalidateQueries: def?.invalidateQueries ?? [], now: pressed)
        return true
    }
    private static let goneBeforeSaving = "This wasn’t saved: you were signed out first."

    private func outboxScope(_ person: String?) -> String {
        "site-\(cmsId)" + (person.map { "-" + CmsCacheKey.digest(["person", $0]) } ?? "")
    }

    /// Clear every in-memory cached query result and cancel all in-flight/queued
    /// prefetches (used on pull-to-refresh and reconnects). Persisted device
    /// snapshots remain intact and are overwritten in place on fresh responses.
    public func clearAllCaches() {
        for task in prefetchTasks.values { task.cancel() }
        prefetchTasks.removeAll()
        for task in prefetchBatchTasks.values { task.cancel() }
        prefetchBatchTasks.removeAll()
        let slugs = Set(resultCache.keys).union(queryStorage.keys).union(invalidationEpoch.keys)
        for slug in slugs { invalidationEpoch[slug, default: 0] += 1 }
        resultCache.removeAll()
        appliedParamsHash.removeAll()
        partialViews.removeAll()
        bootPrefetchScheduled = false
    }

    // MARK: - Loading

    public func optionList(_ querySlug: String, params: [String: CmsJSON]) -> QueryState {
        optionLists[Self.optionListKey(querySlug, params: params)] ?? .idle
    }

    /// Runs a choice list's query for these params unless it has run or is
    /// running (a failure stays until `reload`, so a rebuilt row can't retry
    /// in a loop); `reload` runs it again, e.g. after a choice is added.
    /// Persists opt-in (`cache.persist == "device"`) option lists — including
    /// views whose base/sources persist — so dropdowns like job + role pickers
    /// work offline across app restarts.
    public func ensureOptionList(_ querySlug: String, params: [String: CmsJSON], reload: Bool = false) {
        guard !querySlug.isEmpty else { return }
        let key = Self.optionListKey(querySlug, params: params)
        // A failure stays here too. Its message takes the spinner's place, which asks for the list again, so
        // retrying on the way in asked several times a second for as long as the form was open. `reload` is
        // the person's Try again, and `handleReconnect` forgets the failures of having had no signal.
        if !reload, !staleOptions.contains(key), optionLists[key] != nil { return }
        guard !client.resources.isClosed else { return }
        let priorOk: CmsQueryResult? = {
            if case .ok(let res) = optionLists[key] { return res }
            return nil
        }()
        let request = UUID()
        optionRequests[key] = request
        staleOptions.remove(key)
        if priorOk == nil { optionLists[key] = .loading }
        let typed = Self.textParams(params)
        let hash = Self.stableHash(typed)
        let persistEnabled = shouldPersist(querySlug)
        let persistMaxAgeSeconds = persistMaxAge(querySlug)
        let session = client.launchSession
        Task {
            var hydratedFromDisk: CmsQueryResult? = priorOk
            if hydratedFromDisk == nil, persistEnabled, let session {
                if let persisted = await session.snapshots.loadPersisted(
                    session.id,
                    cmsId: self.cmsId,
                    querySlug: querySlug,
                    hash: hash,
                    maxAge: persistMaxAgeSeconds,
                    allowExpired: !self.connectivity.isOnline
                ),
                self.optionRequests[key] == request,
                !self.client.resources.isClosed,
                session.isActive {
                    hydratedFromDisk = persisted
                    self.optionLists[key] = .ok(persisted)
                }
            }
            if !self.connectivity.isOnline {
                if hydratedFromDisk == nil {
                    self.optionLists[key] = .error("You're offline — connect to load options.")
                }
                return
            }
            do {
                let result = try await self.executeSavedQuery(querySlug, params: typed)
                guard self.optionRequests[key] == request, !self.client.resources.isClosed else { return }
                self.connectivity.noteNetworkSuccess()
                self.optionLists[key] = .ok(result)
                if persistEnabled, let session, session.isActive {
                    let cmsId = self.cmsId
                    Task {
                        await session.snapshots.savePersisted(
                            session.id,
                            cmsId: cmsId,
                            querySlug: querySlug,
                            hash: hash,
                            result: result
                        )
                    }
                }
            } catch {
                guard self.optionRequests[key] == request, !self.client.resources.isClosed else { return }
                let isNetworkErr = CmsOfflineError.isNetworkError(error)
                if isNetworkErr {
                    self.connectivity.noteNetworkFailure()
                    if hydratedFromDisk == nil, persistEnabled, let session, session.isActive,
                       let stale = await session.snapshots.loadPersisted(
                           session.id,
                           cmsId: self.cmsId,
                           querySlug: querySlug,
                           hash: hash,
                           maxAge: persistMaxAgeSeconds,
                           allowExpired: true
                       ),
                       self.optionRequests[key] == request {
                        self.optionLists[key] = .ok(stale)
                        return
                    }
                    if let hydratedFromDisk {
                        self.optionLists[key] = .ok(hydratedFromDisk)
                        return
                    }
                    self.optionLists[key] = .error("You're offline — connect to load options.")
                    return
                }
                self.optionLists[key] = .error(error.localizedDescription)
            }
        }
    }

    /// A choice list's rows, read now: for what lasts minutes, such as a file's signed address. The list on screen has them too.
    func freshOptions(_ querySlug: String, params: [String: CmsJSON]) async -> [[String: CmsJSON]]? {
        guard let result = try? await executeSavedQuery(querySlug, params: Self.textParams(params)), !client.resources.isClosed else { return nil }
        optionLists[Self.optionListKey(querySlug, params: params)] = .ok(result)
        return result.rows
    }

    /// A choice list's params (and its create mutation's) as the web sends
    /// them: each `{ type: 'string', value }`, the value as text or null. The
    /// query and mutation routes drop a bare value.
    public static func textParams(_ params: [String: CmsJSON]) -> [String: CmsJSON] {
        params.mapValues { value in
            if case .null = value { return .object(["type": .string("string"), "value": .null]) }
            return .object(["type": .string("string"), "value": .string(CmsCards.text(value))])
        }
    }

    /// A row's private text, which the host keeps out of every query and function. Nothing when it has none.
    func privateValues(_ slug: String, row: [String: CmsJSON]) async -> [String: CmsJSON]? {
        guard let library = try? await client.operationLibrary?(), let read = library.host.readPrivate else { return nil }
        return try? read(slug, row, [:])
    }

    public static func optionListKey(_ querySlug: String, params: [String: CmsJSON]) -> String {
        querySlug + "?" + params.sorted { $0.key < $1.key }
            .map { "\($0.key)=\(CmsCards.text($0.value))" }.joined(separator: "&")
    }

    /// Lazy fetch — first caller triggers the run, others observe.
    /// Serves fresh multi-key session cache hits synchronously with zero redraw;
    /// when a cached entry has aged past `staleTimeMs`, keeps it visible while
    /// revalidating silently in the background.
    public func ensureLoaded(_ querySlug: String) {
        guard !querySlug.isEmpty else { return }
        if Self.isHostQuery(querySlug) {
            if let selling, CmsSelling.owns(querySlug) { return selling.wanted(querySlug) }
            if querySlug == CmsKeptForms.query { return keptForms.wanted() }
            #if os(iOS)
            if querySlug == CmsPermissionsRow.query { return permissions.wanted() }
            #endif
            if case .idle = queryStorage[querySlug] ?? .idle {
                setQueryState(querySlug, .ok(CmsQueryResult(rows: [], schema: [])), bumpVersion: true)
            }
            return
        }
        let active = queryStorage[querySlug] ?? .idle
        switch active {
        case .idle:
            runQuery(querySlug)
        case .ok:
            // Upgrade degraded/partial views as soon as connectivity returns, and read an old one again.
            if viewDefs[querySlug] != nil {
                if partialViews.contains(querySlug) || isOldView(querySlug), connectivity.isOnline {
                    runQuery(querySlug, bypassCache: true)
                }
                return
            }
            // If params changed since this slug last ran, or its declared staleTimeMs
            // elapsed, promote from cache or revalidate silently without blanking.
            let hash: String
            let params: [String: CmsJSON]?
            switch resolveParams(for: querySlug) {
            case .waiting: return
            case .static: hash = ""; params = nil
            case .ready(let p): hash = Self.stableHash(p); params = p
            }
            if appliedParamsHash[querySlug] != hash {
                startRun(querySlug, params: params, hash: hash)
            } else {
                dropOtherRun(querySlug, hash: hash)
                if staleTimeSeconds(for: querySlug) > 0, let hit = cachedEntry(for: querySlug, hash: hash), !hit.isFresh {
                    startRun(querySlug, params: params, hash: hash)
                }
            }
        default:
            return
        }
    }

    private func runQuery(_ querySlug: String, bypassCache: Bool = false) {
        if Self.isHostQuery(querySlug) {
            if querySlug == CmsKeptForms.query { keptForms.wanted(again: true) }
            return
        }
        if let view = viewDefs[querySlug] {
            // A view's params are its base query's.
            switch resolveParams(for: view.base) {
            case .waiting(let reason): setQueryState(querySlug, .waiting(reason))
            case .static: startViewRun(view, params: nil)
            case .ready(let params): startViewRun(view, params: params)
            }
            return
        }
        let resolution = resolveParams(for: querySlug)
        switch resolution {
        case .waiting(let reason):
            setQueryState(querySlug, .waiting(reason))
            return
        case .static:
            startRun(querySlug, params: nil, hash: "", bypassCache: bypassCache)
        case .ready(let params):
            startRun(querySlug, params: params, hash: Self.stableHash(params), bypassCache: bypassCache)
        }
    }

    /// Each query's or view's latest run. Only the latest run's answer is
    /// applied: an older one arriving last would put back rows from before a
    /// save (Multi-add refreshes seven queries at once; WAC Next's calendar
    /// lost the two new days that way on Android, 3 November 2026).
    private var runNumbers: [String: Int] = [:]

    private func nextRun(_ slug: String) -> Int {
        let n = (runNumbers[slug] ?? 0) + 1
        runNumbers[slug] = n
        return n
    }

    private func isLatestRun(_ slug: String, _ n: Int) -> Bool { runNumbers[slug] == n }

    /// What the read on its way was asked for with, by query (the hash of its params), until its rows are painted.
    private var runHashes: [String: String] = [:]

    /// What is shown is what is wanted again, so a read on its way for something else is of no use: a week, and then the month it was on
    /// before the week had come. Left to land, the week's rows were shown as the month's (found on Android, 31 December 2026).
    private func dropOtherRun(_ querySlug: String, hash: String) {
        guard let other = runHashes[querySlug], other != hash else { return }
        runHashes[querySlug] = nil
        _ = nextRun(querySlug)
        setPreview(querySlug, nil)
    }

    /// True when `querySlug` is bound to a required, single-row parent entity
    /// (for example a master→detail query bound to `@id` from a parent list).
    /// Switching to an uncached entity clears the prior entity's rows so the wrong
    /// record is never briefly shown; same-page filter, disclosure/fold, and period
    /// refetches on lists keep their current rows visible so folding a group or
    /// toggling filters never flashes a loading skeleton.
    private func isEntityDetailQuery(_ querySlug: String) -> Bool {
        guard let sources = queryDefs[querySlug]?.paramSources, !sources.isEmpty else { return false }
        return sources.values.contains { src in
            guard src.parameter == nil,
                  let parent = src.sourceQuerySlug, !parent.isEmpty,
                  parent != querySlug,
                  src.mode != "multi",
                  src.optional != true else { return false }
            return true
        }
    }

    private func startRun(_ querySlug: String, params: [String: CmsJSON]?, hash: String, bypassCache: Bool = false) {
        let session = client.launchSession
        let policy = session?.policy(cmsId, querySlug)
        setPreview(querySlug, nil)

        var silentRevalidation = false
        if !bypassCache, let hit = cachedEntry(for: querySlug, hash: hash) {
            publishResolved(querySlug, base: hit.entry.result, hash: hash)
            if hit.isFresh || !connectivity.isOnline {
                _ = nextRun(querySlug)
                runHashes[querySlug] = nil
                schedulePrefetches(forParent: querySlug, rows: hit.entry.result.rows)
                scheduleAdjacentPeriodPrefetches(for: querySlug, params: params)
                scheduleBootPrefetchesIfNeeded()
                return
            }
            // Stale-while-revalidate: keep the cached rows rendered and refresh quietly.
            silentRevalidation = true
        } else {
            // Keep existing rows visible when revalidating the same entity (e.g.
            // pull-to-refresh or post-mutation refresh) or a list; switch to `.loading` when
            // navigating to a different uncached entity so the prior entity never flashes.
            let keepExisting: Bool = {
                guard case .ok = queryStorage[querySlug] else { return false }
                if bypassCache || appliedParamsHash[querySlug] == hash { return true }
                return !isEntityDetailQuery(querySlug)
            }()
            if !keepExisting {
                setQueryState(querySlug, .loading)
            }
        }

        let run = nextRun(querySlug)
        runHashes[querySlug] = hash
        let epoch = invalidationEpoch[querySlug, default: 0]
        if !silentRevalidation, let policy, let session, previewReads.insert(querySlug).inserted {
            Task { [weak self] in
                guard let preview = await session.snapshots.load(session.id, policy: policy, params: params ?? [:]),
                      let self, self.isLatestRun(querySlug, run), session.isActive,
                      case .loading = self.state(for: querySlug) else { return }
                self.setPreview(querySlug, preview)
            }
        }
        let flightKey = "\(querySlug)#\(hash)"
        let existingPrefetch = bypassCache ? nil : prefetchTasks[flightKey]
        let persistEnabled = shouldPersist(querySlug)
        let persistMaxAgeSeconds = persistMaxAge(querySlug)
        Task {
            var hydratedFromDisk = false
            if (!bypassCache || !self.connectivity.isOnline), !silentRevalidation, persistEnabled, let session {
                if let persisted = await session.snapshots.loadPersisted(
                    session.id,
                    cmsId: self.cmsId,
                    querySlug: querySlug,
                    hash: hash,
                    maxAge: persistMaxAgeSeconds,
                    allowExpired: !self.connectivity.isOnline
                ),
                self.isLatestRun(querySlug, run),
                self.invalidationEpoch[querySlug, default: 0] == epoch,
                session.isActive {
                    hydratedFromDisk = true
                    self.publishResolved(querySlug, base: persisted, hash: hash)
                    self.schedulePrefetches(forParent: querySlug, rows: persisted.rows)
                    self.scheduleBootPrefetchesIfNeeded()
                }
            }
            if !self.connectivity.isOnline, hydratedFromDisk {
                return
            }
            var fallbackFromDisk: CmsQueryResult?
            let answer: Result<CmsQueryResult, Error>
            do {
                if let existingPrefetch, let prefetched = await existingPrefetch.value,
                   self.invalidationEpoch[querySlug, default: 0] == epoch {
                    answer = .success(prefetched)
                } else {
                    answer = .success(try await self.executeSavedQuery(querySlug, params: params))
                }
            } catch {
                if case CmsClientError.http(401, _) = error {
                    self.resultCache.removeAll()
                    if let session {
                        try? await session.close()
                    }
                    if self.isLatestRun(querySlug, run) {
                        self.setQueryState(querySlug, .error(error.localizedDescription), bumpVersion: true)
                    }
                    return
                }
                if CmsOfflineError.isNetworkError(error), !hydratedFromDisk, persistEnabled, let session, session.isActive {
                    fallbackFromDisk = await session.snapshots.loadPersisted(
                        session.id,
                        cmsId: self.cmsId,
                        querySlug: querySlug,
                        hash: hash,
                        maxAge: persistMaxAgeSeconds,
                        allowExpired: true
                    )
                }
                answer = .failure(error)
            }
            guard self.isLatestRun(querySlug, run),
                  self.invalidationEpoch[querySlug, default: 0] == epoch,
                  session?.isActive != false else { return }
            self.paint.submit(querySlug) { [weak self] in
                guard let self, self.isLatestRun(querySlug, run),
                      self.invalidationEpoch[querySlug, default: 0] == epoch,
                      session?.isActive != false else { return }
                self.runHashes[querySlug] = nil
                self.setPreview(querySlug, nil)
                switch answer {
                case .success(let result):
                    self.connectivity.noteNetworkSuccess()
                    self.storeCacheEntry(for: querySlug, hash: hash, result: result)
                    self.publishResolved(querySlug, base: result, hash: hash)
                    self.schedulePrefetches(forParent: querySlug, rows: result.rows)
                    self.scheduleAdjacentPeriodPrefetches(for: querySlug, params: params)
                    self.scheduleBootPrefetchesIfNeeded()
                    if let session {
                        if let policy {
                            Task {
                                guard self.isLatestRun(querySlug, run), session.isActive else { return }
                                await session.snapshots.save(session.id, policy: policy, params: params ?? [:], result: result)
                            }
                        }
                        if persistEnabled {
                            let cmsId = self.cmsId
                            Task {
                                guard self.isLatestRun(querySlug, run),
                                      self.invalidationEpoch[querySlug, default: 0] == epoch,
                                      session.isActive else { return }
                                await session.snapshots.savePersisted(
                                    session.id,
                                    cmsId: cmsId,
                                    querySlug: querySlug,
                                    hash: hash,
                                    result: result
                                )
                            }
                        }
                    }
                case .failure(let error):
                    let isAuthError: Bool = {
                        if case CmsClientError.http(let status, _) = error {
                            return status == 401 || status == 403
                        }
                        return false
                    }()
                    let isNetworkErr = CmsOfflineError.isNetworkError(error)
                    if isNetworkErr {
                        self.connectivity.noteNetworkFailure()
                    }
                    if isAuthError, persistEnabled, let session {
                        let cmsId = self.cmsId
                        Task { await session.snapshots.clearPersisted(session.id, cmsId: cmsId, querySlug: querySlug) }
                    }
                    // On a silent background revalidation, preserve the warm rows across transient
                    // failures rather than replacing a working screen with an error.
                    if (silentRevalidation || hydratedFromDisk), !isAuthError {
                        return
                    }
                    if isNetworkErr {
                        if let stale = fallbackFromDisk {
                            self.publishResolved(querySlug, base: stale, hash: hash)
                            self.schedulePrefetches(forParent: querySlug, rows: stale.rows)
                            return
                        }
                        if let cachedBase = self.baseQueryResults[querySlug],
                           self.baseQueryHashes[querySlug] == hash || self.appliedParamsHash[querySlug] == hash {
                            self.publishResolved(querySlug, base: cachedBase, hash: hash)
                            return
                        }
                        if self.outbox.hasOptimisticRules(for: querySlug) {
                            self.publishResolved(querySlug, base: CmsQueryResult(rows: [], schema: []), hash: hash, params: params)
                            return
                        }
                    }
                    self.setQueryState(querySlug, .error(error.localizedDescription), bumpVersion: true)
                }
            }
        }
    }

    // MARK: - Declarative read-ahead prefetching

    private struct PrefetchJob {
        let slug: String
        let params: [String: CmsJSON]?
        let hash: String
        let chainAdjacent: Bool
        let notifyActiveAdjacent: Bool
    }

    private func dateRangeParamPair(for def: CmsQueryDef) -> (fromParam: String, toParam: String, parameterId: String?)? {
        let sources = effectiveParamSources(def)
        for (name, src) in sources {
            if let param = src.parameter,
               param.kind == "datePredicate",
               param.projection == "range",
               let toParam = param.toParam, !toParam.isEmpty {
                return (name, toParam, param.id)
            }
            if let pred = src.datePredicate, !pred.toParam.isEmpty {
                return (name, pred.toParam, nil)
            }
        }
        return nil
    }

    private static func orderedPeriodOffsets(before rawBefore: Int?, after rawAfter: Int?) -> [Int] {
        let before = min(max(rawBefore ?? 1, 0), 3)
        let after = min(max(rawAfter ?? 1, 0), 3)
        let maxDist = max(before, after)
        guard maxDist > 0 else { return [] }
        var offsets: [Int] = []
        for d in 1...maxDist {
            if d <= before { offsets.append(-d) }
            if d <= after { offsets.append(d) }
        }
        return offsets
    }

    private static func typedParamStringValue(_ json: CmsJSON?) -> String? {
        guard let obj = json?.objectValue, let raw = obj["value"], case .string(let s) = raw, !s.isEmpty else {
            return nil
        }
        return s
    }

    /// Quietly pre-warm adjacent periods (`before` preceding, `after` following) around the
    /// active `datePredicate` range window for queries declaring `prefetch.mode == "adjacent-periods"`.
    private func scheduleAdjacentPeriodPrefetches(for querySlug: String, params: [String: CmsJSON]?) {
        guard let params,
              client.launchSession?.isActive != false,
              let def = queryDefs[querySlug],
              let prefetch = def.prefetch, prefetch.mode == "adjacent-periods",
              viewDefs[querySlug] == nil, !Self.isHostQuery(querySlug),
              let pair = dateRangeParamPair(for: def),
              let from = Self.typedParamStringValue(params[pair.fromParam]),
              let to = Self.typedParamStringValue(params[pair.toParam]) else { return }

        let offsets = Self.orderedPeriodOffsets(before: prefetch.before, after: prefetch.after)
        guard !offsets.isEmpty else { return }

        var jobs: [PrefetchJob] = []
        for offset in offsets {
            guard let shifted = CmsDatePredicate.shiftRange(from: from, to: to, step: offset) else { continue }
            var shiftedParams = params
            shiftedParams[pair.fromParam] = CmsParameterKinds.typedParam(shifted.from, type: "date")
            shiftedParams[pair.toParam] = CmsParameterKinds.typedParam(shifted.to, type: "date")
            let hash = Self.stableHash(shiftedParams)
            if cachedEntry(for: querySlug, hash: hash)?.isFresh == true { continue }
            if prefetchTasks["\(querySlug)#\(hash)"] != nil { continue }
            jobs.append(PrefetchJob(
                slug: querySlug,
                params: shiftedParams,
                hash: hash,
                chainAdjacent: false,
                notifyActiveAdjacent: true
            ))
        }
        guard !jobs.isEmpty else { return }
        let delayMs = prefetchIdleDelayMs
        let concurrency = min(max(prefetch.concurrency ?? 2, 1), 4)
        let batchKey = "adjacent:\(querySlug)"
        prefetchBatchTasks[batchKey]?.cancel()
        prefetchBatchTasks[batchKey] = Task(priority: .utility) { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            guard !Task.isCancelled, let self, self.client.launchSession?.isActive != false else { return }
            await self.runPrefetchQueue(jobs, concurrency: concurrency)
        }
    }

    /// Quietly pre-warm static queries declaring `prefetch.mode == "on-boot"` and
    /// period queries declaring `prefetch.mode == "adjacent-periods"` with `onBoot == true`
    /// once the active landing screen has painted its first query result.
    private func scheduleBootPrefetchesIfNeeded() {
        guard !bootPrefetchScheduled, client.launchSession?.isActive != false else { return }
        var jobs: [PrefetchJob] = []
        var maxConcurrency = 2
        var matchedAny = false

        for def in queryDefs.values {
            guard viewDefs[def.slug] == nil, !Self.isHostQuery(def.slug),
                  let prefetch = def.prefetch else { continue }

            if prefetch.mode == "on-boot" {
                guard effectiveParamSources(def).isEmpty else { continue }
                matchedAny = true
                maxConcurrency = max(maxConcurrency, min(max(prefetch.concurrency ?? 2, 1), 4))
                if let active = queryStorage[def.slug], case .ok = active { continue }
                if cachedEntry(for: def.slug, hash: "")?.isFresh == true { continue }
                jobs.append(PrefetchJob(slug: def.slug, params: nil, hash: "", chainAdjacent: false, notifyActiveAdjacent: false))
                continue
            }

            if prefetch.mode == "adjacent-periods", prefetch.onBoot == true,
               let pair = dateRangeParamPair(for: def) {
                let sources = effectiveParamSources(def)
                let othersOptional = sources.allSatisfy { (name, src) in
                    name == pair.fromParam || name == pair.toParam || src.optional == true
                }
                guard othersOptional else { continue }

                var from: String?
                var to: String?
                if let paramId = pair.parameterId, let raw = parameters[paramId] {
                    if case .range(let f, let t) = CmsParameterKinds.project(kind: "datePredicate", projection: "range", value: raw),
                       let fs = Self.typedParamStringValue(f),
                       let ts = Self.typedParamStringValue(t),
                       CmsDatePredicate.shiftRange(from: fs, to: ts, step: 1) != nil {
                        from = fs
                        to = ts
                    }
                }
                if from == nil || to == nil {
                    let op = prefetch.defaultPeriod.flatMap(CmsRangePredicateOperator.init(rawValue:)) ?? .thisMonth
                    let bounds = CmsDatePredicate.boundsForRange(op.isPeriod ? op : .thisMonth, start: CmsDatePredicate.dateMin)
                    from = bounds.from
                    to = bounds.to
                }
                guard let seedFrom = from, let seedTo = to else { continue }

                var seedParams: [String: CmsJSON] = [:]
                for (name, src) in sources {
                    if name == pair.fromParam || name == pair.toParam { continue }
                    if src.mode == "multi" {
                        seedParams[name] = CmsParameterKinds.typedMultiParam([], type: "string")
                    } else {
                        seedParams[name] = CmsParameterKinds.typedParam(nil, type: "string")
                    }
                }
                seedParams[pair.fromParam] = CmsParameterKinds.typedParam(seedFrom, type: "date")
                seedParams[pair.toParam] = CmsParameterKinds.typedParam(seedTo, type: "date")

                matchedAny = true
                maxConcurrency = max(maxConcurrency, min(max(prefetch.concurrency ?? 2, 1), 4))
                let hash = Self.stableHash(seedParams)
                if cachedEntry(for: def.slug, hash: hash)?.isFresh == true {
                    scheduleAdjacentPeriodPrefetches(for: def.slug, params: seedParams)
                } else if prefetchTasks["\(def.slug)#\(hash)"] == nil {
                    jobs.append(PrefetchJob(
                        slug: def.slug,
                        params: seedParams,
                        hash: hash,
                        chainAdjacent: true,
                        notifyActiveAdjacent: false
                    ))
                }
            }
        }

        var bootViewsAndOptions = Set<String>()
        for mut in mutationDefs.values {
            for input in mut.action?.inputs ?? [] {
                guard let oq = input.optionsQuery,
                      !oq.querySlug.isEmpty,
                      (oq.params ?? [:]).isEmpty,
                      shouldPersist(oq.querySlug) else { continue }
                if let view = viewDefs[oq.querySlug], (view.sources ?? []).contains(where: \.isPerRow) { continue }
                bootViewsAndOptions.insert(oq.querySlug)
            }
        }
        for view in viewDefs.values {
            guard shouldPersist(view.slug),
                  !(view.sources ?? []).contains(where: \.isPerRow),
                  queryDefs[view.base]?.prefetch?.mode == "on-boot" else { continue }
            bootViewsAndOptions.insert(view.slug)
        }
        if !bootViewsAndOptions.isEmpty { matchedAny = true }

        guard matchedAny else { return }
        bootPrefetchScheduled = true
        guard !jobs.isEmpty || !bootViewsAndOptions.isEmpty else { return }
        let delayMs = prefetchIdleDelayMs
        let concurrency = min(maxConcurrency, 4)
        let eagerSlugs = Array(bootViewsAndOptions).sorted()
        prefetchBatchTasks["__boot__"]?.cancel()
        prefetchBatchTasks["__boot__"] = Task(priority: .utility) { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            guard !Task.isCancelled, let self, self.client.launchSession?.isActive != false else { return }
            for slug in eagerSlugs {
                self.ensureLoaded(slug)
            }
            if !jobs.isEmpty {
                await self.runPrefetchQueue(jobs, concurrency: concurrency)
            }
        }
    }

    /// Quietly pre-warm dependent queries declaring `prefetch.mode == "parent-rows"`
    /// whenever their single-row `paramSources` parent settles with `<= maxItems` rows.
    private func schedulePrefetches(forParent parentSlug: String, rows: [[String: CmsJSON]]) {
        guard !rows.isEmpty, client.launchSession?.isActive != false else { return }
        var jobs: [PrefetchJob] = []
        var maxConcurrency = 2

        // Pre-warm parameterized persistent option lists (e.g. per-job role choices)
        // when a small on-boot persisted parent query finishes loading.
        if rows.count <= 20, shouldPersist(parentSlug), let sample = rows.first {
            var seenKeys = Set<String>()
            for mut in mutationDefs.values {
                for input in mut.action?.inputs ?? [] {
                    guard let oq = input.optionsQuery,
                          !oq.querySlug.isEmpty,
                          let templates = oq.params, !templates.isEmpty,
                          shouldPersist(oq.querySlug) else { continue }
                    let tokenMap: [(String, String)] = templates.compactMap { (paramName, tmpl) in
                        guard tmpl.hasPrefix("{"), tmpl.hasSuffix("}"), !tmpl.dropFirst().dropLast().contains("{") else {
                            return nil
                        }
                        let col = String(tmpl.dropFirst().dropLast())
                        guard sample[col] != nil else { return nil }
                        return (paramName, col)
                    }
                    guard tokenMap.count == templates.count else { continue }
                    for row in rows {
                        var resolved: [String: CmsJSON] = [:]
                        var complete = true
                        for (paramName, col) in tokenMap {
                            guard let val = row[col], val != .null else { complete = false; break }
                            resolved[paramName] = val
                        }
                        guard complete else { continue }
                        let key = Self.optionListKey(oq.querySlug, params: resolved)
                        if seenKeys.insert(key).inserted {
                            ensureOptionList(oq.querySlug, params: resolved)
                        }
                    }
                }
            }
        }

        for def in queryDefs.values {
            guard let prefetch = def.prefetch, prefetch.mode == "parent-rows",
                  viewDefs[def.slug] == nil, !Self.isHostQuery(def.slug) else { continue }
            let sources = effectiveParamSources(def)
            let parentBindings = sources.filter { (_, src) in
                src.parameter == nil && src.datePredicate == nil && src.mode != "multi"
                    && src.sourceQuerySlug == parentSlug
            }
            guard !parentBindings.isEmpty else { continue }
            let maxItems = min(max(prefetch.maxItems ?? 8, 1), 20)
            guard rows.count <= maxItems else { continue }
            maxConcurrency = max(maxConcurrency, min(max(prefetch.concurrency ?? 2, 1), 4))

            for row in rows {
                guard let params = resolveParamsForPrefetch(def: def, parentSlug: parentSlug, parentRow: row) else { continue }
                let hash = Self.stableHash(params)
                if cachedEntry(for: def.slug, hash: hash)?.isFresh == true { continue }
                if prefetchTasks["\(def.slug)#\(hash)"] != nil { continue }
                jobs.append(PrefetchJob(
                    slug: def.slug,
                    params: params,
                    hash: hash,
                    chainAdjacent: false,
                    notifyActiveAdjacent: false
                ))
            }
        }
        guard !jobs.isEmpty else { return }
        let delayMs = prefetchIdleDelayMs
        let concurrency = min(maxConcurrency, 4)
        prefetchBatchTasks[parentSlug]?.cancel()
        prefetchBatchTasks[parentSlug] = Task(priority: .utility) { [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            }
            guard !Task.isCancelled, let self, self.client.launchSession?.isActive != false else { return }
            await self.runPrefetchQueue(jobs, concurrency: concurrency)
        }
    }

    private func resolveParamsForPrefetch(
        def: CmsQueryDef,
        parentSlug: String,
        parentRow: [String: CmsJSON]
    ) -> [String: CmsJSON]? {
        let sources = effectiveParamSources(def)
        guard !sources.isEmpty else { return nil }
        var params: [String: CmsJSON] = [:]
        var claimedToParams = Set<String>()
        for source in sources.values {
            if let to = source.datePredicate?.toParam { claimedToParams.insert(to) }
            if let to = source.parameter?.toParam { claimedToParams.insert(to) }
        }
        for (name, source) in sources {
            if claimedToParams.contains(name) { continue }
            if let binding = source.parameter {
                let value = parameterValue(binding.id, kind: binding.kind)
                switch CmsParameterKinds.project(kind: binding.kind, projection: binding.projection, value: value) {
                case .waiting: return nil
                case .single(let param): params[name] = param
                case .range(let from, let to):
                    params[name] = from
                    if let toParam = binding.toParam { params[toParam] = to }
                }
                continue
            }
            if source.datePredicate != nil { return nil }
            let sourceSlug = source.sourceQuerySlug ?? ""
            let column = source.column ?? ""
            let paramType = selectionParamType(sourceSlug: sourceSlug, column: column)
            if source.mode == "multi" {
                let rows = selections[sourceSlug] ?? []
                let values = rows.compactMap { r -> String? in
                    guard let v = r[column], v != .null else { return nil }
                    return v.displayString
                }
                if values.isEmpty && source.optional != true { return nil }
                params[name] = CmsParameterKinds.typedMultiParam(values, type: paramType)
            } else {
                let row = sourceSlug == parentSlug ? parentRow : selectedRow(sourceSlug)
                let value = row?[column]
                if value == nil || value == .null {
                    if source.optional != true { return nil }
                    params[name] = CmsParameterKinds.typedParam(nil, type: paramType)
                } else {
                    params[name] = CmsParameterKinds.typedParam(value!.displayString, type: paramType)
                }
            }
        }
        return params
    }

    private func runPrefetchQueue(
        _ jobs: [PrefetchJob],
        concurrency: Int
    ) async {
        var nextIndex = 0
        await withTaskGroup(of: Void.self) { group in
            let initial = min(max(concurrency, 1), jobs.count)
            for _ in 0..<initial {
                let job = jobs[nextIndex]
                nextIndex += 1
                group.addTask { [weak self] in
                    await self?.runSinglePrefetch(
                        slug: job.slug,
                        params: job.params,
                        hash: job.hash,
                        chainAdjacent: job.chainAdjacent,
                        notifyActiveAdjacent: job.notifyActiveAdjacent
                    )
                }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                if nextIndex < jobs.count {
                    let job = jobs[nextIndex]
                    nextIndex += 1
                    group.addTask { [weak self] in
                        await self?.runSinglePrefetch(
                            slug: job.slug,
                            params: job.params,
                            hash: job.hash,
                            chainAdjacent: job.chainAdjacent,
                            notifyActiveAdjacent: job.notifyActiveAdjacent
                        )
                    }
                }
            }
        }
    }

    private func runSinglePrefetch(
        slug: String,
        params: [String: CmsJSON]?,
        hash: String,
        chainAdjacent: Bool = false,
        notifyActiveAdjacent: Bool = false
    ) async {
        guard !Task.isCancelled, client.launchSession?.isActive != false else { return }
        if cachedEntry(for: slug, hash: hash)?.isFresh == true { return }
        let flightKey = "\(slug)#\(hash)"
        if let existing = prefetchTasks[flightKey] {
            _ = await existing.value
            return
        }
        let epoch = invalidationEpoch[slug, default: 0]
        let task = Task<CmsQueryResult?, Never>(priority: .utility) { [weak self] in
            guard let self else { return nil }
            do {
                let result = try await self.executeSavedQuery(slug, params: params)
                guard !Task.isCancelled,
                      self.client.launchSession?.isActive != false,
                      self.invalidationEpoch[slug, default: 0] == epoch else { return nil }
                self.storeCacheEntry(for: slug, hash: hash, result: result)
                self.schemas[slug] = result.schema
                if self.shouldPersist(slug), let session = self.client.launchSession {
                    let cmsId = self.cmsId
                    Task {
                        guard self.invalidationEpoch[slug, default: 0] == epoch, session.isActive else { return }
                        await session.snapshots.savePersisted(
                            session.id,
                            cmsId: cmsId,
                            querySlug: slug,
                            hash: hash,
                            result: result
                        )
                    }
                }
                // Chain: a prefetched static parent (e.g. `on-boot` `my_job_totals`)
                // can in turn pre-warm its `parent-rows` children.
                self.schedulePrefetches(forParent: slug, rows: result.rows)
                // Chain ONE hop only when triggered by an `onBoot` adjacent-periods seed
                // (neighbors themselves run with chainAdjacent=false so they never recurse).
                if chainAdjacent {
                    self.scheduleAdjacentPeriodPrefetches(for: slug, params: params)
                }
                if notifyActiveAdjacent, !result.rows.isEmpty, case .ok = self.queryStorage[slug] {
                    self.adjacentCacheTick[slug, default: 0] += 1
                }
                return result
            } catch {
                return nil
            }
        }
        prefetchTasks[flightKey] = task
        _ = await task.value
        if prefetchTasks[flightKey] == task {
            prefetchTasks.removeValue(forKey: flightKey)
        }
    }

    // MARK: - Views

    /// Run a view, reading its answer as it streams: the base rows are the
    /// view's rows at once, and each source's columns join them as they come.
    private func startViewRun(_ view: CmsViewDef, params: [String: CmsJSON]?) {
        let slug = view.slug
        let hadRows: Bool = {
            if case .ok = state(for: slug) { return true }
            return false
        }()
        let hadCompleteRows = hadRows && !partialViews.contains(slug)
        if !hadRows { setQueryState(slug, .loading) }
        let run = nextRun(slug)
        viewsAsked[slug] = cacheClock()
        let hash = params.map(Self.stableHash) ?? ""
        let persistEnabled = shouldPersist(slug)
        let persistMaxAgeSeconds = persistMaxAge(slug)
        let session = client.launchSession
        Task {
            var hydratedFromDisk = false
            if !hadCompleteRows, persistEnabled, let session {
                if let persisted = await session.snapshots.loadPersisted(
                    session.id,
                    cmsId: self.cmsId,
                    querySlug: slug,
                    hash: hash,
                    maxAge: persistMaxAgeSeconds,
                    allowExpired: !self.connectivity.isOnline
                ),
                self.isLatestRun(slug, run),
                session.isActive {
                    hydratedFromDisk = true
                    self.partialViews.remove(slug)
                    self.publishResolved(slug, base: persisted, hash: hash)
                }
            }
            if !self.connectivity.isOnline, (hadRows || hydratedFromDisk) {
                self.viewsAsked[slug] = nil
                return
            }
            var result = CmsViewResult(key: view.key)
            let preserveComplete = hadCompleteRows || hydratedFromDisk
            var receivedBase = false
            var prejoinedWhole = false
            var isPartial = false
            do {
                let stream = viewExecutor?(cmsId, slug, params) ?? client.runView(cmsId: cmsId, viewSlug: slug, params: params)
                for try await json in stream {
                    // A newer run of this view has started: this one's answer is stale.
                    guard self.isLatestRun(slug, run) else { return }
                    if CmsViewEvent.isPrejoinedWhole(json) { prejoinedWhole = true }
                    if CmsViewEvent.isPartial(json) { isPartial = true }
                    for event in Self.viewEvents(json) {
                        if case .base = event { receivedBase = true }
                        result.apply(event, view: view)
                        if case .error(let message) = event, result.rows.isEmpty {
                            if preserveComplete || self.outbox.items.contains(where: { $0.optimistic.contains { $0.targetQuery == slug } }) {
                                return
                            }
                            self.viewResults[slug] = result
                            self.setQueryState(slug, .error(message), bumpVersion: true)
                            return
                        }
                    }
                    // When we already have complete hydrated/live rows visible,
                    // wait until all sources finish cleanly before swapping so a
                    // partial/offline source failure never strips joined roles.
                    if !preserveComplete && !isPartial {
                        self.publishView(slug, result)
                    }
                }
                guard self.isLatestRun(slug, run) else { return }
                if prejoinedWhole {
                    result.markRemainingPendingReady()
                } else {
                    result.failRemainingPending("Couldn't load this")
                }
                let hasSourceFailure = !receivedBase || result.failed != nil || result.status.values.contains { perAlias in
                    perAlias.values.contains { status in
                        if case .failed = status { return true }
                        return false
                    }
                }
                if preserveComplete, (hasSourceFailure || isPartial) {
                    // Keep existing complete rows (and intact disk snapshot) rather
                    // than replacing them with a degraded/partial offline answer.
                    return
                }
                if isPartial {
                    self.partialViews.insert(slug)
                } else {
                    self.partialViews.remove(slug)
                }
                if !hasSourceFailure && !isPartial {
                    self.connectivity.noteNetworkSuccess()
                }
                self.publishView(slug, result)
                if persistEnabled, !hasSourceFailure, !isPartial, let session {
                    let cmsId = self.cmsId
                    let saved = CmsQueryResult(rows: result.rows, schema: result.schema)
                    Task {
                        guard self.isLatestRun(slug, run), session.isActive else { return }
                        await session.snapshots.savePersisted(session.id, cmsId: cmsId, querySlug: slug, hash: hash, result: saved)
                    }
                }
            } catch {
                guard self.isLatestRun(slug, run) else { return }
                let isNetworkErr = CmsOfflineError.isNetworkError(error)
                if isNetworkErr { self.connectivity.noteNetworkFailure() }
                if result.rows.isEmpty || preserveComplete {
                    if isNetworkErr, !hydratedFromDisk, persistEnabled, let session, session.isActive,
                       let stale = await session.snapshots.loadPersisted(
                           session.id,
                           cmsId: self.cmsId,
                           querySlug: slug,
                           hash: hash,
                           maxAge: persistMaxAgeSeconds,
                           allowExpired: true
                       ),
                       self.isLatestRun(slug, run) {
                        self.partialViews.remove(slug)
                        self.publishResolved(slug, base: stale, hash: hash)
                        return
                    }
                    if isNetworkErr, (hadRows || hydratedFromDisk || self.outbox.items.contains(where: { $0.optimistic.contains { $0.targetQuery == slug } })) {
                        self.reapplyOptimisticOverlays(for: [slug])
                        return
                    }
                    if result.rows.isEmpty {
                        self.setQueryState(slug, .error(error.localizedDescription), bumpVersion: true)
                        return
                    }
                }
                result.failRemainingPending(error.localizedDescription)
                self.publishView(slug, result)
            }
        }
    }

    /// Ask for these rows' per-row sources: rows that came back `later` as
    /// their cards come into view, or a failed row's Try again. The rows
    /// already shown stay; only those sources' columns arrive.
    public func requestViewRows(_ slug: String, keys: [String]) {
        guard let view = viewDefs[slug], var result = viewResults[slug], !keys.isEmpty else { return }
        let perRow = Set((view.sources ?? []).filter(\.isPerRow).map(\.alias))
        var asked: [String] = []
        for key in keys {
            guard var statuses = result.status[key] else { continue }
            var changed = false
            for (alias, status) in statuses where perRow.contains(alias) {
                switch status {
                case .later, .failed: statuses[alias] = .pending; changed = true
                default: break
                }
            }
            if changed { result.status[key] = statuses; asked.append(key) }
        }
        guard !asked.isEmpty else { return }
        publishView(slug, result)
        let params: [String: CmsJSON]?
        if case .ready(let p) = resolveParams(for: view.base) { params = p } else { params = nil }
        Task {
            do {
                for try await json in client.runView(cmsId: cmsId, viewSlug: slug, params: params, keys: asked) {
                    for event in Self.viewEvents(json) {
                        guard case .source(let alias, let results) = event, var current = self.viewResults[slug] else { continue }
                        current.merge(alias: alias, results: results)
                        self.publishView(slug, current)
                    }
                }
            } catch {}
            if var current = self.viewResults[slug] {
                current.failRemainingPending("Couldn't load this", keys: Set(asked))
                self.publishView(slug, current)
            }
        }
    }

    /// Try again for one row: its per-row sources again, or the whole view
    /// when a matched source failed.
    public func retryViewRow(_ slug: String, key: String) {
        guard let view = viewDefs[slug], let statuses = viewResults[slug]?.status[key] else { return }
        let failedMatched = (view.sources ?? []).contains { source in
            if case .failed? = statuses[source.alias] { return !source.isPerRow }
            return false
        }
        if failedMatched { invalidate(slug) } else { requestViewRows(slug, keys: [key]) }
    }

    /// A source's status for a row of a view; `ready` for anything that isn't one.
    public func viewSourceStatus(_ slug: String, row: [String: CmsJSON], alias: String) -> CmsViewSourceStatus {
        viewResults[slug]?.status(row: row, alias: alias) ?? .ready
    }

    private func publishView(_ slug: String, _ result: CmsViewResult) {
        viewResults[slug] = result
        publishResolved(slug, base: CmsQueryResult(rows: result.rows, schema: result.schema))
    }

    /// Keep open detail modals / form presets fresh after a query reloads:
    /// when a selected row has an `"id"` that matches a fresh row in `rows`,
    /// swap in the updated dictionary in place.
    func reconcileSelections(for querySlug: String, rows: [[String: CmsJSON]]) {
        guard let current = selections[querySlug], !current.isEmpty else { return }
        var byId: [String: [String: CmsJSON]] = [:]
        for row in rows {
            if let id = row["id"], id != .null {
                let key = id.displayString
                if !key.isEmpty { byId[key] = row }
            }
        }
        guard !byId.isEmpty else { return }
        var changed = false
        let updated = current.map { row -> [String: CmsJSON] in
            if let id = row["id"], id != .null, let fresh = byId[id.displayString], fresh != row {
                changed = true
                return fresh
            }
            return row
        }
        if changed {
            selections[querySlug] = updated
        }
    }

    /// After a successful delete mutation, clear any selected row whose `"id"`
    /// matches the deleted record so an open detail modal closes cleanly.
    private func clearDeletedSelections(mutationSlug: String, params: [String: CmsJSON]?) {
        guard let def = mutationDefs[mutationSlug], def.action?.operation == "delete" else { return }
        let deletedId: String? = {
            guard let raw = params?["id"] else { return nil }
            if let wrapped = raw.objectValue?["value"], wrapped != .null { return wrapped.displayString }
            return raw == .null ? nil : raw.displayString
        }()
        guard let deletedId, !deletedId.isEmpty else { return }
        for querySlug in def.invalidateQueries ?? [] {
            guard let current = selections[querySlug], !current.isEmpty else { continue }
            let remaining = current.filter { ($0["id"]?.displayString ?? "") != deletedId }
            if remaining.count != current.count {
                setSelectedRows(querySlug, rows: remaining)
            }
        }
    }

    private static func viewEvents(_ json: CmsJSON) -> [CmsViewEvent] {
        if json.objectValue?["type"] == nil { return CmsViewEvent.events(fromWhole: json) }
        return CmsViewEvent.parse(json).map { [$0] } ?? []
    }

    // MARK: - Mutations

    /// `invalidateByQuerySlug`: clears every cached param variant for this query,
    /// cancels any in-flight prefetches, and re-runs in place if a block currently
    /// displays it (keeping existing rows visible until fresh data lands).
    public func invalidate(_ querySlug: String) { invalidate(querySlug, announce: true) }

    func invalidate(_ querySlug: String, announce: Bool) {
        if announce { queryInvalidated.send(querySlug) }
        invalidateOptions(querySlug, keepingRows: true)
        clearCache(for: querySlug)
        if let active = queryStorage[querySlug], !({ if case .idle = active { return true }; return false }()) {
            runQuery(querySlug, bypassCache: true)
        }
        for (slug, view) in viewDefs where slug != querySlug && view.queries.contains(querySlug) {
            clearCache(for: slug)
            if let active = queryStorage[slug], !({ if case .idle = active { return true }; return false }()) {
                runQuery(slug, bypassCache: true)
            }
        }
    }

    /// The rows a query shows now; nil while it has none to show.
    func rowsShown(_ querySlug: String) -> [CmsApiRow]? {
        if case .ok(let result) = queryStorage[querySlug] { return result.rows }
        return nil
    }

    /// Whether `{ rows, empty? }` holds of one of the site's queries, for an action asked for outside the page. It is
    /// taken to hold unless rows say otherwise, and those are read again first: a shift ended on another phone is still
    /// running in what the app has kept. nil when they say no and can't be read again: with no signal nobody knows.
    func holds(_ when: CmsJSON?, limit: TimeInterval = 5) async -> Bool? {
        guard let query = when?.objectValue?.string("rows") else { return true }
        func now() -> Bool? {
            guard case .ok(let result) = state(for: query) else { return nil }
            return CmsPrimitives.holds(when, row: nil, rows: { _ in .ready(result.rows) })
        }
        // Rows already shown are asked for once, below, and only when they say no.
        if rowsShown(query) == nil { ensureLoaded(query) }
        if now() == nil { await rows(query, differFrom: nil, limit: limit, orFails: true) }
        if now() != false { return true }
        let shown = rowsShown(query)
        invalidate(query)
        await rows(query, differFrom: shown, limit: limit)
        if now() != false { return true }
        return viewDefs[query] != nil || Self.isHostQuery(query) || resultCache[query] != nil ? false : nil
    }

    /// Waits until a refreshed query shows other rows than these, for a few seconds at most: a change can leave the
    /// row as it was, or its read can fail. `orFails` is for a first read, which shows its failure.
    func rows(_ querySlug: String, differFrom before: [CmsApiRow]?, limit: TimeInterval = 5, orFails: Bool = false) async {
        guard rowsShown(querySlug) == before else { return }
        // Kept while nothing asks for the next one, so a change between two looks isn't missed.
        let changes = queriesDidChange.filter { $0 == querySlug }
            .buffer(size: 8, prefetch: .keepFull, whenFull: .dropOldest).values
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                var next = changes.makeAsyncIterator()
                while !Task.isCancelled {
                    if let shown = self.rowsShown(querySlug), shown != before { return }
                    if orFails, case .error = self.queryStorage[querySlug] { return }
                    guard await next.next() != nil else { return }
                }
            }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000)) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Re-runs every currently active (non-idle) query on the page — used by
    /// native pull-to-refresh on `CmsPageBody`. Clears all session caches and
    /// prefetches first so stale entries are never served after a manual refresh.
    public func refreshLoadedQueries() {
        tryAgain()
        askAgain(keepingChoices: false)
    }

    /// Every query in use is asked for again, and shows what it had until its answer is in.
    func askAgain(keepingChoices: Bool) {
        invalidateOptions(keepingRows: keepingChoices)
        let activeSlugs = Array(queryStorage.keys)
        clearAllCaches()
        for slug in activeSlugs {
            if let active = queryStorage[slug], case .idle = active { continue }
            runQuery(slug, bypassCache: true)
        }
    }

    /// Somebody has come back to the app: what `page` shows is read again where its rows are older than their query's
    /// `cache.staleTimeMs`, and what couldn't be read is tried again. What it had stays up until the answer is in.
    /// `newDay`: midnight has passed too, so everything with an age is old, here and on the other pages.
    func cameBack(to page: CmsPage?, newDay: Bool = false) {
        if newDay {
            for (slug, entries) in resultCache where staleTimeSeconds(for: slug) > 0 {
                resultCache[slug] = entries.mapValues {
                    CachedQueryEntry(result: $0.result, fetchedAt: .distantPast, lastAccessedAt: $0.lastAccessedAt)
                }
            }
            viewsAsked = [:]
        }
        guard let page, connectivity.isOnline else { return }
        for slug in queriesInUse(on: page) {
            if case .error = state(for: slug) { runQuery(slug, bypassCache: true) } else { ensureLoaded(slug) }
        }
    }

    /// The queries `page` names, of those something has asked for.
    private func queriesInUse(on page: CmsPage) -> Set<String> {
        var found = Set<String>()
        func look(_ value: CmsJSON) {
            switch value {
            case .string(let name): if queryStorage[name] != nil, !Self.isHostQuery(name) { found.insert(name) }
            case .array(let items): for item in items { look(item) }
            case .object(let fields): for item in fields.values { look(item) }
            default: break
            }
        }
        for block in page.blocks?.allBlocks() ?? [] {
            for value in block.props.values { look(value) }
            for binding in (block.bindings ?? [:]).values { look(.string(binding.querySlug)) }
        }
        return found
    }

    /// Re-runs any query currently in `.error` state (e.g. after a cold-boot
    /// auth token arrives).
    public func retryFailedQueries() {
        for slug in Array(queryStorage.keys) {
            if case .error = queryStorage[slug] {
                runQuery(slug, bypassCache: true)
            }
        }
    }

    /// Seeds initial selected rows for queries/filter blocks that don't yet
    /// have a selection (e.g. pre-filtering an embedded list by a parent ID or
    /// deep-linking straight to a detail page by record ID).
    public func seedInitialSelections(_ initial: [String: [[String: CmsJSON]]]) {
        guard !initial.isEmpty else { return }
        for (slug, rows) in initial where (selections[slug]?.isEmpty ?? true) && !rows.isEmpty {
            selections[slug] = rows
        }
    }

    public enum MutationOutcome: Sendable {
        case done(affectedRows: Int, message: String)
        case failed(String)
    }

    /// Params for a mutation, as `useBlockActionRunner` resolves them: the
    /// mutation's own paramSources from selected rows, then the caller's
    /// paramMap over them. nil = still waiting on a selection.
    public func mutationParams(_ slug: String, paramMap: [String: CmsJSON]?) -> [String: CmsJSON]?? {
        var params: [String: CmsJSON] = [:]
        var waiting = false
        for (name, source) in mutationDefs[slug]?.paramSources ?? [:] {
            guard let sourceSlug = source.sourceQuerySlug, let column = source.column,
                  let value = selectedRow(sourceSlug)?[column], value != .null else {
                waiting = true
                continue
            }
            params[name] = Self.typedString(value)
        }
        for (name, binding) in paramMap ?? [:] {
            guard case .object(let b) = binding else { continue }
            switch b.string("source") {
            case "static":
                if let value = b.string("value") { params[name] = .object(["value": .string(value), "type": .string("string")]) }
            case "context":
                if b.string("key") == "siteKeyId", let id = client.siteKeyId {
                    params[name] = .object(["value": .string(id), "type": .string("string")])
                }
            case "selectedRow":
                if let sourceSlug = b.string("querySlug"), let column = b.string("column"),
                   let value = (selectedRow(sourceSlug) ?? recordRow(for: sourceSlug))?[column], value != .null {
                    params[name] = Self.typedString(value)
                } else {
                    waiting = true
                }
            default:
                break
            }
        }
        if waiting && params.isEmpty { return .some(nil) }
        return params.isEmpty ? .none : .some(params)
    }

    private static func typedString(_ value: CmsJSON) -> CmsJSON {
        .object(["value": .string(value.displayString), "type": .string("string")])
    }

    /// Structured 409 conflict payload from the most recent failed mutation,
    /// consumed by `CmsRecordFormSheet` to prompt confirm-and-retry.
    @Published public var lastMutationConflict: CmsMutationConflict? = nil

    private func executeSavedMutation(_ slug: String, params: [String: CmsJSON]?) async throws -> CmsClient.MutationRunResult {
        if let mutationExecutor {
            return try await mutationExecutor(slug, params)
        }
        do {
            return try await client.runSavedMutationResult(cmsId: cmsId, mutationSlug: slug, params: params, takesPayments: drawsPayments)
        } catch let needed as CmsPaymentNeeded {
            return try await paid(for: needed.asked)
        } catch CmsClientError.http(409, let body) {
            // A time somebody else took a moment ago: what is free is asked for again under the message.
            for input in mutationDefs[slug]?.action?.inputs ?? [] where input.choiceStyle == "times" {
                if let query = input.optionsQuery?.querySlug { invalidateOptions(query) }
            }
            throw CmsClientError.http(409, body)
        }
    }

    /// How a change waits for a connection. Nil when it is to be made now or refused.
    private func offlineSpec(of def: CmsMutationDef?) -> CmsActionOfflineSpec? {
        client.keepsNothing ? nil : CmsActionOfflineSpec(def?.action?.offline)
    }

    /// `pressed`: when the person asked for it, which may be a while before it turned out that it has to wait.
    private func enqueueOfflineMutation(_ slug: String, def: CmsMutationDef?, spec: CmsActionOfflineSpec, params: [String: CmsJSON]?,
                                        pressed: Date = Date()) -> (message: String, result: CmsJSON?) {
        let displayName = def?.name.flatMap { $0.isEmpty ? nil : $0 } ?? slug
        let (_, synthetic) = outbox.enqueue(
            slug: slug,
            displayName: displayName,
            params: params,
            spec: spec,
            invalidateQueries: def?.invalidateQueries ?? [],
            now: pressed
        )
        var touched = Set(def?.invalidateQueries ?? [])
        for rule in spec.optimistic { touched.insert(rule.targetQuery) }
        reapplyOptimisticOverlays(for: touched)
        announceAfter(slug, result: synthetic, sent: params)
        if connectivity.isOnline {
            Task { @MainActor [weak self] in await self?.drainOfflineOutbox() }
        }
        let message = spec.queuedMessage ?? "Saved offline — will sync when online"
        return (message, synthetic)
    }

    private func recordDirectMutationFailure(
        _ slug: String,
        def: CmsMutationDef?,
        offlineSpec: CmsActionOfflineSpec?,
        params: [String: CmsJSON]?,
        error: Error
    ) {
        guard !connectivity.isOnline || offlineSpec != nil else { return }
        let displayName = def?.name.flatMap { $0.isEmpty ? nil : $0 } ?? slug
        let built = CmsOfflineOutbox.buildDiagnostics(
            error: error,
            params: params,
            isOnline: connectivity.isOnline,
            reconnectCount: connectivity.reconnectCount,
            pendingQueueDepth: outbox.items.count
        )
        outbox.recordError(
            queueItemId: nil,
            mutationSlug: slug,
            displayName: displayName,
            phase: connectivity.isOnline ? .onlineSave : .offlineSave,
            attempt: 1,
            summary: built.summary,
            diagnostics: built.diagnostics
        )
    }

    private func mutationDedupKey(_ slug: String, params: [String: CmsJSON]?) -> String {
        "\(slug)#\(Self.stableHash(params ?? [:]))"
    }

    private func enqueueDirectMutation<T: Sendable>(
        _ body: @escaping @MainActor () async -> T,
        cleanup: @escaping @MainActor () -> Void
    ) -> Task<T, Never> {
        let previous = activeDirectMutationTask
        let token = UUID()
        let task = Task<T, Never> { @MainActor [weak self] in
            if let previous { await previous.value }
            if let self, self.outbox.isSyncing {
                await self.drainOfflineOutbox()
            }
            let result = await body()
            cleanup()
            if let self, self.activeDirectMutationToken == token {
                self.activeDirectMutationTask = nil
                self.activeDirectMutationToken = nil
            }
            return result
        }
        activeDirectMutationTask = Task<Void, Never> { @MainActor in _ = await task.value }
        activeDirectMutationToken = token
        return task
    }

    /// Run a saved mutation and refresh the queries it names.
    public func runMutation(_ slug: String, params: [String: CmsJSON]?) async -> MutationOutcome {
        let def = mutationDefs[slug]
        let offlineSpec = offlineSpec(of: def)
        lastMutationConflict = nil
        if let spec = offlineSpec, spec.isQueueable, (!connectivity.isOnline || outbox.pendingCount > 0) {
            let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params)
            return .done(affectedRows: 1, message: queued.message)
        }
        let dedupKey = mutationDedupKey(slug, params: params)
        if let existing = inFlightMutationOutcomes[dedupKey] {
            return await existing.1.value
        }
        let dedupToken = UUID(), pressed = Date(), person = readAs
        let task: Task<MutationOutcome, Never> = enqueueDirectMutation({ [weak self] () async -> MutationOutcome in
            guard let self else { return .failed("Cancelled") }
            return await self.executeDirectMutation(slug, params: params, pressed: pressed, by: person)
        }, cleanup: { [weak self] in
            if let self, self.inFlightMutationOutcomes[dedupKey]?.0 == dedupToken {
                self.inFlightMutationOutcomes.removeValue(forKey: dedupKey)
            }
        })
        inFlightMutationOutcomes[dedupKey] = (dedupToken, task)
        return await task.value
    }

    /// Runs a saved mutation sequentially through the direct-mutation gate without
    /// immediately invalidating queries, returning the queries to invalidate once a
    /// multi-row batch finishes.
    public func runMutationDeferringInvalidation(
        _ slug: String,
        params: [String: CmsJSON]?
    ) async -> (outcome: MutationOutcome, invalidated: [String]) {
        let def = mutationDefs[slug]
        let offlineSpec = offlineSpec(of: def)
        lastMutationConflict = nil
        if let spec = offlineSpec, spec.isQueueable, (!connectivity.isOnline || outbox.pendingCount > 0) {
            let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params)
            return (.done(affectedRows: 1, message: queued.message), def?.invalidateQueries ?? [])
        }
        let pressed = Date(), person = readAs
        let task: Task<MutationOutcome, Never> = enqueueDirectMutation({ [weak self] () async -> MutationOutcome in
            guard let self else { return .failed("Cancelled") }
            return await self.executeDirectMutation(slug, params: params, invalidateImmediately: false, pressed: pressed, by: person)
        }, cleanup: {})
        let outcome = await task.value
        return (outcome, def?.invalidateQueries ?? [])
    }

    private func executeDirectMutation(
        _ slug: String,
        params: [String: CmsJSON]?,
        invalidateImmediately: Bool = true,
        pressed: Date,
        by person: String?
    ) async -> MutationOutcome {
        let def = mutationDefs[slug]
        let offlineSpec = offlineSpec(of: def)
        func leftBehind(canWait: Bool) async -> MutationOutcome {
            if canWait, await putAside(slug, def: def, spec: offlineSpec, params: params, pressed: pressed, for: person) { return .done(affectedRows: 1, message: "") }
            return .failed(Self.goneBeforeSaving)
        }
        guard isHere(person) else { return await leftBehind(canWait: true) }
        lastMutationConflict = nil
        if let spec = offlineSpec, spec.isQueueable, (!connectivity.isOnline || outbox.pendingCount > 0) {
            let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params, pressed: pressed)
            return .done(affectedRows: 1, message: queued.message)
        }
        do {
            let result = try await executeSavedMutation(slug, params: params)
            connectivity.noteNetworkSuccess()
            let affected = result.affectedRows
            // Saved, and nobody is there to be told of it or taken anywhere.
            guard isHere(person) else { return .done(affectedRows: affected, message: "") }
            // A follow-up call that failed: the run still succeeded, so the
            // warning shows beside the success message, for longer.
            if let warning = result.warning { showWarning(warning) }
            clearDeletedSelections(mutationSlug: slug, params: params)
            if invalidateImmediately {
                // What follows comes first: a countdown covers the page before the page changes under it.
                announceAfter(slug, result: result.result, sent: params)
                readAgain(def)
            }
            let message = CmsMutationAfter.said(def?.successMessage, after: def?.action?.after, affected: affected)
            return .done(affectedRows: affected, message: message)
        } catch CmsClientError.http(let status, let body) {
            let httpErr = CmsClientError.http(status, body)
            guard isHere(person) else { return await leftBehind(canWait: CmsOfflineError.isNetworkError(httpErr)) }
            if let spec = offlineSpec, spec.isQueueable, CmsOfflineError.isNetworkError(httpErr) {
                connectivity.noteNetworkFailure()
                let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params, pressed: pressed)
                return .done(affectedRows: 1, message: queued.message)
            }
            if CmsOfflineError.isNetworkError(httpErr) { connectivity.noteNetworkFailure() }
            // The worker answers a refusal as JSON with an `error`, and a 409
            // conflict with an optional `conflict` confirmation descriptor.
            let parsed = CmsMutationConflict.parse(status: status, body: body)
            lastMutationConflict = parsed.conflict
            recordDirectMutationFailure(slug, def: def, offlineSpec: offlineSpec, params: params, error: httpErr)
            return .failed(parsed.message)
        } catch {
            guard isHere(person) else { return await leftBehind(canWait: CmsOfflineError.isNetworkError(error)) }
            if let spec = offlineSpec, spec.isQueueable, CmsOfflineError.isNetworkError(error) {
                connectivity.noteNetworkFailure()
                let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params, pressed: pressed)
                return .done(affectedRows: 1, message: queued.message)
            }
            if CmsOfflineError.isNetworkError(error) { connectivity.noteNetworkFailure() }
            // It may have got through all the same, so the page reads again what it would have changed.
            if CmsOfflineError.isUnsure(error), invalidateImmediately { readAgain(def) }
            recordDirectMutationFailure(slug, def: def, offlineSpec: offlineSpec, params: params, error: error)
            return .failed(error.localizedDescription)
        }
    }

    /// Runs a mutation and hands back its run's `result` (a creatable
    /// choice reads the new value from it); its invalidations run as usual.
    public func runMutationResult(_ slug: String, params: [String: CmsJSON]?) async -> Result<CmsJSON?, CmsMutationRefusal> {
        let def = mutationDefs[slug]
        let offlineSpec = offlineSpec(of: def)
        lastMutationConflict = nil
        if let spec = offlineSpec, spec.isQueueable, (!connectivity.isOnline || outbox.pendingCount > 0) {
            let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params)
            return .success(queued.result)
        }
        let dedupKey = mutationDedupKey(slug, params: params)
        if let existing = inFlightMutationResults[dedupKey] {
            return await existing.1.value
        }
        let dedupToken = UUID(), pressed = Date(), person = readAs
        let task: Task<Result<CmsJSON?, CmsMutationRefusal>, Never> = enqueueDirectMutation({ [weak self] () async -> Result<CmsJSON?, CmsMutationRefusal> in
            guard let self else { return .failure(CmsMutationRefusal(message: "Cancelled")) }
            return await self.executeDirectMutationResult(slug, params: params, pressed: pressed, by: person)
        }, cleanup: { [weak self] in
            if let self, self.inFlightMutationResults[dedupKey]?.0 == dedupToken {
                self.inFlightMutationResults.removeValue(forKey: dedupKey)
            }
        })
        inFlightMutationResults[dedupKey] = (dedupToken, task)
        return await task.value
    }

    private func executeDirectMutationResult(_ slug: String, params: [String: CmsJSON]?, pressed: Date,
                                             by person: String?) async -> Result<CmsJSON?, CmsMutationRefusal> {
        let def = mutationDefs[slug]
        let offlineSpec = offlineSpec(of: def)
        func leftBehind(canWait: Bool) async -> Result<CmsJSON?, CmsMutationRefusal> {
            if canWait, await putAside(slug, def: def, spec: offlineSpec, params: params, pressed: pressed, for: person) { return .success(nil) }
            return .failure(CmsMutationRefusal(message: Self.goneBeforeSaving))
        }
        guard isHere(person) else { return await leftBehind(canWait: true) }
        lastMutationConflict = nil
        if let spec = offlineSpec, spec.isQueueable, (!connectivity.isOnline || outbox.pendingCount > 0) {
            let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params, pressed: pressed)
            return .success(queued.result)
        }
        do {
            let run = try await executeSavedMutation(slug, params: params)
            connectivity.noteNetworkSuccess()
            guard isHere(person) else { return .success(run.result) }
            if let warning = run.warning { showWarning(warning) }
            clearDeletedSelections(mutationSlug: slug, params: params)
            announceAfter(slug, result: run.result, sent: params)
            mutationOutcomeSubject.send(AnalyticsMutationOutcome(slug: slug, succeeded: true, params: params, errorMessage: nil))
            readAgain(def)
            return .success(run.result)
        } catch CmsClientError.http(let status, let body) {
            let httpErr = CmsClientError.http(status, body)
            guard isHere(person) else { return await leftBehind(canWait: CmsOfflineError.isNetworkError(httpErr)) }
            if let spec = offlineSpec, spec.isQueueable, CmsOfflineError.isNetworkError(httpErr) {
                connectivity.noteNetworkFailure()
                let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params, pressed: pressed)
                return .success(queued.result)
            }
            if CmsOfflineError.isNetworkError(httpErr) { connectivity.noteNetworkFailure() }
            let parsed = CmsMutationConflict.parse(status: status, body: body)
            lastMutationConflict = parsed.conflict
            recordDirectMutationFailure(slug, def: def, offlineSpec: offlineSpec, params: params, error: httpErr)
            mutationOutcomeSubject.send(AnalyticsMutationOutcome(slug: slug, succeeded: false, params: params, errorMessage: parsed.message))
            return .failure(CmsMutationRefusal(message: parsed.message, conflict: parsed.conflict))
        } catch {
            guard isHere(person) else { return await leftBehind(canWait: CmsOfflineError.isNetworkError(error)) }
            if let spec = offlineSpec, spec.isQueueable, CmsOfflineError.isNetworkError(error) {
                connectivity.noteNetworkFailure()
                let queued = enqueueOfflineMutation(slug, def: def, spec: spec, params: params, pressed: pressed)
                return .success(queued.result)
            }
            if CmsOfflineError.isNetworkError(error) { connectivity.noteNetworkFailure() }
            // It may have got through all the same, so the page reads again what it would have changed.
            if CmsOfflineError.isUnsure(error) { readAgain(def) }
            recordDirectMutationFailure(slug, def: def, offlineSpec: offlineSpec, params: params, error: error)
            mutationOutcomeSubject.send(AnalyticsMutationOutcome(slug: slug, succeeded: false, params: params, errorMessage: error.localizedDescription))
            return .failure(CmsMutationRefusal(message: error.localizedDescription))
        }
    }

    /// Runs a saved mutation nobody pressed (`CmsAutoRunner`), in its turn among the person's own saves. Nothing is said of
    /// it, done or failed, and it never waits for a connection: it is asked for again soon enough. Nil when it failed.
    func runUnasked(_ slug: String, params: [String: CmsJSON]) async -> CmsAutoRun.Answer? {
        await runQuietly(slug, params: Self.textParams(params))
    }

    /// `tell` beside a press that opens something (CmsTell): in its turn among the person's own saves, with nothing said of it.
    func tell(_ tell: CmsTell, row: [String: CmsJSON]?) {
        Task {
            guard await runQuietly(tell.mutation, params: CmsCards.inputs(tell.inputs, row: row)) != nil else { return }
            for query in mutationDefs[tell.mutation]?.invalidateQueries ?? [] { invalidate(query) }
        }
    }

    private func runQuietly(_ slug: String, params: [String: CmsJSON]) async -> CmsAutoRun.Answer? {
        guard mutationDefs[slug] != nil, connectivity.isOnline else { return nil }
        let person = readAs
        let task: Task<CmsAutoRun.Answer?, Never> = enqueueDirectMutation({ [weak self] () async -> CmsAutoRun.Answer? in
            guard let self, self.isHere(person) else { return nil }
            do {
                return CmsAutoRun.Answer(try await self.executeSavedMutation(slug, params: params).result)
            } catch {
                Logger(subsystem: "io.ripul.sdk", category: "autoRuns").error("[CMS] \(slug, privacy: .public) ran by itself and failed")
                return nil
            }
        }, cleanup: {})
        return await task.value
    }

    // MARK: - Writes (control blocks)

    public func setSelectedRows(_ querySlug: String, rows: [[String: CmsJSON]]) {
        let previous = selections[querySlug]?.first
        selections[querySlug] = rows
        if querySlug == CmsSubscriptions.offersQuery, !rows.isEmpty { selling?.chosen() }
        // A different selected record changes ownership of the result. Retire
        // its rows and in-flight generation before the debounce window opens.
        let retired = previous != rows.first ? retireDependentRows(of: querySlug, previous: previous) : []
        refetchQueriesDepending(except: retired) { source in
            source.sourceQuerySlug == querySlug
                || source.datePredicate?.operatorSource?.sourceQuerySlug == querySlug
        }
    }

    private func retireDependentRows(of parent: String, previous: [String: CmsJSON]?) -> Set<String> {
        // Walk selected descendants once, even for circular definitions. Controls
        // such as search text and date ranges keep their normal refresh behaviour.
        var queue = [(parent, previous)]
        var seen: Set<String> = [parent]
        while let (source, old) = queue.popLast() {
            let selected = selectedRow(source)
            for (base, definition) in queryDefs {
                let bindings = effectiveParamSources(definition)
                guard bindings.values.allSatisfy({ $0.autoRefresh != false }),
                      bindings.values.contains(where: { binding in
                          guard binding.sourceQuerySlug == source, binding.mode != "multi",
                                binding.datePredicate == nil, binding.parameter == nil,
                                let key = binding.column, key == "id" || queryDefs[source] != nil ||
                                    viewDefs[source] != nil || Self.isHostQuery(source) else { return false }
                          return old?[key] != selected?[key]
                      }) else { continue }
                let dependents = [base] + viewDefs.values.filter { $0.base == base }.map(\.slug)
                for slug in dependents where seen.insert(slug).inserted {
                    if let prior = selectedRow(slug) {
                        selections[slug] = nil
                        queue.append((slug, prior))
                    }
                    invalidateOptions(slug)
                    guard let active = queryStorage[slug], !({ if case .idle = active { return true }; return false }()) else {
                        continue
                    }
                    if viewDefs[slug] == nil, case .ready(let params) = resolveParams(for: base) {
                        let hash = Self.stableHash(params)
                        if cachedEntry(for: slug, hash: hash) != nil {
                            debounceTasks[slug]?.cancel()
                            startRun(slug, params: params, hash: hash)
                            continue
                        }
                    }
                    _ = nextRun(slug)
                    appliedParamsHash[slug] = nil
                    viewResults[slug] = nil
                    querySlot(for: slug).version += 1
                    queriesDidChange.send(slug)
                    if case .waiting(let reason) = resolveParams(for: base) {
                        setQueryState(slug, .waiting(reason))
                    } else {
                        setQueryState(slug, .loading)
                    }
                    scheduleRefetch(slug, sources: bindings)
                }
            }
        }
        seen.remove(parent)
        return seen
    }

    /// The record a page is opened with (`open: { page, query, params }`), as a grid's drill makes one: the row that was pressed, with the
    /// params filled over it, becomes the selection of the query that is named, or of its own. Pressed on something with no row, the
    /// params alone are the record that is named.
    func choose(_ named: String?, from own: String?, row: [String: CmsJSON]?, params: [String: CmsJSON]) {
        guard let query = named ?? own, row != nil || (named != nil && !params.isEmpty) else { return }
        var chosen = row ?? [:]
        for (name, value) in CmsCards.inputs(params, row: row) { chosen[name] = value.objectValue?["value"] ?? value }
        setSelectedRows(query, rows: [chosen])
    }

    public func selectedRow(_ querySlug: String) -> [String: CmsJSON]? {
        selections[querySlug]?.first
    }

    /// Read a single record for a detail surface: prefers the query's selected row
    /// (for multi-row list queries), then the first row of the loaded query (for
    /// single-record detail queries), then an optional fallback query's selection
    /// or first row. If the fallback query's selected row has a different `"id"`
    /// than the cached primary query row (e.g. navigating to a new record while
    /// the detail query is refetching), prefer the fallback selection to avoid
    /// flashing the previously viewed record.
    public func recordRow(for querySlug: String, fallback fallbackSlug: String? = nil) -> [String: CmsJSON]? {
        let fallbackSelection: [String: CmsJSON]? = {
            guard let fallbackSlug, !fallbackSlug.isEmpty else { return nil }
            return selectedRow(fallbackSlug)
        }()
        if !querySlug.isEmpty {
            if let sel = selectedRow(querySlug) { return sel }
            if case .ok(let res) = state(for: querySlug), let first = res.rows.first {
                if let sel = fallbackSelection,
                   let selId = sel["id"], selId != .null,
                   let firstId = first["id"], firstId != .null,
                   selId.displayString != firstId.displayString {
                    return sel
                }
                return first
            }
        }
        if let fallbackSelection { return fallbackSelection }
        if let fallbackSlug, !fallbackSlug.isEmpty {
            if case .ok(let res) = state(for: fallbackSlug), let first = res.rows.first {
                return first
            }
        }
        return nil
    }

    /// The query a `visibleWhen` asks about, while nobody has read it: until then nobody can say whether it holds.
    func unread(_ cond: [String: CmsJSON]?) -> String? {
        guard let query = cond?.string("rows") ?? cond?.string("querySlug"), !query.isEmpty, case .idle = state(for: query) else { return nil }
        return query
    }

    /// Evaluate a generic `visibleWhen` object (`querySlug`, `fallbackQuery?`, `column`,
    /// `equals?`, `notEquals?`, `in?`, `notIn?`, `truthy?`) against the current record row, or
    /// `{ entitled, is? }` against what the person may use.
    public func conditionHolds(_ cond: [String: CmsJSON]?) -> Bool {
        guard let cond else { return true }
        if let held = CmsSubscriptions.holds(cond, row: nil, entitlements: {
            if case .ok(let result) = state(for: CmsSubscriptions.entitlementsQuery) { return result.rows }
            return nil
        }) { return held }
        if let rowsSlug = cond.string("rows") ?? (cond["empty"] != nil && cond.string("column") == nil ? cond.string("querySlug") : nil),
           !rowsSlug.isEmpty {
            let wantEmpty = cond.bool("empty") ?? false
            switch querySlot(for: rowsSlug).rowsPresence {
            case .empty:
                return wantEmpty
            case .nonEmpty:
                return !wantEmpty
            case .notLoaded:
                if let warm = peekCachedResult(for: rowsSlug) {
                    let rows = overlayedResult(for: rowsSlug, base: warm).rows
                    return wantEmpty ? rows.isEmpty : !rows.isEmpty
                }
                if outbox.items.contains(where: { $0.optimistic.contains { $0.targetQuery == rowsSlug } }) {
                    let rows = overlayedResult(for: rowsSlug, base: CmsQueryResult(rows: [], schema: [])).rows
                    return wantEmpty ? rows.isEmpty : !rows.isEmpty
                }
                return false
            }
        }
        guard let querySlug = cond.string("querySlug"), !querySlug.isEmpty,
              let column = cond.string("column"), !column.isEmpty else { return true }
        guard let row = recordRow(for: querySlug, fallback: cond.string("fallbackQuery")) else { return false }
        let raw = row[column]
        if let wantTruthy = cond.bool("truthy") {
            let isTruthy: Bool = {
                switch raw {
                case .bool(let b)?: return b
                case .number(let n)?: return n != 0
                case .string(let s)?:
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !t.isEmpty && t != "false" && t != "0"
                default: return false
                }
            }()
            if isTruthy != wantTruthy { return false }
        }
        let text: String = {
            guard let raw, raw != .null else { return "" }
            return raw.displayString
        }()
        // `true` and 3 as well as words: one that wasn't read held whatever the row said.
        if let eq = cond["equals"], eq != .null, text != eq.displayString { return false }
        if let neq = cond["notEquals"], neq != .null, text == neq.displayString { return false }
        if let list = cond["in"]?.arrayValue {
            let values = list.compactMap { $0 == .null ? nil : $0.displayString }
            if !values.contains(text) { return false }
        }
        if let list = cond["notIn"]?.arrayValue {
            let values = list.compactMap { $0 == .null ? nil : $0.displayString }
            if values.contains(text) { return false }
        }
        return true
    }

    public func setParameter(_ id: String, value: CmsJSON) {
        parameters[id] = value
        if client.launchSession == nil, !client.keepsNothing, let data = try? JSONEncoder().encode(parameters) {
            UserDefaults.standard.set(data, forKey: Self.parametersKey(cmsId))
        }
        refetchQueriesDepending { $0.parameter?.id == id }
    }

    public func parameterValue(_ id: String, kind: String) -> CmsJSON {
        parameters[id] ?? CmsParameterKinds.defaultValue(kind: kind)
    }

    // MARK: - Reactive refetch

    /// Re-resolve and re-run every active parameterized query with a source
    /// matching `affected`, after that query's debounce window.
    private func refetchQueriesDepending(except retired: Set<String> = [], _ affected: (CmsQueryParamSource) -> Bool) {
        for (slug, def) in queryDefs where !retired.contains(slug) {
            guard let active = queryStorage[slug] else { continue }
            if case .idle = active { continue }
            let sources = effectiveParamSources(def)
            guard !sources.isEmpty, sources.values.contains(where: affected) else { continue }
            // autoRefresh: false on any source pins the query until a
            // manual re-run — mirror of the web's all-must-allow rule.
            guard sources.values.allSatisfy({ $0.autoRefresh != false }) else { continue }
            scheduleRefetch(slug, sources: sources)
        }
    }

    private static func effectiveDebounceMs(for sources: [String: CmsQueryParamSource]) -> Double {
        sources.values.map { src in
            if let explicit = src.debounceMs { return max(0, explicit) }
            // Discrete single-row cascading navigation (e.g. tapping a master row
            // to open a detail screen) switches immediately without a 300ms delay.
            if src.parameter == nil && src.datePredicate == nil && src.mode != "multi" {
                return 0
            }
            return 300
        }.max() ?? 0
    }

    private func scheduleRefetch(_ querySlug: String, sources: [String: CmsQueryParamSource]) {
        let debounceMs = Self.effectiveDebounceMs(for: sources)
        debounceTasks[querySlug]?.cancel()
        if debounceMs <= 0 {
            applyResolvedRefetch(querySlug)
            return
        }
        debounceTasks[querySlug] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(debounceMs * 1_000_000))
            guard !Task.isCancelled, let self else { return }
            self.applyResolvedRefetch(querySlug)
        }
    }

    private func applyResolvedRefetch(_ querySlug: String) {
        if viewDefs[querySlug] != nil {
            runQuery(querySlug)
            return
        }
        switch resolveParams(for: querySlug) {
        case .waiting(let reason):
            setQueryState(querySlug, .waiting(reason))
        case .static:
            break // selection change can't affect a static query
        case .ready(let params):
            let hash = Self.stableHash(params)
            if hash == appliedParamsHash[querySlug] {
                if case .ok = queryStorage[querySlug] { return dropOtherRun(querySlug, hash: hash) }
                // Its rows went as another was asked for (a record's details): asked for again, unless that is on its way.
                if runHashes[querySlug] == hash { return }
            }
            startRun(querySlug, params: params, hash: hash)
        }
    }

    // MARK: - Param resolution (twin of resolvedParams in BlockDataContext)

    enum ParamResolution {
        case `static`
        case waiting(String)
        case ready([String: CmsJSON])
    }

    /// paramSources filtered to params actually referenced in the SQL —
    /// mirrors the web's stale-entry guard.
    private func effectiveParamSources(_ def: CmsQueryDef) -> [String: CmsQueryParamSource] {
        guard let raw = def.paramSources, !raw.isEmpty else { return [:] }
        guard let sql = def.sql, !sql.isEmpty else { return raw }
        return raw.filter { sql.contains("@\($0.key)") }
    }

    func resolveParams(for querySlug: String) -> ParamResolution {
        guard let def = queryDefs[querySlug] else { return .static }
        let sources = effectiveParamSources(def)
        guard !sources.isEmpty else { return .static }

        var params: [String: CmsJSON] = [:]

        // Companion upper-bound params are driven by their owning `from`
        // param — skip them in the main loop so a stray standalone entry
        // can't double-resolve.
        var claimedToParams = Set<String>()
        for source in sources.values {
            if let to = source.datePredicate?.toParam { claimedToParams.insert(to) }
            if let to = source.parameter?.toParam { claimedToParams.insert(to) }
        }

        for (name, source) in sources {
            if claimedToParams.contains(name) { continue }

            // ── Shared Parameter ────────────────────────────────────────
            if let binding = source.parameter {
                let value = parameterValue(binding.id, kind: binding.kind)
                switch CmsParameterKinds.project(kind: binding.kind, projection: binding.projection, value: value) {
                case .waiting(let reason):
                    return .waiting("@\(name): parameter \"\(binding.id)\" — \(reason)")
                case .single(let param):
                    params[name] = param
                case .range(let from, let to):
                    params[name] = from
                    if let toParam = binding.toParam { params[toParam] = to }
                }
                continue
            }

            // ── Date-predicate range-fold ───────────────────────────────
            if let predicate = source.datePredicate {
                var op = CmsRangePredicateOperator(rawValue: predicate.operator) ?? .any
                if let opSource = predicate.operatorSource,
                   let picked = selectedRow(opSource.sourceQuerySlug)?[opSource.column]?.stringValue,
                   let pickedOp = CmsRangePredicateOperator(rawValue: picked),
                   !pickedOp.isPeriod, pickedOp != .between {
                    op = pickedOp
                }
                var date = CmsDatePredicate.dateMin // unused for 'any'
                if op != .any {
                    guard let row = selectedRow(source.sourceQuerySlug ?? ""),
                          let value = row[source.column ?? ""], value != .null else {
                        return .waiting("@\(name): date predicate needs a date from \"\(source.sourceQuerySlug ?? "(no source)")\"")
                    }
                    date = value.displayString
                }
                let bounds = CmsDatePredicate.bounds(for: op, date: date)
                params[name] = CmsParameterKinds.typedParam(bounds.from, type: "date")
                params[predicate.toParam] = CmsParameterKinds.typedParam(bounds.to, type: "date")
                continue
            }

            // ── Plain selection source ──────────────────────────────────
            let sourceSlug = source.sourceQuerySlug ?? ""
            let column = source.column ?? ""
            let paramType = selectionParamType(sourceSlug: sourceSlug, column: column)

            if source.mode == "multi" {
                let rows = selections[sourceSlug] ?? []
                let values = rows.compactMap { row -> String? in
                    guard let v = row[column], v != .null else { return nil }
                    return v.displayString
                }
                if values.isEmpty && source.optional != true {
                    return .waiting("@\(name): no rows selected in \"\(sourceSlug)\" (multi)")
                }
                params[name] = CmsParameterKinds.typedMultiParam(values, type: paramType)
            } else {
                let value = selectedRow(sourceSlug)?[column]
                if value == nil || value == .null {
                    if source.optional != true {
                        return .waiting("@\(name): no row selected in \"\(sourceSlug)\"")
                    }
                    params[name] = CmsParameterKinds.typedParam(nil, type: paramType)
                } else {
                    params[name] = CmsParameterKinds.typedParam(value!.displayString, type: paramType)
                }
            }
        }
        return .ready(params)
    }

    /// Type a selection-sourced param from the source query's last result
    /// schema, so admin SQL doesn't need CAST(@x AS …).
    private func selectionParamType(sourceSlug: String, column: String) -> String {
        guard let col = schemas[sourceSlug]?.first(where: { $0.name == column }),
              let raw = col.type?.lowercased() else { return "string" }
        if raw.contains("timestamp") || raw.contains("datetime") { return "timestamp" }
        if raw.contains("date") { return "date" }
        if raw.contains("int") { return "integer" }
        if raw.contains("float") || raw.contains("double") || raw.contains("numeric") || raw.contains("decimal") { return "float" }
        if raw.contains("bool") { return "boolean" }
        return "string"
    }

    /// Canonical serialization for change detection — sorted keys, recursive.
    nonisolated static func stableHash(_ value: CmsJSON) -> String {
        switch value {
        case .string(let s): return "\"\(s)\""
        case .number(let n): return String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let a): return "[" + a.map(stableHash).joined(separator: ",") + "]"
        case .object(let o):
            return "{" + o.keys.sorted().map { "\($0):\(stableHash(o[$0]!))" }.joined(separator: ",") + "}"
        }
    }

    nonisolated static func stableHash(_ params: [String: CmsJSON]) -> String {
        stableHash(.object(params))
    }

    // MARK: - Binding resolution
    // Swift twin of resolveBindings.ts. Two mechanisms, same semantics:
    //  1. Direct bindings: props[key] replaced by selectedRow[column] of the
    //     source query; falls back to the static prop when nothing selected.
    //  2. Inline `@querySlug.column` tokens in string props, resolved against
    //     that query's selected row. `\@` escapes a literal `@`.

    /// Apply ALL of a block's direct bindings onto its props, including
    /// dot-path keys into composite/array props (`items.0.value`) — the twin
    /// of resolveBlockProps. Each resolved binding replaces the whole property
    /// value with `selectedRow[column]` of the source (a query selection or a
    /// block's published output row); no row → the static value stays. A
    /// declared `format` opts the binding into formatted-string output.
    public func resolvedProps(for block: CmsBlock) -> [String: CmsJSON] {
        guard let bindings = block.bindings, !bindings.isEmpty else { return block.props }
        var root = CmsJSON.object(block.props)
        for (path, binding) in bindings {
            guard let row = selectedRow(binding.querySlug),
                  let value = row[binding.column], value != .null else { continue }
            let resolved: CmsJSON
            if let format = binding.format, !format.isEmpty {
                resolved = .string(CmsFormatValue.apply(value.displayString, pattern: format))
            } else {
                resolved = value
            }
            root = Self.setting(root, path: path.split(separator: ".").map(String.init), to: resolved)
        }
        return root.objectValue ?? block.props
    }

    /// Immutable dot-path set — walks objects by key and arrays by integer
    /// index; a missing/mistyped segment leaves the tree unchanged.
    static func setting(_ node: CmsJSON, path: [String], to value: CmsJSON) -> CmsJSON {
        guard let head = path.first else { return value }
        let rest = Array(path.dropFirst())
        switch node {
        case .object(var obj):
            guard let child = obj[head] else { return node }
            obj[head] = setting(child, path: rest, to: value)
            return .object(obj)
        case .array(var arr):
            guard let index = Int(head), arr.indices.contains(index) else { return node }
            arr[index] = setting(arr[index], path: rest, to: value)
            return .array(arr)
        default:
            return node
        }
    }

    /// Resolve a block's string prop through direct bindings + inline tokens.
    /// `rowContext` supplies per-item resolution (`@column` against the card's
    /// own row inside repeater blocks like recordCards).
    public func resolveString(
        block: CmsBlock,
        propKey: String,
        rowContext: [String: CmsJSON]? = nil
    ) -> String? {
        if let binding = block.bindings?[propKey],
           let row = selectedRow(binding.querySlug),
           let value = row[binding.column] {
            return value.displayString
        }
        guard let raw = block.props.string(propKey) else { return nil }
        return resolveTemplate(raw, rowContext: rowContext)
    }

    /// Interpolate `@slug.column` / `@column` tokens in a template string.
    public func resolveTemplate(_ template: String, rowContext: [String: CmsJSON]? = nil) -> String {
        guard template.contains("@") else { return template }
        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            let char = template[index]
            if char == "\\", template.index(after: index) < template.endIndex,
               template[template.index(after: index)] == "@" {
                result.append("@")
                index = template.index(index, offsetBy: 2)
                continue
            }
            guard char == "@" else {
                result.append(char)
                index = template.index(after: index)
                continue
            }
            // Parse @identifier(.identifier)?
            var cursor = template.index(after: index)
            func readIdentifier() -> String {
                var name = ""
                while cursor < template.endIndex {
                    let c = template[cursor]
                    if c.isLetter || c.isNumber || c == "_" {
                        name.append(c)
                        cursor = template.index(after: cursor)
                    } else { break }
                }
                return name
            }
            let first = readIdentifier()
            guard !first.isEmpty else {
                result.append(char)
                index = template.index(after: index)
                continue
            }
            var second: String? = nil
            if cursor < template.endIndex, template[cursor] == "." {
                let dotIndex = cursor
                cursor = template.index(after: cursor)
                let name = readIdentifier()
                if name.isEmpty { cursor = dotIndex } else { second = name }
            }
            // Optional `|{formatPattern}` suffix (two-part tokens only) —
            // brace-terminated so date patterns with spaces parse.
            var format: String? = nil
            if second != nil, cursor < template.endIndex, template[cursor] == "|",
               template.index(after: cursor) < template.endIndex,
               template[template.index(after: cursor)] == "{",
               let close = template[cursor...].firstIndex(of: "}") {
                let patternStart = template.index(cursor, offsetBy: 2)
                format = String(template[patternStart..<close])
                cursor = template.index(after: close)
            }
            if let column = second, first == "host" {
                // @host.<key> resolves live shell badges/values supplied by CmsShellChrome.
                // When absent, leave literal so badgeText() hides it cleanly.
                if let value = hostBadges[column], !value.isEmpty {
                    result.append(format.map { CmsFormatValue.apply(value, pattern: $0) } ?? value)
                } else {
                    result.append(contentsOf: template[index..<cursor])
                }
            } else if let column = second, let row = selectedRow(first) {
                // @querySlug.column against that query's selection / a block's
                // published output row. A resolved row with a missing/null
                // column renders blank (a real row simply lacks the value).
                if let value = row[column], value != .null {
                    let s = value.displayString
                    result.append(format.map { CmsFormatValue.apply(s, pattern: $0) } ?? s)
                }
            } else if second == nil, let row = rowContext, let value = row[first] {
                // @column against the local row context (repeater item)
                result.append(value.displayString)
            } else {
                // Unresolved token stays literal (incl. any format suffix) so
                // the unbound reference is visible — mirror of the web rule.
                result.append(contentsOf: template[index..<cursor])
            }
            index = cursor
        }
        return result
    }
}

/// Why a mutation was refused, in words for the person.
public struct CmsMutationConflict: Equatable, Sendable {
    public var message: String
    public var retryParam: String
    public var confirmLabel: String?
    public var code: String?
    public var items: [[String: CmsJSON]]

    public static func parse(status: Int, body: String) -> (message: String, conflict: CmsMutationConflict?) {
        let decoded = try? JSONDecoder().decode([String: CmsJSON].self, from: Data(body.utf8))
        let message = decoded?.string("error") ?? body
        guard status == 409,
              let conflictObj = decoded?.object("conflict"),
              let retryParam = conflictObj.string("retryParam"),
              !retryParam.isEmpty
        else {
            return (message, nil)
        }
        let items = (conflictObj["items"]?.arrayValue ?? []).compactMap(\.objectValue)
        return (
            message,
            CmsMutationConflict(
                message: message,
                retryParam: retryParam,
                confirmLabel: conflictObj.string("confirmLabel"),
                code: conflictObj.string("code"),
                items: items
            )
        )
    }

    public func summaryText() -> String {
        let lines = items.prefix(4).compactMap { row -> String? in
            let title = row.string("title") ?? row.string("name") ?? ""
            let num = row["number"].map { CmsCards.text($0) }
            if let num, !num.isEmpty, !title.isEmpty { return "#\(num) \(title)" } // as on the website
            return title.isEmpty ? nil : title
        }
        return lines.isEmpty ? "Matching items already exist." : lines.joined(separator: "\n")
    }
}

public struct CmsMutationRefusal: Error, Equatable, Sendable {
    public var message: String
    public var conflict: CmsMutationConflict? = nil
}
