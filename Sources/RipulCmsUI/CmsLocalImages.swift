import Combine
import Foundation
import SwiftUI
#if os(iOS)
import PhotosUI
import UIKit
#endif

/// Off-main-thread disk helper for `CmsLocalImageStore` so no FileManager or file I/O touches the main thread.
private enum CmsLocalImageDisk {
    static let ioQueue = DispatchQueue(label: "io.ripul.cms.localImages", qos: .utility)

    nonisolated static func directoryURL(_ folder: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = base.appendingPathComponent(sanitize(folder), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated static func readImage(directory: String, fileName: String) async -> CmsPlatformImage? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let url = directoryURL(directory).appendingPathComponent(fileName)
                guard let data = try? Data(contentsOf: url) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: CmsImageCache.decode(data))
            }
        }
    }

    nonisolated static func writeData(_ data: Data, directory: String, fileName: String) {
        ioQueue.async {
            let url = directoryURL(directory).appendingPathComponent(fileName)
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated static func removeFile(directory: String, fileName: String) {
        ioQueue.async {
            let url = directoryURL(directory).appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: url)
        }
    }

    nonisolated static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" ? Character($0) : "_" }
        let out = String(cleaned)
        return out.isEmpty ? "item" : String(out.prefix(80))
    }
}

/// Reusable per-item local photo override store and boolean device-preference switches
/// for CMS sites (e.g. custom job photos and a "Show company logos" toggle).
///
/// Storing photos under `Application Support/<directory>/<id>.png` with a `UserDefaults`
/// index matching `<storageKey>` preserves custom photos written by an earlier app on update.
@MainActor
public final class CmsLocalImageStore: ObservableObject {
    public static let shared = CmsLocalImageStore()

    public static let changedNotification = Notification.Name("io.ripul.cms.localImagesChanged")
    public static let preferenceChangedNotification = Notification.Name("io.ripul.cms.devicePreferenceChanged")

    /// Image sources currently suppressed by a `deviceSetting` preference toggle (`setting: "preference"`).
    private var suppressedSources: [String: String] = [:] // source -> UserDefaults key
    private let memory = NSCache<NSString, CmsPlatformImage>()
    private var loadingKeys = Set<String>()

    @Published public private(set) var revision: Int = 0

    private init() {
        memory.countLimit = 64
    }

    /// Registers a mapping from an image source (e.g. `"brand_logos"`) to a boolean UserDefaults key
    /// (e.g. `"jobIcons.companyLogos"`). When the preference is false, that image source returns nil.
    public func bindSourceSuppression(source: String, preferenceKey: String, defaultValue: Bool = true) {
        suppressedSources[source] = preferenceKey
        if UserDefaults.standard.object(forKey: preferenceKey) == nil {
            UserDefaults.standard.set(defaultValue, forKey: preferenceKey)
        }
    }

    /// Scans a site's pages for `deviceSetting` preference blocks that declare `suppressImageSource`
    /// so image suppression works on cold launch before the user visits the settings page.
    func registerSuppressions(from pages: [CmsPage]) {
        func walkBlocks(_ blocks: [CmsBlock]) {
            for block in blocks {
                if block.type == "deviceSetting",
                   block.props.string("setting") == "preference",
                   let source = block.props.string("suppressImageSource")?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !source.isEmpty {
                    let key = block.props.string("settingKey")?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let resolvedKey = (key?.isEmpty == false ? key! : "cms.preference")
                    let defaultValue = block.props.bool("defaultValue") ?? true
                    bindSourceSuppression(source: source, preferenceKey: resolvedKey, defaultValue: defaultValue)
                }
                if let children = block.children { walkContainer(children) }
            }
        }
        func walkContainer(_ container: CmsPageBlocks) {
            switch container {
            case .list(let items, _), .canvas(let items, _, _, _), .carousel(let items, _):
                walkBlocks(items)
            case .template(_, let slots, _), .sidebar(_, let slots, _):
                for slot in slots.values { walkContainer(slot) }
            }
        }
        for page in pages {
            if let blocks = page.blocks { walkContainer(blocks) }
        }
    }

    /// Returns true if the given CMS image source is currently suppressed by a local device preference.
    public func isSourceSuppressed(_ source: String) -> Bool {
        guard let key = suppressedSources[source] else { return false }
        if UserDefaults.standard.object(forKey: key) == nil { return false }
        return !UserDefaults.standard.bool(forKey: key)
    }

    public func preferenceValue(forKey key: String, defaultValue: Bool = true) -> Bool {
        if UserDefaults.standard.object(forKey: key) == nil { return defaultValue }
        return UserDefaults.standard.bool(forKey: key)
    }

    public func setPreference(_ value: Bool, forKey key: String) {
        UserDefaults.standard.set(value, forKey: key)
        revision += 1
        NotificationCenter.default.post(name: Self.preferenceChangedNotification, object: key)
    }

    // MARK: - Per-item custom photos

    private func cacheKey(directory: String, fileName: String) -> String {
        "\(directory)/\(fileName)"
    }

    public func hasImage(forId id: String, storageKey: String = "jobIcon.custom.v1") -> Bool {
        let map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        return map[id] != nil
    }

    /// Synchronous memory lookup for SwiftUI views; schedules an off-main-thread load on miss.
    func cachedImage(forId id: String, directory: String = "JobIcons", storageKey: String = "jobIcon.custom.v1") -> CmsPlatformImage? {
        let map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        guard let fileName = map[id], !fileName.isEmpty else { return nil }
        let key = cacheKey(directory: directory, fileName: fileName)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        if loadingKeys.insert(key).inserted {
            Task { @MainActor [weak self] in
                defer { self?.loadingKeys.remove(key) }
                if let img = await CmsLocalImageDisk.readImage(directory: directory, fileName: fileName) {
                    self?.memory.setObject(img, forKey: key as NSString)
                    self?.revision += 1
                }
            }
        }
        return nil
    }

    /// Async off-main-thread lookup for `CmsMarkerImageCache`.
    func loadImage(forLocalURL address: String) async -> CmsPlatformImage? {
        guard address.hasPrefix("cms-local-image://"),
              let comps = URLComponents(string: address),
              let folder = comps.host, !folder.isEmpty else { return nil }
        let id = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !id.isEmpty else { return nil }
        let storageKey = comps.queryItems?.first(where: { $0.name == "key" })?.value ?? "jobIcon.custom.v1"
        let map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        guard let fileName = map[id], !fileName.isEmpty else { return nil }
        let key = cacheKey(directory: folder, fileName: fileName)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        guard let img = await CmsLocalImageDisk.readImage(directory: folder, fileName: fileName) else { return nil }
        memory.setObject(img, forKey: key as NSString)
        return img
    }

    #if os(iOS)
    public func setImage(_ image: UIImage, forId id: String, directory: String = "JobIcons", storageKey: String = "jobIcon.custom.v1", maxDimension: CGFloat = 240) {
        let scaled = Self.downscaled(image, maxDimension: maxDimension)
        guard let data = scaled.pngData() else { return }
        let fileName = "\(CmsLocalImageDisk.sanitize(id)).png"
        let key = cacheKey(directory: directory, fileName: fileName)
        memory.setObject(scaled, forKey: key as NSString)
        var map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        map[id] = fileName
        UserDefaults.standard.set(map, forKey: storageKey)
        CmsLocalImageDisk.writeData(data, directory: directory, fileName: fileName)
        revision += 1
        NotificationCenter.default.post(name: Self.changedNotification, object: id)
    }
    #endif

    public func removeImage(forId id: String, directory: String = "JobIcons", storageKey: String = "jobIcon.custom.v1") {
        var map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        if let existing = map.removeValue(forKey: id) {
            let key = cacheKey(directory: directory, fileName: existing)
            memory.removeObject(forKey: key as NSString)
            CmsLocalImageDisk.removeFile(directory: directory, fileName: existing)
        }
        UserDefaults.standard.set(map, forKey: storageKey)
        revision += 1
        NotificationCenter.default.post(name: Self.changedNotification, object: id)
    }

    #if os(iOS)
    private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        guard max(w, h) > maxDimension, w > 0, h > 0 else { return image }
        let scale = maxDimension / max(w, h)
        let size = CGSize(width: w * scale, height: h * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
    #endif
}

/// Reusable `deviceSetting` with `setting: "preference"`: boolean toggle persisted in `UserDefaults`,
/// optionally suppressing a named CMS image source (e.g. `"brand_logos"`) when off.
struct CmsDevicePreferenceSettingView: View {
    let key: String
    let defaultValue: Bool
    let suppressImageSource: String?
    let label: String
    let description: String?
    let theme: CmsPortalTheme
    @State private var enabled: Bool

    init(key: String, defaultValue: Bool, suppressImageSource: String?, label: String, description: String?, theme: CmsPortalTheme) {
        self.key = key
        self.defaultValue = defaultValue
        self.suppressImageSource = suppressImageSource
        self.label = label
        self.description = description
        self.theme = theme
        if let suppressImageSource, !suppressImageSource.isEmpty {
            CmsLocalImageStore.shared.bindSourceSuppression(source: suppressImageSource, preferenceKey: key, defaultValue: defaultValue)
        }
        _enabled = State(initialValue: CmsLocalImageStore.shared.preferenceValue(forKey: key, defaultValue: defaultValue))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(label, isOn: Binding(
                get: { enabled },
                set: { next in
                    enabled = next
                    CmsLocalImageStore.shared.setPreference(next, forKey: key)
                }
            ))
            .font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink)
            .tint(theme.accent)
            .cmsInspectorID("Cms.deviceSetting.preference.toggle")

            if let description, !description.isEmpty {
                Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsSettingCard(theme)
        .cmsInspectorID("Cms.deviceSetting.preference")
    }
}

#if os(iOS)
/// Reusable `deviceSetting` with `setting: "localImage"`: lets the person choose a custom photo
/// from their photo library for a specific item (or remove it back to automatic).
struct CmsLocalImageSettingView: View {
    let itemId: String
    let directory: String
    let storageKey: String
    let label: String
    let description: String?
    let theme: CmsPortalTheme
    /// The site's cards, whose buttons its own are drawn as.
    var cards: CmsResolvedCardStyle? = nil
    @ObservedObject private var store = CmsLocalImageStore.shared
    @State private var pickedItem: PhotosPickerItem?

    @ViewBuilder private func dressed(_ button: some View, look: String, accent: Color?) -> some View {
        if let cards {
            button.buttonStyle(CmsCardButtonStyle(look: look, style: cards, accent: accent))
        } else {
            button.font(theme.words(.subheadline, weight: .semibold)).buttonStyle(.bordered).tint(accent ?? theme.accent)
        }
    }

    var body: some View {
        let current = store.cachedImage(forId: itemId, directory: directory, storageKey: storageKey)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let current {
                    Image(cmsPlatformImage: current)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        // scroll-ok: single 44x44 thumbnail preview in settings
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(cards == nil ? theme.accent.opacity(0.12) : theme.surfaceMuted)
                            .frame(width: 44, height: 44)
                        Image(systemName: "photo")
                            .foregroundStyle(cards == nil ? theme.accent : theme.textSecondary)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink)
                    if let description, !description.isEmpty {
                        Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
                    }
                }
                Spacer(minLength: 8)
            }
            CmsSideBySide(spacing: cards?.number("buttons", "gap") ?? 12, wraps: true) {
                dressed(PhotosPicker(selection: $pickedItem, matching: .images, photoLibrary: .shared()) {
                    Label(current == nil ? "Choose photo" : "Change photo", systemImage: "photo.on.rectangle")
                }, look: "outlined", accent: nil)
                .cmsInspectorID("Cms.deviceSetting.localImage.pick")

                if current != nil {
                    dressed(Button("Remove photo", role: .destructive) {
                        store.removeImage(forId: itemId, directory: directory, storageKey: storageKey)
                    }, look: "outlined", accent: theme.color(role: .error))
                    .cmsInspectorID("Cms.deviceSetting.localImage.remove")
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsSettingCard(theme)
        .onChange(of: pickedItem) { _, next in
            guard let next else { return }
            Task {
                if let data = try? await next.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data) {
                    store.setImage(uiImage, forId: itemId, directory: directory, storageKey: storageKey)
                }
                pickedItem = nil
            }
        }
        .cmsInspectorID("Cms.deviceSetting.localImage")
    }
}
#endif
