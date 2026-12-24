import Foundation

/// The `tabBar` nav block (TabBarBlock on the web), placed on the site's
/// shell page. `CmsAppView` draws it as the system's own tab bar; the
/// in-page renderer (`CmsPageView`) draws nothing for it. The shape both
/// renderers build to is in `docs/plans/cms-app-tab-bar.md`, "The agreed
/// shape"; the iPhone side is described in `docs/cms-app-view.md`.
struct CmsTabBarConfig {
    /// The tabs as authored (decoded with the shared nav item model). Only the
    /// tab fields are read: label, icon, targetPageSlug, targetViewRef, badge,
    /// badgeTone, visibility, requiredRoles, platforms.
    var items: [CmsNavItem]
    /// One block shown just above the bar (`{ type, props }`).
    var accessory: CmsBlock?
    /// iOS 26: the bar shrinks while scrolling down. Default true.
    var minimizeOnScroll: Bool
    /// Hide the bottom bar on a site's pushed pages and forms, keeping its root tabs.
    var hideOnPush = false
    /// A branded slot with an action or its own page (CmsTabBarFeature.swift).
    var featureButton: CmsTabBarFeature?
    /// Blocks in the navigation bar of every tab's first page, at the trailing
    /// end (`toolbar`: nav items each with an embedded `block`, such as the bell
    /// and the account avatar a website keeps at the right of its top bar).
    var toolbar: [CmsNavItem]
    /// Optional CMS page slug rendered as the native app's More overflow sheet.
    var morePageSlug: String?
    /// Optional CMS page slug rendered inside the native app's slide-over drawer.
    var drawerPageSlug: String?
    /// True for flagship shells with >5 destinations routed through an overflow More sheet.
    var allowOverflow: Bool

    static let blockType = "tabBar"

    init(
        items: [CmsNavItem],
        accessory: CmsBlock? = nil,
        minimizeOnScroll: Bool = true,
        featureButton: CmsTabBarFeature? = nil,
        toolbar: [CmsNavItem] = [],
        morePageSlug: String? = nil,
        drawerPageSlug: String? = nil,
        allowOverflow: Bool = false
    ) {
        self.items = items
        self.accessory = accessory
        self.minimizeOnScroll = minimizeOnScroll
        self.featureButton = featureButton
        self.toolbar = toolbar
        self.morePageSlug = morePageSlug
        self.drawerPageSlug = drawerPageSlug
        self.allowOverflow = allowOverflow
    }

    /// Decode a `tabBar` block's raw props. Every prop is optional.
    init(block: CmsBlock) {
        self.init(
            items: CmsNavItem.decodeList(block.props["items"]),
            accessory: CmsNavItem.embedBlock(block.props["accessory"], id: "tabBar.accessory"),
            minimizeOnScroll: block.props.bool("minimizeOnScroll") ?? true,
            featureButton: CmsTabBarFeature(block.props["featureButton"]).flatMap { $0.showsNatively ? $0 : nil },
            toolbar: CmsNavItem.decodeList(block.props["toolbar"]),
            morePageSlug: block.props.string("morePageSlug").flatMap { $0.isEmpty ? nil : $0 },
            drawerPageSlug: block.props.string("drawerPageSlug").flatMap { $0.isEmpty ? nil : $0 },
            allowOverflow: block.props.bool("allowOverflow") ?? false
        )
        hideOnPush = block.props.bool("hideOnPush") ?? false
    }

    /// The toolbar's blocks this visitor gets, in authored order: an item with an
    /// embedded block that the person may see (`canViewNavItem`) and whose
    /// `platforms` include `native`. Anything else a nav item carries is ignored.
    func visibleToolbar(membership: CmsPortalMembership?, canDesign: Bool) -> [CmsBlock] {
        toolbar.enumerated().compactMap { index, item in
            guard item.showsNatively, item.canView(membership: membership, canDesign: canDesign),
                  var block = item.embed else { return nil }
            // Each its own identity, so two of one type are two items.
            block.id = "tabBar.toolbar.\(index)"
            return block
        }
    }

    /// The site's tab bar: the first `tabBar` block on the shell page, searched
    /// through its whole block tree. nil when there is no shell or no tab bar
    /// on it (`check_site` warns about one placed elsewhere; neither renderer
    /// reads it there).
    static func find(shell: CmsPage?) -> CmsTabBarConfig? {
        guard let block = shell?.blocks?.allBlocks().first(where: { $0.type == blockType }) else { return nil }
        return CmsTabBarConfig(block: block)
    }

    /// The tabs this visitor gets, in authored order: an item is kept when the
    /// person may see it (`canViewNavItem`) and its page is one they can open
    /// (`openableSlugs`, already filtered by page visibility). Fields a tab
    /// does not use (children, url, an action, an embedded block, iconOnly,
    /// the divider flag) are ignored, never acted on. An item whose `platforms`
    /// leaves out `native` is skipped (tab ids are by page, so the order and
    /// the remembered tab hold around it). Headings are dropped,
    /// and so is a slot item (`slotId`, which `CmsNavItem.decode` already
    /// leaves out), as on the web. A second tab for the same page is dropped,
    /// since a page is the first page of one tab only.
    func visibleTabs(
        openableSlugs: Set<String>,
        membership: CmsPortalMembership?,
        canDesign: Bool
    ) -> [CmsAppSiteTab] {
        var seen = Set<String>()
        return items.compactMap { item in
            guard !item.heading, item.showsNatively,
                  item.canView(membership: membership, canDesign: canDesign),
                  let slug = item.targetPageSlug, openableSlugs.contains(slug),
                  seen.insert(slug).inserted else { return nil }
            return CmsAppSiteTab(item: item, pageSlug: slug)
        }
    }

    /// Full v2 shell tab resolution: preserves exact CMS-authored interleaved
    /// order across CMS `targetPageSlug` tabs AND registered native `hostRoute`
    /// tabs, applying visibility, `platforms`, `requiresAccount`, and deduplication.
    func visibleShellTabs(
        openableSlugs: Set<String>,
        registeredHostRoutes: Set<String>,
        hostDefaults: [String: (title: String, systemImage: String)] = [:],
        membership: CmsPortalMembership?,
        canDesign: Bool,
        hasAccount: Bool = true
    ) -> [CmsAppResolvedTab] {
        var seen = Set<CmsAppTabTarget>()
        return items.compactMap { item in
            guard !item.heading, item.showsNatively,
                  item.canView(membership: membership, canDesign: canDesign) else { return nil }
            if item.requiresAccount && !hasAccount && !canDesign { return nil }

            let target: CmsAppTabTarget
            let fallbackTitle: String
            let fallbackSymbol: String
            if let slug = item.targetPageSlug, openableSlugs.contains(slug) {
                target = .page(slug)
                fallbackTitle = slug
                fallbackSymbol = "doc.text"
            } else if let route = item.hostRoute, registeredHostRoutes.contains(route) {
                target = .host(route)
                let defaults = hostDefaults[route]
                fallbackTitle = (defaults?.title.isEmpty == false ? defaults?.title : nil) ?? route
                fallbackSymbol = (defaults?.systemImage.isEmpty == false ? defaults?.systemImage : nil) ?? "square.grid.2x2"
            } else {
                return nil
            }
            guard seen.insert(target).inserted else { return nil }
            let title = item.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackTitle : item.label
            let symbol = CmsNavIcon.symbol(for: item.icon) ?? fallbackSymbol
            return CmsAppResolvedTab(
                item: item,
                target: target,
                title: title,
                systemImage: symbol
            )
        }
    }
}

/// A resolved shell tab in CMS-authored order: either a CMS page or a native host screen.
struct CmsAppResolvedTab: Identifiable {
    let item: CmsNavItem
    let target: CmsAppTabTarget
    let title: String
    let systemImage: String

    var id: String { target.tabID }
    var pageSlug: String? {
        if case .page(let slug) = target { return slug }
        return nil
    }
    var hostRoute: String? {
        if case .host(let route) = target { return route }
        return nil
    }
    var accessibilityIdentifier: String {
        switch target {
        case .page(let slug): return "tabbar.\(slug)"
        case .host(let route): return "tabbar.\(route)"
        }
    }
}

/// One of the site's tabs, resolved for this visitor.
struct CmsAppSiteTab: Identifiable {
    let item: CmsNavItem
    /// The tab's first page.
    let pageSlug: String

    var id: String { CmsAppTabID.site(pageSlug) }
    var title: String { item.label.isEmpty ? pageSlug : item.label }
    var systemImage: String { CmsNavIcon.symbol(for: item.icon) ?? "doc.text" }
    /// `tabbar.<page slug>`, for UI tests.
    var accessibilityIdentifier: String { "tabbar.\(pageSlug)" }
}

/// Resolve the slot once for both UIKit and navigation. A page can belong to
/// only one stack, including when it also appears in the ordinary items.
struct CmsAppTabRoots {
    let ordinary: [CmsAppSiteTab]
    let featureSlug: String?

    init(bar: CmsTabBarConfig?, openableSlugs: Set<String>, membership: CmsPortalMembership?, canDesign: Bool) {
        let target = bar?.featureButton?.targetPageSlug.flatMap { openableSlugs.contains($0) ? $0 : nil }
        featureSlug = target
        let visible = bar?.visibleTabs(openableSlugs: openableSlugs, membership: membership, canDesign: canDesign) ?? []
        ordinary = visible.filter { $0.pageSlug != target }
    }

    var isEmpty: Bool { ordinary.isEmpty && featureSlug == nil }

    var pages: [(id: String, rootSlug: String)] {
        var result = ordinary.map { (id: $0.id, rootSlug: $0.pageSlug) }
        if let featureSlug { result.append((CmsAppTabID.feature, featureSlug)) }
        return result
    }

    func selectableIDs(_ ids: [String]) -> [String] {
        featureSlug == nil ? ids.filter { $0 != CmsAppTabID.feature } : ids
    }

    func remembered(_ id: String, shownHostTabIDs: [String]) -> String {
        let mapped = CmsAppLayout.rememberedTab(id, shownHostTabIDs: shownHostTabIDs, sitePageSlugs: pages.map(\.rootSlug))
        if let featureSlug, mapped == CmsAppTabID.site(featureSlug) { return CmsAppTabID.feature }
        return mapped
    }
}

/// Tab selection values. A site tab and a host tab can never collide.
enum CmsAppTabID {
    static func site(_ pageSlug: String) -> String { "page:\(pageSlug)" }
    static func host(_ id: String) -> String { "host:\(id)" }
    /// The tab standing in for the site's while it isn't loaded.
    static let status = "status"
    /// Stable across label, icon and hold-action changes.
    static let feature = "feature"
}

/// What `CmsAppView` draws while the site isn't loaded (loading, a failed
/// load, no access).
enum CmsAppLayout: Equatable {
    /// The status view alone (no host tabs to keep).
    case statusOnly
    /// The system tab bar: a status tab beside the host's own tabs, so an
    /// Account or Settings screen stays reachable.
    case statusBesideHostTabs

    static func whileNotLoaded(hostTabCount: Int) -> CmsAppLayout {
        hostTabCount > 0 ? .statusBesideHostTabs : .statusOnly
    }

    /// The host tabs drawn beside the site's: a host tab gives way to a site tab whose
    /// page has its id, so a site can take over a screen the app drew until then (WAC
    /// Next's Account) by configuration alone. While the site isn't loaded every host
    /// tab stays.
    static func shownHostTabIDs(_ hostTabIDs: [String], sitePageSlugs: [String]) -> [String] {
        let site = Set(sitePageSlugs)
        return hostTabIDs.filter { !site.contains($0) }
    }

    /// The remembered tab, carried over when a host tab has given way: the site tab
    /// of the same id takes its place.
    static func rememberedTab(_ stored: String, shownHostTabIDs: [String], sitePageSlugs: [String]) -> String {
        let prefix = CmsAppTabID.host("")
        guard stored.hasPrefix(prefix) else { return stored }
        let id = String(stored.dropFirst(prefix.count))
        if !shownHostTabIDs.contains(id), sitePageSlugs.contains(id) { return CmsAppTabID.site(id) }
        return stored
    }
}

/// A destination pushed onto a tab's shared `NavigationStack`: a CMS page, a
/// registered native `CmsHostScreen` (`hostRoute`), or a record form page (`formID`).
struct CmsAppRoute: Hashable, Identifiable {
    let pageSlug: String
    /// Registered native host screen route id when pushing a `CmsHostScreen`.
    var hostRoute: String? = nil
    /// Optional string parameters handed to pushed CMS pages or native host screens.
    var params: [String: String] = [:]
    /// A record form opened as a page (`CmsRuntime.formPages`), not a site page.
    var formID: UUID? = nil

    var id: String {
        let paramPart = params.isEmpty ? "" : params.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return "\(pageSlug)|\(hostRoute ?? "")|\(formID?.uuidString ?? "")|\(paramPart)"
    }

    init(pageSlug: String, params: [String: String] = [:], formID: UUID? = nil) {
        self.pageSlug = pageSlug
        self.hostRoute = nil
        self.params = params
        self.formID = formID
    }

    init(hostRoute: String, params: [String: String] = [:]) {
        self.pageSlug = ""
        self.hostRoute = hostRoute
        self.params = params
        self.formID = nil
    }

    var isPageRoute: Bool { formID == nil && hostRoute == nil && !pageSlug.isEmpty }

    func keepsTabBar(_ page: CmsPage?) -> Bool {
        formID == nil && page?.slug == pageSlug && page?.keepTabBarVisible == true
    }

    /// A review page can revisit an earlier step in its own stack. Stop at
    /// the nearest occurrence and never discard a record form to get there.
    static func returning(to slug: String, in path: [Self]) -> [Self]? {
        guard !slug.isEmpty, let index = path.lastIndex(where: { $0.formID == nil && $0.pageSlug == slug }),
              !path[index...].contains(where: { $0.formID != nil }) else { return nil }
        return Array(path[...index])
    }

    /// The stack without its top page, when that is `slug`.
    static func leaving(_ slug: String, in path: [Self]) -> [Self]? {
        guard let top = path.last, top.isPageRoute, top.pageSlug == slug else { return nil }
        return Array(path.dropLast())
    }

    /// Return nil for a different stack or a form that has already gone away.
    /// Only the exact page immediately underneath a saved form can be skipped.
    static func closingForm(_ id: UUID, in path: [Self], dismissingParent slug: String?) -> [Self]? {
        guard let index = path.firstIndex(where: { $0.formID == id }) else { return nil }
        let parents = path.prefix(index)
        if let slug, !slug.isEmpty, parents.last?.formID == nil, parents.last?.pageSlug == slug {
            return Array(parents.dropLast())
        }
        return Array(parents)
    }
}

/// The tabs' selection and stacks, kept apart from SwiftUI so the routing and
/// re-tap rules can be tested. Host tabs' stacks are the host's own
/// (`NavigationPath`), unless listed in `stackManagedTabIDs` (a `CmsHostScreen`
/// whose `managesOwnNavigationBar` is false).
struct CmsAppNavigationState: Equatable {
    /// Tab ids in bar order (host tabs included).
    var tabIDs: [String]
    /// First page of each site tab, by tab id.
    var rootSlugs: [String: String]
    /// First native host route of each CMS-authored `hostRoute` tab, by tab id.
    var hostRootRoutes: [String: String] = [:]
    /// Tabs whose `NavigationStack` is managed by `CmsAppView` (all site tabs,
    /// plus `CmsHostScreen` tabs with `managesOwnNavigationBar == false`).
    var stackManagedTabIDs: Set<String> = []
    var selected: String
    /// Destinations pushed onto each stack-managed tab, below its root.
    var paths: [String: [CmsAppRoute]] = [:]

    init(
        siteTabs: [(id: String, rootSlug: String)],
        hostTabs: [(id: String, hostRoute: String, stackManaged: Bool)] = [],
        tabIDs: [String],
        selected: String? = nil
    ) {
        self.tabIDs = tabIDs
        self.rootSlugs = Dictionary(siteTabs.map { ($0.id, $0.rootSlug) }, uniquingKeysWith: { first, _ in first })
        self.hostRootRoutes = Dictionary(hostTabs.map { ($0.id, $0.hostRoute) }, uniquingKeysWith: { first, _ in first })
        var managed = Set(siteTabs.map(\.id))
        for tab in hostTabs where tab.stackManaged { managed.insert(tab.id) }
        self.stackManagedTabIDs = managed
        let restored = selected.flatMap { tabIDs.contains($0) ? $0 : nil }
        self.selected = restored ?? tabIDs.first ?? ""
    }

    enum OpenOutcome: Equatable {
        /// The page or host route is a tab's root: that tab is selected and popped to root.
        case selectedTab(String)
        /// The destination was pushed onto this tab's stack.
        case pushed(tab: String)
        /// Already on screen; nothing changed.
        case unchanged
        /// No such page/route for this visitor (a dead link, as on the web).
        case ignored
    }

    private func targetStackTab() -> String? {
        if stackManagedTabIDs.contains(selected) { return selected }
        if let firstManaged = tabIDs.first(where: { stackManagedTabIDs.contains($0) }) { return firstManaged }
        return nil
    }

    /// Open a page, from a link inside a page or from the host.
    ///
    /// 1. The first page of a tab: select that tab and pop it to that page.
    /// 2. Any other page the visitor can open: push it onto the selected tab
    ///    (or the first stack-managed tab when the selected tab owns its own stack).
    /// 3. Opening the page already on top of the stack does nothing.
    ///
    /// A page with a section shell of its own (`sectionShell`, CmsAppSection)
    /// pushes that section's list first, unless the stack is already in it.
    @discardableResult
    mutating func open(
        pageSlug: String,
        params: [String: String] = [:],
        openableSlugs: Set<String>,
        sectionShell: String? = nil
    ) -> OpenOutcome {
        // Visibility may have changed before the tab bar rebuilt its roots.
        guard openableSlugs.contains(pageSlug) else { return .ignored }
        if let tab = tabIDs.first(where: { rootSlugs[$0] == pageSlug }) {
            if selected == tab && (paths[tab] ?? []).isEmpty { return .unchanged }
            selected = tab
            paths[tab] = []
            return .selectedTab(tab)
        }
        guard let target = targetStackTab() else { return .ignored }
        if selected == target,
           let top = paths[target]?.last,
           top.isPageRoute, top.pageSlug == pageSlug, top.params == params {
            return .unchanged
        }
        selected = target
        if let sectionShell, openableSlugs.contains(sectionShell),
           !(paths[target] ?? []).contains(where: { $0.isPageRoute && $0.pageSlug == sectionShell }) {
            paths[target, default: []].append(CmsAppRoute(pageSlug: sectionShell))
        }
        paths[target, default: []].append(CmsAppRoute(pageSlug: pageSlug, params: params))
        return .pushed(tab: target)
    }

    /// Explicitly push a CMS page onto the active stack-managed tab (even if it is
    /// also another tab's root).
    @discardableResult
    mutating func push(
        pageSlug: String,
        params: [String: String] = [:],
        openableSlugs: Set<String>
    ) -> OpenOutcome {
        guard openableSlugs.contains(pageSlug), let target = targetStackTab() else { return .ignored }
        if selected == target,
           let top = paths[target]?.last,
           top.isPageRoute, top.pageSlug == pageSlug, top.params == params {
            return .unchanged
        }
        selected = target
        paths[target, default: []].append(CmsAppRoute(pageSlug: pageSlug, params: params))
        return .pushed(tab: target)
    }

    /// Open a registered native `CmsHostScreen`: selects its root tab if present,
    /// otherwise pushes it onto the active stack-managed tab.
    @discardableResult
    mutating func open(
        hostRoute: String,
        params: [String: String] = [:],
        registeredHostRoutes: Set<String>
    ) -> OpenOutcome {
        if let tab = tabIDs.first(where: { hostRootRoutes[$0] == hostRoute }) {
            if selected == tab && (paths[tab] ?? []).isEmpty { return .unchanged }
            selected = tab
            paths[tab] = []
            return .selectedTab(tab)
        }
        return push(hostRoute: hostRoute, params: params, registeredHostRoutes: registeredHostRoutes)
    }

    /// Explicitly push a registered native `CmsHostScreen` onto the active stack-managed tab.
    @discardableResult
    mutating func push(
        hostRoute: String,
        params: [String: String] = [:],
        registeredHostRoutes: Set<String>
    ) -> OpenOutcome {
        guard registeredHostRoutes.contains(hostRoute), let target = targetStackTab() else { return .ignored }
        if selected == target,
           let top = paths[target]?.last,
           top.hostRoute == hostRoute, top.params == params {
            return .unchanged
        }
        selected = target
        paths[target, default: []].append(CmsAppRoute(hostRoute: hostRoute, params: params))
        return .pushed(tab: target)
    }

    /// After signing in or out: the tabs this person now has, each keeping its
    /// stack up to the first page they can no longer open (record forms and
    /// registered host routes stay with the page under them). The selection
    /// stays when it still exists.
    func following(
        siteTabs: [(id: String, rootSlug: String)],
        hostTabs: [(id: String, hostRoute: String, stackManaged: Bool)] = [],
        tabIDs: [String],
        openableSlugs: Set<String>
    ) -> CmsAppNavigationState {
        var next = CmsAppNavigationState(siteTabs: siteTabs, hostTabs: hostTabs, tabIDs: tabIDs, selected: selected)
        // A fixed slot ID may now point to a different page. Never carry its
        // previous detail stack over, or leave a newly promoted root pushed.
        let featurePage = next.rootSlugs[CmsAppTabID.feature]
        for (tab, path) in paths where next.stackManagedTabIDs.contains(tab) && next.rootSlugs[tab] == rootSlugs[tab] {
            let cut = path.firstIndex {
                $0.isPageRoute && (!openableSlugs.contains($0.pageSlug) || $0.pageSlug == featurePage)
            }
            next.paths[tab] = cut.map { Array(path.prefix($0)) } ?? path
        }
        return next
    }

    /// The page on top of a site tab's stack.
    func topSlug(of tab: String) -> String? {
        paths[tab]?.last(where: { $0.isPageRoute })?.pageSlug ?? rootSlugs[tab]
    }
}

/// What tapping the tab that is already selected does — UIKit's own rule for
/// a tab bar controller: the first tap pops to the tab's first page, the next
/// one scrolls that page to the top.
enum CmsAppReselect: Equatable {
    case popToRoot
    case scrollToTop

    static func action(stackDepth: Int) -> CmsAppReselect {
        stackDepth > 0 ? .popToRoot : .scrollToTop
    }
}

/// The `UserDefaults` half of the remembered tab, per site; the scene's own
/// `@SceneStorage` under the same key is read first.
struct CmsAppTabMemory {
    let key: String
    var defaults: UserDefaults = .standard

    init(cmsId: String, defaults: UserDefaults = .standard) {
        self.key = "io.ripul.cms.app.tab.\(cmsId)"
        self.defaults = defaults
    }

    var stored: String {
        get { defaults.string(forKey: key) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: key) }
    }
}
