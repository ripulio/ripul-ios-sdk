import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// What the page of the sites is given to draw, and that the page asks for nothing else.
final class SitesListRowsTests: XCTestCase {
    private func site(_ id: String, _ name: String, _ more: [String: CmsJSON] = [:]) -> SiteSummary {
        SiteSummary(json: .object(["id": .string(id), "name": .string(name), "updatedAt": .string("2026-12-20T10:00:00.000Z")].merging(more) { $1 }))!
    }
    /// WAC with its website, in Customers; one at the top; one put away.
    private var shelf: SiteShelf {
        SiteShelf(SiteList(sites: [site("wac", "WAC Next", ["folderId": .string("c"), "isApp": .bool(true), "pageCount": .number(3), "draftCount": .number(2)]),
                                   site("web", "WAC Next · Web Portal", ["partOf": .string("wac")]), site("own", "Ripul", ["slug": .string("ripul"), "pageCount": .number(1), "colour": .string("#abc")]),
                                   site("old", "Old one", ["putAway": .bool(true)])],
                           folders: [SiteFolder(id: "c", name: "Customers"), SiteFolder(id: "d", name: "Deep", parentId: "c")]))
    }
    private func given(_ change: (inout SitesListRows) -> Void = { _ in }) -> [String: SitesListRows.Rows] {
        var given = SitesListRows(shelf: shelf, isRead: true)
        change(&given)
        return given.rows()
    }
    private func tiles(_ rows: [String: SitesListRows.Rows]) -> SitesListRows.Rows { rows["host:sites_rows"] ?? [] }
    private func state(_ rows: [String: SitesListRows.Rows]) -> [String: CmsJSON] { rows["host:sites_state"]?.first ?? [:] }
    private func words(_ row: [String: CmsJSON]?, _ key: String) -> [String] { row?[key]?.arrayValue?.compactMap(\.stringValue) ?? [] }

    func testTheTopHasFoldersThenSitesThenThosePutAway() {
        let top = given()
        XCTAssertEqual(tiles(top).map { $0.string("name") }, ["Customers", "Ripul", "Put Away"])
        XCTAssertEqual(tiles(top).map { $0.string("testId") }, ["Sites.folder.Customers", "Sites.card.ripul", "Sites.away"])
        XCTAssertEqual(tiles(top)[0].string("contents"), "1 folder, 1 site")
        XCTAssertEqual(tiles(top)[0]["faces"]?.arrayValue?.compactMap { $0.objectValue?.string("letter") }, ["W"])
        XCTAssertEqual(tiles(top)[1].string("pages"), "1 page")
        XCTAssertEqual(tiles(top)[1].string("colour"), "#aabbcc", "as a page takes one")
        XCTAssertEqual(tiles(top)[2].string("lifts"), "", "that one stays where it is")
        XCTAssertEqual(tiles(top)[2]["places"]?.arrayValue?.isEmpty, true)
        XCTAssertEqual(state(top).string("tiles"), "grid")
        XCTAssertEqual(top["host:sites_trail"]?.count, 0)
    }

    func testAFoldersPage() {
        let page = given { $0.folder = "c"; $0.view = "list" }
        XCTAssertEqual(tiles(page).map { $0.string("name") }, ["Deep", "WAC Next"])
        let wac = tiles(page)[1]
        XCTAssertEqual([wac.string("parts"), wac.string("part1"), wac.string("partId1"), wac.string("drafts"), wac.string("kindName")], ["With Web Portal", "Web Portal", "web", "2 drafts", "App"])
        XCTAssertEqual(wac["places"]?.arrayValue?.compactMap { $0.objectValue?.string("label") }, ["Out of “Customers”", "Customers", "Customers › Deep", "New Folder…"])
        XCTAssertEqual(state(page).string("tiles"), "list")
        XCTAssertEqual(page["host:sites_trail"]?.map { $0.string("name") }, ["Sites", "Customers"])
        XCTAssertEqual(page["host:sites_trail"]?.map { $0.string("isHere") }, ["false", "true"])
        XCTAssertEqual(tiles(given { $0.folder = "away" }).map { $0.string("name") }, ["Old one"])
    }

    func testWhatIsLetGoOfWhere() {
        let page = given { $0.folder = "c" }
        XCTAssertEqual(words(page["host:sites_trail"]?.first, "refuses"), ["ripul.site:own", "ripul.siteFolder:c"], "what is at the top already")
        XCTAssertEqual(words(tiles(page)[0], "refuses"), ["ripul.siteFolder:c", "ripul.siteFolder:d"], "a folder goes neither in itself nor in one inside it")
        XCTAssertTrue(words(tiles(given())[1], "refuses").contains("ripul.site:own"), "nothing goes on itself")
        XCTAssertEqual(words(tiles(given())[2], "refuses"), ["ripul.site:old", "ripul.siteFolder:c", "ripul.siteFolder:d"], "folders aren't put away")
        for spot: SiteShelf.Spot in [.site("own"), .folder("c"), .folder(nil)] { XCTAssertEqual(SiteShelf.Spot(text: spot.text), spot) }
        XCTAssertEqual(SiteShelf.Thing(text: "ripul.siteFolder:c"), .folder("c"))
        XCTAssertNil(SiteShelf.Thing(text: "words from somewhere else"))
        XCTAssertEqual(shelf.landing(of: .site("own"), on: .folder("away")), .away)
    }

    func testFoundByName() {
        let found = given { $0.words = "WAC web" }
        XCTAssertEqual(tiles(found).map { $0.string("name") }, ["WAC Next · Web Portal"], "each by itself, whatever it goes with")
        XCTAssertEqual(tiles(found)[0].string("place"), "Customers", "and where it is")
        XCTAssertEqual(tiles(given { $0.words = "deep" }).map { $0.string("place") }, ["Customers"])
        let nothing = state(given { $0.words = "zebra" })
        XCTAssertEqual([nothing.string("isEmpty"), nothing.string("emptyTitle"), nothing.string("tiles")], ["true", "Nothing by that name", ""])
    }

    func testBeforeAndWithout() {
        XCTAssertEqual(state(given { $0.isRead = false }).string("isWaiting"), "true")
        let broken = state(given { $0.isRead = false; $0.problem = "No connection" })
        XCTAssertEqual([broken.string("isBroken"), broken.string("isWaiting"), broken.string("problem")], ["true", "false", "No connection"])
        XCTAssertEqual(state(given { $0.folder = "d" }).string("emptyTitle"), "Nothing in this folder")
        XCTAssertEqual(state(SitesListRows(isRead: true).rows()).string("emptyTitle"), "No sites yet")
    }

    /// A column the page reads and nothing gives is drawn as nothing, and nobody is told.
    func testThePageAsksForNothingElse() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/RipulSites/Resources/sites-pages.json")
        let pages = try JSONDecoder().decode(CmsJSON.self, from: Data(contentsOf: file)).objectValue?["pages"]?.arrayValue ?? []
        let page = try XCTUnwrap(pages.compactMap(\.objectValue).first { $0.string("slug") == "sites" })
        let parts = SiteShelf(SiteList(sites: [site("app", "App")] + ["a", "b", "c"].map { site($0, $0, ["partOf": .string("app")]) }))
        let rows = [given(), given { $0.folder = "c" }, given { $0.shelf = parts }].flatMap(\.values).flatMap { $0 }
        var has = Set(rows.flatMap(\.keys)).union(["payload"])
        for row in rows {
            for value in row.values { value.arrayValue?.compactMap(\.objectValue).forEach { has.formUnion($0.keys) } }
        }
        var asked: Set<String> = []
        func look(_ json: CmsJSON, _ key: String) {
            if let text = json.stringValue {
                if key.hasSuffix("olumn") || key == "src" { asked.insert(text) }
                asked.formUnion(text.matches(of: try! Regex("\\{([A-Za-z0-9]+)\\}")).compactMap { $0.output[1].substring.map(String.init) })
                if key == "expr" { asked.insert(String(text.prefix { $0.isLetter || $0.isNumber })) }
            }
            json.arrayValue?.forEach { look($0, key) }
            json.objectValue?.forEach { look($1, $0) }
        }
        look(.object(page), "")
        // What the search box calls the words typed in it.
        XCTAssertEqual(asked.subtracting(has).subtracting(["q"]).sorted(), [])
        XCTAssertGreaterThan(asked.count, 30)
    }
}
