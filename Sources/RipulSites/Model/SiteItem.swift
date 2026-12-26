import Foundation
import RipulCmsUI

/// Which of the things in a block's settings is picked: a card among its cards, a tab, a form's field.
struct SitePart: Hashable, Sendable {
    /// Where it is in the block: `props.items[2]`.
    var path: [SiteKey]
    /// Of a card for each kind of row (`cardsBy`), the kind it was drawn for.
    var kind: String?
    /// The one of a card's looks (`variants`) it had on. Nil is its usual one.
    var look: String?

    init(path: [SiteKey], kind: String? = nil, look: String? = nil) { (self.path, self.kind, self.look) = (path, kind, look) }

    init(_ item: CmsBlockItem) { self.init(path: ["props", "items", .index(item.index)], kind: item.kind, look: item.look) }

    /// The innermost thing of a list that holds a setting. A layout is one thing, whatever is in it.
    init?(holding path: [SiteKey], in block: [String: CmsJSON]) {
        let whole = path.firstIndex { if case .key(let key) = $0 { SitePhrase.tree.contains(key) } else { false } } ?? path.endIndex
        let ends = path[..<whole].indices.reversed().first { end in
            guard case .index = path[end] else { return false }
            return CmsJSON.object(block)[Array(path[...end])]?.objectValue != nil
        }
        guard let ends else { return nil }
        self.init(path: Array(path[...ends]))
    }

    /// Its place among the block's own `items`, whose markers say where each is drawn.
    var item: Int? {
        guard path.count == 3, path[1] == "items", case .index(let index) = path[2] else { return nil }
        return index
    }

    /// What it is inside of, outermost first.
    func holders(in block: [String: CmsJSON]) -> [SitePart] {
        var out: [SitePart] = [], inner = Array(path.dropLast())
        while let next = SitePart(holding: inner, in: block) {
            out.insert(next, at: 0)
            inner = Array(next.path.dropLast())
        }
        return out
    }
}

/// The picked thing itself, as it is now.
struct SiteItem {
    let part: SitePart
    let json: CmsJSON
    private let block: [String: CmsJSON]

    /// Nil when the block has no such thing: it may have gone since it was picked.
    init?(_ part: SitePart?, in block: [String: CmsJSON]?) {
        guard let part, let block, let json = CmsJSON.object(block)[part.path], json.objectValue != nil else { return nil }
        (self.part, self.json, self.block) = (part, json, block)
    }

    var path: [SiteKey] { part.path }
    var index: Int { if case .index(let index)? = path.last { index } else { 0 } }

    // MARK: - The card

    /// Where its card is: one written out, the one every row of a query is drawn with, or the one for
    /// this kind of row. Nil when it is no card, or its kind isn't known.
    var cardPath: [SiteKey]? {
        if json[["card"]]?.objectValue != nil { return ["card"] }
        if json[["rows", "card"]]?.objectValue != nil { return ["rows", "card"] }
        guard let kind = part.kind, json[["rows", "cardsBy", "cards", .key(kind)]]?.objectValue != nil else { return nil }
        return ["rows", "cardsBy", "cards", .key(kind)]
    }

    /// The query it is drawn once for each row of.
    var query: String? { json[["rows", "query"]]?.stringValue }

    private struct Look { let name: String, parts: [String: CmsJSON], path: [SiteKey] }

    private var looks: [Look] {
        guard let cardPath else { return [] }
        return (json[cardPath + ["variants"]]?.arrayValue ?? []).enumerated().compactMap { index, look in
            guard let parts = look.objectValue, let name = parts.string("name") else { return nil }
            return Look(name: name, parts: parts, path: path + cardPath + ["variants", .index(index)])
        }
    }

    /// What the card is made of with a look on: the look's own parts, and the card's for the rest.
    private func parts(with look: Look?) -> [String: SitePhrase.Part] {
        guard let cardPath, let card = json[cardPath]?.objectValue else { return [:] }
        var out = card.reduce(into: [String: SitePhrase.Part]()) { $0[$1.key] = ($1.value, path + cardPath + [.key($1.key)]) }
        for (key, value) in look?.parts ?? [:] where key != "name" && key != "when" { out[key] = (value, (look?.path ?? []) + [.key(key)]) }
        return out
    }

    private var look: Look? { part.look.flatMap { name in looks.first { $0.name == name } } }

    // MARK: - Its words

    /// The text it is made of as it is drawn, by where it is in the block.
    var phrases: [SitePhrase] {
        if cardPath != nil { return SitePhrase.all(in: parts(with: look)) }
        return query == nil ? SitePhrase.all(in: json, at: path) : []
    }

    /// The words it says when it looks different, look by look.
    var otherWords: [(name: String, phrases: [SitePhrase])] {
        guard cardPath != nil else {
            // A card for each kind of row, and which was picked isn't known.
            let cards: [SiteKey] = ["rows", "cardsBy", "cards"]
            return (json[cards]?.objectValue ?? [:]).sorted { $0.key < $1.key }.map { kind, card in
                (SiteFieldShape.words(kind), SitePhrase.all(in: card, at: path + cards + [.key(kind)]).filter(\.isWords))
            }
        }
        var seen = Set(phrases.map(\.path)), out: [(String, [SitePhrase])] = []
        for other in [nil] + looks.map(Optional.some) where other?.name != look?.name {
            let own = SitePhrase.all(in: parts(with: other)).filter { $0.isWords && !seen.contains($0.path) }
            seen.formUnion(own.map(\.path))
            if !own.isEmpty { out.append((other.map { SiteFieldShape.words($0.name) } ?? "Usually", own)) }
        }
        return out
    }

    /// What to call it: the first thing it says.
    var title: String { SiteBlockCatalogue.Field.itemTitle(json, words: phrases.filter(\.isWords), at: index, name: nil) }

    // MARK: - Its other settings

    struct Setting: Identifiable {
        let field: SiteBlockCatalogue.Field
        /// In the block. A part a card's look has of its own is changed there: the card's isn't shown.
        let path: [SiteKey]
        var id: [SiteKey] { path }
    }

    /// Everything about it but the words already listed, group by group.
    func settings(in type: SiteBlockCatalogue.BlockType, without listed: Set<[SiteKey]>) -> [(title: String, settings: [Setting])] {
        guard let cardPath else {
            let own = type.fields(at: path, in: block).map { Setting(field: $0, path: path + [.key($0.key)]) }
            return [("Settings", own.filter { !listed.contains($0.path) })]
        }
        let parts = parts(with: look), isLaidOut = parts["layout"]?.value.objectValue != nil
        let card = type.fields(at: path + cardPath, in: block)
            .filter { $0.key != "id" && !(isLaidOut && SitePhrase.replaced.contains($0.key)) }
            .map { Setting(field: $0, path: parts[$0.key]?.path ?? path + cardPath + [.key($0.key)]) }
            .filter { !listed.contains($0.path) }
        guard query != nil else { return [("Card", card)] }
        let rows = type.fields(at: path + ["rows"], in: block).filter { !["card", "cardsBy"].contains($0.key) }
        return [("Card", card), ("Rows", rows.map { Setting(field: $0, path: path + ["rows", .key($0.key)]) })]
    }
}

extension SiteBlockCatalogue.BlockType {
    /// What one thing of the list at a path is called: "Tab".
    func itemName(at path: [SiteKey]) -> String? {
        guard case .key(let key)? = path.last(where: { if case .key = $0 { true } else { false } }) else { return nil }
        let field = fields.first { $0.key == key }
        return field?.itemName ?? SitePhrase.one(of: field?.label ?? key)
    }

    /// The settings of something inside a block of this kind, found by following its own down to it.
    func fields(at path: [SiteKey], in block: [String: CmsJSON]) -> [SiteBlockCatalogue.Field] {
        var inside = fields, list: SiteBlockCatalogue.Field?
        for end in path.indices.dropFirst() {
            let held = CmsJSON.object(block)[Array(path[...end])]
            switch path[end] {
            case .key(let key):
                guard let field = inside.first(where: { $0.key == key }) else { return [] }
                if case .group(let fields) = field.settled(for: held).kind { (inside, list) = (fields, nil) } else { (inside, list) = ([], field) }
            case .index:
                guard let own = list, let held else { return [] }
                (inside, list) = (own.fields(for: held), nil)
            }
        }
        return inside
    }
}

extension SiteBlockCatalogue.Field {
    /// The settings one item of a list has. Where items may be of several shapes, they are its own shape's.
    func fields(for item: CmsJSON) -> [SiteBlockCatalogue.Field] {
        if case .list(let fields, _) = settled(for: .array([item])).kind { fields } else { [] }
    }
}
