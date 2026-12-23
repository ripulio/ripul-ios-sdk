import Combine
import SwiftUI

/// CMS-backed Agents List hosting the `agents` page of `ripul-app` (`cms_je7w1zilnjfk`).
/// Preserves full parity with `GlassSessionsList` (virtualized `List` cell reuse,
/// Core Animation family open/close via `RowDrawer`, 2×2 aligned header toolbar,
/// multi-select + batch bar, swipe actions, dynamic submenus, drag-to-group/tag,
/// covered-list freeze, Siri top-100 sync, and prewarm on show).
@available(iOS 26.0, macOS 26.0, *)
struct RipulCmsAgentsView: View {
    let bridge: AgentBridge
    let model: RipulSessionListModel
    let cache: RipulSessionCache
    let sessions: [UnifiedSession]
    let lastActiveBySessionId: [String: Date]
    let machineIcons: [String: String]
    let selectedSessionId: String?
    let olderChats: OlderChatsRow?
    let remoteSearch: RemoteSearchState?
    let inviteManager: RipulInviteManager?
    let invitesSection: ((InvitesSectionActions) -> AnyView)?
    let emptyStateOverride: (() -> AnyView)?
    let showsMachinesPanel: Bool
    let sessionsPanelTitle: String
    let followsContainerTopCorners: Bool
    let visibility: SessionListVisibility
    let callbacks: SessionsListCallbacks
    let onOpenUnifiedSession: (UnifiedSession) -> Void
    let onDismissSheet: (() -> Void)?
    let onRefresh: (() async -> Void)?
    let onListedSessionsChanged: (([RipulListedSession]) -> Void)?
    let onActiveTagFilterChanged: ((String?) -> Void)?
    let rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)?
    @Binding var searchText: String
    let sessionsRevision: Int
    let isSeen: Bool

    @Environment(\.ripulWindowContext) private var workspace
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.cloudSessionFeaturesEnabled) private var cloudFeatures
    @Environment(\.ripulScreenHelp) private var screenHelp
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var cmsConfig = RipulFirstPartyCms.shared
    @StateObject private var adapter: RipulAgentsListCmsAdapter

    init(
        bridge: AgentBridge,
        model: RipulSessionListModel,
        cache: RipulSessionCache,
        sessions: [UnifiedSession],
        lastActiveBySessionId: [String: Date],
        machineIcons: [String: String],
        selectedSessionId: String?,
        olderChats: OlderChatsRow?,
        remoteSearch: RemoteSearchState?,
        inviteManager: RipulInviteManager?,
        invitesSection: ((InvitesSectionActions) -> AnyView)?,
        emptyStateOverride: (() -> AnyView)?,
        showsMachinesPanel: Bool,
        sessionsPanelTitle: String,
        followsContainerTopCorners: Bool,
        visibility: SessionListVisibility,
        callbacks: SessionsListCallbacks,
        onOpenUnifiedSession: @escaping (UnifiedSession) -> Void,
        onDismissSheet: (() -> Void)?,
        onRefresh: (() async -> Void)?,
        onListedSessionsChanged: (([RipulListedSession]) -> Void)?,
        onActiveTagFilterChanged: ((String?) -> Void)?,
        rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)?,
        searchText: Binding<String>,
        sessionsRevision: Int,
        isSeen: Bool
    ) {
        self.bridge = bridge
        self.model = model
        self.cache = cache
        self.sessions = sessions
        self.lastActiveBySessionId = lastActiveBySessionId
        self.machineIcons = machineIcons
        self.selectedSessionId = selectedSessionId
        self.olderChats = olderChats
        self.remoteSearch = remoteSearch
        self.inviteManager = inviteManager
        self.invitesSection = invitesSection
        self.emptyStateOverride = emptyStateOverride
        self.showsMachinesPanel = showsMachinesPanel
        self.sessionsPanelTitle = sessionsPanelTitle
        self.followsContainerTopCorners = followsContainerTopCorners
        self.visibility = visibility
        self.callbacks = callbacks
        self.onOpenUnifiedSession = onOpenUnifiedSession
        self.onDismissSheet = onDismissSheet
        self.onRefresh = onRefresh
        self.onListedSessionsChanged = onListedSessionsChanged
        self.onActiveTagFilterChanged = onActiveTagFilterChanged
        self.rowMenuAction = rowMenuAction
        self._searchText = searchText
        self.sessionsRevision = sessionsRevision
        self.isSeen = isSeen
        _adapter = StateObject(wrappedValue: RipulAgentsListCmsAdapter(cache: cache))
    }

    private func makeSyncInputs() -> RipulAgentsListCmsAdapter.SyncInputs {
        .init(
            bridge: bridge,
            model: model,
            cache: cache,
            sessions: sessions,
            lastActiveBySessionId: lastActiveBySessionId,
            machineIcons: machineIcons,
            selectedSessionId: selectedSessionId,
            olderChats: olderChats,
            remoteSearch: remoteSearch,
            inviteManager: inviteManager,
            hasInjectedInvitesSection: invitesSection != nil,
            showsMachinesPanel: showsMachinesPanel,
            cloudFeatures: cloudFeatures,
            sessionsPanelTitle: sessionsPanelTitle,
            supportsMultipleWindows: supportsMultipleWindows,
            hasOpenWindow: workspace?.openWindow != nil,
            rowMenuAction: rowMenuAction,
            hasResolvedMachines: model.hasSuccessfulMachinesResponse,
            isLoadingRemoteSessions: model.isLoadingRemoteSessions,
            isSeen: isSeen,
            visibility: visibility,
            sessionsRevision: sessionsRevision
        )
    }

    private func makeCallbacks() -> RipulAgentsListCmsAdapter.Callbacks {
        .init(
            onOpenUnifiedSession: onOpenUnifiedSession,
            onFocusTab: callbacks.onFocusSession,
            onOpenWindow: workspace?.openWindow,
            onRefresh: onRefresh,
            onListedSessionsChanged: onListedSessionsChanged,
            onActiveTagFilterChanged: onActiveTagFilterChanged,
            onUpdateSearchText: { next in
                if searchText != next { searchText = next }
            }
        )
    }

    private var hostSlots: [String: @MainActor ([String: CmsJSON]) -> AnyView] {
        var slots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:]
        slots["agents.teamInvites"] = { _ in
            let actions = InvitesSectionActions(
                openChat: { callbacks.onFocusSession($0) },
                dismissList: { onDismissSheet?() }
            )
            if let invitesSection {
                return invitesSection(actions)
            } else if let inviteManager {
                #if os(iOS)
                return AnyView(RipulInvitesPanel(bridge: bridge, actions: actions, inviteManager: inviteManager, includesChatInvites: false))
                #else
                return AnyView(EmptyView())
                #endif
            }
            return AnyView(EmptyView())
        }
        slots["agents.onboarding"] = { _ in
            let actions = InvitesSectionActions(
                openChat: { callbacks.onFocusSession($0) },
                dismissList: { onDismissSheet?() }
            )
            return AnyView(
                VStack(spacing: 16) {
                    if let invitesSection {
                        invitesSection(actions)
                    } else if let inviteManager {
                        #if os(iOS)
                        RipulInvitesPanel(bridge: bridge, actions: actions, inviteManager: inviteManager, includesChatInvites: true)
                        #endif
                    }
                    if let emptyStateOverride {
                        emptyStateOverride()
                            .uiKitIdentifier("GlassSessionsList.onboarding")
                    } else {
                        Text("No machines or sessions yet.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .uiKitIdentifier("GlassSessionsList.onboarding")
                    }
                }
            )
        }
        if sessionsPanelTitle == "Agents", let screenHelp {
            slots["agents.helpTip"] = { _ in screenHelp("agent") }
        }
        return slots
    }

    var body: some View {
        let _ = adapter.localMutationTick
        let _ = adapter.prepareSync(inputs: makeSyncInputs(), callbacks: makeCallbacks())
        CmsPageView(
            cmsId: RipulFirstPartyCms.ripulAppCmsId,
            pageSlug: "agents",
            clientConfig: cmsConfig.clientConfig(),
            visitorSiteKey: cmsConfig.siteKey,
            edgeSwipeEnabled: false,
            themeSource: .host,
            authReady: cmsConfig.hasAuthToken,
            hostData: adapter.hostData,
            hostDataRevision: adapter.dataRevision,
            hostActionHandler: { name, params in
                _ = adapter.handleHostAction(name, params: params)
            },
            hostSlots: hostSlots,
            onHostRefresh: {
                if let onRefresh { await onRefresh() }
                if let keys = await bridge.getGroupChatIds() {
                    adapter.setGroupChatKeys(keys)
                }
            },
            showsDesignTools: false,
            scrollPerfPath: "agents",
            managesNavigationTitle: false,
            hidesTopEdgeEffect: true,
            ignoresTopSafeArea: false,
            bundledSnapshot: cmsConfig.bundledSnapshotData,
            enableOfflineSnapshotCache: true
        )
        .environment(\.cmsPanelFollowsTopCorners, followsContainerTopCorners)
        .modifier(AdaptiveSessionRowDensity())
        .onContinuousHover { phase in
            switch phase {
            case .active: adapter.handleHoverChanged(true)
            case .ended: adapter.handleHoverChanged(false)
            }
        }
        .onDisappear { adapter.releaseSessionOrder() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { adapter.releaseSessionOrder() }
        }
        .onReceive(inviteManager?.$invites.eraseToAnyPublisher() ?? Just([]).eraseToAnyPublisher()) { invites in
            adapter.setListedInvites(invites)
        }
        .onReceive(inviteManager?.$teamInvites.map(\.count).removeDuplicates().eraseToAnyPublisher() ?? Just(0).eraseToAnyPublisher()) { count in
            adapter.setTeamInviteCount(count)
        }
        .task {
            if invitesSection == nil {
                await inviteManager?.fetchInvites()
            }
            if let keys = await bridge.getGroupChatIds() {
                adapter.setGroupChatKeys(keys)
            }
        }
        .background {
            AgentsCmsLiveWatcher(
                visibility: visibility,
                store: bridge.sessionList,
                watchedKeys: adapter.watchedVisibleKeys,
                onChange: {
                    ChatSlideProbe.afterSlide("agentsCms.live") {
                        guard visibility.isSeen && !agentsCmsListHostHiddenStatic else { return }
                        adapter.resyncNow()
                    }
                }
            )
            AgentsCmsPrewarmWatcher(visibility: visibility, bridge: bridge, sessions: sessions)
        }
        .modifier(RipulAgentsListCmsSheetsHost(adapter: adapter, sheets: adapter.sheets, bridge: bridge))
        .uiKitIdentifier("RipulCmsAgentsView")
    }
}

/// Observes live session-list revisions & visible row cells ONLY while the
/// Agents List is visible (`visibility.seenGate.isSeen == true`). Reads the live
/// `@Observable` gate on `SessionListVisibility` rather than a captured `Bool`
/// so hiding the list behind Home or an open chat (where `ListWhileHidden.==`
/// skips rebuilding `RipulCmsAgentsView.body`) still unsubscribes immediately
/// and triggers zero SwiftUI or `SessionFamilies.arrange` work.
@available(iOS 26.0, macOS 26.0, *)
private struct AgentsCmsLiveWatcher: View {
    let visibility: SessionListVisibility
    let store: SessionListStore
    let watchedKeys: [String]
    let onChange: () -> Void

    private struct Token: Equatable {
        var recency: Int
        var working: Int
        var pinned: Set<String>
        var mentions: Int
        var questions: Int
        var cellsHash: Int
    }

    var body: some View {
        let active = visibility.seenGate.isSeen && !agentsCmsListHostHidden
        let token: Token? = {
            guard active else { return nil }
            let qs = PendingQuestionStore.shared
            var hasher = Hasher()
            for key in watchedKeys {
                let cell = store.cell(key)
                hasher.combine(cell.unread)
                hasher.combine(cell.customIcon)
                hasher.combine(cell.rawPhase)
                hasher.combine(cell.latestActivity?.toolCallId)
                hasher.combine(cell.latestActivity?.toolNameForIcon)
                hasher.combine(cell.latestActivity?.displayName)
                hasher.combine(cell.latestActivity?.detail)
                hasher.combine(cell.todoState?.todos.count)
                hasher.combine(cell.todoState?.todos.filter { $0.status == "completed" }.count)
                hasher.combine(cell.dismissedTodoVersion)
                hasher.combine(cell.listViewedTodoVersion)
            }
            return Token(
                recency: store.recencyRevision,
                working: store.workingOrAskingRevision,
                pinned: store.pinnedChatKeys,
                mentions: qs.mentionActivityRevision,
                questions: { _ = qs.questions; return qs.questionsRevision }(),
                cellsHash: hasher.finalize()
            )
        }()
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: token) { old, new in
                if old != nil, new != nil {
                    onChange()
                }
            }
    }
}

/// Wakes the top 5 listed chats once the Agents List settles on screen.
private struct AgentsCmsPrewarmWatcher: View {
    let visibility: SessionListVisibility
    let bridge: AgentBridge
    let sessions: [UnifiedSession]
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let active = visibility.seenGate.isSeen && !agentsCmsListHostHidden
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: active && scenePhase == .active) {
                guard active && scenePhase == .active,
                      NativeChatPerformance.isEnabled(.prewarmListedChats) else { return }
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled, visibility.isSeen, !agentsCmsListHostHiddenStatic else { return }
                let ids = Array(sessions.prefix(8).compactMap(\.wakeChatId).prefix(5))
                bridge.prewarmSessions(ids)
            }
    }
}

@MainActor
private var agentsCmsListHostHidden: Bool {
    #if os(iOS)
    return NativeChatPerformance.isEnabled(.coveredListIdle) && RipulChatLayerState.shared.listHidden
    #else
    return false
    #endif
}

private var agentsCmsListHostHiddenStatic: Bool {
    #if os(iOS)
    return NativeChatPerformance.isEnabled(.coveredListIdle) && RipulChatLayerState.listHostHidden
    #else
    return false
    #endif
}

/// Interactive dialogs & sheets owned by `RipulAgentsListCmsAdapter`.
@available(iOS 26.0, macOS 26.0, *)
private struct RipulAgentsListCmsSheetsHost: ViewModifier {
    let adapter: RipulAgentsListCmsAdapter
    @ObservedObject var sheets: RipulAgentsListCmsSheetsModel
    let bridge: AgentBridge

    func body(content: Content) -> some View {
        let base = content
            .ripulAlert("Rename Session", isPresented: Binding(
                get: { sheets.renamingSession != nil },
                set: { if !$0 { sheets.renamingSession = nil } }
            )) {
                TextField("New name", text: $sheets.renameText)
                Button("Rename") { adapter.submitRename() }
                Button("Cancel", role: .cancel) { sheets.renamingSession = nil }
            }
            .ripulConfirmationDialog(
                sheets.archivingFamily.map { "Archive “\($0.session.title)”?" } ?? "",
                isPresented: Binding(
                    get: { sheets.archivingFamily != nil },
                    set: { if !$0 { sheets.archivingFamily = nil } }
                ),
                titleVisibility: .visible,
                presenting: sheets.archivingFamily
            ) { family in
                let count = family.started.count
                Button("Archive With the \(count) Chat\(count == 1 ? "" : "s") Under It", role: .destructive) {
                    adapter.confirmArchiveFamily()
                }
                Button("Archive This Chat Only") {
                    adapter.confirmArchiveSingle()
                }
                Button("Cancel", role: .cancel) {}
            } message: { family in
                let count = family.started.count
                Text("\(count) chat\(count == 1 ? " is" : "s are") under it in the list."
                     + (family.working == 0 ? "" : " \(family.working) of them \(family.working == 1 ? "is" : "are") working."))
            }
            .ripulConfirmationDialog("Archive \(adapter.selectedSessionIds.count) sessions?", isPresented: $sheets.showBatchArchiveConfirm, titleVisibility: .visible) {
                Button("Archive \(adapter.selectedSessionIds.count) Sessions", role: .destructive) {
                    adapter.confirmBatchArchive()
                }
                Button("Cancel", role: .cancel) {}
            }
            .ripulConfirmationDialog("Delete \(adapter.selectedSessionIds.count) sessions?", isPresented: $sheets.showBatchDeleteConfirm, titleVisibility: .visible) {
                Button("Delete \(adapter.selectedSessionIds.count) Sessions", role: .destructive) {
                    adapter.confirmBatchDelete()
                }
                Button("Cancel", role: .cancel) {}
            }
            .ripulConfirmationDialog("Leave this chat?", isPresented: Binding(
                get: { sheets.leavingInvitedSession != nil },
                set: { if !$0 { sheets.leavingInvitedSession = nil } }
            ), titleVisibility: .visible) {
                Button("Leave Chat", role: .destructive) {
                    adapter.confirmLeaveInvited()
                }
                Button("Cancel", role: .cancel) { sheets.leavingInvitedSession = nil }
            } message: {
                Text("You will need a new invitation to join again.")
            }
            .ripulSheet(item: $sheets.placingSessions) { placing in
                let info = adapter.placementInfo(for: placing)
                PutUnderSheet(
                    sessions: placing.sessions,
                    candidates: info.candidates,
                    onMoveToTopLevel: info.hasNested ? {
                        adapter.completePlacement(placing, under: nil, byItself: true)
                    } : nil
                ) { parent in
                    adapter.completePlacement(placing, under: parent, byItself: false)
                }
            }
            .ripulSheet(item: $sheets.taggingSession) { session in
                SessionTagsEditor(session: session, suggestions: adapter.recentTags) { newTags in
                    adapter.completeSingleTagging(session, newTags: newTags)
                }
            }
            .ripulSheet(item: $sheets.taggingSessions) { batch in
                BatchSessionTagsEditor(sessions: batch.sessions, suggestions: adapter.recentTags) { added, removed in
                    adapter.completeBatchTagging(batch, added: added, removed: removed)
                }
            }
            .ripulSheet(item: $sheets.iconPickerSession) { session in
                SessionIconPicker(
                    sessionTitle: session.title,
                    currentIcon: bridge.sessionList.customIcon(anyOf: session.readStateKeys)
                ) { newIcon in
                    adapter.completeIconPick(session, icon: newIcon)
                }
            }
        #if DEBUG
        base.ripulAlert("Make Cold", isPresented: Binding(
            get: { sheets.makeColdResult != nil },
            set: { if !$0 { sheets.makeColdResult = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sheets.makeColdResult ?? "")
        }
        #else
        base
        #endif
    }
}
