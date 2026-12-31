import Combine
import Foundation
import SwiftUI
import RipulCmsCore

/// Thin host-side adapter translating Ripul's live `RipulSessionListModel`,
/// `SessionFamilies`, `SessionListStore`, and `PendingQuestionStore` into
/// domain-agnostic `CmsJSON` rows for the generic CMS `richList` block
/// (starting with Home's "Jump back in").
///
/// Deliberately lives in `Sessions/` outside `CmsRender/`: the CMS `richList`
/// block knows zero Ripul session concepts, while this adapter reuses the exact
/// same `SessionFamilies.arrange`, `recentRows`, recency bucketing, identity
/// resolution, subtitle state machine, and persisted collapsed-family state as
/// `GlassSessionsList` so Home and Agents cannot drift.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class RipulRecentSessionsCmsAdapter: ObservableObject {
    /// Incremented when local family collapse/fold state or live session list
    /// state changes while observed, so the hosting view refreshes `hostData`.
    @Published public private(set) var revision: Int = 0

    /// Heads of families whose fold ("N more" / "Show fewer") is expanded.
    private var openFamilies: Set<String> = []
    /// Heads of families whose started chats are collapsed (synced with
    /// `GlassSessionsList`'s persisted `"ripulClosedSessionFamilies"` key).
    private var closedFamilies: Set<String>
    private static let closedFamiliesKey = "ripulClosedSessionFamilies"

    /// Latest arranged families snapshot (reused by action dispatch so
    /// `"takeOut"`, `"archive"`, `"toggleFamily"`, etc. resolve consistently).
    private var lastFamilies: SessionFamilies?
    private var lastSessionsById: [String: UnifiedSession] = [:]
    /// Chat keys currently displayed in Jump back in, observed by the live
    /// cell watcher so per-row tool/unread/running updates refresh smoothly.
    private var visibleSessionKeys: [String] = [] {
        // Set while the hosting view's body builds its rows.
        didSet { if oldValue != visibleSessionKeys { liveObserver.sourcesChanged() } }
    }
    private let liveObserver = ScrollSafeObserver<LiveState>("homeCmsSessions.live")

    /// The live values the shown rows are made from, in the two parts a change is answered by.
    private struct LiveState: Equatable {
        /// Answered by arranging the chats again.
        struct Structure: Equatable {
            var keys: [String]
            var sessionCount: Int
            var topSessionId: String?
            var tabsCount: Int
            var recency: Int
            var working: Int
            var pinned: Set<String>
            var mentions: Int
            var questions: Int
            var cellsHash: Int
        }
        var structure: Structure
        /// Answered by the shown rows' tool names and icons alone.
        var toolsHash: Int
    }
    private var groupChatKeys: Set<String> = []
    private var hasLoadedGroupChats = false
    private var tickerObserver: AnyCancellable?
    private var isActive = false
    private let toolCoalescer: SessionToolActivityCoalescer

    private struct RecentRowsCacheKey: Equatable {
        let revision: Int
        let limit: Int
        let onlyChatIds: Set<String>?
        let cloudFeatures: Bool
        let unifiedSessionsRevision: Int
        let unifiedSessionsCount: Int
        let recencyRevision: Int
        let workingRevision: Int
        let pinnedCount: Int
        let machinesRevision: Int
        let questionsRevision: Int
        let tabsCount: Int
    }
    /// Structural cache key for `SessionFamilies.arrange(...)`: excludes age ticks
    /// and live tool-activity changes so 15-second relative-time updates and active
    /// tool icon swaps never re-arrange all ~500 sessions on the main thread.
    private struct ArrangementCacheKey: Equatable {
        let structureRevision: Int
        let limit: Int
        let onlyChatIds: Set<String>?
        let unifiedSessionsRevision: Int
        let unifiedSessionsCount: Int
        let recencyRevision: Int
        let workingRevision: Int
        let pinnedCount: Int
        let machinesRevision: Int
        let questionsRevision: Int
        let tabsCount: Int
    }
    private var structureRevision: Int = 0
    private var cachedRowsKey: RecentRowsCacheKey?
    private var cachedRows: [[String: CmsJSON]] = []
    private var cachedArrangementKey: ArrangementCacheKey?
    private var cachedArrangedRows: [UnifiedSession] = []
    private var cachedRowEffectiveLast: [String: Date] = [:]
    private var lastAgeTickVersion: Int = 0
    private var appliedAgeTickVersion: Int = 0
    /// Number of full `SessionFamilies.arrange(...)` passes executed (for unit tests).
    internal private(set) var arrangeCountForTesting: Int = 0

    /// Interactive sheets triggered by context-menu items (Rename, Set Icon, Tags, Move To).
    @Published public var renamingSession: ChatSession?
    @Published public var renameText: String = ""
    @Published public var iconPickerSession: UnifiedSession?
    @Published public var taggingSession: UnifiedSession?
    @Published public var placingSession: UnifiedSession?
    @Published public var leavingInvitedSession: UnifiedSession?
    @Published public var archivingFamilyHead: UnifiedSession?
    @Published public var archivingFamilyChildren: [UnifiedSession] = []

    public convenience init() {
        self.init(toolCoalescer: SessionToolActivityCoalescer())
    }

    init(toolCoalescer: SessionToolActivityCoalescer) {
        self.toolCoalescer = toolCoalescer
        closedFamilies = Self.loadClosedFamilies()
        self.toolCoalescer.onFlush = { [weak self] in
            guard let self, self.isActive else { return }
            self.bumpDetailRevision(immediate: false)
        }
    }

    /// Activates or pauses live 15-second age ticks and syncs persisted family
    /// collapse state when CMS Home becomes visible.
    public func setActive(_ active: Bool, bridge: AgentBridge) {
        if active {
            let stored = Self.loadClosedFamilies()
            if closedFamilies != stored {
                closedFamilies = stored
                bumpRevision(immediate: false)
            }
        }
        if active == isActive { return }
        isActive = active
        guard active else {
            tickerObserver?.cancel()
            tickerObserver = nil
            return
        }
        // perf-ok: 15-second age bucket tick matching RelativeTimeText, active only while CMS Home is visible and paused while scrolling
        tickerObserver = Timer.publish(every: 15, on: .main, in: .default)
            .autoconnect()
            .sink { [weak self] _ in
                guard !ChatSlideProbe.isHolding, !ListMotion.holdsTicks else { return }
                self?.refreshRelativeTimeLabelsIfChanged(now: Date())
            }
        if !hasLoadedGroupChats {
            hasLoadedGroupChats = true
            Task { [weak self, weak bridge] in
                guard let bridge else { return }
                if let ids = await bridge.getGroupChatIds(), !ids.isEmpty, let self, self.groupChatKeys != ids {
                    self.groupChatKeys = ids
                    self.bumpDetailRevision(immediate: false)
                }
            }
        }
        refreshRelativeTimeLabelsIfChanged(now: Date())
    }

    /// Follows the live values behind the shown rows while `active`, outside SwiftUI, so an
    /// agent's activity leaves the hosting view alone while the page scrolls.
    func observeLive(_ active: Bool, model: RipulSessionListModel, bridge: AgentBridge) {
        guard active else { liveObserver.stop(); return }
        guard !liveObserver.isRunning else { return }
        liveObserver.start(read: { [weak self] in
            Self.liveState(keys: self?.visibleSessionKeys ?? [], model: model, bridge: bridge)
        }, changed: { [weak self] old, new in
            guard let self else { return }
            if old.structure != new.structure { self.bumpRevision(immediate: false) }
            if old.toolsHash != new.toolsHash {
                self.handleWatchedToolActivityChange(keys: self.visibleSessionKeys, store: bridge.sessionList)
            }
        })
    }

    private static func liveState(keys: [String], model: RipulSessionListModel, bridge: AgentBridge) -> LiveState {
        let store = bridge.sessionList
        let sessions = model.unifiedSessions
        let questions = PendingQuestionStore.shared
        var hasher = Hasher()
        var toolsHasher = Hasher()
        for key in keys {
            let cell = store.cell(key)
            hasher.combine(cell.unread)
            hasher.combine(cell.customIcon)
            hasher.combine(cell.rawPhase)
            hasher.combine(cell.todoState?.todos.count)
            hasher.combine(cell.todoState?.todos.filter { $0.status == "completed" }.count)
            hasher.combine(cell.dismissedTodoVersion)
            hasher.combine(cell.listViewedTodoVersion)
            toolsHasher.combine(cell.latestActivity?.toolCallId)
            toolsHasher.combine(cell.latestActivity?.toolNameForIcon)
            toolsHasher.combine(cell.latestActivity?.displayName)
            toolsHasher.combine(cell.latestActivity?.detail)
        }
        return LiveState(
            structure: .init(
                keys: keys,
                sessionCount: sessions.count,
                topSessionId: sessions.first?.id,
                tabsCount: bridge.sessions.count,
                recency: store.recencyRevision,
                working: store.workingOrAskingRevision,
                pinned: store.pinnedChatKeys,
                mentions: questions.mentionActivityRevision,
                // The revision is not observed itself: the questions are, for it.
                questions: { _ = questions.questions; return questions.questionsRevision }(),
                cellsHash: hasher.finalize()
            ),
            toolsHash: toolsHasher.finalize()
        )
    }

    public func refreshGroupChats(bridge: AgentBridge) async {
        if let ids = await bridge.getGroupChatIds(), !ids.isEmpty, groupChatKeys != ids {
            groupChatKeys = ids
            bumpDetailRevision(immediate: false)
        }
    }

    fileprivate func bumpRevision(immediate: Bool = true) {
        if immediate {
            structureRevision &+= 1
            revision &+= 1
        } else {
            ChatSlideProbe.afterSlide("homeCmsRecent.rev") { [weak self] in
                self?.structureRevision &+= 1
                self?.revision &+= 1
            }
        }
    }

    /// Re-serializes ONLY the already-arranged visible rows without re-running
    /// `SessionFamilies.arrange(...)` across all sessions (for live tool swaps,
    /// group-chat flag refreshes, and relative-time label ticks).
    fileprivate func bumpDetailRevision(immediate: Bool = true) {
        if immediate {
            revision &+= 1
        } else {
            ChatSlideProbe.afterSlide("homeCmsRecent.detail") { [weak self] in
                self?.revision &+= 1
            }
        }
    }

    /// Checks whether any of the ~5 visible rows' formatted relative-time label
    /// (`"2m"`, `"1h"`, etc.) actually changed on a 15-second tick. If every label
    /// is unchanged (~90% of ticks), does nothing — zero SwiftUI invalidation and
    /// zero `SessionFamilies.arrange(...)` work.
    @discardableResult
    internal func refreshRelativeTimeLabelsIfChanged(now: Date) -> Bool {
        guard !cachedRows.isEmpty, !cachedRowEffectiveLast.isEmpty else { return false }
        var changed = false
        var updated = cachedRows
        for idx in updated.indices {
            guard updated[idx]["rowKind"]?.stringValue == "item",
                  let id = updated[idx]["id"]?.stringValue,
                  let effectiveLast = cachedRowEffectiveLast[id] else { continue }
            let nextLabel = RelativeTimeText.string(for: effectiveLast, relativeTo: now)
            if updated[idx]["trailing"]?.stringValue != nextLabel {
                updated[idx]["trailing"] = .string(nextLabel)
                changed = true
            }
        }
        guard changed else { return false }
        cachedRows = updated
        lastAgeTickVersion &+= 1
        bumpDetailRevision(immediate: false)
        return true
    }

    /// Coalesce live tool bursts for watched rows before bumping `revision`,
    /// avoiding list rebuilds and flashing when tools fire faster than the dwell window.
    private func handleWatchedToolActivityChange(keys: [String], store: SessionListStore) {
        var changedImmediately = false
        for key in keys {
            let before = toolCoalescer.currentDisplayed(for: key)
            let after = toolCoalescer.resolve(for: key, raw: store.latestToolActivityForList(for: key, observed: false))
            if before?.toolDisplayKey != after?.toolDisplayKey {
                changedImmediately = true
            }
        }
        if changedImmediately {
            bumpDetailRevision(immediate: false)
        }
    }

    // MARK: - Build generic `richList` rows

    public func buildRecentRows(
        model: RipulSessionListModel,
        bridge: AgentBridge,
        cache: RipulSessionCache,
        limit: Int,
        now: Date = Date(),
        cloudFeatures: Bool = true
    ) -> [[String: CmsJSON]] {
        buildRows(
            model: model,
            bridge: bridge,
            cache: cache,
            limit: limit,
            onlyChatIds: nil,
            now: now,
            cloudFeatures: cloudFeatures
        )
    }

    /// Builds live `richList` rows restricted to a specific set of chat IDs
    /// (matching `GlassSessionsList` `.only(chatIds:)` for Specialists and Projects):
    /// matches any canonical attention key, keeps pinned sessions first, and nests
    /// families strictly within the filtered set.
    public func buildFilteredRows(
        onlyChatIds: Set<String>,
        model: RipulSessionListModel,
        bridge: AgentBridge,
        cache: RipulSessionCache,
        now: Date = Date(),
        cloudFeatures: Bool = true
    ) -> [[String: CmsJSON]] {
        guard !onlyChatIds.isEmpty else {
            lastFamilies = nil
            lastSessionsById = [:]
            visibleSessionKeys = []
            cachedRowsKey = nil
            cachedRows = []
            return []
        }
        return buildRows(
            model: model,
            bridge: bridge,
            cache: cache,
            limit: Int.max,
            onlyChatIds: Set(onlyChatIds.map(UnifiedSession.canonicalKey)),
            now: now,
            cloudFeatures: cloudFeatures
        )
    }

    private func buildRows(
        model: RipulSessionListModel,
        bridge: AgentBridge,
        cache: RipulSessionCache,
        limit: Int,
        onlyChatIds: Set<String>?,
        now: Date,
        cloudFeatures: Bool
    ) -> [[String: CmsJSON]] {
        let sessionStore = bridge.sessionList
        let tabs = bridge.tabsUnobserved
        let allSessions = model.unifiedSessionsUnobserved
        guard !allSessions.isEmpty else {
            lastFamilies = nil
            lastSessionsById = [:]
            visibleSessionKeys = []
            cachedRowsKey = nil
            cachedRows = []
            cachedArrangementKey = nil
            cachedArrangedRows = []
            cachedRowEffectiveLast = [:]
            return []
        }

        let sessionsRev = model.unifiedSessionsRevision
        let sessionsCount = allSessions.count
        let recencyRev = sessionStore.recencyRevisionUnobserved
        let workingRev = sessionStore.workingOrAskingRevisionUnobserved
        let pinnedCount = sessionStore.pinnedChatKeysUnobserved.count
        let machinesRev = model.machinesRevisionUnobserved
        let questionsRev = PendingQuestionStore.shared.questionsRevision
        let tabsCount = tabs.count

        let cacheKey = RecentRowsCacheKey(
            revision: revision,
            limit: limit,
            onlyChatIds: onlyChatIds,
            cloudFeatures: cloudFeatures,
            unifiedSessionsRevision: sessionsRev,
            unifiedSessionsCount: sessionsCount,
            recencyRevision: recencyRev,
            workingRevision: workingRev,
            pinnedCount: pinnedCount,
            machinesRevision: machinesRev,
            questionsRevision: questionsRev,
            tabsCount: tabsCount
        )
        if cachedRowsKey == cacheKey {
            return cachedRows
        }

        let arrangementKey = ArrangementCacheKey(
            structureRevision: structureRevision,
            limit: limit,
            onlyChatIds: onlyChatIds,
            unifiedSessionsRevision: sessionsRev,
            unifiedSessionsCount: sessionsCount,
            recencyRevision: recencyRev,
            workingRevision: workingRev,
            pinnedCount: pinnedCount,
            machinesRevision: machinesRev,
            questionsRevision: questionsRev,
            tabsCount: tabsCount
        )

        // Fast path for pure 15-second relative-time label ticks: `cachedRows` already
        // has updated `"trailing"` strings and no structural/tool input changed.
        if cachedArrangementKey == arrangementKey,
           let prevKey = cachedRowsKey,
           prevKey.cloudFeatures == cloudFeatures,
           appliedAgeTickVersion != lastAgeTickVersion,
           !cachedRows.isEmpty {
            appliedAgeTickVersion = lastAgeTickVersion
            cachedRowsKey = cacheKey
            return cachedRows
        }

        let hostIndex = SessionHostIndex()
        let placements = model.sessionPlacements
        let lastActiveById = model.lastActiveBySessionId

        let families: SessionFamilies
        let rows: [UnifiedSession]
        if cachedArrangementKey == arrangementKey, let cachedFamilies = lastFamilies {
            // Detail-only refresh (live tool-icon swap, group-chat sync, etc.):
            // reuse the arranged ~5 visible rows without re-running `SessionFamilies.arrange`
            // across all ~500 sessions on the main thread.
            families = cachedFamilies
            rows = cachedArrangedRows
        } else {
            let base: [UnifiedSession]
            if let onlyChatIds {
                base = allSessions.filter { session in
                    Self.attentionKeys(for: session, tabs: tabs, hostIndex: hostIndex).contains {
                        onlyChatIds.contains(UnifiedSession.canonicalKey($0))
                    }
                }
            } else {
                // Home's Jump back in shows only the most recent non-pinned chats
                // (matching `GlassSessionsList.arrangedFamilies` for `.recent`).
                let pinnedKeys = sessionStore.pinnedChatKeysUnobserved
                base = pinnedKeys.isEmpty
                    ? allSessions
                    : allSessions.filter { !sessionStore.isPinned($0, observed: false) }
            }

            guard !base.isEmpty else {
                lastFamilies = nil
                lastSessionsById = [:]
                visibleSessionKeys = []
                cachedRowsKey = cacheKey
                cachedRows = []
                cachedArrangementKey = arrangementKey
                cachedArrangedRows = []
                cachedRowEffectiveLast = [:]
                return []
            }

            let placementOf: (UnifiedSession) -> String? = { session in
                Self.placement(of: session, in: placements)
            }

            let buckets = Dictionary(
                base.map { session in
                    (session.id, Self.sortBucket(for: session, sessionStore: sessionStore, tabs: tabs,
                                                 lastActiveById: lastActiveById, hostIndex: hostIndex))
                },
                uniquingKeysWith: max
            )

            let includePinnedOrder = onlyChatIds != nil
            arrangeCountForTesting &+= 1
            families = SessionFamilies.arrange(
                base,
                open: openFamilies,
                closed: closedFamilies,
                folds: true,
                isPinned: { includePinnedOrder && sessionStore.isPinned($0, observed: false) },
                priority: { _ in 0 },
                recency: { buckets[$0.id] ?? 0 },
                mustShow: { session in
                    sessionStore.isWorkingOrAskingUnobserved(session)
                        || Self.attention(for: session, tabs: tabs, hostIndex: hostIndex) != nil
                },
                mustReveal: { _ in false },
                heldOrder: nil,
                placedUnder: placementOf,
                maxConversations: limit
            )

            lastFamilies = families
            var byId: [String: UnifiedSession] = [:]
            byId.reserveCapacity(allSessions.count)
            for s in allSessions { byId[s.id] = s }
            lastSessionsById = byId

            rows = families.recentRows(conversations: limit, leaving: { $0.id.hasPrefix("invite:") })
            cachedArrangementKey = arrangementKey
            cachedArrangedRows = rows

            // Track keys of visible rows (plus their put-away children) so the
            // lightweight `@Observable` cell watcher updates live badges/tools/running state.
            var watchedKeys: [String] = []
            watchedKeys.reserveCapacity(rows.count * 2)
            for r in rows where SessionFamilies.foldDrawn(by: r) == nil {
                if let ripul = r.ripulSession {
                    watchedKeys.append(ripul.id)
                    if !ripul.sourceChatId.isEmpty { watchedKeys.append(ripul.sourceChatId) }
                }
                watchedKeys.append(r.metadataKey)
                for child in families.heads[r.id]?.putAway ?? [] {
                    if let ripul = child.ripulSession {
                        watchedKeys.append(ripul.id)
                        if !ripul.sourceChatId.isEmpty { watchedKeys.append(ripul.sourceChatId) }
                    }
                    watchedKeys.append(child.metadataKey)
                }
            }
            visibleSessionKeys = watchedKeys
        }

        // Machine icons keyed by machine display name (matching `GlassSessionsList`).
        var machineIcons: [String: String] = [:]
        for machine in model.machines {
            if let picked = machine.icon(cache: cache) {
                machineIcons[machine.displayName] = picked
            }
        }

        let teamSharedKeys = model.teamSharedKeys
        var effectiveLastByRow: [String: Date] = [:]
        effectiveLastByRow.reserveCapacity(rows.count)
        let built: [[String: CmsJSON]] = rows.map { row in
            if let fold = SessionFamilies.foldDrawn(by: row) {
                return Self.foldRowJSON(row: row, fold: fold, slice: families.groupSlice(ofRow: row.id))
            }
            let (json, effectiveLast) = Self.sessionRowJSON(
                session: row,
                families: families,
                sessionStore: sessionStore,
                toolCoalescer: toolCoalescer,
                model: model,
                tabs: tabs,
                hostIndex: hostIndex,
                lastActiveById: lastActiveById,
                machineIcons: machineIcons,
                placements: placements,
                groupChatKeys: groupChatKeys,
                teamSharedKeys: teamSharedKeys,
                now: now,
                cloudFeatures: cloudFeatures
            )
            effectiveLastByRow[row.id] = effectiveLast
            return json
        }
        cachedRowEffectiveLast = effectiveLastByRow
        appliedAgeTickVersion = lastAgeTickVersion
        cachedRowsKey = cacheKey
        cachedRows = built
        return built
    }

    // MARK: - Host action dispatch

    /// Handles `home.recentSessionAction` and `sessions.rowAction` host actions dispatched by `richList`.
    /// Returns `true` if handled.
    @discardableResult
    public func handleAction(
        _ name: String,
        params: [String: CmsJSON],
        model: RipulSessionListModel,
        bridge: AgentBridge,
        onOpenChat: (String, String?) -> Void
    ) -> Bool {
        guard name == "home.recentSessionAction" || name == "sessions.rowAction" else { return false }
        let verb = params.string("verb") ?? ""
        switch verb {
        case "open":
            guard let id = params.string("id"), !id.isEmpty else { return true }
            let machineId = params.string("machineId").flatMap { $0.isEmpty ? nil : $0 }
                ?? lastSessionsById[id]?.machineId
            onOpenChat(id, machineId)
            return true

        case "toggleFamily":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            let isClosed = lastFamilies?.heads[id]?.isClosed ?? closedFamilies.contains(id)
            if isClosed {
                closedFamilies.subtract([session.id, session.metadataKey])
            } else {
                closedFamilies.insert(session.id)
                closedFamilies.insert(session.metadataKey)
            }
            Self.saveClosedFamilies(closedFamilies)
            bumpRevision()
            return true

        case "toggleFold":
            guard let parentId = params.string("parentId"), !parentId.isEmpty else { return true }
            if openFamilies.contains(parentId) {
                openFamilies.remove(parentId)
            } else {
                openFamilies.insert(parentId)
            }
            bumpRevision()
            return true

        case "clearQuestion":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            let keys = Self.attentionKeys(for: session, tabs: bridge.sessions, hostIndex: SessionHostIndex())
            PendingQuestionStore.shared.dismiss(anyOf: keys)
            bumpRevision()
            return true

        case "markRead":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            bridge.markSessionRead(session)
            bumpRevision()
            return true

        case "markUnread":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            bridge.markSessionUnread(session)
            bumpRevision()
            return true

        case "togglePin":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            let isPinned = bridge.sessionList.isPinned(anyOf: session.readStateKeys)
            bridge.setSessionPinned(!isPinned, session)
            bumpRevision()
            return true

        case "archive":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            let children = (lastFamilies?.under[session.id] ?? []).filter { !$0.isSharedGuest }
            if !children.isEmpty {
                archivingFamilyHead = session
                archivingFamilyChildren = children
            } else {
                model.archiveSession(session)
                bumpRevision()
            }
            return true

        case "rename":
            guard let id = params.string("id"), let session = lastSessionsById[id],
                  let ripulTab = session.ripulSession else { return true }
            renameText = ""
            renamingSession = ripulTab
            return true

        case "setIcon":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            iconPickerSession = session
            return true

        case "editTags":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            taggingSession = session
            return true

        case "moveTo":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            placingSession = session
            return true

        case "takeOut":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            model.placeSession(session, under: nil, byItself: true)
            bumpRevision()
            return true

        case "putBack":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            model.placeSession(session, under: nil, byItself: false)
            bumpRevision()
            return true

        case "toggleTeamShare":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            let isShared = !model.teamSharedKeys.isEmpty
                && session.matchKeys.contains(where: model.teamSharedKeys.contains)
            model.setTeamShared(!isShared, session: session)
            bumpRevision()
            return true

        case "removeFromRipul":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            model.deleteSession(session, keepRemote: true)
            bumpRevision()
            return true

        case "removeInvited":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            model.removeInvitedSession(session)
            bumpRevision()
            return true

        case "leaveChat":
            guard let id = params.string("id"), let session = lastSessionsById[id] else { return true }
            leavingInvitedSession = session
            return true

        default:
            return false
        }
    }

    public func confirmArchiveSingle(model: RipulSessionListModel) {
        guard let head = archivingFamilyHead else { return }
        archivingFamilyHead = nil
        archivingFamilyChildren = []
        model.archiveSession(head)
        bumpRevision()
    }

    public func confirmArchiveFamily(model: RipulSessionListModel) {
        guard let head = archivingFamilyHead else { return }
        let family = [head] + archivingFamilyChildren
        archivingFamilyHead = nil
        archivingFamilyChildren = []
        for s in family { model.archiveSession(s) }
        bumpRevision()
    }

    public func cancelArchiveFamily() {
        archivingFamilyHead = nil
        archivingFamilyChildren = []
    }

    public func confirmLeaveInvited(model: RipulSessionListModel) {
        guard let session = leavingInvitedSession else { return }
        leavingInvitedSession = nil
        model.leaveInvitedSession(session)
        bumpRevision()
    }

    public func submitRename(bridge: AgentBridge) {
        guard let tab = renamingSession else { return }
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingSession = nil
        renameText = ""
        guard !trimmed.isEmpty else { return }
        bridge.renameSession(id: tab.id, sourceChatId: tab.sourceChatId, displayName: trimmed)
    }

    public func allKnownTags(model: RipulSessionListModel) -> [String] {
        var counts: [String: Int] = [:]
        for session in model.unifiedSessions {
            for tag in SessionTagVisibility.userTags(session.tags) {
                counts[tag, default: 0] += 1
            }
        }
        return counts.keys.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
    }

    /// Candidates valid for `PutUnderSheet` when placing `session` under another chat.
    public func placementCandidates(for session: UnifiedSession, in model: RipulSessionListModel) -> [UnifiedSession] {
        let placements = model.sessionPlacements
        let every = SessionFamilies.arrange(
            model.unifiedSessions,
            folds: false,
            recency: { _ in 0 },
            placedUnder: { Self.placement(of: $0, in: placements) }
        )
        return model.unifiedSessions
            .filter { !$0.isSharedGuest && every.canPlace([session.id], under: $0.id) }
            .sorted { $0.lastUsed > $1.lastUsed }
    }

    public func isNested(_ session: UnifiedSession) -> Bool {
        lastFamilies?.above[session.id] != nil
    }

    // MARK: - Row serialization

    private static func foldRowJSON(
        row: UnifiedSession,
        fold: SessionFamilies.Fold,
        slice: GlassRowGroupSlice?
    ) -> [String: CmsJSON] {
        [
            "id": .string(row.id),
            "rowKind": .string("fold"),
            "groupSlice": .string(sliceString(slice)),
            "joinsNext": .string("false"),
            "parentId": .string(fold.parentId),
            "foldIcon": .string(fold.isOpen ? "chevron.up" : "ellipsis"),
            "foldMaterial": .string(fold.isOpen ? "expand_less" : "more_horiz"),
            "foldLabel": .string(fold.isOpen ? "Show fewer" : "\(fold.count) more"),
            "foldA11y": .string(fold.isOpen ? "Show fewer chats under it" : "Show \(fold.count) more chats under it"),
        ]
    }

    private static func sessionRowJSON(
        session: UnifiedSession,
        families: SessionFamilies,
        sessionStore: SessionListStore,
        toolCoalescer: SessionToolActivityCoalescer,
        model: RipulSessionListModel,
        tabs: [ChatSession],
        hostIndex: SessionHostIndex,
        lastActiveById: [String: Date],
        machineIcons: [String: String],
        placements: [String: String],
        groupChatKeys: Set<String>,
        teamSharedKeys: Set<String>,
        now: Date,
        cloudFeatures: Bool
    ) -> ([String: CmsJSON], Date) {
        let head = families.heads[session.id]
        let putAway = head?.putAway ?? []
        let startedChats = head?.started ?? 0
        let startedChatsClosed = head?.isClosed ?? false
        let startedChatsNeedLooking = head?.needsLooking ?? false
        let familyDepth = families.depth[session.id] ?? 0

        let pending = attention(for: session, tabs: tabs, hostIndex: hostIndex)
        let isUnread = sessionStore.isUnread(session, observed: false) || pending != nil
        let isPinned = sessionStore.isPinned(session, observed: false)
        let showPinBadge = pending == nil && !isUnread && isPinned

        let identity = session.modelIdentity()
        let resolvedProvider = ProviderConstants.resolve(provider: session.provider, providerLabel: session.providerLabel)
        let providerIcon = resolvedProvider?.sfSymbol ?? "message.fill"
        let providerColorHex = resolvedProvider?.color ?? "#94a3b8"
        let identityColorHex = identity?.colorHex ?? providerColorHex
        let resolvedName = identity?.label
            ?? session.modelDisplayName
            ?? resolvedProvider?.label
            ?? ProviderConstants.defaultLabel

        // Active tool / custom icon for leading icon slot (debounced per chat)
        let ownTool = liveToolActivity(of: session, in: sessionStore, coalescer: toolCoalescer)
        let activeTool = ownTool ?? putAway.lazy.compactMap { liveToolActivity(of: $0, in: sessionStore, coalescer: toolCoalescer) }.first
        let activeToolIcon = activeTool.map { ToolIconMap.symbol(for: $0.toolNameForIcon) } ?? ""
        let activeToolMaterial = activeTool.map { ToolIconMap.material(for: $0.toolNameForIcon) } ?? ""
        let activeToolKey = activeTool?.toolIconKey ?? ""
        let customIcon = sessionStore.customIcon(for: session, observed: false)

        let leadingIcon: String
        let leadingGlyph: String
        let leadingColor: String
        if let customIcon, !customIcon.isEmpty {
            leadingIcon = customIcon
            leadingGlyph = ""
            leadingColor = identityColorHex
        } else if let identity {
            leadingIcon = ""
            leadingGlyph = identity.glyph
            leadingColor = identity.colorHex
        } else {
            leadingIcon = providerIcon
            leadingGlyph = ""
            leadingColor = providerColorHex
        }

        // Corner status badge (mutually exclusive: question/mention > unread > pinned)
        let badgeIcon: String
        let badgeMaterial: String
        let badgeTone: String
        let badgeLabel: String
        if let pending {
            badgeIcon = pending.isMention ? "at.circle.fill" : pending.isReplyCta ? "text.bubble.fill" : "questionmark.bubble.fill"
            badgeMaterial = pending.isMention ? "alternate_email" : pending.isReplyCta ? "chat" : "help"
            badgeTone = "accent"
            badgeLabel = pending.isMention
                ? "\(pending.fromName ?? "Someone") mentioned you"
                : pending.isReplyCta ? "Reply in chat" : "Needs your answer"
        } else if isUnread {
            badgeIcon = "envelope.fill"
            badgeMaterial = "mail"
            badgeTone = "text"
            badgeLabel = "Unread reply"
        } else if showPinBadge {
            badgeIcon = "pin.fill"
            badgeMaterial = "push_pin"
            badgeTone = "text"
            badgeLabel = "Pinned"
        } else {
            badgeIcon = ""
            badgeMaterial = ""
            badgeTone = ""
            badgeLabel = ""
        }

        // Title line trailing pills
        let countPill = (startedChatsClosed && startedChats > 0) ? "+\(startedChats)" : ""
        let countPillTone = startedChatsNeedLooking ? "accent" : "muted"
        let typingNames = session.ripulSession?.typingNames ?? []
        let isTyping = !typingNames.isEmpty
        let trailingPill: String = {
            if isTyping { return typingNames.joined(separator: ", ") + "…" }
            return session.ripulSession?.latestReplyAuthorName ?? ""
        }()
        let trailingPillTone = isTyping ? "accent" : "muted"

        // Subtitle: live tool/plan lozenge vs inline colored metadata + tags
        let activePlan: TodoState? = session.ripulSession.flatMap {
            sessionStore.visibleTodoState(for: $0.id, observed: false)
                ?? sessionStore.visibleTodoState(for: $0.sourceChatId, observed: false)
        }
        let listPlan: TodoState? = session.ripulSession.flatMap {
            sessionStore.visibleTodoStateForList(for: $0.id, observed: false)
                ?? sessionStore.visibleTodoStateForList(for: $0.sourceChatId, observed: false)
        }
        let subtitleState = SessionSubtitleState.resolve(
            activePlan: activePlan,
            listPlan: listPlan,
            latestToolActivity: ownTool
        )

        var lozengeText = ""
        var lozengeIcon = ""
        var lozengeDetail = ""
        switch subtitleState {
        case .planInProgress(let plan), .planCompleted(let plan):
            let completed = plan.todos.filter { $0.status == "completed" }.count
            let allDone = completed == plan.todos.count && !plan.todos.isEmpty
            lozengeText = "\(completed)/\(plan.todos.count)"
            lozengeIcon = allDone ? "checkmark.circle.fill" : "list.bullet.clipboard"
            lozengeDetail = subtitleState.detailText ?? ""
        case .toolActivity(let activity):
            lozengeText = activity.displayName ?? "Tool"
            lozengeIcon = ""
            lozengeDetail = subtitleState.detailText ?? ""
        default:
            lozengeDetail = subtitleState.detailText ?? ""
        }

        let machineIcon = session.machineName.flatMap { machineIcons[$0] }
        let hideProject = families.sharesFolder.contains(session.id)
        let hideBranch = families.sharesBranch.contains(session.id)

        var segments: [CmsJSON] = []
        if lozengeText.isEmpty && lozengeDetail.isEmpty {
            if familyDepth == 0, let starter = session.startedBy?.title, !starter.isEmpty {
                segments.append(.object([
                    "icon": .string("arrow.turn.down.right"),
                    "material": .string("subdirectory_arrow_right"),
                    "text": .string(starter),
                    "color": .string("mutedText"),
                    "priority": .number(0.5),
                ]))
            }
            let hasStarter = !segments.isEmpty
            if let machineIcon, !machineIcon.isEmpty {
                var obj: [String: CmsJSON] = [
                    "icon": .string(machineIcon),
                    "material": .string("computer"),
                    "color": .string("mutedText"),
                ]
                if hasStarter { obj["separatorBefore"] = .bool(true) }
                segments.append(.object(obj))
            }
            var nameObj: [String: CmsJSON] = [
                "text": .string(resolvedName),
                "color": .string(identityColorHex),
                "priority": .number(1),
            ]
            if hasStarter && (machineIcon == nil || machineIcon?.isEmpty == true) {
                nameObj["separatorBefore"] = .bool(true)
            }
            segments.append(.object(nameObj))

            if let project = session.projectName, !project.isEmpty, !hideProject, !hasStarter {
                segments.append(.object([
                    "text": .string(project),
                    "color": .string("mutedText"),
                    "separatorBefore": .bool(true),
                ]))
            }
            if let branch = session.gitBranch, !branch.isEmpty, !hideBranch {
                segments.append(.object([
                    "icon": .string("arrow.triangle.branch"),
                    "material": .string("account_tree"),
                    "text": .string(branch),
                    "color": .string("mutedText"),
                    "separatorBefore": .bool(true),
                ]))
            }
        }
        let userTags: [CmsJSON] = SessionTagVisibility.userTags(session.tags).map { .string($0) }

        // Trailing column: relative time + busy state + pulsing running icon + mention badge + quiet icons
        var effectiveLast = liveLastActive(of: session, in: sessionStore)
        for child in putAway { effectiveLast = max(effectiveLast, liveLastActive(of: child, in: sessionStore)) }
        if let cached = ([session] + putAway).compactMap({ lastActiveById[$0.id] }).max() {
            effectiveLast = max(effectiveLast, cached)
        }
        let mentionKeys = attentionKeys(for: session, tabs: tabs, hostIndex: hostIndex)
        if let mentionTime = PendingQuestionStore.shared.latestMentionAtUnobserved(anyOf: mentionKeys) {
            effectiveLast = max(effectiveLast, mentionTime)
        }
        if let createdAt = pending?.createdAt {
            effectiveLast = max(effectiveLast, Date(timeIntervalSince1970: createdAt / 1000))
        }
        let timeLabel = RelativeTimeText.string(for: effectiveLast, relativeTo: now)

        let ownRunning = sessionStore.isRunning(session, observed: false)
        let runningPutAway = putAway.first(where: { sessionStore.isRunning($0, observed: false) })
        let isRunning = ownRunning || runningPutAway != nil
        let pulseIcon: String = {
            guard isRunning else { return "" }
            if let machineIcon, !machineIcon.isEmpty { return machineIcon }
            if session.machineName != nil { return RemoteMachine.defaultHostIconName }
            #if os(iOS)
            if ProcessInfo.processInfo.isMacCatalystApp { return RemoteMachine.defaultHostIconName }
            return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            #else
            return RemoteMachine.defaultHostIconName
            #endif
        }()
        let pulseColorHex: String = {
            if !ownRunning, let child = runningPutAway {
                return child.modelIdentity()?.colorHex
                    ?? ProviderConstants.resolve(provider: child.provider, providerLabel: child.providerLabel)?.color
                    ?? providerColorHex
            }
            return identityColorHex
        }()

        let mentionCount = PendingQuestionStore.shared.unreadMentionCount(anyOf: mentionKeys)
        let isGroupChat = !groupChatKeys.isEmpty && (
            groupChatKeys.contains(session.id)
                || groupChatKeys.contains(session.metadataKey)
                || session.matchKeys.contains(where: groupChatKeys.contains)
        )
        let isTeamShared = !teamSharedKeys.isEmpty && session.matchKeys.contains(where: teamSharedKeys.contains)

        let activeSimulator = session.activeSimulator ?? putAway.lazy.compactMap(\.activeSimulator).first

        var trailingIcons: [CmsJSON] = []
        if let activeSimulator {
            trailingIcons.append(.object([
                "icon": .string(activeSimulator.sfSymbol),
                "material": .string(activeSimulator.materialIcon),
                "color": .string("accent"),
                "label": .string(activeSimulator.accessibilityLabel),
                "placement": .string("beforeText"),
            ]))
        }
        if let activeTool {
            trailingIcons.append(.object([
                "icon": .string(activeToolIcon),
                "material": .string(activeToolMaterial),
                "label": .string(activeTool.displayName ?? "Tool in use"),
            ]))
        }
        if mentionCount == 0 && isGroupChat {
            trailingIcons.append(.object([
                "icon": .string("person.2.fill"),
                "material": .string("group"),
                "label": .string("Group chat"),
            ]))
        }
        if isTeamShared {
            trailingIcons.append(.object([
                "icon": .string("person.3.fill"),
                "material": .string("groups"),
                "label": .string("Shared with team"),
            ]))
        }

        let isOpening = model.openingUnifiedSessionId == session.id
        let isArchiving = model.archivingUnifiedSessionId == session.id
        let isDeleting = model.deletingUnifiedSessionId == session.id || model.leavingUnifiedSessionId == session.id
        let busyLabel = isArchiving ? "Archiving" : isDeleting ? "Removing" : ""
        let busyTone = isArchiving ? "warning" : isDeleting ? "error" : ""

        // Context-menu visibility state columns
        let parentTitle = families.above[session.id]?.title ?? ""
        let hasPlacement = placement(of: session, in: placements) != nil
        let starterTitle = session.startedBy?.title ?? ""
        let canPutBack = parentTitle.isEmpty && hasPlacement && !starterTitle.isEmpty
        let teamMachine = session.machineId.flatMap { mid in model.machines.first(where: { $0.machineId == mid }) }
        let teamName = teamMachine?.teamName ?? ""
        let canToggleTeamShare = cloudFeatures && !session.isSharedGuest && !teamName.isEmpty
        let canMakePrivate = canToggleTeamShare && isTeamShared
        let canShareWithTeam = canToggleTeamShare && !isTeamShared

        let rowJSON: [String: CmsJSON] = [
            "id": .string(session.id),
            "machineId": .string(session.machineId ?? ""),
            "rowKind": .string("item"),
            "groupSlice": .string(sliceString(families.groupSlice(ofRow: session.id))),
            "joinsNext": .string(families.isJoinedToFold(session.id) ? "true" : "false"),
            "hasChildren": .string(startedChats > 0 ? "true" : "false"),
            "childrenExpanded": .string((startedChats > 0 && !startedChatsClosed) ? "true" : "false"),
            "disclosureA11y": .string("\(startedChatsClosed ? "Show" : "Hide") \(startedChats) \(startedChats == 1 ? "chat" : "chats") under it"),
            "icon": .string(leadingIcon),
            "material": .string(leadingIcon.isEmpty ? "" : "chat"),
            "glyph": .string(leadingGlyph),
            "color": .string(leadingColor),
            "activeToolIcon": .string(activeToolIcon),
            "activeToolMaterial": .string(activeToolMaterial),
            "activeToolKey": .string(activeToolKey),
            "badgeIcon": .string(badgeIcon),
            "badgeMaterial": .string(badgeMaterial),
            "badgeTone": .string(badgeTone),
            "badgeLabel": .string(badgeLabel),
            "title": .string(session.title),
            "isUnread": .string(isUnread ? "true" : "false"),
            "countPill": .string(countPill),
            "countPillTone": .string(countPillTone),
            "countPillLabel": .string(startedChats > 0 ? "\(startedChats) \(startedChats == 1 ? "chat" : "chats") under it put away" : ""),
            "trailingPill": .string(trailingPill),
            "trailingPillTone": .string(trailingPillTone),
            "lozengeText": .string(lozengeText),
            "lozengeIcon": .string(lozengeIcon),
            "lozengeColor": .string("mutedText"),
            "lozengeDetail": .string(lozengeDetail),
            "segments": .array(segments),
            "tags": .array(userTags),
            "trailing": .string(timeLabel),
            "isOpening": .string(isOpening ? "true" : "false"),
            "busyLabel": .string(busyLabel),
            "busyTone": .string(busyTone),
            "pulseIcon": .string(pulseIcon),
            "pulseMaterial": .string(pulseIcon.isEmpty ? "" : "computer"),
            "pulseColor": .string(pulseColorHex),
            "pulseLabel": .string(ownRunning ? "Running" : "Running under it"),
            "mentionCount": .number(Double(mentionCount)),
            "trailingIcons": .array(trailingIcons),
            // Context-menu flags
            "hasQuestion": .string(pending != nil ? "true" : "false"),
            "isPinned": .string(isPinned ? "true" : "false"),
            "isGuest": .string(session.isSharedGuest ? "true" : "false"),
            "canArchive": .string((!session.isSharedGuest && cloudFeatures) ? "true" : "false"),
            "canRename": .string(session.ripulSession != nil ? "true" : "false"),
            "canEditTags": .string(cloudFeatures ? "true" : "false"),
            "canMoveTo": .string((cloudFeatures && !session.isSharedGuest) ? "true" : "false"),
            "canTakeOut": .string((cloudFeatures && !session.isSharedGuest && !parentTitle.isEmpty) ? "true" : "false"),
            "parentTitle": .string(parentTitle),
            "canPutBack": .string((cloudFeatures && !session.isSharedGuest && canPutBack) ? "true" : "false"),
            "starterTitle": .string(starterTitle),
            "canMakePrivate": .string(canMakePrivate ? "true" : "false"),
            "canShareWithTeam": .string(canShareWithTeam ? "true" : "false"),
            "teamName": .string(teamName),
            "canRemoveFromRipul": .string((cloudFeatures && !session.isSharedGuest) ? "true" : "false"),
        ]
        return (rowJSON, effectiveLast)
    }

    // MARK: - Internal helpers (mirroring GlassSessionsList)

    private static func sliceString(_ slice: GlassRowGroupSlice?) -> String {
        switch slice {
        case .top?: return "top"
        case .middle?: return "middle"
        case .bottom?: return "bottom"
        case nil: return ""
        }
    }

    private static func placement(of session: UnifiedSession, in placements: [String: String]) -> String? {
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

    private static func liveLastActive(of session: UnifiedSession, in sessionStore: SessionListStore) -> Date {
        var best = session.lastUsed
        if let ripul = session.ripulSession {
            if let t = sessionStore.lastActiveTimeByChatId[ripul.id] { best = max(best, t) }
            if let t = sessionStore.lastActiveTimeByChatId[ripul.sourceChatId] { best = max(best, t) }
        }
        for key in session.matchKeys {
            if let t = sessionStore.lastActiveTimeByChatId[key] { best = max(best, t) }
        }
        return best
    }

    private static func sortBucket(
        for session: UnifiedSession,
        sessionStore: SessionListStore,
        tabs: [ChatSession],
        lastActiveById: [String: Date],
        hostIndex: SessionHostIndex
    ) -> Int {
        var best = liveLastActive(of: session, in: sessionStore)
        if let t = lastActiveById[session.id] { best = max(best, t) }
        if let t = PendingQuestionStore.shared.latestMentionAt(
            for: session,
            extraHosts: hostIndex.hosts(forSession: session, in: tabs)
        ) {
            best = max(best, t)
        }
        return Int(best.timeIntervalSince1970 / 30)
    }

    private static func attentionKeys(
        for session: UnifiedSession,
        tabs: [ChatSession],
        hostIndex: SessionHostIndex
    ) -> [String] {
        let extras = hostIndex.hosts(forSession: session, in: tabs)
        guard !extras.isEmpty else { return session.attentionKeys }
        return session.attentionKeys + extras
    }

    private static func attention(
        for session: UnifiedSession,
        tabs: [ChatSession],
        hostIndex: SessionHostIndex
    ) -> PendingAgentQuestion? {
        PendingQuestionStore.shared.first(
            for: session,
            extraHosts: hostIndex.hosts(forSession: session, in: tabs),
            observed: false
        )
    }

    private static func liveToolActivity(
        of session: UnifiedSession,
        in sessionStore: SessionListStore,
        coalescer: SessionToolActivityCoalescer
    ) -> AgentActivityEvent? {
        guard let ripul = session.ripulSession else { return nil }
        if let byTab = sessionStore.latestToolActivityForList(for: ripul.id, observed: false) {
            return coalescer.resolve(for: ripul.id, raw: byTab)
        }
        if !ripul.sourceChatId.isEmpty,
           ripul.sourceChatId != ripul.id,
           let bySource = sessionStore.latestToolActivityForList(for: ripul.sourceChatId, observed: false) {
            _ = coalescer.resolve(for: ripul.id, raw: nil)
            return coalescer.resolve(for: ripul.sourceChatId, raw: bySource)
        }
        _ = coalescer.resolve(for: ripul.id, raw: nil)
        if !ripul.sourceChatId.isEmpty, ripul.sourceChatId != ripul.id {
            _ = coalescer.resolve(for: ripul.sourceChatId, raw: nil)
        }
        return nil
    }

    private static func loadClosedFamilies() -> Set<String> {
        guard let arr = UserDefaults.standard.stringArray(forKey: closedFamiliesKey) else { return [] }
        return Set(arr)
    }

    private static func saveClosedFamilies(_ set: Set<String>) {
        UserDefaults.standard.set(Array(set), forKey: closedFamiliesKey)
    }
}

/// Interactive alerts, sheets, and live store watcher attached to a
/// `RipulRecentSessionsCmsAdapter`-backed `richList` (Rename, Set Icon, Tags,
/// Move To, Archive Family, Leave Chat).
@available(iOS 26.0, macOS 26.0, *)
public struct RipulRecentSessionsCmsSheets: ViewModifier {
    @ObservedObject var adapter: RipulRecentSessionsCmsAdapter
    let active: Bool
    let model: RipulSessionListModel
    let bridge: AgentBridge
    let onRefresh: (() async -> Void)?

    public init(
        adapter: RipulRecentSessionsCmsAdapter,
        active: Bool,
        model: RipulSessionListModel,
        bridge: AgentBridge,
        onRefresh: (() async -> Void)? = nil
    ) {
        self.adapter = adapter
        self.active = active
        self.model = model
        self.bridge = bridge
        self.onRefresh = onRefresh
    }

    public func body(content: Content) -> some View {
        content
            .onAppear { adapter.observeLive(active, model: model, bridge: bridge) }
            .onChange(of: active) { _, active in adapter.observeLive(active, model: model, bridge: bridge) }
            .onDisappear { adapter.observeLive(false, model: model, bridge: bridge) }
            .ripulAlert("Rename Session", isPresented: Binding(
                get: { adapter.renamingSession != nil },
                set: { if !$0 { adapter.renamingSession = nil } }
            )) {
                TextField("New name", text: $adapter.renameText)
                Button("Rename") { adapter.submitRename(bridge: bridge) }
                Button("Cancel", role: .cancel) { adapter.renamingSession = nil }
            }
            .ripulAlert(
                "Archive “\(adapter.archivingFamilyHead?.title ?? "chat")”?",
                isPresented: Binding(
                    get: { adapter.archivingFamilyHead != nil },
                    set: { if !$0 { adapter.cancelArchiveFamily() } }
                )
            ) {
                let count = adapter.archivingFamilyChildren.count
                Button("Archive All (\(count + 1))") { adapter.confirmArchiveFamily(model: model) }
                Button("Archive Just This Chat") { adapter.confirmArchiveSingle(model: model) }
                Button("Cancel", role: .cancel) { adapter.cancelArchiveFamily() }
            } message: {
                let count = adapter.archivingFamilyChildren.count
                Text("This chat has \(count) \(count == 1 ? "chat" : "chats") under it.")
            }
            .ripulAlert(
                "Leave “\(adapter.leavingInvitedSession?.title ?? "chat")”?",
                isPresented: Binding(
                    get: { adapter.leavingInvitedSession != nil },
                    set: { if !$0 { adapter.leavingInvitedSession = nil } }
                )
            ) {
                Button("Leave Chat", role: .destructive) { adapter.confirmLeaveInvited(model: model) }
                Button("Cancel", role: .cancel) { adapter.leavingInvitedSession = nil }
            } message: {
                Text("You will lose access to this shared chat unless invited again.")
            }
            .ripulSheet(item: $adapter.iconPickerSession) { session in
                SessionIconPicker(
                    sessionTitle: session.title,
                    currentIcon: bridge.sessionList.customIcon(anyOf: session.readStateKeys)
                ) { newIcon in
                    bridge.setSessionIcon(newIcon, session)
                    adapter.bumpRevision()
                }
            }
            .ripulSheet(item: $adapter.taggingSession) { session in
                SessionTagsEditor(
                    session: session,
                    suggestions: adapter.allKnownTags(model: model)
                ) { newTags in
                    adapter.taggingSession = nil
                    Task {
                        await bridge.setSessionTags(sessionId: session.metadataKey, tags: newTags)
                        if let onRefresh { await onRefresh() }
                    }
                }
            }
            .ripulSheet(item: $adapter.placingSession) { session in
                PutUnderSheet(
                    sessions: [session],
                    candidates: adapter.placementCandidates(for: session, in: model),
                    onMoveToTopLevel: adapter.isNested(session) ? {
                        model.placeSession(session, under: nil, byItself: true)
                        adapter.bumpRevision()
                    } : nil
                ) { parent in
                    model.placeSession(session, under: parent, byItself: false)
                    adapter.bumpRevision()
                }
            }
    }
}
