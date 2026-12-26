#if os(iOS)
import RipulAgentCore
import RipulCmsUI
import SwiftUI

/// A `RipulCmsShell`, drawn.
struct RipulCmsShellBody: View {
    let shell: RipulCmsShell
    @ObservedObject private var config = RipulFirstPartyCms.shared
    @State private var controller = CmsAppController()

    var body: some View {
        CmsAppView(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            clientConfig: config.clientConfig(),
            visitorSiteKey: shell.siteKey,
            controller: controller,
            showsDeveloperTools: false,
            showsShellChat: false,
            themeSource: .host,
            hostScreens: shell.hostTabs.map { tab in
                CmsHostScreen(id: tab.id, defaultTitle: tab.title, defaultSystemImage: tab.systemImage, keepAlive: true, managesOwnNavigationBar: true) { _ in
                    shell.hostTab(tab.id)
                }
            },
            pageScreenOverrides: Dictionary(uniqueKeysWithValues: shell.pageSlugs.map { slug in (slug, { _ in shell.page(slug) }) }),
            bundledSnapshot: shell.bundledSnapshot,
            enableOfflineSnapshotCache: true,
            shellChrome: shell.chrome,
            hasAccount: shell.hasAccount,
            customShellContainer: { ctx in
                shell.container(.init(layout: ctx.layout, selectedTabID: ctx.selectedTabID, chrome: ctx.chrome, renderTabContent: ctx.renderTabContent))
            }
        )
    }

    static func coldBootLayout(siteKey: String?, snapshot: Data?, hostTabs: [RipulCmsShell.HostTab], isAdmin: Bool, hasAccount: Bool, barSlots: Int) -> CmsAppTabLayout? {
        CmsAppShellSnapshotResolver.resolveColdBootLayout(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            visitorSiteKey: siteKey,
            bundledSnapshot: snapshot,
            registeredHostRoutes: Set(hostTabs.map(\.id)),
            hostDefaults: Dictionary(uniqueKeysWithValues: hostTabs.map { ($0.id, (title: $0.title, systemImage: $0.systemImage)) }),
            membership: CmsPortalMembership(isMember: hasAccount, role: isAdmin ? "admin" : "member", canDesign: false, email: nil),
            canDesign: false,
            hasAccount: hasAccount,
            barSlots: barSlots
        )
    }
}
#endif
