import SwiftUI
import Observation

private struct RipulBottomBarFrameKey: EnvironmentKey {
    static let defaultValue: CGRect? = nil
}

extension EnvironmentValues {
    /// Visible bottom navigation chrome in owning-window coordinates. nil for
    /// hidden bars, side rails, or hosts without bottom navigation.
    public var ripulBottomBarFrame: CGRect? {
        get { self[RipulBottomBarFrameKey.self] }
        set { self[RipulBottomBarFrameKey.self] = newValue }
    }
}

enum SessionsPanelLayout {
    static let bottomGap: CGFloat = 10
    /// Bottom gap when the sessions list sits beside the iPhone Duo's vertical
    /// tab rail (all Duo side-rail poses): matches the system tab rail's 24pt
    /// resting bottom edge so the sessions list, chat composer, and tab rail
    /// share one flat baseline (Peter, 24 November 2026).
    static let railAlignedBottomGap: CGFloat = 24

    static func panelBottomGap(besideRail: Bool) -> CGFloat {
        besideRail ? railAlignedBottomGap : bottomGap
    }

    /// ConcentricRectangle and Edge.Corner.Style are "26.0" in the SDK, but
    /// macOS 26.0 beta 25A5306g doesn't have them: naming them in a view's
    /// type crashed Ripul there at launch (2026-10-06). 26.1 has them. Check
    /// this before using `shape`, and keep it out of any view's concrete type.
    static var hasConcentricShapes: Bool {
        if #available(iOS 26.1, macOS 26.1, *) { return true }
        return false
    }

    @available(iOS 26.0, macOS 26.0, *)
    static var shape: ConcentricRectangle {
        shape(followsTopCorners: false, followsBottomCorners: true)
    }

    @available(iOS 26.0, macOS 26.0, *)
    static func shape(followsTopCorners: Bool, followsBottomCorners: Bool) -> ConcentricRectangle {
        ConcentricRectangle(
            topLeadingCorner: followsTopCorners ? .concentric(minimum: 16) : .fixed(16),
            topTrailingCorner: followsTopCorners ? .concentric(minimum: 16) : .fixed(16),
            bottomLeadingCorner: followsBottomCorners ? .concentric(minimum: 16) : .fixed(16),
            bottomTrailingCorner: followsBottomCorners ? .concentric(minimum: 16) : .fixed(16)
        )
    }

    static func scrollBottomInset(view: CGRect, safeBottom: CGFloat, bottomBar: CGRect?, gap: CGFloat = bottomGap) -> CGFloat {
        var unobscuredBottom = safeBottom
        if let bottomBar, bottomBar.intersects(view) {
            unobscuredBottom = min(unobscuredBottom, bottomBar.minY)
        }
        return max(0, view.maxY - unobscuredBottom) + gap
    }
}

/// A clearance measured by `SessionsScrollBoundsReader`, held by reference so
/// a new measurement redraws only what reads it (`MeasuredBottomPadding`),
/// not the list that owns it. Kept as the list's own state, every move of the
/// bar redrew every row: a turn of the open Duo moves it two or three times
/// (6 November 2026).
@MainActor @Observable
package final class MeasuredClearance {
    package init() {}
    var value: CGFloat = 0

    /// Write only a real change: a write of the same value still counts as a
    /// change for anything reading it.
    package func set(_ newValue: CGFloat) {
        if value != newValue { value = newValue }
    }
}

/// Bottom padding by a `MeasuredClearance`, read here and nowhere else.
package struct MeasuredBottomPadding: ViewModifier {
    package let clearance: MeasuredClearance

    package func body(content: Content) -> some View {
        content.padding(.bottom, clearance.value)
    }

    package init(clearance: MeasuredClearance) {
        self.clearance = clearance
    }
}

extension View {
    /// Lets a scroll view's last content scroll clear of floating bottom
    /// navigation (`ripulBottomBarFrame`). Measured against the view's real
    /// frame, so it works whether or not a host's reserved safe-area inset
    /// reached the scroll view, and never counts that inset twice.
    @available(iOS 17.0, macOS 14.0, *)
    public func ripulBottomBarScrollClearance(gap: CGFloat = 0) -> some View {
        modifier(SessionsScrollClearance(gap: gap))
    }
}

/// Leaves the panel's glass in place while the final row can scroll above
/// floating navigation. Measure locally so safe-area clearance already taken
/// by a sheet or a host is not applied a second time.
@available(iOS 17.0, macOS 14.0, *)
package struct SessionsScrollClearance: ViewModifier {
    package var actionBarHeight: CGFloat = 0
    var gap: CGFloat = SessionsPanelLayout.bottomGap
    @State private var measuredInset: CGFloat?

    package func body(content: Content) -> some View {
        #if os(iOS)
        let bottomInset = measuredInset ?? gap
        content
            .contentMargins(.bottom, bottomInset + actionBarHeight, for: .scrollContent)
            .contentMargins(.bottom, bottomInset + actionBarHeight, for: .scrollIndicators)
            .background(SessionsScrollBoundsReader(gap: gap) { measuredInset = $0 })
        #else
        content
        #endif
    }

    package init(actionBarHeight: CGFloat = 0, gap: CGFloat = SessionsPanelLayout.bottomGap) {
        self.actionBarHeight = actionBarHeight
        self.gap = gap
    }
}

#if os(iOS)
import UIKit

package struct SessionsScrollBoundsReader: UIViewRepresentable {
    package var gap: CGFloat = SessionsPanelLayout.bottomGap
    let onChange: (CGFloat) -> Void
    /// The bar to clear, read here rather than handed in by the view that
    /// uses the inset. A list that read it redrew every row each time the
    /// bar moved: two or three times in every turn of the open Duo, inside
    /// the turn itself (6 November 2026, `docs/main-thread.md`).
    @Environment(\.ripulBottomBarFrame) private var bottomBar
    /// Read here, not by the views that use the inset, so covering and
    /// uncovering the session list updates this reader alone.
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    /// The slide carrying the list, if any: measured where the list rests.
    @Environment(\.ripulSlideDisplacement) private var slide

    package func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        return view
    }

    package func updateUIView(_ view: ReaderView, context: Context) {
        view.bottomBar = bottomBar
        view.gap = gap
        view.onChange = onChange
        view.holds = !listCanBeSeen
        view.slide = slide
        view.scheduleReport()
    }

    package final class ReaderView: UIView {
        var bottomBar: CGRect?
        var gap: CGFloat = SessionsPanelLayout.bottomGap
        var onChange: ((CGFloat) -> Void)?
        /// A chat covers the session list: keep the inset it was laid out
        /// with. With the keyboard up over that chat, the strip under the
        /// home indicator counts as the keyboard's, so the list's bottom moved
        /// 34pt as the keyboard rose and back as it fell, and each report
        /// redrew the whole list behind the chat (19 October 2026). The first
        /// inset still goes through, and uncovering the list reports again.
        var holds = false
        /// Where a slide has the list, against where it rests. Carried toward
        /// the Duo's rail, the list met the bar it clears, and the inset it
        /// reported mid-slide laid the whole list out again under the finger
        /// (5 November 2026).
        weak var slide: SlideDisplacement?
        private var scheduled = false
        private var lastInset: CGFloat?

        package override func didMoveToWindow() {
            super.didMoveToWindow()
            scheduleReport()
        }

        package override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            scheduleReport()
        }

        package override func layoutSubviews() {
            super.layoutSubviews()
            scheduleReport()
        }

        func scheduleReport() {
            guard !scheduled else { return }
            scheduled = true
            // Window safe-area reads must happen outside SwiftUI evaluation.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let window = self.window, !self.bounds.isEmpty else { return }
                // Only the part of this view that is in the window. The inset
                // this reports becomes padding inside the view it measures, so
                // a view that overflows the window (the list on a phone turned
                // on its side, 440 points for content that needs more) measured
                // its own padding as more to clear and grew without end: past
                // 10,000 points and 85 a second on 11 October 2026, the whole
                // list redrawn each time and one core at 100%.
                let resting = self.convert(self.bounds, to: window).offsetBy(dx: -(self.slide?.total ?? 0), dy: 0)
                let visible = resting.intersection(window.bounds)
                guard !visible.isNull, !visible.isEmpty else { return }
                let inset = SessionsPanelLayout.scrollBottomInset(
                    view: visible,
                    safeBottom: window.bounds.maxY - window.safeAreaInsets.bottom,
                    bottomBar: self.bottomBar, gap: self.gap
                )
                guard inset != self.lastInset, !self.holds || self.lastInset == nil else { return }
                self.lastInset = inset
                self.onChange?(inset)
            }
        }
    }

    package init(gap: CGFloat = SessionsPanelLayout.bottomGap, onChange: @escaping (CGFloat) -> Void) {
        self.gap = gap
        self.onChange = onChange
    }
}
#endif

/// Bottom gap of the Sessions panel stack: `SessionsPanelLayout.bottomGap`
/// (10pt) everywhere except beside the iPhone Duo's vertical tab rail, where
/// it rises to `railAlignedBottomGap` (24pt) so the sessions panel, chat
/// composer, and tab rail share one flat bottom edge across all Duo side-rail
/// poses. Kept in a leaf `ViewModifier` so UIKit rail changes never invalidate
/// `GlassSessionsList.body`.
package struct SessionsPanelBottomPadding: ViewModifier {
    package var enabled: Bool = true
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @State private var besideRail = SystemTabRail.hasActiveRail()
    #endif

    private var bottomGap: CGFloat {
        guard enabled else { return 0 }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return SessionsPanelLayout.panelBottomGap(besideRail: besideRail)
        #else
        return SessionsPanelLayout.bottomGap
        #endif
    }

    package func body(content: Content) -> some View {
        content
            .padding(.bottom, bottomGap)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            .background {
                SessionsPanelRailPresenceReader { hasRail in
                    if besideRail != hasRail { besideRail = hasRail }
                }
            }
            #endif
    }

    package init(enabled: Bool = true) {
        self.enabled = enabled
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// Reports whether this panel sits inside a `UITabBarController` currently
/// showing the iPhone Duo's vertical system tab rail, watching `UITabBar`
/// visibility and orientation so folds and rotations update immediately
/// without walking the view hierarchy or firing during horizontal bar
/// collapse/expand animations on ordinary iPhones.
private struct SessionsPanelRailPresenceReader: UIViewRepresentable {
    let onChange: (Bool) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
        view.scheduleCheck()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) {
        view.clearWatch()
    }

    final class ProbeView: UIView {
        var onChange: ((Bool) -> Void)?
        private weak var watchedTabController: UITabBarController?
        private weak var watchedTabBar: UITabBar?
        private var tabBarProbe: TabBarOrientationProbe?
        private var tabBarHiddenWatch: NSKeyValueObservation?
        private var tabControllerHiddenWatch: NSKeyValueObservation?
        private var scheduled = false
        private var lastReported: Bool?

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil { clearWatch() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { watchTabBar(in: window) }
            scheduleCheck()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleCheck()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            scheduleCheck()
        }

        func scheduleCheck() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let window = self.window else { return }
                self.watchTabBar(in: window)
                // Modal sheets (such as a session picker) sit outside the tab
                // bar controller's view hierarchy and keep the standard 10pt gap.
                let hasRail: Bool
                if let rail = SystemTabRail.rail(in: window) {
                    hasRail = self.isDescendant(of: rail.controller.view)
                } else {
                    hasRail = false
                }
                guard hasRail != self.lastReported else { return }
                self.lastReported = hasRail
                self.onChange?(hasRail)
            }
        }

        private func watchTabBar(in window: UIWindow) {
            guard let controller = SystemTabRail.controller(in: window) else {
                clearWatch()
                return
            }
            let bar = controller.tabBar
            guard controller !== watchedTabController || bar !== watchedTabBar || tabBarProbe?.superview !== bar else { return }
            clearWatch()
            watchedTabController = controller
            watchedTabBar = bar
            let probe = TabBarOrientationProbe(frame: bar.bounds) { [weak self] in
                self?.scheduleCheck()
            }
            probe.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            probe.isUserInteractionEnabled = false
            probe.alpha = 0
            probe.accessibilityElementsHidden = true
            bar.insertSubview(probe, at: 0)
            tabBarProbe = probe
            tabBarHiddenWatch = bar.observe(\.isHidden, options: []) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.scheduleCheck() }
            }
            if #available(iOS 18.0, *) {
                tabControllerHiddenWatch = controller.observe(\.isTabBarHidden, options: []) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.scheduleCheck() }
                }
            }
        }

        func clearWatch() {
            tabControllerHiddenWatch = nil
            tabBarHiddenWatch = nil
            tabBarProbe?.removeFromSuperview()
            tabBarProbe = nil
            watchedTabBar = nil
            watchedTabController = nil
        }

        private final class TabBarOrientationProbe: UIView {
            private let onChange: () -> Void
            private var lastVertical: Bool?

            init(frame: CGRect, onChange: @escaping () -> Void) {
                self.onChange = onChange
                super.init(frame: frame)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

            override func layoutSubviews() {
                super.layoutSubviews()
                let isVertical = bounds.height > bounds.width
                guard isVertical != lastVertical else { return }
                let first = lastVertical == nil
                lastVertical = isVertical
                if !first { onChange() }
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard lastVertical != nil else { return }
                onChange()
            }
        }
    }
}
#endif
