import SwiftUI
import Combine
import QuartzCore

/// Public, drop-in native session list.
///
/// Renders the paired host machines and their sessions (via `GlassSessionsList`)
/// backed by a `RipulSessionListModel`. The host supplies:
/// - `bridge` — the `AgentBridge` that owns the relay connection + session stores,
/// - `cache` — an isolated `RipulSessionCache` suite for persisted list state,
/// - `tokenProvider` — returns the current Ripul (Clerk) token for the relay
///   machine API,
/// - `onSelectSession` — invoked with the `ChatSession` to display when a row is
///   opened / a machine is connected,
/// - `onDismiss` — invoked to dismiss the list (e.g. hand back to the chat view).
///
/// Folders / onboarding are optional injected slots; a host that does not
/// provide them simply doesn't render them (a built-in empty state is used
/// when `emptyStateOverride` is nil). Invites render from `invitesSection` if
/// injected, else — on iOS — from `inviteManager`'s SDK panel.
///
/// Embedded mode (`RipulAgentScreen`): pass `model:` to share an externally-owned
/// list model, `showsTitleLozenge: false` when the screen's unified top bar owns
/// the title (the list then reserves only the 52pt top spacer, exactly like the
/// native app's SessionListScreen), and optionally `chooseMode:` / `showingSidebar:`.
/// What a `RipulSessionsView` shows.
public enum RipulSessionsPresentation: Equatable, Hashable {
    /// The whole list, as the Agents screen shows it: Machines, invitations,
    /// and the Sessions panel with its search, filter and selection.
    case full
    /// The first `limit` conversations of the same list, in its order and drawn
    /// by its own rows, each with its context menu: for a screen that shows a
    /// few chats among other things and scrolls them itself (Ripul's Home,
    /// Peter, 2 November 2026: a reduced Agents list, not a new one). Only the
    /// most recent: pinned chats are left out, since they keep their own place
    /// at the top of the full list (Peter, 5 November 2026). A chat
    /// that has started others counts as one, and opening it shows its started
    /// chats and fold under it, so the rows grow to fit them. No panels, search,
    /// selection, invitations or older chats; the rows stack rather than
    /// scroll. A tap hands the row to
    /// `onPickUnifiedSession`, and the view answers none of the open, window
    /// or move requests, which stay with the full list on the Agents screen.
    case recent(limit: Int, autoSort: Bool = true)
    /// The chats these ids name, drawn as `recent` draws its rows (stacked,
    /// each with its context menu) but every one of them, pinned ones first as
    /// on the Agents screen, in its live order, nested as the list nests them
    /// among themselves: a project's chats on the Projects screen (Peter, 23
    /// November 2026: "reuse the sessions list on the agents screen filtering by
    /// project so it's a live view of active chats"). An id is any the chat is
    /// known by: its host chat id (`cli_<uuid>`), its page's, or its row's. A
    /// chat the list does not hold (archived, older than its window) is not
    /// drawn, and nor is one the list only nests under them: since a chat's
    /// family joins a project with it (D9), one under a project chat but not in
    /// the project was kept out of it or taken out of it (25 November 2026).
    case only(chatIds: Set<String>)

    /// A project's chats (`only`), drawn on a screen of their own.
    var isProjectChats: Bool { if case .only = self { return true } else { return false } }
    /// The list as a chat picker: every chat, as the Agents screen draws and searches it, with a tap ticking a row in
    /// the list's own select mode rather than opening it (Peter, 24 November 2026: "I thought it could be used as a
    /// component and be used as a chat picker"). The chats `excluding` names (any id they are known by, as in `only`)
    /// are left out. The ticked rows go to `onPickedSessionsChanged`. No machines, invitations, batch actions or
    /// older chats, and none of the list's own work on showing (the host's model is borrowed as it is).
    case picking(excluding: Set<String>)
}

@available(iOS 26.0, macOS 26.0, *)
public struct RipulSessionsView: View {
    @Environment(\.ripulWindowContext) private var workspace
    private var bridge: AgentBridge
    /// Owned once, not observed; views track the model's reads via Observation.
    @StateObject private var modelOwner: UnobservedOwner<RipulSessionListModel>
    private var model: RipulSessionListModel { modelOwner.value }
    private let cache: RipulSessionCache
    /// The model handed in, for equality; nil when this view built its own.
    private let modelRef: RipulSessionListModel?
    /// The host's callbacks, behind a reference: see `RipulSessionsViewActions`.
    private let actions: RipulSessionsViewActions
    private var onSelectSession: @MainActor (ChatSession) async -> Void { actions.onSelectSession }
    private var onDismiss: () -> Void { actions.onDismiss }
    private var invitesSection: ((InvitesSectionActions) -> AnyView)? { actions.invitesSection }
    private var emptyStateOverride: (() -> AnyView)? { actions.emptyStateOverride }
    private var onPickUnifiedSession: ((UnifiedSession) -> Void)? { actions.onPickUnifiedSession }
    private var onListedSessionsChanged: (([RipulListedSession]) -> Void)? { actions.onListedSessionsChanged }
    private var onPickedSessionsChanged: (([UnifiedSession]) -> Void)? { actions.onPickedSessionsChanged }
    /// Which optional callbacks were supplied at construction. The body
    /// branches on these, so they take part in equality.
    private let suppliedCallbacks: [Bool]
    private let allowRipulAgents: Bool
    private let inviteManager: RipulInviteManager?
    private let chooseMode: RipulChooseMode?
    private let showsTitleLozenge: Bool
    private let showingSidebar: Binding<Bool>?
    private let quickActionsEnabled: Bool
    private let showsMachinesPanel: Bool
    /// Embedded mode reserves 52pt at the top for the host screen's floating
    /// unified bar. Pass `false` only where no floating bar covers the list.
    /// The shared agent workspace has a list header even with docked metadata.
    private let reservesTopBarSpace: Bool
    /// Header title for the agents panel (empty by default; "Agents"
    /// when the closed Duo portrait rail absorbs the Agents top bar).
    private let sessionsPanelTitle: String
    /// The open chat is on screen beside this list, so its row is marked as
    /// selected. False wherever the chat takes the list's place (an iPhone, a
    /// picker sheet): the mark would only be in the way on the way back.
    private let highlightsActiveSession: Bool
    /// The whole list, or a few of its first rows (`RipulSessionsPresentation`).
    private let presentation: RipulSessionsPresentation
    /// Pick mode: when set, tapping a session hands back its IDENTITY without
    /// opening it — no tab creation, no remote history import, no focus
    /// change. This is the sessions list as a picker (the link-to-plan sheet).
    /// `ripul://choose` keeps the open path: it needs an openable tab back.

    /// Read through `ScreenShownTracker` (`screenShownLeaves`): the list re-runs only on being
    /// shown again, to catch up on the chats it stopped following; on being hidden it stops
    /// following them at its next render.
    @State private var shownBox = ScreenShownBox()
    @State private var shownRenders = 0
    @StoredDefault(RipulCmsAgents.pocDefaultsKey) private var useCmsAgentsList = true
    @ObservedObject private var cmsConfig = RipulFirstPartyCms.shared
    private var screenIsShown: Bool { shownBox.shown }
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen

    /// The model's chats, followed only while someone can see this list. A Mac
    /// reports a changed chat up to ten times a minute while agents work, and
    /// every list took each report and arranged all its chats again, behind
    /// another tab or under a chat as well: 20-50 runs a minute, up to 345 ms
    /// each, on Peter's Duo (5 November 2026). A list nobody can see follows only
    /// chats joining or leaving, and takes the rest when it is shown again.
    private var chats: [UnifiedSession] { chats(seen: listIsSeen) }

    private func chats(seen: Bool) -> [UnifiedSession] {
        var rows: [UnifiedSession]
        if seen {
            rows = model.unifiedSessions
        } else {
            _ = model.unifiedSessionIdsRevision
            rows = model.unifiedSessionsUnobserved
        }
        #if DEBUG
        if SyntheticSessionRows.count > 0 {
            rows += seen ? SyntheticSessionRows.shared.rows : SyntheticSessionRows.shared.rowsUnobserved
        }
        #endif
        return rows
    }

    /// Someone can see this list: its screen is shown and nothing covers it.
    private var listIsSeen: Bool {
        #if DEBUG
        if RipulSessionsView.hiddenListsFollow { return true }
        #endif
        #if os(iOS)
        // Behind a chat on its own layer the list's host is hidden though its screen still
        // shows it (`coveredListIdle`). That host is the Agents screen's, so only its own list
        // reads it: a project's chats on the Projects screen are seen while the Agents tab is
        // parked behind it, and counted themselves unseen, so a fold opened there showed only
        // after the tab was drawn again (Peter, 25 November 2026).
        if NativeChatPerformance.isEnabled(.coveredListIdle), !presentation.isProjectChats,
           RipulChatLayerState.shared.listHidden { return false }
        #endif
        return screenIsShown && listCanBeSeen
    }

    #if DEBUG
    /// `-ripul.debug.hiddenListsFollow YES`: hidden lists follow every change
    /// as they did before, to measure what idling them saves.
    private static let hiddenListsFollow = UserDefaults.standard.bool(forKey: "ripul.debug.hiddenListsFollow")
    #endif

    @Environment(\.newChatAction) private var newChatAction
    private var createNewChat: ((String?) -> Void)? { newChatAction.map { action in { action($0) } } }
    /// How far the bottom notice must rise to clear the host's tab bar (or
    /// the home indicator). The workspace column ignores the vertical safe
    /// area, so a plain bottom inset would put the notice under the bar.
    /// Read only by the notice's padding: as this view's own state, each new
    /// measurement redrew the list under it.
    @State private var noticeBottomClearance = MeasuredClearance()
    @State private var searchText = ""
    @State private var renamingSession: ChatSession?
    @State private var renameText = ""
    @State private var machineIcons: [String: String] = [:]
    @State private var errorDetails: String?
    @State private var errorSubject: ConnectionDiagnosisSubject?
    /// Host-defined quick actions per machine — owned here (the app's deleted
    /// twin kept them in the list). Seeded from cache, refreshed on row expand.
    @State private var remoteActionsByMachine: [String: [RemoteActionDescriptor]] = [:]
    @State private var visibility = SessionListVisibility()
    /// Asks for a render as if seen while a chat covers the list (`CoveredListCatchUp`).
    @State private var coveredCatchUp = CoveredListCatchUp()

    public init(
        bridge: AgentBridge,
        cache: RipulSessionCache,
        tokenProvider: @escaping () -> String?,
        onSelectSession: @escaping @MainActor (ChatSession) async -> Void,
        onDismiss: @escaping () -> Void = {},
        allowRipulAgents: Bool = false,
        invitesSection: ((InvitesSectionActions) -> AnyView)? = nil,
        inviteManager: RipulInviteManager? = nil,
        emptyStateOverride: (() -> AnyView)? = nil,
        model: RipulSessionListModel? = nil,
        chooseMode: RipulChooseMode? = nil,
        showsTitleLozenge: Bool = true,
        showingSidebar: Binding<Bool>? = nil,
        quickActionsEnabled: Bool = false,
        showsMachinesPanel: Bool = true,
        reservesTopBarSpace: Bool = true,
        sessionsPanelTitle: String = "",
        highlightsActiveSession: Bool = false,
        onListedSessionsChanged: (([RipulListedSession]) -> Void)? = nil,
        onPickUnifiedSession: ((UnifiedSession) -> Void)? = nil,
        presentation: RipulSessionsPresentation = .full
    ) {
        let actions = RipulSessionsViewActions()
        actions.update(onSelectSession: onSelectSession, onDismiss: onDismiss,
                       invitesSection: invitesSection, emptyStateOverride: emptyStateOverride,
                       onListedSessionsChanged: onListedSessionsChanged,
                       onPickUnifiedSession: onPickUnifiedSession)
        self.init(bridge: bridge, cache: cache, tokenProvider: tokenProvider, actions: actions,
                  allowRipulAgents: allowRipulAgents, inviteManager: inviteManager, model: model,
                  chooseMode: chooseMode, showsTitleLozenge: showsTitleLozenge,
                  showingSidebar: showingSidebar, quickActionsEnabled: quickActionsEnabled,
                  showsMachinesPanel: showsMachinesPanel,
                  reservesTopBarSpace: reservesTopBarSpace, sessionsPanelTitle: sessionsPanelTitle,
                  highlightsActiveSession: highlightsActiveSession,
                  presentation: presentation)
    }

    /// For a host that re-renders often (the agent screen, on every list/chat
    /// flip): pass one `actions` box it owns and refreshes each render, and
    /// apply `.equatable()`. The list then skips re-rendering when nothing it
    /// shows has changed — the callbacks, being behind the box, are always
    /// the latest without taking part in equality.
    public init(
        bridge: AgentBridge,
        cache: RipulSessionCache,
        tokenProvider: @escaping () -> String?,
        actions: RipulSessionsViewActions,
        allowRipulAgents: Bool = false,
        inviteManager: RipulInviteManager? = nil,
        model: RipulSessionListModel? = nil,
        chooseMode: RipulChooseMode? = nil,
        showsTitleLozenge: Bool = true,
        showingSidebar: Binding<Bool>? = nil,
        quickActionsEnabled: Bool = false,
        showsMachinesPanel: Bool = true,
        reservesTopBarSpace: Bool = true,
        sessionsPanelTitle: String = "",
        highlightsActiveSession: Bool = false,
        presentation: RipulSessionsPresentation = .full
    ) {
        self.presentation = presentation
        self.bridge = bridge
        self.cache = cache
        self.modelRef = model
        self.actions = actions
        self.suppliedCallbacks = [actions.invitesSection != nil, actions.emptyStateOverride != nil,
                                  actions.onListedSessionsChanged != nil, actions.onPickUnifiedSession != nil,
                                  actions.onPickedSessionsChanged != nil]
        self.allowRipulAgents = allowRipulAgents
        self.inviteManager = inviteManager
        self.chooseMode = chooseMode
        self.showsTitleLozenge = showsTitleLozenge
        self.showingSidebar = showingSidebar
        self.quickActionsEnabled = quickActionsEnabled && showsMachinesPanel
        self.showsMachinesPanel = showsMachinesPanel
        self.reservesTopBarSpace = reservesTopBarSpace
        self.sessionsPanelTitle = sessionsPanelTitle
        self.highlightsActiveSession = highlightsActiveSession
        _modelOwner = StateObject(wrappedValue: UnobservedOwner(model ?? RipulSessionListModel(
            bridge: bridge,
            tokenProvider: tokenProvider,
            cache: cache
        )))
    }

    private var callbacks: SessionsListCallbacks {
        SessionsListCallbacks(
            onFocusSession: { session in
                // A tab handed in from outside the list (an accepted invite,
                // a machine-panel open) goes through the SAME path a row tap
                // takes when its row exists: spinner, latest-tap-wins
                // cancellation and the persistent error notice all live in
                // `openSession`. Only a tab with no row yet falls back to a
                // bare focus.
                if onPickUnifiedSession == nil,
                   let row = model.row(representing: session) {
                    model.openSession(row, onSelect: onSelectSession, onDismiss: onDismiss)
                } else {
                    Task { await onSelectSession(session) }
                }
            },
            onConnect: { machine in
                if model.usesDirectConnections { createNewChat?(machine.machineId); return }
                Task { await model.connect(to: machine, onSelect: onSelectSession, onDismiss: onDismiss) }
            },
            onNewCliSession: { machine, providerKey, modelId in
                if model.usesDirectConnections { createNewChat?(machine.machineId); return }
                Task { await model.connectWithProvider(providerKey, modelId: modelId, to: machine, onSelect: onSelectSession, onDismiss: onDismiss) }
            },
            onNewApiSession: { machine, modelId in
                if model.usesDirectConnections { createNewChat?(machine?.machineId); return }
                Task {
                    bridge.logSessionStartMarker("ios.tap", extra: "source=GlassSessionsList.quickApi")
                    if let chatId = await bridge.createNewChat(modelOverride: modelId, machineId: machine?.machineId) {
                        await model.applyActiveTagFilterIfNeeded(to: chatId)
                        await bridge.focusSession(id: chatId)
                        bridge.scrollToBottom()
                    }
                    onDismiss()
                }
            },
            onRestart: model.usesDirectConnections ? nil : { machine in
                Task { await model.restartMachine(machine) }
            },
            onToggleMachineDisabled: { machine in
                model.toggleMachineDisabled(machine)
            }
        )
    }

    /// Opens the session Siri named, via the same call a tapped row makes.
    ///
    /// The latch is only cleared once a matching session is actually found. A
    /// Siri cold launch arrives here before `unifiedSessions` has loaded, and
    /// clearing on a miss would drop the request silently — which is precisely
    /// the failure this replaced. In pick mode the request is dropped
    /// deliberately: the list is on screen to return a choice to someone else,
    /// and opening a chat underneath them would be wrong.
    private func honorOpenSessionRequest() {
        guard let wanted = RipulOpenSessionRequest.pendingSessionId else { return }
        guard onPickUnifiedSession == nil else {
            RipulOpenSessionRequest.pendingSessionId = nil
            RipulOpenSessionRequest.pendingFallbackSession = nil
            RipulOpenSessionRequest.finished(wanted, tabId: nil)
            return
        }
        // By row id, or any id the chat is known by (its host chat id, a
        // `cli_` tab id, or provider-prefixed session id): a deep link or
        // launch argument names the chat, not the list's row.
        let pendingMachine = RipulOpenSessionRequest.pendingMachineId
        let candidates = model.unifiedSessions.filter { session in
            guard let pendingMachine, !pendingMachine.isEmpty else { return true }
            return session.machineId == pendingMachine
                || session.machineName?.caseInsensitiveCompare(pendingMachine) == .orderedSame
        }
        let canonicalWanted = RipulChatLink.canonicalMatchKey(wanted)
        guard let session = candidates.first(where: { $0.id == wanted })
            ?? candidates.first(where: { $0.matchKeys.contains(wanted) })
            ?? candidates.first(where: { $0.attentionKeys.contains(wanted) })
            ?? candidates.first(where: {
                !canonicalWanted.isEmpty && (
                    RipulChatLink.canonicalMatchKey($0.id) == canonicalWanted
                    || $0.matchKeys.contains(where: { RipulChatLink.canonicalMatchKey($0) == canonicalWanted })
                )
            })
            ?? RipulOpenSessionRequest.pendingFallbackSession
        else {
            rescanForMissingRequest(wanted)
            return
        }
        // Same readiness as a window restore: on a cold launch the cached row
        // exists long before the bridge can open it, and opening then failed
        // ("not ready") with an error notice. Re-run as readiness changes.
        guard bridge.isSessionsReady,
              model.usesDirectConnections || session.machineName == nil || model.hasCompletedAuthRefresh
        else { return }
        RipulOpenSessionRequest.pendingSessionId = nil
        RipulOpenSessionRequest.pendingFallbackSession = nil
        // An explicit request (Siri, a share link, ripul://open-chat) beats
        // restoring the window's previous selection. Left pending, the launch
        // restore opened afterwards, superseded this open (latest tap wins)
        // and, being a restore, stayed on the list.
        if let workspace {
            workspace.pendingSessionID = nil
            workspace.restoresPendingSession = false
        }
        bridge.handleConsoleLog("LOG: [SIRI] opening session \(session.title)")
        let onSelect = onSelectSession
        // The chat a restore is reopening: selected again once it has
        // (`RipulSessionListModel.requestFollowsRestore`).
        model.openSession(session, request: true, onSelect: { tab in
            await onSelect(tab)
            // Whoever asked may be waiting to act on this chat.
            RipulOpenSessionRequest.finished(wanted, tabId: tab.id)
        }, onDismiss: onDismiss)
    }

    /// Runs Move to Machine for `ripul://move-chat`. The row is found by any id
    /// the chat is known by, including this device's own tab id. A miss
    /// rescans with backoff, since a chat just started on a Mac isn't listed
    /// until a scan lands — and one scan is not enough: it can be skipped as
    /// already in flight, and its rebuild lands after the await returns.
    private func honorMoveSessionRequest(id: String, targetMachineId: String) {
        let model = self.model
        let bridge = self.bridge
        Task { @MainActor in
            @MainActor func find() -> UnifiedSession? {
                model.unifiedSessions.first(where: { $0.id == id })
                    ?? model.unifiedSessions.first(where: { $0.matchKeys.contains(id) })
                    ?? model.unifiedSessions.first(where: { $0.ripulSession?.id == id })
            }
            var session = find()
            for delay in [0.0, 3, 8] where session == nil {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                await bridge.fetchSessions()
                await model.loadRemoteSessions(force: true)
                try? await Task.sleep(for: .seconds(1))
                session = find()
            }
            guard let session else {
                bridge.handleConsoleLog("LOG: [MOVE] request id=\(id) failed: chat not in the session list")
                return
            }
            guard let target = model.machines.first(where: { $0.machineId == targetMachineId }) else {
                bridge.handleConsoleLog("LOG: [MOVE] request id=\(id) failed: no machine \(targetMachineId)")
                return
            }
            model.moveSession(session, to: target)
        }
    }

    /// A chat named by a link or launch argument can be newer than the list:
    /// one just started on the Mac isn't listed until the next remote scan, and
    /// nothing else triggers one, so the request waited indefinitely. A miss
    /// rescans, backing off, and each scan's rebuild re-runs the request
    /// through `sessionCount`. After the last scan the request is dropped
    /// rather than left pending, where it would block the window's own restore.
    private func rescanForMissingRequest(_ wanted: String) {
        guard RipulOpenSessionRequest.rescan?.id != wanted,
              model.usesDirectConnections || model.hasCompletedAuthRefresh else { return }
        RipulOpenSessionRequest.rescan?.task.cancel()
        let model = self.model
        let bridge = self.bridge
        let onSelect = self.onSelectSession
        let task = Task { @MainActor in
            defer { if RipulOpenSessionRequest.rescan?.id == wanted { RipulOpenSessionRequest.rescan = nil } }
            var triedDirectOpen = false
            for delay in [0.0, 3, 8, 20] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, RipulOpenSessionRequest.pendingSessionId == wanted else { return }
                bridge.handleConsoleLog("LOG: [SIRI] \(wanted) not listed — rescanning")
                await model.loadRemoteSessions(force: true)
                guard !Task.isCancelled, RipulOpenSessionRequest.pendingSessionId == wanted else { return }
                // An older or archived chat (e.g. linked from search_chats) sits
                // outside the newest scan page; ask the host to open it directly.
                if !triedDirectOpen, !model.usesDirectConnections, bridge.isSessionsReady,
                   let directId = RipulChatLink.directOpenSessionId(wanted) {
                    triedDirectOpen = true
                    let targetMachine: RemoteMachine? = {
                        if let machineHint = RipulOpenSessionRequest.pendingMachineId, !machineHint.isEmpty {
                            return model.machines.first {
                                $0.machineId == machineHint
                                || $0.displayName.caseInsensitiveCompare(machineHint) == .orderedSame
                            }
                        }
                        if let activeId = bridge.activeSessionId,
                           let activeRow = model.unifiedSessions.first(where: {
                               $0.ripulSession?.id == activeId || $0.matchKeys.contains(activeId)
                           }),
                           let activeMachineId = activeRow.machineId,
                           let activeMachine = model.machines.first(where: { $0.machineId == activeMachineId }) {
                            return activeMachine
                        }
                        return model.machines.count == 1 ? model.machines.first : nil
                    }()
                    if let targetMachine {
                        let (tabId, _, _, _) = await bridge.openRemoteSession(
                            machineId: targetMachine.machineId,
                            sessionId: directId,
                            displayName: "Chat",
                            focus: false
                        )
                        guard !Task.isCancelled, RipulOpenSessionRequest.pendingSessionId == wanted else { return }
                        if let tabId {
                            var tab = bridge.sessions.first { $0.id == tabId }
                            if tab == nil {
                                await bridge.fetchSessions()
                                guard !Task.isCancelled, RipulOpenSessionRequest.pendingSessionId == wanted else { return }
                                tab = bridge.sessions.first { $0.id == tabId }
                            }
                            if let tab {
                                RipulOpenSessionRequest.pendingSessionId = nil
                                RipulOpenSessionRequest.pendingFallbackSession = nil
                                await onSelect(tab)
                                RipulOpenSessionRequest.finished(wanted, tabId: tab.id)
                                return
                            }
                        }
                    }
                }
            }
            // Room for the last scan's off-main rebuild to land.
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, RipulOpenSessionRequest.pendingSessionId == wanted else { return }
            RipulOpenSessionRequest.pendingSessionId = nil
            RipulOpenSessionRequest.finished(wanted, tabId: nil)
            bridge.handleConsoleLog("LOG: [SIRI] \(wanted) never listed — request dropped")
        }
        RipulOpenSessionRequest.rescan = (wanted, task)
    }

    private func honorWindowRequest() {
        // An explicit open request waiting for readiness takes precedence.
        guard RipulOpenSessionRequest.pendingSessionId == nil else { return }
        guard onPickUnifiedSession == nil, bridge.isSessionsReady,
              model.openingUnifiedSessionId == nil,
              let workspace, let wanted = workspace.pendingSessionID,
              let session = model.unifiedSessions.first(where: { $0.id == wanted || $0.matchKeys.contains(wanted) }) else { return }
        // The cached catalogue and JS callables precede authenticated relay setup.
        // Direct/local sessions do not depend on that web authentication path.
        guard model.usesDirectConnections || session.machineName == nil || model.hasCompletedAuthRefresh else { return }
        let restoring = workspace.restoresPendingSession
        workspace.pendingSessionID = nil
        workspace.restoresPendingSession = false
        model.openSession(session, restore: restoring, onSelect: { selected in
            #if DEBUG
            // `ripul://perf?default=ripul.debug.holdLaunchRestore&value=on`: a restore waits 6 s
            // before it selects, so a link can be sent while it is under way (obs_mwuaqhsl).
            if restoring, UserDefaults.standard.bool(forKey: "ripul.debug.holdLaunchRestore") {
                PerfJournal.append("[OPENREQ] restore of \(session.id.suffix(8)) held 6 s")
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard !Task.isCancelled else { return }
            }
            #endif
            workspace.select(sessionID: session.id, title: session.title)
            workspace.isRestoringSelection = restoring
            await onSelectSession(selected)
            workspace.isRestoringSelection = false
        }, onDismiss: { if !restoring { onDismiss() } })
    }

    /// Older Chats at the end of the list, or nil when no Mac can give any.
    private var olderChatsRow: OlderChatsRow? {
        let state: OlderChatsRow.State
        if model.isLoadingOlderSessions { state = .loading }
        else if model.hasMoreOlderSessions { state = .more }
        else if model.hasLoadedAllOlderSessions { state = .end }
        else { return nil }
        let model = self.model
        return OlderChatsRow(state: state, note: model.olderSessionsNote) { search in Task { await model.loadOlderSessions(matching: search) } }
    }

    private var remoteSearchState: RemoteSearchState? {
        guard !model.usesDirectConnections else { return nil }
        let model = self.model
        let currentQuery = searchText
        let select = onSelectSession
        let dismiss = onDismiss
        return RemoteSearchState(
            revision: model.remoteSearchRevision,
            query: model.remoteSearchQuery,
            sessions: model.remoteSearchSessions,
            snippetsById: model.remoteSearchSnippetsById,
            archivedIds: model.remoteSearchArchivedIds,
            isSearching: model.isSearchingRemote,
            includesArchived: model.searchIncludesArchived,
            includesMessages: model.searchIncludesMessages,
            allKnownTags: model.allKnownTags,
            isLoadingFilterMatches: model.isLoadingFilterMatches,
            onToggleArchived: { include in
                model.updateRemoteSearch(query: currentQuery, includeArchived: include)
            },
            onToggleMessages: { include in
                model.updateRemoteSearch(query: currentQuery, includeMessages: include)
            },
            onOpenArchived: { session in
                if let onPickUnifiedSession {
                    onPickUnifiedSession(session)
                } else {
                    model.restoreAndOpenArchivedSession(session, onSelect: select, onDismiss: dismiss)
                }
            },
            onFilterChanged: { tag, project in
                Task { await model.ensureFilteredSessionsLoaded(tag: tag, project: project) }
            }
        )
    }

    public var body: some View {
        let _ = ChatSlideProbe.markBody("RipulSessionsView") { Self._printChanges() }
        let _ = shownRenders
        bodyContent
            .screenShownTracker(shownBox, policy: .onShown, renders: $shownRenders)
    }

    @ViewBuilder private var bodyContent: some View {
        switch presentation {
        case .full:
            fullScreenList
        case .recent(_, let autoSort):
            // A few rows on another screen (`RipulSessionsPresentation.recent`): none of
            // this screen's own work, which stays with the full list: the first load,
            // open, window and move requests, and the top bar. When order is held
            // (`!autoSort`), drawn afresh once the first scan has settled so they take
            // it from the live list rather than the copy kept from last time; when
            // `autoSort` is true, rows already follow live recency so keeping the view
            // identity avoids destroying `SessionFamilies` and rebuilding `GlassRichList`.
            rowsOnAnotherScreen
                .id(!autoSort && model.hasSettledChats)
        case .only:
            // Named chats on another screen: as `recent`, with the order always live.
            rowsOnAnotherScreen
        case .picking:
            // A picker answers none of the open, window or move requests: they are the full list's.
            rowsOnAnotherScreen
        }
    }

    /// The rows another screen shows, with the machines' icons they draw.
    private var rowsOnAnotherScreen: some View {
        sessionsList
            .onAppear {
                let icons = RemoteMachine.iconsByDisplayName(machines: model.machines, cache: cache)
                if machineIcons != icons { machineIcons = icons }
            }
            .onChange(of: model.machines) { _, machines in
                let icons = RemoteMachine.iconsByDisplayName(machines: machines, cache: cache)
                if machineIcons != icons { machineIcons = icons }
            }
    }

    /// The list, and everything this screen does around it.
    private var fullScreenList: some View {
        sessionsList
        .task {
            // Pick mode borrows the HOST's live model — kicking initialLoad
            // there fires a publish burst on presentation that re-renders the
            // presenting subtree and knocks the just-presented sheet down
            // (tap Link -> sheet appears -> immediately falls back).
            if onPickUnifiedSession == nil {
                model.initialLoad()
            }
            if quickActionsEnabled, remoteActionsByMachine.isEmpty {
                remoteActionsByMachine = RemoteActionDescriptor.loadAllCached(cache: cache)
            }
        }
        .onReceive(workspace?.$pendingSessionID.eraseToAnyPublisher() ?? Just(nil).eraseToAnyPublisher()) { _ in honorWindowRequest() }
        // Chats joining or leaving, not each chat's every change.
        .onChange(of: model.unifiedSessionIdsRevision) { _ in honorWindowRequest() }
        .onChange(of: bridge.isSessionsReady) { _ in honorOpenSessionRequest(); honorWindowRequest() }
        .onChange(of: model.hasCompletedAuthRefresh) { _ in honorOpenSessionRequest(); honorWindowRequest() }
        .onRipulOpenSessionRequest(sessionCount: model.unifiedSessionsUnobserved.count) { honorOpenSessionRequest() }
        .onReceive(NotificationCenter.default.publisher(for: RipulMoveSessionRequest.notification)) { _ in
            if let request = RipulMoveSessionRequest.take() {
                honorMoveSessionRequest(id: request.sessionId, targetMachineId: request.targetMachineId)
            }
        }
        .onAppear {
            if let request = RipulMoveSessionRequest.take() {
                honorMoveSessionRequest(id: request.sessionId, targetMachineId: request.targetMachineId)
            }
        }
        .onAppear {
            let icons = RemoteMachine.iconsByDisplayName(machines: model.machines, cache: cache)
            if machineIcons != icons { machineIcons = icons }
        }
        .onChange(of: model.machines) { _, machines in
            let icons = RemoteMachine.iconsByDisplayName(machines: machines, cache: cache)
            if machineIcons != icons { machineIcons = icons }
        }
        .onReceive(NotificationCenter.default.publisher(for: RemoteMachine.iconsDidChangeNotification)) { _ in
            let icons = RemoteMachine.iconsByDisplayName(machines: model.machines, cache: cache)
            if machineIcons != icons { machineIcons = icons }
        }
        .ripulTopBarInset {
            if showsTitleLozenge {
                // Screen title lozenge — standalone mode. Long-press opens the
                // DevTools console (ConsoleLogViewer), presented by whoever hosts
                // this view.
                Text("Sessions")
                    .font(.ripul(.caption))
                    .fontWeight(.semibold)
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .modifier(GlassPillModifier())
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 1.0).onEnded { _ in
                            NotificationCenter.default.post(name: .ripulShowDevTools, object: nil)
                        }
                    )
                    .uiKitIdentifier("RipulSessions.topBar.titleLozenge")
                    .padding(.top, 4)
            } else {
                // Embedded mode — mirrors the native app's SessionListScreen: a
                // transparent 52pt spacer for the screen's floating unified top
                // bar, with the choose-mode banner below it when active. The
                // spacer is dropped where no floating bar covers the list (see
                // reservesTopBarSpace) — otherwise it reads as a stranded gap.
                VStack(spacing: 0) {
                    if reservesTopBarSpace {
                        Color.clear.frame(height: GlassTopBarLayout.contentReservation)
                    }
                    if let chooseMode {
                        ChooseModeBannerHost(chooseMode: chooseMode)
                    }
                }
            }
        }
        // No list-level drag to open the host's sidebar. It used to be a
        // DragGesture that flipped `showingSidebar` on release: it never
        // tracked the thumb, and because it recognised first it starved the
        // host's thumb-tracking edge recognizer (SidebarEdgeSwipeView), which
        // then never began. It was also attached with no binding at all,
        // swallowing horizontal drags for nothing. The host owns the edge.
        .renameSessionAlert(renamingSession: $renamingSession, renameText: $renameText, bridge: bridge)
        // Keep feedback on the list itself: a competing sheet/presentation
        // must not turn a failed open into a spinner that simply disappears.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Group {
                if let error = model.openSessionError ?? model.connectError {
                    sessionErrorNotice(error)
                } else if let note = model.infoNotice {
                    sessionInfoNotice(note)
                }
            }
            .modifier(MeasuredBottomPadding(clearance: noticeBottomClearance))
        }
        #if os(iOS)
        // Measure the whole list, outside the inset, so the notice's own
        // height never feeds back into the clearance.
        .background(SessionsScrollBoundsReader { [noticeBottomClearance] in
            noticeBottomClearance.set($0)
        })
        #endif
        .connectionDiagnosis($errorDetails, subject: errorSubject, bridge: bridge)
        // Move to Machine reports here, step by step, rather than in the
        // notice at the foot of the list, where a failed move went unseen.
        .ripulSheet(isPresented: Binding(
            get: { model.moveState != nil && !model.moveSheetHidden },
            set: { if !$0 { model.dismissMoveSheet() } }
        )) {
            MoveChatSheetHost(model: model)
        }
    }

    private var sessionsList: some View {
        let covered = screenIsShown && !listIsSeen
        // A catch-up asked for while a chat covers the list: this render is drawn as
        // if seen, so the back swipe that uncovers it finds nothing left to redo.
        let catchingUp = covered && CoveredListCatchUp.enabled && coveredCatchUp.takeRequest()
        // Asked for again when a slide or scroll that froze the list ends (`freezesDuringSlides`).
        _ = coveredCatchUp.generation
        // A list already drawn, while a chat slides over it or a scroll moves: what changed
        // waits for the slide to end. A new chat's row rebuilt the whole list in the middle
        // of the chat opening over it: 464 ms on the 15 Pro Max (17 November 2026).
        let frozen = CoveredListCatchUp.freezesDuringSlides && listIsSeen && !catchingUp
            && ChatSlideProbe.isHolding && visibility.renderedRevision != nil
        if frozen {
            MainThreadSampler.count("list.frozenRender")
            coveredCatchUp.thawAfterSlide()
        }
        let seen = (listIsSeen || catchingUp) && !frozen
        #if os(iOS) && DEBUG
        if RipulChatLayerState.listHostHidden {
            MainThreadSampler.count(seen ? "list.render.hiddenSeen" : "list.render.hiddenUnseen")
        }
        #endif
        let rows = chats(seen: seen)
        visibility.isSeen = seen || frozen
        visibility.sessionsRevision = model.unifiedSessionsRevision
        let revision: Int
        if seen {
            let followsRecency: Bool = if case .recent(_, let autoSort) = presentation {
                autoSort || visibility.renderedRevision == nil
            } else {
                true
            }
            var hasher = Hasher()
            hasher.combine(rows.count)
            hasher.combine(model.unifiedSessionsRevision)
            hasher.combine(model.machinesRevisionUnobserved)
            if followsRecency {
                hasher.combine(bridge.sessionList.recencyRevisionUnobserved)
            }
            hasher.combine(bridge.sessionList.workingOrAskingRevision)
            hasher.combine(bridge.sessionList.pinnedChatKeys)
            hasher.combine(bridge.tabIdentityRevision)
            hasher.combine(PendingQuestionStore.shared.questionsRevision)
            hasher.combine(highlightsActiveSession ? bridge.activeSessionId : nil)
            hasher.combine(presentation)
            hasher.combine(searchText)
            hasher.combine(renamingSession?.id)
            hasher.combine(renameText)
            hasher.combine(machineIcons)
            hasher.combine(remoteActionsByMachine.count)
            hasher.combine(model.isLoadingRemoteSessions)
            hasher.combine(model.hasSuccessfulMachinesResponse)
            hasher.combine(model.openingUnifiedSessionId)
            hasher.combine(model.archivingUnifiedSessionId)
            hasher.combine(model.deletingUnifiedSessionId)
            hasher.combine(model.leavingUnifiedSessionId)
            hasher.combine(model.sessionPlacements)
            hasher.combine(model.teamSharedKeys)
            hasher.combine(model.restartingMachineId)
            hasher.combine(model.restartSucceededId)
            hasher.combine(model.connectingMachineId)
            hasher.combine(model.isLoadingOlderSessions)
            hasher.combine(model.hasMoreOlderSessions)
            hasher.combine(model.hasLoadedAllOlderSessions)
            hasher.combine(model.olderSessionsNote)
            hasher.combine(model.remoteSearchRevision)
            hasher.combine(model.allKnownTags)
            hasher.combine(sessionsPanelTitle)
            hasher.combine(reservesTopBarSpace)
            hasher.combine(useCmsAgentsList && cmsConfig.isConfigured)
            revision = hasher.finalize()
        } else {
            revision = visibility.renderedRevision ?? 0
        }
        // Not drawn again with the screens around it while nobody can see it,
        // unless a chat joins or leaves (it names its chats to the host), and
        // not redrawn on a tab switch when nothing changed while it was hidden.
        return ListWhileHidden(isShown: seen, frozen: frozen, chatCount: rows.count, revision: revision, visibility: visibility) {
        // Only this subtree follows the ~2s last-active ticks of a running agent.
        LastActiveReader(model.lastActive) { lastActiveBySessionId in
        Group {
            if presentation == .full, onPickUnifiedSession == nil, !showsMachinesPanel,
               useCmsAgentsList, cmsConfig.isConfigured {
                RipulCmsAgentsView(
                    bridge: bridge,
                    model: model,
                    cache: cache,
                    sessions: rows,
                    lastActiveBySessionId: lastActiveBySessionId,
                    machineIcons: machineIcons,
                    selectedSessionId: highlightsActiveSession ? bridge.activeSessionId : nil,
                    olderChats: seen ? olderChatsRow : nil,
                    remoteSearch: seen ? remoteSearchState : nil,
                    inviteManager: onPickUnifiedSession == nil ? inviteManager : nil,
                    invitesSection: invitesSection,
                    emptyStateOverride: emptyStateOverride,
                    showsMachinesPanel: showsMachinesPanel,
                    sessionsPanelTitle: sessionsPanelTitle,
                    followsContainerTopCorners: !reservesTopBarSpace && !showsTitleLozenge,
                    visibility: visibility,
                    callbacks: callbacks,
                    onOpenUnifiedSession: { session in
                        model.openSession(session, onSelect: onSelectSession, onDismiss: onDismiss)
                    },
                    onDismissSheet: onDismiss,
                    onRefresh: {
                        Task { await inviteManager?.fetchInvites() }
                        Task { await bridge.refreshRunStates() }
                        await model.refresh()
                    },
                    onListedSessionsChanged: onListedSessionsChanged,
                    onActiveTagFilterChanged: { [model] tag in
                        model.activeTagFilter = tag
                    },
                    rowMenuAction: { [actions] session in actions.rowMenuAction?(session) },
                    searchText: $searchText,
                    sessionsRevision: model.unifiedSessionsRevision,
                    isSeen: seen
                )
            } else {
                GlassSessionsList(
                    bridge: bridge,
                    sessionStore: bridge.sessionList,
                    navigationStore: bridge.navigationStore,
                    cache: cache,
                    machines: model.machines,
                    connectingMachineId: model.connectingMachineId,
                    callbacks: callbacks,
                    unifiedSessions: rows,
                    isLoadingRemoteSessions: model.isLoadingRemoteSessions,
                    hasResolvedMachines: model.hasSuccessfulMachinesResponse,
                    openingUnifiedSessionId: model.openingUnifiedSessionId,
                    archivingUnifiedSessionId: model.archivingUnifiedSessionId,
                    deletingUnifiedSessionId: model.deletingUnifiedSessionId,
                    leavingUnifiedSessionId: model.leavingUnifiedSessionId,
                    deletingFromHost: model.deletingFromHost,
                    lastActiveBySessionId: lastActiveBySessionId,
                    onOpenUnifiedSession: { session in
                        if let onPickUnifiedSession {
                            onPickUnifiedSession(session)
                        } else {
                            model.openSession(session, onSelect: onSelectSession, onDismiss: onDismiss)
                        }
                    },
                    onArchiveUnifiedSession: { session in model.archiveSession(session) },
                    onDeleteUnifiedSession: { session in model.deleteSession(session) },
                    onRemoveFromRipulUnifiedSession: { session in model.deleteSession(session, keepRemote: true) },
                    onRemoveInvitedUnifiedSession: { session in model.removeInvitedSession(session) },
                    onLeaveInvitedUnifiedSession: { session in model.leaveInvitedSession(session) },
                    onMoveUnifiedSession: { session, target in model.moveSession(session, to: target) },
                    onBatchArchive: { sessions in model.batchArchiveSessions(sessions) },
                    onBatchDelete: { sessions in model.batchDeleteSessions(sessions) },
                    placements: model.sessionPlacements,
                    onPlaceSession: { session, parent, byItself in model.placeSession(session, under: parent, byItself: byItself) },
                    onPlaceSessions: { sessions, parent, byItself in model.placeSessions(sessions, under: parent, byItself: byItself) },
                    teamSharedKeys: model.teamSharedKeys,
                    teamSharing: { session in model.teamSharing(for: session) },
                    onSetTeamShared: { session, shared in model.setTeamShared(shared, session: session) },
                    onDismissSheet: onDismiss,
                    machineIcons: machineIcons,
                    restartingMachineId: model.restartingMachineId,
                    restartSucceededId: model.restartSucceededId,
                    // Not read at all without a chat beside the list, so a change of
                    // chat does not redraw it.
                    selectedSessionId: highlightsActiveSession ? bridge.activeSessionId : nil,
                    onRefresh: {
                        // The inbox is on this screen too, and `model.refresh()` leaves it
                        // to its manager. Not awaited: neither read should wait on the other.
                        Task { await inviteManager?.fetchInvites() }
                        // Which chats are running is pushed by each Mac. A pull is the
                        // one time every chat is asked about.
                        Task { await bridge.refreshRunStates() }
                        await model.refresh()
                    },
                    allowRipulAgents: allowRipulAgents,
                    showsMachinesPanel: showsMachinesPanel,
                    onDiscoverActions: quickActionsEnabled ? { machine in
                        Task {
                            let raw = await bridge.discoverRemoteActions(machineId: machine.machineId)
                            let descriptors = raw.compactMap { RemoteActionDescriptor(from: $0) }
                            if !descriptors.isEmpty {
                                remoteActionsByMachine[machine.machineId] = descriptors
                                RemoteActionDescriptor.saveToCache(machineId: machine.machineId, actions: descriptors, cache: cache)
                            }
                        }
                    } : nil,
                    remoteActionsByMachine: quickActionsEnabled ? remoteActionsByMachine : [:],
                    onExecuteAction: quickActionsEnabled ? { machine, action, params in
                        await bridge.executeRemoteAction(machineId: machine.machineId, actionId: action.id, params: params)
                    } : nil,
                    invitesSection: invitesSection,
                    // A picker lists sessions to choose from; invites aren't choices.
                    inviteManager: onPickUnifiedSession == nil ? inviteManager : nil,
                    emptyStateOverride: emptyStateOverride,
                    onListedSessionsChanged: onListedSessionsChanged,
                    onActiveTagFilterChanged: presentation == .full ? { [model] tag in
                        model.activeTagFilter = tag
                    } : nil,
                    onPickedSessionsChanged: onPickedSessionsChanged,
                    olderChats: seen ? olderChatsRow : nil,
                    remoteSearch: seen ? remoteSearchState : nil,
                    presentation: presentation,
                    // Read through `actions` when a menu opens, so the host's newest item is the one drawn.
                    rowMenuAction: { [actions] session in actions.rowMenuAction?(session) },
                    visibility: visibility,
                    sessionsPanelTitle: sessionsPanelTitle,
                    followsContainerTopCorners: !reservesTopBarSpace && !showsTitleLozenge,
                    searchText: $searchText,
                    renamingSession: $renamingSession,
                    renameText: $renameText
                )
            }
        }
        }
        }
        .equatable()
        .onChange(of: seen) { _, isNowSeen in
            if isNowSeen { visibility.flushParkedRows() }
        }
        .onChange(of: searchText) { _, newValue in
            model.updateRemoteSearch(query: newValue)
        }
        .background {
            if covered && CoveredListCatchUp.enabled {
                CoveredListWatcher(model: model, sessionStore: bridge.sessionList, catchUp: coveredCatchUp)
            }
        }
    }

    private func sessionInfoNotice(_ note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(note, systemImage: "info.circle.fill")
                .font(.ripul(.subheadline))
            Spacer(minLength: 0)
            Button("Dismiss") { model.infoNotice = nil }
                .font(.ripul(.subheadline))
                .uiKitIdentifier("RipulSessions.info.dismiss")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .uiKitIdentifier("RipulSessions.info.notice")
    }

    private func sessionErrorNotice(_ error: String) -> some View {
        let subject = model.openSessionErrorSubject?.matching(error)
        let diagnosis = ConnectionDiagnosis.classify(rawError: error, phase: nil, action: subject?.action)
        return VStack(alignment: .leading, spacing: 8) {
            Label(diagnosis.summary, systemImage: "exclamationmark.triangle.fill")
                .font(.ripul(.subheadline, weight: .semibold))
            if let hint = diagnosis.hint {
                Text(hint)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            HStack {
                Button("Details") {
                    errorSubject = subject
                    errorDetails = error
                }
                    .uiKitIdentifier("RipulSessions.error.details")
                Spacer()
                Button("Dismiss") {
                    if model.openSessionError != nil { model.openSessionError = nil }
                    else { model.connectError = nil }
                }
                .uiKitIdentifier("RipulSessions.error.dismiss")
            }
            .font(.ripul(.subheadline))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .uiKitIdentifier("RipulSessions.error.notice")
    }
}

/// Observes the injected choose-mode object (an optional on the parent view, so
/// it can't be an @ObservedObject there) and renders the banner while active.
/// Mirrors the native SessionListScreen's chooseModeBanner.
private struct ChooseModeBannerHost: View {
    @ObservedObject var chooseMode: RipulChooseMode

    var body: some View {
        if chooseMode.active {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                Text("Select a session to work in \u{201C}\(chooseMode.appName ?? "the app")\u{201D}")
                    .font(.ripul(.subheadline, weight: .semibold))
                    .lineLimit(2)
                Spacer()
                Button("Cancel") { chooseMode.cancel() }
                    .font(.ripul(.subheadline, weight: .semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Color.accentColor)
            .foregroundStyle(.ripul(.onAccent))
        }
    }
}

/// The session list's callbacks, held by reference.
///
/// A closure built in a parent's body is a new value on every render, so a
/// list that took its callbacks directly compared unequal on every parent
/// render and re-ran its whole body — for the agent screen, on every
/// list/chat flip, rebuilding the 206-row `GlassSessionsList` mid-slide. A
/// host that owns one of these (e.g. in `@State`) and calls `update` in its
/// body gives the list the latest callbacks while its identity stays stable.
/// An item a host adds to a row's menu, after the list's own: a project's Take Out of <project> (Peter, 25 November
/// 2026: "How do we remove a chat from a project?").
public struct RipulRowMenuAction {
    public let title: String
    public let systemImage: String
    public let destructive: Bool
    public let run: @MainActor () -> Void

    public init(title: String, systemImage: String, destructive: Bool = false, run: @escaping @MainActor () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.destructive = destructive
        self.run = run
    }
}

@MainActor
public final class RipulSessionsViewActions {
    public internal(set) var onSelectSession: @MainActor (ChatSession) async -> Void = { _ in }
    public internal(set) var onDismiss: () -> Void = {}
    public internal(set) var invitesSection: ((InvitesSectionActions) -> AnyView)?
    public internal(set) var emptyStateOverride: (() -> AnyView)?
    public internal(set) var onListedSessionsChanged: (([RipulListedSession]) -> Void)?
    public internal(set) var onPickUnifiedSession: ((UnifiedSession) -> Void)?
    /// The rows ticked in `RipulSessionsPresentation.picking`, each time they change.
    public internal(set) var onPickedSessionsChanged: (([UnifiedSession]) -> Void)?
    /// One more item for a row's menu, after the list's own (a project's Take Out), or nil for none on that row.
    public internal(set) var rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)?

    /// The host's "new chat" action, refilled on each render of the screen.
    /// The list reaches it through `NewChatAction`, which compares by this
    /// object and so does not change when the action's closure does.
    var onNewChat: ((String?) -> Void)?

    public init() {}

    public func update(
        onSelectSession: @escaping @MainActor (ChatSession) async -> Void,
        onDismiss: @escaping () -> Void = {},
        invitesSection: ((InvitesSectionActions) -> AnyView)? = nil,
        emptyStateOverride: (() -> AnyView)? = nil,
        onListedSessionsChanged: (([RipulListedSession]) -> Void)? = nil,
        onPickUnifiedSession: ((UnifiedSession) -> Void)? = nil,
        onPickedSessionsChanged: (([UnifiedSession]) -> Void)? = nil,
        rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)? = nil
    ) {
        self.rowMenuAction = rowMenuAction
        self.onSelectSession = onSelectSession
        self.onDismiss = onDismiss
        self.invitesSection = invitesSection
        self.emptyStateOverride = emptyStateOverride
        self.onListedSessionsChanged = onListedSessionsChanged
        self.onPickUnifiedSession = onPickUnifiedSession
        self.onPickedSessionsChanged = onPickedSessionsChanged
    }
}

@available(iOS 26.0, macOS 26.0, *)
extension RipulSessionsView: Equatable {
    /// Everything the body renders from its inputs, by value or identity.
    /// Callbacks are excluded: they live behind `actions`, whose identity is
    /// compared. Model, environment and state changes invalidate the body
    /// through their own tracking, independent of this.
    nonisolated public static func == (lhs: Self, rhs: Self) -> Bool {
        // SwiftUI may compare off the main thread (an asynchronous output update of the list's
        // hosting view): `assumeIsolated` then trapped, a crash on the 15 during back swipes
        // (17 November 2026). Unequal there, so the body runs again on the main thread.
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            lhs.actions === rhs.actions
                && lhs.bridge === rhs.bridge
                && lhs.modelRef === rhs.modelRef
                && (lhs.cache as AnyObject) === (rhs.cache as AnyObject)
                && lhs.suppliedCallbacks == rhs.suppliedCallbacks
                && lhs.allowRipulAgents == rhs.allowRipulAgents
                && lhs.inviteManager === rhs.inviteManager
                && lhs.chooseMode === rhs.chooseMode
                && lhs.showsTitleLozenge == rhs.showsTitleLozenge
                && (lhs.showingSidebar == nil) == (rhs.showingSidebar == nil)
                && lhs.quickActionsEnabled == rhs.quickActionsEnabled
                && lhs.showsMachinesPanel == rhs.showsMachinesPanel
                && lhs.reservesTopBarSpace == rhs.reservesTopBarSpace
                && lhs.sessionsPanelTitle == rhs.sessionsPanelTitle
                && lhs.highlightsActiveSession == rhs.highlightsActiveSession
                && lhs.presentation == rhs.presentation
        }
    }
}

/// Whether the list's screen is shown, and the revision it last rendered while
/// shown. Held by reference so `GlassSessionsList` reads `isSeen` without an
/// `@Environment(\.screenIsShown)` subscription that would bypass
/// `ListWhileHidden.equatable()` on every tab switch.
@MainActor
public final class SessionListVisibility {
    @MainActor
    @Observable
    public final class SeenGate {
        public var isSeen = true
        public init() {}
    }

    @MainActor
    @Observable
    final class ParkedRowGate {
        var revision = 0
    }

    /// Lightweight `@Observable` gate mirroring `isSeen`, so live background
    /// watchers inside `ListWhileHidden` (such as `AgentsCmsLiveWatcher`) turn
    /// off immediately when the list is hidden even though `ListWhileHidden.==`
    /// skips re-evaluating its body.
    public let seenGate = SeenGate()
    public var isSeen = true {
        didSet {
            if seenGate.isSeen != isSeen { seenGate.isSeen = isSeen }
        }
    }
    public var sessionsRevision = 0
    public var renderedRevision: Int?
    private var rowGates: [String: ParkedRowGate] = [:]
    private var parkedRowIds: Set<String> = []

    public init() {}

    /// Updates `isSeen`, waking any parked row leaves when transitioning back to seen.
    public func setSeen(_ seen: Bool) {
        isSeen = seen
        if seen { flushParkedRows() }
    }

    /// Wakes only the row leaves whose live cell observations were parked while hidden.
    public func flushParkedRows() {
        guard isSeen, !parkedRowIds.isEmpty else { return }
        let ids = parkedRowIds
        parkedRowIds.removeAll(keepingCapacity: true)
        for id in ids {
            rowGates[id]?.revision &+= 1
        }
    }

    /// True when a row or leaf should subscribe to live per-chat cells.
    /// While `!isSeen`, parks observation on a lightweight per-row gate so
    /// live agent activity does zero work while hidden and only dirty rows
    /// re-evaluate on uncover.
    public func observesLiveCells(for rowId: String) -> Bool {
        if isSeen {
            parkedRowIds.remove(rowId)
            return true
        }
        let gate: ParkedRowGate
        if let existing = rowGates[rowId] {
            gate = existing
        } else {
            let created = ParkedRowGate()
            rowGates[rowId] = created
            gate = created
        }
        parkedRowIds.insert(rowId)
        _ = gate.revision
        return false
    }

    var parkedRowCountForTesting: Int { parkedRowIds.count }
}

/// A session list nobody can see (a tab behind another, a chat over it) is
/// not drawn again with the screens around it. Whatever redrew them (a Mac's
/// details, a question, the chat screen behind Home) rebuilt every row of the
/// hidden Agents list: 528 row redraws in 30 s while Peter scrolled Home's
/// three rows on his Duo (5 November 2026). It is drawn again when it is
/// shown (if anything changed while it was hidden), or when a chat joins or
/// leaves, since it names its chats to the host.
private struct ListWhileHidden<Content: View>: View, Equatable {
    let isShown: Bool
    /// Held as last drawn until a slide ends (`CoveredListCatchUp.freezesDuringSlides`).
    var frozen = false
    let chatCount: Int
    let revision: Int
    let visibility: SessionListVisibility
    @ViewBuilder let content: () -> Content

    var body: some View {
        if frozen {
            // Drawn only as the view first appears; the revision drawn stays as it was.
        } else if isShown {
            visibility.renderedRevision = revision
        } else {
            visibility.renderedRevision = nil
        }
        return content()
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        // Off the main thread: unequal, as `RipulSessionsView.==` (17 November 2026).
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            if rhs.frozen { return true }
            if !rhs.isShown {
                return lhs.chatCount == rhs.chatCount
            }
            return rhs.visibility.renderedRevision == rhs.revision && lhs.chatCount == rhs.chatCount
        }
    }
}

/// While a chat covers the session list, the list follows only chats joining or leaving
/// (`RipulSessionsView.chats`), and takes everything else when it is shown again. Shown again
/// means the first frames of a back swipe: on the 15 Pro Max its biggest hitches were
/// 60-100 ms of the main thread rebuilding `GlassSessionsList` and its families there
/// (17 November 2026). With this on, the covered list is drawn as if seen once things have
/// changed and the screen has been still for a moment (no finger, scroll or slide), at most
/// every few seconds, so the swipe finds it current. `ripul://perf?sessionList.catchUp=on`
/// (or `off`), from the next launch.
@MainActor
@Observable
public final class CoveredListCatchUp {
    public static let key = "ripul.sessionList.catchUpCovered"
    /// Read once, at launch.
    static let enabled = UserDefaults.standard.bool(forKey: key)

    /// How long after the first change a catch-up comes, if the screen is still then. Later
    /// changes don't push it back: while agents work, changes come every second or two.
    static let quiet: TimeInterval = 1.5
    /// The least time between two catch-ups.
    static let spacing: TimeInterval = 3

    /// A seen list keeps what it last drew while a slide or scroll is in flight, and catches
    /// up once it ends (`ChatSlideProbe.afterSlide`). `ripul://perf?sessionList.freeze=on` (or
    /// `off`), from the next launch.
    public static let freezeKey = "ripul.sessionList.freezeDuringSlides"
    /// Read once, at launch.
    static let freezesDuringSlides = UserDefaults.standard.bool(forKey: freezeKey)

    /// Moved to ask the list for a render as if seen; the list reads it, so it is drawn.
    private(set) var generation = 0
    @ObservationIgnored private var takenGeneration = 0
    @ObservationIgnored private var pending: DispatchWorkItem?
    @ObservationIgnored private var lastCatchUp: CFTimeInterval = 0

    /// Whether this render was asked for as a catch-up. Read from the list's body.
    func takeRequest() -> Bool {
        let asked = generation != takenGeneration
        takenGeneration = generation
        return asked
    }

    /// The list was held as last drawn during a slide: draw it again once the slide ends.
    func thawAfterSlide() {
        ChatSlideProbe.afterSlide("sessionList.thaw.\(ObjectIdentifier(self).hashValue)") { [weak self] in
            MainThreadSampler.count("list.thaw")
            self?.generation &+= 1
        }
    }

    /// Something the list shows changed while it is covered.
    func inputsChanged() {
        guard pending == nil else { return }
        schedule(after: Self.quiet)
    }

    private func schedule(after delay: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.fire() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func fire() {
        pending = nil
        // Not under a finger, a scroll or a slide: wait for them to end.
        if ChatSlideProbe.isHolding { schedule(after: 0.5); return }
        let sinceLast = CACurrentMediaTime() - lastCatchUp
        if sinceLast < Self.spacing { schedule(after: Self.spacing - sinceLast); return }
        lastCatchUp = CACurrentMediaTime()
        MainThreadSampler.count("list.coveredCatchUp")
        generation &+= 1
    }
}

/// Watches, while a chat covers the list, what the list would show: a leaf of its own, so a
/// change wakes only this and not the list.
private struct CoveredListWatcher: View {
    let model: RipulSessionListModel
    let sessionStore: SessionListStore
    let catchUp: CoveredListCatchUp

    private struct Inputs: Equatable {
        var chats: Int
        var sessions: Int
        var recency: Int
        var workingOrAsking: Int
        var pinned: Int
        var questions: Int
    }

    var body: some View {
        let inputs = Inputs(
            chats: model.unifiedSessions.count,
            sessions: model.unifiedSessionsRevision,
            recency: sessionStore.recencyRevision,
            workingOrAsking: sessionStore.workingOrAskingRevision,
            pinned: sessionStore.pinnedChatKeys.count,
            questions: PendingQuestionStore.shared.questionsRevision
        )
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: inputs) { _, _ in catchUp.inputsChanged() }
    }
}
