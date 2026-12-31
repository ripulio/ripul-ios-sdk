import Foundation
import RipulCmsCore
import RipulCmsUI

/// Every piece of a site's pages, as it has them written, with what is so of each, and ready to be drawn.
///
/// They are drawn by themselves and not where they are: on a page some wait for a row that nobody has, and others for a day that
/// has gone. A card's are drawn on that card, with nothing else on it.
struct SitePieces {
    /// What pieces are drawn on.
    struct Design: Sendable {
        enum Kind: Sendable {
            /// A card: how it is, without what is on it.
            case card([String: CmsJSON], style: String?)
            case layout, onHeader(style: String)
            /// None: a page's button is a block.
            case alone
        }
        let home: String, kind: Kind
    }

    struct Piece: Sendable {
        enum Draw: Sendable {
            /// A part of a layout, on what is under it there.
            case node(CmsJSON, on: CmsJSON?)
            /// One of a card's own.
            case button(CmsJSON), accessory(CmsJSON), line(String, CmsJSON)
            /// All of a card.
            case card([String: CmsJSON])
            /// A page's button.
            case block([String: CmsJSON])
        }
        let home: SiteBlockRef
        let path: [SiteKey]
        let title: String
        /// Where its own words are, for one that has some.
        let words: [SiteKey]?
        let facts: SiteFacts
        let design: Design
        let draw: Draw
        /// Where else it is written on the page, just the same.
        var twins: [String] = []
        var id: String { home.blockId + "/" + SiteForm.written(path) }
        func with(_ more: [SiteFact]) -> Piece { Piece(home: home, path: path, title: title, words: words, facts: facts.with(more), design: design, draw: draw, twins: twins) }
    }

    /// All of one page's, down it.
    static func all(on pageId: String, of site: SiteDocument, _ catalogue: SiteBlockCatalogue = SiteBlockCatalogue(types: [])) -> [Piece] {
        let page = site.page(pageId)
        var found = Finder(pageId: pageId, place: SiteFact(key: SiteFact.Key.place, label: "Page", id: pageId, shown: page?.string("title") ?? page?.string("slug") ?? ""), catalogue: catalogue)
        if let header = page?["masthead"]?.objectValue {
            for key in ["body", "trailing"] { found.layout(header[key], at: ["props", .key(key)], in: CmsMasthead.pageBlockId, .onHeader(style: header.string("style") ?? site[["theme", "defaultMasthead"]]?.stringValue ?? "")) }
        }
        site.walk(pageId) { _, blocks in
            for block in blocks.lazy.compactMap(\.objectValue) where block.bool("hidden") != true { found.look(in: block) }
            return true
        }
        return found.out
    }

    /// How round a site has anything: by the names a layout has for it, and by the numbers of its own card styles.
    static func corners(of site: SiteDocument) -> Set<Int> {
        let own = (site[["theme", "cardStyles"]]?.objectValue ?? [:]).values.compactMap { $0[["buttons", "cornerRadius"]]?.doubleValue }
        return Set((Array(CmsPrimitives.radii.values) + own).filter { $0 > 0 && $0 < 100 }.map { Int($0) })
    }

    // MARK: - Where they are

    private struct Finder {
        let pageId: String, place: SiteFact, catalogue: SiteBlockCatalogue
        var out: [Piece] = []
        /// The same piece in several of a page's designs is one, whatever number of times it is written and whatever each does.
        private var seen: [String: Int] = [:]

        init(pageId: String, place: SiteFact, catalogue: SiteBlockCatalogue) { (self.pageId, self.place, self.catalogue) = (pageId, place, catalogue) }

        mutating func look(in block: [String: CmsJSON]) {
            guard let id = block.string("id"), let props = block.object("props") else { return }
            switch block.string("type") {
            case "cards":
                for (index, item) in (props["items"]?.arrayValue ?? []).enumerated() {
                    let home: [SiteKey] = ["props", "items", .index(index)]
                    if let card = item[["card"]]?.objectValue { look(at: card, home + ["card"], in: id, props.string("cardStyle")) }
                    if let card = item[["rows", "card"]]?.objectValue { look(at: card, home + ["rows", "card"], in: id, props.string("cardStyle")) }
                    for (kind, card) in (item[["rows", "cardsBy", "cards"]]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                        if let card = card.objectValue { look(at: card, home + ["rows", "cardsBy", "cards", .key(kind)], in: id, props.string("cardStyle")) }
                    }
                }
            case "actionButton":
                // One in the bar at the top is iOS's own.
                guard props.string("placement") != "toolbar" else { return }
                var own = SitePieces.unwaiting(.object(props)).objectValue ?? props
                for key in ["stateQuery", "autoHide", "hideWhenDragGroup"] { own[key] = nil }
                add(id, [], props.string("label") ?? "Button", ["props", "label"], SitePieces.button, Design(home: id, kind: .alone), .block(own))
            default:
                layouts(in: .object(props), at: ["props"], of: id)
            }
        }

        /// Whether this is the first of it on the page. Where the others are is kept with that.
        private mutating func isNew(_ what: String, _ id: String, _ path: [SiteKey]) -> Bool {
            guard let first = seen[what] else { seen[what] = out.count; return true }
            if out.indices.contains(first) { out[first].twins.append(id + "/" + SiteForm.written(path)) }
            return false
        }

        private mutating func add(_ id: String, _ path: [SiteKey], _ title: String, _ words: [SiteKey]?, _ facts: [SiteFact], _ design: Design, _ draw: Piece.Draw) {
            out.append(Piece(home: .init(pageId: pageId, blockId: id), path: path, title: title, words: words, facts: SiteFacts(facts + [place]), design: design, draw: draw))
        }

        /// The layouts anywhere in a block's settings. What stands in for them in an older app isn't drawn in this one.
        private mutating func layouts(in value: CmsJSON, at path: [SiteKey], of id: String) {
            switch value {
            case .object(let object):
                if SiteDocument.isBlock(object) { return }
                if object.string("kind").map(CmsPrimitives.kinds.contains) == true { layout(value, at: path, in: id, .layout); return }
                for (key, inside) in object.sorted(by: { $0.key < $1.key }) where key != "fallback" { layouts(in: inside, at: path + [.key(key)], of: id) }
            case .array(let list):
                for (index, inside) in list.enumerated() { layouts(in: inside, at: path + [.index(index)], of: id) }
            default: break
            }
        }

        mutating func layout(_ tree: CmsJSON?, at path: [SiteKey], in id: String, _ kind: Design.Kind) {
            nodes(in: tree, at: path, id, Design(home: id + "/" + SiteForm.written(path), kind: kind), on: nil, isInside: false)
        }

        /// What is in a layout, down it. `ground` is what is under it there, and `isInside` that a press anywhere on it is something else's.
        private mutating func nodes(in tree: CmsJSON?, at path: [SiteKey], _ id: String, _ design: Design, on ground: CmsJSON?, isInside: Bool) {
            guard let node = tree?.objectValue, let kind = node.string("kind") else { return }
            let isPressed = acts.contains { node[$0] != nil && node[$0] != .null }, hasGround = node["background"] != nil || node["border"] != nil || node.string("surface") == "glass"
            if isPressed || hasGround || !SitePieces.unseen.contains(kind) {
                let face = SitePieces.face(of: node), json = isPressed ? SitePieces.alone(node) : SitePieces.plain(node)
                if isNew("\(isPressed) \(isInside) " + SitePieces.key(SitePieces.idle(.array([json, ground ?? .null]))), id, path) {
                    var facts = [SitePieces.kind(kind, catalogue.piece(kind)?.label), SitePieces.pressed(isPressed ? "yes" : isInside ? "inside" : "no")]
                    if isPressed { facts += [SitePieces.says(face.says), SitePieces.line(face.isLine)] }
                    add(id, path, isPressed ? face.title : SitePieces.title(of: node, kind, face.title, catalogue), isPressed ? face.words.map { path + $0 } : node["text"] != nil ? path + ["text"] : nil,
                        facts + SitePieces.settings(of: node, catalogue.piece(kind)), design, .node(json, on: ground))
                }
            }
            let under = hasGround ? SitePieces.ground(node) : ground
            for key in ["children", "child", "empty"] {
                guard let inside = node[key] else { continue }
                if let list = inside.arrayValue { for (index, one) in list.enumerated() { nodes(in: one, at: path + [.key(key), .index(index)], id, design, on: under, isInside: isInside || isPressed) } } else { nodes(in: inside, at: path + [.key(key)], id, design, on: under, isInside: isInside || isPressed) }
            }
        }

        /// A card, and each of its looks with what it has of its own.
        private mutating func look(at card: [String: CmsJSON], _ path: [SiteKey], in id: String, _ style: String?) {
            design(card, own: card, path, in: id, style)
            for (index, variant) in (card["variants"]?.arrayValue ?? []).enumerated() {
                guard let own = variant.objectValue else { continue }
                design(card.merging(own) { $1 }, own: own, path + ["variants", .index(index)], in: id, style)
            }
        }

        /// `own` has what is written at the path, and `card` that with the rest of the card.
        private mutating func design(_ card: [String: CmsJSON], own: [String: CmsJSON], _ path: [SiteKey], in id: String, _ style: String?) {
            let home = id + "/" + SiteForm.written(path)
            var base: [String: CmsJSON] = ["id": .string(home)]
            for key in ["tone", "buttonLayout"] { base[key] = card[key] }
            let design = Design(home: home, kind: .card(base, style: style)), look = "\(style ?? "") \(card.string("tone") ?? "") "
            var whole = card
            for key in ["variants", "swipe", "from", "until", "query"] { whole[key] = nil }
            whole["id"] = .string(home + "#card")
            if own["layout"] != nil || own["title"] != nil || own["tone"] != nil, let json = SitePieces.unwaiting(.object(whole)).objectValue, isNew(look + SitePieces.key(SitePieces.idle(.object(json))), id, path) {
                let pressed = SitePieces.pressed(card["tap"] == nil ? "no" : "yes")
                add(id, path, SiteItem(SitePart(path: ["card"]), in: ["card": .object(["card": .object(card)])]).map { SiteTemplate($0.title).plain(SiteFieldShape.words) } ?? "Card", nil,
                    [SitePieces.kind("card", "Card"), pressed, SitePieces.says("more"), SitePieces.line(false), SiteFact(key: SiteFact.Key.setting("cardStyle"), label: "Card style", id: style ?? "", shown: style.map(SiteFieldShape.words) ?? "The site’s usual one")], design, .card(json))
            }
            if own["layout"] == nil {
                for key in ["eyebrow", "title", "body", "value"] {
                    guard let line = own[key], let words = line.stringValue ?? line.objectValue?.string("text"), !words.isEmpty, isNew(look + key + words, id, path + [.key(key)]) else { continue }
                    add(id, path + [.key(key)], SiteTemplate(words).plain(SiteFieldShape.words), line.stringValue == nil ? path + [.key(key), "text"] : path + [.key(key)],
                        [SitePieces.kind("text", "Text"), SitePieces.pressed(card["tap"] == nil ? "no" : "inside"), SiteFact(key: SiteFact.Key.setting("part"), label: "Part of its card", id: key, shown: SiteFieldShape.words(key))], design, .line(key, line))
                }
            }
            nodes(in: own["layout"], at: path + ["layout"], id, design, on: nil, isInside: false)
            // As many as a card shows, in the way that it has them.
            var words = 0, symbols = 0
            let shown = (own["buttons"]?.arrayValue ?? []).enumerated().filter { _, one in
                guard let one = one.objectValue, one.string("label") != nil else { return false }
                if one.string("look") == "icon" { symbols += 1; return symbols <= 6 }
                words += 1
                return words <= 3
            }
            let given = shown.map { SitePieces.unwaiting($0.element) }
            if !given.isEmpty, isNew(look + SitePieces.key(SitePieces.idle(.array(given))), id, path + ["buttons", .index(shown.first?.offset ?? 0)]) {
                for (one, json) in zip(shown, given) {
                    let place = path + ["buttons", .index(one.offset)]
                    add(id, place, one.element.objectValue?.string("label") ?? "", place + ["label"], SitePieces.button + [SitePieces.setting("look", "Style", one.element.objectValue?["look"] ?? .string("filled"), nil)], design, .button(json))
                }
            }
            if let accessory = own.object("accessory"), accessory.string("look") != nil, let label = accessory.string("label") {
                add(id, path + ["accessory"], label, path + ["accessory", "label"], SitePieces.button, design, .accessory(SitePieces.unwaiting(.object(accessory))))
            }
        }
    }

    /// Only what it looks like, and nothing of what it does.
    private static func idle(_ json: CmsJSON) -> CmsJSON {
        switch json {
        case .object(let object): .object(object.filter { !(acts + ["open", "run", "inputs", "id", "testId", "pending", "needs", "show", "tell", "form"]).contains($0.key) }.mapValues(idle))
        case .array(let list): .array(list.map(idle))
        default: json
        }
    }

    private static func key(_ json: CmsJSON) -> String {
        switch json {
        case .object(let object): "{" + object.sorted { $0.key < $1.key }.map { "\($0.key):\(key($0.value))" }.joined(separator: ",") + "}"
        case .array(let list): "[" + list.map(key).joined(separator: ",") + "]"
        default: "\(json)"
        }
    }

    // MARK: - What is so of them

    private static let acts = ["tap", "hold", "choice", "menu"]
    /// Kinds that only hold others, or show nothing by themselves.
    private static let unseen: Set<String> = ["row", "stack", "grid", "overlay", "scroll", "fits", "repeat", "spacer", "divider", "spinner", "loading"]

    static func kind(_ id: String, _ label: String?) -> SiteFact { SiteFact(key: SiteFact.Key.kind, label: "It is", id: id, shown: label ?? SiteFieldShape.words(id)) }
    static func pressed(_ way: String) -> SiteFact { SiteFact(key: SiteFact.Key.pressed, label: "Can be pressed", id: way, shown: ["yes": "Yes", "no": "No"][way] ?? "With what it is in") }
    static func says(_ way: String) -> SiteFact { SiteFact(key: SiteFact.Key.says, label: "Says", id: way, shown: ["one": "One thing", "symbol": "Nothing, but has a symbol"][way] ?? "Several things") }
    static func line(_ isSo: Bool) -> SiteFact { let way = SiteFact.yes(isSo); return SiteFact(key: SiteFact.Key.line, label: "A line of a list", id: way.id, shown: way.shown) }
    /// Of a button that is made as one.
    static let button = [kind("button", "Button"), pressed("yes"), says("one"), line(false)]

    /// Each setting that it has, by the name the editor has for it. One that is added to the editor's list is here from then on.
    private static func settings(of node: [String: CmsJSON], _ piece: SiteBlockCatalogue.Piece?) -> [SiteFact] {
        let fields = Dictionary((piece?.fields ?? []).map { ($0.key, $0) }) { first, _ in first }
        let colours = ["color", "background", "border", "fill"].compactMap { node.string($0) }.map { SiteColourLink($0) }, isOurs = SiteFact.yes(!colours.contains(.fixed))
        let own = colours.isEmpty ? [] : [SiteFact(key: "themed", label: "Colours from the theme", id: isOurs.id, shown: isOurs.shown, said: isOurs.id == "no" ? "a colour of its own" : "the theme’s colours")]
        return own + node.keys.sorted().filter { !["kind", "children", "child", "empty", "fallback", "id", "testId", "text", "label"].contains($0) }.compactMap { key in node[key].map { setting(key, fields[key]?.label, $0, fields[key]) } }
    }

    static func setting(_ key: String, _ label: String?, _ value: CmsJSON, _ field: SiteBlockCatalogue.Field?) -> SiteFact {
        var shown = value.stringValue ?? value.doubleValue.map { $0.formatted(.number.grouping(.never)) } ?? value.boolValue.map { $0 ? "Yes" : "No" } ?? "Set", label = label ?? SiteFieldShape.words(key)
        if case .choice(let options, _)? = field?.kind, let own = options.first(where: { $0.value == shown }) { shown = own.label }
        if ["color", "background", "border", "fill"].contains(key), let name = SiteColourLink(value.stringValue).title { (shown, label) = (name, label + " by name") }
        return SiteFact(key: SiteFact.Key.setting(key), label: label, id: value.stringValue ?? value.doubleValue.map { $0.formatted(.number.grouping(.never)) } ?? value.boolValue.map { $0 ? "true" : "false" } ?? self.key(value), shown: shown, said: "\(label.lowercased()) \(shown.lowercased())")
    }

    private static func title(of node: [String: CmsJSON], _ kind: String, _ said: String, _ catalogue: SiteBlockCatalogue) -> String {
        if let words = node.string("text") ?? node.string("title"), !words.isEmpty { return SiteTemplate(words).plain(SiteFieldShape.words) }
        if kind == "icon" { return node.string("label") ?? spoken(node.string("sf") ?? node.string("material") ?? "") }
        return node.string("label") ?? (unseen.contains(kind) && said != "Nothing in words" ? said : catalogue.piece(kind)?.label ?? SiteFieldShape.words(kind))
    }

    /// Only what others stand on.
    private static func ground(_ node: [String: CmsJSON]) -> CmsJSON {
        .object(["background", "backgroundOpacity", "border", "borderWidth", "borderOpacity", "radius", "surface"].reduce(into: ["kind": .string("stack"), "width": .string("fill"), "padding": .string("md")]) { $0[$1] = node[$1] })
    }

    /// As it is when it is there.
    private static func plain(_ node: [String: CmsJSON]) -> CmsJSON { unwaiting(.object(node.filter { !["place", "id"].contains($0.key) })) }

    /// What is on something that can be pressed.
    private struct Face {
        /// Its texts, and whether each is there only now and then.
        var texts: [(words: String, at: [SiteKey], waits: Bool)] = [], symbols: [String] = [], called: String?, hasOther = false

        mutating func add(_ node: [String: CmsJSON], at path: [SiteKey] = [], waits: Bool) {
            let waits = waits || node["when"] != nil
            called = called ?? node.string("label")
            switch node.string("kind") {
            case "text": texts.append((node.string("text") ?? "", path + ["text"], waits))
            case "icon": symbols.append(node.string("sf") ?? node.string("material") ?? "")
            case "row", "stack", "overlay", "grid":
                for (index, child) in (node["children"]?.arrayValue ?? []).enumerated() { if let child = child.objectValue { add(child, at: path + ["children", .index(index)], waits: waits) } }
            case "spacer", "spinner": break
            default: hasOther = true
            }
        }
    }

    /// What something to press says: one thing, a symbol, or more; and whether it is a line of a list, which points on to what it opens.
    private static func face(of node: [String: CmsJSON]) -> (says: String, isLine: Bool, title: String, words: [SiteKey]?) {
        var face = Face()
        face.add(node.filter { $0.key != "when" }, waits: false)
        let always = face.texts.filter { !$0.waits }, isOnGround = node["background"] != nil || node["border"] != nil || node.string("surface") == "glass"
        let isLine = !isOnGround && face.symbols.contains { $0.hasPrefix("chevron") || $0.hasPrefix("circle") || $0.hasPrefix("checkmark") }
        let one = chosen(face.texts).map { (SiteTemplate($0.words).plain(SiteFieldShape.words), $0.at) }
        let isOne = !face.hasOther && always.count + (face.texts.count > always.count ? 1 : 0) <= 1
        if isOne, face.texts.isEmpty, face.symbols.count == 1 { return ("symbol", false, face.called ?? spoken(face.symbols[0]), nil) }
        return (isOne && one != nil ? "one" : "more", isLine, one?.0 ?? face.called ?? "Nothing in words", one?.1)
    }

    /// Of several that take turns, the one with the most words of its own.
    private static func chosen(_ texts: [(words: String, at: [SiteKey], waits: Bool)]) -> (words: String, at: [SiteKey], waits: Bool)? {
        func own(_ text: String) -> Int { SiteTemplate(text).pieces.reduce(0) { if case .words(let words) = $1 { $0 + words.count } else { $0 } } }
        return texts.first { !$0.waits } ?? texts.enumerated().max { (own($0.element.words), $1.offset) < (own($1.element.words), $0.offset) }?.element
    }

    private static func spoken(_ symbol: String) -> String { SiteFieldShape.words(symbol.replacing(".fill", with: "").replacing(".", with: "_")) }

    /// It as it is when it can be pressed, whatever it waits for, with one of what takes turns on it.
    private static func alone(_ node: [String: CmsJSON]) -> CmsJSON {
        var face = Face()
        face.add(node.filter { $0.key != "when" }, waits: false)
        let kept = chosen(face.texts)?.words
        func visit(_ node: [String: CmsJSON]) -> [String: CmsJSON] {
            var out = node
            if let children = node["children"]?.arrayValue {
                out["children"] = .array(children.filter { child in
                    guard let child = child.objectValue, child["when"] != nil else { return true }
                    return child.string("kind") == "text" ? child.string("text") == kept : child.string("kind") != "spinner"
                }.map { $0.objectValue.map { .object(visit($0)) } ?? $0 })
            }
            return out
        }
        var own = visit(node)
        // Where it stands in what it is in, and nothing of how it looks.
        for key in ["place", "id"] { own[key] = nil }
        return unwaiting(.object(own))
    }

    /// With nothing to wait for, and nothing turned off.
    static func unwaiting(_ json: CmsJSON) -> CmsJSON {
        switch json {
        case .object(let object): .object(object.filter { !["when", "visibleWhen", "disabled", "disabledColumn", "opacityExpr", "redacted"].contains($0.key) }.mapValues(unwaiting))
        case .array(let list): .array(list.map(unwaiting))
        default: json
        }
    }

    // MARK: - Drawn

    /// These ready to be drawn, those of one design together, and what each goes by on the drawing (`CmsPieceMark`).
    static func specimens(of pieces: [Piece]) -> [(specimen: CmsSpecimen, marks: [(piece: Piece, mark: String)])] {
        var out: [(specimen: CmsSpecimen, marks: [(piece: Piece, mark: String)])] = []
        func add(_ home: String, _ kind: CmsSpecimen.Kind, _ design: CmsJSON, _ marks: [(piece: Piece, mark: String)]) { out.append((CmsSpecimen(home: home, kind: kind, row: row(for: design)), marks)) }
        var at = pieces.startIndex
        while at < pieces.endIndex {
            let design = pieces[at].design, own = pieces[at...].prefix { $0.design.home == design.home }
            at = own.endIndex
            var nodes: [CmsJSON] = [], marks: [(piece: Piece, mark: String)] = [], parts: [String: CmsJSON] = [:], buttons: [CmsJSON] = []
            for piece in own {
                let mark = SiteForm.written(piece.path)
                switch piece.draw {
                case .node(let json, let ground):
                    var node = json.objectValue ?? [:]
                    node[CmsPrimitives.markKey] = .string(mark)
                    var under = ground?.objectValue
                    under?["children"] = .array([.object(node)])
                    nodes.append(.object(under ?? node))
                    marks.append((piece, mark))
                case .button(let json): marks.append((piece, "button.\(buttons.count)")); buttons.append(json)
                case .accessory(let json): parts["accessory"] = json; marks.append((piece, "accessory"))
                case .line(let key, let json): parts[key] = json; marks.append((piece, "line.\(key)"))
                case .card(let json): if case .card(_, let style) = design.kind { add(design.home + "#card", .card(json, style: style), .object(json), [(piece, "card")]) }
                case .block(let props): add(design.home, .button(props), .null, [(piece, "button")])
                }
            }
            // No more in one layout than are drawn of it.
            let whole = nodes.isEmpty ? [nil] : stride(from: 0, to: nodes.count, by: 40).map { Optional(CmsJSON.object(["kind": .string("stack"), "gap": .string("lg"), "width": .string("fill"), "children": .array(Array(nodes[$0..<min($0 + 40, nodes.count)]))])) }
            let inLayout = marks.filter { if case .node = $0.piece.draw { true } else { false } }, others = marks.filter { if case .node = $0.piece.draw { false } else { true } }
            for (index, layout) in whole.enumerated() {
                let some = layout == nil ? [] : Array(inLayout[(index * 40)..<min(index * 40 + 40, inLayout.count)]), home = design.home + (index == 0 ? "" : "#\(index)")
                switch design.kind {
                case .card(let base, let style):
                    // A layout stands in place of a card's own lines, and its buttons are under either.
                    var card = base.merging(index == 0 ? parts : [:]) { $1 }
                    if let layout { card["layout"] = layout }
                    if index == 0, !buttons.isEmpty { card["buttons"] = .array(buttons) }
                    let all = some + (index == 0 ? others : [])
                    if !all.isEmpty { add(home, .card(card, style: style), .object(card), all) }
                case .layout: if let layout { add(home, .layout(layout), layout, some) }
                case .onHeader(let style): if let layout { add(home, .onHeader(layout, style: style), layout, some) }
                case .alone: break
                }
            }
        }
        return out
    }

    // MARK: - Something in it

    /// A row with something in each value that the design has: what the value is called, or for a colour or a symbol, one.
    static func row(for design: CmsJSON) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        func visit(_ value: CmsJSON, _ key: String) {
            switch value {
            case .string(let text):
                for one in SiteTemplate(text).values where out[one.name] == nil || key == "text" || key == "label" {
                    out[one.name] = switch key {
                    case "color", "background", "border", "fill", "textColor": .string("primary")
                    case "sf": .string("star.fill")
                    case "material": .string("star")
                    default: one.format == nil ? .string(SiteFieldShape.words(one.name.split(separator: ".").last.map(String.init) ?? one.name)) : .number(12)
                    }
                }
            // What it does once it is pressed isn't drawn.
            case .object(let object): for (key, inside) in object where !["tap", "hold", "choice", "menu", "open", "inputs"].contains(key) { visit(inside, key) }
            case .array(let list): for inside in list { visit(inside, key) }
            default: break
            }
        }
        visit(design, "")
        return out
    }
}
