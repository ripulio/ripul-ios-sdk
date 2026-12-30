import CoreGraphics
import Foundation

/// A phone's screen with some items taken out of it, so that another colour can be put in their place as
/// fast as a screen can show it.
///
/// Drawing a page again for each step of a slider takes a page's worth of time. But which pixels an item
/// drew, and how much of each is its colour, is known already (`SiteColourKey.Reader`). So each pixel is
/// split once into the items' share and the rest: laid over any colour, the rest makes the pixel it would
/// have been in that colour, soft edges, washes and all.
struct SiteColourTint: Sendable {
    let width: Int, height: Int, space: SiteColourKey.Space
    /// Red, green, blue and share of what isn't the items', already multiplied by its share.
    let rest: [UInt8]
    /// 255 where the items have any part, else 0.
    let shape: [UInt8]

    /// - Parameters:
    ///   - pixels: The screen in the key's flat colours, as `SiteColourPicture` reads it.
    ///   - items: The ones that are to have another colour.
    ///   - colours: The colour each other item has now, as `0x6F2D80`.
    ///   - glass: Bars of glass over the page, in pixels. What shows through one isn't drawn in the items' colours.
    ///   - standing: What stands on a bar, such as a round button, and is drawn in them.
    init(pixels: [UInt8], width: Int, height: Int, key: SiteColourKey, space: SiteColourKey.Space, items: Set<String>, colours: [String: UInt32], glass: [CGRect] = [], standing: [CGRect] = []) {
        self.width = width; self.height = height; self.space = space
        var rest = [UInt8](repeating: 0, count: width * height * 4), shape = [UInt8](repeating: 0, count: width * height)
        let reader = SiteColourKey.Reader(key, space: space)
        let changes = key.ids.map(items.contains), real = key.ids.map { id in space.of(colours[id] ?? 0x808080) }

        /// A pixel without the items: what is left of its colour, and what share of it that is.
        typealias Split = (rest: SIMD3<Double>, share: Double)
        /// Whether the last pixel split was a wash of a changing colour on something that stays. That is an area,
        /// so a single row of one is a shadow that looks like it.
        var wasWash = false, wasGround = false
        func colour(_ flat: UInt32) -> SIMD3<Double> { SIMD3(Double(flat & 255), Double(flat >> 8 & 255), Double(flat >> 16 & 255)) }
        func ink(_ item: Int32) -> Split {
            switch item {
            case SiteColourKey.Reader.Found.white: return (SIMD3(repeating: 255), 1)
            case SiteColourKey.Reader.Found.black: return (.zero, 1)
            default: return changes[Int(item)] ? (.zero, 0) : (real[Int(item)], 1)
            }
        }
        // Each flat area as it comes to, for what lies on it: a badge is partly its own colour already.
        var grounds: [UInt32: Split] = [:]
        func split(_ pixel: UInt32, over behind: UInt32?, isWide: Bool) -> Split {
            let found = reader.read(pixel, over: behind, isWide: isWide)
            func mixed(_ one: Split, _ part: Double, over other: Split) -> Split {
                (one.rest * part + other.rest * (1 - part), one.share * part + other.share * (1 - part))
            }
            /// Something the theme doesn't draw is as it is.
            let ground: Split = behind.map { grounds[$0] ?? (colour($0), 1) } ?? (colour(pixel), 1)
            wasWash = found.how == .wash && ground.share > 0.997
            wasGround = found.isGround
            switch found.how {
            case .nothing:
                // A shadow or a faint edge, on something that changes.
                guard let behind, ground.share < 0.997, let faint = reader.faint(pixel, over: behind) else { return (colour(pixel), 1) }
                return mixed(ink(faint.item), faint.part, over: ground)
            case .solid: return ink(found.item)
            case .behind: return ground
            case .fade: return mixed(ink(found.item), Double(found.part), over: ink(found.other))
            case .edge, .wash: return mixed(ink(found.item), Double(found.part), over: ground)
            }
        }
        func bytes(_ split: Split) -> UInt32 {
            func byte(_ v: Double) -> UInt32 { UInt32(min(max(v.rounded(), 0), 255)) }
            return byte(split.rest.x) | byte(split.rest.y) << 8 | byte(split.rest.z) << 16 | byte(split.share * 255) << 24
        }

        let slots = 1 << 15, wide = 4
        let known = UnsafeMutablePointer<(name: UInt64, split: UInt32, isPart: Bool, isWash: Bool, isGround: Bool)>.allocate(capacity: slots)
        known.initialize(repeating: (.max, 0, false, false, false), count: slots)
        defer { known.deallocate() }
        let bars = glass.map { (top: Int($0.minY), bottom: Int($0.maxY), left: Int($0.minX), right: Int($0.maxX)) }
        pixels.withUnsafeBytes { raw in
            guard raw.count >= width * height * 4, let words = raw.bindMemory(to: UInt32.self).baseAddress else { return }
            rest.withUnsafeMutableBytes { restBytes in
                shape.withUnsafeMutableBufferPointer { shapeBytes in
                    let out = restBytes.bindMemory(to: UInt32.self).baseAddress!, on = shapeBytes.baseAddress!
                    var edges = SiteColourEdges(wide: wide)
                    for y in 0..<height {
                        let start = y * width, row = words + start
                        let (first, tail, last) = edges.behind(row, width)
                        var x = 0, behind = first
                        while x < width {
                            if x == tail { behind = last }
                            let word = row[x]
                            var end = x &+ 1
                            while end < width, row[end] == word { end = end &+ 1 }
                            let pixel = UInt32(littleEndian: word) & 0xFF_FFFF, isWide = end &- x >= wide
                            let name = UInt64(pixel) << 26 | UInt64(behind & 0x1FF_FFFF) << 1 | (isWide ? 1 : 0)
                            let slot = known + Int((name &* 0x9E37_79B9_7F4A_7C15) >> 49)
                            if slot.pointee.name != name {
                                let made = split(pixel, over: behind == .max ? nil : behind, isWide: isWide)
                                slot.pointee = (name, bytes(made).littleEndian, made.share < 0.997, wasWash, wasGround)
                                if isWide || wasGround, grounds[pixel] == nil { grounds[pixel] = made }
                            }
                            let isAlone = slot.pointee.isWash && !(y > 0 && row[x &- width] == word) && !(y &+ 1 < height && row[x &+ width] == word)
                            if slot.pointee.isPart, !isAlone {
                                let value = slot.pointee.split
                                var at = x
                                while at < end { out[start &+ at] = value; on[start &+ at] = 255; at = at &+ 1 }
                            }
                            if isWide || slot.pointee.isGround { behind = pixel }
                            x = end
                        }
                        for bar in bars where y >= bar.top && y < bar.bottom {
                            var at = max(0, bar.left)
                            let kept = standing.filter { Int($0.minY) <= y && y < Int($0.maxY) }.map { (left: Int($0.minX), right: Int($0.maxX)) }
                            while at < min(width, bar.right) {
                                if let on = kept.first(where: { at >= $0.left && at < $0.right }) { at = on.right; continue }
                                if out[start &+ at] != 0 || on[start &+ at] != 0 { out[start &+ at] = 0; on[start &+ at] = 0 }
                                at = at &+ 1
                            }
                        }
                    }
                }
            }
        }
        self.rest = rest
        self.shape = shape
    }
}

/// What is behind the two ends of a row when they have no flat colour of their own, as beside a card in its
/// own shadow: the flat colour that edge of the picture had in the row above. It goes with the first jump:
/// what is below that is something else.
struct SiteColourEdges {
    let wide: Int
    private var left = Edge(), right = Edge()

    init(wide: Int) { self.wide = wide }

    private struct Edge {
        var flat = UInt32.max
        var last: UInt32?

        mutating func behind(_ pixel: UInt32, flat now: UInt32?) -> UInt32 {
            defer { last = pixel }
            if let now { flat = now; return now }
            guard flat != .max, let last else { return flat }
            let step = [0, 8, 16].map { abs(Int(pixel >> $0 & 255) - Int(last >> $0 & 255)) }.max() ?? 0
            if step > 24 { flat = .max }
            return flat
        }
    }

    /// What is behind a row's first pixels; where its last flat colour ends; and what is behind the rest from there.
    mutating func behind(_ row: UnsafePointer<UInt32>, _ width: Int) -> (first: UInt32, tail: Int, last: UInt32) {
        func pixel(_ at: Int) -> UInt32 { UInt32(littleEndian: row[at]) & 0xFF_FFFF }
        var run = 1
        while run < min(wide, width), row[run] == row[0] { run += 1 }
        let first = left.behind(pixel(0), flat: run >= wide ? pixel(0) : nil)
        var end = width - 1
        while end >= 0 {
            var from = end
            while from > 0, end - from + 1 < wide, row[from - 1] == row[end] { from -= 1 }
            if end - from + 1 >= wide { break }
            end = from - 1
        }
        let last = right.behind(pixel(width - 1), flat: end == width - 1 ? pixel(end) : nil)
        // A row with nothing flat in it is read from the left throughout.
        return (first, end < 0 || last == .max ? width : end + 1, last)
    }
}
