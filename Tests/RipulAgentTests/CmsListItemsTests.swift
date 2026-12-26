import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// How an item of a form's list reads and is kept: the web's cases (`cmsListItemSentence.test.ts`, `FormPowerControls.test.tsx`).
final class CmsListItemsTests: XCTestCase {
    private func list(_ json: String) throws -> CmsActionInputDef {
        try JSONDecoder().decode(CmsActionInputDef.self, from: Data(json.utf8))
    }

    private func rules() throws -> CmsActionInputDef {
        try list(#"""
        {"name":"rules","type":"list","itemTemplate":"{scenario}[[ after {hours} hours a {counted_over}]][[ from {from_time}]], pay [[{times}× their usual rate]][[£{rate} an hour]]",
         "fields":[{"name":"scenario","type":"string","options":{"choices":[{"value":"overtime","label":"Overtime"},{"value":"weekend","label":"At weekends"}]}},
          {"name":"hours","type":"float","showWhen":{"input":"scenario","in":["overtime"]}},{"name":"from_time","type":"time","showWhen":{"input":"scenario","in":["nightShift"]}},
          {"name":"counted_over","type":"string","options":{"choices":[{"value":"week","label":"week"}]}},{"name":"times","type":"float"},{"name":"rate","type":"float"}]}
        """#)
    }

    func testASentenceReadsAChoiceByItsLabelAndDropsBlankParts() throws {
        let rules = try rules()
        let read = { (item: [String: CmsJSON]) in CmsFormValues.itemWords(rules, item: item) }
        XCTAssertEqual(read(["scenario": .string("overtime"), "hours": .string("40"), "counted_over": .string("week"), "times": .string("1.5")]),
                       "Overtime after 40 hours a week, pay 1.5× their usual rate")
        XCTAssertEqual(read(["scenario": .string("overtime"), "hours": .number(40), "counted_over": .string("week"),
                             "from_time": .string("22:00"), "times": .number(2)]),
                       "Overtime after 40 hours a week, pay 2× their usual rate", "a field its showWhen keeps out says nothing")
        XCTAssertEqual(read(["scenario": .string("weekend"), "rate": .number(15)]), "At weekends, pay £15 an hour")
        XCTAssertEqual(read([:]), "", "nothing filled in")
    }

    func testWhatStandsAtTheEndReadsTheFormTooAndIsWorkedOutPerItem() throws {
        let lines = try list(#"""
        {"name":"lines","type":"list","itemComputed":{"preview":"round(base * pct) / 100"},"itemPreviewTemplate":"{symbol}{preview|#,##0.00}",
         "fields":[{"name":"title","type":"string"},{"name":"pct","type":"float"}]}
        """#)
        let inputs = [CmsActionInputDef(name: "base", type: "float"), CmsActionInputDef(name: "symbol", type: "string"), lines]
        let draft: [String: CmsActionForm.Draft] = ["base": .text("200000"), "symbol": .text("£")]
        XCTAssertEqual(CmsFormValues.itemEnd(lines, item: ["title": .string("Pension"), "pct": .number(5)], inputs: inputs, draft: draft), "£10,000.00")
        XCTAssertNil(CmsFormValues.itemEnd(try rules(), item: [:], inputs: [], draft: [:]), "a list that sets nothing there")
        XCTAssertEqual(CmsFormValues.itemWords(lines, item: ["title": .string("Pension"), "pct": .number(5)]), "Pension · 5", "its visible fields without a sentence")
    }

    func testAnItemKeepsWhatItsFormDoesNotDraw() throws {
        let fields = try list(#"{"name":"l","type":"list","fields":[{"name":"kind","type":"string","hidden":true},{"name":"note","type":"string"},{"name":"amount","type":"float"}]}"#).fields!
        XCTAssertEqual(CmsFormValues.item(["id": .number(7), "kind": .string("own"), "note": .string("Old"), "amount": .number(1)],
                                          saved: ["amount": .number(2)], fields: fields),
                       ["id": .number(7), "kind": .string("own"), "amount": .number(2)], "its id and hidden value stay; a cleared field goes")
    }

    /// The form of one item, as the sheet checks it: a required field, and a hidden one that isn't asked for.
    func testAnItemIsReadyWithWhatIsDrawnOfIt() throws {
        let fields = try list(#"{"name":"l","type":"list","fields":[{"name":"kind","type":"string","hidden":true,"required":true},{"name":"name","type":"string","required":true},{"name":"amount","type":"float","required":true}]}"#).fields!
        let drawn = fields.filter { $0.hidden != true }
        XCTAssertFalse(CmsActionForm.validate(drawn, draft: CmsActionForm.draft(fields, values: ["name": .string("Uniform")])).ready)
        let full = CmsActionForm.validate(drawn, draft: CmsActionForm.draft(fields, values: ["name": .string("Uniform"), "amount": .string("20")]))
        XCTAssertTrue(full.ready)
        XCTAssertEqual(full.values["amount"], .number(20))
    }

    /// A sort code or an account number: digits, with single spaces or dashes between them.
    func testANumberThatIsNotAnAmountIsDigits() throws {
        let field = try list(#"{"name":"sort_code","label":"Sort code","type":"string","validation":{"format":"digits"}}"#)
        let issue = { (text: String) in CmsActionForm.validate([field], draft: ["sort_code": .text(text)]).errors.first?.message }
        for good in ["12-34-56", "123456", "12 34 56", "0007"] { XCTAssertNil(issue(good), good) }
        for bad in ["12a", "-1", "1--2", "1.5"] { XCTAssertEqual(issue(bad), "Sort code must be digits only.", bad) }
    }

    /// An amount of money: up to two decimals, and read with its pennies from the moment the form opens. The web's cases.
    func testAnAmountHasItsPennies() throws {
        let field = try list(#"{"name":"rate","label":"Hourly rate","type":"float","validation":{"format":"amount"}}"#)
        let issue = { (text: String) in CmsActionForm.validate([field], draft: ["rate": .text(text)]).errors.first?.message }
        for good in ["12", "12.5", "12.50", "-3.20"] { XCTAssertNil(issue(good), good) }
        XCTAssertNotNil(issue("12.505"))
        for (typed, shown) in ["12": "12.00", "12.": "12.00", "12.5": "12.50", "12.50": "12.50", " 7.1 ": "7.10", "-3.2": "-3.20",
                               "12.505": "12.505", "1,000": "1000.00", "": "", "-": "-"] {
            XCTAssertEqual(CmsActionForm.shownAmount(typed, format: "amount"), shown)
        }
        XCTAssertEqual(CmsActionForm.draft([field], values: ["rate": .number(12.5)])["rate"], .text("12.50"))
        XCTAssertEqual(CmsActionForm.validate([field], draft: ["rate": .text("12.50")]).values["rate"], .number(12.5), "it is sent as it was")
    }

    /// An order's or a booking's: letters and numbers, with what references have between them.
    func testAReferenceIsLettersAndNumbers() throws {
        let field = try list(#"{"name":"ref","label":"Reference","type":"string","validation":{"format":"reference"}}"#)
        let issue = { (text: String) in CmsActionForm.validate([field], draft: ["ref": .text(text)]).errors.first?.message }
        for good in ["MB-7K0Q", "mb 7k0q", "2026/114"] { XCTAssertNil(issue(good), good) }
        for bad in ["-7K", "MB#7"] { XCTAssertEqual(issue(bad), "Reference must be letters, numbers and dashes.", bad) }
    }
}
