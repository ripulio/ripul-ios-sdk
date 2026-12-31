import CoreGraphics
import Foundation
import SwiftUI

/// A drawing, asked what a thing on it stands on. In its own pixels, four bytes to each.
struct SiteGround {
    let pixels: UnsafeBufferPointer<UInt8>
    let width: Int, height: Int
    /// Pixels to a point.
    let scale: CGFloat

    private typealias Colour = (r: Int, g: Int, b: Int)

    private func at(_ x: Int, _ y: Int) -> Colour {
        let place = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return (Int(pixels[place]), Int(pixels[place + 1]), Int(pixels[place + 2]))
    }

    private func far(_ a: Colour, _ b: Colour) -> Int { abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) }

    /// The colour there is most of. A gradient's or a shadow's next shade is the same one.
    private func most(_ points: some Sequence<(Int, Int)>) -> Colour {
        var count: [Int: (many: Int, colour: Colour)] = [:]
        for (x, y) in points { let colour = at(x, y); count[colour.r / 4 << 16 | colour.g / 4 << 8 | colour.b / 4, default: (0, colour)].many += 1 }
        return count.values.max { $0.many < $1.many }?.colour ?? (0, 0, 0)
    }

    private func grid(_ rect: CGRect, step: Int) -> [(Int, Int)] {
        let x = stride(from: Int(rect.minX * scale), to: Int(rect.maxX * scale), by: step), y = stride(from: Int(rect.minY * scale), to: Int(rect.maxY * scale), by: step)
        return y.flatMap { y in x.map { ($0, y) } }
    }

    /// The card a box is on: what is just at its sides.
    private func card(round place: CGRect) -> Colour {
        most(grid(CGRect(x: place.minX - 7, y: place.minY, width: 5, height: place.height), step: 2) + grid(CGRect(x: place.maxX + 2, y: place.minY, width: 5, height: place.height), step: 2))
    }

    /// A box with as much of its card round it as there is, up to so much: not the edge of the card, nor what lies beyond.
    func room(round place: CGRect, most margin: CGSize) -> CGRect {
        let card = card(round: place)
        var x = (Int(place.minX * scale), Int(place.maxX * scale)), y = (Int(place.minY * scale), Int(place.maxY * scale))
        func isCard(_ points: some Sequence<(Int, Int)>) -> Bool { points.allSatisfy { point in (0..<width).contains(point.0) && (0..<height).contains(point.1) && far(at(point.0, point.1), card) < 15 } }
        func down(_ at: Int) -> Bool { isCard(stride(from: y.0, through: y.1, by: 4).map { (at, $0) }) }
        func across(_ at: Int) -> Bool { isCard(stride(from: x.0, through: x.1, by: 4).map { ($0, at) }) }
        for _ in 0..<Int(margin.width * scale) where down(x.0 - 1) { x.0 -= 1 }
        for _ in 0..<Int(margin.width * scale) where down(x.1 + 1) { x.1 += 1 }
        for _ in 0..<Int(margin.height * scale) where across(y.0 - 1) { y.0 -= 1 }
        for _ in 0..<Int(margin.height * scale) where across(y.1 + 1) { y.1 += 1 }
        return CGRect(x: CGFloat(x.0) / scale, y: CGFloat(y.0) / scale, width: CGFloat(x.1 - x.0) / scale, height: CGFloat(y.1 - y.0) / scale)
    }

    /// `field` is what is typed in, and `place` the whole box with its name.
    func frame(of field: CGRect, in place: CGRect) -> SiteBoxLook.Frame {
        let card = card(round: place)
        let inside = most(grid(field.insetBy(dx: 1, dy: 1), step: 3))
        if far(inside, card) > 14 { return .filled(String(format: "#%02X%02X%02X", inside.r, inside.g, inside.b)) }
        // Its own line, under what is typed and within the box. One beyond it parts it from the next thing in a list.
        let across = Array(stride(from: Int((field.minX + 4) * scale), to: Int((field.maxX - 4) * scale), by: 5))
        guard across.count > 3 else { return .bare }
        for y in Int(field.maxY * scale)..<max(Int(field.maxY * scale), Int((place.maxY + 0.5) * scale)) {
            let colour = at(across[across.count / 2], y)
            if far(colour, card) > 14, across.filter({ far(at($0, y), colour) < 12 }).count > across.count * 9 / 10 { return .line }
        }
        return .bare
    }

    // MARK: - Under a button

    /// What a button stands on, and how far that goes. `words` are what it says, and `place` is all of it: it may be wider than its
    /// ground is, and no narrower.
    func button(_ words: CGRect?, in place: CGRect, isWhole: Bool = false) -> (ground: SiteFace.Ground, shape: SiteFace.Shape?, frame: CGRect) {
        // A card has a shadow, and what it lies on is seen past that.
        let card = isWhole ? most([place.minX - 13, place.maxX + 10].flatMap { grid(CGRect(x: $0, y: place.minY, width: 3, height: place.height), step: 2) }) : card(round: place), middle = words?.midY ?? place.midY, step = 1 / scale
        func colour(_ x: CGFloat, _ y: CGFloat) -> Colour { at(Int(x * scale), Int(y * scale)) }
        // Just before its words, or just inside a round one with a symbol.
        let from = words.map { $0.minX - 4 } ?? place.minX + 3
        let under = most(isWhole ? grid(CGRect(x: from, y: place.minY + 4, width: 2, height: max(4, place.height - 8)), step: 1) : grid(CGRect(x: from, y: middle - 4, width: 2, height: 8), step: 1))
        let isFilled = far(under, card) > 14 && place.insetBy(dx: -0.5, dy: -0.5).contains(CGPoint(x: from, y: middle))
        /// How far a colour is on the way from what is round it to what it is made of. A shadow goes another way.
        func along(_ seen: Colour, to ink: Colour) -> CGFloat {
            let (r, g, b) = (ink.r - card.r, ink.g - card.g, ink.b - card.b), whole = r * r + g * g + b * b
            return whole == 0 ? 0 : min(1, max(0, CGFloat((seen.r - card.r) * r + (seen.g - card.g) * g + (seen.b - card.b) * b) / CGFloat(whole)))
        }
        func isIt(_ seen: Colour) -> Bool { isFilled ? along(seen, to: under) >= 0.5 : far(seen, card) >= 12 }
        func edge(_ start: CGFloat, _ end: CGFloat, _ colour: (CGFloat) -> Colour) -> CGFloat? {
            let by = start < end ? step : -step
            return stride(from: start + by / 2, to: end, by: by).first { isIt(colour($0)) }.map { $0 - by / 2 }
        }
        // Its sides along the middle of its words, looked for from outside.
        let inner = words ?? place.insetBy(dx: place.width / 3, dy: place.height / 3)
        guard let left = edge(place.minX - 1, isFilled ? from : inner.minX - 1, { colour($0, middle) }), let right = edge(place.maxX + 1, isFilled ? inner.maxX : inner.maxX + 1, { colour($0, middle) }), right - left > 8 else { return (.bare, nil, place) }
        // Its top and its foot in many places: at a round end both are further in.
        let columns = (1..<24).map { left + (right - left) * CGFloat($0) / 24 }
        let tops = columns.compactMap { x in edge(place.minY - 1, isFilled ? middle : inner.minY - 1) { colour(x, $0) } }, feet = columns.compactMap { x in edge(place.maxY + 1, isFilled ? middle : inner.maxY + 1) { colour(x, $0) } }
        guard var top = tops.min(), var foot = feet.max(), foot - top > 8 else { return (.bare, nil, place) }
        var ink = under
        if !isFilled {
            // A line round it goes all the way, and is one line. A symbol before its words is no side of it.
            func strongest(_ all: [Colour]) -> Colour { all.max { far($0, card) < far($1, card) } ?? card }
            let over = strongest(columns.flatMap { x in (0..<4).map { colour(x, top + (CGFloat($0) + 0.5) * step) } }), below = strongest(columns.flatMap { x in (0..<4).map { colour(x, foot - (CGFloat($0) + 0.5) * step) } })
            let side = strongest((0..<4).map { colour(left + (CGFloat($0) + 0.5) * step, middle) }), isOne = far(over, card) * 2 / 5
            guard tops.count > 16, feet.count > 16, far(over, below) < isOne, far(over, side) < isOne else { return (.bare, nil, place) }
            ink = over
        }
        /// How much of a pixel it has, from none to all.
        func part(_ x: CGFloat, _ y: CGFloat) -> CGFloat { isFilled ? along(colour(x, y), to: ink) : min(1, CGFloat(far(colour(x, y), card)) / CGFloat(max(1, far(ink, card)))) }
        // Its edges lie between pixels as a rule.
        let centre = columns[columns.count / 2]
        top += (1 - part(centre, top + step / 2)) * step
        foot -= (1 - part(centre, foot - step / 2)) * step
        let frame = CGRect(x: left + (1 - part(left + step / 2, middle)) * step, y: top, width: right - left, height: foot - top)
        return (isFilled ? .filled(css(under)) : .lined(css(ink)), shape(of: frame, part), frame)
    }

    /// What a symbol that stands alone is drawn in: the colour there is most of that isn't what it stands on.
    func symbol(in place: CGRect) -> String? {
        let ground = most(grid(place.insetBy(dx: place.width / 5, dy: place.height / 5), step: 2)), ink = grid(place, step: 1).filter { far(at($0.0, $0.1), ground) > 60 }
        // A round ground has corners of its card round it: only the middle is asked.
        let inner = place.insetBy(dx: place.width / 5, dy: place.height / 5)
        let own = ink.filter { inner.contains(CGPoint(x: CGFloat($0.0) / scale, y: CGFloat($0.1) / scale)) }
        return own.count < 6 ? nil : css(most(own))
    }

    private func css(_ colour: Colour) -> String { String(format: "#%02X%02X%02X", colour.r, colour.g, colour.b) }

    /// How far in each line of its first corner begins, held to how far it does for each corner that iOS would draw.
    private func shape(of frame: CGRect, _ part: (CGFloat, CGFloat) -> CGFloat) -> SiteFace.Shape {
        let half = min(frame.width, frame.height) / 2, lines = max(1, Int(min(half, 30) * scale) - 1), step = 1 / scale
        let start = (frame.minY * scale).rounded(.up) / scale, side = (frame.minX * scale).rounded(.down) / scale
        let seen = (0..<lines).map { line -> (y: CGFloat, inset: CGFloat) in
            let y = start + (CGFloat(line) + 0.5) * step
            let first = stride(from: side, to: frame.minX + half, by: step).first { part($0 + step / 2, y) > 0.3 } ?? frame.minX + half
            return (y - frame.minY, max(0, first + (1 - part(first + step / 2, y)) * step - frame.minX))
        }
        var best = (corner: CGFloat(0), far: CGFloat.infinity)
        // One that is half a circle at each end, and the ones between that and square as iOS rounds them.
        for (corner, isCircle) in stride(from: CGFloat(0), through: half.rounded(.up), by: 1).map({ ($0, false) }) + [(half, true)] {
            let own = SiteCorner(min(corner, half), half: half, isCircle: isCircle), far = seen.reduce(0) { $0 + abs($1.inset - own.inset(at: $1.y)) }
            if far < best.far { best = (corner, far) }
        }
        return best.corner < 2 ? .square : best.corner >= half * 0.9 ? .full : .rounded(Int(best.corner))
    }
}

/// A corner as iOS rounds one: how far in from its side it is, so far down.
private struct SiteCorner {
    private let path: Path, half: CGFloat

    init(_ corner: CGFloat, half: CGFloat, isCircle: Bool) {
        self.half = half
        path = Path(roundedRect: CGRect(x: 0, y: 0, width: half * 6, height: half * 2), cornerRadius: corner, style: isCircle ? .circular : .continuous)
    }

    func inset(at y: CGFloat) -> CGFloat {
        if path.contains(CGPoint(x: 0.05, y: y)) { return 0 }
        // Between a point that is out and one that is in.
        var out = CGFloat(0), inside = half
        for _ in 0..<7 { let middle = (out + inside) / 2; if path.contains(CGPoint(x: middle, y: y)) { inside = middle } else { out = middle } }
        return inside
    }
}
