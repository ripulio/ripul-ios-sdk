import RipulCmsCore
import SwiftUI

/// Whose sites the Sites section shows.
public struct RipulSiteAccount {
    public var getToken: () -> String?
    /// A new token, for when the one kept has run out while the app was asleep.
    public var freshToken: (() async -> String?)?
    public var userName: String?
    public var userEmail: String?
    public var baseURL: String
    public var session: URLSession

    public init(getToken: @escaping () -> String?, freshToken: (() async -> String?)? = nil, userName: String? = nil, userEmail: String? = nil,
                baseURL: String = RipulDomain.llmProxyURL, session: URLSession = .shared) {
        self.getToken = getToken
        self.freshToken = freshToken
        self.userName = userName
        self.userEmail = userEmail
        self.baseURL = baseURL
        self.session = session
    }
}

/// The Sites section (`RipulSites`' `RipulSitesView`), as `RipulCmsPage` is a page: in the app's build
/// without being in what the app's own files compile against. Nothing in an app built without that module.
public struct RipulSitesPage: View {
    package let account: RipulSiteAccount
    package let openedSite: Binding<String?>
    package let fillsScreen: Binding<Bool>
    package let openSidebar: (() -> Void)?
    package let screenTip: ((String) -> AnyView)?

    public init(account: RipulSiteAccount, openedSite: Binding<String?>, fillsScreen: Binding<Bool>, openSidebar: (() -> Void)?,
                screenTip: ((String) -> AnyView)?) {
        self.account = account
        self.openedSite = openedSite
        self.fillsScreen = fillsScreen
        self.openSidebar = openSidebar
        self.screenTip = screenTip
    }

    public var body: some View { RipulSitesHooks.section.value?(self) }
}

/// Every site and its pages as an iPhone draws them, for whoever works on the renderer. The Mac app shows
/// a phone beside the list (`RipulSites`); anywhere else a page opens over it.
public struct RipulSiteTestBed: View {
    package let account: RipulSiteAccount
    public init(account: RipulSiteAccount) { self.account = account }
    public var body: some View { (RipulSitesHooks.workbench.value ?? RipulSitesHooks.browser.value)?(account) }
}

public extension View {
    /// Holds a site's phone that was floated out of Sites, over this view: the app's whole window. `open` goes to the
    /// screen that has the sites. While nobody is `allowed` in Sites there is none.
    func ripulSitePhoneFloat(allowed: Bool, open: @escaping () -> Void) -> some View { modifier(RipulSitePhoneFloat(allowed: allowed, open: open)) }
}

private struct RipulSitePhoneFloat: ViewModifier {
    let allowed: Bool
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay { RipulSitesHooks.floatingPhone.value?(allowed, open) }
            .background { RipulSitesHooks.floatingPhoneGround.value?() }
    }
}

/// What `RipulSites` fills, and `browser` `RipulCmsScreens`.
package enum RipulSitesHooks {
    package static let section = RipulHook<@MainActor (RipulSitesPage) -> AnyView>()
    package static let workbench = RipulHook<@MainActor (RipulSiteAccount) -> AnyView>()
    package static let browser = RipulHook<@MainActor (RipulSiteAccount) -> AnyView>()
    package static let floatingPhone = RipulHook<@MainActor (_ allowed: Bool, _ open: @escaping () -> Void) -> AnyView>()
    /// Every button of a site, or every text box, for an agent that asks (`RipulSiteCompareTool`).
    package static let compare = RipulHook<@MainActor (_ account: RipulSiteAccount, _ asked: [String: Any]) async throws -> [String: Any]>()
    package static let floatingPhoneGround = RipulHook<@MainActor () -> AnyView>()
}
