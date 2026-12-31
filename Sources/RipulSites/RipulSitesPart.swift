#if os(iOS)
import RipulAgentCore
import RipulCmsUI
import SwiftUI

/// Gives Ripul's app its Sites section (`RipulParts`), which it links and never imports.
@objc(RipulSitesPart)
final class RipulSitesPart: NSObject, RipulPart {
    static func fillHooks() {
        RipulSitesHooks.section.fill { page in
            let account = page.account
            return AnyView(RipulSitesView(
                clientConfig: account.clientConfig, openedSite: page.openedSite, fillsScreen: page.fillsScreen,
                server: SitesClient(config: account.clientConfig, freshToken: account.freshToken, session: account.session),
                openSidebar: page.openSidebar, screenTip: page.screenTip
            ))
        }
        RipulSitesHooks.compare.fill { account, asked in
            try await SiteCompareAnswer(asked).answer(from: SitesClient(config: account.clientConfig, freshToken: account.freshToken, session: account.session))
        }
        RipulSitesHooks.floatingPhone.fill { AnyView(SitePhoneFloatLayer(allowed: $0, open: $1)) }
        #if !targetEnvironment(macCatalyst)
        RipulSitesHooks.floatingPhoneGround.fill { AnyView(SitePhoneGround().accessibilityHidden(true)) }
        #endif
        #if targetEnvironment(macCatalyst)
        RipulSitesHooks.workbench.fill { AnyView(CmsTestBedWorkbench(clientConfig: $0.clientConfig)) }
        #endif
    }
}

extension RipulSiteAccount {
    var clientConfig: CmsClientConfig {
        let token = getToken
        return CmsClientConfig(getToken: { token() }, baseUrl: baseURL, userName: userName, userEmail: userEmail)
    }
}
#endif
