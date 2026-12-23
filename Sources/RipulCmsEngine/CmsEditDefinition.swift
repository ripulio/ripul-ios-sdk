import Foundation
import RipulCmsCore

/// A single session description belongs to its operation library. Only a
/// direct mapping to a declared local input may mention a private field.
package struct CmsEditDefinition {
    package typealias V = CmsOperationValues
    package typealias Row = CmsApiRow
    package struct Version {
        package var fields: Row
        package var local: Row
        package var privateReceipt: Row = [:]

        package init(fields: Row, local: Row, privateReceipt: Row = [:]) {
            self.fields = fields
            self.local = local
            self.privateReceipt = privateReceipt
        }
    }
    package let slug: String
    package let mutation: String?
    package let keys: [String]
    package let binding: Row
    package let watch: Set<String>
    package let local: Set<String>
    package let revision: String?
    package let read: Row
    package let update: Row
    package let restore: Row
    package let compare: [Row]
    package let invariants: [Row]
    package let receipt: Row
    package let normalize: String?
    package let review: CmsPendingReview?

    package init(_ json: CmsJSON, plans: [String: CmsOperationPlan], functions: [String: CmsFunctionDef]) throws {
        guard let spec = json.objectValue, spec.double("schemaVersion") == 1,
              let name = spec.string("slug"), V.name(name), let get = spec.object("read"),
              let put = spec.object("update"), case .array(let checks) = spec["compareFields"]
        else { throw CmsApiFailure.invalidOperation }
        slug = name
        mutation = spec.string("mutationSlug")
        keys = try V.strings(spec["recordKeys"])
        binding = spec.object("bindRow") ?? [:]
        watch = Set(try V.strings(spec["watchFields"]))
        local = Set(try V.strings(spec["privateFields"]))
        revision = spec.string("revisionField")
        read = get
        update = put
        restore = spec.object("restore") ?? put
        normalize = spec.string("normalizeFunction")
        receipt = spec.object("receipt") ?? [:]
        compare = try checks.map {
            if let field = $0.stringValue { return ["field": .string(field)] }
            guard let rule = $0.objectValue else { throw CmsApiFailure.invalidOperation }
            return rule
        }
        invariants = try V.objects(spec["restoreInvariants"])
        try V.check((1...12).contains(keys.count) && Set(keys).count == keys.count && watch.count <= 32 &&
                    local.count <= 16 && (1...32).contains(compare.count) && invariants.count <= 16)
        try V.check(Set(keys).union(watch).union(local).allSatisfy(V.name) && local.isDisjoint(with: keys) &&
                    watch.isDisjoint(with: keys) && (spec["restore"] == nil || spec.object("restore") != nil))
        if let revision { try V.check(V.name(revision) && !local.contains(revision) && !watch.contains(revision)) }
        if let normalize { try V.check(functions[normalize]?.inputs.map(\.name) == ["record"]) }
        let candidates = try V.objects(get["candidateScopes"])
        try V.check(candidates.count <= 8)
        if let path = get["collectionPath"] {
            _ = try V.path(path)
            let match = try V.objects(get["match"])
            for rule in match { _ = try V.path(rule["field"]) }
            try V.check(!match.isEmpty && get["recordPath"] == nil && match.allSatisfy { $0["equals"] != nil })
        }
        for rule in compare + invariants {
            let path = try V.path(rule["field"])
            guard !local.contains(path[0]),
                  ["exact","instant"].contains(rule.string("compareAs") ?? "exact") else { throw CmsApiFailure.invalidOperation }
        }
        for map in [binding.object("formFields"), receipt.object("fields"), receipt.object("numbers")] {
            if let map { try V.check(local.isDisjoint(with: map.keys)) }
        }
        try V.check(local.isDisjoint(with: V.strings(binding["rowFields"])))
        // A lookup hint (such as the date of a list item) may be mutable.
        // Check it when opening, independently of the permanent record key.
        for rule in try V.objects(binding["match"]) {
            let path = try V.path(rule["field"])
            guard !local.contains(path[0]),
                  rule["equals"] != nil else { throw CmsApiFailure.invalidOperation }
        }
        for (alias, value) in binding.object("privateDisplay") ?? [:] {
            guard let field = value.objectValue?.string("field"), local.contains(field),
                  V.name(alias), !local.contains(alias), !keys.contains(alias), alias != revision else {
                throw CmsApiFailure.invalidOperation
            }
        }
        if let pending = spec["review"] {
            // Explicit page binding only. Never override an existing row editor.
            try V.check(mutation == nil)
            review = try CmsPendingReview(pending, keys: keys, local: local, update: put, restore: restore, plans: plans)
        } else { review = nil }
        let privateNames = local
        func publicRefs(_ value: CmsJSON) throws {
            try V.refs(value) { path in
                if path == ["mode"] { return }
                guard path.count >= 2, !privateNames.contains(path[1]),
                      ["row","key","original","current","latest","attempted","draft","record","session"].contains(path[0])
                else { throw CmsApiFailure.invalidOperation }
            }
        }
        for map in [binding, get, receipt] { try publicRefs(.object(map)) }
        for (map, writing) in [(get, false), (put, true), (restore, true)] {
            if let path = map["recordPath"] { _ = try V.path(path) }
            guard let op = map.string("operationSlug"), let plan = plans[op], plan.writing == writing,
                  let inputs = map.object("inputs") else { throw CmsApiFailure.invalidOperation }
            for (name, value) in inputs {
                guard let param = plan.inputs[name] else { throw CmsApiFailure.invalidOperation }
                if param.bool("private") == true {
                    let ref = try V.reference(value.objectValue?["ref"])
                    guard writing, value.objectValue?.count == 1, ref.count == 2,
                          ref[0] == "draft", privateNames.contains(ref[1]) else { throw CmsApiFailure.invalidOperation }
                } else { try publicRefs(value) }
            }
        }
    }

    package func key(for row: Row) throws -> Row {
        var key = Row()
        for name in try V.strings(binding["rowFields"]) {
            guard let value = row[name], value != .null else { throw CmsApiFailure.invalidInput }
        }
        for name in keys {
            let expression = binding.object("keyMap")?[name] ?? .object(["ref": .string("$row." + name)])
            let value = try V.resolve(expression, ["row": .object(row)])
            guard value != .null else { throw CmsApiFailure.invalidInput }
            key[name] = value
        }
        return key
    }

    package func version(_ fields: Row, key: Row, result: CmsOperationResult,
                 host: CmsApiOperationRunner.Host) throws -> Version {
        guard keys.allSatisfy({ fields[$0] == key[$0] }), local.isDisjoint(with: fields.keys) else {
            throw CmsApiFailure.invalidReply
        }
        if let revision, fields[revision] == nil || fields[revision] == .null { throw CmsApiFailure.invalidReply }
        if local.isEmpty { return Version(fields: fields, local: [:]) }
        guard let extract = host.readPrivate, let observed = try? extract(slug, fields, result.raw),
              local.isSubset(of: observed.keys) else { throw CmsApiFailure.invalidReply }
        return Version(fields: fields, local: observed.filter { local.contains($0.key) },
                       privateReceipt: observed.filter { !local.contains($0.key) })
    }
}
