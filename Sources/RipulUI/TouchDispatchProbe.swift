#if os(iOS)
import UIKit
import ObjectiveC

/// Production fast-path for touches landing on registered UIKit scroll hosts
/// (`CmsSectionScrollView` / `CmsSectionScrollContainerView`, `NativeChatListScroller`).
///
/// Without this, UIKit asks SwiftUI's root `_UIHostingView.hitTest` 2–3 times on
/// every finger touch-down (both at rest and catching a coast), dirtying and
/// searching the entire app's root AttributeGraph (`15–29 ms` on rest-to-scroll
/// starts on 17 Pro Max and `9–11 ms` on coast catches on unfolded Duo, 21 Dec 2026).
///
/// A shortcut past SwiftUI's search also skips what that search does on the way: it makes SwiftUI's own
/// record of what holds each view, which iOS climbs to collect a touch's recognizers. So every hit found
/// here is joined up to its window first (`joinUp`); without that a touch now and then reached only the
/// page's own scrolling, and a drawer, a swipe back or the site builder never heard it (B167).
///
/// **For an app whose own asking is slow, and only by its word** (`EnvironmentValues.touchShortcut`). From 21 to 26 December
/// 2026 every CMS page had it, in every app, and what SwiftUI drew over one heard nothing: a site's floating chat, and the
/// bar for several rows chosen.
///
/// Safety invariants:
/// 1. Coasting registered scrollers return `scroller` directly when unobstructed, or
///    return the frontmost obstructing UIKit sibling view directly without falling back
///    into SwiftUI's root `_UIHostingView.hitTest`.
/// 2. At-rest registered `CmsSectionScrollContainerView` hosts (only when no shell
///    overlay such as the sidebar, signed-out gate, screen switcher, or presented modal
///    is active, away from the left-edge swipe zone `x >= 28` and single-touch) route
///    directly to `container.hitTest` -> `CmsSectionContentViewportView` -> the single
///    visible section under the finger (`~0.2 ms` instead of `21–29 ms`). Where SwiftUI has
///    drawn anything over the page near the finger, it is asked (`FrontCheck.drawnOver`).
///    What takes touches and can't be seen has to say so (`setRestFastPathBlocked`).
/// 3. Both paths only match points inside `visibleRect(of: scroller)` (`adjustedContentInset`),
///    so touches on `GlassTopBar` or the bottom tab bar stay untouched, and always walk
///    the window-to-target ancestor chain front-to-back so any front sibling view wins.
@MainActor
public enum CoastScrollTouchFastPath {
    /// Enabled in both Debug and Release; `TouchDispatchProbe.setCatchesCoasts(false)`
    /// can still disable it in Debug for A/B comparison.
    public static var isEnabled = true
    static let scrollers = NSHashTable<UIScrollView>.weakObjects()
    static weak var caughtList: UIScrollView?
    private static var hookInstalled = false

    private final class RestContainerEntry {
        weak var container: UIView?
        weak var scroller: UIScrollView?
        init(container: UIView, scroller: UIScrollView) {
            self.container = container
            self.scroller = scroller
        }
    }
    private static var restContainers: [ObjectIdentifier: RestContainerEntry] = [:]
    private static var restBlockReasons: Set<String> = []

    /// Edge margin (points from leading edge) reserved for the shell's left-edge
    /// sidebar swipe gesture so edge drags always use full UIKit/SwiftUI hit testing.
    private static let leadingEdgeSwipeMargin: CGFloat = 28

    enum FrontCheck {
        case notInWindow
        case obstructed(UIView)
        /// SwiftUI has drawn something in front, near the finger. What it draws takes no touch by itself, so only SwiftUI
        /// can say whether this is pressed.
        case drawnOver
        case unobstructed
    }

    enum FastHit {
        case coast(UIScrollView)
        case frontSibling(UIView)
        case restContainer(UIView)

        var view: UIView {
            switch self {
            case .coast(let list): list
            case .frontSibling(let view), .restContainer(let view): view
            }
        }
    }

    public static func register(_ scroller: UIScrollView) {
        installWindowHookIfNeeded()
        if !scrollers.contains(scroller) {
            scrollers.add(scroller)
        }
    }

    public static func unregister(_ scroller: UIScrollView) {
        scrollers.remove(scroller)
    }

    /// Register a `CmsSectionScrollContainerView` whose touches at rest can safely
    /// bypass SwiftUI's root `_UIHostingView<RootView>` hit-test when unobstructed.
    public static func registerRestContainer(_ container: UIView, scroller: UIScrollView) {
        installWindowHookIfNeeded()
        pruneDeadRestContainers()
        restContainers[ObjectIdentifier(container)] = RestContainerEntry(container: container, scroller: scroller)
    }

    public static func unregisterRestContainer(_ container: UIView) {
        restContainers.removeValue(forKey: ObjectIdentifier(container))
    }

    /// Block the at-rest fast-path while a pure-SwiftUI shell overlay (sidebar dimmer,
    /// signed-out screen, screen switcher, HUD) may cover the active scroll host.
    public static func setRestFastPathBlocked(_ reason: String, _ blocked: Bool) {
        if blocked {
            restBlockReasons.insert(reason)
        } else {
            restBlockReasons.remove(reason)
        }
    }

    private static func pruneDeadRestContainers() {
        restContainers = restContainers.filter { $0.value.container != nil && $0.value.scroller != nil }
    }

    static func installWindowHookIfNeeded() {
        guard !hookInstalled else { return }
        hookInstalled = true
        swizzle(#selector(UIWindow.hitTest(_:with:)), with: #selector(UIWindow.ripul_timedHitTest(_:with:)))
        swizzle(#selector(UIWindow.sendEvent(_:)), with: #selector(UIWindow.ripul_timedSendEvent(_:)))
    }

    static func fastHitTest(in window: UIWindow, at point: CGPoint, event: UIEvent?) -> FastHit? {
        let hit = findHit(in: window, at: point, event: event)
        guard event?.type == .touches else { return hit }
        tookShortcut = hit != nil
        if let hit { joinUp(hit.view) }
        return hit
    }

    private static func findHit(in window: UIWindow, at point: CGPoint, event: UIEvent?) -> FastHit? {
        guard isEnabled else { return nil }
        if let caught = caughtList, caught.window === window,
           !caught.isHidden, caught.alpha > 0.01,
           visibleRect(of: caught).contains(caught.convert(point, from: window)) {
            return .coast(caught)
        }
        // Only start a new fast-path catch on a real touch event (follow-up `event == nil`
        // queries for a caught coast are handled by `caughtList` above).
        guard event?.type == .touches else { return nil }

        // 1. Actively decelerating (coasting) registered scrollers.
        for scroller in scrollers.allObjects where scroller.window === window && scroller.isDecelerating {
            guard !scroller.isHidden, scroller.alpha > 0.01, scroller.isUserInteractionEnabled else { continue }
            let local = scroller.convert(point, from: window)
            guard visibleRect(of: scroller).contains(local) else { continue }
            switch frontSiblingCheck(scroller, in: window, at: point, event: event) {
            case .unobstructed:
                return .coast(scroller)
            case .obstructed(let frontHit):
                return .frontSibling(frontHit)
            case .notInWindow, .drawnOver:
                continue
            }
        }

        // 2. At-rest registered `CmsSectionScrollContainerView` hosts (single-touch,
        //    outside leading edge swipe zone, no pure-SwiftUI shell overlay or modal).
        guard restBlockReasons.isEmpty,
              !restContainers.isEmpty,
              point.x >= leadingEdgeSwipeMargin,
              (event?.allTouches?.count ?? 1) <= 1,
              window.rootViewController?.presentedViewController == nil else {
            return nil
        }
        var staleIDs: [ObjectIdentifier] = []
        for (id, entry) in restContainers {
            guard let container = entry.container, let scroller = entry.scroller else {
                staleIDs.append(id)
                continue
            }
            guard container.window === window, scroller.window === window,
                  !container.isHidden, container.alpha > 0.01, container.isUserInteractionEnabled,
                  !scroller.isHidden, scroller.alpha > 0.01, scroller.isUserInteractionEnabled else {
                continue
            }
            let localScroller = scroller.convert(point, from: window)
            guard visibleRect(of: scroller).contains(localScroller) else { continue }
            switch frontSiblingCheck(container, in: window, at: point, event: event, seesDrawing: true) {
            case .notInWindow:
                continue
            case .drawnOver:
                return nil
            case .obstructed(let frontHit):
                if !staleIDs.isEmpty { for dead in staleIDs { restContainers.removeValue(forKey: dead) } }
                return .frontSibling(frontHit)
            case .unobstructed:
                let localContainer = container.convert(point, from: window)
                if let hit = container.hitTest(localContainer, with: event) {
                    if !staleIDs.isEmpty { for dead in staleIDs { restContainers.removeValue(forKey: dead) } }
                    return .restContainer(hit)
                }
            }
        }
        if !staleIDs.isEmpty {
            for dead in staleIDs { restContainers.removeValue(forKey: dead) }
        }
        return nil
    }

    /// Join `view` to everything over it, so that a touch on it reaches what listens there.
    ///
    /// iOS climbs from the view that was touched to its window, collecting recognizers. At each view that
    /// SwiftUI holds for UIKit, it asks SwiftUI what is above, and SwiftUI answers from a record it makes only
    /// when it is asked what is under a point. With none made it answers "nothing", and the climb ends there.
    /// So the layer over each such view is asked about a point with nothing at it, which makes the record.
    ///
    /// Only until a touch has been `heard` all the way up through it, because asking is most of what the
    /// shortcut saves: on Ripul's Home a touch cost 21 to 29 ms, nearly all of it SwiftUI updating and little
    /// of it searching (21 December 2026).
    private static func joinUp(_ view: UIView) {
        #if DEBUG
        guard TouchDispatchProbe.joins != .never else { return }
        if TouchDispatchProbe.joins == .always { joined.removeAllObjects() }
        let started = CACurrentMediaTime()
        #endif
        var isUnjoined = false, asked = 0
        var next: UIView? = view
        while let here = next {
            switch kind(of: here) {
            case .held: isUnjoined = isUnjoined || !joined.contains(here)
            case .layer where isUnjoined:
                _ = here.hitTest(nowhere, with: nil)
                isUnjoined = false
                asked += 1
            default: break
            }
            next = here.superview
        }
        #if DEBUG
        guard asked > 0 else { return }
        TouchDispatchProbe.note(String(format: "[TOUCHJOIN] %d layers asked, %.1fms", asked, (CACurrentMediaTime() - started) * 1000))
        #endif
    }

    /// A finger has landed on a view found here, and iOS has collected its recognizers. The window has some of
    /// its own on every touch: with them the climb went all the way up, and without them it stopped short.
    static func heard(_ touch: UITouch, in window: UIWindow) {
        tookShortcut = false
        let isWhole = touch.gestureRecognizers?.contains { $0.view === window } ?? false
        var next = touch.view
        while let here = next {
            if kind(of: here) == .held { if isWhole { joined.add(here) } else { joined.remove(here) } }
            next = here.superview
        }
        #if DEBUG
        guard !isWhole else { return }
        TouchDispatchProbe.note("[TOUCHCUT] a touch on \(touch.view.map { String(describing: type(of: $0)).prefix(60) } ?? "nothing") was heard by \(touch.gestureRecognizers?.count ?? 0) recognizers, none of them the window's", always: true)
        #endif
    }

    /// The views SwiftUI holds that a touch has been heard all the way up through.
    private static let joined = NSHashTable<UIView>.weakObjects()
    /// The view the next finger lands on was found here, and not by SwiftUI.
    fileprivate(set) static var tookShortcut = false
    private static let nowhere = CGPoint(x: -100_000, y: -100_000)

    /// A view that SwiftUI holds for UIKit, or one that draws SwiftUI. There are several of each, for
    /// windows, stacks and bars, and all are named for what they are.
    private enum Kind { case held, layer, other }
    private static var kinds: [ObjectIdentifier: Kind] = [:]

    private static func kind(of view: UIView) -> Kind {
        let type = type(of: view), id = ObjectIdentifier(type)
        if let known = kinds[id] { return known }
        let name = String(describing: type)
        let kind: Kind = name.contains("PlatformViewHost") ? .held : name.contains("HostingView") ? .layer : .other
        kinds[id] = kind
        return kind
    }

    static func visibleRect(of scroller: UIScrollView) -> CGRect {
        let inset = scroller.adjustedContentInset
        return CGRect(
            x: scroller.bounds.minX + inset.left,
            y: scroller.bounds.minY + inset.top,
            width: max(0, scroller.bounds.width - inset.left - inset.right),
            height: max(0, scroller.bounds.height - inset.top - inset.bottom)
        )
    }

    /// Walks from `window` down to `target` checking ONLY sibling views strictly
    /// in front of `target`'s branch. Any front sibling that hits `point` is returned
    /// directly so sheets, sidebars, bars, alerts, and floating buttons win without
    /// re-running SwiftUI's root `_UIHostingView.hitTest`.
    ///
    /// `seesDrawing`: what SwiftUI has only drawn in front counts too (`drawnOver`).
    static func frontSiblingCheck(_ target: UIView, in window: UIWindow, at point: CGPoint, event: UIEvent?,
                                  seesDrawing: Bool = false) -> FrontCheck {
        var chain: [UIView] = []
        var cursor: UIView? = target
        while let current = cursor {
            if current.isHidden || current.alpha <= 0.01 || !current.isUserInteractionEnabled {
                return .notInWindow
            }
            chain.append(current)
            if current === window { break }
            cursor = current.superview
        }
        guard chain.last === window else { return .notInWindow }
        chain.reverse()
        var localPoint = point
        // SwiftUI puts up what is at a level from a view that draws it down to one it holds for UIKit.
        var isSwiftUIs = false
        for i in 0..<(chain.count - 1) {
            let parent = chain[i]
            switch kind(of: parent) {
            case .layer: isSwiftUIs = seesDrawing
            case .held: isSwiftUIs = false
            case .other: break
            }
            if parent.clipsToBounds && !parent.bounds.contains(localPoint) {
                return .notInWindow
            }
            let targetChild = chain[i + 1]
            for layer in (parent.layer.sublayers ?? []).reversed() {
                if layer === targetChild.layer { break }
                let sub = layer.delegate as? UIView
                // One of SwiftUI's own, which may have drawn over what it holds: it is asked.
                if isSwiftUIs, sub.map({ kind(of: $0) == .other }) ?? true, draws(layer, near: localPoint, of: parent) { return .drawnOver }
                if let sub, !sub.isHidden, sub.alpha > 0.01, sub.isUserInteractionEnabled {
                    let inSub = sub.convert(localPoint, from: parent)
                    if sub.bounds.contains(inSub), let hit = sub.hitTest(inSub, with: event) {
                        return .obstructed(hit)
                    }
                }
                // One it holds for UIKit, seen here and not pressed: a button's picture, say.
                if isSwiftUIs, sub.map({ kind(of: $0) == .held }) ?? false, draws(layer, near: localPoint, of: parent) { return .drawnOver }
            }
            localPoint = targetChild.convert(localPoint, from: parent)
        }
        return .unobstructed
    }

    /// Whether `layer`, or anything in it, can be seen within a finger's reach of `point`, which is in `parent`'s space.
    private static func draws(_ layer: CALayer, near point: CGPoint, of parent: UIView) -> Bool {
        let reach = CGRect(x: point.x, y: point.y, width: 0, height: 0).insetBy(dx: -fingerReach, dy: -fingerReach)
        guard draws(layer, in: parent.layer.convert(reach, to: layer)) else { return false }
        #if DEBUG
        let kind = String(String(describing: type(of: (layer.delegate as? UIView) ?? layer as AnyObject)).prefix(60))
        // The first of each kind is always said: one that lay over a whole page would cost it the shortcut.
        TouchDispatchProbe.note("[TOUCHOVER] SwiftUI is asked, for a \(kind) at \(layer.frame)", always: drawnOver.insert(kind).inserted)
        #endif
        return true
    }
    #if DEBUG
    private static var drawnOver: Set<String> = []
    #endif

    private static func draws(_ layer: CALayer, in reach: CGRect) -> Bool {
        guard !layer.isHidden, layer.opacity > 0.01 else { return false }
        let isThere = layer.bounds.intersects(reach), inside = layer.sublayers ?? []
        // A plain layer with nothing in it is only there to hold others. One of a kind of its own (a shape, glass) draws itself.
        if isThere, layer.contents != nil || (layer.backgroundColor?.alpha ?? 0) > 0.01 || (inside.isEmpty && type(of: layer) != CALayer.self) { return true }
        guard isThere || !layer.masksToBounds else { return false }
        return inside.contains { draws($0, in: layer.convert(reach, to: $0)) }
    }

    /// Half the 44 points iOS takes a finger for: it gives a button what lands this near it.
    private static let fingerReach: CGFloat = 22

    private static func swizzle(_ original: Selector, with replacement: Selector) {
        let cls: AnyClass = UIWindow.self
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let replacementMethod = class_getInstanceMethod(cls, replacement) else { return }
        if class_addMethod(cls, original, method_getImplementation(replacementMethod),
                           method_getTypeEncoding(replacementMethod)) {
            class_replaceMethod(cls, replacement, method_getImplementation(originalMethod),
                                method_getTypeEncoding(originalMethod))
        } else {
            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }
}

#if DEBUG
/// How long UIKit spends on a touch before the app sees it: the window's hit test (which
/// view the finger is on, through SwiftUI's responders) and the window's delivery of the
/// event (gesture recognizers, their delegates, `touchesBegan`). A new drag that lands on
/// a coasting chat dropped one frame each time, 12-17 ms of the main thread spent there
/// (iPhone 17 Pro Max, 15 November 2026), and the sampled stacks could not say how it split.
///
/// While a list's frames are measured (`NativeChatScrollFrames`), each hit test or delivery
/// of 1 ms or more is a mark on that frame's `[LISTHITCH]` line. Debug builds only; both
/// methods are public UIKit ones.
public enum TouchDispatchProbe {
    /// `ripul://perf?touchTimes=on`: a `[TOUCHHIT]` line for every touch's first hit test of
    /// 2 ms or more, on any screen, measured or not, to compare screens.
    @MainActor static var logsEveryTouch = false

    @MainActor static func install() {
        CoastScrollTouchFastPath.installWindowHookIfNeeded()
    }

    /// `ripul://perf?touchJoin=never` (or `always`, `once`), to compare: how often a shortcut's touch is joined
    /// up to its window. `never` is the shortcut of 21 December 2026, whose touches the window may not hear.
    public enum Joining: String { case never, always, once }
    @MainActor public static var joins = Joining.once

    /// A line in the log and the perf journal, while every touch is logged or `always`.
    @MainActor static func note(_ line: String, always: Bool = false) {
        guard logsEveryTouch || always else { return }
        NSLog("%@", line)
        PerfJournal.append(line)
    }

    /// `ripul://perf?touchTimes=on` (or `off`).
    @MainActor public static func setLogsEveryTouch(_ on: Bool) {
        install()
        logsEveryTouch = on
    }

    /// The chat/Home lists in a window, shared with `CoastScrollTouchFastPath`.
    @MainActor static var coastScrollers: NSHashTable<UIScrollView> { CoastScrollTouchFastPath.scrollers }

    @MainActor public static func registerCoastScroller(_ scroller: UIScrollView) {
        CoastScrollTouchFastPath.register(scroller)
    }

    /// Backed by `CoastScrollTouchFastPath.isEnabled` (on by default).
    /// Pass `ripul://perf?coastCatch=off` in Debug to A/B against stock UIKit hit testing.
    @MainActor static var catchesCoasts: Bool {
        get { CoastScrollTouchFastPath.isEnabled }
        set { CoastScrollTouchFastPath.isEnabled = newValue }
    }

    @MainActor public static func setCatchesCoasts(_ on: Bool) {
        install()
        CoastScrollTouchFastPath.isEnabled = on
    }

    /// `ripul://perf?listCatch=on`, an experiment: `coastCatch` for lists at rest too. A touch
    /// landing on a list (a UIKit collection or table view, as SwiftUI's `List` and `Form` are,
    /// or a chat list) is answered by the list's own hit test, found by walking UIKit's views
    /// front to back without SwiftUI's root. The root's search cost 15-20 ms of every scroll
    /// start on Settings on the 17 Pro Max (18 November 2026) and marked the root's graph dirty
    /// for the next commit. What it cannot see is SwiftUI content drawn over a list with no view
    /// of its own; a view in front (glass, a hosted overlay) stops the catch.
    @MainActor static var catchesLists = false

    @MainActor public static func setCatchesLists(_ on: Bool) {
        install()
        catchesLists = on
    }

    /// The deepest view at `point` (in `view`'s space) found UIKit's way, frontmost first, and
    /// the list it is in. nil when the frontmost view there is not inside a list.
    @MainActor static func listHit(in window: UIWindow, at point: CGPoint, event: UIEvent?) -> (list: UIScrollView, hit: UIView)? {
        func isList(_ view: UIView) -> UIScrollView? {
            guard let scroller = view as? UIScrollView else { return nil }
            if scroller is UICollectionView || scroller is UITableView || coastScrollers.contains(scroller) { return scroller }
            return nil
        }
        // The lists under the point, found UIKit's way (frames only, no SwiftUI): the walk
        // enters only views that hold one of them.
        var lists: [UIScrollView] = []
        func collect(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let list = isList(view), list.bounds.contains(list.convert(point, from: window)) { lists.append(list) }
            for sub in view.subviews { collect(sub) }
        }
        collect(window)
        var current: UIView = window
        var local = point
        var path: [String] = []
        func miss(_ why: String) -> (list: UIScrollView, hit: UIView)? {
            lastMiss = why + " at " + path.suffix(4).joined(separator: " > ")
            return nil
        }
        while true {
            path.append(String(String(describing: type(of: current)).prefix(48)))
            if let list = isList(current) {
                let inset = list.adjustedContentInset
                let visible = CGRect(x: list.bounds.minX, y: list.bounds.minY + inset.top, width: list.bounds.width,
                                     height: list.bounds.height - inset.top - inset.bottom)
                guard visible.contains(local) else { return miss("outside the list's visible part") }
                guard let hit = list.hitTest(local, with: event) else { return miss("the list's hit test found nothing") }
                return (list, hit)
            }
            // Front to back, as UIKit does. A view in front that holds no list is asked alone
            // whether it takes the touch (its own hit test, not the root's): one that passes
            // touches through, an overlay of the whole screen, says no and the walk goes on
            // behind it; one that takes it keeps it, and the touch goes the usual way.
            var next: UIView?
            for sub in current.subviews.reversed() where !sub.isHidden && sub.alpha > 0.01 && sub.isUserInteractionEnabled {
                let inSub = sub.convert(local, from: current)
                guard sub.bounds.contains(inSub) else { continue }
                if lists.contains(where: { $0.isDescendant(of: sub) }) { next = sub; local = inSub; break }
                if let taker = sub.hitTest(inSub, with: event) {
                    path.append(String(String(describing: type(of: sub)).prefix(48)))
                    return miss("in front, \(String(String(describing: type(of: taker)).prefix(48))) takes it")
                }
            }
            guard let found = next else { return miss(lists.isEmpty ? "no list under the point" : "no subview at the point") }
            current = found
        }
    }

    /// Why the last walk found no list, for `[TOUCHHIT]`.
    @MainActor static var lastMiss = ""

    static func phases(_ event: UIEvent) -> String {
        guard let touches = event.allTouches, !touches.isEmpty else { return "none" }
        let names: [String] = touches.map {
            switch $0.phase {
            case .began: "began"
            case .moved: "moved"
            case .stationary: "still"
            case .ended: "ended"
            case .cancelled: "cancelled"
            default: "other"
            }
        }
        return Set(names).sorted().joined(separator: "+")
    }

    // MARK: - The attribute graph's size

    private typealias Describe = @convention(c) (UnsafeRawPointer?, CFDictionary) -> Unmanaged<AnyObject>?

    /// `ripul://perf?graphCensus=1`: how many nodes SwiftUI's attribute graph holds, by
    /// context (one for each hosting view's graph), and which views each holds the most of,
    /// counted by their body nodes. Every touch's hit test marks the root's positions dirty
    /// and every render does the same, so the cost follows what those graphs hold
    /// (15 November 2026). `AGGraphDescription` is AttributeGraph's own debug description;
    /// it is looked up by name, so this is compiled into Debug builds only.
    @MainActor public static func logGraphCensus() {
        guard !DebugProbes.off else { return }
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AGGraphDescription") else {
            RipulLog.log("[GRAPHCENSUS] AGGraphDescription not found")
            return
        }
        let describe = unsafeBitCast(symbol, to: Describe.self)
        let started = CACurrentMediaTime()
        guard let description = describe(nil, ["format": "graph/dict"] as CFDictionary)?.takeUnretainedValue() as? NSDictionary,
              let graphs = description["graphs"] as? NSArray else {
            RipulLog.log("[GRAPHCENSUS] no description")
            return
        }
        RipulLog.log(String(format: "[GRAPHCENSUS] %d graphs, described in %.0f ms", graphs.count,
                            (CACurrentMediaTime() - started) * 1000))
        for case let graph as NSDictionary in graphs {
            let types = (graph["types"] as? NSArray) ?? []
            let nodes = (graph["nodes"] as? NSArray) ?? []
            func typeName(_ node: Any) -> String {
                guard let node = node as? NSDictionary, let index = (node["type"] as? NSNumber)?.intValue,
                      index >= 0, index < types.count, let type = types[index] as? NSDictionary else { return "?" }
                return (type["name"] as? String) ?? (type["description"] as? String) ?? "?"
            }
            var byType: [String: Int] = [:]
            for node in nodes { byType[typeName(node), default: 0] += 1 }
            RipulLog.log("[GRAPHCENSUS] graph \(graph["id"] ?? "?"): \(nodes.count) nodes, \(types.count) types")
            for (name, count) in byType.sorted(by: { $0.value > $1.value }).prefix(25) {
                RipulLog.log("[GRAPHCENSUS]   \(count) \(name.prefix(160))")
            }
            // Each context's share, and the views it holds the most of (body nodes name them).
            guard let subgraphs = graph["subgraphs"] as? NSArray else { continue }
            var contextNodes: [String: Int] = [:]
            var contextViews: [String: [String: Int]] = [:]
            for case let subgraph as NSDictionary in subgraphs {
                let context = "\(subgraph["context_id"] ?? "?")"
                let members = (subgraph["nodes"] as? NSArray) ?? []
                contextNodes[context, default: 0] += members.count
                for member in members {
                    guard let index = (member as? NSNumber)?.intValue, index >= 0, index < nodes.count else { continue }
                    let name = typeName(nodes[index])
                    guard name.contains("Body<"), let view = Self.bodyView(name) else { continue }
                    contextViews[context, default: [:]][view, default: 0] += 1
                }
            }
            for (context, count) in contextNodes.sorted(by: { $0.value > $1.value }).prefix(12) {
                let views = (contextViews[context] ?? [:]).sorted { $0.value > $1.value }.prefix(10)
                    .map { "\($0.key.prefix(60))×\($0.value)" }.joined(separator: ", ")
                RipulLog.log("[GRAPHCENSUS]   context \(context): \(count) nodes | \(views)")
            }
        }
    }

    /// The view a body node belongs to: `ViewBodyAccessor<HomeScreen>` inside
    /// `DynamicBody<…>` or `StaticBody<…>`, without its module.
    private static func bodyView(_ name: String) -> String? {
        guard let accessor = name.range(of: "BodyAccessor<") else { return nil }
        var depth = 1
        var end = accessor.upperBound
        while end < name.endIndex, depth > 0 {
            if name[end] == "<" { depth += 1 } else if name[end] == ">" { depth -= 1 }
            if depth > 0 { end = name.index(after: end) }
        }
        let full = String(name[accessor.upperBound..<end])
        return full.split(separator: ".").last.map(String.init) ?? full
    }
}
#endif

extension UIWindow {
    /// After `CoastScrollTouchFastPath.installWindowHookIfNeeded`, the original hit test.
    @objc func ripul_timedHitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        #if DEBUG
        let started = CACurrentMediaTime()
        #endif
        if let fast = CoastScrollTouchFastPath.fastHitTest(in: self, at: point, event: event) {
            switch fast {
            case .coast(let list):
                CoastScrollTouchFastPath.caughtList = list
                #if DEBUG
                ChatSlideProbe.mark(String(format: "window.hitTest caught coast %.2fms", (CACurrentMediaTime() - started) * 1000))
                #endif
                return list
            case .frontSibling(let frontHit):
                #if DEBUG
                let ms = (CACurrentMediaTime() - started) * 1000
                if ms >= 1 {
                    ChatSlideProbe.mark(String(format: "window.hitTest front %.2fms hit=%@", ms, String(describing: type(of: frontHit))))
                }
                #endif
                return frontHit
            case .restContainer(let hit):
                #if DEBUG
                let ms = (CACurrentMediaTime() - started) * 1000
                if ms >= 1 {
                    ChatSlideProbe.mark(String(format: "window.hitTest rest %.2fms hit=%@", ms, String(describing: type(of: hit))))
                }
                if TouchDispatchProbe.logsEveryTouch, ms >= 2 {
                    let line = String(format: "[TOUCHHIT] %.1fms rest hit=%@", ms, String(String(describing: type(of: hit)).prefix(80)))
                    RipulLog.log(line)
                    PerfJournal.append(line)
                }
                #endif
                return hit
            }
        }
        #if DEBUG
        if TouchDispatchProbe.catchesLists, event?.type == .touches,
           let caught = TouchDispatchProbe.listHit(in: self, at: point, event: event) {
            ChatSlideProbe.mark(String(format: "window.hitTest caught list %.2fms", (CACurrentMediaTime() - started) * 1000))
            if TouchDispatchProbe.logsEveryTouch {
                let line = String(format: "[TOUCHHIT] %.1fms caught hit=%@", (CACurrentMediaTime() - started) * 1000,
                                  String(String(describing: type(of: caught.hit)).prefix(80)))
                RipulLog.log(line)
                PerfJournal.append(line)
            }
            return caught.hit
        }
        #endif
        let hit = ripul_timedHitTest(point, with: event)
        #if DEBUG
        let ms = (CACurrentMediaTime() - started) * 1000
        if ms >= 1 {
            let kind = event.map { $0.type == .touches ? "touches" : "type\($0.type.rawValue)" } ?? "nil"
            let hitName = hit.map { String(describing: type(of: $0)) } ?? "nothing"
            ChatSlideProbe.mark(String(format: "window.hitTest %.1fms event=%@ hit=%@", ms, kind, hitName))
            if TouchDispatchProbe.logsEveryTouch, ms >= 2, event?.type == .touches {
                var line = String(format: "[TOUCHHIT] %.1fms hit=%@", ms, String(hitName.prefix(80)))
                if TouchDispatchProbe.catchesLists { line += " | not caught: " + TouchDispatchProbe.lastMiss }
                RipulLog.log(line)
                PerfJournal.append(line)
            }
        }
        #endif
        return hit
    }

    /// After `CoastScrollTouchFastPath.installWindowHookIfNeeded`, the original delivery.
    @objc func ripul_timedSendEvent(_ event: UIEvent) {
        if CoastScrollTouchFastPath.tookShortcut, event.type == .touches,
           let touch = event.touches(for: self)?.first(where: { $0.phase == .began }) {
            CoastScrollTouchFastPath.heard(touch, in: self)
        }
        #if DEBUG
        let started = CACurrentMediaTime()
        #endif
        ripul_timedSendEvent(event)
        if CoastScrollTouchFastPath.caughtList != nil, event.type == .touches,
           event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true {
            CoastScrollTouchFastPath.caughtList = nil
        }
        #if DEBUG
        let ms = (CACurrentMediaTime() - started) * 1000
        if ms >= 1, event.type == .touches {
            let phases = TouchDispatchProbe.phases(event)
            ChatSlideProbe.mark(String(format: "window.sendEvent %@ %.1fms", phases, ms))
            // A finger landing: the whole delivery (recognizers, their delegates,
            // `touchesBegan`), not only the hit test, since a shortcut in the hit test once
            // moved the cost here (Codex, 15 November 2026).
            if TouchDispatchProbe.logsEveryTouch, phases.contains("began") {
                let line = String(format: "[TOUCHSEND] began %.1fms", ms)
                RipulLog.log(line)
                PerfJournal.append(line)
            }
        }
        #endif
    }
}
#endif
