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

    init(_ item: CmsBlockItem) {
        let list: [SiteKey] = (item.list ?? "items").split(separator: ".").map { Int($0).map(SiteKey.index) ?? .key(String($0)) }
        self.init(path: ["props"] + list + [.index(item.index)], kind: item.kind, look: item.look)
    }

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

    /// The same of a part of a form, which has a marker for each: a box, a section, a step, a sum. Nil for what is in one of those,
    /// such as a choice.
    var mark: CmsBlockItem? {
        guard path.count > 2, case .index(let index)? = path.last, case .key(let list)? = path.dropLast().last, ["inputs", "fields", "sections", "steps", "items"].contains(list) else { return nil }
        return CmsBlockItem(index: index, list: SiteForm.written(Array(path[1..<(path.count - 1)])).replacing("/", with: "."))
    }
    /// It, or the nearest thing around it that has one.
    var marked: SitePart? {
        var path = path
        while path.count > 2 {
            if SitePart(path: path).mark != nil { return SitePart(path: path) }
            path.removeLast()
        }
        return nil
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

    // MARK: - Which of several designs it is

    /// A list may have a design for each kind of row it holds, and a value that says which kind a row is.
    struct Kinds: Equatable {
        let column: String
        let all: [String]
        /// The others that look just as this one does now.
        let alike: [String]
    }

    /// Which of its designs a row gets. Nil where there is one for all.
    func kinds(of row: [String: CmsJSON]) -> String? { json[["rows", "cardsBy", "column"]]?.stringValue.flatMap { row[$0]?.displayString } }

    var kinds: Kinds? {
        guard let kind = part.kind, let by = json[["rows", "cardsBy"]]?.objectValue, let cards = by.object("cards") else { return nil }
        let own = cards.object(kind)?["layout"]
        return Kinds(column: by.string("column") ?? "", all: cards.keys.sorted(), alike: own == nil ? [] : cards.keys.filter { $0 != kind && cards.object($0)?["layout"] == own }.sorted())
    }

    /// Which kind of row a place in a block is for: `cardsBy.cards.active`.
    static func kind(in path: [SiteKey]) -> String? {
        guard let at = path.firstIndex(of: "cardsBy"), path.count > at + 2, path[at + 1] == "cards", case .key(let kind) = path[at + 2] else { return nil }
        return kind
    }

    /// The same place in each design that looks just as this one does. They were made alike, and a word changed on one of them
    /// only is seen by some people and not by others. What a card does (its tap, its swipe) is its own.
    func alike(_ path: [SiteKey]) -> [[SiteKey]] {
        guard let kinds, !kinds.alike.isEmpty, let cardPath else { return [] }
        let home = self.path + cardPath, block = CmsJSON.object(block)
        guard path.count > home.count, path.starts(with: home), case .key(let part) = path[home.count], part == "layout" || SitePhrase.replaced.contains(part) else { return [] }
        return kinds.alike.map { Array(home.dropLast()) + [.key($0)] + path[home.count...] }.filter { block[$0] == block[path] }
    }

    /// The names of the other looks it can have on, and where the one it has on now is kept.
    var lookNames: [String] { looks.map(\.name) }
    var lookPath: [SiteKey]? { look?.path }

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
            let own = SitePhrase.all(in: parts(with: other)).filter { $0.isWords && !seen.contains($0.path) && !isIn(Self.unseen, $0) }
            seen.formUnion(own.map(\.path))
            if !own.isEmpty { out.append((other.map { SiteFieldShape.words($0.name) } ?? "Usually", own)) }
        }
        return out
    }

    /// Its words that are nowhere on it: said once something is done to it, or only aloud.
    private static let unseen: Set<String> = ["tap", "swipe", "accessory", "close"]
    private func isIn(_ parts: Set<String>, _ phrase: SitePhrase) -> Bool {
        let home = path + (cardPath ?? [])
        guard phrase.path.count > home.count, phrase.path.starts(with: home) else { return false }
        return phrase.path[home.count...].contains { if case .key(let key) = $0 { parts.contains(key) } else { false } }
    }
    /// What it says for itself. What a button on it says is no name for it either.
    /// Its title first, whatever small heading stands over that.
    private var ownWords: [SitePhrase] {
        let all = phrases.filter { $0.isWords && !$0.text.isEmpty && !isIn(Self.unseen.union(["buttons"]), $0) }
        return all.filter { $0.label == "Title" } + all.filter { $0.label != "Title" }
    }
    /// What its buttons say, for a card with nothing else on it: "Privacy policy, Terms and Conditions".
    private var buttonWords: String? {
        let home = path + (cardPath ?? [])
        let said = phrases.filter { $0.path.starts(with: home + ["buttons"]) && $0.path.last == "label" && $0.path.count == home.count + 3 && SitePhrase.hasWords($0.text) }.map(\.text)
        return cardPath == nil || said.isEmpty ? nil : said.joined(separator: ", ")
    }

    /// What to call it: the first thing it says. The one card that every row is drawn with is none of theirs.
    var title: String {
        if query != nil { return [part.kind.map(SiteFieldShape.words), "card design"].compactMap(\.self).joined(separator: " ").capitalizedFirst }
        let said = ownWords
        if said.isEmpty, let buttonWords { return buttonWords }
        let name = SiteBlockCatalogue.Field.itemTitle(json, words: said, at: index, name: cardPath == nil ? nil : "Card")
        // Nothing but what a row fills in: `SiteWorkspace.title(of:in:)` reads it.
        return said.contains { SitePhrase.hasWords($0.text) } ? name : said.first?.text ?? name
    }

    /// What it says of the row it was picked on: "KFC". Words that are the same on every one of them tell none from another.
    var firstWords: SitePhrase? {
        let said = ownWords
        return query == nil ? said.first : said.first { !SiteTemplate($0.text).values.isEmpty } ?? said.first
    }

    // MARK: - Its other settings

    struct Setting: Identifiable {
        let field: SiteBlockCatalogue.Field
        /// In the block. A part a card's look has of its own is changed there: the card's isn't shown.
        let path: [SiteKey]
        var id: [SiteKey] { path }
    }

    /// The words it says only once something is done to it are with what is done.
    func isShownWithItsAction(_ phrase: SitePhrase) -> Bool { cardPath != nil && isIn(Self.unseen, phrase) }

    /// Everything about it but the words already listed, under the headings its form has for them.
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
        // Its words come from the row it is drawn for: a list of the card's own would fill in nothing.
        return Self.headed(query == nil ? card : card.filter { $0.field.key != "query" || json[cardPath + ["query"]] != nil }, else: "Card")
    }

    /// What is asked of the list it is drawn for each row of, and so of every card there, whatever its design.
    func listSettings(in type: SiteBlockCatalogue.BlockType) -> [Setting] {
        type.fields(at: path + ["rows"], in: block).filter { !["card", "cardsBy"].contains($0.key) }.map { Setting(field: $0, path: path + ["rows", .key($0.key)]) }
    }

    /// In the order they came, those of one heading together.
    private static func headed(_ settings: [Setting], else usual: String) -> [(title: String, settings: [Setting])] {
        settings.reduce(into: []) { out, setting in
            let title = setting.field.asking.section ?? usual
            if let same = out.firstIndex(where: { $0.title == title }) { out[same].settings.append(setting) } else { out.append((title, [setting])) }
        }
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

extension SiteBlockCatalogue.BlockType {
    /// What a text further in a block's settings is called, by the names the block has for them: "Kind of day" for what one of
    /// those is called, "Worked: explained" for what else a line has to say, "As tiles: a tile says". Nil at the top, where a
    /// setting's own name is enough, and where the block says nothing of it.
    func name(ofText path: [SiteKey], in block: [String: CmsJSON]) -> String? {
        let column = SiteRowText.column(of: path)?.last, json = CmsJSON.object(block)
        /// What it is in: the innermost of them, and the thing of a list that has it, by what that is called.
        var inside = fields, list: SiteBlockCatalogue.Field?, holder: (name: String, isItem: Bool)?, item: (name: String, json: CmsJSON)?, own: SiteBlockCatalogue.Field?, isApart = false
        for end in path.indices.dropFirst() {
            let held = json[Array(path[...end])]
            switch path[end] {
            case .key(let key):
                guard let field = inside.first(where: { $0.key == key || end == path.indices.last && .key($0.key) == column }) else { return nil }
                if let last = own { holder = (last.label, false) }
                isApart = own?.asking.isApart ?? false
                own = field
                if case .group(let fields) = field.settled(for: held).kind { (inside, list) = (fields, nil) } else { (inside, list) = ([], field) }
            case .index:
                guard let every = list, let held else { return nil }
                // Lines of plain words are the setting itself, one after another.
                guard held.objectValue != nil else { return nil }
                let name = every.settled(for: json[Array(path[..<end])]).itemName ?? SitePhrase.one(of: every.label)
                let called = String(name.prefix(1).uppercased() + name.dropFirst())
                (holder, item, own) = ((called, true), (called, held), nil)
                (inside, list) = (every.fields(for: held), nil)
            }
        }
        guard let own, let holder, case .key(let key)? = path.last else { return nil }
        // On a form such parts have names that say all there is to say.
        if isApart, type == SiteDocument.formType { return own.label }
        func midway(_ words: String) -> String {
            let next = words.dropFirst().first
            return next?.isLowercase == true || next == " " ? words.prefix(1).lowercased() + words.dropFirst() : words
        }
        // What a thing is called, or what a button says, needs no more than which it is.
        let isItsName = ["Says", "Called"].contains(own.label) || holder.isItem && ["label", "title", "text", "name"].contains(key)
        guard let item else { return isItsName ? holder.name : "\(holder.name): \(midway(own.label))" }
        if holder.isItem, isItsName { return holder.name }
        // "Event", and what is further in: "Event, while it can’t be used".
        let title = SiteBlockCatalogue.Field.itemTitle(item.json, words: [], at: 0, name: nil), words = json[path]?.stringValue
        let which = title == "Item 1" || title == words || title.contains("{") ? item.name : title
        if holder.isItem { return "\(which): \(midway(own.label))" }
        return "\(which), \(midway(holder.name))" + (isItsName ? "" : ": \(midway(own.label))")
    }
}

extension SiteBlockCatalogue.Field {
    /// The settings one item of a list has. Where items may be of several shapes, they are its own shape's.
    func fields(for item: CmsJSON) -> [SiteBlockCatalogue.Field] {
        if case .list(let fields, _) = settled(for: .array([item])).kind { fields } else { [] }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
