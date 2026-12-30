#if os(iOS)
import SwiftUI
import RipulCmsUI

/// The text a value is being put in, or one value of a text that is being looked at. What there is to choose stands under
/// the text's own row, so that the text and what it says now stay in sight.
struct SiteChoosing: Equatable {
    let path: [SiteKey]
    /// The value that was tapped, by its place among the text's. Nil: one is being put in.
    var value: Int?
    /// The text was being typed in, and is to be again.
    var wasTyping = false
    var find = ""
    /// Ids, colours and pictures too.
    var showsCodes = false
    /// Which of the rows the text is drawn from is shown.
    var row = 0
}

/// A text as its rows need it: its words and values now, and what fills them in.
@MainActor
struct SiteFilledText {
    let phrase: SitePhrase
    let template: SiteTemplate
    let filling: SiteFilling
    let context: SiteFieldContext
    let memory: SiteSettingsMemory

    var choosing: SiteChoosing? { memory.choosing.flatMap { $0.path == phrase.path ? $0 : nil } }
    var listName: String { filling.source.list.map(context.workspace.title(ofQuery:)) ?? "" }
    private var path: String { SiteSettingsRows.name(phrase.path) }
    private var isOfItsCard: Bool { !filling.source.isOfRepeat && filling.source.inside.isEmpty }

    /// The row shown: the one that was turned to, or the one that was picked on the page. A list with no card picked in it is
    /// shown by the first that has something to say.
    var row: Int { choosing.flatMap { filling.drawn.indices.contains($0.row) ? $0.row : nil } ?? (filling.isOfCards ? 0 : filling.saying(template.text)) }

    /// What some of its rows are called: what the card of each says first, or the first thing its list has to say.
    func names(_ rows: Range<Int>) -> [String] {
        let item = context.workspace.editor.item ?? (phrase.path.count > 3 ? SiteItem(SitePart(path: Array(phrase.path[..<3])), in: context.block) : nil)
        let own = isOfItsCard ? item?.firstWords.flatMap { $0.text.contains("{") ? $0.text : nil } : nil, first = own ?? filling.values.list.first.map { "{\($0.name)}" }
        return rows.map { row in first.flatMap { says($0, in: row) } ?? "Row \(row + 1)" }
    }
    func name(_ row: Int) -> String { names(row..<(row + 1))[0] }

    func says(_ text: String, in row: Int) -> String? { filling.drawn.indices.contains(row) ? filling.drawn[row].reads(text) : nil }

    /// "Shows “KFC” here". Nothing is said of a text with no values, nor before its list is there.
    var shows: String {
        guard !template.values.isEmpty, filling.list != .waiting, !filling.drawn.isEmpty else { return "" }
        // Said of one like it, and not of anything on the page.
        if filling.isGiven { return says(template.text, in: 0).map { "Such as “\($0)”" } ?? "" }
        let row = row, place = row > 0 && choosing != nil ? "for \(name(row))" : "here"
        return says(template.text, in: row).map { "Shows “\($0)” \(place)" } ?? "Shows nothing \(place)"
    }

    /// What is wrong with it, for the line under it.
    var warning: String {
        let missing = template.values.map(\.name).filter(filling.values.isMissing).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard !missing.isEmpty else { return "" }
        let names = missing.map { "“\($0)”" }.joined(separator: " or ")
        if filling.isGiven { return "This text is told nothing called \(names), so \(missing.count == 1 ? "it shows" : "they show") nothing." }
        return "Nothing \(filling.isOfForm ? "on this form" : "in \(listName)") is called \(names), so \(missing.count == 1 ? "it shows" : "they show") nothing."
    }

    var tags: [SiteTagLook] {
        template.values.enumerated().map { index, value in
            let isMissing = filling.values.isMissing(value.name)
            return SiteTagLook(label: isMissing ? value.name : filling.values.label(value.name), state: choosing?.value == index ? .open : isMissing ? .missing : .usual)
        }
    }

    /// There is something to put in it: a list of its own, or it has a value already. A text that only a date could go in
    /// says so once somebody types in it.
    var canPutIn: Bool { filling.source.list != nil || filling.isGiven || filling.isOfForm || !template.values.isEmpty || memory.typing == phrase.path || choosing != nil }

    // MARK: Changes

    private func change(_ name: String, _ make: (SiteTemplate) -> SiteTemplate) {
        // As the site has it now: what this row was drawn with can be a letter behind.
        let now = context.site.block(context.ref).flatMap { context.text(of: phrase, in: $0) } ?? template.text
        // By itself, to be undone by itself.
        context.say(make(SiteTemplate(now)).text, in: phrase, name: name, isTyped: false)
    }

    func put(_ value: SiteTemplate.Value, called label: String) {
        guard let choosing else { return }
        if let index = choosing.value {
            change("Change to \(label)") { $0.changing(index, to: value) }
        } else {
            change("Add \(label) to \(phrase.label)") { now in
                // Where somebody is typing. Where they once were is nowhere they can see: then it goes after the rest.
                let end = now.shown.utf16.count, (next, place) = now.putting(value, in: choosing.wasTyping ? memory.places[path] ?? end..<end : end..<end)
                memory.places[path] = place..<place
                return next
            }
        }
        memory.choosing = nil
        #if targetEnvironment(macCatalyst)
        context.workspace.types = phrase.path
        #else
        // The keyboard comes back where it was, and not where it was not.
        if choosing.wasTyping { context.workspace.types = phrase.path }
        #endif
    }

    func write(_ index: Int, as format: String?, called label: String) {
        change("Change how \(label) is written") { now in now.values.indices.contains(index) ? now.changing(index, to: .init(now.values[index].name, as: format)) : now }
    }

    func take(_ index: Int, called label: String) {
        change("Take \(label) out of \(phrase.label)") { $0.without(index) }
        memory.places[path] = nil
        memory.choosing = nil
    }

    /// Insert, or a tag, was pressed in the text's own row. Pressed again, what it opened is put away.
    func press(_ what: String, _ to: String) {
        let index = what == "tag" ? Int(to) : nil, isOpen = choosing != nil && choosing?.value == index
        // From one of its values to another, or to the list, the keyboard is away already.
        let wasTyping = memory.typing == phrase.path || choosing?.wasTyping == true
        let next = SiteChoosing(path: phrase.path, value: index, wasTyping: wasTyping, row: row)
        withAnimation(.snappy) { memory.choosing = isOpen ? nil : next }
        #if !targetEnvironment(macCatalyst)
        // What there is to choose has the keyboard's room.
        if !isOpen { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        #endif
    }
}

extension SiteSettingsRows {
    /// Under a text: what can be put in it, or how the value that was tapped is written.
    mutating func addValues(of text: SiteFilledText) {
        guard let choosing = text.choosing else { return }
        let style = memory.style ?? SiteValueStyle(of: .object(context.site.json))
        memory.style = style
        guard let index = choosing.value else { return addList(of: text, style) }
        guard text.template.values.indices.contains(index) else { return }
        let value = text.template.values[index], label = text.filling.values.label(value.name)
        if text.filling.values.isMissing(value.name) { addList(of: text, style) } else { addWays(of: text, index, label, style) }
        put(id(text, "out"), "remove", "Take \(text.filling.values.isMissing(value.name) ? "“\(value.name)”" : label) out", depth: 1) { _, _ in text.take(index, called: label) }
    }

    private func id(_ text: SiteFilledText, _ what: String) -> String { "\(Self.name(text.phrase.path))|\(what)" }

    // MARK: What there is

    private mutating func addList(of text: SiteFilledText, _ style: SiteValueStyle) {
        let choosing = text.choosing ?? SiteChoosing(path: text.phrase.path), filling = text.filling, memory = memory, row = text.row, isFinding = !choosing.find.isEmpty
        let found = filling.values.finding(choosing.find), many = filling.drawn.count

        func add(_ value: SiteValue, to rows: inout SiteSettingsRows) {
            let written = filling.isWritten ? value.usual(style) : SiteTemplate.Value(value.name), said = text.says(written.written, in: row)
            rows.put(rows.id(text, "value|\(value.name)"), "value", value.label, depth: 1, ["shown": .string(said ?? "Nothing"), "testId": .string("Sites.value.\(value.name)")]) { _, _ in
                withAnimation(.snappy) { text.put(written, called: value.label) }
            }
        }

        if filling.isGiven {
            put(id(text, "from"), "heading", "What it can say", depth: 1, ["testId": .string("Sites.values.from")])
            for value in found.list { add(value, to: &self) }
        }
        if filling.source.list != nil || filling.isOfForm {
            put(id(text, "from"), "heading", filling.isOfForm ? "Answers on this form" : "From \(text.listName)", depth: 1, ["who": .string(many > 1 ? text.name(row) : ""), "testId": .string("Sites.values.from")]) { _, to in
                memory.choosing?.row = (row + (Int(to) ?? 1) + many) % many
            }
            if filling.values.list.count + filling.values.codes.count > 7 {
                put(id(text, "find"), "find", "Find a value", depth: 1, ["value": .string(choosing.find), "hint": .string("Find a value")]) { _, to in memory.choosing?.find = to }
            }
            for value in found.list { add(value, to: &self) }
            if isFinding || choosing.showsCodes { for value in found.codes { add(value, to: &self) } }
            if !isFinding, !found.codes.isEmpty {
                put(id(text, "more"), "more", choosing.showsCodes ? "Fewer" : "\(found.codes.count) more" + (filling.isOfForm ? "" : ": ids, colours, yes or no"), depth: 1, ["turn": .number(choosing.showsCodes ? 90 : 0)]) { _, _ in
                    withAnimation(.snappy) { memory.choosing?.showsCodes.toggle() }
                }
            }
            switch filling.list {
            case .waiting: put(id(text, "none"), "nothing", "What is in this list shows here once the page has it.", depth: 1)
            case .empty: put(id(text, "none"), "nothing", "This list has nothing in it yet, so there is nothing to choose.", depth: 1)
            default: if isFinding, found.list.isEmpty, found.codes.isEmpty { put(id(text, "none"), "nothing", "Nothing \(filling.isOfForm ? "on this form" : "in this list") is called “\(choosing.find)”.", depth: 1) }
            }
        }
        if filling.isWritten, !found.always.isEmpty {
            put(id(text, "always"), "heading", filling.isOfForm ? "Worked out from them" : "Always there", depth: 1)
            for value in found.always { add(value, to: &self) }
        }
    }

    // MARK: One of them

    private mutating func addWays(of text: SiteFilledText, _ index: Int, _ label: String, _ style: SiteValueStyle) {
        let filling = text.filling, value = text.template.values[index], rows = filling.drawn.indices
        func written(_ format: String?) -> String { SiteTemplate.Value(value.name, as: format).written }

        // Each way with what it says, and none that says what another does.
        var ways: [(way: SiteValue.Way, says: [String?])] = []
        if filling.isWritten {
            var all = filling.values[value.name]?.ways(style) ?? []
            if !all.contains(where: { $0.format == value.format }) { all.append(.init(format: value.format, words: value.format == nil ? "as it comes" : "as it is now")) }
            for way in all {
                let says = rows.map { text.says(written(way.format), in: $0) }
                if let same = ways.firstIndex(where: { $0.says == says }) { if way.format == value.format { ways[same].way = way } } else { ways.append((way, says)) }
            }
        }
        if ways.count > 1 {
            // The row shown may have none of it.
            let sample = rows.contains(text.row) && text.says(value.written, in: text.row) != nil ? text.row : filling.saying(value.written)
            put(id(text, "how"), "heading", "How it’s written", depth: 1)
            for (way, says) in ways {
                let isOn = way.format == value.format
                put(id(text, "way|\(way.format ?? "")"), "way", (says.indices.contains(sample) ? says[sample] : nil) ?? "Nothing", depth: 1,
                    ["shown": .string(way.words), "isOn": Self.yes(isOn), "says": .string(isOn ? "Chosen" : ""), "testId": .string("Sites.way.\(way.format ?? "")")]) { _, _ in text.write(index, as: way.format, called: label) }
            }
        }
        if filling.isWritten, filling.source.list != nil || filling.isOfForm, filling.values.always.allSatisfy({ $0.name != value.name }) {
            let going = text.template.wordsGoing(with: index, inLayout: filling.source.isInLayout)
            let goes = going.map { $0.isEmpty ? "it’s left out" : "it’s left out, and the \($0.map { "“\($0)”" }.joined(separator: " and ")) with it" } ?? "this text is left out"
            put(id(text, "blank"), "nothing", "When there’s nothing to show, \(goes).", depth: 1)
        }
        if rows.count > 1 {
            put(id(text, "each"), "heading", "How each one reads", depth: 1)
            let shown = 8
            for (row, name) in text.names(0..<min(shown, rows.count)).enumerated() {
                let says = text.says(text.template.text, in: row)
                // The words that name it say no more a second time.
                put(id(text, "each|\(row)"), "reading", name, depth: 1, ["shown": .string(says == name ? "" : says ?? "Nothing"), "testId": .string("Sites.reads.\(name)")])
            }
            if rows.count > shown { put(id(text, "each|more"), "nothing", "And \(rows.count - shown) more.", depth: 1) }
        }
    }
}
#endif
