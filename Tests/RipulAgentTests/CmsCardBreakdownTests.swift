import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

final class CmsCardBreakdownTests: XCTestCase {
    private func figure() throws -> CmsCardParts.Figure {
        let parts = CmsCardParts(["figures": .array([.object([
            "label": .string("Invited"), "value": .string("{count}"),
            "periodParameter": .string("range"), "breakdownColumn": .string("details")
        ])])])
        return try XCTUnwrap(parts.figures?.first)
    }

    func testBreakdownUsesFigureValueAndConcreteWeek() throws {
        let field = try figure()
        XCTAssertEqual(field.periodParameter, "range")
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        let date = try XCTUnwrap(CmsDatePredicate.date(fromIso: "2026-12-12"))
        let week = CmsReportPeriod(.thisWeek, at: date, calendar: calendar)
        let row: [String: CmsJSON] = ["details": .object([
            "secondary": .string("100%"),
            "lines": .array([.object(["label": .string("Guests"), "value": .string("2")]),
                             .object(["label": .string("Staff"), "value": .string("1")]), .null])
        ])]
        let item = try XCTUnwrap(CmsCardBreakdown(field, row: row, value: "3", parameter: week.parameter))
        XCTAssertEqual(item.caption, week.title)
        XCTAssertEqual(item.value, "3")
        XCTAssertEqual(item.secondary, "100%")
        XCTAssertEqual(item.lines.map(\.label), ["Guests", "Staff"])
        XCTAssertTrue(item.canOpen)
    }

    func testPlaceholderOrNoDetailsDoesNotOfferATap() throws {
        let field = try figure()
        let disabled = CmsCardBreakdown(field, row: ["details": .object([
            "placeholder": .string("Choose a team"), "note": .string("No results")
        ])], value: nil, parameter: nil)
        XCTAssertEqual(disabled?.placeholder, "Choose a team")
        XCTAssertEqual(disabled?.canOpen, false)
        let empty = CmsCardBreakdown(field, row: ["details": .object([:])], value: "0", parameter: nil)
        XCTAssertEqual(empty?.canOpen, false)
        XCTAssertNil(CmsCardBreakdown(field, row: ["details": .number(2)], value: "0", parameter: nil))
        XCTAssertNil(CmsCardBreakdown(field, row: ["details": .object([:])], value: nil, parameter: nil))
    }

    func testPlainFiguresRemainPlain() throws {
        let parts = CmsCardParts(["figures": .array([.object(["label": .string("Count"), "value": .string("{n}")])])])
        let field = try XCTUnwrap(parts.figures?.first)
        XCTAssertNil(field.breakdownColumn)
        XCTAssertNil(CmsCardBreakdown(field, row: [:], value: "1", parameter: nil))
    }
}
