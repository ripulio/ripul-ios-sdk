import XCTest
import RipulTestSupport
@testable import RipulAgent

/// In-app web pages' rules, against the table the web runs too:
/// `chrome-extension/packages/shared-types/src/cmsWebPage.cases.json` (cmsWebPage.test.ts).
final class CmsWebPageTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsWebPage.cases.json", from: #filePath)
    }

    private func json(_ any: Any) -> CmsJSON {
        try! JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any))
    }

    func testRoutes() throws {
        let cases = try Self.table.get()["routes"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let expect: CmsWebPage.Route = ["inside": .inside, "system": .system, "refuse": .refuse][c["expect"] as! String]!
            XCTAssertEqual(CmsWebPage.route(scheme: (c["scheme"] as! String).lowercased()), expect, c["scheme"] as! String)
        }
    }

    func testAddresses() throws {
        let cases = try Self.table.get()["addresses"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            XCTAssertEqual(CmsWebPage.address(c["text"] as! String) != nil, c["ok"] as! Bool, c["name"] as! String)
        }
    }

    func testTheActionReadsAddressAndTitle() {
        XCTAssertEqual(CmsCardAction(json(["open": ["web": "{rights_url}", "title": "Basic employee rights"]])),
                       .openWeb("{rights_url}", title: "Basic employee rights"))
        XCTAssertEqual(CmsCardAction(json(["open": ["web": "https://acme.example.com/faqs/"]])), .openWeb("https://acme.example.com/faqs/", title: nil))
        XCTAssertNil(CmsCardAction(json(["open": ["web": ""]])))
    }

    func testTheFileActionsReadWhatTheyNeed() {
        XCTAssertEqual(CmsCardAction(json(["open": ["file": "{url}", "title": "{name}"]])), .openFile("{url}", title: "{name}"))
        XCTAssertEqual(CmsCardAction(json(["upload": ["mutation": "keep_file", "inputs": ["folder": "{id}"], "title": "Add to {name}"]])),
                       .upload("keep_file", inputs: ["folder": .string("{id}")], title: "Add to {name}"))
        XCTAssertNil(CmsCardAction(json(["upload": ["inputs": [:]]])), "nothing to keep it with")
        // Each file is sent with the row's own values, typed by the mutation's inputs as a form's are.
        let folder = CmsActionInputDef(name: "folder", type: "integer"), file = CmsActionInputDef(name: "file", type: "string")
        let values = CmsCards.resolvedInputs(["folder": .string("{id}")], row: ["id": .number(9)])
        XCTAssertEqual(values, ["folder": .number(9)])
        XCTAssertEqual(CmsActionForm.typedParams([folder, file], values: values)["folder"], .object(["type": .string("integer"), "value": .string("9")]))
    }
}
