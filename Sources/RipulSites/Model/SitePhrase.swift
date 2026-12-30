import Foundation
import RipulCmsCore

/// Text in a block's settings, and where it is.
///
/// A card's words may be its title and body, or lie in a layout of its own several levels down, once
/// for each look it can have. A person changing a word should not have to know which.
struct SitePhrase: Equatable, Identifiable {
    let path: [SiteKey]
    /// "Title".
    fileprivate(set) var label: String
    private(set) var text: String
    /// It is kept where words are kept. Anything else may be a name or a code, and counts as words only
    /// when it is found on the page (`SiteSight`).
    let isWords: Bool
    /// Or it has a space in it, as a name or a code has not: enough to be looked for as words are.
    var mayBeWords: Bool { isWords || text.contains(" ") }
    /// Where the same words are kept again. A card with a layout of its own keeps its plain parts too,
    /// for apps too old to draw one.
    fileprivate(set) var copies: [[SiteKey]] = []
    /// When it is there: what its own piece of a design asks for, and each one that it stands in. All of them have to hold.
    fileprivate(set) var rules: [Rule] = []
    /// Each row of a list says it for itself, and one value alone is kept as the name of its column (`SiteRowText`).
    private(set) var isOfRow = false
    /// The values it takes, where that is known of its place and not from what its block says of it.
    private(set) var takes: SiteBlockCatalogue.Field.Values?
    var id: [SiteKey] { path }

    struct Rule: Equatable { let path: [SiteKey], json: CmsJSON }

    init(path: [SiteKey], label: String, text: String, isWords: Bool, rules: [Rule] = []) { (self.path, self.label, self.text, self.isWords, self.rules) = (path, label, text, isWords, rules) }
    /// One that each row says.
    init(row path: [SiteKey], label: String, text: String) { self.init(path: path, label: label, text: text, isWords: true); isOfRow = true }
    /// One that is handed on, with the values of the row it is on.
    init(path: [SiteKey], label: String, text: String, takes: SiteBlockCatalogue.Field.Values) { self.init(path: path, label: label, text: text, isWords: true); self.takes = takes }

    /// Every place it is kept in, to be told from the settings that have a line of their own.
    var places: [[SiteKey]] { [path] + copies + (isOfRow ? [SiteRowText.column(of: path)].compactMap(\.self) : []) }

    /// The same place, with other words in it, or by another name.
    func saying(_ words: String) -> SitePhrase { var next = self; next.text = words; return next }
    func called(_ name: String) -> SitePhrase { var next = self; next.label = name; return next }

    /// What the same kind of piece says in each of several looks of a design, as one text that is changed in all of them. A design
    /// that looks different for some rows says most of its words again in each: a person has the words once.
    ///
    /// They are looks of one thing when each is there for a reason of its own. Two that are there together, such as one and the copy
    /// just made of it, are two texts.
    static func joined(_ showing: [SitePhrase], and rest: [SitePhrase]) -> (showing: [SitePhrase], rest: [SitePhrase]) {
        struct Said: Hashable { let label: String, text: String }
        var all: [(phrase: SitePhrase, isShown: Bool, reasons: [[CmsJSON]])] = [], first: [Said: Int] = [:]
        for (phrase, isShown) in showing.map({ ($0, true) }) + rest.map({ ($0, false) }) {
            let said = Said(label: phrase.label, text: phrase.text), reason = phrase.rules.map(\.json)
            guard !phrase.rules.isEmpty, !phrase.text.isEmpty else { all.append((phrase, isShown, [])); continue }
            if let at = first[said], !all[at].reasons.contains(reason) {
                all[at].reasons.append(reason)
                all[at].phrase.copies += ([phrase.path] + phrase.copies).filter { !all[at].phrase.places.contains($0) }
                // There in one place when it isn't in another, so nothing can be said of when.
                all[at].phrase.rules = []
                continue
            }
            if first[said] == nil { first[said] = all.count }
            all.append((phrase, isShown, [reason]))
        }
        return (all.filter(\.isShown).map(\.phrase), all.filter { !$0.isShown }.map(\.phrase))
    }

    /// All the text in a value, in the order it is shown as far as its settings tell.
    static func all(in value: CmsJSON?, at path: [SiteKey] = []) -> [SitePhrase] {
        guard let value else { return [] }
        var finder = Finder()
        finder.visit(value, at: path, under: "")
        return finder.numbered
    }

    /// The same, of parts that come from several places.
    static func all(in parts: [String: Part]) -> [SitePhrase] {
        var finder = Finder()
        finder.visit(parts, under: "")
        return finder.numbered
    }

    typealias Part = (value: CmsJSON, path: [SiteKey])

    /// It says something of its own, and not only what a row fills in (`{total}`).
    static func hasWords(_ text: String) -> Bool {
        var depth = 0
        return text.contains { character in
            if character == "{" { depth += 1 } else if character == "}" { depth = max(0, depth - 1) }
            return depth == 0 && character.isLetter
        }
    }

    /// "sick_pay": for the site, and not to be read.
    static func isCode(_ text: String?) -> Bool {
        guard let text, let first = text.utf8.first, (97...122).contains(first) else { return false }
        return text.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45 }
    }
    /// "color.onBrand", or "#1C1C2E".
    static func isColour(_ text: String?) -> Bool {
        guard let text, text.hasPrefix("color.") || text.hasPrefix("palette.") || text.hasPrefix("#") else { return false }
        return text.hasPrefix("#") ? [4, 5, 7, 9].contains(text.utf8.count) && text.dropFirst().allSatisfy(\.isHexDigit) : text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." }
    }

    /// What a card's own layout is drawn in place of.
    static let replaced: Set<String> = ["media", "mediaPlacement", "eyebrow", "title", "body", "value", "figures", "lines", "chip"]
    /// The keys of a layout's tree.
    static let tree: Set<String> = ["layout", "root", "children", "child"]
    /// Settings that hold words people read.
    private static let words = ["eyebrow", "heading", "title", "openTitle", "label", "text", "value", "subtitle", "body", "content", "description", "detail",
                                "instructions", "caption", "message", "confirmation", "confirmLabel", "note", "placeholder", "emptyTitle", "emptyText"]
    /// The rest are called for what they are: `searchPlaceholder`, `doneLabel`, `lockedText`.
    private static func namesWords(_ key: String) -> Bool {
        let key = key.lowercased()
        return ["label", "text", "title", "heading", "subtitle", "placeholder", "message", "caption", "description", "intro", "instructions"].contains { key.hasSuffix($0) }
    }
    /// Settings that hold more of them, in the order they are shown. The rest follow by name.
    private static let nests = ["figures", "lines", "root", "layout", "children", "child", "items", "sections", "fields", "options", "columns", "buttons", "accessory"]
    /// What decides or carries things, and is never read.
    private static let unread: Set<String> = ["when", "visibleWhen", "inputs", "params", "fallback", "requires", "id", "kind", "type", "slug", "key"]

    /// The buttons on either side of something that is swiped, by which way that is.
    private static let swiped = ["trailing": "swipeLeft", "leading": "swipeRight"]

    /// "Column" of `columns`, "Batch action" of `batchActions`.
    static func one(of list: String) -> String {
        let words = SiteFieldShape.words(list)
        if words.hasSuffix("ies") { return String(words.dropLast(3)) + "y" }
        return words.hasSuffix("s") && !words.hasSuffix("ss") ? String(words.dropLast()) : words
    }

    private struct Finder {
        private var found: [SitePhrase] = []
        /// Within a layout, whose nodes' labels are spoken and not shown.
        private var isInTree = false
        /// What has to hold for the node being read to be there.
        private var rules: [Rule] = []

        /// "Button 1" and "Button 2", where there are two.
        var numbered: [SitePhrase] {
            let count = Dictionary(grouping: found.filter(\.isWords), by: \.label).mapValues(\.count)
            var seen: [String: Int] = [:]
            return found.map { phrase in
                guard phrase.isWords, count[phrase.label, default: 0] > 1 else { return phrase }
                var phrase = phrase
                seen[phrase.label, default: 0] += 1
                phrase.label += " \(seen[phrase.label, default: 0])"
                return phrase
            }
        }

        mutating func visit(_ value: CmsJSON, at path: [SiteKey], under parent: String) {
            switch value {
            case .object(let object): visit(object.reduce(into: [:]) { $0[$1.key] = ($1.value, path + [.key($1.key)]) }, under: parent)
            case .array(let list):
                for (index, item) in list.enumerated() {
                    if let text = item.stringValue {
                        found.append(SitePhrase(path: path + [.index(index)], label: SitePhrase.one(of: parent), text: text, isWords: parent == "lines" || text.contains(" ")))
                    } else {
                        visit(item, at: path + [.index(index)], under: SitePhrase.swiped[parent] ?? parent)
                    }
                }
            default: break
            }
        }

        mutating func visit(_ parts: [String: Part], under parent: String) {
            // A node of a design that is hidden is kept from VoiceOver, and still seen.
            guard isInTree || parts["hidden"]?.value != .bool(true) else { return }
            let outer = rules
            if isInTree, let own = parts["when"], own.value.objectValue != nil { rules.append(Rule(path: own.path, json: own.value)) }
            defer { rules = outer }
            var tree = Finder()
            tree.isInTree = true
            if let layout = parts["layout"] { tree.visit(layout.value, at: layout.path, under: "layout") }
            var plain = parts, spare: [SitePhrase] = []
            if tree.found.contains(where: \.isWords) {
                var kept = Finder()
                kept.visit(parts.filter { SitePhrase.replaced.contains($0.key) }, under: parent)
                spare = kept.found
                plain = parts.filter { $0.key != "layout" && !SitePhrase.replaced.contains($0.key) }
            }
            for phrase in tree.found {
                var phrase = phrase
                if phrase.isWords, !phrase.text.isEmpty { phrase.copies = spare.filter { $0.text == phrase.text }.map(\.path) }
                found.append(phrase)
            }
            for key in SitePhrase.words {
                guard let part = plain[key], case .string(let text) = part.value else { continue }
                found.append(SitePhrase(path: part.path, label: name(key, of: plain, under: parent), text: text, isWords: isShown(key, of: plain, under: parent), rules: rules))
            }
            let others = plain.keys.filter { !SitePhrase.nests.contains($0) && !SitePhrase.unread.contains($0) && $0 != "variants" }.sorted()
            let isInTree = isInTree
            for key in SitePhrase.nests + others {
                // What a form starts with is handed to it, and read there.
                guard let part = plain[key], !(key == "values" && ["form", "readOnly"].contains(parent)) else { continue }
                if case .string(let text) = part.value {
                    if !SitePhrase.words.contains(key) { found.append(SitePhrase(path: part.path, label: SiteFieldShape.words(key), text: text, isWords: !isInTree && SitePhrase.namesWords(key))) }
                    continue
                }
                self.isInTree = isInTree || key == "root" || (key == "layout" && part.value.objectValue != nil)
                visit(part.value, at: part.path, under: key)
            }
            self.isInTree = isInTree
        }

        private func isShown(_ key: String, of parts: [String: Part], under parent: String) -> Bool {
            switch key {
            // Of a button that is a symbol or a picture, it is only spoken.
            case "label" where parent == "accessory": parts["look"] != nil
            case "label" where parent == "buttons": parts["look"]?.value != .string("icon")
            case "label": !isInTree || parent == "options"
            // Of a picture it says what stands there until it has come.
            case "placeholder" where isInTree: ["textField", "searchField"].contains(parts["kind"]?.value.stringValue)
            // Of an option or a setting it is what is chosen, not what is read; and so is a code with the words for it beside it.
            case "value": !["options", "values", "fields", "columns"].contains(parent) && !isInTree && !(parts["label"] != nil && SitePhrase.isCode(parts[key]?.value.stringValue))
            // `text` may be the colour of it.
            default: !SitePhrase.isColour(parts[key]?.value.stringValue)
            }
        }

        private func name(_ key: String, of parts: [String: Part], under parent: String) -> String {
            if isInTree, key == "text" {
                // Named by whoever made the layout: `title`, `detail0`.
                guard let id = parts["id"]?.value.stringValue else { return parts["kind"]?.value.stringValue == "badge" ? "Badge" : "Text" }
                let letters = String(id.reversed().drop { $0.isNumber || $0 == "_" || $0 == "-" }.reversed())
                return letters.isEmpty ? "Text" : SiteFieldShape.words(letters)
            }
            if parent.isEmpty || isInTree && parent == "children" { return SiteFieldShape.words(key) }
            let own = SitePhrase.one(of: parent)
            // A list's thing is called by its label, and a line's or a title's words are the line or the title.
            if key == "label" || key == "text" || (key == "title" && own != SiteFieldShape.words(parent)) { return own }
            return "\(own): \(SiteFieldShape.words(key).lowercased())"
        }
    }
}
