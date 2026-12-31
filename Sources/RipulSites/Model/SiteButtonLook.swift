import CoreGraphics
import Foundation
import RipulCmsCore
import RipulCmsUI

/// What a button looks like: what tells two of them apart at a glance. How wide it is, and a symbol beside its words, are not
/// among that: a site has both as they suit the place.
///
/// They are looked at as they come out (`SiteButtonReader`). A site has several ways to make one: a card's own, a row somebody drew
/// with a ground under it, words that can be pressed, a page's button, a form's Save. Set in five ways, they can all look alike.
struct SiteButtonLook: SiteLooking {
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

    var said: [String] {
        let ink = words.map { SiteLettered.word($0.ink) + " words" } ?? "a symbol"
        let first = switch ground {
        case .filled(let css): [Self.ground(css), ink]
        case .lined(let css): [SiteLettered.word(css) + " outline", ink]
        case .bare: words == nil ? [ink, "nothing under it"] : [ink, "nothing under them"]
        }
        let corners = switch shape { case .full: "round ends"; case .square: "square corners"; case .rounded(let by): "corners of \(by)"; case nil: "" }
        return first + [corners, height.map { "\($0) high" } ?? "", words.map { "size \($0.sizeWords)" } ?? "", words.map { SiteLettered.weight($0.weight) } ?? ""]
    }

    static let usual: Set<String> = [""]

    var colours: [String] {
        let under: String? = switch ground { case .filled(let css), .lined(let css): css; case .bare: nil }
        return [under, words?.ink].compactMap(\.self)
    }

    func unlike(_ other: SiteButtonLook) -> (words: [String], distance: Int) {
        var said: [String] = [], distance = 0
        func add(_ words: String, _ far: Int) { said.append(words); distance += far }
        if ground != other.ground {
            switch (ground, other.ground) {
            case (.filled(let css), .filled(let theirs)): add(Self.ground(css) == Self.ground(theirs) ? "another \(Self.ground(css))" : "\(Self.ground(css)) under it", Self.ground(css) == Self.ground(theirs) ? 1 : 3)
            case (.filled(let css), _): add("\(Self.ground(css)) under it", 3)
            case (.lined(let css), _): add("a \(SiteLettered.word(css)) line round it", 3)
            case (.bare, _): add("nothing under it", 3)
            }
        }
        if let shape, let theirs = other.shape, shape != theirs {
            switch (shape, theirs) {
            case (.full, _): add("round ends", 2)
            case (.square, _): add("square corners", 2)
            case (.rounded(let by), .rounded(let than)): add(by > than ? "rounder corners" : "sharper corners", 1)
            case (.rounded, _): add("corners less round", 2)
            }
        }
        if let height, let theirs = other.height, height != theirs { add("\(abs(height - theirs)) \(abs(height - theirs) == 1 ? "point" : "points") \(height > theirs ? "taller" : "shorter")", 1) }
        switch (words, other.words) {
        case (let mine?, let theirs?):
            if mine.ink != theirs.ink { add(SiteLettered.word(mine.ink) == SiteLettered.word(theirs.ink) ? "words in another \(SiteLettered.word(mine.ink))" : "\(SiteLettered.word(mine.ink)) words", 2) }
            if mine.size != theirs.size { add(mine.size < theirs.size ? "smaller words" : "larger words", 1) }
            if mine.weight != theirs.weight { add(mine.weight < theirs.weight ? "lighter words" : "heavier words", 1) }
        case (nil, _?): add("a symbol and no words", 4)
        case (_?, nil): add("words", 4)
        case (nil, nil): break
        }
        return (said, distance)
    }

    // MARK: - What only the drawing says

    /// Measured off a drawing, two that are set alike come out a hair apart: a corner by a point, a height by half of one, a colour
    /// by a shade. Each goes by the one that most of them have, and a corner by one that the site has (`known`) where that is as near.
    static func settled(_ looks: [SiteButtonLook], known: Set<Int> = []) -> [SiteButtonLook] {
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
