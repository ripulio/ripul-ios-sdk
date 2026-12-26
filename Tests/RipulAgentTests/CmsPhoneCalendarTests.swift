import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulLiveStream
@testable import RipulCmsCore

/// `phoneCalendar` on a list input: which events are offered, how they are grouped and found, and what the form is given.
final class CmsPhoneCalendarTests: XCTestCase {
    private var london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()
    private func at(_ text: String) -> Date {
        let p = text.split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
        return london.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4]))!
    }
    private func event(_ id: String, _ title: String, _ start: String, _ end: String, _ place: String? = nil, _ calendar: String = "Home") -> CmsCalendarEvent {
        .init(id: id, title: title, start: at(start), end: at(end), place: place, calendar: calendar)
    }

    func testTheDaysTakeInTheLastOneWhole() throws {
        let range = try XCTUnwrap(CmsPhoneCalendar.range("2026-12-24", "2027-01-01", calendar: london))
        XCTAssertEqual([range.from, range.to], [at("2026-12-24T00:00"), at("2027-01-02T00:00")])
        // The day the clocks go back is an hour longer
        let autumn = try XCTUnwrap(CmsPhoneCalendar.range("2026-10-25", "2026-10-25", calendar: london))
        XCTAssertEqual(autumn.to.timeIntervalSince(autumn.from), 25 * 3600)
        XCTAssertNil(CmsPhoneCalendar.range("2026-12-24", "2026-12-23", calendar: london), "the wrong way round")
        for missing in [nil, "", "soon"] as [String?] { XCTAssertNil(CmsPhoneCalendar.range(missing, "2026-12-24", calendar: london)) }
    }

    func testEventsAreGroupedByDayAndFoundByAnyOfTheirWords() {
        let events = [event("c", "Late shift", "2026-12-25T22:00", "2026-12-26T06:00", "Café Nero"), event("a", "Dentist", "2026-12-24T09:00", "2026-12-24T09:30"),
                      event("b", "Bar shift", "2026-12-24T08:00", "2026-12-24T12:00", nil, "Work")]
        func ids(_ search: String) -> [[String]] { CmsPhoneCalendar.days(events, matching: search, calendar: london).map { $0.events.map(\.id) } }
        XCTAssertEqual(ids(""), [["b", "a"], ["c"]])
        XCTAssertEqual(ids("  SHIFT "), [["b"], ["c"]])
        XCTAssertEqual(ids("cafe shift"), [["c"]], "every word, in any order, with or without its accent")
        XCTAssertEqual(ids("work"), [["b"]], "the calendar it is in")
        XCTAssertEqual(ids("holiday"), [])
        XCTAssertEqual(CmsPhoneCalendar.days(events, calendar: london).map(\.id), ["2026-12-24", "2026-12-25"])
    }

    func testAPickedEventSaysItsDayAndTimesAsTheClockDid() {
        let item = CmsPhoneCalendar.item(event("c", "Late shift", "2026-12-25T22:00", "2026-12-26T06:00", nil, "Work"), calendar: london)
        XCTAssertEqual(item, ["id": .string("c"), "title": .string("Late shift"), "place": .null, "calendar": .string("Work"),
                              "day": .string("2026-12-25"), "start": .string("22:00"), "end_day": .string("2026-12-26"), "end": .string("06:00")])
    }

    func testWhatTheSiteHasAlreadyIsKnownByItsTimes() {
        let events = [event("a", "Early", "2026-12-24T08:00", "2026-12-24T12:00"), event("b", "Same day", "2026-12-24T08:00", "2026-12-24T12:30"),
                      event("c", "Summer", "2026-07-01T09:00", "2026-07-01T17:00")]
        let rows: [[String: CmsJSON]] = [
            ["from_at": .string("2026-12-24T08:00:00"), "to_at": .string("2026-12-24T12:00"), "job": .string("Tesco"), "status": .string("Worked")],
            // The same morning in summer, as two servers write it
            ["from_at": .string("2026-07-01T08:00:00Z"), "to_at": .string("2026-07-01T17:00:00.000+01:00"), "job": .string("Bar"), "status": .string("Scheduled")],
            ["from_at": .null, "to_at": .string("2026-12-24T12:30"), "job": .string("Still open")]]
        var spec = CmsPhoneCalendarSpec(from: "from", to: "to", known: .init(querySlug: "entries", start: "from_at", end: "to_at", label: "{status} in {job}"))
        XCTAssertEqual(CmsPhoneCalendar.closed(events, rows: rows, spec: spec, calendar: london),
                       ["a": .init(why: "Worked in Tesco", known: true), "c": .init(why: "Scheduled in Bar", known: true)])
        spec.known = .init(querySlug: "entries")
        XCTAssertEqual(CmsPhoneCalendar.closed(events, rows: rows, spec: spec, calendar: london), [:], "other columns")
    }

    /// A worked shift is often put right afterwards: started five past, ended late.
    func testAnEventSentFromThisPhoneIsStillKnownOnceItsTimesArePutRight() async {
        let events = [event("work", "Work", "2026-12-24T09:00", "2026-12-24T17:00"), event("dentist", "Dentist", "2026-12-24T10:00", "2026-12-24T10:30"),
                      event("gone", "Work", "2026-12-26T09:00", "2026-12-26T17:00")]
        let rows: [[String: CmsJSON]] = [["start": .string("2026-12-24T09:05"), "end": .string("2026-12-24T17:20"), "job": .string("Tesco")]]
        let spec = CmsPhoneCalendarSpec(from: "from", to: "to", known: .init(querySlug: "entries", label: "In {job}"))
        XCTAssertEqual(CmsPhoneCalendar.closed(events, rows: rows, spec: spec, calendar: london), [:], "somebody else's phone can't tell")
        XCTAssertEqual(CmsPhoneCalendar.closed(events, rows: rows, sent: ["work", "gone"], spec: spec, calendar: london),
                       ["work": .init(why: "In Tesco", known: true)], "one deleted from the site can be sent again")

        let name = "CmsPhoneCalendarTests", store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let sent = CmsSentEvents(store), now = at("2026-12-24T12:00")
        await sent.add([["id": .string("work"), "day": .string("2026-12-24")], ["id": .string("old"), "day": .string("2025-01-01")]], site: "one", now: now)
        await sent.add([["id": .string("late"), "day": .string("2026-12-28")]], site: "one", now: now)
        let mine = await sent.ids("one"), others = await sent.ids("two")
        XCTAssertEqual([mine, others], [["work", "late"], []], "by site, and not for ever")
    }

    func testAnEventThatIsTooLongSaysSo() {
        let events = [event("night", "Night", "2026-12-24T22:00", "2026-12-25T06:00"), event("day", "A day and night", "2026-12-24T08:00", "2026-12-25T08:00"),
                      event("trip", "Festival", "2026-12-24T18:00", "2026-12-26T12:00")]
        XCTAssertEqual(CmsPhoneCalendar.closed(events, spec: .init(from: "a", to: "b", maxHours: 24), calendar: london), ["trip": .init(why: "Longer than 24 hours", known: false)])
        XCTAssertEqual(CmsPhoneCalendar.closed(events, spec: .init(from: "a", to: "b"), calendar: london), [:])
    }

    func testAFormReadsTheSetting() throws {
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"{"name":"events","type":"list","phoneCalendar":{"from":"first","to":"last","known":{"querySlug":"entries"}}}"#.utf8))
        XCTAssertEqual(input.phoneCalendar, .init(from: "first", to: "last", known: .init(querySlug: "entries")))
    }

    /// What stands over the list, as people count: the events on show, and how many the site has already.
    func testTheCountSaysHowManyAreAddedAlready() {
        XCTAssertEqual(CmsPhoneCalendar.count(1, added: 0, hidden: false), "1 event")
        XCTAssertEqual(CmsPhoneCalendar.count(3, added: 3, hidden: false), "3 events · 3 added")
        XCTAssertEqual(CmsPhoneCalendar.count(55, added: 3, hidden: true), "55 events · 3 added, hidden")
        XCTAssertEqual(CmsPhoneCalendar.count(0, added: 0, hidden: false), "0 events")
    }

}
