@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore
import XCTest

/// `portalConfig.reminders`: a notification before something of a person's own.
final class CmsTimeReminderTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-25T12:00:00Z")!
    private func site(_ more: [String: CmsJSON] = [:]) -> CmsJSON {
        .object(["query": .string("my_events"), "at": .string("remind_at"), "title": .string("{title}"), "body": .string("Starts at {time}"),
                 "open": .object(["page": .string("diary"), "params": .object(["day": .string("{day}")])])].merging(more) { _, new in new })
    }
    private func row(_ id: String, _ at: String?, _ title: String = "Fitting") -> [String: CmsJSON] {
        ["id": .string(id), "remind_at": at.map(CmsJSON.string) ?? .null, "title": .string(title), "time": .string("09:00"), "day": .string("2026-12-28")]
    }

    func testOnlyWhatIsStillToComeIsSaidSoonestFirstInTheRowsOwnWords() throws {
        let reminder = try XCTUnwrap(CmsTimeReminder(site()))
        let notes = reminder.notes([row("late", "2026-12-29T08:30:00Z"), row("soon", "2026-12-26T08:30:00.000Z", "Dentist"), row("past", "2026-12-25T11:59:00Z"), row("none", nil),
                                    row("bad", "tomorrow"), row("blank", "2026-12-27T08:30:00Z", " ")], now: now)
        XCTAssertEqual(notes.map(\.id), ["my_events/soon", "my_events/late"])
        XCTAssertEqual(notes.map(\.title), ["Dentist", "Fitting"])
        XCTAssertEqual(notes.first?.body, "Starts at 09:00")
        XCTAssertEqual(notes.first?.at, now.addingTimeInterval(20.5 * 3600))
        XCTAssertEqual(notes.first?.link, CmsWidgetLink(reminder.open, from: row("soon", nil)))
        XCTAssertNotNil(notes.first?.link)
    }

    func testARowIsSaidOnceAndKeepsItsNameWhenItMoves() throws {
        let reminder = try XCTUnwrap(CmsTimeReminder(site(["id": .string("events")])))
        let before = reminder.notes([row("7", "2026-12-26T08:30:00Z"), row("7", "2026-12-27T08:30:00Z")], now: now)
        let after = reminder.notes([row("7", "2026-12-28T08:30:00Z")], now: now)
        XCTAssertEqual(before.map(\.id), ["events/7"])
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        XCTAssertNotEqual(after.first?.at, before.first?.at)
    }

    func testASiteThatSaysTooLittleHasNone() {
        for missing in ["query", "at", "title"] { XCTAssertNil(CmsTimeReminder(site([missing: .string("")])), missing) }
        XCTAssertEqual(CmsTimeReminder.list(.array([site(), site(), site(["id": .string("other")]), .null])).map(\.id), ["my_events", "other"])
        XCTAssertEqual(CmsTimeReminder.list(.null), [])
    }

    func testTheSettingIsReadFromTheSiteAndKeptWithItsCopy() throws {
        let config = try JSONDecoder().decode(CmsPortalConfig.self, from: Data(#"{"reminders":[{"query":"my_events","at":"remind_at","title":"{title}"}]}"#.utf8))
        XCTAssertEqual(CmsTimeReminder.list(config.reminders).map(\.query), ["my_events"])
        XCTAssertTrue(CmsPortalConfig.read.contains("reminders"))
    }
}
