import SwiftUI
#if os(iOS)
import UIKit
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

/// Circular user avatar that renders the user's profile photo when available
/// (served synchronously from ``RipulAvatarImageCache`` once loaded) and falls
/// back cleanly to coloured initials when no photo is set or loading fails.
@available(iOS 16.0, macOS 14.0, *)
public struct RipulAvatarView: View {
    public let name: String
    public let avatarUrl: String?
    public let identity: String
    /// How wide and tall it is, whatever room it is offered.
    public var size: CGFloat = 32
    /// When provided, draws a subtle tinted disc with tinted initials instead of the
    /// deterministic participant colour palette (matching Users/Teams lists).
    public var tintedFallback: Bool = false

    @State private var loadedImage: RipulAvatarImageCache.PlatformImage?
    @State private var loadedUrl: String?

    public init(
        name: String,
        avatarUrl: String?,
        identity: String? = nil,
        size: CGFloat = 32,
        tintedFallback: Bool = false
    ) {
        self.name = name
        self.avatarUrl = avatarUrl
        self.identity = identity ?? name
        self.size = size
        self.tintedFallback = tintedFallback
    }

    private static let palette: [Color] = [
        Color(red: 0.286, green: 0.416, blue: 0.624), // theme-exempt: deterministic participant avatar palette
        Color(red: 0.604, green: 0.298, blue: 0.439), // theme-exempt: deterministic participant avatar palette
        Color(red: 0.224, green: 0.490, blue: 0.451), // theme-exempt: deterministic participant avatar palette
        Color(red: 0.518, green: 0.376, blue: 0.631), // theme-exempt: deterministic participant avatar palette
        Color(red: 0.573, green: 0.396, blue: 0.157), // theme-exempt: deterministic participant avatar palette
        Color(red: 0.298, green: 0.447, blue: 0.510), // theme-exempt: deterministic participant avatar palette
    ]

    private var fill: Color {
        var hash: Int32 = 0
        for scalar in identity.unicodeScalars {
            hash = (hash &* 31) &+ Int32(bitPattern: scalar.value)
        }
        let idx = Int(abs(Int64(hash)) % Int64(Self.palette.count))
        return Self.palette[idx]
    }

    private var initials: String {
        let cleaned = name
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let words = cleaned.split { $0.isWhitespace }.map(String.init)
        if words.count > 1, let first = words.first?.first, let last = words.last?.first {
            return "\(first)\(last)".uppercased()
        }
        return String((words.first ?? "?").prefix(2)).uppercased()
    }

    private var activeImage: RipulAvatarImageCache.PlatformImage? {
        guard let url = avatarUrl, !url.isEmpty else { return nil }
        if loadedUrl == url, let loadedImage { return loadedImage }
        return RipulAvatarImageCache.shared.cachedImage(for: url)
    }

    public var body: some View {
        ZStack {
            if tintedFallback {
                Circle().fill(.tint.opacity(0.15))
            } else {
                Circle().fill(fill)
            }
            if let image = activeImage {
                platformImageView(image)
                    .resizable()
                    .scaledToFill()
            } else {
                Text(initials)
                    .font(.ripul(size: size * 0.36, weight: .semibold))
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                    .padding(2)
                    .foregroundStyle(tintedFallback ? AnyShapeStyle(.tint) : AnyShapeStyle(.ripul(system: .white)))
            }
        }
        // Fixed, not ideal: an avatar that fitted itself to what it was offered took half the row
        // beside a long message's last part, which fills its own (22 December 2026).
        .frame(width: size, height: size)
        .accessibilityLabel(name)
        .task(id: avatarUrl) {
            guard let url = avatarUrl, !url.isEmpty else {
                loadedImage = nil
                loadedUrl = nil
                return
            }
            if let cached = RipulAvatarImageCache.shared.cachedImage(for: url) {
                loadedImage = cached
                loadedUrl = url
                return
            }
            let fetched = await RipulAvatarImageCache.shared.load(urlString: url)
            if !Task.isCancelled {
                loadedImage = fetched
                loadedUrl = fetched != nil ? url : nil
            }
        }
    }

    private func platformImageView(_ image: RipulAvatarImageCache.PlatformImage) -> Image {
        #if os(iOS)
        Image(uiImage: image)
        #elseif os(macOS)
        Image(nsImage: image)
        #endif
    }
}

/// Compact account avatar for chrome buttons and profile rows (Sidebar, Settings).
/// Shows the signed-in user's circular photo when set; otherwise renders the given
/// fallback SF Symbol so signed-out and no-photo states keep their native chrome.
@available(iOS 16.0, macOS 14.0, *)
public struct RipulAccountAvatarBadge: View {
    public let imageURL: URL?
    public let name: String?
    public var size: CGFloat
    public var fallbackSystemImage: String
    public var fallbackIconSize: CGFloat?
    public var fallbackColor: Color

    @State private var loadedImage: RipulAvatarImageCache.PlatformImage?
    @State private var loadedUrl: String?

    public init(
        imageURL: URL?,
        name: String? = nil,
        size: CGFloat,
        fallbackSystemImage: String,
        fallbackIconSize: CGFloat? = nil,
        fallbackColor: Color = .ripul(.text)
    ) {
        self.imageURL = imageURL
        self.name = name
        self.size = size
        self.fallbackSystemImage = fallbackSystemImage
        self.fallbackIconSize = fallbackIconSize
        self.fallbackColor = fallbackColor
    }

    private var activeImage: RipulAvatarImageCache.PlatformImage? {
        guard let urlString = imageURL?.absoluteString, !urlString.isEmpty else { return nil }
        if loadedUrl == urlString, let loadedImage { return loadedImage }
        return RipulAvatarImageCache.shared.cachedImage(for: urlString)
    }

    public var body: some View {
        Group {
            if let image = activeImage {
                platformImageView(image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: fallbackSystemImage)
                    .font(.ripulIcon(size: fallbackIconSize ?? size, weight: .semibold))
                    .foregroundStyle(fallbackColor)
                    .frame(width: size, height: size)
            }
        }
        .task(id: imageURL?.absoluteString) {
            guard let urlString = imageURL?.absoluteString, !urlString.isEmpty else {
                loadedImage = nil
                loadedUrl = nil
                return
            }
            if let cached = RipulAvatarImageCache.shared.cachedImage(for: urlString) {
                loadedImage = cached
                loadedUrl = urlString
                return
            }
            let fetched = await RipulAvatarImageCache.shared.load(urlString: urlString)
            if !Task.isCancelled {
                loadedImage = fetched
                loadedUrl = fetched != nil ? urlString : nil
            }
        }
    }

    private func platformImageView(_ image: RipulAvatarImageCache.PlatformImage) -> Image {
        #if os(iOS)
        Image(uiImage: image)
        #elseif os(macOS)
        Image(nsImage: image)
        #endif
    }
}
