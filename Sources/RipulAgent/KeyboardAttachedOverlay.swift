import SwiftUI

/// Coordinates are local to the composer container, not screen heights. This
/// avoids subtracting the tab bar twice when UIKit resizes its destination.
public enum ComposerKeyboardLayout {
    /// Resolves the effective bottom safe-area margin for a container frame in
    /// window space. Even when an ancestor SwiftUI wrapper (such as `CmsPageView`'s
    /// `.ignoresSafeArea(edges: .bottom)`) strips `view.safeAreaInsets.bottom` to 0,
    /// a container touching the bottom of the window still preserves the home
    /// indicator safe margin.
    public static func effectiveSafeBottom(
        viewSafeBottom: CGFloat,
        viewFrameInWindow: CGRect,
        windowBounds: CGRect,
        windowSafeBottom: CGFloat
    ) -> CGFloat {
        let distanceFromWindowBottom = max(0, windowBounds.maxY - viewFrameInWindow.maxY)
        let windowOverlap = max(0, windowSafeBottom - distanceFromWindowBottom)
        return max(max(0, viewSafeBottom), windowOverlap)
    }

    public static func bottomInset(bounds: CGRect, safeBottom: CGFloat, keyboard: CGRect?, docked: Bool) -> CGFloat {
        let resting = max(0, safeBottom)
        guard docked, let keyboard,
              !bounds.intersection(keyboard).isEmpty else { return resting }
        return max(resting, bounds.maxY - max(bounds.minY, keyboard.minY))
    }

    /// Raw keyboard overlap from `bounds.maxY` to `keyboard.minY` (0 when undocked
    /// or outside `bounds`), independent of safe area.
    public static func rawKeyboardOverlap(bounds: CGRect, keyboard: CGRect?, docked: Bool) -> CGFloat {
        guard docked, let keyboard,
              !bounds.intersection(keyboard).isEmpty else { return 0 }
        return max(0, bounds.maxY - max(bounds.minY, keyboard.minY))
    }

    /// Move only the distance the composer travels from its resting baseline.
    /// Keeping the web's resting padding avoids a second, asynchronous DOM
    /// inset change while the native surfaces are animating.
    public static func webShift(bounds: CGRect, safeBottom: CGFloat, navigationInset: CGFloat,
                         keyboard: CGRect?, docked: Bool) -> CGFloat {
        let resting = max(0, safeBottom) + max(0, navigationInset)
        return max(0, bottomInset(bounds: bounds, safeBottom: resting, keyboard: keyboard, docked: docked) - resting)
    }
}

/// Where the composer rests with the keyboard down. Normally 8pt above the
/// container's bottom safe inset, which on a phone with a bottom tab bar keeps
/// it clear of the bar and the home indicator. Where the system's tab bar
/// stands at the side as a rail (all iPhone Duo side-rail poses: closed in
/// portrait or landscape, open in landscape split, or open in landscape docked
/// left or right), nothing runs along the bottom, so both the composer and the
/// sessions list align flush with the system tab rail's 24pt resting bottom
/// edge (`bottomGap`, 24pt) to eliminate bottom-edge stepping across columns
/// (Peter, 24 November 2026). Standard iPhones, iPads and the open Duo held
/// upright have `besideRail == false` and keep their usual place.
enum ComposerRestingLayout {
    /// A display corner this round or less counts as square (the Duo cover's
    /// hinge-side corners read 8pt; an iPhone's read 55 to 62).
    static let squareCorner: CGFloat = 12
    /// How far above the window's bottom edge the composer rests beside the
    /// iPhone Duo's vertical tab rail: matches the system rail's 24pt resting
    /// bottom edge so the sessions list, composer, and tab rail share one flat
    /// baseline across all Duo side-rail poses.
    static let bottomGap: CGFloat = 24

    /// How far below its usual resting place the composer rests, in points (0
    /// for the usual place). Window coordinates throughout.
    /// - usualBottom: the composer's bottom edge at its usual resting place.
    /// - windowMaxY: the window's bottom edge.
    /// - composerMinX, composerMaxX: the composer's ends.
    /// - windowWidth, bottomLeftRadius, bottomRightRadius: the window and its
    ///   bottom corners, retained for callers/tests.
    /// - besideRail: the tab bar stands at the side, not along the bottom.
    static func drop(usualBottom: CGFloat, windowMaxY: CGFloat,
                     composerMinX: CGFloat, composerMaxX: CGFloat, windowWidth: CGFloat,
                     bottomLeftRadius: CGFloat, bottomRightRadius: CGFloat, besideRail: Bool) -> CGFloat {
        guard besideRail else { return 0 }
        return max(0, windowMaxY - bottomGap - usualBottom)
    }
}

/// The chat's resting content clearance has two independent measurements:
/// the expanded composer body and the space occupied by navigation below it.
/// Never substitute a compact-frame height while scrolling through a morph.
public enum ComposerContentLayout {
    public static let scrollButtonHeight: CGFloat = 64
    /// The compact composer's body height inside its host (`compactHeight`
    /// plus the 8pt top spacing that folds away when collapsed).
    public static let compactInputHeight: CGFloat = ComposerChromeLayout.compactHeight + 8

    public static func expandedInputHeight(hostHeight: CGFloat, progress: CGFloat) -> CGFloat? {
        guard progress == 0, hostHeight > scrollButtonHeight, hostHeight.isFinite else { return nil }
        return hostHeight - scrollButtonHeight
    }

    public static func bottomClearance(inputHeight: CGFloat, navigationInset: CGFloat,
                                safeBottom: CGFloat, keyboardHeight: CGFloat = 0,
                                collapsed: Bool = false) -> CGFloat {
        let body = collapsed && inputHeight > 0 ? min(inputHeight, compactInputHeight) : inputHeight
        let navigation = collapsed ? 0 : navigationInset
        return max(0, body) + max(0, navigation) + max(0, safeBottom)
            + max(0, keyboardHeight) + 8 + 8 // below composer, then above it
    }
}

/// Resting coordinates are independent of keyboard animation and content size.
/// The same progress changes horizontal space and vertical placement together.
public enum ComposerChromeLayout {
    /// The pill the composer's body folds to beside the navigation button.
    public static let compactHeight: CGFloat = 48

    /// How far the composer's centre descends from full to compact, for a
    /// thumb pushing it down to follow: its bottom edge drops by the
    /// navigation's clearance, and its body folds to the pill about that
    /// centre. Both are linear in progress, so the centre is too.
    public static func pushTravel(navigationInset: CGFloat, bodyHeight: CGFloat) -> CGFloat {
        // Not measured yet, the body is taken not to fold at all.
        let fold = bodyHeight > 0 ? (bodyHeight - compactHeight) / 2 : 0
        return max(0, max(0, navigationInset) + fold)
    }

    /// Normalises a converted navigation-bar frame against `bounds`. If a pose
    /// shrink (e.g. open Duo -> smaller window) temporarily leaves a stale
    /// frame below `bounds.maxY`, falls back to `contentBottomInset` above
    /// `safeBottom` so the composer never collapses behind the visible tab bar.
    public static func resolvedNavigationFrame(
        _ navigation: CGRect,
        in bounds: CGRect,
        safeBottom: CGFloat,
        contentBottomInset: CGFloat
    ) -> CGRect {
        guard navigation.height > 0 else { return navigation }
        if navigation.minY >= bounds.maxY - 1, contentBottomInset > 0 {
            var adjusted = navigation
            adjusted.origin.y = bounds.maxY - max(0, safeBottom) - contentBottomInset
            return adjusted
        }
        return navigation
    }

    public static func placement(bounds: CGRect, safeBottom: CGFloat, safeLeading: CGFloat, safeTrailing: CGFloat = 0,
                          navigation: CGRect, progress: CGFloat, bounce: CGFloat,
                          keyboardInset: CGFloat,
                          compactTrailingInset: CGFloat = 0) -> (leading: CGFloat, trailing: CGFloat, bottom: CGFloat) {
        let p = min(1, max(0, progress))
        let expanded = max(safeBottom, bounds.maxY - navigation.minY)
        let resting = expanded + (safeBottom - expanded) * p
        let leading = max(0, navigation.minX + 48 + 10 - 12 - safeLeading) * p
        // The compact pair shares the native platter's two outer edges. Its
        // right edge must leave the same gutter as the compact button's left;
        // retaining the expanded composer's 12pt gutter shifted the pair right.
        // When a trailing accessory pill shares the compact row, yield its
        // width + gap linearly along the same `p` so there is no mid-fold jump.
        let trailingBase = max(0, bounds.maxX - safeTrailing - navigation.maxX - 12)
        let trailing = (trailingBase + max(0, compactTrailingInset)) * p
        let keyboardCoversChrome = keyboardInset > resting
        return (leading, trailing, -(max(keyboardInset, resting) + 8) + (keyboardCoversChrome ? 0 : bounce))
    }
}

#if os(iOS)
import UIKit
import Combine

@MainActor
enum ComposerKeyboardAnimation {
    static func perform(_ note: Notification, changes: @escaping () -> Void) {
        let duration = note.name == UIResponder.keyboardDidChangeFrameNotification ? 0
            : (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0)
        let curve = note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? 0
        if duration > 0 {
            UIView.animate(withDuration: duration, delay: 0,
                           options: [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState, .allowUserInteraction],
                           animations: changes)
        } else {
            UIView.performWithoutAnimation(changes)
        }
    }
}

/// UIKit owns positioning and uses the keyboard's frame, duration and curve.
/// No per-frame SwiftUI state or second spring is involved. Keyboard layout
/// guides were measured stuck at rest in the tab-hosted view hierarchy.
@available(iOS 16.0, *)
struct KeyboardAttachedOverlay<Content: View>: UIViewControllerRepresentable {
    @Environment(\.ripulComposerChrome) private var environmentChrome
    var explicitChrome: RipulComposerChrome? = nil
    private var chrome: RipulComposerChrome? { explicitChrome ?? environmentChrome }
    let content: Content
    var onHeightChange: ((CGFloat) -> Void)?
    /// How far below its usual resting place the composer rests (see
    /// `ComposerRestingLayout`), so the chat can keep its gap above it.
    var onRestingDropChange: ((CGFloat) -> Void)?
    /// How far above the window's bottom safe area the composer rests, where its own
    /// view's safe area holds a bar beneath it (the system tab bar), so the chat can
    /// keep its gap above it.
    var onRestingLiftChange: ((CGFloat) -> Void)?

    /// Whether the top `ComposerContentLayout.scrollButtonHeight` strip of
    /// `host.view` passes touches through outside registered hit regions.
    /// `AgentView` places a jump-to-bottom button strip above the composer (`true`);
    /// pushed room topics (`QuestionThreadView`) and browser bars pass `false` so
    /// taps anywhere inside the bar reach its controls.
    var reservesTopScrollButtonStrip = true
    /// When true (e.g. Browser URL editing or web-page keyboard pill), pins the
    /// bar full-width at `progress == 0` above the keyboard even if a fold spring
    /// is still settling.
    var ignoresFold = false
    /// When true (`AgentView` inside `ChatOwnLayer`), also pauses shared
    /// `workspaceChrome` observation whenever `ComposerChromeRest.offTab` is true,
    /// because `ChatOwnLayer` holds its root view with `screenIsShown == true` while
    /// covered by Home or another tab.
    var ignoresChromeWhenOffTab = false
    /// Reports live UIKit keyboard overlap (in container points) and whether web
    /// content holds first responder (`WKWebView` / `KeyboardPageContentResponder`).
    var onKeyboardStateChange: ((CGFloat, Bool) -> Void)?

    init(chrome: RipulComposerChrome? = nil,
         onHeightChange: ((CGFloat) -> Void)? = nil, onRestingDropChange: ((CGFloat) -> Void)? = nil,
         onRestingLiftChange: ((CGFloat) -> Void)? = nil,
         reservesTopScrollButtonStrip: Bool = true,
         ignoresFold: Bool = false,
         ignoresChromeWhenOffTab: Bool = false,
         onKeyboardStateChange: ((CGFloat, Bool) -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.explicitChrome = chrome
        self.content = content()
        self.onHeightChange = onHeightChange
        self.onRestingDropChange = onRestingDropChange
        self.onRestingLiftChange = onRestingLiftChange
        self.reservesTopScrollButtonStrip = reservesTopScrollButtonStrip
        self.ignoresFold = ignoresFold
        self.ignoresChromeWhenOffTab = ignoresChromeWhenOffTab
        self.onKeyboardStateChange = onKeyboardStateChange
    }

    func makeUIViewController(context: Context) -> KeyboardAttachedOverlayController {
        KeyboardAttachedOverlayController(content: AnyView(content), chrome: chrome, environment: context.environment,
                                          onHeightChange: onHeightChange, onRestingDropChange: onRestingDropChange,
                                          onRestingLiftChange: onRestingLiftChange,
                                          reservesTopScrollButtonStrip: reservesTopScrollButtonStrip,
                                          ignoresFold: ignoresFold,
                                          ignoresChromeWhenOffTab: ignoresChromeWhenOffTab,
                                          onKeyboardStateChange: onKeyboardStateChange)
    }

    func updateUIViewController(_ controller: KeyboardAttachedOverlayController, context: Context) {
        // Updating the same hosting controller preserves the editor, draft,
        // selection and first responder across bridge/environment changes.
        controller.update(content: AnyView(content), chrome: chrome, environment: context.environment,
                          onHeightChange: onHeightChange, onRestingDropChange: onRestingDropChange,
                          onRestingLiftChange: onRestingLiftChange,
                          reservesTopScrollButtonStrip: reservesTopScrollButtonStrip,
                          ignoresFold: ignoresFold,
                          ignoresChromeWhenOffTab: ignoresChromeWhenOffTab,
                          onKeyboardStateChange: onKeyboardStateChange)
    }
}

/// Composers that run past a side of their window. Peter's Duo turned from landscape to upright
/// with the chat's cover in place left one at 753 in a 669 window, the landscape rail's 84 past
/// the right edge, for minutes (23 November 2026). For the chat layer's repair and the layout
/// check, in any build.
@available(iOS 16.0, *)
@MainActor
public enum ComposerOverflow {
    /// Each composer overlay under `root` whose container straddles a side of `window`, as
    /// "composer <frame> container <frame>". A container wholly off the window (a chat slid
    /// away) is not counted.
    public static func outside(under root: UIViewController, in window: UIWindow) -> [String] {
        KeyboardAttachedOverlayController.overflowing(under: root, in: window)
    }

    /// For the first composer past a side (or with `onlyPast` false, the first one shown): its
    /// container and each view above it up to `root`'s view, as "Type x+width safe=t,l,b,r", to
    /// find the first one wider than the window or holding a horizontal inset it shouldn't.
    public static func ancestry(under root: UIViewController, in window: UIWindow, onlyPast: Bool = true) -> String? {
        KeyboardAttachedOverlayController.overflowingAncestry(under: root, in: window, onlyPast: onlyPast)
    }
}

#if DEBUG
/// The composers' frames against their window, for the host's rotation test.
@available(iOS 16.0, *)
@MainActor
public enum ComposerFrames {
    public static func describe(in window: UIWindow) -> [String] {
        KeyboardAttachedOverlayController.debugFrames(in: window)
    }

    /// Focuses the first visible chat composer in any of the app's windows, for a test that
    /// needs the keyboard up (a device tool's tap does not reach the composer's overlay).
    @discardableResult
    public static func focusComposer() -> Bool {
        // Only a composer a person could see: the shell stays in the window, hidden, under a
        // chat's cover, and its composer took the focus with no keyboard coming up. Of those
        // seen, the frontmost (the last in drawing order).
        func shown(_ view: UIView) -> Bool {
            var next: UIView? = view
            while let current = next {
                if current.isHidden || current.alpha < 0.01 { return false }
                next = current.superview
            }
            return true
        }
        var found: ChatTextView?
        func find(_ view: UIView) {
            if let text = view as? ChatTextView, text.window != nil, shown(text) { found = text }
            view.subviews.forEach(find)
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).filter { !$0.isHidden }
        windows.forEach(find)
        return found?.becomeFirstResponder() ?? false
    }
}
#endif

@available(iOS 16.0, *)
final class KeyboardAttachedOverlayController: UIViewController {
    #if DEBUG
    /// Every composer overlay in `window`, its frame and its container's, against the window:
    /// for a rotation test (`ripul://perf?rotate=`, through `ComposerFrames`).
    static func debugFrames(in window: UIWindow) -> [String] {
        var found: [String] = []
        func visit(_ controller: UIViewController) {
            if let overlay = controller as? KeyboardAttachedOverlayController, overlay.view.window === window {
                let composer = overlay.host.view.convert(overlay.host.view.bounds, to: window)
                let container = overlay.view.convert(overlay.view.bounds, to: window)
                let outside = composer.maxX > window.bounds.maxX + 0.5 || composer.minX < -0.5
                found.append("composer \(NSCoder.string(for: composer)) container \(NSCoder.string(for: container))\(overlay.view.isHidden ? " hidden" : "")\(outside ? " OUTSIDE" : "")")
            }
            controller.children.forEach(visit)
            if let presented = controller.presentedViewController, presented.presentingViewController === controller { visit(presented) }
        }
        if let root = window.rootViewController { visit(root) }
        return found
    }
    #endif

    /// `ComposerOverflow.outside`: overlays under `root`, in `window` and shown, whose container
    /// straddles the window's left or right edge.
    static func overflowing(under root: UIViewController, in window: UIWindow) -> [String] {
        var found: [String] = []
        let edges = window.bounds
        func visit(_ controller: UIViewController) {
            if let overlay = controller as? KeyboardAttachedOverlayController, overlay.view.window === window,
               !overlay.view.isHidden {
                let container = overlay.view.convert(overlay.view.bounds, to: window)
                let pastRight = container.minX < edges.maxX - 0.5 && container.maxX > edges.maxX + 0.5
                let pastLeft = container.maxX > edges.minX + 0.5 && container.minX < edges.minX - 0.5
                if pastRight || pastLeft {
                    let composer = overlay.host.view.convert(overlay.host.view.bounds, to: window)
                    found.append("composer \(NSCoder.string(for: composer)) container \(NSCoder.string(for: container))")
                }
            }
            controller.children.forEach(visit)
            if let presented = controller.presentedViewController, presented.presentingViewController === controller {
                visit(presented)
            }
        }
        visit(root)
        return found
    }

    /// `ComposerOverflow.ancestry`.
    static func overflowingAncestry(under root: UIViewController, in window: UIWindow, onlyPast: Bool) -> String? {
        let edges = window.bounds
        var first: KeyboardAttachedOverlayController?
        func visit(_ controller: UIViewController) {
            guard first == nil else { return }
            if let overlay = controller as? KeyboardAttachedOverlayController, overlay.view.window === window,
               !overlay.view.isHidden {
                let container = overlay.view.convert(overlay.view.bounds, to: window)
                if !onlyPast || (container.minX < edges.maxX - 0.5 && container.maxX > edges.maxX + 0.5)
                    || (container.maxX > edges.minX + 0.5 && container.minX < edges.minX - 0.5) {
                    first = overlay
                    return
                }
            }
            controller.children.forEach(visit)
            if let presented = controller.presentedViewController, presented.presentingViewController === controller {
                visit(presented)
            }
        }
        visit(root)
        guard let overlay = first else { return nil }
        var chain: [String] = []
        var view: UIView? = overlay.view
        while let current = view {
            let frame = current.convert(current.bounds, to: window)
            let name = String(describing: type(of: current)).prefix(28)
            let safe = current.safeAreaInsets
            chain.append("\(name) \(Int(frame.minX))+\(Int(frame.width)) safe=\(Int(safe.top)),\(Int(safe.left)),\(Int(safe.bottom)),\(Int(safe.right))")
            if current === root.viewIfLoaded { break }
            view = current.superview
        }
        return chain.joined(separator: " < ")
    }

    let host: UIHostingController<AnyView>
    private var bottomConstraint: NSLayoutConstraint?
    private var keyboardFrame: CGRect?
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var chrome: RipulComposerChrome?
    private let inactiveChrome = RipulComposerChrome()
    private var chromeSubscription: AnyCancellable?
    private var offTabSubscription: AnyCancellable?
    private let foldRelay = ComposerFoldRelay()
    private var lastAppliedCompactTrailingInset: CGFloat = 0
    private var lastChromeTrace = ""
    private var onHeightChange: ((CGFloat) -> Void)?
    private var lastExpandedHeight: CGFloat?
    private var heightReportScheduled = false
    private var onRestingDropChange: ((CGFloat) -> Void)?
    /// How far below its usual resting place the composer rests: beside the
    /// system's tab rail on a square bottom, just clear of the home indicator.
    private(set) var restingDrop: CGFloat = 0
    /// The part of it this container has room for (see `measureRestingDrop`).
    private(set) var appliedRestingDrop: CGFloat = 0
    private var reportedRestingDrop: CGFloat = 0
    private var onRestingLiftChange: ((CGFloat) -> Void)?
    /// How far above the window's bottom safe area the composer rests: its own view's
    /// safe area also holds the system tab bar beneath it (the open iPhone Duo held
    /// upright). Zero where the composer is placed against the shared bar.
    private var restingLift: CGFloat = 0
    private var reportedRestingLift: CGFloat = 0
    /// The window geometry `restingDrop` was measured for.
    private var restingDropKey: [CGFloat] = []
    /// The slide carrying the chat, if any: the composer rests where the chat
    /// rests, not where a swipe has it.
    private var slide: SlideDisplacement?
    /// The chrome resting under the list, when the host keeps it (`ComposerChromeRest`).
    private var rest: ComposerChromeRest?
    /// Watches the window's system `UITabBar` so the composer re-measures when
    /// the Duo rail appears or hides at an unchanged window size/safe area
    /// (on the cover screen the camera strip already reserves the 84pt inset).
    private weak var watchedTabController: UITabBarController?
    private weak var watchedTabBar: UITabBar?
    private var tabBarProbe: TabBarLayoutProbe?
    private var tabBarHiddenWatch: NSKeyValueObservation?
    private var tabControllerHiddenWatch: NSKeyValueObservation?
    private var tabBarRecheckScheduled = false
    private var reservesTopScrollButtonStrip = true
    private var ignoresFold = false
    private var ignoresChromeWhenOffTab = false
    private var screenIsShown = true
    private var onKeyboardStateChange: ((CGFloat, Bool) -> Void)?
    private var lastReportedKeyboardOverlap: CGFloat = 0
    private var lastReportedKeyboardWebContent = false
    private var latestKeyboardOverlap: CGFloat = 0
    private var keyboardReportScheduled = false

    private var isChromeFollowActive: Bool {
        screenIsShown
            && rest?.isResting != true
            && !(ignoresChromeWhenOffTab && ComposerChromeRest.offTab)
    }

    private func syncFoldRelay(progress: CGFloat? = nil) {
        let next: CGFloat
        if ignoresFold || !isChromeFollowActive || !NativeChatPerformance.foldPartFollows("composer") {
            next = 0
        } else {
            next = progress ?? chrome?.frame.progress ?? 0
        }
        foldRelay.setProgress(next)
    }

    init(content: AnyView, chrome: RipulComposerChrome?, environment: EnvironmentValues,
         onHeightChange: ((CGFloat) -> Void)? = nil, onRestingDropChange: ((CGFloat) -> Void)? = nil,
         onRestingLiftChange: ((CGFloat) -> Void)? = nil,
         reservesTopScrollButtonStrip: Bool = true,
         ignoresFold: Bool = false,
         ignoresChromeWhenOffTab: Bool = false,
         onKeyboardStateChange: ((CGFloat, Bool) -> Void)? = nil) {
        let host = TimedHostingController(rootView: content)
        host.timerName = "composer"
        self.host = host
        self.reservesTopScrollButtonStrip = reservesTopScrollButtonStrip
        self.ignoresFold = ignoresFold
        self.ignoresChromeWhenOffTab = ignoresChromeWhenOffTab
        self.onKeyboardStateChange = onKeyboardStateChange
        super.init(nibName: nil, bundle: nil)
        if ignoresChromeWhenOffTab {
            offTabSubscription = ComposerChromeRest.offTabPublisher.sink { [weak self] offTab in
                guard let self else { return }
                self.syncFoldRelay()
                if !offTab, self.isViewLoaded {
                    if self.updateBottomConstraint() { self.view.setNeedsLayout() }
                }
            }
        }
        update(content: content, chrome: chrome, environment: environment, onHeightChange: onHeightChange,
               onRestingDropChange: onRestingDropChange, onRestingLiftChange: onRestingLiftChange,
               reservesTopScrollButtonStrip: reservesTopScrollButtonStrip,
               ignoresFold: ignoresFold,
               ignoresChromeWhenOffTab: ignoresChromeWhenOffTab,
               onKeyboardStateChange: onKeyboardStateChange)
    }

    func update(content: AnyView, chrome: RipulComposerChrome?, environment: EnvironmentValues,
                onHeightChange: ((CGFloat) -> Void)? = nil, onRestingDropChange: ((CGFloat) -> Void)? = nil,
                onRestingLiftChange: ((CGFloat) -> Void)? = nil,
                reservesTopScrollButtonStrip: Bool = true,
                ignoresFold: Bool = false,
                ignoresChromeWhenOffTab: Bool = false,
                onKeyboardStateChange: ((CGFloat, Bool) -> Void)? = nil) {
        self.onHeightChange = onHeightChange
        self.onRestingDropChange = onRestingDropChange
        self.onRestingLiftChange = onRestingLiftChange
        self.reservesTopScrollButtonStrip = reservesTopScrollButtonStrip
        let ignoresFoldChanged = self.ignoresFold != ignoresFold
        self.ignoresFold = ignoresFold
        if self.ignoresChromeWhenOffTab != ignoresChromeWhenOffTab {
            self.ignoresChromeWhenOffTab = ignoresChromeWhenOffTab
            if ignoresChromeWhenOffTab {
                offTabSubscription = ComposerChromeRest.offTabPublisher.sink { [weak self] offTab in
                    guard let self else { return }
                    self.syncFoldRelay()
                    if !offTab, self.isViewLoaded {
                        if self.updateBottomConstraint() { self.view.setNeedsLayout() }
                    }
                }
            } else {
                offTabSubscription = nil
            }
        }
        let shownChanged = self.screenIsShown != environment.screenIsShown
        self.screenIsShown = environment.screenIsShown
        self.onKeyboardStateChange = onKeyboardStateChange
        if isViewLoaded {
            (view as? KeyboardOverlayPassthroughView)?.reservesTopScrollButtonStrip = reservesTopScrollButtonStrip
        }
        slide = environment.ripulSlideDisplacement
        #if DEBUG
        // Each update replaces the composer's root and so re-renders it: counted into an
        // open's `[HOSTBODIES]` line.
        HostLayoutTimer.noteBody("ComposerOverlay.update") { "" }
        HostLayoutTimer.step("composer root replaced")
        #endif
        // Kept under the list (`keepComposerChrome`): the fold isn't followed while it rests,
        // and the composer is placed again as it wakes.
        if rest !== environment.composerChromeRest {
            rest?.forget(self)
            rest = environment.composerChromeRest
            rest?.onWake(self) { [weak self] in
                guard let self, self.isViewLoaded else { return }
                self.syncFoldRelay()
                if self.updateBottomConstraint() { self.view.setNeedsLayout() }
            }
        }
        // This wrapper is always present; enabling chrome cannot replace the editor.
        // Copy the parent environment OUTSIDE the frame observer. Copying it
        // onto content itself would override the observer's collapse value.
        // `ComposerChromeContent` observes only our local `foldRelay` so hidden tabs
        // (and `AgentView` covered in `ChatOwnLayer`) run 0 body evaluations when
        // shared `workspaceChrome.frame` mutates at 120 Hz during Home scroll.
        host.rootView = AnyView(ComposerChromeContent(relay: foldRelay, content: content)
            .environment(\.self, environment))
        if shownChanged, !self.screenIsShown {
            keyboardFrame = nil
        }
        if (ignoresFoldChanged || shownChanged), isViewLoaded {
            if updateBottomConstraint() { view.setNeedsLayout() }
        }
        let chromeChanged = self.chrome !== chrome
        if chromeChanged {
            self.chrome = chrome
            chromeSubscription = nil
            if let chrome {
                lastAppliedCompactTrailingInset = chrome.compactTrailingInset
                chromeSubscription = chrome.framePublisher
                    .combineLatest(chrome.$navigationFrame, chrome.$compactTrailingInset)
                    .sink { [weak self] fold, navigationFrame, compactTrailingInset in
                    guard let self, self.isChromeFollowActive else { return }
                    self.syncFoldRelay(progress: fold.progress)
                    let trailingChanged = abs(compactTrailingInset - self.lastAppliedCompactTrailingInset) > 0.5
                    self.lastAppliedCompactTrailingInset = compactTrailingInset
                    // Mid-fold: placed now, from the values being published, so the composer
                    // moves in the frame its content folds in. Sent to the next turn of the run
                    // loop, it moved a frame behind, measured the window again and forced a
                    // layout in every frame of the fold (13 November 2026).
                    if !Self.isSettled(fold) {
                        guard self.isViewLoaded, NativeChatPerformance.foldPartFollows("overlay") else { return }
                        let start = CACurrentMediaTime()
                        if self.updateBottomConstraint(fold: fold, navigationFrame: navigationFrame,
                                                       compactTrailingInset: compactTrailingInset) {
                            self.view.setNeedsLayout()
                        }
                        ChatSlideProbe.mark(String(format: "composer.follow %.1fms", (CACurrentMediaTime() - start) * 1000))
                        return
                    }
                    // @Published delivers before storage changes. Read after this update.
                    let animateTrailing = trailingChanged && fold.progress > 0.01 && !UIAccessibility.isReduceMotionEnabled
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isViewLoaded, self.isChromeFollowActive else { return }
                        self.syncFoldRelay()
                        let changed = self.updateBottomConstraint()
                        if animateTrailing && changed {
                            UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.86,
                                           initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                                self.view.layoutIfNeeded()
                            }
                        } else {
                            self.view.layoutIfNeeded()
                        }
                        self.scheduleExpandedHeightReport()
                        self.reportSettledEditor()
                    }
                }
            }
            if isViewLoaded { updateBottomConstraint(); view.setNeedsLayout() }
        }
        syncFoldRelay()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = KeyboardOverlayPassthroughView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.sizingOptions = .intrinsicContentSize
        if #available(iOS 16.4, *) {
            // This controller owns avoidance; don't let the inner SwiftUI hierarchy
            // add another keyboard/safe-area inset as its frame moves.
            host.safeAreaRegions = []
        }
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        let bottom = host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        bottomConstraint = bottom
        // To the view's edges, inset by the side safe area as it rests
        // (`sideInsets`), not to the live guide: a slide moves this view
        // across the window, and UIKit grows its safe area by however far the
        // view has gone under the Duo's rail.
        let leading = host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        leadingConstraint = leading
        let trailing = host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        trailingConstraint = trailing
        NSLayoutConstraint.activate([
            // Insets are zero when the parent already avoided an edge, and
            // protect the same composer in a full-window host.
            leading,
            trailing,
            bottom,
        ])
        host.didMove(toParent: self)
        if let passthrough = view as? KeyboardOverlayPassthroughView {
            passthrough.contentView = host.view
            passthrough.reservesTopScrollButtonStrip = reservesTopScrollButtonStrip
        }
        for name in [UIResponder.keyboardWillChangeFrameNotification,
                     UIResponder.keyboardDidChangeFrameNotification,
                     UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: name, object: nil)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The tab container can change its frame/safe area during keyboard
        // presentation. Reconvert the screen frame rather than retaining a height.
        updateBottomConstraint()
        scheduleExpandedHeightReport()
        // Only publish composer avoidance when the fold is settled: mid-scroll fold
        // ticks otherwise spam ComposerAvoidance.didChange on every frame, forcing
        // WaitingOnYouFloatingButtonWindow to run full-window UIWindow.hitTest (~103 ms stall).
        if Self.isSettled(chrome?.frame ?? RipulComposerChrome.Frame()) {
            ComposerAvoidance.update(host.view)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if updateBottomConstraint() { view.setNeedsLayout() }
        ComposerAvoidance.update(host.view)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        clearTabBarWatch()
        ComposerAvoidance.remove(host.view)
    }

    private func measuredExpandedHeight() -> CGFloat? {
        let progress = ignoresFold ? 0 : (chrome?.frame.progress ?? 0)
        if reservesTopScrollButtonStrip {
            return ComposerContentLayout.expandedInputHeight(hostHeight: host.view.bounds.height, progress: progress)
        }
        guard progress == 0, host.view.bounds.height > 0, host.view.bounds.height.isFinite else { return nil }
        return host.view.bounds.height
    }

    /// Measure the actual hosting view after UIKit lays it out. SwiftUI
    /// preferences inside the separately hosted composer did not reliably
    /// deliver an initial height to AgentView, leaving the web's cached inset.
    private func scheduleExpandedHeightReport() {
        guard onHeightChange != nil, !heightReportScheduled,
              let height = measuredExpandedHeight(),
              height != lastExpandedHeight else { return }
        heightReportScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.heightReportScheduled = false
            guard self.view.window != nil,
                  let height = self.measuredExpandedHeight(),
                  height != self.lastExpandedHeight else { return }
            self.lastExpandedHeight = height
            self.onHeightChange?(height)
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomConstraint()
    }

    /// Measured in UIKit's callbacks and whenever the system tab bar changes
    /// visibility or geometry. Beside a vertical rail nothing runs along the
    /// bottom edge, so the composer rests `ComposerRestingLayout.bottomGap`
    /// above the window bottom.
    private func measureRestingDrop() {
        #if !targetEnvironment(macCatalyst)
        guard let window = view.window else { return }
        watchTabBar(in: window)
        let shift = slide?.total ?? 0
        let container = view.convert(view.bounds, to: window).offsetBy(dx: -shift, dy: 0)
        let composer = host.view.convert(host.view.bounds, to: window).offsetBy(dx: -shift, dy: 0)
        let rail = SystemTabRail.rail(in: window)?.frame
        let safeBottom = resolvedSafeBottom()
        // Whole points: a spring's displacement is not rounded to pixels as
        // the frames are, and a fraction must not count as a move.
        let key = [window.bounds.width, window.bounds.height, safeBottom, container.maxY,
                   composer.minX.rounded(), composer.maxX.rounded(), rail?.minX ?? -1, rail?.maxY ?? -1]
        guard key != restingDropKey else { return }
        restingDropKey = key
        guard rail != nil else {
            restingDrop = 0
            appliedRestingDrop = 0
            return
        }
        let usualBottom = container.maxY - safeBottom - 8
        restingDrop = ComposerRestingLayout.drop(
            usualBottom: usualBottom, windowMaxY: window.bounds.maxY,
            composerMinX: composer.minX, composerMaxX: composer.maxX, windowWidth: window.bounds.width,
            bottomLeftRadius: 0, bottomRightRadius: 0, besideRail: true)
        // SwiftUI lays this container out above the bottom safe area until the
        // chat, told of the drop, lets it reach the bottom edge. Until then the
        // composer keeps its place rather than hang below its container, where
        // no touch would reach it.
        appliedRestingDrop = usualBottom + restingDrop <= container.maxY + 0.5 ? restingDrop : 0
        #endif
    }

    private func watchTabBar(in window: UIWindow) {
        #if !targetEnvironment(macCatalyst)
        guard let controller = SystemTabRail.controller(in: window) else {
            clearTabBarWatch()
            return
        }
        let bar = controller.tabBar
        guard controller !== watchedTabController || bar !== watchedTabBar || tabBarProbe?.superview !== bar else { return }
        clearTabBarWatch()
        watchedTabController = controller
        watchedTabBar = bar
        let probe = TabBarLayoutProbe(frame: bar.bounds) { [weak self] in
            self?.scheduleTabBarRecheck()
        }
        probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        probe.isUserInteractionEnabled = false
        probe.alpha = 0
        probe.accessibilityElementsHidden = true
        bar.insertSubview(probe, at: 0)
        tabBarProbe = probe
        tabBarHiddenWatch = bar.observe(\.isHidden, options: []) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleTabBarRecheck() }
        }
        if #available(iOS 18.0, *) {
            tabControllerHiddenWatch = controller.observe(\.isTabBarHidden, options: []) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.scheduleTabBarRecheck() }
            }
        }
        #endif
    }

    private func clearTabBarWatch() {
        tabControllerHiddenWatch = nil
        tabBarHiddenWatch = nil
        tabBarProbe?.removeFromSuperview()
        tabBarProbe = nil
        watchedTabBar = nil
        watchedTabController = nil
    }

    private func scheduleTabBarRecheck() {
        guard !tabBarRecheckScheduled else { return }
        tabBarRecheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.tabBarRecheckScheduled = false
            guard self.isViewLoaded, self.view.window != nil, self.rest?.isResting != true else { return }
            if self.updateBottomConstraint() {
                self.view.setNeedsLayout()
            }
        }
    }

    private final class TabBarLayoutProbe: UIView {
        private let onChange: () -> Void
        private var lastSize: CGSize?

        init(frame: CGRect, onChange: @escaping () -> Void) {
            self.onChange = onChange
            super.init(frame: frame)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastSize else { return }
            let first = lastSize == nil
            lastSize = bounds.size
            if !first { onChange() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard lastSize != nil else { return }
            onChange()
        }
    }

    /// The side safe area as it is where this view rests: read at rest, and
    /// held while a slide carries the view (Peter, 5 November 2026: the chat
    /// composer narrowed as the chat slid toward the Duo's rail, 382 to
    /// 298 pt, and sprang back at rest). A view first laid out mid-slide has
    /// nothing read yet, nor one whose window has changed since (a rotation
    /// with the drawer open): the window's side insets its resting frame reaches.
    private var restingSides: (left: CGFloat, right: CGFloat, window: CGSize)?

    private func sideInsets() -> (left: CGFloat, right: CGFloat) {
        let live = (left: view.safeAreaInsets.left, right: view.safeAreaInsets.right)
        let shift = slide?.total ?? 0
        guard abs(shift) >= 0.5 else {
            restingSides = (live.left, live.right, view.window?.bounds.size ?? .zero)
            return live
        }
        guard let window = view.window else { return live }
        if let restingSides, restingSides.window == window.bounds.size {
            return (restingSides.left, restingSides.right)
        }
        let frame = view.convert(view.bounds, to: window).offsetBy(dx: -shift, dy: 0)
        let safe = window.safeAreaInsets
        return (left: min(safe.left, max(0, window.bounds.minX + safe.left - frame.minX)),
                right: min(safe.right, max(0, frame.maxX - (window.bounds.maxX - safe.right))))
    }

    /// Deferred: the chat's clearance is SwiftUI state, never set mid-layout.
    private func reportRestingDrop() {
        if restingLift != reportedRestingLift, let onRestingLiftChange {
            reportedRestingLift = restingLift
            let lift = restingLift
            DispatchQueue.main.async { onRestingLiftChange(lift) }
        }
        guard restingDrop != reportedRestingDrop, let onRestingDropChange else { return }
        reportedRestingDrop = restingDrop
        let drop = restingDrop
        DispatchQueue.main.async { onRestingDropChange(drop) }
    }

    /// Open or compact, at rest: not part way through a fold, nor in its spring's overshoot.
    private static func isSettled(_ fold: RipulComposerChrome.Frame) -> Bool {
        fold.bounce == 0 && (fold.progress <= 0 || fold.progress >= 1)
    }

    /// True bottom safe-area margin even when an ancestor SwiftUI wrapper
    /// (such as `CmsPageView`'s `.ignoresSafeArea(edges: .bottom)`) stripped
    /// `view.safeAreaInsets.bottom` to 0.
    private func resolvedSafeBottom() -> CGFloat {
        guard let window = view.window else { return view.safeAreaInsets.bottom }
        let frameInWindow = view.convert(view.bounds, to: window)
        return ComposerKeyboardLayout.effectiveSafeBottom(
            viewSafeBottom: view.safeAreaInsets.bottom,
            viewFrameInWindow: frameInWindow,
            windowBounds: window.bounds,
            windowSafeBottom: window.safeAreaInsets.bottom
        )
    }

    /// Told where the keyboard ends up, not each step on the way. Every time iOS sets a page's keyboard up it announces it
    /// without its bar and, in the same turn, with it. Told of both, the Browser redrew and rebuilt the menu open over the
    /// keyboard, for which iOS set the keyboard up again: twelve times a second, and no tap on the menu landed (1 January 2027).
    private func reportKeyboardState(overlap: CGFloat) {
        // Keep hidden tabs quiet when another tab raises the keyboard (smoothness rule 3).
        guard onKeyboardStateChange != nil, screenIsShown else { return }
        latestKeyboardOverlap = overlap.rounded()
        guard !keyboardReportScheduled, newKeyboardState() != nil else { return }
        keyboardReportScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            keyboardReportScheduled = false
            guard screenIsShown, let (overlap, isWeb) = newKeyboardState() else { return }
            lastReportedKeyboardOverlap = overlap
            lastReportedKeyboardWebContent = isWeb
            onKeyboardStateChange?(overlap, isWeb)
        }
    }

    /// The keyboard as it is now, when that isn't what was last told.
    private func newKeyboardState() -> (CGFloat, Bool)? {
        let isWeb = latestKeyboardOverlap > 0 && KeyboardObserver.webViewHasFocus()
        guard abs(latestKeyboardOverlap - lastReportedKeyboardOverlap) > 0.5 || isWeb != lastReportedKeyboardWebContent else { return nil }
        return (latestKeyboardOverlap, isWeb)
    }

    /// `fold` and `navigationFrame` are the values being published, when called from
    /// their publisher (which delivers before they are stored); otherwise the chrome's.
    @discardableResult
    private func updateBottomConstraint(
        fold: RipulComposerChrome.Frame? = nil,
        navigationFrame: CGRect? = nil,
        compactTrailingInset: CGFloat? = nil
    ) -> Bool {
        guard let bottomConstraint else { return false }
        let fold = ignoresFold ? RipulComposerChrome.Frame() : (fold ?? chrome?.frame ?? RipulComposerChrome.Frame())
        // Mid-fold the window is as it was: its rail and corners are measured, and the
        // resting drop reported, at the fold's ends.
        let settled = Self.isSettled(fold)
        if settled { measureRestingDrop() }
        defer { if settled { reportRestingDrop() } }
        var localKeyboard: CGRect?
        var docked = false
        if let window = view.window, let keyboardFrame {
            localKeyboard = view.convert(keyboardFrame, from: window.screen.coordinateSpace)
            let inWindow = window.convert(keyboardFrame, from: window.screen.coordinateSpace)
            docked = inWindow.maxY >= window.bounds.maxY - 1
        }
        let safeBottom = resolvedSafeBottom()
        let rawOverlap = ComposerKeyboardLayout.rawKeyboardOverlap(bounds: view.bounds, keyboard: localKeyboard, docked: docked)
        reportKeyboardState(overlap: rawOverlap)
        let inset = ComposerKeyboardLayout.bottomInset(
            bounds: view.bounds, safeBottom: max(0, safeBottom - appliedRestingDrop),
            keyboard: localKeyboard, docked: docked)
        var next = -(inset + 8)
        let sides = sideInsets()
        let rightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let safeLeading = rightToLeft ? sides.right : sides.left
        let safeTrailing = rightToLeft ? sides.left : sides.right
        var nextLeading: CGFloat = safeLeading
        var nextTrailing: CGFloat = -safeTrailing
        // Placed by this view's safe area alone, the composer stands above whatever bar
        // that safe area holds (the system tab bar along the open Duo's bottom), which
        // the window's own safe area leaves out: the chat measured its gap from the
        // window's, and its last message sat on the composer (Peter, 5 November 2026).
        restingLift = (view.window.map { max(0, view.safeAreaInsets.bottom - $0.safeAreaInsets.bottom) } ?? 0).rounded()
        if let chrome, let window = view.window, (navigationFrame ?? chrome.navigationFrame).height > 0 {
            restingLift = 0
            // The bar stays put while a slide carries this view: placed
            // against it where the view rests.
            let rawNavigation = view.convert(navigationFrame ?? chrome.navigationFrame, from: window)
                .offsetBy(dx: slide?.total ?? 0, dy: 0)
            let navigation = ComposerChromeLayout.resolvedNavigationFrame(
                rawNavigation,
                in: view.bounds,
                safeBottom: safeBottom,
                contentBottomInset: chrome.contentBottomInset
            )
            let placement = ComposerChromeLayout.placement(
                bounds: view.bounds, safeBottom: safeBottom,
                safeLeading: sides.left, safeTrailing: sides.right, navigation: navigation,
                progress: fold.progress, bounce: fold.bounce, keyboardInset: inset,
                compactTrailingInset: compactTrailingInset ?? chrome.compactTrailingInset)
            nextLeading = safeLeading + placement.leading
            nextTrailing = -(safeTrailing + placement.trailing)
            next = placement.bottom
        }
        var changed = false
        for (constraint, constant) in [(leadingConstraint, nextLeading), (trailingConstraint, nextTrailing), (Optional(bottomConstraint), next)] {
            if let constraint, abs(constraint.constant - constant) > 0.01 {
                constraint.constant = constant
                changed = true
            }
        }
        return changed
    }

    private func reportSettledEditor() {
        #if DEBUG
        guard let chrome, chrome.frame.progress == 0 || chrome.frame.progress == 1 else { return }
        func editor(in view: UIView) -> UITextView? {
            if let text = view as? ChatTextView { return text }
            for child in view.subviews { if let found = editor(in: child) { return found } }
            return nil
        }
        guard let editor = editor(in: host.view) else { return }
        let line = "LOG: [AgentChrome] editor=\(ObjectIdentifier(editor)) parent=\(String(describing: editor.superview.map(ObjectIdentifier.init))) progress=\(chrome.frame.progress) frame=\(editor.convert(editor.bounds, to: view.window)) focused=\(editor.isFirstResponder)"
        if line != lastChromeTrace { lastChromeTrace = line; chrome.report?(line) }
        #endif
    }

    @objc private func keyboardChanged(_ note: Notification) {
        if note.name == UIResponder.keyboardWillHideNotification {
            keyboardFrame = nil
            guard screenIsShown else { return }
        } else {
            guard screenIsShown else { return }
            keyboardFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        }
        view.layoutIfNeeded()
        ChatSlideProbe.mark("composer \(note.name.rawValue.replacingOccurrences(of: "UIKeyboard", with: "")) "
            + (keyboardFrame.map { "end=\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none")
            + " view=\(Int(view.bounds.width))x\(Int(view.bounds.height))")
        let changed = updateBottomConstraint()
        if onKeyboardStateChange != nil {
            // Re-check first responder on the next tick in case a responder transfer
            // finishes right after `keyboardWillChangeFrameNotification`.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isViewLoaded else { return }
                var localKeyboard: CGRect?
                var docked = false
                if let window = self.view.window, let keyboardFrame = self.keyboardFrame {
                    localKeyboard = self.view.convert(keyboardFrame, from: window.screen.coordinateSpace)
                    let inWindow = window.convert(keyboardFrame, from: window.screen.coordinateSpace)
                    docked = inWindow.maxY >= window.bounds.maxY - 1
                }
                let rawOverlap = ComposerKeyboardLayout.rawKeyboardOverlap(bounds: self.view.bounds, keyboard: localKeyboard, docked: docked)
                self.reportKeyboardState(overlap: rawOverlap)
            }
        }
        guard changed else { return }
        ComposerKeyboardAnimation.perform(note) { self.view.layoutIfNeeded() }
    }
}

private final class KeyboardOverlayPassthroughView: UIView {
    weak var contentView: UIView?
    var reservesTopScrollButtonStrip = true
    let overflowHitRegions = NSHashTable<UIView>.weakObjects()

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0, isUserInteractionEnabled, let contentView else { return nil }
        let localPoint = convert(point, to: contentView)
        let marked = overflowHitRegions.allObjects.compactMap { $0 as? KeyboardOverlayHitRegionView }
        // Over a page whose own boxes may lie beside what is shown here, the rest of the row is the page's.
        if marked.contains(where: { $0.isAllThereIs && $0.window === window }), !marked.contains(where: { $0.takes(point, in: self) }) { return nil }
        // The reserved space above the input contains only the jump button.
        // A transparent UIHostingView still claims taps, so admit them there
        // only over the visible button's actual bounds.
        if reservesTopScrollButtonStrip,
           localPoint.y < ComposerContentLayout.scrollButtonHeight,
           !marked.contains(where: { $0.takes(point, in: self) }) {
            return nil
        }
        // The full-screen layout container must not intercept the chat behind it.
        // Keep hits on the hosting view itself: SwiftUI buttons use its gestures.
        return contentView.hitTest(localPoint, with: event)
    }
}

/// Marks a button's bounds (the jump button's) without publishing per-frame SwiftUI geometry.
struct KeyboardOverlayHitRegion: UIViewRepresentable {
    /// Whether the button can be pressed now. It stays built while hidden, and its
    /// place lets touches through to the chat then.
    var isActive = true
    /// While one of these is there, only marked places take touches (`ripulOverlayTouchesOnlyHere`).
    var isAllThereIs = false
    func makeUIView(context: Context) -> UIView {
        let view = KeyboardOverlayHitRegionView()
        view.isActive = isActive
        view.isAllThereIs = isAllThereIs
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        (view as? KeyboardOverlayHitRegionView)?.isActive = isActive
    }
}

private final class KeyboardOverlayHitRegionView: UIView {
    var isActive = true, isAllThereIs = false
    private weak var overlay: KeyboardOverlayPassthroughView?

    func takes(_ point: CGPoint, in overlay: UIView) -> Bool {
        isActive && window === overlay.window && bounds.insetBy(dx: -4, dy: -4).contains(overlay.convert(point, to: self))
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        syncOverlayRegistration()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncOverlayRegistration()
    }

    private func syncOverlayRegistration() {
        isUserInteractionEnabled = false
        var found: KeyboardOverlayPassthroughView?
        if window != nil {
            var ancestor = superview
            while let view = ancestor {
                if let container = view as? KeyboardOverlayPassthroughView {
                    found = container
                    break
                }
                ancestor = view.superview
            }
        }
        guard found !== overlay else { return }
        overlay?.overflowHitRegions.remove(self)
        overlay = found
        found?.overflowHitRegions.add(self)
    }
}
#endif

@available(iOS 16.0, macOS 14.0, *)
struct KeyboardAttachedOverlayModifier: ViewModifier {
    var chrome: RipulComposerChrome? = nil
    var onHeightChange: ((CGFloat) -> Void)? = nil
    var onRestingDropChange: ((CGFloat) -> Void)? = nil
    var onRestingLiftChange: ((CGFloat) -> Void)? = nil
    /// Let the container reach the window's bottom edge, under the bottom
    /// safe area, so a composer resting below its usual place stays inside
    /// it. Only where there is a resting drop: elsewhere the layout is as it
    /// always was.
    var reachesBottomEdge = false
    var reservesTopScrollButtonStrip = true
    var ignoresFold = false
    var ignoresChromeWhenOffTab = false
    var onKeyboardStateChange: ((CGFloat, Bool) -> Void)? = nil
    func body(content: Content) -> some View {
        #if os(iOS)
        KeyboardAttachedOverlay(chrome: chrome,
                                onHeightChange: onHeightChange, onRestingDropChange: onRestingDropChange,
                                onRestingLiftChange: onRestingLiftChange,
                                reservesTopScrollButtonStrip: reservesTopScrollButtonStrip,
                                ignoresFold: ignoresFold,
                                ignoresChromeWhenOffTab: ignoresChromeWhenOffTab,
                                onKeyboardStateChange: onKeyboardStateChange) { content }
            // Sideways the controller keeps the composer out of the safe area
            // itself, as it rests (`sideInsets`). Left to SwiftUI, a slide
            // carrying the chat toward the Duo's rail gave this container as
            // much less width as the chat had gone under the rail, and the
            // composer narrowed with it, 382 to 298 pt (Peter, 5 November 2026).
            .ignoresSafeArea(.container, edges: reachesBottomEdge ? [.bottom, .horizontal] : .horizontal)
            .ignoresSafeArea(.keyboard)
        #else
        content
        #endif
    }
}

@available(iOS 16.0, macOS 14.0, *)
public extension View {
    /// For something small in that overlay with a page behind it, such as a pill above the keyboard. While one is there,
    /// only these take touches: a hosting view takes them over its whole row, and a box of the page's could lie there.
    @ViewBuilder func ripulOverlayTouchesOnlyHere() -> some View {
        #if os(iOS)
        background(KeyboardOverlayHitRegion(isAllThereIs: true))
        #else
        self
        #endif
    }

    /// Mounts bottom companion chrome (Chat Composer, Browser / Remote Tabs address bar)
    /// inside the shared UIKit keyboard-and-tab-bar-coordinated overlay controller.
    func ripulKeyboardAttachedOverlay(
        chrome: RipulComposerChrome? = nil,
        ignoresFold: Bool = false,
        reservesTopScrollButtonStrip: Bool = false,
        reachesBottomEdge: Bool = false,
        onHeightChange: ((CGFloat) -> Void)? = nil,
        onRestingDropChange: ((CGFloat) -> Void)? = nil,
        onRestingLiftChange: ((CGFloat) -> Void)? = nil,
        onKeyboardStateChange: ((CGFloat, Bool) -> Void)? = nil
    ) -> some View {
        modifier(KeyboardAttachedOverlayModifier(
            chrome: chrome,
            onHeightChange: onHeightChange,
            onRestingDropChange: onRestingDropChange,
            onRestingLiftChange: onRestingLiftChange,
            reachesBottomEdge: reachesBottomEdge,
            reservesTopScrollButtonStrip: reservesTopScrollButtonStrip,
            ignoresFold: ignoresFold,
            onKeyboardStateChange: onKeyboardStateChange
        ))
    }
}
