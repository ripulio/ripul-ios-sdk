import Foundation
import RipulCmsCore
import RipulCmsUI

/// What a text box looks like: what tells two of them apart at a glance.
///
/// They are looked at as they come out (`SiteBoxReader`), and not as they are set. A site never says "text box": counted by their
/// settings WAC Next had 245 of them, or 165, or 282. Drawn, it has 121.
struct SiteBoxLook: SiteLooking {
    enum Place: String, Sendable { case over, before, none }
    enum Frame: Hashable, Sendable {
        /// On a ground of its own, in this colour.
        case filled(String)
        case line, bare
    }
    typealias Words = SiteLettered

    var name: Place
    var nameWords: Words?
    var typed: Words
    /// What is typed stands at the end of the line.
    var isAtEnd = false
    var frame: Frame
    /// Made for several lines.
    var isTall = false
}

// MARK: - In words

extension SiteBoxLook {
    private var frameWords: String {
        switch frame {
        case .filled(let css): SiteLettered.word(css) + " box"
        case .line: "line under"
        case .bare: name == .before ? "no line" : "no box"
        }
    }

    /// What is said of it, what tells most first. The first two are its name, and the rest are said where another has the same.
    var said: [String] {
        let ink = SiteLettered.word(typed.ink) + " words"
        let first = name == .before ? ["name on the left", frameWords] : [frameWords, ink]
        return first + [name == .before ? ink : name == .none ? "no name" : "name over it", isTall ? "several lines" : "one line", isAtEnd ? "typed on the right" : "typed on the left",
                        "\(SiteLettered.weight(typed.weight)) words", "size \(typed.size.formatted(.number.precision(.fractionLength(0...1))))"]
            + (nameWords.map { ["\(SiteLettered.word($0.ink)) name", "\(SiteLettered.weight($0.weight)) name", "name size \($0.size.formatted(.number.precision(.fractionLength(0...1))))"] } ?? [])
    }

    static let usual: Set<String> = ["name over it", "one line"]
    var colours: [String] { [typed.ink, nameWords?.ink].compactMap(\.self) }

    /// What it has that the other hasn't, and how far apart they are.
    func unlike(_ other: SiteBoxLook) -> (words: [String], distance: Int) {
        var words: [String] = [], distance = 0
        func add(_ said: String, _ far: Int) { words.append(said); distance += far }
        if frame != other.frame {
            switch (frame, other.frame) {
            case (.filled(let css), _): add("a \(SiteLettered.word(css)) box", 3)
            case (.line, _): add("a line under", 3)
            case (.bare, .line): add("no line under", 3)
            case (.bare, _): add("no box", 3)
            }
        }
        if name != other.name { add(name == .over ? "the name over it" : name == .before ? "the name on the left" : "no name over it", 3) }
        if typed.ink != other.typed.ink { add(SiteLettered.word(typed.ink) == SiteLettered.word(other.typed.ink) ? "words in another \(SiteLettered.word(typed.ink))" : "\(SiteLettered.word(typed.ink)) words", 2) }
        if typed.weight != other.typed.weight { add(typed.weight < other.typed.weight ? "lighter words" : "heavier words", 1) }
        if typed.size != other.typed.size { add(typed.size < other.typed.size ? "smaller words" : "larger words", 1) }
        if isAtEnd != other.isAtEnd { distance += 1; if name == other.name { words.append(isAtEnd ? "what is typed on the right" : "what is typed on the left") } }
        if let mine = nameWords, let theirs = other.nameWords, mine != theirs {
            add(mine.ink != theirs.ink ? "its name in another colour" : mine.size != theirs.size ? "a \(mine.size < theirs.size ? "smaller" : "larger") name" : "a \(mine.weight < theirs.weight ? "lighter" : "heavier") name", 1)
        }
        if isTall != other.isTall { distance += 1; if words.isEmpty { words.append(isTall ? "room for several lines" : "room for one line") } }
        return (words, distance)
    }
}

// MARK: - A form all at once

extension SiteForm {
    /// What makes a box wait, shut or open something by itself.
    private static let waits: Set<String> = ["showWhen", "conditional", "visibleWhen", "readOnlyWhen", "lockWhenBound", "needs", "autoOpen", "requiresPlan"]

    /// A saved action whose form has everything on one page at once: each of its steps, what is folded away, and what waits for an
    /// answer. Each box is as it is set, and comes out as it does on its own form.
    static func whole(_ kept: [String: CmsJSON]) -> [String: CmsJSON] {
        var out = kept, action = kept.object("action") ?? [:]
        func open(_ sections: CmsJSON?) -> [CmsJSON] {
            (sections?.arrayValue ?? []).compactMap(\.objectValue).map { section in
                var section = section.filter { !waits.contains($0.key) }
                if section["collapsible"] != nil || section["collapsed"] != nil { section["collapsed"] = .bool(false) }
                return .object(section)
            }
        }
        var boxes = (action["inputs"]?.arrayValue ?? []).map { box in (box.objectValue ?? [:]).filter { !waits.contains($0.key) } }
        if var form = action.object("form") {
            let sections = open(form["sections"]) + (form["steps"]?.arrayValue ?? []).flatMap { open($0[["sections"]]) }
            // One with no place on a form that has a layout is what the page gives it as it opens: the record's own number, as a rule.
            func names(_ value: CmsJSON) -> [String] { value.stringValue.map { [$0] } ?? value.arrayValue?.flatMap(names) ?? value.objectValue?["row"].map(names) ?? [] }
            let placed = Set(sections.flatMap { names($0[["items"]] ?? .null) })
            if !placed.isEmpty { for index in boxes.indices where !placed.contains(boxes[index].string("name") ?? "") { boxes[index]["hidden"] = .bool(true) } }
            // Its steps are gone, and with them what opens or asks by itself, or is read again from a server.
            for key in ["steps", "start", "finishLater", "editSessionSlug", "presets", "confirmOnSubmit", "requireAny", "progress", "minCardHeight"] { form[key] = nil }
            form["sections"] = .array(sections)
            action["form"] = .object(form)
        }
        action["inputs"] = .array(boxes.map(CmsJSON.object))
        out["action"] = .object(action)
        return out
    }

    /// What somebody might type in it: its own hint, where that is an example. Nil for what isn't typed.
    static func likely(_ box: [String: CmsJSON]) -> CmsJSON? {
        guard box["options"] == nil || box["options"] == .null, box["optionsQuery"] == nil || box["optionsQuery"] == .null else { return nil }
        switch box.string("type") {
        case "integer": return .number(12)
        case "float", "number", "numeric", "decimal", "money": return .number(12.5)
        case "string", "text", nil: break
        default: return nil
        }
        let hint = box.string("placeholder") ?? "", name = name(of: box).lowercased()
        if hint.lowercased().hasPrefix("e.g.") || hint.lowercased().hasPrefix("eg.") || hint.lowercased().hasPrefix("for example") {
            let example = hint.split(separator: " ", maxSplits: hint.lowercased().hasPrefix("for example") ? 2 : 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if !example.isEmpty { return .string(example) }
        }
        for (part, words) in [("email", "alex@example.com"), ("note", "Swapped with Sam"), ("full name", "Alex Smith"), ("first name", "Alex"), ("preferred name", "Alex"), ("phone", "07700 900123"), ("address", "12 High Street"), ("location", "12 High Street"),
                              ("job name", "Example shop"), ("title", "Team lunch"), ("name", "Night shift")] where name.contains(part) { return .string(words) }
        return .string("Example")
    }
}

extension SiteDocument {
    /// The forms people meet: those with a layout, and those that a page opens as one. An action that a button runs asks for nothing.
    var forms: [String] {
        var opened: Set<String> = []
        func look(_ value: CmsJSON) {
            switch value {
            case .object(let object):
                for (key, value) in object { if let slug = value.stringValue { if ["form", "itemForm", "mutationSlug"].contains(key) { opened.insert(slug) } } else { look(value) } }
            case .array(let list): list.forEach(look)
            default: break
            }
        }
        (json["pages"]?.arrayValue ?? []).forEach(look)
        return (json["mutations"]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { kept in
            guard let slug = kept.string("slug"), let action = kept.object("action") else { return nil }
            let form = action.object("form"), isLaidOut = form?["sections"]?.arrayValue?.isEmpty == false || form?["steps"]?.arrayValue?.isEmpty == false
            let asks = (action["inputs"]?.arrayValue ?? []).compactMap(\.objectValue).contains { $0.bool("hidden") != true && (isLaidOut || $0.string("label")?.isEmpty == false) }
            return asks && (isLaidOut || opened.contains(slug)) ? slug : nil
        }
    }
}
