import CoreGraphics
import RipulAgentCore

/// How phones stand on the desk. Sizes and places only, so it can be tested.
enum SiteDeskLayout {
    static let gap: CGFloat = 72
    /// Vertical gap between rows: clears the title bar above the next row's phones and the resize handle below the previous row.
    static let rowGap: CGFloat = 104

    /// The first place to the right of the others, level with the last one, that covers none of them.
    static func spot(beside others: [CGRect], for size: CGSize) -> CGPoint {
        guard let last = others.last else { return .zero }
        var spot = CGPoint(x: last.maxX + gap, y: last.minY)
        while let inTheWay = others.first(where: { $0.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(CGRect(origin: spot, size: size)) }) {
            spot.x = inTheWay.maxX + gap
        }
        return spot
    }

    /// Arrange `sizes` in a balanced multi-row grid that uses vertical space when the desk or zoom permits.
    ///
    /// - When `zoom` is `nil` (fitting the whole desk), picks the balanced row count that gives the largest
    ///   fitting scale inside `viewport`, breaking ties in favour of fewer rows.
    /// - When `zoom` is given (adding phones or zooming out), uses as many balanced rows (`columns >= rows`)
    ///   as fit inside `viewport` at `zoom` for 4+ phones, wraps 3+ phones when a single row overflows width,
    ///   and otherwise picks the row count that fits vertically with the least horizontal overflow.
    static func grid(sizes: [CGSize], in viewport: CGSize, zoom: CGFloat? = nil) -> [CGPoint] {
        guard !sizes.isEmpty else { return [] }
        guard sizes.count > 1 else { return [.zero] }

        struct Candidate {
            let rows: Int
            let columns: Int
            let origins: [CGPoint]
            let size: CGSize
        }

        func make(columns: Int) -> Candidate {
            var origins: [CGPoint] = []
            origins.reserveCapacity(sizes.count)
            var y: CGFloat = 0
            var maxWidth: CGFloat = 0
            var rowCount = 0
            var start = 0
            while start < sizes.count {
                let end = min(start + columns, sizes.count)
                var x: CGFloat = 0
                var rowHeight: CGFloat = 0
                for i in start..<end {
                    let s = sizes[i]
                    origins.append(CGPoint(x: x, y: y))
                    x += s.width + gap
                    rowHeight = max(rowHeight, s.height)
                }
                maxWidth = max(maxWidth, max(0, x - gap))
                y += rowHeight + rowGap
                rowCount += 1
                start = end
            }
            return Candidate(rows: rowCount, columns: columns, origins: origins, size: CGSize(width: maxWidth, height: max(0, y - rowGap)))
        }

        var candidates: [Candidate] = []
        var seenColumns = Set<Int>()
        for rows in 1...sizes.count {
            let cols = Int(ceil(Double(sizes.count) / Double(rows)))
            if seenColumns.insert(cols).inserted {
                candidates.append(make(columns: cols))
            }
        }
        guard let singleRow = candidates.first else { return [] }

        guard viewport.width > 0, viewport.height > 0 else {
            let fallbackCols = sizes.count <= 2 ? sizes.count : Int(ceil(sqrt(Double(sizes.count))))
            return make(columns: fallbackCols).origins
        }

        func fitScale(_ c: Candidate) -> CGFloat {
            guard c.size.width > 0, c.size.height > 0 else { return 1 }
            return min(1, viewport.width / c.size.width, viewport.height / c.size.height)
        }

        func bestByScale(_ list: [Candidate]) -> Candidate {
            list.reduce(list[0]) { best, next in
                let bestS = fitScale(best), nextS = fitScale(next)
                if nextS > bestS + 0.005 { return next }
                if abs(nextS - bestS) <= 0.005, next.rows < best.rows { return next }
                return best
            }
        }

        if let z = zoom, z > 0 {
            let availW = viewport.width / z
            let availH = viewport.height / z
            let fitsBoth = candidates.filter { $0.size.width <= availW && $0.size.height <= availH }
            if !fitsBoth.isEmpty {
                if sizes.count >= 4 {
                    // Use available vertical rows at this zoom without making the grid taller than wide (e.g. 2x2, 3x2, 4x2, 3x3).
                    if let balanced = fitsBoth.filter({ $0.columns >= $0.rows }).max(by: { $0.rows < $1.rows }) {
                        return balanced.origins
                    }
                }
                if singleRow.size.width <= availW {
                    return singleRow.origins
                }
                if let clean = fitsBoth.min(by: { $0.rows < $1.rows }) {
                    return clean.origins
                }
            }
            if singleRow.size.width > availW {
                let fitsVertically = candidates.filter { $0.size.height <= availH }
                if let bestVertical = fitsVertically.max(by: { ($0.rows, fitScale($0)) < ($1.rows, fitScale($1)) }) {
                    return bestVertical.origins
                }
            }
        }

        return bestByScale(candidates).origins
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
