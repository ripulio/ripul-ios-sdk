import Foundation
import RipulCmsCore

extension CmsApiOperationRunner {
    /// Pin the data site's definitions once per service session. A separate
    /// layout site can request a form without owning transport or credentials.
    /// Older site exporters carry the same JSON in a pure catalogue function.
    /// Prefer the explicit registries and never mix partial definitions.
    public init(siteFunctions: [CmsFunctionDef], apiOperations: [CmsJSON]? = nil,
                recordEditSessions: [CmsJSON]? = nil, host: Host) throws {
        let definitions = try Self(functions: siteFunctions, apiOperations: [], host: host)
        let direct = apiOperations?.isEmpty == false || recordEditSessions?.isEmpty == false
        // The new root is opt-in and self-contained. A malformed upgrade fails
        // before any requests. Direct registries retain their original contract.
        let version: Catalog = !direct && definitions.functions[Catalog.expanded.root] != nil ? .expanded : .legacy
        var plans = apiOperations ?? [], sessions = recordEditSessions ?? []
        var projections = Row(), forms = Row(), environment = Row(), others = Row()
        var entry: String?, sharing = 0.0

        // One level of explicitly named indexes. Only an index can import
        // definitions. Form values and service responses never name code.
        func load(_ catalog: String, root: Bool) throws {
            func fetch(_ key: String) throws -> CmsJSON {
                try definitions.evaluate(catalog, inputs: ["origin": .string(host.origin), "key": .string(key)])
            }
            guard let index = try fetch("index").objectValue, let schema = index.double("schemaVersion"),
                  schema == Double(version.rawValue) || (!root && schema == 1) else {
                throw Failure.invalidOperation
            }
            func append(_ kind: String, to target: inout [CmsJSON], limit: Int) throws {
                guard !direct else { return }
                let names = try V.strings(index[kind])
                try V.check(target.count + names.count <= limit && Set(names).count == names.count)
                for name in names {
                    try V.check(V.name(name) && name != "index")
                    let spec = try fetch(name)
                    try V.check(spec.objectValue?.string("slug") == name)
                    target.append(spec)
                }
            }
            try append("apiOperations", to: &plans, limit: version.operationLimit)
            try append("recordEditSessions", to: &sessions, limit: version.sessionLimit)
            func merge(_ key: String, into target: inout Row) throws {
                guard let raw = index[key] else { return }
                guard let items = raw.objectValue, Set(items.keys).isDisjoint(with: target.keys)
                else { throw Failure.invalidOperation }
                target.merge(items) { current, _ in current }
            }
            try merge("projections", into: &projections)
            try merge("forms", into: &forms)
            try merge("environment", into: &environment)
            try merge("sites", into: &others)
            if root, let seconds = index.double("shareReads") {
                try V.check((0...60).contains(seconds))
                sharing = seconds
            }
            if let raw = index["open"] {
                guard entry == nil, let name = raw.stringValue, V.name(name) else { throw Failure.invalidOperation }
                entry = name
            }
            let imports = try V.strings(index["imports"])
            try V.check(imports.count <= version.importLimit && Set(imports).count == imports.count && (root || imports.isEmpty))
            for name in imports {
                try V.check(name != catalog && V.name(name))
                try load(name, root: false)
            }
        }
        if definitions.functions[version.root] != nil { try load(version.root, root: true) }
        try self.init(functions: siteFunctions, apiOperations: plans, recordEditSessions: sessions, catalog: version, host: host)
        if let entry {
            guard let plan = operations[entry], !plan.writing, plan.inputs.isEmpty,
                  plan.origins.contains(host.origin), plan.cache == nil else { throw Failure.invalidOperation }
            entryOperation = entry
        }
        self.environment = environment
        self.sharing = sharing
        state = CmsOperationState(sharing: sharing)
        sites = try others.mapValues(CmsSiteAsk.Site.init)
        try checkSites()
        for (name, spec) in projections {
            guard let fn = functions[name] else { throw Failure.invalidOperation }
            self.projections[name] = try CmsOperationProjection(spec, fn)
        }
        for (mutation, value) in forms {
            guard let form = value.objectValue, let slug = form.string("editSessionSlug"),
                  let source = form.string("source"), V.name(source), V.name(mutation),
                  self.sessions[slug]?.mutation == mutation || self.privateReceipts[slug]?.mutation == mutation else { throw Failure.invalidOperation }
            formBindings[mutation] = (source, slug)
        }
    }

    /// Every step that asks another site names one the library lists.
    package func checkSites() throws {
        for plan in operations.values {
            for step in plan.steps where step.string("kind") == "site" { try V.check(sites[step.string("site") ?? ""] != nil) }
        }
    }

    /// Validate the site before the host has a session. This copy cannot send requests.
    public init(siteFunctions: [CmsFunctionDef], apiOperations: [CmsJSON]? = nil,
                recordEditSessions: [CmsJSON]? = nil, origin: String) throws {
        try self.init(siteFunctions: siteFunctions, apiOperations: apiOperations,
                      recordEditSessions: recordEditSessions, host: Host(origin: origin) { _ in
            throw Failure.closed
        })
        guard entryOperation != nil else { throw Failure.invalidOperation }
    }

    /// Initialise one fresh context using a declared read. Never share cached
    /// objects or write guards between identities. Credentials stay on the host.
    public func open(host: Host) async throws -> (library: Self, metadata: Row) {
        guard host.origin == self.host.origin, let name = entryOperation else { throw Failure.invalidOperation }
        var library = self
        library.host = host
        library.entryOperation = nil
        library.state = CmsOperationState(sharing: sharing)
        do {
            let result = try await library.run(name, inputs: [:], writing: false, bypassCache: true)
            try Task.checkCancellation()
            guard let output = result.objectValue, let session = output.object("session"),
                  let metadata = output.object("metadata"), session["nowIso"] == nil, session["nowLocal"] == nil,
                  Set(session.keys).isDisjoint(with: host.session.keys) else { throw Failure.invalidReply }
            library.host.session.merge(session) { old, _ in old }
            return (library, metadata)
        } catch {
            await library.close()
            throw error
        }
    }

    public func supports(_ slug: String, writing: Bool) -> Bool {
        guard let plan = operations[slug] else { return false }
        return plan.writing == writing && plan.origins.contains(host.origin)
    }

    /// Session-bound writes must pass through the opened form with its
    /// immutable key, revision and local receipt. Only standalone actions
    /// can be routed directly from a public mutation request.
    public func acceptsSubmission(_ slug: String) -> Bool {
        supports(slug, writing: true) && !privateReceipts.values.contains(where: { $0.mutation == slug }) && !sessions.values.contains {
            $0.mutation == slug || $0.update.string("operationSlug") == slug || $0.restore.string("operationSlug") == slug ||
            $0.review?.operations.contains(slug) == true
        }
    }

    /// A data site can supply the form binding independently of the layout.
    /// Never route an unrelated row source to a session for the same mutation.
    package func binding(mutation: String, source: String?, declared: String?) throws -> String {
        if let pair = formBindings[mutation] {
            guard source == pair.source, declared == nil || declared == pair.slug else { throw Failure.invalidOperation }
            return pair.slug
        }
        guard let declared else { throw Failure.invalidOperation }
        return declared
    }
}

/// A projection has independent input rows and array outputs. Optionally
/// expand nested collections, exposing only named columns to the function.
/// Header rows survive empty children. Aggregates run in later steps, once.
package struct CmsOperationProjection {
    package typealias V = CmsOperationValues
    package typealias Row = CmsApiRow
    package let source: CmsJSON
    package let input: String
    package let outputs: [String]
    package let size: Int
    // Optional, private sort columns are removed before returning the rows.
    package let sortKeys: [String: String]
    // Preserve dotted string output names for old sites. Literal paths
    // require an alias so nested and literal fields cannot collide.
    package struct Column {
        package let key: String
        package let path: [String]

        package init(_ raw: CmsJSON) throws {
            if let key = raw.stringValue {
                self.key = key
                path = try V.path(raw)
            } else {
                guard let item = raw.objectValue, item.count == 2,
                      let alias = item.string("as"), V.name(alias) else { throw CmsApiFailure.invalidOperation }
                key = alias
                path = try V.path(item["path"])
            }
        }

        package static func list(_ raw: CmsJSON?) throws -> [Self] {
            guard let raw else { return [] }
            guard case .array(let values) = raw else { throw CmsApiFailure.invalidOperation }
            let columns = try values.map(Self.init)
            try V.check(Set(columns.map(\.key)).count == columns.count)
            return columns
        }
    }
    package let header: [Column]
    package let presence: [Column]
    package let scalars: [Column]
    package let nonempty: [Column]
    package let maxRows: Int?
    package struct Child {
        package let source: Column
        package let columns: [Column]
        package let required: Bool
        package let dates: [String: Zone]
    }
    /// A zone by name, or `"device"`: the one the phone is in as it is read.
    package enum Zone {
        case named(TimeZone), device

        init(_ value: CmsJSON) throws {
            guard let name = value.stringValue else { throw CmsApiFailure.invalidOperation }
            if name == "device" { self = .device; return }
            guard let zone = TimeZone(identifier: name) else { throw CmsApiFailure.invalidOperation }
            self = .named(zone)
        }

        func on(_ device: TimeZone) -> TimeZone {
            if case .named(let zone) = self { zone } else { device }
        }
    }
    package let children: [Child]

    package init(_ json: CmsJSON, _ function: CmsFunctionDef) throws {
        guard let spec = json.objectValue, let input = spec.string("input"),
              function.inputs.contains(where: { $0.name == input && $0.type == "json" }),
              let size = spec.double("size").flatMap({ Int(exactly: $0) }), (1...256).contains(size)
        else { throw CmsApiFailure.invalidOperation }
        source = json
        self.input = input
        self.size = size
        outputs = try V.strings(spec["outputs"])
        sortKeys = try (spec.object("sortKeys") ?? [:]).mapValues {
            guard let name = $0.stringValue, V.name(name) else { throw CmsApiFailure.invalidOperation }
            return name
        }
        try V.check((spec["sortKeys"] == nil || spec.object("sortKeys") != nil)
                    && Set(sortKeys.keys).isSubset(of: outputs))
        header = try Column.list(spec["header"])
        presence = try Column.list(spec["presence"])
        scalars = try Column.list(spec["scalars"])
        nonempty = try Column.list(spec["nonempty"])
        maxRows = spec.double("maxRows").flatMap(Int.init(exactly:))
        try V.check((spec["maxRows"] == nil || (maxRows ?? 0) > 0)
                    && (spec["scalars"] == nil || (!scalars.isEmpty && header.isEmpty))
                    && (nonempty.isEmpty || !scalars.isEmpty)
                    && Set((scalars + nonempty).map(\.key)).count == scalars.count + nonempty.count)
        children = try V.objects(spec["children"]).map { child in
            guard let selector = child["path"] else { throw CmsApiFailure.invalidOperation }
            let path = try Column(selector)
            let columns = try Column.list(child["columns"])
            try V.check(!columns.isEmpty && (child["required"] == nil || child.bool("required") != nil))
            let dates = try (child.object("dates") ?? [:]).mapValues(Zone.init)
            try V.check((child["dates"] == nil || child.object("dates") != nil)
                        && Set(dates.keys).isSubset(of: columns.map(\.key)))
            return Child(source: path, columns: columns, required: child.bool("required") == true, dates: dates)
        }
        try V.check(!outputs.isEmpty && Set(outputs).count == outputs.count && outputs.allSatisfy(V.name)
                    && children.count <= 16 && header.isEmpty == children.isEmpty
                    && (presence.isEmpty || !children.isEmpty)
                    && Set(children.map { $0.source.key }).count == children.count)
    }

    package func run(_ args: Row, device: TimeZone = .current, evaluate: (Row) throws -> CmsJSON) throws -> CmsJSON {
        // A list the plan says may be missing (`optional`) is an empty one: some servers leave a list out when there is nothing in it.
        let items: [CmsJSON]
        switch args[input] {
        case .array(let list)?: items = list
        case .null?: items = []
        default: throw CmsApiFailure.invalidReply
        }
        guard items.count <= (maxRows ?? Int.max) else { throw CmsApiFailure.invalidReply }
        var constants = args
        constants[input] = nil
        var output = Dictionary(uniqueKeysWithValues: outputs.map { ($0, [CmsJSON]()) })
        var batch = [CmsJSON]()
        func flush() throws {
            guard !batch.isEmpty else { return }
            try Task.checkCancellation()
            var fields = constants
            fields[input] = .array(batch)
            let response = try evaluate(fields)
            for key in outputs {
                guard case .array(let rows) = response.objectValue?[key] else { throw CmsApiFailure.invalidReply }
                output[key]?.append(contentsOf: rows)
            }
            batch.removeAll(keepingCapacity: true)
        }
        func add(_ item: CmsJSON) throws {
            batch.append(item)
            if batch.count == size { try flush() }
        }
        // Let the system time-zone database supply offsets at each instant.
        // The sandbox has no clock and a fixed offset fails at DST boundaries.
        var formatters = [TimeZone: ISO8601DateFormatter]()
        func select(_ row: CmsJSON, _ keys: [Column], dates: [String: Zone] = [:]) throws -> CmsJSON {
            guard row.objectValue != nil else { throw CmsApiFailure.invalidReply }
            var fields = Row()
            for column in keys { fields[column.key] = V.lookup(row, column.path) }
            for (key, named) in dates {
                guard let value = fields[key], value != .null else { continue }
                let zone = named.on(device)
                guard let instant = V.instant(value) else { throw CmsApiFailure.invalidReply }
                let formatter: ISO8601DateFormatter
                if let existing = formatters[zone] { formatter = existing }
                else {
                    formatter = ISO8601DateFormatter()
                    formatter.timeZone = zone
                    formatter.formatOptions.insert(.withFractionalSeconds)
                    formatters[zone] = formatter
                }
                fields[key] = .string(formatter.string(from: instant))
            }
            return .object(fields)
        }
        for item in items {
            if !scalars.isEmpty {
                // Project flat columns before the sandbox sees a batch. A path
                // selecting an object must never expose its other properties.
                guard item.objectValue != nil else { throw CmsApiFailure.invalidReply }
                var fields = Row()
                for column in scalars {
                    guard let value = V.lookup(item, column.path) else { continue }
                    switch value {
                    case .array, .object: break
                    default: fields[column.key] = value
                    }
                }
                for column in nonempty {
                    let value = V.lookup(item, column.path)
                    fields[column.key] = .bool(value != nil && value != .null && value != .string(""))
                }
                try add(.object(fields))
                continue
            }
            if children.isEmpty { try add(item); continue }
            let parent = try select(item, header)
            // Test for the presence of a field without exposing its contents
            // (which may be very large). An empty array is still present.
            var info: Row = ["parent": parent]
            if !presence.isEmpty {
                var flags = Row()
                for column in presence { flags[column.key] = .bool(V.lookup(item, column.path) != nil) }
                info["present"] = .object(flags)
            }
            try add(.object(info))
            for child in children {
                guard let records = V.lookup(item, child.source.path), records != .null else {
                    if child.required { throw CmsApiFailure.invalidReply }
                    continue
                }
                guard case .array(let list) = records else { throw CmsApiFailure.invalidReply }
                for record in list {
                    try add(.object(["parent": parent, "collection": .string(child.source.key),
                                     "item": try select(record, child.columns, dates: child.dates)]))
                }
            }
        }
        try flush()
        // Sort after the final batch. Sorting pages independently scrambles
        // interleaved collections and empty parents with their own rows.
        for (column, key) in sortKeys {
            let keyed: [(String, CmsJSON)] = try (output[column] ?? []).map { value in
                guard var row = value.objectValue,
                      let order = row.removeValue(forKey: key)?.stringValue else { throw CmsApiFailure.invalidReply }
                return (order, .object(row))
            }
            output[column] = keyed.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        return .object(output.mapValues(CmsJSON.array))
    }
}
