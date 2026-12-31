import Foundation
import RipulCmsCore

/// A site's theme with every item in a flat colour of its own, so a pixel's colour says what drew it.
///
/// The theme editor puts this theme on a phone for an instant nobody sees and takes a picture
/// (`SiteThemeCamera`), which `SiteColourPicture` reads. No block has to say what colours it, so a block
/// added tomorrow is answered for too.
struct SiteColourKey: Sendable {
    /// The site's theme, with only its colours changed.
    let theme: CmsJSON
    /// The items, in the order a `Reader` counts them.
    let ids: [String]
    /// The ends of the fade, which runs through every colour between them.
    fileprivate let fade: [Int]
    /// The site says what its ends are.
    fileprivate let hasOwnFade: Bool

    /// - Parameter page: What is on the screen: its page and the page around it. A theme can have more names than there are
    ///   colours to tell apart, and a page uses few of them, so those come first.
    init(theme: CmsJSON?, page: [CmsJSON] = []) {
        let map = SiteThemeMap(theme: theme), own = map.allItems.filter { $0.kind == .own }.map(\.id)
        let named = Names(in: page + ["cardStyles", "listStyles"].compactMap { theme?.objectValue?[$0] }, mastheads: theme?.objectValue?["mastheads"], of: Set(own))
        // The ends of the fade: the site's own, or the CMS's, which runs from the accent to the main colour.
        let stops = map.allItems.filter { $0.kind == .fade }.map(\.id)
        let ends = stops.isEmpty ? [CmsPaletteRole.accent, .primary].map(\.rawValue) : stops
        // What lies behind most words comes first: those five colours make clean edges with all the others.
        let behind = [CmsPaletteRole.paper, .background].map(\.rawValue) + own.filter(named.behind.contains).prefix(2) + [CmsPaletteRole.surfaceMuted, .tint, .primary].map(\.rawValue)
        let roles13 = CmsPaletteRole.allCases.map(\.rawValue)
        // A form's parts before the tab bar's, which is found by where it is. What a form's own cards have, and the symbol on a badge, are
        // left out until the site says them: until then something else is drawn there, and that is what a pixel of it should say.
        let parts = CmsThemePart.allCases.filter { $0 != .tabBarSelected && (!$0.waitsToBeSaid || map.item(SiteThemeMap.id(of: $0))?.isSet == true) } + [.tabBarSelected]
        var seen = Set(ends)
        // Words on a header are partly see-through, over the fade: they have the first colours that are left.
        var ids = (behind + own.filter(named.onHeaders.contains) + roles13 + own.filter(named.all.contains) + parts.map(SiteThemeMap.id(of:)) + own)
            .filter { seen.insert($0).inserted }
        // Then the ends go where a fade between them stays furthest from every other colour, all the way along.
        for (end, place) in zip(ends, Self.fadeEnds) { ids.insert(end, at: min(place, ids.count)) }
        ids.insert(contentsOf: ends.dropFirst(Self.fadeEnds.count), at: min(Self.fadeEnds[1] + 1, ids.count))
        self.ids = ids
        // One there is no colour left for is a grey, which is nobody's: no answer is better than another's name.
        let colours = ids.indices.map { CmsJSON.string(String(format: "#%06X", $0 < Self.flat.count ? Self.flat[$0] : 0x808080)) }
        let of = Dictionary(zip(ids, colours), uniquingKeysWith: { first, _ in first })

        var made = theme?.objectValue ?? [:]
        let roles = CmsJSON.object(Dictionary(uniqueKeysWithValues: CmsPaletteRole.allCases.map { ($0.rawValue, of[$0.rawValue]!) }))
        made["primitives"] = .object([:])
        made["palette"] = roles
        made["darkPalette"] = roles
        // Each with the size and weight it has, its own or by what it follows, which it doesn't here: words of another size
        // stand somewhere else, and so does all that is under them.
        func flat(_ id: String) -> CmsJSON { map.lettering(of: id)?.whole.said(by: of[id]) ?? of[id]! }
        made["semantic"] = .object(Dictionary(uniqueKeysWithValues: map.allItems.filter { $0.kind == .own }.map { ($0.id, flat($0.id)) }))
        made["components"] = .object(Dictionary(uniqueKeysWithValues: parts.map { ($0.rawValue, flat(SiteThemeMap.id(of: $0))) }))
        fade = ends.compactMap { ids.firstIndex(of: $0) }
        hasOwnFade = !stops.isEmpty
        if !stops.isEmpty {
            made["gradient"] = made["gradient"]?.setting(["stops"], to: .array(fade.map { colours[$0] }))?.setting(["darkStops"], to: nil)
        }
        self.theme = .object(made)
    }

    /// The site's own names that something is written in.
    private struct Names {
        private(set) var all: Set<String> = []
        /// Those that fill what words stand on.
        private(set) var behind: Set<String> = []
        /// Those a header's words are written in.
        private(set) var onHeaders: Set<String> = []

        init(in things: [CmsJSON], mastheads: CmsJSON?, of own: Set<String>) {
            guard !own.isEmpty else { return }
            func walk(_ value: CmsJSON, _ key: String) {
                switch value {
                case .object(let o): for (key, value) in o { walk(value, key) }
                case .array(let list): for value in list { walk(value, key) }
                case .string(let words):
                    // `color.jobName`, alone or among other words; a wash of it counts as it.
                    for piece in words.components(separatedBy: "color.").dropFirst() {
                        let name = String(piece.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) })
                        guard own.contains(name) else { continue }
                        all.insert(name)
                        if key == "background" || key == "fill" { behind.insert(name) }
                    }
                default: break
                }
            }
            for thing in things { walk(thing, "") }
            let before = all
            all = []
            if let mastheads { walk(mastheads, "") }
            (onHeaders, all) = (all, all.union(before))
        }
    }

    /// Every pair is at least 30 apart in some channel and none is near a grey. On each of the first five, the
    /// soft edge of any other colour, or of white or black, stays 8 from a third and never runs beside
    /// another's. All as a screen mixes them, in Display P3. Then the furthest from the rest first, so a small
    /// theme has the clearest ones. Worked out by a search and kept: `SiteThemeTests` holds them to it.
    static let fadeEnds = [1, 8]
    static let flat: [UInt32] = [
        0x10F8F8, 0xF810F8, 0xF81010, 0x10F810, 0xF8F810, 0x0410AC, 0x285804, 0x7C28A0,
        0xF42894, 0x946410, 0xD0A0F4, 0x704CF4, 0xDC887C, 0x70F488, 0x340458, 0x94101C,
        0x10647C, 0x1CB888, 0x1010E8, 0xB84CE8, 0x40A010, 0xAC3464, 0xF46440, 0xF4B8A0,
        0x7C2870, 0xDC1064, 0x947CDC, 0x3410AC, 0x04104C, 0x4C28F4, 0xDC70E8, 0x587C28,
        0x344088, 0x340488, 0xB87C04, 0x046434, 0xB8281C, 0x581064, 0x70581C, 0x88344C,
        0x70F4E8, 0xA01088, 0x7CDC64, 0xE86470, 0x102870, 0x581CA0, 0xB858C4, 0x046458,
        0xA0F458, 0x9458F4, 0xF464A0, 0xE85810, 0x0434C4, 0x3404D0, 0xB85834, 0xB87CE8,
        0xDC884C, 0x945840, 0xC470A0, 0x58C464, 0xDC3440,
    ]
}

extension SiteColourKey {
    /// The colours a picture's pixels are in, which is how the screen mixes them: the soft edge between two
    /// colours is on the straight line between them only there.
    enum Space: Sendable {
        case sRGB, p3

        /// Red, green and blue from 0 to 255.
        func of(_ rgb: UInt32) -> SIMD3<Double> {
            let sRGB = SIMD3(Double(rgb >> 16 & 255), Double(rgb >> 8 & 255), Double(rgb & 255))
            guard self == .p3 else { return sRGB }
            func linear(_ v: Double) -> Double { v <= 10.31475 ? v / 255 / 12.92 : pow((v / 255 + 0.055) / 1.055, 2.4) }
            func gamma(_ v: Double) -> Double { 255 * (v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055) }
            let r = linear(sRGB.x), g = linear(sRGB.y), b = linear(sRGB.z)
            return SIMD3(gamma(0.8224621 * r + 0.177538 * g), gamma(0.0331941 * r + 0.9668058 * g), gamma(0.0170827 * r + 0.0723974 * g + 0.9105199 * b))
        }
    }

    /// Says what drew a pixel, for a picture's worth of them.
    ///
    /// The edge of a letter is partly the letter's colour and partly what is behind it, and a thin letter is
    /// all edge. A wash is the same thing over a whole area. So the item is the one whose colour lies on the
    /// line from what is behind through the pixel. White and black are on such lines too, for words on a fill
    /// and for shadows, and are nobody's.
    final class Reader {
        /// Red, green and blue of each item's colour, then of white and black.
        private let inks: [Double]
        private let count: Int
        /// The site's own ends of it, which colour nothing else.
        private let stops: [Int32]
        /// The fade, end to end: where each stretch starts, what it goes to, and the way there.
        private let fades: [(from: (item: Int32, ink: SIMD3<Double>), to: Int32, line: SIMD3<Double>, long: Double)]

        init(_ key: SiteColourKey, space: Space) {
            count = min(key.ids.count, SiteColourKey.flat.count)
            let colours = SiteColourKey.flat.prefix(count).map(space.of) + [SIMD3(repeating: 255), SIMD3(repeating: 0)]
            inks = colours.flatMap { [$0.x, $0.y, $0.z] }
            stops = key.hasOwnFade ? key.fade.map(Int32.init) : []
            fades = zip(key.fade, key.fade.dropFirst()).filter { $0 < colours.count && $1 < colours.count }.map { from, to in
                let line = colours[to] - colours[from]
                return ((Int32(from), colours[from]), Int32(to), line, (line * line).sum())
            }
        }

        struct Found: Equatable {
            /// A place in the key's `ids`; `white` or `black` for those inks; `nobody` for anything else.
            var item: Int32 = Self.nobody
            var how = How.nothing
            /// How much of the pixel is the item's. The rest is what is behind it or, on a fade, `other`'s.
            var part: Float = 1
            var other: Int32 = Self.nobody
            /// Right on the fade, so it can be what is behind the letters beside it.
            var isGround = false

            /// Its own colour, the edge of it, a wash of it, somewhere along the fade, or no different from what is behind.
            enum How: Int32 { case nothing, solid, edge, wash, fade, behind }
            static let nobody: Int32 = -1, white: Int32 = -2, black: Int32 = -3
            /// The item a person would say it is.
            var most: Int32 { how == .fade && part < 0.5 ? other : item }
        }

        /// What a pixel leans towards when it is nearly all what is behind it: a shadow, which a site may cast in
        /// one of its own colours, or the faintest edge of a letter. The lines to two inks are close together
        /// so near where they start, so this can name the wrong one, but not by enough to see. Nil when it is
        /// on no such line.
        func faint(_ pixel: UInt32, over behind: UInt32) -> (item: Int32, part: Double)? {
            let from = SIMD3(Double(behind & 255), Double(behind >> 8 & 255), Double(behind >> 16 & 255))
            let by = SIMD3(Double(pixel & 255), Double(pixel >> 8 & 255), Double(pixel >> 16 & 255)) - from
            var best = 3.0, found: (item: Int32, part: Double)?
            for at in 0..<(count + 2) {
                let to = SIMD3(inks[at * 3], inks[at * 3 + 1], inks[at * 3 + 2]) - from, long = (to * to).sum()
                guard long >= 900 else { continue }
                let part = (by * to).sum() / long
                guard part > 0.004, part < 0.4 else { continue }
                let off = by - to * part, far = max(abs(off.x), abs(off.y), abs(off.z))
                if far < best { best = far; found = (at < count ? Int32(at) : at == count ? Found.white : Found.black, part) }
            }
            return found
        }

        /// - Parameters:
        ///   - pixel: Red in the lowest byte, then green, then blue.
        ///   - behind: The last flat colour before it, if there was one.
        ///   - isWide: It is itself part of something flat.
        func read(_ pixel: UInt32, over behind: UInt32?, isWide: Bool) -> Found {
            let r = Double(pixel & 255), g = Double(pixel >> 8 & 255), b = Double(pixel >> 16 & 255)
            return inks.withUnsafeBufferPointer { buffer -> Found in
                let ink = buffer.baseAddress!
                var near = -1, gap = 7.5, at = 0
                while at < count {
                    let far = max(abs(ink[at &* 3] - r), abs(ink[at &* 3 &+ 1] - g), abs(ink[at &* 3 &+ 2] - b))
                    if far < gap { near = at; gap = far }
                    at = at &+ 1
                }
                if near >= 0 { return Found(item: Int32(near), how: .solid, isGround: stops.contains(Int32(near))) }
                if let found = fade(r, g, b, within: Self.onFade) { return found }
                if let behind {
                    let br = Double(behind & 255), bg = Double(behind >> 8 & 255), bb = Double(behind >> 16 & 255)
                    let pr = r - br, pg = g - bg, pb = b - bb
                    if max(abs(pr), abs(pg), abs(pb)) < 5 { return Found(how: .behind, part: 0) }
                    var best = 99.0, next = 99.0, bestPart = 0.0, item = -1
                    at = 0
                    while at < count &+ 2 {
                        let kr = ink[at &* 3] - br, kg = ink[at &* 3 &+ 1] - bg, kb = ink[at &* 3 &+ 2] - bb
                        let long = kr * kr + kg * kg + kb * kb
                        let part = long < 900 ? 0 : (pr * kr + pg * kg + pb * kb) / long
                        if part > 0.04, part < 1.05 {
                            let far = max(abs(pr - kr * part), abs(pg - kg * part), abs(pb - kb * part))
                            if far < best { next = best; best = far; bestPart = part; item = at } else if far < next { next = far }
                        }
                        at = at &+ 1
                    }
                    // Two as likely as each other are neither.
                    if item >= 0 {
                        let ink = item < count ? Int32(item) : item == count ? Found.white : Found.black, part = Float(min(bestPart, 1))
                        if bestPart >= 0.34, best <= 6, next - best >= 1.8 { return Found(item: ink, how: .edge, part: part) }
                        if isWide, best <= 1.7, next - best >= 0.6 { return Found(item: ink, how: .wash, part: part) }
                    }
                }
                return fade(r, g, b, within: 6.01) ?? Found()
            }
        }

        /// This near its line, a pixel is the fade and nothing else.
        private static let onFade = 2.5

        /// Where on the fade a colour is, if it is.
        private func fade(_ r: Double, _ g: Double, _ b: Double, within: Double) -> Found? {
            var nearest = within, found: Found?
            for (from, to, line, long) in fades {
                let pixel = SIMD3(r, g, b) - from.ink, part = min(max((pixel * line).sum() / long, 0), 1), off = pixel - line * part
                let far = max(abs(off.x), abs(off.y), abs(off.z))
                if far < nearest { nearest = far; found = Found(item: from.item, how: .fade, part: Float(1 - part), other: to, isGround: far < Self.onFade) }
            }
            return found
        }
    }
}
