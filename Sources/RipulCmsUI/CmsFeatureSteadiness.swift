import CoreGraphics
import QuartzCore

/// Match the controls in a row of tabs before looking up the feature's slot.
/// The same logic applies along the height of a vertical tab strip.
enum CmsFeatureTabRow {
    typealias Button = (position: CGFloat, length: CGFloat, alpha: CGFloat)

    /// Which of the controls found round a bar are its own, and whether they run down a strip.
    ///
    /// Where the bar holds more than one of them, it is those. A page's own controls can be found too, once somebody has come back
    /// to it (iOS 27.2): two carousels' dots, one far above the other, made a site's bar look like a strip, and its middle button
    /// was gone until another tab was opened (30 December 2026). The iPhone Duo's strip is outside its bar, so there it is all of
    /// them, by the line most of them share.
    static func row(_ frames: [CGRect], bar: CGRect) -> (members: [Int], vertical: Bool) {
        let inBar = frames.indices.filter { bar.contains(CGPoint(x: frames[$0].midX, y: frames[$0].midY)) }
        let apart = inBar.contains { abs(frames[$0].midX - frames[inBar[0]].midX) >= 8 || abs(frames[$0].midY - frames[inBar[0]].midY) >= 8 }
        let found = apart ? inBar : Array(frames.indices)
        let xs = found.map { frames[$0].midX }, ys = found.map { frames[$0].midY }
        let vertical = (ys.max() ?? 0) - (ys.min() ?? 0) > (xs.max() ?? 0) - (xs.min() ?? 0)
        var lines: [(cross: CGFloat, members: [Int])] = []
        for i in found {
            let cross = vertical ? frames[i].midX : frames[i].midY
            if let line = lines.firstIndex(where: { abs($0.cross - cross) < 6 }) { lines[line].members.append(i) }
            else { lines.append((cross, [i])) }
        }
        return (lines.max { $0.members.count < $1.members.count }?.members ?? [], vertical)
    }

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
