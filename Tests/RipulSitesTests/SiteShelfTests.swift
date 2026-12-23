import XCTest
@testable import RipulAgent
@testable import RipulSites

/// The list of sites: one card for each that stands by itself, and a fold for what was put away.
final class SiteShelfTests: XCTestCase {
    private func site(_ id: String, _ name: String? = nil, with main: String? = nil, showing base: String? = nil, away: Bool = false) -> SiteSummary {
        var json: [String: CmsJSON] = ["id": .string(id), "name": .string(name ?? id)]
        if let main { json["partOf"] = .string(main) }
        if let base { json["wrapperOf"] = .object(["baseCmsId": .string(base)]) }
        if away { json["putAway"] = .bool(true) }
        return SiteSummary(json: .object(json))!
    }
    private func told(_ rows: [SiteShelf.Row]) -> [String] { rows.map { ([$0.id] + $0.parts.map(\.id)).joined(separator: "+") } }

    func testWhatOnlyServesASiteGoesWithIt() {
        let shelf = SiteShelf([site("data", with: "app"), site("app"), site("other"), site("web", showing: "app")])
        XCTAssertEqual(told(shelf.out), ["app+data+web", "other"], "in the order they came, an older server's websites too")
        XCTAssertEqual(shelf.away, [])
    }

    func testNoneIsLost() {
        XCTAssertEqual(told(SiteShelf([site("web", with: "gone")]).out), ["web"], "its own site isn't in the list")
        XCTAssertEqual(told(SiteShelf([site("a", with: "a")]).out), ["a"])
        // A part of a part has a card, and so has each of two that name one another.
        XCTAssertEqual(told(SiteShelf([site("app"), site("web", with: "app"), site("deep", with: "web")]).out), ["app+web", "deep"])
        XCTAssertEqual(Set(told(SiteShelf([site("a", with: "b"), site("b", with: "a")]).out)), ["a", "b"])
    }

    func testThosePutAwayAreApartWithTheirParts() {
        let shelf = SiteShelf([site("app"), site("old", away: true), site("oldWeb", with: "old"), site("new")])
        XCTAssertEqual(told(shelf.out), ["app", "new"])
        XCTAssertEqual(told(shelf.away), ["old+oldWeb"])
        // Put away by itself, a part is with its own site all the same: there is no card of its own to hide.
        XCTAssertEqual(told(SiteShelf([site("app"), site("web", with: "app", away: true)]).out), ["app+web"])
    }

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
