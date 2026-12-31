import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// A design that many cards are drawn with: when each of its texts is there, which designs change together, what it is made
/// of, and what is asked for (Model/SiteCondition.swift, SitePiece.swift, SiteItem.swift).
///
/// Peter, 28 December 2026, of two cards of WAC Next's Job settings, one with overtime rules and one without: "it appears the
/// text is free text, but it's computed, right?" and "why can I edit the instance of a specific card, a specific role?" They
/// are one design, and the panel showed each card its own boxes and said nothing of the rest.
final class SiteDesignTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }
    private func text(_ value: CmsJSON?) -> String { value.flatMap { try? SiteJSON.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "nothing" }

    /// The roles of a job, as WAC Next has them: a design for each kind of role, two of them alike but for what a tap does.
    private static func design(_ tap: String) -> String {
        #"""
        {"title":"{name}","body":"{unit}{rate} an hour","tone":"action",\#(tap)"layout":{"kind":"stack","gap":"sm","children":[
          {"kind":"row","children":[{"kind":"text","id":"title","style":"headline","text":"{name}"},{"kind":"badge","id":"default","text":"Default","when":{"column":"is_default","equals":true}}]},
          {"kind":"row","when":{"column":"rate","empty":false},"children":[{"kind":"text","id":"rate","style":"subheadline","text":"{unit}{rate}/hr"},
            {"kind":"badge","id":"conditions","text":"Overtime rules added","when":{"column":"has_rules","equals":true}},
            {"kind":"badge","id":"plain","text":"No overtime rules","look":"neutral","when":{"column":"has_rules","equals":false}},
            {"kind":"icon","sf":"chevron.right","hidden":true}]}]}}
        """#
    }
    private static let roles = #"""
    {"items":[{"card":{"id":"salary","title":"Fixed income"}},{"rows":{"query":"roles","key":"uuid","max":20,"cardsBy":{"column":"status","cards":{
      "active":\#(design(#""tap":{"open":{"form":{"mutationSlug":"edit_role"}}},"#)),"single":\#(design("")),"archived":{"title":"{name}","tone":"action","layout":{"kind":"text","text":"Archived"}}}}}}]}
    """#
    private func block() -> [String: CmsJSON] { ["type": .string("cards"), "props": json(Self.roles)] }
    private func item(_ kind: String?) -> SiteItem { SiteItem(SitePart(path: ["props", "items", 1], kind: kind), in: block())! }
    private let home: [SiteKey] = ["props", "items", 1, "rows", "cardsBy", "cards"]

    // MARK: - When something is there

    private func says(_ condition: String) -> String? {
        SiteCondition(json(condition))?.words { SiteValue.label($0, among: []) } list: { SiteFieldShape.words($0) }
    }

    func testAConditionIsSaidAsPeopleSayIt() {
        XCTAssertEqual(says(#"{"column":"has_rules","equals":true}"#), "it has rules")
        XCTAssertEqual(says(#"{"column":"has_rules","equals":false}"#), "it has no rules")
        XCTAssertEqual(says(#"{"column":"is_default","equals":"true"}"#), "it’s default", "kept as text, it is the same")
        XCTAssertEqual(says(#"{"column":"can_add_role","in":[false,""]}"#), "it can’t add role", "what a row leaves out is no as well")
        XCTAssertEqual(says(#"{"column":"archived","equals":true}"#), "“Archived” is yes")
        XCTAssertEqual(says(#"{"column":"archived","truthy":false}"#), "“Archived” is no")
        XCTAssertEqual(says(#"{"column":"report_line","empty":false}"#), "“Report line” isn’t empty")
        XCTAssertEqual(says(#"{"column":"report_line"}"#), "“Report line” isn’t empty", "which is what naming it alone asks")
        XCTAssertEqual(says(#"{"column":"store","in":["apple",""]}"#), "“Store” is apple or empty")
        XCTAssertEqual(says(#"{"column":"store","notEquals":"google"}"#), "“Store” isn’t google")
        XCTAssertEqual(says(#"{"rows":"running_shift","empty":true}"#), "“Running shift” has nothing in it")
        XCTAssertEqual(says(#"{"querySlug":"host:store","empty":false}"#), "“Host:store” has something in it")
        XCTAssertEqual(says(#"{"entitled":"many_jobs","is":"no"}"#), "their plan doesn’t have “many jobs”")
        XCTAssertEqual(says(#"{"expr":"hours > 0"}"#), "a formula says so")
        XCTAssertNil(says(#"{}"#))
    }

    func testAConditionThatIsNotChangedStaysAsItWasWritten() {
        for written in [#"{"column":"has_rules","equals":false}"#, #"{"column":"store","in":["apple",""]}"#, #"{"column":"x","empty":false,"equals":"y"}"#, #"{"rows":"q"}"#, #"{"querySlug":"q","fallbackQuery":"p","column":"x","truthy":true}"#, #"{"expr":"a > 1"}"#] {
            XCTAssertEqual(SiteCondition(json(written))?.json(), json(written), written)
        }
        XCTAssertFalse(SiteCondition(json(#"{"column":"x","empty":false,"equals":"y"}"#))!.isPlain, "two things at once are more than a few boxes can ask")
    }

    func testAConditionIsChanged() {
        var asks = SiteCondition(json(#"{"column":"has_rules","equals":true}"#))!
        asks.test = .no
        XCTAssertEqual(asks.json(), json(#"{"column":"has_rules","in":[false,0,""]}"#), "a row that leaves it out says no too")
        XCTAssertEqual(SiteCondition(asks.json())?.test, .no)
        XCTAssertEqual(asks.json(isInWords: true), json(#"{"column":"has_rules","in":["false","0",""]}"#), "where only text is taken")
        asks.test = .isOne(of: ["a", "b"])
        XCTAssertEqual(asks.json(), json(#"{"column":"has_rules","in":["a","b"]}"#))
        XCTAssertEqual(SiteCondition(.value("is_new"), .yes).json(like: [.number(1), .number(0)]), json(#"{"column":"is_new","equals":1}"#), "yes is written as the list writes it")
        XCTAssertEqual(SiteCondition(.value("is_new"), .yes).json(like: [.bool(true)]), json(#"{"column":"is_new","equals":true}"#))
        // On a whole block, which names the list it looks in.
        var shown = SiteCondition(json(#"{"querySlug":"job","fallbackQuery":"jobs","column":"ready","equals":"true"}"#))!
        XCTAssertEqual(shown.source, "job")
        shown.test = .filled
        XCTAssertEqual(shown.json(isInWords: true), json(#"{"querySlug":"job","fallbackQuery":"jobs","column":"ready","empty":false}"#), "what else was written with it stays")
        shown.subject = .list("jobs")
        XCTAssertEqual(shown.json(isInWords: true), json(#"{"fallbackQuery":"jobs","rows":"jobs","empty":false}"#))
    }

    /// The app must read what is written here as it is meant.
    func testTheAppAgreesWithWhatIsWritten() {
        func holds(_ condition: SiteCondition, _ row: String) -> Bool { CmsPrimitives.holds(condition.json(), row: json(row).objectValue, rows: { _ in .loading }) }
        XCTAssertTrue(holds(.init(.value("has_rules"), .yes), #"{"has_rules":true}"#))
        for row in [#"{"has_rules":false}"#, #"{"has_rules":0}"#, #"{"has_rules":null}"#, "{}"] {
            XCTAssertTrue(holds(.init(.value("has_rules"), .no), row), row)
            XCTAssertFalse(holds(.init(.value("has_rules"), .yes), row), row)
        }
        XCTAssertFalse(holds(.init(.value("has_rules"), .no), #"{"has_rules":true}"#))
        XCTAssertTrue(holds(.init(.value("name"), .filled), #"{"name":"KFC"}"#))
        XCTAssertTrue(holds(.init(.value("name"), .empty), #"{"name":""}"#))
        XCTAssertTrue(holds(.init(.value("store"), .isOne(of: ["apple", ""])), "{}"))
    }

    /// Every "shown when" of every block is asked for in the same few lines. One whose group had nothing else in it came up as
    /// a dozen raw words to add: Column, Empty, Entitled, Equals, Truthy.
    func testEveryBlocksConditionIsAskedForAsOne() async {
        let catalogue = await SiteBlockCatalogue.bundled()
        var found = 0
        for type in catalogue.types {
            for field in type.fields where field.key == "visibleWhen" {
                XCTAssertEqual(field.settled(for: nil).kind, .condition(anyList: true), type.type)
                XCTAssertEqual(field.settled(for: json(#"{"rows":"q","empty":true}"#)).kind, .condition(anyList: true), type.type)
                found += 1
            }
        }
        XCTAssertGreaterThan(found, 12)
        XCTAssertEqual(SiteFieldShape.field("when", shape: json(#"{"title":"Only when","type":"object"}"#), value: nil).kind, .condition(anyList: false), "one that says no more than its name")
        XCTAssertEqual(SiteFieldShape.field("onlyWhen", shape: nil, value: json(#"{"column":"a","equals":1}"#)).kind, .condition(anyList: false))
        guard case .group = SiteFieldShape.field("sort", shape: nil, value: json(#"{"column":"a","direction":"up"}"#)).kind else { return XCTFail("a column is named by more than conditions") }
    }

    // MARK: - A text says when it is there

    func testATextIsThereWhenItsPieceIsAndWhatThatStandsIn() {
        let texts = item("active").phrases.filter(\.isWords)
        XCTAssertEqual(texts.map(\.text), ["{name}", "Default", "{unit}{rate}/hr", "Overtime rules added", "No overtime rules"], "all of them, whichever card is looked at, in the order they stand")
        XCTAssertEqual(texts.map { $0.rules.compactMap { SiteCondition($0.json)?.words(value: { $0 }, list: { $0 }) } },
                       [[], ["it’s default"], ["“rate” isn’t empty"], ["“rate” isn’t empty", "it has rules"], ["“rate” isn’t empty", "it has no rules"]])
        XCTAssertEqual(texts[3].rules.map(\.path), [home + ["active", "layout", "children", 1, "when"], home + ["active", "layout", "children", 1, "children", 1, "when"]])
        XCTAssertEqual(item("archived").phrases.filter(\.isWords).map(\.rules), [[]])
        let old = SiteItem(SitePart(path: ["props", "items", 0]), in: ["props": json(#"{"items":[{"rows":{"query":"q","card":{"eyebrow":"Archived role","body":"{name}"}}}]}"#)])!
        XCTAssertEqual(old.firstWords?.text, "{name}", "which one it is, and not what all of them say")
    }

    func testWhatIsHiddenFromVoiceOverIsStillSeen() {
        let card = SiteItem(SitePart(path: ["props", "items", 0]), in: ["props": json(#"{"items":[{"card":{"layout":{"kind":"overlay","hidden":true,"children":[{"kind":"text","text":"24"},{"kind":"image","placeholder":"transparent","src":"{x}"}]}}}]}"#)])!
        XCTAssertEqual(card.phrases.filter(\.isWords).map(\.text), ["24"], "and how a picture waits is no words")
    }

    // MARK: - Designs that change together

    func testDesignsThatLookAlikeAreChangedTogether() {
        let active = item("active")
        XCTAssertEqual(active.kinds, .init(column: "status", all: ["active", "archived", "single"], alike: ["single"]))
        XCTAssertNil(item(nil).kinds)
        XCTAssertNil(SiteItem(SitePart(path: ["props", "items", 0]), in: block())!.kinds)
        let words: [SiteKey] = ["layout", "children", 1, "children", 2, "text"]
        XCTAssertEqual(active.alike(home + ["active"] + words), [home + ["single"] + words])
        XCTAssertEqual(active.alike(home + ["active", "body"]), [home + ["single", "body"]], "the plain part older apps draw")
        XCTAssertEqual(active.alike(home + ["active", "tap"]), [], "what each does is its own")
        XCTAssertEqual(active.alike(home + ["active", "tone"]), [], "and an archived one is another design with the same colours")
        XCTAssertEqual(item("archived").alike(home + ["archived", "layout", "text"]), [])
    }

    @MainActor
    func testOneChangeIsOneStepBack() async {
        let site = SiteDocument(json: ["id": .string("cms_a"), "pages": json(#"[{"id":"p","slug":"job","blocks":{"layout":"list","items":[{"id":"b","type":"cards","slug":"c","props":\#(Self.roles)}]}}]"#)])
        let editor = SiteEditor(site: site, server: FakeServer(live: site), saveDelay: .seconds(600)), ref = SiteBlockRef(pageId: "p", blockId: "b")
        editor.selection = ref
        editor.selectedPart = SitePart(path: ["props", "items", 1], kind: "active")
        func says(_ kind: String) -> String? { editor.document.block(ref).flatMap { CmsJSON.object($0)[home + [.key(kind), "layout", "children", 1, "children", 2, "look"]]?.stringValue } }
        let path = home + ["active", "layout", "children", 1, "children", 2, "look"]
        editor.set(ref, [path] + editor.item!.alike(path), to: .string("filled"), name: "Change Style")
        XCTAssertEqual([says("active"), says("single")], ["filled", "filled"])
        XCTAssertEqual(editor.item?.kinds?.alike, ["single"], "they still look the same")
        editor.undo()
        XCTAssertEqual([says("active"), says("single")], ["neutral", "neutral"])
        editor.set(ref, path, to: .string("filled"), name: "Change Style")
        XCTAssertEqual(editor.item?.kinds?.alike, [], "changed by itself, it is a design of its own")
    }

    // MARK: - What is asked for

    /// A design for one kind of row is a card like any other. Its settings came up by their raw names: "Tone: action".
    func testADesignForOneKindIsAskedForLikeAnyCard() async {
        let type = await SiteBlockCatalogue.bundled()["cards"]!, active = item("active")
        let listed = Set(active.phrases.filter(\.isWords).flatMap { [$0.path] + $0.copies }), settings = active.settings(in: type, without: listed)
        XCTAssertEqual(settings.map(\.title), ["What it does", "How it looks", "When it shows"])
        XCTAssertEqual(settings.flatMap(\.settings).first { $0.path.last == "tone" }?.field.label, "Colour style")
        XCTAssertFalse(settings.flatMap(\.settings).contains { $0.path == ["props", "items", 1, "rows", "query"] }, "the list is every design's, and not this one's")
        let list = active.listSettings(in: type)
        XCTAssertEqual(list.map(\.path).filter { $0.count == 5 }.map { $0[4] }.sorted { "\($0)" < "\($1)" }, ["columns", "fromColumn", "group", "key", "max", "query"])
        XCTAssertEqual(Set(list.filter(\.field.asking.isAdvanced).map { $0.path[4] }), ["key", "columns", "fromColumn"])
    }

    func testABlockListsWhatItUsesAndOffersTheRest() async {
        let photo = await SiteBlockCatalogue.bundled()["deviceSetting"]!
        XCTAssertGreaterThan(photo.fields.count, 15)
        XCTAssertEqual(photo.fields.filter { $0.isUsual(in: photo) }.map(\.key), ["setting", "label"], "eighteen empty boxes say nothing about it")
        XCTAssertGreaterThan(photo.fields.filter(\.asking.isAdvanced).count, 8)
        let asked = SiteAsked.sorted(photo.fields.map { SiteAsked(field: $0.isUsual(in: photo) ? $0 : $0.waiting(), path: ["props", .key($0.key)]) }) { $0 == ["props", "directory"] }
        XCTAssertEqual(asked.listed.map(\.field.key), ["setting", "label", "directory"], "one that is set is there")
    }

    // MARK: - What a design is made of

    func testTheThingsADesignIsMadeOf() async {
        let catalogue = await SiteBlockCatalogue.bundled(), path = home + ["active", "layout"], design = CmsJSON.object(block())[path]
        XCTAssertTrue(SitePiece.isDesign(design, catalogue))
        XCTAssertFalse(SitePiece.isDesign(json(#"{"kind":"holiday"}"#), catalogue))
        XCTAssertFalse(SitePiece.isDesign(.string("stack"), catalogue))
        let pieces = SitePiece.all(in: design, at: path), names = pieces.map { SitePiece.name(of: $0.json, catalogue) }
        XCTAssertEqual(names, ["One under another", "Side by side", "Heading", "Badge", "Side by side", "Text", "Badge", "Badge", "Symbol"])
        XCTAssertEqual(pieces.map(\.depth), [0, 1, 2, 2, 1, 2, 2, 2, 2])
        XCTAssertEqual(pieces.map { $0.says { SiteValue.label($0, among: []) } }, [nil, nil, "Name", "Default", nil, "Unit Rate/hr", "Overtime rules added", "No overtime rules", "Chevron right"])
        let kept = SitePiece.all(in: json(#"{"kind":"row","children":[{"kind":"image","src":"{logo}","placeholder":"transparent"},{"kind":"image","src":"https://a.b/c.png","placeholder":"surface"},{"kind":"textField","placeholder":"Your name"}]}"#), at: [])
        XCTAssertEqual(kept.map { $0.says { SiteValue.label($0, among: []) } }, [nil, "Logo", nil, "Your name"], "how a picture waits is no name for it")
        XCTAssertEqual(pieces.last?.path, path + ["children", 1, "children", 3])
        XCTAssertEqual(SitePiece.path(holding: path + ["children", 0, "children", 1, "text"]), path + ["children", 0, "children", 1])
        XCTAssertNil(SitePiece.path(holding: ["props", "title"]))
    }

    func testATextGoesByItsSize() async {
        let catalogue = await SiteBlockCatalogue.bundled()
        func name(_ node: String) -> String { SitePiece.name(of: json(node).objectValue!, catalogue) }
        XCTAssertEqual(name(#"{"kind":"text","style":"largeTitle"}"#), "Large title")
        XCTAssertEqual(name(#"{"kind":"text","style":"title3"}"#), "Title")
        XCTAssertEqual(name(#"{"kind":"text","style":"caption2"}"#), "Small text")
        XCTAssertEqual(name(#"{"kind":"text"}"#), "Text")
        XCTAssertEqual(name(#"{"kind":"text","style":"{size}"}"#), "Text")
        XCTAssertEqual(name(#"{"kind":"image"}"#), "Picture")
    }

    /// Opened, a card's layout said Kind, Children, Sf and Stack at large text.
    func testAPiecesSettingsHavePlainNames() async {
        let catalogue = await SiteBlockCatalogue.bundled()
        XCTAssertEqual(catalogue.pieces.count, 31)
        for piece in catalogue.pieces {
            for field in piece.fields where !field.asking.isQuiet {
                let raw = SiteFieldShape.words(field.key)
                XCTAssertFalse(field.label.contains("Sf") || field.label.hasSuffix("column") || field.label.contains("Expr"), "\(piece.type).\(field.key): \(field.label)")
                XCTAssertFalse(raw.count > 14 && field.label == raw, "\(piece.type).\(field.key) goes by its key")
            }
            XCTAssertEqual(piece.fields.first { $0.key == "when" }?.kind, .condition(anyList: false), piece.type)
        }
        let badge = catalogue.piece("badge")!, asked = SiteAsked.sorted(badge.fields.map { SiteAsked(field: $0, path: [.key($0.key)]) }) { ["text", "id"].contains($0) }
        XCTAssertEqual(asked.listed.filter { !$0.field.asking.isQuiet }.map(\.field.label), ["Words", "Style", "Colour", "Shown"], "what most people want")
        XCTAssertLessThan(asked.waiting.filter { !$0.field.asking.isAdvanced }.count, 9, "and a few more, before all there is")
        XCTAssertFalse(asked.waiting.contains { $0.field.key == "borderWidth" }, "an edge that isn't there has no width")
        XCTAssertEqual(catalogue.piece("row")?.fields.first { $0.key == "padding" }?.label, "Space inside")
        XCTAssertEqual(badge.fields.first { $0.key == "padding" }?.label, "Space around")
        XCTAssertEqual(catalogue.pieces.filter { $0.starts != nil }.map(\.type), ["text", "badge", "icon", "image", "divider", "spacer", "row", "stack"])
    }

    func testAYesOrNoIsForDecidingWith() {
        XCTAssertEqual(SiteValue.kind(of: "archived", [.bool(true), .bool(false)]), .flag)
        XCTAssertEqual(SiteValue.kind(of: "has_rules", [.number(1), .number(0)]), .flag)
        XCTAssertEqual(SiteValue.kind(of: "shifts", [.number(1), .number(0)]), .number(hasParts: false))
        let values = SiteValues(rows: [["name": .string("KFC"), "has_rules": .bool(true)]])
        XCTAssertEqual(values.list.map(\.name), ["name"], "a text that says “true” says nothing")
        XCTAssertEqual(values.codes.map(\.name), ["has_rules"])
    }
}
