#if os(iOS)
import SwiftUI
import RipulAgent

/// What is picked, over its settings: its name, what it is, and what it is in. It stays while they scroll.
struct SiteSettingsHead: View {
    let ref: SiteBlockRef
    let block: [String: CmsJSON]
    let type: SiteBlockCatalogue.BlockType?
    /// The one of the block's things that is picked, when it isn't the block.
    let item: SiteItem?
    @ObservedObject var workspace: SiteWorkspace

    private var editor: SiteEditor { workspace.editor }
    private var isPageTitle: Bool { ref.blockId == CmsMasthead.pageBlockId }

    var body: some View {
        HStack(spacing: 12) {
            SiteSymbolTile(symbol: SiteBlockLooks.symbol(type?.type ?? ""), isLarge: true)
            VStack(alignment: .leading, spacing: 1) {
                name.font(.ripul(.headline)).foregroundStyle(.ripul(.text)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(verbatim: kind).foregroundStyle(.ripul(.textSecondary)).layoutPriority(1)
                    if !holders.isEmpty { SiteHolderLink(holders: holders) }
                }
                .font(.ripul(SiteText.small))
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12 + SitePanelRoom.close)
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var name: some View {
        if let item {
            Text(verbatim: workspace.title(of: item, in: ref))
        } else if isPageTitle {
            Text(verbatim: workspace.title(of: ref))
        } else {
            let title = workspace.title(of: ref)
            TextField(title, text: Binding(get: { block.string("name") ?? "" }, set: { editor.set(ref, ["name"], to: $0.isEmpty ? nil : .string($0), name: "Rename") }),
                      prompt: Text(verbatim: title).foregroundStyle(Color.ripul(.text)))
                .textFieldStyle(.plain)
                .accessibilityLabel("Name")
                .accessibilityIdentifier("Sites.name")
        }
    }

    /// "Card in", "Cards in", "Cards". A block with no name of its own goes by its kind already.
    private var kind: String {
        if isPageTitle { return "The page’s own title" }
        var own = item.map { $0.cardPath == nil ? type?.itemName(at: $0.path) ?? "Item" : "Card" } ?? type?.label ?? block.string("type") ?? ""
        if item == nil, own == workspace.title(of: ref) { own = "Block" }
        return holders.isEmpty ? own : own + " in"
    }

    private var holders: [SiteHolderLink.Holder] {
        let editor = workspace.editor, blocks = editor.document.ancestors(of: ref) + (item == nil ? [] : [ref])
        let parts = item?.part.holders(in: block).compactMap { SiteItem($0, in: block) } ?? []
        return blocks.map { holder in
            SiteHolderLink.Holder(title: workspace.title(of: holder)) { (editor.selection, editor.selectedPart) = (holder, nil) }
        } + parts.map { part in
            SiteHolderLink.Holder(title: workspace.title(of: part, in: ref)) { editor.selectedPart = part.part }
        }
    }
}

/// What holds the selected thing, so a tap that went too deep is a tap from being put right. Held down, it
/// lists everything that does.
struct SiteHolderLink: View {
    struct Holder { let title: String, pick: () -> Void }
    /// Outermost first.
    let holders: [Holder]

    var body: some View {
        if let last = holders.last {
            Button(action: last.pick) {
                HStack(spacing: 3) {
                    Text(verbatim: last.title).fontWeight(.medium)
                    Image(systemName: "chevron.up").imageScale(.small).accessibilityHidden(true)
                }
                // A finger's height, for words of one line: most of it under them, for over them is the name.
                .padding(.top, 4).padding(.bottom, 16)
                .contentShape(Rectangle())
                .padding(.top, -4).padding(.bottom, -16)
            }
            .buttonStyle(SitePressed())
            .foregroundStyle(.ripul(.accent))
            .accessibilityIdentifier("Sites.holder")
            .contextMenu {
                if holders.count > 1 { ForEach(Array(holders.enumerated()), id: \.offset) { _, holder in Button(holder.title, action: holder.pick) } }
            }
        }
    }
}

/// What can be done with what is picked, a press each.
struct SiteActions: View {
    struct Action: Identifiable {
        let name: LocalizedStringKey
        /// Under its symbol, where there is room for a word.
        let word: LocalizedStringKey
        let symbol: String
        var isOff = false
        var isGrave = false
        let act: () -> Void
        var id: String { symbol }
    }

    let actions: [Action]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(actions) { action in
                Button(action: action.act) { face(action) }
                    .buttonStyle(SitePressed())
                    .disabled(action.isOff)
                    .accessibilityLabel(Text(action.name))
                    .help(Text(action.name))
            }
        }
    }

    private func face(_ action: Action) -> some View {
        VStack(spacing: 3) {
            Image(systemName: action.symbol).font(.ripul(SiteText.row, weight: .medium)).frame(height: 22)
            #if !targetEnvironment(macCatalyst)
            Text(action.word).font(.ripul(.caption2, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            #endif
        }
        .foregroundStyle(action.isOff ? .ripul(.textSecondary) : action.isGrave ? .ripul(.danger) : .ripul(.accent))
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .background(SiteShade.card, in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }

    #if targetEnvironment(macCatalyst)
    private static let height: CGFloat = 30
    #else
    private static let height: CGFloat = 52
    #endif
}
#endif
