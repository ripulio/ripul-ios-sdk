import Combine
import Foundation
import SwiftUI
import RipulCmsCore
#if os(iOS)
import UIKit
#endif

/// Feature flag / PoC toggle for the CMS-backed Agents List (`agents` page on `ripul-app`).
public enum RipulCmsAgents {
    public static let pocDefaultsKey = "ripul.cms.agentsList.poc.v1"

    @MainActor
    public static var isEnabled: Bool {
        guard RipulFirstPartyCms.shared.isConfigured else { return false }
        if UserDefaults.standard.object(forKey: pocDefaultsKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: pocDefaultsKey)
    }

    @MainActor
    public static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: pocDefaultsKey)
    }
}

/// Interactive sheet & confirmation dialog state for the CMS Agents List.
/// Separated from `RipulAgentsListCmsAdapter` so presenting a sheet or alert
/// never invalidates the 400+ row list host.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class RipulAgentsListCmsSheetsModel: ObservableObject {
    public struct BatchTaggingSessions: Identifiable {
        public let id = UUID()
        public let sessions: [UnifiedSession]
    }

    public struct PlacingSessions: Identifiable {
        public let id = UUID()
        public let sessions: [UnifiedSession]
        public let clearsSelection: Bool
    }

    public struct ArchivingFamily {
        public let session: UnifiedSession
        public let started: [UnifiedSession]
        public let working: Int
    }

    @Published public var renamingSession: ChatSession?
    @Published public var renameText: String = ""
    @Published public var iconPickerSession: UnifiedSession?
    @Published public var taggingSession: UnifiedSession?
    @Published public var taggingSessions: BatchTaggingSessions?
    @Published public var placingSessions: PlacingSessions?
    @Published public var archivingFamily: ArchivingFamily?
    @Published public var showBatchArchiveConfirm: Bool = false
    @Published public var showBatchDeleteConfirm: Bool = false
    @Published public var leavingInvitedSession: UnifiedSession?
    #if DEBUG
    @Published public var makeColdResult: String?
    #endif

    public init() {}
}

/// High-performance `host:*` dataset & action adapter backing the CMS `agents`
/// page on `ripul-app`. Mirrors 100% of `GlassSessionsList`'s capabilities
/// (SessionFamilies arrangement, CoW per-row caching, cross-Mac remote search,
/// group/project/tag filtering, quick tag tabs, inline chat invites, footer
/// infinite scroll, multi-select + batch actions, drag-to-group + drag-to-tag,
/// swipe actions, dynamic submenus, and Core Animation family reveal tokens)
/// while keeping SwiftUI updates O(changed rows) via dictionary CoW reuse.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class RipulAgentsListCmsAdapter: ObservableObject {
    private static let closedFamiliesKey = "ripulClosedSessionFamilies"
    private static let invitePrefix = "invite:"
    private static let olderChatsRowId = "older-chats"
    private static let searchMessagesRowId = "search-in-messages"

    /// Snapshot of all host inputs consumed during a `sync` pass.
    public struct SyncInputs {
        public var bridge: AgentBridge
        public var model: RipulSessionListModel
        public var cache: RipulSessionCache
        public var sessions: [UnifiedSession]
        public var lastActiveBySessionId: [String: Date]
        public var machineIcons: [String: String]
        public var selectedSessionId: String?
        public var olderChats: OlderChatsRow?
        public var remoteSearch: RemoteSearchState?
        public var inviteManager: RipulInviteManager?
        public var hasInjectedInvitesSection: Bool
        public var showsMachinesPanel: Bool
        public var cloudFeatures: Bool
        public var sessionsPanelTitle: String
        public var supportsMultipleWindows: Bool
        public var hasOpenWindow: Bool
        public var rowMenuAction: ((UnifiedSession) -> RipulRowMenuAction?)?
        public var hasResolvedMachines: Bool
        public var isLoadingRemoteSessions: Bool
        public var isSeen: Bool
        public var visibility: SessionListVisibility? = nil
        public var sessionsRevision: Int
    }

    public struct Callbacks {
        public var onOpenUnifiedSession: (UnifiedSession) -> Void
        public var onFocusTab: (ChatSession) -> Void
        public var onOpenWindow: ((String) -> Void)?
        public var onRefresh: (() async -> Void)?
        public var onListedSessionsChanged: (([RipulListedSession]) -> Void)?
        public var onActiveTagFilterChanged: ((String?) -> Void)?
        public var onUpdateSearchText: (String) -> Void
    }

    /// Monotonic O(1) revision passed to `RipulCmsPage(hostDataRevision:)`.
    /// Non-`@Published` so `prepareSync` can update `hostData` safely inside `body`
    /// without emitting `objectWillChange` during a SwiftUI view update.
    public private(set) var dataRevision: Int = 0
    /// Published only from outside `body` (user actions, live watcher ticks, async results)
    /// so `RipulCmsAgentsView` re-evaluates and forwards the updated `dataRevision`.
    @Published public private(set) var localMutationTick: Int = 0
    /// Live `host:*` datasets pushed to `CmsRuntime` when `dataRevision` bumps.
    public private(set) var hostData: [String: [[String: CmsJSON]]] = [:]
    /// Sheet & alert presentation state (isolated from list rebuilds).
    public let sheets = RipulAgentsListCmsSheetsModel()

    /// Keys of the first ~25 visible rows, observed by `AgentsCmsLiveWatcher`
    /// so live tool lozenges / unread / todo progress stream in real time.
    public private(set) var watchedVisibleKeys: [String] = []
    /// Most recently arranged unfiltered top-100 sessions for Siri / voice commands.
    private var lastReportedListedSessions: [RipulListedSession] = []
    private var lastReportedActiveTag: String? = "__unset__"

    // Filter, search, selection & family UI state
    public private(set) var searchText: String = ""
    public private(set) var selectedTagFilter: String? = nil
    public private(set) var selectedProjectFilter: String? = nil
    public private(set) var groupChatsOnly: Bool = false
    public private(set) var groupChatKeys: Set<String> = []
    public private(set) var listedInvites: [RipulShareInvite] = []
    public private(set) var teamInviteCount: Int = 0
    private var joiningInviteToken: String? = nil
    private var inviteJoinError: String? = nil
    public private(set) var isSelecting: Bool = false
    public private(set) var selectedSessionIds: Set<String> = []
    private var openFamilies: Set<String> = []
    private var closedFamilies: Set<String> = []
    private var revealGeneration: Int = 0
    private var heldSessionOrder: [String]? = nil
    private var sessionOrderRelease: Task<Void, Never>?
    private var closedPersistWork: DispatchWorkItem?
    private var resetToken: Int = 0
    private let hostIndex = SessionHostIndex()
    private let cacheSuite: UserDefaults
    private let toolCoalescer: SessionToolActivityCoalescer

    // Cached arrangement & CoW per-row dictionary store
    private var lastInputs: SyncInputs?
    private var lastCallbacks: Callbacks?
    private var lastFamilies: SessionFamilies?
    private var lastSessionsById: [String: UnifiedSession] = [:]
    private var lastFilteredSessions: [UnifiedSession] = []
    private var lastFilterMetadata = FilterMetadata()
    private var lastFilterMetadataKey: FilterMetadataKey?
    private var lastSyncSignature: SyncSignature?
    private var rowCache: [String: (sig: RowSignature, json: [String: CmsJSON])] = [:]
    private var cachedTagsRows: [[String: CmsJSON]] = []
    private var cachedGroupFilterRows: [[String: CmsJSON]] = []
    private var cachedProjectFilterRows: [[String: CmsJSON]] = []
    private var cachedTagFilterRows: [[String: CmsJSON]] = []
    private var cachedAvailableTags: [String] = []

    public convenience init(cache: RipulSessionCache) {
        self.init(cache: cache, toolCoalescer: SessionToolActivityCoalescer())
    }

    init(cache: RipulSessionCache, toolCoalescer: SessionToolActivityCoalescer) {
        self.cacheSuite = cache.userDefaults
        self.toolCoalescer = toolCoalescer
        if let stored = cache.userDefaults.stringArray(forKey: Self.closedFamiliesKey) {
            self.closedFamilies = Set(stored)
        }
        self.toolCoalescer.onFlush = { [weak self] in
            ChatSlideProbe.afterSlide("agentsCms.toolFlush") {
                self?.resyncNow()
            }
        }
    }

    public var recentTags: [String] { cachedAvailableTags }

    public var selectedSessions: [UnifiedSession] {
        guard !selectedSessionIds.isEmpty, let inputs = lastInputs else { return [] }
        var seen = Set<String>()
        var result: [UnifiedSession] = []
        for s in lastFilteredSessions + inputs.sessions where selectedSessionIds.contains(s.id) {
            if seen.insert(s.id).inserted { result.append(s) }
        }
        return result
    }

    // MARK: - Sync

    /// Synchronous view-update entry point (safe to call from SwiftUI `body`):
    /// updates `hostData` and `dataRevision` without publishing `objectWillChange`.
    public func prepareSync(inputs: SyncInputs, callbacks: Callbacks, force: Bool = false) {
        performSync(inputs: inputs, callbacks: callbacks, force: force, notifySwiftUI: false)
    }

    public func sync(inputs: SyncInputs, callbacks: Callbacks, force: Bool = false) {
        performSync(inputs: inputs, callbacks: callbacks, force: force, notifySwiftUI: true)
    }

    private func performSync(inputs: SyncInputs, callbacks: Callbacks, force: Bool, notifySwiftUI: Bool) {
        self.lastInputs = inputs
        self.lastCallbacks = callbacks

        let effectivelySeen = inputs.visibility?.isSeen ?? inputs.isSeen
        // Never project 400+ rows while the Agents List is covered behind an open chat
        // or another tab — including on cold boot when `hostData` is still empty (caused
        // a 412 ms main-thread stall on Home right after launch/update on Duo, 21 Dec 2026).
        if !effectivelySeen && !force {
            return
        }

        // Respect closed-families synced externally (e.g. from Home Jump back in).
        if let stored = cacheSuite.stringArray(forKey: Self.closedFamiliesKey) {
            let storedSet = Set(stored)
            if closedPersistWork == nil && storedSet != closedFamilies {
                closedFamilies = storedSet
            }
        }

        // Drop a stale search query if the list shrinks to <= 12 chats.
        if inputs.sessions.count <= 12 && !searchText.isEmpty {
            searchText = ""
            resetToken += 1
            callbacks.onUpdateSearchText("")
        }

        // Compute filter metadata (memoized by sessionsRevision + chatCount + groupChatKeys + allKnownTags).
        let fm = resolveFilterMetadata(inputs: inputs)
        let activeProject = selectedProjectFilter.flatMap { fm.availableProjectSet.contains($0) ? $0 : nil }
        let activeTag: String? = {
            guard let t = selectedTagFilter else { return nil }
            if fm.availableTagSet.contains(t) { return t }
            return fm.availableTags.first { $0.caseInsensitiveCompare(t) == .orderedSame }
        }()
        let activeGroup = groupChatsOnly && fm.hasGroupChats

        if lastReportedActiveTag != activeTag {
            lastReportedActiveTag = activeTag
            let report = callbacks.onActiveTagFilterChanged
            DispatchQueue.main.async { report?(activeTag) }
        }

        // Skip expensive arrangement while hidden or mid-slide unless forced or chat count changed.
        let store = inputs.bridge.sessionList
        let qs = PendingQuestionStore.shared
        let now = Date()
        let timeBucket = Int(now.timeIntervalSince1970 / 30)

        let sig = SyncSignature(
            sessionsRevision: inputs.sessionsRevision,
            chatCount: inputs.sessions.count,
            machinesRevision: inputs.model.machinesRevisionUnobserved,
            recencyRevision: heldSessionOrder == nil ? store.recencyRevisionUnobserved : -1,
            workingRevision: store.workingOrAskingRevisionUnobserved,
            pinnedKeys: store.pinnedChatKeysUnobserved,
            tabsRevision: inputs.bridge.tabIdentityRevision,
            questionsRevision: qs.questionsRevision,
            mentionsRevision: effectivelySeen ? qs.mentionActivityRevisionUnobserved : 0,
            selectedSessionId: inputs.selectedSessionId,
            openingId: inputs.model.openingUnifiedSessionId,
            archivingId: inputs.model.archivingUnifiedSessionId,
            deletingId: inputs.model.deletingUnifiedSessionId,
            leavingId: inputs.model.leavingUnifiedSessionId,
            placements: inputs.model.sessionPlacements,
            teamSharedKeys: inputs.model.teamSharedKeys,
            isLoadingRemote: inputs.isLoadingRemoteSessions,
            hasResolvedMachines: inputs.hasResolvedMachines,
            olderState: inputs.olderChats?.state,
            olderNote: inputs.olderChats?.note,
            remoteSearchRevision: inputs.remoteSearch?.revision ?? 0,
            remoteIsSearching: inputs.remoteSearch?.isSearching ?? false,
            remoteIncludesMessages: inputs.remoteSearch?.includesMessages ?? false,
            remoteIncludesArchived: inputs.remoteSearch?.includesArchived ?? false,
            searchText: searchText,
            activeGroup: activeGroup,
            activeProject: activeProject,
            activeTag: activeTag,
            isSelecting: isSelecting,
            selectedIds: selectedSessionIds,
            openFamilies: openFamilies,
            closedFamilies: closedFamilies,
            revealGeneration: revealGeneration,
            heldOrder: heldSessionOrder,
            inviteCount: listedInvites.count,
            teamInviteCount: teamInviteCount,
            joiningInviteToken: joiningInviteToken,
            inviteJoinError: inviteJoinError,
            groupChatCount: groupChatKeys.count,
            panelTitle: inputs.sessionsPanelTitle,
            thinkingMode: inputs.bridge.navigationStore.showThinkingMode,
            timeBucket: timeBucket,
            resetToken: resetToken,
            visibleCellsHash: computeVisibleCellsHash(store: store)
        )

        if !force, lastSyncSignature == sig, !hostData.isEmpty {
            return
        }
        lastSyncSignature = sig

        // Build SessionFamilies arrangement (pinned -> recency -> search tiers -> families + folds).
        let currentTabs = inputs.bridge.tabsUnobserved
        let invites = visibleInviteRows(
            inputs: inputs,
            currentTabs: currentTabs,
            activeGroup: activeGroup,
            activeProject: activeProject,
            activeTag: activeTag
        )
        let searchResult = resolvedSearchMatches(
            inputs: inputs,
            activeGroup: activeGroup,
            activeProject: activeProject,
            activeTag: activeTag
        )
        lastFilteredSessions = searchResult.sessions
        let base = searchResult.sessions + invites
        let placements = inputs.model.sessionPlacements
        let buckets = Dictionary(
            base.map { ($0.id, sortBucket(for: $0, store: store, tabs: currentTabs, lastActiveById: inputs.lastActiveBySessionId)) },
            uniquingKeysWith: max
        )
        var searchTiers = searchResult.tiersById
        if !searchTiers.isEmpty {
            for inv in invites { searchTiers[inv.id] = 3 }
        }
        let hasActiveSearch = !searchTiers.isEmpty
        let families = MainThreadSampler.time("agentsCms.arrange") {
            SessionFamilies.arrange(
                base,
                open: openFamilies,
                closed: closedFamilies,
                folds: true,
                isPinned: store.pinnedChatKeysUnobserved.isEmpty ? { _ in false } : { store.isPinned($0, observed: false) },
                priority: hasActiveSearch ? { searchTiers[$0.id] ?? -1 } : { _ in 0 },
                recency: { buckets[$0.id] ?? 0 },
                mustShow: { session in
                    store.isWorkingOrAskingUnobserved(session) || self.attention(for: session, in: currentTabs) != nil
                },
                mustReveal: hasActiveSearch ? {
                    guard let tier = searchTiers[$0.id] else { return false }
                    return tier >= 2 || tier == 0
                } : { _ in false },
                heldOrder: heldSessionOrder,
                placedUnder: { Self.placement(of: $0, in: placements) }
            )
        }
        lastFamilies = families

        var byId: [String: UnifiedSession] = Dictionary(minimumCapacity: inputs.sessions.count + searchResult.sessions.count)
        for s in inputs.sessions { byId[s.id] = s }
        for s in searchResult.sessions where byId[s.id] == nil { byId[s.id] = s }
        for inv in invites { byId[inv.id] = inv }
        lastSessionsById = byId

        // Publish unfiltered top-100 listed sessions for Siri / voice commands.
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isSearching && activeTag == nil && activeProject == nil && !activeGroup {
            let listed = Array(
                families.all.lazy
                    .filter { !$0.id.hasPrefix(Self.invitePrefix) }
                    .prefix(RipulListedSession.limit)
                    .map { RipulListedSession(id: $0.id, title: $0.title) }
            )
            if listed != lastReportedListedSessions {
                lastReportedListedSessions = listed
                let report = callbacks.onListedSessionsChanged
                DispatchQueue.main.async { report?(listed) }
            }
        }
        #if os(iOS)
        let topIds = families.visible.prefix(40).map(\.id)
        if topIds != RipulChatLayerState.arrangedRowIds {
            RipulChatLayerState.arrangedRowIds = topIds
        }
        #endif

        // Project rows with CoW dictionary caching.
        let visibleSessions = families.visible
        let arranged = families.rowsWithFolds(visibleSessions)
        let nothingListed = visibleSessions.isEmpty

        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let showsSearchMessagesFooter = trimmedSearch.count >= 2
            && inputs.remoteSearch != nil
            && inputs.remoteSearch?.includesMessages == false
            && !isSelecting
        let showsOlderChatsFooter: Bool = {
            guard !showsSearchMessagesFooter, let older = inputs.olderChats, !isSelecting else { return false }
            if isSearching && inputs.remoteSearch != nil { return false }
            if visibleSessions.isEmpty && (!isSearching || older.state == .end) { return false }
            return true
        }()

        // Precompute thinking modes, team-sharing lookup, online machines, and multi-select
        // drag payload ONCE per sync so the per-row loop stays O(1) with zero JWT decoding.
        let curThinking = inputs.bridge.navigationStore.showThinkingMode
        let thinkingOptionsJSON: CmsJSON = .array([
            .object(["value": .string("none"), "label": .string("None"), "selected": .bool(curThinking == "none")]),
            .object(["value": .string("folded"), "label": .string("Folded"), "selected": .bool(curThinking == "folded")]),
            .object(["value": .string("open"), "label": .string("Open"), "selected": .bool(curThinking == "open")]),
        ])
        let teamLookup = inputs.cloudFeatures ? inputs.model.teamSharingLookup() : nil
        let onlineMachines = inputs.cloudFeatures ? inputs.model.machines.filter(\.isOnline) : []
        let multiSelectedDragPayload: String? = {
            guard inputs.cloudFeatures && selectedSessionIds.count > 1 else { return nil }
            let ordered = selectedSessions.filter { !$0.isSharedGuest }
            return ordered.isEmpty ? nil : SessionFamilies.dragPayload(for: ordered)
        }()

        var jsonRows: [[String: CmsJSON]] = []
        jsonRows.reserveCapacity(arranged.count + 1)
        var activeRowKeys = Set<String>()
        activeRowKeys.reserveCapacity(arranged.count)

        var newWatchedKeys: [String] = []
        var seenWatchedKeys = Set<String>()
        var watchedRowCount = 0
        newWatchedKeys.reserveCapacity(64)
        func appendWatchedKey(_ key: String?) {
            guard let key, !key.isEmpty, seenWatchedKeys.insert(key).inserted else { return }
            newWatchedKeys.append(key)
        }

        for row in arranged {
            if let fold = SessionFamilies.foldDrawn(by: row) {
                let slice = families.groupSlice(ofRow: row.id)
                jsonRows.append(Self.foldRowJSON(row: row, fold: fold, slice: slice))
                continue
            }
            if let invite = invite(for: row) {
                jsonRows.append(inviteRowJSON(invite: invite, session: row, currentTabs: currentTabs))
                continue
            }

            if watchedRowCount < 35 {
                watchedRowCount += 1
                if let ripul = row.ripulSession {
                    appendWatchedKey(ripul.id)
                    appendWatchedKey(ripul.sourceChatId)
                }
                appendWatchedKey(row.id)
                for child in families.heads[row.id]?.putAway ?? [] {
                    if let ripul = child.ripulSession {
                        appendWatchedKey(ripul.id)
                        appendWatchedKey(ripul.sourceChatId)
                    }
                    appendWatchedKey(child.id)
                }
            }
            activeRowKeys.insert(row.id)
            let rowDict = buildOrReuseSessionRow(
                session: row,
                families: families,
                inputs: inputs,
                currentTabs: currentTabs,
                activeProject: activeProject,
                thinkingOptionsJSON: thinkingOptionsJSON,
                teamLookup: teamLookup,
                onlineMachines: onlineMachines,
                multiSelectedDragPayload: multiSelectedDragPayload,
                now: now
            )
            jsonRows.append(rowDict)
        }

        if showsSearchMessagesFooter, let remoteSearch = inputs.remoteSearch {
            jsonRows.append(Self.searchMessagesFooterJSON(
                trimmedSearch: trimmedSearch,
                isSearching: remoteSearch.isSearching,
                nothingMatched: nothingListed
            ))
        } else if showsOlderChatsFooter, let older = inputs.olderChats {
            jsonRows.append(Self.olderChatsFooterJSON(
                older: older,
                searchText: searchText,
                isSearching: isSearching,
                remoteSearching: inputs.remoteSearch?.isSearching == true,
                nothingMatched: nothingListed,
                listedCount: visibleSessions.count
            ))
        }

        // Trim stale cache entries only when cache grows significantly past live set.
        if rowCache.count > activeRowKeys.count + 200 {
            rowCache = rowCache.filter { activeRowKeys.contains($0.key) }
            toolCoalescer.prune(keeping: seenWatchedKeys.union(activeRowKeys))
        }
        watchedVisibleKeys = newWatchedKeys
        lastSyncSignature?.visibleCellsHash = computeVisibleCellsHash(store: store)

        // Build state & filter datasets.
        let showOnboarding = inputs.hasResolvedMachines
            && inputs.model.machines.isEmpty
            && inputs.sessions.isEmpty
            && !inputs.isLoadingRemoteSessions
            && trimmedSearch.isEmpty
            && !cacheSuite.bool(forKey: "ripul.embeddedOnboardingDismissed")
        let showConnecting = !inputs.hasResolvedMachines
            && inputs.model.machines.isEmpty
            && inputs.sessions.isEmpty
            && trimmedSearch.isEmpty
        let hasMachinesPanel = inputs.showsMachinesPanel && inputs.model.machines.contains(where: { $0.can("cli") })
        let showsSearch = inputs.sessions.count > 12 || !searchText.isEmpty
        let showsFilter = fm.hasGroupChats || fm.availableProjects.count > 1 || !fm.availableTags.isEmpty
        let hasActiveFilter = activeGroup || activeProject != nil || activeTag != nil
        let filterLabel: String = {
            let parts = [activeProject, activeTag.map { "#\($0)" }].compactMap { $0 }
            if activeGroup {
                return (parts.isEmpty ? ["Group Chats"] : ["Group"] + parts).joined(separator: " · ")
            }
            return parts.isEmpty ? "" : parts.joined(separator: " · ")
        }()
        let emptyText: String = {
            if inputs.isLoadingRemoteSessions && inputs.sessions.isEmpty { return "" }
            if inputs.sessions.isEmpty { return "No sessions found." }
            if visibleSessions.isEmpty {
                if isSearching && inputs.remoteSearch?.isSearching == true {
                    return "Searching across all Macs…"
                }
                return "No matches for \"\(searchText)\"."
            }
            return ""
        }()
        let movableCount = selectedSessions.filter { !$0.isSharedGuest }.count
        let commonSelectedTags: String = {
            guard inputs.cloudFeatures && isSelecting && !selectedSessionIds.isEmpty else { return "" }
            return BatchSessionTagsEditor.commonUserTags(in: selectedSessions).joined(separator: ",")
        }()

        let showTeamInvites = !showOnboarding && !showConnecting
            && (inputs.hasInjectedInvitesSection || teamInviteCount > 0 || (inputs.inviteManager?.teamInvites.isEmpty == false))
        let stateRow: [String: CmsJSON] = [
            "loading": .string((inputs.isLoadingRemoteSessions && inputs.sessions.isEmpty) ? "true" : "false"),
            "emptyText": .string(emptyText),
            "showOnboarding": .string(showOnboarding ? "true" : "false"),
            "showConnecting": .string(showConnecting ? "true" : "false"),
            "showMainPanel": .string((!showOnboarding && !showConnecting) ? "true" : "false"),
            "hasMachinesPanel": .string(hasMachinesPanel ? "true" : "false"),
            "hasTeamInvites": .string((inputs.hasInjectedInvitesSection || inputs.inviteManager != nil) ? "true" : "false"),
            "showTeamInvites": .string(showTeamInvites ? "true" : "false"),
            "panelTitle": .string(inputs.sessionsPanelTitle),
            "showsSearch": .string(showsSearch ? "true" : "false"),
            "showsFilter": .string(showsFilter ? "true" : "false"),
            "showsInlineFilter": .string((showsFilter && !showsSearch) ? "true" : "false"),
            "filterActive": .string(hasActiveFilter ? "true" : "false"),
            "filterLabel": .string(filterLabel),
            "showsSelect": .string(inputs.cloudFeatures ? "true" : "false"),
            "selectDisabled": .string(inputs.sessions.isEmpty ? "true" : "false"),
            "isSelecting": .string(isSelecting ? "true" : "false"),
            "selectedCount": .number(Double(selectedSessionIds.count)),
            "hasBatchSelection": .string((isSelecting && !selectedSessionIds.isEmpty) ? "true" : "false"),
            "movableDisabled": .string(movableCount == 0 ? "true" : "false"),
            "cloudFeatures": .string(inputs.cloudFeatures ? "true" : "false"),
            "applyTagMode": .string((inputs.cloudFeatures && isSelecting && !selectedSessionIds.isEmpty) ? "true" : "false"),
            "appliedCommonTags": .string(commonSelectedTags),
            "isSearchingRemote": .string((inputs.remoteSearch?.isSearching == true) ? "true" : "false"),
            "includesMessages": .string((inputs.remoteSearch?.includesMessages == true) ? "true" : "false"),
            "includesArchived": .string((inputs.remoteSearch?.includesArchived == true) ? "true" : "false"),
            "inviteJoinError": .string(inviteJoinError ?? ""),
            "hasInviteJoinError": .string((inviteJoinError?.isEmpty == false) ? "true" : "false"),
            "revealToken": .string("r\(revealGeneration)"),
            "activeToken": .string(inputs.selectedSessionId ?? ""),
            "canDrag": .string(inputs.cloudFeatures ? "true" : "false"),
            "resetToken": .string(String(resetToken)),
        ]

        // Reuse unchanged auxiliary arrays to preserve O(1) CoW checks in CmsRuntime.
        let nextTagsRows = Self.tagTabRows(topTags: fm.topQuickFilterTags)
        if nextTagsRows != cachedTagsRows { cachedTagsRows = nextTagsRows }

        let nextGroupRows: [[String: CmsJSON]] = fm.hasGroupChats
            ? [["value": .string("group"), "label": .string("Group Chats")]]
            : []
        if nextGroupRows != cachedGroupFilterRows { cachedGroupFilterRows = nextGroupRows }

        let nextProjectRows: [[String: CmsJSON]] = fm.availableProjects.count > 1
            ? fm.availableProjects.map { ["value": .string($0), "label": .string($0)] }
            : []
        if nextProjectRows != cachedProjectFilterRows { cachedProjectFilterRows = nextProjectRows }

        let nextTagFilterRows: [[String: CmsJSON]] = fm.availableTags.map {
            ["value": .string($0), "label": .string($0)]
        }
        if nextTagFilterRows != cachedTagFilterRows { cachedTagFilterRows = nextTagFilterRows }

        hostData = [
            "host:agents_state": [stateRow],
            "host:agents_rows": jsonRows,
            "host:agents_tags": cachedTagsRows,
            "host:agents_filter_groups": cachedGroupFilterRows,
            "host:agents_filter_projects": cachedProjectFilterRows,
            "host:agents_filter_tags": cachedTagFilterRows,
        ]
        dataRevision &+= 1
        if notifySwiftUI {
            localMutationTick &+= 1
        }
    }

    // MARK: - Live updates from environment / external stores

    public func setGroupChatKeys(_ keys: Set<String>) {
        guard groupChatKeys != keys else { return }
        groupChatKeys = keys
        resyncNow()
    }

    public func setListedInvites(_ invites: [RipulShareInvite]) {
        guard listedInvites != invites else { return }
        listedInvites = invites
        resyncNow()
    }

    public func setTeamInviteCount(_ count: Int) {
        guard teamInviteCount != count else { return }
        teamInviteCount = count
        resyncNow()
    }

    public func handleHoverChanged(_ active: Bool) {
        if active {
            if heldSessionOrder == nil, let families = lastFamilies {
                heldSessionOrder = families.all.map(\.id)
            }
            sessionOrderRelease?.cancel()
            sessionOrderRelease = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                if !self.isSelecting && self.selectedSessionIds.isEmpty {
                    self.heldSessionOrder = nil
                    self.resyncNow()
                }
                self.sessionOrderRelease = nil
            }
        } else {
            if !isSelecting && selectedSessionIds.isEmpty {
                releaseSessionOrder()
            }
        }
    }

    public func releaseSessionOrder() {
        sessionOrderRelease?.cancel()
        sessionOrderRelease = nil
        if heldSessionOrder != nil {
            heldSessionOrder = nil
            resyncNow()
        }
    }

    public func resyncNow(force: Bool = false) {
        guard let inputs = lastInputs, let callbacks = lastCallbacks else { return }
        if !force, let visibility = inputs.visibility, !visibility.isSeen {
            return
        }
        sync(inputs: inputs, callbacks: callbacks, force: force)
    }

    // MARK: - Host Action Dispatch

    public func handleHostAction(_ name: String, params: [String: CmsJSON]) -> Bool {
        guard let inputs = lastInputs, let callbacks = lastCallbacks else { return false }
        switch name {
        case "agents.filterChanged":
            let nextSearch = params.string("q") ?? ""
            let nextGroup = (params.string("group") ?? "") == "group"
            let nextProject = params.string("project").flatMap { $0.isEmpty ? nil : $0 }
            let nextTag = params.string("tag").flatMap { $0.isEmpty ? nil : $0 }
            let searchChanged = searchText != nextSearch
            let filterChanged = selectedTagFilter != nextTag || selectedProjectFilter != nextProject || groupChatsOnly != nextGroup
            searchText = nextSearch
            groupChatsOnly = nextGroup
            selectedProjectFilter = nextProject
            selectedTagFilter = nextTag
            if searchChanged {
                callbacks.onUpdateSearchText(nextSearch)
            }
            if filterChanged {
                inputs.remoteSearch?.onFilterChanged(nextTag, nextProject)
            }
            resyncNow(force: true)
            return true

        case "agents.toggleSearchMessages":
            let next = params.string("active") == "true"
            inputs.remoteSearch?.onToggleMessages(next)
            return true

        case "agents.toggleSearchArchived":
            let next = params.string("active") == "true"
            inputs.remoteSearch?.onToggleArchived(next)
            return true

        case "agents.toggleSelectMode":
            if isSelecting {
                isSelecting = false
                selectedSessionIds.removeAll()
                releaseSessionOrder()
            } else {
                isSelecting = true
            }
            resyncNow(force: true)
            return true

        case "agents.toggleRowSelection":
            guard let id = params.string("id"), !id.isEmpty,
                  !id.hasPrefix(Self.invitePrefix),
                  !id.hasPrefix(SessionFamilies.foldRowPrefix),
                  id != Self.olderChatsRowId,
                  id != Self.searchMessagesRowId else { return true }
            if selectedSessionIds.contains(id) {
                selectedSessionIds.remove(id)
            } else {
                if !isSelecting { isSelecting = true }
                selectedSessionIds.insert(id)
            }
            resyncNow(force: true)
            return true

        case "agents.applyQuickTag":
            guard let tag = params.string("value"), !tag.isEmpty else { return true }
            let targets = selectedSessions
            guard !targets.isEmpty else { return true }
            isSelecting = false
            selectedSessionIds.removeAll()
            resyncNow(force: true)
            Task {
                await applyBatchTags(added: [tag], removed: [], to: targets, bridge: inputs.bridge)
                if let refresh = callbacks.onRefresh { await refresh() }
            }
            return true

        case "agents.dropOnTag":
            guard let carried = params.string("payload"), !carried.isEmpty,
                  let tag = params.string("value"), !tag.isEmpty else { return true }
            let dragged = SessionQuickTagFilters.sessionsToTag(fromDragPayload: carried, in: inputs.sessions)
            guard !dragged.isEmpty else { return true }
            if !selectedSessionIds.isEmpty { selectedSessionIds.removeAll() }
            if isSelecting { isSelecting = false }
            resyncNow(force: true)
            Task {
                await applyBatchTags(added: [tag], removed: [], to: dragged, bridge: inputs.bridge)
                if let refresh = callbacks.onRefresh { await refresh() }
            }
            return true

        case "agents.dropOnRow":
            guard let carried = params.string("payload"), !carried.isEmpty,
                  let targetId = params.string("targetId"), !targetId.isEmpty else { return true }
            handleDropOnRow(carried: carried, targetId: targetId, inputs: inputs)
            return true

        case "agents.batchAction":
            handleBatchAction(verb: params.string("verb") ?? "", inputs: inputs)
            return true

        case "agents.rowAction":
            return handleRowAction(params: params, inputs: inputs, callbacks: callbacks)

        default:
            return false
        }
    }

    private func handleRowAction(params: [String: CmsJSON], inputs: SyncInputs, callbacks: Callbacks) -> Bool {
        let verb = params.string("verb") ?? ""
        let id = params.string("id") ?? ""

        switch verb {
        case "open":
            if !selectedSessionIds.isEmpty { selectedSessionIds.removeAll() }
            if id == Self.searchMessagesRowId {
                inputs.remoteSearch?.onToggleMessages(true)
                return true
            }
            if id == Self.olderChatsRowId {
                if inputs.olderChats?.state == .more {
                    let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    inputs.olderChats?.load(isSearching ? searchText : nil)
                }
                return true
            }
            if let fold = lastFamilies?.fold(ofRow: id) {
                toggleFold(parentId: fold.parentId)
                return true
            }
            if let session = lastSessionsById[id], let inv = invite(for: session) {
                joinInvite(inv, inputs: inputs, callbacks: callbacks)
                return true
            }
            if let session = lastSessionsById[id] {
                let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if isSearching, let remoteSearch = inputs.remoteSearch, remoteSearch.archivedIds.contains(session.id) {
                    remoteSearch.onOpenArchived(session)
                } else {
                    callbacks.onOpenUnifiedSession(session)
                }
            }
            return true

        case "autoLoadOlder":
            let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if let older = inputs.olderChats, older.state == .more, !isSearching, older.note == nil {
                older.load(nil)
            }
            return true

        case "toggleFamily":
            guard let session = lastSessionsById[id] else { return true }
            let isClosed = lastFamilies?.heads[id]?.isClosed ?? closedFamilies.contains(id)
            if isClosed {
                closedFamilies.subtract([session.id, session.metadataKey])
            } else {
                closedFamilies.insert(session.id)
                closedFamilies.insert(session.metadataKey)
            }
            revealGeneration &+= 1
            schedulePersistClosedFamilies()
            resyncNow(force: true)
            return true

        case "toggleFold":
            let parentId = params.string("parentId") ?? lastFamilies?.fold(ofRow: id)?.parentId ?? ""
            guard !parentId.isEmpty else { return true }
            toggleFold(parentId: parentId)
            return true

        case "dismissInvite":
            guard let session = lastSessionsById[id], let inv = invite(for: session) else { return true }
            Task { await inputs.inviteManager?.dismissInvite(inv) }
            return true

        case "openWindow":
            guard !id.isEmpty else { return true }
            callbacks.onOpenWindow?(id)
            return true

        case "clearQuestion":
            guard let session = lastSessionsById[id] else { return true }
            let keys = attentionKeys(for: session, in: inputs.bridge.tabsUnobserved)
            PendingQuestionStore.shared.dismiss(anyOf: keys)
            resyncNow(force: true)
            return true

        case "markRead":
            guard let session = lastSessionsById[id] else { return true }
            inputs.bridge.markSessionRead(session)
            resyncNow(force: true)
            return true

        case "markUnread":
            guard let session = lastSessionsById[id] else { return true }
            inputs.bridge.markSessionUnread(session)
            resyncNow(force: true)
            return true

        case "togglePin":
            guard let session = lastSessionsById[id] else { return true }
            if sessionOrderRelease != nil { releaseSessionOrder() }
            let isPinned = inputs.bridge.sessionList.isPinned(anyOf: session.readStateKeys)
            inputs.bridge.setSessionPinned(!isPinned, session)
            resyncNow(force: true)
            return true

        case "archive":
            guard let session = lastSessionsById[id] else { return true }
            let every = everyFamily(inputs: inputs)
            let started = (every.under[session.id] ?? []).filter { !$0.isSharedGuest }
            if started.isEmpty {
                inputs.model.archiveSession(session)
                resyncNow(force: true)
            } else {
                let working = started.filter { inputs.bridge.sessionList.isRunning($0, observed: false) }.count
                sheets.archivingFamily = .init(session: session, started: started, working: working)
            }
            return true

        case "rename":
            guard let session = lastSessionsById[id], let tab = session.ripulSession else { return true }
            sheets.renameText = ""
            sheets.renamingSession = tab
            return true

        case "setIcon":
            guard let session = lastSessionsById[id] else { return true }
            sheets.iconPickerSession = session
            return true

        case "editTags":
            guard let session = lastSessionsById[id] else { return true }
            sheets.taggingSession = session
            return true

        case "moveTo":
            guard let session = lastSessionsById[id] else { return true }
            sheets.placingSessions = .init(sessions: [session], clearsSelection: false)
            return true

        case "takeOut":
            guard let session = lastSessionsById[id] else { return true }
            inputs.model.placeSession(session, under: nil, byItself: true)
            resyncNow(force: true)
            return true

        case "putBack":
            guard let session = lastSessionsById[id] else { return true }
            inputs.model.placeSession(session, under: nil, byItself: false)
            resyncNow(force: true)
            return true

        case "toggleTeamShare":
            guard let session = lastSessionsById[id], let team = inputs.model.teamSharing(for: session), team.canChange else { return true }
            inputs.model.setTeamShared(!team.shared, session: session)
            resyncNow(force: true)
            return true

        case "moveToMachine":
            guard let session = lastSessionsById[id],
                  let targetMachineId = params.string("optionValue"), !targetMachineId.isEmpty,
                  let target = inputs.model.machines.first(where: { $0.machineId == targetMachineId }) else { return true }
            inputs.model.moveSession(session, to: target)
            return true

        case "hostAction":
            guard let session = lastSessionsById[id], let extra = inputs.rowMenuAction?(session) else { return true }
            extra.run()
            return true

        case "setThinkingMode":
            guard let mode = params.string("optionValue"), !mode.isEmpty else { return true }
            Task { await inputs.bridge.setShowThinking(mode) }
            return true

        case "removeFromRipul":
            guard let session = lastSessionsById[id] else { return true }
            inputs.model.deleteSession(session, keepRemote: true)
            resyncNow(force: true)
            return true

        case "removeInvited":
            guard let session = lastSessionsById[id] else { return true }
            inputs.model.removeInvitedSession(session)
            resyncNow(force: true)
            return true

        case "leaveChat":
            guard let session = lastSessionsById[id] else { return true }
            sheets.leavingInvitedSession = session
            return true

        #if DEBUG
        case "makeCold":
            guard let session = lastSessionsById[id] else { return true }
            let mode = params.string("mode") ?? "phone"
            let includeMac = mode != "phone"
            let loseNextOpen = mode == "bothLose"
            let key = session.metadataKey
            let chatId = session.ripulSession?.id ?? (UUID(uuidString: key) != nil ? "cli_\(key)" : key)
            Task {
                let reply = await inputs.bridge.makeChatCold(
                    chatId: chatId,
                    machineId: session.machineId,
                    includeMac: includeMac,
                    loseNextOpen: loseNextOpen
                )
                sheets.makeColdResult = Self.describeMakeCold(reply)
            }
            return true
        #endif

        default:
            return false
        }
    }

    private func handleBatchAction(verb: String, inputs: SyncInputs) {
        switch verb {
        case "moveTo":
            let movable = selectedSessions.filter { !$0.isSharedGuest }
            guard !movable.isEmpty else { return }
            sheets.placingSessions = .init(sessions: movable, clearsSelection: true)
        case "tag":
            let targets = selectedSessions
            guard !targets.isEmpty else { return }
            sheets.taggingSessions = .init(sessions: targets)
        case "archive":
            guard !selectedSessionIds.isEmpty else { return }
            sheets.showBatchArchiveConfirm = true
        case "delete":
            guard !selectedSessionIds.isEmpty else { return }
            sheets.showBatchDeleteConfirm = true
        default:
            break
        }
    }

    private func handleDropOnRow(carried: String, targetId: String, inputs: SyncInputs) {
        let destination: UnifiedSession? = {
            if let fold = lastFamilies?.fold(ofRow: targetId) {
                return inputs.sessions.first { $0.id == fold.parentId }
            }
            guard !targetId.hasPrefix(SessionFamilies.foldRowPrefix),
                  targetId != Self.olderChatsRowId,
                  targetId != Self.searchMessagesRowId else { return nil }
            return inputs.sessions.first { $0.id == targetId }
        }()
        guard let destination, !destination.isSharedGuest else { return }
        let ids = SessionFamilies.draggedSessionIds(carried)
        let dragged = ids.compactMap { id in inputs.sessions.first(where: { $0.id == id }) }
        guard !dragged.isEmpty else { return }
        let every = everyFamily(inputs: inputs)
        guard every.canPlace(dragged.map(\.id), under: destination.id) else { return }
        inputs.model.placeSessions(dragged, under: destination, byItself: false)
        if !selectedSessionIds.isEmpty { selectedSessionIds.removeAll() }
        if isSelecting { isSelecting = false }
        resyncNow(force: true)
    }

    // MARK: - Sheet / Dialog Confirmations

    public func confirmArchiveSingle() {
        guard let fam = sheets.archivingFamily, let inputs = lastInputs else { return }
        sheets.archivingFamily = nil
        inputs.model.archiveSession(fam.session)
        resyncNow(force: true)
    }

    public func confirmArchiveFamily() {
        guard let fam = sheets.archivingFamily, let inputs = lastInputs else { return }
        sheets.archivingFamily = nil
        inputs.model.batchArchiveSessions(fam.started.reversed() + [fam.session])
        resyncNow(force: true)
    }

    public func confirmBatchArchive() {
        guard let inputs = lastInputs else { return }
        let sessions = selectedSessions
        isSelecting = false
        selectedSessionIds.removeAll()
        inputs.model.batchArchiveSessions(sessions)
        resyncNow(force: true)
    }

    public func confirmBatchDelete() {
        guard let inputs = lastInputs else { return }
        let sessions = selectedSessions
        isSelecting = false
        selectedSessionIds.removeAll()
        inputs.model.batchDeleteSessions(sessions)
        resyncNow(force: true)
    }

    public func confirmLeaveInvited() {
        guard let session = sheets.leavingInvitedSession, let inputs = lastInputs else { return }
        sheets.leavingInvitedSession = nil
        inputs.model.leaveInvitedSession(session)
        resyncNow(force: true)
    }

    public func submitRename() {
        guard let tab = sheets.renamingSession, let inputs = lastInputs else { return }
        let trimmed = sheets.renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        sheets.renamingSession = nil
        sheets.renameText = ""
        guard !trimmed.isEmpty else { return }
        inputs.bridge.renameSession(id: tab.id, sourceChatId: tab.sourceChatId, displayName: trimmed)
    }

    public func placementInfo(for placing: RipulAgentsListCmsSheetsModel.PlacingSessions) -> (candidates: [UnifiedSession], hasNested: Bool) {
        guard let inputs = lastInputs else { return ([], false) }
        let every = everyFamily(inputs: inputs)
        let ids = placing.sessions.map(\.id)
        let hasNested = placing.sessions.contains { every.above[$0.id] != nil }
        let candidates = inputs.sessions
            .filter { !$0.isSharedGuest && every.canPlace(ids, under: $0.id) }
            .sorted { $0.lastUsed > $1.lastUsed }
        return (candidates, hasNested)
    }

    public func completePlacement(_ placing: RipulAgentsListCmsSheetsModel.PlacingSessions, under parent: UnifiedSession?, byItself: Bool) {
        guard let inputs = lastInputs else { return }
        inputs.model.placeSessions(placing.sessions, under: parent, byItself: byItself)
        if placing.clearsSelection {
            isSelecting = false
            selectedSessionIds.removeAll()
        }
        resyncNow(force: true)
    }

    public func completeBatchTagging(_ batch: RipulAgentsListCmsSheetsModel.BatchTaggingSessions, added: [String], removed: [String]) {
        guard let inputs = lastInputs, let callbacks = lastCallbacks else { return }
        sheets.taggingSessions = nil
        isSelecting = false
        selectedSessionIds.removeAll()
        resyncNow(force: true)
        Task {
            await applyBatchTags(added: added, removed: removed, to: batch.sessions, bridge: inputs.bridge)
            if let refresh = callbacks.onRefresh { await refresh() }
        }
    }

    public func completeSingleTagging(_ session: UnifiedSession, newTags: [String]) {
        guard let inputs = lastInputs, let callbacks = lastCallbacks else { return }
        sheets.taggingSession = nil
        Task {
            await inputs.bridge.setSessionTags(sessionId: session.metadataKey, tags: newTags)
            if let refresh = callbacks.onRefresh { await refresh() }
        }
    }

    public func completeIconPick(_ session: UnifiedSession, icon: String?) {
        guard let inputs = lastInputs else { return }
        inputs.bridge.setSessionIcon(icon, session)
        resyncNow(force: true)
    }

    private func applyBatchTags(added: [String], removed: [String], to sessions: [UnifiedSession], bridge: AgentBridge) async {
        for session in sessions {
            let final = BatchSessionTagsEditor.mergedTags(existing: session.tags, added: added, removed: removed)
            guard final != session.tags else { continue }
            await bridge.setSessionTags(sessionId: session.metadataKey, tags: final)
        }
    }

    private func toggleFold(parentId: String) {
        if openFamilies.contains(parentId) {
            openFamilies.remove(parentId)
        } else {
            openFamilies.insert(parentId)
        }
        revealGeneration &+= 1
        resyncNow(force: true)
    }

    private func schedulePersistClosedFamilies() {
        let snapshot = closedFamilies
        closedPersistWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.closedPersistWork = nil
            if self.closedFamilies == snapshot {
                self.cacheSuite.set(Array(snapshot), forKey: Self.closedFamiliesKey)
            }
        }
        closedPersistWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func joinInvite(_ invite: RipulShareInvite, inputs: SyncInputs, callbacks: Callbacks) {
        guard joiningInviteToken == nil else { return }
        joiningInviteToken = invite.token
        inviteJoinError = nil
        resyncNow(force: true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.joiningInviteToken = nil
                self.resyncNow(force: true)
            }
            let result = await inputs.bridge.joinShareLink(token: invite.token)
            guard let tabId = result.tabId else {
                self.inviteJoinError = result.error ?? "Couldn't join that chat."
                return
            }
            if let chatId = invite.chatId {
                PendingQuestionStore.shared.clearMentions(anyOf: [chatId])
            }
            for tick in 0..<50 {
                if let tab = inputs.bridge.sessions.first(where: { $0.id == tabId || $0.sourceChatId == tabId }) {
                    callbacks.onFocusTab(tab)
                    await inputs.inviteManager?.fetchInvites()
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
                if tick % 5 == 4 { await inputs.bridge.fetchSessions() }
            }
            self.inviteJoinError = "Joined, but the chat hasn't appeared yet. Pull to refresh."
        }
    }

    // MARK: - Filter Metadata & Search Resolution

    private struct FilterMetadataKey: Equatable {
        var sessionsRevision: Int
        var chatCount: Int
        var groupChatKeys: Set<String>
        var allKnownTags: [String]
    }

    private struct FilterMetadata {
        var hasGroupChats: Bool = false
        var availableProjects: [String] = []
        var availableProjectSet: Set<String> = []
        var availableTags: [String] = []
        var availableTagSet: Set<String> = []
        var topQuickFilterTags: [String] = []
    }

    private func resolveFilterMetadata(inputs: SyncInputs) -> FilterMetadata {
        let knownTags = inputs.remoteSearch?.allKnownTags ?? []
        let key = FilterMetadataKey(
            sessionsRevision: inputs.sessionsRevision,
            chatCount: inputs.sessions.count,
            groupChatKeys: groupChatKeys,
            allKnownTags: knownTags
        )
        if lastFilterMetadataKey == key {
            return lastFilterMetadata
        }
        var foundGroup = false
        var projectSet = Set<String>()
        var recencyByTag: [String: Date] = [:]
        for s in inputs.sessions {
            if !foundGroup, isGroupChat(s) { foundGroup = true }
            if let name = s.projectName { projectSet.insert(name) }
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
            hasGroupChats: foundGroup,
            availableProjects: projects,
            availableProjectSet: projectSet,
            availableTags: tags,
            availableTagSet: Set(tags),
            topQuickFilterTags: SessionQuickTagFilters.topTags(in: inputs.sessions)
        )
        lastFilterMetadataKey = key
        lastFilterMetadata = built
        cachedAvailableTags = tags
        return built
    }

    private func isGroupChat(_ session: UnifiedSession) -> Bool {
        if session.isSharedGuest { return true }
        guard !groupChatKeys.isEmpty else { return false }
        return session.containsReadStateKey { key in
            groupChatKeys.contains(key) || (key.hasPrefix("cli_") && groupChatKeys.contains(String(key.dropFirst(4))))
        }
    }

    private func resolvedSearchMatches(
        inputs: SyncInputs,
        activeGroup: Bool,
        activeProject: String?,
        activeTag: String?
    ) -> (sessions: [UnifiedSession], tiersById: [String: Int]) {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let placements = inputs.model.sessionPlacements
        var base = inputs.sessions

        if activeGroup {
            base = SessionFamilies.filterKeepingDescendants(in: base, placedUnder: { Self.placement(of: $0, in: placements) }, where: isGroupChat)
        }
        if let project = activeProject {
            base = SessionFamilies.filterKeepingDescendants(in: base, placedUnder: { Self.placement(of: $0, in: placements) }) {
                $0.projectName == project
            }
        }
        if let tag = activeTag {
            base = SessionFamilies.filterKeepingDescendants(in: base, placedUnder: { Self.placement(of: $0, in: placements) }) {
                $0.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame })
            }
        }

        var tiersById: [String: Int] = [:]
        let terms = SessionFamilies.searchQueryTerms(trimmed)
        if !terms.isEmpty {
            let preSearchPool = base
            let remoteSearch = inputs.remoteSearch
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
            base = SessionFamilies.filterKeepingDescendants(in: preSearchPool, placedUnder: { Self.placement(of: $0, in: placements) }) { s in
                tiersById[s.id] != nil
            }

            if remoteReady, let remoteSearch, !remoteSearch.sessions.isEmpty {
                var seenIds = Set(base.map(\.id))
                var seenUuids = Set(base.map { UnifiedSession.cliUuid(for: $0.metadataKey) })
                var addedRemote = false
                for hit in remoteSearch.sessions {
                    if let project = activeProject, hit.projectName != project { continue }
                    if let tag = activeTag, !hit.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { continue }
                    if activeGroup && !isGroupChat(hit) { continue }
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
                    base = SessionFamilies.filterKeepingDescendants(in: combined, placedUnder: { Self.placement(of: $0, in: placements) }) {
                        matchedIds.contains($0.id)
                    }
                }
            }
        }
        return (base, tiersById)
    }

    private func everyFamily(inputs: SyncInputs) -> SessionFamilies {
        let placements = inputs.model.sessionPlacements
        return SessionFamilies.arrange(inputs.sessions, folds: false, recency: { _ in 0 }, placedUnder: { Self.placement(of: $0, in: placements) })
    }

    private func invite(for session: UnifiedSession) -> RipulShareInvite? {
        guard session.id.hasPrefix(Self.invitePrefix) else { return nil }
        let token = String(session.id.dropFirst(Self.invitePrefix.count))
        return listedInvites.first { $0.token == token }
    }

    private func visibleInviteRows(
        inputs: SyncInputs,
        currentTabs: [ChatSession],
        activeGroup: Bool,
        activeProject: String?,
        activeTag: String?
    ) -> [UnifiedSession] {
        guard !inputs.hasInjectedInvitesSection, inputs.inviteManager != nil, !listedInvites.isEmpty,
              !activeGroup, activeProject == nil, activeTag == nil else { return [] }
        let listed = Set(inputs.sessions.flatMap { attentionKeys(for: $0, in: currentTabs) }.map(PendingQuestionStore.canonical))
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seenTokens = Set<String>()
        let terms = SessionFamilies.searchQueryTerms(searchText)
        return listedInvites.compactMap { inv -> UnifiedSession? in
            guard seenTokens.insert(inv.token).inserted,
                  (inv.chatId.map { !listed.contains(PendingQuestionStore.canonical($0)) } ?? true) else { return nil }
            let row = UnifiedSession(
                id: Self.invitePrefix + inv.token,
                title: inv.displayLabel,
                lastUsed: dates.date(from: inv.createdAt) ?? .distantPast,
                hasKnownActivity: false,
                gitBranch: nil,
                messageCount: nil,
                projectName: nil,
                provider: nil,
                providerLabel: nil,
                machineName: nil,
                matchKeys: [inv.chatId].compactMap { $0 },
                cachedIsOpen: false,
                ripulSession: nil
            )
            if !terms.isEmpty && !terms.allSatisfy({ row.title.lowercased().contains($0) }) {
                return nil
            }
            return row
        }
    }

    // MARK: - CoW Row Serialization

    private struct SyncSignature: Equatable {
        var sessionsRevision: Int
        var chatCount: Int
        var machinesRevision: Int
        var recencyRevision: Int
        var workingRevision: Int
        var pinnedKeys: Set<String>
        var tabsRevision: Int
        var questionsRevision: Int
        var mentionsRevision: Int
        var selectedSessionId: String?
        var openingId: String?
        var archivingId: String?
        var deletingId: String?
        var leavingId: String?
        var placements: [String: String]
        var teamSharedKeys: Set<String>
        var isLoadingRemote: Bool
        var hasResolvedMachines: Bool
        var olderState: OlderChatsRow.State?
        var olderNote: String?
        var remoteSearchRevision: Int
        var remoteIsSearching: Bool
        var remoteIncludesMessages: Bool
        var remoteIncludesArchived: Bool
        var searchText: String
        var activeGroup: Bool
        var activeProject: String?
        var activeTag: String?
        var isSelecting: Bool
        var selectedIds: Set<String>
        var openFamilies: Set<String>
        var closedFamilies: Set<String>
        var revealGeneration: Int
        var heldOrder: [String]?
        var inviteCount: Int
        var teamInviteCount: Int
        var joiningInviteToken: String?
        var inviteJoinError: String?
        var groupChatCount: Int
        var panelTitle: String
        var thinkingMode: String
        var timeBucket: Int
        var resetToken: Int
        var visibleCellsHash: Int
    }

    private struct RowSignature: Equatable {
        var id: String
        var title: String
        var groupSlice: String
        var joinsNext: Bool
        var startedChats: Int
        var startedChatsClosed: Bool
        var startedChatsNeedLooking: Bool
        var familyDepth: Int
        var badgeIcon: String
        var badgeTone: String
        var isUnread: Bool
        var isPinned: Bool
        var leadingIcon: String
        var leadingGlyph: String
        var leadingColor: String
        var trailingPill: String
        var trailingPillTone: String
        var lozengeText: String
        var lozengeIcon: String
        var lozengeDetail: String
        var resolvedName: String
        var machineIcon: String
        var projectName: String
        var gitBranch: String
        var starterTitle: String
        var tags: [String]
        var timeLabel: String
        var pulseIcon: String
        var pulseColor: String
        var mentionCount: Int
        var activeToolIcon: String
        var activeToolMaterial: String
        var activeToolKey: String
        var activeSimulator: SessionActiveSimulator?
        var isGroupChat: Bool
        var isTeamShared: Bool
        var isOpening: Bool
        var isArchiving: Bool
        var isDeleting: Bool
        var isSelected: Bool
        var isActive: Bool
        var searchArchived: Bool
        var searchSnippet: String
        var parentTitle: String
        var canPutBack: Bool
        var canMakePrivate: Bool
        var canShareWithTeam: Bool
        var teamName: String
        var moveTargetIds: [String]
        var thinkingMode: String
        var hostActionTitle: String
        var dragPayload: String
        var canAcceptDrop: Bool
        var canOpenWindow: Bool
    }

    private func computeVisibleCellsHash(store: SessionListStore) -> Int {
        guard !watchedVisibleKeys.isEmpty else { return 0 }
        var hasher = Hasher()
        for key in watchedVisibleKeys {
            hasher.combine(store.unreadChatIds.contains(key))
            hasher.combine(store.customIconsByChatId[key])
            hasher.combine(store.turnPhase(for: key, observed: false))
            let activity = coalescedToolActivity(forChatKey: key, in: store)
            hasher.combine(activity?.toolCallId)
            hasher.combine(activity?.toolNameForIcon)
            hasher.combine(activity?.displayName)
            hasher.combine(activity?.detail)
            let todo = store.visibleTodoStateForList(for: key, observed: false)
            hasher.combine(todo?.todos.count)
            hasher.combine(todo?.todos.filter { $0.status == "completed" }.count)
        }
        return hasher.finalize()
    }

    private func buildOrReuseSessionRow(
        session: UnifiedSession,
        families: SessionFamilies,
        inputs: SyncInputs,
        currentTabs: [ChatSession],
        activeProject: String?,
        thinkingOptionsJSON: CmsJSON,
        teamLookup: RipulSessionListModel.TeamSharingLookup?,
        onlineMachines: [RemoteMachine],
        multiSelectedDragPayload: String?,
        now: Date
    ) -> [String: CmsJSON] {
        let store = inputs.bridge.sessionList
        let head = families.heads[session.id]
        let putAway = head?.putAway ?? []
        let startedChats = head?.started ?? 0
        let startedChatsClosed = head?.isClosed ?? false
        let startedChatsNeedLooking = head?.needsLooking ?? false
        let familyDepth = families.depth[session.id] ?? 0
        let sliceStr = Self.sliceString(families.groupSlice(ofRow: session.id))
        let joinsNext = families.isJoinedToFold(session.id)

        let pending = attention(for: session, in: currentTabs)
        let isUnread = store.isUnread(session, observed: false) || pending != nil
        let isPinned = store.isPinned(session, observed: false)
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

        let ownTool = liveToolActivity(of: session, in: store)
        let activeTool = ownTool ?? putAway.lazy.compactMap { self.liveToolActivity(of: $0, in: store) }.first
        let customIcon = store.customIcon(for: session, observed: false)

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

        let typingNames = session.ripulSession?.typingNames ?? []
        let isTyping = !typingNames.isEmpty
        let trailingPill: String = isTyping
            ? typingNames.joined(separator: ", ") + "…"
            : (session.ripulSession?.latestReplyAuthorName ?? "")
        let trailingPillTone = isTyping ? "accent" : "muted"

        let activePlan: TodoState? = session.ripulSession.flatMap {
            store.visibleTodoState(for: $0.id, observed: false)
                ?? store.visibleTodoState(for: $0.sourceChatId, observed: false)
        }
        let listPlan: TodoState? = session.ripulSession.flatMap {
            store.visibleTodoStateForList(for: $0.id, observed: false)
                ?? store.visibleTodoStateForList(for: $0.sourceChatId, observed: false)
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
            lozengeDetail = subtitleState.detailText ?? ""
        default:
            lozengeDetail = subtitleState.detailText ?? ""
        }

        let machineIcon = session.machineName.flatMap { inputs.machineIcons[$0] } ?? ""
        let hideProject = activeProject != nil || families.sharesFolder.contains(session.id)
        let hideBranch = families.sharesBranch.contains(session.id)
        let projectShown = hideProject ? "" : (session.projectName ?? "")
        let branchShown = hideBranch ? "" : (session.gitBranch ?? "")
        let starterShown = (familyDepth == 0) ? (session.startedBy?.title ?? "") : ""
        let userTagStrings = SessionTagVisibility.userTags(session.tags)

        var effectiveLast = Self.liveLastActive(of: session, in: store)
        for child in putAway { effectiveLast = max(effectiveLast, Self.liveLastActive(of: child, in: store)) }
        if let cached = ([session] + putAway).compactMap({ inputs.lastActiveBySessionId[$0.id] }).max() {
            effectiveLast = max(effectiveLast, cached)
        }
        let mentionKeys = attentionKeys(for: session, in: currentTabs)
        if let mentionTime = PendingQuestionStore.shared.latestMentionAtUnobserved(anyOf: mentionKeys) {
            effectiveLast = max(effectiveLast, mentionTime)
        }
        if let createdAt = pending?.createdAt {
            effectiveLast = max(effectiveLast, Date(timeIntervalSince1970: createdAt / 1000))
        }
        let timeLabel = RelativeTimeText.string(for: effectiveLast, relativeTo: now)

        let ownRunning = store.isRunning(session, observed: false)
        let runningPutAway = putAway.first(where: { store.isRunning($0, observed: false) })
        let isRunning = ownRunning || runningPutAway != nil
        let pulseIcon: String = {
            guard isRunning else { return "" }
            if !machineIcon.isEmpty { return machineIcon }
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
        let groupFlag = isGroupChat(session)
        let isTeamShared = !inputs.model.teamSharedKeys.isEmpty && session.matchKeys.contains(where: inputs.model.teamSharedKeys.contains)
        let activeToolIcon = activeTool.map { ToolIconMap.symbol(for: $0.toolNameForIcon) } ?? ""
        let activeToolMaterial = activeTool.map { ToolIconMap.material(for: $0.toolNameForIcon) } ?? ""
        let activeToolKey = activeTool?.toolIconKey ?? ""
        let activeSimulator = session.activeSimulator ?? putAway.lazy.compactMap(\.activeSimulator).first

        let isOpening = inputs.model.openingUnifiedSessionId == session.id
        let isArchiving = inputs.model.archivingUnifiedSessionId == session.id
        let isDeleting = inputs.model.deletingUnifiedSessionId == session.id || inputs.model.leavingUnifiedSessionId == session.id
        let isSelected = selectedSessionIds.contains(session.id)
        let isActive: Bool = {
            guard let activeId = inputs.selectedSessionId else { return false }
            return session.ripulSession?.id == activeId || session.id == activeId
        }()

        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let searchArchived = isSearching && (inputs.remoteSearch?.archivedIds.contains(session.id) == true)
        let searchSnippet: String = {
            guard isSearching, let rs = inputs.remoteSearch else { return "" }
            return rs.snippetsById[session.id] ?? ""
        }()

        let parentTitle = families.above[session.id]?.title ?? ""
        let hasPlacement = Self.placement(of: session, in: inputs.model.sessionPlacements) != nil
        let starterTitle = session.startedBy?.title ?? ""
        let canPutBack = parentTitle.isEmpty && hasPlacement && !starterTitle.isEmpty
        let team = teamLookup?.sharing(for: session)
        let canToggleTeamShare = inputs.cloudFeatures && !session.isSharedGuest && (team?.canChange == true)
        let canMakePrivate = canToggleTeamShare && (team?.shared == true)
        let canShareWithTeam = canToggleTeamShare && (team?.shared == false)
        let teamName = team?.teamName ?? ""

        let moveTargets: [RemoteMachine] = (!inputs.cloudFeatures || session.provider != "claude-cli" || onlineMachines.isEmpty) ? [] : onlineMachines.filter { m in
            session.machineId.map { $0 != m.machineId } ?? (m.displayName != session.machineName)
        }
        let moveTargetIds = moveTargets.map(\.machineId)
        let hostAction = inputs.rowMenuAction?(session)
        let hostActionTitle = hostAction?.title ?? ""

        let dragPayload: String = {
            guard inputs.cloudFeatures && !session.isSharedGuest else { return "" }
            if selectedSessionIds.contains(session.id), let multi = multiSelectedDragPayload {
                return multi
            }
            return SessionFamilies.dragPayload(for: session)
        }()
        let canAcceptDrop = inputs.cloudFeatures && !session.isSharedGuest
        let canOpenWindow = inputs.supportsMultipleWindows && inputs.hasOpenWindow

        let sig = RowSignature(
            id: session.id,
            title: session.title,
            groupSlice: sliceStr,
            joinsNext: joinsNext,
            startedChats: startedChats,
            startedChatsClosed: startedChatsClosed,
            startedChatsNeedLooking: startedChatsNeedLooking,
            familyDepth: familyDepth,
            badgeIcon: badgeIcon,
            badgeTone: badgeTone,
            isUnread: isUnread,
            isPinned: isPinned,
            leadingIcon: leadingIcon,
            leadingGlyph: leadingGlyph,
            leadingColor: leadingColor,
            trailingPill: trailingPill,
            trailingPillTone: trailingPillTone,
            lozengeText: lozengeText,
            lozengeIcon: lozengeIcon,
            lozengeDetail: lozengeDetail,
            resolvedName: resolvedName,
            machineIcon: machineIcon,
            projectName: projectShown,
            gitBranch: branchShown,
            starterTitle: starterShown,
            tags: userTagStrings,
            timeLabel: timeLabel,
            pulseIcon: pulseIcon,
            pulseColor: pulseColorHex,
            mentionCount: mentionCount,
            activeToolIcon: activeToolIcon,
            activeToolMaterial: activeToolMaterial,
            activeToolKey: activeToolKey,
            activeSimulator: activeSimulator,
            isGroupChat: groupFlag,
            isTeamShared: isTeamShared,
            isOpening: isOpening,
            isArchiving: isArchiving,
            isDeleting: isDeleting,
            isSelected: isSelected,
            isActive: isActive,
            searchArchived: searchArchived,
            searchSnippet: searchSnippet,
            parentTitle: parentTitle,
            canPutBack: canPutBack,
            canMakePrivate: canMakePrivate,
            canShareWithTeam: canShareWithTeam,
            teamName: teamName,
            moveTargetIds: moveTargetIds,
            thinkingMode: inputs.bridge.navigationStore.showThinkingMode,
            hostActionTitle: hostActionTitle,
            dragPayload: dragPayload,
            canAcceptDrop: canAcceptDrop,
            canOpenWindow: canOpenWindow
        )

        if let cached = rowCache[session.id], cached.sig == sig {
            return cached.json
        }

        // Build fresh JSON only when signature actually changed.
        var segments: [CmsJSON] = []
        if lozengeText.isEmpty && lozengeDetail.isEmpty {
            if !starterShown.isEmpty {
                segments.append(.object([
                    "icon": .string("arrow.turn.down.right"),
                    "material": .string("subdirectory_arrow_right"),
                    "text": .string(starterShown),
                    "color": .string("mutedText"),
                    "priority": .number(0.5),
                ]))
            }
            let hasStarter = !segments.isEmpty
            if !machineIcon.isEmpty {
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
            if hasStarter && machineIcon.isEmpty {
                nameObj["separatorBefore"] = .bool(true)
            }
            segments.append(.object(nameObj))

            if !projectShown.isEmpty && !hasStarter {
                segments.append(.object([
                    "text": .string(projectShown),
                    "color": .string("mutedText"),
                    "separatorBefore": .bool(true),
                ]))
            }
            if !branchShown.isEmpty {
                segments.append(.object([
                    "icon": .string("arrow.triangle.branch"),
                    "material": .string("account_tree"),
                    "text": .string(branchShown),
                    "color": .string("mutedText"),
                    "separatorBefore": .bool(true),
                ]))
            }
        }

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
        if mentionCount == 0 && groupFlag {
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

        let moveTargetsJSON: CmsJSON = .array(moveTargets.map { target in
            .object([
                "value": .string(target.machineId),
                "label": .string(target.displayName),
                "icon": .string("desktopcomputer"),
            ])
        })

        let busyLabel = isArchiving ? "Archiving" : isDeleting ? "Removing" : ""
        let busyTone = isArchiving ? "warning" : isDeleting ? "error" : ""
        let countPill = (startedChatsClosed && startedChats > 0) ? "+\(startedChats)" : ""
        let countPillTone = startedChatsNeedLooking ? "accent" : "muted"
        let swipeKind = session.isSharedGuest ? "guest" : (inputs.cloudFeatures ? "cloud" : "none")

        let dict: [String: CmsJSON] = [
            "id": .string(session.id),
            "machineId": .string(session.machineId ?? ""),
            "rowKind": .string("item"),
            "swipeKind": .string(swipeKind),
            "groupSlice": .string(sliceStr),
            "joinsNext": .string(joinsNext ? "true" : "false"),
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
            "titleTone": .string(""),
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
            "tags": .array(userTagStrings.map { .string($0) }),
            "subtitleBadge": .string(searchArchived ? "Archived" : ""),
            "subtitleBadgeTone": .string("mutedText"),
            "subtitleSnippet": .string(searchSnippet),
            "trailing": .string(timeLabel),
            "trailingAction": .string(""),
            "trailingActionTone": .string(""),
            "isOpening": .string(isOpening ? "true" : "false"),
            "busyLabel": .string(busyLabel),
            "busyTone": .string(busyTone),
            "pulseIcon": .string(pulseIcon),
            "pulseMaterial": .string(pulseIcon.isEmpty ? "" : "computer"),
            "pulseColor": .string(pulseColorHex),
            "pulseLabel": .string(ownRunning ? "Running" : "1 chat under it running"),
            "mentionCount": .number(Double(mentionCount)),
            "trailingIcons": .array(trailingIcons),
            "isSelected": .string(isSelected ? "true" : "false"),
            "canSelect": .string("true"),
            "isActive": .string(isActive ? "true" : "false"),
            "dragPayload": .string(dragPayload),
            "canAcceptDrop": .string(canAcceptDrop ? "true" : "false"),
            "canOpenWindow": .string(canOpenWindow ? "true" : "false"),
            "hasQuestion": .string(pending != nil ? "true" : "false"),
            "isPinned": .string(isPinned ? "true" : "false"),
            "canMarkRead": .string(isUnread ? "true" : "false"),
            "canMarkUnread": .string(!isUnread ? "true" : "false"),
            "canPin": .string(!isPinned ? "true" : "false"),
            "canUnpin": .string(isPinned ? "true" : "false"),
            "canSetIcon": .string("true"),
            "isGuest": .string(session.isSharedGuest ? "true" : "false"),
            "isInvite": .string("false"),
            "canArchive": .string((!session.isSharedGuest && inputs.cloudFeatures) ? "true" : "false"),
            "canRename": .string(session.ripulSession != nil ? "true" : "false"),
            "canEditTags": .string(inputs.cloudFeatures ? "true" : "false"),
            "canMoveTo": .string((inputs.cloudFeatures && !session.isSharedGuest) ? "true" : "false"),
            "canTakeOut": .string((inputs.cloudFeatures && !session.isSharedGuest && !parentTitle.isEmpty) ? "true" : "false"),
            "parentTitle": .string(parentTitle),
            "canPutBack": .string((inputs.cloudFeatures && !session.isSharedGuest && canPutBack) ? "true" : "false"),
            "starterTitle": .string(starterTitle),
            "canMakePrivate": .string(canMakePrivate ? "true" : "false"),
            "canShareWithTeam": .string(canShareWithTeam ? "true" : "false"),
            "teamName": .string(teamName),
            "moveTargets": moveTargetsJSON,
            "hasHostAction": .string(hostAction != nil ? "true" : "false"),
            "hostActionTitle": .string(hostActionTitle),
            "hostActionIcon": .string(hostAction?.systemImage ?? ""),
            "thinkingModes": thinkingOptionsJSON,
            "canRemoveFromRipul": .string((inputs.cloudFeatures && !session.isSharedGuest) ? "true" : "false"),
            "canMakeCold": .string({
                #if DEBUG
                return !session.isSharedGuest ? "true" : "false"
                #else
                return "false"
                #endif
            }()),
        ]
        rowCache[session.id] = (sig, dict)
        return dict
    }

    private func inviteRowJSON(invite: RipulShareInvite, session: UnifiedSession, currentTabs: [ChatSession]) -> [String: CmsJSON] {
        let waiting = attention(for: session, in: currentTabs)
        let joined = invite.accepted == true
        let isJoining = joiningInviteToken == invite.token
        return [
            "id": .string(session.id),
            "rowKind": .string("item"),
            "swipeKind": .string(joined ? "inviteJoined" : "invitePending"),
            "groupSlice": .string(""),
            "joinsNext": .string("false"),
            "hasChildren": .string("false"),
            "childrenExpanded": .string("false"),
            "icon": .string(waiting?.isMention == true ? "at.circle.fill" : "envelope.badge"),
            "material": .string("mail"),
            "glyph": .string(""),
            "color": .string("primary"),
            "title": .string(invite.displayLabel),
            "titleTone": .string(""),
            "isUnread": .string((waiting != nil || !joined) ? "true" : "false"),
            "segments": .array([
                .object(["text": .string("\(joined ? "Shared" : "Invited") by \(invite.inviterName ?? "someone")"), "color": .string("mutedText")]),
            ]),
            "trailing": .string(""),
            "trailingAction": .string(joined ? "Open" : "Join"),
            "trailingActionTone": .string("primary"),
            "isOpening": .string(isJoining ? "true" : "false"),
            "isSelected": .string("false"),
            "canSelect": .string("false"),
            "isActive": .string("false"),
            "dragPayload": .string(""),
            "canAcceptDrop": .string("false"),
            "isInvite": .string("true"),
            "inviteOpenLabel": .string(joined ? "Open" : "Join"),
            "inviteDismissLabel": .string(joined ? "Remove Invitation" : "Decline"),
        ]
    }

    private static func foldRowJSON(row: UnifiedSession, fold: SessionFamilies.Fold, slice: GlassRowGroupSlice?) -> [String: CmsJSON] {
        [
            "id": .string(row.id),
            "rowKind": .string("fold"),
            "swipeKind": .string("none"),
            "groupSlice": .string(sliceString(slice)),
            "joinsNext": .string("false"),
            "parentId": .string(fold.parentId),
            "foldIcon": .string(fold.isOpen ? "chevron.up" : "ellipsis"),
            "foldMaterial": .string(fold.isOpen ? "expand_less" : "more_horiz"),
            "foldLabel": .string(fold.isOpen ? "Show fewer" : "\(fold.count) more"),
            "foldA11y": .string(fold.isOpen ? "Show fewer chats under it" : "Show \(fold.count) more chats under it"),
            "canAcceptDrop": .string("true"),
            "canSelect": .string("false"),
        ]
    }

    private static func searchMessagesFooterJSON(trimmedSearch: String, isSearching: Bool, nothingMatched: Bool) -> [String: CmsJSON] {
        [
            "id": .string(searchMessagesRowId),
            "rowKind": .string("footer"),
            "swipeKind": .string("none"),
            "icon": .string("text.magnifyingglass"),
            "color": .string("primary"),
            "title": .string("Search inside messages"),
            "titleTone": .string("primary"),
            "subtitle": .string(nothingMatched ? (isSearching ? "Searching titles across all Macs…" : "No title matches for \"\(trimmedSearch)\".") : ""),
            "subtitleSnippet": .string(""),
            "autoLoadOlder": .string("false"),
            "canSelect": .string("false"),
            "canAcceptDrop": .string("false"),
        ]
    }

    private static func olderChatsFooterJSON(
        older: OlderChatsRow,
        searchText: String,
        isSearching: Bool,
        remoteSearching: Bool,
        nothingMatched: Bool,
        listedCount: Int
    ) -> [String: CmsJSON] {
        let isEnd = older.state == .end
        let isLoading = older.state == .loading
        let title = isEnd ? "No older chats" : (isSearching ? "Look in older chats" : "Older chats")
        let subtitle = nothingMatched
            ? (remoteSearching ? "Searching across all Macs…" : "No matches for \"\(searchText)\" in the chats loaded.")
            : ""
        let note = (!isEnd ? older.note : nil) ?? ""
        let shouldAutoLoad = older.state == .more && !isSearching && older.note == nil && listedCount >= 15
        return [
            "id": .string(olderChatsRowId),
            "rowKind": .string("footer"),
            "swipeKind": .string("none"),
            "icon": .string(isEnd ? "checkmark.circle" : "clock.arrow.circlepath"),
            "color": .string((isEnd || isLoading) ? "mutedText" : "primary"),
            "title": .string(title),
            "titleTone": .string((isEnd || isLoading) ? "mutedText" : "primary"),
            "isOpening": .string("false"),
            "subtitle": .string(subtitle),
            "subtitleSnippet": .string(note),
            "subtitleBadgeTone": .string("warning"),
            "autoLoadOlder": .string(shouldAutoLoad ? "true" : "false"),
            "canSelect": .string("false"),
            "canAcceptDrop": .string("false"),
        ]
    }

    private static func tagTabRows(topTags: [String]) -> [[String: CmsJSON]] {
        guard !topTags.isEmpty else { return [] }
        var rows: [[String: CmsJSON]] = [["value": .string(""), "label": .string(SessionQuickTagFilters.allTabTitle)]]
        for tag in topTags {
            rows.append(["value": .string(tag), "label": .string(SessionQuickTagFilters.label(for: tag))])
        }
        return rows
    }

    // MARK: - Helpers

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

    private static func liveLastActive(of session: UnifiedSession, in store: SessionListStore) -> Date {
        var best = session.lastUsed
        if let ripul = session.ripulSession {
            if let t = store.lastActiveTimeByChatId[ripul.id] { best = max(best, t) }
            if let t = store.lastActiveTimeByChatId[ripul.sourceChatId] { best = max(best, t) }
        }
        for key in session.matchKeys {
            if let t = store.lastActiveTimeByChatId[key] { best = max(best, t) }
        }
        return best
    }

    private func sortBucket(
        for session: UnifiedSession,
        store: SessionListStore,
        tabs: [ChatSession],
        lastActiveById: [String: Date]
    ) -> Int {
        var best = Self.liveLastActive(of: session, in: store)
        if let t = lastActiveById[session.id] { best = max(best, t) }
        if let t = PendingQuestionStore.shared.latestMentionAt(
            for: session,
            extraHosts: hostIndex.hosts(forSession: session, in: tabs)
        ) {
            best = max(best, t)
        }
        return Int(best.timeIntervalSince1970 / 30)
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

    private func attention(for session: UnifiedSession, in currentTabs: [ChatSession]) -> PendingAgentQuestion? {
        PendingQuestionStore.shared.first(
            for: session,
            extraHosts: hostIndex.hosts(forSession: session, in: currentTabs),
            observed: false
        )
    }

    private func coalescedToolActivity(forChatKey key: String, in store: SessionListStore) -> AgentActivityEvent? {
        toolCoalescer.resolve(for: key, raw: store.latestToolActivityForList(for: key, observed: false))
    }

    private func liveToolActivity(of session: UnifiedSession, in store: SessionListStore) -> AgentActivityEvent? {
        guard let ripul = session.ripulSession else { return nil }
        if let byTab = store.latestToolActivityForList(for: ripul.id, observed: false) {
            return toolCoalescer.resolve(for: ripul.id, raw: byTab)
        }
        if !ripul.sourceChatId.isEmpty,
           ripul.sourceChatId != ripul.id,
           let bySource = store.latestToolActivityForList(for: ripul.sourceChatId, observed: false) {
            _ = toolCoalescer.resolve(for: ripul.id, raw: nil)
            return toolCoalescer.resolve(for: ripul.sourceChatId, raw: bySource)
        }
        _ = toolCoalescer.resolve(for: ripul.id, raw: nil)
        if !ripul.sourceChatId.isEmpty, ripul.sourceChatId != ripul.id {
            _ = toolCoalescer.resolve(for: ripul.sourceChatId, raw: nil)
        }
        return nil
    }

    #if DEBUG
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
}
