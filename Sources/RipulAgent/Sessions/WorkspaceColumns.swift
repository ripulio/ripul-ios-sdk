#if os(iOS)
import Observation
import QuartzCore
import SwiftUI
import UIKit

/// Widths are in points of usable container space, independent of device idiom.
public enum WorkspaceColumns {
    public static let sessionAndChatMinimum: CGFloat = 800
    public static let appSidebarMinimum: CGFloat = 1120
    /// Width at which a sidebar stops floating over content and locks beside
    /// it. Lower than `appSidebarMinimum` on purpose: that one also has to fit
    /// an 800pt session-and-chat split, whereas locking a ~281pt sidebar only
    /// needs a usable content column after it. 820 pins an 11-inch iPad in
    /// portrait (834pt), which is where the platform's own apps pin.
    public static let sidebarTileMinimum: CGFloat = 820
    // Measured after the app sidebar. Even a 480pt metadata pane leaves 800pt
    // for the session list and chat, so the fourth column cannot hide either.
    public static let metadataMinimum: CGFloat = 1280

    /// The app shell needs breakpoint decisions, not every intermediate pixel.
    /// Equatable geometry observation keeps live resizing out of its large body;
    /// the child layout still receives the actual, continuous size proposal.
    public struct NavigationSpace: Equatable {
        public let supportsSessionSplit: Bool
        public let supportsSidebar: Bool
        /// The sidebar should sit beside content rather than over it.
        public let tilesSidebar: Bool

        public init(width: CGFloat) {
            supportsSessionSplit = width >= sessionAndChatMinimum
            supportsSidebar = width >= appSidebarMinimum
            tilesSidebar = width >= sidebarTileMinimum
        }
    }

    public static func pinsAppSidebar(width: CGFloat) -> Bool {
        width >= appSidebarMinimum
    }

    public static func tilesSidebar(width: CGFloat) -> Bool {
        width >= sidebarTileMinimum
    }

    public static func appSidebarWidth(regularWidth: CGFloat, isPinned: Bool) -> CGFloat {
        isPinned ? regularWidth * 0.70 : regularWidth
    }

    public static func showsSessionAndChat(width: CGFloat, hasActiveChat: Bool) -> Bool {
        hasActiveChat && width >= sessionAndChatMinimum
    }

    public static func sessionListWidth(in width: CGFloat, preferred: CGFloat? = nil) -> CGFloat {
        // Automatic sizing stops at 460pt; a dragged divider may widen the list
        // as far as the chat allows, which must stay usable (420pt, even at 800pt).
        let wanted = preferred.map { max(380, $0) } ?? min(460, max(380, width * 0.40))
        return min(max(380, width - 420), wanted)
    }

    public static func showsMetadata(width: CGFloat, hasActiveChat: Bool) -> Bool {
        hasActiveChat && width >= metadataMinimum
    }

    /// Estimates the horizontal safe-area inset for a phone turning from portrait
    /// to landscape before that pose has been measured once. On Face ID iPhones the
    /// top notch/island inset (`>= 40 pt`) rotates to the side and iOS reserves the
    /// same strip on both horizontal edges (`2 * topSafe`: 94 pt on iPhone 12,
    /// 118 pt on 15 Pro Max, 124 pt on 17 Pro Max). Returns `nil` for non-phone
    /// widths (such as the open Duo, `min(951, 669) == 669 >= 500`) or when not
    /// turning portrait -> landscape.
    public static func estimatedLandscapeHorizontalInset(
        from current: CGSize,
        to new: CGSize,
        portraitTopSafeArea: CGFloat
    ) -> CGFloat? {
        guard current.height > current.width,
              new.width > new.height,
              min(new.width, new.height) < 500,
              portraitTopSafeArea >= 40 else { return nil }
        return (portraitTopSafeArea * 2).rounded()
    }
}

/// Set by a host that shows the open chat on a layer of its own (the Ripul app's
/// `ChatOwnLayer`): while it does, a chat resting over the session list leaves the list
/// out of the view tree, not just unseen. Layers at opacity 0 still cost the render server
/// (16 November 2026). The list is built again as a swipe back starts to reveal it.
@MainActor
@Observable
public final class RipulChatLayerState {
    public static let shared = RipulChatLayerState()
    public var chatOnOwnLayer = false
    /// An opening chat is being laid out just in from the edge before its slide starts
    /// (`buildsChatBeforeOpen`).
    public var buildingChatBeforeOpen = false
    /// Opening a chat lays it out first, out of sight, and slides it in two frames later, as a
    /// UIKit push does, so its first layout is not on the slide's first frames. Set by the host.
    public nonisolated(unsafe) static var buildsChatBeforeOpen = false
    /// Set once by the host at launch, before the screen is built: the session list is
    /// hosted so that it can leave the window while a chat covers it and come back as it
    /// was (`DetachableHost`). Taking it out of the tree instead rebuilt it on every
    /// uncover: 262-334 ms of main thread on the Duo, up to 2 s (16 November 2026).
    public nonisolated(unsafe) static var detachesList = false
    /// The covered list is hidden in the window rather than taken out of it. Taken out, a
    /// swipe back put it back in the window and SwiftUI updated its whole view graph on the
    /// swipe's first frame: one frame about 100 ms late on every back swipe on the 15 Pro Max
    /// (96 ms of main thread, 17 November 2026). Hidden, nothing of it is drawn either, and the
    /// worst back-swipe frame measured 69 ms against 100. Set by the host; read whenever the
    /// list is covered or shown.
    public nonisolated(unsafe) static var hidesDetachedList = false
    /// A finger landing on the left edge over a chat shows the covered list at once, before the
    /// swipe back has moved far enough to begin (`ReservedEdgeSwipeView.onEdgeTouch`), so the
    /// frame that shows it again (55-75 ms on the 15 Pro Max, 17 November 2026) comes before
    /// the first frame that moves. Set by the host.
    public nonisolated(unsafe) static var showsListOnEdgeTouch = false
    /// The covered list's hosting controller takes a new root view only while the list is at
    /// rest and shown, not on every render of the screen (each slide frame). Set by the host.
    public nonisolated(unsafe) static var listRootAtRest = false
    /// The session list's rows as last arranged, top to bottom (the first 40). `DetachableHost`
    /// keeps them with the list's picture, so a tap on the picture is let through to the live
    /// list only if the rows stand as the picture showed them (a wrong chat is worse than a
    /// lost tap). The store's revisions moved in every 10 s in a chat with agents working, and
    /// dropped 4 taps of 4 (17 November 2026); the rows themselves move far less.
    public nonisolated(unsafe) static var arrangedRowIds: [String] = []
    /// An open is in flight, from the tap to its end (`RipulSessionListModel.openSession`).
    public nonisolated(unsafe) static var openingChat = false
    /// The covered session list's host is hidden or out of the window (`DetachableHost`):
    /// nothing of the list can be seen. For the journal's counts of work done while covered.
    public nonisolated(unsafe) static var listHostHidden = false
    /// The same, observed: the list reads it (`coveredListIdle`) and counts itself unseen
    /// while it is set, and catches up once as it clears.
    public var listHidden = false

    /// Sets both forms of the list host's hidden state.
    static func setListHostHidden(_ hidden: Bool) {
        listHostHidden = hidden
        if shared.listHidden != hidden { shared.listHidden = hidden }
    }

    /// Whether `ChatOwnLayer` is keeping the Agent chat/list host hidden (parked behind
    /// another tab, or kept covered while another tab is active). `NativeChatListScroller`
    /// pauses layout and follow glides while true so background streaming never triggers
    /// `MDMEASURE`/`MDLAYOUT` stalls on the main thread during Home scrolling.
    public nonisolated(unsafe) static var isChatHostHidden = false
    public static let chatHostHiddenChanged = Notification.Name("RipulChatLayerState.chatHostHiddenChanged")

    @MainActor
    public static func setChatHostHidden(_ hidden: Bool) {
        guard isChatHostHidden != hidden else { return }
        isChatHostHidden = hidden
        NotificationCenter.default.post(name: chatHostHiddenChanged, object: nil)
    }
    /// When a finger resting on the list laid the chat out (`ChatRestPrebuild`).
    @ObservationIgnored public var chatPrebuiltAt: CFTimeInterval?
}

/// A finger resting still on the session list lays the chat out just in from the edge, out of
/// sight, before any tap (`NativeChatPerformance.prebuildChatOnRest`), so the open slide's
/// first frame has no new layers for the render server to prepare (about 38 ms of it on the
/// 15 Pro Max, 17 November 2026). Never while the list moves; put back once nothing opened.
@MainActor
enum ChatRestPrebuild {
    static func begin() {
        guard NativeChatPerformance.isEnabled(.prebuildChatOnRest), !RipulChatLayerState.openingChat else { return }
        let state = RipulChatLayerState.shared
        guard !state.buildingChatBeforeOpen else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { state.buildingChatBeforeOpen = true }
        state.chatPrebuiltAt = CACurrentMediaTime()
        #if DEBUG
        PerfJournal.appendMeasurement(String(format: "[PREBUILD] laid out on rest %.4f", CACurrentMediaTime()))
        #endif
    }

    /// The finger has lifted or moved: back out of the edge once no open is in flight and the
    /// list is still, so the put back never lands on a fling's frames.
    static func release(scroll: UIScrollView?) {
        let liftedAt = CACurrentMediaTime()
        func check() {
            let state = RipulChatLayerState.shared
            // Gone already: the chat slid in, or something else put it back.
            guard state.buildingChatBeforeOpen else { return }
            let moving = scroll.map { $0.isDragging || $0.isDecelerating } ?? false
            if RipulChatLayerState.openingChat || moving || CACurrentMediaTime() - liftedAt < 0.3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { check() }
                return
            }
            state.chatPrebuiltAt = nil
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { state.buildingChatBeforeOpen = false }
            #if DEBUG
            PerfJournal.appendMeasurement(String(format: "[PREBUILD] put back %.4f", CACurrentMediaTime()))
            #endif
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { check() }
    }

    /// Watches the list's touches and takes none of them: one finger still for 45 ms, not on
    /// a moving list, is a rest.
    final class Spy: UIGestureRecognizer {
        private var start: CGPoint = .zero
        private var pending: DispatchWorkItem?
        private var fired = false
        private weak var scroll: UIScrollView?

        init() {
            super.init(target: nil, action: nil)
            name = "ChatRestPrebuild.spy"
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard NativeChatPerformance.isEnabled(.prebuildChatOnRest), touches.count == 1,
                  (event.allTouches?.count ?? 1) == 1, let touch = touches.first else {
                finish()
                return
            }
            var view = touch.view
            while let v = view, !(v is UIScrollView) { view = v.superview }
            scroll = view as? UIScrollView
            // A touch that stops a fling is not a tap on a row.
            if let scroll, scroll.isDragging || scroll.isDecelerating {
                finish()
                return
            }
            start = touch.location(in: self.view)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.state == .possible else { return }
                self.fired = true
                ChatRestPrebuild.begin()
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: work)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let touch = touches.first else { return }
            let p = touch.location(in: view)
            if hypot(p.x - start.x, p.y - start.y) > 6 { finish() }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish() }

        private func finish() {
            pending?.cancel()
            pending = nil
            if fired { ChatRestPrebuild.release(scroll: scroll) }
            fired = false
            if state == .possible { state = .failed }
        }

        override func reset() {
            pending?.cancel()
            pending = nil
            fired = false
        }
    }
}

/// A view in a hosting controller of its own whose view leaves the window while `detached`,
/// keeping its SwiftUI state and models: the session list under a chat on its own layer.
/// The controller stays the container's child throughout; only its view is removed, so
/// nothing of the list is drawn and nothing of it is rebuilt when it comes back.
struct DetachableHost<Content: View>: UIViewControllerRepresentable {
    let detached: Bool
    /// The list is showing and at rest (no swipe carrying the chat off it).
    var settled: Bool = true
    /// The width the list is laid out at. A new one, or a new text size, reaches the list even
    /// while a chat covers it (`Container.setLayout`).
    var width: CGFloat = 0
    let content: Content

    final class Container: UIViewController {
        /// What the list's rows are laid out for: its width (compact rows under 400 pt) and the
        /// text size.
        struct Layout: Equatable {
            var width: CGFloat
            var textSize: DynamicTypeSize
        }
        /// Tells the container a finger has landed on it (`chatLayerListLiveWhenQuiet`).
        final class TouchView: UIView {
            /// Says whether this touch is kept from the list (`true`): one on the list's picture
            /// after its rows have moved.
            var touched: ((CGPoint) -> Bool)?
            /// The touch kept from the list, by its event's time: UIKit hit-tests one touch more
            /// than once, and every one of them must land on the same view.
            private var keptFrom: TimeInterval?
            override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                // The live list back before the hit test runs, so the touch reaches its row.
                if let event, event.type == .touches {
                    if keptFrom == event.timestamp { return self }
                    if touched?(point) == true {
                        keptFrom = event.timestamp
                        return self
                    }
                }
                return super.hitTest(point, with: event)
            }
        }

        override func loadView() {
            let view = TouchView()
            // A finger on the list while its picture shows brings the live list back at once, so
            // the touch reaches its row. The picture takes no touches: a tap on a chat in the
            // second after a swipe back opened nothing (0 of 3 at 0.3 s and at 0.6 s after the
            // finger lifted, 1 of 3 at 1.0 s; the 15 Pro Max, 17 November 2026).
            view.touched = { [weak self] point in
                guard let self else { return false }
                #if DEBUG
                PerfJournal.appendMeasurement(String(format: "[LISTLIVE] touched picture=%@ hidden=%@ %.4f",
                                          self.pictureShowing ? "y" : "n", self.host.view.isHidden ? "y" : "n",
                                          CACurrentMediaTime()))
                #endif
                guard self.pictureShowing else { return false }
                self.pendingLive?.cancel()
                self.pendingLive = nil
                self.goLive()
                // Its catch-up now, before the hit test picks a row: applied a frame later, the
                // rows changed under the finger and the tap was dropped (1 of 3 taps 0.2 s after
                // a landing opened their chat).
                self.host.view.setNeedsLayout()
                self.host.view.layoutIfNeeded()
                // Through only if the chat under the finger is the one the picture showed there:
                // the finger's row comes before the first row that changed. A row's place among
                // the list's items is never earlier than its place among the chats (a family's
                // "more" row only adds items), so a row before the first change shows the same
                // chat. Otherwise this touch goes to no row (a wrong chat is worse than a lost tap).
                let held = !self.fingerRowUnchanged(at: point)
                #if DEBUG
                if held { PerfJournal.appendMeasurement("[LISTLIVE] tap kept from the list: the row under the finger changed") }
                #endif
                return held
            }
            view.addGestureRecognizer(ChatRestPrebuild.Spy())
            self.view = view
        }

        let host: UIHostingController<AnyView> = {
            let host = TimedHostingController(rootView: AnyView(EmptyView()))
            host.timerName = "list"
            return host
        }()

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            host.view.backgroundColor = .clear
            host.sizingOptions = []
            // The screen places the list below its bar itself: the hosting controller's own
            // safe area added the window's top inset again, a band of about 85 pt over the
            // list on the Duo (16 November 2026).
            host.safeAreaRegions = []
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }

        private var pendingDetach: DispatchWorkItem?

        /// `NativeChatPerformance.chatLayerListPicture`: a picture of the list taken as it
        /// hides, shown in its place when a swipe back reveals it, and the live list shown
        /// again only once it is at rest. Showing the hidden list again on the swipe's first
        /// frame cost 55-75 ms of main thread on the 15 Pro Max (the list catching up on
        /// everything that changed while it was hidden, 33-42 ms after 1 s hidden; about 690
        /// layers back in the tree), the one late frame of every back swipe (17 November 2026).
        private var picture: UIView?
        private var pictureSize: CGSize = .zero
        private var pictureShowing = false
        /// The list's rows when its picture was taken (`RipulChatLayerState.arrangedRowIds`).
        private var pictureRowIds: [String]?

        private var picturesOn: Bool {
            RipulChatLayerState.hidesDetachedList && NativeChatPerformance.isEnabled(.chatLayerListPicture)
        }

        /// Back in the window at once; out of it only once the chat has slid back over it.
        /// A cancelled swipe back sets the chat's resting offset at once while the chat is
        /// still springing home, and the list taken out then left the uncovered part of the
        /// screen black until the chat got there (Peter, 16 November 2026). The wait outlasts
        /// the slide's spring (`chatSlideSpring`, response 0.45).
        /// The newest content, kept while the list is covered or being revealed
        /// (`RipulChatLayerState.listRootAtRest`) and given to the list once it is at rest.
        private var pendingRoot: AnyView?
        private var hasRoot = false
        /// The newest layout the list was given (`setLayout`).
        private var latestLayout: Layout?
        /// The list's layout changed while a chat covered it: the newest root is taken under the
        /// chat once the screen has settled, before the list's picture (`setDetached`), or as a
        /// reveal starts if that comes first.
        private var takesNewestRoot = false
        /// The list's layout changed while it was on screen holding its root (a reveal): the next
        /// root is taken at once.
        private var takesNextRoot = false

        /// The list's width and text size, given before each root. Held until the list was at
        /// rest, a turn of the phone under a chat left it with the split's compact rows: its
        /// picture and the back slide showed them, and it redrew larger once it landed. A root
        /// taken as the turn happened carried the screen mid-turn instead, its top clearance read
        /// while the chat moved onto its layer: some of the time the list came back too high and
        /// dropped into place (Peter's Duo, 22 November 2026). So under the chat the newest root
        /// is taken once the screen has settled.
        func setLayout(_ layout: Layout, covered: Bool) {
            guard layout != latestLayout else { return }
            let first = latestLayout == nil
            latestLayout = layout
            guard !first, hasRoot else { return }
            if covered || pictureShowing || pendingDetach != nil || host.view.isHidden {
                showToLayOut(layout)
                takesNewestRoot = true
            } else {
                takesNextRoot = true
            }
        }

        /// The list's content, as each render of the screen makes it. Every render (each frame
        /// of a slide, every change while a chat covers the list) gave the list a new root view
        /// with the screen's whole environment, and SwiftUI compared all of it again. With
        /// `listRootAtRest`, only the list at rest takes a new one; its rows follow their models
        /// directly throughout, and the rest arrives as it lands.
        func setRoot(_ root: AnyView, settled: Bool) {
            // With `chatLayerListPictureHold`, the list's picture stays up through the landing:
            // the new content waits for the live list's return too (`goLive`), so neither lands
            // on the frame where the bars switch to the list.
            let held = pictureShowing && NativeChatPerformance.isEnabled(.chatLayerListPictureHold)
            if RipulChatLayerState.listRootAtRest, hasRoot, !settled || held, !takesNextRoot {
                pendingRoot = root
                return
            }
            takesNextRoot = false
            takesNewestRoot = false
            pendingRoot = nil
            hasRoot = true
            host.rootView = root
        }

        /// The newest root held while the list was covered (`takesNewestRoot`).
        private func takeNewestRoot(_ when: String) {
            takesNewestRoot = false
            #if DEBUG
            PerfJournal.appendMeasurement(String(format: "[LISTLIVE] newest root %@ %@ %.4f", when,
                                                 pendingRoot == nil ? "none" : "taken", CACurrentMediaTime()))
            #endif
            guard let newest = pendingRoot else { return }
            pendingRoot = nil
            host.rootView = newest
        }

        /// A covered or revealing list given a new layout: its picture showed the old one, so it
        /// goes, and a hidden list is shown under the chat to lay out again. Covered, the
        /// `setDetached` that follows hides it again, with a new picture, once that has drawn.
        private func showToLayOut(_ layout: Layout) {
            let hidden = host.view.isHidden
            guard picture != nil || hidden || pendingDetach != nil else { return }
            #if DEBUG
            PerfJournal.appendMeasurement(String(format: "[LISTLIVE] relaid %@ width=%.0f picture=%@ hidden=%@ %.4f",
                                                 pictureShowing ? "revealing" : "covered", layout.width,
                                                 picture == nil ? "n" : "y", hidden ? "y" : "n", CACurrentMediaTime()))
            #endif
            dropPicture()
            pendingDetach?.cancel()
            pendingDetach = nil
            if hidden {
                // Seen again before the new content lands, so that render is the catch-up too.
                RipulChatLayerState.setListHostHidden(false)
                host.view.isHidden = false
            }
        }

        func setDetached(_ detached: Bool, settled: Bool) {
            if detached {
                if pictureShowing {
                    // A swipe given up: the picture goes; the live list never left its hiding.
                    picture?.isHidden = true
                    pictureShowing = false
                }
                pendingLive?.cancel()
                pendingLive = nil
                let hides = RipulChatLayerState.hidesDetachedList
                guard pendingDetach == nil, hides ? !host.view.isHidden : host.view.superview != nil else { return }
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingDetach = nil
                    guard self.takesNewestRoot else { return self.hide(hides) }
                    // A new layout under the chat: the newest root first, and the list hidden,
                    // with its picture, once that has drawn.
                    self.takeNewestRoot("before picture")
                    let hide = DispatchWorkItem { [weak self] in
                        self?.pendingDetach = nil
                        self?.hide(hides)
                    }
                    self.pendingDetach = hide
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: hide)
                }
                pendingDetach = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            } else {
                pendingDetach?.cancel()
                pendingDetach = nil
                if takesNewestRoot {
                    // Revealed before the newest root was taken under the chat: now, and no
                    // picture of the old one.
                    dropPicture()
                    takeNewestRoot("on reveal")
                }
                if host.view.isHidden, picturesOn, let picture, pictureSize == view.bounds.size {
                    // The picture now, the live list once nothing moves.
                    if !pictureShowing {
                        picture.isHidden = false
                        pictureShowing = true
                    }
                    if settled {
                        #if DEBUG
                        if pendingLive == nil {
                            PerfJournal.appendMeasurement(String(format: "[LISTLIVE] settled %.4f", CACurrentMediaTime()))
                        }
                        #endif
                        if NativeChatPerformance.isEnabled(.chatLayerListPictureHold) {
                            // Not on the landing's frame, where the bars switch to the list:
                            // once that switch (the slide spring, 0.45 s) has finished.
                            goLiveLater()
                        } else {
                            goLive()
                        }
                    }
                    return
                }
                dropPicture()
                RipulChatLayerState.setListHostHidden(false)
                if host.view.isHidden { host.view.isHidden = false }
                if host.view.superview == nil {
                    host.view.frame = view.bounds
                    view.addSubview(host.view)
                }
            }
        }

        /// Out of sight under the chat that has landed over it.
        private func hide(_ hides: Bool) {
            if hides {
                // Taken now, as the chat has landed over it: the frame is already drawn.
                if picturesOn { takePicture() }
                host.view.isHidden = true
            } else {
                host.view.removeFromSuperview()
            }
            RipulChatLayerState.setListHostHidden(true)
        }

        private func fingerRowUnchanged(at point: CGPoint) -> Bool {
            guard let before = pictureRowIds else { return true }
            let now = RipulChatLayerState.arrangedRowIds
            let shared = min(before.count, now.count)
            // No row changed: every place is before the first change (the frames still decide).
            let unchanged = before.count == now.count && before == now
            let firstChange = unchanged ? Int.max : ((0..<shared).first(where: { before[$0] != now[$0] }) ?? shared)
            guard let list = Self.collectionView(in: host.view),
                  let path = list.indexPathForItem(at: view.convert(point, to: list)),
                  let frame = list.layoutAttributesForItem(at: path)?.frame else { return false }
            let place = Self.place(of: path, in: list)
            // Where the picture showed that row: a row above it that grew or shrank (a preview
            // wrapping differently) puts another row under the finger with the same ids.
            guard let shown = pictureRowFrames[place] else { return false }
            let live = list.convert(frame, to: view)
            guard abs(live.minY - shown.minY) <= 2, abs(live.height - shown.height) <= 2 else { return false }
            return place < firstChange
        }

        private static func place(of path: IndexPath, in list: UICollectionView) -> Int {
            (0..<path.section).reduce(0) { $0 + list.numberOfItems(inSection: $1) } + path.item
        }

        /// The visible rows' frames in this view when the picture was taken, by their place among
        /// the list's items: read from the collection view, not its accessibility (no stall).
        private var pictureRowFrames: [Int: CGRect] = [:]

        private func notePictureRowFrames() {
            pictureRowFrames = [:]
            guard let list = Self.collectionView(in: host.view) else { return }
            for path in list.indexPathsForVisibleItems {
                guard let frame = list.layoutAttributesForItem(at: path)?.frame else { continue }
                pictureRowFrames[Self.place(of: path, in: list)] = list.convert(frame, to: view)
            }
        }

        private static func collectionView(in view: UIView) -> UICollectionView? {
            if let list = view as? UICollectionView { return list }
            for sub in view.subviews { if let found = collectionView(in: sub) { return found } }
            return nil
        }

        private func takePicture() {
            dropPicture()
            guard host.view.window != nil, host.view.superview === view,
                  let shot = host.view.snapshotView(afterScreenUpdates: false) else { return }
            shot.frame = host.view.frame
            shot.isUserInteractionEnabled = false
            // Hidden while the chat covers the list: nothing of it is drawn until a reveal.
            shot.isHidden = true
            view.addSubview(shot)
            picture = shot
            pictureSize = view.bounds.size
            pictureRowIds = RipulChatLayerState.arrangedRowIds
            notePictureRowFrames()
        }

        private var pendingLive: DispatchWorkItem?

        private func goLiveLater() {
            guard pendingLive == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingLive = nil
                if self.pictureShowing { self.goLive() }
            }
            pendingLive = work
            // When nothing moves, not on the landing (`chatLayerListLiveWhenQuiet`); a touch on
            // the list brings it back at once (`TouchView`).
            let wait = NativeChatPerformance.isEnabled(.chatLayerListLiveWhenQuiet) ? 1.2 : 0.5
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
        }

        private func dropPicture() {
            pendingLive?.cancel()
            pendingLive = nil
            picture?.removeFromSuperview()
            picture = nil
            pictureShowing = false
        }

        /// The live list under the picture, then the picture away once the list has drawn: a
        /// short fade, in case its rows changed while it was hidden.
        private func goLive() {
            guard let shot = picture else { return }
            #if DEBUG
            PerfJournal.appendMeasurement(String(format: "[LISTLIVE] live %.4f", CACurrentMediaTime()))
            #endif
            picture = nil
            pictureShowing = false
            // Seen again before the newest content lands, so that render is the catch-up.
            RipulChatLayerState.setListHostHidden(false)
            if let pendingRoot {
                // Held through the landing (`chatLayerListPictureHold`): the newest content now.
                self.pendingRoot = nil
                host.rootView = pendingRoot
            }
            host.view.isHidden = false
            RipulChatLayerState.setListHostHidden(false)
            let fade = {
                UIView.animate(withDuration: 0.12, animations: { shot.alpha = 0 },
                               completion: { _ in shot.removeFromSuperview() })
            }
            if NativeChatPerformance.isEnabled(.chatLayerListLiveWhenQuiet) {
                // The live list's catch-up (its rows' updates from while it was hidden, 50 ms on
                // the 15 Pro Max) runs under the picture with nothing on screen moving; the fade
                // starts once it is done. Two run-loop turns later, the fade's first frames were
                // the catch-up's, the one late frame after every swipe back (17 November 2026).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: fade)
            } else {
                DispatchQueue.main.async { DispatchQueue.main.async(execute: fade) }
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            // A rotation, the Duo opening or closing: a picture of another size is not shown.
            guard let picture, pictureSize != view.bounds.size else { return }
            if pictureShowing {
                self.picture = nil
                pictureShowing = false
                host.view.isHidden = false
                RipulChatLayerState.setListHostHidden(false)
                picture.removeFromSuperview()
            } else {
                dropPicture()
            }
        }

        override func traitCollectionDidChange(_ previous: UITraitCollection?) {
            super.traitCollectionDidChange(previous)
            // Light or dark, text size: the picture would show the old look.
            if !pictureShowing { dropPicture() }
        }
    }

    func makeUIViewController(context: Context) -> Container { Container() }

    func updateUIViewController(_ container: Container, context: Context) {
        container.setLayout(Container.Layout(width: (width * 2).rounded() / 2, textSize: context.environment.dynamicTypeSize),
                            covered: detached)
        container.setRoot(AnyView(content.environment(\.self, context.environment)), settled: settled)
        container.setDetached(detached, settled: settled)
    }
}

/// `NativeChatPerformance.snapshotSlides`, read once at launch: the chat pane in a hosting
/// controller of its own (`ChatPaneHost`) is a different view tree, and changing it in place
/// would build the chat's web view again.
enum ChatPaneSlides {
    static let snapshots = NativeChatPerformance.isEnabled(.snapshotSlides)
    /// `NativeChatPerformance.liveSlides`, read once at launch: the live chat pane moved by a
    /// transform in its own controller, as `snapshots` moves its picture. Not with `snapshots`.
    static let live = !snapshots && NativeChatPerformance.isEnabled(.liveSlides)
    /// The pane is moved in UIKit, by either.
    static var moves: Bool { snapshots || live }
    /// Where SwiftUI holds the chat while UIKit moves its picture: just away from rest, so the
    /// list is brought into the window and the picture taken, and nothing else changes.
    static let heldOffset: CGFloat = 0.6
}

/// What the screen's swipe back and open need of the chat pane while UIKit moves its picture
/// (`ChatPaneHost.Container`).
@MainActor
protocol ChatPaneMoving: AnyObject {
    /// A picture is up, so the finger may move it.
    var hasPicture: Bool { get }
    var paneWidth: CGFloat { get }
    /// The picture `x` points from where SwiftUI holds the pane.
    func movePicture(by x: CGFloat)
    /// Springs the picture to `x` points from where SwiftUI holds the pane, as the slide's
    /// spring (`chatSlideSpring`: response 0.45, damping 0.86) would.
    func springPicture(to x: CGFloat, velocity: CGFloat, completion: @escaping () -> Void)
    /// The picture back to where SwiftUI holds the pane.
    func resetPicture()
    /// The live chat back at once, the picture gone.
    func goLive()
    /// The next time the pane comes to rest, its picture slides in from the side on the open's
    /// curve, and the live chat follows.
    func slideInNextRest()
}

/// The chat pane the screen moves (one per screen; the Ripul app shows one Agents screen).
@MainActor
enum ChatPaneDrag {
    static weak var pane: (any ChatPaneMoving)?
    /// Set for the one update in which an open hands its slide to the pane's picture: the
    /// pane's own SwiftUI slide is not animated then (the top bar's switch still is).
    static var holdsPaneStill = false
}

/// The chat pane in a hosting controller of its own, so that while it slides (a swipe back
/// under the finger, its landing, an open) a picture of it moves instead of the chat.
///
/// A SwiftUI slide moves the frames of the UIKit views it carries, not a transform: every
/// frame of a slide laid the chat out again and redrew its glass. On the 15 Pro Max a swipe
/// back drew 70-110 offscreen passes a frame against 7 at rest, and the main thread spent
/// its late frames in `_UIHostingView.layoutSubviews` and the chat's row layouts (17
/// November 2026). In its own controller the chat's insides are not laid out as its frame
/// moves, and frozen it is one flat picture: the live chat stays in the window, at zero
/// opacity so nothing of it is drawn, and touches already under way keep their recognisers.
struct ChatPaneHost<Content: View>: UIViewControllerRepresentable {
    /// Away from where it rests (a finger on it, landing, or off screen under the list).
    let away: Bool
    let content: Content

    final class Container: UIViewController, ChatPaneMoving {
        let host: UIHostingController<AnyView> = {
            let host = TimedHostingController(rootView: AnyView(EmptyView()))
            host.timerName = "pane"
            return host
        }()
        /// What moves: a picture of the pane, or with `ChatPaneSlides.live` the live pane
        /// itself, so nothing in it is laid out again as it moves (SwiftUI's hosting views
        /// lay out in every frame their window position changes: the composer 33 times per
        /// open on the 15 Pro Max, 17 November 2026).
        private var picture: UIView?
        /// The slide carrying the pane, told how far the transform has it (`carried`).
        weak var displacement: SlideDisplacement?
        private var thaw: DispatchWorkItem?
        private var wasAway = false
        private var slidesInNextRest = false
        private var animator: UIViewPropertyAnimator?

        var hasPicture: Bool { picture != nil }
        var paneWidth: CGFloat { view.bounds.width }

        func movePicture(by x: CGFloat) {
            guard let picture else { return }
            animator?.stopAnimation(true)
            animator = nil
            place(picture, x)
            carry(x)
        }

        /// The live pane moves by its layer, not its view: `UIView.transform` tells UIKit and
        /// SwiftUI the view's geometry changed, and the hosting views in it laid out again in
        /// every frame (49 passes per open on the 15 Pro Max, 17 November 2026).
        private func place(_ view: UIView, _ x: CGFloat) {
            if ChatPaneSlides.live {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                view.layer.setAffineTransform(CGAffineTransform(translationX: x, y: 0))
                CATransaction.commit()
            } else {
                view.transform = CGAffineTransform(translationX: x, y: 0)
            }
        }

        /// Animates the live pane's layer to `x` (`place`), then calls `completion`.
        private func animateLayer(_ view: UIView, to x: CGFloat, animation: CABasicAnimation,
                                  completion: @escaping () -> Void) {
            let from = view.layer.presentation()?.affineTransform().tx ?? view.layer.affineTransform().tx
            animation.keyPath = "transform.translation.x"
            animation.fromValue = from
            animation.toValue = x
            animation.isRemovedOnCompletion = true
            CATransaction.begin()
            CATransaction.setCompletionBlock(completion)
            place(view, x)
            view.layer.add(animation, forKey: "liveSlide")
            CATransaction.commit()
        }

        /// The live pane's readers of their window place take this off (`SlideDisplacement`).
        private func carry(_ x: CGFloat) {
            guard ChatPaneSlides.live else { return }
            displacement?.carried = x
        }

        func springPicture(to x: CGFloat, velocity: CGFloat, completion: @escaping () -> Void) {
            guard let picture else { completion(); return }
            if ChatPaneSlides.live {
                animator?.stopAnimation(true)
                animator = nil
                let from = picture.layer.presentation()?.affineTransform().tx ?? picture.layer.affineTransform().tx
                let distance = x - from
                // chatSlideSpring: response 0.45, damping fraction 0.86.
                let spring = CASpringAnimation()
                spring.mass = 1
                spring.stiffness = (2 * .pi / 0.45) * (2 * .pi / 0.45)
                spring.damping = 0.86 * 2 * spring.stiffness.squareRoot()
                spring.initialVelocity = abs(distance) > 1 ? velocity / distance : 0
                spring.duration = spring.settlingDuration
                carry(x)
                animateLayer(picture, to: x, animation: spring, completion: completion)
                return
            }
            animator?.stopAnimation(true)
            let distance = x - picture.transform.tx
            let initial = abs(distance) > 1 ? velocity / distance : 0
            // chatSlideSpring: response 0.45, damping fraction 0.86.
            let stiffness: CGFloat = (2 * .pi / 0.45) * (2 * .pi / 0.45)
            let damping: CGFloat = 0.86 * 2 * stiffness.squareRoot()
            let timing = UISpringTimingParameters(mass: 1, stiffness: stiffness, damping: damping,
                                                  initialVelocity: CGVector(dx: initial, dy: 0))
            let animator = UIViewPropertyAnimator(duration: 0.45, timingParameters: timing)
            animator.addAnimations { picture.transform = CGAffineTransform(translationX: x, y: 0) }
            carry(x)
            animator.addCompletion { [weak self] (_: UIViewAnimatingPosition) in
                self?.animator = nil
                completion()
            }
            self.animator = animator
            animator.startAnimation()
        }

        func resetPicture() {
            animator?.stopAnimation(true)
            animator = nil
            if let picture {
                picture.layer.removeAnimation(forKey: "liveSlide")
                place(picture, 0)
            }
            carry(0)
        }

        func goLive() {
            thaw?.cancel()
            thaw = nil
            animator?.stopAnimation(true)
            animator = nil
            unfreeze()
        }

        func slideInNextRest() { slidesInNextRest = true }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            host.view.backgroundColor = .clear
            host.sizingOptions = []
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
            ChatPaneDrag.pane = self
        }

        func setAway(_ away: Bool) {
            defer { wasAway = away }
            if away {
                thaw?.cancel()
                thaw = nil
                freeze(afterScreenUpdates: false)
            } else if slidesInNextRest {
                // An open, with the screen's state changed at once (`slideInNextRest`): the
                // chat as it is now, pictured, comes in from the side on the open's curve.
                slidesInNextRest = false
                replacePicture()
                guard let picture else { return }
                carry(0)
                if ChatPaneSlides.live {
                    // chatOpenAnimation: timingCurve(0.22, 1.0, 0.36, 1.0), 0.625 s.
                    let open = CABasicAnimation()
                    open.duration = 0.625
                    open.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    place(picture, view.bounds.width)
                    animateLayer(picture, to: 0, animation: open) { [weak self] in self?.unfreeze() }
                    return
                }
                picture.transform = CGAffineTransform(translationX: view.bounds.width, y: 0)
                animator?.stopAnimation(true)
                // chatOpenAnimation: timingCurve(0.22, 1.0, 0.36, 1.0), 0.625 s.
                let timing = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.22, y: 1.0),
                                                     controlPoint2: CGPoint(x: 0.36, y: 1.0))
                let animator = UIViewPropertyAnimator(duration: 0.625, timingParameters: timing)
                animator.addAnimations { picture.transform = .identity }
                animator.addCompletion { [weak self] _ in
                    self?.animator = nil
                    self?.unfreeze()
                }
                self.animator = animator
                animator.startAnimation()
            } else if wasAway, picture != nil {
                // Coming to rest under SwiftUI's own slide: an open, or a swipe given up. The
                // picture taken when it left may be another chat or an older one: take it again
                // now, as the chat is, and show the live chat once the slide has landed
                // (`chatOpenAnimation`, 0.625 s; the spring home is shorter).
                replacePicture()
                let work = DispatchWorkItem { [weak self] in
                    self?.thaw = nil
                    self?.unfreeze()
                }
                thaw = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.68, execute: work)
            } else if thaw == nil, animator == nil {
                unfreeze()
            }
        }

        private func freeze(afterScreenUpdates: Bool) {
            if ChatPaneSlides.live {
                // The live pane is what moves.
                guard picture == nil, host.view.window != nil else { return }
                picture = host.view
                return
            }
            guard picture == nil, host.view.window != nil,
                  let shot = host.view.snapshotView(afterScreenUpdates: afterScreenUpdates) else { return }
            shot.frame = host.view.frame
            shot.isUserInteractionEnabled = false
            view.addSubview(shot)
            picture = shot
            host.view.alpha = 0
        }

        private func replacePicture() {
            if ChatPaneSlides.live {
                if picture == nil, host.view.window != nil { picture = host.view }
                return
            }
            picture?.removeFromSuperview()
            picture = nil
            host.view.alpha = 1
            freeze(afterScreenUpdates: true)
        }

        private func unfreeze() {
            guard let picture else { return }
            if ChatPaneSlides.live {
                picture.layer.removeAnimation(forKey: "liveSlide")
                place(picture, 0)
                carry(0)
                self.picture = nil
                return
            }
            host.view.alpha = 1
            picture.removeFromSuperview()
            self.picture = nil
        }
    }

    func makeUIViewController(context: Context) -> Container { Container() }

    func updateUIViewController(_ container: Container, context: Context) {
        container.host.rootView = AnyView(content.environment(\.self, context.environment))
        container.displacement = context.environment.ripulSlideDisplacement
        container.setAway(away)
    }
}

/// Both panes remain mounted when moving between single-column navigation and
/// the two-column layout. The system cannot collapse the list independently.
struct SessionChatColumns<List: View, Chat: View>: View {
    @MainActor
    final class HeldWidth {
        let mountedAt = CACurrentMediaTime()
        var value: CGFloat = 0
        var wasActive = false
        var snapping = false
        private var clearSnapScheduled = false

        func resolve(target: CGFloat, active: Bool, alwaysFollow: Bool = false) -> (width: CGFloat, snap: Bool) {
            let settlingMount = CACurrentMediaTime() - mountedAt < 0.05
            if active, !wasActive, value > 1, value != target {
                snapping = true
                if !clearSnapScheduled {
                    clearSnapScheduled = true
                    DispatchQueue.main.async { [weak self] in
                        self?.snapping = false
                        self?.clearSnapScheduled = false
                    }
                }
            }
            if active || alwaysFollow || settlingMount || value <= 1 {
                value = target
            }
            wasActive = active
            return (value, snapping)
        }
    }

    let width: CGFloat
    let showsBoth: Bool
    let showingList: Bool
    let chatOffset: CGFloat
    let canInteractWithChat: Bool
    var hasActiveChat: Bool = true
    let list: List
    let chat: Chat
    var preferredListWidth: CGFloat? = nil
    var onResizeList: ((CGFloat) -> Void)? = nil
    /// The screen's handle on a finger's slide when the container is on (`AgentSplitSlideDriver`,
    /// iOS); untyped so the columns build for macOS too.
    var slideDriver: AnyObject? = nil
    /// Read through `ScreenShownTracker` (`screenShownLeaves`): the columns re-run only on being
    /// shown again, to let go of the widths they held while hidden.
    @State private var shownBox = ScreenShownBox()
    @State private var shownRenders = 0
    private var screenIsShown: Bool { shownBox.shown }
    @GestureState private var resizeStart: CGFloat?
    @Namespace private var resizeCoordinateSpace
    /// How far the chat's slide has it from where it rests, for the views in
    /// it that measure their place in the window.
    @State private var chatSlide = SlideDisplacement()
    @State private var heldListWidth = HeldWidth()
    /// The list's width once it has held still for `coveredWidthSettle`: a covered list takes it.
    @State private var settledCoveredListWidth: CGFloat = 0
    private static var coveredWidthSettle: Duration { .milliseconds(350) }
    @State private var heldChatWidth = HeldWidth()
    /// `NativeChatPerformance.hideCoveredList`, taken again when a switch changes, so an
    /// A/B flips it in place rather than reopening the chat.
    @State private var hidesCoveredList = NativeChatPerformance.isEnabled(.hideCoveredList)

    private var listWidth: CGFloat { WorkspaceColumns.sessionListWidth(in: width, preferred: preferredListWidth) }

    /// `NativeChatPerformance.agentSplitContainer`, read when the columns are made.
    @State private var splitContainer = NativeChatPerformance.isEnabled(.agentSplitContainer)

    var body: some View {
        let _ = shownRenders
        Group {
            #if os(iOS)
            if splitContainer {
                containerColumns
            } else {
                columns
            }
            #else
            columns
            #endif
        }
        .screenShownTracker(shownBox, policy: .onShown, renders: $shownRenders)
    }

    #if os(iOS)
    /// The list and chat as child controllers of one UIKit container (Step 1a,
    /// `docs/plans/agents-split-container.md`). Stage 1: no resize drag in two columns yet.
    private var containerColumns: some View {
        AgentSplitContainer(
            width: width, showsBoth: showsBoth, showingList: showingList, chatOffset: chatOffset,
            canInteractWithChat: canInteractWithChat, hasActiveChat: hasActiveChat, listWidth: listWidth,
            list: AnyView(list
                .keepsOfferedHeight()
                .environment(\.sessionColumnKnownWidth, showsBoth ? listWidth : width)),
            chat: AnyView(chat
                .environment(\.ripulSlideDisplacement, (slideDriver as? AgentSplitSlideDriver)?.displacement)
                .ignoresSafeArea(edges: .vertical)
                .clipped()),
            slideDriver: slideDriver as? AgentSplitSlideDriver)
        // Full height, as the SwiftUI columns are: placed inside the safe area, the container
        // started 47 pt down and the list's own clearance below the bar came on top of that
        // (Test iPhone 12, 22 November 2026). The chat keeps its safe area through
        // `safeAreaRegions = .container`.
        .ignoresSafeArea(edges: .vertical)
    }
    #endif

    @ViewBuilder private var columns: some View {
        let targetListWidth = showsBoth ? listWidth : width
        let targetChatWidth = showsBoth ? max(1, width - listWidth - 1) : width
        // A list covered by a chat follows a width that has settled (a turn of the phone, a
        // fold), so the back slide reveals it laid out for the screen it is on. It held the
        // split's width until the slide began and redrew at full width on screen (Peter's Duo,
        // 22 November 2026). Mid-fold widths are still held: it follows only once one has
        // lasted `coveredWidthSettle`.
        let listActive = screenIsShown
            && (showsBoth || showingList || chatOffset > 0.5 || settledCoveredListWidth == targetListWidth)
        // A chat resting over the list covers all of it: the render server need not prepare
        // the list's layers every frame (`NativeChatPerformance.hideCoveredList`).
        let listCovered = hasActiveChat && !showsBoth && !showingList && chatOffset <= 0.5 && hidesCoveredList
        let chatActive = screenIsShown && (showsBoth || !showingList || chatOffset < width - 0.5)
        let (effectiveListWidth, snapListWidth) = heldListWidth.resolve(target: targetListWidth, active: listActive)
        let (effectiveChatWidth, snapChatWidth) = heldChatWidth.resolve(
            target: targetChatWidth,
            active: chatActive,
            alwaysFollow: !hasActiveChat
        )
        // On a host's own layer, a chat resting over the list leaves it out of the tree.
        let listLeft = hasActiveChat && !showsBoth && !showingList && chatOffset <= 0.5
            && RipulChatLayerState.shared.chatOnOwnLayer
        ZStack(alignment: .leading) {
            if RipulChatLayerState.detachesList {
                // Its own hosting controller, whose view leaves the window while the chat
                // covers it: no layers drawn, and nothing of the list rebuilt on the way back.
                DetachableHost(detached: listLeft, settled: showsBoth || showingList, width: effectiveListWidth, content: list
                    .keepsOfferedHeight()
                    .environment(\.sessionColumnKnownWidth, effectiveListWidth))
                    .frame(width: effectiveListWidth)
                    .allowsHitTesting(showsBoth || showingList)
                    .accessibilityHidden(!showsBoth && !showingList)
            } else if listLeft {
                Color.clear.frame(width: effectiveListWidth)
            } else {
            list
                // The chat shares this ZStack and must not be stretched by a
                // list that cannot fit.
                .keepsOfferedHeight()
                .environment(\.sessionColumnKnownWidth, effectiveListWidth)
                .frame(width: effectiveListWidth)
                .transaction { transaction in
                    if snapListWidth {
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                }
                .allowsHitTesting(showsBoth || showingList)
                .accessibilityHidden(!showsBoth && !showingList)
                // At once, not faded in with the chat's slide.
                .animation(nil) { $0.opacity(listCovered ? 0 : 1) }
            }
            chatPane
                .frame(width: effectiveChatWidth)
                .transaction { transaction in
                    if snapChatWidth {
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                }
                // In a split the chat rests beside the list. In one column it
                // rests on screen, and the back swipe carries it off.
                .slide(by: showsBoth ? listWidth + 1 : chatOffset, rest: showsBoth ? listWidth + 1 : 0,
                       displacement: chatSlide)
                .transaction { transaction in
                    if ChatPaneDrag.holdsPaneStill { transaction.animation = nil }
                }
                .allowsHitTesting((showsBoth || !showingList) && canInteractWithChat)
                .accessibilityHidden(!showsBoth && showingList)
            if showsBoth {
                columnSeparator
                    .overlay {
                        if let onResizeList {
                            ZStack {
                                Color.clear
                                #if !targetEnvironment(macCatalyst)
                                Capsule()
                                    .fill(Color.ripul(.textSecondary).opacity(resizeStart == nil ? 0.4 : 0.8))
                                    .frame(width: 4, height: 36)
                                #endif
                            }
                            #if targetEnvironment(macCatalyst)
                            .frame(width: 10)
                            #else
                            .frame(width: 44)
                            #endif
                            .contentShape(Rectangle())
                            #if targetEnvironment(macCatalyst)
                            .columnResizeCursor()
                            #endif
                                // Measure in the stationary column container,
                                // not in the divider that follows the finger.
                                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(resizeCoordinateSpace))
                                    .updating($resizeStart) { _, start, _ in
                                        if start == nil { start = listWidth }
                                    }
                                    .onChanged { value in
                                        onResizeList(WorkspaceColumns.sessionListWidth(in: width,
                                            preferred: (resizeStart ?? listWidth) + value.translation.width))
                                    })
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityHidden(onResizeList == nil)
                    .accessibilityLabel("Sessions column width")
                    .accessibilityValue("\(Int(listWidth)) points")
                    .accessibilityIdentifier("SessionChatColumns.divider")
                    .accessibilityAdjustableAction { direction in
                        guard let onResizeList else { return }
                        switch direction {
                        case .increment: onResizeList(WorkspaceColumns.sessionListWidth(in: width, preferred: listWidth + 40))
                        case .decrement: onResizeList(WorkspaceColumns.sessionListWidth(in: width, preferred: listWidth - 40))
                        @unknown default: break
                        }
                    }
                    .offset(x: listWidth)
            }
        }
        .coordinateSpace(name: resizeCoordinateSpace)
        .frame(width: width, alignment: .leading)
        .clipped()
        .task(id: targetListWidth) {
            try? await Task.sleep(for: Self.coveredWidthSettle)
            guard !Task.isCancelled, settledCoveredListWidth != targetListWidth else { return }
            settledCoveredListWidth = targetListWidth
        }
        // Keep horizontal slide-over content inside the workspace, but extend
        // the clip itself to the window's vertical edges. Otherwise the chat's
        // full-height web view is cut off behind the top and composer glass.
        .ignoresSafeArea(edges: .vertical)
        .onReceive(NotificationCenter.default.publisher(for: NativeChatPerformance.changed)) { _ in
            let hides = NativeChatPerformance.isEnabled(.hideCoveredList)
            if hides != hidesCoveredList { hidesCoveredList = hides }
        }
    }

    /// The chat, in a hosting controller of its own that slides a picture of it
    /// (`ChatPaneHost`) when `NativeChatPerformance.snapshotSlides` was on at launch.
    @ViewBuilder
    private var chatPane: some View {
        if ChatPaneSlides.moves {
            ChatPaneHost(away: !showsBoth && chatOffset > 0.5, content: chat
                // The screen's own `.ignoresSafeArea(edges: .vertical)` stops at this
                // controller: without it here the chat was laid out inside the safe area and
                // clipped there, its messages no longer under the status bar and the list
                // showing below it under the tab bar (15 Pro Max, 17 November 2026).
                .ignoresSafeArea(edges: .vertical)
                // Window-anchored controls belong to this pane, including while
                // its retained chat slides offscreen behind the session list.
                .clipped())
        } else {
            chat
                .clipped()
        }
    }

    /// The divider's grab area takes the separator's size. Outside a stack a
    /// Divider is horizontal, so it measured 1×1pt: on the Mac, with no grip
    /// capsule to enlarge it, nothing could be grabbed. Catalyst draws a
    /// full-height line like the metadata column's; touch keeps the grip.
    @ViewBuilder
    private var columnSeparator: some View {
        #if targetEnvironment(macCatalyst)
        Rectangle().fill(.separator).frame(width: 1).frame(maxHeight: .infinity)
        #else
        Divider().frame(width: 1)
        #endif
    }
}

#if targetEnvironment(macCatalyst)
/// UIKit has no column-resize pointer on the Mac. The host app, which carries
/// an AppKit bundle, sets this to show or clear it while a divider is hovered.
/// Set once at launch and read from hover callbacks, both on the main thread.
public enum RipulColumnResizeCursor {
    nonisolated(unsafe) public static var update: ((Bool) -> Void)?
}

extension View {
    /// Shows the Mac column-resize pointer over a divider's grab area,
    /// reasserted on every move so UIKit's own pointer updates cannot win.
    func columnResizeCursor() -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active: RipulColumnResizeCursor.update?(true)
            case .ended: RipulColumnResizeCursor.update?(false)
            }
        }
    }
}
#endif
#endif
