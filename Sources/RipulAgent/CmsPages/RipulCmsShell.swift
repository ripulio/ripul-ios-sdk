import RipulCmsCore
import SwiftUI

/// Ripul's own app shell: the tabs of the `ripul-app` site, with the app's screens for its pages and
/// the app's own bars around them. Drawn by the CMS renderer through `RipulCmsScreens`, as a
/// `RipulCmsPage` is, so the app's shell doesn't compile again for a change in the renderer.
public struct RipulCmsShell: View {
    /// A tab the app draws whole.
    public struct HostTab {
        public let id: String
        public let title: String
        public let systemImage: String
        public init(id: String, title: String, systemImage: String) {
            self.id = id
            self.title = title
            self.systemImage = systemImage
        }
    }

    /// What the app's bars are drawn from.
    public struct Context {
        public let layout: CmsAppTabLayout
        public let selectedTabID: Binding<String>
        public let chrome: CmsShellChrome
        public let renderTabContent: @MainActor (String) -> AnyView

        package init(layout: CmsAppTabLayout, selectedTabID: Binding<String>, chrome: CmsShellChrome,
                     renderTabContent: @escaping @MainActor (String) -> AnyView) {
            self.layout = layout
            self.selectedTabID = selectedTabID
            self.chrome = chrome
            self.renderTabContent = renderTabContent
        }
    }

    package let siteKey: String
    package let chrome: CmsShellChrome
    package let hasAccount: Bool
    package let hostTabs: [HostTab]
    package let pageSlugs: [String]
    package let bundledSnapshot: Data?
    package let hostTab: @MainActor (String) -> AnyView
    package let page: @MainActor (String) -> AnyView
    package let container: @MainActor (Context) -> AnyView

    /// `hostTab` draws one of `hostTabs` by its id, and `page` the app's screen for a page of the site by its slug.
    public init(
        siteKey: String,
        chrome: CmsShellChrome,
        hasAccount: Bool,
        hostTabs: [HostTab],
        pageSlugs: [String],
        bundledSnapshot: Data?,
        hostTab: @escaping @MainActor (String) -> AnyView,
        page: @escaping @MainActor (String) -> AnyView,
        container: @escaping @MainActor (Context) -> AnyView
    ) {
        self.siteKey = siteKey
        self.chrome = chrome
        self.hasAccount = hasAccount
        self.hostTabs = hostTabs
        self.pageSlugs = pageSlugs
        self.bundledSnapshot = bundledSnapshot
        self.hostTab = hostTab
        self.page = page
        self.container = container
    }

    public var body: some View {
        RipulCmsHooks.shell.value?(self)
    }

    /// The tabs to draw on the first frame, from the site as it was last read or as the app carries it.
    @MainActor
    public static func coldBootLayout(siteKey: String?, bundledSnapshot: Data?, hostTabs: [HostTab], isAdmin: Bool, hasAccount: Bool,
                                      barSlots: Int = 5) -> CmsAppTabLayout? {
        RipulCmsHooks.coldBootLayout.value?(siteKey, bundledSnapshot, hostTabs, isAdmin, hasAccount, barSlots)
    }
}

extension RipulCmsHooks {
    package static let shell = RipulHook<@MainActor (RipulCmsShell) -> AnyView>()
    package static let coldBootLayout = RipulHook<@MainActor (_ siteKey: String?, _ snapshot: Data?, _ hostTabs: [RipulCmsShell.HostTab],
                                                              _ isAdmin: Bool, _ hasAccount: Bool, _ barSlots: Int) -> CmsAppTabLayout?>()
}
