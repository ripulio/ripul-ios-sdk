import Foundation
import RipulCmsUI

/// A form, looked at and changed as if it were a block.
///
/// It is on no page. A site keeps it with what it saves (`mutations[].action`): its boxes in `inputs`, each with what it is sent
/// as, and how they are laid out in `form`. Here the two are one block of the type `form`, whose settings are the layout's with
/// `inputs` beside them, so that whatever is known of a block's settings is known of a form's (Peter, 29 December 2026: "I cannot
/// tap on the form to bring up a property inspector").
extension SiteBlockRef {
    /// `pageId`: the page it is open over.
    init(form slug: String, over pageId: String) { self.init(pageId: pageId, blockId: CmsBlockPlaces.blockId(ofForm: slug)) }
    /// The saved action that keeps it. Nil for a block.
    var form: String? { CmsBlockPlaces.form(ofBlock: blockId) }
}

extension SiteDocument {
    /// The type a form goes by among the kinds of block.
    static let formType = "form"

    private var mutations: [CmsJSON] { json["mutations"]?.arrayValue ?? [] }

    func form(_ slug: String) -> [String: CmsJSON]? {
        guard let kept = mutations.lazy.compactMap(\.objectValue).first(where: { $0.string("slug") == slug }), let action = kept.object("action") else { return nil }
        return SiteForm.shown(action, id: CmsBlockPlaces.blockId(ofForm: slug), name: kept.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? SiteFieldShape.words(slug))
    }

    @discardableResult
    mutating func changeForm(_ slug: String, _ change: (inout [String: CmsJSON]) -> Void) -> Bool {
        guard let index = mutations.firstIndex(where: { $0.objectValue?.string("slug") == slug }), let kept = mutations[index].objectValue, let action = kept.object("action"),
              let before = form(slug) else { return false }
        var block = before
        change(&block)
        guard block != before else { return true }
        if block["name"] != before["name"] { set(["mutations", .index(index), "name"], to: block["name"]) }
        set(["mutations", .index(index), "action"], to: .object(SiteForm.kept(block, was: action)))
        return true
    }

    /// The pages it opens from, in the order the site keeps them.
    func pages(opening slug: String) -> [String] {
        func opens(_ value: CmsJSON) -> Bool {
            switch value {
            case .object(let object):
                object.contains { key, value in
                    if case .string(let named) = value { return named == slug && (key == "form" || key == "itemForm" || !key.hasPrefix("delete") && SiteFieldShape.names(key) == "mutation") }
                    return opens(value)
                }
            case .array(let list): list.contains(where: opens)
            default: false
            }
        }
        return rawPages.compactMap(\.objectValue).filter { opens(.object($0)) }.compactMap { $0.string("id") }
    }
}

enum SiteForm {
    // MARK: - As it is shown, and as it is kept

    /// What a button says where the site doesn't. Shown as if it were set, so that a tap on the word finds the setting that would
    /// change it, and not written down until it is another.
    private static let usual = (save: CmsJSON.string("Save"), next: CmsJSON.string("Continue"))

    /// It opens under no header: kept as false, among the names of those there are.
    static let noHeader = CmsJSON.string("none")

    static func shown(_ action: [String: CmsJSON], id: String, name: String) -> [String: CmsJSON] {
        var props = action.object("form") ?? [:]
        if says(props["submitLabel"]) == nil, action["payment"] == nil { props["submitLabel"] = usual.save }
        if props["masthead"] == .bool(false) { props["masthead"] = noHeader }
        if let steps = props["steps"]?.arrayValue {
            props["steps"] = .array(steps.enumerated().map { index, step in
                index == steps.count - 1 || step.objectValue == nil || says(step[["nextLabel"]]) != nil ? step : step.setting(["nextLabel"], to: usual.next) ?? step
            })
        }
        // A choice with no words of its own is known by what it is saved as.
        props["inputs"] = .array((action["inputs"]?.arrayValue ?? []).map(named))
        return ["id": .string(id), "type": .string(SiteDocument.formType), "name": .string(name), "props": .object(props)]
    }

    private static func says(_ value: CmsJSON?) -> String? { value?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }

    private static func named(_ box: CmsJSON) -> CmsJSON {
        var box = box
        for (index, choice) in (box[["options", "choices"]]?.arrayValue ?? []).enumerated() where says(choice[["label"]]) == nil {
            box = box.setting(["options", "choices", .index(index), "label"], to: choice[["value"]]) ?? box
        }
        if let fields = box[["fields"]]?.arrayValue { box = box.setting(["fields"], to: .array(fields.map(named))) ?? box }
        return box
    }

    /// The action as the site is to keep it, from the block it was shown as. What was only shown is left out again.
    static func kept(_ block: [String: CmsJSON], was action: [String: CmsJSON]) -> [String: CmsJSON] {
        var props = block.object("props") ?? [:], out = action
        let form = action.object("form") ?? [:]
        out["inputs"] = props.removeValue(forKey: "inputs").map { .array(($0.arrayValue ?? []).map { unnamed($0, was: action["inputs"]?.arrayValue ?? []) }) }
        if action["inputs"] == nil, out["inputs"] == .array([]) { out["inputs"] = nil }
        if form["submitLabel"] == nil, props["submitLabel"] == usual.save { props["submitLabel"] = nil }
        if props["masthead"] == noHeader { props["masthead"] = .bool(false) }
        if let steps = props["steps"]?.arrayValue {
            let before = form["steps"]?.arrayValue ?? []
            // One that said so itself goes on saying it.
            let own = before.filter { says($0[["nextLabel"]]) != nil }.compactMap { $0.setting(["nextLabel"], to: nil) }
            props["steps"] = .array(steps.map { step in
                guard step[["nextLabel"]] == usual.next, let bare = step.setting(["nextLabel"], to: nil), !own.contains(bare) else { return step }
                return bare
            })
        }
        out["form"] = props.isEmpty && action["form"] == nil ? nil : .object(props)
        return out
    }

    private static func unnamed(_ box: CmsJSON, was before: [CmsJSON]) -> CmsJSON {
        var box = box
        let old = before.first { $0[["name"]] == box[["name"]] }
        // By what it is saved as: their order may be another now.
        let said = (old?[["options", "choices"]]?.arrayValue ?? []).filter { says($0[["label"]]) != nil }.compactMap { $0[["value"]] }
        for (index, choice) in (box[["options", "choices"]]?.arrayValue ?? []).enumerated() {
            guard let value = choice[["value"]], choice[["label"]] == value, !said.contains(value) else { continue }
            box = box.setting(["options", "choices", .index(index), "label"], to: nil) ?? box
        }
        if let fields = box[["fields"]]?.arrayValue { box = box.setting(["fields"], to: .array(fields.map { unnamed($0, was: old?[["fields"]]?.arrayValue ?? []) })) ?? box }
        return box
    }

    // MARK: - What it says

    /// Of the texts in a form's settings, those that are words. What a choice is saved as may look like one ("Monday"), and so may
    /// what a list's rows are asked for.
    static func read(_ phrases: [SitePhrase]) -> [SitePhrase] {
        phrases.compactMap { phrase in
            guard phrase.path.last != "value", phrase.path.last != "name", !phrase.path.contains("optionsQuery") || ["emptyChoice", "create", "suggest"].contains(where: phrase.path.contains) else { return nil }
            guard !phrase.isWords, case .key(let key)? = phrase.path.last, words.contains(key) else { return phrase }
            return SitePhrase(path: phrase.path, label: phrase.label, text: phrase.text, isWords: true)
        }
    }
    /// What a form has words in, and no other block.
    private static let words: Set<String> = ["question", "previousSummary", "collapsedHint", "prefix", "suffix", "amount", "ask", "note", "hide"]

    // MARK: - A box

    /// What sort of box it is, by the names `nativeForms.ts` has for them (`BoxKind`).
    static func kind(of box: [String: CmsJSON]) -> String {
        let type = box.string("type") ?? "string"
        if let own = ["list": "list", "dates": "days", "markdown": "long", "tags": "tags", "file": "file", "image": "file", "rating": "rating", "location": "place", "recurrence": "repeats", "json": "other", "blob": "other"][type] { return own }
        if type == "integer", ["seconds", "minutes"].contains(box.string("unit") ?? "") { return "length" }
        if type == "string", box.bool("multiline") == true { return "long" }
        let hasChoices = !(box.object("options")?["choices"]?.arrayValue ?? []).isEmpty
        if box["optionsQuery"]?.objectValue != nil || type != "boolean" && hasChoices || box.string("choiceStyle") == "dayOfMonthGrid" { return "choice" }
        return ["integer": "number", "float": "number", "boolean": "toggle", "date": "date", "timestamp": "time", "time": "time"][type] ?? "text"
    }

    private static let symbols = [
        "text": "character.cursor.ibeam", "long": "text.alignleft", "number": "number", "length": "timer", "choice": "checklist", "toggle": "switch.2", "date": "calendar", "time": "clock", "list": "list.bullet.rectangle",
        "days": "calendar.badge.checkmark", "file": "photo", "place": "mappin.and.ellipse", "rating": "star", "repeats": "repeat", "tags": "tag",
    ]
    static func symbol(of box: [String: CmsJSON]) -> String { symbols[kind(of: box)] ?? "square" }

    /// Each thing on its list is filled in on a form of its own, with a box for each part. Of any other list the parts are how it is
    /// kept, and what draws it asks in its own way.
    static func hasOwnForm(_ box: [String: CmsJSON]) -> Bool {
        box.string("type") == "list" && ["listEditor", "amountMenu", "durationList", "timeRanges", "weeklySchedule", "phoneCalendar"].allSatisfy { (box[$0] ?? .null) == .null }
    }

    /// What a person calls it: its name on the form, or what it is saved as in words.
    static func name(of box: [String: CmsJSON]) -> String { says(box["label"]) ?? box.string("name").map { SiteValue.label($0, among: []) } ?? "Box" }

    /// What it is asked by, for a line under its name: "Typed in", "Picked from “Industries”".
    static func asks(_ box: [String: CmsJSON], list: (String) -> String) -> String {
        switch kind(of: box) {
        case "choice":
            if let query = box.object("optionsQuery")?.string("querySlug") { return "Picked from “\(list(query))”" }
            let count = box.object("options")?["choices"]?.arrayValue?.count ?? 0
            return count == 0 ? "Picked" : "Picked from \(count) choices"
        case "toggle": return "On or off"
        case "date": return "A date"
        case "time": return "A time"
        case "length": return "How long"
        case "list": return "As many as they add"
        case "days": return "Days"
        case "file": return box.string("type") == "image" ? "A picture" : "A file"
        case "place": return "A place"
        case "rating": return "Stars"
        case "repeats": return "How often"
        case "number": return "Typed in, a number"
        default: return "Typed in"
        }
    }

    /// Where its answer comes from, in a word or two.
    static func source(of box: [String: CmsJSON], list: (String) -> String) -> String {
        guard kind(of: box) == "choice" else { return "Their answer" }
        return box.object("optionsQuery")?.string("querySlug").map(list).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Its choices"
    }

    /// The choices it is written with, by what each is saved as.
    static func choices(of box: [String: CmsJSON]) -> [(value: String, label: String)] {
        (box.object("options")?["choices"]?.arrayValue ?? []).compactMap(\.objectValue).map { ($0["value"]?.displayString ?? "", says($0["label"]) ?? $0["value"]?.displayString ?? "") }
    }

    /// The boxes of a form as it is shown.
    static func boxes(in block: [String: CmsJSON]) -> [[String: CmsJSON]] { (block.object("props")?["inputs"]?.arrayValue ?? []).map { $0.objectValue ?? [:] } }
}

// MARK: - What is on it, inside what

/// One thing on a form, as the outline lists them: the form, its steps, its sections, their boxes, and the sums and links among
/// those.
struct SiteFormPart: Equatable, Identifiable, Sendable {
    enum Kind: String, Sendable { case form, step, section, row, box, sum, link, message }

    /// A list of the form's, and a place in it.
    struct Spot: Hashable, Sendable { var list: [SiteKey], index: Int }

    let kind: Kind
    /// Where its settings are. The form's own for the whole of it, and for boxes that stand side by side, which have none.
    let path: [SiteKey]
    let title: String
    let symbol: String
    let depth: Int
    /// What moves with it. Nil for what stays where it is.
    let spot: Spot?
    /// Where something put in it goes.
    var inside: [SiteKey]?
    /// How many things it holds.
    var count = 0
    /// The boxes it is or has in it, by their place in `inputs`.
    var boxes: Set<Int> = []

    var id: String { "\(kind.rawValue)/" + SiteForm.written(path) }
    /// What of the form is picked with it. Nil for the whole.
    var part: SitePart? { path.count > 1 ? SitePart(path: path) : nil }
    var canBePicked: Bool { kind != .row }
    /// "Box", "Section".
    var kindName: String {
        switch kind {
        case .form: "Form"
        case .step: "Step"
        case .section: "Section"
        case .row: "Side by side"
        case .box: "Box"
        case .sum: "Sum"
        case .link: "Link"
        case .message: "Message"
        }
    }
}

extension SiteForm {
    static func written(_ path: [SiteKey]) -> String { path.map { switch $0 { case .key(let key): key; case .index(let index): "\(index)" } }.joined(separator: "/") }

    static let inputs: [SiteKey] = ["props", "inputs"], sections: [SiteKey] = ["props", "sections"], steps: [SiteKey] = ["props", "steps"]

    /// A form from the top down. `asks`: the boxes it asks for as it is open now, where that is known; the page may have given it
    /// the others. `showing`: a part that has a line of its own because it is picked, whether or not it says anything.
    static func parts(of block: [String: CmsJSON], asks: Set<Int>? = nil, showing: [SiteKey]? = nil) -> [SiteFormPart] {
        let json = CmsJSON.object(block), all = boxes(in: block)
        let places = Dictionary(all.enumerated().compactMap { index, box in box.string("name").map { ($0, index) } }) { first, _ in first }
        var out: [SiteFormPart] = [], named = Set<Int>(), listed = Set<Int>()

        func isAsked(_ index: Int) -> Bool { all[index].bool("hidden") != true && asks?.contains(index) != false }
        func box(_ index: Int, _ depth: Int, _ spot: SiteFormPart.Spot?) {
            guard listed.insert(index).inserted else { return }
            let own = all[index], path = inputs + [.index(index)], fields = hasOwnForm(own) ? (own["fields"]?.arrayValue ?? []).compactMap(\.objectValue) : []
            out.append(SiteFormPart(kind: .box, path: path, title: name(of: own), symbol: symbol(of: own), depth: depth, spot: spot, count: fields.count, boxes: [index]))
            // What one thing of a list asks for.
            for (place, field) in fields.enumerated() where field.bool("hidden") != true {
                out.append(SiteFormPart(kind: .box, path: path + ["fields", .index(place)], title: name(of: field), symbol: symbol(of: field), depth: depth + 1, spot: nil, boxes: [index]))
            }
        }
        /// What there is of it on the form.
        func holds(_ entry: CmsJSON) -> Set<Int> {
            let names = entry.stringValue.map { [$0] } ?? (entry[["row"]]?.arrayValue ?? []).compactMap(\.stringValue)
            return Set(names.compactMap { places[$0] }.filter(isAsked))
        }
        func isThere(_ entry: CmsJSON) -> Bool { !holds(entry).isEmpty || ["summary", "total", "link", "message"].contains { entry.objectValue?[$0] != nil } }
        func entry(_ entry: CmsJSON, at path: [SiteKey], _ depth: Int, _ spot: SiteFormPart.Spot) {
            if let name = entry.stringValue { if let index = places[name], isAsked(index) { box(index, depth, spot) }; return }
            guard let own = entry.objectValue else { return }
            if let row = own["row"]?.arrayValue {
                let inside = row.enumerated().compactMap { place, name in name.stringValue.flatMap { places[$0] }.map { (place, $0) } }.filter { isAsked($0.1) }
                // One by itself stands beside nothing.
                if inside.count == 1 { return box(inside[0].1, depth, spot) }
                guard !inside.isEmpty else { return }
                out.append(SiteFormPart(kind: .row, path: path, title: "Side by side", symbol: "", depth: depth, spot: spot, inside: path + ["row"], count: row.count, boxes: Set(inside.map(\.1))))
                for (place, index) in inside { box(index, depth + 1, .init(list: path + ["row"], index: place)) }
                return
            }
            let kind: SiteFormPart.Kind = own["link"] != nil ? .link : own["message"] != nil ? .message : .sum, asked = lines(own).compactMap { $0.string("input").flatMap { places[$0] } }.filter(isAsked)
            out.append(SiteFormPart(kind: kind, path: path, title: title(ofEntry: own), symbol: kind == .link ? "arrow.up.right.square" : kind == .sum ? "sum" : "text.bubble", depth: depth, spot: spot))
            // A line that is tapped to change what it adds up asks for that by itself.
            for index in asked { named.insert(index); box(index, depth + 1, nil) }
        }
        func section(_ list: CmsJSON?, at path: [SiteKey], _ depth: Int) {
            for (index, one) in (list?.arrayValue ?? []).enumerated() {
                guard let own = one.objectValue else { continue }
                let entries = own["items"]?.arrayValue ?? [], here = path + [.index(index)], there = entries.enumerated().filter { isThere($1) }, spot = SiteFormPart.Spot(list: path, index: index)
                named.formUnion(entries.flatMap(holds))
                // With nothing on it to ask, the form doesn't draw it. One that everything was moved out of is there to be used again.
                if there.isEmpty, isPlain(own) || !entries.isEmpty, here != showing { continue }
                // A card with one thing on it and nothing to say is that thing: a line for each would push everything in for nothing.
                if there.count == 1, isPlain(own), here != showing { entry(there[0].element, at: here + ["items", .index(there[0].offset)], depth, spot); continue }
                out.append(SiteFormPart(kind: .section, path: here, title: title(ofSection: own, at: index), symbol: "rectangle.grid.1x2", depth: depth, spot: spot, inside: here + ["items"], count: entries.count,
                                        boxes: entries.reduce(into: []) { $0.formUnion(holds($1)) }))
                for (place, one) in entries.enumerated() { entry(one, at: here + ["items", .index(place)], depth + 1, .init(list: here + ["items"], index: place)) }
            }
        }

        out.append(SiteFormPart(kind: .form, path: ["props"], title: block.string("name") ?? "Form", symbol: "list.bullet.clipboard", depth: 0, spot: nil, boxes: Set(all.indices.filter(isAsked))))
        let stages = json[steps]?.arrayValue ?? []
        if stages.isEmpty {
            section(json[sections], at: sections, 1)
        } else {
            for (index, one) in stages.enumerated() {
                let own = one.objectValue ?? [:], here = steps + [.index(index)], held = (own["sections"]?.arrayValue ?? []).flatMap { $0[["items"]]?.arrayValue ?? [] }
                out.append(SiteFormPart(kind: .step, path: here, title: title(ofStep: own, at: index), symbol: "\(min(index + 1, 50)).circle", depth: 1, spot: .init(list: steps, index: index), inside: here + ["sections"],
                                        count: own["sections"]?.arrayValue?.count ?? 0, boxes: held.reduce(into: []) { $0.formUnion(holds($1)) }))
                section(one[["sections"]], at: here + ["sections"], 2)
            }
        }
        // Then the ones it doesn't lay out, as it draws them: all of them, where it lays out none.
        let isLaidOut = json[sections]?.arrayValue?.isEmpty == false || !stages.isEmpty
        for index in all.indices where !named.contains(index) && isAsked(index) && all[index]["fromComputed"] == nil {
            guard asks != nil || !isLaidOut && all[index].string("name") != "id" else { continue }
            box(index, 1, isLaidOut ? nil : .init(list: inputs, index: index))
        }
        return out
    }

    /// The lines of a sum, and its total.
    static func lines(_ sum: [String: CmsJSON]) -> [[String: CmsJSON]] { ((sum["summary"]?.arrayValue ?? []) + [sum["total"]].compactMap(\.self)).compactMap(\.objectValue) }

    /// It says nothing and does nothing of its own.
    private static func isPlain(_ section: [String: CmsJSON]) -> Bool {
        ["heading", "title", "description"].allSatisfy { says(section[$0]) == nil } && section.bool("collapsible") != true && ["choicePage", "summaryWhen", "summary"].allSatisfy { section[$0]?.objectValue == nil }
    }

    // MARK: What each is called

    static func title(ofSection own: [String: CmsJSON], at index: Int) -> String { says(own["heading"]) ?? says(own["title"]) ?? says(own["choicePage"]?[["title"]]) ?? "Section \(index + 1)" }
    static func title(ofStep own: [String: CmsJSON], at index: Int) -> String { says(own["title"]).map(plain) ?? says(own["question"]).map(plain) ?? "Step \(index + 1)" }
    static func title(ofEntry own: [String: CmsJSON]) -> String {
        if let link = own.object("link") { return says(link["title"]) ?? "Link" }
        if own["message"] != nil { return "What’s wrong with the answers" }
        return (says(own["total"]?[["label"]]) ?? says(own["summary"]?.arrayValue?.first?[["label"]])).map(plain) ?? "Sum"
    }
    /// By its own words, or by the names of what fills it in where it has none.
    private static func plain(_ words: String) -> String {
        guard words.contains("{") else { return words }
        let template = SiteTemplate(words)
        guard SitePhrase.hasWords(words) else { return template.plain { SiteValue.label($0, among: []) } }
        return template.pieces.map { if case .words(let said) = $0 { said } else { "" } }.joined().trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
    }

    /// Whatever is at a path of the form, and what kind of thing it is.
    static func called(at path: [SiteKey], in block: [String: CmsJSON]) -> (title: String, kind: String)? {
        guard case .index(let index)? = path.last, case .key(let list)? = path.dropLast().last, let own = CmsJSON.object(block)[path]?.objectValue else { return nil }
        return switch list {
        case "inputs", "fields": (name(of: own), "Box")
        case "sections": (title(ofSection: own, at: index), "Section")
        case "steps": (title(ofStep: own, at: index), "Step")
        case "items": (title(ofEntry: own), own["link"] != nil ? "Link" : own["message"] != nil ? "Message" : "Sum")
        case "choices": (says(own["label"]) ?? own["value"]?.displayString ?? "Choice", "Choice")
        case "summary": (says(own["label"]) ?? "Line", "Line")
        default: nil
        }
    }

    // MARK: - Moving things about

    /// The form with a thing of its moved to another place, and where that thing's settings are then. `to` counts its list as it is
    /// before the move, as a drag says it. Nil when it can't go there, or is there already.
    ///
    /// A box can go in any section, or stand by itself between two. A section stands among sections, and a step among steps.
    static func moving(_ part: SiteFormPart, to: SiteFormPart.Spot, in block: [String: CmsJSON]) -> (block: [String: CmsJSON], path: [SiteKey])? {
        let json = CmsJSON.object(block), from = part.spot, whole = from.flatMap { json[$0.list + [.index($0.index)]] }
        func last(_ list: [SiteKey]?) -> String { if case .key(let key)?? = list.map(\.last) { key } else { "" } }
        // One of a list's own boxes is a part of what each thing on that list is, and stays with it.
        guard part.path.count > 1, part.kind != .box || part.path.count == inputs.count + 1 else { return nil }
        if let from, from.list == to.list, to.index == from.index || to.index == from.index + 1 { return nil }
        let isEntry = [.box, .sum, .link, .message, .row].contains(part.kind), isAlone = isEntry && last(from?.list) == "sections"
        /// How a section names it: a box by its name, anything else as it is.
        let entry = isEntry ? part.kind == .box ? json[part.path + ["name"]] : json[part.path] : nil
        let puts: CmsJSON? = switch last(to.list) {
        case "steps": part.kind == .step ? whole : nil
        // By itself it is a card of its own.
        case "sections": part.kind == .section || isAlone ? whole : entry.map { .object(["items": .array([$0])]) }
        case "items": entry
        case "row": part.kind == .box ? entry : nil
        case "inputs": part.kind == .box && from?.list == inputs ? whole : nil
        default: nil
        }
        guard let puts else { return nil }

        var next = json, target = to
        // In first, so that the place it leaves can be told by a mark however the lists around it have moved.
        let mark = CmsJSON.string("\u{0}gone")
        if let from { next = next.setting((from.list + [.index(from.index)])[...], to: mark) ?? next }
        var list = next[to.list]?.arrayValue ?? []
        list.insert(puts, at: min(max(to.index, 0), list.count))
        next = next.setting(to.list[...], to: .array(list)) ?? next
        (next, target) = swept(next, mark, following: to)
        guard let moved = next.objectValue else { return nil }
        let there = target.list + [.index(target.index)]
        // A box is where it was among the boxes, wherever on the form it is drawn.
        return (moved, part.kind == .box ? to.list == inputs ? there : part.path : isEntry && last(to.list) == "sections" ? there + ["items", 0] : there)
    }

    /// Without what is marked as gone, nor a row or a plain card with nothing left in it.
    private static func swept(_ json: CmsJSON, _ mark: CmsJSON, following spot: SiteFormPart.Spot) -> (CmsJSON, SiteFormPart.Spot) {
        var out = json, spot = spot
        while let path = place(of: mark, in: out, at: []) {
            out = out.setting(path[...], to: nil) ?? out
            shift(&spot, past: path)
            // What held it, when it holds nothing now.
            var holder = Array(path.dropLast())
            if holder.last == "row", (out[holder]?.arrayValue ?? []).isEmpty { holder.removeLast(); out = out.setting(holder[...], to: mark) ?? out; continue }
            if holder.last == "items", (out[holder]?.arrayValue ?? []).isEmpty, let own = out[Array(holder.dropLast())]?.objectValue, isPlain(own) { holder.removeLast(); out = out.setting(holder[...], to: mark) ?? out }
        }
        return (out, spot)
    }

    private static func place(of mark: CmsJSON, in json: CmsJSON, at path: [SiteKey]) -> [SiteKey]? {
        if json == mark { return path }
        switch json {
        case .array(let list): return list.indices.lazy.compactMap { place(of: mark, in: list[$0], at: path + [.index($0)]) }.first
        case .object(let object): return object.lazy.compactMap { place(of: mark, in: $1, at: path + [.key($0)]) }.first
        default: return nil
        }
    }

    /// Where a place is once something before it has gone.
    private static func shift(_ spot: inout SiteFormPart.Spot, past gone: [SiteKey]) {
        guard case .index(let index)? = gone.last else { return }
        let list = Array(gone.dropLast()), whole = spot.list + [.index(spot.index)]
        guard whole.count > list.count, whole.starts(with: list), case .index(let own) = whole[list.count], own > index else { return }
        var next = whole
        next[list.count] = .index(own - 1)
        if case .index(let last)? = next.last { spot = .init(list: Array(next.dropLast()), index: last) }
    }

    /// Where a thing goes one place up or down.
    static func step(_ part: SiteFormPart, by step: Int, in block: [String: CmsJSON]) -> SiteFormPart.Spot? {
        guard let spot = part.spot, let list = CmsJSON.object(block)[spot.list]?.arrayValue else { return nil }
        if list.indices.contains(spot.index + step) { return .init(list: spot.list, index: step < 0 ? spot.index - 1 : spot.index + 2) }
        // Out of its section, to stand by itself before it or after it; and out of a row, into the section that has that.
        guard ["items", "row"].contains(spot.list.last), case .index(let holder)? = spot.list.dropLast().last else { return nil }
        return .init(list: Array(spot.list.dropLast(2)), index: step < 0 ? holder : holder + 1)
    }

    /// Where something dragged in the outline lands. `gap` counts the lines over the gap it was let go of in, with the ones that are
    /// dragged still in place. Nil when it can't go there.
    static func target(_ parts: [SiteFormPart], moving part: SiteFormPart, to gap: Int) -> SiteFormPart.Spot? {
        guard let start = parts.firstIndex(where: { $0.id == part.id }) else { return nil }
        let end = parts[(start + 1)...].firstIndex { $0.depth <= part.depth } ?? parts.count
        if gap > start, gap < end { return nil }  // into itself
        func isFor(_ list: [SiteKey]) -> Bool {
            switch (part.kind, list.last) {
            case (.step, "steps"), (.section, "sections"): true
            case (.box, "items"), (.box, "row"), (.box, "inputs"), (.sum, "items"), (.link, "items"), (.message, "items"), (.row, "items"): true
            case (.box, "sections"), (.sum, "sections"), (.link, "sections"), (.message, "sections"), (.row, "sections"): true
            default: false
            }
        }
        let above = parts.indices.last { $0 < gap && !(start..<end).contains($0) }.map { parts[$0] }
        let below = parts.indices.first { $0 >= gap && !(start..<end).contains($0) }.map { parts[$0] }
        // Between a section's own line and the first thing in it: that is the section's first place.
        if let above, let inside = above.inside, isFor(inside), below.map({ $0.depth > above.depth }) ?? true || above.count == 0 { return .init(list: inside, index: 0) }
        if let spot = below?.spot, isFor(spot.list), (below?.depth ?? 0) >= (above?.depth ?? 0) { return spot }
        // After the last of those that stand side by side is after them all: beside them is between two.
        if let spot = above?.spot, spot.list.last == "row", case .index(let row)? = spot.list.dropLast().last, case let list = Array(spot.list.dropLast(2)), isFor(list) { return .init(list: list, index: row + 1) }
        if let spot = above?.spot, isFor(spot.list) { return .init(list: spot.list, index: spot.index + 1) }
        // A section let go of among the boxes of another goes after that one.
        for one in parts[..<max(0, min(gap, parts.count))].reversed() where !(part.id == one.id) { if let spot = one.spot, isFor(spot.list) { return .init(list: spot.list, index: spot.index + 1) } }
        return below?.spot.flatMap { isFor($0.list) ? $0 : nil }
    }
}
