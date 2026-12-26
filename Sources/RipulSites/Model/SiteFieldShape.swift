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
        if key.hasSuffix("utationSlug") { return "mutation" }
        return nil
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
            word.count > 1 && word.allSatisfy(\.isUppercase) ? String(word) : word.lowercased()
        }.joined(separator: " ")
        return first.uppercased() + rest
    }

    static func field(_ key: String, shape: CmsJSON?, value: CmsJSON?, label: String? = nil, help: String? = nil) -> Field {
        let own = shape?.objectValue ?? [:]
        let label = label ?? own.string("title") ?? words(key), help = help ?? own.string("description")
        func field(_ kind: Field.Kind) -> Field { Field(key: key, label: label, help: help, kind: kind) }
        guard let shape = branch(own, for: value) else { return field(inferred(key, value)) }

        if let choices = shape["enum"]?.arrayValue?.compactMap(\.stringValue), !choices.isEmpty {
            return field(.choice(choices.map { .init(value: $0, label: words($0)) }, sideBySide: false))
        }
        if shape.string("x-ripul-field") == "color" || isColour(shape) { return field(.colour) }
        switch type(shape) {
        case "boolean": return field(.toggle)
        case "number", "integer": return field(.number(min: shape.double("minimum"), max: shape.double("maximum"), step: nil))
        case "object":
            if let properties = shape.object("properties"), !properties.isEmpty {
                // What must be there first, then the rest by name; a schema's own order is lost in JSON.
                let needed = shape["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
                let keys = needed.filter { properties[$0] != nil } + properties.keys.filter { !needed.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                let held = value?.objectValue ?? [:]
                let undescribed = held.keys.filter { properties[$0] == nil }.sorted()
                return field(.group(keys.map { nested($0, properties[$0], held[$0]) } + undescribed.map { nested($0, nil, held[$0]) }))
            }
            if let each = shape["additionalProperties"], ["string", nil].contains(type(each.objectValue ?? [:])) { return field(.pairs) }
            return field(inferred(key, value ?? .object([:])))
        case "array":
            let item = shape["items"]
            guard let object = branch(item?.objectValue ?? [:], for: value?.arrayValue?.first), type(object) == "object" else { return field(.words) }
            let whole = Self.field("item", shape: .object(object), value: nil)
            guard case .group(let fields) = whole.kind else { return field(inferred(key, value ?? .array([]))) }
            return field(.list(fields, new: starting(object)))
        default:
            let names = shape.object("x-ripul-ref")?.string("kind") ?? names(key)
            return field(.text(multiline: false, code: false, names: names))
        }
    }

    /// A setting inside another: worked out when it is opened, since most never are.
    private static func nested(_ key: String, _ shape: CmsJSON?, _ value: CmsJSON?) -> Field {
        let own = shape?.objectValue ?? [:]
        let isSimple = shape != nil && own["anyOf"] == nil && own["oneOf"] == nil && !["object", "array"].contains(type(own))
        if isSimple { return field(key, shape: shape, value: value) }
        return Field(key: key, label: own.string("title") ?? words(key), help: own.string("description"), kind: .value(shape: shape))
    }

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
            if key.lowercased().hasSuffix("color") || key.lowercased().hasSuffix("colour") { return .colour }
            return .text(multiline: text.count > 60 || text.contains("\n"), code: false, names: names(key))
        default: return .text(multiline: false, code: false, names: names(key))
        }
    }
}

extension SiteBlockCatalogue.Field {
    /// The setting as it is to be edited while it has this value.
    func settled(for value: CmsJSON?) -> SiteBlockCatalogue.Field {
        guard case .value(let shape) = kind else { return self }
        return SiteFieldShape.field(key, shape: shape, value: value, label: label, help: help)
    }

    /// What to call one item of a list: the words it shows, else its place.
    static func itemTitle(_ item: CmsJSON?, words phrases: [SitePhrase]? = nil, at index: Int, name: String?) -> String {
        let object = item?.objectValue ?? [:]
        for key in ["label", "title", "heading", "name", "text", "header", "field", "key", "slug", "value", "column"] {
            let words = object.string(key) ?? object.object(key)?.string("text")
            if let words = words?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty { return words }
        }
        // A card's are further in. What only a row fills in (`{total}`) is no name.
        if let words = (phrases ?? SitePhrase.all(in: item)).lazy.map(\.text).first(where: SitePhrase.hasWords) { return words }
        return "\(name ?? "Item") \(index + 1)"
    }
}
