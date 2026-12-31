#if os(iOS)
import AuthenticationServices
import SwiftUI
import RipulCmsUI

/// A site open for work. On a Mac: its pages and what is on them, a desk of phones, and the selected
/// block's settings, side by side. On an iPhone: one phone at a time, the rest in sheets.
struct SiteWorkspaceView: View {
    @StateObject private var workspace: SiteWorkspace
    let name: String
    let close: () -> Void
    /// Open another site (nil for this one), or a draft of it.
    let open: (SiteSummary?, SiteDraft?) -> Void
    @Environment(\.screenIsShown) private var screenIsShown
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.webAuthenticationSession) private var web

    init(workspace: @autoclosure @escaping () -> SiteWorkspace, name: String, close: @escaping () -> Void, open: @escaping (SiteSummary?, SiteDraft?) -> Void) {
        _workspace = StateObject(wrappedValue: workspace())
        self.name = name
        self.close = close
        self.open = open
    }

    var body: some View {
        Group {
            #if targetEnvironment(macCatalyst)
            // In a row of their own: over the desk they would be behind the phones, which are windows.
            SiteMacWorkspace(workspace: workspace, name: name, close: close, notices: notices)
            #else
            if workspace.app != nil {
                SiteAppBar(workspace: workspace, close: close, sheet: $workspace.sheet, notices: notices, panel: { AnyView(panel($0)) })
            } else {
                // Over the top of the desk: whatever is up covers its foot.
                SitePhoneWorkspace(workspace: workspace, notices: notices, panel: { AnyView(panel($0)) })
            }
            #endif
        }
        .background(workspace.app == nil ? Color.ripul(.canvas) : .clear)
        // Words are typed about what is tapped beside them: the keyboard is up for the next.
        .environment(\.keyboardStaysOnTapAway, true)
        .modifier(SiteNewPage(workspace: workspace))
        .modifier(SiteNewName(workspace: workspace))
        #if targetEnvironment(macCatalyst)
        // An iPhone's are all `SitePhoneWorkspace`'s: only one can be up there.
        .ripulSheet(item: $workspace.adds) { SiteAddView(workspace: workspace, to: $0) }
        .ripulSheet(item: $workspace.sheet, size: workspace.sheet?.isForm == true ? .form : .page) { panel($0) }
        #endif
        .onAppear {
            workspace.hasDesk = true
            workspace.openPhones()
        }
        .task { await keepPicture() }
        .onReceive(workspace.showing.wanted) { asked in signIn(at: asked.door, inPrivate: asked.inPrivate) }
        // Leaving must not lose the last second of typing.
        .onDisappear {
            workspace.hasDesk = false
            workspace.keepPhones()
            Task { await workspace.editor.save() }
        }
        .onChange(of: isInSight) { _, inSight in
            if !inSight { workspace.keepPhones() }
            Task {
                if inSight {
                    await workspace.editor.refresh()
                    await workspace.showing.check()
                } else { await workspace.editor.save() }
            }
        }
    }

    /// What a website asks for itself is asked for in a sheet. One that signs in on its own page alone is gone to at once.
    private func signIn(at door: SiteDoor, inPrivate: Bool) {
        guard let signIn = workspace.showing.signIn(at: door) else { return }
        guard door.form.fields.isEmpty, let visit = signIn.visit(from: SiteSignInSheet.scheme) else { return workspace.sheet = .signIn(door) }
        Task {
            // Closed without signing in, there is nothing to say.
            guard let back = try? await web.authenticate(using: visit.url, callbackURLScheme: visit.scheme, preferredBrowserSession: inPrivate ? .ephemeral : .shared) else { return }
            await signIn.finish(visit, with: back)
            if signIn.session != nil { await comeIn(at: door) }
        }
    }

    /// In, and so to the app itself: it is what they signed in for.
    private func comeIn(at door: SiteDoor) async {
        await workspace.showing.look(through: door)
        if workspace.showing.door == door { workspace.use(nil) }
    }

    /// Out of sight, an agent asked in a chat may change the same draft.
    private var isInSight: Bool { screenIsShown && scenePhase == .active }

    /// The live site's home page as it looks once its rows are in, for the list of sites.
    private func keepPicture() async {
        try? await Task.sleep(for: .seconds(3))
        // Nobody's own rows: it stays after they have signed out.
        guard workspace.showing.held.isEmpty, !workspace.showing.isChanging, !workspace.showing.asks, workspace.app == nil, workspace.editor.draft == nil, !workspace.editor.canUndo else { return }
        for phone in workspace.phones where workspace.page(phone.pageId)?.isHome == true && !phone.setup.isTurned {
            guard let picture = phone.picture(scale: 2) else { continue }
            return await SitePictures.shared.keep(picture, of: workspace.editor.siteId)
        }
    }

    @ViewBuilder
    private func panel(_ panel: SitePanel) -> some View {
        switch panel {
        case .publish: SitePublishView(workspace: workspace) { workspace.undoes = $0 }
        case .versions: SiteVersionsView(workspace: workspace) { open(nil, $0) }
        case .compare: SiteCompareView(workspace: workspace) { workspace.sheet = nil }
        case .signIn(let door):
            if let signIn = workspace.showing.signIn(at: door) {
                SiteSignInSheet(door: door, signIn: signIn) { Task { await comeIn(at: door) } }
            }
        }
    }

    private var notices: SiteNotices { SiteNotices(workspace: workspace) { open($0, nil) } }
}

/// Choosing a block, to go where it was asked for.
struct SiteAddView: View {
    let workspace: SiteWorkspace
    let to: SiteAddition

    var body: some View {
        SiteBlockPicker(catalogue: workspace.catalogue) { type in
            guard let page = workspace.active?.pageId else { return }
            workspace.editor.add(type, to: page, in: to.place, at: to.index)
            workspace.showsOutline = false
        }
    }
}

enum SitePanel: Identifiable, Hashable {
    case publish, versions, compare, signIn(SiteDoor)

    var id: String {
        switch self {
        case .publish: "publish"
        case .versions: "versions"
        case .compare: "compare"
        case .signIn(let door): "signIn " + door.id
        }
    }

    static func == (one: SitePanel, other: SitePanel) -> Bool { one.id == other.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// A few boxes to fill in, and not a page to read.
    var isForm: Bool {
        switch self {
        case .signIn: true
        case .publish, .versions, .compare: false
        }
    }
}
/// What a workspace on an iPhone lists in a sheet.
enum SitePhoneList: String, Identifiable { case pages, tool; var id: String { rawValue } }
struct SiteAddition: Identifiable { let id = UUID(); let place: SitePlace?; let index: Int? }

#endif
