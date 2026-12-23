#if targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgent

/// The Mac's workspace: pages and outline, the desk, and the settings.
struct SiteMacWorkspace: View {
    @ObservedObject var workspace: SiteWorkspace
    let name: String
    let close: () -> Void
    @Binding var sheet: SitePanel?
    let notices: AnyView

    @Environment(\.screenIsShown) private var screenIsShown
    @State private var zoom: CGFloat = 0.75
    @State private var request = SiteDeskRequest()
    @State private var place = CGRect.zero
    @StoredDefault("ripul.sites.showsPages") private var showsPages = true
    @StoredDefault("ripul.sites.showsSettings") private var showsSettings = true

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider()
            notices.frame(maxWidth: .infinity).background(Color.ripul(.surfaceSunken))
            HStack(spacing: 0) {
                if showsPages {
                    pages.frame(width: 248)
                    Divider()
                }
                SiteDesk(workspace: workspace, request: request, zoomed: { zoom = $0 }, isShown: screenIsShown, place: place)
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
        .background { shortcuts }
    }

    // MARK: - The bar

    private var bar: some View {
        HStack(spacing: 14) {
            Button("Sites", systemImage: "chevron.left", action: close)
                .accessibilityIdentifier("Sites.back")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1)
                SiteSaveLabel(workspace: workspace)
            }
            Spacer(minLength: 8)
            Picker("", selection: Binding(get: { workspace.tool?.id ?? "" }, set: { workspace.use($0) })) {
                ForEach(workspace.tools, id: \.id) { Text($0.title).tag($0.id) }
                Text("Use").tag("")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("With a tool, a click on a phone picks something. Use: the phones work as the app does.")
            .disabled(workspace.borrowsFrom != nil)
            .accessibilityIdentifier("Sites.mode")
            Spacer(minLength: 8)
            icon("Undo", "arrow.uturn.backward", editor.canUndo) { editor.undo() }.help(editor.undoName.map { "Undo \($0)" } ?? "Undo")
            icon("Redo", "arrow.uturn.forward", editor.canRedo) { editor.redo() }.help(editor.redoName.map { "Redo \($0)" } ?? "Redo")
            Divider().frame(height: 18)
            HStack(spacing: 2) {
                icon("Zoom Out", "minus.magnifyingglass") { request.ask(.zoom(by: 1 / 1.2)) }
                Button { request.ask(.fit) } label: { Text(verbatim: "\(Int((zoom * 100).rounded()))%").font(.ripul(SiteText.small)).monospacedDigit().frame(width: 42) }
                    .buttonStyle(.plain).foregroundStyle(.ripul(.textSecondary)).help("Fit every phone")
                icon("Zoom In", "plus.magnifyingglass") { request.ask(.zoom(by: 1.2)) }
            }
            SitePersonMenu(showing: workspace.showing) { sheet = .signIn($0) } label: { isSignedIn in
                Image(systemName: isSignedIn ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
                    .foregroundStyle(isSignedIn ? .ripul(.accent) : .ripul(.text)).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .modifier(SitePlainMenu())
            .help("Sign in, to see the site as one of its people")
            phonesMenu
            icon("Pages and Outline", "sidebar.left") { showsPages.toggle() }
            icon("Settings", "sidebar.right") { showsSettings.toggle() }
            RipulMenu {
                Button("Versions and Drafts", systemImage: "clock.arrow.circlepath") { sheet = .versions }
                Button("Check for Changes", systemImage: "arrow.clockwise") { Task { await editor.refresh() } }
            } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(Rectangle()) }
                .modifier(SitePlainMenu())
            Button("Publish") { sheet = .publish }
                .ripulProminentButtonStyle()
                .disabled(editor.draft == nil && !editor.canUndo)
                .accessibilityIdentifier("Sites.publishButton")
        }
        .font(.ripul(SiteText.label))
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(Color.ripul(.canvas))
    }

    private func icon(_ name: LocalizedStringKey, _ symbol: String, _ isOn: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
            .foregroundStyle(isOn ? .ripul(.text) : .ripul(.textQuaternary))
            .disabled(!isOn)
            .help(Text(name))
    }

    private var phonesMenu: some View {
        RipulMenu {
            if let page = workspace.page(workspace.active?.pageId) {
                Button("Another Phone With \(page.title)", systemImage: "plus.rectangle.on.rectangle") { workspace.open(page) }
                Button("\(page.title) on Every Size", systemImage: "rectangle.split.3x1") {
                    workspace.openEverySize(of: page)
                    request.ask(.fit)
                }
            }
            Button("Line Them Up", systemImage: "align.vertical.top") {
                workspace.tidy()
                request.ask(.fit)
            }
        } label: { Image(systemName: "rectangle.portrait.on.rectangle.portrait").frame(width: 26, height: 26).contentShape(Rectangle()) }
            .modifier(SitePlainMenu())
            .help("Phones")
            .accessibilityIdentifier("Sites.phones")
    }

    // MARK: - Pages and outline

    private var pages: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pages").font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.textSecondary))
                Spacer()
                Button("New Page", systemImage: "plus") { sheet = .newPage }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.ripul(.accent)).font(.ripul(SiteText.label))
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            SitePageList(workspace: workspace).frame(maxHeight: workspace.tool == nil ? .infinity : 280)
            Divider()
            if let tool = workspace.tool {
                HStack {
                    Text(tool.listTitle).font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.textSecondary))
                    Spacer()
                    if tool is SiteBlocksTool {
                        Button("Add Block", systemImage: "plus") { workspace.adds = SiteAddition(place: nil, index: nil) }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.ripul(.accent)).font(.ripul(SiteText.label))
                            .accessibilityIdentifier("Sites.addBlockButton")
                    }
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                tool.list(workspace)
            }
        }
        .background(Color.ripul(.canvas))
    }

    // MARK: - Keys

    private var shortcuts: some View {
        ZStack {
            key("Undo", "z") { editor.undo() }
            key("Redo", "z", [.command, .shift]) { editor.redo() }
            key("Tool or Use", "e") { workspace.use(workspace.tool == nil ? workspace.tools.first?.id : nil) }
            key("Check for Changes", "r") { Task { await editor.refresh() } }
            key("Fit", "0") { request.ask(.fit) }
            key("Zoom In", "=") { request.ask(.zoom(by: 1.2)) }
            key("Zoom Out", "-") { request.ask(.zoom(by: 1 / 1.2)) }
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
#endif
