import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// The package's copy of Sites' own pages, for an app that has no key to Ripul's site.
final class SitesPagesTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func pages(_ file: URL, in key: String? = nil) throws -> [String: CmsJSON] {
        var json = try JSONDecoder().decode(CmsJSON.self, from: Data(contentsOf: file))
        if let key { json = try XCTUnwrap(json.objectValue?[key]) }
        return Dictionary((json.objectValue?["pages"]?.arrayValue ?? []).compactMap { page in page.objectValue?.string("slug").map { ($0, page) } }, uniquingKeysWith: { $1 })
    }

    /// Every page the section draws, by the names its code has for them.
    private func drawn() throws -> Set<String> {
        let sources = root.appendingPathComponent("Sources/RipulSites"), name = try Regex("\"(sites|site_[a-z_]+)\"", as: (Substring, Substring).self)
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        return Set(try files.flatMap { try String(contentsOf: $0, encoding: .utf8).matches(of: name).map { String($0.output.1) } })
    }

    func testTheCopyIsWhatRipulsSiteHas() throws {
        let copy = try pages(root.appendingPathComponent("Sources/RipulSites/Resources/sites-pages.json"))
        XCTAssertEqual(Set(copy.keys), try drawn(), "python3 ripul-ios-sdk/tools/sites-pages.py")
        // The package can be checked out alone, with no app beside it.
        let snapshot = root.deletingLastPathComponent().appendingPathComponent("shared/ripul-app-snapshot.json")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: snapshot.path))
        let live = try pages(snapshot, in: "cms")
        for (slug, page) in copy { XCTAssertEqual(live[slug], page, "\(slug) is behind: python3 ripul-ios-sdk/tools/sites-pages.py") }
    }

    func testEveryPageCanBeRead() throws {
        struct Kept: Decodable { let pages: [CmsPage] }
        let kept = try JSONDecoder().decode(Kept.self, from: Data(contentsOf: root.appendingPathComponent("Sources/RipulSites/Resources/sites-pages.json"))).pages
        XCTAssertEqual(kept.count, try drawn().count)
        for page in kept { XCTAssertEqual(page.titleDisplay, "hidden", "\(page.slug): its title is in the app's own bar") }
    }
}
