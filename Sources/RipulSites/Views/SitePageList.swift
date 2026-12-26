#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulThemeKit
import RipulUI

/// The site's pages, the tabs' first, in their order: Ripul's `site_pages` page.
struct SitePageList: View {
    @ObservedObject var workspace: SiteWorkspace
    /// Told when one is chosen, for a list that closes.
    var chose: () -> Void = {}
    @State private var renames: SiteWorkspace.Page?
    @State private var newName = ""
    @State private var deletes: SiteWorkspace.Page?

    private var editor: SiteEditor { workspace.editor }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        SitesPage(slug: "site_pages", rows: ["host:site_pages": workspace.pages.map(line), "host:site_pages_state": [["surface": .string(Self.isMac ? "plain" : "card")]]], isSheet: !Self.isMac, act: act)
            .siteList("Pages", adding: .init(words: "New Page") { workspace.isNamingPage = true })
            .ripulAlert("Rename Page", isPresented: Binding(get: { renames != nil }, set: { if !$0 { renames = nil } })) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { if let page = renames { editor.change("Rename Page") { [newName] in $0.setPage(page.id, ["title"], to: .string(newName)) } } }
            }
            .ripulConfirmationDialog("Delete “\(deletes?.title ?? "")”?", isPresented: Binding(get: { deletes != nil }, set: { if !$0 { deletes = nil } }), titleVisibility: .visible) {
                Button("Delete Page", role: .destructive) { if let page = deletes { editor.removePage(page.id) } }
            } message: { Text("It goes from the draft. The live site keeps it until you publish.") }
            .accessibilityIdentifier("Sites.pages")
    }

    private func line(_ page: SiteWorkspace.Page) -> [String: CmsJSON] {
        func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
        let isShown = workspace.active?.pageId == page.id, count = workspace.phones.filter { $0.pageId == page.id }.count
        return [
            "key": .string(page.id), "title": .string(page.title), "isShown": yes(isShown), "ink": .string(isShown ? "primary" : "mutedText"), "height": .number(Self.isMac ? 28 : 48),
            "sf": .string(page.isShell ? "dock.rectangle" : page.symbol.flatMap { UIImage(systemName: $0) == nil ? nil : $0 } ?? (page.isHome ? "house" : "doc")),
            "material": .string(page.isShell ? "dock_to_bottom" : page.isHome ? "home" : "description"),
            "phones": .string(count > 1 ? "\(count)" : ""), "isLocked": yes(page.needsSignIn),
            "hasDesk": yes(workspace.app == nil), "hasSizes": yes(workspace.app == nil && Self.isMac),
            // The frame every other page sits in, and where the site opens, are not a click away from gone.
            "canGo": yes(!page.isShell && !page.isHome),
        ]
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        guard let page = workspace.page(said.string("id")) else { return }
        switch name {
        case "page.show": workspace.show(page); chose()
        // On an iPhone it is seen beside the others.
        case "page.another": workspace.open(page); workspace.isWide = true; chose()
        #if targetEnvironment(macCatalyst)
        case "page.everySize": workspace.openEverySize(of: page); chose()
        #endif
        case "page.rename": newName = page.title; renames = page
        case "page.duplicate": editor.duplicatePage(page.id)
        case "page.delete": deletes = page
        default: break
        }
    }
}

/// A new page, asked for by its name: blank, or a copy of the one on screen.
struct SiteNewPage: ViewModifier {
    @ObservedObject var workspace: SiteWorkspace
    @State private var name = ""

    func body(content: Content) -> some View {
        content.ripulAlert("New Page", isPresented: $workspace.isNamingPage) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            if let page = workspace.page(workspace.active?.pageId), !page.isShell { Button("Copy \(page.title)") { make(from: page) } }
            Button("Add") { make() }
        }
    }

    private func make(from page: SiteWorkspace.Page? = nil) {
        let name = name.trimmingCharacters(in: .whitespaces), editor = workspace.editor
        self.name = ""
        guard !name.isEmpty else { return }
        let id = page.map { editor.duplicatePage($0.id, called: name) } ?? editor.addPage(called: name, after: workspace.active?.pageId)
        // The phones know the page once the draft has been drawn on them.
        Task { [workspace] in
            await workspace.drawn()
            guard let page = workspace.page(id) else { return }
            #if targetEnvironment(macCatalyst)
            workspace.open(page)
            #else
            // The one phone on screen goes to it. Beside others it has a phone of its own.
            if workspace.isWide { workspace.open(page) } else { workspace.show(page) }
            #endif
        }
    }
}

/// The site's drafts and the versions of it: Ripul's `site_versions` page.
struct SiteVersionsView: View {
    @ObservedObject var workspace: SiteWorkspace
    let openDraft: (SiteDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [SiteVersion]?
    @State private var drafts: [SiteDraft] = []
    @State private var problem: String?
    @State private var restores: SiteVersion?

    var body: some View {
        NavigationStack {
            SitesPage(slug: "site_versions", rows: rows, isSheet: true, act: act)
                .background(Color.ripul(.surfaceSunken))
                .navigationTitle("Versions and Drafts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            do {
                async let saved = workspace.editor.versions()
                drafts = (try? await workspace.editor.drafts()) ?? []
                versions = try await saved
            } catch { problem = SiteWords.of(error) }
        }
        .ripulConfirmationDialog("Put the live site back to this version?", isPresented: Binding(get: { restores != nil }, set: { if !$0 { restores = nil } }), titleVisibility: .visible) {
            Button("Go Back to It", role: .destructive) {
                guard let version = restores else { return }
                Task { do { try await workspace.editor.restore(version); dismiss() } catch { problem = SiteWords.of(error) } }
            }
        } message: { Text(workspace.editor.draft == nil ? "People see it straight away." : "People see it straight away. The draft open here is put aside, not deleted.") }
    }

    private var rows: [String: SitesListRows.Rows] {
        func ago(_ date: Date?) -> CmsJSON { .string(date?.formatted(.relative(presentation: .named)) ?? "") }
        let mine = drafts.map { draft -> [String: CmsJSON] in
            let isOpen = draft.id == workspace.editor.draft?.id
            return ["key": .string(draft.id), "section": .string("Drafts"), "foot": .string(""), "title": .string(draft.name), "ago": ago(draft.updatedAt),
                    "says": .string(isOpen ? "Open now" : ""), "does": .string(isOpen ? "" : "open")]
        }
        let live = (versions ?? []).map { version -> [String: CmsJSON] in
            ["key": .string(version.id), "section": .string("Versions of the live site"), "title": .string(version.title), "ago": ago(version.createdAt), "says": .string(""),
             "does": .string("goBack"),
             "foot": .string("Going back keeps the site as it is now as a version too, so nothing is lost. It changes the live site.")]
        }
        return ["host:site_versions": mine + live,
                "host:site_versions_state": [["isWaiting": .string(versions == nil && problem == nil ? "true" : "false"), "isBroken": .string(problem == nil ? "false" : "true"), "problem": .string(problem ?? "")]]]
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        switch name {
        case "version.openDraft": if let draft = drafts.first(where: { $0.id == said.string("id") }) { dismiss(); openDraft(draft) }
        case "version.goBack": restores = versions?.first { $0.id == said.string("id") }
        default: break
        }
    }
}
#endif
