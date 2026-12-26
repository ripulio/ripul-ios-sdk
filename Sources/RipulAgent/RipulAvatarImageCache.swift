import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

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
