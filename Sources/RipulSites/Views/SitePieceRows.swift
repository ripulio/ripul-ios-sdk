#if os(iOS)
import SwiftUI
import RipulCmsUI

/// The things a design is made of: a line each, with its settings under it, and what can be done with it.
extension SiteSettingsRows {
    mutating func add(_ piece: SitePiece, _ line: SiteLine) {
        let context = context, memory = memory, workspace = context.workspace, kind = workspace.catalogue.piece(piece.kind)
        let values = fillings.at(piece.path).values, name = SitePiece.name(of: piece.json, workspace.catalogue), says = piece.says(values.label)
        let words = SiteLines(context).words(of: piece), isOpen = words == nil && context.isOpen(piece.opens)
        // A symbol is shown by itself.
        let own = piece.kind == "icon" ? piece.json.string("sf").flatMap { $0.contains("{") ? nil : $0 } : nil
        put(line.id, "piece", says ?? name, depth: line.depth, [
            "sf": .string(own ?? kind?.symbol ?? "square"), "shown": .string(says == nil ? "" : name), "rule": .string(SiteCondition(piece.json["when"]).map { rule($0, values) } ?? ""),
            "turn": .number(isOpen ? 90 : 0), "says": .string(isOpen ? "Open" : "Closed"), "testId": .string("Sites.piece.\(says ?? name)"),
        ]) { _, _ in
            guard let words else { return withAnimation(.snappy) { context.toggle(piece.opens) } }
            // Its words are over all this, with its settings under them.
            context.open.wrappedValue.insert(piece.opens)
            workspace.look(at: words)
        }
    }

    /// "when “Has rules” is yes".
    func rule(_ condition: SiteCondition, _ values: SiteValues) -> String { "when " + condition.words(value: values.label, list: context.workspace.title(ofQuery:)) }

    /// What can be done with a piece: it moves among those it stands beside.
    mutating func addTools(for piece: SitePiece, _ line: SiteLine) {
        let context = context, memory = memory, list = Array(piece.path.dropLast()), name = SitePiece.name(of: piece.json, context.workspace.catalogue)
        guard case .index(let index)? = piece.path.last, let all = context.value(list)?.arrayValue else { return }
        // Among things that stand side by side, the one before is on its left.
        let isBeside = ["row", "scroll"].contains(context.value(Array(list.dropLast()))?.objectValue?.string("kind"))
        put(line.id, "tools", name, depth: line.depth, ["canUp": Self.yes(index > 0), "canDown": Self.yes(index < all.count - 1), "testId": .string("Sites.tools")].merging(Self.ways(isBeside: isBeside)) { $1 }) { what, _ in
            var next = all, place: Int?
            switch what {
            case "up" where index > 0: next.swapAt(index, index - 1); place = index - 1
            case "down" where index < all.count - 1: next.swapAt(index, index + 1); place = index + 1
            case "duplicate": next.insert(SiteDocument.freshPiece(all[index]), at: index + 1); place = index + 1
            case "remove": next.remove(at: index)
            default: return
            }
            memory.moved(under: list, opening: place.map { list + [.index($0), "#"] })
            context.set(list, to: .array(next), name: "\(what == "remove" ? "Delete" : what == "duplicate" ? "Copy" : "Move") \(name)")
            context.workspace.look(at: nil)
        }
    }

    /// What going before and after is called.
    static func ways(isBeside: Bool) -> [String: CmsJSON] {
        ["before": .string(isBeside ? "Left" : "Up"), "after": .string(isBeside ? "Right" : "Down"), "beforeSf": .string(isBeside ? "arrow.left" : "arrow.up"), "afterSf": .string(isBeside ? "arrow.right" : "arrow.down"),
         "beforeMaterial": .string(isBeside ? "arrow_back" : "arrow_upward"), "afterMaterial": .string(isBeside ? "arrow_forward" : "arrow_downward")]
    }

    /// Another in the design, after the rest of what `piece` holds.
    mutating func addNew(into piece: SitePiece, _ line: SiteLine) {
        let context = context, memory = memory, key = Self.key(memory, section, line.id), list = piece.path + ["children"]
        let kinds = context.workspace.catalogue.pieces.filter { $0.starts != nil }
        guard let holder = context.workspace.catalogue.piece(piece.kind), holder.holds else { return }
        if piece.depth > 0 { put(line.id + "?", "nothing", "Put in “\(holder.label)”:", depth: line.depth) }
        put(line.id, "adds", "Add", depth: line.depth, ["options": .array(kinds.map { kind in
            .object(["key": .string(key), "id": .string(kind.type), "label": .string(kind.label), "name": .string("Add \(kind.label)")])
        })]) { _, to in
            guard let kind = kinds.first(where: { $0.type == to }), let starts = kind.starts else { return }
            let now = context.value(list)?.arrayValue ?? [], place = list + [.index(now.count)]
            memory.moved(under: list, opening: place + ["#"])
            context.set(list, to: .array(now + [.object(starts)]), name: "Add \(kind.label)")
            context.workspace.look(at: starts["text"] == nil ? nil : place + ["text"])
        }
    }

    /// The settings of a text's own piece, under its words.
    mutating func addLook(of phrase: SitePhrase) {
        guard let home = SitePiece.path(holding: phrase.path), context.isOpen(home + ["#"]), let node = context.value(home)?.objectValue, let kind = node.string("kind"), case .key(let words)? = phrase.path.last else { return }
        var lines = SiteLines(context)
        // What it stands in may be shown only sometimes, and it with that.
        for rule in phrase.rules where rule.path.dropLast() != home[...] {
            let holder = context.value(Array(rule.path.dropLast()))?.objectValue?.string("kind")
            lines.add(.init(key: "when", label: holder == "row" ? "Its line is shown" : "What it’s in is shown", kind: .condition(anyList: false)), at: rule.path, depth: 1)
        }
        lines.addSettings(of: SitePiece(path: home, kind: kind, json: node, depth: 0), without: [words], depth: 1)
        add(lines.all)
    }
}

extension SiteSettingsMemory {
    /// Things were put in another order: what is known of them by their places is known no more.
    func moved(under list: [SiteKey], opening place: [SiteKey]?) {
        (found, long, places, kinds) = ([:], [:], [:], [:])
        (choosing, typing) = (nil, nil)
        open = open.filter { !($0.starts(with: list) && $0.count > list.count) }.union(place.map { [$0] } ?? [])
    }
}

extension SiteWorkspace {
    /// These words are what is being looked at, as if they had been tapped on the page. Nil: what was seen there has changed.
    func look(at words: [SiteKey]?) {
        guard let ref = editor.selection else { return }
        var next = seen ?? SiteSeen(block: ref, part: editor.item?.part)
        if words == nil { next.phrases = [] }
        next.touched = words
        seen = next
    }
}

extension SiteDocument {
    /// A copy that is another thing: two in one place may not go by one name.
    static func freshPiece(_ piece: CmsJSON) -> CmsJSON {
        guard var node = piece.objectValue else { return piece }
        node["id"] = nil
        return .object(node)
    }
}
#endif
