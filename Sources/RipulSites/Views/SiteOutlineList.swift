#if os(iOS)
import SwiftUI
import RipulAgent

/// What is on the page, inside what: to select, drag, hide, add to and delete.
struct SiteOutlineList: View {
    @ObservedObject var workspace: SiteWorkspace
    let pageId: String
    /// Asked for a block to go in a place.
    let add: (SitePlace?, Int?) -> Void
    /// Folded containers, by row.
    @State private var folded: Set<String> = []

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        let all = editor.document.outline(pageId, catalogue: workspace.catalogue)
        let rows = visible(all)
        ScrollViewReader { reader in
            List {
                ForEach(rows) { row in
                    line(row, hasMore: hasMore(row, in: all))
                        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                        .listRowSeparator(.hidden)
                        .listRowBackground(row.ref != nil && row.ref == editor.selection ? AnyView(RoundedRectangle(cornerRadius: 7).fill(Color.ripul(.accent).opacity(0.18)).padding(.horizontal, 6)) : AnyView(Color.clear))
                        .moveDisabled(row.ref == nil)
                        .id(row.id)
                }
                .onMove { from, gap in
                    guard let index = from.first, let ref = rows[index].ref, let to = SiteOutlineDrop.target(rows, moving: rows[index], to: gap) else { return }
                    editor.move(ref, to: to.place, at: to.index, called: rows[index].title)
                }
            }
            .ripulThemedList(.customChrome)
            .environment(\.defaultMinListRowHeight, SiteRow.height)
            .onChange(of: editor.selection) { _, selection in
                guard let selection else { return }
                // Something picked on a phone is shown here, opened out if it was folded away.
                let holders = Set(editor.document.ancestors(of: selection).map { "\($0.pageId)/\($0.blockId)" })
                folded.subtract(holders)
                withAnimation(.snappy) { reader.scrollTo("\(selection.pageId)/\(selection.blockId)") }
            }
        }
        .accessibilityIdentifier("Sites.outline")
    }

    private func hasMore(_ row: SiteOutlineRow, in rows: [SiteOutlineRow]) -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == row.id }), rows.indices.contains(index + 1) else { return false }
        return rows[index + 1].depth > row.depth
    }

    private func visible(_ rows: [SiteOutlineRow]) -> [SiteOutlineRow] {
        var out: [SiteOutlineRow] = [], under: Int?
        for row in rows {
            if let depth = under { if row.depth > depth { continue }; under = nil }
            out.append(row)
            if folded.contains(row.id) { under = row.depth }
        }
        return out
    }

    /// The arrow stands beside what selects, not on it: a row's own tap is taken before a button's.
    private func line(_ row: SiteOutlineRow, hasMore: Bool) -> some View {
        HStack(spacing: 0) {
            Button { withAnimation(.snappy) { if folded.remove(row.id) == nil { folded.insert(row.id) } } } label: {
                Image(systemName: "chevron.right")
                    .font(.ripul(SiteText.tiny))
                    .foregroundStyle(.ripul(.textTertiary))
                    .rotationEffect(.degrees(folded.contains(row.id) ? 0 : 90))
                    .frame(width: SiteRow.arrow, height: SiteRow.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(folded.contains(row.id) ? "Open \(row.title)" : "Fold \(row.title)")
            .opacity(hasMore ? 1 : 0)
            .disabled(!hasMore)
            words(row)
        }
        .padding(.leading, CGFloat(row.depth) * 13)
        .contextMenu { menu(row) }
    }

    private func words(_ row: SiteOutlineRow) -> some View {
        HStack(spacing: 6) {
            switch row.kind {
            case .block(_, let type):
                Image(systemName: SiteBlockLooks.symbol(type)).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).frame(width: 18)
                Text(verbatim: row.title).font(.ripul(SiteText.row)).foregroundStyle(row.isHidden ? .ripul(.textTertiary) : .ripul(.text)).lineLimit(1)
                Spacer(minLength: 0)
                if row.isHidden { Image(systemName: "eye.slash").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary)) }
            case .region:
                Text(verbatim: row.title).font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary)).lineLimit(1)
                Spacer(minLength: 0)
            case .empty:
                Text(verbatim: row.title).font(.ripul(SiteText.row)).foregroundStyle(.ripul(.textTertiary)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.accent))
            }
        }
        .frame(minHeight: SiteRow.height)
        .contentShape(Rectangle())
        .onTapGesture {
            if let ref = row.ref { editor.selection = ref } else if row.kind == .empty { add(row.inside, 0) }
        }
    }

    @ViewBuilder
    private func menu(_ row: SiteOutlineRow) -> some View {
        if let ref = row.ref {
            Button("Add Block After", systemImage: "plus") { add(row.place, row.index + 1) }
            if let inside = row.inside { Button("Add Block Inside", systemImage: "plus.rectangle") { add(inside, row.count) } }
            Button("Duplicate", systemImage: "plus.square.on.square") { editor.duplicate(ref, called: row.title) }
            Button(row.isHidden ? "Show" : "Hide", systemImage: row.isHidden ? "eye" : "eye.slash") {
                editor.set(ref, ["hidden"], to: row.isHidden ? nil : .bool(true), name: row.isHidden ? "Show \(row.title)" : "Hide \(row.title)")
            }
            if let holder = editor.document.ancestors(of: ref).last, let at = editor.document.place(of: holder) {
                Button("Move Out of \(workspace.title(of: holder))", systemImage: "arrow.up.left") { editor.move(ref, to: at.place, at: at.index + 1, called: row.title) }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { editor.remove(ref, called: row.title) }
        } else if let inside = row.inside {
            Button("Add Block", systemImage: "plus") { add(inside, row.count) }
        }
    }
}
#endif
