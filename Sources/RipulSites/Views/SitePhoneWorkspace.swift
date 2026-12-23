#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgent

/// The iPhone's workspace: a phone at a time, or several side by side to compare, with the pages,
/// the outline and the settings a tap away. On an iPhone wide enough the settings stand beside it.
struct SitePhoneWorkspace: View {
    @ObservedObject var workspace: SiteWorkspace
    let name: String
    let close: () -> Void
    @Binding var sheet: SitePanel?
    let notices: AnyView
    let panel: (SitePanel) -> AnyView

    @Environment(\.horizontalSizeClass) private var width
    @State private var room = CGSize.zero
    /// Several phones at once, each smaller.
    @State private var isWide = false
    @State private var lists: SitePhoneList?

    private var editor: SiteEditor { workspace.editor }
    private var hasSidePanel: Bool { width == .regular && room.width > 700 }

    var body: some View {
        VStack(spacing: 0) {
            bar
            HStack(spacing: 0) {
                desk.overlay(alignment: .top) { notices.padding(12) }
                if hasSidePanel, let tool = workspace.tool {
                    Divider()
                    tool.panel(workspace).modifier(SiteOverKeyboard(workspace: workspace)).padding(.top, 10)
                        // Up against the inset of a screen on its side, its lines would run on under it.
                        .padding(.trailing, 1)
                        .background(SiteShade.ground).frame(width: 330)
                }
            }
            tools
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .modifier(SitePhoneSheets(workspace: workspace, sheet: $sheet, lists: $lists, hasSidePanel: hasSidePanel, panel: panel))
    }

    // MARK: - Bars

    private var bar: some View {
        HStack(spacing: 12) {
            Button("Sites", systemImage: "chevron.left", action: close).labelStyle(.iconOnly).frame(width: 36, height: 36).accessibilityIdentifier("Sites.back")
            VStack(spacing: 1) {
                Text(verbatim: name).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1)
                SiteSaveLabel(workspace: workspace)
            }
            .frame(maxWidth: .infinity)
            SitePersonMenu(showing: workspace.showing) { sheet = .signIn($0) } label: { isSignedIn in
                Image(systemName: isSignedIn ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
                    .font(.ripul(.title3)).foregroundStyle(isSignedIn ? .ripul(.accent) : .ripul(.text)).frame(width: 36, height: 44).contentShape(Rectangle())
            }
            Button("Publish") { sheet = .publish }
                .font(.ripul(SiteText.row, weight: .semibold))
                .disabled(editor.draft == nil && !editor.canUndo)
                .accessibilityIdentifier("Sites.publishButton")
        }
        .padding(.horizontal, 12)
        .frame(height: 50)
    }

    private var tools: some View {
        HStack {
            SiteToolButton("Pages", "doc.on.doc") { lists = .pages }
            SiteToolButton("Outline", "list.bullet.indent", workspace.tool != nil) { lists = .tool }
            SiteToolButton("Add Block", "plus.circle.fill", workspace.tool is SiteBlocksTool) { workspace.adds = SiteAddition(place: nil, index: nil) }
            SiteToolButton("Undo", "arrow.uturn.backward", editor.canUndo) { editor.undo() }
            // Two ways of working are a button; more are a menu of them.
            if workspace.tools.count > 1 {
                RipulMenu {
                    ForEach(workspace.tools, id: \.id) { tool in Button { workspace.use(tool.id) } label: { if workspace.tool?.id == tool.id { Label(tool.title, systemImage: "checkmark") } else { Text(tool.title) } } }
                    Button("Use the App", systemImage: workspace.tool == nil ? "checkmark" : "play") { workspace.use(nil) }
                } label: { Image(systemName: workspace.tool == nil ? "play" : "pencil").font(.ripul(.title3)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
                    .disabled(workspace.borrowsFrom != nil)
                    // Which way of working is in hand, for whoever can't see its symbol.
                    .accessibilityLabel(Text(workspace.tool?.title ?? "Use the App"))
                    .accessibilityIdentifier("Sites.tools")
            } else {
                SiteToolButton(workspace.tool == nil ? "Edit" : "Use", workspace.tool == nil ? "pencil" : "play", workspace.borrowsFrom == nil) { workspace.use(workspace.tool == nil ? workspace.tools.first?.id : nil) }
            }
            SiteToolButton(isWide ? "One Phone" : "Side by Side", isWide ? "iphone" : "rectangle.split.3x1") { withAnimation(.snappy) { isWide.toggle() } }
            RipulMenu {
                Button("Redo", systemImage: "arrow.uturn.forward") { editor.redo() }.disabled(!editor.canRedo)
                if let page = workspace.page(workspace.active?.pageId) {
                    Button("Another Phone With This Page", systemImage: "plus.rectangle.on.rectangle") { workspace.open(page) }
                    Button("This Page on Every Size", systemImage: "rectangle.split.3x1") {
                        workspace.openEverySize(of: page)
                        withAnimation(.snappy) { isWide = true }
                    }
                }
                Button("Versions", systemImage: "clock.arrow.circlepath") { sheet = .versions }
                Button("Check for Changes", systemImage: "arrow.clockwise") { Task { await editor.refresh() } }
            } label: { Image(systemName: "ellipsis.circle").font(.ripul(.title3)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
        }
        .foregroundStyle(.ripul(.text))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    // MARK: - The phones

    private var desk: some View {
        let height = max(0, room.height - 50 - 56 - 44)
        let width = room.width - (hasSidePanel && workspace.tool != nil ? 331 : 0)
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .center, spacing: isWide ? 20 : 0) {
                ForEach(workspace.phones) { phone in
                    SitePhoneCard(phone: phone, workspace: workspace, height: isWide ? height * 0.62 : height, width: isWide ? nil : max(1, width - 40))
                        // One at a time, each fills the desk, so a swipe brings the next.
                        .frame(width: isWide ? nil : max(1, width))
                        .id(phone.id)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, isWide ? 20 : 0)
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: isWide ? .never : .always))
        .scrollPosition(id: $workspace.activeID)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ripul(.surfaceSunken))
    }
}

/// One phone, as large as the room allows, under its page's name.
private struct SitePhoneCard: View {
    @ObservedObject var phone: SitePhone
    @ObservedObject var workspace: SiteWorkspace
    let height: CGFloat
    let width: CGFloat?

    var body: some View {
        let scale = phone.setup.scale(fitting: CGSize(width: width ?? .greatestFiniteMagnitude, height: max(1, height)))
        VStack(spacing: 6) {
            SitePhoneTitle(phone: phone, workspace: workspace).frame(width: max(200, phone.setup.size.width * scale), height: 34)
            SitePhoneFrame(phone: phone, workspace: workspace, scale: scale)
                .frame(width: phone.setup.size.width * scale, height: phone.setup.size.height * scale)
                .background {
                    RoundedRectangle(cornerRadius: phone.setup.phone.corner * scale + 4, style: .continuous)
                        .fill(Color(white: 0.07)) // theme-exempt: the colour of a phone's edge
                        .padding(-4)
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 6) // theme-exempt: the shadow a phone casts
                }
        }
    }
}
#endif
