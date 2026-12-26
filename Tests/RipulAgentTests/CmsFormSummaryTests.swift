import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// The lines of a record form's receipt, held to the table the web tests too.
final class CmsFormSummaryTests: XCTestCase {
    /// Which lines a summary draws, in what words.
    func testSummaryLinesFromTheSharedTable() throws {
        let table = try RepositoryFixtures.sharedTable("cmsFormSummary.cases.json", from: #filePath)
        let cases = try XCTUnwrap(table["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 4)
        for c in cases {
            let name = try XCTUnwrap(c["name"] as? String)
            let given = try XCTUnwrap(c["values"] as? [String: Any])
            var inputs: [CmsActionInputDef] = []
            for (key, value) in given {
                inputs.append(CmsActionInputDef(name: key, type: value is [Any] ? "list" : value is NSNumber ? "float" : "string"))
            }
            let row = try JSONDecoder().decode([String: CmsJSON].self, from: JSONSerialization.data(withJSONObject: given))
            let form = try JSONDecoder().decode(CmsFormDef.self, from: JSONSerialization.data(withJSONObject: [
                "computed": c["computed"] ?? [:], "sections": [["summary": ["lines": c["lines"]]]]]))
            guard case .summary(let lines, _)? = form.sections.first?.items.first else { XCTFail(name); continue }
            let values = CmsFormValues(inputs: inputs, computed: form.computed, draft: CmsActionForm.draft(inputs, values: row))
            let expected = try XCTUnwrap(c["expect"] as? [[String: String]]).map {
                CmsFormValues.SummaryLine(label: $0["label"] ?? "", detail: $0["detail"], amount: $0["amount"] ?? "", input: $0["input"])
            }
            XCTAssertEqual(values.summary(lines), expected, name)
            XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)), form, "kept when written: \(name)")
        }
    }
}
