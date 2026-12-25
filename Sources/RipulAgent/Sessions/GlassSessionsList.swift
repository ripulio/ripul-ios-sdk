import Combine
import SwiftUI
import UniformTypeIdentifiers

private struct CloudSessionFeaturesKey: EnvironmentKey {
    static let defaultValue = true
}
extension EnvironmentValues {
    var cloudSessionFeaturesEnabled: Bool {
        get { self[CloudSessionFeaturesKey.self] }
        set { self[CloudSessionFeaturesKey.self] = newValue }
    }
}

import Foundation
#if os(iOS)
import UIKit
#endif

// MARK: - Panel Stack Measurement

/// Height available to the panel stack, used to decide when the machines panel
/// must scroll its own contents instead of overflowing its band.
private struct SessionsPanelStackHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Publishes the panel stack's height, holding the last one published while
/// a chat covers the list. With the keyboard up over that chat, the strip
/// under the home indicator counts as the keyboard's, so the stack lost 34pt
/// as the keyboard rose and got it back as it fell, and each change redrew
/// the whole list: about 150ms of main thread on the simulator, at the start
/// of a swipe back that puts the keyboard away (19 October 2026). Its own
/// view, so covering and uncovering the list re-evaluates this, not the list.
private struct SessionsPanelStackHeightReader: View {
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @State private var held = HeldPanelStackHeight()

    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: SessionsPanelStackHeightKey.self,
                value: held.height(for: geo.size.height, listCanBeSeen: listCanBeSeen)
            )
        }
    }
}

private final class HeldPanelStackHeight {
    private var published: CGFloat?

    /// The measured height, unless the list is covered and has already been
    /// measured once: then what it was last laid out with.
    func height(for measured: CGFloat, listCanBeSeen: Bool) -> CGFloat {
        if listCanBeSeen || published == nil { published = measured }
        return published ?? measured
    }
}

// MARK: - Filter Button

/// Shared measured geometry for the 2x2 Sessions header controls (tag tab bar,
/// Select button, Search field, Filter button). Kept in a leaf `@Observable`
/// box so updating header dimensions never re-evaluates the session rows.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
@Observable
private final class SessionsHeaderMetrics {
    var tabBarHeight: CGFloat = 0
    var selectWidth: CGFloat = 0
    private(set) var prefersCompactSelect: Bool = false
    @ObservationIgnored private var compactLayout = SessionsTrailingCompactLayout()

    func setTabBarHeight(_ value: CGFloat) {
        guard value > 0, abs(tabBarHeight - value) >= 0.25 else { return }
        tabBarHeight = value
    }

    func setSelectWidth(_ value: CGFloat) {
        guard value > 0 else { return }
        if abs(selectWidth - value) >= 0.25 {
            selectWidth = value
        }
        if compactLayout.updateTrailingWidth(value, canCompact: true) {
            prefersCompactSelect = compactLayout.isCompact
        }
    }

    func updateTabWidths(viewportWidth: CGFloat, naturalWidth: CGFloat) {
        if compactLayout.updateTabs(viewportWidth: viewportWidth, naturalWidth: naturalWidth) {
            prefersCompactSelect = compactLayout.isCompact
        }
    }

    func resetTabWidths() {
        if compactLayout.resetTabs() {
            prefersCompactSelect = compactLayout.isCompact
        }
    }
}

/// The Sessions filter button's chrome. Beside the search field it takes the
/// field's rounded rectangle, height and material, and matches Select's width
/// so the 2x2 header controls align cleanly; in the header it is Select's glass
/// capsule, matching the header control height. Tinted while a filter is on.
private struct SessionsFilterChrome: ViewModifier {
    let besideSearch: Bool
    let active: Bool
    var minWidth: CGFloat? = nil
    var minHeight: CGFloat? = nil

    func body(content: Content) -> some View {
        if besideSearch {
            let horizontalPadding: CGFloat = (!active && (minWidth ?? .infinity) < 42) ? 4 : 10
            content
                .frame(minWidth: 22, minHeight: 22)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, minHeight != nil ? 4 : 6)
                .frame(minWidth: minWidth, minHeight: minHeight)
                .background(.ripul(.accent).opacity(active ? 0.15 : 0), in: .rect(cornerRadius: 10)) // theme-mapping: the filter's accent tint, as the theme's accent
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 10))
                .contentShape(.rect(cornerRadius: 10))
        } else if active {
            content
                .padding(.horizontal, minHeight != nil ? 12 : 8)
                .padding(.vertical, minHeight != nil ? 0 : 4)
                .frame(height: minHeight)
                .frame(maxHeight: minHeight == nil ? .infinity : nil)
                .background(.ripul(.accent).opacity(0.15), in: Capsule()) // theme-mapping: the filter's accent tint, as the theme's accent
                .contentShape(Capsule())
        } else {
            content
                .padding(.horizontal, minHeight != nil ? 12 : 8)
                .padding(.vertical, minHeight != nil ? 0 : 4)
                .frame(height: minHeight)
                .frame(maxHeight: minHeight == nil ? .infinity : nil)
                .modifier(GlassCapsuleBackground())
                .contentShape(Capsule())
        }
    }
}

/// Leaf header wrapper for Select (and optional inline Filter when no search
/// field is shown), reading `metrics.tabBarHeight` and publishing Select's
/// measured width without invalidating `GlassSessionsList`'s row tree.
@available(iOS 26.0, macOS 26.0, *)
private struct SessionsHeaderTrailingControls<FilterMenu: View>: View {
    let metrics: SessionsHeaderMetrics
    let hasTagTabs: Bool
    let showsInlineFilter: Bool
    let showsSelect: Bool
    let isSelecting: Bool
    let isSelectDisabled: Bool
    let onToggleSelect: () -> Void
    @ViewBuilder let inlineFilterMenu: (_ matchedHeight: CGFloat?) -> FilterMenu

    var body: some View {
        let matchedHeight: CGFloat? = (hasTagTabs && metrics.tabBarHeight > 0) ? metrics.tabBarHeight : nil
        HStack(spacing: 8) {
            if showsInlineFilter {
                inlineFilterMenu(matchedHeight)
            }
            if showsSelect {
                GlassSelectButton(
                    isSelecting: isSelecting,
                    height: matchedHeight,
                    iconOnly: hasTagTabs && metrics.prefersCompactSelect,
                    action: onToggleSelect
                )
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        metrics.setSelectWidth(width)
                    }
                    .uiKitIdentifier("GlassSessionsList.sessions.selectButton")
                    .opacity(isSelectDisabled ? 0 : 1)
                    .disabled(isSelectDisabled)
            }
        }
        .fixedSize()
    }
}

/// Leaf Search + Filter row aligned horizontally and vertically with the tag
/// tab bar and Select button above it.
@available(iOS 26.0, macOS 26.0, *)
private struct SessionsSearchFilterRow<FilterMenu: View>: View {
    let metrics: SessionsHeaderMetrics
    let hasTagTabs: Bool
    let alignsFilterWithSelect: Bool
    let showsFilterMenu: Bool
    @Binding var searchText: String
    @ViewBuilder let filterMenu: (_ matchedWidth: CGFloat?, _ matchedHeight: CGFloat?) -> FilterMenu

    var body: some View {
        let matchedHeight: CGFloat? = (hasTagTabs && metrics.tabBarHeight > 0) ? metrics.tabBarHeight : nil
        let matchedWidth: CGFloat? = (alignsFilterWithSelect && metrics.selectWidth > 0) ? metrics.selectWidth : nil
        HStack(spacing: 8) {
            GlassSearchField("Search agents", text: $searchText, minHeight: matchedHeight)
                .uiKitIdentifier("GlassSessionsList.sessions.searchField")
            if showsFilterMenu {
                filterMenu(matchedWidth, matchedHeight)
            }
        }
        .padding(.horizontal, 16)
    }
}

// MARK: - Shared Callbacks

public struct SessionsListCallbacks {
    var onFocusSession: (ChatSession) -> Void = { _ in }
    var onConnect: (RemoteMachine) -> Void = { _ in }
    /// Start a CLI session: (machine, providerKey, modelId). `modelId` is the
    /// catalog model to pin the chat to — nil means "this harness's default".
    var onNewCliSession: ((RemoteMachine, String, String?) -> Void)?
    /// Start a non-CLI API chat pinned to the given catalog model id
    /// (e.g. "backend-claude-fable-5"). No machine required.
    var onNewApiSession: ((RemoteMachine?, String) -> Void)?
    var onRestart: ((RemoteMachine) -> Void)?
    var onToggleMachineDisabled: ((RemoteMachine) -> Void)?

    public init(
        onFocusSession: @escaping (ChatSession) -> Void = { _ in },
        onConnect: @escaping (RemoteMachine) -> Void = { _ in },
        onNewCliSession: ((RemoteMachine, String, String?) -> Void)? = nil,
        onNewApiSession: ((RemoteMachine?, String) -> Void)? = nil,
        onRestart: ((RemoteMachine) -> Void)? = nil,
        onToggleMachineDisabled: ((RemoteMachine) -> Void)? = nil
    ) {
        self.onFocusSession = onFocusSession
        self.onConnect = onConnect
        self.onNewCliSession = onNewCliSession
        self.onNewApiSession = onNewApiSession
        self.onRestart = onRestart
        self.onToggleMachineDisabled = onToggleMachineDisabled
    }
}

// MARK: - Glass Sessions List (iOS 26+)

/// The first rows in the rendered list, including its active filters and sort.
/// Host voice controls can reuse these identities without duplicating list logic.
public struct RipulListedSession: Equatable {
    public let id: String
    public let title: String

    /// The most rows a host is told about.
    public static let limit = 100
}

/// Older Chats, the last row of the sessions list: each Mac lists only its
/// newest chats and the ones open as tabs, and this fetches the rest a page at
/// a time. Nil leaves the row out.
public struct OlderChatsRow {
    public enum State: Equatable {
        /// A tap fetches the next page.
        case more
        case loading
        /// Every reachable Mac has given all its chats.
        case end
    }
    public let state: State
    /// Why the last tap brought nothing: a Mac did not answer, or cannot list
    /// older chats yet.
    public let note: String?
    /// Fetches the next page; given the list's search text while searching.
    public let load: (_ search: String?) -> Void

    public init(state: State, note: String?, load: @escaping (_ search: String?) -> Void) {
        self.state = state
        self.note = note
        self.load = load
    }
}

/// Live cross-Mac search + filter hydration state injected by `RipulSessionsView`.
public struct RemoteSearchState: Equatable {
    public let revision: Int
    public let query: String
    public let sessions: [UnifiedSession]
    public let snippetsById: [String: String]
    public let archivedIds: Set<String>
    public let isSearching: Bool
    public let includesArchived: Bool
    public let includesMessages: Bool
    public let allKnownTags: [String]
    public let isLoadingFilterMatches: Bool
    public let onToggleArchived: (Bool) -> Void
    public let onToggleMessages: (Bool) -> Void
    public let onOpenArchived: (UnifiedSession) -> Void
    public let onFilterChanged: (_ tag: String?, _ project: String?) -> Void

    public static func == (lhs: RemoteSearchState, rhs: RemoteSearchState) -> Bool {
        lhs.revision == rhs.revision
            && lhs.query == rhs.query
            && lhs.isSearching == rhs.isSearching
            && lhs.includesArchived == rhs.includesArchived
            && lhs.includesMessages == rhs.includesMessages
            && lhs.isLoadingFilterMatches == rhs.isLoadingFilterMatches
            && lhs.allKnownTags == rhs.allKnownTags
            && lhs.archivedIds == rhs.archivedIds
            && lhs.snippetsById == rhs.snippetsById
            && lhs.sessions.map(\.id) == rhs.sessions.map(\.id)
    }

    public init(
        revision: Int,
        query: String,
        sessions: [UnifiedSession],
        snippetsById: [String: String],
        archivedIds: Set<String>,
        isSearching: Bool,
        includesArchived: Bool,
        includesMessages: Bool = false,
        allKnownTags: [String],
        isLoadingFilterMatches: Bool,
        onToggleArchived: @escaping (Bool) -> Void,
        onToggleMessages: @escaping (Bool) -> Void = { _ in },
        onOpenArchived: @escaping (UnifiedSession) -> Void,
        onFilterChanged: @escaping (_ tag: String?, _ project: String?) -> Void
    ) {
        self.revision = revision
        self.query = query
        self.sessions = sessions
        self.snippetsById = snippetsById
        self.archivedIds = archivedIds
        self.isSearching = isSearching
        self.includesArchived = includesArchived
        self.includesMessages = includesMessages
        self.allKnownTags = allKnownTags
        self.isLoadingFilterMatches = isLoadingFilterMatches
        self.onToggleArchived = onToggleArchived
        self.onToggleMessages = onToggleMessages
        self.onOpenArchived = onOpenArchived
        self.onFilterChanged = onFilterChanged
    }
}

@available(iOS 26.0, macOS 26.0, *)
public struct GlassSessionsList: View {
    @Environment(\.ripulWindowContext) private var workspace
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.cloudSessionFeaturesEnabled) private var cloudFeatures
    var bridge: AgentBridge
    /// Per-chat activity/phase/action maps, observed so the list re-sorts and
    /// updates live without re-rendering the WKWebView host.
    var sessionStore: SessionListStore
    /// Navigation + thinking-mode state on its own leaf so writes don't fire
    /// bridge.objectWillChange or re-render `GlassSessionsList.body` mid-slide.
    let navigationStore: NavigationStore
    /// Storage abstraction backing every persisted read/write (machine icons,
    /// disabled set, cached sessions) and the @AppStorage bindings below. Injected
    /// by the parent so a third-party host can namespace these keys.
    let cache: RipulSessionCache
    let machines: [RemoteMachine]
    let connectingMachineId: String?
    let callbacks: SessionsListCallbacks
    let unifiedSessions: [UnifiedSession]
    let isLoadingRemoteSessions: Bool
    /// True once a machines fetch has succeeded at least once (iOS: persisted
    /// per install). The first-run onboarding cards require this — an empty
    /// list before the first successful fetch means "offline / not loaded
    /// yet", not "new account".
    let hasResolvedMachines: Bool
    let openingUnifiedSessionId: String?
    let archivingUnifiedSessionId: String?
    let deletingUnifiedSessionId: String?
    let leavingUnifiedSessionId: String?
    let deletingFromHost: Bool
    /// Resolved last-active times keyed by UnifiedSession.id — stable
    /// across restarts, used for cold-start sort and display.
    let lastActiveBySessionId: [String: Date]
    let onOpenUnifiedSession: (UnifiedSession) -> Void
    let onArchiveUnifiedSession: (UnifiedSession) -> Void
    let onDeleteUnifiedSession: (UnifiedSession) -> Void
    let onRemoveFromRipulUnifiedSession: (UnifiedSession) -> Void
    /// Invited chats only: hide it locally (membership untouched).
    let onRemoveInvitedUnifiedSession: (UnifiedSession) -> Void
    /// Invited chats only: end membership (needs a fresh invite to rejoin).
    let onLeaveInvitedUnifiedSession: (UnifiedSession) -> Void
    let onMoveUnifiedSession: (UnifiedSession, RemoteMachine) -> Void
    let onBatchArchive: ([UnifiedSession]) -> Void
    let onBatchDelete: ([UnifiedSession]) -> Void
    /// Where the person has put chats: a chat's metadata id to the id of the
    /// chat it is kept under, or "" for by itself.
    var placements: [String: String] = [:]
    /// Keep a chat under another (the second argument), take it out to stand
    /// by itself (nil and true), or forget the choice (nil and false).
    var onPlaceSession: (UnifiedSession, UnifiedSession?, Bool) -> Void = { _, _, _ in }
    /// Batch equivalent of `onPlaceSession` so moving several selected chats
    /// updates placements atomically without intermediate reload races.
    var onPlaceSessions: (([UnifiedSession], UnifiedSession?, Bool) -> Void)? = nil
    /// Keys of the chats shared with a team on a team's Mac.
    var teamSharedKeys: Set<String> = []
    /// Nil unless the chat is on a Mac a team shares.
    var teamSharing: (UnifiedSession) -> TeamChatSharing? = { _ in nil }
    var onSetTeamShared: (UnifiedSession, Bool) -> Void = { _, _ in }
    var onDismissSheet: (() -> Void)? = nil
    var machineIcons: [String: String] = [:]
    var restartingMachineId: String? = nil
    var restartSucceededId: String? = nil
    /// The session whose chat is open alongside the list (a split layout: an
    /// iPad, a wide Catalyst window, an open Duo, the Mac) — its row renders
    /// persistently selected. Nil where the chat slides over the list (an
    /// iPhone): no row is marked, not even by a tap.
    var selectedSessionId: String? = nil
    var onRefresh: (() async -> Void)? = nil

    // MARK: - Injected slots (app-only pieces the host may supply)

    /// Whether new-Ripul-Agent tiles are allowed on machine rows. Injected by the
    /// host (was an app-side flag).
    var allowRipulAgents: Bool = false
    var showsMachinesPanel: Bool = true
    /// Quick actions (host-defined machine actions). The owner discovers them
    /// (onDiscoverActions fires on row expand) and executes them; empty/nil =
    /// no quick-action UI.
    var onDiscoverActions: ((RemoteMachine) -> Void)? = nil
    var remoteActionsByMachine: [String: [RemoteActionDescriptor]] = [:]
    var onExecuteAction: ((RemoteMachine, RemoteActionDescriptor, [String: Any]) async -> [String: Any])? = nil
    /// Optional invites panel section, rendered where the app's InviteManager UI was.
    /// Handed this list's own open/dismiss actions so accepting an invite can
    /// land the user in the joined chat.
    var invitesSection: ((InvitesSectionActions) -> AnyView)? = nil
    /// Backs the SDK's own invites panel, rendered on iOS when no
    /// `invitesSection` is injected. Nil (with no injected section) = no panel.
    var inviteManager: RipulInviteManager? = nil
    /// Optional empty-state override, rendered instead of the built-in empty text.
    var emptyStateOverride: (() -> AnyView)? = nil
    /// Optional universal-link opener (was DeepLinkHandler.shared).
    var onOpenUniversalLink: ((URL) -> Void)? = nil
    var onListedSessionsChanged: (([RipulListedSession]) -> Void)? = nil
    /// Reports the active tag filter tab (`nil` for "All") for `.full` lists.
    var onActiveTagFilterChanged: ((String?) -> Void)? = nil
    /// The ticked rows, in `RipulSessionsPresentation.picking`.
    var onPickedSessionsChanged: (([UnifiedSession]) -> Void)? = nil
    var olderChats: OlderChatsRow? = nil
    var remoteSearch: RemoteSearchState? = nil
    /// The whole list, or a few of its first rows (`RipulSessionsPresentation`).
    var presentation: RipulSessionsPresentation = .full
    /// A host's own item for a row's menu (`RipulSessionsViewActions.rowMenuAction`).
    var rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)?
    var visibility: SessionListVisibility? = nil
    /// Panel header title (empty by default; "Agents" when the Agents
    /// top bar yields its buttons to the closed Duo's portrait side rail).
    var sessionsPanelTitle: String = ""
    /// Follow display top corners when no top bar sits above the panel.
    var followsContainerTopCorners: Bool = false

    /// The tabs' host chat ids, for `attentionKeys`: rebuilt when the tabs change.
    @State private var hostIndex = SessionHostIndex()
    @Binding var searchText: String
    @Binding var renamingSession: ChatSession?
    @Binding var renameText: String

    @StoredDefault("ripulMachinesPanelExpanded") private var storedMachinesExpanded = true
    @StoredDefault("ripulDefaultMachineId") private var defaultMachineId = ""
    @StoredDefault("ripul.embeddedOnboardingDismissed") private var embeddedOnboardingDismissed = false
    @State private var machinesExpanded = true
    @State private var expandedMachineId: String? = nil
    /// Height of the panel stack, measured from its own frame. Feeds the
    /// machine panel's expansion ceiling — see `machinePanelCap`.
    @State private var panelStackHeight: CGFloat = 0
    @State private var sessionsExpanded = true
    /// The invitation row being joined, and why the last join failed.
    @State private var joiningInviteToken: String?
    @State private var inviteJoinError: String?
    /// The invite manager is not observed here (it is optional), so its
    /// invitations are mirrored in: their rows follow a new or removed one.
    @State private var listedInvites: [RipulShareInvite] = []
    @State private var isSelecting = false
    @State private var selectedSessionIds: Set<String> = []
    /// True while a session row from this list is being dragged, so the header's
    /// tag lozenges enlarge into drop targets for tagging the dragged session(s).
    @State private var isDraggingRow = false
    /// Heads of families whose started chats are all shown; see `SessionFamilies`.
    @State private var openFamilies: Set<String> = []
    @State private var heldSessionOrder: [String]?
    /// While Home's rows hold their order: the chats of its first
    /// conversations, each with every chat under it, the only chats those
    /// rows can show. Arranging every chat of the account for three rows, on
    /// every change a Mac reported, took up to 345 ms on Peter's Duo
    /// (5 November 2026). A chat started under one of them since shows when the
    /// order is next taken (the rows appearing, the app coming back, Refresh).
    @State private var heldRecentChatIds: Set<String>?
    @State private var sessionOrderRelease: Task<Void, Never>?
    @Environment(\.ripulScreenHelp) private var screenHelp
    @Environment(\.scenePhase) private var sessionListScenePhase
    private var listIsSeen: Bool { visibility?.isSeen ?? true }
    @State private var rowActions = SessionRowActionBox()
    /// Heads of families whose started chats the person has put away by tapping the head's icon.
    @State private var closedFamilies: Set<String>
    /// The same, kept for the next launch. Written once the family has finished
    /// opening or closing, not as it starts: a write to the defaults store can
    /// redraw every view reading that store, in the middle of the drawer.
    @StoredDefault("ripulClosedSessionFamilies") private var storedClosedFamilies: Set<String> = []
    #if os(iOS)
    /// Read only by the action bars' padding: as this view's own state, each
    /// new measurement redrew every row.
    @State private var actionBarNavigationClearance = MeasuredClearance()
    #endif
    @State private var actionBarHeight: CGFloat = 0
    @State private var headerMetrics = SessionsHeaderMetrics()
    // NOTE: the optimistic active-row override now lives inside GlassRichList,
    // which owns the tap that sets it and the `activeToken` change that clears
    // it. Keeping a copy here would have meant two sources for one highlight.
    @State private var selectedProjectFilter: String? = nil
    @State private var selectedTagFilter: String? = nil
    @State private var groupChatsOnly = false
    /// Every id a group chat (another person in it) may be listed under, from
    /// `bridge.getGroupChatIds()`. Kept across a failed read rather than emptied.
    @State private var groupChatKeys: Set<String> = []
    @State private var showBatchArchiveConfirm = false
    /// A chat about to be archived that has started others: the person is asked whether they go with it.
    @State private var archivingFamily: ArchivingFamily?
    @State private var showBatchDeleteConfirm = false
    @State private var leavingInvitedSession: UnifiedSession? = nil
    @State private var quickLaunchLoading: String?
    /// Bumped on QuickLaunchPreferences.didChangeNotification to force the
    /// shortcut strip to re-read the cache after a Settings edit.
    @State private var quickLaunchRevision = 0
    @State private var presentedContent: (content: String, fileName: String)? = nil
    /// Session whose tags are being edited (drives the tags editor sheet).
    @State private var taggingSession: UnifiedSession? = nil
    /// Sessions whose tags are being edited together (drives the batch tags sheet).
    @State private var taggingSessions: BatchTaggingSessions? = nil
    /// Session whose custom icon is being picked.
    @State private var iconPickerSession: UnifiedSession? = nil
    /// One or more chats the person is choosing a destination for; see `PutUnderSheet`.
    @State private var placingSessions: PlacingSessions? = nil

    private struct BatchTaggingSessions: Identifiable {
        let id = UUID()
        let sessions: [UnifiedSession]
    }

    private struct PlacingSessions: Identifiable {
        let id = UUID()
        let sessions: [UnifiedSession]
        let clearsSelection: Bool
    }
    #if DEBUG
    /// The outcome of a "Make Cold" row action, shown once (developer builds only).
    @State private var makeColdResult: String? = nil
    #endif

    public init(
        bridge: AgentBridge,
        sessionStore: SessionListStore,
        navigationStore: NavigationStore,
        cache: RipulSessionCache,
        machines: [RemoteMachine],
        connectingMachineId: String?,
        callbacks: SessionsListCallbacks,
        unifiedSessions: [UnifiedSession],
        isLoadingRemoteSessions: Bool,
        hasResolvedMachines: Bool,
        openingUnifiedSessionId: String?,
        archivingUnifiedSessionId: String?,
        deletingUnifiedSessionId: String?,
        leavingUnifiedSessionId: String?,
        deletingFromHost: Bool,
        lastActiveBySessionId: [String: Date],
        onOpenUnifiedSession: @escaping (UnifiedSession) -> Void,
        onArchiveUnifiedSession: @escaping (UnifiedSession) -> Void,
        onDeleteUnifiedSession: @escaping (UnifiedSession) -> Void,
        onRemoveFromRipulUnifiedSession: @escaping (UnifiedSession) -> Void,
        onRemoveInvitedUnifiedSession: @escaping (UnifiedSession) -> Void,
        onLeaveInvitedUnifiedSession: @escaping (UnifiedSession) -> Void,
        onMoveUnifiedSession: @escaping (UnifiedSession, RemoteMachine) -> Void,
        onBatchArchive: @escaping ([UnifiedSession]) -> Void,
        onBatchDelete: @escaping ([UnifiedSession]) -> Void,
        placements: [String: String] = [:],
        onPlaceSession: @escaping (UnifiedSession, UnifiedSession?, Bool) -> Void = { _, _, _ in },
        onPlaceSessions: (([UnifiedSession], UnifiedSession?, Bool) -> Void)? = nil,
        teamSharedKeys: Set<String> = [],
        teamSharing: @escaping (UnifiedSession) -> TeamChatSharing? = { _ in nil },
        onSetTeamShared: @escaping (UnifiedSession, Bool) -> Void = { _, _ in },
        onDismissSheet: (() -> Void)? = nil,
        machineIcons: [String: String] = [:],
        restartingMachineId: String? = nil,
        restartSucceededId: String? = nil,
        selectedSessionId: String? = nil,
        onRefresh: (() async -> Void)? = nil,
        allowRipulAgents: Bool = false,
        showsMachinesPanel: Bool = true,
        onDiscoverActions: ((RemoteMachine) -> Void)? = nil,
        remoteActionsByMachine: [String: [RemoteActionDescriptor]] = [:],
        onExecuteAction: ((RemoteMachine, RemoteActionDescriptor, [String: Any]) async -> [String: Any])? = nil,
        invitesSection: ((InvitesSectionActions) -> AnyView)? = nil,
        inviteManager: RipulInviteManager? = nil,
        emptyStateOverride: (() -> AnyView)? = nil,
        onListedSessionsChanged: (([RipulListedSession]) -> Void)? = nil,
        onActiveTagFilterChanged: ((String?) -> Void)? = nil,
        onPickedSessionsChanged: (([UnifiedSession]) -> Void)? = nil,
        onOpenUniversalLink: ((URL) -> Void)? = nil,
        olderChats: OlderChatsRow? = nil,
        remoteSearch: RemoteSearchState? = nil,
        presentation: RipulSessionsPresentation = .full,
        rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)? = nil,
        visibility: SessionListVisibility? = nil,
        sessionsPanelTitle: String = "",
        followsContainerTopCorners: Bool = false,
        searchText: Binding<String>,
        renamingSession: Binding<ChatSession?>,
        renameText: Binding<String>
    ) {
        self.presentation = presentation
        self.rowMenuAction = rowMenuAction
        self.visibility = visibility
        self.sessionsPanelTitle = sessionsPanelTitle
        self.followsContainerTopCorners = followsContainerTopCorners
        self.bridge = bridge
        self.sessionStore = sessionStore
        self.navigationStore = navigationStore
        self.cache = cache
        self.machines = machines
        self.connectingMachineId = connectingMachineId
        self.callbacks = callbacks
        self.unifiedSessions = unifiedSessions
        self.isLoadingRemoteSessions = isLoadingRemoteSessions
        self.hasResolvedMachines = hasResolvedMachines
        self.openingUnifiedSessionId = openingUnifiedSessionId
        self.archivingUnifiedSessionId = archivingUnifiedSessionId
        self.deletingUnifiedSessionId = deletingUnifiedSessionId
        self.leavingUnifiedSessionId = leavingUnifiedSessionId
        self.deletingFromHost = deletingFromHost
        self.lastActiveBySessionId = lastActiveBySessionId
        self.onOpenUnifiedSession = onOpenUnifiedSession
        self.onArchiveUnifiedSession = onArchiveUnifiedSession
        self.onDeleteUnifiedSession = onDeleteUnifiedSession
        self.onRemoveFromRipulUnifiedSession = onRemoveFromRipulUnifiedSession
        self.onRemoveInvitedUnifiedSession = onRemoveInvitedUnifiedSession
        self.onLeaveInvitedUnifiedSession = onLeaveInvitedUnifiedSession
        self.onMoveUnifiedSession = onMoveUnifiedSession
        self.onBatchArchive = onBatchArchive
        self.onBatchDelete = onBatchDelete
        self.placements = placements
        self.onPlaceSession = onPlaceSession
        self.onPlaceSessions = onPlaceSessions
        self.teamSharedKeys = teamSharedKeys
        self.teamSharing = teamSharing
        self.onSetTeamShared = onSetTeamShared
        self.onDismissSheet = onDismissSheet
        self.machineIcons = machineIcons
        self.restartingMachineId = restartingMachineId
        self.restartSucceededId = restartSucceededId
        self.selectedSessionId = selectedSessionId
        self.onRefresh = onRefresh
        self.allowRipulAgents = allowRipulAgents
        self.showsMachinesPanel = showsMachinesPanel
        self.onDiscoverActions = onDiscoverActions
        self.remoteActionsByMachine = remoteActionsByMachine
        self.onExecuteAction = onExecuteAction
        self.invitesSection = invitesSection
        self.inviteManager = inviteManager
        self.emptyStateOverride = emptyStateOverride
        self.onOpenUniversalLink = onOpenUniversalLink
        self._searchText = searchText
        self._renamingSession = renamingSession
        self._renameText = renameText
        self.onListedSessionsChanged = onListedSessionsChanged
        self.onActiveTagFilterChanged = onActiveTagFilterChanged
        self.onPickedSessionsChanged = onPickedSessionsChanged
        self.olderChats = olderChats
        self.remoteSearch = remoteSearch
        // Bind the @AppStorage stores to the injected cache so persisted keys
        // live in the host-chosen suite. Defaults + key strings preserved.
        _storedMachinesExpanded = StoredDefault(wrappedValue: true, "ripulMachinesPanelExpanded", store: cache.userDefaults)
        _defaultMachineId = StoredDefault(wrappedValue: "", "ripulDefaultMachineId", store: cache.userDefaults)
        _embeddedOnboardingDismissed = StoredDefault(wrappedValue: false, "ripul.embeddedOnboardingDismissed", store: cache.userDefaults)
        _storedClosedFamilies = StoredDefault(wrappedValue: [], "ripulClosedSessionFamilies", store: cache.userDefaults)
        _closedFamilies = State(initialValue: _storedClosedFamilies.wrappedValue)
    }

    private func machineExpandedBinding(for machine: RemoteMachine) -> Binding<Bool> {
        Binding(
            get: { expandedMachineId == machine.machineId },
            set: { newValue in expandedMachineId = newValue ? machine.machineId : nil }
        )
    }

    /// Machines this panel should show: chat hosts. A browser host (Chrome +
    /// extension) is a legitimate machine in the registry, but it only serves
    /// tab mirrors — it can't run CLI sessions, so a row here would promise
    /// pairing and host actions it can't deliver. It appears where its
    /// capability lives instead (the Remote Tabs machine picker and the
    /// sidebar's per-machine sections).
    ///
    /// Display order is default-starred first, then alphabetical: the server
    /// sends most-recently-active, which reshuffled the list under the user's
    /// finger every time a machine checked in. `defaultMachineId` is an
    /// @AppStorage, so setting/clearing the star re-sorts reactively.
    private var chatHostMachines: [RemoteMachine] {
        machines
            .filter { $0.can("cli") }
            .sorted { a, b in
                let aDefault = a.machineId == defaultMachineId
                let bDefault = b.machineId == defaultMachineId
                if aDefault != bDefault { return aDefault }
                return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            }
    }

    private var machineNamesSummary: String {
        chatHostMachines.map(\.displayName).joined(separator: ", ")
    }

    /// The machine used for quick-launch buttons on the collapsed panel header.
    private var quickLaunchMachine: RemoteMachine? {
        chatHostMachines.first { $0.machineId == defaultMachineId && $0.isOnline && !$0.isDisabled(cache: cache) }
            ?? chatHostMachines.first { $0.isOnline && !$0.isDisabled(cache: cache) }
    }

    /// How tall an expanded machine body may grow before it has to scroll
    /// itself, when the machine row IS the panel.
    ///
    /// The panel stack in `body` has no scroll container of its own: Sessions
    /// gets away with a greedy `List` and Folders caps its own scroller, but an
    /// expanded machine body is ~600-700pt of inflexible tiles. When the stack
    /// can't fit it, the VStack draws it at full height CENTERED on its
    /// allotted band — which is how the panel ends up bleeding upward under the
    /// top safe area. Handing the row a ceiling makes it scroll instead.
    ///
    /// Expressed as a share of the stack rather than "everything minus a
    /// reserve": the body grows on its own after it opens (remote actions and
    /// the host's Claude-account row both arrive async), so an arithmetic
    /// reserve is a guess that goes stale. Half the stack leaves room for the
    /// row's own header plus the Sessions header on any screen size. Nil
    /// until measured, which means "no ceiling" — the row
    /// still bounds itself by its own natural height.
    /// The height of the window the list is in, where the platform can say.
    private static func windowHeight() -> CGFloat? {
        #if canImport(UIKit)
        guard Thread.isMainThread else { return nil }
        return MainActor.assumeIsolated { RipulChrome.appWindow()?.bounds.height }
        #else
        return nil
        #endif
    }

    private var machinePanelCap: CGFloat? {
        guard panelStackHeight > 0 else { return nil }
        return max(260, panelStackHeight * 0.5)
    }

    /// The same ceiling for a row inside the multi-machine panel, which also
    /// has to leave room for the panel's own header and the other machines'
    /// collapsed rows.
    private var machineRowCap: CGFloat? {
        guard let cap = machinePanelCap else { return nil }
        return max(220, cap - 44 - CGFloat(max(0, chatHostMachines.count - 1)) * 64)
    }

    @ViewBuilder
    private var machinesPanelSection: some View {
        // One machine needs no list around it. The "Machines" wrapper would be
        // a disclosure whose subtitle is that machine's name, containing a
        // second disclosure for the same machine — two chevrons and the name
        // twice to reach one row. Promote the row to be the panel instead; the
        // header disappears, and the machine's own disclosure still reaches
        // restart / set-default / set-icon.
        if chatHostMachines.count == 1, let machine = chatHostMachines.first {
            machineRow(for: machine, alwaysShowQuickLaunch: true, maxExpandedHeight: machinePanelCap)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .modifier(GlassPanelBackground())
                .uiKitIdentifier("GlassSessionsList.machines.soloPanel")
                .contentShape(Rectangle())
                .onTapGesture {
                    #if os(iOS)
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    #endif
                }
        } else {
            GlassSectionPanel(
                title: "Machines",
                subtitle: machineNamesSummary,
                isExpanded: $machinesExpanded,
                compactSubtitle: { machineIconsSummary },
                collapsedAccessory: { machinesPanelTrailing }
            ) {
                ForEach(chatHostMachines) { machine in
                    if machine.id != chatHostMachines.first?.id {
                        Divider().padding(.horizontal, 16)
                    }
                    machineRow(for: machine, maxExpandedHeight: machineRowCap)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                }
            }
            .uiKitIdentifier("GlassSessionsList.machines.panel")
            .contentShape(Rectangle())
            .onTapGesture {
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                #endif
            }
        }
    }

    /// A long roster can scroll horizontally without wrapping the closed
    /// header or squeezing its title and New Chat button off screen.
    private var machineIconsSummary: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chatHostMachines) { machine in
                    Image(systemName: machine.icon(cache: cache) ?? machine.defaultIconName)
                        .font(.ripulIcon(size: 16))
                        .foregroundStyle(.ripul(accentOr: .info))
                        .frame(width: 20, height: 20)
                        .opacity(machine.isOnline && !machine.isDisabled(cache: cache) ? 1 : 0.5)
                        .accessibilityLabel(machine.displayName)
                        .help(machine.displayName)
                }
            }
        }
        .frame(idealWidth: CGFloat(max(0, chatHostMachines.count * 26 - 6)), maxHeight: 20)
        .uiKitIdentifier("GlassSessionsList.machines.icons")
    }

    @ViewBuilder
    private func machineRow(
        for machine: RemoteMachine,
        alwaysShowQuickLaunch: Bool = false,
        maxExpandedHeight: CGFloat? = nil
    ) -> some View {
        MachineRowExpandable(
            machine: machine,
            activeSessions: tabs.filter { $0.remoteMachineName == machine.displayName },
            isConnecting: connectingMachineId == machine.machineId,
            isExpanded: machineExpandedBinding(for: machine),
            onConnect: { callbacks.onConnect(machine) },
            onFocusSession: { session in callbacks.onFocusSession(session) },
            onNewCliSession: callbacks.onNewCliSession,
            onNewApiSession: callbacks.onNewApiSession,
            quickLaunchTargets: quickLaunchTargets,
            quickLaunchAllTargets: offerableQuickLaunchTargets,
            quickLaunchCache: cache,
            quickLaunchShowCircles: quickLaunchShowCircles,
            alwaysShowQuickLaunch: alwaysShowQuickLaunch,
            onRestart: callbacks.onRestart,
            onToggleDisabled: callbacks.onToggleMachineDisabled,
            isRestarting: restartingMachineId == machine.machineId,
            isRestartSucceeded: restartSucceededId == machine.machineId,
            maxExpandedHeight: maxExpandedHeight,
            allowRipulAgents: allowRipulAgents,
            machineIcon: machine.icon(cache: cache),
            isMachineDisabled: machine.isDisabled(cache: cache),
            defaultMachineId: defaultMachineId,
            onSetDefault: { self.defaultMachineId = $0 },
            onSetIcon: { RemoteMachine.setIcon($0, for: machine.machineId, cache: cache) },
            onDiscoverActions: onDiscoverActions,
            remoteActions: remoteActionsByMachine[machine.machineId] ?? [],
            onExecuteAction: onExecuteAction.map { exec in
                { action, params in await exec(machine, action, params) }
            },
            hostAuthBridge: bridge
        )
    }

    @ViewBuilder
    private func sessionsPanelSection(families: SessionFamilies) -> some View {
        let sessions = families.visible
        return sessionsPanel(sessions: sessions, families: families)
    }

    private func sessionsPanel(sessions: [UnifiedSession], families: SessionFamilies) -> some View {
        var rows = families.rowsWithFolds(sessions)
        if let searchMessages = searchMessagesListRow() { rows.append(searchMessages) }
        else if let older = olderChatsListRow(listing: sessions) { rows.append(older) }
        // What the row closure needs of the rows, not the rows: SwiftUI compares
        // what the closure holds once a row on every update of the list, and
        // the rows are a new array each time, compared chat by chat.
        let nothingListed = sessions.isEmpty
        // Two identities per row: the unified row's own id and its live web
        // tab's. Collapsing them to one would stop highlighting every row that
        // opened via a tab. Nil with no chat beside the list: see `selectedSessionId`.
        let isActive: ((UnifiedSession) -> Bool)? = selectedSessionId.map { activeId in
            { session in session.ripulSession?.id == activeId || session.id == activeId }
        }
        return GlassSectionPanel(
            title: sessionsPanelTitle,
            isExpanded: $sessionsExpanded,
            // The sessions list IS this screen. Collapsing it left a header
            // over empty space, which is a control that only ever costs you
            // something.
            collapsible: false,
            followsContainerTopCorners: followsContainerTopCorners,
            followsContainerBottomCorners: true,
            headerBottomPadding: showsSearchField ? (topQuickFilterTags.isEmpty ? 8 : 6) : 10,
            titleAccessory: {
                let isDragTagMode = cloudFeatures && !isPicking && isDraggingRow
                let isApplyingTagToSelection = cloudFeatures && hasBatchSelection && !isDragTagMode
                let commonSelectedTags: Set<String> = isApplyingTagToSelection
                    ? Set(BatchSessionTagsEditor.commonUserTags(in: selectedSessions).map { $0.lowercased() })
                    : []
                // Wrap in an HStack so GlassSectionPanel's `.frame(maxWidth: .infinity)` on
                // `titleAccessory` applies to the group as one view instead of expanding
                // `screenHelp` to share half the row width with `SessionsHeaderLozenges`.
                HStack(spacing: 8) {
                    // Closed Duo portrait moves the Agents title into the panel.
                    if sessionsPanelTitle == "Agents", !isDragTagMode, let screenHelp {
                        screenHelp("agent")
                    }
                    SessionsHeaderLozenges(
                        topTags: topQuickFilterTags,
                        activeTag: activeTagFilter,
                        isApplyingToSelection: isApplyingTagToSelection,
                        appliedToAllSelectedTags: commonSelectedTags,
                        isDragTargetMode: isDragTagMode,
                        onSelectTagFilter: { selectedTagFilter = $0 },
                        onApplyTag: { applyQuickTagToSelectedSessions($0) },
                        onDropToTag: { carried, tag in
                            drop(carried, onTag: tag)
                        },
                        onDragSessionEnded: {
                            if isDraggingRow { isDraggingRow = false }
                        },
                        onTabBarHeightChange: { height in
                            headerMetrics.setTabBarHeight(height)
                        },
                        onTabWidthsChange: { viewportWidth, naturalWidth in
                            headerMetrics.updateTabWidths(viewportWidth: viewportWidth, naturalWidth: naturalWidth)
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: topQuickFilterTags.isEmpty) { _, isEmpty in
                        if isEmpty { headerMetrics.resetTabWidths() }
                    }
                }
            },
            trailing: {
                // While dragging a row over a list with quick tags, let the enlarged
                // tag drop targets claim the full width of the header row.
                let hidesForDragTargets = cloudFeatures && !isPicking && isDraggingRow && !topQuickFilterTags.isEmpty
                // No search field to sit at the end of: the filter waits by
                // Select instead, at Select's height.
                if !hidesForDragTargets, (showsFilterMenu && !showsSearchField) || (cloudFeatures && !isPicking) {
                    SessionsHeaderTrailingControls(
                        metrics: headerMetrics,
                        hasTagTabs: !topQuickFilterTags.isEmpty,
                        showsInlineFilter: showsFilterMenu && !showsSearchField,
                        showsSelect: cloudFeatures && !isPicking,
                        isSelecting: isSelecting,
                        isSelectDisabled: unifiedSessions.isEmpty,
                        onToggleSelect: {
                            if isSelecting {
                                isSelecting = false
                                selectedSessionIds.removeAll()
                            } else {
                                isSelecting = true
                            }
                        },
                        inlineFilterMenu: { matchedHeight in
                            filterMenu(besideSearch: false, minHeight: matchedHeight)
                        }
                    )
                }
            }
        ) {
            VStack(spacing: 8) {
                // Everything that narrows the list on one row: the search, and
                // the filter at its end, aligned with the tag tabs and Select above.
                if showsSearchField {
                    SessionsSearchFilterRow(
                        metrics: headerMetrics,
                        hasTagTabs: !topQuickFilterTags.isEmpty,
                        alignsFilterWithSelect: cloudFeatures && !isPicking && !unifiedSessions.isEmpty,
                        showsFilterMenu: showsFilterMenu,
                        searchText: $searchText
                    ) { matchedWidth, matchedHeight in
                        filterMenu(besideSearch: true, minWidth: matchedWidth, minHeight: matchedHeight)
                    }
                    if isSearching, let remoteSearch {
                        HStack(spacing: 8) {
                            Button {
                                remoteSearch.onToggleMessages(!remoteSearch.includesMessages)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "text.magnifyingglass")
                                        .font(.ripulIcon(.caption2))
                                    Text("In messages")
                                        .font(.ripul(.caption))
                                }
                                .foregroundStyle(remoteSearch.includesMessages ? Color.accentColor : Color.ripul(.textSecondary))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(remoteSearch.includesMessages
                                              ? Color.accentColor.opacity(0.14)
                                              : Color.ripul(.textSecondary).opacity(0.12))
                                )
                            }
                            .buttonStyle(.plain)
                            .uiKitIdentifier("GlassSessionsList.sessions.includeMessagesToggle")
                            Button {
                                remoteSearch.onToggleArchived(!remoteSearch.includesArchived)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: remoteSearch.includesArchived ? "archivebox.fill" : "archivebox")
                                        .font(.ripulIcon(.caption2))
                                    Text("Archived")
                                        .font(.ripul(.caption))
                                }
                                .foregroundStyle(remoteSearch.includesArchived ? Color.accentColor : Color.ripul(.textSecondary))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(remoteSearch.includesArchived
                                              ? Color.accentColor.opacity(0.14)
                                              : Color.ripul(.textSecondary).opacity(0.12))
                                )
                            }
                            .buttonStyle(.plain)
                            .uiKitIdentifier("GlassSessionsList.sessions.includeArchivedToggle")
                            Spacer(minLength: 8)
                            if remoteSearch.isSearching {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("Searching…")
                                        .font(.ripul(.caption))
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                                .uiKitIdentifier("GlassSessionsList.sessions.searchingIndicator")
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                if let inviteJoinError {
                    Label(inviteJoinError, systemImage: "exclamationmark.triangle.fill")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.warning))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .uiKitIdentifier("GlassSessionsList.sessions.inviteJoinError")
                }

                GlassRichList(
                    items: rows,
                    emptyState: rows.isEmpty ? emptyState(visible: 0) : nil,
                    identifierPrefix: "GlassSessionsList.sessions",
                    activity: activity(for:),
                    isSelecting: isSelecting,
                    selectedIds: selectedSessionIds,
                    isActive: isActive,
                    activeToken: selectedSessionId,
                    onTap: { session in
                        #if DEBUG
                        PerfJournal.appendMeasurement(String(format: "[LISTLIVE] row tapped %.4f", CACurrentMediaTime()))
                        #endif
                        // A picker ticks a chat's row rather than opening it; a fold still opens.
                        if isPicking, invite(for: session) == nil, !Self.isFooterActionRow(session.id),
                           families.fold(ofRow: session.id) == nil {
                            toggleSelected(session)
                            return
                        }
                        if !selectedSessionIds.isEmpty { selectedSessionIds.removeAll() }
                        if session.id == Self.searchMessagesRowId { remoteSearch?.onToggleMessages(true) }
                        else if session.id == Self.olderChatsRowId { if olderChats?.state == .more { olderChats?.load(isSearching ? searchText : nil) } }
                        else if let fold = families.fold(ofRow: session.id) { toggle(fold) }
                        else if let invite = invite(for: session) { joinInvite(invite) }
                        else if isSearching, let remoteSearch, remoteSearch.archivedIds.contains(session.id) {
                            remoteSearch.onOpenArchived(session)
                        }
                        else { onOpenUnifiedSession(session) }
                    },
                    onToggleSelect: { session in
                        guard invite(for: session) == nil, !Self.isFooterActionRow(session.id),
                              families.fold(ofRow: session.id) == nil else { return }
                        toggleSelected(session)
                    },
                    onRefresh: onRefresh.map { refresh in
                        { await refresh(); await refreshGroupChats() }
                    },
                    row: { session in
                      if session.id == Self.searchMessagesRowId, let remoteSearch {
                        searchMessagesRow(remoteSearch, nothingMatched: nothingListed)
                      } else if session.id == Self.olderChatsRowId, let olderChats {
                        olderChatsRow(olderChats, nothingMatched: nothingListed, listedCount: sessions.count)
                      } else if let fold = SessionFamilies.foldDrawn(by: session) {
                        // The end of a family with more started chats than it shows.
                        SessionFamilyFoldButton(fold: fold) { families.fold(ofRow: session.id).map(toggle) }
                      } else if let invite = invite(for: session) {
                        inviteRow(invite, session: session)
                      } else {
                      sessionRow(session, families: families)
                      }
                    },
                    swipe: { session in
                        if Self.isFooterActionRow(session.id) || families.fold(ofRow: session.id) != nil {
                        EmptyView()
                        } else if let invite = invite(for: session) {
                        Button(role: .destructive) {
                            Task { await inviteManager?.dismissInvite(invite) }
                        } label: {
                            Label(invite.accepted == true ? "Remove" : "Decline", systemImage: "xmark.circle.fill")
                        }
                        .uiKitIdentifier("GlassSessionsList.sessions.swipeDeclineInviteButton")
                        } else if session.isSharedGuest {
                        Button {
                            onRemoveInvitedUnifiedSession(session)
                        } label: {
                            Label("Remove", systemImage: "minus.circle.fill")
                        }
                        .uiKitIdentifier("GlassSessionsList.sessions.swipeRemoveInvitedButton")
                        .tint(Color.ripul(.warning))
                        } else if cloudFeatures {
                        Button {
                            archive(session)
                        } label: {
                            Label("Archive", systemImage: "archivebox.fill")
                        }
                        .uiKitIdentifier("GlassSessionsList.sessions.swipeArchiveButton")
                        .tint(Color.ripul(.warning))
                        }
                    },
                    rowMenu: { session in
                        if Self.isFooterActionRow(session.id) || families.fold(ofRow: session.id) != nil {
                            EmptyView()
                        } else if let invite = invite(for: session) {
                            Button(invite.accepted == true ? "Open" : "Join", systemImage: "arrow.right.circle") { joinInvite(invite) }
                                .uiKitIdentifier("GlassSessionsList.contextMenu.joinInviteButton")
                            Button(invite.accepted == true ? "Remove Invitation" : "Decline", systemImage: "xmark.circle", role: .destructive) {
                                Task { await inviteManager?.dismissInvite(invite) }
                            }
                            .uiKitIdentifier("GlassSessionsList.contextMenu.declineInviteButton")
                        } else {
                            sessionContextMenu(session, families: families)
                        }
                    }
                )
                // A chat dropped on another moves into it: Move To…, by hand.
                // Dragging also enlarges the header tag lozenges into drop targets.
                .draggableRows(
                    payload: { session in dragPayload(for: session, in: families) },
                    canDrop: { carried, target in canDrop(carried, on: target, in: families) },
                    onDrop: { carried, target in drop(carried, on: target, in: families) },
                    isDragging: $isDraggingRow)
                .groupedRows({ families.groupSlice(ofRow: $0.id) }, joinsNext: { families.isJoinedToFold($0.id) })
                // A family opened or closed, or its fold: its chats open and close
                // like a drawer, moved by Core Animation, on a Mac as well. The
                // drawer before it changed the rows' heights on every frame, which
                // a Mac window showing many rows could not keep up with.
                .revealsRowChanges(when: [closedFamilies, openFamilies])
                .onDoubleTapRow(
                    canDoubleTap: { session in
                        !isPicking && families.heads[session.id] != nil
                    },
                    perform: { session in
                        guard let head = families.heads[session.id] else { return }
                        toggleStartedChats(for: session, isClosed: head.isClosed)
                    }
                )
                .unhighlightedRows { Self.isFooterActionRow($0.id) || $0.id.hasPrefix(SessionFamilies.foldRowPrefix) }
                .onContinuousHover { phase in
                    switch phase {
                    case .active:
                        if heldSessionOrder == nil { heldSessionOrder = families.all.map(\.id) }
                        sessionOrderRelease?.cancel()
                        sessionOrderRelease = Task { @MainActor in
                            do { try await Task.sleep(for: .seconds(1)) } catch { return }
                            if !isSelecting && selectedSessionIds.isEmpty {
                                heldSessionOrder = nil
                            }
                            sessionOrderRelease = nil
                        }
                    case .ended:
                        if !isSelecting && selectedSessionIds.isEmpty {
                            releaseSessionOrder()
                        }
                    }
                }
                .onDisappear { releaseSessionOrder() }
                .onChange(of: sessionListScenePhase) { _, phase in
                    if phase != .active { releaseSessionOrder() }
                }
                .onChange(of: isSelecting) { _, selecting in
                    if !selecting { releaseSessionOrder() }
                }
                .onChange(of: selectedTagFilter) { _, newTag in
                    remoteSearch?.onFilterChanged(newTag, selectedProjectFilter)
                }
                .onChange(of: selectedProjectFilter) { _, newProject in
                    remoteSearch?.onFilterChanged(selectedTagFilter, newProject)
                }
                .modifier(SessionsScrollClearance(actionBarHeight: hasBatchSelection ? actionBarHeight : 0))
            }
            .onReceive(inviteManager?.$invites.eraseToAnyPublisher() ?? Just([]).eraseToAnyPublisher()) { invites in
                if invites != listedInvites { listedInvites = invites }
            }
        }
        // The one panel whose glass goes behind its content: the list scrolls in it, and with
        // the glass around, every row was a moving glass pass (`GlassPanelBackground`).
        .environment(\.glassPanelMayDrawBehind, true)
    }

    private func releaseSessionOrder() {
        sessionOrderRelease?.cancel()
        sessionOrderRelease = nil
        heldSessionOrder = nil
    }

    /// Which resting state the list is in, or nil when it has rows to draw.
    private func emptyState(visible: Int) -> GlassListEmptyState? {
        if isLoadingRemoteSessions && unifiedSessions.isEmpty { return .loading }
        if unifiedSessions.isEmpty { return .empty("No sessions found.") }
        if visible == 0 {
            if isSearching && remoteSearch?.isSearching == true {
                return .noMatches("Searching across all Macs…")
            }
            return .noMatches("No matches for \"\(searchText)\".")
        }
        return nil
    }

    /// The five in-flight inputs, reduced to the one thing the list needs.
    /// Rest is `.idle`; the row draws its own spinner from the same inputs.
    private func activity(for session: UnifiedSession) -> GlassRowActivity {
        if deletingUnifiedSessionId == session.id { return .deleting }
        if archivingUnifiedSessionId == session.id { return .archiving }
        // Leaving a shared chat is a network round trip like delete; no
        // dedicated row state exists for it, and visually it's the same
        // "this row is finishing something destructive" spinner.
        if leavingUnifiedSessionId == session.id { return .deleting }
        if openingUnifiedSessionId == session.id { return .opening }
        return .idle
    }

    /// One chat's row, as the Sessions panel and the recent rows (`RipulSessionsPresentation.recent`)
    /// both draw it, so the two cannot drift apart.
    @ViewBuilder
    private func sessionRow(_ session: UnifiedSession, families: SessionFamilies) -> some View {
        // Counted in [PERFMIN] beside GlassSessionsList.body: whether an update builds every
        // row or only those on screen (the Duo, 12 November 2026: 60-120 ms stalls in this
        // function and the rows' equality, about 30 an hour, with some 465 chats listed).
        let _ = MainThreadSampler.count("list.sessionRow")
        // The chats put away under this one: its row speaks for them.
        let putAway = families.heads[session.id]?.putAway ?? []
        VStack(alignment: .leading, spacing: 0) {
            UnifiedSessionRow(
                sessionStore: sessionStore,
                session: session,
                cachedLastActive: ([session] + putAway).compactMap { lastActiveBySessionId[$0.id] }.max(),
                // Spinner also tracks `navigationStore` per row inside
                // `TrailingTimeOrOpeningSpinner` so setting or clearing
                // `navigatingToSessionId` only touches that one row's leaf.
                isOpening: openingUnifiedSessionId == session.id,
                isArchiving: archivingUnifiedSessionId == session.id,
                isDeleting: deletingUnifiedSessionId == session.id,
                isDeletingFromHost: deletingUnifiedSessionId == session.id && deletingFromHost,
                machineIcon: session.machineName.flatMap { machineIcons[$0] },
                // A started chat says where it is working only when that
                // differs from the chat it sits under.
                hideProjectName: activeProjectFilter != nil || families.sharesFolder.contains(session.id),
                hideBranch: families.sharesBranch.contains(session.id),
                isSelectMode: isSelecting,
                isSelected: selectedSessionIds.contains(session.id),
                isGroupChat: isGroupChat(session),
                isTeamShared: !teamSharedKeys.isEmpty && session.matchKeys.contains(where: teamSharedKeys.contains),
                familyDepth: families.depth[session.id] ?? 0,
                startedChats: families.heads[session.id]?.started ?? 0,
                startedChatsClosed: families.heads[session.id]?.isClosed ?? false,
                startedChatsNeedLooking: families.heads[session.id]?.needsLooking ?? false,
                startedChatsPutAway: putAway,
                attention: .some(attention(for: session)),
                unreadMentionCount: listIsSeen
                    ? PendingQuestionStore.shared.unreadMentionCount(anyOf: attentionKeys(for: session)) : 0
            )
            .listWired(
                navigationStore: navigationStore,
                listVisibility: visibility,
                actionBox: rowActions
            )
            .equatable()
            if isSearching, let remoteSearch {
                let isArchivedHit = remoteSearch.archivedIds.contains(session.id)
                let snippet = remoteSearch.includesMessages ? remoteSearch.snippetsById[session.id] : nil
                if isArchivedHit || snippet != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if isArchivedHit {
                            Text("Archived")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.textSecondary))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.ripul(.textSecondary).opacity(0.14)))
                                .uiKitIdentifier("GlassSessionsList.searchHit.archivedBadge")
                        }
                        if let snippet {
                            Text(snippet)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(2)
                                .uiKitIdentifier("GlassSessionsList.searchHit.snippet")
                        }
                    }
                    .padding(.leading, 40)
                    .padding(.trailing, 16)
                    .padding(.bottom, 6)
                }
            }
        }
    }

    /// `RipulSessionsPresentation.recent`: the list's first conversations, in its
    /// order, drawn by its own rows with their context menu. A conversation is a
    /// chat by itself or one that has started others, and an open one brings its
    /// started chats and its fold, grouped as the list groups them, so opening it
    /// makes room for them (`SessionFamilies.recentRows`). Invitations are left
    /// out. Stacked, for the scrolling screen they sit on.
    private func recentRows(families: SessionFamilies, limit: Int, autoSort: Bool) -> some View {
        // When `autoSort` is true, rows reorder live by recency just like the
        // full Agents list; when false, the order is held while shown.
        stackedRows(families.recentRows(conversations: limit, leaving: { $0.id.hasPrefix(Self.invitePrefix) }),
                    families: families, identifierPrefix: "GlassSessionsList.recent")
        .onAppear {
            if autoSort {
                if heldSessionOrder != nil { heldSessionOrder = nil }
                if heldRecentChatIds != nil { heldRecentChatIds = nil }
            } else if heldSessionOrder == nil {
                holdRecentOrder()
            }
        }
        // More or fewer rows (Home's stepper): the held chats are counted again when order is held.
        .onChange(of: limit) { _, _ in if !autoSort { holdRecentOrder() } }
        .onChange(of: autoSort) { _, autoSort in
            if autoSort {
                heldSessionOrder = nil
                heldRecentChatIds = nil
            } else {
                holdRecentOrder()
            }
        }
        .onChange(of: unifiedSessions.isEmpty) { _, empty in if !empty, !autoSort { holdRecentOrder() } }
        .onChange(of: sessionListScenePhase) { _, phase in if phase == .active, !autoSort { holdRecentOrder() } }
    }

    /// `RipulSessionsPresentation.only`: every chat it names and the chats they
    /// started, in the list's live order, grouped and folded as the list groups
    /// them, drawn by its own rows with their context menus. Stacked, for the
    /// scrolling screen they sit on.
    private func namedRows(families: SessionFamilies) -> some View {
        stackedRows(families.rowsWithFolds(families.visible).filter { !$0.id.hasPrefix(Self.invitePrefix) },
                    families: families, identifierPrefix: "GlassSessionsList.named")
    }

    /// Rows stacked for another screen (`recent`, `only`): the list's own rows,
    /// folds and context menus, each row keeping one height.
    private func stackedRows(_ items: [UnifiedSession], families: SessionFamilies, identifierPrefix: String) -> some View {
        GlassRichList(
            items: items,
            emptyState: nil,
            identifierPrefix: identifierPrefix,
            layout: .stack,
            activity: activity(for:),
            onTap: { session in
                if let fold = families.fold(ofRow: session.id) {
                    toggle(fold)
                } else {
                    onOpenUnifiedSession(session)
                }
            },
            row: { session in
                if let fold = SessionFamilies.foldDrawn(by: session) {
                    SessionFamilyFoldButton(fold: fold) { families.fold(ofRow: session.id).map(toggle) }
                } else {
                    sessionRow(session, families: families)
                }
            },
            swipe: { _ in EmptyView() },
            rowMenu: { session in
                if families.fold(ofRow: session.id) == nil {
                    sessionContextMenu(session, families: families)
                }
            }
        )
        .groupedRows({ families.groupSlice(ofRow: $0.id) }, joinsNext: { families.isJoinedToFold($0.id) })
        .onDoubleTapRow(
            canDoubleTap: { session in
                !isPicking && families.heads[session.id] != nil
            },
            perform: { session in
                guard let head = families.heads[session.id] else { return }
                toggleStartedChats(for: session, isClosed: head.isClosed)
            }
        )
        .unhighlightedRows { $0.id.hasPrefix(SessionFamilies.foldRowPrefix) }
        .modifier(AdaptiveSessionRowDensity())
        .environment(\.sessionRowsKeepOneHeight, true)
    }

    /// The list's order now, held: chats keep their places, and one new to the list goes after them.
    private func holdRecentOrder() {
        let families = unifiedSessions.isEmpty ? nil : arrangedFamilies(heldOrder: nil)
        let order = families?.all.map(\.id)
        if heldSessionOrder != order { heldSessionOrder = order }
        let chats = families.flatMap(recentChatIds(in:))
        if heldRecentChatIds != chats { heldRecentChatIds = chats }
    }

    #if DEBUG
    /// `-ripul.debug.recentArrangesAll YES`: Home's rows arrange every chat as
    /// they did before, to measure what arranging only theirs saves.
    private static let recentArrangesAll = UserDefaults.standard.bool(forKey: "ripul.debug.recentArrangesAll")
    #else
    private static let recentArrangesAll = false
    #endif

    /// The first conversations' chats, as `SessionFamilies.recentRows` counts them.
    private func recentChatIds(in families: SessionFamilies) -> Set<String>? {
        guard case .recent(let limit, let autoSort) = presentation, !autoSort else { return nil }
        var ids = Set<String>()
        var conversations = 0
        for row in families.visible where !row.id.hasPrefix(Self.invitePrefix) && (families.depth[row.id] ?? 0) == 0 {
            if conversations == limit { break }
            conversations += 1
            ids.insert(row.id)
            for chat in families.under[row.id] ?? [] { ids.insert(chat.id) }
        }
        return ids
    }

    /// Session actions for the row's context menu.
    @ViewBuilder
    private func sessionContextMenu(_ session: UnifiedSession, families: SessionFamilies) -> some View {
        if supportsMultipleWindows, let open = workspace?.openWindow {
            Button("Open in New Window", systemImage: "rectangle.on.rectangle") { open(session.id) }
                .accessibilityIdentifier("Workspace.openSessionWindow")
        }
        if attention(for: session) != nil {
            Button("Clear Question Flag", systemImage: "questionmark.bubble") {
                PendingQuestionStore.shared.dismiss(anyOf: attentionKeys(for: session))
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.clearQuestionButton")
        }
        if sessionStore.isUnread(anyOf: session.readStateKeys) {
            Button {
                bridge.markSessionRead(session)
            } label: {
                Label("Mark as Read", systemImage: "envelope.open")
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.markReadButton")
        } else {
            Button {
                bridge.markSessionUnread(session)
            } label: {
                Label("Mark as Unread", systemImage: "envelope.badge")
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.markUnreadButton")
        }
        let isPinned = sessionStore.isPinned(anyOf: session.readStateKeys)
        Button {
            if sessionOrderRelease != nil { releaseSessionOrder() }
            bridge.setSessionPinned(!isPinned, session)
        } label: {
            Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.pinButton")
        if session.isSharedGuest {
        Button {
            onRemoveInvitedUnifiedSession(session)
        } label: {
            Label("Remove Chat", systemImage: "minus.circle")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.removeInvitedButton")
        } else if cloudFeatures {
        Button {
            archive(session)
        } label: {
            Label("Archive", systemImage: "archivebox")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.archiveButton")
        }
        if let ripulTab = session.ripulSession {
            Button {
                renameText = ""
                renamingSession = ripulTab
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.renameButton")
        }
        Button {
            iconPickerSession = session
        } label: {
            Label("Set Icon…", systemImage: "photo.on.rectangle")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.setIconButton")
        if cloudFeatures {
        Button {
            taggingSession = session
        } label: {
            Label("Tags…", systemImage: "tag")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.tagsButton")
        // Any chat can be kept under any other: a chat used as a container.
        if !session.isSharedGuest {
            Button {
                placingSessions = PlacingSessions(sessions: [session], clearsSelection: false)
            } label: {
                Label("Move To…", systemImage: "folder")
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.moveToButton")
            if let parent = families.above[session.id] {
                Button {
                    // By itself is a choice of its own: it is what takes a chat
                    // an agent started out from under its starter.
                    onPlaceSession(session, nil, true)
                } label: {
                    Label("Take Out From Under “\(parent.title)”", systemImage: "arrow.up.left")
                }
                .uiKitIdentifier("GlassSessionsList.contextMenu.takeOutButton")
            } else if placement(of: session) != nil, let starter = session.startedBy?.title {
                Button {
                    onPlaceSession(session, nil, false)
                } label: {
                    Label("Put Back Under “\(starter)”", systemImage: "arrow.uturn.backward")
                }
                .uiKitIdentifier("GlassSessionsList.contextMenu.putBackButton")
            }
        }
        // On a team's Mac a chat is private until whoever started it shares it.
        if let team = teamSharing(session), team.canChange {
            Button {
                onSetTeamShared(session, !team.shared)
            } label: {
                if team.shared {
                    Label("Make Private", systemImage: "lock")
                } else {
                    Label("Share with \(team.teamName)", systemImage: "person.3")
                }
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.teamSharingButton")
        }
        // Only Claude Code transcripts can be exported and resumed elsewhere.
        // The source is excluded by machineId; the name is a fallback for rows
        // that carry none (display names collide — "Mac").
        let moveTargets = session.provider != "claude-cli" ? [] : machines.filter { m in
            m.isOnline && (session.machineId.map { $0 != m.machineId } ?? (m.displayName != session.machineName))
        }
        if !moveTargets.isEmpty {
            RipulMenu { MenuIcons {
                ForEach(moveTargets) { target in
                    Button {
                        onMoveUnifiedSession(session, target)
                    } label: {
                        Label(target.displayName, systemImage: "desktopcomputer")
                    }
                    .uiKitIdentifier("GlassSessionsList.contextMenu.moveTarget")
                }
            }} label: {
                Label("Move to Machine…", systemImage: "arrow.right.circle")
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.moveMenu")
        }
        let allMigratable: [(key: String, label: String, symbol: String)] = [
            ("claude-cli", "Claude Code", "sparkles"),
            ("codex-shared-cli", "Codex", "chevron.left.forwardslash.chevron.right"),
            ("antigravity-cli", "Antigravity", "bolt.horizontal.circle"),
        ]
        let normalizedCurrentProvider: String? = {
            if session.provider == "claude-cli" { return "claude-cli" }
            if session.provider == "codex-shared-cli" || session.provider == "codex-cli" { return "codex-shared-cli" }
            if session.provider == "antigravity-cli" { return "antigravity-cli" }
            return nil
        }()
        if let normalizedCurrentProvider, !session.isSharedGuest {
            let providerTargets = allMigratable.filter { $0.key != normalizedCurrentProvider }
            RipulMenu { MenuIcons {
                ForEach(providerTargets, id: \.key) { target in
                    Button {
                        Task {
                            _ = await bridge.migrateChatProvider(
                                sourceChatId: session.ripulSession?.sourceChatId ?? session.id,
                                targetProvider: target.key,
                                targetModelId: nil,
                                mode: "move",
                                displayName: session.title,
                                sourceMachineId: session.machineId,
                                sourceProvider: normalizedCurrentProvider
                            )
                            await bridge.fetchSessions()
                        }
                    } label: {
                        Label(target.label, systemImage: target.symbol)
                    }
                    .uiKitIdentifier("GlassSessionsList.contextMenu.moveProviderTarget")
                }
            }} label: {
                Label("Move to Provider…", systemImage: "arrow.left.arrow.right")
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.moveProviderMenu")
        }
        }
        // A host's own item for this row, after the list's own (a project's Take Out).
        if let extra = rowMenuAction?(session) {
            Divider()
            Button(role: extra.destructive ? .destructive : nil) { extra.run() } label: {
                Label(extra.title, systemImage: extra.systemImage)
            }
            .uiKitIdentifier("GlassSessionsList.contextMenu.hostAction")
        }
        Divider()
        ThinkingModeMenuPicker(navigationStore: navigationStore, bridge: bridge)
        Divider()
        if session.isSharedGuest {
        Button(role: .destructive) {
            leavingInvitedSession = session
        } label: {
            Label("Leave Chat", systemImage: "rectangle.portrait.and.arrow.right")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.leaveInvitedButton")
        } else if cloudFeatures {
        Button {
            onRemoveFromRipulUnifiedSession(session)
        } label: {
            Label("Remove from Ripul", systemImage: "minus.circle")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.removeFromRipulButton")
        }
        #if DEBUG
        if !session.isSharedGuest {
            makeColdMenu(session)
        }
        #endif
    }

    #if DEBUG
    /// Developer builds only: put this chat back into the state of an old chat,
    /// so its next open can be timed. Deletes nothing; opening it restores it.
    @ViewBuilder
    private func makeColdMenu(_ session: UnifiedSession) -> some View {
        RipulMenu { MenuIcons {
            Button("On This iPhone") { makeCold(session, includeMac: false, loseNextOpen: false) }
            Button("On This iPhone and the Mac") { makeCold(session, includeMac: true, loseNextOpen: false) }
            Button("Both, and Lose the Next Open") { makeCold(session, includeMac: true, loseNextOpen: true) }
        }} label: {
            Label("Make Cold", systemImage: "snowflake")
        }
        .uiKitIdentifier("GlassSessionsList.contextMenu.makeColdMenu")
    }

    private func makeCold(_ session: UnifiedSession, includeMac: Bool, loseNextOpen: Bool) {
        // The web store knows a CLI chat as cli_<uuid>; the row's metadata key is the bare uuid.
        let key = session.metadataKey
        let chatId = session.ripulSession?.id ?? (UUID(uuidString: key) != nil ? "cli_\(key)" : key)
        Task {
            let reply = await bridge.makeChatCold(chatId: chatId, machineId: session.machineId,
                                                  includeMac: includeMac, loseNextOpen: loseNextOpen)
            makeColdResult = Self.describeMakeCold(reply)
        }
    }

    private static func describeMakeCold(_ reply: [String: Any]?) -> String {
        guard let reply, reply["success"] as? Bool == true else {
            return (reply?["error"] as? String) ?? "Could not make the chat cold."
        }
        var lines = ["This iPhone: cold."]
        if let mac = reply["mac"] as? [String: Any] {
            let name = mac["machine"] as? String ?? "Mac"
            lines.append(mac["success"] as? Bool == true ? "\(name): dropped from memory." : "\(name): \(mac["error"] as? String ?? "not changed").")
        }
        if reply["network"] != nil { lines.append("The next open of this chat will lose its first request.") }
        for note in reply["notes"] as? [String] ?? [] { lines.append(note) }
        return lines.joined(separator: "\n")
    }
    #endif

    /// The user's configured quick-start shortcuts, resolved against the live
    /// catalog. Empty when the strip is switched off in Settings. Reading
    /// `quickLaunchRevision` ties this to the preferences notification —
    /// UserDefaults writes don't invalidate a SwiftUI view on their own, so
    /// without it a Settings edit wouldn't reach an already-rendered list.
    private var quickLaunchTargets: [QuickLaunchTarget] {
        _ = quickLaunchRevision
        return QuickLaunchPreferences.targets(models: bridge.availableModels, cache: cache)
    }

    /// Everything the picker may offer — the full CLI catalog plus the API
    /// group, regardless of what the user has pinned. Unlike `quickLaunchTargets`
    /// this ignores the enabled flag and the stored selection: the picker's job
    /// is to show what exists so the user can pin it.
    private var offerableQuickLaunchTargets: [QuickLaunchTarget] {
        _ = quickLaunchRevision
        return QuickLaunchPreferences.offerableTargets(models: bridge.availableModels)
    }

    /// Whether the strips draw per-model circles or the lone "New Session"
    /// button. Same revision dependency as the targets — a Settings toggle
    /// reaches an already-rendered list only through the notification.
    private var quickLaunchShowCircles: Bool {
        _ = quickLaunchRevision
        return QuickLaunchPreferences.showCircles(cache: cache)
    }

    /// Quick-start shortcuts for the panel's default machine, while the panel is
    /// collapsed. The header first reduces the launch label to its icon, then
    /// replaces machine names with icons, keeping the closed panel on one row.
    ///
    /// The panel renders this only when collapsed, so no `machinesExpanded`
    /// check is needed here.
    @ViewBuilder
    private var machinesPanelTrailing: some View {
        ModelLoadingReader(bridge.modelLoading) { modelsLoading in
        QuickLaunchStrip(
            targets: quickLaunchTargets,
            machine: quickLaunchMachine,
            loadingId: $quickLaunchLoading,
            identifierPrefix: "GlassSessionsList.machines",
            onNewCliSession: callbacks.onNewCliSession,
            onNewApiSession: callbacks.onNewApiSession,
            allTargets: offerableQuickLaunchTargets,
            cache: cache,
            modelsLoading: modelsLoading,
            modelsError: bridge.lastModelsError,
            onRetryModels: { Task { await bridge.fetchModels() } },
            showCircles: quickLaunchShowCircles
        )
        }
    }

    private struct FilterMetadataKey: Equatable {
        var sessionsRevision: Int
        var chatCount: Int
        var groupChatKeys: Set<String>
        var allKnownTags: [String]
    }

    private struct FilterMetadata {
        var hasGroupChats: Bool
        var availableProjects: [String]
        var availableProjectSet: Set<String>
        var projectPathsByName: [String: String]
        var availableTags: [String]
        var availableTagSet: Set<String>
        var topQuickFilterTags: [String]
    }

    private var filterMetadata: FilterMetadata {
        let rev = visibility?.sessionsRevision ?? -1
        let knownTags = remoteSearch?.allKnownTags ?? []
        let key = FilterMetadataKey(
            sessionsRevision: rev,
            chatCount: unifiedSessions.count,
            groupChatKeys: groupChatKeys,
            allKnownTags: knownTags
        )
        if rev >= 0, let kept = arrangementWhileHidden.filterMetadata,
           arrangementWhileHidden.filterMetadataKey == key {
            return kept
        }
        var foundGroupChat = false
        var projectSet: Set<String> = []
        var pathsByName: [String: String] = [:]
        var recencyByTag: [String: Date] = [:]
        for s in unifiedSessions {
            if !foundGroupChat, isGroupChat(s) {
                foundGroupChat = true
            }
            if let name = s.projectName {
                projectSet.insert(name)
                if let path = s.projectPath, pathsByName[name] == nil {
                    pathsByName[name] = path
                }
            }
            for tag in s.tags where !SessionTagVisibility.isInternal(tag) {
                if let existing = recencyByTag[tag] {
                    recencyByTag[tag] = max(existing, s.lastUsed)
                } else {
                    recencyByTag[tag] = s.lastUsed
                }
            }
        }
        for tag in knownTags where !SessionTagVisibility.isInternal(tag) && recencyByTag[tag] == nil {
            recencyByTag[tag] = .distantPast
        }
        let projects = projectSet.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let tags = recencyByTag.sorted { $0.value > $1.value }.map(\.key)
        let built = FilterMetadata(
            hasGroupChats: foundGroupChat,
            availableProjects: projects,
            availableProjectSet: projectSet,
            projectPathsByName: pathsByName,
            availableTags: tags,
            availableTagSet: Set(tags),
            topQuickFilterTags: SessionQuickTagFilters.topTags(in: unifiedSessions)
        )
        if rev >= 0 {
            arrangementWhileHidden.filterMetadata = built
            arrangementWhileHidden.filterMetadataKey = key
        }
        return built
    }

    /// Distinct project names across all sessions, sorted case-insensitively.
    /// Drives the project-filter dropdown in the Sessions panel header.
    private var availableProjects: [String] { filterMetadata.availableProjects }

    /// The project filter currently in effect, or nil. Guards against a
    /// previously-selected project that has since dropped out of the list
    /// (e.g. after a refresh past the 30-session scan cap) so a stale
    /// selection silently falls back to "All Projects".
    private var activeProjectFilter: String? {
        guard let p = selectedProjectFilter, filterMetadata.availableProjectSet.contains(p) else { return nil }
        return p
    }

    /// Absolute working directory for each project name (first session wins;
    /// sessions sharing a project name share its cwd). Drives the Folders re-root.
    private var projectPathsByName: [String: String] { filterMetadata.projectPathsByName }

    /// Absolute path of the currently-filtered project, when its cwd is known.
    /// Nil when no project is filtered (Folders falls back to the host default cwd).
    private var selectedProjectPath: String? {
        guard let name = activeProjectFilter else { return nil }
        return projectPathsByName[name]
    }

    /// Picker binding that reads through `activeProjectFilter` so an invalid
    /// stale selection presents as "All Projects" without extra bookkeeping.
    ///
    /// A pure view filter: new-session placement uses the saved app directory.
    private var projectFilterBinding: Binding<String?> {
        Binding(get: { activeProjectFilter }, set: { newValue in
            selectedProjectFilter = newValue
        })
    }

    /// Distinct tags across all sessions, ordered most-recent first (shared with
    /// the tags picker). Drives the tag section of the filter dropdown.
    private var availableTags: [String] { filterMetadata.availableTags }

    /// Top 5 most common user-visible tags in the session list, shown as
    /// quick-filter lozenges on the Sessions header row beside the questions chip.
    private var topQuickFilterTags: [String] { filterMetadata.topQuickFilterTags }

    /// The tag filter currently in effect, or nil — guards a stale selection
    /// that has dropped out of the list, mirroring `activeProjectFilter`.
    private var activeTagFilter: String? {
        guard let t = selectedTagFilter else { return nil }
        if filterMetadata.availableTagSet.contains(t) { return t }
        return filterMetadata.availableTags.first { $0.caseInsensitiveCompare(t) == .orderedSame }
    }

    private var tagFilterBinding: Binding<String?> {
        Binding(get: { activeTagFilter }, set: { selectedTagFilter = $0 })
    }

    /// A chat with another person in it: someone else's, shared with you, or
    /// yours with someone invited — joined or not, as the chat itself counts.
    /// The web app already lists each chat under its CLI uuid too, so a plain
    /// lookup suffices — no hashing per row on every body pass.
    private func isGroupChat(_ session: UnifiedSession) -> Bool {
        if session.isSharedGuest { return true }
        guard !groupChatKeys.isEmpty else { return false }
        return session.containsReadStateKey { key in
            groupChatKeys.contains(key) || (key.hasPrefix("cli_") && groupChatKeys.contains(String(key.dropFirst(4))))
        }
    }

    private var hasGroupChats: Bool { filterMetadata.hasGroupChats }

    /// The Group Chats filter, in effect only while a group chat is listed —
    /// like a stale project, it falls back to every chat rather than an empty list.
    private var activeGroupFilter: Bool { groupChatsOnly && hasGroupChats }

    /// Whether any filter (chats, project and/or tag) is narrowing the list.
    private var hasActiveFilter: Bool { activeGroupFilter || activeProjectFilter != nil || activeTagFilter != nil }

    /// Summary shown on the filter pill for the current chats/project/tag selection.
    private var filterLabel: String {
        let parts = [activeProjectFilter, activeTagFilter.map { "#\($0)" }].compactMap { $0 }
        if activeGroupFilter {
            return (parts.isEmpty ? ["Group Chats"] : ["Group"] + parts).joined(separator: " · ")
        }
        return parts.isEmpty ? "All Projects" : parts.joined(separator: " · ")
    }

    private func refreshGroupChats() async {
        if let keys = await bridge.getGroupChatIds() { groupChatKeys = keys }
    }

    /// The search field shows once the list is long enough to need it (or while searching).
    private var showsSearchField: Bool { unifiedSessions.count > 12 || !searchText.isEmpty }

    /// The filter shows only when there is something to choose between.
    private var showsFilterMenu: Bool { hasGroupChats || availableProjects.count > 1 || !availableTags.isEmpty }

    /// The list's filter: chats, projects and tags. It sits at the end of the
    /// search field, at the field's height and in its material, or by Select,
    /// at Select's height, when the list is too short for a search field. Just
    /// the icon until a filter is on; then it names the filter, in the accent.
    private func filterMenu(besideSearch: Bool, minWidth: CGFloat? = nil, minHeight: CGFloat? = nil) -> some View {
        RipulMenu { MenuIcons {
            if hasGroupChats {
                RipulMenuPicker("Filter by Chats", selection: $groupChatsOnly) {
                    Text("All Chats").tag(false)
                    Label("Group Chats", systemImage: "person.2").tag(true)
                }
                .uiKitIdentifier("GlassSessionsList.sessions.groupFilterPicker")
            }
            if availableProjects.count > 1 {
                RipulMenuPicker("Filter by Project", selection: projectFilterBinding) {
                    Text("All Projects").tag(String?.none)
                    ForEach(availableProjects, id: \.self) { project in
                        Text(project).tag(String?.some(project))
                    }
                }
                .uiKitIdentifier("GlassSessionsList.sessions.projectFilterPicker")
            }
            if !availableTags.isEmpty {
                RipulMenuPicker("Filter by Tag", selection: tagFilterBinding) {
                    Text("All Tags").tag(String?.none)
                    ForEach(availableTags, id: \.self) { tag in
                        Label(tag, systemImage: "tag").tag(String?.some(tag))
                    }
                }
                .uiKitIdentifier("GlassSessionsList.sessions.tagFilterPicker")
            }
        }} label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.ripulIcon(besideSearch ? .caption : .caption2, weight: .bold)) // theme-mapping: sized for where it sits: the search field's, or Select's
                if hasActiveFilter {
                    Text(filterLabel)
                        .font(besideSearch ? .ripul(.subheadline, weight: .semibold) : .ripul(.caption, weight: .medium)) // theme-mapping: sized for where it sits: the search field's, or Select's
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // A long filter truncates; a short one keeps the button tight.
                        .frame(maxWidth: 120)
                        .fixedSize()
                }
            }
            .foregroundStyle(.ripul(hasActiveFilter ? .accent : .textSecondary)) // theme-mapping: the filter's accent, as the theme's accent
            .modifier(SessionsFilterChrome(besideSearch: besideSearch, active: hasActiveFilter, minWidth: minWidth, minHeight: minHeight))
        }
        .accessibilityLabel(hasActiveFilter ? "Filter: \(filterLabel)" : "Filter")
        .uiKitIdentifier("GlassSessionsList.sessions.projectFilterMenu")
    }

    private var filteredSessions: [UnifiedSession] {
        let base = matchingSessions
        // Re-sort incorporating live activity timestamps from the bridge.
        // Uses quantized time (30s buckets) so two concurrently active
        // sessions don't swap on every alternating tool call.
        // Pinned rows first, each group in recency order.
        if followsRecency { _ = sessionStore.recencyRevision }
        let currentTabs = tabs
        let pinned = sessionStore.pinnedChatKeys.isEmpty
            ? Set<String>()
            : Set(base.filter { sessionStore.isPinned($0) }.map(\.id))
        let buckets = Dictionary(
            base.map { ($0.id, sortBucket(for: $0, in: currentTabs, observeRecency: false)) },
            uniquingKeysWith: max
        )
        return base.sorted { a, b in
            let pa = pinned.contains(a.id), pb = pinned.contains(b.id)
            if pa != pb { return pa }
            let ta = buckets[a.id] ?? 0
            let tb = buckets[b.id] ?? 0
            if ta != tb { return ta > tb }
            // Within the same bucket, preserve scanner order (stable).
            return a.lastUsed > b.lastUsed
        }
    }

    /// The rows in the order they are drawn: the same pinned-then-recent order,
    /// with a chat an agent started under the chat that started it. Parent
    /// branches retain their open/closed state while searching or filtering.
    private var sessionFamilies: SessionFamilies {
        // Nobody can see the list (a tab behind another, a chat over it): its
        // last arrangement stands until it is shown. It was arranged again
        // whenever anything around it was drawn again, a Mac's details or a
        // question changing, 14-33 times a minute at up to 34 ms on Peter's Duo
        // with about 300 chats (5 November 2026).
        // A chat joining or leaving still counts: the list also names its chats
        // to the host (open the chat about X).
        if (!listIsSeen || ChatSlideProbe.isHolding), let kept = arrangementWhileHidden.families,
           arrangementWhileHidden.chatCount == unifiedSessions.count { return kept }
        // What only reorders the rows is read unobserved: `ListOrderWatcher` observes it
        // while the list can be seen and moves `orderTick`. Observed here, the body went
        // on observing it once hidden, and the next heartbeat of any chat drew the hidden
        // list again, 55-92 ms of a fling in the chat over it (iPhone 17 Pro Max,
        // 12 November 2026). Shown again, the list reads them as they are.
        _ = orderTick
        let recencyRev = followsRecency
            ? sessionStore.recencyRevisionUnobserved
            : (arrangementWhileHidden.key?.recencyRevision ?? sessionStore.recencyRevisionUnobserved)
        let key = ArrangementKey(
            chatCount: unifiedSessions.count,
            sessionsRevision: visibility?.sessionsRevision ?? -1,
            recencyRevision: recencyRev,
            workingOrAskingRevision: sessionStore.workingOrAskingRevisionUnobserved,
            pinnedKeys: sessionStore.pinnedChatKeysUnobserved,
            questionsRevision: PendingQuestionStore.shared.questionsRevision,
            mentionActivityRevision: listIsSeen
                ? PendingQuestionStore.shared.mentionActivityRevisionUnobserved
                : (arrangementWhileHidden.key?.mentionActivityRevision ?? 0),
            openFamilies: openFamilies,
            closedFamilies: closedFamilies,
            placements: placements,
            heldOrder: heldSessionOrder,
            heldRecent: heldRecentChatIds,
            searchText: searchText,
            remoteSearchRevision: remoteSearch?.revision ?? 0,
            groupFilter: activeGroupFilter,
            projectFilter: activeProjectFilter,
            tagFilter: activeTagFilter,
            inviteCount: listedInvites.count,
            isRecent: isRecentPresentation,
            recentLimit: recentConversationLimit,
            namedChats: namedChatIds,
            // A tab's host chat id can name a row a project's ids name.
            tabsRevision: namedChatIds == nil ? 0 : bridge.tabIdentityRevision
        )
        if key.sessionsRevision >= 0, let kept = arrangementWhileHidden.families,
           arrangementWhileHidden.key == key {
            Self.noteArrangedRows(kept)
            return kept
        }
        // Timed for the perf journal's `timed:` (docs/main-thread.md): its cost
        // grows with the account's chats.
        let recentMaxConversations: Int? = if case .recent(let limit, let autoSort) = presentation, autoSort, !Self.recentArrangesAll {
            limit
        } else {
            nil
        }
        #if os(iOS) && DEBUG
        // Whether an arrange came while a chat covered the list (its host hidden), and
        // whether the list then counted itself seen.
        if RipulChatLayerState.listHostHidden {
            MainThreadSampler.count(listIsSeen ? "list.arrange.hiddenSeen" : "list.arrange.hiddenUnseen")
        }
        #endif
        let families = MainThreadSampler.time(isRecentPresentation ? "list.arrange.recent" : "list.arrange") {
            arrangedFamilies(heldOrder: heldSessionOrder, maxConversations: recentMaxConversations)
        }
        arrangementWhileHidden.families = families
        arrangementWhileHidden.chatCount = unifiedSessions.count
        arrangementWhileHidden.key = key
        Self.noteArrangedRows(families)
        return families
    }

    /// The rows as arranged, for a tap on the covered list's picture
    /// (`RipulChatLayerState.arrangedRowIds`). Only a change is written.
    private static func noteArrangedRows(_ families: SessionFamilies) {
        let ids = families.visible.prefix(40).map(\.id)
        #if os(iOS)
        if ids != RipulChatLayerState.arrangedRowIds { RipulChatLayerState.arrangedRowIds = ids }
        #endif
    }

    private struct ArrangementKey: Equatable {
        var chatCount: Int
        var sessionsRevision: Int
        var recencyRevision: Int
        var workingOrAskingRevision: Int
        var pinnedKeys: Set<String>
        var questionsRevision: Int
        var mentionActivityRevision: Int
        var openFamilies: Set<String>
        var closedFamilies: Set<String>
        var placements: [String: String]
        var heldOrder: [String]?
        var heldRecent: Set<String>?
        var searchText: String
        var remoteSearchRevision: Int
        var groupFilter: Bool
        var projectFilter: String?
        var tagFilter: String?
        var inviteCount: Int
        var isRecent: Bool
        var recentLimit: Int
        var namedChats: Set<String>?
        var tabsRevision: Int
    }

    /// The last arrangement, for while the list cannot be seen or when the list
    /// re-renders with its arrangement inputs unchanged. A reference, so
    /// keeping it from the body changes no state.
    private final class KeptArrangement {
        var families: SessionFamilies?
        var chatCount = 0
        var key: ArrangementKey?
        var filterMetadata: FilterMetadata?
        var filterMetadataKey: FilterMetadataKey?
    }
    @State private var arrangementWhileHidden = KeptArrangement()
    /// Moved by `ListOrderWatcher` when what orders the rows changes while the list can
    /// be seen; the arrangement reads this, and those values unobserved.
    @State private var orderTick = 0

    private var isRecentPresentation: Bool {
        if case .recent = presentation { return true }
        return false
    }

    private var recentConversationLimit: Int {
        if case .recent(let limit, _) = presentation { return limit }
        return 0
    }

    /// The list as a chat picker (`RipulSessionsPresentation.picking`): a tap ticks a row.
    private var isPicking: Bool {
        if case .picking = presentation { return true }
        return false
    }

    /// The ids `RipulSessionsPresentation.only` names, or nil for any other presentation.
    private var namedChatIds: Set<String>? {
        if case .only(let ids) = presentation { return ids }
        return nil
    }

    private func arrangedFamilies(heldOrder: [String]?, maxConversations: Int? = nil) -> SessionFamilies {
        // Invitations use the same recency ordering as chats. Keeping them in
        // this layout also preserves pinned rows and keeps chat families together.
        let invites = visibleInviteRows
        let searchResult = resolvedSearchMatches()
        var base = searchResult.sessions + invites
        // Pinned chats, recency, working or asking and mentions are read unobserved:
        // `ListOrderWatcher` observes them while the list can be seen (`orderTick`).
        _ = orderTick
        if isRecentPresentation, !sessionStore.pinnedChatKeysUnobserved.isEmpty {
            // Home's rows are the most recent chats alone. Pinned ones, which
            // lead the full list, took them whatever their age (Peter,
            // 5 November 2026: old pinned chats filled Jump back in).
            base = base.filter { !sessionStore.isPinned($0, observed: false) }
        }
        // Home's rows, their order held: only the chats they can show.
        if heldOrder != nil, let held = heldRecentChatIds, isRecentPresentation, !Self.recentArrangesAll {
            base = base.filter { held.contains($0.id) }
        }
        let currentTabs = tabs
        // Each part timed into the minute's journal line (`list.arrange.*`), to tell the
        // per-chat lookups from the arrangement itself.
        let buckets = MainThreadSampler.time("list.arrange.buckets") {
            Dictionary(
                base.map { ($0.id, sortBucket(for: $0, in: currentTabs, observeRecency: false)) },
                uniquingKeysWith: max
            )
        }
        var searchTiers = searchResult.tiersById
        if !searchTiers.isEmpty {
            for invite in invites { searchTiers[invite.id] = 3 }
        }
        let hasActiveSearch = !searchTiers.isEmpty
        return MainThreadSampler.time("list.arrange.core") { SessionFamilies.arrange(
            base,
            open: openFamilies,
            closed: closedFamilies,
            // Retain each parent branch's open/closed and fold state during search
            // and tag/project/group filters, while auto-revealing any closed/folded
            // parent whose child directly matches the search query.
            folds: true,
            isPinned: isRecentPresentation || sessionStore.pinnedChatKeysUnobserved.isEmpty
                ? { _ in false } : { sessionStore.isPinned($0, observed: false) },
            priority: hasActiveSearch ? { searchTiers[$0.id] ?? -1 } : { _ in 0 },
            recency: { buckets[$0.id] ?? sortBucket(for: $0, in: currentTabs, observeRecency: false) },
            mustShow: { session in
                MainThreadSampler.time("list.arrange.mustShow") {
                    sessionStore.isWorkingOrAskingUnobserved(session) || attention(for: session, in: currentTabs) != nil
                }
            },
            mustReveal: hasActiveSearch ? {
                guard let tier = searchTiers[$0.id] else { return false }
                return tier >= 2 || tier == 0
            } : { _ in false },
            heldOrder: heldOrder,
            placedUnder: placement(of:),
            maxConversations: maxConversations.map { $0 + invites.count }
        ) }
    }

    /// Where the person has put a chat, under any of the names it goes by: the
    /// key of the chat it is under, "" for by itself, nil for no choice.
    private func placement(of session: UnifiedSession) -> String? {
        guard !placements.isEmpty else { return nil }
        @inline(__always)
        func lookup(_ key: String) -> String? {
            if let under = placements[key] { return under }
            return key.hasPrefix("cli_") ? placements[String(key.dropFirst(4))] : nil
        }
        if let under = lookup(session.metadataKey) ?? lookup(session.id) { return under }
        for key in session.matchKeys {
            if let under = lookup(key) { return under }
        }
        return nil
    }

    private func canDrag(_ session: UnifiedSession, in families: SessionFamilies) -> Bool {
        cloudFeatures && !session.isSharedGuest && invite(for: session) == nil
            && !Self.isFooterActionRow(session.id) && families.fold(ofRow: session.id) == nil
    }

    /// What a row carries when picked up: all selected draggable rows if this
    /// row is part of a multi-selection, or just this row by itself.
    private func dragPayload(for session: UnifiedSession, in families: SessionFamilies) -> String? {
        guard canDrag(session, in: families) else { return nil }
        guard selectedSessionIds.contains(session.id), selectedSessionIds.count > 1 else {
            return SessionFamilies.dragPayload(for: session)
        }
        var ordered: [UnifiedSession] = []
        var seen = Set<String>()
        for candidate in families.all + unifiedSessions where selectedSessionIds.contains(candidate.id) && canDrag(candidate, in: families) {
            if seen.insert(candidate.id).inserted { ordered.append(candidate) }
        }
        return ordered.isEmpty ? SessionFamilies.dragPayload(for: session) : SessionFamilies.dragPayload(for: ordered)
    }

    /// The chat a drop on `target` places under: `target` itself, or a family's
    /// head when the drop lands on its fold control at the foot of the group.
    private func dropDestination(for target: UnifiedSession, in families: SessionFamilies) -> UnifiedSession? {
        if let fold = families.fold(ofRow: target.id) {
            return unifiedSessions.first { $0.id == fold.parentId }
        }
        guard !target.id.hasPrefix(SessionFamilies.foldRowPrefix) else { return nil }
        return target
    }

    /// Whether the chat(s) a drag carries may go under this one: chats of this
    /// list, not this one itself, and not one this one is already under.
    private func canDrop(_ carried: String, on target: UnifiedSession, in families: SessionFamilies) -> Bool {
        guard cloudFeatures,
              let destination = dropDestination(for: target, in: families),
              !destination.isSharedGuest,
              !Self.isFooterActionRow(destination.id) else { return false }
        let ids = SessionFamilies.draggedSessionIds(carried)
        guard !ids.isEmpty,
              ids.allSatisfy({ id in unifiedSessions.contains(where: { $0.id == id }) }) else { return false }
        return everyFamily.canPlace(ids, under: destination.id)
    }

    private func placeSessions(_ sessions: [UnifiedSession], under parent: UnifiedSession?, byItself: Bool) {
        guard !sessions.isEmpty else { return }
        if let onPlaceSessions {
            onPlaceSessions(sessions, parent, byItself)
        } else {
            for session in sessions {
                onPlaceSession(session, parent, byItself)
            }
        }
    }

    private func drop(_ carried: String, on target: UnifiedSession, in families: SessionFamilies) {
        guard let destination = dropDestination(for: target, in: families) else { return }
        let ids = SessionFamilies.draggedSessionIds(carried)
        let dragged = ids.compactMap { id in unifiedSessions.first(where: { $0.id == id }) }
        guard !dragged.isEmpty, everyFamily.canPlace(dragged.map(\.id), under: destination.id) else { return }
        placeSessions(dragged, under: destination, byItself: false)
        if !selectedSessionIds.isEmpty { selectedSessionIds.removeAll() }
        if isSelecting { isSelecting = false }
    }

    /// Tag the dragged session(s) when dropped onto one of the header's tag lozenges.
    private func drop(_ carried: String, onTag tag: String) {
        if isDraggingRow { isDraggingRow = false }
        let dragged = SessionQuickTagFilters.sessionsToTag(fromDragPayload: carried, in: unifiedSessions)
        guard !dragged.isEmpty else { return }
        if !selectedSessionIds.isEmpty { selectedSessionIds.removeAll() }
        if isSelecting { isSelecting = false }
        Task {
            await applyBatchTags(added: [tag], removed: [], to: dragged)
            if let onRefresh { await onRefresh() }
        }
    }

    /// Every chat laid out, whatever a search or a filter is showing: what is
    /// under a chat is the same whichever of them match.
    private var everyFamily: SessionFamilies {
        SessionFamilies.arrange(unifiedSessions, folds: false, recency: { _ in 0 }, placedUnder: placement(of:))
    }

    // MARK: - Older Chats & Search-in-Messages footer rows

    private static let olderChatsRowId = "older-chats"
    private static let searchMessagesRowId = "search-in-messages"

    private static func isFooterActionRow(_ id: String) -> Bool {
        id == olderChatsRowId || id == searchMessagesRowId
    }

    /// Opens or closes a family's started chats (used by both the parent's leading
    /// icon button and double-tapping a parent row).
    private func toggleStartedChats(for session: UnifiedSession, isClosed: Bool) {
        if isClosed {
            closedFamilies.subtract([session.id, session.metadataKey])
        } else {
            closedFamilies.insert(session.id)
            closedFamilies.insert(session.metadataKey)
        }
    }

    /// Opens a family's fold, or closes it again.
    private func toggle(_ fold: SessionFamilies.Fold) {
        if fold.isOpen { openFamilies.remove(fold.parentId) } else { openFamilies.insert(fold.parentId) }
    }

    /// Footer action row offering one-tap opt-in to full-text message search while
    /// searching titles/metadata. Replaces the legacy paged "Look in older chats"
    /// row when live cross-Mac search is active.
    private func searchMessagesListRow() -> UnifiedSession? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let remoteSearch, !remoteSearch.includesMessages,
              !isSelecting else { return nil }
        return UnifiedSession(
            id: Self.searchMessagesRowId, title: "Search inside messages",
            lastUsed: .distantPast, hasKnownActivity: false,
            gitBranch: nil, messageCount: nil, projectName: nil, provider: nil, providerLabel: nil,
            machineName: nil, matchKeys: [], cachedIsOpen: false, ripulSession: nil)
    }

    private func searchMessagesRow(_ remoteSearch: RemoteSearchState, nothingMatched: Bool) -> some View {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 12) {
            Image(systemName: "text.magnifyingglass")
                .font(.ripulIcon(size: 16))
                .foregroundStyle(.ripul(.info))
                .frame(width: 28)
                .uiKitIdentifier("GlassSessionsList.searchMessages.icon")
            VStack(alignment: .leading, spacing: 2) {
                Text("Search inside messages")
                    .font(.ripul(.body))
                    .foregroundStyle(.ripul(.info))
                    .uiKitIdentifier("GlassSessionsList.searchMessages.title")
                if nothingMatched {
                    Text(remoteSearch.isSearching
                         ? "Searching titles across all Macs…"
                         : "No title matches for \"\(trimmed)\".")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .uiKitIdentifier("GlassSessionsList.searchMessages.noMatches")
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .uiKitIdentifier("GlassSessionsList.searchMessages.row")
    }

    /// The Older Chats row the list ends with: not while rows are being picked,
    /// not during live cross-Mac search (which already queries all history),
    /// and not under an empty list unless a search found nothing in what is loaded so far.
    private func olderChatsListRow(listing sessions: [UnifiedSession]) -> UnifiedSession? {
        guard let olderChats, !isSelecting else { return nil }
        if isSearching && remoteSearch != nil { return nil }
        if sessions.isEmpty && (!isSearching || olderChats.state == .end) { return nil }
        return UnifiedSession(
            id: Self.olderChatsRowId, title: "Older chats",
            lastUsed: .distantPast, hasKnownActivity: false,
            gitBranch: nil, messageCount: nil, projectName: nil, provider: nil, providerLabel: nil,
            machineName: nil, matchKeys: [], cachedIsOpen: false, ripulSession: nil)
    }

    private func olderChatsRow(_ older: OlderChatsRow, nothingMatched: Bool, listedCount: Int) -> some View {
        let title = switch older.state {
        case .more, .loading: isSearching ? "Look in older chats" : "Older chats"
        case .end: "No older chats"
        }
        // Loading blocks repeat taps but keeps the footer and any retry note in place.
        return HStack(spacing: 12) {
            Image(systemName: older.state == .end ? "checkmark.circle" : "clock.arrow.circlepath")
                .font(.ripulIcon(size: 16))
                .foregroundStyle(.ripul(older.state == .end ? .textSecondary : .info))
                .frame(width: 28)
                .uiKitIdentifier("GlassSessionsList.olderChats.icon")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.ripul(.body)) // theme-mapping: a new row, its title as a chat row's
                    .foregroundStyle(.ripul(older.state == .end ? .textSecondary : .info)) // theme-mapping: a new row, in the invitation row's action colour
                    .uiKitIdentifier("GlassSessionsList.olderChats.title")
                if nothingMatched {
                    Text(remoteSearch?.isSearching == true
                         ? "Searching across all Macs…"
                         : "No matches for \"\(searchText)\" in the chats loaded.")
                        .font(.ripul(.caption)) // theme-mapping: a new row, its detail as an invitation row's
                        .foregroundStyle(.ripul(.textSecondary)) // theme-mapping: a new row, its detail as an invitation row's
                        .uiKitIdentifier("GlassSessionsList.olderChats.noMatches")
                }
                if older.state != .end, let detail = older.note {
                    Text(detail)
                        .font(.ripul(.caption)) // theme-mapping: a new row, its detail as an invitation row's
                        .foregroundStyle(.ripul(.warning)) // theme-mapping: a Mac that did not answer, as the invite join error
                        .uiKitIdentifier("GlassSessionsList.olderChats.note")
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .uiKitIdentifier("GlassSessionsList.olderChats.row")
        .onAppear {
            // Seamless infinite scroll: when the user scrolls to the bottom of a
            // real list (and there is no pending error note), defer fetching until
            // any active fling settles so `isLoadingOlderSessions` never rebuilds
            // the list mid-scroll.
            if older.state == .more && !isSearching && older.note == nil && listedCount >= 15 {
                let load = older.load
                ChatSlideProbe.afterSlide("sessionList.olderInfinite") {
                    load(nil)
                }
            }
        }
    }

    // MARK: - Invitations as rows

    private static let invitePrefix = "invite:"

    /// The invitation a row stands for, when it is one.
    private func invite(for session: UnifiedSession) -> RipulShareInvite? {
        guard session.id.hasPrefix(Self.invitePrefix) else { return nil }
        let token = String(session.id.dropFirst(Self.invitePrefix.count))
        return listedInvites.first { $0.token == token }
    }

    /// Chat invitations as rows of the Sessions list, so a chat has one row
    /// whether or not it is open here. An invitation whose chat already has a
    /// row adds nothing; one not yet joined, or whose chat was closed on this
    /// device, is a row that joins (or rejoins) when tapped. A host that
    /// injects its own invites panel keeps it, and no rows are added.
    private var inviteRows: [UnifiedSession] {
        guard invitesSection == nil, inviteManager != nil, !listedInvites.isEmpty else { return [] }
        let currentTabs = tabs
        let listed = Set(unifiedSessions.flatMap { attentionKeys(for: $0, in: currentTabs) }.map(PendingQuestionStore.canonical))
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seenTokens = Set<String>()
        let unlisted = listedInvites
            .filter { invite in
                seenTokens.insert(invite.token).inserted
                    && (invite.chatId.map { !listed.contains(PendingQuestionStore.canonical($0)) } ?? true)
            }
        return unlisted.map { invite in
            UnifiedSession(
                id: Self.invitePrefix + invite.token, title: invite.displayLabel,
                lastUsed: dates.date(from: invite.createdAt) ?? .distantPast, hasKnownActivity: false,
                gitBranch: nil, messageCount: nil, projectName: nil, provider: nil, providerLabel: nil,
                machineName: nil,
                // The chat id the server files a mention under, so one for a
                // chat not yet joined marks this row.
                matchKeys: [invite.chatId].compactMap { $0 },
                cachedIsOpen: false, ripulSession: nil)
        }
    }

    /// The invitation rows the header's filters leave. They belong to no
    /// project, tag or group, so those filters hide them, as does a list of named chats.
    private var visibleInviteRows: [UnifiedSession] {
        guard !activeGroupFilter, activeProjectFilter == nil, activeTagFilter == nil, namedChatIds == nil else { return [] }
        let terms = SessionFamilies.searchQueryTerms(searchText)
        return inviteRows.filter { row in
            terms.isEmpty || terms.allSatisfy { row.title.lowercased().contains($0) }
        }
    }

    private func inviteRow(_ invite: RipulShareInvite, session: UnifiedSession) -> some View {
        let waiting = attention(for: session)
        let joined = invite.accepted == true
        return HStack(spacing: 12) {
            Image(systemName: waiting?.isMention == true ? "at.circle.fill" : "envelope.badge")
                .font(.ripulIcon(size: 16))
                .foregroundStyle(.ripul(.info))
                .frame(width: 28)
                .uiKitIdentifier("GlassSessionsList.inviteRow.icon")
            VStack(alignment: .leading, spacing: 2) {
                Text(invite.displayLabel)
                    .font(.ripul(.body, weight: waiting != nil || !joined ? .bold : .regular))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(1)
                    .uiKitIdentifier("GlassSessionsList.inviteRow.title")
                Text("\(joined ? "Shared" : "Invited") by \(invite.inviterName ?? "someone")")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .uiKitIdentifier("GlassSessionsList.inviteRow.inviter")
            }
            Spacer(minLength: 8)
            if joiningInviteToken == invite.token {
                ProgressView().controlSize(.small)
                    .uiKitIdentifier("GlassSessionsList.inviteRow.joining")
            } else {
                Text(joined ? "Open" : "Join")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.info))
                    .uiKitIdentifier("GlassSessionsList.inviteRow.action")
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    /// Join through the invitation and open the chat: the path the Invites
    /// panel took. Joining a chat already joined refocuses it.
    private func joinInvite(_ invite: RipulShareInvite) {
        guard joiningInviteToken == nil else { return }
        joiningInviteToken = invite.token
        inviteJoinError = nil
        Task {
            defer { joiningInviteToken = nil }
            let result = await bridge.joinShareLink(token: invite.token)
            guard let tabId = result.tabId else {
                inviteJoinError = result.error ?? "Couldn't join that chat."
                return
            }
            if let chatId = invite.chatId { PendingQuestionStore.shared.clearMentions(anyOf: [chatId]) }
            for tick in 0..<50 {
                if let tab = bridge.sessions.first(where: { $0.id == tabId || $0.sourceChatId == tabId }) {
                    callbacks.onFocusSession(tab)
                    await inviteManager?.fetchInvites()
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
                if tick % 5 == 4 { await bridge.fetchSessions() }
            }
            inviteJoinError = "Joined, but the chat hasn't appeared yet. Pull to refresh."
        }
    }

    /// Every id a row's chat is known by, for what the server names it by.
    /// A chat you were invited to is named by the owner's chat id, which only
    /// its tab knows. A row restored from the saved list has no tab attached,
    /// and while the machines' scan has not settled (a team Mac a member
    /// cannot scan) the list is never rebuilt to attach one, so the @ never
    /// showed (Alice, 16 October 2026). The live tab list always has it.
    private func attentionKeys(for session: UnifiedSession) -> [String] {
        attentionKeys(for: session, in: tabs)
    }

    private func attentionKeys(for session: UnifiedSession, in currentTabs: [ChatSession]) -> [String] {
        let readKeys = session.readStateKeys
        let hosts = hostIndex.hosts(for: readKeys, in: currentTabs)
        var keys = readKeys
        if let hostChatId = session.ripulSession?.hostChatId {
            keys.append(hostChatId)
        }
        if !hosts.isEmpty {
            keys.append(contentsOf: hosts)
        }
        return keys
    }

    /// The bridge's tabs as far as the list needs them: which there are, and
    /// what each is paired to and called. Not what they are doing: the web
    /// reports a streaming chat's size several times a second, and following
    /// `bridge.sessions` redrew every session list on each report, hidden or
    /// not, for each row's attention keys (docs/main-thread.md, rule 4).
    private var tabs: [ChatSession] {
        if listIsSeen { _ = bridge.tabIdentityRevision }
        return bridge.tabsUnobserved
    }

    private func attention(for session: UnifiedSession) -> PendingAgentQuestion? {
        attention(for: session, in: tabs)
    }

    private func attention(for session: UnifiedSession, in currentTabs: [ChatSession]) -> PendingAgentQuestion? {
        // Not read while nobody can see the list: each row's read made the
        // list's rows follow every question, so any change to one rebuilt all
        // of a hidden list's rows (Peter's Duo, 5 November 2026). Read again
        // when it is shown.
        guard listIsSeen else { return nil }
        // Unobserved: `ListOrderWatcher` observes the questions while the list can be seen.
        return PendingQuestionStore.shared.first(
            for: session,
            extraHosts: hostIndex.hosts(forSession: session, in: currentTabs),
            observed: false
        )
    }

    /// The sessions the header's filters and the search leave, in no order.
    private var matchingSessions: [UnifiedSession] {
        resolvedSearchMatches().sessions
    }

    /// Applies presentation/header filters and search, returning the retained sessions
    /// alongside each directly matching session's relevance tier (used to rank title
    /// matches ahead of repo/branch/body hits and auto-reveal matching children).
    private func resolvedSearchMatches() -> (sessions: [UnifiedSession], tiersById: [String: Int]) {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = unifiedSessions
        if case .only(let ids) = presentation {
            // Only the chats it names, never one the list only nests under them: a project's own chats.
            let named = Set(ids.map(UnifiedSession.canonicalKey))
            let currentTabs = tabs
            base = base.filter { session in
                attentionKeys(for: session, in: currentTabs).contains { named.contains(UnifiedSession.canonicalKey($0)) }
            }
        }
        // A picker leaves out what it may not pick: chats known by any of these ids.
        if case .picking(let excluding) = presentation, !excluding.isEmpty {
            let left = Set(excluding.map(UnifiedSession.canonicalKey))
            let currentTabs = tabs
            base = base.filter { session in
                !attentionKeys(for: session, in: currentTabs).contains { left.contains(UnifiedSession.canonicalKey($0)) }
            }
        }
        // Chats + project + tag filters (header dropdown & quick tags) — applied before
        // text search. Whenever a parent matches a filter, keep all of its descendants
        // so children under a matching branch are never filtered out.
        if activeGroupFilter {
            base = SessionFamilies.filterKeepingDescendants(in: base, placedUnder: placement(of:), where: isGroupChat)
        }
        if let project = activeProjectFilter {
            base = SessionFamilies.filterKeepingDescendants(in: base, placedUnder: placement(of:)) {
                $0.projectName == project
            }
        }
        if let tag = activeTagFilter {
            base = SessionFamilies.filterKeepingDescendants(in: base, placedUnder: placement(of:)) {
                $0.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame })
            }
        }
        var tiersById: [String: Int] = [:]
        let terms = SessionFamilies.searchQueryTerms(trimmed)
        if !terms.isEmpty {
            let preSearchPool = base
            let remoteReady = remoteSearch.map { $0.query.caseInsensitiveCompare(trimmed) == .orderedSame } ?? false
            let allowMessageHits = remoteReady && (remoteSearch?.includesMessages == true)
            let remoteHitIds: Set<String> = allowMessageHits ? Set(remoteSearch?.sessions.map(\.id) ?? []) : []
            let remoteHitUuids: Set<String> = allowMessageHits
                ? Set((remoteSearch?.sessions ?? []).map { UnifiedSession.cliUuid(for: $0.metadataKey) })
                : []

            for s in preSearchPool {
                let hasMessageHit = allowMessageHits && (
                    remoteSearch?.snippetsById[s.id] != nil
                    || remoteHitIds.contains(s.id)
                    || remoteHitUuids.contains(UnifiedSession.cliUuid(for: s.metadataKey))
                )
                if let tier = SessionFamilies.searchMatchTier(for: s, terms: terms, hasMessageHit: hasMessageHit) {
                    tiersById[s.id] = tier
                }
            }
            base = SessionFamilies.filterKeepingDescendants(in: preSearchPool, placedUnder: placement(of:)) { s in
                tiersById[s.id] != nil
            }
            // Merge live cross-Mac + D1 catalog hits (deduped by id and
            // canonical CLI UUID so rows already in `base` keep live state).
            if remoteReady, let remoteSearch, !remoteSearch.sessions.isEmpty {
                var seenIds = Set(base.map(\.id))
                var seenUuids = Set(base.map { UnifiedSession.cliUuid(for: $0.metadataKey) })
                var addedRemote = false
                for hit in remoteSearch.sessions {
                    if let project = activeProjectFilter, hit.projectName != project { continue }
                    if let tag = activeTagFilter,
                       !hit.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { continue }
                    if activeGroupFilter && !isGroupChat(hit) { continue }
                    guard let tier = SessionFamilies.searchMatchTier(for: hit, terms: terms, hasMessageHit: allowMessageHits) else { continue }
                    let uuid = UnifiedSession.cliUuid(for: hit.metadataKey)
                    guard !seenIds.contains(hit.id), !seenUuids.contains(uuid) else { continue }
                    seenIds.insert(hit.id)
                    seenUuids.insert(uuid)
                    tiersById[hit.id] = tier
                    base.append(hit)
                    addedRemote = true
                }
                if addedRemote {
                    let matchedIds = Set(base.map(\.id))
                    let combined = base + preSearchPool.filter { !matchedIds.contains($0.id) }
                    base = SessionFamilies.filterKeepingDescendants(in: combined, placedUnder: placement(of:)) {
                        matchedIds.contains($0.id)
                    }
                }
            }
        }
        return (base, tiersById)
    }

    /// Best-known "last active" time for a session. Checks (in order):
    /// 1. Live bridge events (ripulSession keys) — most current
    /// 2. Resolved session-id cache — survives cold start
    /// 3. Scanner file mtime (session.lastUsed) — fallback
    private func effectiveLastActive(
        for session: UnifiedSession,
        in currentTabs: [ChatSession]? = nil,
        observeRecency: Bool = true
    ) -> Date {
        // The map is unobserved storage: reading it here would otherwise make
        // every running chat's heartbeat re-sort (and re-render) the whole
        // list. Subscribe only to changes that can reorder it; rows track their
        // own time labels through per-chat cells.
        if observeRecency, followsRecency { _ = sessionStore.recencyRevision }
        var best = session.lastUsed
        if let ripul = session.ripulSession {
            if let t = sessionStore.lastActiveTimeByChatId[ripul.id] { best = max(best, t) }
            if let t = sessionStore.lastActiveTimeByChatId[ripul.sourceChatId] { best = max(best, t) }
        }
        for key in session.matchKeys {
            if let t = sessionStore.lastActiveTimeByChatId[key] { best = max(best, t) }
        }
        if let t = lastActiveBySessionId[session.id] { best = max(best, t) }
        if let t = PendingQuestionStore.shared.latestMentionAt(
            for: session,
            extraHosts: hostIndex.hosts(forSession: session, in: currentTabs ?? tabs)
        ) {
            best = max(best, t)
        }
        return best
    }

    /// Whether a reorder can show: not while the order is held (Home's Jump
    /// back in holds it while it is on screen, the list under the pointer) or
    /// nobody can see the list (a tab behind another, a chat over it). There
    /// each reorder re-sorted every chat for nothing: 152 runs of this body in
    /// the late frames of Home's frame-budget test without the scroll holds,
    /// four lists at a time, Home's and the hidden tabs' (5 November 2026). A
    /// list shown again re-reads the times as it draws.
    private var followsRecency: Bool {
        heldSessionOrder == nil && listIsSeen
    }

    /// Quantize effective last active to 30-second buckets for stable sorting.
    /// Sessions active within the same 30s window won't swap positions.
    private func sortBucket(
        for session: UnifiedSession,
        in currentTabs: [ChatSession]? = nil,
        observeRecency: Bool = true
    ) -> Int {
        Int(effectiveLastActive(for: session, in: currentTabs, observeRecency: observeRecency).timeIntervalSince1970 / 30)
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A picker's ticks are its host's to act on: it shows no batch actions.
    private var hasBatchSelection: Bool { isSelecting && !selectedSessionIds.isEmpty && !isPicking }

    /// Tick a chat's row, or untick it, starting select mode if it is off.
    private func toggleSelected(_ session: UnifiedSession) {
        if selectedSessionIds.contains(session.id) {
            selectedSessionIds.remove(session.id)
        } else {
            if !isSelecting {
                isSelecting = true
            }
            selectedSessionIds.insert(session.id)
        }
    }

    @ViewBuilder
    private var floatingActionBars: some View {
        if hasBatchSelection {
            ViewThatFits(in: .horizontal) {
                batchActionRow(showCounts: true, compact: false)
                batchActionRow(showCounts: true, compact: true)
                batchActionRow(showCounts: false, compact: true)
                batchActionRow(showCounts: false, compact: true, tagIconOnly: true)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
            #if os(iOS)
            // Reserve the buttons and their visual gap inside the List, but
            // count the navigation obstruction separately and only once.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionBarHeight = $0 }
            .modifier(MeasuredBottomPadding(clearance: actionBarNavigationClearance))
            #endif
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func batchActionRow(showCounts: Bool, compact: Bool, tagIconOnly: Bool = false) -> some View {
        let count = selectedSessionIds.count
        let movable = movableSelectedSessions
        let labelFont: Font = compact ? .ripul(.subheadline, weight: .medium) : .ripul(.body, weight: .medium) // theme-mapping: sized so Move To, Tag, Archive and Delete fit on one row on phones and narrow split panes
        let iconFont: Font = compact ? .ripulIcon(.subheadline, weight: .medium) : .ripulIcon(.body, weight: .medium) // theme-mapping: matches batch pill label size
        let hPad: CGFloat = compact ? 12 : 16
        let vPad: CGFloat = compact ? 9 : 10
        HStack(spacing: compact ? 8 : 12) {
            if cloudFeatures {
                Button {
                    guard !movable.isEmpty else { return }
                    placingSessions = PlacingSessions(sessions: movable, clearsSelection: true)
                } label: {
                    HStack(spacing: compact ? 5 : 6) {
                        Image(systemName: "folder")
                            .font(iconFont)
                            .uiKitIdentifier("GlassSessionsList.batch.moveIcon")
                        Text(showCounts ? "Move To (\(count))" : "Move To")
                            .font(labelFont)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .uiKitIdentifier("GlassSessionsList.batch.moveLabel")
                    }
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .contentShape(.capsule)
                }
                .uiKitIdentifier("SessionListScreen.batch.moveButton")
                .buttonStyle(.plain)
                .foregroundStyle(.ripul(accentOr: .info))
                .opacity(movable.isEmpty ? 0.45 : 1)
                .disabled(movable.isEmpty)
                .glassEffect(.clear.interactive(), in: .capsule)
            }

            if cloudFeatures {
                Button {
                    let sessions = selectedSessions
                    guard !sessions.isEmpty else { return }
                    taggingSessions = BatchTaggingSessions(sessions: sessions)
                } label: {
                    HStack(spacing: compact ? 5 : 6) {
                        Image(systemName: "tag")
                            .font(iconFont)
                            .uiKitIdentifier("GlassSessionsList.batch.tagIcon")
                        if !tagIconOnly {
                            Text(showCounts ? "Tag (\(count))" : "Tag")
                                .font(labelFont)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .uiKitIdentifier("GlassSessionsList.batch.tagLabel")
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .contentShape(.capsule)
                }
                .uiKitIdentifier("SessionListScreen.batch.tagButton")
                .buttonStyle(.plain)
                .foregroundStyle(.ripul(.accent))
                .glassEffect(.clear.interactive(), in: .capsule)
            }

            Button {
                showBatchArchiveConfirm = true
            } label: {
                HStack(spacing: compact ? 5 : 6) {
                    Image(systemName: "archivebox.fill")
                        .font(iconFont)
                        .uiKitIdentifier("GlassSessionsList.batch.archiveIcon")
                    Text(showCounts ? "Archive (\(count))" : "Archive")
                        .font(labelFont)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .uiKitIdentifier("GlassSessionsList.batch.archiveLabel")
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, vPad)
                .contentShape(.capsule)
            }
            .uiKitIdentifier("SessionListScreen.batch.archiveButton")
            .buttonStyle(.plain)
            .foregroundStyle(.ripul(.warning))
            .glassEffect(.clear.interactive(), in: .capsule)

            Button {
                showBatchDeleteConfirm = true
            } label: {
                HStack(spacing: compact ? 5 : 6) {
                    Image(systemName: "trash")
                        .font(iconFont)
                        .uiKitIdentifier("GlassSessionsList.batch.deleteIcon")
                    Text(showCounts ? "Delete (\(count))" : "Delete")
                        .font(labelFont)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .uiKitIdentifier("GlassSessionsList.batch.deleteLabel")
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, vPad)
                .contentShape(.capsule)
            }
            .uiKitIdentifier("SessionListScreen.batch.deleteButton")
            .buttonStyle(.plain)
            .foregroundStyle(.ripul(.danger))
            .glassEffect(.clear.interactive(), in: .capsule)
        }
    }

    /// Fresh/empty account state — no machines, no sessions, nothing loading,
    /// no pending invites, AND at least one successful machines fetch behind
    /// us. The empty agent screen surfaces the first-run onboarding cards here
    /// so a new user is guided to install the Mac companion app instead of
    /// staring at "No sessions found". Cached machines and sessions hydrate
    /// synchronously in SessionManager.init, and the fetch-resolution gate
    /// keeps "server unreachable" from masquerading as "new account", so
    /// returning users never hit this state.
    private var showOnboarding: Bool {
        hasResolvedMachines
            && machines.isEmpty
            && unifiedSessions.isEmpty
            && !isLoadingRemoteSessions
            && searchText.trimmingCharacters(in: .whitespaces).isEmpty
            && !embeddedOnboardingDismissed
    }

    /// Nothing to show yet and no successful fetch this install — we're still
    /// trying to reach the server (or offline). Returning users hit this on a
    /// cold launch with a cold cache + bad connectivity; show a neutral
    /// connecting state rather than first-run marketing cards.
    private var showConnectingPlaceholder: Bool {
        !hasResolvedMachines
            && machines.isEmpty
            && unifiedSessions.isEmpty
            && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The Invites panel — the host's injected one, else the SDK's own —
    /// handed this list's own open/dismiss actions so accepting an invite
    /// lands the user in the joined chat.
    /// `chats` false where the Sessions list is on screen: chat invitations
    /// are rows of that list (`visibleInviteRows`), so only team invitations
    /// stay above it. The first-run screens have no list and keep the panel.
    @ViewBuilder
    private func invitesSlot(chats: Bool = true) -> some View {
        let actions = InvitesSectionActions(
            openChat: { callbacks.onFocusSession($0) },
            dismissList: { onDismissSheet?() }
        )
        if let invitesSection {
            invitesSection(actions)
        } else if let inviteManager {
            #if os(iOS)
            RipulInvitesPanel(bridge: bridge, actions: actions, inviteManager: inviteManager, includesChatInvites: chats)
            #endif
        }
    }

    public var body: some View {
        let _ = ChatSlideProbe.markBody("GlassSessionsList") { Self._printChanges() }
        #if os(iOS) && DEBUG
        let _ = RipulChatLayerState.listHostHidden
            ? MainThreadSampler.count(listIsSeen ? "list.body.hiddenSeen" : "list.body.hiddenUnseen") : ()
        #endif
        let _: Void = {
            rowActions.onToggleStartedChats = { session, isClosed in
                toggleStartedChats(for: session, isClosed: isClosed)
            }
            rowActions.onSessionAction = { action, session in
                handleSessionAction(action, session: session)
            }
        }()
        // Share one filter/sort between rendering and host context. Publish at
        // this root, including when the list is empty or its panel is collapsed.
        // One layout for rendering and host context: folded chats are not
        // drawn, but a host may still be asked to open one by name.
        let families = sessionFamilies
        // In three parts, each checked by the compiler on its own. As one expression (the
        // panels and some twenty modifiers) the compiler gave it up on one Mac and not on
        // another: "unable to type-check this expression in reasonable time", in WAC's
        // simulator build of 0.7.165 on the MacBook, after it had built on the Mac Studio.
        if case .recent(let limit, let autoSort) = presentation {
            presentations(on: recentRows(families: families, limit: limit, autoSort: autoSort))
        } else if case .only = presentation {
            presentations(on: namedRows(families: families))
        } else if isPicking {
            // The panels in select mode from the start, without the full list's work on showing (`lifecycle`): no
            // chats woken, no invitations fetched. The ticked rows go to the host as they change.
            presentations(on: panels(families: families))
                .onAppear { if !isSelecting { isSelecting = true } }
                .onChange(of: selectedSessionIds) { _, ids in
                    onPickedSessionsChanged?(unifiedSessions.filter { ids.contains($0.id) })
                }
        } else {
            // A hundred, not the three Siri reads out: a host that resolves "open
            // the chat about X" can only choose from what it is told about, and at
            // three it could never reach the fourth row (measured 9 October 2026:
            // a chat on screen was passed to the agent as unknown). A host that
            // wants fewer takes a prefix.
            // An invitation is opened through Join, not the host's chat-id route.
            let listedSessions = Array(
                families.all.lazy
                    .filter { !$0.id.hasPrefix(Self.invitePrefix) }
                    .prefix(RipulListedSession.limit)
                    .map { RipulListedSession(id: $0.id, title: $0.title) }
            )
            presentations(on: lifecycle(on: panels(families: families), listedSessions: listedSessions))
        }
    }

    /// The list in each of its states: nothing yet, connecting, and the panels.
    private func panels(families: SessionFamilies) -> some View {
        ZStack(alignment: .bottom) {
            // The Invites panel is rendered in EVERY state below. An invited
            // guest with no machine and no chats yet is exactly the account
            // the onboarding/connecting branches describe, and the invite is
            // the only way they have into the app — hiding it behind "No
            // machines or sessions yet." left them with nothing to tap. The
            // panel renders nothing (and keeps polling) when there are no
            // invites, so it costs the first-run cards nothing.
            if showOnboarding {
                VStack(spacing: 16) {
                    invitesSlot()
                    if let emptyStateOverride {
                        emptyStateOverride()
                            .transition(.opacity)
                            .uiKitIdentifier("GlassSessionsList.onboarding")
                    } else {
                        Text("No machines or sessions yet.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .uiKitIdentifier("GlassSessionsList.onboarding")
                    }
                }
            } else if showConnectingPlaceholder {
                VStack(spacing: 16) {
                    invitesSlot()
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Connecting…")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                    .uiKitIdentifier("GlassSessionsList.connecting")
                }
            } else {
                VStack(spacing: 8) {
                    if showsMachinesPanel && !chatHostMachines.isEmpty {
                        machinesPanelSection
                            // Served before the greedy Sessions panel below.
                            // Without this the expanded body — now flexible, so
                            // that it can be compressed rather than overflow —
                            // is starved by the List's infinite appetite and
                            // opens as a sliver.
                            .layoutPriority(1)
                    }
                    if !isPicking { invitesSlot(chats: false) }
                    sessionsPanelSection(families: families)
                        .modifier(AdaptiveSessionRowDensity())
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                // Sessions fills the space below Machines and Invites.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Measure the space the stack actually has, so the machines
                // panel knows when it has to scroll rather than overflow (see
                // machinePanelCap). Read off the .infinity frame, not the
                // VStack: the frame's height is the container's regardless of
                // what the children do, so there is no feedback loop between
                // the ceiling and the height it is derived from. The top bar is
                // a safeAreaInset and the bottom insets below are applied
                // OUTSIDE this frame, so this is already net of both.
                .background {
                    if showsMachinesPanel { SessionsPanelStackHeightReader() }
                }
                // The glass reaches the display's curve (10pt), or aligns at
                // 24pt with the system vertical tab rail across all iPhone Duo
                // side-rail poses so list, composer, and rail share one baseline.
                // Home-indicator and tab-bar clearance stays INSIDE the scroller.
                .modifier(SessionsPanelBottomPadding())
                .ignoresSafeArea(edges: .bottom)
                .onPreferenceChange(SessionsPanelStackHeightKey.self) { height in
                    // Never more than the window is tall. With the phone on its
                    // side this frame is not held to the container: it takes its
                    // content's height, the ceiling below is half of that, the
                    // machine panel grows to the ceiling, and the next pass
                    // measures a taller frame. On 11 October 2026 that ran away
                    // 43 points a pass (5,953 on a 440-point screen), redrawing
                    // the whole list each time: one core at 100% for as long as
                    // the phone stayed turned, and the heat Peter reported.
                    let bounded = min(height, Self.windowHeight() ?? height)
                    if bounded != panelStackHeight { panelStackHeight = bounded }
                }
                .onChange(of: panelStackHeight) { _, height in
                    RipulLog.log("[SOLOPANEL] panelStack=\(Int(height)) "
                        + "cap=\(machinePanelCap.map { String(Int($0)) } ?? "nil")")
                }
            }

            floatingActionBars
        }
    }

    /// What the list does as it appears and as its sessions change.
    private func lifecycle<Content: View>(on content: Content, listedSessions: [RipulListedSession]) -> some View {
        content
        #if os(iOS)
        // Measure the unpadded host, not the moving buttons. This also works
        // when a native tab host or a sheet has already consumed the inset.
        // The reader reads the bar itself: read here, every move of the bar
        // redrew every row of the list.
        .background(SessionsScrollBoundsReader(gap: 0) { [actionBarNavigationClearance] in
            actionBarNavigationClearance.set($0)
        })
        #endif
        .animation(.easeInOut(duration: 0.25), value: showOnboarding)
        .animation(.easeInOut(duration: 0.25), value: showConnectingPlaceholder)
        .animation(.easeInOut(duration: 0.25), value: hasBatchSelection)
        .onAppear {
            machinesExpanded = storedMachinesExpanded
            if !isSearching && activeTagFilter == nil && activeProjectFilter == nil && !activeGroupFilter {
                onListedSessionsChanged?(listedSessions)
            }
        }
        // Fetch from a stable visible ancestor. A zero-height placeholder in
        // the panel stack still adds VStack spacing on both sides of it.
        .task {
            if invitesSection == nil { await inviteManager?.fetchInvites() }
        }
        .onChange(of: listedSessions) { _, rows in
            if !isSearching && activeTagFilter == nil && activeProjectFilter == nil && !activeGroupFilter {
                onListedSessionsChanged?(rows)
            }
        }
        .onChange(of: activeTagFilter, initial: true) { _, newTag in
            onActiveTagFilterChanged?(newTag)
        }
        .onChange(of: machinesExpanded) { _, new in storedMachinesExpanded = new }
        // Drop a stale query when the list shrinks below the search threshold.
        // This used to be a `Color.clear.onAppear { searchText = "" }` sitting
        // in the panel body — a state write during body evaluation, which is
        // both a SwiftUI hazard and invisible at the call site.
        .onChange(of: unifiedSessions.count) { _, count in
            if count <= 12 && !searchText.isEmpty { searchText = "" }
        }
        .onChange(of: tabs.count) { _, _ in quickLaunchLoading = nil }
        // Read membership when the list becomes visible or returns to the
        // foreground. Row count changes do not invalidate membership.
        .modifier(GroupChatMembershipRefresh(listedInvites: listedInvites) {
            await refreshGroupChats()
        })
        // The first chats' server objects wake when the list shows or the app comes back.
        .modifier(ChatPrewarmOnShow { [bridge, unifiedSessions] in
            guard NativeChatPerformance.isEnabled(.prewarmListedChats) else { return }
            var ids: [String] = []
            for row in listedSessions.prefix(8) {
                if let wake = unifiedSessions.first(where: { $0.id == row.id })?.wakeChatId { ids.append(wake) }
                if ids.count == 5 { break }
            }
            bridge.prewarmSessions(ids)
        })
        .onReceive(NotificationCenter.default.publisher(for: QuickLaunchPreferences.didChangeNotification)) { _ in
            quickLaunchRevision &+= 1
        }
        // NOTE: the new-chat target folder deliberately no longer tracks
        // `selectedProjectPath`. That is the view filter; new work follows the
        // app working directory. `selectedProjectPath` survives
        // because the Folders panel still re-roots to the filtered project,
        // which is a view concern and correctly stays one.
    }

    /// The dialogs and sheets the list presents.
    /// Developer builds show the outcome of a "Make Cold" row action.
    @ViewBuilder
    private func makeColdAlert<Content: View>(on content: Content) -> some View {
        #if DEBUG
        content.ripulAlert("Make Cold", isPresented: Binding(
            get: { makeColdResult != nil },
            set: { if !$0 { makeColdResult = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(makeColdResult ?? "")
        }
        #else
        content
        #endif
    }

    /// A chat to archive, and the chats under it that can go with it.
    private struct ArchivingFamily {
        let session: UnifiedSession
        let started: [UnifiedSession]
        /// How many of them are mid-turn, said before they are put away.
        let working: Int
    }

    /// Archives a chat. One that has started others asks first whether they
    /// go with it: left behind, they stand in the list with no chat above them.
    private func archive(_ session: UnifiedSession) {
        // Every chat, not what a search or filter leaves: a started chat that
        // does not match is still this chat's.
        let started = (everyFamily.under[session.id] ?? []).filter { !$0.isSharedGuest }
        guard !started.isEmpty else { return onArchiveUnifiedSession(session) }
        archivingFamily = ArchivingFamily(session: session, started: started,
                                          working: started.filter { sessionStore.isRunning($0) }.count)
    }

    private func presentations<Content: View>(on content: Content) -> some View {
        makeColdAlert(on: content)
        .background {
            ListOrderWatcher(store: sessionStore, visibility: visibility, recencyOrders: heldSessionOrder == nil) {
                orderTick &+= 1
            }

        }
        .onChange(of: closedFamilies) { _, closed in
            // After the drawer (0.3 s), and only the last of quick toggles.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if closedFamilies == closed, storedClosedFamilies != closed { storedClosedFamilies = closed }
            }
        }
        // A family opened or closed in the other list showing it (Home's and the
        // Agents screen's are both mounted), so the two agree.
        .onChange(of: storedClosedFamilies) { _, stored in
            if closedFamilies != stored { closedFamilies = stored }
        }
        .ripulConfirmationDialog(
            archivingFamily.map { "Archive “\($0.session.title)”?" } ?? "",
            isPresented: Binding(get: { archivingFamily != nil }, set: { if !$0 { archivingFamily = nil } }),
            titleVisibility: .visible,
            presenting: archivingFamily
        ) { family in
            let count = family.started.count
            Button("Archive With the \(count) Chat\(count == 1 ? "" : "s") Under It", role: .destructive) {
                // The started chats first, deepest first, so the chat itself is the last to go.
                onBatchArchive(family.started.reversed() + [family.session])
            }
            Button("Archive This Chat Only") { onArchiveUnifiedSession(family.session) }
            Button("Cancel", role: .cancel) {}
        } message: { family in
            let count = family.started.count
            Text("\(count) chat\(count == 1 ? " is" : "s are") under it in the list."
                 + (family.working == 0 ? "" : " \(family.working) of them \(family.working == 1 ? "is" : "are") working."))
        }
        .ripulConfirmationDialog("Archive \(selectedSessionIds.count) sessions?", isPresented: $showBatchArchiveConfirm, titleVisibility: .visible) {
            Button("Archive \(selectedSessionIds.count) Sessions", role: .destructive) {
                let sessions = selectedSessions
                isSelecting = false
                selectedSessionIds.removeAll()
                onBatchArchive(sessions)
            }
            Button("Cancel", role: .cancel) {}
        }
        .ripulConfirmationDialog("Delete \(selectedSessionIds.count) sessions?", isPresented: $showBatchDeleteConfirm, titleVisibility: .visible) {
            Button("Delete \(selectedSessionIds.count) Sessions", role: .destructive) {
                let sessions = selectedSessions
                isSelecting = false
                selectedSessionIds.removeAll()
                onBatchDelete(sessions)
            }
            Button("Cancel", role: .cancel) {}
        }
        .ripulConfirmationDialog("Leave this chat?", isPresented: Binding(
            get: { leavingInvitedSession != nil },
            set: { if !$0 { leavingInvitedSession = nil } }
        ), titleVisibility: .visible) {
            Button("Leave Chat", role: .destructive) {
                if let session = leavingInvitedSession { onLeaveInvitedUnifiedSession(session) }
                leavingInvitedSession = nil
            }
            Button("Cancel", role: .cancel) { leavingInvitedSession = nil }
        } message: {
            Text("You will need a new invitation to join again.")
        }
        .ripulSheet(isPresented: Binding(
            get: { presentedContent != nil },
            set: { if !$0 { presentedContent = nil } }
        )) {
            if let content = presentedContent {
                SessionContentSheet(content: content.content, fileName: content.fileName)
            }
        }
        .ripulSheet(item: $placingSessions) { placing in
            // None of the chats being moved, and nothing under any of them: that would make a ring.
            let every = everyFamily
            let ids = placing.sessions.map(\.id)
            let hasNested = placing.sessions.contains { every.above[$0.id] != nil }
            PutUnderSheet(
                sessions: placing.sessions,
                candidates: unifiedSessions
                    .filter { !$0.isSharedGuest && every.canPlace(ids, under: $0.id) }
                    .sorted { $0.lastUsed > $1.lastUsed },
                onMoveToTopLevel: hasNested ? {
                    placeSessions(placing.sessions, under: nil, byItself: true)
                    if placing.clearsSelection {
                        isSelecting = false
                        selectedSessionIds.removeAll()
                    }
                } : nil
            ) { parent in
                placeSessions(placing.sessions, under: parent, byItself: false)
                if placing.clearsSelection {
                    isSelecting = false
                    selectedSessionIds.removeAll()
                }
            }
        }
        .ripulSheet(item: $taggingSession) { session in
            SessionTagsEditor(session: session, suggestions: recentTags) { newTags in
                taggingSession = nil
                Task {
                    await bridge.setSessionTags(sessionId: session.metadataKey, tags: newTags)
                    if let onRefresh { await onRefresh() }
                }
            }
        }
        .ripulSheet(item: $taggingSessions) { batch in
            BatchSessionTagsEditor(sessions: batch.sessions, suggestions: recentTags) { added, removed in
                taggingSessions = nil
                isSelecting = false
                selectedSessionIds.removeAll()
                Task {
                    await applyBatchTags(added: added, removed: removed, to: batch.sessions)
                    if let onRefresh { await onRefresh() }
                }
            }
        }
        .ripulSheet(item: $iconPickerSession) { session in
            SessionIconPicker(
                sessionTitle: session.title,
                currentIcon: sessionStore.customIcon(anyOf: session.readStateKeys)
            ) { newIcon in
                bridge.setSessionIcon(newIcon, session)
            }
        }
    }

    /// Distinct tags the user has used, ordered by the most-recently-active
    /// session carrying each — powers the "Recent Tags" picker in the editor.
    private var recentTags: [String] { filterMetadata.availableTags }

    /// Merge a batch tag edit into each session's own tags. Tags only some of
    /// the selected sessions had are left alone, and machine-written internal
    /// tags are always kept.
    private func applyBatchTags(added: [String], removed: [String], to sessions: [UnifiedSession]) async {
        for session in sessions {
            let final = BatchSessionTagsEditor.mergedTags(existing: session.tags, added: added, removed: removed)
            guard final != session.tags else { continue }
            await bridge.setSessionTags(sessionId: session.metadataKey, tags: final)
        }
    }

    /// Apply a single quick tag from the header row to every selected session
    /// and leave select mode, matching the other batch actions.
    private func applyQuickTagToSelectedSessions(_ tag: String) {
        let sessions = selectedSessions
        guard !sessions.isEmpty else { return }
        isSelecting = false
        selectedSessionIds.removeAll()
        Task {
            await applyBatchTags(added: [tag], removed: [], to: sessions)
            if let onRefresh { await onRefresh() }
        }
    }

    private var selectedSessions: [UnifiedSession] {
        guard !selectedSessionIds.isEmpty else { return [] }
        var seen = Set<String>()
        var result: [UnifiedSession] = []
        for session in filteredSessions + unifiedSessions where selectedSessionIds.contains(session.id) {
            if seen.insert(session.id).inserted {
                result.append(session)
            }
        }
        return result
    }

    private var movableSelectedSessions: [UnifiedSession] {
        selectedSessions.filter { !$0.isSharedGuest }
    }

    private func handleSessionAction(_ action: SessionRowAction, session: UnifiedSession) {
        switch action.behavior {
        case .showContent:
            let content = action.data["content"] ?? ""
            let title = action.data["title"] ?? "Content"
            presentedContent = (content: content, fileName: title)
        case .focusSession:
            onOpenUnifiedSession(session)
        case .postToWeb:
            onOpenUnifiedSession(session)
        }
    }
}

/// Each tab's host chat id, by the ids the tab goes by: what the session list
/// adds to a row's attention keys for a chat you were invited to.
///
/// Built again only when the bridge's tabs change. Scanning every tab for
/// every row, on every rebuild of the list and once more per row for each
/// waiting question, filled the main thread as Peter's phone went serious:
/// `attentionKeys` in 29% of the main thread's samples, the list rebuilt 25
/// times a minute, 46-56% of a core (20 October 2026).
@MainActor
final class SessionHostIndex {
    private var tabs: [ChatSession] = []
    private var hostsByKey: [String: [String]] = [:]

    private func sync(_ sessions: [ChatSession]) {
        // `==` on arrays answers at once for the same storage, which is what
        // the bridge hands back until its tabs change. The storage is kept
        // either way, so an equal list in new storage is compared once.
        if sessions != tabs {
            var index: [String: [String]] = [:]
            for tab in sessions {
                guard let host = tab.hostChatId else { continue }
                index[tab.id, default: []].append(host)
                if tab.sourceChatId != tab.id { index[tab.sourceChatId, default: []].append(host) }
            }
            hostsByKey = index
        }
        tabs = sessions
    }

    func hosts(for keys: [String], in sessions: [ChatSession]) -> [String] {
        sync(sessions)
        guard !hostsByKey.isEmpty else { return [] }
        var result: [String] = []
        for key in keys {
            guard let found = hostsByKey[key] else { continue }
            for host in found where !result.contains(host) {
                result.append(host)
            }
        }
        return result
    }

    func hosts(forSession session: UnifiedSession, in sessions: [ChatSession]) -> [String] {
        sync(sessions)
        guard !hostsByKey.isEmpty else { return [] }
        var result: [String] = []
        session.forEachReadStateKey { key in
            guard let found = hostsByKey[key] else { return }
            for host in found where !result.contains(host) {
                result.append(host)
            }
        }
        return result
    }
}

/// What is waiting on you, beside the panel's title: a count that opens the
/// Waiting on You screen, to answer each one without opening its chat
/// (WaitingOnYou.swift; Peter, 30 October 2026: "a question mark icon on the
/// agent's screen will pop that screen"). Held, it also filters the list to
/// those chats, and it fills, with a tick, while it does; a tap then ends
/// the filter. Select's size, at the other end of the row.
///
/// What orders a session list's rows (recency, a chat working or asking, pinned chats,
/// mentions), observed here while the list can be seen and passed on as a tick, never
/// in the list's own body. A body last drawn while seen kept observing them after the
/// list went behind an open chat (seen-ness is not observed), and the next heartbeat of
/// any chat drew the whole hidden list again, 92 ms of a fling on an iPhone 17 Pro Max
/// (12 November 2026). Here a stale observation costs this empty view, which reads
/// `isSeen` as it is now and then observes nothing.
private struct ListOrderWatcher: View {
    let store: SessionListStore
    let visibility: SessionListVisibility?
    /// False while the list holds its order (Home's rows): recency then changes nothing.
    let recencyOrders: Bool
    let onChange: () -> Void
    /// This list's own key for `ChatSlideProbe.afterSlide`: Home's list and the Agents
    /// screen's are both mounted, and with one key a tick of one would replace the other's.
    @State private var holdKey = "sessionList.order.\(UUID().uuidString)"

    private struct Token: Equatable {
        var recency: Int
        var working: Int
        var pinned: Set<String>
        var mentions: Int
        var questions: Int
    }

    var body: some View {
        let questionStore = PendingQuestionStore.shared
        let token: Token? = visibility?.isSeen ?? true
            ? Token(recency: recencyOrders ? store.recencyRevision : -1,
                    working: store.workingOrAskingRevision,
                    pinned: store.pinnedChatKeys,
                    mentions: questionStore.mentionActivityRevision,
                    // Observed through `questions`; its revision moves with each change.
                    questions: { _ = questionStore.questions; return questionStore.questionsRevision }())
            : nil
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // A change while seen. Shown again, the list arranges itself with the
            // values as they are; a tick then would draw it twice in the swipe back.
            // Not under the finger: a chat starting or ending a turn, a question or
            // a mention reorders the rows, and can bring a chat out of its family's
            // fold, so like recency (`SessionListStore.recencyMayHaveChanged`) it
            // waits for a slide or scroll to rest, a burst as one. It did not, and
            // with agents working each tick redrew Home's Jump back in mid-fling,
            // 57-92 ms frames on an iPhone 15 Pro Max (12 November 2026).
            .onChange(of: token) { old, new in
                if old != nil, new != nil { ChatSlideProbe.afterSlide(holdKey, onChange) }
            }
    }
}

/// Header strip for the agents panel: first-class native tag filter tabs
/// ("All" plus the top 5 most common tags), expanding to fill the available
/// horizontal space beside Select and scrolling cleanly if tags overflow.
///
/// While rows are selected in select mode, tapping a tag pill applies that
/// tag to the selected rows instead of filtering. While an agent row is being
/// dragged, the tag pills enlarge into drop targets that tag the dragged
/// row(s).
@available(iOS 26.0, macOS 26.0, *)
struct SessionsHeaderLozenges: View {
    let topTags: [String]
    let activeTag: String?
    var isApplyingToSelection: Bool = false
    var appliedToAllSelectedTags: Set<String> = []
    var isDragTargetMode: Bool = false
    let onSelectTagFilter: (String?) -> Void
    var onApplyTag: ((String) -> Void)? = nil
    var onDropToTag: ((String, String) -> Void)? = nil
    var onDragSessionEnded: (() -> Void)? = nil
    var onTabBarHeightChange: ((CGFloat) -> Void)? = nil
    var onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil

    @State private var dropTargetState = SessionQuickTagFilters.DragDropTargetState()
    #if !os(iOS)
    @State private var availableWidth: CGFloat = 0
    #endif

    private var showsInteractiveChips: Bool {
        (isDragTargetMode || isApplyingToSelection) && !topTags.isEmpty
    }

    private var filterTabTags: [String] {
        SessionQuickTagFilters.tabTags(topTags: topTags, activeTag: activeTag)
    }

    var body: some View {
        let tabTags = filterTabTags
        if showsInteractiveChips || !tabTags.isEmpty {
            Group {
                if showsInteractiveChips {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: isDragTargetMode ? 8 : 6) {
                            ForEach(topTags, id: \.self) { tag in
                                let alreadyOnAllSelected = isApplyingToSelection
                                    && appliedToAllSelectedTags.contains(tag.lowercased())
                                let isTargeted = isDragTargetMode && dropTargetState.isTargeted(tag)
                                let isDimmed = dropTargetState.isDimmed(tag, isDragTargetMode: isDragTargetMode)
                                SessionTagQuickFilterChip(
                                    tag: tag,
                                    isSelected: false,
                                    isApplyingToSelection: isApplyingToSelection,
                                    alreadyOnAllSelected: alreadyOnAllSelected,
                                    isDragTarget: isDragTargetMode,
                                    isDropTargeted: isTargeted,
                                    isDimmedForDrag: isDimmed,
                                    onDropTargetChanged: { targeted in
                                        if targeted {
                                            dropTargetState.enter(tag)
                                        } else {
                                            dropTargetState.exit(tag)
                                        }
                                    },
                                    onDropPayload: onDropToTag.map { handler in { carried in handler(carried, tag) } },
                                    onDragSessionEnded: {
                                        dropTargetState.reset()
                                        onDragSessionEnded?()
                                    }
                                ) {
                                    onApplyTag?(tag)
                                }
                                .zIndex(isTargeted ? 10 : 0)
                            }
                        }
                        .padding(.vertical, isDragTargetMode ? 8 : 2)
                        .padding(.horizontal, isDragTargetMode ? 8 : 0)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .scrollEdgeEffectHidden(true, for: .all)
                } else {
                    #if os(iOS)
                    SessionTagFilterTabs(
                        tabTags: tabTags,
                        activeTag: activeTag,
                        onSelectTagFilter: onSelectTagFilter,
                        onTabWidthsChange: onTabWidthsChange
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        onTabBarHeightChange?(height)
                    }
                    .padding(.vertical, 2)
                    #else
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            SessionTagFilterTabs(
                                tabTags: tabTags,
                                activeTag: activeTag,
                                availableWidth: availableWidth,
                                onSelectTagFilter: onSelectTagFilter
                            )
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                onTabBarHeightChange?(height)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        if abs(availableWidth - width) >= 0.25 {
                            availableWidth = width
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .scrollEdgeEffectHidden(true, for: .all)
                    #endif
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .animation(.spring(duration: 0.22, bounce: 0.18), value: isDragTargetMode)
            .onChange(of: isDragTargetMode) { _, active in
                if !active { dropTargetState.reset() }
            }
            .uiKitIdentifier("GlassSessionsList.tagQuickFilters")
        }
    }
}

/// First-class native segmented tabs for filtering agents by tag ("All" plus
/// the top tags). Uses `UISegmentedControl` with content-apportioned segment
/// widths on iOS / Catalyst, filling the available horizontal header width
/// when all tabs fit and scrolling smoothly when they overflow; falls back to
/// SwiftUI's segmented `Picker` on macOS.
@available(iOS 26.0, macOS 26.0, *)
struct SessionTagFilterTabs: View {
    let tabTags: [String]
    let activeTag: String?
    var availableWidth: CGFloat = 0
    let onSelectTagFilter: (String?) -> Void
    var onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil

    private var titles: [String] {
        [SessionQuickTagFilters.allTabTitle] + tabTags.map(SessionQuickTagFilters.label(for:))
    }

    private var selectedIndex: Int {
        SessionQuickTagFilters.selectedTabIndex(activeTag: activeTag, in: tabTags)
    }

    var body: some View {
        #if os(iOS)
        SessionTagSegmentedControl(
            titles: titles,
            selectedIndex: selectedIndex,
            availableWidth: availableWidth,
            onSelectIndex: { index in
                onSelectTagFilter(SessionQuickTagFilters.tagFilter(forTabIndex: index, in: tabTags))
            },
            onTabWidthsChange: onTabWidthsChange
        )
        #else
        Picker("Filter by tag", selection: Binding(
            get: { selectedIndex },
            set: { index in
                onSelectTagFilter(SessionQuickTagFilters.tagFilter(forTabIndex: index, in: tabTags))
            }
        )) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Text(title).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(minWidth: availableWidth > 0 ? availableWidth : nil)
        .fixedSize(horizontal: availableWidth <= 0, vertical: true)
        .accessibilityLabel("Filter by tag")
        .uiKitIdentifier("GlassSessionsList.tagQuickFilters.tabs")
        #endif
    }
}

#if os(iOS)
/// Horizontal scroll container around `UISegmentedControl` for tag filter tabs.
/// Expands the segmented control to fill its viewport when all tabs fit (keeping
/// `clipsToBounds = false` and `cornerRadius = 0` so there is zero offscreen
/// `roundedClip` pass and iOS 26 Liquid Glass thumb optics stay unclipped), and
/// enables horizontal scrolling with a matching capsule clip only while segments
/// overflow the viewport — preventing a sharp rectangular right edge on narrow
/// headers such as closed Duo portrait.
@available(iOS 26.0, *)
final class SessionTagSegmentedScrollView: UIScrollView {
    let control = UISegmentedControl()
    var onLayoutWidthChanged: ((CGFloat) -> Void)?
    var onWidthsChanged: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)?
    private var lastReportedLayoutWidth: CGFloat = 0
    private var lastReportedViewportWidth: CGFloat = 0
    private var lastReportedNaturalWidth: CGFloat = 0
    private var widthsNotificationScheduled = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        bounces = true
        delaysContentTouches = false
        canCancelContentTouches = true
        contentInsetAdjustmentBehavior = .never
        topEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true
        backgroundColor = .clear
        clipsToBounds = false

        control.apportionsSegmentWidthsByContent = true
        control.accessibilityLabel = "Filter by tag"
        control.accessibilityIdentifier = "GlassSessionsList.tagQuickFilters.tabs"
        addSubview(control)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }

    var naturalControlSize: CGSize {
        let intrinsic = control.intrinsicContentSize
        let fallback = control.sizeThatFits(.zero)
        let width = ceil((intrinsic.width != UIView.noIntrinsicMetric && intrinsic.width > 0)
            ? intrinsic.width
            : fallback.width)
        let height = ceil((intrinsic.height != UIView.noIntrinsicMetric && intrinsic.height > 0)
            ? intrinsic.height
            : fallback.height)
        return CGSize(width: width, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let viewportWidth = bounds.width
        let viewportHeight = bounds.height
        guard viewportWidth > 0, viewportHeight > 0 else { return }

        if abs(lastReportedLayoutWidth - viewportWidth) >= 0.5 {
            lastReportedLayoutWidth = viewportWidth
            onLayoutWidthChanged?(viewportWidth)
        }

        let naturalWidth = naturalControlSize.width
        if abs(lastReportedViewportWidth - viewportWidth) >= 0.5
            || abs(lastReportedNaturalWidth - naturalWidth) >= 0.5 {
            lastReportedViewportWidth = viewportWidth
            lastReportedNaturalWidth = naturalWidth
            if !widthsNotificationScheduled {
                widthsNotificationScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.widthsNotificationScheduled = false
                    self.onWidthsChanged?(self.lastReportedViewportWidth, self.lastReportedNaturalWidth)
                }
            }
        }
        let contentWidth = max(naturalWidth, viewportWidth)
        let targetFrame = CGRect(x: 0, y: 0, width: contentWidth, height: viewportHeight)
        if control.frame != targetFrame {
            control.frame = targetFrame
        }
        let targetContentSize = CGSize(width: contentWidth, height: viewportHeight)
        if contentSize != targetContentSize {
            contentSize = targetContentSize
        }

        let overflows = contentWidth > viewportWidth + 0.5
        if isScrollEnabled != overflows {
            isScrollEnabled = overflows
        }
        let maxOffsetX = max(0, contentWidth - viewportWidth)
        if contentOffset.x > maxOffsetX {
            contentOffset.x = maxOffsetX
        }

        if overflows {
            let radius = viewportHeight / 2
            if !clipsToBounds { clipsToBounds = true }
            if layer.cornerCurve != .continuous { layer.cornerCurve = .continuous }
            if abs(layer.cornerRadius - radius) >= 0.25 { layer.cornerRadius = radius }
        } else {
            if clipsToBounds { clipsToBounds = false }
            if layer.cornerRadius != 0 { layer.cornerRadius = 0 }
        }
    }
}

@available(iOS 26.0, *)
struct SessionTagSegmentedControl: UIViewRepresentable {
    let titles: [String]
    let selectedIndex: Int
    var availableWidth: CGFloat = 0
    let onSelectIndex: (Int) -> Void
    var onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let maxSegmentWidth: CGFloat = 140
    private static let horizontalTitlePadding: CGFloat = 24
    private static let minUncappedRowWidth: CGFloat = 320

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectIndex: onSelectIndex)
    }

    func makeUIView(context: Context) -> SessionTagSegmentedScrollView {
        let scrollView = SessionTagSegmentedScrollView()
        let coordinator = context.coordinator
        scrollView.control.addTarget(
            coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        scrollView.onLayoutWidthChanged = { [weak scrollView, weak coordinator] width in
            guard let scrollView, let coordinator else { return }
            coordinator.applyWidthCapsIfNeeded(
                on: scrollView.control,
                availableWidth: width,
                force: false
            )
        }
        scrollView.onWidthsChanged = onTabWidthsChange
        sync(scrollView, coordinator: coordinator)
        return scrollView
    }

    func updateUIView(_ uiView: SessionTagSegmentedScrollView, context: Context) {
        context.coordinator.onSelectIndex = onSelectIndex
        uiView.onWidthsChanged = onTabWidthsChange
        sync(uiView, coordinator: context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SessionTagSegmentedScrollView, context: Context) -> CGSize? {
        let natural = uiView.naturalControlSize
        let idealWidth = max(natural.width, availableWidth)
        let width: CGFloat
        if let proposed = proposal.width {
            width = proposed.isFinite ? max(0, proposed) : idealWidth
        } else {
            width = idealWidth
        }
        return CGSize(width: width, height: natural.height)
    }

    private func sync(_ scrollView: SessionTagSegmentedScrollView, coordinator: Coordinator) {
        let control = scrollView.control
        let titlesChanged = coordinator.currentTitles != titles
        let typeSizeChanged = coordinator.currentDynamicTypeSize != dynamicTypeSize
        let effectiveWidth = scrollView.bounds.width > 0 ? scrollView.bounds.width : availableWidth

        if titlesChanged {
            coordinator.currentTitles = titles
            control.removeAllSegments()
            for (index, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: index, animated: false)
            }
        }
        if titlesChanged || typeSizeChanged {
            coordinator.currentDynamicTypeSize = dynamicTypeSize
        }
        let widthsUpdated = coordinator.applyWidthCapsIfNeeded(
            on: control,
            availableWidth: effectiveWidth,
            force: titlesChanged || typeSizeChanged
        )
        if titlesChanged || widthsUpdated {
            scrollView.setNeedsLayout()
        }
        let target = (0..<titles.count).contains(selectedIndex)
            ? selectedIndex
            : UISegmentedControl.noSegment
        if control.selectedSegmentIndex != target {
            control.selectedSegmentIndex = target
        }
    }

    final class Coordinator: NSObject {
        var currentTitles: [String] = []
        var currentDynamicTypeSize: DynamicTypeSize?
        var currentShouldCapLongSegments: Bool?
        var onSelectIndex: (Int) -> Void

        init(onSelectIndex: @escaping (Int) -> Void) {
            self.onSelectIndex = onSelectIndex
        }

        @discardableResult
        func applyWidthCapsIfNeeded(
            on control: UISegmentedControl,
            availableWidth: CGFloat,
            force: Bool
        ) -> Bool {
            let font = UIFont.ripul(.footnote, weight: .semibold)
            let estimatedWidths = currentTitles.map {
                ceil(($0 as NSString).size(withAttributes: [.font: font]).width)
                    + SessionTagSegmentedControl.horizontalTitlePadding
            }
            let totalEstimated = estimatedWidths.reduce(0, +)
            let shouldCapLongSegments = totalEstimated
                > max(availableWidth, SessionTagSegmentedControl.minUncappedRowWidth)
            let capChanged = currentShouldCapLongSegments != shouldCapLongSegments
            guard force || capChanged else { return false }
            currentShouldCapLongSegments = shouldCapLongSegments
            for (index, estimated) in estimatedWidths.enumerated() {
                let capped = (shouldCapLongSegments && estimated > SessionTagSegmentedControl.maxSegmentWidth)
                    ? SessionTagSegmentedControl.maxSegmentWidth
                    : 0
                control.setWidth(capped, forSegmentAt: index)
            }
            control.invalidateIntrinsicContentSize()
            return true
        }

        @objc func valueChanged(_ sender: UISegmentedControl) {
            onSelectIndex(sender.selectedSegmentIndex)
        }
    }
}
#endif

/// One tag pill shown on the agents panel header row in select-apply or
/// drag-to-tag mode, matching `GlassSelectButton` in height and pill chrome.
/// Enlarges into a drop target while an agent row is being dragged, and pops
/// to solid accent in front of the drag when actively accepting a drop.
@available(iOS 26.0, macOS 26.0, *)
struct SessionTagQuickFilterChip: View {
    let tag: String
    let isSelected: Bool
    var isApplyingToSelection: Bool = false
    var alreadyOnAllSelected: Bool = false
    var isDragTarget: Bool = false
    var isDropTargeted: Bool = false
    var isDimmedForDrag: Bool = false
    var onDropTargetChanged: ((Bool) -> Void)? = nil
    var onDropPayload: ((String) -> Void)? = nil
    var onDragSessionEnded: (() -> Void)? = nil
    let action: () -> Void

    private var highlighted: Bool { isSelected || isApplyingToSelection || isDragTarget }

    var body: some View {
        Button(action: action) {
            HStack(spacing: isDragTarget ? 5 : 3) {
                if isDragTarget {
                    Image(systemName: isDropTargeted ? "tag.fill" : "tag")
                        .font(.ripulIcon(.caption, weight: .semibold))
                } else if isApplyingToSelection {
                    Image(systemName: alreadyOnAllSelected ? "checkmark" : "plus")
                        .font(.ripulIcon(.caption2, weight: .semibold))
                }
                Text(SessionQuickTagFilters.label(for: tag))
                    .font(.ripul(isDragTarget ? .subheadline : .caption, weight: highlighted ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isDragTarget ? 180 : 140)
            }
            .foregroundStyle(.ripul(foregroundRole))
            .padding(.horizontal, isDragTarget ? 14 : 8)
            .padding(.vertical, isDragTarget ? 10 : 4)
            .background(
                .ripul(highlighted ? .accent : .textSecondary).opacity(backgroundOpacity),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    .ripul(borderRole).opacity(borderOpacity),
                    lineWidth: isDropTargeted ? 1.5 : (isDragTarget ? 1.5 : 1)
                )
            )
            .shadow(
                color: Color.ripul(.accent).opacity(isDropTargeted ? 0.45 : 0),
                radius: isDropTargeted ? 8 : 0,
                y: isDropTargeted ? 2 : 0
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isDimmedForDrag ? 0.42 : 1)
        .scaleEffect(chipScale)
        .animation(.spring(duration: 0.18, bounce: 0.25), value: isDropTargeted)
        .animation(.easeOut(duration: 0.15), value: isDimmedForDrag)
        .overlay {
            if isDragTarget, let onDropPayload {
                TagChipDropSurface(
                    tag: tag,
                    onTargetChanged: { targeted in
                        onDropTargetChanged?(targeted)
                    },
                    onDrop: onDropPayload,
                    onSessionEnded: {
                        onDropTargetChanged?(false)
                        onDragSessionEnded?()
                    }
                )
            }
        }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(accessibilityHintText)
        .uiKitIdentifier("GlassSessionsList.tagQuickFilter.\(tag)")
    }

    private var foregroundRole: RipulColorRole {
        if isDropTargeted { return .onAccent }
        return highlighted ? .accent : .textSecondary
    }

    private var borderRole: RipulColorRole {
        if isDropTargeted { return .onAccent }
        return highlighted ? .accent : .textSecondary
    }

    private var chipScale: CGFloat {
        if isDropTargeted { return 1.12 }
        if isDimmedForDrag { return 0.95 }
        return 1
    }

    private var backgroundOpacity: Double {
        if isDropTargeted { return 1 }
        if isDragTarget { return 0.16 }
        if isSelected { return 0.18 }
        if isApplyingToSelection { return 0.14 }
        return 0.12
    }

    private var borderOpacity: Double {
        if isDropTargeted { return 0.38 }
        if isDragTarget { return 0.55 }
        if isSelected { return 0.45 }
        if isApplyingToSelection { return 0.38 }
        return 0.22
    }

    private var accessibilityTitle: String {
        if isDragTarget {
            return "Drop to tag \(tag)"
        }
        if isApplyingToSelection {
            return alreadyOnAllSelected ? "Tag \(tag), already on selected sessions" : "Apply tag \(tag) to selected sessions"
        }
        return "Tag \(tag)"
    }

    private var accessibilityHintText: String {
        if isDragTarget {
            return "Adds tag \(tag) to the dragged session"
        }
        if isApplyingToSelection {
            return "Applies tag \(tag) to the selected sessions"
        }
        return isSelected ? "Clears the tag filter" : "Filters sessions by tag \(tag)"
    }
}

/// Same plain-text UTType list as `GlassRichList`'s row drag payload so
/// `NSItemProvider(object: payload as NSString)` matches on iOS, Catalyst, and macOS.
private let tagDropTypes: [UTType] = [.utf8PlainText, .plainText, .text]

#if canImport(UIKit)
/// Coordinates temporary `UIDragItem.previewProvider` overrides across the header
/// tag drop targets so hovering an accepting tag replaces the full-width dragged
/// row platter in UIKit's frontmost drag layer with the accepting tag pill.
///
/// Tracks the active target owner so sliding directly from tag A to tag B never
/// lets tag A's late `sessionDidExit` clobber tag B's preview, and restores the
/// dragged row's original preview when dragging back off the tags.
@available(iOS 17.0, *)
@MainActor
private final class TagDropPreviewCoordinator {
    static let shared = TagDropPreviewCoordinator()

    private struct SavedItem {
        weak var item: UIDragItem?
        let originalPreviewProvider: (() -> UIDragPreview?)?
    }

    private var activeOwner: ObjectIdentifier?
    private var activeTag: String?
    private var savedItems: [ObjectIdentifier: SavedItem] = [:]

    func activate(
        owner: ObjectIdentifier,
        tag: String,
        session: any UIDropSession,
        sourceView: UIView?
    ) {
        let items = deduplicatedItems(from: session)
        guard !items.isEmpty else { return }

        let alreadyActive = activeOwner == owner
            && activeTag == tag
            && items.allSatisfy { savedItems[ObjectIdentifier($0)] != nil }
        if alreadyActive { return }

        activeOwner = owner
        activeTag = tag

        let traits = sourceView?.traitCollection ?? UITraitCollection.current
        let sourceTintColor = sourceView?.tintColor

        for item in items {
            let key = ObjectIdentifier(item)
            if savedItems[key] == nil {
                savedItems[key] = SavedItem(
                    item: item,
                    originalPreviewProvider: item.previewProvider
                )
            }
            item.previewProvider = {
                Self.makeAcceptingTagPreview(
                    tag: tag,
                    traits: traits,
                    sourceTintColor: sourceTintColor
                )
            }
        }
    }

    func deactivate(owner: ObjectIdentifier) {
        guard activeOwner == owner else { return }
        restoreAll()
    }

    func finishAfterDrop(owner: ObjectIdentifier) {
        if activeOwner == owner {
            savedItems.removeAll()
            activeOwner = nil
            activeTag = nil
        } else {
            savedItems = savedItems.filter { $0.value.item != nil }
        }
    }

    private func restoreAll() {
        for saved in savedItems.values {
            saved.item?.previewProvider = saved.originalPreviewProvider
        }
        savedItems.removeAll()
        activeOwner = nil
        activeTag = nil
    }

    private func deduplicatedItems(from session: any UIDropSession) -> [UIDragItem] {
        var result: [UIDragItem] = []
        var seen: Set<ObjectIdentifier> = []
        for item in session.items {
            if seen.insert(ObjectIdentifier(item)).inserted {
                result.append(item)
            }
        }
        if let localItems = session.localDragSession?.items {
            for item in localItems {
                if seen.insert(ObjectIdentifier(item)).inserted {
                    result.append(item)
                }
            }
        }
        return result
    }

    private static func makeAcceptingTagPreview(
        tag: String,
        traits: UITraitCollection,
        sourceTintColor: UIColor?
    ) -> UIDragPreview {
        let accentBase: UIColor = RipulTheme.isDefault(.accent)
            ? (sourceTintColor ?? UIColor.ripul(.accent))
            : UIColor.ripul(.accent)
        let accentColor = accentBase.resolvedColor(with: traits)
        let onAccentColor = UIColor.ripul(.onAccent).resolvedColor(with: traits)

        let font = UIFont.ripul(.subheadline, weight: .semibold)
        let iconConfig = UIImage.SymbolConfiguration(font: font)
        let iconView = UIImageView(image: UIImage(systemName: "tag.fill", withConfiguration: iconConfig))
        iconView.tintColor = onAccentColor
        iconView.sizeToFit()

        let titleLabel = UILabel()
        titleLabel.text = SessionQuickTagFilters.label(for: tag)
        titleLabel.font = font
        titleLabel.textColor = onAccentColor
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        let labelFit = titleLabel.sizeThatFits(CGSize(width: 180, height: 44))
        let labelWidth = min(ceil(labelFit.width), 180)
        let labelHeight = ceil(labelFit.height)

        let horizontalPadding: CGFloat = 16
        let verticalPadding: CGFloat = 10
        let iconSpacing: CGFloat = 6
        let contentHeight = max(ceil(iconView.bounds.height), labelHeight)
        let pillWidth = horizontalPadding * 2 + ceil(iconView.bounds.width) + iconSpacing + labelWidth
        let pillHeight = max(40, contentHeight + verticalPadding * 2)

        let pill = UIView(frame: CGRect(x: 0, y: 0, width: pillWidth, height: pillHeight))
        pill.overrideUserInterfaceStyle = traits.userInterfaceStyle
        pill.backgroundColor = accentColor
        pill.layer.cornerRadius = pillHeight / 2
        pill.layer.cornerCurve = .continuous
        pill.layer.borderWidth = 1.5
        pill.layer.borderColor = onAccentColor.withAlphaComponent(0.35).cgColor

        iconView.frame = CGRect(
            x: horizontalPadding,
            y: (pillHeight - iconView.bounds.height) / 2,
            width: iconView.bounds.width,
            height: iconView.bounds.height
        )
        titleLabel.frame = CGRect(
            x: iconView.frame.maxX + iconSpacing,
            y: (pillHeight - labelHeight) / 2,
            width: labelWidth,
            height: labelHeight
        )
        pill.addSubview(iconView)
        pill.addSubview(titleLabel)

        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        let capsulePath = UIBezierPath(roundedRect: pill.bounds, cornerRadius: pillHeight / 2)
        parameters.visiblePath = capsulePath
        parameters.shadowPath = capsulePath
        return UIDragPreview(view: pill, parameters: parameters)
    }
}

@available(iOS 17.0, *)
private struct TagChipDropSurface: UIViewRepresentable {
    let tag: String
    let onTargetChanged: (Bool) -> Void
    let onDrop: (String) -> Void
    let onSessionEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            tag: tag,
            onTargetChanged: onTargetChanged,
            onDrop: onDrop,
            onSessionEnded: onSessionEnded
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.tag = tag
        context.coordinator.onTargetChanged = onTargetChanged
        context.coordinator.onDrop = onDrop
        context.coordinator.onSessionEnded = onSessionEnded
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.cleanupOnDismantle()
    }

    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var tag: String
        var onTargetChanged: (Bool) -> Void
        var onDrop: (String) -> Void
        var onSessionEnded: () -> Void
        private var isPerformingDrop = false

        private var ownerId: ObjectIdentifier { ObjectIdentifier(self) }

        init(
            tag: String,
            onTargetChanged: @escaping (Bool) -> Void,
            onDrop: @escaping (String) -> Void,
            onSessionEnded: @escaping () -> Void
        ) {
            self.tag = tag
            self.onTargetChanged = onTargetChanged
            self.onDrop = onDrop
            self.onSessionEnded = onSessionEnded
        }

        func cleanupOnDismantle() {
            if isPerformingDrop {
                TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
            } else {
                TagDropPreviewCoordinator.shared.deactivate(owner: ownerId)
            }
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
            session.hasItemsConforming(toTypeIdentifiers: tagDropTypes.map(\.identifier))
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) {
            isPerformingDrop = false
            onTargetChanged(true)
            TagDropPreviewCoordinator.shared.activate(
                owner: ownerId,
                tag: tag,
                session: session,
                sourceView: interaction.view
            )
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
            onTargetChanged(true)
            TagDropPreviewCoordinator.shared.activate(
                owner: ownerId,
                tag: tag,
                session: session,
                sourceView: interaction.view
            )
            let proposal = UIDropProposal(operation: .copy)
            proposal.prefersFullSizePreview = false
            return proposal
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) {
            onTargetChanged(false)
            TagDropPreviewCoordinator.shared.deactivate(owner: ownerId)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
            isPerformingDrop = true
            guard let provider = session.items.first?.itemProvider,
                  provider.canLoadObject(ofClass: NSString.self) else {
                onTargetChanged(false)
                TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
                onSessionEnded()
                return
            }
            let handleDrop = onDrop
            _ = provider.loadObject(ofClass: NSString.self) { carried, _ in
                guard let carried = carried as? String else { return }
                Task { @MainActor in
                    handleDrop(carried)
                }
            }
        }

        func dropInteraction(
            _ interaction: UIDropInteraction,
            previewForDropping item: UIDragItem,
            withDefault defaultPreview: UITargetedDragPreview
        ) -> UITargetedDragPreview? {
            guard let view = interaction.view, view.window != nil else { return nil }
            let target = UIDragPreviewTarget(
                container: view,
                center: CGPoint(x: view.bounds.midX, y: view.bounds.midY),
                transform: CGAffineTransform(scaleX: 0.88, y: 0.88)
            )
            return defaultPreview.retargetedPreview(with: target)
        }

        func dropInteraction(_ interaction: UIDropInteraction, concludeDrop session: any UIDropSession) {
            isPerformingDrop = false
            onTargetChanged(false)
            TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) {
            if isPerformingDrop {
                TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
            } else {
                TagDropPreviewCoordinator.shared.deactivate(owner: ownerId)
            }
            isPerformingDrop = false
            onTargetChanged(false)
            onSessionEnded()
        }
    }
}
#else
@available(macOS 14.0, *)
private struct TagChipDropSurface: View {
    let tag: String
    let onTargetChanged: (Bool) -> Void
    let onDrop: (String) -> Void
    let onSessionEnded: () -> Void

    var body: some View {
        Color.clear
            .contentShape(Capsule())
            .onDrop(
                of: tagDropTypes,
                delegate: TagChipDropDelegate(onTargetChanged: onTargetChanged, onDrop: onDrop)
            )
    }
}

@available(macOS 14.0, *)
private struct TagChipDropDelegate: DropDelegate {
    let onTargetChanged: (Bool) -> Void
    let onDrop: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: tagDropTypes)
    }

    func dropEntered(info: DropInfo) {
        onTargetChanged(true)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        onTargetChanged(false)
    }

    func performDrop(info: DropInfo) -> Bool {
        onTargetChanged(false)
        guard let provider = info.itemProviders(for: tagDropTypes).first(where: {
            $0.canLoadObject(ofClass: NSString.self)
        }) else { return false }
        let handleDrop = onDrop
        _ = provider.loadObject(ofClass: NSString.self) { carried, _ in
            guard let carried = carried as? String else { return }
            Task { @MainActor in
                handleDrop(carried)
            }
        }
        return true
    }
}
#endif

/// Context-menu thinking-mode picker kept on its own leaf so `@ObservedObject`
/// changes on `NavigationStore` (`navigatingToSessionId`, `showThinkingMode`)
/// never invalidate `GlassSessionsList.body`.
@available(iOS 26.0, macOS 26.0, *)
private struct ThinkingModeMenuPicker: View {
    @ObservedObject var navigationStore: NavigationStore
    let bridge: AgentBridge

    var body: some View {
        Picker(selection: Binding(
            get: { navigationStore.showThinkingMode },
            set: { mode in Task { await bridge.setShowThinking(mode) } }
        ), label: Label("Thinking", systemImage: "brain.head.profile")) {
            Text("None").tag("none")
            Text("Folded").tag("folded")
            Text("Open").tag("open")
        }
        .pickerStyle(.palette)
        .uiKitIdentifier("GlassSessionsList.contextMenu.thinkingPicker")
    }
}

/// Wakes the list's first chats when it can be seen with the app active, on a leaf
/// modifier for the same reason as `GroupChatMembershipRefresh`.
private struct ChatPrewarmOnShow: ViewModifier {
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @Environment(\.scenePhase) private var scenePhase
    let wake: () -> Void

    func body(content: Content) -> some View {
        content.task(id: listCanBeSeen && scenePhase == .active) {
            guard listCanBeSeen && scenePhase == .active else { return }
            // After the slide or the return has settled, not during it.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            wake()
        }
    }
}

/// Reads `ripulSessionListCanBeSeen` on a tiny leaf modifier instead of
/// `GlassSessionsList.body`, so flipping `showingSessionList` on slide
/// start/end does not re-evaluate `GlassSessionsList.body` or every row slot.
private struct GroupChatMembershipRefresh: ViewModifier {
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @Environment(\.scenePhase) private var scenePhase
    let listedInvites: [RipulShareInvite]
    let refresh: () async -> Void

    func body(content: Content) -> some View {
        content
            .task(id: listCanBeSeen && scenePhase == .active) {
                if listCanBeSeen && scenePhase == .active { await refresh() }
            }
            .onChange(of: listedInvites) { _, _ in
                if listCanBeSeen { Task { await refresh() } }
            }
    }
}
