#if os(iOS)
import SwiftUI
import RipulCmsCore

/// One line of a list of settings, known before it is drawn.
///
/// A `List` can't tell how many lines a row is whose view may be several until the row has been on screen. At the
/// next change it then takes the row out and puts it in again, and the keyboard goes from whoever had just tapped a
/// box in it (B171). So a group's lines are all worked out first, and each is one view with a name that stays.
struct SiteLine: Identifiable {
    enum Kind {
        /// A setting beside its control.
        case setting(SiteBlockCatalogue.Field, fallback: CmsJSON?)
        /// One that holds others, and opens to show them. `help` is its block's own.
        case opener(SiteBlockCatalogue.Field, value: CmsJSON?, help: String?)
        /// One thing of a list, and the line that adds another.
        case item(SiteItemList, Int), newItem(SiteItemList)
        /// One of some plain words.
        case word(SiteWordList, Int), newWord(SiteWordList)
        /// A name and its value, both the person's own.
        case pair(SitePairList, String), newPair(SitePairList)
        /// One of several, ticked or not.
        case option(SiteTickList, SiteBlockCatalogue.Field.Option)
        /// What could be set and isn't, each a press away, and how many more there are for whoever builds the site.
        case adds([SiteAsked], more: Int)
        /// One of the things a design is made of, what can be done with it, and what can be put in it.
        case piece(SitePiece), tools(SitePiece), newPiece(SitePiece)
        /// Takes away one that was added.
        case remove(SiteBlockCatalogue.Field)
        case nothing(String)
        /// Something to know of the settings over it.
        case note(String)
    }

    let path: [SiteKey]
    let depth: Int
    let kind: Kind
    let id: String

    init(_ kind: Kind, at path: [SiteKey], depth: Int) {
        (self.kind, self.path, self.depth) = (kind, path, depth)
        let place = path.map { switch $0 { case .key(let key): key; case .index(let index): "\(index)" } }.joined(separator: "/")
        id = switch kind {
        case .setting, .opener, .item: place
        case .word(_, let index): "\(place)/\(index)"
        case .pair(_, let key): "\(place)/\(key)"
        case .option(_, let option): "\(place)=\(option.value)"
        case .newItem, .newWord, .newPair: place + "+"
        case .nothing: place + "-"
        case .note: place + "-note"
        case .adds: place + "++"
        case .piece: place + "/#"
        case .tools: place + "/#tools"
        case .newPiece: place + "/#+"
        case .remove: place + "--"
        }
    }

    /// It can be dragged to another place in its list.
    var isItem: Bool { if case .item = kind { true } else { false } }
}

/// Works out the lines of a group.
@MainActor
struct SiteLines {
    private let context: SiteFieldContext
    private(set) var all: [SiteLine] = []

    init(_ context: SiteFieldContext) { self.context = context }

    mutating func add(_ fields: [SiteBlockCatalogue.Field], at path: [SiteKey], depth: Int = 0, fallbacks: [String: CmsJSON] = [:]) {
        let asked = context.asked(fields.map { SiteAsked(field: $0, path: path + [.key($0.key)]) }.filter { !context.listed.contains($0.path) })
        for one in asked.listed { add(one.field, at: one.path, fallback: fallbacks[one.field.key], depth: depth) }
        add(asked.waiting, at: path, depth: depth)
    }

    /// What waits to be asked for, all on one line. What only the site's builder wants waits behind the rest of it.
    mutating func add(_ waiting: [SiteAsked], at path: [SiteKey], depth: Int = 0) {
        let usual = waiting.filter { !$0.field.asking.isAdvanced }, advanced = waiting.filter(\.field.asking.isAdvanced), isWhole = context.isOpen(path + ["#more"])
        if !waiting.isEmpty { put(.adds(isWhole ? usual + advanced : usual, more: isWhole ? 0 : advanced.count), path, depth) }
    }

    /// A setting, and what is in it when it is open. `fallback` is what stands when it isn't set.
    mutating func add(_ field: SiteBlockCatalogue.Field, at path: [SiteKey], fallback: CmsJSON? = nil, depth: Int = 0) {
        let value = context.value(path) ?? fallback, settled = field.settled(for: value)
        if SitePiece.isDesign(value, context.workspace.catalogue) {
            put(.opener(field, value: value, help: field.help), path, depth)
            if context.isOpen(path) { addPieces(of: value, at: path, depth + 1) }
            return
        }
        guard settled.holdsMore else { return put(.setting(field, fallback: fallback), path, depth) }
        put(.opener(settled, value: value, help: field.help), path, depth)
        guard context.isOpen(path) else { return }
        addInside(settled, described: field, at: path, value, depth + 1)
        if field.asking.isExtra, context.value(path) != nil { put(.remove(field), path, depth + 1) }
    }

    /// The one setting of a group. When it holds others they are the group's: a block's cards need no line
    /// called Cards under a heading called Cards.
    mutating func addOnly(_ field: SiteBlockCatalogue.Field, at path: [SiteKey], fallback: CmsJSON?) {
        let value = context.value(path) ?? fallback, settled = field.settled(for: value)
        if settled.holdsMore { addInside(settled, described: field, at: path, value, 0) } else { add(field, at: path, fallback: fallback) }
    }

    /// `described` is the setting as its block describes it, before it was settled for the value it has.
    private mutating func addInside(_ field: SiteBlockCatalogue.Field, described: SiteBlockCatalogue.Field, at path: [SiteKey], _ value: CmsJSON?, _ depth: Int) {
        switch field.kind {
        case .group(let fields): add(fields, at: path, depth: depth)
        case .link: add(Self.link, at: path, depth: depth)
        case .typography(let without): add(Self.typography.filter { !without.contains($0.key) }, at: path, depth: depth)
        case .styledText(let multiline, let without):
            add([.init(key: "text", label: "Text", kind: .text(multiline: multiline, code: false, names: nil))], at: path, depth: depth)
            add(Self.typography.filter { !without.contains($0.key) }, at: path + ["typography"], depth: depth)
        case .list(_, let new):
            let list = SiteItemList(field: field, fields: described.fields, new: new, path: path, items: value?.arrayValue ?? [], context: context)
            for (index, item) in list.items.enumerated() {
                put(.item(list, index), list.place(index), depth)
                // The item's own keys too, so one the others don't have is not hidden.
                if !list.arePicked, context.isOpen(list.place(index)) { add(list.fields(item), at: list.place(index), depth: depth + 1) }
            }
            if list.canAdd { put(.newItem(list), path, depth) }
        case .words:
            let list = SiteWordList(label: field.label, words: value?.arrayValue?.map(\.displayString) ?? [], path: path, value: value, context: context)
            for index in list.words.indices { put(.word(list, index), path, depth) }
            put(.newWord(list), path, depth)
        case .pairs:
            let list = SitePairList(label: field.label, pairs: value?.objectValue ?? [:], path: path, value: value, context: context)
            for key in list.pairs.keys.sorted() { put(.pair(list, key), path, depth) }
            put(.newPair(list), path, depth)
        case .choices(let options): tick(options, field, path, value, depth)
        case .columns(let queryKey): tick(context.columns(of: context.props.string(queryKey)).map { .init(value: $0, label: $0) }, field, path, value, depth)
        default: break
        }
    }

    // MARK: A design

    /// Everything a design is made of, further in the more it stands in.
    private mutating func addPieces(of design: CmsJSON?, at path: [SiteKey], _ depth: Int) {
        let pieces = SitePiece.all(in: design, at: path)
        /// The ones that are open and hold others, innermost last: what can be put in each comes after what it holds.
        var holding: [SitePiece] = []
        for piece in pieces {
            while let last = holding.last, !piece.path.starts(with: last.path) { put(.newPiece(last), last.path, depth + last.depth + 1); holding.removeLast() }
            put(.piece(piece), piece.path, depth + piece.depth)
            // Those with words are changed where the words are.
            guard context.isOpen(piece.opens), words(of: piece) == nil else { continue }
            addSettings(of: piece, depth: depth + piece.depth + 1)
            if piece.depth > 0, context.workspace.catalogue.piece(piece.kind)?.holds == true { holding.append(piece) }
        }
        for last in holding.reversed() { put(.newPiece(last), last.path, depth + last.depth + 1) }
        if let whole = pieces.first { put(.newPiece(whole), path, depth) }
    }

    /// Where a piece keeps the words that are listed over all the settings.
    func words(of piece: SitePiece) -> [SiteKey]? {
        ["text", "title", "placeholder", "labelText"].lazy.map { piece.path + [.key($0)] }.first(where: context.listed.contains)
    }

    /// What can be set on a piece: what most people want and what is set, and the rest a press away.
    mutating func addSettings(of piece: SitePiece, without named: Set<String> = [], depth: Int) {
        let fields = context.workspace.catalogue.piece(piece.kind)?.fields.filter { !named.contains($0.key) } ?? []
        // A key that nobody has a name for is still there to be seen.
        // What says that a text has a size of its own is said on its size.
        let known = Set(fields.map(\.key)).union(named).union(SitePiece.nodes).union(["lettering"])
        let own = fields + piece.json.keys.filter { !known.contains($0) }.sorted().map { .init(key: $0, label: SiteFieldShape.words($0), kind: .value(shape: nil)) }
        let asked = context.asked(own.map { SiteAsked(field: $0, path: piece.path + [.key($0.key)]) })
        let isWhole = context.isOpen(piece.path + ["#more"]), quiet = isWhole ? [] : asked.listed.filter(\.field.asking.isQuiet), listed = asked.listed.filter { isWhole || !$0.field.asking.isQuiet }
        for one in listed.filter({ !$0.field.asking.isAdvanced }) + listed.filter(\.field.asking.isAdvanced) { add(one.field, at: one.path, depth: depth) }
        // Peter, 30 December 2026: "how can we tell a blocks property is controlled by the theme ?"
        if listed.contains(where: { if case .colour = $0.field.kind { SiteColourLink(context.value($0.path)?.stringValue).title != nil } else { false } }) {
            put(.note("The theme decides what has this tag. The rest is set here."), piece.path, depth)
        }
        add(asked.waiting + quiet, at: piece.path, depth: depth)
        put(.tools(piece), piece.path, depth)
    }

    private mutating func tick(_ options: [SiteBlockCatalogue.Field.Option], _ field: SiteBlockCatalogue.Field, _ path: [SiteKey], _ value: CmsJSON?, _ depth: Int) {
        let list = SiteTickList(label: field.label, chosen: value?.arrayValue?.compactMap(\.stringValue) ?? [], path: path, context: context)
        if options.isEmpty { put(.nothing("Nothing to choose from yet."), path, depth) }
        for option in options { put(.option(list, option), path, depth) }
    }

    private mutating func put(_ kind: SiteLine.Kind, _ path: [SiteKey], _ depth: Int) { all.append(SiteLine(kind, at: path, depth: depth)) }

    private static let link: [SiteBlockCatalogue.Field] = [
        .init(key: "url", label: "Address", kind: .text(multiline: false, code: false, names: nil)),
        .init(key: "label", label: "Words", kind: .text(multiline: false, code: false, names: nil)),
        .init(key: "target", label: "Opens", kind: .choice([.init(value: "_self", label: "Here"), .init(value: "_blank", label: "New tab")], sideBySide: true)),
    ]

    private static let typography: [SiteBlockCatalogue.Field] = [
        .init(key: "size", label: "Size", kind: .size),
        .init(key: "weight", label: "Weight", kind: .number(min: 100, max: 900, step: 100)),
        .init(key: "color", label: "Colour", kind: .colour),
        .init(key: "textAlign", label: "Align", kind: .choice(["left", "center", "right"].map { .init(value: $0, label: $0.capitalized) }, sideBySide: true)),
        .init(key: "textTransform", label: "Capitals", kind: .choice(["none", "uppercase", "lowercase", "capitalize"].map { .init(value: $0, label: $0.capitalized) }, sideBySide: false)),
        .init(key: "lineHeight", label: "Line height", kind: .size),
        .init(key: "letterSpacing", label: "Letter spacing", kind: .size),
        .init(key: "family", label: "Font", kind: .text(multiline: false, code: false, names: nil)),
    ]
}
#endif
