import Combine
import Foundation
import Observation
import SwiftUI
import RipulCmsCore
#if os(iOS)
import UIKit
#endif

/// Compact snapshot of room-topic state observed by `RipulAgentScreen` for its
/// title bar, back navigation, and overflow menu. Kept small and `Equatable` so
/// background refreshes only touch `RipulAgentScreen` when bar-visible state changes.
public struct RoomTopicBarSnapshot: Equatable {
    public var roomId: String? = nil
    public var mode: RoomTopicsController.ViewMode = .feed
    public var openCount: Int = 0
    public var closedCount: Int = 0
    public var activeTopicId: String? = nil
    public var activeTopicTitle: String? = nil
    public var activeTopicSummary: String? = nil
    public var activeTopicAgentTitle: String? = nil
    public var activeTopicStatus: String = "open"
    public var activeTopicForked: Bool = false
    public var activeTopicCanFork: Bool = false

    public init(
        roomId: String? = nil,
        mode: RoomTopicsController.ViewMode = .feed,
        openCount: Int = 0,
        closedCount: Int = 0,
        activeTopicId: String? = nil,
        activeTopicTitle: String? = nil,
        activeTopicSummary: String? = nil,
        activeTopicAgentTitle: String? = nil,
        activeTopicStatus: String = "open",
        activeTopicForked: Bool = false,
        activeTopicCanFork: Bool = false
    ) {
        self.roomId = roomId
        self.mode = mode
        self.openCount = openCount
        self.closedCount = closedCount
        self.activeTopicId = activeTopicId
        self.activeTopicTitle = activeTopicTitle
        self.activeTopicSummary = activeTopicSummary
        self.activeTopicAgentTitle = activeTopicAgentTitle
        self.activeTopicStatus = activeTopicStatus
        self.activeTopicForked = activeTopicForked
        self.activeTopicCanFork = activeTopicCanFork
    }

    public var isRoom: Bool { roomId != nil }
    public var hasActiveTopic: Bool { activeTopicId != nil }

    public var revisionKey: String {
        [
            roomId ?? "",
            mode.rawValue,
            String(openCount),
            String(closedCount),
            activeTopicId ?? "",
            activeTopicTitle ?? "",
            activeTopicSummary ?? "",
            activeTopicAgentTitle ?? "",
            activeTopicStatus,
            activeTopicForked ? "F" : "",
            activeTopicCanFork ? "C" : ""
        ].joined(separator: ":")
    }
}

/// Leaf-isolated controller for a room's self-organising Topics (`conversation_threads`
/// with `anchorKind == "topic"` on `chatId = room_…`), shared across the room's
/// Topics list, the title bar's Topic navigator, and the pushed topic screen.
/// Never publishes on `AgentBridge` so live topic refreshes never re-render
/// `AgentView` or `NativeChatView`.
@MainActor
public final class RoomTopicsController: ObservableObject {
    public enum ViewMode: String, Hashable {
        case topics
        case feed
    }

    @Published public private(set) var allTopics: [QuestionThreadRecord] = []
    @Published public private(set) var loaded = false
    @Published public var userPickedMode: ViewMode? = nil {
        didSet { publishBarSnapshot() }
    }
    @Published public var showClosed = false
    /// Currently pushed topic in `RipulAgentScreen` (`nil` when viewing the room).
    @Published public private(set) var activeTopic: QuestionThreadOpenRequest? = nil
    /// Live loaded record for the currently pushed topic (syncs title/status/fork to the bar).
    @Published public private(set) var activeTopicRecord: QuestionThreadRecord? = nil
    /// Presents `NewRoomTopicSheet` from either the title-bar navigator or the room.
    @Published public var showingNewTopicSheet = false
    /// Published only when a bar-visible property changes.
    @Published public private(set) var barSnapshot = RoomTopicBarSnapshot()

    /// True while `RoomTopicsNavigationOverlay` is mounted inside `RipulAgentScreen`
    /// and able to handle native push navigation for room topics.
    public var isPushNavigationAttached = false
    /// True while `RoomTopicSlideHost` owns the staged GPU slide-in and calls
    /// `commitTopicBarTransition()` on the exact frame the slide begins.
    public var isSlideHostAttached = false
    /// Tracks whether the most recent topic transition was a pop so `GlassTopBar`
    /// mirrors `chatOpenAnimation` on push and `chatSlideSpring` on pop.
    public private(set) var lastTopicTransitionWasPop = false
    /// True from the moment a topic push starts until its GPU slide-in settles.
    /// `QuestionThreadView` defers speech/stream setup and late network applies
    /// while true so zero main-thread layout lands mid-slide.
    public private(set) var isTopicSlidingIn = false

    /// Action hooks wired by the active pushed `QuestionThreadView` so the
    /// `GlassTopBar` overflow menu can resolve/reopen or fork the topic.
    public var onToggleActiveTopicStatus: (() -> Void)? = nil
    public var onRequestForkActiveTopic: (() -> Void)? = nil

    public struct CachedTopicEntry {
        public let response: QuestionThreadResponse
        public let fetchedAt: TimeInterval
    }

    public private(set) var currentRoomChatId: String?
    private var tokenProvider: (() -> String?)?
    private var fetchTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var pendingOpenTask: Task<Void, Never>?
    private var pendingOpenTopicId: String?
    private var postPopRefreshTask: Task<Void, Never>?
    private var slideSafetyTask: Task<Void, Never>?
    private var slideSettleContinuations: [CheckedContinuation<Void, Never>] = []
    private var cachedResponses: [String: CachedTopicEntry] = [:]
    private var cachedOrder: [String] = []
    private static let maxCachedTopics = 20
    /// Grace window for cold (uncached) topic prefetch before sliding in so
    /// fast Wi-Fi/5G fetches (~120–160ms) slide in already populated at 120fps.
    private static let coldPrefetchGraceMs: UInt64 = 180

    public init() {}

    public var openTopics: [QuestionThreadRecord] {
        QuestionThreadRules.roomTopics(from: allTopics, includeClosed: false)
    }

    public var visibleTopics: [QuestionThreadRecord] {
        QuestionThreadRules.roomTopics(from: allTopics, includeClosed: showClosed)
    }

    public var closedCount: Int {
        max(0, allTopics.count - openTopics.count)
    }

    public var hasAnyTopics: Bool {
        !allTopics.isEmpty
    }

    /// Option 1: default to Topics-first whenever the room has open topics, unless
    /// the person explicitly switched to All feed for this room.
    public var effectiveMode: ViewMode {
        userPickedMode ?? (openTopics.isEmpty ? .feed : .topics)
    }

    public func setRoom(_ roomChatId: String?, tokenProvider: (() -> String?)?) {
        self.tokenProvider = tokenProvider
        let normalized = (roomChatId?.hasPrefix("room_") == true) ? roomChatId : nil
        guard normalized != currentRoomChatId else { return }
        currentRoomChatId = normalized
        fetchTask?.cancel()
        fetchTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        pendingOpenTask?.cancel()
        pendingOpenTask = nil
        pendingOpenTopicId = nil
        postPopRefreshTask?.cancel()
        postPopRefreshTask = nil
        allTopics = []
        loaded = false
        userPickedMode = nil
        showClosed = false
        activeTopic = nil
        activeTopicRecord = nil
        lastTopicTransitionWasPop = false
        onToggleActiveTopicStatus = nil
        onRequestForkActiveTopic = nil
        cachedResponses.removeAll()
        cachedOrder.removeAll()
        finishTopicSlideIn()
        publishBarSnapshot()
        guard let normalized else { return }
        refreshNow(roomChatId: normalized, retryIfNoToken: true)
    }

    public func cachedEntry(for threadId: String?) -> CachedTopicEntry? {
        guard let threadId, !threadId.isEmpty else { return nil }
        return cachedResponses[threadId]
    }

    public func cacheResponse(_ response: QuestionThreadResponse) {
        let id = response.thread.id
        guard !id.isEmpty else { return }
        cachedResponses[id] = CachedTopicEntry(
            response: response,
            fetchedAt: ProcessInfo.processInfo.systemUptime
        )
        cachedOrder.removeAll { $0 == id }
        cachedOrder.append(id)
        if cachedOrder.count > Self.maxCachedTopics {
            let evicted = cachedOrder.removeFirst()
            cachedResponses.removeValue(forKey: evicted)
        }
    }

    public func invalidateCachedResponse(for threadId: String?) {
        guard let threadId, !threadId.isEmpty else { return }
        cachedResponses.removeValue(forKey: threadId)
        cachedOrder.removeAll { $0 == threadId }
    }

    /// Suspends while a room topic push animation is in flight so heavy work
    /// (Markdown/list apply, speech provider init, WebSocket stream subscribe)
    /// runs cleanly the instant the slide lands rather than mid-flight.
    public func waitForSlideSettle() async {
        guard isTopicSlidingIn else { return }
        await withCheckedContinuation { cont in
            if !isTopicSlidingIn {
                cont.resume()
            } else {
                slideSettleContinuations.append(cont)
            }
        }
    }

    public func beginTopicSlideIn() {
        isTopicSlidingIn = true
        slideSafetyTask?.cancel()
        slideSafetyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1000))
            guard !Task.isCancelled else { return }
            self?.finishTopicSlideIn()
        }
    }

    public func commitTopicBarTransition() {
        publishBarSnapshot()
    }

    public func finishTopicSlideIn() {
        slideSafetyTask?.cancel()
        slideSafetyTask = nil
        isTopicSlidingIn = false
        guard !slideSettleContinuations.isEmpty else { return }
        let pending = slideSettleContinuations
        slideSettleContinuations.removeAll()
        for cont in pending {
            cont.resume()
        }
    }

    /// UI entry point for opening a room topic from the list or Topics popover.
    /// For cached topics (or when already viewing another topic), pushes
    /// immediately; for an uncached topic, gives the off-main fetch a brief
    /// grace window so the topic slides in already populated with zero mid-slide
    /// layout or pop-in.
    public func pushTopicSmoothly(_ record: QuestionThreadRecord) {
        if pendingOpenTask != nil, pendingOpenTopicId == record.id {
            return
        }
        pendingOpenTask?.cancel()
        pendingOpenTask = nil
        pendingOpenTopicId = nil
        guard activeTopic == nil,
              isSlideHostAttached,
              cachedEntry(for: record.id) == nil,
              let token = resolveToken() else {
            pushTopic(record)
            return
        }
        let roomId = currentRoomChatId
        let topicId = record.id
        pendingOpenTopicId = topicId
        pendingOpenTask = Task { [weak self] in
            let fetchTask = Task {
                try? await QuestionThreadAPI.shared.fetch(threadId: topicId, token: token)
            }
            let prefetched: QuestionThreadResponse? = await withTaskGroup(of: QuestionThreadResponse?.self) { group in
                group.addTask { await fetchTask.value }
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(Self.coldPrefetchGraceMs))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard let self, !Task.isCancelled, self.currentRoomChatId == roomId else { return }
            self.pendingOpenTask = nil
            self.pendingOpenTopicId = nil
            if let prefetched {
                self.cacheResponse(prefetched)
                self.pushTopic(prefetched.thread)
            } else {
                // Keep caching the in-flight response in the background for next visit.
                Task { [weak self] in
                    if let late = await fetchTask.value, let self, self.currentRoomChatId == roomId {
                        self.cacheResponse(late)
                    }
                }
                self.pushTopic(record)
            }
        }
    }

    public func pushTopic(_ record: QuestionThreadRecord) {
        pendingOpenTask?.cancel()
        pendingOpenTask = nil
        pendingOpenTopicId = nil
        postPopRefreshTask?.cancel()
        postPopRefreshTask = nil
        let wasInTopic = activeTopic != nil
        lastTopicTransitionWasPop = false
        let req = QuestionThreadOpenRequest(record: record)
        activeTopic = req
        activeTopicRecord = record
        if isSlideHostAttached && !wasInTopic {
            beginTopicSlideIn()
        } else {
            finishTopicSlideIn()
            publishBarSnapshot()
        }
    }

    /// Push-navigate into a room topic request if a navigation host is attached.
    /// Returns `true` when handled via push navigation, `false` if the caller
    /// should fall back to modal presentation.
    @discardableResult
    public func openTopic(_ request: QuestionThreadOpenRequest) -> Bool {
        guard isPushNavigationAttached, request.chatId.hasPrefix("room_") else {
            return false
        }
        pendingOpenTask?.cancel()
        pendingOpenTask = nil
        pendingOpenTopicId = nil
        postPopRefreshTask?.cancel()
        postPopRefreshTask = nil
        let wasInTopic = activeTopic != nil
        lastTopicTransitionWasPop = false
        activeTopic = request
        if let tid = request.threadId,
           let matched = allTopics.first(where: { $0.id == tid }) {
            activeTopicRecord = matched
        } else {
            activeTopicRecord = nil
        }
        if isSlideHostAttached && !wasInTopic {
            beginTopicSlideIn()
        } else {
            finishTopicSlideIn()
            publishBarSnapshot()
        }
        return true
    }

    public func popTopic() {
        pendingOpenTask?.cancel()
        pendingOpenTask = nil
        pendingOpenTopicId = nil
        guard activeTopic != nil || activeTopicRecord != nil else { return }
        lastTopicTransitionWasPop = true
        activeTopic = nil
        activeTopicRecord = nil
        onToggleActiveTopicStatus = nil
        onRequestForkActiveTopic = nil
        finishTopicSlideIn()
        publishBarSnapshot()
        schedulePostPopRefresh()
    }

    private func schedulePostPopRefresh() {
        postPopRefreshTask?.cancel()
        guard isSlideHostAttached else {
            refreshCurrent()
            return
        }
        // Let the slide-out spring settle before refreshing the room's topic list
        // so an API response never re-renders the list mid-animation.
        postPopRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(560))
            guard !Task.isCancelled else { return }
            ChatSlideProbe.afterSlide("roomTopics.popRefresh") { [weak self] in
                self?.refreshCurrent()
            }
        }
    }

    public func selectViewMode(_ mode: ViewMode) {
        userPickedMode = mode
        if activeTopic != nil {
            popTopic()
        } else {
            publishBarSnapshot()
        }
    }

    public func syncActiveTopicRecord(_ record: QuestionThreadRecord?) {
        guard let record else { return }
        let activeId = activeTopic?.threadId ?? activeTopicRecord?.id
        guard activeId == nil || activeId == record.id else { return }
        if activeTopicRecord != record {
            activeTopicRecord = record
        }
        if let idx = allTopics.firstIndex(where: { $0.id == record.id }) {
            if allTopics[idx] != record {
                var updated = allTopics
                updated[idx] = record
                allTopics = QuestionThreadRules.roomTopics(from: updated, includeClosed: true)
            }
        }
        publishBarSnapshot()
    }

    public func scheduleRefresh(for chatId: String?) {
        guard let currentRoomChatId, let chatId, !chatId.isEmpty else { return }
        guard chatId == currentRoomChatId else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.refreshNow(roomChatId: currentRoomChatId, retryIfNoToken: false)
        }
    }

    public func refreshCurrent() {
        guard let currentRoomChatId else { return }
        refreshNow(roomChatId: currentRoomChatId, retryIfNoToken: false)
    }

    public func createTopic(title: String, summary: String?) async -> Result<QuestionThreadRecord, Error> {
        guard let roomChatId = currentRoomChatId else {
            return .failure(NSError(domain: "RoomTopicsController", code: -1, userInfo: [NSLocalizedDescriptionKey: "No active room."]))
        }
        guard let token = resolveToken() else {
            return .failure(NSError(domain: "RoomTopicsController", code: -1, userInfo: [NSLocalizedDescriptionKey: "Sign in to Ripul to create a topic."]))
        }
        do {
            let res = try await QuestionThreadAPI.shared.createTopic(chatId: roomChatId, title: title, summary: summary, token: token)
            var merged = allTopics.filter { $0.id != res.thread.id }
            merged.append(res.thread)
            allTopics = QuestionThreadRules.roomTopics(from: merged, includeClosed: true)
            loaded = true
            publishBarSnapshot()
            refreshNow(roomChatId: roomChatId, retryIfNoToken: false)
            return .success(res.thread)
        } catch {
            return .failure(error)
        }
    }

    /// Update a topic's pinned state or open/resolved status from a list swipe or
    /// context action, refreshing the room's topic list once persisted.
    public func updateTopic(threadId: String, pinned: Bool? = nil, status: String? = nil) {
        guard let roomChatId = currentRoomChatId, let token = resolveToken() else { return }
        var payload: [String: Any] = [:]
        if let pinned { payload["pinned"] = pinned }
        if let status {
            payload["status"] = status
            if status == "closed",
               let existing = allTopics.first(where: { $0.id == threadId }),
               let summary = existing.summary, !summary.isEmpty {
                payload["postOutcomeToFeed"] = true
            }
        }
        guard !payload.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let res = try await QuestionThreadAPI.shared.updateTopic(threadId: threadId, payload: payload, token: token)
                guard self.currentRoomChatId == roomChatId else { return }
                var next = self.allTopics.filter { $0.id != res.thread.id }
                next.append(res.thread)
                self.allTopics = QuestionThreadRules.roomTopics(from: next, includeClosed: true)
                if self.activeTopic?.threadId == res.thread.id {
                    self.activeTopicRecord = res.thread
                }
                self.invalidateCachedResponse(for: threadId)
                self.publishBarSnapshot()
            } catch {
                self.refreshNow(roomChatId: roomChatId, retryIfNoToken: false)
            }
        }
    }

    /// Pull-to-refresh entry point awaited by the CMS `richList` surface.
    public func refreshCurrentAsync() async {
        guard let roomChatId = currentRoomChatId, let token = resolveToken() else { return }
        do {
            let fetched = try await QuestionThreadAPI.shared.listTopics(chatId: roomChatId, token: token)
            guard currentRoomChatId == roomChatId else { return }
            let sorted = QuestionThreadRules.roomTopics(from: fetched, includeClosed: true)
            if allTopics != sorted {
                allTopics = sorted
            }
            if let activeId = activeTopic?.threadId,
               let updated = sorted.first(where: { $0.id == activeId }),
               activeTopicRecord != updated {
                activeTopicRecord = updated
            }
            loaded = true
            publishBarSnapshot()
        } catch {
            loaded = true
        }
    }

    private func resolveToken() -> String? {
        if let provided = tokenProvider?(), !provided.isEmpty { return provided }
        if let shared = PendingQuestionStore.shared.historyToken(), !shared.isEmpty { return shared }
        return nil
    }

    private func publishBarSnapshot() {
        let open = openTopics.count
        let closed = max(0, allTopics.count - open)
        let activeId = activeTopicRecord?.id ?? activeTopic?.threadId ?? (activeTopic != nil ? activeTopic?.id : nil)
        let activeTitle = activeTopicRecord?.title ?? activeTopic?.title
        let next = RoomTopicBarSnapshot(
            roomId: currentRoomChatId,
            mode: effectiveMode,
            openCount: open,
            closedCount: closed,
            activeTopicId: activeId,
            activeTopicTitle: activeTitle,
            activeTopicSummary: activeTopicRecord?.summary,
            activeTopicAgentTitle: activeTopicRecord?.defaultAgentTitle,
            activeTopicStatus: activeTopicRecord?.status ?? "open",
            activeTopicForked: activeTopicRecord?.isForked ?? false,
            activeTopicCanFork: activeTopicRecord != nil
                && activeTopicRecord?.isForked == false
                && activeTopicRecord?.defaultAgentKey != nil
        )
        if barSnapshot != next {
            barSnapshot = next
        }
    }

    private func refreshNow(roomChatId: String, retryIfNoToken: Bool) {
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            var token = self?.resolveToken()
            if token == nil, retryIfNoToken {
                for delayMs in [800, 2000] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled else { return }
                    token = self?.resolveToken()
                    if token != nil { break }
                }
            }
            guard let token, !Task.isCancelled else {
                self?.loaded = true
                return
            }
            do {
                let fetched = try await QuestionThreadAPI.shared.listTopics(chatId: roomChatId, token: token)
                guard !Task.isCancelled, let self, self.currentRoomChatId == roomChatId else { return }
                let sorted = QuestionThreadRules.roomTopics(from: fetched, includeClosed: true)
                if self.allTopics != sorted {
                    self.allTopics = sorted
                }
                if let activeId = self.activeTopic?.threadId,
                   let updated = sorted.first(where: { $0.id == activeId }),
                   self.activeTopicRecord != updated {
                    self.activeTopicRecord = updated
                }
                self.loaded = true
                self.publishBarSnapshot()
            } catch {
                self?.loaded = true
            }
        }
    }

    deinit {
        fetchTask?.cancel()
        debounceTask?.cancel()
        pendingOpenTask?.cancel()
        postPopRefreshTask?.cancel()
        slideSafetyTask?.cancel()
    }
}

#if os(iOS)
/// Topics-first room surface mounted inside `AgentView` above `NativeChatHost`
/// and below the top bar and floating composer.
///
/// Switching between `Topics` and `All feed` lives in the room's title-bar
/// Topics button (`RoomTopicsBarPanel`), keeping the chat canvas completely
/// free of floating switcher chrome.
package struct RoomTopicsOverlayView: View {
    let bridge: AgentBridge
    let topInset: CGFloat
    let bottomInset: CGFloat
    var tokenProvider: (() -> String?)? = nil

    @ObservedObject private var controller: RoomTopicsController
    @ObservedObject private var cmsConfig = RipulFirstPartyCms.shared
    @State private var activeTab: String = ""
    @State private var searchQuery: String = ""
    @State private var resetToken: Int = 0
    @State private var cachedHostData: [String: [[String: CmsJSON]]] = [:]
    @State private var hostDataRevision: Int = 0

    package init(
        bridge: AgentBridge,
        topInset: CGFloat,
        bottomInset: CGFloat,
        tokenProvider: (() -> String?)? = nil
    ) {
        self.bridge = bridge
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.tokenProvider = tokenProvider
        self._controller = ObservedObject(wrappedValue: bridge.roomTopics)
    }

    private var rawChatId: String? { bridge.currentSourceChatId }
    private var resolvedRoomId: String? {
        guard let canonical = bridge.canonicalHostChatId(for: rawChatId), canonical.hasPrefix("room_") else {
            return nil
        }
        return canonical
    }

    /// Before the app is set up for its site, whoever the questions are read as.
    private var signIn: RipulCmsSignIn? {
        guard !cmsConfig.isConfigured else { return nil }
        let provided = tokenProvider
        return RipulCmsSignIn(getToken: { provided?() ?? PendingQuestionStore.shared.historyToken() })
    }

    private var hostInputs: RoomTopicsCmsHostDataBuilder.Inputs {
        RoomTopicsCmsHostDataBuilder.Inputs(
            topics: controller.allTopics,
            activeTab: activeTab,
            searchQuery: searchQuery,
            loaded: controller.loaded,
            resetToken: resetToken,
            nowMs: Date().timeIntervalSince1970 * 1000
        )
    }

    private var topicsSyncKey: TopicsSyncKey {
        TopicsSyncKey(
            topics: controller.allTopics,
            activeTab: activeTab,
            searchQuery: searchQuery,
            loaded: controller.loaded,
            resetToken: resetToken
        )
    }

    private struct TopicsSyncKey: Equatable {
        let topics: [QuestionThreadRecord]
        let activeTab: String
        let searchQuery: String
        let loaded: Bool
        let resetToken: Int
    }

    package var body: some View {
        ZStack(alignment: .top) {
            if resolvedRoomId != nil, controller.effectiveMode == .topics, controller.hasAnyTopics {
                topicsListSurface
            }
        }
        .onAppear {
            controller.setRoom(resolvedRoomId, tokenProvider: tokenProvider)
            rebuildHostData()
        }
        .task(id: resolvedRoomId) {
            activeTab = ""
            searchQuery = ""
            resetToken += 1
            controller.setRoom(resolvedRoomId, tokenProvider: tokenProvider)
            rebuildHostData()
        }
        .onChange(of: topicsSyncKey, initial: true) { _, _ in
            rebuildHostData()
        }
        .onChange(of: controller.showClosed) { _, showClosed in
            if showClosed, activeTab.isEmpty {
                activeTab = "all"
            } else if !showClosed, (activeTab == "resolved" || activeTab == "all") {
                activeTab = ""
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulThreadEvent)) { note in // perf-ok: fires only on live WebSocket/APNs thread events
            guard let event = note.object as? ThreadLivePushEvent else { return }
            controller.invalidateCachedResponse(for: event.threadId)
            if event.chatId == resolvedRoomId || event.chatId == rawChatId {
                controller.scheduleRefresh(for: resolvedRoomId)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulThreadWindowDidClose)) { note in // perf-ok: fires only when a thread modal dismisses
            // Push navigation already schedules a post-slide refresh in `popTopic()`.
            guard !controller.isSlideHostAttached else { return }
            let closedChatId = note.object as? String
            if closedChatId == nil || closedChatId == resolvedRoomId || closedChatId == rawChatId {
                controller.refreshCurrent()
            }
        }
    }

    private func rebuildHostData() {
        cachedHostData = RoomTopicsCmsHostDataBuilder.build(hostInputs)
        hostDataRevision += 1
    }

    private var topicsListSurface: some View {
        RipulCmsPage(
            pageSlug: "room_topics",
            signIn: signIn,
            edgeSwipeEnabled: false,
            authReady: true,
            hostData: cachedHostData.isEmpty ? RoomTopicsCmsHostDataBuilder.build(hostInputs) : cachedHostData,
            hostDataRevision: hostDataRevision,
            hostActionHandler: handleCmsAction,
            onHostRefresh: { await controller.refreshCurrentAsync() },
            showsDesignTools: false,
            scrollPerfPath: "room_topics",
            managesNavigationTitle: false,
            hidesTopEdgeEffect: true,
            ignoresTopSafeArea: false,
            bundledSnapshot: cmsConfig.bundledSnapshotData,
            enableOfflineSnapshotCache: true
        )
        .modifier(AdaptiveSessionRowDensity())
        .padding(.top, topInset)
        .padding(.bottom, max(bottomInset, 96))
        .background(Color.ripul(.canvas))
        .accessibilityIdentifier("RoomTopics.list")
    }

    private func handleCmsAction(_ name: String, _ params: [String: CmsJSON]) {
        switch name {
        case "topics.open":
            guard let id = params["id"]?.displayString, !id.isEmpty,
                  let topic = controller.allTopics.first(where: { $0.id == id }) else { return }
            openTopic(topic)

        case "topics.rowAction":
            guard let id = params["id"]?.displayString, !id.isEmpty,
                  let verb = params["verb"]?.displayString else { return }
            switch verb {
            case "pin":
                controller.updateTopic(threadId: id, pinned: true)
            case "unpin":
                controller.updateTopic(threadId: id, pinned: false)
            case "resolve":
                controller.updateTopic(threadId: id, status: "closed")
            case "reopen":
                controller.updateTopic(threadId: id, status: "open")
            default:
                break
            }

        case "topics.filterChanged":
            let nextTab = params["tab"]?.displayString ?? ""
            let nextQuery = params["q"]?.displayString ?? ""
            if activeTab != nextTab {
                activeTab = nextTab
                let wantsClosed = nextTab == "resolved" || nextTab == "all"
                if controller.showClosed != wantsClosed {
                    controller.showClosed = wantsClosed
                }
            }
            if searchQuery != nextQuery {
                searchQuery = nextQuery
            }

        case "topics.newTopic":
            controller.showingNewTopicSheet = true

        default:
            break
        }
    }

    private func openTopic(_ topic: QuestionThreadRecord) {
        if controller.isPushNavigationAttached {
            bridge.hostingWindow?.endEditing(true)
            controller.pushTopicSmoothly(topic)
        } else {
            QuestionThreadWindow.show(bridge: bridge, request: QuestionThreadOpenRequest(record: topic)) {
                controller.refreshCurrent()
            }
        }
    }
}

/// Topic navigation inside the native popover presented by the room title or Topics button.
package struct RoomTopicsBarPanel: View {
    @ObservedObject package var controller: RoomTopicsController
    package let onClose: () -> Void
    @State private var newTopicRoomId: String?

    private var openCount: Int { controller.openTopics.count }
    private var activeTopicId: String? { controller.activeTopicRecord?.id ?? controller.activeTopic?.threadId }
    private var viewingTopicsList: Bool { controller.activeTopic == nil && controller.effectiveMode == .topics }
    private var viewingFeed: Bool { controller.activeTopic == nil && controller.effectiveMode == .feed }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            modeRow
            topicsQuickJump
            controlsRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            controller.refreshCurrent()
        }
        .onDisappear {
            // Present from the room after UIKit finishes dismissing the picker.
            guard let newTopicRoomId else { return }
            Task { @MainActor [controller] in
                guard controller.currentRoomChatId == newTopicRoomId else { return }
                controller.showingNewTopicSheet = true
            }
        }
        .uiKitIdentifier("RoomTopicsBarPanel.root")
    }

    private var modeRow: some View {
        HStack(spacing: 6) {
            modeButton(
                icon: "bubble.left.and.text.bubble.right",
                label: openCount > 0 ? "Topics · \(openCount)" : "Topics",
                selected: viewingTopicsList,
                identifier: "RoomTopicsBarPanel.mode.topics"
            ) {
                controller.selectViewMode(.topics)
                onClose()
            }
            modeButton(
                icon: "text.alignleft",
                label: "All feed",
                selected: viewingFeed,
                identifier: "RoomTopicsBarPanel.mode.feed"
            ) {
                controller.selectViewMode(.feed)
                onClose()
            }
        }
    }

    private func modeButton(
        icon: String,
        label: String,
        selected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.ripulIcon(size: 11, weight: .semibold))
                    .ripulEvenIcon()
                Text(label)
                    .font(.ripul(.caption, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? .ripul(.accent) : .ripul(.text))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .contentShape(Capsule())
            .background(selected ? AnyShapeStyle(Color.ripul(.accent).opacity(0.16)) : AnyShapeStyle(.fill.tertiary), in: Capsule())
        }
        .buttonStyle(.plain)
        .uiKitIdentifier(identifier)
    }

    @ViewBuilder
    private var topicsQuickJump: some View {
        if controller.visibleTopics.isEmpty {
            Text(controller.loaded
                 ? "No topics yet — agents organise parallel messages automatically, or start one below."
                 : "Loading topics…")
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 2)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(controller.visibleTopics) { topic in
                        let isCurrent = activeTopicId == topic.id
                        Button {
                            onClose()
                            controller.pushTopicSmoothly(topic)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: topic.status == "closed"
                                      ? "checkmark.circle.fill"
                                      : (topic.pinned == true ? "pin.fill" : "bubble.left.and.text.bubble.right"))
                                    .font(.ripulIcon(size: 11, weight: .semibold))
                                    .foregroundStyle(topic.status == "closed"
                                                     ? .ripul(.success)
                                                     : (topic.pinned == true ? .ripul(.warning) : (isCurrent ? .ripul(.accent) : .ripul(.textSecondary))))
                                    .frame(width: 14, alignment: .center)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(topic.title)
                                        .font(.ripul(.caption, weight: .semibold))
                                        .foregroundStyle(isCurrent ? .ripul(.accent) : .ripul(.text))
                                        .lineLimit(1)
                                    if let summary = topic.summary, !summary.isEmpty {
                                        Text(summary)
                                            .font(.ripul(.caption2))
                                            .foregroundStyle(.ripul(.textSecondary))
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 4)

                                if topic.messageCount > 0 {
                                    Text("\(topic.messageCount)")
                                        .font(.ripul(.caption2, weight: .semibold))
                                        .foregroundStyle(.ripul(.textSecondary))
                                        .monospacedDigit()
                                }

                                Image(systemName: isCurrent ? "checkmark" : "chevron.right")
                                    .font(.ripulIcon(size: 10, weight: .semibold))
                                    .foregroundStyle(isCurrent ? .ripul(.accent) : .ripul(.textSecondary))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .background(
                                isCurrent ? AnyShapeStyle(Color.ripul(.accent).opacity(0.14)) : AnyShapeStyle(.fill.tertiary),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("RoomTopicsBarPanel.topic.\(topic.id)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .ripulHideScrollEdgeEffects()
            .frame(idealHeight: min(220, CGFloat(controller.visibleTopics.count) * 48), maxHeight: 220)
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 6) {
            Button {
                newTopicRoomId = controller.currentRoomChatId
                onClose()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .ripulEvenIcon()
                    Text("New topic")
                        .font(.ripul(.caption2, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.ripul(.text))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .contentShape(Capsule())
                .background(.fill.tertiary, in: Capsule())
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("RoomTopicsBarPanel.newTopic")

            if controller.closedCount > 0 {
                Button {
                    controller.showClosed.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.showClosed ? "eye.slash" : "checkmark.circle")
                            .font(.ripulIcon(size: 10, weight: .semibold))
                            .ripulEvenIcon()
                        Text(controller.showClosed ? "Hide resolved" : "Resolved (\(controller.closedCount))")
                            .font(.ripul(.caption2, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(controller.showClosed ? .ripul(.accent) : .ripul(.text))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 8)
                    .contentShape(Capsule())
                    .background(
                        controller.showClosed ? AnyShapeStyle(Color.ripul(.accent).opacity(0.14)) : AnyShapeStyle(.fill.tertiary),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .uiKitIdentifier("RoomTopicsBarPanel.toggleResolved")
            }

            Button {
                controller.refreshCurrent()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.ripulIcon(size: 11, weight: .semibold))
                    .ripulEvenLoneIcon(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.vertical, 7)
                    .padding(.horizontal, 10)
                    .contentShape(Capsule())
                    .background(.fill.tertiary, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh topics")
            .uiKitIdentifier("RoomTopicsBarPanel.refresh")
        }
    }

    package init(controller: RoomTopicsController, onClose: @escaping () -> Void) {
        self.controller = controller
        self.onClose = onClose
    }
}

/// The active topic's title presents details. Switching to the picker keeps
/// the same native popover anchored to the title for the entire interaction.
package struct RoomTopicInfoBarPanel: View {
    @ObservedObject package var controller: RoomTopicsController
    package let roomName: String
    package let onClose: () -> Void
    @State private var showingTopics = false
    @State private var forkAfterDismissal = false

    private var record: QuestionThreadRecord? { controller.activeTopicRecord }
    private var isClosed: Bool { (record?.status ?? "open") == "closed" }
    private var isForked: Bool { record?.isForked == true }
    private var canFork: Bool { record != nil && !isForked && record?.defaultAgentKey != nil }

    package var body: some View {
        if showingTopics {
            RoomTopicsBarPanel(controller: controller, onClose: onClose)
        } else {
            infoPanel
                .onDisappear {
                    if forkAfterDismissal { controller.onRequestForkActiveTopic?() }
                }
        }
    }

    private var infoPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let summary = record?.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                Text(summary)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.text))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                metaRow(icon: "bubble.left.and.bubble.right", text: roomName)
                if let agent = record?.defaultAgentTitle, !agent.isEmpty {
                    metaRow(icon: "sparkles", text: "\(agent) (switch to Group in composer)")
                } else {
                    metaRow(icon: "person.2", text: "Group topic · @mention an agent to ask")
                }
                if isForked {
                    metaRow(icon: "arrow.triangle.branch", text: "Forked · Isolated context", tint: .ripul(.warning))
                }
                if isClosed {
                    metaRow(icon: "checkmark.circle.fill", text: "Resolved", tint: .ripul(.success))
                }
                if let count = record?.messageCount, count > 0 {
                    metaRow(icon: "text.bubble", text: "\(count) \(count == 1 ? "message" : "messages")")
                }
            }

            HStack(spacing: 6) {
                actionCapsule(
                    icon: isClosed ? "arrow.uturn.backward.circle" : "checkmark.circle",
                    label: isClosed ? "Reopen" : "Resolve",
                    identifier: "RoomTopicInfoBarPanel.toggleStatus"
                ) {
                    onClose()
                    controller.onToggleActiveTopicStatus?()
                }
                if canFork {
                    actionCapsule(
                        icon: "arrow.triangle.branch",
                        label: "Fork",
                        identifier: "RoomTopicInfoBarPanel.fork"
                    ) {
                        forkAfterDismissal = true
                        onClose()
                    }
                }
                actionCapsule(
                    icon: "bubble.left.and.text.bubble.right",
                    label: "Topics",
                    identifier: "RoomTopicInfoBarPanel.switchTopics",
                    action: { showingTopics = true }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .uiKitIdentifier("RoomTopicInfoBarPanel.root")
    }

    private func metaRow(icon: String, text: String, tint: Color? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.ripulIcon(size: 10))
                .foregroundStyle(tint ?? .ripul(.textSecondary))
                .frame(width: 14, alignment: .center)
            Text(text)
                .font(.ripul(.caption2))
                .foregroundStyle(tint ?? .ripul(.textSecondary))
                .lineLimit(1)
        }
    }

    private func actionCapsule(
        icon: String,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.ripulIcon(size: 10, weight: .semibold))
                    .ripulEvenIcon()
                Text(label)
                    .font(.ripul(.caption2, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.ripul(.text))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .contentShape(Capsule())
            .background(.fill.tertiary, in: Capsule())
        }
        .buttonStyle(.plain)
        .uiKitIdentifier(identifier)
    }

    package init(controller: RoomTopicsController, roomName: String, onClose: @escaping () -> Void) {
        self.controller = controller
        self.roomName = roomName
        self.onClose = onClose
    }
}

/// Full-width native push navigation overlay for an open Room Topic inside
/// `RipulAgentScreen`.
///
/// Mirrors regular chat entry (`ChatPaneHost` + `chatOpenAnimation`):
/// - Hosts `QuestionThreadView` inside a dedicated child `UIHostingController`
///   and translates only its `CALayer` (`transform.translation.x`) on the render
///   server instead of moving 100+ SwiftUI/UIKit subview frames via `GeometryEffect`.
/// - Prebuilds offscreen for two frames while `ChatSlideProbe` holds `opensAtTail`
///   active, then starts the `timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.625)`
///   GPU slide in lockstep with `GlassTopBar`'s title morph.
/// - Drives left-edge interactive drag-back and pop settles with `chatSlideSpring`
///   (`response: 0.45, dampingFraction: 0.86`) directly on the layer, zero SwiftUI
///   re-renders during motion.
package struct RoomTopicsNavigationOverlay: View {
    let bridge: AgentBridge
    let topInset: CGFloat
    let containerWidth: CGFloat

    @ObservedObject private var controller: RoomTopicsController

    package init(bridge: AgentBridge, topInset: CGFloat, containerWidth: CGFloat) {
        self.bridge = bridge
        self.topInset = topInset
        self.containerWidth = containerWidth
        self._controller = ObservedObject(wrappedValue: bridge.roomTopics)
    }

    package var body: some View {
        RoomTopicSlideHost(
            activeTopic: controller.activeTopic,
            topInset: topInset,
            makeContent: { topic in
                let topicsController = controller
                let cached = topicsController.cachedEntry(for: topic.threadId)
                let record = cached?.response.thread
                    ?? topicsController.activeTopicRecord
                    ?? topic.threadId.flatMap { tid in topicsController.allTopics.first(where: { $0.id == tid }) }
                return AnyView(
                    QuestionThreadView(
                        bridge: bridge,
                        request: topic,
                        presentation: .pushed(topInset: topInset),
                        initialRecord: record,
                        initialMessages: cached?.response.messages,
                        initialOlderCount: cached?.response.olderCount,
                        initialFetchedAt: cached?.fetchedAt,
                        onResponseApplied: { [weak topicsController] response in
                            topicsController?.cacheResponse(response)
                        }
                    )
                    .id(topic.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.ripul(.canvas))
                    .ignoresSafeArea(.container, edges: .top)
                )
            },
            onWillStartSlideIn: {
                controller.commitTopicBarTransition()
            },
            onDidFinishSlideIn: {
                controller.finishTopicSlideIn()
            },
            onInteractiveDismissCommit: {
                bridge.hostingWindow?.endEditing(true)
                controller.popTopic()
            }
        )
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            controller.isPushNavigationAttached = true
            controller.isSlideHostAttached = true
        }
        .onDisappear {
            controller.isPushNavigationAttached = false
            controller.isSlideHostAttached = false
            controller.finishTopicSlideIn()
        }
        // The title bar and topic navigation are available even while the
        // web runtime is loading or the native chat scroller is disabled.
        .ripulSheet(isPresented: $controller.showingNewTopicSheet, size: .form) {
            NewRoomTopicSheet { title, summary in
                await controller.createTopic(title: title, summary: summary)
            } onCreated: { topic in
                controller.showingNewTopicSheet = false
                controller.userPickedMode = .topics
                controller.pushTopicSmoothly(topic)
            }
        }
    }
}

/// GPU-layer-translated push/pop host for room topics (same layer-transform
/// technique as `ChatPaneHost` in `WorkspaceColumns.swift`).
private struct RoomTopicSlideHost: UIViewControllerRepresentable {
    let activeTopic: QuestionThreadOpenRequest?
    let topInset: CGFloat
    let makeContent: (QuestionThreadOpenRequest) -> AnyView
    let onWillStartSlideIn: () -> Void
    let onDidFinishSlideIn: () -> Void
    let onInteractiveDismissCommit: () -> Void

    @MainActor
    final class Container: UIViewController, UIGestureRecognizerDelegate {
        private enum Phase: Equatable {
            case closed
            case prebuilding(topicId: String)
            case slidingIn(topicId: String)
            case open(topicId: String)
            case dragging(topicId: String)
            case slidingOut
        }

        private static let openDuration: CFTimeInterval = 0.625
        private static let scrimMaxOpacity: Float = 0.3
        private static let prebuildDelay: TimeInterval = 0.034
        private static let prebuildHoldKey = "roomTopic.prebuild"

        let host: UIHostingController<AnyView> = {
            let vc = UIHostingController(rootView: AnyView(EmptyView()))
            vc.sizingOptions = []
            return vc
        }()
        let scrimView = UIView()
        let slideDisplacement = SlideDisplacement()
        let chromeBridge = RoomTopicChromeBridge()

        var onWillStartSlideIn: (() -> Void)?
        var onDidFinishSlideIn: (() -> Void)?
        var onInteractiveDismissCommit: (() -> Void)?

        private var phase: Phase = .closed
        private var animationToken: UInt64 = 0
        private var prebuildWork: DispatchWorkItem?
        private var dragStartTx: CGFloat = 0
        private var lastRenderedKey: String?
        private var pendingRootView: AnyView?
        private var pendingRenderKey: String?
        nonisolated(unsafe) private var didBecomeActiveObserver: NSObjectProtocol?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.clipsToBounds = true
            view.isHidden = true
            view.isUserInteractionEnabled = false

            scrimView.backgroundColor = UIColor(Color.ripul(system: .black))
            scrimView.layer.opacity = 0
            scrimView.isUserInteractionEnabled = false
            let scrimTap = UITapGestureRecognizer(target: self, action: #selector(handleScrimTap))
            scrimView.addGestureRecognizer(scrimTap)
            view.addSubview(scrimView)

            host.view.backgroundColor = .clear
            host.view.autoresizingMask = []
            addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: self)

            let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgePan(_:)))
            edgePan.edges = .left
            edgePan.delegate = self
            view.addGestureRecognizer(edgePan)

            didBecomeActiveObserver = NotificationCenter.default.addObserver( // perf-ok: settles an interrupted left-edge swipe only when the app returns to foreground
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.settleAfterInterruption()
                }
            }
        }

        deinit {
            if let obs = didBecomeActiveObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let b = view.bounds
            scrimView.frame = b
            // Use bounds + center (never frame) so an active layer translation is preserved.
            host.view.bounds = CGRect(origin: .zero, size: b.size)
            host.view.center = CGPoint(x: b.midX, y: b.midY)
            if case .closed = phase {
                place(tx: max(1, b.width), scrimOpacity: 0)
            } else if case .prebuilding = phase {
                place(tx: max(1, b.width), scrimOpacity: 0)
            }
        }

        func sync(
            topic: QuestionThreadOpenRequest?,
            renderKey: String?,
            wrappedRootView: () -> AnyView,
            outerDisplacement: SlideDisplacement?
        ) {
            if slideDisplacement.outer !== outerDisplacement, outerDisplacement !== slideDisplacement {
                slideDisplacement.outer = outerDisplacement
            }

            guard let topic, let renderKey else {
                handleDismissRequest()
                return
            }

            switch phase {
            case .closed, .slidingOut:
                beginPrebuildAndSlideIn(topicId: topic.id, renderKey: renderKey, rootView: wrappedRootView())

            case .prebuilding(let currentId):
                if currentId != topic.id {
                    beginPrebuildAndSlideIn(topicId: topic.id, renderKey: renderKey, rootView: wrappedRootView())
                }

            case .slidingIn(let currentId):
                if currentId != topic.id {
                    // Switched topic mid-slide: swap root content and stay sliding into place.
                    phase = .slidingIn(topicId: topic.id)
                    lastRenderedKey = renderKey
                    pendingRootView = nil
                    pendingRenderKey = nil
                    host.rootView = wrappedRootView()
                    onWillStartSlideIn?()
                } else if lastRenderedKey != renderKey {
                    // Defer non-topic updates (e.g. topInset/bar redraw) until the slide lands
                    // so SwiftUI never re-diffs `QuestionThreadView` during the GPU slide.
                    pendingRootView = wrappedRootView()
                    pendingRenderKey = renderKey
                }

            case .dragging(let currentId):
                if currentId != topic.id {
                    pendingRootView = wrappedRootView()
                    pendingRenderKey = renderKey
                }

            case .open(let currentId):
                if currentId != topic.id {
                    phase = .open(topicId: topic.id)
                    lastRenderedKey = renderKey
                    pendingRootView = nil
                    pendingRenderKey = nil
                    host.rootView = wrappedRootView()
                    onWillStartSlideIn?()
                    onDidFinishSlideIn?()
                } else if lastRenderedKey != renderKey {
                    lastRenderedKey = renderKey
                    host.rootView = wrappedRootView()
                }
            }
        }

        private func beginPrebuildAndSlideIn(topicId: String, renderKey: String, rootView: AnyView) {
            prebuildWork?.cancel()
            prebuildWork = nil
            animationToken &+= 1
            host.view.layer.removeAnimation(forKey: "liveSlide")
            scrimView.layer.removeAnimation(forKey: "scrimFade")

            phase = .prebuilding(topicId: topicId)
            lastRenderedKey = renderKey
            pendingRootView = nil
            pendingRenderKey = nil

            let width = max(1, view.bounds.width > 1 ? view.bounds.width : (view.window?.bounds.width ?? 390))
            view.isHidden = false
            view.isUserInteractionEnabled = false
            scrimView.isUserInteractionEnabled = false
            slideDisplacement.carried = 0
            place(tx: width, scrimOpacity: 0)

            // Hold `opensAtTail` during offscreen prebuild so `NativeChatList` mounts
            // only visible bottom rows instead of the whole overscan.
            ChatSlideProbe.holdForScroll(Self.prebuildHoldKey, true)
            host.rootView = rootView
            view.setNeedsLayout()
            view.layoutIfNeeded()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()

            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.startSlideInAnimation(expectedTopicId: topicId)
                }
            }
            prebuildWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.prebuildDelay, execute: work)
        }

        private func startSlideInAnimation(expectedTopicId: String) {
            prebuildWork = nil
            guard case .prebuilding(let currentId) = phase, currentId == expectedTopicId else {
                ChatSlideProbe.holdForScroll(Self.prebuildHoldKey, false)
                return
            }

            let width = max(1, view.bounds.width > 1 ? view.bounds.width : (view.window?.bounds.width ?? 390))
            phase = .slidingIn(topicId: expectedTopicId)
            view.isUserInteractionEnabled = true
            scrimView.isUserInteractionEnabled = true
            slideDisplacement.carried = 0
            place(tx: width, scrimOpacity: 0)

            // Hand off the hold seamlessly to `ChatSlideProbe` for the GPU slide.
            ChatSlideProbe.shared.begin()
            ChatSlideProbe.holdForScroll(Self.prebuildHoldKey, false)
            ChatSlideProbe.shared.release(settle: 0.70, label: "open topic")

            // Morph `GlassTopBar` on the exact same run-loop tick as the GPU slide.
            onWillStartSlideIn?()

            animationToken &+= 1
            let token = animationToken
            let timing = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = width
            slide.toValue = 0
            slide.duration = Self.openDuration
            slide.timingFunction = timing
            slide.isRemovedOnCompletion = true

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = Float(0)
            fade.toValue = Self.scrimMaxOpacity
            fade.duration = Self.openDuration
            fade.timingFunction = timing
            fade.isRemovedOnCompletion = true

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.animationToken == token else { return }
                    self.phase = .open(topicId: expectedTopicId)
                    if let queued = self.pendingRootView, let key = self.pendingRenderKey {
                        self.pendingRootView = nil
                        self.pendingRenderKey = nil
                        self.lastRenderedKey = key
                        self.host.rootView = queued
                    }
                    self.onDidFinishSlideIn?()
                }
            }
            place(tx: 0, scrimOpacity: Self.scrimMaxOpacity)
            host.view.layer.add(slide, forKey: "liveSlide")
            scrimView.layer.add(fade, forKey: "scrimFade")
            CATransaction.commit()
        }

        private func handleDismissRequest() {
            switch phase {
            case .closed, .slidingOut:
                return
            case .prebuilding:
                prebuildWork?.cancel()
                prebuildWork = nil
                ChatSlideProbe.holdForScroll(Self.prebuildHoldKey, false)
                finishClosedImmediately()
                onDidFinishSlideIn?()
            case .slidingIn, .open, .dragging:
                beginSlideOut(velocity: 0, notifyParent: false)
            }
        }

        private func beginSlideOut(velocity: CGFloat, notifyParent: Bool) {
            prebuildWork?.cancel()
            prebuildWork = nil
            ChatSlideProbe.holdForScroll(Self.prebuildHoldKey, false)

            let width = max(1, view.bounds.width > 1 ? view.bounds.width : (view.window?.bounds.width ?? 390))
            let fromTx = host.view.layer.presentation()?.affineTransform().tx ?? host.view.layer.affineTransform().tx
            let fromOpacity = scrimView.layer.presentation()?.opacity ?? scrimView.layer.opacity

            phase = .slidingOut
            view.isUserInteractionEnabled = false
            scrimView.isUserInteractionEnabled = false
            pendingRootView = nil
            pendingRenderKey = nil

            ChatSlideProbe.shared.begin()
            ChatSlideProbe.shared.release(settle: 0.55, label: "close topic")

            if notifyParent {
                onInteractiveDismissCommit?()
            }

            animationToken &+= 1
            let token = animationToken

            let distance = width - fromTx
            let spring = makeSlideSpring(distance: distance, velocity: velocity)
            spring.fromValue = fromTx
            spring.toValue = width
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromOpacity
            fade.toValue = Float(0)
            fade.duration = min(0.35, spring.settlingDuration)
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.isRemovedOnCompletion = true

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.animationToken == token else { return }
                    self.finishClosedImmediately()
                }
            }
            place(tx: width, scrimOpacity: 0)
            host.view.layer.add(spring, forKey: "liveSlide")
            scrimView.layer.add(fade, forKey: "scrimFade")
            CATransaction.commit()
        }

        private func finishClosedImmediately() {
            animationToken &+= 1
            host.view.layer.removeAnimation(forKey: "liveSlide")
            scrimView.layer.removeAnimation(forKey: "scrimFade")
            phase = .closed
            lastRenderedKey = nil
            pendingRootView = nil
            pendingRenderKey = nil
            slideDisplacement.carried = 0
            view.isHidden = true
            view.isUserInteractionEnabled = false
            scrimView.isUserInteractionEnabled = false
            host.rootView = AnyView(EmptyView())
        }

        private func place(tx: CGFloat, scrimOpacity: Float) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.view.layer.setAffineTransform(CGAffineTransform(translationX: tx, y: 0))
            scrimView.layer.opacity = scrimOpacity
            CATransaction.commit()
        }

        /// Matches `chatSlideSpring` (`response: 0.45, dampingFraction: 0.86`).
        private func makeSlideSpring(distance: CGFloat, velocity: CGFloat) -> CASpringAnimation {
            let spring = CASpringAnimation(keyPath: "transform.translation.x")
            spring.mass = 1
            let stiffness = (2 * .pi / 0.45) * (2 * .pi / 0.45)
            spring.stiffness = stiffness
            spring.damping = 0.86 * 2 * stiffness.squareRoot()
            spring.initialVelocity = abs(distance) > 1 ? velocity / distance : 0
            spring.duration = spring.settlingDuration
            spring.isRemovedOnCompletion = true
            return spring
        }

        // MARK: - Interactive Edge Swipe Back

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            switch phase {
            case .open, .slidingIn:
                return true
            case .closed, .prebuilding, .dragging, .slidingOut:
                return false
            }
        }

        @objc private func handleScrimTap() {
            guard case .open = phase else { return }
            beginSlideOut(velocity: 0, notifyParent: true)
        }

        @objc private func handleEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
            let width = max(1, view.bounds.width)
            switch pan.state {
            case .began:
                let currentTopicId: String
                switch phase {
                case .open(let id), .slidingIn(let id):
                    currentTopicId = id
                default:
                    return
                }
                animationToken &+= 1
                let currentTx = host.view.layer.presentation()?.affineTransform().tx ?? host.view.layer.affineTransform().tx
                let currentOpacity = scrimView.layer.presentation()?.opacity ?? scrimView.layer.opacity
                host.view.layer.removeAnimation(forKey: "liveSlide")
                scrimView.layer.removeAnimation(forKey: "scrimFade")
                place(tx: currentTx, scrimOpacity: currentOpacity)
                dragStartTx = currentTx
                phase = .dragging(topicId: currentTopicId)
                ChatSlideProbe.shared.begin()
                onDidFinishSlideIn?()

            case .changed:
                guard case .dragging = phase else { return }
                let x = max(0, min(width, dragStartTx + pan.translation(in: view).x))
                let opacity = Float(max(0, 1 - x / width)) * Self.scrimMaxOpacity
                place(tx: x, scrimOpacity: opacity)
                slideDisplacement.carried = x

            case .ended, .cancelled, .failed:
                guard case .dragging(let topicId) = phase else { return }
                let x = host.view.layer.affineTransform().tx
                let velocity = pan.velocity(in: view).x
                let shouldCommit = pan.state == .ended && (x > width * 0.35 || velocity > 400)
                if shouldCommit {
                    view.window?.endEditing(true)
                    beginSlideOut(velocity: velocity, notifyParent: true)
                } else {
                    snapBackToOpen(topicId: topicId, velocity: velocity)
                }

            default:
                break
            }
        }

        private func snapBackToOpen(topicId: String, velocity: CGFloat) {
            let fromTx = host.view.layer.affineTransform().tx
            let fromOpacity = scrimView.layer.opacity
            slideDisplacement.carried = 0
            ChatSlideProbe.shared.release(settle: 0.55, label: "cancel topic close")

            animationToken &+= 1
            let token = animationToken
            let spring = makeSlideSpring(distance: -fromTx, velocity: velocity)
            spring.fromValue = fromTx
            spring.toValue = CGFloat(0)

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fromOpacity
            fade.toValue = Self.scrimMaxOpacity
            fade.duration = min(0.35, spring.settlingDuration)
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fade.isRemovedOnCompletion = true

            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.animationToken == token else { return }
                    self.phase = .open(topicId: topicId)
                    if let queued = self.pendingRootView, let key = self.pendingRenderKey {
                        self.pendingRootView = nil
                        self.pendingRenderKey = nil
                        self.lastRenderedKey = key
                        self.host.rootView = queued
                    }
                }
            }
            place(tx: 0, scrimOpacity: Self.scrimMaxOpacity)
            host.view.layer.add(spring, forKey: "liveSlide")
            scrimView.layer.add(fade, forKey: "scrimFade")
            CATransaction.commit()
        }

        private func settleAfterInterruption() {
            if case .dragging(let topicId) = phase {
                snapBackToOpen(topicId: topicId, velocity: 0)
            }
        }
    }

    func makeUIViewController(context: Context) -> Container {
        let vc = Container()
        vc.onWillStartSlideIn = onWillStartSlideIn
        vc.onDidFinishSlideIn = onDidFinishSlideIn
        vc.onInteractiveDismissCommit = onInteractiveDismissCommit
        return vc
    }

    func updateUIViewController(_ container: Container, context: Context) {
        container.onWillStartSlideIn = onWillStartSlideIn
        container.onDidFinishSlideIn = onDidFinishSlideIn
        container.onInteractiveDismissCommit = onInteractiveDismissCommit
        container.chromeBridge.sync(
            composer: context.environment.ripulComposerChrome,
            clearance: context.environment.composerClearanceChrome
        )

        let renderKey: String? = activeTopic.map { topic in
            "\(topic.id)|\(Int(topInset.rounded()))|\(context.environment.colorScheme == .dark ? "D" : "L")|\(context.environment.dynamicTypeSize)"
        }
        container.sync(
            topic: activeTopic,
            renderKey: renderKey,
            wrappedRootView: {
                guard let activeTopic else { return AnyView(EmptyView()) }
                return AnyView(
                    RoomTopicChromeBridgeView(
                        bridge: container.chromeBridge,
                        content: makeContent(activeTopic)
                    )
                    .environment(\.self, context.environment)
                    .environment(\.ripulSlideDisplacement, container.slideDisplacement)
                )
            },
            outerDisplacement: context.environment.ripulSlideDisplacement
        )
    }
}

/// Live `@Observable` bridge forwarding the shell's composer/clearance chrome
/// into `RoomTopicSlideHost`'s child `UIHostingController` without rebuilding
/// `QuestionThreadView` when the Duo rotates, unfolds, or measures its tab bar.
@MainActor
@Observable
private final class RoomTopicChromeBridge {
    var composer: RipulComposerChrome?
    var clearance: RipulComposerChrome?

    func sync(composer: RipulComposerChrome?, clearance: RipulComposerChrome?) {
        if self.composer !== composer { self.composer = composer }
        if self.clearance !== clearance { self.clearance = clearance }
    }
}

private struct RoomTopicChromeBridgeView<Content: View>: View {
    let bridge: RoomTopicChromeBridge
    let content: Content

    var body: some View {
        content
            .environment(\.ripulComposerChrome, bridge.composer)
            .environment(\.composerClearanceChrome, bridge.clearance)
    }
}

private struct NewRoomTopicSheet: View {
    let onCreate: (String, String?) async -> Result<QuestionThreadRecord, Error>
    let onCreated: (QuestionThreadRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var summary = ""
    @State private var submitting = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Topic") {
                    TextField("Title (e.g. B60 tax repair)", text: $title)
                    TextField("1-line status (optional)", text: $summary)
                }
                .ripulThemedListRows()
                if let error {
                    Section {
                        Text(error)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.danger))
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .uiKitIdentifier("NewRoomTopicSheet.form")
            .navigationTitle("New Topic")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        submit()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || submitting)
                }
            }
        }
    }

    private func submit() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !submitting else { return }
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        submitting = true
        error = nil
        Task { @MainActor in
            let res = await onCreate(cleanTitle, cleanSummary.isEmpty ? nil : cleanSummary)
            submitting = false
            switch res {
            case .success(let topic):
                onCreated(topic)
            case .failure(let err):
                error = err.localizedDescription
            }
        }
    }
}
#endif
