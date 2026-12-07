#if canImport(UIKit) && DEBUG
import UIKit

/// A layout check after every change of pose: on Peter's Duo some fold, turn and side-by-side
/// sequences leave the layout wrong and can't be reproduced (messages full width under the rail
/// after folding upright; a landscape-height layout stuck in an upright window, its bottom third
/// black, 23 November 2026). The app notices these itself and journals them with the poses that
/// led there.
///
/// A hidden probe in each window notes every window resize, safe-area change and size-class change
/// (its window's last ten kept, with the rail's side and the chat cover's state). Scenes on screen
/// are checked, the inactive one of a side-by-side pair too, and again as a scene comes forward. On
/// iOS the check follows the window's settled pose (`PoseSource`): at each settle and at its late
/// read 0.85 s later. On Catalyst, a moment after the last event and again at +0.8 s (the first safe areas after a change are often wrong), the invariants
/// are checked once, never per frame:
/// - `fill`: the root, the tab controller, the presented cover and the Agents screen reach the
///   window's edges top to bottom (nothing left undrawn);
/// - `agents`: the Agents screen is as wide as the window, or the window less the rail;
/// - `rows`: the chat's rows, every list's cells and a web-drawn chat stay off the rail (their
///   views run under the safe area by design);
/// - `chrome`: the top bar, composer and tab bar lie inside the window.
/// A mismatch is journaled as `[LAYOUTCHECK] mismatch <which> got <frame> want <frame>` with the
/// last poses. `NativeChatPerformance.layoutCheckRelayout` (off) then lays the window out again
/// from its root and journals whether that fixed it. Debug builds only.
@MainActor
public enum LayoutCheck {
    private static var probes: [ObjectIdentifier: Probe] = [:]
    private static var sceneWatch: NSObjectProtocol?
    private static let started = CACurrentMediaTime()

    /// Puts a probe in every window of the foreground scenes, and in new ones as scenes activate.
    public static func start() {
        installAll()
        #if !targetEnvironment(macCatalyst)
        startPoses()
        #endif
        guard sceneWatch == nil else { return }
        // perf-ok: an event, not polling: a scene becoming active (a new window to watch)
        sceneWatch = NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil,
                                                            queue: .main) { note in
            // A scene coming forward (back from the other app of a side-by-side pair, or from the
            // background) is checked again: its last check may have been skipped.
            MainActor.assumeIsolated {
                installAll()
                // With the poses, their own activation wake settles and the check follows it.
                guard !drivenByPoses, let scene = note.object as? UIWindowScene else { return }
                for window in scene.windows { probes[ObjectIdentifier(window)]?.schedule(window, after: "scene active") }
            }
        }
    }

    private static func installAll() {
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows)
        where window.isKeyWindow || window.windowLevel == .normal {
            let id = ObjectIdentifier(window)
            guard probes[id] == nil, window.rootViewController != nil else { continue }
            let probe = Probe(frame: window.bounds)
            probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            probe.isUserInteractionEnabled = false
            probe.isHidden = true
            probe.accessibilityElementsHidden = true
            window.insertSubview(probe, at: 0)
            probes[id] = probe
        }
    }

    /// Follows its window's size, safe area and size classes, and keeps that window's poses and
    /// pending checks (two windows, or an iPhone's monitor, never cancel each other's).
    private final class Probe: UIView {
        private var lastSize: CGSize = .zero
        private var lastSafe: UIEdgeInsets = .zero
        var poses: [String] = []
        private var settle: DispatchWorkItem?
        private var late: DispatchWorkItem?

        /// A check a moment after the last event, and again at +0.8 s.
        func schedule(_ window: UIWindow, after event: String) {
            settle?.cancel(); late?.cancel()
            let first = DispatchWorkItem { MainActor.assumeIsolated { LayoutCheck.check(window, when: "settled") } }
            let second = DispatchWorkItem { MainActor.assumeIsolated { LayoutCheck.check(window, when: "+0.8s") } }
            settle = first; late = second
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: first)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: second)
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
                (self: Probe, previous: UITraitCollection) in
                let now = self.traitCollection
                LayoutCheck.note("sizeClass \(name(previous.horizontalSizeClass))\(name(previous.verticalSizeClass))->"
                    + "\(name(now.horizontalSizeClass))\(name(now.verticalSizeClass))", in: self.window)
            }
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window, window.bounds.size != lastSize else { return }
            let was = lastSize
            lastSize = window.bounds.size
            if was != .zero { LayoutCheck.note("window \(Int(was.width))x\(Int(was.height))->\(size(window.bounds.size))", in: window) }
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            guard let window, window.safeAreaInsets != lastSafe else { return }
            lastSafe = window.safeAreaInsets
            LayoutCheck.note("safe \(insets(window.safeAreaInsets))", in: window)
        }
    }

    /// A pose event: kept (the last ten) and a check scheduled for when things settle.
    static func note(_ kind: String, in window: UIWindow?) {
        guard let window, let probe = probes[ObjectIdentifier(window)] else { return }
        let stamp = String(format: "+%.2fs", CACurrentMediaTime() - started)
        probe.poses.append("\(stamp) \(kind) win=\(size(window.bounds.size)) safe=\(insets(window.safeAreaInsets)) "
            + "rail=\(railText(in: window)) cover=\(coverText(in: window))")
        if probe.poses.count > 10 { probe.poses.removeFirst(probe.poses.count - 10) }
        if !drivenByPoses { probe.schedule(window, after: kind) }
    }

    #if !targetEnvironment(macCatalyst)
    /// The checks follow each window's settled pose (`PoseSource`, docs/plans/duo-settled-pose.md
    /// Step 0): at each settle and at its late read, in place of the probe's 0.35 s and 0.8 s
    /// timers. A settle waits out the Duo's interim safe areas, so a check no longer lands on them.
    private static var poseWatch: Int?
    private static func startPoses() {
        PoseSource.start()
        guard poseWatch == nil else { return }
        poseWatch = PoseSource.observe { window, source, change in
            switch change {
            case .settled: check(window, when: "settled g\(source.generation)")
            case .late: check(window, when: "late g\(source.generation)")
            case .target: break
            }
        }
    }
    private static var drivenByPoses: Bool { poseWatch != nil }
    #else
    private static var drivenByPoses: Bool { false }
    #endif

    // MARK: Links

    /// `ripul://perf?layoutCheck=now`: checks the key window now and journals the result, ok or
    /// not. `=break`: shrinks the Agents screen to two thirds of its height, as the stuck
    /// landscape layout looked, then checks, to prove the check and the relayout.
    public static func link(_ value: String) {
        guard let window = keyWindow() else { return }
        start()
        switch value {
        case "break":
            if let screen = agentsScreen(in: window) {
                screen.frame.size.height = screen.frame.height * 2 / 3
                PerfJournal.append("[LAYOUTCHECK] broke AgentScreen to \(rect(screen.convert(screen.bounds, to: window)))")
            }
            check(window, when: "link break", alwaysLog: true)
        default:
            check(window, when: "link", alwaysLog: true)
        }
    }

    // MARK: The check

    fileprivate static func check(_ window: UIWindow, when: String, alwaysLog: Bool = false, afterRelayout: Bool = false) {
        // Foreground-inactive is checked too: the side-by-side app that hasn't focus is on screen.
        guard let state = window.windowScene?.activationState, state == .foregroundActive || state == .foregroundInactive
                || alwaysLog else { return }
        let found = mismatches(in: window)
        if found.isEmpty {
            if alwaysLog || afterRelayout {
                PerfJournal.append("[LAYOUTCHECK] \(afterRelayout ? "fixed by relayout" : "ok") (\(when)) "
                    + "win=\(size(window.bounds.size)) rail=\(railText(in: window))")
            } else {
                // With probes on, every passing check too: proof the checks follow the settles.
                PerfJournal.appendMeasurement("[LAYOUTCHECK] ok (\(when)) win=\(size(window.bounds.size)) "
                    + "rail=\(railText(in: window))")
            }
            return
        }
        if afterRelayout {
            PerfJournal.append("[LAYOUTCHECK] still wrong after relayout (\(when)): " + found.joined(separator: "; "))
            return
        }
        for line in found { PerfJournal.append("[LAYOUTCHECK] mismatch \(line) (\(when))") }
        PerfJournal.append("[LAYOUTCHECK] poses: " + (probes[ObjectIdentifier(window)]?.poses ?? []).joined(separator: " | "))
        #if !targetEnvironment(macCatalyst)
        if let source = PoseSource.source(for: window) {
            PerfJournal.append("[LAYOUTCHECK] pose g\(source.generation): \(source.settled?.description ?? "none") | events: "
                + source.events.joined(separator: " | "))
        }
        #endif
        guard NativeChatPerformance.isEnabled(.layoutCheckRelayout) else { return }
        relayout(window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated { check(window, when: when, alwaysLog: true, afterRelayout: true) }
        }
    }

    /// Lays the window out again from its root: every view controller's view in the chain asked
    /// for layout, and the Agents screen given its slot's bounds again (a container that sized it
    /// once never resets a frame that went wrong: setting layout alone left the forced break as it
    /// was on the 12, 23 November 2026).
    private static func relayout(_ window: UIWindow) {
        // Its container, whatever wraps it, where that spans the window top to bottom as it should.
        if let screen = agentsScreen(in: window), let slot = screen.superview, slot.bounds != screen.frame {
            let span = slot.convert(slot.bounds, to: window)
            if abs(span.minY - window.bounds.minY) <= 2 && abs(span.maxY - window.bounds.maxY) <= 2 {
                PerfJournal.append("[LAYOUTCHECK] AgentScreen \(rect(screen.frame)) given its container's \(rect(slot.bounds)) "
                    + "(\(type(of: slot)))")
                screen.frame = slot.bounds
            } else {
                PerfJournal.append("[LAYOUTCHECK] AgentScreen's container \(type(of: slot)) is \(rect(span)) itself: left as it is")
            }
        }
        var controllers: [UIViewController] = []
        func collect(_ vc: UIViewController?) {
            guard let vc else { return }
            controllers.append(vc)
            vc.children.forEach(collect)
            if let presented = vc.presentedViewController, presented.presentingViewController === vc { collect(presented) }
        }
        collect(window.rootViewController)
        window.setNeedsLayout()
        for vc in controllers {
            vc.view.setNeedsLayout()
            vc.viewIfLoaded?.superview?.setNeedsLayout()
        }
        window.layoutIfNeeded()
        for vc in controllers { vc.viewIfLoaded?.layoutIfNeeded() }
        PerfJournal.append("[LAYOUTCHECK] relayout from the root: \(controllers.count) controllers")
    }

    private static func mismatches(in window: UIWindow) -> [String] {
        var out: [String] = []
        let bounds = window.bounds
        let tolerance: CGFloat = 2
        // The Agents screen drawn over the rail (the chat's cover over it, by design) hides it:
        // then it is full width and nothing is under a rail no one sees.
        let screen = agentsScreen(in: window).flatMap { visible($0) ? $0 : nil }
        var rail = railRect(in: window)
        if let shown = rail, let screen, let bar = tabController(in: window)?.tabBar,
           screen.convert(screen.bounds, to: window).intersects(shown.insetBy(dx: tolerance, dy: 0)), drawn(screen, above: bar) {
            rail = nil
        }

        // fill: full-height containers reach the window's top and bottom.
        var full: [(String, UIView)] = []
        if let root = window.rootViewController?.viewIfLoaded { full.append(("root", root)) }
        if let tabs = tabController(in: window)?.viewIfLoaded { full.append(("tabs", tabs)) }
        if let cover = presentedCover(in: window) { full.append(("cover", cover)) }
        if let screen { full.append(("AgentScreen", screen)) }
        for (name, view) in full where visible(view) {
            let r = view.convert(view.bounds, to: window)
            if abs(r.minY - bounds.minY) > tolerance || abs(r.maxY - bounds.maxY) > tolerance {
                out.append("fill \(name) got \(rect(r)) want y 0..\(Int(bounds.height))")
            }
        }

        // agents: the Agents screen as wide as the window less the rail.
        if let screen {
            let r = screen.convert(screen.bounds, to: window)
            // The window's width, or the room beside the rail. On the Duo the screen spans the
            // window with the rail over its edge and its content inset (12 false mismatches on
            // Peter's Duo, 23 November 2026): content under the rail is the rows check's to find.
            let want = bounds.width - (rail?.width ?? 0)
            if abs(r.width - want) > tolerance && abs(r.width - bounds.width) > tolerance {
                out.append("agents width got \(rect(r)) want \(Int(want))\(rail == nil ? "" : " beside rail \(rect(rail!))")")
            }
        }

        // rows: on screen and off the rail. A row's view runs edge to edge under the safe area by
        // design (its content is inset), so only the rail is a mistake: Peter's messages under it.
        if let rail {
            var badRows = 0
            var example = ""
            // The native chat's rows, every list's cells (the session list is SwiftUI's) and a
            // web-drawn chat; the rail's own views aside.
            let bar = tabController(in: window)?.tabBar
            let rows = (views(named: "NativeChatListRowMarkerView", in: window).prefix(40)
                + views(kind: UICollectionViewCell.self, in: window).prefix(80)
                + views(named: "FullBleedWebView", in: window).prefix(4)).filter { bar == nil || !$0.isDescendant(of: bar!) }
            // Rows behind the root's content are out of sight: the parked Agents screen, a window
            // subview behind it while Home shows (a false mismatch on Peter's Duo, 23 November 2026).
            let root = window.rootViewController?.viewIfLoaded
            for row in rows where visible(row)
                && (root == nil || row.isDescendant(of: root!) || drawn(row, above: root!)) {
                let r = row.convert(row.bounds, to: window)
                guard r.intersects(bounds), r.height > 0, rail.insetBy(dx: tolerance, dy: 0).intersects(r) else { continue }
                badRows += 1
                if example.isEmpty { example = rect(r) }
            }
            if badRows > 0 { out.append("rows \(badRows) under the rail got \(example) want off rail \(rect(rail))") }
        }

        // chrome: the top bar, composer and tab bar inside the window.
        var chrome: [(String, UIView)] = []
        if let bar = find(id: "GlassTopBar.outerBar", in: window) { chrome.append(("bar", bar)) }
        if let composer = views(kind: UITextView.self, in: window).first(where: { $0.accessibilityIdentifier == "NativeChatInput.editor" }) {
            chrome.append(("composer", composer))
        }
        if let tabBar = tabController(in: window)?.tabBar, !tabBar.isHidden { chrome.append(("tabBar", tabBar)) }
        for (name, view) in chrome where visible(view) {
            let r = view.convert(view.bounds, to: window)
            if !bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(r) {
                out.append("chrome \(name) got \(rect(r)) want inside \(size(bounds.size))")
            }
        }
        // composer: each chat composer's container inside the window's sides. The editor above
        // is a `ChatTextView`, never found by the exact class name, so a composer 84 past the
        // right edge on Peter's Duo (753 in a 669 window, 23 November 2026) passed this check.
        if #available(iOS 16.0, *), let root = window.rootViewController {
            for line in ComposerOverflow.outside(under: root, in: window) {
                out.append("composer past the window: \(line) want inside \(size(bounds.size))")
            }
        }
        return out
    }

    // MARK: Reading the tree

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }

    /// The Agents screen: the chat layer's host (`timerName` "agents"), wherever it stands (the
    /// slot or the cover). Not while parked: then it is a window subview of its own, with no parent
    /// controller, behind the root's content (stage 1's note, 23 November 2026).
    private static func agentsScreen(in window: UIWindow) -> UIView? {
        func search(_ vc: UIViewController?) -> UIView? {
            guard let vc else { return nil }
            if let host = vc as? TimedHostingController, host.timerName == "agents", host.parent != nil {
                return host.viewIfLoaded
            }
            for child in vc.children { if let found = search(child) { return found } }
            if let presented = vc.presentedViewController, presented.presentingViewController === vc { return search(presented) }
            return nil
        }
        return search(window.rootViewController)
    }

    private static func tabController(in window: UIWindow) -> UITabBarController? {
        func search(_ vc: UIViewController?) -> UITabBarController? {
            guard let vc else { return nil }
            if let tabs = vc as? UITabBarController { return tabs }
            for child in vc.children { if let found = search(child) { return found } }
            return nil
        }
        return search(window.rootViewController)
    }

    /// The tab bar standing at a side (the Duo's rail), in the window's coordinates.
    /// Only the strip UIKit keeps the tab's content out of: the bar's frame reaches past it (132
    /// wide against an 84 inset folded in landscape, 69 against 84 in a split pane, Peter's Duo,
    /// 23 November 2026), so the rail is the selected tab's safe-area inset on the bar's side, in
    /// the window, no wider than the bar. Content not inset at all keeps the bar's width: that is
    /// the mistake the rows check is for (messages under the rail).
    private static func railRect(in window: UIWindow) -> CGRect? {
        guard let tabs = tabController(in: window) else { return nil }
        let bar = tabs.tabBar
        guard !bar.isHidden, bar.window != nil else { return nil }
        var r = bar.convert(bar.bounds, to: window)
        guard r.height > r.width, r.width > 0 else { return nil }
        if let content = tabs.selectedViewController?.viewIfLoaded, content.window != nil {
            let frame = content.convert(content.bounds, to: window)
            if r.midX < window.bounds.midX {
                let inset = frame.minX + content.safeAreaInsets.left - r.minX
                if inset > 0 { r.size.width = min(r.width, inset) }
            } else {
                let inset = r.maxX - (frame.maxX - content.safeAreaInsets.right)
                if inset > 0 {
                    let width = min(r.width, inset)
                    r = CGRect(x: r.maxX - width, y: r.minY, width: width, height: r.height)
                }
            }
        }
        return r.width > 0 ? r : nil
    }

    private static func presentedCover(in window: UIWindow) -> UIView? {
        var vc = window.rootViewController
        while let next = vc?.presentedViewController { vc = next }
        guard let top = vc, top !== window.rootViewController, top.modalPresentationStyle == .fullScreen
                || top.modalPresentationStyle == .overFullScreen else { return nil }
        return top.viewIfLoaded
    }

    private static func visible(_ view: UIView) -> Bool {
        var node: UIView? = view
        while let current = node {
            if current.isHidden || current.alpha < 0.05 { return false }
            node = current.superview
        }
        return view.window != nil
    }

    private static func find(id: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == id { return root }
        for sub in root.subviews { if let found = find(id: id, in: sub) { return found } }
        return nil
    }

    private static func views(named name: String, in root: UIView) -> [UIView] {
        var out: [UIView] = []
        func walk(_ view: UIView) {
            if String(describing: type(of: view)) == name { out.append(view) }
            view.subviews.forEach(walk)
        }
        walk(root)
        return out
    }

    /// Whether `a` is drawn above `b`: the later of their two branches under their nearest common
    /// ancestor (its subviews draw in order).
    private static func drawn(_ a: UIView, above b: UIView) -> Bool {
        var chain: [UIView] = []
        var node: UIView? = a
        while let current = node { chain.append(current); node = current.superview }
        var fromB: UIView = b
        while let parent = fromB.superview {
            if let index = chain.firstIndex(of: parent), index > 0 {
                let branchA = chain[index - 1]
                let subs = parent.subviews
                return (subs.firstIndex(of: branchA) ?? 0) > (subs.firstIndex(of: fromB) ?? 0)
            }
            fromB = parent
        }
        return false
    }

    private static func views<T: UIView>(kind: T.Type, in root: UIView) -> [UIView] {
        var out: [UIView] = []
        func walk(_ view: UIView) {
            if view is T { out.append(view) } else { view.subviews.forEach(walk) }
        }
        walk(root)
        return out
    }

    private static func railText(in window: UIWindow) -> String {
        guard let r = railRect(in: window) else { return "none" }
        return (r.midX < window.bounds.midX ? "left " : "right ") + rect(r)
    }

    private static func coverText(in window: UIWindow) -> String {
        var names: [String] = []
        var vc = window.rootViewController?.presentedViewController
        while let current = vc {
            names.append(String(describing: type(of: current)) + (current.viewIfLoaded?.superview?.isHidden == true ? "(hidden)" : ""))
            vc = current.presentedViewController
        }
        return names.isEmpty ? "none" : names.joined(separator: ">")
    }

    private static func size(_ s: CGSize) -> String { "\(Int(s.width))x\(Int(s.height))" }
    private static func rect(_ r: CGRect) -> String { "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))" }
    private static func insets(_ e: UIEdgeInsets) -> String { "\(Int(e.top)),\(Int(e.left)),\(Int(e.bottom)),\(Int(e.right))" }
    private static func name(_ c: UIUserInterfaceSizeClass) -> String { c == .compact ? "C" : c == .regular ? "R" : "?" }
}
#elseif canImport(UIKit)
import UIKit
@MainActor public enum LayoutCheck {
    public static func start() {}
    public static func link(_ value: String) {}
}
#endif
