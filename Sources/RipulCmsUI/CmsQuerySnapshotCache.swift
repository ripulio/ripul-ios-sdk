import Foundation
import Combine

/// Declared by the embedding app for a public read model, independent of the
/// downloaded operation catalogue. No free text, arbitrary JSON, blobs, or
/// inferred opt-in. A site cannot opt itself in with a boolean.
public struct CmsPublicProjection: Sendable, Equatable {
    public enum Field: Sendable, Equatable {
        case flag
        case choice(Set<String>)
        case count(maximum: Int)

        func accepts(_ value: CmsJSON) -> Bool {
            switch (self, value) {
            case (.flag, .bool): return true
            case let (.choice(values), .string(s)):
                return values.count <= 64 && values.contains(s) && (1...48).contains(s.utf8.count)
                    && s.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
            case let (.count(maximum), .number(n)):
                return maximum >= 0 && maximum <= 9999 && n >= 0 && n <= Double(maximum) && Int(exactly:n) != nil
            default: return false
            }
        }
    }

    let cmsId: String
    let querySlug: String
    let fields: [String: Field]

    public init(cmsId: String, querySlug: String, fields: [String: Field]) {
        self.cmsId = cmsId
        self.querySlug = querySlug
        self.fields = fields
    }

    typealias Row = [String: CmsJSON]
    func project(_ rows: [Row]) -> [Row]? {
        guard !fields.isEmpty, fields.count <= 24, !rows.isEmpty, rows.count <= 50 else { return nil }
        var output = [Row]()
        for row in rows {
            var allowed = Row()
            for (name, field) in fields {
                guard CmsPublicField.permits(name), let value = row[name], field.accepts(value) else { return nil }
                allowed[name] = value
            }
            output.append(allowed)
        }
        return output
    }
}

/// One active identity per store. The scope is an opaque, durable identifier
/// supplied by the host. Only digests reach filenames. No raw parameter text
/// or query metadata is written. Startup also cleans abandoned prior scopes.
public actor CmsQuerySnapshotCache {
    public static let shared = CmsQuerySnapshotCache()
    private let writes: CmsCacheWrites
    let sourceImages: CmsSessionImages
    private weak var owner: CmsLaunchSession?
    private var current: UUID?
    private var partition = ""

    public init(directory: URL? = nil) {
        sourceImages = CmsSessionImages(directory: directory)
        writes = CmsCacheWrites(.init(folder: "RipulCmsQueries", quota: 32 * 1024 * 1024,
                                      limit: 1024 * 1024, maxCount: 512, root: directory))
    }

    func activate(_ session: CmsLaunchSession, origin: String, scope: String) throws -> CmsLaunchSession? {
        try Task.checkCancellation()
        let previous = owner
        let wasRevoked = previous?.isActive == false
        previous?.revoke()
        owner = session
        let prefix = CmsCacheKey.digest(["public-v1",origin,scope]) + "-"
        current = nil
        try clearStores(keeping: wasRevoked ? nil : prefix)
        partition = prefix
        current = session.id
        return previous
    }

    private func key(_ policy: CmsPublicProjection, params: [String: CmsJSON]) throws -> String {
        let encoder = JSONEncoder() // main-thread-ok: this actor's own work
        encoder.outputFormatting = .sortedKeys
        let hash = CmsCacheKey.digest([try encoder.encode(params).base64EncodedString()])
        return partition + CmsCacheKey.digest([policy.cmsId,policy.querySlug,hash])
    }

    private func permits(_ id: UUID, _ policy: CmsPublicProjection) -> Bool {
        current == id && owner?.policy(policy.cmsId, policy.querySlug) == policy
    }

    func load(_ id: UUID, policy: CmsPublicProjection, params: [String: CmsJSON]) -> CmsQueryResult? {
        guard permits(id, policy), let key = try? key(policy, params: params),
              let bytes = writes.read(key, maxAge: 24 * 3600),
              let rows = try? JSONDecoder().decode([CmsPublicProjection.Row].self, from: bytes), // main-thread-ok: this actor's own work
              let safe = policy.project(rows) else { return nil }
        return CmsQueryResult(rows: safe, schema: [])
    }

    func save(_ id: UUID, policy: CmsPublicProjection, params: [String: CmsJSON], result: CmsQueryResult) {
        guard permits(id, policy), let key = try? key(policy, params: params) else { return }
        guard let safe = policy.project(result.rows), let bytes = try? JSONEncoder().encode(safe) else { // main-thread-ok: this actor's own work
            writes.remove(key)
            return
        }
        writes.schedule(bytes, key: key) { [weak self] in await self?.flush() }
    }

    private struct PersistedEntry: Codable {
        let rows: [[String: CmsJSON]]
        let schema: [CmsQueryResultColumn]
        let cachedAt: TimeInterval
    }

    private func persistedPrefix(cmsId: String, querySlug: String) -> String {
        partition + "q-" + CmsCacheKey.digest([cmsId, querySlug]) + "-"
    }

    private func persistedKey(cmsId: String, querySlug: String, hash: String) -> String {
        persistedPrefix(cmsId: cmsId, querySlug: querySlug) + CmsCacheKey.digest([hash])
    }

    private func isActiveSession(_ id: UUID) -> Bool {
        current == id && owner?.isActive == true && !partition.isEmpty
    }

    /// Reads an opt-in (`cache.persist == "device"`) query snapshot scoped to the
    /// active authenticated session. Stored with `.completeFileProtection` inside
    /// `Caches/RipulCmsQueries` (excluded from backups) and wiped on sign-out,
    /// account switch, pull-to-refresh, or mutation invalidation.
    /// When `allowExpired` is true (offline fallback), returns even aged snapshots
    /// so offline screens keep showing saved data instead of failing.
    func loadPersisted(_ id: UUID, cmsId: String, querySlug: String, hash: String, maxAge: TimeInterval, allowExpired: Bool = false) -> CmsQueryResult? {
        guard isActiveSession(id), !cmsId.isEmpty, !querySlug.isEmpty else { return nil }
        let clampedAge = allowExpired ? 365 * 86_400 : max(60, min(30 * 86_400, maxAge))
        let key = persistedKey(cmsId: cmsId, querySlug: querySlug, hash: hash)
        guard let bytes = writes.read(key, maxAge: clampedAge),
              let entry = try? JSONDecoder().decode(PersistedEntry.self, from: bytes), // main-thread-ok: this actor's own work
              allowExpired || (Date().timeIntervalSince1970 - entry.cachedAt <= clampedAge) else {
            return nil
        }
        return CmsQueryResult(rows: entry.rows, schema: entry.schema)
    }

    func savePersisted(_ id: UUID, cmsId: String, querySlug: String, hash: String, result: CmsQueryResult) {
        guard isActiveSession(id), !cmsId.isEmpty, !querySlug.isEmpty else { return }
        let key = persistedKey(cmsId: cmsId, querySlug: querySlug, hash: hash)
        let entry = PersistedEntry(rows: result.rows, schema: result.schema, cachedAt: Date().timeIntervalSince1970)
        guard let bytes = try? JSONEncoder().encode(entry) else { // main-thread-ok: this actor's own work
            writes.remove(key)
            return
        }
        writes.schedule(bytes, key: key) { [weak self] in await self?.flush() }
    }

    func clearPersisted(_ id: UUID, cmsId: String, querySlug: String) {
        guard current == id, !partition.isEmpty, !cmsId.isEmpty, !querySlug.isEmpty else { return }
        writes.removePrefix(persistedPrefix(cmsId: cmsId, querySlug: querySlug))
    }

    func clearAllPersisted(_ id: UUID) {
        guard current == id, !partition.isEmpty else { return }
        writes.removePrefix(partition + "q-")
    }

    func flush() {
        writes.drain()
        sourceImages.writes.drain()
    }

    func activeImageScope(_ id: UUID) -> String? {
        current == id && owner?.isActive == true ? partition : nil
    }

    private func clearStores(keeping prefix: String? = nil) throws {
        let queries = Result { try writes.purge(keeping: prefix) }
        try sourceImages.clear(keeping: prefix)
        try queries.get()
    }

    func purge(_ id: UUID) throws {
        guard id == current else { return }
        try clearStores()
        owner = nil
        current = nil
        partition = ""
    }
}

/// A scope is shared by the pages of a single authenticated session. Revoking
/// it makes a late answer unusable immediately, even while files are removed.
public final class CmsLaunchSession: @unchecked Sendable {
    package let id = UUID()
    public let scopeDigest: String
    public let sites: CmsSiteCache
    let snapshots: CmsQuerySnapshotCache
    let policies: [CmsPublicProjection]
    let seedURL: URL?
    private let lock = NSLock()
    private var active = true
    let didBind = PassthroughSubject<Void, Never>()
    let pagesAsked = PassthroughSubject<Void, Never>()
    private var retiring: CmsSessionResources?
    private var access: (resources: CmsSessionResources, readOnlyReason: String?)?
    private let started = ProcessInfo.processInfo.systemUptime
    private var waiting = [UUID: CheckedContinuation<Void, Never>]()

    /// A deferred host can install its authenticated transport once it is ready.
    /// Until then the public shell remains usable and writes wait for it (`opened`).
    /// The one before is closed, unless the host keeps it for a form still open on it (`keepingPrevious`) and closes
    /// it itself.
    public func bind(resources: CmsSessionResources, readOnlyReason: String?, keepingPrevious: Bool = false) {
        let retire = lock.withLock { () -> CmsSessionResources? in
            guard active else { return resources }
            let previous = access?.resources
            access = (resources, readOnlyReason)
            return keepingPrevious || previous === resources ? nil : previous
        }
        didBind.send(())
        letGo()
        retire?.close()
    }

    /// The host works rows out with something newer now, such as a library published since the app was last open. The
    /// pages ask for theirs again where they are: what they show stays until the new rows are in, and a form being
    /// filled in is left alone.
    public func refreshPages() { pagesAsked.send(()) }

    /// The host hasn't installed its transport yet: the pages show what was kept.
    var isOpening: Bool { lock.withLock { active && access == nil } }

    /// Waits for that transport, for a change asked for as the app opens: a button pressed at once, or a widget's
    /// tap. `limit` counts from the start of the session. One that takes longer isn't about to open.
    func opened(within limit: TimeInterval = 20) async {
        let left = limit - (ProcessInfo.processInfo.systemUptime - started), id = UUID()
        guard left > 0 else { return }
        var timer: Task<Void, Never>?
        await withCheckedContinuation { continuation in
            let opening = lock.withLock { () -> Bool in
                guard active, access == nil else { return false }
                waiting[id] = continuation
                return true
            }
            guard opening else { return continuation.resume() }
            timer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000))
                self?.letGo(id)
            }
        }
        timer?.cancel()
    }

    /// Everyone who waits, or the one.
    private func letGo(_ id: UUID? = nil) {
        let done = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            guard let id else {
                defer { waiting = [:] }
                return Array(waiting.values)
            }
            return waiting.removeValue(forKey: id).map { [$0] } ?? []
        }
        for one in done { one.resume() }
    }

    var resources: CmsSessionResources? { lock.withLock { active ? access?.resources : nil } }
    func reason(fallback: String?) -> String? {
        lock.withLock {
            guard active else { return "Sign in to continue." }
            if let access { return access.readOnlyReason }
            return fallback
        }
    }
    private var observers: [@MainActor (Bool) -> Void] = []

    @MainActor func observe(_ handler: @escaping @MainActor (Bool) -> Void) {
        let connected = lock.withLock {
            if active { observers.append(handler) }
            return active
        }
        if !connected { handler(false) }
    }

    @MainActor public func refreshResources() {
        let callbacks = lock.withLock { active ? observers : [] }
        for callback in callbacks { callback(true) }
    }
    public var isActive: Bool { lock.withLock { active } }

    private init(scopeDigest: String, sites: CmsSiteCache, snapshots: CmsQuerySnapshotCache, projections: [CmsPublicProjection], seedURL: URL?) {
        self.scopeDigest = scopeDigest
        self.sites = sites
        self.snapshots = snapshots
        self.policies = projections
        self.seedURL = seedURL
    }

    public static func start(origin: String, cacheScopeKey: String, projections: [CmsPublicProjection] = [],
                             seedURL: URL? = nil, sites: CmsSiteCache = .shared,
                             snapshots: CmsQuerySnapshotCache = .shared) async throws -> CmsLaunchSession {
        guard !cacheScopeKey.isEmpty, !origin.isEmpty else { throw CmsSiteCache.Failure.invalidDefinition }
        let scopeDigest = CmsCacheKey.digest(["offline-v1", origin, cacheScopeKey])
        let session = CmsLaunchSession(scopeDigest: scopeDigest, sites: sites, snapshots: snapshots, projections: projections, seedURL: seedURL)
        let previous = try await snapshots.activate(session, origin: origin, scope: cacheScopeKey)
        await previous?.waitForResourceCleanup()
        guard session.isActive else { throw CancellationError() }
        return session
    }

    func policy(_ cmsId: String, _ slug: String) -> CmsPublicProjection? {
        guard isActive else { return nil }
        return policies.first { $0.cmsId == cmsId && $0.querySlug == slug }
    }

    public func revoke() {
        let (resources, callbacks) = lock.withLock {
            active = false
            if let access { retiring = access.resources }
            access = nil
            defer { observers.removeAll() }
            return (retiring, observers)
        }
        letGo()
        resources?.close()
        Task { @MainActor in for callback in callbacks { callback(false) } }
    }

    private func waitForResourceCleanup() async {
        let resources = lock.withLock { retiring }
        await resources?.closeAndWait()
        lock.withLock { retiring = nil }
    }

    public func close() async throws {
        revoke()
        await waitForResourceCleanup()
        CmsOfflineOutboxStore.clear(scopeKey: scopeDigest)
        try await snapshots.purge(id)
    }
}
