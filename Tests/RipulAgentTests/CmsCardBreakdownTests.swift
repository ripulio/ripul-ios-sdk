import SwiftUI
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

    /// Each line has the marker of whoever it is for, from the same list a calendar's heading has its own from.
    func testALineHasTheMarkerItsKeyNames() throws {
        let parts = CmsCardParts(["figures": .array([.object([
            "label": .string("Worked"), "value": .string("{h}"), "breakdownColumn": .string("details"),
            "breakdownMarkers": .object(["column": .string("jobs"), "keyColumn": .string("id"), "iconColumn": .string("icon"), "colorColumn": .string("color"), "max": .number(20),
                                         "imageBackground": .string("color.paper"), "image": .array([.object(["source": .string("logos"), "column": .string("brand")])])])
        ])])])
        let jobs: CmsJSON = .array([.object(["id": .number(21), "icon": .string("cup.and.saucer.fill"), "color": .string("#FFB800"), "brand": .string("tesco")]), .object(["id": .number(22)])])
        let lines: CmsJSON = .array([[21, "Tesco"], [22, "Café"], [23, "Somewhere else"]].map { .object(["key": .number(Double($0[0] as! Int)), "label": .string($0[1] as! String), "value": .string("1h")]) })
        let item = try XCTUnwrap(CmsCardBreakdown(try XCTUnwrap(parts.figures?.first), row: ["jobs": jobs, "details": .object(["lines": lines])], value: "3h", parameter: nil))
        XCTAssertEqual(item.lines.map { $0.marker?.icon }, ["cup.and.saucer.fill", nil, nil]); XCTAssertEqual(item.lines.map { $0.marker != nil }, [true, true, false])
        XCTAssertEqual(item.lines[0].marker?.images, [.source("logos", value: "tesco")]); XCTAssertEqual(item.markerGround, "color.paper"); XCTAssertTrue(item.hasMarkers)
        XCTAssertFalse(try XCTUnwrap(CmsCardBreakdown(try figure(), row: ["details": .object(["lines": lines])], value: "3h", parameter: nil)).hasMarkers)
    }

    /// Seven jobs and a note fitted in half of the smallest iPhone, and were cut off all the same: the total was under the fold (1 January 2027).
    func testLinesScrollOnlyWhereTheyDontFit() {
        XCTAssertNil(CmsCardBreakdown.room(for: 8, each: 29, screen: 812)); XCTAssertNil(CmsCardBreakdown.room(for: 7, each: 29, screen: 667))
        XCTAssertEqual(CmsCardBreakdown.room(for: 30, each: 29, screen: 812), 306); XCTAssertEqual(CmsCardBreakdown.room(for: 3, each: 120, screen: 500), 240, "never less than two lines")
    }

#if os(macOS)
    /// A note under the names takes the lines it needs, and the card is as tall as its words, asked as a pop-over asks: one was a third empty, its note cut
    /// short (1 January 2027).
    @MainActor func testTheCardIsAsTallAsItsWords() throws {
        func card(note: String?) throws -> CGFloat {
            let parts = CmsCardParts(["figures": .array([.object([
                "label": .string("Worked"), "value": .string("{h}"), "breakdownColumn": .string("details"),
                "breakdownMarkers": .object(["column": .string("jobs"), "keyColumn": .string("id"), "max": .number(20)])
            ])])])
            let keys = (1...7).map(Double.init)
            let lines: CmsJSON = .array(keys.map { .object(["key": .number($0), "label": .string("Harbour Kitchen"), "value": .string("66h 18m"), "secondary": .string("£2,023.64")]) })
            var details: [String: CmsJSON] = ["lines": lines, "secondary": .string("£5,185.29"), "caption": .string("December 2026")]
            details["note"] = note.map { .string($0) }
            let item = try XCTUnwrap(CmsCardBreakdown(try XCTUnwrap(parts.figures?.first), row: ["jobs": .array(keys.map { .object(["id": .number($0)]) }), "details": .object(details)], value: "90h 33m", parameter: nil))
            XCTAssertTrue(item.hasMarkers)
            let view = CmsBreakdownCard(item: item, accent: nil, theme: CmsPortalTheme(config: nil)) {}
            let words = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).height
            // What a pop-over goes by.
            XCTAssertEqual(NSHostingView(rootView: view).fittingSize.height, words, accuracy: 1)
            XCTAssertEqual(NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 358, height: 0)).height, words, accuracy: 1, "never squeezed")
            return words
        }
        let plain = try card(note: nil), one = try card(note: "3 jobs"), two = try card(note: "3 jobs with nothing this period, or none")
        XCTAssertEqual(one - plain, 25, accuracy: 4, "one line more, and its gap")
        XCTAssertEqual(two - one, 16, accuracy: 4, "and a second line of the note")
    }
#endif

    func testPlainFiguresRemainPlain() throws {
        let parts = CmsCardParts(["figures": .array([.object(["label": .string("Count"), "value": .string("{n}")])])])
        let field = try XCTUnwrap(parts.figures?.first)
        XCTAssertNil(field.breakdownColumn)
        XCTAssertNil(CmsCardBreakdown(field, row: [:], value: "1", parameter: nil))
    }
}
