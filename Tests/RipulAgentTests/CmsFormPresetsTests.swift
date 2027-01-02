import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// `form.presets`: a copy of a form's values fills the next one in on the chosen day.
final class CmsFormPresetsTests: XCTestCase {
    private typealias Row = [String: CmsJSON]

    private var london: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private let presets = try! JSONDecoder().decode(CmsFormPresets.self, from: Data("""
    { "querySlug": "copies", "params": { "room": "{room}" }, "beside": "room", "day": "start",
      "fills": ["start", "end", "pauses", "notes"], "description": "{start|HH:mm} - {end|HH:mm} {pause_note}",
      "save": { "mutationSlug": "keep", "showWhen": { "input": "end", "filled": true } } }
    """.utf8))

    private let inputs = [CmsActionInputDef(name: "room", type: "string"), CmsActionInputDef(name: "start", type: "timestamp"),
                          CmsActionInputDef(name: "end", type: "timestamp"), CmsActionInputDef(name: "pauses", type: "list"),
                          CmsActionInputDef(name: "notes", type: "string"), CmsActionInputDef(name: "colour", type: "string")]

    private func day(_ text: String) -> Date { CmsActionForm.parseDate(text, calendar: london)! }
    private func time(_ draft: CmsActionForm.Draft?) -> String? {
        guard case .date(let date?)? = draft else { return nil }
        return CmsActionForm.timestampString(date, timeZone: london.timeZone)
    }

    private func fill(_ row: Row, on day: Date, _ fields: [CmsActionInputDef]? = nil) -> [String: CmsActionForm.Draft]? {
        presets.filling(row, on: day, inputs: fields ?? inputs, calendar: london)?.draft
    }

    /// Ten at night until six, with a timed pause after midnight and one that is only a length.
    private let night: Row = [
        "id": .number(7), "name": .string("Night shift"), "icon": .string("moon"), "color": .string("#6458B5"),
        "start": .string("2000-01-01T22:00:00.000+00:00"), "end": .string("2000-01-02T06:00:00.000+00:00"),
        "pauses": .array([
            .object(["id": .number(3), "from": .string("2000-01-02T01:30:00.000+00:00"), "to": .string("2000-01-02T02:00:00.000+00:00"),
                     "seconds": .number(1800)]),
            .object(["seconds": .number(900), "label": .string("2000 steps")]),
        ]),
        "notes": .string("2026-01-01T00:00:00Z is only text here"), "pause_note": .string("| 45 mins"),
    ]

    func testACopyKeepsItsHoursOnTheChosenDayAndEveryOtherTimeItsDistance() throws {
        let draft = try XCTUnwrap(fill(night, on: day("2026-07-10")))
        XCTAssertEqual(Set(draft.keys), ["start", "end", "pauses", "notes"])
        XCTAssertEqual(time(draft["start"]), "2026-07-10T22:00:00+01:00")
        XCTAssertEqual(time(draft["end"]), "2026-07-11T06:00:00+01:00")
        let pauses = CmsActionForm.listItems(draft["pauses"])
        XCTAssertEqual(pauses.count, 2)
        XCTAssertEqual(pauses[0].string("from"), "2026-07-11T01:30:00+01:00")
        XCTAssertEqual(pauses[0].string("to"), "2026-07-11T02:00:00+01:00")
        XCTAssertEqual(pauses[0]["seconds"], .number(1800))
        // Its items are new, and one the copy gave no id has none now either.
        XCTAssertNotEqual(pauses[0]["id"], .number(3))
        XCTAssertNil(pauses[1]["id"])
        XCTAssertEqual(pauses[1].string("label"), "2000 steps")
        XCTAssertEqual(draft["notes"], .text("2026-01-01T00:00:00Z is only text here"))
    }

    /// The night the clocks go forward: as long as it was, so it ends an hour later by the clock.
    func testACopyIsAsLongAsItWasOnTheNightTheClocksChange() throws {
        let draft = try XCTUnwrap(fill(night, on: day("2026-03-28")))
        XCTAssertEqual(time(draft["start"]), "2026-03-28T22:00:00+00:00")
        XCTAssertEqual(time(draft["end"]), "2026-03-29T07:00:00+01:00")
    }

    func testWhatACopySaysNothingOfIsEmptied() throws {
        var bare = night
        bare["notes"] = .null
        bare["pauses"] = nil
        let draft = try XCTUnwrap(fill(bare, on: day("2026-07-10")))
        XCTAssertEqual(draft["notes"], .text(""))
        XCTAssertEqual(CmsActionForm.listItems(draft["pauses"]).count, 0)
    }

    func testACopyThatDoesNotFitFillsNothingIn() {
        func refused(_ change: (inout Row) -> Void, _ fields: [CmsActionInputDef]? = nil, line: UInt = #line) {
            var row = night
            change(&row)
            XCTAssertNil(fill(row, on: day("2026-07-10"), fields), line: line)
        }
        refused { $0["start"] = nil }
        refused { $0["start"] = .string("22:00") }
        refused { $0["end"] = .string("late") }
        refused { $0["pauses"] = .array([.number(1)]) }
        // The form has lost one of the inputs, or now keeps it for itself.
        refused({ _ in }, inputs.filter { $0.name != "notes" })
        refused({ _ in }, inputs.map { var field = $0; if field.name == "notes" { field.hidden = true }; return field })
    }

    func testAPickedCopyIsTheFormsUntilAValueItGaveChanges() throws {
        let picked = try XCTUnwrap(fill(night, on: day("2026-07-10")))
        let values = presets.values(inputs, draft: picked)
        XCTAssertEqual(presets.values(inputs, draft: picked.merging(["colour": .text("Red")]) { $1 }), values)
        XCTAssertNotEqual(presets.values(inputs, draft: picked.merging(["notes": .text("Late start")]) { $1 }), values)
        XCTAssertNotEqual(presets.values(inputs, draft: picked.merging(["pauses": .list([], removed: [])]) { $1 }), values)
    }

    func testARowReadsAsAChoiceWithItsLine() throws {
        let copy = try XCTUnwrap(CmsFormPreset(night, description: "{notes} {pause_note}"))
        XCTAssertEqual(copy.id, "7")
        XCTAssertEqual(copy.name, "Night shift")
        XCTAssertEqual(copy.detail, "2026-01-01T00:00:00Z is only text here | 45 mins")
        XCTAssertEqual(CmsFormPreset(night, description: "{name} {nothing}")?.detail, "Night shift")
        XCTAssertEqual(CmsFormPreset(night, description: nil)?.detail, "")
        XCTAssertNil(CmsFormPreset(night.filter { $0.key != "id" }, description: nil))
    }

    /// A copy can name a choice of the form too. The form makes it, if it is still on offer; one it says nothing of stays.
    func testAChoiceIsLeftToTheFormAndPrivateTextToTheHost() throws {
        var spec = presets
        spec.fills = ["room", "start", "end"]
        spec.privateFills = ["notes"]
        var room = CmsActionInputDef(name: "room", type: "string")
        room.optionsQuery = CmsActionOptionsQuery(querySlug: "rooms", valueColumn: "id")
        let fields = [room] + inputs.dropFirst()
        var copy = night
        copy["room"] = .number(12)
        copy["notes"] = nil
        let filled = try XCTUnwrap(spec.filling(copy, on: day("2026-07-10"), inputs: fields, calendar: london))
        XCTAssertEqual(filled.choices, ["room": "12"])
        XCTAssertEqual(Set(filled.draft.keys), ["start", "end", "notes"])
        XCTAssertEqual(filled.draft["notes"], .text(""))
        copy["room"] = .null
        XCTAssertEqual(spec.filling(copy, on: day("2026-07-10"), inputs: fields, calendar: london)?.choices, [:])
        // What was put in for the private text counts as the copy's, so changing it ends the match.
        let before = spec.values(fields, draft: filled.draft)
        XCTAssertNotEqual(spec.values(fields, draft: filled.draft.merging(["notes": .text("Mine")]) { $1 }), before)
    }

    func testTheTickBoxesAloneAtAFormsEndStandWithKeepingIt() {
        var asks = CmsActionInputDef(name: "approve", type: "boolean"), tells = CmsActionInputDef(name: "tell", type: "boolean")
        (asks.look, tells.look) = ("checkbox", "checkbox")
        let all = inputs + [asks, tells, CmsActionInputDef(name: "repeats", type: "boolean")]
        func ending(_ last: CmsFormDef.Section) -> [String] {
            CmsFormDef(sections: [.init(items: [.input("start"), .input("end")]), last]).endingBoxes(all).map(\.name)
        }
        XCTAssertEqual(ending(.init(items: [.input("approve"), .input("tell")])), ["approve", "tell"])
        XCTAssertEqual(ending(.init(heading: "And then", items: [.input("approve")])), [], "a section with a heading is the form's own")
        XCTAssertEqual(ending(.init(items: [.input("notes"), .input("approve")])), [], "and so is one with anything else in it")
        XCTAssertEqual(ending(.init(items: [.input("repeats")])), [], "a switch stays where it is")
        XCTAssertEqual(ending(.init(items: [])), [])
    }

    func testAFormKeepsItsPresetsThroughItsJSON() throws {
        let form = try JSONDecoder().decode(CmsFormDef.self, from: Data("""
        { "sections": [{ "items": ["room"] }], "presets": { "querySlug": "copies", "day": "start", "fills": ["start"] } }
        """.utf8))
        XCTAssertEqual(form.presets?.querySlug, "copies")
        XCTAssertNil(form.presets?.save)
        XCTAssertEqual(try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form)).presets, form.presets)
    }
}
