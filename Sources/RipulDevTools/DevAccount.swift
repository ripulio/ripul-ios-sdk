#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulCmsCore
import WebKit
import RipulAgentCore

/// The developer's own Ripul account, for the tools that save to a site.
///
/// It is nobody's sign-in to the app: Ripul's sign-in page keeps it, in a web store of its own, and
/// gives a token when one is asked for. The app sees none of it.
@MainActor
final class DevAccount: NSObject, ObservableObject {
    enum State: Equatable {
        case signedOut
        /// Signed in last time: the page is being asked whether they still are.
        case checking
        case signedIn(name: String)
    }

    @Published private(set) var state: State
    /// Ripul's sign-in page, there from the first time it is needed.
    private(set) var page: WKWebView?
    /// Where the page is, and how it is opened.
    private let origin: URL?
    private let load: (WKWebView, URL) -> Void
    private static let wasSignedInKey = "ripul.devTools.wasSignedIn"
    private static let store = UUID(uuidString: "5B0E6C1A-7C1B-4F0C-9C54-52495055444C")

    init(origin: URL? = URL(string: RipulDomain.demoURL), load: @escaping (WKWebView, URL) -> Void = { $0.load(URLRequest(url: $1)) }) {
        self.origin = origin
        self.load = load
        state = UserDefaults.standard.bool(forKey: Self.wasSignedInKey) ? .checking : .signedOut // main-thread-ok: one flag, once, when a developer's app starts
        super.init()
    }

    /// Open the page: to sign in, or to find that somebody already is.
    func openPage() {
        guard page == nil, let origin, let url = RipulSignInPage.url(origin) else { return }
        let config = RipulSignInPage.configuration(Self.store.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .default())
        config.userContentController.add(Listener(account: self), name: "signInComplete")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        #if DEBUG
        view.isInspectable = true
        #endif
        load(view, url)
        page = view
    }

    /// The person's token, or nil when nobody is signed in. `isFresh` asks for a new one, when the last was refused.
    func token(isFresh: Bool = false) async -> String? {
        openPage()
        // The page may still be loading: it says "unknown" until it can answer.
        for _ in 0..<60 {
            let answer = await ask(isFresh: isFresh)
            if let token = answer["token"], !token.isEmpty {
                signedIn(as: answer)
                return token
            }
            if answer["session"] == "gone" { signedOut(); return nil }
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return nil }
        }
        return nil
    }

    /// Find out who is signed in.
    func check() async { _ = await token() }

    func signOut() async {
        openPage()
        _ = try? await page?.callAsyncJavaScript(
            "if (window.__ripulAuth?.signOut) { await window.__ripulAuth.signOut(); } else { await window.Clerk?.signOut(); }",
            contentWorld: .page
        )
        signedOut()
    }

    private func ask(isFresh: Bool) async -> [String: String] {
        let question = isFresh ? RipulClerkAuthStore.askForSession.replacingOccurrences(of: "getToken()", with: "getToken({ skipCache: true })") : RipulClerkAuthStore.askForSession
        let answer = try? await page?.callAsyncJavaScript(question, contentWorld: .page) as? [String: Any]
        return (answer ?? [:]).compactMapValues { $0 as? String }
    }

    private func signedIn(as answer: [String: String]) {
        let name = [answer["name"], answer["email"]].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        guard state != .signedIn(name: name) else { return }
        state = .signedIn(name: name)
        UserDefaults.standard.set(true, forKey: Self.wasSignedInKey) // main-thread-ok: one flag, when somebody signs in
    }

    private func signedOut() {
        guard state != .signedOut else { return }
        state = .signedOut
        UserDefaults.standard.set(false, forKey: Self.wasSignedInKey) // main-thread-ok: one flag, when somebody signs out
    }

    /// Between the page and the account, which would otherwise keep each other for good.
    private final class Listener: NSObject, WKScriptMessageHandler {
        weak var account: DevAccount?
        init(account: DevAccount) { self.account = account }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated { [account] in Task { await account?.check() } }
        }
    }
}

extension DevAccount: WKNavigationDelegate {
    /// Back from Google or another way in, the page may not be the one that says so.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            let answer = await ask(isFresh: false)
            if answer["token"]?.isEmpty == false { signedIn(as: answer) }
        }
    }
}

/// The page, on screen while somebody signs in.
struct DevSignInPage: UIViewRepresentable {
    let account: DevAccount

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        account.openPage()
        guard let page = account.page, page.superview !== view else { return }
        page.frame = view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page)
    }
}
#endif
