#if os(iOS)
import UIKit

/// Something a pointer the app draws itself (a monitor's cursor, another phone's trackpad) can
/// drag, by a tap and a press that moves, where only a finger's pan could before (Peter, 19
/// November 2026: "There is no way to drag the floating window using the track pad").
@MainActor
public protocol RipulPointerDraggable: AnyObject {
    /// A drag starting at `point`, in `window`'s space: true takes it.
    func pointerDragBegan(at point: CGPoint, in window: UIWindow) -> Bool
    /// The pointer moved this far since the last call.
    func pointerDragMoved(by delta: CGVector)
    func pointerDragEnded()
}

/// Clicks and scrolls at a pointer the app draws itself, on a screen that takes no
/// touches: the monitor an iPhone draws on. iOS 27 gives an iPhone app a monitor only
/// as a picture (`ExternalNonInteractiveAccessory`), so a trackpad on the phone has to
/// press what is under its own cursor (the app's MonitorDeskMode.swift).
///
/// A click goes through `tap_element`'s ladder at the point (`ScreenActuationEngine`),
/// less the rungs that look beside the point: a UIKit control's actions, a SwiftUI
/// button's or row's accessibility action, a list cell's selection. All of it is public
/// API; the ladder's gesture recogniser rung is Debug-only there. A scroll sets the offset of the scroll view under the point, which
/// its delegate hears as it hears a finger.
@MainActor
public enum RipulPointerActions {
    /// What a click pressed: whether anything took it, the rung that did, and the ladder's trace.
    public struct Click {
        public let pressed: Bool
        public let via: String
        public let trace: String
    }

    /// Presses whatever is at `point`, in `window`'s coordinates. `excluding` is the
    /// cursor, which sits over everything and is never what is meant.
    public static func click(at point: CGPoint, in window: UIWindow, excluding: UIView? = nil) -> Click {
        guard let view = deepestView(at: point, in: window, excluding: excluding) else {
            return Click(pressed: false, via: "", trace: "nothing under the pointer")
        }
        let resolved = ScreenActuationEngine.resolveTap(on: view, matchId: nil, matchText: nil, at: point)
        // A pointer means what is under it. The ladder's band rungs find a control
        // beside the point in the same row, for an agent that pointed roughly; on a
        // monitor that pressed a row's "Show 2 chats under it" for a click on its
        // name (Peter's Duo, 18 November 2026), where the row itself was meant.
        let strict = resolved.candidates.filter { candidate in
            guard ["a11yBand(", "viewBand(", "a11yIsland("].contains(where: { candidate.token.hasPrefix($0) }) else {
                return true
            }
            // A control the band found level with the point and within its width (dx=0) is
            // under it, though: a tab bar's buttons are found no other way (Peter's Duo driven
            // from his 17 Pro Max, 19 November 2026: every click on a tab pressed nothing).
            // Controls only: anything else would fire its tap handler with no point to go on.
            if candidate.token.hasPrefix("viewBand("), candidate.token.hasSuffix(" dx=0)"),
               case .control(let control) = candidate.kind, control is UIControl {
                return true
            }
            return false
        }
        let outcome = ScreenActuationEngine.actuate(ScreenActuationEngine.ResolvedTarget(
            target: resolved.target, matchId: nil, matchText: nil, candidates: strict,
            pointMattered: resolved.pointMattered, resolveTrace: resolved.resolveTrace))
        return Click(pressed: outcome.success, via: outcome.via ?? "", trace: outcome.trace)
    }

    /// What a pointer pressed at `point` would drag: the nearest responder over the point that
    /// takes it (a floating panel, a remote screen), walking out from what a finger would touch.
    public static func draggable(at point: CGPoint, in window: UIWindow) -> RipulPointerDraggable? {
        var responder: UIResponder? = window.hitTest(point, with: nil)
        var hops = 0
        while let current = responder, hops < 40 {
            if let draggable = current as? RipulPointerDraggable, draggable.pointerDragBegan(at: point, in: window) {
                return draggable
            }
            responder = current.next
            hops += 1
        }
        return nil
    }

    /// What a right click at `point` offers: the custom accessibility actions of the smallest
    /// element there that has any. A glass list's row carries its own context menu that way
    /// under `ripulPointerOpensRows`.
    public static func actions(at point: CGPoint, in window: UIWindow, excluding: UIView? = nil) -> [UIAccessibilityCustomAction] {
        guard let view = deepestView(at: point, in: window, excluding: excluding) else { return [] }
        // The row's cell, or the whole hosting view outside a list: SwiftUI publishes its
        // elements from the hosting view, not from the leaf under the point.
        var root: UIView = view
        while !(root is UICollectionViewCell), let parent = root.superview, !(parent is UIWindow) { root = parent }
        let screenPoint = window.convert(point, to: window.screen.coordinateSpace)
        var best: (area: CGFloat, actions: [UIAccessibilityCustomAction])?
        var visited = 0
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 48, visited < 5000 else { return }
            visited += 1
            let frame = object.accessibilityFrame
            if let actions = object.accessibilityCustomActions, !actions.isEmpty, frame.contains(screenPoint) {
                let area = frame.width * frame.height
                if best == nil || area < best!.area { best = (area, actions) }
            }
            if let elements = object.accessibilityElements as? [NSObject] {
                for element in elements { visit(element, depth: depth + 1) }
            } else if let view = object as? UIView {
                for sub in view.subviews where !sub.isHidden && sub !== excluding { visit(sub, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        return best?.actions ?? []
    }

    /// Runs one of `actions(at:in:)`'s actions, as VoiceOver's actions rotor does.
    @discardableResult
    public static func perform(_ action: UIAccessibilityCustomAction) -> Bool {
        if let handler = action.actionHandler { return handler(action) }
        guard let target = action.target as? NSObject, target.responds(to: action.selector) else { return false }
        _ = target.perform(action.selector, with: action)
        return true
    }

    /// The frame, in `window`'s coordinates, of the list row under `point`: what a hover
    /// highlights. Only a list's cells; nil elsewhere (a chat message, a button).
    public static func rowFrame(at point: CGPoint, in window: UIWindow, excluding: UIView? = nil) -> CGRect? {
        var view = deepestView(at: point, in: window, excluding: excluding)
        while let current = view, !(current is UICollectionViewCell) { view = current.superview }
        guard let cell = view else { return nil }
        return cell.convert(cell.bounds, to: window)
    }

    /// The innermost scroll view under `point` with somewhere to go.
    public static func scrollView(at point: CGPoint, in window: UIWindow, excluding: UIView? = nil) -> UIScrollView? {
        var view = deepestView(at: point, in: window, excluding: excluding)
        while let current = view {
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled, canMove(scroll) { return scroll }
            view = current.superview
        }
        return nil
    }

    /// Moves `scrollView`'s content by `delta` points, kept within its content.
    /// Returns false at an edge, where there is nowhere further to go.
    @discardableResult
    public static func scroll(_ scrollView: UIScrollView, by delta: CGVector) -> Bool {
        let inset = scrollView.adjustedContentInset
        let minX = -inset.left, minY = -inset.top
        let maxX = max(minX, scrollView.contentSize.width + inset.right - scrollView.bounds.width)
        let maxY = max(minY, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
        let current = scrollView.contentOffset
        let next = CGPoint(x: min(max(current.x + delta.dx, minX), maxX),
                           y: min(max(current.y + delta.dy, minY), maxY))
        guard next != current else { return false }
        scrollView.setContentOffset(next, animated: false)
        return true
    }

    private static func canMove(_ scroll: UIScrollView) -> Bool {
        let inset = scroll.adjustedContentInset
        return scroll.contentSize.height + inset.top + inset.bottom > scroll.bounds.height + 1
            || scroll.contentSize.width + inset.left + inset.right > scroll.bounds.width + 1
    }

    /// The deepest, frontmost view at `point`, ignoring `isUserInteractionEnabled`
    /// (a screen nobody can touch may have it off), as the View Explorer's probe does.
    static func deepestView(at point: CGPoint, in window: UIWindow, excluding: UIView?) -> UIView? {
        // What a finger there would touch: UIKit's own hit test, which knows what takes
        // touches and the order SwiftUI draws in. On the phone's own screen, a full-window
        // background (SizeTransitionReader) is the last subview over the session list, and
        // the walk below took it for what was under the pointer (Peter's Duo driven from his
        // 17 Pro Max, 19 November 2026: no chat row opened, no list scrolled). The cursor's
        // layer takes no touches, so it is never what is hit.
        if let hit = window.hitTest(point, with: nil), hit !== window,
           !(excluding.map { hit.isDescendant(of: $0) } ?? false) {
            return hit
        }
        var best: UIView?
        func walk(_ view: UIView) {
            // Back to front: a later sibling that holds the point wins.
            for sub in view.subviews {
                guard sub !== excluding, !sub.isHidden, sub.alpha > 0.01 else { continue }
                let contains = sub.bounds.contains(sub.convert(point, from: window))
                // Zero-area containers clip nothing: SwiftUI nests full-size content under them.
                guard contains || sub.bounds.width < 1 || sub.bounds.height < 1 else { continue }
                if contains { best = sub }
                walk(sub)
            }
        }
        walk(window)
        return best
    }
}
#endif
