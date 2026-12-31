#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// Every text box of the site on one sheet, by how they look: Ripul's `site_boxes` page round pictures of them.
///
/// Peter, 31 December 2026: "Pulling them together in a list would be useful. So I have to go through them one at a time, outside of
/// the constructs of the site, so I don't have to drill into every page to get to it … and see how they render."
struct SiteBoxesView: View {
    let workspace: SiteWorkspace
    /// Another way round, in place of `dismiss`: what holds this puts it away.
    let close: () -> Void
    @State private var shown: [Shown] = []

    /// What was gone into: all the boxes of one look, or the looks of one name.
    private enum Shown: Hashable { case look(String), name(Int) }

    var body: some View {
        let finder = workspace.boxes, rows = SiteBoxRows(finder: finder)
        NavigationStack(path: $shown) {
            SitesPage(slug: "site_boxes", rows: ["host:site_boxes": [rows.state], "host:site_boxes_looks": rows.looks],
                      slots: ["boxes.picture": { [finder] said in AnyView(SiteBoxPicture(finder: finder, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
                switch name {
                case "boxes.way": finder.isFilled = said.string("to") != "empty"
                case "boxes.names": shown.append(.name(0))
                case "boxes.look": shown.append(.look(said.string("id") ?? ""))
                default: break
                }
            }
            .modifier(Bar(title: "Text Boxes", close: close))
            .navigationDestination(for: Shown.self) { alike($0, rows) }
        }
        // Again when the other way is asked for. What was drawn is kept.
        .task(id: finder.isFilled) { await finder.read(workspace) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.boxes")
    }

    @ViewBuilder
    private func alike(_ what: Shown, _ rows: SiteBoxRows) -> some View {
        let sheet = workspace.boxes.sheet, finder = workspace.boxes
        let (title, groups, turn): (String, [SiteBoxSheet.Group], (at: Int, of: Int)?) = switch what {
        case .look(let id): (sheet.groups.first { $0.id == id }?.title ?? "", sheet.groups.filter { $0.id == id }, nil)
        case .name(let at): sheet.names.indices.contains(at) ? (sheet.names[at].title, sheet.names[at].groups, (at, sheet.names.count)) : ("", [], nil)
        }
        let count = groups.reduce(0) { $0 + $1.boxes.count }
        SitesPage(slug: "site_boxes_alike", rows: [
            "host:site_boxes_alike": [["says": .string(turn == nil ? "\(count) \(count == 1 ? "box" : "boxes")" : "\(groups.count) looks on \(count) forms"), "hasTurn": SiteSettingsRows.yes(turn != nil),
                                       "at": .string(turn.map { "\($0.at + 1) of \($0.of) names" } ?? ""), "backInk": .string(turn.map { $0.at > 0 } == true ? "primary" : "mutedText"), "nextInk": .string(turn.map { $0.at + 1 < $0.of } == true ? "primary" : "mutedText")]],
            "host:site_boxes_alike_boxes": rows.boxes(groups, named: turn != nil),
        ], slots: ["boxes.picture": { [finder] said in AnyView(SiteBoxPicture(finder: finder, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
            switch name {
            case "boxes.turn":
                guard let turn else { return }
                let next = turn.at + (said.string("by") == "back" ? -1 : 1)
                // In place of this one: Back goes to the sheet, however many were looked at.
                if (0..<turn.of).contains(next) { shown = [.name(next)] }
            case "boxes.open":
                guard let box = sheet.groups.lazy.flatMap(\.boxes).first(where: { $0.id == said.string("id") }) else { return }
                close()
                workspace.bringUp(box.form, picking: box.path)
            default: break
            }
        }
        .modifier(Bar(title: title, close: close))
    }

    private struct Bar: ViewModifier {
        let title: String
        let close: () -> Void

        func body(content: Content) -> some View {
            content
                .background(Color.ripul(.surfaceSunken))
                .navigationTitle(Text(verbatim: title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
        }
    }
}

/// One box as its form has it, no larger than it is there.
private struct SiteBoxPicture: View {
    let finder: SiteBoxFinder
    let id: String

    var body: some View {
        let _ = finder.turn
        ZStack(alignment: .leading) {
            Color.clear
            if let found = finder.picture(id) {
                Image(uiImage: found.picture.image).resizable().aspectRatio(found.picture.size.width / max(1, found.picture.size.height), contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 11, style: .continuous))
                    .frame(maxWidth: found.picture.size.width)
                    // One being drawn the other way has its room, and isn't taken for it.
                    .opacity(found.isIt ? 1 : 0.35)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
    }
}
#endif
