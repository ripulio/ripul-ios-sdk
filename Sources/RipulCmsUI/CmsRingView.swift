import SwiftUI

/// The `ring` node: how far along something is, round a circle or part of one, with what stands in its middle. The track
/// goes the whole way round and the band over it as far as `fraction`. The web's is `RingNodeView`.
///
/// A ring with words in it grows with the phone's text size, as far as the width it is given. Past the first of the
/// accessibility sizes its words stop growing, as they would run over the band.
struct CmsRingView<Middle: View>: View {
    let ring: CmsPrimitive.Ring
    let side: CGFloat
    let fraction: Double
    let tint: Color
    let track: Color
    let hasMiddle: Bool
    @ViewBuilder let middle: Middle

    var body: some View {
        CmsGrownRing(ring: ring, side: side, fraction: fraction, tint: tint, track: track, hasMiddle: hasMiddle) { middle }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The ring itself, inside the limit on the text size, so that it and its words grow by the same text size.
private struct CmsGrownRing<Middle: View>: View {
    let ring: CmsPrimitive.Ring
    let side: CGFloat
    let fraction: Double
    let tint: Color
    let track: Color
    let hasMiddle: Bool
    @ViewBuilder let middle: Middle

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    private var thickness: CGFloat { min(side / 2 - 1, max(2, CGFloat(ring.thickness))) }

    var body: some View {
        CmsRingLayout(side: hasMiddle ? side * min(1.5, max(1, textScale)) : side, thickness: thickness) {
            ZStack {
                band(1, track)
                band(fraction, tint)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: fraction)
            }
            // With nothing in its middle to say it, a ring says how far along it is.
            .accessibilityElement()
            .accessibilityLabel(Text(max(0, min(1, fraction)), format: .percent.precision(.fractionLength(0))))
            .accessibilityHidden(hasMiddle)
            if hasMiddle {
                VStack(spacing: 0) { middle }
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func band(_ share: Double, _ color: Color) -> some View {
        Circle()
            .inset(by: thickness / 2)
            .trim(from: 0, to: CGFloat(ring.sweepAngle / 360 * max(0, min(1, share))))
            .stroke(color, style: StrokeStyle(lineWidth: thickness, lineCap: ring.roundEnds ? .round : .butt))
            .rotationEffect(.degrees(ring.startAngle))
    }
}

/// Keeps a ring square and no wider than it may be, with its middle clear of the band.
struct CmsRingLayout: Layout {
    let side: CGFloat
    let thickness: CGFloat

    /// The width what stands in the middle has, on a ring drawn this wide.
    static func room(inside drawn: CGFloat, thickness: CGFloat) -> CGFloat { max(24, drawn - 2 * thickness - 10) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let given = proposal.width.map { $0.isFinite ? $0 : side } ?? side
        let drawn = max(24, min(side, given))
        return CGSize(width: drawn, height: drawn)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        subviews.first?.place(at: centre, anchor: .center, proposal: ProposedViewSize(bounds.size))
        let room = Self.room(inside: bounds.width, thickness: thickness)
        for middle in subviews.dropFirst() {
            middle.place(at: centre, anchor: .center, proposal: ProposedViewSize(width: room, height: nil))
        }
    }
}
