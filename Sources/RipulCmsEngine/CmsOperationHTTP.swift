import Foundation
import RipulCmsCore

/// The transport owns base URLs, authentication, redirect policy and status codes.
package enum CmsOperationHTTP {
    package typealias V = CmsOperationValues
    package typealias Row = CmsApiRow
    package static let segment = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")

    package static func validate(_ step: Row, declarations: [String: Row]) throws {
        if let path = step.string("path") {
            let values = (step.object("pathParams") ?? [:]).mapValues { _ in CmsJSON.string("x") }
            _ = try expand(path, values)
        } else { try V.check(step.object("path")?["ref"] != nil && step.object("path")?.count == 1 && step["pathParams"] == nil) }
        for field in try V.objects(step["localFields"]) {
            guard let input = field.string("input"), declarations[input]?.bool("private") == true,
                  step["body"] != nil else { throw CmsApiFailure.invalidOperation }
            _ = try V.path(field["targetPath"])
        }
        try validateReply(step)
    }

    /// What a step makes of the answer, whoever it asked.
    package static func validateReply(_ step: Row) throws {
        if let path = step["successPath"] { _ = try V.path(path) }
        if let root = step["extractRoot"] {
            if let fields = root.objectValue {
                try V.check(fields.count == 1 && fields["ref"] != nil)
            } else { _ = try V.path(root) }
        }
        _ = try V.paths(step["redactPaths"], wildcard: true)
        if let extract = step["extract"] {
            guard let fields = extract.objectValue else { throw CmsApiFailure.invalidOperation }
            for spec in fields.values {
                guard let rule = spec.objectValue, !(try V.paths(rule["paths"])).isEmpty,
                      ["any","string","integer","positiveInt","number","array","object","boolean"].contains(rule.string("type") ?? "any")
                else { throw CmsApiFailure.invalidOperation }
            }
        }
        for rule in try V.objects(step["assert"]) {
            guard let op = rule.string("op"), ["eq","neq","nonEmptyString","positiveInt","object","array"].contains(op),
                  !["eq","neq"].contains(op) || rule["value"] != nil else {
                throw CmsApiFailure.invalidOperation
            }
            _ = try V.path(rule["field"])
        }
        try V.check(["fail","checkpoint"].contains(step.string("onRefused") ?? "fail") &&
                    ["fail","lock_and_fail","lock_and_continue"].contains(step.string("onUncertain") ?? "fail"))
    }

    package static func expand(_ template: String, _ params: Row) throws -> String {
        guard template.hasPrefix("/"), template.utf8.count <= 512 else { throw CmsApiFailure.invalidOperation }
        var path = ""
        for part in template.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            var value = String(part)
            for (key, param) in params {
                guard V.name(key), value.contains("{" + key + "}") else { continue }
                let text = try V.scalar(param)
                guard !text.isEmpty, !text.allSatisfy({ $0 == "." }),
                      !text.contains(where: { "/\\%{}?#".contains($0) || $0.isNewline }) else {
                    throw CmsApiFailure.invalidInput
                }
                value = value.replacingOccurrences(of: "{" + key + "}", with: text)
            }
            guard !value.isEmpty, value != ".", value != "..",
                  !value.contains(where: { "\\%{}?#".contains($0) || $0.isNewline }),
                  let encoded = value.addingPercentEncoding(withAllowedCharacters: segment) else {
                throw CmsApiFailure.invalidOperation
            }
            path += "/" + encoded
        }
        try V.check(path.utf8.count <= 512)
        return path
    }

    package static func attach(_ item: CmsJSON?, at path: ArraySlice<String>, to body: inout Row,
                               reject: Bool) throws {
        guard let name = path.first else { throw CmsApiFailure.invalidOperation }
        if path.count == 1 {
            try V.check(!reject || body[name] == nil)
            if let item { body[name] = item }
        } else {
            guard body[name] == nil || body.object(name) != nil else { throw CmsApiFailure.invalidOperation }
            var child = body.object(name) ?? [:]
            try attach(item, at: path.dropFirst(), to: &child, reject: reject)
            if item != nil { body[name] = .object(child) }
        }
    }

    package static func request(_ step: Row, _ scope: Row, _ local: Row, origin: String) throws -> CmsApiOperationRunner.Request {
        func get(_ key: String) throws -> CmsJSON { try V.resolve(step[key] ?? .null, scope) }
        guard try get("originId") == .string(origin), let method = step.string("method"),
              let template = try get("path").stringValue else { throw CmsApiFailure.invalidOperation }
        let path = try expand(template, get("pathParams").objectValue ?? [:])
        let params = try get("query")
        try V.check(params == .null || params.objectValue != nil)
        let query = try (params.objectValue ?? [:]).mapValues(V.scalar)
        var body = try get("body").objectValue
        if step["body"] != nil { try V.check(body != nil) }
        for spec in try V.objects(step["localFields"]) {
            guard let name = spec.string("input"), let value = local[name], let key = spec["targetPath"],
                  var fields = body else { throw CmsApiFailure.invalidOperation }
            let omit = value == .null || (spec.bool("omitWhenEmpty") != false && value == .string(""))
            try attach(omit ? nil : value, at: V.path(key)[...], to: &fields,
                       reject: spec.bool("rejectIfPresent") != false)
            body = fields
        }
        return .init(method: method, path: path, query: query, body: body, readsSuccess: try readsSuccess(step))
    }

    private static func readsSuccess(_ step: Row) throws -> Bool {
        guard step["successPath"] == nil, step["extractRoot"] == nil else { return false }
        return try (step.object("extract") ?? [:]).values.contains { try V.paths($0.objectValue?["paths"]).contains(["success"]) }
    }

    package static func redact(_ value: CmsJSON, path: ArraySlice<String>) -> CmsJSON {
        guard let key = path.first else { return .null }
        let rest = path.dropFirst()
        switch value {
        case .array(let items) where key == "*":
            return .array(items.map { redact($0, path: rest) })
        case .array(var items):
            guard let index = Int(key), items.indices.contains(index) else { return value }
            items[index] = redact(items[index], path: rest)
            return .array(items)
        case .object(var fields):
            for name in key == "*" ? Array(fields.keys) : [key] {
                if let child = fields[name] { fields[name] = rest.isEmpty ? nil : redact(child, path: rest) }
            }
            return .object(fields)
        default: return value
        }
    }

    package static func project(_ step: Row, _ scope: Row, raw: Row) throws -> CmsJSON {
        var safe = CmsJSON.object(raw)
        if let path = step["successPath"] {
            let status = V.lookup(safe, try V.path(path))
            if status == .bool(false) { throw CmsApiFailure.refused }
            guard status == .bool(true) else { throw CmsApiFailure.invalidReply }
        }
        for path in try V.paths(step["redactPaths"], wildcard: true) {
            safe = redact(safe, path: path[...])
        }
        if let expr = step["extractRoot"] {
            guard let child = V.lookup(safe, try V.path(V.resolve(expr, scope)))
            else { throw CmsApiFailure.invalidReply }
            safe = child
        }
        var result = Row()
        for (name, expr) in step.object("extract") ?? [:] {
            guard let rule = expr.objectValue else { throw CmsApiFailure.invalidOperation }
            let paths = try V.paths(rule["paths"])
            guard var value = paths.lazy.compactMap({ V.lookup(safe, $0) }).first(where: { $0 != .null }) else {
                guard rule.bool("optional") == true else { throw CmsApiFailure.invalidReply }
                result[name] = .null
                continue
            }
            let type = rule.string("type") ?? "any"
            if ["positiveInt","integer","number"].contains(type), let s = value.stringValue, let n = Double(s) {
                value = .number(n)
            }
            guard V.typed(value, as: type) else { throw CmsApiFailure.invalidReply }
            result[name] = value
        }
        for rule in try V.objects(step["assert"]) {
            guard let value = V.lookup(.object(result), try V.path(rule["field"])),
                  let op = rule.string("op") else { throw CmsApiFailure.invalidReply }
            let valid: Bool
            switch op {
            case "eq","neq": valid = (value == (try V.resolve(rule["value"] ?? .null, scope))) == (op == "eq")
            case "nonEmptyString": valid = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            default: valid = V.typed(value, as: op)
            }
            if !valid { throw CmsApiFailure.invalidReply }
        }
        return .object(result)
    }
}
