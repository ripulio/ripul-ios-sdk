import SwiftUI
import XCTest
@testable import RipulAgent

/// Deterministic performance invariants that fail immediately in `swift test`
/// if a future feature PR deletes a layout cache or breaks scroll-path equality.
@MainActor
final class PerfInvariantTests: XCTestCase {
    @available(iOS 17.0, macOS 14.0, *)
    func testSingleLineSlotLayoutCachesWidthAcrossRepeatedPassesAndInvalidatesOnUpdate() {
        let counter = MeasureCounter()
        let key = SingleLineStrutHeights.Key(font: .caption, size: .large, bold: false)

        // Trailing-slot mode (`fillsProposedWidth: false`): repeated same-width layout
        // passes must hit the width cache instead of re-measuring `subviews[1]`.
        let layout = SingleLineSlotLayout(
            minHeight: 16,
            alignment: .trailing,
            fillsProposedWidth: false,
            strutKey: key
        )
        let contentView = layout {
            Color.clear.frame(width: 10, height: 16)
            CountingMeasureView(counter: counter, width: 42, height: 16)
        }
        #if os(macOS)
        let host = NSHostingView(rootView: contentView)
        host.frame = CGRect(x: 0, y: 0, width: 120, height: 24)
        host.layoutSubtreeIfNeeded()
        let afterFirst = counter.measures
        XCTAssertGreaterThanOrEqual(afterFirst, 1, "Expected initial measurement of trailing slot")

        // Force repeated layout passes at the exact same proposal width without content changes.
        for _ in 0..<5 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(
            counter.measures, afterFirst,
            "SingleLineSlotLayout must cache trailing-slot width across repeated same-width layout passes (regression of b35035ec9 / ee6369946)"
        )

        // Updating content must invalidate the cached width so updated text/icons re-measure.
        host.rootView = layout {
            Color.clear.frame(width: 10, height: 16)
            CountingMeasureView(counter: counter, width: 68, height: 16)
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(
            counter.measures, afterFirst,
            "SingleLineSlotLayout.updateCache must invalidate measured width when subviews update"
        )
        #endif
    }

    @available(iOS 17.0, macOS 14.0, *)
    func testSingleLineSlotLayoutFillsProposedWidthSkipsContentMeasurement() {
        let counter = MeasureCounter()
        let key = SingleLineStrutHeights.Key(font: .body, size: .large, bold: false)
        let layout = SingleLineSlotLayout(
            minHeight: 20,
            alignment: .leading,
            fillsProposedWidth: true,
            strutKey: key
        )
        let contentView = layout {
            Color.clear.frame(width: 10, height: 20)
            CountingMeasureView(counter: counter, width: 180, height: 20)
        }
        #if os(macOS)
        let host = NSHostingView(rootView: contentView.frame(width: 240))
        host.frame = CGRect(x: 0, y: 0, width: 240, height: 28)
        host.layoutSubtreeIfNeeded()
        // `fillsProposedWidth: true` accepts finite proposed width directly without calling
        // `subviews[1].sizeThatFits` during `sizeThatFits`.
        XCTAssertLessThanOrEqual(counter.measures, 1)
        #endif
    }
}

private final class MeasureCounter {
    var measures = 0
}

private struct CountingMeasureView: View {
    let counter: MeasureCounter
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        CountingMeasureLayout(counter: counter, width: width, height: height) {
            Color.clear
        }
    }
}

private struct CountingMeasureLayout: Layout {
    let counter: MeasureCounter
    let width: CGFloat
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        counter.measures += 1
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
        }
    }
}
