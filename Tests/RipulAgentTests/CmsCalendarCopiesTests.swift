import Combine
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulCmsCore

/// Things of a person's own on the site, copied into their calendar (docs/architecture/cmsCalendarCopies.md).
final class CmsCalendarCopiesTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-25T12:00:00Z")!
    private static let events: CmsJSON = .object(["id": .string("events"), "query": .string("my_events"), "title": .string("{title}"), "from": .string("starts_at"),
                                                  "to": .string("ends_at"), "notes": .string("{detail}"), "back": .number(30)])
    private func row(_ id: String, _ start: String, _ title: String = "Fitting", hours: Double = 1) -> CmsApiRow {
        let from = ISO8601DateFormatter().date(from: start)!
        return ["id": .string(id), "title": .string(title), "starts_at": .string(start), "ends_at": .string(ISO8601DateFormatter().string(from: from.addingTimeInterval(hours * 3600))), "detail": .null]
    }
    private func says(_ rows: CmsApiRow...) -> [String: CmsCalendarCopy] { CmsCalendarCopies(Self.events)!.says(rows) }

    func testARowIsReadInTheSitesWordsAndOneWithNoTimesHasNoCopy() throws {
        let kind = try XCTUnwrap(CmsCalendarCopies(Self.events))
        XCTAssertEqual([kind.id, kind.key], ["events", "id"])
        let copies = kind.says([row("1", "2026-12-28T09:00:00Z"), row("2", "2026-12-28T09:00:00Z", " "), row("3", "2026-12-28T09:00:00Z", hours: 0), row("1", "2026-12-29T09:00:00Z")])
        XCTAssertEqual(Array(copies.keys), ["1"])
        XCTAssertEqual(copies["1"], .init(title: "Fitting", start: now.addingTimeInterval(69 * 3600), end: now.addingTimeInterval(70 * 3600)))
        for missing in ["query", "title", "from", "to"] {
            guard case .object(var site) = Self.events else { return XCTFail() }
            site[missing] = .string("")
            XCTAssertNil(CmsCalendarCopies(.object(site)), missing)
        }
    }

    func testTurnedOnOnlyWhatIsNewFromThenOnIsCopied() {
        var book = CmsCalendarBook()
        XCTAssertFalse(book.isUsed)
        book.turn(on: true)
        XCTAssertTrue(book.isUsed)
        XCTAssertEqual(book.plan(says(row("old", "2026-12-28T09:00:00Z"))), [], "it was there before")
        let both = says(row("old", "2026-12-28T09:00:00Z"), row("new", "2026-12-29T09:00:00Z"))
        let todo = book.plan(both)
        XCTAssertEqual(todo, [.init(key: "new", event: nil, said: nil, says: both["new"])])
        XCTAssertEqual(book.plan(both), todo, "until it is there")
        book.settle(todo, ["new": .there("E1")], now: now)
        XCTAssertEqual(book.plan(both), [])
        // Off again, what is copied goes on following the site, and a newer one isn't.
        book.turn(on: false)
        let moved = says(row("new", "2026-12-30T09:00:00Z"), row("newer", "2026-12-31T09:00:00Z"))
        XCTAssertEqual(book.plan(moved), [.init(key: "new", event: "E1", said: both["new"], says: moved["new"])])
    }

    func testWhatWasChosenInAFormHolds() {
        var book = CmsCalendarBook()
        book.choose("a", true)
        XCTAssertTrue(book.wants("a"))
        XCTAssertFalse(book.wants("b"))
        let rows = says(row("a", "2026-12-28T09:00:00Z")), todo = book.plan(rows)
        XCTAssertEqual(todo.map(\.again), [true])
        book.settle(todo, ["a": .there("E1")], now: now)
        // Off for this one: its copy is taken out.
        book.choose("a", false)
        let out = book.plan(rows)
        XCTAssertEqual(out, [.init(key: "a", event: "E1", said: rows["a"], says: nil)])
        book.settle(out, ["a": .gone], now: now)
        XCTAssertEqual(book.plan(rows), [])
        XCTAssertFalse(book.isUsed)
    }

    func testOneThePersonTookOutThemselvesStaysOutUntilTheyAskAgain() {
        var book = CmsCalendarBook()
        book.choose("a", true)
        var rows = says(row("a", "2026-12-28T09:00:00Z"))
        book.settle(book.plan(rows), ["a": .there("E1")], now: now)
        rows = says(row("a", "2026-12-28T10:00:00Z"))
        let todo = book.plan(rows)
        XCTAssertEqual(todo.map(\.again), [false], "it isn't made again on its own")
        book.settle(todo, ["a": .gone], now: now)
        XCTAssertFalse(book.wants("a"))
        XCTAssertEqual(book.plan(rows), [])
        book.choose("a", true)
        XCTAssertEqual(book.plan(rows).map(\.again), [true])
    }

    func testACopyWhoseRowIsGoneIsTakenOutAndComesBackWithIt() {
        var book = CmsCalendarBook()
        for key in ["soon", "lately", "long ago"] { book.choose(key, true) }
        let rows = says(row("soon", "2026-12-28T09:00:00Z"), row("lately", "2026-12-20T09:00:00Z"), row("long ago", "2026-10-20T09:00:00Z"))
        book.settle(book.plan(rows), ["soon": .there("1"), "lately": .there("2"), "long ago": .there("3")], now: now)
        XCTAssertEqual(book.missing(rows, back: 30, now: now), [])
        // The rows go back 30 days, so nothing is said of one before that.
        let gone = book.missing([:], back: 30, now: now)
        XCTAssertEqual(gone, ["soon", "lately"])
        XCTAssertEqual(book.plan([:]), [], "not before it has been looked at again")
        let out = book.plan([:], gone: ["soon"])
        XCTAssertEqual(out.map(\.event), ["1"])
        book.settle(out, ["soon": .gone], now: now)
        // An answer that had left it out by mistake
        XCTAssertEqual(book.plan(rows).map(\.key), ["soon"])
    }

    func testSomebodyElsesRowsSayNothingOfTheLastPersonsCopies() {
        var book = CmsCalendarBook()
        book.choose("a", true)
        let mine = says(row("a", "2026-12-28T09:00:00Z"))
        book.settle(book.plan(mine), ["a": .there("1")], now: now)
        book.leave()
        XCTAssertEqual(book.missing(says(row("b", "2026-12-28T09:00:00Z")), back: 30, now: now), [])
        XCTAssertEqual(book.plan(mine), [], "back again, it is known")
        XCTAssertEqual(book.missing([:], back: 30, now: now), ["a"])
    }

    func testRefusedIsTriedAgainAndLongOverIsForgotten() {
        var book = CmsCalendarBook()
        for key in ["a", "old"] { book.choose(key, true) }
        let rows = says(row("a", "2026-12-28T09:00:00Z"), row("old", "2025-10-01T09:00:00Z")), todo = book.plan(rows)
        book.settle(todo, ["a": .refused, "old": .there("9")], now: now)
        XCTAssertEqual(book.plan(says(row("a", "2026-12-28T09:00:00Z"))).map(\.key), ["a"])
        XCTAssertNil(book.entries["old"])
    }

    func testTheBookIsKeptByKindAndLeftForEveryKind() async throws {
        let name = "calendar-copies-\(UUID().uuidString)", store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let keeper = CmsCalendarCopyKeeper(store)
        await keeper.change("cms_1", "events") { $0.choose("a", true) }
        await keeper.change("cms_1", "classes") { $0.turn(on: true) }
        await keeper.leave()
        let again = CmsCalendarCopyKeeper(store), events = await again.book("cms_1", "events"), classes = await again.book("cms_1", "classes")
        XCTAssertEqual(events.entries["a"]?.wanted, true)
        XCTAssertEqual(events.entries["a"]?.theirs, false)
        XCTAssertTrue(classes.on)
        let other = await again.book("cms_2", "events")
        XCTAssertFalse(other.isUsed)
    }

    func testTheSettingsAreReadFromTheSiteAndAFormsSwitchFromItsInput() throws {
        let config = try JSONDecoder().decode(CmsPortalConfig.self, from: Data(#"{"calendarCopies":[{"query":"q","title":"{t}","from":"a","to":"b"}]}"#.utf8))
        XCTAssertEqual(CmsCalendarCopies.list(config.calendarCopies).map(\.id), ["q"])
        XCTAssertTrue(CmsPortalConfig.read.contains("calendarCopies"))
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"{"name":"copy","type":"boolean","calendarCopy":{"copies":"events","key":"uuid"}}"#.utf8))
        XCTAssertEqual(input.calendarCopy, .init(copies: "events", key: "uuid"))
    }
}
