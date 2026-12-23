import CoreGraphics
import QuartzCore

/// Match the controls in a row of tabs before looking up the feature's slot.
/// The same logic applies along the height of a vertical tab strip.
enum CmsFeatureTabRow {
    typealias Button = (position: CGFloat, length: CGFloat, alpha: CGFloat)

    static func indices(_ row: [Button], tabCount: Int) -> [Int] {
        guard !row.isEmpty else { return [] }
        let median = row.map { $0.length }.sorted()[row.count / 2]
        // iOS can keep a compact copy of the first button beside the full bar.
        // Where the selection lens duplicates a position, use the visible copy.
        func grouped(allowWide: Bool) -> [Int] {
            var result: [Int] = []
            for i in row.indices {
                let item = row[i]
                guard item.length >= median * 0.85,
                      allowWide || item.length <= median * 1.15 else { continue }
                if let j = result.firstIndex(where: { abs(row[$0].position - item.position) < 8 }) {
                    if item.alpha > row[result[j]].alpha { result[j] = i }
                } else {
                    result.append(i)
                }
            }
            return result.sorted { row[$0].position < row[$1].position }
        }

        let regular = grouped(allowWide: false)
        guard regular.count == tabCount - 1, regular.count >= 2 else { return regular }
        // A long title can make one real button wider than its peers. Recover it
        // only if it completes a regularly spaced row. Otherwise leave the gap
        // for the tracker's existing missing-button fallback.
        let full = grouped(allowWide: true)
        guard full.count == tabCount else { return regular }
        let steps = zip(full, full.dropFirst()).map { row[$1].position - row[$0].position }
        guard let shortest = steps.min(), let longest = steps.max(),
              longest <= shortest * 1.5 else { return regular }
        return full
    }
}

/// The tab bar feature disc's rule for jumps (CmsTabBarFeatureSlotTracker.steady):
/// a place more than `threshold` from the one shown is followed only once it
/// has held, within 2 pt, for `hold` seconds. On each tab change UIKit hands
/// back a mid-update place for about 33 ms (x 201 → 180 and y 822 → 31, then
/// back, on iOS 27.0, 31 October 2026), which made the disc flick left on
/// Peter's phone. Smooth movement (the bar minimizing, the accessory) passes
/// at once; a real jump (rotation, a new size) `hold` later.
struct CmsFeatureSteadiness {
    static let threshold: CGFloat = 12
    static let hold: CFTimeInterval = 0.08

    private var pending: CGPoint?
    private var since: CFTimeInterval = 0

    /// `accept`: show `place`. `waiting`: a jump is held; read again shortly.
    mutating func next(_ place: CGPoint, shown: CGPoint?, now: CFTimeInterval) -> (accept: Bool, waiting: Bool) {
        guard let shown, hypot(place.x - shown.x, place.y - shown.y) > Self.threshold else {
            pending = nil
            return (true, false)
        }
        if let p = pending, hypot(place.x - p.x, place.y - p.y) <= 2 {
            guard now - since >= Self.hold else { return (false, true) }
            pending = nil
            return (true, false)
        }
        pending = place
        since = now
        return (false, true)
    }
}
