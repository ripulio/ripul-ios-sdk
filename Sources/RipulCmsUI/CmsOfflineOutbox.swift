import Foundation
import Combine
import Network
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Network / Offline Error Classification

/// Classifies transport errors that represent an offline or unreachable network
/// state (eligible for stale-cache fallback and offline mutation queuing) vs
/// authoritative server refusals (4xx / validation / auth). Which of them are safe
/// to send again (`isPreSendNetworkError`) is in the engine, beside what makes the calls.
extension CmsOfflineError {
    public static func isNetworkError(_ error: Error) -> Bool {
        if isConnectionError(error) { return true }
        let ns = error as NSError
        if ns.domain != NSURLErrorDomain, let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return isNetworkError(underlying)
        }
        switch error {
        case CmsClientError.http(let status, _):
            return status == 0 || status == 408 || status == 502 || status == 503 || status == 504
        case CmsClientError.mutationFailed(_, let diagnostics):
            return diagnostics?.bool("connection") == true
        default:
            return false
        }
    }

    /// Whether a save that failed may have changed something all the same: the host says no answer came, or none that settled it.
    /// With `connection` it is one that looks at what is there first (`CmsApiOperationRunner.lostToConnection`), so it is sent again
    /// as one that never left the phone is.
    static func isUnsure(_ error: Error) -> Bool {
        guard case CmsClientError.mutationFailed(_, let diagnostics) = error else { return false }
        return diagnostics?.bool("unsure") == true || diagnostics?.bool("connection") == true
    }
}

// MARK: - Event-Driven Connectivity Monitor

/// Event-driven network reachability monitor backed by `NWPathMonitor`.
/// Starts optimistically online and notifies observers immediately when
/// connectivity drops or returns. Zero polling.
///
/// A request can also fail while the system sees nothing wrong: a weak signal, or a server that is away
/// for a moment. The system then has no change to report when requests work again, so the app tries by
/// itself a few times, with longer and longer pauses, and whenever the person does something that asks
/// for it (`tryAgain`).
@MainActor
public final class CmsConnectivityMonitor: ObservableObject {
    public static let shared = CmsConnectivityMonitor()

    @Published public private(set) var isOnline: Bool = true
    @Published public private(set) var reconnectCount: Int = 0

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "io.ripul.cms.connectivity", qos: .utility)
    private var started = false
    private var testingOverride: Bool?
    /// Settle delay applied before emitting `reconnectCount` after a live
    /// `NWPathMonitor` transition from offline to online so iOS DHCP/DNS and
    /// routing finish stabilizing before mutating writes replay.
    public var liveReconnectSettleNs: UInt64 = 1_500_000_000
    private var reconnectSettleTask: Task<Void, Never>?

    /// What the system last said of the connection.
    private var reachable = true
    /// A request has failed since the last reconnection was announced.
    private var failed = false
    /// The pauses before each try the app makes by itself. No event says that a server is back, so there is
    /// none to wait for; they come to an end, and then it is the person's next act that tries again.
    public var retryDelaysNs: [UInt64] = [3, 10, 30, 60, 120].map { $0 * 1_000_000_000 }
    private var retries = 0
    private var retryTask: Task<Void, Never>?
    private var failedAt = -TimeInterval.infinity
    /// One server may be away while another answers. An answer this soon after an announcement is not a
    /// reconnection of its own, or the two would set each other off without a pause.
    var announceGap: TimeInterval = 10
    private var announcedAt = -TimeInterval.infinity

    /// The app is trying by itself, after a failure the system knows nothing of.
    var isRetrying: Bool { retries > 0 }

    public init(startMonitoring: Bool = true) {
        if startMonitoring {
            start()
        }
    }

    public func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.applySystemStatus(reachable)
            }
        }
        monitor.start(queue: queue)
    }

    /// Records a confirmed network request failure so UI can immediately reflect
    /// unreachable connectivity (e.g. captive portal or sudden tunnel drop).
    public func noteNetworkFailure() {
        guard testingOverride == nil else { return }
        reconnectSettleTask?.cancel()
        reconnectSettleTask = nil
        failed = true
        if isOnline {
            isOnline = false
        }
        let now = ProcessInfo.processInfo.systemUptime
        // Ten quiet minutes and this is a new failure, with all its tries.
        if now - failedAt > 600 { retries = 0 }
        failedAt = now
        guard reachable, retryTask == nil, retries < retryDelaysNs.count else { return }
        let pause = retryDelaysNs[retries]
        retries += 1
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: pause)
            guard !Task.isCancelled else { return }
            self?.announce()
        }
    }

    /// The person came back to the app, refreshed, or opened the list of what waits: try now, not after the pause.
    public func tryAgain() {
        guard testingOverride == nil, reachable, failed, reconnectSettleTask == nil else { return }
        retries = 0
        announce()
    }

    /// Tells the runtimes to send what waits and to ask again for what failed.
    private func announce() {
        reconnectSettleTask?.cancel()
        reconnectSettleTask = nil
        retryTask?.cancel()
        retryTask = nil
        failed = false
        announcedAt = ProcessInfo.processInfo.systemUptime
        if !isOnline { isOnline = true }
        reconnectCount += 1
    }

    /// Records a confirmed network request success so UI clears offline state
    /// promptly if connectivity recovered before `NWPathMonitor` emitted.
    public func noteNetworkSuccess() {
        guard testingOverride == nil else { return }
        // The connection is back and was only being given time to settle: it has, so say so now.
        if reconnectSettleTask != nil { return announce() }
        guard !isOnline else { return }
        if ProcessInfo.processInfo.systemUptime - announcedAt >= announceGap { announce() } else { isOnline = true }
    }

    /// Signals that an authenticated host session finished connecting after an
    /// offline launch so waiting outbox drains and degraded queries run now.
    public func noteSessionReady() {
        guard isOnline else { return }
        reconnectCount += 1
    }

    /// Deterministic override for unit tests. Pass `nil` to resume live path updates.
    public func setTestingOverride(_ online: Bool?) {
        reconnectSettleTask?.cancel()
        reconnectSettleTask = nil
        retryTask?.cancel()
        retryTask = nil
        testingOverride = online
        if let online {
            let wasOffline = !isOnline
            isOnline = online
            if wasOffline && online {
                reconnectCount += 1
            }
        }
    }

    func applySystemStatus(_ reachable: Bool) {
        guard testingOverride == nil else { return }
        self.reachable = reachable
        // The system has a change to report after all: from here it is its word that counts.
        retries = 0
        let wasOffline = !isOnline
        if isOnline != reachable {
            isOnline = reachable
        }
        if !reachable {
            reconnectSettleTask?.cancel()
            reconnectSettleTask = nil
            retryTask?.cancel()
            retryTask = nil
            return
        }
        if wasOffline && reachable {
            reconnectSettleTask?.cancel()
            retryTask?.cancel()
            retryTask = nil
            let delay = liveReconnectSettleNs
            if delay == 0 {
                announce()
            } else {
                reconnectSettleTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: delay)
                    guard !Task.isCancelled, let self, self.testingOverride == nil, self.isOnline else { return }
                    self.announce()
                }
            }
        }
    }
}

// MARK: - Declarative Action Offline Spec

public struct CmsActionOfflineCreates: Codable, Equatable, Sendable {
    public var entity: String
    public var responseIdPath: String

    public init(entity: String, responseIdPath: String = "id") {
        self.entity = entity
        self.responseIdPath = responseIdPath
    }
}

public struct CmsActionOfflineLink: Codable, Equatable, Sendable {
    public var param: String
    public var entity: String

    public init(param: String, entity: String) {
        self.param = param
        self.entity = entity
    }
}

public struct CmsActionOfflineLookup: Codable, Equatable, Sendable {
    public var query: String
    public var matchColumn: String
    public var fromParam: String
    public var copy: [String: String]

    public init(query: String, matchColumn: String, fromParam: String, copy: [String: String]) {
        self.query = query
        self.matchColumn = matchColumn
        self.fromParam = fromParam
        self.copy = copy
    }

    static func parse(_ json: CmsJSON?) -> CmsActionOfflineLookup? {
        guard let lObj = json?.objectValue,
              let q = lObj.string("query"), !q.isEmpty,
              let mc = lObj.string("matchColumn"), !mc.isEmpty,
              let fp = lObj.string("fromParam"), !fp.isEmpty,
              let copyObj = lObj.object("copy") else { return nil }
        var copyMap: [String: String] = [:]
        for (k, v) in copyObj {
            if let s = v.stringValue, !s.isEmpty { copyMap[k] = s }
        }
        guard !copyMap.isEmpty else { return nil }
        return CmsActionOfflineLookup(query: q, matchColumn: mc, fromParam: fp, copy: copyMap)
    }
}

public struct CmsActionOfflineScope: Codable, Equatable, Sendable {
    public var dateColumn: String?
    public var fromParam: String?
    public var toParam: String?
    public var filterColumn: String?
    public var filterParam: String?
    public var statusColumn: String?
    public var statusParam: String?

    public init(
        dateColumn: String? = nil,
        fromParam: String? = nil,
        toParam: String? = nil,
        filterColumn: String? = nil,
        filterParam: String? = nil,
        statusColumn: String? = nil,
        statusParam: String? = nil
    ) {
        self.dateColumn = dateColumn
        self.fromParam = fromParam
        self.toParam = toParam
        self.filterColumn = filterColumn
        self.filterParam = filterParam
        self.statusColumn = statusColumn
        self.statusParam = statusParam
    }

    static func parse(_ json: CmsJSON?) -> CmsActionOfflineScope? {
        guard let o = json?.objectValue else { return nil }
        let s = CmsActionOfflineScope(
            dateColumn: o.string("dateColumn").flatMap { $0.isEmpty ? nil : $0 },
            fromParam: o.string("fromParam").flatMap { $0.isEmpty ? nil : $0 },
            toParam: o.string("toParam").flatMap { $0.isEmpty ? nil : $0 },
            filterColumn: o.string("filterColumn").flatMap { $0.isEmpty ? nil : $0 },
            filterParam: o.string("filterParam").flatMap { $0.isEmpty ? nil : $0 },
            statusColumn: o.string("statusColumn").flatMap { $0.isEmpty ? nil : $0 },
            statusParam: o.string("statusParam").flatMap { $0.isEmpty ? nil : $0 }
        )
        guard s.dateColumn != nil || s.filterColumn != nil || s.statusColumn != nil else { return nil }
        return s
    }
}

public struct CmsActionOfflineInsertOrder: Codable, Equatable, Sendable {
    public var column: String
    public var direction: String

    public init(column: String, direction: String = "desc") {
        self.column = column
        self.direction = direction == "asc" ? "asc" : "desc"
    }

    static func parse(_ json: CmsJSON?) -> CmsActionOfflineInsertOrder? {
        guard let o = json?.objectValue,
              let col = o.string("column"), !col.isEmpty else { return nil }
        let dir = o.string("direction") == "asc" ? "asc" : "desc"
        return CmsActionOfflineInsertOrder(column: col, direction: dir)
    }
}

public struct CmsActionOfflineOptimistic: Codable, Equatable, Sendable {
    public enum Op: String, Codable, Equatable, Sendable {
        case upsert
        case patch
        case append
        case remove
    }

    public var targetQuery: String
    public var op: Op
    public var matchColumn: String
    public var matchParam: String
    public var fields: [String: CmsJSON]
    public var lookup: CmsActionOfflineLookup?
    public var lookups: [CmsActionOfflineLookup]
    public var scope: CmsActionOfflineScope?
    public var insertOrder: CmsActionOfflineInsertOrder?

    public var allLookups: [CmsActionOfflineLookup] {
        (lookup.map { [$0] } ?? []) + lookups
    }

    public init(
        targetQuery: String,
        op: Op,
        matchColumn: String = "id",
        matchParam: String = "id",
        fields: [String: CmsJSON] = [:],
        lookup: CmsActionOfflineLookup? = nil,
        lookups: [CmsActionOfflineLookup] = [],
        scope: CmsActionOfflineScope? = nil,
        insertOrder: CmsActionOfflineInsertOrder? = nil
    ) {
        self.targetQuery = targetQuery
        self.op = op
        self.matchColumn = matchColumn
        self.matchParam = matchParam
        self.fields = fields
        self.lookup = lookup
        self.lookups = lookups
        self.scope = scope
        self.insertOrder = insertOrder
    }

    enum CodingKeys: String, CodingKey {
        case targetQuery, op, matchColumn, matchParam, fields, lookup, lookups, scope, insertOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        targetQuery = try c.decode(String.self, forKey: .targetQuery)
        op = try c.decode(Op.self, forKey: .op)
        matchColumn = try c.decodeIfPresent(String.self, forKey: .matchColumn) ?? "id"
        matchParam = try c.decodeIfPresent(String.self, forKey: .matchParam) ?? "id"
        fields = try c.decodeIfPresent([String: CmsJSON].self, forKey: .fields) ?? [:]
        lookup = try c.decodeIfPresent(CmsActionOfflineLookup.self, forKey: .lookup)
        lookups = try c.decodeIfPresent([CmsActionOfflineLookup].self, forKey: .lookups) ?? []
        scope = try c.decodeIfPresent(CmsActionOfflineScope.self, forKey: .scope)
        insertOrder = try c.decodeIfPresent(CmsActionOfflineInsertOrder.self, forKey: .insertOrder)
    }
}

public struct CmsActionOfflineSpec: Codable, Equatable, Sendable {
    public var mode: String
    public var stampParam: String?
    public var creates: CmsActionOfflineCreates?
    public var links: [CmsActionOfflineLink]
    public var optimistic: [CmsActionOfflineOptimistic]
    public var queuedMessage: String?

    public var isQueueable: Bool { mode == "queue" }

    public init(
        mode: String = "queue",
        stampParam: String? = nil,
        creates: CmsActionOfflineCreates? = nil,
        links: [CmsActionOfflineLink] = [],
        optimistic: [CmsActionOfflineOptimistic] = [],
        queuedMessage: String? = nil
    ) {
        self.mode = mode
        self.stampParam = stampParam
        self.creates = creates
        self.links = links
        self.optimistic = optimistic
        self.queuedMessage = queuedMessage
    }

    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue,
              let mode = o.string("mode"),
              mode == "queue" || mode == "reject" else { return nil }
        self.mode = mode
        self.stampParam = o.string("stampParam").flatMap { $0.isEmpty ? nil : $0 }
        self.queuedMessage = o.string("queuedMessage").flatMap { $0.isEmpty ? nil : $0 }
        if let c = o.object("creates"), let entity = c.string("entity"), !entity.isEmpty {
            let path = c.string("responseIdPath").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
            self.creates = CmsActionOfflineCreates(entity: entity, responseIdPath: path)
        } else {
            self.creates = nil
        }
        self.links = (o["links"]?.arrayValue ?? []).compactMap { raw in
            guard let lo = raw.objectValue,
                  let param = lo.string("param"), !param.isEmpty,
                  let entity = lo.string("entity"), !entity.isEmpty else { return nil }
            return CmsActionOfflineLink(param: param, entity: entity)
        }
        self.optimistic = (o["optimistic"]?.arrayValue ?? []).compactMap { raw in
            guard let opObj = raw.objectValue,
                  let targetQuery = opObj.string("targetQuery"), !targetQuery.isEmpty,
                  let opRaw = opObj.string("op"),
                  let op = CmsActionOfflineOptimistic.Op(rawValue: opRaw) else { return nil }
            let matchCol = opObj.string("matchColumn").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
            let matchParam = opObj.string("matchParam").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
            let fields = opObj.object("fields") ?? [:]
            let lookup = CmsActionOfflineLookup.parse(opObj["lookup"])
            let lookups = (opObj["lookups"]?.arrayValue ?? []).compactMap { CmsActionOfflineLookup.parse($0) }
            let scope = CmsActionOfflineScope.parse(opObj["scope"])
            let insertOrder = CmsActionOfflineInsertOrder.parse(opObj["insertOrder"])
            return CmsActionOfflineOptimistic(
                targetQuery: targetQuery,
                op: op,
                matchColumn: matchCol,
                matchParam: matchParam,
                fields: fields,
                lookup: lookup,
                lookups: lookups,
                scope: scope,
                insertOrder: insertOrder
            )
        }
    }
}

// MARK: - Durable Sync Error & Diagnostics Log

public struct CmsOfflineErrorDiagnostics: Codable, Equatable, Sendable {
    public var errorDomain: String?
    public var errorCode: String?
    public var httpStatus: Int?
    public var operationStep: String?
    public var rawDetail: String?
    public var paramSummary: [String: String]
    public var isOnlineAtFailure: Bool
    public var reconnectCount: Int
    public var pendingQueueDepth: Int
    public var tempId: Int?
    public var links: [String]

    public init(
        errorDomain: String? = nil,
        errorCode: String? = nil,
        httpStatus: Int? = nil,
        operationStep: String? = nil,
        rawDetail: String? = nil,
        paramSummary: [String: String] = [:],
        isOnlineAtFailure: Bool = false,
        reconnectCount: Int = 0,
        pendingQueueDepth: Int = 0,
        tempId: Int? = nil,
        links: [String] = []
    ) {
        self.errorDomain = errorDomain
        self.errorCode = errorCode
        self.httpStatus = httpStatus
        self.operationStep = operationStep
        self.rawDetail = rawDetail
        self.paramSummary = paramSummary
        self.isOnlineAtFailure = isOnlineAtFailure
        self.reconnectCount = reconnectCount
        self.pendingQueueDepth = pendingQueueDepth
        self.tempId = tempId
        self.links = links
    }

    public func formattedReport(for entry: CmsOfflineSyncError) -> String {
        var lines: [String] = []
        lines.append("Action: \(entry.displayName) (\(entry.mutationSlug))")
        lines.append("Phase: \(entry.phase.label)")
        lines.append("Status: \(entry.resolved ? "Resolved on later sync" : "Unresolved")")
        lines.append("Time: \(CmsOfflineOutbox.isoString(entry.occurredAt))")
        lines.append("Attempt: \(entry.attempt)")
        lines.append("Summary: \(entry.summary)")
        if let errorDomain, !errorDomain.isEmpty { lines.append("Domain: \(errorDomain)") }
        if let errorCode, !errorCode.isEmpty { lines.append("Code: \(errorCode)") }
        if let httpStatus { lines.append("HTTP Status: \(httpStatus)") }
        if let operationStep, !operationStep.isEmpty { lines.append("Step: \(operationStep)") }
        if let rawDetail, !rawDetail.isEmpty { lines.append("Detail: \(rawDetail)") }
        lines.append("Connectivity: \(isOnlineAtFailure ? "Online" : "Offline") (reconnects: \(reconnectCount))")
        lines.append("Queue depth: \(pendingQueueDepth)")
        if let tempId { lines.append("Temp ID: \(tempId)") }
        if !links.isEmpty { lines.append("Linked params: \(links.joined(separator: ", "))") }
        if !paramSummary.isEmpty {
            lines.append("Parameters (redacted):")
            for key in paramSummary.keys.sorted() {
                lines.append("  \(key): \(paramSummary[key] ?? "")")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public struct CmsOfflineSyncError: Codable, Equatable, Identifiable, Sendable {
    public enum Phase: String, Codable, Equatable, Sendable {
        case offlineSave = "offline_save"
        case outboxReplay = "outbox_replay"
        case onlineSave = "online_save"

        public var label: String {
            switch self {
            case .offlineSave: return "Offline save"
            case .outboxReplay: return "Resync"
            case .onlineSave: return "Save"
            }
        }
    }

    public var id: UUID
    public var queueItemId: UUID?
    public var mutationSlug: String
    public var displayName: String
    public var phase: Phase
    public var occurredAt: Date
    public var attempt: Int
    public var summary: String
    public var resolved: Bool
    public var diagnostics: CmsOfflineErrorDiagnostics

    public init(
        id: UUID = UUID(),
        queueItemId: UUID? = nil,
        mutationSlug: String,
        displayName: String,
        phase: Phase,
        occurredAt: Date = Date(),
        attempt: Int = 1,
        summary: String,
        resolved: Bool = false,
        diagnostics: CmsOfflineErrorDiagnostics
    ) {
        self.id = id
        self.queueItemId = queueItemId
        self.mutationSlug = mutationSlug
        self.displayName = displayName
        self.phase = phase
        self.occurredAt = occurredAt
        self.attempt = attempt
        self.summary = summary
        self.resolved = resolved
        self.diagnostics = diagnostics
    }
}

// MARK: - Durable Outbox Queue Item & Snapshot

public struct CmsOfflineQueueItem: Codable, Equatable, Identifiable, Sendable {
    public enum Status: Codable, Equatable, Sendable {
        case pending
        case syncing
        case failed(String)

        public var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }

        public var failureMessage: String? {
            if case .failed(let msg) = self { return msg }
            return nil
        }
    }

    public var id: UUID
    public var mutationSlug: String
    public var displayName: String
    public var params: [String: CmsJSON]
    public var createdAt: Date
    public var creates: CmsActionOfflineCreates?
    public var tempId: Int?
    public var links: [CmsActionOfflineLink]
    public var optimistic: [CmsActionOfflineOptimistic]
    public var invalidateQueries: [String]
    public var status: Status
    public var attempts: Int

    public init(
        id: UUID = UUID(),
        mutationSlug: String,
        displayName: String,
        params: [String: CmsJSON],
        createdAt: Date = Date(),
        creates: CmsActionOfflineCreates? = nil,
        tempId: Int? = nil,
        links: [CmsActionOfflineLink] = [],
        optimistic: [CmsActionOfflineOptimistic] = [],
        invalidateQueries: [String] = [],
        status: Status = .pending,
        attempts: Int = 0
    ) {
        self.id = id
        self.mutationSlug = mutationSlug
        self.displayName = displayName
        self.params = params
        self.createdAt = createdAt
        self.creates = creates
        self.tempId = tempId
        self.links = links
        self.optimistic = optimistic
        self.invalidateQueries = invalidateQueries
        self.status = status
        self.attempts = attempts
    }
}

struct CmsOfflineOutboxSnapshot: Codable, Equatable, Sendable {
    var items: [CmsOfflineQueueItem]
    var idMap: [String: CmsJSON]
    var nextTempId: Int
    var errorLog: [CmsOfflineSyncError]

    static let empty = CmsOfflineOutboxSnapshot(items: [], idMap: [:], nextTempId: -1000, errorLog: [])

    enum CodingKeys: String, CodingKey {
        case items, idMap, nextTempId, errorLog
    }

    init(items: [CmsOfflineQueueItem], idMap: [String: CmsJSON], nextTempId: Int, errorLog: [CmsOfflineSyncError] = []) {
        self.items = items
        self.idMap = idMap
        self.nextTempId = nextTempId
        self.errorLog = errorLog
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([CmsOfflineQueueItem].self, forKey: .items) ?? []
        idMap = try c.decodeIfPresent([String: CmsJSON].self, forKey: .idMap) ?? [:]
        nextTempId = try c.decodeIfPresent(Int.self, forKey: .nextTempId) ?? -1000
        errorLog = try c.decodeIfPresent([CmsOfflineSyncError].self, forKey: .errorLog) ?? []
    }
}

// MARK: - Off-Main-Thread Persistent Outbox Store

/// Crash-safe, session-scoped persistence in `Application Support/RipulCmsOutbox`
/// (excluded from backups, protected with `.completeFileProtection`).
/// All disk and JSON work runs strictly off the main thread on a serial `.utility` queue.
enum CmsOfflineOutboxStore {
    private static let ioQueue = DispatchQueue(label: "io.ripul.cms.offlineOutbox.store", qos: .utility)

    private nonisolated static func fileURL(scopeKey: String, baseDirectory: URL? = nil) -> URL {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            root = appSupport.appendingPathComponent("RipulCmsOutbox", isDirectory: true)
        }
        return root.appendingPathComponent("\(sanitize(scopeKey)).json", isDirectory: false)
    }

    static func save(_ snapshot: CmsOfflineOutboxSnapshot, scopeKey: String, baseDirectory: URL? = nil) {
        ioQueue.async {
            writeSnapshot(snapshot, scopeKey: scopeKey, baseDirectory: baseDirectory)
        }
    }

    static func saveAndWait(_ snapshot: CmsOfflineOutboxSnapshot, scopeKey: String, baseDirectory: URL? = nil) async {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                writeSnapshot(snapshot, scopeKey: scopeKey, baseDirectory: baseDirectory)
                continuation.resume()
            }
        }
    }

    static func load(scopeKey: String, baseDirectory: URL? = nil) async -> CmsOfflineOutboxSnapshot {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let url = fileURL(scopeKey: scopeKey, baseDirectory: baseDirectory)
                guard let data = try? Data(contentsOf: url) else {
                    continuation.resume(returning: .empty)
                    return
                }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                var loaded = (try? decoder.decode(CmsOfflineOutboxSnapshot.self, from: data)) ?? .empty
                // Any item interrupted mid-sync by app termination resumes as pending.
                for idx in loaded.items.indices {
                    if case .syncing = loaded.items[idx].status {
                        loaded.items[idx].status = .pending
                    }
                }
                continuation.resume(returning: loaded)
            }
        }
    }

    static func clear(scopeKey: String, baseDirectory: URL? = nil) {
        ioQueue.async {
            let url = fileURL(scopeKey: scopeKey, baseDirectory: baseDirectory)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private nonisolated static func writeSnapshot(_ snapshot: CmsOfflineOutboxSnapshot, scopeKey: String, baseDirectory: URL?) {
        let url = fileURL(scopeKey: scopeKey, baseDirectory: baseDirectory)
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            var mutableDir = dir
            try? mutableDir.setResourceValues(dirValues)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(snapshot)
            try writeData(data, to: url)
        } catch {
            // Non-fatal persistence error; keep in-memory state intact.
        }
    }

    private nonisolated static func writeData(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    private nonisolated static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" ? Character($0) : "_" }
        let str = String(cleaned)
        return str.isEmpty ? "default" : String(str.prefix(80))
    }
}

// MARK: - Mutation Outbox Coordinator

/// Generic FIFO offline mutation outbox with temporary-ID chaining, scoped
/// optimistic cached-query overlays, persistent sync error diagnostics, and
/// single-flight reconnect replay.
@MainActor
public final class CmsOfflineOutbox: ObservableObject {
    public static let maxRetainedErrors = 50

    @Published public private(set) var items: [CmsOfflineQueueItem] = []
    @Published public private(set) var errorLog: [CmsOfflineSyncError] = []
    @Published public private(set) var isSyncing: Bool = false
    /// Set to true when the most recent `drain` paused because of a transient
    /// network error so `CmsRuntime` can schedule a bounded automatic retry.
    public private(set) var lastDrainHitNetworkError: Bool = false
    /// That failure may have come after the server had the change, so the app doesn't keep sending it by itself.
    private(set) var lastDrainMayHaveArrived = false

    private var idMap: [String: CmsJSON] = [:]
    private var nextTempId: Int = -1000
    private(set) var scopeKey: String
    private let baseDirectory: URL?
    private var drainTask: Task<Void, Never>?
    /// Every change this queue has held, sent or not. The queue is read back from disk while the app
    /// opens: a read that ends late must not bring back one that has been sent since.
    private var known: Set<UUID> = []

    public var pendingCount: Int {
        items.filter { !$0.status.isFailed }.count
    }

    public var failedCount: Int {
        items.filter { $0.status.isFailed }.count
    }

    /// The failures that still need somebody. A save refused while online said so there and then, and nothing of it is
    /// waiting: it is kept for its details alone.
    public var unresolvedErrorCount: Int {
        errorLog.filter { !$0.resolved && $0.phase != .onlineSave }.count
    }

    public var affectedQuerySlugs: Set<String> {
        var slugs = Set<String>()
        for item in items {
            for op in item.optimistic { slugs.insert(op.targetQuery) }
            for q in item.invalidateQueries { slugs.insert(q) }
        }
        return slugs
    }

    public func hasOptimisticRules(for querySlug: String) -> Bool {
        items.contains { item in
            item.optimistic.contains { $0.targetQuery == querySlug }
        }
    }

    public func latestError(forQueueItemId id: UUID) -> CmsOfflineSyncError? {
        errorLog.first { $0.queueItemId == id }
    }

    public init(scopeKey: String, baseDirectory: URL? = nil) {
        self.scopeKey = scopeKey
        self.baseDirectory = baseDirectory
    }

    /// Off, its file is neither read nor written (`CmsClientConfig.keepsNothing`).
    var isKept = true

    /// Goes up by one as somebody else takes over, so what was begun before then can tell.
    private var turn = 0
    /// What was on its way as they did. Nothing more is sent until it has come back: somebody who signs straight in again would have it sent twice.
    private var leaving: Task<Void, Never>?

    /// What waits for somebody else from now on.
    public func reconfigure(scopeKey: String) async {
        guard self.scopeKey != scopeKey else { return }
        handOver(to: scopeKey)
        await restoreKept()
    }

    /// Nothing that waits here goes up any more, nor is drawn. A change on its way goes on as whoever made it, and is settled in their own file
    /// (`drain`). `restoreKept` reads what waits for the one who takes over.
    func handOver(to scopeKey: String) {
        guard self.scopeKey != scopeKey else { return }
        self.scopeKey = scopeKey
        turn += 1
        leaving = drainTask ?? leaving
        drainTask = nil
        isSyncing = false
        items = []
        known = []
        errorLog = []
        idMap = [:]
        nextTempId = -1000
    }

    func restoreKept() async {
        if isKept { await restore() }
    }

    /// A change that arrived after the phone had gone over to somebody else: it is done with, in the file of whoever made it, and here too if they are
    /// back by now.
    private func settle(_ id: UUID, of scope: String) async {
        if isKept {
            var kept = await CmsOfflineOutboxStore.load(scopeKey: scope, baseDirectory: baseDirectory)
            kept.items.removeAll { $0.id == id }
            await CmsOfflineOutboxStore.saveAndWait(kept, scopeKey: scope, baseDirectory: baseDirectory)
        }
        guard scope == scopeKey else { return }
        known.insert(id)
        items.removeAll { $0.id == id }
        persist()
    }

    public func restore() async {
        let turn = turn
        let loaded = await CmsOfflineOutboxStore.load(scopeKey: scopeKey, baseDirectory: baseDirectory)
        guard self.turn == turn else { return }
        items = loaded.items.filter { known.insert($0.id).inserted } + items

        let existingErrorIds = Set(errorLog.map(\.id))
        let mergedErrors = (errorLog + loaded.errorLog.filter { !existingErrorIds.contains($0.id) })
            .sorted { $0.occurredAt > $1.occurredAt }
        errorLog = Array(mergedErrors.prefix(Self.maxRetainedErrors))

        for (k, v) in loaded.idMap where idMap[k] == nil {
            idMap[k] = v
        }
        nextTempId = min(nextTempId, loaded.nextTempId)
    }

    public func clearAll() {
        drainTask?.cancel()
        drainTask = nil
        items = []
        errorLog = []
        idMap = [:]
        nextTempId = -1000
        isSyncing = false
        CmsOfflineOutboxStore.clear(scopeKey: scopeKey, baseDirectory: baseDirectory)
    }

    /// Records a sync or offline-save error in the persistent diagnostic log.
    /// Entries stay visible in the Offline Sync panel across retries, discards,
    /// and app restarts until explicitly cleared.
    @discardableResult
    public func recordError(
        queueItemId: UUID? = nil,
        mutationSlug: String,
        displayName: String,
        phase: CmsOfflineSyncError.Phase,
        attempt: Int = 1,
        summary: String,
        diagnostics: CmsOfflineErrorDiagnostics,
        at: Date = Date()
    ) -> CmsOfflineSyncError {
        let entry = CmsOfflineSyncError(
            queueItemId: queueItemId,
            mutationSlug: mutationSlug,
            displayName: displayName,
            phase: phase,
            occurredAt: at,
            attempt: attempt,
            summary: summary,
            resolved: false,
            diagnostics: diagnostics
        )
        errorLog.insert(entry, at: 0)
        if errorLog.count > Self.maxRetainedErrors {
            errorLog = Array(errorLog.prefix(Self.maxRetainedErrors))
        }
        persist()
        return entry
    }

    public func markErrorsResolved(forQueueItemId id: UUID) {
        var changed = false
        for idx in errorLog.indices where errorLog[idx].queueItemId == id && !errorLog[idx].resolved {
            errorLog[idx].resolved = true
            changed = true
        }
        if changed { persist() }
    }

    public func dismissError(_ id: UUID) {
        let before = errorLog.count
        errorLog.removeAll { $0.id == id }
        if errorLog.count != before { persist() }
    }

    public func clearErrorLog() {
        guard !errorLog.isEmpty else { return }
        errorLog.removeAll()
        persist()
    }

    /// Enqueues a queueable mutation offline, stamping any configured client
    /// timestamp param and allocating a negative temporary ID if `spec.creates`
    /// is declared.
    @discardableResult
    public func enqueue(
        slug: String,
        displayName: String,
        params: [String: CmsJSON]?,
        spec: CmsActionOfflineSpec,
        invalidateQueries: [String],
        now: Date = Date()
    ) -> (item: CmsOfflineQueueItem, syntheticResult: CmsJSON?) {
        let (item, iso) = Self.item(slug: slug, displayName: displayName, params: params, spec: spec, invalidateQueries: invalidateQueries,
                                    now: now, nextTempId: &nextTempId)
        items.append(item)
        known.insert(item.id)
        persist()

        var synthetic: [String: CmsJSON] = ["_offline_queued": .bool(true)]
        if let tid = item.tempId {
            synthetic["id"] = .number(Double(tid))
        }
        if let stampParam = spec.stampParam {
            synthetic[stampParam] = .string(iso)
        }
        return (item, .object(synthetic))
    }

    /// A change of somebody who has gone since they made it: it waits in their own file, and here too if they are back by now.
    func enqueue(for scope: String, slug: String, displayName: String, params: [String: CmsJSON]?, spec: CmsActionOfflineSpec,
                 invalidateQueries: [String], now: Date) async {
        var kept = await CmsOfflineOutboxStore.load(scopeKey: scope, baseDirectory: baseDirectory)
        let item = Self.item(slug: slug, displayName: displayName, params: params, spec: spec, invalidateQueries: invalidateQueries,
                             now: now, nextTempId: &kept.nextTempId).item
        kept.items.append(item)
        await CmsOfflineOutboxStore.saveAndWait(kept, scopeKey: scope, baseDirectory: baseDirectory)
        guard scope == scopeKey, known.insert(item.id).inserted else { return }
        items.append(item)
        nextTempId = min(nextTempId, kept.nextTempId)
        persist()
    }

    /// A change as it waits, and the moment it was made.
    private static func item(slug: String, displayName: String, params: [String: CmsJSON]?, spec: CmsActionOfflineSpec, invalidateQueries: [String],
                             now: Date, nextTempId: inout Int) -> (item: CmsOfflineQueueItem, iso: String) {
        var resolved = params ?? [:]
        let iso = Self.isoString(now)
        if let stampParam = spec.stampParam, !stampParam.isEmpty {
            if Self.unwrapScalar(resolved[stampParam]) == nil {
                let usesTypedWrappers = resolved.values.contains { Self.isTypedParam($0) }
                resolved[stampParam] = usesTypedWrappers
                    ? .object(["type": .string("timestamp"), "value": .string(iso)])
                    : .string(iso)
            }
        }
        var allocatedTempId: Int?
        if spec.creates != nil {
            let tid = nextTempId
            nextTempId -= 1
            allocatedTempId = tid
        }
        let item = CmsOfflineQueueItem(
            mutationSlug: slug,
            displayName: displayName,
            params: resolved,
            createdAt: now,
            creates: spec.creates,
            tempId: allocatedTempId,
            links: spec.links,
            optimistic: spec.optimistic,
            invalidateQueries: invalidateQueries,
            status: .pending,
            attempts: 0
        )
        return (item, iso)
    }

    /// Re-marks a failed item (and any blocked items behind it) as pending so
    /// the next drain retries them.
    public func retryItem(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = .pending
        persist()
    }

    public func retryAllFailed() {
        var changed = false
        for idx in items.indices where items[idx].status.isFailed {
            items[idx].status = .pending
            changed = true
        }
        if changed { persist() }
    }

    public enum UpdateResult: Equatable, Sendable {
        case updated(Set<String>)
        case notFound
        case syncingInProgress
    }

    /// Updates a pending or failed queued item's parameters in place so users can
    /// edit locally-created offline records before they sync. Resets a `.failed`
    /// status back to `.pending` so the corrected payload retries cleanly.
    @discardableResult
    public func updateItem(_ id: UUID, params: [String: CmsJSON]) -> UpdateResult {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return .notFound }
        if case .syncing = items[idx].status { return .syncingInProgress }
        items[idx].params = params
        if items[idx].status.isFailed {
            items[idx].status = .pending
        }
        var touched = Set<String>()
        for op in items[idx].optimistic { touched.insert(op.targetQuery) }
        for q in items[idx].invalidateQueries { touched.insert(q) }
        persist()
        return .updated(touched)
    }

    /// Discards an item and any downstream queued items that explicitly link to
    /// its uncreated temporary ID. Retained error-log entries stay intact for inspection.
    @discardableResult
    public func discardItem(_ id: UUID) -> Set<String> {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return [] }
        var removedIds: Set<UUID> = [id]
        var deadTempIds: Set<Int> = []
        if let tid = items[idx].tempId { deadTempIds.insert(tid) }

        var grew = true
        while grew {
            grew = false
            for candidate in items where !removedIds.contains(candidate.id) {
                let referencesDead = candidate.links.contains { link in
                    guard let val = Self.unwrapScalar(candidate.params[link.param]),
                          let intVal = Self.intValue(val) else { return false }
                    return deadTempIds.contains(intVal)
                }
                if referencesDead {
                    removedIds.insert(candidate.id)
                    if let tid = candidate.tempId { deadTempIds.insert(tid) }
                    grew = true
                }
            }
        }
        var touched = Set<String>()
        for item in items where removedIds.contains(item.id) {
            for op in item.optimistic { touched.insert(op.targetQuery) }
            for q in item.invalidateQueries { touched.insert(q) }
        }
        items.removeAll { removedIds.contains($0.id) }
        if items.isEmpty { idMap.removeAll() }
        persist()
        return touched
    }

    /// Single-flight FIFO replay of all pending outbox items.
    public func drain(
        isOnline: Bool = true,
        reconnectCount: Int = 0,
        executor: @escaping (String, [String: CmsJSON]) async throws -> CmsClient.MutationRunResult,
        onItemSynced: @escaping (CmsOfflineQueueItem, CmsJSON?) -> Void
    ) async {
        if let existing = drainTask {
            await existing.value
            return
        }
        let before = leaving, turn = turn, scope = scopeKey
        let task = Task { @MainActor [weak self] in
            await before?.value
            guard let self, self.turn == turn else { return }
            self.leaving = nil
            self.isSyncing = true
            self.lastDrainHitNetworkError = false
            self.lastDrainMayHaveArrived = false
            defer {
                if self.turn == turn {
                    self.isSyncing = false
                    self.drainTask = nil
                }
            }
            while !Task.isCancelled, self.turn == turn {
                guard let idx = self.items.firstIndex(where: { !$0.status.isFailed }) else { break }
                // Preserve strict FIFO causality: stop if an earlier item failed.
                if idx > 0 { break }
                var item = self.items[idx]
                item.status = .syncing
                item.attempts += 1
                self.items[idx] = item
                let rewrittenParams = Self.rewriteLinkedParams(item.params, links: item.links, idMap: self.idMap)
                do {
                    let run = try await executor(item.mutationSlug, rewrittenParams)
                    guard self.turn == turn else { return await self.settle(item.id, of: scope) }
                    if let tempId = item.tempId, let creates = item.creates,
                       let realId = Self.extractPath(creates.responseIdPath, from: run.result) {
                        self.idMap[String(tempId)] = realId
                    }
                    self.items.remove(at: idx)
                    self.markErrorsResolved(forQueueItemId: item.id)
                    self.persist()
                    onItemSynced(item, run.result)
                    // The numbers are kept until what went up is drawn under its own.
                    if self.items.isEmpty, !self.idMap.isEmpty {
                        self.idMap.removeAll()
                        self.persist()
                    }
                } catch {
                    guard self.turn == turn else { return }
                    let built = Self.buildDiagnostics(
                        error: error,
                        params: rewrittenParams,
                        isOnline: isOnline,
                        reconnectCount: reconnectCount,
                        pendingQueueDepth: self.items.count,
                        tempId: item.tempId,
                        links: item.links
                    )
                    if CmsOfflineError.isNetworkError(error) {
                        self.lastDrainHitNetworkError = true
                        self.lastDrainMayHaveArrived = !CmsOfflineError.isPreSendNetworkError(error) && !CmsOfflineError.isUnsure(error)
                        if let currentIdx = self.items.firstIndex(where: { $0.id == item.id }) {
                            self.items[currentIdx].status = .pending
                        }
                        if isOnline {
                            self.recordError(
                                queueItemId: item.id,
                                mutationSlug: item.mutationSlug,
                                displayName: item.displayName,
                                phase: .outboxReplay,
                                attempt: item.attempts,
                                summary: "Connection interrupted while syncing — will retry automatically.",
                                diagnostics: built.diagnostics
                            )
                        } else {
                            self.persist()
                        }
                        break
                    }
                    if let currentIdx = self.items.firstIndex(where: { $0.id == item.id }) {
                        self.items[currentIdx].status = .failed(built.summary)
                    }
                    self.recordError(
                        queueItemId: item.id,
                        mutationSlug: item.mutationSlug,
                        displayName: item.displayName,
                        phase: .outboxReplay,
                        attempt: item.attempts,
                        summary: built.summary,
                        diagnostics: built.diagnostics
                    )
                    break
                }
            }
        }
        drainTask = task
        await task.value
    }

    public func waitForPersistence() async {
        guard isKept else { return }
        await CmsOfflineOutboxStore.saveAndWait(snapshot(), scopeKey: scopeKey, baseDirectory: baseDirectory)
    }

    // MARK: - Diagnostics Builder (Privacy-Safe)

    private static let sensitiveParamTokens = [
        "note", "password", "passwd", "secret", "token", "auth", "cookie",
        "credential", "email", "phone", "mobile", "ssn", "pin", "private"
    ]

    public static func sanitizeParams(_ params: [String: CmsJSON]?) -> [String: String] {
        guard let params else { return [:] }
        var out: [String: String] = [:]
        for (key, raw) in params {
            let lower = key.lowercased()
            if sensitiveParamTokens.contains(where: { lower.contains($0) }) {
                out[key] = "<redacted>"
                continue
            }
            guard let scalar = unwrapScalar(raw) else {
                out[key] = "null"
                continue
            }
            switch scalar {
            case .array(let arr):
                out[key] = "[\(arr.count) item(s)]"
            case .object(let obj):
                out[key] = "{\(obj.count) field(s)}"
            default:
                let text = CmsCards.text(scalar)
                out[key] = text.count > 80 ? String(text.prefix(77)) + "..." : text
            }
        }
        return out
    }

    public static func buildDiagnostics(
        error: Error,
        params: [String: CmsJSON]?,
        isOnline: Bool,
        reconnectCount: Int,
        pendingQueueDepth: Int,
        tempId: Int? = nil,
        links: [CmsActionOfflineLink] = []
    ) -> (summary: String, diagnostics: CmsOfflineErrorDiagnostics) {
        let paramSummary = sanitizeParams(params)
        let linkLabels = links.map { "\($0.param) -> \($0.entity)" }

        switch error {
        case CmsClientError.mutationFailed(let message, let diag):
            let domain = diag?["errorDomain"]?.stringValue ?? "CmsClientError"
            let code = diag?["errorCode"]?.stringValue ?? "mutationFailed"
            let status = diag?["httpStatus"]?.doubleValue.map { Int($0) }
            let step = diag?["operationStep"]?.stringValue
            let detail = diag?["rawDetail"]?.stringValue ?? message
            return (
                summary: message,
                diagnostics: CmsOfflineErrorDiagnostics(
                    errorDomain: domain,
                    errorCode: code,
                    httpStatus: status,
                    operationStep: step,
                    rawDetail: detail,
                    paramSummary: paramSummary,
                    isOnlineAtFailure: isOnline,
                    reconnectCount: reconnectCount,
                    pendingQueueDepth: pendingQueueDepth,
                    tempId: tempId,
                    links: linkLabels
                )
            )
        case CmsClientError.http(let status, let body):
            let parsed = CmsMutationConflict.parse(status: status, body: body)
            let clipped = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let safeDetail = clipped.isEmpty ? nil : String(clipped.prefix(500))
            return (
                summary: parsed.message,
                diagnostics: CmsOfflineErrorDiagnostics(
                    errorDomain: "HTTP",
                    errorCode: "http_\(status)",
                    httpStatus: status,
                    operationStep: nil,
                    rawDetail: safeDetail,
                    paramSummary: paramSummary,
                    isOnlineAtFailure: isOnline,
                    reconnectCount: reconnectCount,
                    pendingQueueDepth: pendingQueueDepth,
                    tempId: tempId,
                    links: linkLabels
                )
            )
        case CmsClientError.queryFailed(let message):
            return (
                summary: message,
                diagnostics: CmsOfflineErrorDiagnostics(
                    errorDomain: "CmsClientError",
                    errorCode: "queryFailed",
                    httpStatus: nil,
                    operationStep: nil,
                    rawDetail: message,
                    paramSummary: paramSummary,
                    isOnlineAtFailure: isOnline,
                    reconnectCount: reconnectCount,
                    pendingQueueDepth: pendingQueueDepth,
                    tempId: tempId,
                    links: linkLabels
                )
            )
        case let urlError as URLError:
            return (
                summary: urlError.localizedDescription,
                diagnostics: CmsOfflineErrorDiagnostics(
                    errorDomain: NSURLErrorDomain,
                    errorCode: "\(urlError.code.rawValue)",
                    httpStatus: nil,
                    operationStep: nil,
                    rawDetail: urlError.localizedDescription,
                    paramSummary: paramSummary,
                    isOnlineAtFailure: isOnline,
                    reconnectCount: reconnectCount,
                    pendingQueueDepth: pendingQueueDepth,
                    tempId: tempId,
                    links: linkLabels
                )
            )
        default:
            let ns = error as NSError
            return (
                summary: error.localizedDescription,
                diagnostics: CmsOfflineErrorDiagnostics(
                    errorDomain: ns.domain,
                    errorCode: "\(ns.code) (\(String(describing: type(of: error))))",
                    httpStatus: nil,
                    operationStep: nil,
                    rawDetail: String(describing: error).prefix(500).description,
                    paramSummary: paramSummary,
                    isOnlineAtFailure: isOnline,
                    reconnectCount: reconnectCount,
                    pendingQueueDepth: pendingQueueDepth,
                    tempId: tempId,
                    links: linkLabels
                )
            )
        }
    }

    // MARK: - Pure Optimistic Overlay Engine

    /// Applies every queued item's optimistic rules targeting `querySlug` on top
    /// of `base`. Because overlays are derived purely from the current queue,
    /// completing or discarding an item automatically removes its local patch.
    public func applyOptimisticOverlays(
        to querySlug: String,
        base: CmsQueryResult,
        activeParams: [String: CmsJSON]? = nil,
        timeZone: TimeZone = .current,
        cacheLookup: (String) -> [[String: CmsJSON]]
    ) -> CmsQueryResult {
        let relevant = items.filter { item in
            item.optimistic.contains { $0.targetQuery == querySlug }
        }
        guard !relevant.isEmpty else { return base }

        var rows = base.rows
        for item in relevant {
            Self.draw(item, idMap: idMap, on: querySlug, rows: &rows, activeParams: activeParams, timeZone: timeZone, cacheLookup: cacheLookup)
        }
        return CmsQueryResult(rows: rows, schema: base.schema)
    }

    /// What a change that is now in drew, as part of what is known: under its record's own number, and no longer
    /// marked as waiting. It holds until the server is read again. Without it the record would be gone for that
    /// moment, or for as long as a weak signal lets no read through.
    func settled(
        _ item: CmsOfflineQueueItem,
        in querySlug: String,
        base: CmsQueryResult,
        activeParams: [String: CmsJSON]? = nil,
        cacheLookup: (String) -> [[String: CmsJSON]]
    ) -> CmsQueryResult {
        var item = item
        if let tempId = item.tempId {
            guard let own = idMap[String(tempId)].flatMap(Self.intValue) else { return base }
            item.tempId = own
        }
        var rows = base.rows
        Self.draw(item, waiting: false, idMap: idMap, on: querySlug, rows: &rows, activeParams: activeParams, cacheLookup: cacheLookup)
        return CmsQueryResult(rows: rows, schema: base.schema)
    }

    private static func draw(
        _ item: CmsOfflineQueueItem,
        waiting: Bool = true,
        idMap: [String: CmsJSON],
        on querySlug: String,
        rows: inout [[String: CmsJSON]],
        activeParams: [String: CmsJSON]?,
        timeZone: TimeZone = .current,
        cacheLookup: (String) -> [[String: CmsJSON]]
    ) {
        // The record it was made on has its own number once the change that made the record is in. Under the
        // phone's number it would no longer be found, and a finished shift would look like a running one.
        var item = item
        item.params = rewriteLinkedParams(item.params, links: item.links, idMap: idMap)
        for rule in item.optimistic where rule.targetQuery == querySlug {
            let resolvedFields = resolveFields(rule, item: item, timeZone: timeZone, cacheLookup: cacheLookup)
            let matchValue = Self.matchValue(rule, item: item, resolvedFields: resolvedFields)
            func patch(_ i: Int, with fields: [String: CmsJSON]) {
                for (k, v) in fields {
                    if case .null = v { rows[i].removeValue(forKey: k) }
                    else { rows[i][k] = v }
                }
            }
            var newRow = resolvedFields
            if waiting {
                newRow["_offline_pending"] = .bool(true)
                newRow["_offline_queue_id"] = .string(item.id.uuidString)
                newRow["_offline_mutation"] = .string(item.mutationSlug)
            }
            switch rule.op {
            case .remove:
                guard let matchValue else { continue }
                let target = CmsCards.text(matchValue)
                rows.removeAll { row in
                    row[rule.matchColumn].map { CmsCards.text($0) } == target
                }
            case .patch:
                guard let matchValue else { continue }
                let target = CmsCards.text(matchValue)
                for i in rows.indices where rows[i][rule.matchColumn].map({ CmsCards.text($0) }) == target {
                    patch(i, with: resolvedFields)
                    if waiting { rows[i]["_offline_pending"] = .bool(true) }
                }
            case .upsert:
                if let matchValue {
                    let target = CmsCards.text(matchValue)
                    if let i = rows.firstIndex(where: { $0[rule.matchColumn].map { CmsCards.text($0) } == target }) {
                        patch(i, with: newRow)
                    } else if matchesScope(rule.scope, row: newRow, activeParams: activeParams) {
                        insertRow(newRow, into: &rows, order: rule.insertOrder)
                    }
                } else if matchesScope(rule.scope, row: newRow, activeParams: activeParams) {
                    insertRow(newRow, into: &rows, order: rule.insertOrder)
                }
            case .append:
                guard matchesScope(rule.scope, row: newRow, activeParams: activeParams) else { continue }
                insertRow(newRow, into: &rows, order: rule.insertOrder)
            }
        }
    }

    // MARK: - Helpers

    private func snapshot() -> CmsOfflineOutboxSnapshot {
        CmsOfflineOutboxSnapshot(items: items, idMap: idMap, nextTempId: nextTempId, errorLog: errorLog)
    }

    private func persist() {
        guard isKept else { return }
        CmsOfflineOutboxStore.save(snapshot(), scopeKey: scopeKey, baseDirectory: baseDirectory)
    }

    nonisolated static func isoString(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.string(from: date)
    }

    static func parseISO8601(_ raw: String, timeZone: TimeZone = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: trimmed) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: trimmed) { return d }
        if trimmed.count == 10 {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = timeZone
            df.dateFormat = "yyyy-MM-dd"
            return df.date(from: trimmed)
        }
        return nil
    }

    static func isTypedParam(_ json: CmsJSON) -> Bool {
        guard case .object(let o) = json else { return false }
        return o["type"]?.stringValue != nil && o["value"] != nil
    }

    static func unwrapScalar(_ json: CmsJSON?) -> CmsJSON? {
        guard let json else { return nil }
        if case .object(let o) = json, o["type"]?.stringValue != nil, let val = o["value"] {
            if case .null = val { return nil }
            return val
        }
        if case .null = json { return nil }
        return json
    }

    static func intValue(_ json: CmsJSON) -> Int? {
        switch json {
        case .number(let n) where n.isFinite && n == n.rounded(): return Int(n)
        case .string(let s): return Int(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    static func rewriteLinkedParams(
        _ params: [String: CmsJSON],
        links: [CmsActionOfflineLink],
        idMap: [String: CmsJSON]
    ) -> [String: CmsJSON] {
        guard !links.isEmpty, !idMap.isEmpty else { return params }
        var out = params
        for link in links {
            guard let raw = out[link.param],
                  let scalar = unwrapScalar(raw),
                  let tempInt = intValue(scalar),
                  let realVal = idMap[String(tempInt)] else { continue }
            if case .object(var wrapper) = raw, wrapper["type"]?.stringValue != nil {
                if case .string = wrapper["value"] {
                    wrapper["value"] = .string(CmsCards.text(realVal))
                } else {
                    wrapper["value"] = realVal
                }
                out[link.param] = .object(wrapper)
            } else if case .string = raw {
                out[link.param] = .string(CmsCards.text(realVal))
            } else {
                out[link.param] = realVal
            }
        }
        return out
    }

    static func extractPath(_ path: String, from root: CmsJSON?) -> CmsJSON? {
        guard var cursor = root else { return nil }
        for part in path.split(separator: ".").map(String.init) {
            if case .object(let o) = cursor, let next = o[part] {
                cursor = next
            } else {
                return nil
            }
        }
        if case .null = cursor { return nil }
        return cursor
    }

    private static func matchesScope(
        _ scope: CmsActionOfflineScope?,
        row: [String: CmsJSON],
        activeParams: [String: CmsJSON]?
    ) -> Bool {
        guard let scope, let activeParams, !activeParams.isEmpty else { return true }
        if let dateCol = scope.dateColumn, !dateCol.isEmpty,
           let rowDay = row[dateCol].map(CmsCards.text), !rowDay.isEmpty {
            let fromKey = scope.fromParam ?? "from"
            let toKey = scope.toParam ?? "to"
            if let fromVal = unwrapScalar(activeParams[fromKey]).map(CmsCards.text), !fromVal.isEmpty {
                let fromDay = String(fromVal.prefix(10))
                if rowDay < fromDay { return false }
            }
            if let toVal = unwrapScalar(activeParams[toKey]).map(CmsCards.text), !toVal.isEmpty {
                let toDay = String(toVal.prefix(10))
                if rowDay >= toDay { return false }
            }
        }
        if let filterCol = scope.filterColumn, let filterParam = scope.filterParam,
           !matchesMultiFilter(column: filterCol, param: filterParam, row: row, activeParams: activeParams) {
            return false
        }
        if let statusCol = scope.statusColumn, let statusParam = scope.statusParam,
           !matchesMultiFilter(column: statusCol, param: statusParam, row: row, activeParams: activeParams) {
            return false
        }
        return true
    }

    private static func matchesMultiFilter(
        column: String,
        param: String,
        row: [String: CmsJSON],
        activeParams: [String: CmsJSON]
    ) -> Bool {
        guard let raw = unwrapScalar(activeParams[param]) else { return true }
        let allowed: [String]
        switch raw {
        case .array(let arr):
            allowed = arr.map { CmsCards.text($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        case .string(let s):
            allowed = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        default:
            let single = CmsCards.text(raw).trimmingCharacters(in: .whitespaces)
            allowed = single.isEmpty ? [] : [single]
        }
        guard !allowed.isEmpty else { return true }
        guard let rowVal = row[column] else { return true }
        let text = CmsCards.text(rowVal).trimmingCharacters(in: .whitespaces)
        return allowed.contains(text)
    }

    private static func insertRow(
        _ newRow: [String: CmsJSON],
        into rows: inout [[String: CmsJSON]],
        order: CmsActionOfflineInsertOrder?
    ) {
        guard let order, !order.column.isEmpty,
              let newVal = newRow[order.column].map(CmsCards.text), !newVal.isEmpty else {
            rows.insert(newRow, at: 0)
            return
        }
        let ascending = order.direction == "asc"
        if let idx = rows.firstIndex(where: { row in
            guard let cur = row[order.column].map(CmsCards.text), !cur.isEmpty else { return false }
            return ascending ? newVal <= cur : newVal >= cur
        }) {
            rows.insert(newRow, at: idx)
        } else {
            rows.append(newRow)
        }
    }

    private static func resolveFields(
        _ rule: CmsActionOfflineOptimistic,
        item: CmsOfflineQueueItem,
        timeZone: TimeZone,
        cacheLookup: (String) -> [[String: CmsJSON]]
    ) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        var lookupMap: [String: CmsJSON] = [:]

        for lookup in rule.allLookups {
            guard let fromVal = unwrapScalar(item.params[lookup.fromParam]) else { continue }
            let wanted = CmsCards.text(fromVal)
            guard !wanted.isEmpty else { continue }
            let candidates = cacheLookup(lookup.query)
            guard let matched = candidates.first(where: { row in
                row[lookup.matchColumn].map { CmsCards.text($0) } == wanted
            }) else { continue }
            for (k, v) in matched {
                if !isBlankJSON(v) || lookupMap[k] == nil {
                    lookupMap[k] = v
                }
            }
            for (targetCol, sourceCol) in lookup.copy {
                if let v = matched[sourceCol], (!isBlankJSON(v) || out[targetCol] == nil) {
                    out[targetCol] = v
                    lookupMap[targetCol] = v
                }
            }
        }

        let nowIso = isoString(item.createdAt)
        for (key, rawVal) in rule.fields {
            if case .string(let tmpl) = rawVal {
                out[key] = resolveTemplateValue(tmpl, item: item, nowIso: nowIso, lookupMap: lookupMap, timeZone: timeZone)
            } else {
                out[key] = rawVal
            }
        }
        return out
    }

    private static func isBlankJSON(_ v: CmsJSON) -> Bool {
        switch v {
        case .null: return true
        case .string(let s): return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return false
        }
    }

    private static func unpaidBreakSeconds(from raw: CmsJSON?) -> TimeInterval {
        guard let scalar = unwrapScalar(raw) else { return 0 }
        let items: [CmsJSON]
        switch scalar {
        case .array(let arr):
            items = arr
        case .string(let s):
            guard let data = s.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(CmsJSON.self, from: data), // main-thread-ok: tiny breaks JSON string (<1 KB) for synchronous optimistic row projection
                  case .array(let arr) = decoded else { return 0 }
            items = arr
        default:
            return 0
        }
        var total: TimeInterval = 0
        for entry in items {
            guard case .object(let o) = entry else { continue }
            if o["is_paid_break"] == .bool(true) { continue }
            if let secs = o["total_break_time"]?.doubleValue, secs.isFinite, secs > 0 {
                total += secs
            } else if let str = o["total_break_time"]?.stringValue, let secs = Double(str), secs.isFinite, secs > 0 {
                total += secs
            }
        }
        return total
    }

    private static func netWorkedSeconds(args: [String], item: CmsOfflineQueueItem, timeZone: TimeZone) -> TimeInterval? {
        guard args.count >= 2,
              let startStr = unwrapScalar(item.params[args[0]]).map(CmsCards.text),
              let endStr = unwrapScalar(item.params[args[1]]).map(CmsCards.text),
              let start = parseISO8601(startStr, timeZone: timeZone),
              let end = parseISO8601(endStr, timeZone: timeZone) else { return nil }
        let unpaid = args.count >= 3 ? unpaidBreakSeconds(from: item.params[args[2]]) : 0
        return max(0, end.timeIntervalSince(start) - unpaid)
    }

    private static func formatDurationCompact(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int((seconds / 60.0).rounded()))
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60
        let m = mins % 60
        return m > 0 ? "\(h)h \(m)m" : "\(h)h"
    }

    private static func formatDurationHM(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int((seconds / 60.0).rounded()))
        return String(format: "%dh %02dm", mins / 60, mins % 60)
    }

    private static func formatDateValue(_ raw: CmsJSON?, spec: String, timeZone: TimeZone) -> String? {
        guard let str = raw.map(CmsCards.text), let date = parseISO8601(str, timeZone: timeZone) else { return nil }
        var fmt = spec.trimmingCharacters(in: .whitespaces)
        var upper = false
        var lower = false
        if fmt.hasSuffix(":upper") {
            upper = true
            fmt = String(fmt.dropLast(":upper".count))
        } else if fmt.hasSuffix(":lower") {
            lower = true
            fmt = String(fmt.dropLast(":lower".count))
        }
        guard !fmt.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = fmt
        let rendered = df.string(from: date)
        if upper { return rendered.uppercased() }
        if lower { return rendered.lowercased() }
        return rendered
    }

    private static func resolveRef(_ ref: String, item: CmsOfflineQueueItem, nowIso: String, lookupMap: [String: CmsJSON]) -> CmsJSON? {
        let trimmed = ref.trimmingCharacters(in: .whitespaces)
        if trimmed == "tempId", let tid = item.tempId { return .number(Double(tid)) }
        if trimmed == "now" { return .string(nowIso) }
        if trimmed.hasPrefix("lookup.") {
            let col = String(trimmed.dropFirst("lookup.".count))
            return lookupMap[col]
        }
        return unwrapScalar(item.params[trimmed])
    }

    private static func evaluateExpression(
        _ rawExpr: String,
        item: CmsOfflineQueueItem,
        nowIso: String,
        lookupMap: [String: CmsJSON],
        timeZone: TimeZone
    ) -> CmsJSON? {
        let expr = rawExpr.trimmingCharacters(in: .whitespaces)
        if expr == "tempId" {
            return item.tempId.map { .number(Double($0)) }
        }
        if expr == "now" {
            return .string(nowIso)
        }
        if expr.hasSuffix(")"), let openIdx = expr.firstIndex(of: "(") {
            let fnName = String(expr[..<openIdx]).trimmingCharacters(in: .whitespaces)
            let inside = String(expr[expr.index(after: openIdx)..<expr.index(before: expr.endIndex)])
            switch fnName {
            case "hours":
                let args = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                guard let secs = netWorkedSeconds(args: args, item: item, timeZone: timeZone) else { return .number(0) }
                return .number(((secs / 3600.0) * 100.0).rounded() / 100.0)
            case "duration":
                let args = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                guard let secs = netWorkedSeconds(args: args, item: item, timeZone: timeZone) else { return .string("") }
                return .string(formatDurationCompact(secs))
            case "durationHM":
                let args = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                guard let secs = netWorkedSeconds(args: args, item: item, timeZone: timeZone) else { return .string("") }
                return .string(formatDurationHM(secs))
            case "ifFuture":
                let args = inside.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                guard args.count == 3 else { return nil }
                if let raw = resolveRef(args[0], item: item, nowIso: nowIso, lookupMap: lookupMap),
                   let date = parseISO8601(CmsCards.text(raw), timeZone: timeZone),
                   date > item.createdAt {
                    return .string(args[1])
                }
                return .string(args[2])
            case "str":
                let ref = inside.trimmingCharacters(in: .whitespaces)
                guard let v = resolveRef(ref, item: item, nowIso: nowIso, lookupMap: lookupMap) else { return .string("") }
                return .string(CmsCards.text(v))
            case "join":
                let parts = inside.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 2 else { return .string("") }
                let sep = parts[0]
                let values = parts.dropFirst().compactMap { ref -> String? in
                    guard let v = resolveRef(ref, item: item, nowIso: nowIso, lookupMap: lookupMap) else { return nil }
                    let s = CmsCards.text(v).trimmingCharacters(in: .whitespacesAndNewlines)
                    return s.isEmpty ? nil : s
                }
                return .string(values.joined(separator: sep))
            default:
                break
            }
        }
        if let pipeIdx = expr.firstIndex(of: "|") {
            let ref = String(expr[..<pipeIdx])
            let fmt = String(expr[expr.index(after: pipeIdx)...])
            let raw = resolveRef(ref, item: item, nowIso: nowIso, lookupMap: lookupMap)
            return .string(formatDateValue(raw, spec: fmt, timeZone: timeZone) ?? "")
        }
        if expr.hasPrefix("lookup.") {
            let col = String(expr.dropFirst("lookup.".count))
            return lookupMap[col] ?? .string("")
        }
        return unwrapScalar(item.params[expr]) ?? .string("")
    }

    private static func resolveTemplateValue(
        _ template: String,
        item: CmsOfflineQueueItem,
        nowIso: String,
        lookupMap: [String: CmsJSON],
        timeZone: TimeZone
    ) -> CmsJSON {
        if template.hasPrefix("{"), template.hasSuffix("}"),
           !template.dropFirst().dropLast().contains("{") && !template.dropFirst().dropLast().contains("}") {
            let expr = String(template.dropFirst().dropLast())
            if let evaluated = evaluateExpression(expr, item: item, nowIso: nowIso, lookupMap: lookupMap, timeZone: timeZone) {
                return evaluated
            }
            return .string("")
        }
        guard template.contains("{") else { return .string(template) }
        var out = ""
        var i = template.startIndex
        while i < template.endIndex {
            if template[i] == "{", let close = template[template.index(after: i)...].firstIndex(of: "}") {
                let expr = String(template[template.index(after: i)..<close])
                if let val = evaluateExpression(expr, item: item, nowIso: nowIso, lookupMap: lookupMap, timeZone: timeZone) {
                    out += CmsCards.text(val)
                }
                i = template.index(after: close)
            } else {
                out.append(template[i])
                i = template.index(after: i)
            }
        }
        return .string(out)
    }

    private static func matchValue(
        _ rule: CmsActionOfflineOptimistic,
        item: CmsOfflineQueueItem,
        resolvedFields: [String: CmsJSON]
    ) -> CmsJSON? {
        if let paramVal = unwrapScalar(item.params[rule.matchParam]) {
            return paramVal
        }
        if let fieldVal = resolvedFields[rule.matchColumn], !(fieldVal == .null) {
            return fieldVal
        }
        if let tid = item.tempId {
            return .number(Double(tid))
        }
        return nil
    }
}

// MARK: - Subtle Circular Offline Indicator & Pending Sync Sheet

/// Compact circular offline/sync indicator button designed to sit beside a
/// hero header's circular accessory (e.g. the Profile button) or inside a
/// navigation bar's trailing toolbar without shifting page layout.
public struct CmsOfflineStatusButton: View {
    @ObservedObject var runtime: CmsRuntime
    @ObservedObject var connectivity: CmsConnectivityMonitor
    @ObservedObject var outbox: CmsOfflineOutbox
    var size: CGFloat = 34
    var foreground: Color? = nil
    var surfaceFill: Color? = nil

    public init(
        runtime: CmsRuntime,
        connectivity: CmsConnectivityMonitor,
        outbox: CmsOfflineOutbox,
        size: CGFloat = 34,
        foreground: Color? = nil,
        surfaceFill: Color? = nil
    ) {
        self.runtime = runtime
        self.connectivity = connectivity
        self.outbox = outbox
        self.size = size
        self.foreground = foreground
        self.surfaceFill = surfaceFill
    }

    private var hasErrors: Bool {
        outbox.failedCount > 0 || outbox.unresolvedErrorCount > 0
    }

    private var shouldShow: Bool {
        !connectivity.isOnline || outbox.pendingCount > 0 || hasErrors
    }

    private var iconName: String {
        if hasErrors { return "exclamationmark.triangle.fill" }
        if !connectivity.isOnline { return "wifi.slash" }
        return "arrow.triangle.2.circlepath"
    }

    private var badgeCount: Int {
        if outbox.failedCount > 0 { return outbox.failedCount }
        if outbox.unresolvedErrorCount > 0 { return outbox.unresolvedErrorCount }
        return outbox.pendingCount
    }

    private var accessibilityText: String {
        if hasErrors {
            let count = max(outbox.failedCount, outbox.unresolvedErrorCount)
            return "\(count) offline sync errors need attention"
        }
        if !connectivity.isOnline {
            return outbox.pendingCount > 0
                ? "Offline, \(outbox.pendingCount) changes waiting to sync"
                : "Offline, showing saved data"
        }
        return "Syncing \(outbox.pendingCount) changes"
    }

    private var iconForeground: Color {
        hasErrors ? runtime.theme.error : (foreground ?? runtime.theme.textPrimary)
    }

    private var circleFill: Color {
        hasErrors ? runtime.theme.error.opacity(0.18) : (surfaceFill ?? runtime.theme.surfaceMuted)
    }

    private var badgeFill: Color {
        hasErrors ? runtime.theme.error : runtime.theme.primary
    }

    public var body: some View {
        if shouldShow {
            Button {
                runtime.showOfflineQueueSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        Circle().fill(circleFill)
                        Image(systemName: iconName)
                            .font(.system(size: size * 0.44, weight: .semibold))
                            .foregroundStyle(iconForeground)
                    }
                    .frame(width: size, height: size)

                    if badgeCount > 0 {
                        Text(badgeCount > 9 ? "9+" : "\(badgeCount)")
                            .font(runtime.theme.font(exactly: 10, weight: .bold))
                            .foregroundStyle(runtime.theme.primaryContrast)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(badgeFill))
                            .offset(x: 4, y: -4)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText)
            .cmsInspectorID("Cms.offline.indicator")
            .transition(.scale(scale: 0.8).combined(with: .opacity))
            .animation(.snappy(duration: 0.2), value: shouldShow)
        }
    }
}

/// Hosts the offline sync queue sheet at the `CmsAppView` level, flushes
/// pending disk snapshot writes immediately when the app backgrounds, and tries
/// a failed connection again when it comes back, without adding any top banner
/// strip or altering page geometry.
struct CmsOfflineBannerModifier: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    @ObservedObject var connectivity: CmsConnectivityMonitor
    @ObservedObject var outbox: CmsOfflineOutbox
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    runtime.tryAgain()
                } else if let session = runtime.client.launchSession {
                    Task { await session.snapshots.flush() }
                }
            }
            .cmsSheet(isPresented: $runtime.showOfflineQueueSheet, size: .form) {
                CmsOfflineQueueSheet(runtime: runtime, connectivity: connectivity, outbox: outbox)
            }
    }
}

private struct CmsOfflineQueueSheet: View {
    @ObservedObject var runtime: CmsRuntime
    @ObservedObject var connectivity: CmsConnectivityMonitor
    @ObservedObject var outbox: CmsOfflineOutbox
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: connectivity.isOnline ? "wifi" : "wifi.slash")
                            .foregroundStyle(connectivity.isOnline ? runtime.theme.primary : runtime.theme.textSecondary)
                        Text(connectivity.isOnline
                             ? "Connected — queued changes sync automatically."
                             : "Offline — saved on this device until signal returns.")
                            .font(runtime.theme.words(.footnote))
                            .foregroundStyle(runtime.theme.textSecondary)
                    }
                }

                if outbox.items.isEmpty && outbox.errorLog.isEmpty {
                    Section {
                        Text("All changes are synced.")
                            .font(runtime.theme.words(.subheadline))
                            .foregroundStyle(runtime.theme.textSecondary)
                    }
                }

                if !outbox.items.isEmpty {
                    Section("Pending changes (\(outbox.items.count))") {
                        ForEach(outbox.items) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.displayName)
                                        .font(runtime.theme.words(.subheadline))
                                        .foregroundStyle(runtime.theme.textPrimary)
                                    Spacer()
                                    Text(item.createdAt, style: .time)
                                        .font(runtime.theme.words(.caption))
                                        .foregroundStyle(runtime.theme.textSecondary)
                                }
                                if let message = item.status.failureMessage {
                                    Text(message)
                                        .font(runtime.theme.words(.caption))
                                        .foregroundStyle(runtime.theme.error)
                                    HStack(spacing: 12) {
                                        Button("Retry") {
                                            outbox.retryItem(item.id)
                                            Task { await runtime.drainOfflineOutbox() }
                                        }
                                        .font(runtime.theme.words(.caption))
                                        if let logged = outbox.latestError(forQueueItemId: item.id) {
                                            NavigationLink("Advanced") {
                                                CmsOfflineDiagnosticsView(entry: logged, runtime: runtime)
                                            }
                                            .font(runtime.theme.words(.caption))
                                            .fixedSize()
                                        }
                                        Button("Discard", role: .destructive) {
                                            runtime.discardOfflineOutboxItem(item.id)
                                        }
                                        .font(runtime.theme.words(.caption))
                                    }
                                    // Without a style of its own, a tap anywhere on a list's row presses every button in it: Retry discarded the save too.
                                    .buttonStyle(.borderless)
                                } else {
                                    Text(outbox.isSyncing ? "Syncing…" : "Waiting for connection")
                                        .font(runtime.theme.words(.caption))
                                        .foregroundStyle(runtime.theme.textSecondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if !outbox.errorLog.isEmpty {
                    Section {
                        ForEach(outbox.errorLog) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text(entry.displayName)
                                        .font(runtime.theme.words(.subheadline))
                                        .foregroundStyle(runtime.theme.textPrimary)
                                    Text(entry.phase.label)
                                        .font(runtime.theme.font(exactly: 11, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(runtime.theme.surfaceMuted))
                                        .foregroundStyle(runtime.theme.textSecondary)
                                    if entry.resolved {
                                        Text("Resolved")
                                            .font(runtime.theme.font(exactly: 11, weight: .medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(runtime.theme.primary.opacity(0.14)))
                                            .foregroundStyle(runtime.theme.primary)
                                    }
                                    Spacer()
                                    Text(entry.occurredAt, style: .time)
                                        .font(runtime.theme.words(.caption))
                                        .foregroundStyle(runtime.theme.textSecondary)
                                }
                                Text(entry.summary)
                                    .font(runtime.theme.words(.caption))
                                    .foregroundStyle(entry.resolved ? runtime.theme.textSecondary : runtime.theme.error)
                                NavigationLink {
                                    CmsOfflineDiagnosticsView(entry: entry, runtime: runtime)
                                } label: {
                                    Label("Advanced", systemImage: "wrench.and.screwdriver")
                                        .font(runtime.theme.words(.caption))
                                        .foregroundStyle(runtime.theme.primary)
                                }
                                .cmsInspectorID("Cms.offline.error.advanced")
                            }
                            .padding(.vertical, 2)
                            .swipeActions(edge: .trailing) {
                                Button("Remove", role: .destructive) {
                                    outbox.dismissError(entry.id)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Sync errors (\(outbox.errorLog.count))")
                            Spacer()
                            Button("Clear") {
                                outbox.clearErrorLog()
                            }
                            .font(runtime.theme.words(.caption))
                            .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("Offline sync")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear { runtime.tryAgain() }
            .toolbar {
                if connectivity.isOnline, !outbox.items.isEmpty {
                    ToolbarItem(placement: .automatic) {
                        Button("Sync now") {
                            outbox.retryAllFailed()
                            Task { await runtime.drainOfflineOutbox() }
                        }
                        .disabled(outbox.isSyncing)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct CmsOfflineDiagnosticsView: View {
    let entry: CmsOfflineSyncError
    @ObservedObject var runtime: CmsRuntime
    @State private var copied = false

    private var diag: CmsOfflineErrorDiagnostics { entry.diagnostics }

    var body: some View {
        List {
            Section("Overview") {
                diagRow("Action", "\(entry.displayName) (\(entry.mutationSlug))")
                diagRow("Phase", entry.phase.label)
                diagRow("Status", entry.resolved ? "Resolved on later sync" : "Unresolved")
                diagRow("Time", CmsOfflineOutbox.isoString(entry.occurredAt))
                diagRow("Attempt", "\(entry.attempt)")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Message")
                        .font(runtime.theme.words(.caption))
                        .foregroundStyle(runtime.theme.textSecondary)
                    Text(entry.summary)
                        .font(runtime.theme.words(.subheadline))
                        .foregroundStyle(runtime.theme.error)
                        .textSelection(.enabled)
                }
            }

            Section("Technical details") {
                if let domain = diag.errorDomain, !domain.isEmpty {
                    diagRow("Domain", domain)
                }
                if let code = diag.errorCode, !code.isEmpty {
                    diagRow("Code", code)
                }
                if let status = diag.httpStatus {
                    diagRow("HTTP status", "\(status)")
                }
                if let step = diag.operationStep, !step.isEmpty {
                    diagRow("Failing step", step)
                }
                if let raw = diag.rawDetail, !raw.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Detail")
                            .font(runtime.theme.words(.caption))
                            .foregroundStyle(runtime.theme.textSecondary)
                        Text(raw)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(runtime.theme.textPrimary)
                            .textSelection(.enabled)
                    }
                }
            }

            Section("Sync & network state") {
                diagRow("Connectivity", diag.isOnlineAtFailure ? "Online" : "Offline")
                diagRow("Reconnects", "\(diag.reconnectCount)")
                diagRow("Queue depth", "\(diag.pendingQueueDepth)")
                if let tempId = diag.tempId {
                    diagRow("Temp ID", "\(tempId)")
                }
                if !diag.links.isEmpty {
                    diagRow("Linked params", diag.links.joined(separator: ", "))
                }
            }

            if !diag.paramSummary.isEmpty {
                Section("Request parameters (redacted)") {
                    ForEach(diag.paramSummary.keys.sorted(), id: \.self) { key in
                        diagRow(key, diag.paramSummary[key] ?? "", monospaced: true)
                    }
                }
            }

            Section {
                Button {
                    let report = diag.formattedReport(for: entry)
                    #if canImport(UIKit)
                    UIPasteboard.general.string = report
                    #elseif canImport(AppKit)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    #endif
                    copied = true
                } label: {
                    Label(copied ? "Diagnostics copied" : "Copy diagnostic report",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
        }
        .navigationTitle("Diagnostics")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    private func diagRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(runtime.theme.words(.caption))
                .foregroundStyle(runtime.theme.textSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .ripul(.caption))
                .foregroundStyle(runtime.theme.textPrimary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
