#if os(iOS)
import SwiftUI
import RipulCmsCore

/// What is on the screen, inside what: the page, or the form that is open over it. Ripul's `site_outline` page. A tap picks a line's
/// thing, on the phone too, and a drag moves it. A page's blocks are hidden, added to and deleted here as well.
struct SiteOutlineList: View {
    @ObservedObject var workspace: SiteWorkspace
    let pageId: String
    /// Asked for a block to go in a place.
    let add: (SitePlace?, Int?) -> Void
    /// How many times the page has settled while this is up. Its cards go by what they say there, which is known once their rows
    /// have come.
    @State private var settled = 0

    @Environment(\.siteTurnsOver) private var isInPanel

    private var editor: SiteEditor { workspace.editor }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let _ = settled, form = workspace.openForm.flatMap { editor.document.block($0) == nil ? nil : $0 }
        let all = form.map { SiteDocument.outline(ofForm: $0, workspace.parts(of: $0)) } ?? editor.document.outline(pageId, catalogue: workspace.catalogue) { workspace.parts(of: $0) }
        let rows = visible(all), picked = editor.selection.flatMap { all.line(of: $0, editor.selectedPart) }?.id
        SitesPage(slug: "site_outline", rows: ["host:site_outline": cells(rows, of: all, picked)], isSheet: !Self.isMac && !isInPanel, shows: picked) { name, said in
            guard name == "outline.do", let index = rows.firstIndex(where: { $0.id == said.string("id") }) else { return }
            act(said.string("what") ?? "", on: index, of: rows)
        }
        .siteList(form == nil ? "On This Page" : "On This Form", adding: form == nil ? .init(words: "Add Block", name: "Sites.addBlockButton") { add(nil, nil) } : nil)
        .onChange(of: picked, initial: true) {
            // Something picked on a phone is shown here, opened out if it was folded away.
            guard let picked, let at = all.firstIndex(where: { $0.id == picked }) else { return }
            var depth = all[at].depth
            for row in all[..<at].reversed() where row.depth < depth { depth = row.depth; workspace.folded.remove(row.id) }
        }
        .onReceive(workspace.pageDidChange.debounce(for: .milliseconds(400), scheduler: RunLoop.main)) { settled += 1 }
        .accessibilityIdentifier("Sites.outline")
    }

    private func visible(_ rows: [SiteOutlineRow]) -> [SiteOutlineRow] {
        var out: [SiteOutlineRow] = [], under: Int?
        for row in rows {
            if let depth = under { if row.depth > depth { continue }; under = nil }
            out.append(row)
            if workspace.folded.contains(row.id) { under = row.depth }
        }
        return out
    }

    /// What is dragged with it. A page's header stays where it is, and so do the whole of a form and what one thing of a list asks for.
    private static func payload(of row: SiteOutlineRow) -> String {
        switch row.kind {
        case .block: "block:\(row.id)"
        case .item: "item:\(row.id)"
        case .part(_, let part): part.kind == .form || part.path.contains("fields") ? "" : "part:\(row.id)"
        case .header, .region, .empty: ""
        }
    }

    private func cells(_ rows: [SiteOutlineRow], of all: [SiteOutlineRow], _ picked: String?) -> [[String: CmsJSON]] {
        func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
        var next: [String: SiteOutlineRow] = [:]
        for (index, row) in all.enumerated() where all.indices.contains(index + 1) { next[row.id] = all[index + 1] }
        /// The rows it is inside of, and itself: none of them can go in there.
        var over: [(depth: Int, payload: String)] = []
        /// The things of the block that is being listed, asked for once.
        var things: (of: SiteBlockRef, [Int: SiteWorkspace.Outlined])?
        // One of a block's things goes among the others there, and a part of a form on that form.
        let owned = rows.compactMap { row in row.owner.map { (owner: $0, payload: Self.payload(of: row)) } }.filter { !$0.payload.isEmpty }
        return rows.map { row in
            let isFolded = workspace.folded.contains(row.id), payload = Self.payload(of: row)
            over.removeAll { $0.depth >= row.depth }
            over.append((row.depth, payload))
            var (kind, symbol, title, isAway) = ("part", "", row.title, false), canMove = (up: false, down: false)
            switch row.kind {
            case .header: symbol = SiteBlockLooks.symbol("masthead")
            case .block(_, let type): (kind, symbol) = ("block", SiteBlockLooks.symbol(type))
            case .item(let ref, let index, let type):
                if things?.of != ref { things = (ref, workspace.outlined(ref)) }
                if let one = things?.1[index] { (title, isAway) = (one.title, one.isAway) }
                symbol = SiteBlockLooks.symbol(ofItemIn: type, isForEachRow: things?.1[index]?.isForEachRow == true)
                canMove.up = index > 0
                if case .item(ref, _, _)? = next[row.id]?.kind { canMove.down = true }
            case .part(let ref, let part):
                (kind, symbol, isAway) = (part.canBePicked ? "part" : "region", part.symbol, workspace.isAway(part, in: ref))
                canMove = (workspace.canMove(part, by: -1, in: ref), workspace.canMove(part, by: 1, in: ref))
            case .region: kind = "region"
            case .empty: kind = "empty"
            }
            let own = row.owner ?? row.ref, refused = over.map(\.payload).filter { !$0.isEmpty } + owned.filter { $0.owner != own }.map(\.payload)
            let holder = row.ref.flatMap { ref in editor.document.ancestors(of: ref).last.flatMap { editor.document.place(of: $0) == nil ? nil : workspace.title(of: $0) } } ?? ""
            return [
                "key": .string(row.id), "kind": .string(kind), "title": .string(title), "sf": .string(symbol), "material": .string("widgets"),
                "indent": row.depth == 0 ? .string("") : .number(Double(row.depth) * 13), "height": .number(Self.isMac ? 30 : 44), "arrow": .number(Self.isMac ? 20 : 30),
                "ink": .string(row.isHidden || isAway || kind == "empty" ? "mutedText" : "text"), "lit": .string(row.id == picked ? "primary" : ""),
                "hasMore": yes(next[row.id]?.depth ?? 0 > row.depth), "turn": .number(isFolded ? 0 : 90), "folds": .string(isFolded ? "Open \(title)" : "Fold \(title)"),
                "isHidden": yes(row.isHidden), "canHide": yes(kind == "block" && !row.isHidden), "takesBlocks": yes(kind != "empty" && row.inside != nil), "holder": .string(holder),
                "canUp": yes(canMove.up), "canDown": yes(canMove.down), "carried": .string(payload), "refuses": .array(refused.map(CmsJSON.string)),
            ]
        }
    }

    private func act(_ what: String, on index: Int, of rows: [SiteOutlineRow]) {
        let row = rows[index]
        switch what {
        case "fold": withAnimation(.snappy) { if workspace.folded.remove(row.id) == nil { workspace.folded.insert(row.id) } }
        case "pick": pick(row)
        case "up": move(row, by: -1)
        case "down": move(row, by: 1)
        case "add": add(row.inside, 0)
        case "addAfter": add(row.place, row.index + 1)
        case "addInside": if let inside = row.inside { add(inside, row.count) }
        case "duplicate": if let ref = row.ref { editor.duplicate(ref, called: row.title) }
        case "hide": if let ref = row.ref { editor.set(ref, ["hidden"], to: .bool(true), name: "Hide \(row.title)") }
        case "show": if let ref = row.ref { editor.set(ref, ["hidden"], to: nil, name: "Show \(row.title)") }
        case "moveOut":
            if let ref = row.ref, let holder = editor.document.ancestors(of: ref).last, let at = editor.document.place(of: holder) { editor.move(ref, to: at.place, at: at.index + 1, called: row.title) }
        case "delete": if let ref = row.ref { editor.remove(ref, called: row.title) }
        default:
            // Another of them, let go of over this one or under it.
            let said = what.split(separator: "|")
            guard said.count == 2, let moving = rows.first(where: { Self.payload(of: $0) == said[0] }) else { return }
            drop(moving, at: said[1] == "after" ? index + 1 : index, of: rows)
        }
    }

    private func drop(_ moving: SiteOutlineRow, at gap: Int, of rows: [SiteOutlineRow]) {
        switch moving.kind {
        case .block(let ref, _): if let to = SiteOutlineDrop.target(rows, moving: moving, to: gap) { editor.move(ref, to: to.place, at: to.index, called: moving.title) }
        case .item(let ref, let from, _): if let to = SiteOutlineDrop.place(rows, moving: moving, to: gap) { editor.moveItem(of: ref, from: from, to: to, called: moving.title) }
        case .part(let ref, let part): if let to = SiteOutlineDrop.spot(rows, moving: moving, to: gap) { workspace.move(part, to: to, in: ref) }
        case .header, .region, .empty: break
        }
    }

    /// As a tap on the page would. On an iPhone the outline is put away, whatever was picked before, or turned over for the settings.
    private func pick(_ row: SiteOutlineRow) {
        guard let picks = row.picks, let block = editor.document.block(picks.block) else { return }
        // Of a design for each kind of row, the one there is a card of now.
        let part = picks.path.map { path in if case .item = row.kind { workspace.part(at: path, in: block) } else { SitePart(path: path) } }
        (editor.selection, editor.selectedPart) = (picks.block, part)
        workspace.lists = nil
        workspace.showsOutline = false
    }

    private func move(_ row: SiteOutlineRow, by step: Int) {
        switch row.kind {
        case .item(let ref, let index, _): editor.moveItem(of: ref, from: index, to: index + step, called: row.title)
        case .part(let ref, let part): workspace.move(part, by: step, in: ref)
        case .header, .block, .region, .empty: break
        }
    }
}
#endif
