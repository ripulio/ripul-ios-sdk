import CoreGraphics
import SwiftUI
import XCTest
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// All of a site's things of one kind on one sheet: how they are told apart, where a site's buttons are, how one is measured off its
/// drawing, and how a form is drawn whole to find its text boxes.
final class SiteCompareTests: XCTestCase {
    private typealias Look = SiteBoxLook
    /// wac's: a grey box, and a line under.
    private let grey = Look(name: .over, nameWords: .init(size: 15, weight: 400, ink: "#878686"), typed: .init(size: 17, weight: 500, ink: "#373635"), frame: .filled("#EFEFEF"))
    private var line: Look { var look = grey; look.frame = .line; look.typed = .init(size: 17, weight: 500, ink: "#12CEA8"); return look }

    private func boxes(_ look: Look, _ count: Int, _ title: String, on form: String) -> [SiteThing] {
        (0..<count).map { SiteThing(home: SiteBlockRef(form: "\(form)\($0)", over: ""), path: ["props", "inputs", .index($0)], title: count == 1 ? title : "\(title) \($0)", facts: SiteFacts(look.facts)) }
    }

    private let ofBoxes = SiteQuestion.ofBoxes!, ofButtons = SiteQuestion.own[0]
    private func compared(_ things: [SiteThing]) -> SiteCompared { SiteCompared(things, by: ofBoxes.compare) }
    /// What each look is called beside the others.
    private func named<Look: Hashable>(_ looks: [Look], _ facts: (Look) -> [SiteFact], by question: SiteQuestion) -> [Look: String] {
        let sheet = SiteCompared(looks.enumerated().map { SiteThing(home: SiteBlockRef(form: "f", over: ""), path: [.index($0)], title: "\($0)", facts: SiteFacts(facts($1))) }, by: question.compare)
        return sheet.groups.reduce(into: [:]) { out, group in for thing in group.things { if case .index(let at)? = thing.path.first { out[looks[at]] = group.title } } }
    }

    func testALookIsSaidInWords() {
        var beside = line, noName = grey, tall = grey, notes = grey, light = line
        (beside.name, beside.isAtEnd, beside.frame) = (.before, true, .bare)
        (noName.name, noName.nameWords) = (.none, nil)
        (tall, tall.isTall) = (noName, true)
        (notes.typed, notes.isTall) = (line.typed, true)
        light.typed = .init(size: 17, weight: 400, ink: "#12CEA8")
        let titles = named([grey, line, beside, noName, tall, notes, light], { $0.facts }, by: ofBoxes)
        XCTAssertEqual(titles[grey], "Grey box, dark words")
        XCTAssertEqual(titles[line], "Line under, green words, medium")
        XCTAssertEqual(titles[light], "Line under, green words, regular")
        XCTAssertEqual(titles[beside], "Name on the left, no line")
        XCTAssertEqual(titles[noName], "Grey box, dark words, no name")
        XCTAssertEqual(titles[tall], "Grey box, dark words, no name, several lines")
        XCTAssertEqual(titles[notes], "Grey box, green words")
        XCTAssertEqual(Set(titles.values).count, 7, "each has a name of its own")
        // Two greens with nothing else between them are told apart by what they are.
        var other = line; other.typed = .init(size: 17, weight: 500, ink: "#1ED0AA")
        let greens = named([line, other], { $0.facts }, by: ofBoxes)
        XCTAssertNotEqual(greens[line], greens[other])
        XCTAssertTrue(greens[other]?.contains("#1ED0AA") == true)
    }

    func testTheCommonestComeFirstAndTheOddOnesSayWhatTheyAreLike() throws {
        var noName = grey, bare = grey
        (noName.name, noName.nameWords) = (.none, nil)
        (bare.frame, bare.name, bare.nameWords, bare.typed, bare.isTall) = (.bare, .none, nil, line.typed, true)
        let sheet = compared(boxes(noName, 1, "Tax code", on: "tax") + boxes(line, 4, "Rate", on: "job") + boxes(grey, 9, "Amount", on: "bill") + boxes(bare, 1, "Notes", on: "shift"))
        XCTAssertEqual(sheet.groups.map(\.things.count), [9, 4, 1, 1])
        XCTAssertEqual(sheet.groups.map(\.isOdd), [false, false, true, true])
        XCTAssertEqual(sheet.groups[2].like, "Like “Grey box, dark words”, but with no name over it")
        XCTAssertNil(sheet.groups[3].like, "it is like none of them")
        XCTAssertEqual((sheet.count, sheet.forms).0, 15)
        // In a site with a few there is no telling which is odd.
        XCTAssertFalse(compared(boxes(grey, 3, "A", on: "a") + boxes(line, 1, "B", on: "b")).groups.contains(where: \.isOdd))
        XCTAssertEqual(compared([]).groups, [])
    }

    func testBoxesOfOneNameThatDontLookAlike() throws {
        var bare = line
        bare.frame = .bare
        let sheet = compared(boxes(grey, 1, "Notes", on: "add") + boxes(line, 1, "notes ", on: "bill") + boxes(bare, 1, "Notes", on: "edit") + boxes(grey, 1, "Job name", on: "x") + boxes(line, 1, "Job name", on: "y")
            + boxes(grey, 1, "Amount", on: "p") + boxes(grey, 1, "Amount", on: "q"))
        XCTAssertEqual(sheet.names.map(\.title), ["Notes", "Job name"], "the one with the most looks first, and none that are alike")
        XCTAssertEqual(sheet.names[0].groups.count, 3)
        XCTAssertEqual(sheet.names[0].things.map(\.source).sorted(), ["add0", "bill0", "edit0"])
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
        return pixels.withUnsafeBufferPointer { SiteGround(pixels: $0, width: width, height: height, scale: 1).frame(of: CGRect(x: 20, y: 25, width: 40, height: 12), in: CGRect(x: 18, y: 10, width: 44, height: 32)) }
    }

    func testAPictureStopsAtTheEdgeOfItsCard() {
        let width = 80, height = 60
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        // A header over the card, five points above the box.
        for y in 0..<5 { for x in 0..<width { pixels[(y * width + x) * 4] = 111; pixels[(y * width + x) * 4 + 1] = 45 } }
        let place = CGRect(x: 18, y: 10, width: 44, height: 32)
        let room = pixels.withUnsafeBufferPointer { SiteGround(pixels: $0, width: width, height: height, scale: 1).room(round: place, most: CGSize(width: 12, height: 10)) }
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

    // MARK: - Buttons

    private typealias Button = SiteFace
    private let filled = Button(ground: .filled("#6F2D80"), shape: .rounded(15), height: 36, words: .init(size: 15, weight: 600, ink: "#FFFFFF"))
    private func with(_ look: Button, _ change: (inout Button) -> Void) -> Button { var look = look; change(&look); return look }

    func testAButtonIsSaidInWords() {
        let outlined = with(filled) { ($0.ground, $0.words) = (.lined("#6F2D80"), .init(size: 15, weight: 600, ink: "#6F2D80")) }
        let alone = with(outlined) { ($0.ground, $0.shape, $0.height) = (.bare, nil, nil) }
        let tall = with(filled) { ($0.shape, $0.height) = (.full, 60) }, taller = with(tall) { $0.height = 62 }
        let gear = with(alone) { ($0.words, $0.symbol) = (nil, "#FFFFFF") }, soft = with(filled) { ($0.ground, $0.words) = (.filled("#EEE6F0"), .init(size: 14, weight: 600, ink: "#6F2D80")) }
        let titles = named([filled, outlined, alone, tall, taller, gear, soft], { $0.facts(isPressed: true) }, by: ofButtons)
        XCTAssertEqual(titles[filled], "Purple, white words, corners of 15")
        XCTAssertEqual(titles[outlined], "Purple outline, purple words")
        XCTAssertEqual(titles[alone], "Purple words, nothing under them")
        XCTAssertEqual(titles[tall], "Purple, white words, round ends, 60 high")
        XCTAssertEqual(titles[taller], "Purple, white words, round ends, 62 high")
        XCTAssertEqual(titles[gear], "A symbol, nothing under it")
        XCTAssertEqual(titles[soft], "Pale purple, purple words", "thinned so far it goes for a grey by itself")
        XCTAssertEqual(Button.ground("#EFEFEF"), "grey")
        func unlike(_ one: Button, _ other: Button) -> [String] { SiteCompared.unlike(one.facts(isPressed: true).filter { ofButtons.compare.contains($0.key) }, other.facts(isPressed: true)).words }
        XCTAssertEqual(unlike(taller, tall), ["2 points taller"])
        XCTAssertEqual(unlike(outlined, filled), ["a purple line round it", "purple words"])
    }

    func testAHairApartIsTheSame() {
        let near = with(filled) { ($0.ground, $0.shape, $0.height) = (.filled("#702D80"), .rounded(14), 35) }, own = with(filled) { $0.height = 39 }
        let line = with(filled) { ($0.ground, $0.words) = (.lined("#8A5798"), .init(size: 15, weight: 600, ink: "#6F2D80")) }
        let settled = Button.settled([filled, near, filled, own, line])
        XCTAssertEqual(settled[1], filled)
        XCTAssertEqual(settled[3].height, 39, "three points are no accident")
        XCTAssertEqual(settled[4].ground, .lined("#6F2D80"), "a thin line comes out paler than it is")
        XCTAssertEqual(Button.settled([with(filled) { $0.shape = .rounded(14) }], known: [10, 15, 16])[0], filled, "and goes by the corner that the site has")
    }

    private let shop = try! SiteDocument(data: Data(#"""
    {"pages":[{"id":"p1","slug":"home","title":"Home","masthead":{"style":"top","trailing":{"kind":"row","tap":{"open":{"page":"x"}},"children":[{"kind":"icon","sf":"gearshape","label":"Settings"}]}},
      "blocks":{"layout":"list","items":[
       {"id":"b1","type":"cards","props":{"cardStyle":"panel","items":[
         {"card":{"id":"a","title":"Hello","when":{"column":"x","equals":1},"buttons":[{"label":"Go","look":"filled","open":{"page":"x"}},{"label":"Later","look":"plain","close":true}],
           "layout":{"kind":"stack","children":[
             {"kind":"row","background":"primary","radius":"md","tap":{"run":"go"},"when":{"column":"y","equals":2},"disabled":{"column":"z","equals":1},"children":[{"kind":"spinner","when":{"column":"b","equals":1}},{"kind":"text","text":"{name}","style":"headline","when":{"column":"b","equals":1}},{"kind":"text","text":"Buy for {price|£#}","style":"headline","when":{"column":"b","equals":2}}]},
             {"kind":"row","tap":{"open":{"page":"x"}},"children":[{"kind":"text","text":"A line"},{"kind":"text","text":"of a list"},{"kind":"icon","sf":"chevron.right"}]},
             {"kind":"row","tap":{"open":{"page":"x"}},"children":[{"kind":"text","text":"More"},{"kind":"icon","sf":"chevron.right"}]},
             {"kind":"text","text":"Try again","tap":{"run":"go"}},{"kind":"text","text":"Only words"}]},
           "variants":[{"name":"second","buttons":[{"label":"Go","look":"filled","open":{"page":"y"}},{"label":"Later","look":"plain","close":true}]},{"name":"third","buttons":[{"label":"Stop","look":"outlined","run":"go"}]}]}},
         {"rows":{"query":"q","cardsBy":{"column":"k","cards":{"one":{"layout":{"kind":"text","text":"Try again","tap":{"run":"other"}}}}}}}]}},
       {"id":"b2","type":"actionButton","props":{"label":"Add","placement":"floating","visibleWhen":{"column":"x"}}},{"id":"b3","type":"actionButton","props":{"label":"Bar","placement":"toolbar"}},
       {"id":"b4","type":"layout","hidden":true,"props":{"root":{"kind":"text","text":"Hidden","tap":{"run":"go"}}}},
       {"id":"b5","type":"layout","props":{"root":{"kind":"stack","children":[{"kind":"icon","sf":"pause.fill","background":"primary","tap":{"run":"go"}},{"kind":"image","src":"x","tap":{"run":"go"}}]},"fallback":{"props":{"root":{"kind":"text","text":"Old","tap":{"run":"go"}}}}}}]}}],"mutations":[]}
    """#.utf8))

    private func meant(_ question: SiteQuestion) -> [SitePieces.Piece] { SitePieces.all(on: "p1", of: shop).filter { question.means($0.facts) != false } }

    func testWhereASitesButtonsAre() throws {
        let buttons = meant(ofButtons)
        XCTAssertEqual(buttons.map(\.title), ["Settings", "Buy for Price", "Try again", "Go", "Later", "Stop", "Add", "Pause"],
                       "no line of a list, no picture, none that is hidden or in iOS's bar or in place of another, and each once however often it is written")
        XCTAssertEqual(buttons[1].path, ["props", "items", 0, "card", "layout", "children", 0])
        XCTAssertEqual(buttons[1].words, buttons[1].path + ["children", 2, "text"], "of two that take turns, the one with words of its own")
        XCTAssertEqual(buttons[5].path, ["props", "items", 0, "card", "variants", 1, "buttons", 0])
        XCTAssertEqual(buttons[0].home.blockId, CmsMasthead.pageBlockId)
        XCTAssertEqual(buttons[2].twins, ["b1/props/items/1/rows/cardsBy/cards/one/layout"], "where else it is written")
        for button in buttons where !button.path.isEmpty { XCTAssertNotNil(shop.block(button.home).flatMap { CmsJSON.object($0)[button.path] }, "\(button.title) is where it says") }
        // It is drawn as it is when it can be pressed, and nothing else of its card is there.
        let drawn = SitePieces.specimens(of: buttons)
        guard case .card(let parts, "panel") = drawn[1].specimen.kind else { return XCTFail("its own card, in the look its block has") }
        XCTAssertNil(parts["title"]); XCTAssertNil(parts["when"])
        let own = try XCTUnwrap(parts["layout"]?.objectValue?["children"]?.arrayValue?.first?.objectValue)
        XCTAssertNil(own["when"]); XCTAssertNil(own["disabled"])
        XCTAssertEqual(own["children"]?.arrayValue?.count, 1)
        XCTAssertEqual(own.string("background"), "primary")
        XCTAssertEqual(drawn[1].specimen.row["price"], .number(12))
        XCTAssertEqual(drawn.flatMap(\.marks).map(\.piece.title).sorted(), buttons.map(\.title).sorted(), "and all of them are drawn")
    }

    /// Peter, 31 December 2026: "It’s not sounding very extensible". Nothing in the code knows what a heading is, or a symbol.
    func testAnythingCanBeAskedFor() {
        func titles(_ same: [String: [String]]) -> [String] { meant(SiteQuestion(id: "", name: "", same: same, compare: [])).map(\.title) }
        XCTAssertEqual(titles(["is": ["text"], "pressed": ["no"]]), ["Only words"])
        XCTAssertEqual(titles(["is": ["text"], "pressed": ["inside"], "set.style": ["headline"]]), ["Name", "Buy for Price"], "a setting is a fact like any other")
        XCTAssertEqual(titles(["is": ["image"]]).count, 1)
        XCTAssertEqual(titles(["is": ["card"], "set.cardStyle": ["panel"]]).count, 2)
        XCTAssertEqual(titles(["set.nothing": ["x"]]), [], "what a piece hasn't it can't be asked by")
        XCTAssertNil(SiteQuestion(id: "", name: "", same: ["size": ["17"]], compare: []).means(meant(ofButtons)[1].facts), "what only a drawing says isn't known before")
    }

    func testAQuestionIsMadeFromAPiece() throws {
        let words = try XCTUnwrap(meant(SiteQuestion(id: "", name: "", same: ["is": ["text"], "pressed": ["no"]], compare: [])).first)
        let facts = words.facts.with(SiteFace(ground: .bare, words: .init(size: 17, weight: 600, ink: "#373635")).facts(isPressed: false))
        var question = SiteQuestion(like: facts)
        XCTAssertEqual(question.same, ["is": ["text"], "pressed": ["no"], "size": ["17"]], "for words their size is a part of what they are")
        XCTAssertEqual(question.compare, ["ink", "weight"])
        XCTAssertEqual(question.title(facts), "Text, size 17")
        XCTAssertEqual(question.way(of: "place"), .ignore)
        question.set(try XCTUnwrap(facts["size"]), to: .compare)
        XCTAssertNil(question.same["size"]); XCTAssertEqual(question.compare.last, "size")
        question.set(try XCTUnwrap(facts["size"]), to: .ignore)
        XCTAssertFalse(question.compare.contains("size"))
        XCTAssertEqual(try JSONDecoder().decode(SiteQuestion.self, from: JSONEncoder().encode(question)), question, "and is kept")
        XCTAssertEqual(SiteQuestion.own.map(\.id), ["buttons", "boxes"])
    }

    /// A button drawn by iOS's own shapes, as large as `size` in the middle of a card, at three pixels to a point.
    private func drawn(_ size: CGSize, at origin: CGPoint = CGPoint(x: 20, y: 20), corner: CGFloat, circular: Bool = false, line: CGFloat? = nil, shadow: Bool = false, words: CGRect? = nil) -> (ground: Button.Ground, shape: Button.Shape?, frame: CGRect) {
        let scale: CGFloat = 3, width = Int((size.width + 40) * scale), height = Int((size.height + 40) * scale)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: scale, y: -scale)
        let place = CGRect(origin: origin, size: size), ink = CGColor(srgbRed: 111 / 255, green: 45 / 255, blue: 128 / 255, alpha: 1)
        if shadow { context.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: CGColor(gray: 0, alpha: 0.25)) }
        context.addPath(Path(roundedRect: line.map { place.insetBy(dx: $0 / 2, dy: $0 / 2) } ?? place, cornerRadius: corner - (line ?? 0) / 2, style: circular ? .circular : .continuous).cgPath)
        if let line { context.setStrokeColor(ink); context.setLineWidth(line); context.strokePath() } else { context.setFillColor(ink); context.fillPath() }
        context.setShadow(offset: .zero, blur: 0, color: nil)
        if let words { context.setFillColor(line == nil ? CGColor(gray: 1, alpha: 1) : ink); for x in stride(from: words.minX, to: words.maxX, by: 4) { context.fill(CGRect(x: x, y: words.minY, width: 2, height: words.height)) } }
        let pixels = context.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        return SiteGround(pixels: UnsafeBufferPointer(start: pixels, count: width * height * 4), width: width, height: height, scale: scale).button(words, in: place)
    }

    func testAButtonIsMeasuredOffItsDrawing() {
        let words = CGRect(x: 34, y: 29, width: 60, height: 18)
        for corner in [6, 10, 15] as [CGFloat] {
            for origin in [CGPoint(x: 20, y: 20), CGPoint(x: 20.4, y: 20.2)] {
                let seen = drawn(CGSize(width: 90, height: 36), at: origin, corner: corner, words: words)
                XCTAssertEqual(seen.ground, .filled("#6F2D80"))
                guard case .rounded(let by)? = seen.shape else { XCTFail("\(corner) came out as \(String(describing: seen.shape))"); continue }
                XCTAssertEqual(CGFloat(by), corner, accuracy: 1)
                XCTAssertEqual(seen.frame.height, 36, accuracy: 0.4)
            }
        }
        XCTAssertEqual(drawn(CGSize(width: 90, height: 36), corner: 0, words: words).shape, .square)
        XCTAssertEqual(drawn(CGSize(width: 90, height: 36), corner: 18, words: words).shape, .full)
        XCTAssertEqual(drawn(CGSize(width: 90, height: 36), corner: 18, circular: true, words: words).shape, .full)
        // Its words run from one round end to the other.
        let long = drawn(CGSize(width: 200, height: 62), corner: 31, words: CGRect(x: 30, y: 41, width: 180, height: 20))
        XCTAssertEqual(long.shape, .full)
        XCTAssertEqual(long.frame.height, 62, accuracy: 0.4)
        // A round one with a symbol, over its shadow.
        let round = drawn(CGSize(width: 56, height: 56), corner: 28, circular: true, shadow: true)
        XCTAssertEqual(round.shape, .full)
        XCTAssertEqual(round.frame.height, 56, accuracy: 1)
        // A line round it, and words with nothing.
        let line = drawn(CGSize(width: 90, height: 36), corner: 15, line: 1, words: words)
        XCTAssertEqual(line.ground, .lined("#6F2D80"))
        guard case .rounded(let by)? = line.shape else { return XCTFail("\(String(describing: line.shape))") }
        XCTAssertEqual(by, 15, accuracy: 2)
        XCTAssertEqual(drawn(CGSize(width: 90, height: 36), corner: 0, line: 0.001, words: words).ground, .bare)
    }
}
