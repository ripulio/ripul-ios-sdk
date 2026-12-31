import Combine
import OSLog
import SwiftUI

/// The books of what is copied into the person's calendar (`CmsCalendarBook`), one for each kind of a site's
/// (`portalConfig.calendarCopies`, docs/architecture/cmsCalendarCopies.md). They stay on this phone.
actor CmsCalendarCopyKeeper {
    static let shared = CmsCalendarCopyKeeper()
    /// Something was turned on or off, or chosen in a form. Sent and heard on the main thread.
    @MainActor static let changed = PassthroughSubject<Void, Never>()

    private let store: UserDefaults
    private var books = [String: CmsCalendarBook]()

    init(_ store: UserDefaults = .standard) { self.store = store }

    private static let prefix = "io.ripul.calendar.copies."
    private static func name(_ site: String, _ kind: String) -> String { prefix + site + "/" + kind }

    func book(_ site: String, _ kind: String) -> CmsCalendarBook {
        let name = Self.name(site, kind)
        if let known = books[name] { return known }
        let kept = store.data(forKey: name).flatMap { try? JSONDecoder().decode(CmsCalendarBook.self, from: $0) } ?? .init() // main-thread-ok: this actor's own work
        books[name] = kept
        return kept
    }

    @discardableResult
    func change<T: Sendable>(_ site: String, _ kind: String, _ body: @Sendable (inout CmsCalendarBook) -> T) -> T {
        let was = book(site, kind)
        var next = was
        let out = body(&next)
        if next != was {
            books[Self.name(site, kind)] = next
            if let data = try? JSONEncoder().encode(next) { store.set(data, forKey: Self.name(site, kind)) } // main-thread-ok: this actor's own work
        }
        return out
    }

    /// What these rows leave to do. The copies whose row is gone come back too: the ones that were gone at the last look as
    /// well (`checked`) are taken out, and the others are looked at again first.
    func look(_ site: String, _ kind: CmsCalendarCopies, _ rows: [CmsApiRow], checked: Set<String>, now: Date) -> (todo: [CmsCalendarChange], place: String?, missing: Set<String>) {
        let says = kind.says(rows), missing = book(site, kind.id).missing(says, back: kind.back, now: now)
        return change(site, kind.id) { ($0.plan(says, gone: missing.intersection(checked)), $0.place, missing) }
    }

    /// Nobody is signed in any more, or somebody else is.
    func leave() {
        for name in store.dictionaryRepresentation().keys where name.hasPrefix(Self.prefix) {
            let parts = name.dropFirst(Self.prefix.count).split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            change(parts[0], parts[1]) { $0.leave() }
        }
    }
}

/// Keeps the copies in step with the site's rows, while the app is open.
@MainActor
final class CmsCalendarCopyWork: ObservableObject {
    private var kinds = [CmsCalendarCopies]()
    private var going: Task<Void, Never>?
    private var again = false
    /// The copies whose row was gone at the last look, by kind.
    private var checked = [String: Set<String>]()
    private static let log = Logger(subsystem: "io.ripul.sdk", category: "calendarCopies")

    func follow(_ raw: CmsJSON?) { kinds = CmsCalendarCopies.list(raw) }
    func reads(_ query: String) -> Bool { kinds.contains { $0.query == query } }

    func look(_ runtime: CmsRuntime, keeper: CmsCalendarCopyKeeper = .shared, settling: UInt64 = 500_000_000) {
        guard !kinds.isEmpty, !runtime.client.keepsNothing, let calendar = runtime.client.calendar, calendar.copies else { return }
        guard going == nil else { again = true; return }
        going = Task { [weak self, weak runtime] in
            // Several rows often land together, and one look follows them.
            try? await Task.sleep(nanoseconds: settling)
            for kind in self?.kinds ?? [] {
                guard let self, let runtime else { return }
                await look(kind, calendar, runtime, keeper)
            }
            guard let self else { return }
            going = nil
            if again, let runtime {
                again = false
                look(runtime, keeper: keeper, settling: settling)
            }
        }
    }

    private func look(_ kind: CmsCalendarCopies, _ calendar: any CmsCalendarSource, _ runtime: CmsRuntime, _ keeper: CmsCalendarCopyKeeper) async {
        let site = runtime.cmsId
        guard await keeper.book(site, kind.id).isUsed, calendar.allowed == true else { return }
        runtime.ensureLoaded(kind.query)
        // Until its rows have been read, the calendar stays as it is.
        guard let rows = runtime.rowsShown(kind.query) else { return }
        let was = checked[kind.id] ?? [], found = await keeper.look(site, kind, rows, checked: was, now: Date())
        if found.missing.isSubset(of: was) {
            checked[kind.id] = nil
        } else {
            // What the app shows may be older than the copy, so the site is asked once more before one is taken out.
            checked[kind.id] = found.missing
            runtime.invalidate(kind.query)
        }
        guard !found.todo.isEmpty else { return }
        let came = await calendar.make(found.todo, in: found.place)
        await keeper.change(site, kind.id) { $0.settle(found.todo, came, now: Date()) }
        Self.log.notice("[CMS calendar] \(found.todo.count, privacy: .public) copies changed")
    }

    func left(_ keeper: CmsCalendarCopyKeeper = .shared) {
        checked = [:]
        Task { await keeper.leave() }
    }
}

extension CmsRuntime {
    /// The kind a form's switch or a setting names, where this app can write to the calendar.
    func calendarKind(_ id: String?) -> CmsCalendarCopies? {
        guard client.calendar?.copies == true, !client.keepsNothing else { return nil }
        let kinds = CmsCalendarCopies.list(calendarCopies.value)
        guard let id, !id.isEmpty else { return kinds.first }
        return kinds.first { $0.id == id }
    }
}

#if os(iOS)
/// On `CmsAppView`.
struct CmsCalendarCopySync: ViewModifier {
    let runtime: CmsRuntime
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var work = CmsCalendarCopyWork()

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.calendarCopies) { raw in
                guard let raw else { return }
                work.follow(raw)
                work.look(runtime)
            }
            .onReceive(runtime.queriesDidChange) { query in if work.reads(query) { work.look(runtime) } }
            .onReceive(CmsCalendarCopyKeeper.changed) { work.look(runtime) }
            .onChange(of: scenePhase) { phase in if phase == .active { work.look(runtime) } }
            .onChange(of: runtime.signInGeneration) { _ in
                work.left()
                work.look(runtime)
            }
    }
}

/// `deviceSetting` with `setting: "calendarCopies"`. Nothing where the app can't write to a calendar.
struct CmsCalendarCopyBlock: View {
    let props: [String: CmsJSON]
    let runtime: CmsRuntime
    /// Handed to it, and not read from the runtime, which it doesn't observe: its words stayed dark on a page that had gone dark.
    let theme: CmsPortalTheme
    /// The site's settings may be read after its first page.
    @State private var kind: CmsCalendarCopies?

    var body: some View {
        Group {
            if let kind, let calendar = runtime.client.calendar {
                CmsCalendarCopySetting(kind: kind, calendar: calendar, site: runtime.cmsId, label: props.string("label") ?? "Add new ones to my calendar",
                                       description: props.string("description"), placeLabel: props.string("placeLabel") ?? "Add them to", theme: theme)
            }
        }
        .onReceive(runtime.calendarCopies) { _ in kind = runtime.calendarKind(props.string("copies")) }
    }
}

/// Whether new ones are copied to the person's calendar, and to which.
struct CmsCalendarCopySetting: View {
    let kind: CmsCalendarCopies
    let calendar: any CmsCalendarSource
    let site: String
    let label: String
    let description: String?
    let placeLabel: String
    let theme: CmsPortalTheme
    @State private var on = false
    @State private var place = ""
    @State private var places = [CmsCalendarPlace]()
    @State private var allowed: Bool?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(label, isOn: Binding(get: { on && allowed == true }, set: { turn($0) }))
                .font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink)
                .tint(theme.accent)
                .cmsInspectorID("Cms.deviceSetting.calendarCopies.toggle")
            if let description, !description.isEmpty { note(description) }
            if allowed == false {
                note("Allow this app to use your calendar in Settings first. Choose Full Access: it has to find what it added to change it or take it out.")
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    .font(theme.words(.subheadline, weight: .semibold)).foregroundStyle(theme.accent).buttonStyle(.plain)
                    .cmsInspectorID("Cms.deviceSetting.calendarCopies.settings")
            } else if on, allowed == true, !places.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        title
                        Spacer(minLength: 0)
                        // On one line, or under its name: a menu's label would sooner break than say how wide it is.
                        picker.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        title
                        picker
                    }
                }
                if !place.isEmpty, !places.contains(where: { $0.id == place }) {
                    note("The calendar you chose is no longer on this phone, so new ones go to your default calendar.")
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsSettingCard(theme)
        // Allowed or not may have changed in Settings meanwhile, and a calendar come or gone.
        .task(id: scenePhase == .active) { await read() }
        .cmsInspectorID("Cms.deviceSetting.calendarCopies")
    }

    private func note(_ text: String) -> some View {
        Text(text).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary)).fixedSize(horizontal: false, vertical: true)
    }
    private var title: some View {
        Text(placeLabel).font(theme.words(.body)).foregroundStyle(theme.ink).accessibilityHidden(true)
    }
    private var picker: some View {
        RipulPicker(placeLabel, selection: Binding(get: { places.contains { $0.id == place } ? place : "" }, set: { choose($0) })) {
            Text(places.first(where: \.isDefault).map { "Default (\($0.title))" } ?? "Default").tag("")
            ForEach(places) { Text($0.words).tag($0.id) }
        }
        .pickerStyle(.menu)
        .tint(theme.accent)
        .font(theme.words(.body))
        .cmsInspectorID("Cms.deviceSetting.calendarCopies.place")
    }

    private func read() async {
        allowed = calendar.allowed
        let book = await CmsCalendarCopyKeeper.shared.book(site, kind.id)
        (on, place) = (book.on, book.place ?? "")
        places = await calendar.places()
    }

    private func turn(_ next: Bool) {
        // Kept as it was asked for: somebody sent to Settings finds it on when they come back.
        on = next
        Task {
            if next, calendar.allowed == nil { _ = await calendar.ask() }
            await CmsCalendarCopyKeeper.shared.change(site, kind.id) { $0.turn(on: next) }
            await read()
            CmsCalendarCopyKeeper.changed.send()
        }
    }

    private func choose(_ next: String) {
        place = next
        Task { await CmsCalendarCopyKeeper.shared.change(site, kind.id) { $0.place = next.isEmpty ? nil : next } }
    }
}
#endif
