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
        if let appGroup { content.modifier(CmsWidgetFeeder(runtime: runtime, appGroup: appGroup)) } else { content }
    }
}

private struct CmsWidgetFeeder: ViewModifier {
    let runtime: CmsRuntime
    let appGroup: String
    @Environment(\.scenePhase) private var scenePhase
    /// The site's widgets as they were sent, and as read from that.
    @State private var declared: [CmsJSON] = []
    @State private var widgets: [CmsWidgetDeclaration] = []
    /// The kinds on this person's Home Screen. One that isn't costs nothing: its
    /// queries are not run.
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
            // The app is being signed out of: a write still waiting must not follow it.
            .onDisappear { pending.values.forEach { $0.cancel() } }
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
        // iOS's list can miss one just added; the widget itself says so at once.
        let noted = await Task.detached { [appGroup, siteId = runtime.cmsId] in
            CmsWidgetStore(appGroup: appGroup, siteId: siteId)?.notes(.placed) ?? [:]
        }.value
        let kinds = listed.union(widgets.filter { noted[$0.slug].map { $0.timeIntervalSinceNow > -86_400 } ?? false }.map(\.kind))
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
                    return try store.write(snapshot, slug: slug)
                } catch {
                    CmsFeatureLog.logger.error("[CMS widget] \(slug, privacy: .public) not written: \(error.localizedDescription, privacy: .public)")
                    return false
                }
            }.value
            guard wrote else { return }
            CmsFeatureLog.logger.notice("[CMS widget] \(slug, privacy: .public) updated")
            WidgetCenter.shared.reloadTimelines(ofKind: widget.kind)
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
        CmsWidgetLook(theme: runtime.themeConfig, source: runtime.themeSource,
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
            let reads = CmsWidgetReads(pack: pack, widgets: entries, linkBase: linkBase)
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
#endif
