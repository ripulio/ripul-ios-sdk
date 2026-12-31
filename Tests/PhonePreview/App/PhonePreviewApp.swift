import ObjectiveC
import SwiftUI
import UIKit
import RipulThemeKit
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

func setting(_ key: String, _ fallback: String = "") -> String { UserDefaults.standard.string(forKey: key) ?? fallback }
func say(_ text: String) { print(text); fflush(stdout) }

/// What the preview draws, held to what an iPhone draws (README.md). With `-look ripul-theme`, in Ripul's own colours.
///
///     -mode popovers          where every popover opens: on an iPhone the record, on the Mac the check
///     -mode model             an iPhone's own size, safe area, corner and tab bar
///     -mode app -cms … -key … a site as a whole app, on an iPhone or in the preview: what differs between them is the preview's fault
///     -mode site -cms … -do … a site in the preview, driven by the steps in Driver.swift (Mac only)
///     -mode sites -key …      the Sites section on that site, saved to memory only (SitesHarness.swift)
///     -mode panel -key …      the settings of a block of each of `-kinds`, in pictures (PanelCheck.swift)
///     -mode guest -key …      that site open in Sites on an iPhone: how wide its pages are on their phone (GuestCheck.swift)
///     -mode words -key …      a tap on every word on every page of that site, and what each led to (WordsCheck.swift)
///     -mode audit -site …     what the settings say of everything on every page of a site, in words (AuditCheck.swift)
///     -mode pages -site …     every page of a site, from its top to its end, in pictures (PagesCheck.swift)
///     -mode box               a text with values among its words, typed in as a keyboard types (BoxCheck.swift)
///     -mode design            a design that several cards share, changed through its settings (DesignCheck.swift)
///     -mode form -form …      a form open over its page, and what a tap on it brings up (FormCheck.swift)
///     -mode boxes -site …     every text box of a site, by how they look, and pictures of them (BoxesCheck.swift)
///     -mode theme -key … -do … its theme editor, driven by the steps in ThemeHarness.swift (Mac only)
@main struct PhonePreviewApp: App {
    init() {
        if !setting("look").isEmpty { RipulTheme.install(theme: setting("look"), keepsChoice: false) }
        // UIKit raises rather than fails; without this the reason is lost.
        _ = objc_setExceptionPreprocessor { thrown in
            if let thrown = thrown as? NSException {
                say("EXCEPTION \(thrown.name.rawValue): \(thrown.reason ?? "-")\n" + Thread.callStackSymbols.dropFirst(3).prefix(14).joined(separator: "\n"))
            }
            return thrown
        }
    }

    var body: some Scene {
        WindowGroup {
            screen.task {
                #if targetEnvironment(simulator)
                // An agent's tools may drive it (docs/simulator-tools.md).
                RipulSimulatorTools.start(registry: RipulToolRegistry())
                #endif
            }
        }
        .windowResizability(.contentSize)
    }

    private var screen: some View {
        Group {
            switch setting("mode", "popovers") {
            case "model": ModelView()
            case "sitesflow": SitesFlow()
            case "app": SiteAppView()
            case "site": SiteView()
            case "sites": SitesHarness()
            case "words": WordsCheckView()
            case "theme": ThemeHarness()
            case "panel": PanelCheckView()
            case "box": BoxCheckView()
            case "audit": AuditCheckView()
            case "pages": PagesCheckView()
            case "design": DesignCheckView()
            case "form": FormCheckView()
            case "compare": CompareCheckView()
            #if !targetEnvironment(macCatalyst)
            case "guest": GuestCheckView()
            #endif
            #if targetEnvironment(macCatalyst)
            case "list": ListCheckView()
            #endif
            default: PopoversView()
            }
        }
    }
}

private struct SiteAppView: View {
    var body: some View {
        OnAPhone {
            CmsAppView(cmsId: setting("cms"), clientConfig: CmsClientConfig(getToken: { nil }, origin: setting("origin"), visitorSendsSiteKey: true),
                       visitorSiteKey: setting("key"), initialPageSlug: setting("page").isEmpty ? nil : setting("page"))
        }
    }
}

/// The app's window when it is an iPhone, the preview's when it is a Mac.
@MainActor var phone: UIWindow? {
    #if targetEnvironment(macCatalyst)
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0 is RipulPhoneWindow }
    #else
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    #endif
}

/// `content` as the whole screen of an iPhone 17.
struct OnAPhone<Content: View>: View {
    @ViewBuilder let content: () -> Content
    #if targetEnvironment(macCatalyst)
    @State private var setup = RipulPhoneSetup()

    var body: some View {
        // Short enough for any Mac's screen: iOS keeps a pop-up out of a part of the phone that is off it.
        RipulPhoneStage(setup: $setup, isDark: false, id: 0, content: content).frame(width: 560, height: 760)
    }
    #else
    var body: some View { content() }
    #endif
}
