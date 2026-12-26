import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// Every change the Sites editor makes to a site (Sites/Model/SiteDocument.swift).
final class SiteDocumentTests: XCTestCase {
    /// A page with a template of two regions; a section holding two blocks; a form with a block in a cell of its grid.
    private let source = """
    {"id":"cms_1","name":"Demo","updatedAt":"2026-12-22T10:00:00Z","landingPageId":"page_home","scripts":[{"id":"s","code":"1"}],
     "pages":[
      {"id":"page_home","slug":"home","title":"Home","bodyType":"blocks","path":"/start","blocks":{"layout":"template","templateId":"two","slots":{
        "main":{"layout":"list","items":[
          {"id":"block_a","slug":"title","type":"text","props":{"text":"Hello"},"position":{"x":1}},
          {"id":"block_s","slug":"panel","type":"section","props":{},"children":{"layout":"list","items":[
             {"id":"block_g","slug":"grid","type":"agGrid","props":{"querySlug":"people","pageSize":10.5}},
             {"id":"block_v","slug":"views","type":"gridViewSwitcher","props":{"targetGridId":"grid","label":"@grid.count people, @grid.name","defaultView":"grid:all","text":"grid"}}
          ]}}]},
        "left":{"layout":"list","items":[]}}}},
      {"id":"page_form","slug":"form","title":"Form","bodyType":"blocks","requiresAuth":false,"blocks":{"layout":"list","items":[
          {"id":"block_f","slug":"details","type":"fieldGrid","props":{"gridLayout":{"slots":{"one":{"layout":"list","items":[
             {"id":"block_d","slug":"when","type":"calendar","props":{}}]}}}}}]}}
     ]}
    """
    private var site: SiteDocument { try! SiteDocument(data: Data(source.utf8)) }
    private let home = SitePlace(pageId: "page_home", path: ["main"])
    private func ref(_ id: String, _ page: String = "page_home") -> SiteBlockRef { SiteBlockRef(pageId: page, blockId: id) }
    private func ids(_ site: SiteDocument, _ place: SitePlace) -> [String] {
        var out: [String] = []
        site.walk(place.pageId) { here, blocks in
            if here == place { out = blocks.compactMap { $0.objectValue?.string("id") } }
            return true
        }
        return out
    }

    /// An empty box says so again as it takes the keyboard, and takes away what was never there.
    func testTakingAwayWhatWasNeverThereChangesNothing() {
        let block: CmsJSON = .object(["id": .string("b"), "words": .string("x"), "list": .array([.string("a")]), "frame": .object(["width": .string("2px")])])
        XCTAssertEqual(block.setting(["border", "width"], to: nil), block, "nothing is made on the way to it")
        XCTAssertEqual(block.setting(["frame", "height"], to: nil), block)
        XCTAssertEqual(block.setting(["words", "inside"], to: nil), block)
        XCTAssertEqual(block.setting(["list", .index(1)], to: nil), block)
        XCTAssertEqual(block.setting(["list", .index(1), "title"], to: nil), block)
        XCTAssertEqual(block.setting(["frame", "width"], to: nil)?.objectValue?["frame"], .object([:]), "and what was there is taken")
        XCTAssertEqual(block.setting(["list", .index(1), "title"], to: .string("new"))?.objectValue?["list"]?.arrayValue?.count, 2, "one past the last still adds to it")
    }

    func testAReadAndWriteChangesNothing() throws {
        let again = try SiteDocument(data: site.data())
        XCTAssertEqual(again, site)
        let text = String(decoding: try site.data(), as: UTF8.self)
        XCTAssertTrue(text.contains("\"pageSize\":10.5"), text)
        XCTAssertTrue(text.contains("\"x\":1"), "whole numbers stay whole")
        XCTAssertTrue(text.contains("\"requiresAuth\":false"), "a false stays a false")
        XCTAssertEqual(site.updatedAt, "2026-12-22T10:00:00Z")
    }

    func testFindsBlocksWhereverTheySit() {
        XCTAssertEqual(site.block(ref("block_v"))?.string("slug"), "views")
        XCTAssertEqual(site.place(of: ref("block_v"))?.place, SitePlace(pageId: "page_home", blockId: "block_s"))
        XCTAssertEqual(site.place(of: ref("block_v"))?.index, 1)
        XCTAssertEqual(site.place(of: ref("block_a"))?.place, home)
        XCTAssertEqual(site.place(of: ref("block_d", "page_form"))?.place, SitePlace(pageId: "page_form", blockId: "block_f", path: ["cell:one"]))
        XCTAssertEqual(site.ancestors(of: ref("block_v")), [ref("block_s")])
        XCTAssertNil(site.block(ref("block_v", "page_form")), "a block is looked for on its own page")
        XCTAssertEqual(site.count(in: SitePlace(pageId: "page_home", path: ["left"])), 0)
        XCTAssertNil(site.count(in: SitePlace(pageId: "page_home", path: ["right"])))
    }

    func testChangesOneSettingAndNothingElse() throws {
        var changed = site
        XCTAssertTrue(changed.set(ref("block_g"), ["props", "pageSize"], to: .number(20)))
        XCTAssertEqual(changed.block(ref("block_g"))?.object("props")?.double("pageSize"), 20)
        XCTAssertTrue(changed.set(ref("block_g"), ["props", "pageSize"], to: .number(10.5)))
        XCTAssertEqual(changed, site)
        XCTAssertFalse(changed.set(ref("nobody"), ["props", "a"], to: .null))

        // A value inside a value, made as it goes, and taken away again.
        changed.set(ref("block_a"), ["props", "style", "margin", "top"], to: .number(4))
        XCTAssertEqual(CmsJSON.object(changed.block(ref("block_a"))!)[["props", "style", "margin", "top"]], .number(4))
        changed.set(ref("block_a"), ["props", "style"], to: nil)
        XCTAssertEqual(changed, site)

        // A block in a form's grid.
        XCTAssertTrue(changed.set(ref("block_d", "page_form"), ["hidden"], to: .bool(true)))
        XCTAssertEqual(changed.block(ref("block_d", "page_form"))?.bool("hidden"), true)
    }

    func testListsOfValues() {
        var changed = site
        changed.set(ref("block_a"), ["props", "items", 0, "label"], to: .string("One"))
        changed.set(ref("block_a"), ["props", "items", 1, "label"], to: .string("Two"))
        changed.set(ref("block_a"), ["props", "items", 7, "label"], to: .string("Far"))
        let items = { CmsJSON.object(changed.block(self.ref("block_a"))!)[["props", "items"]]?.arrayValue }
        XCTAssertEqual(items()?.compactMap { $0.objectValue?.string("label") }, ["One", "Two"], "a gap is never made")
        changed.set(ref("block_a"), ["props", "items", 0], to: nil)
        XCTAssertEqual(items()?.compactMap { $0.objectValue?.string("label") }, ["Two"])
    }

    func testMovesWithinAListAsADragReportsIt() {
        var changed = site
        XCTAssertTrue(changed.move(ref("block_a"), to: home, at: 2))
        XCTAssertEqual(ids(changed, home), ["block_s", "block_a"])
        XCTAssertTrue(changed.move(ref("block_a"), to: home, at: 0))
        XCTAssertEqual(changed, site)
        XCTAssertFalse(changed.move(ref("block_a"), to: home, at: 0), "already there")
        XCTAssertFalse(changed.move(ref("block_a"), to: home, at: 1), "just after itself is where it is")
    }

    func testMovesBetweenPlacesButNeverIntoItself() {
        var changed = site
        let section = SitePlace(pageId: "page_home", blockId: "block_s")
        XCTAssertTrue(changed.move(ref("block_a"), to: section, at: 1))
        XCTAssertEqual(ids(changed, section), ["block_g", "block_a", "block_v"])
        XCTAssertEqual(ids(changed, home), ["block_s"])
        XCTAssertTrue(changed.move(ref("block_a"), to: SitePlace(pageId: "page_home", path: ["left"]), at: 0))
        XCTAssertEqual(ids(changed, SitePlace(pageId: "page_home", path: ["left"])), ["block_a"])

        let before = changed
        XCTAssertFalse(changed.move(ref("block_s"), to: section, at: 0))
        XCTAssertFalse(changed.move(ref("block_a"), to: SitePlace(pageId: "page_home", path: ["right"]), at: 0), "no such region")
        XCTAssertFalse(changed.move(ref("block_a"), to: SitePlace(pageId: "page_form"), at: 0), "a move stays on its page")
        XCTAssertEqual(changed, before, "a refused move changes nothing")
    }

    func testAContainerWithNoListYetTakesABlock() {
        var changed = site
        let inside = SitePlace(pageId: "page_home", blockId: "block_g")
        XCTAssertTrue(changed.insert(["id": .string("block_n"), "type": .string("text"), "props": .object([:])], in: inside, at: 9))
        XCTAssertEqual(ids(changed, inside), ["block_n"])
        XCTAssertNotNil(changed.remove(ref("block_n")))
        XCTAssertNil(changed.remove(ref("block_n")))
        XCTAssertFalse(changed.insert(["id": .string("block_n")], in: SitePlace(pageId: "page_home"), at: 0), "a page of regions has no list of its own")
    }

    func testACopyWorksOnItsOwn() throws {
        var changed = site
        let copy = try XCTUnwrap(changed.copy(ref("block_s")))
        XCTAssertEqual(ids(changed, home), ["block_a", "block_s", copy.blockId])
        let section = try XCTUnwrap(changed.block(copy))
        XCTAssertEqual(section.string("slug"), "panel_2")
        let inside = section.object("children")?["items"]?.arrayValue?.compactMap(\.objectValue) ?? []
        XCTAssertEqual(inside.map { $0.string("slug") }, ["grid_2", "views_2"])
        XCTAssertEqual(Set(inside.compactMap { $0.string("id") }).intersection(["block_g", "block_v"]), [])
        let views = try XCTUnwrap(inside.last?.object("props"))
        XCTAssertEqual(views.string("targetGridId"), "grid_2", "it follows the copy's own grid")
        XCTAssertEqual(views.string("label"), "@grid_2.count people, @grid_2.name")
        XCTAssertEqual(views.string("defaultView"), "grid_2:all")
        XCTAssertEqual(views.string("text"), "grid", "plain words are left alone")
        XCTAssertEqual(site.blockSlugs().intersection(["grid_2", "views_2", "panel_2"]), [])

        let title = try XCTUnwrap(changed.copy(ref("block_a")))
        XCTAssertNil(changed.block(title)?["position"])
    }

    func testPages() throws {
        var changed = site
        let new = changed.addPage(title: "Holiday & léave", after: "page_home")
        XCTAssertEqual(changed.pageIds, ["page_home", new, "page_form"])
        XCTAssertEqual(changed.page(new)?.string("slug"), "holiday-leave")
        XCTAssertEqual(changed.count(in: SitePlace(pageId: new)), 0)
        let second = changed.addPage(title: "Form")
        XCTAssertEqual(changed.page(second)?.string("slug"), "form-2")

        let copy = try XCTUnwrap(changed.copyPage("page_home"))
        let page = try XCTUnwrap(changed.page(copy))
        XCTAssertEqual(page.string("slug"), "home-2")
        XCTAssertEqual(page.string("title"), "Home copy")
        XCTAssertNil(page["path"], "an address belongs to one page")
        XCTAssertNil(changed.block(ref("block_v", copy)), "its blocks have ids of their own")
        var slugs: [String] = []
        changed.walk(copy) { _, blocks in slugs += blocks.compactMap { $0.objectValue?.string("slug") }; return true }
        XCTAssertEqual(slugs.sorted(), ["grid", "panel", "title", "views"], "and keep their names")

        XCTAssertTrue(changed.removePage("page_home"))
        XCTAssertNil(changed["landingPageId"], "no page is named that isn't there")
        XCTAssertFalse(changed.removePage("page_home"))
        XCTAssertNotNil(changed["scripts"], "what the editor doesn't know is kept")
    }
}

private extension SiteDocument { subscript(_ key: String) -> CmsJSON? { json[key] } }
