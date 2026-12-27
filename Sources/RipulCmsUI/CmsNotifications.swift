#if os(iOS)
import Combine
import CryptoKit
import SwiftUI
import UserNotifications

/// The notifications a site's own server sends, in its iPhone app (`portalConfig.notifications`,
/// docs/architecture/cmsNotifications.md): where this phone can be reached goes to the site's server, a tap opens the
/// page the site says, and a button runs what it says there.
///
/// An app calls `start()` as it launches, and passes on what iOS tells only an app: its token (`token(_:)`). It asks to show
/// notifications only as somebody signs in, and only where the site says so (`ask`). A step of signing up, or a
/// `deviceSetting` with `setting: "permissions"` (`CmsPermissionsSetting`), can ask at a better moment.
@MainActor
public final class CmsNotifications: NSObject {
    static let shared = CmsNotifications()

    /// `through`: the services this build can be reached by, beside Apple's own, for a site whose server sends through one
    /// (`notifications.service`): `CmsNotifications.start(through: [RipulFirebase()])`.
    public static func start(through services: [any CmsPushService] = []) {
        started = true
        self.services = services
        _ = shared
    }
    static var services: [any CmsPushService] = []
    /// An app that never starts them registers with nobody, whatever its site says.
    private(set) static var started = false

    /// This phone's token: Apple's, as the app's delegate is given it. A service the site names makes its own of it.
    public nonisolated static func token(_ apple: Data) {
        DispatchQueue.main.async {
            if apples.value != apple { apples.send(apple) }
            CmsAnalytics.didRegisterDeviceToken(apple)
        }
    }

    /// The token of whichever service the site's server sends through (Firebase's, say), as that service gives it.
    public nonisolated static func token(_ text: String) {
        DispatchQueue.main.async {
            if !text.isEmpty, tokens.value != text { tokens.send(text) }
            if !text.isEmpty { CmsAnalytics.didReceiveFCMToken(text) }
        }
    }

    /// Call it when the person signs out: the next to sign in is sent for as themselves, on the same token.
    public static func signedOut() {
        UserDefaults.standard.removeObject(forKey: sentKey)
        pressed.value = nil
    }

    nonisolated(unsafe) static let apples = CurrentValueSubject<Data?, Never>(nil)
    nonisolated(unsafe) static let tokens = CurrentValueSubject<String?, Never>(nil)
    /// One that was pressed, until there is a site to say what it opens. It often starts the app.
    static let pressed = CurrentValueSubject<Pressed?, Never>(nil)
    /// One that came with the app open.
    static let arrived = PassthroughSubject<Pressed, Never>()
    /// Allowed, or not, since it was last looked at.
    static let changed = PassthroughSubject<Void, Never>()

    struct Pressed {
        var values: [String: CmsJSON]
        var category: String
        var button: String?
        var at = Date()
    }

    private nonisolated static let sentKey = "io.ripul.notifications.sent", buttonPrefix = "ripul.site."

    private override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        // An app with a delegate of its own hands a press on: `opened(_:)`.
        if center.delegate == nil || center.delegate is CmsPlaceReminders { center.delegate = self }
    }

    // MARK: Allowed

    static func allowed() async -> UNAuthorizationStatus { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }

    /// Asks once. After a no, only Settings can change it.
    static func ask() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        changed.send()
    }

    /// Apple wants to be asked for the token each time an app starts, and gives one only to an app built for it.
    static func register() async {
        guard started, [.authorized, .provisional, .ephemeral].contains(await allowed()) else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// Apple's token as the site's server can use it: as it is, or as the service it sends through has it. A build that can't
    /// be reached the way the site says tells its server nothing: Apple's token would look like an address there.
    static func address(_ apple: Data, for site: CmsSiteNotifications) {
        guard let through = site.service else { return token(apple.map { String(format: "%02x", $0) }.joined()) }
        guard let service = services.first(where: { $0.kind == through.kind }) else {
            return CmsFeatureLog.logger.error("[CMS notifications] the site sends its notifications through \(through.kind, privacy: .public), and this build has no part for it")
        }
        guard let settings = through.settings(for: Bundle.main.bundleIdentifier) else {
            return CmsFeatureLog.logger.error("[CMS notifications] the site has no \(through.kind, privacy: .public) settings for \(Bundle.main.bundleIdentifier ?? "this build", privacy: .public)")
        }
        service.register(apple, settings: settings) { token($0) }
    }

    // MARK: The site's

    /// iOS shows a button only if it knew of it before the notification came, so they are told to it as the site is read.
    /// It keeps them with the app closed.
    static func offer(_ site: CmsSiteNotifications) async {
        let center = UNUserNotificationCenter.current()
        let ours = site.kinds.filter { !$0.buttons.isEmpty }.map { kind in
            UNNotificationCategory(identifier: kind.name, actions: kind.buttons.map {
                UNNotificationAction(identifier: buttonPrefix + $0.label, title: $0.label, options: $0.open == nil ? [] : .foreground)
            }, intentIdentifiers: [])
        }
        let others = await center.notificationCategories().filter { known in !ours.contains { $0.identifier == known.identifier } }
        center.setNotificationCategories(others.union(ours))
    }

    /// The site's action is told of this phone once for each person, and again when its token changes.
    static func wasSent(_ token: String, to site: String, for person: String) -> Bool {
        (UserDefaults.standard.dictionary(forKey: sentKey) as? [String: String])?[site] == mark(token, person)
    }
    static func sent(_ token: String, to site: String, for person: String) {
        var kept = UserDefaults.standard.dictionary(forKey: sentKey) as? [String: String] ?? [:]
        kept[site] = mark(token, person)
        UserDefaults.standard.set(kept, forKey: sentKey)
    }
    /// Neither of them is kept as it is.
    private static func mark(_ token: String, _ person: String) -> String {
        SHA256.hash(data: Data((person + "\n" + token).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Told by iOS

    /// Opens what a press on one of the site's asks for, once its site is there. False when it isn't one: nobody sent it.
    @discardableResult
    public nonisolated static func opened(_ response: UNNotificationResponse) -> Bool {
        DispatchQueue.main.async { CmsAnalytics.didReceiveNotificationResponse(response) }
        if CmsPlaceReminders.opened(response) { return true }
        guard var said = read(response.notification) else { return false }
        let action = response.actionIdentifier
        if action != UNNotificationDefaultActionIdentifier {
            // Put away: by one of its buttons, or by the person.
            guard action.hasPrefix(buttonPrefix) else { return true }
            said.button = String(action.dropFirst(buttonPrefix.count))
        }
        DispatchQueue.main.async { pressed.send(said) }
        return true
    }

    private nonisolated static func read(_ notification: UNNotification) -> Pressed? {
        let content = notification.request.content
        guard notification.request.trigger is UNPushNotificationTrigger else { return nil }
        return Pressed(values: CmsSiteNotifications.values(content.userInfo), category: content.categoryIdentifier)
    }
}

/// A service a site's server may send its notifications through, other than Apple's own. It has a token of its own for each
/// phone, made of Apple's, so it is a part an app's build has: Firebase's is Ripul's `RipulFirebase` package.
@MainActor
public protocol CmsPushService: AnyObject {
    /// What a site calls it: `notifications.service.kind`.
    var kind: String { get }
    /// Apple's token for this phone, and what the site says the service knows this build by. `given` takes the service's own
    /// token, and each later one it makes.
    func register(_ apple: Data, settings: [String: String], given: @escaping @MainActor (String) -> Void)
}

extension CmsNotifications: UNUserNotificationCenterDelegate {
    /// Answered on the main thread: UIKit ends an app that answers on another, just as somebody presses a button.
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                                   withCompletionHandler done: @escaping () -> Void) {
        Self.opened(response)
        DispatchQueue.main.async(execute: done)
    }

    /// Shown with the app open too. The page under it may be about the same thing, so what the site names is read again.
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                                   withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        let said = Self.read(notification)
        DispatchQueue.main.async {
            if let said { Self.arrived.send(said) }
            done([.banner, .list, .sound])
        }
    }
}

/// On `CmsAppView`: what a press asks for, the buttons, and where this phone can be reached.
struct CmsNotificationSync: ViewModifier {
    let runtime: CmsRuntime
    @Environment(\.scenePhase) private var scenePhase
    @State private var site: CmsSiteNotifications?
    @State private var known = false
    @State private var telling: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.notifications) { raw in
                guard CmsNotifications.started, let raw else { return }
                site = CmsSiteNotifications(raw)
                known = true
                follow(CmsNotifications.pressed.value)
                guard let site else { return }
                address()
                Task {
                    await CmsNotifications.offer(site)
                    if site.register != nil { await CmsNotifications.register() }
                }
                tell()
                ask()
            }
            .onReceive(CmsNotifications.pressed) { follow($0) }
            .onReceive(CmsNotifications.arrived) { said in
                for query in site?.kind(of: said.values, category: said.category)?.refetch ?? [] { runtime.invalidate(query) }
            }
            .onReceive(CmsNotifications.tokens) { _ in tell() }
            .onReceive(CmsNotifications.apples) { _ in address() }
            .onChange(of: runtime.signInGeneration) { _ in
                tell()
                ask()
            }
            .onReceive(CmsNotifications.changed) { register() }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                // Back from being asked, or from Settings: neither tells the app anything.
                register()
                tell()
            }
            .onDisappear { telling?.cancel() }
    }

    private func address() { if let site, site.register != nil, let apple = CmsNotifications.apples.value { CmsNotifications.address(apple, for: site) } }

    private func register() { if site?.register != nil { Task { await CmsNotifications.register() } } }

    /// Where the site says so, with somebody signed in and its first page there to see.
    private func ask() {
        guard site?.asksSignedIn == true, !runtime.client.keepsNothing, let person = runtime.person else { return }
        Task { @MainActor in
            await runtime.client.launchSession?.opened()
            guard await CmsNotifications.allowed() == .notDetermined, runtime.person == person else { return }
            await CmsNotifications.ask()
        }
    }

    /// What was pressed, by what the site says now. Ten minutes later nobody is waiting for it.
    private func follow(_ said: CmsNotifications.Pressed?) {
        guard known, let said else { return }
        CmsNotifications.pressed.value = nil
        guard let site, Date().timeIntervalSince(said.at) < 600 else { return }
        let wanted = site.wants(said.button, values: said.values, category: said.category).filter { runtime.queryDefs[$0] != nil }
        guard !wanted.isEmpty else { return follow(said, site) }
        // Something it doesn't carry: which break is under way, say. A query of the site's knows.
        Task { @MainActor in
            await runtime.client.launchSession?.opened()
            var said = said
            for query in wanted {
                runtime.ensureLoaded(query)
                await runtime.rows(query, differFrom: nil, orFails: true)
                for (column, value) in runtime.rowsShown(query)?.first ?? [:] { said.values[query + "." + column] = value }
            }
            follow(said, site)
        }
    }

    private func follow(_ said: CmsNotifications.Pressed, _ site: CmsSiteNotifications) {
        switch site.press(said.button, values: said.values, category: said.category) {
        case .page(let link, let when): CmsWidgetLink.pressed(link, when: when, at: said.at)
        case .address(let url):
            if runtime.siteLinks.link(for: url) != nil { _ = CmsSiteLinks.open(url) } else if url.scheme?.lowercased() == "https" { UIApplication.shared.open(url) }
        case .nothing: break
        }
        CmsFeatureLog.logger.notice("[CMS notifications] one was pressed\(said.button == nil ? "" : ", by a button", privacy: .public)")
    }

    /// Hands this phone's token to the site's server, for whoever is signed in. One that doesn't arrive goes the next time
    /// the app is opened.
    private func tell() {
        guard CmsNotifications.started, let site, let token = CmsNotifications.tokens.value, let (run, inputs) = site.telling(token),
              !runtime.client.keepsNothing, let person = runtime.person, !CmsNotifications.wasSent(token, to: runtime.cmsId, for: person) else { return }
        telling?.cancel()
        telling = Task { @MainActor in
            // Several of the things this waits on often happen together.
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await runtime.client.launchSession?.opened()
            guard !Task.isCancelled, runtime.person == person else { return }
            if case .success = await runtime.runMutationResult(run, params: CmsRuntime.textParams(inputs)) {
                CmsNotifications.sent(token, to: runtime.cmsId, for: person)
                CmsFeatureLog.logger.notice("[CMS notifications] the site's server knows this phone")
            } else {
                CmsFeatureLog.logger.error("[CMS notifications] the site's server wasn't told of this phone")
            }
        }
    }
}
#endif
