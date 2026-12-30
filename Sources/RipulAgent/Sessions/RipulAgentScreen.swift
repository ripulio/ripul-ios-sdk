#if os(iOS)
import SwiftUI
import WebKit

/// Lets host chrome begin beside the actual, resizable sessions column.
public struct RipulSessionColumnWidthKey: PreferenceKey {
    public static let defaultValue: CGFloat = 0
    public static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Spring for the chat <-> session-list slide. Used for gesture settles and for
/// closing back to the list. Bump `response` to slow it further.
private let chatSlideSpring: Animation = .spring(response: 0.45, dampingFraction: 0.86)

/// Animation for OPENING a chat by picking a session (list -> chat). An ease-out
/// (easeOutQuint) curve: quick off the mark, then a pronounced deceleration that
/// brakes gently into the final position with no bounce — a soft landing at the
/// end. `duration` controls how fast the open feels.
private let chatOpenAnimation: Animation = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.625)

public extension Notification.Name {
    /// Posted by a host (e.g. the app's CommitsScreen) to open a read-only
    /// committed session in the agent screen, or (without commit keys) to focus
    /// a session. userInfo: commitShortSha, commitSessionTitle, commitMachineId,
    /// commitSessionId, session.
    static let ripulFocusSession = Notification.Name("ripulFocusSession")
    /// Posted by a host to start a "discuss this file" chat. userInfo: path, line?.
    static let ripulDiscussFile = Notification.Name("ripulDiscussFile")
}

/// App-coupling slots for `RipulAgentScreen`. The first-party Ripul app injects
/// all of these; a developer-console host (e.g. WAC) injects none. Every slot
/// defaults to "feature absent", never "feature broken".
public struct RipulAgentScreenSlots {
    public var onNewChat: ((String?) -> Void)?
    /// Compact leading action in list mode opens the host's sidebar, and a
    /// right-drag on the list does the same. nil = no sidebar chrome.
    public var showingSidebar: Binding<Bool>?
    /// File-viewer menu "Saved Files" jumps to the host's files tab.
    public var onNavigateToFiles: (() -> Void)?
    /// Commit-view dismiss jumps to the host's commits tab.
    public var onNavigateToCommits: (() -> Void)?
    /// "Invite by Email" — host presents its invite UI for the share URL.
    /// Also injects the Invite-by-Email activity into the share sheet.
    public var onInviteByEmail: ((String) -> Void)?
    /// The same, with the chat's id as well as its share link. A host that
    /// sets this is called here instead of `onInviteByEmail`.
    public var onInvitePeople: ((_ shareURL: String, _ chatId: String) -> Void)?
    /// Host help button for list, chat and viewer titles.
    public var screenTip: ((String) -> AnyView)?
    /// `ripul://choose` hand-off state; picking a session returns it to the
    /// calling app instead of opening it.
    public var chooseMode: RipulChooseMode?
    /// Host chrome rendered in the top bar's trailing edge, AFTER the context
    /// menu (e.g. WAC's minimize-to-bubble). Style it with `GlassButton` /
    /// `GlassCircleModifier` to match the bar's own buttons exactly.
    public var topBarTrailingAccessory: (() -> AnyView)?
    /// Host presentation preferences in the screen's ellipsis menu, in both list
    /// and chat mode. Kept separate from per-session actions.
    public var hostMenuItems: (() -> AnyView)?
    /// The host hides this screen's list-mode top bar (e.g. closed iPhone Duo
    /// portrait where list controls move into the side rail). Chat, metadata,
    /// commit and file-viewer states keep the unified bar. false = bar always on,
    /// morphing seamlessly between list and chat modes.
    public var hidesListModeBar: Bool
    /// The host moves chat top-bar edge buttons (Back, Topics, Menu) into the
    /// closed iPhone Duo's portrait side rail. When true, the compact title
    /// lozenge omits the inline `?` screen-help disc (reclaiming ~36pt inside
    /// the pill) and surfaces it in the expanded title popover instead.
    public var movesChatControlsToDuoRail: Bool
    /// Reserves space above the session list for a floating list top bar.
    /// Set false when the host moves the list's controls into the Duo's side
    /// rail so the panel reclaims the top bar's height.
    public var reservesListTopBarSpace: Bool
    /// Header title of the agents panel (empty by default; "Agents" when
    /// the host drops the "Agents" top bar lozenge in closed Duo portrait).
    public var sessionsPanelTitle: String
    public var sessionColumnVisibility: Binding<NavigationSplitViewVisibility>?
    /// The first rows of the displayed session list, after filtering and
    /// sorting, up to `RipulListedSession.limit`.
    public var onListedSessionsChanged: (([RipulListedSession]) -> Void)?
    /// "Minimise Chat" in the chat's ellipsis menu: the host folds the chat
    /// into its floating launcher bubble. nil while the host cannot fold it.
    public var onMinimizeChat: (() -> Void)?
    /// Set while the host shows this screen as a small floating panel holding
    /// one chat. The session list is out of reach there: the chat's leading
    /// button becomes this action (the host opens the screen at full size)
    /// and the edge swipe back to the list stands down.
    public var onExpandFromPanel: (() -> Void)?
    /// Set with `onExpandFromPanel` when the host can give the panel's chat a
    /// window of its own. The chat's menu offers "Move to New Window" in
    /// place of "Open in New Window", and passes the session to open.
    public var onMoveToWindow: ((String) -> Void)?
    /// Asked as a picked chat is about to slide in over the list, with the
    /// list row's id (or the chat's): true when the host brings the whole
    /// screen in itself, as the Ripul app does for a chat opened from Home,
    /// whose screen slides in over Home. The chat is then put in front with
    /// no slide of its own. nil, or false, is the list's own slide.
    public var presentsOpenedChat: ((_ sessionId: String) -> Bool)?
    /// Reports the width reserved by the split session list column (`0` when not split)
    /// directly without installing a `PreferenceKey` reducer across the screen's subtree.
    public var onSessionColumnWidthChanged: ((CGFloat) -> Void)?
    /// Opens a Ripul artefact natively inside the host app instead of bouncing out to Safari.
    public var onOpenArtefact: ((String) -> Void)?

    public init(
        showingSidebar: Binding<Bool>? = nil,
        onNavigateToFiles: (() -> Void)? = nil,
        onNavigateToCommits: (() -> Void)? = nil,
        onInviteByEmail: ((String) -> Void)? = nil,
        onInvitePeople: ((_ shareURL: String, _ chatId: String) -> Void)? = nil,
        screenTip: ((String) -> AnyView)? = nil,
        chooseMode: RipulChooseMode? = nil,
        topBarTrailingAccessory: (() -> AnyView)? = nil,
        onListedSessionsChanged: (([RipulListedSession]) -> Void)? = nil,
        hostMenuItems: (() -> AnyView)? = nil,
        hidesListModeBar: Bool = false,
        movesChatControlsToDuoRail: Bool = false,
        reservesListTopBarSpace: Bool = true,
        sessionsPanelTitle: String = "",
        sessionColumnVisibility: Binding<NavigationSplitViewVisibility>? = nil,
        onNewChat: ((String?) -> Void)? = nil,
        onMinimizeChat: (() -> Void)? = nil,
        onExpandFromPanel: (() -> Void)? = nil,
        onMoveToWindow: ((String) -> Void)? = nil,
        presentsOpenedChat: ((_ sessionId: String) -> Bool)? = nil,
        onSessionColumnWidthChanged: ((CGFloat) -> Void)? = nil,
        onOpenArtefact: ((String) -> Void)? = nil
    ) {
        self.showingSidebar = showingSidebar
        self.onNavigateToFiles = onNavigateToFiles
        self.onNavigateToCommits = onNavigateToCommits
        self.onInviteByEmail = onInviteByEmail
        self.onInvitePeople = onInvitePeople
        self.screenTip = screenTip
        self.chooseMode = chooseMode
        self.topBarTrailingAccessory = topBarTrailingAccessory
        self.hostMenuItems = hostMenuItems
        self.hidesListModeBar = hidesListModeBar
        self.movesChatControlsToDuoRail = movesChatControlsToDuoRail
        self.reservesListTopBarSpace = reservesListTopBarSpace
        self.sessionsPanelTitle = sessionsPanelTitle
        self.sessionColumnVisibility = sessionColumnVisibility
        self.onListedSessionsChanged = onListedSessionsChanged
        self.onNewChat = onNewChat
        self.onMinimizeChat = onMinimizeChat
        self.onExpandFromPanel = onExpandFromPanel
        self.onMoveToWindow = onMoveToWindow
        self.presentsOpenedChat = presentsOpenedChat
        self.onSessionColumnWidthChanged = onSessionColumnWidthChanged
        self.onOpenArtefact = onOpenArtefact
    }
}

/// The whole agent screen, 1:1 with the first-party Ripul app: session list +
/// chat with the thumb-tracked slide, morphing unified glass top bar, metadata
/// panel (right-edge swipe / docked inspector), native file viewer, commit
/// view, raw-mode/model/effort menus, and the native chat composer.
///
/// Ported from `iOS/AgentScreen.swift` for the M8 whole-screen extraction.
/// Deviations from the app original are exactly the injected slots
/// (`RipulAgentScreenSlots`) and `UserDefaults.appDefaults` →
/// `configuration.cache`. Keep everything else identical.
@available(iOS 26.0, *)
public struct RipulAgentScreen: View {
    @Environment(\.ripulWindowContext) private var workspace
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @Environment(\.ripulShellTopBarRaw) private var rawShellTopBar
    @Environment(\.ripulShellTopBarRoute) private var shellTopBarRoute
    #endif
    /// Read through `ScreenShownTracker` (`screenShownLeaves`): only handlers use it, so a tab
    /// switch need not re-run the whole screen.
    @State private var shownBox = ScreenShownBox()
    /// The composer chrome's rest, under the list and (`composerChromeKeptOffTab`) off screen.
    @State private var chromeRest = ComposerChromeRest()
    @State private var shownRenders = 0
    private var screenIsShown: Bool { shownBox.shown }
    /// Set while the host opened this screen from another of its own (the
    /// Ripul app's Home): the list goes back there, and the chat too when the
    /// host opened the chat (`RipulRootBack`).
    @Environment(\.ripulRootBack) private var environmentRootBack
    /// The host's live way back (`RipulRootBackSource`). Read in the body, so a
    /// chat drawn on its own layer, with an older copy of the environment,
    /// still follows the host: its back button had gone to the list.
    @Environment(\.ripulRootBackSource) private var rootBackSource
    /// Where this screen's back goes: from the host's source where it gives
    /// one, else from the environment.
    private var rootBack: RipulRootBack? {
        if let rootBackSource { return rootBackSource.agentScreenRootBack }
        return environmentRootBack
    }
    var bridge: AgentBridge
    var model: RipulSessionListModel
    let configuration: RipulSessionsConfiguration
    let tokenProvider: () -> String?
    let slots: RipulAgentScreenSlots

    @Environment(\.colorScheme) private var colorScheme
    @State private var availableWidth: CGFloat = 0
    @State private var widthTracker = AgentScreenWidthTracker()
    /// From a tap that opens a chat until it has slid in over the list (`AgentChatDragContainer`),
    /// and which tap it was, so a superseded open does not end a newer one's.
    @State private var chatSlidingIn = false
    @State private var chatSlideToken = 0
    /// The session list's callbacks, one box for the screen's lifetime.
    @State private var listActions = RipulSessionsViewActions()
    /// The host's new-chat action in a form the environment can compare: see
    /// `NewChatAction`. Nil when the host gives none,
    /// which the list's rows read as "offer the built-in launchers".
    private var stableNewChat: NewChatAction? {
        listActions.onNewChat = slots.onNewChat
        return slots.onNewChat == nil ? nil : NewChatAction(actions: listActions)
    }
    @State private var dockedMetadataWidth: CGFloat = 0
    private var chatAreaWidth: CGFloat { max(1, availableWidth - (metadataIsDocked ? dockedMetadataWidth : 0)) }
    private var canShowSessionSplit: Bool {
        WorkspaceColumns.showsSessionAndChat(width: availableWidth, hasActiveChat: bridge.activeSessionId != nil)
    }
    private var showsSessionSplit: Bool {
        #if targetEnvironment(macCatalyst)
        canShowSessionSplit && columnVisibility.wrappedValue != .detailOnly
        #else
        canShowSessionSplit
        #endif
    }
    // Touch layouts keep their automatic proportion until the user drags the
    // divider. Retain that choice while compact/folded without remounting chat.
    @State private var preferredSessionWidth: CGFloat? = {
        #if targetEnvironment(macCatalyst)
        return 420
        #else
        return nil
        #endif
    }()
    private var resizableSessionWidth: CGFloat? {
        preferredSessionWidth
    }
    private var resizeSessionPane: ((CGFloat) -> Void)? {
        { width in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { preferredSessionWidth = width }
        }
    }
    private var sessionPaneWidth: CGFloat {
        WorkspaceColumns.sessionListWidth(in: chatAreaWidth, preferred: resizableSessionWidth)
    }
    private var detailOverlayWidth: CGFloat {
        showsSessionSplit ? max(1, chatAreaWidth - sessionPaneWidth - 1) : chatAreaWidth
    }
    private var metadataIsDocked: Bool {
        WorkspaceColumns.showsMetadata(width: availableWidth, hasActiveChat: bridge.activeSessionId != nil)
    }
    private var isListMode: Bool { showingSessionList.wrappedValue && !showsSessionSplit }
    /// Starts on the session LIST, exactly like the app (ContentView seeds
    /// showingSessionList = true) - landing on an empty chat instead is the
    /// single most visible 'nothing like Ripul' break for SDK hosts.
    @State private var fallbackShowingSessionList = true
    /// External owner of the list<->chat visibility (e.g. the app's ContentView,
    /// which drives it from deep links). nil = the screen owns the state.
    private let externalShowingSessionList: Binding<Bool>?
    /// The same, as an object: the binding is then made here, in this body,
    /// rather than in the host's (see `RipulListMode`).
    private let listMode: RipulListMode?
    private var showingSessionList: Binding<Bool> {
        if let listMode { return Bindable(listMode).showingSessionList }
        return externalShowingSessionList ?? $fallbackShowingSessionList
    }
    @State private var renamingSession: ChatSession?
    @State private var renameText = ""
    @State private var iconPickerSession: ChatSession?
    @State private var accountPickerSession: ChatSession?
    /// Non-nil while the shared model picker is up, naming what it will change.
    @State private var modelPickerTarget: ModelPickerTarget?

    /// What the picker sheet is repointing: the global model override, or one
    /// CLI session's raw model. The two used to be separate nested `Menu`
    /// trees; they are now the same picker with a different model list.
    private enum ModelPickerTarget: Identifiable {
        case global
        case raw(sessionId: String)
        /// Not repointing anything — starting a session with the picked model.
        case newSession

        var id: String {
            switch self {
            case .global: return "global"
            case .raw(let sessionId): return "raw:\(sessionId)"
            case .newSession: return "newSession"
            }
        }
    }
    @State private var rawModeSessions: Set<String> = []
    @State private var sessionProviders: [String: String] = [:]
    @StateObject private var codexFastMode = CodexFastModeSettings()
    @State private var sessionModelIds: [String: String] = [:]
    /// The popover belongs to one source in this chat. Never restore a menu on launch.
    private enum ChatPanel: String {
        case title, shortcuts, topics
    }
    @State private var chatPanel: ChatPanel?
    /// Compact bar-visible snapshot of `bridge.roomTopics` so `RipulAgentScreen`
    /// only re-evaluates when room/topic title-bar state actually changes.
    @State private var roomTopicBar = RoomTopicBarSnapshot()
    /// Machine display name → SF Symbol, for the top-bar row's machine glyph.
    /// Cached rather than derived per body pass — the bar re-renders on every
    /// live activity tick and this reads the defaults suite.
    @State private var machineIcons: [String: String] = [:]
    @State private var codexModelsByMachineId: [String: [ModelInfo]] = [:]
    @State private var codexModelLoadsInFlight = Set<String>()
    @State private var rawModeError: String = ""
    @State private var showRawModeError = false
    @State private var forkError: String = ""
    @State private var showForkError = false
    @State private var favoriteDirectories: [String] = []
    @State private var sessionWorkingDirectory: String?
    @State private var hostWorkingDirectory: String?
    @State private var directoryStateSession: String?
    @State private var directoryLoading = false
    @State private var directoryWriting = false
    @State private var directoryError: String?
    @State private var directoryRequest = UUID()
    @State private var showingWorkingDirectoryPicker = false
    /// Every id a group chat is listed under: decides whether the chat's menu offers Permissions.
    @State private var groupChatKeys: Set<String> = []
    /// The thinking setting the menu's palette shows, for the menu key.
    @State private var menuThinkingMode = ""
    @State private var menuWorkingImagesMode = ""
    @State private var menuStatusUpdatesMode = ""
    /// Session the open working-directory picker will write to. Captured when
    /// the picker opens rather than read from `bridge.activeSessionId` at pick
    /// time, so a background session switch can't redirect the write.
    @State private var workingDirectoryPickerSession: String?
    @State private var favoriteFiles: [String] = []
    // Metadata panel — offset from right edge (screenWidth = hidden, 0 = fully visible).
    @State private var metadataOffset: CGFloat = 1
    @State private var showingMetadata = false
    @State private var metadataEditRequest: SessionMetadataPanel.EditRequest?
    // File viewer panel — slides a native StandaloneFileViewer over the chat using the
    // SAME SlidePanelOverlay as the metadata panel and the Files tab, so it slides in
    // and thumb-tracks back exactly like navigating into/out of a chat session.
    @State private var fileViewerOffset: CGFloat = 1
    @State private var localColumnVisibility: NavigationSplitViewVisibility = .all
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        slots.sessionColumnVisibility ?? $localColumnVisibility
    }
    @State private var elementDebuggerActive = false
    /// Chats are drawn natively over the (still-live) web view unless the person
    /// chose the web view in Settings > Advanced (`ChatRenderSetting`). Starts
    /// native, the default, so the first frames need no switch.
    @State private var showNativeChatScroller = true

    /// Context when viewing a session opened from the commits browser.
    private struct CommitViewInfo {
        let shortSha: String
        let sessionTitle: String
        let machineId: String
        let tabId: String
        let sessionId: String?
    }
    @State private var commitViewInfo: CommitViewInfo?
    @State private var parentGlobalY: CGFloat = 0
    /// Where the floating top bar sits in its window, fed by `WindowTopChrome`
    /// — see topBarOverlay for why it can be neither inherited from the
    /// hierarchy nor read from UIApplication during body. `top` is the window's
    /// safe inset except beside a corner camera (iPhone Duo open), where the
    /// row joins the band next to it and `left`/`right` keep it clear.
    @State private var topChrome = WindowTopChromeClearance()

    private var cache: RipulSessionCache { configuration.cache }

    /// Runs the invites panel when the host brings no manager of its own. It
    /// is inert until configured below, so a host that does bring one pays
    /// nothing for it.
    @StateObject private var fallbackInviteManager: RipulInviteManager
    private var inviteManager: RipulInviteManager {
        configuration.inviteManager ?? fallbackInviteManager
    }

    public init(
        bridge: AgentBridge,
        model: RipulSessionListModel,
        configuration: RipulSessionsConfiguration,
        tokenProvider: @escaping () -> String?,
        slots: RipulAgentScreenSlots = .init(),
        showingSessionList: Binding<Bool>? = nil,
        listMode: RipulListMode? = nil
    ) {
        self.bridge = bridge
        self.model = model
        self.configuration = configuration
        self.tokenProvider = tokenProvider
        self.slots = slots
        self.externalShowingSessionList = showingSessionList
        self.listMode = listMode
        _fallbackInviteManager = StateObject(wrappedValue: RipulInviteManager(
            baseURL: configuration.baseURL,
            cache: configuration.cache
        ))
    }

    // MARK: - Shared content (used by both the compact slide-over and the regular split)

    /// Web-view configuration — identical across layouts, and identical to the
    /// first-party app: /popup, native chrome hidden, native chat composer.
    private var agentConfig: AgentConfiguration {
        var config = AgentConfiguration(
            baseURL: configuration.baseURL,
            path: "/popup",
            siteKey: configuration.siteKey,
            theme: configuration.theme == .system ? (colorScheme == .dark ? .dark : .light) : configuration.theme,
            nativeApp: true,
            hideHeader: true,
            hideTabSwitcher: true,
            hideChatInput: true,
            nativeChatInputHeight: 140
        )
        config.websiteDataStore = workspace?.websiteDataStore ?? configuration.websiteDataStore
        if let id = workspace?.id.uuidString {
            config.configureWebView = { configuration in
                configuration.userContentController.addUserScript(WKUserScript(
                    source: "window.__ripulWorkspaceID = '\(id)';",
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        }
        config.standalone = configuration.standalone
        config.chatPresentation = configuration.chatPresentation
        config.composerContexts = configuration.composerContexts
        // Console auto-entry (native-tool-registry phase 3): a cached seeded
        // Developer-context id — written by RipulAgentConsole after its
        // authenticated bootstrap fetch — rides the URL as `context=<id>`; the
        // web app enters it once its contexts load. Clerk mode only: alongside
        // a siteKey the web side refuses client-side entry anyway, so the
        // param is not emitted. First-ever console launch has nothing cached
        // and boots with no context (today's behavior); every later launch
        // auto-enters.
        if configuration.siteKey == nil,
           let devContextId = configuration.cache.object(forKey: RipulSeededContextCache.devContextIdKey) as? String {
            config.clerkContextId = devContextId
        }
        return config
    }

    /// The agent web view. Compact wraps it in the edge-swipe rig (full-bleed);
    /// the regular split passes fillsSafeArea: false so the WKWebView stays confined
    /// to its detail column instead of drawing under the sidebar.
    private func agentWebView(fillsSafeArea: Bool) -> some View {
        // The native scroller is rendered INSIDE AgentView (over the web view, under
        // the reused ChatComposer) — we just sync the debug flag onto the bridge.
        AgentView(configuration: agentConfig, bridge: bridge, fillsSafeArea: fillsSafeArea, tokenProvider: tokenProvider) { _ in EmptyView() }
            .modifier(ComposerWorkingTint(model: model,
                                          pickedModelId: bridge.activeSessionId.flatMap { sessionModelIds[$0] }))
            .modifier(ComposerChromeCoordination(isListMode: isListMode, bridge: bridge, rest: chromeRest))
            .onAppear {
                bridge.setIfChanged(\.nativeChatScrollerEnabled, showNativeChatScroller)
                bridge.setPageOutOfSight(isListMode)
            }
            .onChange(of: showNativeChatScroller) { bridge.setIfChanged(\.nativeChatScrollerEnabled, $0) }
    }

    /// Session metadata content, shared by the compact slide-out overlay and the
    /// regular docked inspector.
    private var metadataPanel: some View {
        // Built in this screen's body whether the panel shows or not (the docked
        // pane takes it as a value), so what the tab is, not its size reports.
        SessionMetadataPanel(
            bridge: bridge,
            session: bridge.activeSession,
            editRequest: $metadataEditRequest,
            onDismiss: { if showingMetadata { showingMetadata = false } },
            onOpenArtefact: slots.onOpenArtefact
        )
    }

    /// The session list, shared by both layouts. `dismiss` is the only per-layout
    /// difference: the compact slide-over closes itself on select/new-chat; the
    /// regular sidebar is persistent and passes a no-op.
    private func sessionListColumn(dismiss: @escaping () -> Void) -> some View {
        // Fresh callbacks into the one box the list holds, so the list can
        // compare equal and skip its body on a flip (see RipulSessionsViewActions).
        listActions.update(
            onSelectSession: { session in
                // Choose mode: return this session to the calling app instead of
                // opening it. (Set by a `ripul://choose` hand-off — see RipulChooseMode.)
                if let chooseMode = slots.chooseMode, chooseMode.active {
                    chooseMode.pick(session)
                    withAnimation(.easeInOut(duration: 0.28)) { showingSessionList.wrappedValue = false }
                    return
                }
                let restoring = workspace?.isRestoringSelection == true
                workspace?.isRestoringSelection = false
                let waitsForSlide = !showsSessionSplit && !restoring
                #if os(iOS)
                // Where the open's main thread goes, by hosting view ([HOSTTIME], Debug only).
                if waitsForSlide { HostLayoutTimer.begin(RipulChatLayerState.buildsChatBeforeOpen ? "open buildFirst" : "open") }
                #endif
                // The agents list and the chat's own row building stand still from the tap
                // until the chat has slid in, as they do under a scrolling finger (Peter,
                // 9 November 2026: "when we enter a chat sometimes the slide in stutters, can
                // we freeze the agents list similar to scrolling until we have entered the
                // chat"). The list redraws, if it must, once the chat has landed.
                let holdKey = "chatOpen.\(UUID().uuidString)"
                chatSlideToken &+= 1
                let slideToken = chatSlideToken
                if waitsForSlide { ChatSlideProbe.holdForScroll(holdKey, true) }
                defer {
                    if waitsForSlide { ChatSlideProbe.holdForScroll(holdKey, false) }
                    if chatSlideToken == slideToken, chatSlidingIn { chatSlidingIn = false }
                }
                let row = model.unifiedSessions.first { $0.matchKeys.contains(session.sourceChatId) || $0.matchKeys.contains(session.id) }
                workspace?.select(sessionID: row?.id ?? session.sourceChatId,
                                  title: session.displayName ?? row?.title ?? "Ripul")
                bridge.navigatingToSessionId = session.id
                defer {
                    // The model cancels this entire callback when another row
                    // is tapped. Its old completion cannot clear the new target.
                    if !Task.isCancelled, bridge.navigatingToSessionId == session.id {
                        bridge.navigatingToSessionId = nil
                    }
                }
                // One render tick is enough for tap feedback. Focus also checks
                // readiness for an already-active tab whose previous open was
                // superseded; activeSessionId alone does not prove it is ready.
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard !Task.isCancelled else { return }
                bridge.logSessionStartMarker("ios.focus_start", chatId: session.sourceChatId)
                await bridge.focusSession(id: session.id)
                guard !Task.isCancelled else { return }
                bridge.logSessionStartMarker("ios.navigation_requested", chatId: session.sourceChatId)
                #if os(iOS) && DEBUG
                ChatEntryMotionProbe.shared.start(bridge: bridge, label: "entry chat=\(session.sourceChatId.suffix(8))")
                #endif
                if !restoring, slots.presentsOpenedChat?(row?.id ?? session.sourceChatId) == true {
                    // The host slides the whole screen in with the chat in front
                    // (beside the list, in a split).
                    var inPlace = Transaction()
                    inPlace.disablesAnimations = true
                    withTransaction(inPlace) { showingSessionList.wrappedValue = false }
                    bridge.logSessionStartMarker("ios.navigation_animation_complete", chatId: session.sourceChatId)
                } else {
                    // Measured as a swipe is ([SLIDEPROBE], [SLIDEHITCH] lines name what ran
                    // in a late frame); the probe also holds the list until the slide lands.
                    if waitsForSlide {
                        ChatSlideProbe.shared.begin()
                        ChatSlideProbe.shared.release(settle: 0.75, label: "open chat")
                    }
                    #if os(iOS)
                    // A picture of the chat slides in, moved by UIKit, instead of the chat
                    // (`NativeChatPerformance.snapshotSlides`).
                    let picturesOpen = ChatPaneSlides.moves && waitsForSlide && !restoring
                        && ChatPaneDrag.pane?.hasPicture == true
                    if picturesOpen {
                        ChatPaneDrag.pane?.slideInNextRest()
                        ChatPaneDrag.holdsPaneStill = true
                        DispatchQueue.main.async { ChatPaneDrag.holdsPaneStill = false }
                    }
                    #endif
                    // Built first, then slid, as a UIKit push is: the chat is laid out just in
                    // from the edge, out of sight, for two frames, so its first layout is not
                    // on the slide's first frames (about 50 ms where it landed on the 15, 17
                    // November 2026). `RipulChatLayerState.buildsChatBeforeOpen`.
                    #if os(iOS)
                    // Laid out already by a finger resting on the row (`ChatRestPrebuild`): no wait.
                    let prebuilt = RipulChatLayerState.shared.buildingChatBeforeOpen
                        && RipulChatLayerState.shared.chatPrebuiltAt != nil
                    RipulChatLayerState.shared.chatPrebuiltAt = nil
                    let buildsFirst = (RipulChatLayerState.buildsChatBeforeOpen || prebuilt) && waitsForSlide && !restoring
                        && !picturesOpen && showingSessionList.wrappedValue
                    #else
                    let prebuilt = false
                    let buildsFirst = false
                    #endif
                    #if DEBUG && os(iOS)
                    if prebuilt { PerfJournal.appendMeasurement("[PREBUILD] open uses the rest's layout") }
                    #endif
                    if buildsFirst && !prebuilt {
                        var still = Transaction()
                        still.disablesAnimations = true
                        withTransaction(still) { RipulChatLayerState.shared.buildingChatBeforeOpen = true }
                        try? await Task.sleep(nanoseconds: 34_000_000)
                        guard !Task.isCancelled else {
                            withTransaction(still) { RipulChatLayerState.shared.buildingChatBeforeOpen = false }
                            return
                        }
                    }
                    #if DEBUG && os(iOS)
                    PerfJournal.appendMeasurement(String(format: "[OPENSLIDE] start prebuilt=%@ %.4f", prebuilt ? "y" : "n", CACurrentMediaTime()))
                    #endif
                    withAnimation(chatOpenAnimation, completionCriteria: .removed) {
                        if !restoring {
                            // In the same change, so the list never counts as unseen mid-slide.
                            if waitsForSlide { chatSlidingIn = true }
                            showingSessionList.wrappedValue = false
                        }
                        RipulChatLayerState.shared.buildingChatBeforeOpen = false
                    } completion: {
                        bridge.logSessionStartMarker("ios.navigation_animation_complete", chatId: session.sourceChatId)
                    }
                }
                if waitsForSlide { try? await Task.sleep(nanoseconds: 700_000_000) }
                guard !Task.isCancelled else { return }
                if workspace == nil { bridge.scrollToBottom() }
            },
            onDismiss: { dismiss() },
            invitesSection: configuration.invitesSection,
            emptyStateOverride: configuration.emptyStateOverride,
            onListedSessionsChanged: slots.onListedSessionsChanged
        )
        return RipulSessionsView(
            bridge: bridge,
            cache: configuration.cache,
            tokenProvider: tokenProvider,
            actions: listActions,
            allowRipulAgents: configuration.allowRipulAgents,
            inviteManager: inviteManager,
            model: model,
            chooseMode: slots.chooseMode,
            showsTitleLozenge: false,
            // The host's app-nav sidebar is a pinned rail at regular width, so
            // there is nothing for a right-drag on the list to slide open.
            showingSidebar: slots.showingSidebar,
            quickActionsEnabled: configuration.quickActionsEnabled,
            showsMachinesPanel: configuration.showsMachinesPanel,
            // The list has either the host's Agents/Plans bar or our Sessions
            // bar above it, except when the host moves the list's controls into
            // the closed Duo's portrait side rail.
            reservesTopBarSpace: slots.reservesListTopBarSpace,
            sessionsPanelTitle: slots.sessionsPanelTitle,
            // The open chat's row is marked only while the chat is beside the
            // list. Where the chat slides over it (an iPhone), you come back to
            // a list with nothing marked.
            highlightsActiveSession: showsSessionSplit
        )
        .equatable()
        // SessionChatColumns extends both panes through the vertical safe area
        // so chat can draw behind the glass. Restore the list's window clearance
        // explicitly, in addition to its app-header reservation. Local geometry
        // reports zero here because the column has already consumed the inset.
        // The list's own reservation follows the bar's row; content still
        // clears the rectangular safe area when the row sits beside a camera.
        .padding(.top, slots.reservesListTopBarSpace
            ? topChrome.contentClearance(below: GlassTopBarLayout.contentReservation) - GlassTopBarLayout.contentReservation
            : topChrome.safeTop)
        .environment(\.newChatAction, stableNewChat)
        .environment(\.cloudSessionFeaturesEnabled, !configuration.standalone)
    }

    // All platforms keep the same list/chat container mounted across width changes.
    private var layout: some View { compactBody }

    /// True while the tab-mirror overlay owns the webview. The agent screen's
    /// edge-swipe affordances must stand down then: their UIKit recognizers
    /// arbitrate over every horizontal touch (delaying webview delivery — the
    /// mirror camera's jank), and a right-edge swipe opening the CHAT's
    /// metadata panel over a mirrored browser is a category error.
    private var mirrorOwnsWebview: Bool { bridge.currentPageContext.page == "tabMirror" }

    private var compactBody: some View {
        AgentChatDragContainer(
            screenWidth: chatAreaWidth,
            split: showsSessionSplit,
            preferredListWidth: resizableSessionWidth,
            onResizeList: resizeSessionPane,
            showingSessionList: showingSessionList,
            chatSlidingIn: chatSlidingIn,
            showingMetadata: showingMetadata,
            suppressEdgeSwipe: mirrorOwnsWebview || slots.onExpandFromPanel != nil,
            bridge: bridge,
            backGestureClosesOverlay: bridge.fileViewerTitle != nil || bridge.artefactPageTitle != nil || roomTopicBar.hasActiveTopic,
            hasCommitView: commitViewInfo != nil,
            hostBack: rootBack?.includesChat == true ? rootBack : nil,
            onCommitViewDismiss: dismissCommitView,
            onOverlayBackSwipe: {
                // The file viewer wins the bar, so it wins the gesture too.
                if bridge.fileViewerTitle != nil { bridge.requestFileViewerClose() }
                else if bridge.artefactPageTitle != nil { bridge.requestArtefactPageClose() }
                else if roomTopicBar.hasActiveTopic {
                    chatPanel = nil
                    bridge.hostingWindow?.endEditing(true)
                    bridge.roomTopics.popTopic()
                }
            },
            sessionList: {
                sessionListColumn(dismiss: {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        showingSessionList.wrappedValue = false
                    }
                })
                .overlay(alignment: .top) {
                    if showsSessionSplit && !slots.hidesListModeBar {
                        ZStack(alignment: .top) {
                            TopSafeAreaGlass(topInset: topChrome.top)
                            GlassTopBar(
                                title: "Agents",
                                leadingIcon: "line.3.horizontal",
                                showLeading: slots.showingSidebar != nil,
                                screenKey: "agent",
                                screenTip: slots.screenTip,
                                onLeading: {
                                    if let showingSidebar = slots.showingSidebar {
                                        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                                            showingSidebar.wrappedValue.toggle()
                                        }
                                    }
                                },
                                actionIcon: slots.onNewChat != nil ? "plus" : nil,
                                onAction: slots.onNewChat.map { newChat in { newChat(nil) } },
                                actionLabel: slots.onNewChat != nil ? "New Chat" : nil
                            ) {
                                sessionListMenuItems
                            }
                            // Split-view list column always renders its own local top bar.
                            .environment(\.ripulShellTopBar, nil)
                            .topChromeExclusion(topChrome)
                            .padding(.top, topChrome.top)
                        }
                        .ignoresSafeArea(edges: .top)
                    }
                }
            },
            chat: {
                agentWebView(fillsSafeArea: !showsSessionSplit)
                    .overlay(alignment: .trailing) {
                        if !isListMode && !showingMetadata && !mirrorOwnsWebview && !roomTopicBar.hasActiveTopic {
                            // From the right edge, or from the tab rail where
                            // it stands there (see ReservedEdgeSwipeView).
                            ReservedEdgeSwipeView(
                                edge: .trailing,
                                onBegan: {},
                                onChanged: { offset in
                                    guard bridge.fileViewerTitle == nil else { return }
                                    var t = Transaction()
                                    t.disablesAnimations = true
                                    let screenWidth = detailOverlayWidth
                                    withTransaction(t) { metadataOffset = screenWidth - offset }
                                },
                                onEnded: { offset, velocity in
                                    guard bridge.fileViewerTitle == nil else { return }
                                    let screenWidth = detailOverlayWidth
                                    let shouldCommit = offset > screenWidth * 0.35 || velocity > 400
                                    if shouldCommit {
                                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                            metadataOffset = 0
                                            showingMetadata = true
                                        }
                                    } else {
                                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                            metadataOffset = screenWidth
                                        }
                                    }
                                },
                                onCancelled: {
                                    guard bridge.fileViewerTitle == nil else { return }
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                        metadataOffset = detailOverlayWidth
                                    }
                                },
                                maxOffset: detailOverlayWidth
                            )
                            .frame(width: 20)
                            .ignoresSafeArea()
                        }
                    }
            }
        )
    }

    private var decoratedLayout: some View {
        layout
        .ignoresSafeArea(.keyboard)
        .background {
            GeometryReader { geo in
                Color.clear.preference(key: KeyboardStableYKey.self, value: geo.frame(in: .global).minY)
            }
            .onPreferenceChange(KeyboardStableYKey.self) { minY in
                let clamped = min(0, minY)
                widthTracker.lastParentGlobalY = clamped
                if screenIsShown, parentGlobalY != clamped { parentGlobalY = clamped }
            }
        }
        .background(WindowTopChrome { chrome in
            widthTracker.latestTopChrome = chrome
            if screenIsShown, topChrome != chrome { topChrome = chrome }
        })
        // Metadata panel — compact: slides in from the right edge; regular (iPad /
        // Mac Catalyst): docks as a trailing inspector column.
        .overlay {
            if !metadataIsDocked {
                SlidePanelOverlay(
                    isPresented: $showingMetadata,
                    offset: $metadataOffset,
                    containerWidth: detailOverlayWidth
                ) {
                    metadataPanel
                }
                .padding(.leading, showsSessionSplit ? sessionPaneWidth + 1 : 0)
            }
        }
        // File viewer — slides a native StandaloneFileViewer over the chat (its own
        // isolated web view, no chat-flash), using the SAME SlidePanelOverlay slide +
        // thumb-tracking drag-back as navigating into/out of a chat session. Driven by
        // the web's fileViewer:expand intent via bridge.fileViewerFilePath.
        .overlay {
            SlidePanelOverlay(
                isPresented: Binding(
                    get: { bridge.fileViewerTitle != nil },
                    set: { presented in if !presented { bridge.requestFileViewerClose() } }
                ),
                offset: $fileViewerOffset,
                containerWidth: detailOverlayWidth
            ) {
                if let path = bridge.fileViewerFilePath {
                    StandaloneFileViewer(
                        filePath: path,
                        chatId: bridge.fileViewerChatId ?? bridge.activeSessionId,
                        line: bridge.fileViewerLine,
                        readBridge: bridge,
                        siteKey: configuration.siteKey,
                        baseURL: configuration.baseURL
                    )
                    .id("\(path):\(bridge.fileViewerLine ?? 0):\(bridge.fileViewerChatId ?? "")")
                }
            }
            .padding(.leading, showsSessionSplit ? sessionPaneWidth + 1 : 0)
        }
        // Room topic push navigation — slides the selected topic full-width over
        // the room (no modal popover), sharing GlassTopBar and interactive back-swipe.
        #if os(iOS)
        .overlay {
            RoomTopicsNavigationOverlay(
                bridge: bridge,
                topInset: topChrome.contentClearance(below: GlassTopBarLayout.contentReservation),
                containerWidth: detailOverlayWidth
            )
            .padding(.leading, showsSessionSplit ? sessionPaneWidth + 1 : 0)
            .padding(.trailing, metadataIsDocked ? dockedMetadataWidth : 0)
        }
        #endif
        // On a wide screen the metadata panel is always docked as a permanent
        // trailing column (no toggle); compact uses the slide-out overlay above.
        // Keep metadata outside the chat/file overlays. A native inspector can
        // adapt into a sheet during resizing, even as this layout is replaced;
        // the inline pane cannot leave that detached presentation behind.
        .modifier(DockedMetadataPane(panel: metadataPanel, isPresented: metadataIsDocked, onWidthChange: { width in
            if dockedMetadataWidth != width { dockedMetadataWidth = width }
        }))
        // Floating top bar — compact only. On the regular split it's applied to the
        // chat detail instead, so the glass strip doesn't span the sidebar / metadata
        // columns.
        .overlay(alignment: .top) {
            topBarOverlay
                .padding(.leading, showsSessionSplit ? sessionPaneWidth + 1 : 0)
                .padding(.trailing, metadataIsDocked ? dockedMetadataWidth : 0)
                .ignoresSafeArea(edges: .top)
        }
        // Read-only banner when viewing a committed session
        .overlay(alignment: .bottom) {
            if let info = commitViewInfo,
               bridge.activeSession?.id == info.tabId || bridge.activeSessionId == info.tabId {
                CommitViewBanner(
                    shortSha: info.shortSha,
                    onResume: { resumeCommitSession(info) }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: commitViewInfo != nil)
        .uiKitIdentifier("AgentScreen")
    }

    /// The body's first half: the layout and the modifiers that track its width and pose. `body` adds the alerts,
    /// sheets and the rest. One chain of both halves grew too long for the Mac Catalyst build's type checker, which
    /// gave up wherever a closure in it had a lookup (23 November 2026); split, each half checks in time. The
    /// modifiers keep their order, so the view is the same.
    @ViewBuilder
    private var bodyLayout: some View {
        let publishedColumnWidth: CGFloat = showsSessionSplit ? sessionPaneWidth + 1 : 0
        decoratedLayout
        .environment(\.ripulSessionListModel, model)
        .onChange(of: showsSessionSplit || showingSessionList.wrappedValue, initial: true) { _, listShowing in
            model.setListVisible(screenIsShown && listShowing)
        }
        .screenShownTracker(shownBox, policy: .never, renders: $shownRenders) { shown in
            model.setListVisible(shown && (showsSessionSplit || showingSessionList.wrappedValue))
            guard shown else { return }
            if widthTracker.lastMeasuredWidth > 0, availableWidth != widthTracker.lastMeasuredWidth {
                SlideResizeWatch.log("AgentScreen width \(availableWidth) -> \(widthTracker.lastMeasuredWidth) (shown)")
                HostLayoutTimer.step("AgentScreen width \(availableWidth) -> \(widthTracker.lastMeasuredWidth) (shown)")
                availableWidth = widthTracker.lastMeasuredWidth
            }
            if let chrome = widthTracker.latestTopChrome, topChrome != chrome {
                topChrome = chrome
            }
            if let minY = widthTracker.lastParentGlobalY, parentGlobalY != minY {
                parentGlobalY = minY
            }
        }
        .onDisappear { model.setListVisible(false) }
        .onAppear {
            ChatSlideProbe.shared.watch(codexFastMode, as: "codexFastMode")
        }
        // Whole points: a pixel's difference is no new layout, and a body
        // run for one mid-slide stalled the Agents list's swipe back to Home.
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width in
            widthTracker.lastMeasuredWidth = width
            #if os(iOS) && !targetEnvironment(macCatalyst)
            widthTracker.lastMeasuredWindowSize = widthTracker.window?.bounds.size ?? .zero
            #endif
            // The window, the turn and the remembered insets exist only where poses turn (iOS, not Catalyst).
            #if DEBUG && os(iOS) && !targetEnvironment(macCatalyst)
            if !DebugProbes.off {
                let win = widthTracker.window?.bounds.size ?? .zero
                PerfJournal.append(String(format: "[AGENTWIDTH] measured %.0f available %.0f window %.0fx%.0f shown=%@ turning=%@ knownInset=%@",
                                          width, availableWidth, win.width, win.height, screenIsShown ? "y" : "n",
                                          widthTracker.targetWindowSize != nil ? "y" : "n",
                                          AgentScreenTurnInsets.inset(for: win).map { String(format: "%.0f", $0) } ?? "-"))
            }
            #endif
            guard screenIsShown || availableWidth == 0 else { return }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if widthTracker.targetWindowSize != nil, availableWidth > 0 {
                return
            }
            if availableWidth > 0, let winSize = widthTracker.window?.bounds.size {
                // Before `viewWillTransition` reaches `SizeTransitionReader`, UIKit's
                // adaptive sidebar can drop or double its safe-area strip for a frame,
                // or `window.bounds` can jump ahead of `targetWindowSize`. Defer one
                // turn so a window transition predicts the coming width once.
                let knownInset = AgentScreenTurnInsets.inset(for: winSize)
                let droppedKnownInset = (knownInset ?? 0) > 0 && abs(width - winSize.width.rounded()) <= 1
                let initialSafeAreaArriving = knownInset == nil
                    && abs(availableWidth - winSize.width.rounded()) <= 1
                    && width < availableWidth
                let jumpedAheadOfTurn = width > winSize.width.rounded() + 1
                    || (knownInset == nil && !initialSafeAreaArriving && abs(width - availableWidth) > 40)
                if droppedKnownInset || jumpedAheadOfTurn {
                    #if DEBUG
                    PerfJournal.append("[AGENTWIDTH] deferred: dropped=\(droppedKnownInset) jumped=\(jumpedAheadOfTurn)")
                    #endif
                    widthTracker.scheduleDeferredWidthCheck { [widthTracker] settled in
                        guard widthTracker.targetWindowSize == nil, screenIsShown, settled > 0, availableWidth != settled else { return }
                        widthTracker.scheduleSettle(width: settled)
                        SlideResizeWatch.log("AgentScreen width \(availableWidth) -> \(settled)")
                        HostLayoutTimer.step("AgentScreen width \(availableWidth) -> \(settled)")
                        availableWidth = settled
                    }
                    return
                }
            }
            widthTracker.cancelDeferredWidthCheck()
            widthTracker.scheduleSettle(width: width)
            #endif
            guard availableWidth != width else { return }
            SlideResizeWatch.log("AgentScreen width \(availableWidth) -> \(width)")
            HostLayoutTimer.step("AgentScreen width \(availableWidth) -> \(width)")
            availableWidth = width
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // A turn of the phone: the width this screen is about to have, before the
        // turn is laid out, so the columns are decided in the turn's first layout
        // and not in a second one after the measurement above. The window's change
        // in width is this screen's, which fills it. The measurement still
        // corrects a wrong guess. Not on the Mac, where a drag passes every width.
        .background(AgentScreenWindowProbe(tracker: widthTracker))
        .background(SizeTransitionReader(onTransition: { current, new in
            guard new.width != current.width else { return nil }
            widthTracker.cancelDeferredWidthCheck()
            widthTracker.cancelSettle()
            widthTracker.targetWindowSize = new
            let finish: () -> Void = { [widthTracker] in
                guard widthTracker.targetWindowSize == new else { return }
                widthTracker.targetWindowSize = nil
                #if DEBUG
                PerfJournal.append(String(format: "[AGENTWIDTH] turn finished at %.0fx%.0f: measured %.0f available %.0f shown=%@",
                                          new.width, new.height, widthTracker.lastMeasuredWidth, availableWidth, screenIsShown ? "y" : "n"))
                #endif
                #if DEBUG
                if screenIsShown, widthTracker.lastMeasuredWidth > 0, !widthTracker.measured(in: new) {
                    let at = widthTracker.lastMeasuredWindowSize
                    PerfJournal.append(String(format: "[AGENTWIDTH] turn finished with a width from %.0fx%.0f: not taken", at.width, at.height))
                }
                #endif
                if screenIsShown, widthTracker.lastMeasuredWidth > 0, widthTracker.measured(in: new) {
                    // What the screen measures once the turn has settled is this window's inset:
                    // remembered by the settle, once the measurement has stood. Taken at once, the
                    // turn's first layout often had UIKit's passing safe area (84 on both sides
                    // folded, the rail's 84 upright) and taught that pose 168 or 84 (Peter's Duo,
                    // 23 November 2026: "turn finished at 466x678: measured 298").
                    widthTracker.scheduleSettle(width: widthTracker.lastMeasuredWidth)
                    if availableWidth != widthTracker.lastMeasuredWidth {
                        SlideResizeWatch.log("AgentScreen width \(availableWidth) -> \(widthTracker.lastMeasuredWidth)")
                        HostLayoutTimer.step("AgentScreen width \(availableWidth) -> \(widthTracker.lastMeasuredWidth)")
                        availableWidth = widthTracker.lastMeasuredWidth
                    }
                }
            }
            guard screenIsShown, availableWidth > 0 else { return finish }
            let currentInset = AgentScreenTurnInsets.inset(for: current) ?? max(0, current.width - availableWidth)
            // Remembered only from a width the screen measured: from a prediction that was wrong,
            // a 0 for the folded Duo stuck, and every later turn into that pose predicted the
            // whole window (Peter's Duo, 22 November 2026).
            if !AgentScreenTurnInsets.fromMeasuredWidths
                || (widthTracker.lastMeasuredWidth == availableWidth && widthTracker.measured(in: current)) {
                AgentScreenTurnInsets.rememberIfUnset(currentInset, for: current)
            }
            if let currentChrome = widthTracker.latestTopChrome {
                AgentScreenTurnInsets.rememberTopChromeIfUnset(currentChrome, for: current)
            }
            let inset = AgentScreenTurnInsets.inset(for: new)
                ?? WorkspaceColumns.estimatedLandscapeHorizontalInset(
                    from: current,
                    to: new,
                    portraitTopSafeArea: widthTracker.window?.safeAreaInsets.top ?? 0
                )
                ?? currentInset
            let predicted = (new.width - inset).rounded()
            if predicted > 0, predicted != availableWidth {
                SlideResizeWatch.log("AgentScreen width \(availableWidth) -> \(predicted) (turn)")
                HostLayoutTimer.step("AgentScreen width \(availableWidth) -> \(predicted) (turn)")
                ChatSlideProbe.mark("turn: AgentScreen \(Int(predicted))")
                availableWidth = predicted
            }
            if AgentScreenTurnInsets.predictsTopChrome,
               let predictedChrome = AgentScreenTurnInsets.topChrome(for: new),
               topChrome != predictedChrome {
                topChrome = predictedChrome
            }
            return finish
        }))
        #endif
        .onChange(of: metadataIsDocked) { _, docked in
            if docked { showingMetadata = false }
        }
        .onChange(of: detailOverlayWidth) { _, width in
            if !showingMetadata { metadataOffset = width }
            if bridge.fileViewerTitle == nil { fileViewerOffset = width }
        }
        .onChange(of: publishedColumnWidth, initial: true) { _, width in
            slots.onSessionColumnWidthChanged?(width)
        }
        .preference(key: RipulSessionColumnWidthKey.self, value: slots.onSessionColumnWidthChanged == nil ? publishedColumnWidth : 0)
    }

    public var body: some View {
        let _ = ChatSlideProbe.markBody("AgentScreen") { Self._printChanges() }
        let _ = shownRenders
        bodyLayout
        .renameSessionAlert(
            renamingSession: $renamingSession,
            renameText: $renameText,
            iconPickerSession: $iconPickerSession,
            bridge: bridge,
            unifiedRow: { unifiedRow(for: $0) }
        )
        .ripulAlert("CLI Error", isPresented: $showRawModeError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(rawModeError)
        }
        .ripulAlert("Fork Failed", isPresented: $showForkError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(forkError)
        }
        .ripulSheet(item: $accountPickerSession) { session in
            if let machine = accountPickerMachine(for: session) {
                if session.provider == "antigravity-cli" {
                    AntigravityAccountSwitcherSheet(machine: machine, bridge: bridge,
                        chatId: session.hostChatId ?? session.sourceChatId)
                } else {
                    ClaudeAccountSwitcherSheet(machine: machine, bridge: bridge,
                        chatId: session.hostChatId ?? session.sourceChatId)
                }
            }
        }
        .ripulSheet(item: $modelPickerTarget) { target in
            modelPickerSheet(for: target).ripulSheet(.page)
        }
        .modifier(workingDirectoryPickerSheet)
        .modifier(AppWorkingDirectorySheet(bridge: bridge))
        .modifier(ChatPermissionsSheet(bridge: bridge))
        .modifier(SolutionsSheet(bridge: bridge, management: solutionManagement))
        .onChange(of: showingSessionList.wrappedValue) { showing in
            if showing {
                // Refresh machines only once the slide back has settled. The
                // fetch returns ~100-300ms later — mid-spring — and `machines`
                // is @Published on a model this whole screen observes, so an
                // immediate refresh re-rendered AgentScreen (and the web-view
                // host) halfway through the slide: the mid-swipe stutter.
                let isShowing = showingSessionList
                Task {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard isShowing.wrappedValue else { return }
                    await model.loadMachinesFromAPI()
                }
            } else {
                let nextRawMode = Set(cache.stringArray(forKey: "ripulRawModeSessions") ?? [])
                if rawModeSessions != nextRawMode { rawModeSessions = nextRawMode }
                let nextProviders = cache.dictionary(forKey: "ripulSessionProviders") as? [String: String] ?? [:]
                if sessionProviders != nextProviders { sessionProviders = nextProviders }
                let nextModelIds = cache.dictionary(forKey: "ripulSessionModelIds") as? [String: String] ?? [:]
                if sessionModelIds != nextModelIds { sessionModelIds = nextModelIds }
                // Refreshed on the way out of the list rather than via its own
                // .onChange(of: model.machines): body's modifier chain is
                // already at the type checker's limit, and one more closure on
                // it fails the iOS build outright. Machines change rarely and
                // the list is the only place they can be renamed or re-iconed.
                let nextMachineIcons = RemoteMachine.iconsByDisplayName(machines: model.machines, cache: cache)
                if machineIcons != nextMachineIcons { machineIcons = nextMachineIcons }
            }
        }
        .onChange(of: bridge.fileViewerTitle) { _, title in
            if title != nil {
                // Slide the native file viewer in over the chat, braking into place
                // exactly like opening a chat session (chatOpenAnimation). The
                // SlidePanelOverlay owns the thumb-tracked drag-back out.
                withAnimation(chatOpenAnimation) {
                    fileViewerOffset = 0
                }
            } else if bridge.fileViewerReturnToSessions {
                bridge.fileViewerReturnToSessions = false
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    showingSessionList.wrappedValue = true
                }
            }
        }
        .task {
            // Seed persisted view state (the app's @AppStorage equivalents).
            rawModeSessions = Set(cache.stringArray(forKey: "ripulRawModeSessions") ?? [])
            sessionProviders = cache.dictionary(forKey: "ripulSessionProviders") as? [String: String] ?? [:]
            sessionModelIds = cache.dictionary(forKey: "ripulSessionModelIds") as? [String: String] ?? [:]
            machineIcons = RemoteMachine.iconsByDisplayName(machines: model.machines, cache: cache)
            favoriteFiles = cache.stringArray(forKey: "ripulFavoriteFiles") ?? []
            elementDebuggerActive = cache.bool(forKey: "elementDebuggerActive")
            showNativeChatScroller = ChatRenderSetting.drawsNatively(cache)

            if !configuration.standalone {
            Task { await bridge.fetchEffort() }
            // Cached models make the picker immediate; always refresh in the background.
            Task { await bridge.fetchModels() }
            Task { await refreshFavoriteDirectories() }
            if let activeSession = bridge.activeSession {
                await refreshCodexModelsIfNeeded(for: activeSession)
            }
            }
        }
        .background { menuFactsWatcher }
        .onChange(of: tokenProvider()) { newToken in
            if newToken != nil {
                Task { await model.refreshAfterAuth() }
                if configuration.inviteManager == nil {
                    Task { await fallbackInviteManager.fetchInvites() }
                }
            }
        }
        // `onChange` fires only on a CHANGE. A token already in hand at first
        // render (a relaunch with a cached session) never changed, so the
        // authenticated refresh — machines, then the tab list — never ran.
        // `refreshAfterAuth` is idempotent, so this is safe alongside it.
        .task {
            if configuration.inviteManager == nil {
                fallbackInviteManager.configure(tokenProvider: tokenProvider)
            }
            if tokenProvider() != nil { await model.refreshAfterAuth() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await model.refresh() }
            if !configuration.standalone { Task { await refreshFavoriteDirectories() } }
            // Someone may have joined, or been invited from another device, while the app was away.
            Task { await refreshGroupChats() }
        }
        // Settings > Advanced chose native or web: an open chat follows at once.
        .onReceive(NotificationCenter.default.publisher(for: ChatRenderSetting.changed)) { _ in
            let native = ChatRenderSetting.drawsNatively(cache)
            if showNativeChatScroller != native { showNativeChatScroller = native }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulDiscussFile)) { notification in
            guard notification.object as? AgentBridge === bridge else { return }
            if let path = notification.userInfo?["path"] as? String {
                let line = notification.userInfo?["line"] as? Int
                startDiscussSession(path: path, line: line)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulFocusSession)) { notification in
            guard notification.object as? AgentBridge === bridge else { return }
            if let shortSha = notification.userInfo?["commitShortSha"] as? String,
               let title = notification.userInfo?["commitSessionTitle"] as? String,
               let machineId = notification.userInfo?["commitMachineId"] as? String,
               let session = notification.userInfo?["session"] as? ChatSession {
                let sessionId = notification.userInfo?["commitSessionId"] as? String
                commitViewInfo = CommitViewInfo(
                    shortSha: shortSha,
                    sessionTitle: title,
                    machineId: machineId,
                    tabId: session.id,
                    sessionId: sessionId
                )
                bridge.suppressNativeChatInput = true
            }
        }
        .onChange(of: bridge.activeSessionId) { newId in
            if let session = bridge.sessions.first(where: { $0.id == newId }) {
                let row = model.unifiedSessions.first { $0.matchKeys.contains(session.sourceChatId) || $0.matchKeys.contains(session.id) }
                workspace?.select(sessionID: row?.id ?? session.sourceChatId,
                                  title: session.displayName ?? row?.title ?? "Ripul")
            }
            if let info = commitViewInfo, newId != info.tabId {
                bridge.unmarkSessionEphemeral(info.tabId)
                commitViewInfo = nil
                bridge.setIfChanged(\.suppressNativeChatInput, false)
            }
            if let newId, let session = bridge.sessions.first(where: { $0.id == newId }) {
                Task { await refreshCodexModelsIfNeeded(for: session) }
                Task { await refreshFavoriteDirectories() }
            }
            chatPanel = nil
            bridge.roomTopics.popTopic()
        }
        .onChange(of: chatTitleAvailable) { available in
            if !available {
                chatPanel = nil
                if isListMode { bridge.roomTopics.popTopic() }
            }
        }
        // A tab's provider or model, not its size or who is typing: those
        // change several times a second while a chat streams.
        .onChange(of: bridge.tabIdentityRevision) { _ in
            if let activeSession = bridge.tabsUnobserved.first(where: { $0.id == bridge.activeSessionId }) {
                Task { await refreshCodexModelsIfNeeded(for: activeSession) }
            }
        }
        // The title lozenge's shortcuts: read when the chat changes, when a
        // turn starts or ends (the agent keeps them with a tool), and when the
        // metadata panel changes one.
        .task(id: bridge.activeSessionId) { await loadLozengeShortcuts() }
        .onChange(of: bridge.isAgentRunning) { _ in Task { await loadLozengeShortcuts() } }
        .onReceive(NotificationCenter.default.publisher(for: .ripulChatShortcutsChanged)) { _ in
            Task { await loadLozengeShortcuts() }
        }
    }

    private var activeSourceChatId: String? {
        bridge.activeSession?.sourceChatId
    }

    /// The pinned items of the chat on screen, newest first.
    private var pinnedItems: [AgentBridge.ChatShortcut] {
        bridge.chatPins.items(for: activeSourceChatId)
    }

    private func loadLozengeShortcuts() async {
        guard let chatId = activeSourceChatId else { return }
        await bridge.chatPins.load(chatId: chatId, using: bridge)
    }

    /// Open a pinned item: a pinned message jumps the chat to it, a Ripul
    /// artefact opens in-app when the host supports it, and other links open externally.
    private func openLozengeShortcut(_ shortcut: AgentBridge.ChatShortcut) {
        if let anchor = shortcut.anchor { bridge.scrollToMessage(anchor); return }
        if shortcut.isNote { return }
        if let artefactId = shortcut.artefactId, let onOpenArtefact = slots.onOpenArtefact {
            onOpenArtefact(artefactId)
            return
        }
        openLozengeShortcutURL(shortcut.url)
    }

    private func openLozengeShortcutURL(_ url: URL) {
        if let anchor = AgentBridge.messageAnchor(from: url) { bridge.scrollToMessage(anchor); return }
        if let match = pinnedItems.first(where: { $0.url == url }),
           let artefactId = match.artefactId,
           let onOpenArtefact = slots.onOpenArtefact {
            onOpenArtefact(artefactId)
            return
        }
        guard !RipulSecureConnection.open(url) else { return }
        // Opened directly, not through `@Environment(\.openURL)`: that action can't be compared,
        // so this screen's body ran again whenever a sheet came or went (New Chat's +, 17 November
        // 2026).
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
    }

    /// True when the active session on screen is a Ripul room (`room_…`).
    private var isActiveRoom: Bool {
        if roomTopicBar.isRoom { return true }
        guard let raw = activeSourceChatId else { return false }
        let canonical = bridge.canonicalHostChatId(for: raw) ?? raw
        return canonical.hasPrefix("room_")
    }

    /// Shows the single Topics button in the room's title bar (both in the room
    /// and while inside a pushed topic so switching topics is always one tap).
    private var showsRoomTopicsButton: Bool {
        chatTitleAvailable && isActiveRoom
    }

    /// Compact Pin icon button inside the title lozenge, replacing the wide "Shortcuts" word pill.
    @ViewBuilder
    private func lozengePinButton(session: ChatSession?) -> some View {
        ChatPinsTitleButton(
            chatId: session?.sourceChatId,
            pins: bridge.chatPins,
            isOpen: chatPanel == .shortcuts
        ) {
            chatPanel = (chatPanel == .shortcuts ? nil : .shortcuts)
        }
    }

    // MARK: - Unified Top Bar (morphs between list and chat modes)

    // Floating top bar (glass strip + buttons). Full-width on compact; on the
    // regular split it's overlaid on just the chat detail so the glass doesn't
    // run across the sidebar and metadata columns.
    /// Both mount points pin this with `.ignoresSafeArea(edges: .top)` and
    /// `topChrome.top` adds the **window's** clearance back, so the bar's
    /// position is stated, not inherited. Neither obvious source for that
    /// inset works:
    ///
    /// - **Not the hierarchy** (a `GeometryReader`'s `safeAreaInsets`):
    ///   ancestors consume or zero the region — that was the original bug.
    ///   `agentTopBarContent` carries only `.padding(.top, 4)`, so an inherited
    ///   inset dropped the lozenge to physical-top + 4, under the notch, and
    ///   `safeAreaGlass` hid the evidence because it bleeds to the physical top
    ///   either way.
    /// - **Not `UIApplication`/`UIWindow` read during `body`**:
    ///   `UIWindow.safeAreaInsets` computes status-bar visibility, which queries
    ///   a SwiftUI preference, which synchronously re-enters this very body
    ///   evaluation — one nested pass through these frames overflows the
    ///   main-thread stack in Debug builds (deterministic launch crash,
    ///   ___chkstk_darwin SIGSEGV).
    ///
    /// So `WindowTopChrome` (mounted on `body`'s root) reads the window inset,
    /// status bar and reserved regions from UIKit callbacks outside any SwiftUI
    /// update and feeds the `topChrome` state. Catalyst has no status bar, so
    /// its inset reports 0 and the bar sits flush as before. Beside a corner
    /// camera the row moves up into the band and `topChromeExclusion` keeps
    /// its controls out of the camera's reserved region.
    /// True when the compact shell owns the single persistent top bar across tabs.
    /// Reads only `host.enabled` (flips only on compact <-> split or sign-in),
    /// never `activeRoute` or `revision`.
    private var usesShellTopBar: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if let host = rawShellTopBar as? RipulShellTopBarHost,
           host.enabled,
           shellTopBarRoute != nil,
           !showsSessionSplit {
            return true
        }
        #endif
        return false
    }

    /// Top-bar transition curve matching the active horizontal slide: easeOutQuint
    /// (`chatOpenAnimation`) when pushing into a chat or room topic, and
    /// `chatSlideSpring` when popping back to the list or room.
    private var topBarSlideAnimation: Animation {
        if isListMode { return chatSlideSpring }
        if roomTopicBar.hasActiveTopic { return chatOpenAnimation }
        return bridge.roomTopics.lastTopicTransitionWasPop ? chatSlideSpring : chatOpenAnimation
    }

    @ViewBuilder private var topBarOverlay: some View {
        if configuration.standalone || bridge.currentPageContext.showNativeHeader {
            // Hidden (not removed) only when the host hides the list-mode bar
            // (e.g. closed iPhone Duo portrait where list controls move into
            // the side rail). In normal compact mode the single unified bar
            // stays mounted and morphs in Liquid Glass between list and chat
            // (and across all compact tabs when shell-hosted).
            let hiddenForHostBar = slots.hidesListModeBar
                && isListMode
                && !showingMetadata
                && bridge.fileViewerTitle == nil
                && bridge.artefactPageTitle == nil
            if usesShellTopBar {
                // Shell overlay owns `TopSafeAreaGlass` and top-bar drawing;
                // mount only `unifiedTopBar` (which publishes its spec and
                // renders an empty placeholder locally).
                unifiedTopBar
                    .environment(\.ripulRailGutters, true)
                    .environment(\.ripulShellTopBarHidden, hiddenForHostBar)
                    .environment(\.ripulShellTopBarAnimation, topBarSlideAnimation)
                    .environment(\.ripulShellTopBarRevision, agentShellTopBarRevision(session: bridge.activeSession))
            } else {
                ZStack(alignment: .top) {
                    safeAreaGlass
                    unifiedTopBar
                        // The bar's gutter gives way beside the system's tab rail,
                        // as the chat's messages and composer do.
                        .environment(\.ripulRailGutters, true)
                        // Split-view detail column always renders its own local bar.
                        .environment(\.ripulShellTopBar, nil)
                        .topChromeExclusion(topChrome)
                        .padding(.top, topChrome.top)
                }
                .offset(y: parentGlobalY < 0 ? -parentGlobalY : 0)
                .opacity(hiddenForHostBar ? 0 : 1)
                .allowsHitTesting(!hiddenForHostBar)
                .accessibilityHidden(hiddenForHostBar)
            }
        }
    }

    /// Key tracking everything rendered inside `titleLozengeContent` so the
    /// shared shell top bar refreshes whenever the chat title, row metadata,
    /// shortcuts, or presented popover changes.
    private func agentShellTopBarRevision(session: ChatSession?) -> String {
        let unified = unifiedRow(for: session)
        let pickedModelId = session.flatMap { sessionModelIds[$0.id] } ?? ""
        let shortcuts = bridge.chatPins.items(for: session?.sourceChatId).map(\.id).joined(separator: ",")
        return [
            isListMode ? "L" : "C",
            showingMetadata ? "M" : "",
            commitViewInfo?.shortSha ?? "",
            chatPanel?.rawValue ?? "",
            showsRoomTopicsButton ? "RT" : "",
            roomTopicBar.revisionKey,
            session?.id ?? "",
            session?.displayName ?? "",
            unified?.id ?? "",
            unified?.title ?? "",
            unified?.messageCount.map(String.init) ?? "",
            unified?.projectName ?? "",
            unified?.gitBranch ?? "",
            pickedModelId,
            bridge.isAgentRunning ? "R" : "",
            shortcuts,
            rootBack?.title ?? "",
            topBarSubtitle(session: session) ?? ""
        ].joined(separator: "|")
    }

    /// Single top bar that stays fixed during swipe and morphs its content on completion.
    @ViewBuilder
    private var unifiedTopBar: some View {
        let activeSession = bridge.activeSession

        // File viewer overrides everything with its own bar
        if let fileTitle = bridge.fileViewerTitle {
            fileViewerTopBar(title: fileTitle)
        } else if let artefactTitle = bridge.artefactPageTitle {
            artefactPageTopBar(title: artefactTitle)
        } else {
            // `GlassTopBar` owns the single `GlassEffectContainer` (`glassSpacing`)
            // wrapping leading, persistent title pill, list "+" action, and trailing
            // menu so controls morph together without nested containers.
            agentTopBarContent(session: activeSession)
        }
    }

    /// Shows the primary "+" New Chat button beside the overflow menu in list mode.
    private var showsListNewChatButton: Bool {
        isListMode && !showingMetadata && commitViewInfo == nil && slots.onNewChat != nil
    }

    /// Inset so the pill doesn't overlap with buttons on either side.
    /// List mode carries "+" beside "…" (56 + 52 = 108); chat mode drops "+"
    /// so the title pill grows wider (56). A host accessory adds another 52.
    private var centerLozengeInset: CGFloat {
        56
            + ((showsListNewChatButton || showsRoomTopicsButton) ? 52 : 0)
            + (slots.topBarTrailingAccessory != nil ? 52 : 0)
    }

    /// The agent bar IS `GlassTopBar` — this screen supplies slot content only.
    /// Everything that used to justify a fork (screen-centred lozenge, glass
    /// morph namespace, contextual menu, host accessory) is a parameter now, and
    /// the swipe-down screen overview comes along for free.
    @ViewBuilder
    private func agentTopBarContent(session: ChatSession?) -> some View {
        GlassTopBar(
            title: "",
            leadingIcon: agentLeadingIcon,
            showLeading: hasAgentLeading,
            leadingIdentifier: agentLeadingIdentifier,
            leadingAccessibilityLabel: agentLeadingLabel,
            onLeading: agentLeadingAction(session: session),
            actionIcon: showsRoomTopicsButton
                ? "bubble.left.and.text.bubble.right"
                : (showsListNewChatButton ? "plus" : nil),
            onAction: showsRoomTopicsButton
                ? { chatPanel = .topics }
                : (showsListNewChatButton ? { slots.onNewChat?(nil) } : nil),
            actionLabel: showsRoomTopicsButton
                ? (roomTopicBar.openCount > 0 ? "Topics (\(roomTopicBar.openCount))" : "Topics")
                : (showsListNewChatButton ? "New Chat" : nil),
            // Keep the same source glass across list, chat and shell transitions.
            center: { titleLozengeContent(session: session) },
            centerOwnsGlass: false,
            centerOwnsPadding: true,
            centerIdentifier: "RipulAgentScreen.chatTitleMorphLozenge",
            // Matches the 8pt gap between "+" and "…" so controls stay separate
            // circles at rest and Liquid Glass morph when "+" enters or leaves.
            glassSpacing: 8,
            trailingOuter: agentHostAccessory,
            // Kick a favourites refresh as the menu opens. The fetch is async
            // so this presentation may still show the cached list, but Menu
            // content is rebuilt from state between presentations — the next
            // open is fresh even if every earlier trigger raced the relay boot.
            onMenuOpen: { Task { await refreshFavoriteDirectories() } },
            centerInset: centerLozengeInset,
            // Leave drags to the floating panel host or the open popover.
            switcherEnabled: slots.onExpandFromPanel == nil && chatPanel == nil,
            // Taps are owned directly by `titleLozengeContent` so header buttons
            // (Shortcuts, screen help) and disclosed controls sit outside them.
            onDoubleTapTitle: nil,
            onTapTitle: nil,
            menuKey: agentMenuKey(session: session)
        ) {
            agentMenuContent(session: session)
        }
        .popovers(
            title: chatTitleAvailable ? chatPopover(for: .title, session: session) : nil,
            action: showsRoomTopicsButton ? chatPopover(for: .topics, session: session) : nil
        )
        // `RipulAgentScreen` resolves `rootBack` itself (including `rootBackSource`
        // and keyboard dismissal), so clear the environment key for `GlassTopBar`.
        .environment(\.ripulRootBack, nil)
        // Sync the title bar to the chat<->list and room<->topic slides so the
        // lozenge, title and buttons travel on the SAME timeline as the panel.
        .animation(isListMode ? chatSlideSpring : chatOpenAnimation, value: isListMode)
        .animation(roomTopicBar.hasActiveTopic ? chatOpenAnimation : chatSlideSpring, value: roomTopicBar.hasActiveTopic)
        .animation(.spring(response: 0.6, dampingFraction: 0.65), value: showingMetadata)
    }

    private var chatTitleAvailable: Bool {
        !isListMode
            && !showingMetadata
            && bridge.fileViewerTitle == nil
            && bridge.artefactPageTitle == nil
            && commitViewInfo == nil
    }

    private func toggleTitleInspector() {
        bridge.logToWebConsole("[AgentScreen] title lozenge double-tap -> Inspector")
        bridge.toggleElementDebugger()
    }

    /// Shortcuts and the title share the same glass pill. Only the presenting
    /// source can clear its selection when UIKit dismisses a popover.
    private func chatPopover(for source: ChatPanel, session: ChatSession?) -> GlassTopBarPopover {
        let panel: ChatPanel = source == .title && chatPanel == .shortcuts ? .shortcuts : source
        let presented = Binding<Bool>(
            get: { chatPanel == panel },
            set: { if !$0, chatPanel == panel { chatPanel = nil } }
        )
        return GlassTopBarPopover(isPresented: presented) { close in
            AnyView(chatPopoverContent(panel, session: session, close: close))
        }
    }

    @ViewBuilder
    private func chatPopoverContent(_ panel: ChatPanel, session: ChatSession?, close: @escaping () -> Void) -> some View {
        if panel == .shortcuts, let chatId = session?.sourceChatId ?? activeSourceChatId {
            ChatPinsPanel(
                chatId: chatId,
                pins: bridge.chatPins,
                bridge: bridge,
                onOpenShortcut: { shortcut in
                    close()
                    openLozengeShortcut(shortcut)
                },
                onClose: close
            )
            .padding(14)
            .frame(idealWidth: 360, maxWidth: 380, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        } else {
            let topicPanel = panel == .topics || roomTopicBar.hasActiveTopic
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    lozengeHeader(session: session, expanded: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .modifier(TitleTapGestures(
                            onTap: close,
                            onDoubleTap: toggleTitleInspector
                        ))
                    if !topicPanel {
                        ChatCostLozengeBadge(store: bridge.chatCost, chatId: session?.sourceChatId, expanded: true)
                        if slots.movesChatControlsToDuoRail, let screenTip = slots.screenTip {
                            screenTip("chat")
                        }
                    }
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.ripulIcon(size: 11, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                            .frame(width: 28, height: 28)
                            .background(.fill.tertiary, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(panel == .topics ? "Close topics navigator" : "Close panel")
                    .uiKitIdentifier(topicPanel
                        ? "RipulAgentScreen.chatTitleMorphLozenge.closeTopics"
                        : "RipulAgentScreen.chatTitleMorphLozenge.closeTitle")
                }
                if panel == .topics {
                    RoomTopicsBarPanel(controller: bridge.roomTopics, onClose: close)
                } else if roomTopicBar.hasActiveTopic {
                    RoomTopicInfoBarPanel(
                        controller: bridge.roomTopics,
                        roomName: session?.displayName ?? "Room",
                        onClose: close
                    )
                } else {
                    expandedTitleContent(session: session, shortcutsOnly: false, close: close)
                }
            }
            .padding(14)
            .frame(idealWidth: 360, maxWidth: 380, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func expandedTitleContent(session: ChatSession?, shortcutsOnly: Bool, close: @escaping () -> Void) -> some View {
        let unified = session.flatMap { unifiedRow(for: $0) }
        return ExpandedChatTitleContent(
            metadata: shortcutsOnly ? [] : expandedTitleMetadata(session: session, unified: unified),
            costStore: shortcutsOnly ? nil : bridge.chatCost,
            costChatId: session?.sourceChatId,
            shortcuts: Array(pinnedItems.filter { !$0.isNote }.prefix(3)).map { .init(id: $0.id, title: $0.title, symbol: $0.symbol, url: $0.url) },
            shortcutsOnly: shortcutsOnly,
            onOpenShortcut: { url in
                close()
                openLozengeShortcutURL(url)
            },
            onPreviousUserMessage: { bridge.scrollToUserMessage(direction: "up") },
            onNextUserMessage: { bridge.scrollToUserMessage(direction: "down") },
            onScrollToBottom: { bridge.scrollToBottom() }
        )
    }

    private func expandedTitleMetadata(session: ChatSession?, unified: UnifiedSession?) -> [ExpandedChatTitleContent.MetadataRow] {
        let pickedModelId: String? = session.flatMap { sessionModelIds[$0.id] }
        let modelIdentity = ModelIdentity.resolve(modelId: pickedModelId)
            ?? unified.flatMap { ModelIdentity.resolve(modelId: $0.model) }

        var rows: [ExpandedChatTitleContent.MetadataRow] = []
        if let identity = modelIdentity {
            let providerBit = unified?.providerLabel.flatMap { $0.isEmpty ? nil : $0 }
            rows.append(.init(
                icon: "cpu",
                text: [identity.label, providerBit].compactMap { $0 }.joined(separator: " \u{00B7}")
            ))
        } else if let session, let sub = topBarSubtitle(session: session) {
            rows.append(.init(icon: "cpu", text: sub))
        }
        if let machine = unified?.machineName ?? session?.remoteMachineName, !machine.isEmpty {
            rows.append(.init(icon: "desktopcomputer", text: machine))
        }
        // Describe this chat's fixed origin, independently of the app startup
        // preference. Keep it in the expanded title, off the conversation canvas.
        if let session {
            if session.sourceChatId.hasPrefix("mac_") || session.hostChatId?.hasPrefix("mac_") == true {
                rows.append(.init(icon: "externaldrive", text: "Direct · History on the Mac"))
            } else if session.remoteMachineName != nil {
                rows.append(.init(icon: "cloud", text: "Relay · History in Ripul cloud"))
            }
        }
        let projectPathName = unified?.projectPath.map { URL(fileURLWithPath: $0).lastPathComponent }
        if let project = unified?.projectName ?? projectPathName, !project.isEmpty {
            let branch = unified?.gitBranch.flatMap { $0.isEmpty ? nil : $0 }
            rows.append(.init(
                icon: "folder",
                text: [project, branch].compactMap { $0 }.joined(separator: " \u{00B7}")
            ))
        }
        if let unified {
            var activityBits: [String] = []
            if let count = unified.messageCount { activityBits.append("\(count) messages") }
            activityBits.append("active \(RelativeTimeText.string(for: unified.lastUsed, relativeTo: Date()))")
            rows.append(.init(icon: "clock", text: activityBits.joined(separator: " \u{00B7}")))
        }
        if let tags = unified?.tags, !tags.isEmpty {
            rows.append(.init(icon: "tag", text: tags.joined(separator: " \u{00B7}")))
        }
        return rows
    }

    /// Whether the leading slot shows a button in the current layout/mode.
    private var hasAgentLeading: Bool {
        if roomTopicBar.hasActiveTopic { return true }
        if slots.onExpandFromPanel != nil, !isListMode, !showingMetadata, commitViewInfo == nil {
            return true
        }
        #if targetEnvironment(macCatalyst)
        if canShowSessionSplit { return true }
        #endif
        return (!showsSessionSplit || showingMetadata || commitViewInfo != nil)
            && (!isListMode || slots.showingSidebar != nil || rootBack != nil)
    }

    private var showsExpandFromPanelLeading: Bool {
        !roomTopicBar.hasActiveTopic && slots.onExpandFromPanel != nil && !isListMode && !showingMetadata && commitViewInfo == nil
    }

    /// Leading icon driven through `GlassTopBar`'s built-in leading button so
    /// the same persistent glass circle morphs smoothly between `line.3.horizontal`
    /// and `chevron.left` across list <-> chat and across all compact tabs.
    private var agentLeadingIcon: String {
        if roomTopicBar.hasActiveTopic { return "chevron.left" }
        if showsExpandFromPanelLeading { return "arrow.up.left.and.arrow.down.right" }
        #if targetEnvironment(macCatalyst)
        if canShowSessionSplit { return "sidebar.left" }
        #endif
        return (isListMode && rootBack == nil) ? "line.3.horizontal" : "chevron.left"
    }

    private var agentLeadingIdentifier: String {
        if roomTopicBar.hasActiveTopic { return "AgentScreen.topBar.topicBackButton" }
        if showsExpandFromPanelLeading { return "AgentScreen.topBar.expandFromPanel" }
        #if targetEnvironment(macCatalyst)
        if canShowSessionSplit { return "AgentScreen.topBar.sessionColumnToggle" }
        #endif
        return "AgentScreen.topBar.leadingButton"
    }

    private var agentLeadingLabel: String {
        if roomTopicBar.hasActiveTopic { return "Back to room" }
        if showsExpandFromPanelLeading { return "Open chat at full size" }
        #if targetEnvironment(macCatalyst)
        if canShowSessionSplit { return "Toggle Sessions Sidebar" }
        #endif
        if let rootBack, isListMode || (rootBack.includesChat && !showingMetadata && commitViewInfo == nil) {
            return "Back to \(rootBack.title)"
        }
        return isListMode ? "Show app sidebar" : "Back to sessions"
    }

    private func agentLeadingAction(session: ChatSession?) -> () -> Void {
        if roomTopicBar.hasActiveTopic {
            return {
                chatPanel = nil
                bridge.hostingWindow?.endEditing(true)
                bridge.roomTopics.popTopic()
            }
        }
        if let expand = slots.onExpandFromPanel, showsExpandFromPanelLeading {
            return expand
        }
        #if targetEnvironment(macCatalyst)
        if canShowSessionSplit {
            return {
                showingSessionList.wrappedValue = false
                columnVisibility.wrappedValue = columnVisibility.wrappedValue == .detailOnly ? .all : .detailOnly
            }
        }
        #endif
        return unifiedLeadingAction(session: session)
    }

    /// Host chrome (e.g. WAC's minimize button). It sits OUTBOARD of the
    /// screen's own ellipsis — hence `trailingOuter`, not `trailingAccessory`.
    private var agentHostAccessory: (() -> AnyView)? {
        guard let accessory = slots.topBarTrailingAccessory else { return nil }
        return { AnyView(accessory().transition(.scale.combined(with: .opacity))) }
    }

    /// Split out of the bar expression: with all branches inline the type
    /// checker gives up ("unable to type-check in reasonable time") on iOS.
    @ViewBuilder
    private func agentMenuContent(session: ChatSession?) -> some View {
        if roomTopicBar.hasActiveTopic {
            activeTopicMenuItems
        } else {
            regularAgentMenuContent(session: session)
        }
    }

    @ViewBuilder
    private var activeTopicMenuItems: some View {
        Button {
            bridge.roomTopics.onToggleActiveTopicStatus?()
        } label: {
            Label(
                roomTopicBar.activeTopicStatus == "closed" ? "Reopen topic" : "Resolve topic",
                systemImage: roomTopicBar.activeTopicStatus == "closed" ? "arrow.uturn.backward.circle" : "checkmark.circle"
            )
        }
        .uiKitIdentifier("AgentScreen.topicMenu.toggleStatus")

        if roomTopicBar.activeTopicForked {
            Label("Forked · Isolated context", systemImage: "arrow.triangle.branch")
        } else if roomTopicBar.activeTopicCanFork {
            Button {
                bridge.roomTopics.onRequestForkActiveTopic?()
            } label: {
                Label("Fork into own chat", systemImage: "arrow.triangle.branch")
            }
            .uiKitIdentifier("AgentScreen.topicMenu.fork")
        }

        Divider()

        Button {
            chatPanel = nil
            bridge.roomTopics.selectViewMode(.topics)
        } label: {
            Label("All topics", systemImage: "bubble.left.and.text.bubble.right")
        }
        .uiKitIdentifier("AgentScreen.topicMenu.allTopics")

        Button {
            chatPanel = nil
            bridge.roomTopics.selectViewMode(.feed)
        } label: {
            Label("All room feed", systemImage: "text.alignleft")
        }
        .uiKitIdentifier("AgentScreen.topicMenu.allFeed")
    }

    @ViewBuilder
    private func regularAgentMenuContent(session: ChatSession?) -> some View {
        // First in a group chat's menu, and in no other: what the people the
        // owner invited may use of the owner's. It had been a member's row in
        // the Invite by Email sheet, where nobody looking for it would look.
        if !isListMode, !showingMetadata, let session, isOwnedGroupChat(session) {
            Section {
                Button {
                    NotificationCenter.default.post(name: .ripulShowChatPermissions, object: bridge,
                                                    userInfo: ["chatId": session.sourceChatId])
                } label: {
                    Label("Permissions", systemImage: "person.badge.key")
                    Text("What people in this chat may use")
                }
                .uiKitIdentifier("AgentScreen.contextMenu.permissionsButton")
            }
        }
        if !isListMode, let session, let move = slots.onMoveToWindow {
            Button("Move to New Window", systemImage: "macwindow.badge.plus") {
                let row = model.unifiedSessions.first { $0.matchKeys.contains(session.sourceChatId) || $0.matchKeys.contains(session.id) }
                move(row?.id ?? session.sourceChatId)
            }
            .accessibilityIdentifier("Workspace.moveSessionToWindow")
        } else if !isListMode, let session, supportsMultipleWindows, let open = workspace?.openWindow {
            Button("Open in New Window", systemImage: "rectangle.on.rectangle") {
                let row = model.unifiedSessions.first { $0.matchKeys.contains(session.sourceChatId) || $0.matchKeys.contains(session.id) }
                open(row?.id ?? session.sourceChatId)
            }
            .accessibilityIdentifier("Workspace.openSessionWindow")
        }
        if showingMetadata {
            metadataMenuItems
        } else if isListMode {
            sessionListMenuItems
        } else {
            if let minimize = slots.onMinimizeChat {
                Button(action: minimize) {
                    Label("Minimise Chat", systemImage: "pip.enter")
                }
                .uiKitIdentifier("AgentScreen.contextMenu.minimizeChatButton")
            }
            if let info = commitViewInfo, session?.id == info.tabId {
                Button {
                    resumeCommitSession(info)
                } label: {
                    Label("Resume Session", systemImage: "play.fill")
                }
                .uiKitIdentifier("AgentScreen.contextMenu.resumeButton")
            }
            if !metadataIsDocked {
                Button {
                    metadataOffset = detailOverlayWidth
                    showingMetadata = true
                } label: { Label("Session Info", systemImage: "info.circle") }
                .uiKitIdentifier("AgentScreen.contextMenu.sessionInfo")
            } else {
                Section("Details") { metadataMenuItems }
            }
            agentMenuItems(session: session)
        }
        if let hostMenuItems = slots.hostMenuItems {
            Section { hostMenuItems() }.ripulThemedListRows()
        }
    }

    /// Keeps what the chat's menu depends on fresh as the active chat changes.
    /// A view of its own, in the background, so it adds no closure to `body`,
    /// whose modifier chain is at the type checker's limit.
    private var menuFactsWatcher: some View {
        Color.clear.frame(width: 0, height: 0)
            .task(id: codexFastModeContext) {
                async let groups: Void = refreshGroupChats()
                let session = bridge.activeSession
                let rawRoomId = session?.sourceChatId
                let canonicalRoomId = rawRoomId.flatMap { bridge.canonicalHostChatId(for: $0) } ?? rawRoomId
                bridge.roomTopics.setRoom(canonicalRoomId, tokenProvider: tokenProvider)
                await codexFastMode.refresh(bridge: bridge, chatId: session?.sourceChatId,
                    modelId: session.flatMap { sessionModelIds[$0.id] })
                await groups
            }
            .onReceive(NotificationCenter.default.publisher(for: .ripulChatMembershipChanged)) { _ in
                Task { await refreshGroupChats() }
            }
            // The menu's Thinking / Screenshots / Status updates palettes read
            // the navigation store, which this screen does not observe; mirror
            // them so the menu key moves with them.
            .onReceive(bridge.navigationStore.$showThinkingMode) { mode in
                if menuThinkingMode != mode { menuThinkingMode = mode }
            }
            .onReceive(bridge.navigationStore.$showWorkingImagesMode) { mode in
                if menuWorkingImagesMode != mode { menuWorkingImagesMode = mode }
            }
            .onReceive(bridge.navigationStore.$showStatusUpdatesMode) { mode in
                if menuStatusUpdatesMode != mode { menuStatusUpdatesMode = mode }
            }
            .onReceive(bridge.roomTopics.$barSnapshot) { snapshot in
                if roomTopicBar.activeTopicId != snapshot.activeTopicId { chatPanel = nil }
                if roomTopicBar != snapshot { roomTopicBar = snapshot }
            }
    }

    /// Which chats have another person in them, as the session list's Group
    /// Chats filter asks it. Keeps the last answer when the page cannot say.
    private func refreshGroupChats() async {
        guard !configuration.standalone, let keys = await bridge.getGroupChatIds(), keys != groupChatKeys else { return }
        groupChatKeys = keys
    }

    /// A chat of the user's own with someone invited to it. A chat reached by
    /// someone else's invitation is a group chat too, but its permissions are
    /// its owner's to set, on their Mac.
    private func isOwnedGroupChat(_ session: ChatSession) -> Bool {
        guard !configuration.standalone, session.isSharedGuest != true, !groupChatKeys.isEmpty else { return false }
        return [session.sourceChatId, session.id, session.hostChatId].contains { key in
            guard let key else { return false }
            return groupChatKeys.contains(key) || groupChatKeys.contains(UnifiedSession.canonicalKey(key))
        }
    }

    @ViewBuilder
    private var metadataMenuItems: some View {
        if let session = bridge.activeSession {
            Button("Add description", systemImage: "text.alignleft") {
                metadataEditRequest = .init(chatId: session.sourceChatId, editor: .description)
            }
            .uiKitIdentifier("AgentScreen.metadataMenu.addDescription")
            Button("Add note", systemImage: "note.text.badge.plus") {
                metadataEditRequest = .init(chatId: session.sourceChatId, editor: .note)
            }
            .uiKitIdentifier("AgentScreen.metadataMenu.addNote")
            Divider()
        }
        Button {
            NotificationCenter.default.post(name: .ripulShowDevTools, object: nil)
        } label: {
            Label("Console Logs", systemImage: "doc.text.magnifyingglass")
        }
        .uiKitIdentifier("AgentScreen.metadataMenu.consoleLogsButton")
    }

    // MARK: - Unified Bar Properties

    private func unifiedLeadingAction(session: ChatSession?) -> () -> Void {
        if showingMetadata {
            return { showingMetadata = false }
        }
        if let info = commitViewInfo, session?.id == info.tabId {
            return { dismissCommitView() }
        }
        if let rootBack, isListMode || rootBack.includesChat {
            // Back where the host opened this screen (or this chat) from.
            return {
                bridge.hostingWindow?.endEditing(true)
                rootBack.handler.goBack()
            }
        }
        if isListMode {
            return {
                if let showingSidebar = slots.showingSidebar {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { showingSidebar.wrappedValue.toggle() }
                }
            }
        } else {
            return {
                // As the swipe back does: the composer gives up focus, keeping
                // its draft, rather than taking it again when the chat returns.
                bridge.hostingWindow?.endEditing(true)
                withAnimation(chatSlideSpring) {
                    showingSessionList.wrappedValue = true
                }
            }
        }
    }

    /// Keep the source pill compact while iOS presents and dismisses the popover.
    private func titleLozengeContent(session: ChatSession?) -> some View {
        let inChat = chatTitleAvailable
        let showTip = (isListMode || (inChat && !slots.movesChatControlsToDuoRail)) && slots.screenTip != nil
        let showPins = inChat && !roomTopicBar.hasActiveTopic
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                lozengeHeader(session: session, expanded: false)
                if inChat && !roomTopicBar.hasActiveTopic {
                    ChatCostLozengeBadge(store: bridge.chatCost, chatId: session?.sourceChatId, expanded: false)
                }
            }
            .clipped()
            .padding(.leading, 12)
            .padding(.trailing, showPins ? 2 : (showTip ? 8 : 12))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .modifier(TitleTapGestures(
                onTap: inChat ? { chatPanel = .title } : nil,
                onDoubleTap: toggleTitleInspector
            ))
            if showPins {
                lozengePinButton(session: session)
            }
            if showTip, let screenTip = slots.screenTip {
                screenTip(isListMode ? "agent" : "chat").padding(.trailing, 8)
            }
        }
    }

    /// The compact title and popover show the same chat identity.
    @ViewBuilder
    private func lozengeHeader(session: ChatSession?, expanded: Bool) -> some View {
        if let unified = unifiedRow(for: session) {
            // Same component as the session list, compact presentation. The
            // header used to derive its own model from the picker cache, which
            // falls back to the provider's DEFAULT when the user has never
            // picked — so it named a model the session wasn't running, and
            // disagreed with the list row for the same session. One component,
            // one derivation.
            let pickedModelId: String? = session.flatMap { sessionModelIds[$0.id] }
            let icon: String? = unified.machineName.flatMap { machineIcons[$0] }
            UnifiedSessionRow(
                sessionStore: bridge.sessionList,
                session: unified,
                presentation: .lozenge,
                modelIdOverride: pickedModelId,
                machineIcon: icon,
                titleLineLimit: expanded ? 2 : 1
            )
            // While the agent works the pill fills its slot: hugging the
            // current tool's name, it changed width with every tool, and every
            // change morphed the glass of the whole bar (18 October 2026).
            .frame(maxWidth: expanded || bridge.isAgentRunning ? .infinity : nil, alignment: .leading)
        } else {
            let showTip = isListMode && slots.screenTip != nil
            VStack(alignment: (showTip || expanded) ? .leading : .center, spacing: 1) {
                Text(unifiedTitle(session: session))
                    .font(.ripul(.caption))
                    .fontWeight(.semibold)
                    .foregroundColor(.ripul(.text))
                    .lineLimit(expanded ? 2 : 1)
                    .contentTransition(.interpolate)
                if let sub = unifiedSubtitle(session: session) {
                    Text(sub)
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                        .contentTransition(.interpolate)
                }
            }
        }
    }

    /// The session-list row for the chat currently on screen.
    ///
    /// nil in the list / metadata / commit / file-viewer states — the bar names
    /// the screen there, not a session — and for a brand-new chat that hasn't
    /// reached the list yet. All of those fall back to the plain title pair.
    private func unifiedRow(for session: ChatSession?) -> UnifiedSession? {
        guard !isListMode,
              !showingMetadata,
              !roomTopicBar.hasActiveTopic,
              bridge.fileViewerTitle == nil,
              bridge.artefactPageTitle == nil,
              let session else { return nil }
        if let info = commitViewInfo, session.id == info.tabId { return nil }
        // `activeRow`, not a scan of `unifiedSessions`: this runs in body, and
        // reading the array subscribes the whole screen to every row.
        if session.id == bridge.activeSessionId { return model.activeRow }
        return model.row(representing: session)
    }

    private func unifiedTitle(session: ChatSession?) -> String {
        if showingMetadata { return "Session Info" }
        if roomTopicBar.hasActiveTopic {
            return roomTopicBar.activeTopicTitle ?? "Topic"
        }
        if let info = commitViewInfo, session?.id == info.tabId {
            return info.sessionTitle
        }
        return isListMode ? "Agents" : (session?.displayName ?? "New Chat")
    }

    private func unifiedSubtitle(session: ChatSession?) -> String? {
        if showingMetadata { return session?.displayName }
        if roomTopicBar.hasActiveTopic {
            return session?.displayName ?? "Room"
        }
        if let info = commitViewInfo, session?.id == info.tabId {
            return info.shortSha
        }
        return isListMode ? nil : topBarSubtitle(session: session)
    }

    /// An artefact's full page borrows the file viewer's bar: ONE native back
    /// button, so the web page draws none of its own. No menu — an artefact owns
    /// everything else about its draw.
    @ViewBuilder
    private func artefactPageTopBar(title: String) -> some View {
        GlassTopBar(
            title: title,
            subtitle: "Artefact",
            screenKey: "artefacts",
            screenTip: slots.screenTip,
            onLeading: { bridge.requestArtefactPageClose() },
            trailingOuter: agentHostAccessory,
            centerInset: centerLozengeInset
        ) {
            EmptyView()
        }
    }

    @ViewBuilder
    private func fileViewerTopBar(title: String) -> some View {
        GlassTopBar(
            title: title,
            subtitle: "Viewing File",
            screenKey: "files",
            screenTip: slots.screenTip,
            onLeading: { bridge.requestFileViewerClose() },
            trailingOuter: agentHostAccessory,
            centerInset: centerLozengeInset
        ) {
            let isFav = bridge.fileViewerFilePath.map { favoriteFiles.contains($0) } ?? false
            Button {
                if let path = bridge.fileViewerFilePath {
                    toggleFavorite(path: path)
                }
            } label: {
                Label(isFav ? "Unfavourite" : "Favourite", systemImage: isFav ? "star.fill" : "star")
            }
            .uiKitIdentifier("AgentScreen.fileViewer.menu.favouriteButton")

            if let onNavigateToFiles = slots.onNavigateToFiles {
                Button {
                    onNavigateToFiles()
                } label: {
                    Label("Saved Files", systemImage: "folder.fill")
                }
                .uiKitIdentifier("AgentScreen.fileViewer.menu.savedFilesButton")
            }

            Section {
                ControlGroup {
                    // Drive the isolated StandaloneFileViewer (its OWN web view) via the
                    // same NotificationCenter events the Files tab posts — NOT the main
                    // chat bridge, which no longer hosts the viewer.
                    Button { NotificationCenter.default.post(name: .ripulFileViewerZoomOut, object: nil) } label: {
                        Label("Zoom Out", systemImage: "minus.magnifyingglass")
                    }
                    .uiKitIdentifier("AgentScreen.fileViewer.menu.zoomOutButton")
                    Button { NotificationCenter.default.post(name: .ripulFileViewerZoomReset, object: nil) } label: {
                        Label("Reset", systemImage: "1.magnifyingglass")
                    }
                    .uiKitIdentifier("AgentScreen.fileViewer.menu.zoomResetButton")
                    Button { NotificationCenter.default.post(name: .ripulFileViewerZoomIn, object: nil) } label: {
                        Label("Zoom In", systemImage: "plus.magnifyingglass")
                    }
                    .uiKitIdentifier("AgentScreen.fileViewer.menu.zoomInButton")
                }
            }.ripulThemedListRows()
            .menuActionDismissBehavior(.disabled)

            Divider()
            Button { NotificationCenter.default.post(name: .ripulFileViewerToggleWordWrap, object: nil) } label: {
                Label("Toggle Word Wrap", systemImage: "text.word.spacing")
            }
            .uiKitIdentifier("AgentScreen.fileViewer.menu.wordWrapButton")

            if bridge.fileViewerIsMarkdown {
                Divider()
                Button { NotificationCenter.default.post(name: .ripulFileViewerToggleRaw, object: nil) } label: {
                    Label("Toggle Raw", systemImage: "doc.plaintext")
                }
                .uiKitIdentifier("AgentScreen.fileViewer.menu.toggleRawButton")
            }
        }
    }

    private func topBarSubtitle(session: ChatSession?) -> String? {
        guard let session else { return nil }
        if rawModeSessions.contains(session.id) || ProviderConstants.isCliProvider(session.provider) {
            let provider = sessionProviders[session.id] ?? session.providerLabel ?? ProviderConstants.legacyLabel(for: session.provider ?? ProviderConstants.defaultCliProvider.providerKey ?? "claude-cli")
            let rawModels = rawModelsForSession(session)
            let currentModelId = currentRawModelId(for: session)
            let modelName = rawModels.first(where: { $0.id == currentModelId })?.name ?? ""
            return formatLozengeModel(name: modelName, provider: provider)
        }
        return session.remoteMachineName
    }

    /// The host's Solutions route, resolved against this screen's token
    /// provider. nil ⇒ no row and an inert sheet — see
    /// `RipulSessionsConfiguration.solutionManagement`.
    private var solutionManagement: RipulSolutionManagement? {
        configuration.solutionManagement?(tokenProvider)
    }

    // MARK: - Menu Items

    /// Extracted to the public SessionListMenu so the first-party shell's
    /// root bar can offer the same actions — one menu, two chromes.
    @ViewBuilder
    private var sessionListMenuItems: some View {
        SessionListMenu(
            bridge: bridge,
            model: model,
            cache: cache,
            showingSessionList: showingSessionList,
            onShowModelPicker: {
                if let newChat = slots.onNewChat { newChat(nil) }
                else { modelPickerTarget = .newSession }
            },
            usesUnifiedCreation: slots.onNewChat != nil,
            showsSolutions: solutionManagement != nil
        )
    }

    /// Every state input the CURRENT mode's menu renders, flattened. This keys
    /// the menu host's `.equatable()` gate (see GlassTopBar.menuKey): while
    /// the key is unchanged, screen-body re-runs — which happen on every
    /// bridge publish during streaming — cannot re-resolve the menu, and an
    /// OPEN menu therefore stops flashing. The mode prefix guarantees a
    /// re-resolve when `agentMenuContent` switches branches. MAINTENANCE: a
    /// new state-dependent menu item must add its inputs here, or it renders
    /// stale until an existing input changes.
    private var codexFastModeContext: String {
        let session = bridge.activeSession
        return [session?.sourceChatId ?? "", session.map { currentRawModelId(for: $0) } ?? "",
                String(bridge.availableModels.count), String(bridge.isConnected), String(bridge.isSessionsReady)].joined(separator: "|")
    }

    private func agentMenuKey(session: ChatSession?) -> String {
        if roomTopicBar.hasActiveTopic { return "topic|\(roomTopicBar.revisionKey)" }
        if showingMetadata { return "meta|\(session?.sourceChatId ?? "-")" }
        if isListMode {
            // SessionListMenu renders from the machines roster (default-machine
            // entries) and deliberately does not observe it — this key is what
            // refreshes it.
            let defaultMachineId = (cache.object(forKey: "ripulDefaultMachineId") as? String) ?? ""
            let machines = model.machines
                .map { "\($0.machineId):\($0.isOnline ? "1" : "0"):\($0.displayName)" }
                .joined(separator: ",")
            let cmsAgents = RipulCmsAgents.isEnabled ? "cms" : "native"
            return "list|\(defaultMachineId)|\(machines)|\(cmsAgents)"
        }
        var parts: [String] = [
            "chat",
            session?.id ?? "-",
            session?.sourceChatId ?? "-",
            metadataIsDocked ? "metadata-docked" : "metadata-hidden",
            session?.provider ?? "-",
            session?.remoteMachineName == nil ? "local" : "remote",
            (commitViewInfo != nil && session?.id == commitViewInfo?.tabId) ? "commit" : "-",
            showNativeChatScroller ? "native" : "web",
            menuThinkingMode,
            menuWorkingImagesMode,
            menuStatusUpdatesMode,
            session.map { rawModeSessions.contains($0.id) ? "raw" : "std" } ?? "-",
            favoriteDirectories.joined(separator: ","),
            sessionWorkingDirectory ?? "-",
            hostWorkingDirectory ?? "-",
            slots.onInviteByEmail != nil || slots.onInvitePeople != nil ? "invite" : "-",
            session.map { isOwnedGroupChat($0) ? "permissions" : "-" } ?? "-",
            slots.onMinimizeChat != nil ? "minimize" : "-",
            slots.onMoveToWindow != nil ? "moveToWindow" : "-",
            cache.bool(forKey: "showElementDebuggerMenu") ? (elementDebuggerActive ? "dbg1" : "dbg0") : "-",
            cache.bool(forKey: "enableNoteInjection") ? "notes" : "-",
            bridge.selectedEffort ?? "-",
            codexFastMode.menuKey,
        ]
        #if os(iOS)
        parts.append(bridge.browserPreviewAvailable ? "browser-preview" : "no-browser-preview")
        #endif
        if let session, rawModeSessions.contains(session.id) || ProviderConstants.isCliProvider(session.provider) {
            let rawModels = rawModelsForSession(session)
            let currentModelId = currentRawModelId(for: session)
            parts.append(rawModels.first(where: { $0.id == currentModelId }).map { shortModelName($0.name) } ?? "Default")
        } else {
            parts.append(selectedModelName)
        }
        return parts.joined(separator: "|")
    }

    @ViewBuilder
    private func agentMenuItems(session: ChatSession?) -> some View {
        Button {
            if let newChat = slots.onNewChat { newChat(nil); return }
            Task {
                bridge.logSessionStartMarker("ios.tap", extra: "source=AgentScreen.menu.newChat")
                if let chatId = await bridge.createNewChat() {
                    await model.applyActiveTagFilterIfNeeded(to: chatId)
                }
            }
        } label: {
            Label("New Chat", systemImage: "plus.message")
        }
        .uiKitIdentifier("AgentScreen.contextMenu.newChatButton")

        // Where the turn runs, which model runs it, how hard it thinks. These
        // three decide what sending a message actually does, so they lead the
        // menu — everything below is a session action or a debug switch. Effort
        // travels with the model on purpose: the level is global but the range
        // is per-model, and split apart they read as unrelated controls.
        if !configuration.standalone, let session, session.remoteMachineName != nil {
            // Opens a sheet rather than a submenu: every favourite shares the
            // same long parent path, so as flat menu rows they read as one
            // repeated string truncated before the part that differs. A menu
            // row cannot show the repo name larger than its path — UIMenu keeps
            // the title and drops the layout — so the list moved to a real view.
            Button {
                workingDirectoryPickerSession = session.id
                showingWorkingDirectoryPicker = true
                Task { await refreshFavoriteDirectories(sessionId: session.id) }
            } label: {
                Label(workingDirectoryMenuTitle, systemImage: "folder.badge.gearshape")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.workingDirectoryMenu")
        }

        if !configuration.standalone {
        // Both branches open the SAME picker — sections, pins, search, billing
        // subtitles — differing only in which models it lists. They used to be
        // two nested `Menu` trees, which meant the chat's model change was the
        // one place in the app you couldn't see what a model would cost or pin
        // the one you keep coming back to.
        // A chat reached through someone else's invitation runs on THEIR host
        // with THEIR model and effort. Now that a guest's row carries the real
        // provider (so the CLI branches below would otherwise apply), offer no
        // model or effort control at all — the relay refuses those commands
        // from a guest, and a picker that silently does nothing is worse than
        // none.
        if let session, session.isSharedGuest == true {
            EmptyView()
        } else if let session, rawModeSessions.contains(session.id) || ProviderConstants.isCliProvider(session.provider) {
            let rawModels = rawModelsForSession(session)
            let currentModelId = currentRawModelId(for: session)
            let currentModelName = rawModels.first(where: { $0.id == currentModelId }).map { shortModelName($0.name) } ?? "Default"
            Button {
                modelPickerTarget = .raw(sessionId: session.id)
            } label: {
                Label(currentModelName, systemImage: "cpu")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.rawModelMenu")
        } else {
            Button {
                modelPickerTarget = .global
            } label: {
                Label(selectedModelName, systemImage: "cpu")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.modelMenu")
        }

        if let session, session.isSharedGuest != true,
           session.provider == "claude-cli", codexModelMachineId(for: session) != nil {
            Button { accountPickerSession = session } label: {
                Label("Claude account", systemImage: "person.crop.circle")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.claudeAccount")
        }
        if let session, session.isSharedGuest != true,
           session.provider == "antigravity-cli", codexModelMachineId(for: session) != nil {
            Button { accountPickerSession = session } label: {
                Label("Antigravity account", systemImage: "person.crop.circle")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.antigravityAccount")
        }

        // Reasoning effort (orthogonal to the model) — CLI sessions.
        if let session, session.isSharedGuest != true,
           rawModeSessions.contains(session.id) || ProviderConstants.isCliProvider(session.provider) {
            let levels = effortLevels(for: session)
            if levels.isEmpty {
                Label("Effort · Fixed", systemImage: "gauge.with.dots.needle.33percent")
            } else {
                RipulMenu { MenuIcons {
                    Button { Task { await bridge.setEffort(nil) } } label: {
                        HStack {
                            Text("Default")
                            if bridge.selectedEffort == nil { Image(systemName: "checkmark") }
                        }
                    }
                    ForEach(levels, id: \.self) { level in
                        Button { Task { await bridge.setEffort(level) } } label: {
                            HStack {
                                Text(ModelPickerEffort.label(level))
                                if bridge.selectedEffort == level { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }} label: {
                    Label(
                        bridge.selectedEffort.map { "Effort · \(ModelPickerEffort.label($0))" } ?? "Effort",
                        systemImage: "gauge.with.dots.needle.33percent"
                    )
                }
                .uiKitIdentifier("AgentScreen.contextMenu.effortMenu")
            }
        }

        }
        if let session {
            CodexFastModeMenu(settings: codexFastMode) { enabled in
                Task { await codexFastMode.setEnabled(enabled, bridge: bridge, modelId: sessionModelIds[session.id]) }
            }
        }
        Divider()

        if slots.onNewChat == nil {
            // Was a nested menu over the hardcoded "Anthropic API" group; now the
            // shared picker, so every catalog model can start a session and each one
            // says who pays for it.
            Button {
                if let newChat = slots.onNewChat { newChat(nil) }
                else { modelPickerTarget = .newSession }
            } label: {
                Label("New session from model…", systemImage: "square.stack.3d.up")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.newFromModelButton")
        }

        // Native or web drawing is chosen in Settings > Advanced
        // (`ChatRenderSetting`), not from each chat's menu.

        // How every chat shows thinking, the web's setting: the native chat
        // and the web chat both follow it. The session list's menu has the same.
        Picker(selection: Binding(
            get: { bridge.navigationStore.thinkingDisplayMode.rawValue },
            set: { mode in Task { await bridge.setShowThinking(mode) } }
        ), label: Label("Thinking", systemImage: "brain.head.profile")) {
            Text("None").tag(ThinkingDisplayMode.none.rawValue)
            Text("Folded").tag(ThinkingDisplayMode.folded.rawValue)
            Text("Open").tag(ThinkingDisplayMode.open.rawValue)
        }
        .pickerStyle(.palette)
        .uiKitIdentifier("AgentScreen.contextMenu.thinkingPicker")

        Picker(selection: Binding(
            get: { bridge.navigationStore.workingImagesDisplayMode.rawValue },
            set: { mode in bridge.setShowWorkingImages(mode) }
        ), label: Label("Working screenshots", systemImage: "photo.stack")) {
            Text("None").tag(ThinkingDisplayMode.none.rawValue)
            Text("Folded").tag(ThinkingDisplayMode.folded.rawValue)
            Text("Open").tag(ThinkingDisplayMode.open.rawValue)
        }
        .pickerStyle(.palette)
        .uiKitIdentifier("AgentScreen.contextMenu.workingImagesPicker")

        Picker(selection: Binding(
            get: { bridge.navigationStore.statusUpdatesDisplayMode.rawValue },
            set: { mode in bridge.setShowStatusUpdates(mode) }
        ), label: Label("Status updates", systemImage: "text.bubble")) {
            Text("None").tag(ThinkingDisplayMode.none.rawValue)
            Text("Folded").tag(ThinkingDisplayMode.folded.rawValue)
            Text("Open").tag(ThinkingDisplayMode.open.rawValue)
        }
        .pickerStyle(.palette)
        .uiKitIdentifier("AgentScreen.contextMenu.statusUpdatesPicker")

        if let session {
            #if os(iOS)
            if bridge.browserPreviewAvailable {
                Button { bridge.showBrowserPreview() } label: {
                    Label("View browser", systemImage: "globe")
                }
                .uiKitIdentifier("AgentScreen.contextMenu.viewBrowserButton")
            }
            #endif
            Button {
                renameText = ""
                renamingSession = session
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.renameButton")

            Button {
                iconPickerSession = session
            } label: {
                Label("Set Icon…", systemImage: "photo.on.rectangle")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.setIconButton")

            if !configuration.standalone {
            Button {
                Task { await shareSession(session) }
            } label: {
                Label("Share Link", systemImage: "square.and.arrow.up")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.shareLinkButton")

            if slots.onInviteByEmail != nil || slots.onInvitePeople != nil {
                Button {
                    Task { await showInviteByEmail(session) }
                } label: {
                    Label("Invite by Email", systemImage: "person.badge.plus")
                }
                .uiKitIdentifier("AgentScreen.contextMenu.inviteByEmailButton")
            }

            if session.remoteMachineName != nil {
                Button {
                    Task { await forkSession(session) }
                } label: {
                    Label("Fork Conversation", systemImage: "arrow.triangle.branch")
                }
                .uiKitIdentifier("AgentScreen.contextMenu.forkButton")

                let currentProviderKey = currentCliProviderKey(for: session)
                let otherProviders = Self.migratableProviders.filter { $0.key != currentProviderKey }
                if !otherProviders.isEmpty {
                    Menu {
                        ForEach(otherProviders, id: \.key) { target in
                            Button {
                                Task { await migrateProvider(session, to: target.key, mode: "move") }
                            } label: {
                                Label(target.label, systemImage: target.symbol)
                            }
                        }
                    } label: {
                        Label("Move to Provider", systemImage: "arrow.left.arrow.right")
                    }
                    .uiKitIdentifier("AgentScreen.contextMenu.moveProviderMenu")

                    Menu {
                        ForEach(otherProviders, id: \.key) { target in
                            Button {
                                Task { await migrateProvider(session, to: target.key, mode: "fork") }
                            } label: {
                                Label(target.label, systemImage: target.symbol)
                            }
                        }
                    } label: {
                        Label("Fork to Provider", systemImage: "arrow.triangle.swap")
                    }
                    .uiKitIdentifier("AgentScreen.contextMenu.forkProviderMenu")
                }
            }
            }
        }

        Button {
            bridge.clearCacheAndReload()
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .uiKitIdentifier("AgentScreen.contextMenu.refreshButton")

        Button {
            NotificationCenter.default.post(name: .ripulShowDevTools, object: nil)
        } label: {
            Label("Console Logs", systemImage: "doc.text.magnifyingglass")
        }
        .uiKitIdentifier("AgentScreen.contextMenu.consoleLogsButton")

        if !configuration.standalone, let session, session.remoteMachineName != nil, !rawModeSessions.contains(session.id) {
            Button {
                enableRawMode(session: session)
            } label: {
                Label("Enable \(ProviderConstants.defaultCliProvider.label)", systemImage: "terminal")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.enableClaudeButton")
        }

        if cache.bool(forKey: "showElementDebuggerMenu") {
            Button {
                bridge.toggleElementDebugger()
            } label: {
                Label("Inspector", systemImage: "viewfinder")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.elementDebuggerToggle")
        }

        if cache.bool(forKey: "enableNoteInjection") {
            Button {
                bridge.evaluateJavaScript("window.__ripulOpenNoteInjectionDialog?.()")
            } label: {
                Label("Insert User Notes...", systemImage: "note.text.badge.plus")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.insertNotesButton")
        }

        if !configuration.standalone, let session {
            Divider()

            Button {
                Task { await truncateSession(session) }
            } label: {
                Label("Truncate", systemImage: "scissors")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.truncateButton")

            Button(role: .destructive) {
                Task { await bridge.closeSession(id: session.id) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .uiKitIdentifier("AgentScreen.contextMenu.deleteButton")
        }
    }

    // MARK: - Actions

    private func enableRawMode(session: ChatSession) {
        rawModeSessions.insert(session.id)
        let resolvedDef = ProviderConstants.byModelId(bridge.selectedModelId) ?? ProviderConstants.defaultCliProvider
        let provider = resolvedDef.displayLabel
        let defaultModelId = resolvedDef.defaultModelId ?? ProviderConstants.defaultModelId(for: resolvedDef.providerKey ?? ProviderConstants.defaultCliProvider.providerKey ?? "claude-cli")
        sessionProviders[session.id] = provider
        sessionModelIds[session.id] = defaultModelId
        cache.set(Array(rawModeSessions), forKey: "ripulRawModeSessions")
        cache.set(sessionProviders, forKey: "ripulSessionProviders")
        cache.set(sessionModelIds, forKey: "ripulSessionModelIds")
        Task {
            let (success, errorMsg) = await bridge.setRawMode(sessionId: session.id, enabled: true)
            if !success {
                rawModeSessions.remove(session.id)
                sessionProviders.removeValue(forKey: session.id)
                sessionModelIds.removeValue(forKey: session.id)
                cache.set(Array(rawModeSessions), forKey: "ripulRawModeSessions")
                cache.set(sessionProviders, forKey: "ripulSessionProviders")
                cache.set(sessionModelIds, forKey: "ripulSessionModelIds")
                if let msg = errorMsg {
                    rawModeError = msg
                    showRawModeError = true
                }
            }
        }
    }

    private func forkSession(_ session: ChatSession) async {
        let displayName = session.displayName
        let isRaw = rawModeSessions.contains(session.id)
        let provider = sessionProviders[session.id]
        let result = await bridge.forkSession(sourceChatId: session.sourceChatId, displayName: displayName)
        if result.success {
            await bridge.fetchSessions()
            if isRaw, let newChatId = result.newChatId,
               let forkedSession = bridge.sessions.first(where: { $0.sourceChatId == newChatId }) {
                let forkProvider = provider ?? ProviderConstants.defaultCliProvider.displayLabel
                rawModeSessions.insert(forkedSession.id)
                sessionProviders[forkedSession.id] = forkProvider
                if let sourceModelId = sessionModelIds[session.id] {
                    sessionModelIds[forkedSession.id] = sourceModelId
                }
                var rawSet = Set(cache.stringArray(forKey: "ripulRawModeSessions") ?? [])
                rawSet.insert(forkedSession.id)
                cache.set(Array(rawSet), forKey: "ripulRawModeSessions")
                var providers = cache.dictionary(forKey: "ripulSessionProviders") as? [String: String] ?? [:]
                providers[forkedSession.id] = forkProvider
                cache.set(providers, forKey: "ripulSessionProviders")
                cache.set(sessionModelIds, forKey: "ripulSessionModelIds")
            }
        } else {
            forkError = result.error ?? "Fork failed"
            showForkError = true
        }
    }

    private static let migratableProviders: [(key: String, label: String, symbol: String)] = [
        ("claude-cli", "Claude Code", "sparkles"),
        ("codex-shared-cli", "Codex", "chevron.left.forwardslash.chevron.right"),
        ("antigravity-cli", "Antigravity", "bolt.horizontal.circle"),
    ]

    private func currentCliProviderKey(for session: ChatSession) -> String? {
        if let modelId = sessionModelIds[session.id] {
            if modelId.hasPrefix("claude-cli") { return "claude-cli" }
            if modelId.hasPrefix("codex-shared-cli") || modelId.hasPrefix("codex-cli") { return "codex-shared-cli" }
            if modelId.hasPrefix("antigravity-cli") { return "antigravity-cli" }
        }
        let label = (sessionProviders[session.id] ?? "").lowercased()
        if label.contains("claude") { return "claude-cli" }
        if label.contains("codex") { return "codex-shared-cli" }
        if label.contains("antigravity") || label.contains("gemini") { return "antigravity-cli" }
        return nil
    }

    private func migrateProvider(_ session: ChatSession, to targetProvider: String, mode: String) async {
        let currentKey = currentCliProviderKey(for: session)
        let outcome = await bridge.migrateChatProvider(
            sourceChatId: session.sourceChatId,
            targetProvider: targetProvider,
            targetModelId: nil,
            mode: mode,
            displayName: session.displayName,
            sourceMachineId: nil,
            sourceProvider: currentKey
        )
        if outcome.success {
            await bridge.fetchSessions()
            let targetLabel = Self.migratableProviders.first(where: { $0.key == targetProvider })?.label ?? targetProvider
            let targetChatId = outcome.newChatId ?? session.sourceChatId
            if let updated = bridge.sessions.first(where: { $0.sourceChatId == targetChatId || $0.id == targetChatId }) {
                rawModeSessions.insert(updated.id)
                sessionProviders[updated.id] = targetLabel
                if let modelId = outcome.targetModelId, !modelId.isEmpty {
                    sessionModelIds[updated.id] = modelId
                }
                var providers = cache.dictionary(forKey: "ripulSessionProviders") as? [String: String] ?? [:]
                providers[updated.id] = targetLabel
                cache.set(providers, forKey: "ripulSessionProviders")
                cache.set(sessionModelIds, forKey: "ripulSessionModelIds")
            }
            if outcome.mode == "move" {
                model.didMigrateSessionProvider(
                    chatId: targetChatId,
                    fromProvider: currentKey,
                    toProvider: outcome.targetProvider ?? targetProvider
                )
            } else {
                Task { await model.loadRemoteSessions(force: true) }
            }
        } else {
            forkError = outcome.error ?? "Could not move conversation to provider"
            showForkError = true
        }
    }

    private func shareSession(_ session: ChatSession) async {
        do {
            let result = try await bridge.callAsyncJavaScript(
                "return await window.__ripulCreateShareLink?.()"
            )
            guard let urlString = result as? String,
                  let shareURL = URL(string: urlString) else {
                bridge.logToWebConsole("[Share] No share URL returned")
                return
            }
            let shareURLStr = urlString
            var activities: [UIActivity] = []
            if let onInviteByEmail = slots.onInviteByEmail {
                let inviteActivity = InviteByEmailActivity()
                inviteActivity.onPerform = { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        onInviteByEmail(shareURLStr)
                    }
                }
                activities.append(inviteActivity)
            }
            let activityVC = UIActivityViewController(
                activityItems: [shareURL],
                applicationActivities: activities
            )
            // Present from the requesting workspace, including its iPad popover anchor.
            // From the topmost presented controller: the host may show the chat in a
            // full-screen presentation of its own (the Ripul app's chat on its own layer).
            if var rootVC = bridge.hostingWindow?.rootViewController {
                while let presented = rootVC.presentedViewController, !presented.isBeingDismissed { rootVC = presented }
                activityVC.popoverPresentationController?.sourceView = rootVC.view
                activityVC.popoverPresentationController?.sourceRect = CGRect(x: rootVC.view.bounds.midX, y: rootVC.view.bounds.midY, width: 1, height: 1)
                rootVC.present(activityVC, animated: true)
            }
        } catch {
            bridge.logToWebConsole("[Share] Failed to create share link: \(error.localizedDescription)")
        }
    }

    private func showInviteByEmail(_ session: ChatSession) async {
        guard slots.onInviteByEmail != nil || slots.onInvitePeople != nil else { return }
        do {
            let result = try await bridge.callAsyncJavaScript(
                "return await window.__ripulCreateShareLink?.()"
            )
            guard let urlString = result as? String else {
                bridge.logToWebConsole("[Invite] No share URL returned")
                return
            }
            if let onInvitePeople = slots.onInvitePeople {
                onInvitePeople(urlString, session.sourceChatId)
            } else {
                slots.onInviteByEmail?(urlString)
            }
        } catch {
            bridge.logToWebConsole("[Invite] Failed to create share link: \(error.localizedDescription)")
        }
    }

    private func truncateSession(_ session: ChatSession) async {
        let (removed, error) = await bridge.truncateSession(chatId: session.sourceChatId, keepCount: 50)
        if let error {
            bridge.logToWebConsole("[AgentScreen] truncate error: \(error)")
        } else {
            bridge.logToWebConsole("[AgentScreen] truncated \(removed) actions from \(session.sourceChatId)")
        }
    }

    // MARK: - Resume Commit Session

    private func dismissCommitView() {
        guard let info = commitViewInfo else { return }
        bridge.unmarkSessionEphemeral(info.tabId)
        bridge.setIfChanged(\.suppressNativeChatInput, false)
        Task { await bridge.closeSession(id: info.tabId) }
        commitViewInfo = nil
        slots.onNavigateToCommits?()
    }

    private func resumeCommitSession(_ info: CommitViewInfo) {
        bridge.handleConsoleLog("[RESUME] resumeCommitSession START tabId=\(info.tabId.suffix(20)) title=\(info.sessionTitle) sha=\(info.shortSha) sessionId=\(info.sessionId ?? "nil")")
        bridge.handleConsoleLog("[RESUME] sessions.count=\(bridge.sessions.count) ephemeral=\(bridge.ephemeralSessionIds) activeId=\(bridge.activeSessionId ?? "nil")")
        bridge.unmarkSessionEphemeral(info.tabId)
        bridge.setIfChanged(\.suppressNativeChatInput, false)
        // Restore the archived session so the CLI can resume it
        if let sessionId = info.sessionId {
            Task {
                bridge.handleConsoleLog("[RESUME] restoreRemoteSession machineId=\(info.machineId) sessionId=\(sessionId)")
                let result = await bridge.restoreRemoteSession(
                    machineId: info.machineId,
                    sessionId: sessionId
                )
                bridge.handleConsoleLog("[RESUME] restoreRemoteSession result=\(String(describing: result))")
            }
        }
        // The session was ephemeral (filtered out of bridge.sessions).
        // Refresh sessions so it reappears, then rename it. Keep
        // commitViewInfo set until the rename lands so the title
        // doesn't flash "New Chat".
        Task {
            bridge.handleConsoleLog("[RESUME] fetchSessions (pre-rename) sessions.count=\(bridge.sessions.count)")
            await bridge.fetchSessions()
            bridge.handleConsoleLog("[RESUME] fetchSessions done sessions.count=\(bridge.sessions.count)")
            if let session = bridge.sessions.first(where: { $0.id == info.tabId }) {
                bridge.handleConsoleLog("[RESUME] found session, renaming: id=\(session.id.suffix(20)) sourceChatId=\(session.sourceChatId.suffix(20)) currentName=\(session.displayName)")
                bridge.renameSession(
                    id: session.id,
                    sourceChatId: session.sourceChatId,
                    displayName: "\(info.sessionTitle) · \(info.shortSha)"
                )
            } else {
                bridge.handleConsoleLog("[RESUME] WARNING: session NOT found in bridge.sessions after fetch! Looking for tabId=\(info.tabId.suffix(20))")
                let ids = bridge.sessions.map { $0.id.suffix(20) }
                bridge.handleConsoleLog("[RESUME] available session IDs: \(ids)")
            }
            commitViewInfo = nil
        }
    }

    // MARK: - Discuss File

    private func startDiscussSession(path: String, line: Int?) {
        let filename = URL(fileURLWithPath: path).lastPathComponent
        let prompt: String
        if let line {
            prompt = "Let's discuss `\(filename)` around line \(line).\n\nPath: `\(path)`"
        } else {
            prompt = "Let's discuss `\(filename)`.\n\nPath: `\(path)`"
        }
        withAnimation(.easeInOut(duration: 0.28)) {
            showingSessionList.wrappedValue = false
        }
        Task {
            guard let result = await bridge.startNewChatWithPrompt(prompt) else { return }
            let tabId = result.tabId
            await bridge.focusSession(id: tabId)

            guard result.machineId != nil else { return }
            let defaultModelId = ProviderConstants.defaultCliProvider.defaultModelId ?? ProviderConstants.defaultModelId(for: ProviderConstants.defaultCliProvider.providerKey ?? "claude-cli")
            rawModeSessions.insert(tabId)
            sessionProviders[tabId] = ProviderConstants.defaultCliProvider.displayLabel
            sessionModelIds[tabId] = defaultModelId
            cache.set(Array(rawModeSessions), forKey: "ripulRawModeSessions")
            cache.set(sessionProviders, forKey: "ripulSessionProviders")
            cache.set(sessionModelIds, forKey: "ripulSessionModelIds")
            _ = await bridge.setRawMode(sessionId: tabId, enabled: true)
            _ = await bridge.setChatModel(chatId: tabId, modelId: defaultModelId)
        }
    }

    // MARK: - Favourite Files

    private func toggleFavorite(path: String) {
        if let idx = favoriteFiles.firstIndex(of: path) {
            favoriteFiles.remove(at: idx)
        } else {
            favoriteFiles.append(path)
        }
        cache.set(favoriteFiles, forKey: "ripulFavoriteFiles")
    }

    // MARK: - Model Picker

    /// The Mac a chat's account picker is for, by its id or its name. A function of its own: written inline in the
    /// body's sheet, this lookup left the Mac Catalyst build's type checker unable to finish (23 November 2026).
    private func accountPickerMachine(for session: ChatSession) -> RemoteMachine? {
        model.machines.first { $0.machineId == session.remoteMachineName || $0.displayName == session.remoteMachineName }
    }

    /// The shared picker, pointed at whichever model the menu asked about.
    ///
    /// Effort rides along in both cases: it is set globally on the bridge, so it
    /// is the same control either way, and it belongs next to the model rather
    /// than three items further down a menu.
    @ViewBuilder
    private func modelPickerSheet(for target: ModelPickerTarget) -> some View {
        switch target {
        case .global:
            ModelPickerSheetContent(
                models: bridge.availableModels,
                cache: cache,
                selectedId: bridge.selectedModelId,
                showsDefaultRow: true,
                effort: effortControl(forModelId: bridge.selectedModelId),
                identifierPrefix: "AgentScreen.modelPicker",
                isLoading: bridge.availableModels.isEmpty,
                loadFailure: bridge.lastModelsError,
                onRetry: { Task { await bridge.fetchModels() } },
                onPick: { picked in
                    bridge.handleConsoleLog("LOG: [MODELSW] native.contextMenu.tap surface=AgentScreen.globalModelMenu from=\(bridge.selectedModelId ?? "default") to=\(picked?.id ?? "default")")
                    Task { await bridge.setModel(picked?.id) }
                    modelPickerTarget = nil
                },
                onDismiss: { modelPickerTarget = nil }
            )
            .task { if bridge.availableModels.isEmpty { await bridge.fetchModels() } }

        case .newSession:
            NewSessionModelPicker(
                bridge: bridge,
                model: model,
                cache: cache,
                showingSessionList: showingSessionList,
                onDismiss: { modelPickerTarget = nil }
            )

        case .raw(let sessionId):
            if let session = bridge.sessions.first(where: { $0.id == sessionId }) {
                ModelPickerSheetContent(
                    models: rawModelsForSession(session),
                    // Only this harness's models are listed, but the pin list is
                    // global — seed it from the whole catalog or pinning here
                    // would wipe every other harness's shortcut.
                    pinCatalog: bridge.availableModels,
                    cache: cache,
                    selectedId: currentRawModelId(for: session),
                    effort: effortControl(forModelId: currentRawModelId(for: session)),
                    identifierPrefix: "AgentScreen.rawModelPicker",
                    onPick: { picked in
                        guard let picked else { return }
                        pickRawModel(picked, for: session)
                        modelPickerTarget = nil
                    },
                    onDismiss: { modelPickerTarget = nil }
                )
            }
        }
    }

    /// Effort control scoped to the model it is shown beside. The chosen level
    /// is a global override, but WHICH levels exist is per-model — Codex reports
    /// its range per slug (GPT-6-Astra accepts `ultra`; older rows don't), so a
    /// shared control built from a literal list offers the wrong menu on one of
    /// them. Models that report nothing fall back to the static range.
    private func effortControl(forModelId modelId: String?) -> ModelPickerEffort {
        ModelPickerEffort(
            current: bridge.selectedEffort,
            model: modelId.flatMap { id in bridge.availableModels.first(where: { $0.id == id }) },
            onChange: { level in Task { await bridge.setEffort(level) } }
        )
    }

    /// Reasoning levels to offer for a session's current model.
    private func effortLevels(for session: ChatSession) -> [String] {
        guard let model = bridge.availableModels.first(where: { $0.id == currentRawModelId(for: session) }),
              let supported = model.cliSupportedEfforts
        else { return ModelPickerEffort.fallbackLevels }
        return supported
    }

    private func pickRawModel(_ picked: ModelInfo, for session: ChatSession) {
        let from = currentRawModelId(for: session)
        bridge.handleConsoleLog("LOG: [MODELSW] native.contextMenu.tap surface=AgentScreen.rawModelMenu sessionId=\(session.id.suffix(12)) sourceChatId=\(session.sourceChatId.suffix(12)) from=\(from) to=\(picked.id)")
        sessionModelIds[session.id] = picked.id
        cache.set(sessionModelIds, forKey: "ripulSessionModelIds")
        // The top bar picks this up from state immediately; the list rows read
        // the same pick from the cache on the next rebuild, so nudge one now
        // rather than leaving them naming the previous model until the next scan.
        model.refreshPickedModelSelections()
        Task { await bridge.setChatModel(chatId: session.sourceChatId, modelId: picked.id) }
    }

    // MARK: - Model Helpers

    private var selectedModelName: String {
        if let selectedId = bridge.selectedModelId,
           let model = bridge.availableModels.first(where: { $0.id == selectedId }) {
            return model.name
        }
        return "Default"
    }

    private func rawModelsForSession(_ session: ChatSession) -> [ModelInfo] {
        let providerLabel = sessionProviders[session.id]
            ?? session.providerLabel
            ?? ProviderConstants.legacyLabel(for: session.provider ?? ProviderConstants.defaultCliProvider.providerKey ?? "claude-cli")
        // Resolve definition from the label
        let def = ProviderConstants.resolve(provider: session.provider, providerLabel: providerLabel)
        let prefix = def?.modelIdPrefix ?? ProviderConstants.defaultCliProvider.modelIdPrefix ?? "cli-raw-"
        if def?.providerKey == ProviderConstants.codex.providerKey,
           let machineId = codexModelMachineId(for: session),
           let discovered = codexModelsByMachineId[machineId],
           !discovered.isEmpty {
            return discovered
        }
        return bridge.availableModels.filter { $0.id.hasPrefix(prefix) }
    }

    private func shortModelName(_ name: String) -> String {
        for p in ProviderConstants.cliProviders {
            let prefix = "\(p.displayLabel) ("
            if name.hasPrefix(prefix) && name.hasSuffix(")") {
                return String(name.dropFirst(prefix.count).dropLast())
            }
        }
        return name
    }

    private func currentRawModelId(for session: ChatSession) -> String {
        if let stored = sessionModelIds[session.id] { return stored }
        let def = ProviderConstants.resolve(provider: session.provider, providerLabel: sessionProviders[session.id] ?? session.providerLabel)
        return def?.defaultModelId ?? ProviderConstants.defaultModelId(for: session.provider ?? ProviderConstants.defaultCliProvider.providerKey ?? "claude-cli")
    }

    private func codexModelMachineId(for session: ChatSession) -> String? {
        guard let machineName = session.remoteMachineName else { return nil }
        return model.machines.first {
            $0.machineId == machineName || $0.displayName == machineName
        }?.machineId
    }

    private func refreshCodexModelsIfNeeded(for session: ChatSession) async {
        guard !configuration.standalone else { return }
        // Allow discovery for sessions already in raw mode OR sessions whose
        // provider is Codex (e.g. opened via connectWithProvider before the
        // user has toggled raw mode on).
        let isCodexSession = session.provider == ProviderConstants.codex.providerKey
        guard rawModeSessions.contains(session.id) || isCodexSession else { return }
        let provider = sessionProviders[session.id] ?? session.providerLabel ?? ""
        guard provider == ProviderConstants.codex.displayLabel || isCodexSession else { return }
        guard let machineId = codexModelMachineId(for: session) else { return }
        guard codexModelsByMachineId[machineId] == nil, !codexModelLoadsInFlight.contains(machineId) else { return }

        codexModelLoadsInFlight.insert(machineId)
        let models = await bridge.discoverCodexModels(machineId: machineId)
        if !models.isEmpty {
            codexModelsByMachineId[machineId] = models
        }
        codexModelLoadsInFlight.remove(machineId)
    }

    // MARK: - Working Directory

    /// Where the next turn would actually run: the session's override if it has
    /// one, otherwise its recorded directory or the host default.
    private var effectiveWorkingDirectory: String? {
        guard directoryStateSession == bridge.activeSessionId else { return recordedWorkingDirectory(bridge.activeSessionId) }
        return sessionWorkingDirectory ?? recordedWorkingDirectory(bridge.activeSessionId) ?? hostWorkingDirectory
    }

    private func recordedWorkingDirectory(_ sessionId: String?) -> String? {
        guard let sessionId else { return nil }
        if sessionId == bridge.activeSessionId { return model.activeRowProjectPath }
        return model.unifiedSessions.first { $0.ripulSession?.id == sessionId }?.projectPath
    }

    /// The menu row reads as the repo name once a directory is in effect, so
    /// the current working directory is legible without opening the picker —
    /// the model row earns its place in the menu the same way.
    private var workingDirectoryMenuTitle: String {
        guard let dir = effectiveWorkingDirectory, !dir.isEmpty else { return "Working Directory" }
        return DirectoryPathDisplay.parse(dir).name
    }

    private var workingDirectoryPickerSheet: WorkingDirectoryPickerSheet {
        WorkingDirectoryPickerSheet(
            isPresented: $showingWorkingDirectoryPicker,
            directories: directoryStateSession == workingDirectoryPickerSession ? favoriteDirectories : [],
            selection: sessionWorkingDirectory,
            defaultPath: recordedWorkingDirectory(workingDirectoryPickerSession) ?? hostWorkingDirectory,
            identifierPrefix: "AgentScreen.workingDirectoryPicker",
            isLoading: directoryLoading,
            error: directoryError,
            onRetry: { Task { await refreshFavoriteDirectories(sessionId: workingDirectoryPickerSession) } },
            dismissOnPick: false,
            onPick: { picked in applyWorkingDirectory(picked) }
        )
    }

    private func applyWorkingDirectory(_ directory: String?) {
        guard let sessionId = workingDirectoryPickerSession, !directoryLoading else { return }
        directoryWriting = true
        directoryRequest = UUID() // invalidate any read started before this write
        directoryLoading = true
        directoryError = nil
        Task {
            let success = await bridge.setWorkingDirectory(sessionId: sessionId, directory: directory)
            directoryWriting = false
            directoryLoading = false
            guard workingDirectoryPickerSession == sessionId else { return }
            if success {
                sessionWorkingDirectory = directory
                directoryStateSession = sessionId
                showingWorkingDirectoryPicker = false
            } else {
                directoryError = "The host did not confirm the directory change. Reconnect and retry."
            }
        }
    }

    /// Always read fresh from this conversation's host. No shared app cache:
    /// a cached list from another host must never become selectable here.
    private func refreshFavoriteDirectories(sessionId requestedSession: String? = nil) async {
        guard !configuration.standalone else { return }
        guard !directoryWriting, let sessionId = requestedSession ?? bridge.activeSessionId else { return }
        if showingWorkingDirectoryPicker, let pickerSession = workingDirectoryPickerSession, sessionId != pickerSession { return }
        let request = UUID()
        directoryRequest = request
        // Asking again about the chat already shown keeps what is shown until
        // the host answers, and changes nothing when the answer is the same.
        // The screen's `.task` asks on every return to the agent tab, and
        // emptying the state first re-ran the whole screen twice per return
        // for directories that had not changed (11 October 2026). These are
        // still this chat's own host's directories, read fresh each time.
        let sameChat = directoryStateSession == sessionId && !directoryLoading && directoryError == nil
        if !sameChat {
            directoryStateSession = sessionId
            favoriteDirectories = []
            sessionWorkingDirectory = nil
            hostWorkingDirectory = nil
            directoryError = nil
            directoryLoading = true
        }
        do {
            let result = try await bridge.getFavoriteDirectories(sessionId: sessionId)
            guard directoryRequest == request else { return }
            var directories = result.directories
            if let pinned = result.sessionDirectory, !directories.contains(pinned) { directories.append(pinned) }
            if favoriteDirectories != directories { favoriteDirectories = directories }
            if hostWorkingDirectory != result.current { hostWorkingDirectory = result.current }
            if sessionWorkingDirectory != result.sessionDirectory { sessionWorkingDirectory = result.sessionDirectory }
        } catch {
            guard directoryRequest == request else { return }
            // A host that stopped answering offers nothing to choose from.
            if sameChat {
                favoriteDirectories = []
                sessionWorkingDirectory = nil
                hostWorkingDirectory = nil
            }
            directoryError = error.localizedDescription
        }
        if directoryLoading { directoryLoading = false }
    }

    private func formatLozengeModel(name: String, provider: String) -> String {
        let short = shortModelName(name)
        let parts = short.split(separator: "·", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        let def = ProviderConstants.resolve(provider: nil, providerLabel: provider)
        let prefix = def?.label ?? "CLI"
        return prefix + " • " + parts.joined(separator: " • ")
    }

    // MARK: - Safe Area Glass

    /// Extracted to the public TopSafeAreaGlass so the shell's root bar draws
    /// the same strip.
    private var safeAreaGlass: some View {
        TopSafeAreaGlass(topInset: topChrome.top)
    }
}

// MARK: - Composer Working Tint

/// Gives the composer's working star the colour of the open chat's icon in the
/// list and the title pill (`composerWorkingTint`). A modifier of its own so the
/// read of the chat's row re-renders only this, never the screen or the web
/// view's host: the row changes as the chat works, the list showing or not. The
/// star keeps the status text's colour, as the pill shows no icon, for a chat
/// not in the list yet.
private struct ComposerWorkingTint: ViewModifier {
    let model: RipulSessionListModel
    let pickedModelId: String?

    func body(content: Content) -> some View {
        content.environment(\.composerWorkingTint, model.activeRow?.iconColor(modelIdOverride: pickedModelId))
    }
}

/// Hands the chat view the host's composer chrome only while the chat is on
/// screen, keeping the clearance chrome stable across list/chat and tab switches
/// without subscribing `RipulAgentScreen` itself to `.ripulComposerChrome`.
private struct ComposerChromeCoordination: ViewModifier {
    @Environment(\.ripulComposerChrome) private var composerChrome
    @Environment(\.composerClearanceChrome) private var clearanceChrome
    let isListMode: Bool
    let bridge: AgentBridge
    /// `NativeChatPerformance.keepComposerChrome`: the chrome stays, resting under the list;
    /// `composerChromeKeptOffTab`: resting while another tab shows, which the shell sets
    /// (`ComposerChromeRest.setOffTab`).
    let rest: ComposerChromeRest

    func body(content: Content) -> some View {
        let keeps = NativeChatPerformance.isEnabled(.keepComposerChrome)
        let usesRest = keeps || NativeChatPerformance.isEnabled(.composerChromeKeptOffTab)
        content
            // The retained, offscreen chat must not anchor its composer back to
            // the window's navigation button while the session list scrolls.
            // Keep the editor mounted; only the visible chat coordinates chrome.
            // Kept (`keepComposerChrome`), it rests instead, and an open changes nothing here.
            .environment(\.ripulComposerChrome, isListMode && !keeps ? nil : composerChrome)
            .environment(\.composerChromeRest, usesRest ? rest : nil)
            .onAppear { rest.set(resting: keeps && isListMode) }
            // ...but its bottom padding keeps the bar's clearance, so returning
            // to the chat does not reflow it under a settled bottom pin.
            .environment(\.composerClearanceChrome, clearanceChrome ?? composerChrome)
            .onChange(of: isListMode) { _, showingList in
                rest.set(resting: keeps && showingList)
                if showingList { (clearanceChrome ?? composerChrome)?.setInteraction("input", active: false) }
                bridge.setPageOutOfSight(showingList)
            }
    }
}

// MARK: - Agent Chat Drag Container

/// Isolates the interactive chat -> session-list drag from RipulAgentScreen's large
/// body. During finger tracking, only this small wrapper updates its offset state
/// while the heavy AgentView stays stable.
private struct AgentChatDragContainer<SessionList: View, Chat: View>: View {
    let screenWidth: CGFloat
    let split: Bool
    let preferredListWidth: CGFloat?
    let onResizeList: ((CGFloat) -> Void)?
    @Binding var showingSessionList: Bool
    /// A chat picked from the list is sliding in over it: the list still counts as seen
    /// (`ripulSessionListCanBeSeen`) until the chat has landed.
    var chatSlidingIn = false
    let showingMetadata: Bool
    /// Mirror active — the left-edge back-swipe stands down (see
    /// mirrorOwnsWebview). Passed as a plain value because this container
    /// does not observe the bridge (by design — see the init comment).
    let suppressEdgeSwipe: Bool
    let bridge: AgentBridge
    let backGestureClosesOverlay: Bool
    let hasCommitView: Bool
    /// The host opened this chat from a screen of its own: the swipe back is
    /// the host's, which carries the whole screen back there (`RipulRootBack`).
    let hostBack: RipulRootBack?
    let onCommitViewDismiss: () -> Void
    let onOverlayBackSwipe: () -> Void
    // Stored view VALUES, resolved once in init — NOT closures re-invoked in body.
    // This is the whole point: during finger tracking, the container's @State
    // changes (dragOffset/gestureActive) must not re-run the session-list or chat
    // bodies. They stay stable values and only the SlideEffect offset changes, so
    // the drag is a pure layer transform.
    let sessionList: SessionList
    let chat: Chat

    @State private var dragOffset: CGFloat = 0
    @Environment(\.screenIsShown) private var screenIsShown
    /// A finger on the left edge showed the list ahead of a swipe (`handleEdgeTouch`). A box, so
    /// setting it renders nothing.
    @State private var edgeTouch = EdgeTouchHold()
    @State private var gestureActive = false
    // True for the brief window a gesture is springing back to rest, so that
    // settle uses the spring rather than the pick-a-session brake.
    @State private var gestureSettling = false
    /// A committed swipe-back is sliding home on this container's own state;
    /// the `showingSessionList` binding flips only once it has landed. The
    /// flip re-renders ContentView and AgentScreen, which the slide probe
    /// measured at ~120ms of main thread. Flipped at release, that froze the
    /// chat part-way across for ~15 frames: the mid-slide stutter. Landing
    /// first moves that cost to a moment when nothing is in motion.
    @State private var landingOnList = false
    /// `chatLandTwoStep`: the list counted as not yet seen for a moment after the landing's flip.
    @State private var holdsListSeen = false
    /// This swipe moves a picture of the chat in UIKit (`NativeChatPerformance.snapshotSlides`):
    /// plain storage, so changing it re-renders nothing.
    @State private var pictureDrag = PictureDrag()
    final class PictureDrag { var active = false }
    #if os(iOS)
    /// With the split container (`agentSplitContainer`, stage 2), a finger's swipe back moves the
    /// chat's layer through this, with no render of this view per frame.
    @State private var slideDriver = AgentSplitSlideDriver()
    private var drivesSlide: Bool { slideDriver.isAvailable && !split }
    #endif


    /// While dragging, track the finger directly. Otherwise derive from
    /// showingSessionList so programmatic shows/hides animate in the same frame
    /// (no onChange/settledOffset round-trip).
    private var effectiveOffset: CGFloat {
        if gestureActive { return dragOffset }
        guard showingSessionList || landingOnList else { return 0 }
        // Building an opening chat before its slide (`RipulChatLayerState.buildsChatBeforeOpen`):
        // just in from the edge, where the chat is laid out at its width but nothing shows.
        return RipulChatLayerState.shared.buildingChatBeforeOpen && !landingOnList
            ? screenWidth - ChatPaneSlides.heldOffset : screenWidth
    }

    /// Which animation drives the slide. Finger-down = none (1:1 tracking).
    /// Picking a session (programmatic list -> chat open) brakes into position.
    /// Gesture settles and closing back to the list use the standard spring, so
    /// the manual swipe-back is unchanged.
    private var slideAnimation: Animation? {
        if gestureActive { return nil }
        if gestureSettling || showingSessionList { return chatSlideSpring }
        return chatOpenAnimation
    }

    init(
        screenWidth: CGFloat,
        split: Bool,
        preferredListWidth: CGFloat? = nil,
        onResizeList: ((CGFloat) -> Void)? = nil,
        showingSessionList: Binding<Bool>,
        chatSlidingIn: Bool = false,
        showingMetadata: Bool,
        suppressEdgeSwipe: Bool = false,
        bridge: AgentBridge,
        backGestureClosesOverlay: Bool,
        hasCommitView: Bool,
        hostBack: RipulRootBack? = nil,
        onCommitViewDismiss: @escaping () -> Void,
        onOverlayBackSwipe: @escaping () -> Void,
        @ViewBuilder sessionList: () -> SessionList,
        @ViewBuilder chat: () -> Chat
    ) {
        self.screenWidth = screenWidth
        self.split = split
        self.preferredListWidth = preferredListWidth
        self.onResizeList = onResizeList
        self._showingSessionList = showingSessionList
        self.chatSlidingIn = chatSlidingIn
        self.showingMetadata = showingMetadata
        self.suppressEdgeSwipe = suppressEdgeSwipe
        self.bridge = bridge
        self.backGestureClosesOverlay = backGestureClosesOverlay
        self.hasCommitView = hasCommitView
        self.hostBack = hostBack
        self.onCommitViewDismiss = onCommitViewDismiss
        self.onOverlayBackSwipe = onOverlayBackSwipe
        self.sessionList = sessionList()
        self.chat = chat()
    }

    var body: some View {
        SessionChatColumns(width: screenWidth, showsBoth: split,
            showingList: showingSessionList, chatOffset: effectiveOffset,
            // Not while a swipe is revealing it: the flip would re-evaluate the
            // indicators as the drag starts. They pulse again once it has landed.
            canInteractWithChat: !showingMetadata,
            hasActiveChat: bridge.activeSessionId != nil,
            list: sessionList.environment(\.ripulSessionListCanBeSeen, screenIsShown && (split || (showingSessionList && !holdsListSeen) || chatSlidingIn)),
            chat: chat.overlay(alignment: .leading) {
                if !split && !showingSessionList && !landingOnList && !showingMetadata && !suppressEdgeSwipe {
                    // The strip along the edge is the swipe back's, not a
                    // message's swipe to reply (see ReservedEdgeSwipeView).
                    ReservedEdgeSwipeView(
                        onBegan: handleBegan,
                        onChanged: handleChanged,
                        onEnded: { offset, velocity in handleEnded(offset: offset, velocity: velocity) },
                        onCancelled: handleCancelled,
                        maxOffset: screenWidth,
                        onEdgeTouch: RipulChatLayerState.showsListOnEdgeTouch ? handleEdgeTouch : nil
                    )
                    .frame(width: ReservedEdgeSwipeView.width)
                    .ignoresSafeArea()
                }
            }, preferredListWidth: preferredListWidth, onResizeList: onResizeList,
            slideDriver: {
                #if os(iOS)
                slideDriver
                #else
                nil
                #endif
            }())
        // Animate navigation, not the window width embedded in effectiveOffset.
        // Gesture settling already supplies its own explicit transaction.
        .animation(split ? nil : slideAnimation, value: showingSessionList)
        .onChange(of: split) { _, _ in
            gestureActive = false; gestureSettling = false
            if landingOnList { landOnList() }
        }
        .onChange(of: showingSessionList) { _ in
            // Any list<->chat transition clears the gesture-settle flag. This
            // replaces a 600ms timer that could fire mid-slide (flipping the flag
            // and restarting the animation -> snap). Clearing it here means a
            // re-entry tap always finds gestureSettling=false, so its brake
            // matches the container and the slide never snaps.
            gestureSettling = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            settleAfterInterruption()
        }
    }

    /// A finger-tracked slide the system took the touch from — backgrounded
    /// mid-swipe, a call, Control Centre — can come back with `gestureActive`
    /// still latched on a partial `dragOffset` (the recogniser's cancel never
    /// reached us) and the web view still non-interactive behind it
    /// (`beginDrag`). The chat then sits part-way across the screen, dead to
    /// touch, until the next edge swipe. Treat it as the cancel it was; a
    /// container at rest is untouched.
    private func settleAfterInterruption() {
        if landingOnList { landOnList() }
        #if os(iOS)
        if drivesSlide, slideDriver.isLive {
            slideDriver.finish(to: 0, velocity: 0) {}
            return
        }
        #endif
        guard gestureActive else { return }
        NSLog("[FGSETTLE] chat slide settled from offset=\(Int(dragOffset))/\(Int(screenWidth)) list=\(showingSessionList)")
        handleCancelled()
    }

    /// Mark a gesture's spring-back-to-rest so `slideAnimation` uses the spring
    /// (not the pick-a-session brake) for a settle. Cleared on the next
    /// list<->chat transition (see onChange above), so it can't race a timer.
    private func beginGestureSettle() {
        gestureSettling = true
    }

    /// The first thing a swipe back does is put the keyboard away: the
    /// composer gives up focus and keeps its draft. The list only takes over
    /// once the slide has landed (`landOnList`), so a focused composer kept
    /// the keyboard over the list for the whole slide, and was focused again
    /// when the chat next came back.
    /// A finger on the left edge over a chat (`RipulChatLayerState.showsListOnEdgeTouch`): the
    /// chat is held just away from rest so the covered list is shown now, while nothing moves,
    /// rather than on the swipe's first moving frame. Back at rest if the finger lifts without
    /// a swipe.
    private func handleEdgeTouch(_ down: Bool) {
        #if os(iOS)
        var still = Transaction()
        still.disablesAnimations = true
        if down {
            guard !split, !showingSessionList, !landingOnList, !gestureActive, !backGestureClosesOverlay,
                  !hasCommitView, swipeGoesToHost == nil, !ChatPaneSlides.moves else { return }
            edgeTouch.showing = true
            edgeTouch.swiped = false
            #if DEBUG
            PerfJournal.appendMeasurement(String(format: "[EDGETIME] left touch-down reveal %.4f", CACurrentMediaTime()))
            #endif
            if drivesSlide {
                slideDriver.track(ChatPaneSlides.heldOffset)
            } else {
                withTransaction(still) {
                    gestureActive = true
                    dragOffset = ChatPaneSlides.heldOffset
                }
            }
            // The keyboard put away now, while nothing moves, not on the first moving frame.
            if NativeChatPerformance.isEnabled(.resignKeyboardOnEdgeTouch) {
                #if DEBUG
                let started = DebugProbes.off ? nil : CACurrentMediaTime()
                #endif
                bridge.hostingWindow?.endEditing(true)
                #if DEBUG
                if let started {
                    PerfJournal.appendMeasurement(String(format: "[EDGETIME] keyboard away at touch-down %.0f ms", (CACurrentMediaTime() - started) * 1000))
                }
                #endif
            }
        } else if edgeTouch.showing {
            edgeTouch.showing = false
            if !edgeTouch.swiped {
                if drivesSlide { slideDriver.finish(to: 0, velocity: 0) {} }
                else { withTransaction(still) { gestureActive = false } }
            }
        }
        #endif
    }

    private func handleBegan() {
        edgeTouch.swiped = true
        guard !backGestureClosesOverlay else { return }
        // Measured from here, so the probe sees what ending editing costs.
        ChatSlideProbe.shared.begin()
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        bridge.hostingWindow?.endEditing(true)
        #if DEBUG
        if let started {
            let ms = (CACurrentMediaTime() - started) * 1000
            if ms >= 2 { PerfJournal.appendMeasurement(String(format: "[EDGETIME] keyboard away as the swipe began %.0f ms", ms)) }
        }
        #endif
    }

    /// The swipe back carries the whole screen back where the host opened the
    /// chat from, unless the chat has something of its own to close first.
    private var swipeGoesToHost: RipulRootBack? {
        guard let hostBack, !backGestureClosesOverlay, !hasCommitView else { return nil }
        return hostBack
    }

    private func handleChanged(_ offset: CGFloat) {
        guard !backGestureClosesOverlay else { return }
        ChatSlideProbe.shared.begin()
        #if os(iOS)
        RipulSlideCoordination.noteSlideActivity()
        #endif
        bridge.beginDrag()
        if let host = swipeGoesToHost {
            host.handler.backSwipeChanged(offset)
            return
        }
        var t = Transaction()
        t.disablesAnimations = true
        #if os(iOS)
        if drivesSlide, !hasCommitView {
            slideDriver.track(offset)
            return
        }
        // The finger moves a picture of the chat in UIKit: SwiftUI holds the chat just away
        // from rest (the list comes into the window, the picture is taken) and hears nothing
        // more until the swipe ends, so no frame of it renders the screen again.
        if ChatPaneSlides.moves, !split, !hasCommitView, let pane = ChatPaneDrag.pane {
            if !gestureActive {
                pictureDrag.active = true
                withTransaction(t) {
                    gestureActive = true
                    dragOffset = ChatPaneSlides.heldOffset
                }
                return
            }
            if pictureDrag.active, pane.hasPicture {
                pane.movePicture(by: max(0, offset) - ChatPaneSlides.heldOffset)
                return
            }
            // No picture could be taken: the chat itself moves, as without the switch.
            pictureDrag.active = false
        }
        #endif
        withTransaction(t) {
            gestureActive = true
            dragOffset = offset
        }
    }

    #if os(iOS)
    /// Ends a swipe that moved a picture of the chat (`handleChanged`). Committed, the picture
    /// springs off the screen and the list takes over where it already is, with no slide of
    /// its own; given up, it springs home and the live chat comes back at once.
    private func endPictureDrag(commit: Bool, velocity: CGFloat) {
        pictureDrag.active = false
        let pane = ChatPaneDrag.pane
        var still = Transaction()
        still.disablesAnimations = true
        if commit {
            bridge.endDrag(delay: 0.5)
            RipulSlideCoordination.chatLandingOnList = true
            let land = {
                withTransaction(still) { dragOffset = screenWidth }
                pane?.resetPicture()
                RipulSlideCoordination.chatLandingOnList = false
                RipulSlideCoordination.noteSlideActivity()
                ChatSlideProbe.mark("list flip")
                // The chrome's own switch to the list animates as it always has.
                withAnimation(chatSlideSpring) { showingSessionList = true }
                withTransaction(still) { gestureActive = false }
            }
            guard let pane else { land(); return }
            pane.springPicture(to: screenWidth - ChatPaneSlides.heldOffset, velocity: velocity, completion: land)
        } else {
            bridge.endDrag(delay: 0.22)
            let home = {
                pane?.goLive()
                withTransaction(still) { gestureActive = false }
            }
            guard let pane else { home(); return }
            pane.springPicture(to: -ChatPaneSlides.heldOffset, velocity: velocity, completion: home)
        }
    }
    #endif

    private func handleEnded(offset: CGFloat, velocity: CGFloat) {
        if let host = swipeGoesToHost {
            #if os(iOS)
            RipulSlideCoordination.noteSlideActivity()
            #endif
            ChatSlideProbe.shared.release(label: String(format: "host back offset=%.0f v=%.0f", offset, velocity))
            bridge.endDrag(delay: 0.5)
            host.handler.backSwipeEnded(offset: offset, velocity: velocity)
            return
        }
        beginGestureSettle()
        #if os(iOS)
        RipulSlideCoordination.noteSlideActivity()
        #endif
        if backGestureClosesOverlay {
            bridge.endDrag()
            withAnimation(chatSlideSpring) { gestureActive = false }
            if offset > 40 { onOverlayBackSwipe() }
            return
        }

        let shouldCommit = offset > screenWidth * 0.35 || velocity > 400
        ChatSlideProbe.shared.release(settle: shouldCommit ? 1.0 : 0.7, label: String(format: "%@ offset=%.0f/%.0f v=%.0f",
            shouldCommit ? "commit" : "cancel", offset, screenWidth, velocity))
        #if os(iOS)
        if pictureDrag.active {
            endPictureDrag(commit: shouldCommit, velocity: velocity)
            return
        }
        if drivesSlide, slideDriver.isLive {
            endDrivenSlide(commit: shouldCommit, velocity: velocity)
            return
        }
        #endif
        if shouldCommit {
            if hasCommitView {
                bridge.endDrag(delay: 0.35)
                withAnimation(chatSlideSpring) {
                    gestureActive = false
                }
                onCommitViewDismiss()
            } else {
                bridge.endDrag(delay: 0.5)
                withAnimation(chatSlideSpring) {
                    gestureActive = false
                    landingOnList = true
                }
                RipulSlideCoordination.chatLandingOnList = true
                // chatSlideSpring (response 0.45) has visibly arrived by here.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { landOnList() }
            }
        } else {
            bridge.endDrag(delay: 0.22)
            withAnimation(chatSlideSpring) {
                gestureActive = false
            }
        }
    }

    #if os(iOS)
    /// Ends a swipe the container moved (`agentSplitContainer` stage 2). Committed, the chat
    /// springs to the edge on its layer and the binding flips once it is there, which moves
    /// nothing (the offset it gives is where the chat already is); given up, it springs home.
    private func endDrivenSlide(commit: Bool, velocity: CGFloat) {
        if commit {
            bridge.endDrag(delay: 0.5)
            RipulSlideCoordination.chatLandingOnList = true
            slideDriver.finish(to: screenWidth, velocity: velocity) {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { landingOnList = true }
                landOnList()
            }
        } else {
            bridge.endDrag(delay: 0.22)
            slideDriver.finish(to: 0, velocity: velocity) {}
        }
    }
    #endif

    /// Hand a landed swipe-back to the binding. The offset is already at the
    /// list, so this moves nothing; the chrome (title bar, shell bar) still
    /// animates its own switch to list mode on the slide spring.
    private func landOnList() {
        guard landingOnList else { return }
        // The host's drawer was swiped open during the landing: flip once it
        // is at rest, not under the finger.
        if RipulSlideCoordination.drawerInteracting {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { landOnList() }
            return
        }
        RipulSlideCoordination.chatLandingOnList = false
        RipulSlideCoordination.noteSlideActivity()
        ChatSlideProbe.mark("list flip")
        // `NativeChatPerformance.chatLandTwoStep`: the bars switch to the list on this frame and
        // the list's rows start their indicators on a later one, not both on the same frame.
        let twoStep = NativeChatPerformance.isEnabled(.chatLandTwoStep)
        if twoStep { holdsListSeen = true }
        withAnimation(chatSlideSpring) {
            showingSessionList = true
            landingOnList = false
        }
        if twoStep {
            DispatchQueue.main.async { DispatchQueue.main.async { holdsListSeen = false } }
        }
    }

    private func handleCancelled() {
        ChatSlideProbe.shared.release(label: "cancelled")
        if let host = swipeGoesToHost {
            bridge.endDrag(delay: 0.18)
            host.handler.backSwipeCancelled()
            return
        }
        beginGestureSettle()
        #if os(iOS)
        if pictureDrag.active {
            endPictureDrag(commit: false, velocity: 0)
            return
        }
        if drivesSlide, slideDriver.isLive {
            endDrivenSlide(commit: false, velocity: 0)
            return
        }
        #endif
        bridge.endDrag(delay: 0.18)
        withAnimation(chatSlideSpring) {
            gestureActive = false
        }
    }
}

// MARK: - Commit View Banner

/// Bottom banner shown when viewing a read-only committed session.
/// Replaces the chat input area with a clear indicator and a resume button.
private struct CommitViewBanner: View {
    let shortSha: String
    let onResume: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye")
                .font(.ripulIcon(size: 14, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))

            VStack(alignment: .leading, spacing: 1) {
                Text("Read Only")
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                Text("Viewing commit \(shortSha)")
                    .font(.ripul(.caption2))
                    .foregroundStyle(.ripul(.textSecondary))
            }

            Spacer()

            Button(action: onResume) {
                Label("Resume", systemImage: "play.fill")
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.onAccent))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.ripul(.info), in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(.ultraThinMaterial)
                .shadow(color: Color.ripul(system: .black).opacity(0.1), radius: 8, y: -2)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}

@MainActor
private final class AgentScreenWidthTracker {
    var lastMeasuredWidth: CGFloat = 0
    var latestTopChrome: WindowTopChromeClearance?
    var lastParentGlobalY: CGFloat?
    #if os(iOS) && !targetEnvironment(macCatalyst)
    weak var window: UIWindow?
    var targetWindowSize: CGSize?
    /// The window's size when `lastMeasuredWidth` was measured.
    var lastMeasuredWindowSize: CGSize = .zero
    private var settleWorkItem: DispatchWorkItem?

    /// Whether the last width was measured with the window at `size`, or the check is off
    /// (`NativeChatPerformance.turnInsetsFromOwnPose`). A screen that missed a turn's layout
    /// (one no longer laid out, or moved between controllers as the turn ran) still holds the
    /// pose before's width: taken as this pose's, it taught the turns 282 and 366 for the open
    /// Duo on its side (Peter's Duo, 22 November 2026).
    func measured(in size: CGSize) -> Bool {
        guard NativeChatPerformance.isEnabled(.turnInsetsFromOwnPose) else { return true }
        return lastMeasuredWindowSize.width.rounded() == size.width.rounded()
            && lastMeasuredWindowSize.height.rounded() == size.height.rounded()
    }
    private var deferredWidthWorkItem: DispatchWorkItem?

    func cancelDeferredWidthCheck() {
        deferredWidthWorkItem?.cancel()
        deferredWidthWorkItem = nil
    }

    func scheduleDeferredWidthCheck(_ apply: @escaping @MainActor (CGFloat) -> Void) {
        cancelDeferredWidthCheck()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.deferredWidthWorkItem = nil
            apply(self.lastMeasuredWidth)
        }
        deferredWidthWorkItem = item
        DispatchQueue.main.async(execute: item)
    }

    func cancelSettle() {
        settleWorkItem?.cancel()
        settleWorkItem = nil
    }

    func scheduleSettle(width: CGFloat) {
        cancelSettle()
        guard width > 0 else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.targetWindowSize == nil,
                  let winSize = self.window?.bounds.size,
                  winSize.width >= width, self.measured(in: winSize) else { return }
            AgentScreenTurnInsets.remember((winSize.width - width).rounded(), for: winSize)
            if let chrome = self.latestTopChrome {
                AgentScreenTurnInsets.rememberTopChrome(chrome, for: winSize)
            }
        }
        settleWorkItem = item
        // After UIKit's passing safe areas: on the Duo a resize's first insets settle about 0.8 s
        // later (the chat layer's geometry lines, 23 November 2026).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: item)
    }
    #endif
}

#if os(iOS) && !targetEnvironment(macCatalyst)
private struct AgentScreenWindowProbe: UIViewRepresentable {
    let tracker: AgentScreenWidthTracker

    final class ProbeView: UIView {
        var tracker: AgentScreenWidthTracker?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            tracker?.window = window
            if window != nil, let tracker, tracker.lastMeasuredWidth > 0, tracker.targetWindowSize == nil {
                tracker.scheduleSettle(width: tracker.lastMeasuredWidth)
            }
        }
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.tracker = tracker
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.tracker = tracker
        if view.window != nil { tracker.window = view.window }
    }
}

/// The window's width less the Agents screen's at each window size: what the window
/// holds beside the screen there (the open Duo's side rail on its side, nothing
/// upright). A turn predicts the screen's coming width from it (`SizeTransitionReader`
/// in `RipulAgentScreen`): the window's whole change of width was wrong by the rail,
/// 84 points, and its correction cost another layout of the turn.
@MainActor
private enum AgentScreenTurnInsets {
    private static var bySize: [String: CGFloat] = [:]
    private static var topChromeBySize: [String: WindowTopChromeClearance] = [:]

    /// A turn's end remembers the inset the screen measured, and a turn's start remembers the
    /// pose before only from a measured width (8c6b433298). `ripul.agentScreen.measuredTurnInsetsOff`
    /// (`ripul://perf?default=ripul.agentScreen.measuredTurnInsetsOff&value=on`) goes back to
    /// before it, for bisecting the nightly bench's rotate regression of 23 November 2026. Read at
    /// each turn.
    static var fromMeasuredWidths: Bool {
        !UserDefaults.standard.bool(forKey: "ripul.agentScreen.measuredTurnInsetsOff")
    }

    /// Predict `topChrome` at turn start alongside `availableWidth` so warm turns skip the
    /// late `AgentScreen body: __topChrome changed` pass. Revert switch:
    /// `ripul://perf?default=ripul.agentScreen.topChromePredictionOff&value=on`.
    static var predictsTopChrome: Bool {
        !UserDefaults.standard.bool(forKey: "ripul.agentScreen.topChromePredictionOff")
    }

    private static func key(_ size: CGSize) -> String {
        "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    static func remember(_ inset: CGFloat, for size: CGSize) {
        guard inset >= 0, bySize.count < 32 || bySize[key(size)] != nil else { return }
        bySize[key(size)] = inset
    }

    static func rememberIfUnset(_ inset: CGFloat, for size: CGSize) {
        guard bySize[key(size)] == nil else { return }
        remember(inset, for: size)
    }

    static func inset(for size: CGSize) -> CGFloat? {
        bySize[key(size)]
    }

    static func rememberTopChrome(_ chrome: WindowTopChromeClearance, for size: CGSize) {
        let k = key(size)
        guard topChromeBySize.count < 32 || topChromeBySize[k] != nil else { return }
        topChromeBySize[k] = chrome
    }

    static func rememberTopChromeIfUnset(_ chrome: WindowTopChromeClearance, for size: CGSize) {
        guard topChromeBySize[key(size)] == nil else { return }
        rememberTopChrome(chrome, for: size)
    }

    static func topChrome(for size: CGSize) -> WindowTopChromeClearance? {
        topChromeBySize[key(size)]
    }
}
#endif
#endif

/// What `RipulAgentScreen.handleEdgeTouch` keeps between a finger landing and lifting.
final class EdgeTouchHold {
    var showing = false
    var swiped = false
}
