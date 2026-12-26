#if canImport(AppKit)
import AppKit
#endif
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// The Sites editor's block catalogue, outline and drags (Sites/Model).
final class SiteOutlineTests: XCTestCase {
    private var site: SiteDocument {
        get throws {
            try SiteDocument(data: Data("""
            {"pages":[
              {"id":"p","slug":"home","blocks":{"layout":"sidebar","variant":"left","slots":{
                "main":{"layout":"list","items":[
                  {"id":"a","slug":"title","type":"text","props":{"text":"# Welcome back\\nand more"}},
                  {"id":"s","slug":"panel","type":"section","name":"Your week","props":{},"children":{"layout":"list","items":[
                     {"id":"g","slug":"grid","type":"agGrid","hidden":true,"props":{"querySlug":"people"}},
                     {"id":"b","slug":"go","type":"actionButton","props":{"label":"@people.name"}}]}},
                  {"id":"e","slug":"empty","type":"section","props":{},"children":{"layout":"list","items":[]}},
                  {"id":"z","slug":"last","type":"divider","props":{}}]},
                "left":{"layout":"list","items":[]}}}},
              {"id":"q","slug":"one","blocks":{"layout":"template","templateId":"t","slots":{"content":{"layout":"list","items":[
                  {"id":"f","slug":"form","type":"fieldGrid","props":{"gridLayout":{"slots":{"one":{"layout":"list","items":[{"id":"d","slug":"d","type":"divider","props":{}}]}}}}}]}}}}
            ]}
            """.utf8))
        }
    }

    func testTheCatalogueIsTheWholeRegistry() async throws {
        let catalogue = await SiteBlockCatalogue.bundled()
        XCTAssertGreaterThan(catalogue.types.count, 100)
        XCTAssertEqual(catalogue.types.filter { !SiteBlockLooks.types.contains($0.type) }.map(\.type), [], "give a new block a symbol and a shelf in SiteBlockLooks")
        XCTAssertEqual(SiteBlockLooks.types.filter { catalogue[$0] == nil }.sorted(), [], "gone from the registry")
        #if canImport(AppKit)
        let symbols = Set(catalogue.types.flatMap { type in type.groups.map { SiteBlockLooks.symbol(ofGroup: "\($0.label) \($0.id)") } + [SiteBlockLooks.symbol(type.type)] })
        XCTAssertEqual(symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }.sorted(), [], "no such symbol")
        #endif
        XCTAssertTrue(try XCTUnwrap(catalogue["section"]).isContainer)
        XCTAssertTrue(try XCTUnwrap(catalogue["parameterSetter"]).isHeadless)
        XCTAssertNotNil(catalogue["offerGrid"]?.replacedBy)

        // Every kind of setting the web has is understood: none falls through to a plain value by mistake.
        let kinds = Set(catalogue.types.flatMap(\.fields).map { "\($0.kind)".prefix { $0 != "(" } })
        XCTAssertTrue(kinds.isSuperset(of: ["text", "number", "toggle", "choice", "colour", "size", "query", "mutation", "column", "list", "value", "typography"]), "\(kinds)")
        let button = try XCTUnwrap(catalogue["actionButton"]?.fields.first { $0.key == "targetPageSlug" })
        XCTAssertEqual(button.kind, .text(multiline: false, code: false, names: "pageSlug"), "a page is picked, not typed")
    }

    func testSettingsShowOnlyWhereTheyMeanSomething() async throws {
        let json = try SiteJSON.decode(Data("""
        {"type":"x","label":"X","defaultProps":{"kind":"bar"},"groups":[{"id":"look","label":"Look"},{"id":"none","label":"None"}],"fields":[
          {"key":"stacked","kind":"boolean","label":"Stacked","visibleWhen":{"key":"kind","equals":"bar"}},
          {"key":"hole","kind":"number","label":"Hole","group":"look","visibleWhen":{"all":[{"key":"kind","in":["pie","donut"]},{"key":"flat","notEquals":true}]}},
          {"key":"kind","kind":"select","label":"Kind","group":"look","options":[["bar","Bar"],["pie","Pie"]]}]}
        """.utf8))
        let type = try XCTUnwrap(SiteBlockCatalogue.BlockType(json: json))
        func keys(_ props: [String: CmsJSON]) -> [[String]] { type.sections(for: props).map { $0.fields.map(\.key) } }
        XCTAssertEqual(keys([:]), [["stacked"], ["kind"]], "a default counts as set")
        XCTAssertEqual(keys(["kind": .string("pie")]), [["hole", "kind"]])
        XCTAssertEqual(keys(["kind": .string("pie"), "flat": .bool(true)]), [["kind"]])
    }

    func testANewBlockStartsAsTheWebsDoes() async throws {
        let catalogue = await SiteBlockCatalogue.bundled()
        let grid = try XCTUnwrap(catalogue["agGrid"]).make(taken: ["aggrid"])
        XCTAssertEqual(grid.string("slug"), "aggrid_2")
        XCTAssertEqual(grid.object("props"), catalogue["agGrid"]?.defaults)
        XCTAssertNil(grid["children"])
        let section = try XCTUnwrap(catalogue["section"]).make(taken: [])
        XCTAssertEqual(section.object("children")?["items"]?.arrayValue?.count, 0)
    }

    func testTheOutlineReadsAsThePageDoes() async throws {
        let catalogue = await SiteBlockCatalogue.bundled()
        let rows = try site.outline("p", catalogue: catalogue)
        XCTAssertEqual(rows.map { String(repeating: " ", count: $0.depth) + $0.title },
                       ["Left", " Nothing here yet", "Main", " Welcome back", " Your week", "  Query — AG Grid", "  Action Button", " Section", "  Nothing here yet", " Divider"])
        XCTAssertEqual(rows[3].detail, "Text")
        XCTAssertNil(rows[5].detail)
        XCTAssertTrue(rows[5].isHidden)
        XCTAssertEqual(rows[2].count, 4)
        XCTAssertEqual(rows[8].inside, SitePlace(pageId: "p", blockId: "e"))

        // One region alone is not worth a line; a form's cells are.
        XCTAssertEqual(try site.outline("q", catalogue: catalogue).map { String(repeating: " ", count: $0.depth) + $0.title }, ["Layout Grid", " Cell 1", "  Divider"])
    }

    func testAGridsCellsReadAlongEachRow() throws {
        let block = try XCTUnwrap(SiteJSON.decode(Data("""
        {"props":{"gridLayout":{"slots":{"a":{},"b":{},"c":{},"d":{}},"placements":{"__slot:a":{"row":2,"col":1},"__slot:b":{"row":1,"col":2},"__slot:c":{"row":1,"col":1}}}}}
        """.utf8)).objectValue)
        XCTAssertEqual(SiteDocument.cellNames(block), ["c", "b", "a", "d"], "one with no place comes last")
    }

    /// Each gap a row can be dropped in, and what the page looks like after.
    func testADragLandsWhereItLooksLikeItWill() async throws {
        let catalogue = await SiteBlockCatalogue.bundled()
        let start = try site
        let rows = start.outline("p", catalogue: catalogue)
        func dropping(_ id: String, at gap: Int) -> String? {
            let row = rows.first { $0.ref?.blockId == id }!
            guard let to = SiteOutlineDrop.target(rows, moving: row, to: gap) else { return nil }
            var after = start
            guard after.move(row.ref!, to: to.place, at: to.index) else { return nil }
            return after.outline("p", catalogue: catalogue).map { ($0.kind == .empty ? "-" : $0.ref?.blockId ?? $0.title) + String(repeating: "'", count: $0.depth) }.joined(separator: " ")
        }
        // Rows: 0 Left, 1 empty, 2 Main, 3 a, 4 s, 5 g, 6 b, 7 e, 8 empty, 9 z
        XCTAssertEqual(dropping("z", at: 3), "Left -' Main z' a' s' g'' b'' e' -''", "above the first")
        XCTAssertEqual(dropping("a", at: 10), "Left -' Main s' g'' b'' e' -'' z' a'", "below the last")
        XCTAssertEqual(dropping("a", at: 5), "Left -' Main s' a'' g'' b'' e' -'' z'", "first inside a container")
        XCTAssertEqual(dropping("a", at: 7), "Left -' Main s' g'' b'' a'' e' -'' z'", "last inside a container")
        XCTAssertEqual(dropping("a", at: 8), "Left -' Main s' g'' b'' e' a'' z'", "onto an empty container")
        XCTAssertEqual(dropping("a", at: 9), "Left -' Main s' g'' b'' e' a'' z'", "either side of its empty space")
        XCTAssertEqual(dropping("a", at: 1), "Left a' Main s' g'' b'' e' -'' z'", "into an empty region")
        XCTAssertEqual(dropping("b", at: 10), "Left -' Main a' s' g'' e' -'' z' b'", "out of a container")
        XCTAssertNil(dropping("s", at: 6), "never inside itself")
        XCTAssertNil(dropping("a", at: 3))
        XCTAssertNil(dropping("a", at: 4))
    }
}
