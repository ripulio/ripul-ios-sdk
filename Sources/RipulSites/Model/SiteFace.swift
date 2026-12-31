import CoreGraphics
import Foundation
import RipulCmsCore
import RipulCmsUI

/// How a piece comes out: what is under it and how far that goes, its words, or its symbol. How wide it is, and a symbol beside its
/// words, are not among that: a site has both as they suit the place.
///
/// It is read off a drawing (`SitePieceReader`). A site has several ways to make a button: a card's own, a row somebody drew with a
/// ground under it, words that can be pressed, a page's button, a form's Save. Set in five ways, they can all look alike.
struct SiteFace: Hashable, Sendable {
    enum Ground: Hashable, Sendable {
        /// On a colour, or in a line of one.
        case filled(String), lined(String)
        /// Nothing under it.
        case bare
    }
    enum Shape: Hashable, Sendable {
        case square, full
        /// By so many points.
        case rounded(Int)
    }

    var ground: Ground
    /// Of its ground. Nil with none.
    var shape: Shape?
    /// How tall its ground is, for one line of words. Nil with none, and for more lines.
    var height: Int?
    /// Nil for a symbol alone.
    var words: SiteLettered?
    /// The colour of a symbol that stands alone.
    var symbol: String?

    // MARK: - In words

    /// "Pale green": what a button stands on is often the colour of its words, thinned.
    static func ground(_ css: String) -> String {
        let word = SiteLettered.word(css)
        guard let colour = CmsRGBA(css: css) else { return word }
        let light = 0.2126 * colour.r + 0.7152 * colour.g + 0.0722 * colour.b, parts = [colour.r, colour.g, colour.b], range = (parts.max() ?? 0) - (parts.min() ?? 0)
        if ["white", "grey", "dark"].contains(word) {
            // Thinned as far as this it goes for a grey, and beside one it is seen to be none.
            guard light > 0.7, range >= 7.5 / 255 else { return word }
            let full = parts.map { min(1, max(0, 0.5 + ($0 - light) * 0.4 / range)) }
            return "pale " + SiteLettered.word(String(format: "#%02X%02X%02X", Int(full[0] * 255), Int(full[1] * 255), Int(full[2] * 255)))
        }
        return light > 0.8 ? "pale " + word : word
    }

    /// What is so of a piece that looks like this. `isPressed`: it is told by what is under it, or that there is nothing.
    func facts(isPressed: Bool) -> [SiteFact] {
        typealias Key = SiteFact.Key
        let isBare = ground == .bare
        let under: SiteFact? = switch ground {
        case .filled(let css): SiteFact(key: Key.under, label: "Under it", id: "filled " + css, shown: "\(Self.ground(css).capitalizedFirst), \(css)", said: Self.ground(css), having: "\(Self.ground(css)) under it", far: 3, isSeen: true)
        case .lined(let css): SiteFact(key: Key.under, label: "Under it", id: "lined " + css, shown: "\(SiteLettered.word(css).capitalizedFirst) line round it, \(css)", said: SiteLettered.word(css) + " outline", having: "a \(SiteLettered.word(css)) line round it", far: 3, isSeen: true)
        case .bare: isPressed ? SiteFact(key: Key.under, label: "Under it", id: "none", shown: "Nothing", said: words == nil ? "nothing under it" : "nothing under them", having: "nothing under it", far: 3, isSeen: true) : nil
        }
        let ink: SiteFact? = words.map { SiteFact(key: Key.ink, label: "Colour", id: $0.ink, shown: "\(SiteLettered.word($0.ink).capitalizedFirst), \($0.ink)", said: SiteLettered.word($0.ink) + " words", far: 2, isSeen: true) }
            ?? (symbol == nil ? nil : SiteFact(key: Key.ink, label: "Colour", id: "none", shown: "No words", said: "a symbol", having: "a symbol and no words", far: 4, isSeen: true))
        var out = (isBare ? [ink, under] : [under, ink]).compactMap(\.self)
        switch shape {
        case .full: out.append(.init(key: Key.corners, label: "Corners", id: "full", shown: "Round ends", said: "round ends", far: 2, isSeen: true))
        case .square: out.append(.init(key: Key.corners, label: "Corners", id: "square", shown: "Square", said: "square corners", far: 2, isSeen: true))
        case .rounded(let by): out.append(.init(key: Key.corners, label: "Corners", id: "\(by)", shown: "\(by)", said: "corners of \(by)", number: Double(by), larger: "rounder corners", smaller: "sharper corners", isSeen: true))
        case nil: break
        }
        if let height { out.append(.init(key: Key.height, label: "Height", id: "\(height)", shown: "\(height)", said: "\(height) high", number: Double(height), larger: "{by} taller", smaller: "{by} shorter", isSeen: true)) }
        if let words { out += words.facts() }
        if let symbol { out.append(.init(key: Key.symbol, label: "Symbol’s colour", id: symbol, shown: "\(SiteLettered.word(symbol).capitalizedFirst), \(symbol)", said: SiteLettered.word(symbol) + " symbol", far: 2, isSeen: true)) }
        return out
    }

    /// Its colours, for two that nothing with a word tells apart.
    private var colours: [String] {
        let under: String? = switch ground { case .filled(let css), .lined(let css): css; case .bare: nil }
        return [under, words?.ink].compactMap(\.self)
    }

    // MARK: - What only the drawing says

    /// Measured off a drawing, two that are set alike come out a hair apart: a corner by a point, a height by half of one, a colour
    /// by a shade. Each goes by the one that most of them have, and a corner by one that the site has (`known`) where that is as near.
    static func settled(_ looks: [SiteFace], known: Set<Int> = []) -> [SiteFace] {
        func usual<Value: Hashable>(_ all: [Value], near: (Value, Value) -> Bool) -> [Value: Value] {
            let count = Dictionary(grouping: all) { $0 }.mapValues(\.count)
            let order = count.keys.sorted { (count[$0] ?? 0, "\($0)") > (count[$1] ?? 0, "\($1)") }
            var kept: [Value] = [], out: [Value: Value] = [:]
            for value in order { if let same = kept.first(where: { near($0, value) }) { out[value] = same } else { kept.append(value); out[value] = value } }
            return out
        }
        func isNear(_ a: String, _ b: String) -> Bool {
            guard let a = CmsRGBA(css: a), let b = CmsRGBA(css: b) else { return a == b }
            return max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) < 3.5 / 255
        }
        let heights = usual(looks.compactMap(\.height)) { abs($0 - $1) <= 1 }
        let corners = usual(looks.compactMap { if case .rounded(let by)? = $0.shape { by } else { nil } }) { abs($0 - $1) <= 1 }
        let grounds = usual(looks.flatMap(\.colours), near: isNear)
        // A line of one point lies across pixels, and comes out thinner than its colour is.
        let inks = Set(looks.flatMap { look -> [String] in if case .lined = look.ground { [look.words?.ink].compactMap(\.self) } else { look.colours } })
        func whole(_ css: String) -> String? {
            guard let line = CmsRGBA(css: css), !["grey", "dark", "white"].contains(SiteLettered.word(css)) else { return nil }
            func far(_ other: String) -> Double { CmsRGBA(css: other).map { max(abs(line.r - $0.r), abs(line.g - $0.g), abs(line.b - $0.b)) } ?? 1 }
            return inks.filter { SiteColourFamily(css: $0) == SiteColourFamily(css: css) && far($0) < 48.0 / 255 }.min { (far($0), $0) < (far($1), $1) }.map { grounds[$0] ?? $0 }
        }
        return looks.map { look in
            var look = look
            look.height = look.height.map { heights[$0] ?? $0 }
            if case .rounded(let by)? = look.shape { let usual = corners[by] ?? by; look.shape = .rounded(known.filter { abs($0 - usual) <= 1 }.min { (abs($0 - usual), $0) < (abs($1 - usual), $1) } ?? usual) }
            switch look.ground {
            case .filled(let css): look.ground = .filled(grounds[css] ?? css)
            case .lined(let css): look.ground = .lined(whole(css) ?? grounds[css] ?? css)
            case .bare: break
            }
            look.words = look.words.map { SiteLettered(size: $0.size, weight: $0.weight, ink: grounds[$0.ink] ?? $0.ink) }
            return look
        }
    }
}
