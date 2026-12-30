import Observation
import SwiftUI

/// Pure geometry and block-matching helpers for collapsible section disclosure
/// inside `CmsSectionScrollHost`, kept platform-neutral so macOS `swift test`
/// can verify them directly.
enum CmsSectionDisclosureMath {
    /// Clamps `currentOffsetY` into the valid scroll range `[minOffsetY, maxOffsetY]`
    /// for a target `contentHeight`, preventing sudden scroll-offset jumps when a
    /// section collapses near the bottom of the scroll view.
    static func clampedOffsetY(
        currentOffsetY: CGFloat,
        contentHeight: CGFloat,
        viewportHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> CGFloat {
        let minOffsetY = -topInset
        let maxOffsetY = max(minOffsetY, contentHeight + bottomInset - viewportHeight)
        return min(max(currentOffsetY, minOffsetY), maxOffsetY)
    }

    /// Resolves the height returned by `CmsSectionMeasureLayout.sizeThatFits`:
    /// finite viewport/bounds proposals return `proposedHeight` so `UIHostingController`
    /// never vertically centers a growing or shrinking section at
    /// `(bounds.height - measured.height) / 2` before the host resizes the view;
    /// unconstrained probes (`nil` or `>= 10_000_000`, e.g. `hosting.sizeThatFits(in:)`)
    /// return `measuredHeight`.
    static func resolvedMeasureHeight(proposedHeight: CGFloat?, measuredHeight: CGFloat) -> CGFloat {
        if let proposedHeight, proposedHeight.isFinite, proposedHeight < 10_000_000 {
            return proposedHeight
        }
        return measuredHeight
    }

    /// True when `frame` overlaps the vertical band `[minY, maxY]`, treating
    /// zero-height frames as points rather than empty CoreGraphics rects.
    static func intersectsVerticalWindow(frame: CGRect, minY: CGFloat, maxY: CGFloat) -> Bool {
        frame.maxY >= minY && frame.minY <= maxY
    }

    /// Off-screen section culling for `CmsSectionScrollHost`.
    ///
    /// Keeps ~1.5× viewport height pre-warmed above and below (`buffer`) at rest
    /// and never hides sections while actively scrolling or animating a disclosure
    /// fold — mid-fling `isHidden: true -> false` pops of large sections caused
    /// 10–16 ms commit spikes and extra GPU hitches at 120 Hz on iPhone 17 Pro Max.
    static func shouldHideSection(
        frame: CGRect,
        height: CGFloat,
        viewportBounds: CGRect,
        currentlyHidden: Bool,
        isScrolling: Bool,
        isAnimatingLayout: Bool
    ) -> Bool {
        if isAnimatingLayout { return false }
        let buffer = max(viewportBounds.height * 1.5, 1400)
        let inWindow = intersectsVerticalWindow(
            frame: frame,
            minY: viewportBounds.minY - buffer,
            maxY: viewportBounds.maxY + buffer
        )
        let hide = !inWindow || (height <= 0.5 && isScrolling)
        if isScrolling && hide { return currentlyHidden }
        return hide
    }

    /// Shortens the empty `CmsSectionScrollView` by `bottomCut` points from the
    /// bottom of the page and reduces its bottom `contentInset` by the exact same
    /// amount. Because `maxOffsetY = contentHeight + bottomInset - viewportHeight`,
    /// `(bottom - cut) - (height - cut) == bottom - height`: resting position,
    /// max scroll offset, bounce limits, and scroll indicator endpoint stay
    /// algebraically identical while keeping the scroll view out of iOS 27's
    /// bottom tab-bar scroll pocket (`BackdropView` via `_UIScrollPocketRegistrationInteraction`).
    static func scrollViewBottomPlacement(
        page: CGSize,
        bottom: CGFloat,
        bottomCut: CGFloat
    ) -> (frame: CGRect, bottomInset: CGFloat, appliedCut: CGFloat) {
        let safeBottom = max(0, bottom)
        guard page.height > 1, bottomCut > 0 else {
            return (CGRect(origin: .zero, size: page), safeBottom, 0)
        }
        let cut = min(max(0, bottomCut), safeBottom, page.height - 1)
        return (
            CGRect(x: 0, y: 0, width: page.width, height: max(0, page.height - cut)),
            safeBottom - cut,
            cut
        )
    }

    /// Vertical `sublayerTransform` translation applied to the stationary
    /// `CmsSectionContentViewportView` so content scrolls at `-scrollOffsetY`
    /// without mutating an ancestor `UIScrollView.bounds.origin` over hosted
    /// `UIHostingController` views.
    static func viewportSublayerTranslationY(scrollOffsetY: CGFloat) -> CGFloat {
        scrollOffsetY.isFinite ? -scrollOffsetY : 0
    }

    /// Maps a touch point in stationary `CmsSectionContentViewportView` bounds
    /// coordinates into document coordinates matching each child section's `frame`.
    static func viewportDocumentPoint(_ viewportPoint: CGPoint, scrollOffsetY: CGFloat) -> CGPoint {
        let offset = scrollOffsetY.isFinite ? scrollOffsetY : 0
        return CGPoint(x: viewportPoint.x, y: viewportPoint.y + offset)
    }

    /// True when `block` itself (or a nested child `section` block) is collapsible
    /// and resolves to `key`.
    static func blockMatchesCollapsibleSection(_ block: CmsBlock, key: String) -> Bool {
        if block.type == "section", block.props.bool("collapsible") == true {
            let resolved = block.props.string("sectionKey") ?? block.slug ?? block.id
            if resolved == key { return true }
        }
        guard let children = block.children else { return false }
        return containerMatchesCollapsibleSection(children, key: key)
    }

    private static func containerMatchesCollapsibleSection(_ container: CmsPageBlocks, key: String) -> Bool {
        switch container {
        case .list(let items, _), .canvas(let items, _, _, _), .carousel(let items, _):
            return items.contains { blockMatchesCollapsibleSection($0, key: key) }
        case .sidebar(_, let slots, _), .template(_, let slots, _):
            return slots.values.contains { containerMatchesCollapsibleSection($0, key: key) }
        }
    }
}

/// Coalesces section height measurements reported by `CmsSectionMeasureLayout`
/// without attaching `.onGeometryChange` (which subscribes to `RootTransform`
/// and forces SwiftUI `ViewGraph.updateOutputs` on every 120 Hz scroll frame).
@MainActor
final class CmsSectionHeightReporter {
    var lastHeight: CGFloat = -1
    private let onHeight: (CGFloat) -> Void

    init(onHeight: @escaping (CGFloat) -> Void) {
        self.onHeight = onHeight
    }

    func reset() {
        lastHeight = -1
    }

    func report(_ rawHeight: CGFloat) {
        guard rawHeight.isFinite else { return }
        let rounded = rawHeight.rounded(.up)
        guard abs(rounded - lastHeight) > 0.5 else { return }
        lastHeight = rounded
        let notify = onHeight
        DispatchQueue.main.async { notify(rounded) }
    }

    /// Thread-safe entry point for `CmsSectionMeasureLayout.placeSubviews`,
    /// which SwiftUI's `com.apple.SwiftUI.AsyncRenderer` can call off the main
    /// thread during async symbol/opacity animations on iOS 27+.
    nonisolated func reportFromLayout(_ rawHeight: CGFloat) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.report(rawHeight)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.report(rawHeight)
                }
            }
        }
    }
}

#if os(iOS)
import UIKit

/// Generic per-section UIKit scroll host for vertical CMS pages on iOS.
///
/// Replaces SwiftUI's single monolithic `ScrollView { VStack { ... } }` on top-level
/// vertical CMS pages so:
/// 1. Each top-level visible `CmsBlock` lives in its own child `UIHostingController`
///    inside a plain `UIScrollView` (`sizingOptions = []`, `safeAreaRegions = []`).
///    Touch-down hit-testing checks simple `CGRect` frames in microseconds and enters
///    SwiftUI `PlatformHitTestingManager` only for the single section under the finger
///    (and returns `self` in ~0.01 ms while decelerating).
/// 2. Off-screen sections outside a pre-warmed viewport buffer are culled via
///    `isHidden = true` when idle, and all section layers hide completely when the
///    screen is covered by another tab (`!screenIsShown` / `viewDidDisappear`), except
///    on a page kept in place (`cmsKeepsSectionsInPlace`).
/// 3. Scrolling never triggers SwiftUI root layout passes, `GeometryReader`, or
///    `contentOffset` KVO callbacks; `UIScrollViewDelegate` directly drives
///    `ChatSlideProbe.holdForScroll` and `NativeChatScrollFrames`.
/// 4. iOS 26/27 automatic scroll-edge `BackdropView` pockets are suppressed on host-
///    themed screens so `GlassTopBar` never stacks a duplicate full-width blur behind it.
struct CmsSectionScrollHost: View {
    let items: [CmsBlock]
    let awayPublishers: [CmsBlock]
    let gap: CGFloat
    let pageInsets: EdgeInsets
    let maxWidth: CGFloat?
    let extraBottomClearance: CGFloat
    let scrollToTopSignal: Int
    let scrollPerfPath: String?
    let hidesEdgeEffects: Bool
    var hidesTopEdgeEffect: Bool = true
    var ignoresTopSafeArea: Bool = true
    let onRefresh: (() async -> Void)?
    @ObservedObject var runtime: CmsRuntime

    @Environment(\.self) private var environment
    @Environment(\.screenIsShown) private var screenIsShown
    @Environment(\.cmsKeepsSectionsInPlace) private var keepsSectionsInPlace
    @Environment(\.ripulBottomBarFrame) private var bottomBarFrame
    @Environment(\.touchShortcut) private var usesTouchShortcut
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var safeInsets = EdgeInsets()

    private struct EnvSignature: Equatable {
        let colorScheme: ColorScheme
        let dynamicTypeSize: DynamicTypeSize
        let horizontalSizeClass: UserInterfaceSizeClass?
        let verticalSizeClass: UserInterfaceSizeClass?
        let layoutDirection: LayoutDirection
        let themeVersion: Int
        let ripulThemeVersion: Int
    }

    var body: some View {
        let envSignature = EnvSignature(
            colorScheme: colorScheme,
            dynamicTypeSize: dynamicTypeSize,
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass,
            layoutDirection: layoutDirection,
            themeVersion: runtime.themeVersion,
            ripulThemeVersion: RipulTheme.version
        )
        let bottomBarHeight = bottomBarFrame?.height ?? 0
        CmsSectionScrollRepresentable(
            items: items,
            gap: gap,
            pageInsets: pageInsets,
            maxWidth: maxWidth,
            safeInsets: safeInsets,
            bottomBarHeight: bottomBarHeight,
            extraBottomClearance: extraBottomClearance,
            scrollToTopSignal: scrollToTopSignal,
            scrollPerfPath: scrollPerfPath,
            hidesEdgeEffects: hidesEdgeEffects,
            hidesTopEdgeEffect: hidesTopEdgeEffect,
            usesTouchShortcut: usesTouchShortcut,
            isVisible: screenIsShown,
            keepsSectionsInPlace: keepsSectionsInPlace,
            envSignature: envSignature,
            environment: environment,
            runtime: runtime,
            onRefresh: onRefresh
        )
        .ignoresSafeArea(edges: ignoresTopSafeArea ? .all : [.bottom, .horizontal])
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { next in
            let adjusted = ignoresTopSafeArea ? next : EdgeInsets(top: 0, leading: next.leading, bottom: next.bottom, trailing: next.trailing)
            if safeInsets != adjusted { safeInsets = adjusted }
        }
        .modifier(CmsHostScrollEdgeEffectModifier(hide: hidesEdgeEffects))
        .background(alignment: .topLeading) {
            if !awayPublishers.isEmpty {
                ZStack {
                    ForEach(awayPublishers) { block in
                        CmsBlockView(block: block, axis: .vertical)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct CmsSectionScrollRepresentable<EnvSig: Equatable>: UIViewControllerRepresentable {
    let items: [CmsBlock]
    let gap: CGFloat
    let pageInsets: EdgeInsets
    let maxWidth: CGFloat?
    let safeInsets: EdgeInsets
    let bottomBarHeight: CGFloat
    let extraBottomClearance: CGFloat
    let scrollToTopSignal: Int
    let scrollPerfPath: String?
    let hidesEdgeEffects: Bool
    let hidesTopEdgeEffect: Bool
    let usesTouchShortcut: Bool
    let isVisible: Bool
    let keepsSectionsInPlace: Bool
    let envSignature: EnvSig
    let environment: EnvironmentValues
    let runtime: CmsRuntime
    let onRefresh: (() async -> Void)?

    func makeUIViewController(context: Context) -> CmsSectionScrollController<EnvSig> {
        CmsSectionScrollController(
            items: items,
            gap: gap,
            pageInsets: pageInsets,
            maxWidth: maxWidth,
            hidesEdgeEffects: hidesEdgeEffects,
            hidesTopEdgeEffect: hidesTopEdgeEffect,
            usesTouchShortcut: usesTouchShortcut,
            scrollPerfPath: scrollPerfPath,
            envSignature: envSignature,
            environment: environment,
            runtime: runtime
        )
    }

    func updateUIViewController(_ controller: CmsSectionScrollController<EnvSig>, context: Context) {
        controller.onRefresh = onRefresh
        controller.setHidesEdgeEffects(hidesEdgeEffects, top: hidesTopEdgeEffect)
        controller.setUsesTouchShortcut(usesTouchShortcut)
        controller.setScrollPerfPath(scrollPerfPath)
        controller.setKeepsSectionsInPlace(keepsSectionsInPlace)
        controller.setLayoutSpec(gap: gap, pageInsets: pageInsets, maxWidth: maxWidth)
        controller.setInsets(safeInsets, bottomBarHeight: bottomBarHeight, extraBottom: extraBottomClearance)
        controller.receiveScrollToTop(scrollToTopSignal)
        controller.setItems(
            items,
            envSignature: envSignature,
            environment: environment,
            runtime: runtime,
            isVisible: isVisible
        )
    }
}

private struct CmsInsideSectionScrollHostKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CmsSectionWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// True for any view nested inside `CmsSectionScrollHost`, letting large child
    /// `richList` blocks engage UIKit viewport virtualization instead of eagerly
    /// materializing every row inside a non-SwiftUI-`ScrollView` `LazyVStack`.
    var cmsInsideSectionScrollHost: Bool {
        get { self[CmsInsideSectionScrollHostKey.self] }
        set { self[CmsInsideSectionScrollHostKey.self] = newValue }
    }

    /// Current hosted section width inside `CmsSectionScrollHost` so adaptive child
    /// blocks (such as `richList` `density: "adaptive"`) avoid attaching per-scroll
    /// `.onGeometryChange` `RootTransform` observers inside `UIScrollView`.
    var cmsSectionWidth: CGFloat? {
        get { self[CmsSectionWidthKey.self] }
        set { self[CmsSectionWidthKey.self] = newValue }
    }
}

/// Stationary UIKit viewport holding `CmsSectionScrollController`'s child
/// `UIHostingController` section views as a sibling behind `CmsSectionScrollView`.
///
/// Scrolling translates `layer.sublayerTransform` by `(0, -contentOffset.y)` in
/// Core Animation instead of changing an ancestor `UIScrollView`'s `bounds.origin`
/// over the hosting views — eliminating 120 Hz `_geometryChanged:forAncestor:` ->
/// `_UIHostingView.updateTransform()` -> `ViewGraph.invalidateTransform()` ->
/// `AG::Subgraph::update()` (~48 ms/s) and `-[UIView _updateSafeAreaInsets]`
/// cascades across every mounted CMS section.
/// Exposed by sibling UIKit scroll containers (`CmsSectionContentViewportView`,
/// `CmsSectionScrollContainerView`) whose touch targets live outside their
/// companion `UIScrollView` so passive touch trackers (`WorkspaceChromeScrollTracking`)
/// still discover the real scroller on a first touch from rest.
@MainActor

final class CmsSectionContentViewportView: UIView, RipulAssociatedScrollViewHost {
    weak var associatedScrollView: CmsSectionScrollView?
    var ripulAssociatedScrollView: UIScrollView? { associatedScrollView }
    private(set) var scrollOffsetY: CGFloat = 0

    func setScrollOffsetY(_ y: CGFloat) {
        guard y.isFinite, abs(y - scrollOffsetY) > 0.001 else { return }
        scrollOffsetY = y
        let ty = CmsSectionDisclosureMath.viewportSublayerTranslationY(scrollOffsetY: y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DMakeTranslation(0, ty, 0)
        CATransaction.commit()
    }

    func animateScrollOffsetY(to targetY: CGFloat, duration: CFTimeInterval) {
        guard targetY.isFinite else { return }
        let fromTransform = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        let ty = CmsSectionDisclosureMath.viewportSublayerTranslationY(scrollOffsetY: targetY)
        let toTransform = CATransform3DMakeTranslation(0, ty, 0)
        scrollOffsetY = targetY
        let spring = CASpringAnimation(keyPath: "sublayerTransform")
        spring.fromValue = NSValue(caTransform3D: fromTransform)
        spring.toValue = NSValue(caTransform3D: toTransform)
        spring.mass = 1
        // Critically damped spring matching UIView.animate(usingSpringWithDamping: 1.0)
        let stiffness: CGFloat = duration <= 0.26 ? 560 : 420
        spring.stiffness = stiffness
        spring.damping = 2 * sqrt(stiffness)
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = toTransform
        CATransaction.commit()
        layer.add(spring, forKey: "cmsSectionFoldOffset")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled,
              self.point(inside: point, with: event) else { return nil }
        let docPoint = CmsSectionDisclosureMath.viewportDocumentPoint(point, scrollOffsetY: scrollOffsetY)
        for subview in subviews.reversed() {
            guard !subview.isHidden, subview.alpha > 0.01, subview.isUserInteractionEnabled else { continue }
            let local = CGPoint(x: docPoint.x - subview.frame.minX, y: docPoint.y - subview.frame.minY)
            if subview.point(inside: local, with: event),
               let hit = subview.hitTest(local, with: event) {
                return hit
            }
        }
        return nil
    }
}

private final class CmsSectionScrollContainerView: UIView, RipulAssociatedScrollViewHost {
    weak var associatedScrollView: CmsSectionScrollView?
    var ripulAssociatedScrollView: UIScrollView? { associatedScrollView }
}

final class CmsSectionScrollView: UIScrollView, RipulSectionedPage {
    package var sectionViews: [UIView] { contentViewport?.subviews ?? [] }
    /// Sibling viewport hosting the child `UIHostingController` sections.
    package weak var contentViewport: CmsSectionContentViewportView?
    /// When `true`, non-decelerating touches pass through to `contentViewport`
    /// while `panGestureRecognizer` lives on the parent container view.
    var passesThroughWhenNotDecelerating: Bool = false
    /// Points trimmed from the bottom of `CmsSectionScrollView.frame` (and from
    /// its bottom `contentInset`) so iOS 27 does not attach a full-width bottom
    /// scroll-pocket `BackdropView` while sections scroll full-bleed inside
    /// `contentViewport`.
    var bottomCut: CGFloat = 0
    /// Visible page bounds in scroll-content coordinates, including the bottom
    /// strip below `bounds.maxY` where `contentViewport` still renders sections.
    var pageBounds: CGRect {
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height + bottomCut)
    }

    /// Touches in the bottom strip still belong to the page (so tapping there
    /// catches a decelerating coast identically).
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bottomCut > 0 ? pageBounds.contains(point) : super.point(inside: point, with: event)
    }

    private final class ViewportListenerBox {
        weak var owner: AnyObject?
        let onScroll: @MainActor () -> Void
        let onIdle: @MainActor () -> Void

        init(owner: AnyObject, onScroll: @escaping @MainActor () -> Void, onIdle: @escaping @MainActor () -> Void) {
            self.owner = owner
            self.onScroll = onScroll
            self.onIdle = onIdle
        }
    }

    private var viewportListeners: [ObjectIdentifier: ViewportListenerBox] = [:]

    /// True while `CmsSectionScrollController` is dragging or decelerating.
    var isViewportScrolling: Bool = false
    /// True while the page's sections are in place: its screen is shown (not covered by another
    /// tab), or the page is kept in place while it is not (`cmsKeepsSectionsInPlace`).
    var isViewportScreenShown: Bool = true

    func addViewportListener(
        owner: AnyObject,
        onScroll: @escaping @MainActor () -> Void,
        onIdle: @escaping @MainActor () -> Void
    ) {
        viewportListeners[ObjectIdentifier(owner)] = ViewportListenerBox(owner: owner, onScroll: onScroll, onIdle: onIdle)
    }

    func removeViewportListener(owner: AnyObject) {
        viewportListeners.removeValue(forKey: ObjectIdentifier(owner))
    }

    @MainActor
    func notifyViewportScrolled() {
        guard !viewportListeners.isEmpty else { return }
        var deadKeys: [ObjectIdentifier] = []
        let snapshot = Array(viewportListeners)
        for (key, box) in snapshot {
            if box.owner == nil {
                deadKeys.append(key)
            } else {
                box.onScroll()
            }
        }
        for key in deadKeys { viewportListeners.removeValue(forKey: key) }
    }

    @MainActor
    func notifyViewportIdle() {
        guard !viewportListeners.isEmpty else { return }
        var deadKeys: [ObjectIdentifier] = []
        let snapshot = Array(viewportListeners)
        for (key, box) in snapshot {
            if box.owner == nil {
                deadKeys.append(key)
            } else {
                box.onIdle()
            }
        }
        for key in deadKeys { viewportListeners.removeValue(forKey: key) }
    }

    var hidesEdgeEffects: Bool = false {
        didSet {
            if hidesEdgeEffects { hideEdgeEffectsIfNeeded() }
        }
    }
    var hidesTopEdgeEffect: Bool = true {
        didSet {
            if hidesEdgeEffects { hideEdgeEffectsIfNeeded() }
        }
    }

    func hideEdgeEffectsIfNeeded() {
        guard hidesEdgeEffects else { return }
        if #available(iOS 26.0, *) {
            if topEdgeEffect.isHidden != hidesTopEdgeEffect { topEdgeEffect.isHidden = hidesTopEdgeEffect }
            if !bottomEdgeEffect.isHidden { bottomEdgeEffect.isHidden = true }
            if !leftEdgeEffect.isHidden { leftEdgeEffect.isHidden = true }
            if !rightEdgeEffect.isHidden { rightEdgeEffect.isHidden = true }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            hideEdgeEffectsIfNeeded()
        }
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        // iOS 27's `_UIScrollView._updatePockets` re-orders its internal pocket
        // view via `_addContentSubview:atBack:` during active scrolling; skip
        // redundant edge-effect checks mid-fling and re-verify on `.idle`.
        if !isViewportScrolling {
            hideEdgeEffectsIfNeeded()
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isDecelerating, self.point(inside: point, with: event) {
            return self
        }
        if passesThroughWhenNotDecelerating {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

@MainActor
@Observable
private final class CmsSectionVisibility {
    var isVisible: Bool
    var sectionWidth: CGFloat? = nil
    /// What the screen keeps clear beside it (`cmsScreenSides`).
    var sides = EdgeInsets()

    init(_ isVisible: Bool) {
        self.isVisible = isVisible
    }
}

/// Measures a hosted SwiftUI block or recycled virtual list cell at an exact width
/// without enabling `UIHostingController.sizingOptions = [.preferredContentSize]`
/// and without attaching `.onGeometryChange` inside a `UIScrollView`.
///
/// For live layout proposals into the hosting view's current bounds, returns the
/// proposed height and pins its child at `bounds.origin` (`.topLeading`) so
/// `UIHostingController` never vertically centers an overflowing or freshly-collapsed
/// child before the host resizes the view.
struct CmsSectionMeasureLayout: Layout {
    struct Cache {
        var measuredHeight: CGFloat = 0
    }

    var reporter: CmsSectionHeightReporter? = nil

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let child = subviews.first else {
            cache.measuredHeight = 0
            return CGSize(width: proposal.width ?? 0, height: 0)
        }
        let measured = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        cache.measuredHeight = measured.height
        let width = proposal.width ?? measured.width
        let height = CmsSectionDisclosureMath.resolvedMeasureHeight(
            proposedHeight: proposal.height,
            measuredHeight: measured.height
        )
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let child = subviews.first else { return }
        child.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
        if bounds.width > 0, let reporter {
            let measured = cache.measuredHeight
            reporter.reportFromLayout(measured)
        }
    }
}

private struct CmsSectionHostBridge: View {
    let id: String
    let visibility: CmsSectionVisibility
    let heightReporter: CmsSectionHeightReporter
    let block: CmsBlock
    let gap: CGFloat
    let pageMargin: CGFloat
    let runtime: CmsRuntime

    var body: some View {
        CmsSectionMeasureLayout(reporter: heightReporter) {
            CmsBlockView(block: block, axis: .vertical)
                .environment(\.cmsStackGap, gap)
                .environment(\.cmsPageMargin, pageMargin)
                .environment(\.screenIsShown, visibility.isVisible)
                .environment(\.ripulSessionListCanBeSeen, visibility.isVisible)
                .environment(\.cmsInsideSectionScrollHost, true)
                .environment(\.cmsSectionWidth, visibility.sectionWidth)
                .environment(\.cmsScreenSides, visibility.sides)
                .environmentObject(runtime)
        }
    }
}

@MainActor
private final class CmsSectionScrollController<EnvSig: Equatable>: UIViewController, UIScrollViewDelegate {
    private enum Phase: Equatable {
        case idle
        case interacting
        case decelerating
    }

    private final class Entry {
        let id: String
        var block: CmsBlock
        var gap: CGFloat
        var pageMargin: CGFloat
        var envSignature: EnvSig
        var runtimeID: ObjectIdentifier
        let visibility: CmsSectionVisibility
        let heightReporter: CmsSectionHeightReporter
        let containerView = UIView()
        let hosting: UIHostingController<AnyView>
        var collapseOverlay: UIView?
        var foldAnimationToken: Int = 0
        var frame: CGRect = .zero
        var height: CGFloat = 0
        var reportedHeight: CGFloat?
        var reportedWidth: CGFloat = 0

        init(
            id: String,
            block: CmsBlock,
            gap: CGFloat,
            pageMargin: CGFloat,
            envSignature: EnvSig,
            runtimeID: ObjectIdentifier,
            visibility: CmsSectionVisibility,
            heightReporter: CmsSectionHeightReporter,
            rootView: AnyView
        ) {
            self.id = id
            self.block = block
            self.gap = gap
            self.pageMargin = pageMargin
            self.envSignature = envSignature
            self.runtimeID = runtimeID
            self.visibility = visibility
            self.heightReporter = heightReporter
            self.hosting = UIHostingController(rootView: rootView)
        }
    }

    private struct PendingFold {
        let willFold: Bool
        let snapshot: UIView?
        let createdAt: CFTimeInterval
    }

    private let scrollView = CmsSectionScrollView()
    private let contentViewport = CmsSectionContentViewportView()
    var onRefresh: (() async -> Void)?

    private var entries: [Entry] = []
    private weak var observedRuntime: CmsRuntime?
    private var pendingFolds: [String: PendingFold] = [:]
    private var activeLayoutAnimations: Int = 0
    private var layoutAnimationToken: Int = 0
    private var pendingShrunkContentSize: CGSize?
    private var gap: CGFloat
    private var pageInsets: EdgeInsets
    private var maxWidth: CGFloat?
    private var hidesEdgeEffects: Bool
    private var hidesTopEdgeEffect: Bool
    private var usesTouchShortcut: Bool
    private var scrollPerfPath: String?
    #if DEBUG
    private var scrollFrames: NativeChatScrollFrames?
    #endif
    private var phase: Phase = .idle
    nonisolated(unsafe) private var motionLink: CADisplayLink?
    private var measuredWidth: CGFloat = 0
    private var needsSectionLayout = true
    private var needsLayoutAfterScroll = false
    private var dirtyEntryIDs: Set<String> = []
    private var isLayingOutSections = false
    private var hasHiddenSections = false
    private var hasAppearedOnce = false
    private var isVisible = true
    /// `cmsKeepsSectionsInPlace`: the page can be uncovered before it is told it is shown.
    private var keepsSectionsInPlace = false
    private var isDisappeared = false
    private var lastScrollToTopSignal: Int?
    private var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    /// The top inset last seen with the page at its top, where the large title is open. Closed, the
    /// bar is shorter, and going back to its height then would stop under a closed title.
    private var openTopInset: CGFloat = 0
    /// Full page insets before trimming `bottomCut` from the empty scroll view's frame.
    private var pageInset: UIEdgeInsets = .zero
    /// On its way back to the top. The title opens as it arrives, and the inset with it: moving the
    /// page to match would add to a journey UIKit is still making, and leave it short of the bar.
    private var isGoingToTop = false
    private var pendingUpdate: (items: [CmsBlock], envSignature: EnvSig, environment: EnvironmentValues, runtime: CmsRuntime)?

    init(
        items: [CmsBlock],
        gap: CGFloat,
        pageInsets: EdgeInsets,
        maxWidth: CGFloat?,
        hidesEdgeEffects: Bool,
        hidesTopEdgeEffect: Bool,
        usesTouchShortcut: Bool,
        scrollPerfPath: String?,
        envSignature: EnvSig,
        environment: EnvironmentValues,
        runtime: CmsRuntime
    ) {
        self.gap = gap
        self.pageInsets = pageInsets
        self.maxWidth = maxWidth
        self.hidesEdgeEffects = hidesEdgeEffects
        self.hidesTopEdgeEffect = hidesTopEdgeEffect
        self.usesTouchShortcut = usesTouchShortcut
        self.scrollPerfPath = scrollPerfPath
        super.init(nibName: nil, bundle: nil)
        setItems(items, envSignature: envSignature, environment: environment, runtime: runtime, isVisible: true)
    }

    deinit {
        motionLink?.invalidate()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        viewRespectsSystemMinimumLayoutMargins = false
        let container = CmsSectionScrollContainerView()
        container.backgroundColor = .clear
        container.insetsLayoutMarginsFromSafeArea = false
        container.associatedScrollView = scrollView

        contentViewport.backgroundColor = .clear
        contentViewport.clipsToBounds = false
        contentViewport.insetsLayoutMarginsFromSafeArea = false
        contentViewport.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentViewport.associatedScrollView = scrollView

        scrollView.autoresizingMask = []
        scrollView.alwaysBounceVertical = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.insetsLayoutMarginsFromSafeArea = false
        scrollView.backgroundColor = .clear
        scrollView.clipsToBounds = false
        scrollView.delegate = self
        scrollView.hidesEdgeEffects = hidesEdgeEffects
        scrollView.hidesTopEdgeEffect = hidesTopEdgeEffect
        scrollView.hideEdgeEffectsIfNeeded()
        scrollView.contentViewport = contentViewport
        scrollView.passesThroughWhenNotDecelerating = true

        container.addSubview(contentViewport)
        container.addSubview(scrollView)
        container.addGestureRecognizer(scrollView.panGestureRecognizer)
        view = container
        if hidesEdgeEffects {
            setContentScrollView(nil, for: hidesTopEdgeEffect ? .all : [.bottom, .leading, .trailing])
        }

        syncTouchShortcut()

        for entry in entries {
            mount(entry)
        }

        #if !targetEnvironment(macCatalyst)
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        scrollView.refreshControl = refreshControl
        #endif
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        suppressAncestorScrollEdgeEffectsIfNeeded()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        suppressAncestorScrollEdgeEffectsIfNeeded()
    }

    override func contentScrollView(for edge: NSDirectionalRectEdge) -> UIScrollView? {
        if !hidesEdgeEffects { return scrollView }
        if !hidesTopEdgeEffect, edge == .top { return scrollView }
        return nil
    }

    /// A site's own pages sit under the system's bars, which follow the page's scroll view: the large
    /// title closes as the page goes under it, and the tab bar shrinks. SwiftUI tells them of its own
    /// scroll views, never of one inside a controller, so every controller below the bars' is told of
    /// this one. Without it the title stayed open over the page (12 to 22 December 2026).
    private func leadBars() {
        guard !hidesEdgeEffects else { return }
        var ancestor = parent
        while let controller = ancestor, !(controller is UINavigationController), !(controller is UITabBarController) {
            controller.setContentScrollView(scrollView, for: .all)
            ancestor = controller.parent
        }
    }

    private func suppressAncestorScrollEdgeEffectsIfNeeded() {
        guard hidesEdgeEffects else { return leadBars() }
        let suppressedEdges: NSDirectionalRectEdge = hidesTopEdgeEffect ? .all : [.bottom, .leading, .trailing]
        setContentScrollView(nil, for: suppressedEdges)
        if !hidesTopEdgeEffect {
            setContentScrollView(scrollView, for: .top)
        }
        let edgesToClear: [NSDirectionalRectEdge] = hidesTopEdgeEffect ? [.top, .bottom] : [.bottom]
        var ancestor = parent
        while let vc = ancestor {
            if vc is UITabBarController || vc is UINavigationController {
                for edge in edgesToClear {
                    if vc.contentScrollView(for: edge) === scrollView {
                        vc.setContentScrollView(nil, for: edge)
                    }
                }
                if vc is UITabBarController { break }
            } else {
                vc.setContentScrollView(nil, for: suppressedEdges)
            }
            ancestor = vc.parent
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        suppressAncestorScrollEdgeEffectsIfNeeded()
        scrollView.hideEdgeEffectsIfNeeded()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasAppearedOnce = true
        isDisappeared = false
        syncSectionVisibilities()
        suppressAncestorScrollEdgeEffectsIfNeeded()
        if laysOut, let pending = pendingUpdate {
            pendingUpdate = nil
            setItems(
                pending.items,
                envSignature: pending.envSignature,
                environment: pending.environment,
                runtime: pending.runtime,
                isVisible: isVisible
            )
        } else if laysOut, needsSectionLayout, scrollView.bounds.width > 0 {
            layoutSections(force: false)
        }
        syncSectionVisibilities()
        updateVisibleSections()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isDisappeared = true
        syncSectionVisibilities()
        updateVisibleSections()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isDisappeared = true
        isGoingToTop = false
        if let path = scrollPerfPath {
            ChatSlideProbe.holdForScroll(path, false)
        }
        syncSectionVisibilities()
        updateVisibleSections()
        motionLink?.invalidate()
        motionLink = nil
    }

    func setHidesEdgeEffects(_ hide: Bool, top: Bool) {
        guard hidesEdgeEffects != hide || hidesTopEdgeEffect != top else { return }
        hidesEdgeEffects = hide
        hidesTopEdgeEffect = top
        scrollView.hidesEdgeEffects = hide
        scrollView.hidesTopEdgeEffect = top
        suppressAncestorScrollEdgeEffectsIfNeeded()
        applyInsets()
    }

    private var desiredBottomCut: CGFloat {
        hidesEdgeEffects ? max(0, pageInset.bottom) : 0
    }

    /// The sections are laid out and follow what changes: while the screen is shown, and
    /// always on a page kept in place.
    private var laysOut: Bool { isVisible || keepsSectionsInPlace }
    /// The sections are there to be drawn.
    private var inPlace: Bool { (isVisible && !isDisappeared) || keepsSectionsInPlace }

    func setKeepsSectionsInPlace(_ keeps: Bool) {
        guard keepsSectionsInPlace != keeps else { return }
        keepsSectionsInPlace = keeps
        syncSectionVisibilities()
        updateVisibleSections()
    }

    func setUsesTouchShortcut(_ uses: Bool) {
        guard usesTouchShortcut != uses else { return }
        usesTouchShortcut = uses
        syncTouchShortcut()
    }

    private func syncTouchShortcut() {
        guard isViewLoaded else { return }
        if usesTouchShortcut { CoastScrollTouchFastPath.register(scrollView) } else { CoastScrollTouchFastPath.unregister(scrollView) }
        if usesTouchShortcut, isVisible, !isDisappeared {
            CoastScrollTouchFastPath.registerRestContainer(view, scroller: scrollView)
        } else {
            CoastScrollTouchFastPath.unregisterRestContainer(view)
        }
    }

    func setScrollPerfPath(_ path: String?) {
        if scrollPerfPath != path {
            if let old = scrollPerfPath {
                ChatSlideProbe.holdForScroll(old, false)
            }
            scrollPerfPath = path
            #if DEBUG
            scrollFrames = nil
            #endif
        }
    }

    func setLayoutSpec(gap: CGFloat, pageInsets: EdgeInsets, maxWidth: CGFloat?) {
        guard self.gap != gap || self.pageInsets != pageInsets || self.maxWidth != maxWidth else { return }
        self.gap = gap
        self.pageInsets = pageInsets
        self.maxWidth = maxWidth
        needsSectionLayout = true
        if (laysOut && phase == .idle) || !hasAppearedOnce {
            if isViewLoaded, scrollView.bounds.width > 0 {
                layoutSections(force: true)
            }
        } else if hasAppearedOnce {
            needsLayoutAfterScroll = true
        }
    }

    func receiveScrollToTop(_ signal: Int) {
        defer { lastScrollToTopSignal = signal }
        guard let last = lastScrollToTopSignal, last != signal, isViewLoaded else { return }
        let top = -max(openTopInset, scrollView.contentInset.top)
        isGoingToTop = abs(scrollView.contentOffset.y - top) > 0.5
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: top), animated: true)
    }

    private func syncSectionVisibilities() {
        let screenShown = isVisible && !isDisappeared
        let changed = scrollView.isViewportScreenShown != inPlace
        scrollView.isViewportScreenShown = inPlace
        // One kept in place stands behind another while it isn't shown, and VoiceOver reads only what can be seen.
        // SwiftUI's `accessibilityHidden` doesn't reach these sections: each is a UIKit view of its own.
        if isViewLoaded, view.accessibilityElementsHidden == screenShown { view.accessibilityElementsHidden = !screenShown }
        syncTouchShortcut()
        for entry in entries {
            if entry.visibility.isVisible != screenShown {
                entry.visibility.isVisible = screenShown
            }
        }
        if changed {
            scrollView.notifyViewportScrolled()
        }
    }

    private func mount(_ entry: Entry) {
        // Never enable `.preferredContentSize`: UIKit re-measures at unconstrained width
        // on live ticks. Exact height updates arrive from `CmsSectionHostBridge`.
        // Top-anchor `containerView` so disclosure height animations change ONLY
        // `bounds.size.height` while keeping `layer.position.y` welded to the section top.
        entry.containerView.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        entry.containerView.backgroundColor = .clear
        entry.containerView.clipsToBounds = false
        entry.containerView.insetsLayoutMarginsFromSafeArea = false
        entry.hosting.sizingOptions = []
        entry.hosting.safeAreaRegions = []
        entry.hosting.viewRespectsSystemMinimumLayoutMargins = false
        entry.hosting.view.backgroundColor = .clear
        entry.hosting.view.autoresizingMask = []
        entry.hosting.view.insetsLayoutMarginsFromSafeArea = false
        addChild(entry.hosting)
        contentViewport.addSubview(entry.containerView)
        entry.containerView.addSubview(entry.hosting.view)
        entry.hosting.didMove(toParent: self)
    }

    private func attachFoldListener(to runtime: CmsRuntime) {
        guard observedRuntime !== runtime else { return }
        observedRuntime?.removeSectionFoldListener(owner: self)
        observedRuntime = runtime
        runtime.addSectionFoldListener(owner: self) { [weak self] sectionKey, willFold in
            self?.willToggleSectionFold(sectionKey: sectionKey, willFold: willFold)
        }
    }

    private func willToggleSectionFold(sectionKey: String, willFold: Bool) {
        guard isViewLoaded,
              hasAppearedOnce,
              isVisible,
              !isDisappeared,
              scrollView.window != nil,
              scrollView.bounds.width > 0,
              phase == .idle,
              !UIAccessibility.isReduceMotionEnabled else { return }
        guard let entry = entries.first(where: {
            CmsSectionDisclosureMath.blockMatchesCollapsibleSection($0.block, key: sectionKey)
        }) else { return }

        if !willFold {
            entry.collapseOverlay?.removeFromSuperview()
            entry.collapseOverlay = nil
        }

        let snapshot: UIView?
        if willFold, !entry.containerView.isHidden, entry.hosting.view.bounds.height > 1 {
            snapshot = entry.hosting.view.snapshotView(afterScreenUpdates: false)
        } else {
            snapshot = nil
        }
        // Clip synchronously before `foldedSections` mutates so newly mounted body views
        // never flash unclipped on frame 0 before `onGeometryChange` reports the new height.
        entry.containerView.clipsToBounds = true
        pendingFolds[entry.id] = PendingFold(
            willFold: willFold,
            snapshot: snapshot,
            createdAt: CACurrentMediaTime()
        )
    }

    private func pruneExpiredPendingFolds() {
        guard !pendingFolds.isEmpty else { return }
        let cutoff = CACurrentMediaTime() - 0.5
        for (id, fold) in pendingFolds where fold.createdAt < cutoff {
            pendingFolds.removeValue(forKey: id)
            if let entry = entries.first(where: { $0.id == id }),
               entry.collapseOverlay == nil,
               activeLayoutAnimations == 0 {
                entry.containerView.clipsToBounds = false
            }
        }
    }

    func setItems(
        _ items: [CmsBlock],
        envSignature: EnvSig,
        environment: EnvironmentValues,
        runtime: CmsRuntime,
        isVisible: Bool
    ) {
        attachFoldListener(to: runtime)
        let visibilityChanged = self.isVisible != isVisible
        self.isVisible = isVisible
        if visibilityChanged || phase == .idle {
            syncSectionVisibilities()
        }
        if (!laysOut || phase != .idle), hasAppearedOnce {
            pendingUpdate = (items, envSignature, environment, runtime)
            if visibilityChanged { updateVisibleSections() }
            return
        }
        pendingUpdate = nil

        var existingById = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        var nextEntries: [Entry] = []
        nextEntries.reserveCapacity(items.count)

        var createdIDs: Set<String> = []
        let screenShown = isVisible && !isDisappeared
        let pageMargin = pageInsets.leading
        let runtimeID = ObjectIdentifier(runtime)
        let onHeight: (String, CGFloat) -> Void = { [weak self] id, height in
            self?.sectionReportedHeight(id: id, height: height)
        }

        for block in items {
            if let existing = existingById.removeValue(forKey: block.id) {
                let needsRootUpdate = existing.block != block
                    || existing.gap != gap
                    || existing.pageMargin != pageMargin
                    || existing.envSignature != envSignature
                    || existing.runtimeID != runtimeID
                if needsRootUpdate {
                    existing.block = block
                    existing.gap = gap
                    existing.pageMargin = pageMargin
                    existing.envSignature = envSignature
                    existing.runtimeID = runtimeID
                    existing.hosting.rootView = AnyView(
                        CmsSectionHostBridge(
                            id: block.id,
                            visibility: existing.visibility,
                            heightReporter: existing.heightReporter,
                            block: block,
                            gap: gap,
                            pageMargin: pageMargin,
                            runtime: runtime
                        )
                        .cmsInheriting(environment)
                    )
                }
                nextEntries.append(existing)
            } else {
                let visibility = CmsSectionVisibility(screenShown)
                let blockId = block.id
                let heightReporter = CmsSectionHeightReporter { height in
                    onHeight(blockId, height)
                }
                let root = AnyView(
                    CmsSectionHostBridge(
                        id: block.id,
                        visibility: visibility,
                        heightReporter: heightReporter,
                        block: block,
                        gap: gap,
                        pageMargin: pageMargin,
                        runtime: runtime
                    )
                    .cmsInheriting(environment)
                )
                let created = Entry(
                    id: block.id,
                    block: block,
                    gap: gap,
                    pageMargin: pageMargin,
                    envSignature: envSignature,
                    runtimeID: runtimeID,
                    visibility: visibility,
                    heightReporter: heightReporter,
                    rootView: root
                )
                if isViewLoaded { mount(created) }
                createdIDs.insert(block.id)
                nextEntries.append(created)
            }
        }

        let orderChanged = entries.map(\.id) != nextEntries.map(\.id)
        for removed in existingById.values {
            removed.collapseOverlay?.removeFromSuperview()
            removed.collapseOverlay = nil
            pendingFolds.removeValue(forKey: removed.id)
            if isViewLoaded {
                removed.hosting.willMove(toParent: nil)
                removed.hosting.view.removeFromSuperview()
                removed.hosting.removeFromParent()
                removed.containerView.removeFromSuperview()
            }
        }

        entries = nextEntries
        if !createdIDs.isEmpty {
            dirtyEntryIDs.formUnion(createdIDs)
        }
        if orderChanged || !createdIDs.isEmpty || !existingById.isEmpty {
            needsSectionLayout = true
        }
        if isViewLoaded, scrollView.bounds.width > 0, (view.window != nil && !view.isHidden) || !hasAppearedOnce {
            if needsSectionLayout {
                layoutSections(force: false)
            } else {
                updateVisibleSections()
            }
        }
    }

    func setInsets(_ insets: EdgeInsets, bottomBarHeight: CGFloat, extraBottom: CGFloat) {
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let sides = rtl ? (insets.trailing, insets.leading) : (insets.leading, insets.trailing)
        if sides != sideInsets {
            sideInsets = sides
            needsSectionLayout = true
            if (laysOut && phase == .idle) || !hasAppearedOnce {
                if isViewLoaded, scrollView.bounds.width > 0 {
                    layoutSections(force: true)
                }
            } else if hasAppearedOnce {
                needsLayoutAfterScroll = true
            }
        }
        let top = insets.top
        let barFloor: CGFloat = bottomBarHeight > 0 ? bottomBarHeight + 16 : 0
        let bottom = max(insets.bottom, barFloor) + extraBottom
        pageInset = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        applyInsets()
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let placement = CmsSectionDisclosureMath.scrollViewBottomPlacement(
            page: view.bounds.size,
            bottom: pageInset.bottom,
            bottomCut: desiredBottomCut
        )
        let top = pageInset.top
        let inset = UIEdgeInsets(top: top, left: 0, bottom: placement.bottomInset, right: 0)
        let frameChanged = scrollView.frame != placement.frame
        let insetChanged = scrollView.contentInset != inset
        let cutChanged = scrollView.bottomCut != placement.appliedCut
        guard frameChanged || insetChanged || cutChanged else { return }

        let atTop = !isGoingToTop && scrollView.contentOffset.y <= -scrollView.contentInset.top + 0.5
        // The refresh control takes the offset below for somebody's pull, and the inset that follows moves nothing to
        // tell it otherwise: it stayed in sight over the clock on every page that opened.
        let refresh = scrollView.refreshControl.flatMap { atTop && !$0.isRefreshing ? $0 : nil }
        if refresh != nil { scrollView.refreshControl = nil }
        defer { if let refresh { scrollView.refreshControl = refresh } }

        scrollView.bottomCut = placement.appliedCut
        if atTop {
            openTopInset = top
            // The offset first: an inset alone looks like a page scrolled by as much, and the
            // navigation bar closes its large title before the page has moved.
            scrollView.contentOffset.y = -top
        }
        // Order frame and bottom-inset mutations so `maxOffsetY` never temporarily shrinks
        // and clamps `contentOffset.y` while scrolled near the bottom.
        let shrinkingFrame = placement.frame.height < scrollView.frame.height
        if shrinkingFrame {
            if frameChanged { scrollView.frame = placement.frame }
            if insetChanged {
                scrollView.contentInset = inset
                scrollView.verticalScrollIndicatorInsets = inset
            }
        } else {
            if insetChanged {
                scrollView.contentInset = inset
                scrollView.verticalScrollIndicatorInsets = inset
            }
            if frameChanged { scrollView.frame = placement.frame }
        }
        if atTop {
            scrollView.contentOffset.y = -top
            contentViewport.setScrollOffsetY(-top)
        }
    }

    private func sectionReportedHeight(id: String, height: CGFloat) {
        pruneExpiredPendingFolds()
        guard height.isFinite, let entry = entries.first(where: { $0.id == id }) else { return }
        entry.reportedHeight = height
        entry.reportedWidth = measuredWidth
        guard abs(height - entry.height) > 0.5 else { return }
        dirtyEntryIDs.insert(id)
        needsSectionLayout = true
        guard !isLayingOutSections else { return }
        if phase != .idle {
            pendingFolds.removeValue(forKey: id)
            needsLayoutAfterScroll = true
            return
        }
        let pendingFold = pendingFolds.removeValue(forKey: id)
        if (laysOut || !hasAppearedOnce), scrollView.bounds.width > 0,
           (view.window != nil && !view.isHidden) || !hasAppearedOnce {
            layoutSections(force: false, animatedFold: pendingFold.map { (id, $0) })
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        if contentViewport.frame != bounds {
            contentViewport.frame = bounds
        }
        applyInsets()
        contentViewport.setScrollOffsetY(scrollView.contentOffset.y)
        let width = scrollView.bounds.width
        if width > 0, (laysOut || !hasAppearedOnce), phase == .idle || !hasAppearedOnce,
           (needsSectionLayout || abs(width - measuredWidth) > 0.5) {
            layoutSections(force: false)
        } else {
            updateVisibleSections()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        contentViewport.setScrollOffsetY(scrollView.contentOffset.y)
        updateVisibleSections()
        self.scrollView.notifyViewportScrolled()
    }

    private func layoutSections(force: Bool, animatedFold: (id: String, pending: PendingFold)? = nil) {
        guard !isLayingOutSections else { return }
        let boundsWidth = scrollView.bounds.width
        let widthChanged = abs(boundsWidth - measuredWidth) > 0.5
        guard boundsWidth > 0, force || needsSectionLayout || widthChanged else { return }
        isLayingOutSections = true
        defer { isLayingOutSections = false }

        needsSectionLayout = false
        needsLayoutAfterScroll = false
        // Turned, the bars are another height.
        if widthChanged, measuredWidth > 0 { openTopInset = 0 }
        measuredWidth = boundsWidth
        let dirty = dirtyEntryIDs
        dirtyEntryIDs.removeAll(keepingCapacity: true)

        let availableWidth = max(0, boundsWidth - sideInsets.leading - sideInsets.trailing)
        let containerWidth = maxWidth.map { min($0, availableWidth) } ?? availableWidth
        let itemWidth = max(0, containerWidth - pageInsets.leading - pageInsets.trailing)
        let itemX = sideInsets.leading + (availableWidth - containerWidth) / 2 + pageInsets.leading
        // A column in the middle of a wide screen reaches neither side of it.
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let sides = containerWidth < availableWidth ? EdgeInsets()
            : EdgeInsets(top: 0, leading: rtl ? sideInsets.trailing : sideInsets.leading, bottom: 0, trailing: rtl ? sideInsets.leading : sideInsets.trailing)

        var y: CGFloat = pageInsets.top
        var hasVisible = false
        var nextFrames: [CGRect] = []
        var nextHeights: [CGFloat] = []
        nextFrames.reserveCapacity(entries.count)
        nextHeights.reserveCapacity(entries.count)

        let proposal = CGSize(width: itemWidth, height: .greatestFiniteMagnitude)
        for entry in entries {
            if entry.visibility.sectionWidth != itemWidth {
                entry.visibility.sectionWidth = itemWidth
            }
            if entry.visibility.sides != sides { entry.visibility.sides = sides }
            if widthChanged {
                entry.heightReporter.reset()
            }
            let height: CGFloat
            if !force, !widthChanged, let reported = entry.reportedHeight, abs(entry.reportedWidth - boundsWidth) <= 0.5 {
                height = reported
            } else if !force, !widthChanged, entry.height > 0.5, !dirty.contains(entry.id) {
                height = entry.height
            } else {
                height = entry.hosting.sizeThatFits(in: proposal).height
            }
            if height > 0.5 {
                if hasVisible { y += gap }
                let frame = CGRect(x: itemX, y: y, width: itemWidth, height: height)
                nextFrames.append(frame)
                nextHeights.append(height)
                y += height
                hasVisible = true
            } else {
                nextFrames.append(CGRect(x: itemX, y: y, width: itemWidth, height: 0))
                nextHeights.append(0)
            }
        }

        let totalHeight = hasVisible ? y + pageInsets.bottom : (pageInsets.top + pageInsets.bottom)
        let size = CGSize(width: boundsWidth, height: totalHeight)

        if let (toggledID, pending) = animatedFold,
           !force,
           !widthChanged,
           hasAppearedOnce,
           isVisible,
           !isDisappeared,
           scrollView.window != nil,
           !UIAccessibility.isReduceMotionEnabled,
           let toggledIndex = entries.firstIndex(where: { $0.id == toggledID }),
           abs(nextHeights[toggledIndex] - entries[toggledIndex].height) > 0.5 {
            animateFoldLayout(
                toggledIndex: toggledIndex,
                pending: pending,
                nextFrames: nextFrames,
                nextHeights: nextHeights,
                nextContentSize: size
            )
            return
        }

        if !force, !widthChanged, activeLayoutAnimations > 0,
           isVisible, !isDisappeared, scrollView.window != nil, !UIAccessibility.isReduceMotionEnabled {
            retargetActiveLayoutAnimation(nextFrames: nextFrames, nextHeights: nextHeights, nextContentSize: size)
            return
        }

        layoutAnimationToken += 1
        pendingShrunkContentSize = nil
        for index in entries.indices {
            let entry = entries[index]
            let frame = nextFrames[index]
            entry.height = nextHeights[index]
            entry.frame = frame
            if entry.containerView.frame != frame {
                entry.containerView.frame = frame
            }
            let hostingBounds = CGRect(origin: .zero, size: frame.size)
            if entry.hosting.view.frame != hostingBounds {
                entry.hosting.view.frame = hostingBounds
            }
        }

        if scrollView.contentSize != size { scrollView.contentSize = size }
        contentViewport.setScrollOffsetY(scrollView.contentOffset.y)
        updateVisibleSections()
        scrollView.notifyViewportScrolled()
    }

    /// Retargets an in-flight disclosure animation when a section's height refines mid-flight
    /// (for example async row/image sizing), avoiding non-animated model-layer writes that
    /// otherwise collide with Core Animation's additive spring animation.
    private func retargetActiveLayoutAnimation(
        nextFrames: [CGRect],
        nextHeights: [CGFloat],
        nextContentSize: CGSize
    ) {
        let oldTotalHeight = scrollView.contentSize.height
        let isShrinking = nextContentSize.height < oldTotalHeight - 0.5
        let clampedOffsetY = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: scrollView.contentOffset.y,
            contentHeight: nextContentSize.height,
            viewportHeight: scrollView.bounds.height,
            topInset: scrollView.contentInset.top,
            bottomInset: scrollView.contentInset.bottom
        )

        layoutAnimationToken += 1
        let thisLayoutToken = layoutAnimationToken
        activeLayoutAnimations += 1

        UIView.performWithoutAnimation {
            if !isShrinking {
                pendingShrunkContentSize = nil
                if scrollView.contentSize != nextContentSize {
                    scrollView.contentSize = nextContentSize
                }
            } else {
                pendingShrunkContentSize = nextContentSize
            }
            for index in entries.indices {
                let entry = entries[index]
                let nextFrame = nextFrames[index]
                let hostingBounds = CGRect(origin: .zero, size: nextFrame.size)
                if entry.hosting.view.frame != hostingBounds {
                    entry.hosting.view.frame = hostingBounds
                    entry.hosting.view.layoutIfNeeded()
                }
                entry.height = nextHeights[index]
                entry.frame = nextFrame
            }
        }

        if isShrinking, abs(clampedOffsetY - scrollView.contentOffset.y) > 0.5 {
            contentViewport.animateScrollOffsetY(to: clampedOffsetY, duration: 0.25)
        }
        UIView.animate(
            withDuration: 0.25,
            delay: 0,
            usingSpringWithDamping: 1.0,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) { [weak self] in
            guard let self else { return }
            for entry in self.entries {
                if entry.containerView.frame != entry.frame {
                    entry.containerView.frame = entry.frame
                }
            }
            if isShrinking, abs(clampedOffsetY - self.scrollView.contentOffset.y) > 0.5 {
                self.scrollView.contentOffset = CGPoint(x: self.scrollView.contentOffset.x, y: clampedOffsetY)
            }
        } completion: { [weak self] _ in
            guard let self else { return }
            self.activeLayoutAnimations = max(0, self.activeLayoutAnimations - 1)
            if isShrinking, self.layoutAnimationToken == thisLayoutToken, let shrunk = self.pendingShrunkContentSize {
                self.pendingShrunkContentSize = nil
                if self.scrollView.contentSize != shrunk {
                    self.scrollView.contentSize = shrunk
                }
            }
            self.updateVisibleSections()
            self.scrollView.notifyViewportScrolled()
        }
    }

    private func animateFoldLayout(
        toggledIndex: Int,
        pending: PendingFold,
        nextFrames: [CGRect],
        nextHeights: [CGFloat],
        nextContentSize: CGSize
    ) {
        let toggledEntry = entries[toggledIndex]
        let oldTotalHeight = scrollView.contentSize.height
        let isShrinking = nextContentSize.height < oldTotalHeight - 0.5
        let clampedOffsetY = CmsSectionDisclosureMath.clampedOffsetY(
            currentOffsetY: scrollView.contentOffset.y,
            contentHeight: nextContentSize.height,
            viewportHeight: scrollView.bounds.height,
            topInset: scrollView.contentInset.top,
            bottomInset: scrollView.contentInset.bottom
        )

        let bounds = scrollView.pageBounds
        let buffer: CGFloat = max(bounds.height * 1.5, 1400)
        let cullMinY = bounds.minY - buffer
        let cullMaxY = bounds.maxY + buffer

        layoutAnimationToken += 1
        let thisLayoutToken = layoutAnimationToken
        toggledEntry.foldAnimationToken += 1
        let entryToken = toggledEntry.foldAnimationToken
        activeLayoutAnimations += 1

        UIView.performWithoutAnimation {
            if !isShrinking {
                pendingShrunkContentSize = nil
                if scrollView.contentSize != nextContentSize {
                    scrollView.contentSize = nextContentSize
                }
            } else {
                pendingShrunkContentSize = nextContentSize
            }

            for index in entries.indices {
                let entry = entries[index]
                let oldFrame = entry.frame
                let nextFrame = nextFrames[index]
                let wasInWindow = CmsSectionDisclosureMath.intersectsVerticalWindow(frame: oldFrame, minY: cullMinY, maxY: cullMaxY)
                let willBeInWindow = CmsSectionDisclosureMath.intersectsVerticalWindow(frame: nextFrame, minY: cullMinY, maxY: cullMaxY)
                if (wasInWindow || willBeInWindow), entry.containerView.isHidden {
                    if oldFrame.width > 0, entry.containerView.frame != oldFrame {
                        entry.containerView.frame = oldFrame
                    }
                    entry.containerView.isHidden = false
                }
                let hostingBounds = CGRect(origin: .zero, size: nextFrame.size)
                if entry.hosting.view.frame != hostingBounds {
                    entry.hosting.view.frame = hostingBounds
                    entry.hosting.view.layoutIfNeeded()
                }
                entry.height = nextHeights[index]
                entry.frame = nextFrame
            }

            toggledEntry.collapseOverlay?.removeFromSuperview()
            toggledEntry.collapseOverlay = nil
            // Plain rectangular clip (cornerRadius == 0) during the disclosure slide only:
            // hardware scissor clip with zero offscreen roundedClip pass, cleared on completion.
            toggledEntry.containerView.clipsToBounds = true

            let collapsedHeight = nextFrames[toggledIndex].height
            if pending.willFold,
               let snapshot = pending.snapshot,
               snapshot.bounds.height > collapsedHeight + 0.5 {
                let bodyHeight = max(0, snapshot.bounds.height - collapsedHeight)
                let bodyClip = UIView(frame: CGRect(x: 0, y: collapsedHeight, width: nextFrames[toggledIndex].width, height: bodyHeight))
                bodyClip.backgroundColor = .clear
                bodyClip.clipsToBounds = true
                bodyClip.isUserInteractionEnabled = false
                snapshot.frame = CGRect(x: 0, y: -collapsedHeight, width: snapshot.bounds.width, height: snapshot.bounds.height)
                bodyClip.addSubview(snapshot)
                toggledEntry.containerView.insertSubview(bodyClip, belowSubview: toggledEntry.hosting.view)
                toggledEntry.collapseOverlay = bodyClip
            } else if !pending.willFold {
                scrollView.notifyViewportScrolled()
            }
        }

        let collapseOverlay = toggledEntry.collapseOverlay
        if isShrinking, abs(clampedOffsetY - scrollView.contentOffset.y) > 0.5 {
            contentViewport.animateScrollOffsetY(to: clampedOffsetY, duration: 0.30)
        }
        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 1.0,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) { [weak self] in
            guard let self else { return }
            for entry in self.entries {
                if entry.containerView.frame != entry.frame {
                    entry.containerView.frame = entry.frame
                }
            }
            collapseOverlay?.alpha = 0
            if isShrinking, abs(clampedOffsetY - self.scrollView.contentOffset.y) > 0.5 {
                self.scrollView.contentOffset = CGPoint(x: self.scrollView.contentOffset.x, y: clampedOffsetY)
            }
        } completion: { [weak self] _ in
            guard let self else { return }
            self.activeLayoutAnimations = max(0, self.activeLayoutAnimations - 1)
            if toggledEntry.foldAnimationToken == entryToken {
                toggledEntry.collapseOverlay?.removeFromSuperview()
                toggledEntry.collapseOverlay = nil
                toggledEntry.containerView.clipsToBounds = false
            }
            if isShrinking, self.layoutAnimationToken == thisLayoutToken, let shrunk = self.pendingShrunkContentSize {
                self.pendingShrunkContentSize = nil
                if self.scrollView.contentSize != shrunk {
                    self.scrollView.contentSize = shrunk
                }
            }
            self.updateVisibleSections()
            self.scrollView.notifyViewportScrolled()
        }
    }

    private func updateVisibleSections() {
        let bounds = scrollView.pageBounds
        guard bounds.width > 0 else { return }
        if !inPlace {
            var anyHidden = false
            for entry in entries {
                if !entry.containerView.isHidden {
                    entry.containerView.isHidden = true
                }
                anyHidden = true
            }
            hasHiddenSections = anyHidden
            return
        }
        let scrolling = phase != .idle
        // While scrolling, `shouldHideSection` never hides visible sections — it only
        // unhides currently-hidden ones. Once every section is unhidden, skip the loop
        // in O(1) on every 120 Hz scroll frame.
        if scrolling && !hasHiddenSections { return }
        let animating = activeLayoutAnimations > 0
        var anyHidden = false
        for entry in entries {
            let hide = CmsSectionDisclosureMath.shouldHideSection(
                frame: entry.frame,
                height: entry.height,
                viewportBounds: bounds,
                currentlyHidden: entry.containerView.isHidden,
                isScrolling: scrolling,
                isAnimatingLayout: animating
            )
            if entry.containerView.isHidden != hide {
                entry.containerView.isHidden = hide
            }
            if hide { anyHidden = true }
        }
        hasHiddenSections = anyHidden
    }

    @objc private func pulled(_ control: UIRefreshControl) {
        Task { @MainActor [weak self] in
            await self?.onRefresh?()
            control.endRefreshing()
        }
    }

    private func move(to new: Phase) {
        guard new != phase else { return }
        phase = new
        scrollView.isViewportScrolling = (new != .idle)
        updateMotionLink()
        if let path = scrollPerfPath {
            ChatSlideProbe.holdForScroll(path, new != .idle)
            #if DEBUG
            if new != .idle {
                let tracker: NativeChatScrollFrames
                if let existing = scrollFrames, existing.path == path {
                    tracker = existing
                } else {
                    let created = NativeChatScrollFrames(path: path)
                    created.log = { RipulLog.log($0) }
                    created.frameWork = { late in late ? "" : nil }
                    scrollFrames = created
                    tracker = created
                }
                tracker.begin(scrollView)
            }
            #endif
        }
        if new == .idle {
            scrollView.hideEdgeEffectsIfNeeded()
            scrollView.notifyViewportIdle()
            if laysOut, let pending = pendingUpdate {
                pendingUpdate = nil
                setItems(
                    pending.items,
                    envSignature: pending.envSignature,
                    environment: pending.environment,
                    runtime: pending.runtime,
                    isVisible: isVisible
                )
            } else if laysOut, (needsLayoutAfterScroll || needsSectionLayout), scrollView.bounds.width > 0 {
                layoutSections(force: false)
            }
            updateVisibleSections()
        }
    }

    private func updateMotionLink() {
        let wants = phase != .idle && scrollView.window != nil
        if wants, motionLink == nil {
            // perf-ok: active only while CmsSectionScrollView is dragging or decelerating; invalidated on .idle
            let link = CADisplayLink(target: self, selector: #selector(motionTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            motionLink = link
        } else if !wants, let link = motionLink {
            link.invalidate()
            motionLink = nil
        }
    }

    @objc private func motionTick(_ link: CADisplayLink) {
        if !scrollView.isTracking && !scrollView.isDragging && !scrollView.isDecelerating {
            move(to: .idle)
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isGoingToTop = false
        if let shrunk = pendingShrunkContentSize {
            pendingShrunkContentSize = nil
            if scrollView.contentSize != shrunk {
                scrollView.contentSize = shrunk
            }
        }
        move(to: .interacting)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        move(to: decelerate ? .decelerating : .idle)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { move(to: .idle) }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if isGoingToTop {
            isGoingToTop = false
            // The bar may have opened to another height than it had last time.
            if scrollView.contentOffset.y < -scrollView.contentInset.top { scrollView.contentOffset.y = -scrollView.contentInset.top }
        }
        move(to: .idle)
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) { move(to: .decelerating) }
}
#endif
