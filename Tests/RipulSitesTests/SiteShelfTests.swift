import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// The list of sites: one card for each that stands by itself, in its folder, and a folder of their own for those put away.
final class SiteShelfTests: XCTestCase {
    private func site(_ id: String, _ name: String? = nil, with main: String? = nil, showing base: String? = nil, away: Bool = false, in folder: String? = nil) -> SiteSummary {
        var json: [String: CmsJSON] = ["id": .string(id), "name": .string(name ?? id)]
        if let main { json["partOf"] = .string(main) }
        if let base { json["wrapperOf"] = .object(["baseCmsId": .string(base)]) }
        if away { json["putAway"] = .bool(true) }
        if let folder { json["folderId"] = .string(folder) }
        return SiteSummary(json: .object(json))!
    }
    private func told(_ rows: [SiteShelf.Row]) -> [String] { rows.map { ([$0.id] + $0.parts.map(\.id)).joined(separator: "+") } }

    func testWhatOnlyServesASiteGoesWithIt() {
        let shelf = SiteShelf(SiteList(sites: [site("data", with: "app"), site("app"), site("other"), site("web", showing: "app")]))
        XCTAssertEqual(told(shelf.out), ["app+data+web", "other"], "in the order they came, an older server's websites too")
        XCTAssertEqual(shelf.away, [])
    }

    func testNoneIsLost() {
        XCTAssertEqual(told(SiteShelf(SiteList(sites: [site("web", with: "gone")])).out), ["web"], "its own site isn't in the list")
        XCTAssertEqual(told(SiteShelf(SiteList(sites: [site("a", with: "a")])).out), ["a"])
        // A part of a part has a card, and so has each of two that name one another.
        XCTAssertEqual(told(SiteShelf(SiteList(sites: [site("app"), site("web", with: "app"), site("deep", with: "web")])).out), ["app+web", "deep"])
        XCTAssertEqual(Set(told(SiteShelf(SiteList(sites: [site("a", with: "b"), site("b", with: "a")])).out)), ["a", "b"])
    }

    func testThosePutAwayAreApartWithTheirParts() {
        let shelf = SiteShelf(SiteList(sites: [site("app"), site("old", away: true), site("oldWeb", with: "old"), site("new")]))
        XCTAssertEqual(told(shelf.out), ["app", "new"])
        XCTAssertEqual(told(shelf.away), ["old+oldWeb"])
        // Put away by itself, a part is with its own site all the same: there is no card of its own to hide.
        XCTAssertEqual(told(SiteShelf(SiteList(sites: [site("app"), site("web", with: "app", away: true)])).out), ["app+web"])
    }

    func testThosePutAwayHaveAFolderWhileThereIsOne() {
        let shelf = SiteShelf(SiteList(sites: [site("app"), site("old", away: true)]))
        XCTAssertEqual(shelf.folder("away")?.name, "Put Away")
        XCTAssertEqual(told(shelf.rows(in: "away")), ["old"])
        XCTAssertEqual(shelf.path(to: "away").map(\.id), ["away"])
        XCTAssertEqual(shelf.contents(of: "away"), "1 site")
        XCTAssertEqual(shelf.contents(of: nil), "1 site", "and is not one of anybody's")
        XCTAssertFalse(shelf.destinations().contains { $0.id == "away" })
        XCTAssertNil(SiteShelf(SiteList(sites: [site("app")])).folder("away"))
    }

    // MARK: - Folders

    /// Work holds Customers, and that holds Old.
    private let folders = [SiteFolder(id: "old", name: "Old", parentId: "customers"), SiteFolder(id: "work", name: "Work"), SiteFolder(id: "customers", name: "customers", parentId: "work"),
                           SiteFolder(id: "2", name: "Tests 2"), SiteFolder(id: "10", name: "Tests 10")]
    private func shelf(_ sites: SiteSummary...) -> SiteShelf { SiteShelf(SiteList(sites: sites, folders: folders)) }

    func testSitesAreInTheirFolders() {
        let shelf = shelf(site("a"), site("b", in: "customers"), site("c", in: "work"), site("d", in: "gone"), site("e", in: "old"), site("f", away: true, in: "work"))
        XCTAssertEqual(told(shelf.rows(in: nil)), ["a", "d"], "one whose folder is gone is at the top")
        XCTAssertEqual(told(shelf.rows(in: "customers")), ["b"])
        XCTAssertEqual(told(shelf.away), ["f"], "put away, it is in no folder's page")
        XCTAssertEqual(shelf.folders(in: nil).map(\.name), ["Tests 2", "Tests 10", "Work"], "by name, as people count")
        XCTAssertEqual(shelf.folders(in: "work").map(\.id), ["customers"])
        XCTAssertEqual(shelf.path(to: "old").map(\.id), ["work", "customers", "old"])
        XCTAssertEqual(shelf.path(to: nil), [])
        XCTAssertEqual(shelf.name(of: "old"), "Work › customers › Old")
        XCTAssertEqual(shelf.sites(under: "work").map(\.id), ["c", "b", "e"], "its own first")
        XCTAssertEqual(["work", "customers", "2"].map(shelf.contents(of:)), ["1 folder, 1 site", "1 folder, 1 site", "Empty"])
        XCTAssertEqual(shelf.destinations(for: "customers").map(\.id), ["2", "10", "work"], "neither in itself nor in one inside it")
        XCTAssertEqual(shelf.destinations().map(\.id), ["2", "10", "work", "customers", "old"])
    }

    /// Two people moving two folders at once can leave each inside the other.
    func testNoFolderIsLost() {
        let shelf = SiteShelf(SiteList(folders: [SiteFolder(id: "a", name: "A", parentId: "b"), SiteFolder(id: "b", name: "B", parentId: "a"), SiteFolder(id: "c", name: "C", parentId: "gone")]))
        XCTAssertEqual(shelf.folders(in: nil).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(shelf.path(to: "a").map(\.id), ["a"])
    }

    func testAPartGoesWhereItsSiteDoesUnlessItWasPutSomewhere() {
        let along = shelf(site("app", in: "work"), site("web", with: "app"), site("api", with: "app", in: "work"))
        XCTAssertEqual(told(along.rows(in: "work")), ["app+web+api"])
        XCTAssertEqual(along.place(of: "web"), "work")
        let apart = shelf(site("app"), site("web", with: "app", in: "old"))
        XCTAssertEqual([told(apart.rows(in: nil)), told(apart.rows(in: "old"))], [["app"], ["web"]])
    }

    func testWhatLettingGoDoes() {
        let shelf = shelf(site("a"), site("b"), site("c", in: "work"), site("part", with: "c"), site("off", away: true))
        XCTAssertEqual(shelf.landing(of: .site("a"), on: .folder("work")), .into("work"))
        XCTAssertEqual(shelf.landing(of: .site("c"), on: .folder(nil)), .into(nil), "out of its folder, on the way back up")
        XCTAssertNil(shelf.landing(of: .site("c"), on: .folder("work")), "it is there already")
        XCTAssertNil(shelf.landing(of: .site("a"), on: .folder("gone")))
        // Beside one another two make a folder. Brought to one in a folder, it joins it.
        XCTAssertEqual(shelf.landing(of: .site("a"), on: .site("b")), .together(with: "b"))
        XCTAssertEqual(shelf.landing(of: .site("a"), on: .site("c")), .into("work"))
        XCTAssertNil(shelf.landing(of: .site("a"), on: .site("a")))
        XCTAssertNil(shelf.landing(of: .site("part"), on: .site("c")), "they are on one card")
        // Out of the way, and back.
        XCTAssertEqual(shelf.landing(of: .site("a"), on: .away), .away)
        XCTAssertNil(shelf.landing(of: .site("off"), on: .away))
        XCTAssertEqual(shelf.landing(of: .site("off"), on: .folder("work")), .into("work"))
        XCTAssertEqual(shelf.landing(of: .site("off"), on: .site("b")), .into(nil), "it comes back beside it")
        // Folders go in folders, and never round in a ring.
        XCTAssertEqual(shelf.landing(of: .folder("2"), on: .folder("old")), .into("old"))
        XCTAssertEqual(shelf.landing(of: .folder("old"), on: .site("b")), .into(nil))
        for (folder, spot) in [("work", "work"), ("work", "old"), ("old", "customers")] { XCTAssertNil(shelf.landing(of: .folder(folder), on: .folder(spot)), "\(folder) on \(spot)") }
        XCTAssertNil(shelf.landing(of: .folder("work"), on: .away))
    }

    // MARK: -

    func testAPartIsCalledByWhatIsItsOwn() {
        func called(_ main: String, _ part: String) -> String { SiteShelf.Row(site: site("m", main), parts: []).name(of: site("p", part)) }
        XCTAssertEqual(called("WAC Next", "WAC Next · Web Portal"), "Web Portal")
        XCTAssertEqual(called("WAC Next", "wac next data"), "data")
        XCTAssertEqual(called("Bookings", "Demo Company"), "Demo Company")
        XCTAssertEqual(called("Bookings", "Bookings"), "Bookings", "the same name says itself")
    }

    @MainActor
    func testPuttingAwayChangesNothingElse() async throws {
        let server = FakeServer(live: SiteDocument(json: ["id": .string("live"), "name": .string("Bookings")]))
        try await server.putAway("live", true)
        XCTAssertEqual(server.saves.map(\.parts), [["putAway"]])
        XCTAssertEqual(server.store["live"]?.json.bool("putAway"), true)
        try await server.putAway("live", false)
        XCTAssertEqual(server.store["live"]?.json.bool("putAway"), false)
    }
}
