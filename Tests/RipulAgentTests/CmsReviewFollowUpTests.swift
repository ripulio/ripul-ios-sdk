import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore

/// The rest of a review at once (`review.batchFollowUp`), as the web has it (`followUpRest` and `followUpWords` in
/// cmsActions.ts, RowForm.test.tsx): which records it saves, and what it says.
final class CmsReviewFollowUpTests: XCTestCase {
    private typealias FollowUp = CmsRowFormSpec.Review.FollowUp

    private func followUp(_ more: [String: Any] = [:]) throws -> FollowUp? {
        let spec: [String: Any] = ["threshold": 2, "title": "Approve the rest?", "message": "All {count} for {job}?", "messageOne": "This one for {job}?",
                                   "confirmLabel": "Approve all", "mutationSlug": "from_now_on", "restBy": "job_id"].merging(more) { $1 }
        return FollowUp(try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: spec.filter { !($0.value is NSNull) })))
    }

    private let rows: [[String: CmsJSON]] = [1, 1, 1, 2, 1].enumerated().map { place, job in
        ["id": .number(Double(place)), "job_id": .number(Double(job)), "job": .string(job == 1 ? "Cafe" : "Bakery")]
    }

    func testTheRestAreThoseOfTheSameKindFromTheOneOnScreen() throws {
        let asked = try XCTUnwrap(followUp())
        XCTAssertEqual(asked.rest(rows, from: 2, without: []), [2, 4])
        XCTAssertEqual(asked.rest(rows, from: 0, without: [1, 2]), [0, 4])
        XCTAssertEqual(asked.rest(rows, from: 3, without: []), [3])
        XCTAssertEqual(asked.rest(rows, from: 9, without: []), [])
        // Its own command does it all.
        XCTAssertEqual(try XCTUnwrap(followUp(["restBy": NSNull()])).rest(rows, from: 0, without: []), [])
    }

    /// A number and the same number as text are one kind: a query may give either.
    func testKindsAreComparedAsText() throws {
        let mixed: [[String: CmsJSON]] = [["job_id": .number(21)], ["job_id": .string("21")], ["job_id": .null], [:]]
        XCTAssertEqual(try XCTUnwrap(followUp()).rest(mixed, from: 0, without: []), [0, 1])
        XCTAssertEqual(try XCTUnwrap(followUp()).rest(mixed, from: 2, without: []), [2, 3])
    }

    func testItsWordsNameTheRecordAndHowMany() throws {
        let asked = try XCTUnwrap(followUp())
        XCTAssertEqual(asked.fill(asked.message, one: asked.messageOne, count: 3, row: rows[0]), "All 3 for Cafe?")
        XCTAssertEqual(asked.fill(asked.message, one: asked.messageOne, count: 1, row: rows[3]), "This one for Bakery?")
        // With no words of its own for one, it says the others.
        XCTAssertEqual(asked.fill(asked.confirmLabel, one: asked.confirmLabelOne, count: 1, row: rows[0]), "Approve all")
        XCTAssertNil(asked.fill(nil, count: 2, row: rows[0]))
    }

    func testWhatIsLeftOut() throws {
        XCTAssertEqual(try followUp(["threshold": NSNull()])?.threshold, 2)
        XCTAssertEqual(try followUp(["threshold": 0])?.threshold, 1)
        XCTAssertNil(try followUp(["title": ""]))
        XCTAssertNil(try followUp(["mutationSlug": NSNull(), "restBy": NSNull()]), "nothing to do")
        XCTAssertNotNil(try followUp(["mutationSlug": NSNull()]))
    }
}
