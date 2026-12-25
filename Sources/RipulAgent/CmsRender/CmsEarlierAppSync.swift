import OSLog
import SwiftUI
#if os(iOS)
import UserNotifications
#endif

/// The settings the app before this one kept on the phone, and which of them have been dealt with.
actor CmsEarlierSettings {
    static let shared = CmsEarlierSettings()
    private let store: UserDefaults
    init(_ store: UserDefaults = .standard) { self.store = store }

    private func found(_ name: String) -> Any? {
        let all = name.contains("*") ? Array(store.dictionaryRepresentation().keys) : []
        return CmsEarlierApp.setting(name, among: all).flatMap(store.object(forKey:))
    }

    /// Its copies in the calendar, whether new ones had one, and where they went.
    func copies(_ names: (links: String, on: String?, place: String?)) -> (links: [String: String], on: Bool, place: String?) {
        (CmsEarlierApp.links(found(names.links)), names.on.map { found($0) as? Bool ?? false } ?? false, names.place.flatMap { found($0) as? String })
    }

    /// What an action is given, and nil when it left none of it. An action's inputs are text, so a list goes as JSON.
    func inputs(_ names: [String: String]) -> [String: CmsJSON]? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let values = names.compactMapValues { name -> CmsJSON? in
            guard let value = CmsEarlierApp.value(found(name)) else { return nil }
            guard value.objectValue != nil || value.arrayValue != nil else { return value }
            return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) }.map(CmsJSON.string) // main-thread-ok: this actor's own work
        }
        return values.isEmpty ? nil : values
    }

    private static func mark(_ site: String, _ what: String) -> String { "io.ripul.earlier." + site + "/" + what }
    func isDone(_ site: String, _ what: String) -> Bool { store.bool(forKey: Self.mark(site, what)) }
    func finish(_ site: String, _ what: String) { store.set(true, forKey: Self.mark(site, what)) }
}

/// Takes over what an app of this one's name left on the phone (`portalConfig.earlierApp`, docs/architecture/cmsEarlierApp.md).
@MainActor
final class CmsEarlierAppWork: ObservableObject {
    private var app: CmsEarlierApp?
    private var queries = Set<String>()
    private var going: Task<Void, Never>?
    private var again = false
    /// Once for each opening of the app: what it scheduled and watched, and an action that failed.
    private var cleared = false
    private var tried = Set<String>()
    private static let log = Logger(subsystem: "io.ripul.sdk", category: "earlierApp")

    func follow(_ raw: CmsJSON?) {
        app = CmsEarlierApp(raw)
        queries = CmsEarlierApp.queries((app?.copyNames ?? []) + (app?.runs.flatMap(\.inputs.values) ?? []))
    }
    func reads(_ query: String) -> Bool { queries.contains(query) }

    func look(_ runtime: CmsRuntime, settings: CmsEarlierSettings = .shared, keeper: CmsCalendarCopyKeeper = .shared) {
        guard let app, runtime.client.followsEarlierApp else { return }
        guard going == nil else { again = true; return }
        going = Task { [weak self, weak runtime] in
            if let runtime { await self?.clear(app, runtime.cmsId, settings) }
            if let runtime { await self?.takeCopies(app, runtime, settings, keeper) }
            for run in app.runs { if let runtime { await self?.give(run, runtime, settings) } }
            guard let self else { return }
            going = nil
            if again, let runtime {
                again = false
                look(runtime, settings: settings, keeper: keeper)
            }
        }
    }

    /// Nobody would take these out otherwise: what the earlier app had scheduled would arrive beside the site's own.
    private func clear(_ app: CmsEarlierApp, _ site: String, _ settings: CmsEarlierSettings) async {
        guard !cleared else { return }
        cleared = true
        #if os(iOS)
        if !app.notifications.isEmpty {
            let center = UNUserNotificationCenter.current(), its = { (id: String) in app.notifications.contains { id.hasPrefix($0) } }
            let waiting = await center.pendingNotificationRequests().map(\.identifier).filter(its)
            let shown = await center.deliveredNotifications().map(\.request.identifier).filter(its)
            if !waiting.isEmpty { center.removePendingNotificationRequests(withIdentifiers: waiting) }
            if !shown.isEmpty { center.removeDeliveredNotifications(withIdentifiers: shown) }
            if !waiting.isEmpty { Self.log.notice("[CMS] took out \(waiting.count, privacy: .public) notifications an earlier app had scheduled") }
        }
        if app.places {
            // It may have been following somebody as the update came. This site does so itself, later than this.
            let moves = await !settings.isDone(site, "moves")
            CmsPlaceReminders.letGoOfOthers(moves: moves)
            if moves { await settings.finish(site, "moves") }
        }
        #endif
    }

    /// The first row of each query the names speak of, or nil while one hasn't been read.
    private func filled(_ names: [String], _ runtime: CmsRuntime) -> [String: String]? {
        var out = [String: String](), wanted = CmsEarlierApp.queries(names)
        for query in wanted {
            runtime.ensureLoaded(query)
            if runtime.rowsShown(query) != nil { wanted.remove(query) }
        }
        guard wanted.isEmpty else { return nil }
        for name in names { out[name] = CmsEarlierApp.filled(name) { runtime.rowsShown($0)?.first } }
        return out
    }

    private func takeCopies(_ app: CmsEarlierApp, _ runtime: CmsRuntime, _ settings: CmsEarlierSettings, _ keeper: CmsCalendarCopyKeeper) async {
        guard let copies = app.copies, let kind = runtime.calendarKind(copies.kind), await keeper.book(runtime.cmsId, kind.id).adopted != true,
              let names = filled(app.copyNames, runtime), let links = names[copies.links] else { return }
        let had = await settings.copies((links, copies.on.flatMap { names[$0] }, copies.place.flatMap { names[$0] }))
        await keeper.change(runtime.cmsId, kind.id) { $0.adopt(had.links, on: had.on, place: had.place) }
        if !had.links.isEmpty || had.on { CmsCalendarCopyKeeper.changed.send() }
        Self.log.notice("[CMS] took over \(had.links.count, privacy: .public) calendar copies of an earlier app")
    }

    private func give(_ run: CmsEarlierApp.Run, _ runtime: CmsRuntime, _ settings: CmsEarlierSettings) async {
        let site = runtime.cmsId
        guard !tried.contains(run.run), await !settings.isDone(site, run.run), let names = filled(Array(run.inputs.values), runtime) else { return }
        guard let values = await settings.inputs(run.inputs.compactMapValues { names[$0] }) else { return await settings.finish(site, run.run) }
        await runtime.client.launchSession?.opened()
        tried.insert(run.run)
        // Refused, or with no signal: the next opening tries again.
        guard let answer = await runtime.runUnasked(run.run, params: values) else { return }
        await settings.finish(site, run.run)
        if answer.changed { for query in runtime.mutationDefs[run.run]?.invalidateQueries ?? [] { runtime.invalidate(query) } }
        Self.log.notice("[CMS] \(run.run, privacy: .public) was given what an earlier app had kept")
    }

    /// Somebody else, or nobody: what couldn't be given for the last person may be for this one.
    func left() { tried = [] }
}

#if os(iOS)
/// On `CmsAppView`.
struct CmsEarlierAppSync: ViewModifier {
    let runtime: CmsRuntime
    @StateObject private var work = CmsEarlierAppWork()

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.earlierApp) { raw in
                guard let raw, runtime.client.followsEarlierApp else { return }
                work.follow(raw)
                work.look(runtime)
            }
            .onReceive(runtime.queriesDidChange) { query in if work.reads(query) { work.look(runtime) } }
            .onChange(of: runtime.signInGeneration) { _ in
                work.left()
                work.look(runtime)
            }
    }
}
#endif
