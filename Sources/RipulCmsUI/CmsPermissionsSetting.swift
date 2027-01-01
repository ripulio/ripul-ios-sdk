import Foundation

/// What a site's page may show of what this phone lets the app do (`deviceSetting` with `setting: "permissions"`).
enum CmsPermissionChannel: String, CaseIterable {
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
import CoreLocation
import SwiftUI
import UserNotifications

/// Each one with how it stands, and the way to change it: what nobody has been asked is asked here, and the rest is
/// changed in Settings, as iOS wants it. One the app isn't built for is left out.
struct CmsPermissionsSetting: View {
    let rows: [CmsPermissionRow]
    let heading: String?
    let label: String?
    let description: String?
    let theme: CmsPortalTheme
    @State private var standing: [CmsPermissionChannel: Standing] = [:]
    @State private var location = CLLocationManager()
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    enum Standing: String { case on = "On", off = "Off", inUse = "While using", notAsked = "Not set" }

    private var shown: [CmsPermissionRow] {
        rows.filter { $0.channel.reason.map { Bundle.main.object(forInfoDictionaryKey: $0) != nil } ?? true }
    }

    var body: some View {
        let worded = rows.contains { $0.label != nil }
        VStack(alignment: .leading, spacing: worded ? 10 : 0) {
            if let heading, !heading.isEmpty { CmsSettingHeading(text: heading, theme: theme) }
            if let label, !label.isEmpty {
                Text(label).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.textPrimary).padding(.bottom, 4)
            }
            ForEach(shown) { row in
                Button { change(row.channel) } label: {
                    if let name = row.label { switched(row, name) } else { self.row(row.channel) }
                }
                .buttonStyle(.plain)
                .accessibilityValue(row.label == nil ? "" : isOn(row.channel) ? "On" : "Off")
                .accessibilityHint(standing[row.channel] == .notAsked ? "Asks for it" : "Opens Settings")
                .cmsInspectorID("Cms.deviceSetting.permissions." + row.channel.rawValue)
                if !worded, row != shown.last { Divider() }
            }
            if let description, !description.isEmpty { CmsSettingNote(description, theme: theme).padding(.top, worded ? 0 : 8) }
        }
        .cmsSettingCard(theme, isSites: worded)
        .task { await look() }
        .onReceive(CmsNotifications.changed) { Task { await look() } }
        // Asked, or back from Settings: neither tells the app.
        .onChange(of: scenePhase) { phase in if phase == .active { Task { await look() } } }
        .cmsInspectorID("Cms.deviceSetting.permissions")
    }

    private func isOn(_ channel: CmsPermissionChannel) -> Bool { [.on, .inUse].contains(standing[channel]) }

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
            if let standing = standing[channel] {
                Text(standing.rawValue).font(theme.words(.body)).foregroundStyle(theme.textSecondary)
            }
            Image(systemName: "chevron.right").font(.ripulIcon(.footnote, weight: .semibold)).foregroundStyle(.ripul(.textTertiary))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func look() async {
        var now: [CmsPermissionChannel: Standing] = [:]
        for channel in shown.map(\.channel) {
            switch channel {
            case .notifications:
                let status = await CmsNotifications.allowed()
                now[channel] = status == .notDetermined ? .notAsked : status == .denied ? .off : .on
            case .location:
                switch location.authorizationStatus {
                case .notDetermined: now[channel] = .notAsked
                case .authorizedAlways: now[channel] = .on
                case .authorizedWhenInUse: now[channel] = .inUse
                default: now[channel] = .off
                }
            case .camera, .microphone:
                switch AVCaptureDevice.authorizationStatus(for: channel == .camera ? .video : .audio) {
                case .notDetermined: now[channel] = .notAsked
                case .authorized: now[channel] = .on
                default: now[channel] = .off
                }
            }
        }
        standing = now
    }

    private func change(_ channel: CmsPermissionChannel) {
        guard standing[channel] == .notAsked else {
            let settings = channel == .notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
            if let url = URL(string: settings) { openURL(url) }
            return
        }
        switch channel {
        case .notifications: Task { await CmsNotifications.ask() }
        case .location: location.requestWhenInUseAuthorization()
        case .camera, .microphone:
            Task {
                _ = await AVCaptureDevice.requestAccess(for: channel == .camera ? .video : .audio)
                await look()
            }
        }
    }
}
#endif
