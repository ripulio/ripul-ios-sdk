import Foundation
import RipulCmsCore

/// When something is there, as a person says it: a value of the list it is drawn from, and what that has to be.
///
/// A site keeps it as `{ column, equals }`, `{ column, empty }`, `{ rows, empty }` and a few more: on a piece of a card, on a
/// card, on one of its looks and on a whole block. All of them are read, said and changed here.
struct SiteCondition: Equatable {
    /// What it looks at.
    enum Subject: Equatable {
        /// A value of the row it is drawn from.
        case value(String)
        /// Whether a list has anything in it.
        case list(String)
        /// What somebody has paid for.
        case plan(String)
        /// Worked out by whoever built the site.
        case formula(String)
    }

    enum Test: Equatable {
        case yes, no, filled, empty
        /// To the letter. Nothing at all is `""`.
        case isOne(of: [String]), isNone(of: [String])
    }

    var subject: Subject
    var test: Test
    /// The list whose row it reads, where it says so itself. A piece of a card reads its card's.
    var source: String?
    /// It is no more than that, and can be asked for in a few words. Kept as it is otherwise.
    let isPlain: Bool
    private let kept: [String: CmsJSON]

    private static let tests = ["equals", "in", "empty", "notEquals", "notIn", "truthy", "falsy"]

    init(_ subject: Subject, _ test: Test, source: String? = nil) {
        (self.subject, self.test, self.source, isPlain, kept) = (subject, test, source, true, [:])
    }

    init?(_ json: CmsJSON?) {
        guard let own = json?.objectValue else { return nil }
        (kept, source) = (own, own.string("querySlug"))
        let told = Self.tests.filter { own[$0] != nil }
        isPlain = told.count <= 1
        if let formula = own.string("expr") {
            (subject, test) = (.formula(formula), .yes)
        } else if let plan = own.string("entitled") {
            (subject, test) = (.plan(plan), own.string("is") == "no" ? .no : .yes)
        } else if let list = own.string("rows") ?? (own.string("column") == nil ? source : nil) {
            (subject, test) = (.list(list), own.bool("empty") == true ? .empty : .filled)
        } else if let column = own.string("column") {
            subject = .value(column)
            func words(_ key: String) -> [String]? { own[key]?.arrayValue?.map(Self.text) ?? own[key].map { [Self.text($0)] } }
            if let isEmpty = own.bool("empty") { test = isEmpty ? .empty : .filled }
            else if let said = words("equals") ?? words("in") { test = Self.isYes(said) ? .yes : Self.isNo(said) ? .no : .isOne(of: said) }
            else if let said = words("notEquals") ?? words("notIn") { test = Self.isYes(said) ? .no : Self.isNo(said) ? .yes : .isNone(of: said) }
            else if let isSo = own.bool("truthy") ?? own.bool("falsy").map({ !$0 }) { test = isSo ? .yes : .no }
            else { test = .filled }
        } else { return nil }
    }

    /// Values are compared as text, and so they are read.
    private static func text(_ value: CmsJSON) -> String { value.displayString }
    private static func isYes(_ said: [String]) -> Bool { said == ["true"] }
    /// No is also what a list leaves out: a row says that it is the usual one, and the others say nothing.
    private static func isNo(_ said: [String]) -> Bool { said.contains("false") && said.allSatisfy { ["false", "0", ""].contains($0) } }

    // MARK: - As a site keeps it

    /// `values`: what the list says of it now, so that yes is written as the list writes it. `isInWords`: the setting takes text only.
    func json(like values: [CmsJSON] = [], isInWords: Bool = false) -> CmsJSON {
        // Not changed, it is left as it was written.
        if let before = SiteCondition(.object(kept)), before.subject == subject, before.test == test, before.source == source { return .object(kept) }
        var out = kept.filter { !Self.tests.contains($0.key) && !["column", "rows", "querySlug", "entitled", "is", "expr"].contains($0.key) }
        func said(_ value: CmsJSON) -> CmsJSON { isInWords ? .string(Self.text(value)) : value }
        if let source, case .value = subject { out["querySlug"] = .string(source) }
        switch subject {
        case .formula(let formula): out["expr"] = .string(formula)
        case .plan(let plan): (out["entitled"], out["is"]) = (.string(plan), .string(test == .no ? "no" : "yes"))
        case .list(let list): (out["rows"], out["empty"]) = (.string(list), .bool(test == .empty))
        case .value(let column):
            out["column"] = .string(column)
            let isCounted = values.contains { if case .number = $0 { true } else { false } }
            switch test {
            case .yes: out["equals"] = said(isCounted ? .number(1) : .bool(true))
            case .no: out["in"] = .array([said(.bool(false)), said(.number(0)), .string("")])
            case .filled: out["empty"] = .bool(false)
            case .empty: out["empty"] = .bool(true)
            case .isOne(let words): if words.count == 1 { out["equals"] = .string(words[0]) } else { out["in"] = .array(words.map(CmsJSON.string)) }
            // Few places can say what it is not.
            case .isNone(let words): if words.count == 1 { out["notEquals"] = .string(words[0]) } else { out["notIn"] = .array(words.map(CmsJSON.string)) }
            }
        }
        return .object(out)
    }

    // MARK: - In words

    /// "“Has rules” is yes". `value` and `list` say what the site's names are called; `isQuoted` is for the middle of a sentence.
    func words(isQuoted: Bool = true, value: (String) -> String, list: (String) -> String) -> String {
        func name(_ words: String) -> String { isQuoted ? "“\(words)”" : words }
        switch subject {
        case .formula: return "a formula says so"
        case .plan(let plan): return "their plan \(test == .no ? "doesn’t have" : "has") \(name(SiteFieldShape.words(plan).lowercased()))"
        case .list(let slug): return "\(name(list(slug))) has \(test == .empty ? "nothing" : "something") in it"
        case .value(let column):
            if test == .yes || test == .no, let said = Self.asSaid(column, isSo: test == .yes) { return said }
            let name = name(value(column))
            func among(_ words: [String]) -> String { words.map { $0.isEmpty ? "empty" : $0 }.joined(separator: " or ") }
            return switch test {
            case .yes: "\(name) is yes"
            case .no: "\(name) is no"
            case .filled: "\(name) isn’t empty"
            case .empty: "\(name) is empty"
            case .isOne(let words): "\(name) is \(among(words))"
            case .isNone(let words): "\(name) isn’t \(among(words))"
            }
        }
    }
}

extension SiteCondition {
    /// "it has rules" for `has_rules`: a value named for a yes or no is said as people say it.
    private static func asSaid(_ column: String, isSo: Bool) -> String? {
        let words = SiteFieldShape.words(column.split(separator: ".").last.map(String.init) ?? column).lowercased().split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2 else { return nil }
        return switch words[0] {
        case "is": isSo ? "it’s \(words[1])" : "it isn’t \(words[1])"
        case "has": isSo ? "it has \(words[1])" : "it has no \(words[1])"
        case "can": isSo ? "it can \(words[1])" : "it can’t \(words[1])"
        default: nil
        }
    }
}

// MARK: - Which settings are one

extension SiteCondition {
    private static let keys: Set<String> = ["querySlug", "fallbackQuery", "column", "equals", "notEquals", "in", "notIn", "truthy", "falsy", "rows", "empty", "entitled", "is", "expr", "grantedBy"]

    /// Whether a setting is one, by the shape its block gives it, or by what it has where no shape is given.
    static func isOne(_ key: String, shape: [String: CmsJSON]?, value: CmsJSON?) -> Bool {
        let shapes = (shape?["anyOf"] ?? shape?["oneOf"])?.arrayValue?.compactMap(\.objectValue) ?? shape.map { [$0] } ?? []
        if shapes.contains(where: isOne) { return true }
        let said = value?.objectValue ?? [:]
        let isSaid = !said.isEmpty && Set(said.keys).isSubset(of: keys) && SiteCondition(value) != nil && Set(said.keys) != ["rows"]
        // "when", "onlyWhen" and "visibleWhen", of which nothing else is known.
        let isNamed = key.lowercased().hasSuffix("when") && shapes.allSatisfy { $0["properties"] == nil && ["object", nil].contains($0.string("type")) }
        return isNamed ? value == nil || isSaid : shapes.isEmpty && isSaid && said["column"] != nil && said.count > 1
    }

    private static func isOne(_ shape: [String: CmsJSON]) -> Bool {
        let own = Set((shape.object("properties") ?? [:]).keys)
        return own.contains("column") && own.isSubset(of: keys) && !own.isDisjoint(with: ["empty", "in", "truthy"])
    }

    /// It says which list it reads itself, and takes nothing but text.
    static func readsAnyList(_ shape: [String: CmsJSON]?) -> Bool { shape?.object("properties")?["querySlug"] != nil }
}
