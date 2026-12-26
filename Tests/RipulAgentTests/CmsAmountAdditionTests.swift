import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// The page an amount list's items are added and changed on (`addition` in its editor).
final class CmsAmountAdditionTests: XCTestCase {
    private func json(_ s: String) -> CmsJSON { try! JSONDecoder().decode(CmsJSON.self, from: Data(s.utf8)) }

    private var addition: CmsAmountAddition {
        CmsAmountAddition(json(#"""
        { "title": "Add pay addition", "editTitle": "Edit pay addition", "invalid": "Enter an amount",
          "types": ["bonus", { "title": "Deduction", "sentence": "Taken off.", "question": "What is it?", "options": ["fee", "fine"] }, "extra"],
          "sentences": { "bonus": "Paid on top." },
          "switches": { "title": "Tax", "kinds": { "extra": [
              { "name": "taxable", "label": "Income tax" },
              { "name": "insured", "label": "National Insurance", "needs": "taxable" },
              { "name": "shown", "label": "Show it", "on": false } ] },
            "details": [ { "when": { "taxable": true, "insured": true }, "text": "Income tax and NI" },
                         { "when": { "taxable": true }, "text": "Income tax" }, { "text": "No tax" } ] } }
        """#))!
    }
    private func item(_ kind: String, _ name: String = "Extra", flags: [String: Bool] = [:]) -> CmsAmountList.Item {
        .init(id: "1", kind: kind, name: name, minorUnits: 1234, flags: flags)
    }

    func testItsTypesAreKindsAndQuestions() {
        XCTAssertEqual(addition.entries, [.kind("bonus"), .group(title: "Deduction", sentence: "Taken off.", question: "What is it?", kinds: ["fee", "fine"]), .kind("extra")])
        XCTAssertEqual([addition.title, addition.editTitle, addition.type, addition.name, addition.amount, addition.remove],
                       ["Add pay addition", "Edit pay addition", "Type", "Description", "Amount", "Delete"])
        XCTAssertNil(CmsAmountAddition(json(#"{ "title": "Add" }"#)), "nothing to add")
        XCTAssertNil(CmsAmountAddition(json(#"{ "types": ["bonus"] }"#)), "no title")
        XCTAssertNil(CmsAmountAddition(nil))
    }

    func testASwitchTurnedOnBringsWhatItNeedsAndOneTurnedOffTakesWhatNeededIt() {
        XCTAssertEqual(addition.flags("extra"), ["taxable": true, "insured": true, "shown": false])
        XCTAssertEqual(addition.flags("extra", saved: ["insured": false]), ["taxable": true, "insured": false, "shown": false])
        XCTAssertEqual(addition.flags("bonus"), [:])
        let off = addition.turning("taxable", false, of: "extra", from: ["taxable": true, "insured": true])
        XCTAssertEqual(off, ["taxable": false, "insured": false])
        XCTAssertEqual(addition.turning("insured", true, of: "extra", from: off), ["taxable": true, "insured": true])
        XCTAssertEqual(addition.turning("insured", false, of: "extra", from: ["taxable": true, "insured": true]), ["taxable": true, "insured": false])
    }

    func testAnItemsLineFollowsItsAnswersAndTheyStayOnItsRow() {
        XCTAssertEqual(addition.detail(item("extra")), "Income tax and NI")
        XCTAssertEqual(addition.detail(item("extra", flags: ["insured": false])), "Income tax")
        XCTAssertEqual(addition.detail(item("extra", flags: ["taxable": false, "insured": false])), "No tax")
        XCTAssertNil(addition.detail(item("bonus")), "a kind with no switches keeps its own line")
        XCTAssertEqual(item("extra", flags: ["taxable": false]).row["taxable"], .bool(false))
        XCTAssertNil(item("bonus").row["taxable"])
    }

    func testAnotherTypeKeepsTheAmountAndThePersonsOwnWords() {
        let names: (String) -> String? = { ["bonus": "Bonus", "fee": "Fee", "extra": "Extra"][$0] }
        let option = CmsAmountList.Option("bonus", title: "Bonus", symbol: "plus")
        var draft = addition.draft(option, editing: item("bonus", "Bonus"))
        XCTAssertEqual([draft.kind, draft.name, draft.amount], ["bonus", "Bonus", "12.34"])

        let question = addition.entries[1]
        draft = addition.choosing(question, in: draft, names: names)
        XCTAssertNil(draft.kind, "not until its question is answered")
        XCTAssertEqual([draft.name, draft.amount], ["", "12.34"], "the last type's name isn't the person's own")
        draft = addition.answering("fee", in: draft, names: names)
        XCTAssertEqual(draft.kind, "fee")
        XCTAssertEqual(addition.answering("bonus", in: draft, names: names).kind, "fee", "not one of this question's")

        draft.name = "Uniform"
        draft = addition.choosing(.kind("extra"), in: draft, names: names)
        XCTAssertEqual([draft.kind, draft.name], ["extra", "Uniform"])
        XCTAssertEqual(draft.flags, ["taxable": true, "insured": true, "shown": false])
    }
}
