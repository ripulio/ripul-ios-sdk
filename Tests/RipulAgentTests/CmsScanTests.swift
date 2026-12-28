import XCTest
import RipulCmsCore
@testable import RipulCmsUI
import RipulTestSupport

/// A code read into a form, on the cases the website is held to (cmsScan.test.ts).
final class CmsScanTests: XCTestCase {
    private func json(_ any: Any?) throws -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        return try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed]))
    }

    private func rows(_ key: String) throws -> [[String: Any]] {
        try XCTUnwrap(RepositoryFixtures.sharedTable("cmsScan.cases.json", from: #filePath)[key] as? [[String: Any]])
    }

    func testWhatAnInputAsksFor() throws {
        for c in try rows("settings") {
            let found = CmsScan(try json(c["scan"])), name = c["name"] as! String
            XCTAssertEqual(found?.formats, c["formats"] as? String == "all" ? CmsScan.every : c["formats"] as? [String], name)
            XCTAssertEqual(found?.column, c["column"] as? String, name)
            if let found { XCTAssertEqual(found.auto, c["auto"] as? Bool ?? false, name) }
        }
        for c in try rows("looksFor") { XCTAssertEqual(CmsScan.looksFor(c["formats"] as! [String]), c["expect"] as? [String], c["name"] as! String) }
    }

    func testWhatACodeIsWrittenAs() throws {
        for c in try rows("text") {
            XCTAssertEqual(CmsScan.text(c["code"] as! String, format: c["format"] as! String, formats: c["formats"] as! [String]), c["expect"] as? String, c["name"] as! String)
        }
    }

    func testWhichRowACodeIs() throws {
        for c in try rows("rows") {
            let held = try (c["rows"] as! [[String: Any]]).map { try XCTUnwrap(try json($0)?.objectValue) }
            XCTAssertEqual(CmsScan.row(held, column: c["column"] as! String, code: c["code"] as! String) ?? -1, c["expect"] as? Int, c["name"] as! String)
        }
    }
}
