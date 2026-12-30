import Foundation
import RipulCmsCore
import RipulCmsUI

/// A header as a person changes it: a title and a line under it that are texts like any other, with a list's values among their
/// words, and beside them the list. What is typed for one that comes from the list stands in for it until the list has something.
///
/// Peter, 28 December 2026: "shouldn't that field be templates instead of single value? If I wanted to have 'Tesco - accountant'
/// as the hub title, I could not." A site keeps such a text beside the list (`record.titleTemplate`), and its first value by itself
/// as well (`record.titleColumn`), which is all that apps already out read: they say "Tesco" where this one says "Tesco - Accountant".
struct SiteHeader: Equatable {
    /// As the site keeps it: a page's `masthead`, or the props of a header that is a block.
    private(set) var own: [String: CmsJSON]
    /// The page's title, which its header says until it has one of its own. Nil for a header that is a block.
    private(set) var name: String?
    /// What the header of a page that says nothing of it has from the theme.
    private let usual: CmsJSON?

    init(own: [String: CmsJSON], name: String? = nil, usual: CmsJSON? = nil) { (self.own, self.name, self.usual) = (own, name, usual) }

    /// Each with where its words are kept, the value that does for it by itself, and what goes for the typed one while it comes from
    /// the list.
    private static let texts = [(key: "title", words: "titleTemplate", column: "titleColumn", standIn: "standInTitle"), (key: "subtitle", words: "subtitleTemplate", column: "subtitleColumn", standIn: "standInSubtitle")]

    /// The text that something typed stands in for, and what to call that.
    static func standIn(_ key: String) -> (text: String, label: String)? { texts.first { $0.standIn == key }.map { ($0.key, "Stand-in \($0.key)") } }

    private static func hasList(_ record: [String: CmsJSON]?) -> Bool { record?.string("querySlug")?.isEmpty == false }

    /// Its settings as they are shown.
    var props: [String: CmsJSON] {
        var props = own
        if let name {
            props = CmsMasthead.pageProps(usual ?? .object(own), title: name) ?? ["title": .string(name)]
            // One that has just been emptied is still being changed.
            props["subtitle"] = own["subtitle"] ?? props["subtitle"]
        }
        guard var record = own.object("record") else { return props }
        for text in Self.texts {
            let words = record.string(text.words) ?? "", one = record.string(text.column) ?? ""
            if Self.hasList(record), !(words + one).isEmpty {
                props[text.standIn] = props[text.key]
                props[text.key] = .string(words.isEmpty ? "{\(one)}" : words)
            }
            (record[text.words], record[text.column]) = (nil, nil)
        }
        props["record"] = .object(record)
        return props
    }

    /// The same header with its settings changed to these.
    func setting(_ next: [String: CmsJSON]) -> SiteHeader {
        let before = props, changed = Set(before.keys).union(next.keys).filter { before[$0] != next[$0] }
        let ours = Set(Self.texts.flatMap { [$0.key, $0.standIn] } + ["record"])
        var out = self
        for key in changed.subtracting(ours) { out.own[key] = next[key] }
        guard !changed.isDisjoint(with: ours) else { return out }

        var record = next.object("record")
        let hasList = Self.hasList(record)
        for text in Self.texts {
            if changed.contains(text.standIn) { out.own[text.key] = next[text.standIn] }
            let said = SiteTemplate(next.string(text.key) ?? "")
            if hasList, let first = said.values.first(where: { value in !SiteValues.builtIn.contains { $0.name == value.name } }) {
                record?[text.column] = .string(first.name)
                if said.pieces != [.value(first)] || first.format != nil { record?[text.words] = .string(said.text) }
                // Emptied to make room for this, it isn't what should stand in.
                if before[text.standIn] == nil, out.own[text.key] == .string("") { out.own[text.key] = nil }
            } else if changed.contains(text.key) {
                // A page's title is the page's, unless its header has one of its own. One that can come from a list does: what is
                // typed over there, or cleared, is no new name for the page.
                if text.key == "title", name != nil, own["title"] == nil, !hasList { out.name = next.string("title") ?? "" } else { out.own[text.key] = next[text.key] }
            }
        }
        out.own["record"] = record.map(CmsJSON.object)
        return out
    }
}
