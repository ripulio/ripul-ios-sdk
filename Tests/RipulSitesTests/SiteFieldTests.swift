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

    func testOneOfSeveralShapesFollowsTheValue() {
        let shape = #"{"oneOf":[{"type":"boolean"},{"type":"object","properties":{"style":{"type":"string"}}}]}"#
        XCTAssertEqual(kind(shape, "true"), .toggle)
        XCTAssertEqual(keys(kind(shape, #"{"style":"band"}"#)), ["style"])
        XCTAssertEqual(keys(kind(shape)), ["style"], "with nothing set, the one that says most")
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
