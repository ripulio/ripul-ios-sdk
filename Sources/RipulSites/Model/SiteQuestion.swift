import Foundation
import RipulCmsCore

/// A question about everything on a site: which things are meant, and what they are held side by side by.
///
/// Peter, 31 December 2026, of a sheet that knew two kinds of thing: "It’s not sounding very extensible". So there are no kinds. Buttons
/// are what can be pressed and says one thing, and that is a question like any other: `Resources/site-questions.json` has the ones that
/// come with Ripul, and a person makes their own from any piece of a page.
struct SiteQuestion: Codable, Hashable, Identifiable, Sendable {
    var id: String
    /// "Buttons".
    var name: String
    /// What has to be the same, by what it is about, and each way of it that will do.
    var same: [String: [String]]
    /// What they are put in groups by, what tells most first.
    var compare: [String]
    /// What one and several of them are called: "button", "buttons".
    var one: String?
    var many: String?

    /// Whether a piece is meant. Nil while nobody knows: it hasn't been drawn.
    func means(_ facts: SiteFacts) -> Bool? {
        var isKnown = true
        for (key, ways) in same {
            if let fact = facts[key] { if !ways.contains(fact.id) { return false } } else if SiteQuestion.seen.contains(key) { isKnown = false } else { return false }
        }
        return isKnown ? true : nil
    }

    /// Whether it may mean something of which this is known, and no more.
    func mayMean(_ facts: [SiteFact]) -> Bool {
        same.allSatisfy { key, ways in facts.first { $0.key == key }.map { ways.contains($0.id) } ?? Self.seen.contains(key) }
    }

    /// What only a drawing says of a piece that isn't words.
    private static let seen: Set<String> = [SiteFact.Key.ink, SiteFact.Key.size, SiteFact.Key.weight, SiteFact.Key.under, SiteFact.Key.corners, SiteFact.Key.height, SiteFact.Key.symbol]

    /// It is of things to type in, which can be drawn empty as well as with something in them.
    var canBeEmpty: Bool { same[SiteFact.Key.kind] == ["textBox"] }

    func count(_ count: Int) -> String { "\(count) \(count == 1 ? one ?? "found" : many ?? "found")" }

    // MARK: - From a piece

    enum Way: String, CaseIterable, Sendable { case same, compare, ignore }

    func way(of key: String) -> Way { same[key] != nil ? .same : compare.contains(key) ? .compare : .ignore }

    mutating func set(_ fact: SiteFact, to way: Way) {
        same[fact.key] = nil
        compare.removeAll { $0 == fact.key }
        switch way {
        case .same: same[fact.key] = [fact.id]
        case .compare: compare.append(fact.key)
        case .ignore: break
        }
    }

    /// The question that a piece starts: things that are what it is, by how they look. For words their size is a part of what they are.
    init(like facts: SiteFacts) {
        self.init(id: "", name: "", same: [:], compare: [])
        let isWords = facts[SiteFact.Key.kind]?.id == "text"
        for fact in facts.all {
            switch fact.key {
            case SiteFact.Key.kind, SiteFact.Key.pressed: set(fact, to: .same)
            case SiteFact.Key.size where isWords: set(fact, to: .same)
            default: if fact.isSeen { compare.append(fact.key) }
            }
        }
    }

    /// The one that comes with Ripul for text boxes, which are found on a drawing of their form.
    static var ofBoxes: SiteQuestion? { own.first(where: \.canBeEmpty) }

    init(id: String, name: String, same: [String: [String]], compare: [String], one: String? = nil, many: String? = nil) {
        (self.id, self.name, self.same, self.compare, self.one, self.many) = (id, name, same, compare, one, many)
    }

    /// "Text, size 17": what it goes by until somebody names it.
    func title(_ facts: SiteFacts) -> String {
        let said = facts.all.filter { same[$0.key]?.contains($0.id) == true && $0.key != SiteFact.Key.pressed }.sorted { ($0.key == SiteFact.Key.kind ? 0 : 1) < ($1.key == SiteFact.Key.kind ? 0 : 1) }
        let words = said.prefix(3).map { $0.key == SiteFact.Key.kind || $0.said.isEmpty ? $0.shown.lowercased() : $0.said }
        return words.isEmpty ? "Everything" : words.joined(separator: ", ").capitalizedFirst
    }

    /// The ones that come with Ripul.
    static let own: [SiteQuestion] = {
        guard let url = Bundle.module.url(forResource: "site-questions", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] } // main-thread-ok: once, a page of text
        return (try? JSONDecoder().decode([SiteQuestion].self, from: data)) ?? [] // main-thread-ok: as above
    }()
}
