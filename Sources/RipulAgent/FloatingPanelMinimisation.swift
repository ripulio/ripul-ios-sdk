#if os(iOS)
import SwiftUI
import UIKit

/// Weak, window-local anchors: the native toolbar can move a button without a
/// SwiftUI update, so read its position at the moment the panel travels to it.
@MainActor
final class FloatingPanelDestination {
    private struct Anchor {
        weak var view: UIView?
        var resolve: ((UIView) -> UIView?)?
    }
    struct ResolvedGlyph {
        let view: UIView
        let imageView: UIImageView?
        /// True when the host explicitly registered its own custom icon view
        /// (e.g. `SimulatorToolbarGlyphView` with `.ripul(.text)` tint). False
        /// for native UIKit bar buttons (`_UIButtonBarButton`), whose inner
        /// `UIImageView.tintColor` often reports inherited `systemBlue` even
        /// though Liquid Glass renders the monochrome glyph in `.label`.
        let isExplicitGlyph: Bool
    }
    private var anchors: [String: Anchor] = [:]
    private var glyphs: [String: WeakView] = [:]
    var places: Set<String> = []

    private struct WeakView {
        weak var view: UIView?
    }

    func register(_ view: UIView, at place: String, resolve: ((UIView) -> UIView?)? = nil) {
        anchors[place] = Anchor(view: view, resolve: resolve)
    }

    /// Registers the exact icon glyph view inside a custom hosted toolbar button
    /// (such as the circular glass button beside the bottom tab bar) so the
    /// minimiser can match its exact frame, tint, and image and hand off in the
    /// same Core Animation transaction with zero blink.
    func registerGlyph(_ view: UIView, at place: String) {
        glyphs[place] = WeakView(view: view)
    }

    /// The place the panel flies to, and the native control there when the
    /// anchor resolves one (the Duo rail's real bar button). A direct anchor
    /// is only a SwiftUI marker, with no control to animate.
    private func anchor(in container: UIView) -> (place: String, view: UIView, control: UIView?)? {
        guard let window = (container as? UIWindow) ?? container.window else { return nil }
        for place in places.sorted() {
            guard let entry = anchors[place], let owner = entry.view, owner.window === window else { continue }
            let anchor: UIView
            var control: UIView?
            if let resolve = entry.resolve {
                guard let button = resolve(owner) else { continue }
                anchor = button
                control = button
            } else {
                anchor = owner
            }
            guard anchor.window === window, !anchor.isHidden,
                  anchor.bounds.width > 0, anchor.bounds.height > 0 else { continue }
            let frame = anchor.convert(anchor.bounds, to: container)
            guard frame.intersects(container.convert(window.bounds, from: window)) else { continue }
            return (place, anchor, control)
        }
        return nil
    }

    func frame(in container: UIView) -> CGRect? {
        guard let (_, view, _) = anchor(in: container) else { return nil }
        return view.convert(view.bounds, to: container)
    }

    /// The native control at the place `frame(in:)` chose, for the minimiser
    /// to move aside while the picture flies into it.
    func resolvedControl(in container: UIView) -> UIView? {
        anchor(in: container)?.control
    }

    /// The glyph view inside the destination button: either an explicitly
    /// registered icon view (bottom bar circle) or the symbol `UIImageView`
    /// inside a native bar button (`_UIButtonBarButton` on the Duo rail).
    func resolvedGlyph(in container: UIView) -> ResolvedGlyph? {
        guard let (place, _, control) = anchor(in: container),
              let window = (container as? UIWindow) ?? container.window else { return nil }
        if let registered = glyphs[place]?.view,
           registered.window === window,
           !registered.isHidden,
           registered.bounds.width > 0, registered.bounds.height > 0 {
            return ResolvedGlyph(view: registered, imageView: registered as? UIImageView, isExplicitGlyph: true)
        }
        if let control, let imageView = Self.findSymbolImageView(in: control) {
            return ResolvedGlyph(view: imageView, imageView: imageView, isExplicitGlyph: false)
        }
        if let control {
            return ResolvedGlyph(view: control, imageView: control as? UIImageView, isExplicitGlyph: false)
        }
        return nil
    }

    static func findSymbolImageView(in root: UIView) -> UIImageView? {
        var fallback: UIImageView?
        func walk(_ view: UIView) -> UIImageView? {
            if let imageView = view as? UIImageView,
               !imageView.isHidden,
               let image = imageView.image,
               imageView.bounds.width > 4, imageView.bounds.height > 4 {
                if image.isSymbolImage { return imageView }
                if fallback == nil { fallback = imageView }
            }
            for subview in view.subviews {
                if let found = walk(subview) { return found }
            }
            return nil
        }
        return walk(root) ?? fallback
    }
}

/// A background marker follows the real button, including UIKit's placement of
/// a SwiftUI toolbar item. No global-screen coordinates or geometry publishers.
@available(iOS 26.0, *)
struct SimulatorPreviewButtonAnchor: UIViewRepresentable {
    let destination: FloatingPanelDestination
    let place: String
    var resolve: ((UIView) -> UIView?)?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        destination.register(view, at: place, resolve: resolve)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        destination.register(view, at: place, resolve: resolve)
    }
}

/// Renders a crisp SF Symbol icon in UIKit and registers it as the destination
/// glyph for the simulator minimise morph so the minimiser can match its exact
/// frame, tint, and image and hand off in the same Core Animation transaction.
@available(iOS 26.0, *)
public struct SimulatorToolbarGlyphView: UIViewRepresentable {
    private let bridge: AgentBridge
    private let place: String
    private let symbolName: String
    private let pointSize: CGFloat
    private let weight: UIImage.SymbolWeight
    private let tintColor: UIColor

    public init(
        bridge: AgentBridge,
        place: String,
        symbolName: String = "iphone",
        pointSize: CGFloat = 20,
        weight: UIImage.SymbolWeight = .semibold,
        tintColor: UIColor = .ripul(.text)
    ) {
        self.bridge = bridge
        self.place = place
        self.symbolName = symbolName
        self.pointSize = pointSize
        self.weight = weight
        self.tintColor = tintColor
    }

    public func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .center
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        apply(to: view)
        bridge.simulatorPreview.buttonDestination.registerGlyph(view, at: place)
        return view
    }

    public func updateUIView(_ view: UIImageView, context: Context) {
        apply(to: view)
        bridge.simulatorPreview.buttonDestination.registerGlyph(view, at: place)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        uiView.image?.size ?? uiView.intrinsicContentSize
    }

    private func apply(to view: UIImageView) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        view.image = UIImage(systemName: symbolName, withConfiguration: config)
        view.tintColor = tintColor
    }
}

@available(iOS 26.0, *)
public extension View {
    /// Mark the host's simulator button as the panel's minimise/restore origin.
    func simulatorPreviewButtonAnchor(_ bridge: AgentBridge, place: String) -> some View {
        background(SimulatorPreviewButtonAnchor(destination: bridge.simulatorPreview.buttonDestination, place: place))
    }

    /// Attach to the navigation container, not its ToolbarItem: UIKit replaces
    /// the latter's SwiftUI label with its own button on the Duo's side rail.
    func simulatorPreviewButtonAnchor(_ bridge: AgentBridge, place: String,
                                      resolve: @escaping (UIView) -> UIView?) -> some View {
        background(SimulatorPreviewButtonAnchor(destination: bridge.simulatorPreview.buttonDestination,
                                               place: place, resolve: resolve))
    }
}

struct FloatingPanelPictureLayout {
    let pictureRect: CGRect
    let toolbarHeight: CGFloat
    let cornerRadius: CGFloat
}

struct FloatingPanelMinimisation {
    let collapsed: Bool
    let destination: FloatingPanelDestination
    /// Computes the simulator phone's visual chassis rect, floating toolbar
    /// height, and chassis corner radius inside `content.bounds.size`.
    /// When nil, `content.bounds` is used with no separate toolbar.
    var pictureLayout: ((CGSize) -> FloatingPanelPictureLayout)? = nil
    /// SF Symbol name of the target toolbar icon.
    var iconSymbolName: String = "iphone"
    /// Fallback icon metrics when the destination button does not expose its own image view.
    var iconPointSize: CGFloat = 20
    var iconWeight: UIImage.SymbolWeight = .semibold
    /// Told true while the morph is in flight, and false once landed.
    var phase: (@MainActor (Bool) -> Void)? = nil
}

/// Morphs the simulator phone thumbnail smoothly into its hosted toolbar `iphone`
/// icon (and back out on restore) in a single GPU-driven flight above the app's
/// chrome.
///
/// The floating toolbar capsule dissolves in place rather than getting squished
/// into the phone icon. Only the simulator phone chassis flies, inside a carrier
/// that cross-morphs the shrinking thumbnail directly into a high-resolution
/// vector rendering of the destination `iphone` SF Symbol while still in motion,
/// landing at the exact pixel rect and tint of the toolbar icon for an invisible
/// same-transaction handoff.
@MainActor
final class FloatingPanelMinimiser {
    /// Holds both the clipped simulator thumbnail and the crisp `iphone` symbol
    /// glyph locked in one transformable coordinate space so they can never drift
    /// apart during the morph.
    final class MorphCarrierView: UIView {
        let pictureContainer = UIView()
        let glyphView = UIImageView()
        let sourceRectInWindow: CGRect
        let targetIconRectInWindow: CGRect
        /// Exact ink rect of the destination `iphone` glyph in window space.
        /// Aligning `pictureContainer` to this rect keeps the simulator's outer
        /// bezel locked 1:1 onto the `iphone` symbol's stroke throughout the morph.
        let targetInkRectInWindow: CGRect
        private(set) var pictureSnapshot: UIView?

        init(
            sourceRect: CGRect,
            targetIconRect: CGRect,
            glyphInkNormalized: CGRect,
            cornerRadius: CGFloat,
            pictureSnapshot: UIView,
            glyphImage: UIImage
        ) {
            self.sourceRectInWindow = sourceRect
            self.targetIconRectInWindow = targetIconRect
            let nx = glyphInkNormalized.minX
            let ny = glyphInkNormalized.minY
            let nw = max(glyphInkNormalized.width, 0.1)
            let nh = max(glyphInkNormalized.height, 0.1)
            self.targetInkRectInWindow = CGRect(
                x: targetIconRect.minX + nx * targetIconRect.width,
                y: targetIconRect.minY + ny * targetIconRect.height,
                width: nw * targetIconRect.width,
                height: nh * targetIconRect.height
            )
            self.pictureSnapshot = pictureSnapshot
            super.init(frame: sourceRect)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            clipsToBounds = false
            accessibilityIdentifier = "FloatingPanelMinimiseSnapshot"

            pictureContainer.frame = bounds
            pictureContainer.backgroundColor = .clear
            pictureContainer.clipsToBounds = true
            pictureContainer.layer.cornerRadius = max(0, min(cornerRadius, min(bounds.width, bounds.height) * 0.5))
            pictureContainer.layer.cornerCurve = .continuous
            pictureContainer.accessibilityIdentifier = "FloatingPanelMinimisePicture"
            addSubview(pictureContainer)

            pictureSnapshot.isUserInteractionEnabled = false
            pictureSnapshot.frame = pictureContainer.bounds
            pictureContainer.addSubview(pictureSnapshot)

            // Position `glyphView` so its drawn ink spans `bounds` (the exact
            // phone chassis) at every scale; when the carrier transforms to
            // `targetInkRectInWindow`, `glyphView` lands at `targetIconRectInWindow`.
            let gw = bounds.width / nw
            let gh = bounds.height / nh
            glyphView.frame = CGRect(x: -nx * gw, y: -ny * gh, width: gw, height: gh)
            glyphView.backgroundColor = .clear
            glyphView.contentMode = .scaleToFill
            glyphView.image = glyphImage
            glyphView.alpha = 0
            glyphView.accessibilityIdentifier = "FloatingPanelMinimiseGlyph"
            addSubview(glyphView)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    private let content: UIView
    private let hitArea: UIView
    private var collapsed: Bool?
    private var animators: [UIViewPropertyAnimator] = []
    private var flightAnimator: UIViewPropertyAnimator?
    private var phaseHandler: (@MainActor (Bool) -> Void)?
    private var phaseInFlight = false
    private var controlReturnTask: Task<Void, Never>?

    /// The destination icon view (or fallback control) hidden during the morph.
    private weak var hiddenGlyphView: UIView?
    /// Active morph carrier in the window while animating.
    private var carrier: MorphCarrierView?
    /// Active dissolving toolbar snapshot in the window while animating.
    private var toolbarSnapshotView: UIView?
    /// Cached render-server snapshots so restoring from minimised is instant.
    private var cachedPictureSnapshot: UIView?
    private var cachedToolbarSnapshot: UIView?
    private var cachedPictureSize: CGSize = .zero

    /// The button's last known place in the window. The toolbar re-lays out as
    /// the panel collapses, so a lookup at the moment of the flight can fail.
    private weak var lastDestinationWindow: UIWindow?
    private var lastDestinationInWindow: CGRect?
    private weak var lastResolvedGlyphView: UIView?
    private weak var lastResolvedImageView: UIImageView?
    private var lastResolvedIsExplicitGlyph = false
    private var lastTargetIconRectInWindow: CGRect?
    /// Diagnostic / test inspection of the active carrier and last landing rect.
    var snapshotForTesting: UIView? { carrier }
    var lastLandingFrameForTesting: CGRect? { lastTargetIconRectInWindow }

    init(content: UIView, hitArea: UIView) {
        self.content = content
        self.hitArea = hitArea
    }

    static func transform(source: CGRect, destination: CGRect) -> CGAffineTransform {
        let scale = min(1, destination.width / max(source.width, 1), destination.height / max(source.height, 1))
        return CGAffineTransform(translationX: destination.midX - source.midX, y: destination.midY - source.midY)
            .scaledBy(x: max(scale, 0.001), y: max(scale, 0.001))
    }

    /// Maps `source` (the simulator phone chassis rect) directly onto
    /// `destination` (the exact `iphone` symbol glyph rect). Linear affine
    /// interpolation keeps the simulator's true proportions while large and
    /// gently eases into the icon's exact proportions as it shrinks below 40pt.
    static func morphTransform(source: CGRect, destination: CGRect) -> CGAffineTransform {
        let sx = max(destination.width / max(source.width, 1), 0.001)
        let sy = max(destination.height / max(source.height, 1), 0.001)
        return CGAffineTransform(translationX: destination.midX - source.midX,
                                 y: destination.midY - source.midY)
            .scaledBy(x: sx, y: sy)
    }

    func update(_ request: FloatingPanelMinimisation?, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) {
        guard let request else {
            guard collapsed != nil else { return }
            stopAllAnimationsAtPresentation()
            controlReturnTask?.cancel()
            controlReturnTask = nil
            setPhase(false)
            phaseHandler = nil
            restoreGlyph(animated: false)
            teardownFlightViews(clearCache: true)
            collapsed = nil
            content.transform = .identity
            content.alpha = 1
            content.isHidden = false
            hitArea.isUserInteractionEnabled = true
            hitArea.accessibilityElementsHidden = false
            return
        }
        guard let container = content.superview, let window = container.window,
              content.bounds.width > 0, content.bounds.height > 0 else { return }
        phaseHandler = request.phase
        // Video frames and expanded-panel layout do not need a toolbar scan.
        guard collapsed != request.collapsed || (request.collapsed && flightAnimator == nil) else { return }

        // `frame` includes the in-flight transform. Bounds + center describe
        // the stationary layout even when a second tap reverses the flight.
        let source = CGRect(x: content.center.x - content.bounds.width / 2,
                            y: content.center.y - content.bounds.height / 2,
                            width: content.bounds.width, height: content.bounds.height)
        let sourceInWindow = container.convert(source, to: window)
        let destination = request.destination.frame(in: container)
            ?? CGRect(x: source.maxX - 1, y: source.minY, width: 1, height: 1)
        let small = Self.transform(source: source, destination: destination)

        // Read the button's place before the flight starts, and keep the last
        // good one for the moment the toolbar is mid-layout.
        let resolvedDestination = request.destination.frame(in: window)
        if let resolvedDestination {
            lastDestinationInWindow = resolvedDestination
            lastDestinationWindow = window
        }
        let destinationInWindow = resolvedDestination
            ?? (lastDestinationWindow === window ? lastDestinationInWindow : nil)
            ?? CGRect(x: sourceInWindow.maxX - 1, y: sourceInWindow.minY, width: 1, height: 1)

        if let resolved = request.destination.resolvedGlyph(in: container) {
            lastResolvedGlyphView = resolved.view
            lastResolvedImageView = resolved.imageView
            lastResolvedIsExplicitGlyph = resolved.isExplicitGlyph
        }
        let glyphView = lastResolvedGlyphView?.window === window ? lastResolvedGlyphView : nil
        let glyphImageView = lastResolvedImageView?.window === window ? lastResolvedImageView : nil
        let isExplicitGlyph = glyphView != nil && lastResolvedIsExplicitGlyph

        let targetIconRect = Self.resolveTargetIconRect(
            destinationInWindow: destinationInWindow,
            glyphView: glyphView,
            glyphImageView: glyphImageView,
            in: window,
            request: request
        )
        lastTargetIconRectInWindow = targetIconRect

        guard collapsed != request.collapsed else {
            // Rotation or a toolbar moving while minimised: restore from the
            // button's new position next time, rather than its old location.
            if request.collapsed, flightAnimator == nil {
                content.transform = small
            }
            return
        }

        let firstLayout = collapsed == nil
        let wasHidden = content.isHidden
        let activeCarrier = carrier
        let activeToolbar = toolbarSnapshotView
        stopAllAnimationsAtPresentation()
        collapsed = request.collapsed
        hitArea.isUserInteractionEnabled = !request.collapsed
        hitArea.accessibilityElementsHidden = request.collapsed

        let endTransform: CGAffineTransform = request.collapsed ? small : .identity
        let endAlpha: CGFloat = request.collapsed ? 0 : 1
        guard !firstLayout, !reduceMotion else {
            controlReturnTask?.cancel()
            controlReturnTask = nil
            setPhase(false)
            restoreGlyph(animated: false)
            teardownFlightViews(clearCache: true)
            content.transform = endTransform
            content.alpha = endAlpha
            content.isHidden = request.collapsed
            return
        }

        let layout = request.pictureLayout?(content.bounds.size)
        let pictureLocal = Self.resolvedPictureRect(in: content.bounds, requested: layout?.pictureRect)
        let pictureInWindow = CGRect(
            x: sourceInWindow.minX + pictureLocal.minX,
            y: sourceInWindow.minY + pictureLocal.minY,
            width: pictureLocal.width,
            height: pictureLocal.height
        )
        let toolbarLocal = Self.resolvedToolbarRect(in: content.bounds, toolbarHeight: layout?.toolbarHeight ?? 0)
        let toolbarInWindow = CGRect(
            x: sourceInWindow.minX + toolbarLocal.minX,
            y: sourceInWindow.minY + toolbarLocal.minY,
            width: toolbarLocal.width,
            height: toolbarLocal.height
        )
        let cornerRadius = layout?.cornerRadius ?? 20

        controlReturnTask?.cancel()
        controlReturnTask = nil

        if request.collapsed {
            setPhase(true)
            if let glyphView {
                // Clear the resting icon quickly so the glass button welcomes
                // the incoming morphing phone.
                hideGlyph(glyphView, animated: true)
            }
            let started = flyMorphToIcon(
                window: window,
                pictureLocal: pictureLocal,
                pictureInWindow: pictureInWindow,
                toolbarLocal: toolbarLocal,
                toolbarInWindow: toolbarInWindow,
                cornerRadius: cornerRadius,
                targetIconRect: targetIconRect,
                glyphView: glyphView,
                glyphImageView: glyphImageView,
                isExplicitGlyph: isExplicitGlyph,
                request: request,
                reusingCarrier: activeCarrier,
                reusingToolbar: activeToolbar
            )
            if !started {
                teardownFlightViews(clearCache: false)
                content.isHidden = false
                animateContentFallback(to: small, alpha: 0, collapsed: true)
            }
        } else {
            setPhase(true)
            let started = flyMorphFromIcon(
                window: window,
                pictureLocal: pictureLocal,
                pictureInWindow: pictureInWindow,
                toolbarLocal: toolbarLocal,
                toolbarInWindow: toolbarInWindow,
                cornerRadius: cornerRadius,
                targetIconRect: targetIconRect,
                glyphView: glyphView,
                glyphImageView: glyphImageView,
                isExplicitGlyph: isExplicitGlyph,
                request: request,
                reusingCarrier: activeCarrier,
                reusingToolbar: activeToolbar
            )
            if !started {
                teardownFlightViews(clearCache: false)
                if wasHidden {
                    content.transform = small
                    content.alpha = 0
                }
                content.isHidden = false
                animateContentFallback(to: .identity, alpha: 1, collapsed: false)
            }
        }
    }

    // MARK: - Morph flights

    private func flyMorphToIcon(
        window: UIWindow,
        pictureLocal: CGRect,
        pictureInWindow: CGRect,
        toolbarLocal: CGRect,
        toolbarInWindow: CGRect,
        cornerRadius: CGFloat,
        targetIconRect: CGRect,
        glyphView: UIView?,
        glyphImageView: UIImageView?,
        isExplicitGlyph: Bool,
        request: FloatingPanelMinimisation,
        reusingCarrier: MorphCarrierView?,
        reusingToolbar: UIView?
    ) -> Bool {
        let carrierView: MorphCarrierView
        let isReversing: Bool
        if let existing = reusingCarrier, existing.superview === window {
            carrierView = existing
            isReversing = true
        } else {
            isReversing = false
            guard let made = makeCarrier(
                window: window,
                pictureLocal: pictureLocal,
                pictureInWindow: pictureInWindow,
                cornerRadius: cornerRadius,
                targetIconRect: targetIconRect,
                glyphView: glyphView,
                glyphImageView: glyphImageView,
                isExplicitGlyph: isExplicitGlyph,
                request: request,
                startsAtIcon: false
            ) else { return false }
            carrierView = made
            window.addSubview(carrierView)
            carrier = carrierView
        }

        // Toolbar capsule dissolves cleanly in place rather than flying into the icon.
        let toolbarView: UIView?
        if let existing = reusingToolbar, existing.superview === window {
            toolbarView = existing
        } else if !toolbarLocal.isEmpty,
                  let snap = captureToolbarSnapshot(toolbarLocal: toolbarLocal, in: toolbarInWindow, window: window) {
            window.addSubview(snap)
            toolbarSnapshotView = snap
            toolbarView = snap
        } else {
            toolbarView = nil
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.isHidden = true
        CATransaction.commit()

        let endTransform = Self.morphTransform(source: carrierView.sourceRectInWindow, destination: carrierView.targetInkRectInWindow)
        let flight = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.90)
        flight.addAnimations {
            carrierView.transform = endTransform
        }

        // Overlapping mid-flight morph: the `iphone` outline rises around the
        // shrinking phone (~0.13s..0.30s) while the screen dissolves out of it
        // (~0.17s..0.33s), leaving the final ~90ms as a pure crisp `iphone` icon
        // settling smoothly into the button's exact center.
        let glyphDelay: TimeInterval = isReversing ? 0.02 : 0.13
        let glyphDuration: TimeInterval = isReversing ? 0.13 : 0.17
        let glyphAnim = UIViewPropertyAnimator(duration: glyphDuration, curve: .easeInOut) {
            carrierView.glyphView.alpha = 1
        }

        let pictureDelay: TimeInterval = isReversing ? 0.04 : 0.17
        let pictureDuration: TimeInterval = isReversing ? 0.13 : 0.16
        let pictureAnim = UIViewPropertyAnimator(duration: pictureDuration, curve: .easeIn) {
            carrierView.pictureContainer.alpha = 0
        }

        var activeList: [UIViewPropertyAnimator] = [flight, glyphAnim, pictureAnim]

        if let toolbarView {
            let barAnim = UIViewPropertyAnimator(duration: 0.11, curve: .easeOut) {
                toolbarView.alpha = 0
                toolbarView.transform = CGAffineTransform(translationX: 0, y: 8).scaledBy(x: 0.92, y: 0.92)
            }
            barAnim.addCompletion { [weak self, weak toolbarView] position in
                guard position == .end, let toolbarView else { return }
                toolbarView.removeFromSuperview()
                if self?.toolbarSnapshotView === toolbarView {
                    self?.toolbarSnapshotView = nil
                }
            }
            activeList.append(barAnim)
            barAnim.startAnimation()
        }

        flight.addCompletion { [weak self, weak flight] position in
            guard let self, let flight, self.flightAnimator === flight else { return }
            guard position == .end else { return }
            self.finishMinimiseLanding(carrierView: carrierView)
        }

        flightAnimator = flight
        animators = activeList
        flight.startAnimation()
        glyphAnim.startAnimation(afterDelay: glyphDelay)
        pictureAnim.startAnimation(afterDelay: pictureDelay)
        return true
    }

    private func flyMorphFromIcon(
        window: UIWindow,
        pictureLocal: CGRect,
        pictureInWindow: CGRect,
        toolbarLocal: CGRect,
        toolbarInWindow: CGRect,
        cornerRadius: CGFloat,
        targetIconRect: CGRect,
        glyphView: UIView?,
        glyphImageView: UIImageView?,
        isExplicitGlyph: Bool,
        request: FloatingPanelMinimisation,
        reusingCarrier: MorphCarrierView?,
        reusingToolbar: UIView?
    ) -> Bool {
        let carrierView: MorphCarrierView
        let isReversing: Bool
        if let existing = reusingCarrier, existing.superview === window {
            carrierView = existing
            isReversing = true
        } else {
            isReversing = false
            guard let made = makeCarrier(
                window: window,
                pictureLocal: pictureLocal,
                pictureInWindow: pictureInWindow,
                cornerRadius: cornerRadius,
                targetIconRect: targetIconRect,
                glyphView: glyphView,
                glyphImageView: glyphImageView,
                isExplicitGlyph: isExplicitGlyph,
                request: request,
                startsAtIcon: true
            ) else { return false }
            carrierView = made
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let glyphView {
                // Hide the real toolbar icon in the exact same transaction the
                // carrier appears on top of it: visually the icon itself lifts off.
                hideGlyph(glyphView, animated: false)
            }
            window.addSubview(carrierView)
            carrier = carrierView
            content.isHidden = true
            CATransaction.commit()
        }

        if isReversing {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.isHidden = true
            CATransaction.commit()
        }

        // Toolbar capsule blooms gently back into place above the arriving phone.
        let toolbarView: UIView?
        if let existing = reusingToolbar, existing.superview === window {
            toolbarView = existing
        } else if !toolbarLocal.isEmpty,
                  let snap = restoreToolbarSnapshot(toolbarLocal: toolbarLocal, in: toolbarInWindow, window: window) {
            snap.alpha = 0
            snap.transform = CGAffineTransform(translationX: 0, y: 8).scaledBy(x: 0.94, y: 0.94)
            window.addSubview(snap)
            toolbarSnapshotView = snap
            toolbarView = snap
        } else {
            toolbarView = nil
        }

        let flight = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.86)
        flight.addAnimations {
            carrierView.transform = .identity
        }

        // Screen blooms rapidly as the icon grows out of the button, while the
        // `iphone` outline dissolves seamlessly into the titanium chassis.
        let pictureDelay: TimeInterval = isReversing ? 0.0 : 0.02
        let pictureDuration: TimeInterval = isReversing ? 0.13 : 0.15
        let pictureAnim = UIViewPropertyAnimator(duration: pictureDuration, curve: .easeOut) {
            carrierView.pictureContainer.alpha = 1
        }

        let glyphDelay: TimeInterval = isReversing ? 0.0 : 0.06
        let glyphDuration: TimeInterval = isReversing ? 0.11 : 0.14
        let glyphAnim = UIViewPropertyAnimator(duration: glyphDuration, curve: .easeOut) {
            carrierView.glyphView.alpha = 0
        }

        var activeList: [UIViewPropertyAnimator] = [flight, pictureAnim, glyphAnim]

        if let toolbarView {
            let barAnim = UIViewPropertyAnimator(duration: 0.17, curve: .easeOut) {
                toolbarView.alpha = 1
                toolbarView.transform = .identity
            }
            activeList.append(barAnim)
            barAnim.startAnimation(afterDelay: isReversing ? 0.04 : 0.15)
        }

        // Once the expanding simulator has clearly left the button, softly bring
        // the resting toolbar icon back so the button stays ready to minimise again.
        controlReturnTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, !Task.isCancelled, self.collapsed == false else { return }
            self.restoreGlyph(animated: true)
        }

        flight.addCompletion { [weak self, weak flight] position in
            guard let self, let flight, self.flightAnimator === flight else { return }
            guard position == .end else { return }
            self.finishRestoreLanding()
        }

        flightAnimator = flight
        animators = activeList
        flight.startAnimation()
        pictureAnim.startAnimation(afterDelay: pictureDelay)
        glyphAnim.startAnimation(afterDelay: glyphDelay)
        return true
    }

    private func finishMinimiseLanding(carrierView: MorphCarrierView) {
        // Same-transaction handoff: reveal the exact real icon and remove the
        // pixel-matched carrier together so there is never a 1-frame blink or swap.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        restoreGlyph(animated: false)
        setPhase(false)
        if let pic = carrierView.pictureSnapshot {
            pic.removeFromSuperview()
            cachedPictureSnapshot = pic
            cachedPictureSize = carrierView.sourceRectInWindow.size
        }
        carrierView.removeFromSuperview()
        if carrier === carrierView { carrier = nil }
        toolbarSnapshotView?.removeFromSuperview()
        toolbarSnapshotView = nil
        CATransaction.commit()
        flightAnimator = nil
        animators = []
    }

    private func finishRestoreLanding() {
        controlReturnTask?.cancel()
        controlReturnTask = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        restoreGlyph(animated: false)
        setPhase(false)
        teardownFlightViews(clearCache: true)
        content.isHidden = false
        content.transform = .identity
        content.alpha = 1
        CATransaction.commit()
        flightAnimator = nil
        animators = []
    }

    // MARK: - Snapshot & carrier construction

    private func makeCarrier(
        window: UIWindow,
        pictureLocal: CGRect,
        pictureInWindow: CGRect,
        cornerRadius: CGFloat,
        targetIconRect: CGRect,
        glyphView: UIView?,
        glyphImageView: UIImageView?,
        isExplicitGlyph: Bool,
        request: FloatingPanelMinimisation,
        startsAtIcon: Bool
    ) -> MorphCarrierView? {
        let pictureSnapshot: UIView
        if startsAtIcon,
           let cached = cachedPictureSnapshot,
           abs(cachedPictureSize.width - pictureInWindow.width) < 1,
           abs(cachedPictureSize.height - pictureInWindow.height) < 1 {
            cached.transform = .identity
            pictureSnapshot = cached
            cachedPictureSnapshot = nil
        } else {
            let wasHidden = content.isHidden
            let savedTransform = content.transform
            let savedAlpha = content.alpha
            content.transform = .identity
            content.alpha = 1
            if wasHidden { content.isHidden = false }
            let captured = Self.snapshotRegion(of: content, rect: pictureLocal, allowScreenUpdate: true)
            if wasHidden { content.isHidden = true }
            content.transform = savedTransform
            content.alpha = savedAlpha
            guard let fresh = captured else { return nil }
            pictureSnapshot = fresh
        }

        let (glyphImage, glyphInkNormalized) = Self.makeHighResGlyphImage(
            glyphView: glyphView,
            glyphImageView: glyphImageView,
            isExplicitGlyph: isExplicitGlyph,
            targetSize: targetIconRect.size,
            window: window,
            request: request
        )
        let view = MorphCarrierView(
            sourceRect: pictureInWindow,
            targetIconRect: targetIconRect,
            glyphInkNormalized: glyphInkNormalized,
            cornerRadius: cornerRadius,
            pictureSnapshot: pictureSnapshot,
            glyphImage: glyphImage
        )
        if startsAtIcon {
            view.transform = Self.morphTransform(source: pictureInWindow, destination: view.targetInkRectInWindow)
            view.pictureContainer.alpha = 0
            view.glyphView.alpha = 1
        } else {
            view.transform = .identity
            view.pictureContainer.alpha = 1
            view.glyphView.alpha = 0
        }
        return view
    }

    private func captureToolbarSnapshot(toolbarLocal: CGRect, in toolbarInWindow: CGRect, window: UIWindow) -> UIView? {
        content.transform = .identity
        content.alpha = 1
        guard let snap = Self.snapshotRegion(of: content, rect: toolbarLocal, allowScreenUpdate: true) else { return nil }
        snap.isUserInteractionEnabled = false
        snap.accessibilityIdentifier = "FloatingPanelMinimiseToolbar"
        snap.transform = .identity
        snap.frame = toolbarInWindow
        snap.alpha = 1
        cachedToolbarSnapshot = snap
        return snap
    }

    private func restoreToolbarSnapshot(toolbarLocal: CGRect, in toolbarInWindow: CGRect, window: UIWindow) -> UIView? {
        if let cached = cachedToolbarSnapshot {
            cached.removeFromSuperview()
            cached.transform = .identity
            cached.frame = toolbarInWindow
            return cached
        }
        let wasHidden = content.isHidden
        let savedTransform = content.transform
        let savedAlpha = content.alpha
        content.transform = .identity
        content.alpha = 1
        if wasHidden { content.isHidden = false }
        let captured = Self.snapshotRegion(of: content, rect: toolbarLocal, allowScreenUpdate: true)
        if wasHidden { content.isHidden = true }
        content.transform = savedTransform
        content.alpha = savedAlpha
        guard let snap = captured else { return nil }
        snap.isUserInteractionEnabled = false
        snap.accessibilityIdentifier = "FloatingPanelMinimiseToolbar"
        snap.transform = .identity
        snap.frame = toolbarInWindow
        return snap
    }

    private static func snapshotRegion(of view: UIView, rect: CGRect, allowScreenUpdate: Bool) -> UIView? {
        let clamped = rect.intersection(view.bounds)
        guard clamped.width > 1, clamped.height > 1 else { return nil }
        if abs(clamped.width - view.bounds.width) < 0.5,
           abs(clamped.height - view.bounds.height) < 0.5,
           abs(clamped.minX) < 0.5, abs(clamped.minY) < 0.5 {
            if let snap = view.snapshotView(afterScreenUpdates: false) { return snap }
            return allowScreenUpdate ? view.snapshotView(afterScreenUpdates: true) : nil
        }
        if let snap = view.resizableSnapshotView(from: clamped, afterScreenUpdates: false, withCapInsets: .zero) {
            return snap
        }
        return allowScreenUpdate
            ? view.resizableSnapshotView(from: clamped, afterScreenUpdates: true, withCapInsets: .zero)
            : nil
    }

    // MARK: - Target icon geometry & crisp glyph rendering

    private static func resolvedPictureRect(in bounds: CGRect, requested: CGRect?) -> CGRect {
        guard let requested else { return bounds }
        let clamped = requested.intersection(bounds)
        return (clamped.width > 4 && clamped.height > 4) ? clamped : bounds
    }

    private static func resolvedToolbarRect(in bounds: CGRect, toolbarHeight: CGFloat) -> CGRect {
        let h = min(max(toolbarHeight, 0), bounds.height)
        guard h > 1 else { return .zero }
        return CGRect(x: 0, y: 0, width: bounds.width, height: h)
    }

    private static func resolveTargetIconRect(
        destinationInWindow: CGRect,
        glyphView: UIView?,
        glyphImageView: UIImageView?,
        in window: UIWindow,
        request: FloatingPanelMinimisation
    ) -> CGRect {
        if let imageView = glyphImageView, imageView.window === window, let superview = imageView.superview {
            // Use untransformed bounds + center so mid-flight scale animations on
            // the glyph never shrink the resolved landing rect on reversal.
            let restingBounds = imageView.bounds
            let centerInWindow = superview.convert(imageView.center, to: window)
            if restingBounds.width > 1, restingBounds.height > 1 {
                let visualSize: CGSize
                if let image = imageView.image, image.size.width > 0, image.size.height > 0 {
                    switch imageView.contentMode {
                    case .scaleAspectFit:
                        let s = min(restingBounds.width / image.size.width, restingBounds.height / image.size.height)
                        visualSize = CGSize(width: image.size.width * s, height: image.size.height * s)
                    case .scaleToFill:
                        visualSize = restingBounds.size
                    default:
                        visualSize = image.size
                    }
                } else {
                    visualSize = restingBounds.size
                }
                return CGRect(
                    x: centerInWindow.x - visualSize.width / 2,
                    y: centerInWindow.y - visualSize.height / 2,
                    width: visualSize.width,
                    height: visualSize.height
                )
            }
        }
        let config = UIImage.SymbolConfiguration(pointSize: request.iconPointSize, weight: request.iconWeight)
        let fallbackSize = UIImage(systemName: request.iconSymbolName, withConfiguration: config)?.size
            ?? CGSize(width: 15, height: 23)
        let width = min(destinationInWindow.width, fallbackSize.width)
        let height = min(destinationInWindow.height, fallbackSize.height)
        return CGRect(
            x: destinationInWindow.midX - width / 2,
            y: destinationInWindow.midY - height / 2,
            width: max(width, 1),
            height: max(height, 1)
        )
    }

    private static func makeHighResGlyphImage(
        glyphView: UIView?,
        glyphImageView: UIImageView?,
        isExplicitGlyph: Bool,
        targetSize: CGSize,
        window: UIWindow,
        request: FloatingPanelMinimisation
    ) -> (image: UIImage, inkNormalized: CGRect) {
        let template: UIImage
        if let existing = glyphImageView?.image {
            template = existing
        } else {
            let config = UIImage.SymbolConfiguration(pointSize: request.iconPointSize, weight: request.iconWeight)
            template = UIImage(systemName: request.iconSymbolName, withConfiguration: config) ?? UIImage()
        }
        let traits = glyphImageView?.traitCollection ?? glyphView?.traitCollection ?? window.traitCollection
        // Explicit custom toolbar glyphs (bottom bar circle) carry their true
        // foreground tint. Native UIKit Liquid Glass bar buttons (`_UIButtonBarButton`)
        // report inherited `systemBlue` on their inner image view even though iOS
        // renders monochrome toolbar symbols in `.label`.
        let tintSource: UIColor
        if isExplicitGlyph, let custom = glyphImageView?.tintColor ?? glyphView?.tintColor {
            tintSource = custom
        } else {
            tintSource = UIColor.ripul(.text)
        }
        let resolvedTint = tintSource.resolvedColor(with: traits)
        let tinted = template.withTintColor(resolvedTint, renderingMode: .alwaysOriginal)

        let format = UIGraphicsImageRendererFormat()
        // Render at 4x display scale so scaling up during the mid-flight morph
        // stays vector-crisp while landing at 1x matches the exact stroke weight.
        let displayScale = window.windowScene?.screen.scale ?? UIScreen.main.scale
        format.scale = max(displayScale, 2) * 4
        format.opaque = false
        let size = CGSize(width: max(targetSize.width, 1), height: max(targetSize.height, 1))
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            tinted.draw(in: CGRect(origin: .zero, size: size))
        }
        let inkRect = rendered.cgImage.flatMap(Self.inkBoundsNormalized(of:)) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return (rendered, inkRect)
    }

    /// Scans the alpha channel of the rendered symbol bitmap to find the exact
    /// normalized bounding box of the drawn `iphone` outline (stripping SF Symbol
    /// em-box padding) so the shrinking simulator bezel aligns edge-to-edge with
    /// the emerging icon stroke.
    static func inkBoundsNormalized(of cgImage: CGImage) -> CGRect? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 2, h > 2 else { return nil }
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        var minX = w
        var minY = h
        var maxX = -1
        var maxY = -1
        for y in 0..<h {
            let row = y * bytesPerRow
            for x in 0..<w {
                if pixels[row + x * 4 + 3] > 20 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX > minX, maxY > minY else { return nil }
        return CGRect(
            x: CGFloat(minX) / CGFloat(w),
            y: CGFloat(minY) / CGFloat(h),
            width: CGFloat(maxX - minX + 1) / CGFloat(w),
            height: CGFloat(maxY - minY + 1) / CGFloat(h)
        )
    }

    // MARK: - Fallback & cleanup

    private func animateContentFallback(to transform: CGAffineTransform, alpha: CGFloat, collapsed: Bool) {
        let flight = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.90)
        flight.addAnimations {
            self.content.transform = transform
            self.content.alpha = alpha
        }
        flight.addCompletion { [weak self, weak flight] _ in
            guard let self, let flight, self.flightAnimator === flight else { return }
            self.content.isHidden = self.collapsed == true
            self.restoreGlyph(animated: false)
            self.setPhase(false)
            self.flightAnimator = nil
            self.animators = []
        }
        flightAnimator = flight
        animators = [flight]
        flight.startAnimation()
    }

    private func teardownFlightViews(clearCache: Bool) {
        carrier?.removeFromSuperview()
        carrier = nil
        toolbarSnapshotView?.removeFromSuperview()
        toolbarSnapshotView = nil
        if clearCache {
            cachedPictureSnapshot = nil
            cachedToolbarSnapshot = nil
            cachedPictureSize = .zero
        }
    }

    private func setPhase(_ inFlight: Bool) {
        guard phaseInFlight != inFlight else { return }
        phaseInFlight = inFlight
        phaseHandler?(inFlight)
    }

    private func hideGlyph(_ view: UIView, animated: Bool) {
        if hiddenGlyphView !== view {
            restoreGlyph(animated: false)
            hiddenGlyphView = view
        }
        if animated {
            UIView.animate(withDuration: 0.09, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                view.alpha = 0
                view.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
            }
        } else {
            view.layer.removeAllAnimations()
            view.alpha = 0
            view.transform = .identity
        }
    }

    private func restoreGlyph(animated: Bool) {
        guard let view = hiddenGlyphView else { return }
        hiddenGlyphView = nil
        if animated {
            view.layer.removeAllAnimations()
            view.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            view.alpha = 0
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                view.alpha = 1
                view.transform = .identity
            }
        } else {
            view.layer.removeAllAnimations()
            view.alpha = 1
            view.transform = .identity
        }
    }

    private func stopAllAnimationsAtPresentation() {
        guard !animators.isEmpty else { return }
        let carrierTransform = carrier?.layer.presentation()?.affineTransform() ?? carrier?.transform
        let pictureOpacity = carrier?.pictureContainer.layer.presentation()?.opacity
        let glyphOpacity = carrier?.glyphView.layer.presentation()?.opacity
        let toolbarTransform = toolbarSnapshotView?.layer.presentation()?.affineTransform() ?? toolbarSnapshotView?.transform
        let toolbarOpacity = toolbarSnapshotView?.layer.presentation()?.opacity
        let contentTransform = content.layer.presentation()?.affineTransform() ?? content.transform
        let contentOpacity = content.layer.presentation()?.opacity ?? Float(content.alpha)

        for anim in animators {
            anim.stopAnimation(true)
        }
        animators = []
        flightAnimator = nil

        if let carrier, let carrierTransform {
            carrier.transform = carrierTransform
            if let pictureOpacity { carrier.pictureContainer.alpha = CGFloat(pictureOpacity) }
            if let glyphOpacity { carrier.glyphView.alpha = CGFloat(glyphOpacity) }
        } else {
            content.transform = contentTransform
            content.alpha = CGFloat(contentOpacity)
        }
        if let toolbarSnapshotView, let toolbarTransform {
            toolbarSnapshotView.transform = toolbarTransform
            if let toolbarOpacity { toolbarSnapshotView.alpha = CGFloat(toolbarOpacity) }
        }
    }
}
#endif
