import CoreGraphics
import XCTest
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// Every text box of a site on one sheet: how they are told apart, and how a form is drawn whole to find them.
final class SiteBoxesTests: XCTestCase {
    private typealias Look = SiteBoxLook
    /// wac's: a grey box, and a line under.
    private let grey = Look(name: .over, nameWords: .init(size: 15, weight: 400, ink: "#878686"), typed: .init(size: 17, weight: 500, ink: "#373635"), frame: .filled("#EFEFEF"))
    private var line: Look { var look = grey; look.frame = .line; look.typed = .init(size: 17, weight: 500, ink: "#12CEA8"); return look }

    private func boxes(_ look: Look, _ count: Int, _ title: String, on form: String) -> [SiteBox] {
        (0..<count).map { SiteBox(form: "\(form)\($0)", path: ["props", "inputs", .index($0)], title: count == 1 ? title : "\(title) \($0)", look: look) }
    }

    func testALookIsSaidInWords() {
        var beside = line, noName = grey, tall = grey, notes = grey, light = line
        (beside.name, beside.isAtEnd, beside.frame) = (.before, true, .bare)
        (noName.name, noName.nameWords) = (.none, nil)
        (tall, tall.isTall) = (noName, true)
        (notes.typed, notes.isTall) = (line.typed, true)
        light.typed = .init(size: 17, weight: 400, ink: "#12CEA8")
        let titles = Look.titles([grey, line, beside, noName, tall, notes, light])
        XCTAssertEqual(titles[grey], "Grey box, dark words")
        XCTAssertEqual(titles[line], "Line under, green words, medium words")
        XCTAssertEqual(titles[light], "Line under, green words, regular words")
        XCTAssertEqual(titles[beside], "Name on the left, no line")
        XCTAssertEqual(titles[noName], "Grey box, dark words, no name")
        XCTAssertEqual(titles[tall], "Grey box, dark words, no name, several lines")
        XCTAssertEqual(titles[notes], "Grey box, green words")
        XCTAssertEqual(Set(titles.values).count, 7, "each has a name of its own")
        // Two greens with nothing else between them are told apart by what they are.
        var other = line; other.typed = .init(size: 17, weight: 500, ink: "#1ED0AA")
        let greens = Look.titles([line, other])
        XCTAssertNotEqual(greens[line], greens[other])
        XCTAssertTrue(greens[other]?.contains("#1ED0AA") == true)
    }

    func testTheCommonestComeFirstAndTheOddOnesSayWhatTheyAreLike() throws {
        var noName = grey, bare = grey
        (noName.name, noName.nameWords) = (.none, nil)
        (bare.frame, bare.name, bare.nameWords, bare.typed, bare.isTall) = (.bare, .none, nil, line.typed, true)
        let sheet = SiteBoxSheet(boxes(noName, 1, "Tax code", on: "tax") + boxes(line, 4, "Rate", on: "job") + boxes(grey, 9, "Amount", on: "bill") + boxes(bare, 1, "Notes", on: "shift"))
        XCTAssertEqual(sheet.groups.map(\.boxes.count), [9, 4, 1, 1])
        XCTAssertEqual(sheet.groups.map(\.isOdd), [false, false, true, true])
        XCTAssertEqual(sheet.groups[2].like, "Like “Grey box, dark words”, but with no name over it")
        XCTAssertNil(sheet.groups[3].like, "it is like none of them")
        XCTAssertEqual((sheet.count, sheet.forms).0, 15)
        // In a site with a few there is no telling which is odd.
        XCTAssertFalse(SiteBoxSheet(boxes(grey, 3, "A", on: "a") + boxes(line, 1, "B", on: "b")).groups.contains(where: \.isOdd))
        XCTAssertEqual(SiteBoxSheet([]).groups, [])
    }

    func testBoxesOfOneNameThatDontLookAlike() throws {
        var bare = line
        bare.frame = .bare
        let sheet = SiteBoxSheet(boxes(grey, 1, "Notes", on: "add") + boxes(line, 1, "notes ", on: "bill") + boxes(bare, 1, "Notes", on: "edit") + boxes(grey, 1, "Job name", on: "x") + boxes(line, 1, "Job name", on: "y")
            + boxes(grey, 1, "Amount", on: "p") + boxes(grey, 1, "Amount", on: "q"))
        XCTAssertEqual(sheet.names.map(\.title), ["Notes", "Job name"], "the one with the most looks first, and none that are alike")
        XCTAssertEqual(sheet.names[0].groups.count, 3)
        XCTAssertEqual(sheet.names[0].boxes.map(\.form).sorted(), ["add0", "bill0", "edit0"])
    }

    private let site = try! SiteDocument(data: Data(#"""
    {"pages":[{"id":"p","slug":"home","blocks":{"layout":"list","items":[{"id":"b","slug":"b","type":"cards","props":{"items":[{"card":{"tap":{"form":"plain"},"buttons":[{"run":"go"}]}}]}}]}}],
     "mutations":[
      {"slug":"job","name":"Add a job","action":{"inputs":[{"name":"name","type":"string","label":"Job name","placeholder":"e.g. Example shop"},{"name":"rate","type":"float","label":"Rate","showWhen":{"input":"name"},"needs":"plus"},
        {"name":"kind","type":"string","options":{"choices":[]}},{"name":"secret","type":"string","hidden":true}],
       "form":{"style":"cards","start":"x","progress":"none","steps":[{"title":"One","sections":[{"items":["name"],"collapsible":true}]},{"title":"Two","showWhen":{"input":"name"},"sections":[{"items":["rate"],"showWhen":{"input":"name"}}]}]}}},
      {"slug":"go","name":"Go","action":{"inputs":[{"name":"id","type":"string","label":"Id"}]}},
      {"slug":"plain","name":"Plain","action":{"inputs":[{"name":"note","type":"string","label":"Note"}]}},
      {"slug":"unseen","name":"Unseen","action":{"inputs":[{"name":"id","type":"string","hidden":true}],"form":{"sections":[{"items":["id"]}]}}}]}
    """#.utf8))

    func testAFormIsDrawnWhole() throws {
        let kept = try XCTUnwrap(site.json["mutations"]?.arrayValue?.first?.objectValue), whole = SiteForm.whole(kept)
        let action = try XCTUnwrap(whole.object("action")), form = try XCTUnwrap(action.object("form"))
        XCTAssertNil(form["steps"]); XCTAssertNil(form["start"]); XCTAssertNil(form["progress"])
        XCTAssertEqual(form.string("style"), "cards", "how it looks is its own")
        let sections = (form["sections"]?.arrayValue ?? []).compactMap(\.objectValue)
        XCTAssertEqual(sections.map { $0["items"] }, [.array([.string("name")]), .array([.string("rate")])])
        XCTAssertEqual(sections[0]["collapsed"], .bool(false), "what is folded away is open")
        XCTAssertNil(sections[1]["showWhen"]); XCTAssertNil(sections[1]["collapsed"])
        let rate = try XCTUnwrap(action["inputs"]?.arrayValue?[1].objectValue)
        XCTAssertEqual(Set(rate.keys), ["name", "type", "label"], "nothing it waits for")
        XCTAssertNotNil(kept.object("action")?.object("form")?["steps"], "and the site's own is as it was")
        XCTAssertEqual((action["inputs"]?.arrayValue ?? []).map { $0[["hidden"]] == .bool(true) }, [false, false, true, true], "what has no place on it comes with the record")
        let plain = SiteForm.whole(["slug": .string("p"), "action": .object(["inputs": .array([.object(["name": .string("a")])])])])
        XCTAssertNil(plain.object("action")?["inputs"]?.arrayValue?.first?[["hidden"]], "and with no layout all of them are on it")
        // As the app reads it.
        let read = try JSONDecoder().decode(CmsMutationDef.self, from: SiteJSON.encode(.object(whole)))
        XCTAssertEqual(read.action?.form?.sections.count, 2)
        XCTAssertEqual(read.action?.form?.steps.isEmpty, true)
    }

    func testWhichFormsPeopleMeet() {
        XCTAssertEqual(site.forms, ["job", "plain"], "not what a button runs, and none that asks for nothing")
    }

    func testWhatSomebodyMightType() {
        func likely(_ type: String?, _ more: [String: CmsJSON]) -> CmsJSON? { SiteForm.likely(more.merging(type.map { ["type": .string($0)] } ?? [:]) { $1 }) }
        XCTAssertEqual(likely("string", ["placeholder": .string("e.g. Example shop")]), .string("Example shop"))
        XCTAssertEqual(likely("string", ["placeholder": .string("E.g. Night shift")]), .string("Night shift"))
        XCTAssertEqual(likely("string", ["placeholder": .string("Optional"), "label": .string("Email")]), .string("alex@example.com"))
        XCTAssertEqual(likely("float", [:]), .number(12.5))
        XCTAssertNil(likely("string", ["options": .object(["choices": .array([])])]), "chosen, and not typed")
        XCTAssertNil(likely("boolean", [:])); XCTAssertNil(likely("timestamp", [:])); XCTAssertNil(likely("list", [:]))
    }

    /// A form drawn by hand: a card, and on it a name over a box 40 points wide.
    private func frame(_ paint: (_ x: Int, _ y: Int) -> UInt8) -> Look.Frame {
        let width = 80, height = 60
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width { let shade = paint(x, y); for part in 0..<3 { pixels[(y * width + x) * 4 + part] = shade } } }
        return pixels.withUnsafeBufferPointer { SiteBoxGround(pixels: $0, width: width, height: height, scale: 1).frame(of: CGRect(x: 20, y: 25, width: 40, height: 12), in: CGRect(x: 18, y: 10, width: 44, height: 32)) }
    }

    func testAPictureStopsAtTheEdgeOfItsCard() {
        let width = 80, height = 60
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        // A header over the card, five points above the box.
        for y in 0..<5 { for x in 0..<width { pixels[(y * width + x) * 4] = 111; pixels[(y * width + x) * 4 + 1] = 45 } }
        let place = CGRect(x: 18, y: 10, width: 44, height: 32)
        let room = pixels.withUnsafeBufferPointer { SiteBoxGround(pixels: $0, width: width, height: height, scale: 1).room(round: place, most: CGSize(width: 12, height: 10)) }
        XCTAssertEqual(room, CGRect(x: 6, y: 5, width: 68, height: 47))
    }

    func testWhatABoxStandsOn() {
        XCTAssertEqual(frame { x, y in (18..<62).contains(x) && (22..<40).contains(y) ? 239 : 255 }, .filled("#EFEFEF"))
        XCTAssertEqual(frame { _, y in y == 40 ? 229 : 255 }, .line, "its own")
        XCTAssertEqual(frame { _, y in y == 45 ? 229 : 255 }, .bare, "that one parts it from the next thing on the list")
        XCTAssertEqual(frame { x, y in y == 40 && x < 40 ? 200 : 255 }, .bare, "and that is something else")
        XCTAssertEqual(frame { _, _ in 239 }, .bare, "a grey card is not a grey box")
        XCTAssertEqual(frame { x, y in (26..<34).contains(y) && x % 7 == 0 ? 20 : 255 }, .bare, "nor are words")
    }
}
