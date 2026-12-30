import Foundation

/// What every panel of settings answers, in the same order and by the same names, whatever is picked.
///
/// The web's designer groups each block's settings its own way: 122 headings over 117 blocks, so a person learnt the panel
/// again for each (Peter, 28 December 2026: "do you think it's making sense, how would you improve it"). The ones that only
/// say what sort of setting is under them come down to these. One that names something of the block's own ("Payment",
/// "Checklist workflow") is kept.
enum SiteHeading: String, CaseIterable {
    case says, holds, from, does, looks, when

    var title: String {
        switch self {
        case .says: "What it says"
        case .holds: "What’s in it"
        case .from: "Where it comes from"
        case .does: "What it does"
        case .looks: "How it looks"
        case .when: "When it shows"
        }
    }

    var symbol: String {
        switch self {
        case .says: "character.cursor.ibeam"
        case .holds: "square.stack"
        case .from: "cylinder.split.1x2"
        case .does: "hand.tap"
        case .looks: "paintbrush"
        case .when: "eye"
        }
    }

    /// What it comes to with nothing set.
    var unset: String {
        switch self {
        case .says, .holds: ""
        case .from: "Nothing yet"
        case .does: "Nothing"
        case .looks: "Usual"
        case .when: "Always"
        }
    }

    /// What a person came for is there to see. The rest says in a word what is in it.
    var startsClosed: Bool { self != .says && self != .holds }

    /// By the name a card's own form gives it.
    init?(title: String) {
        guard let own = Self.allCases.first(where: { $0.title == title }) else { return nil }
        self = own
    }

    /// Where a block's setting belongs. Nil: under the name its block has for it, which says more than any of these.
    init?(_ field: SiteBlockCatalogue.Field, in group: SiteBlockCatalogue.Group?) {
        // It may say so itself.
        if let own = field.asking.section.flatMap(Self.init(title:)) { self = own; return }
        let own = group.map { Self.sorts[$0.label.lowercased()] ?? (Self.things.contains($0.id) ? .holds : nil) } ?? .does, label = field.label.lowercased()
        // Some are the same thing whatever they are listed with.
        if case .condition = field.kind { self = .when; return }
        guard let own else { return nil }
        if Self.whens.contains(where: label.hasPrefix) { self = .when; return }
        let sort = Self.sort(of: field)
        switch (field.kind, own) {
        // Rows that are typed, in place of a list's.
        case (.list, .from) where field.key == "rows": self = .from
        case (.list, _): self = label.contains("layout") ? .looks : .holds
        case (.group, .holds): self = .holds
        case _ where Self.things.contains(label): self = .holds
        // How it looks has words among it, and what they are taken from.
        case (.text(_, false, nil), .looks) where sort == .says: self = .says
        case (.query, .looks), (.column, .looks): self = .from
        // What saves something is kept beside what is read, and the look of a word beside the word.
        case (.mutation, .from), (.text(_, _, "mutation"), .from): self = .does
        case (_, .from), (_, .says): self = sort == .looks ? .looks : own
        // "Behaviour" and "Options" hold a little of everything.
        case (_, .does), (_, .holds): self = sort
        default: self = own
        }
    }

    /// How the name of a setting begins that says when something is there.
    private static let whens = ["hide when", "hide on", "hide if", "hide until", "hide block", "show when", "show on", "show if", "open when", "open on query", "auto-open", "hidden", "opens by itself", "opens for"]

    /// It names a list, which is asked for before what is taken from it.
    static func isList(_ field: SiteBlockCatalogue.Field) -> Bool {
        switch field.kind { case .query, .table, .grid, .text(_, _, "query"): true; default: false }
    }

    /// Headings that only say what sort of setting is under them.
    private static let sorts: [String: SiteHeading] = {
        let words: [SiteHeading: [String]] = [
            .looks: ["style", "layout", "typography", "appearance", "display", "colors", "background", "frame", "item style", "bar style", "card style", "submenu style", "value", "native app", "image", "size and spacing"],
            .from: ["data", "data binding", "field binding", "parameter bindings", "binding", "grid", "column mapping", "driven by a block"],
            .does: ["behaviour", "behavior", "options", "config", "actions", "link", "drill-down", "settings"],
            .says: ["labels", "wording", "label", "heading", "subtitle", "tagline"],
            .holds: ["row"],
        ]
        return words.reduce(into: [:]) { out, one in for word in one.value { out[word] = one.key } }
    }()

    /// Groups and settings that are the things a block is made of.
    private static let things: Set<String> = ["items", "columns", "panels", "slides", "steps", "tabs", "rows", "fields", "choices", "options", "groups", "cards", "links", "buttons", "media items", "questions", "opens a menu"]

    /// By what a setting is, where nothing else says.
    private static func sort(of field: SiteBlockCatalogue.Field) -> SiteHeading {
        switch field.kind {
        case .query, .table, .grid, .column, .columns, .columnDefs, .columnView, .cardView: return .from
        case .mutation, .link: return .does
        case .colour, .size, .points, .typography, .image, .styledText: return .looks
        case .condition: return .when
        case .list: return .holds
        case .text(_, _, let names): if let names { return names == "query" ? .from : .does }
        default: break
        }
        // Something of the site's own drawing, in a place kept for it.
        if case .group(let parts) = field.kind, Set(parts.map(\.key)).isSuperset(of: ["kind", "children"]) { return .holds }
        let words = Set([field.key, field.label].flatMap { SiteFieldShape.words($0).lowercased().split { !$0.isLetter }.map(String.init) })
        func says(_ any: Set<String>) -> Bool { !words.isDisjoint(with: any) }
        if says(["style", "look", "variant", "align", "alignment", "shape", "surface", "size", "height", "width", "color", "colour", "icon", "symbol", "element", "gap", "placement", "position", "chart", "density", "padding", "weight", "font", "format",
                 "picture", "image", "backdrop", "border", "background", "corners", "divider", "dividers", "separator", "separators", "indicator", "spacing", "typography", "theme",
                 "layout", "justify", "ratio", "radius", "corner", "fit", "tone", "compact", "italic"]) { return .looks }
        if says(["source", "query", "column", "data"]) { return .from }
        if says(["heading", "title", "subtitle", "label", "text", "caption", "intro", "message", "placeholder", "content", "description", "words", "note", "footnote", "subheading", "question", "prompt"]) { return .says }
        return .does
    }
}
