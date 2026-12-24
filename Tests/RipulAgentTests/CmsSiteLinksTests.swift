import XCTest
@testable import RipulAgent
import RipulTestSupport

/// Addresses that open a page of the site's own app, on the cases the web's linter is held to (cmsSiteLinks.test.ts).
final class CmsSiteLinksTests: XCTestCase {
    private func json(_ any: Any?) throws -> CmsJSON? {
        guard let any else { return nil }
        return try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed]))
    }

    func testEachAddressOpensWhatTheSiteSays() throws {
        let table = try RepositoryFixtures.sharedTable("cmsSiteLinks.cases.json", from: #filePath)
        let links = CmsSiteLinks(try json(table["links"]))
        XCTAssertEqual(links.links.count, 5, "one that opens nothing is no link")
        for c in try XCTUnwrap(table["cases"] as? [[String: Any]]) {
            let name = c["name"] as! String
            let found = links.link(for: try XCTUnwrap(URL(string: c["address"] as! String), name))
            XCTAssertEqual(found?.page, c["page"] as? String, name)
            XCTAssertEqual(found?.query, c["query"] as? String, name)
            XCTAssertEqual(found?.row ?? [:], (try json(c["row"]))?.objectValue ?? [:], name)
            XCTAssertEqual(found?.choices ?? [:], c["choices"] as? [String: String] ?? [:], name)
        }
    }

    func testAnAddressOnlyEverOpensAPage() throws {
        let links = CmsSiteLinks(try json([["path": "clock", "open": ["page": "clock", "run": "clock_in", "inputs": ["id": "{id}"]]]]))
        let found = try XCTUnwrap(links.link(for: URL(string: "https://go.example.com/clock?id=1")!))
        XCTAssertNil(found.run)
        XCTAssertEqual(found.inputs, [:])
    }

    func testAnAddressWaitsForTheSiteAndIsTakenOnce() {
        XCTAssertTrue(CmsSiteLinks.open(URL(string: "https://go.example.com/documents")!))
        XCTAssertEqual(CmsSiteLinks.take()?.lastPathComponent, "documents")
        XCTAssertNil(CmsSiteLinks.take(), "once")
        XCTAssertFalse(CmsSiteLinks.open(URL(string: "shop://documents")!), "the app looks at its own scheme too")
        XCTAssertNil(CmsSiteLinks.take(now: Date().addingTimeInterval(601)), "forgotten after ten minutes")
        // A sign-in coming back carries a secret, and is not kept.
        XCTAssertFalse(CmsSiteLinks.open(URL(string: "com.googleusercontent.apps.1-abc:/oauth2redirect?code=secret")!))
        XCTAssertNil(CmsSiteLinks.waiting.value)
    }
}
