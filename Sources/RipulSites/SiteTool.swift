#if os(iOS)
import SwiftUI
import RipulAgentCore

/// A way of working on a site: what stands on each side of the desk, and what a tap on a phone
/// means. Blocks is one, Theme another. A new one is a file of its own and a line in
/// `SiteWorkspace.tools`; with none in hand, the phones work as the app does.
///
/// Every change goes through `workspace.editor`, so all tools share one draft and one undo.
@MainActor
protocol SiteTool: AnyObject {
    var id: String { get }
    /// On the switch: "Blocks".
    var title: LocalizedStringKey { get }
    /// Beside its name on the switch, or in its place where there is no room for it.
    var symbol: String { get }
    /// What its list is of, over it: "On This Page".
    var listTitle: LocalizedStringKey { get }

    /// Beside the desk on the left, under the pages; a sheet on an iPhone.
    func list(_ workspace: SiteWorkspace) -> AnyView
    /// Beside the desk on the right. On an iPhone at the foot of the screen, while `workspace.showsPanel` is on.
    func panel(_ workspace: SiteWorkspace) -> AnyView

    /// Taken in hand, and put down: anything it drew over the phones goes with it.
    func began(_ workspace: SiteWorkspace)
    func ended(_ workspace: SiteWorkspace)
    /// A phone is on screen, with an `overlay` to draw on: each one there when the tool is taken in
    /// hand, and each one opened after.
    func appeared(_ phone: SitePhone, in workspace: SiteWorkspace)
    /// Something on a phone's page came, went, or was laid out again.
    func moved(_ phone: SitePhone, in workspace: SiteWorkspace)
    /// Something is picked, for its panel to be about. While nothing is, a panel with two sides (`siteTurnsOver`) has the list.
    func hasPicked(_ workspace: SiteWorkspace) -> Bool
    /// The iPhone's panel was closed by the person.
    func closedPanel(_ workspace: SiteWorkspace)
    /// Its panel has a larger size of its own, where things explain themselves. Pulled up, it goes to that one.
    var opensUp: Bool { get }
    var isPanelOpen: Bool { get set }
    /// Something is being dragged on the panel that the page shows: at its larger size it lets the page be seen.
    var isPanelQuiet: Bool { get }

    /// A tap, and a pointer moving (nil when it leaves), in the phone's own points whatever size it
    /// is drawn at. `phone.block(at:)` says which block is there; `phone.overlay` is over the page to
    /// draw on.
    func tapped(_ point: CGPoint, on phone: SitePhone, in workspace: SiteWorkspace)
    func hovered(_ point: CGPoint?, on phone: SitePhone, in workspace: SiteWorkspace)
}

extension SiteTool {
    /// Its name, for what takes no other kind of words.
    var word: String { id.capitalized }
    func began(_ workspace: SiteWorkspace) {}
    func ended(_ workspace: SiteWorkspace) {}
    func appeared(_ phone: SitePhone, in workspace: SiteWorkspace) {}
    func moved(_ phone: SitePhone, in workspace: SiteWorkspace) {}
    func closedPanel(_ workspace: SiteWorkspace) {}
    var opensUp: Bool { false }
    var isPanelOpen: Bool { get { false } set {} }
    var isPanelQuiet: Bool { false }
    func hovered(_ point: CGPoint?, on phone: SitePhone, in workspace: SiteWorkspace) {}
}

/// Editing what is on the pages. Its lines and drags on the phone are `SitePhoneMarks`'.
@MainActor
final class SiteBlocksTool: SiteTool {
    let id = "blocks"
    let symbol = "square.on.square"
    let title: LocalizedStringKey = "Blocks"
    let listTitle: LocalizedStringKey = "On This Page"

    func list(_ workspace: SiteWorkspace) -> AnyView {
        guard let page = workspace.active?.pageId else { return AnyView(Color.clear) }
        return AnyView(SiteOutlineList(workspace: workspace, pageId: page) { workspace.adds = SiteAddition(place: $0, index: $1) })
    }

    func panel(_ workspace: SiteWorkspace) -> AnyView { AnyView(SiteInspector(workspace: workspace)) }

    func ended(_ workspace: SiteWorkspace) { workspace.editor.selection = nil }
    func hasPicked(_ workspace: SiteWorkspace) -> Bool { workspace.editor.selection != nil }
    func closedPanel(_ workspace: SiteWorkspace) { workspace.editor.selection = nil }

    func tapped(_ point: CGPoint, on phone: SitePhone, in workspace: SiteWorkspace) {
        workspace.pick(at: point, on: phone)
        // Its settings are what a tap on something is for, whichever side the panel is on.
        workspace.showsOutline = false
        if workspace.editor.selection == nil, workspace.editor.document.isEmpty(phone.pageId) { workspace.adds = SiteAddition(place: nil, index: nil) }
    }
}
#endif
