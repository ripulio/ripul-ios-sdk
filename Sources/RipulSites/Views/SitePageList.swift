#if os(iOS)
import SwiftUI
import RipulAgent

/// The site's pages: the tabs' first, in their order.
struct SitePageList: View {
    @ObservedObject var workspace: SiteWorkspace
    /// Told when one is chosen, for a list that closes.
    var chose: () -> Void = {}
    @State private var renames: SiteWorkspace.Page?
    @State private var newName = ""
    @State private var deletes: SiteWorkspace.Page?

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(workspace.pages) { page in
                    Button {
                        workspace.show(page)
                        chose()
                    } label: { line(page) }
                        .buttonStyle(.plain)
                        .contextMenu { menu(page) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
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

    private func line(_ page: SiteWorkspace.Page) -> some View {
        let isShown = workspace.active?.pageId == page.id
        let count = workspace.phones.filter { $0.pageId == page.id }.count
        return HStack(spacing: 8) {
            Image(systemName: page.isShell ? "dock.rectangle" : page.symbol.flatMap { UIImage(systemName: $0) == nil ? nil : $0 } ?? (page.isHome ? "house" : "doc"))
                .font(.ripul(SiteText.label))
                .foregroundStyle(isShown ? .ripul(.accent) : .ripul(.textSecondary))
                .frame(width: 20)
            Text(verbatim: page.title).font(.ripul(SiteText.row)).foregroundStyle(.ripul(.text)).lineLimit(1)
            Spacer(minLength: 4)
            if count > 1 { Text(verbatim: "\(count)").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary)) }
            if page.needsSignIn { Image(systemName: "lock").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary)) }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: SiteRow.height)
        .background(isShown ? Color.ripul(.accent).opacity(0.14) : .clear, in: .rect(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func menu(_ page: SiteWorkspace.Page) -> some View {
        if workspace.app == nil {
            // On an iPhone it is seen beside the others.
            Button("Open on Another Phone", systemImage: "plus.rectangle.on.rectangle") { workspace.open(page); workspace.isWide = true; chose() }
            #if targetEnvironment(macCatalyst)
            Button("Open on Every Size", systemImage: "rectangle.split.3x1") { workspace.openEverySize(of: page); chose() }
            #endif
        }
        Button("Rename…", systemImage: "pencil") { newName = page.title; renames = page }
        Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicatePage(page.id) }
        // The frame every other page sits in, and where the site opens, are not a click away from gone.
        if !page.isShell, !page.isHome { Button("Delete…", systemImage: "trash", role: .destructive) { deletes = page } }
    }
}

/// A new page: blank, or a copy of the one on screen.
struct SiteNewPageView: View {
    @ObservedObject var workspace: SiteWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var copies = false
    @FocusState private var isNaming: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $title).focused($isNaming).onSubmit(make)
                    if let page = workspace.page(workspace.active?.pageId) { Toggle("Start from a copy of \(page.title)", isOn: $copies) }
                }
                .ripulThemedListRows()
            }
            .ripulThemedList()
            .navigationTitle("New Page")
            .navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.height(260)])
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: make).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
        .onAppear { isNaming = true }
    }

    private func make() {
        let name = title.trimmingCharacters(in: .whitespaces), from = workspace.active?.pageId
        guard !name.isEmpty else { return }
        let id = copies ? from.flatMap { workspace.editor.duplicatePage($0, called: name) } : workspace.editor.addPage(called: name, after: from)
        dismiss()
        // The phones know the page once the draft has been drawn on them.
        Task { [workspace] in
            await workspace.drawn()
            if let page = workspace.page(id) { workspace.open(page) }
        }
    }
}

/// The site's snapshots, and its drafts.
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
            List {
                if let problem { Text(verbatim: problem).foregroundStyle(.ripul(.danger)).ripulThemedListRows() }
                if !drafts.isEmpty {
                    Section(themed: "Drafts") {
                        ForEach(drafts) { draft in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: draft.name).font(.ripul(SiteText.row)).foregroundStyle(.ripul(.text))
                                    if let date = draft.updatedAt { Text(date, format: .relative(presentation: .named)).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)) }
                                }
                                Spacer()
                                if draft.id == workspace.editor.draft?.id { Text("Open now").font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary)) }
                                else { Button("Open") { dismiss(); openDraft(draft) }.font(.ripul(SiteText.label)) }
                            }
                        }
                    }
                    .ripulThemedListRows()
                }
                Section {
                    if let versions {
                        ForEach(versions) { version in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: version.title).font(.ripul(SiteText.row)).foregroundStyle(.ripul(.text))
                                    if let date = version.createdAt { Text(date, format: .relative(presentation: .named)).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)) }
                                }
                                Spacer()
                                Button("Go Back to This") { restores = version }.font(.ripul(SiteText.label))
                            }
                        }
                    } else if problem == nil {
                        ProgressView()
                    }
                } header: { RipulSectionHeader { Text("Versions of the live site") } } footer: { RipulSectionFooter { Text("Going back keeps the site as it is now as a version too, so nothing is lost. It changes the live site.") } }
                .ripulThemedListRows()
            }
            .ripulThemedList()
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
}
#endif
