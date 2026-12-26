import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// A day-of-month grid over the dates of a period, the number changed a step at a time, and a track with
/// nothing left to ask: what an overtime cut-off is chosen with.
final class CmsDayOfMonthGridTests: XCTestCase {
    private func inputs(_ json: String) throws -> [CmsActionInputDef] {
        try JSONDecoder().decode([CmsActionInputDef].self, from: Data(json.utf8))
    }

    func testThePeriodsDatesLeadToTheDayThatCantBeChosen() throws {
        let dates = try XCTUnwrap(CmsDayGridDates(from: .string("2026-11-29"), until: .string("2026-12-28")))
        XCTAssertEqual(dates.days.count, 29)
        XCTAssertEqual(dates.days.first?.number, "29")
        XCTAssertEqual(dates.days.last?.id, "2026-12-27")
        XCTAssertEqual(dates.last.number, "28")
        // 29 November 2026 is a Sunday: last in a week from Monday, first in one from Sunday.
        XCTAssertEqual(dates.blanks(firstWeekday: 2), 6)
        XCTAssertEqual(dates.blanks(firstWeekday: 1), 0)
        let british = Locale(identifier: "en_GB")
        XCTAssertEqual(dates.title(locale: british), "November – December 2026")
        XCTAssertEqual(CmsDayGridDates.spoken(dates.days[1], locale: british), "30 November")
    }

    /// The dates the web shows for the same range, from the table both read.
    func testDatesFromTheSharedTable() throws {
        let table = try RepositoryFixtures.sharedTable("cmsDateSets.cases.json", from: #filePath)
        let cases = try XCTUnwrap(table["grid"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = try XCTUnwrap(c["name"] as? String)
            let dates = CmsDayGridDates(from: (c["from"] as? String).map(CmsJSON.string), until: (c["until"] as? String).map(CmsJSON.string))
            guard let expected = c["expect"] as? [String: Any] else {
                XCTAssertNil(dates, name)
                continue
            }
            let shown = try XCTUnwrap(dates, name)
            XCTAssertEqual(shown.days.count, expected["count"] as? Int, name)
            XCTAssertEqual(shown.days.first?.id, expected["first"] as? String, name)
            XCTAssertEqual(shown.days.last?.id, expected["last"] as? String, name)
            XCTAssertEqual(shown.last.id, expected["leadsTo"] as? String, name)
            XCTAssertEqual(shown.blanks(firstWeekday: 2), expected["blanks"] as? Int, name)
            XCTAssertEqual(shown.title(locale: Locale(identifier: "en_GB")), expected["title"] as? String, name)
        }
        XCTAssertNil(CmsDayGridDates(from: nil, until: .string("2026-12-28")))
    }

    func testAFormsDayGridTakesItsRangeAndKeepsItsOtherChoices() throws {
        let field = try inputs("""
        [{"name":"on","type":"string","choiceStyle":"dayOfMonthGrid","required":true,
          "dayRange":{"from":"first","until":"payday","legend":"Cut-off"},
          "options":{"strict":false,"choices":[{"value":"lwd","label":"Last working day"}]}}]
        """)[0]
        XCTAssertEqual(field.dayRange, CmsDayRange(from: "first", until: "payday", legend: "Cut-off"))
        XCTAssertEqual(CmsActionForm.control(for: field), .choice)
        for value in ["20", "lwd"] {
            let checked = CmsActionForm.validate([field], draft: ["on": .text(value)])
            XCTAssertTrue(checked.ready, value)
            XCTAssertEqual(checked.values["on"], .string(value))
        }
        XCTAssertEqual(CmsActionForm.validate([field], draft: ["on": .text("")]).missing, ["on"])
    }

    func testAStepperCountsBetweenItsOwnBoundsAndTheRecords() throws {
        let fields = try inputs("""
        [{"name":"least","type":"integer","hidden":true},{"name":"most","type":"integer","hidden":true},
         {"name":"days","type":"integer","look":"stepper","validation":{"min":0,"max":30},"minFrom":"least","maxFrom":"most"},
         {"name":"people","type":"integer","look":"stepper","validation":{"min":1}}]
        """)
        let known: [String: CmsJSON] = ["least": .number(8), "most": .number(38)]
        XCTAssertEqual(CmsActionForm.stepperBounds(fields[2], inputs: fields, values: known).least, 8)
        // The tighter of the two.
        XCTAssertEqual(CmsActionForm.stepperBounds(fields[2], inputs: fields, values: known).most, 30)
        XCTAssertEqual(CmsActionForm.stepperBounds(fields[2], inputs: fields, values: ["least": .string("8")]).least, 8)
        // While the record's least isn't known, nothing is written for the person.
        XCTAssertNil(CmsActionForm.stepperBounds(fields[2], inputs: fields, values: [:]).least)
        XCTAssertEqual(CmsActionForm.stepperBounds(fields[3], inputs: fields, values: [:]).least, 1)
        XCTAssertNil(CmsActionForm.stepperBounds(fields[3], inputs: fields, values: [:]).most)
    }

    func testATrackWithOneChoiceLeftAsksNothing() throws {
        let field = try inputs("""
        [{"name":"how","type":"string","choiceStyle":"segmented","look":"track","required":true,
          "options":{"strict":true,"choices":[{"value":"date","label":"By date"},{"value":"days","label":"By days"}]},
          "conditional":{"on":"kinds","cases":[{"in":["days"],"options":{"strict":true,"choices":[{"value":"days","label":"By days"}]}}]}}]
        """)[0]
        XCTAssertFalse(CmsActionForm.asksNothing(field, ["kinds": .string("date")]))
        XCTAssertTrue(CmsActionForm.asksNothing(field, ["kinds": .string("days")]))
        var plain = field
        plain.look = nil
        XCTAssertFalse(CmsActionForm.asksNothing(plain, ["kinds": .string("days")]))
    }
}
