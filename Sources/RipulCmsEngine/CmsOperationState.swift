import Foundation
import RipulCmsCore
import CryptoKit

/// A page reload must not drop an unresolved write or start a second
/// identical read. Only reuse state for the same host, site and definitions.
package final class CmsOperationLibraries {
    package init() {}

    private struct Definition: Equatable {
        package let plans: [CmsJSON]
        package let sessions: [CmsJSON]
        package let functions: [CmsFunctionDef]
    }

    @MainActor private var sites = [String: (Definition, CmsOperationState)]()

    @MainActor package func state(for site: String, plans: [CmsJSON], sessions: [CmsJSON],
                          functions: [CmsFunctionDef]) -> CmsOperationState {
        let definition = Definition(plans: plans, sessions: sessions, functions: functions)
        if let (prior, state) = sites[site], definition == prior { return state }
        let state = CmsOperationState()
        sites[site] = (definition, state)
        return state
    }
}

/// All mutable state belongs to one signed-in client. Cache only public
/// projections. A fresh read returns raw receipts to its local caller once.
package struct CmsOperationResult {
    package let data: CmsJSON
    package var raw: [String: CmsApiRow] = [:]
    package var cached = false

    package init(data: CmsJSON, raw: [String: CmsApiRow] = [:], cached: Bool = false) {
        self.data = data
        self.raw = raw
        self.cached = cached
    }
}

package struct CmsOperationKey: Hashable {
    package let scope: String
    package let key: String

    package init(_ scope: String, _ value: CmsJSON) throws {
        let key = try CmsOperationValues.scalar(value)
        guard !key.isEmpty else { throw CmsApiFailure.invalidOperation }
        self.scope = scope
        self.key = key
    }
}

/// A checkpoint holds only the sanitized step outputs and a one-way draft
/// fingerprint. Persistence, if ever needed, belongs behind this state boundary.
package struct CmsOperationCheckpoint {
    package let index: Int
    package let steps: CmsApiRow
    package let fingerprint: SHA256.Digest

    package static func fingerprint(_ supplied: CmsApiRow) throws -> SHA256.Digest {
        let encoder = JSONEncoder() // main-thread-ok: an operation runs off the main actor
        encoder.outputFormatting = .sortedKeys
        return SHA256.hash(data: try encoder.encode(supplied))
    }
}

package struct CmsWriteScope {
    package let partition: CmsOperationKey
    package let exact: String?
    package let range: Range<Date>?

    package init(_ plan: CmsOperationPlan, scope: CmsApiRow) throws {
        typealias V = CmsOperationValues
        guard let lock = plan.lock, let name = lock.string("scope"), let key = lock["partition"] else {
            partition = try CmsOperationKey("operation", .string(plan.slug))
            exact = nil
            range = nil
            return
        }
        partition = try CmsOperationKey(name, V.resolve(key, scope))
        if let expr = lock["exactKey"] {
            exact = try V.scalar(V.resolve(expr, scope))
            range = nil
        } else {
            guard let span = lock.object("range"), let a = span["start"], let b = span["end"],
                  let from = V.instant(try V.resolve(a, scope)), let to = V.instant(try V.resolve(b, scope)), from < to
            else { throw CmsApiFailure.invalidInput }
            range = from..<to
            exact = nil
        }
    }

    package func overlaps(_ other: Self) -> Bool {
        guard partition == other.partition else { return false }
        if let range, let right = other.range { return range.overlaps(right) }
        if let exact, let right = other.exact { return exact == right }
        return true
    }
}

package actor CmsOperationState {
    /// How a plan's reads may use what others were told: a save's are its own; one that skips the cache asks again, for the others to share.
    package enum Reading { case own, fresh, shared }

    /// For how many seconds a read alike shares what one was just told (the library's `shareReads`).
    private let sharing: Double

    package init(sharing: Double = 0) { self.sharing = sharing }

    private final class Flight {
        let zone: String
        let task: Task<CmsOperationResult, Error>
        /// The newer read of the same thing that took this one's place.
        var next: Flight?

        init(_ zone: String, _ task: Task<CmsOperationResult, Error>) { (self.zone, self.task) = (zone, task) }
    }
    /// An answer holds until its time, in the zone it was written in: after a flight it is asked for again.
    private var cache = [CmsOperationKey: (expires: Date, zone: String, output: CmsJSON)]()
    private var flights = [CmsOperationKey: Flight]()
    /// Only identical reads on this authenticated host can join: at once, and for a moment
    /// after it where the library says so. Each caller projects the transient reply
    /// independently. Writes, verification and bypass reads always use their own request.
    private struct ReadKey: Hashable {
        package let path: String
        package let query: [String: String]
    }
    private struct Read {
        package let id = UUID()
        package let task: Task<CmsApiRow, Error>
    }
    private var reads = [ReadKey: Read]()
    /// As an app opens, its pages ask the same few questions one after another. What each was told, or that it was turned
    /// away, in memory only, until a moment has gone by or anything is sent that changes something.
    private var told = [ReadKey: (until: Date, answer: Result<CmsApiRow, Error>)]()

    package func readRequest(_ request: CmsApiOperationRunner.Request, fresh: Bool = false, clock: @escaping () -> Date = Date.init,
                     send: @escaping CmsApiOperationRunner.Send) async throws -> CmsApiRow {
        try checkOpen()
        try Task.checkCancellation()
        return try await join(ReadKey(path: request.path, query: request.query), fresh: fresh, clock) { try await send(request) }
    }

    /// The same, of another site.
    package func readSite(_ ask: CmsSiteAsk, fresh: Bool = false, clock: @escaping () -> Date = Date.init,
                          send: @escaping CmsApiOperationRunner.AskSite) async throws -> CmsApiRow {
        try checkOpen()
        try Task.checkCancellation()
        let encoder = JSONEncoder() // main-thread-ok: on this actor
        encoder.outputFormatting = .sortedKeys
        let said = String(decoding: try encoder.encode(ask.params), as: UTF8.self) // main-thread-ok: as above
        return try await join(ReadKey(path: ask.path, query: ["site": said]), fresh: fresh, clock) { try await send(ask) }
    }

    private func join(_ key: ReadKey, fresh: Bool, _ clock: () -> Date, _ send: @escaping () async throws -> CmsApiRow) async throws -> CmsApiRow {
        if !fresh {
            if let said = told[key], said.until > clock() { return try said.answer.get() }
            if let existing = reads[key] { return try await existing.task.value }
        }
        told[key] = nil
        let read = Read(task: Task { try await send() })
        reads[key] = read
        let answer = await read.task.result
        // Something was sent meanwhile, or a newer read took this one's place: this answer is for whoever asked.
        if reads[key]?.id == read.id {
            reads[key] = nil
            switch answer {
            case .success: remember(key, answer, clock())
            case .failure(let error): if CmsApiOperationRunner.refused(error) { remember(key, answer, clock()) }
            }
        }
        return try answer.get()
    }

    private func remember(_ key: ReadKey, _ answer: Result<CmsApiRow, Error>, _ now: Date) {
        guard sharing > 0, !closed else { return }
        if told.isEmpty {
            // They go by themselves: a reply can be large.
            Task { [weak self, sharing] in
                try? await Task.sleep(for: .seconds(sharing * 2))
                await self?.forgetTold()
            }
        }
        if told.count >= 64, let first = told.min(by: { $0.value.until < $1.value.until }) { told[first.key] = nil }
        told[key] = (now.addingTimeInterval(sharing), answer)
    }

    private func forgetTold() { told.removeAll() }

    /// Something that changes the service is being sent, or was: what was read before it may no longer be so.
    package func forgetReads() {
        reads.removeAll()
        told.removeAll()
    }

    private var locks = [UUID: CmsWriteScope]()
    private var pendingChildren = [String: UUID]()

    package func rememberChild(_ key: String, owner: UUID) {
        if locks[owner] != nil { pendingChildren[key] = owner }
    }

    package func pendingChild(_ key: String) -> UUID? { pendingChildren[key] }

    package func resolveChild(_ key: String, owner: UUID) throws {
        try checkOpen()
        guard pendingChildren[key] == owner else { throw CmsApiFailure.blocked }
        pendingChildren[key] = nil
        finish(owner)
    }
    // Only one draft can resume a given operation. Preserve the scope so
    // another mutation cannot edit it between create and completion.
    private var checkpoints = [String: (scope: CmsWriteScope, point: CmsOperationCheckpoint)]()
    private var resumable = [UUID: String]()
    private var closed = false
    private let editors = NSHashTable<CmsPrivateRecord>.weakObjects()
    private var privateWrites = Set<String>()

    package func register(_ editor: CmsPrivateRecord) throws {
        try checkOpen()
        editors.add(editor)
    }

    package func claimPrivateWrite(_ path: String) throws {
        try checkOpen()
        guard privateWrites.insert(path).inserted else { throw CmsApiFailure.busy }
    }

    package func finishPrivateWrite(_ path: String, invalidateReads: Bool) async {
        if invalidateReads { await forget() }
        privateWrites.remove(path)
    }

    /// What a newer library that has taken this one's place keeps. A form opened before then still saves through this
    /// one, and what it changes there is out of date in both.
    private var newer: CmsOperationState?

    package func precede(_ state: CmsOperationState) { if state !== self { newer = state } }

    private func forget() async {
        await clear(Set(cache.keys).union(flights.keys))
        await newer?.forget()
    }

    package func checkOpen() throws {
        if closed { throw CmsApiFailure.closed }
    }

    package func close() {
        closed = true
        for editor in editors.allObjects { editor.dismiss() }
        editors.removeAllObjects()
        privateWrites.removeAll()
        for read in reads.values { read.task.cancel() }
        forgetReads()
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
        cache.removeAll()
        locks.removeAll()
        pendingChildren.removeAll()
        checkpoints.removeAll()
        resumable.removeAll()
    }

    package func read(_ key: CmsOperationKey, zone: String, bypass: Bool, now: Date, ttl: Double,
              perform: @escaping () async throws -> CmsOperationResult) async throws -> CmsOperationResult {
        try checkOpen()
        if !bypass {
            if let kept = cache[key], kept.expires > now, kept.zone == zone { return .init(data: kept.output, cached: true) }
            if let flight = flights[key], flight.zone == zone { return try await answer(flight) }
        }
        // A bypass supersedes any prior read. A late reply cannot refill the cache.
        let prior = flights[key]
        cache[key] = nil
        let flight = Flight(zone, Task {
            let result = try await perform()
            try Task.checkCancellation()
            return result
        })
        flights[key] = flight
        prior?.next = flight
        prior?.task.cancel()
        defer { if flights[key] === flight { flights[key] = nil } }
        let result = try await answer(flight)
        if flight.next != nil { return result }
        guard flights[key] === flight else { throw CancellationError() }
        if ttl > 0 {
            if cache.count >= 128, let first = cache.min(by: { $0.value.expires < $1.value.expires }) { cache[first.key] = nil }
            cache[key] = (now.addingTimeInterval(ttl), zone, result.data)
        }
        return result
    }

    /// What a read says, or, when a newer one of the same thing took its place, what that one says:
    /// as good an answer and a fresher one, not a failure for whoever asked first. As an app starts,
    /// several of its pages can each insist on a fresh answer to one question.
    private func answer(_ flight: Flight) async throws -> CmsOperationResult {
        var flight = flight
        while true {
            let result = await flight.task.result
            guard let next = flight.next else { return try result.get() }
            try Task.checkCancellation()
            flight = next
        }
    }

    package func invalidate(_ keys: Set<CmsOperationKey>) async {
        await clear(keys)
        await newer?.invalidate(keys)
    }

    private func clear(_ keys: Set<CmsOperationKey>) async {
        forgetReads()
        var pending = [Task<CmsOperationResult, Error>]()
        for key in keys {
            cache[key] = nil
            if let flight = flights.removeValue(forKey: key) {
                flight.task.cancel()
                pending.append(flight.task)
            }
        }
        for task in pending { _ = await task.result }
    }

    package func begin(_ key: CmsWriteScope, owner: UUID, plan: CmsOperationPlan, draft: CmsApiRow) throws -> CmsOperationCheckpoint? {
        try checkOpen()
        let slug = plan.slug
        guard locks[owner] == nil, !locks.values.contains(where: key.overlaps),
              !resumable.values.contains(slug),
              !checkpoints.contains(where: { $0.key != slug && key.overlaps($0.value.scope) })
        else { throw CmsApiFailure.blocked }
        let point = checkpoints[slug]?.point
        if let point {
            guard try CmsOperationCheckpoint.fingerprint(draft) == point.fingerprint else { throw CmsApiFailure.blocked }
            checkpoints[slug] = nil
        }
        if plan.steps.contains(where: { $0.string("onRefused") == "checkpoint" }) { resumable[owner] = slug }
        reads.removeAll()
        locks[owner] = key
        return point
    }

    package func checkpoint(_ owner: UUID, _ point: CmsOperationCheckpoint) {
        guard !closed, let slug = resumable[owner], let key = locks[owner] else { return }
        checkpoints[slug] = (key, point)
    }

    package func finish(_ owner: UUID, keepLock: Bool = false) {
        if !keepLock { locks[owner] = nil }
        resumable[owner] = nil
    }
}
