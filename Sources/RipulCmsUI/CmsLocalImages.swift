import Combine
import Foundation
import SwiftUI
#if os(iOS)
import PhotosUI
import UIKit
#endif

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

    @Published public private(set) var revision: Int = 0

    private init() {}

    /// Registers a mapping from an image source (e.g. `"brand_logos"`) to a boolean UserDefaults key
    /// (e.g. `"jobIcons.companyLogos"`). When the preference is false, that image source returns nil.
    public func bindSourceSuppression(source: String, preferenceKey: String, defaultValue: Bool = true) {
        suppressedSources[source] = preferenceKey
        if UserDefaults.standard.object(forKey: preferenceKey) == nil {
            UserDefaults.standard.set(defaultValue, forKey: preferenceKey)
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

    private func directoryURL(_ folder: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = base.appendingPathComponent(Self.sanitize(folder), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func hasImage(forId id: String, storageKey: String = "jobIcon.custom.v1") -> Bool {
        let map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        return map[id] != nil
    }

    func image(forId id: String, directory: String = "JobIcons", storageKey: String = "jobIcon.custom.v1") -> CmsPlatformImage? {
        let map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        guard let name = map[id], !name.isEmpty else { return nil }
        let url = directoryURL(directory).appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return CmsImageCache.decode(data)
    }

    /// Resolves a `cms-local-image://<directory>/<id>?key=<storageKey>` address to a local image.
    func image(forLocalURL address: String) -> CmsPlatformImage? {
        guard address.hasPrefix("cms-local-image://"),
              let comps = URLComponents(string: address),
              let folder = comps.host, !folder.isEmpty else { return nil }
        let id = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !id.isEmpty else { return nil }
        let storageKey = comps.queryItems?.first(where: { $0.name == "key" })?.value ?? "jobIcon.custom.v1"
        return image(forId: id, directory: folder, storageKey: storageKey)
    }

    #if os(iOS)
    public func setImage(_ image: UIImage, forId id: String, directory: String = "JobIcons", storageKey: String = "jobIcon.custom.v1", maxDimension: CGFloat = 240) {
        let scaled = Self.downscaled(image, maxDimension: maxDimension)
        guard let data = scaled.pngData() else { return }
        let fileName = "\(Self.sanitize(id)).png"
        let url = directoryURL(directory).appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
        var map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        map[id] = fileName
        UserDefaults.standard.set(map, forKey: storageKey)
        revision += 1
        NotificationCenter.default.post(name: Self.changedNotification, object: id)
    }
    #endif

    public func removeImage(forId id: String, directory: String = "JobIcons", storageKey: String = "jobIcon.custom.v1") {
        var map = (UserDefaults.standard.dictionary(forKey: storageKey) as? [String: String]) ?? [:]
        if let existing = map.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: directoryURL(directory).appendingPathComponent(existing))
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

    private static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" ? Character($0) : "_" }
        let out = String(cleaned)
        return out.isEmpty ? "item" : String(out.prefix(80))
    }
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
            .font(theme.words(.body, weight: .semibold))
            .tint(theme.accent)
            .cmsInspectorID("Cms.deviceSetting.preference.toggle")

            if let description, !description.isEmpty {
                Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(system: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
    @ObservedObject private var store = CmsLocalImageStore.shared
    @State private var pickedItem: PhotosPickerItem?

    var body: some View {
        let current = store.image(forId: itemId, directory: directory, storageKey: storageKey)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let current {
                    Image(cmsPlatformImage: current)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(theme.accent.opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: "photo")
                            .foregroundStyle(theme.accent)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(theme.words(.body, weight: .semibold))
                    if let description, !description.isEmpty {
                        Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
                    }
                }
                Spacer(minLength: 8)
            }
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickedItem, matching: .images, photoLibrary: .shared()) {
                    Label(current == nil ? "Choose photo" : "Change photo", systemImage: "photo.on.rectangle")
                        .font(theme.words(.subheadline, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(theme.accent)
                .cmsInspectorID("Cms.deviceSetting.localImage.pick")

                if current != nil {
                    Button(role: .destructive) {
                        store.removeImage(forId: itemId, directory: directory, storageKey: storageKey)
                    } label: {
                        Text("Remove photo")
                            .font(theme.words(.subheadline, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .cmsInspectorID("Cms.deviceSetting.localImage.remove")
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(system: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
