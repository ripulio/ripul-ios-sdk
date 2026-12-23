import Foundation

/// The theme as a list to look through: colours of a kind together, and under each what follows it.
struct SiteThemeShelf: Identifiable, Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        enum What: Equatable, Sendable { case colour(SiteThemeMap.Colour), item(SiteThemeMap.Item) }
        let what: What
        /// How many links it is from the colour, which is 0 itself.
        let depth: Int
        /// The colour it has: `#4C2258`. Nil when its link is broken.
        let css: String?

        var id: String {
            switch what {
            case .colour(let colour): return "colour." + colour.id
            case .item(let item): return "item." + item.id
            }
        }
    }

    let title: String
    let rows: [Row]
    var id: String { title }

    /// Every colour and everything that has one. With `words`, those whose names have all of them, under the
    /// colours they follow.
    static func shelves(of map: SiteThemeMap, finding words: String = "") -> [SiteThemeShelf] {
        let asked = words.lowercased().split(separator: " ")
        func has(_ texts: String?...) -> Bool {
            let text = texts.compactMap { $0?.lowercased() }.joined(separator: " ")
            return asked.allSatisfy { text.contains($0) }
        }
        func rows(_ branch: SiteThemeMap.Branch, _ depth: Int, _ css: String?, whole: Bool) -> [Row] {
            let item = branch.item, isAsked = whole || has(item.title, item.key, item.about)
            let under = branch.followers.flatMap { rows($0, depth + 1, css, whole: isAsked) }
            return isAsked || !under.isEmpty ? [Row(what: .item(item), depth: depth, css: css)] + under : []
        }
        var out = SiteColourFamily.sorted(map.colours).map { family, colours in
            SiteThemeShelf(title: family.rawValue, rows: colours.flatMap { colour -> [Row] in
                let isAsked = has(colour.name, colour.css)
                let under = colour.followers.flatMap { rows($0, 1, colour.css, whole: isAsked) }
                return isAsked || !under.isEmpty ? [Row(what: .colour(colour), depth: 0, css: colour.css)] + under : []
            })
        }
        out.append(SiteThemeShelf(title: "The usual colours", rows: map.unset.flatMap { rows($0, 0, map.css(of: $0.id), whole: false) }))
        out.append(SiteThemeShelf(title: "Links that lead nowhere", rows: map.broken.filter { has($0.title, $0.key, $0.about) }.map { Row(what: .item($0), depth: 0, css: nil) }))
        return out.filter { !$0.rows.isEmpty }
    }
}
