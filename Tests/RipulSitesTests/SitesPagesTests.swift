import XCTest
@testable import RipulAgent
@testable import RipulSites

/// The package's copy of Sites' own pages, for an app that has no key to Ripul's site.
final class SitesPagesTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func pages(_ file: URL, in key: String? = nil) throws -> [String: CmsJSON] {
        var json = try JSONDecoder().decode(CmsJSON.self, from: Data(contentsOf: file))
        if let key { json = try XCTUnwrap(json.objectValue?[key]) }
        return Dictionary((json.objectValue?["pages"]?.arrayValue ?? []).compactMap { page in page.objectValue?.string("slug").map { ($0, page) } }, uniquingKeysWith: { $1 })
    }

    func testTheCopyIsWhatRipulsSiteHas() throws {
        let copy = try pages(root.appendingPathComponent("Sources/RipulSites/Resources/sites-pages.json"))
        XCTAssertEqual(Set(copy.keys), ["sites", "site_pages", "site_versions", "site_publish", "site_add_block"])
        // The package can be checked out alone, with no app beside it.
        let snapshot = root.deletingLastPathComponent().appendingPathComponent("shared/ripul-app-snapshot.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: snapshot.path))
        let live = try pages(snapshot, in: "cms")
        for (slug, page) in copy { XCTAssertEqual(live[slug], page, "\(slug) is behind: python3 ripul-ios-sdk/tools/sites-pages.py") }
    }

    func testEveryPageCanBeRead() throws {
        struct Kept: Decodable { let pages: [CmsPage] }
        let kept = try JSONDecoder().decode(Kept.self, from: Data(contentsOf: root.appendingPathComponent("Sources/RipulSites/Resources/sites-pages.json"))).pages
        XCTAssertEqual(kept.count, 5)
        for page in kept { XCTAssertEqual(page.titleDisplay, "hidden", "\(page.slug): its title is in the app's own bar") }
    }
}
