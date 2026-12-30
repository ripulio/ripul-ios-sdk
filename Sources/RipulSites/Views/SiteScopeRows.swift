#if os(iOS)
import SwiftUI
import RipulCmsUI

/// What a change reaches. A card may be one of many that a list draws with the same design, and looks like one by itself:
/// tapped, it is one card that is outlined, with that card's name in the boxes.
extension SiteSettingsRows {
    mutating func addScope(of item: SiteItem) {
        let context = context, memory = memory, workspace = context.workspace, editor = workspace.editor, ref = context.ref
        if let query = item.query {
            let kinds = item.kinds
            func label(_ kind: String) -> String { SiteFieldShape.words(kind) }
            func count(_ kind: String?) -> Int? { context.onPage.count(of: item, kind) }
            let column = SiteValues(rows: workspace.rows(of: query) ?? []).label(kinds?.column ?? "")

            let (title, says): (String, String) = switch count(item.part.kind) {
            case nil: ("One design for every card in this list", "What you change here changes on all of them.")
            case 0?: ("No card uses this design now", (kinds == nil ? "There is nothing in the list to show." : "A card gets it when its \(column) is \(label(item.part.kind ?? "").lowercased()).")
                + (workspace.example(of: item, in: ref).map { " It’s on the phone with \($0)’s details, so you can change it." } ?? ""))
            case 1?: ("A design, with one card now", "What you change here changes on every card that uses it.")
            case let many?: ("One design for \(many) cards", "What you change here changes on all of them.")
            }
            put("scope", "scope", title, ["shown": .string(says), "testId": .string("Sites.scope"), "sf": .string(count(item.part.kind) == 0 ? "eye" : "square.on.square")])

            if let kinds, kinds.all.count > 1 {
                let options = kinds.all.map { kind in (value: kind, label: label(kind) + (count(kind).map { $0 == 0 ? "" : " · \($0)" } ?? "")) }
                put("kind", "choice", "Design", ["testId": .string("Sites.design"), "help": .string("Each card’s \(column) picks its design.")].merging(
                    Self.choices(options, none: nil, now: item.part.kind ?? "", isSet: true)) { $1 }.merging(["shown": .string(label(item.part.kind ?? ""))]) { $1 }) { _, to in
                    editor.selectedPart = SitePart(path: item.path, kind: to)
                }
            }
            if count(item.part.kind) != 0, let example = workspace.example(of: item, in: ref) {
                let many = workspace.active?.places.drawn(at: .init(pageId: ref.pageId, blockId: ref.blockId, item: item.part.item), kind: item.part.kind).count ?? 0
                put("example", "turn", "Example", ["who": .string(example), "canTurn": Self.yes(many > 1), "testId": .string("Sites.example")]) { _, to in workspace.turnExample(by: Int(to) ?? 1) }
            }
            if let kinds, !kinds.alike.isEmpty {
                let others = kinds.alike.map(label).formatted(.list(type: .and))
                put("alike", "option", "Change \(others) too", ["testId": .string("Sites.alike"), "isOn": Self.yes(memory.changesAlike), "says": .string(memory.changesAlike ? "Chosen" : ""),
                                                               "help": .string(kinds.alike.count == 1 ? "That design looks the same now." : "Those designs look the same now.")]) { _, _ in memory.changesAlike.toggle() }
            }
        }
        // A look of its own for some rows, or for when it is asked for.
        if !item.lookNames.isEmpty {
            let now = item.part.look ?? "", options = [(value: "", label: "Usual")] + item.lookNames.map { (value: $0, label: SiteFieldShape.words($0)) }
            put("look", "choice", "Look", ["testId": .string("Sites.look"), "help": .string("It can look different at times. This is the one you’re changing.")].merging(Self.choices(options, none: nil, now: now, isSet: true)) { $1 }) { _, to in
                var part = item.part
                part.look = to.isEmpty ? nil : to
                editor.selectedPart = part
            }
            if let path = item.lookPath {
                var lines = SiteLines(context)
                lines.add(.init(key: "when", label: "Looks like this", kind: .condition(anyList: false), asking: .init(unset: "When it’s asked to")), at: path + ["when"])
                add(lines.all)
            }
        }
    }

    /// Nobody but the person changing it sees it on the page, and they can't tell by looking.
    mutating func addGuest(_ item: SiteItem?) {
        func say(_ title: String, _ words: String) { put("guest", "scope", title, ["shown": .string(words), "testId": .string("Sites.guest"), "sf": .string("eye")]) }
        let workspace = context.workspace, missing = "Not on the page now", seen = " You’re seeing it so you can change it."
        if let away = context.onPage.away {
            if let holder = away.holder { return say(missing, "“\(workspace.title(of: holder))”, which it’s in, isn’t there." + (away.why == .tab ? "" : seen)) }
            switch away.why {
            case .hidden: say(missing, "It’s hidden." + seen)
            case .otherDevice: say(missing, "It shows only on computers." + seen)
            case .tab: say(missing, "It’s in a tab that isn’t open on the phone.")
            case .condition:
                let path: [SiteKey] = ["props", "visibleWhen"]
                say(missing, "It shows only \(SiteCondition(context.value(path)).map { rule($0, fillings.at(path).values) } ?? "sometimes")." + seen)
            }
        } else if let item {
            switch context.onPage.guest(item) {
            case .card? where item.query == nil:
                let why = reason(for: item)
                say(missing, (why.rule.isEmpty ? why.says : "It shows only \(why.rule)") + "." + seen)
            case .look?: say("It doesn’t look like this now", "You’re seeing this look so you can change it.")
            default: break
            }
        }
    }

    /// What can be done with a list and all its cards.
    mutating func addListTools(for item: SiteItem) {
        let editor = context.workspace.editor, name = item.query.map(context.workspace.title(ofQuery:)) ?? "the list"
        put("list.tools", "tools", "The whole list", ["canUp": Self.yes(editor.canMoveItem(by: -1)), "canDown": Self.yes(editor.canMoveItem(by: 1)), "testId": .string("Sites.list.tools")].merging(Self.ways(isBeside: false)) { $1 }) { what, _ in
            switch what {
            case "up": editor.moveItem(by: -1, called: name)
            case "down": editor.moveItem(by: 1, called: name)
            case "duplicate": editor.duplicateItem(called: name)
            case "remove": editor.removeItem(called: name)
            default: break
            }
        }
    }
}
#endif
