import Foundation
import Combine
import Observation

/// Per-chat live state that drives the **session list** (and the in-chat todo
/// lozenge, plan controls and Files "recently edited"). Kept off `AgentBridge`
/// so bridge traffic never re-renders the list.
///
/// ## Observation granularity
/// These maps change on every tool start/end and activity event of every
/// running chat. As an `ObservableObject` any one write re-rendered every
/// observer — every session row on every screen, for any chat — which is how
/// the list became a sustained re-render (and context-menu flicker, and heat)
/// source for the whole length of a turn.
///
/// Now each chat key has a `SessionActivityCell` (`@Observable`), and every
/// per-chat read (`turnPhase(for:)`, `visibleTodoStateForList(for:)`, …) goes
/// through the cell, so a row re-renders only when *its* chat changes. The
/// maps themselves stay the write API (`AgentBridge` mutates them as before)
/// but are unobserved storage: each write diffs old vs new and updates only the
/// cells whose value actually changed. Bulk readers observe
/// `recencyRevision`, which moves only when the recency *order* may change.
///
/// `updatesSuppressed` (Settings debug switch) still freezes the UI: data lands
/// in the maps, cells stop updating, and re-enabling resyncs every cell.
@MainActor
@Observable
public final class SessionListStore {
    @ObservationIgnored public var updatesSuppressed = false {
        didSet { if oldValue && !updatesSuppressed { resyncAllCells() } }
    }

    @ObservationIgnored private var cells: [String: SessionActivityCell] = [:]

    /// The observable per-chat state for `chatId` (created on first read).
    public func cell(_ chatId: String) -> SessionActivityCell {
        if let cell = cells[chatId] { return cell }
        let cell = SessionActivityCell()
        cells[chatId] = cell
        if !updatesSuppressed { load(cell, chatId) }
        return cell
    }

    /// Moves whenever a last-active change could reorder a recency-sorted list:
    /// a new chat, or a chat whose new time passed another chat's. A running
    /// chat already on top advances without touching it.
    public private(set) var recencyRevision = 0 {
        didSet { recencyRevisionUnobserved = recencyRevision }
    }
    @ObservationIgnored public private(set) var recencyRevisionUnobserved = 0

    // MARK: - Storage maps (write API; unobserved — read per chat via `cell`)

    /// Chats whose last agent turn has not been looked at. Ids arrive in both
    /// CLI forms, so test membership through `isUnread(anyOf:)`.
    @ObservationIgnored public var unreadChatIds: Set<String> = [] {
        didSet {
            guard oldValue != unreadChatIds else { return }
            for key in oldValue.symmetricDifference(unreadChatIds) { update(key) { $0.unread = self.unreadChatIds.contains(key) } }
        }
    }

    /// Sessions pinned to the top of the list, by canonical id (no `cli_`).
    /// Observed as a whole: a pin reorders the list, so every reader should
    /// re-render, and it changes only when you pin or unpin something.
    public var pinnedChatKeys: Set<String> = [] {
        didSet { pinnedChatKeysUnobserved = pinnedChatKeys }
    }
    @ObservationIgnored public private(set) var pinnedChatKeysUnobserved: Set<String> = []

    /// True when any of the supplied aliases for one session is pinned.
    public func isPinned(anyOf keys: @autoclosure () -> [String]) -> Bool {
        guard !pinnedChatKeys.isEmpty else { return false }
        return keys().contains { pinnedChatKeys.contains(AgentBridge.canonicalChatKey($0)) }
    }

    /// Allocation-free check for whether `session` is pinned under any of its read-state aliases.
    func isPinned(_ session: UnifiedSession, observed: Bool = true) -> Bool {
        let pinned = observed ? pinnedChatKeys : pinnedChatKeysUnobserved
        guard !pinned.isEmpty else { return false }
        return session.containsReadStateKey { key in
            pinned.contains(key) || (key.hasPrefix("cli_") && pinned.contains(String(key.dropFirst(4))))
        }
    }

    /// Per-chat user-configured SF Symbol icon (replaces the model/provider
    /// glyph in `UnifiedSessionRow` when no tool icon is active).
    @ObservationIgnored public var customIconsByChatId: [String: String] = [:] {
        didSet { diff(oldValue, customIconsByChatId) { cell, value in cell.customIcon = value } }
    }

    /// Per-chat latest activity event (session-list subtitle while running).
    @ObservationIgnored public var latestActivityByChatId: [String: AgentActivityEvent] = [:] {
        didSet { diff(oldValue, latestActivityByChatId) { cell, value in cell.latestActivity = value } }
    }

    /// Last time any activity was observed for a chat (list recency sort).
    /// Mirrored to `lastActiveTimeSubject` for persistence. One chat's time is set
    /// with `setLastActive(_:for:)`, which costs that chat; setting the whole map
    /// compares all of it.
    public var lastActiveTimeByChatId: [String: Date] {
        get { lastActiveTimes }
        set {
            let oldValue = lastActiveTimes
            lastActiveTimes = newValue
            guard oldValue != newValue else { return }
            diff(oldValue, newValue) { cell, value in cell.lastActive = value }
            if !updatesSuppressed {
                if recencyOrderMayChange(from: oldValue, to: newValue) { recencyMayHaveChanged() }
                lastActiveTimeSubject.send(newValue)
            }
        }
    }
    @ObservationIgnored private var lastActiveTimes: [String: Date] = [:]

    /// One chat's last-active time, at the cost of that one chat. Every event of a
    /// working agent sets it, and set through the whole map it copied the map and
    /// compared every chat's time two or three times over, on the main thread in the
    /// frames of a scroll (iPhone 17 Pro Max, 14 November 2026).
    public func setLastActive(_ time: Date, for chatId: String) {
        let previous = lastActiveTimes.updateValue(time, forKey: chatId)
        guard previous != time else { return }
        update(chatId) { $0.lastActive = time }
        guard !updatesSuppressed else { return }
        if recencyOrderMayChange(chatId, from: previous, to: time) { recencyMayHaveChanged() }
        lastActiveTimeSubject.send(lastActiveTimes)
    }
    /// Fires on `lastActiveTimeByChatId` changes (unless updates are suppressed).
    @ObservationIgnored public let lastActiveTimeSubject = PassthroughSubject<[String: Date], Never>()

    /// Per-chat session-row actions declared by tools (e.g. "Show Plan").
    @ObservationIgnored public var sessionActionsByChatId: [String: [SessionRowAction]] = [:] {
        didSet { diff(oldValue, sessionActionsByChatId) { cell, value in cell.sessionActions = value } }
    }

    /// Authoritative TodoWrite state per chat.
    @ObservationIgnored public var todoStates: [String: TodoState] = [:] {
        didSet { diff(oldValue, todoStates) { cell, value in cell.todoState = value } }
    }

    /// Per-chat dismissal marker for the in-chat lozenge.
    @ObservationIgnored public var dismissedTodoVersions: [String: Int] = [:] {
        didSet { diff(oldValue, dismissedTodoVersions) { cell, value in cell.dismissedTodoVersion = value } }
    }

    /// Per-chat "viewed in list" marker (session-list plan summary row).
    @ObservationIgnored public var listViewedTodoVersions: [String: Int] = [:] {
        didSet { diff(oldValue, listViewedTodoVersions) { cell, value in cell.listViewedTodoVersion = value } }
    }

    /// Per-chat agent turn phase, stored RAW (running / awaitingInput /
    /// completed / failed). The display collapse happens in `turnPhase(for:)`.
    @ObservationIgnored public var sessionPhases: [String: AgentTurnPhase] = [:] {
        didSet {
            guard oldValue != sessionPhases else { return }
            phasesRevision &+= 1
            if !updatesSuppressed, Self.workingOrAskingChanged(from: oldValue, to: sessionPhases) {
                // Once any scroll or slide rests, a burst as one, as a reorder does
                // (`recencyMayHaveChanged`). It is the arrangement's signal, not a row's:
                // each chat's own cell above takes its phase at once. Moved under the
                // finger, it re-evaluated the Agents list behind a chat being scrolled
                // (`RipulSessionsView.body{workingOrAskingRevision changed}`, Peter's Duo,
                // 13 November 2026).
                ChatSlideProbe.afterSlide("sessionStore.workingOrAsking") { [weak self] in
                    self?.workingOrAskingRevision &+= 1
                }
            }
            diff(oldValue, sessionPhases) { cell, value in cell.rawPhase = value }
        }
    }
    @ObservationIgnored public private(set) var phasesRevision = 0
    /// Moves only when a chat enters or leaves `running` / `awaitingInput`
    /// (`mustShow` in `SessionFamilies`), so bulk arrangement readers do not
    /// subscribe to hundreds of per-chat `SessionActivityCell`s.
    public private(set) var workingOrAskingRevision = 0 {
        didSet { workingOrAskingRevisionUnobserved = workingOrAskingRevision }
    }
    @ObservationIgnored public private(set) var workingOrAskingRevisionUnobserved = 0

    /// Number of allocated `SessionActivityCell`s, exposed for tests.
    var allocatedCellCountForTesting: Int { cells.count }

    /// When the phase above was established. No view reads it.
    @ObservationIgnored public var phaseTimestampByChatId: [String: Date] = [:]

    // MARK: - Per-chat reads (fine-grained: each goes through the chat's cell)

    /// True when any of the supplied aliases for one session is unread.
    public func isUnread(anyOf keys: [String?]) -> Bool {
        for case let key? in keys where !key.isEmpty {
            if cell(key).unread { return true }
            if key.hasPrefix("cli_"), cell(String(key.dropFirst(4))).unread { return true }
            if cell("cli_\(key)").unread { return true }
        }
        return false
    }

    /// Allocation-free unread check across `session`'s read-state aliases.
    /// When `observed` is false, reads `unreadChatIds` directly without creating
    /// or subscribing to `SessionActivityCell`s.
    func isUnread(_ session: UnifiedSession, observed: Bool = true) -> Bool {
        if observed {
            return session.containsReadStateKey { key in
                if cell(key).unread { return true }
                if key.hasPrefix("cli_"), cell(String(key.dropFirst(4))).unread { return true }
                return cell("cli_\(key)").unread
            }
        }
        guard !unreadChatIds.isEmpty else { return false }
        return session.containsReadStateKey { key in
            if unreadChatIds.contains(key) { return true }
            if key.hasPrefix("cli_"), unreadChatIds.contains(String(key.dropFirst(4))) { return true }
            return unreadChatIds.contains("cli_\(key)")
        }
    }

    /// User-chosen SF Symbol icon for any of the supplied aliases of a session,
    /// or nil when the row should show its model/provider icon.
    public func customIcon(anyOf keys: [String?]) -> String? {
        var found: String?
        for case let key? in keys where !key.isEmpty {
            for candidate in SessionReadLedger.iconLookupKeys(for: key) {
                if let icon = cell(candidate).customIcon, found == nil {
                    found = icon
                }
            }
        }
        return found
    }

    /// Allocation-free custom icon lookup across `session`'s read-state aliases.
    func customIcon(for session: UnifiedSession, observed: Bool = true) -> String? {
        if !observed, customIconsByChatId.isEmpty { return nil }
        var found: String?
        session.forEachReadStateKey { key in
            for candidate in SessionReadLedger.iconLookupKeys(for: key) {
                let icon = observed ? cell(candidate).customIcon : customIconsByChatId[candidate]
                if let icon, found == nil {
                    found = icon
                }
            }
        }
        return found
    }

    /// Whether a chat is mid-turn, or has stopped to ask its person something:
    /// the two states a list must not fold out of sight. Unlike `turnPhase`,
    /// a turn that has finished is neither.
    public func isWorkingOrAsking(_ chatId: String) -> Bool {
        guard !updatesSuppressed, let raw = cell(chatId).rawPhase else { return false }
        return raw == .running || raw == .awaitingInput
    }

    /// Unobserved variant for bulk `SessionFamilies.arrange` passes (paired with
    /// `workingOrAskingRevision` so a list body never subscribes to child cells).
    public func isWorkingOrAskingUnobserved(_ chatId: String) -> Bool {
        guard !updatesSuppressed, let raw = sessionPhases[chatId] else { return false }
        return raw == .running || raw == .awaitingInput
    }

    /// Collapsed phase for display: running / awaitingInput; completed and
    /// failed read as awaitingInput ("your move"); idle is nil. Nil while
    /// updates are suppressed.
    public func turnPhase(for chatId: String) -> AgentTurnPhase? {
        turnPhase(for: chatId, observed: true)
    }

    func turnPhase(for chatId: String, observed: Bool) -> AgentTurnPhase? {
        guard !updatesSuppressed,
              let raw = observed ? cell(chatId).rawPhase : sessionPhases[chatId] else {
            return nil
        }
        switch raw {
        case .running, .awaitingInput: return raw
        case .completed, .failed: return .awaitingInput
        case .idle: return nil
        }
    }

    /// Raw phase for a chat (no collapse), through its cell.
    public func rawPhase(for chatId: String) -> AgentTurnPhase? { cell(chatId).rawPhase }

    /// Last-active time for a chat, through its cell.
    public func lastActive(for chatId: String) -> Date? { cell(chatId).lastActive }

    func lastActive(for chatId: String, observed: Bool) -> Date? {
        observed ? cell(chatId).lastActive : lastActiveTimeByChatId[chatId]
    }

    /// Session-row actions for a chat, through its cell.
    public func sessionActions(for chatId: String) -> [SessionRowAction]? { cell(chatId).sessionActions }

    func sessionActions(for chatId: String, observed: Bool) -> [SessionRowAction]? {
        observed ? cell(chatId).sessionActions : sessionActionsByChatId[chatId]
    }

    /// In-progress plan for a chat, or nil if dismissed or absent.
    public func visibleTodoState(for chatId: String) -> TodoState? {
        visibleTodoState(for: chatId, observed: true)
    }

    func visibleTodoState(for chatId: String, observed: Bool) -> TodoState? {
        if observed {
            let cell = cell(chatId)
            guard let state = cell.todoState else { return nil }
            if cell.dismissedTodoVersion == state.version { return nil }
            return state
        }
        guard let state = todoStates[chatId] else { return nil }
        if dismissedTodoVersions[chatId] == state.version { return nil }
        return state
    }

    /// Session-list variant — also hides the plan once the user has opened the chat.
    public func visibleTodoStateForList(for chatId: String) -> TodoState? {
        visibleTodoStateForList(for: chatId, observed: true)
    }

    func visibleTodoStateForList(for chatId: String, observed: Bool) -> TodoState? {
        guard let state = visibleTodoState(for: chatId, observed: observed) else { return nil }
        let viewed = observed ? cell(chatId).listViewedTodoVersion : listViewedTodoVersions[chatId]
        if let viewed, viewed >= state.version { return nil }
        return state
    }

    /// Short tool label for the session list. Gated by updatesSuppressed.
    public func latestToolLabelForList(for chatId: String) -> String? {
        guard !updatesSuppressed, let activity = cell(chatId).latestActivity else { return nil }
        return activity.displayName
    }

    /// Full tool activity event (toolStart or toolEnd) for the session list. Gated.
    public func latestToolActivityForList(for chatId: String) -> AgentActivityEvent? {
        latestToolActivityForList(for: chatId, observed: true)
    }

    func latestToolActivityForList(for chatId: String, observed: Bool) -> AgentActivityEvent? {
        guard !updatesSuppressed,
              let activity = observed ? cell(chatId).latestActivity : latestActivityByChatId[chatId] else {
            return nil
        }
        switch activity {
        case .toolStart, .toolEnd: return activity
        default: return nil
        }
    }

    // MARK: - Recently edited files (bulk; observed as a whole by Files)

    public struct RecentlyEditedFileRecord: Codable, Hashable, Sendable, Identifiable {
        public let path: String
        public var machineId: String?
        public var editCount: Int
        public var lastEditedAt: TimeInterval
        public var chatId: String?
        public var chatTitle: String?

        public var id: String { "\(machineId ?? ""):\(path)" }

        public init(
            path: String,
            machineId: String? = nil,
            editCount: Int = 1,
            lastEditedAt: TimeInterval = Date().timeIntervalSince1970,
            chatId: String? = nil,
            chatTitle: String? = nil
        ) {
            self.path = path
            self.machineId = machineId
            self.editCount = editCount
            self.lastEditedAt = lastEditedAt
            self.chatId = chatId
            self.chatTitle = chatTitle
        }
    }

    public var recentlyEditedFiles: [String] =
        UserDefaults.standard.stringArray(forKey: SessionListStore.recentlyEditedKey) ?? []

    public var recentlyEditedRecords: [RecentlyEditedFileRecord] =
        (UserDefaults.standard.stringArray(forKey: SessionListStore.recentlyEditedKey) ?? []).map {
            RecentlyEditedFileRecord(path: $0)
        }

    public static let maxRecentlyEditedFiles = 30
    private static let recentlyEditedKey = "ripulRecentlyEditedFiles"
    private static let recentlyEditedRecordsKey = "ripulRecentlyEditedRecords"
    @ObservationIgnored private var persistRecentWork: DispatchWorkItem?

    public init() {
        hydrateRecentlyEditedRecordsOffMain()
    }

    public func recordRecentlyEditedFile(
        _ path: String,
        machineId: String? = nil,
        chatId: String? = nil,
        chatTitle: String? = nil
    ) {
        var list = recentlyEditedFiles
        if let existing = list.firstIndex(of: path) { list.remove(at: existing) }
        list.insert(path, at: 0)
        if list.count > Self.maxRecentlyEditedFiles { list = Array(list.prefix(Self.maxRecentlyEditedFiles)) }
        if list != recentlyEditedFiles {
            recentlyEditedFiles = list
        }

        var records = recentlyEditedRecords
        let now = Date().timeIntervalSince1970
        if let idx = records.firstIndex(where: { $0.path == path && ($0.machineId == machineId || $0.machineId == nil || machineId == nil) }) {
            var existing = records.remove(at: idx)
            existing.editCount += 1
            existing.lastEditedAt = now
            if let machineId, !machineId.isEmpty { existing.machineId = machineId }
            if let chatId, !chatId.isEmpty { existing.chatId = chatId }
            if let chatTitle, !chatTitle.isEmpty { existing.chatTitle = chatTitle }
            records.insert(existing, at: 0)
        } else {
            records.insert(
                RecentlyEditedFileRecord(
                    path: path,
                    machineId: machineId,
                    editCount: 1,
                    lastEditedAt: now,
                    chatId: chatId,
                    chatTitle: chatTitle
                ),
                at: 0
            )
        }
        if records.count > Self.maxRecentlyEditedFiles {
            records = Array(records.prefix(Self.maxRecentlyEditedFiles))
        }
        recentlyEditedRecords = records
        scheduleRecentlyEditedPersist()
    }

    public func clearRecentlyEditedFiles() {
        if !recentlyEditedFiles.isEmpty { recentlyEditedFiles = [] }
        if !recentlyEditedRecords.isEmpty { recentlyEditedRecords = [] }
        persistRecentWork?.cancel()
        persistRecentWork = nil
        UserDefaults.standard.removeObject(forKey: Self.recentlyEditedKey)
        UserDefaults.standard.removeObject(forKey: Self.recentlyEditedRecordsKey)
    }

    public func removeRecentlyEditedFile(_ path: String, machineId: String? = nil) {
        if let idx = recentlyEditedFiles.firstIndex(of: path) {
            recentlyEditedFiles.remove(at: idx)
        }
        if let machineId {
            recentlyEditedRecords.removeAll { $0.path == path && $0.machineId == machineId }
        } else {
            recentlyEditedRecords.removeAll { $0.path == path }
        }
        scheduleRecentlyEditedPersist()
    }

    private func scheduleRecentlyEditedPersist() {
        persistRecentWork?.cancel()
        let snapshot = recentlyEditedFiles
        let recordsSnapshot = recentlyEditedRecords
        let work = DispatchWorkItem {
            DispatchQueue.global(qos: .utility).async {
                UserDefaults.standard.set(snapshot, forKey: SessionListStore.recentlyEditedKey)
                if let data = try? JSONEncoder().encode(recordsSnapshot) {
                    UserDefaults.standard.set(data, forKey: SessionListStore.recentlyEditedRecordsKey)
                }
            }
        }
        persistRecentWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func hydrateRecentlyEditedRecordsOffMain() {
        let legacyPaths = recentlyEditedFiles
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let data = UserDefaults.standard.data(forKey: SessionListStore.recentlyEditedRecordsKey),
                  let decoded = try? JSONDecoder().decode([RecentlyEditedFileRecord].self, from: data) else {
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Preserve any edits recorded before the background read returned.
                if self.recentlyEditedRecords.count <= legacyPaths.count {
                    self.recentlyEditedRecords = decoded
                }
            }
        }
    }

    // MARK: - Cell sync

    /// Apply per-key changes between two maps to existing cells only (a cell
    /// that has never been read loads its values when first created).
    private func diff<Value: Equatable>(_ old: [String: Value], _ new: [String: Value],
                                        apply: (SessionActivityCell, Value?) -> Void) {
        guard !updatesSuppressed, !cells.isEmpty, old != new else { return }
        for (key, value) in new where old[key] != value {
            if let cell = cells[key] { apply(cell, value) }
        }
        for key in old.keys where new[key] == nil {
            if let cell = cells[key] { apply(cell, nil) }
        }
    }

    private func update(_ key: String, _ body: (SessionActivityCell) -> Void) {
        guard !updatesSuppressed, let cell = cells[key] else { return }
        body(cell)
    }

    private func load(_ cell: SessionActivityCell, _ key: String) {
        cell.unread = unreadChatIds.contains(key)
        cell.customIcon = customIconsByChatId[key]
        cell.latestActivity = latestActivityByChatId[key]
        cell.lastActive = lastActiveTimeByChatId[key]
        cell.sessionActions = sessionActionsByChatId[key]
        cell.todoState = todoStates[key]
        cell.dismissedTodoVersion = dismissedTodoVersions[key]
        cell.listViewedTodoVersion = listViewedTodoVersions[key]
        cell.rawPhase = sessionPhases[key]
    }

    /// Not mid-slide or mid-scroll: a list does not move its rows under the
    /// finger, or under a chat sliding over it, as it holds them under the
    /// pointer. With several agents working their chats keep overtaking one
    /// another; a reorder lands when the slide or scroll rests, a burst as one.
    /// Only a list on screen with its order free follows it (GlassSessionsList's
    /// `followsRecency`). This hold first stood in for that: each reorder
    /// redrew every session list, hidden ones too, 70 to 170 ms at a time under
    /// the finger on an iPhone Duo (5 November 2026).
    private func recencyMayHaveChanged() {
        ChatSlideProbe.afterSlide("sessionStore.recency") { [weak self] in self?.recencyRevision &+= 1 }
    }

    private func resyncAllCells() {
        for (key, cell) in cells { load(cell, key) }
        recencyRevision &+= 1
        workingOrAskingRevision &+= 1
    }

    private static func isWorkingOrAskingPhase(_ phase: AgentTurnPhase?) -> Bool {
        phase == .running || phase == .awaitingInput
    }

    private static func workingOrAskingChanged(
        from old: [String: AgentTurnPhase],
        to new: [String: AgentTurnPhase]
    ) -> Bool {
        for (key, newPhase) in new where old[key] != newPhase {
            if isWorkingOrAskingPhase(old[key]) != isWorkingOrAskingPhase(newPhase) {
                return true
            }
        }
        for (key, oldPhase) in old where new[key] == nil {
            if isWorkingOrAskingPhase(oldPhase) {
                return true
            }
        }
        return false
    }

    /// Whether an updated time could reorder the chats: a new key, one whose
    /// 30-second recency bucket changed (which can overtake a chat whose time
    /// lives only in `UnifiedSession.lastUsed`), or one whose time crossed
    /// another key's. The common case — the running chat, already most recent,
    /// advancing within its 30s bucket — reorders nothing.
    /// `recencyOrderMayChange(from:to:)` for one chat whose time moved from `previous`.
    private func recencyOrderMayChange(_ key: String, from previous: Date?, to time: Date) -> Bool {
        guard let previous else { return true }
        if Int(previous.timeIntervalSince1970 / 30) != Int(time.timeIntervalSince1970 / 30) { return true }
        let low = min(previous, time), high = max(previous, time)
        for (other, otherTime) in lastActiveTimes where other != key && otherTime >= low && otherTime <= high { return true }
        return false
    }

    private func recencyOrderMayChange(from old: [String: Date], to new: [String: Date]) -> Bool {
        if old.count != new.count { return true }
        for (key, time) in new {
            guard let previous = old[key] else { return true }
            guard previous != time else { continue }
            if Int(previous.timeIntervalSince1970 / 30) != Int(time.timeIntervalSince1970 / 30) { return true }
            let low = min(previous, time), high = max(previous, time)
            for (other, otherTime) in new where other != key && otherTime >= low && otherTime <= high { return true }
        }
        return false
    }
}

/// Live list state for one chat key. Every property is set only on a real
/// change, so reading it costs a re-render only when this chat changes.
@MainActor
@Observable
public final class SessionActivityCell {
    public internal(set) var unread = false
    public internal(set) var customIcon: String?
    public internal(set) var latestActivity: AgentActivityEvent?
    public internal(set) var lastActive: Date?
    public internal(set) var sessionActions: [SessionRowAction]?
    public internal(set) var todoState: TodoState?
    public internal(set) var dismissedTodoVersion: Int?
    public internal(set) var listViewedTodoVersion: Int?
    public internal(set) var rawPhase: AgentTurnPhase?
    init() {}
}
