#if os(iOS)
import Combine
import CoreLocation
import SwiftUI
import UserNotifications

/// Reminds somebody at their own places (`portalConfig.placeReminders`, docs/architecture/cmsPlaceReminders.md).
///
/// iOS does the watching: it costs no battery of the app's own, and it starts the app, with nobody looking, as somebody
/// arrives or leaves. The places and how things stood are kept on the phone for that moment, and nothing of where a
/// person is leaves it. Off until they turn it on (`deviceSetting` with `setting: "placeReminders"`).
///
/// An app calls `start()` as it launches: iOS tells it what happened then, or never.
@MainActor
public final class CmsPlaceReminders: NSObject {
    public static let shared = CmsPlaceReminders()

    public static func start() {
        started = true
        _ = shared
    }
    /// An app that never starts them has no location manager of theirs, whatever its site says.
    private(set) static var started = false

    /// Forgets the places and stops watching, and what was to be said of the person's own later (`CmsTimeReminders`). What was
    /// copied into their calendar stays there, and is let go of (`CmsCalendarCopyKeeper`). Call it when the person signs out.
    public static func signedOut() {
        CmsTimeReminders.forget()
        Task { await CmsCalendarCopyKeeper.shared.leave() }
        if started { shared.watch(nil) }
    }

    private nonisolated static let prefix = "ripul.place.", linksKey = "ripul.links"
    private let location = CLLocationManager()
    /// What is watched now, as this launch knows it. A launch by iOS reads it back.
    private var kept: CmsKeptPlaces?
    private var known = false
    /// Turned on or off, or allowed differently in Settings.
    static let changed = PassthroughSubject<Void, Never>()

    private override init() {
        super.init()
        location.delegate = self
        let center = UNUserNotificationCenter.current()
        // An app with a delegate of its own hands a press on: `opened(_:)`.
        if center.delegate == nil { center.delegate = self }
    }

    // MARK: Allowed

    enum Allowed { case yes, notAsked, inUseOnly, no, cannot }

    var allowed: Allowed {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return .cannot }
        switch location.authorizationStatus {
        case .authorizedAlways: return .yes
        case .authorizedWhenInUse: return .inUseOnly
        case .notDetermined: return .notAsked
        default: return .no
        }
    }

    nonisolated static func isOn(_ setting: String) -> Bool { UserDefaults.standard.bool(forKey: "io.ripul.after.\(setting).on") }

    /// Turns reminders on, asking for what they need: to show a notification, then for the place with the app away.
    func turn(_ on: Bool, _ setting: String) {
        UserDefaults.standard.set(on, forKey: "io.ripul.after.\(setting).on")
        Self.changed.send()
        guard on else { return }
        Task {
            guard allowed != .cannot else { return }
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            if [.notAsked, .inUseOnly].contains(allowed) { location.requestAlwaysAuthorization() }
            Self.changed.send()
        }
    }

    /// Why somebody who turned them on would hear nothing, and whether their Settings can change it.
    func inTheWay() async -> (words: String, settings: Bool)? {
        switch allowed {
        // As on the simulator of iOS 27.0.
        case .cannot: return ("This device can't watch for places.", false)
        case .inUseOnly, .no: return ("Your phone only watches for places when Location is set to Always for this app.", true)
        case .yes, .notAsked:
            let shown = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            return shown == .denied ? ("Notifications are off for this app, so you wouldn't see a reminder.", true) : nil
        }
    }

    // MARK: Watching

    /// A site that reminds nobody any more, or somebody who turned them off: its places go, and no other site's.
    func letGo(of site: String) {
        Task {
            await read()
            if kept?.site == site { watch(nil) }
        }
    }

    /// Stops watching the places an app of this one's name left behind (`CmsEarlierApp`): every one that isn't a site's own. iOS
    /// lets an app watch twenty, and goes on starting it for each of them. `moves`: for somebody on the move as well.
    static func letGoOfOthers(moves: Bool) {
        let location = started ? shared.location : CLLocationManager()
        let others = location.monitoredRegions.filter { !$0.identifier.hasPrefix(prefix) }
        for region in others { location.stopMonitoring(for: region) }
        if moves { location.stopMonitoringSignificantLocationChanges() }
        if !others.isEmpty { CmsFeatureLog.logger.notice("[CMS places] let go of \(others.count, privacy: .public) an earlier app watched") }
    }

    /// What an earlier launch kept, once.
    private func read() async {
        guard !known else { return }
        let was = await CmsKeptPlacesFile.read()
        if !known { (kept, known) = (was, true) }
    }

    /// Watches these places and no others, or none.
    func watch(_ next: CmsKeptPlaces?) {
        guard !known || next != kept else { return }
        let first = !known
        (kept, known) = (next, true)
        CmsKeptPlacesFile.write(next)
        guard first || next != nil || !location.monitoredRegions.isEmpty else { return }
        let radius = next.flatMap { CmsPlaceReminder($0.reminder)?.radius } ?? 0
        let wanted = Dictionary((next?.places ?? []).map { (Self.prefix + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var watched = Set<String>()
        for case let region as CLCircularRegion in location.monitoredRegions where region.identifier.hasPrefix(Self.prefix) {
            if let place = wanted[region.identifier], region.radius == radius,
               abs(region.center.latitude - place.latitude) < 0.000_01, abs(region.center.longitude - place.longitude) < 0.000_01 {
                watched.insert(region.identifier)
            } else {
                location.stopMonitoring(for: region)
            }
        }
        for (id, place) in wanted where !watched.contains(id) {
            let region = CLCircularRegion(center: .init(latitude: place.latitude, longitude: place.longitude), radius: radius, identifier: id)
            location.startMonitoring(for: region)
        }
        CmsFeatureLog.logger.notice("[CMS places] watching \(wanted.count, privacy: .public), \(watched.count, privacy: .public) of them already")
    }

    private func happened(at region: CLRegion, arriving: Bool) {
        guard region.identifier.hasPrefix(Self.prefix) else { return }
        let id = String(region.identifier.dropFirst(Self.prefix.count))
        Task {
            await read()
            guard let kept, let reminder = CmsPlaceReminder(kept.reminder), Self.isOn(reminder.setting),
                  let note = kept.note(arriving: arriving, at: id), Self.isNew(id, arriving: arriving) else { return }
            await show(note, at: id, arriving: arriving)
        }
    }

    /// Somebody at the edge of a place goes in and out of it: the same thing is said once in ten minutes.
    private static func isNew(_ id: String, arriving: Bool, now: Date = Date()) -> Bool {
        let store = UserDefaults.standard, key = "io.ripul.places.said", name = (arriving ? "in." : "out.") + id
        var said = (store.dictionary(forKey: key) as? [String: Date] ?? [:]).filter { now.timeIntervalSince($0.value) < 600 }
        defer { store.set(said, forKey: key) }
        guard said[name] == nil else { return false }
        said[name] = now
        return true
    }

    private func show(_ note: CmsKeptPlaces.Note, at id: String, arriving: Bool) async {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (note.title, note.body, .default)
        var links: [String: Data] = [:]
        links["tap"] = note.open.flatMap { Self.packed($0, when: nil) }
        for (n, button) in note.buttons.enumerated() { links["button.\(n)"] = Self.packed(button.link, when: button.when) }
        content.userInfo = [Self.linksKey: links]
        if !note.buttons.isEmpty {
            // The words of a button are the site's, so its kind of notification is made as it is needed.
            let category = Self.prefix + (arriving ? "arrive" : "leave")
            let actions = note.buttons.enumerated().map { UNNotificationAction(identifier: "button.\($0.offset)", title: $0.element.label, options: .foreground) }
            let others = await center.notificationCategories().filter { $0.identifier != category }
            center.setNotificationCategories(others.union([UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [])]))
            content.categoryIdentifier = category
        }
        // One at a time for a place: leaving it takes away the word that somebody had arrived.
        try? await center.add(UNNotificationRequest(identifier: Self.prefix + id, content: content, trigger: nil))
        CmsFeatureLog.logger.notice("[CMS places] said something on \(arriving ? "arriving" : "leaving", privacy: .public)")
    }

    /// What a notification carries for a press on it: read again by `opened(_:)`.
    static func pressing(_ link: CmsWidgetLink?) -> [AnyHashable: Any] {
        link.flatMap { packed($0, when: nil) }.map { [linksKey: ["tap": $0]] } ?? [:]
    }

    // MARK: Answered

    private struct Packed: Codable { var link: CmsWidgetLink; var when: CmsJSON? }

    private static func packed(_ link: CmsWidgetLink, when: CmsJSON?) -> Data? { try? JSONEncoder().encode(Packed(link: link, when: when)) } // main-thread-ok: a few values, once for a notification

    /// Opens what a press on one of these notifications asks for. False when it isn't one of them.
    @discardableResult
    public nonisolated static func opened(_ response: UNNotificationResponse) -> Bool {
        guard let links = response.notification.request.content.userInfo[linksKey] as? [String: Data] else { return false }
        let pressed = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? "tap" : response.actionIdentifier
        guard let data = links[pressed], let packed = try? JSONDecoder().decode(Packed.self, from: data) else { return true } // main-thread-ok: a few values, on a press
        // An app with a delegate of its own may be on another thread here, and the pages follow this one.
        if Thread.isMainThread { CmsWidgetLink.pressed(packed.link, when: packed.when) } else {
            DispatchQueue.main.async { CmsWidgetLink.pressed(packed.link, when: packed.when) }
        }
        return true
    }
}

extension CmsPlaceReminders: @preconcurrency CLLocationManagerDelegate {
    public func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) { happened(at: region, arriving: true) }
    public func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) { happened(at: region, arriving: false) }
    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { Self.changed.send() }
    public func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        CmsFeatureLog.logger.error("[CMS places] iOS isn't watching one: \(error.localizedDescription, privacy: .public)")
    }
}

extension CmsPlaceReminders: UNUserNotificationCenterDelegate {
    /// Answered on the main thread, and so not with the `async` form of it: UIKit ends an app that answers on another
    /// ("Call must be made on main thread"), just as somebody presses a button.
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                                   withCompletionHandler done: @escaping () -> Void) {
        Self.opened(response)
        DispatchQueue.main.async(execute: done)
    }
    /// Shown with the app open too: somebody reading it as they walk in still wants to know.
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                                   withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async { done([.banner, .sound]) }
    }
}

/// The places on the phone, readable when iOS starts the app with the screen locked. One thing at a time, in turn.
private enum CmsKeptPlacesFile {
    private static let turn = DispatchQueue(label: "io.ripul.places", qos: .utility)

    private static var url: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("ripul-places.json")
    }

    static func read() async -> CmsKeptPlaces? {
        await withCheckedContinuation { answer in
            turn.async {
                let data = url.flatMap { try? Data(contentsOf: $0) } // main-thread-ok: on a queue of its own
                answer.resume(returning: data.flatMap { try? JSONDecoder().decode(CmsKeptPlaces.self, from: $0) }) // main-thread-ok: as above
            }
        }
    }

    static func write(_ kept: CmsKeptPlaces?) {
        turn.async {
            guard let url else { return }
            guard let kept, let data = try? JSONEncoder().encode(kept) else { try? FileManager.default.removeItem(at: url); return } // main-thread-ok: as above
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) // main-thread-ok: as above
        }
    }
}

/// On `CmsAppView`: keeps the places watched in step with the site and the person's rows while the app is open.
struct CmsPlaceReminderSync: ViewModifier {
    let runtime: CmsRuntime
    @Environment(\.scenePhase) private var scenePhase
    @State private var reminder: CmsPlaceReminder?
    @State private var pending: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.placeReminders) { raw in
                guard CmsPlaceReminders.started, let raw else { return }
                reminder = CmsPlaceReminder(raw)
                if reminder == nil { CmsPlaceReminders.shared.letGo(of: runtime.cmsId) } else { follow() }
            }
            .onReceive(CmsPlaceReminders.changed) { follow() }
            .onReceive(runtime.queriesDidChange) { slug in
                if let reminder, slug == reminder.query || reminder.states.contains(slug) { follow() }
            }
            .onChange(of: scenePhase) { phase in if phase == .active { follow() } }
            .onDisappear { pending?.cancel() }
    }

    /// Several rows often land together, and one write follows them.
    private func follow() {
        guard reminder != nil else { return }
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let reminder, let raw = runtime.placeReminders.value else { return }
            let places = CmsPlaceReminders.shared
            guard CmsPlaceReminders.isOn(reminder.setting), places.allowed == .yes, !runtime.client.keepsNothing else { places.letGo(of: runtime.cmsId); return }
            for query in [reminder.query] + reminder.states { runtime.ensureLoaded(query) }
            // Until they have been read, what was watched before still is.
            guard let rows = runtime.rowsShown(reminder.query) else { return }
            var stood: [String: CmsJSON] = [:]
            for query in reminder.states {
                guard let shown = runtime.rowsShown(query) else { return }
                stood[query] = reminder.stands(query, shown)
            }
            places.watch(CmsKeptPlaces(site: runtime.cmsId, reminder: raw, places: reminder.places(rows), rows: stood))
        }
    }
}

/// The switch for them, on a page of the site: off until somebody turns it on, and it says what is in the way.
struct CmsPlaceReminderSetting: View {
    let key: String
    let label: String
    let description: String?
    let theme: CmsPortalTheme
    @State private var on: Bool
    @State private var inTheWay: (words: String, settings: Bool)?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    init(key: String, label: String, description: String?, theme: CmsPortalTheme) {
        self.key = key
        self.label = label
        self.description = description
        self.theme = theme
        _on = State(initialValue: CmsPlaceReminders.isOn(key))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(label, isOn: Binding(get: { on }, set: { next in on = next; CmsPlaceReminders.shared.turn(next, key) }))
                .font(theme.words(.body, weight: .semibold))
                .tint(theme.accent)
                .cmsInspectorID("Cms.deviceSetting.placeReminders.toggle")
            if let description, !description.isEmpty {
                Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
            }
            if on, let inTheWay {
                Text(inTheWay.words).font(theme.words(.footnote)).foregroundStyle(.ripul(.text))
                if inTheWay.settings {
                    Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                        .font(theme.words(.footnote, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .cmsInspectorID("Cms.deviceSetting.placeReminders.settings")
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(system: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task { await look() }
        .onReceive(CmsPlaceReminders.changed) { Task { await look() } }
        // Back from Settings: turning notifications on there tells the app nothing.
        .onChange(of: scenePhase) { phase in if phase == .active { Task { await look() } } }
        .cmsInspectorID("Cms.deviceSetting.placeReminders")
    }

    private func look() async { inTheWay = await CmsPlaceReminders.shared.inTheWay() }
}
#endif
