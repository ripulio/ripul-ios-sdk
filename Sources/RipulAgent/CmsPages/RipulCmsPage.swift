import RipulCmsCore
import SwiftUI

/// Who a page of Ripul's own site is read as, where that isn't whoever `RipulFirstPartyCms` was set up with.
public struct RipulCmsSignIn {
    public var getToken: () -> String?
    public var baseURL: String
    public var userRole: String?

    public init(getToken: @escaping () -> String?, baseURL: String = RipulDomain.llmProxyURL, userRole: String? = nil) {
        self.getToken = getToken
        self.baseURL = baseURL
        self.userRole = userRole
    }
}

/// One of Ripul's own screens: a page of the `ripul-app` site, drawn by the CMS renderer in the app's
/// theme and fed by the screen that shows it.
///
/// The renderer is a module above this one (docs/modules.md). A screen here, or in Ripul's app, says
/// which page and what is on it, and `RipulCmsScreens` draws it, so none of them compiles again for a
/// change in the renderer. An app built without that module shows nothing in its place.
public struct RipulCmsPage: View {
    /// What the page's own rows of a query are, for `onDrillNavigation`.
    public typealias SelectedRow = @MainActor (_ query: String) -> [String: CmsJSON]?

    /// Brings a row into view.
    public struct ScrollToRow: Equatable {
        public let rowId: String
        /// A new one asks again for the same row.
        public let token: String
        public init(rowId: String, token: String) {
            self.rowId = rowId
            self.token = token
        }
    }

    package var pageSlug: String
    package var siteKey: String?
    package var signIn: RipulCmsSignIn?
    package var edgeSwipeEnabled: Bool
    package var navigationPath: Binding<NavigationPath>?
    package var initialSelections: [String: [[String: CmsJSON]]]
    package var embeddedInScrollView: Bool
    package var embeddedPadding: EdgeInsets?
    package var authReady: Bool
    package var reloadSignal: Int
    package var onDrillNavigation: ((String, SelectedRow) -> Void)?
    package var hostData: [String: [[String: CmsJSON]]]
    package var hostDataRevision: Int?
    package var hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)?
    package var hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView]
    package var onHostRefresh: (() async -> Void)?
    package var sectionOrder: [String]
    package var hiddenSections: Set<String>
    package var foldedSections: Set<String>
    package var onSectionLayoutChange: (@MainActor ([String], Set<String>, Set<String>) -> Void)?
    package var showsDesignTools: Bool?
    package var scrollPerfPath: String?
    package var managesNavigationTitle: Bool
    package var hidesTopEdgeEffect: Bool
    package var ignoresTopSafeArea: Bool
    package var bundledSnapshot: Data?
    package var enableOfflineSnapshotCache: Bool
    package var fallbackPageJSON: String?
    package var scrollToRow: ScrollToRow?

    /// `siteKey` left out is the one `RipulFirstPartyCms` was set up with.
    public init(
        pageSlug: String,
        siteKey: String? = nil,
        signIn: RipulCmsSignIn? = nil,
        edgeSwipeEnabled: Bool = true,
        navigationPath: Binding<NavigationPath>? = nil,
        initialSelections: [String: [[String: CmsJSON]]] = [:],
        embeddedInScrollView: Bool = false,
        embeddedPadding: EdgeInsets? = nil,
        authReady: Bool = true,
        reloadSignal: Int = 0,
        onDrillNavigation: ((String, SelectedRow) -> Void)? = nil,
        hostData: [String: [[String: CmsJSON]]] = [:],
        hostDataRevision: Int? = nil,
        hostActionHandler: (@MainActor (String, [String: CmsJSON]) -> Void)? = nil,
        hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:],
        onHostRefresh: (() async -> Void)? = nil,
        sectionOrder: [String] = [],
        hiddenSections: Set<String> = [],
        foldedSections: Set<String> = [],
        onSectionLayoutChange: (@MainActor ([String], Set<String>, Set<String>) -> Void)? = nil,
        showsDesignTools: Bool? = nil,
        scrollPerfPath: String? = nil,
        managesNavigationTitle: Bool = true,
        hidesTopEdgeEffect: Bool = true,
        ignoresTopSafeArea: Bool = true,
        bundledSnapshot: Data? = nil,
        enableOfflineSnapshotCache: Bool = false,
        fallbackPageJSON: String? = nil,
        scrollToRow: ScrollToRow? = nil
    ) {
        self.pageSlug = pageSlug
        self.siteKey = siteKey
        self.signIn = signIn
        self.edgeSwipeEnabled = edgeSwipeEnabled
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
        self.showsDesignTools = showsDesignTools
        self.scrollPerfPath = scrollPerfPath
        self.managesNavigationTitle = managesNavigationTitle
        self.hidesTopEdgeEffect = hidesTopEdgeEffect
        self.ignoresTopSafeArea = ignoresTopSafeArea
        self.bundledSnapshot = bundledSnapshot
        self.enableOfflineSnapshotCache = enableOfflineSnapshotCache
        self.fallbackPageJSON = fallbackPageJSON
        self.scrollToRow = scrollToRow
    }

    public var body: some View {
        RipulCmsHooks.page.value?(self)
    }
}

/// What the chat and Ripul's screens need of the CMS renderer. `RipulCmsScreens` fills them.
package enum RipulCmsHooks {
    package static let page = RipulHook<@MainActor (RipulCmsPage) -> AnyView>()
    /// A `cms-block` fence in a message.
    package static let messageBlock = RipulHook<@MainActor (_ source: String) -> AnyView>()
    package static let purgeMessageBlocks = RipulHook<@Sendable () -> Void>()
    /// Forgets who this account was signed in as on its sites, in Sites.
    package static let forgetSiteSignIns = RipulHook<@Sendable () -> Void>()
    /// The builds of one app, for the Solutions screen. `RipulBuilds` fills it.
    package static let builds = RipulHook<@MainActor (_ app: String, _ baseURL: URL, _ token: @escaping () -> String?) -> AnyView>()
}
