import SwiftUI
import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Host-owned immutable public asset prefixes (e.g. a host's GCS/S3/R2 bucket)
/// eligible for the shared `CmsImageCache` memory and disk tiers.
public enum CmsPublicAssets {
    private struct Prefix: Equatable {
        let host: String
        let path: String
    }
    private static let lock = NSLock()
    private static var prefixes: [Prefix] = []

    /// Register an HTTPS URL prefix whose static images (`.png`, `.jpg`, `.jpeg`,
    /// `.webp`, `.heic`) may be cached in the shared public asset cache.
    public static func register(prefix url: URL) {
        guard url.scheme == "https", let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, !url.path.contains("..") else { return }
        let normalized = url.path.hasSuffix("/") ? url.path : (url.path + "/")
        let entry = Prefix(host: host, path: normalized)
        lock.withLock {
            if !prefixes.contains(entry) { prefixes.append(entry) }
        }
    }

    static func resetForTesting() {
        lock.withLock { prefixes.removeAll() }
    }

    static func matches(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let path = url.path
        guard !path.contains(".."),
              path.range(of: #"^/[a-zA-Z0-9/_.-]+\.(png|jpe?g|webp|heic)$"#, options: .regularExpression) != nil
        else { return false }
        return lock.withLock {
            prefixes.contains { $0.host == host && path.hasPrefix($0.path) }
        }
    }
}

/// Only immutable public asset paths are shared. Dynamic image sources and
/// signed, authenticated or third-party addresses never enter either tier.
actor CmsImageCache {
    static let shared = CmsImageCache()
    private final class Memory: @unchecked Sendable {
        let images = NSCache<NSString, CmsPlatformImage>()
        init(limit: Int) {
            images.countLimit = 128
            images.totalCostLimit = limit
        }
    }
    private nonisolated let memory: Memory
    private let writes: CmsCacheWrites
    private let session: URLSession
    private let transient: URLSession
    private var flights = [String: Task<CmsPlatformImage, Error>]()
    static let maxBytes = 4 * 1024 * 1024

    init(transport: URLSession? = nil, directory: URL? = nil, memoryLimit: Int = 20 * 1024 * 1024) {
        memory = Memory(limit: memoryLimit)
        session = transport ?? CmsCacheTransport.publicSession
        transient = transport ?? URLSession(configuration: .ephemeral)
        writes = CmsCacheWrites(.init(folder: "RipulCmsAssets", quota: 32 * 1024 * 1024,
                                      limit: Self.maxBytes, maxCount: 384, root: directory))
    }

    nonisolated static func isPublicAsset(_ url: URL) -> Bool {
        guard url.scheme == "https",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              !url.absoluteString.contains("%"), url.path.utf8.count < 256 else { return false }
        if url.host == URL(string: RipulDomain.llmProxyURL)?.host {
            return url.path.range(of: #"^/v1/files/assets/cms_[a-zA-Z0-9_-]+/asset_[a-zA-Z0-9_-]+\.(png|jpe?g|webp|heic)$"#,
                                  options: .regularExpression) != nil
        }
        return CmsPublicAssets.matches(url)
    }

    nonisolated func cached(_ address: String) -> CmsPlatformImage? {
        memory.images.object(forKey: address as NSString)
    }

    nonisolated func cached(_ candidates: [CmsCalendarDecorations.ImageCandidate]) -> CmsPlatformImage? {
        guard case .url(let address)? = candidates.first else { return nil }
        return cached(address)
    }

    /// Decode before publishing, with a pixel bound even for tiny compressed files.
    static func decode(_ bytes: Data) -> CmsPlatformImage? { decode(bytes, limit: maxBytes) }

    static func decode(_ bytes: Data, limit: Int) -> CmsPlatformImage? {
        precondition(!Thread.isMainThread)
        guard bytes.count <= limit, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1536
              ] as CFDictionary) else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: bitmap)
        #else
        return NSImage(cgImage: bitmap, size: .zero)
        #endif
    }

    func localImage(_ bytes: Data, limit: Int = CmsImageCache.maxBytes) -> CmsPlatformImage? { Self.decode(bytes, limit: limit) }

    /// A form's photo that is in the row itself.
    func image(inDataURL address: String) -> CmsPlatformImage? {
        guard let comma = address.firstIndex(of: ","), let bytes = Data(base64Encoded: String(address[address.index(after: comma)...]), options: .ignoreUnknownCharacters) else { return nil }
        return Self.decode(bytes, limit: 25 * 1024 * 1024)
    }

    private func remember(_ image: CmsPlatformImage, at address: String) {
        let size = image.size
        memory.images.setObject(image, forKey: address as NSString, cost: Int(size.width * size.height * 4))
    }

    private func restore(_ url: URL) -> CmsPlatformImage? {
        let address = url.absoluteString
        if let hit = cached(address) { return hit }
        let key = CmsCacheKey.digest([address])
        guard let data = writes.read(key, maxAge: 14 * 86_400), let image = Self.decode(data) else { return nil }
        remember(image, at: address)
        return image
    }

    /// Wait only for local hits. Start the independent network misses without
    /// making a cold screen wait for them.
    func prepare(_ urls: [URL]) {
        for url in urls.prefix(24) where Self.isPublicAsset(url) {
            if restore(url) == nil { Task { _ = try? await self.image(url) } }
        }
    }

    func image(_ url: URL) async throws -> CmsPlatformImage {
        let address = url.absoluteString
        guard Self.isPublicAsset(url) else {
            return try await fetch(url, transport: transient, persist: false)
        }
        if let local = restore(url) { return local }
        if let other = flights[address] { return try await other.value }
        let task = Task { try await self.fetch(url, transport: session, persist: true) }
        flights[address] = task
        defer { flights[address] = nil }
        return try await task.value
    }

    private func fetch(_ url: URL, transport: URLSession, persist: Bool) async throws -> CmsPlatformImage {
        let (bytes, response) = try await transport.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CmsClientError.http(http.statusCode, "")
        }
        guard !persist || response.url == url, let image = Self.decode(bytes) else {
            throw URLError(.cannotDecodeContentData)
        }
        if persist {
            remember(image, at: url.absoluteString)
            writes.schedule(bytes, key: CmsCacheKey.digest([url.absoluteString])) { [weak self] in await self?.flush() }
        }
        return image
    }

    func flush() { writes.drain() }
}

/// A memory hit is visible on the very first body evaluation.
struct CmsRemoteImage<Content: View>: View {
    let url: URL?
    /// The page's, for a picture in one of the site's file stores or in the row itself (`CmsPictureAddress`).
    var runtime: CmsRuntime? = nil
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @State private var delivered: (URL, AsyncImagePhase)?

    var body: some View {
        content(phase).task(id: url) {
            guard let url else { delivered = nil; return }
            do {
                let image: CmsPlatformImage
                if url.scheme == "https" || url.scheme == "http" || runtime == nil {
                    image = try await CmsImageCache.shared.image(url)
                } else if let runtime, let own = await CmsMarkerImageCache.forPage(runtime).image(.url(url.absoluteString), size: 0) {
                    image = own
                } else { throw URLError(.fileDoesNotExist) }
                if !Task.isCancelled { delivered = (url, .success(Image(cmsPlatformImage: image))) }
            } catch {
                if !Task.isCancelled { delivered = (url, .failure(error)) }
            }
        }
    }

    private var phase: AsyncImagePhase {
        if let url, let hit = CmsImageCache.shared.cached(url.absoluteString) {
            return .success(Image(cmsPlatformImage: hit))
        }
        if let delivered, delivered.0 == url { return delivered.1 }
        return .empty
    }
}
