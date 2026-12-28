#if os(iOS)
import SwiftUI
import RipulCmsUI

/// A line of the settings, as Ripul's `site_settings` page draws it, and what its control does. The page has a drawing for
/// each `kind`; what each needs is in its cells.
@MainActor
struct SiteSettingRow {
    let key: String
    var cells: [String: CmsJSON]
    /// What was done to it, and what its control says now.
    let act: (_ what: String, _ to: String) -> Void
}

/// The one for what is picked. Another is started for whatever is picked next.
@MainActor
final class SiteSettingsMemories {
    private var last = SiteSettingsMemory("")

    func of(_ ref: SiteBlockRef, _ part: SitePart?) -> SiteSettingsMemory {
        let name = "\(ref.pageId)/\(ref.blockId)" + (part.map { "/" + SiteSettingsRows.name($0.path) } ?? "")
        if last.name != name { last = SiteSettingsMemory(name) }
        return last
    }
}

/// What the settings of one thing remember while they are up, and no page has to be told.
@MainActor
final class SiteSettingsMemory: ObservableObject {
    /// Whose they are. It is in the name of every line, so that nothing typed for one thing is taken for another's.
    let name: String
    init(_ name: String) { self.name = name }

    /// The settings that are opened, to show what is in them.
    @Published var open: Set<[SiteKey]> = []
    /// The words somebody is typing in now.
    @Published var typing: [SiteKey]?
    /// The names of new pairs that are not there yet, by their line.
    @Published var drafts: [String: String] = [:]
    /// The lines whose explanation is shown whole.
    @Published var whole: Set<String> = []
    /// A box that was asked for just now, to be typed in at once.
    @Published var asked: [SiteKey]?
    /// Each phrase as it was found: once its box is emptied, nothing else ties the places it is kept in.
    var found: [[SiteKey]: SitePhrase] = [:]
    /// As a box was when it came up. One that turned into the other kind as its words grew would lose the keyboard.
    var long: [String: Bool] = [:]
    /// The lines as they were drawn last, to act on.
    var rows: [String: SiteSettingRow] = [:]
}

/// Works the lines out.
@MainActor
struct SiteSettingsRows {
    let context: SiteFieldContext
    let memory: SiteSettingsMemory
    private(set) var all: [SiteSettingRow] = []
    private var section = ""

    init(_ context: SiteFieldContext, _ memory: SiteSettingsMemory) { (self.context, self.memory) = (context, memory) }

    static func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
    private static func key(_ memory: SiteSettingsMemory, _ section: String, _ id: String) -> String { "\(memory.name)|\(section)|\(id)" }

    private mutating func put(_ id: String, _ kind: String, _ title: String, depth: Int = 0, _ more: [String: CmsJSON] = [:], act: @escaping (String, String) -> Void = { _, _ in }) {
        let key = Self.key(memory, section, id)
        var cells: [String: CmsJSON] = [
            "key": .string(key), "section": .string(section), "kind": .string(kind), "title": .string(title), "indent": depth == 0 ? .string("") : .number(Double(depth) * Self.step),
            "help": .string(""), "isWhole": Self.yes(memory.whole.contains(key)), "hasUsual": Self.yes(false), "lit": .string(""), "isLine": Self.yes(kind != "group" && kind != "phrase"), "carried": .string(""), "testId": .string("Sites.line.\(kind)"), "boxId": .string("Sites.box"),
        ]
        cells.merge(more) { $1 }
        all.append(SiteSettingRow(key: key, cells: cells) { [memory] what, to in
            if what == "help" { memory.whole.formSymmetricDifference([key]) } else { act(what, to) }
        })
    }

    #if targetEnvironment(macCatalyst)
    private static let step = 10.0
    #else
    private static let step = 14.0
    #endif

    // MARK: - A group

    /// A card of them, under a line that folds it. `lines` puts the rest in while it is open.
    mutating func group(_ title: String, _ symbol: String, key: String, isShut: Bool, fold: @escaping () -> Void, _ lines: (inout SiteSettingsRows) -> Void) {
        section = key
        put("group", "group", title, ["sf": .string(symbol), "material": .string("tune"), "turn": .number(isShut ? 0 : 90), "says": .string(isShut ? "Closed" : "Open")]) { _, _ in fold() }
        if !isShut { lines(&self) }
    }

    /// A card with no line of its own over it.
    mutating func plain(_ key: String, _ lines: (inout SiteSettingsRows) -> Void) {
        section = key
        lines(&self)
    }

    // MARK: - Words

    /// Words on the page, to type over. What is in braces the site fills in, so what they say now is under them.
    mutating func add(_ phrases: [SitePhrase], isShowing: Bool = true, looks: [[SiteKey]: String] = [:], touched: [SiteKey]? = nil) {
        let workspace = context.workspace
        for one in phrases {
            let phrase = memory.found[one.path] ?? one, text = context.value(phrase.path)?.stringValue ?? "", look = looks[phrase.path] ?? ""
            let isTouched = isShowing && phrases.count > 1 && touched == phrase.path
            put(Self.name(phrase.path), "phrase", look.isEmpty ? phrase.label : "\(look): \(phrase.label)", [
                "phrase": .string(phrase.label), "value": .string(text), "isLong": Self.yes(phrase.text.count > 34 || phrase.text.contains("\n")),
                "reads": .string(isShowing ? workspace.reads(phrase.saying(text), in: context.ref).map { "Shows “\($0)” here" } ?? "" : ""),
                "lit": .string(isTouched || memory.typing == phrase.path ? "primary" : ""),
                // Tapped a second time on the page, to be typed over at once.
                "isAsked": Self.yes(workspace.types == phrase.path),
            ]) { [context, memory] what, to in
                switch what {
                case "set":
                    guard context.differ(to, at: phrase.path) else { return }
                    workspace.editor.set(context.ref, [phrase.path] + phrase.copies, to: to, name: "Change \(phrase.label)")
                case "typing":
                    if to == "true" { memory.typing = phrase.path } else if memory.typing == phrase.path { memory.typing = nil }
                    if workspace.types == phrase.path { workspace.types = nil }
                default: break
                }
            }
        }
    }

    // MARK: - Settings

    mutating func add(_ lines: [SiteLine]) { for line in lines { add(line) } }

    private mutating func add(_ line: SiteLine) {
        let context = context, memory = memory, own = context.value(line.path)
        func reset(_ label: String) { context.set(line.path, to: nil, name: "Reset \(label)") }
        switch line.kind {
        case .setting(let field, let fallback):
            setting(field.settled(for: own ?? fallback), line, value: own ?? fallback, isSet: own != nil, help: field.help ?? "") { reset(field.label) }
        case .opener(let field, let value, let help):
            let isOpen = context.isOpen(line.path), summary = context.summary.of(value, as: field.kind)
            put(line.id, "opener", field.label, depth: line.depth, [
                "testId": .string("Sites.field.\(field.key)"), "help": .string(help ?? ""), "hasUsual": Self.yes(own != nil), "turn": .number(isOpen ? 90 : 0), "says": .string(isOpen ? "Open" : "Closed"),
                "shown": .string(summary ?? field.asking.unset ?? ""), "ink": .string(summary == nil ? "mutedText" : "text"),
            ]) { what, _ in if what == "reset" { reset(field.label) } else { context.toggle(line.path) } }
        case .adds(let waiting):
            // Each says whose it is: a press on one is told nothing of the line it is on.
            let key = Self.key(memory, section, line.id)
            put(line.id, "adds", "Add", depth: line.depth, ["options": .array(waiting.map { one in
                .object(["key": .string(key), "id": .string(Self.name(one.path)), "label": .string(one.field.label), "name": .string("Add \(one.field.label)")])
            })]) { _, to in
                guard let one = waiting.first(where: { Self.name($0.path) == to }) else { return }
                if one.field.asking.isMark { return context.set(one.path, to: .bool(true), name: "Add \(one.field.label)") }
                context.open.wrappedValue.insert(one.path)
                memory.asked = one.path
                // Said once: a row that comes back into sight must not take the keyboard from another.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    if memory.asked == one.path { memory.asked = nil }
                }
            }
        case .remove(let field):
            put(line.id, "remove", "Remove \(field.label)", depth: line.depth) { _, _ in
                context.open.wrappedValue = context.open.wrappedValue.filter { !$0.starts(with: line.path) }
                context.set(line.path, to: nil, name: "Remove \(field.label)")
            }
        case .item(let list, let index): item(list, index, line)
        case .newItem(let list): put(line.id, "add", "Add \(list.name)", depth: line.depth) { _, _ in list.add() }
        case .word(let list, let index):
            put(line.id, "word", list.label, depth: line.depth, ["value": .string(list.words[index]), "hint": .string("Not set"), "isCode": Self.yes(false)]) { what, to in
                if what == "remove" { list.remove(index) } else { list.type(to, at: index) }
            }
        case .newWord(let list): put(line.id, "add", "Add", depth: line.depth) { _, _ in list.add() }
        case .pair(let list, let key):
            put(line.id, "pair", key, depth: line.depth, ["value": .string(list.pairs[key]?.displayString ?? ""), "hint": .string("Not set"), "isCode": Self.yes(false)]) { what, to in
                if what == "remove" { list.remove(key) } else { list.type(to, at: key) }
            }
        case .newPair(let list):
            let draft = memory.drafts[line.id] ?? ""
            put(line.id, "newPair", "New name", depth: line.depth, ["value": .string(draft), "hint": .string("New name"), "canAdd": Self.yes(!draft.isEmpty && list.pairs[draft] == nil)]) { what, to in
                if what == "draft" { memory.drafts[line.id] = to } else if !draft.isEmpty { list.add(draft); memory.drafts[line.id] = nil }
            }
        case .option(let list, let option):
            let isOn = list.chosen.contains(option.value)
            put(line.id, "option", option.label, depth: line.depth, ["isOn": Self.yes(isOn), "says": .string(isOn ? "Chosen" : "")]) { _, _ in list.toggle(option.value) }
        case .nothing(let words): put(line.id, "nothing", words, depth: line.depth)
        }
    }

    /// A list's own place in what is dragged from it, so that one of another list isn't taken for one of these.
    private mutating func item(_ list: SiteItemList, _ index: Int, _ line: SiteLine) {
        let home = Self.name(list.path)
        put(line.id, "item", list.title(index), depth: line.depth, [
            "turn": .number(list.isOpen(index) ? 90 : 0), "canUp": Self.yes(index > 0), "canDown": Self.yes(index < list.items.count - 1), "canGo": Self.yes(list.canRemove),
            "home": .string(home), "carried": .string("setting:\(home)#\(index)"),
        ]) { what, to in
            switch what {
            case "press": list.press(index)
            case "up": list.move([index], to: index - 1)
            case "down": list.move([index], to: index + 2)
            case "duplicate": list.duplicate(index)
            case "remove": list.remove(index)
            // Another of them, let go of over this one or under it.
            case "move":
                let said = to.split(separator: "|"), own = "setting:\(home)#"
                if said.count == 2, said[0].hasPrefix(own), let from = Int(said[0].dropFirst(own.count)) { list.move([from], to: said[1] == "after" ? index + 1 : index) }
            default: break
            }
        }
    }

    /// With what doesn't go where, which takes all of them to know.
    var finished: [SiteSettingRow] {
        let carried = all.compactMap { row in row.cells.string("home").map { (home: $0, payload: row.cells.string("carried") ?? "") } }
        guard !carried.isEmpty else { return all }
        return all.map { row in
            guard row.cells.string("home") != nil, let own = row.cells.string("carried") else { return row }
            var row = row
            row.cells["refuses"] = .array(carried.filter { $0.home != row.cells.string("home") || $0.payload == own }.map { .string($0.payload) })
            return row
        }
    }

    static func name(_ path: [SiteKey]) -> String { path.map { switch $0 { case .key(let key): key; case .index(let index): "\(index)" } }.joined(separator: "/") }

    // MARK: - By what a setting is

    private mutating func setting(_ field: SiteBlockCatalogue.Field, _ line: SiteLine, value: CmsJSON?, isSet: Bool, help: String, reset: @escaping () -> Void) {
        let context = context, path = line.path, words = value?.displayString ?? ""
        func set(_ new: CmsJSON?) { context.set(path, to: new, name: "Change \(field.label)") }
        func pick(_ new: String) {
            set(new.isEmpty ? nil : .string(new))
            for key in field.resets { context.set(Array(path.dropLast()) + [.key(key)], to: nil, name: "Change \(field.label)") }
        }
        /// Typed as it is, unless a box only says its words again as it takes the keyboard.
        func type(_ typed: String) {
            guard context.differ(typed, at: path, usual: isSet ? nil : value) else { return }
            set(typed.isEmpty && field.isOptional ? nil : .string(typed))
        }
        func put(_ kind: String, _ more: [String: CmsJSON], _ use: @escaping (String, String) -> Void) {
            let isTyped = ["number", "text", "stacked", "long", "size"].contains(kind)
            // On a phone a name is one element's: the box's, where there is one.
            self.put(line.id, kind, field.label, depth: line.depth, ["testId": .string(isTyped ? "" : "Sites.field.\(field.key)"), "boxId": .string("Sites.field.\(field.key)"), "help": .string(help), "hasUsual": Self.yes(isSet || isTyped), "isAsked": Self.yes(isTyped && memory.asked == path)].merging(more) { $1 }) { what, to in
                if what == "reset" { reset() } else { use(what, to) }
            }
        }
        func box(_ hint: String?, isMultiline: Bool = false, isCode: Bool = false) {
            let key = "\(section)|\(line.id)", isLong = memory.long[key] ?? (isMultiline || words.count > 22)
            memory.long[key] = isLong
            put(isMultiline ? "long" : isLong ? "stacked" : "text", ["value": .string(words), "hint": .string(hint ?? field.asking.unset ?? "Not set"), "isCode": Self.yes(isCode)]) { _, to in type(to) }
        }
        func choice(_ options: [(value: String, label: String)], none: String?, now: String? = nil, use: ((String) -> Void)? = nil) {
            put("choice", Self.choices(options, none: none, now: now ?? value?.stringValue ?? "", isSet: isSet)) { _, to in (use ?? pick)(to) }
        }

        switch field.kind {
        case .toggle: put("toggle", ["isOn": Self.yes(value?.boolValue ?? false)]) { _, to in set(to == "true" || !field.asking.isMark ? .bool(to == "true") : nil) }
        case .day: put("day", ["value": .string(words), "shown": .string(SiteDay.words(words) ?? words), "path": .string(Self.name(path)), "hint": .string("Any day")]) { _, to in type(to) }
        case .choice(let options, let sideBySide):
            let pictures = options.compactMap { Self.alignments[$0.value] }, isPictured = options.count > 1 && pictures.count == options.count
            if isPictured || sideBySide && options.count <= 4 && options.map(\.label.count).reduce(0, +) <= 30 && options.count > 1 {
                put(isPictured ? "segments" : "segmentsUnder", [
                    "value": .string(value?.stringValue ?? ""), "wide": .number(Double(options.count) * 48),
                    "options": .array(options.map { option in
                        var one: [String: CmsJSON] = ["value": .string(option.value), "label": .string(option.label)]
                        if isPictured { one["sf"] = .string(Self.alignments[option.value] ?? ""); one["material"] = .string("format_align_\(option.value)") }
                        return .object(one)
                    }),
                ]) { _, to in pick(to) }
            } else {
                choice(options.map { ($0.value, $0.label) }, none: options.contains { $0.value.isEmpty } ? nil : field.asking.unset ?? "Default")
            }
        // A weight by its name: few people know that 600 is semibold.
        case .number(100, 900, 100):
            choice(Self.weights, none: "Default", now: ["normal": "400", "bold": "700"][words] ?? words) { set(Double($0).map(CmsJSON.number)) }
        case .number(let min, let max, let step):
            let least = min ?? -100_000, most = max ?? 100_000
            func within(_ number: Double) -> CmsJSON { .number(Swift.min(Swift.max(number, least), most)) }
            put("number", ["value": .string(words), "hint": .string("Auto"), "number": .string(Double(words) == nil ? "" : words), "least": .number(least), "most": .number(most), "by": .number(step ?? 1)]) { what, to in
                let typed = to.trimmingCharacters(in: .whitespaces)
                // Left as it was found: what stands by itself isn't written down as if it had been chosen.
                guard typed != words else { return }
                if typed.isEmpty { set(nil) }
                else if what == "set", typed.hasPrefix("@") { set(.string(typed)) }  // read from the site's data
                else if let number = Double(typed.replacingOccurrences(of: ",", with: ".")) { set(within(number)) }
            }
        case .text(let isMultiline, let isCode, _):
            // Something that is no name (`{column}`, a list of the app's own) is written, and stays as it was written.
            let isWritten = words.contains { "{:@".contains($0) }
            if !isWritten, let choices = context.choices(for: field) { choice(choices.names, none: choices.none) } else { box(field.placeholder, isMultiline: isMultiline, isCode: isCode) }
        case .size:
            // As CSS writes it, with the everyday ones a tap away.
            let everyday = Self.isSpace(field.key) ? ["0", "2px", "4px", "8px", "12px", "16px", "20px", "24px", "32px"] : ["auto", "100%", "50%", "44px", "120px", "200px", "320px", "480px"]
            put("size", ["value": .string(words), "hint": .string(field.placeholder ?? "Auto"), "options": .array(everyday.map { .object(["id": .string($0), "label": .string($0), "isChosen": Self.yes($0 == words)]) })]) { _, to in type(to) }
        case .format: box(field.placeholder ?? "#,##0.00")
        case .image: box(field.placeholder ?? "https://")
        case .slot: box(field.placeholder ?? "page.region")
        case .colour:
            // The theme's first, by name, so a page follows the theme; any other after.
            let named = context.workspace.colours, now = value?.stringValue
            // A swipe's is kept by its role alone ("warning"), and a role may be one the menu doesn't offer.
            let colour = named.first { $0.name == now } ?? now.flatMap(context.workspace.colour(ofRole:))
            put("colour", [
                "shown": .string(colour?.label ?? now ?? "Default"), "ink": .string(isSet ? "text" : "mutedText"),
                "colour": .string((colour?.colour ?? CmsCss.color(now)).map(CmsHex.of) ?? ""),
                "options": .array([.object(["id": .string(""), "label": .string("Default"), "isChosen": Self.yes(now == nil)])]
                    + named.map { .object(["id": .string($0.name), "label": .string($0.label), "colour": .string(CmsHex.of($0.colour)), "isChosen": Self.yes($0.name == now)]) }),
            ]) { _, to in set(to.isEmpty ? nil : .string(to)) }
        case .query, .mutation, .table, .grid: choice(context.names(field.kind.names), none: field.emptyLabel ?? "None")
        case .columnDefs, .columnView: choice(context.names(field.kind.names), none: field.emptyLabel ?? "Its own")
        case .cardView: choice(context.names(field.kind.names), none: field.emptyLabel ?? "Automatic")
        case .column(let queryKey):
            let columns = context.columns(of: context.props.string(queryKey))
            if columns.isEmpty { box("column", isCode: true) } else { choice(columns.map { ($0, $0) }, none: field.emptyLabel ?? "None") }
        // Several settings, on lines of their own (`SiteLines.addInside`); and `value` is settled before it gets here.
        case .group, .list, .pairs, .words, .typography, .styledText, .choices, .columns, .link, .value: break
        }
    }

    /// One of several names. One that is no longer there is shown, not silently dropped.
    private static func choices(_ options: [(value: String, label: String)], none: String?, now: String, isSet: Bool) -> [String: CmsJSON] {
        var all = none.map { [("", $0)] } ?? []
        if !now.isEmpty, !options.contains(where: { $0.value == now }) { all.append((now, "\(now) (missing)")) }
        all += options
        return ["shown": .string(all.first { $0.0 == now }?.1 ?? "Choose"), "ink": .string(isSet ? "text" : "mutedText"),
                "options": .array(all.map { .object(["id": .string($0.0), "label": .string($0.1), "isChosen": yes($0.0 == now)]) })]
    }

    /// Which devices, and whether at all: kept on a block beside its settings, and not among them.
    mutating func addWhereItShows() {
        let block = context.block, editor = context.workspace.editor, ref = context.ref
        let on = block["visibleOn"]?.arrayValue?.compactMap(\.stringValue) ?? [], isHidden = block.bool("hidden") ?? false
        put("visibleOn", "choice", "Devices", ["testId": .string("Sites.field.visibleOn")].merging(Self.choices([("mobile", "Phones only"), ("desktop", "Computers only")], none: "All", now: on.count == 1 ? on[0] : "", isSet: on.count == 1)) { $1 }) { _, to in
            editor.set(ref, ["visibleOn"], to: to.isEmpty ? nil : .array([.string(to)]), name: "Change Devices")
        }
        put("hidden", "toggle", "Hidden", ["testId": .string("Sites.field.hidden"), "isOn": Self.yes(isHidden)]) { _, to in
            editor.set(ref, ["hidden"], to: to == "true" ? .bool(true) : nil, name: to == "true" ? "Hide" : "Show")
        }
    }

    private static func isSpace(_ key: String) -> Bool {
        let key = key.lowercased()
        return ["padding", "margin", "gap", "radius", "borderwidth", "spacing", "corner"].contains(where: key.contains)
    }

    private static let alignments = ["left": "text.alignleft", "center": "text.aligncenter", "right": "text.alignright", "justify": "text.justify"]
    private static let weights = [("100", "Thin"), ("200", "Extra light"), ("300", "Light"), ("400", "Regular"), ("500", "Medium"),
                                  ("600", "Semibold"), ("700", "Bold"), ("800", "Extra bold"), ("900", "Black")].map { (value: $0.0, label: $0.1) }
}

private extension SiteBlockCatalogue.Field.Kind {
    /// What `SiteFieldContext.names` calls the part of the site it names.
    var names: String {
        switch self {
        case .query: "query"
        case .mutation: "mutation"
        case .table: "table"
        case .grid: "grid"
        case .columnDefs: "columnDefs"
        case .columnView: "columnView"
        case .cardView: "cardView"
        default: ""
        }
    }
}
#endif
