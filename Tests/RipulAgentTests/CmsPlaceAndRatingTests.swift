import XCTest
import RipulCmsCore
@testable import RipulCmsUI
import RipulTestSupport

/// A place and a rating as a form's answers, on the cases the website is held to (cmsPlaceAnswer.test.ts, cmsRating.test.ts).
final class CmsPlaceAndRatingTests: XCTestCase {
    private func json(_ any: Any?) throws -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        return try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed]))
    }

    private func place(_ of: [String: Any]) -> CmsPlaceAnswer {
        .init(address: of["address"] as! String, lat: of["lat"] as? Double, lng: of["lng"] as? Double, radiusMeters: (of["radiusMeters"] as? Double).map { Int($0.rounded()) })
    }

    func testAPlace() throws {
        let table = try RepositoryFixtures.sharedTable("cmsPlaceAnswer.cases.json", from: #filePath)
        for c in table["read"] as! [[String: Any]] { XCTAssertEqual(CmsPlaceAnswer(try json(c["raw"])), place(c["expect"] as! [String: Any]), c["name"] as! String) }
        for c in table["write"] as! [[String: Any]] { XCTAssertEqual(place(c["place"] as! [String: Any]).saved, c["expect"] as? String, c["name"] as! String) }
        for c in table["refused"] as! [[String: Any]] { XCTAssertEqual(CmsPlaceAnswer.refusal(c["text"] as! String, label: "Where"), c["expect"] as? String, c["name"] as! String) }
    }

    func testARating() throws {
        let table = try RepositoryFixtures.sharedTable("cmsRating.cases.json", from: #filePath)
        for c in table["steps"] as! [[Any]] { XCTAssertEqual(CmsRating.steps(c[0] as? Double), c[1] as? Int, "\(c)") }
        for c in table["answers"] as! [[Any]] { XCTAssertEqual(CmsRating.answer(c[0] as! String, steps: c[1] as! Int), c[2] as? Int, "\(c)") }
        for c in table["words"] as! [[Any]] { XCTAssertEqual(CmsRating.words(c[0] as! Int, steps: c[1] as! Int, labels: c[2] as! [String]), c[3] as? String, "\(c)") }
    }

    /// A form's own way with them: a rating goes as a number, a place as its text, and a scanned text as any other.
    func testAFormSendsThem() throws {
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(#"[{"name":"stars","label":"Stars","type":"rating","required":true,"rating":{"max":4,"labels":["Poor"]}},{"name":"where","type":"location","showRadius":true},{"name":"asset","type":"string","scan":{"formats":["qr"]}}]"#.utf8))
        XCTAssertEqual(inputs.map { CmsActionForm.control(for: $0) }, [.rating, .location, .text])
        XCTAssertEqual(CmsScan(inputs[2].scan)?.formats, ["qr"])
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: CmsActionForm.initialDraft(inputs)).missing, ["stars"])
        var draft = CmsActionForm.draft(inputs, values: ["stars": .number(3), "where": .object(["address": .string("Gate"), "lat": .number(1.5), "lng": .number(2)]), "asset": .string("BIN-1")])
        XCTAssertEqual(draft["where"], .text(#"{"address":"Gate","lat":1.5,"lng":2}"#))
        let check = CmsActionForm.validate(inputs, draft: draft)
        XCTAssertTrue(check.ready)
        XCTAssertEqual(check.values, ["stars": .number(3), "where": .string(#"{"address":"Gate","lat":1.5,"lng":2}"#), "asset": .string("BIN-1")])
        draft["stars"] = .text("5")
        XCTAssertEqual(CmsActionForm.validate(inputs, draft: draft).errors.map(\.message), ["Stars must be a whole rating between 1 and 4."])
    }
}
