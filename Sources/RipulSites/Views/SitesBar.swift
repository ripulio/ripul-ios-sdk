#if os(iOS)
import Combine
import SwiftUI
import RipulAgentCore

/// What the bar says of the open site. The bar is drawn again when one of these changes, and not for each letter typed.
@MainActor
final class SitesBarState: ObservableObject {
    struct Now: Equatable {
        var draft: SiteDraft.ID?
        var name: String?
        var save = SiteEditor.SaveState.saved
        var canPublish = false
        var canRedo = false
        var person: SiteDoor.ID?
        var held: Set<SiteDoor.ID> = []
        var isChanging = false
        /// One phone fills the screen, and the bar with it.
        var isFilled = false
    }

    @Published private(set) var now = Now()
    private(set) weak var workspace: SiteWorkspace?
    private var following: AnyCancellable?

    func follow(_ workspace: SiteWorkspace?) {
        self.workspace = workspace
        guard let workspace else { following = nil; now = Now(); return }
        now = Self.read(workspace)
        // Both say so just before they change.
        following = workspace.objectWillChange.merge(with: workspace.showing.objectWillChange).receive(on: DispatchQueue.main).sink { [weak self, weak workspace] in
            guard let self, let workspace else { return }
            let next = Self.read(workspace)
            if next != now { now = next }
        }
    }

    private static func read(_ workspace: SiteWorkspace) -> Now {
        let editor = workspace.editor, showing = workspace.showing
        return Now(draft: editor.draft?.id, name: editor.draft?.name, save: editor.saveState, canPublish: editor.draft != nil || editor.canUndo, canRedo: editor.canRedo,
                   person: showing.door?.id, held: showing.held, isChanging: showing.isChanging, isFilled: workspace.isFilled)
    }
}

/// The app's own bar over the list of sites, and over the page of one: the same bar, whose words and buttons change as
/// the page slides in.
struct SitesBar: View {
    @ObservedObject var model: SitesModel
    @ObservedObject var state: SitesBarState
    let width: CGFloat
    let openSidebar: (() -> Void)?
    let screenTip: ((String) -> AnyView)?

    private static let live = "live"
    private var workspace: SiteWorkspace? { model.isIn && model.shown != nil ? state.workspace : nil }
    private var canPublish: Bool { workspace != nil && state.now.canPublish }
    /// The folder on screen, with no site over it.
    private var folder: SiteFolder? { model.isIn ? nil : model.shelf.folder(model.folder) }
    /// Those that were put away: nothing is done with that one itself.
    private var isAway: Bool { folder?.id == SiteShelf.awayFolder.id }
    /// For the word on the button, and not its arrow alone.
    private var isWide: Bool { width > 520 }

    var body: some View {
        let isIn = model.isIn, folder = folder, isList = !isIn && folder == nil
        GlassTopBar(
            title: isIn ? model.visit?.name ?? "" : folder?.name ?? "Sites",
            subtitle: isIn ? "Opening…" : model.list == nil ? nil : model.shelf.contents(of: folder?.id),
            scope: versions,
            leadingIcon: isList ? "line.3.horizontal" : "chevron.left",
            showLeading: !isList || openSidebar != nil,
            leadingIdentifier: isList ? nil : "Sites.back",
            screenKey: isList ? "sites" : nil,
            screenTip: screenTip,
            onLeading: { if model.isIn { model.close() } else if model.folder != nil { model.goBack() } else { openSidebar?() } },
            // A folder's own page has this in its menu, with what can be done with the folder.
            actionIcon: isList ? "folder.badge.plus" : nil,
            onAction: isList ? { model.naming = .init() } : nil,
            actionLabel: "New Folder",
            glassSpacing: 8,
            trailingAccessory: accessory,
            centerInset: canPublish && isWide ? 152 : nil,
            showsMenu: workspace != nil || folder != nil && !isAway,
            menuKey: "\(isIn) \(state.now) \(folder.map { "\($0) \(model.shelf.folders)" } ?? "")"
        ) {
            if let workspace {
                SiteMenu(workspace: workspace)
            } else if let folder {
                Button("New Folder…", systemImage: "folder.badge.plus") { model.naming = .init(parent: folder.id) }
                SiteFolderItems(model: model, folder: folder)
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.65), value: isIn)
        .animation(.spring(response: 0.6, dampingFraction: 0.65), value: folder?.id)
    }

    /// Over the list, how it is shown.
    private var accessory: (() -> AnyView)? {
        guard model.isIn else { return { AnyView(RipulCollectionLayoutMenu(layout: $model.layout, identifier: "Sites.layout")) } }
        return canPublish ? { AnyView(publish) } : nil
    }

    /// The live site and its drafts, under the site's name: a tap on it goes to another.
    private var versions: GlassTopBarScope? {
        guard let workspace, let site = model.visit else { return nil }
        var drafts = model.versions
        // One made a moment ago, by the first change.
        if let draft = workspace.editor.draft, !drafts.contains(where: { $0.id == draft.id }) { drafts.insert(draft, at: 0) }
        let options = [GlassTopBarScope.Option(id: Self.live, title: "Live", icon: "globe")] + drafts.map { GlassTopBarScope.Option(id: $0.id, title: $0.name, icon: "pencil") }
        let now = GlassTopBarScope.Option(id: state.now.draft ?? Self.live, title: words, icon: canPublish && !isWide ? "" : state.now.draft == nil ? "globe" : "pencil")
        return GlassTopBarScope(options: options, current: now, detail: state.now.person == nil ? nil : "Signed in") { picked in
            model.show(site, draft: drafts.first { $0.id == picked.id })
        }
    }

    /// Which version this is, unless there is something to say of it.
    private var words: String {
        if model.opening != nil { return "Opening…" }
        switch state.now.save {
        case .waiting, .saving: return "Saving…"
        case .failed: return "Not saved"
        case .saved: return state.now.name ?? "Live"
        }
    }

    private var publish: some View {
        Button { workspace?.sheet = .publish } label: {
            Group { if isWide { Text("Publish").font(.ripul(SiteText.label, weight: .semibold)).padding(.horizontal, 16) } else { Image(systemName: "arrow.up").font(.ripulIcon(size: 18, weight: .semibold)) } }
                .foregroundStyle(.ripul(.onAccent))
                .frame(minWidth: 44)
                .frame(height: 44)
                .contentShape(Capsule())
                .ripulGlassCapsule(tint: .ripul(.accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Publish")
        .accessibilityIdentifier("Sites.publishButton")
    }
}

/// What can be done with the folder on screen: its own page's menu.
private struct SiteFolderItems: View {
    @ObservedObject var model: SitesModel
    let folder: SiteFolder

    var body: some View {
        let shelf = model.shelf, here = shelf.path(to: folder.id).dropLast().last?.id, places = shelf.destinations(for: folder.id)
        Button("Rename…", systemImage: "pencil") { model.naming = .init(folder: folder) }
        if !places.isEmpty || here != nil {
            RipulMenu { MenuIcons { SiteDestinations(model: model, folders: places, here: here) { model.move(folder, to: $0) } }} label: { Label("Move to Folder", systemImage: "folder") }
        }
        Button("Delete Folder…", systemImage: "trash", role: .destructive) { model.askToDelete(folder) }
    }
}

private struct SiteDestinations: View {
    let model: SitesModel
    let folders: [SiteFolder]
    let here: SiteFolder.ID?
    let move: (SiteFolder.ID?) -> Void

    var body: some View {
        if here != nil { Button("Out of “\(here.map { model.shelf.name(of: $0) } ?? "")”", systemImage: "arrow.up.left") { move(nil) } }
        ForEach(folders) { place in
            Button(model.shelf.name(of: place.id), systemImage: place.id == here ? "checkmark" : "folder") { move(place.id) }.disabled(place.id == here)
        }
    }
}
/// What else there is to do with the open site.
private struct SiteMenu: View {
    @ObservedObject var workspace: SiteWorkspace
    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        if editor.draft != nil || editor.canUndo { Button("Publish…", systemImage: "arrow.up") { workspace.sheet = .publish } }
        Button("Redo", systemImage: "arrow.uturn.forward") { editor.redo() }.disabled(!editor.canRedo)
        Button("Versions", systemImage: "clock.arrow.circlepath") { workspace.sheet = .versions }
        Button("Text Boxes", systemImage: "character.textbox") { workspace.sheet = .boxes }
        Button("Check for Changes", systemImage: "arrow.clockwise") { Task { await editor.refresh() } }
        SitePersonItems(showing: workspace.showing)
    }
}
#endif
