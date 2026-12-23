import Foundation
import RipulAgent

/// A colour as people see it: how light it is, how strong, and which hue (OKLCH).
///
/// An equal step in any of the three looks like an equal step, which the theme editor's sliders and
/// versions need, and red, green and blue don't give.
struct SiteColour: Hashable, Sendable {
    /// 0 is black, 1 is white.
    var lightness: Double
    /// 0 is a grey. The strongest a screen shows is about 0.32.
    var strength: Double
    /// Degrees round the wheel, 0..<360.
    var hue: Double

    init(lightness: Double, strength: Double, hue: Double) {
        self.lightness = lightness; self.strength = strength; self.hue = hue
    }

    init(_ rgba: CmsRGBA) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(rgba.r), g = linear(rgba.g), b = linear(rgba.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let x = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
        let y = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
        lightness = 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s
        strength = hypot(x, y)
        hue = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The nearest colour a screen can show. One too strong for it is weakened, never moved to another hue.
    var rgba: CmsRGBA {
        var strength = max(0, strength)
        if !Self.fits(channels(strength)) {
            var low = 0.0, high = strength
            for _ in 0..<16 {
                let middle = (low + high) / 2
                if Self.fits(channels(middle)) { low = middle } else { high = middle }
            }
            strength = low
        }
        func gamma(_ v: Double) -> Double {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        let c = channels(strength)
        return CmsRGBA(r: gamma(c.r), g: gamma(c.g), b: gamma(c.b))
    }

    private static func fits(_ c: (r: Double, g: Double, b: Double)) -> Bool {
        [c.r, c.g, c.b].allSatisfy { $0 > -0.0005 && $0 < 1.0005 }
    }

    /// Red, green and blue as light, before a screen's gamma. Outside 0...1 is outside what it can show.
    private func channels(_ strength: Double) -> (r: Double, g: Double, b: Double) {
        let x = strength * cos(hue * .pi / 180), y = strength * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * x + 0.2158037573 * y, 3)
        let m = pow(lightness - 0.1055613458 * x - 0.0638541728 * y, 3)
        let s = pow(lightness - 0.0894841775 * x - 1.291485548 * y, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s)
    }

    /// How different two colours look. About 2 is the least people notice; under 5, two colours were
    /// most likely meant to be one (the web's `colour-fixed` rule says the same).
    func apart(from other: SiteColour) -> Double {
        let a = hue * .pi / 180, b = other.hue * .pi / 180
        let x = strength * cos(a) - other.strength * cos(b), y = strength * sin(a) - other.strength * sin(b)
        return 100 * (pow(lightness - other.lightness, 2) + x * x + y * y).squareRoot()
    }
}

extension CmsRGBA {
    /// `#4C2258`, with the alpha after it when it isn't solid: how a theme writes a colour.
    var css: String {
        func byte(_ v: Double) -> String { String(format: "%02X", Int((min(max(v, 0), 1) * 255).rounded())) }
        return "#" + byte(r) + byte(g) + byte(b) + (a < 0.9995 ? byte(a) : "")
    }

    private var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// This colour as it looks over another, which matters only when it isn't solid.
    func over(_ behind: CmsRGBA) -> CmsRGBA {
        CmsRGBA(r: r * a + behind.r * (1 - a), g: g * a + behind.g * (1 - a), b: b * a + behind.b * (1 - a))
    }

    /// How well words in this colour read on another, from 1 (not at all) to 21. Small words want 4.5, large ones 3.
    func contrast(on behind: CmsRGBA) -> Double {
        let x = over(behind).luminance, y = behind.luminance
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// The nearest shade of this colour that small words read in, on another. Itself when it does already.
    func readable(on behind: CmsRGBA) -> CmsRGBA? {
        if contrast(on: behind) >= 4.5 { return self }
        var shade = SiteColour(self)
        let step = behind.luminance > 0.18 ? -0.01 : 0.01
        while (0...1).contains(shade.lightness + step) {
            shade.lightness += step
            // As the theme will write it, so rounding can't take it back under.
            if let written = CmsRGBA(css: shade.rgba.css), written.contrast(on: behind) >= 4.5 { return written }
        }
        return nil
    }
}

/// Another version of a colour, to look at beside it on the same screen.
struct SiteColourVersion: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case now, deeper, softer
        /// The nearest colour the theme has already.
        case like(String)
    }
    let kind: Kind
    let css: String
    var id: String { title }

    var title: String {
        switch kind {
        case .now: return "As it is"
        case .deeper: return "Deeper"
        case .softer: return "Softer"
        case .like(let name): return "Like \(name)"
        }
    }

    /// What a new colour made from it is called after the old one: `lilacDeep`.
    var word: String {
        switch kind {
        case .deeper: return "Deep"
        case .softer: return "Soft"
        case .now, .like: return ""
        }
    }

    /// A colour as it is, deeper, softer, and as the nearest one the theme has. A colour with no room
    /// to go deeper or softer has fewer.
    static func versions(of css: String, among colours: [String: String]) -> [SiteColourVersion] {
        guard let rgba = CmsRGBA(css: css) else { return [] }
        let now = SiteColour(rgba)
        var out = [SiteColourVersion(kind: .now, css: rgba.css)]
        func add(_ kind: Kind, _ colour: SiteColour) {
            let made = colour.rgba.css
            if !out.contains(where: { $0.css == made }), colour.apart(from: now) > 2 { out.append(.init(kind: kind, css: made)) }
        }
        add(.deeper, SiteColour(lightness: max(now.lightness - 0.13, 0.12), strength: now.strength, hue: now.hue))
        add(.softer, SiteColour(lightness: min(now.lightness + 0.09, 0.96), strength: now.strength * 0.62, hue: now.hue))
        let near = colours
            .compactMap { name, value in CmsRGBA(css: value).map { (name: name, css: $0.css, far: SiteColour($0).apart(from: now)) } }
            .filter { $0.far > 4 }
            .min { ($0.far, $0.name) < ($1.far, $1.name) }
        if let near, !out.contains(where: { $0.css == near.css }) { out.append(.init(kind: .like(near.name), css: near.css)) }
        return out
    }
}
