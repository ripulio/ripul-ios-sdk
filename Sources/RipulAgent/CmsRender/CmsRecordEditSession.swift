import Foundation

/// State is owned by the resolved record, never a global session slug.
/// Losing the form or terminating the app cannot issue a compensating write.
actor CmsRecordEditSession {
    typealias V = CmsOperationValues
    typealias Row = CmsApiRow
    typealias Version = CmsEditDefinition.Version
    typealias Receipt = CmsRecordSource.Receipt
    typealias Failure = CmsApiFailure

    let runner: CmsApiOperationRunner
    let spec: CmsEditDefinition
    let key: Row
    let row: Row
    let owner = UUID()
    private var original: Version
    private var current: Version
    private var attempted: Version?
    private var busy = false
    private var closed = false
    private var wrote = false
    private var unresolvedFinal = false
    /// The last command whose answer never came, of a kind that looks at what is there first and so may be sent again.
    private var unanswered: String?
    /// The operation that was sent last, whose words a failure is told in.
    private var sent: String?
    private var pendingReceipt: Receipt?

    private init(runner: CmsApiOperationRunner, spec: CmsEditDefinition, key: Row, row: Row, opened: Version) {
        self.runner = runner
        self.spec = spec
        self.key = key
        self.row = row
        self.original = opened
        self.current = opened
    }

    static func open(_ spec: CmsEditDefinition, row: Row, runner: CmsApiOperationRunner,
                     readOnly: Bool) async throws -> CmsRecordSource.Record {
        let key = try spec.key(for: row)
        let publicRow = row.filter { !spec.local.contains($0.key) }
        var env: Row = ["row": .object(publicRow), "key": .object(key), "session": .object(runner.context())]
        let overrides = spec.binding.object("readInputs") ?? [:]
        guard let opened = try await read(spec, runner, key: key, scope: env, overrides: overrides, fresh: spec.review != nil)
        else { throw Failure.invalidReply }
        guard try V.matches(opened.fields, V.objects(spec.binding["match"]), env) else { throw Failure.staleRevision }
        env["record"] = .object(opened.fields)
        let receipt = try spec.receipt(for: opened.fields, scope: env)
        var fields = try spec.binding.object("formFields")?.mapValues { try V.resolve($0, env) } ?? receipt.fields
        fields.merge(receipt.fields) { _, new in new }
        fields.merge(opened.local) { _, new in new }
        if readOnly {
            // Local text stays on this form, outside all function inputs and
            // public query rows. A missing value keeps the layout placeholder.
            for (alias, value) in spec.binding.object("privateDisplay") ?? [:] {
                guard let rule = value.objectValue, let name = rule.string("field"),
                      let text = opened.local.string(name) else { continue }
                fields[alias] = .string(text.isEmpty ? rule.string("empty") ?? "" : text)
            }
            return .init(fields)
        }
        let controller = CmsRecordEditSession(runner: runner, spec: spec, key: key, row: publicRow, opened: opened)
        var updates = CmsRecordSource.Updates(watching: spec.watch, initial: receipt, privateFields: spec.local,
            change: { try await controller.commit($0, live: true) },
            restore: { try await controller.cancel() },
            save: { try await controller.commit($0, live: false) })
        updates.words = { await controller.words($0) }
        if let review = spec.review {
            updates.review = .init(definition: review,
                undo: { try await controller.end(review.undo) },
                delete: { try await controller.end(review.delete) },
                lastUpdate: { await controller.takePendingReceipt() })
        }
        return .init(fields, updates: updates)
    }

    private static func read(_ spec: CmsEditDefinition, _ runner: CmsApiOperationRunner, key: Row,
                             scope: Row, overrides: Row, fresh: Bool) async throws -> Version? {
        guard let slug = spec.read.string("operationSlug"), let op = runner.operations[slug],
              let args = spec.read.object("inputs") else { throw Failure.invalidOperation }
        let inputs = try args.merging(overrides) { _, new in new }.mapValues { try V.resolve($0, scope) }
        let result = try await runner.execute(op, inputs: inputs, writing: false, bypass: fresh)
        let record: Row
        if let path = spec.read["collectionPath"] {
            guard let data = V.lookup(result.data, try V.path(path)) else { throw Failure.invalidReply }
            let rules = try V.objects(spec.read["match"])
            let matches = try V.objects(data).filter { try V.matches($0, rules, scope) }
            guard let match = matches.first else { return nil }
            guard matches.count == 1 else { throw Failure.invalidReply }
            record = match
        } else {
            // An operation that says there is none says so with nothing in the record's place.
            if let path = spec.read["recordPath"], V.lookup(result.data, try V.path(path)) == .null { return nil }
            record = try extract(spec.read, result)
        }
        do { return try spec.version(record, key: key, result: result, host: runner.host) }
        catch where result.cached && !fresh && !spec.local.isEmpty {
            // Cached projections exclude private receipts. Re-read when the
            // host has no matching private value in its own session.
            return try await read(spec, runner, key: key, scope: scope, overrides: overrides, fresh: true)
        }
    }

    private static func extract(_ binding: Row, _ result: CmsOperationResult) throws -> Row {
        let value = try binding["recordPath"].map { V.lookup(result.data, try V.path($0)) } ?? result.data
        guard let row = value?.objectValue else { throw Failure.invalidReply }
        return row
    }

    private func scope(_ mode: String, target: Version, base: Version) -> Row {
        ["row": .object(row), "key": .object(key), "original": .object(original.fields),
         "current": .object(base.fields), "latest": .object(base.fields), "attempted": .object(attempted?.fields ?? [:]),
         "draft": .object(target.fields), "mode": .string(mode), "session": .object(runner.context())]
    }

    private func normalized(_ fields: Row) throws -> Row {
        guard let fn = spec.normalize else { return fields }
        guard let derived = try runner.evaluate(fn, inputs: ["record": .object(fields)]).objectValue else {
            throw Failure.invalidReply
        }
        return fields.merging(derived) { _, new in new }
    }

    private func same(_ a: Version, _ b: Version) throws -> Bool {
        guard a.local == b.local, a.privateReceipt == b.privateReceipt else { return false }
        return try Self.matches(spec.compare, normalized(a.fields), normalized(b.fields))
    }

    private static func matches(_ checks: [Row], _ a: Row, _ b: Row) -> Bool {
        checks.allSatisfy { rule in
            guard let field = try? V.path(rule["field"]), let left = V.lookup(.object(a), field),
                  let right = V.lookup(.object(b), field) else { return false }
            return V.equal(left, right, rule.string("compareAs"))
        }
    }

    private func begin() throws {
        guard !closed else { throw Failure.closed }
        guard !unresolvedFinal else { throw Failure.blocked }
        guard !busy else { throw Failure.busy }
        busy = true
        sent = nil
    }

    /// What became of a change whose answer was lost. The record says: it got through, or it never arrived, and either way the next
    /// one may go. Anything else there is somebody else's, and the record has to be opened again.
    private func settle() async throws {
        guard let change = attempted else { return }
        let found = try await find()
        // It has been looked for, so nothing else waits for it, whatever was found.
        await runner.state.finish(owner)
        guard let now = found else { throw Failure.conflict }
        if try same(now, change) { wrote = true }
        else if try !isCurrent(now) { throw Failure.conflict }
        current = now
        attempted = nil
    }

    /// Why it failed, for the person: in the words the definition has for the operation that was sent.
    private func words(_ error: Error) -> String {
        guard let failure = error as? Failure else {
            // A host's own error with no words for a person would only name its type.
            return error is LocalizedError || error is URLError ? error.localizedDescription : Failure.invalidReply.localizedDescription
        }
        let said = sent.map { runner.feedback(for: $0, failure: failure) } ?? failure.localizedDescription
        guard said == failure.localizedDescription, failure == .uncertain || failure == .unconfirmed, !unresolvedFinal else { return said }
        // Whatever is pressed next looks first, so there is nothing for the person to go and check.
        return "There was no answer, so this may not have been saved. Try again."
    }

    private func commit(_ draft: Row, live: Bool) async throws -> Receipt {
        try begin()
        defer { busy = false }
        try await runner.state.checkOpen()
        for (name, value) in key where draft[name] != nil && draft[name] != value { throw Failure.invalidInput }
        // What the form was last told. A change that got through without an answer has moved the record on since.
        let known = current, lost = attempted != nil
        try await settle()
        if let rev = spec.revision, let version = draft[rev], version != known.fields[rev], version != current.fields[rev] {
            throw Failure.staleRevision
        }
        var target = current
        for (name, value) in draft where !live || spec.watch.contains(name) {
            if spec.local.contains(name) {
                // An empty optional text editor validates to null. Clearing an
                // existing string must be distinguishable from omitting it.
                target.local[name] = value == .null && current.local.string(name) != nil ? .string("") : value
            }
            else if key[name] == nil && name != spec.revision { target.fields[name] = value }
        }
        let mode = live ? "live" : "save"
        pendingReceipt = nil
        let before = current
        let env = scope(mode, target: target, base: before)
        // One that got through is there with what the service gave it, such as the ids of what was added.
        let changed = live && !lost ? target.fields != before.fields || target.local != before.local : try !same(target, before)
        var there = true
        if let review = spec.review {
            there = try await isThere(for: live ? nil : review.save)
            // Changed since the command that got through: too late for this form.
            if !there && changed { throw Failure.conflict }
        }
        if changed {
            current = try await write(spec.update, base: before, target: target, env: env)
            wrote = true
        }
        var receipt = try spec.receipt(for: current.fields, scope: env, previous: live ? known.fields : nil, draft: draft)
        if !live {
            if let review = spec.review, there {
                if changed { pendingReceipt = receipt }
                receipt.reply = try await finish(review.save)
            }
            original = current
            wrote = false
            closed = true
        }
        return receipt
    }

    private func takePendingReceipt() -> Receipt? {
        defer { pendingReceipt = nil }
        return pendingReceipt
    }

    private func isCurrent(_ version: Version) throws -> Bool {
        guard try same(current, version) else { return false }
        return spec.revision.map { current.fields[$0] == version.fields[$0] } ?? true
    }

    /// Before a last command: the record is still what this form shows. False when it has gone since that same command was sent and
    /// no answer came, so it got through.
    private func isThere(for command: CmsPendingReview.Action?) async throws -> Bool {
        guard let fresh = try await find() else {
            guard let command, unanswered == command.operation else { throw Failure.conflict }
            return false
        }
        guard try isCurrent(fresh) else { throw Failure.conflict }
        return true
    }

    /// An explicit secondary command operates on the last confirmed state.
    /// It never submits a draft or drops into the compensating Cancel path.
    private func end(_ action: CmsPendingReview.Action?) async throws {
        try begin()
        defer { busy = false }
        try await runner.state.checkOpen()
        guard let action else { throw Failure.blocked }
        try await settle()
        if try await isThere(for: action) { try await finish(action) }
        closed = true
    }

    @discardableResult
    private func finish(_ action: CmsPendingReview.Action) async throws -> CmsJSON {
        guard let plan = runner.operations[action.operation] else { throw Failure.invalidOperation }
        let env: Row = ["key": .object(key), "current": .object(current.fields), "session": .object(runner.context())]
        let inputs = try action.inputs.mapValues { try V.resolve($0, env) }
        let identity = key
        sent = action.operation
        do {
            let reply = try await runner.execute(plan, inputs: inputs, writing: true, owner: owner) { result in
                guard let reply = result.data.objectValue, reply["confirmed"] == .bool(true),
                      identity.allSatisfy({ reply[$0.key] == $0.value }) else { throw Failure.unconfirmed }
            }.data
            unanswered = nil
            return reply
        } catch {
            if let failure = error as? Failure, failure == .uncertain || failure == .unconfirmed {
                // One that looks first may be sent again, or another in its place. A fresh Cancel must not unlock any other.
                if plan.fresh { unanswered = action.operation } else { unresolvedFinal = true }
            }
            throw error
        }
    }

    private func write(_ binding: Row, base: Version, target: Version, env: Row) async throws -> Version {
        guard let slug = binding.string("operationSlug"), let op = runner.operations[slug],
              let args = binding.object("inputs") else { throw Failure.invalidOperation }
        var inputs = Row()
        for (name, expr) in args {
            if op.inputs[name]?.bool("private") == true {
                guard let field = try V.reference(expr.objectValue?["ref"]).last,
                      spec.local.contains(field) else { throw Failure.invalidOperation }
                if let value = target.local[field], value != base.local[field] {
                    inputs[name] = try runner.host.encodePrivate?(field, value, base.privateReceipt) ?? value
                } else { inputs[name] = .null }
            } else { inputs[name] = try V.resolve(expr, env) }
        }
        attempted = target
        sent = slug
        let definition = spec, identity = key, host = runner.host
        var confirmed: Version?
        do {
            _ = try await runner.execute(op, inputs: inputs, writing: true, owner: owner) { reply in
                let value = try Self.extract(binding, reply)
                let version = try definition.version(value, key: identity, result: reply, host: host)
                guard version.local == target.local, version.privateReceipt == target.privateReceipt
                else { throw Failure.unconfirmed }
                confirmed = version
            }
            guard let confirmed else { throw Failure.unconfirmed }
            attempted = nil
            return confirmed
        } catch {
            // Part of it may be there after any of these, so the record is read again before anything more is sent.
            if let failure = error as? Failure, failure == .unconfirmed || failure == .uncertain || failure == .checkpoint { throw failure }
            attempted = nil
            throw error
        }
    }

    /// The record as the service has it now. Nil when it isn't there any more.
    private func find() async throws -> Version? {
        let env = scope("restore", target: original, base: current)
        let candidates = try V.objects(spec.read["candidateScopes"])
        var seen = [Row]()
        for override in candidates.isEmpty ? [Row()] : candidates {
            let params = try override.mapValues { try V.resolve($0, env, missing: true) }
            if params.values.contains(.null) || seen.contains(params) { continue }
            seen.append(params)
            if let found = try await Self.read(spec, runner, key: key, scope: env, overrides: override, fresh: true) {
                return found
            }
        }
        return nil
    }

    private func cancel() async throws -> Receipt {
        try begin()
        defer { busy = false }
        try await runner.state.checkOpen()
        if wrote || attempted != nil || unanswered != nil {
            let found = try await find()
            await runner.state.finish(owner) // as in settle()
            guard let latest = found else {
                guard unanswered != nil else { throw Failure.conflict }
                // The last command got through after all, so there is nothing left here to put back.
                closed = true
                return try spec.receipt(for: current.fields, scope: scope("restore", target: current, base: current))
            }
            if try same(latest, original) {
                current = latest
                attempted = nil
            } else {
                let unchanged = try same(latest, current)
                let revisionOK = spec.revision.map { current.fields[$0] == latest.fields[$0] } ?? true
                let matchesAttempt = try attempted.map { try same(latest, $0) } ?? false
                guard (unchanged && (attempted != nil || revisionOK)) || matchesAttempt else { throw Failure.conflict }
                let env = scope("restore", target: original, base: latest)
                current = try await write(spec.restore, base: latest, target: original, env: env)
            }
            guard try same(current, original), Self.matches(spec.invariants, current.fields, original.fields)
            else { throw Failure.restoreMismatch }
            wrote = false
            original = current
        }
        return try spec.receipt(for: current.fields, scope: scope("restore", target: current, base: current))
    }
}

// The engine (`RipulCmsEngine`) knows nothing of a form; these are the two places they meet.
extension CmsApiOperationRunner {
    public func resolve(editSessionSlug slug: String, mutation: String, row: Row,
                        readOnly: Bool = false) async throws -> CmsRecordSource.Record {
        try checkBinding(slug, mutation: mutation)
        guard let spec = sessions[slug] else { throw Failure.invalidOperation }
        return try await CmsRecordEditSession.open(spec, row: row, runner: self, readOnly: readOnly)
    }
}

extension CmsEditDefinition {
    func receipt(for fields: Row, scope: Row, previous: Row? = nil, draft: Row = [:]) throws -> CmsRecordSource.Receipt {
        var env = scope
        env["record"] = .object(fields)
        var patch = try (receipt.object("fields") ?? [:]).mapValues { try V.resolve($0, env) }
        if let previous {
            patch = patch.filter { name, value in
                let pending = draft[name] != nil && draft[name] != previous[name]
                return watch.contains(name) || name == revision || (!pending && value != previous[name])
            }
        }
        // A server can supply the total without a breakdown. As in the
        // reference executor, only finite JSON numbers override form values.
        let numbers = try (receipt.object("numbers") ?? [:]).compactMapValues { expr -> Double? in
            guard case .number(let n) = try V.resolve(expr, env, missing: true), n.isFinite else { return nil }
            return n
        }
        return .init(fields: patch, numbers: numbers)
    }
}
