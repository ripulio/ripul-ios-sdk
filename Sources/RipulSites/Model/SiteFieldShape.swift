import Foundation
import RipulCmsCore

/// How to edit a value nobody wrote an editor for: from the shape its block describes (JSON
/// Schema), or from what it holds now. Either way it comes out as the same settings every other
/// value has, so nothing on a site needs editing as code.
enum SiteFieldShape {
    typealias Field = SiteBlockCatalogue.Field

    /// What a setting's name says it names: "querySlug" is a query, "targetPageSlug" a page.
    static func names(_ key: String) -> String? {
        if key.hasSuffix("ageSlug") { return "pageSlug" }
        if key.hasSuffix("uerySlug") { return "query" }
        if key.hasSuffix("utationSlug") || key == "run" { return "mutation" }
        return nil
    }

    /// The same of one whose value is known to be words: "query" and "fallbackQuery" name a list then, and may be something
    /// else where it isn't.
    static func namesOfWords(_ key: String) -> String? { names(key) ?? (key == "query" || key.hasSuffix("Query") ? "query" : nil) }

    /// What it says it holds, where nobody has said: "titleColumn" names a value of a list, and "imageBackground" is a colour.
    static func isColumn(_ key: String) -> Bool { key == "column" || key.hasSuffix("Column") }
    static func isColour(_ key: String) -> Bool { ["color", "colour", "background", "tint"].contains { key.lowercased().hasSuffix($0) } }

    /// What a setting is called that nobody gave a name: by its key, in words people use. "contextColumn" is Context.
    static func called(_ key: String) -> String {
        if let known = ["mutationSlug": "Form", "deleteMutationSlug": "Its delete button does", "querySlug": "List", "query": "List", "column": "Value"][key] { return known }
        let words = words(key)
        return words.hasSuffix(" column") ? String(words.dropLast(7)) : words
    }

    /// "fallbackQuery" as "Fallback query", and "targetPageSlug" as "Target page".
    static func words(_ key: String) -> String {
        var key = key
        if key.count > 4, key.hasSuffix("Slug") { key.removeLast(4) }
        var out = ""
        for character in key {
            if character == "_" || character == "-" { out.append(" "); continue }
            if character.isUppercase, let last = out.last, last != " ", !last.isUppercase { out.append(" ") }
            out.append(character)
        }
        guard let first = out.first else { return key }
        // An initialism keeps its capitals; any other word gives them up.
        let rest = out.dropFirst().split(separator: " ", omittingEmptySubsequences: false).map { word in
            word.count > 1 && word.allSatisfy(\.isUppercase) ? String(word) : british[String(word), default: word.lowercased()]
        }.joined(separator: " ")
        let whole = first.uppercased() + rest
        return whole.hasPrefix("Color") && [nil, " ", "s"].contains(whole.dropFirst(5).first) ? "Colour" + whole.dropFirst(5) : whole
    }

    /// Settings are named in American, and the panel speaks British.
    private static let british = ["color": "colour", "Color": "colour", "colors": "colours", "Colors": "colours"]

    static func field(_ key: String, shape: CmsJSON?, value: CmsJSON?, label: String? = nil, help: String? = nil, asking: Field.Asking? = nil) -> Field {
        let own = shape?.objectValue ?? [:]
        let label = label ?? own.string("title") ?? called(key), help = help ?? own.string("description"), asking = asking ?? Self.asking(own)
        func field(_ kind: Field.Kind) -> Field { Field(key: key, label: label, help: help, kind: kind, asking: asking) }
        if own.bool("x-ripul-answer") == true { return field(.answer) }
        if SiteCondition.isOne(key, shape: shape?.objectValue, value: value) { return field(.condition(anyList: SiteCondition.readsAnyList(own))) }
        guard let shape = branch(own, for: value) else { return field(inferred(key, value)) }

        if let choices = shape["enum"]?.arrayValue?.compactMap(\.stringValue), !choices.isEmpty {
            let called = own.object("x-ripul-words") ?? [:]
            return field(.choice(choices.map { .init(value: $0, label: called.string($0) ?? words($0)) }, sideBySide: false))
        }
        if asking.isMark { return field(.toggle) }
        if shape.string("pattern") == day { return field(.day) }
        if shape.string("x-ripul-field") == "color" || isColour(shape) { return field(.colour) }
        if shape.string("x-ripul-field") == "format-pattern" { return field(.format) }
        switch type(shape) {
        case "boolean": return field(.toggle)
        case "number", "integer": return field(.number(min: shape.double("minimum"), max: shape.double("maximum"), step: nil))
        case "object":
            if let every = shape.object("properties"), !every.isEmpty {
                let isClosed = shape.bool("x-ripul-closed") == true, properties = isClosed ? suited(every, to: value?.objectValue ?? [:], of: shape) : every
                // As its form asks for them; what the form forgot, and all of them where there is none, by name with what must be
                // there first. A schema's own order is lost in JSON.
                let needed = shape["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
                let form = (shape["x-ripul-form"]?.arrayValue ?? []).compactMap(\.objectValue).flatMap { section in
                    (section["fields"]?.arrayValue ?? []).compactMap(\.stringValue).filter { properties[$0] != nil }.map { (key: $0, section: section.string("label").flatMap { $0.isEmpty ? nil : $0 }) }
                }
                let asked = Set(form.map(\.key)), byName = properties.keys.filter { !asked.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                let keys = form + (needed.filter { byName.contains($0) } + byName.filter { !needed.contains($0) }).map { (key: $0, section: nil) }
                let held = value?.objectValue ?? [:]
                let undescribed = isClosed ? [] : held.keys.filter { properties[$0] == nil }.sorted()
                return field(.group(keys.map { nested($0.key, properties[$0.key], held[$0.key], in: $0.section, isNeeded: needed.contains($0.key)) }.withRowTextsAsOne
                    + undescribed.map { nested($0, nil, held[$0], isNeeded: true) }))
            }
            if let each = shape["additionalProperties"] {
                guard let own = each.objectValue, type(own) == "object" else { return ["string", nil].contains(type(each.objectValue ?? [:])) ? field(.pairs) : field(inferred(key, value ?? .object([:]))) }
                // Names of the site's own, each for a thing with settings: a card for each kind of row.
                let held = value?.objectValue ?? [:]
                return field(.group(held.keys.sorted().map { nested($0, each, held[$0]) }))
            }
            return field(inferred(key, value ?? .object([:])))
        case "array":
            let item = shape["items"]
            guard let object = branch(item?.objectValue ?? [:], for: value?.arrayValue?.first), type(object) == "object" else {
                // Things nobody described are read from the ones there are: typed over as words they would be gone.
                return field(value?.arrayValue?.contains { $0.objectValue != nil } == true ? inferred(key, value) : .words)
            }
            // What a box of a form is asked for goes by what sort of box it is.
            let whole = Self.field("item", shape: .object(object), value: object.bool("x-ripul-closed") == true && value?.arrayValue?.count == 1 ? value?.arrayValue?.first : nil)
            guard case .group(let fields) = whole.kind else { return field(inferred(key, value ?? .array([]))) }
            return field(.list(fields, new: starting(object)))
        default:
            // A value of the list that is named beside it.
            if let ref = shape.object("x-ripul-ref"), ref.string("kind") == "column" { return field(.column(queryKey: ref.string("queryProp") ?? "querySlug")) }
            let names = shape.object("x-ripul-ref")?.string("kind") ?? own.string("x-ripul-pick") ?? namesOfWords(key)
            if names == nil, asking.values == nil {
                if isColumn(key) { return field(.column(queryKey: "querySlug")) }
                if isColour(key) { return field(.colour) }
            }
            return field(.text(multiline: false, code: false, names: names))
        }
    }

    /// A setting inside another: worked out when it is opened, since most never are.
    private static func nested(_ key: String, _ shape: CmsJSON?, _ value: CmsJSON?, in section: String? = nil, isNeeded: Bool = true) -> Field {
        let own = shape?.objectValue ?? [:]
        var asking = asking(own)
        (asking.section, asking.isExtra) = (section, !isNeeded && asking.unset == nil)
        // A list of who knows what can't be started here.
        if value == nil, type(own) == "array", own["items"] == nil { asking.isOffered = false }
        let isSimple = shape != nil && own["anyOf"] == nil && own["oneOf"] == nil && !["object", "array"].contains(type(own))
        if isSimple { return field(key, shape: shape, value: value, asking: asking) }
        return Field(key: key, label: own.string("title") ?? called(key), help: own.string("description"), kind: .value(shape: shape), asking: asking)
    }

    private static func asking(_ own: [String: CmsJSON]) -> Field.Asking {
        Field.Asking(unset: own.string("x-ripul-unset"), isOffered: own.bool("x-ripul-offered") ?? true, beside: own.string("x-ripul-with"),
                     either: own.string("x-ripul-either"), itemName: own.string("x-ripul-item"), isMark: own["const"] == .bool(true), values: Field.Values(own["x-ripul-values"]),
                     isAdvanced: own.bool("x-ripul-advanced") ?? false, isApart: own.bool("x-ripul-apart") ?? false, isFixed: own.bool("x-ripul-fixed") ?? false)
    }

    /// The settings that a thing like this one has, of all that any has. One that it has set is there whatever it is.
    ///
    ///     x-ripul-for     the sorts of box it is asked of (`SiteForm.kind`)
    ///     x-ripul-each    of its choices, the sorts of box each is for
    ///     x-ripul-like    `box`: it takes what the box itself does
    ///     x-ripul-itself  a list of things like the one it is in
    private static func suited(_ properties: [String: CmsJSON], to held: [String: CmsJSON], of whole: [String: CmsJSON]) -> [String: CmsJSON] {
        // What is in one of a box's settings goes by the box.
        let sort = whole.string("x-ripul-sort") ?? SiteForm.kind(of: held)
        func isFor(_ kinds: CmsJSON?) -> Bool { kinds?.arrayValue?.contains(.string(sort)) ?? true }
        return properties.reduce(into: [:]) { out, one in
            guard var own = one.value.objectValue else { out[one.key] = one.value; return }
            guard held.isEmpty && whole["x-ripul-sort"] == nil || isFor(own["x-ripul-for"]) || held[one.key].map({ $0 != .null }) == true, own.bool("x-ripul-itself") != true || SiteForm.hasOwnForm(held) else { return }
            if let each = own.object("x-ripul-each"), let choices = own["enum"]?.arrayValue {
                own["enum"] = .array(choices.filter { $0 == held[one.key] || isFor($0.stringValue.flatMap { each[$0] }) })
            }
            if own["x-ripul-like"] != nil {
                switch sort {
                case "toggle": own["type"] = .string("boolean")
                case "number", "length": own["type"] = .string("number")
                case "choice": (own["type"], own["x-ripul-pick"]) = (.string("string"), .string("choice"))
                default: own["type"] = .string("string")
                }
            }
            if own.bool("x-ripul-itself") == true { own["items"] = .object(whole) }
            if own.bool("x-ripul-closed") == true { own["x-ripul-sort"] = .string(sort) }
            out[one.key] = .object(own)
        }
    }

    /// How a day is written.
    private static let day = #"^\d{4}-\d{2}-\d{2}$"#

    /// Of several allowed shapes, the one the value has; with no value, the fullest.
    private static func branch(_ shape: [String: CmsJSON], for value: CmsJSON?) -> [String: CmsJSON]? {
        guard let options = (shape["anyOf"] ?? shape["oneOf"])?.arrayValue?.compactMap(\.objectValue), !options.isEmpty else {
            return shape.isEmpty ? nil : shape
        }
        if options.contains(where: isColour) { return ["x-ripul-field": .string("color")] }
        if let value, value != .null {
            let kind = kind(value)
            let same = options.filter { type($0) == kind || (kind == "string" && $0["enum"] != nil) || $0["const"] == value }
            // Several of them objects: the one whose own parts this has (`{ card }` or `{ rows }`).
            let whole = same.first { option in (option["required"]?.arrayValue ?? []).allSatisfy { $0.stringValue.flatMap { value.objectValue?[$0] } != nil } }
            if let own = whole ?? same.first { return branch(own, for: value) }
        }
        // Words, or words with something beside them: they start as words, in one box.
        if let words = options.first(where: { type($0) == "string" && $0["enum"] == nil }), options.contains(where: { $0["required"] == .array([.string("text")]) }) { return words }
        let rank = ["object": 0, "array": 1]
        return options.min { rank[type($0) ?? "", default: $0["enum"] != nil ? 2 : 3] < rank[type($1) ?? "", default: $1["enum"] != nil ? 2 : 3] }.flatMap { branch($0, for: value) }
    }

    private static func type(_ shape: [String: CmsJSON]) -> String? {
        if let one = shape.string("type") { return one }
        if let several = shape["type"]?.arrayValue?.compactMap(\.stringValue) { return several.first { $0 != "null" } }
        if shape["properties"] != nil { return "object" }
        return shape["items"] != nil ? "array" : nil
    }

    private static func kind(_ value: CmsJSON) -> String? {
        switch value {
        case .string: "string"
        case .number: "number"
        case .bool: "boolean"
        case .object: "object"
        case .array: "array"
        case .null: nil
        }
    }

    /// A theme colour's name (`color.brand`), alone or beside the roles.
    private static func isColour(_ shape: [String: CmsJSON]) -> Bool {
        shape.string("pattern")?.contains("color") == true || shape["anyOf"]?.arrayValue?.compactMap(\.objectValue).contains(where: isColour) == true
    }

    /// The least a new item needs to be valid.
    private static func starting(_ shape: [String: CmsJSON]) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for key in shape["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] {
            let part = shape.object("properties")?.object(key) ?? [:]
            if let first = part["enum"]?.arrayValue?.first { out[key] = first; continue }
            switch type(part) {
            case "boolean": out[key] = .bool(false)
            case "number", "integer": out[key] = .number(part.double("minimum") ?? 0)
            case "object": out[key] = .object(starting(part))
            case "array": out[key] = .array([])
            default: out[key] = .string("")
            }
        }
        return out
    }

    /// With no shape to go by, what the value is now.
    private static func inferred(_ key: String, _ value: CmsJSON?) -> Field.Kind {
        switch value {
        case .bool: return .toggle
        case .number: return .number(min: nil, max: nil, step: nil)
        case .object(let object):
            return object.isEmpty ? .pairs : .group(object.keys.sorted().map { nested($0, nil, object[$0]) })
        case .array(let list):
            let objects = list.compactMap(\.objectValue)
            guard !objects.isEmpty else { return .words }
            // Every key any item uses, in the order of the fullest item's names.
            let keys = Set(objects.flatMap(\.keys)).subtracting(["id"]).sorted()
            return .list(keys.map { key in nested(key, nil, objects.lazy.compactMap { $0[key] }.first) }, new: [:])
        case .string(let text):
            if isColour(key) { return .colour }
            if isColumn(key) { return .column(queryKey: "querySlug") }
            return .text(multiline: text.count > 60 || text.contains("\n"), code: false, names: names(key))
        default: return .text(multiline: false, code: false, names: names(key))
        }
    }
}

extension SiteBlockCatalogue.Field {
    /// The setting as it is to be edited while it has this value.
    func settled(for value: CmsJSON?) -> SiteBlockCatalogue.Field {
        guard case .value(let shape) = kind else { return self }
        var asking = asking
        // A block's own setting has a name for one of its things where it is described.
        asking.itemName = asking.itemName ?? shape?.objectValue?.string("x-ripul-item")
        return SiteFieldShape.field(key, shape: shape, value: value, label: label, help: help, asking: asking)
    }

    /// What to call one item of a list: the words it shows, else its place.
    static func itemTitle(_ item: CmsJSON?, words phrases: [SitePhrase]? = nil, at index: Int, name: String?) -> String {
        let object = item?.objectValue ?? [:]
        for key in ["label", "title", "heading", "name", "text", "header", "field", "key", "slug", "value", "column", "style"] {
            let words = object.string(key) ?? object.object(key)?.string("text")
            // One that is known by a value goes by what that is called: "Local icon" for `local_icon`.
            if let words = words?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty {
                if words.contains("{") { return SiteTemplate(words).plain { SiteValue.label($0, among: []) } }
                return ["key", "column", "value"].contains(key) && SitePhrase.isCode(words) ? SiteValue.label(words, among: []) : words
            }
        }
        // A card's are further in. What only a row fills in (`{total}`) is no name.
        if let words = (phrases ?? SitePhrase.all(in: item)).lazy.map(\.text).first(where: SitePhrase.hasWords) { return words }
        return "\(name ?? "Item") \(index + 1)"
    }
}

/// A setting of what is picked, and where it is kept.
struct SiteAsked: Equatable {
    let field: SiteBlockCatalogue.Field
    let path: [SiteKey]

    /// The ones that are listed, and the ones that wait to be asked for: what a value described by its shape could have, and
    /// hasn't. `isThere`: it is set, or was asked for just now.
    static func sorted(_ all: [SiteAsked], isThere: ([SiteKey]) -> Bool) -> (listed: [SiteAsked], waiting: [SiteAsked]) {
        let taken = Set(all.filter { isThere($0.path) }.compactMap(\.field.asking.either))
        var listed: [SiteAsked] = [], waiting: [SiteAsked] = []
        for one in all {
            let asking = one.field.asking
            if isThere(one.path) { listed.append(one); continue }
            if let beside = asking.beside, !isThere(Array(one.path.dropLast()) + [.key(beside)]) { continue }
            if !asking.isExtra { listed.append(one) }
            else if asking.isOffered, asking.either.map(taken.contains) != true { waiting.append(one) }
        }
        return (listed, waiting)
    }
}
