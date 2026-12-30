import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// Settings nobody wrote an editor for (Sites/Model/SiteFieldShape.swift).
final class SiteFieldTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }
    private func kind(_ shape: String?, _ value: String? = nil, key: String = "it") -> SiteBlockCatalogue.Field.Kind {
        SiteFieldShape.field(key, shape: shape.map(json), value: value.map(json)).kind
    }
    private func keys(_ kind: SiteBlockCatalogue.Field.Kind) -> [String]? {
        switch kind {
        case .group(let fields), .list(let fields, _): fields.map(\.key)
        default: nil
        }
    }

    func testNames() {
        XCTAssertEqual(SiteFieldShape.words("fallbackQuery"), "Fallback query")
        XCTAssertEqual(SiteFieldShape.words("targetPageSlug"), "Target page")
        XCTAssertEqual(SiteFieldShape.words("slug"), "Slug")
        XCTAssertEqual(SiteFieldShape.words("row_height"), "Row height")
        XCTAssertEqual(SiteFieldShape.words("backgroundURL"), "Background URL")
        XCTAssertEqual(SiteFieldShape.names("deleteMutationSlug"), "mutation")
        XCTAssertNil(SiteFieldShape.names("slug"))
        XCTAssertNil(SiteFieldShape.names("query"), "a document's is a map of names")
        XCTAssertEqual(SiteFieldShape.namesOfWords("fallbackQuery"), "query")
    }

    func testAShapeBecomesSettings() {
        XCTAssertEqual(kind(#"{"type":"boolean"}"#), .toggle)
        XCTAssertEqual(kind(#"{"type":"integer","minimum":1,"maximum":9}"#), .number(min: 1, max: 9, step: nil))
        XCTAssertEqual(kind(#"{"enum":["left","rightSide"]}"#), .choice([.init(value: "left", label: "Left"), .init(value: "rightSide", label: "Right side")], sideBySide: false))
        XCTAssertEqual(kind(#"{"type":"object","additionalProperties":{"type":"string"}}"#), .pairs)
        XCTAssertEqual(kind(#"{"type":"array","items":{"type":"string"}}"#), .words)
        XCTAssertEqual(kind(#"{"type":"string"}"#, key: "querySlug"), .text(multiline: false, code: false, names: "query"))
        XCTAssertEqual(kind(#"{"anyOf":[{"enum":["primary"]},{"type":"string","pattern":"^color\\.[a-z]+$"}]}"#), .colour)

        let menu = kind(#"{"type":"object","required":["title"],"properties":{"b":{"type":"string"},"a":{"type":"object","properties":{"x":{"type":"boolean"}}},"title":{"type":"string"}}}"#, #"{"title":"T","extra":3}"#)
        XCTAssertEqual(keys(menu), ["title", "a", "b", "extra"], "what is needed first, and what the shape forgot is not hidden")

        guard case .list(let fields, let new) = kind(#"{"type":"array","items":{"type":"object","required":["label","kind","on"],"properties":{"label":{"type":"string"},"kind":{"enum":["one","two"]},"on":{"type":"boolean"},"note":{"type":"string"}}}}"#) else { return XCTFail() }
        XCTAssertEqual(fields.map(\.key), ["label", "kind", "on", "note"])
        XCTAssertEqual(new, ["label": .string(""), "kind": .string("one"), "on": .bool(false)], "a new item is valid from the start")
    }

    /// A shape can say how a person is asked for what is in it (`forPeople` in the web's jsonSchema.ts).
    func testAFormSaysWhatIsAskedForAndHow() {
        let shape = json(#"""
        {"type":"object","required":["name"],
         "x-ripul-form":[{"label":"What it does","fields":["tap","swipe","gone"]},{"label":"","fields":["look"]}],
         "properties":{"zone":{"type":"string"},"name":{"type":"string"},"look":{"title":"Style","enum":["plain","icon"],"x-ripul-words":{"icon":"Symbol only"},"x-ripul-unset":"Usual"},
           "tap":{"title":"Tap","description":"When it is pressed.","type":"object","properties":{"run":{"type":"string","x-ripul-pick":"mutation"}}},
           "swipe":{"title":"Put away","const":true,"x-ripul-either":"does"},"from":{"title":"From this day","type":"string","pattern":"^\\d{4}-\\d{2}-\\d{2}$","x-ripul-with":"tap","x-ripul-offered":false}}}
        """#)
        guard case .group(let fields) = SiteFieldShape.field("card", shape: shape, value: json(#"{"extra":1}"#)).kind else { return XCTFail("a group") }
        XCTAssertEqual(fields.map(\.key), ["tap", "swipe", "look", "name", "from", "zone", "extra"], "as its form asks, then what is needed, then by name")
        XCTAssertEqual(fields.map(\.asking.section), ["What it does", "What it does", nil, nil, nil, nil, nil])
        XCTAssertEqual(fields.map(\.label), ["Tap", "Put away", "Style", "Name", "From this day", "Zone", "Extra"])
        XCTAssertEqual(fields.map(\.asking.isExtra), [true, true, false, false, true, true, false], "not what is needed, what says how it stands, or what it has already")
        XCTAssertEqual(fields[0].help, "When it is pressed.")
        XCTAssertEqual(fields[1].kind, .toggle)
        XCTAssertTrue(fields[1].asking.isMark, "off, it isn't there")
        XCTAssertEqual(fields[2].kind, .choice([.init(value: "plain", label: "Plain"), .init(value: "icon", label: "Symbol only")], sideBySide: false))
        XCTAssertEqual(fields[4].kind, .day)
        guard case .group(let inside) = fields[0].settled(for: nil).kind else { return XCTFail("a group") }
        XCTAssertEqual(inside.map(\.kind), [.text(multiline: false, code: false, names: "mutation")])
        XCTAssertEqual(fields[0].settled(for: nil).asking, fields[0].asking, "settled, it is asked for as it was")
    }

    func testWhatIsNotSetWaitsToBeAskedFor() {
        func one(_ key: String, _ asking: SiteBlockCatalogue.Field.Asking) -> SiteAsked {
            SiteAsked(field: .init(key: key, label: key, kind: .toggle, asking: asking), path: ["props", .key(key)])
        }
        let all = [one("tone", .init(unset: "Usual")), one("open", .init(isExtra: true, either: "does")), one("run", .init(isExtra: true, either: "does")), one("inputs", .init(isExtra: true, beside: "run")),
                   one("layout", .init(isExtra: true, isOffered: false)), one("buttons", .init(isExtra: true)), one("buttonsGo", .init(unset: "Side by side", beside: "buttons"))]
        func sorted(_ there: String...) -> [[String]] {
            let out = SiteAsked.sorted(all) { path in there.contains { path.last == .key($0) } }
            return [out.listed.map(\.field.key), out.waiting.map(\.field.key)]
        }
        XCTAssertEqual(sorted(), [["tone"], ["open", "run", "buttons"]])
        XCTAssertEqual(sorted("run"), [["tone", "run"], ["inputs", "buttons"]], "it does one thing, and what goes with it can be added")
        XCTAssertEqual(sorted("layout", "buttons"), [["tone", "layout", "buttons", "buttonsGo"], ["open", "run"]], "what is set is always listed")
    }

    func testWhatIsSetIsSaid() {
        let names = ["pageSlug/job": "Job settings", "mutation/archive_job": "Archive a job", "query/my_shifts": "my shifts"]
        let summary = SiteFieldSummary { names["\($0)/\($1)"] }
        func says(_ value: String) -> String? { summary.of(json(value)) }
        XCTAssertNil(summary.of(nil))
        XCTAssertEqual(says(#"{"open":{"page":"job"}}"#), "Opens Job settings")
        XCTAssertEqual(says(#"{"page":"job"}"#), "Job settings", "inside Open, the place alone")
        XCTAssertEqual(says(#"{"open":{"url":"https://www.wac.rocks/help"}}"#), "Opens wac.rocks")
        XCTAssertEqual(says(#"{"open":{"copy":"{code}"}}"#), "Copies words")
        XCTAssertEqual(says(#"{"run":"archive_job","inputs":{"id":"{id}"}}"#), "Archive a job")
        XCTAssertEqual(says(#"{"run":"not_there"}"#), "Not there")
        XCTAssertEqual(says(#"{"close":true}"#), "Puts the card away")
        XCTAssertEqual(says(#"{"trailing":[{"label":"Archive","run":"archive_job"}],"leading":[{"label":"Edit"}]}"#), "Edit, Archive")
        XCTAssertEqual(says(#"[{"label":"Change"},{"label":"Not now"}]"#), "Change, Not now")
        XCTAssertEqual(says(#"[{"label":"A"},{"label":"B"},{"label":"C"},{"label":"D"}]"#), "A, B and 2 more")
        XCTAssertEqual(says(#"[{"width":1},{"width":2}]"#), "2")
        XCTAssertEqual(says("[]"), "None")
        XCTAssertEqual(says(#"{"column":"status","equals":"active"}"#), "Status is active")
        XCTAssertEqual(says(#"{"column":"status","in":["active","new"]}"#), "Status is active or new")
        XCTAssertEqual(says(#"{"column":"name","empty":true}"#), "Name is empty")
        XCTAssertEqual(says(#"{"rows":"my_shifts","empty":true}"#), "my shifts has nothing in it")
        XCTAssertEqual(says(#"{"size":"18px","weight":600}"#), "18px, semibold")
        XCTAssertEqual(says(#"{"kind":"row","children":[]}"#), "Custom")
        XCTAssertEqual(summary.of(json(#"{"shift":"{id}","day":"{day}"}"#), as: .pairs), "Day, Shift", "by what they are called")
        XCTAssertNil(summary.of(nil, as: .pairs))
    }

    func testADayIsReadAndKept() {
        XCTAssertEqual(SiteDay.date("2026-12-28").map(SiteDay.kept), "2026-12-28")
        XCTAssertNotNil(SiteDay.words("2026-12-28"))
        XCTAssertNil(SiteDay.words("{starts}"))
    }

    func testOneOfSeveralShapesFollowsTheValue() {
        let shape = #"{"oneOf":[{"type":"boolean"},{"type":"object","properties":{"style":{"type":"string"}}}]}"#
        XCTAssertEqual(kind(shape, "true"), .toggle)
        XCTAssertEqual(keys(kind(shape, #"{"style":"band"}"#)), ["style"])
        XCTAssertEqual(keys(kind(shape)), ["style"], "with nothing set, the one that says most")
        let line = #"{"anyOf":[{"type":"string"},{"type":"object","required":["text"],"properties":{"text":{"type":"string"},"image":{"type":"string"}}}]}"#
        XCTAssertEqual(kind(line), .text(multiline: false, code: false, names: nil), "words that may have a picture start as words")
        XCTAssertEqual(keys(kind(line, #"{"text":"Pay","image":"i"}"#)), ["text", "image"])
        guard case .list = kind(#"{"type":"array","x-ripul-item":"Action","items":{"type":"object","required":["label"],"properties":{"label":{"type":"string"}}}}"#) else { return XCTFail("a list") }
        XCTAssertEqual(SiteFieldShape.field("trailing", shape: json(#"{"type":"array","x-ripul-item":"Action","items":{"type":"object","properties":{"label":{"type":"string"}}}}"#), value: nil).itemName, "Action")
    }

    func testAValueWithNoShapeIsReadFromWhatItHolds() {
        XCTAssertEqual(kind(nil, "false"), .toggle)
        XCTAssertEqual(kind(nil, #""a""#, key: "headerColor"), .colour)
        XCTAssertEqual(kind(nil, #""a\nb""#), .text(multiline: true, code: false, names: nil))
        XCTAssertEqual(kind(nil, #"["a","b"]"#), .words)
        XCTAssertEqual(kind(nil, "{}"), .pairs)
        XCTAssertEqual(keys(kind(nil, #"[{"id":"1","header":"A"},{"field":"b","width":3}]"#)), ["field", "header", "width"])
        XCTAssertEqual(keys(kind(nil, #"{"b":1,"a":{"c":true}}"#)), ["a", "b"])
        XCTAssertEqual(kind(nil), .text(multiline: false, code: false, names: nil))
    }

    func testAnItemIsCalledByItsOwnWords() {
        XCTAssertEqual(SiteBlockCatalogue.Field.itemTitle(json(#"{"label":" Rota "}"#), at: 0, name: "Tab"), "Rota")
        XCTAssertEqual(SiteBlockCatalogue.Field.itemTitle(json(#"{"title":{"text":"Pay"}}"#), at: 0, name: nil), "Pay")
        XCTAssertEqual(SiteBlockCatalogue.Field.itemTitle(json(#"{"label":""}"#), at: 2, name: "Tab"), "Tab 3")
    }

    /// Every special setting the web has comes out as something a person can use.
    func testNothingInTheCatalogueNeedsCode() async {
        let catalogue = await SiteBlockCatalogue.bundled()
        var left: [String] = []
        for type in catalogue.types {
            for field in type.fields {
                if case .value = field.settled(for: type.defaults[field.key]).kind { left.append("\(type.type).\(field.key)") }
            }
        }
        XCTAssertEqual(left, [])
    }
}
