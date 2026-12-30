import Foundation

/// Swift twin of `cmsOnboarding.ts`: a site's first-run onboarding flow
/// (`portalConfig.onboarding`, docs/architecture/cmsOnboarding.md).
/// Held to `cmsOnboarding.cases.json` in `CmsOnboardingTests`.
public struct CmsSiteOnboarding: Codable, Equatable, Sendable {
    public enum Platform: String, Codable, Equatable, Sendable {
        case web
        case native
    }

    public var pageSlug: String
    public var version: Int?
    public var platforms: [Platform]?

    public init(pageSlug: String, version: Int? = nil, platforms: [Platform]? = nil) {
        self.pageSlug = pageSlug
        self.version = version
        self.platforms = platforms
    }

    /// Decode leniently from `portalConfig.onboarding` JSON. Nil when absent or invalid.
    public init?(_ json: CmsJSON?) {
        guard let obj = json?.objectValue,
              let rawSlug = obj.string("pageSlug")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSlug.isEmpty else { return nil }
        pageSlug = rawSlug
        if let rawVersion = obj["version"]?.doubleValue, rawVersion.isFinite {
            version = Int(floor(rawVersion))
        } else {
            version = nil
        }
        if let arr = obj["platforms"]?.arrayValue {
            let parsed = arr.compactMap { $0.stringValue.flatMap(Platform.init(rawValue:)) }
            platforms = parsed
        } else {
            platforms = nil
        }
    }

    /// Normalized positive integer version (default 1).
    public var normalizedVersion: Int {
        guard let version, version >= 1 else { return 1 }
        return version
    }

    /// Storage key matching `onboardingStorageKey` on web (`ripul.siteOnboarding:<cmsId>`).
    public static func storageKey(cmsId: String) -> String {
        "ripul.siteOnboarding:\(cmsId)"
    }

    /// Whether `config` applies on `platform`.
    public static func applies(_ config: CmsSiteOnboarding?, platform: Platform) -> Bool {
        guard let config, !config.pageSlug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard let platforms = config.platforms, !platforms.isEmpty else { return true }
        return platforms.contains(platform)
    }

    /// Whether this device must run onboarding on `platform`.
    public static func needsOnboarding(
        _ config: CmsSiteOnboarding?,
        platform: Platform,
        completedVersion: Int?
    ) -> Bool {
        guard applies(config, platform: platform), let config else { return false }
        let done = completedVersion ?? 0
        return done < config.normalizedVersion
    }

    /// Clean a post-onboarding page slug. Returns nil when blank or containing
    /// unresolved template tokens (`@query.col` or `{col}`).
    public static func resolveTargetSlug(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("@") || trimmed.contains("{") || trimmed.contains("}") { return nil }
        return trimmed
    }
}

/// Card/button action for completing or replaying a site's onboarding flow.
package enum CmsOnboardingAction: Equatable, Sendable {
    case complete(page: String?, tab: String?)
    case reset

    init?(_ json: CmsJSON?) {
        guard let obj = json?.objectValue, let action = obj.string("action") else { return nil }
        switch action {
        case "complete":
            let page = obj.string("page")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let tab = obj.string("tab")?.trimmingCharacters(in: .whitespacesAndNewlines)
            self = .complete(
                page: page.flatMap { $0.isEmpty ? nil : $0 },
                tab: tab.flatMap { $0.isEmpty ? nil : $0 }
            )
        case "reset":
            self = .reset
        default:
            return nil
        }
    }
}

/// Per-device onboarding completion persistence (UserDefaults, keyed by `cmsId`).
enum CmsOnboardingStore {
    static func completedVersion(cmsId: String, defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: CmsSiteOnboarding.storageKey(cmsId: cmsId))
    }

    static func markCompleted(cmsId: String, version: Int, defaults: UserDefaults = .standard) {
        defaults.set(max(1, version), forKey: CmsSiteOnboarding.storageKey(cmsId: cmsId))
    }

    static func reset(cmsId: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: CmsSiteOnboarding.storageKey(cmsId: cmsId))
    }
}
