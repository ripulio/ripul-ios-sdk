#if os(iOS)
import SwiftUI
import WidgetKit

// The app's side of a site's Home Screen widgets (docs/plans/cms-ios-widgets.md):
// while the app runs, it keeps each placed widget's snapshot in the App Group in
// step with the queries it reads, and asks iOS to redraw the ones that changed.

public enum CmsWidgets {
    /// Forgets every widget's rows and redraws them signed out. Call it when the
    /// person signs out: their data would otherwise stay on the Home Screen.
    public static func signedOut(appGroup: String, siteId: String) async {
        await Task.detached(priority: .userInitiated) {
            CmsReadAccess.remove(appGroup: appGroup, siteId: siteId)
            CmsWidgetStore(appGroup: appGroup, siteId: siteId)?.clear()
        }.value
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
    }

    static func redraw(_ widget: CmsWidgetDeclaration) {
        if widget.control == nil {
            WidgetCenter.shared.reloadTimelines(ofKind: widget.kind)
        } else if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadControls(ofKind: widget.kind)
        }
    }
}

private struct CmsWidgetsAppGroupKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var cmsWidgetsAppGroup: String? {
        get { self[CmsWidgetsAppGroupKey.self] }
        set { self[CmsWidgetsAppGroupKey.self] = newValue }
    }
}

public extension View {
    /// Keeps the site's Home Screen widgets (its `widgets`) in step while a `CmsAppView`
    /// inside runs. `appGroup` is the App Group in both the app's and its widget extension's
    /// entitlements. Without one, nothing is asked, read or written.
    func cmsWidgets(appGroup: String?) -> some View {
        environment(\.cmsWidgetsAppGroup, appGroup.flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// On `CmsAppView`'s tabs.
struct CmsWidgetSync: ViewModifier {
    let runtime: CmsRuntime
    @Environment(\.cmsWidgetsAppGroup) private var appGroup

    func body(content: Content) -> some View {
        if let appGroup {
            content.modifier(CmsWidgetFeeder(runtime: runtime, appGroup: appGroup)).modifier(CmsWidgetPresser(runtime: runtime, appGroup: appGroup))
        } else {
            content.modifier(CmsWidgetPresser(runtime: runtime, appGroup: nil))
        }
    }
}

private struct CmsWidgetFeeder: ViewModifier {
    let runtime: CmsRuntime
    let appGroup: String
    @Environment(\.scenePhase) private var scenePhase
    /// The site's widgets as they were sent, and as read from that.
    @State private var declared: [CmsJSON] = []
    @State private var widgets: [CmsWidgetDeclaration] = []
    /// The kinds on this person's Home Screen, and in Control Center. One that isn't costs
    /// nothing: its queries are not run.
    @State private var placed: Set<String> = []
    /// Per widget, the write waiting for its queries to settle.
    @State private var pending: [String: Task<Void, Never>] = [:]
    /// When the placed widgets' queries were last asked for.
    @State private var asked: Date?
    /// Coming back to the app after this long asks again: the rows may have changed elsewhere.
    private static let staleAfter: TimeInterval = 300

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await findPlaced()
            }
            // The site has loaded, or a widget of it has changed.
            .onReceive(runtime.widgets) { sent in
                guard sent != declared else { return }
                declared = sent
                widgets = sent.compactMap(CmsWidgetDeclaration.init)
                Task { await findPlaced() }
                leaveReads()
            }
            // A job added here, say, is one its widgets read for from now on.
            .onChange(of: scenePhase) { phase in
                if phase == .background { leaveReads() }
            }
            .onReceive(runtime.queriesDidChange) { slug in
                for widget in feeding where widget.queries.contains(slug) { schedule(widget) }
            }
            // Light or dark was chosen in the app: its widgets follow it.
            .onReceive(runtime.$chosenColorMode.dropFirst().removeDuplicates().receive(on: RunLoop.main)) { _ in
                for widget in feeding { schedule(widget) }
                leaveReads()
            }
            // The app is being signed out of: a write still waiting must not follow it.
            .onDisappear { pending.values.forEach { $0.cancel() } }
            // On a site that signs people in itself the page goes on. Their rows leave the Home Screen with them, and what anybody may see comes in their place.
            .onReceive(runtime.$departures.dropFirst()) { _ in
                pending.values.forEach { $0.cancel() }
                pending = [:]
                let feeding = feeding
                Task {
                    await CmsWidgets.signedOut(appGroup: appGroup, siteId: runtime.cmsId)
                    for widget in feeding { schedule(widget) }
                }
            }
            .onReceive(runtime.queryInvalidated) { slug in
                let depending = feeding.flatMap { $0.data.values }.filter { $0.refetchWith.contains(slug) }
                for query in Set(depending.map(\.query)) where query != slug { runtime.invalidate(query, announce: false) }
            }
    }

    private var feeding: [CmsWidgetDeclaration] { widgets.filter { placed.contains($0.kind) } }

    private func findPlaced() async {
        guard !widgets.isEmpty else { return }
        let all = Set(widgets.map(\.kind))
        let listed = await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { result in
                switch result {
                case .success(let widgets):
                    done.resume(returning: Set(widgets.map(\.kind)))
                case .failure(let error):
                    // Feeding one nobody placed beats leaving a placed one empty.
                    CmsFeatureLog.logger.error("[CMS widget] iOS didn't say which are placed, so all are kept fed: \(error.localizedDescription, privacy: .public)")
                    done.resume(returning: all)
                }
            }
        }
        var controls: [String] = []
        if #available(iOS 18.0, *), widgets.contains(where: { $0.control != nil }) {
            controls = ((try? await ControlCenter.shared.currentControls()) ?? []).map(\.kind)
        }
        // iOS's list can miss one just added; the widget itself says so at once.
        let noted = await Task.detached { [appGroup, siteId = runtime.cmsId] in
            CmsWidgetStore(appGroup: appGroup, siteId: siteId)?.notes(.placed) ?? [:]
        }.value
        let kinds = listed.union(controls).intersection(all).union(widgets.filter { noted[$0.slug].map { $0.timeIntervalSinceNow > -86_400 } ?? false }.map(\.kind))
        placed = kinds
        CmsFeatureLog.logger.notice("[CMS widget] placed: \(kinds.isEmpty ? "none" : kinds.sorted().joined(separator: ", "), privacy: .public)")
        let now = Date(), stale = asked.map { now.timeIntervalSince($0) > Self.staleAfter } ?? false
        if stale || asked == nil { asked = now }
        for query in Set(feeding.flatMap(\.queries)) {
            if stale { runtime.invalidate(query) }
            runtime.ensureLoaded(query)
        }
        for widget in feeding { schedule(widget) }
    }

    /// Several queries often land together, and a mutation refetches several more:
    /// one write follows them.
    private func schedule(_ widget: CmsWidgetDeclaration) {
        pending[widget.slug]?.cancel()
        pending[widget.slug] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let snapshot = snapshot(widget) else { return }
            let appGroup = appGroup, siteId = runtime.cmsId, slug = widget.slug
            let wrote = await Task.detached(priority: .utility) { () -> Bool in
                guard let store = CmsWidgetStore(appGroup: appGroup, siteId: siteId) else {
                    CmsFeatureLog.logger.error("[CMS widget] no App Group \(appGroup, privacy: .public): is it in the app's entitlements?")
                    return false
                }
                do {
                    // The widget needn't ask for these itself for a while.
                    store.leave(.asked, slug)
                    var snapshot = snapshot
                    snapshot.linkBase = CmsWidgetLink.base(snapshot.linkBase, key: store.key(make: true))
                    return try store.write(snapshot, slug: slug)
                } catch {
                    CmsFeatureLog.logger.error("[CMS widget] \(slug, privacy: .public) not written: \(error.localizedDescription, privacy: .public)")
                    return false
                }
            }.value
            guard wrote else { return }
            CmsFeatureLog.logger.notice("[CMS widget] \(slug, privacy: .public) updated")
            CmsWidgets.redraw(widget)
        }
    }

    /// nil while a query is still loading or failed: the widget keeps what it had,
    /// rather than showing half an answer.
    private func snapshot(_ widget: CmsWidgetDeclaration) -> CmsWidgetSnapshot? {
        guard let json = declared.first(where: { $0.objectValue?.string("slug") == widget.slug }) else { return nil }
        var rows: [String: [[String: CmsJSON]]] = [:]
        for (name, source) in widget.data where source.of == nil {
            let state = runtime.state(for: source.query)
            guard case .ok(let result) = state else {
                if case .error(let why) = state {
                    CmsFeatureLog.logger.error("[CMS widget] \(widget.slug, privacy: .public) not updated: \(source.query, privacy: .public) failed: \(why, privacy: .public)")
                }
                return nil
            }
            rows[name] = widget.kept(result.rows, of: source)
        }
        let look = look(widget)
        return CmsWidgetSnapshot(declaration: json, rows: rows, light: look.light, dark: look.dark,
                                 linkBase: CmsRunningActivityLink.url(page: ""), fonts: look.fonts)
    }

    private func look(_ widget: CmsWidgetDeclaration) -> CmsWidgetLook {
        CmsWidgetLook(theme: runtime.drawnTheme, source: runtime.themeSource,
                      style: Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String).with(widget.colors)
    }

    /// Leaves every widget of the site, placed or not, a way to read for itself with the app
    /// closed, where the host has given one (`CmsClientConfig.widgetAccess`). So one fills in as
    /// it is added, and keeps up with changes made elsewhere.
    private func leaveReads() {
        guard let access = runtime.client.widgetAccess, let library = runtime.client.operationLibrary, !widgets.isEmpty else { return }
        let queries = Array(Set(widgets.flatMap(\.queries))), appGroup = appGroup, siteId = runtime.cmsId, linkBase = CmsRunningActivityLink.url(page: "")
        let entries = widgets.reduce(into: [String: CmsWidgetReads.Widget]()) { out, widget in
            guard let json = declared.first(where: { $0.objectValue?.string("slug") == widget.slug }) else { return }
            out[widget.slug] = .init(declaration: json, look: look(widget))
        }
        Task.detached(priority: .utility) {
            guard let access = await access(), let library = try? await library(), let pack = library.pack(queries),
                  let store = CmsWidgetStore(appGroup: appGroup, siteId: siteId) else { return }
            let reads = CmsWidgetReads(pack: pack, widgets: entries, linkBase: CmsWidgetLink.base(linkBase, key: store.key(make: true)))
            do {
                if store.load(CmsWidgetReads.self, CmsWidgetReads.file) != reads {
                    try store.save(reads, CmsWidgetReads.file)
                    CmsFeatureLog.logger.notice("[CMS widget] left \(pack.slugs.count, privacy: .public) reads for \(reads.widgets.count, privacy: .public) widgets")
                }
                if !access.save(appGroup: appGroup, siteId: siteId) {
                    CmsFeatureLog.logger.error("[CMS widget] the Keychain wouldn't keep the widgets' sign-in: is \(appGroup, privacy: .public) in the app's entitlements?")
                }
            } catch {
                CmsFeatureLog.logger.error("[CMS widget] the widgets' reads weren't left: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// Lets the app finish something after it is put away, for as long as iOS allows: about half a minute. It ends
/// an app that hasn't let go by then.
@MainActor
private final class CmsBackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

/// Runs what a widget's tap says to (`open.run`), as a button on the page it opened would: it asks for what
/// the action needs and wasn't given, confirms where the action does, and says why it failed. The page is covered
/// until it is done: it would look as if nothing had happened, and be pressed again.
private struct CmsWidgetPresser: ViewModifier {
    let runtime: CmsRuntime
    let appGroup: String?
    @StateObject private var runner = CmsItemActionRunner()
    @State private var pressing = false

    func body(content: Content) -> some View {
        content
            .overlay { if pressing { CmsWorkingPanel(theme: runtime.theme) } }
            .modifier(CmsItemActionRunnerPresenter(runner: runner, runtime: runtime))
            .onReceive(runtime.widgetPress) { press in
                guard let press, let action = press.link.run else { return }
                runtime.widgetPress.value = nil
                Task { await run(action, press.link, when: press.when, ours: press.ours, late: press.late) }
            }
            .onReceive(runtime.formAsked) { asked in
                guard let asked else { return }
                runtime.formAsked.value = nil
                present(asked)
            }
    }

    /// The form an address asked for, empty, or the one a purchase was for. One that asks for nothing isn't opened: an
    /// address never does anything by itself, and neither does a purchase.
    private func present(_ asked: CmsSiteLinks.Form) {
        guard let action = asked.pressed.map(CmsCardAction.openForm) ?? CmsSiteLinks.presents(asked, runtime.mutationDefs[asked.mutation]) else {
            CmsFeatureLog.logger.error("[CMS links] \(asked.mutation, privacy: .public) has no form to open")
            return
        }
        if let need = CmsNeed(asked.needs), !runtime.allows(need, row: nil, then: action, query: nil) { return }
        _ = runner.perform(action, label: runtime.mutationDefs[asked.mutation]?.name ?? "", row: asked.row, query: nil, runtime: runtime, openURL: { _ in })
    }

    private func run(_ action: String, _ link: CmsWidgetLink, when: CmsJSON?, ours: Bool, late: Bool) async {
        guard !pressing else { return }
        pressing = true
        // Someone who has started a shift puts the phone away: this isn't left half-way.
        let time = CmsBackgroundTime("CMS widget tap")
        defer { pressing = false; time.end() }
        let key = ours ? nil : await Task.detached { [appGroup, siteId = runtime.cmsId] in appGroup.flatMap { CmsWidgetStore(appGroup: $0, siteId: siteId)?.key() } }.value
        guard ours || (key != nil && link.key == key) else {
            CmsFeatureLog.logger.error("[CMS widget] \(action, privacy: .public) not run: the link isn't from one of this app's widgets")
            return
        }
        let name = runtime.mutationDefs[action]?.name ?? "OK"
        // It never acts later by itself, and never leaves somebody thinking it did.
        func notDone(_ why: String) {
            CmsFeatureLog.logger.notice("[CMS widget] \(action, privacy: .public) not run, and said so")
            runner.failure = "“\(name)” wasn’t done, because " + why
        }
        if late { return notDone("it was pressed a while ago. Press it again if you still want to.") }
        // The page is drawn from what the app has kept, a moment before the session can say what is true now.
        await runtime.client.launchSession?.opened()
        switch await runtime.holds(when) {
        case true?: break
        case false?:
            CmsFeatureLog.logger.notice("[CMS widget] \(action, privacy: .public) not run: it no longer applies")
            return
        case nil: return notDone("we couldn’t check whether it still can be. Check your connection and try again.")
        }
        CmsFeatureLog.logger.notice("[CMS widget] \(action, privacy: .public) from a tap")
        _ = await runner.perform(.run(action, inputs: link.inputs, pending: nil), label: name,
                                 row: nil, query: nil, runtime: runtime, openURL: { _ in })?.value
    }
}
#endif
