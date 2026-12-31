import Foundation
import RipulCmsCore
import RipulCmsUI

/// All of a site's things of one kind on one sheet, away from the pages they are on, for somebody who wants them alike.
///
/// Peter, 31 December 2026: "questions about finding all types of a certain kind of thing to check consistency … outside of the
/// constructs of the site, so I don't have to drill into every page to get to it". And later that day, of the text boxes, which were
/// an example: "why are we over indexing in text boxes ?"
enum SiteKind: String, CaseIterable, Sendable {
    case buttons, boxes

    /// "Buttons".
    var title: String { switch self { case .buttons: "Buttons"; case .boxes: "Text Boxes" } }
    /// "3 buttons".
    func count(_ count: Int) -> String {
        let (one, many) = switch self { case .buttons: ("button", "buttons"); case .boxes: ("box", "boxes") }
        return "\(count) \(count == 1 ? one : many)"
    }
    /// It can be drawn empty as well as with something in it.
    var canBeEmpty: Bool { self == .boxes }
}

/// One of them.
struct SiteThing: Identifiable, Equatable, Sendable {
    /// The block it is in, or the form.
    let home: SiteBlockRef
    /// Its settings, from there down. Nothing for the block itself.
    let path: [SiteKey]
    /// What it says, or is called.
    let title: String
    /// Where its own words are, for one that has some.
    var words: [SiteKey]?
    let look: SiteLook

    /// What it is on: a form by its slug, or a page by its id.
    var source: String { home.form ?? home.pageId }
    var id: String { (home.form ?? home.blockId) + "/" + SiteForm.written(path) }
}

// MARK: - How it looks

/// What tells two things of one kind apart at a glance.
protocol SiteLooking: Hashable, Sendable {
    /// In words, what tells most first. The first two are its name, and the rest are said where another has the same.
    var said: [String] { get }
    /// What goes without saying: only the other way of it is said.
    static var usual: Set<String> { get }
    /// Its colours, for two that nothing with a word tells apart.
    var colours: [String] { get }
    /// What it has that the other hasn't, and how far apart they are.
    func unlike(_ other: Self) -> (words: [String], distance: Int)
}

/// Words, and what they are written in.
struct SiteLettered: Hashable, Sendable {
    let size: Double
    /// 100 to 900, in hundreds.
    let weight: Int
    /// `#12CEA8`.
    let ink: String

    var sizeWords: String { size.formatted(.number.precision(.fractionLength(0...1))) }

    /// "Green", "dark", "grey": a colour as somebody would say it.
    static func word(_ css: String) -> String {
        guard let colour = CmsRGBA(css: css) else { return "" }
        let light = 0.2126 * colour.r + 0.7152 * colour.g + 0.0722 * colour.b
        switch SiteColourFamily(css: css) {
        case .greys: return light > 0.985 ? "white" : light < 0.4 ? "dark" : "grey"
        case .purples: return "purple"
        case .pinks: return "pink"
        case .reds: return "red"
        case .oranges: return "orange"
        case .yellows: return "yellow"
        case .greens, .teals: return "green"
        case .blues: return "blue"
        }
    }

    static func weight(_ weight: Int) -> String {
        [100: "thin", 200: "extra light", 300: "light", 400: "regular", 500: "medium", 600: "semibold", 700: "bold", 800: "extra bold", 900: "black"][weight] ?? "\(weight)"
    }
}

extension SiteLooking {
    /// Each by as few words as tell it from the others: "Grey box, dark words".
    static func titles(_ looks: [Self]) -> [Self: String] {
        var out: [Self: String] = [:]
        for look in looks {
            let own = look.said, rest = looks.filter { $0 != look }.map(\.said)
            var kept = Array(own.prefix(2)), alike = rest.filter { Array($0.prefix(2)) == kept }
            for (index, more) in own.enumerated().dropFirst(2) where !alike.isEmpty {
                // Said only of the one that has it: the usual way goes without saying.
                let others = alike.filter { index < $0.count && $0[index] != more }
                guard !others.isEmpty else { continue }
                if !usual.contains(more) { kept.append(more) }
                alike.removeAll { index >= $0.count || $0[index] != more }
            }
            // Told apart by nothing that has a word: by the colours themselves.
            if !alike.isEmpty { kept.append(look.colours.joined(separator: " and ")) }
            let words = kept.joined(separator: ", ")
            out[look] = words.prefix(1).uppercased() + words.dropFirst()
        }
        return out
    }
}

/// The look of a thing of any kind.
enum SiteLook: SiteLooking {
    case box(SiteBoxLook), button(SiteButtonLook)

    static let usual = SiteBoxLook.usual.union(SiteButtonLook.usual)
    var said: [String] { switch self { case .box(let look): look.said; case .button(let look): look.said } }
    var colours: [String] { switch self { case .box(let look): look.colours; case .button(let look): look.colours } }

    func unlike(_ other: SiteLook) -> (words: [String], distance: Int) {
        switch (self, other) {
        case (.box(let mine), .box(let theirs)): mine.unlike(theirs)
        case (.button(let mine), .button(let theirs)): mine.unlike(theirs)
        default: ([], .max)
        }
    }
}

// MARK: - Together

/// All of them, by how they look.
struct SiteCompared: Equatable, Sendable {
    struct Group: Identifiable, Equatable, Sendable {
        let look: SiteLook
        /// "Grey box, dark words".
        let title: String
        let things: [SiteThing]
        /// One or two among many: what somebody who wants them alike is looking for.
        let isOdd: Bool
        /// "Like “Grey box, dark words”, but with no name over it".
        let like: String?
        var id: String { title }
    }

    /// Things that go by one name and don't look alike.
    struct Name: Identifiable, Equatable, Sendable {
        let title: String
        let groups: [Group]
        var id: String { title.lowercased() }
        var things: [SiteThing] { groups.flatMap(\.things) }
    }

    let groups: [Group]
    let names: [Name]
    var count: Int { groups.reduce(0) { $0 + $1.things.count } }
    private var homes: [SiteBlockRef] { groups.flatMap(\.things).map(\.home) }
    var forms: Int { Set(homes.compactMap(\.form)).count }
    var pages: Int { Set(homes.filter { $0.form == nil }.map(\.pageId)).count }

    init(_ things: [SiteThing]) {
        var places: [SiteLook: Int] = [:], together: [(look: SiteLook, things: [SiteThing])] = []
        for thing in things {
            if let at = places[thing.look] { together[at].things.append(thing) } else { places[thing.look] = together.count; together.append((thing.look, [thing])) }
        }
        // The commonest first, and as the site has them where as many look one way as another.
        let order = together.enumerated().sorted { ($1.element.things.count, $0.offset) < ($0.element.things.count, $1.offset) }.map(\.element)
        let titles = SiteLook.titles(order.map(\.look)), usual = order.filter { $0.things.count > 2 }
        let hasOdd = things.count >= 12 && !usual.isEmpty
        let groups = order.map { look, things in
            let isOdd = hasOdd && things.count <= 2
            let nearest = usual.map { (look: $0.look, unlike: look.unlike($0.look)) }.min { $0.unlike.distance < $1.unlike.distance }
            let like = isOdd ? nearest.flatMap { near in near.unlike.words.isEmpty || near.unlike.distance > 5 ? nil : "Like “\(titles[near.look] ?? "")”, but with \(SiteCompared.joined(near.unlike.words))" } : nil
            return Group(look: look, title: titles[look] ?? "", things: things, isOdd: isOdd, like: like)
        }
        self.groups = groups
        let byName = Dictionary(grouping: things) { $0.title.trimmingCharacters(in: .whitespaces).lowercased() }
        names = byName.values.compactMap { own -> Name? in
            guard Set(own.map(\.look)).count > 1, let first = own.first else { return nil }
            let own = Set(own.map(\.id))
            return Name(title: first.title, groups: groups.compactMap { group in
                let here = group.things.filter { own.contains($0.id) }
                return here.isEmpty ? nil : Group(look: group.look, title: group.title, things: here, isOdd: false, like: nil)
            }.sorted { $0.things.count > $1.things.count })
        }.sorted { ($1.groups.count, $1.things.count, $0.title) < ($0.groups.count, $0.things.count, $1.title) }
    }

    private static func joined(_ words: [String]) -> String { words.count < 3 ? words.joined(separator: " and ") : words.dropLast().joined(separator: ", ") + " and " + (words.last ?? "") }
}
