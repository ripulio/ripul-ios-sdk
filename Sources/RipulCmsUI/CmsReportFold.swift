import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A period report can keep the cards immediately after it above its rows.
/// Lift those cards into the pinned layer once, preserving the calendar's
/// original place, the sidebar registrations and the rest of the page.
struct CmsPinnedReport {
    let frame: CmsBlockFrame
    let summary: CmsBlock
    let remaining: CmsPageBlocks
    let gap: CGFloat

    init?(blocks: CmsPageBlocks, calendar: CmsBlock) {
        guard calendar.type == "simpleCalendar", calendar.props.string("view") == "month",
              let key = calendar.props.object("periodReport")?.string("pinnedSummary"), !key.isEmpty,
              let parameter = calendar.props.string("parameterId"), !parameter.isEmpty,
              var header = calendar.frame, header.pin == "behind" else { return nil }
        let main: CmsPageBlocks
        if case .sidebar(_, let slots, _) = blocks, let content = slots["main"] {
            main = content
        } else {
            main = blocks
        }
        guard case .list(var items, let layout) = main, layout?.stackAxis != .horizontal,
              let first = items.firstIndex(where: { !CmsLevers.outOfFlow($0) }),
              items[first].id == calendar.id,
              let index = items.indices.dropFirst(first + 1).first(where: { !CmsLevers.outOfFlow(items[$0]) }),
              items[index].slug == key, items[index].type == "cards",
              items[index].props["visibleWhen"] == nil else { return nil }
        header.pinUnder = "straight"
        frame = header
        gap = layout?.gapPoints ?? 16
        summary = items.remove(at: index)
        let body = CmsPageBlocks.list(items: items, frame: layout)
        if case .sidebar(let variant, var slots, let frame) = blocks {
            slots["main"] = body
            remaining = .sidebar(variant: variant, slots: slots, frame: frame)
        } else {
            remaining = body
        }
    }
}

private struct CmsReportFoldKey: EnvironmentKey { static let defaultValue: Int? = nil }

extension EnvironmentValues {
    /// Only inside a report with a mounted, pinned summary. A change means
    /// the user reselected the tab and requested the top of the report.
    var cmsReportFoldSignal: Int? {
        get { self[CmsReportFoldKey.self] }
        set { self[CmsReportFoldKey.self] = newValue }
    }
}

enum CmsReportDrag: Equatable {
    case fold, reveal

    /// nil leaves the gesture with the native page or horizontal pager.
    static func begin(velocity: CGPoint, folded: Bool, onHeader: Bool, atTop: Bool) -> Self? {
        guard abs(velocity.y) > abs(velocity.x) else { return nil }
        if folded { return (onHeader || atTop) && velocity.y > 0 ? .reveal : nil }
        guard velocity.y < 0 else { return nil }
        return .fold
    }

    func progress(travel: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        return min(1, max(0, (self == .fold ? -travel : travel) / height))
    }

    func completes(progress: CGFloat, velocity: CGFloat) -> Bool {
        progress > 0.35 || (self == .fold ? -velocity : velocity) > 400
    }
}

#if os(iOS)
/// Only the rows scroll. Measure the composite after overlap and gap have
/// been consumed, without the placeholder's surface correction. Switching
/// to inline keeps the same fold state and a single copy of each block.
struct CmsReportViewport: View {
    let report: CmsPinnedReport
    let calendar: CmsBlock
    let margin: CGFloat
    let viewport: CGFloat
    let signal: Int
    @StateObject private var fold = CmsReportState()
    @State private var total: CGFloat = 0

    nonisolated static func retainedHeight(total: CGFloat, grid: CGFloat) -> CGFloat {
        max(0, total - grid)
    }

    var body: some View {
        let retained = Self.retainedHeight(total: total, grid: fold.visibleHeight)
        let pinned = CmsPinnedGeometry.canKeep(retained, viewport: viewport)
        VStack(spacing: 0) {
            if pinned {
                band
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
                        let delta = value.translation
                        guard abs(delta.height) > 28,
                              let drag = CmsReportDrag.begin(velocity: CGPoint(x: delta.width, y: delta.height),
                                                            folded: fold.folded, onHeader: true, atTop: false)
                        else { return }
                        fold.settle(drag == .fold)
                    })
                    .zIndex(1)
            }
            CmsTopScrollingView(signal: signal) {
                VStack(spacing: 0) {
                    if !pinned { band }
                    CmsBlockContainerView(container: report.remaining)
                        .environment(\.cmsPinnedFlowId, calendar.id)
                        .environment(\.cmsPinnedHeight, fold.empty)
                        .padding(.horizontal, margin)
                        .padding(.bottom, margin)
                }
                .background {
                    if pinned {
                        CmsReportPan(folded: fold.folded, reset: fold.reset, height: fold.height,
                                     track: fold.track, finish: fold.settle)
                    }
                }
            }
            // Allow the row viewport to shrink below its scroll margins.
            .frame(minHeight: 0, maxHeight: .infinity)
            .clipShape(CmsBelowLine(cut: pinned ? 0 : nil))
        }
        // Keep page overlays anchored to the host even with a tall open grid.
        .frame(height: viewport, alignment: .top)
        .onChange(of: pinned) { _, locked in
            if !locked { fold.settle(false) }
        }
    }

    private var band: some View {
        VStack(spacing: report.gap) {
            CmsBlockView(block: calendar, axis: .vertical)
                .environment(\.cmsReportFoldSignal, signal)
                .environmentObject(fold)
            CmsBlockView(block: report.summary, axis: .vertical)
        }
        .environment(\.cmsStackGap, report.gap)
        .padding(.horizontal, margin)
        .padding(.top, margin)
        // Reserve only the shadow at the cut, not a second full stack gap.
        .padding(.bottom, min(6, max(0, report.gap)))
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { total = $0 }
    }
}

private final class CmsReportState: ObservableObject {
    let empty = CmsPinnedPlaceHeight()
    @Published var height: CGFloat = 0
    @Published var visibleHeight: CGFloat = 0
    @Published var folded = false
    @Published var fraction: CGFloat = 1
    @Published var reset = 0

    func showTop() {
        reset &+= 1
        settle(false)
    }

    func track(_ part: CGFloat) { fraction = part }

    func settle(_ closed: Bool) {
        folded = closed
        withAnimation(.snappy) { fraction = closed ? 0 : 1 }
    }
}

struct CmsReportFold<Content: View>: View {
    let period: CmsReportPeriod
    let scrollSignal: Int
    let revealSignal: Int
    @ViewBuilder let content: () -> Content
    @EnvironmentObject private var fold: CmsReportState

    var body: some View {
        content()
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fold.height = $0 }
            .frame(height: fold.height > 0 ? fold.height * fold.fraction : nil, alignment: .top)
            .clipped()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fold.visibleHeight = $0 }
            .allowsHitTesting(!fold.folded)
            .accessibilityHidden(fold.folded)
            .onChange(of: scrollSignal) { _, _ in fold.settle(false) }
            .onChange(of: revealSignal) { _, _ in fold.showTop() }
            .onChange(of: period) { _, _ in fold.showTop() }
    }
}

/// One recognizer on the containing page. It wins only the drag that
/// changes the report height. Subsequent list scrolling remains native.
private struct CmsReportPan: UIViewRepresentable {
    let folded: Bool
    let reset: Int
    let height: CGFloat
    let track: (CGFloat) -> Void
    let finish: (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        let previous = probe.config?.reset
        probe.config = self
        if let previous, reset != previous { probe.showTop() }
    }

    static func dismantleUIView(_ probe: Probe, coordinator: ()) { probe.detach() }

    final class Probe: UIView {
        var config: CmsReportPan?
        private weak var scroll: UIScrollView?
        private var drag: CmsReportDrag?
        private lazy var rules = Rules(probe: self)
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { detach(); return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let page = ancestor as? UIScrollView, page !== scroll else { return }
            detach()
            scroll = page
            pan.delegate = rules
            page.addGestureRecognizer(pan)
        }

        func detach() {
            scroll?.removeGestureRecognizer(pan)
            scroll = nil
            drag = nil
        }

        func showTop() {
            DispatchQueue.main.async { [weak self] in
                guard let scroll = self?.scroll else { return }
                let top = -scroll.adjustedContentInset.top
                if scroll.contentOffset.y > top {
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: false)
                }
            }
        }

        func begin() -> Bool {
            guard let scroll, let config, config.height > 0 else { return false }
            drag = CmsReportDrag.begin(velocity: pan.velocity(in: scroll), folded: config.folded,
                                       onHeader: false,
                                       atTop: scroll.contentOffset.y + scroll.adjustedContentInset.top <= 1)
            return drag != nil
        }

        @objc private func dragged() {
            guard let drag, let config, let scroll else { return }
            let progress = drag.progress(travel: pan.translation(in: scroll).y, height: config.height)
            switch pan.state {
            case .began, .changed:
                config.track(drag == .fold ? 1 - progress : progress)
            case .ended, .cancelled, .failed:
                let complete = pan.state == .ended && drag.completes(progress: progress, velocity: pan.velocity(in: scroll).y)
                self.drag = nil
                config.finish(drag == .fold ? complete : !complete)
            default: break
            }
        }

        private final class Rules: NSObject, UIGestureRecognizerDelegate {
            weak var probe: Probe?
            init(probe: Probe) { self.probe = probe }

            func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
                probe?.begin() == true
            }

            func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                                   shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
                other === probe?.scroll?.panGestureRecognizer
            }
        }
    }
}
#endif
