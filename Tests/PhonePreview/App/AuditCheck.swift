import SwiftUI
import UIKit
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// `-mode audit -site <file> -rows <file> -out <folder> [-part 0/4] [-pages home,job]`: what the settings say of everything on
/// every page of a site, in words, to read through or to count (`audit-<part>.json`). Each thing a tap can pick is picked
/// once, by a tap on what it says, and each block once as a whole. `-loops 40`: only how long they take, each so many times.
struct AuditCheckView: View {
    @State private var workspace: SiteWorkspace?
    private let memories = SiteSettingsMemories()

    var body: some View {
        Group {
            if let workspace { SiteWorkspaceView(workspace: workspace, name: "", close: {}) { _, _ in } } else { ProgressView() }
        }
        .modifier(HarnessSize())
        .task {
            guard let made = await askedWorkspace() else { return say("the site could not be read\nEND") }
            workspace = made
            for _ in 0..<100 where made.active?.places.anyView == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let phone = made.active else { return say("no phone\nEND") }
            let part = setting("part", "0/1").split(separator: "/").compactMap { Int($0) }, asked = Set(setting("pages").split(separator: ",").map(String.init))
            let pages = made.pages.enumerated().filter { $0.offset % part[1] == part[0] && (asked.isEmpty || asked.contains($0.element.slug)) }.map(\.element)
            var all: [CmsJSON] = []
            Self.took = []
            for page in pages { all += await look(at: page, of: made, on: phone) }
            let file = URL(fileURLWithPath: setting("out", NSTemporaryDirectory())).appendingPathComponent("audit-\(part[0]).json")
            try? SiteJSON.encode(.array(all)).write(to: file)
            func said(_ took: [Double]) -> String { took.isEmpty ? "nothing" : String(format: "%.1f ms, the slowest %.1f ms", took.sorted()[took.count / 2], took.max() ?? 0) }
            say("AUDIT \(all.count) things on \(pages.count) pages. A panel took \(said(Self.took)); again, as for each letter typed, \(said(Self.tookAgain))")
            say("END")
        }
    }

    /// How long each took to work out when it came up, and then again.
    @MainActor private static var took: [Double] = [], tookAgain: [Double] = []

    private func look(at page: SiteWorkspace.Page, of made: SiteWorkspace, on phone: SitePhone) async -> [CmsJSON] {
        made.show(page)
        for _ in 0..<40 where phone.places.page != page.id { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .seconds(1))
        var out: [CmsJSON] = [], known: Set<String> = []
        func read(_ how: String) {
            guard let ref = made.editor.selection, let block = made.editor.document.block(ref) else { return }
            let part = made.editor.selectedPart, name = "\(ref.blockId)|\(part.map { "\(SiteSettingsRows.name($0.path))|\($0.kind ?? "")|\($0.look ?? "")" } ?? "")"
            guard known.insert(name).inserted else { return }
            let memory = memories.of(ref, part), panel = SiteSettings(ref: ref, block: block, item: made.editor.item, workspace: made, memory: memory), start = CACurrentMediaTime()
            let rows = panel.rows(), head = panel.head
            Self.took.append((CACurrentMediaTime() - start) * 1000)
            // And as for every letter that is typed in it once it is up.
            let again = CACurrentMediaTime()
            _ = panel.rows()
            Self.tookAgain.append((CACurrentMediaTime() - again) * 1000)
            // Nothing but that, over and over, to look into with `sample`.
            if let loops = Int(setting("loops")) { for _ in 0..<loops { _ = panel.rows() }; return }
            // The same again with everything in it opened, as deep as it goes.
            var inside = panel.rows(isWhole: true)
            for _ in 0..<7 where inside.count < 500 {
                let shut = inside.filter { ["opener", "item"].contains($0.cells.string("kind") ?? "") && $0.cells.double("turn") == 0 }.compactMap { row in row.key.split(separator: "|").last.map { Self.path(String($0)) } }
                if shut.isEmpty { break }
                memory.open.formUnion(shut)
                inside = panel.rows(isWhole: true)
            }
            memory.open = []
            out.append(.object(["page": .string(page.slug), "block": .string(block.string("slug") ?? ref.blockId), "type": .string(block.string("type") ?? ""), "part": .string(part.map { SiteSettingsRows.name($0.path) } ?? ""),
                                "kind": .string(part?.kind ?? ""), "look": .string(part?.look ?? ""), "how": .string(how), "head": .object(head), "state": .object(panel.state), "rows": .array(rows.map { .object($0.cells) }), "inside": .array(inside.map { .object($0.cells) })]))
        }
        for word in phone.words() {
            made.editor.selection = nil
            made.pick(at: CGPoint(x: word.frame.midX, y: word.frame.midY), on: phone)
            read(SiteSight.plain(word.text))
        }
        made.editor.document.walk(page.id) { _, blocks in
            for id in blocks.compactMap({ $0.objectValue?.string("id") }) {
                made.editor.selection = SiteBlockRef(pageId: page.id, blockId: id)
                made.editor.selectedPart = nil
                made.look(on: phone)
                read("")
                // Its cards that aren't on the page now, and the ones for other kinds of row.
                guard let block = blocks.compactMap(\.objectValue).first(where: { $0.string("id") == id }), CmsBlockPlaces.itemised.contains(block.string("type") ?? "") else { continue }
                for (index, item) in (CmsJSON.object(block)[["props", "items"]]?.arrayValue ?? []).enumerated() {
                    let kinds = item[["rows", "cardsBy", "cards"]]?.objectValue?.keys.sorted().map(Optional.some) ?? [nil]
                    for kind in kinds {
                        made.editor.selectedPart = SitePart(path: ["props", "items", .index(index)], kind: kind)
                        made.look(on: phone)
                        read("not on the page")
                    }
                }
            }
            return true
        }
        return out
    }

    private static func path(_ name: String) -> [SiteKey] { name.split(separator: "/").map { step in Int(step).map(SiteKey.index) ?? .key(String(step)) } }
}
