import Foundation
import RipulCmsCore
import RipulCmsUI

/// What a text box looks like: what tells two of them apart at a glance.
///
/// They are looked at as they come out (`SiteBoxReader`), and not as they are set. A site never says "text box": counted by their
/// settings WAC Next had 245 of them, or 165, or 282. Drawn, it has 121.
struct SiteBoxLook: Hashable, Sendable {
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
    /// What is so of a text box that looks like this, what tells most first.
    var facts: [SiteFact] {
        typealias Key = SiteFact.Key
        let word = switch frame {
        case .filled(let css): SiteLettered.word(css) + " box"
        case .line: "line under"
        case .bare: name == .before ? "no line" : "no box"
        }
        let frameId = switch frame { case .filled(let css): "filled " + css; case .line: "line"; case .bare: "bare" }
        let under = SiteFact(key: Key.under, label: "Its box", id: frameId, shown: word.capitalizedFirst, said: word, having: frame == .bare ? word : "a " + word, far: 3, isSeen: true)
        let ink = SiteFact(key: Key.ink, label: "Colour", id: typed.ink, shown: "\(SiteLettered.word(typed.ink).capitalizedFirst), \(typed.ink)", said: SiteLettered.word(typed.ink) + " words", far: 2, isSeen: true)
        let place = SiteFact(key: Key.name, label: "Its name", id: name.rawValue, shown: name == .over ? "Over it" : name == .before ? "On the left" : "None", said: name == .over ? "name over it" : name == .before ? "name on the left" : "no name",
                             isUsual: name == .over, having: name == .over ? "the name over it" : name == .before ? "the name on the left" : "no name over it", far: 3, isSeen: true)
        return (name == .before ? [place, under, ink] : [under, ink, place]) + [
            SiteFact(key: Key.lines, label: "Made for", id: isTall ? "several" : "one", shown: isTall ? "Several lines" : "One line", said: isTall ? "several lines" : "one line", isUsual: !isTall, having: isTall ? "room for several lines" : "room for one line", isQuiet: true, isSeen: true),
            SiteFact(key: Key.side, label: "Typed at", id: isAtEnd ? "end" : "start", shown: isAtEnd ? "The right" : "The left", said: isAtEnd ? "typed on the right" : "typed on the left", having: isAtEnd ? "what is typed on the right" : "what is typed on the left", isQuiet: name == .before, isSeen: true),
        ] + typed.facts().reversed() + (nameWords.map { words in [
            SiteFact(key: Key.nameInk, label: "Its name’s colour", id: words.ink, shown: "\(SiteLettered.word(words.ink).capitalizedFirst), \(words.ink)", said: SiteLettered.word(words.ink) + " name", having: "its name in another colour", isSeen: true),
            SiteFact(key: Key.nameWeight, label: "Its name’s weight", id: "\(words.weight)", shown: SiteLettered.weight(words.weight).capitalizedFirst, said: SiteLettered.weight(words.weight) + " name", number: Double(words.weight), larger: "a heavier name", smaller: "a lighter name", isSeen: true),
            SiteFact(key: Key.nameSize, label: "Its name’s size", id: words.sizeWords, shown: words.sizeWords, said: "name size \(words.sizeWords)", number: words.size, larger: "a larger name", smaller: "a smaller name", isSeen: true),
        ] } ?? [])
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
