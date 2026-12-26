import Foundation
import RipulCmsCore

/// One pinned library and transport per authenticated client. The caller owns
/// credentials, session expiry and the trusted origin. Plans only see JSON.
public struct CmsApiOperationRunner {
    public typealias Row = [String: CmsJSON]
    public struct Request {
        public let method: String
        public let path: String
        public let query: [String: String]
        public let body: Row?
        /// The step reads `success` itself, so it wants the answer that says no as well: what is wrong with a file, or
        /// whose purchase it is. A transport that refuses `success: false` by itself leaves this one to the plan.
        public let readsSuccess: Bool

        package init(method: String, path: String, query: [String: String], body: Row?, readsSuccess: Bool = false) {
            self.method = method
            self.path = path
            self.query = query
            self.body = body
            self.readsSuccess = readsSuccess
        }
    }
    public typealias Send = (Request) async throws -> Row
    /// Asks another CMS site (a step of kind `site`). Throws as `Send` does.
    public typealias AskSite = (CmsSiteAsk) async throws -> Row
    public typealias PrivateReader = (_ sessionSlug: String, _ record: Row, _ raw: [String: Row]) throws -> Row?
    /// Re-encode a changed local value using the device-only receipt from its read.
    public typealias PrivateEncoder = (_ field: String, _ value: CmsJSON, _ receipt: Row) throws -> CmsJSON
    public typealias Confirmation = (_ operationSlug: String, _ matched: Row, _ raw: [String: Row]) throws -> Bool
    public enum Failure: Error, Equatable, LocalizedError {
        case invalidOperation, invalidInput, refused, invalidReply, blocked, uncertain, unconfirmed, checkpoint
        case busy, closed, conflict, staleRevision, restoreMismatch
        public var errorDescription: String? {
            switch self {
            case .invalidOperation: return "This couldn’t be done just now. Try again in a moment."
            case .invalidInput: return "Check the entered values."
            case .invalidReply: return "What came back couldn’t be read. Try again in a moment."
            case .refused: return "That wasn’t accepted. Check it and try again."
            case .checkpoint: return "Part of the save succeeded. Retry with the same values."
            case .busy: return "A change is still in progress."
            case .closed: return "Reopen the record to edit it."
            case .conflict, .staleRevision: return "The record has changed. Reopen it to check the latest values."
            case .restoreMismatch: return "This came back different from before. Check it."
            case .blocked, .uncertain, .unconfirmed: return "The last change could not be confirmed. Check the record before trying again."
            }
        }
    }

    /// A definite rejection with the host's own words for the person, handled
    /// everywhere as `Failure.refused` is: nothing was written, and it may be tried again.
    public struct Refusal: Error, Equatable, LocalizedError {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    /// Whether the service definitely turned the request away, with words or without.
    public static func refused(_ error: Error) -> Bool {
        error is Refusal || error as? Failure == .refused
    }

    public struct FailureTrace: Equatable, Sendable {
        public let operationSlug: String
        public let stepId: String?
        public let stepKind: String?
        public let target: String?
        public let failureCode: String
        public let safeDetail: String?
        /// It ended because the connection did.
        public let connection: Bool
        /// Something had gone to the service by then that wasn't turned away.
        public let sent: Bool

        public init(operationSlug: String, stepId: String?, stepKind: String?, target: String?,
                    failureCode: String, safeDetail: String?, connection: Bool = false, sent: Bool = false) {
            self.operationSlug = operationSlug
            self.stepId = stepId
            self.stepKind = stepKind
            self.target = target
            self.failureCode = failureCode
            self.safeDetail = safeDetail
            self.connection = connection
            self.sent = sent
        }

        /// The same, with what the end of the run knows as well.
        fileprivate func ended(_ last: Self) -> Self {
            .init(operationSlug: operationSlug, stepId: stepId, stepKind: stepKind, target: target, failureCode: failureCode,
                  safeDetail: safeDetail, connection: connection || last.connection, sent: sent || last.sent)
        }
    }

    /// The last run of this save ended because the connection did, and it may be sent again as it is: it looks at what
    /// is there before it changes anything (`resume: { fresh: true }`). So a host may let it wait for a connection, as it
    /// does one that never left the phone.
    public func lostToConnection(_ slug: String) -> Bool {
        operations[slug]?.fresh == true && host.traces.get(slug)?.connection == true
    }

    /// The last run of this save failed after something of it had gone to the service, so what a page shows may be out of date.
    public func mayHaveChanged(_ slug: String) -> Bool { host.traces.get(slug)?.sent == true }

    package final class TraceStore: @unchecked Sendable {
        private let lock = NSLock()
        private var traces: [String: FailureTrace] = [:]
        private var lastFunctionError: (slug: String, message: String)?

        package func clear(_ slug: String) {
            lock.lock()
            traces.removeValue(forKey: slug)
            lastFunctionError = nil
            lock.unlock()
        }

        /// The first of a run says most. A later one only adds what it ended with.
        package func record(_ trace: FailureTrace, overwrite: Bool = false) {
            lock.lock()
            traces[trace.operationSlug] = overwrite ? trace : traces[trace.operationSlug]?.ended(trace) ?? trace
            lock.unlock()
        }

        package func recordFunctionError(slug: String, message: String) {
            lock.lock()
            lastFunctionError = (slug, String(message.prefix(240)))
            lock.unlock()
        }

        package func consumeFunctionError(for slug: String) -> String? {
            lock.lock()
            defer { lock.unlock() }
            guard let err = lastFunctionError, err.slug == slug else { return nil }
            lastFunctionError = nil
            return err.message
        }

        package func get(_ slug: String) -> FailureTrace? {
            lock.lock()
            defer { lock.unlock() }
            return traces[slug]
        }
    }

    /// Throw Failure.refused, or a Refusal with words, only for a definite rejection. A
    /// transport error after dispatch is an unknown result and never triggers an automatic retry.
    public struct Host {
        // The same authenticated host may be copied into several page loaders.
        package let libraries = CmsOperationLibraries()
        package let traces = TraceStore()
        package let resources: CmsSessionResources
        package let origin: String
        package var session: Row
        package let clock: () -> Date
        /// The zone the phone is in, which can change with the app open.
        package let zone: () -> TimeZone
        package let readPrivate: PrivateReader?
        package let encodePrivate: PrivateEncoder?
        package let confirm: Confirmation?
        package let send: Send
        package let askSite: AskSite

        public init(origin: String, session: Row = [:], clock: @escaping () -> Date = Date.init,
                    zone: @escaping () -> TimeZone = { .current }, readPrivate: PrivateReader? = nil, encodePrivate: PrivateEncoder? = nil,
                    confirm: Confirmation? = nil, resources: CmsSessionResources = CmsSessionResources(),
                    askSite: @escaping AskSite = CmsSiteService.standard.send, send: @escaping Send) {
            self.resources = resources
            self.origin = origin
            self.session = session
            self.clock = clock
            self.zone = zone
            self.readPrivate = readPrivate
            self.encodePrivate = encodePrivate
            self.confirm = confirm
            self.askSite = askSite
            self.send = send
        }
    }

    package typealias V = CmsOperationValues
    package var host: Host
    package var entryOperation: String?
    public internal(set) var environment = Row()
    /// The other sites its operations may ask, by the name a step uses.
    package var sites = [String: CmsSiteAsk.Site]()
    package let functions: [String: CmsFunctionDef]
    package let operations: [String: CmsOperationPlan]
    package let sessions: [String: CmsEditDefinition]
    package let privateReceipts: [String: CmsPrivateReceipt]
    package var projections = [String: CmsOperationProjection]()
    package var formBindings = [String: (source: String, slug: String)]()
    /// For how many seconds a read alike shares what one was just told: the library's `shareReads`.
    package var sharing = 0.0
    package var state = CmsOperationState()
    package let invalidate: ([String]) async -> Void

    public init(functions: [CmsFunctionDef], origin: String, send: @escaping Send) throws {
        try self.init(functions: functions, apiOperations: [], host: Host(origin: origin, send: send))
    }

    public init(functions: [CmsFunctionDef], apiOperations: [CmsJSON], recordEditSessions: [CmsJSON] = [],
                host: Host, invalidate: @escaping ([String]) async -> Void = { _ in }) throws {
        try self.init(functions: functions, apiOperations: apiOperations, recordEditSessions: recordEditSessions,
                      catalog: .legacy, host: host, invalidate: invalidate)
    }

    package enum Catalog: Int {
        case legacy = 1, expanded = 2
        package var root: String { self == .expanded ? "api_operations_v2" : "api_operations" }
        // Each one is read once as the library opens, off the main thread. An app refuses a library over its own
        // limit and keeps the one it had, so a site goes past an older app's (128 and 16 before SDK 0.8.4, 192 and 24
        // before 0.10.1, 256 and 32 before 0.10.5) only once that app is out of use. The server's twin is CATALOG_LIMITS in
        // cmsOperations/runner.ts.
        package var operationLimit: Int { self == .expanded ? 512 : 64 }
        package var importLimit: Int { self == .expanded ? 64 : 8 }
        package var sessionLimit: Int { 64 }
    }

    package init(functions: [CmsFunctionDef], apiOperations: [CmsJSON], recordEditSessions: [CmsJSON],
         catalog: Catalog, host: Host, invalidate: @escaping ([String]) async -> Void = { _ in }) throws {
        try V.check(!host.origin.isEmpty && apiOperations.count <= catalog.operationLimit &&
                    recordEditSessions.count <= catalog.sessionLimit)
        var registry = [String: CmsFunctionDef]()
        for function in functions {
            try V.check(registry[function.slug] == nil)
            registry[function.slug] = function
        }
        var plans = [String: CmsOperationPlan]()
        for json in apiOperations {
            let plan = try CmsOperationPlan(json, functions: registry)
            try V.check(plans[plan.slug] == nil)
            plans[plan.slug] = plan
        }
        for plan in plans.values { try Self.validateCalls(plan, plans, stack: []) }
        var edits = [String: CmsEditDefinition]()
        var bound = Set<String>()
        var receipts = [String: CmsPrivateReceipt]()
        for json in recordEditSessions {
            if let row = json.objectValue, row["privateReceipt"] != nil {
                let spec = try CmsPrivateReceipt(row)
                try V.check(receipts[spec.slug] == nil && edits[spec.slug] == nil &&
                            plans[spec.slug] == nil && plans[spec.mutation] == nil &&
                            spec.origin == host.origin && bound.insert(spec.mutation).inserted)
                receipts[spec.slug] = spec
                continue
            }
            let spec = try CmsEditDefinition(json, plans: plans, functions: registry)
            try V.check(edits[spec.slug] == nil && receipts[spec.slug] == nil)
            if let mutation = spec.mutation { try V.check(bound.insert(mutation).inserted) }
            edits[spec.slug] = spec
        }
        self.host = host
        self.functions = registry
        self.operations = plans
        self.sessions = edits
        self.privateReceipts = receipts
        self.invalidate = invalidate
    }

    private static func validateCalls(_ plan: CmsOperationPlan, _ plans: [String: CmsOperationPlan], stack: [String]) throws {
        try V.check(stack.count <= 3 && !stack.contains(plan.slug))
        for step in plan.steps where step.string("kind") == "operation" {
            guard let name = step.string("operationSlug"), let child = plans[name], plan.writing || !child.writing,
                  let args = step.object("inputs"), Set(args.keys).isSubset(of: child.inputs.keys) else {
                throw Failure.invalidOperation
            }
            for (key, spec) in child.inputs where spec.bool("required") == true {
                try V.check(args[key] != nil || spec["defaultValue"] != nil)
            }
            try validateCalls(child, plans, stack: stack + [plan.slug])
        }
    }

    /// Only text from the pinned definition may override the localized fallback.
    /// This is presentation only. Retry eligibility remains in the operation state.
    public func feedback(for slug: String, failure: Failure) -> String {
        let key: String
        switch failure {
        case .refused: key = "refused"
        case .checkpoint: key = "checkpoint"
        case .uncertain: key = "uncertain"
        case .unconfirmed: key = "unconfirmed"
        case .blocked: key = "blocked"
        case .invalidOperation: key = "failed" // a function of the site turned it away, or a step couldn't be read
        default: return failure.localizedDescription
        }
        return operations[slug]?.feedback[key] ?? failure.localizedDescription
    }

    public func evaluate(_ slug: String, inputs: Row) throws -> CmsJSON {
        try function(slug, inputs, parse: true)
    }

    public func lastFailureTrace(for slug: String) -> FailureTrace? {
        host.traces.get(slug)
    }

    private func function(_ slug: String, _ inputs: Row, parse: Bool) throws -> CmsJSON {
        guard let fn = functions[slug] else {
            host.traces.recordFunctionError(slug: slug, message: "Function '\(slug)' not found in site library")
            throw Failure.invalidOperation
        }
        let result: CmsJSON
        switch CmsFunctionRunner.evaluateRawSync(fn, namedInputs: inputs) {
        case .success(let value):
            result = value
        case .failure(let err):
            host.traces.recordFunctionError(slug: slug, message: err.message)
            throw Failure.invalidOperation
        }
        if !parse || fn.resultType != "string" { return .object(["value": result]) }
        guard let text = result.stringValue,
              let value = try? JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) // main-thread-ok: an operation runs off the main actor
        else {
            host.traces.recordFunctionError(slug: slug, message: "Function '\(slug)' returned non-JSON string")
            throw Failure.invalidReply
        }
        return value
    }

    /// Only row-independent projections may be split. Never slice an aggregate,
    /// reconciliation or assertion implicitly. Retain order across sandbox calls.
    public func project(_ slug: String, items: [CmsJSON], input: String, output: String,
                        constants: Row = [:], batchSize: Int = 16) async throws -> [CmsJSON] {
        guard batchSize > 0, batchSize <= 256, let fn = functions[slug],
              Set(fn.inputs.map(\.name)) == Set(constants.keys).union([input]), constants[input] == nil else {
            throw Failure.invalidInput
        }
        var rows = [CmsJSON]()
        for start in stride(from: 0, to: items.count, by: batchSize) {
            try Task.checkCancellation()
            var fields = constants
            fields[input] = .array(Array(items[start..<min(start + batchSize, items.count)]))
            let projected = try evaluate(slug, inputs: fields)
            guard case .array(let batch) = V.lookup(projected, output) else { throw Failure.invalidReply }
            rows.append(contentsOf: batch)
        }
        return rows
    }

    /// Compatibility entry point for an inline plan emitted by a site function.
    public func run(_ operation: CmsJSON, inputs: Row, session: Row, writing: Bool) async throws -> CmsJSON {
        let plan = try CmsOperationPlan(operation, functions: functions, inline: true)
        try Self.validateCalls(plan, operations, stack: [])
        return try await execute(plan, inputs: inputs, session: session, writing: writing).data
    }

    public func run(_ slug: String, inputs: Row, writing: Bool, bypassCache: Bool = false) async throws -> CmsJSON {
        guard let plan = operations[slug] else { throw Failure.invalidOperation }
        return try await execute(plan, inputs: inputs, writing: writing, bypass: bypassCache).data
    }

    /// A newer library has taken this one's place. A form opened before then goes on saving through this one until it
    /// is closed, and what it changes the newer one asks for again too.
    public func replaced(by newer: CmsApiOperationRunner) async {
        await state.precede(newer.state)
    }

    /// Revoke the library, including copies retained by a dismissed page.
    /// Closing never issues a remote write or replays a checkpoint.
    public func close() async {
        await state.close()
        host.resources.invalidateChoices()
    }

    package func checkBinding(_ slug: String, mutation: String) throws {
        if let receipt = privateReceipts[slug] {
            try V.check(receipt.mutation == mutation)
            return
        }
        guard !privateReceipts.values.contains(where: { $0.mutation == mutation }),
              let definition = sessions[slug], definition.review == nil, definition.mutation == nil || definition.mutation == mutation,
              !sessions.values.contains(where: { $0.mutation == mutation && $0.slug != slug }) else {
            throw Failure.invalidOperation
        }
    }

    /// What a plan knows of the person and the moment: `nowIso` in UTC, `nowLocal`, the same on the phone's own clock, and
    /// `timeZone`, the zone that clock is in by its name (`Europe/London`). And of the app it runs in, `appVersion` and `appBuild`,
    /// for a server that keeps which one somebody has. The site's own session may say any of the last three itself.
    package func context() -> Row {
        var session = host.session
        let now = host.clock(), formatter = ISO8601DateFormatter()
        session["nowIso"] = .string(formatter.string(from: now))
        formatter.timeZone = host.zone()
        session["nowLocal"] = .string(formatter.string(from: now))
        if session["timeZone"] == nil { session["timeZone"] = .string(host.zone().identifier) }
        for (name, key) in [("appVersion", "CFBundleShortVersionString"), ("appBuild", "CFBundleVersion")] where session[name] == nil {
            session[name] = (Bundle.main.object(forInfoDictionaryKey: key) as? String).map(CmsJSON.string)
        }
        return session
    }

    package typealias Verify = (CmsOperationResult) throws -> Void

    package func execute(_ plan: CmsOperationPlan, inputs: Row, session: Row = [:], writing: Bool, bypass: Bool = false,
                 owner: UUID = UUID(), verify: Verify? = nil) async throws -> CmsOperationResult {
        host.traces.clear(plan.slug)
        try Task.checkCancellation()
        try await state.checkOpen()
        guard plan.writing == writing && plan.origins.contains(host.origin) else {
            host.traces.record(.init(
                operationSlug: plan.slug,
                stepId: "precheck",
                stepKind: "plan",
                target: plan.slug,
                failureCode: "invalidOperation",
                safeDetail: "Operation mode or origin mismatch (writing=\(writing), origin=\(host.origin))"
            ))
            throw Failure.invalidOperation
        }
        let bound: (values: Row, local: Row)
        do {
            bound = try plan.bind(inputs)
        } catch {
            host.traces.record(.init(
                operationSlug: plan.slug,
                stepId: "inputs",
                stepKind: "bind",
                target: plan.slug,
                failureCode: String(describing: error),
                safeDetail: "Input binding failed for '\(plan.slug)' (supplied keys: \(inputs.keys.sorted().joined(separator: ", ")))"
            ))
            throw error
        }
        let base: Row = ["input": .object(bound.values), "session": .object(context().merging(session) { _, v in v })]
        var prefix = Row()
        if let cache = plan.cache, let scope = cache.string("scope"), let key = cache["key"] {
            for step in plan.steps.prefix(plan.prefix) {
                let ctx = withSteps(base, prefix)
                prefix[step.string("id")!] = try V.applies(step.object("when"), ctx) ? call(step, ctx) : Self.skipped
            }
            let tag = try CmsOperationKey(scope, V.resolve(key, withSteps(base, prefix)))
            let precomputed = prefix
            let result = try await state.read(tag, zone: host.zone().identifier, bypass: bypass, now: host.clock(), ttl: cache.double("ttlSeconds") ?? 300) {
                try await perform(plan, base, local: bound.local, initial: precomputed, offset: plan.prefix,
                                  owner: owner, draft: inputs, verify: nil, reading: writing ? .own : bypass ? .fresh : .shared)
            }
            try Task.checkCancellation()
            return result
        }
        var offset = 0
        if writing {
            let range = try CmsWriteScope(plan, scope: base)
            if let point = try await state.begin(range, owner: owner, plan: plan, draft: inputs) {
                prefix = point.steps
                offset = point.index
            }
        }
        return try await perform(plan, base, local: bound.local, initial: prefix, offset: offset,
                                 owner: owner, draft: inputs, verify: verify, reading: writing ? .own : bypass ? .fresh : .shared)
    }

    package static let skipped = CmsJSON.object(["skipped": .bool(true)])
    package func withSteps(_ scope: Row, _ results: Row) -> Row {
        var values = scope
        values["steps"] = .object(results)
        return values
    }

    /// A function step's answer. One that says why not ends the plan, in those words (`stops`).
    package func call(_ step: Row, _ scope: Row) throws -> CmsJSON {
        let answer = try evaluate(step, scope)
        if let words = step.string("stops").flatMap({ answer.objectValue?.string($0) }), !words.isEmpty { throw Refusal(words) }
        return answer
    }

    private func evaluate(_ step: Row, _ scope: Row) throws -> CmsJSON {
        guard let slug = step.string("functionSlug"), let fields = step.object("inputs") else { throw Failure.invalidOperation }
        let arguments = try fields.mapValues { try V.resolve($0, scope) }
        if let projection = projections[slug] {
            try V.check(step.bool("parseJsonResult") != false)
            return try projection.run(arguments, device: host.zone()) { try function(slug, $0, parse: true) }
        }
        return try function(slug, arguments, parse: step.bool("parseJsonResult") != false)
    }
}
