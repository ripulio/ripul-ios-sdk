import Foundation
import Combine
import SwiftUI

// MARK: - Shell chrome environment

/// Live app-shell chrome state shared between `CmsAppView`, CMS blocks (via
/// `@host.<key>` badge tokens), and registered native `CmsHostScreen`s.
@MainActor
public final class CmsShellChrome: ObservableObject {
    /// Live badge text keyed by logical badge key (e.g. `"agent"`, `"questions"`).
    /// Mirrored into `CmsRuntime.hostBadges` so `@host.<key>` tokens on CMS nav
    /// items and tabs stay live automatically.
    @Published public var badges: [String: String] = [:]
    /// True when the compact tab bar should tuck/minimize (e.g. active chat or scroll down).
    @Published public var tabBarTucked: Bool = false
    /// True when the tab bar should hide completely (e.g. full-screen viewer/composer).
    @Published public var tabBarHidden: Bool = false
    /// True when a cross-tab overlay (such as Ripul's raised floating chat layer)
    /// covers the underlying active tab so hidden-screen throttling (`screenIsShown`)
    /// pauses off-screen work on the covered tab.
    @Published public var overlayCoversScreen: Bool = false
    /// Whether the shell's CMS slide-over drawer (`drawerPageSlug`) is currently open.
    @Published public var isDrawerOpen: Bool = false
    /// Whether the shell's CMS overflow More sheet (`morePageSlug`) is currently open.
    @Published public var isMoreSheetOpen: Bool = false

    public init() {}

    /// Set or clear a live host badge. Empty strings and `"0"` clear the badge.
    public func setBadge(_ value: String?, for key: String) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed == nil || trimmed == "" || trimmed == "0") ? nil : trimmed
        if badges[key] == normalized { return }
        badges[key] = normalized
    }

    public func setTabBarTucked(_ tucked: Bool) {
        if tabBarTucked != tucked { tabBarTucked = tucked }
    }

    public func setTabBarHidden(_ hidden: Bool) {
        if tabBarHidden != hidden { tabBarHidden = hidden }
    }

    public func setOverlayCoversScreen(_ covered: Bool) {
        if overlayCoversScreen != covered { overlayCoversScreen = covered }
    }

    public func openDrawer() {
        if !isDrawerOpen { isDrawerOpen = true }
    }

    public func closeDrawer() {
        if isDrawerOpen { isDrawerOpen = false }
    }

    public func openMore() {
        if !isMoreSheetOpen { isMoreSheetOpen = true }
    }

    public func closeMore() {
        if isMoreSheetOpen { isMoreSheetOpen = false }
    }
}

private struct CmsShellChromeKey: EnvironmentKey {
    static let defaultValue: CmsShellChrome? = nil
}

public extension EnvironmentValues {
    /// The enclosing `CmsAppView`'s live shell chrome controller, when rendered
    /// inside a CMS app shell.
    var cmsShellChrome: CmsShellChrome? {
        get { self[CmsShellChromeKey.self] }
        set { self[CmsShellChromeKey.self] = newValue }
    }
}

/// Where somebody is in a site's app: the tab, and the pages opened on it. A record's form that stands over them is counted
/// and not named: it belongs to the app it was opened in.
package struct CmsAppPlace: Equatable {
    let tab: String?
    let pages: [CmsAppRoute]
    let forms: Int

    init(tab: String?, path: [CmsAppRoute]) {
        self.tab = tab
        pages = path.filter { $0.formID == nil }
        forms = path.count - pages.count
    }

    /// That path, as it is with this one's pages: as many of its own forms stay as there are over these.
    func over(_ path: [CmsAppRoute]) -> [CmsAppRoute] { pages + path.filter { $0.formID != nil }.prefix(forms) }
}

// MARK: - App controller

/// Opens pages, native host screens, drawers, and sheets in a `CmsAppView`
/// from outside it (deep links, notifications, native buttons). Create one,
/// keep it, pass it to the view. Requests made before the site has loaded are
/// carried out once it has.
@MainActor
public final class CmsAppController: ObservableObject {
    enum Request: Equatable {
        case page(slug: String, viewRef: String?, params: [String: String])
        case pushPage(slug: String, params: [String: String])
        case hostTab(String)
        case hostRoute(route: String, params: [String: String])
        case pushHostRoute(route: String, params: [String: String])
        case openDrawer
        case closeDrawer
        case openMore
        case closeMore
        case place(CmsAppPlace)
    }

    @Published var pending: Request?
    /// Where somebody is in the app now, and each time that changes: for phones driven together. Not published, which
    /// would draw the whole app again for it.
    package private(set) var place: CmsAppPlace?
    package let placeChanged = PassthroughSubject<CmsAppPlace, Never>()

    func isAt(_ place: CmsAppPlace) {
        guard place != self.place else { return }
        self.place = place
        placeChanged.send(place)
    }

    /// Go where another phone with the same site is.
    package func go(to place: CmsAppPlace) { if place != self.place { pending = .place(place) } }
    /// Currently selected tab id (`page:<slug>` or `host:<route>`), updated by `CmsAppView`.
    @Published public internal(set) var selectedTabID: String = ""

    public init() {}

    /// Open a page of the site. A tab's first page selects that tab, popped to
    /// that page; any other page is pushed onto the selected tab. A page this
    /// visitor cannot open is ignored, as a dead link is on the web.
    public func open(pageSlug: String, viewRef: String? = nil) {
        pending = .page(slug: pageSlug, viewRef: viewRef, params: [:])
    }

    /// Open a page of the site with optional route parameters.
    public func open(pageSlug: String, viewRef: String? = nil, params: [String: String]) {
        pending = .page(slug: pageSlug, viewRef: viewRef, params: params)
    }

    /// Explicitly push a CMS page onto the current tab's navigation stack.
    public func push(pageSlug: String, params: [String: String] = [:]) {
        pending = .pushPage(slug: pageSlug, params: params)
    }

    /// Open a registered native `CmsHostScreen` route: selects its tab if it is
    /// a root tab in the shell, otherwise pushes it onto the active stack.
    public func open(hostRoute: String, params: [String: String] = [:]) {
        pending = .hostRoute(route: hostRoute, params: params)
    }

    /// Explicitly push a registered native `CmsHostScreen` onto the current tab's stack.
    public func push(hostRoute: String, params: [String: String] = [:]) {
        pending = .pushHostRoute(route: hostRoute, params: params)
    }

    /// Open a link into the app: `<scheme>://ripul-page/<slug>`, the link a
    /// running record's Live Activity carries. True when it was one. Call it
    /// from the host's `.onOpenURL`.
    @discardableResult
    public func handle(url: URL) -> Bool {
        guard url.host == "ripul-page", let slug = url.pathComponents.dropFirst().first, !slug.isEmpty else { return false }
        open(pageSlug: slug)
        return true
    }

    /// Select one of the host's own tabs, by its id.
    public func select(hostTab id: String) {
        pending = .hostTab(id)
    }

    /// Open the shell's CMS drawer (`drawerPageSlug`).
    public func openDrawer() {
        pending = .openDrawer
    }

    /// Close the shell's CMS drawer.
    public func closeDrawer() {
        pending = .closeDrawer
    }

    /// Present the shell's CMS More sheet (`morePageSlug`).
    public func openMore() {
        pending = .openMore
    }

    /// Dismiss the shell's CMS More sheet.
    public func closeMore() {
        pending = .closeMore
    }
}

// MARK: - Native host screen registry & overlays

/// Context handed to a host-supplied `pageScreenOverrides[slug]` builder on
/// `CmsAppView` when a CMS page tab carries first-party host data, custom slots,
/// or native transition wrappers while still routing through the CMS app shell.
@MainActor
public struct CmsPageScreenContext {
    public let slug: String
    public let page: CmsPage?
    public let params: [String: String]
    public let isVisible: Bool
    public let controller: CmsAppController
    public let chrome: CmsShellChrome
    public let runtime: CmsRuntime

    public init(
        slug: String,
        page: CmsPage? = nil,
        params: [String: String] = [:],
        isVisible: Bool,
        controller: CmsAppController,
        chrome: CmsShellChrome,
        runtime: CmsRuntime
    ) {
        self.slug = slug
        self.page = page
        self.params = params
        self.isVisible = isVisible
        self.controller = controller
        self.chrome = chrome
        self.runtime = runtime
    }
}

/// Context handed to a registered native `CmsHostScreen` when rendered inside `CmsAppView`.
@MainActor
public struct CmsHostScreenContext {
    public let route: String
    public let params: [String: String]
    /// True only while this screen is on the active tab and not covered by a
    /// full-screen cross-tab overlay. Also propagated through `@Environment(\.screenIsShown)`.
    public let isVisible: Bool
    /// True when pushed onto a navigation stack rather than serving as a tab root.
    public let isPushed: Bool
    public let controller: CmsAppController
    public let chrome: CmsShellChrome
    public let runtime: CmsRuntime

    public init(
        route: String,
        params: [String: String] = [:],
        isVisible: Bool,
        isPushed: Bool = false,
        controller: CmsAppController,
        chrome: CmsShellChrome,
        runtime: CmsRuntime
    ) {
        self.route = route
        self.params = params
        self.isVisible = isVisible
        self.isPushed = isPushed
        self.controller = controller
        self.chrome = chrome
        self.runtime = runtime
    }
}

/// A native SwiftUI screen registered with `CmsAppView` so CMS tabs (`hostRoute`),
/// sidebar/more items, and drill actions can interleave and push heavy native
/// screens alongside CMS pages seamlessly.
public struct CmsHostScreen: Identifiable {
    public let id: String
    public let defaultTitle: String
    public let defaultSystemImage: String
    /// When true (default), off-screen tab roots are wrapped in `CmsHiddenTabHold`
    /// and `CmsFrozenTabSizeLayout` so hidden heavy screens (chat, browser, files)
    /// are not re-evaluated or re-laid out during tab switches or rotations.
    public let keepAlive: Bool
    /// When false, `CmsAppView` wraps this root screen in a shared `NavigationStack`
    /// that can push both CMS pages and other `CmsHostScreen`s. When true (default),
    /// the screen owns its own navigation container (e.g. `NavigationSplitView`).
    public let managesOwnNavigationBar: Bool
    let content: @MainActor (CmsHostScreenContext) -> AnyView

    public init<Content: View>(
        id: String,
        defaultTitle: String = "",
        defaultSystemImage: String = "square.grid.2x2",
        keepAlive: Bool = true,
        managesOwnNavigationBar: Bool = true,
        @ViewBuilder content: @escaping @MainActor (CmsHostScreenContext) -> Content
    ) {
        self.id = id
        self.defaultTitle = defaultTitle
        self.defaultSystemImage = defaultSystemImage
        self.keepAlive = keepAlive
        self.managesOwnNavigationBar = managesOwnNavigationBar
        self.content = { ctx in AnyView(content(ctx)) }
    }
}

/// Context passed to a cross-tab `CmsHostOverlay` rendered above the shell.
@MainActor
public struct CmsHostOverlayContext {
    public let selectedTabID: String
    public let controller: CmsAppController
    public let chrome: CmsShellChrome
    public let runtime: CmsRuntime

    public init(
        selectedTabID: String,
        controller: CmsAppController,
        chrome: CmsShellChrome,
        runtime: CmsRuntime
    ) {
        self.selectedTabID = selectedTabID
        self.controller = controller
        self.chrome = chrome
        self.runtime = runtime
    }
}

/// A host-owned overlay mounted above all tabs in `CmsAppView` (e.g. Ripul's
/// floating/raised `ChatOwnLayer` bubble or docked preview panel).
public struct CmsHostOverlay: Identifiable {
    public let id: String
    public let alignment: Alignment
    /// Static hint that this overlay covers the underlying tab's viewport;
    /// dynamic overlays should toggle `chrome.setOverlayCoversScreen(_:)`.
    public let coversUnderlyingTab: Bool
    let content: @MainActor (CmsHostOverlayContext) -> AnyView

    public init<Content: View>(
        id: String,
        alignment: Alignment = .center,
        coversUnderlyingTab: Bool = false,
        @ViewBuilder content: @escaping @MainActor (CmsHostOverlayContext) -> Content
    ) {
        self.id = id
        self.alignment = alignment
        self.coversUnderlyingTab = coversUnderlyingTab
        self.content = { ctx in AnyView(content(ctx)) }
    }
}

// MARK: - Hidden tab performance holds

/// Keeps an off-screen tab's last built view tree intact so shell re-renders
/// do not re-evaluate hidden tabs' bodies. Two values compare equal whenever
/// the new value is hidden (`!rhs.isShown`), so a tab rebuilds when shown, on
/// the frame it hides, and while visible, and is skipped while off-screen.
public struct CmsHiddenTabHold<Content: View>: View {
    public let isShown: Bool
    @ViewBuilder public let content: () -> Content

    public init(isShown: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.isShown = isShown
        self.content = content
    }

    public var body: some View { content() }
}

extension CmsHiddenTabHold: @MainActor Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool { !rhs.isShown }
}

/// Keeps an unselected tab's subtree at the container size it last had while
/// visible so window turns or folds do not re-measure or re-layout hidden
/// tabs' lists, scroll views, or web views until that tab is shown again.
/// Place outside `CmsHiddenTabHold.equatable()`.
public struct CmsFrozenTabSizeLayout: Layout {
    public var isActive: Bool

    public struct Cache {
        var lastActiveSize: CGSize?
    }

    public init(isActive: Bool) {
        self.isActive = isActive
    }

    public func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let first = subviews.first else { return .zero }
        if isActive || cache.lastActiveSize == nil {
            let resolved: CGSize
            if let width = proposal.width, let height = proposal.height {
                resolved = CGSize(width: width, height: height)
            } else {
                resolved = first.sizeThatFits(proposal)
            }
            if resolved.width > 0, resolved.height > 0 {
                cache.lastActiveSize = resolved
            }
            return resolved
        }
        let frozen = cache.lastActiveSize!
        return CGSize(
            width: proposal.width ?? frozen.width,
            height: proposal.height ?? frozen.height
        )
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let first = subviews.first else { return }
        let targetSize: CGSize
        if isActive || cache.lastActiveSize == nil {
            targetSize = bounds.size
            if bounds.width > 0, bounds.height > 0 {
                cache.lastActiveSize = bounds.size
            }
        } else {
            targetSize = cache.lastActiveSize!
        }
        first.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(targetSize))
    }
}

// MARK: - Scoped, lazy host modules

/// A scoped host data and action provider attached to `CmsAppView`.
///
/// Modules are activated lazily when any visible CMS page (or open drawer/More
/// sheet) references a `host:*` query matching `queryPrefixes`, and deactivated
/// when no visible page requires them. Use `queryPrefixes = ["*"]` for
/// shell-wide modules (such as live tab badges) that stay active for the
/// lifetime of the shell.
public protocol CmsHostModule: AnyObject {
    var id: String { get }
    /// `host:*` query prefixes this module supplies (e.g. `["host:home_", "host:recent_"]`),
    /// or `["*"]` to remain active across the whole shell.
    var queryPrefixes: [String] { get }
    /// `hostAction` prefixes this module handles (e.g. `["home.", "session."]`),
    /// or `["*"]` to inspect any unmatched action.
    var actionPrefixes: [String] { get }
    @MainActor func activate(runtime: CmsRuntime, controller: CmsAppController, chrome: CmsShellChrome)
    @MainActor func deactivate()
    @MainActor func handleAction(
        _ name: String,
        params: [String: CmsJSON],
        runtime: CmsRuntime,
        controller: CmsAppController,
        chrome: CmsShellChrome
    ) -> Bool
    @MainActor func refresh(runtime: CmsRuntime) async
}

public extension CmsHostModule {
    var actionPrefixes: [String] { [] }
    @MainActor func deactivate() {}
    @MainActor func handleAction(
        _ name: String,
        params: [String: CmsJSON],
        runtime: CmsRuntime,
        controller: CmsAppController,
        chrome: CmsShellChrome
    ) -> Bool { false }
    @MainActor func refresh(runtime: CmsRuntime) async {}
}

/// Manages lazy activation, deactivation, refresh, and action routing across
/// registered `CmsHostModule`s for a `CmsAppView`.
@MainActor
public final class CmsHostModuleCoordinator {
    public private(set) var modules: [any CmsHostModule]
    public private(set) var activeModuleIDs: Set<String> = []

    public init(modules: [any CmsHostModule] = []) {
        self.modules = modules
    }

    public func updateModules(_ newModules: [any CmsHostModule]) {
        let newIDs = Set(newModules.map(\.id))
        for existing in modules where activeModuleIDs.contains(existing.id) && !newIDs.contains(existing.id) {
            existing.deactivate()
            activeModuleIDs.remove(existing.id)
        }
        modules = newModules
    }

    /// Synchronise active modules against the union of `host:*` query slugs
    /// referenced by currently active/visible CMS pages.
    public func syncActiveModules(
        forHostQueries queries: Set<String>,
        runtime: CmsRuntime,
        controller: CmsAppController,
        chrome: CmsShellChrome
    ) {
        var desired = Set<String>()
        for module in modules {
            let matches = module.queryPrefixes.contains { prefix in
                if prefix == "*" { return true }
                return queries.contains { $0 == prefix || $0.hasPrefix(prefix) }
            }
            if matches { desired.insert(module.id) }
        }

        // Deactivate modules no longer needed first.
        for module in modules where activeModuleIDs.contains(module.id) && !desired.contains(module.id) {
            module.deactivate()
            activeModuleIDs.remove(module.id)
        }
        // Activate newly needed modules.
        for module in modules where desired.contains(module.id) && !activeModuleIDs.contains(module.id) {
            activeModuleIDs.insert(module.id)
            module.activate(runtime: runtime, controller: controller, chrome: chrome)
        }
    }

    public func deactivateAll() {
        for module in modules where activeModuleIDs.contains(module.id) {
            module.deactivate()
        }
        activeModuleIDs.removeAll()
    }

    /// Dispatch a CMS `hostAction` to the first matching module.
    @discardableResult
    public func handleAction(
        _ name: String,
        params: [String: CmsJSON],
        runtime: CmsRuntime,
        controller: CmsAppController,
        chrome: CmsShellChrome
    ) -> Bool {
        // First pass: modules with an explicit matching action prefix.
        for module in modules {
            let explicit = module.actionPrefixes.contains { prefix in
                prefix != "*" && (name == prefix || name.hasPrefix(prefix))
            }
            if explicit, module.handleAction(name, params: params, runtime: runtime, controller: controller, chrome: chrome) {
                return true
            }
        }
        // Second pass: wildcard action modules (`"*"`).
        for module in modules where module.actionPrefixes.contains("*") {
            if module.handleAction(name, params: params, runtime: runtime, controller: controller, chrome: chrome) {
                return true
            }
        }
        return false
    }

    /// Pull-to-refresh hook: refreshes all currently active modules.
    public func refreshActive(runtime: CmsRuntime) async {
        for module in modules where activeModuleIDs.contains(module.id) {
            await module.refresh(runtime: runtime)
        }
    }

    /// Extract every `host:*` query slug referenced anywhere in a CMS page's
    /// block tree (props and bindings).
    public static func collectHostQueries(in page: CmsPage) -> Set<String> {
        guard let blocks = page.blocks?.allBlocks() else { return [] }
        var found = Set<String>()
        func scanJSON(_ json: CmsJSON) {
            switch json {
            case .string(let s):
                if s.hasPrefix("host:") { found.insert(s) }
            case .array(let arr):
                for item in arr { scanJSON(item) }
            case .object(let dict):
                for (_, value) in dict { scanJSON(value) }
            default:
                break
            }
        }
        for block in blocks {
            for (_, value) in block.props {
                scanJSON(value)
            }
            if let bindings = block.bindings {
                for (_, binding) in bindings {
                    if binding.querySlug.hasPrefix("host:") {
                        found.insert(binding.querySlug)
                    }
                }
            }
        }
        return found
    }
}

// MARK: - User-customisable tab overflow & reorder engine

/// Destination target of a shell tab: a CMS page slug or a native host screen route.
public enum CmsAppTabTarget: Hashable, Sendable {
    case page(String)
    case host(String)

    public var tabID: String {
        switch self {
        case .page(let slug): return "page:\(slug)"
        case .host(let route): return "host:\(route)"
        }
    }
}

/// Per-site custom tab order persisted in `UserDefaults`.
public struct CmsAppTabOrderStore {
    public let key: String
    public var defaults: UserDefaults

    public init(cmsId: String, defaults: UserDefaults = .standard) {
        self.key = "io.ripul.cms.app.tabOrder.\(cmsId)"
        self.defaults = defaults
    }

    public var storedOrder: [String] {
        get { defaults.stringArray(forKey: key) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: key) }
    }

    public func reset() {
        defaults.removeObject(forKey: key)
    }
}

/// Pure, unit-tested tab bar overflow, recent-slot, grouping, and custom-order
/// layout engine for flagship CMS app shells (generalised from `WorkspaceTabLayout`).
public struct CmsAppTabLayout: Equatable {
    public struct Item: Identifiable, Equatable {
        public let id: String
        public let target: CmsAppTabTarget
        public var title: String
        public var systemImage: String
        public var badge: String?
        /// Optional logical group name (e.g. `"machine"`). Grouped items stay
        /// in their own section in More/Sidebar rather than joining the user's
        /// reorderable primary bar pool.
        public var group: String?
        public var isEnabled: Bool
        public var accessibilityIdentifier: String

        public init(
            id: String,
            target: CmsAppTabTarget,
            title: String,
            systemImage: String,
            badge: String? = nil,
            group: String? = nil,
            isEnabled: Bool = true,
            accessibilityIdentifier: String? = nil
        ) {
            self.id = id
            self.target = target
            self.title = title
            self.systemImage = systemImage
            self.badge = badge
            self.group = group
            self.isEnabled = isEnabled
            if let accessibilityIdentifier {
                self.accessibilityIdentifier = accessibilityIdentifier
            } else {
                switch target {
                case .page(let slug): self.accessibilityIdentifier = "tabbar.\(slug)"
                case .host(let route): self.accessibilityIdentifier = "tabbar.\(route)"
                }
            }
        }
    }

    public struct GroupSection: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let items: [Item]
    }

    /// Ungrouped destinations in effective order (custom order folded over CMS default order).
    public var configurableItems: [Item]
    /// Grouped destinations (e.g. `"machine"`), preserving first-seen group order.
    public var groupedSections: [GroupSection]
    /// Total slots on the compact bar, More included (5 on standard phones, 6 on 430pt+).
    public var barSlots: Int
    /// Last destination opened from More; fills the pre-More recent slot on 6-slot bars.
    public var recentID: String?

    public init(
        items: [Item],
        customOrder: [String] = [],
        barSlots: Int = 5,
        recentID: String? = nil
    ) {
        let ungrouped = items.filter { ($0.group ?? "").isEmpty }
        self.configurableItems = Self.ordered(available: ungrouped, customOrder: customOrder)

        var groupOrder: [String] = []
        var byGroup: [String: [Item]] = [:]
        for item in items {
            guard let raw = item.group?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            if byGroup[raw] == nil { groupOrder.append(raw) }
            byGroup[raw, default: []].append(item)
        }
        self.groupedSections = groupOrder.map { key in
            GroupSection(
                id: key,
                title: key.prefix(1).uppercased() + key.dropFirst(),
                items: byGroup[key] ?? []
            )
        }
        self.barSlots = max(3, barSlots)
        self.recentID = recentID
    }

    /// Six labels fit from 430pt wide up (Plus / Pro Max / landscape); narrower keeps 5.
    public static func barSlots(windowWidth: CGFloat) -> Int {
        windowWidth >= 430 ? 6 : 5
    }

    /// Fold a user's persisted tab order over the CMS-authored available pool:
    /// - Items removed by the CMS or hidden by visibility/role are dropped cleanly.
    /// - Newly added CMS items join the end (More) rather than displacing tabs the
    ///   user deliberately pinned to the bar.
    /// - An empty `customOrder` yields the CMS-authored default order verbatim.
    public static func ordered(available: [Item], customOrder: [String]) -> [Item] {
        guard !customOrder.isEmpty else { return available }
        let byID = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var result: [Item] = []
        for id in customOrder {
            if let item = byID[id], seen.insert(id).inserted {
                result.append(item)
            }
        }
        for item in available where seen.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }

    public var allGroupedItems: [Item] {
        groupedSections.flatMap(\.items)
    }

    public var allItems: [Item] {
        configurableItems + allGroupedItems
    }

    /// True when the bar needs a trailing More slot.
    public var showsOverflow: Bool {
        !groupedSections.isEmpty || configurableItems.count > barSlots
    }

    /// A 6+ slot bar with overflow reserves the slot right before More for the
    /// destination last picked from More.
    public var hasRecentSlot: Bool {
        showsOverflow && barSlots >= 6
    }

    /// Destinations pinned directly to the bar regardless of recent More picks.
    public var fixedItems: [Item] {
        let count = showsOverflow ? max(1, barSlots - (hasRecentSlot ? 2 : 1)) : barSlots
        return Array(configurableItems.prefix(count))
    }

    /// Occupant of the dynamic pre-More slot on 6+ slot bars.
    public var recentItem: Item? {
        guard hasRecentSlot else { return nil }
        let fixed = fixedItems
        let fixedIDs = Set(fixed.map(\.id))
        if let recentID, !fixedIDs.contains(recentID),
           let match = allItems.first(where: { $0.id == recentID }) {
            return match
        }
        return configurableItems.dropFirst(fixed.count).first ?? allGroupedItems.first
    }

    /// The exact items placed on the bottom bar (excluding the More button itself).
    public var barItems: [Item] {
        fixedItems + (recentItem.map { [$0] } ?? [])
    }

    /// Configurable items shown in the More sheet (never duplicating `barItems`).
    public var overflowItems: [Item] {
        let onBar = Set(barItems.map(\.id))
        return configurableItems.filter { !onBar.contains($0.id) }
    }

    /// Grouped sections filtered to exclude anything currently shown in the recent bar slot.
    public var groupedOverflowSections: [GroupSection] {
        let onBar = Set(barItems.map(\.id))
        return groupedSections.compactMap { section in
            let remaining = section.items.filter { !onBar.contains($0.id) }
            guard !remaining.isEmpty else { return nil }
            return GroupSection(id: section.id, title: section.title, items: remaining)
        }
    }

    /// Dynamic layout for vertical side rails (e.g. iPhone Duo / compact landscape rail).
    public func dynamicRail(
        capacity: Int,
        currentID: String?
    ) -> (bar: [Item], overflow: [Item], groupedOverflow: [GroupSection], needsMore: Bool) {
        let all = allItems
        let clamped = max(3, capacity)
        guard all.count > clamped else {
            return (all, [], [], false)
        }
        var bar = Array(all.prefix(clamped - 2))
        let rest = all.dropFirst(bar.count)
        if let slot = rest.first(where: { $0.id == currentID })
            ?? rest.first(where: { $0.id == recentID })
            ?? rest.first {
            bar.append(slot)
        }
        let onBar = Set(bar.map(\.id))
        let overflow = configurableItems.filter { !onBar.contains($0.id) }
        let grouped = groupedSections.compactMap { section -> GroupSection? in
            let remaining = section.items.filter { !onBar.contains($0.id) }
            return remaining.isEmpty ? nil : GroupSection(id: section.id, title: section.title, items: remaining)
        }
        return (bar, overflow, grouped, true)
    }

    /// Default `host:shell_more_rows` rows when a CMS shell renders a generic
    /// `morePageSlug` without a custom host module overriding it.
    public func defaultMoreRows(selectedID: String?) -> [[String: CmsJSON]] {
        var rows: [[String: CmsJSON]] = []
        func makeRow(_ item: Item, sectionTitle: String) -> [String: CmsJSON] {
            var dict: [String: CmsJSON] = [
                "id": .string(item.id),
                "title": .string(item.title),
                "icon": .string(item.systemImage),
                "section": .string(sectionTitle),
                "is_selected": .bool(item.id == selectedID),
                "is_enabled": .bool(item.isEnabled),
            ]
            if let badge = item.badge, !badge.isEmpty {
                dict["badge"] = .string(badge)
            }
            switch item.target {
            case .page(let slug): dict["page_slug"] = .string(slug)
            case .host(let route): dict["host_route"] = .string(route)
            }
            return dict
        }
        for item in overflowItems {
            rows.append(makeRow(item, sectionTitle: "More"))
        }
        for section in groupedOverflowSections {
            for item in section.items {
                rows.append(makeRow(item, sectionTitle: section.title))
            }
        }
        return rows
    }
}

// MARK: - Custom shell container adapter

/// Context handed to an optional `customShellContainer` builder on `CmsAppView`,
/// allowing flagship apps (such as Ripul's custom floating tab bar and Duo rail)
/// to supply platform chrome while `CmsAppView` owns CMS loading, offline boot,
/// routing, host modules, drawer/More sheets, and hidden-tab performance holds.
@MainActor
public struct CmsCustomShellContext {
    public let tabs: [CmsAppTabLayout.Item]
    public let layout: CmsAppTabLayout
    public let selectedTabID: Binding<String>
    public let controller: CmsAppController
    public let chrome: CmsShellChrome
    public let runtime: CmsRuntime
    public let renderTabContent: @MainActor (String) -> AnyView
    /// Render any routable CMS page slug dynamically inside a `NavigationStack`
    /// (e.g. a newly authored CMS page opened via `CmsAppController` without
    /// hardcoding a Swift tab enum case).
    public let renderPage: @MainActor (String, [String: String]) -> AnyView

    public init(
        tabs: [CmsAppTabLayout.Item],
        layout: CmsAppTabLayout,
        selectedTabID: Binding<String>,
        controller: CmsAppController,
        chrome: CmsShellChrome,
        runtime: CmsRuntime,
        renderTabContent: @escaping @MainActor (String) -> AnyView,
        renderPage: @escaping @MainActor (String, [String: String]) -> AnyView = { _, _ in AnyView(EmptyView()) }
    ) {
        self.tabs = tabs
        self.layout = layout
        self.selectedTabID = selectedTabID
        self.controller = controller
        self.chrome = chrome
        self.runtime = runtime
        self.renderTabContent = renderTabContent
        self.renderPage = renderPage
    }
}

// MARK: - Cold-boot shell layout resolver

/// Synchronously resolves a `CmsAppTabLayout` from the on-disk snapshot cache
/// or a bundled snapshot so host shells that read tab metadata before their
/// first `CmsAppView` layout pass have frame-0 CMS tab order, labels, icons,
/// and groups with zero spinner or jump.
public enum CmsAppShellSnapshotResolver {
    public nonisolated static func resolveColdBootLayout(
        cmsId: String,
        visitorSiteKey: String?,
        bundledSnapshot: Data?,
        registeredHostRoutes: Set<String>,
        hostDefaults: [String: (title: String, systemImage: String)] = [:],
        membership: CmsPortalMembership? = nil,
        canDesign: Bool = false,
        hasAccount: Bool = true,
        barSlots: Int = 5,
        snapshotStore: CmsSiteSnapshotStore = .shared
    ) -> CmsAppTabLayout? {
        let siteKeyCachedConfig: String? = {
            guard let key = visitorSiteKey, let baseURL = URL(string: RipulDomain.demoURL) else { return nil }
            return SiteKeyValidator.cachedResult(siteKey: key, baseURL: baseURL)?.result.configJSON
        }()
        guard let snapshot = snapshotStore.resolveColdBootSnapshot(
            cmsId: cmsId,
            visitorSiteKey: visitorSiteKey,
            bundledSnapshot: bundledSnapshot,
            siteKeyCachedConfigJSON: siteKeyCachedConfig
        ) else { return nil }

        let activeDesign = CmsPortalDesigns.chosen(cmsId: cmsId, designs: snapshot.portalConfig?.designs ?? [])
        let designed = CmsPortalDesigns.apply(
            pages: snapshot.pages,
            shellPageId: snapshot.shellPageId,
            landingPageId: snapshot.landingPageId,
            design: activeDesign
        )
        let shell = designed.shellPageId.flatMap { id in designed.pages.first { $0.id == id } }
        guard let tabBar = CmsTabBarConfig.find(shell: shell) else { return nil }

        let visiblePages = visitorSiteKey == nil
            ? designed.pages
            : designed.pages.filter { CmsPageVisibility.canView($0, membership: membership) }
        let openableSlugs = Set(visiblePages.map(\.slug))
        let resolved = tabBar.visibleShellTabs(
            openableSlugs: openableSlugs,
            registeredHostRoutes: registeredHostRoutes,
            hostDefaults: hostDefaults,
            membership: membership,
            canDesign: canDesign,
            hasAccount: hasAccount
        )
        guard !resolved.isEmpty else { return nil }
        let items = resolved.map { tab in
            CmsAppTabLayout.Item(
                id: tab.id,
                target: tab.target,
                title: tab.title,
                systemImage: tab.systemImage,
                badge: nil,
                group: tab.item.group,
                isEnabled: true,
                accessibilityIdentifier: tab.accessibilityIdentifier
            )
        }
        return CmsAppTabLayout(items: items, customOrder: [], barSlots: barSlots, recentID: nil)
    }
}
