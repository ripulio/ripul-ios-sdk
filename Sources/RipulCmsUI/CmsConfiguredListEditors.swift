#if os(iOS)
import SwiftUI

public extension View {
    /// Bind the visitor site's named list editors to the existing record form.
    /// The page used for picking a new item gets no parent data or credentials.
    func cmsListEditors(siteID: String, visitorSiteKey: String, origin: String,
                        capabilities: Set<String> = [], launchSession: CmsLaunchSession? = nil,
                        definitionURL: URL? = nil) -> some View {
        modifier(CmsListEditorLoader(site: .init(id: siteID, key: visitorSiteKey, origin: origin, definitionURL: definitionURL),
                                     capabilities: capabilities, launchSession: launchSession))
    }
}

private struct EditorSite: Equatable {
    let id: String
    let key: String
    let origin: String
    let definitionURL: URL?
}

private struct CmsListEditorLoader: ViewModifier {
    let site: EditorSite
    let capabilities: Set<String>
    let launchSession: CmsLaunchSession?
    @Environment(\.scenePhase) private var scenePhase
    @State private var background = false
    @State private var loaded: EditorSite?
    @State private var library: CmsListEditorLibrary?
    @State private var attempt = 0
    @State private var siteShown: Bool?

    func body(content: Content) -> some View {
        content.transformEnvironment(\.cmsListFields) { fields in
            guard loaded == site, let library else { return }
            for editor in library.editors {
                let enabled = editor.capability.map { capabilities.contains($0) } ?? true
                var drawsCards = false
                if case .collection = editor.style { drawsCards = true }
                fields[editor.name] = CmsListFieldBuilder(reading: editor.reading, drawsCards: drawsCards,
                                                          listsLines: editor.listsLines) { items, theme, context in
                    switch editor.style {
                    case let .amounts(spec, option):
                        let (lines, rest) = editor.lines(context)
                        return AnyView(CmsAmountListEditor(items: items, spec: editor.amounts(spec, context: rest), theme: theme,
                            calculation: editor.calculator(option, context: rest), among: lines).disabled(!enabled))
                    case let .collection(label, page, action):
                        return AnyView(ConfiguredCollection(items: items, theme: theme, context: context,
                            program: editor.program, site: site, ready: library.site, addLabel: label, page: page,
                            action: action, mark: editor.unavailable, enabled: enabled))
                    }
                }
            }
        }
        // The site says for itself that it couldn't load, and its own Retry tries these again too.
        .onPreferenceChange(CmsSiteShownKey.self) { shown in
            let arrived = shown == true && siteShown == false
            siteShown = shown
            if arrived, loaded == site, library == nil { attempt += 1 }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if loaded == site && library == nil && siteShown != false {
                Button("Couldn't load form controls. Retry") { attempt += 1 }
                    .frame(maxWidth: .infinity, minHeight: 44).background(.regularMaterial)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { background = true }
            if phase == .active, background, launchSession != nil { background = false; attempt += 1 }
        }
        .task(id: Request(site: site, attempt: attempt, session: launchSession?.id)) {
            if site != loaded || launchSession == nil { loaded = nil; library = nil }
            if let launchSession {
                let input = CmsPublicSite(origin: site.origin, cmsId: site.id, visitorSiteKey: site.key,
                                          baseURL: URL(string: RipulDomain.demoURL)!, definitionURL: site.definitionURL)
                do {
                    for try await bytes in launchSession.sites.updates(for: input) {
                        let result = await Task.detached(priority: .userInitiated) {
                            try? CmsListEditorLibrary(config: bytes, siteID: input.cmsId, visitorSiteKey: input.visitorSiteKey)
                        }.value
                        guard !Task.isCancelled, launchSession.isActive else { return }
                        library = result
                        loaded = site
                    }
                } catch {
                    guard !Task.isCancelled, launchSession.isActive else { return }
                    if case CmsSiteCache.Failure.denied = error { library = nil }
                    loaded = site
                }
                return
            }
            if let definitionURL = site.definitionURL {
                let input = CmsPublicSite(origin: site.origin, cmsId: site.id, definitionURL: definitionURL)
                do {
                    for try await bytes in CmsSiteCache.shared.updates(for: input) {
                        let result = await Task.detached(priority: .userInitiated) {
                            try? CmsListEditorLibrary(config: bytes, siteID: input.cmsId, visitorSiteKey: input.visitorSiteKey)
                        }.value
                        guard !Task.isCancelled else { return }
                        library = result
                        loaded = site
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    if case CmsSiteCache.Failure.denied = error { library = nil }
                    loaded = site
                }
                return
            }
            let result = await SiteKeyValidator.validate(siteKey: site.key,
                baseURL: URL(string: RipulDomain.demoURL)!, origin: site.origin, remembers: false)
            guard !Task.isCancelled else { return }
            if result.sessionToken != nil, let json = result.configJSON {
                let id = site.id, key = site.key
                library = await Task.detached { try? CmsListEditorLibrary(config: Data(json.utf8), siteID: id, visitorSiteKey: key) }.value
            }
            loaded = site
        }
    }

    private struct Request: Equatable {
        let site: EditorSite
        let attempt: Int
        let session: UUID?
    }
}

private struct ConfiguredCollection: View {
    typealias Row = CmsListEditorLibrary.Row
    typealias Session = CmsListEditorLibrary.Session
    @EnvironmentObject private var runtime: CmsRuntime
    @Binding var items: CmsListItems
    let theme: CmsPortalTheme
    let context: Row
    let program: CmsListEditorLibrary.Program
    let site: EditorSite
    /// The site as it was last loaded, holding the page to pick from.
    let ready: CmsReadySite?
    let addLabel: String
    let page: String?
    let action: String?
    /// On Add, while a plan has to open the list.
    let mark: Row?
    let enabled: Bool

    private typealias Access = CmsListEditorLibrary.Access
    private struct Target: Identifiable {
        let id = UUID()
        let session: Session?
    }
    private struct Line: Identifiable {
        let id: String
        let item: Row
        let title: String
        let detail: String?
        /// The site can't change this one here: it stays as it is, with no way in.
        let readOnly: Bool
        let deleteTitle: String
        let deleteMessage: String?
        let deleteLabel: String
    }
    @State private var target: Target?
    @State private var selected: Session?
    @State private var removing: Line?
    @State private var problem: String?
    @State private var started = false
    @State private var applied = false
    @Environment(\.cmsRaisedCards) private var raised
    @Environment(\.cmsListStart) private var start
    @Environment(\.cmsListOffer) private var offer

    private func summaries() throws -> [Line] {
        try Session.checkIDs(items)
        return try items.map { item in
            let result = try program.call("summary", ["item": .object(item), "context": .object(context)])
            guard let id = item.string("id"), let title = result.string("title"), !title.isEmpty
            else { throw CmsListEditorLibrary.Problem() }
            return Line(id: id, item: item, title: title, detail: result.string("detail"),
                        readOnly: result.bool("readOnly") == true,
                        deleteTitle: result.string("deleteTitle") ?? "Delete this item?",
                        deleteMessage: result.string("deleteMessage"), deleteLabel: result.string("deleteLabel") ?? "Delete")
        }
    }

    private var access: Access {
        enabled ? Access(try? program.call("state", ["context": .object(context)]), offers: offer != nil) : .none
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let lines = try? summaries() {
                let access = access
                ForEach(lines) { line in
                    lineRow(line, access)
                    if !raised { CmsFormLine(theme: theme) }
                }
                if access.needs != nil || access.add || access.notice == nil {
                    addRow(access)
                } else if let notice = access.notice {
                    Text(notice)
                        .font(theme.lettered(.formHint, theme.font(.subheadline, size: 14)))
                        .foregroundStyle(theme.formHint(theme.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(CmsRaisedCard(theme: theme, inset: raised ? 20 : nil))
                }
            } else {
                Text("Couldn't read these items. Reopen the form to try again.")
                    .font(theme.lettered(.formError, theme.font(.subheadline))).foregroundStyle(theme.formError(theme.error))
            }
            if let problem { Text(problem).font(theme.lettered(.formError, theme.font(.footnote))).foregroundStyle(theme.formError(theme.error)) }
        }
        .buttonStyle(.plain)
        .padding(.vertical, raised ? 0 : 5)
        .onAppear {
            guard start != nil, !started else { return }
            started = true
            open(nil)
        }
        .cmsSheet(item: $target, onDismiss: {
            selected = nil
            guard let start else { return }
            if applied { start.commit() } else if items.isEmpty { start.cancel() }
            applied = false
        }) { target in
            NavigationStack {
                if let session = target.session {
                    form(session)
                } else if let page, let action {
                    chooser(page, action: action)
                }
            }
            .tint(theme.accent)
            .presentationDragIndicator(raised ? .visible : .automatic)
        }
        .ripulAlert(removing?.deleteTitle ?? "", isPresented: Binding(get: { removing != nil },
                set: { if !$0 { removing = nil } }), presenting: removing) { line in
            Button(line.deleteLabel, role: .destructive) {
                guard enabled, let index = items.firstIndex(of: line.item) else {
                    problem = "This item changed. Reopen the form."
                    return
                }
                items.remove(at: index)
                problem = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: { line in
            if let message = line.deleteMessage { Text(message) }
        }
    }

    private func lineRow(_ line: Line, _ access: Access) -> some View {
        let opens = (access.edit || access.needs != nil) && !line.readOnly
        return CmsSwipeToDeleteRow(card: raised, deletes: access.delete && !line.readOnly,
                                   font: theme.font(.subheadline, weight: .semibold),
                                   open: { if opens { open(line.item, access.needs) } }, delete: { removing = line }) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.title).font(theme.font(.headline, weight: .semibold, size: raised ? 18 : nil))
                        .foregroundStyle(theme.textPrimary)
                    if let detail = line.detail {
                        Text(detail).font(theme.lettered(.formHint, theme.font(.subheadline, size: 14))).foregroundStyle(theme.formHint(theme.textSecondary))
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if opens || !enabled {
                    Image(systemName: enabled ? "chevron.right" : "lock.fill")
                        .font(.system(size: 13, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                        .foregroundStyle(theme.textSecondary).accessibilityHidden(true)
                }
            }
            .modifier(CmsRaisedCard(theme: theme, inset: raised ? 20 : nil))
        }
        .disabled(!enabled)
    }

    private func addRow(_ access: Access) -> some View {
        let locked = access.needs == nil && !access.add
        return Button { open(nil, access.needs) } label: {
            HStack(spacing: 12) {
                if raised {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .medium)) // theme-exempt: an SF Symbol's size, not text
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(theme.accent, in: Circle())
                } else {
                    Image(systemName: "plus.circle.fill").font(.title).foregroundStyle(theme.accent)
                }
                Text(addLabel).font(theme.font(.headline, weight: .semibold, size: raised ? 18 : nil))
                    .foregroundStyle(theme.textPrimary)
                Spacer(minLength: 0)
                if locked { Image(systemName: "lock.fill").foregroundStyle(theme.textSecondary) }
                if access.needs != nil, !raised { CmsLockMark(mark, theme: theme, speaks: true) }
            }
            .frame(minHeight: raised ? 40 : 44)
            .modifier(CmsRaisedCard(theme: theme, inset: raised ? 16 : nil))
            .overlay(alignment: .topTrailing) {
                if access.needs != nil, raised { CmsLockMark(mark, theme: theme, speaks: true).padding(.top, 10).padding(.trailing, 12) }
            }
            .contentShape(Rectangle())
        }
        .disabled(locked)
    }

    private func open(_ item: Row?, _ needs: CmsNeed? = nil) {
        guard enabled else { return }
        if let needs { offer?(needs); return }
        problem = nil
        do {
            if item == nil && page != nil { target = Target(session: nil) }
            else { target = Target(session: try Session(program: program, context: context,
                                                        items: items, item: item, selection: [:])) }
        } catch { problem = error.localizedDescription }
    }

    private func chooser(_ page: String, action: String) -> some View {
        var client = CmsClientConfig(getToken: { nil }, baseUrl: "https://visitor.invalid", origin: site.origin)
        client.definitionURL = site.definitionURL
        let pick: @MainActor (String, Row) -> Void = { name, params in
            guard name == action, selected == nil, enabled else { return }
            do {
                selected = try Session(program: program, context: context, items: items, item: nil, selection: params)
            } catch { problem = error.localizedDescription; target = nil }
        }
        let choices = ready.map {
            CmsPageView(ready: $0, pageSlug: page, clientConfig: client, edgeSwipeEnabled: false,
                        hostActionHandler: pick, showsDesignTools: false)
        } ?? CmsPageView(cmsId: site.id, pageSlug: page, clientConfig: client, visitorSiteKey: site.key,
                         edgeSwipeEnabled: false, hostActionHandler: pick, showsDesignTools: false)
        return choices
            .environment(\.openURL, OpenURLAction { _ in .discarded })
            .environment(\.cmsThemedTitle, raised)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { target = nil }.tint(raised ? theme.warning : nil)
                }
                .cmsBare(raised)
            }
            .navigationDestination(isPresented: Binding(get: { selected != nil },
                                                       set: { if !$0 { selected = nil } })) {
                if let selected { form(selected) }
            }
    }

    private func form(_ session: Session) -> some View {
        CmsActionForm.localEditor(runtime: runtime, form: session.child.form, inputs: session.child.inputs,
            values: session.child.values, timestampBounds: session.bounds,
            feedback: session.feedback, onClose: { target = nil }) { values in
                guard enabled else { return "Editing is unavailable." }
                do {
                    items = try session.applying(values, to: items, context: context)
                    applied = true
                    return nil
                } catch { return error.localizedDescription }
            }
    }
}
#endif
