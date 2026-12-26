import CoreGraphics
import Foundation
import RipulCmsCore

/// Where a block dragged on a phone would land.
///
/// Every list on the page has a gap before each of its blocks and one after the last. The
/// nearest one to the finger wins, drawn as a line between the blocks it is between. That needs
/// nothing from the layout but where the blocks are, so it works for a column, a row or a grid,
/// however a site nests them.
public struct SiteDropSpot: Equatable, Sendable {
    public let place: SitePlace
    public let index: Int
    /// The line to draw, or the whole of an empty container.
    public let line: CGRect
}

public enum SiteDropSpots {
    /// - Parameters:
    ///   - frame: where a block is on the phone; nil when it isn't on screen.
    ///   - moving: the block being dragged, which can't land in itself or where it already is.
    public static func nearest(to point: CGPoint, on pageId: String, of site: SiteDocument, moving: SiteBlockRef?,
                               frame: (String) -> CGRect?) -> SiteDropSpot? {
        var inside = Set<String>()
        if let moving { inside = site.blocksInside(moving); inside.insert(moving.blockId) }
        let from = moving.flatMap { site.place(of: $0) }
        var best: (spot: SiteDropSpot, distance: CGFloat, depth: Int)?

        func offer(_ spot: SiteDropSpot, depth: Int) {
            if let from, spot.place == from.place, spot.index == from.index || spot.index == from.index + 1 { return }
            let distance = spot.line.distance(to: point)
            // A deeper gap wins a near tie: at a container's edge its own first gap and the gap before it are a few points apart.
            if let best, distance > best.distance - (depth > best.depth ? -6 : 0) { return }
            best = (spot, distance, depth)
        }

        site.walk(pageId) { place, blocks in
            if let holder = place.blockId, inside.contains(holder) { return true }
            let depth = (place.blockId.map { site.ancestors(of: SiteBlockRef(pageId: pageId, blockId: $0)).count + 1 } ?? 0)
            let shown = blocks.enumerated().compactMap { index, block -> (index: Int, id: String, frame: CGRect)? in
                guard let id = block.objectValue?.string("id"), let frame = frame(id), frame.width > 0, frame.height > 0 else { return nil }
                return (index, id, frame)
            }
            guard !shown.isEmpty else {
                // Nothing in it: the container itself is the target, when it is on screen and really empty.
                if blocks.isEmpty, let holder = place.blockId, let frame = frame(holder), frame.contains(point) {
                    offer(SiteDropSpot(place: place, index: 0, line: frame.insetBy(dx: 4, dy: 4)), depth: depth)
                }
                return true
            }
            let sideways = runsSideways(shown.map(\.frame))
            for (at, block) in shown.enumerated() {
                let next = shown.indices.contains(at + 1) ? shown[at + 1].frame : nil
                if at == 0 { offer(SiteDropSpot(place: place, index: block.index, line: edge(of: block.frame, after: false, sideways: sideways, neighbour: nil)), depth: depth) }
                offer(SiteDropSpot(place: place, index: block.index + 1, line: edge(of: block.frame, after: true, sideways: sideways, neighbour: next)), depth: depth)
            }
            return true
        }
        return best?.spot
    }

    /// A row's blocks share a height band and move along; a column's don't.
    private static func runsSideways(_ frames: [CGRect]) -> Bool {
        guard frames.count > 1 else { return false }
        return zip(frames, frames.dropFirst()).allSatisfy { a, b in
            b.minX >= a.maxX - 1 && min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0
        }
    }

    private static func edge(of frame: CGRect, after: Bool, sideways: Bool, neighbour: CGRect?) -> CGRect {
        let thickness: CGFloat = 3
        if sideways {
            var x = after ? frame.maxX : frame.minX
            if let neighbour { x = (x + neighbour.minX) / 2 }
            return CGRect(x: x - thickness / 2, y: frame.minY, width: thickness, height: frame.height)
        }
        var y = after ? frame.maxY : frame.minY
        if let neighbour, neighbour.minY >= frame.maxY - 1 { y = (y + neighbour.minY) / 2 }
        return CGRect(x: frame.minX, y: y - thickness / 2, width: frame.width, height: thickness)
    }
}

extension CGRect {
    func distance(to point: CGPoint) -> CGFloat {
        hypot(max(minX - point.x, 0, point.x - maxX), max(minY - point.y, 0, point.y - maxY))
    }
}

extension SiteDocument {
    /// Every block a block holds, at any depth.
    func blocksInside(_ ref: SiteBlockRef) -> Set<String> {
        var out = Set<String>(), holders: Set<String> = [ref.blockId]
        // Lists come outermost first, so a holder is always known before what it holds.
        walk(ref.pageId) { place, blocks in
            if let holder = place.blockId, holders.contains(holder) {
                for id in blocks.compactMap({ $0.objectValue?.string("id") }) { out.insert(id); holders.insert(id) }
            }
            return true
        }
        return out
    }
}
