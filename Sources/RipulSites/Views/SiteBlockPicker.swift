#if os(iOS)
import SwiftUI
import RipulAgent

/// Every kind of block, by what it is for: Ripul's `site_add_block` page.
struct SiteBlockPicker: View {
    let catalogue: SiteBlockCatalogue
    let choose: (SiteBlockCatalogue.BlockType) -> Void
    @State private var words = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SitesPage(slug: "site_add_block", rows: rows, isSheet: true) { name, said in
                switch name {
                case "blocks.find": words = said.string("q") ?? ""
                case "blocks.add": if let type = catalogue.types.first(where: { $0.type == said.string("type") }) { dismiss(); choose(type) }
                default: break
                }
            }
            .background(Color.ripul(.surfaceSunken))
            .navigationTitle("Add a block")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .accessibilityIdentifier("Sites.addBlock")
    }

    private var rows: [String: SitesListRows.Rows] {
        let all = SiteBlockSearch.find(words, in: catalogue.types)
        // What a phone draws first; what only a website does after.
        let found = all.filter { !Self.isWebsiteOnly($0) } + all.filter(Self.isWebsiteOnly)
        let shelves = words.isEmpty ? SiteBlockShelf.allCases.map { shelf in (shelf.title, found.filter { SiteBlockLooks.shelf($0.type) == shelf }) } : [("", found)]
        return [
            "host:site_blocks": shelves.flatMap { shelf, types in
                types.map { type in
                    ["key": .string(type.type), "shelf": .string(shelf), "title": .string(type.label), "summary": .string(type.summary ?? ""), "sf": .string(SiteBlockLooks.symbol(type.type)), "material": .string("widgets"),
                     // Said before it is chosen: on a phone it would only be a note asking for a newer app.
                     "isWebsiteOnly": .string(Self.isWebsiteOnly(type) ? "true" : "false")]
                }
            },
            "host:site_blocks_state": [["isEmpty": .string(found.isEmpty ? "true" : "false")]],
        ]
    }

    private static func isWebsiteOnly(_ type: SiteBlockCatalogue.BlockType) -> Bool {
        !CmsBlockRegistry.supports(type.type) && !type.isHeadless
    }
}
#endif
