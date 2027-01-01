import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulUI

/// Money as it is typed, against the website's own cases: `chrome-extension/packages/shared-types/src/cmsTypedAmounts.cases.json`.
final class CmsTypedAmountTests: XCTestCase {
    private static let table = Result { try RepositoryFixtures.sharedTable("cmsTypedAmounts.cases.json", from: #filePath) }

    func testIsReadTheSameWhateverThePhone() throws {
        let cases = try XCTUnwrap(try Self.table.get()["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 30)
        for c in cases {
            let typed = try XCTUnwrap(c["typed"] as? String)
            XCTAssertEqual(CmsTypedAmount.read(typed), c["amount"] as? String, typed)
            XCTAssertEqual(CmsTypedAmount.read(typed, as: .rate), c["rate"] as? String, typed + " as a rate")
        }
    }

    func testIsShownAsTheNumberItIsReadAs() throws {
        for c in try XCTUnwrap(try Self.table.get()["shown"] as? [[String: Any]]) {
            let typed = try XCTUnwrap(c["typed"] as? String)
            XCTAssertEqual(CmsActionForm.shownAmount(typed, format: c["format"] as? String ?? "amount"), c["shown"] as? String, typed)
        }
    }

    /// What is typed after one that ends in punctuation is the rest of it; a currency's sign keeps its room. The website's test has the same ones.
    func testWhatStandsBeforeAValueRunsOnIntoItAfterPunctuation() {
        XCTAssertEqual(["INV-2027-", "@", "#", "https://", "£", "$", "+44", "Ref"].map(CmsActionForm.prefixRunsOn), [true, true, true, true, false, false, false, false])
    }

    /// A plain number's comma is its decimal point, whatever comes after it.
    func testAPlainNumberHasAnyNumberOfDecimals() {
        for (typed, number) in ["7,333": 7.333, "1,250": 1.25, "1.250": 1.25, " 12,5 ": 12.5, "-3": -3, "٧٫٥": 7.5] {
            XCTAssertEqual(CmsTypedAmount.number(typed), number, typed)
        }
        for typed in ["", "12,345.67", "12h", "-"] { XCTAssertNil(CmsTypedAmount.number(typed), typed) }
    }

    /// What keeps Save off says so as it is typed, and not before there is a figure to read.
    func testAnAmountThatCannotBeReadIsKnownAsItIsTyped() {
        for (typed, format, unread) in [("1,250", "rate", true), ("1,250", "amount", false), ("12.345", "amount", true), ("1,2", "rate", false),
                                        ("£", "amount", false), ("-", "amount", false), ("", "rate", false), ("12.345", "decimal", false)] {
            XCTAssertEqual(CmsTypedAmount.isUnread(typed, format: format), unread, typed + " as " + format)
        }
        XCTAssertFalse(CmsTypedAmount.isUnread("1,250", format: nil))
    }

    private func field(_ json: String) throws -> CmsActionInputDef {
        try JSONDecoder().decode(CmsActionInputDef.self, from: Data(json.utf8))
    }

    /// What is sent is what was read, and a form's sums are of the same number.
    func testAFormSendsWhatItRead() throws {
        let pay = try field(#"{"name":"pay","label":"Yearly pay","type":"float","validation":{"format":"amount"}}"#)
        let rate = try field(#"{"name":"rate","label":"Hourly rate","type":"float","validation":{"format":"rate"}}"#)
        let text = try field(#"{"name":"text","label":"Rate","type":"string","look":"decimal","validation":{"format":"amount","pattern":"^\\d{1,8}(\\.\\d{1,2})?$"}}"#)
        let sent = CmsActionForm.validate([pay, rate, text], draft: ["pay": .text("31,500"), "rate": .text("12,50"), "text": .text("9,75")])
        XCTAssertEqual(sent.errors.map(\.message), [])
        XCTAssertEqual(sent.values["pay"], .number(31_500))
        XCTAssertEqual(sent.values["rate"], .number(12.5))
        XCTAssertEqual(sent.values["text"], .string("9.75"))
        let refused = CmsActionForm.validate([pay, rate, text], draft: ["pay": .text("1.250"), "rate": .text("1,250"), "text": .text("1.250")])
        XCTAssertEqual(refused.errors.map(\.message), ["Yearly pay must be an amount, with up to two decimal places.", "Hourly rate must be a number like 12.50.",
                                                       "Rate must be an amount, with up to two decimal places."])
        let said = try field(#"{"name":"rate","label":"Hourly rate","type":"float","validation":{"format":"rate","message":"Enter your rate like 12.50."}}"#)
        XCTAssertEqual(CmsActionForm.validate([said], draft: ["rate": .text("1,250")]).errors.first?.message, "Enter your rate like 12.50.")
    }

    /// The web's `holdsOnlyZero` has the same cases (zeroGivesWay.test.ts).
    func testOnlyAZeroGivesWayToWhatIsTyped() {
        for zero in ["0", "0.00", "0,00", " 0.00 ", "0.", ".0", "000"] { XCTAssertTrue(NumberBox.holdsOnlyZero(zero), zero) }
        for kept in ["", " ", ".", "0.05", "10", "250.00", "-0", "£0.00", "zero"] { XCTAssertFalse(NumberBox.holdsOnlyZero(kept), kept) }
        XCTAssertFalse(NumberBox.holdsOnlyZero(nil))
    }
}
