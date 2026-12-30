import SwiftUI
import Combine

#if canImport(PhotosUI)
import PhotosUI
#endif

#if os(iOS)
import UIKit
#endif

/// Preference key to propagate the measured chat input height up the view tree.
private struct ChatInputHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Scroll-to-bottom button state, deliberately separate from AgentBridge so that
/// frequent scroll-state updates do not invalidate AgentView (the WKWebView host).
@MainActor
public final class ScrollButtonModel: ObservableObject {
    @Published public var show = false {
        didSet {
            guard show != oldValue, !suppressDirectLog else { return }
            logTransition(reason: "direct.show")
        }
    }
    @Published public var isScrolling = false {
        didSet {
            guard isScrolling != oldValue, !suppressDirectLog else { return }
            logTransition(reason: "direct.isScrolling")
        }
    }
    @Published public var unreadCount = 0
    public var isVisible: Bool { show && !isScrolling }
    private var suppressDirectLog = false
    /// Supplies live viewport context (intent, distance from end, offset, rows, chat) for `[FOLLOWBTN]`.
    public var debugDiagnosticContext: (() -> String)?
    public init() {}

    /// Updates button state and writes one `[FOLLOWBTN]` PerfJournal line in DEBUG whenever
    /// `show` or `isScrolling` changes (never per scroll frame).
    public func set(show: Bool? = nil, isScrolling: Bool? = nil, unreadCount: Int? = nil,
                    reason: String, context: String? = nil) {
        let oldShow = self.show
        let oldScrolling = self.isScrolling
        suppressDirectLog = true
        if let show, self.show != show { self.show = show }
        if let isScrolling, self.isScrolling != isScrolling { self.isScrolling = isScrolling }
        if let unreadCount, self.unreadCount != unreadCount { self.unreadCount = unreadCount }
        suppressDirectLog = false
        if self.show != oldShow || self.isScrolling != oldScrolling {
            logTransition(reason: reason, context: context)
        }
    }

    private func logTransition(reason: String, context: String? = nil) {
        #if DEBUG
        let extra = context ?? debugDiagnosticContext?() ?? ""
        let suffix = extra.isEmpty ? "" : " \(extra)"
        PerfJournal.append("[FOLLOWBTN] vis=\(isVisible ? 1 : 0) show=\(show ? 1 : 0) scr=\(isScrolling ? 1 : 0) reason=\(reason)\(suffix)")
        #endif
    }
}

/// Renders the scroll-to-bottom button from `ScrollButtonModel`. Because only this
/// tiny view observes the model, a scroll-state flip re-renders just the button —
/// AgentView (and the WKWebView it hosts) is never invalidated mid-scroll, which
/// was stalling the web view's scroll.
@available(iOS 16.0, macOS 14.0, *)
struct ScrollToBottomOverlay: View, Equatable {
    @ObservedObject var model: ScrollButtonModel
    let onTap: () -> Void
    /// `NativeChatPerformance.scrollButtonFadeOnly`: no scale, so the glass keeps its size.
    private let fadeOnly = NativeChatPerformance.isEnabled(.scrollButtonFadeOnly)

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.fadeOnly == rhs.fadeOnly
    }

    var body: some View {
        let visible = model.isVisible
        // Reserve a constant transparent area so showing/hiding the button never
        // changes layout. Its hit target must stay inside the composer's UIKit
        // hosting bounds; drawing above a zero-height overlay puts it outside.
        // The input remains bottom-aligned, and only this child observes the model.
        // The button stays built and only fades: inserted each time the chat came to
        // rest away from its end, it built its glass, image, shadow and hit region
        // again, a late frame after nearly every scroll (17 Pro Max, 15 November 2026).
        // Never collapse Liquid Glass to sub-pixel 0.01 scale (0.36pt): keep a 0.8 floor
        // so repeated interruptions and composer rebuilds never degenerate the glass layer.
        Color.clear
            .frame(height: ComposerContentLayout.scrollButtonHeight)
            .overlay(alignment: .bottom) {
                ScrollToBottomButton(unreadCount: model.unreadCount, action: onTap)
                    #if os(iOS)
                    .background(KeyboardOverlayHitRegion(isActive: visible))
                    #endif
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8) // gap above the chat input
                    .scaleEffect(visible || fadeOnly ? 1 : 0.8)
                    .opacity(visible ? 1 : 0)
            }
            // A moving chat cannot accept the jump yet. Remove its hit target
            // immediately, including while a previous fade is finishing.
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .animation(model.isScrolling ? nil : .easeInOut(duration: 0.45), value: visible)
    }
}

@available(iOS 16.0, macOS 14.0, *)
@MainActor
public struct AgentView<TopBar: View>: View {
    public let configuration: AgentConfiguration
    public weak var searchClickDelegate: SearchClickDelegate?
    public weak var linkOpenDelegate: LinkOpenDelegate?
    public var onMinimize: (() -> Void)?
    private let topBar: ((AgentBridge) -> TopBar)?
    /// Auth token source for speech providers that call the worker API
    /// (ElevenLabs dictation). Nil falls back to the machine token.
    private var tokenProvider: (() -> String?)?
    /// Hands-free voice conversation loop (entered by long-pressing the
    /// composer mic — typed text in the composer goes in as the first
    /// utterance). Availability-free class; speech is gated internally.
    /// Owned, not observed: its state changes once a second while it waits on the agent
    /// (`thinkingSeconds`), and observed here every tick redrew the whole chat view and the
    /// composer in it, about 50 times a minute on Peter's Duo (19 November 2026). The views
    /// that draw it observe it (`VoiceModeWatch`, `VoiceModeLayer`).
    /// `NativeChatPerformance.voiceModeLeaf`; off, a change still redraws this view.
    @StateObject private var voiceModeOwner = UnobservedOwner(VoiceModeController())
    private var voiceMode: VoiceModeController { voiceModeOwner.value }
    /// Moved by the voice controller's changes with `voiceModeLeaf` off, as observing it did.
    @State private var voiceModeTick = 0

    /// Owned once, not observed: views track the bridge's reads via Observation.

    @StateObject private var bridgeOwner: UnobservedOwner<AgentBridge>

    private var bridge: AgentBridge { bridgeOwner.value }
    private let skipBridgeSetup: Bool
    #if os(macOS)
    /// Set when the page belongs to the app and this view only shows it.
    private var page: AgentPage?
    #endif
    private var simulatorPreviewAction: ((SimulatorTarget, String, String) -> Void)? {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            return { target, machineId, chatId in
                guard bridge.currentSourceChatId == chatId else { return }
                bridge.simulatorPreview.open(target, machineId: machineId, chatId: chatId)
            }
        }
        #endif
        return nil
    }
    private var showsOwnedPage: Bool {
        #if os(macOS)
        return page != nil
        #else
        return false
        #endif
    }
    @Environment(\.colorScheme) private var colorScheme
    // No `dismiss` here: `MinimizeRequest` reads it, so a new dismiss action
    // (one comes with every turn of the phone) does not redraw this screen.
    @Environment(\.ripulPreviewPanelsAtWindow) private var previewPanelsAtWindow

    @State private var readyConfig: AgentConfiguration?
    // Chat text / attachments / addressed-participants state lives in
    // the ChatComposer child, NOT here. Keeping it here meant every keystroke
    // invalidated AgentView.body — re-rendering the WKWebView host subtree, the
    // top bar, and the glass composer background. See ChatComposer below.
    @State private var showingQuickCommands = false
    @State private var showingDebugCommands = false
    @State private var showingConsoleLogs = false
    @State private var chatInputMeasuredHeight: CGFloat = 0
    @State private var chatNavigationInset: CGFloat = 0
    /// How far below its usual place the composer rests (beside the system's
    /// tab rail on a square bottom): the chat's clearance follows it down.
    @State private var composerRestingDrop: CGFloat = 0
    /// How far above the window's bottom safe area the composer rests over a system
    /// bar (`KeyboardAttachedOverlay`'s resting lift): the open Duo's tab bar.
    @State private var composerRestingLift: CGFloat = 0
    /// Whether the composer has collapsed into its compact pill, so the chat's
    /// bottom clearance drops the separate tab-bar row and the folded composer rows.
    /// Read by the views that draw with it, never by this body (see `ComposerFoldState`).
    @State private var composerFold = ComposerFoldState()

    @StateObject private var messageHistory = MessageHistory.shared

    #if os(iOS)
    @StateObject private var keyboard = KeyboardObserver()
    /// Where the bar over the chat sits in its window, for the native
    /// scroller's top inset. Fed by `WindowTopChrome`: the window's inset is
    /// never read during `body` (see AgentWebView's `topChrome`).
    @State private var nativeScrollerTopChrome = WindowTopChromeClearance()
    #endif
    /// Whether this chat's tab is shown, read without running the body
    /// (`NativeChatPerformance.hiddenChatHoldsGeometry`), and the geometry held while it is not.
    @State private var shownBox = ScreenShownBox()
    @State private var shownRenders = 0
    @State private var heldGeometry = HiddenChatGeometry()

    /// Creates an AgentView that manages its own bridge internally.
    /// - Parameter registry: the host's tool registry; the view's `.endUser`
    ///   bridge exposes its endUser-tagged entries. Omit for a toolless view.
    public init(
        configuration: AgentConfiguration,
        registry: RipulToolRegistry? = nil,
        searchClickDelegate: SearchClickDelegate? = nil,
        linkOpenDelegate: LinkOpenDelegate? = nil,
        onMinimize: (() -> Void)? = nil,
        @ViewBuilder topBar: @escaping (AgentBridge) -> TopBar
    ) {
        self.configuration = configuration
        self.searchClickDelegate = searchClickDelegate
        self.linkOpenDelegate = linkOpenDelegate
        self.onMinimize = onMinimize
        self.topBar = topBar
        let ownedBridge = AgentBridge(registry: registry ?? RipulToolRegistry())
        ownedBridge.nativeChatScrollerEnabled = configuration.useNativeRenderer
        self._bridgeOwner = StateObject(wrappedValue: UnobservedOwner(ownedBridge))
        self.skipBridgeSetup = false
    }

    /// Creates an AgentView using an externally-managed bridge.
    /// The caller is responsible for registering tools and setting delegates on the bridge.
    /// `fillsSafeArea` is retained for source compatibility; both modes now
    /// extend vertically and preserve horizontal safe bounds.
    public init(
        configuration: AgentConfiguration,
        bridge: AgentBridge,
        onMinimize: (() -> Void)? = nil,
        fillsSafeArea _: Bool = true,
        tokenProvider: (() -> String?)? = nil,
        @ViewBuilder topBar: @escaping (AgentBridge) -> TopBar
    ) {
        self.configuration = configuration
        self.searchClickDelegate = nil
        self.linkOpenDelegate = nil
        self.onMinimize = onMinimize
        self.topBar = topBar
        self._bridgeOwner = StateObject(wrappedValue: UnobservedOwner(bridge))
        self.skipBridgeSetup = true
        self.tokenProvider = tokenProvider
    }

    #if os(macOS)
    /// Shows a page the app owns (`AgentPage`), with the same chrome as any
    /// other agent view. This view neither builds the page nor shuts it down,
    /// so SwiftUI rebuilding the view leaves the page as it was.
    public init(
        page: AgentPage,
        bridge: AgentBridge,
        onMinimize: (() -> Void)? = nil,
        tokenProvider: (() -> String?)? = nil,
        @ViewBuilder topBar: @escaping (AgentBridge) -> TopBar
    ) {
        self.init(configuration: page.configuration, bridge: bridge, onMinimize: onMinimize,
                  tokenProvider: tokenProvider, topBar: topBar)
        self.page = page
    }
    #endif

    /// Enters hands-free mode on behalf of Siri's "Talk to Ripul" intent —
    /// the same thing the mic long-press does, minus the finger.
    ///
    /// Deliberately does NOT clear the latch when it declines for readiness.
    /// A Siri cold launch arrives here well before the web view has booted,
    /// and starting the loop with nothing to send to would look like the
    /// feature failing. The request survives until it can actually be honoured;
    /// the observer re-runs this when the bridge connects.
    private func honorVoiceModeRequest() {
        guard RipulVoiceModeRequest.pending else { return }

        // Reasons to give up rather than wait: the site key's voice profile
        // switched hands-free off, or a session is already running (a second
        // request is a no-op, exactly like a second long-press).
        guard SpeechPreferences.voiceModeEnabled else {
            RipulVoiceModeRequest.pending = false
            bridge.handleConsoleLog("LOG: [VOICE] siri request declined - voice mode disabled for this site key")
            return
        }
        guard !voiceMode.isActive else {
            RipulVoiceModeRequest.pending = false
            return
        }

        // Reasons to keep waiting.
        guard bridge.isConnected, readyConfig != nil else { return }

        RipulVoiceModeRequest.pending = false
        let commands = RipulVoiceModeRequest.pendingCommands ? RipulVoiceModeRequest.commandRouter : nil
        RipulVoiceModeRequest.pendingCommands = false
        let fullScreen = RipulVoiceModeRequest.pendingFullScreen
        RipulVoiceModeRequest.pendingFullScreen = false
        bridge.handleConsoleLog("LOG: [VOICE] siri request honored - entering hands-free mode"
            + (commands == nil ? "" : " as a command session"))

        Task { @MainActor in
            // Siri still holds the audio session at the moment the intent
            // returns; claiming the mic immediately loses the race and the
            // recogniser comes up deaf. This hands the session back first.
            // Tuned by ear — raise it if the first utterance gets clipped.
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard RipulVoiceModeRequest.pending == false, !voiceMode.isActive else { return }
            // Compact explicitly, not via the preference: asking out loud to
            // talk is a request to converse ALONGSIDE the chat, and the
            // preference resolves through three layers (device override,
            // web-pushed profile, SDK fallback) that this path cannot see.
            voiceMode.start(bridge: bridge, tokenProvider: tokenProvider, presentation: fullScreen ? .fullscreen : .compact,
                            commands: commands)
        }
    }

    private func handleAppear() {
        #if DEBUG
        // The chat view on screen last: `voiceBench` drives its voice mode, not whichever
        // controller was made last (another chat view's, off screen).
        VoiceModeController.debugLatest = voiceMode
        #endif
        if let tokenProvider {
            NativeChatReadAloudController.shared.externalTokenProvider = tokenProvider
        }
        guard readyConfig == nil else { return }
        bridge.composerContexts.availableOptions = configuration.composerContexts
        let on = bridge.nativeChatScrollerEnabled
        // Always sync render-suspension state on appear — clears crash-while-suspended
        // localStorage so the web never starts suspended when native chat is off.
        bridge.evaluateJavaScript("window.__ripulSetHostRenderSuspended?.(\(on))")
        if on { bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(true, 'debug', null, \(NativeChatMessageStore.forwardingFeaturesJSON))") }
    }

    public var body: some View {
        let _ = ChatSlideProbe.markBody("AgentView") { Self._printChanges() }
        let _ = voiceModeTick
        let step1 = ZStack(alignment: .top) {
            #if os(iOS)
            (colorScheme == .dark ? Color.ripul(system: .black) : Color.ripul(system: .white))
                .ignoresSafeArea(edges: .top)
            #else
            Color.clear
            #endif

            #if os(macOS)
            if let page { AgentPageView(page: page) }
            #endif
            if let config = readyConfig, !showsOwnedPage {
                #if os(iOS)
                GeometryReader { viewport in
                    FoldAwareAgentWebView(configuration: config, bridge: bridge,
                                          openNavigationInset: webKeyboardNavigationInset,
                                          fold: composerFold,
                                          keyboardRestingDrop: composerRestingDrop,
                                          suppressScrollEdgeEffects: pageCoveredByNativeChat)
                        // Pin the viewport before UIKit translates its content.
                        .frame(width: viewport.size.width, height: viewport.size.height)
                }
                // Native layout owns horizontal avoidance, including split chat.
                // The stationary container extends beneath vertical chrome.
                .ignoresSafeArea(.container, edges: configuration.respectsContainerSafeArea ? [] : .vertical)
                .ignoresSafeArea(.keyboard, edges: configuration.suppressNativeChatInput ? [] : .all)
                // Under a native chat the page is covered, and no finger reaches it; every
                // touch on the chat searched it and its views all the same.
                .allowsHitTesting(!pageCoveredByNativeChat || !NativeChatPerformance.isEnabled(.quietPageUnderChat))
                #else
                AgentWebView(configuration: config, bridge: bridge)
                #endif
            }

            // Native chat scroller: drawn OVER the WKWebView (which stays mounted
            // for comms) and UNDER the masthead, top bar, and ChatComposer overlay.
            if bridge.nativeChatScrollerEnabled, readyConfig != nil {
                NativeChatHost(
                    store: bridge.nativeChat,
                    bridge: bridge,
                    topInset: nativeScrollerTopInset,
                    bottomInset: nativeScrollerBottomInset(folded: false),
                    foldedBottomInset: nativeScrollerBottomInset(folded: true),
                    fold: composerFold,
                    clearance: keyboardReadByHost ? nativeScrollerClearance : nil
                )
                    .equatable()
                    .background(nativeScrollerBackground)
                    #if os(iOS)
                    .ignoresSafeArea(.container, edges: configuration.respectsContainerSafeArea ? [] : .vertical)
                    .ignoresSafeArea(.keyboard)
                    #endif
                #if os(iOS)
                RoomTopicsOverlayView(
                    bridge: bridge,
                    topInset: nativeScrollerTopInset,
                    bottomInset: nativeScrollerBottomInset(folded: false),
                    tokenProvider: tokenProvider
                )
                .ignoresSafeArea(.container, edges: configuration.respectsContainerSafeArea ? [] : .vertical)
                .ignoresSafeArea(.keyboard)
                #endif
            }

            #if os(iOS)
            if !configuration.hostRendersMasthead, let config = bridge.mastheadConfig {
                GlassMastheadView(config: config)
                    .contentShape(Capsule())
                    .onLongPressGesture(minimumDuration: 0.6) {
                        bridge.wantsShowConsoleLogs = true
                    }
                    .padding(.horizontal, 12)
                    .topChromeExclusion(configuration.respectsContainerSafeArea ? WindowTopChromeClearance() : nativeScrollerTopChrome)
                    .padding(.top, (configuration.respectsContainerSafeArea ? 0 : nativeScrollerTopChrome.top) + (config.topOffset ?? 4))
                    .ignoresSafeArea(.container, edges: configuration.respectsContainerSafeArea ? [] : .vertical)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            #endif

            if let topBar {
                topBar(bridge)
            }

        }
        #if os(iOS)
        .background(WindowTopChrome { setNativeScrollerTopChrome($0) })
        .animation(.spring(duration: 0.3), value: bridge.mastheadConfig != nil)
        #endif
        .modifier(VoiceModeWatch(controller: voiceMode, tokenProvider: tokenProvider))
        .onReceive(voiceMode.objectWillChange) { _ in
            if !NativeChatPerformance.isEnabled(.voiceModeLeaf) { voiceModeTick &+= 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: DeviceSpeechCredentials.changed)) { _ in voiceMode.stop() }
        .onReceive(NotificationCenter.default.publisher(for: SecureInputProtection.began)) { _ in voiceMode.stop() }
        // perf-ok: one stop event per explicit Siri request, no polling.
        .onReceive(NotificationCenter.default.publisher(for: RipulVoiceModeRequest.stopNotification)) { _ in voiceMode.stop() }
        .onRipulVoiceModeRequest(isConnected: bridge.isConnected) { honorVoiceModeRequest() }
        .screenShownTracker(shownBox, policy: .never, renders: $shownRenders) { shown in
            if shown { applyHeldGeometry() }
        }
        #if os(iOS)
        .keyboardFollowsScreenShown(keyboard)
        // With the host reading the keyboard, this body never follows it.
        .onAppear { keyboard.isMuted = keyboardReadByHost }
        #endif
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .background(SizeTransitionReader(onTransition: { [heldGeometry] _, _ in
            guard NativeChatPerformance.isEnabled(.turnSettlesChatChromeOnce) else { return nil }
            heldGeometry.turning = true
            return {
                heldGeometry.turning = false
                applyHeldGeometry()
            }
        }))
        #endif
        .onChange(of: bridge.nativeChatScrollerEnabled) { on in
            if bridge.scrollButton.isScrolling {
                bridge.scrollButton.set(isScrolling: false, reason: "rendererHandoff")
            }
            if !on, let snapshot = bridge.nativeChat.captureLiveScrollSnapshot?() ?? bridge.nativeChat.lastScrollSnapshot {
                let dict: [String: Any] = [
                    "chatId": snapshot.chatId,
                    "rowId": snapshot.webRowId as Any,
                    "offset": Double(snapshot.offset),
                    "following": snapshot.following,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: dict),
                   let json = String(data: data, encoding: .utf8) {
                    bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(false, 'debug', \(json))")
                } else {
                    bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(false, 'debug')")
                }
            } else {
                if on {
                    bridge.nativeChat.markAwaitingWebToggleRestore()
                }
                bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(\(on), 'debug', null, \(NativeChatMessageStore.forwardingFeaturesJSON))")
            }
            // Suspend/restore the web chat render tree so MessagePipeline + React
            // reconciliation stop when native is rendering. Comms (relay, eventBus,
            // ChatActionsManager) stay alive — only the DOM render is paused.
            bridge.evaluateJavaScript("window.__ripulSetHostRenderSuspended?.(\(on))")
        }
        .onChange(of: bridge.isConnected) { connected in
            guard connected else { return }
            let on = bridge.nativeChatScrollerEnabled
            bridge.evaluateJavaScript("window.__ripulSetHostRenderSuspended?.(\(on))")
            if on { bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(true, 'debug', null, \(NativeChatMessageStore.forwardingFeaturesJSON))") }
        }
        .onChange(of: bridge.currentSourceChatId) { _ in
            guard bridge.nativeChatScrollerEnabled else { return }
            bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(true, 'debug', null, \(NativeChatMessageStore.forwardingFeaturesJSON))")
        }
        // Settings > Debug > Native Chat Performance: the page takes a change of
        // lean forwarding at once (it backfills the chat in the other mode).
        .onReceive(NotificationCenter.default.publisher(for: NativeChatPerformance.changed)) { _ in
            guard bridge.nativeChatScrollerEnabled else { return }
            bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(true, 'debug', null, \(NativeChatMessageStore.forwardingFeaturesJSON))")
        }
        .onAppear(perform: handleAppear)
        .overlay(alignment: .bottom) {
            if !bridge.fileViewerExpanded && !bridge.artefactPageExpanded && bridge.currentPageContext.showNativeChatInput && !hidesNativeChatInput {
                // Leaf-isolated composer: owns the chat text state so typing
                // re-renders ONLY this child, never AgentView.body (which hosts the
                // WKWebView, the top bar, and reads many bridge.* properties).
                ChatComposer(
                    bridge: bridge,
                    composerActionStore: bridge.composerActions,
                    composerGoalStore: bridge.composerGoals,
                    trainyardPanelStore: bridge.trainyardPanel,
                    turnState: NativeChatPerformance.isEnabled(.composerTurnLeaf) ? .inert : bridge.turnState.flags,
                    liveTurnState: bridge.turnState.flags,
                    contextOptions: configuration.composerContexts,
                    defaultShowContextPicker: configuration.standalone || bridge.audience == .developer,
                    tokenProvider: tokenProvider,
                    onEnterVoiceMode: { [weak bridge] utterance in
                        guard let bridge else { return false }
                        // A site key's voice profile can switch hands-free mode
                        // off; a second long-press while a session is live is
                        // ignored. Either way the composer keeps its text.
                        guard SpeechPreferences.voiceModeEnabled, !voiceMode.isActive else { return false }
                        voiceMode.start(
                            bridge: bridge,
                            tokenProvider: tokenProvider,
                            initialUtterance: utterance.isEmpty ? nil : utterance
                        )
                        return true
                    },
                    messageHistory: messageHistory,
                    bottomInset: composerContentBottomInset,
                    onQuickCommands: { showingQuickCommands = true },
                    onDebugCommands: { showingDebugCommands = true },
                    onShowConsoleLogs: { showingConsoleLogs = true },
                    onHeightChange: updateComposerHeight
                )
                // Redrawn for its own inputs, not every time this body runs
                // (`NativeChatPerformance.composerSkipsParent`).
                .equatable()
                .modifier(KeyboardAttachedOverlayModifier(onHeightChange: updateComposerHeight,
                                                          onRestingDropChange: updateComposerRestingDrop,
                                                          onRestingLiftChange: updateComposerRestingLift,
                                                          reachesBottomEdge: composerRestingDrop > 0,
                                                          ignoresChromeWhenOffTab: true))
            }
        }
        // Hands-free voice mode — attached AFTER the composer overlay so it
        // stacks above it (modifier overlays ignore in-ZStack zIndex; the
        // full-screen X was previously buried under the chat box).
        // Presentation per user preference: immersive orb, or a docked pill
        // that keeps the chat + composer visible.
        .overlay {
            VoiceModeLayer(controller: voiceMode, bridge: bridge, tokenProvider: tokenProvider)
        }
        #if os(iOS)
        .ignoresSafeArea(.keyboard, edges: configuration.suppressNativeChatInput ? [] : .all)
        #endif

        return step1
        .onChange(of: bridge.currentPageContext) { context in
            if !context.showNativeChatInput || hidesNativeChatInput {
                bridge.setNativeChatInputHeight(0)
            } else {
                updateWebBottomPadding()
            }
        }
        .onChange(of: bridge.suppressNativeChatInput) { suppressed in
            if suppressed || configuration.suppressNativeChatInput {
                bridge.setNativeChatInputHeight(0)
            } else if bridge.currentPageContext.showNativeChatInput {
                updateWebBottomPadding()
            }
        }
        .modifier(ComposerClearanceObserver(
            onClearance: updateComposerClearance,
            onCollapsed: updateComposerCollapsed,
            onOffTabChanged: { offTab in
                if !offTab { applyHeldGeometry() }
            }
        ))
        .onChange(of: colorScheme) { newScheme in
            let theme: AgentTheme = newScheme == .dark ? .dark : .light
            bridge.setTheme(theme)
        }
        .modifier(MinimizeRequest(bridge: bridge, onMinimize: onMinimize))
        .onChange(of: bridge.wantsShowConsoleLogs) { wants in
            if wants {
                showingConsoleLogs = true
                bridge.wantsShowConsoleLogs = false
            }
        }
        .onChange(of: bridge.wantsShowViewInspector) { wants in
            if wants {
                bridge.showInspector()
                bridge.wantsShowViewInspector = false
            }
        }
        .ripulSheet(isPresented: $showingQuickCommands) {
            QuickCommandsSheet(bridge: bridge)
        }
        .ripulSheet(isPresented: $showingDebugCommands) {
            QuickCommandsSheet(bridge: bridge, debugMode: true)
        }
        #if os(iOS)
        .ripulSheet(isPresented: $showingConsoleLogs) {
            NavigationStack {
                ConsoleLogViewer(bridge: bridge)
                    .navigationTitle("Console Logs")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingConsoleLogs = false }
                        }
                    }
            }
        }
        #endif
        .ripulSheet(item: Binding(get: { bridge.pendingFileView }, set: { bridge.pendingFileView = $0 })) { request in
            FileViewerSheet(request: request)
        }
        .modifier(ToolCallDetailsPresenter(store: bridge.toolCallDetails, onDismiss: { requestId in
            bridge.send([
                "type": "agent-framework:toolCallDetails:dismissed",
                "requestId": requestId,
            ])
        }, onViewSimulator: simulatorPreviewAction))
        // Unless the host app shows them over its whole window (`ripulPreviewPanels`).
        .modifier(SimulatorPreviewPresenter(bridge: bridge, shown: !previewPanelsAtWindow))
        .modifier(BrowserPreviewPresenter(bridge: bridge, shown: !previewPanelsAtWindow))
        .task(id: bridge.startupPreparationGeneration) {
            if !skipBridgeSetup {
                bridge.searchClickDelegate = searchClickDelegate
                bridge.linkOpenDelegate = linkOpenDelegate
            }

            // Once is enough. The web view reads its configuration when it is
            // made and never again, and a tab's `.task` runs every time the tab
            // is selected: each return to the agent tab prepared the
            // configuration again, re-ran this view for a value nothing reads,
            // and asked the server to validate the site key again
            // (`AgentView: __readyConfig changed`, 11 October 2026).
            guard readyConfig == nil else { return }

            // An owned page was configured by whoever built it.
            if showsOwnedPage {
                readyConfig = configuration
                return
            }
            var config = configuration
            if config.standalone {
                do {
                    config.baseURL = try await BundledAgentRuntime.shared.start()
                    config.siteKey = nil; config.sessionToken = nil; config.siteKeyConfig = nil
                    config.clerkContextId = nil
                } catch {
                    bridge.loadError = error.localizedDescription
                    return
                }
            }
            if let siteKey = config.siteKey, config.siteKeyConfig == nil {
                let baseURL = config.baseURL
                if let cached = SiteKeyValidator.cachedResult(siteKey: siteKey, baseURL: baseURL) {
                    // WARM LAUNCH: do not hold the web view for a network
                    // round-trip (measured 3.7s on iPhone cold start). Hand the
                    // web the cached pair only while the token is fresh — the
                    // web treats token+config as pre-validated and skips its
                    // own validate. With a stale token pass NOTHING: the web
                    // then validates itself, in parallel with its own boot,
                    // which is still ~3.7s sooner than validating here first.
                    if cached.tokenFresh, let token = cached.result.sessionToken {
                        config.sessionToken = token
                        config.siteKeyConfig = cached.result.configJSON
                    }
                    NSLog("[SiteKeyValidator] launch cache hit (age %.0fs, tokenFresh %@) — starting web view now, revalidating in background",
                          cached.ageSeconds, cached.tokenFresh ? "true" : "false")
                    // Refresh the cache for the next launch. readyConfig is NOT
                    // touched afterwards — a reload here would undo the win.
                    let validationOrigin = config.validationOrigin
                    Task.detached(priority: .utility) {
                        _ = await SiteKeyValidator.validate(siteKey: siteKey, baseURL: baseURL, origin: validationOrigin)
                    }
                } else {
                    // FIRST LAUNCH (no cache yet): validate first, as before.
                    let result = await SiteKeyValidator.validate(
                        siteKey: siteKey, baseURL: baseURL, origin: config.validationOrigin
                    )
                    if let token = result.sessionToken {
                        config.sessionToken = token
                    }
                    config.siteKeyConfig = result.configJSON
                }
            }
            readyConfig = config
        }
    }

    // MARK: - Chat Input

    private var hidesNativeChatInput: Bool {
        configuration.suppressNativeChatInput || bridge.suppressNativeChatInput
    }

    #if os(iOS)
    /// Embedded containers already own their keyboard avoidance. UIKit checks
    /// native composer focus when the keyboard notification arrives. The inset with
    /// the composer open: `FoldAwareAgentWebView` takes it to 0 while folded.
    private var webKeyboardNavigationInset: CGFloat? {
        guard !configuration.respectsContainerSafeArea,
              bridge.currentPageContext.showNativeChatInput, !hidesNativeChatInput else { return nil }
        return chatNavigationInset
    }
    #endif

    /// iOS spacing and movement belong to the UIKit keyboard attachment.
    private var composerContentBottomInset: CGFloat {
        #if os(iOS)
        return 0
        #else
        return 8
        #endif
    }

    /// True when the chat holds geometry for later: behind another tab
    /// (`hiddenChatHoldsGeometry`), or while the window changes size (`turnSettlesChatChromeOnce`).
    private var holdsGeometry: Bool {
        (!shownBox.shown && NativeChatPerformance.isEnabled(.hiddenChatHoldsGeometry))
            || (heldGeometry.turning && NativeChatPerformance.isEnabled(.turnSettlesChatChromeOnce))
    }

    #if os(iOS)
    private func setNativeScrollerTopChrome(_ chrome: WindowTopChromeClearance) {
        if holdsGeometry { heldGeometry.topChrome = chrome; return }
        if nativeScrollerTopChrome != chrome { HostLayoutTimer.step("chat topChrome \(Int(chrome.top))/\(Int(chrome.safeTop))") }
        nativeScrollerTopChrome = chrome
    }
    #endif

    /// Shown again: what arrived while hidden, applied at once.
    private func applyHeldGeometry() {
        let held = heldGeometry
        #if os(iOS)
        if let chrome = held.topChrome { held.topChrome = nil; nativeScrollerTopChrome = chrome }
        #endif
        if let inset = held.navigationInset { held.navigationInset = nil; updateComposerClearance(inset) }
        if let lift = held.restingLift { held.restingLift = nil; updateComposerRestingLift(lift) }
        if let drop = held.restingDrop { held.restingDrop = nil; updateComposerRestingDrop(drop) }
        if let collapsed = held.collapsed { held.collapsed = nil; updateComposerCollapsed(collapsed) }
    }

    private func updateComposerClearance(_ inset: CGFloat) {
        if holdsGeometry { heldGeometry.navigationInset = inset; return }
        guard chatNavigationInset != inset else { return }
        HostLayoutTimer.step("chat navInset \(Int(chatNavigationInset))->\(Int(inset))")
        chatNavigationInset = inset
        if bridge.currentPageContext.showNativeChatInput && !hidesNativeChatInput {
            updateWebBottomPadding(navigationInset: inset)
        }
    }

    private func updateComposerCollapsed(_ collapsed: Bool) {
        // Never animate composer-fold clearance or run web bottom-padding JS while this
        // chat is hidden behind another tab (`!shownBox.shown` or `ChatOwnLayer` off-tab).
        if !shownBox.shown || ComposerChromeRest.offTab || holdsGeometry {
            heldGeometry.collapsed = collapsed
            return
        }
        guard composerFold.collapsed != collapsed else { return }
        if collapsed {
            withAnimation(.easeOut(duration: 0.25)) { composerFold.collapsed = collapsed }
        } else {
            composerFold.collapsed = collapsed
        }
        if bridge.currentPageContext.showNativeChatInput && !hidesNativeChatInput {
            updateWebBottomPadding()
        }
    }

    private func updateComposerHeight(_ height: CGFloat) {
        guard height > 0 else { return }
        if height != chatInputMeasuredHeight { HostLayoutTimer.step("composer height \(Int(chatInputMeasuredHeight))->\(Int(height))") }
        if height < chatInputMeasuredHeight {
            // The composer collapsing as a sent message of several lines clears it: the
            // chat comes down into the space on a curve. Set plainly, its content shrank
            // in one step and SwiftUI moved a chat at its end down by the whole drop at
            // once (Peter, 5 November 2026).
            withAnimation(.easeOut(duration: 0.25)) { chatInputMeasuredHeight = height }
        } else {
            chatInputMeasuredHeight = height
        }
        updateWebBottomPadding(inputHeight: height)
    }

    private func updateComposerRestingDrop(_ drop: CGFloat) {
        if holdsGeometry { heldGeometry.restingDrop = drop; return }
        guard composerRestingDrop != drop else { return }
        HostLayoutTimer.step("composer drop \(Int(composerRestingDrop))->\(Int(drop))")
        composerRestingDrop = drop
        if bridge.currentPageContext.showNativeChatInput && !hidesNativeChatInput {
            updateWebBottomPadding()
        }
    }

    private func updateComposerRestingLift(_ lift: CGFloat) {
        if holdsGeometry { heldGeometry.restingLift = lift; return }
        guard composerRestingLift != lift else { return }
        HostLayoutTimer.step("composer lift \(Int(composerRestingLift))->\(Int(lift))")
        composerRestingLift = lift
        if bridge.currentPageContext.showNativeChatInput && !hidesNativeChatInput {
            updateWebBottomPadding()
        }
    }

    /// Top inset for the native scroller so its first message clears the bar
    /// floating over it. Like the web view, the scroller starts at the window's
    /// top (the chat column extends under the status bar), so on iOS it clears
    /// what the web chat's `--native-header-height` does
    /// (AgentBridge.updateNativeHeaderHeight): the window's top clearance and
    /// the bar's 44pt row, and a masthead below it. A flat 48 left the first
    /// message under the bar on every iPhone.
    private var nativeScrollerTopInset: CGFloat {
        #if os(iOS)
        return AgentViewTopClearance.scrollerTopInset(
            hostRendersMasthead: configuration.hostRendersMasthead,
            respectsContainerSafeArea: configuration.respectsContainerSafeArea,
            hasTopBar: topBar != nil,
            topChromeTop: nativeScrollerTopChrome.top,
            topChromeSafeTop: nativeScrollerTopChrome.safeTop,
            topBarOuterHeight: GlassTopBarLayout.outerBarHeight,
            masthead: bridge.mastheadConfig
        )
        #else
        return topBar != nil ? GlassTopBarLayout.compactHeight : 0
        #endif
    }

    /// Bottom inset for the native scroller so its last message clears the reused
    /// ChatComposer (which sits below it). Mirrors `updateWebBottomPadding`:
    /// measured input height + resting inset + an 8pt gap above the composer.
    /// Both the open and the folded clearance go to the chat, which reads the fold
    /// itself (`NativeChatHost`).
    /// `keyboardReadByChatHost`: the keyboard is read by the chat's host, not this body, so a
    /// keyboard rise runs that leaf alone and leaves the composer's root as it is. Read once.
    private let keyboardReadByHost = NativeChatPerformance.isEnabled(.keyboardReadByChatHost)

    /// What the chat's host needs to add the keyboard to its clearance itself
    /// (`keyboardReadByChatHost`): the same terms as `nativeScrollerBottomInset`, at rest.
    private var nativeScrollerClearance: NativeChatClearanceInputs {
        #if os(iOS)
        let windowSafe = bridge.hostingWindow?.safeAreaInsets.bottom ?? 0
        let contained = configuration.respectsContainerSafeArea
        return NativeChatClearanceInputs(
            inputHeight: chatInputMeasuredHeight, navigationInset: chatNavigationInset,
            restingSafeBottom: contained ? 0 : max(0, windowSafe - composerRestingDrop) + composerRestingLift,
            keyboardSafeBottom: contained ? 0 : max(0, windowSafe),
            followsKeyboard: !contained)
        #else
        return NativeChatClearanceInputs(inputHeight: chatInputMeasuredHeight, navigationInset: chatNavigationInset,
                                         restingSafeBottom: 0, keyboardSafeBottom: 0, followsKeyboard: false)
        #endif
    }

    private func nativeScrollerBottomInset(folded: Bool) -> CGFloat {
        #if os(iOS)
        // With the keyboard up the composer stands on the keyboard, not at rest. At
        // rest it stands on its own view's safe area, which over the open Duo's tab
        // bar is higher than the window's (`composerRestingLift`): measured from the
        // window's, the last message sat on the composer (Peter, 5 November 2026).
        let drop = keyboard.height > 0 ? 0 : composerRestingDrop
        let lift = keyboard.height > 0 ? 0 : composerRestingLift
        let safeBottom = configuration.respectsContainerSafeArea ? 0
            : max(0, (bridge.hostingWindow?.safeAreaInsets.bottom ?? 0) - drop) + lift
        return ComposerContentLayout.bottomClearance(inputHeight: chatInputMeasuredHeight,
            navigationInset: chatNavigationInset, safeBottom: safeBottom,
            keyboardHeight: configuration.respectsContainerSafeArea ? 0 : keyboard.height,
            collapsed: keyboard.height == 0 && folded)
        #else
        return ComposerContentLayout.bottomClearance(inputHeight: chatInputMeasuredHeight,
            navigationInset: chatNavigationInset, safeBottom: 0)
        #endif
    }

    /// Opaque backing so the native scroller fully covers the web-rendered chat,
    /// honouring site-key canvas colours when configured.
    private var nativeScrollerBackground: some View {
        (Color(cssColor: bridge.chatPresentation.effectiveCanvasBackgroundHex) ?? Color.ripul(.canvas))
            .ignoresSafeArea()
    }

    /// The plain chat drawn natively over the page, which then shows nothing a finger
    /// can reach. The page's own full screens (a file, an artefact) are left as they are.
    private var pageCoveredByNativeChat: Bool {
        bridge.nativeChatScrollerEnabled && bridge.currentPageContext.showNativeChatInput
            && !bridge.fileViewerExpanded && !bridge.artefactPageExpanded
    }

    private func updateWebBottomPadding(inputHeight: CGFloat? = nil, navigationInset: CGFloat? = nil) {
        let measuredHeight = inputHeight ?? chatInputMeasuredHeight
        guard measuredHeight > 0 else { return }
        let safeBottom: CGFloat
        #if os(iOS)
        safeBottom = configuration.respectsContainerSafeArea ? 0
            : max(0, (bridge.hostingWindow?.safeAreaInsets.bottom ?? 0) - composerRestingDrop) + composerRestingLift
        #else
        safeBottom = 0
        #endif
        let totalHeight = Int(ceil(ComposerContentLayout.bottomClearance(inputHeight: measuredHeight,
            navigationInset: navigationInset ?? chatNavigationInset, safeBottom: safeBottom,
            collapsed: composerFold.collapsed)))
        #if DEBUG
        bridge.handleConsoleLog("LOG: [ComposerInset] body=\(measuredHeight) navigation=\(navigationInset ?? chatNavigationInset) safeBottom=\(safeBottom) collapsed=\(composerFold.collapsed) total=\(totalHeight)")
        #endif
        bridge.setNativeChatInputHeight(totalHeight)
    }

}

// MARK: - Convenience inits without top bar

@available(iOS 16.0, macOS 14.0, *)
public extension AgentView where TopBar == EmptyView {
    /// Creates an AgentView with no top bar, managing its own bridge.
    /// - Parameter registry: the host's tool registry; the view's `.endUser`
    ///   bridge exposes its endUser-tagged entries. Omit for a toolless view.
    init(
        configuration: AgentConfiguration,
        registry: RipulToolRegistry? = nil,
        searchClickDelegate: SearchClickDelegate? = nil,
        linkOpenDelegate: LinkOpenDelegate? = nil,
        onMinimize: (() -> Void)? = nil
    ) {
        self.configuration = configuration
        self.searchClickDelegate = searchClickDelegate
        self.linkOpenDelegate = linkOpenDelegate
        self.onMinimize = onMinimize
        self.topBar = nil
        let ownedBridge = AgentBridge(registry: registry ?? RipulToolRegistry())
        ownedBridge.nativeChatScrollerEnabled = configuration.useNativeRenderer
        self._bridgeOwner = StateObject(wrappedValue: UnobservedOwner(ownedBridge))
        self.skipBridgeSetup = false
    }

    /// Creates an AgentView with no top bar, using an externally-managed bridge.
    init(
        configuration: AgentConfiguration,
        bridge: AgentBridge,
        onMinimize: (() -> Void)? = nil
    ) {
        self.configuration = configuration
        self.searchClickDelegate = nil
        self.linkOpenDelegate = nil
        self.onMinimize = onMinimize
        self.topBar = nil
        self._bridgeOwner = StateObject(wrappedValue: UnobservedOwner(bridge))
        self.skipBridgeSetup = true
    }
}

// MARK: - Top clearance helper

enum AgentViewTopClearance {
    /// Top inset for the native chat scroller and welcome view so the first
    /// message clears any floating top bar and/or `GlassMastheadView`
    /// (including a custom `mastheadTopOffset`).
    static func scrollerTopInset(
        hostRendersMasthead: Bool,
        respectsContainerSafeArea: Bool,
        hasTopBar: Bool,
        topChromeTop: CGFloat,
        topChromeSafeTop: CGFloat,
        topBarOuterHeight: CGFloat,
        masthead: MastheadConfig?
    ) -> CGFloat {
        guard !hostRendersMasthead else { return 0 }
        let mastheadSpan = masthead.map { ($0.topOffset ?? 4) + ($0.height ?? 48) + 12 } ?? 0
        if respectsContainerSafeArea {
            return mastheadSpan
        }
        let barHeight: CGFloat = hasTopBar ? topBarOuterHeight : 0
        let baseClearance = max(topChromeTop + barHeight, topChromeSafeTop)
        if hasTopBar {
            return baseClearance + mastheadSpan
        }
        return max(baseClearance, topChromeTop + mastheadSpan)
    }
}

// MARK: - Native chat host

/// The native chat, redrawn only when what it is given changes. AgentView's
/// body runs again for its own state (the keyboard, the composer's height,
/// voice mode, the chrome), and each run built a new `NativeChatView`, whose
/// body then ran in full. The chat follows its store by itself.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatHost: View, Equatable {
    let store: NativeChatMessageStore
    let bridge: AgentBridge
    let topInset: CGFloat
    /// The clearance with the composer open, and folded to its pill; the chat reads
    /// which one applies from `fold` itself.
    let bottomInset: CGFloat
    let foldedBottomInset: CGFloat
    let fold: ComposerFoldState
    /// With `keyboardReadByChatHost`, the clearance's terms at rest: the host adds the keyboard.
    var clearance: NativeChatClearanceInputs? = nil

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.bridge === rhs.bridge && lhs.fold === rhs.fold
            && lhs.topInset == rhs.topInset && lhs.bottomInset == rhs.bottomInset
            && lhs.foldedBottomInset == rhs.foldedBottomInset && lhs.clearance == rhs.clearance
    }

    var body: some View {
        #if os(iOS)
        if let clearance {
            KeyboardClearanceChat(store: store, bridge: bridge, topInset: topInset, fold: fold, clearance: clearance)
        } else {
            NativeChatView(store: store, bridge: bridge, topInset: topInset, bottomInset: bottomInset,
                           foldedBottomInset: foldedBottomInset, fold: fold)
        }
        #else
        NativeChatView(store: store, bridge: bridge, topInset: topInset, bottomInset: bottomInset,
                       foldedBottomInset: foldedBottomInset, fold: fold)
        #endif
    }
}

/// The terms of the chat's bottom clearance at rest (`keyboardReadByChatHost`).
struct NativeChatClearanceInputs: Equatable {
    var inputHeight: CGFloat
    var navigationInset: CGFloat
    /// The safe bottom with the composer resting (its drop and lift applied).
    var restingSafeBottom: CGFloat
    /// The safe bottom with the keyboard up, the composer standing on it.
    var keyboardSafeBottom: CGFloat
    var followsKeyboard: Bool

    func bottomInset(keyboard: CGFloat, folded: Bool) -> CGFloat {
        let up = followsKeyboard && keyboard > 0
        return ComposerContentLayout.bottomClearance(inputHeight: inputHeight, navigationInset: navigationInset,
                                                    safeBottom: up ? keyboardSafeBottom : restingSafeBottom,
                                                    keyboardHeight: followsKeyboard ? keyboard : 0,
                                                    collapsed: !up && folded)
    }
}

#if os(iOS)
/// The chat with its clearance following the keyboard here, the only view that observes it
/// (`keyboardReadByChatHost`). On Peter's Duo each keyboard rise ran `AgentView`'s body 5 to 14
/// times through its own keyboard observer, each replacing the composer's root
/// (22 November 2026).
private struct KeyboardClearanceChat: View {
    let store: NativeChatMessageStore
    let bridge: AgentBridge
    let topInset: CGFloat
    let fold: ComposerFoldState
    let clearance: NativeChatClearanceInputs
    @StateObject private var keyboard = KeyboardObserver()

    var body: some View {
        NativeChatView(store: store, bridge: bridge, topInset: topInset,
                       bottomInset: clearance.bottomInset(keyboard: keyboard.height, folded: false),
                       foldedBottomInset: clearance.bottomInset(keyboard: keyboard.height, folded: true), fold: fold)
            .keyboardFollowsScreenShown(keyboard)
    }
}
#endif

/// Whether the composer is folded to its pill. Kept out of `AgentView`'s body and
/// `NativeChatView`'s: the composer folds as the chat scrolls away from its end and
/// unfolds as it comes back, and each ran both bodies in full (a 21 ms frame mid-fling
/// on Peter's Duo, `AgentView.body` named in it, 9 November 2026). The views that draw
/// with it read it: the chat list's clearance (`OwnedListClearance`) and the page's
/// keyboard inset.
@MainActor
@Observable
final class ComposerFoldState {
    var collapsed = false
}

#if os(iOS)
/// The page's web view, its keyboard navigation inset taken to 0 while the composer is
/// folded: read here so a fold does not run `AgentView`'s body.
@available(iOS 16.0, *)
private struct FoldAwareAgentWebView: View {
    let configuration: AgentConfiguration
    let bridge: AgentBridge
    let openNavigationInset: CGFloat?
    let fold: ComposerFoldState
    let keyboardRestingDrop: CGFloat
    let suppressScrollEdgeEffects: Bool

    var body: some View {
        AgentWebView(configuration: configuration, bridge: bridge,
                     keyboardNavigationInset: openNavigationInset.map { fold.collapsed ? 0 : $0 },
                     keyboardRestingDrop: keyboardRestingDrop,
                     suppressScrollEdgeEffects: suppressScrollEdgeEffects)
    }
}
#endif

// MARK: - ChatComposer
//
// Leaf-isolated chat composer. Owns the chat text / attachments /
// addressed-participants state so that a keystroke re-renders ONLY this view —
// not AgentView.body, which hosts the WKWebView, the top bar, and reads many
// bridge.* properties. Previously this state lived on AgentView, so every
// keystroke invalidated the whole body and re-rasterised the glass composer,
// spiking CPU. Same pattern AgentView already uses for the scroll button.
/// The room's typing indicator pill, read here so that a room's typing activity redraws
/// this view alone (`NativeChatPerformance.composerRoomQuiet`).
@available(iOS 16.0, macOS 14.0, *)
private struct ConversationTypingIndicatorLeaf: View {
    @Environment(\.scenePhase) private var scenePhase
    let bridge: AgentBridge

    var body: some View {
        RipulConversationTypingPill(
            typingLabel: scenePhase == .active ? bridge.conversationTypingLabel(for: bridge.currentSourceChatId) : ""
        )
    }
}

/// What the agent view takes from voice mode, observed here and not in the view's own body:
/// the slide of the screen as a session starts or ends, telling a panel elsewhere that the
/// microphone is live, and the microphone warning.
@available(iOS 16.0, macOS 14.0, *)
private struct VoiceModeWatch: ViewModifier {
    @ObservedObject var controller: VoiceModeController
    let tokenProvider: (() -> String?)?

    func body(content: Content) -> some View {
        content
            .animation(.easeInOut(duration: 0.25), value: controller.isActive)
            // So a panel outside this view can show that the microphone is live.
            .onChange(of: controller.isActive) { active in
                if active {
                    VoiceModePresence.shared.began(controller, tokenProvider: tokenProvider)
                } else {
                    VoiceModePresence.shared.ended(controller)
                }
            }
            .modifier(SpeechInputWarningModifier(message: $controller.microphoneWarning))
    }
}

/// Voice mode's panel or full-screen overlay over the chat, observing the controller itself.
@available(iOS 16.0, macOS 14.0, *)
private struct VoiceModeLayer: View {
    @ObservedObject var controller: VoiceModeController
    let bridge: AgentBridge
    let tokenProvider: (() -> String?)?

    var body: some View {
        if controller.isActive {
            // Controller state, not the preference — the preference only
            // chooses how a session opens, and the overlay's minimise /
            // expand controls move it afterwards.
            if controller.presentation == .compact {
                // A host that floats the panel over every screen draws it
                // there; drawn here as well it would be two.
                if !VoiceModePresence.shared.floats {
                    VStack {
                        Spacer()
                        VoiceModeCompactPanel(controller: controller, tokenProvider: tokenProvider)
                            .padding(.bottom, 92)
                    }
                    .transition(.opacity)
                }
            } else {
                VoiceModeOverlay(controller: controller, bridge: bridge, tokenProvider: tokenProvider)
                    .transition(.opacity)
            }
        }
    }
}

/// The composer's inputs compared, its callbacks left out: they reach the agent view's own
/// state and stay valid from one body to the next.
///
/// Without this every run of `AgentView.body` redrew the composer and its input as a new
/// copy of themselves. Peter's Duo, in a busy minute in Central Command (18 November 2026),
/// ran `AgentView.body` 53 times and the composer 64, every sampled cause "@self changed".
/// With `NativeChatPerformance.composerSkipsParent` off, never equal, as before.
@available(iOS 16.0, macOS 14.0, *)
extension ChatComposer: Equatable {
    nonisolated static func == (lhs: ChatComposer, rhs: ChatComposer) -> Bool {
        // Off the main thread SwiftUI may compare too: unequal, and the body runs on main.
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            guard NativeChatPerformance.isEnabled(.composerSkipsParent) else { return false }
            return lhs.bridge === rhs.bridge
                && lhs.composerActionStore === rhs.composerActionStore
                && lhs.composerGoalStore === rhs.composerGoalStore
                && lhs.trainyardPanelStore === rhs.trainyardPanelStore
                && lhs.turnState === rhs.turnState
                && lhs.messageHistory === rhs.messageHistory
                && lhs.bottomInset == rhs.bottomInset
                && lhs.contextOptions.map(\.id) == rhs.contextOptions.map(\.id)
                && lhs.contextOptions.map(\.title) == rhs.contextOptions.map(\.title)
                && lhs.defaultShowContextPicker == rhs.defaultShowContextPicker
                && (lhs.tokenProvider == nil) == (rhs.tokenProvider == nil)
                && (lhs.onEnterVoiceMode == nil) == (rhs.onEnterVoiceMode == nil)
        }
    }
}

/// Follows the agent's turn flags for the composer's input alone (`composerTurnLeaf`).
@available(iOS 16.0, macOS 14.0, *)
private struct TurnFlagsReader<Content: View>: View {
    @ObservedObject var flags: RipulAgentTurnFlags
    @ViewBuilder let content: (Bool, Bool, Bool) -> Content

    var body: some View { content(flags.isRunning, flags.isPaused, flags.isAwaitingQuestion) }
}

extension RipulAgentTurnFlags {
    /// Never changes: what `ChatComposer` observes when its input reads the flags itself.
    @MainActor static let inert = RipulAgentTurnFlags()
}

@available(iOS 16.0, macOS 14.0, *)
private struct ChatComposer: View {
    // Nothing of the bars' fold is read here: `composerCollapse` changes in every frame
    // of a fold and rebuilt this and the composer inside it in each (13 November 2026),
    // and even `composerFolding` redrew them as each fold started and ended. What needs
    // the fold reads it itself (the pull modifier, the chrome in `onGeometryChange`).
    #if !os(iOS)
    @Environment(\.composerFolding) private var composerFolding
    #endif
    @Environment(\.ripulWindowContext) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.ripulComposerChrome) private var composerChrome
    /// The input's height at rest: what a push down has to fold away.
    @State private var inputHeight: CGFloat = 0
    #endif
    @State private var draftChatID: String?
    @State private var restoringChatID: String?
    var bridge: AgentBridge
    /// Observed per chat: the body reads this chat's entries only (`RipulComposerChatEntry`).
    var composerActionStore: RipulComposerActionStore
    var composerGoalStore: RipulComposerGoalStore
    var trainyardPanelStore: ChatTrainyardStore
    @ObservedObject var turnState: RipulAgentTurnFlags
    /// The flags themselves, unobserved here: with `composerTurnLeaf`, `turnState` is an inert
    /// object and only the input's reader (`TurnFlagsReader`) follows these, so a turn starting,
    /// pausing or stopping rebuilds the input and not this whole body (4 passes a turn on the
    /// 17's fixture, `_turnState changed`, 22 November 2026).
    let liveTurnState: RipulAgentTurnFlags
    var contextOptions: [RipulComposerContext]
    /// Embedded end-user chats hide the dev screen/element context picker until
    /// web sends an explicit `chatInput:config` opting it in.
    var defaultShowContextPicker: Bool = true
    var tokenProvider: (() -> String?)?
    /// Mic long-press. Receives the composer's current text (empty when the
    /// box is blank); returns true when voice mode actually started, so the
    /// composer can consume the text (history + clear) only on a real start.
    var onEnterVoiceMode: ((String) -> Bool)?
    @ObservedObject var messageHistory: MessageHistory
    /// Content spacing only; iOS keyboard movement belongs to the outer UIKit host.
    let bottomInset: CGFloat
    let onQuickCommands: () -> Void
    let onDebugCommands: () -> Void
    let onShowConsoleLogs: () -> Void
    let onHeightChange: (CGFloat) -> Void

    private struct ArtefactChatTarget: Identifiable { let id: String }
    @State private var artefactChatTarget: ArtefactChatTarget?
    /// Send Later: the chat and the draft as they were when it was asked for.
    private struct SendLaterTarget: Identifiable { let id = UUID(); let chatId: String; let text: String; let chatTitle: String? }
    @State private var sendLaterTarget: SendLaterTarget?
    @State private var composerActionPending = false
    @State private var composerActionError: String?
    @State private var chatMessage = ""
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var imageAttachments: [NativeImageAttachment] = []
    @State private var addressedParticipants: [String] = []
    @State private var conversationModePending = false
    private var isGroupMode: Bool { bridge.conversationMode(for: bridge.currentSourceChatId) == "group" }
    /// In a room: the agents of the person's last message one still has, and who each button
    /// acts on (RoomComposer.swift). Nil in any other chat.
    private var roomStatus: NativeRoomComposerStatus? { bridge.roomComposer.status(for: bridge.currentSourceChatId) }
    /// A button that acts on several of a room's agents asks which first.
    @State private var roomChoice: RoomControlChoice?
    @State private var roomControlError: String?

    /// Pause, Play or Stop in a room: on the one agent it acts on, or after asking which.
    private func controlRoom(_ control: NativeRoomAgentLine.Control) {
        guard let agents = roomStatus?.targets(control), !agents.isEmpty else { return }
        if agents.count > 1 {
            roomChoice = RoomControlChoice(control: control, agents: agents)
        } else {
            sendRoomControl(control, to: agents)
        }
    }

    private func sendRoomControl(_ control: NativeRoomAgentLine.Control, to agents: [NativeRoomAgentLine]) {
        guard let chatId = bridge.currentSourceChatId else { return }
        Task {
            for agent in agents {
                if let error = await bridge.controlRoomAgent(chatId: chatId, agentKey: agent.agentKey, mode: control.rawValue) {
                    roomControlError = error
                }
            }
        }
    }

    private var inlineConversationModeControl: RipulComposerConversationMode? {
        guard !BundledAgentRuntime.isEnabled,
              bridge.showsConversationMode(for: bridge.currentSourceChatId) else {
            return nil
        }
        return RipulComposerConversationMode(
            mode: isGroupMode ? "group" : "agent",
            pending: conversationModePending,
            agentLabelProvider: { bridge.conversationAgentLabel(for: bridge.currentSourceChatId) },
            onChange: changeConversationMode,
            onMention: {
                chatMessage += (chatMessage.isEmpty || chatMessage.hasSuffix(" ") ? "" : " ") + "@Agent "
            }
        )
    }

    private func changeConversationMode(_ mode: String) {
        guard !conversationModePending, let chatId = bridge.currentSourceChatId else { return }
        conversationModePending = true
        Task {
            let error = await bridge.setConversationMode(chatId: chatId, mode: mode)
            conversationModePending = false
            if let error { composerActionError = error }
        }
    }

    /// Stable provider instance for the composer mic (ElevenLabs holds a live
    /// WebSocket/engine, so identity must survive re-renders). Recreated on
    /// appear so a changed dictation-provider preference takes effect when
    /// the user returns to the chat.
    @State private var speechProvider: Any? = nil
    @StoredDefault(SpeechPreferences.dictationProviderKey, store: SpeechPreferences.store) private var dictationProviderPreference = "apple"

    var body: some View {
        let _ = ChatSlideProbe.markBody("ChatComposer") { Self._printChanges() }
        VStack(spacing: 0) {
            // Observes bridge.scrollButton (its OWN ObservableObject), so a
            // scroll-state flip re-renders only this child.
            ScrollToBottomOverlay(model: bridge.scrollButton) {
                bridge.scrollToBottom()
            }
            .equatable()

            ComposerFoldVStack(spacing: 8) {
                NativeToolStrip(store: bridge.toolStrip) { [weak bridge] event in bridge?.send(event) }
                    .modifier(ComposerFold())
                if !BundledAgentRuntime.isEnabled && bridge.showsConversationMode(for: bridge.currentSourceChatId) {
                    ConversationTypingIndicatorLeaf(bridge: bridge).modifier(ComposerFold())
                }
                VStack(spacing: 0) {
                    if #available(iOS 17.0, macOS 14.0, *) {
                        ChatTrainyardPanel(bridge: bridge, store: trainyardPanelStore)
                            .modifier(ComposerFold())
                    }
                    #if os(iOS)
                    ActiveThreadBar(bridge: bridge, tokenProvider: tokenProvider)
                        .modifier(ComposerFold())
                    #endif
                    chatInput
                }
            }
                .task(id: bridge.currentSourceChatId) {
                    if let chatId = bridge.currentSourceChatId {
                        await bridge.refreshComposerActions(chatId: chatId)
                        await bridge.refreshConversationMode(chatId: chatId)
                    }
                }
                .ripulSheet(item: $artefactChatTarget) { target in
                    ArtefactChatPicker(bridge: bridge, chatID: target.id)
                }
                .ripulSheet(item: $sendLaterTarget, size: .form) { target in // theme-mapping: a new sheet; nothing is replaced
                    SendLaterSheet(message: target.text) { date in
                        if let error = await bridge.scheduleMessage(chatId: target.chatId, text: target.text, at: date, chatTitle: target.chatTitle) { return error }
                        // Scheduled: the draft is sent, unless it was edited meanwhile.
                        if chatMessage == target.text { chatMessage = "" }
                        return nil
                    }
                }
                .ripulAlert("Message not confirmed", isPresented: Binding(
                    get: { composerActionError != nil }, set: { if !$0 { composerActionError = nil } }
                )) { Button("OK", role: .cancel) { composerActionError = nil } }
                message: { Text(composerActionError ?? "") }
                .ripulConfirmationDialog(roomChoice.map { "\($0.control.verb) which agent?" } ?? "", isPresented: Binding(
                    get: { roomChoice != nil }, set: { if !$0 { roomChoice = nil } }
                ), titleVisibility: .visible, presenting: roomChoice) { choice in
                    ForEach(choice.agents) { agent in
                        Button(agent.name) { sendRoomControl(choice.control, to: [agent]) }
                    }
                    Button("All of them") { sendRoomControl(choice.control, to: choice.agents) }
                    Button("Cancel", role: .cancel) {}
                }
                .ripulAlert("Not done", isPresented: Binding(
                    get: { roomControlError != nil }, set: { if !$0 { roomControlError = nil } }
                )) { Button("OK", role: .cancel) { roomControlError = nil } }
                message: { Text(roomControlError ?? "") }
                #if !os(iOS)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: ChatInputHeightKey.self, value: geo.size.height)
                    }
                )
                #endif
                // Beside the system's tab rail the safe area already keeps a
                // margin, and the composer lines up with the messages.
                .railGutters(12)
                // NativeChatInput owns the rounded glass surface. Keep its
                // surrounding gutters and home-indicator gap transparent.
        }
        .padding(.bottom, bottomInset)
        #if !os(iOS)
        .onPreferenceChange(ChatInputHeightKey.self) { height in
            // Keep expanded scroll clearance constant throughout the morph.
            // Otherwise shrinking the composer moves the very edge we observe.
            guard !composerFolding else { return }
            onHeightChange(height)
        }
        #endif
        .onChange(of: selectedPhotos) { newItems in
            guard !newItems.isEmpty else { return }
            let chatID = bridge.currentSourceChatId
            Task {
                let images = await PhotoAttachmentHelper.process(newItems)
                guard bridge.currentSourceChatId == chatID, selectedPhotos == newItems else { return }
                imageAttachments = images
            }
        }
        .onAppear { restoreDraft(for: bridge.currentSourceChatId) }
        .onChange(of: bridge.currentSourceChatId) { chatID in
            bridge.setComposerTyping(active: false)
            restoreDraft(for: chatID)
        }
        .onChange(of: imageAttachments.map(\.id)) { ids in
            if !ids.isEmpty, restoringChatID == draftChatID { restoringChatID = nil }
            saveDraft()
        }
        .onChange(of: addressedParticipants) { participants in
            if !participants.isEmpty, restoringChatID == draftChatID { restoringChatID = nil }
            saveDraft()
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { bridge.setComposerTyping(active: false) }
            saveDraft()
        }
        .onDisappear {
            bridge.setComposerTyping(active: false)
            saveDraft()
        }
        .onReceive(workspace?.storage.acknowledgements.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { accepted in
            guard draftChatID == accepted.chatID else { return }
            if chatMessage == accepted.text { chatMessage = ""; addressedParticipants = [] }
            imageAttachments.removeAll { accepted.imageIDs.contains($0.id) }
        }
        .onChange(of: chatMessage) { newValue in
            if !newValue.isEmpty, restoringChatID == draftChatID { restoringChatID = nil }
            if newValue.isEmpty { bridge.setComposerTyping(active: false) }
            if newValue.count >= debugCommandTrigger.count,
               newValue.prefix(debugCommandTrigger.count).lowercased() == debugCommandTrigger {
                chatMessage = ""
                onDebugCommands()
            }
            saveDraft()
        }
        .onChange(of: bridge.pendingInputText) { text in
            if let text {
                if restoringChatID == draftChatID { restoringChatID = nil }
                chatMessage = text
                bridge.pendingInputText = nil
            }
        }
        .onChange(of: bridge.pendingInputAppend) { text in
            if let text {
                if restoringChatID == draftChatID { restoringChatID = nil }
                if !chatMessage.isEmpty,
                   let last = chatMessage.last, !last.isWhitespace,
                   let first = text.first, !first.isWhitespace {
                    chatMessage += " " + text
                } else {
                    chatMessage += text
                }
                bridge.pendingInputAppend = nil
            }
        }
        .onChange(of: bridge.pendingImageAttachments.map(\.id)) { _ in
            guard !bridge.pendingImageAttachments.isEmpty else { return }
            if restoringChatID == draftChatID { restoringChatID = nil }
            let incoming = bridge.pendingImageAttachments
            bridge.pendingImageAttachments = []
            imageAttachments.append(contentsOf: incoming)
            saveDraft()
        }
    }

    private func saveDraft() {
        guard let storage = workspace?.storage, let chatID = draftChatID, restoringChatID != chatID else { return }
        for image in imageAttachments { storage.saveImage(image, for: chatID) }
        storage.saveDraft(.init(text: chatMessage, participants: addressedParticipants,
                               imageIDs: imageAttachments.map(\.id)), for: chatID)
    }

    private func restoreDraft(for chatID: String?) {
        guard let storage = workspace?.storage, chatID != draftChatID else { return }
        saveDraft()
        draftChatID = chatID
        selectedPhotos = []
        guard let chatID else {
            restoringChatID = nil
            chatMessage = ""
            addressedParticipants = []
            imageAttachments = []
            return
        }
        if let fastDraft = storage.cachedDraftIfReady(for: chatID), fastDraft.imageIDs.isEmpty {
            restoringChatID = nil
            chatMessage = fastDraft.text
            addressedParticipants = fastDraft.participants
            imageAttachments = []
            return
        }
        restoringChatID = chatID
        chatMessage = ""
        addressedParticipants = []
        imageAttachments = []
        storage.loadDraft(for: chatID) { draft, images in
            guard draftChatID == chatID, restoringChatID == chatID else { return }
            restoringChatID = nil
            chatMessage = draft.text
            addressedParticipants = draft.participants
            imageAttachments = images
        }
    }

    // MARK: Chat input

    #if os(iOS)
    /// The `@` Element row needs the host's Selected element option and a
    /// chat for the chip to land in — the same gates as the context menu.
    private var canPickElement: Bool {
        bridge.currentSourceChatId != nil
            && contextOptions.contains { $0.id == RipulComposerContext.selectedElement.id }
    }

    private var chatInput: some View {
        TurnFlagsReader(flags: liveTurnState) { running, paused, awaitingQuestion in NativeChatInput(
            text: $chatMessage,
            imageAttachments: $imageAttachments,
            selectedPhotos: $selectedPhotos,
            isAgentRunning: roomStatus.map { !$0.pause.isEmpty || $0.isPaused } ?? running,
            isAgentPaused: roomStatus.map(\.isPaused) ?? (paused && !isGroupMode),
            isAwaitingQuestion: roomStatus != nil ? false : (awaitingQuestion && !isGroupMode),
            waitingPlaceholder: roomStatus?.label ?? (isGroupMode ? nil : composerGoalStore.goal(for: bridge.currentSourceChatId)),
            onSubmit: handleSubmit,
            onTypingChange: { bridge.setComposerTyping(active: $0) },
            onSubmitNote: (BundledAgentRuntime.isEnabled || isGroupMode || bridge.chatInputConfig.hideNoteButton) ? nil : handleNoteSubmit,
            conversationMode: isGroupMode ? "group" : "agent",
            conversationModeControl: inlineConversationModeControl,
            showsAgentStatusInGroup: roomStatus != nil,
            replyTarget: bridge.replyTarget(for: bridge.currentSourceChatId),
            onCancelReply: {
                guard let chatId = bridge.currentSourceChatId else { return }
                Task { await bridge.clearReplyTarget(chatId: chatId) }
            },
            runningSendLabel: isGroupMode ? "Send" : composerActionStore.runningSendLabel(for: bridge.currentSourceChatId),
            composerActions: isGroupMode ? [] : composerActionStore.actions(for: bridge.currentSourceChatId),
            composerActionPending: composerActionPending,
            onComposerAction: handleComposerAction,
            onPause: { if roomStatus != nil { controlRoom(.pause) } else { Task { await bridge.interruptAgent() } } },
            onStop: { if roomStatus != nil { controlRoom(.stop) } else { Task { await bridge.stopAgent() } } },
            onNewChat: handleNewChat,
            onQuickCommands: bridge.chatInputShowQuickCommands ? onQuickCommands : nil,
            onAddArtefact: BundledAgentRuntime.isEnabled ? nil : {
                if let id = bridge.currentSourceChatId { artefactChatTarget = ArtefactChatTarget(id: id) }
            },
            onSendLater: BundledAgentRuntime.isEnabled ? nil : {
                let text = chatMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                if let id = bridge.currentSourceChatId, !text.isEmpty {
                    // Named in the Schedules list, which runs on devices that never loaded this chat.
                    let title = bridge.sessions.first { $0.sourceChatId == id || $0.id == id }?.displayName
                    sendLaterTarget = SendLaterTarget(chatId: id, text: chatMessage, chatTitle: title)
                }
            },
            messageHistory: messageHistory,
            chatInputGlassStyle: bridge.chatInputGlassStyle,
            chatInputLayout: bridge.chatInputLayout,
            onQueryFiles: { query in
                let results = await bridge.queryAutocomplete(category: "files", query: query)
                return results.compactMap { dict in
                    guard let path = dict["path"] as? String else { return nil }
                    let isDir = dict["isDirectory"] as? Bool ?? false
                    return FileSuggestion(path: path, isDirectory: isDir)
                }
            },
            onQueryElements: {
                let results = await bridge.queryAutocomplete(category: "ui", query: "")
                return results.compactMap { dict in
                    guard let dataUi = dict["dataUi"] as? String else { return nil }
                    return ElementSuggestion(dataUi: dataUi)
                }
            },
            onPickElement: canPickElement ? { await bridge.pickElementForChat() } : nil,
            onQueryParticipants: {
                let dicts = await bridge.queryAutocomplete(category: "people", query: "")
                return dicts.compactMap { dict in
                    guard let id = dict["id"] as? String,
                          let name = dict["name"] as? String else { return nil }
                    let group = dict["group"] as? String
                    return ParticipantSuggestion(id: id, name: name, group: group)
                }
            },
            onQueryTeammates: {
                let dicts = await bridge.queryAutocomplete(category: "team", query: "")
                return dicts.compactMap { dict in
                    guard let id = dict["id"] as? String,
                          let name = dict["name"] as? String,
                          let email = dict["email"] as? String else { return nil }
                    return TeammateSuggestion(id: id, name: name, email: email, description: dict["description"] as? String)
                }
            },
            onInviteTeammate: { teammate in
                await bridge.inviteTeammate(email: teammate.email)
            },
            onQueryChats: { query in
                let dicts = await bridge.queryAutocomplete(category: "chats", query: query)
                return dicts.compactMap { dict in
                    guard let name = dict["name"] as? String,
                          let token = dict["token"] as? String else { return nil }
                    return ChatSuggestion(
                        id: token,
                        name: name,
                        description: dict["description"] as? String,
                        token: token,
                        icon: bridge.chatSuggestionIcon(dict),
                        chatId: dict["chatId"] as? String,
                        sessionId: dict["sessionId"] as? String,
                        machineId: dict["machineId"] as? String,
                        pinnable: dict["pinnable"] as? Bool ?? false,
                        pinned: dict["pinned"] as? Bool ?? false
                    )
                }
            },
            onPinChat: { suggestion, pin in
                await bridge.pinRoomChat(token: suggestion.token, pinned: pin, chatId: bridge.currentSourceChatId)
            },
            onQueryBranches: { query in
                let dicts = await bridge.queryAutocomplete(category: "branches", query: query)
                return dicts.compactMap { dict in
                    guard let name = dict["name"] as? String,
                          let token = dict["token"] as? String else { return nil }
                    return BranchSuggestion(
                        id: token,
                        name: name,
                        description: dict["description"] as? String,
                        remote: dict["remote"] as? Bool ?? false,
                        token: token
                    )
                }
            },
            addressedParticipants: $addressedParticipants,
            onFocusChanged: { focused in
                // `KeyboardObserver` already animates `keyboard.height` on `hideAnimation`.
                // Updating the focus flag directly avoids starting an extra SwiftUI
                // animation transaction across the composer right as a chat drag begins.
                bridge.setIfChanged(\.nativeChatInputFocused, focused)
            },
            onPlusLongPress: { onShowConsoleLogs() },
            onQuerySlashCommands: bridge.chatInputShowQuickCommands ? { await bridge.getSlashCommands() } : nil,
            onSubmitSlashCommand: bridge.chatInputShowQuickCommands ? { message in handleSlashSubmit(message) } : nil,
            speechProvider: speechProvider,
            onEnterVoiceMode: (onEnterVoiceMode == nil || bridge.chatInputConfig.hideMicButton) ? nil : handleEnterVoiceMode,
            allowsAttachments: !bridge.chatInputConfig.hideAddButton && bridge.chatInputConfig.hasAnyPlusItem,
            showsContextPicker: (bridge.hasReceivedChatInputConfig || defaultShowContextPicker) && !bridge.chatInputConfig.hideContextPickerButton,
            inputConfig: bridge.chatInputConfig,
            contextStore: bridge.composerContexts,
            contextSessionID: bridge.currentSourceChatId,
            contextOptions: contextOptions
        ) }
        .onAppear {
            if speechProvider == nil || !NativeChatPerformance.isEnabled(.composerSpeechKept) { speechProvider = makeSpeechProvider() }
        }
        .onReceive(NotificationCenter.default.publisher(for: DeviceSpeechCredentials.changed)) { _ in refreshSpeechProvider() }
        .onChange(of: dictationProviderPreference) { _ in refreshSpeechProvider() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            // At rest only: mid-collapse this is the height being folded away.
            if (composerChrome?.frame.progress ?? 0) == 0, inputHeight != height { inputHeight = height }
        }
        // The composer is the bottom counterpart to the title bar: pull DOWN
        // from the top or UP from the bottom, both toward the middle, where the
        // grid appears. Same gesture, mirrored — see ScreenSwitcherPullModifier.
        .screenSwitcherPull(
            .up,
            // Not while typing. An upward drag inside a focused text field is
            // text selection, and the keyboard is covering the grid anyway.
            enabled: !bridge.nativeChatInputFocused,
            // Horizontal stays with the field, which owns it for cursor
            // placement and selection.
            allowsHorizontal: false,
            // Down, the other way, pushes the composer into its pill beside
            // the navigation button, as scrolling the chat does; from the
            // pill, up brings it back before any pull reaches the screens.
            // Only where a host coordinates the two.
            onChromeDrag: composerChrome.map { chrome in
                { drag in
                    chrome.push?(drag, ComposerChromeLayout.pushTravel(
                        navigationInset: chrome.contentBottomInset, bodyHeight: inputHeight))
                }
            },
            chromeTakesPullWhileComposerFolds: true
        )
    }
    #elseif os(macOS)
    private var chatInput: some View {
        TurnFlagsReader(flags: liveTurnState) { running, paused, awaitingQuestion in NativeChatInput(
            text: $chatMessage,
            imageAttachments: $imageAttachments,
            selectedPhotos: $selectedPhotos,
            isAgentRunning: roomStatus.map { !$0.pause.isEmpty || $0.isPaused } ?? running,
            isAgentPaused: roomStatus.map(\.isPaused) ?? (paused && !isGroupMode),
            isAwaitingQuestion: roomStatus != nil ? false : (awaitingQuestion && !isGroupMode),
            waitingPlaceholder: roomStatus?.label ?? (isGroupMode ? nil : composerGoalStore.goal(for: bridge.currentSourceChatId)),
            onSubmit: handleSubmit,
            onTypingChange: { bridge.setComposerTyping(active: $0) },
            onSubmitNote: (BundledAgentRuntime.isEnabled || isGroupMode || bridge.chatInputConfig.hideNoteButton) ? nil : handleNoteSubmit,
            conversationMode: isGroupMode ? "group" : "agent",
            conversationModeControl: inlineConversationModeControl,
            showsAgentStatusInGroup: roomStatus != nil,
            replyTarget: bridge.replyTarget(for: bridge.currentSourceChatId),
            onCancelReply: {
                guard let chatId = bridge.currentSourceChatId else { return }
                Task { await bridge.clearReplyTarget(chatId: chatId) }
            },
            runningSendLabel: isGroupMode ? "Send" : composerActionStore.runningSendLabel(for: bridge.currentSourceChatId),
            composerActions: isGroupMode ? [] : composerActionStore.actions(for: bridge.currentSourceChatId),
            composerActionPending: composerActionPending,
            onComposerAction: handleComposerAction,
            onPause: { if roomStatus != nil { controlRoom(.pause) } else { Task { await bridge.interruptAgent() } } },
            onStop: { if roomStatus != nil { controlRoom(.stop) } else { Task { await bridge.stopAgent() } } },
            onNewChat: handleNewChat,
            onQuickCommands: bridge.chatInputShowQuickCommands ? onQuickCommands : nil,
            onAddArtefact: BundledAgentRuntime.isEnabled ? nil : {
                if let id = bridge.currentSourceChatId { artefactChatTarget = ArtefactChatTarget(id: id) }
            },
            messageHistory: messageHistory,
            chatInputGlassStyle: bridge.chatInputGlassStyle,
            chatInputLayout: bridge.chatInputLayout,
            onQueryFiles: { query in
                let results = await bridge.queryAutocomplete(category: "files", query: query)
                return results.compactMap { dict in
                    guard let path = dict["path"] as? String else { return nil }
                    let isDir = dict["isDirectory"] as? Bool ?? false
                    return FileSuggestion(path: path, isDirectory: isDir)
                }
            },
            onQueryElements: {
                let results = await bridge.queryAutocomplete(category: "ui", query: "")
                return results.compactMap { dict in
                    guard let dataUi = dict["dataUi"] as? String else { return nil }
                    return ElementSuggestion(dataUi: dataUi)
                }
            },
            onQueryParticipants: {
                let dicts = await bridge.queryAutocomplete(category: "people", query: "")
                return dicts.compactMap { dict in
                    guard let id = dict["id"] as? String,
                          let name = dict["name"] as? String else { return nil }
                    let group = dict["group"] as? String
                    return ParticipantSuggestion(id: id, name: name, group: group)
                }
            },
            onQueryTeammates: {
                let dicts = await bridge.queryAutocomplete(category: "team", query: "")
                return dicts.compactMap { dict in
                    guard let id = dict["id"] as? String,
                          let name = dict["name"] as? String,
                          let email = dict["email"] as? String else { return nil }
                    return TeammateSuggestion(id: id, name: name, email: email, description: dict["description"] as? String)
                }
            },
            onInviteTeammate: { teammate in
                await bridge.inviteTeammate(email: teammate.email)
            },
            onQueryChats: { query in
                let dicts = await bridge.queryAutocomplete(category: "chats", query: query)
                return dicts.compactMap { dict in
                    guard let name = dict["name"] as? String,
                          let token = dict["token"] as? String else { return nil }
                    return ChatSuggestion(
                        id: token,
                        name: name,
                        description: dict["description"] as? String,
                        token: token,
                        icon: bridge.chatSuggestionIcon(dict),
                        chatId: dict["chatId"] as? String,
                        sessionId: dict["sessionId"] as? String,
                        machineId: dict["machineId"] as? String
                    )
                }
            },
            onQueryBranches: { query in
                let dicts = await bridge.queryAutocomplete(category: "branches", query: query)
                return dicts.compactMap { dict in
                    guard let name = dict["name"] as? String,
                          let token = dict["token"] as? String else { return nil }
                    return BranchSuggestion(
                        id: token,
                        name: name,
                        description: dict["description"] as? String,
                        remote: dict["remote"] as? Bool ?? false,
                        token: token
                    )
                }
            },
            addressedParticipants: $addressedParticipants,
            speechProvider: speechProvider,
            onEnterVoiceMode: (onEnterVoiceMode == nil || bridge.chatInputConfig.hideMicButton) ? nil : handleEnterVoiceMode,
            allowsAttachments: !bridge.chatInputConfig.hideAddButton && bridge.chatInputConfig.hasAnyPlusItem,
            showsContextPicker: (bridge.hasReceivedChatInputConfig || defaultShowContextPicker) && !bridge.chatInputConfig.hideContextPickerButton,
            inputConfig: bridge.chatInputConfig,
            contextStore: bridge.composerContexts,
            contextSessionID: bridge.currentSourceChatId,
            contextOptions: contextOptions
        ) }
        .onAppear {
            if speechProvider == nil || !NativeChatPerformance.isEnabled(.composerSpeechKept) { speechProvider = makeSpeechProvider() }
        }
        .onReceive(NotificationCenter.default.publisher(for: DeviceSpeechCredentials.changed)) { _ in refreshSpeechProvider() }
        .onChange(of: dictationProviderPreference) { _ in refreshSpeechProvider() }
    }
    #endif

    /// Mic tap (seedFromComposer false) enters voice mode with a live mic;
    /// long-press (true) hands the composer's text to voice mode as the first
    /// utterance. The text is consumed (history + clear) only when voice mode
    /// actually started — a refused start (voice profile off, session already
    /// live) leaves the composer untouched and returns false so the mic can
    /// fall back to dictation.
    private func handleEnterVoiceMode(seedFromComposer: Bool) -> Bool {
        guard let onEnterVoiceMode else { return false }
        let utterance = seedFromComposer
            ? chatMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        guard onEnterVoiceMode(utterance) else { return false }
        if !utterance.isEmpty {
            chatMessage = ""
        }
        return true
    }

    /// Dictation provider for the composer mic, resolved from
    /// SpeechPreferences ("apple" default, "elevenlabs" via worker routes).
    /// Returned as Any? because the speech layer is @available(26+) while
    /// the SDK floor is lower; the composer unwraps it behind #available.
    private func refreshSpeechProvider() {
        if #available(iOS 26.0, macOS 26.0, *) {
            (speechProvider as? any NativeSpeechProviding)?.stopTranscription()
        }
        speechProvider = makeSpeechProvider()
    }

    private func makeSpeechProvider() -> Any? {
        if #available(iOS 26.0, macOS 26.0, *) {
            return NativeSpeechProviderFactory.dictation(tokenProvider: {
                self.tokenProvider?() ?? (BundledAgentRuntime.isEnabled ? nil : MachineTokenStore.token)
            })
        }
        return nil
    }

    // MARK: Submit handlers

    private func handleSubmit(_ submittedText: String) {
        bridge.setComposerTyping(active: false)
        guard !composerActionPending else { return }
        // Embedded chats can be ready in the web layer before their session is
        // represented in the native list. The web submit callable resolves the
        // active conversation; a native ID is only needed for draft storage.
        let chatID = bridge.currentSourceChatId
        let originalText = chatMessage
        let message = submittedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = imageAttachments
        let modality = messageHistory.composerModality
        let addressed = addressedParticipants
        let hasContent = !message.isEmpty || !images.isEmpty || !bridge.composerContexts.attachments(for: chatID).isEmpty
        // Play in a room carries on its paused agent, as Play does in a chat.
        if let room = roomStatus, room.isPaused, !hasContent {
            controlRoom(.resume)
            return
        }
        if bridge.isAgentPaused && !bridge.isAwaitingQuestion && !isGroupMode && !hasContent {
            Task { await bridge.resumeAgent() }
            return
        }
        guard hasContent else { return }
        composerActionPending = true
        saveDraft()
        Task {
            let accepted = await bridge.submitMessage(message,
                imageAttachments: images.isEmpty ? nil : images.map { $0.toDictionary() },
                addressedTo: addressed.isEmpty ? nil : addressed,
                modality: modality)
            composerActionPending = false
            if accepted, let chatID {
                workspace?.storage.acknowledgeDraft(text: originalText, imageIDs: images.map(\.id), for: chatID)
            }
            // A late acknowledgement must never clear another chat's composer.
            guard bridge.currentSourceChatId == chatID else { return }
            if accepted {
                if chatMessage == originalText { chatMessage = ""; addressedParticipants = [] }
                imageAttachments.removeAll { image in images.contains { $0.id == image.id } }
                selectedPhotos = []
                saveDraft()
            } else {
                composerActionError = (bridge.messageSubmissionError ?? "Message delivery was not confirmed.") + " Your draft has been kept."
            }
        }
        // NativeChatInput's tapped Send controls own keyboard dismissal.
        // Hardware Return uses this same submission path while retaining focus.
    }

    private func handleComposerAction(_ action: String) {
        bridge.setComposerTyping(active: false)
        guard !composerActionPending, let chatId = bridge.currentSourceChatId else { return }
        let message = chatMessage
        let images = imageAttachments
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !bridge.composerContexts.attachments(for: chatId).isEmpty else { return }
        guard addressedParticipants.isEmpty else {
            composerActionError = "Steering updates the current agent. Remove the participant selection or send a follow-up."
            return
        }
        composerActionPending = true
        Task {
            let error = await bridge.submitComposerAction(chatId: chatId, action: action, text: message,
                imageAttachments: images.isEmpty ? nil : images.map { $0.toDictionary() })
            composerActionPending = false
            guard bridge.currentSourceChatId == chatId else { return }
            if let error { composerActionError = error; return }
            if chatMessage == message { chatMessage = "" }
            imageAttachments.removeAll { image in images.contains { $0.id == image.id } }
            if imageAttachments.isEmpty { selectedPhotos = [] }
        }
    }

    private func handleNoteSubmit() {
        bridge.setComposerTyping(active: false)
        let message = chatMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        recordHistory(message)
        chatMessage = ""
        Task { await bridge.submitNote(message) }
        #if os(iOS)
        bridge.hostingWindow?.endEditing(true)
        #endif
    }

    /// Submit a slash command picked from the native slash menu ("/cmd" or
    /// "/cmd option"). Same path as QuickCommandsSheet — the web app executes it.
    private func handleSlashSubmit(_ message: String) {
        chatMessage = ""
        Task { await bridge.submitMessage(message) }
        #if os(iOS)
        bridge.hostingWindow?.endEditing(true)
        #endif
    }

    private func handleNewChat() {
        chatMessage = ""
        imageAttachments = []
        selectedPhotos = []
        Task {
            await bridge.startNewChat()
        }
    }

    private func recordHistory(_ message: String) {
        messageHistory.record(message, chatID: bridge.currentSourceChatId,
            chatTitle: bridge.sessions.first { $0.sourceChatId == bridge.currentSourceChatId }?.displayName ?? "Chat")
    }
}

/// Minimises the agent screen when the page asks to (`bridge.wantsMinimize`):
/// the host's own minimise when it gave one, otherwise the environment's
/// dismiss. A modifier of its own so the agent screen never reads `dismiss`.
/// SwiftUI hands down a new dismiss action whenever the window's scene
/// updates, as it does in every turn of the phone, and the screen read it in
/// its body: each turn of the open Duo redrew the whole chat twice more
/// (6 November 2026). Here only this modifier is asked again.
private struct MinimizeRequest: ViewModifier {
    let bridge: AgentBridge
    let onMinimize: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: bridge.wantsMinimize) { wantsMinimize in
            guard wantsMinimize else { return }
            if let onMinimize { onMinimize() } else { dismiss() }
        }
    }
}

/// Follows the composer's bottom clearance and collapse state in its own
/// modifier so `AgentView` never reads `ripulComposerChrome` or
/// `composerClearanceChrome` in its body: the workspace shell switches
/// `ripulComposerChrome` between nil and the tab bar's chrome when leaving or
/// entering `.agent`, which otherwise re-ran `AgentView.body` on every tab switch.
private struct ComposerClearanceObserver: ViewModifier {
    let onClearance: (CGFloat) -> Void
    let onCollapsed: (Bool) -> Void
    let onOffTabChanged: (Bool) -> Void
    @Environment(\.ripulComposerChrome) private var composerChrome
    @Environment(\.composerClearanceChrome) private var clearanceChrome

    private var clearancePublisher: AnyPublisher<CGFloat, Never> {
        (clearanceChrome ?? composerChrome)?.$contentBottomInset.removeDuplicates().eraseToAnyPublisher()
            ?? Just(CGFloat.zero).eraseToAnyPublisher()
    }

    private var collapsedPublisher: AnyPublisher<Bool, Never> {
        (clearanceChrome ?? composerChrome)?.$isCollapsed.removeDuplicates().eraseToAnyPublisher()
            ?? Just(false).eraseToAnyPublisher()
    }

    func body(content: Content) -> some View {
        content
            .onReceive(clearancePublisher, perform: onClearance)
            .onReceive(collapsedPublisher, perform: onCollapsed)
            .onReceive(ComposerChromeRest.offTabPublisher, perform: onOffTabChanged)
    }
}

/// Geometry a hidden chat received and has not yet drawn (`hiddenChatHoldsGeometry`). A class,
/// so holding a value changes no state and runs no body.
@MainActor
final class HiddenChatGeometry {
    #if os(iOS)
    var topChrome: WindowTopChromeClearance?
    #endif
    var navigationInset: CGFloat?
    var restingLift: CGFloat?
    var restingDrop: CGFloat?
    var collapsed: Bool?
    /// The window is changing size (`turnSettlesChatChromeOnce`).
    var turning = false
}
