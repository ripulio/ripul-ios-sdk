import SwiftUI
import RipulAgent

/// The host the UI checks drive: the scratch site `tab-bar-iphone-scratch` as
/// an app, as its anonymous visitor, with one host tab (an Account tab, as
/// WAC Next adds). `--fresh` forgets the remembered tab first.
@main
struct CmsAppViewHost: App {
    static let cmsId = "cms_yiqxgp66pbjs"
    static let siteKey = ProcessInfo.processInfo.environment["PLAYGROUND_SITE_KEY"] ?? "pk_test_configure_me"

    init() {
        #if DEBUG
        TouchDispatchProbe.setLogsEveryTouch(true)  // [TOUCHCUT]: a touch that what is over the page never heard
        #endif
        endsWhenFrozen()
        if CommandLine.arguments.contains("--fresh") {
            UserDefaults.standard.removeObject(forKey: "io.ripul.cms.app.tab.\(Self.cmsId)")
            UserDefaults.standard.removeObject(forKey: "ripul.sites.closedGroups")
            UserDefaults.standard.removeObject(forKey: "ripul.cms.museum.colorMode")
        }
        // `--dark`: every window as on a phone set to dark, the editor's own included.
        if CommandLine.arguments.contains("--dark") {
            NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { note in
                let window = note.object as? UIWindow
                MainActor.assumeIsolated { window?.overrideUserInterfaceStyle = .dark }
            }
        }
    }

    /// A check on an app that has stopped answering waits minutes for it at each step. It ends here instead, with where it was in its report.
    private func endsWhenFrozen() {
        Thread.detachNewThread {
            while true {
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 10) == .timedOut { fatalError("The main thread has not answered for ten seconds.") }
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }

    /// `--refused`: a key the server turns away, so the site never loads.
    static var key: String {
        CommandLine.arguments.contains("--refused") ? "pk_test_not_a_real_key" : siteKey
    }

    /// `--page <slug>`: open that page once the site has loaded.
    static var page: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--page"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    var body: some Scene {
        // `--touch-shortcut`: touches as Ripul's own app has them (`EnvironmentValues.touchShortcut`).
        WindowGroup { shown.environment(\.touchShortcut, CommandLine.arguments.contains("--touch-shortcut")) }
    }

    @ViewBuilder private var shown: some View {
        if let at = CommandLine.arguments.firstIndex(of: "--web-sign-in"), at + 1 < CommandLine.arguments.count {
            WebSignInFixture(address: CommandLine.arguments[at + 1])
        } else if CommandLine.arguments.contains("--sites") {
            SitesFixture().environment(\.touchShortcut, true)  // as in Ripul, whose section it is
        } else if CommandLine.arguments.contains("--dev-tools") {
            DevToolsFixture()
        } else if CommandLine.arguments.contains("--launch-museum") {
            MuseumLaunchFixture()
        } else if CommandLine.arguments.contains("--presentations") {
            PresentationFixture()
        } else if CommandLine.arguments.contains("--kept-forms") {
            KeptFormFixture()
        } else if CommandLine.arguments.contains("--membership") {
            MembershipFixture()
        } else if CommandLine.arguments.contains("--calendar") {
            CalendarFixture()
        } else {
            visitorView
        }
    }

    private var visitorView: some View {
        CmsAppView(
            cmsId: Self.cmsId,
            clientConfig: CmsClientConfig(getToken: { nil }),
            visitorSiteKey: Self.key,
            hostTabs: [
                CmsAppHostTab(id: "account", title: "Account", systemImage: "person.crop.circle") {
                    List {
                        Text("Signed in as a visitor")
                        Button("Sign out", role: .destructive) {}
                    }
                    .navigationTitle("Account")
                }
            ],
            initialPageSlug: Self.page
        )
    }
}
