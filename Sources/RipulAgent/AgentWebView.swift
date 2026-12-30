import SwiftUI
import WebKit
#if os(iOS)
import ObjectiveC
#if !targetEnvironment(macCatalyst)
import SafariServices
#endif
#endif

/// Map NSError codes to user-facing messages that explain what actually went wrong.
private func userFacingErrorMessage(_ error: NSError) -> String {
    guard error.domain == NSURLErrorDomain else {
        return error.localizedDescription
    }
    switch error.code {
    case NSURLErrorNotConnectedToInternet:
        return "No internet connection"
    case NSURLErrorTimedOut:
        return "Connection timed out"
    case NSURLErrorCannotFindHost:
        return "Server not found"
    case NSURLErrorCannotConnectToHost:
        return "Could not connect to server"
    case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
         NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
         NSURLErrorServerCertificateHasUnknownRoot:
        return "SSL/Security error"
    case NSURLErrorNetworkConnectionLost:
        return "Connection lost"
    case NSURLErrorDNSLookupFailed:
        return "DNS lookup failed"
    default:
        return error.localizedDescription
    }
}

#if os(macOS)

@available(macOS 13.0, *)
@MainActor
public struct AgentWebView: NSViewRepresentable {
    public let configuration: AgentConfiguration
    public let bridge: AgentBridge

    public init(configuration: AgentConfiguration, bridge: AgentBridge) {
        self.configuration = configuration
        self.bridge = bridge
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge, baseURL: configuration.baseURL, standalone: configuration.standalone)
    }

    public func makeNSView(context: Context) -> WKWebView {
        Self.makePage(configuration: configuration, bridge: bridge, coordinator: context.coordinator,
                      frame: .zero, keepsRunningOutsideWindow: false)
    }

    /// Builds a page, attaches the bridge and starts loading. One place, so
    /// that a page SwiftUI makes and a page the app owns (`AgentPage`) are the
    /// same page.
    static func makePage(
        configuration: AgentConfiguration,
        bridge: AgentBridge,
        coordinator: Coordinator,
        frame: CGRect,
        keepsRunningOutsideWindow: Bool
    ) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Allow programmatic audio playback (read-aloud TTS) — see the iOS
        // config below for why; macOS WKWebView applies the same gesture gate.
        config.mediaTypesRequiringUserActionForPlayback = []
        // WebKit suspends a page that is in no window unless told otherwise.
        if keepsRunningOutsideWindow {
            config.preferences.inactiveSchedulingPolicy = .none
        }

        let bridgeScript = WKUserScript(
            source: Self.bridgeJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(bridgeScript)
        config.userContentController.addUserScript(Self.installationIdentityScript)
        config.userContentController.addUserScript(Self.nativeBuildScript)
        config.userContentController.addUserScript(Self.hostPreferencesScript())
        config.userContentController.addUserScript(Self.appearanceScript())
        if let handoff = Self.handoffScript(configuration) {
            config.userContentController.addUserScript(handoff)
        }
        config.userContentController.add(coordinator, name: "agentBridge")
        config.userContentController.add(coordinator, name: "agentLog")
        config.userContentController.add(coordinator, name: "agentNetwork")
        config.userContentController.add(coordinator, name: "agentStartup")
        config.userContentController.add(coordinator, name: "curtainLowered")
        AgentStorageReset(baseHost: configuration.baseURL.host, standalone: configuration.standalone, bridge: bridge)
            .install(in: config.userContentController)

        // Inject font-face declarations for any requested font families
        if let families = configuration.fontFamilies, !families.isEmpty {
            let css = Self.buildFontCSS(families: families, bundle: .main)
            if !css.isEmpty {
                let escaped = css
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "`", with: "\\`")
                let source = """
                (function() {
                    var s = document.createElement('style');
                    s.textContent = `\(escaped)`;
                    (document.head || document.documentElement).appendChild(s);
                })();
                """
                let fontScript = WKUserScript(
                    source: source,
                    injectionTime: .atDocumentEnd,
                    forMainFrameOnly: true
                )
                config.userContentController.addUserScript(fontScript)
            }
        }

        // Mac-appropriate user agent — include Version/ and Safari/ tokens so OAuth
        // providers (Google, etc.) don't detect an embedded web view and block sign-in.
        config.applicationNameForUserAgent = "Version/17.0 RipulNative/1.0 Safari/604.1"

        config.websiteDataStore = configuration.websiteDataStore ?? WKWebsiteDataStore.default()

        // Allow the host app to customize the configuration (e.g., register URL scheme handlers)
        configuration.configureWebView?(config)

        let webView = WKWebView(frame: frame, configuration: config)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.attachWebView(webView)

        #if DEBUG
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }
        #endif

        bridge.initialURL = configuration.embeddedURL
        bridge.attach(to: webView)
        AgentPageLifecycle.created(webView, bridge: bridge)

        // _cb makes the HTML URL unique per launch so WKWebView always fetches
        // the latest HTML (which references the current content-hashed bundle
        // URLs). JS bundles are cached by their content-hashed URL, so they are
        // only re-downloaded when they actually change — dramatically reducing
        // launch time and CPU load vs nuking the entire cache on every launch.
        let url = AgentBridge.cacheBustedURL(configuration.embeddedURL)
        NSLog("[AgentWebView] Loading URL: %@", WebViewLogRedaction.url(url))
        webView.load(URLRequest(url: url))

        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {}

    public static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        retire(webView)
        AgentPageLifecycle.retired(webView, bridge: coordinator.bridge)
    }

    // MARK: - Coordinator

    public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let bridge: AgentBridge
        let baseURL: URL
        var baseHost: String? { baseURL.host }
        let standalone: Bool
        private weak var observedWebView: WKWebView?

        init(bridge: AgentBridge, baseURL: URL, standalone: Bool = false) {
            self.bridge = bridge
            self.baseURL = baseURL
            self.standalone = standalone
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(motionRateChanged), name: PerfSwitch.loopRateChanged, object: nil)
        }

        /// The animation rate moved in Settings: the page's spinners follow.
        @objc private func motionRateChanged() {
            Task { @MainActor in bridge.evaluateJavaScript(PerfSwitch.pageMotionScript) }
        }

        func attachWebView(_ webView: WKWebView) {
            observedWebView = webView
        }

        /// Returns true when the URL points to a different host than the app's base URL
        /// and should be opened externally (in the default browser / Safari).
        private func isExternalURL(_ url: URL) -> Bool {
            guard let scheme = url.scheme, ["http", "https"].contains(scheme) else { return false }
            guard let host = url.host else { return false }
            guard let baseHost else { return false }
            return host != baseHost
        }

        /// The document a navigation would replace: the app's own, unless the
        /// link is aimed at a frame inside it.
        private func replacedDocument(by action: WKNavigationAction, in webView: WKWebView) -> URL? {
            action.targetFrame?.isMainFrame == false ? nil : webView.url
        }

        public func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard WebBridgeTrust.allowsAgentPage(message, in: observedWebView,
                                                 baseURL: baseURL, standalone: standalone) else { return }
            #if DEBUG
            // [PERFMIN] web→native traffic by type: each body is decoded through
            // JavaScriptCore on the main thread.
            MainThreadSampler.count("fromWeb." + Self.shortType(message.body))
            #endif
            if standalone {
                if let body = message.body as? [String: Any], body["capability"] as? String == "fetch" {
                    bridge.send(["type": "agent-framework:capability:response", "version": "1.0.0", "timestamp": Date().timeIntervalSince1970 * 1000, "id": body["id"] ?? "", "success": false, "error": "Network fetch is unavailable in standalone mode"])
                    return
                }
            } else if let body = message.body as? [String: Any], body["capability"] as? String == "directMac" {
                let origin = message.frameInfo.securityOrigin
                guard origin.protocol == "https", origin.port == 0 || origin.port == 443 else { return }
            }
            Task { @MainActor in
                if message.name == "agentLog" {
                    bridge.handleConsoleLog(message.body as? String ?? "")
                } else if message.name == "agentStartup" {
                    bridge.recordStartupProgress()
                } else if message.name == "agentNetwork" {
                    bridge.handleNetworkLog(message.body)
                } else if message.name == "curtainLowered" {
                    bridge.lowerWindowCurtain()
                } else {
                    bridge.handleMessage(message.body)
                }
            }
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            if let url = navigationAction.request.url, RipulSecureConnection.open(url) { return .cancel }
            if let url = navigationAction.request.url {
                NSLog("[AgentWebView] Navigation: %@", WebViewLogRedaction.url(url))
                if navigationAction.navigationType == .linkActivated,
                   AgentLinkRouting.leavesApp(url, from: replacedDocument(by: navigationAction, in: webView), baseHost: baseHost) {
                    NSLog("[AgentWebView] Opening external URL in browser: %@", url.absoluteString)
                    NSWorkspace.shared.open(url)
                    return .cancel
                }
            }
            if standalone {
                guard let url = navigationAction.request.url, let local = BundledAgentRuntime.shared.baseURL,
                      url.scheme == local.scheme, url.host == local.host, url.port == local.port else { return .cancel }
            }
            return .allow
        }

        /// Handle window.open / target="_blank" — open external URLs in the default browser.
        public func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url, RipulSecureConnection.open(url) { return nil }
            if let url = navigationAction.request.url {
                NSLog("[AgentWebView] Popup request: %@", url.absoluteString)
                if AgentLinkRouting.leavesApp(url, from: webView.url, baseHost: baseHost) {
                    NSLog("[AgentWebView] Opening external popup URL in browser: %@", url.absoluteString)
                    NSWorkspace.shared.open(url)
                    return nil
                }
                if !standalone {
                    webView.load(navigationAction.request)
                }
            }
            return nil
        }

        public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            guard bridge.attachedWebView === webView, let url = webView.url else { return }
            if isExternalURL(url) {
                NSLog("[AgentWebView] External navigation committed — hiding native chrome for: %@", url.host ?? "unknown")
                Task { @MainActor in
                    guard bridge.attachedWebView === webView else { return }
                    bridge.currentPageContext = .externalNavigation
                }
            }
        }

        public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            guard bridge.attachedWebView === webView else { return }
            bridge.pageDidStartLoading()
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard bridge.attachedWebView === webView else { return }
            NSLog("[AgentWebView] Page finished loading: %@", WebViewLogRedaction.url(webView.url))
            webView.evaluateJavaScript(PerfSwitch.pageMotionScript, completionHandler: nil)
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                bridge.pageDidFinishLoading()
            }
        }

        public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            NSLog("[AgentWebView] Navigation failed: %@", error.localizedDescription)
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                if !bridge.isConnected {
                    PerfJournal.append("[STARTUP] didFail \(nsError.domain)#\(nsError.code) url=\(webView.url?.absoluteString ?? "nil")")
                }
                bridge.loadError = userFacingErrorMessage(nsError)
                bridge.loadErrorDetails = error.localizedDescription
            }
        }

        public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            NSLog("[AgentWebView] Provisional navigation failed: %@", error.localizedDescription)
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                if !bridge.isConnected {
                    PerfJournal.append("[STARTUP] didFailProvisional \(nsError.domain)#\(nsError.code) url=\(webView.url?.absoluteString ?? "nil") hasItem=\(webView.backForwardList.currentItem != nil)")
                }
                bridge.loadError = userFacingErrorMessage(nsError)
                bridge.loadErrorDetails = error.localizedDescription
            }
        }

        /// Called when the WKWebView's web content process crashes or is terminated by the OS.
        /// The web view shows a blank white page after this — record the crash and reload.
        public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                bridge.recordProcessTermination()
            }
        }

        // MARK: - Media Capture Permission (WKUIDelegate)

        // Without this delegate method WKWebView silently denies getUserMedia,
        // so web-side mic capture (speech input) can never work in the shell.
        // Auto-grant for the app's own origin only; the OS-level microphone
        // consent (NSMicrophoneUsageDescription) still applies on first use.
        public func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            let host = origin.host
            if host == "ripul.io" || host.hasSuffix(".ripul.io") || host == "localhost" {
                decisionHandler(.grant)
            } else {
                decisionHandler(.prompt)
            }
        }

        // MARK: - JavaScript Dialog Handlers (WKUIDelegate)

        public func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            guard let window = webView.window else { completionHandler(); return }
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.beginSheetModal(for: window) { _ in completionHandler() }
        }

        public func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            guard let window = webView.window else { completionHandler(false); return }
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
        }

        public func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            guard let window = webView.window else { completionHandler(nil); return }
            let alert = NSAlert()
            alert.messageText = prompt
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            input.stringValue = defaultText ?? ""
            alert.accessoryView = input
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn ? input.stringValue : nil)
            }
        }
    }
}

#elseif os(iOS)

/// Owns the web surface and its embedded native controllers for the lifetime of
/// this representable. Native rows/widgets find this controller through the
/// responder chain, so their recycling never edits SwiftUI's controller list.
/// Attaching them to SwiftUI's hosting controller can temporarily unmount the
/// sibling composer when UIKit removes a child, dismissing its keyboard.
@MainActor
final class AgentWebViewController: UIViewController {
    let webView: FullBleedWebView

    init(webView: FullBleedWebView) {
        self.webView = webView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        updateScrollEdgeSuppression()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateScrollEdgeSuppression()
    }

    func updateScrollEdgeSuppression() {
        setContentScrollView(webView.suppressScrollEdgeEffects ? nil : webView.scrollView, for: .all)
    }

    override func contentScrollView(for edge: NSDirectionalRectEdge) -> UIScrollView? {
        if webView.suppressScrollEdgeEffects { return nil }
        return super.contentScrollView(for: edge)
    }
}

@available(iOS 15.0, *)
@MainActor
public struct AgentWebView: View {
    public let configuration: AgentConfiguration
    public var bridge: AgentBridge
    var keyboardNavigationInset: CGFloat?
    /// How far below its usual place the native composer rests (see
    /// `ComposerRestingLayout`): the keyboard moves it, and the page, from there.
    var keyboardRestingDrop: CGFloat = 0
    /// Suppresses UIKit/WebKit scroll-edge blur while covered by native chat.
    var suppressScrollEdgeEffects: Bool = false

    public init(configuration: AgentConfiguration, bridge: AgentBridge) {
        self.init(configuration: configuration, bridge: bridge, keyboardNavigationInset: nil)
    }

    init(configuration: AgentConfiguration, bridge: AgentBridge, keyboardNavigationInset: CGFloat?,
         keyboardRestingDrop: CGFloat = 0, suppressScrollEdgeEffects: Bool = false) {
        self.configuration = configuration
        self.bridge = bridge
        self.keyboardNavigationInset = keyboardNavigationInset
        self.keyboardRestingDrop = keyboardRestingDrop
        self.suppressScrollEdgeEffects = suppressScrollEdgeEffects
    }

    /// Where top chrome sits in this window, fed by `WindowTopChrome`.
    /// Never read `UIWindow.safeAreaInsets` inside `body` instead: it forces a
    /// status-bar preference query that re-enters the in-flight body evaluation
    /// and can overflow the stack in Debug builds (see
    /// RipulAgentScreen.topBarOverlay for the full mechanism).
    @State private var topChrome = WindowTopChromeClearance()
    /// Read once per view: the owned page (`parkedAgentPage`) or a page of this view's own.
    @State private var parksPage = NativeChatPerformance.isEnabled(.parkedAgentPage)

    /// The main chat's page only: a file viewer's page is its own, and Catalyst keeps today's.
    private var ownsPage: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        parksPage && configuration.fileViewerPath == nil
        #endif
    }

    @ViewBuilder private var pageView: some View {
        if ownsPage {
            OwnedAgentPageRepresentable(configuration: configuration, bridge: bridge,
                                        keyboardNavigationInset: keyboardNavigationInset,
                                        keyboardRestingDrop: keyboardRestingDrop,
                                        suppressScrollEdgeEffects: suppressScrollEdgeEffects)
        } else {
            AgentWebViewRepresentable(configuration: configuration, bridge: bridge, keyboardNavigationInset: keyboardNavigationInset,
                                      keyboardRestingDrop: keyboardRestingDrop,
                                      suppressScrollEdgeEffects: suppressScrollEdgeEffects)
        }
    }

    public var body: some View {
        pageView
            .modifier(SuppressWebScrollEdgeEffect(hidden: suppressScrollEdgeEffects))
            .background(WindowTopChrome { clearance in
                topChrome = clearance
                // The page clears the same row (`--native-header-height`). The
                // web view hears of a pose change from its own layout, but not
                // of the camera's region moving with none (an island's Live
                // Activity on the Duo): this reader does.
                bridge.refreshNativeHeaderHeight()
            })
            // GlassMastheadView is rendered by AgentView above both AgentWebView
            // and NativeChatHost so native chats never paint over the masthead.
    }
}

@available(iOS 15.0, *)
private struct SuppressWebScrollEdgeEffect: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(hidden, for: .all)
        } else {
            content
        }
    }
}

@available(iOS 15.0, *)
@MainActor
struct AgentWebViewRepresentable: UIViewControllerRepresentable {
    let configuration: AgentConfiguration
    let bridge: AgentBridge
    let keyboardNavigationInset: CGFloat?
    let keyboardRestingDrop: CGFloat
    var suppressScrollEdgeEffects: Bool = false

    func makeCoordinator() -> AgentWebView.Coordinator {
        AgentWebView.Coordinator(bridge: bridge, baseURL: configuration.baseURL, standalone: configuration.standalone)
    }

    func makeUIViewController(context: Context) -> KeyboardAttachedWebViewController {
        Self.makeController(configuration: configuration, bridge: bridge, coordinator: context.coordinator,
                            navigationInset: keyboardNavigationInset, restingDrop: keyboardRestingDrop,
                            keepsRunningOutsideWindow: false,
                            suppressScrollEdgeEffects: suppressScrollEdgeEffects)
    }

    /// Builds a page, attaches the bridge and starts loading. One place, so that a page SwiftUI
    /// makes and a page the app owns (`AgentPage`, `NativeChatPerformance.parkedAgentPage`) are the
    /// same page.
    static func makeController(configuration: AgentConfiguration, bridge: AgentBridge,
                               coordinator: AgentWebView.Coordinator, navigationInset: CGFloat?,
                               restingDrop: CGFloat, keepsRunningOutsideWindow: Bool,
                               suppressScrollEdgeEffects: Bool = false) -> KeyboardAttachedWebViewController {
        let config = WKWebViewConfiguration()
        // Keep timers and relay/session WebSockets unthrottled while NativeChatHost
        // covers the web view (`webView.isHidden = true`) or the page sits parked
        // behind Home.
        config.preferences.inactiveSchedulingPolicy = .none
        bridge.hostRendersMasthead = configuration.hostRendersMasthead
        if configuration.hostRendersMasthead {
            config.userContentController.addUserScript(WKUserScript(
                source: "window.__ripulHostRendersMasthead = true;",
                injectionTime: .atDocumentStart, forMainFrameOnly: true
            ))
        }

        // Inject the bridge script before any page JS runs
        let bridgeScript = WKUserScript(
            source: AgentWebView.bridgeJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        config.userContentController.addUserScript(bridgeScript)
        config.userContentController.addUserScript(AgentWebView.installationIdentityScript)
        config.userContentController.addUserScript(AgentWebView.nativeBuildScript)
        config.userContentController.addUserScript(AgentWebView.trackpadScrollScript)
        config.userContentController.addUserScript(AgentWebView.hostPreferencesScript())
        config.userContentController.addUserScript(AgentWebView.appearanceScript())
        if let handoff = AgentWebView.handoffScript(configuration) {
            config.userContentController.addUserScript(handoff)
        }

        config.userContentController.add(coordinator, name: "agentBridge")
        config.userContentController.add(coordinator, name: "agentLog")
        config.userContentController.add(coordinator, name: "agentNetwork")
        config.userContentController.add(coordinator, name: "agentStartup")
        config.userContentController.add(coordinator, name: "curtainLowered")
        AgentStorageReset(baseHost: configuration.baseURL.host, standalone: configuration.standalone, bridge: bridge)
            .install(in: config.userContentController)
        #if targetEnvironment(macCatalyst)
        // The user content controller keeps the handler alive.
        CatalystClipboardBridge(baseHost: configuration.baseURL.host, standalone: configuration.standalone)
            .install(in: config.userContentController)
        #endif

        // Inject font-face declarations for any requested font families
        if let families = configuration.fontFamilies, !families.isEmpty {
            let css = AgentWebView.buildFontCSS(families: families, bundle: .main)
            if !css.isEmpty {
                let escaped = css
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "`", with: "\\`")
                let source = """
                (function() {
                    var s = document.createElement('style');
                    s.textContent = `\(escaped)`;
                    (document.head || document.documentElement).appendChild(s);
                })();
                """
                let fontScript = WKUserScript(
                    source: source,
                    injectionTime: .atDocumentEnd,
                    forMainFrameOnly: true
                )
                config.userContentController.addUserScript(fontScript)
            }
        }

        // Allow inline media playback
        config.allowsInlineMediaPlayback = true
        // Allow programmatic audio playback (read-aloud TTS). The default
        // blocks audio.play() outside a user-gesture call stack — our playback
        // starts after async synthesis, so without this the quality provider
        // fails on iOS and read-aloud silently falls back to on-device TTS.
        config.mediaTypesRequiringUserActionForPlayback = []

        // Build a user agent that matches Mobile Safari closely so OAuth
        // providers (Google, etc.) don't reject sign-in with "disallowed_useragent".
        // WKWebView's default UA omits "Version/..." and "Safari/..." — Google
        // specifically checks for the "Version/" token to distinguish real Safari
        // from embedded web views and blocks OAuth when it's absent.
        // "RipulNative" lets the web app detect native mode via navigator.userAgent.
        // "RipulSimulator" marks a Simulator build, so peers can tell it from
        // the physical phone signed in to the same account — otherwise both
        // are "Peter_Maude_(iPhone)" to every roster and device tool.
        #if targetEnvironment(simulator)
        config.applicationNameForUserAgent = "Version/17.0 RipulNative/1.0 RipulSimulator Mobile/15E148 Safari/604.1"
        #else
        config.applicationNameForUserAgent = "Version/17.0 RipulNative/1.0 Mobile/15E148 Safari/604.1"
        #endif

        // Content-hashed JS bundles + no-cache HTML headers on the server
        // handle cache invalidation correctly. No need to nuke the WKWebView
        // cache on every launch — that just hurts performance.
        config.websiteDataStore = configuration.websiteDataStore ?? WKWebsiteDataStore.default()

        // Allow the host app to customize the configuration (e.g., register URL scheme handlers)
        configuration.configureWebView?(config)

        // Tell the browser engine the virtual keyboard overlays content instead of
        // resizing the viewport — only when the native ChatComposer sits over the
        // web view. When the web surface owns its own composer (`suppressNativeChatInput`),
        // SwiftUI shrinks the web view frame above the keyboard cleanly.
        if !configuration.suppressNativeChatInput {
            let viewportFixScript = WKUserScript(
                source: """
                (function() {
                    var done = false;
                    function patch(meta) {
                        if (done) return;
                        if (meta && meta.content.indexOf('interactive-widget') === -1) {
                            meta.content += ', interactive-widget=overlays-content';
                        }
                        done = true;
                    }
                    // Try immediately (meta may already be in the parser stream)
                    var meta = document.querySelector('meta[name="viewport"]');
                    if (meta) { patch(meta); return; }
                    // Otherwise watch for it
                    var obs = new MutationObserver(function() {
                        var m = document.querySelector('meta[name="viewport"]');
                        if (m) { patch(m); obs.disconnect(); }
                    });
                    obs.observe(document.documentElement, { childList: true, subtree: true });
                })();
                """,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            config.userContentController.addUserScript(viewportFixScript)
        }

        let webView = FullBleedWebView(frame: .zero, configuration: config)
        let controller = AgentWebViewController(webView: webView)
        controller.loadViewIfNeeded()
        webView.onReplySelectionError = { [weak controller] message in
            guard let controller, controller.view.window != nil else { return }
            let alert = UIAlertController(title: "Couldn't quote text", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            controller.present(alert, animated: true)
        }
        webView.toolStripAccessibilityElements = { [weak bridge] in bridge?.toolStripAccessibilityElements ?? [] }
        webView.toolStripHitTest = { [weak bridge] point, event in bridge?.hitTestToolStrip(point, event: event) }
        // Pose changes (fold, rotate, Split View) move the native bar's row;
        // the web clearance under it follows without another page load.
        webView.onTopClearanceChange = { [weak bridge] in bridge?.refreshNativeHeaderHeight() }
        // Thermal A/B (AgentBridge.opaqueWebView): a transparent web view must blend
        // every repaint against the layers behind it; opaque is a cheap copy. Default
        // false keeps the current transparent behaviour so glass shows through.
        let opaqueWeb = AgentBridge.opaqueWebView
        webView.isOpaque = opaqueWeb
        let webBg: UIColor = opaqueWeb ? .ripul(.canvas) : .clear
        webView.backgroundColor = webBg
        webView.scrollView.backgroundColor = webBg
        // Under-page layer, FILE-VIEWER WEB VIEW ONLY. nil defaults to white for
        // not-yet-loaded content, visible as a white edge flash while the panel
        // slides in mid-load. Must NOT be set on the main chat web views: doing it
        // globally promotes them to eager opaque compositing over the glass/panel
        // stack and enlarges the flash (0d1f440bb, reverted in abb7dd403). The
        // file viewer always passes an explicit .dark/.light theme.
        if configuration.fileViewerPath != nil {
            switch configuration.theme {
            case .dark:
                webView.underPageBackgroundColor = .ripul(system: .black)
            case .light:
                webView.underPageBackgroundColor = .ripul(system: .white)
            case .system:
                webView.underPageBackgroundColor = .ripul(.canvas)
            }
        }
        // Prevent the scroll view from adding automatic content insets for
        // safe areas.  The embedding SwiftUI view already controls the frame
        // placement, so the web content should fill the provided frame exactly.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        // Prevent document-level bounce/overscroll while keeping touch
        // events enabled (isScrollEnabled must stay true or WKWebView stops
        // forwarding pan gestures to CSS overflow containers).
        webView.scrollView.bounces = false
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.attachWebView(webView)

        #if DEBUG
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }
        #endif

        bridge.initialURL = configuration.embeddedURL
        bridge.attach(to: webView)
        AgentPageLifecycle.created(webView, bridge: bridge)

        // Load the URL with the full site key config in the hash.
        // AgentView validates the site key natively before creating this
        // view, so the config (including theme) is available synchronously
        // on the web side — matching the browser EmbedManager flow.
        //
        // _cb makes the HTML URL unique per launch so WKWebView always fetches
        // the latest HTML (which references the current content-hashed bundle
        // URLs). JS bundles are cached by their content-hashed URL and only
        // re-downloaded when they change. Do NOT set .reloadIgnoringLocalAndRemoteCacheData
        // here — that forces a full JS bundle re-download + recompile on every
        // launch, causing sustained CPU and thermal spikes on mobile.
        let url = AgentBridge.cacheBustedURL(configuration.embeddedURL)
        NSLog("[AgentWebView] Loading URL: %@", WebViewLogRedaction.url(url))
        webView.load(URLRequest(url: url))

        return KeyboardAttachedWebViewController(content: controller, bridge: bridge,
                                                 navigationInset: navigationInset,
                                                 restingDrop: restingDrop,
                                                 suppressScrollEdgeEffects: suppressScrollEdgeEffects)
    }

    func updateUIViewController(_ controller: KeyboardAttachedWebViewController, context: Context) {
        controller.update(navigationInset: keyboardNavigationInset,
                          restingDrop: keyboardRestingDrop,
                          suppressScrollEdgeEffects: suppressScrollEdgeEffects)
    }

    static func dismantleUIViewController(_ controller: KeyboardAttachedWebViewController, coordinator: AgentWebView.Coordinator) {
        let webView = controller.content.webView
        coordinator.bridge.detachToolStripAnchor()
        AgentWebView.retire(webView)
        AgentPageLifecycle.retired(webView, bridge: coordinator.bridge)
    }
}

// MARK: - Coordinator (iOS)

extension AgentWebView {
    public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let bridge: AgentBridge
        let baseURL: URL
        var baseHost: String? { baseURL.host }
        let standalone: Bool
        private weak var observedWebView: WKWebView?

        init(bridge: AgentBridge, baseURL: URL, standalone: Bool = false) {
            self.bridge = bridge
            self.baseURL = baseURL
            self.standalone = standalone
            super.init()
            // iOS re-adds input assistant bar button groups each time the
            // keyboard appears, so we must clear them on every show.
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keyboardWillShow),
                name: UIResponder.keyboardWillShowNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keyboardWillHide),
                name: UIResponder.keyboardWillHideNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(self, selector: #selector(motionRateChanged), name: PerfSwitch.loopRateChanged, object: nil)
        }

        /// The animation rate moved in Settings: the page's spinners follow.
        @objc private func motionRateChanged() {
            Task { @MainActor in bridge.evaluateJavaScript(PerfSwitch.pageMotionScript) }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func attachWebView(_ webView: WKWebView) {
            observedWebView = webView
        }

        /// Returns true when the URL points to a different host than the app's base URL
        /// and should be opened externally (in Safari).
        private func isExternalURL(_ url: URL) -> Bool {
            guard let scheme = url.scheme, ["http", "https"].contains(scheme) else { return false }
            guard let host = url.host else { return false }
            guard let baseHost else { return false }
            return host != baseHost
        }

        /// The document a navigation would replace: the app's own, unless the
        /// link is aimed at a frame inside it.
        private func replacedDocument(by action: WKNavigationAction, in webView: WKWebView) -> URL? {
            action.targetFrame?.isMainFrame == false ? nil : webView.url
        }

        /// JS snippet that freezes the Virtuoso scroller's scrollTop for a
        /// duration, preventing any keyboard-triggered web scroll from firing.
        private static let scrollLockJS = """
            (function() {
                var s = document.querySelector('[data-virtuoso-scroller]');
                if (!s) return;
                var saved = s.scrollTop;
                // Remove any previous lock first
                if (s.__kbScrollLock) s.removeEventListener('scroll', s.__kbScrollLock);
                var handler = function() { s.scrollTop = saved; };
                s.__kbScrollLock = handler;
                s.addEventListener('scroll', handler);
                clearTimeout(window.__kbScrollLockTimer);
                window.__kbScrollLockTimer = setTimeout(function() {
                    s.removeEventListener('scroll', handler);
                    delete s.__kbScrollLock;
                }, 1500);
            })();
            """

        @objc private func keyboardWillShow() {
            guard let webView = observedWebView else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                Self.removeInputAccessoryView(from: webView)
            }
            // Tell the web app to suppress smooth-scroll during the keyboard
            // transition — the native .offset() handles avoidance.
            webView.evaluateJavaScript("window.__ripulKeyboardTransitioning = true")
            webView.evaluateJavaScript(Self.scrollLockJS)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                webView.evaluateJavaScript("window.__ripulKeyboardTransitioning = false")
            }
            // WKWebView's UIScrollView auto-scrolls to reveal focused web inputs,
            // but miscalculates the position when the input is inside a CSS-
            // transformed container (e.g. the metadata swipe panel). The viewport
            // meta tag declares interactive-widget=overlays-content so the web app
            // handles keyboard avoidance itself — reset the scroll view to prevent
            // the native scroll-to-reveal from pushing content offscreen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                webView.scrollView.contentOffset = .zero
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                webView.scrollView.contentOffset = .zero
            }
        }

        @objc private func keyboardWillHide() {
            // No scroll lock on hide — let auto-follow work naturally so new
            // content (user message) scrolls into view during the native
            // .offset() animation instead of snapping after a 1.5s freeze.
            guard let webView = observedWebView else { return }
            // Reset any residual scroll view offset from the keyboard show.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if webView.scrollView.contentOffset != .zero {
                    webView.scrollView.contentOffset = .zero
                }
            }
        }

        public func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            #if DEBUG
            // Checked and read here, then handled in a turn of its own (`handle.…`): for the
            // main-thread time of an `agent:activity` frame that its handling does not explain
            // (Peter's Duo, 22 December 2026: 0.5 ms of a 5-6 ms frame).
            let received = CACurrentMediaTime()
            defer {
                ChatSlideProbe.mark(String(format: "receive.%@ %.1fms", Self.shortType(message.body),
                                           (CACurrentMediaTime() - received) * 1000))
            }
            #endif
            guard WebBridgeTrust.allowsAgentPage(message, in: observedWebView,
                                                 baseURL: baseURL, standalone: standalone) else { return }
            #if DEBUG
            // [PERFMIN] web→native traffic by type: each body is decoded through
            // JavaScriptCore on the main thread.
            MainThreadSampler.count("fromWeb." + Self.shortType(message.body))
            #endif
            if standalone {
                if let body = message.body as? [String: Any], body["capability"] as? String == "fetch" {
                    bridge.send(["type": "agent-framework:capability:response", "version": "1.0.0", "timestamp": Date().timeIntervalSince1970 * 1000, "id": body["id"] ?? "", "success": false, "error": "Network fetch is unavailable in standalone mode"])
                    return
                }
            } else if let body = message.body as? [String: Any], body["capability"] as? String == "directMac" {
                let origin = message.frameInfo.securityOrigin
                guard origin.protocol == "https", origin.port == 0 || origin.port == 443 else { return }
            }
            Task { @MainActor in
                if message.name == "agentLog" {
                    bridge.handleConsoleLog(message.body as? String ?? "")
                } else if message.name == "agentStartup" {
                    bridge.recordStartupProgress()
                } else if message.name == "agentNetwork" {
                    bridge.handleNetworkLog(message.body)
                } else if message.name == "curtainLowered" {
                    bridge.lowerWindowCurtain()
                } else {
                    bridge.handleMessage(message.body)
                }
            }
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            if let url = navigationAction.request.url, RipulSecureConnection.open(url) { return .cancel }
            if let url = navigationAction.request.url {
                NSLog("[AgentWebView] Navigation: %@", WebViewLogRedaction.url(url))
                if navigationAction.navigationType == .linkActivated,
                   AgentLinkRouting.leavesApp(url, from: replacedDocument(by: navigationAction, in: webView), baseHost: baseHost) {
                    NSLog("[AgentWebView] Opening external URL in Safari: %@", url.absoluteString)
                    await UIApplication.shared.open(url)
                    return .cancel
                }
            }
            if standalone {
                guard let url = navigationAction.request.url, let local = BundledAgentRuntime.shared.baseURL,
                      url.scheme == local.scheme, url.host == local.host, url.port == local.port else { return .cancel }
            }
            return .allow
        }

        /// Handle window.open / target="_blank" — present external HTTPS popups
        /// (such as Stripe Checkout from conversational pay cards) in-app via
        /// SFSafariViewController on iOS so Apple Pay and return-to-chat stay seamless.
        public func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url, RipulSecureConnection.open(url) { return nil }
            if let url = navigationAction.request.url {
                NSLog("[AgentWebView] Popup request: %@", url.absoluteString)
                if AgentLinkRouting.leavesApp(url, from: webView.url, baseHost: baseHost) {
                    #if !targetEnvironment(macCatalyst)
                    let scheme = url.scheme?.lowercased()
                    if (scheme == "https" || scheme == "http"),
                       let presenter = Self.topViewController(from: webView.window) {
                        NSLog("[AgentWebView] Presenting external popup URL in SFSafariViewController: %@", url.absoluteString)
                        let browser = SFSafariViewController(url: url)
                        browser.dismissButtonStyle = .close
                        presenter.present(browser, animated: true)
                        return nil
                    }
                    #endif
                    NSLog("[AgentWebView] Opening external popup URL in Safari: %@", url.absoluteString)
                    UIApplication.shared.open(url)
                    return nil
                }
                if !standalone {
                    webView.load(navigationAction.request)
                }
            }
            return nil
        }

        #if !targetEnvironment(macCatalyst)
        @MainActor
        private static func topViewController(from window: UIWindow?) -> UIViewController? {
            var top = window?.rootViewController
            while let next = top?.presentedViewController, !next.isBeingDismissed {
                top = next
            }
            return top
        }
        #endif

        /// Fires when the web view commits a navigation (content starts rendering).
        /// Detects external navigations (OAuth redirects to Google, etc.) and switches
        /// to minimal page context so the native glass header doesn't occlude the
        /// third-party UI. When the web view returns to the app domain, didFinish
        /// fires and the web app re-sends its own page:context message.
        public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            guard bridge.attachedWebView === webView, let url = webView.url else { return }
            if isExternalURL(url) {
                NSLog("[AgentWebView] External navigation committed — hiding native chrome for: %@", url.host ?? "unknown")
                Task { @MainActor in
                    guard bridge.attachedWebView === webView else { return }
                    bridge.currentPageContext = .externalNavigation
                }
            }
        }

        public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            guard bridge.attachedWebView === webView else { return }
            bridge.pageDidStartLoading()
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard bridge.attachedWebView === webView else { return }
            Self.removeInputAccessoryView(from: webView)
            Self.injectSafeAreaInset(into: webView, hostRendersMasthead: bridge.hostRendersMasthead)
            Self.lockTabsHeight(in: webView)
            webView.evaluateJavaScript(PerfSwitch.pageMotionScript, completionHandler: nil)
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                bridge.pageDidFinishLoading()
                // Every main-frame didFinish lands here; publish only the first.
                bridge.setIfChanged(\.didFinishFirstNavigation, true)
            }
        }

        /// Pin the #tabs container to the WKWebView frame height so that
        /// keyboard-driven visual viewport changes can't resize it (and
        /// therefore can't trigger Virtuoso's internal scroll adjustment).
        private static func lockTabsHeight(in webView: WKWebView) {
            let height = Int(webView.frame.height)
            let js = """
                var t = document.getElementById('tabs');
                if (t) t.style.height = '\(height)px';
            """
            webView.evaluateJavaScript(js) { _, error in
                if let error {
                    NSLog("[AgentWebView] Failed to lock #tabs height: %@", error.localizedDescription)
                } else {
                    NSLog("[AgentWebView] Locked #tabs height to %dpx", height)
                }
            }
        }

        private static func injectSafeAreaInset(into webView: WKWebView, hostRendersMasthead: Bool) {
            // The row the native bar occupies in the OWNING window — a corner
            // camera (iPhone Duo open) pulls it above the rectangular inset.
            let clearance = webView.window.map { WindowTopChromeLayout.clearance(for: $0) }
                ?? WindowTopChromeClearance(top: 54, safeTop: 54)
            let insetTop = clearance.top
            let totalHeight = hostRendersMasthead ? 0 : Int(clearance.contentClearance(below: GlassTopBarLayout.outerBarHeight))
            let js = "document.documentElement.style.setProperty('--native-header-height', '\(totalHeight)px')"
            webView.evaluateJavaScript(js) { _, error in
                if let error {
                    NSLog("[AgentWebView] Failed to inject safe area inset: %@", error.localizedDescription)
                } else {
                    NSLog("[AgentWebView] Injected --native-header-height: %dpx (safe area: %d + bar: 44)", totalHeight, Int(insetTop))
                }
            }
        }

        /// A runtime subclass of WebKit's content view without the bar above the
        /// keyboard. Compiled out of store builds (keyboard-bar in
        /// app-store-private-apis.md), which accept the bar.
        static func removeInputAccessoryView(from webView: WKWebView) {
            #if DEBUG || RIPUL_DEVELOPER_BUILD
            guard let contentView = webView.scrollView.subviews.first(where: {
                String(describing: type(of: $0)).hasPrefix("WKContent")
            }) else { return }

            let subclassName = "NoAccessory_WKContentView"
            var subclass: AnyClass? = objc_getClass(subclassName) as? AnyClass

            if subclass == nil {
                guard let baseClass: AnyClass = object_getClass(contentView) else { return }
                subclass = objc_allocateClassPair(baseClass, subclassName, 0)
                guard let subclass = subclass else { return }

                let selector = #selector(getter: UIResponder.inputAccessoryView)
                guard let method = class_getInstanceMethod(UIView.self, selector) else { return }
                let nilIMP = imp_implementationWithBlock({ (_: AnyObject) -> AnyObject? in nil }
                    as @convention(block) (AnyObject) -> AnyObject?)
                class_addMethod(subclass, selector, nilIMP, method_getTypeEncoding(method))
                objc_registerClassPair(subclass)
            }

            object_setClass(contentView, subclass!)
            #endif
        }

        public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            NSLog("[AgentWebView] Navigation failed: %@", error.localizedDescription)
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                if !bridge.isConnected {
                    PerfJournal.append("[STARTUP] didFail \(nsError.domain)#\(nsError.code) url=\(webView.url?.absoluteString ?? "nil")")
                }
                bridge.loadError = userFacingErrorMessage(nsError)
                bridge.loadErrorDetails = error.localizedDescription
            }
        }

        public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            NSLog("[AgentWebView] Provisional navigation failed: %@", error.localizedDescription)
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                if !bridge.isConnected {
                    PerfJournal.append("[STARTUP] didFailProvisional \(nsError.domain)#\(nsError.code) url=\(webView.url?.absoluteString ?? "nil") hasItem=\(webView.backForwardList.currentItem != nil)")
                }
                bridge.loadError = userFacingErrorMessage(nsError)
                bridge.loadErrorDetails = error.localizedDescription
            }
        }

        /// Called when the WKWebView's web content process crashes or is terminated by the OS.
        /// The web view shows a blank white page after this — record the crash and reload.
        public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Task { @MainActor in
                guard bridge.attachedWebView === webView else { return }
                bridge.recordProcessTermination()
            }
        }

        // MARK: - JavaScript Dialog Helpers

        /// Find the topmost VC that can present a UIAlertController.
        /// Uses the responder chain first (most reliable in SwiftUI hosts),
        /// then falls back to window-scene strategies.
        private func topPresentableVC(for webView: WKWebView) -> UIViewController? {
            // Strategy 1: Walk the responder chain from the webView itself.
            // This always works when the webView is in the view hierarchy,
            // regardless of SwiftUI's internal VC nesting.
            var responder: UIResponder? = webView.next
            while let r = responder {
                if let vc = r as? UIViewController {
                    // Walk to topmost presented VC
                    var top = vc
                    while let presented = top.presentedViewController {
                        top = presented
                    }
                    return top
                }
                responder = r.next
            }

            // Strategy 2: whatever SDK chrome is on top, else the app's own
            // window — a dialog presented from the app while the console sits
            // in an overlay window would open underneath it.
            guard let vc = RipulChrome.presentationRoot() else {
                bridge.handleConsoleLog("[AgentWebView] JS dialog: no rootViewController found")
                return nil
            }
            return vc
        }

        // MARK: - Media Capture Permission (WKUIDelegate)

        // Without this delegate method WKWebView silently denies getUserMedia,
        // so web-side mic capture (speech input) can never work in the shell.
        // Auto-grant for the app's own origin only; the OS-level microphone
        // consent (NSMicrophoneUsageDescription) still applies on first use.
        public func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            let host = origin.host
            if host == "ripul.io" || host.hasSuffix(".ripul.io") || host == "localhost" {
                decisionHandler(.grant)
            } else {
                decisionHandler(.prompt)
            }
        }

        // MARK: - JavaScript Dialog Handlers (WKUIDelegate)

        // OAuth providers (Google, GitHub) may present JavaScript alerts, confirms, or
        // prompts during the sign-in flow. WKWebView suppresses these by default unless
        // the delegate implements the corresponding methods, causing the flow to hang.

        public func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            guard let vc = topPresentableVC(for: webView) else {
                completionHandler()
                return
            }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            vc.present(alert, animated: true)
        }

        public func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            guard let vc = topPresentableVC(for: webView) else {
                completionHandler(false)
                return
            }
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            vc.present(alert, animated: true)
        }

        public func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            guard let vc = topPresentableVC(for: webView) else {
                completionHandler(nil)
                return
            }
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
                completionHandler(alert.textFields?.first?.text)
            })
            vc.present(alert, animated: true)
        }
    }
}

#endif // os(iOS)

// MARK: - Shared Bridge JavaScript & Font CSS (cross-platform)

extension AgentWebView {
    /// Exposes the stable per-install identity to the web layer before any page
    /// JS runs. The web relay client uses it as its clientId suffix so an
    /// install-over reconnects as the SAME relay client (see InstallationIdentity),
    /// and sends the device's fingerprint with it, so the relay can tell another
    /// device that came with a copy of the id. Built afresh each time: a reset
    /// gives the install a new id (`DeviceIdentityConflict`).
    @MainActor public static var installationIdentityScript: WKUserScript {
        WKUserScript(source: installationIdentitySource, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    /// How the identity script begins, to find it among a web view's scripts.
    static let installationIdentityPrefix = "window.__ripulInstallationId = "

    @MainActor static var installationIdentitySource: String {
        var source = "\(installationIdentityPrefix)\"\(InstallationIdentity.clientIdSegment)\";"
        if let device = InstallationIdentity.deviceFingerprint {
            source += " window.__ripulDeviceFingerprint = \"\(device)\";"
        }
        // The app's own name, which a device shared with someone else's chat is known by ("wac on iPhone").
        if let app = hostAppName {
            source += " window.__ripulHostAppName = \"\(app)\";"
        }
        return source
    }

    /// The host app's display name, kept to characters that need no escaping in a script.
    static var hostAppName: String? {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ""
        let kept = String(raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || " .-_&+".unicodeScalars.contains($0) }
            .map(Character.init)).trimmingCharacters(in: .whitespaces)
        return kept.isEmpty ? nil : String(kept.prefix(60))
    }

    /// Tells the page that this shell gives trackpad scrolls over a
    /// sideways-only scroller to the chat (`FullBleedWebView`), so the page
    /// applies the sideways part of the gesture itself.
    public static let trackpadScrollScript = WKUserScript(
        source: "window.__ripulTrackpadScrollsChat = true;",
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    /// The native build the shell was compiled from, exposed so it can be read
    /// rather than guessed at.
    ///
    /// The web layer already answers "which bundle am I running" through
    /// __BUILD_VERSION__ and a LIVE/STALE self-check. The native side had no
    /// equivalent, so "is this fix on the phone?" was only ever answerable by
    /// looking for a visual tell — twice in one day that cost a round of
    /// auditing code that turned out to be correct and simply not installed.
    ///
    /// CFBundleVersion plus the compile timestamp: the version says which build
    /// and the timestamp orders two builds of the same version, which is
    /// exactly the case an OTA in active development produces.
    public static let nativeBuildScript: WKUserScript = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let stamp = "\(version)-\(build)-\(Self.compiledAt)"
        return WKUserScript(
            source: "window.__ripulNativeBuild = \"\(stamp)\";",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }()

    /// When this binary was compiled, to the minute. Baked in at build time by
    /// the compiler rather than read at runtime, so it identifies the BUILD and
    /// not the launch.
    static let compiledAt: String = {
        // __DATE__ has no Swift equivalent; the bundle's own executable
        // modification date is the closest honest answer and is fixed for the
        // life of an installed build. RipulBuildNumber reads it too — to put a
        // time on a build stamp that has none — so it owns the lookup.
        guard let modified = RipulBuildNumber.compiledAt else { return "unknown" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMdd-HHmm"
        return formatter.string(from: modified)
    }()

    /// The session token and site-key config, as `window.__ripulHandoff`,
    /// before the page's own scripts run. They used to be URL params, which
    /// made every message the page posts to native carry them (see
    /// AgentConfiguration.handoffJSON). Main frame only: embedded frames get
    /// theirs from their embedder.
    public static func handoffScript(_ configuration: AgentConfiguration) -> WKUserScript? {
        guard let json = configuration.handoffJSON else { return nil }
        return WKUserScript(source: "window.__ripulHandoff = \(json);",
                            injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    /// Tells the page whether the app is light or dark, before the page runs.
    ///
    /// The page otherwise learns this only from WebKit's `prefers-color-scheme`,
    /// and on Mac Catalyst that answer was wrong for a chat nobody had clicked
    /// in: with the Mac set to light, chats drew dark until a click gave the
    /// web view focus, when the page asked again and got the right answer
    /// (Peter, 9 October 2026). The app knows its own appearance, so it says so.
    /// `AgentBridge.setTheme` keeps the value current when the appearance changes.
    public static func appearanceScript() -> WKUserScript {
        WKUserScript(
            source: "window.__ripulNativeAppearance = '\(currentAppearanceIsDark ? "dark" : "light")';",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }

    /// The app's appearance now, read on the main thread where web views are made.
    static var currentAppearanceIsDark: Bool {
        #if os(macOS)
        return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #else
        return UITraitCollection.current.userInterfaceStyle == .dark
        #endif
    }

    /// Exposes the native mirror of host-mode prefs (hostEnabled / machineName)
    /// and the long-lived machine token so the web layer can keep host comms
    /// alive when the Clerk session is unavailable. Values are refreshed into
    /// the live page on pageDidFinish and after every `host-prefs:set` write.
    public static func hostPreferencesScript() -> WKUserScript {
        let token = MachineTokenStore.token
        let tokenLiteral: String
        if let token {
            let escaped = token
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            tokenLiteral = "\"\(escaped)\""
        } else {
            tokenLiteral = "null"
        }
        return WKUserScript(
            source: "window.__ripulHostPrefs = \(HostPreferences.injectionJSON); window.__ripulHostToken = \(tokenLiteral);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }

    public static let bridgeJavaScript = """
    (function() {
        // Resource completion catches module/style loads after navigation's
        // estimatedProgress reaches 1. No fetch/poll traffic counts as progress.
        // Batch notifications; no payloads or URLs cross the bridge.
        try {
            var startupPending = false;
            var startupObserver = new PerformanceObserver(function(list) {
                if (!list.getEntries().some(function(e) {
                    return ['script', 'link', 'css'].indexOf(e.initiatorType) !== -1;
                }) || startupPending) return;
                startupPending = true;
                setTimeout(function() {
                    startupPending = false;
                    try { window.webkit.messageHandlers.agentStartup.postMessage('resource'); } catch(e) {}
                }, 250);
            });
            startupObserver.observe({type: 'resource', buffered: true});
            window.__ripulStopStartupObservation = function() { startupObserver.disconnect(); };
        } catch(e) {}

        // Clear stale host-render-suspended flag before any web JS runs.
        // If a previous crash left ripul:host-render-suspended='1' in localStorage
        // the web app would start with its content tree unmounted, causing a
        // ResizeObserver loop that crashes WKWebView before onAppear can correct it.
        try { localStorage.removeItem('ripul:host-render-suspended'); } catch(e) {}

        // Capture uncaught JS exceptions and unhandled promise rejections and
        // forward them to the native log BEFORE any web JS runs. This is the
        // diagnostic for "web view goes blank / self-heal reloads in a loop"
        // crashes that do NOT trigger webViewWebContentProcessDidTerminate
        // (i.e. not jetsam — the process is alive but the JS context is dead).
        window.addEventListener('error', function(evt) {
            var msg = 'UNCAUGHT_ERROR: ' + (evt.message || '?')
                + ' | file: ' + (evt.filename || '?')
                + ':' + (evt.lineno || '?')
                + (evt.error && evt.error.stack ? ' | stack: ' + evt.error.stack.slice(0, 400) : '');
            try { window.webkit.messageHandlers.agentLog.postMessage(msg); } catch(e) {}
        });
        window.addEventListener('unhandledrejection', function(evt) {
            var reason = evt.reason;
            var msg = 'UNHANDLED_REJECTION: '
                + (reason instanceof Error
                    ? reason.message + (reason.stack ? ' | stack: ' + reason.stack.slice(0, 400) : '')
                    : String(reason));
            try { window.webkit.messageHandlers.agentLog.postMessage(msg); } catch(e) {}
        });

        // Intercept console.log/warn/error and forward every call to the native
        // agentLog message handler (→ AgentBridge.handleConsoleLog → consoleLogs buffer).
        // origLog/Warn/Error are also called so the web inspector still receives them.
        //
        // This means ALL console.* output from the web view is captured natively, making
        // device_console_logs a unified view of both Swift logs (sent via
        // handleConsoleLog directly) and web-view logs (sent via this interception).
        //
        // Note: web code that calls window.webkit.messageHandlers.agentLog.postMessage()
        // directly (e.g. nativeLog() in RemotePairingsContext.tsx) AND also calls
        // console.log() will produce two entries in the native buffer — one from the direct
        // postMessage and one from this override. That duplication is intentional: it keeps
        // the log visible regardless of whether ConsoleWrapper has suppressed console output.
        const origLog = console.log;
        const origWarn = console.warn;
        const origError = console.error;
        const origInfo = console.info;
        const origDebug = console.debug;

        // Serialize one console arg. Errors are typeof 'object' but their
        // name/message/stack are non-enumerable, so a naïve JSON.stringify
        // returns '{}' and the host log loses all useful detail. Render Error
        // (and Error-likes that expose `name`+`message`) inline as
        // "Name: message\\nstack", and use a JSON.stringify replacer to do
        // the same for errors nested inside plain objects (the common
        // `console.error('foo:', { err })` shape).
        function isErrorLike(a) {
            if (!a || typeof a !== 'object') return false;
            if (a instanceof Error) return true;
            return typeof a.message === 'string' && typeof a.name === 'string';
        }
        function renderError(a) {
            var name = a.name || 'Error';
            var message = a.message || String(a);
            var stack = a.stack ? '\\n' + a.stack : '';
            return name + ': ' + message + stack;
        }
        function errorReplacer(_key, value) {
            if (isErrorLike(value)) {
                var out = { name: value.name, message: value.message };
                if (value.stack) out.stack = value.stack;
                if (value.code !== undefined) out.code = value.code;
                if (value.cause !== undefined) {
                    try { out.cause = isErrorLike(value.cause) ? errorReplacer('cause', value.cause) : value.cause; } catch(_) {}
                }
                return out;
            }
            return value;
        }
        function serializeArg(a) {
            if (a === undefined) return 'undefined';
            if (a === null) return 'null';
            if (typeof a !== 'object') return String(a);
            if (isErrorLike(a)) return renderError(a);
            try {
                return JSON.stringify(a, errorReplacer);
            } catch (_) {
                return String(a);
            }
        }

        function nativeLog(level, args, stack) {
            try {
                const msg = Array.from(args).map(serializeArg).join(' ');
                var payload = level + ': ' + msg;
                if (stack) {
                    payload += '\\n__STACK__\\n' + stack;
                }
                window.webkit.messageHandlers.agentLog.postMessage(payload);
            } catch(e) {}
        }

        function captureStack() {
            try {
                var s = new Error().stack || '';
                // Filter out our own internal frames — works across engines
                // (Safari omits the "Error" line that Chrome/Firefox include)
                return s.split('\\n').filter(function(l) {
                    return l && l.indexOf('captureStack') === -1 && l.indexOf('nativeLog') === -1;
                }).join('\\n');
            } catch(e) { return ''; }
        }

        // Master gate. When window.__ripulNativeLog is false (the on-device
        // default), NO console.* output crosses the bridge: no serialize, no IPC,
        // no native handleConsoleLog. The web app logs heavily on streaming hot
        // paths and each teed line was cross-process + native-parse work the PWA
        // never pays, so this is the default so streaming stays cool. Native flips
        // it on via the "Native Console Logging" toggle (pushed in
        // pageDidFinishLoading + on toggle change). origX.apply always runs, so the
        // browser console / Web Inspector still show everything. Uncaught errors
        // (window.onerror / unhandledrejection below) call nativeLog directly and
        // bypass this gate, so crash diagnostics survive with logging off.
        if (typeof window.__ripulNativeLog === 'undefined') window.__ripulNativeLog = false;
        console.log = function() { if (window.__ripulNativeLog) nativeLog('LOG', arguments); origLog.apply(console, arguments); };
        console.warn = function() { if (window.__ripulNativeLog) nativeLog('WARN', arguments, captureStack()); origWarn.apply(console, arguments); };
        console.error = function() { if (window.__ripulNativeLog) nativeLog('ERROR', arguments, captureStack()); origError.apply(console, arguments); };
        // console.info/debug were previously NOT captured — web code using them
        // appeared in DevTools but never in the native console buffer, which made
        // legit diagnostics look "missing". Capture them too (as LOG).
        console.info = function() { if (window.__ripulNativeLog) nativeLog('LOG', arguments); origInfo.apply(console, arguments); };
        console.debug = function() { if (window.__ripulNativeLog) nativeLog('LOG', arguments); origDebug.apply(console, arguments); };

        window.addEventListener('error', function(e) {
            var detail = 'Uncaught: ' + e.message + ' at ' + e.filename + ':' + e.lineno;
            if (e.error && e.error.stack) detail += '\\n' + e.error.stack;
            nativeLog('ERROR', [detail]);
        });

        window.addEventListener('unhandledrejection', function(e) {
            var reason = e.reason;
            var msg = 'Unhandled rejection: ';
            if (reason instanceof Error) {
                msg += reason.message;
                if (reason.stack) msg += '\\n' + reason.stack;
            } else {
                try { msg += JSON.stringify(reason); } catch(_) { msg += String(reason); }
            }
            nativeLog('ERROR', [msg]);
        });

        // Only override window.parent / window.top on the app's own pages.
        // Third-party pages (Google OAuth, etc.) check top === self as an
        // anti-phishing measure — our overrides would break their sign-in flow.
        //
        // IMPORTANT: Defer overrides until after window.load so they don't
        // interfere with ES module loading. WebKit's module loader checks
        // browsing context properties (window.parent/top) and if parent !== window
        // it may apply cross-origin iframe restrictions that block modules.
        var hash = window.location.hash || '';
        var isAppPage = hash.includes('embedded=true') || hash.includes('native=true') || hash.includes('siteKey=');

        function applyParentTopOverrides() {
            var parentOverridden = false;
            var topOverridden = false;

            // Create a parent proxy that is !== window
            // with postMessage routing to native
            const parentProxy = Object.create(window);
            parentProxy.postMessage = function(message, targetOrigin) {
                window.webkit.messageHandlers.agentBridge.postMessage(message);
            };

            // Override window.parent — WKWebView has this as a non-configurable
            // property, so we need to try multiple strategies

            // Strategy 1: Define on window instance (works if prototype allows it)
            try {
                Object.defineProperty(window, 'parent', {
                    get: function() { return parentProxy; },
                    configurable: true
                });
                if (window.parent !== window) parentOverridden = true;
            } catch(e) {}

            // Strategy 2: Redefine on Window.prototype
            if (!parentOverridden) {
                try {
                    Object.defineProperty(Window.prototype, 'parent', {
                        get: function() { return parentProxy; },
                        configurable: true
                    });
                    if (window.parent !== window) parentOverridden = true;
                } catch(e) {}
            }

            // Strategy 3: Delete prototype property and set own property
            if (!parentOverridden) {
                try {
                    delete Window.prototype.parent;
                    Object.defineProperty(window, 'parent', {
                        get: function() { return parentProxy; },
                        configurable: true
                    });
                    if (window.parent !== window) parentOverridden = true;
                } catch(e) {}
            }

            // Override window.top so iframe detection (window.self !== window.top) works
            try {
                Object.defineProperty(window, 'top', {
                    get: function() { return parentProxy; },
                    configurable: true
                });
                if (window.self !== window.top) topOverridden = true;
            } catch(e) {}

            if (!topOverridden) {
                try {
                    Object.defineProperty(Window.prototype, 'top', {
                        get: function() { return parentProxy; },
                        configurable: true
                    });
                    if (window.self !== window.top) topOverridden = true;
                } catch(e) {}
            }

            if (!topOverridden) {
                try {
                    delete Window.prototype.top;
                    Object.defineProperty(window, 'top', {
                        get: function() { return parentProxy; },
                        configurable: true
                    });
                    if (window.self !== window.top) topOverridden = true;
                } catch(e) {}
            }

        }

        if (isAppPage) {
            // Defer until after modules have loaded to avoid breaking ES module loader
            window.addEventListener('load', function() {
                applyParentTopOverrides();
            });
        }


        // ── Error monitoring ──

        // Capture module-level errors with detail
        window.addEventListener('error', function(e) {
            if (e.target && e.target.tagName === 'SCRIPT') {
                nativeLog('ERROR', ['[NativeBridge:diag] Script load FAILED — src: ' + (e.target.src || '(inline)') + ', type: ' + (e.target.type || 'classic')]);
            }
        }, true); // capture phase to catch resource errors

        // Network request capture — controlled by native toggle (off by default).
        // When enabled, every fetch() call is logged to the agentNetwork message handler
        // with method, URL, status, duration, and approximate sizes.
        var __netCaptureEnabled = false;
        window.__ripulNetworkCapture = function(enabled) { __netCaptureEnabled = !!enabled; };
        var origFetch = window.fetch;
        function collectHeaders(h) {
            var obj = {};
            try { h.forEach(function(v, k) { obj[k] = v; }); } catch(e) {}
            return obj;
        }
        window.fetch = function() {
            var url = typeof arguments[0] === 'string' ? arguments[0] : (arguments[0] && arguments[0].url ? arguments[0].url : String(arguments[0]));
            var opts = arguments[1] || {};
            var method = (opts.method || 'GET').toUpperCase();
            var reqSize = opts.body ? (typeof opts.body === 'string' ? opts.body.length : -1) : 0;
            var reqHeaders = {};
            try {
                if (opts.headers) {
                    if (opts.headers instanceof Headers) { opts.headers.forEach(function(v,k){ reqHeaders[k]=v; }); }
                    else if (typeof opts.headers === 'object') { reqHeaders = Object.assign({}, opts.headers); }
                }
            } catch(e) {}
            var t0 = Date.now();

            // Always log resource load failures (original behavior)
            var p = origFetch.apply(this, arguments);
            if (!__netCaptureEnabled) {
                return p.then(function(r) {
                    if (typeof url === 'string' && (url.endsWith('.js') || url.endsWith('.css')) && !r.ok) {
                        nativeLog('ERROR', ['[NativeBridge:diag] fetch FAILED: ' + url + ' status=' + r.status]);
                    }
                    return r;
                });
            }

            return p.then(function(r) {
                var duration = Date.now() - t0;
                var resSize = -1;
                var cl = r.headers.get('content-length');
                if (cl) resSize = parseInt(cl, 10);
                try {
                    window.webkit.messageHandlers.agentNetwork.postMessage({
                        method: method, url: url, status: r.status, statusText: r.statusText,
                        duration: duration, reqSize: reqSize, resSize: resSize,
                        reqHeaders: reqHeaders, resHeaders: collectHeaders(r.headers)
                    });
                } catch(e) {}
                if (typeof url === 'string' && (url.endsWith('.js') || url.endsWith('.css')) && !r.ok) {
                    nativeLog('ERROR', ['[NativeBridge:diag] fetch FAILED: ' + url + ' status=' + r.status]);
                }
                return r;
            }).catch(function(err) {
                var duration = Date.now() - t0;
                try {
                    window.webkit.messageHandlers.agentNetwork.postMessage({
                        method: method, url: url, status: 0, statusText: '',
                        duration: duration, reqSize: reqSize, resSize: -1,
                        reqHeaders: reqHeaders, resHeaders: {},
                        error: err.message || String(err)
                    });
                } catch(e) {}
                throw err;
            });
        };

        // Native → Web: dispatch as MessageEvent on window
        window.__agentBridgeReceive = function(message) {
            window.dispatchEvent(new MessageEvent('message', {
                data: message,
                origin: 'ripul-native://app'
            }));
        };

        // Disable iOS autofill suggestions bar (passwords, contacts, etc.)
        // without affecting keyboard autocorrect.
        // iOS ignores autocomplete="off", so we use multiple strategies:
        // 1. Set autocomplete to a value iOS doesn't map to a content type
        // 2. Remove name/id patterns that trigger autofill heuristics
        // 3. Mark as non-form with role and aria attributes
        function disableAutofill(el) {
            el.setAttribute('autocomplete', 'off');
            el.setAttribute('autocorrect', 'on');
            el.setAttribute('autocapitalize', 'sentences');
            el.setAttribute('spellcheck', 'true');
            el.setAttribute('role', 'textbox');
            el.setAttribute('aria-autocomplete', 'none');
            el.setAttribute('data-form-type', 'other');
            el.setAttribute('data-lpignore', 'true');
            el.setAttribute('data-1p-ignore', 'true');
        }
        // Apply to any existing and future input/textarea elements.
        // Uses both DOMContentLoaded + polling to handle React re-renders.
        function scanAndPatch() {
            document.querySelectorAll('input, textarea').forEach(disableAutofill);
        }
        document.addEventListener('DOMContentLoaded', function() {
            scanAndPatch();
            new MutationObserver(function() { scanAndPatch(); })
                .observe(document.body, { childList: true, subtree: true });
        });

        // Set a default header height. The native side will override this
        // with the actual safe area inset (in pixels) once the view is laid out.
        document.documentElement.style.setProperty('--native-header-height', '98px');

        // Ensure viewport-fit=cover so web content extends into safe areas.
        var existingVP = document.querySelector('meta[name="viewport"]');
        if (existingVP) {
            var c = existingVP.getAttribute('content') || '';
            if (c.indexOf('viewport-fit') === -1) {
                existingVP.setAttribute('content', c + ', viewport-fit=cover');
            }
        } else {
            var vpMeta = document.createElement('meta');
            vpMeta.name = 'viewport';
            vpMeta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, viewport-fit=cover';
            document.head.appendChild(vpMeta);
        }

        // Prevent document-level scrolling so only inner CSS overflow
        // containers scroll. This eliminates the dual-scroll problem where
        // both WKWebView's native scrollView and the web app's containers
        // compete for touch gestures.
        var lockStyle = document.createElement('style');
        lockStyle.textContent = 'html, body { height: 100vh !important; overflow: hidden; }';
        (document.head || document.documentElement).appendChild(lockStyle);

    })();
    """

    // MARK: - Font CSS Builder

    /// Scans `bundle` for font files whose names start with any of `families`,
    /// infers CSS weight and style from the filename suffix, and returns
    /// `@font-face` declarations that base64-embed each file.
    static func buildFontCSS(families: [String], bundle: Bundle) -> String {
        // Tuples ordered longest-suffix-first so specific names match before
        // shorter ones (e.g. "BoldItalic" before "Bold" before "Italic").
        let weightMap: [(suffix: String, weight: Int, italic: Bool)] = [
            ("UltraLightItalic", 200, true),  ("UltraLight-Italic", 200, true),
            ("UltraLight",       200, false),
            ("ThinItalic",       100, true),  ("Thin-Italic",       100, true),
            ("Thin",             100, false),
            ("LightItalic",      300, true),  ("Light-Italic",      300, true),
            ("Light",            300, false),
            ("MediumItalic",     500, true),  ("Medium-Italic",     500, true),
            ("Medium",           500, false),
            ("DemiBoldItalic",   600, true),  ("DemiBold-Italic",   600, true),
            ("DemiBold",         600, false),
            ("SemiBoldItalic",   600, true),  ("SemiBold-Italic",   600, true),
            ("SemiBold",         600, false),
            ("BoldItalic",       700, true),  ("Bold-Italic",       700, true),
            ("Bold",             700, false),
            ("HeavyItalic",      800, true),  ("Heavy-Italic",      800, true),
            ("Heavy",            800, false),
            ("ExtraBoldItalic",  800, true),  ("ExtraBold-Italic",  800, true),
            ("ExtraBold",        800, false),
            ("BlackItalic",      900, true),  ("Black-Italic",      900, true),
            ("Black",            900, false),
            ("Italic",           400, true),
            ("Regular",          400, false),
            ("",                 400, false),  // bare family name with no suffix
        ]

        var declarations: [String] = []

        for family in families {
            for ext in ["ttf", "otf"] {
                guard let urls = bundle.urls(forResourcesWithExtension: ext, subdirectory: nil) else { continue }
                for url in urls {
                    let stem = url.deletingPathExtension().lastPathComponent
                    guard stem.hasPrefix(family) else { continue }

                    // Strip family prefix and any leading hyphen separator
                    var suffix = String(stem.dropFirst(family.count))
                    if suffix.hasPrefix("-") { suffix = String(suffix.dropFirst()) }

                    guard let entry = weightMap.first(where: { $0.suffix == suffix }) else { continue }
                    guard let data = try? Data(contentsOf: url) else { continue }

                    let b64    = data.base64EncodedString()
                    let mime   = ext == "otf" ? "font/opentype"  : "font/truetype"
                    let format = ext == "otf" ? "opentype"       : "truetype"

                    declarations.append("""
                    @font-face {
                        font-family: '\(family)';
                        font-weight: \(entry.weight);
                        font-style: \(entry.italic ? "italic" : "normal");
                        src: url('data:\(mime);base64,\(b64)') format('\(format)');
                    }
                    """)
                }
            }
        }

        return declarations.joined(separator: "\n")
    }
}

extension AgentWebView {
    /// Shut down a page SwiftUI has taken down. Removing handlers alone is not
    /// enough: WebKit can keep the page alive, and its JS keeps running against
    /// whatever channels the host registered. On 2026-09-28 a Mac host's
    /// replaced page kept polling `claudeCli` for 20+ minutes without
    /// `agentBridge`, and CLI tool calls routed to it failed. Every channel goes,
    /// including the host's, and the page is emptied so nothing runs on.
    static func retire(_ webView: WKWebView) {
        let controller = webView.configuration.userContentController
        controller.removeAllScriptMessageHandlers()
        controller.removeAllUserScripts()
        // Detach delegates first: the coordinator would treat the blank page as
        // a navigation away from the app and update the bridge, which by now
        // belongs to the replacement page.
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }
}

#if DEBUG
extension NSObject {
    /// `agent-framework:agent:activity` -> `agent:activity`, for [PERFMIN] counters.
    static func shortType(_ body: Any) -> String {
        let type = ((body as? [String: Any])?["type"] as? String) ?? "?"
        return type.hasPrefix("agent-framework:") ? String(type.dropFirst("agent-framework:".count)) : type
    }
}
#endif
