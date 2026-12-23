import Foundation
import RipulCmsCore
import Combine

/// A dedicated, short-lived channel to the host's authenticated transport.
/// Only field descriptors and a change notification reach the renderer.
/// No operation step, query cache, ordinary form draft or script sees a receipt.
package final class CmsPrivateRecord: ObservableObject, @unchecked Sendable {
    package typealias Row = CmsApiRow
    package typealias Receipt = CmsPrivateReceipt.Receipt
    package let objectWillChange = ObservableObjectPublisher()
    package let fields: [CmsPrivateReceipt.Field]
    private let spec: CmsPrivateReceipt
    private let resources: CmsSessionResources
    private let state: CmsOperationState
    private let send: CmsApiOperationRunner.Send
    private let path: String
    private let lock = NSLock()
    private var subscription: AnyCancellable?
    private var bound: Row
    private var receipt: Receipt?
    private var draft: Row = [:]
    private var closed = false
    private var saving = false
    private var pending: Task<Row, Error>?

    private init(_ spec: CmsPrivateReceipt, runner: CmsApiOperationRunner, row: Row) throws {
        let keys = try spec.identity.filter(\.bound).reduce(into: Row()) { ids, part in
            ids[part.field] = try CmsPrivateReceipt.key(row[part.field])
        }
        self.spec = spec
        fields = spec.fields
        bound = keys
        path = try CmsOperationHTTP.expand(spec.path, keys)
        state = runner.state
        resources = runner.host.resources
        send = runner.host.send
        subscription = resources.changes.sink { [weak self] in
            if self?.resources.isClosed == true { self?.dismiss() }
        }
    }

    package static func open(_ slug: String, mutation: String, row: Row, runner: CmsApiOperationRunner) async throws -> CmsPrivateRecord {
        guard let spec = runner.privateReceipts[slug], spec.origin == runner.host.origin, spec.mutation == mutation
        else { throw CmsApiFailure.invalidOperation }
        let editor = try CmsPrivateRecord(spec, runner: runner, row: row)
        try await runner.state.register(editor)
        do {
            let initial = try await editor.read()
            try editor.lock.withLock {
                try editor.checkOpen()
                editor.receipt = initial
                editor.draft = initial.values
            }
            return editor
        } catch {
            editor.dismiss()
            throw (error as? CmsApiFailure) ?? CmsApiFailure.invalidReply
        }
    }

    package var isClosed: Bool { lock.withLock { closed || resources.isClosed } }
    package var isChanged: Bool { lock.withLock { !closed && draft != receipt?.values } }

    package func value(_ field: String) -> CmsJSON? {
        lock.withLock { closed || resources.isClosed ? nil : draft[field] }
    }

    @MainActor package func change(_ field: String, to value: CmsJSON) {
        guard fields.contains(where: { $0.id == field }) else { return }
        if case .string(let text) = value, text.utf8.count > 256 { return }
        let changed = lock.withLock {
            guard !closed, !resources.isClosed, !saving, draft[field] != value else { return false }
            draft[field] = value
            return true
        }
        if changed { objectWillChange.send() }
    }

    package func dismiss() {
        let (notify, task): (Bool, Task<Row, Error>?) = lock.withLock {
            guard !closed else { return (false, nil) }
            closed = true
            let task = pending
            pending = nil
            draft.removeAll()
            bound.removeAll()
            receipt = nil
            return (true, task)
        }
        task?.cancel()
        if notify { Task { @MainActor [weak self] in self?.objectWillChange.send() } }
    }

    // Call only inside the lock. Session teardown is synchronous even if
    // the host ignores cancellation and delivers a response after dismissal.
    private func checkOpen() throws {
        guard !closed, !resources.isClosed, !Task.isCancelled else { throw CmsApiFailure.closed }
    }

    private func request(body: Row? = nil) async throws -> Row {
        try await state.checkOpen()
        let task: Task<Row, Error> = try lock.withLock {
            try checkOpen()
            let request = CmsApiOperationRunner.Request(method: body == nil ? "GET" : spec.method,
                                                        path: path, query: [:], body: body)
            let task = Task { [send, resources] in
                guard !resources.isClosed, !Task.isCancelled else { throw CmsApiFailure.closed }
                return try await send(request)
            }
            pending = task
            return task
        }
        defer { lock.withLock { pending = nil } }
        do {
            let raw = try await withTaskCancellationHandler(operation: { try await task.value },
                                                            onCancel: { task.cancel() })
            try lock.withLock { try checkOpen() }
            return raw
        } catch {
            if isClosed { throw CmsApiFailure.closed }
            if body != nil && CmsApiOperationRunner.refused(error) { throw CmsApiFailure.refused }
            throw body == nil ? CmsApiFailure.invalidReply : CmsApiFailure.uncertain
        }
    }

    private func read() async throws -> Receipt {
        let reply = try await request()
        return try lock.withLock {
            try checkOpen()
            return try spec.record(reply, bound: bound)
        }
    }

    package func save() async throws {
        try lock.withLock {
            try checkOpen()
            guard !saving else { throw CmsApiFailure.busy }
            saving = true
        }
        defer { lock.withLock { saving = false } }
        try await state.claimPrivateWrite(path)
        var dispatched = false
        do {
            let fresh = try await read()
            let changes = try lock.withLock {
                try checkOpen()
                guard receipt == fresh else { throw CmsApiFailure.staleRevision }
                return try spec.changes(draft, from: fresh)
            }
            dispatched = true
            let reply = try await request(body: changes.body)
            if CmsOperationValues.lookup(.object(reply), spec.success) == .bool(false) { throw CmsApiFailure.refused }
            try lock.withLock {
                try checkOpen()
                let acknowledged = try spec.record(reply, bound: bound)
                guard acknowledged.identity == fresh.identity else { throw CmsApiFailure.unconfirmed }
            }
            guard try await read() == changes.expected else { throw CmsApiFailure.unconfirmed }
            dismiss()
            await state.finishPrivateWrite(path, invalidateReads: true)
            resources.invalidateChoices()
        } catch {
            var failure = error as? CmsApiFailure ?? .invalidReply
            if dispatched && failure != .refused {
                if failure != .closed && failure != .uncertain { failure = .unconfirmed }
                dismiss()
                resources.invalidateChoices()
            } else if failure == .staleRevision || failure == .closed || failure == .invalidReply {
                dismiss()
            }
            await state.finishPrivateWrite(path, invalidateReads: dispatched)
            throw failure
        }
    }
}
