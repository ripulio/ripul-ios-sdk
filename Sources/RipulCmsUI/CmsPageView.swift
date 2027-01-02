import Combine
import SwiftUI

/// Public entry point: renders a CMS page natively from its JSON definition —
/// the same definition the web renderer interprets, no web views involved.
///
/// ```swift
/// CmsPageView(
///     cmsId: "cms_abc",
///     pageSlug: "home",
///     clientConfig: CmsClientConfig(getToken: { authToken.token })
/// )
/// ```
/// Syncs host-supplied datasets into `CmsRuntime`, using an `O(1)` integer revision
/// key when supplied so large lists skip deep array equality checks on every parent render.
private struct CmsHostDataSyncModifier: ViewModifier {
    let hostData: [String: [[String: CmsJSON]]]
    let revision: Int?
    let key: String
    let runtime: CmsRuntime

    func body(content: Content) -> some View {
        if let revision {
            content.onSettledChange(of: revision) { _ in
                ChatSlideProbe.afterSlide(key) {
                    runtime.applyHostData(hostData)
                }
            }
        } else {
            content.onSettledChange(of: hostData) { next in
                ChatSlideProbe.afterSlide(key) {
                    runtime.applyHostData(next)
                }
            }
        }
    }
}

/// A page pushed onto a host `NavigationStack` from a `CmsPageView`.
public struct CmsPageRoute: Hashable {
    public let pageSlug: String
    public let loaderID: UUID
}

public struct CmsPageView: View {
    public let cmsId: String
    public let pageSlug: String?

    @StateObject private var loader: CmsPageLoader
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cmsIsRaised) private var isRaised
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cmsPhoneColorMode) private var phoneColorMode
    @Environment(\.cmsThemePlatform) private var themePlatform
    @StoredDefault private var storedColorMode: String
    private var chosenColorMode: CmsColorMode? { phoneColorMode.map(\.chosen) ?? CmsColorMode(rawValue: storedColorMode) }
    private var navigationPath: Binding<NavigationPath>?
    private var initialSelections: [String: [[String: CmsJSON]]]
    private var embeddedInScrollView: Bool
    private var embeddedPadding: EdgeInsets?
    private var authReady: Bool
    private var reloadSignal: Int
    private var onDrillNavigation: ((String, CmsRuntime) -> Void)?
    private var hostData: [String: [[String: CmsJSON]]]
    private var hostDataRevision: Int?
    private var hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)?
    private var hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    private var onHostRefresh: (() async -> Void)?
    private var sectionOrder: [String]
    private var hiddenSections: Set<String>
    private var foldedSections: Set<String>
    private var onSectionLayoutChange: (@MainActor ([String], Set<String>, Set<String>) -> Void)?
    private var sectionLayoutStoragePrefix: String?
    private var showsDesignTools: Bool?
    private var scrollPerfPath: String?
    private var managesNavigationTitle: Bool
    private var hidesTopEdgeEffect: Bool
    private var ignoresTopSafeArea: Bool
    private var userRole: String?
    private var scrollToRow: CmsRuntime.ScrollToRowRequest?

    /// Visitor mode: a site key's PUBLISHABLE key. When set, the page loads
    /// as an anonymous portal visitor — the definition comes from the site-key
    /// validate response's embedded config (never /admin), queries run with
    /// the site-key session token, and requiresAuth pages are hidden.
    public var visitorSiteKey: String?

    /// Host exit hook: called when the reader swipes in from the LEFT edge
    /// and the portal has no use for it (no left panel, or its drawer is
    /// already open) — the "delegate up" of edge ownership. Hosts presenting
    /// the portal full screen dismiss here. nil = unclaimed swipes no-op.
    public var onEdgeExit: (() -> Void)?

    /// Whether the portal owns the SCREEN EDGES for its own drawer / edge
    /// navigation. Default true (standalone portal). Set false when the page
    /// is pushed inside a host that owns navigation (e.g. WAC opening a page
    /// from its own slide-out sidebar): the CMS then leaves both screen edges
    /// alone, so the host's edge-swipe and the nav-controller back-swipe keep
    /// working instead of the CMS drawer hijacking the left edge.
    public var edgeSwipeEnabled: Bool

    /// Where this CMS page draws its colours and typography from (`.site` default,
    /// or `.host` to inherit live from the embedding app's `RipulTheme`).
    public var themeSource: CmsThemeSource

    /// - Parameters:
    ///   - cmsId: The CMS definition id.
    ///   - pageSlug: Page to render; nil renders the definition's first page.
    ///   - clientConfig: Auth + base URL, following the SDK's injected-token pattern.
    ///   - themeSource: `.site` (standalone portal theme) or `.host` (inherit host `RipulTheme` live).
    public init(
        cmsId: String,
        pageSlug: String? = nil,
        clientConfig: CmsClientConfig,
        visitorSiteKey: String? = nil,
        onEdgeExit: (() -> Void)? = nil,
        edgeSwipeEnabled: Bool = true,
        themeSource: CmsThemeSource = .site,
        navigationPath: Binding<NavigationPath>? = nil,
        initialSelections: [String: [[String: CmsJSON]]] = [:],
        embeddedInScrollView: Bool = false,
        embeddedPadding: EdgeInsets? = nil,
        authReady: Bool = true,
        reloadSignal: Int = 0,
        onDrillNavigation: ((String, CmsRuntime) -> Void)? = nil,
        hostData: [String: [[String: CmsJSON]]] = [:],
        hostDataRevision: Int? = nil,
        hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)? = nil,
        hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:],
        onHostRefresh: (() async -> Void)? = nil,
        sectionOrder: [String] = [],
        hiddenSections: Set<String> = [],
        foldedSections: Set<String> = [],
        onSectionLayoutChange: (@MainActor ([String], Set<String>, Set<String>) -> Void)? = nil,
        sectionLayoutStoragePrefix: String? = nil,
        showsDesignTools: Bool? = nil,
        scrollPerfPath: String? = nil,
        managesNavigationTitle: Bool = true,
        hidesTopEdgeEffect: Bool = true,
        ignoresTopSafeArea: Bool = true,
        bundledSnapshot: Data? = nil,
        enableOfflineSnapshotCache: Bool = false,
        fallbackPage: CmsPage? = nil,
        scrollToRow: CmsRuntime.ScrollToRowRequest? = nil
    ) {
        self.cmsId = cmsId
        self.pageSlug = pageSlug
        self.visitorSiteKey = visitorSiteKey
        self.onEdgeExit = onEdgeExit
        self.edgeSwipeEnabled = edgeSwipeEnabled
        self.themeSource = themeSource
        self.navigationPath = navigationPath
        self.initialSelections = initialSelections
        self.embeddedInScrollView = embeddedInScrollView
        self.embeddedPadding = embeddedPadding
        self.authReady = authReady
        self.reloadSignal = reloadSignal
        self.onDrillNavigation = onDrillNavigation
        self.hostData = hostData
        self.hostDataRevision = hostDataRevision
        self.hostActionHandler = hostActionHandler
        self.hostSlots = hostSlots
        self.onHostRefresh = onHostRefresh
        self.sectionOrder = sectionOrder
        self.hiddenSections = hiddenSections
        self.foldedSections = foldedSections
        self.onSectionLayoutChange = onSectionLayoutChange
        self.sectionLayoutStoragePrefix = sectionLayoutStoragePrefix
        self.showsDesignTools = showsDesignTools
        self.scrollPerfPath = scrollPerfPath
        self.managesNavigationTitle = managesNavigationTitle
        self.hidesTopEdgeEffect = hidesTopEdgeEffect
        self.ignoresTopSafeArea = ignoresTopSafeArea
        self.userRole = clientConfig.userRole
        self.scrollToRow = scrollToRow
        _storedColorMode = StoredDefault(wrappedValue: "", CmsColorMode.key(cmsId))
        _loader = StateObject(wrappedValue: CmsPageLoader(
            cmsId: cmsId,
            clientConfig: clientConfig,
            visitorSiteKey: visitorSiteKey,
            themeSource: themeSource,
            initialPageSlug: pageSlug,
            bundledSnapshot: bundledSnapshot,
            enableOfflineSnapshotCache: enableOfflineSnapshotCache,
            fallbackPage: fallbackPage,
            initialHostData: hostData,
            initialScrollToRow: scrollToRow
        ))
    }

    public var body: some View {
        let _ = updateHostCallbacks()
        Group {
            if !authReady {
                CmsPageLoadStatusView(state: .loading) {
                    if authReady { loader.load(pageSlug: pageSlug) }
                }
            } else {
                switch loader.state {
                case _ where loader.update != nil:
                    if let update = loader.update { CmsAppUpdateView(update: update, runtime: loader.runtime) }
                case .idle, .loading, .error, .noAccess:
                    CmsPageLoadStatusView(state: loader.state) { loader.load(pageSlug: pageSlug) }
                case .loaded(let page):
                    CmsPageBody(
                        page: page,
                        runtime: loader.runtime,
                        designController: loader.designController,
                        edgeSwipeEnabled: edgeSwipeEnabled,
                        onEdgeExit: onEdgeExit,
                        hostsPageOverlays: !embeddedInScrollView,
                        showsDesignTools: showsDesignTools ?? (!embeddedInScrollView && themeSource != .host),
                        embeddedInScrollView: embeddedInScrollView,
                        embeddedPadding: embeddedPadding,
                        onHostRefresh: {
                            await loader.refreshDefinitionNow(pageSlug: pageSlug)
                            if let onHostRefresh {
                                await onHostRefresh()
                            }
                        },
                        scrollPerfPath: scrollPerfPath,
                        managesNavigationTitle: managesNavigationTitle,
                        hidesTopEdgeEffect: hidesTopEdgeEffect,
                        ignoresTopSafeArea: ignoresTopSafeArea
                    )
                    .environment(\.cmsLoadingView, nil).environment(\.cmsFailureView, nil)
                }
            }
        }
        // A site that forces light or dark: its content and the chrome agree.
        .modifier(CmsSiteColorScheme(runtime: loader.runtime, ownsWindow: false))
        .environment(\.calendar, CmsCalendar.current) // its date pickers count as its words do
        .onAppear {
            syncHostBridge()
            loader.updateHostUserRole(userRole, hasAccount: authReady)
            loader.runtime.updateEffectiveDark(colorScheme == .dark)
            loader.runtime.updateRaised(isRaised)
            loader.runtime.updateColorMode(chosenColorMode)
            loader.runtime.show(as: themePlatform)
            loader.runtime.seedInitialSelections(initialSelections)
            if authReady {
                loader.load(pageSlug: pageSlug)
            }
        }
        .onChange(of: scenePhase) { _, phase in loader.sceneChanged(phase) }
        .onChange(of: userRole) { _, newRole in
            loader.updateHostUserRole(newRole, hasAccount: authReady)
        }
        .modifier(CmsHostDataSyncModifier(
            hostData: hostData,
            revision: hostDataRevision,
            key: "cmsHostData.\(cmsId).\(pageSlug ?? "")",
            runtime: loader.runtime
        ))
        .onChange(of: sectionOrder) { _, next in loader.runtime.applySectionOrder(next) }
        .onChange(of: hiddenSections) { _, next in loader.runtime.applyHiddenSections(next) }
        .onChange(of: foldedSections) { _, next in loader.runtime.applyFoldedSections(next) }
        .onChange(of: scrollToRow) { _, next in
            if loader.runtime.scrollToRow != next { loader.runtime.scrollToRow = next }
        }
        .onChange(of: authReady) { _, ready in
            guard ready else { return }
            loader.runtime.seedInitialSelections(initialSelections)
            switch loader.state {
            case .idle, .error:
                loader.load(pageSlug: pageSlug)
            case .loaded:
                loader.load(pageSlug: pageSlug)
                loader.runtime.retryFailedQueries()
            case .loading, .noAccess:
                break
            }
        }
        .onChange(of: reloadSignal) { _, _ in
            guard authReady else { return }
            switch loader.state {
            case .idle, .error:
                loader.load(pageSlug: pageSlug)
            case .loaded:
                loader.refreshDefinitionIfStale(pageSlug: pageSlug, force: true)
                loader.runtime.refreshLoadedQueries()
            case .loading, .noAccess:
                break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, authReady else { return }
            loader.runtime.tryAgain()
            loader.refreshDefinitionIfStale(pageSlug: pageSlug, minInterval: 15)
        }
        .modifier(CmsReturnSync(runtime: loader.runtime) { [weak loader] in loader?.loadedPage })
        .onChange(of: colorScheme) { _, newScheme in
            loader.runtime.updateEffectiveDark(newScheme == .dark)
        }
        .onChange(of: isRaised) { _, isRaised in loader.runtime.updateRaised(isRaised) }
        .onChange(of: chosenColorMode) { _, chosen in loader.runtime.updateColorMode(chosen) }
        .onChange(of: themePlatform) { _, platform in loader.runtime.show(as: platform) }
        .onChange(of: RipulTheme.version) { _, _ in
            if themeSource == .host {
                loader.runtime.rebuildTheme()
            }
        }
        // Native routing: when embedded inside a host NavigationStack (via
        // `navigationPath`), push detail pages onto the stack with native back
        // swipe and nav bar; navigating to the root slug pops back to the list.
        // When `onDrillNavigation` is supplied (e.g. an embedded list inside a
        // host scroll view), hand routing straight to the host.
        // Otherwise swap the rendered page in place (SPA reading).
        .onReceive(loader.runtime.$pendingNavigation) { navigation in
            guard let navigation else { return }
            loader.runtime.pendingNavigation = nil
            if let onDrillNavigation {
                onDrillNavigation(navigation.pageSlug, loader.runtime)
            } else if let navigationPath {
                let rootSlug = pageSlug ?? loader.availablePages.first?.slug
                if navigation.pageSlug == rootSlug {
                    navigationPath.wrappedValue = NavigationPath()
                } else if loader.page(forSlug: navigation.pageSlug) != nil {
                    navigationPath.wrappedValue.append(CmsPageRoute(pageSlug: navigation.pageSlug, loaderID: loader.id))
                }
            } else {
                loader.show(pageSlug: navigation.pageSlug)
            }
        }
        .onReceive(loader.runtime.$pendingPop) { pop in
            guard pop != nil else { return }
            loader.runtime.pendingPop = nil
            if let navigationPath, !navigationPath.wrappedValue.isEmpty {
                navigationPath.wrappedValue.removeLast()
            }
        }
        .modifier(CmsPushedDestinationModifier(enabled: navigationPath != nil, loader: loader))
        .modifier(CmsSectionEditorPresenter(runtime: loader.runtime, page: loader.loadedPage))
    }

    private func updateHostCallbacks() {
        loader.runtime.onHostAction = hostActionHandler
        loader.runtime.hostSlots = hostSlots
        loader.runtime.onSectionLayoutChange = onSectionLayoutChange
        loader.runtime.sectionLayoutStoragePrefix = sectionLayoutStoragePrefix
    }

    private func syncHostBridge() {
        updateHostCallbacks()
        if !hostData.isEmpty {
            loader.runtime.applyHostData(hostData)
        }
        if loader.runtime.scrollToRow != scrollToRow {
            loader.runtime.scrollToRow = scrollToRow
        }
        syncSectionLayout()
    }

    private func syncSectionLayout() {
        if !sectionOrder.isEmpty || !hiddenSections.isEmpty || !foldedSections.isEmpty {
            loader.runtime.applySectionLayout(order: sectionOrder, hidden: hiddenSections, folded: foldedSections)
        }
    }
}

extension CmsPageView {
    /// A page of a site the app already holds: there from the first frame, with nothing fetched for it.
    package init(ready: CmsReadySite, pageSlug: String, clientConfig: CmsClientConfig, edgeSwipeEnabled: Bool = true,
         hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)? = nil,
         hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:], showsDesignTools: Bool? = nil) {
        self.init(cmsId: ready.id, pageSlug: pageSlug, clientConfig: clientConfig, visitorSiteKey: ready.key,
                  edgeSwipeEnabled: edgeSwipeEnabled, hostActionHandler: hostActionHandler, hostSlots: hostSlots,
                  showsDesignTools: showsDesignTools)
        _loader = StateObject(wrappedValue: CmsPageLoader(ready: ready, pageSlug: pageSlug, clientConfig: clientConfig))
    }
}

private struct CmsPushedDestinationModifier: ViewModifier {
    let enabled: Bool
    let loader: CmsPageLoader

    func body(content: Content) -> some View {
        if enabled {
            content.navigationDestination(for: CmsPageRoute.self) { route in
                CmsPushedPageView(loader: loader, pageSlug: route.pageSlug)
            }
        } else {
            content
        }
    }
}

/// A CMS page pushed onto a host `NavigationStack`: shares the parent
/// `CmsPageLoader`'s runtime (queries, selections, theme) while displaying the
/// native iOS navigation bar, inline dynamic title, back swipe, and toolbar.
private struct CmsPushedPageView: View {
    @ObservedObject var loader: CmsPageLoader
    let pageSlug: String

    var body: some View {
        if let page = loader.page(forSlug: pageSlug) {
            CmsPageBody(
                page: page,
                runtime: loader.runtime,
                designController: loader.designController,
                edgeSwipeEnabled: false,
                pushedPage: true,
                hostsPageOverlays: true,
                showsDesignTools: false
            )
            .background {
                if loader.runtime.themeSource == .host, page.blocks?.containerFrame?.background == nil {
                    loader.runtime.theme.surfaceMuted.ignoresSafeArea()
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            #endif
            .onAppear {
                loader.applyPageContext(page)
            }
        } else {
            ContentUnavailableView("Page unavailable", systemImage: "doc.questionmark")
        }
    }
}

private struct CmsLoadingViewKey: EnvironmentKey {
    static let defaultValue: (() -> AnyView)? = nil
}

private struct CmsFailureViewKey: EnvironmentKey {
    static let defaultValue: ((CmsLoadFailure) -> AnyView)? = nil
}

extension EnvironmentValues {
    var cmsLoadingView: (() -> AnyView)? {
        get { self[CmsLoadingViewKey.self] }
        set { self[CmsLoadingViewKey.self] = newValue }
    }
    var cmsFailureView: ((CmsLoadFailure) -> AnyView)? {
        get { self[CmsFailureViewKey.self] }
        set { self[CmsFailureViewKey.self] = newValue }
    }
}

/// A site that couldn't be opened, as at an app's first start with no signal (`cmsFailureView`).
public struct CmsLoadFailure {
    /// What went wrong, in words for a person.
    public let message: String
    /// Tries again. Nil for somebody who isn't let in, where that is no help.
    public let retry: (() -> Void)?
}

public extension View {
    /// Custom view (such as a branded splash screen) shown by `CmsAppView` and
    /// `CmsPageView` while the site definition is loading instead of the
    /// default progress spinner. It is for that first load only: whatever
    /// loads inside the site once it is up, a sheet with a page of its own say,
    /// never shows it. `cmsFailureView` is the same for a site that can't be opened.
    func cmsLoadingView<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        environment(\.cmsLoadingView) { AnyView(content()) }
    }

    /// An app's own page for a site that couldn't be opened, in its look and its words, in place of the standard one: the site
    /// isn't there to say how it looks. For the first load only, as `cmsLoadingView` is (SDK 0.10.35).
    func cmsFailureView<Content: View>(@ViewBuilder _ content: @escaping (CmsLoadFailure) -> Content) -> some View {
        environment(\.cmsFailureView) { AnyView(content($0)) }
    }
}

/// Every state but `.loaded`: the spinner (or host-provided `.cmsLoadingView`),
/// a failure with Retry, or the access message (or `.cmsFailureView`). Shared by `CmsPageView` and `CmsAppView`.
struct CmsPageLoadStatusView: View {
    let state: CmsPageLoader.State
    let retry: () -> Void
    @Environment(\.cmsLoadingView) private var customLoadingView
    @Environment(\.cmsFailureView) private var customFailureView

    var body: some View {
        Group {
            switch state {
            case .idle, .loading, .loaded:
                if let customLoadingView {
                    customLoadingView()
                } else {
                    ProgressView("Loading page…")
                }
            case .error(let message) where customFailureView != nil:
                customFailureView?(CmsLoadFailure(message: message, retry: retry))
            case .noAccess(let message) where customFailureView != nil:
                customFailureView?(CmsLoadFailure(message: message, retry: nil))
            case .error(let message):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Retry", action: retry)
                }
                .padding()
            case .noAccess(let message):
                VStack(spacing: 12) {
                    Image(systemName: "lock.circle")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("No access")
                        .font(.headline)
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A loaded page: its blocks in a scroll view, with the page-level overlays
/// (design pill, floating chat, drawer, edge strips). `CmsPageView` draws the
/// loader's current page with it; `CmsAppView` draws each tab's pages with it,
/// leaving the screen edges to the navigation stack and drawing the drawer and
/// floating chat once per tab (`hostsPageOverlays: false`).
struct CmsPageBody: View {
    /// The page as it is viewed: its masthead (CmsMasthead.swift) put first.
    private let page: CmsPage
    let runtime: CmsRuntime
    let designController: CmsDesignController?
    var edgeSwipeEnabled: Bool
    /// Known by the app's stack. A host embedding an individual page can
    /// leave this unspecified and use its own presentation environment.
    let pushedPage: Bool?
    var onEdgeExit: (() -> Void)?
    var hostsPageOverlays = true
    var showsDesignTools = true
    /// Bumped to scroll the page back to its top (a re-tap of its tab).
    var scrollToTopSignal = 0
    /// When true, renders blocks directly without wrapping in an outer `ScrollView`
    /// so the page can sit cleanly inside a parent screen's own `ScrollView`.
    var embeddedInScrollView = false
    /// Optional explicit outer padding override when `embeddedInScrollView` is true
    /// (for example `EdgeInsets()` when the embedding host already wraps the view in a padded card).
    var embeddedPadding: EdgeInsets? = nil
    /// Optional async hook invoked alongside `runtime.refreshLoadedQueries()` on pull-to-refresh.
    var onHostRefresh: (() async -> Void)? = nil
    /// Optional scroll-performance path (e.g. `"home"`, `"machine"`). When set on iOS 18+,
    /// holds background list updates while scrolling (`ChatSlideProbe.holdForScroll`) and
    /// records `[LISTPERF] <path>` / `[LISTHITCH] <path>` frames via `NativeChatScrollFrames`.
    var scrollPerfPath: String? = nil
    var managesNavigationTitle: Bool = true
    var hidesTopEdgeEffect: Bool = true
    var ignoresTopSafeArea: Bool = true

    @State private var showDiagnostics = false
    @StateObject private var scrollTracker = CmsScrollTracker()
    @State private var floatingFrame: CGRect = .zero
    @Environment(\.ripulBottomBarFrame) private var bottomBarFrame
    @Environment(\.cmsOverTabBar) private var overTabBar
    @Environment(\.cmsViewportWidth) private var viewportWidth
    @Environment(\.cmsViewportHeight) private var viewportHeight
    @Environment(\.ripulPhone) private var phone
    #if os(iOS)
    @Environment(\.cmsBackArrow) private var backArrow
    #endif

    init(page: CmsPage, runtime: CmsRuntime, designController: CmsDesignController?, edgeSwipeEnabled: Bool,
         pushedPage: Bool? = nil, onEdgeExit: (() -> Void)? = nil, hostsPageOverlays: Bool = true, showsDesignTools: Bool = true,
         scrollToTopSignal: Int = 0, embeddedInScrollView: Bool = false, embeddedPadding: EdgeInsets? = nil,
         onHostRefresh: (() async -> Void)? = nil,
         scrollPerfPath: String? = nil,
         managesNavigationTitle: Bool = true,
         hidesTopEdgeEffect: Bool = true,
         ignoresTopSafeArea: Bool = true) {
        // Viewed with its masthead first. The designer edits the raw page JSON
        // (CmsDesignController), so the band never reaches a save.
        self.page = CmsMasthead.applied(page, theme: runtime.themeConfig, pushed: pushedPage == true && !embeddedInScrollView)
        self.runtime = runtime
        self.designController = designController
        self.edgeSwipeEnabled = edgeSwipeEnabled
        self.pushedPage = pushedPage
        self.onEdgeExit = onEdgeExit
        self.hostsPageOverlays = hostsPageOverlays
        self.showsDesignTools = showsDesignTools
        self.scrollToTopSignal = scrollToTopSignal
        self.embeddedInScrollView = embeddedInScrollView
        self.embeddedPadding = embeddedPadding
        self.onHostRefresh = onHostRefresh
        self.scrollPerfPath = scrollPerfPath
        self.managesNavigationTitle = managesNavigationTitle
        self.hidesTopEdgeEffect = hidesTopEdgeEffect
        self.ignoresTopSafeArea = ignoresTopSafeArea
    }

    /// `titleDisplay: 'hidden'`: no navigation title (CmsLevers.swift).
    private var titleHidden: Bool { page.titleDisplay == "hidden" }

    var body: some View {
        let parts = CmsLevers.pageParts(page.blocks)
        let floating = CmsLevers.floatingButton(page.blocks)
        let avoidRows = floating?.props.bool("avoidListRows") == true
        let toolbarButtons = CmsLevers.toolbarButtons(page.blocks)
        let pinnedTabs = CmsLevers.pinnedTabs(page.blocks)
        // The first block of a title-hidden page that bleeds runs under the status bar.
        let first = titleHidden ? CmsLevers.firstBlock(page.blocks) : nil
        let topBleedId = first?.frame?.bleed == true ? first?.id : nil
        let isStackDestination = pushedPage == true && !embeddedInScrollView
        let band = CmsMasthead.style(runtime.themeConfig, named: first?.type == "masthead" ? first?.props.string("style") : nil)
        let lightBars = topBleedId != nil && !embeddedInScrollView && band.lightStatusBar
        let words = lightBars ? runtime.theme.color(role: band.text) : nil
        // `pin: 'behind'`: the first block stays where it is while the page
        // scrolls up over it (CmsPinnedLayers).
        let pinned = CmsLevers.pinnedBlock(page.blocks)
        let fixed = isStackDestination && pinned?.id == CmsMasthead.pageBlockId ? pinned : nil
        // A slim one that comes as the page is scrolled. A page whose own stays at the top has no need of it.
        let scrolled = fixed == nil && !embeddedInScrollView ? CmsMasthead.scrolledBlock(page) : nil
        let leading = CmsMasthead.style(runtime.themeConfig, named: fixed?.props.string("style"))
            .placingTitle(fixed?.props.string("titlePlacement")).leadingTitle && fixed != nil
        // The page's own frame (the web's page container): its padding is the
        // page's margin in place of the default 16, and its background fills the
        // whole page, edge to edge and under the bars, as it fills the browser.
        let rootFrame = page.blocks?.containerFrame
        let rootInsets = CmsCss.insets(rootFrame?.padding, width: viewportWidth, height: viewportHeight)
        let rootMaxWidth = CmsCss.points(rootFrame?.maxWidth)
        let margin: CGFloat = rootInsets == nil ? 16 : 0
        let darkTopFill = !embeddedInScrollView && CmsCssBackground.isDarkTop(
            pageFill: rootFrame?.background,
            topBleedBackground: topBleedId != nil ? first?.frame?.background : nil,
            theme: runtime.theme
        )
        let lightStatusBar = lightBars || darkTopFill
        VStack(spacing: 0) {
            if let pinnedTabs {
                CmsPageTabsBlockView(block: pinnedTabs)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .frame(maxWidth: rootMaxWidth ?? 860)
                    .frame(maxWidth: .infinity)
                    .environmentObject(runtime)
            }
            if embeddedInScrollView {
                if let blocks = page.blocks {
                    CmsBlockContainerView(container: blocks, paddingOverride: embeddedPadding)
                        .padding(embeddedPadding == nil ? margin : 0)
                        .frame(maxWidth: .infinity, alignment: rootMaxWidth != nil ? .top : .topLeading)
                        .environment(\.cmsPageMargin, embeddedPadding?.leading ?? rootInsets?.leading ?? 16)
                }
            } else if pinned == nil,
                      topBleedId == nil,
                      scrolled == nil,
                      // The rows keep clear of the button by measuring it in the space of one scroll view.
                      !avoidRows,
                      let blocks = parts.body,
                      let verticalItems = Self.topLevelVerticalItems(blocks, frame: rootFrame) {
                CmsObservedVerticalPageBody(
                    verticalItems: verticalItems,
                    runtime: runtime,
                    rootFrame: rootFrame,
                    rootInsets: rootInsets,
                    rootMaxWidth: rootMaxWidth,
                    floating: floating,
                    pinnedTabs: pinnedTabs,
                    scrollToTopSignal: scrollToTopSignal,
                    scrollPerfPath: scrollPerfPath,
                    hidesTopEdgeEffect: hidesTopEdgeEffect,
                    ignoresTopSafeArea: ignoresTopSafeArea,
                    onHostRefresh: onHostRefresh
                ) {
                    fallbackScrollBody(
                        blocks: parts.body,
                        pinned: pinned,
                        fixed: fixed,
                        scrolled: nil,
                        topBleedId: topBleedId,
                        floating: floating,
                        avoidRows: avoidRows,
                        rootInsets: rootInsets,
                        rootMaxWidth: rootMaxWidth,
                        margin: margin
                    )
                }
            } else {
                fallbackScrollBody(
                    blocks: parts.body,
                    pinned: pinned,
                    fixed: fixed,
                    scrolled: scrolled,
                    topBleedId: topBleedId,
                    floating: floating,
                    avoidRows: avoidRows,
                    rootInsets: rootInsets,
                    rootMaxWidth: rootMaxWidth,
                    margin: margin
                )
            }
            if !embeddedInScrollView, let footer = parts.footer {
                // A sibling of the viewport reserves its own height above the
                // keyboard. Embedded pages keep the slot in their host's flow.
                CmsBlockView(block: footer, axis: .vertical)
                    .padding(.leading, rootInsets?.leading ?? margin)
                    .padding(.trailing, rootInsets?.trailing ?? margin)
                    .frame(maxWidth: rootMaxWidth ?? 860)
                    .frame(maxWidth: .infinity)
                    .environment(\.cmsPageMargin, rootInsets?.leading ?? 16)
            }
        }
        .modifier(CmsPagePlaceModifier(pageId: page.id))
        // The sizes of its words may be others on a screen of another width: an iPhone Duo as it is opened, or another phone in Sites.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in runtime.updateWidth(phone?.size.width ?? RipulScreenMeasures.viewportWidth) }
        .onAppear {
            runtime.selling?.shown(page)
            runtime.pageOpenedSubject.send(page.slug)
        }
        .onChange(of: page.slug) { _, _ in runtime.selling?.shown(page) }
        .modifier(CmsStickyCommentsHostModifier(blocks: page.blocks, runtime: runtime))
        #if os(iOS)
        .dismissesKeyboardOnTapAway()
        #endif
        .environmentObject(runtime)
        // The site palette's page background, when it names one.
        .modifier(CmsPageBackground(runtime: runtime, pageFill: rootFrame?.background))
        .modifier(CmsDynamicNavTitleModifier(page: page, titleHidden: titleHidden, skip: !managesNavigationTitle || embeddedInScrollView || (titleHidden && runtime.themeSource == .host), runtime: runtime))
        .modifier(CmsPageTitleDisplay(hidden: managesNavigationTitle && titleHidden && !embeddedInScrollView, pushedPage: pushedPage))
        .modifier(CmsMastheadBars(lightContent: lightStatusBar))
        #if os(iOS)
        // An app that gives its site an arrow of its own; any other's bar is the system's.
        .modifier(CmsNavigationBack(runtime: runtime, pushed: isStackDestination && (backArrow != nil || lightBars && CmsNavigationBack.isBare),
                                    joinsTitle: leading && toolbarButtons.isEmpty && CmsMastheadBlockView.actions(fixed?.props["actions"]).isEmpty,
                                    words: words))
        #endif
        .toolbar {
            if !toolbarButtons.isEmpty {
                ToolbarItemGroup(placement: .primaryAction) {
                    ForEach(toolbarButtons, id: \.id) { btn in
                        CmsActionButtonBlockView(block: btn, chrome: .toolbar)
                            .cmsOnBand(words)
                            .environmentObject(runtime)
                    }
                }
            }
        }
        .overlay {
            if showsDesignTools {
                CmsDesignFloatingToolbar(
                    runtime: runtime,
                    controller: designController,
                    showDiagnostics: $showDiagnostics
                )
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if hostsPageOverlays {
                CmsFloatingChatHost(runtime: runtime)
            }
        }
        // The runtime's notice (a form's success message), above the tab bar.
        .overlay(alignment: .bottom) { CmsNoticeView(runtime: runtime) }
        .overlay(alignment: .bottom) { CmsFloatingBatchBarHost(runtime: runtime) }
        .cmsSheet(isPresented: $showDiagnostics) {
            CmsRuntimeDiagnosticsView(runtime: runtime)
        }
        // Screen-edge swipe zones (page setting, default on): thin
        // strips OVER the content, so nested scroll views can't
        // claim the touch first — the native reading of
        // UIScreenEdgePanGestureRecognizer. The trailing strip sits
        // under the drawer overlay (an open drawer's own gestures
        // win); the LEADING strip sits ABOVE it, because an
        // unclaimed left-edge swipe — no left panel, or the drawer
        // already open — delegates up to the host via onEdgeExit
        // (first swipe = hamburger, second = exit).
        //
        // When embedded in a host that owns navigation
        // (edgeSwipeEnabled == false) the CMS claims NEITHER edge, so
        // the host's slide-out and the nav back-swipe keep the left
        // edge. The drawer overlay stays — it only shows when opened
        // by a burger tap, never by an edge grab.
        .overlay(alignment: .trailing) {
            if edgeSwipeEnabled {
                CmsEdgeSwipeStrip(runtime: runtime, edge: .trailing, onExit: nil)
            }
        }
        .overlay {
            if hostsPageOverlays {
                CmsDrawerOverlay(runtime: runtime)
            }
        }
        .overlay(alignment: .leading) {
            if edgeSwipeEnabled {
                CmsEdgeSwipeStrip(runtime: runtime, edge: .leading, onExit: onEdgeExit)
            }
        }
    }

    /// Filtered top-level vertical blocks resolved against live `CmsRuntime`
    /// visibility (`visibleWhen`, `hiddenSections`, `sectionOrder`, `tabsHidden`,
    /// and chrome-hosted blocks).
    struct ResolvedVerticalBlocks {
        let shown: [CmsBlock]
        let awayPublishers: [CmsBlock]
    }

    static func resolveVerticalBlocks(_ verticalItems: [CmsBlock], runtime: CmsRuntime) -> ResolvedVerticalBlocks {
        let ordered = runtime.orderedBlockItems(verticalItems)
        let eligible = ordered.filter { !CmsBlockContainerView.hostedByChrome($0, runtime: runtime) }
        let shown = eligible.filter { !CmsBlockContainerView.isOffstage($0, runtime: runtime) }
        let awayPublishers = eligible.filter {
            CmsBlockContainerView.isOffstage($0, runtime: runtime) && CmsBlockView.keepsMountedOffstage($0)
        }
        return ResolvedVerticalBlocks(shown: shown, awayPublishers: awayPublishers)
    }

    /// Static structural check: returns the sole visible `richList` block when it
    /// declares `interactions.reorder`.
    static func reorderCapableSoleRichList(shown: [CmsBlock]) -> CmsBlock? {
        guard shown.count == 1, let sole = shown.first else { return nil }
        if sole.type == "richList", sole.props["interactions"]?.objectValue?["reorder"]?.objectValue != nil {
            return sole
        }
        if sole.type == "section", let childBlocks = sole.children,
           let childItems = topLevelVerticalItems(childBlocks, frame: childBlocks.containerFrame),
           childItems.count == 1, let child = childItems.first,
           child.type == "richList",
           child.props["interactions"]?.objectValue?["reorder"]?.objectValue != nil {
            return child
        }
        return nil
    }

    /// True when any top-level vertical block (or a direct child of a `fillHeight` section)
    /// owns its own viewport-filling scroller (`richList` with `scroll: "fill"`), so
    /// `CmsPageBody` mounts a pinned full-height `VStack` instead of `CmsSectionScrollHost`.
    static func containsFillViewportBlock(_ items: [CmsBlock]) -> Bool {
        for item in items {
            if item.type == "richList", item.props.string("scroll") == "fill" {
                return true
            }
            if item.type == "hostSlot", item.props.bool("fillHeight") == true {
                return true
            }
            if item.type == "section", item.props.bool("fillHeight") == true {
                return true
            }
            if item.type == "section", let childBlocks = item.children,
               let childItems = topLevelVerticalItems(childBlocks, frame: childBlocks.containerFrame),
               containsFillViewportBlock(childItems) {
                return true
            }
        }
        return false
    }

    /// The block right under a page's header when it runs from side to side of the screen, and the header's fill is the site's
    /// gradient: what the header's gradient may go on in (`CmsJoinedBand`). As the page is written: one that isn't shown just now
    /// has no gradient, and the header keeps its own.
    static func goesOn(from header: CmsBlock?, in blocks: CmsPageBlocks?, frame: CmsContainerFrame?, theme: CmsPortalThemeConfig?) -> String? {
        guard let header, CmsMasthead.style(theme, named: header.props.string("style")).fill == nil,
              let items = blocks.flatMap({ topLevelVerticalItems($0, frame: frame) }),
              let next = items.first(where: { $0.id != header.id }), next.frame?.bleed == true else { return nil }
        return next.id
    }

    private static func topLevelVerticalItems(_ blocks: CmsPageBlocks, frame: CmsContainerFrame?) -> [CmsBlock]? {
        guard frame?.stackAxis != .horizontal else { return nil }
        switch blocks {
        case .list(let items, _), .canvas(let items, _, _, _):
            return items
        case .carousel, .sidebar, .template:
            return nil
        }
    }

    /// A page drawn in one scroll view: one whose first block is a band under the status bar, or that the rest
    /// scrolls over, and one whose blocks aren't a plain vertical list.
    @ViewBuilder
    private func fallbackScrollBody(
        blocks: CmsPageBlocks?,
        pinned: CmsBlock?,
        fixed: CmsBlock?,
        scrolled: CmsBlock?,
        topBleedId: String?,
        floating: CmsBlock?,
        avoidRows: Bool,
        rootInsets: EdgeInsets?,
        rootMaxWidth: CGFloat?,
        margin: CGFloat
    ) -> some View {
        let body = { (viewport: CGFloat, topInset: CGFloat) in
            scrollBody(blocks: blocks, pinned: pinned, fixed: fixed, scrolled: scrolled, topBleedId: topBleedId, floating: floating,
                       avoidRows: avoidRows, rootInsets: rootInsets, rootMaxWidth: rootMaxWidth, margin: margin,
                       viewport: viewport, topInset: topInset)
        }
        if pinned != nil || topBleedId != nil || scrolled != nil {
            // The band is laid out from these two numbers, so they are read in place: the first frame has them.
            // scroll-ok: around the scroll view, never inside it
            GeometryReader { geometry in
                body(geometry.size.height, geometry.safeAreaInsets.top)
            }
        } else {
            body(0, 0)
        }
    }

    @ViewBuilder
    private func scrollBody(
        blocks: CmsPageBlocks?,
        pinned: CmsBlock?,
        fixed: CmsBlock?,
        scrolled: CmsBlock?,
        topBleedId: String?,
        floating: CmsBlock?,
        avoidRows: Bool,
        rootInsets: EdgeInsets?,
        rootMaxWidth: CGFloat?,
        margin: CGFloat,
        viewport: CGFloat,
        topInset: CGFloat
    ) -> some View {
        #if os(iOS)
        let report = runtime.isDesignMode || viewport < 440 ? nil : pinned.flatMap { calendar in
            blocks.flatMap { CmsPinnedReport(blocks: $0, calendar: calendar) }
        }
        #else
        let report: CmsPinnedReport? = nil
        #endif
        let singleFillHero: Bool = {
            guard pinned == nil, fixed == nil, topBleedId != nil, let blocks,
                  let items = Self.topLevelVerticalItems(blocks, frame: page.blocks?.containerFrame),
                  items.count == 1,
                  items[0].type == "section",
                  items[0].props.bool("fillHeight") == true else { return false }
            return true
        }()
        let ordinaryScroll = CmsTopScrollingView(signal: scrollToTopSignal, scrollPerfPath: scrollPerfPath, scrollToRow: runtime.scrollToRow) {
            if let blocks {
                if let fixed {
                    CmsBlockContainerView(container: blocks)
                        .padding(margin)
                        .modifier(CmsPinnedLift())
                        .environment(\.cmsPinnedFlowId, fixed.id)
                } else if let pinned {
                    let resize = CmsPinnedResize(block: pinned)
                    CmsPinnedLayers(frame: pinned.frame, resize: resize,
                                    viewportHeight: viewport, tracker: scrollTracker,
                                    cutRadius: runtime.theme.cardRadius, cutInset: 16) {
                        CmsBlockView(block: pinned, axis: .vertical)
                            // The gap of the list it holds a place in: its overlap
                            // gives back that gap too, so its measured height is
                            // the place's and what follows starts exactly N up.
                            .environment(\.cmsStackGap, blocks.containerFrame?.gapPoints ?? 16)
                            // Its height, whenever it changes, for its place in the list.
                            .modifier(CmsPinnedHeightReport(resize: resize))
                            .padding(margin)
                            .frame(maxWidth: .infinity, alignment: .top)
                    } list: {
                        CmsBlockContainerView(container: blocks)
                            .padding(margin)
                            .modifier(CmsPinnedLift())
                            .environment(\.cmsPinnedFlowId, pinned.id)
                    }
                    #if os(iOS)
                    .background(CmsScrollTrackerProbe(tracker: scrollTracker))
                    #endif
                } else if singleFillHero {
                    CmsBlockContainerView(container: blocks)
                        .padding(.top, margin)
                        .padding(.horizontal, margin)
                        .frame(maxWidth: .infinity, alignment: rootMaxWidth != nil ? .top : .topLeading)
                } else {
                    CmsBlockContainerView(container: blocks)
                        .padding(margin)
                        .frame(maxWidth: .infinity, alignment: rootMaxWidth != nil ? .top : .topLeading)
                        #if os(iOS)
                        .background { if scrolled != nil { CmsScrollTrackerProbe(tracker: scrollTracker) } }
                        #endif
                }
            } else {
                Text("Page '\(page.slug)' has no blocks body")
                    .font(runtime.theme.font(.footnote))
                    .foregroundColor(.secondary)
                    .padding()
            }
        }
        Group {
            #if os(iOS)
            if let report, let pinned {
                CmsReportViewport(report: report, calendar: pinned, margin: margin,
                                  viewport: viewport, signal: scrollToTopSignal)
            } else if singleFillHero {
                ordinaryScroll.ignoresSafeArea(edges: .bottom)
            } else {
                ordinaryScroll
            }
            #else
            ordinaryScroll
            #endif
        }
        .modifier(CmsFixedPageBand(block: fixed, next: Self.goesOn(from: fixed, in: blocks, frame: page.blocks?.containerFrame, theme: runtime.themeConfig), top: topInset, margin: margin,
                                   gap: page.blocks?.containerFrame?.gapPoints ?? 16,
                                   radius: runtime.theme.cardRadius))
        .modifier(CmsScrolledMasthead(block: scrolled, tracker: scrollTracker, top: topInset))
        // What a bleeding block gives back: the page's own side padding when it sets one.
        .environment(\.cmsPageMargin, rootInsets?.leading ?? 16)
        .environment(\.cmsFloatingActionFrame, avoidRows ? floatingFrame : .zero)
        .environment(\.cmsTopBleed, topBleedId.map { CmsTopBleed(blockId: $0, inset: topInset) })
        #if os(iOS)
        .modifier(CmsHostScrollEdgeEffectModifier(hide: report != nil || fixed != nil || singleFillHero || runtime.themeSource == .host))
        #endif
        // The floating button never covers the last row, and scrolls clear of a host bottom tab bar.
        .refreshable {
            if let onHostRefresh {
                await onHostRefresh()
            }
            runtime.refreshLoadedQueries()
        }
        #if os(iOS)
        .modifier(CmsOptionalBottomBarScrollClearance(enabled: !singleFillHero, gap: floating == nil ? 16 : 84))
        #else
        .contentMargins(.bottom, singleFillHero ? 0 : (floating == nil ? 0 : 72), for: .scrollContent)
        #endif
        .overlay(alignment: .bottomTrailing) {
            if let floating {
                // Drawn directly, not through a block frame, whose clip would cut its shadow.
                // Lift above any host floating bottom bar (e.g. Ripul's tab bar).
                let barLift: CGFloat = bottomBarFrame.map { max(0, $0.height + 16) } ?? 0
                CmsFloatingButtonVisibilityGate(runtime: runtime) {
                    CmsActionButtonBlockView(block: floating)
                        .environment(\.cmsFloatingHost, true)
                        .modifier(CmsBlockPlaceModifier(blockId: floating.id))
                        // Measure the button without its positioning padding. Both
                        // it and the rows use the same space outside the scroll view.
                        .onGeometryChange(for: CGRect.self) { proxy in
                            avoidRows ? proxy.frame(in: .named(CmsFloatingActionArea.space)) : .zero
                        } action: { floatingFrame = $0 }
                        .padding(.horizontal, runtime.theme.controls.floatingInset)
                        .padding(.top, 16)
                        .padding(.bottom, runtime.theme.controls.floatingInset + (overTabBar || bottomBarFrame != nil ? runtime.theme.controls.floatingLift : 0) + barLift)
                }
            }
        }
        .coordinateSpace(name: CmsFloatingActionArea.space)
    }
}

#if os(iOS)
private struct CmsOptionalBottomBarScrollClearance: ViewModifier {
    let enabled: Bool
    let gap: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.ripulBottomBarScrollClearance(gap: gap)
        } else {
            content
        }
    }
}
#endif

/// Observes `CmsRuntime` specifically for top-level vertical block filtering
/// (`visibleWhen`, `sectionOrder`, `hiddenSections`, `tabsHidden`, `isDesignMode`,
/// and reorder mode) so `CmsPageBody` chrome/overlays stay un-invalidated while
/// pages whose top-level sections depend on hostData or queries (such as
/// `trainyard_subpage`) re-evaluate immediately when `runtime.queries` populates.
struct CmsObservedVerticalPageBody<Fallback: View>: View {
    let verticalItems: [CmsBlock]
    @ObservedObject var runtime: CmsRuntime
    let rootFrame: CmsContainerFrame?
    let rootInsets: EdgeInsets?
    let rootMaxWidth: CGFloat?
    let floating: CmsBlock?
    let pinnedTabs: CmsBlock?
    let scrollToTopSignal: Int
    let scrollPerfPath: String?
    let hidesTopEdgeEffect: Bool
    let ignoresTopSafeArea: Bool
    let onHostRefresh: (() async -> Void)?
    @ViewBuilder let fallback: () -> Fallback

    @Environment(\.ripulBottomBarFrame) private var bottomBarFrame
    @Environment(\.cmsOverTabBar) private var overTabBar

    var body: some View {
        if runtime.isDesignMode {
            fallback()
        } else {
            let resolved = CmsPageBody.resolveVerticalBlocks(verticalItems, runtime: runtime)
            if CmsPageBody.containsFillViewportBlock(verticalItems) {
                let isFullBleedHostSlot = resolved.shown.count == 1
                    && resolved.shown[0].type == "hostSlot"
                    && resolved.shown[0].props.bool("fillHeight") == true
                // What stands under the one that fills the page is a foot: clear of the screen's own, as any bar is.
                let hasFoot = resolved.shown.last.map { !CmsPageBody.containsFillViewportBlock([$0]) } ?? false
                let pageInsets = isFullBleedHostSlot
                    ? EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
                    : (rootInsets ?? EdgeInsets(top: 8, leading: 8, bottom: 0, trailing: 8))
                let gap = isFullBleedHostSlot ? 0 : (rootFrame?.gapPoints ?? 8)
                VStack(spacing: gap) {
                    ForEach(resolved.shown) { block in
                        CmsBlockView(block: block, axis: .vertical)
                    }
                }
                .padding(.top, pageInsets.top)
                .padding(.leading, pageInsets.leading)
                .padding(.trailing, pageInsets.trailing)
                .frame(maxWidth: rootMaxWidth ?? .infinity, maxHeight: .infinity, alignment: .top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .modifier(SessionsPanelBottomPadding(enabled: !isFullBleedHostSlot && !hasFoot))
                .ignoresSafeArea(edges: hasFoot ? [] : .bottom)
                .environment(\.cmsPageMargin, pageInsets.leading)
                .environment(\.cmsScrollPerfPath, scrollPerfPath)
                .environment(\.cmsHostRefreshAction, { [onHostRefresh, runtime] in
                    if let onHostRefresh {
                        await onHostRefresh()
                    }
                    runtime.refreshLoadedQueries()
                })
                .background(alignment: .topLeading) {
                    if !resolved.awayPublishers.isEmpty {
                        ZStack {
                            ForEach(resolved.awayPublishers) { block in
                                CmsBlockView(block: block, axis: .vertical)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            } else {
                #if os(iOS)
                let pageInsets = rootInsets ?? EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
                Group {
                    if let reorderBlock = CmsPageBody.reorderCapableSoleRichList(shown: resolved.shown),
                       CmsRichListBlockView.isActiveReorderList(block: reorderBlock, runtime: runtime) {
                        CmsRichListBlockView(block: reorderBlock)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        CmsSectionScrollHost(
                            items: resolved.shown,
                            awayPublishers: resolved.awayPublishers,
                            gap: rootFrame?.gapPoints ?? 16,
                            pageInsets: pageInsets,
                            maxWidth: rootMaxWidth,
                            extraBottomClearance: floating == nil ? 0 : 68,
                            scrollToTopSignal: scrollToTopSignal,
                            scrollPerfPath: scrollPerfPath,
                            hidesEdgeEffects: runtime.themeSource == .host,
                            hidesTopEdgeEffect: hidesTopEdgeEffect,
                            ignoresTopSafeArea: ignoresTopSafeArea && pinnedTabs == nil,
                            onRefresh: {
                                if let onHostRefresh {
                                    await onHostRefresh()
                                }
                                runtime.refreshLoadedQueries()
                            },
                            runtime: runtime
                        )
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let floating {
                        let barLift: CGFloat = bottomBarFrame.map { max(0, $0.height + 16) } ?? 0
                        CmsActionButtonBlockView(block: floating)
                            .environment(\.cmsFloatingHost, true)
                            .modifier(CmsBlockPlaceModifier(blockId: floating.id))
                            .padding(.horizontal, runtime.theme.controls.floatingInset)
                            .padding(.top, 16)
                            .padding(.bottom, runtime.theme.controls.floatingInset + (overTabBar || bottomBarFrame != nil ? runtime.theme.controls.floatingLift : 0) + barLift)
                    }
                }
                #else
                fallback()
                #endif
            }
        }
    }
}

/// Pushed bands live in viewport coordinates. Only the measured spacer
/// participates in the scroll layout, so scrolling never writes header state
/// (only the line what follows is cut at, for a page's first few points: `CmsLappedList`).
private struct CmsFixedPageBand: ViewModifier {
    let block: CmsBlock?
    /// The block right under it, when it is as wide as the screen: what may go on with the header's gradient.
    let next: String?
    let top: CGFloat
    let margin: CGFloat
    let gap: CGFloat
    let radius: CGFloat
    @State private var place = CmsPinnedPlaceHeight()
    @State private var joined = CmsJoinedHeights()
    @State private var bandHeight: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var sides = EdgeInsets()
    /// Where the row with Back in it ends, from the top of the screen, when that row is the header's own and not the system's bar.
    @State private var row: CGFloat = 0
    @State private var isAway = false
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.cmsLeadingBack) private var leadingBack
    #endif

    /// What of the header is never covered nor scrolled away: Back.
    private var staying: CGFloat {
        #if os(iOS)
        leadingBack == nil ? top : max(top, row)
        #else
        top
        #endif
    }

    func body(content: Content) -> some View {
        if let block {
            let overlap = CGFloat(block.frame?.overlap ?? 0)
            // A band too tall for the screen, as with very large text, isn't kept: it scrolls away with the page, all but its row with
            // Back. The page went over it until 31 December 2026, headings over its words, and took what was pressed there: Back did
            // nothing in a tall header on a small iPhone (B202).
            let isUnder = block.frame?.pinUnder != nil
            let kept = isUnder && block.frame?.pinAway != true && (viewport == 0 || CmsPinnedGeometry.canKeep(header: bandHeight - overlap, viewport: viewport,
                                                                              largeText: typeSize.isAccessibilitySize, isAway: isAway))
            let scrollsAway = isUnder && !kept
            let cut = kept ? max(top, bandHeight - overlap) : staying
            // What the list gives back of a header's height, for one drawn in it as for the place of one that isn't.
            let givenBack = top + margin + overlap + gap
            let isRounded = block.frame?.pinUnder == "rounded"
            let boundary = CmsBelowLine(cut: cut, radius: kept && isRounded ? radius : 0, inset: 16, sides: sides)
            content
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom }) { viewport = $0 }
                .onGeometryChange(for: EdgeInsets.self, of: { EdgeInsets(top: 0, leading: $0.safeAreaInsets.leading, bottom: 0, trailing: $0.safeAreaInsets.trailing) }) { sides = $0 }
                .environment(\.cmsPinnedHeight, place)
                .environment(\.cmsJoinedBand, next.map { CmsJoinedBand(blockId: $0, heights: joined) })
                .environment(\.cmsHeaderPart, scrollsAway ? .rest : .whole)
                .modifier(CmsLappedList(line: boundary, hitTop: max(0, cut - top), travel: kept && !isRounded ? overlap : 0))
                .onReceive(place.$value) { if scrollsAway, let height = $0.map({ $0 + givenBack }), height != bandHeight { bandHeight = height } }
                .onChange(of: scrollsAway, initial: true) { isAway = $1 }
                .background(alignment: .top) {
                    Group {
                        CmsMastheadBlockView(block: block, goesOn: next == nil ? nil : joined, height: bandHeight, rowEnds: { row = $0 })
                            .environment(\.cmsHeaderPart, scrollsAway ? .row : .whole)
                            .modifier(CmsBlockPlaceModifier(blockId: block.id))
                            .environment(\.cmsBleed, .underStatusBar(top))
                            .environment(\.cmsOverlap, overlap)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                                bandHeight = measured
                                joined.above = measured - overlap
                                guard !scrollsAway else { return }
                                // Less than nothing where the header ends in the room kept clear at the top, as beside the clock on
                                // an iPhone Duo held open: what follows starts that much higher.
                                place.value = measured - givenBack
                            }
                            .clipShape(CmsAboveLine(cut: scrollsAway ? cut : nil))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                }
                #if os(iOS)
                .toolbarBackground(.hidden, for: .navigationBar)
                #endif
        } else {
            content
        }
    }
}

/// A page's `scrolledMasthead`: a slim header that comes in over the top once what follows the page's first block has come up to where
/// it ends, and goes again as the page is pulled back down. The page goes under it, as under the bar of one of Apple's own pages, and a
/// tab whose own header is tall keeps its name in sight. Only its coming and going are state here, never the scroll itself.
private struct CmsScrolledMasthead: ViewModifier {
    let block: CmsBlock?
    let tracker: CmsScrollTracker
    let top: CGFloat
    @State private var isShown = false
    @State private var height: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let block {
            content
                .overlay(alignment: .top) {
                    CmsMastheadBlockView(block: block)
                        .environment(\.cmsBleed, .underStatusBar(top))
                        // As large as the system's own bars let their words grow.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                        .opacity(isShown ? 1 : 0)
                        .allowsHitTesting(isShown)
                        .accessibilityHidden(!isShown)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .ignoresSafeArea(edges: .top)
                }
                .onReceive(tracker.$scrolled) { scrolled in
                    let shows = CmsPinnedGeometry.comesIn(scrolled: scrolled, next: tracker.coverTop, header: height - top, isIn: isShown)
                    guard height > 0, shows != isShown else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { isShown = shows }
                }
        } else {
            content
        }
    }
}

/// A page's scroll view that goes back to its very top when `signal`
/// changes (a re-tap of its tab), as Apple's apps do: the large title open
/// again, not the first row tucked under an inline title. `ScrollPosition`'s
/// top edge and a top anchor both stop at the inline title (the bar measured
/// 54 pt against 105 pt open), so on iOS a probe finds the `UIScrollView` and
/// scrolls it to minus its top inset with the title open.
struct CmsTopScrollingView<Content: View>: View {
    let signal: Int
    var scrollPerfPath: String? = nil
    var scrollToRow: CmsRuntime.ScrollToRowRequest? = nil
    var managesNavigationTitle: Bool = true
    var hidesTopEdgeEffect: Bool = true
    var ignoresTopSafeArea: Bool = true
    @ViewBuilder let content: () -> Content
    #if os(iOS)
    @StateObject private var scrollPerfBox = CmsScrollPerfBox()
    #endif

    var body: some View {
        #if os(iOS)
        ScrollView {
            content()
                .environment(\.cmsListInPageScroll, true)
                .background(CmsScrollToTopProbe(signal: signal, onFindScrollView: { scrollView in
                    scrollPerfBox.attach(scrollView)
                }))
        }
        .modifier(CmsScrollPhasePerfModifier(path: scrollPerfPath, box: scrollPerfBox))
        #else
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("cms.page.top")
                    content()
                }
            }
            .onChange(of: signal) { _ in
                withAnimation(.snappy) { proxy.scrollTo("cms.page.top", anchor: .top) }
            }
            .task(id: scrollToRow?.token) {
                if let rowId = scrollToRow?.rowId {
                    proxy.scrollTo(rowId, anchor: .top)
                    await Task.yield()
                    proxy.scrollTo(rowId, anchor: .top)
                }
            }
        }
        #endif
    }
}

#if os(iOS)
/// Holds the enclosing `UIScrollView` and, in Debug builds, the lazy `NativeChatScrollFrames`
/// tracker for a CMS page scroll view without publishing state changes into SwiftUI's body graph.
@MainActor
final class CmsScrollPerfBox: ObservableObject {
    weak var scrollView: UIScrollView?

    func attach(_ view: UIScrollView) {
        if scrollView !== view {
            scrollView = view
        }
    }

    #if DEBUG
    private var frames: NativeChatScrollFrames?

    func scrollFrames(for path: String) -> NativeChatScrollFrames {
        if let frames, frames.path == path {
            return frames
        }
        let next = NativeChatScrollFrames(path: path)
        next.log = { RipulLog.log($0) }
        next.frameWork = { late in late ? "" : nil }
        frames = next
        return next
    }
    #endif
}

/// Pauses background list work (`ChatSlideProbe.holdForScroll`) and, in Debug builds, records
/// `[LISTPERF] <path>` / `[LISTHITCH] <path>` frames while a CMS page scrolls.
struct CmsScrollPhasePerfModifier: ViewModifier {
    let path: String?
    let box: CmsScrollPerfBox

    func body(content: Content) -> some View {
        if let path, #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, new in
                    ChatSlideProbe.holdForScroll(path, new.isScrolling)
                    #if DEBUG
                    if new != .idle, let scrollView = box.scrollView {
                        box.scrollFrames(for: path).begin(scrollView)
                    }
                    #endif
                }
                .onDisappear {
                    ChatSlideProbe.holdForScroll(path, false)
                }
        } else {
            content
        }
    }
}

/// Finds the scroll view it sits in and keeps the largest top inset seen for
/// the current width: the inset while the large title is open (the inset
/// shrinks as the title collapses). A new `signal` scrolls to minus it.
private struct CmsScrollToTopProbe: UIViewRepresentable {
    let signal: Int
    var onFindScrollView: ((UIScrollView) -> Void)? = nil

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = false
        probe.onFindScrollView = onFindScrollView
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.onFindScrollView = onFindScrollView
        if let found = probe.foundScrollView {
            onFindScrollView?(found)
        }
        probe.receive(signal)
    }

    final class Probe: UIView {
        private weak var scrollView: UIScrollView?
        var foundScrollView: UIScrollView? { scrollView }
        var onFindScrollView: ((UIScrollView) -> Void)?
        private var observation: NSKeyValueObservation?
        private var lastSignal: Int?
        private var openTopInset: CGFloat = 0
        private var measuredWidth: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            attachToScrollViewIfNeeded()
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            guard window != nil else { return }
            attachToScrollViewIfNeeded()
        }

        private func attachToScrollViewIfNeeded() {
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            guard let found = view as? UIScrollView else { return }
            if found !== scrollView {
                scrollView = found
                // Observe bounds only (rotation/resize), never contentOffset (60–120 Hz scroll ticks).
                observation = found.observe(\.bounds, options: [.initial]) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.measure() }
                }
            }
            onFindScrollView?(found)
        }

        private func measure() {
            guard let scrollView else { return }
            if scrollView.bounds.width != measuredWidth {
                measuredWidth = scrollView.bounds.width
                openTopInset = 0
            }
            openTopInset = max(openTopInset, scrollView.adjustedContentInset.top)
        }

        func receive(_ signal: Int) {
            defer { lastSignal = signal }
            guard let last = lastSignal, last != signal, let scrollView else { return }
            measure()
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -openTopInset), animated: true)
        }
    }
}
#endif

/// A site's public definition, as its site key hands it out.
struct CmsVisitorConfig: Codable {
    struct Cms: Codable {
        var components: [CmsJSON]?
        var pages: [CmsPage]?
        var queries: [CmsQueryDef]?
        var views: [CmsViewDef]?
        var theme: CmsPortalThemeConfig?
        var shellPageId: String?
        var landingPageId: String?
        var columnViews: [CmsColumnView]?
        var cardViews: [CmsCardView]?
        var mutations: [CmsMutationDef]?
        var tables: [CmsTableDef]?
        var functions: [CmsFunctionDef]?
        var widgets: [CmsJSON]?
        var apiOperations: [CmsJSON]?
        var recordEditSessions: [CmsJSON]?
    }
    var cmsDefinitionId: String?
    var cms: Cms?
    var portalConfig: CmsPortalConfig?
}

/// A site the app already holds, decoded and with its pages laid out, for a visitor not signed in to it.
/// Made away from the main thread; `CmsPageView(ready:…)` then shows a page of it at once.
package struct CmsReadySite {
    let id: String
    let key: String
    fileprivate let cms: CmsVisitorConfig.Cms
    fileprivate let portal: CmsPortalConfig?
    fileprivate let design: CmsPortalDesign?
    fileprivate let components: CmsComponents
    fileprivate let laidOut: CmsPortalDesigns.Applied

    init(config: Data, id: String, key: String) throws {
        let read = try JSONDecoder().decode(CmsVisitorConfig.self, from: config)
        guard read.cmsDefinitionId == id, let cms = read.cms else { throw CmsSiteCache.Failure.invalidDefinition }
        self.id = id
        self.key = key
        self.cms = cms
        portal = read.portalConfig
        design = CmsPortalDesigns.chosen(cmsId: id, designs: read.portalConfig?.designs ?? [])
        components = CmsComponents(cms.components)
        var laidOut = CmsPortalDesigns.apply(pages: cms.pages ?? [], shellPageId: cms.shellPageId,
                                             landingPageId: cms.landingPageId, design: design)
        laidOut.pages = components.pages(laidOut.pages, shell: laidOut.shellPageId)
        self.laidOut = laidOut
    }
}

@MainActor
final class CmsPageLoader: ObservableObject {
    enum State {
        case idle
        case loading
        case loaded(CmsPage)
        case error(String)
        /// Authenticated fine upstream but not a member of this portal (or
        /// blocked / uninvited on an invite-only portal). Distinct from
        /// `.error` so hosts show an access message, not a failure.
        case noAccess(String)
    }

    @Published var state: State = .idle
    /// Set while the app this runs in is too old for the site: its pages give way to `CmsAppUpdateView`.
    @Published private(set) var update: CmsSiteApp?

    var loadedPage: CmsPage? {
        if case .loaded(let page) = state { return page }
        return nil
    }
    /// Pages navigable in this session (visitor mode: public pages only).
    private(set) var availablePages: [CmsPage] = [] {
        didSet {
            runtime.pageTitles = Dictionary(availablePages.map { ($0.slug, $0.title) }, uniquingKeysWith: { first, _ in first })
            runtime.pagesOnOffer = Dictionary(availablePages.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }
    /// The portal shell page (cms.shellPageId), when designated and visible.
    let id = UUID()
    private(set) var shellPage: CmsPage?
    let runtime: CmsRuntime
    private var components = CmsComponents(nil)

    func page(forSlug slug: String) -> CmsPage? {
        availablePages.first { $0.slug == slug }
    }

    /// Design-mode store — non-nil when the caller may design (owner fetch,
    /// or a portal member with `canDesign`). Drives the edit toggle.
    private(set) var designController: CmsDesignController?
    /// Definition's designated shell id — kept so design edits can
    /// re-resolve the shell from the mutated pages tree. `CmsAppView` reads
    /// the site's tab bar from this page.
    private(set) var shellPageId: String?
    /// The site's landing page, after its design is applied.
    private(set) var landingPageId: String?
    /// Every page, auth-hidden ones included: a page's own shell may be one
    /// the visitor can't route to (the shell is chrome, not content).
    private(set) var allPages: [CmsPage] = [] {
        didSet { CmsLocalImageStore.shared.registerSuppressions(from: allPages) }
    }
    /// The visitor's design and the site's own shell, kept so design edits
    /// (which work on the stored pages, as the web designer does) re-apply it.
    private var activeDesign: CmsPortalDesign?
    private var storedShellPageId: String?
    /// Visitor mode membership — kept so design edits re-filter page
    /// visibility with the same role context.
    private var membership: CmsPortalMembership?

    private let cmsId: String
    private let client: CmsClient
    private let visitorSiteKey: String?
    private let snapshotStore: CmsSiteSnapshotStore
    private let persistSnapshots: Bool
    /// The site is given by whoever is editing it (CmsSiteFeed) and never read from here.
    private let feed: CmsSiteFeed?
    /// The site's own theme, kept while another is tried on.
    private var siteTheme: CmsPortalThemeConfig?
    /// Drawn in this theme instead of the site's: a phone on an editor's desk trying one out.
    var triedTheme: CmsPortalThemeConfig? {
        didSet {
            guard triedTheme != oldValue else { return }
            runtime.useTheme(triedTheme ?? siteTheme)
        }
    }
    /// True while showing a synchronously hydrated disk/bundled snapshot awaiting
    /// the first background network refresh.
    private(set) var isUsingOfflineSnapshot = false
    /// SHA-256 hex digest of the currently applied definition JSON.
    private(set) var loadedSnapshotDigest: String?
    private var isRefreshingInBackground = false
    private let requestedInitialPageSlug: String?
    private let fallbackPage: CmsPage?
    private var liveRefreshCancellable: AnyCancellable?
    /// With a launch session (`CmsLaunchSession`) the site comes from the session's own store: its bytes as
    /// last taken, so the same ones again change nothing, and which read is the latest.
    var preferredFirstPage: String?
    private var lastDefinition: Data?
    private var revision = UUID()
    private var wasBackgrounded = false

    func sceneChanged(_ phase: ScenePhase) {
        guard client.launchSession?.isActive == true, let visitorSiteKey else { return }
        if phase == .background { wasBackgrounded = true }
        guard phase == .active, wasBackgrounded, case .loaded = state else { return }
        wasBackgrounded = false
        client.launchSession?.refreshResources()
        Task {
            await loadAsVisitor(publishableKey: visitorSiteKey, pageSlug: runtime.currentPageSlug)
        }
    }

    init(
        cmsId: String,
        clientConfig: CmsClientConfig,
        visitorSiteKey: String? = nil,
        themeSource: CmsThemeSource = .site,
        initialPageSlug: String? = nil,
        bundledSnapshot: Data? = nil,
        enableOfflineSnapshotCache: Bool = false,
        fallbackPage: CmsPage? = nil,
        initialHostData: [String: [[String: CmsJSON]]] = [:],
        initialScrollToRow: CmsRuntime.ScrollToRowRequest? = nil,
        snapshotStore: CmsSiteSnapshotStore = .shared,
        feed: CmsSiteFeed? = nil
    ) {
        self.cmsId = cmsId
        self.feed = feed
        let snapshotStore = feed?.store ?? snapshotStore
        self.visitorSiteKey = visitorSiteKey
        self.client = CmsClient(config: clientConfig)
        self.runtime = CmsRuntime(cmsId: cmsId, client: self.client)
        self.runtime.themeSource = themeSource
        self.runtime.rebuildTheme()
        if !initialHostData.isEmpty {
            self.runtime.applyHostData(initialHostData)
        }
        if let initialScrollToRow {
            self.runtime.scrollToRow = initialScrollToRow
        }
        self.snapshotStore = snapshotStore
        self.persistSnapshots = enableOfflineSnapshotCache || bundledSnapshot != nil
        self.requestedInitialPageSlug = initialPageSlug
        self.fallbackPage = fallbackPage

        if clientConfig.launchSession != nil {
            // The session's own copy, once it says who the person is (loadAsVisitor).
        } else if self.persistSnapshots {
            let siteKeyCachedConfig: String? = {
                guard let key = visitorSiteKey, !client.signsInAsMember,
                      let baseURL = URL(string: RipulDomain.demoURL) else { return nil }
                return SiteKeyValidator.cachedResult(siteKey: key, baseURL: baseURL)?.result.configJSON
            }()
            if let snapshot = snapshotStore.resolveColdBootSnapshot(
                cmsId: cmsId,
                visitorSiteKey: visitorSiteKey,
                bundledSnapshot: bundledSnapshot,
                siteKeyCachedConfigJSON: siteKeyCachedConfig
            ) {
                let liveFresh = snapshotStore.cachedLiveFreshness(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
                hydrateSynchronously(from: snapshot, requestedPageSlug: initialPageSlug, liveRefreshedAt: liveFresh)
            }
        } else if let cached = snapshotStore.cachedMemorySnapshot(cmsId: cmsId, visitorSiteKey: visitorSiteKey) {
            let liveFresh = snapshotStore.cachedLiveFreshness(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
            hydrateSynchronously(from: cached, requestedPageSlug: initialPageSlug, liveRefreshedAt: liveFresh)
        }

        if let feed {
            runtime.membership = feed.membership
            client.siteKeyPublishable = feed.publishableKey
            client.visitorSiteKeyHeader = feed.visitorKey
        }

        if case .idle = state, let fallbackPage {
            self.availablePages = [fallbackPage]
            self.allPages = [fallbackPage]
            present(fallbackPage, animated: false)
            self.isUsingOfflineSnapshot = (visitorSiteKey != nil)
        }

        // Subscribe to shared live snapshot updates so when CmsAppView or any sibling
        // CmsPageView fetches a newer definition, already-mounted pages update in place.
        let targetCmsId = cmsId
        let targetSiteKey = visitorSiteKey
        self.liveRefreshCancellable = snapshotStore.liveRefreshSubject
            .sink { [weak self] update in
                guard let self, self.client.launchSession == nil,
                      update.cmsId == targetCmsId,
                      update.visitorSiteKey == targetSiteKey else { return }
                self.applySharedLiveSnapshot(self.drawn(update.snapshot))
            }
    }

    // MARK: - A dev build's overlay

    /// What is laid over the site in a dev build, and the site under it. Both nil in any other.
    private var overlay: CmsSiteOverlay?
    private var underOverlay: CmsSiteSnapshot?
    private var overlayChanges: Set<AnyCancellable> = []

    /// Draw the site through `overlay`, now and whenever it changes.
    func follow(_ overlay: CmsSiteOverlay?) {
        guard let overlay, overlay !== self.overlay else { return }
        self.overlay = overlay
        // One already on screen, from a copy kept on the phone.
        underOverlay = underOverlay ?? snapshotStore.cachedMemorySnapshot(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        overlayChanges = [overlay.changed.sink { [weak self] in self?.drawAgain() }, overlay.$theme.dropFirst().sink { [weak self] in self?.triedTheme = $0 },
                          overlay.$platform.sink { [weak self] in self?.runtime.show(as: $0) }]
        drawAgain()
    }

    private func drawAgain() {
        guard let site = underOverlay else { return }
        applySharedLiveSnapshot(drawn(site))
    }

    /// The site as it is to be drawn: as it came, unless a dev build has something over it.
    private func drawn(_ site: CmsSiteSnapshot) -> CmsSiteSnapshot {
        guard let overlay else { return site }
        underOverlay = site
        return overlay.redraw?(site) ?? site
    }

    /// A visitor's page of a site already in hand, loaded from the start. If the page isn't in this copy, or the copy
    /// can't be used, nothing is loaded yet and `load` fetches the site as usual.
    convenience init(ready: CmsReadySite, pageSlug: String, clientConfig: CmsClientConfig) {
        self.init(cmsId: ready.id, clientConfig: clientConfig, visitorSiteKey: ready.key, initialPageSlug: pageSlug)
        if case .loaded = state { return }
        let visible = ready.laidOut.pages.filter { CmsPageVisibility.canView($0, membership: nil) }
        guard let page = visible.first(where: { $0.slug == pageSlug }), (try? take(ready.cms, portal: ready.portal)) != nil else { return }
        client.siteKeyPublishable = ready.key
        activeDesign = ready.design
        storedShellPageId = ready.cms.shellPageId
        components = ready.components
        availablePages = visible
        allPages = ready.laidOut.pages
        shellPageId = ready.laidOut.shellPageId
        landingPageId = ready.laidOut.landingPageId
        shellPage = shellPageId.flatMap { id in allPages.first { $0.id == id } }
        present(page, animated: false)
    }

    /// What a site's pages draw on: its theme and words, queries, actions, functions and operations.
    private func take(_ cms: CmsVisitorConfig.Cms, portal: CmsPortalConfig?) throws {
        applyMetadata(theme: cms.theme, portal: portal, queries: cms.queries ?? [], views: cms.views ?? [],
                      columnViews: cms.columnViews ?? [], cardViews: cms.cardViews ?? [],
                      mutations: cms.mutations ?? [], tables: cms.tables ?? [],
                      functions: cms.functions ?? [], widgets: cms.widgets ?? [])
        try runtime.bindOperations(cms.apiOperations, sessions: cms.recordEditSessions, functions: cms.functions)
    }

    /// Apply a freshly fetched snapshot published by `CmsSiteSnapshotStore` (for example
    /// from an enclosing `CmsAppView` or sibling page), swapping the rendered page tree
    /// in place when the definition digest changed.
    func applySharedLiveSnapshot(_ snapshot: CmsSiteSnapshot) {
        guard snapshot.digest != loadedSnapshotDigest else {
            isUsingOfflineSnapshot = false
            return
        }
        applyMetadata(
            theme: snapshot.theme,
            portal: snapshot.portalConfig,
            queries: snapshot.queries,
            views: snapshot.views,
            columnViews: snapshot.columnViews,
            cardViews: snapshot.cardViews,
            mutations: snapshot.mutations,
            tables: snapshot.tables,
            functions: snapshot.functions,
            widgets: snapshot.widgets
        )
        takeOperations(snapshot)
        activeDesign = CmsPortalDesigns.chosen(cmsId: cmsId, designs: snapshot.portalConfig?.designs ?? [])
        storedShellPageId = snapshot.shellPageId
        let designed = CmsPortalDesigns.apply(
            pages: snapshot.pages,
            shellPageId: snapshot.shellPageId,
            landingPageId: snapshot.landingPageId,
            design: activeDesign
        )
        components = CmsComponents(snapshot.components)
        let all = CmsComponents.bareShell(designed.pages, shell: designed.shellPageId)
        let visible = visitorSiteKey == nil
            ? all
            : all.filter { CmsPageVisibility.canView($0, membership: membership) }
        availablePages = visible
        allPages = all
        shellPageId = designed.shellPageId
        landingPageId = designed.landingPageId
        shellPage = designed.shellPageId.flatMap { id in all.first { $0.id == id } }
        loadedSnapshotDigest = snapshot.digest
        isUsingOfflineSnapshot = false

        let targetSlug = runtime.currentPageSlug
            ?? (requestedInitialPageSlug?.isEmpty == true ? nil : requestedInitialPageSlug)
        let landing = designed.landingPageId.flatMap { id in visible.first { $0.id == id } }
        let entry: CmsPage?
        if let targetSlug {
            entry = visible.first { $0.slug == targetSlug }
        } else {
            entry = landing ?? visible.first
        }
        if let entry {
            present(entry, animated: false)
        }
    }

    /// Updates the host-supplied role (e.g. when `authToken.isAdmin` resolves
    /// asynchronously after frame-0 cold boot) and recomputes `availablePages`
    /// from `allPages` so role-gated pages (`solutions`, `domains`, `cms_test_bed`)
    /// and their `app_tabs` entries immediately appear — and remain intact across
    /// background `loadAsVisitor` refreshes.
    func updateHostUserRole(_ role: String?, hasAccount: Bool) {
        guard !client.signsInAsMember, runtime.siteSignIn == nil else { return }
        let normalized = role?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let effectiveRole = normalized, !effectiveRole.isEmpty else { return }
        client.setUserRole(effectiveRole)

        let nextMembership: CmsPortalMembership
        if let existing = self.membership ?? runtime.membership {
            nextMembership = CmsPortalMembership(
                isMember: client.preferClerkToken ? hasAccount : (hasAccount || existing.isMember),
                role: effectiveRole,
                canDesign: existing.canDesign,
                email: existing.email
            )
        } else {
            nextMembership = CmsPortalMembership(
                isMember: hasAccount,
                role: effectiveRole,
                canDesign: false,
                email: client.userEmail
            )
        }

        let membershipChanged = (self.membership != nextMembership) || (runtime.membership != nextMembership)
        self.membership = nextMembership

        var pagesChanged = false
        if visitorSiteKey != nil, !allPages.isEmpty {
            let visible = allPages.filter { CmsPageVisibility.canView($0, membership: nextMembership) }
            if availablePages.map(\.id) != visible.map(\.id) {
                objectWillChange.send()
                availablePages = visible
                pagesChanged = true
            }
        }
        if membershipChanged {
            runtime.membership = nextMembership
        }
        if membershipChanged || pagesChanged {
            runtime.signInGeneration &+= 1
            if let slug = requestedInitialPageSlug, !slug.isEmpty,
               let target = availablePages.first(where: { $0.slug == slug }),
               loadedPage?.slug != slug {
                present(target, animated: false)
            }
        }
    }

    /// Quietly re-fetch the live CMS definition when the cached snapshot is older than
    /// `minInterval` (or when `force` is true, such as pull-to-refresh).
    func refreshDefinitionIfStale(pageSlug requested: String?, minInterval: TimeInterval = 15, force: Bool = false) {
        guard feed == nil, case .loaded = state, !isRefreshingInBackground else { return }
        if !force, !isUsingOfflineSnapshot,
           let lastLive = snapshotStore.cachedLiveFreshness(cmsId: cmsId, visitorSiteKey: visitorSiteKey),
           Date().timeIntervalSince(lastLive) < minInterval {
            return
        }
        let pageSlug = requested?.isEmpty == true ? nil : requested
        isRefreshingInBackground = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isRefreshingInBackground = false }
            if let publishableKey = self.visitorSiteKey {
                await self.loadAsVisitor(publishableKey: publishableKey, pageSlug: self.runtime.currentPageSlug ?? pageSlug, isBackgroundRefresh: true)
            } else {
                await self.loadAsOwner(pageSlug: self.runtime.currentPageSlug ?? pageSlug, isBackgroundRefresh: true)
            }
        }
    }

    /// Await a live definition refresh (used during explicit pull-to-refresh).
    func refreshDefinitionNow(pageSlug requested: String?) async {
        guard feed == nil, case .loaded = state, !isRefreshingInBackground else { return }
        let pageSlug = requested?.isEmpty == true ? nil : requested
        isRefreshingInBackground = true
        defer { isRefreshingInBackground = false }
        if let publishableKey = visitorSiteKey {
            await loadAsVisitor(publishableKey: publishableKey, pageSlug: runtime.currentPageSlug ?? pageSlug, isBackgroundRefresh: true)
        } else {
            await loadAsOwner(pageSlug: runtime.currentPageSlug ?? pageSlug, isBackgroundRefresh: true)
        }
    }

    /// Synchronously applies a cached or bundled snapshot during `init` so the
    /// first frame renders immediately with zero loading spinner flash.
    private func hydrateSynchronously(
        from snapshot: CmsSiteSnapshot,
        requestedPageSlug: String?,
        liveRefreshedAt: Date? = nil
    ) {
        let pageSlug = requestedPageSlug?.isEmpty == true ? nil : requestedPageSlug
        let initialMembership: CmsPortalMembership?
        if visitorSiteKey == nil {
            runtime.canDesign = true
            initialMembership = nil
        } else if client.preferClerkToken {
            client.siteKeyPublishable = visitorSiteKey
            client.siteKeyId = visitorSiteKey
            initialMembership = CmsPortalMembership(isMember: true, role: client.userRole ?? "member", email: client.userEmail)
            runtime.canDesign = false
        } else {
            client.siteKeyPublishable = visitorSiteKey
            initialMembership = nil
            runtime.canDesign = false
        }
        self.membership = initialMembership
        runtime.membership = initialMembership

        applyMetadata(
            theme: snapshot.theme,
            portal: snapshot.portalConfig,
            queries: snapshot.queries,
            views: snapshot.views,
            columnViews: snapshot.columnViews,
            cardViews: snapshot.cardViews,
            mutations: snapshot.mutations,
            tables: snapshot.tables,
            functions: snapshot.functions,
            widgets: snapshot.widgets
        )
        takeOperations(snapshot)
        activeDesign = CmsPortalDesigns.chosen(cmsId: cmsId, designs: snapshot.portalConfig?.designs ?? [])
        storedShellPageId = snapshot.shellPageId
        let designed = CmsPortalDesigns.apply(
            pages: snapshot.pages,
            shellPageId: snapshot.shellPageId,
            landingPageId: snapshot.landingPageId,
            design: activeDesign
        )
        components = CmsComponents(snapshot.components)
        let all = CmsComponents.bareShell(designed.pages, shell: designed.shellPageId)
        let visible = visitorSiteKey == nil
            ? all
            : all.filter { CmsPageVisibility.canView($0, membership: initialMembership) }
        availablePages = visible
        allPages = all
        shellPageId = designed.shellPageId
        landingPageId = designed.landingPageId
        shellPage = designed.shellPageId.flatMap { id in all.first { $0.id == id } }

        let landing = designed.landingPageId.flatMap { id in visible.first { $0.id == id } }
        let entry: CmsPage?
        if let pageSlug {
            // Never silently render the site's landing page (e.g. Home) in place
            // of an explicit requested page slug that isn't visible yet.
            entry = visible.first { $0.slug == pageSlug }
        } else {
            entry = landing ?? visible.first
        }
        guard let entry else { return }
        loadedSnapshotDigest = snapshot.digest
        // For first-party Clerk-authed sites (preferClerkToken, no visitor session
        // token needed), skip redundant /validate calls when the enclosing CmsAppView
        // already verified the same site definition live within the last 30 seconds.
        let skipDuplicateValidate = client.preferClerkToken
            && !client.signsInAsMember
            && liveRefreshedAt.map { Date().timeIntervalSince($0) < 30 } == true
        isUsingOfflineSnapshot = !skipDuplicateValidate
        present(entry, animated: false)
    }

    private func applyMetadata(
        theme: CmsPortalThemeConfig?,
        portal: CmsPortalConfig?,
        queries: [CmsQueryDef],
        views: [CmsViewDef],
        columnViews: [CmsColumnView],
        cardViews: [CmsCardView],
        mutations: [CmsMutationDef],
        tables: [CmsTableDef] = [],
        functions: [CmsFunctionDef],
        widgets: [CmsJSON]
    ) {
        siteTheme = theme
        runtime.useTheme(triedTheme ?? theme)
        let words = portal?.words ?? CmsSiteWords()
        if runtime.words != words { runtime.words = words }
        let app = CmsSiteApp.running(portal?.apps)
        if runtime.siteApp != app { runtime.siteApp = app }
        runtime.siteLinks = CmsSiteLinks(portal?.links)
        let places = portal?.placeReminders ?? .null
        if runtime.placeReminders.value != places { runtime.placeReminders.value = places }
        let reminders = portal?.reminders ?? .null
        if runtime.reminders.value != reminders { runtime.reminders.value = reminders }
        let copies = portal?.calendarCopies ?? .null
        if runtime.calendarCopies.value != copies { runtime.calendarCopies.value = copies }
        let earlier = portal?.earlierApp ?? .null
        if runtime.earlierApp.value != earlier { runtime.earlierApp.value = earlier }
        let notifications = portal?.notifications ?? .null
        if runtime.notifications.value != notifications { runtime.notifications.value = notifications }
        let update = app.flatMap { $0.tooOld ? $0 : nil }
        if self.update != update { self.update = update }
        runtime.sell(CmsSubscriptions(portal?.subscriptions))
        runtime.queryDefs = Dictionary(queries.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.viewDefs = Dictionary(views.filter(\.isUsable).map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.columnViews = Dictionary(columnViews.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.cardViews = Dictionary(cardViews.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.mutationDefs = Dictionary(mutations.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.tableDefs = Dictionary(tables.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.functionDefs = Dictionary(functions.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        runtime.setWidgets(widgets)
        let autoRuns = portal?.autoRuns ?? .null
        if runtime.autoRuns.value != autoRuns { runtime.autoRuns.value = autoRuns }
        let analytics = portal?.analytics ?? .null
        if runtime.analytics.value != analytics { runtime.analytics.value = analytics }
        let onboarding = CmsSiteOnboarding(portal?.onboarding)
        if runtime.siteOnboarding != onboarding { runtime.siteOnboarding = onboarding }
    }

    /// The site's operations for a host that runs them on the device. False when the site's can't be run at all:
    /// its pages still draw, and nothing on them reaches the host's service.
    @discardableResult
    private func takeOperations(_ site: CmsSiteSnapshot) -> Bool {
        (try? runtime.bindOperations(site.apiOperations, sessions: site.recordEditSessions, functions: site.functions)) != nil
    }

    func load(pageSlug requested: String?) {
        // An empty slug opens the site at its landing page.
        // A feed's site arrives through `applySharedLiveSnapshot`.
        guard feed == nil else { return }
        let pageSlug = requested?.isEmpty == true ? nil : requested
        if case .loading = state { return }
        if case .loaded = state {
            // Local fallback-only mode (no site key, e.g. standalone/OSS/preview): skip network fetch.
            guard visitorSiteKey != nil || fallbackPage == nil else { return }
            // Already hydrated from offline/bundled snapshot: quietly refresh from
            // the network in the background without flashing a loading spinner.
            guard isUsingOfflineSnapshot, !isRefreshingInBackground else { return }
            isRefreshingInBackground = true
            Task { [weak self] in
                guard let self else { return }
                defer { self.isRefreshingInBackground = false }
                if let publishableKey = self.visitorSiteKey {
                    await self.loadAsVisitor(publishableKey: publishableKey, pageSlug: self.runtime.currentPageSlug ?? pageSlug, isBackgroundRefresh: true)
                } else {
                    await self.loadAsOwner(pageSlug: self.runtime.currentPageSlug ?? pageSlug, isBackgroundRefresh: true)
                }
            }
            return
        }
        state = .loading
        Task {
            if let publishableKey = visitorSiteKey {
                await loadAsVisitor(publishableKey: publishableKey, pageSlug: pageSlug, isBackgroundRefresh: false)
                return
            }
            await loadAsOwner(pageSlug: pageSlug, isBackgroundRefresh: false)
        }
    }

    private func loadAsOwner(pageSlug: String?, isBackgroundRefresh: Bool) async {
        do {
            let fetched = try await client.fetchDefinitionRawData(cmsId: cmsId)
            let definition = fetched.definition
            let digest = CmsSiteSnapshot.sha256Hex(fetched.rawData)
            if persistSnapshots {
                snapshotStore.saveAsync(fetched.rawData, cmsId: cmsId, visitorSiteKey: nil)
            }
            // Resolve the RLS site-key context: queries run with the site
            // key linked to this CMS, matching how the portal runs them.
            if client.siteKeyId == nil,
               let keys = try? await client.listSiteKeys(),
               let linked = keys.first(where: { $0.cmsDefinitionId == cmsId }) {
                client.siteKeyId = linked.id
                client.siteKeyPublishable = linked.publishableKey
            }
            // The admin fetch worked: the caller owns the site and sees
            // it as its designer does. Their member row, when they have
            // one, gives the email the bell and account menu use.
            self.runtime.canDesign = true
            if let publishable = client.siteKeyPublishable {
                self.runtime.membership = try? await client.fetchPortalMembership(siteKey: publishable)
            }
            self.wireDesignController(CmsDesignController(
                cmsId: cmsId, client: client, rawPages: fetched.rawPages
            ))
            if isBackgroundRefresh, (underOverlay?.digest ?? loadedSnapshotDigest) == digest {
                snapshotStore.markLiveRefreshed(cmsId: cmsId, visitorSiteKey: nil)
                isUsingOfflineSnapshot = false
                return
            }
            loadedSnapshotDigest = digest
            if let liveSnapshot = CmsSiteSnapshot.decode(from: fetched.rawData) {
                snapshotStore.recordMemorySnapshot(liveSnapshot, cmsId: cmsId, visitorSiteKey: nil, liveRefreshedAt: Date())
            }
            applyMetadata(
                theme: definition.theme,
                portal: definition.portalConfig,
                queries: definition.queries ?? [],
                views: definition.views ?? [],
                columnViews: definition.columnViews ?? [],
                cardViews: definition.cardViews ?? [],
                mutations: definition.mutations ?? [],
                tables: definition.tables ?? [],
                functions: definition.functions ?? [],
                widgets: definition.widgets ?? []
            )
            // An operation that can't be read costs what it runs, not the pages (takeOperations).
            try? self.runtime.bindOperations(definition.apiOperations, sessions: definition.recordEditSessions,
                                             functions: definition.functions)
            self.activeDesign = CmsPortalDesigns.chosen(cmsId: cmsId, designs: definition.portalConfig?.designs ?? [])
            self.storedShellPageId = definition.shellPageId
            let designed = CmsPortalDesigns.apply(
                pages: definition.pages ?? [],
                shellPageId: definition.shellPageId,
                landingPageId: definition.landingPageId,
                design: activeDesign
            )
            self.components = CmsComponents(definition.components)
            let library = self.components
            let pages = await Task.detached(priority: .userInitiated) {
                library.pages(designed.pages, shell: designed.shellPageId)
            }.value
            self.availablePages = pages
            self.allPages = pages
            self.shellPageId = designed.shellPageId
            self.landingPageId = designed.landingPageId
            self.shellPage = designed.shellPageId.flatMap { id in pages.first { $0.id == id } }
            loadedSnapshotDigest = digest
            isUsingOfflineSnapshot = false
            let landing = designed.landingPageId.flatMap { id in pages.first { $0.id == id } }
            let page = pageSlug.flatMap { slug in pages.first { $0.slug == slug } } ?? landing ?? pages.first
            if let page {
                self.present(page, animated: false)
            } else if let fallbackPage {
                self.present(fallbackPage, animated: false)
            } else if !isBackgroundRefresh {
                self.state = .error(
                    pageSlug.map { "No page with slug '\($0)'" } ?? "Definition has no pages"
                )
            }
            drawAgain()
        } catch {
            if !isBackgroundRefresh {
                self.state = .error(error.localizedDescription)
            }
        }
    }

    /// Visitor path: validate the site key, adopt its session token for all
    /// query runs, and read the definition from the validate response's
    /// embedded config — the same source a real portal visitor uses. Pages
    /// requiring auth are hidden (anonymous visitor, public role only).
    private func loadAsVisitor(publishableKey: String, pageSlug: String?, isBackgroundRefresh: Bool = false) async {
        guard let baseURL = URL(string: RipulDomain.demoURL) else {
            if !isBackgroundRefresh { state = .error("Bad base URL") }
            return
        }
        let request = UUID()
        revision = request
        let staticURL = client.definitionURL
        if let launch = client.launchSession, let origin = client.origin,
           client.signsInAsMember || client.visitorSendsSiteKey || client.preferClerkToken {
            let site = CmsPublicSite(origin: origin, cmsId: cmsId, visitorSiteKey: publishableKey,
                                     baseURL: baseURL, seedURL: launch.seedURL, definitionURL: staticURL)
            do {
                client.imageSite = site
                for try await data in launch.sites.updates(for: site, imagesFor: launch) {
                    guard launch.isActive, !Task.isCancelled, revision == request else { return }
                    if case .loaded = state, data == lastDefinition { continue }
                    let selected = lastDefinition == nil ? pageSlug : runtime.currentPageSlug
                    await installVisitor(publishableKey, token: nil, configData: data, pageSlug: selected,
                                         isBackgroundRefresh: false, request: request)
                    if case .loaded = state { lastDefinition = data }
                }
            } catch {
                guard launch.isActive, revision == request else { return }
                if case CmsSiteCache.Failure.denied = error {
                    lastDefinition = nil
                    state = .noAccess("Access to this site is unavailable.")
                } else if lastDefinition == nil {
                    state = .error("Couldn’t load the site. Check your connection and try again.")
                }
            }
            return
        }
        if let staticURL {
            let site = CmsPublicSite(origin: client.origin ?? "", cmsId: cmsId, definitionURL: staticURL)
            do {
                client.imageSite = site
                for try await data in CmsSiteCache.shared.updates(for: site) {
                    guard !Task.isCancelled, revision == request else { return }
                    if case .loaded = state, data == lastDefinition { continue }
                    let selected = lastDefinition == nil ? pageSlug : runtime.currentPageSlug
                    await installVisitor(publishableKey, token: nil, configData: data, pageSlug: selected,
                                         isBackgroundRefresh: isBackgroundRefresh, request: request)
                    if case .loaded = state { lastDefinition = data }
                }
            } catch {
                guard revision == request else { return }
                if case CmsSiteCache.Failure.denied = error {
                    lastDefinition = nil
                    state = .noAccess("Access to this site is unavailable.")
                } else if lastDefinition == nil && !isBackgroundRefresh {
                    state = .error("Couldn’t load the site. Check your connection and try again.")
                }
            }
            return
        }
        let result = await SiteKeyValidator.validate(siteKey: publishableKey, baseURL: baseURL, origin: client.origin)
        guard let token = result.sessionToken, let configJSON = result.configJSON,
              let configData = configJSON.data(using: .utf8) else {
            if !isBackgroundRefresh { state = .error("Site key validation failed") }
            return
        }
        await installVisitor(publishableKey, token: token, configData: configData, pageSlug: pageSlug,
                             isBackgroundRefresh: isBackgroundRefresh, request: request)
    }

    /// Who the person is to the site, and its pages as they may see them.
    private func installVisitor(_ publishableKey: String, token: String?, configData: Data, pageSlug: String?,
                                isBackgroundRefresh: Bool, request: UUID) async {
        guard revision == request, client.launchSession?.isActive != false else { return }
        client.siteKeyPublishable = publishableKey
        let previousMembership = self.membership
        let previousCanDesign = runtime.canDesign

        // Member mode: the host app's credentials (e.g. WAC's secret/secret-id)
        // or a token from the site's own sign-in (`portalTokenProvider`)
        // identify the user. Queries carry those — NOT the anonymous session
        // token — so the worker authenticates the member and applies their row
        // rules; the publishable key travels in the body for owner-context
        // hydration. Anonymous visitor mode keeps the session-token path
        // unchanged.
        var membership: CmsPortalMembership?
        // A site that signs people in by an emailed code (portalAuth 'email'):
        // its own sign-in, kept in the Keychain. Signed out, the person is a
        // visitor; signed in, a member or a guest (resolveSiteSignIn).
        visitorToken = token
        if token != nil, !client.signsInAsMember, runtime.siteSignIn == nil,
           await Task.detached(operation: { CmsSiteSignInConfig.signsInByEmail(configJSON: configData) }).value {
            let signIn = CmsSiteSignIn(siteKey: publishableKey, origin: client.origin ?? RipulDomain.demoURL)
            signIn.onChange = { [weak self] _ in
                Task { @MainActor in await self?.siteSignInChanged() }
            }
            runtime.siteSignIn = signIn
            if runtime.onSignOut == nil {
                runtime.onSignOut = { [weak signIn] in Task { await signIn?.signOut() } }
            }
        }
        if let signIn = runtime.siteSignIn {
            runtime.putAwayWhatOthersRead(than: signIn.email)
            membership = await resolveSiteSignIn(signIn, publishableKey: publishableKey)
            await runtime.personChanged(to: signIn.email)
        } else if client.signsInAsMember {
            client.visitorSessionToken = nil
            client.siteKeyId = publishableKey
            do {
                let me = try await client.fetchPortalMembership(siteKey: publishableKey)
                guard me.isMember else {
                    state = .noAccess("You don't have access to this portal yet. Ask an administrator to invite you.")
                    return
                }
                membership = me
            } catch let CmsClientError.http(code, _) where code == 401 || code == 403 {
                // Invite-only portals refuse non-members and blocked members
                // at the auth gate — a definitive access verdict.
                state = .noAccess("You don't have access to this portal. Ask an administrator to invite you.")
                return
            } catch {
                // Anything else (offline, 5xx, missing credentials) is a
                // FAILURE, surfaced as an error with its cause — it must
                // never masquerade as an access verdict.
                if !isBackgroundRefresh {
                    state = .error("Membership check failed: \(error.localizedDescription)")
                }
                return
            }
        } else if client.preferClerkToken {
            // First-party Ripul app site: definition loaded via site key (no /admin
            // required), while queries & mutations carry the signed-in user's Ripul
            // Clerk JWT directly.
            client.visitorSessionToken = nil
            client.visitorSiteKeyHeader = nil
            client.siteKeyId = publishableKey
            membership = CmsPortalMembership(isMember: true, role: client.userRole ?? "member", email: client.userEmail)
        } else if client.visitorSendsSiteKey {
            // The publishable key as X-Site-Key: the worker's site-key routes
            // run exposed queries with RLS held to that key.
            client.visitorSessionToken = nil
            client.visitorSiteKeyHeader = publishableKey
            client.siteKeyId = nil
        } else {
            client.visitorSessionToken = token
            // Body siteKeyId is unnecessary: the server derives the RLS site
            // key from the session token's auth context.
            client.siteKeyId = nil
        }
        self.membership = membership
        runtime.membership = membership
        runtime.canDesign = membership?.canDesign ?? false

        // A launch session keeps its own copy of the site, scoped to it (CmsSiteCache). The shared store is for
        // hosts without one.
        let shared = client.launchSession == nil
        if shared, persistSnapshots {
            snapshotStore.saveAsync(configData, cmsId: cmsId, visitorSiteKey: publishableKey)
        }
        let digest = await Task.detached { CmsSiteSnapshot.sha256Hex(configData) }.value
        guard revision == request, client.launchSession?.isActive != false else { return }

        // Delegated design: a member with canDesign edits through the
        // per-site design endpoint. The pages go to the controller RAW (the
        // embedded config is the complete pages array — the save replaces
        // it wholesale, so nothing the renderer can't see may be dropped).
        if membership?.canDesign == true, designController == nil {
            struct RawConfig: Codable {
                struct Cms: Codable { var pages: [CmsJSON]? }
                var cms: Cms?
            }
            let rawPages = await Task.detached {
                (try? JSONDecoder().decode(RawConfig.self, from: configData))?.cms?.pages ?? []
            }.value
            guard revision == request, client.launchSession?.isActive != false else { return }
            wireDesignController(CmsDesignController(
                cmsId: cmsId, client: client, rawPages: rawPages,
                delegatedSiteKey: publishableKey
            ))
        }

        let membershipChanged = previousMembership != membership || previousCanDesign != runtime.canDesign
        if shared, isBackgroundRefresh, (underOverlay?.digest ?? loadedSnapshotDigest) == digest, !membershipChanged {
            snapshotStore.markLiveRefreshed(cmsId: cmsId, visitorSiteKey: publishableKey)
            isUsingOfflineSnapshot = false
            return
        }

        let decoded = await Task.detached(priority: .userInitiated) { CmsSiteSnapshot.decode(from: configData) }.value
        guard revision == request, client.launchSession?.isActive != false else { return }
        guard let live = decoded else {
            // A site this app can't read may be one that says the app is too old for it.
            update = CmsSiteApp.running(CmsPortalConfig.read(from: configData)?.apps).flatMap { $0.tooOld ? $0 : nil }
            if !isBackgroundRefresh { state = .error("Site key has no embedded CMS config") }
            return
        }
        loadedSnapshotDigest = digest
        if shared {
            snapshotStore.recordMemorySnapshot(live, cmsId: cmsId, visitorSiteKey: publishableKey, liveRefreshedAt: Date())
        }
        let snapshot = drawn(live)
        applyMetadata(
            theme: snapshot.theme,
            portal: snapshot.portalConfig,
            queries: snapshot.queries,
            views: snapshot.views,
            columnViews: snapshot.columnViews,
            cardViews: snapshot.cardViews,
            mutations: snapshot.mutations,
            tables: snapshot.tables,
            functions: snapshot.functions,
            widgets: snapshot.widgets
        )
        // A host that signs people in to its own service has nothing to show without them.
        guard takeOperations(snapshot) || client.launchSession == nil else {
            state = .error("This site has an invalid operation or edit session.")
            return
        }
        activeDesign = CmsPortalDesigns.chosen(cmsId: cmsId, designs: snapshot.portalConfig?.designs ?? [])
        storedShellPageId = snapshot.shellPageId
        let designed = CmsPortalDesigns.apply(
            pages: snapshot.pages,
            shellPageId: snapshot.shellPageId,
            landingPageId: snapshot.landingPageId,
            design: activeDesign
        )
        components = CmsComponents(snapshot.components)
        let allPages = CmsComponents.bareShell(designed.pages, shell: designed.shellPageId)
        let visible = allPages.filter { CmsPageVisibility.canView($0, membership: membership) }
        availablePages = visible
        self.allPages = allPages
        shellPageId = designed.shellPageId
        landingPageId = designed.landingPageId
        // The shell is CHROME, not routable content — resolve it from ALL
        // pages. Its own auth flag doesn't gate it (the web router renders
        // the shell for every visitor and gates only the routed pages;
        // WAC's shell page is auth-defaulted and was silently dropped here).
        shellPage = designed.shellPageId.flatMap { id in allPages.first { $0.id == id } }
        loadedSnapshotDigest = snapshot.digest
        isUsingOfflineSnapshot = false
        let landing = designed.landingPageId.flatMap { id in visible.first { $0.id == id } }
        if client.launchSession != nil {
            let requested = pageSlug ?? preferredFirstPage
            let first = visible.first { $0.slug == requested } ?? landing ?? visible.first
            if let first {
                let plan = CmsPagePreflight(first, shell: shellPage, runtime: runtime)
                runtime.preflight(plan)
                await CmsImageCache.shared.prepare(Array(plan.assets))
                guard revision == request, client.launchSession?.isActive == true else { return }
            }
        }
        // A page a newer copy of the site no longer has gives way to the landing page; one asked for by name says so.
        if let pageSlug, lastDefinition == nil || visible.contains(where: { $0.slug == pageSlug }) {
            if let page = visible.first(where: { $0.slug == pageSlug }) {
                present(page, animated: false)
            } else if allPages.contains(where: { $0.slug == pageSlug }) {
                state = .error(
                    membership == nil
                        ? "Page requires sign-in — not visible to anonymous visitors"
                        : "Page not visible to your role"
                )
            } else if let fallbackPage {
                present(fallbackPage, animated: false)
            } else {
                state = .error("No page with slug '\(pageSlug)'")
            }
        } else if let entry = landing ?? visible.first {
            present(entry, animated: false)
        } else if !isBackgroundRefresh {
            state = .error(membership == nil ? "No public pages on this portal" : "No pages visible to your role")
        }
    }

    /// The visitor's site-key session token, kept for a site whose own
    /// sign-in can come and go (an emailed-code site).
    private var visitorToken: String?

    /// Who the person is on an emailed-code site, and how its queries run:
    /// signed in as one of its members, as that member (the session as the
    /// Bearer); signed in as a guest (not a member: a guest who signed in to
    /// see a booking), or signed out, as a visitor. A session the server no
    /// longer knows is forgotten. A failed lookup leaves them a visitor, as the
    /// web's portal treats it (`isMember: false`).
    private func resolveSiteSignIn(_ signIn: CmsSiteSignIn, publishableKey: String) async -> CmsPortalMembership? {
        client.visitorSiteKeyHeader = nil
        client.siteSessionToken = nil
        client.visitorSessionToken = visitorToken
        client.siteKeyId = nil
        guard signIn.isSignedIn else { return nil }
        client.siteSessionToken = { await MainActor.run { signIn.token() } }
        client.visitorSessionToken = nil
        client.siteKeyId = publishableKey
        let me: CmsPortalMembership
        do {
            me = try await client.fetchPortalMembership(siteKey: publishableKey)
        } catch CmsClientError.http(401, _) {
            signIn.forget()
            me = CmsPortalMembership(isMember: false)
        } catch {
            me = CmsPortalMembership(isMember: false, email: signIn.email)
        }
        if !me.isMember {
            client.siteSessionToken = nil
            client.visitorSessionToken = visitorToken
            client.siteKeyId = nil
        }
        var known = me
        if known.email == nil { known.email = signIn.email }
        return signIn.isSignedIn ? known : nil
    }

    /// Signed in or out: read who the person is again and which pages they
    /// can open, keeping the pages on screen (no reload).
    func siteSignInChanged() async {
        guard let signIn = runtime.siteSignIn, let publishableKey = visitorSiteKey else { return }
        runtime.putAwayWhatOthersRead(than: signIn.email)
        let membership = await resolveSiteSignIn(signIn, publishableKey: publishableKey)
        self.membership = membership
        runtime.membership = membership
        runtime.canDesign = membership?.canDesign ?? false
        availablePages = allPages.filter { CmsPageVisibility.canView($0, membership: membership) }
        runtime.pageTitles = Dictionary(availablePages.map { ($0.slug, $0.title) }, uniquingKeysWith: { first, _ in first })
        runtime.pagesOnOffer = Dictionary(availablePages.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        await runtime.personChanged(to: signIn.email)
        runtime.signInGeneration += 1
    }

    /// Swap the rendered page (native routing). Unknown or auth-hidden
    /// slugs are ignored — same outcome as a dead link on the web.
    func show(pageSlug: String) {
        guard let page = availablePages.first(where: { $0.slug == pageSlug }) else { return }
        present(page, animated: true)
    }

    // MARK: - Design mode

    private func wireDesignController(_ controller: CmsDesignController) {
        controller.onPagesDidChange = { [weak self] in self?.designPagesDidChange() }
        designController = controller
    }

    /// Re-present the rendered page(s) after a design edit: decode the
    /// mutated tree, refresh shell + visibility, and swap the loaded page /
    /// outlet for their updated values so blocks re-render with the new
    /// props. Identity is stable (same page ids), so scroll position and
    /// runtime state survive — the web's optimistic local update reading.
    private func designPagesDidChange() {
        guard let controller = designController else { return }
        let designed = CmsPortalDesigns.apply(
            pages: controller.typedPages, shellPageId: storedShellPageId,
            landingPageId: nil, design: activeDesign
        )
        let typed = components.pages(designed.pages, shell: designed.shellPageId)
        allPages = typed
        if let current = shellPage?.id {
            shellPage = typed.first { $0.id == current }
        }
        if visitorSiteKey != nil {
            availablePages = typed.filter { CmsPageVisibility.canView($0, membership: membership) }
        } else {
            availablePages = typed
        }
        if let outlet = runtime.outletPage {
            if let updated = typed.first(where: { $0.id == outlet.id }) {
                runtime.outletPage = updated
            }
            if case .loaded(let shell) = state,
               let updatedShell = typed.first(where: { $0.id == shell.id }) {
                state = .loaded(updatedShell)
            }
        } else if case .loaded(let current) = state,
                  let updated = typed.first(where: { $0.id == current.id }) {
            state = .loaded(updated)
        }
    }

    /// Present a page — the shell pattern's fork. With a designated shell,
    /// the SHELL renders as persistent chrome and the target page renders
    /// inside its pageOutlet (an outlet-only swap when the shell is already
    /// up, so nav drawers and their edge-swipe registrations persist). The
    /// shell itself (or no shell) renders standalone.
    /// True when a shell page carries only headless app-shell blocks (`tabBar`
    /// and `pageOutlet`) and zero visible page chrome. Standalone `CmsPageView`
    /// renders the target page directly so per-section scroll culling and
    /// reorderable list hosts stay intact.
    private static func isHeadlessTabBarShell(_ page: CmsPage) -> Bool {
        guard let blocks = page.blocks?.allBlocks(), !blocks.isEmpty else { return false }
        let hasTabBar = blocks.contains { $0.type == CmsTabBarConfig.blockType }
        let onlyHeadless = blocks.allSatisfy { $0.type == CmsTabBarConfig.blockType || $0.type == "pageOutlet" }
        return hasTabBar && onlyHeadless
    }

    private func present(_ page: CmsPage, animated: Bool) {
        // PortalPageView's layoutShell: none when the page hides it, else the
        // page's own shell, else the site's. A headless tab-bar-only shell is
        // consumed by CmsAppView and never wraps standalone CmsPageView pages.
        let resolvedShell: CmsPage? = page.hideShell == true ? nil
            : page.shellPageId.flatMap { id in allPages.first { $0.id == id } }
                ?? shellPageId.flatMap { id in allPages.first { $0.id == id } }
        let wrapInShell = resolvedShell.map { !Self.isHeadlessTabBarShell($0) } ?? false
        if resolvedShell?.id != shellPage?.id {
            shellPage = resolvedShell
            runtime.outletPage = nil
        }
        if wrapInShell, let shell = resolvedShell, page.id != shell.id {
            applyPageContext(page)
            if isShowingShell {
                if animated {
                    withAnimation(.snappy) { runtime.outletPage = page }
                } else {
                    runtime.outletPage = page
                }
            } else {
                runtime.outletPage = page
                setState(.loaded(shell), animated: animated)
            }
        } else {
            runtime.outletPage = nil
            applyPageContext(page)
            setState(.loaded(page), animated: animated)
        }
    }

    private var isShowingShell: Bool {
        guard case .loaded(let current) = state, let shell = shellPage else { return false }
        return current == shell
    }

    private func setState(_ new: State, animated: Bool) {
        if animated {
            withAnimation(.snappy) { state = new }
        } else {
            state = new
        }
    }

    /// Page-scoped runtime context: nav active-state slug + the page's
    /// native sidebar affordances. Swipe-slot registrations are NOT
    /// cleared here — registering views own their lifecycle (register on
    /// appear, unregister on disappear), so the shell's nav survives
    /// outlet swaps while a departing page's panels clean up after
    /// themselves.
    func applyPageContext(_ page: CmsPage) {
        if client.launchSession != nil, runtime.currentPageSlug != page.slug {
            runtime.preflight(CmsPagePreflight(page, shell: shellPage, runtime: runtime))
        }
        runtime.currentPageSlug = page.slug
        runtime.pageSidebarIcon = page.mobileBurgers == "none" ? false : (page.nativeSidebarIcon ?? false)
        runtime.pageSidebarEdgeSwipe = page.nativeSidebarEdgeSwipe ?? true
        // Populate columnDefs registry from this page's columnDefs blocks —
        // native twin of the web's GridApiRegistry (blocks register at render time).
        if let blocks = page.blocks {
            runtime.columnDefs = Dictionary(
                blocks.allBlocks()
                    .filter { $0.type == "columnDefs" }
                    .compactMap { block -> (String, [CmsJSON])? in
                        guard let slug = block.slug,
                              case .array(let cols) = block.props["columns"] ?? .null
                        else { return nil }
                        return (slug, cols)
                    },
                uniquingKeysWith: { first, _ in first }
            )
        } else {
            runtime.columnDefs = [:]
        }
    }
}

/// Outer positioning layer — owns the drag gesture and persisted offset.
/// Intentionally NOT @ObservedObject on runtime: runtime @Published changes
/// (selectedBlockId, isDesignMode, etc.) must not re-render this view or
/// they interfere with @GestureState and cause the pill to flicker during drag.
private struct CmsDesignFloatingToolbar: View {
    let runtime: CmsRuntime
    let controller: CmsDesignController?
    @Binding var showDiagnostics: Bool

    @StoredDefault("io.ripul.cms.toolbar.dx") private var savedDX: Double = 0
    @StoredDefault("io.ripul.cms.toolbar.dy") private var savedDY: Double = 0
    @GestureState private var liveTranslation: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            HStack(spacing: 0) {
                Spacer()
                CmsDesignPill(runtime: runtime, controller: controller, showDiagnostics: $showDiagnostics)
                    .padding(16)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 4)
                            .updating($liveTranslation) { val, state, _ in state = val.translation }
                            .onEnded { val in
                                savedDX += Double(val.translation.width)
                                savedDY += Double(val.translation.height)
                            }
                    )
            }
        }
        .offset(x: CGFloat(savedDX) + liveTranslation.width, y: CGFloat(savedDY) + liveTranslation.height)
    }
}

/// Inner pill — observes runtime for button state and sheet presentation.
/// Re-renders here are fine; they don't touch the gesture layer above.
private struct CmsDesignPill: View {
    @ObservedObject var runtime: CmsRuntime
    let controller: CmsDesignController?
    @Binding var showDiagnostics: Bool

    var body: some View {
        pillContent
            .cmsSheet(isPresented: inspectorOpen) {
                if let blockId = runtime.selectedBlockId, let ctrl = controller {
                    CmsPropertyInspectorView(blockId: blockId, controller: ctrl)
                        .environmentObject(runtime)
                        .inspectorDetents()
                }
            }
    }

    private var inspectorOpen: Binding<Bool> {
        Binding(
            get: { controller != nil && runtime.isDesignMode && runtime.selectedBlockId != nil },
            set: { open in
                if !open {
                    runtime.selectedBlockId = nil
                    Task { await controller?.saveNow() }
                }
            }
        )
    }

    @ViewBuilder
    private var pillContent: some View {
        HStack(spacing: 2) {
            if controller != nil {
                pillButton(icon: "pencil", label: "Edit", active: runtime.isDesignMode) {
                    runtime.isDesignMode = true
                }
                pillButton(icon: "eye", label: "Preview", active: !runtime.isDesignMode) {
                    guard runtime.isDesignMode else { return }
                    runtime.isDesignMode = false
                    runtime.selectedBlockId = nil
                    Task { await controller?.saveNow() }
                }
                pillDivider
            }
            pillButton(icon: "ladybug", label: nil, active: false) {
                showDiagnostics = true
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background { pillBackground }
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
        .cmsInspectorID("Cms.designToolbar")
    }

    @ViewBuilder
    private var pillBackground: some View {
        if #available(iOS 26, macOS 26, *) {
            Capsule().glassEffect(.clear)
        } else {
            Capsule().fill(.ultraThinMaterial)
        }
    }

    private func pillButton(icon: String, label: String?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .ripulEvenLoneIcon(runtime.theme.font(exactly: 12, weight: .medium))
                if let label {
                    Text(label)
                        .font(runtime.theme.font(exactly: 12, weight: .medium))
                }
            }
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(active ? Color.accentColor.opacity(0.15) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.25))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 2)
    }
}

private extension View {
    /// Inspector sheet sizing — medium/large detents where available, with
    /// background interaction so tapping another block swaps the sheet's
    /// subject without dismissing (the web's click-around-the-panel loop).
    @ViewBuilder
    func inspectorDetents() -> some View {
        self
            .ripulSheet(.page, detents: [.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
}

/// Invisible screen-edge swipe zone — sits OVER the page content (nested
/// scroll views can't steal the touch). When the page CLAIMS the edge (a
/// registered panel, drawer closed, edge swipe on), the swipe slides the
/// panel in TRACKING the finger, committing or settling back on release
/// with flick prediction. When it can't claim and an `onExit` handler is
/// set (leading edge only), the swipe DELEGATES UP: a decisive inward pull
/// exits the portal — first swipe = hamburger, second = exit. 22pt wide:
/// the intended edge affordance without blocking content interaction.
private struct CmsEdgeSwipeStrip: View {
    @ObservedObject var runtime: CmsRuntime
    let edge: CmsRuntime.DrawerRequest.Edge
    let onExit: (() -> Void)?

    private enum Mode { case idle, opening, exiting }
    @State private var mode: Mode = .idle


    private var slot: CmsPageBlocks? {
        edge == .leading ? runtime.edgeSwipeLeftSlot : runtime.edgeSwipeRightSlot
    }
    private var claims: Bool {
        runtime.pageSidebarEdgeSwipe && slot != nil && runtime.openDrawer == nil
    }

    private func travel(_ dx: CGFloat) -> CGFloat {
        max(0, edge == .leading ? dx : -dx)
    }

    var body: some View {
        if (runtime.pageSidebarEdgeSwipe && slot != nil) || onExit != nil {
            Color.clear
                .frame(width: 22)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { changed($0.translation.width) }
                        .onEnded { ended($0.translation.width, predicted: $0.predictedEndTranslation.width) }
                )
        }
    }

    private func changed(_ dx: CGFloat) {
        if mode == .idle {
            if claims, let slot {
                mode = .opening
                runtime.beginInteractiveDrawer(edge: edge, slot: slot)
            } else if onExit != nil {
                mode = .exiting
            } else {
                return
            }
        }
        if mode == .opening {
            // UIKit moves it (`CmsDrawerTrack`); nothing here re-renders.
            runtime.dragDrawer(pulled: travel(dx), edge: edge)
        }
    }

    private func ended(_ dx: CGFloat, predicted: CGFloat) {
        defer { mode = .idle }
        let pulled = travel(dx)
        let predicted = travel(predicted)
        switch mode {
        case .idle:
            break
        case .exiting:
            if pulled > 60 || predicted > 120 {
                onExit?()
            }
        case .opening:
            // The predicted end over the drag's last stretch stands in for a velocity.
            runtime.releaseDrawer(velocity: (predicted - pulled) * 4, edge: edge)
        }
    }
}



/// Where an edge drag may start: within 22 points of the screen's edge.
enum CmsEdgeDrag {
    static let width: CGFloat = 22

    static func startsAtEdge(_ x: CGFloat, width screen: CGFloat, leading: Bool) -> Bool {
        leading ? x <= width : x >= screen - width
    }
}

/// `titleDisplay: 'hidden'`: no large title, and the bar stays hidden at the
/// top of the scroll. A pushed page keeps its bar for its back button, with
/// no title.
struct CmsPageTitleDisplay: ViewModifier {
    let hidden: Bool
    let pushedPage: Bool?
    @Environment(\.isPresented) private var hostPresented

    func body(content: Content) -> some View {
        #if os(iOS)
        if hidden {
            // Keep one scroll view when another destination covers this page.
            // A change of presentation must not swap out the content branch.
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar((pushedPage ?? hostPresented) ? .automatic : .hidden, for: .navigationBar)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// The runtime's notice: a capsule at the foot of the page, the success
/// message with a run's warning beside it.
struct CmsNoticeView: View {
    @ObservedObject var runtime: CmsRuntime

    var body: some View {
        if let notice = runtime.notice {
            VStack(alignment: .leading, spacing: 6) {
                if let message = notice.message {
                    Label(message, systemImage: "checkmark.circle.fill")
                }
                if let warning = notice.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.ripul(.warning))
                        .cmsInspectorID("Cms.notice.warning")
                }
            }
            .font(runtime.theme.words(.subheadline))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .cmsInspectorID("Cms.notice")
        }
    }
}


/// Reports the pinned block's height for its place in the list: measured with
/// `onGeometryChange` and written straight into the object the place observes
/// (`CmsPinnedLayers` hands it down). A `GeometryReader` preference set during
/// layout kept its first value on iOS 27 when the block was first laid out
/// narrow (117 points, as a tab appears). A preference fed from state was no
/// better: it changed in the frame that read it ("Bound preference
/// CmsPinnedHeightKey tried to update multiple times per frame"), SwiftUI
/// dropped the later values, and WAC Next's Home kept the 926-point height its
/// header had while the page first laid out, so every card sat below the
/// screen until something laid the page out again (3 November 2026).
struct CmsPinnedHeightReport: ViewModifier {
    let resize: CmsPinnedResize
    @Environment(\.cmsPinnedHeight) private var place
    @Environment(\.cmsPinnedLiveResize) private var liveResize

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard let place, place.value != height else { return }
                withAnimation(resize.animation(measured: place.value != nil, live: liveResize?.active == true)) {
                    place.value = height
                }
            }
    }
}

/// Resolves dynamic `@querySlug.column` tokens in a page's `title` without
/// forcing the whole `CmsPageBody` scroll view to re-render on unrelated runtime updates.
private struct CmsDynamicNavTitleModifier: ViewModifier {
    let page: CmsPage
    let titleHidden: Bool
    var skip: Bool = false
    @ObservedObject var runtime: CmsRuntime
    @Environment(\.cmsThemedTitle) private var themed

    private var resolvedTitle: String {
        guard !titleHidden else { return "" }
        let template = page.title
        guard template.contains("@") else { return template }
        let pattern = try? NSRegularExpression(pattern: #"@([A-Za-z_]\w*)\.([A-Za-z_]\w*)"#)
        let ns = template as NSString
        let matches = pattern?.matches(in: template, range: NSRange(location: 0, length: ns.length)) ?? []
        guard !matches.isEmpty else { return runtime.resolveTemplate(template) }
        var out = ""
        var cursor = 0
        var anyUnresolved = false
        for m in matches {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let slug = ns.substring(with: m.range(at: 1))
            let col = ns.substring(with: m.range(at: 2))
            if let row = runtime.recordRow(for: slug), let val = row[col], val != .null, !val.displayString.isEmpty {
                out += val.displayString
            } else {
                anyUnresolved = true
            }
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        if anyUnresolved {
            let fallback = page.documentTitle?.split(separator: "·").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return fallback
        }
        return out
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if skip {
            content
        } else {
            content.navigationTitle(resolvedTitle)
                .toolbar { if themed { CmsSheetTitle(title: resolvedTitle, theme: runtime.theme) } }
        }
    }
}

/// Hosts a sticky bottom comment composer bar (`comments` block with
/// `composerPlacement: "stickyBottom"`) whenever that block is visible on the
/// active page tab, keeping it cleanly above any host bottom tab bar.
private struct CmsStickyCommentsHostModifier: ViewModifier {
    let blocks: CmsPageBlocks?
    @ObservedObject var runtime: CmsRuntime
    @Environment(\.ripulBottomBarFrame) private var bottomBarFrame
    @State private var hostMaxY: CGFloat = 0

    func body(content: Content) -> some View {
        let activeBlock = CmsLevers.stickyBottomComments(blocks, runtime: runtime)
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let activeBlock {
                    CmsCommentsStickyComposerView(
                        block: activeBlock,
                        bottomClearance: bottomClearance
                    )
                    .environmentObject(runtime)
                }
            }
            // Measure AFTER safeAreaInset so inset growth does not shrink hostMaxY
            // and collapse bottomClearance back to 0 (matches BugDetailView).
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { hostMaxY = $0 }
    }

    private var bottomClearance: CGFloat {
        #if os(iOS)
        guard let bar = bottomBarFrame, hostMaxY > 0 else { return 0 }
        let overlap = hostMaxY - (bar.minY - 8)
        return overlap > 0 ? overlap : 0
        #else
        return 0
        #endif
    }
}

#if os(iOS)
struct CmsHostScrollEdgeEffectModifier: ViewModifier {
    let hide: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), hide {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}
#endif

/// Generic native sheet allowing users to reorder, hide/show, and reset keyed
/// `section` blocks on any CMS page (triggered by `actionType: "editSections"`).
private struct CmsSectionEditorPresenter: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    let page: CmsPage?

    func body(content: Content) -> some View {
        content.cmsSheet(isPresented: $runtime.showingSectionEditor) {
            CmsSectionEditorSheet(runtime: runtime, page: page)
        }
    }
}

struct CmsSectionEditorSheet: View {
    @ObservedObject var runtime: CmsRuntime
    let page: CmsPage?
    @Environment(\.dismiss) private var dismiss

    private struct SectionMeta: Identifiable {
        let key: String
        let title: String
        let icon: String
        var id: String { key }
    }

    private var defaultSections: [SectionMeta] {
        guard let blocks = page?.blocks else { return [] }
        let items: [CmsBlock]
        switch blocks {
        case .list(let arr, _), .canvas(let arr, _, _, _), .carousel(let arr, _): items = arr
        default: items = []
        }
        return items.compactMap { block in
            guard block.type == "section", let key = block.props.string("sectionKey"), !key.isEmpty else { return nil }
            let title = block.props.string("heading") ?? block.name ?? key
            let rawIcon = block.props.string("sectionIcon")
            let icon = rawIcon.map { CmsNavIcon.symbol(for: $0) ?? $0 } ?? "square.grid.2x2"
            return SectionMeta(key: key, title: title, icon: icon)
        }
    }

    private var orderedKeys: [String] {
        let defaults = defaultSections.map(\.key)
        guard !runtime.sectionOrder.isEmpty else { return defaults }
        let valid = runtime.sectionOrder.filter { defaults.contains($0) }
        let missing = defaults.filter { !valid.contains($0) }
        return valid + missing
    }

    var body: some View {
        let byKey = Dictionary(uniqueKeysWithValues: defaultSections.map { ($0.key, $0) })
        let keys = orderedKeys
        let defaultKeys = defaultSections.map(\.key)
        NavigationStack {
            List {
                Section {
                    ForEach(keys, id: \.self) { key in
                        if let meta = byKey[key] {
                            Toggle(isOn: Binding(
                                get: { !runtime.hiddenSections.contains(key) },
                                set: { shown in
                                    var hidden = runtime.hiddenSections
                                    if shown { hidden.remove(key) } else { hidden.insert(key) }
                                    runtime.hiddenSections = hidden
                                    runtime.onSectionLayoutChange?(keys, hidden, runtime.foldedSections)
                                }
                            )) {
                                Label(meta.title, systemImage: meta.icon)
                            }
                        }
                    }
                    .onMove { from, to in
                        var next = keys
                        next.move(fromOffsets: from, toOffset: to)
                        runtime.sectionOrder = next
                        runtime.onSectionLayoutChange?(next, runtime.hiddenSections, runtime.foldedSections)
                    }
                } footer: {
                    Text("Drag to reorder. A section with nothing to show stays out of the way even when it is on. Tap a section's title to fold it away; it stays folded until you tap it again.")
                }
                Section {
                    Button("Restore the Usual Layout") {
                        runtime.sectionOrder = defaultKeys
                        runtime.hiddenSections = []
                        runtime.foldedSections = []
                        runtime.onSectionLayoutChange?(defaultKeys, [], [])
                    }
                    .disabled(keys == defaultKeys && runtime.hiddenSections.isEmpty && runtime.foldedSections.isEmpty)
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("Edit Sections")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
