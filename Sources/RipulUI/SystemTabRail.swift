#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// The system's tab bar where it stands at the side of the window as a rail
/// (an iPhone Duo, folded or open), read from public UIKit geometry. Its items
/// and glass are not inside the `UITabBar` view: UIKit hosts them in the tab
/// bar controller's own view, within the bar's strip.
@MainActor
package enum SystemTabRail {
    /// How far above the window's bottom edge the system tab rail's resting
    /// glass ends on the iPhone Duo (measured on hardware in both cover and
    /// open landscape orientations: 24pt). Used when aligning the split
    /// sessions list and chat composer flush with the rail.
    static let restingBottomGap: CGFloat = 24

    /// The tab bar controller whose bar stands at the side of `window` and is
    /// showing, with the bar's frame in window coordinates. Cheap: no walk of
    /// any views.
    package static func rail(in window: UIWindow) -> (controller: UITabBarController, frame: CGRect)? {
        guard let controller = tabBarController(from: window.rootViewController) else { return nil }
        if #available(iOS 18.0, *), controller.isTabBarHidden { return nil }
        let bar = controller.tabBar
        guard bar.window === window, isShowing(bar, in: window) else { return nil }
        let frame = bar.convert(bar.bounds, to: window)
        // Standing at the side: taller than wide. A bottom bar is the opposite.
        guard frame.height > frame.width, frame.intersects(window.bounds) else { return nil }
        return (controller, frame)
    }

    /// True when `window` (or the active key window) currently shows a vertical
    /// side tab rail. Seeds initial split-alignment state before the first
    /// UIKit layout pass.
    static func hasActiveRail(in window: UIWindow? = nil) -> Bool {
        guard let target = window ?? activeKeyWindow() else { return false }
        return rail(in: target) != nil
    }

    /// The tab bar controller's bar wherever it shows (at a side or along the bottom), with its
    /// frame in window coordinates; nil while hidden. For `PoseSource`.
    package static func bar(in window: UIWindow) -> (controller: UITabBarController, frame: CGRect)? {
        guard let controller = controller(in: window) else { return nil }
        if #available(iOS 18.0, *), controller.isTabBarHidden { return nil }
        let bar = controller.tabBar
        guard bar.window === window, isShowing(bar, in: window) else { return nil }
        let frame = bar.convert(bar.bounds, to: window)
        return frame.intersects(window.bounds) ? (controller, frame) : nil
    }

    /// The window's tab bar controller, its bar shown or not.
    package static func controller(in window: UIWindow) -> UITabBarController? {
        tabBarController(from: window.rootViewController)
    }

    /// Edges where a full-width chat column in `window` meets the system's tab rail,
    /// used to seed initial gutter state before the first UIKit layout pass so the
    /// chat does not measure every row once with a 12pt gutter and re-measure a turn
    /// later without it (`RailEdgesReader` still verifies against the view's own frame).
    package static func initialChatRailEdges(in window: UIWindow?) -> Edge.Set {
        guard let target = window ?? activeKeyWindow(),
              let rail = rail(in: target)?.frame else { return [] }
        let insets = target.safeAreaInsets
        let usableWidth = target.bounds.width - insets.left - insets.right
        guard usableWidth > 0, usableWidth < WorkspaceWidths.metadataMinimum else { return [] }
        let railOnRight = rail.midX > target.bounds.midX
        let rightToLeft = target.effectiveUserInterfaceLayoutDirection == .rightToLeft
        if railOnRight, insets.right > 0 {
            return [rightToLeft ? .leading : .trailing]
        }
        if !railOnRight, insets.left > 0, usableWidth < WorkspaceWidths.sessionAndChatMinimum {
            return [rightToLeft ? .trailing : .leading]
        }
        return []
    }

    private static func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let ordered = scenes.filter { $0.activationState == .foregroundActive }
            + scenes.filter { $0.activationState != .foregroundActive }
        for scene in ordered {
            if let key = scene.windows.last(where: { !$0.isHidden && $0.isKeyWindow && rail(in: $0) != nil }) {
                return key
            }
        }
        for scene in ordered {
            if let key = scene.windows.last(where: { !$0.isHidden && $0.isKeyWindow }) { return key }
        }
        for scene in ordered {
            if let front = scene.windows.last(where: { !$0.isHidden && $0.windowLevel == .normal && rail(in: $0) != nil }) {
                return front
            }
        }
        return ordered.lazy.flatMap { $0.windows.reversed() }.first(where: { !$0.isHidden && $0.windowLevel == .normal })
    }

    private static func isShowing(_ view: UIView, in window: UIWindow) -> Bool {
        var current: UIView? = view
        while let candidate = current, candidate !== window {
            if candidate.isHidden || candidate.alpha < 0.01 { return false }
            current = candidate.superview
        }
        return !view.bounds.isEmpty
    }

    private static func tabBarController(from root: UIViewController?) -> UITabBarController? {
        guard let root else { return nil }
        if let controller = root as? UITabBarController { return controller }
        for child in root.children {
            if let found = tabBarController(from: child) { return found }
        }
        return tabBarController(from: root.presentedViewController)
    }
}

/// The window's corner radii as UIKit resolves container-concentric corners
/// against it: the display's own corners for a full-screen window. Public API
/// (iOS 26); nil before it.
@MainActor
package enum WindowCornerRadii {
    package static func bottom(of window: UIWindow) -> (left: CGFloat, right: CGFloat)? {
        guard #available(iOS 26.0, *) else { return nil }
        let probe = UIView(frame: window.bounds)
        probe.isUserInteractionEnabled = false
        probe.alpha = 0
        probe.cornerConfiguration = .corners(radius: .containerConcentric())
        window.insertSubview(probe, at: 0)
        defer { probe.removeFromSuperview() }
        probe.setNeedsLayout()
        probe.layoutIfNeeded()
        return (probe.effectiveRadius(corner: .bottomLeft), probe.effectiveRadius(corner: .bottomRight))
    }
}
#endif
