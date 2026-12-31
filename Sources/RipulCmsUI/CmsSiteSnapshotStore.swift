import Combine
import CryptoKit
import Foundation

/// A decoded, self-contained snapshot of a CMS site definition used for
/// synchronous frame-0 cold boot and offline resilience in `CmsPageLoader`
/// and `CmsAppView`.
///
/// Accepts either:
/// 1. Visitor embedded config JSON (from `/api/v1/site-key/validate`: `{ "cms": { ... }, "portalConfig": ... }`), or
/// 2. Raw `CmsRenderDefinition` JSON (from `/admin/cms-definitions/:id`).
public struct CmsSiteSnapshot {
    public var pages: [CmsPage]
    public var queries: [CmsQueryDef]
    public var views: [CmsViewDef]
    public var theme: CmsPortalThemeConfig?
    public var shellPageId: String?
    public var landingPageId: String?
    public var columnViews: [CmsColumnView]
    public var cardViews: [CmsCardView]
    public var mutations: [CmsMutationDef]
    public var tables: [CmsTableDef] = []
    public var functions: [CmsFunctionDef]
    /// The site's Home Screen widgets, as it declares them (CmsWidgetSync).
    package var widgets: [CmsJSON]
    /// Blocks a site defines once and places on many pages (CmsComponents). `pages` has them
    /// drawn out already.
    var components: [CmsJSON] = []
    /// What a host that calls its own service runs on the device (CmsApiOperationRunner).
    var apiOperations: [CmsJSON]? = nil
    var recordEditSessions: [CmsJSON]? = nil
    public var portalConfig: CmsPortalConfig?
    /// Optional ISO-8601 timestamp or monotonic revision marker used to pick the
    /// newer payload when both a disk cache and a bundled binary snapshot exist.
    public var updatedAt: String?
    /// SHA-256 hex digest of the raw JSON bytes so background refreshes skip
    /// redundant state publishes when nothing changed.
    public var digest: String

    package init(pages: [CmsPage], queries: [CmsQueryDef], views: [CmsViewDef], theme: CmsPortalThemeConfig?, shellPageId: String?,
                 landingPageId: String?, columnViews: [CmsColumnView], cardViews: [CmsCardView], mutations: [CmsMutationDef],
                 tables: [CmsTableDef] = [],
                 functions: [CmsFunctionDef], widgets: [CmsJSON], components: [CmsJSON] = [], apiOperations: [CmsJSON]? = nil,
                 recordEditSessions: [CmsJSON]? = nil, portalConfig: CmsPortalConfig?, updatedAt: String?, digest: String) {
        self.pages = pages
        self.queries = queries
        self.views = views
        self.theme = theme
        self.shellPageId = shellPageId
        self.landingPageId = landingPageId
        self.columnViews = columnViews
        self.cardViews = cardViews
        self.mutations = mutations
        self.tables = tables
        self.functions = functions
        self.widgets = widgets
        self.components = components
        self.apiOperations = apiOperations
        self.recordEditSessions = recordEditSessions
        self.portalConfig = portalConfig
        self.updatedAt = updatedAt
        self.digest = digest
    }

    private struct VisitorConfigEnvelope: Codable {
        struct Cms: Codable {
            var pages: [CmsPage]?
            var queries: [CmsQueryDef]?
            var views: [CmsViewDef]?
            var theme: CmsPortalThemeConfig?
            var shellPageId: String?
            var landingPageId: String?
            var columnViews: [CmsColumnView]?
            var cardViews: [CmsCardView]?
            var mutations: [CmsMutationDef]?
            var tables: [CmsTableDef]?
            var functions: [CmsFunctionDef]?
            var widgets: [CmsJSON]?
            var components: [CmsJSON]?
            var apiOperations: [CmsJSON]?
            var recordEditSessions: [CmsJSON]?
            var updatedAt: String?
        }
        var cmsDefinitionId: String?
        var cms: Cms?
        var portalConfig: CmsPortalConfig?
        var updatedAt: String?
    }

    private struct AdminDefinitionEnvelope: Codable {
        var id: String?
        var pages: [CmsPage]?
        var queries: [CmsQueryDef]?
        var views: [CmsViewDef]?
        var theme: CmsPortalThemeConfig?
        var shellPageId: String?
        var landingPageId: String?
        var columnViews: [CmsColumnView]?
        var cardViews: [CmsCardView]?
        var mutations: [CmsMutationDef]?
        var tables: [CmsTableDef]?
        var functions: [CmsFunctionDef]?
        var widgets: [CmsJSON]?
        var components: [CmsJSON]?
        var apiOperations: [CmsJSON]?
        var recordEditSessions: [CmsJSON]?
        var portalConfig: CmsPortalConfig?
        var updatedAt: String?
    }

    public nonisolated static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Decode a snapshot from raw visitor-config or definition JSON bytes.
    /// Returns nil when the bytes are malformed or contain no pages.
    public nonisolated static func decode(from data: Data) -> CmsSiteSnapshot? {
        guard !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        let digest = sha256Hex(data)

        if let visitor = try? decoder.decode(VisitorConfigEnvelope.self, from: data),
           let cms = visitor.cms,
           let pages = cms.pages, !pages.isEmpty {
            return CmsSiteSnapshot(
                pages: CmsComponents(cms.components).expanded(pages),
                queries: cms.queries ?? [],
                views: cms.views ?? [],
                theme: cms.theme,
                shellPageId: cms.shellPageId,
                landingPageId: cms.landingPageId,
                columnViews: cms.columnViews ?? [],
                cardViews: cms.cardViews ?? [],
                mutations: cms.mutations ?? [],
                tables: cms.tables ?? [],
                functions: cms.functions ?? [],
                widgets: cms.widgets ?? [],
                components: cms.components ?? [],
                apiOperations: cms.apiOperations,
                recordEditSessions: cms.recordEditSessions,
                portalConfig: visitor.portalConfig,
                updatedAt: cms.updatedAt ?? visitor.updatedAt,
                digest: digest
            )
        }

        if let admin = try? decoder.decode(AdminDefinitionEnvelope.self, from: data),
           let pages = admin.pages, !pages.isEmpty {
            return CmsSiteSnapshot(
                pages: CmsComponents(admin.components).expanded(pages),
                queries: admin.queries ?? [],
                views: admin.views ?? [],
                theme: admin.theme,
                shellPageId: admin.shellPageId,
                landingPageId: admin.landingPageId,
                columnViews: admin.columnViews ?? [],
                cardViews: admin.cardViews ?? [],
                mutations: admin.mutations ?? [],
                tables: admin.tables ?? [],
                functions: admin.functions ?? [],
                widgets: admin.widgets ?? [],
                components: admin.components ?? [],
                apiOperations: admin.apiOperations,
                recordEditSessions: admin.recordEditSessions,
                portalConfig: admin.portalConfig,
                updatedAt: admin.updatedAt,
                digest: digest
            )
        }

        return nil
    }
}

/// Disk- and memory-backed cache for published CMS site snapshots, enabling
/// synchronous frame-0 cold boot and offline resilience across both `CmsAppView`
/// and every child `CmsPageView` while network refreshes run quietly in the background.
public final class CmsSiteSnapshotStore: @unchecked Sendable {
    public static let shared = CmsSiteSnapshotStore()

    private struct MemoryEntry {
        var snapshot: CmsSiteSnapshot
        var bundledDigest: String?
        var liveRefreshedAt: Date?
    }

    public struct LiveUpdate: @unchecked Sendable {
        public let cmsId: String
        public let visitorSiteKey: String?
        public let snapshot: CmsSiteSnapshot
    }

    /// Broadcasts whenever any `CmsAppView` or `CmsPageView` fetches a fresh live
    /// definition from the network, so sibling mounted CMS views update in place
    /// without duplicate `/validate` calls or an app restart.
    public let liveRefreshSubject = PassthroughSubject<LiveUpdate, Never>()

    private let baseDirectory: URL
    private let lock = NSLock()
    private var memoryCache: [String: MemoryEntry] = [:]

    public nonisolated init(directory: URL? = nil) {
        if let directory {
            self.baseDirectory = directory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectory = caches.appendingPathComponent("ripul-cms-snapshots", isDirectory: true)
        }
    }

    public nonisolated func cacheKey(cmsId: String, visitorSiteKey: String?) -> String {
        let raw = "\(cmsId)|\(visitorSiteKey ?? "owner")"
        return CmsSiteSnapshot.sha256Hex(Data(raw.utf8))
    }

    public nonisolated func fileURL(cmsId: String, visitorSiteKey: String?) -> URL {
        baseDirectory.appendingPathComponent("\(cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)).json")
    }

    /// Fast O(1) in-memory lookup of an already-decoded site snapshot (populated by
    /// `CmsAppView` or an earlier `CmsPageView`), avoiding repeated disk reads and
    /// 400+ KB JSON decodes on every tab switch or pushed detail screen.
    public nonisolated func cachedMemorySnapshot(cmsId: String, visitorSiteKey: String?) -> CmsSiteSnapshot? {
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        lock.lock()
        defer { lock.unlock() }
        return memoryCache[key]?.snapshot
    }

    /// Timestamp of the last live network verification/refresh for this site, or nil
    /// if the memory entry only came from disk or a bundled binary snapshot.
    public nonisolated func cachedLiveFreshness(cmsId: String, visitorSiteKey: String?) -> Date? {
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        lock.lock()
        defer { lock.unlock() }
        return memoryCache[key]?.liveRefreshedAt
    }

    /// Store a decoded snapshot in memory (optionally stamping `liveRefreshedAt`
    /// after a successful network fetch).
    public nonisolated func recordMemorySnapshot(
        _ snapshot: CmsSiteSnapshot,
        cmsId: String,
        visitorSiteKey: String?,
        liveRefreshedAt: Date? = nil
    ) {
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        lock.lock()
        let existing = memoryCache[key]
        memoryCache[key] = MemoryEntry(
            snapshot: snapshot,
            bundledDigest: existing?.bundledDigest,
            liveRefreshedAt: liveRefreshedAt ?? existing?.liveRefreshedAt
        )
        lock.unlock()
        if liveRefreshedAt != nil {
            let update = LiveUpdate(cmsId: cmsId, visitorSiteKey: visitorSiteKey, snapshot: snapshot)
            if Thread.isMainThread {
                liveRefreshSubject.send(update)
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.liveRefreshSubject.send(update)
                }
            }
        }
    }

    /// Mark an already-cached memory snapshot as freshly verified against the server.
    public nonisolated func markLiveRefreshed(cmsId: String, visitorSiteKey: String?, at date: Date = Date()) {
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        lock.lock()
        defer { lock.unlock() }
        if var entry = memoryCache[key] {
            entry.liveRefreshedAt = date
            memoryCache[key] = entry
        }
    }

    /// Clear all in-memory decoded snapshots (e.g. on sign-out or in unit tests).
    public nonisolated func clearMemoryCache() {
        lock.lock()
        defer { lock.unlock() }
        memoryCache.removeAll()
    }

    /// Synchronous read used once during cold boot so the first SwiftUI frame
    /// renders the cached site immediately with no loading spinner flash.
    public nonisolated func loadSync(cmsId: String, visitorSiteKey: String?) -> Data? {
        let url = fileURL(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        return try? Data(contentsOf: url)
    }

    /// Synchronous atomic write for tests and off-main callers.
    public nonisolated func saveSync(_ data: Data, cmsId: String, visitorSiteKey: String?) {
        guard !data.isEmpty else { return }
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        let url = baseDirectory.appendingPathComponent("\(key).json")
        let dir = baseDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        // Invalidate any stale in-memory cold-boot entry so subsequent reads see the new disk payload.
        lock.lock()
        if let existing = memoryCache[key], existing.snapshot.digest != CmsSiteSnapshot.sha256Hex(data) {
            memoryCache.removeValue(forKey: key)
        }
        lock.unlock()
    }

    /// Atomic background write after a live CMS definition refresh.
    public func saveAsync(_ data: Data, cmsId: String, visitorSiteKey: String?) {
        guard !data.isEmpty else { return }
        let store = self
        Task.detached(priority: .utility) {
            store.saveSync(data, cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        }
    }

    public nonisolated func remove(cmsId: String, visitorSiteKey: String?) {
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        let url = baseDirectory.appendingPathComponent("\(key).json")
        try? FileManager.default.removeItem(at: url)
        lock.lock()
        memoryCache.removeValue(forKey: key)
        lock.unlock()
    }

    /// Resolve the best available snapshot for frame-0 cold boot.
    ///
    /// Precedence:
    /// 1. In-memory decoded cache wins when already warm for this `(cmsId, visitorSiteKey)`
    ///    and either live-refreshed or matching the current bundled snapshot.
    /// 2. Disk cache (or legacy `SiteKeyValidator` cached config JSON) wins when
    ///    present, because it reflects the latest published CMS update.
    /// 3. `bundledSnapshot` acts as first-launch / offline fallback AND beats a
    ///    stale disk cache when both declare ISO-8601 `updatedAt` timestamps and
    ///    the bundled binary snapshot is newer.
    public nonisolated func resolveColdBootSnapshot(
        cmsId: String,
        visitorSiteKey: String?,
        bundledSnapshot: Data?,
        siteKeyCachedConfigJSON: String? = nil
    ) -> CmsSiteSnapshot? {
        let key = cacheKey(cmsId: cmsId, visitorSiteKey: visitorSiteKey)
        let bundledDigest = bundledSnapshot.map { CmsSiteSnapshot.sha256Hex($0) }

        lock.lock()
        if let entry = memoryCache[key] {
            if entry.liveRefreshedAt != nil || bundledDigest == nil || entry.bundledDigest == bundledDigest {
                let snapshot = entry.snapshot
                lock.unlock()
                return snapshot
            }
        }
        lock.unlock()

        let cached: CmsSiteSnapshot? = {
            if let diskData = loadSync(cmsId: cmsId, visitorSiteKey: visitorSiteKey),
               let decoded = CmsSiteSnapshot.decode(from: diskData) {
                return decoded
            }
            if let legacyJSON = siteKeyCachedConfigJSON,
               let legacyData = legacyJSON.data(using: .utf8),
               let decoded = CmsSiteSnapshot.decode(from: legacyData) {
                return decoded
            }
            return nil
        }()

        let bundled = bundledSnapshot.flatMap { CmsSiteSnapshot.decode(from: $0) }

        let chosen: CmsSiteSnapshot?
        switch (cached, bundled) {
        case let (.some(c), .some(b)):
            if let bTime = b.updatedAt, let cTime = c.updatedAt, bTime > cTime {
                chosen = b
            } else {
                chosen = c
            }
        case let (.some(c), .none):
            chosen = c
        case let (.none, .some(b)):
            chosen = b
        case (.none, .none):
            chosen = nil
        }

        if let chosen {
            lock.lock()
            let existingLive = memoryCache[key]?.liveRefreshedAt
            memoryCache[key] = MemoryEntry(
                snapshot: chosen,
                bundledDigest: bundledDigest,
                liveRefreshedAt: existingLive
            )
            lock.unlock()
        }
        return chosen
    }
}
