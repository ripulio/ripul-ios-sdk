#if os(iOS) && !targetEnvironment(macCatalyst)
import Observation
import SwiftUI
import UIKit

/// One settled pose per window: its size, safe areas, bar and display, published once they have
/// settled after a fold, a turn, a split-view resize or a return (docs/plans/duo-settled-pose.md).
///
/// On Peter's Duo the first safe areas after a resize are often wrong for up to 0.8 s, and they
/// don't change from one main-queue turn to the next: they sit for 40-50 turns until UIKit commits
/// the rail or the region (23 November 2026, `[CHATLAYER] geometry`). Three were seen:
/// - a bottom inset the window's full height (`safe=0,0,669,84`);
/// - 84 on both sides folded, with the rail on one;
/// - the rail's 84 kept upright, where there is no rail.
///
/// So "read until two reads agree" would settle on them, and the pose is read on events instead:
/// - the window's size, safe area and traits (a hidden probe in the window);
/// - the scene's geometry and activation;
/// - a transition's start and end (`PoseTransitionReader`).
/// A value that can't be real is passed over until a 0.9 s cap. The pose is published once
/// 120 ms pass with no event, and read again 0.85 s later for what changes with no callback (the
/// camera's region after an unfold). A change found then is published as a new pose.
///
/// Every scene on screen publishes, active or not: in a split Ripul is visible but inactive
/// whenever the other app has focus. A scene in the background is ignored: iOS lays its window out
/// at other sizes for its pictures of the app.
///
/// Step 0 publishes only: `LayoutCheck` reads the settled poses, and nothing lays out from them
/// yet. Started by `start()`, in debug builds with the check.
@MainActor
@Observable
public final class PoseSource {
    public struct Pose: Equatable, CustomStringConvertible {
        public enum Bar: String { case none, bottom, left, right }
        public struct Corners: Equatable {
            public var left: CGFloat
            public var right: CGFloat
        }

        public var windowSize: CGSize
        /// The window's safe area: the display's own (camera strip, island, home indicator).
        public var safeArea: UIEdgeInsets
        /// The safe area of the tab bar controller's selected tab, in window space: the window's
        /// widened by the bar. Nil with no tab bar controller, or its tab not in the window.
        public var contentSafeArea: UIEdgeInsets?
        /// iOS's tab bar as it shows: standing at a side (the Duo's rail), along the bottom, or
        /// hidden. Ripul's own bottom bar (the open Duo upright) is decided before this is read,
        /// in Step 1.
        public var bar: Bar
        public var barFrame: CGRect
        /// The window fills its display: a split-view pane about 466 wide on the open Duo is not
        /// the folded cover screen.
        public var isFullScreen: Bool
        public var horizontalSizeClass: UIUserInterfaceSizeClass
        public var orientation: UIInterfaceOrientation
        /// The display's size: the Duo's inner or outer screen, or a monitor's.
        public var displaySize: CGSize
        public var isExternalDisplay: Bool
        public var displayScale: CGFloat
        public var topChrome: WindowTopChromeClearance
        /// The window's bottom corner radii (iOS 26 and later). In a split, the divider's corner
        /// differs from the display's.
        public var bottomCorners: Corners?

        public var description: String {
            var parts = ["\(Self.size(windowSize))", "safe=\(Self.insets(safeArea))"]
            if let contentSafeArea { parts.append("content=\(Self.insets(contentSafeArea))") }
            parts.append("bar=\(bar.rawValue)" + (bar == .none ? "" : "(\(Self.rect(barFrame)))"))
            parts.append(isFullScreen ? "full" : "pane")
            parts.append(horizontalSizeClass == .regular ? "R" : horizontalSizeClass == .compact ? "C" : "?")
            parts.append("o\(orientation.rawValue)")
            parts.append("display=\(Self.size(displaySize))\(isExternalDisplay ? " external" : "")")
            parts.append("top=\(Int(topChrome.top))")
            if let bottomCorners { parts.append("corners=\(Int(bottomCorners.left)),\(Int(bottomCorners.right))") }
            return parts.joined(separator: " ")
        }

        static func size(_ s: CGSize) -> String { "\(Int(s.width))x\(Int(s.height))" }
        static func rect(_ r: CGRect) -> String { "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))" }
        static func insets(_ e: UIEdgeInsets) -> String { "\(Int(e.top)),\(Int(e.left)),\(Int(e.bottom)),\(Int(e.right))" }
    }

    public enum Change {
        /// A transition began: the size the window is going to.
        case target(CGSize)
        /// A pose settled and was published (`settled`, `generation`).
        case settled(Pose)
        /// The late read found the published pose unchanged.
        case late(Pose)
    }

    /// The pose last settled. Published once per settled pose.
    public private(set) var settled: Pose?
    /// The size a transition under way is going to (`viewWillTransition`); nil once it settles.
    public private(set) var target: CGSize?
    /// The settled pose's generation. Each transition, and each change seen between transitions,
    /// takes a new one; only the newest publishes, so overlapping transitions collapse.
    public private(set) var generation = 0
    /// The last ten events, oldest first, for the check's journal lines.
    @ObservationIgnored public private(set) var events: [String] = []
    /// A change is being settled: an event came and its pose isn't published yet.
    public var isSettling: Bool { cycleStart != nil }
    /// A pose was published and its late read hasn't run yet.
    public var isWaitingForLateRead: Bool { late != nil }

    /// `ripul.pose.railFromPose` (Step 1, off by default): the shell's rail drop and the chat
    /// cover's wait after a resize take the settled pose instead of their timers.
    public static var railFromPose: Bool { UserDefaults.standard.bool(forKey: "ripul.pose.railFromPose") }

    @ObservationIgnored private weak var window: UIWindow?
    @ObservationIgnored private var probe: Probe?
    @ObservationIgnored private var barProbe: BarProbe?
    @ObservationIgnored private var barHiddenWatch: NSKeyValueObservation?
    @ObservationIgnored private var geometryWatch: NSKeyValueObservation?
    /// The change being settled: its generation, when it began, whether a transition is running.
    @ObservationIgnored private var cycle = 0
    @ObservationIgnored private var cycleStart: CFTimeInterval?
    @ObservationIgnored private var inTransition = false
    @ObservationIgnored private var cycleEvents = 0
    /// The change being settled includes the window, its traits or a transition, not the bar alone.
    @ObservationIgnored private var cycleHasWindowEvent = false
    /// When a change of the window last settled; the bar's own changes count until `barFollow` after.
    @ObservationIgnored private var lastWindowSettle: CFTimeInterval = -.infinity
    @ObservationIgnored private var rejected: String?
    @ObservationIgnored private var quiet: DispatchWorkItem?
    @ObservationIgnored private var capCheck: DispatchWorkItem?
    @ObservationIgnored private var late: DispatchWorkItem?

    static let quietWindow: TimeInterval = 0.12
    static let cap: TimeInterval = 0.9
    static let lateRead: TimeInterval = 0.85
    /// A transition whose completion never came publishes after this.
    static let lostTransition: TimeInterval = 2
    /// How long after a window's change settles the bar's own changes still count: the unfold's
    /// gap, iOS mounting the open rail about 0.9 s after the resize.
    static let barFollow: TimeInterval = 2

    private init(window: UIWindow) {
        self.window = window
    }

    // MARK: Sources

    private static var sources: [ObjectIdentifier: PoseSource] = [:]
    private static var observers: [Int: @MainActor (UIWindow, PoseSource, Change) -> Void] = [:]
    private static var nextObserver = 0
    private static var sceneWatches: [NSObjectProtocol] = []
    private static let started = CACurrentMediaTime()

    /// A source for every window of every scene, and for new windows as scenes come forward.
    public static func start() {
        installAll()
        guard sceneWatches.isEmpty else { return }
        let center = NotificationCenter.default
        sceneWatches = [
            // perf-ok: an event, not polling: a scene active again (new windows, or a change while inactive)
            center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { sceneEvent(note.object as? UIScene, "activated") }
            },
            // perf-ok: an event, not polling: a scene back from the background
            center.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { sceneEvent(note.object as? UIScene, "foreground") }
            },
            // perf-ok: an event, not polling: a scene gone to the background stops settling
            center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard let scene = note.object as? UIWindowScene else { return }
                    for window in scene.windows { sources[ObjectIdentifier(window)]?.away() }
                }
            },
        ]
    }

    /// The source for `window`, once started.
    public static func source(for window: UIWindow) -> PoseSource? {
        sources[ObjectIdentifier(window)]
    }

    /// Called on the main queue with every change of every window's source. Returns a token for
    /// `removeObserver`.
    @discardableResult
    public static func observe(_ handler: @escaping @MainActor (UIWindow, PoseSource, Change) -> Void) -> Int {
        nextObserver += 1
        observers[nextObserver] = handler
        return nextObserver
    }

    public static func removeObserver(_ token: Int) {
        observers[token] = nil
    }

    private static func installAll() {
        sources = sources.filter { $0.value.window != nil }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.windowLevel == .normal && window.rootViewController != nil {
                let id = ObjectIdentifier(window)
                guard sources[id] == nil else { continue }
                let source = PoseSource(window: window)
                source.install(in: window)
                sources[id] = source
            }
        }
    }

    private static func sceneEvent(_ scene: UIScene?, _ kind: String) {
        installAll()
        guard let scene = scene as? UIWindowScene else { return }
        for window in scene.windows { sources[ObjectIdentifier(window)]?.wake(kind) }
    }

    private func install(in window: UIWindow) {
        let probe = Probe(frame: window.bounds)
        probe.source = self
        probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        probe.isUserInteractionEnabled = false
        // Not hidden: a hidden view's safe-area callbacks are not to be relied on. Clear, with
        // nothing to draw, and out of hit testing and accessibility.
        probe.alpha = 0
        probe.accessibilityElementsHidden = true
        window.insertSubview(probe, at: 0)
        self.probe = probe
        geometryWatch = window.windowScene?.observe(\.effectiveGeometry, options: []) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.wake("geometry") }
        }
        watchBar(in: window)
        wake("installed")
    }

    /// A probe inside the tab bar, and its hidden flag watched: the rail coming, going or changing
    /// size at the same window size (the unfold's gap, the bar hidden for Ripul's own) calls no
    /// window callback. Moved to the window's new tab bar controller if it changes.
    private func watchBar(in window: UIWindow) {
        guard let bar = SystemTabRail.controller(in: window)?.tabBar, barProbe?.superview !== bar else { return }
        barProbe?.removeFromSuperview()
        let probe = BarProbe(frame: bar.bounds)
        probe.source = self
        probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        probe.isUserInteractionEnabled = false
        probe.alpha = 0
        probe.accessibilityElementsHidden = true
        bar.insertSubview(probe, at: 0)
        barProbe = probe
        barHiddenWatch = bar.observe(\.isHidden, options: []) { [weak self] bar, _ in
            MainActor.assumeIsolated { self?.barChanged(bar.isHidden ? "bar hidden" : "bar unhidden") }
        }
    }

    /// The bar changed: journaled with its frame and the time into the settle (what iOS's bar does
    /// through an unfold's gap, for the rules of Step 1), and a pose event. Only while a change of
    /// the window or its traits settles, or within `barFollow` of one settling: at rest a bar that
    /// hides for a chat or minimizes on scroll is no new pose, and waking for it would put a
    /// settle and the layout check's walk of the window behind every chat open and scroll.
    fileprivate func barChanged(_ kind: String) {
        guard cycleStart != nil || CACurrentMediaTime() - lastWindowSettle < Self.barFollow else { return }
        if let window, let bar = barProbe?.superview {
            let into = cycleStart.map { String(format: " at +%.0f ms of g%d", (CACurrentMediaTime() - $0) * 1000, cycle) } ?? ""
            PerfJournal.appendMeasurement("[POSE] \(kind) \(Pose.rect(bar.convert(bar.bounds, to: window)))\(into)")
        }
        wake(kind)
    }

    // MARK: Settling

    /// The scene is on screen, active or not.
    private var shown: Bool {
        switch window?.windowScene?.activationState {
        case .foregroundActive?, .foregroundInactive?: return true
        default: return false
        }
    }

    /// A pose event: kept, and a settle scheduled.
    fileprivate func wake(_ kind: String) {
        guard let window else { return }
        let away = !shown
        remember(kind + (away ? " (away)" : ""), in: window)
        guard !away else { return }
        openCycle()
        cycleEvents += 1
        if !kind.hasPrefix("bar") { cycleHasWindowEvent = true }
        scheduleSettle()
    }

    /// `viewWillTransition`: the size it's going to, and a closure for its end. A transition
    /// started while another runs replaces it.
    func transitionBegan(to size: CGSize) -> () -> Void {
        guard let window else { return {} }
        remember("transition to \(Pose.size(size))", in: window)
        cycle += 1
        let mine = cycle
        cycleStart = CACurrentMediaTime()
        cycleEvents = 1
        cycleHasWindowEvent = true
        rejected = nil
        capCheck?.cancel()
        capCheck = nil
        inTransition = true
        target = size
        Self.broadcast(window, self, .target(size))
        scheduleSettle()
        return { [weak self] in
            guard let self, self.cycle == mine, self.inTransition else { return }
            self.endTransition("transition end")
        }
    }

    /// The transition is over: the cap is counted again from its start (already passed after a
    /// long one, so a pose still not plausible publishes once things are quiet).
    private func endTransition(_ kind: String) {
        inTransition = false
        capCheck?.cancel()
        capCheck = nil
        wake(kind)
    }

    private func openCycle() {
        guard cycleStart == nil else { return }
        cycle += 1
        cycleStart = CACurrentMediaTime()
        cycleEvents = 0
        cycleHasWindowEvent = false
        rejected = nil
    }

    private func scheduleSettle() {
        quiet?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.settleIfQuiet() } }
        quiet = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quietWindow, execute: item)
        guard capCheck == nil, let start = cycleStart else { return }
        // The cap: a pose still not plausible then publishes as it is, if nothing else happens.
        let check = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.capReached() } }
        capCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, start + Self.cap - CACurrentMediaTime()), execute: check)
    }

    private func capReached() {
        capCheck = nil
        guard cycleStart != nil else { return }
        if inTransition {
            // Waiting for the transition's end; publish anyway if it never comes.
            let check = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.inTransition else { return }
                    self.endTransition("transition end lost")
                }
            }
            capCheck = check
            let left = (cycleStart ?? CACurrentMediaTime()) + Self.lostTransition - CACurrentMediaTime()
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, left), execute: check)
            return
        }
        if quiet == nil || quiet?.isCancelled == true { settleIfQuiet() }
    }

    private func settleIfQuiet() {
        quiet = nil
        guard let window, let start = cycleStart, shown, !inTransition else { return }
        let age = CACurrentMediaTime() - start
        let pose = Self.read(window, corners: false)
        if let why = Self.interim(pose) {
            if rejected == nil {
                PerfJournal.appendMeasurement(String(format: "[POSE] g%d interim at %.0f ms: %@ (%@)", cycle, age * 1000, why, pose.description))
            }
            rejected = why
            if age < Self.cap { return }
        }
        publish(Self.read(window, corners: true), age: age, capped: Self.interim(pose))
    }

    private func publish(_ pose: Pose, age: TimeInterval, capped: String?) {
        guard let window else { return }
        quiet?.cancel(); quiet = nil
        capCheck?.cancel(); capCheck = nil
        watchBar(in: window)
        let changed = pose != settled
        cycleStart = nil
        rejected = nil
        target = nil
        generation = cycle
        if changed { settled = pose }
        if cycleHasWindowEvent { lastWindowSettle = CACurrentMediaTime() }
        if changed || capped != nil {
            PerfJournal.appendMeasurement(String(format: "[POSE] g%d settled in %.0f ms, %d events%@: %@", cycle, age * 1000,
                                                 cycleEvents, capped.map { ", capped: \($0)" } ?? "", pose.description))
        }
        Self.broadcast(window, self, .settled(pose))
        late?.cancel()
        let mine = cycle
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.lateRead(mine) } }
        late = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lateRead, execute: item)
    }

    /// Read again after the settle: what moved without a callback is a new pose.
    private func lateRead(_ published: Int) {
        late = nil
        guard let window, shown, cycleStart == nil, generation == published, let settled else { return }
        let pose = Self.read(window, corners: true)
        if pose == settled {
            Self.broadcast(window, self, .late(pose))
        } else {
            wake("late change")
        }
    }

    /// In the background: nothing settles until the scene is on screen again.
    fileprivate func away() {
        quiet?.cancel(); quiet = nil
        capCheck?.cancel(); capCheck = nil
        late?.cancel(); late = nil
        cycleStart = nil
        inTransition = false
        target = nil
        if let window { remember("background", in: window) }
    }

    private func remember(_ kind: String, in window: UIWindow) {
        let stamp = String(format: "+%.2fs", CACurrentMediaTime() - Self.started)
        let safe = window.safeAreaInsets
        events.append("\(stamp) \(kind) \(Pose.size(window.bounds.size)) safe=\(Pose.insets(safe))")
        if events.count > 10 { events.removeFirst(events.count - 10) }
    }

    private static func broadcast(_ window: UIWindow, _ source: PoseSource, _ change: Change) {
        for handler in observers.values { handler(window, source, change) }
    }

    // MARK: Reading

    /// Why a pose can't be real yet, or nil: insets that leave the window almost no room, or a
    /// rail inset that the tab bar's own frame disagrees with.
    static func interim(_ pose: Pose) -> String? {
        let width = pose.windowSize.width, height = pose.windowSize.height
        var areas: [(String, UIEdgeInsets)] = [("window", pose.safeArea)]
        if let content = pose.contentSafeArea { areas.append(("content", content)) }
        for (name, safe) in areas {
            if safe.left + safe.right >= width - 200 { return "\(name) sides \(Int(safe.left))+\(Int(safe.right)) of \(Int(width))" }
            if safe.top + safe.bottom >= height - 100 { return "\(name) top+bottom \(Int(safe.top))+\(Int(safe.bottom)) of \(Int(height))" }
        }
        // The tab's content is the window's safe area widened by the rail, on the rail's side
        // only: 84 on both sides folded, or the rail's 84 kept upright, is UIKit mid-change. On the
        // rail's side the tab bar's frame is no measure: a split pane on the open Duo has a 69 pt
        // rail and an 84 pt inset, and the folded Duo in landscape a 132 pt bar frame and an 84 pt
        // inset, both at rest (23 November 2026). There the content need only reach the window's
        // own inset and the rail's presence (60); none at all is mid-change.
        guard let content = pose.contentSafeArea else { return nil }
        if pose.bar == .left {
            let floor = max(pose.safeArea.left, min(pose.barFrame.maxX, 60))
            if content.left < floor - 2 { return "content left \(Int(content.left)) short of \(Int(floor)) beside the rail" }
        } else if abs(content.left - pose.safeArea.left) > 2 {
            return "content left \(Int(content.left)) want \(Int(pose.safeArea.left))"
        }
        if pose.bar == .right {
            let floor = max(pose.safeArea.right, min(width - pose.barFrame.minX, 60))
            if content.right < floor - 2 { return "content right \(Int(content.right)) short of \(Int(floor)) beside the rail" }
        } else if abs(content.right - pose.safeArea.right) > 2 {
            return "content right \(Int(content.right)) want \(Int(pose.safeArea.right))"
        }
        return nil
    }

    static func read(_ window: UIWindow, corners: Bool) -> Pose {
        let bounds = window.bounds
        var bar = Pose.Bar.none
        var barFrame = CGRect.null
        if let shown = SystemTabRail.bar(in: window)?.frame {
            barFrame = shown
            bar = shown.height > shown.width ? (shown.midX < bounds.midX ? .left : .right) : .bottom
        }
        var content: UIEdgeInsets?
        if let view = SystemTabRail.controller(in: window)?.selectedViewController?.viewIfLoaded, view.window === window {
            let safe = view.convert(view.bounds.inset(by: view.safeAreaInsets), to: window)
            content = UIEdgeInsets(top: safe.minY - bounds.minY, left: safe.minX - bounds.minX,
                                   bottom: bounds.maxY - safe.maxY, right: bounds.maxX - safe.maxX)
        }
        let scene = window.windowScene
        let display = scene?.screen.bounds.size ?? bounds.size
        let fills = abs(display.width - bounds.width) < 1 && abs(display.height - bounds.height) < 1
        var radii: Pose.Corners?
        if corners, let bottom = WindowCornerRadii.bottom(of: window) {
            radii = Pose.Corners(left: bottom.left, right: bottom.right)
        }
        return Pose(windowSize: bounds.size, safeArea: window.safeAreaInsets, contentSafeArea: content,
                    bar: bar, barFrame: barFrame, isFullScreen: fills,
                    horizontalSizeClass: window.traitCollection.horizontalSizeClass,
                    orientation: scene?.effectiveGeometry.interfaceOrientation ?? .unknown,
                    displaySize: display,
                    isExternalDisplay: scene.map { $0.session.role != .windowApplication } ?? false,
                    displayScale: window.traitCollection.displayScale,
                    topChrome: WindowTopChromeLayout.clearance(for: window), bottomCorners: radii)
    }

    /// Follows its window's size, safe area and traits.
    private final class Probe: UIView {
        weak var source: PoseSource?
        private var lastSize: CGSize = .zero
        private var lastSafe: UIEdgeInsets?

        override init(frame: CGRect) {
            super.init(frame: frame)
            registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self,
                                     UITraitDisplayScale.self]) { (self: Probe, _: UITraitCollection) in
                self.source?.wake("traits")
            }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window, window.bounds.size != lastSize else { return }
            let first = lastSize == .zero
            lastSize = window.bounds.size
            if !first { source?.wake("window") }
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            guard let window, window.safeAreaInsets != lastSafe else { return }
            let first = lastSafe == nil
            lastSafe = window.safeAreaInsets
            if !first { source?.wake("safe") }
        }
    }

    /// Inside the tab bar: its size changing (bottom bar, rail, gone) wakes the source.
    fileprivate final class BarProbe: UIView {
        weak var source: PoseSource?
        private var lastSize: CGSize?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastSize else { return }
            let first = lastSize == nil
            lastSize = bounds.size
            if !first { source?.barChanged("bar \(Pose.size(bounds.size))") }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard lastSize != nil else { return }
            source?.barChanged(window == nil ? "bar left the window" : "bar in the window")
        }
    }
}

/// Tells its window's `PoseSource` of each transition: the size it's going to as it begins, and
/// its end. Placed once at the shell's root.
public struct PoseTransitionReader: UIViewControllerRepresentable {
    public init() {}

    public func makeUIViewController(context: Context) -> Controller { Controller() }

    public func updateUIViewController(_ controller: Controller, context: Context) {}

    public final class Controller: UIViewController {
        public override func loadView() {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.isHidden = true
            self.view = view
        }

        public override func viewWillTransition(to size: CGSize,
                                                with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            guard let window = viewIfLoaded?.window, let source = PoseSource.source(for: window) else { return }
            let ended = source.transitionBegan(to: size)
            if !coordinator.animate(alongsideTransition: nil, completion: { _ in ended() }) {
                DispatchQueue.main.async { ended() }
            }
        }
    }
}
#endif
