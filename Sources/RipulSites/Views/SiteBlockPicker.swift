#if os(iOS)
import SwiftUI
import RipulAgent

/// Every kind of block, by what it is for.
struct SiteBlockPicker: View {
    let catalogue: SiteBlockCatalogue
    let choose: (SiteBlockCatalogue.BlockType) -> Void
    @State private var words = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let all = SiteBlockSearch.find(words, in: catalogue.types)
            // What a phone draws first; what only a website does after.
            let found = all.filter { !Self.isWebsiteOnly($0) } + all.filter(Self.isWebsiteOnly)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18, pinnedViews: []) {
                    if words.isEmpty {
                        ForEach(SiteBlockShelf.allCases) { shelf in
                            let types = found.filter { SiteBlockLooks.shelf($0.type) == shelf }
                            if !types.isEmpty { section(shelf.title, types) }
                        }
                    } else if found.isEmpty {
                        ContentUnavailableView(themed: "No block does that", systemImage: "magnifyingglass", description: Text("Try what it is for: a booking calendar, a sign-in form."))
                    } else {
                        section(nil, found)
                    }
                }
                .padding(16)
            }
            .background(Color.ripul(.canvas))
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "What do you need?")
            .navigationTitle("Add a block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .accessibilityIdentifier("Sites.addBlock")
    }

    private static func isWebsiteOnly(_ type: SiteBlockCatalogue.BlockType) -> Bool {
        !CmsBlockRegistry.supports(type.type) && !type.isHeadless
    }

    private func section(_ title: String?, _ types: [SiteBlockCatalogue.BlockType]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(verbatim: title).font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.textSecondary)) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 8, alignment: .top)], spacing: 8) {
                ForEach(types) { type in
                    Button { dismiss(); choose(type) } label: { card(type) }.buttonStyle(.plain)
                }
            }
        }
    }

    private func card(_ type: SiteBlockCatalogue.BlockType) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: SiteBlockLooks.symbol(type.type)).font(.ripul(.title3)).foregroundStyle(.ripul(.accent)).frame(width: 28, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: type.label).font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.text))
                if let summary = type.summary { Text(verbatim: summary).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary)).lineLimit(2) }
                // Said before it is chosen: on a phone it would only be a note asking for a newer app.
                if Self.isWebsiteOnly(type) {
                    Label("Website only", systemImage: "desktopcomputer").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
        .background(Color.ripul(.surface), in: .rect(cornerRadius: 10))
        .contentShape(Rectangle())
    }
}
#endif
