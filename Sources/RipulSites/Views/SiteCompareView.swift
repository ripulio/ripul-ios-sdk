#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulCmsUI
import RipulUI

/// All of the site's buttons on one sheet by how they look, or its text boxes: Ripul's `site_compare` page round pictures of them.
///
/// Peter, 31 December 2026: "Pulling them together in a list would be useful. So I have to go through them one at a time, outside of
/// the constructs of the site, so I don't have to drill into every page to get to it … and see how they render."
struct SiteCompareView: View {
    let workspace: SiteWorkspace
    /// Another way round, in place of `dismiss`: what holds this puts it away.
    let close: () -> Void
    @State private var shown: [Shown] = []

    /// What was gone into: all the things of one look, or the looks of one name.
    private enum Shown: Hashable { case look(String), name(Int) }

    /// What is asked for: another of these is read once it is.
    private struct Asked: Hashable { let kind: SiteKind, isFilled: Bool }

    var body: some View {
        let finder = workspace.compare, rows = SiteCompareRows(finder: finder)
        NavigationStack(path: $shown) {
            SitesPage(slug: "site_compare", rows: ["host:site_compare": [rows.state], "host:site_compare_looks": rows.looks],
                      slots: ["compare.picture": { [finder] said in AnyView(SiteComparePicture(finder: finder, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
                switch name {
                case "compare.kind": if let kind = SiteKind(rawValue: said.string("to") ?? "") { finder.kind = kind }
                case "compare.way": finder.isFilled = said.string("to") != "empty"
                case "compare.names": shown.append(.name(0))
                case "compare.look": shown.append(.look(said.string("id") ?? ""))
                default: break
                }
            }
            .modifier(Bar(title: "Compare", close: close))
            .navigationDestination(for: Shown.self) { alike($0, rows) }
        }
        // Again when another kind or the other way is asked for. What was drawn is kept.
        .task(id: Asked(kind: finder.kind, isFilled: finder.isFilled)) { await finder.read(workspace) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.compare")
    }

    @ViewBuilder
    private func alike(_ what: Shown, _ rows: SiteCompareRows) -> some View {
        let finder = workspace.compare, sheet = finder.sheet
        let (title, groups, turn): (String, [SiteCompared.Group], (at: Int, of: Int)?) = switch what {
        case .look(let id): (sheet.groups.first { $0.id == id }?.title ?? "", sheet.groups.filter { $0.id == id }, nil)
        case .name(let at): sheet.names.indices.contains(at) ? (sheet.names[at].title, sheet.names[at].groups, (at, sheet.names.count)) : ("", [], nil)
        }
        let count = groups.reduce(0) { $0 + $1.things.count }
        SitesPage(slug: "site_compare_alike", rows: [
            "host:site_compare_alike": [["says": .string(turn == nil ? finder.kind.count(count) : "\(groups.count) looks in \(count) places"), "hasTurn": SiteSettingsRows.yes(turn != nil),
                                         "at": .string(turn.map { "\($0.at + 1) of \($0.of) names" } ?? ""), "backInk": .string(turn.map { $0.at > 0 } == true ? "primary" : "mutedText"), "nextInk": .string(turn.map { $0.at + 1 < $0.of } == true ? "primary" : "mutedText")]],
            "host:site_compare_alike_things": rows.things(groups, named: turn != nil),
        ], slots: ["compare.picture": { [finder] said in AnyView(SiteComparePicture(finder: finder, id: said.string("id") ?? "")) }], isSheet: true) { name, said in
            switch name {
            case "compare.turn":
                guard let turn else { return }
                let next = turn.at + (said.string("by") == "back" ? -1 : 1)
                // In place of this one: Back goes to the sheet, however many were looked at.
                if (0..<turn.of).contains(next) { shown = [.name(next)] }
            case "compare.open":
                guard let thing = sheet.groups.lazy.flatMap(\.things).first(where: { $0.id == said.string("id") }) else { return }
                close()
                workspace.bringUp(thing)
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

/// One thing as its page or form has it, no larger than it is there.
private struct SiteComparePicture: View {
    let finder: SiteCompareFinder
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
