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

    init(theme: CmsJSON?) {
        let map = SiteThemeMap(theme: theme)
        // What lies behind most words comes first: those five colours make clean edges with all the others.
        let behind = [CmsPaletteRole.paper, .background, .surfaceMuted, .tint, .primary]
        let ids = (behind + CmsPaletteRole.allCases.filter { !behind.contains($0) }).map(\.rawValue)
            + CmsThemePart.allCases.map(SiteThemeMap.id(of:))
            + map.allItems.filter { $0.kind == .own || $0.kind == .fade }.map(\.id)
        self.ids = ids
        // A theme with more items than there are colours to tell apart shares some.
        let colours = ids.indices.map { CmsJSON.string(String(format: "#%06X", Self.flat[$0 % Self.flat.count])) }
        let of = Dictionary(zip(ids, colours), uniquingKeysWith: { first, _ in first })

        var made = theme?.objectValue ?? [:]
        let roles = CmsJSON.object(Dictionary(uniqueKeysWithValues: CmsPaletteRole.allCases.map { ($0.rawValue, of[$0.rawValue]!) }))
        made["primitives"] = .object([:])
        made["palette"] = roles
        made["darkPalette"] = roles
        made["semantic"] = .object(Dictionary(uniqueKeysWithValues: map.allItems.filter { $0.kind == .own }.map { ($0.id, of[$0.id]!) }))
        made["components"] = .object(Dictionary(uniqueKeysWithValues: CmsThemePart.allCases.map { ($0.rawValue, of[SiteThemeMap.id(of: $0)]!) }))
        let stops = SiteThemeMap.fade(theme, dark: false).indices.compactMap { ids.firstIndex(of: "gradient.\($0)") }
        if !stops.isEmpty {
            made["gradient"] = made["gradient"]?.setting(["stops"], to: .array(stops.map { colours[$0] }))?.setting(["darkStops"], to: nil)
        }
        // A site with no fade of its own has the CMS's, from the accent to the main colour.
        fade = stops.isEmpty ? [CmsPaletteRole.accent, .primary].compactMap { ids.firstIndex(of: $0.rawValue) } : stops
        self.theme = .object(made)
    }

    /// Every pair is at least 30 apart in some channel and none is near a grey. On each of the first five, the
    /// soft edge of any other colour, or of white or black, stays 8 from a third and never runs beside
    /// another's. All as a screen mixes them, in Display P3. Then the furthest from the rest first, so a small
    /// theme has the clearest ones. Worked out by a search and kept: `SiteThemeTests` holds them to it.
    static let flat: [UInt32] = [
        0x10F8F8, 0xF810F8, 0xF81010, 0x10F810, 0xF8F810, 0x0410AC, 0x285804, 0x7C28A0,
        0xF42894, 0x946410, 0xD0A0F4, 0x704CF4, 0xDC887C, 0x70F488, 0x340458, 0x94101C,
        0x10647C, 0x1CB888, 0x1010E8, 0xB84CE8, 0x40A010, 0xAC3464, 0xF46440, 0xF4B8A0,
        0x7C2870, 0xDC1064, 0x947CDC, 0x3410AC, 0xD0DC4C, 0x4C28F4, 0xDC70E8, 0x587C28,
        0x344088, 0x340488, 0xB87C04, 0x046434, 0xB8281C, 0x581064, 0x70581C, 0x88344C,
        0x70F4E8, 0xA01088, 0x7CDC64, 0xE86470, 0x102870, 0x581CA0, 0xB858C4, 0x046458,
        0xA0F458, 0x9458F4, 0xF464A0, 0xE85810, 0x34E858, 0x3404D0, 0xB85834, 0xB87CE8,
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
        private let along: [(from: Int, to: Int, part: Double, at: SIMD3<Double>)]

        init(_ key: SiteColourKey, space: Space) {
            count = min(key.ids.count, SiteColourKey.flat.count)
            let colours = SiteColourKey.flat.prefix(count).map(space.of) + [SIMD3(repeating: 255), SIMD3(repeating: 0)]
            inks = colours.flatMap { [$0.x, $0.y, $0.z] }
            along = zip(key.fade, key.fade.dropFirst()).filter { $0 < colours.count && $1 < colours.count }.flatMap { from, to in
                (1..<24).map { step in (from, to, Double(step) / 24, colours[from] + (colours[to] - colours[from]) * (Double(step) / 24)) }
            }
        }

        struct Found: Equatable {
            /// A place in the key's `ids`; `white` or `black` for those inks; `nobody` for anything else.
            var item: Int32 = Self.nobody
            var how = How.nothing
            /// How much of the pixel is the item's. The rest is what is behind it or, on a fade, `other`'s.
            var part: Float = 1
            var other: Int32 = Self.nobody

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
                if near >= 0 { return Found(item: Int32(near), how: .solid) }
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
                var nearest = 6.01, found = Found()
                for step in along {
                    let far = max(abs(step.at.x - r), abs(step.at.y - g), abs(step.at.z - b))
                    if far < nearest { nearest = far; found = Found(item: Int32(step.from), how: .fade, part: Float(1 - step.part), other: Int32(step.to)) }
                }
                return found
            }
        }
    }
}
