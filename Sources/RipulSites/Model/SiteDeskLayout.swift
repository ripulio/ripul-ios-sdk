import CoreGraphics
import RipulAgentCore

/// How phones stand on the desk. Sizes and places only, so it can be tested.
enum SiteDeskLayout {
    static let gap: CGFloat = 72

    /// The first place to the right of the others, level with the last one, that covers none of them.
    static func spot(beside others: [CGRect], for size: CGSize) -> CGPoint {
        guard let last = others.last else { return .zero }
        var spot = CGPoint(x: last.maxX + gap, y: last.minY)
        while let inTheWay = others.first(where: { $0.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(CGRect(origin: spot, size: size)) }) {
            spot.x = inTheWay.maxX + gap
        }
        return spot
    }

    /// All of them, with room around for their titles.
    static func bounds(_ frames: [CGRect]) -> CGRect {
        frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }
    }

    /// A phone being dragged lines up with another's edges and with the usual gap beside it.
    static func snapped(_ frame: CGRect, to others: [CGRect], within reach: CGFloat) -> CGPoint {
        func nearest(_ value: CGFloat, _ lines: [CGFloat]) -> CGFloat {
            guard let best = lines.min(by: { abs($0 - value) < abs($1 - value) }), abs(best - value) <= reach else { return value }
            return best
        }
        let x = nearest(frame.minX, others.flatMap { [$0.minX, $0.maxX + gap, $0.minX - gap - frame.width, $0.midX - frame.width / 2] })
        let y = nearest(frame.minY, others.flatMap { [$0.minY, $0.maxY - frame.height, $0.midY - frame.height / 2] })
        return CGPoint(x: x, y: y)
    }
}
