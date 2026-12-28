import Foundation
import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Host-supplied resolvers for named dynamic image sources (such as `brand_logos`).
/// When registered, the SDK resolves the source through the host's closure and caches
/// the decoded PNG in the session image store instead of calling `llm-proxy.ripul.io`.
public enum CmsImageSources {
    public typealias Resolver = @Sendable (_ value: String, _ size: Int) async -> Data?
    private static let lock = NSLock()
    private static var resolvers: [String: Resolver] = [:]

    public static func register(source: String, resolver: @escaping Resolver) {
        lock.withLock { resolvers[source] = resolver }
    }

    public static func unregister(source: String) {
        lock.withLock { resolvers.removeValue(forKey: source) }
    }

    static func resolver(for source: String) -> Resolver? {
        lock.withLock { resolvers[source] }
    }
}

/// Owned exclusively by the snapshot actor. Dynamic pictures cannot enter
/// the shared public asset cache. Neither a lookup value nor credentials
/// appear in the filenames or the serialized representation.
final class CmsSessionImages {
    struct Entry: Codable {
        let until: Date
        // nil is a confirmed 404. Only re-encoded pixels are persisted.
        let png: Data?
    }

    final class Hit {
        let until: Date
        let image: CmsPlatformImage?
        init(until: Date, image: CmsPlatformImage?) {
            self.until = until
            self.image = image
        }
    }

    struct Flight {
        let id = UUID()
        let task: Task<CmsPlatformImage?, Never>
    }

    let writes: CmsCacheWrites
    var visitors = [String: String]()
    var authorizations = [String: Task<String, Error>]()
    var flights = [String: Flight]()
    let memory = NSCache<NSString, Hit>()

    init(directory: URL?) {
        writes = CmsCacheWrites(.init(folder: "RipulCmsSourceImages", quota: 16 * 1024 * 1024,
                                      limit: 2 * 1024 * 1024, maxCount: 384, root: directory))
        memory.countLimit = 128
        memory.totalCostLimit = 12 * 1024 * 1024
    }

    func clear(keeping prefix: String?) throws {
        for pending in authorizations.values { pending.cancel() }
        for flight in flights.values { flight.task.cancel() }
        visitors.removeAll()
        authorizations.removeAll()
        flights.removeAll()
        memory.removeAllObjects()
        try writes.purge(keeping: prefix)
    }

    func remember(_ hit: Hit, key: String) {
        let size = hit.image?.size ?? .zero
        memory.setObject(hit, forKey: key as NSString, cost: Int(size.width * size.height * 4))
    }

    func read(_ key: String, now: Date) -> Hit? {
        if let hit = memory.object(forKey: key as NSString), hit.until > now { return hit }
        memory.removeObject(forKey: key as NSString)
        guard let data = writes.read(key, maxAge: 86_400) else { return nil }
        guard let entry = try? PropertyListDecoder().decode(Entry.self, from: data), // main-thread-ok: only the snapshot actor calls it
              entry.until > now, entry.until.timeIntervalSince(now) <= (entry.png == nil ? 3600 : 86_400)
        else { writes.remove(key); return nil }
        let image = entry.png.flatMap(CmsImageCache.decode)
        if entry.png != nil && image == nil { writes.remove(key); return nil }
        let hit = Hit(until: entry.until, image: image)
        remember(hit, key: key)
        return hit
    }

    static func png(_ image: CmsPlatformImage) -> Data? {
        precondition(!Thread.isMainThread)
        #if canImport(UIKit)
        let bitmap = image.cgImage
        #else
        let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        let bytes = NSMutableData()
        guard let bitmap, let encoder = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(encoder, bitmap, nil)
        guard CGImageDestinationFinalize(encoder) else { return nil }
        return bytes as Data
    }

    static func lifetime(_ http: HTTPURLResponse) -> TimeInterval? {
        let directives = (http.value(forHTTPHeaderField: "Cache-Control") ?? "").lowercased()
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        // Only a cacheable missing value carries a lifetime. Missing sites and
        // unconfigured sources also return 404 but must be retried next time.
        guard !directives.contains("no-store"), !directives.contains("no-cache"),
              let age = directives.first(where: { $0.hasPrefix("max-age=") }),
              let seconds = Int(age.dropFirst(8)), seconds > 0 else { return nil }
        return TimeInterval(min(seconds, http.statusCode == 404 ? 3600 : 86_400))
    }

    static func address(_ site: CmsPublicSite, source: String, value: String, size: Int) -> URL? {
        func identifier(_ text: String) -> Bool {
            (1...128).contains(text.utf8.count) && text.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
            }
        }
        guard identifier(site.cmsId), identifier(source), !value.isEmpty, value.utf16.count <= 200,
              (1...1024).contains(size), let base = URL(string: RipulDomain.llmProxyURL), base.scheme == "https",
              let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return nil }
        let path = "/v1/cms-definitions/\(site.cmsId)/images/\(source)?v=\(encoded)&size=\(size)"
        return URL(string: path, relativeTo: base)?.absoluteURL
    }
}

extension CmsQuerySnapshotCache {
    func setImageVisitor(_ visitor: String, site: String, id: UUID) {
        guard activeImageScope(id) != nil, !visitor.isEmpty else { return }
        sourceImages.visitors[site] = visitor
    }

    private func visitor(_ site: CmsPublicSite, launch: CmsLaunchSession) async throws -> String {
        let key = site.key
        if let value = sourceImages.visitors[key] { return value }
        if let pending = sourceImages.authorizations[key] { return try await pending.value }
        let pending = Task { try await launch.sites.imageVisitor(site) }
        sourceImages.authorizations[key] = pending
        defer {
            if activeImageScope(launch.id) != nil { sourceImages.authorizations[key] = nil }
        }
        let token = try await pending.value
        setImageVisitor(token, site: key, id: launch.id)
        return token
    }

    func sourceImage(_ site: CmsPublicSite, source: String, value: String, size: Int,
                     launch: CmsLaunchSession, now: Date = Date()) async -> CmsPlatformImage? {
        guard let prefix = activeImageScope(launch.id), !Task.isCancelled else { return nil }
        if let custom = CmsImageSources.resolver(for: source) {
            let key = prefix + CmsCacheKey.digest([site.key, "custom", source, value, String(size)])
            if let hit = sourceImages.read(key, now: now) { return hit.image }
            let flight: CmsSessionImages.Flight
            if let pending = sourceImages.flights[key] {
                flight = pending
            } else {
                flight = .init(task: Task {
                    await self.resolveCustomImage(custom, value: value, size: size, launch: launch, key: key, now: now)
                })
                sourceImages.flights[key] = flight
            }
            let result = await flight.task.value
            if sourceImages.flights[key]?.id == flight.id { sourceImages.flights[key] = nil }
            return launch.isActive && !Task.isCancelled ? result : nil
        }
        guard let url = CmsSessionImages.address(site, source: source, value: value, size: size) else { return nil }
        let key = prefix + CmsCacheKey.digest([site.key, source, value, String(size)])
        if let hit = sourceImages.read(key, now: now) { return hit.image }
        let flight: CmsSessionImages.Flight
        if let pending = sourceImages.flights[key] {
            flight = pending
        } else {
            flight = .init(task: Task {
                try? await self.fetchImage(site, url: url, launch: launch, key: key, now: now)
            })
            sourceImages.flights[key] = flight
        }
        let result = await flight.task.value
        if sourceImages.flights[key]?.id == flight.id { sourceImages.flights[key] = nil }
        return launch.isActive && !Task.isCancelled ? result : nil
    }

    private func resolveCustomImage(_ resolver: @escaping CmsImageSources.Resolver, value: String, size: Int,
                                    launch: CmsLaunchSession, key: String, now: Date) async -> CmsPlatformImage? {
        guard activeImageScope(launch.id) != nil, !Task.isCancelled else { return nil }
        let bytes = await resolver(value, size)
        guard activeImageScope(launch.id) != nil, !Task.isCancelled else { return nil }
        let image: CmsPlatformImage?
        if let bytes {
            guard bytes.count <= 1024 * 1024, let decoded = CmsImageCache.decode(bytes) else { return nil }
            image = decoded
        } else {
            image = nil
        }
        let age: TimeInterval = image == nil ? 3600 : 86_400
        let until = now.addingTimeInterval(age)
        let png = image.flatMap(CmsSessionImages.png)
        guard image == nil || png != nil, launch.isActive else { return image }
        let entry = CmsSessionImages.Entry(until: until, png: png)
        sourceImages.remember(.init(until: until, image: image), key: key)
        if let data = try? PropertyListEncoder().encode(entry) { // main-thread-ok: this actor's own work
            sourceImages.writes.schedule(data, key: key) { [weak self] in await self?.flush() }
        }
        return image
    }

    private func fetchImage(_ site: CmsPublicSite, url: URL, launch: CmsLaunchSession,
                            key: String, now: Date) async throws -> CmsPlatformImage? {
        for attempt in 0...1 {
            guard activeImageScope(launch.id) != nil, !Task.isCancelled else { return nil }
            let token = try await visitor(site, launch: launch)
            guard !token.isEmpty, !Task.isCancelled, activeImageScope(launch.id) != nil else { return nil }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue(site.origin, forHTTPHeaderField: "Origin")
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (bytes, response) = try await launch.sites.session.data(for: request)
            guard let http = response as? HTTPURLResponse, response.url == url, !Task.isCancelled,
                  activeImageScope(launch.id) != nil else { return nil }
            if http.statusCode == 401 && attempt == 0 {
                if sourceImages.visitors[site.key] == token { sourceImages.visitors[site.key] = nil }
                continue
            }
            let image: CmsPlatformImage?
            switch http.statusCode {
            case 404: image = nil
            case 200:
                guard ["image/png","image/jpeg","image/jpg","image/gif","image/webp","image/avif",
                       "image/x-icon","image/vnd.microsoft.icon","image/bmp"].contains(http.mimeType ?? ""),
                      bytes.count <= 1024 * 1024, let decoded = CmsImageCache.decode(bytes) else { return nil }
                image = decoded
            default: return nil
            }
            guard let age = CmsSessionImages.lifetime(http) else { return image }
            let until = now.addingTimeInterval(age)
            let png = image.flatMap(CmsSessionImages.png)
            guard image == nil || png != nil, launch.isActive else { return image }
            let entry = CmsSessionImages.Entry(until: until, png: png)
            sourceImages.remember(.init(until: until, image: image), key: key)
            if let data = try? PropertyListEncoder().encode(entry) { // main-thread-ok: this actor's own work
                sourceImages.writes.schedule(data, key: key) { [weak self] in await self?.flush() }
            }
            return image
        }
        return nil
    }
}
