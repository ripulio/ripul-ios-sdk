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
        // Each design of a list is a thing of its own.
        let name = "\(ref.pageId)/\(ref.blockId)" + (part.map { "/" + SiteSettingsRows.name($0.path) + ($0.kind.map { ":\($0)" } ?? "") } ?? "")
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
    /// The designs that look just like the one that is picked are changed with it.
    @Published var changesAlike = true
    /// Each phrase as it was found: once its box is emptied, nothing else ties the places it is kept in.
    var found: [[SiteKey]: SitePhrase] = [:]
    /// As a box was when it came up. One that turned into the other kind as its words grew would lose the keyboard.
    var long: [String: Bool] = [:]
    /// The text a value is being put in, or one value of a text that is being looked at.
    @Published var choosing: SiteChoosing? {
        didSet { if let choosing, oldValue?.path != choosing.path || oldValue?.value != choosing.value { times += 1 } }
    }
    /// How many times something was opened to choose from.
    private(set) var times = 0
    /// The row that was brought into sight last, and the words that were touched then.
    var sight = SiteSettingsSight(), touched: [SiteKey]?
    /// Where somebody was typing in each text, among the characters its box counts, by the text's path in words.
    var places: [String: Range<Int>] = [:]
    /// Which values each text takes, those of each list, and how the site writes them: worked out once.
    var kinds: [[SiteKey]: SiteBlockCatalogue.Field.Values?] = [:]
    var queryKeys: [[SiteKey]: String] = [:]
    /// The line of a text that is kept in several places, by each of the others.
    var lines: [[SiteKey]: [SiteKey]] = [:]
    var values: [SiteTextSource: (rows: [[String: CmsJSON]], values: SiteValues)] = [:]
    var style: SiteValueStyle?
    /// The lines as they were drawn last, to act on.
    var rows: [String: SiteSettingRow] = [:]
}

/// A row to bring into sight. It is asked for once: `turn` says when it is asked for again.
struct SiteSettingsSight: Equatable {
    var row = "", turn = "", isAtTop = false, isFromTop = false
}

/// Works the lines out.
@MainActor
struct SiteSettingsRows {
    let context: SiteFieldContext
    let memory: SiteSettingsMemory
    private(set) var all: [SiteSettingRow] = []
    private(set) var section = ""
    /// What texts and conditions are filled in from, looked at once for all the lines.
    var fillings: SiteFillings

    init(_ context: SiteFieldContext, _ memory: SiteSettingsMemory) { (self.context, self.memory, fillings) = (context, memory, SiteFillings(context, memory)) }

    static func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
    static func key(_ memory: SiteSettingsMemory, _ section: String, _ id: String) -> String { "\(memory.name)|\(section)|\(id)" }

    mutating func put(_ id: String, _ kind: String, _ title: String, depth: Int = 0, _ more: [String: CmsJSON] = [:], act: @escaping (String, String) -> Void = { _, _ in }) {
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

    /// A card of them, under a line that folds it. `lines` puts the rest in while it is open; shut, it `says` what there is.
    mutating func group(_ title: String, _ symbol: String, key: String, isShut: Bool, says: String, fold: @escaping () -> Void, _ lines: (inout SiteSettingsRows) -> Void) {
        section = key
        put("group", "group", title, ["sf": .string(symbol), "material": .string("tune"), "turn": .number(isShut ? 0 : 90), "says": .string(isShut ? ["Closed", says].filter { !$0.isEmpty }.joined(separator: ", ") : "Open"), "summary": .string(isShut ? says : "")]) { _, _ in fold() }
        if !isShut { lines(&self) }
    }

    /// A card with no line of its own over it.
    mutating func plain(_ key: String, _ lines: (inout SiteSettingsRows) -> Void) {
        section = key
        lines(&self)
    }

    /// Words that begin with a capital, in the middle of others. "VAT" keeps its own.
    private static func midway(_ words: String) -> String {
        words.dropFirst().first?.isLowercase == true ? words.prefix(1).lowercased() + words.dropFirst() : words
    }

    /// What some settings come to, in as many words as there is room for: "Stack, navigation row", or "Opens Change a role +2".
    func summary(of settings: [SiteAsked], else unset: String, hiddenOn block: [String: CmsJSON]? = nil) -> String {
        var said: [String] = []
        // A design is all of how a card looks.
        if let design = settings.lazy.compactMap({ one in context.value(one.path).flatMap { SitePiece.isDesign($0, context.workspace.catalogue) ? SitePiece.all(in: $0, at: one.path).count : nil } }).first {
            return design == 1 ? "1 piece" : "\(design) pieces"
        }
        // What it is about is said before how: "Add shift", and then that it opens a form.
        func isThing(_ one: SiteAsked) -> Bool { switch one.field.kind { case .query, .mutation, .table, .grid, .text(_, _, .some): true; default: false } }
        for one in settings.filter(isThing) + settings.filter({ !isThing($0) }) {
            guard let value = context.value(one.path) else { continue }
            let field = one.field.settled(for: value)
            switch field.kind {
            case .condition: said.append(SiteCondition(value).map { rule($0, SiteValues(rows: [])) } ?? "only sometimes")
            case .answer: said.append(SiteAnswer(value).map { answer in "when " + answer.words(context.boxes(beside: one.path).first { $0.name == answer.box }) } ?? "only sometimes")
            case .choice(let options, _): if let word = options.first(where: { $0.value == value.stringValue })?.label { said.append(said.isEmpty ? word : Self.midway(word)) }
            case .toggle: if value.boolValue == true { said.append(said.isEmpty ? field.label : Self.midway(field.label)) }
            case .list: if let count = value.arrayValue?.count, count > 0 { said.append(context.summary.of(value, as: field.kind) ?? "\(count)") }
            case .query, .mutation, .table, .grid: said.append(context.workspace.title(ofQuery: value.stringValue ?? ""))
            case .text(_, _, let names?): said.append(context.names(names).first { $0.value == value.stringValue }?.label ?? context.workspace.title(ofQuery: value.displayString))
            case .text: if let own = context.choices(for: field)?.names.first(where: { $0.value == value.stringValue })?.label { said.append(own) }
            case .group: if let words = context.summary.of(value, as: field.kind) { said.append(words) }
            default: break
            }
        }
        if let block {
            let on = block["visibleOn"]?.arrayValue?.compactMap(\.stringValue) ?? []
            if on.count == 1 { said.append(on[0] == "mobile" ? "Phones only" : "Computers only") }
            if block.bool("hidden") == true { said = ["Hidden"] }
        }
        said.removeAll(where: \.isEmpty)
        guard let first = said.first else { return unset }
        let all = said.joined(separator: ", "), few = said.count == 1 || all.count <= 26 ? all : "\(first) +\(said.count - 1)"
        return few.prefix(1).uppercased() + few.dropFirst()
    }

    // MARK: - Words

    /// Words on the page, to type over. What is in braces the site fills in, so what they say now is under them.
    mutating func add(_ phrases: [SitePhrase], isShowing: Bool = true, looks: [[SiteKey]: String] = [:], touched: [SiteKey]? = nil) {
        let workspace = context.workspace
        for one in phrases {
            let phrase = memory.found[one.path] ?? one, text = context.text(of: phrase) ?? "", look = looks[phrase.path] ?? ""
            let isTouched = isShowing && phrases.count > 1 && touched == phrase.path, isLong = phrase.text.count > 34 || phrase.text.contains("\n")
            // One with values among its words has a box of the app's own, that draws them as tags.
            let filled = fillings.of(phrase).map { SiteFilledText(phrase: phrase, template: SiteTemplate(text), filling: $0, context: context, memory: memory) }
            let isInserting = filled?.choosing.map { $0.value == nil } ?? false
            // A piece of a design has a look of its own, and may be there only sometimes.
            let home = SitePiece.path(holding: phrase.path).flatMap { context.value($0)?.objectValue?.string("kind") == nil ? nil : $0 }, isLooked = home.map { context.isOpen($0 + ["#"]) } ?? false
            // As they are now, and not when it was found.
            let rules = one.rules.compactMap { rule in SiteCondition(rule.json).map { (condition: $0, values: fillings.at(rule.path).values) } }
            let isAway = fillings.isThere(one) == false, standIn = workspace.standIn(phrase.path, in: context.block), label = phrase.label
            let title = home.flatMap { phrase.path.last == "text" ? themeName(ofPieceAt: $0) : nil } ?? label
            put(Self.name(phrase.path), "phrase", look.isEmpty ? title : "\(look): \(title)", [
                "themed": .string(context.themed(phrase) ?? ""),
                "phrase": .string(label), "path": .string(Self.name(phrase.path)), "value": .string(text), "isLong": filled == nil ? Self.yes(isLong) : .string(""),
                "isTagged": Self.yes(filled != nil), "isTall": Self.yes(isLong), "tags": .string(SiteTagLook.written(filled?.tags ?? [])),
                "insert": .string(filled?.canPutIn != true ? "" : isInserting ? "Close" : "Insert"), "insertLabel": .string(isInserting ? "Close the values" : "Insert a value in \(label)"),
                "insertSf": .string(isInserting ? "xmark" : "plus"), "insertMaterial": .string(isInserting ? "close" : "add"), "warning": .string(filled?.warning ?? ""),
                "reads": .string(standIn.map { $0.isShowing ? "Showing now, as “\($0.list)” has none" : "Shows only until “\($0.list)” has one" } ?? (!isShowing ? "" : isAway ? context.item.flatMap { workspace.example(of: $0, in: context.ref) }.map { "Not on \($0)" } ?? "Not showing now"
                    : filled?.shows ?? workspace.reads(phrase.saying(text), in: context.ref).map { "Shows “\($0)” here" } ?? "")),
                "rule": .string(rules.isEmpty ? "" : "when " + rules.map { $0.condition.words(value: $0.values.label, list: workspace.title(ofQuery:)) }.joined(separator: ", and ")),
                "nameInk": .string(isAway ? "mutedText" : "text"), "look": .string(home == nil ? "" : isLooked ? "Open" : "Closed"),
                "lit": .string((memory.choosing?.path ?? memory.typing).map { $0 == phrase.path } ?? isTouched ? "primary" : ""),
                // Tapped a second time on the page, to be typed over at once.
                "isAsked": Self.yes(workspace.types.map(phrase.places.contains) == true || memory.asked.map(phrase.places.contains) == true),
            ]) { [context, memory] what, to in
                switch what {
                case "set":
                    // A box says its words again as it takes the keyboard, and that is no change. Asked of the site as it is now:
                    // what this was drawn with can be a letter behind somebody typing fast.
                    guard to != context.site.block(context.ref).flatMap({ context.text(of: phrase, in: $0) }) ?? "" else { return }
                    // The value looked at is known by its place, which is another's once one has come or gone.
                    if memory.choosing?.value != nil, SiteTemplate(to).values.count != filled?.template.values.count { memory.choosing = nil }
                    context.say(to, in: phrase, name: "Change \(label)")
                case "look": if let home { withAnimation(.snappy) { context.toggle(home + ["#"]) } }
                case "insert", "tag": filled?.press(what, to)
                case "undo": workspace.editor.undo()
                case "redo": workspace.editor.redo()
                case "typing":
                    if to == "true" { memory.typing = phrase.path } else if memory.typing == phrase.path { memory.typing = nil }
                    if workspace.types.map(phrase.places.contains) == true { workspace.types = nil }
                default: break
                }
            }
            if let filled { addValues(of: filled) }
            addLook(of: one)
        }
    }

    // MARK: - Settings

    mutating func add(_ lines: [SiteLine]) { for line in lines { add(line) } }

    private mutating func add(_ line: SiteLine) {
        let context = context, memory = memory, own = context.value(line.path)
        func reset(_ label: String) { context.set(line.path, to: nil, name: "Reset \(label)") }
        switch line.kind {
        case .setting(let field, let fallback):
            // Words that values can go among have all that such a text has from the first, and not only once there are some.
            if field.isRowText, let path = SiteRowText.path(ofColumn: line.path), own == nil || SiteRowText.text(at: path, in: .object(context.block)) != nil {
                return add([SitePhrase(row: path, label: field.label, text: "")])
            }
            let words = SitePhrase(path: line.path, label: field.label, text: "", isWords: true)
            if case .text = field.settled(for: own ?? fallback).kind, context.isOpen(line.path) || own?.stringValue?.contains("{") == true, fillings.of(words) != nil { return add([words]) }
            setting(field.settled(for: own ?? fallback), line, value: own ?? fallback, isSet: own != nil, help: field.help ?? "") { reset(field.label) }
        case .opener(let field, let value, let help):
            let isOpen = context.isOpen(line.path), isDesign = SitePiece.isDesign(value, context.workspace.catalogue)
            let summary = isDesign ? SitePiece.all(in: value, at: line.path).count.formatted() : Self.few(value, of: field) ?? context.summary.of(value, as: field.kind)
            put(line.id, "opener", field.label, depth: line.depth, [
                // What it is for is told to whoever opens it, or finds nothing in it.
                "testId": .string("Sites.field.\(field.key)"), "help": .string(isOpen || summary == nil ? help ?? "" : ""), "hasUsual": Self.yes(own != nil), "turn": .number(isOpen ? 90 : 0), "says": .string(isOpen ? "Open" : "Closed"),
                "shown": .string(summary ?? field.asking.unset ?? ""), "ink": .string(summary == nil ? "mutedText" : "text"),
            ]) { what, _ in if what == "reset" { reset(field.label) } else { context.toggle(line.path) } }
        case .adds(let waiting, let more):
            // Each says whose it is: a press on one is told nothing of the line it is on.
            let key = Self.key(memory, section, line.id)
            func chip(_ id: String, _ label: String, _ name: String) -> CmsJSON { .object(["key": .string(key), "id": .string(id), "label": .string(label), "name": .string(name)]) }
            put(line.id, "adds", "Add", depth: line.depth, ["options": .array(waiting.map { chip(Self.name($0.path), $0.field.label, "Add \($0.field.label)") } + (more > 0 ? [chip("#more", "\(more) more", "\(more) more, for whoever builds the site")] : []))]) { _, to in
                if to == "#more" { return withAnimation(.snappy) { context.toggle(line.path + ["#more"]) } }
                guard let one = waiting.first(where: { Self.name($0.path) == to }) else { return }
                // One that is on or off is wanted on.
                if one.field.asking.isMark || one.field.kind == .toggle { return context.set(one.path, to: .bool(true), name: "Add \(one.field.label)") }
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
        case .piece(let piece): add(piece, line)
        case .tools(let piece): addTools(for: piece, line)
        case .newPiece(let piece): addNew(into: piece, line)
        case .newItem(let list): put(line.id, "add", "Add \(Self.midway(list.name))", depth: line.depth) { _, _ in list.add() }
        case .word(let list, let index):
            put(line.id, "word", list.label, depth: line.depth, ["value": .string(list.words[index]), "hint": .string("Not set"), "isCode": Self.yes(false)]) { what, to in
                if what == "remove" { list.remove(index) } else { list.type(to, at: index) }
            }
        case .newWord(let list): put(line.id, "add", "Add", depth: line.depth) { _, _ in list.add() }
        case .pair(let list, let key):
            let path = line.path + [.key(key)], name = list.name(of: key), own = list.pairs[key]
            // On a list's row it is mostly some of that row: said by name, and changed as any text with values in it.
            if own?.stringValue != nil || own == nil, case let filling = fillings.at(path), filling.source.list != nil {
                let isOpen = context.isOpen(path), says = SiteTemplate(own?.stringValue ?? "").plain(filling.values.label)
                put(line.id, "opener", name, depth: line.depth, ["testId": .string("Sites.line.pair"), "turn": .number(isOpen ? 90 : 0), "says": .string(isOpen ? "Open" : "Closed"),
                                                                 "shown": .string(says.isEmpty ? "Nothing" : says), "ink": .string(says.isEmpty ? "mutedText" : "text")]) { _, _ in withAnimation(.snappy) { context.toggle(path) } }
                guard isOpen else { return }
                add([SitePhrase(path: path, label: name, text: own?.stringValue ?? "", takes: .all)])
                return put(line.id + "--", "remove", "Remove \(name)", depth: line.depth + 1) { _, _ in
                    context.open.wrappedValue.remove(path)
                    list.remove(key)
                }
            }
            put(line.id, "pair", name, depth: line.depth, ["value": .string(own?.displayString ?? ""), "hint": .string("Not set"), "isCode": Self.yes(false)]) { what, to in
                if what == "remove" { list.remove(key) } else { list.type(to, at: key) }
            }
        case .newPair(let list):
            // What its action asks for and isn't given yet, a press away. Where nobody knows, its name is typed.
            let asks = list.asks, waiting = asks.filter { list.pairs[$0.name] == nil }
            guard asks.isEmpty else {
                guard !waiting.isEmpty else { return }
                let key = Self.key(memory, section, line.id)
                return put(line.id, "adds", "Add", depth: line.depth, ["options": .array(waiting.map { .object(["key": .string(key), "id": .string($0.name), "label": .string($0.label), "name": .string("Add \($0.label)")]) })]) { _, to in
                    list.add(to)
                    context.open.wrappedValue.insert(line.path + [.key(to)])
                }
            }
            let draft = memory.drafts[line.id] ?? ""
            put(line.id, "newPair", "New name", depth: line.depth, ["value": .string(draft), "hint": .string("New name"), "canAdd": Self.yes(!draft.isEmpty && list.pairs[draft] == nil)]) { what, to in
                if what == "draft" { memory.drafts[line.id] = to } else if !draft.isEmpty { list.add(draft); memory.drafts[line.id] = nil }
            }
        case .option(let list, let option):
            let isOn = list.chosen.contains(option.value)
            put(line.id, "option", option.label, depth: line.depth, ["isOn": Self.yes(isOn), "says": .string(isOn ? "Chosen" : "")]) { _, _ in list.toggle(option.value) }
        case .note(let words): put(line.id, "note", words, depth: line.depth)
        case .nothing(let words): put(line.id, "nothing", words, depth: line.depth)
        }
    }

    /// Why a card isn't on the page: in words, and by a condition or its days, "when “Salary” is yes".
    mutating func reason(for item: SiteItem) -> (says: String, rule: String) {
        let workspace = context.workspace, card = item.path + ["card"]
        switch context.onPage.absence(of: item) {
        case .condition? where item.query == nil: return ("", SiteCondition(context.value(card + ["when"])).map { rule($0, fillings.at(card + ["when"]).values) } ?? "sometimes")
        case .day?: return ("", days(card) ?? "on other days")
        case .closed?: return ("It was closed on this phone", "")
        case .emptyList? where item.query == nil: return ("There’s nothing in “\(context.value(card + ["query"])?.stringValue.map(workspace.title(ofQuery:)) ?? "its list")” now", "")
        case .emptyList?, .condition?: return ("There’s a card for each one, and none now", "")
        case .notFirst?: return ("Only the first card that can show does, and another comes before it", "")
        case .unfinished?: return ("Something it needs is missing", "")
        case nil: return ("", "")
        }
    }

    /// "from 3 March until 9 April". Nil for a card that is there on any day.
    private func days(_ card: [SiteKey]) -> String? {
        let said = [("from", "from"), ("until", "until")].compactMap { key, word in context.value(card + [.key(key)])?.stringValue.map { "\(word) \(SiteDay.words($0) ?? $0)" } }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    /// Under a card in the block's list: why it is on the page, or why it isn't. The list has every card there can ever be,
    /// and is longer than what a person sees beside it.
    private mutating func note(of item: SiteItem) -> [String: CmsJSON] {
        let workspace = context.workspace, isOff = context.onPage.absence(of: item) != nil
        var says = "", rule = ""
        if isOff {
            let why = reason(for: item)
            (says, rule) = why.rule.isEmpty ? ("Not showing: \(why.says.prefix(1).lowercased() + why.says.dropFirst())", "") : ("Not showing: only", why.rule)
        } else if let query = item.query {
            let count = context.onPage.count(of: item, nil) ?? 0
            says = count == 0 ? "" : "\(count) \(count == 1 ? "card" : "cards"), one for each in “\(workspace.title(ofQuery: query))”"
        } else {
            let card = item.path + ["card"]
            says = SiteCondition(context.value(card + ["when"])).map { self.rule($0, fillings.at(card + ["when"]).values) } ?? days(card) ?? ""
            says = says.prefix(1).uppercased() + says.dropFirst()
        }
        return ["note": .string(says), "rule": .string(rule), "nameInk": .string(isOff ? "mutedText" : "text")]
    }

    /// A list's own place in what is dragged from it, so that one of another list isn't taken for one of these.
    private mutating func item(_ list: SiteItemList, _ index: Int, _ line: SiteLine) {
        let home = Self.name(list.path)
        // One that is picked by its line has all that can be done with it beside its name, once it is.
        let picked = list.part(index)
        put(line.id, "item", list.title(index), depth: line.depth, [
            "hasMore": Self.yes(picked == nil && !list.isFixed),
            "turn": .number(list.isOpen(index) ? 90 : 0), "canUp": Self.yes(index > 0), "canDown": Self.yes(index < list.items.count - 1), "canGo": Self.yes(list.canRemove),
            "home": .string(home), "carried": .string("setting:\(home)#\(index)"),
        ].merging(picked.map { note(of: $0) } ?? [:]) { $1 }) { what, to in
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

    /// What has a box of its own, or stands over others, needs no line to keep it from them.
    private static let boxed: Set<String> = ["group", "scope", "phrase", "item", "add", "adds", "tools"]

    /// With what doesn't go where, and where there is no line between two, which takes all of them to know.
    var finished: [SiteSettingRow] {
        var all = all
        for index in all.indices.dropLast() {
            all[index].cells["joins"] = Self.yes([index, index + 1].contains { Self.boxed.contains(all[$0].cells.string("kind") ?? "") })
        }
        let carried = all.compactMap { row in row.cells.string("home").map { (home: $0, payload: row.cells.string("carried") ?? "") } }
        guard !carried.isEmpty else { return all }
        return all.map { row in
            guard row.cells.string("home") != nil, let own = row.cells.string("carried") else { return row }
            var row = row
            row.cells["refuses"] = .array(carried.filter { $0.home != row.cells.string("home") || $0.payload == own }.map { .string($0.payload) })
            return row
        }
    }

    /// What is set of several plain choices: "Left Tiny · 4".
    private static func few(_ value: CmsJSON?, of field: SiteBlockCatalogue.Field) -> String? {
        guard case .group(let fields) = field.kind, let own = value?.objectValue, !own.isEmpty, own.count <= 2 else { return nil }
        let said = fields.compactMap { one -> String? in
            guard let now = own[one.key], case .choice(let options, _) = one.settled(for: now).kind, let word = options.first(where: { $0.value == now.stringValue })?.label else { return nil }
            return "\(one.label) \(word.lowercased())"
        }
        return said.count == own.count ? said.joined(separator: ", ") : nil
    }

    static func name(_ path: [SiteKey]) -> String { path.map { switch $0 { case .key(let key): key; case .index(let index): "\(index)" } }.joined(separator: "/") }

    // MARK: - By what a setting is

    private mutating func setting(_ field: SiteBlockCatalogue.Field, _ line: SiteLine, value: CmsJSON?, isSet: Bool, help: String, reset: @escaping () -> Void) {
        let context = context, path = line.path, words = value?.displayString ?? ""
        func set(_ new: CmsJSON?) {
            if new == nil, field.asking.isVital { context.set(Array(path.dropLast()), to: nil, name: "Remove \(field.label)") } else { context.set(path, to: new, name: "Change \(field.label)") }
        }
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
        func choice(_ options: [(value: String, label: String)], none: String?, now: String? = nil, isTheme: Bool = false, use: ((String) -> Void)? = nil) {
            put("choice", Self.choices(options, none: none, now: now ?? value?.stringValue ?? "", isSet: isSet).merging(["isTheme": Self.yes(isTheme)]) { $1 }) { _, to in (use ?? pick)(to) }
        }

        if ["style", "weight"].contains(field.key), addLettering(field, line, isSet: isSet, help: help) { return }
        switch field.kind {
        case .toggle: put("toggle", ["isOn": Self.yes(value?.boolValue ?? false)]) { _, to in set(to == "true" || !field.asking.isMark ? .bool(to == "true") : nil) }
        case .day: put("day", ["value": .string(words), "shown": .string(SiteDay.words(words) ?? words), "path": .string(Self.name(path)), "hint": .string("Any day")]) { _, to in type(to) }
        case .choice(let options, _) where Self.sizes(options) != nil:
            let sizes = Self.sizes(options)!, usual = sizes.first { $0.value == "body" }?.label ?? "Default"
            // Its weight has a line of its own: which of the two it is, only the list has to tell.
            var cells = Self.choices(sizes, none: usual, now: words, isSet: isSet)
            if words == "headline" { cells["shown"] = .string(usual) }
            put("choice", cells) { _, to in pick(to) }
        case .choice(let options, let sideBySide):
            let pictures = options.compactMap { Self.alignments[$0.value] }, isPictured = options.count > 1 && pictures.count == options.count
            if isPictured || sideBySide && options.count <= 4 && options.map(\.label.count).reduce(0, +) <= 30 && options.count > 1 {
                put(isPictured ? "segments" : "segmentsUnder", [
                    // With none chosen, the one that stands by itself is the one that is on.
                    "value": .string(value?.stringValue ?? options.first { $0.label == field.emptyLabel }?.value ?? ""), "wide": .number(Double(options.count) * 48),
                    "options": .array(options.map { option in
                        var one: [String: CmsJSON] = ["value": .string(option.value), "label": .string(option.label)]
                        if isPictured { one["sf"] = .string(Self.alignments[option.value] ?? ""); one["material"] = .string("format_align_\(option.value)") }
                        return .object(one)
                    }),
                ]) { _, to in pick(to) }
            } else {
                choice(options.map { ($0.value, $0.label) }, none: options.contains { $0.value.isEmpty } ? nil : field.asking.unset ?? field.emptyLabel ?? "Default")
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
            if !isWritten, let choices = context.choices(for: field, at: path) { choice(choices.names, none: field.asking.isVital ? "None, it’s typed here" : choices.none, isTheme: context.isThemeStyle(field)) } else { box(field.placeholder, isMultiline: isMultiline, isCode: isCode) }
        case .size:
            // As CSS writes it, with the everyday ones a tap away.
            let everyday = Self.isSpace(field.key) ? ["0", "2px", "4px", "8px", "12px", "16px", "20px", "24px", "32px"] : ["auto", "100%", "50%", "44px", "120px", "200px", "320px", "480px"]
            put("size", ["value": .string(words), "hint": .string(field.placeholder ?? "Auto"), "options": .array(everyday.map { .object(["id": .string($0), "label": .string($0), "isChosen": Self.yes($0 == words)]) })]) { _, to in type(to) }
        case .points(let named):
            // A number, or one of a few words that say how it goes with the rest.
            let shown = named.first { $0.value == words }?.label ?? words, options = named.map(\.label) + ["16", "24", "32", "44", "64", "120"]
            put("size", ["value": .string(shown), "hint": .string("Auto"), "options": .array(options.map { .object(["id": .string($0), "label": .string($0), "isChosen": Self.yes($0 == shown)]) })]) { _, to in
                guard to != shown else { return }
                if let word = named.first(where: { $0.label == to }) { set(.string(word.value)) } else if let number = Double(to.replacingOccurrences(of: ",", with: ".")) { set(.number(number)) } else if to.isEmpty { set(nil) }
            }
        case .condition(let anyList): addCondition(field, line, isSet ? value : nil, anyList: anyList)
        case .answer: addAnswer(field, line, isSet ? value : nil)
        case .format: box(field.placeholder ?? "#,##0.00")
        case .image: box(field.placeholder ?? "https://")
        case .slot: box(field.placeholder ?? "page.region")
        case .colour where !Self.isChosenFrom(path): addColour(field, line, value: value, isSet: isSet, help: help)
        case .colour:
            // The theme's first, by name, so a page follows the theme; any other after.
            // A piece of a design takes a colour by its part in the theme, and one that a row gives.
            let isPiece = SitePiece.path(holding: path) != nil, named = isPiece ? context.workspace.roles : context.workspace.colours, now = value?.stringValue
            // A swipe's is kept by its role alone ("warning"), and a role may be one the menu doesn't offer.
            let colour = named.first { $0.name == now } ?? now.flatMap(context.workspace.colour(ofRole:))
            put("colour", [
                "shown": .string(colour?.label ?? now.map { $0.contains("{") ? SiteTemplate($0).plain { SiteValue.label($0, among: []) } : $0 } ?? "Default"), "ink": .string(isSet ? "text" : "mutedText"),
                "colour": .string((colour?.colour ?? CmsCss.color(now)).map(CmsHex.of) ?? ""),
                "options": .array([.object(["id": .string(""), "label": .string("Default"), "isChosen": Self.yes(now == nil)])]
                    + named.map { .object(["id": .string($0.name), "label": .string($0.label), "colour": .string(CmsHex.of($0.colour)), "isChosen": Self.yes($0.name == now)]) }),
            ]) { _, to in set(to.isEmpty ? nil : .string(to)) }
        case .query, .mutation, .table, .grid: choice(context.names(field.kind.names), none: field.emptyLabel ?? "None")
        case .columnDefs, .columnView: choice(context.names(field.kind.names), none: field.emptyLabel ?? "Its own")
        case .cardView: choice(context.names(field.kind.names), none: field.emptyLabel ?? "Automatic")
        case .column(let queryKey):
            // By what a person would call it, with what it says now: of the list named beside it, or else the block's.
            let values = fillings.values(of: context.source(queryKey, at: path))
            // Part of another list's row is no value of this one's, unless it is what somebody wrote.
            let names = (values.list + values.codes).map(\.name).filter { !$0.contains(".") || $0 == words }
            guard !names.isEmpty else { return box("column", isCode: true) }
            func says(_ name: String) -> String? { values.sample(of: name) }
            let options = names.map { name in (value: name, label: values.label(name) + (says(name).map { " · \($0.count > 28 ? $0.prefix(27) + "…" : $0)" } ?? "")) }
            var cells = Self.choices(options, none: field.emptyLabel ?? "None", now: words, isSet: isSet)
            if names.contains(words) { cells["shown"] = .string(values.label(words)) }
            put("choice", cells) { _, to in pick(to) }
        // Several settings, on lines of their own (`SiteLines.addInside`); and `value` is settled before it gets here.
        case .group, .list, .pairs, .words, .typography, .styledText, .choices, .columns, .link, .value: break
        }
    }

    /// One of several names. One that is no longer there is shown, not silently dropped; one the app gives was never the site's.
    static func choices(_ options: [(value: String, label: String)], none: String?, now: String, isSet: Bool) -> [String: CmsJSON] {
        var all = none.map { [("", $0)] } ?? []
        if !now.isEmpty, !options.contains(where: { $0.value == now }) { all.append((now, now.hasPrefix("host:") ? "\(SiteFieldShape.words(String(now.dropFirst(5)))) (from the app)" : "\(now) (missing)")) }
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
