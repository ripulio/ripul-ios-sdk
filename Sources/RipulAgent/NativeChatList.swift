import CoreGraphics
import Foundation
import QuartzCore

enum NativeChatListRowSizing {
    static let standaloneToolStripHeight: CGFloat = 44

    /// Returns a fixed height for rows whose vertical geometry is constant without
    /// querying SwiftUI `sizeThatFits` (standalone tool-call strips with no nested
    /// task-run, comms, or expandable folded-thinking rows and default `rowState == 0`).
    static func fixedRowHeight(for row: NativeChatRow, rowState: Int) -> CGFloat? {
        guard rowState == 0, case .toolGroup(let group) = row,
              !group.tools.isEmpty, group.taskRuns.isEmpty, group.agentComms.isEmpty,
              group.foldedThinking.isEmpty else {
            return nil
        }
        return standaloneToolStripHeight
    }
}

/// Tells the first messages of a chat just started from the history of one being opened.
/// Both land in a list that was empty; the first come up from under the composer, a history
/// is placed at its end.
enum NativeChatNewChat {
    /// How old a chat's first message may be for the chat to count as just started.
    static let freshSeconds: TimeInterval = 30
    /// How long a chat just started is held at its end when it opens with messages in it: its
    /// first layouts, after which what arrives glides in.
    static let entryHold: TimeInterval = 0.25

    /// Whether `rows` are a chat's first messages, just made. `hasOlder`: the chat has older
    /// ones, not loaded, so these are not its first.
    static func isStarting(_ rows: [NativeChatRow], hasOlder: Bool, now: Date = Date()) -> Bool {
        guard !hasOlder, let made = rows.lazy.compactMap(madeAt).first else { return false }
        return abs(now.timeIntervalSince1970 - made / 1000) < freshSeconds
    }

    /// When a row that is somebody's message was made, in the page's milliseconds. Nil for the
    /// others: notices and seams can carry another time than the chat's (a `start` record kept
    /// yesterday's, 15 December 2026), and a tool group only knows its last change.
    private static func madeAt(_ row: NativeChatRow) -> Double? {
        switch row {
        case .user(let message), .assistant(let message), .thinking(let message):
            return message.timestamp > 0 ? message.timestamp : nil
        case .gap, .toolGroup, .note, .taskNotification, .systemStatus, .error, .cliEvent:
            return nil
        }
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import WebKit

/// The native chat's list on iPhone and Catalyst: a UIKit scroll view whose layout we
/// own, hosting each row's SwiftUI view (docs/plans/native-chat-viewport-owner.md).
///
/// The SwiftUI `ScrollView` it replaces laid its rows out in its own passes and moved
/// its own offset; eight places in the chat then corrected that offset, each on its own
/// signal, and the chat nodded (Peter, 8 November 2026). Here one `layoutSubviews`
/// measures the rows it mounts, lays every row out from the height ledger, lets the one
/// viewport owner (`NativeChatViewport`) place the offset, and mounts what is on screen,
/// all before anything is drawn. Nothing else writes the offset: UIKit's finger, coast
/// and bounce move it, and the owner hears of them.
@MainActor
final class NativeChatListHandle: ObservableObject {
    fileprivate(set) weak var scroller: NativeChatListScroller? {
        didSet {
            if let scroller, let pending = pendingShow {
                pendingShow = nil
                scroller.place(.show(pending.rowID), chatId: pending.chatId)
            }
        }
    }
    private var pendingShow: (rowID: String, chatId: String?)?
    /// The chat follows its end: the scroll-to-bottom button hides.
    @Published private(set) var isFollowing = true
    /// The reader came near the first loaded row (a screen, or three while the chat
    /// moves): load older rows.
    var onNearTop: (() -> Void)?
    /// Whether a page of older rows that arrives now should wait for the chat's rest:
    /// it moves, with more than a screen of rows above the reader
    /// (`NativeChatMessageStore.holdsOlderPages`).
    var holdsOlderRows: Bool { scroller?.holdsOlderRows ?? false }
    /// Whether rows are being held for the chat's rest, and the call that lets them go
    /// when the reader comes within a screen of the first loaded row before then.
    var olderRowsAreHeld: (() -> Bool)?
    var onOlderRowsNeeded: (() -> Void)?
    /// A finger took the chat (the row toolbar closes).
    var onUserScroll: (() -> Void)?
    /// The chat came to rest after a finger or a coast.
    var onRest: (() -> Void)?
    /// Only the return-to-end button hears follow-state changes; the chat body does not observe them.
    var onFollowingChanged: ((Bool) -> Void)?
    /// Only the return-to-end button hears motion changes; the chat does not observe them.
    var onScrollActivityChanged: ((Bool) -> Void)?
    /// `[ENTRYNOD]` lines: what the list did with the offset as a chat was entered.
    var onTrace: ((String) -> Void)?
    private var latestFollowing = true
    private(set) var latestFollowingReason = "init"
    private var publishScheduled = false
    private var latestScrolling = false
    private(set) var latestScrollActivityReason = "init"
    private var activityPublishScheduled = false

    /// Whether the attached scroller is currently moving the chat.
    var isScrollingNow: Bool { scroller?.isScrollingActivityNow ?? false }

    /// Whether the reader is currently dragging, coasting, or holding an active scroll gesture.
    var isReaderScrollingNow: Bool { scroller?.isReaderScrollingNow ?? false }

    /// Whether the scroller already has a committed layout for `chatId`.
    func hasPositioned(chatId: String?) -> Bool {
        scroller?.hasPositioned(chatId: chatId) ?? false
    }

    /// Compact diagnostics string for `[FOLLOWBTN]` PerfJournal entries.
    var debugDiagnosticSummary: String {
        scroller?.debugDiagnosticSummary ?? "scroller=nil"
    }

    /// Reconciles the shared button with the scroller's live motion state right now
    /// (on appear or renderer handoff) without waiting for the next motion edge.
    func syncScrollActivity(reason: String = "sync") {
        let moving = isScrollingNow
        latestScrolling = moving
        latestScrollActivityReason = reason
        onScrollActivityChanged?(moving)
    }

    /// Releases scroll activity when the chat view disappears so a hidden or torn-down
    /// scroller never strands the shared button hidden.
    func resetScrollActivity(reason: String = "reset") {
        latestScrolling = false
        latestScrollActivityReason = reason
        onScrollActivityChanged?(false)
    }

    /// A glide can start inside layout. Coalesce its changes onto the next turn so the
    /// button is never published while SwiftUI is updating the list.
    fileprivate func scrollingChanged(_ scrolling: Bool, reason: String = "activity") {
        guard latestScrolling != scrolling else { return }
        latestScrolling = scrolling
        latestScrollActivityReason = reason
        guard !activityPublishScheduled else { return }
        activityPublishScheduled = true
        let callback = onScrollActivityChanged
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                // If this handle was torn down mid-scroll, still release the shared button.
                callback?(false)
                return
            }
            self.activityPublishScheduled = false
            self.onScrollActivityChanged?(self.latestScrolling)
        }
    }

    /// Learned in a layout pass and published a turn later: SwiftUI must not be told
    /// of a change while it is updating.
    func followingChanged(_ following: Bool, reason: String = "layout") {
        guard latestFollowing != following || isFollowing != following || reason != "layout" else { return }
        if latestFollowing != following || reason != "layout" {
            latestFollowingReason = reason
        }
        latestFollowing = following
        guard !publishScheduled else { return }
        publishScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.publishScheduled = false
            if self.isFollowing != self.latestFollowing { self.isFollowing = self.latestFollowing }
            self.onFollowingChanged?(self.latestFollowing)
        }
    }

    /// The chat follows its end now (`isFollowing` is published a turn later).
    var isFollowingNow: Bool { scroller?.isFollowingNow ?? true }

    /// New rows for `chatId`, straight from the chat's store rather than through a
    /// SwiftUI body: a streamed update redraws no view on its way to the list. Before
    /// the list exists they arrive with its first content.
    /// `changedRowIDs`: the rows that changed since the rows of `generation - 1`, when
    /// the store knows (nil: compare them all). `hasOlder`: the chat has older messages, not
    /// loaded.
    func setRows(_ rows: [NativeChatRow], chatId: String?, generation: UInt64, hasOlder: Bool = false,
                 changedRowIDs: Set<String>? = nil) {
        #if DEBUG
        if DebugFreeze.rows, scroller?.holdsRows(of: chatId) == true { return }
        #endif
        scroller?.updateRows(rows, chatId: chatId, generation: generation, hasOlder: hasOlder, changedRowIDs: changedRowIDs)
    }

    /// A chat was entered: its end, held there while it settles.
    func enter(reason: String = "enter") { scroller?.enter(reason: reason) }
    /// The end, at once or gliding.
    func scrollToBottom(animated: Bool, reason: String = "scrollToBottom") {
        pendingShow = nil
        scroller?.scrollToBottom(animated: animated, reason: reason)
    }
    /// `rowID` in the middle of the space between the bar and the composer. Asked for
    /// `chatId`'s rows, it waits a moment for them to arrive.
    func show(rowID: String, chatId: String?) {
        if let scroller {
            pendingShow = nil
            scroller.place(.show(rowID), chatId: chatId)
        } else {
            pendingShow = (rowID, chatId)
        }
    }
    /// `rowID` with its top `screenOffset` below the scroll view's top, as the page keeps a place.
    func hold(rowID: String, screenOffset: CGFloat, chatId: String?) {
        scroller?.place(.hold(rowID, screenOffset), chatId: chatId)
    }
    /// Where the reader is: following, or the first row below the bar and how far its
    /// top is below the scroll view's top.
    func position() -> (rowID: String?, screenOffset: CGFloat, following: Bool)? { scroller?.position() }
}

/// One mounted row: its SwiftUI view in a hosting controller, inside a container the
/// list places by frame. The name ends in "MarkerView" and it carries `rowId`, so the
/// harness's trackers find rows as they found the old row markers.
#if DEBUG
/// `[LISTWHY]`: inside a `HostLayoutTimer` window (a tab switch, an open), why the chat's list and
/// its rows laid out: what changed in each update, each layout's cause, the scroller's safe area
/// and traits, and how many row hosts laid out, resized or not, hidden or not. One line a window,
/// written a moment after it starts. On Peter's Duo every tab switch laid out 67-152 rows of the
/// hidden chat, with `listSkipsIdleUpdates` on, in a 50-154 ms commit (19 November 2026).
@MainActor
enum ListWhy {
    private static var label: String?
    private static var notes: [String: Int] = [:]
    private static var rows = (same: 0, resized: 0, hidden: 0)
    private static var flushScheduled = false

    static func note(_ what: @autoclosure () -> String) {
        guard begin() else { return }
        notes[what(), default: 0] += 1
    }

    static func rowLaidOut(resized: @autoclosure () -> Bool, hidden: @autoclosure () -> Bool) {
        guard begin() else { return }
        if resized() { rows.resized += 1 } else { rows.same += 1 }
        if hidden() { rows.hidden += 1 }
    }

    private static func begin() -> Bool {
        guard let active = HostLayoutTimer.activeLabel else { return false }
        if active != label { flush(); label = active }
        if !flushScheduled {
            flushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MainActor.assumeIsolated { flush() } }
        }
        return true
    }

    private static func flush() {
        flushScheduled = false
        guard let label, !notes.isEmpty || rows.same + rows.resized > 0 else { return }
        let parts = notes.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }
        PerfJournal.append("[LISTWHY] \(label): rows laid out \(rows.same) same size, \(rows.resized) resized, "
                           + "\(rows.hidden) hidden | " + parts.joined(separator: "; "))
        notes = [:]
        rows = (0, 0, 0)
        self.label = nil
    }
}
#endif

final class NativeChatListRowMarkerView: UIView {
    let rowId: String
    /// The row's SwiftUI view in a hosting controller that takes none of the window's
    /// safe area: the list places rows, and the clearances are its own. For a while rows
    /// were `UIHostingConfiguration` content views, which have no such setting. A row
    /// passing under the top bar held its content at the bar's edge, then let it go, so
    /// messages seemed to stick at the top as the chat scrolled; told to ignore the safe
    /// area at top and bottom, they still stuck on the open Duo in portrait until the
    /// phone was turned (Peter, 9 November 2026). The frame gaps once put down to these
    /// controllers were the test polling the accessibility tree. Side by side on the Duo
    /// simulator, flinging through 170 rows: one hitch in each of two rounds, against 3
    /// and 7 for the content views; the keyboard coming up, a worst frame of 45 and
    /// 56 ms against 33 and 42; a send and a streaming reply the same.
    private let host: UIHostingController<AnyView>?
    #if DEBUG
    /// `-perfOff rowController`: the row in a `UIHostingConfiguration` content view, as
    /// before, for an A/B of the two hostings.
    private let contentView: (UIView & UIContentView)?
    #endif
    /// The row revision and width its height was measured at.
    var measuredRevision: UInt64 = .max
    var measuredWidth: CGFloat = -1
    var revision: UInt64 = 0
    /// The row's state beyond its content (its toolbar open, a highlight) as last hosted.
    var state = 0
    /// Placed at least once: a row far from the screen may then keep its frame until it
    /// comes near (`NativeChatListScroller.place`).
    var isPlaced = false
    /// Set when `HostKey` changed while this row was off-screen; flushed before its next
    /// measure or `growStep` so 160–200 cached rows never re-host in a single frame.
    var needsRehost = false
    /// In the window through a frame since its content or width last changed, and so
    /// drawn. Drawn, a far row comes back in about a millisecond; never drawn, its first
    /// drawing, 5-15 ms of SwiftUI text, fell in the frame a fling brought it back in
    /// (iPhone 17 Pro Max, 12 November 2026). At rest the list draws far rows ahead,
    /// one a frame (`NativeChatListScroller.growStep`).
    private(set) var hasBeenDrawn = false
    /// When the row last went into the window.
    private var attachedAt: CFTimeInterval = 0
    /// How long in the window counts as drawn: a frame at the 60 Hz the growth runs at.
    static let drawnAfter: CFTimeInterval = 1.0 / 60
    /// Shown or hidden far away, for the row's content (`NativeChatRowPresence`).
    private let presence: NativeChatRowPresence

    /// Records the row as drawn once it has been in the window for a frame.
    func noteDrawnIfDue(now: CFTimeInterval) {
        if !hasBeenDrawn, window != nil, !isHidden, now - attachedAt >= Self.drawnAfter { hasBeenDrawn = true }
    }

    init(rowId: String, content: AnyView) {
        self.rowId = rowId
        let presence = NativeChatRowPresence()
        self.presence = presence
        #if DEBUG
        if PerfSwitch.isOff("rowController") {
            self.host = nil
            self.contentView = Self.configuration(AnyView(content.environment(\.nativeChatRowPresence, presence))).makeContentView()
            super.init(frame: .zero)
            clipsToBounds = false
            if let contentView {
                contentView.backgroundColor = .clear
                addSubview(contentView)
            }
            return
        }
        self.contentView = nil
        #endif
        let host = TimedHostingController(rootView: AnyView(content.environment(\.nativeChatRowPresence, presence)))
        host.timerName = "chatRows"
        self.host = host
        super.init(frame: .zero)
        // Chat rows size strictly from `width` and read neither horizontal nor vertical
        // size class; locking both prevents Duo folds/rotations (`.compact <-> .regular`)
        // from invalidating up to 200 hosted SwiftUI graphs at once (`obs_mwca9e7l`).
        traitOverrides.horizontalSizeClass = .compact
        traitOverrides.verticalSizeClass = .regular
        host.traitOverrides.horizontalSizeClass = .compact
        host.traitOverrides.verticalSizeClass = .regular
        host.view.backgroundColor = .clear
        // The list sizes the row horizontally; keep `sizingOptions = []` because
        // `.preferredContentSize` evaluates SwiftUI at unconstrained width and collapses
        // wrapped thinking/assistant/tool rows (`275->28`, `88->0`), overlapping panels.
        // SwiftUI-driven height changes are reported by `.onGeometryChange` in `rowView(_:)`.
        host.sizingOptions = []
        host.safeAreaRegions = []
        clipsToBounds = false
        addSubview(host.view)
    }

    var childHostController: UIHostingController<AnyView>? { host }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    #if DEBUG
    private static func configuration(_ content: AnyView) -> UIHostingConfiguration<AnyView, EmptyView> {
        UIHostingConfiguration { AnyView(content.ignoresSafeArea(.all, edges: .vertical)) }.margins(.all, 0)
    }
    #endif

    /// The row drawn with new content (its row changed, or what all rows share).
    func setContent(_ content: AnyView) {
        hasBeenDrawn = false
        let content = AnyView(content.environment(\.nativeChatRowPresence, presence))
        #if DEBUG
        if let contentView {
            contentView.configuration = Self.configuration(content)
            contentView.setNeedsLayout()
            setNeedsLayout()
            return
        }
        #endif
        host?.rootView = content
        host?.view.setNeedsLayout()
        setNeedsLayout()
    }

    var isPresentingModal: Bool { host?.presentedViewController != nil }

    private var syncedStyle: UIUserInterfaceStyle = .unspecified
    private var syncedScale: CGFloat = 0
    private var syncedSizeCategory: UIContentSizeCategory = .unspecified

    /// Keeps appearance, scale and Dynamic Type synced with the enclosing scroller even
    /// while a far cached row is detached from `window` (`obs_mwca9e7l`).
    func syncTraits(from traits: UITraitCollection) {
        if traits.userInterfaceStyle != .unspecified,
           syncedStyle != traits.userInterfaceStyle {
            syncedStyle = traits.userInterfaceStyle
            traitOverrides.userInterfaceStyle = traits.userInterfaceStyle
            host?.traitOverrides.userInterfaceStyle = traits.userInterfaceStyle
        }
        if traits.displayScale > 0,
           syncedScale != traits.displayScale {
            syncedScale = traits.displayScale
            traitOverrides.displayScale = traits.displayScale
            host?.traitOverrides.displayScale = traits.displayScale
        }
        if traits.preferredContentSizeCategory != .unspecified,
           syncedSizeCategory != traits.preferredContentSizeCategory {
            syncedSizeCategory = traits.preferredContentSizeCategory
            traitOverrides.preferredContentSizeCategory = traits.preferredContentSizeCategory
            host?.traitOverrides.preferredContentSizeCategory = traits.preferredContentSizeCategory
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        #if DEBUG
        contentView?.frame = bounds
        ListWhy.rowLaidOut(resized: host.map { $0.view.frame.size != bounds.size } ?? false,
                           hidden: isHidden || superview?.window == nil)
        #endif
        if let hostView = host?.view, hostView.frame != bounds {
            hostView.frame = bounds
        }
        #if DEBUG
        // `[MDLAYOUT]`: opt-in timing of the first hosted layout after a row joins
        // the window. Forcing that layout changes UIKit's scheduling, so normal
        // probes leave it to the natural pass. Use Instruments to judge scrolling.
        if !DebugProbes.off, NativeChatPerformance.debugForceLayoutMeasurements,
           firstLayoutPending, window != nil, let hostView = host?.view {
            firstLayoutPending = false
            let started = CACurrentMediaTime()
            hostView.layoutIfNeeded()
            let ms = (CACurrentMediaTime() - started) * 1000
            // Every tool-call row, whatever it took, to compare tool strips' first layouts.
            if ms >= 8 || rowId.contains("_toolcall_") {
                PerfJournal.append(String(format: "[MDLAYOUT] row=%@ %.1fms h=%.0f attach+%.0fms",
                                          String(rowId.suffix(40)), ms, bounds.height, (started - attachedAt) * 1000))
            }
        }
        #endif
    }

    #if DEBUG
    /// The row joined the window and has not been laid out since (`[MDLAYOUT]`).
    private var firstLayoutPending = false
    #endif

    /// A row's sheets, popovers and menus present from a view controller in the window.
    /// A far cached row leaves its parent controller, hidden in the window (`hideFar`) or
    /// out of it (here), so window folds and rotations only visit near rows.
    override func willMove(toSuperview newSuperview: UIView?) {
        if newSuperview == nil, let host, host.parent != nil, host.presentedViewController == nil {
            host.willMove(toParent: nil)
            host.removeFromParent()
        }
        super.willMove(toSuperview: newSuperview)
    }

    #if DEBUG
    /// Time inside `didMoveToWindow`, for `[LISTPERF]`'s split of a far row's return.
    static var debugMoveToWindowMs = 0.0
    #endif

    override func didMoveToWindow() {
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        defer {
            if let started { Self.debugMoveToWindowMs += (CACurrentMediaTime() - started) * 1000 }
        }
        #endif
        super.didMoveToWindow()
        if window != nil { attachedAt = CACurrentMediaTime() }
        #if DEBUG
        if !DebugProbes.off, window != nil { firstLayoutPending = true }
        #endif
        guard let host else { return }
        if window != nil, superview != nil {
            if host.parent == nil, let parent = superview.flatMap(Self.controller(of:)) {
                parent.addChild(host)
                host.didMove(toParent: parent)
            }
            host.view.frame = bounds
            host.view.setNeedsLayout()
        } else if host.parent != nil, host.presentedViewController == nil {
            host.willMove(toParent: nil)
            host.removeFromParent()
        }
    }

    /// A far row hidden where it is (`NativeChatPerformance.holdPassedRows`), out of its
    /// parent controller as a row out of the window is, so a fold's transition skips it.
    /// It keeps its drawing: shown again, it costs about 0.1 ms, where one put back in the
    /// window is laid out again by SwiftUI, 1.8 ms (simulator, 12 November 2026).
    func hideFar() {
        isHidden = true
        isUserInteractionEnabled = false
        if presence.isShown { presence.isShown = false }
        if let host, host.parent != nil, host.presentedViewController == nil {
            host.willMove(toParent: nil)
            host.removeFromParent()
        }
    }


    /// The row near the screen again: shown, and back in its parent controller.
    func showNear() {
        isHidden = false
        isUserInteractionEnabled = true
        if !presence.isShown { presence.isShown = true }
        attachedAt = CACurrentMediaTime()
        if let host, host.parent == nil, let parent = superview.flatMap(Self.controller(of:)) {
            parent.addChild(host)
            host.didMove(toParent: parent)
        }
    }

    private static func controller(of view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }

    /// The row's height at `width`: its ideal height, as `NativeChatListRowLayout` answers
    /// a proposal with no height.
    func measure(width: CGFloat) -> CGFloat {
        var size = CGSize.zero
        #if DEBUG
        if let contentView {
            size = contentView.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        }
        #endif
        if let host {
            #if DEBUG
            // `[MDMEASURE]`: a row's text is laid out here as well as in its first layout
            // (`[MDLAYOUT]`), so moving that cost out of the first layout is seen, not hidden.
            let started = DebugProbes.off ? nil : CACurrentMediaTime()
            #endif
            size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            #if DEBUG
            if let started {
                let ms = (CACurrentMediaTime() - started) * 1000
                if ms >= 2 {
                    PerfJournal.append(String(format: "[MDMEASURE] row=%@ %.1fms w=%.0f h=%.0f",
                                              String(rowId.suffix(40)), ms, width, size.height))
                }
            }
            #endif
        }
        // At a new width its text flows anew and is drawn again.
        if width != measuredWidth { hasBeenDrawn = false }
        measuredWidth = width
        measuredRevision = revision
        return size.height.isFinite ? max(0, size.height.rounded(.up)) : 0
    }

    /// Marks the row measured at `width` without invoking SwiftUI `sizeThatFits`,
    /// used for rows whose layout height is fixed (e.g. standalone 44 pt tool strips).
    func setMeasuredHeight(width: CGFloat) {
        if width != measuredWidth { hasBeenDrawn = false }
        measuredWidth = width
        measuredRevision = revision
    }
}

@MainActor
final class NativeChatListScroller: UIScrollView, UIScrollViewDelegate {
    struct Content {
        var chatId: String?
        var rows: [NativeChatRow] = []
        /// Which change of the rows these are. Rows reach the list two ways, from the
        /// chat's store (`NativeChatListHandle.setRows`) and with the chat view's content,
        /// and a leaf can hand the list content from an older body (the composer's fold,
        /// mid-scroll): the list keeps the newest rows it was given.
        var rowsGeneration: UInt64 = 0
        /// The chat has older messages than `rows`, not loaded. It comes with the rows: the
        /// banner that says so (`header`) is the last chat's until the chat view runs again.
        var hasOlder = false
        /// Each row's state beyond the row itself (its toolbar open, a highlight); a
        /// row whose state changes is measured again.
        var rowStates: [String: Int] = [:]
        /// The load-more banner above the first row, and a key that changes with it.
        var header: AnyView?
        var headerKey: String = ""
        /// The bar's clearance above the rows and the composer's (and keyboard's) below.
        var topInset: CGFloat = 0
        var bottomInset: CGFloat = 0
        /// Side gutters: 12, or none on the side of the system's tab rail (`RailGutters`).
        var leadingGutter: CGFloat = 12
        var trailingGutter: CGFloat = 12
        /// Everything besides width and scale that sets how tall rows draw.
        var textMetrics: String = "default"
        var environment: EnvironmentValues = EnvironmentValues()
        var makeRow: (NativeChatRow) -> AnyView = { _ in AnyView(EmptyView()) }
    }

    enum Placement: Equatable {
        /// The row in the middle of the space between the bar and the composer.
        case show(String)
        /// The row's top this far below the scroll view's top.
        case hold(String, CGFloat)

        var rowID: String {
            switch self {
            case .show(let id), .hold(let id, _): return id
            }
        }
    }

    /// Space the old stack kept around its rows: its padding, spacing, the clearance less
    /// the composer gap trim, and the bottom anchor (`NativeChatView.scrollContent`).
    static let rowSpacing: CGFloat = 10
    static let edgePadding: CGFloat = 12
    static let composerGapTrim: CGFloat = 25
    static let headerID = "__header"
    /// How long a placement waits for its row to arrive.
    static let placementPatience: CFTimeInterval = 10
    /// How long after an entry the list traces what it does with the offset.
    static let traceSeconds: CFTimeInterval = 4
    /// How long a drop in the bottom clearance waits before the chat moves for it. A
    /// rise is taken at once (nothing may sit under a growing composer or keyboard), and
    /// cancels a drop still waiting: on Peter's iPhone 17 Pro Max (9 November 2026) the
    /// composer folded to its pill and unfolded 15 ms later, 195 → 106 → 195 pt.
    static let clearanceDropDelay: CFTimeInterval = 0.06
    /// Rows kept mounted: up to `mountedCap` grown at rest; past `mountedHardCap` (a fling
    /// into rows not grown yet) the farthest go back down to `mountedCap`.
    static let mountedCap = 160
    static let mountedHardCap = 200
    /// Rows past `mountedHardCap` dropped a layout (`gentleTrim`).
    static let trimPerLayout = 2
    /// Rows mounted a frame beyond the screen while the chat moves (a finger, a coast, a
    /// glide); rows coming onto the screen are always mounted at once. A page of older
    /// rows landing as the reader flung toward it put a whole screen of new rows into the
    /// overscan at once: 25-70 mounted and measured in one frame, 78-180 ms on an iPhone
    /// 17 Pro Max (11 November 2026). The rest are mounted at rest (`growStep`).
    ///
    /// None since 12 November 2026. A row new to the window costs about 5 ms to mount,
    /// measure and place and about 9 ms more to draw the first time, so mounting ahead
    /// made every such frame late: on Peter's Duo, two a frame after a page landed
    /// mid-coast gave 2-5 late frames in a row (7-12 ms of layout each, 15-27 ms busy),
    /// one a frame 13-17 ms busy frames, and none, no frame of the list's own late.
    /// Rows the coast never reaches are built at rest, where nothing moves.
    static let overscanMountsWhileMoving = 0
    /// The same at rest, per layout: growth (`growStep`) mounts the rest one a frame, so
    /// the end of a coast over new rows is not one long frame either.
    static let overscanMountsAtRest = 4

    weak var handle: NativeChatListHandle?
    private var content = Content()
    private var viewport = NativeChatViewport()
    private var ledger = NativeChatWindowModel(layout: .init(width: 320))
    private var revisions = NativeChatRowRevisionTracker<NativeChatRow>()
    private var rowIndex: [String: Int] = [:]
    private var revisionByID: [String: UInt64] = [:]
    private var mounted: [String: NativeChatListRowMarkerView] = [:]

    func childHostForTesting(_ rowId: String) -> UIHostingController<AnyView>? {
        mounted[rowId]?.childHostController
    }
    private var header: NativeChatListRowMarkerView?
    private var headerHeight: CGFloat = 0
    private var isWritingOffset = false
    private var isLayingOut = false
    private var isScrollingToTop = false
    private var glideLink: CADisplayLink?
    private var lastGlideFrame: CFTimeInterval = 0
    private var growthLink: CADisplayLink?
    /// The rows within a screen of the visible area, as of the last pass.
    private var visibleRange: Range<Int> = 0..<0
    /// A row to show or hold that has not arrived yet, for the chat it was asked for.
    private var pendingPlacement: (placement: Placement, chatId: String?, asked: CFTimeInterval)?
    private var nearTopRequested = false
    /// A release of held older rows is on its way (`checkNearTop`).
    private var olderRowsReleaseAsked = false
    private var cachedGeometry: (key: GeometryKey, value: NativeChatViewport.Geometry)?
    /// The geometry's row ids and each one's place among them: built again only when the
    /// rows change, and shared by every layout until then (`NativeChatViewport.Geometry`).
    private var geometryRows: (structure: UInt64, count: Int, order: [String], index: [String: Int])?
    private var enteredAt: CFTimeInterval = 0
    /// Rows beyond the screen this layout may still mount (`overscanMountsWhileMoving`).
    private var overscanMountBudget = Int.max
    private let tapFilter = NativeChatListTapFilter()
    /// The bottom clearance the layout uses: `content.bottomInset` once a drop has held.
    private var bottomInset: CGFloat = 0
    private var pendingDrop: DispatchWorkItem?

    /// Placement geometry parameters whose unchanged values let `place` revisit only
    /// previously deferred far rows (`deferredFarFrameIDs`) instead of all mounted rows.
    private struct PlacedState: Equatable {
        var generation: UInt64
        var origin: CGFloat
        var width: CGFloat
        var headerHeight: CGFloat
    }
    private var lastPlacedState: PlacedState?
    private var deferredFarFrameIDs: Set<String> = []
    private var visibleInTreeIDs: Set<String> = []
    private var hiddenInTreeIDs: Set<String> = []
    private var cleanVisibleRange: Range<Int>?
    private var cachedLayoutKey: (width: CGFloat, scale: CGFloat, textMetrics: String, leadingGutter: CGFloat, trailingGutter: CGFloat, key: NativeChatWindowModel.LayoutKey)?

    static func fixedRowHeight(for row: NativeChatRow, rowState: Int) -> CGFloat? {
        NativeChatListRowSizing.fixedRowHeight(for: row, rowState: rowState)
    }

    private func attachNear(_ view: NativeChatListRowMarkerView, id: String) {
        if view.superview !== self { insertSubview(view, at: 0) }
        if view.isHidden { view.showNear() }
        hiddenInTreeIDs.remove(id)
        visibleInTreeIDs.insert(id)
    }

    private func hideInPlace(_ view: NativeChatListRowMarkerView, id: String) {
        view.hideFar()
        visibleInTreeIDs.remove(id)
        hiddenInTreeIDs.insert(id)
    }

    private func detachFromTree(_ view: NativeChatListRowMarkerView, id: String) {
        view.removeFromSuperview()
        visibleInTreeIDs.remove(id)
        hiddenInTreeIDs.remove(id)
    }
    #if DEBUG
    /// One `[LISTPERF]` line per gesture, with what the list did while it ran.
    private let frames = NativeChatScrollFrames(path: "owned")
    private struct PerfCounts {
        var layouts = 0, mounts = 0, unmounts = 0, measures = 0, rehosts = 0, corrections = 0
        var layoutMs = 0.0, maxLayoutMs = 0.0, measureMs = 0.0, maxMeasureMs = 0.0
        /// Far rows put back in the window (`updateFarRowVisibility`), timed with the
        /// row's own layout, and rows taken out of it.
        var attaches = 0, detaches = 0, attachMs = 0.0, maxAttachMs = 0.0
        /// An attach's time split: going into the window (of which `didMoveToWindow`'s
        /// own), then the row's layout. And a detach's time.
        var attachInsertMs = 0.0, attachMoveMs = 0.0, attachLayoutMs = 0.0, detachMs = 0.0, maxDetachMs = 0.0
        /// Hidden rows kept in the window (`holdPassedRows`): the most at once in the
        /// gesture, and those the cap sent out of the window while it moved.
        var maxHeld = 0, evictions = 0
    }
    private var perf = PerfCounts()
    /// The counts at the last frame, for a late frame's `[LISTHITCH]` line.
    private var frameStart = PerfCounts()

    /// What the list did since the last frame, for a late one: its layouts and their time,
    /// and what they held (rows put back in the window, mounted, measured, hosted again).
    /// Also for a frame on time in which rows came into the window: Instruments finds
    /// frames shown late that the probe's own clock cannot see (a late commit or render),
    /// and their times are matched against these lines.
    private func workSinceLastFrame(late: Bool) -> String? {
        defer { frameStart = perf }
        guard late || perf.attaches > frameStart.attaches || perf.mounts > frameStart.mounts else { return nil }
        let d = frameStart
        return String(format: "layouts=%d layoutMs=%.1f attaches=%d attachMs=%.1f mounts=%d measures=%d measureMs=%.1f rehosts=%d corrections=%d mounted=%d",
                      perf.layouts - d.layouts, perf.layoutMs - d.layoutMs, perf.attaches - d.attaches, perf.attachMs - d.attachMs,
                      perf.mounts - d.mounts, perf.measures - d.measures, perf.measureMs - d.measureMs,
                      perf.rehosts - d.rehosts, perf.corrections - d.corrections, mounted.count)
    }
    /// Every gesture's attach counts since the harness last cleared them.
    static var debugGestureTotals = AttachTotals()
    struct AttachTotals {
        var attaches = 0, detaches = 0, attachMs = 0.0, maxAttachMs = 0.0
        var insertMs = 0.0, moveMs = 0.0, layoutMs = 0.0, detachMs = 0.0, maxDetachMs = 0.0
        var summary: String {
            String(format: "attaches=%d attachMs=%.0f maxAttachMs=%.1f insertMs=%.0f moveMs=%.0f attachLayoutMs=%.0f detaches=%d detachMs=%.0f maxDetachMs=%.1f",
                   attaches, attachMs, maxAttachMs, insertMs, moveMs, layoutMs, detaches, detachMs, maxDetachMs)
        }
    }
    private func noteAttach(insertMs: Double, moveMs: Double, layoutMs: Double) {
        let ms = insertMs + layoutMs
        perf.attaches += 1
        perf.attachMs += ms
        perf.maxAttachMs = max(perf.maxAttachMs, ms)
        perf.attachInsertMs += insertMs
        perf.attachMoveMs += moveMs
        perf.attachLayoutMs += layoutMs
        Self.debugGestureTotals.attaches += 1
        Self.debugGestureTotals.attachMs += ms
        Self.debugGestureTotals.maxAttachMs = max(Self.debugGestureTotals.maxAttachMs, ms)
        Self.debugGestureTotals.insertMs += insertMs
        Self.debugGestureTotals.moveMs += moveMs
        Self.debugGestureTotals.layoutMs += layoutMs
    }
    private func noteDetach(ms: Double) {
        perf.detaches += 1
        perf.detachMs += ms
        perf.maxDetachMs = max(perf.maxDetachMs, ms)
        Self.debugGestureTotals.detaches += 1
        Self.debugGestureTotals.detachMs += ms
        Self.debugGestureTotals.maxDetachMs = max(Self.debugGestureTotals.maxDetachMs, ms)
    }

    private func perfSummary() -> String {
        String(format: "layouts=%d layoutMs=%.0f maxLayoutMs=%.1f mounts=%d unmounts=%d measures=%d measureMs=%.0f maxMeasureMs=%.1f rehosts=%d corrections=%d attaches=%d attachMs=%.0f maxAttachMs=%.1f insertMs=%.0f moveMs=%.0f attachLayoutMs=%.0f detaches=%d detachMs=%.0f maxDetachMs=%.1f mounted=%d rows=%d held=%d maxHeld=%d evictions=%d",
               perf.layouts, perf.layoutMs, perf.maxLayoutMs, perf.mounts, perf.unmounts, perf.measures,
               perf.measureMs, perf.maxMeasureMs, perf.rehosts, perf.corrections,
               perf.attaches, perf.attachMs, perf.maxAttachMs, perf.attachInsertMs, perf.attachMoveMs, perf.attachLayoutMs,
               perf.detaches, perf.detachMs, perf.maxDetachMs, mounted.count, content.rows.count,
               heldCount, perf.maxHeld, perf.evictions)
    }

    /// Hidden rows in the window now.
    private var heldCount: Int { hiddenInTreeIDs.count }

    /// What one layout did, gesture or not: a layout of `slowLayoutMs` or more is logged
    /// as `[LISTSLOW]` with where its time went (at most two a second). At rest in a long
    /// chat, each update stalled the phone 110-150 ms inside the layout pass (iPhone 17
    /// Pro Max, 11 November 2026), and `[LISTPERF]` only counts gestures.
    private struct PassCounts {
        var passes = 0, mounts = 0, unmounts = 0, measures = 0, moved = 0, resized = 0, far = 0
        var measureMs = 0.0, maxMeasureMs = 0.0, headerMs = 0.0, geometryMs = 0.0, placeMs = 0.0
        var mountMs = 0.0, unmountMs = 0.0, commitMs = 0.0
        var slowest = "-"
        var keyChanged = false
    }
    private var passCounts = PassCounts()
    private var correctionLogWindow: (start: CFTimeInterval, count: Int) = (0, 0)
    private var lastSlowLine: CFTimeInterval = 0
    static let slowLayoutMs = 12.0

    private func logSlowLayout(_ ms: Double) {
        MainThreadSampler.record("ownedList.layout", ms: ms)
        let now = CACurrentMediaTime()
        guard ms >= Self.slowLayoutMs, now - lastSlowLine >= 0.5, let log = handle?.onTrace else { return }
        lastSlowLine = now
        let c = passCounts
        log(String(format: "LOG: [LISTSLOW] %.1fms passes=%d measures=%d measureMs=%.1f maxMeasureMs=%.1f mounts=%d mountMs=%.1f unmounts=%d unmountMs=%.1f moved=%d resized=%d far=%d placeMs=%.1f geometryMs=%.1f commitMs=%.1f headerMs=%.1f key=%d visible=%d mounted=%d rows=%d moving=%d following=%d slowest=%@",
                   ms, c.passes, c.measures, c.measureMs, c.maxMeasureMs, c.mounts, c.mountMs, c.unmounts, c.unmountMs,
                   c.moved, c.resized, c.far, c.placeMs, c.geometryMs, c.commitMs, c.headerMs, c.keyChanged ? 1 : 0,
                   visibleRange.count, mounted.count, content.rows.count, isMoving ? 1 : 0, viewport.isFollowing ? 1 : 0,
                   c.slowest as NSString))
    }
    #endif

    /// What every hosted row is drawn with besides its own row and state. When it
    /// changes every mounted row (up to 160) is hosted again; otherwise only the rows
    /// whose row or state changed are, so a streaming reply redraws one row. Not whether
    /// the screen is shown: no row reads it, and a tab hidden and shown again would
    /// host every row again. Nor the composer's working tint: only the composer's own
    /// status reads it, and each change hosted every mounted row again (an iPhone 15
    /// Pro Max logged it as a chat opened; 11 November 2026).
    private struct HostKey: Equatable {
        var textMetrics: String
        var leadingGutter: CGFloat
        var trailingGutter: CGFloat
        var themeVersion: Int
        var font: Font?
        var sessionListModel: ObjectIdentifier?
        var windowContext: ObjectIdentifier?

        init(_ content: Content) {
            let environment = content.environment
            textMetrics = content.textMetrics
            leadingGutter = content.leadingGutter
            trailingGutter = content.trailingGutter
            themeVersion = environment.ripulThemeVersion
            font = environment.font
            sessionListModel = environment.ripulSessionListModel.map(ObjectIdentifier.init)
            windowContext = environment.ripulWindowContext.map(ObjectIdentifier.init)
        }
    }
    private var hostKey: HostKey?

    private struct GeometryKey: Equatable {
        var generation: UInt64
        var rows: Int
        var origin: CGFloat
        var headerTop: CGFloat?
        var bottom: CGFloat
        var viewport: CGFloat
        var restsAtEnd: Bool
    }

    init() {
        super.init(frame: .zero)
        Self.live.add(self)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        alwaysBounceVertical = true
        showsHorizontalScrollIndicator = false
        backgroundColor = .clear
        scrollsToTop = true
        accessibilityIdentifier = "NativeChatView.scroller"
        // A tap on the chat, outside text and pages, puts the keyboard away.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = tapFilter
        addGestureRecognizer(tap)
        applyEdgeEffects()
        // perf-ok: event-driven visibility change when ChatOwnLayer parks or uncovers the chat host
        NotificationCenter.default.addObserver(self, selector: #selector(chatHostVisibilityChanged),
                                               name: RipulChatLayerState.chatHostHiddenChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private var isHiddenInHost: Bool {
        RipulChatLayerState.isChatHostHidden || isHidden || window == nil
    }
    private var pendingHiddenSync = false
    /// Set while the chat host/cover is parked off-screen or hidden behind another tab.
    /// Every row leaves the view tree so Core Animation frees its `CGDrawingLayer` bitmaps.
    private var isParkedHidden = false

    @objc private func appDidBecomeActive() {
        MainActor.assumeIsolated {
            guard !isParkedHidden, !isHiddenInHost, moveHoldMargin != nil else { return }
            restoreAfterMove()
        }
    }

    @objc private func chatHostVisibilityChanged() {
        MainActor.assumeIsolated {
            if isHiddenInHost {
                stopGlide(reason: "hidden")
                return
            }
            if isParkedHidden {
                unparkFromHidden(restoreSoon: false)
            }
            guard pendingHiddenSync else { return }
            pendingHiddenSync = false
            for (id, view) in mounted where view.needsRehost {
                guard let index = rowIndex[id] else { continue }
                view.needsRehost = false
                view.syncTraits(from: traitCollection)
                view.setContent(rowView(content.rows[index]))
            }
            if let header, let body = content.header {
                header.syncTraits(from: traitCollection)
                header.setContent(headerView(body))
            }
            applyPendingPlacement()
            setNeedsLayout()
            startGlideIfNeeded()
        }
    }

    @objc private func tapped() { window?.endEditing(true) }

    /// Hide UIKit's scroll edge effects on the chat list (each is a backdrop capture and
    /// blur the render server redraws on every frame of a scroll).
    private func applyEdgeEffects() {
        guard #available(iOS 26.0, *) else { return }
        if !topEdgeEffect.isHidden { topEdgeEffect.isHidden = true }
        if !bottomEdgeEffect.isHidden { bottomEdgeEffect.isHidden = true }
        if !leftEdgeEffect.isHidden { leftEdgeEffect.isHidden = true }
        if !rightEdgeEffect.isHidden { rightEdgeEffect.isHidden = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // MARK: Content

    /// Rows from `NativeChatListHandle.setRows`, with the rest of the content as the
    /// chat view last gave it.
    #if DEBUG
    /// Whether the list shows rows of `chatId` already (`DebugFreeze`).
    func holdsRows(of chatId: String?) -> Bool {
        !content.rows.isEmpty && content.chatId == chatId
    }
    #endif

    func updateRows(_ rows: [NativeChatRow], chatId: String?, generation: UInt64, hasOlder: Bool = false,
                    changedRowIDs: Set<String>? = nil) {
        var new = content
        new.rows = rows
        new.chatId = chatId
        new.rowsGeneration = generation
        new.hasOlder = hasOlder
        // Only a hint for the rows just before these: from any older rows, compare all.
        let follows = generation == content.rowsGeneration &+ 1 && chatId == content.chatId
        // `textDrawnOffMain`: lay the messages' text out in the background before rows join the
        // window, only the changed rows while a reply streams.
        if NativeChatPerformance.isEnabled(.textDrawnOffMain) {
            let changed = follows ? changedRowIDs : nil
            let warming = rows.lazy.filter { changed?.contains($0.id) ?? true }.compactMap(NativeChatDrawnText.warmable)
            NativeChatDrawnText.warm(Array(warming))
        }
        update(new, changedRowIDs: follows ? changedRowIDs : nil)
    }

    func update(_ given: Content) { update(given, changedRowIDs: nil) }

    /// `changedRowIDs`, when known, are the only rows whose content may differ from the
    /// rows the list holds: a streamed update compares and re-hosts those, not all of a
    /// long chat's rows (with every row compared, an update cost 5 ms at 170 rows on an
    /// iPhone 17 Pro Max, 11 November 2026).
    private func update(_ given: Content, changedRowIDs: Set<String>?) {
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        defer {
            if let started {
                let ms = (CACurrentMediaTime() - started) * 1000
                MainThreadSampler.record("ownedList.update", ms: ms)
                if ms >= 1 {
                    ChatSlideProbe.mark(String(format: "ownedList.update rows=%d changed=%@ %.1fms", content.rows.count,
                                               changedRowIDs.map { "\($0.count)" } ?? "all", ms))
                }
            }
        }
        #endif
        var new = given
        if new.rowsGeneration < content.rowsGeneration {
            new.rows = content.rows
            new.chatId = content.chatId
            new.rowsGeneration = content.rowsGeneration
            new.hasOlder = content.hasOlder
        }
        let old = content
        let chatChanged = new.chatId != old.chatId
        let rowsChanged: Bool
        if chatChanged {
            rowsChanged = true
        } else if let changedRowIDs {
            rowsChanged = !changedRowIDs.isEmpty || new.rows.count != old.rows.count
        } else {
            rowsChanged = new.rows != old.rows
        }
        content = new
        cleanVisibleRange = nil
        if !old.environment.screenIsShown && new.environment.screenIsShown && isParkedHidden {
            unparkFromHidden(restoreSoon: false)
        } else if old.environment.screenIsShown && !new.environment.screenIsShown {
            stopGrowth()
        }
        if chatChanged { resetForChat() }
        if rowsChanged { updateLedger(changedRowIDs: chatChanged ? nil : changedRowIDs) }
        if rowsChanged, !chatChanged { rowsLanded(after: old.rows) }
        let key = HostKey(content)
        let hostAll = key != hostKey
        #if DEBUG
        let previousHostKey = hostKey
        // Every mounted row hosted again, up to 200: say which shared value changed, and
        // how long it took (a 3.8 s stall drawing Markdown on the Duo, 11 November 2026,
        // around a sheet opening and closing over a chat).
        let rehostStarted = DebugProbes.off ? nil : CACurrentMediaTime()
        defer {
            if let rehostStarted, hostAll, let old = previousHostKey, let log = handle?.onTrace {
                var changed: [String] = []
                if old.textMetrics != key.textMetrics { changed.append("textMetrics") }
                if old.leadingGutter != key.leadingGutter || old.trailingGutter != key.trailingGutter { changed.append("gutters") }
                if old.themeVersion != key.themeVersion { changed.append("theme") }
                if old.font != key.font { changed.append("font") }
                if old.sessionListModel != key.sessionListModel { changed.append("sessionListModel") }
                if old.windowContext != key.windowContext { changed.append("windowContext") }
                log(String(format: "LOG: [LISTREHOST] all rows=%d %.1fms changed=%@", mounted.count,
                           (CACurrentMediaTime() - rehostStarted) * 1000, changed.joined(separator: ",") as NSString))
            }
        }
        #endif
        hostKey = key
        let hiddenInHost = isHiddenInHost
        var anyRowChanged = false
        // A row whose row or state changed is hosted again and measured in the next
        // pass; every row is hosted again when what they share changed.
        for (id, view) in mounted {
            guard let index = rowIndex[id] else { continue }
            let revision = revisionByID[id] ?? 0
            let state = content.rowStates[id] ?? 0
            let changed = revision != view.revision || state != view.state
            if changed {
                anyRowChanged = true
                view.revision = revision
                view.state = state
                view.measuredRevision = .max
            }
            if changed || hostAll {
                if hiddenInHost || view.superview == nil || !isRowNearVisibleScreen(index: index) {
                    view.needsRehost = true
                    view.measuredRevision = .max
                } else {
                    view.needsRehost = false
                    view.syncTraits(from: traitCollection)
                    view.setContent(rowView(content.rows[index]))
                    #if DEBUG
                    if frames.isRecording { perf.rehosts += 1 }
                    #endif
                }
            }
        }
        if !hiddenInHost, let header, let body = content.header {
            header.syncTraits(from: traitCollection)
            if new.headerKey != old.headerKey { header.measuredRevision = .max }
            if new.headerKey != old.headerKey || hostAll { header.setContent(headerView(body)) }
        }
        if new.topInset != old.topInset {
            viewport.clearanceMoving(now: CACurrentMediaTime())
            trace("clearance top \(Int(old.topInset))->\(Int(new.topInset))")
        }
        if new.bottomInset != old.bottomInset { bottomInsetChanged(from: old.bottomInset, to: new.bottomInset) }
        verticalScrollIndicatorInsets = UIEdgeInsets(top: content.topInset, left: 0, bottom: content.bottomInset, right: 0)
        // Nothing the list draws changed (the chat view ran again for something else, such as
        // its screen being shown or hidden on a tab switch): no layout pass, which placed and
        // laid out every mounted row again, 105-210 row passes a switch on Peter's Duo
        // (`listSkipsIdleUpdates`, 19 November 2026).
        #if DEBUG
        if HostLayoutTimer.activeLabel != nil {
            var changed: [String] = []
            if chatChanged { changed.append("chat") }
            if rowsChanged { changed.append("rows") }
            if hostAll { changed.append("shared") }
            if anyRowChanged { changed.append("rowRevision") }
            if new.headerKey != old.headerKey { changed.append("header") }
            if new.topInset != old.topInset { changed.append(String(format: "top %.0f->%.0f", old.topInset, new.topInset)) }
            if new.bottomInset != old.bottomInset {
                changed.append(String(format: "bottom %.0f->%.0f", old.bottomInset, new.bottomInset))
            }
            if new.rowStates != old.rowStates { changed.append("rowStates") }
            if pendingPlacement != nil { changed.append("placement") }
            ListWhy.note("update " + (changed.isEmpty ? "nothing" : changed.joined(separator: ",")))
        }
        #endif
        let idle = !chatChanged && !rowsChanged && !hostAll && !anyRowChanged
            && new.headerKey == old.headerKey && new.topInset == old.topInset
            && new.bottomInset == old.bottomInset && new.rowStates == old.rowStates
            && pendingPlacement == nil
        if idle, NativeChatPerformance.isEnabled(.listSkipsIdleUpdates) { return }
        if hiddenInHost {
            pendingHiddenSync = true
            stopGlide(reason: "hidden")
            return
        }
        applyPendingPlacement()
        setNeedsLayout()
    }

    /// A chat shorter than the screen rests just above the composer, and each message comes up
    /// from there (`shortChatsRestAtEnd`). Off, it starts under the bar and fills downward.
    private var restsAtEnd: Bool { NativeChatPerformance.isEnabled(.shortChatsRestAtEnd) }

    /// The chat's rows changed: how the viewport takes them, in a chat that rests at its end.
    private func rowsLanded(after old: [NativeChatRow]) {
        guard restsAtEnd, let first = content.rows.first else { return }
        if old.isEmpty {
            guard viewport.isFollowing else { return }
            if isStarting {
                trace("first messages rise")
                viewport.rise()
            } else {
                // A history that took longer to load than the entry was held for: at its end
                // all the same, not gliding through all of it.
                viewport.enter(now: CACurrentMediaTime())
            }
        } else if case .reading = viewport.intent, viewport.geometry?.fits == true,
                  first.id == old[0].id, content.rows.count >= old.count,
                  content.rows[old.count - 1].id == old[old.count - 1].id {
            // All of the chat is on screen and only its end changed (a jump to a message left
            // it reading): there is no place to keep, so what is new glides in.
            viewport.follow()
        }
    }

    /// The chat was started moments ago and these are its first messages.
    private var isStarting: Bool {
        NativeChatNewChat.isStarting(content.rows, hasOlder: content.hasOlder)
    }

    /// What a hosted row takes from the chat's SwiftUI environment: the chat's own values
    /// and the theme's tint and font. Not the whole environment: handed `EnvironmentValues`
    /// whole, a row also took the accessibility state SwiftUI keeps there as it was at the
    /// list's last update, and VoiceOver and the UI tests found nothing inside a row until
    /// the next one (9 November 2026). What the system keeps (appearance, text size, layout
    /// direction) reaches each row through UIKit's traits.
    /// `-perfOff clearanceDropDelay` (Debug) takes a drop at once, for an A/B.
    private var dropDelay: CFTimeInterval {
        #if DEBUG
        if PerfSwitch.isOff("clearanceDropDelay") { return 0 }
        #endif
        return Self.clearanceDropDelay
    }

    /// A rise in the bottom clearance is laid out at once; a drop once it has held for
    /// `clearanceDropDelay`, so a fold undone within moments moves nothing.
    private func bottomInsetChanged(from old: CGFloat, to new: CGFloat) {
        if new >= bottomInset || viewport.geometry == nil || dropDelay == 0 {
            pendingDrop?.cancel()
            pendingDrop = nil
            guard new != bottomInset else {
                trace("clearance bottom \(Int(old))->\(Int(new)): a drop undone, nothing moves")
                return
            }
            trace("clearance bottom \(Int(bottomInset))->\(Int(new))")
            bottomInset = new
            viewport.clearanceMoving(now: CACurrentMediaTime())
            return
        }
        guard pendingDrop == nil else { return }
        let drop = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDrop = nil
            let settled = self.content.bottomInset
            guard settled < self.bottomInset else { return }
            self.trace("clearance bottom \(Int(self.bottomInset))->\(Int(settled)) (held \(Int(Self.clearanceDropDelay * 1000)) ms)")
            self.bottomInset = settled
            self.viewport.clearanceMoving(now: CACurrentMediaTime())
            self.setNeedsLayout()
        }
        pendingDrop = drop
        DispatchQueue.main.asyncAfter(deadline: .now() + dropDelay, execute: drop)
    }

    private func hosted(_ view: some View) -> AnyView {
        let environment = content.environment
        return AnyView(view
            .environment(\.openURL, environment.openURL)
            .environment(\.ripulSessionListModel, environment.ripulSessionListModel)
            .environment(\.ripulWindowContext, environment.ripulWindowContext)
            .environment(\.ripulThemeVersion, environment.ripulThemeVersion)
            .font(environment.font)
            .tint(RipulTheme.accentOverride))
    }

    /// A row as hosted: at its ideal height at the top of its frame, reporting that
    /// height whenever it changes (a disclosure, an image loading, a tool group growing),
    /// so the list lays it out again. Read with `onGeometryChange`, not a GeometryReader:
    /// UIKit tells every row's hosting view it moved as the list scrolls, and SwiftUI then
    /// ran each visible row's reader and its preference again in every frame of a scroll,
    /// about an eighth of what redrawing the rows cost (iPhone 17 Pro Max, 15 November 2026).
    private func rowView(_ row: NativeChatRow) -> AnyView {
        let id = row.id
        return hosted(
            NativeChatListRowLayout {
                content.makeRow(row)
                    .padding(.leading, content.leadingGutter)
                    .padding(.trailing, content.trailingGutter)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak self] height in
                        MainActor.assumeIsolated { self?.rowReportedHeight(id, height) }
                    }
            }
        )
    }

    private func headerView(_ body: AnyView) -> AnyView {
        hosted(NativeChatListRowLayout {
            body
                .padding(.leading, content.leadingGutter)
                .padding(.trailing, content.trailingGutter)
        })
    }

    /// A mounted row's content changed height by itself.
    private func rowReportedHeight(_ id: String, _ height: CGFloat) {
        guard height.isFinite, let index = rowIndex[id], index < ledger.heights.count,
              let view = mounted[id], view.measuredWidth == rowWidth,
              view.measuredRevision == view.revision else { return }
        let rounded = max(0, height.rounded(.up))
        guard abs(ledger.heights[index] - rounded) > 0.5 else { return }
        #if DEBUG
        // A row drawn at a height other than the one it was measured at: the list
        // corrects it, and a following chat glides by the difference.
        Self.debugCorrections.append("\(id):\(Int(ledger.heights[index]))->\(Int(rounded))")
        if Self.debugCorrections.count > 200 { Self.debugCorrections.removeFirst() }
        // Counted in [LISTPERF] and [PERFMIN]: a Markdown row's first measure can come
        // before its block margins settle (11 November 2026).
        MainThreadSampler.count("ownedList.correction")
        if frames.isRecording { perf.corrections += 1 }
        // Each one, with its size: a table measured before it knows its width was 754 pt
        // that drew at 485 in the benchmark (11 November 2026). At most ten a second.
        let now = CACurrentMediaTime()
        if now - correctionLogWindow.start > 1 { correctionLogWindow = (now, 0) }
        if correctionLogWindow.count < 10, let log = handle?.onTrace {
            correctionLogWindow.count += 1
            log("LOG: [LISTCORR] \(ledger.descriptors[index].kind) \(Int(ledger.heights[index]))->\(Int(rounded)) moving=\(isMoving ? 1 : 0) id=\(id.suffix(24))")
        }
        #endif
        let key = ledger.key(for: ledger.descriptors[index])
        if rounded == 0 { ledger.setNoSlot([key]) } else { ledger.measure(rounded, for: key) }
        cleanVisibleRange = nil
        setNeedsLayout()
    }

    #if DEBUG
    /// Every height a row reported after being measured at another, newest last.
    static var debugCorrections: [String] = []
    #endif

    private func updateLedger(changedRowIDs: Set<String>? = nil) {
        if let changedRowIDs, updateLedgerInPlace(changedRowIDs) { return }
        var seen = Set<String>()
        let rows = content.rows.filter { seen.insert($0.id).inserted }
        if rows.count != content.rows.count { content.rows = rows }
        let tokens = revisions.revisions(for: rows.map { (id: $0.id, value: $0) }, dirtyIDs: changedRowIDs)
        rowIndex = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        revisionByID = Dictionary(uniqueKeysWithValues: zip(rows.map(\.id), tokens).map { ($0, $1) })
        ledger.update(zip(rows, tokens).map { NativeChatScrollSupport.makeWindowDescriptor(for: $0, revision: $1) })
        for id in Array(mounted.keys) where rowIndex[id] == nil { unmount(id) }
        // Fewer rows: the range stays inside them until the next layout sets it again.
        visibleRange = visibleRange.clamped(to: 0..<rows.count)
    }

    /// Rows changed where they are, or added at the end, as a working agent's updates
    /// are: only those rows get revisions, places and heights again
    /// (`NativeChatWindowModel.updateRows`), where the full path does every row's. False,
    /// leaving everything as it was, for anything else (a row moved, removed or inserted
    /// above the end, a row id twice): the full path then.
    private func updateLedgerInPlace(_ changed: Set<String>) -> Bool {
        #if DEBUG
        if PerfSwitch.isOff("partialLedger") { return false }
        #endif
        guard NativeChatPerformance.isEnabled(.incrementalRows) else { return false }
        let rows = content.rows
        let oldCount = rowIndex.count
        guard oldCount == ledger.descriptors.count, rows.count >= oldCount else { return false }
        var added: [NativeChatRow] = []
        var addedIDs = Set<String>()
        for index in oldCount..<rows.count {
            let id = rows[index].id
            guard rowIndex[id] == nil, changed.contains(id), addedIDs.insert(id).inserted else { return false }
            added.append(rows[index])
        }
        var inPlace: [(index: Int, row: NativeChatRow)] = []
        for id in changed {
            if let index = rowIndex[id] {
                guard index < rows.count, rows[index].id == id else { return false }
                inPlace.append((index, rows[index]))
            } else if !addedIDs.contains(id) {
                return false
            }
        }
        var changedDescriptors: [(index: Int, descriptor: NativeChatWindowModel.Descriptor)] = []
        for (index, row) in inPlace {
            let revision = revisions.revision(for: row.id, value: row)
            guard revision != revisionByID[row.id] else { continue }
            revisionByID[row.id] = revision
            changedDescriptors.append((index, NativeChatScrollSupport.makeWindowDescriptor(for: row, revision: revision)))
        }
        var addedDescriptors: [NativeChatWindowModel.Descriptor] = []
        for (offset, row) in added.enumerated() {
            let revision = revisions.revision(for: row.id, value: row)
            revisionByID[row.id] = revision
            rowIndex[row.id] = oldCount + offset
            addedDescriptors.append(NativeChatScrollSupport.makeWindowDescriptor(for: row, revision: revision))
        }
        ledger.updateRows(changed: changedDescriptors, appended: addedDescriptors)
        return true
    }

    private func resetForChat() {
        #if DEBUG
        if !DebugProbes.off { openBandChat = content.chatId }
        #endif
        stopGrowth()
        cancelDeferredParkedUnmount()
        clearScrollToTop(reason: "resetForChat")
        cancelPendingMotionChecks()
        for id in Array(mounted.keys) { unmount(id) }
        visibleRange = 0..<0
        cleanVisibleRange = nil
        lastPlacedState = nil
        deferredFarFrameIDs.removeAll()
        nearTopRequested = false
        if let pending = pendingPlacement, pending.chatId != content.chatId { pendingPlacement = nil }
        cachedGeometry = nil
        enter(reason: "resetForChat")
    }

    // MARK: Commands

    #if DEBUG
    /// Deterministic test hooks to simulate an active finger (`isTracking`) or UIKit coast
    /// (`isDecelerating`) without a physical touch event.
    var debugSimulatingTracking = false
    var debugSimulatingDecelerating = false
    #endif

    private var isUserTracking: Bool {
        #if DEBUG
        return isTracking || debugSimulatingTracking
        #else
        return isTracking
        #endif
    }

    private var isUserDecelerating: Bool {
        #if DEBUG
        return isDecelerating || debugSimulatingDecelerating
        #else
        return isDecelerating
        #endif
    }

    var isFollowingNow: Bool { viewport.isFollowing }

    /// Whether the reader is currently touching, dragging, coasting, or holding a scroll gesture.
    var isReaderScrollingNow: Bool { isUserTracking || isDragging || isUserDecelerating || holdsScroll }

    /// Whether this scroller already laid out and positioned `chatId`.
    func hasPositioned(chatId: String?) -> Bool {
        viewport.geometry != nil && content.chatId == chatId && !content.rows.isEmpty
    }

    /// Compact single-line viewport state for `[FOLLOWBTN]` PerfJournal diagnostics.
    var debugDiagnosticSummary: String {
        let intentName: String
        switch viewport.intent {
        case .entering: intentName = "entering"
        case .following: intentName = "following"
        case .reading: intentName = "reading"
        case .manual: intentName = "manual"
        }
        let end = viewport.geometry?.end ?? max(0, contentSize.height - bounds.height)
        let away = end - contentOffset.y
        var flags = ""
        if holdsScroll { flags += "h" }
        if glideLink != nil { flags += "g" }
        if isScrollingToTop { flags += "t" }
        if isUserTracking { flags += "T" }
        if isUserDecelerating { flags += "D" }
        let flagPart = flags.isEmpty ? "" : " flags=\(flags)"
        let chatSuffix = content.chatId.map { String($0.suffix(8)) } ?? "-"
        return "intent=\(intentName) away=\(Int(away.rounded())) off=\(Int(contentOffset.y.rounded())) end=\(Int(end.rounded())) rows=\(content.rows.count) chat=\(chatSuffix)\(flagPart)"
    }

    func enter(reason: String = "enter") {
        stopGlide(reason: reason)
        clearScrollToTop(reason: reason)
        cancelPendingMotionChecks()
        let now = CACurrentMediaTime()
        if restsAtEnd, isStarting {
            viewport.enter(now: now, seconds: NativeChatNewChat.entryHold)
        } else {
            viewport.enter(now: now)
        }
        enteredAt = now
        handle?.followingChanged(true, reason: reason)
        trace("enter chat=\(content.chatId ?? "-") rows=\(content.rows.count)")
        setNeedsLayout()
    }

    func scrollToBottom(animated: Bool, reason: String = "scrollToBottom") {
        pendingPlacement = nil
        clearScrollToTop(reason: reason)
        cancelPendingMotionChecks()
        // If coasting with no finger down, halt deceleration so the follow glide starts immediately.
        if !isUserTracking && isUserDecelerating {
            isWritingOffset = true
            setContentOffset(contentOffset, animated: false)
            isWritingOffset = false
        }
        viewport.follow(instantly: !animated)
        handle?.followingChanged(true, reason: reason)
        setNeedsLayout()
        if animated { startGlideIfNeeded() }
    }

    func place(_ placement: Placement, chatId: String?) {
        pendingPlacement = (placement, chatId, CACurrentMediaTime())
        applyPendingPlacement()
    }

    /// Places the pending row once it is among the rows of the chat it was asked for.
    private func applyPendingPlacement() {
        guard let pending = pendingPlacement else { return }
        guard CACurrentMediaTime() - pending.asked < Self.placementPatience else {
            pendingPlacement = nil
            return
        }
        if isHiddenInHost {
            pendingHiddenSync = true
            return
        }
        guard bounds.height > 0 else { return }
        guard pending.chatId == nil || pending.chatId == content.chatId,
              let index = rowIndex[pending.placement.rowID] else { return }
        pendingPlacement = nil
        stopGlide(reason: "place")
        switch pending.placement {
        case .show(let id):
            let height = index < ledger.heights.count ? ledger.heights[index] : 0
            let room = bounds.height - content.topInset - content.bottomInset
            let screenOffset = content.topInset + max(Self.edgePadding, (room - height) / 2)
            viewport.read(rowID: id, screenOffset: screenOffset)
        case .hold(let id, let screenOffset):
            viewport.read(rowID: id, screenOffset: screenOffset)
        }
        handle?.followingChanged(false, reason: "place")
        trace("place \(pending.placement)")
        if !isLayingOut { setNeedsLayout() }
    }

    func position() -> (rowID: String?, screenOffset: CGFloat, following: Bool)? {
        guard let geometry = viewport.geometry else { return nil }
        if viewport.isFollowing { return (nil, 0, true) }
        let line = contentOffset.y + content.topInset
        var chosen: (id: String, top: CGFloat)?
        for (at, id) in geometry.order.enumerated() {
            let top = geometry.topList[at]
            if top > line {
                if chosen == nil { chosen = (id, top) }
                break
            }
            chosen = (id, top)
        }
        guard let chosen else { return nil }
        return (chosen.id, chosen.top - contentOffset.y, false)
    }

    // MARK: Layout

    /// The size and offset of the last layout, for `[PERFMIN]`'s count of what moved.
    private var lastLayoutSize: CGSize = .zero
    private var lastLayoutOffset: CGFloat = .nan

    override func layoutSubviews() {
        super.layoutSubviews()
        applyEdgeEffects()
        guard !isLayingOut else { return }
        if isHiddenInHost {
            pendingHiddenSync = true
            stopGlide(reason: "hidden")
            return
        }
        isLayingOut = true
        defer { isLayingOut = false }
        if pendingPlacement != nil, bounds.height > 0 {
            applyPendingPlacement()
        }
        // What brought the layout: the offset moved (a finger, a coast, the glide), the
        // size changed, or neither (rows changed, growth at rest).
        if !DebugProbes.off {
            MainThreadSampler.count(contentOffset.y != lastLayoutOffset ? "ownedList.layout.offset"
                                    : bounds.size != lastLayoutSize ? "ownedList.layout.size" : "ownedList.layout.other")
            #if DEBUG
            ListWhy.note(contentOffset.y != lastLayoutOffset ? "layout offset"
                         : bounds.size != lastLayoutSize
                            ? String(format: "layout size %.0fx%.0f->%.0fx%.0f", lastLayoutSize.width, lastLayoutSize.height,
                                     bounds.width, bounds.height)
                            : "layout other")
            #endif
            lastLayoutOffset = contentOffset.y
            lastLayoutSize = bounds.size
        }
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        if started != nil { passCounts = PassCounts() }
        defer {
            if let started {
                let ms = (CACurrentMediaTime() - started) * 1000
                if frames.isRecording {
                    perf.layouts += 1
                    perf.layoutMs += ms
                    perf.maxLayoutMs = max(perf.maxLayoutMs, ms)
                }
                logSlowLayout(ms)
            }
        }
        #endif
        // Measuring a newly mounted row can change its height and so what is on screen:
        // lay out again, before anything is drawn, until nothing changes. Never inside
        // someone else's animation: the follow glide is the only thing that animates.
        overscanMountBudget = !overscanBudgeted ? .max
            : isMoving || opensAtTail ? mountsWhileMoving : Self.overscanMountsAtRest
        // The passes stop once one changes nothing, and the rows are placed once, after
        // them, by the last pass's geometry: where placing them in every pass left them.
        // Before 11 November 2026 the loop was `for _ in 0..<6 where layoutPass() {}`,
        // and a `where` filters iterations without ending the loop: every layout, each
        // frame of a scroll included, ran six passes, and each placed every mounted row
        // (up to 200). Moving a row costs its SwiftUI host about 60 µs: on an iPhone 17
        // Pro Max a page of older rows landing moved 250-380 rows, 13-24 ms of a 25-68 ms
        // layout.
        guard NativeChatPerformance.isEnabled(.nearPlacement) else {
            UIView.performWithoutAnimation {
                for _ in 0..<6 { _ = layoutPass(placing: true) }
            }
            growIfIdle()
            return
        }
        UIView.performWithoutAnimation {
            var last: NativeChatViewport.Geometry?
            for _ in 0..<6 {
                guard let pass = layoutPass(placing: false) else { break }
                last = pass.geometry
                if !pass.changed { break }
            }
            guard let last else { return }
            #if DEBUG
            let placeStarted = DebugProbes.off ? nil : CACurrentMediaTime()
            defer {
                if let placeStarted { passCounts.placeMs += (CACurrentMediaTime() - placeStarted) * 1000 }
            }
            #endif
            place(width: rowWidth, geometry: last,
                  nearOnly: !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning)
        }
        growIfIdle()
        #if DEBUG
        noteOpenBand()
        #endif
    }

    /// While a chat opens (from the tap through its slide in), only the rows on the screen
    /// are mounted, none of the overscan's (`openTailBand`): the rest come one a frame once
    /// it rests (`growStep`). A 44-row chat's open was a 244 ms stall on Peter's Duo, 198 ms
    /// of it the commit (19 November 2026).
    private var opensAtTail: Bool {
        NativeChatPerformance.isEnabled(.openTailBand) && (ChatSlideProbe.isHolding || RipulChatLayerState.openingChat)
    }

    #if DEBUG
    /// The chat whose first rows' layout `[OPENBAND]` is still to report.
    private var openBandChat: String?

    /// `[OPENBAND]`: what a chat's first layout with rows mounted, so an A/B of
    /// `openTailBand` can tell which opens took it.
    private func noteOpenBand() {
        guard let chat = openBandChat, chat == content.chatId, !content.rows.isEmpty else { return }
        openBandChat = nil
        PerfJournal.appendMeasurement("[OPENBAND] \(NativeChatPerformance.isEnabled(.openTailBand) ? "on" : "off"): mounted \(mounted.count) of \(content.rows.count), visible \(visibleRange.lowerBound)..\(visibleRange.upperBound), opening=\(ChatSlideProbe.isHolding || RipulChatLayerState.openingChat)")
    }
    #endif

    /// The rows' width at the current size, on whole pixels.
    private var rowWidth: CGFloat {
        let scale = max(1, traitCollection.displayScale)
        return (max(0, bounds.width) * scale).rounded(.down) / scale
    }

    private var topClearance: CGFloat {
        Self.edgePadding + (content.topInset > 0 ? content.topInset + Self.rowSpacing : 0)
    }

    private var bottomClearance: CGFloat {
        let composer = bottomInset > 0 ? Self.rowSpacing + max(0, bottomInset - Self.composerGapTrim) : 0
        return composer + Self.rowSpacing + 1 + Self.edgePadding
    }

    /// The top of the first row: below the bar's clearance and the banner.
    private var rowsOrigin: CGFloat {
        topClearance + (header != nil ? headerHeight + Self.rowSpacing : 0)
    }

    /// The committed layout: every row's top from the ledger. Kept until the ledger,
    /// the clearances or the size change, so a scroll does not build it again.
    ///
    /// The load-more banner is not one of its rows: it sits at the top of the content
    /// whatever lands below it (`place`). As the geometry's first row it was the row the
    /// viewport held still whenever the reader was at the top, the first on screen there,
    /// so a page of older rows landed below it, on screen, and the rows being read went
    /// down out of sight. On Peter's Duo (12 November 2026) a fling to the top had 49 older
    /// rows land in view: 7 built and measured and 40 taken out of the window in a 21.5 ms
    /// layout, and with the offset still at the top the next page was asked for 1.5 s
    /// later, and landed the same way. Now the first row is held still and a page lands
    /// above the screen, built while moving two a layout and at rest one a frame.
    private func geometry() -> NativeChatViewport.Geometry {
        let origin = rowsOrigin
        let key = GeometryKey(generation: ledger.generation, rows: content.rows.count, origin: origin,
                              headerTop: header != nil ? topClearance : nil,
                              bottom: bottomClearance, viewport: bounds.height, restsAtEnd: restsAtEnd)
        if let cachedGeometry, cachedGeometry.key == key { return cachedGeometry.value }
        let count = min(content.rows.count, ledger.prefix.count)
        let ids: (order: [String], index: [String: Int])
        if let rows = geometryRows, rows.structure == ledger.structureGeneration, rows.count == count {
            ids = (rows.order, rows.index)
        } else {
            var order: [String] = [], index: [String: Int] = [:]
            order.reserveCapacity(count)
            index.reserveCapacity(count)
            for row in content.rows.prefix(count) {
                index[row.id] = order.count
                order.append(row.id)
            }
            geometryRows = (ledger.structureGeneration, count, order, index)
            ids = (order, index)
        }
        var tops: [CGFloat] = []
        tops.reserveCapacity(count)
        for index in 0..<count { tops.append(origin + ledger.prefix[index]) }
        var g = NativeChatViewport.Geometry(order: ids.order, index: ids.index, tops: tops)
        g.contentHeight = content.rows.isEmpty ? (header != nil ? origin - Self.rowSpacing : topClearance)
                                               : origin + ledger.totalHeight
        g.viewportHeight = bounds.height
        g.topInset = 0
        g.bottomInset = bottomClearance
        if key.restsAtEnd { g.restAtEnd() }
        cachedGeometry = (key, g)
        return g
    }

    /// One pass: `changed` when a height changed and the pass must run again, with the
    /// geometry the pass laid the chat out by. Nil with no size to lay out in.
    private func layoutPass(placing: Bool) -> (changed: Bool, geometry: NativeChatViewport.Geometry)? {
        let width = rowWidth
        guard width > 0, bounds.height > 0 else { return nil }
        let scale = max(1, traitCollection.displayScale)
        let key: NativeChatWindowModel.LayoutKey
        if let cached = cachedLayoutKey,
           cached.width == width,
           cached.scale == scale,
           cached.leadingGutter == content.leadingGutter,
           cached.trailingGutter == content.trailingGutter,
           cached.textMetrics == content.textMetrics {
            key = cached.key
        } else {
            let created = NativeChatWindowModel.LayoutKey(
                width: width, scale: scale,
                textMetrics: "\(content.textMetrics)|gutters:\(content.leadingGutter),\(content.trailingGutter)")
            cachedLayoutKey = (width, scale, content.textMetrics, content.leadingGutter, content.trailingGutter, created)
            key = created
        }
        if ledger.layout != key {
            cleanVisibleRange = nil
            ledger.changeLayoutPreservingEstimates(key)
            lastPlacedState = nil
            for view in mounted.values { view.measuredRevision = .max }
            header?.measuredRevision = .max
            #if DEBUG
            if !DebugProbes.off { passCounts.keyChanged = true }
            #endif
        }
        #if DEBUG
        if !DebugProbes.off { passCounts.passes += 1 }
        var partStarted = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        var changed = measureHeader(width: width)
        #if DEBUG
        if let partStarted { passCounts.headerMs += (CACurrentMediaTime() - partStarted) * 1000 }
        if !DebugProbes.off { partStarted = CACurrentMediaTime() }
        #endif
        let g = geometry()
        #if DEBUG
        if let partStarted { passCounts.geometryMs += (CACurrentMediaTime() - partStarted) * 1000 }
        #endif
        let live = contentOffset.y
        #if DEBUG
        if !DebugProbes.off { partStarted = CACurrentMediaTime() }
        #endif
        let target = viewport.commit(g, liveOffset: live, now: CACurrentMediaTime(),
                                     pixel: 1 / max(1, traitCollection.displayScale))
        #if DEBUG
        if let partStarted { passCounts.commitMs += (CACurrentMediaTime() - partStarted) * 1000 }
        #endif
        if abs(target - live) > 0.5 { trace("commit \(viewport.intent) \(Int(live))->\(Int(target)) end=\(Int(g.end))") }
        let size = CGSize(width: bounds.width, height: g.contentHeight + g.bottomInset)
        // The size and the offset change together, as ours: UIKit clamping the offset
        // to a new size is not a finger.
        isWritingOffset = true
        if contentSize != size { contentSize = size }
        // The room above a short chat's first row, so that UIKit rests it there after a pull.
        if contentInset.top != g.topInset { contentInset.top = g.topInset }
        isWritingOffset = false
        writeOffset(target)
        changed = mountAndMeasure(width: width) || changed
        if placing {
            #if DEBUG
            if !DebugProbes.off { partStarted = CACurrentMediaTime() }
            #endif
            place(width: width, geometry: g, nearOnly: false)
            #if DEBUG
            if let partStarted { passCounts.placeMs += (CACurrentMediaTime() - partStarted) * 1000 }
            #endif
        }
        let effectiveFollowing = viewport.isFollowing || g.end <= g.start + 0.5
        handle?.followingChanged(effectiveFollowing, reason: "layout")
        startGlideIfNeeded()
        checkNearTop()
        return (changed, g)
    }

    private func measureHeader(width: CGFloat) -> Bool {
        guard let body = content.header else {
            guard let header else { return false }
            header.removeFromSuperview()
            self.header = nil
            headerHeight = 0
            return true
        }
        let view: NativeChatListRowMarkerView
        if let header {
            view = header
        } else {
            view = NativeChatListRowMarkerView(rowId: Self.headerID, content: headerView(body))
            insertSubview(view, at: 0)
            header = view
        }
        guard view.measuredWidth != width || view.measuredRevision == .max else { return false }
        view.revision = 0
        let height = view.measure(width: width)
        defer { headerHeight = height }
        return height != headerHeight
    }

    /// Mounts the rows within a screen of the visible area and measures what is new or
    /// changed. True when a row's height in the ledger changed. Rows already mounted stay
    /// (`trimMounted`), and at rest more are mounted nearest first (`growStep`), so a fling
    /// over them builds nothing: on Peter's Duo (9 November 2026) one scroll through a
    /// 77-row chat mounted 83 rows and dropped 82, 234 ms of measuring, worst frame 72 ms.
    private func rowIndexRange(low: CGFloat, high: CGFloat) -> Range<Int> {
        let rows = content.rows
        guard !rows.isEmpty, ledger.prefix.count >= rows.count, ledger.heights.count >= rows.count else {
            return 0..<0
        }
        let origin = rowsOrigin
        // The first row whose bottom is below `low`.
        var lo = 0
        var hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if origin + ledger.prefix[mid] + ledger.heights[mid] < low { lo = mid + 1 } else { hi = mid }
        }
        var index = lo
        while index < rows.count, origin + ledger.prefix[index] <= high {
            index += 1
        }
        return lo..<max(lo, index)
    }

    private func mountAndMeasure(width: CGFloat) -> Bool {
        let rows = content.rows
        guard !rows.isEmpty, ledger.heights.count == rows.count else {
            for id in Array(mounted.keys) { unmount(id) }
            visibleRange = 0..<0
            return false
        }
        let overscan = bounds.height
        let low = contentOffset.y - overscan
        let high = contentOffset.y + bounds.height + overscan
        let origin = rowsOrigin
        let range = rowIndexRange(low: low, high: high)
        if range == cleanVisibleRange, mounted.count <= Self.mountedHardCap {
            visibleRange = range
            return false
        }
        var wanted = Array(range)
        visibleRange = range
        trimMounted(keeping: visibleRange)
        // Rows on the screen first, then the overscan's nearest ones up to the budget
        // (`overscanMountsWhileMoving`, `overscanMountsAtRest`); growth mounts the rest.
        // When mounted rows are re-measuring for a new width (a turn or fold), only the
        // screen's own rows measure synchronously inside the transition frame and offscreen
        // overscan rows re-measure at most `overscanMountsAtRest` per layout, `growStep`
        // catching the rest up once idle.
        let screenTop = contentOffset.y, screenBottom = contentOffset.y + bounds.height
        let resizingMountedRows = wanted.contains { idx in
            guard let view = mounted[rows[idx].id] else { return false }
            return view.needsRehost || (view.measuredWidth > 0 && view.measuredWidth != width)
        }
        if overscanMountBudget != .max || resizingMountedRows {
            func distance(_ index: Int) -> CGFloat {
                let top = origin + ledger.prefix[index], bottom = top + ledger.heights[index]
                if bottom < screenTop - 32 { return (screenTop - 32) - bottom }
                if top > screenBottom + 32 { return top - (screenBottom + 32) }
                return 0
            }
            var onScreen: [Int] = [], beyond: [(index: Int, distance: CGFloat)] = []
            for index in wanted {
                let d = distance(index)
                if d == 0 { onScreen.append(index) } else { beyond.append((index, d)) }
            }
            beyond.sort { $0.distance < $1.distance }
            wanted = onScreen
            var resizeBudget = resizingMountedRows ? Self.overscanMountsAtRest : .max
            for candidate in beyond {
                if let existing = mounted[rows[candidate.index].id] {
                    if !existing.needsRehost && existing.measuredWidth == width && existing.measuredRevision == existing.revision {
                        wanted.append(candidate.index)
                    } else if resizeBudget > 0 {
                        resizeBudget -= 1
                        wanted.append(candidate.index)
                    }
                } else if overscanMountBudget > 0 {
                    overscanMountBudget -= 1
                    wanted.append(candidate.index)
                }
            }
        }
        var batch: [(NativeChatWindowModel.HeightKey, CGFloat)] = []
        var empty: [NativeChatWindowModel.HeightKey] = []
        var changed = false
        for index in wanted {
            let row = rows[index]
            let view = mounted[row.id] ?? mount(row)
            flushRehostIfNeeded(id: row.id, view: view)
            guard view.measuredRevision != view.revision || view.measuredWidth != width else { continue }
            let height: CGFloat
            if let fixed = Self.fixedRowHeight(for: row, rowState: content.rowStates[row.id] ?? 0) {
                view.setMeasuredHeight(width: width)
                height = fixed
            } else {
                #if DEBUG
                let measureStarted = DebugProbes.off ? nil : CACurrentMediaTime()
                #endif
                height = view.measure(width: width)
                #if DEBUG
                if let measureStarted {
                    let ms = (CACurrentMediaTime() - measureStarted) * 1000
                    passCounts.measures += 1
                    passCounts.measureMs += ms
                    if ms > passCounts.maxMeasureMs {
                        passCounts.maxMeasureMs = ms
                        // The row's kind, its height, whether it was ever placed, and the end of its id.
                        passCounts.slowest = "\(ledger.descriptors[index].kind):h\(Int(height)):\(view.isPlaced ? "again" : "new"):\(row.id.suffix(24))"
                    }
                    if frames.isRecording {
                        perf.measures += 1
                        perf.measureMs += ms
                        perf.maxMeasureMs = max(perf.maxMeasureMs, ms)
                    }
                }
                #endif
            }
            let key = ledger.key(for: ledger.descriptors[index])
            if height == 0 { empty.append(key) } else { batch.append((key, height)) }
            if abs(ledger.heights[index] - height) > 0.25 || (height > 0) != ledger.hasSlot(at: index) { changed = true }
        }
        if !batch.isEmpty { ledger.measure(batch) }
        if !empty.isEmpty { ledger.setNoSlot(empty) }
        if !changed, overscanMountBudget > 0, !resizingMountedRows, mounted.count <= Self.mountedHardCap {
            cleanVisibleRange = range
        } else {
            cleanVisibleRange = nil
        }
        return changed
    }

    private func mount(_ row: NativeChatRow) -> NativeChatListRowMarkerView {
        #if DEBUG
        if frames.isRecording { perf.mounts += 1 }
        let mountStarted = DebugProbes.off ? nil : CACurrentMediaTime()
        defer {
            if let mountStarted {
                passCounts.mounts += 1
                passCounts.mountMs += (CACurrentMediaTime() - mountStarted) * 1000
            }
        }
        #endif
        cleanVisibleRange = nil
        let view = NativeChatListRowMarkerView(rowId: row.id, content: rowView(row))
        view.syncTraits(from: traitCollection)
        view.revision = revisionByID[row.id] ?? 0
        view.state = content.rowStates[row.id] ?? 0
        mounted[row.id] = view
        deferredFarFrameIDs.insert(row.id)
        return view
    }

    private func unmount(_ id: String) {
        cleanVisibleRange = nil
        deferredFarFrameIDs.remove(id)
        #if DEBUG
        let unmountStarted = DebugProbes.off ? nil : CACurrentMediaTime()
        var view = mounted.removeValue(forKey: id)
        guard let removed = view else { return }
        detachFromTree(removed, id: id)
        // Freed here, inside the timing, when nothing else holds it.
        view = nil
        if let unmountStarted {
            passCounts.unmounts += 1
            passCounts.unmountMs += (CACurrentMediaTime() - unmountStarted) * 1000
        }
        if frames.isRecording { perf.unmounts += 1 }
        #else
        if let removed = mounted.removeValue(forKey: id) {
            detachFromTree(removed, id: id)
        }
        #endif
    }

    /// A finger, a coast or a glide moves the chat.
    private var isMoving: Bool { isUserTracking || isDragging || isUserDecelerating || glideLink != nil }

    /// A touch landing while the chat coasts is the list's, which it stops, as on the
    /// system's own lists: a message is not tapped by the touch that stops the chat. Found
    /// among the messages, the touch had SwiftUI test every row under the finger first,
    /// 13-20 ms in a frame the chat was still moving in (iPhone 17 Pro Max, 14 November
    /// 2026). A new drag from it scrolls as before: the pan is the list's own.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isDecelerating, self.point(inside: point, with: event),
           NativeChatPerformance.isEnabled(.coastTouchStops) {
            return self
        }
        return super.hitTest(point, with: event)
    }

    /// `overscanMountsWhileMoving`, or what `ripul://perf?list.overscanMoving=<n>` set (Debug).
    private var mountsWhileMoving: Int {
        #if DEBUG
        if let asked = NativeChatPerformance.debugOverscanMountsWhileMoving { return max(0, asked) }
        #endif
        return Self.overscanMountsWhileMoving
    }

    /// `-perfOff overscanBudget` (Debug): every wanted row mounted in the frame it is
    /// wanted, moving or not, as before 11 November 2026. For an A/B.
    private var overscanBudgeted: Bool {
        #if DEBUG
        return !PerfSwitch.isOff("overscanBudget")
        #else
        return true
        #endif
    }

    /// `-perfOff listGrowth` (Debug): rows within a screen only, dropped beyond it, and
    /// nothing grown at rest, as before 9 November 2026. For an A/B.
    private var keepsRows: Bool {
        #if DEBUG
        return !PerfSwitch.isOff("listGrowth")
        #else
        return true
        #endif
    }

    /// Past `mountedHardCap` mounted rows, the farthest from the screen go:
    /// `trimPerLayout` a layout (`gentleTrim`), or else down to `mountedCap` at once,
    /// what the old steady band kept in a quiet chat. Freeing a row's hosting controller
    /// takes milliseconds, and about 40 freed in one frame showed as a 65 ms stall on an
    /// iPhone 17 Pro Max (11 November 2026).
    private func trimMounted(keeping range: Range<Int>) {
        guard keepsRows else {
            for id in Array(mounted.keys) where !(rowIndex[id].map(range.contains) ?? false) { unmount(id) }
            return
        }
        guard mounted.count > Self.mountedHardCap else { return }
        let count = NativeChatPerformance.isEnabled(.gentleTrim) ? Self.trimPerLayout : mounted.count - Self.mountedCap
        let center = (range.lowerBound + range.upperBound) / 2
        let far = mounted.keys
            .compactMap { id -> (id: String, distance: Int)? in
                guard let index = rowIndex[id], !range.contains(index) else { return nil }
                return (id, abs(index - center))
            }
            .sorted { $0.distance > $1.distance }
        for row in far.prefix(count) { unmount(row.id) }
    }

    // MARK: Growing at rest

    /// At rest, one more row a frame is mounted and measured, nearest the screen first
    /// and above it before below (a reader at the end reads up), until `mountedCap`. A
    /// touch, a coast or a glide stops it; the next rest starts it again.
    #if DEBUG
    /// `[GROWSTOP]`: why growth at rest last stopped or didn't start, written when the reason
    /// changes and rows are left unmounted, so a chat whose band stalls names its guard (Peter's
    /// Duo, 19 November 2026: 104 rows, 50 mounted, at rest).
    private var lastGrowStop = ""
    private func noteGrowStop(_ reason: @autoclosure () -> String) {
        guard !DebugProbes.off else { return }
        let reason = reason()
        let unmounted = content.rows.count - mounted.count
        guard reason != lastGrowStop, unmounted > 0 else { return }
        lastGrowStop = reason
        PerfJournal.append("[GROWSTOP] \(reason) mounted=\(mounted.count) rows=\(content.rows.count) "
                           + "moveHold=\(moveHoldMargin.map { String(Int($0)) } ?? "nil")")
    }
    private var growStopReason: String {
        if !keepsRows { return "keepsRows" }
        if growthLink != nil { return "growing" }
        if !content.environment.screenIsShown { return "notShown" }
        guard let window else { return "noWindow" }
        if bounds.width <= 0 || bounds.height <= 0 { return "noSize" }
        if !convert(bounds, to: window).intersects(window.bounds) { return "offWindow" }
        if isTracking { return "tracking" }
        if isDecelerating { return "decelerating" }
        if glideLink != nil { return "gliding" }
        if rowWidth <= 0 { return "noWidth" }
        return "ok"
    }
    #endif

    private func growIfIdle() {
        guard !isParkedHidden, keepsRows, growthLink == nil, content.environment.screenIsShown,
              let window, bounds.width > 0, bounds.height > 0,
              convert(bounds, to: window).intersects(window.bounds),
              !isTracking, !isDecelerating, glideLink == nil, rowWidth > 0 else {
            #if DEBUG
            noteGrowStop(growStopReason)
            #endif
            return
        }
        guard nextRowToGrow(width: rowWidth) != nil || (hasRetirableHiddenRows && retirementIsDue) else {
            #if DEBUG
            noteGrowStop(mounted.count >= Self.mountedCap ? "cap" : "reach")
            #endif
            scheduleRetirementIfNeeded()
            return
        }
        #if DEBUG
        lastGrowStop = ""
        #endif
        // Not while the chat slides in, or anything is scrolled: a row takes milliseconds to
        // build, one a frame through the chat's slide in (Peter, 9 November 2026: "when we
        // enter a chat sometimes the slide in stutters"). The building carries on after.
        if ChatSlideProbe.isHolding {
            ChatSlideProbe.afterSlide(growKey) { [weak self] in self?.growIfIdle() }
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(growStep(_:)))
        // Room to spare in each frame: a row can take several milliseconds to build.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        growthLink = link
    }

    private func stopGrowth() {
        growthLink?.invalidate()
        growthLink = nil
    }

    @objc private func growStep(_ link: CADisplayLink) {
        let width = rowWidth
        guard !isParkedHidden, let window, content.environment.screenIsShown,
              bounds.width > 0, bounds.height > 0,
              convert(bounds, to: window).intersects(window.bounds),
              !isTracking, !isDecelerating, glideLink == nil, width > 0,
              !ChatSlideProbe.isHolding else {
            stopGrowth()
            // A slide or scroll began: carry on once it rests.
            if ChatSlideProbe.isHolding { growIfIdle() }
            return
        }
        let retired = retirementIsDue ? retireHiddenRows(limit: Self.retiredPerFrame) : 0
        if retired > 0 { MainThreadSampler.count("ownedList.grow.retire") }
        guard let index = nextRowToGrow(width: width) else {
            if retired == 0 {
                stopGrowth()
                scheduleRetirementIfNeeded()
            }
            return
        }
        let stepStarted = CACurrentMediaTime()
        let row = content.rows[index]
        let wasMounted = mounted[row.id] != nil
        let view = mounted[row.id] ?? mount(row)
        let rehosts = view.needsRehost
        let measures = view.measuredRevision != view.revision || view.measuredWidth != width
        MainThreadSampler.count(!wasMounted ? "ownedList.grow.mount" : rehosts ? "ownedList.grow.rehost"
                                : measures ? "ownedList.grow.measure" : "ownedList.grow.draw")
        flushRehostIfNeeded(id: row.id, view: view)
        if measures {
            let height: CGFloat
            if let fixed = Self.fixedRowHeight(for: row, rowState: content.rowStates[row.id] ?? 0) {
                view.setMeasuredHeight(width: width)
                height = fixed
            } else {
                height = view.measure(width: width)
            }
            let key = ledger.key(for: ledger.descriptors[index])
            if height == 0 { ledger.setNoSlot([key]) } else { ledger.measure(height, for: key) }
        }
        // Split heavy mount+measure work from the attach+draw layout across frames so
        // pre-building a tall row does not stack MDMEASURE + MDLAYOUT into one frame.
        if (!wasMounted || rehosts || measures) && (CACurrentMediaTime() - stepStarted) >= 0.004 {
            setNeedsLayout()
            return
        }
        // Drawn ahead: a far row the list keeps out of sight goes in the window, shown, for
        // a frame (`updateFarRowVisibility` holds it until drawn), so its first drawing
        // happens here, at rest, and a fling only has to show it.
        if drawsFarRowsAhead, !view.hasBeenDrawn {
            attachNear(view, id: row.id)
        }
        // Placed, and the offset rebased for any change of height, before it is drawn.
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Far rows hidden while the list moved that leave the window at rest, at most this
    /// many a frame of growth (about 0.4 ms each on a simulator).
    static let retiredPerFrame = 4
    /// How long the list rests before hidden rows leave the window: a pause between flicks
    /// keeps them, so the next flick still only shows them.
    static let retireAfterRest: CFTimeInterval = 0.5
    /// When a finger, a coast or a glide last moved the list.
    private var lastMovedAt: CFTimeInterval = 0
    private var retirementKick: DispatchWorkItem?

    private var retirementIsDue: Bool {
        #if DEBUG
        if Self.debugHoldsHiddenRows { return false }
        #endif
        return CACurrentMediaTime() - lastMovedAt >= Self.retireAfterRest
    }

    #if DEBUG
    /// Tests: far rows hide in place at rest, as while moving, and stay hidden, so a fold
    /// or a theme change can be tried on them (`RailGutterTests`).
    static var debugHoldsHiddenRows = false
    #endif

    /// With `NativeChatPerformance.holdPassedRows`, up to this many hidden rows stay in the
    /// window, the nearest the screen; past it the farthest leave, a few a frame at rest and
    /// while the list moves (`evictHeldRowsWhileMoving`).
    /// Tall/multi-table rows MUST NOT be detached mid-scroll while within this cap: re-attaching
    /// a multi-table row on scroll-back spiked `chat.worstFrameMs` to 73.5 ms on iPhone 12 (B1).
    /// Off-tab and background memory is reclaimed by `parkWhileHidden` and `trimForMemoryPressure`.
    static var heldRowsCap: Int {
        #if DEBUG
        if let cap = NativeChatPerformance.debugHeldRowsCap { return cap }
        #endif
        return NativeChatHeldRowPolicy.heldRowsCap
    }
    /// While the list moves, hidden rows may run this far past the cap before the farthest
    /// leave, at most `evictedPerPass` a layout and for no more than `evictionBudget` of it:
    /// one long sweep then holds no more than the cap (Codex and Antigravity, 16 November
    /// 2026: the stall of 12 November came with 165-204 rows hidden in one sweep).
    static let heldRowsSlack = NativeChatHeldRowPolicy.heldRowsSlack
    static let evictedPerPass = 2
    static let evictionBudget: CFTimeInterval = 0.001

    private func evictHeldRowsWhileMoving() {
        let cap = Self.heldRowsCap
        guard holdsPassedRows, isMoving,
              NativeChatHeldRowPolicy.excessCount(
                  hiddenCount: hiddenInTreeIDs.count, cap: cap, slack: Self.heldRowsSlack
              ) > 0 else { return }
        let (low, high) = farBand
        var hidden = hiddenInTreeIDs.compactMap { id -> NativeChatListRowMarkerView? in
            guard let view = mounted[id], Self.isRetirable(view, in: self, low: low, high: high) else { return nil }
            return view
        }
        guard NativeChatHeldRowPolicy.excessCount(
            hiddenCount: hidden.count, cap: cap, slack: Self.heldRowsSlack
        ) > 0 else { return }
        let middle = contentOffset.y + bounds.height / 2
        hidden.sort { abs($0.frame.midY - middle) > abs($1.frame.midY - middle) }
        let started = CACurrentMediaTime()
        var evicted = 0
        for view in hidden {
            guard evicted < Self.evictedPerPass, hidden.count - evicted > cap else { break }
            detachFromTree(view, id: view.rowId)
            evicted += 1
            if CACurrentMediaTime() - started > Self.evictionBudget { break }
        }
        #if DEBUG
        if frames.isRecording { perf.evictions += evicted }
        #endif
    }

    /// Far rows are hidden where they are at rest too, and kept (`heldRowsCap`).
    private var holdsPassedRows: Bool { NativeChatPerformance.isEnabled(.holdPassedRows) }

    /// The hidden far rows that may leave the window at rest: all of them, or with
    /// `holdsPassedRows` only those past `heldRowsCap`, the farthest from the screen first.
    private func retirableHiddenRows() -> [NativeChatListRowMarkerView] {
        guard !hiddenInTreeIDs.isEmpty else { return [] }
        let (low, high) = farBand
        let hidden = hiddenInTreeIDs.compactMap { id -> NativeChatListRowMarkerView? in
            guard let view = mounted[id], Self.isRetirable(view, in: self, low: low, high: high) else { return nil }
            return view
        }
        guard holdsPassedRows else { return hidden }
        let excess = NativeChatHeldRowPolicy.excessCount(hiddenCount: hidden.count, cap: Self.heldRowsCap)
        guard excess > 0 else { return [] }
        let middle = contentOffset.y + bounds.height / 2
        return Array(hidden.sorted { abs($0.frame.midY - middle) > abs($1.frame.midY - middle) }.prefix(excess))
    }

    /// Hidden far rows at rest, which `retireHiddenRows` takes out of the window.
    private var hasRetirableHiddenRows: Bool {
        guard !hiddenInTreeIDs.isEmpty else { return false }
        guard holdsPassedRows else {
            let (low, high) = farBand
            return hiddenInTreeIDs.contains { id in
                guard let view = mounted[id] else { return false }
                return Self.isRetirable(view, in: self, low: low, high: high)
            }
        }
        guard NativeChatHeldRowPolicy.excessCount(hiddenCount: hiddenInTreeIDs.count, cap: Self.heldRowsCap) > 0 else {
            return false
        }
        return !retirableHiddenRows().isEmpty
    }

    /// Growth looks again once the rest is long enough for hidden rows to leave.
    private func scheduleRetirementIfNeeded() {
        guard retirementKick == nil, hasRetirableHiddenRows else { return }
        let kick = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retirementKick = nil
            self.growIfIdle()
        }
        retirementKick = kick
        let wait = max(0.05, lastMovedAt + Self.retireAfterRest - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: kick)
    }

    /// Past these the list keeps a row out of sight: a screen beyond the shown area above
    /// and below, or half a screen with `tightWindow`, for fewer rows in the window for the
    /// render server to prepare each frame.
    private var farBand: (low: CGFloat, high: CGFloat) {
        let margin = min(moveHoldMargin ?? .infinity, normalFarMargin)
        return (contentOffset.y - margin, contentOffset.y + bounds.height + margin)
    }

    private var normalFarMargin: CGFloat {
        NativeChatPerformance.isEnabled(.tightWindow) ? bounds.height / 2 : bounds.height
    }

    // MARK: Moving between parents (`moveOnlyNearRows`)

    /// The live lists, for `NativeChatListMoves` to find the ones inside a moving screen.
    static let live = NSHashTable<NativeChatListScroller>.weakObjects()
    /// While set, the band of rows kept in the window reaches only this far beyond the screen.
    private var moveHoldMargin: CGFloat?
    private var moveRestoreLink: CADisplayLink?

    /// Before the screen holding this list changes parent: only the rows on screen stay in
    /// the view tree, so only they join the window with it. The rest stay mounted and
    /// measured, out of the tree, until `restoreAfterMove` brings them back a few a frame.
    @discardableResult
    func prepareForMove() -> Int {
        guard drawsFarRowsAhead else { return 0 }
        moveRestoreLink?.invalidate()
        moveRestoreLink = nil
        moveHoldMargin = 0
        let low = contentOffset.y, high = contentOffset.y + bounds.height
        var taken = 0
        for view in mounted.values where view.superview === self && !view.isPresentingModal
            && (view.frame.maxY < low || view.frame.minY > high) {
            detachFromTree(view, id: view.rowId)
            taken += 1
        }
        return taken
    }

    /// When switching away from the Agent tab (e.g. to Home): detach all off-screen/hidden
    /// rows plus any mega-layer rows (> `NativeChatLayerBudget.heavyRowLimit`, e.g. a
    /// 2,000-layer Markdown table HostingScrollView holding hundreds of MB of CGDrawingLayer
    /// bitmaps, obs_mxep1o3r_f4fbd8a0) so parked chats never bloat UIWindow hit-testing on Home.
    @discardableResult
    func prepareForTabHide() -> Int {
        moveRestoreLink?.invalidate()
        moveRestoreLink = nil
        let low = contentOffset.y, high = contentOffset.y + bounds.height
        var taken = 0
        for view in mounted.values where view.superview === self && !view.isPresentingModal {
            let offscreen = view.isHidden || view.frame.maxY < low || view.frame.minY > high
            if offscreen || NativeChatLayerBudget.exceedsLimit(view.layer) {
                detachFromTree(view, id: view.rowId)
                taken += 1
            }
        }
        if taken > 0 { moveHoldMargin = 0 }
        return taken
    }

    /// The rows in this list's view tree, and how many of them are hidden: what joins the
    /// window with the list when its screen changes parent.
    var rowsInTree: (total: Int, hidden: Int) {
        var total = 0, hidden = 0
        for view in mounted.values where view.superview === self {
            total += 1
            if view.isHidden { hidden += 1 }
        }
        return (total, hidden)
    }

    /// Deferred off-screen host unmounting scheduled by `parkWhileHidden`.
    private var parkedUnmountWork: DispatchWorkItem?
    private var pendingParkedUnmountIDs: [String] = []
    private var parkedUnmountMarginRows = NativeChatParkedUnmountPolicy.parkMarginRows

    /// Number of off-screen mounted hosts currently queued for deferred unmounting while parked.
    var pendingParkedUnmountCount: Int { pendingParkedUnmountIDs.count }

    /// Total rows currently holding mounted hosting controllers.
    var mountedRowCount: Int { mounted.count }

    /// Detaches every non-modal row from the view tree while this chat list is
    /// parked or hidden behind another tab so Core Animation immediately frees
    /// `CGDrawingLayer` backing bitmaps (preventing multi-hundred-MB retention
    /// behind Home, `obs_mxep1o3r_f4fbd8a0`). Off-screen hosting controllers
    /// beyond a small viewport margin are unmounted in short, time-budgeted ticks
    /// when `deferUnmount` is true (tab switches, `obs_mxewyth6_8bd9cad4`), or
    /// synchronously when `deferUnmount` is false (background / memory warnings).
    @discardableResult
    func parkWhileHidden(
        unmountOffScreen: Bool = true,
        deferUnmount: Bool = NativeChatParkedUnmountPolicy.shouldDeferUnmount(for: .tabPark)
    ) -> Int {
        stopGrowth()
        stopGlide(reason: "parked")
        retirementKick?.cancel()
        retirementKick = nil
        moveRestoreLink?.invalidate()
        moveRestoreLink = nil
        cancelDeferredParkedUnmount()
        isParkedHidden = true
        moveHoldMargin = 0
        var taken = 0
        for view in mounted.values where view.superview === self && !view.isPresentingModal {
            detachFromTree(view, id: view.rowId)
            taken += 1
        }
        if unmountOffScreen {
            let margin = NativeChatParkedUnmountPolicy.keepMarginRows(for: .tabPark)
            if deferUnmount {
                scheduleDeferredParkedUnmount(marginRows: margin)
            } else {
                unmountRowsOutsideVisible(marginRows: margin)
            }
        }
        return taken
    }

    /// Re-enables row attachment when a parked/hidden chat becomes visible again.
    /// Marks layout dirty so on-screen rows re-attach in the same CA commit
    /// before presentation, then smoothly restores the overscan band.
    func unparkFromHidden(restoreSoon: Bool = false) {
        cancelDeferredParkedUnmount()
        let wasParked = isParkedHidden
        isParkedHidden = false
        guard wasParked || moveHoldMargin != nil else { return }
        if moveHoldMargin == nil { moveHoldMargin = 0 }
        setNeedsLayout()
        if restoreSoon {
            // Caller schedules restoreSoon (e.g. during a controller move).
        } else {
            restoreAfterMove()
        }
    }

    /// Releases off-screen view trees and hosting controllers when iOS backgrounds
    /// the app or signals memory pressure. Keeps currently visible rows attached
    /// when the chat itself is on screen so the app-switcher snapshot and resume
    /// remain crisp.
    func trimForMemoryPressure(reason: NativeChatMemoryTrim.Reason) {
        stopGrowth()
        retirementKick?.cancel()
        retirementKick = nil
        moveRestoreLink?.invalidate()
        moveRestoreLink = nil
        cancelDeferredParkedUnmount()
        let trigger: NativeChatParkedUnmountPolicy.Trigger = reason == .memoryWarning ? .memoryWarning : .background
        let keepMargin = NativeChatParkedUnmountPolicy.keepMarginRows(for: trigger)
        if isParkedHidden || isHiddenInHost || !content.environment.screenIsShown {
            _ = parkWhileHidden(unmountOffScreen: false, deferUnmount: false)
            unmountRowsOutsideVisible(marginRows: keepMargin)
            return
        }
        moveHoldMargin = 0
        let low = contentOffset.y
        let high = contentOffset.y + bounds.height
        for view in mounted.values where view.superview === self && !view.isPresentingModal
            && (view.frame.maxY < low || view.frame.minY > high) {
            detachFromTree(view, id: view.rowId)
        }
        unmountRowsOutsideVisible(marginRows: keepMargin)
    }

    private func keepRowRange(marginRows: Int) -> Range<Int> {
        guard !content.rows.isEmpty else { return 0..<0 }
        let clamped = visibleRange.clamped(to: 0..<content.rows.count)
        let keepLow = max(0, clamped.lowerBound - marginRows)
        let keepHigh = min(content.rows.count, clamped.upperBound + marginRows)
        return keepLow..<keepHigh
    }

    /// Off-screen row IDs eligible for unmounting, ordered farthest from the visible band first.
    private func offScreenRowIDsToUnmount(marginRows: Int) -> [String] {
        guard !content.rows.isEmpty, !mounted.isEmpty else { return [] }
        let keepRange = keepRowRange(marginRows: marginRows)
        let center = (keepRange.lowerBound + keepRange.upperBound) / 2
        let candidates = mounted.keys.filter { id in
            guard let view = mounted[id], !view.isPresentingModal else { return false }
            guard let index = rowIndex[id] else { return true }
            return !keepRange.contains(index)
        }
        return candidates.sorted { lhs, rhs in
            let ld = rowIndex[lhs].map { abs($0 - center) } ?? Int.max
            let rd = rowIndex[rhs].map { abs($0 - center) } ?? Int.max
            return ld > rd
        }
    }

    private func unmountRowsOutsideVisible(marginRows: Int) {
        for id in offScreenRowIDsToUnmount(marginRows: marginRows) {
            unmount(id)
        }
    }

    private func cancelDeferredParkedUnmount() {
        parkedUnmountWork?.cancel()
        parkedUnmountWork = nil
        pendingParkedUnmountIDs.removeAll(keepingCapacity: false)
    }

    private func scheduleDeferredParkedUnmount(marginRows: Int) {
        parkedUnmountMarginRows = marginRows
        // Store nearest-first so `popLast()` yields the farthest row in O(1).
        pendingParkedUnmountIDs = offScreenRowIDsToUnmount(marginRows: marginRows).reversed()
        guard !pendingParkedUnmountIDs.isEmpty else { return }
        scheduleNextDeferredParkedUnmountTick(delay: NativeChatParkedUnmountPolicy.initialDelaySeconds)
    }

    private func scheduleNextDeferredParkedUnmountTick(delay: TimeInterval) {
        parkedUnmountWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.parkedUnmountWork = nil
            _ = self.drainDeferredParkedUnmountTick()
        }
        parkedUnmountWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @discardableResult
    func drainDeferredParkedUnmountTick() -> Int {
        guard isParkedHidden else {
            cancelDeferredParkedUnmount()
            return 0
        }
        if NativeChatParkedUnmountPolicy.shouldYieldForInteraction(isHoldingScrollOrSlide: ChatSlideProbe.isHolding) {
            parkedUnmountWork?.cancel()
            parkedUnmountWork = nil
            let key = "parkedUnmount.\(ObjectIdentifier(self))"
            ChatSlideProbe.afterSlide(key) { [weak self] in
                guard let self, self.isParkedHidden, !self.pendingParkedUnmountIDs.isEmpty else { return }
                self.scheduleNextDeferredParkedUnmountTick(delay: NativeChatParkedUnmountPolicy.tickIntervalSeconds)
            }
            return 0
        }
        let keepRange = keepRowRange(marginRows: parkedUnmountMarginRows)
        let started = CACurrentMediaTime()
        var unmounted = 0
        while !pendingParkedUnmountIDs.isEmpty,
              NativeChatParkedUnmountPolicy.shouldContinueTick(
                  unmountedCount: unmounted,
                  elapsedSeconds: CACurrentMediaTime() - started
              ) {
            guard let id = pendingParkedUnmountIDs.popLast() else { break }
            guard let view = mounted[id], !view.isPresentingModal else { continue }
            if let index = rowIndex[id], keepRange.contains(index) { continue }
            unmount(id)
            unmounted += 1
        }
        if !pendingParkedUnmountIDs.isEmpty, isParkedHidden {
            scheduleNextDeferredParkedUnmountTick(delay: NativeChatParkedUnmountPolicy.tickIntervalSeconds)
        } else {
            parkedUnmountWork?.cancel()
            parkedUnmountWork = nil
        }
        return unmounted
    }

    /// After the move: the band grows back a third of a screen a frame, so the rows outside
    /// the screen rejoin the window a few at a time instead of all in one commit.
    func restoreAfterMove() {
        guard !isParkedHidden, moveHoldMargin != nil, moveRestoreLink == nil else { return }
        setNeedsLayout()
        let link = CADisplayLink(target: self, selector: #selector(stepMoveRestore))
        link.add(to: .main, forMode: .common)
        moveRestoreLink = link
    }

    @objc private func stepMoveRestore() {
        let step = max(bounds.height / 3, 120)
        let next = (moveHoldMargin ?? 0) + step
        if next >= normalFarMargin {
            moveHoldMargin = nil
            moveRestoreLink?.invalidate()
            moveRestoreLink = nil
        } else {
            moveHoldMargin = next
        }
        setNeedsLayout()
    }

    private static func isRetirable(_ view: NativeChatListRowMarkerView, in list: UIView,
                                    low: CGFloat, high: CGFloat) -> Bool {
        view.isHidden && view.superview === list && !view.isPresentingModal
            && (view.frame.maxY < low || view.frame.minY > high)
    }

    /// At rest, far rows hidden while the list moved (`hiddenFarRows`) leave the window, a
    /// few a frame. In it, a hidden row's SwiftUI host still answers the keyboard and the
    /// composer's safe-area changes: with 140 hidden it laid out again as the keyboard came
    /// up, 48 ms of hosts' layout against 17 out of the window, and the keyboard's worst
    /// frame went from 33 to 63 ms (simulator, 12 November 2026). The keyboard and typing
    /// come at rest, so they find only the near rows in the window, as before.
    private func retireHiddenRows(limit: Int) -> Int {
        var retired = 0
        for view in retirableHiddenRows().prefix(limit) {
            detachFromTree(view, id: view.rowId)
            retired += 1
        }
        return retired
    }

    /// Whether far rows leave the window (`place`'s `nearOnly`), and so are drawn ahead
    /// at rest: not while VoiceOver or Switch Control runs, which keep every row in it.
    private var drawsFarRowsAhead: Bool {
        NativeChatPerformance.isEnabled(.nearPlacement)
            && !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning
    }

    /// The nearest row within `mountedCap / 2` of the screen that is not mounted (while
    /// there is room) or not measured at the current width and revision.
    private func nextRowToGrow(width: CGFloat) -> Int? {
        let rows = content.rows
        guard !rows.isEmpty, ledger.heights.count == rows.count else { return nil }
        let room = mounted.count < Self.mountedCap
        let drawsAhead = drawsFarRowsAhead
        let now = CACurrentMediaTime()
        // `visibleRange` is set at layout, but growth runs on the display link, which comes
        // before the layout in a frame: after the rows got fewer (a turn of the phone, a
        // history that came back shorter) it could still reach past the end, and `rows[index]`
        // trapped. That was every Ripul crash on Peter's Duo from 18 to 19 November 2026.
        let visible = visibleRange.clamped(to: 0..<rows.count)
        func wants(_ index: Int) -> Bool {
            guard let view = mounted[rows[index].id] else { return room }
            if view.needsRehost || view.measuredRevision != view.revision || view.measuredWidth != width { return true }
            // Out of sight and never drawn: drawn ahead (`growStep`). One shown in the
            // window already is drawn with the next frame.
            guard drawsAhead, view.superview == nil || view.isHidden else { return false }
            view.noteDrawnIfDue(now: now)
            return !view.hasBeenDrawn
        }
        // Rows within the wanted range left for later while the chat moved or resized,
        // nearest the screen's middle first.
        if !visible.isEmpty {
            let middle = (visible.lowerBound + visible.upperBound) / 2
            for step in 0...visible.count {
                for index in [middle - step, middle + step] where visible.contains(index) {
                    if wants(index) { return index }
                }
                if middle - step < visible.lowerBound && middle + step >= visible.upperBound { break }
            }
        }
        // Half the cap each side of the screen; with `growthReachesOneSide`, the whole cap, so a
        // chat at its end (nothing below) mounts every row above up to the cap, as the steady
        // band's "every loaded row up to 160" means. `room` still stops new mounts at the cap.
        let reach = NativeChatPerformance.isEnabled(.growthReachesOneSide) ? Self.mountedCap : Self.mountedCap / 2
        for step in 0..<reach {
            let above = visible.lowerBound - 1 - step
            let below = visible.upperBound + step
            if above < 0 && below >= rows.count { return nil }
            if above >= 0, wants(above) { return above }
            if below < rows.count, wants(below) { return below }
        }
        return nil
    }

    /// Puts each mounted row where the geometry has it. `nearOnly`: a row placed before
    /// whose place and frame are both more than a screen from the visible area keeps its
    /// frame, out of sight, until a layout finds either near; growth keeps up to 200
    /// rows mounted, and a height changing above them moved them all. Not while
    /// VoiceOver or Switch Control runs: they read and scroll to every row's frame.
    private func place(width: CGFloat, geometry g: NativeChatViewport.Geometry, nearOnly: Bool = false) {
        if let header {
            let frame = CGRect(x: 0, y: topClearance, width: width, height: headerHeight)
            if header.frame != frame { header.frame = frame }
        }
        let (low, high) = farBand
        let state = PlacedState(generation: ledger.generation, origin: rowsOrigin, width: width, headerHeight: headerHeight)
        if nearOnly, lastPlacedState == state {
            for id in Array(deferredFarFrameIDs) {
                guard let view = mounted[id], let index = rowIndex[id], index < ledger.heights.count,
                      let top = g.top(of: id) else {
                    deferredFarFrameIDs.remove(id)
                    continue
                }
                let frame = CGRect(x: 0, y: top, width: width, height: ledger.heights[index])
                if view.frame == frame {
                    if !view.isPlaced { view.isPlaced = true }
                    deferredFarFrameIDs.remove(id)
                    continue
                }
                if view.isPlaced, frame.maxY < low || frame.minY > high,
                   view.frame.maxY < low || view.frame.minY > high {
                    #if DEBUG
                    if !DebugProbes.off { passCounts.far += 1 }
                    #endif
                    continue
                }
                #if DEBUG
                if !DebugProbes.off { if view.frame.size == frame.size { passCounts.moved += 1 } else { passCounts.resized += 1 } }
                #endif
                view.frame = frame
                view.isPlaced = true
                deferredFarFrameIDs.remove(id)
            }
        } else {
            if nearOnly {
                deferredFarFrameIDs.removeAll(keepingCapacity: true)
            }
            for (id, view) in mounted {
                guard let index = rowIndex[id], index < ledger.heights.count, let top = g.top(of: id) else { continue }
                let frame = CGRect(x: 0, y: top, width: width, height: ledger.heights[index])
                guard view.frame != frame else {
                    if !view.isPlaced { view.isPlaced = true }
                    continue
                }
                if nearOnly, view.isPlaced, frame.maxY < low || frame.minY > high,
                   view.frame.maxY < low || view.frame.minY > high {
                    deferredFarFrameIDs.insert(id)
                    #if DEBUG
                    if !DebugProbes.off { passCounts.far += 1 }
                    #endif
                    continue
                }
                #if DEBUG
                if !DebugProbes.off { if view.frame.size == frame.size { passCounts.moved += 1 } else { passCounts.resized += 1 } }
                #endif
                view.frame = frame
                view.isPlaced = true
            }
            lastPlacedState = nearOnly ? state : nil
        }
        updateFarRowVisibility(low: low, high: high, hideFar: nearOnly)
        evictHeldRowsWhileMoving()
        #if DEBUG
        if frames.isRecording { perf.maxHeld = max(perf.maxHeld, heldCount) }
        #endif
    }

    private func updateFarRowVisibility(low: CGFloat, high: CGFloat, hideFar: Bool) {
        guard !isParkedHidden else { return }
        let onScreenLow = contentOffset.y - 32
        let onScreenHigh = contentOffset.y + bounds.height + 32
        let now = CACurrentMediaTime()
        // A far row `growStep` showed to be drawn stays until it has been, while nothing
        // moves.
        let atRest = !isTracking && !isDecelerating && glideLink == nil
        // While the list moves, far rows are hidden where they are, so one coming back in
        // the same scroll only has to show; at rest they leave the window, a few a frame
        // (`retireHiddenRows`), and a far row that was shown leaves it at once, as before.
        // With `holdsPassedRows` they are hidden at rest too, and most stay.
        if isMoving { lastMovedAt = now }
        #if DEBUG
        let hidesInPlace = Self.debugHoldsHiddenRows || holdsPassedRows
        #else
        let hidesInPlace = holdsPassedRows
        #endif
        if hideFar {
            var toHide: [NativeChatListRowMarkerView] = []
            for id in visibleInTreeIDs {
                guard let view = mounted[id], view.isPlaced else { continue }
                view.noteDrawnIfDue(now: now)
                let onScreenBand = view.frame.maxY >= onScreenLow && view.frame.minY <= onScreenHigh
                let beingDrawn = atRest && !view.hasBeenDrawn && !view.needsRehost && view.superview === self && !view.isHidden
                let far = !beingDrawn
                    && ((view.frame.maxY < low || view.frame.minY > high) || (view.needsRehost && !onScreenBand))
                if far, view.superview != nil, !view.isPresentingModal, !view.isHidden {
                    toHide.append(view)
                }
            }
            for view in toHide {
                #if DEBUG
                let started = frames.isRecording ? CACurrentMediaTime() : 0
                let forceKeep = Self.debugHoldsHiddenRows
                #else
                let forceKeep = false
                #endif
                let keepInPlace = forceKeep || NativeChatHeldRowPolicy.shouldHideInPlace(hidesInPlace: hidesInPlace)
                if keepInPlace { hideInPlace(view, id: view.rowId) } else { detachFromTree(view, id: view.rowId) }
                #if DEBUG
                if frames.isRecording { noteDetach(ms: (CACurrentMediaTime() - started) * 1000) }
                #endif
            }
            for index in rowIndexRange(low: low, high: high) {
                let id = content.rows[index].id
                guard let view = mounted[id], view.isPlaced else { continue }
                view.noteDrawnIfDue(now: now)
                let onScreenBand = view.frame.maxY >= onScreenLow && view.frame.minY <= onScreenHigh
                if view.needsRehost && !onScreenBand { continue }
                if view.frame.maxY < low || view.frame.minY > high { continue }
                attachRowIfNeeded(id: id, view: view)
            }
            return
        }
        for (id, view) in mounted where view.isPlaced {
            view.noteDrawnIfDue(now: now)
            attachRowIfNeeded(id: id, view: view)
        }
    }

    private func attachRowIfNeeded(id: String, view: NativeChatListRowMarkerView) {
        flushRehostIfNeeded(id: id, view: view)
        guard view.superview !== self || view.isHidden else { return }
        #if DEBUG
        let attachStarted = frames.isRecording ? CACurrentMediaTime() : 0
        let moveBefore = NativeChatListRowMarkerView.debugMoveToWindowMs
        #endif
        // Below the scroll indicators.
        attachNear(view, id: id)
        #if DEBUG
        // Counting an attach must not force SwiftUI layout before UIKit's normal
        // pass: that changes the work the scrolling probe is meant to observe.
        // The intrusive breakdown remains opt-in for targeted investigation.
        if frames.isRecording {
            let inserted = CACurrentMediaTime()
            let forceLayout = NativeChatPerformance.debugForceLayoutMeasurements
            if forceLayout { view.layoutIfNeeded() }
            noteAttach(insertMs: (inserted - attachStarted) * 1000,
                       moveMs: NativeChatListRowMarkerView.debugMoveToWindowMs - moveBefore,
                       layoutMs: forceLayout ? (CACurrentMediaTime() - inserted) * 1000 : 0)
        }
        #endif
    }

    private func flushRehostIfNeeded(id: String, view: NativeChatListRowMarkerView) {
        view.syncTraits(from: traitCollection)
        guard view.needsRehost, let index = rowIndex[id], index < content.rows.count else { return }
        view.needsRehost = false
        view.setContent(rowView(content.rows[index]))
        #if DEBUG
        if frames.isRecording { perf.rehosts += 1 }
        #endif
    }

    #if DEBUG
    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        let i = safeAreaInsets
        ListWhy.note(String(format: "safeArea %.0f,%.0f,%.0f,%.0f", i.top, i.left, i.bottom, i.right))
    }
    #endif

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        #if DEBUG
        if let previous = previousTraitCollection, HostLayoutTimer.activeLabel != nil {
            var changed: [String] = []
            if traitCollection.horizontalSizeClass != previous.horizontalSizeClass { changed.append("hSize") }
            if traitCollection.verticalSizeClass != previous.verticalSizeClass { changed.append("vSize") }
            if traitCollection.userInterfaceStyle != previous.userInterfaceStyle { changed.append("style") }
            if traitCollection.userInterfaceLevel != previous.userInterfaceLevel { changed.append("level") }
            if traitCollection.activeAppearance != previous.activeAppearance { changed.append("appearance") }
            if traitCollection.preferredContentSizeCategory != previous.preferredContentSizeCategory { changed.append("text") }
            if changed.isEmpty, #available(iOS 17.0, *) {
                // Not one of the system's usual ones: name what did change.
                changed = traitCollection.changedTraits(from: previous)
                    .map { String(describing: $0).replacingOccurrences(of: "UITrait", with: "") }
                    .sorted()
            }
            ListWhy.note("traits " + (changed.isEmpty ? "other" : changed.joined(separator: ",")))
        }
        #endif
        guard let previousTraitCollection else { return }
        if traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle
            || traitCollection.displayScale != previousTraitCollection.displayScale
            || traitCollection.preferredContentSizeCategory != previousTraitCollection.preferredContentSizeCategory {
            // Shown rows only: a hidden far row keeps the appearance it was drawn in, its
            // traits pinned, and takes the new one when it comes back (`flushRehostIfNeeded`),
            // so a theme change redraws the rows near the screen, not every row kept.
            for view in mounted.values where view.superview != nil && !view.isHidden {
                view.syncTraits(from: traitCollection)
            }
            header?.syncTraits(from: traitCollection)
        }
    }

    private func isRowNearVisibleScreen(index: Int) -> Bool {
        guard content.environment.screenIsShown, let window,
              bounds.width > 0, bounds.height > 0,
              convert(bounds, to: window).intersects(window.bounds),
              index < ledger.prefix.count, index < ledger.heights.count else {
            return false
        }
        let top = rowsOrigin + ledger.prefix[index]
        let bottom = top + ledger.heights[index]
        return bottom >= contentOffset.y - 64 && top <= contentOffset.y + bounds.height + 64
    }

    private func writeOffset(_ y: CGFloat) {
        guard abs(contentOffset.y - y) > 0.01 else { return }
        isWritingOffset = true
        UIView.performWithoutAnimation {
            contentOffset = CGPoint(x: contentOffset.x, y: y)
        }
        isWritingOffset = false
    }

    /// A page of older rows arriving now waits for the chat's rest (`onRest`): a finger or a
    /// coast moves it, and the reader has more than a screen of rows above them to reach
    /// first. Not the follow glide, which has no rest to wait for.
    var holdsOlderRows: Bool { isReaderScrolling && contentOffset.y >= bounds.height }

    private var isReaderScrolling: Bool { isUserTracking || isDragging || isUserDecelerating }

    private func checkNearTop() {
        guard !content.rows.isEmpty, viewport.geometry != nil else { return }
        // Within a screen of the first row, rows held for the chat's rest are needed now.
        if contentOffset.y < bounds.height, !olderRowsReleaseAsked, handle?.olderRowsAreHeld?() == true {
            olderRowsReleaseAsked = true
            DispatchQueue.main.async { [weak self] in
                self?.olderRowsReleaseAsked = false
                self?.handle?.onOlderRowsNeeded?()
            }
        }
        // Moving, the next page is asked for three screens ahead, so that it arrives with
        // rows still above the reader and can wait for the rest (`holdsOlderRows`): asked a
        // screen ahead, pages landed mid-coast near the top, a late frame each on the Duo.
        let reach = isReaderScrolling ? bounds.height * 3 : bounds.height
        guard !nearTopRequested, contentOffset.y < reach else { return }
        nearTopRequested = true
        DispatchQueue.main.async { [weak self] in
            self?.handle?.onNearTop?()
            // Ask again once the next page has had time to land.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.nearTopRequested = false }
        }
    }

    private func trace(_ message: @autoclosure () -> String) {
        #if DEBUG
        guard !DebugProbes.off, let onTrace = handle?.onTrace, enteredAt > 0,
              CACurrentMediaTime() - enteredAt < Self.traceSeconds else { return }
        onTrace("LOG: [ENTRYNOD] list +\(Int((CACurrentMediaTime() - enteredAt) * 1000))ms \(message())")
        #endif
    }

    // MARK: The follow glide

    private func startGlideIfNeeded() {
        guard !isHiddenInHost, glideLink == nil, viewport.isGliding else { return }
        if isUserTracking || isUserDecelerating {
            // Always schedule resume even while `holdsScroll` is true so a programmatic
            // `scrollToBottom(animated: true)` during a touch/coast never strands
            // `viewport.intent == .following` far above the bottom once motion stops.
            scheduleGlideResumeWhenStill()
            return
        }
        glideResumeWork?.cancel()
        glideResumeWork = nil
        lastGlideFrame = 0
        glideStartedAt = CACurrentMediaTime()
        glideReportedAt = 0
        let link = CADisplayLink(target: self, selector: #selector(glideFrame(_:)))
        link.add(to: .main, forMode: .common)
        glideLink = link
        updateScrollActivity(reason: "glideStart")
    }

    private func stopGlide(reason: String = "glideStop") {
        guard glideLink != nil else { return }
        glideLink?.invalidate()
        glideLink = nil
        updateScrollActivity(reason: reason)
    }

    /// A touch landed while gliding to the end (even a still touch that never triggers
    /// `scrollViewWillBeginDragging`): stop the glide and hand ownership to manual/settle
    /// so lifting far from the bottom enters `.reading` and shows the follow button.
    func interruptGlideForTouch() {
        stopGlide(reason: "glideInterrupt")
        guard viewport.intent != .manual else { return }
        viewport.beginManual()
        viewport.noteManualOffset(contentOffset.y)
        handle?.followingChanged(viewport.isFollowing, reason: "glideInterrupt")
        holdScroll(true, reason: "glideInterrupt")
        setNeedsLayout()
    }

    /// When a follow glide was deferred by a still touch (`isTracking`), check once the
    /// touch ends so the chat either finishes gliding to the end or settles where it is.
    private func scheduleGlideResumeWhenStill() {
        glideResumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.viewport.isGliding else { return }
                if self.isUserTracking || self.isDragging || self.isUserDecelerating {
                    self.scheduleGlideResumeWhenStill()
                } else {
                    self.startGlideIfNeeded()
                }
            }
        }
        glideResumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// When the running glide started, and when it last said it was still running.
    private var glideStartedAt: CFTimeInterval = 0
    private var glideReportedAt: CFTimeInterval = 0

    @objc private func glideFrame(_ link: CADisplayLink) {
        if isHiddenInHost {
            pendingHiddenSync = true
            stopGlide(reason: "hidden")
            return
        }
        let dt = lastGlideFrame == 0 ? link.targetTimestamp - link.timestamp : link.timestamp - lastGlideFrame
        lastGlideFrame = link.timestamp
        // Counted in [PERFMIN]: the Duo laid the list out 60 times a second for minutes at
        // rest (12 November 2026), from a display link not yet known.
        MainThreadSampler.count("ownedList.glide")
        let running = link.timestamp - glideStartedAt
        if running > 5, link.timestamp - glideReportedAt > 10 {
            glideReportedAt = link.timestamp
            RipulLog.log(String(format: "[LISTGLIDE] still gliding after %.0fs: lag=%.1f velocity=%.1f offset=%.1f content=%.0f bounds=%.0f intent=%@",
                                running, viewport.lag, viewport.velocity, contentOffset.y, contentSize.height,
                                bounds.height, String(describing: viewport.intent)))
        }
        if isUserTracking || isUserDecelerating {
            interruptGlideForTouch()
            return
        }
        guard let y = viewport.advance(by: min(max(dt, 1 / 240), 1 / 20), now: CACurrentMediaTime()) else {
            stopGlide(reason: "glideStop")
            return
        }
        writeOffset(y)
        setNeedsLayout()
        if !viewport.isGliding { stopGlide(reason: "glideStop") }
    }

    // MARK: Holding other screens' work

    /// While the person drives the chat (a finger and its coast), `ChatSlideProbe.afterSlide`
    /// work waits, as it does for Home's and the Agents list's own scrolls: the session
    /// list rebuilt or reordered by other chats' activity. Each redrew the list beside or
    /// behind the chat, and Home, 50 to 98 ms at a time mid-fling on Peter's Duo, with
    /// agents working in other chats (9 November 2026). Peter: "I would be happy for it to
    /// freeze that list whilst a scroll is ongoing". It lands when the chat rests.
    private var holdsScroll = false
    private var holdReleaseWork: DispatchWorkItem?
    private var scrollToTopWatchdog: DispatchWorkItem?
    private var manualSettleWork: DispatchWorkItem?
    private var glideResumeWork: DispatchWorkItem?
    private lazy var scrollHoldKey = "nativeChat.\(ObjectIdentifier(self).hashValue)"
    private lazy var growKey = "nativeChat.grow.\(ObjectIdentifier(self).hashValue)"

    var isScrollingActivityNow: Bool {
        window != nil && (holdsScroll || glideLink != nil || isScrollingToTop)
    }

    private func updateScrollActivity(reason: String = "activity") {
        handle?.scrollingChanged(isScrollingActivityNow, reason: reason)
    }

    private func cancelPendingMotionChecks() {
        manualSettleWork?.cancel()
        manualSettleWork = nil
        glideResumeWork?.cancel()
        glideResumeWork = nil
    }

    private func holdScroll(_ on: Bool, reason: String = "holdScroll") {
        guard on != holdsScroll else { return }
        holdsScroll = on
        updateScrollActivity(reason: reason)
        ChatSlideProbe.holdForScroll(scrollHoldKey, on)
        if on {
            releaseHoldWhenStill()
        } else {
            holdReleaseWork?.cancel()
            holdReleaseWork = nil
        }
    }

    /// A coast stopped by a touch (`coastTouchStops`) or a cancelled pan ends with no
    /// delegate callback: settle intent and let go once nothing moves the chat.
    private func releaseHoldWhenStill() {
        holdReleaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.holdsScroll else { return }
                if self.isUserTracking || self.isDragging || self.isUserDecelerating {
                    self.releaseHoldWhenStill()
                } else {
                    self.endScroll(reason: "holdRelease")
                }
            }
        }
        holdReleaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func clearScrollToTop(reason: String = "scrollToTopDone") {
        scrollToTopWatchdog?.cancel()
        scrollToTopWatchdog = nil
        guard isScrollingToTop else { return }
        isScrollingToTop = false
        updateScrollActivity(reason: reason)
    }

    /// A status-bar scroll-to-top interrupted mid-flight (e.g. tapped to stop) or skipped
    /// by UIKit never delivers `scrollViewDidScrollToTop`. Once motion stops, clear the flag
    /// and settle so the return-to-end button never stays permanently hidden.
    private func scheduleScrollToTopWatchdog(lastOffset: CGFloat, delay: TimeInterval = 0.25) {
        scrollToTopWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isScrollingToTop else { return }
                let current = self.contentOffset.y
                if self.isUserTracking || self.isDragging || self.isUserDecelerating || abs(current - lastOffset) > 0.5 {
                    self.scheduleScrollToTopWatchdog(lastOffset: current)
                } else {
                    self.clearScrollToTop(reason: "scrollToTopWatchdog")
                    self.settle(reason: "scrollToTopWatchdog")
                }
            }
        }
        scrollToTopWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Settles a UIKit-driven scroll that arrived without `scrollViewWillBeginDragging`
    /// (bounce settle, accessibility scroll, interrupted animation) once motion stops.
    private func scheduleManualSettle(lastOffset: CGFloat) {
        manualSettleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.viewport.intent == .manual,
                      !self.holdsScroll, !self.isScrollingToTop else { return }
                let current = self.contentOffset.y
                if self.isUserTracking || self.isDragging || self.isUserDecelerating || abs(current - lastOffset) > 0.5 {
                    self.scheduleManualSettle(lastOffset: current)
                } else {
                    self.settle(reason: "manualSettle")
                }
            }
        }
        manualSettleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            applyEdgeEffects()
            if isParkedHidden && !isHiddenInHost {
                unparkFromHidden(restoreSoon: false)
            }
        }
        if window == nil {
            if viewport.intent == .manual {
                viewport.noteManualOffset(contentOffset.y)
                viewport.settle()
                let effectiveFollowing = viewport.isFollowing || (viewport.geometry.map { $0.end <= $0.start + 0.5 } ?? false)
                handle?.followingChanged(effectiveFollowing, reason: "detachWindow")
            }
            holdScroll(false, reason: "detachWindow")
            clearScrollToTop(reason: "detachWindow")
            stopGlide(reason: "detachWindow")
            cancelPendingMotionChecks()
        } else if viewport.intent == .manual && !holdsScroll && !isUserTracking && !isDragging && !isUserDecelerating {
            settle(reason: "attachWindow")
        } else if viewport.isGliding {
            startGlideIfNeeded()
        }
        updateScrollActivity(reason: window == nil ? "detachWindow" : "attachWindow")
        if window != nil { CoastScrollTouchFastPath.register(self) }
    }

    // MARK: UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        #if DEBUG
        if !frames.isRecording {
            perf = PerfCounts()
            frameStart = PerfCounts()
            frames.log = handle?.onTrace
            frames.extra = { [weak self] in self?.perfSummary() ?? "" }
            frames.frameWork = { [weak self] late in self?.workSinceLastFrame(late: late) }
            frames.tally = { [weak self] in (self?.perf.layouts ?? 0, self?.perf.attaches ?? 0) }
        }
        frames.begin(self)
        #endif
        holdScroll(true, reason: "beginDrag")
        clearScrollToTop(reason: "beginDrag")
        cancelPendingMotionChecks()
        stopGrowth()
        stopGlide(reason: "beginDrag")
        pendingPlacement = nil
        viewport.beginManual()
        viewport.noteManualOffset(contentOffset.y)
        handle?.onUserScroll?()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isWritingOffset else { return }
        // UIKit moved it: a finger, a coast, a bounce, a tap on the status bar.
        if viewport.intent != .manual {
            #if DEBUG
            if !isUserTracking, !isUserDecelerating, !isScrollingToTop {
                handle?.onTrace?("LOG: [ENTRYNOD] list moved (not ours) to \(Int(contentOffset.y)) intent=\(viewport.intent)")
            }
            #endif
            stopGlide(reason: "didScroll")
            viewport.beginManual()
        }
        viewport.noteManualOffset(contentOffset.y)
        if !holdsScroll && !isScrollingToTop {
            scheduleManualSettle(lastOffset: contentOffset.y)
        }
        setNeedsLayout()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        // Already at the top: UIKit will not animate and never calls `scrollViewDidScrollToTop`.
        let top = -adjustedContentInset.top
        guard contentOffset.y > top + 0.5 else { return false }
        isScrollingToTop = true
        updateScrollActivity(reason: "scrollToTop")
        scheduleScrollToTopWatchdog(lastOffset: contentOffset.y, delay: 0.35)
        return true
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { endScroll(reason: "endDrag") }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        endScroll(reason: "endDecel")
    }

    #if DEBUG
    private var endProbe: NativeChatScrollEndProbe?
    #endif

    /// A finger or a coast is done: the reader's intent settles and held work is let go.
    private func endScroll(reason: String = "endScroll") {
        manualSettleWork?.cancel()
        manualSettleWork = nil
        #if DEBUG
        let started = DebugProbes.off ? nil : CACurrentMediaTime()
        #endif
        settle(reason: reason)
        #if DEBUG
        let settled = started.map { _ in CACurrentMediaTime() }
        #endif
        holdScroll(false, reason: reason)
        // If `settle` deferred because UIKit still reported tracking/decelerating (e.g. catching a
        // coast with `willDecelerate: false`), keep watching until motion stops so `.manual` settles.
        if viewport.intent == .manual {
            scheduleManualSettle(lastOffset: contentOffset.y)
        } else if viewport.isFollowing && viewport.isGliding {
            startGlideIfNeeded()
        }
        #if DEBUG
        // The probe's display link asks for frames for half a second after a scroll.
        if let started, let settled {
            let released = CACurrentMediaTime()
            let flush = ChatSlideProbe.lastFlush
            let flushed = flush.at >= settled ? flush.keys : []
            endProbe = NativeChatScrollEndProbe(settleMs: (settled - started) * 1000, releaseMs: (released - settled) * 1000,
                                                flushed: flushed, log: handle?.onTrace)
        }
        #endif
    }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle(reason: "endScrollAnim") }
    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        clearScrollToTop(reason: "scrollToTopDone")
        settle(reason: "scrollToTopDone")
    }

    private func settle(reason: String = "settle") {
        guard viewport.intent == .manual, !isUserTracking, !isUserDecelerating else { return }
        viewport.noteManualOffset(contentOffset.y)
        viewport.settle()
        let effectiveFollowing = viewport.isFollowing || (viewport.geometry.map { $0.end <= $0.start + 0.5 } ?? false)
        handle?.followingChanged(effectiveFollowing, reason: reason)
        handle?.onRest?()
        setNeedsLayout()
    }
}

#if DEBUG
/// The half second after a finger or a coast ends: `[SCROLLEND]` when a frame in it came
/// more than 40 ms after the last, with what the end ran (`settle`, letting held work go
/// and which). Peter's real scrolls ended in a 148-322 ms stall with none of our code on
/// the sampled stack, three times of three on 12 November 2026, and synthetic flings
/// never did: this says what the end of his next one ran.
@MainActor
final class NativeChatScrollEndProbe: NSObject {
    private var link: CADisplayLink?
    private let started = CACurrentMediaTime()
    private var last: CFTimeInterval = 0
    private var worst: (gap: Double, at: Double) = (0, 0)
    private let settleMs: Double, releaseMs: Double
    private let flushed: [String]
    private let log: ((String) -> Void)?

    init(settleMs: Double, releaseMs: Double, flushed: [String], log: ((String) -> Void)?) {
        self.settleMs = settleMs
        self.releaseMs = releaseMs
        self.flushed = flushed
        self.log = log
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        let previous = last > 0 ? last : started
        let gap = (now - previous) * 1000
        if gap > worst.gap { worst = (gap, (previous - started) * 1000) }
        last = now
        guard now - started > 0.5 else { return }
        link.invalidate()
        self.link = nil
        guard worst.gap > 40 else { return }
        let line = String(format: "LOG: [SCROLLEND] worst frame %.0fms from +%.0fms after the end; settle=%.1fms release=%.1fms flushed=[%@]",
                          worst.gap, worst.at, settleMs, releaseMs, flushed.joined(separator: ","))
        if let log { log(line) } else { RipulLog.log(line) }
    }
}

/// Frames while a finger or a coast moves the chat, for either list: one `[LISTPERF]`
/// line per gesture with the frames, the ones that came more than one and a half
/// intervals after the last, their excess time and the longest gap, plus what the list
/// did meanwhile (`extra`). These are callback gaps; presented-frame deadlines need
/// a separate Instruments capture. The `[STALL]`
/// monitor only sees 50 ms and more; a dropped frame at 120 Hz is 8 to 25 ms. The link
/// runs only from a gesture's start to six still frames after it. Public for the app's
/// own scroll views: Home's scroll logs as `home` (12 November 2026).
@MainActor
public final class NativeChatScrollFrames: NSObject {
    public let path: String
    public var log: ((String) -> Void)?
    public var extra: (() -> String)?
    /// Called every frame with whether it came late; for a late one, what the list did
    /// since the frame before (`[LISTHITCH]`).
    public var frameWork: ((Bool) -> String?)?
    private var hitchLines = 0
    private var keptHitches = ScrollHitchBuffer()
    private var beganWallTime = Date.distantPast
    private var previousPhase = ScrollHitchPhase.rest
    private var previousOffset: CGFloat = 0
    /// The main thread's busy time since the last frame, from the run loop. This helps
    /// locate work below `[STALL]`'s threshold; low busy time alone does not establish
    /// a render-server or GPU cause.
    private var busyObserver: CFRunLoopObserver?
    private var awakeSince: CFTimeInterval = 0
    private var busySinceFrame: Double = 0
    /// Per-frame main-thread runloop busy samples (ms) recorded during moving
    /// gesture frames (excluding gesture start) so `[LISTPERF]` reports
    /// `busyMed`, `busyP90`, and `busyMax` — catching 120 Hz main-thread commit
    /// regressions even when gated on a 60 Hz test phone where `hitches=0`.
    private var busySamples: [Double] = []
    private static let busySampleCapacity = 2048
    /// Held frames in a coast, commits that ended late, and the fold's frames apart.
    private var ledger = ScrollFrameLedger()
    private var contextAtStart: ScrollPerfContext.Snapshot?
    /// When the main thread first went to sleep after the last callback: that frame's own
    /// commit is done by then (the observer runs after Core Animation's). `sleptAt` is the
    /// last sleep, which a page message woken for later in the frame moves on.
    private var firstSleptAt: CFTimeInterval = 0
    private var lastTarget: CFTimeInterval = 0
    /// Core Animation's layout and commit since the last frame, where every hosting view lays
    /// out: `mainBusy` less this is our own code and the system's event handling.
    private var commitMs: Double = 0
    private var commitStartedAt: CFTimeInterval = 0
    private var commitEndedAt: CFTimeInterval = 0
    private var commitLink: AnyObject?
    /// A fold drawn by the next commit (`ScrollFoldMarks`).
    private var nextFolds: [ChatSlideProbeStacks.Mark] = []
    private weak var scrollView: UIScrollView?
    private var link: CADisplayLink?
    /// When the gesture began: a late frame's line says how far into it it came.
    private var beganAt: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var interval: CFTimeInterval = 0
    private var still = 0
    private var frames = 0
    private var hitches = 0
    private var overBudget = 0
    private var lostMs: Double = 0
    private var worstMs: Double = 0
    /// Late frames once the chat had stopped, in the still frames before the link stops:
    /// nothing moved in them (growth building rows, a scroll's end letting held work go),
    /// so they are counted apart from the gesture's hitches.
    private var restLate = 0
    /// The gesture's first interval, which reaches back to the last frame drawn before it
    /// began: an idle screen drew that one long before, and the touch's handling ran in
    /// between. How long the chat took to start moving, so not counted among the hitches,
    /// which are motion broken up (17 Pro Max, 15 November 2026: every drag's only late
    /// frame began 11-16 ms before its gesture did).
    private var startMs: Double = 0
    /// The marked work since the last frame (`ChatSlideProbe.mark`: a view's body, a page
    /// message handled, the store patched), for a late frame's line.
    private var marks: [ChatSlideProbeStacks.Mark] = []

    /// `ripul://perf?frameRing=on`: every frame of a gesture into a ring, written as one CSV
    /// a gesture under Caches/frame-rings, to match a gap Instruments sees between swaps
    /// against what the app did in it (Codex, 16 November 2026): whether the offset still
    /// moved every frame (a held frame, a stutter) or stood still (nothing to show), and
    /// whether the main thread went back to sleep, its commit done, in time. Preallocated;
    /// nothing is written while the gesture runs.
    public static var recordsRing = false
    /// Each frame's layouts and attaches so far, from the list (`frameRing`).
    public var tally: (() -> (layouts: Int, attaches: Int))?
    private static let ringCapacity = 4096
    private var ring = [RingSample](repeating: RingSample(), count: NativeChatScrollFrames.ringCapacity)
    private var ringCount = 0
    /// When the main thread last went to sleep, its commit done (`beforeWaiting`).
    private var sleptAt: CFTimeInterval = 0
    private struct RingSample {
        var callback: CFTimeInterval = 0, timestamp: CFTimeInterval = 0, target: CFTimeInterval = 0
        var offset: CGFloat = 0, shownOffset: CGFloat = 0, busyMs: Double = 0, sleptAt: CFTimeInterval = 0
        var layouts = 0, attaches = 0
        /// 1: a finger is down; 2: coasting; 0: neither.
        var phase: UInt8 = 0
    }

    public init(path: String) { self.path = path }

    public var isRecording: Bool { link != nil }

    public func begin(_ scrollView: UIScrollView) {
        self.scrollView = scrollView
        // A baseline measured without the probe (`DebugProbes`): nothing recorded, so no
        // marks, no change reports, no row laid out inside the timing, no touch timing.
        guard link == nil, !DebugProbes.off else { return }
        TouchDispatchProbe.install()
        frames = 0; hitches = 0; overBudget = 0; lostMs = 0; worstMs = 0; last = 0; still = 0; hitchLines = 0; restLate = 0
        startMs = 0
        busySamples.removeAll(keepingCapacity: true)
        if busySamples.capacity < Self.busySampleCapacity {
            busySamples.reserveCapacity(Self.busySampleCapacity)
        }
        beganAt = CACurrentMediaTime()
        beganWallTime = Date()
        keptHitches.reset()
        previousPhase = Self.phase(of: scrollView)
        previousOffset = scrollView.contentOffset.y
        ScrollChromeCounts.begin()
        ringCount = 0
        ledger.reset()
        contextAtStart = ScrollPerfContext.snapshot(now: beganAt)
        firstSleptAt = 0
        lastTarget = 0
        watchCommits(true)
        marks = []
        ChatSlideProbe.shared.listMarkSink = { [weak self] mark in
            MainActor.assumeIsolated { self?.marks.append(mark) }
        }
        _ = frameWork?(false)
        busySinceFrame = 0
        awakeSince = CACurrentMediaTime()
        if busyObserver == nil {
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue,
                                                              true, Int.max) { [weak self] _, activity in
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.awakeSince = now
                } else if self.awakeSince > 0 {
                    self.busySinceFrame += (now - self.awakeSince) * 1000
                    self.awakeSince = 0
                    self.sleptAt = now
                    if self.firstSleptAt == 0 { self.firstSleptAt = now }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            busyObserver = observer
        }
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let target = link.targetTimestamp - link.timestamp
        if target > 0 { interval = target }
        let phase = scrollView.map(Self.phase(of:)) ?? .rest
        let moving = phase.isMoving
        let offset = scrollView?.contentOffset.y ?? previousOffset
        let split = ScrollFoldMarks.split(marks, commitEndedAt: commitLink == nil ? nil : commitEndedAt)
        let marked = nextFolds + split.now
        nextFolds = split.next
        marks.removeAll(keepingCapacity: true)
        if last > 0 {
            let gap = link.timestamp - last
            frames += 1
            let late = gap > interval * 1.5
            let beforeGesture = last < beganAt
            if beforeGesture {
                startMs = gap * 1000
            } else if moving {
                worstMs = max(worstMs, gap * 1000)
                if late {
                    hitches += 1
                    lostMs += (gap - interval) * 1000
                }
            } else if late {
                restLate += 1
            }
            // The main thread's busy time since the last frame, counting the part of this
            // wake-up so far.
            let now = CACurrentMediaTime()
            let busy = busySinceFrame + (awakeSince > 0 ? (now - awakeSince) * 1000 : 0)
            busySinceFrame = 0
            if awakeSince > 0 { awakeSince = now }
            let callbackLateMs = (now - link.timestamp) * 1000
            let budgetMs = max(interval * 1000, 1.0)
            let frameOverBudget = !beforeGesture && moving && (busy > budgetMs || callbackLateMs > budgetMs)
            if frameOverBudget {
                overBudget += 1
            }
            if !beforeGesture, moving, busySamples.count < Self.busySampleCapacity {
                busySamples.append(busy)
            }
            // The frame before this one: its work ended as the thread first slept, or has not.
            var committedLate = false
            if !beforeGesture, moving {
                let ended = firstSleptAt > 0 ? firstSleptAt : now
                committedLate = ledger.add(step: offset - previousOffset,
                                           coasting: phase.decelerating && !phase.tracking,
                                           busyMs: busy,
                                           folding: marked.contains { $0.label.hasPrefix("chrome.publish") },
                                           commitMs: lastTarget > 0 ? (ended - lastTarget) * 1000 : nil)
            }
            let committing = commitMs
            if Self.recordsRing, ringCount < Self.ringCapacity, let scrollView {
                let counts = tally?() ?? (0, 0)
                ring[ringCount] = RingSample(callback: now, timestamp: link.timestamp, target: link.targetTimestamp,
                                             offset: scrollView.contentOffset.y,
                                             shownOffset: scrollView.layer.presentation()?.bounds.origin.y ?? scrollView.contentOffset.y,
                                             busyMs: busy, sleptAt: sleptAt, layouts: counts.0, attaches: counts.1,
                                             phase: (scrollView.isTracking ? 1 : 0) | (scrollView.isDecelerating ? 2 : 0))
                ringCount += 1
            }
            // One line a late frame, and one for a frame on time that was heavy (most of the
            // frame's time on the main thread) or brought rows into the window: what the list
            // did in it, and the marked work that ran. Small measured list costs still leave
            // deferred layout and unmarked work to investigate. A frame shown late can be one the probe's
            // own clock saw on time: a commit or render that ran late (15 November 2026).
            let heavy = !late && (busy > budgetMs * 0.6 || frameOverBudget)
            // Every late frame is logged; the cap is for the heavy frames on time. A long
            // scroll of Peter's reached 120 lines in six seconds, and its 176 ms frame came
            // after them, unrecorded (17 Pro Max, 15 November 2026).
            let work = frameWork?(late || heavy)
            if (work != nil || late || frameOverBudget || committedLate), (late || hitchLines < 120) {
                if !late { hitchLines += 1 }
                let named = marked.filter(\.isAppWork).prefix(8).map { String($0.label.prefix(100)) }
                let kind = beforeGesture ? " start" : !moving ? " rest" : late ? "" : committedLate ? " commitLate" : heavy ? " heavy" : " attach"
                var line = String(format: "[LISTHITCH] %@%@ at=+%.0fms gap=%.1fms (%.1f frames) mainBusy=%.1fms commit=%.1fms callbackLate=%.1fms %@%@",
                            path, kind, (last - beganAt) * 1000, gap * 1000,
                            gap / max(interval, 0.001), busy, committing,
                            callbackLateMs, work ?? "",
                            named.isEmpty ? "" : " marks=[\(named.joined(separator: "; "))]")
                if late || frameOverBudget || committedLate {
                    let eventTime = beganWallTime.addingTimeInterval(last - beganAt)
                    line += String(format: " scroll=%.6f eventUnix=%.6f phase=%@->%@ offset=%.2f->%.2f tracking=%d->%d dragging=%d->%d decelerating=%d->%d",
                                   beganAt, eventTime.timeIntervalSince1970, previousPhase.name, phase.name,
                                   previousOffset, offset,
                                   previousPhase.tracking ? 1 : 0, phase.tracking ? 1 : 0,
                                   previousPhase.dragging ? 1 : 0, phase.dragging ? 1 : 0,
                                   previousPhase.decelerating ? 1 : 0, phase.decelerating ? 1 : 0)
                    keptHitches.record(at: eventTime, gapMs: max(gap * 1000, busy), line: line)
                }
                log?("LOG: " + line)
            }
        } else {
            _ = frameWork?(false)
        }
        last = link.timestamp
        lastTarget = link.targetTimestamp
        firstSleptAt = 0
        commitMs = 0
        commitEndedAt = 0
        previousPhase = phase
        previousOffset = offset
        still = moving ? 0 : still + 1
        guard still >= 6 else { return }
        link.invalidate()
        self.link = nil
        watchCommits(false)
        ChatSlideProbe.shared.listMarkSink = nil
        marks = []
        if let busyObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), busyObserver, .commonModes)
            self.busyObserver = nil
        }
        let chrome = ScrollChromeCounts.finish()
        let report = keptHitches.finish()
        guard frames > 10 || report.total > 0 else { return }
        let contextAtEnd = ScrollPerfContext.snapshot(now: CACurrentMediaTime())
        let context = ScrollPerfContext.describe(from: contextAtStart ?? contextAtEnd, to: contextAtEnd)
        let busySummary: String = {
            guard !busySamples.isEmpty else { return "" }
            let sorted = busySamples.sorted()
            let med = sorted[sorted.count / 2]
            let p90 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.90))]
            let mx = sorted[sorted.count - 1]
            return String(format: " busyMed=%.1f busyP90=%.1f busyMax=%.1f", med, p90, mx)
        }()
        let line = String(format: "[LISTPERF] %@ frames=%d hitches=%d overBudget=%d lostMs=%.0f worstMs=%.1f restLate=%d startMs=%.0f hz=%.0f%@ %@ %@ %@ %@ scroll=%.6f lateKept=%d lateOmitted=%d",
                          path, frames, hitches, overBudget, lostMs, worstMs, restLate, startMs, interval > 0 ? 1 / interval : 0, busySummary, ledger.summary(), context, extra?() ?? "", chrome,
                          beganAt, report.entries.count, report.omitted)
        log?("LOG: " + line)
        // Also kept in the perf journal, which an agent can read from a phone (16 November 2026).
        PerfJournal.append(report.entries + [PerfJournal.Entry(time: Date(), line: line)])
        writeRing()
    }

    /// Times each commit while a gesture is measured, as `HostLayoutTimer` does: enabled, the
    /// link's actions run only in the updates that happen anyway.
    private func watchCommits(_ on: Bool) {
        // UIUpdateLink does not exist on Mac Catalyst: there the commit goes untimed.
        #if !targetEnvironment(macCatalyst)
        guard #available(iOS 18.0, *) else { return }
        (commitLink as? UIUpdateLink)?.isEnabled = false
        commitLink = nil
        commitMs = 0
        commitStartedAt = 0
        commitEndedAt = 0
        nextFolds = []
        guard on, let scrollView else { return }
        let made = UIUpdateLink(view: scrollView)
        made.addAction(to: .beforeCATransactionCommit) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.commitStartedAt = CACurrentMediaTime() }
        }
        made.addAction(to: .afterCATransactionCommit) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.commitStartedAt > 0 else { return }
                let ended = CACurrentMediaTime()
                self.commitMs += (ended - self.commitStartedAt) * 1000
                self.commitStartedAt = 0
                self.commitEndedAt = ended
            }
        }
        made.isEnabled = true
        commitLink = made
        #endif
    }

    /// Record both endpoints and preserve all flags, including overlapping UIKit states.
    private static func phase(of scrollView: UIScrollView) -> ScrollHitchPhase {
        ScrollHitchPhase(tracking: scrollView.isTracking, dragging: scrollView.isDragging,
                         decelerating: scrollView.isDecelerating)
    }

    /// The gesture's ring as CSV, formatted and written off the main thread. The first line
    /// pairs the media clock with the wall clock, to place the frames against an Instruments
    /// trace.
    private func writeRing() {
        guard Self.recordsRing, ringCount > 0 else { return }
        let samples = Array(ring.prefix(ringCount))
        ringCount = 0
        let header = String(format: "# media=%.6f wall=%.6f path=%@\ncallback,timestamp,target,offset,shownOffset,busyMs,sleptAt,layouts,attaches,phase\n",
                            CACurrentMediaTime(), Date().timeIntervalSince1970, path)
        let name = String(format: "%@-%.0f.csv", path, Date().timeIntervalSince1970 * 1000)
        DispatchQueue.global(qos: .utility).async {
            var csv = header
            csv.reserveCapacity(header.utf8.count + samples.count * 96)
            for sample in samples {
                csv += String(format: "%.6f,%.6f,%.6f,%.2f,%.2f,%.2f,%.6f,%d,%d,%d\n", sample.callback, sample.timestamp, sample.target,
                              sample.offset, sample.shownOffset, sample.busyMs, sample.sleptAt, sample.layouts, sample.attaches,
                              Int(sample.phase))
            }
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("frame-rings")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? csv.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }
}
#endif

/// A row at its ideal height for the width, at the top of the frame the list gives it.
/// Asked without a height (the list measuring), it answers the row's ideal height; given
/// a frame, it fills it and pins the row to its top, so a row that grew by itself keeps
/// its top in place until the list lays it out again.
private struct NativeChatListRowLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let width = proposal.width, width.isFinite,
           let height = proposal.height, height.isFinite, height < 1_000_000 {
            return CGSize(width: width, height: height)
        }
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal.width
        if let height = proposal.height, height.isFinite, height < 1_000_000 {
            return CGSize(width: width, height: height)
        }
        return CGSize(width: width, height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let row = subviews.first else { return }
        row.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// The chat's tap puts the keyboard away, except on text (a selection) and pages.
@MainActor
private final class NativeChatListTapFilter: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var current = touch.view
        while let view = current {
            if view is UITextField || view is UITextView || view is WKWebView { return false }
            current = view.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Owns `NativeChatListScroller` as a `UIViewController` so UIKit queries
/// `contentScrollView(for:)` directly and `setContentScrollView(nil, for: .all)` can
/// suppress the iOS 26/27 `BackdropView` scroll pocket under the navigation chrome.
@MainActor
final class NativeChatListController: UIViewController {
    let scroller = NativeChatListScroller()

    override func loadView() {
        view = scroller
        setContentScrollView(nil, for: .all)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setContentScrollView(nil, for: .all)
    }

    override func contentScrollView(for edge: NSDirectionalRectEdge) -> UIScrollView? {
        nil
    }
}

/// The owned list in SwiftUI.
struct NativeChatList: UIViewControllerRepresentable {
    var content: NativeChatListScroller.Content
    let handle: NativeChatListHandle

    func makeUIViewController(context: Context) -> NativeChatListController {
        let controller = NativeChatListController()
        controller.scroller.handle = handle
        handle.scroller = controller.scroller
        controller.scroller.update(content(in: context))
        return controller
    }

    func updateUIViewController(_ controller: NativeChatListController, context: Context) {
        controller.scroller.handle = handle
        handle.scroller = controller.scroller
        controller.scroller.update(content(in: context))
    }

    private func content(in context: Context) -> NativeChatListScroller.Content {
        var content = self.content
        content.environment = context.environment
        return content
    }
}

/// A screen holding chat lists is about to change parent (`ChatOwnLayer`'s cover going up or
/// down): `moveOnlyNearRows`. Every row in a list's view tree joined the window in that one
/// commit and laid out its markdown, 372-1,605 ms on Peter's Duo (18 November 2026).
@MainActor
public enum NativeChatListMoves {
    private static var restoreWork: DispatchWorkItem?

    /// The lists inside `view` keep only their on-screen rows in the tree for the move.
    @discardableResult
    public static func prepare(within view: UIView) -> Int {
        restoreWork?.cancel()
        var taken = 0
        for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
            taken += list.prepareForMove()
        }
        return taken
    }

    /// The lists inside `view` detach off-screen, hidden, and mega-layer rows while their
    /// tab is hidden so parked chats never retain thousands of layers behind Home.
    @discardableResult
    public static func prepareForTabHide(within view: UIView) -> Int {
        restoreWork?.cancel()
        var taken = 0
        for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
            taken += list.prepareForTabHide()
        }
        return taken
    }

    /// The rows the lists inside `view` hold in their view trees, and how many are hidden,
    /// for the `[MOVE]` line (debug builds).
    public static func census(within view: UIView) -> (lists: Int, rows: Int, hidden: Int) {
        guard !DebugProbes.off else { return (0, 0, 0) }
        var lists = 0, rows = 0, hidden = 0
        for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
            let tree = list.rowsInTree
            lists += 1; rows += tree.total; hidden += tree.hidden
        }
        return (lists, rows, hidden)
    }

    /// Detaches all rows from every chat list inside a hidden or parked screen
    /// so Core Animation releases `CGDrawingLayer` backing bitmaps immediately.
    @discardableResult
    public static func parkHidden(within view: UIView) -> Int {
        restoreWork?.cancel()
        var taken = 0
        for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
            taken += list.parkWhileHidden(unmountOffScreen: true)
        }
        return taken
    }

    /// Re-enables row attachment on every chat list inside a screen that is
    /// returning from parked/hidden state.
    public static func unpark(within view: UIView, restoreSoon: Bool = false) {
        restoreWork?.cancel()
        for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
            list.unparkFromHidden(restoreSoon: restoreSoon)
        }
        if restoreSoon {
            Self.restoreSoon(within: view)
        }
    }

    /// Trims all live chat lists when iOS backgrounds the app or signals memory pressure.
    static func trimAllForMemoryPressure(reason: NativeChatMemoryTrim.Reason) {
        restoreWork?.cancel()
        for list in NativeChatListScroller.live.allObjects {
            list.trimForMemoryPressure(reason: reason)
        }
    }

    /// The lists inside `view` start bringing their other rows back now, a few a frame
    /// (`parkedCoverDropsFarRows`: the parked cover shown again or taken down).
    public static func restoreNow(within view: UIView) {
        for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
            list.unparkFromHidden(restoreSoon: false)
            list.restoreAfterMove()
        }
    }

    /// Half a second after the move (cancelled by another move first), the lists inside
    /// `view` bring their other rows back a few a frame.
    public static func restoreSoon(within view: UIView) {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak view] in
            guard let view else { return }
            for list in NativeChatListScroller.live.allObjects where list.isDescendant(of: view) {
                list.restoreAfterMove()
            }
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
#endif

/// Bounded Core Animation subtree layer-count guard (walks at most `limit + 1` nodes, O(1)).
/// Used by off-tab / parking helpers (`prepareForTabHide`) to detect mega-layer rows without
/// evicting active-chat rows mid-scroll.
public enum NativeChatLayerBudget {
    public static let heavyRowLimit = 80

    public static func exceedsLimit(_ layer: CALayer, limit: Int = heavyRowLimit) -> Bool {
        var count = 0
        var stack: [CALayer] = [layer]
        while let current = stack.popLast() {
            count += 1
            if count > limit { return true }
            if let subs = current.sublayers, !subs.isEmpty {
                stack.append(contentsOf: subs)
            }
        }
        return false
    }
}

/// Active-scroll held-row policy (`holdPassedRows`). Tall / multi-table rows stay hidden
/// in-place while within `heldRowsCap` so scroll-back only flips `isHidden = false` (<1 ms)
/// instead of re-attaching and re-uploading `CGDrawingLayer` bitmaps (73.5 ms hitch on iPhone 12, B1).
/// Off-tab and background memory is reclaimed by `parkWhileHidden` and `trimForMemoryPressure`.
public enum NativeChatHeldRowPolicy {
    public static let heldRowsCap = 16
    public static let heldRowsSlack = 8

    public static func shouldHideInPlace(hidesInPlace: Bool) -> Bool {
        hidesInPlace
    }

    public static func excessCount(hiddenCount: Int, cap: Int = heldRowsCap, slack: Int = 0) -> Int {
        guard hiddenCount > cap + slack else { return 0 }
        return hiddenCount - cap
    }
}

/// Deferred off-screen row unmounting policy for parked chats (`obs_mxewyth6_8bd9cad4`).
/// Detaching views (`detachFromTree`) stays synchronous on tab switch so Core Animation drops
/// `CGDrawingLayer` bitmaps immediately; tearing down off-screen `UIHostingController`s runs
/// in short, time-budgeted ticks while parked so switching away from a heavy chat never stalls
/// `viewDidDisappear` (logged ~676 ms synchronously in `train_10315`).
/// Background and memory-warning trims keep synchronous unmount so memory drops before suspension.
public enum NativeChatParkedUnmountPolicy {
    public enum Trigger: Equatable, Sendable {
        case tabPark
        case background
        case memoryWarning
    }

    public static let parkMarginRows = 4
    public static let backgroundMarginRows = 2
    public static let memoryWarningMarginRows = 1
    /// Wait briefly after tab switch so the destination tab's transition and first frames settle.
    public static let initialDelaySeconds: TimeInterval = 0.25
    /// Spacing between deferred unmount batches while parked (avoids fighting Home scroll frames).
    public static let tickIntervalSeconds: TimeInterval = 0.05
    /// Hard cap on hosting controllers destroyed in a single deferred tick.
    public static let maxHostsPerTick = 2
    /// Soft main-thread time budget per deferred tick (at least 1 host always drains per tick).
    public static let tickBudgetSeconds: CFTimeInterval = 0.002

    /// Yields deferred host teardown while the user is actively scrolling Home or sliding a panel
    /// so parked chats never drop 120 Hz frames on another tab.
    public static func shouldYieldForInteraction(isHoldingScrollOrSlide: Bool) -> Bool {
        isHoldingScrollOrSlide
    }

    public static func shouldDeferUnmount(for trigger: Trigger) -> Bool {
        trigger == .tabPark
    }

    public static func keepMarginRows(for trigger: Trigger) -> Int {
        switch trigger {
        case .tabPark: return parkMarginRows
        case .background: return backgroundMarginRows
        case .memoryWarning: return memoryWarningMarginRows
        }
    }

    /// Returns whether a deferred unmount tick should continue draining after `unmountedCount`
    /// hosts have already been torn down in `elapsedSeconds`. Always allows at least 1 host per
    /// tick for guaranteed forward progress.
    public static func shouldContinueTick(unmountedCount: Int, elapsedSeconds: CFTimeInterval) -> Bool {
        if unmountedCount == 0 { return true }
        return unmountedCount < maxHostsPerTick && elapsedSeconds < tickBudgetSeconds
    }
}
