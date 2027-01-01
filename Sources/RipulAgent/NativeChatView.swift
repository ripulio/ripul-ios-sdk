import SwiftUI
import Combine
import WebKit
import RipulCmsCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The load-more banner's state (`NativeChatView.loadMore`).
@MainActor
final class NativeChatLoadMoreState: ObservableObject {
    @Published var isLoading = false
    @Published var truncatedCount: Int
    init(truncatedCount: Int) { self.truncatedCount = truncatedCount }
}

/// The owned list's load-more banner, drawn from its own state, so a page of older rows
/// redraws this and nothing else. The same banner the old scroller draws inline.
struct NativeChatLoadMoreBanner: View {
    @ObservedObject var state: NativeChatLoadMoreState
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                if state.isLoading {
                    RenderServerSpinner(size: 16)
                }
                Text(state.isLoading ? "Loading earlier messages…" : "Load \(state.truncatedCount) more messages")
                    .font(.ripul(.footnote, weight: .medium))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.ripul(.text).opacity(0.05))
            )
        }
        .buttonStyle(.plain)
        .disabled(state.isLoading)
        .accessibilityIdentifier("NativeChatView.loadMore")
    }
}

#if os(iOS)
/// The owned list's rows, by reference (`NativeChatView.ownedRows`), and a count of
/// their changes: the list keeps the newest rows it was given, whichever way they came.
@MainActor
private final class NativeChatOwnedRows {
    private(set) var rows: [NativeChatRow]
    private(set) var generation: UInt64 = 0
    init(rows: [NativeChatRow]) { self.rows = rows }
    func set(_ new: [NativeChatRow]) {
        rows = new
        generation &+= 1
    }
}
#endif

private struct NativeChatFileReferenceGroup: Identifiable {
    let id = UUID()
    let references: [NativeChatFileReference]
    let chatId: String
}

/// Full-featured native SwiftUI chat scroller ("Native Chat (beta)").
///
/// Renders `NativeChatMessageStore.rows` — the grouped and enriched representation
/// of the conversation forwarded by `nativeChatMessageForwarder.ts` — using native
/// SwiftUI components:
/// - `NativeToolStripContent` for badged tool lozenge strips with 20s idle collapse
/// - `ToolCallDetailsSheet` via `bridge.toolCallDetails` when tapping a tool lozenge
/// - `NativeTaskRunRow` for sub-agent and workflow runs
/// - `NativeToolCodeBlock` (`HighlightSwift`) for syntax-highlighted fenced code blocks
/// - Interactive `askUser` single-choice, multi-choice, date, and free-text cards
/// - User bubbles with swipe-to-reply, reply quotes, attachments, context tags, and group avatars
/// - Assistant cards with respondent model/token/cost metadata disclosure and action lozenges
/// - Conversation time/day gaps, user notes/artefact references, system status, errors, and CLI seams
/// Non-observed reference box holding the latest working-panel classifications for
/// iOS's owned list so streaming classification updates never re-evaluate `NativeChatView.body`.
@MainActor
private final class NativeChatWorkingIdsBox {
    var workingImageRowIds: Set<String>
    var workingUpdateRowIds: Set<String>

    init(workingImageRowIds: Set<String> = [], workingUpdateRowIds: Set<String> = []) {
        self.workingImageRowIds = workingImageRowIds
        self.workingUpdateRowIds = workingUpdateRowIds
    }
}

@available(iOS 16.0, macOS 14.0, *)
public struct NativeChatView: View {
    @ObservedObject private var store: NativeChatMessageStore
    private let bridge: AgentBridge?
    private let topInset: CGFloat
    /// The clearance below the rows with the composer open, and folded to its pill when
    /// a host passes the fold (`ComposerFoldState`).
    private let bottomInset: CGFloat
    private let foldedBottomInset: CGFloat?
    private let fold: ComposerFoldState?
    /// True for the primary chat viewport; false for secondary scoped views such as a
    /// question discussion thread so they never clobber the main chat's scroll button,
    /// web scroll sync, reply target, or tab-rail gutters.
    private let syncsMainChat: Bool
    /// Optional replacement empty state shown when the store is ready with no rows.
    private let emptyStateView: AnyView?
    /// Optional composer prompt insertion callback (defaults to appending via `bridge.pendingInputAppend` when `syncsMainChat` is true).
    private let onInsertPrompt: (@MainActor (String) -> Void)?
    /// Optional custom handler for loading earlier messages in non-main-chat stores (e.g., room topics & question threads).
    private let onLoadMore: (@MainActor () async -> Void)?

    @State private var activeToolbarMessageId: String? = nil
    @State private var highlightedMessageId: String? = nil
    @State private var zoomedGallery: NativeChatImageGallery? = nil
    @State private var fileReferences: NativeChatFileReferenceGroup?
    @State private var pendingFileReference: (href: String, chatId: String)?
    /// The load-more banner's own state: loading, and how many older messages are left.
    /// Held, not observed: the banner observes it, so a page of older rows being asked for
    /// and landing redraws the banner, not this whole view (two redraws, 44 ms, as the
    /// request went out, and part of a 161 ms freeze as the page landed, on an iPhone 17
    /// Pro Max, 11 November 2026). This body hears only whether the banner is there.
    @State private var loadMore: NativeChatLoadMoreState
    @State private var bannerShown: Bool
    private var isLoadingMore: Bool {
        get { loadMore.isLoading }
        nonmutating set { setBanner(isLoading: newValue, count: loadMore.truncatedCount) }
    }
    private var displayedTruncatedCount: Int {
        get { loadMore.truncatedCount }
        nonmutating set { setBanner(isLoading: loadMore.isLoading, count: newValue) }
    }
    @State private var rowActions = NativeChatRowActions()
    #if !os(iOS)
    @State private var pendingLoadMoreAnchorId: String? = nil
    /// Bumped as the banner changes while the macOS SwiftUI scroller draws it in this body.
    @State private var bannerRevision = 0
    @State private var displayedRows: [NativeChatRow]
    @State private var displayedWorkingImageIds: Set<String>
    @State private var displayedWorkingUpdateIds: Set<String>
    /// Made once for the view's life, with its coordinator: `StateObject` runs
    /// its closure only the first time. A coordinator made in `init` was made,
    /// and given every row, each time the screen above was drawn again (any
    /// change to the bridge), then thrown away.
    @StateObject private var windowBand: NativeChatWindowBand
    private var scrollCoordinator: NativeChatScrollCoordinator { windowBand.coordinator }
    #endif
    @Environment(\.dynamicTypeSize) private var windowTextSize
    /// False while the chat is not on screen (its tab behind Home, say): new
    /// rows are held and drawn when it is shown. A chat left open behind Home
    /// drew each streamed message as it came, 58-102 ms frames under a finger
    /// scrolling Home on Peter's Duo (5 November 2026; docs/main-thread.md, rule 5).
    /// Read through `ScreenShownTracker` (`screenShownLeaves`): nothing the body draws depends
    /// on it, only its handlers, so a tab switch need not re-run the chat.
    @State private var shownBox = ScreenShownBox()
    @State private var shownRenders = 0
    private var screenIsShown: Bool { shownBox.shown }
    /// How thinking is shown, the page's setting. Handed to each row rather
    /// than read from the environment, so the rows' `.equatable()` gate sees it.
    @State private var thinkingMode: ThinkingDisplayMode
    /// How working screenshots (tool-result images, not deliberate `presentImages`) are shown.
    @State private var workingImagesMode: ThinkingDisplayMode
    /// How mid-turn working status updates (non-direct progress narration) are shown.
    @State private var statusUpdatesMode: ThinkingDisplayMode
    /// Correlation IDs of pinned messages in the active chat. Kept in view state
    /// so `NativeChatList` invalidates only rows whose pin state flips.
    @State private var pinnedMessageIds: Set<String>
    #if os(iOS)
    /// The owned UIKit list and its one viewport owner (docs/plans/native-chat-viewport-owner.md).
    /// Held, not observed: this body draws nothing from the handle, and as a state object
    /// each change of following (a fling reaching the end or leaving it) ran it in full. A
    /// fling settling at the end on Peter's Duo showed a 35 ms frame with nothing else
    /// named in it (9 November 2026). Its one publication reaches `updatePinnedToBottom`
    /// through `onReceive`.
    @State private var listHandle = NativeChatListHandle()
    /// The chat `ownedRows` belong to, handed to the list with them.
    @State private var ownedChatId: String?
    /// The list's edges beside the system's tab rail, where its rows keep no gutter.
    @State private var ownedRailEdges: Edge.Set = []
    /// Until when new rows wait for the composer's clearance to finish dropping.
    @State private var ownedHoldUntil: CFTimeInterval = 0
    @State private var ownedFlushScheduled = false
    /// The rows the owned list shows, held, not observed: a streamed update reaches the
    /// list through `NativeChatListHandle.setRows` and runs no body on the way. As
    /// `displayedRows` (state) each update ran this body twice, 20-55 ms on an iPhone 17
    /// Pro Max while an agent streamed (11 November 2026). Only whether there are rows
    /// at all is state (`ownedRowsEmpty`), for the empty and loading overlays.
    @State private var ownedRows: NativeChatOwnedRows
    @State private var ownedRowsEmpty: Bool
    /// Maps raw row IDs absorbed into a coalesced row -> their emitted row ID.
    @State private var ownedRowIdMap: [String: String]
    /// Latest working-screenshot / working-update row IDs for `ownedListContent.makeRow`.
    @State private var ownedWorkingIds: NativeChatWorkingIdsBox
    #endif

    public init(store: NativeChatMessageStore, bridge: AgentBridge? = nil, topInset: CGFloat = 0, bottomInset: CGFloat = 0) {
        self.init(store: store, bridge: bridge, topInset: topInset, bottomInset: bottomInset,
                  foldedBottomInset: nil, fold: nil, syncsMainChat: true, emptyStateView: nil)
    }

    init(store: NativeChatMessageStore, bridge: AgentBridge?, topInset: CGFloat, bottomInset: CGFloat,
         foldedBottomInset: CGFloat?, fold: ComposerFoldState?,
         syncsMainChat: Bool = true, emptyStateView: AnyView? = nil,
         onInsertPrompt: (@MainActor (String) -> Void)? = nil,
         onLoadMore: (@MainActor () async -> Void)? = nil) {
        self.store = store
        self.bridge = bridge
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.foldedBottomInset = foldedBottomInset
        self.fold = fold
        self.syncsMainChat = syncsMainChat
        self.emptyStateView = emptyStateView
        self.onInsertPrompt = onInsertPrompt
        self.onLoadMore = onLoadMore
        let initialThinkingMode = bridge?.navigationStore.thinkingDisplayMode ?? .open
        let initialWorkingImagesMode = bridge?.navigationStore.workingImagesDisplayMode ?? .open
        let initialStatusUpdatesMode = bridge?.navigationStore.statusUpdatesDisplayMode ?? .open
        let initialFilter = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: store.presentation,
            thinkingMode: initialThinkingMode,
            workingImagesMode: initialWorkingImagesMode,
            statusUpdatesMode: initialStatusUpdatesMode
        )
        let initialRows = initialFilter.rows
        self._thinkingMode = State(initialValue: initialThinkingMode)
        self._workingImagesMode = State(initialValue: initialWorkingImagesMode)
        self._statusUpdatesMode = State(initialValue: initialStatusUpdatesMode)
        self._pinnedMessageIds = State(initialValue: bridge?.chatPins.pinnedMessageIds(for: store.currentChatId) ?? [])
        self._loadMore = State(initialValue: NativeChatLoadMoreState(truncatedCount: store.truncatedCount))
        self._bannerShown = State(initialValue: store.truncatedCount > 0)
        #if os(iOS)
        self._ownedChatId = State(initialValue: store.currentChatId)
        self._ownedRows = State(initialValue: NativeChatOwnedRows(rows: initialRows))
        self._ownedRowsEmpty = State(initialValue: initialRows.isEmpty)
        self._ownedRowIdMap = State(initialValue: initialFilter.sourceToEmittedId)
        self._ownedWorkingIds = State(initialValue: NativeChatWorkingIdsBox(
            workingImageRowIds: initialFilter.workingImageRowIds,
            workingUpdateRowIds: initialFilter.workingUpdateRowIds
        ))
        #if !targetEnvironment(macCatalyst)
        self._ownedRailEdges = State(initialValue: syncsMainChat ? SystemTabRail.initialChatRailEdges(in: bridge?.hostingWindow) : [])
        #endif
        #else
        self._displayedRows = State(initialValue: initialRows)
        self._displayedWorkingImageIds = State(initialValue: initialFilter.workingImageRowIds)
        self._displayedWorkingUpdateIds = State(initialValue: initialFilter.workingUpdateRowIds)
        self._windowBand = StateObject(wrappedValue: NativeChatWindowBand(rows: initialRows))
        #endif
    }

    public var body: some View {
        let _ = ChatSlideProbe.markBody("NativeChatView") { Self._printChanges() }
        let _ = shownRenders
        scroller
            .environment(\.openURL, OpenURLAction { url in
                if let reference = NativeChatContextMentions.reference(in: url), let bridge {
                    bridge.send([
                        "type": "agent-framework:nativeChat:action",
                        "op": "openChatReference",
                        "chatId": store.currentChatId ?? "",
                        "ref": reference,
                    ])
                    return .handled
                }
                if let chatLink = RipulChatLink.parse(url) {
                    NotificationCenter.default.post(name: .ripulOpenAppURL, object: chatLink.openChatURL)
                    return .handled
                }
                #if os(iOS)
                if let artefactLink = RipulArtefactLink.parse(url) {
                    NotificationCenter.default.post(name: .ripulOpenAppURL, object: artefactLink.openArtefactURL)
                    return .handled
                }
                #endif
                if bridge != nil, let references = NativeChatFileReferences.references(in: url) {
                    let chatId = store.currentChatId ?? ""
                    if references.count == 1 { openHostFile(references[0].href, chatId: chatId) }
                    else { fileReferences = NativeChatFileReferenceGroup(references: references, chatId: chatId) }
                    return .handled
                }
                if let bridge, NativeChatFileReferences.isFileURL(url, pageURL: bridge.attachedWebView?.url) {
                    openHostFile(url.absoluteString, chatId: store.currentChatId ?? "")
                    return .handled
                }
                if RipulSecureConnection.open(url) { return .handled }
                if url.scheme == "ripul", url.host == "claude-account" {
                    NotificationCenter.default.post(name: .ripulOpenAppURL, object: url)
                    return .handled
                }
                if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "tel"].contains(scheme) {
                    #if os(iOS)
                    UIApplication.shared.open(url)
                    return .handled
                    #elseif os(macOS)
                    NSWorkspace.shared.open(url)
                    return .handled
                    #endif
                }
                if let bridge, let linkOpenDelegate = bridge.linkOpenDelegate {
                    linkOpenDelegate.agentBridge(bridge, didRequestOpenLink: url)
                    return .handled
                }
                return .systemAction
            })
            .ripulSheet(item: $zoomedGallery) { gallery in
                NativeChatImageZoomSheet(
                    gallery: gallery,
                    onAttachToReply: resolvedAttachImage,
                    onInsertPrompt: resolvedInsertPrompt
                ) {
                    zoomedGallery = nil
                }
            }
            .ripulSheet(item: $fileReferences, onDismiss: {
                if let pending = pendingFileReference {
                    pendingFileReference = nil
                    openHostFile(pending.href, chatId: pending.chatId)
                }
            }) { group in
                NativeChatFileReferencesSheet(references: group.references) { reference in
                    pendingFileReference = (reference.href, group.chatId)
                    fileReferences = nil
                }
            }
            .onChange(of: store.currentChatId) { _ in
                pendingFileReference = nil
                fileReferences = nil
                let nextPins = bridge?.chatPins.pinnedMessageIds(for: store.currentChatId) ?? []
                if nextPins != pinnedMessageIds { pinnedMessageIds = nextPins }
            }
            .onReceive(pinnedIdsUpdates) { _ in
                let nextPins = bridge?.chatPins.pinnedMessageIds(for: store.currentChatId) ?? []
                if nextPins != pinnedMessageIds { pinnedMessageIds = nextPins }
            }
    }

    private func openHostFile(_ href: String, chatId: String) {
        bridge?.send(["type": "agent-framework:nativeChat:action", "op": "openFileReference", "chatId": chatId, "href": href])
    }

    private var scroller: some View {
        scrollerCore
            .overlay(alignment: .top) {
                // Retry is an empty-load state. A stale failure from a background
                // refresh must never cover a conversation that is already readable.
                if !rowsEmpty, store.loadingState.phase == .loading {
                    loadingState
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 20)
                        .padding(.top, topInset + 8)
                }
            }
            .onDisappear {
                handleDisappear()
            }
            .onChange(of: store.truncatedCount) { _, newCount in
                handleTruncatedCountChanged(newCount)
            }
            .onChange(of: store.rows) { _, newRows in
                handleStoreRowsChanged(newRows)
            }
            .onChange(of: store.presentation) { _, _ in
                handlePresentationChanged()
            }
            // Shown again: the rows held while it was not, once a slide that
            // brings it in has landed, so the catch-up is not drawn mid-slide.
            .screenShownTracker(shownBox, policy: .never, renders: $shownRenders) { shown in
                guard shown else { return }
                ChatSlideProbe.afterSlide("nativeChat.catchUp") { flushHeldRows() }
            }
            .onReceive(thinkingSettings) { setting in
                let mode = ThinkingDisplayMode(setting: setting)
                guard mode != thinkingMode else { return }
                thinkingMode = mode
                applyPanelModeChange()
            }
            .onReceive(workingImagesSettings) { setting in
                let mode = ThinkingDisplayMode(setting: setting)
                guard mode != workingImagesMode else { return }
                workingImagesMode = mode
                applyPanelModeChange()
            }
            .onReceive(statusUpdatesSettings) { setting in
                let mode = ThinkingDisplayMode(setting: setting)
                guard mode != statusUpdatesMode else { return }
                statusUpdatesMode = mode
                applyPanelModeChange()
            }
    }

    @ViewBuilder
    private var scrollerCore: some View {
        #if os(iOS)
        ownedList
            // The owned list hears of the composer folding from its own leaf.
            .onChange(of: bottomInset) { old, new in
                handleBottomInsetChanged(dropping: new < old)
            }
        #else
        ScrollViewReader { proxy in
            scrollView(proxy: proxy)
        }
        .onChange(of: scrollerBottomInset) { old, new in
            scrollCoordinator.entryTrace("bottomInset \(Int(old))->\(Int(new))")
            handleBottomInsetChanged(dropping: new < old)
        }
        .onChange(of: topInset) { old, inset in
            scrollCoordinator.entryTrace("topInset \(Int(old))->\(Int(inset))")
            // Set on appear; the bar's window clearance can arrive after it.
            scrollCoordinator.topInset = inset
        }
        .onChange(of: windowTextSize) { _, size in
            scrollCoordinator.windowTextMetrics = Self.windowMetrics(size, thinkingMode, workingImagesMode, statusUpdatesMode)
        }
        .accessibilityIdentifier("NativeChatView.scroller")
        #endif
    }

    /// Whether the list on screen has no rows.
    private var rowsEmpty: Bool {
        #if os(iOS)
        return ownedRowsEmpty
        #else
        return displayedRows.isEmpty
        #endif
    }

    /// The page's thinking setting as the bridge hears it; nothing without a bridge.
    private var thinkingSettings: AnyPublisher<String, Never> {
        bridge?.navigationStore.$showThinkingMode.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()
    }

    private var workingImagesSettings: AnyPublisher<String, Never> {
        bridge?.navigationStore.$showWorkingImagesMode.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()
    }

    private var statusUpdatesSettings: AnyPublisher<String, Never> {
        bridge?.navigationStore.$showStatusUpdatesMode.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()
    }

    private func applyPanelModeChange() {
        #if os(iOS)
        listHandle.scroller?.update(ownedListContent)
        publishOwnedRows(store.rows, forceRefresh: true)
        #else
        // Re-key the row heights before the rows redraw, as a text size
        // change does, so the row being read stays where it is.
        scrollCoordinator.windowTextMetrics = Self.windowMetrics(
            windowTextSize,
            thinkingMode,
            workingImagesMode,
            statusUpdatesMode
        )
        let filtered = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: store.presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        )
        displayedWorkingImageIds = filtered.workingImageRowIds
        displayedWorkingUpdateIds = filtered.workingUpdateRowIds
        if displayedRows != filtered.rows {
            displayedRows = filtered.rows
            scrollCoordinator.updateWindowRows(filtered.rows)
        }
        #endif
    }

    /// Pinned message IDs for the active chat as `bridge.chatPins` updates.
    private var pinnedIdsUpdates: AnyPublisher<Set<String>, Never> {
        bridge?.chatPins.$pinnedMessageIds.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()
    }

    private static func rowWholeMessageId(_ row: NativeChatRow) -> String? {
        switch row {
        case .user(let msg), .assistant(let msg), .note(let msg):
            return msg.wholeMessage.id
        default:
            return nil
        }
    }

    /// Everything besides width and scale that sets how tall rows draw: the
    /// text size and how inline panels are shown. The window's height ledger is
    /// keyed by it, so a change to any of them measures rows again.
    private static func windowMetrics(
        _ textSize: DynamicTypeSize,
        _ thinking: ThinkingDisplayMode,
        _ workingImages: ThinkingDisplayMode = .open,
        _ statusUpdates: ThinkingDisplayMode = .open
    ) -> String {
        "\(textSize)|thinking:\(thinking.rawValue)|img:\(workingImages.rawValue)|upd:\(statusUpdates.rawValue)"
    }

    private var resolvedInsertPrompt: (@MainActor (String) -> Void)? {
        if let onInsertPrompt { return onInsertPrompt }
        guard syncsMainChat, let bridge else { return nil }
        let fold = self.fold
        return { prompt in
            if let fold, fold.collapsed {
                withAnimation(.easeOut(duration: 0.2)) { fold.collapsed = false }
            }
            bridge.pendingInputAppend = prompt
        }
    }

    private var resolvedAttachImage: (@MainActor (NativeImageAttachment, String?) -> Void)? {
        guard syncsMainChat, let bridge else { return nil }
        let fold = self.fold
        return { attachment, prompt in
            if let fold, fold.collapsed {
                withAnimation(.easeOut(duration: 0.2)) { fold.collapsed = false }
            }
            bridge.pendingImageAttachments.append(attachment)
            if let prompt, !prompt.isEmpty {
                bridge.pendingInputAppend = prompt
            }
        }
    }

    #if !os(iOS)
    /// The clearance below the rows as the macOS SwiftUI scroller takes it: folded while the
    /// composer is.
    private var scrollerBottomInset: CGFloat {
        guard let fold, let foldedBottomInset, fold.collapsed else { return bottomInset }
        return foldedBottomInset
    }

    private func scrollView(proxy: ScrollViewProxy) -> some View {
        rowActions.configure(
            onToggleToolbar: { id in toggleToolbar(for: id) },
            onReply: syncsMainChat ? { msg in startReply(to: msg) } : nil,
            onScrollToMessage: { targetId in scrollToMessage(id: targetId, highlight: true, proxy: proxy) },
            onNavigateUserMessage: { id, dir in navigateUserMessage(from: id, direction: dir, proxy: proxy) },
            onZoomImage: { images, index in zoomedGallery = NativeChatImageGallery(attachments: images, initialIndex: index) },
            onOpenCompare: { images, index in zoomedGallery = NativeChatImageGallery(attachments: images, initialIndex: index, initialMode: .compare) },
            onInsertPrompt: resolvedInsertPrompt
        )
        return ScrollView {
            scrollContent
        }
        .modifier(NativeChatScrollActivity(model: syncsMainChat ? bridge?.scrollButton : nil))
        .modifier(NativeDefaultBottomScrollAnchor(
            shouldAnchorBottom: scrollCoordinator.isPinnedToBottom && store.pendingScrollRestoration?.following != false && scrollCoordinator.activeRestoration == nil
        ))
        .simultaneousGesture(
            DragGesture(minimumDistance: 12).onChanged { _ in
                if activeToolbarMessageId != nil {
                    activeToolbarMessageId = nil
                }
            }
        )
        .onAppear {
            handleAppear(proxy: proxy)
        }
        .onChange(of: store.currentChatId) { oldID, _ in
            handleChatIdChanged(previousChatID: oldID, proxy: proxy)
        }
        .onChange(of: displayedRows) { oldRows, newRows in
            handleDisplayedRowsChanged(oldRows: oldRows, newRows: newRows, proxy: proxy)
        }
        .onReceive(store.scrollCommands) { cmd in
            handleScrollCommand(cmd, proxy: proxy)
        }
    }
    #endif

    #if os(iOS)
    /// The owned list (docs/plans/native-chat-viewport-owner.md): one UIKit layout pass
    /// lays the rows out and places the offset, `NativeChatViewport` deciding where.
    /// Nothing here writes the offset or holds rows back for it.
    private var ownedList: some View {
        rowActions.configure(
            onToggleToolbar: { id in toggleToolbar(for: id) },
            onReply: syncsMainChat ? { msg in startReply(to: msg) } : nil,
            onScrollToMessage: { targetId in showOwnedMessage(id: targetId, highlight: true) },
            onNavigateUserMessage: { id, dir in navigateOwnedUserMessage(from: id, direction: dir) },
            onZoomImage: { images, index in zoomedGallery = NativeChatImageGallery(attachments: images, initialIndex: index) },
            onOpenCompare: { images, index in zoomedGallery = NativeChatImageGallery(attachments: images, initialIndex: index, initialMode: .compare) },
            onInsertPrompt: resolvedInsertPrompt
        )
        return OwnedListClearance(content: ownedListContent, handle: listHandle,
                                  foldedBottomInset: foldedBottomInset, fold: fold,
                                  onFold: { holdOwnedRowsWhileClearanceDrops(seconds: 0.4) })
            .reportRailEdges { edges in
                guard syncsMainChat else { return }
                if ownedRailEdges != edges { ownedRailEdges = edges }
            }
            .overlay(alignment: .top) {
                if ownedRowsEmpty {
                    if store.loadingState.phase != .ready || !store.presentation.welcomeReady {
                        loadingState
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60 + NativeChatListScroller.edgePadding + (topInset > 0 ? topInset + NativeChatListScroller.rowSpacing : 0))
                            .padding(.horizontal, RailGutters.standard)
                    } else if emptyStateView == nil && store.presentation.showsWelcomeScreen {
                        NativeChatWelcomeView(
                            presentation: store.presentation,
                            topInset: topInset,
                            bottomInset: bottomInset,
                            chatId: store.currentChatId,
                            onSelectPrompt: handleWelcomePromptSelection
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        emptyState
                            .padding(.top, NativeChatListScroller.edgePadding + (topInset > 0 ? topInset + NativeChatListScroller.rowSpacing : 0))
                            .padding(.horizontal, RailGutters.standard)
                    }
                }
            }
            .onAppear { handleOwnedAppear() }
            // Each change to the rows, as it is made: the store announces only what
            // this body draws (`announcesRowChanges`), so the rows come this way.
            .onReceive(store.rowsDidChange) { _ in
                handleStoreRowsChanged(store.rows)
            }
            .onChange(of: store.currentChatId) { oldID, _ in
                handleOwnedChatChanged(previousChatID: oldID)
            }
            .onReceive(store.scrollCommands) { command in
                handleOwnedScrollCommand(command)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                holdOwnedRowsWhileClearanceDrops(seconds: 0.45)
            }
    }

    /// A send drops the composer's clearance twice: the keyboard going down, then the
    /// composer shrinking as its text clears. While the chat follows its end, new rows
    /// wait until the drop is over, so the sent message glides up once, above the
    /// composer as it will rest, rather than up behind the tall composer and then down
    /// with it (Peter, 5 November 2026: "anything over 1 line just appears").
    private func holdOwnedRowsWhileClearanceDrops(seconds: CFTimeInterval) {
        guard listHandle.isFollowingNow else { return }
        ownedHoldUntil = max(ownedHoldUntil, CACurrentMediaTime() + seconds)
    }

    /// Publishes the store's rows once the clearance has stopped dropping; a second drop
    /// (the composer after the keyboard) waits again.
    private func publishOwnedRowsAfterClearanceDrop() {
        guard !ownedFlushScheduled else { return }
        ownedFlushScheduled = true
        let wait = max(0, ownedHoldUntil - CACurrentMediaTime()) + 0.01
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            ownedFlushScheduled = false
            publishStoreRows()
        }
    }

    private var ownedListContent: NativeChatListScroller.Content {
        var content = NativeChatListScroller.Content()
        content.chatId = ownedChatId
        content.rows = ownedRows.rows
        content.rowsGeneration = ownedRows.generation
        content.hasOlder = store.truncatedCount > 0
        var states: [String: Int] = [:]
        if let id = activeToolbarMessageId { states[id, default: 0] |= 1 }
        if let id = highlightedMessageId { states[id, default: 0] |= 2 }
        if !pinnedMessageIds.isEmpty {
            for row in ownedRows.rows {
                if let wholeId = Self.rowWholeMessageId(row), pinnedMessageIds.contains(wholeId) {
                    states[row.id, default: 0] |= 4
                }
            }
        }
        content.rowStates = states
        if bannerShown {
            // Redraws itself from `loadMore`; one key, so the list hosts it once.
            content.header = AnyView(NativeChatLoadMoreBanner(state: loadMore, onTap: { requestLoadMore() }))
            content.headerKey = "banner"
        }
        content.topInset = topInset
        content.bottomInset = bottomInset
        content.leadingGutter = ownedRailEdges.contains(.leading) ? 0 : RailGutters.standard
        content.trailingGutter = ownedRailEdges.contains(.trailing) ? 0 : RailGutters.standard
        content.textMetrics = Self.windowMetrics(windowTextSize, thinkingMode, workingImagesMode, statusUpdatesMode)
        let store = store, bridge = bridge, actions = rowActions
        let thinking = thinkingMode, workingImages = workingImagesMode, statusUpdates = statusUpdatesMode
        let workingIds = ownedWorkingIds
        let presentation = store.presentation
        let toolbar = activeToolbarMessageId, highlighted = highlightedMessageId
        let pinned = pinnedMessageIds
        content.makeRow = { row in
            let isPinned = Self.rowWholeMessageId(row).map { pinned.contains($0) } ?? false
            return AnyView(NativeChatRowContainerView(
                row: row,
                isToolbarOpen: toolbar == row.id,
                isHighlighted: highlighted == row.id,
                isPinned: isPinned,
                thinkingMode: thinking,
                workingImagesMode: workingImages,
                statusUpdatesMode: statusUpdates,
                isWorkingImages: workingIds.workingImageRowIds.contains(row.id),
                isWorkingUpdate: workingIds.workingUpdateRowIds.contains(row.id),
                presentation: presentation,
                store: store,
                bridge: bridge,
                actions: actions
            )
            .equatable())
        }
        return content
    }

    private func handleOwnedAppear() {
        #if !targetEnvironment(macCatalyst)
        if syncsMainChat, ownedRailEdges.isEmpty {
            let initialEdges = SystemTabRail.initialChatRailEdges(in: listHandle.scroller?.window ?? bridge?.hostingWindow)
            if !initialEdges.isEmpty { ownedRailEdges = initialEdges }
        }
        #endif
        store.announcesRowChanges = false
        // The web chat can change the setting (its panels' close button folds
        // them all) while this view is away; catch up whenever it is shown.
        if let bridge { Task { await bridge.syncShowThinking() } }
        listHandle.onNearTop = { requestLoadMore() }
        listHandle.onUserScroll = {
            if activeToolbarMessageId != nil { activeToolbarMessageId = nil }
        }
        listHandle.onRest = {
            syncOwnedPositionToWeb()
            store.releaseHeldOlderPages()
        }
        // A page of older messages that arrives while the reader scrolls, with rows still
        // above them, waits for the rest or for the reader to come near the top.
        listHandle.olderRowsAreHeld = { [weak store] in store?.hasHeldOlderPages ?? false }
        listHandle.onOlderRowsNeeded = { [weak store] in store?.releaseHeldOlderPages() }
        store.holdsOlderPages = { [weak listHandle] in listHandle?.holdsOlderRows ?? false }
        if syncsMainChat {
            listHandle.onFollowingChanged = { [weak bridge, weak store, weak listHandle] following in
                let empty = store?.rows.isEmpty ?? true
                let shouldShow = !following && !empty
                let reason = empty ? "rowsEmpty" : (listHandle?.latestFollowingReason ?? "layout")
                bridge?.scrollButton.set(
                    show: shouldShow,
                    unreadCount: shouldShow ? nil : 0,
                    reason: reason,
                    context: listHandle?.debugDiagnosticSummary
                )
            }
            listHandle.onScrollActivityChanged = { [weak model = bridge?.scrollButton, weak listHandle] moving in
                model?.set(
                    isScrolling: moving,
                    reason: listHandle?.latestScrollActivityReason ?? "activity",
                    context: listHandle?.debugDiagnosticSummary
                )
            }
            bridge?.scrollButton.debugDiagnosticContext = { [weak listHandle] in
                listHandle?.debugDiagnosticSummary ?? ""
            }
            listHandle.syncScrollActivity(reason: "appear")
        }
        listHandle.onTrace = { [weak bridge] line in bridge?.handleConsoleLog(line) }
        let handle = listHandle, store = store, bridge = bridge
        store.captureLiveScrollSnapshot = { [weak handle, weak store, weak bridge] in
            guard let handle, let store else { return nil }
            return Self.ownedSnapshot(store: store, bridge: bridge, handle: handle)
        }
        if displayedTruncatedCount != store.truncatedCount {
            displayedTruncatedCount = store.truncatedCount
        }
        let alreadyPositioned = listHandle.hasPositioned(chatId: store.currentChatId)
        publishOwnedRows(store.rows)
        if let pendingJump = store.pendingScrollToMessage,
           pendingJump.chatId == nil || pendingJump.chatId == store.currentChatId {
            store.pendingScrollToMessage = nil
            showOwnedMessage(id: pendingJump.rowId, highlight: pendingJump.highlight)
        } else if let pending = store.pendingScrollRestoration {
            store.pendingScrollRestoration = nil
            restoreOwned(pending)
        } else if !alreadyPositioned {
            listHandle.enter(reason: "appear")
        }
        if syncsMainChat {
            syncOwnedScrollButton(reason: "appear")
        }
    }

    private func handleOwnedChatChanged(previousChatID: String?) {
        isLoadingMore = false
        // Initial identity hydration can retain the very same mounted messages.
        // A genuine switch (including an unrelated first backfill) starts fresh.
        let previousIDs = Set(ownedRows.rows.map(\.id))
        let isHydration = previousChatID == nil && store.rows.contains { previousIDs.contains($0.id) }
        if !isHydration { rowActions.rowStateRegistry.clear() }
        displayedTruncatedCount = store.truncatedCount
        // The list enters the new chat when its rows arrive with the chat's id.
        publishOwnedRows(store.rows)
        if let pendingJump = store.pendingScrollToMessage,
           pendingJump.chatId == nil || pendingJump.chatId == store.currentChatId {
            store.pendingScrollToMessage = nil
            showOwnedMessage(id: pendingJump.rowId, highlight: pendingJump.highlight)
        } else if let pending = store.pendingScrollRestoration {
            store.pendingScrollRestoration = nil
            restoreOwned(pending)
        }
    }

    /// The first messages of a new chat, which come up from under the composer
    /// (`shortChatsRestAtEnd`) and so wait for a send's clearance drop as any other. A
    /// history that has just loaded is not held: it is placed, not glided.
    private func firstMessagesRise(_ rows: [NativeChatRow]) -> Bool {
        NativeChatPerformance.isEnabled(.shortChatsRestAtEnd)
            && NativeChatNewChat.isStarting(rows, hasOlder: store.truncatedCount > 0)
    }

    /// Rows as they come: the list keeps what is on screen still through any change,
    /// so nothing is held for a coast, a jump or a restoration. Only a send's clearance
    /// drop holds them, for the sent message's glide.
    private func publishOwnedRows(_ rawRows: [NativeChatRow], forceRefresh: Bool = false) {
        let filtered = NativeChatPresentationFilter.filter(
            rawRows,
            presentation: store.presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        )
        let rows = filtered.rows
        let chatId = store.currentChatId
        let sameChat = chatId == ownedChatId
        if sameChat, !forceRefresh, CACurrentMediaTime() < ownedHoldUntil,
           !ownedRows.rows.isEmpty || firstMessagesRise(rows) {
            publishOwnedRowsAfterClearanceDrop()
            return
        }
        if !sameChat { ownedChatId = chatId }
        // The rows that changed since the list last took rows, from the store (nil: any
        // may have, compare them all). Map absorbed IDs to their coalesced row ID so
        // incremental updates still reach merged tool/thinking bursts.
        let prevWorkingImages = ownedWorkingIds.workingImageRowIds
        let prevWorkingUpdates = ownedWorkingIds.workingUpdateRowIds
        let flippedWorkingIds = prevWorkingImages.symmetricDifference(filtered.workingImageRowIds)
            .union(prevWorkingUpdates.symmetricDifference(filtered.workingUpdateRowIds))
        ownedWorkingIds.workingImageRowIds = filtered.workingImageRowIds
        ownedWorkingIds.workingUpdateRowIds = filtered.workingUpdateRowIds
        let rawChanged = forceRefresh ? nil : store.consumeDirtyRowIds()
        let previousIdMap = ownedRowIdMap
        let newIdMap = filtered.sourceToEmittedId
        let changed: Set<String>? = rawChanged.map { ids in
            var mapped = Set<String>()
            mapped.reserveCapacity(ids.count + flippedWorkingIds.count)
            for id in ids {
                mapped.insert(newIdMap[id] ?? id)
                if let prev = previousIdMap[id], prev != (newIdMap[id] ?? id) {
                    mapped.insert(prev)
                }
            }
            for id in flippedWorkingIds {
                mapped.insert(newIdMap[id] ?? id)
            }
            return mapped
        }
        ownedRowIdMap = newIdMap
        if sameChat, !forceRefresh {
            if let changed {
                guard !changed.isEmpty || rows.count != ownedRows.rows.count else { return }
            } else {
                guard ownedRows.rows != rows else { return }
            }
        }
        // The person's own newly appended message at the tail: the chat follows again,
        // unless the reader is actively scrolling away or the tail merely reverted to an earlier row.
        if sameChat, let last = rows.last, last.id != ownedRows.rows.last?.id,
           case .user(let message) = last,
           message.isOwnMessage, message.senderAgent == nil, message.senderNotice == nil,
           !ownedRows.rows.contains(where: { $0.id == last.id }),
           !listHandle.isReaderScrollingNow {
            listHandle.scrollToBottom(animated: true, reason: "ownMessage")
        }
        ownedRows.set(rows)
        let emptinessChanged = ownedRowsEmpty != rows.isEmpty
        if emptinessChanged { ownedRowsEmpty = rows.isEmpty }
        #if !targetEnvironment(macCatalyst)
        if syncsMainChat, ownedRailEdges.isEmpty {
            let initialEdges = SystemTabRail.initialChatRailEdges(in: listHandle.scroller?.window ?? bridge?.hostingWindow)
            if !initialEdges.isEmpty {
                ownedRailEdges = initialEdges
                listHandle.scroller?.update(ownedListContent)
            }
        }
        #endif
        listHandle.setRows(rows, chatId: chatId, generation: ownedRows.generation,
                           hasOlder: store.truncatedCount > 0, changedRowIDs: sameChat ? changed : nil)
        if syncsMainChat, (emptinessChanged || !sameChat) {
            let reason = emptinessChanged ? (rows.isEmpty ? "rowsEmpty" : "rowsFilled") : "chatChanged"
            syncOwnedScrollButton(reason: reason)
        }
    }

    private func syncOwnedScrollButton(following: Bool? = nil, reason: String = "sync") {
        updatePinnedToBottom(following ?? listHandle.isFollowingNow, reason: reason)
    }

    private func handleOwnedScrollCommand(_ command: NativeChatScrollCommand) {
        switch command {
        case .enter:
            listHandle.enter(reason: "command.enter")
        case .bottom(let animated):
            listHandle.scrollToBottom(animated: animated, reason: "command.bottom")
        case .userMessage(let direction):
            let userIds = ownedUserMessageIds()
            guard let target = direction == "down" ? userIds.last : userIds.first else { return }
            showOwnedMessage(id: target, highlight: true)
        case .message(let id, let highlight):
            store.pendingScrollToMessage = nil
            showOwnedMessage(id: id, highlight: highlight)
        case .restore(let position):
            store.pendingScrollRestoration = nil
            restoreOwned(position)
        }
    }

    /// The web chat's place: its row held where the page had it, or the end.
    private func restoreOwned(_ position: NativeChatScrollPosition) {
        store.lastScrollSnapshot = position
        guard !position.following, let webRowId = position.webRowId,
              let rawRowID = store.resolveNativeRowId(forWebRowId: webRowId) else {
            listHandle.enter(reason: "restore.following")
            return
        }
        let rowID = ownedRowIdMap[rawRowID] ?? rawRowID
        listHandle.hold(rowID: rowID, screenOffset: position.offset, chatId: position.chatId)
    }

    private func showOwnedMessage(id: String, highlight: Bool) {
        // A split message (`splitTallMessages`) is shown from its first part.
        let rawRowID = store.rows.contains(where: { $0.id == id }) ? id : NativeChatMessageParts.firstPartId(of: id)
        let rowID = ownedRowIdMap[rawRowID] ?? rawRowID
        listHandle.show(rowID: rowID, chatId: store.currentChatId)
        if highlight { highlightMessage(id: rowID) }
    }

    private func navigateOwnedUserMessage(from currentId: String, direction: String) {
        let userIds = ownedUserMessageIds()
        guard let index = userIds.firstIndex(of: currentId) else { return }
        let target = direction == "up" ? max(0, index - 1) : min(userIds.count - 1, index + 1)
        showOwnedMessage(id: userIds[target], highlight: true)
    }

    private func ownedUserMessageIds() -> [String] {
        store.rows.compactMap { row -> String? in
            if case .user(let message) = row, message.part?.isFirst ?? true { return message.id }
            return nil
        }
    }

    /// Where the reader is, for the page: following, or the first row below the bar.
    private static func ownedSnapshot(store: NativeChatMessageStore, bridge: AgentBridge?,
                                      handle: NativeChatListHandle) -> NativeChatScrollPosition? {
        let chatId = store.currentChatId ?? bridge?.currentSourceChatId ?? ""
        guard !chatId.isEmpty, !store.rows.isEmpty, let position = handle.position() else {
            return store.lastScrollSnapshot
        }
        guard !position.following, let rowID = position.rowID else {
            return NativeChatScrollPosition(chatId: chatId, webRowId: nil, offset: 0, following: true)
        }
        return NativeChatScrollPosition(chatId: chatId, webRowId: store.resolveWebRowId(forNativeRowId: rowID),
                                        offset: position.screenOffset, following: false)
    }

    private func syncOwnedPositionToWeb() {
        guard syncsMainChat else { return }
        guard let snapshot = Self.ownedSnapshot(store: store, bridge: bridge, handle: listHandle) else { return }
        store.lastScrollSnapshot = snapshot
        bridge?.send(NativeChatScrollSupport.syncPayload(snapshot))
    }
    #endif

    private func handleDisappear() {
        #if os(iOS)
        // Row changes stay unannounced. This view is the store's only observer, and
        // out of sight it is often still alive (its tab under Home, the bubble): turned
        // back on here, every streamed patch re-evaluated it whole for a chat no one
        // could see, 13-18 ms each, the commonest late frame of Home's flings on Peter's
        // Duo (12 November 2026). Its rows come from `rowsDidChange` and wait while it
        // is not shown; shown again, it takes them (`handleOwnedAppear`).
        listHandle.resetScrollActivity(reason: "disappear")
        if syncsMainChat, bridge?.scrollButton.isScrolling == true {
            bridge?.scrollButton.set(isScrolling: false, reason: "disappear",
                                     context: listHandle.debugDiagnosticSummary)
        }
        syncOwnedPositionToWeb()
        #else
        store.announcesRowChanges = true
        scrollCoordinator.stopFollowAnimation()
        if syncsMainChat, let snap = scrollCoordinator.captureSnapshot() {
            store.lastScrollSnapshot = snap
            scrollCoordinator.sendSyncToWeb(snap)
        }
        #endif
    }

    #if !os(iOS)
    private func handleChatIdChanged(previousChatID: String?, proxy: ScrollViewProxy) {
        pendingLoadMoreAnchorId = nil
        isLoadingMore = false
        // Initial identity hydration can retain the very same mounted messages.
        // A genuine switch (including an unrelated first backfill) starts fresh.
        let previousIDs = Set(displayedRows.map(\.id))
        let isHydration = previousChatID == nil && store.rows.contains { previousIDs.contains($0.id) }
        if !isHydration { rowActions.rowStateRegistry.clear() }
        scrollCoordinator.resetForChatSwitch()
        displayedTruncatedCount = store.truncatedCount
        let filtered = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: store.presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        )
        displayedWorkingImageIds = filtered.workingImageRowIds
        displayedWorkingUpdateIds = filtered.workingUpdateRowIds
        displayedRows = filtered.rows
        // The window takes the new chat's rows before it plans its end, so the
        // last chat's tail is never the band the new chat opens on.
        scrollCoordinator.updateWindowRows(displayedRows)
        consumePendingRestorationOrScrollBottom(proxy: proxy)
    }
    #endif

    private func handlePresentationChanged() {
        #if os(iOS)
        listHandle.scroller?.update(ownedListContent)
        publishOwnedRows(store.rows, forceRefresh: true)
        #else
        let filtered = NativeChatPresentationFilter.filter(
            store.rows,
            presentation: store.presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        )
        displayedWorkingImageIds = filtered.workingImageRowIds
        displayedWorkingUpdateIds = filtered.workingUpdateRowIds
        if displayedRows != filtered.rows {
            displayedRows = filtered.rows
            scrollCoordinator.updateWindowRows(filtered.rows)
        }
        #endif
    }

    private func handleWelcomePromptSelection(_ prompt: NativeChatWelcomePrompt) {
        guard let bridge else { return }
        let prefillLocally = prompt.eventName == nil && !prompt.immediateSubmit && !prompt.openImagePicker
        if prefillLocally {
            bridge.pendingInputText = prompt.example
        }
        var payload: [String: Any] = [
            "type": "agent-framework:nativeChat:action",
            "op": "chooseWelcomePrompt",
            "chatId": store.currentChatId ?? bridge.currentSourceChatId ?? "",
            "title": prompt.title,
            "example": prompt.example,
            "immediateSubmit": prompt.immediateSubmit,
            "openImagePicker": prompt.openImagePicker,
        ]
        if prefillLocally {
            payload["prefilledLocally"] = true
        }
        if let eventName = prompt.eventName {
            payload["eventName"] = eventName
        }
        bridge.send(payload)
    }

    private func handleTruncatedCountChanged(_ newCount: Int) {
        if isLoadingMore {
            isLoadingMore = false
        }
        // Not on screen: taken with the rows when it is shown.
        guard screenIsShown else { return }
        #if os(iOS)
        // The owned list lays out a banner change with its rows; nothing is held.
        if displayedTruncatedCount != newCount { displayedTruncatedCount = newCount }
        #else
        if scrollCoordinator.shouldHoldRowPublication {
            scrollCoordinator.scheduleFlushHeldRowsAtRest()
        } else {
            if displayedTruncatedCount != newCount {
                displayedTruncatedCount = newCount
            }
            scrollCoordinator.scheduleAutoLoadCheck(delay: 0.25)
        }
        #endif
    }

    private func handleBottomInsetChanged(dropping: Bool) {
        #if os(iOS)
        // The owned list takes a clearance change as its own displacement, in its layout.
        if dropping { holdOwnedRowsWhileClearanceDrops(seconds: 0.4) }
        #else
        guard scrollCoordinator.isPinnedToBottom, !scrollCoordinator.isRestoring else { return }
        scrollCoordinator.followTheKeyboard(dropping: dropping)
        scrollCoordinator.requestFollow()
        #endif
    }

    private func handleStoreRowsChanged(_ rawRows: [NativeChatRow]) {
        if isLoadingMore {
            isLoadingMore = false
        }
        // Not on screen: held, as through a coast, and drawn when it is shown.
        if !screenIsShown {
            store.invalidateDirtyRowTracking()
            return
        }
        #if os(iOS)
        // Nothing is held: the list keeps what is on screen still through any change.
        if displayedTruncatedCount != store.truncatedCount { displayedTruncatedCount = store.truncatedCount }
        publishOwnedRows(rawRows)
        #else
        let filtered = NativeChatPresentationFilter.filter(
            rawRows,
            presentation: store.presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        )
        let newRows = filtered.rows
        if scrollCoordinator.shouldHoldRowPublication {
            store.invalidateDirtyRowTracking()
            scrollCoordinator.scheduleFlushHeldRowsAtRest()
            return
        }
        if scrollCoordinator.holdsTailChange(from: displayedRows, to: newRows) {
            store.invalidateDirtyRowTracking()
            return
        }
        if displayedTruncatedCount != store.truncatedCount {
            displayedTruncatedCount = store.truncatedCount
        }
        if displayedWorkingImageIds != filtered.workingImageRowIds {
            displayedWorkingImageIds = filtered.workingImageRowIds
        }
        if displayedWorkingUpdateIds != filtered.workingUpdateRowIds {
            displayedWorkingUpdateIds = filtered.workingUpdateRowIds
        }
        if displayedRows != newRows {
            displayedRows = newRows
        }
        scrollCoordinator.scheduleAutoLoadCheck(delay: 0.25)
        #endif
    }

    #if !os(iOS)
    private var scrollContent: some View {
        // Eager VStack for the active windowed chat rows so off-screen panels
        // above the viewport are already measured and rendered in the scroll
        // buffer — preventing top-of-viewport layout jumps when scrolling back up.
        VStack(alignment: .leading, spacing: 10) {
            if topInset > 0 {
                Color.clear.frame(height: topInset)
            }
            let _ = bannerRevision
            if displayedTruncatedCount > 0 || isLoadingMore {
                loadMoreBanner
            }
            if displayedRows.isEmpty {
                if store.loadingState.phase != .ready || !store.presentation.welcomeReady {
                    loadingState
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if emptyStateView == nil && store.presentation.showsWelcomeScreen {
                    NativeChatWelcomeView(
                        presentation: store.presentation,
                        topInset: 0,
                        bottomInset: bottomInset,
                        chatId: store.currentChatId,
                        embedsInOuterScroll: true,
                        onSelectPrompt: handleWelcomePromptSelection
                    )
                } else {
                    emptyState
                }
            } else {
                if windowBand.snapshot.enabled {
                    VStack(alignment: .leading, spacing: 0) {
                        if windowBand.snapshot.top > 0 {
                            Color.clear.frame(height: windowBand.snapshot.top)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            chatRows(windowBand.snapshot.rows)
                        }
                        if windowBand.snapshot.bottom > 0 {
                            Color.clear.frame(height: windowBand.snapshot.bottom)
                        }
                    }
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: NativeChatFramesKey.self, value: [
                            "__rows": geo.frame(in: .named("NativeChatVStack")),
                            "__window:\(windowBand.snapshot.serial)": .zero
                        ])
                    })
                } else {
                    chatRows(displayedRows)
                }
            }
            if scrollerBottomInset > 0 {
                Color.clear.frame(height: max(0, scrollerBottomInset - Self.composerGapTrim))
            }
            // Bottom anchor placed AFTER bottomInset so scrolling to bottom
            // clears the floating ChatComposer and keyboard.
            Color.clear
                .frame(height: 1)
                .id(Self.bottomAnchor)
        }
        // Beside the system's tab rail the safe area already keeps a margin.
        .railGutters(12)
        .padding(.vertical, 12)
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: NativeChatFramesKey.self,
                    value: ["__content": CGRect(origin: .zero, size: geo.size)]
                )
            }
        )
        .coordinateSpace(name: "NativeChatVStack")
        .onPreferenceChange(NativeChatFramesKey.self) { frames in
            scrollCoordinator.reconcileFrames(frames)
        }
        .background(
            NativeScrollViewIntrospector(coordinator: scrollCoordinator)
        )
    }

    private func handleAppear(proxy: ScrollViewProxy) {
        store.announcesRowChanges = true
        scrollCoordinator.bindRowStateRegistry(rowActions.rowStateRegistry)
        scrollCoordinator.configureWindow(rows: displayedRows, publication: windowBand)
        scrollCoordinator.windowTextMetrics = Self.windowMetrics(windowTextSize, thinkingMode, workingImagesMode, statusUpdatesMode)
        scrollCoordinator.shownAt = Date()
        // The web chat can change the setting (its panels' close button folds
        // them all) while this view is away; catch up whenever it is shown.
        if let bridge { Task { await bridge.syncShowThinking() } }
        scrollCoordinator.configure(
            store: store,
            bridge: syncsMainChat ? bridge : nil,
            topInset: topInset,
            onPinnedChange: { pinned in updatePinnedToBottom(pinned) },
            onNearTopLoadMore: { force in requestLoadMore(force: force) },
            onFlushHeldRows: { flushHeldRows() },
            onReleaseHeldTailRows: {
                publishStoreRows()
                // A jump that follows needs the held rows in the window now,
                // not at SwiftUI's next update.
                scrollCoordinator.updateWindowRows(visibleRows)
            }
        )
        let coordinator = scrollCoordinator
        store.captureLiveScrollSnapshot = { [weak coordinator] in
            coordinator?.captureSnapshot()
        }
        if displayedTruncatedCount != store.truncatedCount {
            displayedTruncatedCount = store.truncatedCount
        }
        if displayedRows != visibleRows {
            displayedRows = visibleRows
        }
        if !displayedRows.isEmpty {
            consumePendingRestorationOrScrollBottom(proxy: proxy)
        }
    }

    private func handleDisplayedRowsChanged(oldRows: [NativeChatRow], newRows: [NativeChatRow], proxy: ScrollViewProxy) {
        scrollCoordinator.updateWindowRows(newRows)
        if let anchorId = pendingLoadMoreAnchorId {
            pendingLoadMoreAnchorId = nil
            proxy.scrollTo(anchorId, anchor: .top)
            return
        }
        if store.pendingScrollRestoration != nil {
            consumePendingRestorationOrScrollBottom(proxy: proxy)
            return
        }
        if scrollCoordinator.activeRestoration != nil {
            scrollCoordinator.applyActiveRestorationStep()
            return
        }
        if oldRows.isEmpty && !newRows.isEmpty {
            openAtEnd(proxy: proxy)
            return
        }
        // If the user just sent a message at the tail, re-engage auto-follow.
        if let lastNew = newRows.last, lastNew.id != oldRows.last?.id,
           case .user(let msg) = lastNew, msg.isOwnMessage {
            scrollCoordinator.setFollowing(true)
        }
        guard scrollCoordinator.isPinnedToBottom else { return }
        scrollCoordinator.requestFollow()
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
    }

    private func chatRows(_ rows: [NativeChatRow]) -> some View {
        let markerOnly = scrollCoordinator.useMarkerFrames
        let presentation = store.presentation
        return ForEach(rows) { row in
            NativeChatRowContainerView(
                row: row,
                isToolbarOpen: activeToolbarMessageId == row.id,
                isHighlighted: highlightedMessageId == row.id,
                isPinned: Self.rowWholeMessageId(row).map { pinnedMessageIds.contains($0) } ?? false,
                thinkingMode: thinkingMode,
                workingImagesMode: workingImagesMode,
                statusUpdatesMode: statusUpdatesMode,
                isWorkingImages: displayedWorkingImageIds.contains(row.id),
                isWorkingUpdate: displayedWorkingUpdateIds.contains(row.id),
                presentation: presentation,
                store: store,
                bridge: bridge,
                actions: rowActions
            )
            .equatable()
            .id(row.id)
            .background(
                NativeChatRowMarker(id: row.id, coordinator: scrollCoordinator)
            )
            .background(
                Group {
                    if !markerOnly {
                        GeometryReader { rowGeo in
                            Color.clear.preference(
                                key: NativeChatFramesKey.self,
                                value: [row.id: rowGeo.frame(in: .named("NativeChatVStack"))]
                            )
                        }
                    }
                }
            )
        }
    }
    #endif

    private func toggleToolbar(for messageId: String) {
        // The edit menu's springs (`NativeEdgeMetrics`). The pills carry their own
        // too, for rows hosted where this transaction does not reach.
        let closing = activeToolbarMessageId == messageId
        withAnimation(closing ? NativeEdgeMetrics.dismissSpring : NativeEdgeMetrics.revealSpring) {
            activeToolbarMessageId = closing ? nil : messageId
        }
    }

    private func startReply(to message: NativeChatMessage) {
        let rawText = message.askUser?.question.isEmpty == false ? (message.askUser?.question ?? "") : message.content
        let collapsed = rawText
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let excerpt = collapsed.count > 200 ? String(collapsed.prefix(199)) + "…" : collapsed
        let sender: String?
        if message.role == .user {
            sender = message.senderLabel ?? "You"
        } else {
            sender = message.respondent?.label ?? message.senderLabel ?? "Assistant"
        }
        let chatId = message.chatId ?? bridge?.currentSourceChatId ?? ""
        bridge?.setLocalReplyTarget(
            chatId: chatId,
            correlationId: message.id,
            senderDisplayName: sender,
            excerpt: excerpt,
            role: message.role.rawValue
        )
        bridge?.send([
            "type": "agent-framework:nativeChat:action",
            "op": "setReplyTarget",
            "chatId": chatId,
            "target": [
                "correlationId": message.id,
                "senderDisplayName": sender ?? "",
                "excerpt": excerpt,
                "role": message.role.rawValue,
            ],
        ])
        activeToolbarMessageId = nil
    }

    #if !os(iOS)
    private func handleScrollCommand(_ command: NativeChatScrollCommand, proxy: ScrollViewProxy) {
        // A jump may target a row that is still held below the screen.
        scrollCoordinator.releaseHeldTailRows()
        switch command {
        case .enter:
            openAtEnd(proxy: proxy)
        case .bottom(let animated):
            scrollCoordinator.setFollowing(true)
            scrollCoordinator.requestFollow(forceInstant: !animated)
            if !animated {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            } else {
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
        case .userMessage(let direction):
            let userIds = store.rows.compactMap { row -> String? in
                if case .user(let m) = row { return m.id }
                return nil
            }
            guard !userIds.isEmpty else { return }
            let targetId = direction == "down" ? userIds.last! : userIds.first!
            scrollToMessage(id: targetId, highlight: true, proxy: proxy)
        case .message(let id, let highlight):
            store.pendingScrollToMessage = nil
            scrollToMessage(id: id, highlight: highlight, proxy: proxy)
        case .restore(let position):
            store.pendingScrollRestoration = nil
            scrollCoordinator.startRestoration(position, proxy: proxy)
        }
    }

    private func navigateUserMessage(from currentId: String, direction: String, proxy: ScrollViewProxy) {
        let userIds = store.rows.compactMap { row -> String? in
            if case .user(let m) = row { return m.id }
            return nil
        }
        guard let idx = userIds.firstIndex(of: currentId) else { return }
        let targetIdx = direction == "up" ? max(0, idx - 1) : min(userIds.count - 1, idx + 1)
        let targetId = userIds[targetIdx]
        scrollToMessage(id: targetId, highlight: true, proxy: proxy)
    }

    private func scrollToMessage(id: String, highlight: Bool, proxy: ScrollViewProxy) {
        scrollCoordinator.releaseHeldTailRows()
        scrollCoordinator.endRestoration()
        scrollCoordinator.setFollowing(false)
        if scrollCoordinator.stageWindowNavigation(id: id, completion: {
            if highlight { highlightMessage(id: id) }
        }) { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            proxy.scrollTo(id, anchor: .center)
        }
        if highlight { highlightMessage(id: id) }
    }
    #endif

    private func highlightMessage(id: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            highlightedMessageId = id
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if highlightedMessageId == id {
                withAnimation(.easeOut(duration: 0.35)) {
                    highlightedMessageId = nil
                }
            }
        }
    }

    private func updatePinnedToBottom(_ pinned: Bool, reason: String = "sync") {
        guard syncsMainChat else { return }
        let shouldShow = !pinned && !store.rows.isEmpty
        let effectiveReason = store.rows.isEmpty ? "rowsEmpty" : reason
        #if os(iOS)
        let context: String? = listHandle.debugDiagnosticSummary
        #else
        let context: String? = nil
        #endif
        bridge?.scrollButton.set(
            show: shouldShow,
            unreadCount: shouldShow ? nil : 0,
            reason: effectiveReason,
            context: context
        )
    }

    private func flushHeldRows() {
        #if os(iOS)
        publishStoreRows()
        #else
        // Rows held through a coast stay held when they only change what is
        // below the screen of a reader away from the tail.
        if scrollCoordinator.holdsTailChange(from: displayedRows, to: visibleRows) { return }
        publishStoreRows()
        #endif
    }

    private func publishStoreRows() {
        if displayedTruncatedCount != store.truncatedCount {
            displayedTruncatedCount = store.truncatedCount
        }
        #if os(iOS)
        publishOwnedRows(store.rows)
        #else
        if displayedRows != visibleRows {
            displayedRows = visibleRows
        }
        #endif
    }

    #if !os(iOS)
    /// A chat that is entered (a switch, its first rows, the view appearing, the
    /// app's `.enter`) opens at its end and is held there while it settles.
    private func openAtEnd(proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        scrollCoordinator.pinEntryToEnd()
        DispatchQueue.main.async {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            scrollCoordinator.requestFollow(forceInstant: true)
        }
    }

    private var visibleRows: [NativeChatRow] {
        NativeChatPresentationFilter.visibleRows(
            store.rows,
            presentation: store.presentation,
            thinkingMode: thinkingMode,
            workingImagesMode: workingImagesMode,
            statusUpdatesMode: statusUpdatesMode
        )
    }

    private func consumePendingRestorationOrScrollBottom(proxy: ScrollViewProxy) {
        guard !displayedRows.isEmpty else { return }
        if let pending = store.pendingScrollRestoration {
            store.pendingScrollRestoration = nil
            scrollCoordinator.startRestoration(pending, proxy: proxy)
            return
        }
        if scrollCoordinator.activeRestoration != nil {
            scrollCoordinator.applyActiveRestorationStep()
            return
        }
        openAtEnd(proxy: proxy)
    }

    private static let bottomAnchor = "native-chat-bottom-anchor"
    /// Taken off the composer's clearance: this stack's own trailing space (its
    /// spacing around the clearance and anchor, and its bottom padding, 33 pt)
    /// comes on top of the clearance's gap, which left the last message about
    /// 49 pt above the composer's glass. Peter, 5 November 2026: "the gap is a
    /// bit big, halve it". About 24 pt now.
    private static let composerGapTrim: CGFloat = 25
    #endif

    private func requestLoadMore(force: Bool = false) {
        if let onLoadMore {
            #if DEBUG && os(iOS)
            if DebugFreeze.rows { return }
            #endif
            guard (force || store.truncatedCount > 0), !isLoadingMore else { return }
            isLoadingMore = true
            #if !os(iOS)
            pendingLoadMoreAnchorId = displayedRows.first?.id
            #endif
            Task { @MainActor in
                await onLoadMore()
                isLoadingMore = false
                #if !os(iOS)
                scrollCoordinator.scheduleAutoLoadCheck(delay: 0.25)
                #endif
            }
            return
        }
        guard syncsMainChat else { return }
        #if DEBUG && os(iOS)
        if DebugFreeze.rows { return }
        #endif
        guard (force || store.truncatedCount > 0), !isLoadingMore else { return }
        isLoadingMore = true
        #if !os(iOS)
        pendingLoadMoreAnchorId = displayedRows.first?.id
        #endif
        let chatId = store.currentChatId ?? bridge?.currentSourceChatId ?? ""
        bridge?.send([
            "type": "agent-framework:nativeChat:action",
            "op": "loadMore",
            "chatId": chatId,
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if isLoadingMore {
                isLoadingMore = false
                #if !os(iOS)
                scrollCoordinator.scheduleAutoLoadCheck(delay: 0.25)
                #endif
            }
        }
    }

    /// The banner's state, changed in one place: the banner follows by itself; this body
    /// only when the banner comes or goes, or on macOS where the SwiftUI scroller draws it inline.
    private func setBanner(isLoading: Bool, count: Int) {
        guard loadMore.isLoading != isLoading || loadMore.truncatedCount != count else { return }
        loadMore.isLoading = isLoading
        loadMore.truncatedCount = count
        let shown = count > 0 || isLoading
        if bannerShown != shown { bannerShown = shown }
        #if !os(iOS)
        bannerRevision &+= 1
        #endif
    }

    #if !os(iOS)
    private var loadMoreBanner: some View {
        Button {
            requestLoadMore()
        } label: {
            HStack(spacing: 8) {
                if isLoadingMore {
                    RenderServerSpinner(size: 16)
                }
                Text(isLoadingMore ? "Loading earlier messages…" : "Load \(displayedTruncatedCount) more messages")
                    .font(.ripul(.footnote, weight: .medium))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.ripul(.text).opacity(0.05))
            )
        }
        .buttonStyle(.plain)
        .disabled(isLoadingMore)
        .accessibilityIdentifier("NativeChatView.loadMore")
    }
    #endif

    private var loadingState: some View {
        VStack(spacing: 10) {
            if store.loadingState.phase == .failed {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.ripulIcon(size: 24))
                    .foregroundStyle(.ripul(.textSecondary))
            } else if store.loadingState.fraction == nil {
                RenderServerSpinner(size: 18)
                    .accessibilityLabel("Loading chat")
            }
            Text(store.loadingState.label)
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityIdentifier("NativeChatView.loadingLabel")
            if let fraction = store.loadingState.fraction, store.loadingState.phase == .loading {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .frame(maxWidth: 260)
                    .accessibilityLabel("Chat loading progress")
                    .accessibilityIdentifier("NativeChatView.loadingProgress")
            }
            if let detail = store.loadingState.detail {
                Text(detail)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .monospacedDigit()
            }
            if syncsMainChat, store.loadingState.phase == .failed, let bridge {
                Button("Retry") {
                    guard let chatId = store.currentChatId else { return }
                    store.applyLoadingState(.loading, chatId: chatId)
                    bridge.send(["type": "agent-framework:nativeChat:action", "op": "retryLoad", "chatId": chatId])
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("NativeChatView.retryLoad")
            }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChatView.loading")
    }

    @ViewBuilder
    private var emptyState: some View {
        if let emptyStateView {
            emptyStateView
        } else {
            VStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.ripulIcon(size: 28))
                    .foregroundStyle(.ripul(.textTertiary))
                Text(store.presentation.emptyText ?? "No messages in this conversation yet.")
                    .accessibilityIdentifier("NativeChatView.empty")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        }
    }
}

#if os(iOS)
/// The owned list given the composer's clearance, folded or open. The fold is read here
/// and not in `NativeChatView`, so the composer folding as the chat scrolls away from its
/// end, and unfolding as it comes back, lays the list out again without running the
/// chat's body (`ComposerFoldState`). `onFold` holds new rows while the clearance drops,
/// as a drop the chat's body sees does.
private struct OwnedListClearance: View {
    let content: NativeChatListScroller.Content
    let handle: NativeChatListHandle
    let foldedBottomInset: CGFloat?
    let fold: ComposerFoldState?
    let onFold: () -> Void

    var body: some View {
        let folded = fold?.collapsed == true ? foldedBottomInset : nil
        var clearance = content
        if let folded { clearance.bottomInset = folded }
        return NativeChatList(content: clearance, handle: handle)
            .modifier(ChatListScrollEdgeEffectModifier())
            .onChange(of: folded) { _, folded in
                if let folded, folded < content.bottomInset { onFold() }
            }
    }
}

private struct ChatListScrollEdgeEffectModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}
#else
/// Leaf publication: one assignment per band/data/filler change, never per scroll tick.
@available(macOS 14.0, *)
@MainActor
final class NativeChatWindowBand: ObservableObject {
    struct Snapshot {
        var enabled = false
        var rows: [NativeChatRow] = []
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var serial: UInt64 = 0
    }
    @Published var snapshot = Snapshot()
    let coordinator = NativeChatScrollCoordinator()

    init(rows: [NativeChatRow]) {
        coordinator.configureWindow(rows: rows, publication: self)
    }
}
#endif

@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class NativeChatRowActions {
    let rowStateRegistry = NativeChatRowStateRegistry()
    var onToggleToolbar: ((String) -> Void)?
    var onReply: ((NativeChatMessage) -> Void)?
    var onScrollToMessage: ((String) -> Void)?
    var onNavigateUserMessage: ((String, String) -> Void)?
    var onZoomImage: (([NativeChatImageAttachment], Int) -> Void)?
    var onOpenCompare: (([NativeChatImageAttachment], Int) -> Void)?
    var onInsertPrompt: (@MainActor (String) -> Void)?

    init() {}

    func configure(
        onToggleToolbar: @escaping (String) -> Void,
        onReply: ((NativeChatMessage) -> Void)?,
        onScrollToMessage: @escaping (String) -> Void,
        onNavigateUserMessage: @escaping (String, String) -> Void,
        onZoomImage: @escaping ([NativeChatImageAttachment], Int) -> Void,
        onOpenCompare: (([NativeChatImageAttachment], Int) -> Void)? = nil,
        onInsertPrompt: (@MainActor (String) -> Void)? = nil
    ) {
        self.onToggleToolbar = onToggleToolbar
        self.onReply = onReply
        self.onScrollToMessage = onScrollToMessage
        self.onNavigateUserMessage = onNavigateUserMessage
        self.onZoomImage = onZoomImage
        self.onOpenCompare = onOpenCompare
        self.onInsertPrompt = onInsertPrompt
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatRowContainerView: View, Equatable {
    let row: NativeChatRow
    let isToolbarOpen: Bool
    let isHighlighted: Bool
    var isPinned: Bool = false
    var thinkingMode: ThinkingDisplayMode = .open
    var workingImagesMode: ThinkingDisplayMode = .open
    var statusUpdatesMode: ThinkingDisplayMode = .open
    var isWorkingImages: Bool = false
    var isWorkingUpdate: Bool = false
    var presentation: NativeChatPresentationConfig = .default
    let store: NativeChatMessageStore
    let bridge: AgentBridge?
    let actions: NativeChatRowActions

    #if DEBUG
    nonisolated(unsafe) static var debugBodyEvaluationCount: Int = 0
    #endif

    static func == (lhs: NativeChatRowContainerView, rhs: NativeChatRowContainerView) -> Bool {
        lhs.row == rhs.row
            && lhs.isToolbarOpen == rhs.isToolbarOpen
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.isPinned == rhs.isPinned
            && lhs.thinkingMode == rhs.thinkingMode
            && lhs.workingImagesMode == rhs.workingImagesMode
            && lhs.statusUpdatesMode == rhs.statusUpdatesMode
            && lhs.isWorkingImages == rhs.isWorkingImages
            && lhs.isWorkingUpdate == rhs.isWorkingUpdate
            && lhs.presentation == rhs.presentation
    }

    /// The open panel's close button folds every chat's thinking, as the web's
    /// does, and an opened lozenge's pin opens them all. Both change the page's
    /// setting, which comes back to all views.
    private func setThinkingMode(_ mode: ThinkingDisplayMode) {
        guard let bridge else { return }
        Task { await bridge.setShowThinking(mode.rawValue) }
    }

    private func setWorkingImagesMode(_ mode: ThinkingDisplayMode) {
        bridge?.setShowWorkingImages(mode.rawValue)
    }

    private func setStatusUpdatesMode(_ mode: ThinkingDisplayMode) {
        bridge?.setShowStatusUpdates(mode.rawValue)
    }

    var body: some View {
        #if DEBUG
        let _ = {
            Self.debugBodyEvaluationCount += 1
        }()
        #endif
        rowContent
            .nativeChatRowStateRoot(registry: actions.rowStateRegistry, rowId: row.id)
            .environment(\.nativeChatInsertPrompt, actions.onInsertPrompt)
            .environment(\.nativeChatBridge, bridge)
    }

    @ViewBuilder
    private var rowContent: some View {
        switch row {
        case .gap(let gap):
            NativeConversationGapView(gap: gap)
        case .toolGroup(let group):
            NativeToolGroupRowView(
                group: group,
                bridge: bridge,
                presentation: presentation,
                thinkingMode: thinkingMode,
                workingImagesMode: workingImagesMode,
                statusUpdatesMode: statusUpdatesMode,
                onSetThinkingMode: setThinkingMode,
                onSetWorkingImagesMode: setWorkingImagesMode,
                onSetStatusUpdatesMode: setStatusUpdatesMode,
                onZoomImage: { images, index in actions.onZoomImage?(images, index) },
                onOpenCompare: { images, index in actions.onOpenCompare?(images, index) }
            )
        case .thinking(let msg):
            // Draws nothing when thinking is hidden; the window then treats
            // the row as one without a slot.
            if !presentation.hidesThinking {
                NativeThinkingPeerView(
                    thinking: msg.thinking ?? "",
                    isStreaming: msg.isThinkingStreaming,
                    mode: thinkingMode,
                    surface: .canvas,
                    onSetMode: setThinkingMode
                )
            }
        case .user(let msg):
            NativeUserMessageRowView(
                message: msg,
                bridge: bridge,
                presentation: presentation,
                isToolbarOpen: isToolbarOpen,
                isHighlighted: isHighlighted,
                isPinned: isPinned,
                onToggleToolbar: { actions.onToggleToolbar?(msg.id) },
                onReply: actions.onReply.map { cb in { cb(msg.wholeMessage) } },
                onScrollToMessage: { targetId in actions.onScrollToMessage?(targetId) },
                onNavigateUserMessage: { direction in actions.onNavigateUserMessage?(msg.id, direction) },
                onZoomImage: { images, index in actions.onZoomImage?(images, index) }
            )
        case .note(let msg):
            NativeUserNoteRowView(
                message: msg,
                bridge: bridge,
                presentation: presentation,
                isToolbarOpen: isToolbarOpen,
                isPinned: isPinned,
                onToggleToolbar: { actions.onToggleToolbar?(msg.id) }
            )
        case .assistant(let msg):
            NativeAssistantMessageRowView(
                message: msg,
                store: store,
                bridge: bridge,
                presentation: presentation,
                isToolbarOpen: isToolbarOpen,
                isHighlighted: isHighlighted,
                isPinned: isPinned,
                thinkingMode: thinkingMode,
                isWorkingImages: isWorkingImages,
                isWorkingUpdate: isWorkingUpdate,
                onSetThinkingMode: setThinkingMode,
                onSetWorkingImagesMode: setWorkingImagesMode,
                onSetStatusUpdatesMode: setStatusUpdatesMode,
                onToggleToolbar: { actions.onToggleToolbar?(msg.id) },
                onReply: actions.onReply.map { cb in { cb(msg.wholeMessage) } },
                onZoomImage: { images, index in actions.onZoomImage?(images, index) },
                onOpenCompare: { images, index in actions.onOpenCompare?(images, index) }
            )
        case .taskNotification(let msg):
            if let tn = msg.taskNotification {
                NativeTaskNotificationRowView(notification: tn)
            }
        case .systemStatus(let msg):
            NativeSystemStatusRowView(message: msg)
        case .error(let msg):
            NativeErrorRowView(message: msg)
        case .cliEvent(let msg):
            if let event = msg.cliEvent {
                NativeCliEventSeamRowView(messageId: msg.id, event: event, bridge: bridge, chatId: msg.chatId ?? store.currentChatId)
            }
        }
    }
}

// MARK: - 1. Conversation Gap Row

@available(iOS 16.0, macOS 14.0, *)
private struct NativeConversationGapView: View {
    let gap: NativeChatGap

    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(Color.ripul(.separator))
                .frame(height: 1)
            Text(gap.text)
                .font(.ripul(size: 11, weight: .medium))
                .foregroundStyle(.ripul(.textTertiary))
                .lineLimit(1)
                .fixedSize()
            Rectangle()
                .fill(Color.ripul(.separator))
                .frame(height: 1)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Conversation gap: \(gap.text)")
        .accessibilityIdentifier("NativeChat.gap.\(gap.id)")
    }
}

// MARK: - 2. Tool Group Row (NativeToolStripContent + TaskRuns + AgentComms)

@MainActor
private final class LazyToolStripStoreHolder {
    private var cached: NativeToolStripStore?
    var store: NativeToolStripStore {
        if let cached { return cached }
        let s = NativeToolStripStore()
        cached = s
        return s
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeToolGroupRowView: View {
    let group: NativeChatToolGroup
    let bridge: AgentBridge?
    var presentation: NativeChatPresentationConfig = .default
    var thinkingMode: ThinkingDisplayMode = .open
    var workingImagesMode: ThinkingDisplayMode = .open
    var statusUpdatesMode: ThinkingDisplayMode = .open
    var onSetThinkingMode: (ThinkingDisplayMode) -> Void = { _ in }
    var onSetWorkingImagesMode: (ThinkingDisplayMode) -> Void = { _ in }
    var onSetStatusUpdatesMode: (ThinkingDisplayMode) -> Void = { _ in }
    var onZoomImage: ([NativeChatImageAttachment], Int) -> Void = { _, _ in }
    var onOpenCompare: (([NativeChatImageAttachment], Int) -> Void)? = nil

    @Environment(\.nativeChatRowStateContext) private var rowStateContext
    @Environment(\.nativeChatRowPresence) private var rowPresence
    @State private var fallbackStoreHolder = LazyToolStripStoreHolder()
    @NativeRowState("thinking.isExpanded") private var isFoldedThinkingExpanded = false
    @NativeRowState("screenshots.isExpanded") private var isFoldedScreenshotsExpanded = false
    @NativeRowState("updates.isExpanded") private var isFoldedUpdatesExpanded = false

    private var activeStripStore: NativeToolStripStore {
        rowStateContext.registry?.toolStripStore(forRow: rowStateContext.rowId, group: group)
            ?? fallbackStoreHolder.store
    }

    private var showsFoldedThinking: Bool {
        !group.foldedThinking.isEmpty && !presentation.hidesThinking && thinkingMode == .folded
    }

    private var showsFoldedScreenshots: Bool {
        !group.foldedScreenshots.isEmpty && workingImagesMode == .folded
    }

    private var showsFoldedUpdates: Bool {
        !group.foldedUpdates.isEmpty && statusUpdatesMode == .folded
    }

    private var hasStreamingFoldedThinking: Bool {
        group.foldedThinking.contains(where: \.isStreaming)
    }

    private var thinkingAccessory: NativeToolStripThinkingAccessory? {
        guard showsFoldedThinking else { return nil }
        return NativeToolStripThinkingAccessory(
            stepCount: group.foldedThinking.count,
            isStreaming: hasStreamingFoldedThinking,
            isExpanded: isFoldedThinkingExpanded,
            onToggle: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isFoldedThinkingExpanded.toggle()
                }
            }
        )
    }

    private var extraAccessories: [NativeToolStripActivityAccessory] {
        var items: [NativeToolStripActivityAccessory] = []
        if showsFoldedScreenshots {
            let count = group.totalFoldedScreenshotCount
            items.append(NativeToolStripActivityAccessory(
                id: "screenshots",
                symbol: "photo.stack",
                title: count == 1 ? "Screenshot" : "Screenshots",
                count: count,
                isExpanded: isFoldedScreenshotsExpanded,
                accessibilityBase: count == 1 ? "working screenshot" : "working screenshots",
                accessibilityIdentifier: "NativeChat.workingImages.toggle",
                onToggle: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isFoldedScreenshotsExpanded.toggle()
                    }
                }
            ))
        }
        if showsFoldedUpdates {
            let count = group.foldedUpdates.count
            items.append(NativeToolStripActivityAccessory(
                id: "updates",
                symbol: "text.bubble",
                title: count == 1 ? "Update" : "Updates",
                count: count,
                isExpanded: isFoldedUpdatesExpanded,
                accessibilityBase: count == 1 ? "status update" : "status updates",
                accessibilityIdentifier: "NativeChat.statusUpdates.toggle",
                onToggle: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isFoldedUpdatesExpanded.toggle()
                    }
                }
            ))
        }
        return items
    }

    private var hiddenWorkingLabel: String {
        let total = group.tools.count
        let pending = group.tools.filter {
            let s = ($0.status ?? "").lowercased()
            return s == "running" || s == "pending" || s == "in_progress"
        }.count
        let completed = max(0, total - pending)
        return presentation.formattedWorkingLabel(total: total, completed: completed, pending: pending)
    }

    var body: some View {
        if presentation.hideToolCalls {
            NativeChatWorkingSign(label: hiddenWorkingLabel)
                .accessibilityIdentifier("NativeChat.toolGroup.\(group.id)")
        } else {
            expandedToolsBody
        }
    }

    private var expandedToolsBody: some View {
        let stripStore = activeStripStore
        let extra = extraAccessories
        return VStack(alignment: .leading, spacing: 8) {
            if !group.tools.isEmpty {
                if presentation.toolCallSummaryLayout == "list" {
                    verticalToolListView
                    if thinkingAccessory != nil || !extra.isEmpty {
                        standalonePillsRow(thinking: thinkingAccessory, extra: extra)
                    }
                } else {
                    NativeToolStripContent(
                        store: stripStore,
                        thinkingAccessory: thinkingAccessory,
                        extraAccessories: extra
                    )
                    .frame(minHeight: 44)
                }
            } else if thinkingAccessory != nil || !extra.isEmpty {
                standalonePillsRow(thinking: thinkingAccessory, extra: extra)
            }

            if showsFoldedThinking && isFoldedThinkingExpanded {
                NativeFoldedThinkingStepsPanel(
                    steps: group.foldedThinking,
                    onPinOpen: { onSetThinkingMode(.open) },
                    onCollapse: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isFoldedThinkingExpanded = false
                        }
                    }
                )
            }

            if showsFoldedScreenshots && isFoldedScreenshotsExpanded {
                NativeFoldedScreenshotsPanel(
                    screenshots: group.foldedScreenshots,
                    onPinOpen: { onSetWorkingImagesMode(.open) },
                    onCollapse: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isFoldedScreenshotsExpanded = false
                        }
                    },
                    onZoomImage: onZoomImage,
                    onOpenCompare: onOpenCompare
                )
            }

            if showsFoldedUpdates && isFoldedUpdatesExpanded {
                NativeFoldedUpdatesPanel(
                    updates: group.foldedUpdates,
                    onPinOpen: { onSetStatusUpdatesMode(.open) },
                    onCollapse: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isFoldedUpdatesExpanded = false
                        }
                    }
                )
            }

            ForEach(group.taskRuns) { item in
                NativeChatTaskRunEmbedView(item: item) {
                    guard presentation.toolCallExpandable else { return }
                    let currentGroup = stripStore.latestGroup ?? group
                    Self.openToolDetails(for: currentGroup, initialCallId: item.id, bridge: bridge)
                }
            }

            if !group.agentComms.isEmpty {
                NativeChatAgentCommsSectionView(
                    items: group.agentComms,
                    bridge: bridge,
                    chatId: group.chatId
                ) { commsId in
                    guard presentation.toolCallExpandable else { return }
                    let currentGroup = stripStore.latestGroup ?? group
                    Self.openToolDetails(for: currentGroup, initialCallId: commsId, bridge: bridge)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if !group.tools.isEmpty {
                syncStripStore(for: group)
                bindStripHandler(to: stripStore, group: group, presentIfNeeded: true)
            }
        }
        .onDisappear {
            if !group.tools.isEmpty {
                stripStore.hide()
            }
        }
        // The row hidden far from the screen and shown again, where `onDisappear` and
        // `onAppear` do not run (`NativeChatRowPresence`).
        .onChange(of: rowPresence?.isShown ?? true) { _, shown in
            guard !group.tools.isEmpty else { return }
            if shown {
                syncStripStore(for: group)
                bindStripHandler(to: stripStore, group: group, presentIfNeeded: true)
            } else {
                stripStore.hide()
            }
        }
        .onChange(of: group) { oldGroup, newGroup in
            guard !newGroup.tools.isEmpty else { return }
            let store = rowStateContext.registry?.toolStripStore(forRow: rowStateContext.rowId, group: newGroup)
                ?? fallbackStoreHolder.store
            if oldGroup.tools != newGroup.tools
                || oldGroup.updatedAt != newGroup.updatedAt
                || oldGroup.id != newGroup.id
                || oldGroup.chatId != newGroup.chatId {
                NativeChatRowStateRegistry.syncToolStripStore(
                    store,
                    with: newGroup,
                    summaryMode: presentation.toolCallSummaryMode
                )
            } else {
                store.latestGroup = newGroup
            }
            bindStripHandler(to: store, group: newGroup, presentIfNeeded: false)
        }
        .onChange(of: presentation.toolCallSummaryMode) { _, _ in
            guard !group.tools.isEmpty else { return }
            syncStripStore(for: group)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.toolGroup.\(group.id)")
    }

    @ViewBuilder
    private func standalonePillsRow(
        thinking: NativeToolStripThinkingAccessory?,
        extra: [NativeToolStripActivityAccessory]
    ) -> some View {
        let totalPills = (thinking != nil ? 1 : 0) + extra.count
        if totalPills > 1 {
            ScrollView(.horizontal) {
                ToolStripGlassGroup {
                    HStack(spacing: 8) {
                        if let thinking {
                            NativeThinkingPillButton(
                                stepCount: thinking.stepCount,
                                isStreaming: thinking.isStreaming,
                                isExpanded: thinking.isExpanded,
                                surface: .canvas,
                                action: thinking.onToggle
                            )
                        }
                        ForEach(extra) { accessory in
                            NativeActivityPillButton(accessory: accessory)
                        }
                    }
                }
                .padding(.trailing, 2)
                .frame(height: 44)
            }
            .scrollIndicators(.hidden)
            .frame(height: 44)
        } else {
            HStack(spacing: 8) {
                if let thinking {
                    NativeThinkingPillButton(
                        stepCount: thinking.stepCount,
                        isStreaming: thinking.isStreaming,
                        isExpanded: thinking.isExpanded,
                        surface: .canvas,
                        action: thinking.onToggle
                    )
                }
                ForEach(extra) { accessory in
                    NativeActivityPillButton(accessory: accessory)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
        }
    }

    private var visibleToolsForList: [NativeToolStripItem] {
        if presentation.toolCallSummaryMode == "latest", group.tools.count > 1 {
            if let running = group.tools.last(where: {
                let s = ($0.status ?? "").lowercased()
                return s == "running" || s == "pending" || s == "in_progress"
            }) {
                return [running]
            }
            if let last = group.tools.last { return [last] }
        }
        return group.tools
    }

    private var verticalToolListView: some View {
        let total = group.tools.count
        let pending = group.tools.filter {
            let s = ($0.status ?? "").lowercased()
            return s == "running" || s == "pending" || s == "in_progress"
        }.count
        let completed = max(0, total - pending)
        let headerText = pending > 0
            ? presentation.formattedWorkingLabel(total: total, completed: completed, pending: pending)
            : presentation.formattedCompleteToolsLabel(count: total)
        let radius = presentation.resolvedCornerRadius ?? 12

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if pending > 0 {
                    RenderServerSpinner(size: 12)
                } else {
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Text(headerText)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            ForEach(visibleToolsForList) { item in
                let isRunning: Bool = {
                    let s = (item.status ?? "").lowercased()
                    return s == "running" || s == "pending" || s == "in_progress"
                }()
                Button {
                    guard presentation.toolCallExpandable else { return }
                    let matchingIds = group.callIdsByToolId[item.id] ?? [item.id]
                    Self.openToolDetails(for: group, initialCallId: matchingIds.last ?? item.id, bridge: bridge)
                } label: {
                    HStack(spacing: 8) {
                        if isRunning {
                            RenderServerSpinner(size: 11)
                        } else {
                            Image(systemName: item.symbol ?? "checkmark.circle")
                                .font(.ripulIcon(size: 12))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        Text(item.label)
                            .font(.ripul(.footnote))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if item.count > 1 {
                            Text("×\(item.count)")
                                .font(.ripul(.caption2, weight: .medium))
                                .foregroundStyle(.ripul(.textTertiary))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
                .disabled(!presentation.toolCallExpandable)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.ripul(.text).opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private func syncStripStore(for targetGroup: NativeChatToolGroup) {
        NativeChatRowStateRegistry.syncToolStripStore(
            activeStripStore,
            with: targetGroup,
            summaryMode: presentation.toolCallSummaryMode
        )
    }

    private func bindStripHandler(
        to store: NativeToolStripStore,
        group targetGroup: NativeChatToolGroup,
        presentIfNeeded: Bool
    ) {
        store.latestGroup = targetGroup
        let expandable = presentation.toolCallExpandable
        let handler: ([String: Any]) -> Void = { [weak store] event in
            let currentGroup = store?.latestGroup ?? targetGroup
            Self.handleStripEvent(event, for: currentGroup, bridge: bridge, expandable: expandable)
        }
        if presentIfNeeded || !store.isPresented {
            store.present(send: handler)
        } else {
            store.updateHandler(handler)
        }
    }

    static func handleStripEvent(
        _ event: [String: Any],
        for group: NativeChatToolGroup,
        bridge: AgentBridge?,
        expandable: Bool = true
    ) {
        guard let type = event["type"] as? String else { return }
        if type == "agent-framework:toolStrip:select",
           let toolId = event["toolId"] as? String {
            guard expandable else { return }
            let matchingIds = group.callIdsByToolId[toolId] ?? [toolId]
            let latestCallId = matchingIds.last ?? toolId
            openToolDetails(for: group, initialCallId: latestCallId, bridge: bridge)
        } else if type == "agent-framework:toolStrip:defaultAction",
                  let toolId = event["toolId"] as? String {
            let matchingIds = group.callIdsByToolId[toolId] ?? [toolId]
            let latestCallId = matchingIds.last ?? toolId
            let actionId = event["actionId"] as? String ?? ""
            bridge?.send([
                "type": "agent-framework:nativeChat:action",
                "op": "defaultToolAction",
                "chatId": group.chatId,
                "groupId": group.id,
                "toolId": latestCallId,
                "actionId": actionId,
            ])
        }
    }

    static func openToolDetails(
        for group: NativeChatToolGroup,
        initialCallId: String,
        bridge: AgentBridge?
    ) {
        // 1. Open immediately with our local `ToolCallDetail` snapshots so offline/preview harnesses
        //    and live rows show all calls in the row with the tapped call unfolded right away.
        if !group.calls.isEmpty, let bridge {
            var seenIds = Set<String>()
            let uniqueCalls = group.calls.filter { seenIds.insert($0.id).inserted }
            let title = uniqueCalls.count == 1
                ? (uniqueCalls.first?.commandPresentation?.label ?? uniqueCalls.first?.toolName ?? "Tool call")
                : "Tool calls"
            bridge.toolCallDetails.apply(
                ToolCallDetailsRequest(
                    requestId: "\(group.chatId):\(group.id)",
                    title: title,
                    calls: uniqueCalls,
                    initialCallId: initialCallId,
                    chatId: group.chatId
                ),
                opening: true
            )
        }
        // 2. Also ask the web forwarder to push any fresher details for this group
        bridge?.send([
            "type": "agent-framework:nativeChat:action",
            "op": "openToolDetails",
            "chatId": group.chatId,
            "groupId": group.id,
            "callIds": group.allCallIds,
            "initialCallId": initialCallId,
        ])
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatTaskRunEmbedView: View {
    let item: NativeChatTaskRunItem
    let onOpen: () -> Void

    #if os(iOS)
    @Environment(\.nativeChatRowStateContext) private var rowStateContext
    @StateObject private var fallbackState = NativeTaskRunState()

    private var activeState: NativeTaskRunState {
        rowStateContext.registry?.taskRunState(forRow: rowStateContext.rowId, item: item)
            ?? fallbackState
    }
    #endif

    var body: some View {
        #if os(iOS)
        let state = activeState
        VStack(alignment: .leading, spacing: 0) {
            NativeTaskRunRow(kind: item.kind, state: state)
        }
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .onAppear {
            if state.snapshot != item.snapshot {
                state.snapshot = item.snapshot
            }
            state.open = onOpen
        }
        .onChange(of: item.snapshot) { _, next in
            state.snapshot = next
            state.open = onOpen
        }
        #else
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Image(systemName: item.kind == .workflow ? "point.3.connected.trianglepath.dotted" : "sparkles")
                    .foregroundStyle(.ripul(.info))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.snapshot.title).font(.ripul(.subheadline, weight: .semibold))
                    Text(item.snapshot.detail).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                }
                Spacer()
                Image(systemName: "chevron.right").font(.ripulIcon(.caption2)).foregroundStyle(.ripul(.textTertiary))
            }
            .padding(10)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        #endif
    }
}

/// Groups consecutive standard agent-comms rows into one calm inset-grouped card
/// (inset hairline dividers, unified icon badges) while letting `present_chats`
/// render its own live session list directly in the stream.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatAgentCommsSectionView: View {
    let items: [NativeChatAgentCommsItem]
    var bridge: AgentBridge? = nil
    var chatId: String? = nil
    let onOpen: (String) -> Void

    private enum Segment: Identifiable {
        case present(NativeChatAgentCommsItem)
        case grouped([NativeChatAgentCommsItem])

        var id: String {
            switch self {
            case .present(let item): return "present:\(item.id)"
            case .grouped(let group): return "group:\(group.first?.id ?? "")"
            }
        }
    }

    private var segments: [Segment] {
        var result: [Segment] = []
        var buffer: [NativeChatAgentCommsItem] = []

        func flush() {
            guard !buffer.isEmpty else { return }
            result.append(.grouped(buffer))
            buffer.removeAll(keepingCapacity: true)
        }

        for item in items {
            let isPresentCard = item.presentation.kind == "present" && item.presentation.status.tone != "error"
            if isPresentCard {
                flush()
                result.append(.present(item))
            } else {
                buffer.append(item)
            }
        }
        flush()
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(segments) { segment in
                switch segment {
                case .present(let item):
                    NativeChatAgentCommsRowView(
                        item: item,
                        bridge: bridge,
                        chatId: chatId,
                        isGroupedMember: false
                    ) {
                        onOpen(item.id)
                    }
                    .nativeChatRowStateScope("agentComms:\(item.id)")

                case .grouped(let groupItems):
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(groupItems.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Rectangle()
                                    .fill(Color.ripul(.separator).opacity(0.6))
                                    .frame(height: 0.5)
                                    .padding(.leading, 50)
                            }
                            NativeChatAgentCommsRowView(
                                item: item,
                                bridge: bridge,
                                chatId: chatId,
                                isGroupedMember: true
                            ) {
                                onOpen(item.id)
                            }
                            .nativeChatRowStateScope("agentComms:\(item.id)")
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.ripul(.text).opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.ripul(.separator).opacity(0.75), lineWidth: 0.5)
                    )
                }
            }
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatAgentCommsRowView: View {
    let item: NativeChatAgentCommsItem
    var bridge: AgentBridge? = nil
    var chatId: String? = nil
    var isGroupedMember: Bool = false
    let onOpen: () -> Void
    @Environment(\.ripulSessionListModel) private var listModel
    @NativeRowState("isExpanded") private var isExpanded = false
    @NativeRowState("showCallDetails") private var showCallDetails = false

    var body: some View {
        let comms = NativeChatSessionListResolver.resolvedPresentation(
            for: item.presentation,
            fallbackAgentId: item.detail?.renderArguments?.objectValue?.string("agentId"),
            listModel: listModel,
            bridge: bridge
        )
        let isError = comms.status.tone == "error"
        if comms.kind == "present" && !isError {
            NativeChatSessionListView(
                items: comms.sessions ?? [],
                title: comms.title,
                emptyText: comms.status.tone == "pending" ? "Loading chats…" : "No chats to display",
                framed: true,
                bridge: bridge,
                sourceChatId: chatId
            )
            .accessibilityIdentifier("NativeChat.agentComms.\(item.id)")
        } else {
            standardCardBody(comms: comms, isError: isError)
        }
    }

    @ViewBuilder
    private func standardCardBody(comms: AgentCommsPresentation, isError: Bool) -> some View {
        let visualState = isError ? .error : comms.rowVisualState(callStatus: item.detail?.status)
        let statusColor: Color = switch visualState {
        case .error: .ripul(.danger)
        case .spinning, .waitingNotice: .ripul(.warning)
        case .settled: .ripul(.textSecondary)
        }
        let badgeTint: Color = switch visualState {
        case .error: .ripul(.danger).opacity(0.14)
        case .spinning, .waitingNotice: .ripul(.warning).opacity(0.14)
        case .settled: Color.ripul(.text).opacity(0.07)
        }
        let symbolName: String = switch visualState {
        case .error: "xmark.circle.fill"
        case .waitingNotice: "clock"
        case .spinning, .settled:
            comms.kind == "search" ? "magnifyingglass" : "bubble.left.and.bubble.right.fill"
        }
        let titleLine = comms.target.name.isEmpty ? comms.verb : "\(comms.verb) \(comms.target.name)"

        let content = VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(badgeTint)
                        if visualState == .spinning {
                            RenderServerSpinner(color: .ripul(.warning), size: 12)
                        } else {
                            Image(systemName: symbolName)
                                .font(.ripulIcon(size: 11, weight: .semibold))
                                .foregroundStyle(statusColor)
                        }
                    }
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleLine)
                            .font(.ripul(.subheadline, weight: .medium))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if !comms.status.text.isEmpty {
                            Text(comms.status.text)
                                .font(.ripul(.caption))
                                .foregroundStyle(statusColor)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.right")
                        .font(.ripulIcon(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Rectangle()
                    .fill(Color.ripul(.separator).opacity(0.55))
                    .frame(height: 0.5)
                    .padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 8) {
                    if let sessions = comms.sessions {
                        NativeChatSessionListView(
                            items: sessions,
                            title: nil,
                            emptyText: comms.kind == "search" ? "No matching chats" : "No other agents",
                            framed: false,
                            bridge: bridge,
                            sourceChatId: chatId
                        )
                    }

                    if let sent = comms.sent, !sent.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Sent message")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                            NativeChatMarkdownBody(content: sent)
                                .nativeChatRowStateScope("sent")
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.ripul(.text).opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }

                    if let reply = comms.reply, !reply.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Reply")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                            NativeChatMarkdownBody(content: reply)
                                .nativeChatRowStateScope("reply")
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.ripul(.text).opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }

                    if let err = item.detail?.error, !err.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Error")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.danger))
                            Text(err)
                                .font(.ripul(.caption, family: .code))
                                .foregroundStyle(.ripul(.danger))
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.ripul(.danger).opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }

                    if let caption = comms.caption, !caption.isEmpty {
                        Text(caption)
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textTertiary))
                    }

                    if let detail = item.detail {
                        DisclosureGroup("Call details", isExpanded: $showCallDetails) {
                            VStack(alignment: .leading, spacing: 6) {
                                if !detail.arguments.isEmpty {
                                    NativeToolCodeBlock(text: detail.arguments, title: "Arguments", titleFont: .ripul(.caption2, weight: .semibold), syntax: .json)
                                        .nativeChatRowStateScope("args")
                                }
                                if let res = detail.result, !res.isEmpty {
                                    NativeToolCodeBlock(text: res, title: "Result", titleFont: .ripul(.caption2, weight: .semibold), syntax: .automatic)
                                        .nativeChatRowStateScope("result")
                                }
                                Button("Open in sheet", action: onOpen)
                                    .font(.ripul(.caption, weight: .medium))
                                    .foregroundStyle(.ripul(.info))
                                    .buttonStyle(.plain)
                            }
                            .padding(.top, 6)
                        }
                        .font(.ripul(.caption, weight: .medium))
                        .foregroundStyle(.ripul(.textSecondary))
                    } else {
                        Button("Call details", action: onOpen)
                            .font(.ripul(.caption, weight: .medium))
                            .foregroundStyle(.ripul(.info))
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.agentComms.\(item.id)")

        if isGroupedMember {
            content
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.ripul(.text).opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.ripul(.separator).opacity(0.75), lineWidth: 0.5)
                )
        }
    }
}

// MARK: - 3. Thinking Peer Row / Collapsible Thinking Section

/// Multi-step folded thinking panel rendered directly beneath a coalesced work burst's
/// activity strip when the user taps its `Thinking [N]` pill.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeFoldedThinkingStepsPanel: View {
    let steps: [NativeChatThinkingStep]
    let onPinOpen: () -> Void
    let onCollapse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button(action: onCollapse) {
                    HStack(spacing: 6) {
                        if steps.contains(where: \.isStreaming) {
                            RenderServerSpinner(color: .ripul(.info), size: 12)
                        } else {
                            Image(systemName: "brain.head.profile")
                                .font(.ripulIcon(size: 11, weight: .semibold))
                                .foregroundStyle(.ripul(.info))
                        }
                        Text(steps.count > 1 ? "Thinking · \(steps.count) steps" : "Thinking")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.info))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse Thinking")
                Spacer(minLength: 8)
                Button(action: onPinOpen) {
                    Image(systemName: "pin")
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Keep Thinking Open")
                .accessibilityIdentifier("NativeChat.thinking.pin")
                Button(action: onCollapse) {
                    Image(systemName: "chevron.up")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide Thinking")
                .accessibilityIdentifier("NativeChat.thinking.collapse")
            }

            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 {
                    Rectangle()
                        .fill(Color.ripul(.separator).opacity(0.55))
                        .frame(height: 0.5)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if steps.count > 1 {
                        HStack(spacing: 5) {
                            Text("Step \(index + 1)")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                                .monospacedDigit()
                            if let nextLabel = step.nextActivityLabel, !nextLabel.isEmpty {
                                Text("·")
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textTertiary))
                                Text(nextLabel)
                                    .font(.ripul(.caption2, weight: .medium))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .lineLimit(1)
                            }
                        }
                    }
                    if !step.content.isEmpty {
                        NativeChatMarkdownBody(content: step.content)
                            .nativeChatRowStateScope("thinking:\(step.id)")
                            .font(.ripul(.callout))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
        }
        .padding(.leading, 14)
        .padding([.trailing, .vertical], 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.info).opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.ripul(.info))
                .frame(width: 2.5)
                .padding(.vertical, 6)
                .padding(.leading, 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.thinking.content")
    }
}

/// Multi-screenshot folded panel rendered directly beneath a coalesced work burst's
/// activity strip when the user taps its `Screenshots [N]` pill. Mirrors
/// `NativeFoldedThinkingStepsPanel` with inline `pin` (keep working screenshots open)
/// and `chevron.up` (collapse).
@available(iOS 16.0, macOS 14.0, *)
private struct NativeFoldedScreenshotsPanel: View {
    let screenshots: [NativeChatFoldedScreenshot]
    let onPinOpen: () -> Void
    let onCollapse: () -> Void
    let onZoomImage: ([NativeChatImageAttachment], Int) -> Void
    var onOpenCompare: (([NativeChatImageAttachment], Int) -> Void)? = nil

    @NativeRowState("screenshots.showAll") private var showAll = false

    private static let initialLimit = 12

    private var allImages: [NativeChatImageAttachment] {
        screenshots.flatMap(\.images)
    }

    var body: some View {
        let images = allImages
        let visibleImages = showAll || images.count <= Self.initialLimit
            ? images
            : Array(images.prefix(Self.initialLimit))
        let hiddenCount = max(0, images.count - visibleImages.count)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button(action: onCollapse) {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.stack")
                            .font(.ripulIcon(size: 11, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                        Text(images.count > 1 ? "Working screenshots · \(images.count)" : "Working screenshot")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse Working Screenshots")
                Spacer(minLength: 8)
                Button(action: onPinOpen) {
                    Image(systemName: "pin")
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Keep Working Screenshots Open")
                .accessibilityIdentifier("NativeChat.workingImages.pin")
                Button(action: onCollapse) {
                    Image(systemName: "chevron.up")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide Working Screenshots")
                .accessibilityIdentifier("NativeChat.workingImages.collapse")
            }

            NativeAssistantImagesView(
                attachments: visibleImages,
                onZoomImage: { _, index in onZoomImage(images, index) },
                onOpenCompare: onOpenCompare.map { cb in { _, index in cb(images, index) } }
            )

            if hiddenCount > 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showAll = true
                    }
                } label: {
                    Text("Show \(hiddenCount) more \(hiddenCount == 1 ? "screenshot" : "screenshots")")
                        .font(.ripul(.caption, weight: .medium))
                        .foregroundStyle(.ripul(.info))
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("NativeChat.workingImages.showAll")
            }
        }
        .padding(.leading, 14)
        .padding([.trailing, .vertical], 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.text).opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.ripul(.textTertiary).opacity(0.55))
                .frame(width: 2.5)
                .padding(.vertical, 6)
                .padding(.leading, 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.workingImages.content")
    }
}

/// Multi-update folded panel rendered directly beneath a coalesced work burst's
/// activity strip when the user taps its `Updates [N]` pill. Mirrors
/// `NativeFoldedThinkingStepsPanel` with inline `pin` (keep status updates open)
/// and `chevron.up` (collapse).
@available(iOS 16.0, macOS 14.0, *)
private struct NativeFoldedUpdatesPanel: View {
    let updates: [NativeChatFoldedUpdate]
    let onPinOpen: () -> Void
    let onCollapse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button(action: onCollapse) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble")
                            .font(.ripulIcon(size: 11, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                        Text(updates.count > 1 ? "Status updates · \(updates.count)" : "Status update")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse Status Updates")
                Spacer(minLength: 8)
                Button(action: onPinOpen) {
                    Image(systemName: "pin")
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Keep Status Updates Open")
                .accessibilityIdentifier("NativeChat.statusUpdates.pin")
                Button(action: onCollapse) {
                    Image(systemName: "chevron.up")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(.ripul(.textTertiary))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide Status Updates")
                .accessibilityIdentifier("NativeChat.statusUpdates.collapse")
            }

            ForEach(Array(updates.enumerated()), id: \.element.id) { index, update in
                if index > 0 {
                    Rectangle()
                        .fill(Color.ripul(.separator).opacity(0.55))
                        .frame(height: 0.5)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if updates.count > 1 {
                        HStack(spacing: 5) {
                            Text("Update \(index + 1)")
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                                .monospacedDigit()
                            if let nextLabel = update.nextActivityLabel, !nextLabel.isEmpty {
                                Text("·")
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textTertiary))
                                Text(nextLabel)
                                    .font(.ripul(.caption2, weight: .medium))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .lineLimit(1)
                            }
                        }
                    }
                    if !update.content.isEmpty {
                        NativeChatMarkdownBody(content: update.content)
                            .nativeChatRowStateScope("update:\(update.id)")
                            .font(.ripul(.callout))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
        }
        .padding(.leading, 14)
        .padding([.trailing, .vertical], 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.text).opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.ripul(.textTertiary).opacity(0.55))
                .frame(width: 2.5)
                .padding(.vertical, 6)
                .padding(.leading, 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.statusUpdates.content")
    }
}

/// A turn's thinking, drawn as the web's `ThinkingPeer` draws it for the same
/// setting: nothing, a lozenge that opens it, or the whole text under a header.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeThinkingPeerView: View {
    let thinking: String
    let isStreaming: Bool
    let mode: ThinkingDisplayMode
    var surface: NativeThinkingPillButton.Surface = .canvas
    /// Sets every chat's thinking display: the open panel's close button
    /// folds them all, an opened lozenge's pin opens them all.
    let onSetMode: (ThinkingDisplayMode) -> Void

    @NativeRowState("thinking.isExpanded") private var isExpanded: Bool = false

    var body: some View {
        switch mode {
        case .none:
            EmptyView()
        case .folded:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    foldedToggle
                    if isExpanded {
                        Spacer(minLength: 8)
                        pinButton
                    }
                }
                .frame(minHeight: surface == .canvas ? 44 : 0)
                if isExpanded {
                    thinkingPanel(withHeader: false)
                }
            }
        case .open:
            thinkingPanel(withHeader: true)
        }
    }

    /// On an opened lozenge, level with its head: switches to Open, so every
    /// chat's thinking stays open and none needs opening again (Peter, 26
    /// October 2026). It sits where the open panel's close button does, so
    /// the two trade places.
    private var pinButton: some View {
        Button {
            onSetMode(.open)
        } label: {
            Image(systemName: "pin")
                .font(.ripulIcon(size: 11, weight: .semibold))
                .foregroundStyle(.ripul(.textTertiary))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, 10)
        .accessibilityLabel("Keep Thinking Open")
        .accessibilityIdentifier("NativeChat.thinking.pin")
    }

    private var foldedToggle: some View {
        NativeThinkingPillButton(
            stepCount: 1,
            isStreaming: isStreaming,
            isExpanded: isExpanded,
            surface: surface
        ) {
            withAnimation(.easeInOut(duration: 0.18)) {
                isExpanded.toggle()
            }
        }
    }

    /// The text on the web's tint, with its accent bar down the leading edge.
    /// Open adds a header: what it is, and a close button. No length: Peter
    /// found a count irrelevant (26 October 2026).
    private func thinkingPanel(withHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if withHeader {
                HStack(spacing: 6) {
                    statusIcon
                    Text(isStreaming ? "Thinking…" : "Thinking")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.info))
                    Spacer(minLength: 8)
                    Button {
                        onSetMode(.folded)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.ripulIcon(size: 10, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fold Thinking")
                    .accessibilityIdentifier("NativeChat.thinking.fold")
                }
            }
            NativeChatMarkdownBody(content: thinking)
                .nativeChatRowStateScope("thinking")
                .font(.ripul(.callout))
                .foregroundStyle(.ripul(.textSecondary))
        }
        .padding(.leading, 14)
        .padding([.trailing, .vertical], 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.info).opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.ripul(.info))
                .frame(width: 2.5)
                .padding(.vertical, 6)
                .padding(.leading, 3)
        }
        // A container of its own, so the close button keeps its identifier.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.thinking.content")
    }

    @ViewBuilder
    private var statusIcon: some View {
        if isStreaming {
            RenderServerSpinner(color: .ripul(.info), size: 12)
        } else {
            Image(systemName: "brain.head.profile")
                .font(.ripulIcon(size: 11, weight: .semibold))
                .foregroundStyle(.ripul(.info))
        }
    }
}

// MARK: - 4. User Message Row (Quotes, Attachments, Context Tags, Group Avatar, Swipe-to-Reply, Action Lozenges)

@available(iOS 16.0, macOS 14.0, *)
private struct NativeUserMessageRowView: View {
    let message: NativeChatMessage
    let bridge: AgentBridge?
    var presentation: NativeChatPresentationConfig = .default
    let isToolbarOpen: Bool
    let isHighlighted: Bool
    var isPinned: Bool = false
    let onToggleToolbar: () -> Void
    let onReply: (() -> Void)?
    let onScrollToMessage: (String) -> Void
    let onNavigateUserMessage: (String) -> Void
    let onZoomImage: ([NativeChatImageAttachment], Int) -> Void

    private var customBubbleColor: ParsedCSSColor? {
        ParsedCSSColor.parse(presentation.effectiveUserBubbleBackgroundHex)
    }

    private var bubbleRadius: CGFloat {
        presentation.resolvedCornerRadius ?? 10
    }

    @Environment(\.ripulSessionListModel) private var listModel
    @NativeRowState("user.expandedTagId") private var expandedTagId: String? = nil
    /// The pills a tap shows, as this row animates them.
    private var pills = NativeEdgePills()

    private var isAgentOrNotice: Bool {
        message.senderAgent != nil || message.senderNotice != nil
    }

    /// In a room, real people align right with their user avatar and messages from
    /// other chats / agents / notices align left.
    private var isRoomHumanMessage: Bool {
        message.isRoom && !isAgentOrNotice
    }

    private var showsLeadingAvatar: Bool {
        if message.isRoom { return isAgentOrNotice }
        return isAgentOrNotice || (message.isGroupChat && !message.isOwnMessage)
    }

    /// Circular 30pt photo avatars belong strictly to real human participants beside their
    /// bubbles (rooms and shared group chats). Agents and notices identify themselves via
    /// their top-edge cut-in tab instead of floating an icon outside the card.
    private var showsSideHumanAvatar: Bool {
        if message.isRoom { return !isAgentOrNotice }
        return message.isGroupChat && !message.isOwnMessage && !isAgentOrNotice
    }

    /// Clean sender label for the top-edge cut-in tab across rooms, notices, peer agents,
    /// and shared group chats.
    private var resolvedSenderText: String {
        let raw = NativeRoomTabBubbleLayout.cleanSenderLabel(message.senderLabel, isRoom: message.isRoom)
        let resolved = NativeChatSessionListResolver.resolvedSenderLabel(
            raw,
            sender: message.senderAgent,
            listModel: listModel,
            bridge: bridge
        )
        if !resolved.isEmpty { return resolved }
        if let notice = message.senderNotice { return notice.label }
        return ""
    }

    /// Every attributed message (rooms, notices, peer agents, and shared group messages
    /// carrying a sender label) uses the unified top-edge `NativeEdgeCutIn` sender tab.
    private var usesSenderTabLayout: Bool {
        if message.isRoom { return true }
        if isAgentOrNotice { return true }
        if message.isGroupChat && (!message.isOwnMessage || !resolvedSenderText.isEmpty) { return true }
        return false
    }

    /// Only plain un-tabbed solo user bubbles keep the outer vertical cyan bar;
    /// rooms, notices, peer agents, and tabbed group bubbles use clean bordered cards
    /// (quoted reply banners inside keep their cyan bar).
    private var showsBubbleStripe: Bool {
        !message.isRoom && !isAgentOrNotice && !usesSenderTabLayout
    }

    private var showsBubbleAccentTint: Bool {
        !isAgentOrNotice && message.trainyardJob == nil && message.trainyardNotice == nil && message.questionAnswer == nil
    }

    /// A tap on the bubble opens or closes its pills; one that opens them is the
    /// point they grow from, as the edit menu grows from its selection.
    private func toggleToolbar(at location: CGPoint) {
        guard isToolbarOpen || presentation.hasAnyUserBubbleAction else { return }
        pills.set(!isToolbarOpen, from: location.x)
        onToggleToolbar()
    }

    var body: some View {
        VStack(alignment: showsLeadingAvatar ? .leading : .trailing, spacing: 4) {
            if let job = message.trainyardJob {
                trainyardJobRow(job)
            } else if let notice = message.trainyardNotice {
                trainyardNoticeRow(notice)
            } else if let qa = message.questionAnswer {
                questionAnswerRow(qa)
            } else if usesSenderTabLayout, let part = message.part, !part.isFirst {
                partTabBubble(
                    part,
                    leading: showsLeadingAvatar,
                    showsSideAvatar: showsSideHumanAvatar,
                    senderText: resolvedSenderText
                )
            } else if usesSenderTabLayout {
                let senderText = resolvedSenderText
                NativeRoomTabBubbleLayout(
                    alignment: showsLeadingAvatar ? .leading : .trailing,
                    showsSideAvatar: showsSideHumanAvatar,
                    showAvatar: message.part?.isLast ?? true,
                    hasTab: !senderText.isEmpty,
                    forceFullWidth: message.part != nil,
                    bottomPad: message.part.map { $0.isLast ? 10 : 0 } ?? 10
                ) {
                    adaptiveBubbleChrome(leading: showsLeadingAvatar)
                    if showsSideHumanAvatar && (message.part?.isLast ?? true) {
                        NativeParticipantAvatarView(
                            name: senderText.isEmpty ? "Participant" : senderText,
                            avatarUrl: message.avatarUrl,
                            identity: message.senderUserId ?? (senderText.isEmpty ? "Participant" : senderText),
                            size: 30
                        )
                    } else {
                        Color.clear.frame(width: 0, height: 0)
                    }
                    bubbleInnerContent(includeSenderHeader: false, hasSenderTab: !senderText.isEmpty)
                        .contentShape(Rectangle())
                        .nativeRowTap { toggleToolbar(at: $0) }
                    if !senderText.isEmpty {
                        senderCutInTab(senderText: senderText)
                    } else {
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    Spacer(minLength: 44)
                    if let part = message.part { partBubbleCard(part) } else { bubbleCard }
                }
            }
        }
        .modifier(NativeSwipeToReplyModifier(onTrigger: onReply))
        .edgePills(pills, follow: isToolbarOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.userMessage.\(message.id)")
    }

    @ViewBuilder
    private func trainyardJobRow(_ job: NativeTrainyardJobNotice) -> some View {
        let sender = message.senderNotice ?? .trainyard
        let cardOutline: Color = isHighlighted ? Color.ripul(.info) : Color.ripul(.separator)
        NativeTrainyardJobNoticeCard(
            job: job,
            isHighlighted: isHighlighted,
            cornerRadius: bubbleRadius,
            hasTopSenderTab: true,
            onToggleToolbar: { toggleToolbar(at: $0) }
        )
        .overlay(alignment: .topLeading) {
            NativeEdgeCutIn(edge: .top, ground: Color.ripul(.surface), tint: .clear, outline: cardOutline) {
                HStack(spacing: 4) {
                    Image(systemName: sender.symbol)
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(sender.tintColor)
                    Text(sender.label)
                        .font(.ripul(size: 11, weight: .medium))
                        .tracking(0.11)
                        .foregroundStyle(sender.tintColor)
                        .lineLimit(1)
                }
            }
            .opacity(pills.shown ? 0 : 1)
            .animation(pills.shown ? NativeEdgeMetrics.revealSpring : NativeEdgeMetrics.dismissSpring, value: pills.shown)
            .allowsHitTesting(false)
            .padding(.leading, 10)
            .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("NativeChat.senderTab.\(message.id)")
        }
        .overlay(alignment: .topLeading) { edgeActions(from: .leading) }
        .overlay(alignment: .bottomTrailing) { edgeTime }
        .padding(.top, NativeEdgeMetrics.pillHeight / 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func trainyardNoticeRow(_ notice: NativeTrainyardNotice) -> some View {
        let sender = message.senderNotice ?? .trainyard
        let cardOutline: Color = isHighlighted ? Color.ripul(.info) : Color.ripul(.separator)
        NativeTrainyardNoticeCard(
            notice: notice,
            isHighlighted: isHighlighted,
            cornerRadius: bubbleRadius,
            hasTopSenderTab: true,
            onToggleToolbar: { toggleToolbar(at: $0) }
        )
        .overlay(alignment: .topLeading) {
            NativeEdgeCutIn(edge: .top, ground: Color.ripul(.surface), tint: .clear, outline: cardOutline) {
                HStack(spacing: 4) {
                    Image(systemName: sender.symbol)
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(sender.tintColor)
                    Text(sender.label)
                        .font(.ripul(size: 11, weight: .medium))
                        .tracking(0.11)
                        .foregroundStyle(sender.tintColor)
                        .lineLimit(1)
                }
            }
            .opacity(pills.shown ? 0 : 1)
            .animation(pills.shown ? NativeEdgeMetrics.revealSpring : NativeEdgeMetrics.dismissSpring, value: pills.shown)
            .allowsHitTesting(false)
            .padding(.leading, 10)
            .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("NativeChat.senderTab.\(message.id)")
        }
        .overlay(alignment: .topLeading) { edgeActions(from: .leading) }
        .overlay(alignment: .bottomTrailing) { edgeTime }
        .padding(.top, NativeEdgeMetrics.pillHeight / 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func questionAnswerRow(_ qa: NativeQuestionAnswerNotice) -> some View {
        let cardOutline: Color = isHighlighted ? Color.ripul(.info) : Color.ripul(.separator)
        NativeQuestionAnswerNoticeCard(
            notice: qa,
            deliveryStatus: message.deliveryStatus,
            isHighlighted: isHighlighted,
            cornerRadius: bubbleRadius,
            hasTopSenderTab: true,
            onJumpToQuestion: { targetId in onScrollToMessage(targetId) },
            onToggleToolbar: { toggleToolbar(at: $0) }
        )
        .overlay(alignment: .topLeading) {
            NativeEdgeCutIn(edge: .top, ground: Color.ripul(.surface), tint: .clear, outline: cardOutline) {
                HStack(spacing: 4) {
                    Image(systemName: qa.tabSymbol)
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(qa.accentColor)
                    Text(qa.tabLabel)
                        .font(.ripul(size: 11, weight: .medium))
                        .tracking(0.11)
                        .foregroundStyle(qa.accentColor)
                        .lineLimit(1)
                }
            }
            .opacity(pills.shown ? 0 : 1)
            .animation(pills.shown ? NativeEdgeMetrics.revealSpring : NativeEdgeMetrics.dismissSpring, value: pills.shown)
            .allowsHitTesting(false)
            .padding(.leading, 10)
            .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("NativeChat.senderTab.\(message.id)")
        }
        .overlay(alignment: .topLeading) { edgeActions(from: .leading) }
        .overlay(alignment: .bottomTrailing) { edgeTime }
        .padding(.top, NativeEdgeMetrics.pillHeight / 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Top-edge sender tab cut into a card's border, matching the assistant card's
    /// respondent notch (`NativeEdgeCutIn`). Stays in layout when actions open so
    /// short bubbles never shift width, fading out cleanly in step with the pills.
    @ViewBuilder
    private func senderCutInTab(senderText: String) -> some View {
        let customFill = customBubbleColor
        let ground: Color = customFill?.swiftUIColor ?? Color.ripul(.surface)
        let accentTint: Color = (customFill == nil && showsBubbleAccentTint) ? Color.ripul(.accent).opacity(0.08) : .clear
        let labelTint: Color = {
            if let sender = message.senderAgent { return sender.accentColor }
            if let sender = message.senderNotice { return sender.tintColor }
            return Color.ripul(.accent)
        }()
        NativeEdgeCutIn(edge: .top, ground: ground, tint: accentTint, outline: bubbleStroke) {
            HStack(spacing: 4) {
                if let sender = message.senderNotice {
                    Image(systemName: sender.symbol)
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(sender.tintColor)
                } else if let sender = message.senderAgent {
                    NativeChatAgentIcon(sender: sender, sessionList: bridge?.sessionList, size: 11)
                        .frame(width: 13, height: 13)
                } else if message.isVoice {
                    Image(systemName: "waveform")
                        .font(.ripulIcon(size: 10, weight: .semibold))
                        .foregroundStyle(labelTint)
                }
                Text(senderText)
                    .font(.ripul(size: 11, weight: .medium))
                    .tracking(0.11)
                    .foregroundStyle(labelTint)
                    .lineLimit(1)
            }
        }
        .opacity(pills.shown ? 0 : 1)
        .animation(pills.shown ? NativeEdgeMetrics.revealSpring : NativeEdgeMetrics.dismissSpring, value: pills.shown)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("NativeChat.senderTab.\(message.id)")
    }

    @ViewBuilder
    private func adaptiveBubbleChrome(leading: Bool) -> some View {
        if let part = message.part {
            // The first part of a split message (`splitTallMessages`): square below, and drawn
            // on through the list's gap to the next part.
            NativeMessagePartChrome(first: true, last: part.isLast, stroke: bubbleStroke,
                                    lineWidth: isHighlighted ? 2 : 1, stripeLeading: leading,
                                    showsStripe: showsBubbleStripe, showsAccentTint: showsBubbleAccentTint)
                .padding(.bottom, part.isLast ? 0 : -(10 + 2))
                .mask(Rectangle().padding(.bottom, part.isLast ? 0 : -(10 + 1)))
                .overlay(alignment: leading ? .topLeading : .topTrailing) { edgeActions(from: leading ? .leading : .trailing) }
                .contentShape(Rectangle())
                .nativeRowTap { toggleToolbar(at: $0) }
        } else {
            wholeAdaptiveBubbleChrome(leading: leading)
        }
    }

    /// A later part of a split tabbed message (`splitTallMessages`): aligns flush with
    /// `NativeRoomTabBubbleLayout` across rooms, shared chats, notices, and peer agents.
    private func partTabBubble(
        _ part: NativeChatMessagePart,
        leading: Bool,
        showsSideAvatar: Bool,
        senderText: String
    ) -> some View {
        let gap: CGFloat = 10
        let content = bubbleInnerContent(includeSenderHeader: false, hasSenderTab: !senderText.isEmpty)
            .padding(.horizontal, 12)
            .padding(.bottom, part.isLast ? 10 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                NativeMessagePartChrome(first: false, last: part.isLast, stroke: bubbleStroke,
                                        lineWidth: isHighlighted ? 2 : 1, stripeLeading: leading,
                                        showsStripe: false, showsAccentTint: showsBubbleAccentTint)
                    .padding(.top, -2)
                    .padding(.bottom, part.isLast ? 0 : -(gap + 2))
                    .mask(Rectangle().padding(.bottom, part.isLast ? 0 : -(gap + 1)))
            }
            .overlay(alignment: leading ? .topLeading : .topTrailing) { edgeActions(from: leading ? .leading : .trailing) }
            .overlay(alignment: leading ? .topTrailing : .topLeading) {
                if part.isFirst && isPinned && !pills.shown {
                    NativePinnedBubbleBadge()
                        .padding(leading ? .trailing : .leading, 10)
                        .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
                }
            }
            .overlay(alignment: .bottomTrailing) { if part.isLast { edgeTime } }
            .contentShape(Rectangle())
            .nativeRowTap { toggleToolbar(at: $0) }

        return Group {
            if showsSideAvatar && !leading {
                HStack(alignment: .bottom, spacing: 8) {
                    content
                        .padding(.leading, 36)
                    if part.isLast {
                        NativeParticipantAvatarView(
                            name: senderText.isEmpty ? "Participant" : senderText,
                            avatarUrl: message.avatarUrl,
                            identity: message.senderUserId ?? (senderText.isEmpty ? "Participant" : senderText),
                            size: 30
                        )
                    } else {
                        Color.clear.frame(width: 30, height: 1)
                    }
                }
            } else if showsSideAvatar && leading {
                HStack(alignment: .bottom, spacing: 8) {
                    if part.isLast {
                        NativeParticipantAvatarView(
                            name: senderText.isEmpty ? "Participant" : senderText,
                            avatarUrl: message.avatarUrl,
                            identity: message.senderUserId ?? (senderText.isEmpty ? "Participant" : senderText),
                            size: 30
                        )
                    } else {
                        Color.clear.frame(width: 30, height: 1)
                    }
                    content
                        .padding(.trailing, 36)
                }
            } else if !leading {
                content
                    .padding(.leading, 36)
            } else {
                content
            }
        }
    }

    private func wholeAdaptiveBubbleChrome(leading: Bool) -> some View {
        NativeAdaptiveBubbleChromeView(
            leading: leading,
            showsStripe: showsBubbleStripe && customBubbleColor == nil,
            showsAccentTint: showsBubbleAccentTint && customBubbleColor == nil,
            stroke: bubbleStroke,
            lineWidth: isHighlighted ? 2 : 1,
            customFill: customBubbleColor?.swiftUIColor,
            cornerRadius: bubbleRadius
        )
        // Anchor tap-revealed actions on the bubble's own edge so short bubbles
        // never push them off the screen.
        .overlay(alignment: leading ? .topLeading : .topTrailing) { edgeActions(from: leading ? .leading : .trailing) }
        .overlay(alignment: leading ? .topTrailing : .topLeading) {
            if isPinned && !pills.shown {
                NativePinnedBubbleBadge()
                    .padding(leading ? .trailing : .leading, 10)
                    .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
            }
        }
        .overlay(alignment: .bottomTrailing) { edgeTime }
        .contentShape(RoundedRectangle(cornerRadius: bubbleRadius, style: .continuous))
        .nativeRowTap { toggleToolbar(at: $0) }
    }

    private var bubbleCard: some View {
        let customFill = customBubbleColor
        let showsStripe = showsBubbleStripe && customFill == nil
        return HStack(spacing: 0) {
            if showsStripe && showsLeadingAvatar {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.ripul(.accent).opacity(0.75))
                    .frame(width: 3)
                    .padding(.vertical, 5)
                    .padding(.leading, 3)
            }

            bubbleInnerContent(includeSenderHeader: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

            if showsStripe && !showsLeadingAvatar {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.ripul(.accent))
                    .frame(width: 3)
                    .padding(.vertical, 5)
                    .padding(.trailing, 3)
            }
        }
        .background {
            if let customFill {
                RoundedRectangle(cornerRadius: bubbleRadius, style: .continuous)
                    .fill(customFill.swiftUIColor)
            } else {
                RoundedRectangle(cornerRadius: bubbleRadius, style: .continuous)
                    .fill(Color.ripul(.surface))
                    .overlay(
                        RoundedRectangle(cornerRadius: bubbleRadius, style: .continuous)
                            .fill(Color.ripul(.accent).opacity(0.08))
                    )
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: bubbleRadius, style: .continuous)
                .strokeBorder(bubbleStroke, lineWidth: isHighlighted ? 2 : 1)
        )
        // What a tap reveals, on the bubble's edges as the web chat has them:
        // over the bubble, so it never moves. Anchored at its right, running left
        // past a short bubble rather than squeezing into it.
        .overlay(alignment: .topTrailing) { edgeActions(from: .trailing) }
        .overlay(alignment: .bottomTrailing) { edgeTime }
        .contentShape(RoundedRectangle(cornerRadius: bubbleRadius, style: .continuous))
        .nativeRowTap { toggleToolbar(at: $0) }
    }

    /// One part of a split message (`splitTallMessages`): the bubble's top corners on the
    /// first part, its bottom corners on the last, and between parts the bubble drawn on
    /// through the list's gap below, so the parts read as one bubble. Only plain-text
    /// messages are split, so a part's content is its text.
    private func partBubbleCard(_ part: NativeChatMessagePart) -> some View {
        // The list's gap between rows (`NativeChatListScroller.rowSpacing`, iOS only).
        let gap: CGFloat = 10
        let trailingInset: CGFloat = showsBubbleStripe ? 15 : 12
        return bubbleInnerContent(includeSenderHeader: part.isFirst)
            .padding(.leading, 12)
            .padding(.trailing, trailingInset)
            .padding(.top, part.isFirst ? 10 : 0)
            .padding(.bottom, part.isLast ? 10 : 0)
            .background(alignment: .top) {
                NativeMessagePartChrome(first: part.isFirst, last: part.isLast,
                                        stroke: bubbleStroke, lineWidth: isHighlighted ? 2 : 1,
                                        showsStripe: showsBubbleStripe, showsAccentTint: showsBubbleAccentTint)
                    .padding(.top, part.isFirst ? 0 : -2)
                    .padding(.bottom, part.isLast ? 0 : -(gap + 2))
                    // A point into the next part: rows land on fractional points, and stopping
                    // at the gap left a hairline of background at the join (Test iPhone 12).
                    .mask(Rectangle().padding(.bottom, part.isLast ? 0 : -(gap + 1)))
            }
            .overlay(alignment: .topTrailing) { edgeActions(from: .trailing) }
            .overlay(alignment: .bottomTrailing) { if part.isLast { edgeTime } }
            .contentShape(Rectangle())
            .nativeRowTap { toggleToolbar(at: $0) }
    }

    private var bubbleStroke: Color {
        isHighlighted ? Color.ripul(.info) : Color.ripul(.separator)
    }

    /// The actions on the bubble's top edge, at their own width from one side.
    /// Only the pills come and go, so they grow about their own span.
    private func edgeActions(from side: HorizontalEdge) -> some View {
        ZStack {
            if pills.mounted {
                HStack(spacing: 6) { userActions }
                    .fixedSize()
                    .edgePillsReveal(pills)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("NativeChat.userToolbar.\(message.id)")
            }
        }
        .padding(side == .leading ? .leading : .trailing, 10)
        // Centred on the top edge. An overlay's alignment guides do not reach what
        // it shows behind an `if`, so it is moved by half a pill instead. A later part of a
        // split message (`splitTallMessages`) has the part above over its top edge, which
        // would cover half the pills, so there they sit just inside it.
        .offset(y: message.part.map { !$0.isFirst } ?? false ? 6 : -NativeEdgeMetrics.pillHeight / 2)
    }

    @ViewBuilder
    private var edgeTime: some View {
        if pills.shown && message.timestamp > 0 && presentation.allowsBubbleAction("time") {
            NativeEdgeTime(timestamp: message.timestamp, ground: Color.ripul(.surface),
                           tint: showsBubbleAccentTint ? Color.ripul(.accent).opacity(0.08) : .clear,
                           outline: bubbleStroke)
        }
    }

    @ViewBuilder
    private func bubbleInnerContent(includeSenderHeader: Bool, hasSenderTab: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if includeSenderHeader, showsLeadingAvatar, let sender = message.senderLabel, !sender.isEmpty {
                Text(sender)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.accent))
            } else if let sender = message.senderLabel, !sender.isEmpty, message.isGroupChat, !usesSenderTabLayout {
                HStack(spacing: 4) {
                    Text(sender)
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    if message.isVoice {
                        Image(systemName: "waveform")
                            .font(.ripulIcon(size: 10))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            } else if message.isVoice && !hasSenderTab {
                HStack(spacing: 4) {
                    Image(systemName: "waveform")
                        .font(.ripulIcon(size: 10))
                    Text("Voice")
                        .font(.ripul(.caption2, weight: .medium))
                }
                .foregroundStyle(.ripul(.textSecondary))
            }

            // Quoted reply banner
            if let quote = message.replyQuote {
                Button {
                    onScrollToMessage(quote.correlationId)
                } label: {
                    HStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.ripul(.accent))
                            .frame(width: 3)
                            .padding(.vertical, 3)
                            .padding(.leading, 3)
                        VStack(alignment: .leading, spacing: 2) {
                            if let sender = quote.senderDisplayName, !sender.isEmpty {
                                Text(sender)
                                    .font(.ripul(.caption2, weight: .semibold))
                                    .foregroundStyle(.ripul(.accent))
                            }
                            Text(quote.excerpt)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        Spacer(minLength: 0)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.ripul(.text).opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("NativeChat.replyQuote.\(quote.correlationId)")
            }

            // Image attachments
            if !message.imageAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(message.imageAttachments.enumerated()), id: \.element.id) { index, img in
                            NativeChatAttachmentThumbnail(attachment: img) {
                                onZoomImage(message.imageAttachments, index)
                            }
                        }
                    }
                }
            }

            // File attachments
            if !message.fileAttachments.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(message.fileAttachments) { file in
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .font(.ripulIcon(size: 12))
                                .foregroundStyle(.ripul(.accent))
                            Text(file.name)
                                .font(.ripul(.caption, weight: .medium))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(1)
                            if let bytes = file.sizeBytes, bytes > 0 {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                                    .font(.ripul(.caption2))
                                    .foregroundStyle(.ripul(.textTertiary))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.ripul(.text).opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }

            // Context tag pills
            if !message.contextTags.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(message.contextTags) { tag in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        expandedTagId = expandedTagId == tag.id ? nil : tag.id
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: contextTagSymbol(tag.tagName))
                                            .font(.ripulIcon(size: 10))
                                            .ripulEvenIcon()
                                        Text(contextTagDisplayLabel(tag))
                                            .font(.ripul(.caption2, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.ripul(.text).opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if let activeId = expandedTagId,
                       let tag = message.contextTags.first(where: { $0.id == activeId }),
                       !tag.content.isEmpty {
                        Text(tag.content)
                            .font(.ripul(.caption2, family: .code))
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(8)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.ripul(.text).opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }

            // Message prose
            if !message.content.isEmpty {
                if customBubbleColor?.prefersLightText == true {
                    NativeChatMarkdownBody(content: message.content, contextMentions: true)
                        .equatable()
                        .environment(\.colorScheme, .dark)
                } else {
                    NativeChatMarkdownBody(content: message.content, contextMentions: true)
                        .equatable()
                }
            }

            // Context picked in the composer, after the words as on the web
            ForEach(message.contextAttachments) { attachment in
                NativeContextAttachmentCard(attachment: attachment)
                    .nativeChatRowStateScope("contextAttachment:\(attachment.id)")
            }

            // In a room: a line per agent the message asked, with Pause, Play and Stop.
            if !message.roomAgents.isEmpty, let bridge {
                NativeRoomAgentLinesView(lines: message.roomAgents, chatId: message.chatId, bridge: bridge)
            } else if let status = message.deliveryStatus, !status.isEmpty {
                // Agent / scheduled delivery status caption
                Text(status)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            #if os(iOS)
            if let topicId = message.filedTopicId, let topicTitle = message.filedTopicTitle, let bridge {
                Button {
                    let roomChatId = bridge.canonicalHostChatId(for: message.chatId) ?? message.chatId ?? ""
                    let req = QuestionThreadOpenRequest(
                        chatId: roomChatId,
                        questionId: "",
                        title: topicTitle,
                        question: "",
                        threadId: topicId
                    )
                    if !bridge.roomTopics.openTopic(req) {
                        QuestionThreadWindow.show(bridge: bridge, request: req)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.ripulIcon(.caption2))
                        Text("Filed to \(topicTitle)")
                            .font(.ripul(.caption, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.ripulIcon(.caption2, weight: .semibold))
                    }
                    .foregroundStyle(.ripul(.accent))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.ripul(.accent).opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("NativeChat.filedTopicPill")
            }
            #endif
        }
    }

    /// What a tap on the bubble reveals on its top edge.
    @ViewBuilder
    private var userActions: some View {
        // A part's actions are its whole message's (`splitTallMessages`).
        NativeMessageActions(
            message: message.wholeMessage,
            bridge: bridge,
            includesSpeech: message.senderAgent != nil,
            presentation: presentation,
            onReply: onReply
        )

        if message.senderAgent == nil && presentation.userMessageNavigation {
            NativeBubbleActionLozenge(
                title: nil,
                systemImage: "chevron.up",
                accessibilityLabel: "Previous user message"
            ) {
                onNavigateUserMessage("up")
            }

            NativeBubbleActionLozenge(
                title: nil,
                systemImage: "chevron.down",
                accessibilityLabel: "Next user message"
            ) {
                onNavigateUserMessage("down")
            }
        }
    }

    private func contextTagSymbol(_ tagName: String) -> String {
        switch tagName {
        case "ide_opened_file": return "doc.text"
        case "ide_selection": return "selection.pin.in.out"
        case "context": return "link"
        default: return "info.circle"
        }
    }

    private func contextTagDisplayLabel(_ tag: NativeContextTag) -> String {
        switch tag.tagName {
        case "ide_opened_file":
            let path = tag.content.trimmingCharacters(in: .whitespacesAndNewlines)
            let last = (path as NSString).lastPathComponent
            return last.isEmpty ? "Opened file" : last
        case "ide_selection":
            return "Selection"
        default:
            return tag.label
        }
    }
}

/// A context attachment sent with a user message: its title and source until
/// tapped, then what was attached. The web's `ComposerContextAttachments` card.
struct NativeContextAttachmentCard: View {
    let attachment: NativeContextAttachment

    @NativeRowState("contextAttachment.isExpanded") private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: attachment.icon.systemImage)
                        .font(.ripulIcon(size: 16))
                        .foregroundStyle(attachment.icon == .instructions ? .ripul(.accent) : .ripul(.textSecondary))
                        .frame(width: 34, height: 34)
                        .background(Color.ripul(.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.title)
                            .font(.ripul(.subheadline, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                        if !attachment.source.isEmpty {
                            Text(attachment.source)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.ripulIcon(size: 12, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Shown" : "Hidden")
            .accessibilityHint("Shows or hides what was attached")

            if isExpanded {
                Rectangle()
                    .fill(.ripul(.separator))
                    .frame(height: 1)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(attachment.scope)
                        Spacer(minLength: 0)
                        Text("Captured \(attachment.capturedLabel)")
                    }
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    Text(attachment.content.isEmpty ? "No text was included with this attachment." : attachment.content)
                        .font(.ripul(.footnote))
                        .foregroundStyle(.ripul(.text))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
            }
        }
        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.ripul(.separator), lineWidth: 1)
        )
        // A tap in the card is the card's, not the bubble's (the web stops it too).
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.contextAttachment")
    }
}

// MARK: - 5. Assistant Message & Interactive Question Row

@available(iOS 16.0, macOS 14.0, *)
private struct NativeAssistantMessageRowView: View {
    let message: NativeChatMessage
    let store: NativeChatMessageStore
    let bridge: AgentBridge?
    var presentation: NativeChatPresentationConfig = .default
    let isToolbarOpen: Bool
    let isHighlighted: Bool
    var isPinned: Bool = false
    let thinkingMode: ThinkingDisplayMode
    var isWorkingImages: Bool = false
    var isWorkingUpdate: Bool = false
    let onSetThinkingMode: (ThinkingDisplayMode) -> Void
    var onSetWorkingImagesMode: (ThinkingDisplayMode) -> Void = { _ in }
    var onSetStatusUpdatesMode: (ThinkingDisplayMode) -> Void = { _ in }
    let onToggleToolbar: () -> Void
    let onReply: (() -> Void)?
    let onZoomImage: ([NativeChatImageAttachment], Int) -> Void
    var onOpenCompare: (([NativeChatImageAttachment], Int) -> Void)? = nil

    private var canvasGround: Color {
        Color(cssColor: presentation.effectiveCanvasBackgroundHex) ?? Color.ripul(.canvas)
    }

    private var resolvedCardGround: Color {
        Color(cssColor: presentation.panelBackgroundColor) ?? Self.cardGround
    }

    private var cardRadius: CGFloat {
        presentation.resolvedCornerRadius ?? 8
    }

    private var canRevealRespondentMeta: Bool {
        presentation.respondentLabelMode == .model && message.respondent != nil
    }

    @NativeRowState("assistant.showRespondentMeta") private var showRespondentMeta = false
    @NativeRowState("assistant.selectedTabIndex") private var selectedTabIndex = 0
    @State private var metaCopiedFeedback = false
    @State private var actionCopiedFeedback = false
    @NativeRowState("assistant.multiSelectedValues") private var multiSelectedValues: Set<String> = []
    @NativeRowState("assistant.selectedDate", affectsHeight: false) private var selectedDate: Date = Date()
    @State private var passwordText: String = ""
    @State private var passwordProblem: String?
    /// The pills a tap shows, as this row animates them.
    private var pills = NativeEdgePills()

    /// A tap on the card opens or closes its pills; one that opens them is the point
    /// they grow from, as the edit menu grows from its selection.
    private func toggleToolbar(at location: CGPoint) {
        guard isToolbarOpen || presentation.hasAnyAssistantBubbleAction || canRevealRespondentMeta else { return }
        pills.set(!isToolbarOpen, from: location.x)
        onToggleToolbar()
    }

    private var effectiveTabs: [NativeMessageTab] {
        if !message.tabs.isEmpty { return message.tabs }
        return message.askUser?.tabs ?? []
    }

    private var effectiveTable: NativeMessageTable? {
        message.table ?? message.askUser?.table
    }

    private var isHighContext: Bool {
        presentation.respondentLabelMode == .model && (message.respondent?.contextPercent ?? 0) >= 90
    }

    /// This turn's thinking, unless the setting or presentation hides it.
    private var shownThinking: String? {
        guard !presentation.hidesThinking, thinkingMode != .none, let thinking = message.thinking, !thinking.isEmpty else { return nil }
        return thinking
    }

    private var isMediaOnly: Bool {
        (!message.imageAttachments.isEmpty || !message.videoAttachments.isEmpty)
            && message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (message.askUser?.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && (message.askUser?.options.isEmpty ?? true)
            && shownThinking == nil
            && effectiveTable == nil
            && effectiveTabs.isEmpty
    }

    var body: some View {
        if isMediaOnly {
            VStack(alignment: .leading, spacing: 6) {
                if isWorkingImages {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.stack")
                            .font(.ripulIcon(size: 11, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                        Text(message.imageAttachments.count > 1 ? "Working screenshots" : "Working screenshot")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                        Spacer(minLength: 8)
                        Button {
                            onSetWorkingImagesMode(.folded)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.ripulIcon(size: 10, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fold Working Screenshots")
                        .accessibilityIdentifier("NativeChat.workingImages.fold")
                    }
                    .padding(.horizontal, 2)
                }
                ForEach(message.videoAttachments) { NativeChatVideoView(attachment: $0) }
                NativeAssistantImagesView(
                    attachments: message.imageAttachments,
                    onZoomImage: onZoomImage,
                    onOpenCompare: onOpenCompare
                )
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("NativeChat.assistantMessage.\(message.id)")
        } else {
            cardBody
        }
    }

    private var cardBody: some View {
        let part = message.part
        let isFirstPart = part?.isFirst ?? true
        let isLastPart = part?.isLast ?? true
        let gap: CGFloat = 10
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 10) {
                if isFirstPart && isWorkingUpdate {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble")
                            .font(.ripulIcon(size: 11, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                        Text("Status update")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                        Spacer(minLength: 8)
                        Button {
                            onSetStatusUpdatesMode(.folded)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.ripulIcon(size: 10, weight: .semibold))
                                .foregroundStyle(.ripul(.textTertiary))
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fold Status Updates")
                        .accessibilityIdentifier("NativeChat.statusUpdates.fold")
                    }
                }

                // Expandable turn metadata panel (opened via respondent lozenge in toolbar or top notch; 'model' mode only)
                if isFirstPart, showRespondentMeta, canRevealRespondentMeta, let resp = message.respondent {
                    respondentMetadataPanel(resp)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // This turn's thinking, drawn as the setting says
                if let thinking = shownThinking {
                    NativeThinkingPeerView(
                        thinking: thinking,
                        isStreaming: message.isThinkingStreaming,
                        mode: thinkingMode,
                        surface: .embedded,
                        onSetMode: onSetThinkingMode
                    )
                }

                if message.askUser?.hasRecordedAnswer != true {
                    structuredMessageTabs
                }

                // Main prose or Interactive Question
                if let ask = message.askUser {
                    if ask.hasRecordedAnswer {
                        NativeAnsweredQuestionView(ask: ask, messageId: message.id) {
                            structuredMessageTabs
                            if let table = effectiveTable {
                                NativeChatStructuredTableView(table: table, options: [], disabled: true) { _ in }
                            }
                        }
                    } else {
                        interactiveQuestionSection(ask)
                    }
                } else if !message.content.isEmpty {
                    NativeChatMarkdownBody(content: message.content, streamsByBlock: part == nil)
                        .equatable()
                        .nativeChatRowStateScope("content")
                } else if shownThinking == nil && effectiveTable == nil && message.imageAttachments.isEmpty && message.videoAttachments.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle")
                            .font(.ripulIcon(.caption2))
                            .foregroundStyle(.ripul(.textTertiary))
                        Text(message.label ?? message.method ?? "Assistant")
                            .font(.ripul(.footnote, weight: .medium))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }

                // Answered questions keep their table with the original context.
                if let table = effectiveTable, message.askUser?.hasRecordedAnswer != true {
                    NativeChatStructuredTableView(table: table, options: message.askUser?.options ?? [],
                                                  disabled: (message.askUser?.completed ?? false) || (message.askUser?.submitting ?? false)) { option in
                        if let ask = message.askUser { selectOption(option, ask: ask) }
                    }
                }

                ForEach(message.videoAttachments) { NativeChatVideoView(attachment: $0) }

                // Attached / generated images
                if !message.imageAttachments.isEmpty {
                    NativeAssistantImagesView(
                        attachments: message.imageAttachments,
                        onZoomImage: onZoomImage,
                        onOpenCompare: onOpenCompare
                    )
                }

                if let speech = message.speech, let call = message.toolCall?.detail {
                    NativeChatSpeechDeliveryView(speech: speech, call: call, chatId: message.chatId, bridge: bridge)
                }

                // Words that went back to another agent as its reply say so: in the
                // chat they look like an answer to whoever is reading.
                if let status = message.deliveryStatus, !status.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "arrowshape.turn.up.right")
                            .font(.ripulIcon(size: 10))
                        Text(status)
                            .font(.ripul(.caption))
                    }
                    .foregroundStyle(.ripul(.textSecondary))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("NativeChat.assistantDeliveryStatus.\(message.id)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, isFirstPart ? (presentation.respondentLabelMode == .hidden ? 10 : 14) : 0)
            .padding(.bottom, isLastPart ? 10 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                if let part {
                    NativeAssistantPartChrome(
                        first: part.isFirst,
                        last: part.isLast,
                        cornerRadius: cardRadius,
                        fill: resolvedCardGround,
                        stroke: cardStroke,
                        lineWidth: isHighlighted ? 2 : 1
                    )
                    .padding(.top, part.isFirst ? 0 : -2)
                    .padding(.bottom, part.isLast ? 0 : -(gap + 2))
                    .mask(Rectangle().padding(.bottom, part.isLast ? 0 : -(gap + 1)))
                } else {
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .fill(resolvedCardGround)
                        .overlay(
                            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                .strokeBorder(cardStroke, lineWidth: isHighlighted ? 2 : 1)
                        )
                }
            }
            // The respondent label, and what a tap reveals, on the card's edges as
            // the web chat has them: over the card, so it never moves.
            .overlay(alignment: .top) {
                NativeEdgeActions(
                    mounted: pills.mounted,
                    shown: pills.shown,
                    tapX: pills.tapX,
                    fullLabelHeadroom: fullLabelHeadroom
                ) {
                    if !isFirstPart || presentation.respondentLabelMode == .hidden {
                        EmptyView()
                    } else if pills.shown || (showRespondentMeta && canRevealRespondentMeta) {
                        respondentActionLozenge
                    } else {
                        respondentNotchLabel
                    }
                } actions: { compact in
                    assistantActions(compact: compact)
                }
                .offset(y: isFirstPart ? 0 : 6)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("NativeChat.assistantToolbar.\(message.id)")
            }
            .overlay(alignment: .topTrailing) {
                if isFirstPart && isPinned && !pills.shown {
                    NativePinnedBubbleBadge()
                        .padding(.trailing, 10)
                        .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isLastPart && pills.shown && message.timestamp > 0 && presentation.allowsBubbleAction("time") {
                    NativeEdgeTime(timestamp: message.timestamp, ground: canvasGround,
                                   tint: resolvedCardGround, outline: cardStroke)
                }
            }
            .padding(.top, (!isFirstPart || presentation.respondentLabelMode == .hidden) ? 0 : NativeEdgeMetrics.pillHeight / 2)
            .contentShape(part != nil ? AnyShape(Rectangle()) : AnyShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous)))
            .nativeRowTap { toggleToolbar(at: $0) }
        }
        .modifier(NativeSwipeToReplyModifier(onTrigger: presentation.allowsBubbleAction("reply") ? onReply : nil))
        .edgePills(pills, follow: isToolbarOpen)
        .onAppear {
            if let answered = message.askUser?.selectedValues, !answered.isEmpty {
                multiSelectedValues = Set(answered)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.assistantMessage.\(message.id)")
    }

    @ViewBuilder
    private var structuredMessageTabs: some View {
        if !effectiveTabs.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(effectiveTabs.enumerated()), id: \.offset) { idx, tab in
                        Button {
                            selectedTabIndex = idx
                        } label: {
                            Text(tab.label)
                                .font(.ripul(.caption, weight: selectedTabIndex == idx ? .semibold : .regular))
                                .foregroundStyle(selectedTabIndex == idx ? Color.ripul(.text) : Color.ripul(.textSecondary))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .fill(selectedTabIndex == idx ? Color.ripul(.accent).opacity(0.18) : Color.ripul(.text).opacity(0.05))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let clampedIdx = min(max(0, selectedTabIndex), effectiveTabs.count - 1)
            let activeTab = effectiveTabs[clampedIdx]
            if activeTab.markdown {
                NativeChatMarkdownBody(content: activeTab.content, streamsByBlock: true)
                    .equatable()
                    .nativeChatRowStateScope("tab:\(clampedIdx)")
            } else {
                NativeToolCodeBlock(text: activeTab.content, title: activeTab.label, syntax: .automatic)
                    .nativeChatRowStateScope("tab:\(clampedIdx)")
            }
        }
    }

    @ViewBuilder
    private var respondentNotchLabel: some View {
        let isCustom = presentation.respondentLabelMode == .custom
        let resp = message.respondent
        let identity = isCustom ? nil : ModelIdentity.resolve(modelId: resp?.modelId ?? resp?.label ?? message.senderLabel)
        let label = isCustom
            ? (presentation.respondentLabelText ?? "Assistant")
            : (resp?.label ?? identity?.label ?? message.senderLabel ?? "Assistant")
        let glyph: String? = isCustom
            ? presentation.respondentLabelIcon
            : (identity?.glyph ?? resp?.icon ?? "✦")
        let tintColor = isCustom
            ? (Color(cssColor: presentation.respondentLabelColor) ?? Color.ripul(.textSecondary))
            : (identity?.color ?? Color.ripul(.textSecondary))

        // At rest, the web chat's compact label: cut into the card's top edge in
        // the card's own fill, only its raised half outlined, in the card's border
        // colour. A patch of the page's colour cut a square hole into the card
        // instead (Peter, 27 Oct 2026). A tap on the card opens it into the pill.
        NativeEdgeCutIn(edge: .top, ground: canvasGround, tint: resolvedCardGround, outline: cardStroke) {
            HStack(spacing: 4) {
                if let glyph, !glyph.isEmpty {
                    respondentGlyph(glyph, size: 10, tint: tintColor)
                } else if message.askUser?.submitting == true && message.askUser?.completed != true {
                    respondentGlyph("", size: 10, tint: tintColor)
                }
                Text(label)
                    .font(.ripul(size: 11, weight: .medium))
                    .tracking(0.11)
                    .foregroundStyle(tintColor)
                    .lineLimit(1)
                if !isCustom, let pct = resp?.contextPercent, pct >= 90 {
                    Text("\(pct)%")
                        .font(.ripul(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.ripul(.danger))
                }
            }
        }
        .transition(NativeEdgeMetrics.replacedByPills)
        .accessibilityIdentifier("NativeChat.respondentNotch.\(message.id)")
    }

    /// The card's fill, over the chat's canvas.
    private static var cardGround: Color { Color.ripul(.text).opacity(0.055) }

    /// Sending replaces the glyph in the existing edge overlay. Neither the
    /// label nor the card changes size while the answer is being delivered.
    private func respondentGlyph(_ glyph: String, size: CGFloat, tint: Color) -> some View {
        ZStack {
            if let ask = message.askUser, ask.submitting && !ask.completed {
                RenderServerSpinner(color: tint, size: 12)
                    .accessibilityLabel("Sending answer")
                    .accessibilityIdentifier("NativeChat.askUser.sending.\(message.id)")
            } else {
                Text(glyph)
                    .font(.ripul(size: size, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 14, height: 14)
    }

    /// The card's border: the cut-ins on its edges are outlined in it too.
    private var cardStroke: Color {
        isHighlighted ? Color.ripul(.info)
            : isHighContext ? Color.ripul(.danger).opacity(0.6)
            : Color.ripul(.separator)
    }

    @ViewBuilder
    private var respondentActionLozenge: some View {
        let isCustom = presentation.respondentLabelMode == .custom
        let resp = message.respondent
        let identity = isCustom ? nil : ModelIdentity.resolve(modelId: resp?.modelId ?? resp?.label ?? message.senderLabel)
        let label = isCustom
            ? (presentation.respondentLabelText ?? "Assistant")
            : (resp?.label ?? identity?.label ?? message.senderLabel ?? "Assistant")
        let glyph: String? = isCustom
            ? presentation.respondentLabelIcon
            : (identity?.glyph ?? resp?.icon ?? "✦")
        let tintColor = isCustom
            ? (Color(cssColor: presentation.respondentLabelColor) ?? Color.ripul(.textSecondary))
            : (identity?.color ?? Color.ripul(.textSecondary))
        let revealable = canRevealRespondentMeta

        // Opened, the web chat's full pill: the family's height, in the model's
        // colour, with a chevron when the turn's details can be shown. Glass, like
        // the actions beside it, from iOS 26 and macOS 26; outlined before that.
        Button {
            if revealable {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showRespondentMeta.toggle()
                }
            }
        } label: {
            HStack(spacing: 4) {
                if let glyph, !glyph.isEmpty {
                    respondentGlyph(glyph, size: 12, tint: tintColor)
                } else if message.askUser?.submitting == true && message.askUser?.completed != true {
                    respondentGlyph("", size: 12, tint: tintColor)
                }
                Text(label)
                    .font(.ripul(size: 12, weight: .semibold))
                    .tracking(0.24)
                    .foregroundStyle(tintColor)
                    .lineLimit(1)
                // Only when it calls for attention, as the web's pill shows none:
                // with it, the actions no longer fit beside the pill on a phone.
                if !isCustom, let pct = resp?.contextPercent, pct >= 75 {
                    Text("\(pct)%")
                        .font(.ripul(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(pct >= 90 ? Color.ripul(.danger) : Color.ripul(.warning))
                }
                if revealable {
                    Image(systemName: showRespondentMeta ? "chevron.up" : "chevron.down")
                        .font(.ripulIcon(size: 8, weight: .bold))
                        .foregroundStyle(tintColor.opacity(0.7))
                }
            }
            .padding(.leading, 7)
            .padding(.trailing, 8)
            .frame(height: NativeEdgeMetrics.pillHeight)
            .modifier(NativeEdgePillSurface(
                outline: (isCustom ? Color(cssColor: presentation.respondentLabelColor)?.opacity(0.45) : identity.map { $0.color.opacity(showRespondentMeta ? 0.6 : 0.4) }) ?? Color.ripul(.separator) // theme-mapping: the outline it had, moved into NativeEdgePillSurface
            ))
        }
        .buttonStyle(NativeEdgePillButtonStyle())
        .transition(NativeEdgeMetrics.reveal(from: pills.tapX))
        .accessibilityIdentifier("NativeChat.respondentLozenge.\(message.id)")
    }

    private func respondentMetadataPanel(_ resp: NativeRespondentInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let modelId = resp.modelId, !modelId.isEmpty {
                metaRow(label: "Model", value: modelId, monospaced: true)
            }
            if let provider = resp.provider, !provider.isEmpty {
                metaRow(label: "Provider", value: provider)
            }
            if let ctx = resp.contextTokens {
                let winText = resp.contextWindow.map { " / \($0.formatted())" } ?? ""
                let pctText = resp.contextPercent.map { " (\($0)%)" } ?? ""
                metaRow(label: "Context", value: "\(ctx.formatted())\(winText) tokens\(pctText)", monospaced: true)
            }
            if let inp = resp.inputTokens, let out = resp.outputTokens {
                metaRow(label: "Tokens", value: "\(inp.formatted()) in · \(out.formatted()) out", monospaced: true)
            }
            if let cacheR = resp.cacheReadTokens, cacheR > 0 {
                let cacheW = resp.cacheWriteTokens ?? 0
                metaRow(label: "Cache", value: "\(cacheR.formatted()) read · \(cacheW.formatted()) write", monospaced: true)
            }
            if let tools = resp.toolCallCount, tools > 0 {
                metaRow(label: "Tool calls", value: "\(tools)", monospaced: true)
            }
            if let ms = resp.durationMs, ms > 0 {
                let secs = String(format: "%.1fs", ms / 1000.0)
                metaRow(label: "Duration", value: secs, monospaced: true)
            }
            if let cost = resp.costUsd, cost > 0 {
                metaRow(label: "Cost", value: String(format: "$%.4f", cost), monospaced: true)
            }
            if let chatSummary = bridge?.chatCost.summary(for: message.chatId ?? bridge?.currentSourceChatId),
               chatSummary.hasDisplayableContent {
                if !chatSummary.bubbleMetadataValue.isEmpty {
                    metaRow(label: chatSummary.bubbleMetadataLabel, value: chatSummary.bubbleMetadataValue, monospaced: true)
                }
                if let rateLimitDetail = chatSummary.rateLimitDetailText {
                    metaRow(label: "Rate limit", value: rateLimitDetail, monospaced: true)
                }
            }

            HStack(spacing: 8) {
                if let json = resp.metaJson, !json.isEmpty {
                    Button {
                        copyToClipboard(json)
                        metaCopiedFeedback = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            metaCopiedFeedback = false
                        }
                    } label: {
                        Label(metaCopiedFeedback ? "Copied JSON" : "Copy JSON", systemImage: metaCopiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(.ripul(.caption2, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if resp.isRewindable {
                    Button {
                        bridge?.send([
                            "type": "agent-framework:nativeChat:action",
                            "op": "rewind",
                            "chatId": message.chatId ?? bridge?.currentSourceChatId ?? "",
                            "messageId": message.wholeMessage.id,
                        ])
                    } label: {
                        Label("Rewind to here", systemImage: "arrow.uturn.backward")
                            .font(.ripul(.caption2, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .accessibilityIdentifier("NativeChat.rewind.\(message.id)")
                }
            }
            .ripulEvenButtons()
            .padding(.top, 2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.ripul(.text).opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.ripul(.separator), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.respondentMeta.\(message.id)")
    }

    private func metaRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textTertiary))
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(monospaced ? .ripul(.caption2, family: .code) : .ripul(.caption2))
                .foregroundStyle(.ripul(.textSecondary))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func interactiveQuestionSection(_ ask: NativeAskUser) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if ask.permissionObserver {
                Label(ask.permissionStatus ?? "Waiting for approval", systemImage: "lock.shield")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.warning))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.ripul(.warning).opacity(0.14), in: Capsule())
                    .lineLimit(1)
                    .accessibilityIdentifier("NativeChat.askUser.permissionStatus.\(message.id)")
            } else if let recipients = ask.recipients, !recipients.isEmpty {
                let label = "For \(ListFormatter.localizedString(byJoining: recipients))\(ask.isPermission ? " · Approval" : "")"
                let tint: Color = ask.isPermission ? Color.ripul(.warning) : Color.ripul(.textSecondary)
                let bg: Color = ask.isPermission ? Color.ripul(.warning).opacity(0.14) : Color.ripul(.text).opacity(0.08)
                Label(label, systemImage: ask.isPermission ? "lock.shield" : "person.fill")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(bg, in: Capsule())
                    .lineLimit(1)
                    .accessibilityIdentifier("NativeChat.askUser.recipients.\(message.id)")
            }

            if !ask.question.isEmpty {
                NativeChatMarkdownBody(content: ask.question)
                    .equatable()
            }

            if !ask.permissionObserver && !ask.options.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ask.options) { opt in
                        questionOptionRow(opt, ask: ask)
                    }
                }

                if ask.multiSelect && !ask.completed {
                    Button {
                        submitMultiChoiceAnswer(ask)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "paperplane.fill")
                                .font(.ripulIcon(size: 12))
                            Text(multiSelectedValues.isEmpty ? "Select options" : "Submit Selection (\(multiSelectedValues.count))")
                                .font(.ripul(.subheadline, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(multiSelectedValues.isEmpty || ask.submitting)
                    .accessibilityIdentifier("NativeChat.askUser.submitMulti.\(message.id)")
                }
            }

            if !ask.permissionObserver, let dateInput = ask.dateInput {
                if ask.completed, let ans = ask.answer, !ans.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar.badge.checkmark")
                            .foregroundStyle(.ripul(.success))
                        Text("Selected: \(ans)")
                            .font(.ripul(.subheadline, weight: .medium))
                    }
                    .padding(8)
                    .background(Color.ripul(.success).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        DatePicker(
                            dateInput.includeTime ? "Date & Time" : "Date",
                            selection: $selectedDate,
                            displayedComponents: dateInput.includeTime ? [.date, .hourAndMinute] : [.date]
                        )
                        .font(.ripul(.subheadline))

                        Button {
                            let formatter = ISO8601DateFormatter()
                            let formatted = formatter.string(from: selectedDate)
                            submitSingleAnswer(value: formatted, label: formatted, ask: ask)
                        } label: {
                            Label(dateInput.includeTime ? "Submit Date & Time" : "Submit Date", systemImage: "checkmark.circle.fill")
                                .font(.ripul(.subheadline, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .disabled(ask.submitting)
                }
            }

            if !ask.permissionObserver && ask.passwordInput && !ask.completed {
                HStack(spacing: 8) {
                    SecureField("Enter password or secret…", text: $passwordText)
                        .textFieldStyle(.roundedBorder)
                        .font(.ripul(.subheadline, family: .code))
                        .disabled(ask.submitting)
                        .onSubmit {
                            let trimmed = passwordText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty, !ask.submitting else { return }
                            submitPassword(ask)
                        }
                        .accessibilityIdentifier("NativeChat.askUser.passwordField.\(message.id)")
                        .ripulPrivateInput()

                    Button {
                        submitPassword(ask)
                    } label: {
                        Label("Send", systemImage: "lock.fill")
                            .font(.ripul(.subheadline, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(passwordText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ask.submitting)
                    .accessibilityIdentifier("NativeChat.askUser.submitPassword.\(message.id)")
                }
                if let passwordProblem {
                    Text(passwordProblem).font(.ripul(.caption)).foregroundStyle(.ripul(.danger)).fixedSize(horizontal: false, vertical: true)
                } else {
                    SecretSealingNote(passwordPlace(ask))
                }
            }

            if !ask.completed, let error = ask.submissionError, !error.isEmpty {
                Text(error)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.danger))
                    .accessibilityIdentifier("NativeChat.askUser.error.\(message.id)")
            }

            #if os(iOS)
            if !ask.passwordInput,
               let responseKey = ask.responseKey, !responseKey.isEmpty,
               !responseKey.hasPrefix("owner_browser_access_"),
               let activeBridge = bridge,
               let rawChatId = message.chatId ?? activeBridge.currentSourceChatId, !rawChatId.isEmpty,
               let chatId = activeBridge.canonicalHostChatId(for: rawChatId), !chatId.isEmpty {
                Button {
                    let strippedTitle = QuestionCardMarkdown.plainTitle(ask.question, maxLength: 100)
                    let title = strippedTitle.isEmpty ? "Question discussion" : strippedTitle
                    let sessionMachineId = activeBridge.sessions.first(where: {
                        $0.id == rawChatId || $0.sourceChatId == rawChatId || $0.hostChatId == rawChatId || $0.hostChatId == chatId
                    })?.remoteMachineId
                    let req = QuestionThreadOpenRequest(
                        chatId: chatId,
                        questionId: responseKey,
                        title: title,
                        question: ask.question,
                        machineId: sessionMachineId,
                        fallbackFormThreadId: ask.threadId,
                        fallbackFormActionId: ask.actionId
                    )
                    QuestionThreadWindow.show(bridge: activeBridge, request: req)
                } label: {
                    Label(QuestionThreadRules.inChatDiscussLabel(count: ask.discussionMessageCount, completed: ask.completed),
                          systemImage: "bubble.left.and.bubble.right")
                        .font(.ripul(.caption, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("NativeChat.askUser.discuss.\(message.id)")
            }
            #endif
        }
    }

    private func questionOptionRow(_ opt: NativeAskUser.Option, ask: NativeAskUser) -> some View {
        let isSelected: Bool = {
            if ask.completed {
                if ask.selectedValues.contains(opt.value) || ask.selectedValues.contains(opt.label) {
                    return true
                }
                if let ans = ask.answer, (ans == opt.value || ans == opt.label) {
                    return true
                }
                return false
            }
            return multiSelectedValues.contains(opt.value)
        }()

        return Button {
            selectOption(opt, ask: ask)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: ask.multiSelect
                      ? (isSelected ? "checkmark.square.fill" : "square")
                      : (isSelected ? "largecircle.fill.circle" : "circle"))
                    .font(.ripulIcon(size: 14))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.ripul(.textSecondary))
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2) {
                    if let image = opt.image, image.hasPrefix("https://") {
                        NativeChatChoiceImage(source: image)
                    }
                    Text(opt.label)
                        .ripulText()
                        .font(.ripul(.subheadline, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(.ripul(.text))
                        .multilineTextAlignment(.leading)
                    if let desc = opt.description, !desc.isEmpty {
                        Text(QuestionCardMarkdown.inlineAttributed(desc))
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 8)

                if !opt.value.isEmpty && opt.value != opt.label {
                    Text(opt.value)
                        .font(.ripul(.caption2, family: .code))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay(
                            Capsule().stroke(Color.ripul(.textSecondary).opacity(0.35), lineWidth: 1)
                        )
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.ripul(.text).opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(
                                isSelected ? Color.accentColor : Color.ripul(.textSecondary).opacity(0.25),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    )
            )
            .opacity(ask.completed && !isSelected ? 0.6 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(ask.completed || ask.submitting)
        .accessibilityIdentifier("NativeChat.askUser.option.\(opt.id)")
    }

    private func selectOption(_ option: NativeAskUser.Option, ask: NativeAskUser) {
        guard !ask.completed && !ask.submitting else { return }
        if ask.multiSelect {
            if multiSelectedValues.contains(option.value) { multiSelectedValues.remove(option.value) }
            else { multiSelectedValues.insert(option.value) }
        } else {
            submitSingleAnswer(value: option.value, label: option.label, ask: ask)
        }
    }

    private func submitSingleAnswer(value: String, label: String, ask: NativeAskUser) {
        guard !ask.completed && !ask.submitting else { return }
        bridge?.send([
            "type": "agent-framework:nativeChat:action",
            "op": "answerQuestion",
            "chatId": message.chatId ?? bridge?.currentSourceChatId ?? "",
            "messageId": message.id,
            "responseKey": ask.responseKey ?? "",
            "threadId": ask.threadId ?? "",
            "actionId": ask.actionId ?? "",
            "value": value,
            "label": label,
        ])
    }

    private func passwordPlace(_ ask: NativeAskUser) -> SecretSealing.Place {
        .init(chatId: message.chatId ?? bridge?.currentSourceChatId ?? "", questionId: ask.responseKey ?? "")
    }

    /// Sealed to the Mac that asked before the page has it (`SecretSealing`).
    private func submitPassword(_ ask: NativeAskUser) {
        let typed = passwordText, place = passwordPlace(ask)
        passwordText = ""
        passwordProblem = nil
        Task { @MainActor in
            do { submitSingleAnswer(value: try await SecretSealing.sealed(typed, for: place), label: "••••••••", ask: ask) } catch { passwordProblem = error.localizedDescription }
        }
    }

    private func submitMultiChoiceAnswer(_ ask: NativeAskUser) {
        let chosen = ask.options.filter { multiSelectedValues.contains($0.value) }
        let values = chosen.map(\.value)
        let labels = chosen.map(\.label).joined(separator: ", ")
        guard !ask.completed && !ask.submitting && !values.isEmpty else { return }
        bridge?.send([
            "type": "agent-framework:nativeChat:action",
            "op": "answerQuestion",
            "chatId": message.chatId ?? bridge?.currentSourceChatId ?? "",
            "messageId": message.id,
            "responseKey": ask.responseKey ?? "",
            "threadId": ask.threadId ?? "",
            "actionId": ask.actionId ?? "",
            "value": values,
            "label": labels,
        ])
    }

    /// Leading headroom reserved for the full-label toolbar branch so toggling
    /// `Pin` → `Pinned` or flashing `Copy` → `Copied` never flips the toolbar
    /// between text labels and compact icon pills mid-tap.
    private var fullLabelHeadroom: CGFloat {
        var extra: CGFloat = 0
        if presentation.allowsBubbleAction("copy") && !actionCopiedFeedback {
            extra += 14
        }
        if presentation.allowsBubbleAction("pin") && bridge != nil && !isPinned {
            extra += 22
        }
        return extra
    }

    /// What a tap on the card reveals on its top edge, beside the respondent pill.
    @ViewBuilder
    private func assistantActions(compact: Bool) -> some View {
        NativeMessageActions(
            message: message.wholeMessage,
            bridge: bridge,
            includesSpeech: true,
            compact: compact,
            copiedFeedback: $actionCopiedFeedback,
            presentation: presentation,
            onReply: onReply
        )
    }

    private func severityColor(_ severity: String?) -> Color {
        switch severity {
        case "error": return .ripul(.danger)
        case "warning": return .ripul(.warning)
        default: return .accentColor
        }
    }
}

// MARK: - 6. User Note & Artefact Reference Row

@available(iOS 16.0, macOS 14.0, *)
private struct NativeUserNoteRowView: View {
    let message: NativeChatMessage
    let bridge: AgentBridge?
    var presentation: NativeChatPresentationConfig = .default
    let isToolbarOpen: Bool
    var isPinned: Bool = false
    let onToggleToolbar: () -> Void

    @NativeRowState("note.isExpanded") private var isExpanded = false
    @State private var copiedFeedback = false
    /// The pills a tap shows, as this row animates them.
    private var pills = NativeEdgePills()

    private let noteAccent = Color(red: 0.58, green: 0.39, blue: 0.85) // theme-exempt: distinct user note and artefact badge accent

    var body: some View {
        if let art = message.artefactRef {
            NativeArtefactCardView(
                artefact: art,
                senderLabel: message.senderLabel,
                chatId: message.chatId,
                bridge: bridge
            )
        } else {
            noteCard
        }
    }

    private var noteCard: some View {
        let showsRightRoomAvatar = message.isRoom
        let showsLeftGroupAvatar = !message.isRoom && message.isGroupChat && !message.isOwnMessage
        let alignRight = message.isRoom || (message.isGroupChat && message.isOwnMessage)
        let noteLabel = (message.senderLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tabTitle = noteLabel.isEmpty ? "Note" : noteLabel
        let tabAlignment: Alignment = alignRight ? .topTrailing : .topLeading
        return HStack(alignment: .bottom, spacing: 8) {
            if alignRight {
                Spacer(minLength: 44)
            }
            if showsLeftGroupAvatar {
                NativeParticipantAvatarView(
                    name: message.senderLabel ?? "Participant",
                    avatarUrl: message.avatarUrl,
                    identity: message.senderUserId ?? message.senderLabel ?? "Participant",
                    size: 30
                )
                .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(message.content)
                    .font(.ripul(.callout))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(isExpanded ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)

                if message.content.count > 140 {
                    HStack {
                        Spacer(minLength: 0)
                        Button(isExpanded ? "Show less" : "Show more") {
                            withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
                        }
                        .font(.ripul(.caption2, weight: .medium))
                        .foregroundStyle(noteAccent)
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(noteAccent.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(noteAccent.opacity(0.25), lineWidth: 1)
            )
            .overlay(alignment: tabAlignment) {
                NativeEdgeCutIn(
                    edge: .top,
                    ground: Color.ripul(.canvas),
                    tint: noteAccent.opacity(0.08),
                    outline: noteAccent.opacity(0.25)
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: "note.text")
                            .font(.ripulIcon(size: 10, weight: .semibold))
                            .foregroundStyle(noteAccent)
                        Text(tabTitle)
                            .font(.ripul(size: 11, weight: .medium))
                            .tracking(0.11)
                            .foregroundStyle(noteAccent)
                            .lineLimit(1)
                    }
                }
                .opacity(pills.shown ? 0 : 1)
                .animation(pills.shown ? NativeEdgeMetrics.revealSpring : NativeEdgeMetrics.dismissSpring, value: pills.shown)
                .allowsHitTesting(false)
                .padding(alignRight ? .trailing : .leading, 10)
                .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("NativeChat.senderTab.\(message.id)")
            }
            // What a tap reveals, cut into the note's top edge at its right as the
            // web chat's note has it: over the note, so it never moves. Only the
            // pills come and go, so they grow about their own span.
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if pills.mounted {
                        notePills
                            .fixedSize()
                            .edgePillsReveal(pills)
                    }
                }
                .padding(.trailing, 10)
                .offset(y: -NativeEdgeMetrics.pillHeight / 2)
            }
            .overlay(alignment: alignRight ? .topLeading : .topTrailing) {
                if isPinned && !pills.shown {
                    NativePinnedBubbleBadge()
                        .padding(alignRight ? .leading : .trailing, 10)
                        .offset(y: -NativeEdgeMetrics.cutInHeight / 2)
                }
            }
            .padding(.top, NativeEdgeMetrics.pillHeight / 2)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .nativeRowTap { location in
                pills.set(!isToolbarOpen, from: location.x)
                onToggleToolbar()
            }
            if showsRightRoomAvatar {
                NativeParticipantAvatarView(
                    name: message.senderLabel ?? "Participant",
                    avatarUrl: message.avatarUrl,
                    identity: message.senderUserId ?? message.senderLabel ?? "Participant",
                    size: 30
                )
                .frame(width: 30, height: 30)
            }
        }
        .edgePills(pills, follow: isToolbarOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NativeChat.userNote.\(message.id)")
    }

    /// The note's pills: open it in full, copy it.
    private var notePills: some View {
        HStack(spacing: 6) {
            NativeBubbleActionLozenge(
                title: isExpanded ? "Collapse" : "Expand",
                systemImage: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            ) {
                withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
            }
            NativeBubbleActionLozenge(
                title: copiedFeedback ? "Copied" : "Copy",
                systemImage: copiedFeedback ? "checkmark" : "doc.on.doc",
                isActive: copiedFeedback
            ) {
                copyToClipboard(message.content)
                copiedFeedback = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    copiedFeedback = false
                }
            }
            if presentation.allowsBubbleAction("pin"), let bridge {
                NativePinActionLozenge(message: message.wholeMessage, bridge: bridge)
            }
        }
    }
}

// MARK: - 6b. Native Web & Declarative Artefact Card

@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class NativeArtefactSessionCache {
    static let shared = NativeArtefactSessionCache()
    /// Maximum live inline artefact `WKWebView` instances kept across chats so
    /// each embedded widget's `WebKit.WebContent` process does not accumulate
    /// indefinitely in RAM.
    static let maxLiveInlineWebViews = 2
    private var models: [String: NativeArtefactCardModel] = [:]
    private var inlineWebViewOrder: [String] = []

    func model(for artefact: NativeArtefactReference, chatId: String?) -> NativeArtefactCardModel {
        let key = "\(artefact.artefactId):\(artefact.revision):\(artefact.presentationId)"
        if let existing = models[key] {
            if let accepted = artefact.acceptedSelection, existing.acceptedSelection != accepted {
                existing.acceptedSelection = accepted
            }
            return existing
        }
        let created = NativeArtefactCardModel(artefact: artefact, chatId: chatId)
        models[key] = created
        return created
    }

    func noteInlineWebViewAttached(for model: NativeArtefactCardModel) {
        let key = model.cacheKey
        inlineWebViewOrder.removeAll { $0 == key }
        inlineWebViewOrder.append(key)
        while inlineWebViewOrder.count > Self.maxLiveInlineWebViews {
            let evictedKey = inlineWebViewOrder.removeFirst()
            if evictedKey != key, let evicted = models[evictedKey] {
                evicted.releaseInlineWebView()
            }
        }
    }

    /// Retires all cached inline artefact `WKWebView`s (for app backgrounding or
    /// memory pressure). Cards still on screen or scrolled back to recreate
    /// their web view from `widgetDocument` on demand.
    func purgeInlineWebViews() {
        for model in models.values {
            model.releaseInlineWebView()
        }
        inlineWebViewOrder.removeAll(keepingCapacity: false)
    }

    var liveInlineWebViewCount: Int {
        models.values.reduce(0) { $0 + ($1.inlineWebView == nil ? 0 : 1) }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeDeclarativeInputSpec: Equatable, Identifiable {
    let key: String
    let label: String
    let type: String
    var id: String { key }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeArtefactOutputRow: Equatable, Identifiable {
    let id: Int
    let label: String
    let value: String
}

private enum NativeCmsCardFetcher {
    static var apiBaseURL: URL { URL(string: RipulDomain.llmProxyURL)! }

    static func fetchDetailAndState(
        artefactId: String,
        revision: Int,
        token: String,
        baseURL: URL
    ) async -> (detail: CmsArtefactDetailCardEnvelope, state: CmsArtefactStateEnvelope?)? {
        await Task.detached(priority: .userInitiated) {
            guard let encoded = artefactId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let detailURL = URL(string: "\(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/v1/artefacts/\(encoded)?revision=\(revision)")
            else { return nil }
            var req = URLRequest(url: detailURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            req.httpMethod = "GET"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let decoded = try? JSONDecoder().decode(CmsArtefactDetailCardEnvelope.self, from: data),
                  decoded.revision.definition.runtime == "cms/v1"
            else { return nil }
            let liveState = await fetchState(artefactId: artefactId, token: token, baseURL: baseURL)
            return (decoded, liveState)
        }.value
    }

    static func fetchState(
        artefactId: String,
        token: String,
        baseURL: URL
    ) async -> CmsArtefactStateEnvelope? {
        await Task.detached(priority: .userInitiated) {
            guard let encoded = artefactId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let stateURL = URL(string: "\(baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/v1/artefacts/\(encoded)/state")
            else { return nil }
            var req = URLRequest(url: stateURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode)
            else { return nil }
            return try? JSONDecoder().decode(CmsArtefactStateEnvelope.self, from: data)
        }.value
    }
}

@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class NativeArtefactCardModel: ObservableObject {
    let artefactId: String
    let revision: Int
    let presentationId: String
    let surface: String
    let initialRunId: String?
    var chatId: String?

    var cacheKey: String { "\(artefactId):\(revision):\(presentationId)" }

    @Published var isLoading = false
    @Published var hasLoaded = false
    @Published var errorMessage: String? = nil
    @Published var runtimeError: String? = nil
    @Published var noticeMessage: String? = nil

    @Published var runtime: String = ""
    @Published var title: String = ""
    @Published var canRun: Bool = false

    // Web/v1 fields
    @Published var widgetHeight: CGFloat = 520
    @Published var measuredWidgetHeight: CGFloat = 0
    @Published var submitLabel: String? = nil
    var widgetChannel: String = ""
    var widgetDocument: String? = nil
    var pageChannel: String = ""
    var pageDocument: String? = nil
    var currentState: [String: Any] = [:]
    @Published var latestRunId: String? = nil
    @Published var pendingSelection: (runId: String, label: String, summary: String)? = nil

    // Declarative/v1 fields
    @Published var runLabel: String = "Calculate"
    @Published var inputSpecs: [NativeDeclarativeInputSpec] = []
    @Published var inputValues: [String: String] = [:]
    @Published var outputRows: [NativeArtefactOutputRow] = []

    // CMS/v1 fields (direct native fetch, zero WebView dependency)
    @Published var cmsDefinition: CmsArtefactDefinitionData? = nil
    @Published var cmsProject: CmsArtefactProjectRefData? = nil
    @Published var cmsLiveState: CmsArtefactStateEnvelope? = nil
    @Published var cmsLatestRevision: Int = 1

    @Published var acceptedSelection: NativeArtefactAcceptedSelection? = nil
    @Published var isBusy = false
    @Published var isSubmitting = false

    fileprivate var inlineWebView: WKWebView?
    fileprivate var inlineCoordinator: NativeWebArtefactCoordinator?

    func releaseInlineWebView() {
        guard let webView = inlineWebView else {
            inlineCoordinator = nil
            return
        }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "ripulArtefactHost")
        webView.removeFromSuperview()
        inlineWebView = nil
        inlineCoordinator?.webView = nil
        inlineCoordinator?.loadedChannel = ""
        inlineCoordinator = nil
    }

    init(artefact: NativeArtefactReference, chatId: String?) {
        self.artefactId = artefact.artefactId
        self.revision = artefact.revision
        self.presentationId = artefact.presentationId
        self.surface = artefact.surface
        self.initialRunId = artefact.runId
        self.chatId = chatId
        self.acceptedSelection = artefact.acceptedSelection
    }

    func loadIfNeeded(bridge: AgentBridge?) async {
        guard !hasLoaded, !isLoading else { return }
        await reload(bridge: bridge)
    }

    func refreshCmsState() async {
        guard runtime == "cms/v1", let token = PendingQuestionStore.shared.historyToken(), !token.isEmpty else { return }
        let id = artefactId
        let baseURL = NativeCmsCardFetcher.apiBaseURL
        let nextState = await Task.detached(priority: .userInitiated) {
            await NativeCmsCardFetcher.fetchState(artefactId: id, token: token, baseURL: baseURL)
        }.value
        if let nextState {
            cmsLiveState = nextState
            cmsLatestRevision = max(cmsLatestRevision, nextState.latestRevision)
        }
    }

    func reload(bridge: AgentBridge?) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Fast direct native load for cms/v1 (works even when the hidden chat WebView has not hydrated).
        if let token = PendingQuestionStore.shared.historyToken(), !token.isEmpty {
            let id = artefactId
            let rev = revision
            let baseURL = NativeCmsCardFetcher.apiBaseURL
            let direct = await Task.detached(priority: .userInitiated) {
                await NativeCmsCardFetcher.fetchDetailAndState(artefactId: id, revision: rev, token: token, baseURL: baseURL)
            }.value
            if let direct {
                let def = direct.detail.revision.definition
                runtime = "cms/v1"
                title = def.widget?.headline?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? (def.widget?.headline ?? def.title)
                    : def.title
                canRun = direct.detail.access.run
                cmsDefinition = def
                cmsProject = direct.detail.project ?? direct.state?.project
                cmsLiveState = direct.state
                cmsLatestRevision = direct.state?.latestRevision ?? direct.detail.artefact.latestRevision
                hasLoaded = true
                return
            }
        }

        guard let bridge else { return }

        do {
            var input: [String: Any] = [
                "artefactId": artefactId,
                "revision": revision,
                "surface": surface,
            ]
            if let initialRunId, !initialRunId.isEmpty {
                input["runId"] = initialRunId
            }
            let raw = try await Self.callArtefactBridge(bridge: bridge, chatId: chatId ?? bridge.currentSourceChatId ?? "", operation: "readCard", input: input)
            guard let dict = raw as? [String: Any] else {
                throw NSError(domain: "NativeArtefact", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid artefact payload."])
            }
            title = dict["title"] as? String ?? artefactId
            runtime = dict["runtime"] as? String ?? "web/v1"
            canRun = dict["canRun"] as? Bool ?? false
            latestRunId = dict["latestRunId"] as? String

            if runtime == "web/v1" {
                currentState = dict["initialState"] as? [String: Any] ?? [:]
                if let w = dict["widget"] as? [String: Any] {
                    if let h = (w["height"] as? NSNumber)?.doubleValue, h > 0 {
                        widgetHeight = CGFloat(h)
                    }
                    submitLabel = w["submitLabel"] as? String
                    widgetChannel = w["channel"] as? String ?? UUID().uuidString
                    widgetDocument = w["document"] as? String
                }
                if let p = dict["page"] as? [String: Any] {
                    pageChannel = p["channel"] as? String ?? UUID().uuidString
                    pageDocument = p["document"] as? String
                }
            } else if runtime == "declarative/v1" {
                runLabel = dict["runLabel"] as? String ?? "Calculate"
                if let rawSchema = dict["inputSchema"] as? [[String: Any]] {
                    inputSpecs = rawSchema.compactMap { item in
                        guard let key = item["key"] as? String,
                              let label = item["label"] as? String else { return nil }
                        let type = item["type"] as? String ?? "string"
                        return NativeDeclarativeInputSpec(key: key, label: label, type: type)
                    }
                }
                if let initVals = dict["initialValues"] as? [String: Any] {
                    var mapped: [String: String] = [:]
                    for (k, v) in initVals {
                        mapped[k] = String(describing: v)
                    }
                    inputValues = mapped
                }
                if let rawRows = dict["outputRows"] as? [[String: Any]] {
                    outputRows = rawRows.enumerated().compactMap { idx, r in
                        guard let l = r["label"] as? String, let v = r["value"] as? String else { return nil }
                        return NativeArtefactOutputRow(id: idx, label: l, value: v)
                    }
                }
            } else if runtime == "cms/v1" {
                cmsLatestRevision = (dict["latestRevision"] as? NSNumber)?.intValue ?? revision
                if let p = dict["project"] as? [String: Any],
                   let pid = p["id"] as? String,
                   let pname = p["name"] as? String {
                    cmsProject = CmsArtefactProjectRefData(
                        id: pid,
                        name: pname,
                        coordinatorChatId: p["coordinatorChatId"] as? String
                    )
                }
            }
            hasLoaded = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func executeDeclarative(bridge: AgentBridge?) async {
        guard let bridge, !isBusy, canRun else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            var parsedInputs: [String: Any] = [:]
            for spec in inputSpecs {
                let rawVal = inputValues[spec.key] ?? ""
                if spec.type == "boolean" {
                    parsedInputs[spec.key] = (rawVal == "true")
                } else if spec.type == "number" || spec.type == "integer" {
                    let normalized = rawVal.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let num = Double(normalized) else {
                        throw NSError(domain: "NativeArtefact", code: 2, userInfo: [NSLocalizedDescriptionKey: "Enter a valid \(spec.label.lowercased())."])
                    }
                    parsedInputs[spec.key] = spec.type == "integer" ? Int(num) : num
                } else {
                    parsedInputs[spec.key] = rawVal
                }
            }
            let raw = try await Self.callArtefactBridge(
                bridge: bridge,
                chatId: chatId ?? bridge.currentSourceChatId ?? "",
                operation: "runCard",
                input: [
                    "artefactId": artefactId,
                    "revision": revision,
                    "inputs": parsedInputs,
                ]
            )
            if let dict = raw as? [String: Any] {
                latestRunId = dict["runId"] as? String
                if let rawRows = dict["outputRows"] as? [[String: Any]] {
                    outputRows = rawRows.enumerated().compactMap { idx, r in
                        guard let l = r["label"] as? String, let v = r["value"] as? String else { return nil }
                        return NativeArtefactOutputRow(id: idx, label: l, value: v)
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func submitSelection(bridge: AgentBridge?) async {
        guard let bridge, !isSubmitting, acceptedSelection == nil else { return }
        let targetRunId: String?
        let label: String?
        let summary: String?
        if runtime == "declarative/v1" {
            targetRunId = latestRunId
            label = nil
            summary = nil
        } else {
            targetRunId = pendingSelection?.runId
            label = pendingSelection?.label
            summary = pendingSelection?.summary
        }
        guard let runId = targetRunId, !runId.isEmpty else { return }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            var payload: [String: Any] = [
                "presentationId": presentationId,
                "artefactId": artefactId,
                "revision": revision,
                "runId": runId,
            ]
            if let label { payload["label"] = label }
            if let summary { payload["summary"] = summary }

            let raw = try await Self.callArtefactBridge(
                bridge: bridge,
                chatId: chatId ?? bridge.currentSourceChatId ?? "",
                operation: "prepareSelection",
                input: payload
            )
            guard let dict = raw as? [String: Any],
                  let message = dict["message"] as? String else {
                throw NSError(domain: "NativeArtefact", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not prepare selection."])
            }
            let ok = await bridge.submitMessage(message)
            guard ok else {
                throw NSError(domain: "NativeArtefact", code: 4, userInfo: [NSLocalizedDescriptionKey: bridge.messageSubmissionError ?? "Wait until this conversation is ready for a new message."])
            }
            if let acc = dict["accepted"] as? [String: Any],
               let accLabel = acc["label"] as? String,
               let accRunId = acc["runId"] as? String {
                acceptedSelection = NativeArtefactAcceptedSelection(
                    label: accLabel,
                    summary: acc["summary"] as? String ?? "",
                    runId: accRunId
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func handleFrameRequest(
        id reqId: Int,
        method: String,
        args: [String: Any],
        frameSurface: String,
        channel: String,
        webView: WKWebView?,
        bridge: AgentBridge?
    ) async {
        func reply(_ body: [String: Any]) {
            guard let webView else { return }
            var msg: [String: Any] = [
                "channel": channel,
                "type": "response",
                "id": reqId,
            ]
            for (k, v) in body { msg[k] = v }
            Self.postMessageToFrame(webView: webView, payload: msg)
        }

        guard canRun else {
            reply(["error": "Run access is required."])
            return
        }
        guard !isBusy else {
            reply(["error": "Wait for the previous artefact request to finish."])
            return
        }
        guard let bridge else {
            reply(["error": "Chat bridge is not connected."])
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let activeChatId = chatId ?? bridge.currentSourceChatId ?? ""
            switch method {
            case "run":
                latestRunId = nil
                pendingSelection = nil
                var input: [String: Any] = [
                    "artefactId": artefactId,
                    "revision": revision,
                    "inputs": args["inputs"] as? [String: Any] ?? [:],
                ]
                if let action = args["action"] as? String { input["action"] = action }
                if let state = args["state"] as? [String: Any] { input["state"] = state }
                let raw = try await Self.callArtefactBridge(bridge: bridge, chatId: activeChatId, operation: "runCard", input: input)
                guard let dict = raw as? [String: Any],
                      let runId = dict["runId"] as? String else {
                    throw NSError(domain: "NativeArtefact", code: 5, userInfo: [NSLocalizedDescriptionKey: "Run returned an invalid response."])
                }
                let nextState = dict["state"] as? [String: Any] ?? [:]
                let output = dict["output"] as? [String: Any] ?? [:]
                let rev = (dict["revision"] as? NSNumber)?.intValue ?? revision
                latestRunId = runId
                currentState = nextState
                reply([
                    "result": [
                        "output": output,
                        "state": nextState,
                        "runId": runId,
                        "revision": rev,
                    ]
                ])

            case "select":
                guard frameSurface == "widget" else {
                    throw NSError(domain: "NativeArtefact", code: 6, userInfo: [NSLocalizedDescriptionKey: "Selection is available in a chat widget."])
                }
                guard let submitLabel, !submitLabel.isEmpty else {
                    throw NSError(domain: "NativeArtefact", code: 7, userInfo: [NSLocalizedDescriptionKey: "This widget is display-only."])
                }
                guard let latestRunId, (args["runId"] as? String) == latestRunId else {
                    throw NSError(domain: "NativeArtefact", code: 8, userInfo: [NSLocalizedDescriptionKey: "Calculate the current inputs before selecting this result."])
                }
                guard let p = args["presentation"] as? [String: Any],
                      let rawLabel = p["label"] as? String else {
                    throw NSError(domain: "NativeArtefact", code: 9, userInfo: [NSLocalizedDescriptionKey: "Selection requires a short label and optional summary."])
                }
                let trimmedLabel = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedLabel.isEmpty, trimmedLabel.count <= 120 else {
                    throw NSError(domain: "NativeArtefact", code: 10, userInfo: [NSLocalizedDescriptionKey: "Selection requires a short label and optional summary."])
                }
                let summary = (p["summary"] as? String) ?? ""
                pendingSelection = (runId: latestRunId, label: trimmedLabel, summary: summary)
                reply(["result": ["ready": true]])

            case "save":
                let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !name.isEmpty else {
                    throw NSError(domain: "NativeArtefact", code: 11, userInfo: [NSLocalizedDescriptionKey: "Give this scenario a name"])
                }
                let raw = try await Self.callArtefactBridge(
                    bridge: bridge,
                    chatId: activeChatId,
                    operation: "saveScenario",
                    input: [
                        "artefactId": artefactId,
                        "revision": revision,
                        "name": name,
                        "state": args["state"] as? [String: Any] ?? currentState,
                    ]
                )
                let dict = raw as? [String: Any]
                noticeMessage = "Saved “\(name)” privately."
                reply(["result": dict?["scenario"] as Any])

            case "scenarios":
                let raw = try await Self.callArtefactBridge(
                    bridge: bridge,
                    chatId: activeChatId,
                    operation: "scenarios",
                    input: ["artefactId": artefactId, "revision": revision]
                )
                let dict = raw as? [String: Any]
                reply(["result": dict?["scenarios"] as Any])

            case "load":
                latestRunId = nil
                pendingSelection = nil
                guard let scenarioId = args["id"] as? String, !scenarioId.isEmpty else {
                    throw NSError(domain: "NativeArtefact", code: 12, userInfo: [NSLocalizedDescriptionKey: "Choose a saved scenario"])
                }
                let raw = try await Self.callArtefactBridge(
                    bridge: bridge,
                    chatId: activeChatId,
                    operation: "loadScenario",
                    input: ["artefactId": artefactId, "revision": revision, "scenarioId": scenarioId]
                )
                let dict = raw as? [String: Any]
                if let sc = dict?["scenario"] as? [String: Any],
                   let inputs = sc["inputs"] as? [String: Any] {
                    currentState = inputs
                }
                reply(["result": dict?["scenario"] as Any])

            default:
                throw NSError(domain: "NativeArtefact", code: 13, userInfo: [NSLocalizedDescriptionKey: "Unknown artefact capability"])
            }
        } catch {
            reply(["error": error.localizedDescription])
        }
    }

    static func postMessageToFrame(webView: WKWebView, payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.postMessage(\(json), '*');", completionHandler: nil)
    }

    private static func callArtefactBridge(
        bridge: AgentBridge,
        chatId: String,
        operation: String,
        input: [String: Any]
    ) async throws -> Any {
        let reqData = try JSONSerialization.data(
            withJSONObject: [
                "chatId": chatId,
                "operation": operation,
                "input": input,
            ],
            options: [.sortedKeys]
        )
        let json = String(decoding: reqData, as: UTF8.self)
        let result = try await bridge.callAsyncJavaScript("""
            const request = \(json);
            if (typeof window.__ripulArtefactChat !== 'function') throw new Error('Chat is still loading. Try again.');
            return await window.__ripulArtefactChat(request.chatId, request.operation, request.input);
            """)
        guard let result else {
            throw NSError(domain: "NativeArtefact", code: 14, userInfo: [NSLocalizedDescriptionKey: "No reply from artefact service."])
        }
        return result
    }
}

@available(iOS 16.0, macOS 14.0, *)
private final class WeakArtefactScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

@available(iOS 16.0, macOS 14.0, *)
@MainActor
private final class NativeWebArtefactCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    weak var model: NativeArtefactCardModel?
    weak var bridge: AgentBridge?
    let surface: String
    var loadedChannel: String = ""
    weak var webView: WKWebView?

    init(model: NativeArtefactCardModel, bridge: AgentBridge?, surface: String) {
        self.model = model
        self.bridge = bridge
        self.surface = surface
    }

    var activeChannel: String {
        guard let model else { return "" }
        return surface == "widget" && !model.widgetChannel.isEmpty ? model.widgetChannel : model.pageChannel
    }

    var activeDocument: String? {
        guard let model else { return nil }
        if surface == "widget", let doc = model.widgetDocument {
            return doc
        }
        return model.pageDocument
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let model else { return }
        let channel = activeChannel
        guard !channel.isEmpty else { return }
        NativeArtefactCardModel.postMessageToFrame(
            webView: webView,
            payload: [
                "channel": channel,
                "type": "init",
                "state": model.currentState,
                "context": [
                    "artefactId": model.artefactId,
                    "revision": model.revision,
                    "surface": surface,
                    "nativePresentation": NSNull(),
                    "runId": model.latestRunId as Any,
                ],
            ]
        )
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let dict = message.body as? [String: Any],
                  let type = dict["type"] as? String,
                  let model = self.model else { return }

            if type == "__height" {
                if self.surface == "widget",
                   let h = (dict["height"] as? NSNumber)?.doubleValue,
                   h > 80 {
                    let clamped = min(max(CGFloat(h), model.widgetHeight), 1200)
                    if abs(model.measuredWidgetHeight - clamped) > 2 {
                        model.measuredWidgetHeight = clamped
                    }
                }
                return
            }

            let channel = self.activeChannel
            guard (dict["channel"] as? String) == channel else { return }

            switch type {
            case "draft":
                model.pendingSelection = nil
                if let nextState = dict["state"] as? [String: Any] {
                    model.currentState = nextState
                }
            case "error":
                let msg = dict["message"] as? String ?? "Artefact error"
                model.runtimeError = String(msg.prefix(1500))
            case "request":
                guard let reqId = (dict["id"] as? NSNumber)?.intValue,
                      let method = dict["method"] as? String else { return }
                let args = dict["args"] as? [String: Any] ?? [:]
                let wv = self.webView
                let br = self.bridge
                let surf = self.surface
                Task { @MainActor in
                    await model.handleFrameRequest(
                        id: reqId,
                        method: method,
                        args: args,
                        frameSurface: surf,
                        channel: channel,
                        webView: wv,
                        bridge: br
                    )
                }
            default:
                break
            }
        }
    }

    static let bridgeScriptSource = """
    (function() {
      var FROM_HOST = { 'init': true, 'response': true, 'native-event': true, 'snapshot-request': true };
      window.addEventListener('message', function(event) {
        var d = event.data;
        if (!d || typeof d !== 'object' || typeof d.channel !== 'string' || typeof d.type !== 'string') return;
        if (FROM_HOST[d.type]) return;
        try {
          window.webkit.messageHandlers.ripulArtefactHost.postMessage(d);
        } catch (e) {}
      });
      function reportHeight() {
        try {
          if (!document.body) return;
          var bodyTop = document.body.getBoundingClientRect().top;
          var maxBottom = 0;
          var children = document.body.children;
          for (var i = 0; i < children.length; i++) {
            var ch = children[i];
            var tag = ch.tagName;
            if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'TEMPLATE') continue;
            var r = ch.getBoundingClientRect();
            if (r.height > 0) maxBottom = Math.max(maxBottom, r.bottom - bodyTop);
          }
          if (maxBottom > 0) {
            window.webkit.messageHandlers.ripulArtefactHost.postMessage({
              type: '__height',
              height: Math.ceil(maxBottom + 18)
            });
          }
        } catch (e) {}
      }
      window.addEventListener('load', function() {
        reportHeight();
        setTimeout(reportHeight, 120);
        setTimeout(reportHeight, 400);
        if (typeof ResizeObserver !== 'undefined' && document.body) {
          new ResizeObserver(reportHeight).observe(document.body);
        }
        if (typeof MutationObserver !== 'undefined' && document.body) {
          new MutationObserver(reportHeight).observe(document.body, { childList: true, subtree: true, attributes: true });
        }
      });
    })();
    """
}

#if os(iOS)
@available(iOS 16.0, *)
private struct NativeWebArtefactFrameView: UIViewRepresentable {
    @ObservedObject var model: NativeArtefactCardModel
    let bridge: AgentBridge?
    let surface: String
    let isScrollable: Bool

    func makeCoordinator() -> NativeWebArtefactCoordinator {
        if surface == "widget", let existing = model.inlineCoordinator {
            existing.bridge = bridge
            return existing
        }
        let coord = NativeWebArtefactCoordinator(model: model, bridge: bridge, surface: surface)
        if surface == "widget" {
            model.inlineCoordinator = coord
        }
        return coord
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        container.backgroundColor = .clear
        container.clipsToBounds = true
        attachWebView(to: container, coordinator: context.coordinator)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        context.coordinator.model = model
        context.coordinator.bridge = bridge
        attachWebView(to: container, coordinator: context.coordinator)
    }

    private func attachWebView(to container: UIView, coordinator: NativeWebArtefactCoordinator) {
        let wv: WKWebView
        if surface == "widget", let cached = model.inlineWebView {
            wv = cached
        } else if let existing = coordinator.webView {
            wv = existing
        } else {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let ucc = WKUserContentController()
            ucc.addUserScript(WKUserScript(
                source: NativeWebArtefactCoordinator.bridgeScriptSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
            ucc.add(WeakArtefactScriptMessageHandler(coordinator), name: "ripulArtefactHost")
            config.userContentController = ucc
            let created = WKWebView(frame: container.bounds, configuration: config)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.scrollView.backgroundColor = .clear
            created.scrollView.bounces = isScrollable
            created.scrollView.isScrollEnabled = isScrollable
            created.navigationDelegate = coordinator
            coordinator.webView = created
            if surface == "widget" {
                model.inlineWebView = created
                NativeArtefactSessionCache.shared.noteInlineWebViewAttached(for: model)
            }
            wv = created
        }

        wv.scrollView.isScrollEnabled = isScrollable
        if wv.superview !== container {
            wv.removeFromSuperview()
            wv.frame = container.bounds
            wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(wv)
        }

        let channel = coordinator.activeChannel
        if let doc = coordinator.activeDocument, !channel.isEmpty, coordinator.loadedChannel != channel {
            coordinator.loadedChannel = channel
            wv.loadHTMLString(doc, baseURL: nil)
        }
    }
}
#elseif os(macOS)
@available(macOS 14.0, *)
private struct NativeWebArtefactFrameView: NSViewRepresentable {
    @ObservedObject var model: NativeArtefactCardModel
    let bridge: AgentBridge?
    let surface: String
    let isScrollable: Bool

    func makeCoordinator() -> NativeWebArtefactCoordinator {
        NativeWebArtefactCoordinator(model: model, bridge: bridge, surface: surface)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(
            source: NativeWebArtefactCoordinator.bridgeScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        ucc.add(WeakArtefactScriptMessageHandler(context.coordinator), name: "ripulArtefactHost")
        config.userContentController = ucc
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        context.coordinator.webView = wv
        return wv
    }

    func updateNSView(_ wv: WKWebView, context: Context) {
        context.coordinator.model = model
        context.coordinator.bridge = bridge
        let channel = context.coordinator.activeChannel
        if let doc = context.coordinator.activeDocument, !channel.isEmpty, context.coordinator.loadedChannel != channel {
            context.coordinator.loadedChannel = channel
            wv.loadHTMLString(doc, baseURL: nil)
        }
    }
}
#endif

@available(iOS 16.0, macOS 14.0, *)
private struct NativeArtefactCardView: View {
    let artefact: NativeArtefactReference
    let senderLabel: String?
    let chatId: String?
    let bridge: AgentBridge?

    @StateObject private var fallbackModel: NativeArtefactCardModel
    @NativeRowState("artefact.isFullPagePresented", affectsHeight: false) private var isFullPagePresented = false

    init(artefact: NativeArtefactReference, senderLabel: String?, chatId: String?, bridge: AgentBridge?) {
        self.artefact = artefact
        self.senderLabel = senderLabel
        self.chatId = chatId
        self.bridge = bridge
        _fallbackModel = StateObject(wrappedValue: NativeArtefactSessionCache.shared.model(for: artefact, chatId: chatId))
    }

    var body: some View {
        NativeArtefactCardContentView(
            artefact: artefact,
            senderLabel: senderLabel,
            bridge: bridge,
            model: NativeArtefactSessionCache.shared.model(for: artefact, chatId: chatId),
            isFullPagePresented: $isFullPagePresented
        )
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeArtefactCardContentView: View {
    let artefact: NativeArtefactReference
    let senderLabel: String?
    let bridge: AgentBridge?
    @ObservedObject var model: NativeArtefactCardModel
    @Binding var isFullPagePresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if artefact.kind == "artefact_reference/v1" {
                Text("\(senderLabel ?? "A participant") added an artefact")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }

            if artefact.status == "error" {
                statusBanner(
                    text: artefact.errorMessage ?? "Could not present this artefact.",
                    isError: true
                )
            } else if artefact.status == "loading" || artefact.status == "unavailable" {
                statusBanner(
                    text: artefact.errorMessage ?? (artefact.status == "loading" ? "Loading artefact presentation…" : "This artefact’s saved presentation is unavailable. Reopen the chat to reload it."),
                    isError: false
                )
            } else {
                cardBody
            }
        }
        .frame(maxWidth: 600, alignment: .leading)
        .accessibilityIdentifier("NativeChat.artefact.\(artefact.artefactId)")
        .task(id: "\(artefact.artefactId):\(artefact.revision):\(artefact.runId ?? "")") {
            await model.loadIfNeeded(bridge: bridge)
        }
        .ripulSheet(isPresented: $isFullPagePresented, size: .page) {
            fullPageSheet
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Text(model.title.isEmpty ? (model.isLoading ? "Opening artefact…" : artefact.artefactId) : model.title)
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(2)

                Spacer(minLength: 6)

                if model.runtime == "cms/v1", let projName = model.cmsProject?.name, !projName.isEmpty {
                    Text(projName)
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.accent))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                }

                let hasNewerCms = model.runtime == "cms/v1" && model.cmsLatestRevision > artefact.revision
                Text(hasNewerCms ? "r\(artefact.revision) → r\(model.cmsLatestRevision)" : "Revision \(artefact.revision)")
                    .font(.ripul(.caption2, weight: .medium))
                    .foregroundStyle(hasNewerCms ? Color.ripul(.accent) : Color.ripul(.textSecondary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        hasNewerCms ? Color.ripul(.accent).opacity(0.12) : Color.ripul(.text).opacity(0.08),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            if let err = model.errorMessage ?? model.runtimeError {
                statusBanner(text: err, isError: true)
                    .padding(.horizontal, 12)
            }

            if let notice = model.noticeMessage {
                Text(notice)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.success))
                    .padding(.horizontal, 12)
            }

            if model.isLoading && !model.hasLoaded {
                HStack(spacing: 8) {
                    RenderServerSpinner(size: 16)
                    Text("Opening widget…")
                        .font(.ripul(.footnote))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
            } else if let accepted = model.acceptedSelection ?? artefact.acceptedSelection {
                VStack(alignment: .leading, spacing: 4) {
                    Text(accepted.label)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    if !accepted.summary.isEmpty {
                        Text(accepted.summary)
                            .font(.ripul(.footnote))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    Text("Added to this chat · recorded result")
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.textTertiary))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            } else if artefact.kind == "artefact_reference/v1" && artefact.surface == "page" {
                // Page card added via + -> Artefact
                EmptyView()
            } else if model.runtime == "declarative/v1" {
                declarativeControls
                    .padding(.horizontal, 12)
            } else if model.runtime == "cms/v1" {
                cmsCardControls
                    .padding(.horizontal, 12)
            } else if model.runtime == "web/v1" {
                if !model.canRun {
                    statusBanner(text: "Ask the owner for run access to use this widget.", isError: false)
                        .padding(.horizontal, 12)
                } else {
                    let displayHeight = max(model.widgetHeight, model.measuredWidgetHeight)
                    NativeWebArtefactFrameView(
                        model: model,
                        bridge: bridge,
                        surface: artefact.surface == "page" ? "page" : "widget",
                        isScrollable: false
                    )
                    .frame(height: displayHeight)
                    .frame(maxWidth: .infinity)
                }
            }

            // Footer
            if model.hasLoaded {
                VStack(alignment: .leading, spacing: 8) {
                    let currentAccepted = model.acceptedSelection ?? artefact.acceptedSelection
                    if currentAccepted == nil {
                        if model.runtime == "declarative/v1" {
                            Button {
                                Task { await model.submitSelection(bridge: bridge) }
                            } label: {
                                Text(model.isSubmitting ? "Adding to chat…" : "Use this result")
                                    .font(.ripul(.subheadline, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.latestRunId == nil || model.isBusy || model.isSubmitting)

                            Text("Sends the selected inputs and result to this chat.")
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textSecondary))
                        } else if let submitLabel = model.submitLabel, !submitLabel.isEmpty, artefact.surface == "widget" {
                            Button {
                                Task { await model.submitSelection(bridge: bridge) }
                            } label: {
                                Text(model.isSubmitting ? "Adding to chat…" : submitLabel)
                                    .font(.ripul(.subheadline, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.pendingSelection == nil || model.isBusy || model.isSubmitting)
                            .accessibilityIdentifier("ArtefactWidget.submit")

                            Text("Sends the selected inputs and result to this chat.")
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }

                    if model.runtime == "cms/v1" {
                        let openLabel = model.cmsDefinition?.widget?.openLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
                        Button {
                            isFullPagePresented = true
                        } label: {
                            Label(
                                (openLabel?.isEmpty == false ? openLabel! : "Open"),
                                systemImage: "arrow.up.right.square"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .ripulProminentButtonStyle()
                        .accessibilityIdentifier("ArtefactWidget.openPage")
                    } else {
                        Button {
                            isFullPagePresented = true
                        } label: {
                            Text(artefact.kind == "artefact_reference/v1" && artefact.surface == "page" ? "Open artefact" : "Open full page")
                                .font(.ripul(.footnote, weight: .semibold))
                                .foregroundStyle(.ripul(.accent))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ArtefactWidget.openPage")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.ripul(.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private var declarativeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.inputSpecs) { spec in
                if spec.type == "boolean" {
                    Toggle(
                        spec.label,
                        isOn: Binding(
                            get: { model.inputValues[spec.key] == "true" },
                            set: { model.inputValues[spec.key] = $0 ? "true" : "false" }
                        )
                    )
                    .font(.ripul(.subheadline))
                    .disabled(model.isBusy || !model.canRun)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(spec.label)
                            .font(.ripul(.caption, weight: .medium))
                            .foregroundStyle(.ripul(.textSecondary))
                        TextField(
                            spec.label,
                            text: Binding(
                                get: { model.inputValues[spec.key] ?? "" },
                                set: { model.inputValues[spec.key] = $0 }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.ripul(.subheadline))
                        .disabled(model.isBusy || !model.canRun)
                    }
                }
            }

            Button {
                Task { await model.executeDeclarative(bridge: bridge) }
            } label: {
                HStack(spacing: 6) {
                    if model.isBusy {
                        RenderServerSpinner(size: 16)
                    }
                    Text(model.runLabel)
                        .font(.ripul(.subheadline, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isBusy || !model.canRun)

            ForEach(model.outputRows) { row in
                HStack {
                    Text(row.label)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                    Spacer()
                    Text(row.value)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var cmsCardControls: some View {
        let def = model.cmsDefinition
        let subtitle = def?.widget?.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? (def?.widget?.subtitle ?? "")
            : (def?.description ?? "")
        let summary = model.cmsLiveState?.summary
        let pills = cmsCardPills(summary: summary, highlights: def?.widget?.highlights ?? [])
        return VStack(alignment: .leading, spacing: 10) {
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.ripul(.footnote))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(2)
            }
            if let summary, summary.totalQuestions > 0 {
                let pct = Int(round((Double(summary.decidedQuestions) / Double(max(1, summary.totalQuestions))) * 100))
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(
                            summary.openQuestions == 0
                                ? "\(summary.decidedQuestions) of \(summary.totalQuestions) decided · All settled"
                                : "\(summary.decidedQuestions) of \(summary.totalQuestions) decided · \(summary.openQuestions) open"
                        )
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(summary.openQuestions == 0 ? Color.ripul(.success) : Color.ripul(.text))
                        Spacer()
                        Text("\(pct)%")
                            .font(.ripul(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    ProgressView(value: Double(summary.decidedQuestions), total: Double(max(1, summary.totalQuestions)))
                        .tint(summary.openQuestions == 0 ? .ripul(.success) : .ripul(.accent))
                }
            }
            if pills.count == 1, let only = pills.first {
                Text(only.text)
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(only.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(only.color.opacity(0.12), in: Capsule())
            } else if pills.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(pills) { pill in
                            Text(pill.text)
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(pill.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(pill.color.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private struct CmsCardPill: Identifiable {
        let id: String
        let text: String
        let color: Color
    }

    private func cmsCardPills(
        summary: CmsArtefactLiveSummary?,
        highlights: [CmsArtefactWidgetHighlightData]
    ) -> [CmsCardPill] {
        var out: [CmsCardPill] = []
        if let summary, summary.checklistTotal > 0 {
            let done = summary.checklistDone == summary.checklistTotal
            out.append(CmsCardPill(
                id: "checklist",
                text: "Checklist: \(summary.checklistDone)/\(summary.checklistTotal)",
                color: done ? .ripul(.success) : .ripul(.accent)
            ))
        }
        if let openBugs = summary?.openBugs, openBugs > 0 {
            out.append(CmsCardPill(
                id: "bugs",
                text: "\(openBugs) active \(openBugs == 1 ? "bug" : "bugs")",
                color: .ripul(.warning)
            ))
        }
        for h in highlights {
            let color: Color = {
                switch h.tone {
                case "success": return .ripul(.success)
                case "warning": return .ripul(.warning)
                case "danger": return .ripul(.danger)
                case "info": return .ripul(.accent)
                default: return .ripul(.textSecondary)
                }
            }()
            out.append(CmsCardPill(id: "hl-\(h.id)", text: "\(h.label): \(h.value)", color: color))
        }
        return out
    }

    private var fullPageSheet: some View {
        NavigationStack {
            Group {
                if model.runtime == "cms/v1", let cmsDef = model.cmsDefinition {
                    CmsArtefactView(
                        artefactId: model.artefactId,
                        revision: model.revision,
                        definition: cmsDef,
                        project: model.cmsProject,
                        canRun: model.canRun,
                        baseURL: URL(string: RipulDomain.llmProxyURL)!,
                        getToken: { PendingQuestionStore.shared.historyToken() },
                        bridge: bridge
                    )
                    .onDisappear {
                        Task { await model.refreshCmsState() }
                    }
                } else if model.runtime == "declarative/v1" {
                    ScrollView {
                        declarativeControls
                            .padding(16)
                    }
                } else if model.pageDocument != nil {
                    NativeWebArtefactFrameView(
                        model: model,
                        bridge: bridge,
                        surface: "page",
                        isScrollable: true
                    )
                    .ignoresSafeArea(edges: .bottom)
                } else if model.runtime == "cms/v1" {
                    VStack(spacing: 12) {
                        if model.isLoading {
                            ProgressView()
                            Text("Loading artefact…")
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.textSecondary))
                        } else {
                            Text("Could not load this artefact directly in chat.")
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.textSecondary))
                            Button("Retry") {
                                Task { await model.reload(bridge: bridge) }
                            }
                            .ripulProminentButtonStyle()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        if model.cmsDefinition == nil && !model.isLoading {
                            await model.reload(bridge: bridge)
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Loading artefact page…")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(model.title.isEmpty ? "Artefact" : model.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back to chat") {
                        isFullPagePresented = false
                    }
                }
            }
        }
    }

    private func statusBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.ripulIcon(size: 14))
                .foregroundStyle(isError ? Color.ripul(.danger) : Color.ripul(.info))
            Text(text)
                .font(.ripul(.footnote))
                .foregroundStyle(.ripul(.text))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill((isError ? Color.ripul(.danger) : Color.ripul(.info)).opacity(0.1))
        )
    }
}

// MARK: - 7. Task Notification, System Status, Error, and CLI Seam Rows

@available(iOS 16.0, macOS 14.0, *)
private struct NativeTaskNotificationRowView: View {
    let notification: NativeTaskNotification

    var body: some View {
        let isOk = notification.status == "completed"
        let isFailed = notification.status == "failed" || notification.status == "error"
        let iconName = isOk ? "checkmark.circle.fill" : isFailed ? "xmark.circle.fill" : "clock.fill"
        let iconColor: Color = isOk ? .ripul(.success) : isFailed ? .ripul(.danger) : .ripul(.textSecondary)
        let displayText = notification.summary ?? notification.taskId ?? "Task completed"

        HStack(alignment: .top, spacing: 6) {
            Image(systemName: iconName)
                .font(.ripulIcon(size: 12))
                .foregroundStyle(iconColor)
                .padding(.top, 1)
            Text(displayText)
                .font(.ripul(.footnote))
                .foregroundStyle(.ripul(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ripul(.textSecondary).opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.ripul(.textSecondary).opacity(0.18), lineWidth: 0.5))
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeSystemStatusRowView: View {
    let message: NativeChatMessage

    var body: some View {
        let info = message.systemStatus
        let text = info?.message.isEmpty == false ? info!.message : message.content
        let isShared = info?.isSharedEvent ?? true
        let severity = info?.severity ?? "info"

        if isShared {
            HStack {
                Spacer(minLength: 20)
                Text(text)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.ripul(.text).opacity(0.05), in: Capsule())
                Spacer(minLength: 20)
            }
            .padding(.vertical, 2)
            .accessibilityIdentifier("NativeChat.systemStatus.\(message.id)")
        } else {
            let color: Color = severity == "error" ? .ripul(.danger) : severity == "warning" ? .ripul(.warning) : .ripul(.info)
            let symbol = severity == "error" ? "exclamationmark.triangle.fill" : severity == "warning" ? "exclamationmark.circle.fill" : "info.circle.fill"
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol)
                    .font(.ripulIcon(size: 13))
                    .foregroundStyle(color)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    if let title = info?.title, !title.isEmpty {
                        Text(title)
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                    }
                    Text(text)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(color.opacity(0.25), lineWidth: 1))
            .accessibilityIdentifier("NativeChat.systemStatus.\(message.id)")
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeErrorRowView: View {
    let message: NativeChatMessage
    @NativeRowState("error.showDetails") private var showDetails = false
    @State private var copied = false

    var body: some View {
        let title = message.errorInfo?.title ?? "Error"
        let bodyText = message.errorInfo?.message ?? (message.content.isEmpty ? (message.summary ?? "An error occurred") : message.content)
        let details = message.errorInfo?.details

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.ripulIcon(size: 15))
                    .foregroundStyle(.ripul(.danger))
                Text(title)
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.danger))
                Spacer()
                Button {
                    copyToClipboard([title, bodyText, details].compactMap { $0 }.joined(separator: "\n\n"))
                    copied = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.ripulIcon(size: 12))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                .buttonStyle(.plain)
            }

            Text(bodyText)
                .font(.ripul(.callout))
                .foregroundStyle(.ripul(.text))
                .textSelection(.enabled)

            if let details, !details.isEmpty {
                DisclosureGroup("Technical Details", isExpanded: $showDetails) {
                    NativeToolCodeBlock(text: details, syntax: .automatic)
                        .padding(.top, 6)
                }
                .font(.ripul(.caption, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(12)
        .background(Color.ripul(.danger).opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.ripul(.danger).opacity(0.35), lineWidth: 1)
        )
        .accessibilityIdentifier("NativeChat.error.\(message.id)")
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeCliEventSeamRowView: View {
    let messageId: String
    let event: NativeCliEventInfo
    let bridge: AgentBridge?
    let chatId: String?
    /// A coding agent's sign-in notice: Sign in to <agent> and Send again under it (NativeAgentSignIn).
    private let signIn: NativeAgentSignIn?
    @NativeRowState("cliEvent.expanded") private var expanded = false
    @State private var sending = false
    @Environment(\.openURL) private var openURL

    init(messageId: String, event: NativeCliEventInfo, bridge: AgentBridge? = nil, chatId: String? = nil) {
        self.messageId = messageId
        self.event = event
        self.bridge = bridge
        self.chatId = chatId
        signIn = event.kind == "signin" ? NativeAgentSignIn(rawJson: event.rawJson) : nil
    }

    private var accentColor: Color {
        switch event.accent {
        case "success": return .ripul(.success)
        case "warning": return .ripul(.warning)
        case "error": return .ripul(.danger)
        case "info": return .ripul(.info)
        default: return .ripul(.textTertiary)
        }
    }

    private var iconName: String {
        switch event.kind {
        case "compact_boundary", "compaction": return "arrow.down.right.and.arrow.up.left"
        case "vcs": return event.label.lowercased().contains("push") ? "arrow.up.circle" : "point.topleft.down.curvedto.point.bottomright.up"
        case "hook": return "link"
        case "model_refusal": return "exclamationmark.shield"
        case "permission_denied": return "hand.raised.slash"
        case "rate_limit": return "speedometer"
        case "signin": return "person.crop.circle.badge.exclamationmark"
        case "claude_limit": return "hourglass"
        case "api_retry": return "arrow.clockwise"
        case "session_title": return "pencil"
        case "tool_inventory": return "wrench.and.screwdriver"
        case "shell_output": return "terminal"
        default: return "curlybraces"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if event.rawJson != nil || event.content != nil {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                }
            } label: {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(Color.ripul(.separator))
                        .frame(minWidth: 12, maxWidth: .infinity, maxHeight: 1)

                    Image(systemName: iconName)
                        .font(.ripulIcon(size: 11))
                        .foregroundStyle(accentColor)

                    Text(event.codeLabel ? event.label : event.label.uppercased())
                        .font(event.codeLabel ? .ripul(size: 10, family: .code) : .ripul(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if let detail = event.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.ripul(size: 10))
                            .foregroundStyle(.ripul(.textTertiary))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }

                    ForEach(Array(event.chips.enumerated()), id: \.offset) { _, chip in
                        Text(chip)
                            .font(.ripul(size: 10, family: .code))
                            .foregroundStyle(.ripul(.textSecondary))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(Color.ripul(.separator), lineWidth: 1)
                            )
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Rectangle()
                        .fill(Color.ripul(.separator))
                        .frame(minWidth: 12, maxWidth: .infinity, maxHeight: 1)
                }
            }
            .buttonStyle(.plain)

            if let content = event.content, !content.isEmpty {
                Text(content)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 10)
            }

            // Straight to that agent's accounts on that Mac, then the message again (Peter, 11 November 2026:
            // "a card in chat (for all sign ins) so we can take them straight into account sign up").
            if let signIn, !signIn.resolved {
                HStack(spacing: 8) {
                    Button {
                        if let link = signIn.accountLink { openURL(link) }
                    } label: {
                        Label("Sign in to \(signIn.agentName)", systemImage: "person.badge.key")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("NativeChat.signIn.open.\(messageId)")
                    Button(sending ? "Sending…" : "Send again") { sendAgain() }
                        .buttonStyle(.bordered)
                        .disabled(sending || bridge == nil)
                        .accessibilityIdentifier("NativeChat.signIn.sendAgain.\(messageId)")
                }
                .ripulEvenButtons()
                .controlSize(.small)
                .font(.ripul(.caption, weight: .semibold)) // theme-mapping: new; the notice's buttons, as its caption
                .padding(.horizontal, 10)
            }

            if expanded, let rawJson = event.rawJson, !rawJson.isEmpty {
                NativeToolCodeBlock(text: rawJson, title: event.label, titleFont: .ripul(.caption), syntax: .json)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("NativeChat.cliEvent.\(messageId)")
    }

    /// The web side sends the message the agent never answered, once, and marks the notice
    /// (nativeChatMessageForwarder `sendSignInOn`); the notice then reads "can reply again" and its
    /// buttons go. If nothing comes back, the button is offered again after a while.
    private func sendAgain() {
        guard let bridge, !sending else { return }
        sending = true
        bridge.send([
            "type": "agent-framework:nativeChat:action",
            "op": "sendSignInOn",
            "chatId": chatId ?? bridge.currentSourceChatId ?? "",
            "messageId": messageId,
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { sending = false }
    }
}

// MARK: - 8. Shared Rich Markdown + Code Block Renderer, Table View, Avatars, and Swipe-to-Reply

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatStructuredTableView: View {
    let table: NativeMessageTable
    let options: [NativeAskUser.Option]
    let disabled: Bool
    let onSelect: (NativeAskUser.Option) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(table.columns) { col in
                        Text(col.label)
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.ripul(.text).opacity(0.08))
                    }
                }

                Divider()
                    .gridCellUnsizedAxes(.horizontal)

                ForEach(Array(table.rows.enumerated()), id: \.offset) { idx, row in
                    let option = table.matchingOption(for: row, options: options)
                    let link = row["_link"].flatMap(URL.init(string:))
                    let interactive = !disabled && (option != nil || link != nil)
                    GridRow {
                        ForEach(table.columns) { col in
                            Button {
                                if let option { onSelect(option) }
                                if let link { openURL(link) }
                            } label: {
                                Text(row[col.key] ?? "")
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(interactive ? .info : .textSecondary))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(idx.isMultiple(of: 2) ? Color.clear : Color.ripul(.text).opacity(0.03))
                            }
                            .buttonStyle(.plain)
                            .disabled(!interactive)
                        }
                    }
                }
            }
            // scroll-ok: clips striped table rows to border
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.ripul(.separator), lineWidth: 1)
            )
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeParticipantAvatarView: View {
    let name: String
    let avatarUrl: String?
    let identity: String
    var size: CGFloat = 32

    var body: some View {
        RipulAvatarView(
            name: name,
            avatarUrl: avatarUrl,
            identity: identity,
            size: size
        )
    }
}

/// Background fill, rounded outline, and optional inner vertical accent stripe for
/// `NativeAdaptiveGroupBubbleLayout`. Uses a `ZStack` of `RoundedRectangle` shapes so
/// it always expands to the full proposed bubble `(width, height)` even when `showsStripe`
/// is `false` (an `HStack` containing only a `Spacer` collapses to height 0).
struct NativeAdaptiveBubbleChromeView: View {
    let leading: Bool
    let showsStripe: Bool
    let showsAccentTint: Bool
    let stroke: Color
    let lineWidth: CGFloat
    var customFill: Color? = nil
    var cornerRadius: CGFloat = 10

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let customFill {
                shape.fill(customFill)
            } else {
                shape.fill(Color.ripul(.surface))
                if showsAccentTint {
                    shape.fill(Color.ripul(.accent).opacity(0.08))
                }
            }
            if showsStripe {
                HStack(spacing: 0) {
                    if leading {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.ripul(.accent).opacity(0.75))
                            .frame(width: 3)
                            .padding(.vertical, 5)
                            .padding(.leading, 3)
                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.ripul(.accent))
                            .frame(width: 3)
                            .padding(.vertical, 5)
                            .padding(.trailing, 3)
                    }
                }
            }
            shape.strokeBorder(stroke, lineWidth: lineWidth)
        }
    }
}

/// Layout for room chat bubbles with a sender tab cut into the top border:
/// - Left-aligned agent / other-chat / notice bubbles: icon + name sit in a top-left
///   `NativeEdgeCutIn` tab (no floating header above or icon gutter beside).
/// - Right-aligned human bubbles: sender name sits in a top-right `NativeEdgeCutIn`
///   tab while the person's 30pt circular photo avatar stays beside the bubble on the right.
/// Subviews (always 4): `[0: chrome, 1: avatar, 2: content, 3: tab]`.
@available(iOS 16.0, macOS 14.0, *)
struct NativeRoomTabBubbleLayout: Layout {
    var alignment: HorizontalAlignment
    var showsSideAvatar: Bool
    var showAvatar: Bool = true
    var hasTab: Bool
    /// Split room messages (`splitTallMessages`) force part 0 to span `maxBubbleWidth`
    /// with `bottomPad = 0` so part 0 aligns flush with `partRoomBubble` (part 1..N).
    var forceFullWidth: Bool = false
    var bottomPad: CGFloat = 10

    private let sideAvatarSize: CGFloat = 30
    private let avatarGap: CGFloat = 8
    private let oppositeMargin: CGFloat = 36
    private let topClearance: CGFloat = NativeEdgeMetrics.pillHeight / 2
    private let padX: CGFloat = 12
    private let padTop: CGFloat = 14
    private let tabEdgeInset: CGFloat = 10

    /// Drops the redundant "(sent a message)" suffix everywhere, and all
    /// agent-comms parenthetical suffixes inside rooms.
    static func cleanSenderLabel(_ raw: String?, isRoom: Bool) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let suffixes = isRoom
            ? [" (sent a message)", " (replied)", " (sent a task)"]
            : [" (sent a message)"]
        for suffix in suffixes where trimmed.hasSuffix(suffix) {
            return String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    struct Metrics {
        var totalWidth: CGFloat
        var totalHeight: CGFloat
        var bubbleSize: CGSize
        var contentSize: CGSize
        var tabSize: CGSize
    }

    struct Cache {
        var width: CGFloat?
        var alignment: HorizontalAlignment?
        var showsSideAvatar: Bool?
        var showAvatar: Bool?
        var hasTab: Bool?
        var forceFullWidth: Bool?
        var bottomPad: CGFloat?
        var metrics: Metrics?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    private func computeMetrics(proposal: ProposedViewSize, subviews: Subviews) -> Metrics {
        let totalWidth = max(200, proposal.width ?? 340)
        guard subviews.count == 4 else {
            return Metrics(totalWidth: totalWidth, totalHeight: 44, bubbleSize: .zero, contentSize: .zero, tabSize: .zero)
        }
        let contentView = subviews[2]
        let tabView = subviews[3]
        let maxBubbleWidth = showsSideAvatar
            ? max(140, totalWidth - sideAvatarSize - avatarGap - oppositeMargin)
            : (alignment == .trailing ? max(140, totalWidth - oppositeMargin) : totalWidth)
        let maxTabWidth = max(60, maxBubbleWidth - tabEdgeInset * 2)
        let tabSize = hasTab
            ? tabView.sizeThatFits(ProposedViewSize(width: maxTabWidth, height: NativeEdgeMetrics.cutInHeight))
            : .zero
        let maxContentWidth = max(80, maxBubbleWidth - padX * 2)
        let contentSize = contentView.sizeThatFits(ProposedViewSize(width: maxContentWidth, height: nil))
        let minTabBubbleWidth = hasTab ? (tabSize.width + tabEdgeInset * 2 + 8) : 0
        let bubbleWidth = forceFullWidth
            ? maxBubbleWidth
            : min(maxBubbleWidth, max(contentSize.width + padX * 2, minTabBubbleWidth))
        let bubbleHeight = padTop + contentSize.height + bottomPad
        let bodyHeight = max((showsSideAvatar && showAvatar) ? sideAvatarSize : 0, bubbleHeight)
        return Metrics(
            totalWidth: totalWidth,
            totalHeight: topClearance + bodyHeight,
            bubbleSize: CGSize(width: bubbleWidth, height: bubbleHeight),
            contentSize: contentSize,
            tabSize: tabSize
        )
    }

    private func metrics(_ proposal: ProposedViewSize, _ subviews: Subviews, _ cache: inout Cache) -> Metrics {
        guard NativeChatPerformance.isEnabled(.groupBubbleCache) else {
            return computeMetrics(proposal: proposal, subviews: subviews)
        }
        let width = max(200, proposal.width ?? 340)
        if cache.width == width,
           cache.alignment == alignment,
           cache.showsSideAvatar == showsSideAvatar,
           cache.showAvatar == showAvatar,
           cache.hasTab == hasTab,
           cache.forceFullWidth == forceFullWidth,
           cache.bottomPad == bottomPad,
           let kept = cache.metrics {
            return kept
        }
        let measured = computeMetrics(proposal: proposal, subviews: subviews)
        cache = Cache(
            width: width,
            alignment: alignment,
            showsSideAvatar: showsSideAvatar,
            showAvatar: showAvatar,
            hasTab: hasTab,
            forceFullWidth: forceFullWidth,
            bottomPad: bottomPad,
            metrics: measured
        )
        return measured
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let m = metrics(proposal, subviews, &cache)
        return CGSize(width: m.totalWidth, height: m.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 4 else { return }
        let m = metrics(ProposedViewSize(width: bounds.width, height: bounds.height), subviews, &cache)
        let chromeView = subviews[0]
        let avatarView = subviews[1]
        let contentView = subviews[2]
        let tabView = subviews[3]
        let isTrailing = alignment == .trailing

        let bubbleX: CGFloat
        if isTrailing {
            if showsSideAvatar {
                let avatarX = bounds.maxX - sideAvatarSize
                let avatarY = bounds.maxY - sideAvatarSize
                if showAvatar {
                    avatarView.place(
                        at: CGPoint(x: avatarX, y: avatarY),
                        anchor: .topLeading,
                        proposal: ProposedViewSize(width: sideAvatarSize, height: sideAvatarSize)
                    )
                } else {
                    avatarView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                }
                bubbleX = avatarX - avatarGap - m.bubbleSize.width
            } else {
                avatarView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                bubbleX = bounds.maxX - m.bubbleSize.width
            }
        } else {
            if showsSideAvatar {
                let avatarY = bounds.maxY - sideAvatarSize
                if showAvatar {
                    avatarView.place(
                        at: CGPoint(x: bounds.minX, y: avatarY),
                        anchor: .topLeading,
                        proposal: ProposedViewSize(width: sideAvatarSize, height: sideAvatarSize)
                    )
                } else {
                    avatarView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                }
                bubbleX = bounds.minX + sideAvatarSize + avatarGap
            } else {
                avatarView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                bubbleX = bounds.minX
            }
        }

        let bubbleY = bounds.maxY - m.bubbleSize.height
        chromeView.place(
            at: CGPoint(x: bubbleX, y: bubbleY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: m.bubbleSize.width, height: m.bubbleSize.height)
        )
        contentView.place(
            at: CGPoint(x: bubbleX + padX, y: bubbleY + padTop),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: max(0, m.bubbleSize.width - padX * 2), height: m.contentSize.height)
        )
        if hasTab {
            let tabW = min(m.tabSize.width, max(40, m.bubbleSize.width - tabEdgeInset * 2))
            let tabH = m.tabSize.height > 0 ? m.tabSize.height : NativeEdgeMetrics.cutInHeight
            let tabX = isTrailing
                ? (bubbleX + m.bubbleSize.width - tabEdgeInset - tabW)
                : (bubbleX + tabEdgeInset)
            let tabY = bubbleY - tabH * 0.5
            tabView.place(
                at: CGPoint(x: tabX, y: tabY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: tabW, height: tabH)
            )
        } else {
            tabView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
        }
    }
}

/// Adaptive layout for avatar-bearing group and room messages: measures the bubble at
/// both the side-by-side width (next to the avatar) and the full underneath width, and
/// converts to placing the bubble underneath the `[Avatar + Sender]` header row
/// when and only when doing so results in net-net less vertical height.
/// Supports both `.leading` (incoming group / agent room posts) and `.trailing`
/// (human messages in rooms).
@available(iOS 16.0, macOS 14.0, *)
struct NativeAdaptiveGroupBubbleLayout: Layout {
    var alignment: HorizontalAlignment = .leading
    var hasSender: Bool
    var showsStripe: Bool = true
    /// Split messages (`splitTallMessages`) always lay out part 0 underneath the `[Avatar + Sender]`
    /// header at full `totalWidth` so part 0 aligns flush with `partAdaptiveBubble` (part 1..N)
    /// and the avatar never drops to the first join.
    var forceUnderneath: Bool = false
    var bottomPad: CGFloat = 10

    /// Text taller than this underneath is laid out underneath without measuring it beside the
    /// avatar (`groupBubbleMeasuresOnce`): a fifth narrower adds at least this much over the
    /// header's 28 pt.
    static let measuresOnceAbove: CGFloat = 200

    private let sideAvatarSize: CGFloat = 30
    private let headerAvatarSize: CGFloat = 24
    private let avatarGap: CGFloat = 8
    private let headerAvatarGap: CGFloat = 6
    private let headerBottomGap: CGFloat = 4
    private let trailingSpacer: CGFloat = 44
    private let stripeWidth: CGFloat = 3
    private let padX: CGFloat = 12
    private let padY: CGFloat = 10
    private let senderSpacing: CGFloat = 6

    private var stripeInset: CGFloat { showsStripe ? stripeWidth : 0 }

    struct Metrics {
        var useUnderneath: Bool
        var totalWidth: CGFloat
        var totalHeight: CGFloat
        var sideBubbleSize: CGSize
        var sideContentSize: CGSize
        var underBubbleSize: CGSize
        var underContentSize: CGSize
        var senderSize: CGSize
        var headerHeight: CGFloat
    }

    private func computeMetrics(proposal: ProposedViewSize, subviews: Subviews) -> Metrics {
        let totalWidth = max(200, proposal.width ?? 340)
        guard subviews.count == 4 else {
            return Metrics(
                useUnderneath: false,
                totalWidth: totalWidth,
                totalHeight: 44,
                sideBubbleSize: .zero,
                sideContentSize: .zero,
                underBubbleSize: .zero,
                underContentSize: .zero,
                senderSize: .zero,
                headerHeight: headerAvatarSize
            )
        }
        let senderView = subviews[2]
        let contentView = subviews[3]
        let stripe = stripeInset

        let maxSideBubbleWidth = max(140, totalWidth - sideAvatarSize - avatarGap - trailingSpacer)
        let maxSideContentWidth = max(80, maxSideBubbleWidth - stripe - padX * 2)
        let senderSize = hasSender
            ? senderView.sizeThatFits(ProposedViewSize(width: maxSideContentWidth, height: nil))
            : .zero
        // Split messages (`forceUnderneath`) and tall messages (`groupBubbleMeasuresOnce`)
        // always lay out underneath the `[Avatar + Sender]` header, measuring only once.
        if forceUnderneath || NativeChatPerformance.isEnabled(.groupBubbleMeasuresOnce) {
            let maxUnderContentWidth = max(120, totalWidth - stripe - padX * 2)
            let under = contentView.sizeThatFits(ProposedViewSize(width: maxUnderContentWidth, height: nil))
            if forceUnderneath || under.height > Self.measuresOnceAbove {
                let headerHeight = max(headerAvatarSize, senderSize.height)
                let bubbleWidth = forceUnderneath ? totalWidth : min(totalWidth, under.width + stripe + padX * 2)
                let bubble = CGSize(width: bubbleWidth, height: padY + bottomPad + under.height)
                return Metrics(useUnderneath: true, totalWidth: totalWidth,
                               totalHeight: headerHeight + headerBottomGap + bubble.height,
                               sideBubbleSize: .zero, sideContentSize: .zero,
                               underBubbleSize: bubble, underContentSize: under,
                               senderSize: senderSize, headerHeight: headerHeight)
            }
        }
        let sideContentSize = contentView.sizeThatFits(ProposedViewSize(width: maxSideContentWidth, height: nil))
        let sideInnerWidth = max(senderSize.width, sideContentSize.width)
        let sideBubbleWidth = min(maxSideBubbleWidth, sideInnerWidth + stripe + padX * 2)
        let sideSenderBlock = hasSender ? (senderSize.height + senderSpacing) : 0
        let sideBubbleHeight = padY * 2 + sideSenderBlock + sideContentSize.height
        let sideTotalHeight = max(sideAvatarSize, sideBubbleHeight)

        let maxUnderBubbleWidth = totalWidth
        let maxUnderContentWidth = max(120, maxUnderBubbleWidth - stripe - padX * 2)
        let underContentSize = contentView.sizeThatFits(ProposedViewSize(width: maxUnderContentWidth, height: nil))
        let underBubbleWidth = min(maxUnderBubbleWidth, underContentSize.width + stripe + padX * 2)
        let underBubbleHeight = padY * 2 + underContentSize.height
        let headerHeight = max(headerAvatarSize, senderSize.height)
        let underTotalHeight = headerHeight + headerBottomGap + underBubbleHeight

        let useUnderneath = underTotalHeight < sideTotalHeight - 0.5

        return Metrics(
            useUnderneath: useUnderneath,
            totalWidth: totalWidth,
            totalHeight: useUnderneath ? underTotalHeight : sideTotalHeight,
            sideBubbleSize: CGSize(width: sideBubbleWidth, height: sideBubbleHeight),
            sideContentSize: sideContentSize,
            underBubbleSize: CGSize(width: underBubbleWidth, height: underBubbleHeight),
            underContentSize: underContentSize,
            senderSize: senderSize,
            headerHeight: headerHeight
        )
    }

    /// The sizes measured for one width, from sizing to placing (`groupBubbleCache`).
    /// Cleared whenever the subviews change.
    struct Cache {
        var width: CGFloat?
        var alignment: HorizontalAlignment?
        var showsStripe: Bool?
        var forceUnderneath: Bool?
        var bottomPad: CGFloat?
        var metrics: Metrics?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    /// The metrics for `proposal`: kept from the last measurement at the same width when
    /// `groupBubbleCache` is on, so placing does not measure the text at both widths again.
    private func metrics(_ proposal: ProposedViewSize, _ subviews: Subviews, _ cache: inout Cache) -> Metrics {
        guard NativeChatPerformance.isEnabled(.groupBubbleCache) else {
            return computeMetrics(proposal: proposal, subviews: subviews)
        }
        let width = max(200, proposal.width ?? 340)
        if cache.width == width, cache.alignment == alignment, cache.showsStripe == showsStripe,
           cache.forceUnderneath == forceUnderneath, cache.bottomPad == bottomPad, let kept = cache.metrics {
            return kept
        }
        let measured = computeMetrics(proposal: proposal, subviews: subviews)
        cache = Cache(width: width, alignment: alignment, showsStripe: showsStripe,
                      forceUnderneath: forceUnderneath, bottomPad: bottomPad, metrics: measured)
        return measured
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let m = metrics(proposal, subviews, &cache)
        return CGSize(width: m.totalWidth, height: m.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 4 else { return }
        let m = metrics(ProposedViewSize(width: bounds.width, height: bounds.height), subviews, &cache)
        let chromeView = subviews[0]
        let avatarView = subviews[1]
        let senderView = subviews[2]
        let contentView = subviews[3]
        let isTrailing = alignment == .trailing
        let leadingStripe = isTrailing ? 0 : stripeInset
        let stripe = stripeInset

        if m.useUnderneath {
            let avatarY = bounds.minY + (m.headerHeight - headerAvatarSize) * 0.5
            let maxSenderW = max(60, bounds.width - headerAvatarSize - headerAvatarGap)
            if isTrailing {
                let avatarX = bounds.maxX - headerAvatarSize
                avatarView.place(
                    at: CGPoint(x: avatarX, y: avatarY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: headerAvatarSize, height: headerAvatarSize)
                )
                if hasSender {
                    let senderY = bounds.minY + (m.headerHeight - m.senderSize.height) * 0.5
                    let senderW = min(m.senderSize.width, maxSenderW)
                    senderView.place(
                        at: CGPoint(x: avatarX - headerAvatarGap - senderW, y: senderY),
                        anchor: .topLeading,
                        proposal: ProposedViewSize(width: senderW, height: m.senderSize.height)
                    )
                } else {
                    senderView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                }
            } else {
                avatarView.place(
                    at: CGPoint(x: bounds.minX, y: avatarY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: headerAvatarSize, height: headerAvatarSize)
                )
                if hasSender {
                    let senderY = bounds.minY + (m.headerHeight - m.senderSize.height) * 0.5
                    senderView.place(
                        at: CGPoint(x: bounds.minX + headerAvatarSize + headerAvatarGap, y: senderY),
                        anchor: .topLeading,
                        proposal: ProposedViewSize(width: maxSenderW, height: m.senderSize.height)
                    )
                } else {
                    senderView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                }
            }
            let bubbleX = isTrailing ? (bounds.maxX - m.underBubbleSize.width) : bounds.minX
            let bubbleY = bounds.minY + m.headerHeight + headerBottomGap
            chromeView.place(
                at: CGPoint(x: bubbleX, y: bubbleY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: m.underBubbleSize.width, height: m.underBubbleSize.height)
            )
            contentView.place(
                at: CGPoint(x: bubbleX + leadingStripe + padX, y: bubbleY + padY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: m.underBubbleSize.width - stripe - padX * 2, height: m.underContentSize.height)
            )
        } else {
            let avatarY = bounds.minY + m.totalHeight - sideAvatarSize
            let bubbleX: CGFloat
            if isTrailing {
                let avatarX = bounds.maxX - sideAvatarSize
                avatarView.place(
                    at: CGPoint(x: avatarX, y: avatarY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: sideAvatarSize, height: sideAvatarSize)
                )
                bubbleX = avatarX - avatarGap - m.sideBubbleSize.width
            } else {
                avatarView.place(
                    at: CGPoint(x: bounds.minX, y: avatarY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: sideAvatarSize, height: sideAvatarSize)
                )
                bubbleX = bounds.minX + sideAvatarSize + avatarGap
            }
            let bubbleY = bounds.minY + m.totalHeight - m.sideBubbleSize.height
            chromeView.place(
                at: CGPoint(x: bubbleX, y: bubbleY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: m.sideBubbleSize.width, height: m.sideBubbleSize.height)
            )
            let innerX = bubbleX + leadingStripe + padX
            let innerW = m.sideBubbleSize.width - stripe - padX * 2
            var contentY = bubbleY + padY
            if hasSender {
                senderView.place(
                    at: CGPoint(x: innerX, y: contentY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: innerW, height: m.senderSize.height)
                )
                contentY += m.senderSize.height + senderSpacing
            } else {
                senderView.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
            }
            contentView.place(
                at: CGPoint(x: innerX, y: contentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: innerW, height: m.sideContentSize.height)
            )
        }
    }
}

/// The pills on a bubble's edges, as the web chat sizes them (`bubbleActionToolbar.ts`).
private enum NativeEdgeMetrics {
    /// Every pill a tap reveals (the open respondent label and the actions): one
    /// height, so the row reads as one family (the web's LOZENGE_HEIGHT).
    static let pillHeight: CGFloat = 22
    /// A compact label cut into an edge at rest: the respondent label, the time.
    static let cutInHeight: CGFloat = 16

    // How the pills come and go: as the system's edit menu (Cut, Copy, Paste) does.
    // Measured on iOS 27 with `layer_animations` trace on `_UIEditMenuListView`
    // (11 Nov 2026): it grows from a fifth of its size and clear to its own, about
    // the point on its edge facing the selection, scale and opacity on one spring
    // (fitted: response 0.266 s, damping 0.88, settled in about 220 ms, 0.3 %
    // overshoot); it shrinks back into that point the same way, a little slower
    // (response 0.322 s, damping 0.86). Its size changes, not only its look: the
    // glass is drawn at each size, as `UIKit` draws the menu's.

    /// The size the pills grow from and shrink back to.
    static let revealScale: CGFloat = 0.2
    static let revealSpring = Animation.spring(response: 0.266, dampingFraction: 0.88)
    static let dismissSpring = Animation.spring(response: 0.322, dampingFraction: 0.86)

    /// The point the pills grow out of: where the tap landed across them, held to
    /// their own span (the menu grows from the selection, or the nearest end of
    /// itself), on their middle, which sits on the bubble's edge. Both in global
    /// coordinates; with no tap, their middle.
    static func revealAnchor(tapX: CGFloat?, in frame: CGRect) -> UnitPoint {
        guard let tapX, frame.width > 0 else { return .center }
        return UnitPoint(x: min(max((tapX - frame.minX) / frame.width, 0), 1), y: 0.5)
    }

    /// The respondent pill's coming and going, each way with its own spring. It holds
    /// no `Menu`, so a transition is safe for it (`NativeEdgePills`).
    @available(iOS 17.0, macOS 14.0, *)
    static func reveal(from tapX: CGFloat?) -> some Transition {
        AsymmetricTransition(
            insertion: NativeEdgePillReveal(tapX: tapX).animation(revealSpring),
            removal: NativeEdgePillReveal(tapX: tapX).animation(dismissSpring)
        )
    }

    /// What the pills replace, or what shows beside them (the resting label, the
    /// time): a fade in step with them.
    static let besidePills = AnyTransition.asymmetric(
        insertion: .opacity.animation(revealSpring),
        removal: .opacity.animation(dismissSpring)
    )
    static let replacedByPills = AnyTransition.asymmetric(
        insertion: .opacity.animation(dismissSpring),
        removal: .opacity.animation(revealSpring)
    )

    /// Liquid Glass, from iOS 26 and macOS 26, as the system's edit menu is.
    static var usesGlass: Bool {
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }
}

/// A row's tap-revealed pills: mounted hidden, then grown in; shrunk, then dropped.
/// Kept by the row and animated in its own transaction, with the reveal effect left on
/// while they are mounted, for two things measured in ThermalChecks
/// `ChatEdgePillRevealTests` (11 Nov 2026):
/// - A row is hosted in its own controller (`NativeChatListRowMarkerView`): the chat's
///   `withAnimation` never reaches it, and its new `rootView` arrives in a layout pass
///   run without animation, so pills shown straight from `isToolbarOpen` came and went
///   in one frame.
/// - The Speak pill is a `Menu`, which UIKit draws in a view of its own. When the pills
///   came and went by a transition, that view was laid out at the window's corner for a
///   frame as each insertion ended. A lab `Menu` pill did it with either kind of
///   transition, and never with the effect left on.
@available(iOS 17.0, macOS 14.0, *)
private struct NativeEdgePills: DynamicProperty {
    /// What was last asked for.
    @State private var wanted = false
    /// Whether the pills exist: from an opening until its closing has finished.
    @State private(set) var mounted = false
    /// Whether they are out, as the reveal animates it.
    @State private(set) var shown = false
    /// Where the tap that opened them landed, in global x: they grow out of it.
    @State private(set) var tapX: CGFloat? = nil

    /// Grows them out of `tapX`, or shrinks them back into where they grew from.
    func set(_ show: Bool, from tapX: CGFloat? = nil) {
        let wasWanted = wanted
        wanted = show
        if show {
            guard !wasWanted else { return }
            if mounted {
                // Called back while closing: they turn round where they are.
                withAnimation(NativeEdgeMetrics.revealSpring) { shown = true }
            } else {
                if let tapX { self.tapX = tapX }
                // Mounted hidden, then grown on the next turn, so the growth has a start.
                mounted = true
                DispatchQueue.main.async {
                    guard wanted, !shown else { return }
                    withAnimation(NativeEdgeMetrics.revealSpring) { shown = true }
                }
            }
        } else {
            guard wasWanted else { return }
            withAnimation(NativeEdgeMetrics.dismissSpring, completionCriteria: .logicallyComplete) {
                shown = false
            } completion: {
                if !wanted { mounted = false }
            }
        }
    }

    /// A row that comes back with its toolbar open shows its pills at once.
    func appear(open: Bool) {
        guard wanted != open || mounted != open || shown != open else { return }
        wanted = open
        mounted = open
        shown = open
    }
}

@available(iOS 17.0, macOS 14.0, *)
private extension View {
    /// Keeps a row's pills with the chat's open toolbar (`isToolbarOpen`): another row
    /// opening, or the chat scrolling, closes them as a tap on this row would.
    func edgePills(_ pills: NativeEdgePills, follow isOpen: Bool) -> some View {
        onAppear { pills.appear(open: isOpen) }
            .onChange(of: isOpen) { _, open in pills.set(open) }
    }

    /// Pills mounted for as long as `pills` holds them, growing and shrinking by the
    /// reveal effect, which stays on (see `NativeEdgePills`).
    func edgePillsReveal(_ pills: NativeEdgePills) -> some View {
        modifier(NativeEdgePillRevealEffect(shown: pills.shown, tapX: pills.tapX))
    }
}

/// A tap's pills growing out of where it landed and shrinking back into it, as the
/// system's edit menu does (`NativeEdgeMetrics`). Applied to the pills from outside:
/// each pill's glass is inside, so it scales and fades with them, as the menu's
/// does under its own transform; nothing over a glass view reaches its glass.
@available(iOS 17.0, macOS 14.0, *)
private struct NativeEdgePillReveal: Transition {
    let tapX: CGFloat?

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(NativeEdgePillRevealEffect(shown: phase.isIdentity, tapX: tapX))
    }
}

@available(iOS 17.0, macOS 14.0, *)
private struct NativeEdgePillRevealEffect: ViewModifier {
    let shown: Bool
    let tapX: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // With Reduce Motion they only fade, as the system's own menus do.
        let scale = shown || reduceMotion ? 1 : NativeEdgeMetrics.revealScale
        let opacity: Double = shown ? 1 : 0
        content.visualEffect { [tapX] effect, proxy in
            effect
                .scaleEffect(scale, anchor: NativeEdgeMetrics.revealAnchor(tapX: tapX, in: proxy.frame(in: .global)))
                .opacity(opacity)
        }
        // Out of reach while hidden or on their way.
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
    }
}

/// A pill's ground: Liquid Glass from iOS 26 and macOS 26, interactive so it
/// answers the finger as the system's glass buttons do; before that, the bubble's
/// surface with a hairline, as the web chat draws it.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeEdgePillSurface: ViewModifier {
    /// The hairline before glass.
    let outline: Color

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            // Untinted: the words carry any colour, so the glass stays glass.
            content
                .contentShape(Capsule())
                .ripulGlassEffect(.regular.interactive(), in: .capsule, site: "pill")
        } else {
            content.background(
                Capsule()
                    .fill(Color.ripul(.surface)) // theme-mapping: the pills' fill before glass, moved here unchanged
                    .overlay(Capsule().strokeBorder(outline, lineWidth: 1))
            )
        }
    }
}

/// A pill's press: the glass answers the finger itself, so nothing dims its words;
/// before glass, the plain style's dimming.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeEdgePillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && !NativeEdgeMetrics.usesGlass ? 0.6 : 1)
    }
}

/// What a tap on a bubble reveals, cut into its top edge as the web chat's
/// bubbleActions are: centred on the edge, after `leading` at the left,
/// right-aligned, scrolling on their own when they do not fit. Drawn over the
/// bubble, so opening them moves nothing: a row above it pushed the bubble down
/// (Peter, 27 Oct 2026).
@available(iOS 17.0, macOS 14.0, *)
private struct NativeEdgeActions<Leading: View, Actions: View>: View {
    /// The row's `NativeEdgePills`, as values: a view holding the property itself would
    /// get state of its own.
    let mounted: Bool
    let shown: Bool
    let tapX: CGFloat?
    let fullLabelHeadroom: CGFloat
    let leading: Leading
    let actions: (_ compact: Bool) -> Actions

    init(
        mounted: Bool,
        shown: Bool,
        tapX: CGFloat?,
        fullLabelHeadroom: CGFloat = 0,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder actions: @escaping (_ compact: Bool) -> Actions
    ) {
        self.mounted = mounted
        self.shown = shown
        self.tapX = tapX
        self.fullLabelHeadroom = fullLabelHeadroom
        self.leading = leading()
        self.actions = actions
    }

    var body: some View {
        HStack(spacing: 8) {
            leading
                .layoutPriority(1)
            // The frame stays when the pills go, so they grow and shrink inside it
            // about their own span, not the row's. When full labels don't fit beside
            // a long model pill (e.g. "Gemini 4 Neon Xhigh" + Reply/Copy/Pinned),
            // step cleanly down to compact icon-only glass pills before scrolling.
            ZStack(alignment: .trailing) {
                if mounted {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { actions(false) }
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.leading, fullLabelHeadroom)
                        HStack(spacing: 5) { actions(true) }
                            .fixedSize(horizontal: true, vertical: false)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) { actions(true) }
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .ripulHideScrollEdgeEffects()
                    }
                    .modifier(NativeEdgePillRevealEffect(shown: shown, tapX: tapX))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.top) { $0[VerticalAlignment.center] }
    }
}

/// A compact label cut into a bubble's edge, as the web chat's resting respondent
/// label and its time are: in the bubble's own fill, so its inner half is the
/// bubble, with only the half outside it outlined, in the bubble's border colour.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeEdgeCutIn<Content: View>: View {
    let edge: VerticalEdge
    /// The bubble's fill, opaque: its ground, then what is laid over it.
    let ground: Color
    let tint: Color
    let outline: Color
    let content: Content

    init(edge: VerticalEdge, ground: Color, tint: Color, outline: Color, @ViewBuilder content: () -> Content) {
        self.edge = edge
        self.ground = ground
        self.tint = tint
        self.outline = outline
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, 6)
            .frame(height: NativeEdgeMetrics.cutInHeight)
            .background {
                Capsule().fill(ground)
                Capsule().fill(tint)
                Capsule()
                    .strokeBorder(outline, lineWidth: 1)
                    .mask(alignment: edge == .top ? .top : .bottom) {
                        Rectangle().frame(height: NativeEdgeMetrics.cutInHeight / 2)
                    }
            }
    }
}

/// A bubble's time, cut into its bottom edge at the right while its actions show.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeEdgeTime: View {
    let timestamp: Double
    let ground: Color
    let tint: Color
    let outline: Color

    var body: some View {
        NativeEdgeCutIn(edge: .bottom, ground: ground, tint: tint, outline: outline) {
            Text(formatTimestamp(timestamp))
                .font(.ripul(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.ripul(.textTertiary))
        }
        .padding(.trailing, 10)
        // Centred on the bottom edge. Shown behind an `if`, an overlay drops
        // its alignment guides, so it is moved by half its height instead.
        .offset(y: NativeEdgeMetrics.cutInHeight / 2)
        .transition(NativeEdgeMetrics.besidePills)
        .accessibilityIdentifier("NativeChat.time")
    }
}

/// One toolbar for assistant panels and incoming cross-chat messages.
@available(iOS 16.0, macOS 14.0, *)
private struct NativeMessageActions: View {
    let message: NativeChatMessage
    let bridge: AgentBridge?
    let includesSpeech: Bool
    var compact: Bool = false
    var copiedFeedback: Binding<Bool>? = nil
    var presentation: NativeChatPresentationConfig = .default
    let onReply: (() -> Void)?
    @State private var localCopiedFeedback = false

    private var isCopied: Bool {
        copiedFeedback?.wrappedValue ?? localCopiedFeedback
    }

    private func setCopied(_ value: Bool) {
        if let copiedFeedback {
            copiedFeedback.wrappedValue = value
        } else {
            localCopiedFeedback = value
        }
    }

    var body: some View {
        let copyText = message.askUser?.question.isEmpty == false ? (message.askUser?.question ?? "") : message.content
        if let onReply, presentation.allowsBubbleAction("reply") {
            NativeBubbleActionLozenge(
                title: compact ? nil : "Reply",
                systemImage: "arrowshape.turn.up.left",
                accessibilityLabel: "Reply",
                action: onReply
            )
        }

        if presentation.allowsBubbleAction("copy") {
            NativeBubbleActionLozenge(
                title: compact ? nil : (isCopied ? "Copied" : "Copy"),
                systemImage: isCopied ? "checkmark" : "doc.on.doc",
                isActive: isCopied,
                accessibilityLabel: isCopied ? "Copied" : "Copy"
            ) {
                copyToClipboard(copyText)
                setCopied(true)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    setCopied(false)
                }
            }
        }

        if presentation.allowsBubbleAction("pin"), let bridge {
            NativePinActionLozenge(message: message.wholeMessage, bridge: bridge, compact: compact)
        }

        if includesSpeech,
           SpeechPreferences.readAloudEnabled,
           presentation.allowsBubbleAction("readAloud"),
           !NativeChatReadAloudController.panelText(for: message).isEmpty {
            NativeMessageSpeakLozenge(
                message: message,
                bridge: bridge,
                compact: compact,
                readAloudMode: presentation.readAloudMode
            )
        }
    }
}

/// Subtle badge on a pinned message/text panel's top edge while its action bar is closed.
@available(iOS 16.0, macOS 14.0, *)
private struct NativePinnedBubbleBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "pin.fill")
                .font(.ripulIcon(size: 9, weight: .semibold))
                .rotationEffect(.degrees(25))
            Text("Pinned")
                .font(.ripul(size: 10, weight: .semibold))
        }
        .foregroundStyle(.ripul(.accent))
        .padding(.horizontal, 7)
        .frame(height: NativeEdgeMetrics.cutInHeight)
        .background(Color.ripul(.canvas), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.ripul(.accent).opacity(0.35), lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityLabel("Pinned message")
        .accessibilityIdentifier("NativeChat.pinnedBadge")
    }
}

/// Pin / Pinned toggle inside a chat bubble's tap-revealed action bar.
/// Observes `bridge.chatPins` only while the toolbar is mounted.
@available(iOS 16.0, macOS 14.0, *)
private struct NativePinActionLozenge: View {
    let message: NativeChatMessage
    let bridge: AgentBridge
    let compact: Bool
    @ObservedObject private var pins: ChatPinsStore

    init(message: NativeChatMessage, bridge: AgentBridge, compact: Bool = false) {
        self.message = message
        self.bridge = bridge
        self.compact = compact
        self._pins = ObservedObject(wrappedValue: bridge.chatPins)
    }

    var body: some View {
        let chatId = message.chatId ?? bridge.currentSourceChatId ?? ""
        let text = ChatPinsStore.messageBodyText(for: message).trimmingCharacters(in: .whitespacesAndNewlines)
        if !chatId.isEmpty && !message.id.isEmpty && !text.isEmpty {
            let existing = pins.shortcut(forMessageId: message.id, chatId: chatId)
            let isPinned = existing != nil
            let busy = pins.pendingMessageIds.contains(message.id)
            let canToggle = !busy && (existing == nil || pins.canUnpin(existing!))
            NativeBubbleActionLozenge(
                title: compact ? nil : (isPinned ? "Pinned" : "Pin"),
                systemImage: isPinned ? "pin.fill" : "pin",
                isActive: isPinned,
                accessibilityLabel: isPinned ? "Unpin from chat" : "Pin to chat"
            ) {
                guard canToggle else { return }
                Task { await pins.toggleMessagePin(message: message, chatId: chatId, using: bridge) }
            }
            .disabled(!canToggle)
            .opacity(busy ? 0.6 : 1)
            .accessibilityIdentifier("NativeChat.bubbleActions.pin")
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeMessageSpeakLozenge: View {
    let message: NativeChatMessage
    let bridge: AgentBridge?
    var compact: Bool = false
    var readAloudMode: NativeReadAloudMode = .menu
    @ObservedObject private var readAloud = NativeChatReadAloudController.shared

    var body: some View {
        let phase = readAloud.state(for: message.id)
        if phase == .idle {
            switch readAloudMode {
            case .quick:
                NativeBubbleActionLozenge(
                    title: compact ? nil : "Speak",
                    systemImage: "speaker.wave.2",
                    accessibilityLabel: "Speak"
                ) {
                    readAloud.play(message: message, mode: .quick, bridge: bridge)
                }
            case .detailed:
                NativeBubbleActionLozenge(
                    title: compact ? nil : "Speak",
                    systemImage: "speaker.wave.2",
                    accessibilityLabel: "Speak"
                ) {
                    readAloud.play(message: message, mode: .detailed, bridge: bridge)
                }
            case .menu:
                RipulMenu {
                    Button {
                        readAloud.play(message: message, mode: .quick, bridge: bridge)
                    } label: {
                        Label("Quick overview", systemImage: "text.quote")
                    }
                    Button {
                        readAloud.play(message: message, mode: .detailed, bridge: bridge)
                    } label: {
                        Label("Detailed summary", systemImage: "text.alignleft")
                    }
                } label: {
                    NativeBubbleActionLozengeLabel(
                        title: compact ? nil : "Speak",
                        systemImage: "speaker.wave.2",
                        isActive: false
                    )
                }
                .buttonStyle(NativeEdgePillButtonStyle())
                .accessibilityLabel("Speak")
            }
        } else {
            NativeBubbleActionLozenge(
                title: compact ? nil : (phase == .loading ? "…" : "Stop"),
                systemImage: phase == .loading ? "waveform" : "stop.fill",
                isActive: true,
                accessibilityLabel: "Stop speaking"
            ) {
                readAloud.stop()
            }
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeBubbleActionLozenge: View {
    let title: String?
    let systemImage: String
    var isActive: Bool = false
    var accessibilityLabel: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            NativeBubbleActionLozengeLabel(
                title: title,
                systemImage: systemImage,
                isActive: isActive
            )
        }
        .buttonStyle(NativeEdgePillButtonStyle())
        .accessibilityLabel(accessibilityLabel ?? title ?? "Action")
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeBubbleActionLozengeLabel: View {
    let title: String?
    let systemImage: String
    var isActive: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.ripulIcon(size: 11, weight: .semibold))
            if let title {
                Text(title)
                    .font(.ripul(size: 11, weight: .semibold))
                    .tracking(0.22)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .foregroundStyle(wordsStyle)
        .padding(.horizontal, title != nil ? 8 : 6)
        .frame(
            minWidth: title == nil ? 28 : nil,
            minHeight: NativeEdgeMetrics.pillHeight,
            maxHeight: NativeEdgeMetrics.pillHeight
        )
        .modifier(NativeEdgePillSurface(
            outline: isActive ? Color.ripul(.success).opacity(0.5) : Color.ripul(.separator) // theme-mapping: the outline it had, moved into NativeEdgePillSurface
        ))
    }

    /// On glass the words are the label colour as a style, as the edit menu's are, so
    /// the glass's vibrancy reaches them; before glass, the web's secondary grey.
    private var wordsStyle: AnyShapeStyle {
        if isActive { return AnyShapeStyle(Color.ripul(.success)) } // theme-mapping: the active colour it had
        return NativeEdgeMetrics.usesGlass ? AnyShapeStyle(.ripul(.text)) : AnyShapeStyle(Color.ripul(.textSecondary)) // theme-mapping: label colour on glass, as the edit menu's words; secondary as before without it
    }
}

/// A message's tap that shows its toolbar, at the tap's place in the window. One
/// modifier, so the A/B of a message's gestures (`debugRowGesturesOff`) reaches each.
@available(iOS 17.0, macOS 14.0, *)
struct NativeRowTapModifier: ViewModifier {
    let action: (CGPoint) -> Void

    func body(content: Content) -> some View {
        #if DEBUG
        if NativeChatPerformance.debugRowGesturesOff.contains("tap") {
            content
        } else {
            content.onTapGesture(coordinateSpace: .global, perform: action)
        }
        #else
        content.onTapGesture(coordinateSpace: .global, perform: action)
        #endif
    }
}

@available(iOS 17.0, macOS 14.0, *)
extension View {
    func nativeRowTap(perform action: @escaping (CGPoint) -> Void) -> some View {
        modifier(NativeRowTapModifier(action: action))
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeSwipeToReplyModifier: ViewModifier {
    let onTrigger: (() -> Void)?

    @State private var dragOffset: CGFloat = 0
    @State private var armed: Bool = false
    private let threshold: CGFloat = 56

    func body(content: Content) -> some View {
        if onTrigger == nil {
            content
        } else {
            ZStack(alignment: .leading) {
                if dragOffset > 6 {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.ripulIcon(size: 14, weight: .semibold))
                        .foregroundStyle(armed ? Color.accentColor : Color.ripul(.textTertiary))
                        .scaleEffect(min(1.15, max(0.6, dragOffset / threshold)))
                        .opacity(min(1.0, Double(dragOffset / (threshold * 0.8))))
                        .padding(.leading, 8)
                }

                swipeable(content.offset(x: dragOffset))
            }
        }
    }

    @ViewBuilder
    private func swipeable(_ view: some View) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            // A SwiftUI DragGesture recognises any 24 pt move, vertical too, and a
            // gesture on a row takes priority over its scroll view. A quick flick
            // whose first touch sample is already past 24 pt (about 40 pt on a
            // phone) started the drag before the scroll, and the chat ignored the
            // flick (a swipe log showed the scroll's pan never began on bubbles,
            // 26 Oct 2026). This pan fails at
            // once unless the drag is rightward and mostly sideways.
            #if DEBUG
            if NativeChatPerformance.debugRowGesturesOff.contains("swipe") {
                view
            } else {
                view.gesture(NativeReplySwipeGesture(onChanged: dragChanged, onEnded: dragEnded))
            }
            #else
            view.gesture(NativeReplySwipeGesture(onChanged: dragChanged, onEnded: dragEnded))
            #endif
        } else {
            view.simultaneousGesture(dragGesture)
        }
        #else
        view.simultaneousGesture(dragGesture)
        #endif
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                guard dx > 0, abs(dx) > abs(dy) * 1.6 else { return }
                dragChanged(dx)
            }
            .onEnded { _ in dragEnded() }
    }

    private func dragChanged(_ dx: CGFloat) {
        let pulled = max(0, dx)
        let damped = pulled <= threshold ? pulled : threshold + (pulled - threshold) * 0.25
        dragOffset = min(90, damped)
        let nowArmed = dragOffset >= threshold
        if nowArmed && !armed {
            armed = true
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
        } else if !nowArmed && armed {
            armed = false
        }
    }

    private func dragEnded(shouldTrigger: Bool = true) {
        let shouldFire = shouldTrigger && armed
        withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
            dragOffset = 0
            armed = false
        }
        if shouldFire {
            onTrigger?()
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatAttachmentThumbnail: View {
    let attachment: NativeChatImageAttachment
    var maxSide: CGFloat = 110
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            NativeChatAttachmentImage(attachment: attachment)
                .frame(width: maxSide, height: maxSide * 0.75)
                // scroll-ok: single attachment image frame
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.ripul(.separator), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.name ?? "Attached image")
    }
}

@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class NativeChatImagePreloader {
    static let shared = NativeChatImagePreloader()

    #if os(iOS)
    typealias PlatformImage = UIImage
    #elseif os(macOS)
    typealias PlatformImage = NSImage
    #endif

    private static let dimensionsDefaultsKey = "ripul.nativeChat.imageDimensions.v1"
    private static let maxPersistedDimensions = 500
    /// Decoded RGBA bitmap cap (32 MB). Without a byte cap, 256 full-res
    /// phone screenshots prepared for display can exceed 400 MB uncompressed.
    static let maxCacheBytes = 32 * 1024 * 1024
    /// Only eagerly preload images from the tail of the chat; older images
    /// decode on demand when scrolled into view.
    static let maxPreloadTailMessages = 10
    private static let persistQueue = DispatchQueue(label: "io.ripul.chatImageDimensions", qos: .utility)
    private let cache = NSCache<NSString, PlatformImage>()
    private var knownSizes: [String: CGSize] = [:]
    private var knownSizeOrder: [String] = []
    private var persistWorkItem: DispatchWorkItem?
    private var inFlightKeys = Set<String>()
    let keyLoaded = PassthroughSubject<String, Never>()

    private init() {
        cache.countLimit = 48
        cache.totalCostLimit = Self.maxCacheBytes
        if let saved = UserDefaults.standard.dictionary(forKey: Self.dimensionsDefaultsKey) {
            for (k, v) in saved {
                if let arr = v as? [Double], arr.count == 2, arr[0] > 0, arr[1] > 0 {
                    knownSizes[k] = CGSize(width: arr[0], height: arr[1])
                    knownSizeOrder.append(k)
                }
            }
        }
    }

    func cacheKey(for attachment: NativeChatImageAttachment) -> String {
        if let url = attachment.url, !url.isEmpty {
            return "url:\(url)"
        }
        return "id:\(attachment.id)"
    }

    func knownSize(for attachment: NativeChatImageAttachment) -> CGSize? {
        knownSizes[cacheKey(for: attachment)]
    }

    private func recordKnownSize(_ size: CGSize, forKey key: String) {
        guard size.width > 0, size.height > 0 else { return }
        if knownSizes[key] == size { return }
        if knownSizes[key] == nil {
            knownSizeOrder.append(key)
        }
        knownSizes[key] = size
        while knownSizeOrder.count > Self.maxPersistedDimensions {
            let oldest = knownSizeOrder.removeFirst()
            knownSizes.removeValue(forKey: oldest)
        }
        schedulePersistKnownSizes()
    }

    private func schedulePersistKnownSizes() {
        persistWorkItem?.cancel()
        let snapshot = knownSizes
        let defaultsKey = Self.dimensionsDefaultsKey
        let item = DispatchWorkItem {
            var serialized: [String: [Double]] = [:]
            serialized.reserveCapacity(snapshot.count)
            for (k, s) in snapshot {
                serialized[k] = [Double(s.width), Double(s.height)]
            }
            UserDefaults.standard.set(serialized, forKey: defaultsKey)
        }
        persistWorkItem = item
        Self.persistQueue.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    func cachedImage(for attachment: NativeChatImageAttachment) -> PlatformImage? {
        let key = cacheKey(for: attachment)
        if let hit = cache.object(forKey: key as NSString) {
            recordKnownSize(hit.size, forKey: key)
            return hit
        }
        if let raw = attachment.data, !raw.isEmpty {
            startDecodeIfNeeded(rawBase64: raw, key: key)
            return nil
        }
        if let urlStr = attachment.url, let url = URL(string: urlStr) {
            startFetchIfNeeded(url: url, key: key)
        }
        return nil
    }

    static func decodedByteCost(of image: PlatformImage) -> Int {
        #if os(iOS)
        let scale = max(1, image.scale)
        let widthPx = ceil(image.size.width * scale)
        let heightPx = ceil(image.size.height * scale)
        return max(1, Int(widthPx * heightPx * 4))
        #else
        let widthPx = ceil(image.size.width * 2)
        let heightPx = ceil(image.size.height * 2)
        return max(1, Int(widthPx * heightPx * 4))
        #endif
    }

    func purgeImageCache() {
        cache.removeAllObjects()
    }

    func preload(messages: [NativeChatMessage]) {
        for msg in messages {
            for att in msg.imageAttachments {
                if let w = att.width, let h = att.height, w > 0, h > 0 {
                    recordKnownSize(CGSize(width: w, height: h), forKey: cacheKey(for: att))
                }
            }
        }
        // Only eagerly decode/fetch images from the tail of the chat so opening
        // a long history full of screenshots does not fill RAM off-screen.
        for msg in messages.suffix(Self.maxPreloadTailMessages) {
            for att in msg.imageAttachments {
                _ = cachedImage(for: att)
            }
        }
    }

    nonisolated private static func prepareDecodedImage(_ data: Data) async -> PlatformImage? {
        guard let img = PlatformImage(data: data) else { return nil }
        #if os(iOS)
        return await img.byPreparingForDisplay() ?? img
        #else
        return img
        #endif
    }

    private func startDecodeIfNeeded(rawBase64: String, key: String) {
        guard !inFlightKeys.contains(key) else { return }
        inFlightKeys.insert(key)
        Task.detached(priority: .userInitiated) {
            let decoded: PlatformImage? = await {
                let slice: Substring
                if rawBase64.hasPrefix("data:"), let comma = rawBase64.firstIndex(of: ",") {
                    slice = rawBase64[rawBase64.index(after: comma)...]
                } else {
                    slice = rawBase64[...]
                }
                guard let data = Data(base64Encoded: String(slice), options: .ignoreUnknownCharacters) else {
                    return nil
                }
                return await Self.prepareDecodedImage(data)
            }()
            await MainActor.run {
                let loader = NativeChatImagePreloader.shared
                loader.inFlightKeys.remove(key)
                if let decoded {
                    loader.cache.setObject(decoded, forKey: key as NSString, cost: Self.decodedByteCost(of: decoded))
                    loader.recordKnownSize(decoded.size, forKey: key)
                    loader.keyLoaded.send(key)
                }
            }
        }
    }

    private func startFetchIfNeeded(url: URL, key: String) {
        guard !inFlightKeys.contains(key) else { return }
        inFlightKeys.insert(key)
        Task.detached(priority: .userInitiated) {
            let decoded: PlatformImage? = await {
                let request = URLRequest(url: url)
                if let cachedResp = URLCache.shared.cachedResponse(for: request),
                   let img = await Self.prepareDecodedImage(cachedResp.data) {
                    return img
                }
                do {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    return await Self.prepareDecodedImage(data)
                } catch {
                    return nil
                }
            }()
            await MainActor.run {
                let loader = NativeChatImagePreloader.shared
                loader.inFlightKeys.remove(key)
                if let decoded {
                    loader.cache.setObject(decoded, forKey: key as NSString, cost: Self.decodedByteCost(of: decoded))
                    loader.recordKnownSize(decoded.size, forKey: key)
                    loader.keyLoaded.send(key)
                }
            }
        }
    }

    func notifyLoadedForTesting(image: PlatformImage, for attachment: NativeChatImageAttachment) {
        let key = cacheKey(for: attachment)
        cache.setObject(image, forKey: key as NSString, cost: Self.decodedByteCost(of: image))
        recordKnownSize(image.size, forKey: key)
        keyLoaded.send(key)
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct NativeChatAttachmentImage: View {
    let attachment: NativeChatImageAttachment
    private let preloader = NativeChatImagePreloader.shared
    @State private var loadedRevision: Int = 0

    var body: some View {
        let _ = loadedRevision
        let key = preloader.cacheKey(for: attachment)
        Group {
            if let img = preloader.cachedImage(for: attachment) {
                #if os(iOS)
                Image(uiImage: img).resizable().scaledToFill()
                #elseif os(macOS)
                Image(nsImage: img).resizable().scaledToFill()
                #endif
            } else {
                placeholder
            }
        }
        .onAppear {
            if preloader.cachedImage(for: attachment) != nil {
                loadedRevision &+= 1
            }
        }
        .onReceive(preloader.keyLoaded) { loadedKey in
            if loadedKey == key {
                loadedRevision &+= 1
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.ripul(.text).opacity(0.06)
            Image(systemName: "photo")
                .foregroundStyle(.ripul(.textTertiary))
        }
    }
}

// MARK: - Helpers

/// Shared helpers used by the iOS owned list (`NativeChatList`) and the macOS SwiftUI scroller.
enum NativeChatScrollSupport {
    static func makeWindowDescriptor(for row: NativeChatRow, revision: UInt64) -> NativeChatWindowModel.Descriptor {
        let kind: String
        switch row {
        case .gap: kind = "gap"
        case .toolGroup: kind = "tools"
        case .thinking: kind = "thinking"
        case .user: kind = "user"
        case .note: kind = "note"
        case .assistant: kind = "assistant"
        case .taskNotification: kind = "task"
        case .systemStatus: kind = "status"
        case .error: kind = "error"
        case .cliEvent: kind = "cli"
        }
        return NativeChatWindowModel.Descriptor(
            id: row.id,
            revision: revision,
            kind: kind,
            estimate: kind == "gap" || kind == "status" ? 32 : kind == "tools" ? 64 : 100
        )
    }

    /// The page's message for where the reader is.
    static func syncPayload(_ snapshot: NativeChatScrollPosition) -> [String: Any] {
        var payload: [String: Any] = [
            "type": "agent-framework:nativeChat:action",
            "op": "syncScrollPosition",
            "chatId": snapshot.chatId,
            "offset": Double(snapshot.offset),
            "following": snapshot.following,
        ]
        if let rowId = snapshot.webRowId {
            payload["rowId"] = rowId
        }
        return payload
    }
}

#if !os(iOS)
private struct NativeChatFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Only the button observes this state: starting a flick must not redraw the
/// chat. Tracking, dragging, deceleration and animated jumps all hide it until
/// SwiftUI reports idle, including the coast after the finger has lifted.
@available(macOS 14.0, *)
private struct NativeChatScrollActivity: ViewModifier {
    let model: ScrollButtonModel?

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    let moving = phase != .idle
                    model?.set(isScrolling: moving, reason: "swiftuiScrollPhase")
                }
                .onDisappear {
                    if model?.isScrolling == true {
                        model?.set(isScrolling: false, reason: "swiftuiDisappear")
                    }
                }
        } else {
            content
        }
    }
}

@available(macOS 14.0, *)
private struct NativeDefaultBottomScrollAnchor: ViewModifier {
    var shouldAnchorBottom: Bool = true

    func body(content: Content) -> some View {
        content.defaultScrollAnchor(shouldAnchorBottom ? .bottom : .top)
    }
}

@available(macOS 14.0, *)
@MainActor
final class NativeChatScrollCoordinator: NSObject {
    private weak var windowPublication: NativeChatWindowBand?
    var windowEnabled = false
    var useMarkerFrames: Bool = PerfSwitch.isOn("markerFrames")
    private var windowRows: [NativeChatRow] = []
    private(set) var windowModel = NativeChatWindowModel(layout: .init(width: 320))
    private var windowRevisions = NativeChatRowRevisionTracker<NativeChatRow>()
    private struct WindowRowRevision: Equatable {
        let content: UInt64
        let state: UInt64
        let token: UInt64
    }
    private weak var windowRowStateRegistry: NativeChatRowStateRegistry?
    private var windowRowRevisionByID: [String: WindowRowRevision] = [:]
    private var windowRowRevisionSerial: UInt64 = 0
    private var windowDirtyStateRows = Set<String>()
    private var windowStateUpdateScheduled = false
    private var windowPlan: NativeChatWindowModel.Plan?
    private var windowDescriptorByID: [String: NativeChatWindowModel.Descriptor] = [:]
    private var windowPublishedDescriptors: [String: NativeChatWindowModel.Descriptor] = [:]
    private var windowIndexByID: [String: Int] = [:]
    private var windowNeedsDataPublication = false
    private var windowTargetID: String?
    private var windowTargetIsRestoration = false
    var windowTextMetrics = "default"

    func stageWindowNavigation(id: String, completion: @escaping () -> Void) -> Bool {
        false
    }

    func bindRowStateRegistry(_ registry: NativeChatRowStateRegistry) {
        windowRowStateRegistry = registry
        registry.onRowStateChanged = { [weak self] id in
            guard let self, self.windowEnabled else { return }
            self.windowDirtyStateRows.insert(id)
            guard !self.windowStateUpdateScheduled else { return }
            self.windowStateUpdateScheduled = true
            // Coalesce state changes/evictions, updating only affected descriptors.
            // No shared ObservableObject notification reaches sibling row bodies.
            DispatchQueue.main.async { [weak self] in self?.flushWindowRowStateChanges() }
        }
    }

    func windowRevision(for id: String, content: UInt64) -> UInt64 {
        let state = windowRowStateRegistry?.revision(forRow: id) ?? 0
        if let old = windowRowRevisionByID[id], old.content == content, old.state == state { return old.token }
        // Assign a fresh identity to the pair rather than adding/hashing revisions:
        // different content/state combinations must never reuse a measured key.
        windowRowRevisionSerial &+= 1
        let next = WindowRowRevision(content: content, state: state, token: windowRowRevisionSerial)
        windowRowRevisionByID[id] = next
        return next.token
    }

    private func flushWindowRowStateChanges() {
        windowStateUpdateScheduled = false
        let dirty = windowDirtyStateRows
        windowDirtyStateRows.removeAll()
        guard windowEnabled else { return }
        var descriptors = windowModel.descriptors
        var changed = false
        for id in dirty {
            guard let index = windowIndexByID[id], let old = windowRowRevisionByID[id] else { continue }
            let revision = windowRevision(for: id, content: old.content)
            guard descriptors[index].revision != revision else { continue }
            let previous = descriptors[index]
            let descriptor = NativeChatWindowModel.Descriptor(id: id, revision: revision,
                kind: previous.kind, estimate: previous.estimate)
            descriptors[index] = descriptor
            windowDescriptorByID[id] = descriptor
            changed = true
        }
        guard changed else { return }
        // Rebuild prefixes once, retaining previous heights as estimates until
        // actual mounted geometry arrives with the new keys.
        windowModel.update(descriptors)
        checkWindowBand(forceData: true)
    }

    fileprivate func configureWindow(rows: [NativeChatRow], publication: NativeChatWindowBand) {
        windowPublication = publication
        windowEnabled = false
        updateWindowRows(rows)
    }

    static func makeWindowDescriptor(for row: NativeChatRow, revision: UInt64) -> NativeChatWindowModel.Descriptor {
        NativeChatScrollSupport.makeWindowDescriptor(for: row, revision: revision)
    }

    func updateWindowRows(_ rows: [NativeChatRow], dirtyRowIDs: Set<String>? = nil) {
        guard windowEnabled else {
            if windowPublication?.snapshot.enabled == true { windowPublication?.snapshot = .init() }
            return
        }
        var uniqueRows = rows
        var seenRowIDs = Set<String>(minimumCapacity: rows.count)
        var droppedDuplicateIDs: [String] = []
        for row in rows {
            if !seenRowIDs.insert(row.id).inserted {
                droppedDuplicateIDs.append(row.id)
            }
        }
        if !droppedDuplicateIDs.isEmpty {
            print("[NativeChatScrollCoordinator] Dropping duplicate row IDs in updateWindowRows: \(droppedDuplicateIDs.joined(separator: ", "))")
            seenRowIDs.removeAll(keepingCapacity: true)
            uniqueRows = rows.filter { seenRowIDs.insert($0.id).inserted }
        }
        let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
        let consumedDirty = dirtyRowIDs ?? store?.consumeDirtyRowIds()
        let dirty = (incremental && droppedDuplicateIDs.isEmpty) ? consumedDirty : nil
        let revisions: [UInt64]
        if incremental {
            revisions = windowRevisions.revisions(for: uniqueRows, dirtyIDs: dirty)
        } else {
            revisions = windowRevisions.revisions(for: uniqueRows.map { (id: $0.id, value: $0) })
        }
        let sameRowIDs = windowModel.descriptors.count == uniqueRows.count
            && zip(windowModel.descriptors, uniqueRows).allSatisfy { $0.id == $1.id }
        windowRows = uniqueRows
        let descriptors: [NativeChatWindowModel.Descriptor]
        if incremental, sameRowIDs, let dirty {
            var updatedDescriptors = windowModel.descriptors
            for id in dirty {
                guard let idx = windowIndexByID[id] else { continue }
                let row = uniqueRows[idx]
                let descriptor = Self.makeWindowDescriptor(for: row, revision: windowRevision(for: id, content: revisions[idx]))
                updatedDescriptors[idx] = descriptor
                windowDescriptorByID[id] = descriptor
            }
            descriptors = updatedDescriptors
            windowModel.update(descriptors)
        } else {
            descriptors = zip(uniqueRows, revisions).map { row, contentRevision in
                Self.makeWindowDescriptor(for: row, revision: windowRevision(for: row.id, content: contentRevision))
            }
            if !incremental || !sameRowIDs {
                windowRowRevisionByID = windowRowRevisionByID.filter { seenRowIDs.contains($0.key) }
                windowIndexByID = Dictionary(
                    descriptors.enumerated().map { ($0.element.id, $0.offset) },
                    uniquingKeysWith: { first, _ in first }
                )
            }
            windowModel.update(descriptors)
            windowDescriptorByID = Dictionary(
                descriptors.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        checkWindowBand(forceData: true)
    }

    private func checkWindowBand(forceData: Bool = false, publishing chosen: NativeChatWindowModel.Plan? = nil) {
        guard windowEnabled, let publication = windowPublication else { return }
        let publishData = forceData || windowNeedsDataPublication
        let plan = chosen ?? windowModel.geometry(for: 0..<windowRows.count)
        let changed = windowPlan?.range != plan.range || windowPlan?.top != plan.top || windowPlan?.bottom != plan.bottom
        windowPlan = plan
        windowNeedsDataPublication = false
        guard changed || publishData || !publication.snapshot.enabled else { return }
        let mountedRows = Array(windowRows[plan.range])
        let current = publication.snapshot
        let incremental = NativeChatPerformance.isEnabled(.incrementalRows)
        let mountedRowsEqual: Bool = {
            guard current.enabled, mountedRows.count == current.rows.count else { return false }
            guard incremental else { return mountedRows == current.rows }
            for (lhs, rhs) in zip(mountedRows, current.rows) {
                guard lhs.id == rhs.id else { return false }
                if let lhsRev = windowDescriptorByID[lhs.id]?.revision,
                   let rhsRev = windowPublishedDescriptors[rhs.id]?.revision,
                   lhsRev == rhsRev {
                    continue
                }
                if lhs != rhs { return false }
            }
            return true
        }()
        guard !current.enabled || !mountedRowsEqual || plan.top != current.top || plan.bottom != current.bottom else {
            // Equal UI values can have newer revision tokens after deferred/ABA
            // updates. Keep measurement keys current without changing the serial.
            windowPublishedDescriptors = windowDescriptorByID
            return
        }
        let sameMountedIDs = current.enabled
            && mountedRows.count == current.rows.count
            && zip(mountedRows, current.rows).allSatisfy { $0.id == $1.id }
        let bandStructureChanged = !current.enabled
            || changed
            || !sameMountedIDs
            || plan.top != current.top
            || plan.bottom != current.bottom
        var snapshot = NativeChatWindowBand.Snapshot()
        snapshot.enabled = true
        snapshot.rows = mountedRows
        snapshot.top = plan.top
        snapshot.bottom = plan.bottom
        if useMarkerFrames && !bandStructureChanged {
            snapshot.serial = max(1, publication.snapshot.serial)
        } else {
            snapshot.serial = publication.snapshot.serial &+ 1
        }
        windowPublishedDescriptors = windowDescriptorByID
        var transaction = Transaction()
        transaction.disablesAnimations = true
        ChatSlideProbe.mark("nativeChat.band \(plan.range.lowerBound)..\(plan.range.upperBound) of \(windowRows.count)")
        withTransaction(transaction) { publication.snapshot = snapshot }
    }

    var rowFrames: [String: CGRect] = [:] {
        didSet { rebuildOrderedRowFrames() }
    }
    private(set) var orderedRowFrames: [(id: String, frame: CGRect)] = []
    var activeRestoration: NativeChatScrollPosition? = nil
    var isRestoring: Bool = false
    var isPinnedToBottom: Bool = true
    var shownAt: Date = Date()
    var topInset: CGFloat = 0
    weak var store: NativeChatMessageStore?
    weak var bridge: AgentBridge?
    var onPinnedChange: ((Bool) -> Void)?
    var onNearTopLoadMore: ((Bool) -> Void)?
    var onFlushHeldRows: (() -> Void)?
    var onReleaseHeldTailRows: (() -> Void)?
    private var tailRowsHeld = false
    private var heldTailFirstIndex = Int.max

    func configure(
        store: NativeChatMessageStore,
        bridge: AgentBridge?,
        topInset: CGFloat,
        onPinnedChange: @escaping (Bool) -> Void,
        onNearTopLoadMore: @escaping (Bool) -> Void,
        onFlushHeldRows: @escaping () -> Void,
        onReleaseHeldTailRows: @escaping () -> Void
    ) {
        self.store = store
        self.bridge = bridge
        self.topInset = topInset
        self.onPinnedChange = onPinnedChange
        self.onNearTopLoadMore = onNearTopLoadMore
        self.onFlushHeldRows = onFlushHeldRows
        self.onReleaseHeldTailRows = onReleaseHeldTailRows
    }

    func holdsTailChange(from published: [NativeChatRow], to incoming: [NativeChatRow]) -> Bool {
        false
    }

    func releaseHeldTailRows() {
        guard tailRowsHeld else { return }
        tailRowsHeld = false
        heldTailFirstIndex = .max
        onReleaseHeldTailRows?()
    }

    func endRestoration() {
        if windowTargetIsRestoration {
            windowTargetID = nil
            windowTargetIsRestoration = false
        }
        activeRestoration = nil
        isRestoring = false
    }

    func resetForChatSwitch() {
        shownAt = Date()
        if windowEnabled {
            windowNeedsDataPublication = false
            windowTargetID = nil
            windowTargetIsRestoration = false
            windowPlan = nil
            windowDescriptorByID = [:]
        }
        endRestoration()
        stopFollowAnimation()
        if store?.pendingScrollRestoration == nil { isPinnedToBottom = true }
    }

    var shouldHoldRowPublication: Bool { false }
    func scheduleFlushHeldRowsAtRest() {}

    func setFollowing(_ following: Bool) {
        if following {
            endRestoration()
            releaseHeldTailRows()
        } else {
            stopFollowAnimation()
        }
        if isPinnedToBottom != following {
            isPinnedToBottom = following
        }
        onPinnedChange?(following)
    }

    func pinEntryToEnd() {
        shownAt = Date()
        setFollowing(true)
        requestFollow(forceInstant: true)
    }

    func entryTrace(_ message: @autoclosure () -> String) {}
    func followTheKeyboard(dropping: Bool) {}
    func stopFollowAnimation() {}
    func requestFollow(forceInstant: Bool = false, checkingBand: Bool = true) {}

    func areMarkerFramesCoherent(frames: [String: CGRect], allFrames: [String: CGRect]) -> Bool {
        guard windowEnabled, let publication = windowPublication, publication.snapshot.enabled else {
            return true
        }
        guard let section = allFrames["__rows"], section.width > 0 else {
            return false
        }
        var ordered: [(id: String, frame: CGRect)] = []
        ordered.reserveCapacity(publication.snapshot.rows.count)
        for row in publication.snapshot.rows {
            guard let frame = frames[row.id] else { continue }
            if frame.width > section.width + 1.0 {
                return false
            }
            if case .thinking = row {
                // Folded thinking lozenges can be narrower than the section width.
            } else if abs(frame.width - section.width) > 1.0 {
                return false
            }
            ordered.append((row.id, frame))
        }
        guard let first = ordered.first, let last = ordered.last else {
            let expectedHeight = publication.snapshot.top + publication.snapshot.bottom
            return abs((section.minY + expectedHeight) - section.maxY) < 1.5
        }
        let expectedFirstMinY = section.minY + publication.snapshot.top
        guard abs(first.frame.minY - expectedFirstMinY) < 1.0 else {
            return false
        }
        for index in 1..<ordered.count {
            let expectedMinY = ordered[index - 1].frame.maxY + 10
            guard abs(ordered[index].frame.minY - expectedMinY) < 1.0 else {
                return false
            }
        }
        let expectedMaxY = last.frame.maxY + publication.snapshot.bottom
        guard abs(expectedMaxY - section.maxY) < 1.5 else {
            return false
        }
        return true
    }

    func reconcileFrames(_ allFrames: [String: CGRect]) {
        rowFrames = allFrames.filter { (windowEnabled ? !$0.key.hasPrefix("__") : $0.key != "__content") }
        if activeRestoration != nil {
            applyActiveRestorationStep()
        }
    }

    func startRestoration(_ position: NativeChatScrollPosition, proxy: ScrollViewProxy) {
        if position.following || position.webRowId == nil {
            endRestoration()
            setFollowing(true)
            store?.lastScrollSnapshot = position
            proxy.scrollTo("native-chat-bottom-anchor", anchor: .bottom)
            requestFollow(forceInstant: true)
            DispatchQueue.main.async { [weak self] in
                proxy.scrollTo("native-chat-bottom-anchor", anchor: .bottom)
                self?.requestFollow(forceInstant: true)
            }
            return
        }

        stopFollowAnimation()
        activeRestoration = position
        isRestoring = true
        setFollowing(false)
        store?.lastScrollSnapshot = position
        if let webRowId = position.webRowId,
           let nativeRowId = store?.resolveNativeRowId(forWebRowId: webRowId) {
            proxy.scrollTo(nativeRowId, anchor: .top)
        }
        applyActiveRestorationStep()
    }

    func applyActiveRestorationStep() {
        guard let target = activeRestoration,
              !target.following,
              target.webRowId != nil,
              store != nil else { return }
        endRestoration()
    }

    func scheduleAutoLoadCheck(delay: TimeInterval = 0.14) {}

    private func rebuildOrderedRowFrames() {
        guard !rowFrames.isEmpty else {
            orderedRowFrames = []
            return
        }
        if let store, !store.rows.isEmpty {
            var ordered: [(id: String, frame: CGRect)] = []
            ordered.reserveCapacity(store.rows.count)
            var previousMaxY: CGFloat = -.infinity
            var isMonotonic = true
            for row in store.rows {
                guard let frame = rowFrames[row.id] else { continue }
                if frame.maxY < previousMaxY {
                    isMonotonic = false
                }
                previousMaxY = frame.maxY
                ordered.append((id: row.id, frame: frame))
            }
            if !isMonotonic {
                ordered.sort { $0.frame.maxY < $1.frame.maxY }
            }
            orderedRowFrames = ordered
        } else {
            orderedRowFrames = rowFrames
                .map { (id: $0.key, frame: $0.value) }
                .sorted { $0.frame.maxY < $1.frame.maxY }
        }
    }

    static func firstCandidateIntersecting(
        in candidates: [(key: String, value: CGRect)],
        thresholdMaxY: CGFloat
    ) -> (key: String, value: CGRect)? {
        guard !candidates.isEmpty else { return nil }
        var low = 0
        var high = candidates.count
        while low < high {
            let mid = (low + high) / 2
            if candidates[mid].value.maxY > thresholdMaxY {
                high = mid
            } else {
                low = mid + 1
            }
        }
        return low < candidates.count ? candidates[low] : nil
    }

    func firstRowIntersecting(thresholdMaxY: CGFloat, in store: NativeChatMessageStore? = nil) -> (id: String, frame: CGRect)? {
        let frames = orderedRowFrames
        guard !frames.isEmpty else { return nil }
        var low = 0
        var high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].frame.maxY > thresholdMaxY {
                high = mid
            } else {
                low = mid + 1
            }
        }
        let targetStore = store ?? self.store
        var idx = low
        while idx < frames.count {
            let candidate = frames[idx]
            if let targetStore {
                if targetStore.containsNativeRowId(candidate.id) {
                    return candidate
                }
            } else {
                return candidate
            }
            idx += 1
        }
        return nil
    }

    func captureSnapshot(forceReadingAnchor: Bool = false) -> NativeChatScrollPosition? {
        guard let store else { return nil }
        let chatId = store.currentChatId ?? bridge?.currentSourceChatId ?? ""
        guard !chatId.isEmpty, !store.rows.isEmpty else { return nil }
        if !forceReadingAnchor, let pending = activeRestoration, pending.chatId == chatId {
            return pending
        }
        if !forceReadingAnchor && isPinnedToBottom {
            return NativeChatScrollPosition(chatId: chatId, webRowId: nil, offset: 0, following: true)
        }
        return store.lastScrollSnapshot
    }

    func sendSyncToWeb(_ snapshot: NativeChatScrollPosition) {
        bridge?.send(Self.syncPayload(snapshot))
    }

    /// The page's message for where the reader is.
    static func syncPayload(_ snapshot: NativeChatScrollPosition) -> [String: Any] {
        NativeChatScrollSupport.syncPayload(snapshot)
    }
}

@available(macOS 14.0, *)
private struct NativeScrollViewIntrospector: View {
    let coordinator: NativeChatScrollCoordinator
    var body: some View { Color.clear }
}

@available(macOS 14.0, *)
private struct NativeChatRowMarker: View {
    let id: String
    let coordinator: NativeChatScrollCoordinator
    var body: some View { Color.clear }
}
#endif

private func formatTimestamp(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

private func copyToClipboard(_ text: String) {
    #if os(iOS)
    UIPasteboard.general.string = text
    #elseif os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}
