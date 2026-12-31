#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
import RipulCmsCore
import RipulThemeKit
import RipulUI

/// The bar over an app whose site is being edited in it. It starts clear of the app's tab bar, and a
/// drag takes it to the top when it is in the way.
struct SiteAppBar: View {
    @ObservedObject var workspace: SiteWorkspace
    let close: () -> Void
    @Binding var sheet: SitePanel?
    let notices: SiteNotices
    let panel: (SitePanel) -> AnyView

    @Environment(\.horizontalSizeClass) private var width
    @State private var room = CGSize.zero
    @State private var lists: SitePhoneList?
    @State private var isAtTop = false
    @GestureState private var pull: CGFloat = 0
    @State private var asksToStop = false
    /// The settings stand on the side the block picked is not on.
    @State private var settingsLead = false

    private var editor: SiteEditor { workspace.editor }
    private var hasSidePanel: Bool { width == .regular && room.width > 700 }
    private var isEditing: Bool { workspace.tool != nil }
    /// The settings standing beside the page, where there is room, and how much they take of it.
    private var sideTool: (any SiteTool)? { hasSidePanel && workspace.showsPanel ? workspace.tool : nil }
    private static let sideWidth: CGFloat = 330

    var body: some View {
        ZStack {
            Color.clear
            if let sideTool { settings(sideTool) }
            VStack(spacing: 10) {
                if isAtTop { bar; notices } else { notices; bar }
            }
            .background { SiteAppSolid() }
            .offset(y: pull)
            .frame(maxHeight: .infinity, alignment: isAtTop ? .top : .bottom)
            // Clear of the app's title at the top, and of its tab bar at the foot.
            .padding(.vertical, isAtTop ? 52 : 66)
            .padding(.horizontal, 12)
            // In what the settings leave of the page.
            .padding(settingsLead ? .leading : .trailing, sideTool == nil ? 0 : Self.sideWidth + 16)
            .animation(.snappy, value: sideTool == nil)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onChange(of: editor.selection) { stand() }
        .onChange(of: editor.selectedPart) { stand() }
        .onChange(of: workspace.touched) { stand() }
        // The bar's window is made by hand, and SwiftUI tells it nothing of the scene.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in Task { await editor.save() } } // perf-ok: only while the app's site is being edited in it
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await editor.refresh() } } // perf-ok: as above
        .modifier(SitePhoneSheets(workspace: workspace, sheet: $sheet, lists: $lists, hasSidePanel: hasSidePanel, panel: panel))
        .ripulConfirmationDialog("Stop editing?", isPresented: $asksToStop, titleVisibility: .visible) {
            Button("Stop Editing") { stop() }
            Button("Publish…") { sheet = .publish }
        } message: { Text("Your changes are kept as a draft, and the app goes back to the live site.") }
    }

    /// Beside what was picked, and not over it.
    private func stand() {
        if let selection = editor.selection {
            guard let frame = workspace.active?.frame(of: selection, item: editor.selectedPart?.item) else { return }
            settingsLead = frame.minX > room.width / 2
        } else if let touched = workspace.touched {
            settingsLead = touched.x > room.width / 2
        }
    }

    /// Ripul's `site_app_bar` page, dragged to the top or the foot.
    private var bar: some View {
        SitesPage(slug: "site_app_bar", rows: [SiteOpenRows.appBar: [SiteOpenRows.appBar(of: workspace)]], within: EdgeInsets(), act: act)
            .frame(maxWidth: isEditing ? 400 : 260)
            .contentShape(.capsule)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .updating($pull) { drag, pull, _ in pull = drag.translation.height }
                    .onEnded { drag in
                        guard abs(drag.predictedEndTranslation.height) > room.height / 4 else { return }
                        withAnimation(.snappy) { isAtTop = drag.predictedEndTranslation.height < 0 }
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("SiteAppBar")
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        let id = said.string("id") ?? ""
        switch name {
        case "bar.use": workspace.use(nil)
        case "bar.edit": workspace.carryOn()
        case "bar.outline": lists = .tool
        case "bar.publish": sheet = .publish
        case "bar.stop": if hasChanges { asksToStop = true } else { stop() }
        case "bar.more" where id.hasPrefix("tool:"): workspace.use(String(id.dropFirst("tool:".count)))
        case "bar.more":
            switch id {
            case "redo": editor.redo()
            case "pages": lists = .pages
            case "newPage": workspace.isNamingPage = true
            case "versions": sheet = .versions
            case "compare": sheet = .compare
            case "refresh": Task { await editor.refresh() }
            default: break
            }
        default: SiteOpenRows.act(name, said, on: workspace)
        }
    }

    /// The settings on a screen wide enough to stand them beside the page.
    private func settings(_ tool: any SiteTool) -> some View {
        tool.panel(workspace)
            .modifier(SiteOverKeyboard(workspace: workspace))
            .padding(.top, 10)
            .overlay(alignment: .topTrailing) {
                SitePanelClose {
                    workspace.showsPanel = false
                    tool.closedPanel(workspace)
                }
                .padding(.top, 10)
            }
            .frame(width: Self.sideWidth)
            .frame(maxHeight: .infinity)
            .background(SiteShade.ground)
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.ripul(.separator), lineWidth: 0.5) }
            .background { SiteAppSolid() }
            .shadow(color: .black.opacity(0.22), radius: 18, y: 6) // theme-exempt: the shadow of something over the page
            .padding(16)
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, alignment: settingsLead ? .leading : .trailing)
    }

    private var hasChanges: Bool { editor.draft != nil || editor.canUndo }

    /// The last second of typing is saved first.
    private func stop() {
        Task {
            await editor.save()
            close()
        }
    }
}
#endif
