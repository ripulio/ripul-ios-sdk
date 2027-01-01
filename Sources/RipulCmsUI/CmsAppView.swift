#if os(iOS)
import SwiftUI

/// A host may bind one tab to an isolated page session (for example a
/// different account). Keep the site's tab identity, navigation and other
/// tabs. Never share the two pages' query caches or form actions.
struct CmsTabSource: EnvironmentKey {
    static let defaultValue: CmsTabSource? = nil
    let root: String
    let content: AnyView
    let onLeave: () -> Void

    // SwiftUI can report onDisappear while materialising an inactive tab
    // underneath a full-screen cover. Only react to a real change of selection.
    func selectionChanged(from previous: String?, to current: String?, featureSlug: String? = nil) {
        let owner = featureSlug == root ? CmsAppTabID.feature : CmsAppTabID.site(root)
        guard previous == owner, previous != current else { return }
        onLeave()
    }
}

private extension EnvironmentValues {
    var cmsTabSource: CmsTabSource? {
        get { self[CmsTabSource.self] }
        set { self[CmsTabSource.self] = newValue }
    }
}

public extension CmsAppView {
    /// When inactive, the site's normal root page owns this tab.
    func cmsTabSource<Content: View>(for root: String, isActive: Bool,
                                     onLeave: @escaping () -> Void,
                                     @ViewBuilder content: () -> Content) -> some View {
        let source = isActive ? CmsTabSource(root: root, content: AnyView(content()), onLeave: onLeave) : nil
        return environment(\.cmsTabSource, source)
    }
}

/// A tab the host app adds beside the site's own (an Account tab with Sign
/// out: the CMS does not own sign-in). Its content is drawn inside a
/// navigation stack of its own, so it can set a title and push with
/// `NavigationLink(value:)` and `navigationDestination`.
public struct CmsAppHostTab: Identifiable {
    public enum Placement {
        /// Before the site's tabs.
        case leading
        /// After the site's tabs (the usual place for Account or Settings).
        case trailing
    }

    public let id: String
    public let title: String
    public let systemImage: String
    public let badge: String?
    public let placement: Placement
    /// Shown only while the site isn't loaded (loading, failed, no access), never
    /// beside the site's own tabs: a way out (Sign out) when the site can't be
    /// reached, for an app whose site draws its account screen itself.
    public let onlyWhileSiteUnavailable: Bool
    let content: () -> AnyView

    /// - Parameters:
    ///   - id: Stable id. The tab's accessibility identifier is `tabbar.<id>`,
    ///     and `CmsAppController.select(hostTab:)` takes it.
    ///   - title: The tab's label.
    ///   - systemImage: An SF Symbol name.
    ///   - badge: Text for the tab's badge; nil for none.
    ///   - placement: Before or after the site's tabs.
    ///   - onlyWhileSiteUnavailable: Show it only while the site isn't loaded.
    public init<Content: View>(
        id: String,
        title: String,
        systemImage: String,
        badge: String? = nil,
        placement: Placement = .trailing,
        onlyWhileSiteUnavailable: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.badge = badge
        self.placement = placement
        self.onlyWhileSiteUnavailable = onlyWhileSiteUnavailable
        self.content = { AnyView(content()) }
    }
}

extension CmsAppController {
    // MARK: Links that start the app

    /// The same link, for the `.onOpenURL` on the app's first view:
    ///
    ///     .onOpenURL { url in if CmsAppController.open(link: url) { return } … }
    ///
    /// A Home Screen widget, a Live Activity or an address in an email (`CmsSiteLinks`) often starts
    /// the app, before there is a site to open the page in. The link waits for the site to load, or for
    /// the person to sign in, and is forgotten after ten minutes.
    @discardableResult
    public static func open(link url: URL) -> Bool { CmsWidgetLink.open(url) || CmsSiteLinks.open(url) }
}

/// A CMS site as a whole app: the site's `tabBar` block drawn as iOS's own
/// tab bar (or a host-provided custom shell container), one navigation stack
/// per tab, interleaved CMS pages and registered native `CmsHostScreen`s,
/// offline frame-0 snapshot boot, scoped lazy `CmsHostModule`s, live shell
/// chrome (`CmsShellChrome`), CMS drawer/More sheets, and cross-tab overlays.
///
/// A site with no tab bar shows its landing page in one stack, as `CmsPageView`
/// does. Existing callers (wac-next, portals) keep 100% source and behavioral
/// compatibility via defaulted v2 parameters.
///
/// What each iOS convention does and how is in `docs/cms-app-view.md`.
public struct CmsAppView: View {
    public let cmsId: String

    @StateObject private var loader: CmsPageLoader
    @StateObject private var ownedController = CmsAppController()
    @StateObject private var ownedChrome = CmsShellChrome()
    #if os(iOS)
    @State private var topChrome = WindowTopChromeClearance()
    #endif
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private let externalController: CmsAppController?
    private let externalChrome: CmsShellChrome?
    private let hostTabs: [CmsAppHostTab]
    private let hostScreens: [CmsHostScreen]
    private let hostModules: [any CmsHostModule]
    private let hostOverlays: [CmsHostOverlay]
    private let hostActions: [String: @MainActor () -> Void]
    private let hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)?
    private let hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    private let pageScreenOverrides: [String: @MainActor (CmsPageScreenContext) -> AnyView]
    private let initialPageSlug: String?
    private let showsDeveloperTools: Bool
    private let showsShellChat: Bool
    private let statusTabTitle: String
    private let statusTabSystemImage: String
    private let hasAccount: Bool
    private let userRole: String?
    private let places: CmsBlockPlaces?
    private let theme: CmsPortalThemeConfig?
    private let customShellContainer: (@MainActor (CmsCustomShellContext) -> AnyView)?

    /// What a dev build lays over the site (`RipulDevTools`). Nil in every other.
    @Environment(\.cmsSiteOverlay) private var overlay
    /// An editor's phone, when this is on one: light or dark is chosen on it, not on the device.
    @Environment(\.cmsPhoneColorMode) private var phoneColorMode
    @Environment(\.cmsThemePlatform) private var themePlatform
    @StoredDefault private var storedColorMode: String
    private var chosenColorMode: CmsColorMode? { phoneColorMode.map(\.chosen) ?? CmsColorMode(rawValue: storedColorMode) }

    private var activeController: CmsAppController { externalController ?? ownedController }
    private var activeChrome: CmsShellChrome { externalChrome ?? ownedChrome }

    /// - Parameters:
    ///   - cmsId: The CMS definition id.
    ///   - clientConfig: Auth, base URL and the app's `origin`, as for `CmsPageView`.
    ///   - visitorSiteKey: The site key's publishable key (visitor or member
    ///     mode); nil loads as the site's owner.
    ///   - hostTabs: Legacy leading/trailing host tabs (retained for compatibility).
    ///     A host tab gives way to a site tab whose page slug or `hostRoute` is its id.
    ///   - hostActions: Zero-argument host actions for a card's `open: { host: <name> }`.
    ///   - controller: Opens pages, native routes, drawer, or More from outside the view.
    ///   - initialPageSlug: A page to open once the site has loaded, instead of
    ///     the tab chosen last time.
    ///   - showsDeveloperTools: The runtime inspector (and, for a designer, the
    ///     Edit/Preview pill) on every page. Off for apps people use.
    ///   - showsShellChat: The site shell's floating chat ("Ask us") on every tab.
    ///   - statusTabTitle, statusTabSystemImage: Placeholder tab while unavailable.
    ///   - themeSource: `.site` (portal palette) or `.host` (live `RipulTheme`).
    ///   - hostScreens: Registered native SwiftUI screens addressable via CMS
    ///     `hostRoute` tabs, nav items, or `CmsAppController.open(hostRoute:)`.
    ///   - hostModules: Scoped lazy `host:*` dataset & action providers activated
    ///     only while active CMS pages reference their prefixes.
    ///   - hostOverlays: Cross-tab overlays rendered above the shell (e.g. floating chat).
    ///   - hostActionHandler: Parameterised fallback handler for CMS `hostAction`s
    ///     not claimed by a `CmsHostModule` or built-in shell action.
    ///   - hostSlots: Native SwiftUI views for CMS `hostSlot` blocks.
    ///   - bundledSnapshot: Optional binary-bundled JSON snapshot for frame-0 cold
    ///     boot and offline launch (zero loading spinner).
    ///   - enableOfflineSnapshotCache: Persist/read live CMS snapshots on disk so
    ///     subsequent launches boot synchronously on frame 0 and survive offline.
    ///   - shellChrome: Shared live chrome state (badges, tab bar tuck/hide, overlays).
    ///   - hasAccount: False when signed out / standalone (hides `requiresAccount` tabs).
    ///   - feed: The site as someone is editing it, instead of the server's (`CmsSiteFeed`).
    ///   - places: Told where every block is, for an editor to select them on screen.
    ///   - theme: Draw the site in this theme instead of its own, to try it out.
    ///   - customShellContainer: Optional outer chrome adapter (e.g. custom floating
    ///     tab bar or foldable rail) while `CmsAppView` owns loading, routing,
    ///     modules, drawer/More sheets, and hidden-tab performance holds.
    public init(
        cmsId: String,
        clientConfig: CmsClientConfig,
        visitorSiteKey: String? = nil,
        hostTabs: [CmsAppHostTab] = [],
        hostActions: [String: @MainActor () -> Void] = [:],
        controller: CmsAppController? = nil,
        initialPageSlug: String? = nil,
        showsDeveloperTools: Bool = false,
        showsShellChat: Bool = false,
        statusTabTitle: String = "Home",
        statusTabSystemImage: String = "house",
        themeSource: CmsThemeSource = .site,
        hostScreens: [CmsHostScreen] = [],
        hostModules: [any CmsHostModule] = [],
        hostOverlays: [CmsHostOverlay] = [],
        hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)? = nil,
        hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:],
        pageScreenOverrides: [String: @MainActor (CmsPageScreenContext) -> AnyView] = [:],
        bundledSnapshot: Data? = nil,
        enableOfflineSnapshotCache: Bool = false,
        shellChrome: CmsShellChrome? = nil,
        hasAccount: Bool = true,
        feed: CmsSiteFeed? = nil,
        places: CmsBlockPlaces? = nil,
        theme: CmsPortalThemeConfig? = nil,
        customShellContainer: (@MainActor (CmsCustomShellContext) -> AnyView)? = nil
    ) {
        self.statusTabTitle = statusTabTitle
        self.statusTabSystemImage = statusTabSystemImage
        self.cmsId = cmsId
        self.hostTabs = hostTabs
        self.hostScreens = hostScreens
        self.hostModules = hostModules
        self.hostOverlays = hostOverlays
        self.hostActions = hostActions
        self.hostActionHandler = hostActionHandler
        self.hostSlots = hostSlots
        self.pageScreenOverrides = pageScreenOverrides
        self.initialPageSlug = initialPageSlug
        self.showsDeveloperTools = showsDeveloperTools
        self.showsShellChat = showsShellChat
        self.hasAccount = hasAccount
        self.userRole = clientConfig.userRole
        self.places = places
        self.theme = theme
        self.customShellContainer = customShellContainer
        self.externalController = controller
        self.externalChrome = shellChrome
        _storedColorMode = StoredDefault(wrappedValue: "", CmsColorMode.key(cmsId))
        _loader = StateObject(wrappedValue: CmsPageLoader(
            cmsId: cmsId,
            clientConfig: clientConfig,
            visitorSiteKey: visitorSiteKey,
            themeSource: themeSource,
            initialPageSlug: initialPageSlug,
            bundledSnapshot: bundledSnapshot,
            enableOfflineSnapshotCache: enableOfflineSnapshotCache,
            feed: feed
        ))
    }

    private var siteShown: Bool { if case .loaded = loader.state { true } else { false } }

    public var body: some View {
        let controller = activeController
        let chrome = activeChrome
        let places = places ?? overlay?.places
        let hostActions = overlay.map { hostActions.merging($0.actions) { own, _ in own } } ?? hostActions
        Group {
            switch loader.state {
            case _ where loader.update != nil:
                if let update = loader.update { CmsAppUpdateView(update: update, runtime: loader.runtime) }
            case .loaded:
                CmsAppTabsView(
                    cmsId: cmsId,
                    loader: loader,
                    runtime: loader.runtime,
                    controller: controller,
                    chrome: chrome,
                    hostTabs: hostTabs,
                    hostScreens: hostScreens,
                    hostModules: hostModules,
                    hostOverlays: hostOverlays,
                    hostActions: hostActions,
                    hostActionHandler: hostActionHandler,
                    hostSlots: hostSlots,
                    pageScreenOverrides: pageScreenOverrides,
                    initialPageSlug: initialPageSlug,
                    showsDeveloperTools: showsDeveloperTools,
                    showsShellChat: showsShellChat,
                    hasAccount: hasAccount,
                    customShellContainer: customShellContainer
                )
                .environment(\.cmsLoadingView, nil).environment(\.cmsFailureView, nil)
            default:
                switch CmsAppLayout.whileNotLoaded(hostTabCount: hostTabs.count) {
                case .statusOnly:
                    CmsPageLoadStatusView(state: loader.state) { loader.load(pageSlug: nil) }
                case .statusBesideHostTabs:
                    CmsAppStatusTabsView(
                        cmsId: cmsId,
                        state: loader.state,
                        retry: { loader.load(pageSlug: nil) },
                        hostTabs: hostTabs,
                        title: statusTabTitle,
                        systemImage: statusTabSystemImage
                    )
                }
            }
        }
        .preference(key: CmsSiteShownKey.self, value: siteShown)
        #if os(iOS)
        .environment(\.cmsTopChrome, topChrome)
        .background { WindowTopChrome { topChrome = $0 } }
        #endif
        .environment(\.cmsBlockPlaces, places)
        .environment(\.cmsShellChrome, chrome)
        // A site that forces light or dark sets it for the whole app: the
        // status bar, the tab bar and the pages agree.
        .modifier(CmsSiteColorScheme(runtime: loader.runtime, ownsWindow: true))
        .environment(\.calendar, CmsCalendar.current) // its date pickers count as its words do
        .onAppear {
            places?.runtime = loader.runtime
            #if os(iOS)
            loader.runtime.phoneLayer = places?.layer
            #endif
            overlay?.controller = controller
            loader.follow(overlay)
            loader.triedTheme = theme
            loader.preferredFirstPage = initialPageSlug
            loader.runtime.hostActions = hostActions
            loader.runtime.hostSlots = hostSlots
            // The site's account menu offers Sign out when the app handles it.
            if let signOut = hostActions["signOut"] { loader.runtime.onSignOut = signOut }
            loader.updateHostUserRole(userRole, hasAccount: hasAccount)
            loader.runtime.updateEffectiveDark(colorScheme == .dark)
            loader.runtime.updateColorMode(chosenColorMode)
            if overlay == nil { loader.runtime.show(as: themePlatform) }
            loader.load(pageSlug: nil)
        }
        .onChange(of: colorScheme) { newScheme in
            loader.runtime.updateEffectiveDark(newScheme == .dark)
        }
        .onChange(of: chosenColorMode) { _, chosen in loader.runtime.updateColorMode(chosen) }
        .onChange(of: themePlatform) { _, platform in loader.runtime.show(as: platform) }
        .onChange(of: theme) { _, theme in loader.triedTheme = theme }
        .onChange(of: scenePhase) { _, phase in
            // A signed-in session refreshes what it holds itself.
            loader.sceneChanged(phase)
            if phase == .active, let selling = loader.runtime.selling { Task { await selling.catchUp() } }
            // Too old for the site, and the site couldn't be opened either: it may have changed since.
            if phase == .active, loader.update != nil, loader.loadedPage == nil { loader.load(pageSlug: nil) }
            guard phase == .active, loader.runtime.client.launchSession == nil else { return }
            loader.refreshDefinitionIfStale(pageSlug: nil, minInterval: 15)
        }
        .onChange(of: userRole) { _, newRole in
            loader.updateHostUserRole(newRole, hasAccount: hasAccount)
        }
        .onChange(of: hasAccount) { _, signedIn in
            loader.updateHostUserRole(userRole, hasAccount: signedIn)
        }
    }
}

/// Whether the site's own pages are on screen, for what stands around them. Nil where nothing says.
package struct CmsSiteShownKey: PreferenceKey {
    package static let defaultValue: Bool? = nil
    package static func reduce(value: inout Bool?, nextValue: () -> Bool?) { value = nextValue() ?? value }
}

/// While the site isn't loaded (loading, a failed load, no access) and the
/// host has tabs: the system tab bar with one status tab, standing in for the
/// site's tabs, beside the host's own. The host's Account or Settings screen
/// stays reachable when the site refuses the person, as after their session
/// ended elsewhere. A host tab chosen here is the one selected once the site
/// loads; the status tab is never remembered.
private struct CmsAppStatusTabsView: View {
    let state: CmsPageLoader.State
    let retry: () -> Void
    let hostTabs: [CmsAppHostTab]
    let title: String
    let systemImage: String

    @State private var selected: String
    @State private var hostPaths: [String: NavigationPath] = [:]
    @SceneStorage private var sceneTab: String
    private let memory: CmsAppTabMemory

    init(cmsId: String, state: CmsPageLoader.State, retry: @escaping () -> Void,
         hostTabs: [CmsAppHostTab], title: String, systemImage: String) {
        self.state = state
        self.retry = retry
        self.hostTabs = hostTabs
        self.title = title
        self.systemImage = systemImage
        let memory = CmsAppTabMemory(cmsId: cmsId)
        self.memory = memory
        _sceneTab = SceneStorage(wrappedValue: "", memory.key)
        let stored = memory.stored
        let hostIDs = hostTabs.map { CmsAppTabID.host($0.id) }
        _selected = State(initialValue: hostIDs.contains(stored) ? stored : CmsAppTabID.status)
    }

    private var ordered: [(id: String, host: CmsAppHostTab?)] {
        hostTabs.filter { $0.placement == .leading }.map { (CmsAppTabID.host($0.id), $0) }
            + [(CmsAppTabID.status, nil)]
            + hostTabs.filter { $0.placement == .trailing }.map { (CmsAppTabID.host($0.id), $0) }
    }

    private var selection: Binding<String> {
        Binding(get: { selected }, set: { newValue in
            if newValue == selected, newValue != CmsAppTabID.status {
                hostPaths[newValue] = NavigationPath()  // re-tap pops a host tab
            }
            selected = newValue
            if newValue != CmsAppTabID.status {
                sceneTab = newValue
                memory.stored = newValue
            }
        })
    }

    var body: some View {
        TabView(selection: selection) {
            ForEach(ordered, id: \.id) { entry in
                content(entry)
                    .tabItem {
                        if let host = entry.host {
                            Label(host.title, systemImage: host.systemImage)
                                .accessibilityIdentifier("tabbar.\(host.id)")
                        } else {
                            Label(title, systemImage: systemImage)
                                .accessibilityIdentifier("tabbar.status")
                        }
                    }
                    .tag(entry.id)
                    .badge(entry.host?.badge.map(Text.init))
            }
        }
    }

    @ViewBuilder
    private func content(_ entry: (id: String, host: CmsAppHostTab?)) -> some View {
        if let host = entry.host {
            NavigationStack(path: Binding(
                get: { hostPaths[entry.id] ?? NavigationPath() },
                set: { hostPaths[entry.id] = $0 }
            )) {
                host.content().environment(\.cmsLoadingView, nil).environment(\.cmsFailureView, nil)
            }
        } else {
            CmsPageLoadStatusView(state: state, retry: retry)
        }
    }
}

/// The loaded app: a tab bar when the site has one, else one stack.
/// The reserved tab's icon on a bottom bar, where the disc covers it: its symbol
/// drawn into a bitmap that carries the feature button's label, so VoiceOver reads
/// "Finish shift", not the symbol's own name. One image per label, kept, so the bar
/// item changes only when the label does. (SwiftUI takes two images of the same
/// symbol as equal and kept the first label; the `Tab`'s and the `Label`'s own
/// `accessibilityLabel` don't reach the bar's button, and setting it through UIKit
/// cost every tab its `tabbar.<slug>` identifier.)
@MainActor
enum CmsFeatureTabIcon {
    private static var drawn: [String: UIImage] = [:]

    static func image(symbol: String, label: String) -> UIImage? {
        let key = symbol + "\u{1F}" + label
        if let image = drawn[key] { return image }
        guard let base = UIImage(systemName: symbol) else { return nil }
        let image = UIGraphicsImageRenderer(size: base.size).image { _ in base.draw(at: .zero) }
            .withRenderingMode(.alwaysTemplate)
        image.accessibilityLabel = label.isEmpty ? nil : label
        drawn[key] = image
        return image
    }
}

private struct CmsAppTabsView: View {
    @Environment(\.cmsTabSource) private var tabSource
    let cmsId: String
    let loader: CmsPageLoader
    @ObservedObject var runtime: CmsRuntime
    @ObservedObject var controller: CmsAppController
    @ObservedObject var chrome: CmsShellChrome
    let hostTabs: [CmsAppHostTab]
    let hostScreens: [CmsHostScreen]
    let hostModules: [any CmsHostModule]
    let hostOverlays: [CmsHostOverlay]
    let hostActions: [String: @MainActor () -> Void]
    let hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)?
    let hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    let pageScreenOverrides: [String: @MainActor (CmsPageScreenContext) -> AnyView]
    let initialPageSlug: String?
    let showsDeveloperTools: Bool
    let showsShellChat: Bool
    let hasAccount: Bool
    let customShellContainer: (@MainActor (CmsCustomShellContext) -> AnyView)?
    /// Compact width: the bar is along the bottom, where the disc covers the
    /// reserved tab (`featureTitle`).
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.cmsBlockPlaces) private var places

    @State private var nav: CmsAppNavigationState?
    @State private var didSetUp = false
    @State private var hostPaths: [String: NavigationPath] = [:]
    @State private var singlePath: [CmsAppRoute] = []
    @State private var onboardingPath: [CmsAppRoute] = []
    @State private var onboardingDoneVersion: Int
    @State private var scrollSignals: [String: Int] = [:]
    @State private var moduleCoordinator: CmsHostModuleCoordinator
    @State private var customTabOrder: [String]
    @State private var recentOverflowTabID: String?
    @State private var barSlots: Int = 5
    /// An action-only selection from VoiceOver, the sidebar, More or keyboard.
    @State private var featureSignal = 0
    /// Bumped by the reserved tab's VoiceOver action for the feature button's hold.
    @State private var featureHoldSignal = 0
    /// Dynamic non-root CMS page opened via `CmsAppController` or CMS link when
    /// running inside a `customShellContainer` whose per-tab stacks are host-managed.
    @State private var dynamicSheetRoute: CmsAppRoute?
    /// A page to open once the person's pages have been read again after signing in.
    @State private var afterSignIn: String?
    /// The selected tab, kept across launches, one per site: the scene's own
    /// state first, then the last tab chosen in any scene (a scene whose saved
    /// state iOS dropped, as after the app is killed, still opens there).
    @SceneStorage private var sceneTab: String
    private let memory: CmsAppTabMemory
    private let orderStore: CmsAppTabOrderStore

    /// A phone in a preview starts where a new one does, and leaves what the app itself remembers alone.
    @Environment(\.ripulPhone) private var previewPhone

    private var storedTab: String {
        get { previewPhone != nil ? "" : sceneTab.isEmpty ? memory.stored : sceneTab }
        nonmutating set {
            guard previewPhone == nil else { return }
            sceneTab = newValue
            memory.stored = newValue
        }
    }

    init(
        cmsId: String,
        loader: CmsPageLoader,
        runtime: CmsRuntime,
        controller: CmsAppController,
        chrome: CmsShellChrome,
        hostTabs: [CmsAppHostTab],
        hostScreens: [CmsHostScreen],
        hostModules: [any CmsHostModule],
        hostOverlays: [CmsHostOverlay],
        hostActions: [String: @MainActor () -> Void],
        hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)?,
        hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView],
        pageScreenOverrides: [String: @MainActor (CmsPageScreenContext) -> AnyView],
        initialPageSlug: String?,
        showsDeveloperTools: Bool,
        showsShellChat: Bool,
        hasAccount: Bool,
        customShellContainer: (@MainActor (CmsCustomShellContext) -> AnyView)?
    ) {
        self.cmsId = cmsId
        self.loader = loader
        self.runtime = runtime
        self.controller = controller
        self.chrome = chrome
        self.hostTabs = hostTabs
        self.hostScreens = hostScreens
        self.hostModules = hostModules
        self.hostOverlays = hostOverlays
        self.hostActions = hostActions
        self.hostActionHandler = hostActionHandler
        self.hostSlots = hostSlots
        self.pageScreenOverrides = pageScreenOverrides
        self.initialPageSlug = initialPageSlug
        self.showsDeveloperTools = showsDeveloperTools
        self.showsShellChat = showsShellChat
        self.hasAccount = hasAccount
        self.customShellContainer = customShellContainer
        let memory = CmsAppTabMemory(cmsId: cmsId)
        self.memory = memory
        let orderStore = CmsAppTabOrderStore(cmsId: cmsId)
        self.orderStore = orderStore
        _sceneTab = SceneStorage(wrappedValue: "", memory.key)
        _onboardingDoneVersion = State(initialValue: CmsOnboardingStore.completedVersion(cmsId: cmsId))
        _moduleCoordinator = State(initialValue: CmsHostModuleCoordinator(modules: hostModules))
        _customTabOrder = State(initialValue: orderStore.storedOrder)
    }

    // MARK: Site model

    private var tabBar: CmsTabBarConfig? {
        CmsTabBarConfig.find(shell: loader.shellPageId.flatMap { id in loader.allPages.first { $0.id == id } })
    }

    private var openableSlugs: Set<String> { Set(loader.availablePages.map(\.slug)) }

    private var hostScreensByID: [String: CmsHostScreen] {
        Dictionary(hostScreens.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var registeredHostRouteSet: Set<String> {
        Set(hostScreens.map(\.id))
    }

    private var hostScreenDefaults: [String: (title: String, systemImage: String)] {
        Dictionary(
            hostScreens.map { ($0.id, (title: $0.defaultTitle, systemImage: $0.defaultSystemImage)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// The shell's floating chat ("Ask us"): CmsAppView draws no shell, so it
    /// keeps the chat itself, on every tab.
    private var shellChat: CmsBlock? {
        // It signs in as the app does, and not as whoever the site is being looked at as.
        guard showsShellChat, !runtime.client.keepsNothing else { return nil }
        return CmsFloatingChat.find(shell: loader.shellPageId.flatMap { id in loader.allPages.first { $0.id == id } })
    }

    /// On iOS 26 the chat is the tab bar's bottom accessory, unless the site's
    /// tab bar already sets one (WAC's running shift): then, and on older
    /// systems, it is the floating button.
    private var chatInAccessory: Bool {
        guard #available(iOS 26, *) else { return false }
        return shellChat != nil && tabBar?.accessory == nil && hasTabs
    }

    private func registerShellChat() {
        runtime.shellChat = shellChat
        runtime.shellChatInAccessory = chatInAccessory
    }

    /// The tab bar's toolbar blocks this person gets (`toolbar`).
    private var toolbarBlocks: [CmsBlock] {
        tabBar?.visibleToolbar(membership: runtime.membership, canDesign: runtime.canDesign) ?? []
    }

    private var roots: CmsAppTabRoots {
        CmsAppTabRoots(bar: tabBar, openableSlugs: openableSlugs,
                       membership: runtime.membership, canDesign: runtime.canDesign)
    }

    /// There is a tab bar to draw: a tab this person gets, or a feature button with a page of its own.
    private var hasTabs: Bool { !resolvedShellTabs.isEmpty || roots.featureSlug != nil }

    private var resolvedShellTabs: [CmsAppResolvedTab] {
        tabBar?.visibleShellTabs(
            openableSlugs: openableSlugs,
            registeredHostRoutes: registeredHostRouteSet,
            hostDefaults: hostScreenDefaults,
            membership: runtime.membership,
            canDesign: runtime.canDesign,
            hasAccount: hasAccount
        ) ?? []
    }

    private enum TabKind {
        case site(CmsAppSiteTab)
        case hostScreen(CmsHostScreen, CmsAppResolvedTab)
        case host(CmsAppHostTab)
        /// The feature button's reserved slot (CmsTabBarFeatureView.swift).
        case feature
    }

    /// The feature button, when the site's bar has one for the iPhone.
    private var feature: CmsTabBarFeature? { tabBar?.featureButton }

    /// The tabs are along the bottom, or down the side of a closed iPhone Duo. Held open it is as wide as an iPad, and has them along the
    /// bottom all the same.
    private var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private func hidesBar(_ tabID: String) -> Bool {
        guard sizeClass == .compact || isPhone, tabBar?.hideOnPush == true,
              let top = nav?.paths[tabID]?.last else { return false }
        return !top.keepsTabBar(page(top.pageSlug))
    }

    private var barHidden: Bool { nav.map { hidesBar($0.selected) } ?? false }

    /// Its label and icon for the reserved tab: what VoiceOver, a sidebar and More show.
    private var featureLook: CmsTabBarFeature.Resolved? {
        feature?.resolve(row: feature?.query.flatMap { q in
            if case .ok(let r) = runtime.state(for: q) { return r.rows.first }
            return nil
        }) { q in
            if case .ok(let r) = runtime.state(for: q) { return r.rows }
            return nil
        }
    }

    /// The reserved tab's own title. On a bottom bar the disc is drawn over it,
    /// and iOS 26 and 27's glass bar ignores an item's title colour, so a label
    /// wider than the disc ("Finish shift") showed at its sides: there the title
    /// is empty and VoiceOver reads the label from the tab's icon
    /// (`CmsFeatureTabIcon`). A
    /// sidebar (regular width) shows the label, with no disc.
    private func featureTitle(_ label: String) -> String {
        sizeClass == .compact ? "" : label
    }

    private struct AppTab: Identifiable {
        let id: String
        let kind: TabKind
        let title: String
        let systemImage: String
        /// Drawn while the tab is open, where the site names one: then neither is filled by iOS.
        var openImage: String? = nil
        let accessibilityIdentifier: String
        let group: String?
    }

    /// The host's legacy tabs less those a site tab or CMS-authored `hostRoute`
    /// of the same id has taken over, and less unavailable-only tabs.
    private var shownHostTabs: [CmsAppHostTab] {
        let loaded = hostTabs.filter { !$0.onlyWhileSiteUnavailable }
        let claimedBySite = CmsAppLayout.shownHostTabIDs(loaded.map(\.id), sitePageSlugs: roots.pages.map(\.rootSlug))
        let claimedByHostRoute = Set(resolvedShellTabs.compactMap(\.hostRoute))
        return loaded.filter { claimedBySite.contains($0.id) && !claimedByHostRoute.contains($0.id) }
    }

    private var tabs: [AppTab] {
        func host(_ tab: CmsAppHostTab) -> AppTab {
            AppTab(
                id: CmsAppTabID.host(tab.id),
                kind: .host(tab),
                title: tab.title,
                systemImage: tab.systemImage,
                accessibilityIdentifier: "tabbar.\(tab.id)",
                group: nil
            )
        }
        let hostTabs = shownHostTabs
        let screens = hostScreensByID, roots = roots
        let cmsOrdered: [AppTab] = resolvedShellTabs.compactMap { resolved in
            switch resolved.target {
            case .page(let slug):
                // The feature button's own page is its tab, not another beside it.
                guard slug != roots.featureSlug else { return nil }
                let siteTab = CmsAppSiteTab(item: resolved.item, pageSlug: slug)
                return AppTab(
                    id: resolved.id,
                    kind: .site(siteTab),
                    title: resolved.title,
                    systemImage: resolved.systemImage,
                    openImage: CmsNavIcon.symbol(for: resolved.item.activeIcon),
                    accessibilityIdentifier: resolved.accessibilityIdentifier,
                    group: resolved.item.group
                )
            case .host(let route):
                guard let screen = screens[route] else { return nil }
                return AppTab(
                    id: resolved.id,
                    kind: .hostScreen(screen, resolved),
                    title: resolved.title,
                    systemImage: resolved.systemImage,
                    openImage: CmsNavIcon.symbol(for: resolved.item.activeIcon),
                    accessibilityIdentifier: resolved.accessibilityIdentifier,
                    group: resolved.item.group
                )
            }
        }
        var all = hostTabs.filter { $0.placement == .leading }.map(host)
            + cmsOrdered
            + hostTabs.filter { $0.placement == .trailing }.map(host)
        // Every tab counts towards the slot's position, the host's included.
        if let feature, let look = featureLook, hasTabs {
            let index = CmsTabBarFeature.slotIndex(feature.slot, tabCount: all.count)
            all.insert(AppTab(
                id: CmsAppTabID.feature,
                kind: .feature,
                title: featureTitle(look.label),
                systemImage: CmsButtonMenu.symbolName(look.icon) ?? "circle.circle.fill",
                accessibilityIdentifier: CmsTabBarFeatureSlotTracker.identifier,
                group: nil
            ), at: index)
        }
        return all
    }

    private func layoutItems(from tabs: [AppTab]) -> [CmsAppTabLayout.Item] {
        tabs.compactMap { tab in
            let target: CmsAppTabTarget
            switch tab.kind {
            case .site(let site): target = .page(site.pageSlug)
            case .hostScreen(let screen, _): target = .host(screen.id)
            case .host(let legacy): target = .host(legacy.id)
            case .feature: return nil
            }
            return CmsAppTabLayout.Item(
                id: tab.id,
                target: target,
                title: tab.title,
                systemImage: tab.systemImage,
                badge: badge(tab),
                group: tab.group,
                isEnabled: true,
                accessibilityIdentifier: tab.accessibilityIdentifier
            )
        }
    }

    private func tabLayout(from tabs: [AppTab]) -> CmsAppTabLayout {
        CmsAppTabLayout(
            items: layoutItems(from: tabs),
            customOrder: customTabOrder,
            barSlots: barSlots,
            recentID: recentOverflowTabID
        )
    }

    private var isCoveredByOverlay: Bool {
        chrome.overlayCoversScreen || hostOverlays.contains(where: \.coversUnderlyingTab)
    }

    private func page(_ slug: String) -> CmsPage? {
        loader.availablePages.first { $0.slug == slug }
    }

    private func shellSupportPage(_ slug: String?) -> CmsPage? {
        guard let slug, !slug.isEmpty else { return nil }
        return loader.availablePages.first { $0.slug == slug }
            ?? loader.allPages.first { $0.slug == slug }
    }

    private var landingPage: CmsPage? {
        loader.landingPageId.flatMap { id in loader.availablePages.first { $0.id == id } }
            ?? loader.availablePages.first { $0.id != loader.shellPageId }
            ?? loader.availablePages.first
    }

    private var showingOnboarding: Bool {
        guard previewPhone == nil, let onb = runtime.siteOnboarding else { return false }
        return CmsSiteOnboarding.needsOnboarding(onb, platform: .native, completedVersion: onboardingDoneVersion)
            && openableSlugs.contains(onb.pageSlug)
    }

    // MARK: Body

    var body: some View {
        let tabs = self.tabs
        let layout = tabLayout(from: tabs)
        Group {
            if showingOnboarding, let onboardingSlug = runtime.siteOnboarding?.pageSlug {
                NavigationStack(path: $onboardingPath) {
                    pageView(onboardingSlug, isRoot: true, scrollSignal: 0)
                        .navigationDestination(for: CmsAppRoute.self) { route in
                            destination(route, isVisible: true)
                        }
                }
                .transition(.opacity)
            } else if let customShellContainer, !resolvedShellTabs.isEmpty {
                let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                customShellContainer(CmsCustomShellContext(
                    tabs: layout.allItems,
                    layout: layout,
                    selectedTabID: selection,
                    controller: controller,
                    chrome: chrome,
                    runtime: runtime,
                    renderTabContent: { tabID in
                        if let tab = byID[tabID] {
                            return AnyView(customShellTabContent(tab))
                        }
                        if tabID.hasPrefix("page:") {
                            let slug = String(tabID.dropFirst(5))
                            return AnyView(customShellPageView(slug: slug, params: [:], tabID: tabID))
                        }
                        if tabID.hasPrefix("host:") {
                            let route = String(tabID.dropFirst(5))
                            if let screen = hostScreensByID[route] {
                                return AnyView(customShellHostView(screen: screen, tabID: tabID))
                            }
                        }
                        return AnyView(EmptyView())
                    },
                    renderPage: { slug, params in
                        AnyView(NavigationStack {
                            pageView(slug, isRoot: false, scrollSignal: 0)
                                .navigationDestination(for: CmsAppRoute.self) { route in
                                    destination(route, isVisible: true)
                                }
                        })
                    }
                ))
                .overlay { CmsDrawerOverlay(runtime: runtime) }
                .cmsSheet(item: $dynamicSheetRoute) { route in
                    NavigationStack {
                        destination(route, isVisible: true)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("Done") { dynamicSheetRoute = nil }
                                }
                            }
                    }
                    .environment(\.cmsShellChrome, chrome)
                    .environmentObject(runtime)
                }
            } else if !hasTabs {
                singleStack
            } else {
                tabView(tabs)
            }
        }
        .modifier(CmsCalendarPanelHost())
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            let next = CmsAppTabLayout.barSlots(windowWidth: width)
            if barSlots != next { barSlots = next }
        }
        .overlay {
            if !hostOverlays.isEmpty {
                let ctx = CmsHostOverlayContext(
                    selectedTabID: nav?.selected ?? "",
                    controller: controller,
                    chrome: chrome,
                    runtime: runtime
                )
                ZStack {
                    ForEach(hostOverlays) { overlay in
                        overlay.content(ctx)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: overlay.alignment)
                    }
                }
            }
        }
        .onAppear {
            syncHostBindings()
            setUp()
            installFormPages()
            anchorShellSources()
            registerShellChat()
            syncChromeBadges()
            syncActiveHostModules()
        }
        .onDisappear {
            moduleCoordinator.deactivateAll()
        }
        .onChange(of: loader.allPages.map(\.id)) { _, _ in
            registerShellChat()
            syncActiveHostModules()
        }
        .onChange(of: nav?.selected) { _, newSelection in
            if let newSelection, controller.selectedTabID != newSelection {
                controller.selectedTabID = newSelection
            }
            syncActiveHostModules()
        }
        .onChange(of: nav?.paths) { _, _ in
            syncActiveHostModules()
        }
        .onChange(of: places == nil ? nil : pageOnScreen, initial: true) { _, page in if let page { places?.shows(page) } }
        // Only somebody working on the site has phones to drive together.
        .onChange(of: places == nil ? nil : place, initial: true) { _, place in if let place { controller.isAt(place) } }
        .onChange(of: chrome.badges) { _, _ in
            syncChromeBadges()
        }
        .onChange(of: chrome.isDrawerOpen) { _, open in
            if open {
                presentShellDrawer()
            } else if runtime.openDrawer != nil {
                runtime.closeDrawer()
            }
            syncActiveHostModules()
        }
        .onChange(of: chrome.isMoreSheetOpen) { _, open in
            if open {
                seedDefaultMoreDataIfNeeded(layout: layout)
            }
            syncActiveHostModules()
        }
        // A signed-in session's site can change under the same pages.
        .onChange(of: runtime.client.launchSession == nil ? [] : loader.allPages) { _, _ in refreshTabs() }
        .onReceive(runtime.queriesDidChange) { _ in anchorShellSources() }
        // A countdown, a summary or a page after a mutation (`action.after`).
        .modifier(CmsMutationAfterOverlay(runtime: runtime))
        // What an action is paid for with, before it runs (`action.payment`).
        .modifier(CmsPaymentStep(runtime: runtime))
        .modifier(CmsRecordFormPresenter(runtime: runtime, request: $runtime.switchedForm, isApps: true))
        .modifier(CmsRunningActivitySync(runtime: runtime))
        .modifier(CmsWidgetSync(runtime: runtime))
        .modifier(CmsPlaceReminderSync(runtime: runtime))
        .modifier(CmsTimeReminderSync(runtime: runtime))
        .modifier(CmsCalendarCopySync(runtime: runtime))
        .modifier(CmsEarlierAppSync(runtime: runtime))
        .modifier(CmsNotificationSync(runtime: runtime))
        .modifier(CmsAutoRunSync(runtime: runtime, tab: nav?.selected))
        .modifier(CmsReturnSync(runtime: runtime) { pageOnScreen })
        .modifier(CmsLocationTrailSync(runtime: runtime))
        .modifier(CmsAnalyticsSync(runtime: runtime) { pageOnScreen?.slug })
        .modifier(CmsOfflineBannerModifier(runtime: runtime, connectivity: runtime.connectivity, outbox: runtime.outbox))
        // Links inside pages (nav blocks, drill links) arrive here.
        .onReceive(runtime.$pendingNavigation) { navigation in
            guard let navigation else { return }
            runtime.pendingNavigation = nil
            open(navigation.pageSlug, params: navigation.params)
        }
        .onReceive(runtime.$pendingHostNavigation) { navigation in
            guard let navigation else { return }
            runtime.pendingHostNavigation = nil
            openHostRoute(navigation.route, params: navigation.params)
        }
        .onChange(of: tabSource?.root) { _, _ in runtime.closeDrawer() }
        .onChange(of: nav?.selected) { previous, current in
            tabSource?.selectionChanged(from: previous, to: current, featureSlug: roots.featureSlug)
        }
        .onReceive(controller.$pending) { request in
            guard let request, nav != nil || !hasTabs else { return }
            controller.pending = nil
            handle(request)
        }
        .onReceive(CmsWidgetLink.waiting) { link in
            guard link != nil, nav != nil || !hasTabs, let (link, late) = CmsWidgetLink.take() else { return }
            follow(link, late: late)
        }
        .onReceive(CmsSiteLinks.waiting) { waited in
            if waited != nil, nav != nil || !hasTabs { followAddress() }
        }
        .onReceive(CmsWidgetLink.answers) { waited in
            if waited != nil, nav != nil || !hasTabs { followAnswer() }
        }
        .onChange(of: runtime.signInGeneration) { _ in followSignIn() }
        .onChange(of: roots.featureSlug) { _ in refreshTabs() }
        // The shell's CMS-driven overflow More sheet (`morePageSlug`).
        .cmsSheet(isPresented: $chrome.isMoreSheetOpen) {
            if let morePage = shellSupportPage(tabBar?.morePageSlug) {
                NavigationStack {
                    CmsPageBody(
                        page: morePage,
                        runtime: runtime,
                        designController: loader.designController,
                        edgeSwipeEnabled: false,
                        hostsPageOverlays: false,
                        showsDesignTools: showsDeveloperTools,
                        onHostRefresh: { await moduleCoordinator.refreshActive(runtime: runtime) },
                        hidesTopEdgeEffect: false
                    )
                    .navigationTitle(morePage.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { chrome.closeMore() }
                        }
                    }
                }
                .environment(\.cmsShellChrome, chrome)
                .environmentObject(runtime)
            }
        }
        // The site's own sign-in, for a page that needs a signed-in member.
        .cmsSheet(item: $runtime.signInRequest, size: .form) { request in
            if let signIn = runtime.siteSignIn {
                CmsSiteSignInSheet(signIn: signIn, formProps: signInFormProps) { signedIn in
                    if signedIn { afterSignIn = request.returnTo }
                    runtime.signInRequest = nil
                }
                .environmentObject(runtime)
            }
        }
        // The shell's chat opened from the tab bar's accessory: a sheet inside the
        // system's accessory never presents, so the app presents it.
        .cmsSheet(isPresented: $runtime.shellChatOpen) {
            if let chat = runtime.shellChat {
                CmsFloatingChatSheet(block: chat, open: $runtime.shellChatOpen)
                    .environmentObject(runtime)
            }
        }
        .modifier(CmsButtonShape())
    }

    /// The page at the top of the selected tab, for an editor (`CmsBlockPlaces`) and as somebody comes back.
    private var pageOnScreen: CmsPage? {
        if showingOnboarding {
            let slug = onboardingPath.last(where: \.isPageRoute)?.pageSlug ?? runtime.siteOnboarding?.pageSlug
            return slug.flatMap(page)
        }
        let slug: String?
        if let nav {
            slug = nav.paths[nav.selected]?.last { $0.isPageRoute }?.pageSlug ?? nav.rootSlugs[nav.selected]
        } else {
            slug = singlePath.last { $0.isPageRoute }?.pageSlug ?? landingPage?.slug
        }
        return slug.flatMap(page)
    }

    private func syncChromeBadges() {
        if runtime.hostBadges != chrome.badges {
            runtime.hostBadges = chrome.badges
        }
    }

    private func syncHostBindings() {
        moduleCoordinator.updateModules(hostModules)
        runtime.hostActions = hostActions
        runtime.hostSlots = hostSlots
        if let signOut = hostActions["signOut"] { runtime.onSignOut = signOut }
        runtime.onCompleteOnboarding = { page, tab in
            completeOnboarding(page: page, tab: tab)
        }
        runtime.onResetOnboarding = {
            resetOnboarding()
        }
        let coordinator = moduleCoordinator
        let fallbackHandler = hostActionHandler
        runtime.onHostAction = { name, params in
            if coordinator.handleAction(name, params: params, runtime: runtime, controller: controller, chrome: chrome) {
                return
            }
            if handleBuiltInShellAction(name, params: params) {
                return
            }
            fallbackHandler?(name, params)
        }
    }

    private func handleBuiltInShellAction(_ name: String, params: [String: CmsJSON]) -> Bool {
        switch name {
        case "shell.openDrawer":
            chrome.openDrawer()
            return true
        case "shell.closeDrawer":
            chrome.closeDrawer()
            return true
        case "shell.openMore":
            chrome.openMore()
            return true
        case "shell.closeMore":
            chrome.closeMore()
            return true
        case "shell.selectTab":
            let wasFromMore = chrome.isMoreSheetOpen
            chrome.closeMore()
            chrome.closeDrawer()
            if let pageSlug = params["pageSlug"]?.stringValue ?? params["page_slug"]?.stringValue, !pageSlug.isEmpty {
                if wasFromMore { recentOverflowTabID = CmsAppTabID.site(pageSlug) }
                open(pageSlug)
                return true
            }
            if let hostRoute = params["hostRoute"]?.stringValue ?? params["host_route"]?.stringValue, !hostRoute.isEmpty {
                if wasFromMore { recentOverflowTabID = CmsAppTabID.host(hostRoute) }
                openHostRoute(hostRoute)
                return true
            }
            if let rawID = params["id"]?.stringValue ?? params["tab"]?.stringValue, !rawID.isEmpty {
                if wasFromMore { recentOverflowTabID = rawID }
                if rawID.hasPrefix("page:") {
                    open(String(rawID.dropFirst(5)))
                    return true
                } else if rawID.hasPrefix("host:") {
                    openHostRoute(String(rawID.dropFirst(5)))
                    return true
                } else if openableSlugs.contains(rawID) {
                    open(rawID)
                    return true
                } else if registeredHostRouteSet.contains(rawID) {
                    openHostRoute(rawID)
                    return true
                }
            }
            return false
        case "shell.reorderTabs":
            if let arr = params["order"]?.arrayValue {
                let ids = arr.compactMap(\.stringValue).filter { !$0.isEmpty }
                customTabOrder = ids
                orderStore.storedOrder = ids
                return true
            }
            return false
        default:
            return false
        }
    }

    private func presentShellDrawer() {
        guard let drawerPage = shellSupportPage(tabBar?.drawerPageSlug),
              let blocks = drawerPage.blocks else { return }
        runtime.openDrawer = CmsRuntime.DrawerRequest(
            edge: .leading,
            slot: blocks,
            title: nil,
            onDismiss: { [weak chrome] in chrome?.closeDrawer() }
        )
    }

    private func seedDefaultMoreDataIfNeeded(layout: CmsAppTabLayout) {
        guard runtime.queries["host:shell_more_rows"] == nil else { return }
        runtime.setHostQuery("host:shell_more_rows", rows: layout.defaultMoreRows(selectedID: nav?.selected))
    }

    private func syncActiveHostModules() {
        guard !hostModules.isEmpty else { return }
        var needed = Set<String>()
        if let selected = nav?.selected,
           let topSlug = nav?.topSlug(of: selected),
           let activePage = page(topSlug) {
            needed.formUnion(CmsHostModuleCoordinator.collectHostQueries(in: activePage))
        } else if nav == nil, let activePage = singlePath.last(where: \.isPageRoute).flatMap({ page($0.pageSlug) }) ?? landingPage {
            needed.formUnion(CmsHostModuleCoordinator.collectHostQueries(in: activePage))
        }
        if let shell = loader.shellPage {
            needed.formUnion(CmsHostModuleCoordinator.collectHostQueries(in: shell))
        }
        if chrome.isDrawerOpen || runtime.openDrawer != nil,
           let drawerPage = shellSupportPage(tabBar?.drawerPageSlug) {
            needed.formUnion(CmsHostModuleCoordinator.collectHostQueries(in: drawerPage))
        }
        if chrome.isMoreSheetOpen,
           let morePage = shellSupportPage(tabBar?.morePageSlug) {
            needed.formUnion(CmsHostModuleCoordinator.collectHostQueries(in: morePage))
        }
        moduleCoordinator.syncActiveModules(forHostQueries: needed, runtime: runtime, controller: controller, chrome: chrome)
    }

    /// The site's own sign-in form (its first `authForm`), whose heading and
    /// words the sheet uses: "Sign in to AlderBay Retreats".
    private var signInFormProps: [String: CmsJSON] {
        for page in loader.allPages {
            if let form = page.blocks?.allBlocks().first(where: { $0.type == "authForm" }) { return form.props }
        }
        return [:]
    }

    /// The record cursors the shell keeps. On the web the shell is always
    /// mounted, and a nav block's header card (`headerQuerySlug`: the company a
    /// drawer's card shows) selects its first record, so the pages that wait on
    /// that selection (`@companies_select.company_id`) load on any page.
    /// CmsAppView draws no shell, so it keeps them itself, as the native drawer
    /// does while closed.
    private var shellHeaderSources: [String] {
        guard let shell = loader.shellPageId.flatMap({ id in loader.allPages.first { $0.id == id } }) else { return [] }
        return (shell.blocks?.allBlocks() ?? []).compactMap { block in
            guard block.type == "sidebarNav" || block.type == "topNav" else { return nil }
            return block.props.string("headerQuerySlug").flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    private func anchorShellSources() {
        for source in shellHeaderSources {
            runtime.ensureLoaded(source)
            if runtime.selectedRow(source) == nil, case .ok(let result) = runtime.state(for: source),
               let first = result.rows.first {
                runtime.setSelectedRows(source, rows: [first])
            }
        }
    }

    private var navHostTabsInput: [(id: String, hostRoute: String, stackManaged: Bool)] {
        let screens = hostScreensByID
        return resolvedShellTabs.compactMap { resolved in
            guard case .host(let route) = resolved.target, let screen = screens[route] else { return nil }
            return (id: resolved.id, hostRoute: route, stackManaged: !screen.managesOwnNavigationBar)
        }
    }

    private func setUp() {
        // CmsAppView replaces the shell: no page is routed into an outlet.
        runtime.outletPage = nil
        guard !didSetUp else { return }
        didSetUp = true
        // With a tab bar, the tabs' state; without one, the one stack, whose
        // first page is the landing page. Either way the initial page and an
        // early controller request are routed now (a site with no tab bar
        // used to drop them).
        refreshTabs()
        if let initialPageSlug, !initialPageSlug.isEmpty { open(initialPageSlug) }
        if let request = controller.pending {
            controller.pending = nil
            handle(request)
        }
        if let (link, late) = CmsWidgetLink.take() { follow(link, late: late) }
        followAddress()
        followAnswer()
        if let nav {
            storedTab = nav.selected
            controller.selectedTabID = nav.selected
        }
    }

    private func handle(_ request: CmsAppController.Request) {
        switch request {
        case .page(let slug, let viewRef, let params):
            if let viewRef {
                // Same channel as a nav item's targetViewRef.
                let parts = viewRef.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    runtime.gridViewRequest = CmsRuntime.GridViewRequest(gridId: parts[0], viewId: parts[1])
                }
            }
            open(slug, params: params)
        case .pushPage(let slug, let params):
            pushPage(slug, params: params)
        case .hostTab(let id):
            // A host tab the site has taken over: its site tab.
            let tab = roots.remembered(CmsAppTabID.host(id), shownHostTabIDs: shownHostTabs.map(\.id))
            if nav?.tabIDs.contains(tab) == true {
                nav?.selected = tab
                storedTab = tab
                controller.selectedTabID = tab
            }
        case .hostRoute(let route, let params):
            openHostRoute(route, params: params)
        case .pushHostRoute(let route, let params):
            pushHostRoute(route, params: params)
        case .openDrawer:
            chrome.openDrawer()
        case .closeDrawer:
            chrome.closeDrawer()
        case .openMore:
            chrome.openMore()
        case .closeMore:
            chrome.closeMore()
        case .place(let place):
            go(to: place)
        }
    }

    private var place: CmsAppPlace? {
        if let nav { return CmsAppPlace(tab: nav.selected, path: nav.paths[nav.selected] ?? []) }
        return hasTabs ? nil : CmsAppPlace(tab: nil, path: singlePath)
    }

    private func go(to place: CmsAppPlace) {
        func path(_ now: [CmsAppRoute]) -> [CmsAppRoute] {
            let next = place.over(now)
            now.compactMap(\.formID).filter { id in !next.contains { $0.formID == id } }.forEach { runtime.formPages[$0] = nil }
            return next
        }
        if var state = nav {
            guard let tab = place.tab, state.tabIDs.contains(tab) else { return }
            state.selected = tab
            if state.stackManagedTabIDs.contains(tab) { state.paths[tab] = path(state.paths[tab] ?? []) }
            if state != nav { nav = state }
        } else if place.tab == nil { singlePath = path(singlePath) }
    }

    /// Opens a link's page with what it says already chosen, so the page reads for that at once.
    private func follow(_ link: CmsWidgetLink, late: Bool) {
        let offer = runtime.widgets.value.lazy.compactMap { CmsWidgetDeclaration($0)?.offer(link) }.first
        if offer != nil { choose(link) }
        // Its action goes with its page: a plan that doesn't have the one doesn't run the other.
        if needsPlan(link.page, params: [:]) { return }
        open(link.page)
        if let offer, link.run != nil { runtime.widgetPress.value = (link, offer["when"], false, late) }
    }

    /// The page an address opens (`portalConfig.links`). The site says which, and what to take from it.
    private func followAddress() {
        guard let url = CmsSiteLinks.take(), let link = runtime.siteLinks.link(for: url) else { return }
        choose(link)
        guard let form = runtime.siteLinks.form(for: url) else { return open(link.page) }
        // Its form goes with its page: where the one can't be opened, neither is the other.
        let opens = openableSlugs.contains(link.page) && !needsPlan(link.page, params: [:])
        open(link.page)
        if opens { runtime.formAsked.value = form }
    }

    /// A press on one of the app's own notifications: its page, and what its button does there.
    private func followAnswer() {
        guard let (link, when, late) = CmsWidgetLink.takeAnswer() else { return }
        choose(link)
        if needsPlan(link.page, params: [:]) { return }
        open(link.page)
        if link.run != nil { runtime.widgetPress.value = (link, when, true, late) }
    }

    /// The row a page reads, and what is picked in its choice lists.
    private func choose(_ link: CmsWidgetLink) {
        if let query = link.query { runtime.setSelectedRows(query, rows: [link.row]) }
        let lists = link.choices.isEmpty ? [] : loader.allPages.first { $0.slug == link.page }?.blocks?.allBlocks() ?? []
        for (slug, value) in link.choices {
            if let list = lists.first(where: { $0.slug == slug && $0.type == "listSelector" }) { runtime.pick(value, in: list) }
        }
    }

    private func completeOnboarding(page targetPage: String?, tab targetTab: String?) {
        let done = runtime.siteOnboarding?.normalizedVersion ?? 1
        if !runtime.client.keepsNothing && previewPhone == nil {
            CmsOnboardingStore.markCompleted(cmsId: cmsId, version: done)
        }
        withAnimation(.smooth) {
            onboardingDoneVersion = done
            onboardingPath = []
        }
        let nextSlug = targetPage ?? targetTab
        if let nextSlug, !nextSlug.isEmpty, openableSlugs.contains(nextSlug) {
            open(nextSlug, bypassOnboarding: true)
        }
    }

    private func resetOnboarding() {
        guard runtime.siteOnboarding != nil else { return }
        if !runtime.client.keepsNothing && previewPhone == nil {
            CmsOnboardingStore.reset(cmsId: cmsId)
        }
        withAnimation(.smooth) {
            onboardingPath = []
            onboardingDoneVersion = 0
        }
    }

    private func open(_ slug: String, params: [String: String] = [:], bypassOnboarding: Bool = false) {
        // Over the page it was opened on, which a notification or a link has now taken somebody away from.
        if runtime.openDrawer != nil { runtime.closeDrawer() }
        if !bypassOnboarding, showingOnboarding {
            guard openableSlugs.contains(slug) else { return }
            if slug == runtime.siteOnboarding?.pageSlug && params.isEmpty {
                onboardingPath = []
            } else if onboardingPath.last?.pageSlug != slug || onboardingPath.last?.params != params {
                onboardingPath.append(CmsAppRoute(pageSlug: slug, params: params))
            }
            return
        }
        if !openableSlugs.contains(slug), needsSignIn(slug) { return }
        if needsPlan(slug, params: params) { return }
        runtime.selling?.opening(slug, among: loader.allPages)
        let section = CmsAppSection.shell(for: slug, pages: loader.allPages, siteShellId: loader.shellPageId)?.slug
        guard var state = nav else {
            // No tab bar: the one stack. Its first page is the landing page.
            guard openableSlugs.contains(slug) else { return }
            if slug == landingPage?.slug && params.isEmpty {
                singlePath = []
            } else if singlePath.last?.pageSlug != slug || singlePath.last?.params != params {
                if let section, openableSlugs.contains(section), !singlePath.contains(where: { $0.isPageRoute && $0.pageSlug == section }) {
                    singlePath.append(CmsAppRoute(pageSlug: section))
                }
                singlePath.append(CmsAppRoute(pageSlug: slug, params: params))
            }
            return
        }
        if customShellContainer != nil,
           let state = nav,
           !state.rootSlugs.values.contains(slug),
           openableSlugs.contains(slug) {
            dynamicSheetRoute = CmsAppRoute(pageSlug: slug, params: params)
            return
        }
        state.open(pageSlug: slug, params: params, openableSlugs: openableSlugs, sectionShell: section)
        nav = state
        storedTab = state.selected
        controller.selectedTabID = state.selected
    }

    private func pushPage(_ slug: String, params: [String: String] = [:]) {
        if showingOnboarding {
            guard openableSlugs.contains(slug) else { return }
            onboardingPath.append(CmsAppRoute(pageSlug: slug, params: params))
            return
        }
        if !openableSlugs.contains(slug), needsSignIn(slug) { return }
        if needsPlan(slug, params: params) { return }
        runtime.selling?.opening(slug, among: loader.allPages)
        if customShellContainer != nil, openableSlugs.contains(slug) {
            dynamicSheetRoute = CmsAppRoute(pageSlug: slug, params: params)
            return
        }
        guard var state = nav else {
            guard openableSlugs.contains(slug) else { return }
            singlePath.append(CmsAppRoute(pageSlug: slug, params: params))
            return
        }
        state.push(pageSlug: slug, params: params, openableSlugs: openableSlugs)
        nav = state
        storedTab = state.selected
        controller.selectedTabID = state.selected
    }

    private func openHostRoute(_ route: String, params: [String: String] = [:]) {
        guard var state = nav else {
            guard registeredHostRouteSet.contains(route) else { return }
            if singlePath.last?.hostRoute != route || singlePath.last?.params != params {
                singlePath.append(CmsAppRoute(hostRoute: route, params: params))
            }
            return
        }
        state.open(hostRoute: route, params: params, registeredHostRoutes: registeredHostRouteSet)
        nav = state
        storedTab = state.selected
        controller.selectedTabID = state.selected
    }

    private func pushHostRoute(_ route: String, params: [String: String] = [:]) {
        guard var state = nav else {
            guard registeredHostRouteSet.contains(route) else { return }
            singlePath.append(CmsAppRoute(hostRoute: route, params: params))
            return
        }
        state.push(hostRoute: route, params: params, registeredHostRoutes: registeredHostRouteSet)
        nav = state
        storedTab = state.selected
        controller.selectedTabID = state.selected
    }

    /// A page the person's plan doesn't have (`CmsPage.needs`), whatever asked for it: a row, a
    /// button, a widget, an address in an email. The paywall opens in its place, and the page once
    /// they have bought what opens it. The paywall itself is never locked, or nobody could buy.
    private func needsPlan(_ slug: String, params: [String: String]) -> Bool {
        guard let selling = runtime.selling, slug != selling.site.paywall,
              let need = CmsNeed(loader.allPages.first(where: { $0.slug == slug })?.needs) else { return false }
        return !selling.allows(need, page: .init(pageSlug: slug, params: params))
    }

    /// A page of the site this person cannot open yet, on a site with its own
    /// sign-in (CmsSiteSignIn): signed out, the sign-in sheet, then the page;
    /// signed in a moment ago, the page once their pages have been read again
    /// (`signInGeneration`). False for a page that is not there for anyone.
    private func needsSignIn(_ slug: String) -> Bool {
        guard let signIn = runtime.siteSignIn, loader.allPages.contains(where: { $0.slug == slug }) else { return false }
        if signIn.isSignedIn {
            afterSignIn = slug
        } else {
            runtime.signInRequest = CmsSignInRequest(returnTo: slug)
        }
        return true
    }

    /// The tabs and stacks this person has now: when the site first loads, after signing in or out,
    /// and when a refreshed site changes them.
    private func refreshTabs() {
        guard hasTabs else {
            nav = nil
            if let cut = singlePath.firstIndex(where: { $0.isPageRoute && !openableSlugs.contains($0.pageSlug) }) {
                singlePath = Array(singlePath.prefix(cut))
            }
            return
        }
        let roots = roots, ids = roots.selectableIDs(tabs.map(\.id))
        if let state = nav {
            nav = state.following(siteTabs: roots.pages, hostTabs: navHostTabsInput, tabIDs: ids, openableSlugs: openableSlugs)
        } else {
            let saved = roots.remembered(storedTab, shownHostTabIDs: shownHostTabs.map(\.id))
            nav = CmsAppNavigationState(siteTabs: roots.pages, hostTabs: navHostTabsInput, tabIDs: ids, selected: saved)
        }
        if let nav, storedTab != nav.selected { storedTab = nav.selected }
    }

    private func followSignIn() {
        refreshTabs()
        if let slug = afterSignIn {
            afterSignIn = nil
            if openableSlugs.contains(slug) { open(slug) }
        }
    }

    // MARK: Selection and re-tap

    /// The binding the bar writes through. Tapping the tab that is already
    /// selected writes the same value again: that is the re-tap.
    private var selection: Binding<String> {
        Binding(
            get: { nav?.selected ?? "" },
            set: { newValue in
                guard var state = nav else { return }
                // Only an action-only slot intercepts selection.
                if newValue == CmsAppTabID.feature, state.rootSlugs[newValue] == nil {
                    featureSignal += 1
                    return
                }
                // One that has gone can't be chosen; one that has just come can.
                guard state.tabIDs.contains(newValue) || tabs.contains(where: { $0.id == newValue }) else { return }
                if newValue == state.selected {
                    reselect(newValue)
                } else {
                    state.selected = newValue
                    nav = state
                    storedTab = newValue
                    controller.selectedTabID = newValue
                }
            }
        )
    }

    /// Past the fourth tab of more than five, iOS lists them under More, and opens one from there
    /// without writing the selection. Its page went on being told it was off screen, and drew nothing.
    private func isUnderMore(_ tab: String) -> Bool {
        let ids = tabs.map(\.id)
        return ids.count > 5 && ids.firstIndex(of: tab).map { $0 >= 4 } == true
    }

    private func selectFeature() {
        selection.wrappedValue = CmsAppTabID.feature
    }

    private func reselect(_ tab: String) {
        let depth = nav?.paths[tab]?.count ?? hostPaths[tab]?.count ?? 0
        switch CmsAppReselect.action(stackDepth: depth) {
        case .popToRoot:
            if nav?.stackManagedTabIDs.contains(tab) == true {
                nav?.paths[tab] = []
            } else {
                hostPaths[tab] = NavigationPath()
            }
        case .scrollToTop:
            scrollSignals[tab, default: 0] += 1
        }
    }

    private func pathBinding(_ tab: String) -> Binding<[CmsAppRoute]> {
        Binding(
            get: { nav?.paths[tab] ?? [] },
            set: { nav?.paths[tab] = $0 }
        )
    }

    private func hostPathBinding(_ tab: String) -> Binding<NavigationPath> {
        Binding(
            get: { hostPaths[tab] ?? NavigationPath() },
            set: { hostPaths[tab] = $0 }
        )
    }

    // MARK: The bar

    /// Keep the tab controls stationary while a report hands a drag from
    /// its calendar to the table. A second moving edge obscures the last row.
    private var minimizeTabs: Bool {
        if let nav, nav.paths[nav.selected]?.isEmpty != false,
           let slug = nav.rootSlugs[nav.selected],
           let blocks = page(slug)?.blocks, let pinned = CmsLevers.pinnedBlock(blocks),
           CmsPinnedReport(blocks: blocks, calendar: pinned) != nil { return false }
        return tabBar?.minimizeOnScroll ?? true
    }

    @ViewBuilder
    private func tabView(_ tabs: [AppTab]) -> some View {
        if #available(iOS 18, *) {
            TabView(selection: selection) {
                ForEach(tabs) { tab in
                    Tab(value: tab.id) {
                        tabContent(tab)
                    } label: {
                        tabLabel(tab)
                    }
                    .badge(badge(tab).map(Text.init))
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .modifier(CmsTabBarSystemBehaviours(
                accessory: barHidden ? nil : tabBar?.accessory,
                chat: !barHidden && chatInAccessory ? shellChat : nil,
                minimizeOnScroll: minimizeTabs,
                runtime: runtime
            ))
            .modifier(CmsTabBarTint(runtime: runtime))
            .overlay { featureOverlay }
            // The side drawer over the whole app, tab bar included (WAC's
            // RecordMenu covers it); the shared runtime opens it for the
            // selected tab's page.
            .overlay { CmsDrawerOverlay(runtime: runtime) }
        } else {
            TabView(selection: selection) {
                ForEach(tabs) { tab in
                    tabContent(tab)
                        .tabItem { tabLabel(tab) }
                        .tag(tab.id)
                        .badge(badge(tab).map(Text.init))
                }
            }
            .modifier(CmsTabBarTint(runtime: runtime))
            .overlay { featureOverlay }
            .overlay { CmsDrawerOverlay(runtime: runtime) }
        }
    }

    /// The feature button's disc over its reserved tab, and its action's sheets.
    @ViewBuilder
    private var featureOverlay: some View {
        // A push can hide the disc without ending ownership of the tab bar.
        if let feature {
            let all = tabs
            CmsTabBarFeatureOverlay(feature: feature, barHidden: barHidden,
                                    hasAccessory: tabBar?.accessory != nil || chatInAccessory,
                                    selectSignal: featureSignal, holdSignal: featureHoldSignal,
                                    selection: nav?.selected ?? "", runtime: runtime,
                                    slotIndex: all.firstIndex { $0.id == CmsAppTabID.feature } ?? 0,
                                    buttonCount: all.count,
                                    selectRoot: roots.featureSlug == nil ? nil : selectFeature)
        }
    }

    /// The tab's label. Its identifier reaches the bar's button
    /// (`tabbar.<slug>`, for UI tests); VoiceOver's label, trait and
    /// "1 of 3" stay the system's.
    @ViewBuilder
    private func tabLabel(_ tab: AppTab) -> some View {
        if case .feature = tab.kind, let hold = featureLook?.hold {
            // The disc is drawn over this tab and hidden from VoiceOver, so the
            // hold is offered here as a named action ("WAC out").
            Label { Text(tab.title) } icon: { featureIcon(tab) }
                .accessibilityIdentifier(tab.accessibilityIdentifier)
                .accessibilityAction(named: Text(hold.label)) { featureHoldSignal += 1 }
        } else if case .feature = tab.kind {
            Label { Text(tab.title) } icon: { featureIcon(tab) }
                .accessibilityIdentifier(tab.accessibilityIdentifier)
        } else if let open = tab.openImage {
            Label { Text(tab.title) } icon: {
                Image(systemName: nav?.selected == tab.id ? open : tab.systemImage).environment(\.symbolVariants, .none)
            }
            .accessibilityIdentifier(tab.accessibilityIdentifier)
        } else {
            Label(tab.title, systemImage: tab.systemImage)
                .accessibilityIdentifier(tab.accessibilityIdentifier)
        }
    }

    /// The reserved tab's icon. With no title (a bottom bar, `featureTitle`) the
    /// bar names the button by its image, and an SF Symbol's own name for it reads
    /// "Circle inside a filled circle": there the icon is the symbol drawn once per
    /// label, carrying the label (`CmsFeatureTabIcon`). A sidebar shows the title.
    private func featureIcon(_ tab: AppTab) -> Image {
        if tab.title.isEmpty, let drawn = CmsFeatureTabIcon.image(symbol: tab.systemImage, label: featureLook?.label ?? "") {
            return Image(uiImage: drawn)
        }
        return Image(systemName: tab.systemImage)
    }

    private func badge(_ tab: AppTab) -> String? {
        switch tab.kind {
        case .site(let site): return site.item.badgeText(runtime: runtime)
        case .hostScreen(_, let resolved): return resolved.item.badgeText(runtime: runtime)
        case .host(let host): return host.badge
        case .feature: return nil
        }
    }

    @ViewBuilder
    private func customShellTabContent(_ tab: AppTab) -> some View {
        switch tab.kind {
        case .site(let site):
            customShellPageView(slug: site.pageSlug, params: [:], tabID: tab.id)
        case .hostScreen(let screen, _):
            customShellHostView(screen: screen, tabID: tab.id)
        case .host(let host):
            host.content()
        case .feature:
            Color.clear.accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func customShellPageView(slug: String, params: [String: String], tabID: String) -> some View {
        let isSelected = nav?.selected == tabID
        let isVisible = isSelected && !isCoveredByOverlay
        if let override = pageScreenOverrides[slug] {
            override(CmsPageScreenContext(
                slug: slug,
                page: page(slug),
                params: params,
                isVisible: isVisible,
                controller: controller,
                chrome: chrome,
                runtime: runtime
            ))
        } else {
            pageStack(slug, tabID: tabID, isVisible: isVisible)
        }
    }

    @ViewBuilder
    private func customShellHostView(screen: CmsHostScreen, tabID: String) -> some View {
        let isSelected = nav?.selected == tabID
        let isVisible = isSelected && !isCoveredByOverlay
        let ctx = CmsHostScreenContext(
            route: screen.id,
            params: [:],
            isVisible: isVisible,
            isPushed: false,
            controller: controller,
            chrome: chrome,
            runtime: runtime
        )
        if screen.managesOwnNavigationBar {
            screen.content(ctx)
        } else {
            NavigationStack(path: pathBinding(tabID)) {
                screen.content(ctx)
                    .navigationDestination(for: CmsAppRoute.self) { route in
                        destination(route, isVisible: isVisible)
                    }
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        let isSelected = nav?.selected == tab.id
        let isVisible = isSelected && !isCoveredByOverlay
        Group {
            switch tab.kind {
            case .site(let site):
                if let override = pageScreenOverrides[site.pageSlug] {
                    override(CmsPageScreenContext(
                        slug: site.pageSlug,
                        page: page(site.pageSlug),
                        params: [:],
                        isVisible: isVisible,
                        controller: controller,
                        chrome: chrome,
                        runtime: runtime
                    ))
                } else {
                    pageStack(site.pageSlug, tabID: tab.id, isVisible: isVisible)
                }
            case .hostScreen(let screen, _):
                let ctx = CmsHostScreenContext(
                    route: screen.id,
                    params: [:],
                    isVisible: isVisible,
                    isPushed: false,
                    controller: controller,
                    chrome: chrome,
                    runtime: runtime
                )
                let rootView = Group {
                    if screen.managesOwnNavigationBar {
                        screen.content(ctx)
                    } else {
                        NavigationStack(path: pathBinding(tab.id)) {
                            screen.content(ctx)
                                .navigationDestination(for: CmsAppRoute.self) { route in
                                    destination(route, isVisible: isVisible)
                                }
                        }
                    }
                }
                if screen.keepAlive {
                    CmsFrozenTabSizeLayout(isActive: isVisible) {
                        CmsHiddenTabHold(isShown: isVisible) {
                            rootView
                        }
                        .equatable()
                    }
                    .environment(\.cmsSiteTheme, runtime.drawnTheme)
                } else {
                    rootView
                        .environment(\.cmsSiteTheme, runtime.drawnTheme)
                }
            case .host(let host):
                NavigationStack(path: hostPathBinding(tab.id)) {
                    host.content()
                }
                // The host's own screens can draw in the site's list style.
                .environment(\.cmsSiteTheme, runtime.drawnTheme)
            case .feature:
                if let slug = roots.featureSlug {
                    pageStack(slug, tabID: tab.id, isVisible: isVisible)
                } else {
                    Color.clear.accessibilityHidden(true)
                }
            }
        }
        .environment(\.screenIsShown, isVisible)
        .environment(\.cmsShellChrome, chrome)
        .onAppear { if nav?.selected != tab.id, isUnderMore(tab.id) { selection.wrappedValue = tab.id } }
        .modifier(CmsTabPageTint(runtime: runtime))
        .modifier(CmsAccessoryStrip(accessory: hidesBar(tab.id) ? nil : tabBar?.accessory, runtime: runtime))
        // The page-level overlays the shared runtime drives: drawn in the
        // selected tab only, so a drawer opens once, over that tab's pages.
        .overlay(alignment: .bottomTrailing) {
            if isSelected { CmsFloatingChatHost(runtime: runtime) }
        }
    }

    /// A tab's first page, or what the host puts in its place (`cmsTabSource`), and the pages opened from it.
    private func pageStack(_ slug: String, tabID: String, isVisible: Bool) -> some View {
        NavigationStack(path: pathBinding(tabID)) {
            Group {
                if let tabSource, tabSource.root == slug {
                    tabSource.content
                } else {
                    pageView(slug, isRoot: true, scrollSignal: scrollSignals[tabID] ?? 0)
                }
            }
            .environment(\.cmsOverTabBar, tabBar != nil)
            .navigationDestination(for: CmsAppRoute.self) { route in
                destination(route, isVisible: isVisible)
                    .toolbar(hidesBar(tabID) ? .hidden : .automatic, for: .tabBar)
                    .environment(\.cmsOverTabBar, tabBar != nil && !hidesBar(tabID))
            }
        }
    }

    /// A pushed route: a record form opened as a page, a registered native host
    /// screen, a section shell list, or a CMS site page.
    @ViewBuilder
    private func destination(_ route: CmsAppRoute, isVisible: Bool) -> some View {
        if let id = route.formID {
            if let make = runtime.formPages[id] { make() } else { EmptyView() }
        } else if let hostRoute = route.hostRoute, let screen = hostScreensByID[hostRoute] {
            let ctx = CmsHostScreenContext(
                route: hostRoute,
                params: route.params,
                isVisible: isVisible,
                isPushed: true,
                controller: controller,
                chrome: chrome,
                runtime: runtime
            )
            screen.content(ctx)
                .environment(\.screenIsShown, isVisible)
                .environment(\.cmsShellChrome, chrome)
                .environment(\.cmsSiteTheme, runtime.drawnTheme)
        } else if let shell = page(route.pageSlug), CmsAppSection.isSectionShell(shell, siteShellId: loader.shellPageId) {
            CmsAppSectionListView(
                shell: shell,
                allPages: loader.allPages,
                openableSlugs: openableSlugs,
                open: { open($0) },
                isTabRoot: { slug in nav?.rootSlugs.values.contains(slug) == true || slug == landingPage?.slug },
                runtime: runtime
            )
        } else {
            pageView(route.pageSlug, isRoot: false, scrollSignal: 0)
        }
    }

    /// Record forms opened as pages (CmsMasthead.swift) push onto the
    /// selected tab's own stack, so the system's back and swipe return.
    private func installFormPages() {
        runtime.sitePage = { slug in AnyView(pageView(slug, isRoot: false, scrollSignal: 0)) }
        runtime.pushFormPage = { id, make in
            let route = CmsAppRoute(pageSlug: "", formID: id)
            if var state = nav {
                // A host tab's stack is the host's own: the form opens as a sheet there.
                guard state.stackManagedTabIDs.contains(state.selected) else { return false }
                runtime.formPages[id] = make
                state.paths[state.selected, default: []].append(route)
                nav = state
            } else {
                runtime.formPages[id] = make
                singlePath.append(route)
            }
            // The stack now owns the page. A sheet fallback still needs its drawer.
            runtime.closeDrawer()
            return true
        }
        runtime.returnToPushedPage = { slug in
            if var state = nav {
                guard let path = state.paths[state.selected],
                      let kept = CmsAppRoute.returning(to: slug, in: path) else { return false }
                state.paths[state.selected] = kept
                nav = state
            } else {
                guard let kept = CmsAppRoute.returning(to: slug, in: singlePath) else { return false }
                singlePath = kept
            }
            return true
        }
        runtime.drawnPage = { slug in
            shellSupportPage(slug).map { page in
                AnyView(CmsPageBody(page: page, runtime: runtime, designController: loader.designController, edgeSwipeEnabled: false,
                                    hostsPageOverlays: false, showsDesignTools: false, hidesTopEdgeEffect: false))
            }
        }
        runtime.closePushedPage = { slug in
            if var state = nav {
                guard let path = state.paths[state.selected], let left = CmsAppRoute.leaving(slug, in: path) else { return false }
                state.paths[state.selected] = left
                nav = state
            } else {
                guard let left = CmsAppRoute.leaving(slug, in: singlePath) else { return false }
                singlePath = left
            }
            return true
        }
        runtime.closeFormPage = { id, parent in
            if var state = nav {
                for (tab, path) in state.paths {
                    if let remaining = CmsAppRoute.closingForm(id, in: path, dismissingParent: parent) {
                        state.paths[tab] = remaining
                    }
                }
                nav = state
            } else if let remaining = CmsAppRoute.closingForm(id, in: singlePath, dismissingParent: parent) {
                singlePath = remaining
            }
            runtime.formPages[id] = nil
        }
    }

    private func pageHasInlineOfflineHost(_ page: CmsPage) -> Bool {
        if let mh = page.masthead?.objectValue {
            let style = CmsMasthead.style(runtime.themeConfig, named: mh.string("style"))
                .placingTitle(mh.string("titlePlacement"))
            if !style.titleInBar { return true }
        }
        return (page.blocks?.allBlocks() ?? []).contains { block in
            if block.type == "masthead" {
                let style = CmsMasthead.style(runtime.themeConfig, named: block.props.string("style"))
                    .placingTitle(block.id == CmsMasthead.pageBlockId ? block.props.string("titlePlacement") : nil)
                return !style.titleInBar
            }
            guard block.type == "cards", block.frame?.bleed == true,
                  let items = block.props["items"]?.arrayValue else { return false }
            return items.contains { $0.objectValue?["card"]?.objectValue?["accessory"]?.objectValue != nil }
        }
    }

    @ViewBuilder
    private func pageView(_ slug: String, isRoot: Bool, scrollSignal: Int) -> some View {
        if let page = page(slug) {
            let hasInlineOfflineHost = pageHasInlineOfflineHost(page)
            CmsPageBody(
                page: page,
                runtime: runtime,
                designController: loader.designController,
                // A tab's root page has no back swipe to keep, so a page with
                // a side region opens it by the edge swipe (the strip only
                // shows where there is a region); a pushed page keeps the edge.
                edgeSwipeEnabled: isRoot,
                pushedPage: !isRoot,
                hostsPageOverlays: false,
                showsDesignTools: showsDeveloperTools,
                scrollToTopSignal: scrollSignal,
                onHostRefresh: hostModules.isEmpty ? nil : { await moduleCoordinator.refreshActive(runtime: runtime) }
            )
            .navigationBarTitleDisplayMode(isRoot ? .large : .inline)
            .toolbar {
                if !hasInlineOfflineHost {
                    CmsOfflineToolbarContent(
                        runtime: runtime,
                        connectivity: runtime.connectivity,
                        outbox: runtime.outbox
                    )
                }
                // The tab bar's toolbar blocks (a bell, the account avatar) on each
                // tab's first page, where a website keeps them in its top bar.
                if isRoot, !toolbarBlocks.isEmpty {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ForEach(toolbarBlocks, id: \.id) { block in
                            CmsBlockRegistry.render(block, axis: .horizontal)
                                // The navigation bar is outside CmsPageBody, which hands the
                                // runtime to the blocks inside it: without this a block reading
                                // it stopped the app (wac for business, 3 November 2026).
                                .environmentObject(runtime)
                        }
                    }
                }
            }
            .onAppear { loader.applyPageContext(page) }
        } else {
            ContentUnavailableView("Page unavailable", systemImage: "doc.questionmark")
        }
    }

    // MARK: No tab bar

    private var singleStack: some View {
        let isVisible = !isCoveredByOverlay
        return NavigationStack(path: $singlePath) {
            Group {
                if let landing = landingPage {
                    pageView(landing.slug, isRoot: true, scrollSignal: 0)
                } else {
                    ContentUnavailableView("No pages", systemImage: "doc")
                }
            }
            .navigationDestination(for: CmsAppRoute.self) { route in
                destination(route, isVisible: isVisible)
            }
        }
        .environment(\.screenIsShown, isVisible)
        .environment(\.cmsShellChrome, chrome)
        .overlay(alignment: .bottomTrailing) { CmsFloatingChatHost(runtime: runtime) }
        .overlay { CmsDrawerOverlay(runtime: runtime) }
    }
}

// MARK: - System behaviours

/// iOS 26's bottom accessory and the bar shrinking on scroll.
@available(iOS 18, *)
private struct CmsTabBarSystemBehaviours: ViewModifier {
    let accessory: CmsBlock?
    /// The shell's floating chat, when it is the accessory.
    let chat: CmsBlock?
    let minimizeOnScroll: Bool
    let runtime: CmsRuntime

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            let minimizing = content.tabBarMinimizeBehavior(minimizeOnScroll ? .onScrollDown : .never)
            if let accessory {
                minimizing.tabViewBottomAccessory {
                    CmsBlockView(block: accessory, axis: .horizontal)
                        .environmentObject(runtime)
                        .padding(.horizontal, 12)
                }
            } else if let chat {
                minimizing.tabViewBottomAccessory {
                    CmsChatAccessory(block: chat, runtime: runtime)
                }
            } else {
                minimizing
            }
        } else {
            content
        }
    }
}

/// Before iOS 26, the accessory shows in a plain strip just above the bar, in
/// each tab. On iOS 26 the system's accessory holds it instead.
private struct CmsAccessoryStrip: ViewModifier {
    let accessory: CmsBlock?
    let runtime: CmsRuntime

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
        } else if let accessory {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                CmsBlockView(block: accessory, axis: .vertical)
                    .environmentObject(runtime)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        } else {
            content
        }
    }
}

/// Trailing navigation bar offline/sync indicator that only emits a `ToolbarItem`
/// when offline or syncing, avoiding an empty Liquid Glass toolbar capsule online.
private struct CmsOfflineToolbarContent: ToolbarContent {
    @ObservedObject var runtime: CmsRuntime
    @ObservedObject var connectivity: CmsConnectivityMonitor
    @ObservedObject var outbox: CmsOfflineOutbox

    var body: some ToolbarContent {
        if !connectivity.isOnline || outbox.pendingCount > 0 || outbox.failedCount > 0 {
            ToolbarItem(placement: .topBarTrailing) {
                CmsOfflineStatusButton(
                    runtime: runtime,
                    connectivity: connectivity,
                    outbox: outbox,
                    size: 30
                )
            }
        }
    }
}

#endif
