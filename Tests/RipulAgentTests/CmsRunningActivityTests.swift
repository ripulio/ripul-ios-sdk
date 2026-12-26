import RipulLiveActivity
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

final class CmsRunningActivityTests: XCTestCase {
    private let spec = CmsRunningRecordSpec(.object([
        "query": .string("running_shift"), "title": .string("{job}"),
        "subtitle": .string("In at {wac_in_at|HH:mm}, {live.break_count} breaks"),
        "start": .string("wac_in_at"), "minusSeconds": .string("live.break_seconds"),
        "pausedAt": .string("live.break_started_at"), "label": .string("Worked"),
        "pausedLabel": .string("On break"), "open": .object(["page": .string("shift_now")]),
    ]))!

    func testSpec() {
        XCTAssertNil(CmsRunningRecordSpec(.object(["query": .string("q")])), "a start is needed")
        XCTAssertEqual(spec.key, "id")
        XCTAssertEqual(spec.openPage, "shift_now")
    }

    func testRunning() throws {
        let row: [String: CmsJSON] = ["id": .number(318), "job": .string("Corner Shop"), "wac_in_at": .string("2026-10-30 09:00:00"),
                                      "live.break_seconds": .number(600), "live.break_count": .number(1), "live.break_started_at": .null]
        let c = try XCTUnwrap(spec.content(row, offsetMinutes: 0))
        XCTAssertEqual(c.title, "Corner Shop")
        XCTAssertEqual(c.state.subtitle, "In at 09:00, 1 breaks")
        XCTAssertFalse(c.state.paused)
        XCTAssertEqual(c.state.label, "Worked")
        XCTAssertEqual(c.state.timerStart, ISO8601DateFormatter().date(from: "2026-10-30T09:10:00Z"))
        XCTAssertEqual(spec.recordKey(row), "318")
    }

    func testPaused() throws {
        let row: [String: CmsJSON] = ["id": .string("7"), "job": .string("Gym"), "wac_in_at": .string("2026-10-30T09:00:00Z"),
                                      "live.break_started_at": .string("2026-10-30T12:00:00Z")]
        let c = try XCTUnwrap(spec.content(row, offsetMinutes: 0))
        XCTAssertTrue(c.state.paused)
        XCTAssertEqual(c.state.label, "On break")
        XCTAssertEqual(c.state.timerStart, ISO8601DateFormatter().date(from: "2026-10-30T12:00:00Z"))
    }

    /// `pausedTime: "held"`: the time so far stands still at the pause's start, earlier pauses already off it.
    func testAPausedTimeMayStandStill() throws {
        func spec(_ held: String?) -> CmsRunningRecordSpec {
            CmsRunningRecordSpec(.object(["query": .string("q"), "start": .string("in"), "minusSeconds": .string("breaks"), "pausedAt": .string("since"),
                                          "label": .string("Worked"), "pausedLabel": .string("On break")].merging(held.map { ["pausedTime": .string($0)] } ?? [:]) { $1 }))!
        }
        let time = ISO8601DateFormatter()
        let row: [String: CmsJSON] = ["in": .string("2026-10-30T09:00:00Z"), "breaks": .number(600), "since": .string("2026-10-30T12:00:00Z")]
        let held = try XCTUnwrap(spec("held").content(row, offsetMinutes: 0)).state
        XCTAssertTrue(held.paused)
        XCTAssertEqual(held.label, "On break")
        XCTAssertEqual(held.timerStart, time.date(from: "2026-10-30T09:10:00Z"))
        XCTAssertEqual(held.heldAt, time.date(from: "2026-10-30T12:00:00Z"), "2 hours 50 minutes, standing still")
        // Going again, it runs as it always has.
        let going = try XCTUnwrap(spec("held").content(row.merging(["since": .null]) { $1 }, offsetMinutes: 0)).state
        XCTAssertNil(going.heldAt)
        XCTAssertFalse(going.paused)
        XCTAssertEqual(going.timerStart, held.timerStart)
        // Not asked for: the pause's own time, as before.
        let counted = try XCTUnwrap(spec(nil).content(row, offsetMinutes: 0)).state
        XCTAssertNil(counted.heldAt)
        XCTAssertEqual(counted.timerStart, time.date(from: "2026-10-30T12:00:00Z"))
    }

    /// An activity begun by an app from before `heldAt` is read by the one put over it.
    func testAStateFromAnEarlierAppIsRead() throws {
        let earlier = Data(#"{"timerStart":0,"paused":true,"label":"On break"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(CmsRunningActivityState.self, from: earlier).heldAt)
    }

    func testButtonsOpenAPageAndGoWithHowItStands() throws {
        let raw = #"{"query":"q","start":"s","open":{"page":"shift_now"},"buttons":[{"label":"Out"},{"label":"Break","when":"running","open":{"page":"breaks"}},{"label":"End break","when":"paused"},{"when":"paused"}]}"#
        let spec = try XCTUnwrap(CmsRunningRecordSpec(JSONDecoder().decode(CmsJSON.self, from: Data(raw.utf8))))
        XCTAssertEqual(spec.buttons, [.init(label: "Out", page: "shift_now", paused: nil), .init(label: "Break", page: "breaks", paused: false), .init(label: "End break", page: "shift_now", paused: true)])
        let all = spec.buttons.map { CmsRunningActivityButton(label: $0.label, url: "shop://ripul-page/" + $0.page, paused: $0.paused) }
        XCTAssertEqual(CmsRunningActivityButton.shown(all, paused: false).map(\.label), ["Out", "Break"])
        XCTAssertEqual(CmsRunningActivityButton.shown(all, paused: true).map(\.label), ["Out", "End break"])
        XCTAssertEqual(CmsRunningActivityButton.shown(nil, paused: true), [])
        XCTAssertEqual(CmsRunningActivityButton.shown(Array(repeating: all[0], count: 5), paused: true).count, 3)
    }

    func testNoRowOrStartIsNothing() {
        XCTAssertNil(spec.content(nil))
        XCTAssertNil(spec.content(["id": .number(1)]))
    }

    func testOneSpecPerQuery() {
        func def(_ slug: String) -> CmsMutationDef {
            let json = #"{"slug":"\#(slug)","action":{"after":{"activity":{"query":"q","start":"s"}}}}"#
            return try! JSONDecoder().decode(CmsMutationDef.self, from: Data(json.utf8))
        }
        XCTAssertEqual(CmsRunningRecordSpec.all(["a": def("a"), "b": def("b")]).count, 1)
    }
}
