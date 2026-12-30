import XCTest
import RipulTestSupport
import RipulCmsCore
@testable import RipulCmsUI

/// Words people read that come from a row, against the table that the web and Android are held to
/// (`chrome-extension/packages/shared-types/src/cmsRowWords.cases.json`).
final class CmsRowWordsTests: XCTestCase {
    private struct Table: Decodable {
        struct Case: Decodable { let name: String, settings: [String: CmsJSON], says: String }
        let row: [String: CmsJSON], cases: [Case]
    }

    func testTheSharedTable() throws {
        let data = try JSONSerialization.data(withJSONObject: RepositoryFixtures.sharedTable("cmsRowWords.cases.json", from: #filePath))
        let table = try JSONDecoder().decode(Table.self, from: data)
        XCTAssertGreaterThan(table.cases.count, 10)
        for one in table.cases { XCTAssertEqual(CmsRowWords.says(one.settings.words("label"), table.row), one.says, one.name) }
    }
}
