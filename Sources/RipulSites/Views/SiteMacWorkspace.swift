#if targetEnvironment(macCatalyst)
import SwiftUI
import RipulCmsCore
import RipulAgentCore

/// The Mac's workspace, Ripul's `site_open_mac` page: a bar with all there is to do, over the pages and outline, the desk of
/// live phones, and the settings (`SiteMacDesk`).
struct SiteMacWorkspace: View {
    @ObservedObject var workspace: SiteWorkspace
    let name: String
    let close: () -> Void
    let notices: SiteNotices
    @StateObject private var look = SiteMacLook()
    @StoredDefault("ripul.sites.showsPages") private var showsPages = true
    @StoredDefault("ripul.sites.showsSettings") private var showsSettings = true

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        SiteMacBar(workspace: workspace, showing: workspace.showing, look: look, name: name, showsPages: showsPages, showsSettings: showsSettings, notices: notices, act: act)
            .background(Color.ripul(.canvas))
            .background { shortcuts }
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        let id = said.string("id") ?? ""
        switch name {
        case "open.close": close()
        case "open.publish": workspace.sheet = .publish
        case "open.zoom": look.request.ask(said.string("by") == "fit" ? .fit : .zoom(by: said.string("by") == "in" ? 1.2 : 1 / 1.2))
        case "open.side": if said.string("which") == "pages" { showsPages.toggle() } else { showsSettings.toggle() }
        case "open.phones": phones(id)
        case "open.more": if id == "versions" { workspace.sheet = .versions } else if id == "compare" { workspace.sheet = .compare } else if id == "refresh" { Task { await editor.refresh() } } else { workspace.showing.act(id) }
        default: SiteOpenRows.act(name, said, on: workspace)
        }
    }

    private func phones(_ id: String) {
        if id == "tidy" { workspace.tidy(); look.request.ask(.fit); return }
        if id == "together" { workspace.isTogether.toggle(); return }
        if id == "one" { workspace.keepOnlyActivePhone(); look.request.ask(.fit); return }
        guard let page = workspace.page(workspace.active?.pageId) else { return }
        if id == "another" { workspace.open(page) }
        if id == "everySize" { workspace.openEverySize(of: page); look.request.ask(.fit) }
    }

    // MARK: - Keys

    private var shortcuts: some View {
        ZStack {
            key("Undo", "z") { editor.undo() }
            key("Redo", "z", [.command, .shift]) { editor.redo() }
            key("Tool or Use", "e") { workspace.use(workspace.tool == nil ? workspace.tools.first?.id : nil) }
            key("Check for Changes", "r") { Task { await editor.refresh() } }
            key("Fit", "0") { look.request.ask(.fit) }
            key("Zoom In", "=") { look.request.ask(.zoom(by: 1.2)) }
            key("Zoom Out", "-") { look.request.ask(.zoom(by: 1 / 1.2)) }
            if let ref = editor.selection {
                let title = workspace.title(of: ref)
                key("Duplicate", "d") { editor.duplicate(ref, called: title) }
                key("Delete", .delete) { editor.remove(ref, called: title) }
                key("Move Up", .upArrow, [.command, .option]) { editor.nudge(ref, by: -1, called: title) }
                key("Move Down", .downArrow, [.command, .option]) { editor.nudge(ref, by: 1, called: title) }
                key("Select What Holds It", .upArrow) { if let holder = editor.document.ancestors(of: ref).last { editor.selection = holder } }
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ name: LocalizedStringKey, _ key: KeyEquivalent, _ with: EventModifiers = .command, _ action: @escaping () -> Void) -> some View {
        Button(name, action: action).keyboardShortcut(key, modifiers: with)
    }
}

/// How near the desk is looked at, for the bar that says so and the desk that is.
@MainActor
private final class SiteMacLook: ObservableObject {
    @Published var zoom: CGFloat = 0.75
    @Published var request = SiteDeskRequest()
}

private struct SiteMacBar: View {
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject var showing: SiteShowing
    @ObservedObject var look: SiteMacLook
    let name: String
    let showsPages: Bool
    let showsSettings: Bool
    let notices: SiteNotices
    let act: @MainActor (String, [String: CmsJSON]) -> Void

    var body: some View {
        SitesPage(slug: "site_open_mac", rows: [SiteOpenRows.mac: [SiteOpenRows.mac(of: workspace, called: name, zoom: look.zoom, showsPages: showsPages, showsSettings: showsSettings)]],
                  slots: ["sites.desk": { [workspace, look, notices] _ in AnyView(SiteMacDesk(workspace: workspace, look: look, notices: notices)) }], act: act)
    }
}

/// What is under the bar: the page's one part of its own, for its phones are live, and are windows.
private struct SiteMacDesk: View {
    @ObservedObject var workspace: SiteWorkspace
    let look: SiteMacLook
    let notices: SiteNotices
    @Environment(\.screenIsShown) private var screenIsShown
    @State private var request = SiteDeskRequest()
    @State private var place = CGRect.zero
    @StoredDefault("ripul.sites.showsPages") private var showsPages = true
    @StoredDefault("ripul.sites.showsSettings") private var showsSettings = true

    var body: some View {
        VStack(spacing: 0) {
            // In a row of their own: over the desk they would be behind the phones.
            notices.frame(maxWidth: .infinity).background(Color.ripul(.surfaceSunken))
            HStack(spacing: 0) {
                if showsPages {
                    pages.frame(width: 248)
                    Divider()
                }
                SiteDesk(workspace: workspace, request: request, zoomed: { look.zoom = $0 }, isShown: screenIsShown, place: place)
                    .background(Color.ripul(.surfaceSunken))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
                    .overlay {
                        if workspace.phones.isEmpty {
                            ContentUnavailableView(themed: "No phones on the desk", systemImage: "iphone", description: Text("Choose a page on the left to put it on one."))
                        }
                    }
                if showsSettings, let tool = workspace.tool {
                    Divider()
                    tool.panel(workspace).padding(.top, 10).background(SiteShade.ground).frame(width: 300)
                }
            }
        }
        .onReceive(look.$request) { request = $0 }
    }

    /// The site's pages, and under them what the tool in hand lists.
    private var pages: some View {
        VStack(spacing: 0) {
            // A page is cut nowhere, as most fill a screen: these stand one over the other.
            SitePageList(workspace: workspace).frame(maxHeight: workspace.tool == nil ? .infinity : 312).clipped()
            Divider()
            if let tool = workspace.tool { tool.list(workspace).clipped() }
        }
        .background(Color.ripul(.canvas))
    }
}
#endif
