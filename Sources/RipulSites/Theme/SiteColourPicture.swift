import CoreGraphics
import Foundation

/// A phone's screen in the flat colours of a `SiteColourKey`, read: which item drew each piece of it.
struct SiteColourPicture: Equatable, Sendable {
    /// Something one item drew: a line of words, a button, a card, the page behind it all.
    struct Piece: Hashable, Sendable {
        let item: String
        /// In the phone's own points.
        let frame: CGRect
        /// A disc, as a calendar's days can be.
        var isRound = false
        /// Some of it is exactly the item's colour. Without, it may be a photo that comes near one.
        var isSure = true
    }

    /// The smallest first, so the first one at a point is what a person means by it.
    let pieces: [Piece]

    /// What a person means by a point: the smallest thing there. A hair line, or a word a fingertip misses by
    /// a little, still counts when all that is right under it is a card or the page.
    func piece(at point: CGPoint, within slop: CGFloat = 3) -> Piece? {
        let under = pieces.first { $0.frame.contains(point) }
        // Between two lines of a paragraph, or past the end of its last.
        if under.map({ $0.frame.height > 40 }) ?? true,
           let words = Self.joined(pieces.filter { $0.frame.height <= Self.line && abs($0.frame.midY - point.y) < 60 }).first(where: { $0.frame.contains(point) }) { return words }
        func away(_ frame: CGRect) -> CGFloat { hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY)) }
        let near = pieces.filter { !$0.frame.contains(point) && away($0.frame) <= slop }.min { away($0.frame) < away($1.frame) }
        guard let near else { return under }
        guard let under else { return near }
        return under.frame.height > 40 && under.frame.width * under.frame.height > 6 * near.frame.width * near.frame.height ? near : under
    }

    /// What a piece lies on, nearest first: a word's badge, its card, the page.
    func behind(_ piece: Piece) -> [String] {
        let middle = CGPoint(x: piece.frame.midX, y: piece.frame.midY)
        var seen: Set<String> = [piece.item]
        return pieces.filter { $0.frame.contains(middle) && $0.frame.width * $0.frame.height > piece.frame.width * piece.frame.height && seen.insert($0.item).inserted }.map(\.item)
    }

    /// Everything some of the items drew.
    func pieces(of items: Set<String>) -> [Piece] { pieces.filter { items.contains($0.item) } }

    var items: Set<String> { Set(pieces.map(\.item)) }

    /// What to draw lines around for some of the items. The lines of a paragraph are one piece, and a word on
    /// a badge of its own colour is part of the badge.
    func outlines(of items: Set<String>) -> [Piece] {
        let all = pieces(of: items)
        var out: [Piece] = []
        for (index, piece) in all.enumerated() where !all[(index + 1)...].contains(where: { $0.frame.height < 120 && $0.frame.insetBy(dx: -1, dy: -1).contains(piece.frame) }) { out.append(piece) }
        return Self.joined(out)
    }

    /// The tallest a line of words is.
    private static let line: CGFloat = 34

    /// The words of a line as one piece. Small ones were read as one; the larger they are, the further apart they stand.
    private static func lines(_ pieces: [Piece]) -> [Piece] {
        var lines: [Piece] = []
        for piece in pieces.sorted(by: { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }) {
            let at = lines.lastIndex { before in
                let height = min(before.frame.height, piece.frame.height), gap = piece.frame.minX - before.frame.maxX
                return before.item == piece.item && !before.isRound && !piece.isRound && height >= 14 && max(before.frame.height, piece.frame.height) <= 60 && gap >= 0 && gap < 0.55 * height
                    && min(before.frame.maxY, piece.frame.maxY) - max(before.frame.minY, piece.frame.minY) > 0.6 * height
            }
            if let at { lines[at] = Piece(item: piece.item, frame: lines[at].frame.union(piece.frame), isSure: lines[at].isSure || piece.isSure) } else { lines.append(piece) }
        }
        return lines
    }

    /// The lines of a paragraph as one piece. Those of a large title stand further apart.
    private static func joined(_ pieces: [Piece]) -> [Piece] {
        var joined: [Piece] = [], last: [CGFloat] = []
        for piece in lines(pieces).sorted(by: { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }) {
            let at = joined.indices.last { index in
                let above = joined[index], gap = piece.frame.minY - above.frame.maxY
                return above.item == piece.item && !above.isRound && !piece.isRound && piece.frame.height <= line && gap > -4 && gap < max(9, 0.7 * min(last[index], piece.frame.height))
                    && (abs(above.frame.minX - piece.frame.minX) < 4 || abs(above.frame.midX - piece.frame.midX) < 4)
            }
            if let at { joined[at] = Piece(item: piece.item, frame: joined[at].frame.union(piece.frame), isSure: joined[at].isSure || piece.isSure); last[at] = piece.frame.height } else { joined.append(piece); last.append(piece.frame.height) }
        }
        return joined
    }

    /// With a piece no pixel could tell of: the selected tab, seen through the bar's glass.
    func adding(_ piece: Piece) -> SiteColourPicture {
        SiteColourPicture(pieces: (pieces.filter { $0.item != piece.item } + [piece]).sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    }
}

extension SiteColourPicture {
    /// - Parameters:
    ///   - pixels: Red, green, blue and one more byte for each pixel, row by row.
    ///   - scale: Pixels to a point. One is enough: the soft edges are read too.
    ///   - glass: Where a bar of glass lies over the page. What shows through it is nobody's.
    init(pixels: [UInt8], width: Int, height: Int, scale: CGFloat, key: SiteColourKey, space: SiteColourKey.Space, glass: [CGRect] = []) {
        // Letters stand this close to each other, and a letter's own parts this close above each other.
        let across = Int((7 * scale).rounded()), down = Int((3 * scale).rounded())
        // Wider than a letter's stroke, so it is what is behind the letters.
        let wide = Int((4 * scale).rounded())
        var open = [[Box]](repeating: [], count: key.ids.count), done: [(item: Int, box: Box)] = []
        let reader = SiteColourKey.Reader(key, space: space)
        // A screen has few colours, most of them many times over: what each was found to be.
        let slots = 1 << 15
        let known = UnsafeMutablePointer<(name: UInt64, found: SiteColourKey.Reader.Found)>.allocate(capacity: slots)
        known.initialize(repeating: (.max, .init()), count: slots)
        defer { known.deallocate() }

        pixels.withUnsafeBytes { raw in
            guard raw.count >= width * height * 4, let words = raw.bindMemory(to: UInt32.self).baseAddress else { return }
            var edges = SiteColourEdges(wide: wide)
            for y in 0..<height {
                let row = words + y * width
                let (first, tail, last) = edges.behind(row, width)
                var x = 0, behind = first
                while x < width {
                    if x == tail { behind = last }
                    let word = row[x]
                    var end = x &+ 1
                    while end < width, row[end] == word { end = end &+ 1 }
                    let pixel = UInt32(littleEndian: word) & 0xFF_FFFF, isWide = end &- x >= wide
                    // 24 bits of the pixel, 24 of what is behind it, and one each for whether there is and whether it is wide.
                    let name = UInt64(pixel) << 26 | UInt64(behind & 0x1FF_FFFF) << 1 | (isWide ? 1 : 0)
                    let slot = known + Int((name &* 0x9E37_79B9_7F4A_7C15) >> 49)
                    if slot.pointee.name != name { slot.pointee = (name, reader.read(pixel, over: behind == .max ? nil : behind, isWide: isWide)) }
                    let found = slot.pointee.found, item = Int(found.most)
                    if item >= 0 {
                        let run = Box(left: x, right: end &- 1, top: y, bottom: y, count: end &- x, solid: found.how == .solid || found.how == .fade ? end &- x : 0, isWash: found.how == .wash)
                        Self.add(run, to: &open[item], item: item, across: across, down: down, done: &done)
                    }
                    // A fade is another colour every pixel or two, and words stand on it as on anything flat.
                    if isWide || found.isGround { behind = pixel }
                    x = end
                }
            }
        }
        for (item, boxes) in open.enumerated() { done += boxes.map { (item, $0) } }
        func points(_ box: Box) -> CGRect { CGRect(x: CGFloat(box.left) / scale, y: CGFloat(box.top) / scale, width: CGFloat(box.width) / scale, height: CGFloat(box.height) / scale) }
        let least = max(3, Int(4 * scale)), thin = Int(6 * scale), tall = Int(60 * scale)
        let all = done
            .filter { item, box in
                guard box.count >= least, max(box.width, box.height) >= Int(2 * scale) else { return false }
                // A wash is an area. A strip of one is the end of a shadow.
                if box.isWash, min(box.width, box.height) < thin { return false }
                // The rounded corner of a card on its shadow: a faint diagonal, emptier than any letter.
                if box.solid == 0, box.count * 6 < box.area, max(box.width, box.height) < Int(16 * scale) { return false }
                // On a bar of glass, only what stands on it, such as a round button.
                let frame = points(box)
                return !glass.contains { $0.insetBy(dx: -4, dy: -4).contains(frame) } || (min(frame.width, frame.height) >= 24 && box.solid * 2 > box.count)
            }
            .sorted { ($0.box.area, $0.box.top, $0.box.left, $0.item) < ($1.box.area, $1.box.top, $1.box.left, $1.item) }
        pieces = all.enumerated()
            // A speck read inside another item's word is a slip in reading that word.
            .filter { index, speck in
                speck.box.count > Int(24 * scale) || !all[(index + 1)...].contains { word in
                    word.item != speck.item && word.box.height < tall && word.box.count >= speck.box.count * 5 && word.box.holds(speck.box)
                }
            }
            .map { _, found in Piece(item: key.ids[found.item], frame: points(found.box), isRound: found.box.isRound, isSure: found.box.isWash || found.box.solid * 25 >= found.box.count) }
    }

    private struct Box {
        var left: Int, right: Int, top: Int, bottom: Int, count: Int
        /// How many of its pixels are exactly the item's colour.
        var solid: Int
        /// Nothing in it but a wash.
        var isWash: Bool
        var width: Int { right - left + 1 }
        var height: Int { bottom - top + 1 }
        var area: Int { width * height }
        func holds(_ other: Box) -> Bool { other.left >= left - 1 && other.right <= right + 1 && other.top >= top - 1 && other.bottom <= bottom + 1 }
        /// A disc fills this much of the square around it, less what is written on it.
        var isRound: Bool { abs(width - height) <= max(2, width / 12) && width > 7 && width < 100 && Double(count) < 0.82 * Double(area) && Double(count) > 0.52 * Double(area) }
        mutating func join(_ other: Box) {
            left = min(left, other.left); right = max(right, other.right); top = min(top, other.top); bottom = max(bottom, other.bottom)
            count += other.count; solid += other.solid; isWash = isWash && other.isWash
        }
    }

    /// Join a run of one item's pixels to the pieces it touches, or start another.
    private static func add(_ run: Box, to open: inout [Box], item: Int, across: Int, down: Int, done: inout [(item: Int, box: Box)]) {
        var joined: Int?, index = 0
        while index < open.count {
            let box = open[index]
            if run.top - box.bottom > down {
                done.append((item, box))
                open.remove(at: index)
                if let at = joined, at > index { joined = at - 1 }
                continue
            }
            if run.left <= box.right + across, run.right >= box.left - across {
                if let at = joined {
                    open[at].join(box)
                    open.remove(at: index)
                    continue
                }
                open[index].join(run)
                joined = index
            }
            index += 1
        }
        if joined == nil { open.append(run) }
    }
}
