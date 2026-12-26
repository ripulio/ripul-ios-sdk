import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

final class CmsComponentsTests: XCTestCase {
    typealias Object = [String: CmsJSON]
    private func json(_ raw: String) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: Data(raw.utf8))
    }

    func testSharedExpansions() throws {
        let wire = try RepositoryFixtures.sharedTable("cmsComponents.cases.json", from: #filePath)
        let table = try JSONDecoder().decode(Object.self, from: JSONSerialization.data(withJSONObject: wire))
        let library = CmsComponents(table["components"]?.arrayValue)
        let cases = try XCTUnwrap(table["expansions"]?.arrayValue)
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let c = try XCTUnwrap(item.objectValue)
            let name = try XCTUnwrap(c.string("name"))
            do {
                let expanded = try library.expand(c.object("props") ?? [:], instanceId: c.string("instanceId") ?? "")
                XCTAssertEqual(c.string("expectKind"), "ok", name)
                let blocks = try XCTUnwrap(expanded["items"]?.arrayValue).compactMap(\.objectValue)
                XCTAssertEqual(c["expectBlockTypes"], .array(blocks.compactMap { $0["type"] }), name)
                if let ids = c["expectIds"] { XCTAssertEqual(ids, .array(blocks.compactMap { $0["id"] }), name) }
                if let props = c["expectFirstProps"] { XCTAssertEqual(blocks.first?["props"], props, name) }
            } catch let error as CmsComponents.Failure {
                XCTAssertEqual(c.string("expectKind"), error.rawValue, name)
            }
        }
    }

    func testOrderDepthAndScopedSiblings() throws {
        let library = CmsComponents(try (1...5).map { n in
            try json(#"{"id":"c\#(n)","slug":"step\#(n)","body":{"items":[{"type":"text","id":"label"},{"type":"component","id":"next","props":{"componentId":"step\#(n+1)"}}]}}"#)
        })
        for name in ["first","other"] {
            let expanded = try library.expand(["componentId":.string(" c1 "), "componentSlug":.string("step3")], instanceId:name)
            let ids = expanded["items"]?.arrayValue?.compactMap { $0.objectValue?.string("id") }
            XCTAssertEqual(ids?.count,4)
            XCTAssertEqual(ids?.last,name+"__next__next__next__label")
        }
    }

    func testOrderBindingsPreserveSiblingsAndRejectUnsafePaths() throws {
        let raw = try json(#"{"props":{"label":{"weight":"bold"}},"propBindings":{"label.text":"number","unknown":"missing","__proto__.key":"number","label.constructor.name":"number"}}"#)
        let block = try XCTUnwrap(raw.objectValue)
        XCTAssertEqual(CmsComponents.bind(block, values:["number":.string("A43")]),
                       ["label":.object(["weight":.string("bold"), "text":.string("A43")])])
        XCTAssertNil(block.object("props")?.object("label")?["text"])
    }

    func testDefaultBandAndExplicitOptOut() throws {
        var page = try JSONDecoder().decode(CmsPage.self, from: Data(#"{"id":"p","slug":"orders","title":"Orders","bodyType":"blocks","blocks":{"layout":"list","items":[]}}"#.utf8))
        let theme = try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(#"{"defaultPageMasthead":" bar ","mastheads":{"bar":{"titlePlacement":"navigationBar"}}}"#.utf8))
        func placement(_ pushed: Bool) -> String? {
            guard case let .list(items, _)? = CmsMasthead.applied(page, theme:theme, pushed:pushed).blocks else { return nil }
            return items.first?.props.string("titlePlacement")
        }
        XCTAssertEqual(placement(true),"navigationBar")
        XCTAssertNil(placement(false))
        XCTAssertNil(CmsMasthead.effectivePageMasthead(page, theme:theme, isShell:true))
        page.hideShell = true
        XCTAssertNil(CmsMasthead.effectivePageMasthead(page, theme:theme))
        page.masthead = .object(["style":.string("bar"),"titlePlacement":.string("band")])
        XCTAssertEqual(placement(true),"band")
        page.masthead = .bool(false)
        page.hideShell = false
        XCTAssertEqual(CmsMasthead.applied(page, theme:theme),page)
    }

    func testTileAndSelectorSourcesSkipEmptyCells() throws {
        let raw = try json(##"{"titleColumn":"item","iconColumn":"glyph","image":[{"source":"covers","column":"key"}],"imageBackground":"#FFFFFF"}"##)
        let tiles = try XCTUnwrap(CmsCalendarDayDetails.Tiles(raw.objectValue))
        XCTAssertEqual(tiles.imageBackground,"#FFFFFF")
        XCTAssertEqual(CmsCalendarDecorations.imageCandidates(["key":.string("box")],tiles.image), [.source("covers", value: "box")])
        XCTAssertTrue(CmsCalendarDecorations.imageCandidates([:],tiles.image).isEmpty)
    }
}
