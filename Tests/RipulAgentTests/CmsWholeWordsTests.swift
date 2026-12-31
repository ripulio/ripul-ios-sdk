import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A word a column has no room for is drawn smaller, not broken: the lines a few words are held to.
final class CmsWholeWordsTests: XCTestCase {
    func testAFewShortWordsHaveALineEach() {
        XCTAssertEqual(CmsWholeWords.lines("Projected"), 1)
        XCTAssertEqual(CmsWholeWords.lines("£1,874.84"), 1)
        XCTAssertEqual(CmsWholeWords.lines("Retail Assistant"), 2)
        XCTAssertEqual(CmsWholeWords.lines("Estimated Net Pay"), 3)
        XCTAssertEqual(CmsWholeWords.lines("€12 – 14"), 3)
        // It may go over at its hyphen, as it does today.
        XCTAssertEqual(CmsWholeWords.lines("Zero-hours"), 2)
    }

    /// "Certificates" under a picture was "Certificate" over "s", with two lines to it (31 December 2026).
    func testWhereAPageLimitsTheLines() {
        XCTAssertTrue(CmsWholeWords.fit("Certificates", in: 2))
        XCTAssertTrue(CmsWholeWords.fit("Certificates", in: 1))
        XCTAssertTrue(CmsWholeWords.fit("Carphone Warehouse", in: 2))
        XCTAssertFalse(CmsWholeWords.fit("Carphone Warehouse", in: 1), "cut short at the end of its one line, as before")
        XCTAssertTrue(CmsWholeWords.fit("Uploaded Payslips", in: nil))
        XCTAssertFalse(CmsWholeWords.fit("A name that somebody wrote themselves", in: 2))
    }

    /// "56h" over "00m" reads as two figures.
    func testFiguresThatFollowOneAnotherShareALine() {
        XCTAssertEqual(CmsWholeWords.lines("70h 00m"), 1)
        XCTAssertEqual(CmsWholeWords.lines("18:00 - 02:00"), 1)
        XCTAssertEqual(CmsWholeWords.lines("In 7 days"), 3)
        XCTAssertEqual(CmsWholeWords.lines("24 December 2026"), 3)
    }

    /// To 60%, or back to the usual size where that is further: at twice its usual size a word may shrink to half.
    func testHowSmallAWordMayBeDrawn() {
        XCTAssertEqual(CmsWholeWords.scale(growth: 1), 0.6)
        XCTAssertEqual(CmsWholeWords.scale(growth: 1.4), 0.6)
        XCTAssertEqual(CmsWholeWords.scale(growth: 2), 0.5)
        XCTAssertEqual(CmsWholeWords.scale(growth: 0.8), 0.6)
    }

    /// Buttons side by side: at their usual distance, closer where that keeps them on one line, and else onto another at the usual one.
    func testARowOfButtonsClosesUpBeforeItWraps() {
        func lines(_ widths: [CGFloat], within width: CGFloat, closest: CGFloat? = 8) -> ([[Int]], CGFloat) {
            let got = CmsFlowLayout.arranged(widths.map { CGSize(width: $0, height: 36) }, within: width, spacing: 10, closest: closest)
            return (got.rows.map { $0.items.map(\.0) }, got.gap)
        }
        XCTAssertTrue(lines([100, 100, 90], within: 311) == ([[0, 1, 2]], 10))
        XCTAssertTrue(lines([100, 100, 90], within: 307) == ([[0, 1, 2]], 8))
        XCTAssertTrue(lines([100, 100, 90], within: 305) == ([[0, 1], [2]], 10))
        XCTAssertTrue(lines([100, 100, 90], within: 307, closest: nil) == ([[0, 1], [2]], 10))
        XCTAssertTrue(lines([190, 140], within: 311) == ([[0], [1]], 10))
        XCTAssertTrue(lines([400], within: 311) == ([[0]], 10), "one too wide for the line has it to itself")
        XCTAssertTrue(lines([], within: 311) == ([], 10))
    }

    func testWhatWrapsTodayStillDoes() {
        XCTAssertNil(CmsWholeWords.lines(""))
        XCTAssertNil(CmsWholeWords.lines("Your hours and pay as a spreadsheet, PDF or Excel"))
        XCTAssertNil(CmsWholeWords.lines("someone.with.a.long.name@example.com"))
        XCTAssertNil(CmsWholeWords.lines("One line\nand another"))
        // Words with no spaces between them wrap anywhere.
        XCTAssertNil(CmsWholeWords.lines("無印良品"))
        XCTAssertNil(CmsWholeWords.lines("ชั่วโมงทำงาน"))
    }
}
