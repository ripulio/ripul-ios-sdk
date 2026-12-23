import Foundation
import RipulCmsCore

/// A private editor owns exactly one fixed resource. The catalogue carries
/// descriptors only. Its fields never become query results or operation steps.
package struct CmsPrivateReceipt {
    package typealias V = CmsOperationValues
    package typealias Row = CmsApiRow

    package struct Identity {
        package let field: String
        package let read: [String]
        package let write: [String]?
        package let bound: Bool
    }
    package struct Field: Identifiable {
        package enum Kind: String { case text, decimal, integer, boolean, choice }
        package let id: String
        package let read: [String]
        package let write: [String]
        package let kind: Kind
        package let label: String
        package let required: Bool
        package let choices: [String]
        package let scale: Int
        package let minimum: Double?
        package let maximum: Double?

        package init(_ item: Row) throws {
            guard let id = item.string("field"), V.name(id), let label = item.string("label"),
                  (1...100).contains(label.utf8.count), let kind = Kind(rawValue: item.string("type") ?? "text")
            else { throw CmsApiFailure.invalidOperation }
            self.id = id
            self.label = label
            self.kind = kind
            for key in ["min", "max", "scale"] where item[key] != nil {
                try V.check(item.double(key)?.isFinite == true && (kind == .integer || kind == .decimal))
            }
            try V.check(item["required"] == nil || item.bool("required") != nil)
            try V.check(item["type"] == nil || item.string("type") != nil)
            required = item.bool("required") == true
            read = try V.path(item["readPath"])
            write = try V.path(item["writePath"])
            choices = try V.strings(item["choices"])
            minimum = item.double("min")
            maximum = item.double("max")
            guard let scale = Int(exactly: item.double("scale") ?? 2), (0...8).contains(scale),
                  (minimum ?? -.infinity) <= (maximum ?? .infinity),
                  Set(item.keys).isSubset(of: ["field","label","readPath","writePath","type","choices","required","min","max","scale"]),
                  kind == .choice ? (1...48).contains(choices.count) : choices.isEmpty,
                  Set(choices).count == choices.count, choices.allSatisfy({ $0.utf8.count <= 96 })
            else { throw CmsApiFailure.invalidOperation }
            self.scale = scale
        }

        // Decimal text stays decimal through the write, including minor units.
        // Only the transport may see the typed value.
        package func canonical(_ input: CmsJSON) throws -> CmsJSON {
            if input == .null || input == .string("") {
                guard !required else { throw CmsApiFailure.invalidInput }
                return .null
            }
            switch kind {
            case .boolean:
                guard case .bool = input else { throw CmsApiFailure.invalidInput }
                return input
            case .text, .choice:
                guard case .string(let value) = input, value.utf8.count <= 256,
                      value.rangeOfCharacter(from: .controlCharacters) == nil,
                      kind != .choice || choices.contains(value) else { throw CmsApiFailure.invalidInput }
                return input
            case .decimal, .integer:
                let text: String
                switch input {
                case .string(let s): text = s
                case .number(let n) where n.isFinite: text = String(n)
                default: throw CmsApiFailure.invalidInput
                }
                guard text.utf8.count <= 24, text.range(of: #"^-?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
                      let decimal = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                      let number = Double(text), minimum.map({ number >= $0 }) ?? true,
                      maximum.map({ number <= $0 }) ?? true else { throw CmsApiFailure.invalidInput }
                var value = decimal
                var rounded = Decimal()
                NSDecimalRound(&rounded, &value, kind == .integer ? 0 : scale, .plain)
                guard rounded == decimal else { throw CmsApiFailure.invalidInput }
                if kind == .integer {
                    guard Int(exactly: number) != nil, abs(number) < 9_007_199_254_740_992 else { throw CmsApiFailure.invalidInput }
                    return .number(number)
                }
                return .string(NSDecimalNumber(decimal: decimal).stringValue)
            }
        }
    }

    package let slug: String
    package let mutation: String
    package let origin: String
    package let path: String
    package let method: String
    package let success: [String]
    package let identity: [Identity]
    package let fields: [Field]
    package let requirements: [([String], CmsJSON)]

    package init(_ root: Row) throws {
        guard Set(root.keys) == ["schemaVersion","slug","mutationSlug","privateReceipt"],
              root.double("schemaVersion") == 1, let slug = root.string("slug"), V.name(slug),
              let mutation = root.string("mutationSlug"), V.name(mutation),
              let spec = root.object("privateReceipt"),
              Set(spec.keys).isSubset(of: ["originId","path","method","successPath","identity","fields","requires","sessionBound"]),
              let origin = spec.string("originId"), !origin.isEmpty, let path = spec.string("path"),
              let method = spec.string("method"), ["PUT","PATCH"].contains(method) else {
            throw CmsApiFailure.invalidOperation
        }
        self.slug = slug
        self.mutation = mutation
        self.origin = origin
        self.path = path
        self.method = method
        success = try V.path(spec["successPath"])
        identity = try V.objects(spec["identity"]).map { entry in
            guard let name = entry.string("field"), V.name(name),
                  Set(entry.keys).isSubset(of: ["field","readPath","writePath","bindRow"]),
                  let bound = entry.bool("bindRow") else { throw CmsApiFailure.invalidOperation }
            return try Identity(field: name, read: V.path(entry["readPath"]),
                                write: entry["writePath"].map { try V.path($0) }, bound: bound)
        }
        requirements = try V.objects(spec["requires"]).map { entry in
            guard Set(entry.keys) == ["readPath","equals"], let value = entry["equals"],
                  value.objectValue == nil, value.arrayValue == nil else { throw CmsApiFailure.invalidOperation }
            return (try V.path(entry["readPath"]), value)
        }
        fields = try V.objects(spec["fields"]).map(Field.init)
        let bound = identity.filter(\.bound)
        let all = identity.map(\.field) + fields.map(\.id)
        try V.check((1...8).contains(identity.count) && (1...24).contains(fields.count) &&
                    requirements.count <= 12 && Set(all).count == all.count)
        // A singleton uses only the authenticated session and the server's
        // original record identity. A parameterized route must bind a row key.
        try V.check(bound.isEmpty ? spec.bool("sessionBound") == true && !path.contains("{") :
                      bound.contains { path.contains("{" + $0.field + "}") })
        _ = try CmsOperationHTTP.expand(path, Dictionary(uniqueKeysWithValues: bound.map { ($0.field, .string("x")) }))
        for paths in [identity.compactMap(\.write) + fields.map(\.write), identity.map(\.read) + fields.map(\.read)] {
            for (index, parts) in paths.enumerated() {
                try V.check(!paths.dropFirst(index + 1).contains { $0.starts(with: parts) || parts.starts(with: $0) })
            }
        }
    }

    package struct Receipt: Equatable {
        package let identity: Row
        package let values: Row
    }

    package static func key(_ value: CmsJSON?) throws -> CmsJSON {
        switch value {
        case .number(let n)? where n > 0 && n < 9_007_199_254_740_992 && Int(exactly: n) != nil: return .number(n)
        case .string(let s)? where !s.isEmpty && s.utf8.count <= 128 && s.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil:
            return .string(s)
        default: throw CmsApiFailure.invalidReply
        }
    }

    package func record(_ raw: Row, bound: Row) throws -> Receipt {
        let input = CmsJSON.object(raw)
        guard V.lookup(input, success) == .bool(true),
              requirements.allSatisfy({ V.lookup(input, $0.0) == $0.1 })
        else { throw CmsApiFailure.invalidReply }
        var ids = Row(), values = Row()
        for name in identity {
            let value = try Self.key(V.lookup(input, name.read))
            guard !name.bound || bound[name.field] == value else { throw CmsApiFailure.staleRevision }
            ids[name.field] = value
        }
        for field in fields {
            guard let value = V.lookup(input, field.read) else { throw CmsApiFailure.invalidReply }
            values[field.id] = value == .null ? .null : try field.canonical(value)
        }
        return Receipt(identity: ids, values: values)
    }

    package func changes(_ draft: Row, from receipt: Receipt) throws -> (body: Row, expected: Receipt) {
        var body = Row(), expected = Row()
        for field in fields {
            guard let input = draft[field.id] else { throw CmsApiFailure.invalidInput }
            let value = try field.canonical(input)
            expected[field.id] = value
            if value != receipt.values[field.id] {
                try CmsOperationHTTP.attach(value, at: field.write[...], to: &body, reject: true)
            }
        }
        guard !body.isEmpty else { throw CmsApiFailure.invalidInput }
        for entry in identity {
            if let target = entry.write {
                try CmsOperationHTTP.attach(receipt.identity[entry.field], at: target[...], to: &body, reject: true)
            }
        }
        return (body, Receipt(identity: receipt.identity, values: expected))
    }
}
