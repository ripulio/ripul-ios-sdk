import Foundation
import RipulCmsCore

package typealias CmsApiRow = [String: CmsJSON]
package typealias CmsApiFailure = CmsApiOperationRunner.Failure

/// Expressions are data. Only an object containing a single ref is evaluated.
/// A projected value is never interpreted as a second expression.
package enum CmsOperationValues {
    package typealias Row = CmsApiRow
    package static func check(_ ok: Bool) throws {
        if !ok { throw CmsApiFailure.invalidOperation }
    }

    package static func name(_ s: String) -> Bool {
        (1...64).contains(s.utf8.count) && s.first?.isNumber == false &&
            s.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }

    package static func objects(_ raw: CmsJSON?) throws -> [Row] {
        guard let raw else { return [] }
        guard case .array(let values) = raw else { throw CmsApiFailure.invalidOperation }
        return try values.map {
            guard let row = $0.objectValue else { throw CmsApiFailure.invalidOperation }
            return row
        }
    }

    package static func strings(_ raw: CmsJSON?) throws -> [String] {
        guard let raw else { return [] }
        guard case .array(let values) = raw else { throw CmsApiFailure.invalidOperation }
        return try values.map {
            guard let name = $0.stringValue, !name.isEmpty else { throw CmsApiFailure.invalidOperation }
            return name
        }
    }

    /// Strings keep the original dotted syntax. Each string in an array is
    /// already a complete key and must never be split again.
    package static func path(_ raw: CmsJSON?, wildcard: Bool = false) throws -> [String] {
        let parts: [String]
        if let text = raw?.stringValue {
            parts = text.components(separatedBy: ".")
        } else {
            parts = try strings(raw)
        }
        try check((1...32).contains(parts.count) && parts.allSatisfy {
            !$0.isEmpty && $0.utf8.count <= 256 && (wildcard || $0 != "*") &&
            $0.rangeOfCharacter(from: .controlCharacters) == nil
        })
        return parts
    }

    package static func paths(_ raw: CmsJSON?, wildcard: Bool = false) throws -> [[String]] {
        guard let raw else { return [] }
        guard case .array(let list) = raw else { throw CmsApiFailure.invalidOperation }
        return try list.map { try path($0, wildcard: wildcard) }
    }

    package static func reference(_ raw: CmsJSON?) throws -> [String] {
        var parts = try path(raw)
        try check(parts[0].hasPrefix("$") && parts[0].count > 1)
        parts[0].removeFirst()
        return parts
    }

    package static func lookup(_ root: CmsJSON, _ path: String) -> CmsJSON? {
        guard let parts = try? self.path(.string(path)) else { return nil }
        return lookup(root, parts)
    }

    package static func lookup(_ root: CmsJSON, _ parts: [String]) -> CmsJSON? {
        var value = root
        for key in parts {
            if case .array(let items) = value, let i = Int(key), items.indices.contains(i) {
                value = items[i]
            } else if let next = value.objectValue?[key] {
                value = next
            } else { return nil }
        }
        return value
    }

    package static func resolve(_ expr: CmsJSON, _ scope: Row, missing: Bool = false) throws -> CmsJSON {
        switch expr {
        case .object(let fields):
            if fields.count == 1, let ref = fields["ref"] {
                if let result = lookup(.object(scope), try reference(ref)) { return result }
                if missing { return .null }
                throw CmsApiFailure.invalidReply
            }
            return .object(try fields.mapValues { try resolve($0, scope, missing: missing) })
        case .array(let items): return .array(try items.map { try resolve($0, scope, missing: missing) })
        default: return expr
        }
    }

    package static func refs(_ expr: CmsJSON, _ visit: ([String]) throws -> Void) throws {
        switch expr {
        case .object(let fields):
            if fields.count == 1, let path = fields["ref"] {
                try visit(reference(path))
            } else { for value in fields.values { try refs(value, visit) } }
        case .array(let items): for value in items { try refs(value, visit) }
        default: break
        }
    }

    package static func applies(_ rule: Row?, _ scope: Row) throws -> Bool {
        guard let rule else { return true }
        let left = try resolve(rule["left"] ?? .null, scope, missing: true)
        let right = try resolve(rule["right"] ?? .null, scope, missing: true)
        switch rule.string("op") {
        case "eq": return left == right
        case "neq": return left != right
        case "exists": return left != .null
        case "absent": return left == .null
        case "in": if case .array(let list) = right { return list.contains(left) }
        default: break
        }
        throw CmsApiFailure.invalidOperation
    }

    package static func instant(_ input: CmsJSON?) -> Date? {
        guard let value = input?.stringValue else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }

    package static func equal(_ a: CmsJSON?, _ b: CmsJSON?, _ mode: String?) -> Bool {
        if mode == "instant" {
            guard let first = instant(a), let second = instant(b) else { return false }
            return (first.timeIntervalSince1970 * 1000).rounded() == (second.timeIntervalSince1970 * 1000).rounded()
        }
        return (mode == "exact" || mode == nil) && a == b
    }

    package static func matches(_ row: Row, _ rules: [Row], _ scope: Row) throws -> Bool {
        try rules.allSatisfy { rule in
            guard let expr = rule["equals"],
                  let value = lookup(.object(row), try path(rule["field"])) else { return false }
            return equal(value, try resolve(expr, scope), rule.string("compareAs"))
        }
    }

    package static func scalar(_ value: CmsJSON) throws -> String {
        switch value {
        case .number, .string, .bool: return value.displayString
        default: throw CmsApiFailure.invalidOperation
        }
    }

    package static func integer(_ value: Double) -> Bool {
        value.isFinite && value.rounded() == value && abs(value) <= 9_007_199_254_740_991
    }

    package static func typed(_ value: CmsJSON, as type: String) -> Bool {
        switch (type, value) {
        case ("json", _), ("any", _), ("string", .string), ("boolean", .bool), ("array", .array), ("object", .object): return true
        case ("number", .number(let n)): return n.isFinite
        case ("integer", .number(let n)): return integer(n)
        case ("positiveInt", .number(let n)): return integer(n) && n > 0
        default: return false
        }
    }
}

package struct CmsOperationPlan {
    package typealias V = CmsOperationValues
    package typealias Row = CmsApiRow
    /// What it was made from, to hand it on (`CmsReadPack`).
    package let source: CmsJSON
    package let slug: String
    package let writing: Bool
    package let origins: [String]
    package let inputs: [String: Row]
    package let steps: [Row]
    package let output: CmsJSON
    package let cache: Row?
    package let lock: Row?
    package let queries: [String]
    package let prefix: Int
    package let feedback: [String: String]
    /// `resume: { "fresh": true }`: it looks at what is there before it changes anything, so after a refusal or a lost
    /// reply the next run starts from the first step and nothing stays locked. For what runs by itself.
    package let fresh: Bool

    package init(_ json: CmsJSON, functions: [String: CmsFunctionDef], inline: Bool = false) throws {
        guard let op = json.objectValue, op.double("schemaVersion") == 1,
              Set(op.keys).isSubset(of: ["schemaVersion","id","name","slug","description","kind","allowedOrigins",
                                        "inputs","steps","output","cache","conflictLock","resume","invalidateQueries","feedback"]),
              let kind = op.string("kind"), ["read","write"].contains(kind), let result = op["output"],
              op["inputs"] != nil else { throw CmsApiFailure.invalidOperation }
        source = json
        slug = op.string("slug") ?? (inline ? "inline" : "")
        let messages = op.object("feedback") ?? [:]
        try V.check((op["feedback"] == nil || op.object("feedback") != nil) &&
                    Set(messages.keys).isSubset(of: ["refused", "checkpoint", "uncertain", "unconfirmed", "blocked", "failed"]))
        feedback = try messages.mapValues { value in
            guard let message = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (1...512).contains(message.utf8.count) else { throw CmsApiFailure.invalidOperation }
            return message
        }
        writing = kind == "write"
        origins = try V.strings(op["allowedOrigins"])
        queries = try V.strings(op["invalidateQueries"])
        steps = try V.objects(op["steps"])
        output = result
        cache = op.object("cache")
        lock = op.object("conflictLock")
        fresh = op.object("resume")?.bool("fresh") == true
        try V.check(!fresh || !steps.contains { $0.string("onRefused") == "checkpoint" })
        prefix = steps.prefix { $0.string("kind") == "function" }.count
        try V.check(V.name(slug) && !origins.isEmpty && (1...16).contains(steps.count))
        if let cache {
            let ttl = cache.double("ttlSeconds") ?? 300
            try V.check(!writing && cache.string("scope") != nil && cache["key"] != nil && ttl >= 0 && ttl.isFinite)
        } else { try V.check(op["cache"] == nil) }
        if let lock {
            try V.check(writing && lock.string("scope") != nil && lock["partition"] != nil &&
                        ((lock.object("range") != nil) != (lock["exactKey"] != nil)))
        } else { try V.check(op["conflictLock"] == nil) }
        var decl = [String: Row]()
        for input in try V.objects(op["inputs"]) {
            guard let key = input.string("name"), V.name(key), decl[key] == nil,
                  ["string","integer","number","boolean","json"].contains(input.string("type") ?? ""),
                  input["private"] == nil || input.bool("private") != nil,
                  input["required"] == nil || input.bool("required") != nil else { throw CmsApiFailure.invalidOperation }
            decl[key] = input
        }
        try V.check(decl.count <= 32)
        inputs = decl
        let originList = origins
        let isWrite = writing
        var seen = Set<String>(), sent = false
        func validate(_ json: CmsJSON) throws {
            try V.refs(json) { path in
                try V.check(path.count > 1)
                switch path[0] {
                case "steps": try V.check(seen.contains(path[1]))
                case "input": try V.check(decl[path[1]] != nil && decl[path[1]]?.bool("private") != true)
                case "session": break
                default: throw CmsApiFailure.invalidOperation
                }
            }
        }
        if let lock { try validate(.object(lock)) }
        for (index, step) in steps.enumerated() {
            if index == prefix, let cache { try validate(.object(cache)) }
            guard let id = step.string("id"), V.name(id), !seen.contains(id) else { throw CmsApiFailure.invalidOperation }
            try validate(.object(step))
            if let when = step["when"] {
                guard let rule = when.objectValue, let test = rule.string("op"),
                      ["eq","neq","exists","absent","in"].contains(test), rule["left"] != nil,
                      ["exists","absent"].contains(test) || rule["right"] != nil else { throw CmsApiFailure.invalidOperation }
            }
            let allowed: Set<String>
            switch step.string("kind") {
            case "function":
                allowed = ["functionSlug","inputs","parseJsonResult","stops"]
                // It says that nothing was done, so a save that can't simply be made again may stop only before it has sent anything.
                if step["stops"] != nil {
                    try V.check(step.string("stops").map(V.name) == true && (fresh || !sent))
                }
                guard let fn = step.string("functionSlug").flatMap({functions[$0]}),
                      let mapping = step.object("inputs"), Set(mapping.keys) == Set(fn.inputs.map(\.name))
                else { throw CmsApiFailure.invalidOperation }
            case "http":
                allowed = ["originId","method","path","pathParams","body","query","localFields","redactPaths","successPath",
                           "messagePaths","messageMap","extractRoot","extract","assert","marksAcknowledged","onRefused",
                           "onUncertain","refusedMessage","uncertainMessage"]
                guard let method = step.string("method"), let origin = step["originId"], step["path"] != nil,
                      method == "GET" || (isWrite && ["PUT","POST","PATCH","DELETE"].contains(method)) else {
                    throw CmsApiFailure.invalidOperation
                }
                if let fixed = origin.stringValue { try V.check(originList.contains(fixed)) }
                if method == "GET" { try V.check(step["body"] == nil && step["localFields"] == nil) }
                if step.string("onRefused") == "checkpoint" { try V.check(op.object("resume") != nil && isWrite) }
                try CmsOperationHTTP.validate(step, declarations: decl)
            case "site":
                allowed = ["site","query","mutation","params","redactPaths","extractRoot","extract","assert","marksAcknowledged",
                           "onRefused","onUncertain"]
                if step.string("onRefused") == "checkpoint" { try V.check(op.object("resume") != nil && isWrite) }
                try CmsSiteAsk.validate(step, writing: isWrite)
                try CmsOperationHTTP.validateReply(step)
            case "operation":
                allowed = ["operationSlug","inputs","cachePolicy","softFail","aside"]
                try V.check(step.string("operationSlug") != nil && step.object("inputs") != nil)
            case "invalidate":
                allowed = ["scopes","queries"]
                try V.check(isWrite && step["scopes"] != nil)
                for item in try V.objects(step["scopes"]) {
                    try V.check(item.string("cache") != nil && item["key"] != nil)
                }
                _ = try V.strings(step["queries"])
            case "confirm":
                allowed = ["collection","match","unconfirmedAfterAckMessage","uncertainMessage","unique","releaseLockOnSuccess"]
                let rules = try V.objects(step["match"])
                try V.check(isWrite && step["collection"] != nil && !rules.isEmpty &&
                            rules.allSatisfy { $0["equals"] != nil })
                for rule in rules { _ = try V.path(rule["field"]) }
            default: throw CmsApiFailure.invalidOperation
            }
            try V.check(Set(step.keys).isSubset(of: allowed.union(["id","kind","when"])))
            sent = sent || step["mutation"] != nil || (step.string("method") ?? "GET") != "GET"
            seen.insert(id)
        }
        if prefix == steps.count, let cache { try validate(.object(cache)) }
        try validate(output)
    }

    package func bind(_ supplied: Row) throws -> (values: Row, local: Row) {
        guard Set(supplied.keys).isSubset(of: inputs.keys) else { throw CmsApiFailure.invalidInput }
        var values = Row(), local = Row()
        for (name, spec) in inputs {
            var value = supplied[name] ?? spec["defaultValue"] ?? .null
            if let text = value.stringValue, spec.string("type") != "string" {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { value = .null }
                else if ["integer","number"].contains(spec.string("type") ?? ""), let n = Double(trimmed) {
                    value = .number(n)
                } else if spec.string("type") == "boolean", let b = Bool(text) { value = .bool(b) }
            }
            if value == .null {
                if spec.bool("required") == true { throw CmsApiFailure.invalidInput }
            } else if !V.typed(value, as: spec.string("type") ?? "") ||
                        (spec.bool("required") == true && value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true) {
                throw CmsApiFailure.invalidInput
            }
            if spec.bool("private") == true { local[name] = value } else { values[name] = value }
        }
        return (values, local)
    }
}
