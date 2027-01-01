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

    func testOneThatWasPutRightFirstIsNotCounted() {
        XCTAssertEqual(FollowUp.count(0, saved: true, asItWas: true), 1)
        XCTAssertEqual(FollowUp.count(1, saved: true, asItWas: false), 1)
        XCTAssertEqual(FollowUp.count(1, saved: true, asItWas: true), 2)
        XCTAssertEqual(FollowUp.count(2, saved: false, asItWas: true), 0, "kept as it is planned, say")
    }

    /// Each record of a queue takes the form its own values choose. The queue's own form is the one that saves the rest at once.
    func testEachOfAQueueTakesTheFormThatIsItsOwn() throws {
        func spec(_ queue: String?) throws -> CmsRowFormSpec {
            let actions = [["label": "Leave it", "mutationSlug": "leave"]]
            let review: [String: Any] = ["heading": "Waiting", "confirmation": "Sure?", "confirmLabel": "Leave it"].merging(queue.map { ["queueColumn": $0] } ?? [:]) { $1 }
            let form: [String: Any] = ["mutationSlug": "approve", "actions": actions, "review": review,
                                       "variants": [["when": ["column": "whole", "equals": "yes"], "mutationSlug": "approve_whole", "source": "entry", "actions": actions]]]
            return try XCTUnwrap(CmsRowFormSpec(try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: form))))
        }
        let opened = CmsRecordFormRequest(spec: try spec("waiting"), row: ["waiting": .array([])]).spec
        XCTAssertEqual(opened.mutationSlug, "approve")
        let whole = CmsRecordFormRequest(spec: opened, row: ["whole": .string("yes")]).spec
        XCTAssertEqual([whole.mutationSlug, whole.source, whole.actions.first?.mutationSlug], ["approve_whole", "entry", "leave"])
        XCTAssertTrue(whole.variants.isEmpty)
        XCTAssertEqual(CmsRecordFormRequest(spec: opened, row: [:]).spec.mutationSlug, "approve")
        // Any other form is chosen once, for the row that was tapped.
        XCTAssertTrue(CmsRecordFormRequest(spec: try spec(nil), row: [:]).spec.variants.isEmpty)
    }

    /// `editable: false`: its records are only read on the way. One that says nothing of it can be put right.
    func testOnlyOneThatSaysSoIsOnlyRead() throws {
        func review(_ more: [String: Any] = [:]) throws -> CmsRowFormSpec.Review {
            let raw: [String: Any] = ["heading": "Waiting", "confirmation": "Sure?", "confirmLabel": "Leave it"].merging(more) { $1 }
            return try XCTUnwrap(CmsRowFormSpec.Review(try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: raw))))
        }
        XCTAssertTrue(try review().editable)
        XCTAssertTrue(try review(["editable": true]).editable)
        XCTAssertFalse(try review(["editable": false]).editable)
    }

    /// A choice a review holds fixed is a heading, not a capsule with nothing to press. One of another look keeps it.
    func testAFixedChoiceStandsAsAHeading() throws {
        let trigger = try XCTUnwrap(CmsReviewTrigger(["sourceQuerySlug": .string("running"), "pendingReview": .object([
            "mutationSlug": .string("edit"), "editSessionSlug": .string("finish"), "keyFields": .array([.string("id")]),
            "when": .object(["column": .string("state"), "equals": .string("Ended")]), "fixed": .array([.string("job"), .string("place")])])]))
        func choice(_ name: String, _ look: String) throws -> CmsActionInputDef {
            let raw: [String: Any] = ["name": name, "type": "string", "choiceStyle": "dropdown", "look": look]
            return try JSONDecoder().decode(CmsActionInputDef.self, from: JSONSerialization.data(withJSONObject: raw))
        }
        let drawn = trigger.drawn([try choice("job", "compactCapsule"), try choice("client", "compactCapsule"), try choice("place", "underline")])
        XCTAssertEqual(drawn.map(\.look), ["header", "compactCapsule", "underline"])
        XCTAssertEqual(drawn.map(\.name), ["job", "client", "place"])
    }

    func testWhatIsLeftOut() throws {
        XCTAssertEqual(try followUp(["threshold": NSNull()])?.threshold, 2)
        XCTAssertEqual(try followUp(["threshold": 0])?.threshold, 1)
        XCTAssertNil(try followUp(["title": ""]))
        XCTAssertNil(try followUp(["mutationSlug": NSNull(), "restBy": NSNull()]), "nothing to do")
        XCTAssertNotNil(try followUp(["mutationSlug": NSNull()]))
    }
}
