#if os(iOS)
import SwiftUI
import RipulCmsCore

/// What is on the screen, inside what: the page's blocks, or the parts of a form that is open over it. Ripul's `site_outline` page.
struct SiteOutlineList: View {
    @ObservedObject var workspace: SiteWorkspace
    let pageId: String
    let add: (SitePlace?, Int?) -> Void

    var body: some View {
        if let form = workspace.openForm, let block = workspace.editor.document.block(form) {
            SiteFormOutline(workspace: workspace, ref: form, block: block).id(form)
        } else {
            SitePageOutline(workspace: workspace, pageId: pageId, add: add)
        }
    }
}

/// The blocks of a page: to select, drag, hide, add to and delete.
private struct SitePageOutline: View {
    @ObservedObject var workspace: SiteWorkspace
    let pageId: String
    /// Asked for a block to go in a place.
    let add: (SitePlace?, Int?) -> Void
    /// Folded containers, by row.
    @State private var folded: Set<String> = []

    private var editor: SiteEditor { workspace.editor }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let all = editor.document.outline(pageId, catalogue: workspace.catalogue), rows = visible(all)
        SitesPage(slug: "site_outline", rows: ["host:site_outline": cells(rows, of: all)], isSheet: !Self.isMac, shows: editor.selection.map(Self.id)) { name, said in
            guard name == "outline.do", let index = rows.firstIndex(where: { $0.id == said.string("id") }) else { return }
            act(said.string("what") ?? "", on: index, of: rows)
        }
        .siteList("On This Page", adding: .init(words: "Add Block", name: "Sites.addBlockButton") { add(nil, nil) })
        .onChange(of: editor.selection, initial: true) { _, selection in
            // Something picked on a phone is shown here, opened out if it was folded away.
            if let selection { folded.subtract(editor.document.ancestors(of: selection).map(Self.id)) }
        }
        .accessibilityIdentifier("Sites.outline")
    }

    private static func id(_ ref: SiteBlockRef) -> String { "\(ref.pageId)/\(ref.blockId)" }

    private func visible(_ rows: [SiteOutlineRow]) -> [SiteOutlineRow] {
        var out: [SiteOutlineRow] = [], under: Int?
        for row in rows {
            if let depth = under { if row.depth > depth { continue }; under = nil }
            out.append(row)
            if folded.contains(row.id) { under = row.depth }
        }
        return out
    }

    private func cells(_ rows: [SiteOutlineRow], of all: [SiteOutlineRow]) -> [[String: CmsJSON]] {
        func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
        var next: [String: Int] = [:]
        for (index, row) in all.enumerated() where all.indices.contains(index + 1) { next[row.id] = all[index + 1].depth }
        /// The rows it is inside of, and itself: none of them can go in there.
        var over: [(depth: Int, payload: String)] = []
        return rows.map { row in
            let isFolded = folded.contains(row.id), payload = row.ref == nil ? "" : "block:\(row.id)"
            over.removeAll { $0.depth >= row.depth }
            over.append((row.depth, payload))
            let holder = row.ref.flatMap { ref in editor.document.ancestors(of: ref).last.flatMap { editor.document.place(of: $0) == nil ? nil : workspace.title(of: $0) } } ?? ""
            var (kind, symbol) = ("empty", "")
            switch row.kind {
            case .block(_, let type): (kind, symbol) = ("block", SiteBlockLooks.symbol(type))
            case .region: kind = "region"
            case .empty: break
            }
            return [
                "key": .string(row.id), "kind": .string(kind), "title": .string(row.title), "sf": .string(symbol), "material": .string("widgets"),
                "indent": row.depth == 0 ? .string("") : .number(Double(row.depth) * 13), "height": .number(Self.isMac ? 30 : 44), "arrow": .number(Self.isMac ? 20 : 30),
                "ink": .string(row.isHidden || kind == "empty" ? "mutedText" : "text"), "lit": .string(row.ref != nil && row.ref == editor.selection ? "primary" : ""),
                "hasMore": yes(next[row.id] ?? 0 > row.depth), "turn": .number(isFolded ? 0 : 90), "folds": .string(isFolded ? "Open \(row.title)" : "Fold \(row.title)"),
                "isHidden": yes(row.isHidden), "canHide": yes(kind == "block" && !row.isHidden), "takesBlocks": yes(kind != "empty" && row.inside != nil), "holder": .string(holder),
                "carried": .string(payload), "refuses": .array(over.filter { !$0.payload.isEmpty }.map { .string($0.payload) }),
            ]
        }
    }

    private func act(_ what: String, on index: Int, of rows: [SiteOutlineRow]) {
        let row = rows[index]
        switch what {
        case "fold": withAnimation(.snappy) { if folded.remove(row.id) == nil { folded.insert(row.id) } }
        case "pick": if let ref = row.ref { editor.selection = ref }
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
            guard said.count == 2, said[0].hasPrefix("block:"), let moving = rows.first(where: { "block:\($0.id)" == said[0] }), let ref = moving.ref,
                  let to = SiteOutlineDrop.target(rows, moving: moving, to: said[1] == "after" ? index + 1 : index) else { return }
            editor.move(ref, to: to.place, at: to.index, called: moving.title)
        }
    }
}

/// A form from the top down: its steps, its sections and their boxes. A tap picks one, on the phone too, and a drag moves it.
private struct SiteFormOutline: View {
    @ObservedObject var workspace: SiteWorkspace
    let ref: SiteBlockRef
    let block: [String: CmsJSON]
    @State private var folded: Set<String> = []

    private var editor: SiteEditor { workspace.editor }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let all = workspace.parts(of: ref, block), rows = visible(all), picked = picked(among: all)
        SitesPage(slug: "site_outline", rows: ["host:site_outline": cells(rows, of: all, picked)], isSheet: !Self.isMac, shows: picked?.id) { name, said in
            guard name == "outline.do", let index = rows.firstIndex(where: { $0.id == said.string("id") }) else { return }
            act(said.string("what") ?? "", on: index, of: rows)
        }
        .siteList("On This Form")
        .onChange(of: picked?.id, initial: true) {
            // Something picked on a phone is shown here, opened out if it was folded away.
            guard let picked, let at = all.firstIndex(where: { $0.id == picked.id }) else { return }
            var depth = picked.depth
            for one in all[..<at].reversed() where one.depth < depth { depth = one.depth; folded.remove(one.id) }
        }
        .accessibilityIdentifier("Sites.outline")
    }

    /// What is picked, or what that is in: a choice is in its box.
    private func picked(among all: [SiteFormPart]) -> SiteFormPart? {
        guard editor.selection == ref else { return nil }
        let path: [SiteKey] = editor.selectedPart.map { $0.marked?.path ?? $0.path } ?? ["props"]
        return all.first { $0.canBePicked && $0.path == path }
    }

    private func visible(_ parts: [SiteFormPart]) -> [SiteFormPart] {
        var out: [SiteFormPart] = [], under: Int?
        for part in parts {
            if let depth = under { if part.depth > depth { continue }; under = nil }
            out.append(part)
            if folded.contains(part.id) { under = part.depth }
        }
        return out
    }

    private func cells(_ rows: [SiteFormPart], of all: [SiteFormPart], _ picked: SiteFormPart?) -> [[String: CmsJSON]] {
        func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }
        var next: [String: Int] = [:]
        for (index, part) in all.enumerated() where all.indices.contains(index + 1) { next[part.id] = all[index + 1].depth }
        /// The rows it is inside of, and itself: none of them can go in there.
        var over: [(depth: Int, payload: String)] = []
        return rows.map { part in
            let isFolded = folded.contains(part.id), payload = part.kind == .form || part.path.contains("fields") ? "" : "part:\(part.id)"
            over.removeAll { $0.depth >= part.depth }
            over.append((part.depth, payload))
            return [
                "key": .string(part.id), "kind": .string(part.canBePicked ? "part" : "region"), "title": .string(part.title), "sf": .string(part.symbol), "material": .string("widgets"),
                "indent": part.depth == 0 ? .string("") : .number(Double(part.depth) * 13), "height": .number(Self.isMac ? 30 : 44), "arrow": .number(Self.isMac ? 20 : 30),
                "ink": .string(workspace.isAway(part, in: ref) ? "mutedText" : "text"), "lit": .string(part.id == picked?.id ? "primary" : ""),
                "hasMore": yes(next[part.id] ?? 0 > part.depth), "turn": .number(isFolded ? 0 : 90), "folds": .string(isFolded ? "Open \(part.title)" : "Fold \(part.title)"),
                "isHidden": yes(false), "canHide": yes(false), "takesBlocks": yes(false), "holder": .string(""),
                "canUp": yes(workspace.canMove(part, by: -1, in: ref)), "canDown": yes(workspace.canMove(part, by: 1, in: ref)),
                "carried": .string(payload), "refuses": .array(over.filter { !$0.payload.isEmpty }.map { .string($0.payload) }),
            ]
        }
    }

    private func act(_ what: String, on index: Int, of rows: [SiteFormPart]) {
        let part = rows[index]
        switch what {
        case "fold": withAnimation(.snappy) { if folded.remove(part.id) == nil { folded.insert(part.id) } }
        case "pick": (editor.selection, editor.selectedPart) = (ref, part.part)
        case "up": workspace.move(part, by: -1, in: ref)
        case "down": workspace.move(part, by: 1, in: ref)
        default:
            // Another of them, let go of over this one or under it.
            let said = what.split(separator: "|")
            guard said.count == 2, let moving = rows.first(where: { "part:\($0.id)" == said[0] }), let to = SiteForm.target(rows, moving: moving, to: said[1] == "after" ? index + 1 : index) else { return }
            workspace.move(moving, to: to, in: ref)
        }
    }
}
#endif
