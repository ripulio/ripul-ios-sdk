import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// Renaming and deleting a site from the list (B172).
final class SiteRemovalTests: XCTestCase {
    private func site(_ id: String, _ name: String, pages: Double = 3, drafts: Double = 0, showing base: String? = nil) -> SiteSummary {
        var json: [String: CmsJSON] = ["id": .string(id), "name": .string(name), "pageCount": .number(pages), "draftCount": .number(drafts)]
        if let base { json["wrapperOf"] = .object(["baseCmsId": .string(base)]) }
        return SiteSummary(json: .object(json))!
    }
    private func key(_ json: String) -> CmsSiteKeySummary { try! JSONDecoder().decode(CmsSiteKeySummary.self, from: Data(json.utf8)) }

    func testOneNobodyOpensIsAskedOnce() {
        let old = site("old", "Old copy", pages: 1, drafts: 2)
        let removal = SiteRemoval(of: old, among: [old], keys: [key(#"{"id":"k","cmsDefinitionId":"other","slug":"bookings"}"#), key(#"{"id":"off","cmsDefinitionId":"old","slug":"old","enabled":false}"#)])
        XCTAssertEqual(removal.addresses, [], "a key that is switched off opens nothing")
        XCTAssertNil(removal.warning)
        XCTAssertFalse(removal.asksForItsName)
        XCTAssertTrue(removal.isAgreed(""))
        XCTAssertTrue(removal.contents.hasPrefix("1 page and 2 drafts go with it"))
        XCTAssertEqual(removal.question, "Delete “Old copy”?")
        XCTAssertEqual(removal.words, removal.contents, "nothing to warn of, and no name to type")
    }

    func testWhatGoesWithIt() {
        func contents(_ pages: Double, _ drafts: Double) -> String { SiteRemoval(of: site("s", "S", pages: pages, drafts: drafts), among: [], keys: []).contents }
        XCTAssertTrue(contents(1, 0).hasPrefix("1 page goes with it, and can't"))
        XCTAssertTrue(contents(26, 1).hasPrefix("26 pages and 1 draft go with it"))
        XCTAssertTrue(contents(0, 0).hasPrefix("It has no pages. It can't be brought back"))
    }

    func testOnePeopleOpenGoesByItsName() {
        let live = site("live", "Bookings")
        let removal = SiteRemoval(of: live, among: [live], keys: [key(#"{"id":"k","cmsDefinitionId":"live","slug":"bookings"}"#), key(#"{"id":"d","cmsDefinitionId":"live","slug":"b","customDomains":["book.example"]}"#)])
        XCTAssertEqual(removal.addresses, ["bookings.\(RipulDomain.rootDomain)", "book.example"])
        XCTAssertTrue(removal.warning?.contains("book.example") == true)
        for typed in ["", "Book", "Bookings 2"] { XCTAssertFalse(removal.isAgreed(typed), typed) }
        XCTAssertTrue(removal.isAgreed(" bookings "))
        XCTAssertTrue(removal.words.hasPrefix("People open it at ") && removal.words.hasSuffix("\n\nTo delete it, type its name."), removal.words)
    }

    func testOneThatCouldNotBeLookedUpGoesByItsName() {
        let removal = SiteRemoval(of: site("live", "Bookings"), among: [], keys: nil)
        XCTAssertNotNil(removal.warning)
        XCTAssertFalse(removal.isAgreed(""))
        XCTAssertTrue(removal.isAgreed("Bookings"))
    }

    func testOneWhosePagesAnotherShowsStays() {
        let base = site("base", "Bookings"), other = site("other", "Bookings for shops", showing: "base")
        let removal = SiteRemoval(of: base, among: [base, other], keys: [])
        XCTAssertEqual(removal.shownBy, ["Bookings for shops"])
        XCTAssertFalse(removal.isAgreed("Bookings"))
        XCTAssertFalse(removal.asksForItsName)
        XCTAssertEqual(removal.question, "“Bookings” has to stay")
        XCTAssertEqual(removal.words, "Bookings for shops shows its pages. Delete that one first.")
        XCTAssertTrue(SiteRemoval(of: other, among: [base, other], keys: []).isAgreed(""), "the one that shows them may go")
    }

    @MainActor
    func testARenameSavesTheNameAndNothingElse() async throws {
        let server = FakeServer(live: SiteDocument(json: ["id": .string("live"), "name": .string("Old"), "updatedAt": .string("t0"), "pages": .array([])]))
        server.change("live") { $0.set(["description"], to: .string("somebody else's")); return true }
        try await server.rename("live", to: "New")
        XCTAssertEqual(server.saves.map(\.parts), [["name"]])
        XCTAssertEqual(server.store["live"]?.json.string("name"), "New")
        XCTAssertEqual(server.store["live"]?.json.string("description"), "somebody else's")
    }
}
