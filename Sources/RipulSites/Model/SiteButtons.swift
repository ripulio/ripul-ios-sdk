import Foundation
import RipulCmsCore
import RipulCmsUI

/// The buttons there are on a site's pages, as it has them written, each ready to be drawn.
///
/// They are drawn by themselves and not where they are: on a page some wait for a row that nobody has, and others for a day that
/// has gone. A card's are drawn on that card, with nothing else on it.
struct SiteButtons {
    /// One to look for on the drawing.
    struct Button: Equatable, Sendable {
        let home: SiteBlockRef
        let path: [SiteKey]
        let title: String
        /// Where its words are.
        let words: [SiteKey]?
        /// What it goes by on the drawing (`CmsPieceMark`).
        let mark: String
    }

    /// Some that are drawn together: those of one card.
    struct Drawn: Sendable {
        let design: CmsSpecimen
        let buttons: [Button]
    }

    /// All of one page's, down it.
    static func all(on pageId: String, of site: SiteDocument) -> [Drawn] {
        var found = Finder(pageId: pageId)
        if let page = site.page(pageId), let header = page["masthead"]?.objectValue {
            for key in ["body", "trailing"] { found.layout(header[key], at: ["props", .key(key)], in: CmsMasthead.pageBlockId, on: header.string("style") ?? site[["theme", "defaultMasthead"]]?.stringValue ?? "") }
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
        let pageId: String
        var out: [Drawn] = []
        /// The same button in several of a page's designs is one, whatever number of times it is written and whatever each does.
        private var seen: Set<String> = []

        init(pageId: String) { self.pageId = pageId }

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
                var own = SiteButtons.unwaiting(.object(props)).objectValue ?? props
                for key in ["stateQuery", "autoHide", "hideWhenDragGroup"] { own[key] = nil }
                let title = props.string("label") ?? "Button"
                out.append(Drawn(design: .init(home: id, kind: .button(own), row: [:]), buttons: [Button(home: .init(pageId: pageId, blockId: id), path: [], title: title, words: ["props", "label"], mark: "button")]))
            default:
                layouts(in: .object(props), at: ["props"], of: id)
            }
        }

        /// The layouts anywhere in a block's settings. What stands in for them in an older app isn't drawn in this one.
        private mutating func layouts(in value: CmsJSON, at path: [SiteKey], of id: String) {
            switch value {
            case .object(let object):
                if SiteDocument.isBlock(object) { return }
                if object.string("kind").map(CmsPrimitives.kinds.contains) == true { layout(value, at: path, in: id, on: nil); return }
                for (key, inside) in object.sorted(by: { $0.key < $1.key }) where key != "fallback" { layouts(in: inside, at: path + [.key(key)], of: id) }
            case .array(let list):
                for (index, inside) in list.enumerated() { layouts(in: inside, at: path + [.index(index)], of: id) }
            default: break
            }
        }

        mutating func layout(_ tree: CmsJSON?, at path: [SiteKey], in id: String, on header: String?) {
            let nodes = fresh(SiteButtons.nodes(in: tree, at: path), id)
            guard !nodes.isEmpty else { return }
            let stack = SiteButtons.stack(nodes), row = SiteButtons.row(for: stack)
            out.append(Drawn(design: .init(home: name(id, path), kind: header.map { .onHeader(stack, style: $0) } ?? .layout(stack), row: row), buttons: nodes.map { button($0, id) }))
        }

        /// A card, and each of its looks that has buttons of its own.
        private mutating func look(at card: [String: CmsJSON], _ path: [SiteKey], in id: String, _ style: String?) {
            design(card, own: card, path, in: id, style)
            for (index, variant) in (card["variants"]?.arrayValue ?? []).enumerated() {
                guard let own = variant.objectValue else { continue }
                design(card.merging(own) { $1 }, own: own, path + ["variants", .index(index)], in: id, style)
            }
        }

        /// `own` has what is written at the path, and `card` that with the rest of the card.
        private mutating func design(_ card: [String: CmsJSON], own: [String: CmsJSON], _ path: [SiteKey], in id: String, _ style: String?) {
            let nodes = fresh(SiteButtons.nodes(in: own["layout"], at: path + ["layout"]), id)
            var buttons = nodes.map { button($0, id) }, parts: [String: CmsJSON] = [:]
            if !nodes.isEmpty { parts["layout"] = SiteButtons.stack(nodes) }
            // As many as a card shows, in the way that it has them.
            var words = 0, symbols = 0
            let shown = (own["buttons"]?.arrayValue ?? []).enumerated().filter { _, one in
                guard let one = one.objectValue, one.string("label") != nil else { return false }
                if one.string("look") == "icon" { symbols += 1; return symbols <= 6 }
                words += 1
                return words <= 3
            }
            let given = shown.map { SiteButtons.unwaiting($0.element) }
            if !given.isEmpty, seen.insert("\(style ?? "") \(card.string("tone") ?? "") " + SiteButtons.key(SiteButtons.idle(.array(given)))).inserted {
                parts["buttons"] = .array(given)
                for (place, one) in shown.enumerated() {
                    buttons.append(Button(home: .init(pageId: pageId, blockId: id), path: path + ["buttons", .index(one.offset)], title: one.element.objectValue?.string("label") ?? "", words: path + ["buttons", .index(one.offset), "label"], mark: "button.\(place)"))
                }
            }
            if let accessory = own.object("accessory"), accessory.string("look") != nil || accessory.string("textLook") != nil, let label = accessory.string("label") {
                parts["accessory"] = SiteButtons.unwaiting(.object(accessory))
                buttons.append(Button(home: .init(pageId: pageId, blockId: id), path: path + ["accessory"], title: label, words: path + ["accessory", "label"], mark: "accessory"))
            }
            guard !buttons.isEmpty else { return }
            for key in ["tone", "buttonLayout"] { parts[key] = card[key] }
            parts["id"] = .string(name(id, path))
            out.append(Drawn(design: .init(home: name(id, path), kind: .card(parts, style: style), row: SiteButtons.row(for: .object(parts))), buttons: buttons))
        }

        private func name(_ id: String, _ path: [SiteKey]) -> String { id + "/" + SiteForm.written(path) }
        private func button(_ node: Node, _ id: String) -> Button { Button(home: .init(pageId: pageId, blockId: id), path: node.path, title: node.title, words: node.words, mark: SiteForm.written(node.path)) }
        private mutating func fresh(_ nodes: [Node], _ id: String) -> [Node] { nodes.filter { seen.insert(SiteButtons.key(SiteButtons.idle($0.json))).inserted } }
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

    // MARK: - Which of a layout's things are buttons

    struct Node { let path: [SiteKey], json: CmsJSON, title: String, words: [SiteKey]? }

    private static let acts = ["tap", "hold", "choice", "menu"]

    /// Those in a layout, down it. What is in one is a part of it.
    static func nodes(in tree: CmsJSON?, at path: [SiteKey]) -> [Node] {
        guard let node = tree?.objectValue else { return [] }
        if acts.contains(where: { node[$0] != nil && node[$0] != .null }) {
            return face(of: node).map { [Node(path: path, json: alone(node), title: $0.title, words: $0.words.map { path + $0 })] } ?? []
        }
        return ["children", "child", "empty"].flatMap { key -> [Node] in
            guard let inside = node[key] else { return [] }
            return inside.arrayValue.map { list in list.enumerated().flatMap { nodes(in: $1, at: path + [.key(key), .index($0)]) } } ?? nodes(in: inside, at: path + [.key(key)])
        }
    }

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

    /// What a button says, or nil for a thing to press that is none: a line of a list, which says more than one thing or points on to
    /// what it opens, a tile, a picture.
    private static func face(of node: [String: CmsJSON]) -> (title: String, words: [SiteKey]?)? {
        var face = Face()
        face.add(node.filter { $0.key != "when" }, waits: false)
        let always = face.texts.filter { !$0.waits }, isOnGround = node["background"] != nil || node["border"] != nil || node.string("surface") == "glass"
        guard !face.hasOther, always.count + (face.texts.count > always.count ? 1 : 0) <= 1 else { return nil }
        if face.texts.isEmpty { return face.symbols.count == 1 ? (face.called ?? spoken(face.symbols[0]), nil) : nil }
        if !isOnGround, face.symbols.contains(where: { $0.hasPrefix("chevron") || $0.hasPrefix("circle") || $0.hasPrefix("checkmark") }) { return nil }
        return chosen(face.texts).map { (SiteTemplate($0.words).plain(SiteFieldShape.words), $0.at) }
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

    private static func stack(_ nodes: [Node]) -> CmsJSON {
        .object(["kind": .string("stack"), "gap": .string("lg"), "width": .string("fill"), "children": .array(nodes.map { node in
            var json = node.json.objectValue ?? [:]
            json[CmsPrimitives.markKey] = .string(SiteForm.written(node.path))
            return .object(json)
        })])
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
