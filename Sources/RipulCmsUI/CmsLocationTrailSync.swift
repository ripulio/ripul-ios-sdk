import Foundation
import OSLog
import SwiftUI
#if os(iOS)
import CoreLocation
#if !targetEnvironment(macCatalyst)
import CoreMotion
#endif
#endif

private let cmsTrailLog = Logger(subsystem: "io.ripul.sdk", category: "locationTrail")

// MARK: - Data Model

/// A single recorded coordinate on a generic CMS location trail.
public struct CmsLocationTrailPoint: Codable, Equatable, Sendable {
    public var lat: Double
    public var lng: Double
    public var timestamp: Date
    public var accuracy: Double
    public var inferred: Bool

    public init(lat: Double, lng: Double, timestamp: Date, accuracy: Double = 0, inferred: Bool = false) {
        self.lat = lat
        self.lng = lng
        self.timestamp = timestamp
        self.accuracy = accuracy
        self.inferred = inferred
    }

    var cmsJSON: CmsJSON {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return .object([
            "lat": .number(lat),
            "lng": .number(lng),
            "timestamp": .string(iso.string(from: timestamp)),
            "accuracy": .number(accuracy),
            "inferred": .bool(inferred),
        ])
    }
}

/// Time-boundary summary of a recorded location trail. Measures duration from
/// first-to-last timestamp rather than point density so motion-paused stationary
/// segments report accurate dwell spans.
public struct CmsLocationTrailSummary: Equatable, Sendable {
    public var durationSeconds: TimeInterval
    public var distanceMeters: Double
    public var measuredCount: Int
    public var inferredCount: Int
    /// True when the trail has only 1 point, or any consecutive gap is at least 1 hour (3600s).
    public var partiallyTracked: Bool

    public var totalCount: Int { measuredCount + inferredCount }
    public var hasPoints: Bool { totalCount > 0 }

    public var formattedDuration: String? {
        guard durationSeconds > 0 else { return nil }
        let totalMinutes = Int((durationSeconds / 60).rounded())
        if totalMinutes < 1 { return "< 1m" }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 { return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h" }
        return "\(mins)m"
    }

    public var formattedDistance: String {
        guard distanceMeters.isFinite, distanceMeters > 0 else { return "0 m" }
        if distanceMeters < 1000 { return "\(Int(distanceMeters.rounded())) m" }
        if distanceMeters >= 10_000 { return String(format: "%.1f km", distanceMeters / 1000) }
        return String(format: "%.2f km", distanceMeters / 1000)
    }

    public static func compute(_ points: [CmsLocationTrailPoint], partialGapSeconds: TimeInterval = 3600) -> CmsLocationTrailSummary {
        guard !points.isEmpty else {
            return CmsLocationTrailSummary(durationSeconds: 0, distanceMeters: 0, measuredCount: 0, inferredCount: 0, partiallyTracked: false)
        }
        var minTs = points[0].timestamp
        var maxTs = points[0].timestamp
        var distance = 0.0
        var measured = 0
        var inferred = 0
        var partial = points.count == 1
        for idx in points.indices {
            let p = points[idx]
            if p.timestamp < minTs { minTs = p.timestamp }
            if p.timestamp > maxTs { maxTs = p.timestamp }
            if p.inferred { inferred += 1 } else { measured += 1 }
            if idx > 0 {
                distance += Self.haversineMeters(points[idx - 1], p)
                if p.timestamp.timeIntervalSince(points[idx - 1].timestamp) >= partialGapSeconds {
                    partial = true
                }
            }
        }
        return CmsLocationTrailSummary(
            durationSeconds: max(0, maxTs.timeIntervalSince(minTs)),
            distanceMeters: distance,
            measuredCount: measured,
            inferredCount: inferred,
            partiallyTracked: partial
        )
    }

    static func haversineMeters(_ a: CmsLocationTrailPoint, _ b: CmsLocationTrailPoint) -> Double {
        let r = 6_371_000.0
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLng = (b.lng - a.lng) * .pi / 180
        let sinLat = sin(dLat / 2)
        let sinLng = sin(dLng / 2)
        let h = sinLat * sinLat + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sinLng * sinLng
        return 2 * r * asin(min(1, sqrt(max(0, h))))
    }
}

// MARK: - Pluggable Trail Upload Sink

/// Declarative remote upload destination for sealed location trails (`action.after.locationTrail.upload`).
public struct CmsLocationTrailUploadConfig: Equatable, Sendable {
    public var kind: String
    public var parentCollection: String
    public var parentIdField: String
    public var collection: String
    public var idField: String
    public var pointsField: String
    /// `"anonymous"` (default) or `"customToken"` when authenticated backend tokens are enabled.
    public var auth: String
    /// Optional per-bundle service settings (e.g. Firebase apps); if empty, inherits `portalConfig.notifications.service.apps` or `portalConfig.analytics.apps`.
    public var apps: [[String: String]]

    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue,
              let kind = o.string("kind")?.lowercased(), !kind.isEmpty else { return nil }
        self.kind = kind
        self.parentCollection = o.string("parentCollection").flatMap { $0.isEmpty ? nil : $0 } ?? "users"
        self.parentIdField = o.string("parentIdField").flatMap { $0.isEmpty ? nil : $0 } ?? "user_id"
        self.collection = o.string("collection").flatMap { $0.isEmpty ? nil : $0 } ?? "track_hours"
        self.idField = o.string("idField").flatMap { $0.isEmpty ? nil : $0 } ?? "track_hour_id"
        self.pointsField = o.string("pointsField").flatMap { $0.isEmpty ? nil : $0 } ?? "data"
        self.auth = o.string("auth").flatMap { $0.isEmpty ? nil : $0 } ?? "anonymous"
        self.apps = (o["apps"]?.arrayValue ?? []).compactMap { $0.objectValue?.compactMapValues(\.stringValue) }
    }

    public func settings(for bundle: String?) -> [String: String]? {
        guard let bundle, !bundle.isEmpty else { return nil }
        return apps.first { $0["bundle"] == bundle }
    }
}

/// Pluggable sink for uploading and fetching sealed CMS location trails (e.g. `RipulFirebaseTrails` for Firestore).
@MainActor
public protocol CmsLocationTrailSink: AnyObject {
    var kind: String { get }
    func upload(recordKey: String, account: String, points: [CmsLocationTrailPoint],
                config: CmsLocationTrailUploadConfig, serviceSettings: [String: String]) async throws
    func fetch(recordKey: String, account: String,
               config: CmsLocationTrailUploadConfig, serviceSettings: [String: String]) async throws -> [CmsLocationTrailPoint]
}

public extension CmsLocationTrailSink {
    func fetch(recordKey: String, account: String,
               config: CmsLocationTrailUploadConfig, serviceSettings: [String: String]) async throws -> [CmsLocationTrailPoint] {
        []
    }
}

/// Registers optional location trail upload/fetch sinks linked into the app binary.
@MainActor
public enum CmsLocationTrails {
    public private(set) static var sinks: [any CmsLocationTrailSink] = []

    public static func start(sinks: [any CmsLocationTrailSink]) {
        self.sinks = sinks
    }

    static func serviceSettings(for config: CmsLocationTrailUploadConfig, runtime: CmsRuntime) -> [String: String]? {
        let bundle = Bundle.main.bundleIdentifier
        return config.settings(for: bundle)
            ?? CmsSiteNotifications(runtime.notifications.value)?.service?.settings(for: bundle)
            ?? CmsSiteAnalytics(runtime.analytics.value)?.providers(for: bundle)?["firebase"]?.compactMapValues(\.stringValue)
    }

    /// Fetch a previously uploaded trail from the matching registered sink, or `[]` when unavailable.
    static func fetch(recordKey: String, config: CmsLocationTrailUploadConfig, runtime: CmsRuntime) async -> [CmsLocationTrailPoint] {
        guard !recordKey.isEmpty,
              let account = runtime.person, !account.isEmpty,
              let sink = sinks.first(where: { $0.kind.lowercased() == config.kind }),
              let settings = serviceSettings(for: config, runtime: runtime), !settings.isEmpty else {
            return []
        }
        do {
            return try await sink.fetch(recordKey: recordKey, account: account, config: config, serviceSettings: settings)
        } catch {
            cmsTrailLog.error("[CMS trail] fetch failed for \(recordKey, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
    }
}

// MARK: - Declarative Spec

/// Declarative location-trail tracking policy attached to a mutation's
/// `action.after.locationTrail`. While the watched query's first row is in one
/// of `activeStates`, the device records a battery-aware GPS trail (using Core
/// Motion stationary pausing) and publishes it to `hostQuery`. When the row
/// moves into `endedStates`, the trail is unconditionally sealed at the stop
/// timestamp and published to `hostQuery` so a `trailMap` block on the review
/// screen displays the complete route immediately.
public struct CmsLocationTrailSpec: Equatable, Sendable {
    public var query: String
    public var key: String
    public var stateColumn: String
    public var activeStates: [String]
    public var endedStates: [String]
    public var hostQuery: String
    public var setting: String
    public var stationaryPauseSeconds: TimeInterval
    public var inferredCadenceSeconds: TimeInterval
    public var maxAccuracyMeters: Double
    /// How long after the record starts the phone may ask for its location: once the countdown that starts it has gone.
    public var askAfter: TimeInterval = 0
    /// Optional remote upload sink config executed when the trail seals.
    public var upload: CmsLocationTrailUploadConfig?

    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue,
              let query = o.string("query"), !query.isEmpty else { return nil }
        self.query = query
        self.key = o.string("key").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
        self.stateColumn = o.string("stateColumn").flatMap { $0.isEmpty ? nil : $0 } ?? "state"
        let active = (o["activeStates"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty }
        self.activeStates = active.isEmpty ? ["Started", "Break"] : active
        let ended = (o["endedStates"]?.arrayValue ?? []).compactMap(\.stringValue).filter { !$0.isEmpty }
        self.endedStates = ended.isEmpty ? ["Ended"] : ended
        let rawHost = o.string("hostQuery").flatMap { $0.isEmpty ? nil : $0 } ?? "host:location_trail"
        self.hostQuery = rawHost.hasPrefix("host:") ? rawHost : "host:\(rawHost)"
        self.setting = o.string("setting").flatMap { $0.isEmpty ? nil : $0 } ?? "location_tracking"
        let pause = o.double("stationaryPauseSeconds") ?? 90
        self.stationaryPauseSeconds = max(15, min(600, pause))
        let cadence = o.double("inferredCadenceSeconds") ?? 600
        self.inferredCadenceSeconds = max(60, min(3600, cadence))
        let maxAcc = o.double("maxAccuracyMeters") ?? 150
        self.maxAccuracyMeters = max(10, min(1000, maxAcc))
        self.upload = CmsLocationTrailUploadConfig(o["upload"])
    }

    static func all(_ mutations: [String: CmsMutationDef]) -> [CmsLocationTrailSpec] {
        var seen = Set<String>()
        return mutations.keys.sorted().compactMap { slug in
            guard let after = mutations[slug]?.action?.after?.objectValue,
                  var spec = CmsLocationTrailSpec(after["locationTrail"]),
                  seen.insert(spec.query).inserted else { return nil }
            if let count = after.double("countdown"), count >= 1 { spec.askAfter = min(10, count) + 1 }
            return spec
        }
    }

    func recordKey(_ row: [String: CmsJSON]) -> String? {
        switch row[key] {
        case .string(let s)?: return s.isEmpty ? nil : s
        case .number(let n)?: return n == n.rounded() ? String(Int64(n)) : String(n)
        default: return nil
        }
    }

    func stateValue(_ row: [String: CmsJSON]) -> String {
        row[stateColumn]?.stringValue ?? ""
    }
}

// MARK: - Pure Motion-Gated Recorder Engine

/// Pure state machine for GPS trail recording, motion-gated battery pause,
/// stationary backfill, and unconditional stop-time sealing.
public struct CmsLocationTrailRecorder: Equatable, Sendable {
    public enum MotionDecision: Equatable, Sendable {
        case none
        case pauseGPS
        case resumeGPS
    }

    public let recordKey: String
    public let stationaryPauseSeconds: TimeInterval
    public let inferredCadenceSeconds: TimeInterval
    public let maxAccuracyMeters: Double
    public private(set) var points: [CmsLocationTrailPoint] = []
    public private(set) var stationarySince: Date?
    public private(set) var pausedSince: Date?
    public private(set) var lastInferredAt: Date?
    public private(set) var sealed: Bool = false

    public init(
        recordKey: String,
        existingPoints: [CmsLocationTrailPoint] = [],
        stationaryPauseSeconds: TimeInterval = 90,
        inferredCadenceSeconds: TimeInterval = 600,
        maxAccuracyMeters: Double = 150
    ) {
        self.recordKey = recordKey
        self.points = existingPoints
        self.stationaryPauseSeconds = stationaryPauseSeconds
        self.inferredCadenceSeconds = inferredCadenceSeconds
        self.maxAccuracyMeters = maxAccuracyMeters
    }

    @discardableResult
    public mutating func recordFix(lat: Double, lng: Double, accuracy: Double, at timestamp: Date) -> Bool {
        guard !sealed,
              lat.isFinite, lng.isFinite,
              (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lng),
              accuracy.isFinite, accuracy >= 0, accuracy <= maxAccuracyMeters else {
            return false
        }
        if pausedSince != nil {
            flushStationaryBackfill(until: timestamp)
            pausedSince = nil
            stationarySince = nil
            lastInferredAt = nil
        }
        let candidate = CmsLocationTrailPoint(lat: lat, lng: lng, timestamp: timestamp, accuracy: accuracy, inferred: false)
        if let last = points.last {
            let moved = CmsLocationTrailSummary.haversineMeters(last, candidate)
            let dt = timestamp.timeIntervalSince(last.timestamp)
            if moved < 5.0 && dt >= 0 && dt < 10.0 {
                return false
            }
        }
        points.append(candidate)
        return true
    }

    /// Motion-gated GPS pause: confirmed stationary for `stationaryPauseSeconds`
    /// powers down continuous GPS; subsequent movement backfills inferred points
    /// across the stationary gap and resumes GPS.
    public mutating func handleMotion(stationary: Bool, at timestamp: Date) -> MotionDecision {
        guard !sealed else { return .none }
        if stationary {
            if stationarySince == nil {
                stationarySince = timestamp
            }
            if pausedSince == nil, let since = stationarySince,
               timestamp.timeIntervalSince(since) >= stationaryPauseSeconds {
                pausedSince = timestamp
                lastInferredAt = timestamp
                return .pauseGPS
            }
            return .none
        } else {
            stationarySince = nil
            if pausedSince != nil {
                flushStationaryBackfill(until: timestamp)
                pausedSince = nil
                lastInferredAt = nil
                return .resumeGPS
            }
            return .none
        }
    }

    public mutating func flushStationaryBackfill(until end: Date) {
        guard let paused = pausedSince, let anchor = points.last else { return }
        var cursor = max(lastInferredAt ?? paused, anchor.timestamp).addingTimeInterval(inferredCadenceSeconds)
        var added = 0
        while cursor < end && added < 144 {
            points.append(CmsLocationTrailPoint(
                lat: anchor.lat,
                lng: anchor.lng,
                timestamp: cursor,
                accuracy: anchor.accuracy,
                inferred: true
            ))
            lastInferredAt = cursor
            cursor = cursor.addingTimeInterval(inferredCadenceSeconds)
            added += 1
        }
    }

    /// Merges points restored asynchronously from disk into an active recorder
    /// without losing live fixes captured while the disk load was in flight.
    public mutating func mergeRestored(_ restored: [CmsLocationTrailPoint]) {
        guard !restored.isEmpty else { return }
        var combined = restored + points
        combined.sort { $0.timestamp < $1.timestamp }
        var deduped: [CmsLocationTrailPoint] = []
        deduped.reserveCapacity(combined.count)
        for p in combined {
            if let last = deduped.last,
               abs(last.timestamp.timeIntervalSince(p.timestamp)) < 0.001,
               abs(last.lat - p.lat) < 1e-7,
               abs(last.lng - p.lng) < 1e-7 {
                continue
            }
            deduped.append(p)
        }
        points = deduped
    }

    /// Runs stationary backfill and unconditionally appends a terminal seal point
    /// at `end` so short or fully-stationary records never collapse to one fix.
    @discardableResult
    public mutating func sealAndStop(at end: Date) -> [CmsLocationTrailPoint] {
        if sealed { return points }
        if pausedSince != nil {
            flushStationaryBackfill(until: end)
            pausedSince = nil
            stationarySince = nil
            lastInferredAt = nil
        }
        if let last = points.last, points.count == 1 || end.timeIntervalSince(last.timestamp) >= 1.0 {
            let terminal = end >= last.timestamp ? end : last.timestamp.addingTimeInterval(1)
            points.append(CmsLocationTrailPoint(
                lat: last.lat,
                lng: last.lng,
                timestamp: terminal,
                accuracy: last.accuracy,
                inferred: true
            ))
        }
        sealed = true
        return points
    }
}

// MARK: - Persistence Store

enum CmsLocationTrailStore {
    private static let ioQueue = DispatchQueue(label: "io.ripul.cms.locationTrail.store", qos: .utility)

    private nonisolated static func fileURL(siteId: String, recordKey: String, baseDirectory: URL? = nil) -> URL {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            root = appSupport.appendingPathComponent("RipulCmsTrails", isDirectory: true)
        }
        return root
            .appendingPathComponent(sanitize(siteId), isDirectory: true)
            .appendingPathComponent("\(sanitize(recordKey)).json", isDirectory: false)
    }

    /// Fire-and-forget serialised background write off the main thread.
    static func save(_ points: [CmsLocationTrailPoint], siteId: String, recordKey: String, baseDirectory: URL? = nil) {
        ioQueue.async {
            writePoints(points, siteId: siteId, recordKey: recordKey, baseDirectory: baseDirectory)
        }
    }

    /// Async background write for deterministic persistence checks and tests.
    static func saveAndWait(_ points: [CmsLocationTrailPoint], siteId: String, recordKey: String, baseDirectory: URL? = nil) async {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                writePoints(points, siteId: siteId, recordKey: recordKey, baseDirectory: baseDirectory)
                continuation.resume()
            }
        }
    }

    /// Async background read off the main thread.
    static func load(siteId: String, recordKey: String, baseDirectory: URL? = nil) async -> [CmsLocationTrailPoint] {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let url = fileURL(siteId: siteId, recordKey: recordKey, baseDirectory: baseDirectory)
                guard let data = try? Data(contentsOf: url) else {
                    continuation.resume(returning: [])
                    return
                }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                continuation.resume(returning: (try? decoder.decode([CmsLocationTrailPoint].self, from: data)) ?? [])
            }
        }
    }

    private nonisolated static func writePoints(_ points: [CmsLocationTrailPoint], siteId: String, recordKey: String, baseDirectory: URL?) {
        let url = fileURL(siteId: siteId, recordKey: recordKey, baseDirectory: baseDirectory)
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(points)
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal persistence failure; keep in-memory points intact.
        }
    }

    private nonisolated static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" ? Character($0) : "_" }
        let str = String(cleaned)
        return str.isEmpty ? "default" : String(str.prefix(80))
    }
}

// MARK: - Host Dataset Formatting

extension CmsLocationTrailRecorder {
    static func hostRows(recordKey: String, points: [CmsLocationTrailPoint], sealed: Bool, tracking: Bool = true) -> [[String: CmsJSON]] {
        guard !points.isEmpty else { return [] }
        let summary = CmsLocationTrailSummary.compute(points)
        var row: [String: CmsJSON] = [
            "id": .string(recordKey),
            "data": .array(points.map(\.cmsJSON)),
            "point_count": .number(Double(summary.totalCount)),
            "measured_count": .number(Double(summary.measuredCount)),
            "inferred_count": .number(Double(summary.inferredCount)),
            "distance_meters": .number(summary.distanceMeters),
            "distance_label": .string(summary.formattedDistance),
            "duration_seconds": .number(summary.durationSeconds),
            "sealed": .bool(sealed),
            "has_points": .bool(summary.hasPoints),
            "partially_tracked": .bool(summary.partiallyTracked),
            "tracking": .bool(tracking),
        ]
        if let duration = summary.formattedDuration {
            row["duration_label"] = .string(duration)
        }
        return [row]
    }
}

// MARK: - iOS CoreLocation + CoreMotion Service

#if os(iOS)
@MainActor
final class CmsLocationTrailService: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = CmsLocationTrailService()

    private let locationManager = CLLocationManager()
    #if !targetEnvironment(macCatalyst)
    private let motionManager = CMMotionActivityManager()
    /// Stopping what was never started makes iOS ask for motion access all the same.
    private var readsMotion = false
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "io.ripul.cms.locationTrail.motion"
        q.maxConcurrentOperationCount = 1
        return q
    }()
    #endif

    private var activeSiteId: String?
    private var activeHostQuery: String?
    private var recorder: CmsLocationTrailRecorder?
    private var isLocationActive = false
    private var loadTask: Task<Void, Never>?
    /// The record the person was asked about their location for, and the asking while it waits.
    private var askedFor: String?
    private var asking: Task<Void, Never>?
    private weak var boundRuntime: CmsRuntime?

    private override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 15
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.showsBackgroundLocationIndicator = true
        // perf-ok: only a site that records a trail makes this service
        NotificationCenter.default.addObserver(self, selector: #selector(leftTheScreen), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    /// "Also when you are not using the app?" is asked once the person has left the app with a record running, never on
    /// top of the first question: iOS shows it as they come back.
    @objc private func leftTheScreen() {
        guard Self.asksForAlways(locationManager.authorizationStatus, recording: recorder.map { !$0.sealed } ?? false,
                                 backgroundMode: Self.hasLocationBackgroundMode) else { return }
        locationManager.requestAlwaysAuthorization()
    }

    static func asksForAlways(_ status: CLAuthorizationStatus, recording: Bool, backgroundMode: Bool) -> Bool {
        recording && backgroundMode && status == .authorizedWhenInUse
    }

    static var hasLocationBackgroundMode: Bool {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        return modes.contains("location")
    }

    func sync(spec: CmsLocationTrailSpec, row: [String: CmsJSON]?, runtime: CmsRuntime) {
        guard !runtime.client.keepsNothing else { return }
        boundRuntime = runtime
        let siteId = runtime.cmsId
        guard let row, let recordKey = spec.recordKey(row) else {
            stopIfNeeded(clearHostQuery: spec.hostQuery, runtime: runtime)
            return
        }
        let state = spec.stateValue(row)
        let enabled = CmsMutationAfter.locationTrackingSetting(spec.setting)

        if spec.activeStates.contains(state) {
            guard enabled else {
                stopIfNeeded(clearHostQuery: spec.hostQuery, runtime: runtime)
                return
            }
            if recorder?.recordKey != recordKey || recorder?.sealed == true {
                loadTask?.cancel()
                recorder = CmsLocationTrailRecorder(
                    recordKey: recordKey,
                    existingPoints: [],
                    stationaryPauseSeconds: spec.stationaryPauseSeconds,
                    inferredCadenceSeconds: spec.inferredCadenceSeconds,
                    maxAccuracyMeters: spec.maxAccuracyMeters
                )
                activeSiteId = siteId
                activeHostQuery = spec.hostQuery
                startSensors(askAfter: spec.askAfter)
                publishCurrent(runtime: runtime, hostQuery: spec.hostQuery)
                let hostQuery = spec.hostQuery
                loadTask = Task { @MainActor [weak self, weak runtime] in
                    let restored = await CmsLocationTrailStore.load(siteId: siteId, recordKey: recordKey)
                    guard !Task.isCancelled, let self, let runtime,
                          var current = self.recorder, current.recordKey == recordKey, !current.sealed,
                          !restored.isEmpty else { return }
                    current.mergeRestored(restored)
                    self.recorder = current
                    self.publishCurrent(runtime: runtime, hostQuery: hostQuery)
                }
            } else {
                activeSiteId = siteId
                activeHostQuery = spec.hostQuery
                if !isLocationActive { startSensors() }
            }
        } else if spec.endedStates.contains(state) {
            if var current = recorder, current.recordKey == recordKey {
                loadTask?.cancel()
                let sealedPoints = current.sealAndStop(at: Date())
                recorder = current
                stopSensors()
                CmsLocationTrailStore.save(sealedPoints, siteId: siteId, recordKey: recordKey)
                runtime.setHostQuery(spec.hostQuery, rows: CmsLocationTrailRecorder.hostRows(
                    recordKey: recordKey, points: sealedPoints, sealed: true, tracking: enabled && isAuthorized
                ))
                uploadIfConfigured(spec: spec, recordKey: recordKey, points: sealedPoints, runtime: runtime)
            } else {
                stopSensors()
                loadTask?.cancel()
                let hostQuery = spec.hostQuery
                let uploadConfig = spec.upload
                loadTask = Task { @MainActor [weak runtime] in
                    var saved = await CmsLocationTrailStore.load(siteId: siteId, recordKey: recordKey)
                    if saved.isEmpty, let uploadConfig, let runtime {
                        saved = await CmsLocationTrails.fetch(recordKey: recordKey, config: uploadConfig, runtime: runtime)
                    }
                    guard !Task.isCancelled, let runtime else { return }
                    runtime.setHostQuery(hostQuery, rows: CmsLocationTrailRecorder.hostRows(
                        recordKey: recordKey, points: saved, sealed: true
                    ))
                }
            }
        } else {
            stopIfNeeded(clearHostQuery: spec.hostQuery, runtime: runtime)
        }
    }

    private var isAuthorized: Bool {
        let status = locationManager.authorizationStatus
        return status == .authorizedAlways || status == .authorizedWhenInUse
    }

    private func uploadIfConfigured(spec: CmsLocationTrailSpec, recordKey: String, points: [CmsLocationTrailPoint], runtime: CmsRuntime) {
        guard let upload = spec.upload, !points.isEmpty,
              let account = runtime.person, !account.isEmpty,
              let sink = CmsLocationTrails.sinks.first(where: { $0.kind.lowercased() == upload.kind }),
              let settings = CmsLocationTrails.serviceSettings(for: upload, runtime: runtime), !settings.isEmpty else { return }
        Task {
            do {
                try await sink.upload(recordKey: recordKey, account: account, points: points, config: upload, serviceSettings: settings)
                CmsFeatureLog.logger.notice("[CMS trail] uploaded \(points.count, privacy: .public) points for \(recordKey, privacy: .public)")
            } catch {
                CmsFeatureLog.logger.error("[CMS trail] upload failed for \(recordKey, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func stopIfNeeded(clearHostQuery: String, runtime: CmsRuntime) {
        loadTask?.cancel()
        if recorder != nil || isLocationActive {
            if var current = recorder, !current.sealed, let siteId = activeSiteId {
                let sealedPoints = current.sealAndStop(at: Date())
                CmsLocationTrailStore.save(sealedPoints, siteId: siteId, recordKey: current.recordKey)
            }
            recorder = nil
            stopSensors()
        }
        runtime.setHostQuery(clearHostQuery, rows: [])
    }

    /// Nothing starts until the person has said yes to their location, and movement is never asked about in the same
    /// breath (`motion`): that waits for the next record.
    private func startSensors(askAfter: TimeInterval = 0, motion: Bool = true) {
        let status = locationManager.authorizationStatus
        if status == .notDetermined { return ask(after: askAfter) }
        guard status == .authorizedAlways || status == .authorizedWhenInUse else { return }
        if Self.hasLocationBackgroundMode {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        locationManager.startUpdatingLocation()
        locationManager.startMonitoringSignificantLocationChanges()
        isLocationActive = true
        #if !targetEnvironment(macCatalyst)
        if motion, CMMotionActivityManager.isActivityAvailable() {
            readsMotion = true
            motionManager.startActivityUpdates(to: motionQueue) { [weak self] activity in
                guard let activity else { return }
                let stationary = activity.stationary && !activity.walking && !activity.running && !activity.automotive && !activity.cycling
                let ts = activity.startDate
                Task { @MainActor [weak self] in
                    self?.applyMotion(stationary: stationary, at: ts)
                }
            }
        }
        #endif
    }

    /// Asks once for each record, and only while it is still running.
    private func ask(after delay: TimeInterval) {
        guard asking == nil, let key = recorder?.recordKey, askedFor != key else { return }
        asking = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.asking = nil
            guard let current = self.recorder, current.recordKey == key, !current.sealed else { return }
            self.askedFor = key
            self.locationManager.requestWhenInUseAuthorization()
        }
    }

    private func stopSensors() {
        asking?.cancel()
        asking = nil
        locationManager.stopUpdatingLocation()
        locationManager.stopMonitoringSignificantLocationChanges()
        if Self.hasLocationBackgroundMode {
            locationManager.allowsBackgroundLocationUpdates = false
        }
        #if !targetEnvironment(macCatalyst)
        if readsMotion { motionManager.stopActivityUpdates() }
        readsMotion = false
        #endif
        isLocationActive = false
    }

    private func applyMotion(stationary: Bool, at timestamp: Date) {
        guard var current = recorder, !current.sealed else { return }
        let decision = current.handleMotion(stationary: stationary, at: timestamp)
        recorder = current
        switch decision {
        case .pauseGPS:
            locationManager.stopUpdatingLocation()
        case .resumeGPS:
            locationManager.startUpdatingLocation()
            if let siteId = activeSiteId {
                CmsLocationTrailStore.save(current.points, siteId: siteId, recordKey: current.recordKey)
            }
            if let runtime = boundRuntime, let hostQuery = activeHostQuery {
                publishCurrent(runtime: runtime, hostQuery: hostQuery)
            }
        case .none:
            break
        }
    }

    private func publishCurrent(runtime: CmsRuntime, hostQuery: String) {
        guard let current = recorder else {
            runtime.setHostQuery(hostQuery, rows: [])
            return
        }
        runtime.setHostQuery(hostQuery, rows: CmsLocationTrailRecorder.hostRows(
            recordKey: current.recordKey, points: current.points, sealed: current.sealed
        ))
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder != nil, self.recorder?.sealed == false else { return }
            let status = manager.authorizationStatus
            if status == .authorizedAlways || status == .authorizedWhenInUse {
                self.startSensors(motion: false)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in
            guard let self, var current = self.recorder, !current.sealed else { return }
            var changed = false
            for loc in locations {
                if current.recordFix(
                    lat: loc.coordinate.latitude,
                    lng: loc.coordinate.longitude,
                    accuracy: loc.horizontalAccuracy,
                    at: loc.timestamp
                ) {
                    changed = true
                }
            }
            guard changed else { return }
            self.recorder = current
            if let siteId = self.activeSiteId {
                CmsLocationTrailStore.save(current.points, siteId: siteId, recordKey: current.recordKey)
            }
            if let runtime = self.boundRuntime, let hostQuery = self.activeHostQuery {
                self.publishCurrent(runtime: runtime, hostQuery: hostQuery)
            }
        }
    }
}
#endif

// MARK: - ViewModifier Mounted on CmsAppView

/// Observes any query declared in a mutation's `action.after.locationTrail`
/// and drives battery-aware GPS trail recording + end-of-shift sealing.
struct CmsLocationTrailSync: ViewModifier {
    @ObservedObject var runtime: CmsRuntime

    func body(content: Content) -> some View {
        #if os(iOS)
        // `queriesDidChange` comes once the rows have changed, so a trail begins with its record.
        content
            .onAppear { syncAll() }
            .onReceive(runtime.queriesDidChange) { _ in syncAll() }
            // perf-ok: a person's own switch for their location
            .onReceive(NotificationCenter.default.publisher(for: CmsMutationAfter.locationTrackingChanged)) { _ in syncAll() }
        #else
        content
        #endif
    }

    #if os(iOS)
    private func syncAll() {
        let specs = CmsLocationTrailSpec.all(runtime.mutationDefs)
        guard !specs.isEmpty else { return }
        for spec in specs {
            guard case .ok(let result) = runtime.state(for: spec.query) else { continue }
            CmsLocationTrailService.shared.sync(spec: spec, row: result.rows.first, runtime: runtime)
        }
    }
    #endif
}
