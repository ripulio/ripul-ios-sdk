import Combine
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Manages session state imperatively — no SwiftUI `.onChange` timing races.
///
/// `@Observable`: a view re-renders only for the properties it reads. Internal
/// state is `@ObservationIgnored`, so only what views display is tracked. All
/// state transitions (fetch → merge → cache) happen in imperative async methods
/// where ordering is guaranteed.
@MainActor
@Observable
public final class RipulSessionListModel {

    /// Stable error-code prefix the web app stamps on open failures where the
    /// host PROVED the session is gone (deleted or archived there) — see
    /// `AgentOpenSessionResponse.errorCode` in relayProtocol.ts. AgentBridge
    /// prefixes the human message with `code: `, so a prefix match classifies
    /// without string-sniffing the message itself.
    private static let sessionNotFoundPrefix = "session-not-found:"

    struct HostAccountSummary {
        let status: HostAuthStatusInfo
        let active: ClaudeAccountProfile?
        let cacheable: Bool
    }
    @ObservationIgnored private var hostAccounts: [String: HostAccountSummary] = [:]
    @ObservationIgnored private var hostAccountReads: [String: Task<HostAccountSummary, Never>] = [:]
    @ObservationIgnored private var hostAccountVersions: [String: Int] = [:]

    func accountSummary(machineId: String) async -> HostAccountSummary {
        if let cached = hostAccounts[machineId] { return cached }
        let version = hostAccountVersions[machineId, default: 0]
        if let pending = hostAccountReads[machineId] {
            let summary = await pending.value
            if hostAccountVersions[machineId, default: 0] != version { return await accountSummary(machineId: machineId) }
            return summary
        }
        let task = Task {
            async let auth = bridge.fetchHostAuthStatus(machineId: machineId)
            async let list = bridge.fetchClaudeAccounts(machineId: machineId)
            let (status, accounts) = await (auth, list)
            return HostAccountSummary(status: status, active: accounts.accounts.first { $0.slug == accounts.active }, cacheable: status.error == nil && accounts.error == nil)
        }
        hostAccountReads[machineId] = task
        let summary = await task.value
        guard hostAccountVersions[machineId, default: 0] == version else { return await accountSummary(machineId: machineId) }
        hostAccountReads.removeValue(forKey: machineId)
        if summary.cacheable { hostAccounts[machineId] = summary }
        return summary
    }

    func invalidateAccounts(machineId: String) {
        hostAccountVersions[machineId, default: 0] += 1
        hostAccounts.removeValue(forKey: machineId)
        hostAccountReads.removeValue(forKey: machineId)
    }

    // MARK: - Published (view observes these)

    public private(set) var unifiedSessions: [UnifiedSession] {
        didSet {
            unifiedSessionsRevision &+= 1
            refreshActiveRow()
            unifiedSessionsUnobserved = unifiedSessions
            publishChatsSummary()
            let ids = Set(unifiedSessions.map(\.id))
            if ids != unifiedSessionIds {
                unifiedSessionIds = ids
                unifiedSessionIdsRevisionUnobserved &+= 1
                unifiedSessionIdsRevision &+= 1
            }
            var titles: [String: String] = [:]
            titles.reserveCapacity(unifiedSessions.count)
            for s in unifiedSessions {
                titles["\(s.machineId ?? "")/\(s.id)"] = s.title
            }
            if titles != sessionTitleSnapshot {
                sessionTitleSnapshot = titles
                sessionTitlesRevisionUnobserved &+= 1
                sessionTitlesRevision &+= 1
            }
        }
    }
    @ObservationIgnored public private(set) var unifiedSessionsRevision = 0
    /// `unifiedSessions`, read without following it: for a list nobody can see
    /// (a tab behind another, a chat over it), which follows
    /// `unifiedSessionIdsRevision` instead. A Mac reports a changed chat up to
    /// ten times a minute while agents work, and each report re-arranged every
    /// list's chats, hidden ones too: up to 345 ms each on Peter's Duo
    /// (5 November 2026; docs/main-thread.md, rule 5).
    @ObservationIgnored public private(set) var unifiedSessionsUnobserved: [UnifiedSession] = []
    /// Moves when a chat joins or leaves the list, not when one changes or moves.
    public private(set) var unifiedSessionIdsRevision = 0
    /// Unobserved twin of `unifiedSessionIdsRevision` for cache invalidation without subscribing `body`.
    @ObservationIgnored public private(set) var unifiedSessionIdsRevisionUnobserved = 0
    /// Moves when a chat joins, leaves, or changes its display title (never on running/tool/timestamp ticks).
    public private(set) var sessionTitlesRevision = 0
    /// Unobserved twin of `sessionTitlesRevision` for cache invalidation without subscribing `body`.
    @ObservationIgnored public private(set) var sessionTitlesRevisionUnobserved = 0
    @ObservationIgnored private var sessionTitleSnapshot: [String: String] = [:]
    #if DEBUG
    /// The list published again as it is, as a Mac's report of a changed chat
    /// publishes it: `SyntheticAgentActivity` (the app's Debug builds) uses it to
    /// measure what each report costs the screens that follow the list.
    public func debugRepublish() { unifiedSessions = unifiedSessions }
    internal func setUnifiedSessionsForTesting(_ sessions: [UnifiedSession]) { unifiedSessions = sessions }
    #endif

    /// How many chats there are and which are running on which Mac, published
    /// only when that changes. Home read `unifiedSessions` for these, and so
    /// redrew every one of its sections on each change a Mac reported, up to
    /// ten times a minute (5 November 2026; docs/main-thread.md, rule 4).
    public private(set) var chatsSummary = ChatsSummary([])
    @ObservationIgnored private var unifiedSessionIds: Set<String> = []
    /// The row for the chat on screen, and the project path recorded for it.
    ///
    /// The chat screen's header needs one row, but finding it by reading
    /// `unifiedSessions` in a view body subscribes that body to all ~200 rows:
    /// any row's activity re-rendered the whole agent screen (seen mid-swipe as
    /// `AgentScreen.body{\RipulSessionListModel.unifiedSessions changed}`).
    /// Kept here and assigned only when the value changes.
    public private(set) var activeRow: UnifiedSession?
    public private(set) var activeRowProjectPath: String?

    /// `chatsSummary` for the rows as they are once any scroll or slide rests (at once when
    /// nothing moves): Home reads it, behind a chat as often as not, and a chat starting or
    /// ending a turn redrew Home under a finger scrolling that chat, 20-37 ms frames on
    /// Peter's Duo (`HomeScreen.body{chatsSummary changed}`, 13 November 2026).
    private func publishChatsSummary() {
        ChatSlideProbe.afterSlide("sessionModel.chatsSummary") { [weak self] in
            guard let self else { return }
            let summary = ChatsSummary(self.unifiedSessions)
            if summary != self.chatsSummary { self.chatsSummary = summary }
        }
    }

    /// The chat `activeRow` was last found for.
    @ObservationIgnored private var activeRowSessionId: String?

    /// The chat on screen changing its row (its status, its title) waits for a scroll or
    /// slide to rest, as the lists' own changes do: published under the finger, it
    /// re-evaluated the whole agent screen mid-scroll (`AgentScreen.body{activeRow
    /// changed}`, Peter's Duo, 13 November 2026). Another chat's row, a chat opened, is
    /// found at once.
    private func refreshActiveRow() {
        guard bridge.activeSessionId == activeRowSessionId else { applyActiveRow(); return }
        ChatSlideProbe.afterSlide("sessionModel.activeRow") { [weak self] in self?.applyActiveRow() }
    }

    private func applyActiveRow() {
        let activeId = bridge.activeSessionId
        activeRowSessionId = activeId
        let chat = bridge.sessions.first { $0.id == activeId }
        // The tabs publish whenever any of them changes, a streaming chat's size
        // several times a second: nothing to find again unless the rows or what
        // the open tab is have changed.
        let identity = ActiveRowIdentity(rowsRevision: unifiedSessionsRevision, activeId: activeId,
                                          tabId: chat?.id, sourceChatId: chat?.sourceChatId, hostChatId: chat?.hostChatId)
        guard identity != activeRowIdentity else { return }
        activeRowIdentity = identity
        // `timed: list.activeRow` in [PERFMIN]: what finding it costs now.
        MainThreadSampler.time("list.activeRow") {
            let index = rowIndex()
            let row = chat.flatMap { index.row(representing: $0, in: unifiedSessions) }
            if row != activeRow { activeRow = row }
            let path = activeId.flatMap { index.firstRow(forTab: $0, in: unifiedSessions)?.projectPath }
            if path != activeRowProjectPath { activeRowProjectPath = path }
        }
    }

    private struct ActiveRowIdentity: Equatable {
        let rowsRevision: Int
        let activeId: String?
        let tabId: String?
        let sourceChatId: String?
        let hostChatId: String?
    }
    @ObservationIgnored private var activeRowIdentity: ActiveRowIdentity?

    /// Which row each of the rows' names first belongs to, built once per change of
    /// the rows. Finding the open chat's row scanned every row and hashed each of
    /// its names on the main thread (204-207 ms, Peter's Duo, 16 November 2026).
    @ObservationIgnored private var builtRowIndex: (revision: Int, index: UnifiedSessionIndex)?

    private func rowIndex() -> UnifiedSessionIndex {
        if let built = builtRowIndex, built.revision == unifiedSessionsRevision { return built.index }
        let index = UnifiedSessionIndex(unifiedSessions)
        builtRowIndex = (unifiedSessionsRevision, index)
        return index
    }

    /// The first row standing for `chat`, as `first { $0.represents(chat) }` finds
    /// it, from the index. Reads `unifiedSessions`, so a view body calling it
    /// follows the rows as it did with the scan.
    public func row(representing chat: ChatSession) -> UnifiedSession? {
        let rows = unifiedSessions
        return rowIndex().row(representing: chat, in: rows)
    }
    /// The account's machines. Stored on every fetch but announced only when
    /// something a view shows changes — see `MachineDisplayKey`. Every host
    /// heartbeat (~60s) moves `lastSeenAt`, so a plain @Published published on
    /// nearly every 30s poll and re-rendered RipulAgentScreen and ContentView
    /// for a timestamp nothing displays. `lastSeenAt` must still be stored
    /// fresh: `isOnline` is derived from it. The key carries `isOnline`
    /// itself, so a host going stale (or coming back) still publishes.
    /// Kept in `stableOrder`, whatever order they came in.
    public private(set) var machines: [RemoteMachine] {
        get { _ = machinesRevision; return storedMachines }
        set {
            let ordered = Self.stableOrder(newValue)
            storedMachines = ordered
            let key = ordered.map(MachineDisplayKey.init)
            guard key != publishedMachinesKey else { return }
            let announce: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                let currentKey = self.storedMachines.map(MachineDisplayKey.init)
                guard currentKey != self.publishedMachinesKey else { return }
                #if DEBUG
                MachineDisplayKey.countChanges(from: self.publishedMachinesKey, to: currentKey)
                #endif
                self.publishedMachinesKey = currentKey
                self.machinesRevision &+= 1
                self.machinesRevisionUnobserved &+= 1
            }
            if ChatSlideProbe.isHolding {
                ChatSlideProbe.afterSlide("sessionModel.machinesRevision", announce)
            } else {
                announce()
            }
        }
    }
    /// Online Macs first, then by name, then by id. The relay lists Macs by
    /// their last heartbeat, newest first, so with several Macs online the
    /// order changed on nearly every 30 s poll, and the key, compared in
    /// order, published the Macs each time: Home, both session lists and the
    /// agent screen drawn again with nothing on screen changed, every 30 s
    /// (about 110 ms on an iPhone 15 Pro Max, 60 ms on the Duo, 11 November
    /// 2026). Lists of Macs also stop changing places on their own.
    static func stableOrder(_ machines: [RemoteMachine]) -> [RemoteMachine] {
        guard machines.count > 1 else { return machines }
        return machines
            .map { (online: $0.isOnline, machine: $0) }
            .sorted { a, b in
                if a.online != b.online { return a.online }
                switch a.machine.displayName.localizedStandardCompare(b.machine.displayName) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return a.machine.machineId < b.machine.machineId
                }
            }
            .map(\.machine)
    }
    /// The tracked part of `machines`: moves only when a displayed field changes.
    private var machinesRevision = 0
    @ObservationIgnored public private(set) var machinesRevisionUnobserved = 0
    @ObservationIgnored private var storedMachines: [RemoteMachine] = []
    @ObservationIgnored private var publishedMachinesKey: [MachineDisplayKey] = []

    /// Everything about a machine a view can show: all fields except the raw
    /// heartbeat timestamp, the registration time, the build and the alerts'
    /// details, plus the online state derived from the heartbeat.
    private struct MachineDisplayKey: Equatable {
        #if DEBUG
        /// Which field moved, counted for the perf journal (`machines.<field>`):
        /// a Mac's details were published again on most 30 s polls on Peter's
        /// Duo, each redrawing Home and both session lists (130 ms, 5 November
        /// 2026), with nothing on screen seen to change.
        static func countChanges(from old: [MachineDisplayKey], to new: [MachineDisplayKey]) {
        guard !DebugProbes.off else { return }
            let before = Dictionary(old.map { ($0.machineId, $0) }, uniquingKeysWith: { a, _ in a })
            if old.count != new.count { MainThreadSampler.count("machines.count") }
            if old.count == new.count, old.map(\.machineId) != new.map(\.machineId) {
                MainThreadSampler.count("machines.order")
            }
            for machine in new {
                guard let was = before[machine.machineId] else { MainThreadSampler.count("machines.added"); continue }
                if was.isOnline != machine.isOnline { MainThreadSampler.count("machines.isOnline") }
                if was.displayName != machine.displayName { MainThreadSampler.count("machines.displayName") }
                if was.userId != machine.userId || was.roomId != machine.roomId { MainThreadSampler.count("machines.room") }
                if was.teamId != machine.teamId || was.teamName != machine.teamName || was.teamRole != machine.teamRole
                    || was.shared != machine.shared {
                    MainThreadSampler.count("machines.team")
                }
                if was.alerts != machine.alerts { MainThreadSampler.count("machines.alerts") }
                let keys = Set((was.meta ?? [:]).keys).union((machine.meta ?? [:]).keys)
                for key in keys where was.meta?[key] != machine.meta?[key] { MainThreadSampler.count("machines.meta.\(key)") }
            }
        }
        #endif

        let machineId, displayName, userId, roomId: String
        let meta: [String: String]?
        /// Each alert as a badge or a row names it. Its detail and when it
        /// was raised change as the Mac checks again (the free space left, say)
        /// and only the alerts sheet shows them, read when it opens: compared
        /// whole, the alerts published the Macs about once a minute on Peter's
        /// Duo, 100 ms of Home, the lists and the chat screen drawn again.
        let alerts: [String]
        let teamId, teamName, teamRole: String?
        let shared: Bool?
        let isOnline: Bool
        /// What the registry changes without anything on screen changing: when
        /// the Mac last registered (each re-registration) and its build. On
        /// Peter's Duo those were what published the Macs again every few
        /// minutes (5 November 2026). No view reads either. The alerts are
        /// compared as `alerts`, without what only their sheet shows.
        private static let unshownMeta: Set<String> = ["build", "alerts"]
        init(_ machine: RemoteMachine) {
            machineId = machine.machineId; displayName = machine.displayName
            userId = machine.userId; roomId = machine.roomId
            meta = machine.meta?.filter { !Self.unshownMeta.contains($0.key) }
            alerts = machine.alerts.map { "\($0.id)|\($0.severity.rawValue)|\($0.title)" }
            teamId = machine.teamId; teamName = machine.teamName; teamRole = machine.teamRole
            shared = machine.shared
            isOnline = machine.isOnline
        }
    }
    /// True once a machines fetch has SUCCEEDED at least once on this install
    /// (persisted). The embedded first-run onboarding must not appear before
    /// this: an empty list ahead of the first successful fetch means "offline /
    /// not loaded yet", not "new account" — otherwise bad connectivity drops
    /// returning users onto the marketing cards.
    public private(set) var hasSuccessfulMachinesResponse: Bool = false
    /// Per-window startup fact; a persisted successful fetch is not current auth readiness.
    public private(set) var hasCompletedAuthRefresh = false
    /// "Loading" for the EMPTY list's placeholder and onboarding gate — its
    /// only readers. Scans run on foreground, after opens, on plan runs and
    /// every 3s during a restart; flipping this on every pass re-rendered
    /// RipulAgentScreen (which observes this model) twice per scan even with a
    /// full list. It now changes only while there is nothing to show.
    public private(set) var isLoadingRemoteSessions = false
    /// Re-entrancy guard for a remote scan. Not published.
    @ObservationIgnored private var remoteScanInFlight = false

    private func beginRemoteScan() {
        remoteScanInFlight = true
        if unifiedSessions.isEmpty, !isLoadingRemoteSessions { isLoadingRemoteSessions = true }
    }

    private func endRemoteScan() {
        remoteScanInFlight = false
        if isLoadingRemoteSessions { isLoadingRemoteSessions = false }
    }
    public var openingUnifiedSessionId: String? {
        didSet {
            #if os(iOS)
            RipulChatLayerState.openingChat = openingUnifiedSessionId != nil
            #endif
        }
    }
    public var archivingUnifiedSessionId: String?
    public var deletingUnifiedSessionId: String?
    public var leavingUnifiedSessionId: String?
    /// True while the in-flight delete will archive the CLI session on a
    /// remote host (the slow network step). Lets the row label distinguish
    /// "Removing from host…" from a fast local-only "Removing…".
    public var deletingFromHost: Bool = false
    public var connectingMachineId: String?
    public var connectError: String?
    public var openSessionError: String?
    /// Which action on which chat produced `openSessionError`, so the notice and
    /// the diagnosis sheet name an archive as an archive. Paths that set the
    /// error alone leave this stale; read it through `matching(_:)`.
    public var openSessionErrorSubject: ConnectionDiagnosisSubject?
    /// Something the user should know that is NOT a failure — shown as a plain
    /// note. The error notice runs every message through ConnectionDiagnosis,
    /// which read a successful move's "working directory not found" as "That
    /// machine isn't in your list".
    public var infoNotice: String?
    /// The move running or just finished. The move sheet shows it.
    public var moveState: MoveChatState?
    /// The sheet was put away while the move runs; it comes back with the result.
    public var moveSheetHidden = false
    public var restartingMachineId: String?
    public var restartSucceededId: String?
    public private(set) var archivedSessions: [AgentBridge.ArchivedSessionInfo] = []
    public private(set) var isLoadingArchivedSessions = false
    public var restoringArchivedSessionId: String?

    // MARK: - Archive All progress

    public struct ArchiveAllState {
        public var current: Int = 0
        public var total: Int = 0
        public var currentTitle: String = ""
        public var archivedTitles: [String] = []
        public var errors: [String] = []
        public var isComplete: Bool = false
        public var isPaused: Bool = false
    }
    public var archiveAllState: ArchiveAllState? = nil

    // MARK: - Internal state (NOT published — no onChange races)

    /// Remote sessions grouped by machineId — source of truth.
    /// Preserves sessions from not-yet-responded machines during incremental
    /// refresh. Keyed by the stable machineId, NEVER display name: names
    /// collide by default ("Mac", "My Machine") and are mutable, so name keys
    /// let two machines overwrite each other's buckets — which read as chats
    /// "moving" between machines. Display names are derived at rebuild time.
    @ObservationIgnored private var remoteSessionsByMachineId: [String: [RemoteSessionInfo]] = [:]
    /// Flattened view of `remoteSessionsByMachineId`, minus archived IDs.
    @ObservationIgnored private var remoteSessions: [RemoteSessionInfo] = [] {
        didSet { indexTeamChats() }
    }
    /// Chats on a team's Mac, under every id the host gives them. Only a
    /// shared Mac labels its rows, so this is empty for everyone else.
    @ObservationIgnored private var teamChatsByKey: [String: RemoteSessionInfo] = [:]
    /// The keys of the chats that are shared with a team. Observed, so a row
    /// redraws when a chat is shared or taken back and nothing else changed.
    public private(set) var teamSharedKeys: Set<String> = []
    @ObservationIgnored private var hasLoadedRemoteSessions = false
    /// Bulk map of sessionId → tags, fetched once per session load and injected
    /// into `UnifiedSession.build` so rows render tag lozenges.
    @ObservationIgnored private var sessionTagsByKey: [String: [String]] = [:]
    /// The tag tab currently selected on the Agents screen's full list (`nil`
    /// for "All"). `@ObservationIgnored`: read imperatively when starting a new
    /// chat, so switching tag tabs never invalidates views above the list.
    @ObservationIgnored public var activeTagFilter: String? = nil
    /// Initial tags to attach when creating a new chat from the Agents screen.
    public var newChatTagsForActiveFilter: [String] {
        SessionQuickTagFilters.initialTagsForNewChat(activeTag: activeTagFilter)
    }
    @ObservationIgnored private var recentlyArchivedIds: Set<String> = []
    /// Where the person has put chats in the list: a chat's metadata id to the
    /// id of the chat it is kept under, or "" for by itself. Observed, so the
    /// list re-lays itself the moment one changes. See `SessionFamilies`.
    public private(set) var sessionPlacements: [String: String] = [:]
    /// Machines whose latest scan was a real answer, not a failure. Their lists
    /// are authoritative, so a tab for one of their chats that the list no
    /// longer includes is a chat archived or deleted elsewhere, or quiet for
    /// two weeks (Older Chats brings it back), not a missing scan — see
    /// `UnifiedSession.build(confirmedMachineNames:)`.
    @ObservationIgnored private var answeredMachineIds: Set<String> = []
    /// Machines whose cached remote scan was restored on launch. Treated as
    /// confirmed until a live scan answers so stale local tabs do not flash
    /// onto screen for ~1s and disappear when the first scan arrives.
    @ObservationIgnored private var cachedRemoteMachineIds: Set<String> = []
    /// Last time each machine returned a real scan answer (for staleness tracking).
    @ObservationIgnored private var lastAnsweredAtByMachineId: [String: Date] = [:]
    /// Machines currently seeded from the Cloudflare D1 chat catalog (cold cache
    /// fallback) that have not yet been replaced by a live scan.
    @ObservationIgnored private var catalogSeededMachineIds: Set<String> = []
    @ObservationIgnored private var hasSeededFromCatalog = false
    /// Machines whose previous live answer had an unexpected >50% row drop and
    /// is held for one quick confirmation scan before committing the shrink.
    @ObservationIgnored private var pendingShrinkMachineIds: Set<String> = []
    /// Per-machine automatic background retry counts for unanswered/partial scans.
    @ObservationIgnored private var retryAttemptsByMachineId: [String: Int] = [:]
    /// Machines queued for a quiet targeted retry after a dropout or partial answer.
    @ObservationIgnored private var pendingRetryMachineIds: Set<String> = []
    @ObservationIgnored private var unansweredRetryTask: Task<Void, Never>?
    @ObservationIgnored private var isAppInBackground = false
    @ObservationIgnored private var hasStartedLifecycleObservers = false
    /// Chats past each Mac's newest list, by machine, fetched a page at a time
    /// by Older Chats at the end of the list. For this run only and never
    /// cached: a launch shows each Mac's newest list, and the list stays that
    /// size until the person asks for more.
    @ObservationIgnored private var olderSessionsByMachineId: [String: [RemoteSessionInfo]] = [:]
    /// Where each Mac's next older page starts. A Mac with none starts now.
    @ObservationIgnored private var olderCursorByMachineId: [String: Date] = [:]
    /// Cursor and exhaustion state for the cross-Mac D1 chat catalog fallback
    /// (covers asleep/offline Macs when scrolling older chats).
    @ObservationIgnored private var catalogOlderCursor: Date?
    @ObservationIgnored private var catalogOlderExhausted = false
    /// Rows only an older page gave, which the row cache leaves out.
    @ObservationIgnored private var olderOnlyIds: Set<String> = []
    /// Macs that have given all their older chats.
    public private(set) var olderExhaustedMachineIds: Set<String> = []
    public private(set) var isLoadingOlderSessions = false
    /// Said under Older Chats when the last load brought nothing new because
    /// a Mac did not answer or cannot list older chats yet.
    public private(set) var olderSessionsNote: String?

    // MARK: - Cross-Mac live search & filter hydration

    /// Live cross-Mac search matches (HostChatSearch FTS5 + D1 catalog fallback).
    public private(set) var remoteSearchSessions: [UnifiedSession] = []
    /// First matched transcript snippet per session id for full-text hits.
    public private(set) var remoteSearchSnippetsById: [String: String] = [:]
    /// Session ids returned by remote search that are archived on their Mac.
    public private(set) var remoteSearchArchivedIds: Set<String> = []
    /// Active query currently searched across Macs.
    public private(set) var remoteSearchQuery: String = ""
    /// True while a live cross-Mac FTS5 + D1 search request is in flight.
    public private(set) var isSearchingRemote = false
    /// Whether live search includes `.archive/` sessions.
    public var searchIncludesArchived = false
    /// Whether live search also searches full message prose via FTS5 (opt-in; default searches titles, repos, and branches only).
    public var searchIncludesMessages = false
    /// Bumped whenever remote search results, snippets, or search toggles change.
    public private(set) var remoteSearchRevision = 0
    /// True while older matches for an active Tag or Project filter are loading.
    public private(set) var isLoadingFilterMatches = false
    /// Every non-internal tag known on the account (including tags whose only
    /// chats are older than the newest-list cutoff), so they stay pickable in
    /// the filter menu and trigger on-demand lookup when selected.
    public private(set) var allKnownTags: [String] = []
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var fetchedFilterKeys: Set<String> = []
    @ObservationIgnored private var hydratedPinnedKeys: Set<String> = []
    /// Local ChatSession IDs we just closed via bridge.closeSession. Keeps them
    /// hidden from the unified list until the web app removes the tab, so a
    /// flaky archive-all can't resurrect rows as orphan locals.
    @ObservationIgnored private var recentlyClosedLocalIds: Set<String> = []

    /// How many rebuilds ran during the current `loadRemoteSessions` pass, and
    /// how long they held the main actor. Reset per pass, reported on
    /// `ios.sessions_load_end` — the before/after signal for rebuild coalescing.
    @ObservationIgnored private var rebuildCount = 0
    @ObservationIgnored private var rebuildGeneration = 0
    @ObservationIgnored private var rebuildElapsed: TimeInterval = 0

    /// Debug switch restoring the pre-coalescing behaviour: one full rebuild per
    /// answering machine. Exists so the two can be compared on-device without a
    /// rebuild of the app, against identical machine and session counts.
    public static let perMachineRebuildKey = "sessionListPerMachineRebuild"

    /// Facts signature last folded into `unifiedSessions`. Empty on launch, so
    /// the first sink carrying any published facts forces one rebuild.
    @ObservationIgnored private var lastAppliedFactsSignature: String = ""
    @ObservationIgnored private var lastLoadCompleted: Date?
    @ObservationIgnored private var initialLoadTask: Task<Void, Never>?
    @ObservationIgnored private var sessionOpenTask: Task<Void, Never>?
    @ObservationIgnored private var sessionOpenRequestID: UUID?
    /// The open under way is a window's restore of its last chat (`openSession(restore:)`).
    @ObservationIgnored private var openingIsRestore = false
    @ObservationIgnored private var hasRefreshedAfterAuth = false

    // MARK: - Dependencies

    private let bridge: AgentBridge
    private let tokenProvider: () -> String?
    private let cache: RipulSessionCache
    private let dataSource: (any RipulSessionDataSource)?
    public var usesDirectConnections: Bool { dataSource != nil }
    @ObservationIgnored private var sessionsCancellable: AnyCancellable?
    @ObservationIgnored private var activeRowCancellables: [AnyCancellable] = []
    @ObservationIgnored private var sessionsReadyCancellable: AnyCancellable?
    @ObservationIgnored private var factsReadyCancellable: AnyCancellable?
    @ObservationIgnored private var lastActiveTimeCancellable: AnyCancellable?
    @ObservationIgnored private var savedLastActiveTimes: [String: Date]?
    @ObservationIgnored private var machineRefreshTimer: Timer?
    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []
    /// The read a Mac's pushed change asked for, and whether another change came during it.
    @ObservationIgnored private var remoteChangeReload: Task<Void, Never>?
    @ObservationIgnored private var dirtyMachineIds: Set<String> = []
    @ObservationIgnored private var listCanBeSeen = false
    @ObservationIgnored private var refreshOnVisible = false
    @ObservationIgnored private var factsDirty = true
    @ObservationIgnored private var factsTask: Task<Void, Never>?
    @ObservationIgnored private var factsRetryTask: Task<Void, Never>?
    /// Test hooks for deterministic post-login facts-hydration verification.
    @ObservationIgnored var fetchSessionListFactsOverride: (() async -> (tags: [String: [String]], placedUnder: [String: String], icons: [String: String]?, pins: [String: Bool]?)?)?
    @ObservationIgnored var factsRetryDelaysNs: [UInt64] = [500_000_000, 1_500_000_000, 3_000_000_000, 5_000_000_000]

    private static let lastActiveTimeCacheKey = "ripulLastActiveTimeByChatId"
    /// Resolved last-active times keyed by UnifiedSession.id — stable across
    /// restarts (unlike chatId which requires ripulSession to resolve).
    private static let lastActiveBySessionIdCacheKey = "ripulLastActiveBySessionId"
    private static let sessionPlacementsCacheKey = "ripulSessionPlacements"
    /// Resolved last-active times, in their own store. They advance every ~2s
    /// while any agent runs; published from this model they re-rendered
    /// everything observing it (RipulAgentScreen, the app's ContentView) for
    /// a value only the session list shows. Observe `lastActive` there.
    public let lastActive = RipulLastActiveStore()
    /// Snapshot read; not observable. See `lastActive`.
    public var lastActiveBySessionId: [String: Date] { lastActive.bySessionId }
    /// Last remote scan result per machine. Persisted so a launch starts from
    /// the last known inputs rather than from nothing — see
    /// `restoreRemoteSessionsFromCache`. v2: keyed by machineId; the old
    /// name-keyed cache (and its companion `ripulSessionMachineNames` map,
    /// which was last-writer-wins and never pruned) is abandoned, not
    /// migrated — display names can't be re-keyed to ids safely.
    nonisolated private static let remoteSessionsCacheKey = "ripulRemoteSessionsByMachineIdV2"
    nonisolated private static let unfinishedLaunchesKey = "ripul.sessionListUnfinishedLaunches"
    private static var didCheckLaunchCrashThisProcess = false

    /// Records the start of a cold launch and clears the volatile session-list
    /// caches (`ripulUnifiedSessionsCacheV2` and `ripulRemoteSessionsByMachineIdV2`)
    /// if the previous `threshold` launches crashed before surviving startup.
    /// Returns `true` when the circuit breaker tripped and cleared the caches.
    @discardableResult
    public static func recordLaunchStart(cache: RipulSessionCache, threshold: Int = 2) -> Bool {
        let previous = (cache.object(forKey: unfinishedLaunchesKey) as? Int) ?? 0
        if previous >= threshold {
            UnifiedSession.clearCache(cache: cache)
            cache.removeObject(forKey: remoteSessionsCacheKey)
            cache.set(1, forKey: unfinishedLaunchesKey)
            NSLog("[RipulSessionListModel] Launch crash circuit breaker tripped after %d unfinished launches — cleared volatile session caches", previous)
            return true
        }
        cache.set(previous + 1, forKey: unfinishedLaunchesKey)
        return false
    }

    /// Marks the current launch as having survived initial session-list rendering,
    /// resetting the consecutive unfinished-launch counter.
    public static func markLaunchSurvived(cache: RipulSessionCache) {
        cache.removeObject(forKey: unfinishedLaunchesKey)
    }

    // MARK: - Init

    private let startupTime = CFAbsoluteTimeGetCurrent()

    public init(bridge: AgentBridge, tokenProvider: @escaping () -> String?, cache: RipulSessionCache,
                dataSource: (any RipulSessionDataSource)? = nil) {
        self.bridge = bridge
        self.tokenProvider = tokenProvider
        self.cache = cache
        self.dataSource = dataSource

        self.storedMachines = Self.stableOrder(RemoteMachine.loadCached(cache: cache))
        self.publishedMachinesKey = storedMachines.map(MachineDisplayKey.init)
        self.hasSuccessfulMachinesResponse =
            cache.bool(forKey: "ripul.hasSuccessfulMachinesFetch")

        if !Self.didCheckLaunchCrashThisProcess {
            Self.didCheckLaunchCrashThisProcess = true
            Self.recordLaunchStart(cache: cache)
            Task { @MainActor [weak cache] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled, let cache else { return }
                Self.markLaunchSurvived(cache: cache)
            }
        }

        let cached = UnifiedSession.loadCached(cache: cache)
        let openCount = cached.filter(\.cachedIsOpen).count
        self.unifiedSessions = cached
        unifiedSessionsUnobserved = cached  // didSet does not run in init
        var cachedTitles: [String: String] = [:]
        cachedTitles.reserveCapacity(cached.count)
        for s in cached {
            cachedTitles["\(s.machineId ?? "")/\(s.id)"] = s.title
        }
        sessionTitleSnapshot = cachedTitles
        chatsSummary = ChatsSummary(cached)
        log("debug_timeline \(elapsed()) init: \(cached.count) cached sessions (\(openCount) cachedIsOpen), bridge.sessions=\(bridge.sessions.count)")

        // Restore the last remote scan per machine. The unified list is derived
        // from these inputs, so without them the first rebuild of the launch
        // rebuilds from an EMPTY remote set and every row that isn't an open
        // local tab disappears until its machine answers.
        restoreRemoteSessionsFromCache()
        if let savedPlacements = cache.dictionary(forKey: Self.sessionPlacementsCacheKey) as? [String: String] {
            self.sessionPlacements = savedPlacements
        }

        // Restore persisted last-active timestamps so sort order is
        // correct immediately on launch, before any live events arrive.
        // Two caches: chatId-keyed (feeds bridge for live lookups) and
        // sessionId-keyed (stable across restarts, used on cold start
        // before ripulSession is matched).
        if let data = cache.data(forKey: Self.lastActiveTimeCacheKey),
           let dict = try? JSONDecoder().decode([String: Date].self, from: data) {
            bridge.sessionList.lastActiveTimeByChatId = dict
            savedLastActiveTimes = dict
            log("debug_timeline \(elapsed()) restored \(dict.count) lastActiveTime entries (chatId-keyed)")
        }
        if let data = cache.data(forKey: Self.lastActiveBySessionIdCacheKey),
           let dict = try? JSONDecoder().decode([String: Date].self, from: data) {
            lastActive.replaceAll(dict)
            log("debug_timeline \(elapsed()) restored \(dict.count) lastActiveTime entries (sessionId-keyed)")
        } else {
            log("debug_timeline \(elapsed()) no sessionId-keyed lastActiveTime cache found")
        }

        refreshActiveRow()
        activeRowCancellables = [
            bridge.activeSessionIdPublisher.dropFirst().sink { [weak self] _ in
                // The publisher sends from didSet's caller before later
                // bridge state settles; read on the next turn.
                DispatchQueue.main.async { self?.refreshActiveRow() }
            },
            bridge.sessionsPublisher.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async { self?.refreshActiveRow() }
            },
        ]

        // Observe bridge.sessions for live rematch (green dots).
        // Throttled to avoid thrashing during bulk pairing / session updates.
        sessionsCancellable = bridge.sessionsPublisher
            .dropFirst()
            .throttle(for: .milliseconds(500), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                // Live agent activity changes sessions every few hundred ms; a
                // rebuild mid-swipe re-rendered the whole shell (51-53ms hitches).
                // Nothing on screen needs it until the slide settles. Still a
                // stopgap (docs/main-thread.md, rule 8): a size report no longer
                // costs anything here, but a real change to one tab (someone
                // typing in a group) republishes every row of every list, where
                // it should change that chat's row only.
                ChatSlideProbe.afterSlide("sessionModel.sessionsChanged") { [weak self] in
                    guard let self else { return }
                    // bridge.sessions changed. The light rematch only updates the
                    // ripulSession (green dot) on rows that ALREADY exist — it can't
                    // surface a brand-new local-only chat, because no row exists for
                    // it yet. If a local session isn't represented in the unified
                    // list, do a full rebuild so a just-created chat appears without
                    // a pull-to-refresh; otherwise keep the cheap rematch to avoid
                    // re-sorting the whole list on every live activity tick.
                    //
                    // Facts (project / branch / model, published over SessionChannel)
                    // need the same escape hatch for a different reason: they land
                    // AFTER the row exists — a guest joins, the row is built, and the
                    // DO delivers them a moment later — and they change neither the
                    // id nor the title, which is all `rematchLocalSessions` watches.
                    // `withRipulSession` also carries the row's own gitBranch across
                    // verbatim, so even a triggered rematch keeps the nil. Without
                    // this the row stayed blank until a relaunch rebuilt it.
                    let factsSignature = self.currentFactsSignature()
                    if self.hasUnrepresentedLocalSession() || factsSignature != self.lastAppliedFactsSignature {
                        self.lastAppliedFactsSignature = factsSignature
                        self.rebuildUnifiedSessionsInBackground()
                    } else {
                        self.rematchLocalSessions()
                    }
                }
            }

        // Persist last-active timestamps whenever they change.
        // Throttled to avoid excessive writes during rapid tool calls. Encoded
        // and written off the main thread (`persistTimes`), so it no longer
        // waits for a slide or scroll to rest: the hold that kept the two saves
        // (42 and 81 KB on the main thread, 90 ms under the finger on an iPhone
        // Duo) out of a scroll is gone with the cost (5 November 2026).
        // The store sends only when a time changed: no `removeDuplicates`, which compared
        // every chat's time for each of an agent's events (14 November 2026).
        lastActiveTimeCancellable = bridge.sessionList.lastActiveTimeSubject
            .throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] dict in self?.saveLastActiveTimes(dict) }

        // Also save when app goes to background — the throttle might not
        // have flushed yet when the system kills the process.
        #if os(iOS)
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.saveLastActiveTimes(bridge.sessionList.lastActiveTimeByChatId, immediate: true)
        })
        #endif

        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: AgentBridge.remoteSessionArchivedNotification,
            object: bridge, queue: .main
        ) { [weak self] note in
            self?.remoteSessionArchived(sessionId: note.userInfo?["sessionId"] as? String,
                                        chatId: note.userInfo?["chatId"] as? String)
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: AgentBridge.remoteSessionsChangedNotification,
            object: bridge, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.remoteSessionsChanged(note.userInfo ?? [:]) }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver( // perf-ok: event-driven push observer for host simulator lease updates
            forName: AgentBridge.remoteSimulatorsChangedNotification,
            object: bridge, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.remoteSimulatorsChanged(note.userInfo ?? [:]) }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: .ripulHostAccountsChanged, object: bridge, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                let machineId = note.userInfo?["machineId"] as? String
                    ?? self.machines.first(where: { $0.roomId == note.userInfo?["roomId"] as? String })?.machineId
                if let machineId { self.invalidateAccounts(machineId: machineId) }
            }
        })
        // When a fresh login loads remote sessions before the web bridge finishes
        // booting (`sessions:ready`), `refreshSessionListFacts()` returned nil and
        // left `factsDirty = true`. Re-run as soon as `sessions:ready` arrives so
        // tags, tag tabs, pins, and placements appear without switching tabs.
        factsReadyCancellable = bridge.isSessionsReadyPublisher
            .filter { $0 }
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.factsDirty else { return }
                    await self.refreshSessionListFacts()
                }
            }
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: .ripulSessionListFactsChanged, object: bridge, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let sessionId = note.userInfo?["tagsSessionId"] as? String,
                   let tags = note.userInfo?["tags"] as? [String] {
                    self.applyOptimisticTags(tags, for: sessionId)
                }
                self.factsDirty = true
                Task { await self.refreshSessionListFacts() }
            }
        })
    }

    /// The same visibility the session/chat columns use, including split view.
    public func setListVisible(_ visible: Bool) {
        guard visible != listCanBeSeen else { return }
        listCanBeSeen = visible
        if visible {
            Task { [weak self] in
                guard let self else { return }
                if self.refreshOnVisible { self.refreshOnVisible = false; await self.refresh() }
                else { await self.refreshSessionListFacts() }
                self.scheduleDirtyMachines()
                if !self.pendingRetryMachineIds.isEmpty, self.unansweredRetryTask == nil {
                    self.scheduleUnansweredRetry(machineIds: self.pendingRetryMachineIds, isConfirmation: false)
                }
            }
        } else {
            factsRetryTask?.cancel()
            factsRetryTask = nil
        }
    }

    private func remoteSessionsChanged(_ event: [AnyHashable: Any]) {
        MainThreadSampler.count("list.remoteChanged")
        guard let roomId = event["roomId"] as? String,
              let machine = machines.first(where: { $0.roomId == roomId }) else {
            // Compatibility with older web pages that did not identify a Mac.
            dirtyMachineIds.formUnion(machines.filter(\.isOnline).map(\.machineId))
            scheduleDirtyMachines()
            return
        }
        if let chatId = event["chatId"] as? String, let patch = event["patch"] as? [String: Any] {
            let key = UnifiedSession.canonicalKey(chatId)
            var changed = false
            if var rows = remoteSessionsByMachineId[machine.machineId] {
                for index in rows.indices {
                    let row = rows[index]
                    let matches = UnifiedSession.canonicalKey(row.id) == key
                        || (row.sourceChatId != row.id && UnifiedSession.canonicalKey(row.sourceChatId) == key)
                        || (row.hostChatId.map { UnifiedSession.canonicalKey($0) == key } ?? false)
                    guard matches else { continue }
                    let next = Self.patching(row, patch: patch)
                    if next != row { rows[index] = next; changed = true }
                }
                if changed {
                    remoteSessionsByMachineId[machine.machineId] = rows
                    // The merged list is rebuilt whole, about 30 ms on an iPhone 17 Pro Max: while
                    // a chat or a list is scrolled it waits for the rest, as one rebuild for every
                    // change meanwhile (15 November 2026). Still the whole list, not the one row.
                    ChatSlideProbe.afterSlide("sessionModel.remoteRebuild") { [weak self] in
                        self?.reflowRemoteSessions()
                        self?.rebuildUnifiedSessions()
                    }
                }
            }
        }
        if event["needsScan"] as? Bool == true { dirtyMachineIds.insert(machine.machineId) }
        scheduleDirtyMachines()
    }

    private func remoteSimulatorsChanged(_ event: [AnyHashable: Any]) {
        guard let roomId = event["roomId"] as? String,
              let machine = machines.first(where: { $0.roomId == roomId }),
              var rows = remoteSessionsByMachineId[machine.machineId] else {
            return
        }
        let rawMap = event["simulatorsByChat"] as? [String: Any] ?? [:]
        guard SessionActiveSimulator.apply(wireMap: rawMap, to: &rows) else { return }
        remoteSessionsByMachineId[machine.machineId] = rows
        ChatSlideProbe.afterSlide("sessionModel.remoteSimulatorsRebuild") { [weak self] in
            self?.reflowRemoteSessions()
            self?.rebuildUnifiedSessions()
        }
    }

    private static func patching(_ row: RemoteSessionInfo, patch: [String: Any]) -> RemoteSessionInfo {
        var custom = row.customTitle
        var renamedAt = row.customTitleRenamedAt
        var auto = row.aiTitle
        var name = patch["displayName"] as? String ?? row.displayName
        if let title = patch["title"] as? [String: Any], let text = title["text"] as? String, !text.isEmpty {
            if title["source"] as? String == "custom", let version = title["version"] as? Double,
               version >= (renamedAt ?? 0) {
                custom = text; renamedAt = version; name = text
            } else if title["source"] as? String == "auto", custom == nil {
                if title["kind"] as? String == "generated" { auto = text }
                if auto == nil || auto == text { name = text }
            }
        }
        var next = RemoteSessionInfo(id: row.id, sourceChatId: row.sourceChatId,
            displayName: custom ?? auto ?? name, createdAt: row.createdAt, lastModified: row.lastModified,
            isRunning: patch["isRunning"] as? Bool ?? row.isRunning, projectName: row.projectName,
            cwd: row.cwd, gitBranch: row.gitBranch, messageCount: row.messageCount,
            provider: row.provider, providerLabel: row.providerLabel, model: row.model,
            hostChatId: row.hostChatId, machineId: row.machineId)
        next.teamVisibility = row.teamVisibility; next.creatorUserId = row.creatorUserId; next.startedBy = row.startedBy
        next.customTitle = custom; next.customTitleRenamedAt = renamedAt; next.aiTitle = auto
        next.activeSimulator = row.activeSimulator
        return next
    }

    private func scheduleDirtyMachines() {
        guard listCanBeSeen, !dirtyMachineIds.isEmpty, remoteChangeReload == nil else { return }
        remoteChangeReload = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self else { return }
            defer { self.remoteChangeReload = nil }
            while self.listCanBeSeen && !self.dirtyMachineIds.isEmpty {
                // A foreground/full scan already owns the buckets. Retain dirt
                // until it finishes instead of dropping a push during the await.
                if self.remoteScanInFlight {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    if Task.isCancelled { return }
                    continue
                }
                let ids = self.dirtyMachineIds
                self.dirtyMachineIds.subtract(ids)
                MainThreadSampler.count("list.remoteReload")
                await self.loadRemoteSessions(force: true, machineIds: ids)
            }
        }
    }

    private func refreshSessionListFacts() async {
        guard listCanBeSeen, factsDirty else { return }
        if let factsTask { await factsTask.value; return }
        let task = Task { [weak self] in
            guard let self else { return }
            // An edit during the await dirties the facts again. Read once more
            // after it, so a pre-edit response cannot become the final answer.
            while listCanBeSeen && factsDirty {
                factsDirty = false
                let fetched: (tags: [String: [String]], placedUnder: [String: String], icons: [String: String]?, pins: [String: Bool]?)?
                if let override = fetchSessionListFactsOverride {
                    fetched = await override()
                } else {
                    fetched = await bridge.getSessionListFacts()
                }
                guard let facts = fetched else {
                    // Compatibility with a web page predating the combined facts API,
                    // or a web metadata service still mounting right after sign-in.
                    if fetchSessionListFactsOverride == nil {
                        let fallbackTags = await bridge.getSessionTags()
                        if !fallbackTags.isEmpty, sessionTagsByKey != fallbackTags {
                            sessionTagsByKey = fallbackTags
                            rebuildUnifiedSessions()
                        }
                    }
                    factsDirty = true
                    scheduleFactsRetry()
                    break
                }
                if factsDirty { continue }
                let tagsChanged = sessionTagsByKey != facts.tags
                sessionTagsByKey = facts.tags
                let knownTags = Array(Set(
                    facts.tags.values.flatMap { $0 }.filter { !SessionTagVisibility.isInternal($0) }
                )).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                if allKnownTags != knownTags { allKnownTags = knownTags }
                if sessionPlacements != facts.placedUnder {
                    sessionPlacements = facts.placedUnder
                    let cache = self.cache
                    let placedUnder = facts.placedUnder
                    Self.cacheWriteQueue.async {
                        cache.set(placedUnder, forKey: Self.sessionPlacementsCacheKey)
                    }
                }
                if tagsChanged {
                    rebuildUnifiedSessions()
                }
                if let icons = facts.icons { bridge.applyServerSessionIcons(icons, rows: unifiedSessionsUnobserved) }
                if let pins = facts.pins {
                    bridge.applyServerSessionPins(pins, rows: unifiedSessionsUnobserved)
                    let activePinKeys = pins.compactMap { $0.value ? $0.key : nil }
                    if !activePinKeys.isEmpty {
                        Task { [weak self] in await self?.hydrateMissingPinnedSessions(activePinKeys) }
                    }
                }
            }
        }
        factsTask = task
        await task.value
        factsTask = nil
        if !factsDirty {
            factsRetryTask?.cancel()
            factsRetryTask = nil
        }
    }

    /// Bounded backoff retry when `getSessionListFacts()` returns nil while the
    /// web bridge or authenticated metadata service is still mounting after login.
    private func scheduleFactsRetry() {
        guard listCanBeSeen, factsDirty, factsRetryTask == nil else { return }
        let delays = factsRetryDelaysNs
        factsRetryTask = Task { [weak self] in
            defer { self?.factsRetryTask = nil }
            for delay in delays {
                try? await Task.sleep(nanoseconds: delay)
                guard let self, !Task.isCancelled, self.listCanBeSeen, self.factsDirty else { return }
                await self.refreshSessionListFacts()
                if !self.factsDirty { return }
            }
        }
    }

    /// A chat was archived somewhere else — another device, the Mac, or an
    /// agent. Mirrors this device's own archive: forget the scan row, drop the
    /// row for every tab this device holds for it, close those tabs and rescan.
    /// The active chat's tab stays open (closing it would pull someone out of
    /// the chat they may be reading), but its row goes like the rest: the
    /// active chat is often just the last one opened, with the list on screen.
    private func remoteSessionArchived(sessionId: String?, chatId: String?) {
        let keys = Set([sessionId, chatId].compactMap { $0 }.filter { !$0.isEmpty })
        guard !keys.isEmpty else { return }
        func matches(_ id: String, _ hostChatId: String?) -> Bool {
            keys.contains(id) || (hostChatId.map { keys.contains($0) } ?? false)
        }
        for key in keys {
            recentlyArchivedIds.insert(key)
            removeFromRemoteBuckets(sessionId: key)
        }
        remoteSessions.removeAll { matches($0.id, $0.hostChatId) }
        let tabs = bridge.sessions.filter { matches($0.id, $0.hostChatId) }
        for tab in tabs { recentlyClosedLocalIds.insert(tab.id) }
        let active = bridge.activeSessionId
        let leftovers = tabs.filter { $0.id != active }
        rebuildUnifiedSessions()
        bridge.handleConsoleLog("LOG: [ARCHIVE] \(sessionId ?? chatId ?? "?") archived elsewhere — hiding \(tabs.count) tab row(s), closing \(leftovers.count)")
        Task { [weak self] in
            guard let self else { return }
            for tab in leftovers { await self.bridge.closeSession(id: tab.id) }
            await self.loadRemoteSessions(force: true)
        }
    }

    @ObservationIgnored private var persistTimesWork: DispatchWorkItem?
    @ObservationIgnored private var pendingLastActiveByChat: [String: Date]?
    @ObservationIgnored private var pendingLastActiveBySession: [String: Date]?
    private static let persistTimesDebounce: TimeInterval = 15

    private func saveLastActiveTimes(_ dict: [String: Date], immediate: Bool = false) {
        if immediate {
            persistTimesWork?.cancel()
            persistTimesWork = nil
            pendingLastActiveByChat = nil
            pendingLastActiveBySession = nil
            if savedLastActiveTimes != dict {
                Self.persistTimes(dict, forKey: Self.lastActiveTimeCacheKey, cache: cache)
                savedLastActiveTimes = dict
            }
            resolveAndSaveBySessionId(immediate: true)
            return
        }
        ChatSlideProbe.afterSlide("sessionList.lastActive") { [weak self] in
            guard let self else { return }
            if self.savedLastActiveTimes != dict {
                self.savedLastActiveTimes = dict
                self.pendingLastActiveByChat = dict
                self.scheduleDebouncedPersistTimes()
            }
            self.resolveAndSaveBySessionId(immediate: false)
        }
    }

    private func scheduleDebouncedPersistTimes() {
        persistTimesWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            ChatSlideProbe.afterSlide("sessionList.lastActivePersist") {
                self?.flushPendingLastActiveTimes()
            }
        }
        persistTimesWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.persistTimesDebounce, execute: work)
    }

    private func flushPendingLastActiveTimes() {
        persistTimesWork?.cancel()
        persistTimesWork = nil
        if let chatTimes = pendingLastActiveByChat {
            pendingLastActiveByChat = nil
            Self.persistTimes(chatTimes, forKey: Self.lastActiveTimeCacheKey, cache: cache)
        }
        if let sessionTimes = pendingLastActiveBySession {
            pendingLastActiveBySession = nil
            Self.persistTimes(sessionTimes, forKey: Self.lastActiveBySessionIdCacheKey, cache: cache)
        }
    }

    /// Encoded and written off the main thread, in order with the row cache's
    /// writes: 42 and 81 KB on Peter's iPhone Duo, which held the main thread
    /// 56-93 ms every couple of seconds while agents worked (5 November 2026;
    /// docs/main-thread.md, rule 1). Encodes first on `cacheWriteQueue`, skips
    /// identical payloads, then commits `cache.set` only when no scroll is held.
    nonisolated private static func persistTimes(_ times: [String: Date], forKey key: String, cache: RipulSessionCache) {
        nonisolated(unsafe) let target = cache
        let cacheId = ObjectIdentifier(cache)
        let gen = purgeGenLock.withLock { purgeGenerationByCache[cacheId] ?? 0 }
        cacheWriteQueue.async {
            guard purgeGenLock.withLock({ (purgeGenerationByCache[cacheId] ?? 0) == gen }) else { return }
            guard let data = try? sortedCacheEncoder.encode(times) else { return }
            let cacheKey = "\(cacheId.hashValue):\(key)"
            guard lastWrittenByKey[cacheKey] != data else { return }
            lastWrittenByKey[cacheKey] = data
            ScrollDeferredDefaults.writeEncodedDataWhenIdle(
                data,
                forKey: key,
                in: target,
                deferKey: "sessionList.\(key)",
                shouldCommit: {
                    purgeGenLock.withLock { (purgeGenerationByCache[cacheId] ?? 0) == gen }
                }
            )
        }
    }

    /// Map chatId timestamps → UnifiedSession.id timestamps using the
    /// current session list (which has ripulSession matched).
    ///
    /// Worked out off the main thread: it visits every row's names, every couple of
    /// seconds while an agent works. The answer is taken only if nothing has replaced
    /// the map since (a restore, a sign-out) and no newer answer is on its way.
    private func resolveAndSaveBySessionId(immediate: Bool = false) {
        let rows = unifiedSessionsUnobserved
        let times = bridge.sessionList.lastActiveTimeByChatId
        let previous = lastActiveBySessionId
        let storeRevision = lastActive.revision
        lastActiveResolveGeneration &+= 1
        let generation = lastActiveResolveGeneration
        Self.cacheWriteQueue.async { [weak self] in
            let updated = Self.lastActiveBySessionId(rows: rows, times: times, previous: previous)
            guard updated != previous else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, generation == self.lastActiveResolveGeneration,
                          self.lastActive.revision == storeRevision else { return }
                    self.lastActive.mergeLive(updated)
                    if immediate {
                        Self.persistTimes(updated, forKey: Self.lastActiveBySessionIdCacheKey, cache: self.cache)
                    } else {
                        self.pendingLastActiveBySession = updated
                        self.scheduleDebouncedPersistTimes()
                    }
                }
            }
        }
    }
    @ObservationIgnored private var lastActiveResolveGeneration = 0

    nonisolated private static func lastActiveBySessionId(
        rows: [UnifiedSession], times: [String: Date], previous: [String: Date]
    ) -> [String: Date] {
        var updated = previous
        for session in rows {
            var best: Date = updated[session.id] ?? .distantPast
            // Check via ripulSession (live matched)
            if let ripul = session.ripulSession {
                if let t = times[ripul.id] { best = max(best, t) }
                if let t = times[ripul.sourceChatId] { best = max(best, t) }
            }
            // Check via matchKeys
            for key in session.matchKeys {
                if let t = times[key] { best = max(best, t) }
            }
            if best > .distantPast {
                updated[session.id] = best
            }
        }
        return updated
    }

    deinit {
        machineRefreshTimer?.invalidate()
        unansweredRetryTask?.cancel()
        remoteChangeReload?.cancel()
        factsRetryTask?.cancel()
        lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
    }

    private func elapsed() -> String {
        String(format: "+%.1fs", CFAbsoluteTimeGetCurrent() - startupTime)
    }

    // MARK: - Initial load (replaces the view's .task block)

    public func initialLoad() {
        log("debug_timeline \(elapsed()) initialLoad called")
        // Fetch local sessions in background — Combine sink will rematch green dots.
        Task { [weak self] in await self?.fetchSessionsUntilLoaded() }

        // Don't call loadRemoteSessions here — relay needs auth (Clerk JWT) to
        // establish WebSocket connections. Without auth, the relay creates temporary
        // connections that fail and enter a 10s×3 retry loop (~33s wasted).
        // refreshAfterAuth() handles the first real load once auth arrives.
        initialLoadTask = Task { [weak self] in
            guard let self else { return }
            log("debug_timeline \(elapsed()) loadMachinesFromAPI START (pre-auth, from cache)")
            await loadMachinesFromAPI()
            log("debug_timeline \(elapsed()) loadMachinesFromAPI END — \(machines.count) machines")
        }

        // Periodic refresh keeps lastSeenAt timestamps fresh so isOnline stays
        // accurate. Without this, machines appear offline after the TTL expires
        // because SwiftUI has no way to re-evaluate the time-based computed property.
        startMachineRefreshTimer()
        startLifecycleObservers()
    }

    /// The 30s machine poll is a UI-freshness aid — it must not keep the radio
    /// warm while the app is backgrounded. AgentScreen's willEnterForeground
    /// refresh() covers the immediate re-fetch on return.
    private func startLifecycleObservers() {
        #if os(iOS)
        guard !hasStartedLifecycleObservers else { return }
        hasStartedLifecycleObservers = true
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAppInBackground = true
                self.unansweredRetryTask?.cancel()
                self.unansweredRetryTask = nil
                self.stopMachineRefreshTimer()
            }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAppInBackground = false
                self.startMachineRefreshTimer()
            }
        })
        #endif
    }

    public func stopMachineRefreshTimer() {
        machineRefreshTimer?.invalidate()
        machineRefreshTimer = nil
    }

    private func startMachineRefreshTimer() {
        machineRefreshTimer?.invalidate()
        machineRefreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await ChatSlideProbe.waitForScrollRest()
                guard let self, !self.isAppInBackground else { return }
                await self.loadMachinesFromAPI()
            }
        }
    }

    /// Called when auth token becomes available — cancels the initial retry loop
    /// and runs a fresh load with a real token.
    public func refreshAfterAuth() async {
        guard !hasRefreshedAfterAuth else { return }
        hasRefreshedAfterAuth = true
        // Cancel initialLoad if still running (just machine fetch, no relay)
        initialLoadTask?.cancel()
        initialLoadTask = nil
        await loadMachinesFromAPI()
        // Re-fetch local sessions so relay pairings (hostChatId) are up-to-date
        // before the rebuild. The push-triggered fetch may have run before the
        // relay connected, producing sessions without hostChatId dedup keys.
        await bridge.fetchSessions()
        hasCompletedAuthRefresh = true
        factsDirty = true
        await refreshSessionListFacts()
        // Load remote sessions in background — don't block the session list on relay connections.
        // loadRemoteSessions already does incremental rebuildUnifiedSessions() as each machine
        // responds, so local sessions appear immediately and remote ones trickle in.
        Task { [weak self] in
            guard let self else { return }
            await self.loadRemoteSessions(force: true)
        }
    }

    /// Called on foreground / manual refresh. Invites are not fetched here:
    /// `RipulInviteManager` reads them on foreground by itself, and the list's
    /// pull-to-refresh asks it alongside this (`RipulSessionsView`).
    public func refresh() async {
        if dataSource != nil { await loadDirectSessions(); return }
        factsDirty = true
        guard listCanBeSeen else { refreshOnVisible = true; return }
        await refreshSessionListFacts()
        await loadMachinesFromAPI()
        // A user with no reachable machine (an invited guest, or an owner whose
        // Mac is asleep) has exactly one live source of rows: the web app's tab
        // list. `loadRemoteSessions` returns at its no-machines guard without
        // touching it, so without this a foreground refresh did nothing.
        if scannableMachines.isEmpty { await bridge.fetchSessions() }
        await loadRemoteSessions(force: true)
    }

    // MARK: - Remote sessions

    /// Minimum cached active row count before shrink-debouncing holds a sudden
    /// >50% drop for one confirmation scan (keeps tiny lists and empty resets immediate).
    static let shrinkDebounceMinRows = 8
    /// Maximum automatic quiet retries per machine after a dropout or partial scan.
    static let maxUnansweredRetriesPerMachine = 2

    struct MachineBucketReconciliation: Equatable {
        enum Outcome: Equatable {
            /// Comms dropout (`answered == false`): preserve previous bucket unchanged.
            case keepPrevious
            /// Partial host scan (`failedProviders` non-empty): keep previous rows
            /// for failed providers alongside fresh rows from healthy providers.
            case replacePartial([RemoteSessionInfo])
            /// Unexpected >50% shrink from a previously healthy bucket: hold
            /// previous rows plus any brand-new incoming rows for one confirmation scan.
            case holdPendingShrink([RemoteSessionInfo])
            /// Complete authoritative scan accepted cleanly.
            case replaceClean([RemoteSessionInfo])
        }
        let outcome: Outcome
        let needsRetry: Bool
        let isConfirmationRetry: Bool
    }

    nonisolated static func providerKey(of session: RemoteSessionInfo) -> String {
        if let provider = session.provider, !provider.isEmpty { return provider }
        if let colon = session.id.firstIndex(of: ":") {
            return String(session.id[..<colon])
        }
        return ""
    }

    /// Reconcile one machine's incoming scan answer against its cached bucket:
    /// - Failed scans (`answered == false`) preserve cached rows untouched.
    /// - Partial scans (`failedProviders` non-empty) preserve cached rows for
    ///   the failed providers while updating healthy ones.
    /// - Sudden >50% drops from a non-trivial cached bucket wait for one
    ///   confirmation scan before evicting rows (bypassed when replacing a D1 seed).
    nonisolated static func reconcileMachineBucket(
        previous: [RemoteSessionInfo],
        answer: AgentBridge.RemoteSessionsScanAnswer,
        recentlyArchivedIds: Set<String>,
        hasPendingShrink: Bool,
        skipShrinkDebounce: Bool = false
    ) -> MachineBucketReconciliation {
        guard answer.answered else {
            return MachineBucketReconciliation(outcome: .keepPrevious, needsRetry: true, isConfirmationRetry: false)
        }

        if !answer.failedProviders.isEmpty {
            let incomingIds = Set(answer.sessions.map(\.id))
            let incomingCanonical = Set(answer.sessions.map(UnifiedSession.canonicalChatIdentity(for:)))
            let retained = previous.filter { row in
                !incomingIds.contains(row.id)
                    && !incomingCanonical.contains(UnifiedSession.canonicalChatIdentity(for: row))
                    && !recentlyArchivedIds.contains(row.id)
                    && answer.failedProviders.contains(providerKey(of: row))
            }
            return MachineBucketReconciliation(
                outcome: .replacePartial(answer.sessions + retained),
                needsRetry: true,
                isConfirmationRetry: false
            )
        }

        if !skipShrinkDebounce {
            let previousActive = previous.filter { !recentlyArchivedIds.contains($0.id) }
            if previousActive.count >= shrinkDebounceMinRows {
                let incomingIds = Set(answer.sessions.map(\.id))
                let incomingCanonical = Set(answer.sessions.map(UnifiedSession.canonicalChatIdentity(for:)))
                let surviving = previousActive.reduce(0) { count, row in
                    let matched = incomingIds.contains(row.id)
                        || incomingCanonical.contains(UnifiedSession.canonicalChatIdentity(for: row))
                    return count + (matched ? 1 : 0)
                }
                let half = previousActive.count / 2
                let isSuddenCliff = answer.sessions.count < half && surviving < half
                if isSuddenCliff && !hasPendingShrink {
                    let held = previousActive.filter { row in
                        !incomingIds.contains(row.id)
                            && !incomingCanonical.contains(UnifiedSession.canonicalChatIdentity(for: row))
                    }
                    return MachineBucketReconciliation(
                        outcome: .holdPendingShrink(answer.sessions + held),
                        needsRetry: true,
                        isConfirmationRetry: true
                    )
                }
            }
        }

        return MachineBucketReconciliation(
            outcome: .replaceClean(answer.sessions),
            needsRetry: false,
            isConfirmationRetry: false
        )
    }

    /// Populate per-machine buckets from the cross-Mac Cloudflare D1 catalog
    /// ONLY for enabled machines that have neither answered live nor cached rows yet.
    nonisolated static func mergeCatalogSeed(
        _ catalogSessions: [RemoteSessionInfo],
        into buckets: inout [String: [RemoteSessionInfo]],
        enabledMachineIds: Set<String>,
        answeredMachineIds: Set<String>,
        recentlyArchivedIds: Set<String>
    ) -> Set<String> {
        var grouped: [String: [RemoteSessionInfo]] = [:]
        for session in catalogSessions {
            guard let mid = session.machineId,
                  enabledMachineIds.contains(mid),
                  !answeredMachineIds.contains(mid),
                  (buckets[mid]?.isEmpty ?? true),
                  !recentlyArchivedIds.contains(session.id)
            else { continue }
            grouped[mid, default: []].append(session)
        }
        var seeded: Set<String> = []
        for (mid, rows) in grouped where !rows.isEmpty {
            buckets[mid] = rows
            seeded.insert(mid)
        }
        return seeded
    }

    private func scheduleUnansweredRetry(machineIds: Set<String>, isConfirmation: Bool) {
        guard dataSource == nil, !isAppInBackground else { return }
        let eligible = machineIds.filter { id in
            guard let machine = machines.first(where: { $0.machineId == id }),
                  machine.isOnline && !machine.isDisabled(cache: cache) else { return false }
            if isConfirmation { return true }
            return retryAttemptsByMachineId[id, default: 0] < Self.maxUnansweredRetriesPerMachine
        }
        guard !eligible.isEmpty else { return }
        pendingRetryMachineIds.formUnion(eligible)
        guard unansweredRetryTask == nil else { return }

        let maxPriorAttempt = eligible.map { retryAttemptsByMachineId[$0, default: 0] }.max() ?? 0
        let delaySeconds: Double = isConfirmation ? 2.5 : (maxPriorAttempt == 0 ? 3.5 : 9.0)
        unansweredRetryTask = Task { [weak self] in
            defer { self?.unansweredRetryTask = nil }
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard let self, !Task.isCancelled, !self.isAppInBackground else { return }
            while self.remoteScanInFlight {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled || self.isAppInBackground { return }
            }
            // Wait until scrolling/sliding settles before firing a background
            // quiet retry so partial-scan retries never burst mid-scroll.
            await ChatSlideProbe.waitForScrollRest()
            guard !Task.isCancelled, !self.isAppInBackground else { return }
            let targets = self.pendingRetryMachineIds.filter { id in
                guard let machine = self.machines.first(where: { $0.machineId == id }),
                      machine.isOnline && !machine.isDisabled(cache: self.cache) else { return false }
                if self.pendingShrinkMachineIds.contains(id) { return true }
                return self.retryAttemptsByMachineId[id, default: 0] < Self.maxUnansweredRetriesPerMachine
            }
            self.pendingRetryMachineIds.subtract(targets)
            guard !targets.isEmpty else { return }
            for id in targets where !self.pendingShrinkMachineIds.contains(id) {
                self.retryAttemptsByMachineId[id, default: 0] += 1
            }
            self.bridge.handleConsoleLog("LOG: [SESSIONS] quiet retry for \(targets.count) machine(s): \(targets.sorted().joined(separator: ","))")
            await self.loadRemoteSessions(force: true, machineIds: targets)
        }
    }

    public func loadRemoteSessions(force: Bool = false, machineIds: Set<String>? = nil) async {
        if dataSource != nil { await loadDirectSessions(); return }
        bridge.logSessionStartMarker("ios.sessions_load_enter", extra: "force=\(force) machines=\(machines.count) isLoading=\(remoteScanInFlight)")
        guard !machines.isEmpty else {
            log("loadRemoteSessions: no machines")
            bridge.logSessionStartMarker("ios.sessions_load_skip", extra: "reason=no_machines")
            // Nothing to wait for: the tab list is the truth. Build (and
            // persist) from it now rather than on some later publish.
            rebuildUnifiedSessions()
            return
        }
        guard !remoteScanInFlight else {
            log("loadRemoteSessions: skipped (already loading)")
            bridge.logSessionStartMarker("ios.sessions_load_skip", extra: "reason=already_loading")
            return
        }
        // Cooldown: skip if last load completed < 5s ago (unless forced)
        if !force, let last = lastLoadCompleted, Date().timeIntervalSince(last) < 5 {
            log("loadRemoteSessions: skipped (cooldown, \(String(format: "%.1f", Date().timeIntervalSince(last)))s ago)")
            bridge.logSessionStartMarker("ios.sessions_load_skip", extra: "reason=cooldown")
            return
        }
        if machineIds == nil {
            unansweredRetryTask?.cancel()
            unansweredRetryTask = nil
            pendingRetryMachineIds.removeAll()
            retryAttemptsByMachineId.removeAll()
        }
        beginRemoteScan()
        // No `sessions_load_start` marker: it fired on the same millisecond as
        // `sessions_load_enter` directly above and carried no field of its own.
        // `enter` says a pass began, `_skip` says why one didn't, `_end` carries
        // the timings — a fourth line in that sequence is pure duplication.
        // Rebuild accounting for THIS pass. `rebuildMs` is what the main actor —
        // and therefore touch delivery — actually lost to rebuilding, and
        // `changed` is how many machines came back with new data: the number the
        // per-machine path runs one rebuild for. Coalesced, `rebuilds` should
        // read 1 against a `changed` of however many machines answered.
        rebuildCount = 0
        rebuildElapsed = 0
        var changedMachines = 0
        let passStarted = Date()
        defer {
            endRemoteScan()
            lastLoadCompleted = Date()
            bridge.logSessionStartMarker(
                "ios.sessions_load_end",
                extra: "rebuilds=\(rebuildCount)"
                    + " changed=\(changedMachines)"
                    + " rebuildMs=\(Int(rebuildElapsed * 1000))"
                    + " passMs=\(Int(Date().timeIntervalSince(passStarted) * 1000))"
                    + " rows=\(unifiedSessions.count)"
            )
        }

        let enabledMachines = machines.filter { !$0.isDisabled(cache: cache) }
        let enabledMachineIds = Set(enabledMachines.map(\.machineId))
        var onlineMachines = enabledMachines.filter(\.isOnline)
        let disabledCount = machines.count - enabledMachines.count
        log("loadRemoteSessions: \(machines.count) machines (\(onlineMachines.count) online, \(disabledCount) disabled)")

        // Cold-cache seed from Cloudflare D1 when local cache is empty or any
        // enabled Mac has never populated a bucket on this device yet.
        let shouldSeedCatalog: Bool = machineIds == nil && !hasSeededFromCatalog && (
            unifiedSessions.isEmpty
                || enabledMachines.contains { (remoteSessionsByMachineId[$0.machineId]?.isEmpty ?? true) && !answeredMachineIds.contains($0.machineId) }
        )

        // If all machines appear offline, the cache is probably stale — refresh from API
        if onlineMachines.isEmpty && !machines.isEmpty && disabledCount < machines.count {
            log("loadRemoteSessions: all machines offline (stale cache?) — refreshing from API")
            await loadMachinesFromAPI()
            onlineMachines = machines.filter { $0.isOnline && !$0.isDisabled(cache: cache) }
            log("loadRemoteSessions: after refresh — \(machines.count) machines (\(onlineMachines.count) online)")
            if onlineMachines.isEmpty {
                log("loadRemoteSessions: still no online machines after refresh")
                if shouldSeedCatalog {
                    let catalog = await bridge.queryChatCatalog(includeArchived: false, limit: 180)
                    if catalog.error == nil {
                        hasSeededFromCatalog = true
                        let freshEnabledIds = Set(machines.filter { !$0.isDisabled(cache: cache) }.map(\.machineId))
                        let seededIds = Self.mergeCatalogSeed(
                            catalog.sessions,
                            into: &remoteSessionsByMachineId,
                            enabledMachineIds: freshEnabledIds,
                            answeredMachineIds: answeredMachineIds,
                            recentlyArchivedIds: recentlyArchivedIds
                        )
                        if !seededIds.isEmpty {
                            cachedRemoteMachineIds.formUnion(seededIds)
                            catalogSeededMachineIds.formUnion(seededIds)
                            changedMachines += seededIds.count
                            reflowRemoteSessions()
                        }
                    }
                }
                // Same as having no machine: no scan can arrive, so settle the
                // list from the tab list (plus any catalog seed) instead of leaving it frozen.
                rebuildUnifiedSessions()
                return
            }
        }

        if let machineIds { onlineMachines = onlineMachines.filter { machineIds.contains($0.machineId) } }

        // Rebuild once per PASS, not once per machine — unless there is nothing
        // on screen yet.
        //
        // The per-machine rebuild exists so a slow machine can't leave the list
        // looking empty while it is still being waited on. That only buys
        // anything when the list has no rows to show; once rows are up (every
        // foreground refresh, and any launch seeded from cache) each answering
        // machine re-ran the whole rebuild — derivedMachineNames, then
        // UnifiedSession.build over EVERY session of EVERY machine, a merge map
        // over every existing row, and two whole-collection JSON encodes — all
        // on the main actor, M times for M machines.
        //
        // Foreground is where that bites hardest: every machine's timestamps
        // have moved while the app was away, so none of them take the no-change
        // bail and the amplification is at full strength exactly when the user
        // is tapping. UIKit delivers touches on the main thread, so the cost is
        // not merely a slow list — it is an app that ignores input until the
        // last machine's rebuild has drained.
        //
        // The debug key forces the old per-machine behaviour back on, so the
        // two can be A/B'd on-device against the SAME machine count and session
        // count — the only way the before/after is a measurement rather than an
        // extrapolation. Same pattern as `suppressSessionListUpdates`.
        let forcePerMachine = cache.bool(forKey: Self.perMachineRebuildKey)
        var progressive = unifiedSessions.isEmpty || forcePerMachine
        var pendingRebuild = false
        var retryMachines: Set<String> = []
        var confirmationRetryMachines: Set<String> = []

        enum ScanPiece {
            case mac(String, AgentBridge.RemoteSessionsScanAnswer)
            case catalog(AgentBridge.CatalogQueryResult)
        }

        // Fetch all machines (plus optional cold D1 seed) in parallel.
        // Preserve each machine's cached bucket on comms dropout or partial
        // host failure so transient Mac CPU pressure never causes count dips.
        let includeIds = buildSessionListIncludeIds()
        await withTaskGroup(of: ScanPiece.self) { group in
            for machine in onlineMachines {
                group.addTask {
                    let answer = await self.bridge.listRemoteSessionsResult(machineId: machine.machineId, include: includeIds)
                    return .mac(machine.machineId, answer)
                }
            }
            if shouldSeedCatalog {
                group.addTask {
                    .catalog(await self.bridge.queryChatCatalog(includeArchived: false, limit: 180))
                }
            }
            for await piece in group {
                switch piece {
                case .catalog(let catalog):
                    guard catalog.error == nil else { continue }
                    hasSeededFromCatalog = true
                    let seededIds = Self.mergeCatalogSeed(
                        catalog.sessions,
                        into: &remoteSessionsByMachineId,
                        enabledMachineIds: enabledMachineIds,
                        answeredMachineIds: answeredMachineIds,
                        recentlyArchivedIds: recentlyArchivedIds
                    )
                    guard !seededIds.isEmpty else { continue }
                    cachedRemoteMachineIds.formUnion(seededIds)
                    catalogSeededMachineIds.formUnion(seededIds)
                    changedMachines += seededIds.count
                    if progressive {
                        reflowRemoteSessions()
                        rebuildUnifiedSessions()
                        // Now that the cross-Mac D1 seed is on screen, coalesce
                        // the incoming live Mac answers into one final rebuild.
                        if !forcePerMachine { progressive = false }
                    } else {
                        pendingRebuild = true
                    }

                case .mac(let machineId, let answer):
                    let old = remoteSessionsByMachineId[machineId] ?? []
                    let reconciliation = Self.reconcileMachineBucket(
                        previous: old,
                        answer: answer,
                        recentlyArchivedIds: recentlyArchivedIds,
                        hasPendingShrink: pendingShrinkMachineIds.contains(machineId),
                        skipShrinkDebounce: catalogSeededMachineIds.contains(machineId)
                    )

                    let nextBucket: [RemoteSessionInfo]
                    switch reconciliation.outcome {
                    case .keepPrevious:
                        // Comms dropout — preserve the previously cached bucket
                        // untouched and leave `hasLoadedRemoteSessions` unchanged
                        // so a transient failure never wipes disk cache or UI rows.
                        answeredMachineIds.remove(machineId)
                        if !old.isEmpty { cachedRemoteMachineIds.insert(machineId) }
                        retryMachines.insert(machineId)
                        bridge.handleConsoleLog("LOG: [SESSIONS] keeping \(old.count) cached row(s) for unanswered machine \(machineId)")
                        continue

                    case .replacePartial(let merged):
                        answeredMachineIds.remove(machineId)
                        catalogSeededMachineIds.remove(machineId)
                        if !merged.isEmpty { cachedRemoteMachineIds.insert(machineId) }
                        lastAnsweredAtByMachineId[machineId] = Date()
                        if !hasLoadedRemoteSessions { hasLoadedRemoteSessions = true }
                        retryMachines.insert(machineId)
                        bridge.handleConsoleLog("LOG: [SESSIONS] partial scan from \(machineId) (failedProviders=\(answer.failedProviders.sorted().joined(separator: ","))); kept \(merged.count) row(s)")
                        nextBucket = merged

                    case .holdPendingShrink(let merged):
                        answeredMachineIds.remove(machineId)
                        pendingShrinkMachineIds.insert(machineId)
                        if !merged.isEmpty { cachedRemoteMachineIds.insert(machineId) }
                        if !hasLoadedRemoteSessions { hasLoadedRemoteSessions = true }
                        confirmationRetryMachines.insert(machineId)
                        bridge.handleConsoleLog("LOG: [SESSIONS] holding sudden shrink on \(machineId) (\(old.count) -> \(answer.sessions.count)) pending confirmation")
                        nextBucket = merged

                    case .replaceClean(let fresh):
                        answeredMachineIds.insert(machineId)
                        catalogSeededMachineIds.remove(machineId)
                        pendingShrinkMachineIds.remove(machineId)
                        retryAttemptsByMachineId.removeValue(forKey: machineId)
                        pendingRetryMachineIds.remove(machineId)
                        lastAnsweredAtByMachineId[machineId] = Date()
                        if !hasLoadedRemoteSessions { hasLoadedRemoteSessions = true }
                        nextBucket = fresh
                    }

                    remoteSessionsByMachineId[machineId] = nextBucket

                    // Only rebuild if this machine's data actually changed
                    guard nextBucket != old else { continue }
                    changedMachines += 1

                    if progressive {
                        reflowRemoteSessions()
                        rebuildUnifiedSessions()
                    } else {
                        pendingRebuild = true
                    }
                }
            }
        }

        if pendingRebuild {
            reflowRemoteSessions()
            rebuildUnifiedSessions()
        }

        // Final check: if all machines returned empty and we had sessions before,
        // rebuild once so the list reflects the empty state. (The coalesced
        // rebuild above already reflowed to empty in that case, so this only
        // fires on the progressive path or when nothing was marked dirty.)
        if remoteSessionsByMachineId.values.allSatisfy({ $0.isEmpty }) && remoteSessions.contains(where: { !olderOnlyIds.contains($0.id) }) {
            reflowRemoteSessions()
            rebuildUnifiedSessions()
        }

        // Schedule a quiet targeted retry for any Mac that timed out, returned
        // a partial provider set, or tripped the unexpected-shrink guard.
        if !confirmationRetryMachines.isEmpty {
            scheduleUnansweredRetry(machineIds: confirmationRetryMachines, isConfirmation: true)
        }
        if !retryMachines.isEmpty {
            scheduleUnansweredRetry(machineIds: retryMachines, isConfirmation: false)
        }

        // Tabs for chats quiet for two weeks, judged only on Macs that answered
        // this pass. It used to wait for every Mac to answer, and a browser
        // host that timed out on every pass kept it from ever running on
        // Peter's phone (21 October 2026).
        Task { await tidyQuietTabs() }
    }

    /// Flatten every machine's bucket into the working array, minus anything
    /// archived out from under us. O(all sessions) — which is why the pass above
    /// runs it once rather than per answering machine. Older pages come after,
    /// less any chat a newest list holds: the newest list's row is the live one.
    private func reflowRemoteSessions() {
        let merged = Self.flatten(newest: remoteSessionsByMachineId, older: olderSessionsByMachineId, archived: recentlyArchivedIds)
        olderOnlyIds = merged.olderOnly
        remoteSessions = merged.sessions
    }

    /// Every machine's newest list, then the older pages less any chat a newest
    /// list holds, minus what was archived here. Cross-machine duplicates of the
    /// same session id are collapsed (matching web `useUnifiedSessions`), keeping
    /// the entry whose emitting machine stamped itself as owner and preferring a
    /// real CLI scan (`provider`/`lastModified`) over a tab-fallback echo.
    static func flatten(newest: [String: [RemoteSessionInfo]], older: [String: [RemoteSessionInfo]],
                        archived: Set<String>) -> (sessions: [RemoteSessionInfo], olderOnly: Set<String>) {
        func rank(_ s: RemoteSessionInfo, bucketMachineId: String) -> (Int, Int, Date) {
            let score = (s.machineId == bucketMachineId ? 4 : 0)
                + (s.provider != nil ? 2 : 0)
                + (s.lastModified != nil ? 1 : 0)
            return (score, s.isRunning ? 1 : 0, s.lastModified ?? s.createdAt)
        }
        var flat: [RemoteSessionInfo] = []
        var indexByChatKey: [String: (index: Int, bucketMachineId: String)] = [:]
        for (machineId, list) in newest.sorted(by: { $0.key < $1.key }) {
            for session in list {
                let canon = UnifiedSession.canonicalChatIdentity(for: session)
                let dedupKey = canon.isEmpty ? session.id : canon
                if let existing = indexByChatKey[dedupKey] {
                    let incumbent = flat[existing.index]
                    if rank(session, bucketMachineId: machineId) > rank(incumbent, bucketMachineId: existing.bucketMachineId) {
                        flat[existing.index] = session
                        indexByChatKey[dedupKey] = (existing.index, machineId)
                    }
                } else {
                    indexByChatKey[dedupKey] = (flat.count, machineId)
                    flat.append(session)
                }
            }
        }
        var olderOnly = Set<String>()
        if !older.isEmpty {
            let listedIds = Set(flat.map(\.id))
            let listedCanonical = Set(indexByChatKey.keys)
            var olderByKey: [String: (index: Int, bucketMachineId: String)] = [:]
            for (machineId, page) in older.sorted(by: { $0.key < $1.key }) {
                for session in page {
                    if listedIds.contains(session.id) { continue }
                    let canon = UnifiedSession.canonicalChatIdentity(for: session)
                    let dedupKey = canon.isEmpty ? session.id : canon
                    if listedCanonical.contains(dedupKey) { continue }
                    if let existing = olderByKey[dedupKey] {
                        let incumbent = flat[existing.index]
                        if rank(session, bucketMachineId: machineId) > rank(incumbent, bucketMachineId: existing.bucketMachineId) {
                            olderOnly.remove(incumbent.id)
                            flat[existing.index] = session
                            olderByKey[dedupKey] = (existing.index, machineId)
                            olderOnly.insert(session.id)
                        }
                    } else {
                        olderByKey[dedupKey] = (flat.count, machineId)
                        flat.append(session)
                        olderOnly.insert(session.id)
                    }
                }
            }
        }
        if !archived.isEmpty {
            flat.removeAll { archived.contains($0.id) }
        }
        return (flat, olderOnly)
    }

    // MARK: - Quiet tabs

    /// How long a chat goes unused, on its Mac and here, before this device
    /// closes its tab.
    static let quietTabDays: Double = 14
    /// When the next tidy may run (seconds since 1970): six hours after one
    /// that reached a Mac able to page, half an hour after one that did not,
    /// so a Mac app updated in between is used soon.
    /// Versioned: a tidy that judged tabs by their rows found none on Peter's
    /// phone and put the next one six hours off; the one judging by each Mac's
    /// own list should not wait for that.
    static let quietTabsNextTidyKey = "ripul.quietTabsNextTidyAt.v2"
    @ObservationIgnored private var isTidyingQuietTabs = false

    /// Close this device's tabs for chats on a Mac nobody has used for two
    /// weeks. Every chat opened here kept a tab: Peter's phone held 462, 309
    /// of them unopened for over two weeks, and each change to them rewrote
    /// 288 KB (21 October 2026). Only tabs on Macs that answer older pages are
    /// closed, so each chat stays a page of Older Chats away, and nothing on
    /// the Mac is stopped. After a refresh, at most every six hours, on the
    /// Macs that answered it.
    func tidyQuietTabs(now: Date = Date()) async {
        guard dataSource == nil, bridge.isSessionsReady, !isTidyingQuietTabs else { return }
        if let next = cache.object(forKey: Self.quietTabsNextTidyKey) as? Double, now.timeIntervalSince1970 < next { return }
        let answered = scannableMachines.filter { answeredMachineIds.contains($0.machineId) }
        guard !answered.isEmpty else { return }
        isTidyingQuietTabs = true
        defer { isTidyingQuietTabs = false }
        cache.set(now.timeIntervalSince1970 + 30 * 60, forKey: Self.quietTabsNextTidyKey)
        // A Mac pages when it answers a one-chat page with a chat. A host with
        // no CLI chats (a browser host) answers an empty page and no error,
        // and an older page will never bring its chats back.
        var paging: [RemoteMachine] = []
        for machine in answered {
            let probe = await bridge.listOlderRemoteSessions(machineId: machine.machineId, before: now, limit: 1)
            if probe.error == nil, !probe.sessions.isEmpty { paging.append(machine) }
        }
        guard !paging.isEmpty else {
            bridge.handleConsoleLog("LOG: [QuietTabs] no Mac answers older pages; next try in 30 min")
            return
        }
        cache.set(now.timeIntervalSince1970 + 6 * 3600, forKey: Self.quietTabsNextTidyKey)
        let store = bridge.sessionList
        let activeId = bridge.activeSessionId
        let pagingMachines = Dictionary(paging.map { ($0.machineId, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        let candidates = Self.quietTabCandidates(tabs: bridge.sessions, listed: remoteSessionsByMachineId,
                                                 pagingMachines: pagingMachines, now: now) { tab in
            let keys = [tab.id, tab.sourceChatId, tab.hostChatId].compactMap { $0 }
            return tab.id == activeId || store.isPinned(anyOf: keys) || store.isUnread(anyOf: keys)
                || keys.contains(where: store.isWorkingOrAsking) || PendingQuestionStore.shared.first(anyOf: keys) != nil
        }
        let tabs = bridge.sessions.count
        let closed = candidates.isEmpty ? [] : await bridge.closeQuietSessions(ids: candidates, idleDays: Self.quietTabDays)
        bridge.handleConsoleLog("LOG: [QuietTabs] \(tabs) tabs, paging: \(paging.map(\.displayName).sorted().joined(separator: ", ")); "
            + "\(candidates.count) quiet, \(closed.count) closed; next in 6 h")
        guard !closed.isEmpty else { return }
        recentlyClosedLocalIds.formUnion(closed)
        rebuildUnifiedSessions()
    }

    /// The tabs to close for being quiet: a chat on a Mac that answers older
    /// pages, opened here and last replied to over two weeks ago, not in use,
    /// and which that Mac's two-week list leaves out or lists as quiet. Judged
    /// on the Mac's own list (`listed`, by machine id), by chat: a tab keeps the
    /// name its Mac had when it was paired (311 of Peter's 462 tabs carried two
    /// old names, 21 October 2026), and a renamed Mac's tab is drawn as a row of
    /// its own that says nothing about the chat. A tab from before machine ids
    /// were sent is matched to a Mac by name. `pagingMachines` is id to name.
    static func quietTabCandidates(tabs: [ChatSession], listed: [String: [RemoteSessionInfo]],
                                   pagingMachines: [String: String], now: Date,
                                   inUse: (ChatSession) -> Bool) -> [String] {
        let since = now.addingTimeInterval(-quietTabDays * 86_400)
        let idByName = Dictionary(pagingMachines.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        // Each paging Mac's listed chats, by the conversation's uuid.
        var chatsByMac: [String: [String: RemoteSessionInfo]] = [:]
        for machineId in pagingMachines.keys {
            var byChat: [String: RemoteSessionInfo] = [:]
            for chat in listed[machineId] ?? [] {
                for key in [chat.sourceChatId, chat.hostChatId].compactMap({ $0 }) {
                    byChat[UnifiedSession.cliUuid(for: key)] = chat
                }
            }
            chatsByMac[machineId] = byChat
        }
        return tabs.compactMap { tab in
            let machineId = tab.remoteMachineId ?? tab.remoteMachineName.flatMap { idByName[$0] }
            guard let machineId, let chats = chatsByMac[machineId],
                  tab.isSharedGuest != true, tab.hostChatId != nil,
                  tab.createdAt < since, (tab.latestHumanReplyAt ?? .distantPast) < since,
                  !inUse(tab) else { return nil }
            let keys = [tab.hostChatId, tab.sourceChatId].compactMap { $0 }.map(UnifiedSession.cliUuid(for:))
            if let chat = keys.lazy.compactMap({ chats[$0] }).first {
                // Listed: it goes only if the Mac says it has been quiet.
                guard !chat.isRunning, (chat.lastModified ?? chat.createdAt) < since else { return nil }
            }
            return tab.id
        }
    }

    // MARK: - Older chats

    /// How many chats one page asks a Mac for.
    static let olderPageSize = 50

    /// Whether Older Chats has anything left to fetch: a Mac this device can
    /// reach that has not given all its chats, or the cross-Mac D1 catalog
    /// (covers asleep/offline Macs).
    public var hasMoreOlderSessions: Bool {
        guard dataSource == nil else { return false }
        if scannableMachines.contains(where: { !olderExhaustedMachineIds.contains($0.machineId) }) {
            return true
        }
        return !machines.isEmpty && !catalogOlderExhausted
    }

    /// Whether Older Chats has fetched every reachable Mac's chats (and the catalog).
    public var hasLoadedAllOlderSessions: Bool {
        (!olderExhaustedMachineIds.isEmpty || catalogOlderExhausted) && !hasMoreOlderSessions
    }

    /// Collect canonical IDs (pinned + ancestors of pinned children + unread)
    /// that the Mac host should guarantee in its newest session list regardless
    /// of age or recency rank.
    private func buildSessionListIncludeIds() -> [String] {
        Self.sessionListIncludeIds(
            pinnedKeys: bridge.sessionList.pinnedChatKeysUnobserved,
            unreadIds: bridge.sessionList.unreadChatIds,
            placements: sessionPlacements,
            sessions: remoteSessions
        )
    }

    static func sessionListIncludeIds(
        pinnedKeys: Set<String>,
        unreadIds: Set<String>,
        placements: [String: String],
        sessions: [RemoteSessionInfo]
    ) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        func add(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("mac_") else { return }
            let key: String = {
                if let colon = trimmed.firstIndex(of: ":") {
                    let prefix = String(trimmed[..<colon])
                    if ["claude-cli", "codex-cli", "codex-shared-cli", "antigravity-cli"].contains(prefix) {
                        return trimmed
                    }
                }
                return UnifiedSession.canonicalKey(trimmed)
            }()
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            out.append(key)
        }
        let sortedPinned = pinnedKeys.sorted()
        for key in sortedPinned { add(key) }
        for ancestor in pinnedAncestorKeys(for: sortedPinned, placements: placements, sessions: sessions) {
            add(ancestor)
        }
        for key in unreadIds.sorted() { add(key) }
        return Array(out.prefix(150))
    }

    /// Resolve ancestor parent keys for `keys` from explicit placements and
    /// already-loaded `startedBy` links so a pinned child's parent stays loaded
    /// alongside it instead of leaving the child orphaned at the top level.
    static func pinnedAncestorKeys(
        for keys: [String],
        placements: [String: String],
        sessions: [RemoteSessionInfo]
    ) -> [String] {
        guard !keys.isEmpty else { return [] }
        var startedByByKey: [String: SessionStartedBy] = [:]
        for row in sessions {
            guard let starter = row.startedBy else { continue }
            startedByByKey[row.id] = starter
            startedByByKey[row.sourceChatId] = starter
            if let host = row.hostChatId { startedByByKey[host] = starter }
        }
        return SessionFamilies.ancestorKeys(for: keys, placements: placements, startedByByKey: startedByByKey)
    }

    /// Hydrate any server-pinned chats (and the parents they sit under) missing
    /// from the currently loaded lists — e.g. a pinned chat or its parent older
    /// than 14 days on an asleep Mac — from D1 + online Macs.
    private func hydrateMissingPinnedSessions(_ pinnedKeys: [String]) async {
        guard dataSource == nil else { return }
        var frontier = pinnedKeys + Self.pinnedAncestorKeys(
            for: pinnedKeys,
            placements: sessionPlacements,
            sessions: remoteSessions
        )
        for _ in 0..<8 {
            var present = Set<String>()
            for row in remoteSessions {
                present.insert(UnifiedSession.canonicalKey(row.id))
                present.insert(UnifiedSession.canonicalKey(row.sourceChatId))
                present.insert(UnifiedSession.cliUuid(for: row.sourceChatId))
                if let host = row.hostChatId {
                    present.insert(UnifiedSession.canonicalKey(host))
                    present.insert(UnifiedSession.cliUuid(for: host))
                }
            }
            var seenMissing = Set<String>()
            let missing = frontier.filter { raw in
                let canon = UnifiedSession.canonicalKey(raw)
                guard !canon.isEmpty, !canon.hasPrefix("mac_") else { return false }
                let bare: String = {
                    if let colon = canon.firstIndex(of: ":") {
                        let suffix = String(canon[canon.index(after: colon)...])
                        if !suffix.isEmpty { return suffix }
                    }
                    return canon
                }()
                let uuid = UnifiedSession.cliUuid(for: bare)
                guard !hydratedPinnedKeys.contains(canon), !hydratedPinnedKeys.contains(bare) else { return false }
                guard !present.contains(canon), !present.contains(bare), !present.contains(uuid) else { return false }
                return seenMissing.insert(bare).inserted
            }
            guard !missing.isEmpty else { break }
            for k in missing {
                let canon = UnifiedSession.canonicalKey(k)
                hydratedPinnedKeys.insert(canon)
                if let colon = canon.firstIndex(of: ":") {
                    let suffix = String(canon[canon.index(after: colon)...])
                    if !suffix.isEmpty { hydratedPinnedKeys.insert(suffix) }
                }
            }

            var fetched: [RemoteSessionInfo] = []
            let online = scannableMachines
            await withTaskGroup(of: [RemoteSessionInfo].self) { group in
                group.addTask {
                    await self.bridge.queryChatCatalog(ids: missing, includeArchived: false, limit: 100).sessions
                }
                for machine in online {
                    group.addTask {
                        await self.bridge.searchRemoteSessions(machineId: machine.machineId, ids: missing, includeArchived: false, limit: 100).sessions
                    }
                }
                for await batch in group { fetched.append(contentsOf: batch) }
            }
            mergeHydratedSessions(fetched)
            guard !fetched.isEmpty else { break }
            let fetchedKeys = fetched.flatMap { [$0.id, $0.sourceChatId] }
            frontier = Self.pinnedAncestorKeys(
                for: fetchedKeys,
                placements: sessionPlacements,
                sessions: remoteSessions
            )
            if frontier.isEmpty { break }
        }
    }

    /// Merge hydrated sessions (from pins, tag/project filters, or D1 catalog) into
    /// `olderSessionsByMachineId` and rebuild the list when new rows arrive.
    private func mergeHydratedSessions(_ incoming: [RemoteSessionInfo]) {
        guard !incoming.isEmpty else { return }
        let newestCanonical = Set(
            remoteSessionsByMachineId.values.flatMap { $0.map(UnifiedSession.canonicalChatIdentity(for:)) }
        )
        var addedAny = false
        for session in incoming {
            let canon = UnifiedSession.canonicalChatIdentity(for: session)
            if !canon.isEmpty && newestCanonical.contains(canon) { continue }
            let bucketId = session.machineId ?? "catalog"
            var bucket = olderSessionsByMachineId[bucketId] ?? []
            if let idx = bucket.firstIndex(where: {
                $0.id == session.id || (!canon.isEmpty && UnifiedSession.canonicalChatIdentity(for: $0) == canon)
            }) {
                let incumbent = bucket[idx]
                let incomingTs = session.lastModified ?? session.createdAt
                let incumbentTs = incumbent.lastModified ?? incumbent.createdAt
                if incomingTs > incumbentTs {
                    bucket[idx] = session
                    olderSessionsByMachineId[bucketId] = bucket
                    addedAny = true
                }
            } else {
                bucket.append(session)
                olderSessionsByMachineId[bucketId] = bucket
                addedAny = true
            }
        }
        if addedAny {
            reflowRemoteSessions()
            rebuildUnifiedSessions()
        }
    }

    /// Prune any stale-provider cached rows for a chat that just moved providers
    /// in-place, then force a fresh host scan so the Agents list immediately shows
    /// only the new provider.
    public func didMigrateSessionProvider(
        chatId: String,
        fromProvider: String? = nil,
        toProvider: String? = nil
    ) {
        let targetCanon = UnifiedSession.canonicalChatIdentity(for: chatId)
        guard !targetCanon.isEmpty else { return }
        let normFrom = fromProvider?.lowercased()
        let normTo = toProvider?.lowercased()
        var mutated = false
        for machineId in Array(olderSessionsByMachineId.keys) {
            if var rows = olderSessionsByMachineId[machineId] {
                let before = rows.count
                rows.removeAll { UnifiedSession.canonicalChatIdentity(for: $0) == targetCanon }
                if rows.count != before {
                    olderSessionsByMachineId[machineId] = rows
                    mutated = true
                }
            }
        }
        if (normFrom != nil && !normFrom!.isEmpty && normFrom != normTo) || (normTo != nil && !normTo!.isEmpty) {
            for machineId in Array(remoteSessionsByMachineId.keys) {
                if var rows = remoteSessionsByMachineId[machineId] {
                    let before = rows.count
                    rows.removeAll { row in
                        guard UnifiedSession.canonicalChatIdentity(for: row) == targetCanon else { return false }
                        let rowProv = Self.providerKey(of: row).lowercased()
                        if let normTo, !normTo.isEmpty {
                            return rowProv != normTo
                        }
                        return rowProv == normFrom
                    }
                    if rows.count != before {
                        remoteSessionsByMachineId[machineId] = rows
                        mutated = true
                    }
                }
            }
        }
        if mutated {
            reflowRemoteSessions()
            rebuildUnifiedSessions()
        }
        Task { [weak self] in
            await self?.loadRemoteSessions(force: true)
        }
    }

    /// Live debounced cross-Mac search across online Macs (`HostChatSearch`) plus
    /// the D1 catalog (covering sleeping/offline Macs). Defaults to titles, repos,
    /// and branches so title searches stay clean; full-text message search is opt-in
    /// via `includeMessages`.
    public func updateRemoteSearch(
        query: String,
        includeArchived: Bool? = nil,
        includeMessages: Bool? = nil
    ) {
        if let includeArchived {
            searchIncludesArchived = includeArchived
        }
        if let includeMessages {
            searchIncludesMessages = includeMessages
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty && includeMessages == nil {
            searchIncludesMessages = false
        }
        searchTask?.cancel()
        searchTask = nil

        guard dataSource == nil, trimmed.count >= 2 else {
            let hadState = !remoteSearchSessions.isEmpty || !remoteSearchSnippetsById.isEmpty
                || !remoteSearchArchivedIds.isEmpty || isSearchingRemote || !remoteSearchQuery.isEmpty
                || includeArchived != nil || includeMessages != nil
            remoteSearchQuery = trimmed
            remoteSearchSessions = []
            remoteSearchSnippetsById = [:]
            remoteSearchArchivedIds = []
            isSearchingRemote = false
            if hadState { remoteSearchRevision &+= 1 }
            return
        }

        let incArchived = searchIncludesArchived
        let incMessages = searchIncludesMessages
        let togglingOption = includeArchived != nil || includeMessages != nil
        if togglingOption {
            remoteSearchQuery = trimmed
            if !incMessages {
                remoteSearchSnippetsById = [:]
            }
            isSearchingRemote = true
            remoteSearchRevision &+= 1
        }

        let queryWords = SessionFamilies.searchQueryTerms(trimmed)

        searchTask = Task { [weak self] in
            // 200 ms debounce so typing stays smooth without firing or rebuilding
            // the session list on every keystroke.
            if !togglingOption {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, !Task.isCancelled else { return }
                self.remoteSearchQuery = trimmed
                if !self.isSearchingRemote {
                    self.isSearchingRemote = true
                }
                self.remoteSearchRevision &+= 1
            }
            guard let self, !Task.isCancelled else { return }

            let online = self.scannableMachines
            var byId: [String: RemoteSessionInfo] = [:]
            var snippets: [String: String] = [:]
            var archivedIds: Set<String> = []

            // Run online host searches and cross-Mac D1 catalog lookup in parallel.
            enum SearchPiece {
                case mac(AgentBridge.RemoteSearchResult)
                case catalog(AgentBridge.CatalogQueryResult)
            }
            var macResults: [AgentBridge.RemoteSearchResult] = []
            var catalogResult: AgentBridge.CatalogQueryResult?

            await withTaskGroup(of: SearchPiece.self) { group in
                for machine in online {
                    group.addTask {
                        .mac(await self.bridge.searchRemoteSessions(
                            machineId: machine.machineId,
                            query: trimmed,
                            includeArchived: incArchived,
                            includeMessages: incMessages,
                            limit: incMessages ? 35 : 60
                        ))
                    }
                }
                group.addTask {
                    .catalog(await self.bridge.queryChatCatalog(
                        query: trimmed,
                        includeArchived: incArchived,
                        limit: 60
                    ))
                }
                for await piece in group {
                    switch piece {
                    case .mac(let r): macResults.append(r)
                    case .catalog(let c): catalogResult = c
                    }
                }
            }
            guard !Task.isCancelled else { return }

            // Guard against older Mac hosts that ignore `includeMessages: false`:
            // in title/metadata mode, drop body-only hits and suppress snippets.
            func matchesMetadata(_ s: RemoteSessionInfo) -> Bool {
                guard !queryWords.isEmpty else { return false }
                let hay = [s.customTitle, s.aiTitle, s.displayName, s.projectName, s.gitBranch]
                    .compactMap { $0?.lowercased() }
                    .joined(separator: " ")
                return queryWords.allSatisfy { hay.contains($0) }
            }

            // Prefer live host hits (live run state + snippets when searching messages),
            // then fill gaps from the D1 catalog (sleeping/offline Macs). Deduplicate
            // by canonical chat identity so moved chats never appear under both old
            // and new providers.
            var byChatKey: [String: (session: RemoteSessionInfo, fromLiveMac: Bool, archived: Bool)] = [:]
            func upsertSearchHit(_ s: RemoteSessionInfo, fromLiveMac: Bool, isArchived: Bool) {
                let canon = UnifiedSession.canonicalChatIdentity(for: s)
                let key = canon.isEmpty ? s.id : canon
                if let existing = byChatKey[key] {
                    let challengerRank = (fromLiveMac ? 1 : 0, isArchived ? 0 : 1, s.lastModified ?? s.createdAt)
                    let incumbentRank = (existing.fromLiveMac ? 1 : 0, existing.archived ? 0 : 1, existing.session.lastModified ?? existing.session.createdAt)
                    if challengerRank > incumbentRank {
                        byChatKey[key] = (s, fromLiveMac, isArchived)
                    }
                } else {
                    byChatKey[key] = (s, fromLiveMac, isArchived)
                }
            }
            for res in macResults {
                for s in res.sessions {
                    if !incMessages && !matchesMetadata(s) { continue }
                    upsertSearchHit(s, fromLiveMac: true, isArchived: res.archivedIds.contains(s.id))
                }
                if incMessages {
                    for (id, text) in res.snippetsById where snippets[id] == nil {
                        snippets[id] = text
                    }
                }
            }
            if let cat = catalogResult {
                for s in cat.sessions {
                    if !incMessages && !matchesMetadata(s) { continue }
                    upsertSearchHit(s, fromLiveMac: false, isArchived: cat.archivedIds.contains(s.id))
                }
            }
            for entry in byChatKey.values {
                byId[entry.session.id] = entry.session
                if entry.archived {
                    archivedIds.insert(entry.session.id)
                }
            }

            let mergedRemote = Array(byId.values).sorted {
                ($0.lastModified ?? $0.createdAt) > ($1.lastModified ?? $1.createdAt)
            }
            var machineNames: [String: String] = [:]
            for s in mergedRemote {
                if let mid = s.machineId,
                   let name = self.machines.first(where: { $0.machineId == mid })?.displayName {
                    machineNames[s.id] = name
                }
            }
            let built = UnifiedSession.build(
                from: mergedRemote,
                localSessions: [],
                machineNames: machineNames,
                tagsByKey: self.sessionTagsByKey
            )

            guard !Task.isCancelled else { return }
            let changed = self.remoteSearchSessions.map(\.id) != built.map(\.id)
                || self.remoteSearchSnippetsById != snippets
                || self.remoteSearchArchivedIds != archivedIds
                || self.isSearchingRemote != false
            self.remoteSearchSessions = built
            self.remoteSearchSnippetsById = snippets
            self.remoteSearchArchivedIds = archivedIds
            self.isSearchingRemote = false
            if changed {
                self.remoteSearchRevision &+= 1
            }
        }
    }

    /// Restore an archived search hit on its Mac host and open it immediately.
    public func restoreAndOpenArchivedSession(
        _ session: UnifiedSession,
        onSelect: @escaping @MainActor (ChatSession) async -> Void,
        onDismiss: @escaping () -> Void
    ) {
        guard let machineId = session.machineId else {
            openSession(session, onSelect: onSelect, onDismiss: onDismiss)
            return
        }
        openingUnifiedSessionId = session.id
        Task { [weak self] in
            guard let self else { return }
            let result = await self.bridge.restoreArchivedSession(machineId: machineId, sessionId: session.id)
            if result.success {
                self.remoteSearchArchivedIds.remove(session.id)
                self.recentlyArchivedIds.remove(session.id)
                self.remoteSearchRevision &+= 1
                self.openSession(session, onSelect: onSelect, onDismiss: onDismiss)
            } else {
                self.openingUnifiedSessionId = nil
                self.openSessionError = result.error ?? "Could not restore archived chat."
            }
        }
    }

    /// Load older chats matching a selected Tag or Project filter from both
    /// online Macs (`HostChatSearch`) and the cross-Mac D1 catalog.
    public func ensureFilteredSessionsLoaded(tag: String?, project: String?) async {
        guard dataSource == nil else { return }
        let cleanTag = tag?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanProject = project?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTag = cleanTag?.isEmpty == false
        let hasProject = cleanProject?.isEmpty == false
        guard hasTag || hasProject else { return }

        let filterKey = "tag:\(cleanTag?.lowercased() ?? "")|project:\(cleanProject?.lowercased() ?? "")"
        guard fetchedFilterKeys.insert(filterKey).inserted else { return }

        isLoadingFilterMatches = true
        defer { isLoadingFilterMatches = false }

        // Resolve locally known chat IDs carrying this tag so online Macs can
        // answer immediately via HostChatSearch even before D1 finishes syncing.
        let tagIds: [String]? = if let cleanTag, !cleanTag.isEmpty {
            sessionTagsByKey.compactMap { (key, tags) -> String? in
                tags.contains(where: { $0.caseInsensitiveCompare(cleanTag) == .orderedSame }) ? key : nil
            }
        } else {
            nil
        }

        let online = scannableMachines
        var fetched: [RemoteSessionInfo] = []
        await withTaskGroup(of: [RemoteSessionInfo].self) { group in
            group.addTask {
                await self.bridge.queryChatCatalog(
                    project: hasProject ? cleanProject : nil,
                    tag: hasTag ? cleanTag : nil,
                    includeArchived: false,
                    limit: 80
                ).sessions
            }
            if hasProject || (tagIds?.isEmpty == false) {
                for machine in online {
                    group.addTask {
                        await self.bridge.searchRemoteSessions(
                            machineId: machine.machineId,
                            projectName: hasProject ? cleanProject : nil,
                            ids: (tagIds?.isEmpty == false) ? tagIds : nil,
                            includeArchived: false,
                            limit: 60
                        ).sessions
                    }
                }
            }
            for await batch in group { fetched.append(contentsOf: batch) }
        }
        mergeHydratedSessions(fetched)
    }

    /// Fetch the next page of older chats from every Mac that has more (plus the
    /// cross-Mac D1 catalog for sleeping/offline Macs), and add them to the list.
    public func loadOlderSessions(matching query: String? = nil) async {
        guard dataSource == nil, !isLoadingOlderSessions else { return }
        let targets = scannableMachines.filter { !olderExhaustedMachineIds.contains($0.machineId) }
        let shouldQueryCatalog = !machines.isEmpty && !catalogOlderExhausted && (query == nil || targets.isEmpty)
        guard !targets.isEmpty || shouldQueryCatalog else { return }
        isLoadingOlderSessions = true
        defer { isLoadingOlderSessions = false }
        let listed = Set(remoteSessions.map(\.id))
        let listedCanonical = Set(remoteSessions.map(UnifiedSession.canonicalChatIdentity(for:)))
        let matches = Self.searchMatcher(query)
        let started = Date()
        var added = 0
        var unanswered: [String] = []
        var needUpdate: [String] = []

        enum OlderOutcome {
            case mac(OlderFetch)
            case catalog(AgentBridge.CatalogQueryResult)
        }

        // Start catalog paging from the oldest currently-loaded session timestamp
        // (or cursor) so infinite scroll extends seamlessly backward in time.
        let catalogBefore: Date = catalogOlderCursor
            ?? remoteSessions.compactMap({ $0.lastModified ?? $0.createdAt }).min()
            ?? started

        await withTaskGroup(of: OlderOutcome.self) { group in
            for machine in targets {
                let start = olderCursorByMachineId[machine.machineId] ?? started
                group.addTask {
                    .mac(await self.fetchOlder(machineId: machine.machineId, from: start, listed: listed, matching: matches))
                }
            }
            if shouldQueryCatalog {
                group.addTask {
                    .catalog(await self.bridge.queryChatCatalog(
                        query: query,
                        includeArchived: false,
                        before: catalogBefore,
                        limit: Self.olderPageSize
                    ))
                }
            }
            for await outcome in group {
                switch outcome {
                case .mac(let fetch):
                    if !fetch.sessions.isEmpty {
                        var bucket = olderSessionsByMachineId[fetch.machineId] ?? []
                        var heldIds = Set(bucket.map(\.id))
                        var heldCanonical = Set(bucket.map(UnifiedSession.canonicalChatIdentity(for:)))
                        for s in fetch.sessions {
                            let canon = UnifiedSession.canonicalChatIdentity(for: s)
                            if heldIds.contains(s.id) || (!canon.isEmpty && (listedCanonical.contains(canon) || heldCanonical.contains(canon))) {
                                continue
                            }
                            bucket.append(s)
                            heldIds.insert(s.id)
                            if !canon.isEmpty { heldCanonical.insert(canon) }
                        }
                        olderSessionsByMachineId[fetch.machineId] = bucket
                    }
                    added += fetch.newCount
                    if let cursor = fetch.cursor { olderCursorByMachineId[fetch.machineId] = cursor }
                    if fetch.exhausted { olderExhaustedMachineIds.insert(fetch.machineId) }
                    if let error = fetch.error {
                        let name = machines.first { $0.machineId == fetch.machineId }?.displayName ?? "A Mac"
                        // The host's own words for a Mac app from before older pages.
                        if error.contains("Ripul Host") { needUpdate.append(name) } else { unanswered.append(name) }
                    }
                case .catalog(let cat):
                    guard cat.error == nil else { continue }
                    var freshCount = 0
                    for s in cat.sessions {
                        let canon = UnifiedSession.canonicalChatIdentity(for: s)
                        if listed.contains(s.id) || (!canon.isEmpty && listedCanonical.contains(canon)) {
                            continue
                        }
                        let bucketId = s.machineId ?? "catalog"
                        var bucket = olderSessionsByMachineId[bucketId] ?? []
                        if !bucket.contains(where: { $0.id == s.id || (!canon.isEmpty && UnifiedSession.canonicalChatIdentity(for: $0) == canon) }) {
                            bucket.append(s)
                            olderSessionsByMachineId[bucketId] = bucket
                            freshCount += 1
                        }
                    }
                    added += freshCount
                    if let next = cat.next, next < catalogBefore {
                        catalogOlderCursor = next
                    } else {
                        catalogOlderExhausted = true
                    }
                }
            }
        }
        let note = added > 0 ? nil : Self.olderSessionsNote(needUpdate: needUpdate.sorted(), unanswered: unanswered.sorted())
        if olderSessionsNote != note { olderSessionsNote = note }
        bridge.handleConsoleLog("LOG: [OlderChats] \(targets.count) machines\(shouldQueryCatalog ? "+catalog" : "")\(query == nil ? "" : " (search)"), \(added) new rows, "
            + "\(needUpdate.count) need an update, \(unanswered.count) unanswered, \(Int(Date().timeIntervalSince(started) * 1000))ms")
        let applyOlder = { [weak self] in
            guard let self else { return }
            self.reflowRemoteSessions()
            self.rebuildUnifiedSessions()
        }
        if added > 0 {
            ChatSlideProbe.afterSlide("sessionModel.olderRebuild", applyOlder)
        } else {
            applyOlder()
        }
    }

    /// Why a tap on Older Chats brought nothing, in one or two sentences.
    static func olderSessionsNote(needUpdate: [String], unanswered: [String]) -> String? {
        func names(_ list: [String]) -> String {
            list.count < 2 ? list.joined() : list.dropLast().joined(separator: ", ") + " and " + list.last!
        }
        var sentences: [String] = []
        if !needUpdate.isEmpty {
            sentences.append("\(names(needUpdate)) \(needUpdate.count == 1 ? "lists" : "list") older chats once Ripul Host is updated.")
        }
        if !unanswered.isEmpty {
            sentences.append("\(names(unanswered)) did not answer.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    struct OlderFetch {
        let machineId: String
        var sessions: [RemoteSessionInfo] = []
        /// How many of `sessions` the list did not hold.
        var newCount = 0
        /// Where the Mac's next page starts; nil when this fetch moved nowhere.
        var cursor: Date?
        var exhausted = false
        var error: String?
    }

    private func fetchOlder(machineId: String, from start: Date, listed: Set<String>,
                            matching: ((RemoteSessionInfo) -> Bool)?) async -> OlderFetch {
        let bridge = self.bridge
        return await Self.pageOlder(machineId: machineId, from: start, listed: listed, pageSize: Self.olderPageSize,
                                    matching: matching) { cursor in
            await bridge.listOlderRemoteSessions(machineId: machineId, before: cursor, limit: Self.olderPageSize)
        }
    }

    /// What a search of the list finds a chat by: multi-word AND match across title, folder or branch.
    static func searchMatcher(_ query: String?) -> ((RemoteSessionInfo) -> Bool)? {
        guard let query else { return nil }
        let terms = SessionFamilies.searchQueryTerms(query)
        guard !terms.isEmpty else { return nil }
        return { s in
            let fields = [s.customTitle, s.aiTitle, s.displayName, s.projectName, s.gitBranch]
                .compactMap { $0?.lowercased() }
            return terms.allSatisfy { term in fields.contains { $0.contains(term) } }
        }
    }

    /// One Mac's pages for one tap: from `start` back, until the pages have
    /// brought half a page the list did not hold (four pages at most), or with
    /// a search, one it did not hold that matches (twenty at most); or the Mac
    /// has no more, or does not answer.
    static func pageOlder(machineId: String, from start: Date, listed: Set<String>, pageSize: Int,
                          matching: ((RemoteSessionInfo) -> Bool)? = nil,
                          page: (Date) async -> AgentBridge.OlderSessionsPage) async -> OlderFetch {
        var fetch = OlderFetch(machineId: machineId)
        var cursor = start
        for _ in 0..<(matching == nil ? 4 : 20) {
            let answer = await page(cursor)
            if let error = answer.error { fetch.error = error; break }
            fetch.sessions += answer.sessions
            let fresh = answer.sessions.filter { !listed.contains($0.id) }
            fetch.newCount += fresh.count
            // A next page that starts no earlier would read this one again.
            guard let next = answer.next, next < cursor else { fetch.exhausted = true; break }
            cursor = next
            fetch.cursor = next
            if let matching {
                if fresh.contains(where: matching) { break }
            } else if fetch.newCount >= pageSize / 2 {
                break
            }
        }
        return fetch
    }

    // MARK: - Machines

    /// Drop everything derived from the PREVIOUS account when the token now
    /// belongs to someone else.
    ///
    /// The cache purge alone is not enough: `init` copied those caches into
    /// `machines`, `unifiedSessions` and the remote-scan map, and this model
    /// survives a sign-out. Both the store and the copies have to go.
    private func discardStateIfAccountChanged() {
        let subject = RipulAccountIdentity.subject(ofJWT: tokenProvider())
        guard RipulAccountScopedCache.reconcile(subject: subject, cache: cache) else { return }
        log("account changed — discarding \(machines.count) machines and \(unifiedSessions.count) sessions")
        bridge.logSessionStartMarker("ios.sessions_account_switch",
                                     extra: "machines=\(machines.count) sessions=\(unifiedSessions.count)")
        machines = []
        unifiedSessions = []
        remoteSessionsByMachineId = [:]
        cachedRemoteMachineIds = []
        answeredMachineIds = []
        lastAnsweredAtByMachineId = [:]
        catalogSeededMachineIds = []
        hasSeededFromCatalog = false
        pendingShrinkMachineIds = []
        retryAttemptsByMachineId = [:]
        pendingRetryMachineIds = []
        unansweredRetryTask?.cancel()
        unansweredRetryTask = nil
        olderSessionsByMachineId = [:]
        olderCursorByMachineId = [:]
        catalogOlderCursor = nil
        catalogOlderExhausted = false
        olderOnlyIds = []
        olderExhaustedMachineIds = []
        olderSessionsNote = nil
        searchTask?.cancel()
        searchTask = nil
        remoteSearchSessions = []
        remoteSearchSnippetsById = [:]
        remoteSearchArchivedIds = []
        remoteSearchQuery = ""
        searchIncludesArchived = false
        searchIncludesMessages = false
        isSearchingRemote = false
        fetchedFilterKeys = []
        hydratedPinnedKeys = []
        allKnownTags = []
        remoteSessions = []
        archivedSessions = []
        hasSuccessfulMachinesResponse = false
        if !lastActive.bySessionId.isEmpty { lastActive.replaceAll([:]) }
        savedLastActiveTimes = nil
        bridge.sessionList.lastActiveTimeByChatId = [:]
    }

    public func loadMachinesFromAPI() async {
        // Whose data is this? Every refresh funnels through here, so this is
        // the one place that sees both a cold launch and an in-place account
        // switch. See `RipulAccountScopedCache` for why nothing else catches
        // the switch: sign-out clears only the token/name/email, the model is a
        // `@StateObject` that outlives it, and the empty-response guard below
        // would otherwise preserve the previous account's machines forever.
        discardStateIfAccountChanged()

        if dataSource != nil { await loadDirectSessions(); return }
        guard let token = tokenProvider() else {
            log("loadMachinesFromAPI: no auth token — skipped")
            return
        }
        guard let fetched = await MachineDirectory.fetch(token: token) else {
            // Fetch FAILED (network / non-200) — keep cache and do NOT mark
            // resolved: "unreachable" must never look like "new account".
            //
            // Report how OLD the kept cache is, not just how big. A record past
            // the 5-minute liveness TTL reads as offline, which takes every
            // machine out of the session scan — "keeping 1 machines" looks
            // healthy while describing data that is days stale and inert.
            let oldest = machines.map(\.lastSeenAt).min() ?? "n/a"
            log("loadMachinesFromAPI: fetch failed — keeping existing \(machines.count) machines "
                + "(oldest lastSeenAt=\(oldest), online=\(machines.filter(\.isOnline).count))")
            return
        }
        if !hasSuccessfulMachinesResponse {
            hasSuccessfulMachinesResponse = true
            ScrollDeferredDefaults.setIfChanged(true, forKey: "ripul.hasSuccessfulMachinesFetch", in: cache, deferKey: "sessionList.hasMachinesFetch")
        }
        // Don't overwrite good data with empty API responses — a transient
        // server-side gap (host past registry TTL) would wipe list AND cache.
        guard !fetched.isEmpty else {
            // Keep only this account's own Macs. A Mac shared through a team
            // is not this account's to remember: an empty answer is exactly
            // what a member removed from the team gets, and keeping it showed
            // them the owner's Mac for good, failing with machine-not-found
            // when they started a chat on it (16 October 2026).
            let own = machines.filter { $0.shared != true }
            if own.count != machines.count {
                log("loadMachinesFromAPI: empty response — dropping \(machines.count - own.count) shared machines")
                machines = own
                RemoteMachine.saveToCache(own, cache: cache)
            }
            log("loadMachinesFromAPI: empty response — keeping existing \(machines.count) machines")
            // An account with no reachable machine has just had that
            // confirmed. Rows built from the tab list before this answer
            // arrived may not have been persisted yet; a rebuild now writes them.
            if scannableMachines.isEmpty { rebuildUnifiedSessions() }
            return
        }
        // The setter decides whether views hear about it (display changes
        // only); the fresh heartbeat is still stored and cached. Defer applying
        // if a scroll/slide started while the request was in flight so a background
        // machine poll never triggers a mid-coast HomeScreen/RipulSessionsView rebuild.
        let ordered = Self.stableOrder(fetched)
        if ordered != machines {
            let apply: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                if ordered != self.machines {
                    ChatSlideProbe.mark("machines stored")
                    self.machines = ordered
                    RemoteMachine.saveToCache(ordered, cache: self.cache)
                }
            }
            if ChatSlideProbe.isHolding {
                ChatSlideProbe.afterSlide("sessionModel.machinesApply", apply)
            } else {
                apply()
            }
        }
    }

    // MARK: - Open session

    private func loadDirectSessions() async {
        guard let dataSource, !remoteScanInFlight else { return }
        beginRemoteScan()
        defer { endRemoteScan() }
        do {
            let snapshot = try await dataSource.load()
            let retained = Set(snapshot.machines.map(\.machineId))
            remoteSessionsByMachineId = remoteSessionsByMachineId.filter { retained.contains($0.key) }
            for (machine, sessions) in snapshot.sessionsByMachineID where retained.contains(machine) {
                remoteSessionsByMachineId[machine] = sessions
            }
            // On the 30s poll: publish only what changed (RipulAgentScreen
            // observes this model and re-renders on every write).
            let ordered = Self.stableOrder(snapshot.machines)
            if machines != ordered { machines = ordered }
            if !hasSuccessfulMachinesResponse { hasSuccessfulMachinesResponse = true }
            hasLoadedRemoteSessions = true
            reflowRemoteSessions()
            RemoteMachine.saveToCache(machines, cache: cache)
            cache.set(true, forKey: "ripul.hasSuccessfulMachinesFetch")
            rebuildUnifiedSessions()
        } catch {
            if connectError != error.localizedDescription { connectError = error.localizedDescription }
        }
    }

    /// An explicit request (a link, Siri, a notification) for the chat a window's restore is
    /// already opening makes its own selection once the restore has selected, with the tab the
    /// restore prepared, so the chat slides in over the list the request showed. Dropped as a
    /// repeat instead, the restore landed as a restore, without a slide: `ripul://open-chat` sent
    /// about 300 ms into a cold launch's restore of the same chat left the Test iPhone 12 on the
    /// Agents list with the chat off the screen beside it (24 November 2026, obs_mwuaqhsl). Taking
    /// the restore over instead (cancelled, the chat opened again) failed in one launch of two:
    /// the second open asked the page before its open function was there ("not ready") and no
    /// chat came, where the restore had used the tab already in hand. Proven on the 12 (6fa16a533,
    /// ABBA, the restore held 6 s by `ripul.debug.holdLaunchRestore` and the link sent inside it):
    /// off, the chat stayed off the screen both times (six layout mismatches each); on, the chat
    /// slid in both times (about 700 ms, none). On by default, stored inverted:
    /// `ripul://perf?default=ripul.sessions.requestFollowsRestoreOff&value=on` turns it off.
    static var requestFollowsRestore: Bool {
        !UserDefaults.standard.bool(forKey: "ripul.sessions.requestFollowsRestoreOff")
    }

    /// Selections that wait for the open under way: a request for the chat a restore is opening
    /// (`requestFollowsRestore`), each run with the restore's tab after its own selection.
    @ObservationIgnored private var selectionsAfterOpen: [@MainActor (ChatSession) async -> Void] = []

    /// `restore`: a window reopening its last chat, which lands without a slide.
    /// `request`: an explicit request, which follows a restore of the same chat already under
    /// way rather than being dropped as a repeat (`requestFollowsRestore`).
    func openSession(
        _ session: UnifiedSession,
        restore: Bool = false,
        request: Bool = false,
        onSelect: @escaping @MainActor (ChatSession) async -> Void,
        onDismiss: @escaping () -> Void
    ) {
        // Repeated taps on the same request are harmless. A DIFFERENT row is
        // new intent, not a duplicate: cancel the old continuation immediately.
        if openingUnifiedSessionId == session.id {
            guard request else { return }
            let follows = openingIsRestore && Self.requestFollowsRestore
            PerfJournal.append("[OPENREQ] \(session.id.suffix(8)) asked for while \(openingIsRestore ? "a restore" : "an open") of it is under way: "
                + (follows ? "selected again after the restore" : "dropped as a repeat"))
            if follows { selectionsAfterOpen.append(onSelect) }
            return
        }
        // Whatever waited for the open being replaced goes with it.
        selectionsAfterOpen.removeAll()
        // Opening the chat is reading it, so a mention in it is done with.
        // The tab's host chat id too: a saved row may not carry it.
        let own = Set(session.readStateKeys)
        let hosts = bridge.sessions.filter { own.contains($0.id) || own.contains($0.sourceChatId) }.compactMap(\.hostChatId)
        PendingQuestionStore.shared.clearMentions(anyOf: session.attentionKeys + hosts)
        sessionOpenTask?.cancel()
        let requestID = UUID()
        sessionOpenRequestID = requestID
        openingUnifiedSessionId = session.id
        openingIsRestore = restore
        bridge.navigatingToSessionId = nil
        openSessionError = nil
        bridge.logSessionStartMarker("ios.open_session_start", extra: "sessionId=\(session.id)")
        sessionOpenTask = Task { [weak self] in
            guard let self else { return }
            defer {
                // An old request must not clear the newer row's spinner.
                if sessionOpenRequestID == requestID {
                    openingUnifiedSessionId = nil
                    sessionOpenTask = nil
                    sessionOpenRequestID = nil
                    openingIsRestore = false
                    selectionsAfterOpen.removeAll()
                }
            }
            do {
                try Task.checkCancellation()
                guard let tab = try await prepareSession(session) else { return }
                try Task.checkCancellation()
                // Closes the gap between the web open returning and focus, so a
                // native-side wait shows up in the trace instead of hiding in
                // [chat-entry] focus_start.
                bridge.logSessionStartMarker("ios.open_session_prepared", extra: "sessionId=\(session.id) chatId=\(tab.sourceChatId)")
                // Keep ownership through focus/readiness and the native slide.
                // The callback runs in this task so cancellation reaches it too.
                await onSelect(tab)
                try Task.checkCancellation()
                // A request for this chat that came while it was being restored: its own
                // selection now, with this tab, rather than a second open of the chat.
                while sessionOpenRequestID == requestID, !selectionsAfterOpen.isEmpty {
                    let selection = selectionsAfterOpen.removeFirst()
                    await selection(tab)
                    try Task.checkCancellation()
                }
                if dataSource == nil, session.machineName != nil {
                    // Catch up after the slide, as before. These chat-scoped
                    // writes must not hold the opening indicator or block taps.
                    Task { [weak self] in
                        guard let self else { return }
                        if let modelId = SessionModelSelectionCache.modelId(cache: cache, session: session, liveTabId: tab.id) {
                            _ = await bridge.setChatModel(chatId: tab.sourceChatId, modelId: modelId)
                        }
                        await loadRemoteSessions()
                    }
                }
            } catch is CancellationError {
                bridge.logSessionStartMarker("ios.open_session_superseded", extra: "sessionId=\(session.id)")
            } catch {
                guard !Task.isCancelled else { return }
                reportOpenSessionFailure(error.localizedDescription, session: session)
            }
        }
    }

    /// Load a tab without selecting it. Remote JS may outlive Swift cancellation;
    /// it must never focus a chat as a side effect of finishing an older load.
    private func prepareSession(_ session: UnifiedSession) async throws -> ChatSession? {
        if let dataSource { return try await dataSource.open(session, bridge: bridge) }
        let isRemote = session.machineName != nil

        // Remote tabs must still use the relay warm/cold history check. A
        // restored remote tab can be an empty shell after a webview restart.
        if !isRemote, let tab = session.ripulSession { return tab }
        if !isRemote, session.cachedIsOpen {
            var allKeys = Set(session.matchKeys + [session.id])
            for key in session.matchKeys where key.hasPrefix("cli_") {
                allKeys.insert(String(key.dropFirst(4)))
            }
            if let tab = findBridgeSession(matchingKeys: allKeys) { return tab }
            for _ in 0..<150 {
                try await Task.sleep(nanoseconds: 200_000_000)
                if let tab = findBridgeSession(matchingKeys: allKeys) { return tab }
            }
            reportOpenSessionFailure("session-restore-timeout: \"\(session.title)\" didn't finish restoring. Try opening it again.", session: session)
            return nil
        }

        // Only the owning host may load this history. An already-live tab is
        // still usable when that host cannot currently be resolved.
        guard let ownerMachineId = resolvedMachineId(for: session) else {
            if let tab = session.ripulSession { return tab }
            // The row can be older than its tab: read from the cache at launch,
            // or not rebuilt since the tab arrived. An invited chat always ends
            // up here, because the "machine" its row names is the share itself
            // (the pairing is named after the chat), never one this device can
            // resolve. Opened in that gap it was refused as "isn't connected"
            // while its tab was already there, or a moment from being restored.
            let (tab, pageFailure) = try await tabOpenOnThisDevice(for: session)
            if let tab { return tab }
            if let pageFailure {
                reportOpenSessionFailure(pageFailure, session: session)
            } else if session.id.hasPrefix("shared_") {
                // A share-link guest's tab. There is no machine to wait for:
                // the way back in is the invitation.
                reportOpenSessionFailure(
                    "invited-chat-closed: \"\(session.title)\" is no longer open on this device. Open it again from Invites.",
                    session: session)
            } else {
                reportOpenSessionFailure(
                    "machine-unavailable: " + (session.machineName.map { "\"\($0)\" isn't connected — this chat lives there." }
                        ?? "This chat's machine isn't connected."), session: session)
            }
            return nil
        }
        let (tabId, provider, providerLabel, error) = await bridge.openRemoteSession(
            machineId: ownerMachineId, sessionId: session.id, displayName: session.title, focus: false)
        try Task.checkCancellation()
        guard let tabId else {
            if let error, error.hasPrefix(Self.sessionNotFoundPrefix) {
                if let tabId = session.ripulSession?.id { recentlyClosedLocalIds.insert(tabId) }
                recentlyArchivedIds.insert(session.id)
                for key in session.matchKeys { recentlyArchivedIds.insert(key) }
                removeFromRemoteBuckets(sessionId: session.id)
                remoteSessions.removeAll { $0.id == session.id }
                rebuildUnifiedSessions()
                let message = String(error.dropFirst(Self.sessionNotFoundPrefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                reportOpenSessionFailure(Self.sessionNotFoundPrefix + " " + (message.isEmpty
                    ? "This session was deleted on its host machine. The entry has been removed."
                    : message), session: session)
            } else {
                reportOpenSessionFailure(error ?? "Failed to open session.", session: session)
            }
            return nil
        }
        if ProviderConstants.isCliProvider(provider) {
            let label = providerLabel ?? ProviderConstants.legacyLabel(for: provider ?? ProviderConstants.defaultCliProvider.providerKey ?? "claude-cli")
            persistRawModeSession(tabId, provider: label)
            // Host-side bookkeeping only: the host resolves raw mode from the
            // model or its own saved flag, and this request goes out ahead of
            // any send on the same relay socket. Awaiting it held navigation
            // for the full 10s x 3 retry ladder whenever the host main thread
            // wedged (33s open, 2026-09-26). Creation already backgrounds it.
            Task { [bridge] in
                let (ok, error) = await bridge.setRawMode(sessionId: tabId, enabled: true)
                if !ok {
                    bridge.handleConsoleLog("WARN: [SESSION-OPEN] background setRawMode failed tab=\(tabId) error=\(error ?? "unconfirmed")")
                }
            }
        }
        var tab = bridge.sessions.first { $0.id == tabId }
        if tab == nil {
            await bridge.fetchSessions()
            try Task.checkCancellation()
            tab = bridge.sessions.first { $0.id == tabId }
        }
        guard let tab else {
            reportOpenSessionFailure("session-open-incomplete: \"\(session.title)\" couldn't be loaded after the host opened it. Try again.", session: session)
            return nil
        }
        return tab
    }

    /// Show a failed action on `session` in the notice, labelled with the
    /// action and the chat so the sheet can ask about that chat.
    private func reportSessionFailure(_ error: String, action: ConnectionDiagnosisSubject.Action, session: UnifiedSession) {
        openSessionError = error
        openSessionErrorSubject = ConnectionDiagnosisSubject(action: action, chatId: diagnosisChatId(for: session), rawError: error)
    }

    /// The chat id a failure sheet asks the web about: this device's tab when
    /// there is one, else the host's `cli_<uuid>` for a `provider:<uuid>` row.
    private func diagnosisChatId(for session: UnifiedSession) -> String {
        if let tabId = session.ripulSession?.id { return tabId }
        if let colon = session.id.firstIndex(of: ":") { return "cli_" + session.id[session.id.index(after: colon)...] }
        return session.id
    }

    private func reportOpenSessionFailure(_ error: String, session: UnifiedSession) {
        reportSessionFailure(error, action: .open, session: session)
        bridge.handleConsoleLog("ERROR: [SESSION-OPEN] sessionId=\(session.id) machineId=\(session.machineId ?? "unknown") error=\(error)")
        bridge.logSessionStartMarker("ios.open_session_failed", extra: "sessionId=\(session.id) error=\(error)")
    }

    // MARK: - Team sharing

    private func indexTeamChats() {
        var byKey: [String: RemoteSessionInfo] = [:]
        var shared: Set<String> = []
        for info in remoteSessions where info.teamVisibility != nil {
            for key in [info.id, info.sourceChatId, info.hostChatId].compactMap({ $0 }) {
                byKey[key] = info
                if info.teamVisibility == "team" { shared.insert(key) }
            }
        }
        teamChatsByKey = byKey
        if shared != teamSharedKeys { teamSharedKeys = shared }
    }

    /// Nil unless this chat is on a Mac a team shares.
    struct TeamSharingLookup {
        private let teamChatsByKey: [String: RemoteSessionInfo]
        private let machinesById: [String: RemoteMachine]
        private let currentUserId: String?

        fileprivate init(
            teamChatsByKey: [String: RemoteSessionInfo],
            machines: [RemoteMachine],
            currentUserId: String?
        ) {
            self.teamChatsByKey = teamChatsByKey
            if teamChatsByKey.isEmpty {
                self.machinesById = [:]
            } else {
                var byId: [String: RemoteMachine] = Dictionary(minimumCapacity: machines.count)
                for m in machines { byId[m.machineId] = m }
                self.machinesById = byId
            }
            self.currentUserId = currentUserId
        }

        func sharing(for session: UnifiedSession) -> TeamChatSharing? {
            guard !teamChatsByKey.isEmpty else { return nil }
            var foundInfo: RemoteSessionInfo?
            for key in session.matchKeys {
                if let info = teamChatsByKey[key] {
                    foundInfo = info
                    break
                }
            }
            guard let info = foundInfo,
                  let machineId = info.machineId,
                  let machine = machinesById[machineId],
                  let team = machine.teamName else { return nil }
            return TeamChatSharing(
                teamName: team,
                shared: info.teamVisibility == "team",
                canChange: currentUserId != nil && (info.creatorUserId ?? machine.userId) == currentUserId,
                ownerId: machine.userId,
                machineId: machine.machineId,
                chatId: info.hostChatId ?? info.id
            )
        }
    }

    /// Precomputes the JWT subject and machine map once for bulk row projection
    /// so projecting hundreds of rows never re-decodes the JWT per row.
    func teamSharingLookup() -> TeamSharingLookup {
        let me = teamChatsByKey.isEmpty ? nil : RipulAccountIdentity.subject(ofJWT: tokenProvider())
        return TeamSharingLookup(teamChatsByKey: teamChatsByKey, machines: machines, currentUserId: me)
    }

    func teamSharing(for session: UnifiedSession) -> TeamChatSharing? {
        guard !teamChatsByKey.isEmpty,
              let info = session.matchKeys.lazy.compactMap({ self.teamChatsByKey[$0] }).first,
              let machine = machines.first(where: { $0.machineId == info.machineId }),
              let team = machine.teamName else { return nil }
        let me = RipulAccountIdentity.subject(ofJWT: tokenProvider())
        return TeamChatSharing(teamName: team, shared: info.teamVisibility == "team",
                               canChange: me != nil && (info.creatorUserId ?? machine.userId) == me,
                               ownerId: machine.userId, machineId: machine.machineId, chatId: info.hostChatId ?? info.id)
    }

    func setTeamShared(_ shared: Bool, session: UnifiedSession) {
        guard let chat = teamSharing(for: session), chat.canChange, let token = tokenProvider() else { return }
        Task {
            if let refusal = await MachineDirectory.setChatShared(shared, chat: chat, token: token) {
                openSessionError = refusal
                return
            }
            await loadRemoteSessions()
        }
    }

    // MARK: - Moving chats under another

    /// Keep a chat under another in the list, by the person's choice. `parent`
    /// nil with `byItself` takes it out from under whatever it is under;
    /// nil without forgets the choice, which puts a chat an agent started back
    /// under its starter. Shown at once, and put back if the save fails.
    func placeSession(_ session: UnifiedSession, under parent: UnifiedSession?, byItself: Bool = false) {
        placeSessions([session], under: parent, byItself: byItself)
    }

    /// Move one or more chats under `parent` (or out to top level when `parent`
    /// is nil and `byItself` is true) in a single optimistic list update,
    /// deferring the facts-changed notification until the whole batch settles
    /// so an early server read cannot overwrite in-flight siblings.
    func placeSessions(_ sessions: [UnifiedSession], under parent: UnifiedSession?, byItself: Bool = false) {
        guard dataSource == nil, !sessions.isEmpty else { return }
        let value: String? = parent.map(\.metadataKey) ?? (byItself ? "" : nil)
        var next = sessionPlacements
        var pending: [(session: UnifiedSession, key: String, before: String?)] = []
        var seenKeys = Set<String>()
        for session in sessions {
            let key = session.metadataKey
            guard seenKeys.insert(key).inserted else { continue }
            let before = next[key]
            guard before != value else { continue }
            next[key] = value
            pending.append((session, key, before))
        }
        guard !pending.isEmpty else { return }
        sessionPlacements = next
        let cache = self.cache
        Self.cacheWriteQueue.async {
            cache.set(next, forKey: Self.sessionPlacementsCacheKey)
        }

        Task {
            var failed: [(session: UnifiedSession, key: String, before: String?)] = []
            var anySucceeded = false
            for item in pending {
                if await bridge.setSessionPlacement(sessionId: item.key, under: value, notify: false) {
                    anySucceeded = true
                } else {
                    failed.append(item)
                }
            }
            if !failed.isEmpty {
                var reverted = sessionPlacements
                for item in failed {
                    reverted[item.key] = item.before
                }
                sessionPlacements = reverted
                let snapshot = reverted
                Self.cacheWriteQueue.async {
                    cache.set(snapshot, forKey: Self.sessionPlacementsCacheKey)
                }
                if failed.count == 1, let only = failed.first {
                    openSessionError = "Could not move “\(only.session.title)”. It is back where it was."
                } else {
                    openSessionError = "Could not move \(failed.count) sessions. They are back where they were."
                }
            }
            if anySucceeded {
                NotificationCenter.default.post(name: .ripulSessionListFactsChanged, object: bridge)
            }
        }
    }

    // MARK: - Archive session

    func archiveSession(_ session: UnifiedSession) {
        guard dataSource == nil else { return }
        archivingUnifiedSessionId = session.id

        Task {
            defer { archivingUnifiedSessionId = nil }

            if let ripulTab = session.ripulSession {
                await bridge.closeSession(id: ripulTab.id)
            }

            if session.isCliSession {
                // Owner only — archiving via "any online machine" hit the
                // wrong disk whenever the owner was the machine that was off.
                guard let ownerMachineId = resolvedMachineId(for: session) else {
                    openSessionError = session.machineName.map { "\"\($0)\" isn't connected — archive this chat when it's back." }
                        ?? "This chat's machine isn't connected."
                    return
                }
                let (success, error) = await bridge.archiveRemoteSession(machineId: ownerMachineId, sessionId: session.id)
                if !success {
                    reportSessionFailure(error ?? "Archive failed.", action: .archive, session: session)
                    return
                }
            }

            recentlyArchivedIds.insert(session.id)
            removeFromRemoteBuckets(sessionId: session.id)
            remoteSessions.removeAll { $0.id == session.id }
            rebuildUnifiedSessions()
            await loadRemoteSessions()
        }
    }

    // MARK: - Invited chats (share-link guest sessions)
    //
    // A chat reached only through someone else's accepted share invitation has
    // no host machine of our own to archive or delete against — `archiveSession`
    // and `deleteSession` are shaped around owning a machine, and routing a
    // guest session through them either short-circuits before removing the row
    // (archiveSession, when `isCliSession` is true and no owning machine
    // resolves — the local tab was already closed, but the in-memory list
    // never learns that, so the row sits there until the app relaunches) or
    // depends on host-side steps that mean nothing for a chat we don't own.
    // These two methods are the whole story for an invited chat: no machine
    // resolution, no early return, no owner-shaped side effects.

    /// Hide an invited chat locally. Membership is untouched — reopening the
    /// same invitation brings it right back with full history.
    func removeInvitedSession(_ session: UnifiedSession) {
        guard dataSource == nil else { return }
        guard let tabId = session.ripulSession?.id else { return }
        Task {
            await bridge.closeSession(id: tabId)
            recentlyArchivedIds.insert(session.id)
            for key in session.matchKeys { recentlyArchivedIds.insert(key) }
            removeFromRemoteBuckets(sessionId: session.id)
            remoteSessions.removeAll { $0.id == session.id }
            rebuildUnifiedSessions()
        }
    }

    /// End an invited chat's membership (needs a fresh owner invitation to
    /// rejoin), then hide it locally. The only guest-side action that is
    /// actually destructive — the caller is expected to confirm first.
    func leaveInvitedSession(_ session: UnifiedSession) {
        guard dataSource == nil else { return }
        guard let tabId = session.ripulSession?.id else { return }
        leavingUnifiedSessionId = session.id
        Task {
            defer { leavingUnifiedSessionId = nil }
            let (success, error) = await bridge.leaveSharedChat(id: tabId)
            guard success else {
                openSessionError = error ?? "Couldn't leave this chat."
                return
            }
            recentlyArchivedIds.insert(session.id)
            for key in session.matchKeys { recentlyArchivedIds.insert(key) }
            removeFromRemoteBuckets(sessionId: session.id)
            remoteSessions.removeAll { $0.id == session.id }
            rebuildUnifiedSessions()
        }
    }

    // MARK: - Move session to another machine

    func moveSession(_ session: UnifiedSession, to target: RemoteMachine) {
        guard dataSource == nil else { return }
        // One move at a time: a second request brings the running one back
        // into view rather than starting a copy of the same work.
        if let running = moveState, running.isRunning {
            moveSheetHidden = false
            bridge.handleConsoleLog("LOG: [MOVE] \(session.id) → \(target.displayName): refused, \(running.chatTitle) is still moving")
            return
        }
        // Use the ripul tab's id as the paired chatId if we have one; otherwise
        // fall back to the unified session id (which may be the sourceChatId).
        let sourceChatId = session.ripulSession?.id ?? session.id
        let moveId = "move-" + UUID().uuidString.prefix(8).lowercased()
        let sourceName = session.machineName ?? "this chat's Mac"
        moveState = MoveChatState(
            id: moveId,
            sessionId: session.id,
            chatTitle: session.title,
            sourceName: sourceName,
            targetName: target.displayName,
            targetMachineId: target.machineId,
            progress: MoveChatProgress(step: .export, fraction: 0.01, detail: "Starting the move")
        )
        moveSheetHidden = false
        openingUnifiedSessionId = session.id

        // The web reports where the move is; read it while the move runs.
        let poller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                guard let progress = await self.bridge.moveProgress(id: moveId),
                      self.moveState?.id == moveId, self.moveState?.isRunning == true else { continue }
                if progress != self.moveState?.progress { self.moveState?.progress = progress }
            }
        }

        Task {
            defer {
                openingUnifiedSessionId = nil
                poller.cancel()
            }
            // A chat this device never opened has no tab and no pairing: the
            // web moves it from its owner by the scan row's id instead.
            let outcome = await bridge.moveSession(
                sourceChatId: sourceChatId,
                targetMachineId: target.machineId,
                displayName: session.title,
                sourceMachineId: session.ripulSession == nil ? resolvedMachineId(for: session) : nil,
                progressId: moveId
            )
            bridge.handleConsoleLog("LOG: [MOVE] \(sourceChatId) → \(target.displayName): "
                + (outcome.success ? "ok cwdFallback=\(outcome.cwdFallback) sourceRemoved=\(outcome.sourceRemoved)"
                           + (outcome.sourceRemoveError.map { " (\($0))" } ?? "")
                           : "failed at \(outcome.failedStep?.rawValue ?? "?"): \(outcome.error ?? "unknown")"))
            if outcome.success {
                let label = outcome.targetMachineName ?? target.displayName
                // The original was retired on its Mac: drop its row now rather
                // than waiting for that Mac's next scan to leave it out.
                if outcome.sourceRemoved {
                    recentlyArchivedIds.insert(session.id)
                    for key in session.matchKeys { recentlyArchivedIds.insert(key) }
                    if let tab = session.ripulSession { recentlyClosedLocalIds.insert(tab.id) }
                }
                var notes: [String] = []
                if outcome.cwdFallback {
                    notes.append("Its folder doesn't exist there, so the chat uses \(label)'s default working directory.")
                }
                if !outcome.sourceRemoved {
                    let from = outcome.sourceMachineName ?? sourceName
                    notes.append("The original is still on \(from): \(outcome.sourceRemoveError ?? "it couldn't be removed").")
                }
                finishMove(moveId, .moved(notes: notes),
                           progress: MoveChatProgress(step: .done, fraction: 1, detail: "Moved to \(label)"))
                // The move opened a new web tab paired to the target. Pull the
                // tab list before rescanning, or the target's row is built with
                // no local tab: tapping it then opened the chat a second time
                // rather than the tab the move made.
                await bridge.fetchSessions()
                await loadRemoteSessions(force: true)
            } else {
                finishMove(moveId, .failed(message: outcome.error ?? "The move failed for a reason the app wasn't told.",
                                           step: outcome.failedStep ?? moveState?.progress.step ?? .export))
            }
        }
    }

    private func finishMove(_ moveId: String, _ outcome: MoveChatState.Outcome, progress: MoveChatProgress? = nil) {
        guard moveState?.id == moveId else { return }
        if let progress { moveState?.progress = progress }
        moveState?.outcome = outcome
        // The result always shows, even if the sheet was put away mid-move.
        moveSheetHidden = false
    }

    /// Close the move sheet. A running move carries on and reopens it when done.
    public func dismissMoveSheet() {
        if moveState?.isRunning == true {
            moveSheetHidden = true
        } else {
            moveState = nil
            moveSheetHidden = false
        }
    }

    /// Run the failed move again, from the list's current rows.
    public func retryMove() {
        guard let state = moveState, !state.isRunning,
              let session = unifiedSessions.first(where: { $0.id == state.sessionId }),
              let target = machines.first(where: { $0.machineId == state.targetMachineId }) else { return }
        moveState = nil
        moveSession(session, to: target)
    }

    // MARK: - Delete session

    /// Delete a session from Ripul. By default also archives the CLI JSONL on
    /// the remote host, which hides it from the underlying CLI (Claude Code,
    /// Codex). Pass `keepRemote: true` to leave the remote session intact so
    /// it still appears in the CLI's own session list.
    func deleteSession(_ session: UnifiedSession, keepRemote: Bool = false) {
        guard dataSource == nil else { return }
        deletingUnifiedSessionId = session.id

        // Find the OWNING machine for any session with a remote presence.
        // nil (owner offline/unknown) degrades to a local-only delete rather
        // than archiving on whichever other machine happened to be online.
        let machineId: String? = resolvedMachineId(for: session)
        deletingFromHost = !keepRemote && machineId != nil

        Task {
            defer {
                deletingUnifiedSessionId = nil
                deletingFromHost = false
            }

            let tabId = session.ripulSession?.id ?? session.id
            let (success, results, errors) = await bridge.deleteSession(
                tabId: tabId,
                machineId: machineId,
                remoteSessionId: session.id,
                keepRemote: keepRemote
            )

            if success {
            // Remove only after the requested deletion succeeded
            recentlyArchivedIds.insert(session.id)
            // Also filter by all match keys so the session can't reappear under a different ID
            for key in session.matchKeys { recentlyArchivedIds.insert(key) }
            removeFromRemoteBuckets(sessionId: session.id)
            remoteSessions.removeAll { $0.id == session.id }
            rebuildUnifiedSessions()

            }

            if !success {
                let summary = ([
                    errors.isEmpty ? nil : "Failed:\n• " + errors.joined(separator: "\n• "),
                    results.isEmpty ? nil : "Completed:\n• " + results.joined(separator: "\n• "),
                ] as [String?]).compactMap { $0 }.joined(separator: "\n\n")
                reportSessionFailure("Couldn't delete this session.\n\n\(summary)", action: .delete, session: session)
            }

            // Give the remote host time to process the archive before re-fetching
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await loadRemoteSessions()
        }
    }

    // MARK: - Archive (shared core)

    /// Resolve which machine OWNS this session for routing. The stable
    /// machineId stamped at fetch time is the address; display name resolves
    /// only legacy rows that predate the stamp. NEVER guesses beyond that:
    /// the old "exactly one machine online" fallback fired precisely when one
    /// of two machines went offline and routed the op to the survivor — and
    /// the "any online machine" guards that used to sit at the open/archive/
    /// delete call sites did the same. Unresolvable owner = nil; callers
    /// degrade honestly (error, or local-only) instead of guessing.
    private func resolvedMachineId(for session: UnifiedSession) -> String? {
        if let id = session.machineId { return id }
        if let name = session.machineName {
            return machines.first(where: { $0.displayName == name })?.machineId
        }
        return nil
    }

    /// Archive one session: close the local tab (tracked so it can't resurrect
    /// as an orphan local), archive the remote via the owning machine, and
    /// remove from the local caches. Returns a user-facing error string on
    /// failure, or nil on success. Does NOT rebuild or refetch — the caller
    /// decides when to do that (per-item vs. batched).
    @discardableResult
    private func archiveOne(_ session: UnifiedSession) async -> String? {
        if let ripulTab = session.ripulSession {
            recentlyClosedLocalIds.insert(ripulTab.id)
            await bridge.closeSession(id: ripulTab.id)
        }

        var errorMessage: String?
        if session.isCliSession {
            if let mid = resolvedMachineId(for: session) {
                let (success, error) = await bridge.archiveRemoteSession(machineId: mid, sessionId: session.id)
                if !success {
                    errorMessage = error ?? "Failed: \(session.title)"
                }
            } else {
                errorMessage = "No owning machine for: \(session.title)"
            }
        }

        recentlyArchivedIds.insert(session.id)
        removeFromRemoteBuckets(sessionId: session.id)
        remoteSessions.removeAll { $0.id == session.id }

        return errorMessage
    }

    /// Remove a session row from EVERY machine bucket by id. Attribution-proof
    /// on purpose: the old form looked the bucket up through the (global,
    /// last-writer-wins) id→name map, so a mis-attributed row was removed from
    /// the wrong bucket and resurrected from the right one on the next rebuild.
    private func removeFromRemoteBuckets(sessionId: String) {
        for key in remoteSessionsByMachineId.keys {
            remoteSessionsByMachineId[key]?.removeAll { $0.id == sessionId }
        }
        for key in olderSessionsByMachineId.keys {
            olderSessionsByMachineId[key]?.removeAll { $0.id == sessionId }
        }
    }

    // MARK: - Batch archive sessions (selection path)

    func batchArchiveSessions(_ sessions: [UnifiedSession]) {
        guard dataSource == nil else { return }
        guard !sessions.isEmpty else { return }

        Task {
            for session in sessions {
                await archiveOne(session)
            }

            rebuildUnifiedSessions()
            await loadRemoteSessions()
        }
    }

    // MARK: - Archive All sessions (with progress)

    public func startArchiveAll() {
        guard dataSource == nil else { return }
        guard archiveAllState == nil || archiveAllState?.isComplete == true else { return }

        let sessions = unifiedSessions
        guard !sessions.isEmpty else {
            archiveAllState = ArchiveAllState(current: 0, total: 0, isComplete: true)
            return
        }

        archiveAllState = ArchiveAllState(current: 0, total: sessions.count, currentTitle: sessions.first?.title ?? "")

        Task {
            for session in sessions {
                // Pause: spin until resumed
                while archiveAllState?.isPaused == true {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }

                archiveAllState?.currentTitle = session.title

                if let error = await archiveOne(session) {
                    archiveAllState?.errors.append(error)
                }

                rebuildUnifiedSessions()
                archiveAllState?.archivedTitles.insert(session.title, at: 0)
                archiveAllState?.current += 1

                // Delay between sessions so progress is visible
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }

            archiveAllState?.isComplete = true
            await loadRemoteSessions()
        }
    }

    public func toggleArchiveAllPause() {
        archiveAllState?.isPaused.toggle()
    }

    public func clearArchiveAllState() {
        archiveAllState = nil
    }

    // MARK: - Batch delete sessions

    func batchDeleteSessions(_ sessions: [UnifiedSession]) {
        guard dataSource == nil else { return }
        guard !sessions.isEmpty else { return }

        Task {
            for session in sessions {
                let tabId = session.ripulSession?.id ?? session.id
                if let local = session.ripulSession {
                    recentlyClosedLocalIds.insert(local.id)
                }
                let _ = await bridge.deleteSession(
                    tabId: tabId,
                    machineId: resolvedMachineId(for: session),
                    remoteSessionId: session.id
                )

                recentlyArchivedIds.insert(session.id)
                for key in session.matchKeys { recentlyArchivedIds.insert(key) }
                removeFromRemoteBuckets(sessionId: session.id)
                remoteSessions.removeAll { $0.id == session.id }
            }

            rebuildUnifiedSessions()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await loadRemoteSessions()
        }
    }

    // MARK: - Archived sessions

    public func loadArchivedSessions() {
        guard !isLoadingArchivedSessions else { return }
        isLoadingArchivedSessions = true

        Task {
            defer { isLoadingArchivedSessions = false }

            var all: [AgentBridge.ArchivedSessionInfo] = []
            let onlineMachines = machines.filter(\.isOnline)
            bridge.handleConsoleLog("LOG: [ARCHIVE-DEBUG] iPhone: onlineMachines=\(onlineMachines.map(\.machineId).joined(separator: ",")) totalMachines=\(machines.count)")
            for machine in onlineMachines {
                let sessions = await bridge.listArchivedSessions(machineId: machine.machineId)
                bridge.handleConsoleLog("LOG: [ARCHIVE-DEBUG] iPhone: fetched \(sessions.count) archives from machineId=\(machine.machineId) sampleMachineId=\(sessions.first?.machineId ?? "nil")")
                all.append(contentsOf: sessions)
            }
            all.sort { $0.archivedAt > $1.archivedAt }
            archivedSessions = all
        }
    }

    public func restoreArchivedSession(_ session: AgentBridge.ArchivedSessionInfo) {
        restoringArchivedSessionId = session.id

        Task {
            defer { restoringArchivedSessionId = nil }

            guard let sourceMachineId = session.machineId else {
                openSessionError = "Archive is missing its source machine — please refresh the archived sessions list."
                return
            }
            guard let machine = machines.first(where: { $0.machineId == sourceMachineId }) else {
                openSessionError = "The machine that owns this archive is not connected."
                return
            }
            guard machine.isOnline else {
                openSessionError = "\(machine.displayName) is offline — bring it online to restore this archive."
                return
            }
            let (success, error) = await bridge.restoreArchivedSession(machineId: machine.machineId, sessionId: session.id)
            if success {
                archivedSessions.removeAll { $0.id == session.id }
                listAgain(session)
                if dataSource != nil { await refresh() } else { await loadRemoteSessions() }
            } else {
                openSessionError = error ?? "Restore failed."
            }
        }
    }

    /// A restored chat goes back in the list. Archiving marks a chat so a scan
    /// already on its way cannot bring its row back, and nothing took the mark
    /// off: a chat archived and restored in one run of the app stayed out of
    /// this device's list until the next launch (seen 11 October 2026).
    private func listAgain(_ session: AgentBridge.ArchivedSessionInfo) {
        // `claude-cli:<uuid>`; the mark is under the row's id and every other name the row had.
        let uuid = session.id.split(separator: ":", maxSplits: 1).last.map(String.init) ?? session.id
        recentlyArchivedIds = recentlyArchivedIds.filter { !$0.contains(uuid) }
    }

    /// Restore several archives one after another: a chat and the chats it
    /// started. Each is on its own Mac, so one that fails does not stop the
    /// rest, and what failed is said once at the end.
    public func restoreArchivedSessions(_ sessions: [AgentBridge.ArchivedSessionInfo]) {
        guard !sessions.isEmpty else { return }

        Task {
            defer { restoringArchivedSessionId = nil }
            var failures: [String] = []
            for session in sessions {
                restoringArchivedSessionId = session.id
                guard let machineId = session.machineId,
                      let machine = machines.first(where: { $0.machineId == machineId }), machine.isOnline else {
                    failures.append("\(session.displayName): its Mac is not connected")
                    continue
                }
                let (success, error) = await bridge.restoreArchivedSession(machineId: machine.machineId, sessionId: session.id)
                if success {
                    archivedSessions.removeAll { $0.id == session.id && $0.machineId == session.machineId }
                    listAgain(session)
                } else {
                    failures.append("\(session.displayName): \(error ?? "restore failed")")
                }
            }
            if dataSource != nil { await refresh() } else { await loadRemoteSessions() }
            if !failures.isEmpty { openSessionError = "Could not restore:\n• " + failures.joined(separator: "\n• ") }
        }
    }

    public func deleteArchivedSession(_ session: AgentBridge.ArchivedSessionInfo) {
        Task {
            guard let sourceMachineId = session.machineId else {
                openSessionError = "Archive is missing its source machine — please refresh the archived sessions list."
                return
            }
            guard let machine = machines.first(where: { $0.machineId == sourceMachineId }) else {
                openSessionError = "The machine that owns this archive is not connected."
                return
            }
            guard machine.isOnline else {
                openSessionError = "\(machine.displayName) is offline — bring it online to delete this archive."
                return
            }
            let (success, error) = await bridge.deleteArchivedSession(machineId: machine.machineId, sessionId: session.id)
            if success {
                archivedSessions.removeAll { $0.id == session.id }
            } else {
                openSessionError = error ?? "Delete failed."
            }
        }
    }

    public func batchDeleteArchivedSessions(_ sessions: [AgentBridge.ArchivedSessionInfo]) {
        guard !sessions.isEmpty else { return }
        Task {
            var failures: [String] = []
            for session in sessions {
                guard let sourceMachineId = session.machineId,
                      let machine = machines.first(where: { $0.machineId == sourceMachineId }),
                      machine.isOnline else {
                    failures.append(session.displayName)
                    continue
                }
                let (success, error) = await bridge.deleteArchivedSession(machineId: machine.machineId, sessionId: session.id)
                if success {
                    archivedSessions.removeAll { $0.id == session.id }
                } else {
                    failures.append("\(session.displayName): \(error ?? "unknown error")")
                }
            }
            if !failures.isEmpty {
                openSessionError = "Failed to delete \(failures.count) archive\(failures.count == 1 ? "" : "s"):\n• " + failures.joined(separator: "\n• ")
            }
        }
    }

    // MARK: - Connect to machine

    func connect(
        to machine: RemoteMachine,
        onSelect: @escaping @MainActor (ChatSession) async -> Void,
        onDismiss: @escaping () -> Void
    ) async {
        guard machine.isOnline else {
            connectError = "\(machine.displayName) is offline."
            return
        }
        connectingMachineId = machine.machineId
        bridge.logSessionStartMarker("ios.tap", extra: "source=connect machine=\(machine.machineId)")
        let (tabId, error) = await bridge.connectToMachine(machineId: machine.machineId)
        connectingMachineId = nil

        if let tabId {
            await applyActiveTagFilterIfNeeded(to: tabId)
            if let session = bridge.sessions.first(where: { $0.id == tabId }) {
                await onSelect(session)
            } else {
                onDismiss()
            }
        } else {
            connectError = error ?? "Failed to connect."
        }
    }

    /// Connect to a machine in CLI provider mode.
    /// providerKey is e.g. "claude-cli", "codex-cli", "antigravity-cli".
    /// - Parameter modelId: Catalog model to pin the new session to. Passed by
    ///   the model-aligned quick-start strip; nil from harness-shaped entry
    ///   points, which take the provider default.
    func connectWithProvider(
        _ providerKey: String,
        modelId: String? = nil,
        to machine: RemoteMachine,
        onSelect: @escaping @MainActor (ChatSession) async -> Void,
        onDismiss: @escaping () -> Void
    ) async {
        guard machine.isOnline else {
            connectError = "\(machine.displayName) is offline."
            return
        }
        connectingMachineId = machine.machineId
        bridge.logSessionStartMarker("ios.tap", extra: "source=connectWithProvider provider=\(providerKey) model=\(modelId ?? "default")")
        let (tabId, error) = await bridge.connectToMachineWithProvider(machineId: machine.machineId, providerKey: providerKey, modelId: modelId)
        connectingMachineId = nil

        if let tabId {
            let label = ProviderConstants.byProviderKey(providerKey)?.displayLabel ?? providerKey
            persistRawModeSession(tabId, provider: label)
            await applyActiveTagFilterIfNeeded(to: tabId)
            if let session = bridge.sessions.first(where: { $0.id == tabId }) {
                await onSelect(session)
            } else {
                onDismiss()
            }
            await loadRemoteSessions()
        } else {
            connectError = error ?? "Failed to connect."
        }
    }

    /// Applies the Agents screen's currently selected tag tab (if any) to a
    /// newly created chat under its canonical metadata key.
    public func applyActiveTagFilterIfNeeded(to chatID: String) async {
        guard dataSource == nil else { return }
        let tags = newChatTagsForActiveFilter
        guard !tags.isEmpty else { return }
        let source = bridge.sessions.first { $0.id == chatID }?.sourceChatId ?? chatID
        let metadataKey = UnifiedSession.canonicalKey(source)
        let ok = await bridge.setSessionTags(sessionId: metadataKey, tags: tags)
        if !ok {
            bridge.handleConsoleLog("WARN: [new-chat] failed to apply active tag \(tags) to \(metadataKey)")
        }
    }

    /// Mirror a server-confirmed tag write into the in-memory facts map right
    /// away so a newly created or freshly tagged chat appears under its active
    /// tag tab without waiting for the next `/v1/session-list-facts` read.
    func applyOptimisticTags(_ tags: [String], for sessionId: String) {
        let key = UnifiedSession.canonicalKey(sessionId)
        var seen = Set<String>()
        var normalized: [String] = []
        for raw in tags {
            let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            guard !trimmed.isEmpty else { continue }
            guard seen.insert(trimmed.lowercased()).inserted else { continue }
            normalized.append(trimmed)
            if normalized.count >= 20 { break }
        }
        let existing = sessionTagsByKey[key] ?? []
        if normalized.isEmpty {
            sessionTagsByKey.removeValue(forKey: key)
            if key != sessionId { sessionTagsByKey.removeValue(forKey: sessionId) }
        } else {
            sessionTagsByKey[key] = normalized
        }
        let knownTags = Array(Set(
            sessionTagsByKey.values.flatMap { $0 }.filter { !SessionTagVisibility.isInternal($0) }
        )).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if allKnownTags != knownTags { allKnownTags = knownTags }
        if existing != normalized {
            rebuildUnifiedSessions()
        }
    }

    func restartMachine(_ machine: RemoteMachine) async {
        guard dataSource == nil else { return }
        restartingMachineId = machine.machineId

        async let webKill = bridge.killMachine(machineId: machine.machineId, reason: "remote_restart")
        async let httpKill = requestKillViaAPI(machineId: machine.machineId, reason: "remote_restart")
        let (webResult, httpResult) = await (webKill, httpKill)

        guard webResult.success || httpResult else {
            restartingMachineId = nil
            connectError = webResult.error ?? "Failed to restart host."
            return
        }

        // NEITHER result proves the host died. Both channels end in the same
        // HTTP POST that stores a kill signal in KV: `webResult` is the web
        // app's killMachine, which returns success the moment that POST
        // returns 200, and `httpKill` is this model making the same POST
        // directly. The guardian does send a real `machine:killAck` after
        // confirming process death, but nothing correlates it back to a
        // request — so success here means "signal enqueued", nothing more.
        //
        // An enqueued signal that no guardian ever reads looks identical to a
        // completed restart if you only check that the host is online. So the
        // only honest evidence is an observed offline→online transition, and
        // that is what we require.
        let deadline = Date().addingTimeInterval(60)
        var wentOffline = false
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await refresh()
            guard let updated = machines.first(where: { $0.machineId == machine.machineId }) else {
                wentOffline = true // vanished from the list = down
                continue
            }
            if !updated.isOnline {
                wentOffline = true
            } else if wentOffline {
                restartingMachineId = nil
                restartSucceededId = machine.machineId
                Task {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if restartSucceededId == machine.machineId { restartSucceededId = nil }
                }
                return
            }
        }

        restartingMachineId = nil
        connectError = wentOffline
            ? "Host went down but didn't come back online within 60 seconds."
            : "Host never went offline — the restart likely didn't execute (host guardian may be stale). Try again after relaunching the host app."
    }

    // MARK: - Remote input cache

    /// Persist the per-machine scan results the unified list is derived from.
    /// Called from the same place as the unified-row cache, so archive, delete
    /// and move all flow through it.
    private func saveRemoteSessionsToCache() {
        Self.saveRemoteSessions(remoteSessionsByMachineId, cache: cache)
    }

    nonisolated private static func saveRemoteSessions(_ buckets: [String: [RemoteSessionInfo]], cache: RipulSessionCache) {
        let cacheId = ObjectIdentifier(cache)
        let gen = purgeGenLock.withLock { purgeGenerationByCache[cacheId] ?? 0 }
        guard let data = try? sortedCacheEncoder.encode(buckets) else { return }
        let cacheKey = "\(cacheId.hashValue):\(remoteSessionsCacheKey)"
        guard lastWrittenByKey[cacheKey] != data else { return }
        lastWrittenByKey[cacheKey] = data
        ScrollDeferredDefaults.writeEncodedDataWhenIdle(
            data,
            forKey: remoteSessionsCacheKey,
            in: cache,
            deferKey: "sessionList.remoteSessions",
            shouldCommit: {
                purgeGenLock.withLock { (purgeGenerationByCache[cacheId] ?? 0) == gen }
            }
        )
    }

    /// Serial, so row-cache writes land in the order the rows were built.
    nonisolated private static let cacheWriteQueue = DispatchQueue(label: "io.ripul.sessionList.cacheWrite", qos: .utility)
    nonisolated private static let sortedCacheEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    /// Touched only on `cacheWriteQueue`.
    nonisolated(unsafe) private static var lastWrittenByKey: [String: Data] = [:]
    nonisolated private static let purgeGenLock = NSLock()
    nonisolated(unsafe) private static var purgeGenerationByCache: [ObjectIdentifier: Int] = [:]

    /// Clears memoized payload hashes for `cache` before account-scoped purge so
    /// the next account's identical-shaped payload is never skipped, and invalidates
    /// any scroll-deferred cache commit from the outgoing account.
    nonisolated static func discardWrittenCaches(cache: RipulSessionCache) {
        let cacheId = ObjectIdentifier(cache)
        purgeGenLock.withLock { purgeGenerationByCache[cacheId, default: 0] &+= 1 }
        let prefix = "\(cacheId.hashValue):"
        cacheWriteQueue.sync {
            lastWrittenByKey = lastWrittenByKey.filter { !$0.key.hasPrefix(prefix) }
        }
    }

    /// Seed `remoteSessionsByMachineId` from the previous launch so rows
    /// survive until their owning machine actually answers. Only that machine
    /// may retract its own sessions.
    ///
    /// Machines that have left the account, or that the user disabled, are
    /// dropped — both are evidence of absence and must not outlive a relaunch.
    /// `hasLoadedRemoteSessions` deliberately stays false: this data renders,
    /// but it isn't confirmed, so it doesn't get written back to the cache
    /// until a live scan replaces it.
    private func restoreRemoteSessionsFromCache() {
        guard let data = cache.data(forKey: Self.remoteSessionsCacheKey),
              var byMachine = try? JSONDecoder().decode([String: [RemoteSessionInfo]].self, from: data)
        else { return }

        if !machines.isEmpty {
            let visible = Set(machines.filter { !$0.isDisabled(cache: cache) }.map(\.machineId))
            byMachine = byMachine.filter { visible.contains($0.key) }
        }
        remoteSessionsByMachineId = byMachine
        cachedRemoteMachineIds = Set(byMachine.compactMap { $0.value.isEmpty ? nil : $0.key })
        reflowRemoteSessions()
        log("debug_timeline \(elapsed()) restored \(remoteSessions.count) remote sessions across \(byMachine.count) machines")
    }

    /// Display names derived FRESH from the buckets on every rebuild — never a
    /// long-lived map. The old `sessionMachineNames` was global, last-writer-
    /// wins across machines, never pruned, and persisted across launches, so a
    /// single duplicate echo re-attributed a session's machine label forever.
    /// A machine absent from the registry contributes no name; coalescing then
    /// keeps the row's previously-known label.
    private func derivedMachineNames() -> [String: String] {
        var names: [String: String] = [:]
        // Prefer the winning entry in `remoteSessions` when two machines reported the same id.
        for s in remoteSessions {
            if let machineId = s.machineId,
               let display = machines.first(where: { $0.machineId == machineId })?.displayName {
                names[s.id] = display
            }
        }
        for (machineId, list) in remoteSessionsByMachineId {
            guard let display = machines.first(where: { $0.machineId == machineId })?.displayName else { continue }
            for s in list where names[s.id] == nil {
                names[s.id] = display
            }
        }
        // A chat a newest list holds keeps that list's machine.
        for (machineId, list) in olderSessionsByMachineId {
            guard let display = machines.first(where: { $0.machineId == machineId })?.displayName else { continue }
            for s in list where names[s.id] == nil {
                names[s.id] = display
            }
        }
        return names
    }

    // MARK: - Rebuild (imperative — no .onChange)

    /// Rebuild unified sessions from current remote + local data.
    /// Called directly after every mutation — never from `.onChange`.
    ///
    /// Timing wrapper. The rebuild is the main actor's largest single cost on a
    /// foreground refresh, and it is invoked from a dozen call sites — so what
    /// matters is not one rebuild's duration but how many run per load pass and
    /// what they add up to. Both are reported on `ios.sessions_load_end`.
    ///
    /// Every caller goes through here, and the row computation runs off the
    /// main thread: a 206-row rebuild is 27-40ms of main thread, and the 30s
    /// machines poll and scan passes fired it mid-swipe (a 114ms hitch in
    /// [SLIDEHITCH]). No caller reads `unifiedSessions` straight after; the
    /// rows land a moment later, and a later rebuild supersedes an earlier one.
    private func rebuildUnifiedSessions() {
        rebuildUnifiedSessionsInBackground()
    }

    /// The synchronous rebuild. Only for the withheld-rebuild path (scan not
    /// settled, cached rows to protect), which mutates in place and is cheap.
    private func rebuildUnifiedSessionsNow() {
        // Supersedes any background rebuild still computing on older inputs.
        rebuildGeneration &+= 1
        let started = Date()
        performRebuildUnifiedSessions()
        rebuildCount += 1
        let elapsed = Date().timeIntervalSince(started)
        rebuildElapsed += elapsed
        ChatSlideProbe.mark(String(format: "sessionModel.rebuild %.0fms rows=%d", elapsed * 1000, unifiedSessions.count))
    }

    /// Whether the remote scan has said everything it is going to say for now.
    ///
    /// `hasLoadedRemoteSessions` flips only when a machine answers. A user with
    /// NO machines — an invited guest with the app but no Mac — never gets
    /// that answer, so on its own the flag stayed false for the life of the
    /// process. Every rebuild then degraded to a rematch (which cannot add a
    /// row, so a chat joined in-run never appeared until relaunch) and the row
    /// cache was never written (so every launch started from an empty list).
    /// A successful machines fetch that returned none IS the settled answer:
    /// the local tab list is the whole truth for that account.
    /// The chat list has said everything it will for now, so an empty list
    /// means no chats rather than chats still on their way (the host app's Home
    /// asks before it offers "Start your first chat").
    public var hasSettledChats: Bool { remoteScanSettled }

    private var remoteScanSettled: Bool {
        // No machine that could answer a scan — none known, or every known one
        // offline or disabled — means the tab list is the whole truth right
        // now. Deliberately not gated on the machines fetch having succeeded,
        // and not on `machines.isEmpty` alone: the machines cache is never
        // cleared by an empty registry answer (an owner's offline Mac must
        // keep its row), so a device that was once signed in as an owner can
        // carry a stale machine record for ever. That record answers nothing,
        // and waiting on it froze the list. An owner's scan supersedes these
        // rows the moment a machine really answers.
        hasLoadedRemoteSessions || scannableMachines.isEmpty
    }

    /// Machines a scan could actually reach right now.
    private var scannableMachines: [RemoteMachine] {
        machines.filter { $0.isOnline && !$0.isDisabled(cache: cache) }
    }

    /// True once the current `unifiedSessions` has been written to the row
    /// cache under a settled scan. Rows built BEFORE the scan settled were
    /// never persisted, and if nothing changed afterwards they never would
    /// be — every launch then started empty.
    @ObservationIgnored private var rowsPersisted = false

    private func performRebuildUnifiedSessions() {
        // One line per decision, on the bridge console, so a list that stays
        // empty or frozen on a device says WHY without a debugger attached.
        log("debug_timeline \(elapsed()) rebuild: settled=\(remoteScanSettled) loaded=\(hasLoadedRemoteSessions)"
            + " machines=\(machines.count) scannable=\(scannableMachines.count) remote=\(remoteSessions.count)"
            + " local=\(bridge.sessions.count) rows=\(unifiedSessions.count)")
        // Guard: don't overwrite cache with local-only data before remote loads.
        // Rows the scan has not confirmed stay as they are — but a local tab
        // with NO row at all (a chat just joined or created) is appended
        // regardless: nothing about a pending scan justifies hiding it.
        if remoteSessions.isEmpty && !remoteScanSettled && !unifiedSessions.isEmpty {
            rematchLocalSessions()
            appendUnrepresentedLocalRows()
            return
        }

        applyRebuiltRows(Self.computeRows(rebuildInputs()))
    }

    /// Everything a rebuild reads, snapshotted on main so the row computation
    /// can run anywhere.
    private struct RebuildInputs: @unchecked Sendable {
        let remoteSessions: [RemoteSessionInfo]
        let localSessions: [ChatSession]
        let machineNames: [String: String]
        let recentlyClosedLocalIds: Set<String>
        let confirmedMachineNames: Set<String>
        let tagsByKey: [String: [String]]
        let pinnedKeys: Set<String>
        let previousRows: [UnifiedSession]
        let pickedModels: [String: String]
        let keepOpenFlagWhenUnmatched: Bool
    }

    private func rebuildInputs() -> RebuildInputs {
        // Prune recentlyClosedLocalIds entries whose ChatSession is already gone
        // from bridge.sessions — they no longer affect rendering and we don't
        // want the set to grow unboundedly.
        let liveLocalIds = Set(bridge.sessions.map(\.id))
        recentlyClosedLocalIds = recentlyClosedLocalIds.intersection(liveLocalIds)
        let remote = remoteSessions
        // Treat both live-answered machines and cached-scan machines as confirmed
        // so stale local tabs from an earlier session do not flash on screen
        // during the ~1s before the first live scan arrives.
        let confirmedIds = answeredMachineIds.union(cachedRemoteMachineIds)
        return RebuildInputs(
            remoteSessions: remote,
            localSessions: dataSource == nil ? bridge.sessions : bridge.sessions.filter { tab in
                remote.contains { $0.sourceChatId == tab.sourceChatId || $0.hostChatId == tab.id }
            },
            machineNames: derivedMachineNames(),
            recentlyClosedLocalIds: recentlyClosedLocalIds,
            confirmedMachineNames: Set(machines.filter { confirmedIds.contains($0.machineId) }.map(\.displayName)),
            tagsByKey: sessionTagsByKey,
            pinnedKeys: bridge.sessionList.pinnedChatKeysUnobserved,
            previousRows: unifiedSessions,
            // Read once, not once per row: resolving a pick used to re-read
            // (and re-bridge from the plist) the picker dictionary per row.
            pickedModels: SessionModelSelectionCache.loadMap(cache: cache),
            keepOpenFlagWhenUnmatched: !bridge.isSessionsReady
        )
    }

    /// The rows for a set of inputs. A pure function of them: no model state.
    nonisolated private static func computeRows(_ inputs: RebuildInputs) -> [UnifiedSession] {
        let built = UnifiedSession.build(
            from: inputs.remoteSessions,
            localSessions: inputs.localSessions,
            machineNames: inputs.machineNames,
            recentlyClosedLocalIds: inputs.recentlyClosedLocalIds,
            confirmedMachineNames: inputs.confirmedMachineNames,
            tagsByKey: inputs.tagsByKey,
            pinnedKeys: inputs.pinnedKeys
        )
        // Merge each freshly-built row over the row it replaces, so a source
        // that doesn't carry a field can't blank it. `build` is a total
        // function of whatever inputs have arrived, and at launch they arrive
        // one at a time — without this, every partial input publishes a
        // complete-looking row whose unknown fields read as "gone".
        //
        // Row *existence* is untouched: a row build didn't emit is still
        // dropped, so archive / delete / host-side removal land immediately.
        var previousByKey: [String: UnifiedSession] = [:]
        for row in inputs.previousRows {
            for key in row.mergeKeys where previousByKey[key] == nil {
                previousByKey[key] = row
            }
        }
        return built.map { row -> UnifiedSession in
            let previous = row.mergeKeys.lazy.compactMap { previousByKey[$0] }.first
            let merged = row.coalescing(
                over: previous,
                keepTagsWhenEmpty: inputs.tagsByKey.isEmpty,
                keepOpenFlagWhenUnmatched: inputs.keepOpenFlagWhenUnmatched
            )
            return applyPickedModel(merged, pickedModels: inputs.pickedModels)
        }
    }

    /// Rebuild with the row computation off the main thread (27-40ms of it
    /// for ~200 rows). Any rebuild started later supersedes a pending result.
    private func rebuildUnifiedSessionsInBackground() {
        if remoteSessions.isEmpty && !remoteScanSettled && !unifiedSessions.isEmpty {
            rebuildUnifiedSessionsNow()
            return
        }
        // Snapshot `rebuildInputs()` only once scrolling/sliding settles so
        // walking 400+ rows + reading picker defaults never runs on MainActor mid-fling.
        if ChatSlideProbe.isHolding {
            ChatSlideProbe.afterSlide("sessionModel.rebuildStart") { [weak self] in
                self?.rebuildUnifiedSessionsInBackground()
            }
            return
        }
        rebuildGeneration &+= 1
        let generation = rebuildGeneration
        let inputs = rebuildInputs()
        Task.detached(priority: .userInitiated) { [weak self] in
            let started = Date()
            let rows = Self.computeRows(inputs)
            let elapsed = Date().timeIntervalSince(started)
            await MainActor.run {
                guard let self, generation == self.rebuildGeneration else { return }
                // Applied mid-scroll, the rows redrew the session lists and Home under the
                // finger (a list beside the chat on the open Duo, 50-98 ms; 9 November 2026).
                // They land when the scroll or slide rests; a newer rebuild replaces them.
                ChatSlideProbe.afterSlide("sessionModel.rebuiltRows") { [weak self] in
                    guard let self, generation == self.rebuildGeneration else { return }
                    self.applyRebuiltRows(rows)
                }
                self.rebuildCount += 1
                self.rebuildElapsed += elapsed
                ChatSlideProbe.mark(String(format: "sessionModel.rebuild(bg) %.0fms rows=%d", elapsed * 1000, rows.count))
            }
        }
    }

    private func applyRebuiltRows(_ updated: [UnifiedSession]) {
        // Skip publish if nothing changed — keeps the list visually stable.
        // The cache write below is NOT skipped on that account: rows built
        // before the scan settled still need persisting once it has.
        let changed = updated != unifiedSessions
        if changed { unifiedSessions = updated }

        // Cache: persist once we've confirmed remote data is real, or when
        // all remote sessions have been deleted (empty is a valid state), or
        // when there is no machine to scan and the tab list is the truth.
        if remoteScanSettled && (changed || !rowsPersisted) {
            // Encode FIRST off-main on `cacheWriteQueue`, then commit each
            // `UserDefaults` write via `ScrollDeferredDefaults.writeEncodedDataWhenIdle`
            // so a new flick starting mid-encode cannot be hit by didChangeNotification.
            let cache = self.cache
            let buckets = remoteSessionsByMachineId
            // Older pages are for this run; the next launch starts from the newest lists.
            let olderOnly = olderOnlyIds
            let toPersist = olderOnly.isEmpty ? updated : updated.filter { !olderOnly.contains($0.id) }
            Self.cacheWriteQueue.async {
                UnifiedSession.saveToCache(toPersist, cache: cache)
                Self.saveRemoteSessions(buckets, cache: cache)
            }
            rowsPersisted = true
        } else if changed {
            rowsPersisted = false
        }
    }

    /// Overlay the user's explicit model pick onto a row.
    ///
    /// The host scanner reports the model of the LAST ASSISTANT MESSAGE, so a
    /// fresh pick doesn't show up until the session has answered once more.
    /// The picker cache is the authoritative record of what it will answer
    /// with next, and is what the open path re-applies on resume. Applied only
    /// when the picked id resolves to a known family, so an unrecognised
    /// catalog id can't replace a good scanned value with a raw string.
    nonisolated private static func applyPickedModel(
        _ row: UnifiedSession,
        pickedModels: [String: String]
    ) -> UnifiedSession {
        guard let picked = SessionModelSelectionCache.modelId(
                map: pickedModels, session: row, liveTabId: row.ripulSession?.id),
              picked != row.model,
              ModelIdentity.resolve(modelId: picked) != nil
        else { return row }
        return row.withModel(picked)
    }

    /// Re-run the rebuild so a just-made model pick shows on the rows without
    /// waiting for the next scan. Cheap: the rebuild bails when nothing moved.
    public func refreshPickedModelSelections() {
        rebuildUnifiedSessions()
    }

    /// Rows for local tabs the list does not represent at all, built from the
    /// tabs alone and appended. Used on the path where the full rebuild is
    /// withheld (scan not settled, cached rows to protect): the cached rows
    /// stay untouched, and a chat the user just joined still shows up.
    private func appendUnrepresentedLocalRows() {
        let represented = Set(unifiedSessions.compactMap { $0.ripulSession?.id })
        let fresh = bridge.sessions.filter {
            !represented.contains($0.id) && !recentlyClosedLocalIds.contains($0.id)
        }
        guard !fresh.isEmpty else { return }
        // A cached remote row can already name the tab's conversation by one of
        // its keys while awaiting its scan; that is a match for the rematch
        // pass, not a new row.
        let known = Set(unifiedSessions.flatMap(\.mergeKeys))
        let additions = UnifiedSession.build(
            from: [], localSessions: fresh, machineNames: [:],
            recentlyClosedLocalIds: recentlyClosedLocalIds, tagsByKey: sessionTagsByKey
        ).filter { Set($0.mergeKeys).isDisjoint(with: known) }
        guard !additions.isEmpty else { return }
        log("debug_timeline \(elapsed()) appended \(additions.count) local row(s) ahead of the scan")
        unifiedSessions = UnifiedSession.deduplicatingById((unifiedSessions + additions).sorted { $0.lastUsed > $1.lastUsed })
    }

    /// Re-match ripulSession on cached items without full rebuild.
    private func rematchLocalSessions() {
        let beforeOpen = unifiedSessions.filter(\.isOpenInRipul).count
        var localByKey: [String: ChatSession] = [:]
        // Mirror `UnifiedSession.build`'s SHA-256 CLI-UUID lookup so `dept_*` and
        // `chat_*` tabs stay attached during light rematches instead of detaching
        // and triggering full rebuilds on every session update.
        var localByCliUuid: [String: ChatSession] = [:]
        for s in bridge.sessions {
            localByKey[s.id] = s
            localByKey[s.sourceChatId] = s
            let stripped = s.sourceChatId.hasPrefix("cli_")
                ? String(s.sourceChatId.dropFirst(4))
                : s.sourceChatId
            localByKey[stripped] = s
            if let host = s.hostChatId {
                localByKey[host] = s
                if host.hasPrefix("cli_") {
                    localByKey[String(host.dropFirst(4))] = s
                }
            }
            let identitySource = s.hostChatId ?? s.sourceChatId
            let uuid = UnifiedSession.cliUuid(for: identitySource)
            if localByCliUuid[uuid] == nil {
                localByCliUuid[uuid] = s
            }
        }
        var updated = unifiedSessions
        var changed = false
        for i in updated.indices {
            var match: ChatSession?
            for key in updated[i].matchKeys {
                if let found = localByKey[key] {
                    match = found
                    break
                }
            }
            if match == nil { match = localByKey[updated[i].id] }
            if match == nil {
                for key in updated[i].matchKeys {
                    if let found = localByCliUuid[UnifiedSession.cliUuid(for: key)] {
                        match = found
                        break
                    }
                }
            }
            if match == nil { match = localByCliUuid[UnifiedSession.cliUuid(for: updated[i].id)] }
            let matchChanged = match?.id != updated[i].ripulSession?.id
            let replyAuthorChanged = match?.latestReplyAuthorName != updated[i].ripulSession?.latestReplyAuthorName
                || match?.typingNames != updated[i].ripulSession?.typingNames
            let mayRetitle = updated[i].acceptsLocalTitle(match)
            let nameChanged = match != nil && mayRetitle && match?.displayName != updated[i].title
            // A row with no scan behind it has its tab as the ONLY source of
            // provider and model. A share-link guest's tab learns its model
            // from SessionChannel facts long after the row was built, so the
            // row must follow the tab when those move — carrying the old nil
            // across verbatim is what kept the default icon until relaunch.
            let tabFactsChanged = match.map { updated[i].tabFactsDiffer(from: $0) } ?? false
            if matchChanged || replyAuthorChanged || nameChanged || tabFactsChanged {
                // Carry every other field across verbatim. This path knows
                // about tabs and nothing else — re-deriving the row from its
                // parts here is how `model` (and project path, tags and
                // metadataKey) used to get blanked on the way through.
                // `title: nil` keeps the existing one. Required, not cosmetic:
                // this branch also runs when only the MATCH changed, and passing
                // the local name unconditionally would apply it right past the
                // gate above.
                var row = updated[i].withRipulSession(match, title: mayRetitle ? match?.displayName : nil)
                if tabFactsChanged, let match { row = row.adoptingTabFacts(match) }
                updated[i] = row
                changed = true
            }
        }
        if changed {
            let afterOpen = updated.filter(\.isOpenInRipul).count
            log("debug_timeline \(elapsed()) rematchLocalSessions: \(beforeOpen) → \(afterOpen) open (from \(bridge.sessions.count) bridge sessions)")
            unifiedSessions = updated
        }
    }

    // MARK: - Helpers

    /// Fingerprint of every published fact currently on `bridge.sessions`.
    ///
    /// Rebuilding is driven by a CHANGE in this, deliberately, rather than by
    /// "a row still has no branch". The latter never settles: a remote row whose
    /// scan legitimately found no branch would rebuild on every sink tick,
    /// forever. A signature converges — once the facts stop moving, so do we.
    private func currentFactsSignature() -> String {
        bridge.sessions
            .filter { $0.projectName != nil || $0.gitBranch != nil || $0.model != nil || $0.provider != nil }
            .map { "\($0.id)|\($0.projectName ?? "")|\($0.gitBranch ?? "")|\($0.model ?? "")|\($0.provider ?? "")|\($0.providerLabel ?? "")" }
            .sorted()
            .joined(separator: ";")
    }

    /// True when `bridge.sessions` holds a local session that has no row in the
    /// current unified list — e.g. a chat just created in the web app. Such a
    /// session can't be surfaced by `rematchLocalSessions` (which only updates
    /// existing rows), so its presence means we need a full rebuild. Sessions we
    /// just closed locally are ignored — they're intentionally hidden until the
    /// web app drops the tab.
    private func hasUnrepresentedLocalSession() -> Bool {
        let representedLocalIds = Set(unifiedSessions.compactMap { $0.ripulSession?.id })
        for s in bridge.sessions where !recentlyClosedLocalIds.contains(s.id) {
            if !representedLocalIds.contains(s.id) { return true }
        }
        return false
    }

    /// Find a bridge session matching any of the given keys, using the same
    /// cli_ prefix stripping that rematchLocalSessions uses.
    /// The tab of a row that has none attached, looked up in the bridge's own
    /// list. A row that was open on this device when it was cached has a tab
    /// that is either still to be listed or gone, and only the page can say
    /// which, so the page is asked:
    /// - up and answering: its list is the answer, read fresh;
    /// - still starting: wait for it, as long as a local chat's restore gets;
    /// - not answering: nothing else notices that while the app stays in
    ///   front, so it is reloaded once, and the wait goes on.
    /// `pageFailure` is what to tell the user when the page never came back.
    private func tabOpenOnThisDevice(for session: UnifiedSession) async throws -> (tab: ChatSession?, pageFailure: String?) {
        var keys = Set(session.matchKeys + [session.id])
        for key in session.matchKeys where key.hasPrefix("cli_") {
            keys.insert(String(key.dropFirst(4)))
        }
        if let tab = findBridgeSession(matchingKeys: keys) { return (tab, nil) }
        guard session.cachedIsOpen else { return (nil, nil) }

        var pageFailure: String?
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            switch await bridge.probeWebContextHealth() {
            case .healthy:
                // Read twice, a second apart: as the page starts, an invited
                // chat's tab is restored from its pairing after the first listing.
                for attempt in 0..<2 {
                    if attempt > 0 { try await Task.sleep(nanoseconds: 1_000_000_000) }
                    await bridge.fetchSessions()
                    try Task.checkCancellation()
                    if let tab = findBridgeSession(matchingKeys: keys) { return (tab, nil) }
                }
                return (nil, nil)
            case .contextDead, .webCrashed, .callablesAbsent:
                if pageFailure == nil {
                    pageFailure = await bridge.classifyJsCallFailure("the page is not answering", callable: "openSession")
                }
            case .callablesMissing, .noWebView:
                break
            }
            try await Task.sleep(nanoseconds: 500_000_000)
            if let tab = findBridgeSession(matchingKeys: keys) { return (tab, nil) }
        }
        return (nil, pageFailure)
    }

    private func findBridgeSession(matchingKeys allKeys: Set<String>) -> ChatSession? {
        for s in bridge.sessions {
            if allKeys.contains(s.id) || allKeys.contains(s.sourceChatId) { return s }
            let stripped = s.sourceChatId.hasPrefix("cli_")
                ? String(s.sourceChatId.dropFirst(4)) : s.sourceChatId
            if allKeys.contains(stripped) { return s }
            if let host = s.hostChatId {
                if allKeys.contains(host) { return s }
                if host.hasPrefix("cli_"), allKeys.contains(String(host.dropFirst(4))) { return s }
            }
        }
        return nil
    }

    private func fetchSessionsUntilLoaded() async {
        log("debug_timeline \(elapsed()) fetchSessionsUntilLoaded START")

        // Fast path: web app already signalled sessions:ready
        if bridge.isSessionsReady {
            log("debug_timeline \(elapsed()) fetchSessionsUntilLoaded: sessions already ready (push)")
            await bridge.fetchSessions()
            log("debug_timeline \(elapsed()) fetchSessionsUntilLoaded END — \(bridge.sessions.count) sessions (push, immediate)")
            return
        }

        // Wait for the push signal from the web app (sessions:ready).
        // This replaces the old 2-second polling loop with a reactive approach:
        // the web app fires sessions:ready as soon as CachedStorage is initialized,
        // and we fetch immediately — eliminating up to 2s of polling latency.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            sessionsReadyCancellable = bridge.isSessionsReadyPublisher
                .filter { $0 }
                .first()
                .sink { [weak self] _ in
                    guard !resumed else { return }
                    resumed = true
                    self?.log("debug_timeline \(self?.elapsed() ?? "?") fetchSessionsUntilLoaded: sessions:ready push received")
                    continuation.resume()
                }

            // Fallback: if the push never arrives (e.g. old web app version),
            // resume after 5s so we don't block forever.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !resumed else { return }
                resumed = true
                self?.log("debug_timeline \(self?.elapsed() ?? "?") fetchSessionsUntilLoaded: fallback timeout (5s)")
                continuation.resume()
            }
        }

        await bridge.fetchSessions()

        // If sessions are still empty (web app not fully ready), do a few retries.
        // "Empty" means the WEB answered empty or with an error — not merely
        // that the disk cache is empty. The bridge keeps its cached array on an
        // empty reply without publishing, so a cache-seeded launch whose first
        // web answer was `0 live descriptors` used to stop here with a list
        // that never rebuilt.
        // Fifteen seconds covers a cold web view still hydrating its stores
        // on an older phone; the loop stops the moment a real list arrives.
        var attempts = 0
        while (bridge.sessions.isEmpty || bridge.lastSessionsError != nil) && attempts < 15 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { break }
            await bridge.fetchSessions()
            attempts += 1
            log("debug_timeline \(elapsed()) fetchSessionsUntilLoaded retry \(attempts) — bridge.sessions=\(bridge.sessions.count)")
        }
        log("debug_timeline \(elapsed()) fetchSessionsUntilLoaded END — \(bridge.sessions.count) sessions after \(attempts) retries")

        // Clean up any ephemeral commit-viewer tabs left by a previous
        // app-kill. Now that the web view is ready, close them and clear
        // the persisted set so they never appear in the sessions list.
        await bridge.cleanupStaleEphemeralSessions()
    }

    private func log(_ msg: String) {
        // Route startup timeline logs to bridge console with [STARTUP] prefix
        // so they interleave cleanly with web-side [STARTUP] events.
        if msg.contains("debug_timeline") {
            let detail = msg.replacingOccurrences(of: "debug_timeline ", with: "")
            bridge.handleConsoleLog("LOG: [STARTUP] \(detail)")
        }
    }

    private func persistRawModeSession(_ tabId: String, provider: String) {
        var rawSessions = Set(cache.stringArray(forKey: "ripulRawModeSessions") ?? [])
        rawSessions.insert(tabId)
        cache.set(Array(rawSessions), forKey: "ripulRawModeSessions")

        var providers = cache.dictionary(forKey: "ripulSessionProviders") as? [String: String] ?? [:]
        providers[tabId] = provider
        cache.set(providers, forKey: "ripulSessionProviders")
    }

    private func requestKillViaAPI(machineId: String, reason: String) async -> Bool {
        guard let token = tokenProvider() else { return false }
        let encodedId = machineId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? machineId
        guard let url = URL(string: "\(AgentConfiguration.defaultBaseURL.absoluteString)/api/v1/relay/machines/\(encodedId)/kill") else {
            return false
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["reason": reason])
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    /// Preferences live outside the roster; follow its revision so a local
    /// enable/disable refreshes those controls even though the machine is equal.
    public func isMachineDisabled(_ machine: RemoteMachine) -> Bool {
        _ = machinesRevision
        return machine.isDisabled(cache: cache)
    }

    func toggleMachineDisabled(_ machine: RemoteMachine) {
        let newState = !machine.isDisabled(cache: cache)
        RemoteMachine.setDisabled(machine.machineId, disabled: newState, cache: cache)
        log("machine '\(machine.displayName)' \(newState ? "DISABLED" : "ENABLED")")
        // Disabled state is read from the cache, not the roster: re-announce it.
        machinesRevision &+= 1
    }

    public func buildSessionProviders() -> [String: String] {
        var map = cache.dictionary(forKey: "ripulSessionProviders") as? [String: String] ?? [:]
        for session in bridge.sessions {
            if let label = session.providerLabel {
                map[session.id] = label
            }
        }
        return map
    }
}


extension Notification.Name {
    static let ripulHostAccountsChanged = Notification.Name("ripulHostAccountsChanged")
    static let ripulSessionListFactsChanged = Notification.Name("ripulSessionListFactsChanged")
}

private struct RipulSessionListModelKey: EnvironmentKey {
    static let defaultValue: RipulSessionListModel? = nil
}
extension EnvironmentValues {
    var ripulSessionListModel: RipulSessionListModel? {
        get { self[RipulSessionListModelKey.self] }
        set { self[RipulSessionListModelKey.self] = newValue }
    }
}
