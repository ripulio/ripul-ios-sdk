import Foundation

/// Loads an independent, headless site while the visual site and controls
/// open. A host transport can await value() for its first data request. All
/// waiters see the same fully constructed revision or the same failure.
@MainActor
public final class CmsLaunchResource<Value> {
    private let session: CmsLaunchSession
    private let site: CmsPublicSite
    private let build: (Data) async throws -> Value
    private let dispose: (Value) -> Void
    private var pending = [UUID: CheckedContinuation<Value, Error>]()
    private var definition: Data?
    private var result: Result<Value, Error>?
    private var task: Task<Void, Never>?
    private var stopped = false
    public var onChange: ((Value) -> Void)?
    public var onFailure: ((Error) -> Void)?

    public init(session: CmsLaunchSession, site: CmsPublicSite, build: @escaping (Data) async throws -> Value,
                dispose: @escaping (Value) -> Void) {
        self.session = session
        self.site = site
        self.build = build
        self.dispose = dispose
        session.observe { [weak self] active in
            if active { self?.refresh() } else { self?.close() }
        }
        refresh()
    }

    public func value() async throws -> Value {
        try Task.checkCancellation()
        guard session.isActive, !stopped else { throw CancellationError() }
        if let result { return try result.get() }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { pending[id] = $0 }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.pending.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    private func finish(_ outcome: Result<Value, Error>) {
        let waiting = pending
        pending.removeAll()
        result = outcome
        for waiter in waiting.values { waiter.resume(with: outcome) }
    }

    public func refresh() {
        guard !stopped, session.isActive, task == nil else { return }
        if case .failure = result {
            // Clear a stale offline/startup failure so callers awaiting value()
            // during reconnect wait for the live refresh instead of failing immediately.
            result = nil
        }
        task = Task { [weak self, session, site, build, dispose] in
            defer { self?.task = nil }
            var deferredError: Error?
            do {
                for try await data in session.sites.updates(for: site) {
                    guard session.isActive, !Task.isCancelled, self != nil else { return }
                    if self?.definition == data { continue }
                    let value: Value
                    do {
                        value = try await build(data)
                    } catch {
                        // A stale cached definition may fail validation while a
                        // fresh network revision is still in flight; keep waiting
                        // for the next update from the stream before failing.
                        if case CmsSiteCache.Failure.denied = error { throw error }
                        deferredError = error
                        continue
                    }
                    guard let self, !self.stopped, session.isActive, !Task.isCancelled else {
                        dispose(value)
                        return
                    }
                    let prior = try? self.result?.get()
                    deferredError = nil
                    self.definition = data
                    self.finish(.success(value))
                    self.onChange?(value)
                    if let prior { dispose(prior) }
                }
                if let error = deferredError {
                    throw error
                }
            } catch {
                guard let self, session.isActive, !Task.isCancelled else { return }
                if let prior = try? self.result?.get() {
                    // A transport outage keeps the usable revision. Definitive
                    // denial retires it immediately, even after a local hit.
                    guard case CmsSiteCache.Failure.denied = error else { return }
                    dispose(prior)
                }
                self.definition = nil
                self.finish(.failure(error))
                self.onFailure?(error)
            }
        }
    }

    public func close() {
        guard !stopped else { return }
        stopped = true
        task?.cancel()
        if let value = try? result?.get() { dispose(value) }
        finish(.failure(CancellationError()))
        definition = nil
        onChange = nil
        onFailure = nil
    }

    deinit {
        task?.cancel()
        for waiter in pending.values { waiter.resume(throwing: CancellationError()) }
        if let value = try? result?.get() { dispose(value) }
    }
}
