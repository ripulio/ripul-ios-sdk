import Foundation
import RipulCmsCore
import RipulCmsUI

/// One of a site's things, away from the page it is on, for somebody who wants some of them alike.
///
/// Peter, 31 December 2026: "questions about finding all types of a certain kind of thing to check consistency … outside of the
/// constructs of the site, so I don't have to drill into every page to get to it".
struct SiteThing: Identifiable, Equatable, Sendable {
    /// The block it is in, or the form.
    let home: SiteBlockRef
    /// Its settings, from there down. Nothing for the block itself.
    let path: [SiteKey]
    /// What it says, or is called.
    let title: String
    /// Where its own words are, for one that has some.
    var words: [SiteKey]?
    var facts: SiteFacts
    /// How it came out, for a piece that was measured. Its facts say the same.
    var face: SiteFace?

    /// What it is on: a form by its slug, or a page by its id.
    var source: String { home.form ?? home.pageId }
    var id: String { (home.form ?? home.blockId) + "/" + SiteForm.written(path) }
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

    /// From 0 for black to 1 for white.
    static func light(_ css: String) -> Double? { CmsRGBA(css: css).map { 0.2126 * $0.r + 0.7152 * $0.g + 0.0722 * $0.b } }

    static func weight(_ weight: Int) -> String {
        [100: "thin", 200: "extra light", 300: "light", 400: "regular", 500: "medium", 600: "semibold", 700: "bold", 800: "extra bold", 900: "black"][weight] ?? "\(weight)"
    }

    func facts() -> [SiteFact] {
        [SiteFact(key: SiteFact.Key.size, label: "Size", id: sizeWords, shown: sizeWords, said: "size \(sizeWords)", number: size, larger: "larger words", smaller: "smaller words", isSeen: true),
         SiteFact(key: SiteFact.Key.weight, label: "Weight", id: "\(weight)", shown: Self.weight(weight).capitalizedFirst, said: Self.weight(weight), number: Double(weight), larger: "heavier words", smaller: "lighter words", isSeen: true)]
    }
}

// MARK: - Together

/// What a question found, by how it looks.
struct SiteCompared: Equatable, Sendable {
    struct Group: Identifiable, Equatable, Sendable {
        /// What all of them have, of what they are held side by side by.
        let look: [SiteFact]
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

    /// `keys`: what they are put in groups by.
    init(_ things: [SiteThing], by keys: [String]) {
        let wanted = Set(keys)
        func look(_ thing: SiteThing) -> [SiteFact] { thing.facts.all.filter { wanted.contains($0.key) } }
        func same(_ look: [SiteFact]) -> [String: String] { look.reduce(into: [:]) { $0[$1.key] = $1.id } }
        var places: [[String: String]: Int] = [:], together: [(look: [SiteFact], things: [SiteThing])] = []
        for thing in things {
            let own = look(thing), id = same(own)
            if let at = places[id] { together[at].things.append(thing) } else { places[id] = together.count; together.append((own, [thing])) }
        }
        // The commonest first, and as the site has them where as many look one way as another.
        let order = together.enumerated().sorted { ($1.element.things.count, $0.offset) < ($0.element.things.count, $1.offset) }.map(\.element)
        let titles = Self.titles(order.map(\.look)), usual = order.indices.filter { order[$0].things.count > 2 }
        let hasOdd = things.count >= 12 && !usual.isEmpty
        let groups = order.indices.map { index in
            let own = order[index], isOdd = hasOdd && own.things.count <= 2
            let nearest = usual.map { (title: titles[$0], unlike: Self.unlike(own.look, order[$0].look)) }.min { $0.unlike.distance < $1.unlike.distance }
            let like = isOdd ? nearest.flatMap { near in near.unlike.words.isEmpty || near.unlike.distance > 5 ? nil : "Like “\(near.title)”, but with \(Self.joined(near.unlike.words))" } : nil
            return Group(look: own.look, title: titles[index], things: own.things, isOdd: isOdd, like: like)
        }
        self.groups = groups
        let byName = Dictionary(grouping: things) { $0.title.trimmingCharacters(in: .whitespaces).lowercased() }
        names = byName.values.compactMap { own -> Name? in
            guard own.count > 1, let first = own.first, Set(own.map { same(look($0)) }).count > 1 else { return nil }
            let own = Set(own.map(\.id))
            return Name(title: first.title, groups: groups.compactMap { group in
                let here = group.things.filter { own.contains($0.id) }
                return here.isEmpty ? nil : Group(look: group.look, title: group.title, things: here, isOdd: false, like: nil)
            }.sorted { $0.things.count > $1.things.count })
        }.sorted { ($1.groups.count, $1.things.count, $0.title) < ($0.groups.count, $0.things.count, $1.title) }
    }

    /// Each by as few words as tell it from the others: "Grey box, dark words".
    static func titles(_ looks: [[SiteFact]]) -> [String] {
        let all = looks.map { $0.filter { !$0.said.isEmpty } }
        func lead(_ look: [SiteFact]) -> [String] { look.prefix(2).map(\.said) }
        var out = all.indices.map { index -> String in
            let own = all[index]
            var kept = lead(own), alike = all.indices.filter { $0 != index && lead(all[$0]) == kept }
            for fact in own.dropFirst(2) where !alike.isEmpty {
                // Said only of the one that has it: the usual way goes without saying.
                let same = alike.filter { other in all[other].first { $0.key == fact.key }?.said == fact.said }
                guard same.count < alike.count else { continue }
                if !fact.isUsual { kept.append(fact.said) }
                alike = same
            }
            // Told apart by nothing that has a word: by the colours themselves.
            if alike.count == 1, let mine = own.first(where: { $0.key == SiteFact.Key.ink })?.id, let theirs = all[alike[0]].first(where: { $0.key == SiteFact.Key.ink })?.id, let a = SiteLettered.light(mine), let b = SiteLettered.light(theirs), abs(a - b) > 0.06 { kept.append(a < b ? "darker" : "lighter") }
            else if !alike.isEmpty { kept.append(own.map(\.id).filter { $0.contains("#") }.map { $0.split(separator: " ").last.map(String.init) ?? $0 }.joined(separator: " and ")) }
            return kept.filter { !$0.isEmpty }.joined(separator: ", ").capitalizedFirst
        }
        // One that has less said of it than another may come to the same words as that.
        var seen: [String: Int] = [:]
        for index in out.indices {
            if out[index].isEmpty { out[index] = "Alike" }
            seen[out[index], default: 0] += 1
            if let times = seen[out[index]], times > 1 { out[index] += " (\(times))" }
        }
        return out
    }

    /// What one has that the other hasn't, and how far apart they are.
    static func unlike(_ mine: [SiteFact], _ theirs: [SiteFact]) -> (words: [String], distance: Int) {
        var words: [String] = [], quiet: [String] = [], distance = 0
        for fact in mine {
            guard let other = theirs.first(where: { $0.key == fact.key }), other.id != fact.id else { continue }
            distance += fact.far
            if fact.isQuiet { quiet.append(fact.unlike(other)) } else { words.append(fact.unlike(other)) }
        }
        return (words.isEmpty ? Array(quiet.prefix(1)) : words, distance)
    }

    private static func joined(_ words: [String]) -> String { words.count < 3 ? words.joined(separator: " and ") : words.dropLast().joined(separator: ", ") + " and " + (words.last ?? "") }
}
