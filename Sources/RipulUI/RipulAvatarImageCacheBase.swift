import SwiftUI
#if os(iOS)
import UIKit
#endif
#if os(iOS)
#elseif os(macOS)
import AppKit
#endif

/// Shared in-memory avatar cache so every chat bubble, room message, team row,
/// and profile badge draws an already-fetched user photo synchronously on the
/// first frame without flashing initials or firing duplicate requests per row.
@MainActor
public final class RipulAvatarImageCache {
    public static let shared = RipulAvatarImageCache()

    #if os(iOS)
    public typealias PlatformImage = UIImage
    #elseif os(macOS)
    public typealias PlatformImage = NSImage
    #endif

    private let cache: NSCache<NSString, PlatformImage> = {
        let cache = NSCache<NSString, PlatformImage>()
        cache.countLimit = 128
        return cache
    }()

    private var inFlight: [String: Task<PlatformImage?, Never>] = [:]
    private var failedAt: [String: Date] = [:]
    private static let retryAfterSeconds: TimeInterval = 30

    private init() {}

    public func cachedImage(for urlString: String) -> PlatformImage? {
        cache.object(forKey: urlString as NSString)
    }

    public func purgeCache() {
        cache.removeAllObjects()
    }

    public func load(urlString: String) async -> PlatformImage? {
        if let cached = cache.object(forKey: urlString as NSString) {
            return cached
        }
        if let lastFailure = failedAt[urlString],
           Date().timeIntervalSince(lastFailure) < Self.retryAfterSeconds {
            return nil
        }
        if let existing = inFlight[urlString] {
            return await existing.value
        }
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }
        let task = Task<PlatformImage?, Never> {
            let decoded: PlatformImage? = await Task.detached(priority: .utility) {
                var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
                request.setValue("no-referrer", forHTTPHeaderField: "Referrer-Policy")
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      !data.isEmpty else {
                    return nil
                }
                return Self.renderCircularAvatar(from: data)
            }.value
            return decoded
        }
        inFlight[urlString] = task
        let image = await task.value
        inFlight.removeValue(forKey: urlString)
        if let image {
            cache.setObject(image, forKey: urlString as NSString)
            failedAt.removeValue(forKey: urlString)
        } else {
            failedAt[urlString] = Date()
        }
        return image
    }

    /// Downsamples and pre-clips an avatar image into a circular bitmap off the
    /// main thread so chat rows and lists never pay `.clipShape(Circle())` offscreen
    /// render passes or upload full-resolution profile photos during fast flings.
    nonisolated public static func renderCircularAvatar(from data: Data, pixelSize: Int = 96) -> PlatformImage? {
        #if os(iOS)
        guard let source = UIImage(data: data), let cgSource = source.cgImage else { return nil }
        let side = max(32, pixelSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { ctx in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            ctx.cgContext.addEllipse(in: rect)
            ctx.cgContext.clip()
            // Aspect-fill center crop from the source bitmap.
            let srcW = CGFloat(cgSource.width)
            let srcH = CGFloat(cgSource.height)
            guard srcW > 0, srcH > 0 else { return }
            let scale = max(CGFloat(side) / srcW, CGFloat(side) / srcH)
            let drawW = srcW * scale
            let drawH = srcH * scale
            let drawRect = CGRect(x: (CGFloat(side) - drawW) / 2, y: (CGFloat(side) - drawH) / 2, width: drawW, height: drawH)
            source.draw(in: drawRect)
        }
        #elseif os(macOS)
        guard let source = NSImage(data: data) else { return nil }
        let side = CGFloat(max(32, pixelSize))
        let target = NSSize(width: side, height: side)
        let output = NSImage(size: target)
        output.lockFocus()
        defer { output.unlockFocus() }
        let rect = NSRect(origin: .zero, size: target)
        NSBezierPath(ovalIn: rect).addClip()
        let srcSize = source.size
        if srcSize.width > 0, srcSize.height > 0 {
            let scale = max(side / srcSize.width, side / srcSize.height)
            let drawW = srcSize.width * scale
            let drawH = srcSize.height * scale
            let drawRect = NSRect(x: (side - drawW) / 2, y: (side - drawH) / 2, width: drawW, height: drawH)
            source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        }
        return output
        #endif
    }

    public func invalidate(urlString: String) {
        cache.removeObject(forKey: urlString as NSString)
        failedAt.removeValue(forKey: urlString)
    }

    public func clear() {
        cache.removeAllObjects()
        failedAt.removeAll()
    }
}
