#if os(iOS) && DEBUG
import UIKit
import ObjectiveC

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
    @MainActor private static var installed = false
    /// `ripul://perf?touchTimes=on`: a `[TOUCHHIT]` line for every touch's first hit test of
    /// 2 ms or more, on any screen, measured or not, to compare screens.
    @MainActor static var logsEveryTouch = false

    @MainActor static func install() {
        guard !installed else { return }
        installed = true
        swizzle(#selector(UIWindow.hitTest(_:with:)), with: #selector(UIWindow.ripul_timedHitTest(_:with:)))
        swizzle(#selector(UIWindow.sendEvent(_:)), with: #selector(UIWindow.ripul_timedSendEvent(_:)))
    }

    /// `ripul://perf?touchTimes=on` (or `off`).
    @MainActor public static func setLogsEveryTouch(_ on: Bool) {
        install()
        logsEveryTouch = on
    }

    /// The chat lists in a window, for `catchesCoasts`.
    @MainActor static let coastScrollers = NSHashTable<UIScrollView>.weakObjects()

    @MainActor public static func registerCoastScroller(_ scroller: UIScrollView) {
        if !coastScrollers.contains(scroller) {
            coastScrollers.add(scroller)
        }
    }
    /// `ripul://perf?coastCatch=on`, an experiment: a touch landing on a coasting chat is
    /// answered by the window's hit test with the list itself, before SwiftUI's root
    /// hosting view is asked. Its hit test marked every position in the root's graph dirty
    /// and searched it again, 5-9 ms of each touch that stopped a coast. Measures whether
    /// the frame is then on time, or the cost only moves to UIKit's gesture-container search.
    @MainActor static var catchesCoasts = false

    @MainActor public static func setCatchesCoasts(_ on: Bool) {
        install()
        catchesCoasts = on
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

    /// The list a touch was caught for: later hit tests of the same touch (a recognizer's
    /// check as it begins) go to it too, though it stopped coasting as the touch landed.
    @MainActor static weak var caughtList: UIScrollView?

    /// A chat list in `window` that is coasting, with `point` (in the window) inside it.
    @MainActor static func coastingList(in window: UIWindow, at point: CGPoint) -> UIScrollView? {
        if let caught = caughtList, caught.window === window,
           caught.bounds.contains(caught.convert(point, from: window)) { return caught }
        for scroller in coastScrollers.allObjects where scroller.window === window && scroller.isDecelerating {
            let local = scroller.convert(point, from: window)
            let inset = scroller.adjustedContentInset
            let visible = CGRect(x: scroller.bounds.minX, y: scroller.bounds.minY + inset.top,
                                 width: scroller.bounds.width,
                                 height: scroller.bounds.height - inset.top - inset.bottom)
            if visible.contains(local) { return scroller }
        }
        return nil
    }

    /// On UIWindow itself: a method UIWindow only inherits is added to it first, so UIView's
    /// own (every view's hit test) is never the one exchanged.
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

extension UIWindow {
    /// After `TouchDispatchProbe.install`, the original hit test.
    @objc func ripul_timedHitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let started = CACurrentMediaTime()
        if TouchDispatchProbe.catchesCoasts, event?.type == .touches,
           let list = TouchDispatchProbe.coastingList(in: self, at: point) {
            TouchDispatchProbe.caughtList = list
            ChatSlideProbe.mark(String(format: "window.hitTest caught coast %.2fms", (CACurrentMediaTime() - started) * 1000))
            return list
        }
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
        let hit = ripul_timedHitTest(point, with: event)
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
        return hit
    }

    /// After `TouchDispatchProbe.install`, the original delivery.
    @objc func ripul_timedSendEvent(_ event: UIEvent) {
        let started = CACurrentMediaTime()
        ripul_timedSendEvent(event)
        if TouchDispatchProbe.caughtList != nil, event.type == .touches,
           event.allTouches?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) ?? true {
            TouchDispatchProbe.caughtList = nil
        }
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
    }
}
#endif
