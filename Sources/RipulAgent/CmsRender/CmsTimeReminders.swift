#if os(iOS)
import SwiftUI
import UserNotifications

/// Reminds somebody before something of theirs (`portalConfig.reminders`, docs/architecture/cmsTimeReminders.md). iOS keeps the
/// notifications and shows them with the app closed; they follow the site's rows while it is open.
@MainActor
enum CmsTimeReminders {
    private nonisolated static let prefix = "ripul.time."

    /// Keeps these and no others of this site's. One that is there already, unchanged, stays as it is.
    static func keep(_ notes: [CmsTimeReminder.Note], for site: String) async {
        let center = UNUserNotificationCenter.current(), mine = prefix + site + "/"
        let wanted = Dictionary(notes.prefix(CmsTimeReminder.most).map { (mine + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let waiting = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(mine) }
        let gone = waiting.map(\.identifier).filter { wanted[$0] == nil }
        if !gone.isEmpty { center.removePendingNotificationRequests(withIdentifiers: gone) }
        guard !wanted.isEmpty else { return }
        // Asked for at the first thing there is to remind of, and never before.
        var allowed = await center.notificationSettings().authorizationStatus
        if allowed == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            allowed = await center.notificationSettings().authorizationStatus
        }
        guard allowed != .denied, allowed != .notDetermined else { return }
        let there = Dictionary(waiting.map { ($0.identifier, $0.content.userInfo[stampKey] as? String) }, uniquingKeysWith: { first, _ in first })
        for (id, note) in wanted {
            let stamp = "\(note.at.timeIntervalSince1970)|\(note.title)|\(note.body)"
            guard there[id] != .some(.some(stamp)) else { continue }
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.sound) = (note.title, note.body, .default)
            content.userInfo = CmsPlaceReminders.pressing(note.link).merging([stampKey: stamp]) { first, _ in first }
            // By the clock of the place the phone is in: a moment, not a time of day.
            let left = note.at.timeIntervalSinceNow
            guard left > 0 else { continue }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, left), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
        CmsFeatureLog.logger.notice("[CMS reminders] \(wanted.count, privacy: .public) to come")
    }
    private nonisolated static let stampKey = "ripul.stamp"

    /// Nobody is signed in any more, or somebody else is.
    static func forget() {
        let center = UNUserNotificationCenter.current()
        Task {
            let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
    }
}

/// On `CmsAppView`.
struct CmsTimeReminderSync: ViewModifier {
    let runtime: CmsRuntime
    @Environment(\.scenePhase) private var scenePhase
    @State private var reminders = [CmsTimeReminder]()
    @State private var pending: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.reminders) { raw in
                guard let raw else { return }
                let next = CmsTimeReminder.list(raw)
                // A site that has none any more lets go of what it had.
                if next.isEmpty, !reminders.isEmpty { Task { await CmsTimeReminders.keep([], for: runtime.cmsId) } }
                reminders = next
                follow()
            }
            .onReceive(runtime.queriesDidChange) { slug in if reminders.contains(where: { $0.query == slug }) { follow() } }
            .onChange(of: scenePhase) { phase in if phase == .active { follow() } }
            .onChange(of: runtime.signInGeneration) { _ in
                CmsTimeReminders.forget()
                follow()
            }
            .onDisappear { pending?.cancel() }
    }

    /// Several rows often land together, and one look follows them.
    private func follow() {
        guard !reminders.isEmpty, !runtime.client.keepsNothing else { return }
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            var notes = [CmsTimeReminder.Note]()
            for reminder in reminders {
                runtime.ensureLoaded(reminder.query)
                // Until its rows have been read, what waits stays.
                guard let rows = runtime.rowsShown(reminder.query) else { return }
                notes += reminder.notes(rows, now: Date())
            }
            await CmsTimeReminders.keep(notes.sorted { ($0.at, $0.id) < ($1.at, $1.id) }, for: runtime.cmsId)
        }
    }
}
#endif
