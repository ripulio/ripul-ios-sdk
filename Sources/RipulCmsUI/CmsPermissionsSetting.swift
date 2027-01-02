import Foundation

/// What a site's page may show of what this phone lets the app do (`deviceSetting` with `setting: "permissions"`).
package enum CmsPermissionChannel: String, CaseIterable {
    case notifications, location, camera, microphone

    /// `permissionChannels` as the web reads it: in its order, notifications and location when it says none.
    static func list(_ text: String?) -> [Self] {
        let named = (text ?? "").split(separator: ",").compactMap { Self(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
        var seen = Set<Self>()
        return named.isEmpty ? [.notifications, .location] : named.filter { seen.insert($0).inserted }
    }

    var words: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// What the app's Info.plist must say for iOS to ask. It ends an app that asks without it.
    var reason: String? {
        switch self {
        case .notifications: return nil
        case .location: return "NSLocationWhenInUseUsageDescription"
        case .camera: return "NSCameraUsageDescription"
        case .microphone: return "NSMicrophoneUsageDescription"
        }
    }
}

/// `host:permissions`: how they stand, as one row any block can read, so that a site draws them as it likes and asks with `open: { permission }`
/// (docs/architecture/cmsDevicePermissions.md). What the app isn't built to ask for is left out of it.
enum CmsPermissionsRow {
    static let query = "host:permissions"

    static func row(_ said: [CmsPermissionChannel: String]) -> [String: CmsJSON] {
        var row: [String: CmsJSON] = ["id": .string("device")]
        for (channel, word) in said { row[channel.rawValue] = .string(word) }
        return row
    }
}

extension CmsPermissionChannel {
    /// iOS ends an app that asks without saying why.
    var isBuilt: Bool {
        #if os(iOS)
        reason.map { Bundle.main.object(forInfoDictionaryKey: $0) != nil } ?? true
        #else
        false
        #endif
    }

    /// Asks for it, or opens the phone's Settings once it has been asked.
    @MainActor func turnOn() {
        #if os(iOS)
        CmsPermissions.shared.turnOn(self)
        #endif
    }
}

/// One of them as the site shows it. With words of the site's own it is a switch (`permissionChannels` as a list).
struct CmsPermissionRow: Equatable, Identifiable {
    let channel: CmsPermissionChannel
    var label: String?
    var description: String?
    var icon: String?
    var id: CmsPermissionChannel { channel }

    static func read(_ json: CmsJSON?) -> [Self] {
        guard let list = json?.arrayValue else { return CmsPermissionChannel.list(json?.stringValue).map { .init(channel: $0) } }
        var seen = Set<CmsPermissionChannel>()
        let rows = list.compactMap { entry -> Self? in
            guard let o = entry.objectValue, let channel = o.string("channel").flatMap(CmsPermissionChannel.init(rawValue:)), seen.insert(channel).inserted else { return nil }
            func words(_ key: String) -> String? { o.string(key).flatMap { $0.isEmpty ? nil : $0 } }
            return .init(channel: channel, label: words("label"), description: words("description"), icon: words("icon"))
        }
        return rows.isEmpty ? read(nil) : rows
    }
}

#if os(iOS)
import AVFoundation
import Combine
import CoreLocation
import SwiftUI
import UserNotifications

/// What this phone lets the app do, and the way to change it: what nobody has been asked is asked, and the rest is changed in Settings, as iOS wants it.
/// Made by the first page that shows one of them.
@MainActor
final class CmsPermissions: ObservableObject {
    static let shared = CmsPermissions()

    enum Standing: String {
        case on = "On", off = "Off", inUse = "While using", notAsked = "Not set"
        var allows: Bool { self == .on || self == .inUse }
        /// As the row of `host:permissions` says it, on every platform.
        var said: String {
            switch self {
            case .on: return "on"
            case .off: return "off"
            case .inUse: return "in_use"
            case .notAsked: return "not_asked"
            }
        }
    }

    @Published private(set) var standing: [CmsPermissionChannel: Standing] = [:]
    private lazy var location = CLLocationManager()
    private var heard: AnyCancellable?

    private init() {
        // perf-ok: asked, or back from Settings, each an event; neither tells the app what was said
        heard = CmsNotifications.changed.merge(with: NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in })
            .receive(on: RunLoop.main)
            .sink { [weak self] in Task { await self?.look() } }
    }

    /// How these stand from now on, those the app is built for.
    func want(_ channels: [CmsPermissionChannel]) async {
        await look(channels.filter { standing[$0] == nil && $0.isBuilt })
    }

    private func look(_ channels: [CmsPermissionChannel]? = nil) async {
        for channel in channels ?? Array(standing.keys) {
            let now = await ask(about: channel)
            if standing[channel] != now { standing[channel] = now }
        }
    }

    private func ask(about channel: CmsPermissionChannel) async -> Standing {
        switch channel {
        case .notifications:
            let status = await CmsNotifications.allowed()
            return status == .notDetermined ? .notAsked : status == .denied ? .off : .on
        case .location:
            switch location.authorizationStatus {
            case .notDetermined: return .notAsked
            case .authorizedAlways: return .on
            case .authorizedWhenInUse: return .inUse
            default: return .off
            }
        case .camera, .microphone:
            switch AVCaptureDevice.authorizationStatus(for: channel == .camera ? .video : .audio) {
            case .notDetermined: return .notAsked
            case .authorized: return .on
            default: return .off
            }
        }
    }

    func turnOn(_ channel: CmsPermissionChannel) {
        Task {
            await want([channel])
            change(channel) { UIApplication.shared.open($0) }
        }
    }

    func change(_ channel: CmsPermissionChannel, open: (URL) -> Void) {
        guard standing[channel] == .notAsked else {
            let settings = channel == .notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
            if let url = URL(string: settings) { open(url) }
            return
        }
        switch channel {
        case .notifications: Task { await CmsNotifications.ask() }
        case .location: location.requestWhenInUseAuthorization()
        case .camera, .microphone:
            Task {
                _ = await AVCaptureDevice.requestAccess(for: channel == .camera ? .video : .audio)
                await look([channel])
            }
        }
    }
}

/// The row of `host:permissions` for one site's pages, from the first block that reads it.
@MainActor
final class CmsPermissionsShelf {
    private weak var runtime: CmsRuntime?
    private var heard: AnyCancellable?

    init(runtime: CmsRuntime) { self.runtime = runtime }

    func wanted() {
        guard heard == nil else { return }
        let built = CmsPermissionChannel.allCases.filter(\.isBuilt)
        runtime?.setHostQueryWaiting(CmsPermissionsRow.query)
        // perf-ok: how they stand changes only when somebody is asked, or comes back from Settings
        heard = CmsPermissions.shared.$standing.sink { [weak self] standing in
            guard built.allSatisfy({ standing[$0] != nil }) else { return }
            let said = standing.filter { built.contains($0.key) }.mapValues(\.said)
            self?.runtime?.setHostQuery(CmsPermissionsRow.query, rows: [CmsPermissionsRow.row(said)])
        }
        Task { await CmsPermissions.shared.want(built) }
    }
}

/// What it holds while the phone doesn't allow this, and nothing once it does: a button that turns it on has nothing left to do
/// (`actionType: "permission"`, with its `channel`).
struct CmsWhileNotAllowed<Content: View>: View {
    let channel: CmsPermissionChannel
    @ViewBuilder let content: () -> Content
    @ObservedObject private var phone = CmsPermissions.shared

    init(_ channel: CmsPermissionChannel, @ViewBuilder content: @escaping () -> Content) {
        (self.channel, self.content) = (channel, content)
        // Asked here and once: with nothing drawn there is nothing to appear.
        if CmsPermissions.shared.standing[channel] == nil { Task { await CmsPermissions.shared.want([channel]) } }
    }

    var body: some View {
        if phone.standing[channel]?.allows == false { content() }
    }
}

/// Each one with how it stands, and the way to change it. One the app isn't built for is left out.
struct CmsPermissionsSetting: View {
    let rows: [CmsPermissionRow]
    let heading: String?
    let label: String?
    let description: String?
    let theme: CmsPortalTheme
    @ObservedObject private var phone = CmsPermissions.shared
    @Environment(\.openURL) private var openURL

    private var shown: [CmsPermissionRow] { rows.filter(\.channel.isBuilt) }

    var body: some View {
        let worded = rows.contains { $0.label != nil }
        VStack(alignment: .leading, spacing: worded ? 10 : 0) {
            if let heading, !heading.isEmpty { CmsSettingHeading(text: heading, theme: theme) }
            if let label, !label.isEmpty {
                Text(label).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.textPrimary).padding(.bottom, 4)
            }
            ForEach(shown) { row in
                Button { phone.change(row.channel) { openURL($0) } } label: {
                    if let name = row.label { switched(row, name) } else { self.row(row.channel) }
                }
                .buttonStyle(.plain)
                .accessibilityValue(row.label == nil ? "" : isOn(row.channel) ? "On" : "Off")
                .accessibilityHint(phone.standing[row.channel] == .notAsked ? "Asks for it" : "Opens Settings")
                .cmsInspectorID("Cms.deviceSetting.permissions." + row.channel.rawValue)
                if !worded, row != shown.last { Divider() }
            }
            if let description, !description.isEmpty { CmsSettingNote(description, theme: theme).padding(.top, worded ? 0 : 8) }
        }
        .cmsSettingCard(theme, isSites: worded)
        .task { await phone.want(shown.map(\.channel)) }
        .cmsInspectorID("Cms.deviceSetting.permissions")
    }

    private func isOn(_ channel: CmsPermissionChannel) -> Bool { phone.standing[channel]?.allows == true }

    /// In the site's own words. The switch shows what the phone allows and never moves by itself: the phone asks, or its Settings open.
    private func switched(_ row: CmsPermissionRow, _ name: String) -> some View {
        HStack(spacing: 12) {
            if let icon = row.icon { CmsSettingSymbol(name: icon, theme: theme) }
            VStack(alignment: .leading, spacing: 2) {
                CmsSettingName(text: name, theme: theme, isSites: true)
                if let description = row.description { CmsSettingNote(description, theme: theme) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(name, isOn: .constant(isOn(row.channel))).labelsHidden().tint(theme.accent)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func row(_ channel: CmsPermissionChannel) -> some View {
        HStack(spacing: 8) {
            Text(channel.words).font(theme.words(.body)).foregroundStyle(theme.textPrimary)
            Spacer(minLength: 12)
            if let standing = phone.standing[channel] {
                Text(standing.rawValue).font(theme.words(.body)).foregroundStyle(theme.textSecondary)
            }
            Image(systemName: "chevron.right").font(.ripulIcon(.footnote, weight: .semibold)).foregroundStyle(.ripul(.textTertiary))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
#endif
