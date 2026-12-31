import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

final class CmsCalendarReportTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.firstWeekday = 1
        return value
    }

    private func day(_ iso: String) throws -> Date { try XCTUnwrap(CmsDatePredicate.date(fromIso: iso)) }

    private func check(_ period: CmsReportPeriod, from: String, to: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let parameter = period.parameter
        guard case .range(let lower, let upper) =
                CmsParameterKinds.project(kind: "datePredicate", projection: "range", value: parameter) else {
            return XCTFail("Missing query bounds", file: file, line: line)
        }
        XCTAssertEqual(lower.objectValue?.string("value"), from, file: file, line: line)
        XCTAssertEqual(upper.objectValue?.string("value"), to, file: file, line: line)
        XCTAssertEqual(CmsChoiceList.period(of: parameter), period.mode.rawValue, file: file, line: line)
        XCTAssertEqual(CmsReportPeriod(parameter: parameter, calendar: period.calendar), period, file: file, line: line)
    }

    func testFoldingReportKeepsItsSidebarAndDoesNotDuplicateTheSummary() throws {
        let layout = """
        {"layout":"sidebar","variant":"left","slots":{
          "left":{"layout":"list","items":[{"id":"filters","type":"listSelector","props":{}}]},
          "main":{"layout":"list","frame":{"gap":"12px"},"items":[
            {"id":"dates","type":"simpleCalendar","frame":{"pin":"behind","overlap":48,"pinKeep":44},
             "props":{"view":"month","parameterId":"dates","periodReport":{"pinnedSummary":"total"}}},
            {"id":"add","type":"actionButton","props":{"placement":"floating"}},
            {"id":"s","slug":"total","type":"cards","props":{}},
            {"id":"rows","type":"agGrid","props":{}}]}}}
        """
        let blocks = try JSONDecoder().decode(CmsPageBlocks.self, from: Data(layout.utf8))
        var calendar = try XCTUnwrap(CmsLevers.pinnedBlock(blocks))
        let report = try XCTUnwrap(CmsPinnedReport(blocks: blocks, calendar: calendar))
        XCTAssertEqual(report.gap, 12)
        XCTAssertEqual(report.frame.pinUnder, "straight")
        XCTAssertEqual(report.frame.overlap, 48)
        XCTAssertEqual(report.summary.id, "s")
        XCTAssertEqual(Set(report.remaining.allBlocks().map(\.id)), ["filters", "dates", "add", "rows"])
        XCTAssertEqual(CmsLevers.floatingButton(report.remaining)?.id, "add")
        XCTAssertNil(CmsPinnedReport(blocks: report.remaining, calendar: calendar))
        calendar.props["periodReport"] = .object([:])
        XCTAssertNil(CmsPinnedReport(blocks: blocks, calendar: calendar))
    }

    func testOnlyAListOrSummaryDragFoldsTheCalendarAndOnlyTheTopRevealsIt() {
        let up = CGPoint(x: 5, y: -180)
        let down = CGPoint(x: 5, y: 200)
        XCTAssertEqual(CmsReportDrag.begin(velocity: up, folded: false, onHeader: false, atTop: true), .fold)
        XCTAssertEqual(CmsReportDrag.begin(velocity: up, folded: false, onHeader: true, atTop: true), .fold)
        XCTAssertEqual(CmsReportDrag.begin(velocity: down, folded: true, onHeader: true, atTop: false), .reveal)
        XCTAssertEqual(CmsReportDrag.begin(velocity: up, folded: false, onHeader: false, atTop: false), .fold)
        XCTAssertNil(CmsReportDrag.begin(velocity: up, folded: true, onHeader: false, atTop: true))
        XCTAssertNil(CmsReportDrag.begin(velocity: down, folded: true, onHeader: false, atTop: false))
        XCTAssertEqual(CmsReportDrag.begin(velocity: down, folded: true, onHeader: false, atTop: true), .reveal)
        XCTAssertNil(CmsReportDrag.begin(velocity: down, folded: false, onHeader: false, atTop: true))
        XCTAssertNil(CmsReportDrag.begin(velocity: CGPoint(x: -220, y: -42), folded: false, onHeader: false, atTop: true))
    }

    func testReportDragSettlesOnAFullGridOrTheHeadingAfterSlowAndFastSwipes() {
        XCTAssertEqual(CmsReportDrag.fold.progress(travel: -78, height: 312), 0.25)
        XCTAssertEqual(CmsReportDrag.reveal.progress(travel: 400, height: 312), 1)
        XCTAssertEqual(CmsReportDrag.fold.progress(travel: 52, height: 312), 0)
        XCTAssertFalse(CmsReportDrag.fold.completes(progress: 0.35, velocity: -400))
        XCTAssertTrue(CmsReportDrag.fold.completes(progress: 0.36, velocity: 0))
        XCTAssertTrue(CmsReportDrag.fold.completes(progress: 0.1, velocity: -500))
        XCTAssertFalse(CmsReportDrag.reveal.completes(progress: 0.1, velocity: -500))
        XCTAssertTrue(CmsReportDrag.reveal.completes(progress: 0.1, velocity: 500))
    }

    func testCalendarPagingDrivesTheListAndTotalsThroughTheSameParameter() throws {
        let month = CmsReportPeriod(.thisMonth, at: try day("2026-12-12"), calendar: calendar)
        check(month, from: "2026-12-01", to: "2027-01-01")
        check(month.moved(-1), from: "2026-11-01", to: "2026-12-01")
        XCTAssertEqual(month.moved(-1).moved(1), month)
        let cold = CmsReportPeriod(parameter: month.moved(-1).parameter, calendar: calendar,
                                   now: try day("2026-12-22"), resetRelative: true)
        XCTAssertEqual(cold, month)
        let old = CmsReportPeriod(.thisMonth, at: try day("2024-03-31"), calendar: calendar)
        check(old.moved(-1), from: "2024-02-01", to: "2024-03-01")
        check(old.moved(-2), from: "2024-01-01", to: "2024-02-01")
    }

    func testFixedRangeTodayCanKeepDatesInsideOrOutsideTheReport() throws {
        let options: [String: CmsJSON] = ["customRange": .object([
            "keepOnToday": .bool(true), "pickerStartsToday": .bool(true), "onDayTap": .string("add")
        ])]
        let now = try day("2026-12-14")
        let month = CmsReportPeriod(.thisMonth, at: now, calendar: calendar)
        for (start, end) in [("2026-12-08", "2026-12-18"), ("2026-12-02", "2026-12-11"),
                             ("2026-12-01", "2026-12-01"), ("2026-11-01", "2027-01-10")] {
            let fixed = CmsReportPeriod(.between, at: try day(start), through: try day(end), calendar: calendar)
            XCTAssertEqual(fixed.today(in: options, now: now), fixed)
            XCTAssertNil(fixed.pickerValue(in: options))
            XCTAssertEqual(fixed.customRange(in: options)?.string("onDayTap"), "add")
            XCTAssertEqual(fixed.today(in: [:], now: now), month)
            XCTAssertEqual(fixed.pickerValue(in: [:]), fixed.parameter)
        }
        for mode in [CmsReportPeriod.Mode.thisMonth, .thisWeek, .today, .thisYear] {
            let relative = CmsReportPeriod(mode, at: now, calendar: calendar)
            XCTAssertNil(relative.customRange(in: options))
            XCTAssertEqual(relative.moved(1).today(in: options, now: now), relative)
        }
    }

    func testDayChoiceOnlyPrefillsOneMatchingAvailableOption() throws {
        let config: [String: CmsJSON] = ["input": .string("pick"), "preferredColumn": .string("team"),
                                         "matchColumn": .string("group")]
        let choice = try XCTUnwrap(CmsDayChoice(config, summary: ["team": .number(1)]))
        let a = CmsFormChoice(value: "a", label: "A", row: ["group": .string("1")])
        let b = CmsFormChoice(value: "b", label: "B", row: ["group": .number(2)])
        let c = CmsFormChoice(value: "c", label: "C", row: ["group": .number(1)])
        XCTAssertEqual(choice.prompt(time: "start", options: [b, a]), .time("start", "a"))
        XCTAssertEqual(choice.prompt(time: "start", options: [a, c]), .menu("start", [a, c]))
        XCTAssertEqual(choice.prompt(time: "start", options: [b]), .menu("start", [b]))
        XCTAssertEqual(choice.prompt(time: "start", options: []), .time("start", nil))
        XCTAssertNil(CmsDayChoice([:], summary: nil))
    }

    func testWeekStartsOnConfiguredDayAndCrossesMonths() throws {
        let date = try day("2026-12-12")
        let sunday = CmsReportPeriod(.thisWeek, at: date, calendar: calendar)
        check(sunday, from: "2026-12-06", to: "2026-12-13")
        check(sunday.moved(-1), from: "2026-11-29", to: "2026-12-06")
        var monday = calendar
        monday.firstWeekday = 2
        let value = CmsChoiceList.parameterValue("thisWeek")
        let period = CmsReportPeriod(parameter: value, calendar: monday, now: date)
        check(period, from: "2026-12-07", to: "2026-12-14")
        XCTAssertEqual(period.display, .days)
        XCTAssertEqual(CmsChoiceList.period(of: value), "thisWeek")
    }

    func testYearAndDayChangeByTheirOwnUnits() throws {
        let date = try day("2024-02-29")
        let year = CmsReportPeriod(.thisYear, at: date, calendar: calendar)
        check(year, from: "2024-01-01", to: "2025-01-01")
        XCTAssertEqual(year.display, .months)
        XCTAssertEqual(year.dayCount, 366)
        check(year.moved(1), from: "2025-01-01", to: "2026-01-01")
        let single = CmsReportPeriod(.today, at: date, calendar: calendar)
        XCTAssertEqual(single.display, .date)
        check(single, from: "2024-02-29", to: "2024-03-01")
        check(single.moved(1), from: "2024-03-01", to: "2024-03-02")
    }

    func testASitesOwnPeriodsAreShownAsMonthsAreAndSteppedThroughInOrder() throws {
        XCTAssertNil(CmsReportCycles(nil))
        XCTAssertNil(CmsReportCycles(.object(["start": .string("from")])), "no query to read")
        let cycles = try XCTUnwrap(CmsReportCycles(.object(["query": .string("records_cycles"), "start": .string("from"), "end": .string("last"), "current": .string("now")])))
        func row(_ from: String, _ last: String, now: Bool? = nil) -> [String: CmsJSON] {
            var row: [String: CmsJSON] = ["from": .string(from), "last": .string(last)]
            if let now { row["now"] = .bool(now) }
            return row
        }
        let list = cycles.list([row("2027-01-21", "2027-02-20"), row("2026-12-21", "2027-01-20", now: true), row("2026-11-21", "2026-12-20", now: false),
                                row("soon", "2027-03-20"), row("2027-03-21", "2027-03-01")])
        XCTAssertEqual(list.map(\.first), ["2026-11-21", "2026-12-21", "2027-01-21"], "in the order of time, less what is no period")
        XCTAssertEqual(CmsReportCycles.underWay(list)?.first, "2026-12-21")
        XCTAssertEqual(CmsReportCycles.underWay(Array(list.prefix(1)))?.first, "2026-11-21", "none is under way: the last")
        XCTAssertNil(CmsReportCycles.underWay([]))
        XCTAssertEqual(CmsReportCycles.beside("2026-12-21", 1, in: list)?.first, "2027-01-21")
        XCTAssertEqual(CmsReportCycles.beside("2026-12-21", -1, in: list)?.first, "2026-11-21")
        XCTAssertNil(CmsReportCycles.beside("2027-01-21", 1, in: list), "they end")
        XCTAssertNil(CmsReportCycles.beside("2025-01-01", 1, in: list), "another job's")

        // What the menu writes is what the calendar reads, and what it writes back changes nothing.
        let now = try XCTUnwrap(CmsReportCycles.underWay(list)), period = CmsReportPeriod(parameter: now.parameter, calendar: calendar)
        XCTAssertTrue(period.isCycle)
        XCTAssertEqual(period.parameter, now.parameter)
        XCTAssertEqual(CmsChoiceList.period(of: now.parameter), CmsReportCycles.period, "so that no range is marked in the menu")
        XCTAssertEqual(period.title, "21 December 2026 - 20 January 2027")
        XCTAssertEqual(period.weeks.flatMap { $0 }.filter { (period.first...period.last).contains($0) }.count, 31)
        XCTAssertNil(period.customRange(in: ["customRange": .object([:])]), "it has the month's look and not a range's")
        XCTAssertNotNil(CmsReportPeriod(.between, at: period.first, through: period.last, calendar: calendar).customRange(in: ["customRange": .object([:])]))
        let week = CmsReportPeriod(parameter: CmsReportCycles.One(first: "2026-12-20", last: "2026-12-26", isCurrent: true).parameter, calendar: calendar)
        XCTAssertEqual(week.display, .grid, "a week's pay is on the calendar as a month's is")
        XCTAssertEqual(CmsReportPeriod(parameter: now.parameter, calendar: calendar, now: period.first, resetRelative: true).mode, .thisMonth, "a fresh start is on the month")
    }

    func testCustomRangesAreInclusiveAndNeverPage() throws {
        let start = try day("2026-11-29")
        let cases: [(Int, CmsReportPeriod.Display)] = [(1, .days), (7, .days), (8, .grid), (39, .grid), (40, .months)]
        for (count, expected) in cases {
            let end = try XCTUnwrap(calendar.date(byAdding: .day, value: count - 1, to: start))
            let range = CmsReportPeriod(.between, at: end, through: start, calendar: calendar)
            XCTAssertEqual(range.dayCount, count)
            XCTAssertEqual(range.display, expected)
            XCTAssertEqual(range.moved(1), range)
            XCTAssertEqual(CmsReportPeriod(parameter: range.parameter, calendar: calendar, resetRelative: true), range)
            if expected == .grid {
                let visible = range.weeks.flatMap { $0 }.filter { (start...end).contains($0) }
                XCTAssertEqual(visible.count, count)
                XCTAssertEqual(visible.last, end)
            }
        }
        let custom = CmsReportPeriod(.between, at: start, through: try day("2026-12-03"), calendar: calendar)
        check(custom, from: "2026-11-29", to: "2026-12-04")
    }

    func testSeriesKeepDistinctValuesAndLabelsInTheSameDayOrMonth() throws {
        let config: [String: CmsJSON] = [
            "column": .string("team"), "filterParam": .string("groups"),
            "items": .array([
                .object(["value": .string("a"), "label": .string("Team A")]),
                .object(["value": .string("b"), "label": .string("Team B")]),
                .object(["value": .string("c"), "label": .string("Team C")])
            ])
        ]
        let rows: [[String: CmsJSON]] = [
            ["day": .string("2026-12-14"), "team": .string("a"), "hours": .number(1)],
            ["day": .string("2026-12-14"), "team": .string("a"), "hours": .string("3")],
            ["day": .string("2026-12-14"), "team": .string("b"), "hours": .number(5)],
            ["day": .string("2026-12-14"), "team": .string("c"), "hours": .number(2)],
            ["day": .string("2026-12-15"), "team": .string("b"), "hours": .number(3)],
            ["day": .string("2026-12-16"), "hours": .null]
        ]
        let start = try day("2026-12-14")
        let week = CmsReportPeriod(.thisWeek, at: start, calendar: calendar)
        let all = try XCTUnwrap(CmsReportPeriod.Series(config, params: [:]))
        let data = week.buckets(rows: rows, dateColumn: "day", valueColumn: "hours", series: all)
        XCTAssertEqual(data[0].values, [0, 0, 0])
        XCTAssertEqual(data[1].values, [4, 5, 2])
        XCTAssertEqual(data[2].values, [0, 3, 0])
        XCTAssertEqual(data[3].value, 0)
        XCTAssertEqual(data[1].description(series: all.items), "\(data[1].label) Team A 4, Team B 5, Team C 2")
        XCTAssertEqual(data[2].description(series: all.items), "\(data[2].label) Team B 3")

        let selected = try XCTUnwrap(CmsReportPeriod.Series(config, params: [
            "groups": CmsParameterKinds.typedMultiParam(["c", "a"], type: "string")
        ]))
        let filtered = week.buckets(rows: rows, dateColumn: "day", valueColumn: "hours", series: selected)
        XCTAssertEqual(filtered[1].values, [4, 2])
        XCTAssertEqual(filtered[2].values, [0, 0])
        let year = CmsReportPeriod(.thisYear, at: start, calendar: calendar)
        // A month's bar is split the same way when the report gives it a series of its own, and is one bar when it doesn't.
        let december = try XCTUnwrap(year.buckets(rows: rows, dateColumn: "day", valueColumn: "hours", series: all).last)
        XCTAssertEqual(december.values, [4, 8, 2])
        XCTAssertEqual(december.description(series: all.items), "\(december.label) Team A 4, Team B 8, Team C 2")
        XCTAssertEqual(year.buckets(rows: rows, dateColumn: "day", valueColumn: "hours").last?.values, [14])
    }

    /// `todayIcon: "none"` leaves out the way back to today, and with nothing else over the period's name its row goes too.
    @MainActor func testAReportWithNothingOverItsPeriod() throws {
        func bare(_ report: String, _ props: String = "{}") throws -> Bool {
            let read = { (text: String) in try XCTUnwrap(JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)).objectValue) }
            return CmsSimpleCalendarBlockView.isBare(try read(report), try read(props))
        }
        XCTAssertTrue(try bare(#"{"todayIcon":"none"}"#))
        XCTAssertTrue(try bare(#"{"todayIcon":"none"}"#, #"{"headerActions":[]}"#))
        XCTAssertFalse(try bare("{}"))
        XCTAssertFalse(try bare(#"{"todayIcon":"date"}"#))
        XCTAssertFalse(try bare(#"{"todayIcon":"none","key":{"title":"Key","groups":[]}}"#))
        XCTAssertFalse(try bare(#"{"todayIcon":"none","titleQuery":"jobs","titleColumn":"name"}"#))
        XCTAssertFalse(try bare(#"{"todayIcon":"none"}"#, #"{"headerSelection":{"querySlug":"jobs","labelColumn":"name"}}"#))
        XCTAssertFalse(try bare(#"{"todayIcon":"none"}"#, #"{"headerActions":[{"icon":"menu","label":"Menu","actionType":"openSidebar"}]}"#))
    }

    func testInvalidSeriesConfigFallsBackToOrdinaryTotals() {
        let item: CmsJSON = .object(["value": .string("a")])
        XCTAssertNil(CmsReportPeriod.Series(["items": .array([item])], params: [:]))
        XCTAssertNil(CmsReportPeriod.Series(["column": .string("team"), "items": .array([item, item])], params: [:]))
    }

    func testChartFiltersRowsAndIncludesEmptyDaysAndMonths() throws {
        let rows: [[String: CmsJSON]] = [
            ["day": .string("2026-11-29"), "hours": .number(4)],
            ["day": .string("2026-11-29"), "hours": .string("1.5")],
            ["day": .string("2026-12-05"), "hours": .number(3)],
            ["day": .string("2026-12-06"), "hours": .number(8)],
            ["day": .string("2026-12-04"), "hours": .null],
            ["day": .string("2027-01-01"), "hours": .number(1)]
        ]
        let date = try day("2026-12-02")
        let week = CmsReportPeriod(.thisWeek, at: date, calendar: calendar)
        let result = week.buckets(rows: rows, dateColumn: "day", valueColumn: "hours")
        XCTAssertEqual(result.map(\.value), [5.5, 0, 0, 0, 0, 0, 3])
        let year = CmsReportPeriod(.thisYear, at: date, calendar: calendar)
        let byMonth = year.buckets(rows: rows, dateColumn: "day", valueColumn: "hours")
        XCTAssertEqual(byMonth.count, 12)
        XCTAssertEqual(byMonth.map(\.value).suffix(2), [5.5, 11])
    }
}
