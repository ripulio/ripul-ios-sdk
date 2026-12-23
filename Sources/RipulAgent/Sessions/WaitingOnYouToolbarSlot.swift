#if os(iOS)
import SwiftUI
import UIKit

/// A spare place in the app's toolbar. The same counted question button lives
/// here or in its floating window; an empty slot takes no touches.
public struct WaitingOnYouToolbarSlot: View {
    private let frame: () -> CGRect?

    public init(frame: @escaping () -> CGRect?) { self.frame = frame }

    public var body: some View {
        if WaitingOnYouCentre.shared.offersButton, !WaitingOnYouCentre.shared.isPresented {
            if let frame = frame() {
                Slot()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            } else {
                // Keep a lightweight window-level tint observer mounted while a question is
                // waiting even when the custom slot has no frame (e.g. when a Duo native
                // `.bottomBar` toolbar hosts the button and `ChatOwnLayer` hides the tab),
                // so presenting/dismissing modal sheets still wakes the floating overlay.
                ModalTintSentinel()
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private struct Slot: UIViewRepresentable {
        func makeUIView(context: Context) -> WaitingOnYouToolbarHost { WaitingOnYouToolbarHost() }
        func updateUIView(_ host: WaitingOnYouToolbarHost, context: Context) { host.placementChanged() }
    }

    private struct ModalTintSentinel: UIViewRepresentable {
        func makeUIView(context: Context) -> WaitingOnYouModalTintSentinelView { WaitingOnYouModalTintSentinelView() }
        func updateUIView(_ view: WaitingOnYouModalTintSentinelView, context: Context) {}
    }
}

@MainActor
private final class WaitingOnYouModalTintSentinelView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        WaitingOnYouFloatingButtonWindow.toolbarChanged()
        if let root = window?.rootViewController {
            root.transitionCoordinator?.animate(alongsideTransition: nil) { _ in
                WaitingOnYouFloatingButtonWindow.toolbarChanged()
            }
            WaitingOnYouNativeToolbarHost.activeModalTransitionCoordinator(from: root)?.animate(alongsideTransition: nil) { _ in
                WaitingOnYouFloatingButtonWindow.toolbarChanged()
            }
        }
    }
}

@MainActor
public final class WaitingOnYouToolbarHost: UIView {
    private static let hosts = NSHashTable<WaitingOnYouToolbarHost>.weakObjects()
    private struct ReportedState: Equatable {
        let windowID: ObjectIdentifier?
        let active: Bool
        let dimmed: Bool
        let frameInWindow: CGRect
    }
    private var testingSlot = false
    private var lastReported: ReportedState?
    /// False while the surrounding toolbar is mid-scroll fold so `WaitingOnYouFloatingButtonWindow`
    /// never runs per-frame `UIWindow.hitTest` or reparents `UIHostingConfiguration` during scroll.
    private var isSettled = true
    public var isSlotActive = true

    public override init(frame: CGRect) {
        super.init(frame: frame)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    public func updateSlot(frame: CGRect?, active: Bool, settled: Bool) {
        isSettled = settled
        guard settled else { return }
        let nextActive = active && frame != nil
        if isSlotActive != nextActive { isSlotActive = nextActive }
        let nextHidden = !nextActive
        if isHidden != nextHidden { isHidden = nextHidden }
        if let frame, self.frame != frame {
            self.frame = frame
        }
        placementChanged()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { Self.hosts.remove(self) } else { Self.hosts.add(self) }
        placementChanged()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        placementChanged()
    }

    public override func tintColorDidChange() {
        super.tintColorDidChange()
        placementChanged()
        window?.rootViewController?.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in
            self?.placementChanged()
        }
    }

    func placementChanged() {
        guard isSettled else { return }
        let roundedFrame: CGRect
        if let window, isSlotActive, !isHidden {
            let raw = convert(bounds, to: window)
            roundedFrame = CGRect(
                x: (raw.origin.x * 2).rounded() / 2,
                y: (raw.origin.y * 2).rounded() / 2,
                width: (raw.size.width * 2).rounded() / 2,
                height: (raw.size.height * 2).rounded() / 2
            )
        } else {
            roundedFrame = .null
        }
        let next = ReportedState(
            windowID: window.map(ObjectIdentifier.init),
            active: isSlotActive && !isHidden,
            dimmed: tintAdjustmentMode == .dimmed,
            frameInWindow: roundedFrame
        )
        guard next != lastReported else { return }
        lastReported = next
        WaitingOnYouFloatingButtonWindow.toolbarChanged()
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self && !testingSlot ? nil : hit
    }

    private func isEffectivelyVisibleAndInteractive(in app: UIWindow) -> Bool {
        var current: UIView? = self
        while let view = current {
            if view.isHidden || view.alpha < 0.01 || !view.isUserInteractionEnabled {
                return false
            }
            if view === app { return true }
            current = view.superview
        }
        return false
    }

    static func available(for view: UIView, avoiding obstacles: [CGRect]) -> WaitingOnYouToolbarHost? {
        guard WaitingOnYouCentre.shared.offersButton, !WaitingOnYouCentre.shared.isPresented else { return nil }
        guard let scene = view.window?.windowScene, let app = RipulChrome.appWindow(in: scene) else { return nil }
        return hosts.allObjects.first { host in
            guard host.isSlotActive, host.isSettled, host.window === app,
                  host.tintAdjustmentMode != .dimmed,
                  host.bounds.width >= 44, host.bounds.height >= 44,
                  host.isEffectivelyVisibleAndInteractive(in: app) else { return false }
            let frame = host.convert(host.bounds, to: view)
            guard view.bounds.contains(frame), !obstacles.contains(where: { !$0.isEmpty && $0.intersects(frame) })
            else { return false }
            host.testingSlot = true
            defer { host.testingSlot = false }
            let point = host.convert(CGPoint(x: host.bounds.midX, y: host.bounds.midY), to: app)
            guard let hit = app.hitTest(point, with: nil) else { return false }
            return hit.isDescendant(of: host)
        }
    }
}

/// Marker for non-modal cover view controllers (such as `ChatOwnLayerCover`)
/// that host a tab's content without obscuring the system toolbar rail.
/// Real modal sheets presented *on top* of a `RipulNonModalCover` still count
/// as blocking presentations so the floating Waiting on You button yields over them.
public protocol RipulNonModalCover: AnyObject {}

/// Declares that a native toolbar (such as the Duo's vertical `.bottomBar`
/// toolbar pill) is hosting the Waiting on You button for this screen. While
/// the anchor is active and not covered by a modal sheet,
/// `WaitingOnYouFloatingButtonWindow` hides its overlay button so there is no
/// duplicate floating button.
///
/// Pass `allowHiddenAncestors: true` when the caller already gates `active` on
/// tab visibility (`screenIsShown`) and a tab-level cover (such as `ChatOwnLayer`)
/// may hide the underlying tab's views while the system toolbar rail remains live.
public struct WaitingOnYouNativeToolbarClaim: View {
    private let active: Bool
    private let allowHiddenAncestors: Bool

    public init(active: Bool, allowHiddenAncestors: Bool = false) {
        self.active = active
        self.allowHiddenAncestors = allowHiddenAncestors
    }

    public var body: some View {
        Anchor(active: active, allowHiddenAncestors: allowHiddenAncestors)
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Anchor: UIViewRepresentable {
        let active: Bool
        let allowHiddenAncestors: Bool

        func makeUIView(context: Context) -> WaitingOnYouNativeToolbarHost {
            let host = WaitingOnYouNativeToolbarHost()
            host.allowHiddenAncestors = allowHiddenAncestors
            host.isClaimActive = active
            return host
        }

        func updateUIView(_ host: WaitingOnYouNativeToolbarHost, context: Context) {
            host.allowHiddenAncestors = allowHiddenAncestors
            host.isClaimActive = active
        }

        static func dismantleUIView(_ host: WaitingOnYouNativeToolbarHost, coordinator: ()) {
            host.isClaimActive = false
        }
    }
}

@MainActor
public final class WaitingOnYouNativeToolbarHost: UIView {
    private static let hosts = NSHashTable<WaitingOnYouNativeToolbarHost>.weakObjects()

    private struct ReportedState: Equatable {
        let windowID: ObjectIdentifier?
        let active: Bool
        let allowHiddenAncestors: Bool
        let yieldsToKeyboard: Bool
        let dimmed: Bool
        let modalBlocked: Bool
        let visible: Bool
    }

    private var lastReported: ReportedState?

    public var isClaimActive = false {
        didSet {
            if oldValue != isClaimActive {
                claimChanged()
            }
        }
    }

    public var allowHiddenAncestors = false {
        didSet {
            if oldValue != allowHiddenAncestors {
                claimChanged()
            }
        }
    }

    /// True for bottom-bar toolbar hosts that sit behind the software keyboard
    /// when a text field is focused. While an active keyboard overlaps this
    /// host's window frame, the claim yields so the floating Waiting on You
    /// button stays reachable above the keyboard.
    public var yieldsToKeyboard = false {
        didSet {
            if oldValue != yieldsToKeyboard {
                claimChanged()
            }
        }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("not used from a nib")
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { Self.hosts.remove(self) } else { Self.hosts.add(self) }
        claimChanged()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        claimChanged()
    }

    public override func tintColorDidChange() {
        super.tintColorDidChange()
        claimChanged()
        if let root = window?.rootViewController {
            root.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in
                self?.claimChanged()
            }
            Self.activeModalTransitionCoordinator(from: root)?.animate(alongsideTransition: nil) { [weak self] _ in
                self?.claimChanged()
            }
        }
    }

    private func isEffectivelyVisible(in app: UIWindow) -> Bool {
        var current: UIView? = self
        while let view = current {
            if view.isHidden || view.alpha < 0.01 {
                return false
            }
            if view === app { return true }
            current = view.superview
        }
        return false
    }

    /// True when a genuine modal sheet, alert, popover, or full-screen cover is
    /// covering the app's native toolbars. Non-modal tab covers conforming to
    /// `RipulNonModalCover` (e.g. `ChatOwnLayerCover`) are ignored, while any
    /// modal sheet presented *on top* of one still returns true.
    private static func hasBlockingModalPresentation(in app: UIWindow) -> Bool {
        if app.rootViewController?.viewIfLoaded?.tintAdjustmentMode == .dimmed {
            return true
        }
        var visited = Set<ObjectIdentifier>()
        func search(_ vc: UIViewController?) -> Bool {
            guard let vc, visited.insert(ObjectIdentifier(vc)).inserted else { return false }
            if let presented = vc.presentedViewController, !presented.isBeingDismissed {
                if !(presented is RipulNonModalCover) {
                    return true
                }
                if search(presented) { return true }
            }
            for child in vc.children {
                if search(child) { return true }
            }
            return false
        }
        return search(app.rootViewController)
    }

    fileprivate static func activeModalTransitionCoordinator(from root: UIViewController) -> UIViewControllerTransitionCoordinator? {
        var visited = Set<ObjectIdentifier>()
        func search(_ vc: UIViewController?) -> UIViewControllerTransitionCoordinator? {
            guard let vc, visited.insert(ObjectIdentifier(vc)).inserted else { return nil }
            if let presented = vc.presentedViewController {
                if !(presented is RipulNonModalCover), let coordinator = presented.transitionCoordinator ?? vc.transitionCoordinator {
                    return coordinator
                }
                if let found = search(presented) { return found }
            }
            for child in vc.children {
                if let found = search(child) { return found }
            }
            return nil
        }
        return search(root)
    }

    private func claimChanged() {
        let visible: Bool = {
            guard let window else { return false }
            return isEffectivelyVisible(in: window)
        }()
        let modalBlocked = window.map(Self.hasBlockingModalPresentation(in:)) ?? false
        let next = ReportedState(
            windowID: window.map(ObjectIdentifier.init),
            active: isClaimActive,
            allowHiddenAncestors: allowHiddenAncestors,
            yieldsToKeyboard: yieldsToKeyboard,
            dimmed: tintAdjustmentMode == .dimmed,
            modalBlocked: modalBlocked,
            visible: visible
        )
        guard next != lastReported else { return }
        lastReported = next
        WaitingOnYouFloatingButtonWindow.toolbarChanged()
    }

    static func isClaimed(in window: UIWindow?, avoidingKeyboard keyboardInAppWindow: CGRect = .null) -> Bool {
        guard WaitingOnYouCentre.shared.offersButton, !WaitingOnYouCentre.shared.isPresented else { return false }
        guard let scene = window?.windowScene, let app = RipulChrome.appWindow(in: scene) else { return false }
        guard !hasBlockingModalPresentation(in: app) else { return false }
        return hosts.allObjects.contains { host in
            guard host.isClaimActive, host.window === app else { return false }
            if host.yieldsToKeyboard, !keyboardInAppWindow.isNull, !keyboardInAppWindow.isEmpty {
                let hostFrame = host.convert(host.bounds, to: app)
                if !hostFrame.isEmpty, keyboardInAppWindow.intersects(hostFrame) {
                    return false
                }
            }
            if host.allowHiddenAncestors { return true }
            return host.tintAdjustmentMode != .dimmed && host.isEffectivelyVisible(in: app)
        }
    }
}
#endif
