import Combine
import CryptoKit
import Foundation
import OSLog
import SwiftUI
#if os(iOS)
import UserNotifications
#endif

/// Deferred deep link and install attribution data supplied by an attribution provider (such as AppsFlyer).
public struct CmsAttributionData: Sendable {
    public var isFirstLaunch: Bool
    public var isNonOrganic: Bool
    public var mediaSource: String?
    public var shortlink: String?
    public var conversionInfo: [String: String]

    public init(isFirstLaunch: Bool = false, isNonOrganic: Bool = false,
                mediaSource: String? = nil, shortlink: String? = nil,
                conversionInfo: [String: String] = [:]) {
        self.isFirstLaunch = isFirstLaunch
        self.isNonOrganic = isNonOrganic
        self.mediaSource = mediaSource
        self.shortlink = shortlink
        self.conversionInfo = conversionInfo
    }
}

/// Pluggable vendor adapter for `portalConfig.analytics` (`docs/architecture/cmsAnalytics.md`).
/// Keeps `RipulAgent` free of third-party SDK dependencies: each optional provider package
/// (`RipulFirebaseAnalytics`, `RipulAppsFlyer`, `RipulFacebook`, `RipulCustomerIO`, `RipulPlotline`)
/// implements this protocol and is passed to `CmsAnalytics.start(providers:)`.
@MainActor
public protocol CmsAnalyticsProvider: AnyObject {
    /// Matches the provider key under `portalConfig.analytics.apps[].providers` (e.g. `"firebase"`, `"appsflyer"`, `"facebook"`, `"customerio"`, `"plotline"`).
    var kind: String { get }

    /// Configures the vendor SDK using the site's bundle-matched settings. Called at most once per active configuration.
    func configure(settings: [String: CmsJSON], onAttribution: @escaping @MainActor (CmsAttributionData) -> Void)

    /// Identifies the signed-in user with mapped traits.
    func identify(userId: String, traits: [String: Any])

    /// Records a named event with properties.
    func track(event: String, properties: [String: Any])

    /// Records a screen view. Default implementation is a no-op.
    func screen(name: String, properties: [String: Any])

    /// Clears the identified user on sign-out.
    func reset()

    /// Records a non-fatal error (e.g. Crashlytics). Default is a no-op.
    func recordError(domain: String, code: Int, info: [String: Any])

    /// Optional URL open hook (e.g. Facebook / AppsFlyer deep link).
    @discardableResult func handleOpenURL(_ url: URL) -> Bool

    /// Optional Universal Link / NSUserActivity hook (e.g. AppsFlyer OneLink).
    @discardableResult func handleContinueUserActivity(_ activity: NSUserActivity) -> Bool

    /// Optional APNs device token hook (e.g. AppsFlyer uninstall tracking).
    func didRegisterDeviceToken(_ token: Data)

    /// Optional FCM token hook (e.g. Customer.io push registration).
    func didReceiveFCMToken(_ token: String)

    #if os(iOS)
    /// Optional notification tap hook (e.g. Customer.io push metrics).
    func didReceiveNotificationResponse(_ response: UNNotificationResponse)
    #endif

    /// Optional app-became-active hook (e.g. AppsFlyer start / ATT).
    func onAppDidBecomeActive()

    /// Optional live attribution identifier (e.g. `AppsFlyerLib.shared().getAppsFlyerUID()`).
    var attributionId: String? { get }
}

public extension CmsAnalyticsProvider {
    func screen(name: String, properties: [String: Any]) {}
    func recordError(domain: String, code: Int, info: [String: Any]) {}
    @discardableResult func handleOpenURL(_ url: URL) -> Bool { false }
    @discardableResult func handleContinueUserActivity(_ activity: NSUserActivity) -> Bool { false }
    func didRegisterDeviceToken(_ token: Data) {}
    func didReceiveFCMToken(_ token: String) {}
    #if os(iOS)
    func didReceiveNotificationResponse(_ response: UNNotificationResponse) {}
    #endif
    func onAppDidBecomeActive() {}
    var attributionId: String? { nil }
}

/// Coordinates bundle-scoped analytics, crash reporting, in-app messaging and attribution providers
/// declared in `portalConfig.analytics`.
@MainActor
public final class CmsAnalytics {
    public static let shared = CmsAnalytics()

    private static let log = Logger(subsystem: "io.ripul.sdk", category: "analytics")
    private static let referralDefaultsKey = "io.ripul.analytics.referralCode"
    private static let markersDefaultsKey = "io.ripul.analytics.intentMarkers"

    private var registered: [any CmsAnalyticsProvider] = []
    private var activeKinds = Set<String>()
    private var configuredDigest: String?
    private var lastIdentityDigest: String?
    private var currentConfig: CmsSiteAnalytics?
    private var signedIn = false
    private(set) static var started = false

    let attributionChanged = PassthroughSubject<Void, Never>()

    private init() {}

    /// Registers the optional vendor adapters linked into this app binary.
    public static func start(providers: [any CmsAnalyticsProvider]) {
        started = true
        shared.registered = providers
    }

    /// Pending friend referral code captured from a deferred deep link (e.g. AppsFlyer OneLink)
    /// before the person completed sign-up.
    public static var referralCode: String? {
        get {
            let v = UserDefaults.standard.string(forKey: referralDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (v?.isEmpty == false) ? v : nil
        }
        set {
            if let v = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                UserDefaults.standard.set(v, forKey: referralDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: referralDefaultsKey)
            }
            shared.attributionChanged.send()
        }
    }

    /// Clears the stored referral code once consumed on sign-up.
    public static func clearReferralCode() { referralCode = nil }

    /// Live attribution id from the first active provider that supplies one (e.g. AppsFlyer UID).
    public static var attributionId: String? {
        for provider in shared.activeProviders {
            if let id = provider.attributionId, !id.isEmpty { return id }
        }
        return nil
    }

    /// Deferred deep link intent markers captured before sign-in (e.g. `"employer_invite"`).
    public static var intentMarkers: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: markersDefaultsKey) ?? [])
    }

    public static func addIntentMarker(_ name: String) {
        var set = intentMarkers
        if set.insert(name).inserted {
            UserDefaults.standard.set(Array(set).sorted(), forKey: markersDefaultsKey)
            shared.attributionChanged.send()
        }
    }

    public static func clearIntentMarker(_ name: String) {
        var set = intentMarkers
        if set.remove(name) != nil {
            UserDefaults.standard.set(Array(set).sorted(), forKey: markersDefaultsKey)
            shared.attributionChanged.send()
        }
    }

    private var activeProviders: [any CmsAnalyticsProvider] {
        registered.filter { activeKinds.contains($0.kind.lowercased()) }
    }

    /// Applies `portalConfig.analytics` for the running bundle identifier.
    /// Builds not listed in `apps[]` activate zero providers.
    func apply(_ config: CmsSiteAnalytics?, bundle: String? = Bundle.main.bundleIdentifier) {
        currentConfig = config
        guard Self.started, let config, let matched = config.providers(for: bundle), !matched.isEmpty else {
            activeKinds = []
            return
        }
        let digest = Self.configDigest(matched)
        if digest == configuredDigest && !activeKinds.isEmpty { return }
        configuredDigest = digest
        var enabled = Set<String>()
        for provider in registered {
            let kind = provider.kind.lowercased()
            guard let settings = matched[kind] else { continue }
            enabled.insert(kind)
            provider.configure(settings: settings) { [weak self] data in
                self?.handleAttribution(data)
            }
        }
        activeKinds = enabled
        if !enabled.isEmpty {
            Self.log.notice("[CMS analytics] enabled \(enabled.sorted().joined(separator: ", "), privacy: .public) for \(bundle ?? "unknown", privacy: .public)")
        }
    }

    /// Identifies the signed-in user across active providers when userId or traits change.
    func identify(userId: String, sharedTraits: [String: Any], byProvider: [String: [String: Any]] = [:]) {
        signedIn = true
        guard !activeKinds.isEmpty else { return }
        let signature = Self.identityDigest(userId: userId, shared: sharedTraits, byProvider: byProvider)
        guard signature != lastIdentityDigest else { return }
        lastIdentityDigest = signature
        for provider in activeProviders {
            let kind = provider.kind.lowercased()
            var merged = sharedTraits
            if let extra = byProvider[kind] {
                for (k, v) in extra { merged[k] = v }
            }
            provider.identify(userId: userId, traits: merged)
        }
    }

    /// Resets all active providers on sign-out.
    public static func signedOut() {
        shared.signedIn = false
        shared.lastIdentityDigest = nil
        for provider in shared.activeProviders { provider.reset() }
    }

    /// Emits an event to all active providers, applying per-provider event name overrides where specified.
    public static func track(event: String, properties: [String: Any] = [:], providerEvents: [String: String]? = nil) {
        for provider in shared.activeProviders {
            let kind = provider.kind.lowercased()
            let resolved = providerEvents?[kind] ?? event
            guard !resolved.isEmpty else { continue }
            provider.track(event: resolved, properties: properties)
        }
    }

    /// Emits a screen view (and optional mapped event) to all active providers.
    public static func screen(name: String, properties: [String: Any] = [:]) {
        for provider in shared.activeProviders {
            provider.screen(name: name, properties: properties)
        }
    }

    /// Records a non-fatal error (e.g. Crashlytics).
    public static func recordError(domain: String, code: Int, info: [String: Any] = [:]) {
        for provider in shared.activeProviders {
            provider.recordError(domain: domain, code: code, info: info)
        }
    }

    @discardableResult
    public static func handleOpenURL(_ url: URL) -> Bool {
        var handled = false
        for provider in shared.activeProviders {
            if provider.handleOpenURL(url) { handled = true }
        }
        return handled
    }

    @discardableResult
    public static func handleContinueUserActivity(_ activity: NSUserActivity) -> Bool {
        var handled = false
        for provider in shared.activeProviders {
            if provider.handleContinueUserActivity(activity) { handled = true }
        }
        return handled
    }

    public static func didRegisterDeviceToken(_ token: Data) {
        for provider in shared.activeProviders { provider.didRegisterDeviceToken(token) }
    }

    public static func didReceiveFCMToken(_ token: String) {
        for provider in shared.activeProviders { provider.didReceiveFCMToken(token) }
    }

    #if os(iOS)
    public static func didReceiveNotificationResponse(_ response: UNNotificationResponse) {
        for provider in shared.activeProviders { provider.didReceiveNotificationResponse(response) }
    }
    #endif

    public static func onAppDidBecomeActive() {
        for provider in shared.activeProviders { provider.onAppDidBecomeActive() }
    }

    /// Evaluates a site rule for a page opening.
    func pageOpened(_ slug: String) {
        guard !activeKinds.isEmpty, let config = currentConfig else { return }
        if let rule = config.screens[slug] {
            let props = CmsSiteAnalytics.resolveProperties(rule.properties)
            Self.screen(name: rule.screenName ?? slug, properties: props)
            if let event = rule.event, !event.isEmpty {
                Self.track(event: event, properties: props, providerEvents: rule.providerEvents)
            } else if !rule.providerEvents.isEmpty {
                for provider in activeProviders {
                    if let name = rule.providerEvents[provider.kind.lowercased()], !name.isEmpty {
                        provider.track(event: name, properties: props)
                    }
                }
            }
        } else {
            Self.screen(name: slug)
        }
    }

    /// Evaluates a site rule for a mutation completing or failing.
    func mutationFinished(slug: String, succeeded: Bool, params: [String: CmsJSON]?, errorMessage: String? = nil) {
        guard !activeKinds.isEmpty, let rule = currentConfig?.mutations[slug] else { return }
        var props = CmsSiteAnalytics.resolveProperties(rule.properties, values: params ?? [:])
        if !succeeded, let errorMessage, !errorMessage.isEmpty { props["error"] = errorMessage }
        if succeeded {
            if let event = rule.event, !event.isEmpty {
                Self.track(event: event, properties: props, providerEvents: rule.providerEvents)
            } else if !rule.providerEvents.isEmpty {
                for provider in activeProviders {
                    if let name = rule.providerEvents[provider.kind.lowercased()], !name.isEmpty {
                        provider.track(event: name, properties: props)
                    }
                }
            }
        } else {
            if let event = rule.onFailureEvent, !event.isEmpty {
                Self.track(event: event, properties: props, providerEvents: rule.onFailureProviderEvents)
            } else if !rule.onFailureProviderEvents.isEmpty {
                for provider in activeProviders {
                    if let name = rule.onFailureProviderEvents[provider.kind.lowercased()], !name.isEmpty {
                        provider.track(event: name, properties: props)
                    }
                }
            }
        }
    }

    /// Processes conversion / deferred deep link data from an attribution provider.
    func handleAttribution(_ data: CmsAttributionData) {
        let attr = currentConfig?.attribution
        if let installEvent = attr?.installEvent, !installEvent.isEmpty {
            Self.track(event: installEvent, properties: data.conversionInfo)
        }
        if data.isFirstLaunch && data.isNonOrganic {
            if let mediaSource = data.mediaSource, !mediaSource.isEmpty,
               let event = attr?.mediaSourceEvent, !event.isEmpty {
                Self.track(event: event, properties: ["media_source": mediaSource])
            }
            if let shortlink = data.shortlink, !shortlink.isEmpty,
               let event = attr?.referLinkEvent, !event.isEmpty {
                Self.track(event: event, properties: ["link": shortlink])
            }
            let referralKeys = attr?.referralKeys ?? ["deep_link_sub2", "uid", "af_sub1"]
            if !signedIn {
                for key in referralKeys {
                    if let value = data.conversionInfo[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                        Self.referralCode = value
                        break
                    }
                }
            }
            for marker in attr?.intentMarkers ?? [] {
                let matched = marker.keys.contains { key in
                    data.conversionInfo[key]?.lowercased() == marker.value
                }
                if matched { Self.addIntentMarker(marker.name) }
            }
        }
        attributionChanged.send()
    }

    /// Host dataset row exposed as `host:attribution`.
    static func hostRows() -> [[String: CmsJSON]] {
        var row: [String: CmsJSON] = [
            "intent_markers": .array(intentMarkers.sorted().map(CmsJSON.string))
        ]
        if let code = referralCode { row["referral_code"] = .string(code) }
        if let uid = attributionId { row["attribution_id"] = .string(uid) }
        return [row]
    }

    private static func configDigest(_ matched: [String: [String: CmsJSON]]) -> String {
        var lines: [String] = []
        for kind in matched.keys.sorted() {
            let fields = matched[kind] ?? [:]
            for key in fields.keys.sorted() {
                lines.append("\(kind).\(key)=\(String(describing: fields[key]))")
            }
        }
        return SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func identityDigest(userId: String, shared: [String: Any], byProvider: [String: [String: Any]]) -> String {
        var lines = ["id=\(userId)"]
        for key in shared.keys.sorted() { lines.append("s.\(key)=\(String(describing: shared[key]!))") }
        for provider in byProvider.keys.sorted() {
            for key in (byProvider[provider] ?? [:]).keys.sorted() {
                lines.append("\(provider).\(key)=\(String(describing: byProvider[provider]![key]!))")
            }
        }
        return SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Mounted on `CmsAppView`: keeps providers configured from `portalConfig.analytics`,
/// syncs identity from `identity.query`, emits screen/mutation events, and publishes `host:attribution`.
struct CmsAnalyticsSync: ViewModifier {
    let runtime: CmsRuntime
    let currentPage: () -> String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var config: CmsSiteAnalytics?
    @State private var lastReportedPage: String?

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.analytics) { raw in
                let parsed = CmsSiteAnalytics(raw)
                config = parsed
                CmsAnalytics.shared.apply(parsed)
                syncIdentity()
                publishAttribution()
                reportCurrentPageIfChanged()
            }
            .onReceive(runtime.queriesDidChange) { query in
                if let idQuery = config?.identity?.query, query == idQuery {
                    syncIdentity()
                }
            }
            .onReceive(runtime.pageOpenedSubject) { slug in
                if slug != lastReportedPage {
                    lastReportedPage = slug
                    CmsAnalytics.shared.pageOpened(slug)
                }
            }
            .onReceive(runtime.mutationOutcomeSubject) { outcome in
                CmsAnalytics.shared.mutationFinished(
                    slug: outcome.slug,
                    succeeded: outcome.succeeded,
                    params: outcome.params,
                    errorMessage: outcome.errorMessage
                )
            }
            .onReceive(CmsAnalytics.shared.attributionChanged) { _ in
                publishAttribution()
            }
            .onChange(of: runtime.signInGeneration) { _ in
                syncIdentity()
                publishAttribution()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    CmsAnalytics.onAppDidBecomeActive()
                    reportCurrentPageIfChanged()
                }
            }
    }

    private func syncIdentity() {
        guard let config, let idSpec = config.identity, !runtime.client.keepsNothing else { return }
        runtime.ensureLoaded(idSpec.query)
        guard let row = runtime.rowsShown(idSpec.query)?.first,
              let resolved = config.resolvedIdentity(from: row) else { return }
        CmsAnalytics.shared.identify(userId: resolved.userId, sharedTraits: resolved.shared, byProvider: resolved.byProvider)
    }

    private func publishAttribution() {
        runtime.setHostQuery("host:attribution", rows: CmsAnalytics.hostRows())
    }

    private func reportCurrentPageIfChanged() {
        guard let slug = currentPage(), !slug.isEmpty, slug != lastReportedPage else { return }
        lastReportedPage = slug
        CmsAnalytics.shared.pageOpened(slug)
    }
}
