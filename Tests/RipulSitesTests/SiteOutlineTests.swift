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
              {"id":"p","slug":"home","titleDisplay":"hidden","blocks":{"layout":"sidebar","variant":"left","slots":{
                "main":{"layout":"list","items":[
                  {"id":"a","slug":"title","type":"text","props":{"text":"# Welcome back\\nand more"}},
                  {"id":"s","slug":"panel","type":"section","name":"Your week","props":{},"children":{"layout":"list","items":[
                     {"id":"g","slug":"grid","type":"agGrid","hidden":true,"props":{"querySlug":"people"}},
                     {"id":"b","slug":"go","type":"actionButton","props":{"label":"@people.name"}}]}},
                  {"id":"e","slug":"empty","type":"section","props":{},"children":{"layout":"list","items":[]}},
                  {"id":"z","slug":"last","type":"divider","props":{}}]},
                "left":{"layout":"list","items":[]}}}},
              {"id":"q","slug":"one","titleDisplay":"hidden","blocks":{"layout":"template","templateId":"t","slots":{"content":{"layout":"list","items":[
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

    // MARK: What a tap on the page picks

    /// A page as people build them: a header, a block of cards, a layout, and another block of cards.
    private var profile: SiteDocument {
        get throws {
            try SiteDocument(data: Data("""
            {"shellPageId":"shell","pages":[
              {"id":"shell","slug":"app","title":"App","blocks":{"layout":"list","items":[{"id":"tabs","slug":"tabs","type":"tabBar","props":{"items":[{"label":"Home","page":"home"},{"label":"Records","page":"shifts"}]}}]}},
              {"id":"p","slug":"account","title":"Profile","masthead":{"style":"band"},"titleDisplay":"hidden","blocks":{"layout":"list","items":[
                {"id":"hub","slug":"hub","type":"cards","name":"Account: settings hub","props":{"items":[
                  {"card":{"id":"jobs","title":"Jobs","body":"Manage your jobs"}},
                  {"card":{"id":"settings","layout":{"kind":"row","children":[{"kind":"text","text":"Settings"},{"kind":"text","text":"Manage your account"}]}}},
                  {"rows":{"query":"documents","card":{"title":"{name}"}}},
                  {"card":{"id":"out","title":"Sign out"}}]}},
                {"id":"links","slug":"links","type":"layout","name":"Social links","props":{"root":{"kind":"row","children":[]}}},
                {"id":"terms","slug":"terms","type":"cards","name":"Account: privacy and terms","props":{"items":[{"card":{"title":"Legal"}}]}}]}},
              {"id":"bare","slug":"bare","title":"Bare","titleDisplay":"hidden","blocks":{"layout":"list","items":[{"id":"t","slug":"t","type":"text","props":{"text":"Hello"}}]}},
              {"id":"bar","slug":"bar","title":"In the bar","blocks":{"layout":"list","items":[]}}]}
            """.utf8))
        }
    }
    private func lines(_ site: SiteDocument, _ page: String) async -> [String] {
        site.outline(page, catalogue: await SiteBlockCatalogue.bundled()).map { String(repeating: " ", count: $0.depth) + $0.title }
    }

    /// Peter, 30 December 2026, of a page with a dozen cards whose outline had three lines: "this seems wrong".
    func testTheCardsOfABlockAreInTheOutline() async throws {
        let rows = try profile.outline("p", catalogue: await SiteBlockCatalogue.bundled())
        XCTAssertEqual(rows.map { String(repeating: " ", count: $0.depth) + $0.title },
                       ["Page header", "Account: settings hub", " Jobs", " Settings", " Card design", " Sign out", "Social links", "Account: privacy and terms", " Legal"])
        let hub = SiteBlockRef(pageId: "p", blockId: "hub")
        XCTAssertEqual(rows[0].picks, .init(block: SiteBlockRef(pageId: "p", blockId: CmsMasthead.pageBlockId), path: nil))
        XCTAssertEqual([rows[1], rows[3]].map(\.picks), [.init(block: hub, path: nil), .init(block: hub, path: ["props", "items", 1])])
        XCTAssertNil(rows[3].ref, "a card is not copied, hidden or deleted as a block is")
        func line(_ path: [SiteKey]?) -> String? { rows.line(of: hub, path.map { SitePart(path: $0) })?.title }
        XCTAssertEqual([line(nil), line(["props", "items", 3]), line(["props", "items", 1, "card", "layout", "children", 0]), line(["props", "empty", 2]), line(["props", "items", 8])],
                       ["Account: settings hub", "Sign out", "Settings", "Account: settings hub", "Account: settings hub"], "or what it is in")
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        let tabs = await lines(try profile, "shell")
        XCTAssertEqual(tabs, ["Tab Bar", " Home", " Records"], "the app's frame has no header, and its tabs are things too")
    }

    func testAPageHasItsHeaderWhereItShowsOne() async throws {
        let bare = await lines(try profile, "bare"), bar = await lines(try profile, "bar")
        XCTAssertEqual(bare, ["Hello"])
        XCTAssertEqual(bar, ["Page header", "Nothing here yet"], "its title is in iOS's own bar")
        // A site may give every page a band.
        var site = try profile
        site.set(["theme"], to: .object(["defaultPageMasthead": .bool(true)]))
        let banded = await lines(site, "bare")
        XCTAssertEqual(banded, ["Page header", "Hello"])
    }

    /// Rows: 0 header, 1 hub, 2 Jobs, 3 Settings, 4 design, 5 Sign out, 6 links, 7 terms, 8 Legal.
    func testABlockLandsAmongBlocksWhateverItIsLetGoOver() async throws {
        let catalogue = await SiteBlockCatalogue.bundled(), start = try profile, rows = start.outline("p", catalogue: catalogue)
        func dropping(_ row: Int, at gap: Int) -> [String]? {
            guard let ref = rows[row].ref, let to = SiteOutlineDrop.target(rows, moving: rows[row], to: gap) else { return nil }
            var after = start
            guard after.move(ref, to: to.place, at: to.index) else { return nil }
            return after.outline("p", catalogue: catalogue).compactMap(\.ref?.blockId)
        }
        for gap in 2...6 { XCTAssertEqual(dropping(7, at: gap), ["hub", "terms", "links"], "over the cards of a block is after it (\(gap))") }
        for gap in 0...1 { XCTAssertEqual(dropping(7, at: gap), ["terms", "hub", "links"], "over the page's header is first (\(gap))") }
        XCTAssertEqual(dropping(1, at: 9), ["links", "terms", "hub"], "with its cards")
        for gap in 1...6 { XCTAssertNil(dropping(1, at: gap), "over its own cards it stays (\(gap))") }
        XCTAssertNil(SiteOutlineDrop.target(rows, moving: rows[3], to: 7), "a card is no block")
    }

    func testACardGoesAmongTheCardsOfItsBlock() async throws {
        let rows = try profile.outline("p", catalogue: await SiteBlockCatalogue.bundled())
        func to(_ row: Int, _ gap: Int) -> Int? { SiteOutlineDrop.place(rows, moving: rows[row], to: gap) }
        XCTAssertEqual((0...9).map { to(3, $0) }, [nil, nil, 0, nil, nil, 2, 3, nil, nil, nil])
        XCTAssertEqual((0...9).map { to(5, $0) }, [nil, nil, 0, 1, 2, nil, nil, nil, nil, nil])
        XCTAssertNil(to(1, 9), "a block goes by its own rule")
    }

    @MainActor
    func testACardIsMovedAndWhatWasPickedStaysPicked() throws {
        let site = try profile, editor = SiteEditor(site: site, server: FakeServer(live: site), saveDelay: .seconds(600)), hub = SiteBlockRef(pageId: "p", blockId: "hub")
        func names() -> [String] { (0..<4).map { SiteItem(SitePart(path: ["props", "items", .index($0)]), in: editor.document.block(hub))?.title ?? "" } }
        editor.selection = hub
        editor.selectedPart = SitePart(path: ["props", "items", 1, "card", "layout"], kind: "plain")
        editor.moveItem(of: hub, from: 0, to: 3, called: "Jobs")
        XCTAssertEqual(names(), ["Settings", "Card design", "Sign out", "Jobs"])
        XCTAssertEqual(editor.selectedPart, SitePart(path: ["props", "items", 0, "card", "layout"], kind: "plain"))
        editor.moveItem(of: hub, from: 0, to: 2, called: "Settings")
        XCTAssertEqual(names(), ["Card design", "Sign out", "Settings", "Jobs"])
        XCTAssertEqual(editor.selectedPart?.path.prefix(3), ["props", "items", 2])
        editor.moveItem(of: hub, from: 1, to: 9, called: "Nowhere")
        XCTAssertEqual(names(), ["Card design", "Sign out", "Settings", "Jobs"])
        editor.undo(); editor.undo()
        XCTAssertEqual(names(), ["Jobs", "Settings", "Card design", "Sign out"])
    }

    /// A form can be one of a page's blocks. Its boxes are on the page like anything else there, and a tap picks them.
    func testAFormThatIsOnThePageIsInItsOutline() async throws {
        let site = try SiteDocument(data: Data("""
        {"mutations":[{"slug":"find","name":"Look a code up","action":{"enabled":true,"inputs":[{"name":"code","label":"Employer code"},{"name":"job","label":"Job","hidden":true},{"name":"note","label":"Note"}],
           "form":{"sections":[{"title":"The code","items":["code","note"]}]}}}],
         "pages":[{"id":"p","slug":"add","title":"Add","titleDisplay":"hidden","blocks":{"layout":"list","items":[
           {"id":"f","slug":"f","type":"recordForm","name":"The form","props":{"mutationSlug":"find"}},
           {"id":"t","slug":"t","type":"cards","name":"Not on wac","props":{"items":[{"card":{"title":"Tell them"}}]}},
           {"id":"none","slug":"none","type":"recordForm","name":"Of nothing","props":{}}]}}]}
        """.utf8)), catalogue = await SiteBlockCatalogue.bundled(), rows = site.outline("p", catalogue: catalogue)
        XCTAssertEqual(rows.map { String(repeating: " ", count: $0.depth) + $0.title }, ["The form", " Look a code up", "  The code", "   Employer code", "   Note", "Not on wac", " Tell them", "Of nothing"])
        let form = SiteBlockRef(form: "find", over: "p")
        func line(_ path: [SiteKey]?) -> String? { rows.line(of: form, path.map { SitePart(path: $0) })?.title }
        XCTAssertEqual([line(nil), line(["props", "inputs", 0]), line(["props", "inputs", 0, "options", "choices", 2]), line(["props", "sections", 0]), line(["props", "inputs", 1])],
                       ["Look a code up", "Employer code", "Employer code", "The code", "Look a code up"], "what isn't asked is in the form all the same")
        // Its parts go about on it, and the page's blocks round it.
        XCTAssertEqual(SiteOutlineDrop.spot(rows, moving: rows[4], to: 3), .init(list: ["props", "sections", 0, "items"], index: 0))
        for gap in [0, 6, 7, 8] { XCTAssertNil(SiteOutlineDrop.spot(rows, moving: rows[4], to: gap), "\(gap)") }
        for gap in 1...5 { XCTAssertEqual(SiteOutlineDrop.target(rows, moving: rows[7], to: gap)?.index, 1, "\(gap)") }
        XCTAssertNil(SiteOutlineDrop.place(rows, moving: rows[4], to: 3)); XCTAssertNil(SiteOutlineDrop.spot(rows, moving: rows[6], to: 6))
    }
}
