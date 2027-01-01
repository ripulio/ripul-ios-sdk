import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Masthead styles, a page's masthead and how a form opens, against the table
/// both renderers share: `chrome-extension/packages/shared-types/src/cmsMasthead.cases.json`
/// (the web runs the same file in cmsMasthead.test.ts).
final class CmsMastheadTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsMasthead.cases.json", from: #filePath)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ any: Any?) -> T? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func cases(_ key: String) throws -> [[String: Any]] {
        let list = try Self.table.get()[key] as? [[String: Any]] ?? []
        XCTAssertFalse(list.isEmpty, "the table has \(key) cases")
        return list
    }

    func testLeadingControlGroupRequiresInlinePlacementAndLeadingStyle() {
        var style = CmsMasthead.Style()
        XCTAssertFalse(style.placingTitle("navigationBar").leadingTitle)
        style.barTitleLeading = true
        XCTAssertFalse(style.placingTitle(nil).leadingTitle)
        XCTAssertFalse(style.placingTitle("band").leadingTitle)
        XCTAssertTrue(style.placingTitle("navigationBar").leadingTitle)
    }

    func testStyles() throws {
        for c in try cases("styles") {
            let name = c["name"] as! String
            let theme = decode(CmsPortalThemeConfig.self, c["theme"])
            let got = CmsMasthead.style(theme, named: c["style"] as? String)
            let expect = c["expect"] as! [String: Any]
            if let v = expect["titlePlacement"] as? String { XCTAssertEqual(got.titlePlacement, v, name) }
            if let v = expect["name"] as? String { XCTAssertEqual(got.name, v, name) }
            if let v = expect["fill"] as? String { XCTAssertEqual(got.fill?.rawValue ?? "gradient", v, name) }
            if let v = expect["text"] as? String { XCTAssertEqual(got.text.rawValue, v, name) }
            if let v = expect["align"] as? String { XCTAssertEqual(got.centred ? "center" : "leading", v, name) }
            if let v = expect["scroll"] as? String { XCTAssertEqual(got.scroll, v, name) }
            if let v = expect["cut"] as? String { XCTAssertEqual(got.cut, v, name) }
            for (key, path) in [("titleSize", \CmsMasthead.Style.titleSize), ("height", \.height), ("overlap", \.overlap),
                                ("padding", \.padding), ("subtitleOpacity", \.subtitleOpacity), ("titleWeight", \.titleWeight),
                                ("subtitleSize", \.subtitleSize)] {
                if let v = expect[key] as? Double { XCTAssertEqual(got[keyPath: path], v, "\(name): \(key)") }
            }
        }
    }

    func testPages() throws {
        for c in try cases("pages") {
            let name = c["name"] as! String
            let blocks = decode(CmsPageBlocks.self, c["blocks"])
            let masthead = decode(CmsJSON.self, c["masthead"])
            let theme = decode(CmsPortalThemeConfig.self, c["theme"])
            let out = CmsMasthead.withMasthead(blocks, masthead: masthead, title: c["title"] as? String, theme: theme, pushed: true)
            var list = out
            if let slot = c["expectSlot"] as? String, case .sidebar(_, let slots, _)? = out { list = slots[slot] }
            guard case .list(let items, _)? = list, let first = items.first else { return XCTFail(name) }
            XCTAssertEqual(first.id, c["expectFirst"] as? String, name)
            if let props = decode([String: CmsJSON].self, c["expectProps"]) {
                for (k, v) in props { XCTAssertEqual(first.props[k], v, "\(name): \(k)") }
            }
            if let frame = c["expectFrame"] as? [String: Any] {
                XCTAssertEqual(first.frame?.bleed, frame["bleed"] as? Bool, name)
                XCTAssertEqual(first.frame?.pin, frame["pin"] as? String, name)
                XCTAssertEqual(first.frame?.overlap, frame["overlap"] as? Double, name)
                XCTAssertEqual(first.frame?.pinKeep, frame["pinKeep"] as? Double, name)
                XCTAssertEqual(first.frame?.pinUnder, frame["pinUnder"] as? String, name)
                XCTAssertEqual(first.frame?.pinAway, frame["pinAway"] as? Bool, name)
            }
        }
    }

    /// The title and what is under it, by the row of the header's list: the same words on the web and here.
    func testWhatARowHasAHeaderSay() throws {
        for c in try cases("record") {
            let record = decode([String: CmsJSON].self, c["record"]) ?? [:], row = decode([String: CmsJSON].self, c["row"]) ?? [:]
            XCTAssertEqual(CmsMasthead.says(c["text"] as! String, in: record, row: row) ?? "", c["says"] as? String, c["name"] as! String)
        }
    }

    func testPresentation() throws {
        for c in try cases("presentation") {
            let name = c["name"] as! String
            let theme = decode(CmsPortalThemeConfig.self, c["theme"])
            let form = (c["form"] as? [String: Any])?["presentation"] as? String
            let got = CmsMasthead.presentation(form: form, theme: theme, viewer: c["viewer"] as? String)
            XCTAssertEqual(got.rawValue, c["expect"] as? String, name)
        }
    }

    func testAppliedPageHidesItsTitleAndRunsOnce() throws {
        let json = #"{"id":"p","slug":"account","title":"Account","bodyType":"blocks","masthead":true,"blocks":{"layout":"list","items":[{"id":"a","type":"cards","props":{}}]}}"#
        let page = try JSONDecoder().decode(CmsPage.self, from: Data(json.utf8))
        let once = CmsMasthead.applied(page, theme: nil)
        let twice = CmsMasthead.applied(once, theme: nil)
        XCTAssertEqual(once.titleDisplay, "hidden")
        guard case .list(let items, _)? = twice.blocks else { return XCTFail() }
        XCTAssertEqual(items.map(\.id), ["page_masthead", "a"])
    }

    /// The slim one a page has for when it is scrolled is drawn over it, so it takes no place among its blocks and hides no title.
    func testASlimHeaderForWhenAPageIsScrolled() throws {
        func page(_ more: String) throws -> CmsPage { try JSONDecoder().decode(CmsPage.self, from: Data(#"{"id":"p","slug":"home","title":"Home","bodyType":"blocks","blocks":{"layout":"list","items":[]}\#(more)}"#.utf8)) }
        let own = try page(#","scrolledMasthead":{"style":"slim","title":"Good {timeOfDay}","body":{"kind":"text","text":"a"},"titlePlacement":"navigationBar","scroll":"under","cut":"straight","actions":[{"label":"a","actionType":"openSidebar"}]}"#)
        let band = try XCTUnwrap(CmsMasthead.scrolledBlock(own))
        XCTAssertEqual(band.type, "masthead"); XCTAssertEqual(Set(band.props.keys), ["style", "title", "body"]); XCTAssertEqual(band.props.string("title"), "Good {timeOfDay}")
        XCTAssertEqual(CmsMasthead.applied(own, theme: nil), own, "nothing of it is in the page")
        XCTAssertEqual(try CmsMasthead.scrolledBlock(page(#","scrolledMasthead":true"#))?.props, ["title": .string("Home")])
        // A row can be for what it holds alone, with no words of its own to fill.
        XCTAssertEqual(try CmsMasthead.scrolledBlock(page(#","scrolledMasthead":{"title":"","record":{"querySlug":"me"},"body":{"kind":"text","text":"{name}"}}"#))?.props.object("record")?.string("querySlug"), "me")
        XCTAssertNil(try CmsMasthead.scrolledBlock(page(#","scrolledMasthead":{"record":{"querySlug":"me"}}"#))?.props["record"])
        for none in ["", #","scrolledMasthead":false"#, #","scrolledMasthead":null"#, #","scrolledMasthead":"""#] { XCTAssertNil(try CmsMasthead.scrolledBlock(page(none)), none) }
    }

    /// A calendar as wide as the screen right under a header in the site's gradient goes on with it.
    @MainActor func testWhatGoesOnWithAHeadersGradient() throws {
        func next(_ masthead: String, _ blocks: String, theme: String = #"{"mastheads":{"flat":{"fill":"color.primary"},"brand":{"fill":"gradient"}}}"#) throws -> String? {
            let page = try JSONDecoder().decode(CmsPage.self, from: Data(#"{"id":"p","slug":"month","title":"Month","bodyType":"blocks","masthead":\#(masthead),"blocks":{"layout":"list","items":[\#(blocks)]}}"#.utf8))
            let config = try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(theme.utf8))
            let shown = CmsMasthead.applied(page, theme: config, pushed: true)
            let header = try XCTUnwrap(CmsLevers.firstBlock(shown.blocks))
            XCTAssertEqual(header.id, CmsMasthead.pageBlockId)
            return CmsPageBody.goesOn(from: header, in: shown.blocks, frame: shown.blocks?.containerFrame, theme: config)
        }
        let wide = #"{"id":"c","slug":"c","type":"simpleCalendar","props":{},"frame":{"bleed":true}}"#, card = #"{"id":"t","slug":"t","type":"cards","props":{}}"#
        XCTAssertEqual(try next(#"{"style":"brand"}"#, wide + "," + card), "c")
        XCTAssertNil(try next(#"{"style":"flat"}"#, wide), "a header in one colour")
        XCTAssertNil(try next(#"{"style":"brand"}"#, card + "," + wide), "not right under it")
        XCTAssertNil(try next(#"{"style":"brand"}"#, ""), "nothing under it")
        XCTAssertNil(CmsPageBody.goesOn(from: nil, in: nil, frame: nil, theme: nil))
    }

    func testFormDecodesPresentation() throws {
        let form = try JSONDecoder().decode(CmsFormDef.self, from: Data(#"{"presentation":"page","masthead":false,"subtitle":"{n} days"}"#.utf8))
        XCTAssertEqual(form.presentation, "page")
        XCTAssertTrue(form.mastheadOff)
        XCTAssertEqual(form.subtitle, "{n} days")
        let again = try JSONDecoder().decode(CmsFormDef.self, from: JSONEncoder().encode(form))
        XCTAssertTrue(again.mastheadOff)
    }

    func testBuiltInSlotsInTheBand() {
        CmsLevers.now = { ISO8601DateFormatter().date(from: "2026-10-30T09:00:00Z")! }
        defer { CmsLevers.now = { Date() } }
        XCTAssertEqual(CmsMastheadBand.fill("Hi {unknown}"), "Hi {unknown}")
        XCTAssertFalse(CmsMastheadBand.fill("{today|yyyy}").contains("{"))
    }

    /// What stands at the trailing edge is a button of the system's bar where that lies over the band, so one that isn't to be shown
    /// may not leave an empty one.
    @MainActor func testATrailingPartThatIsNotToBeShownTakesNoPlace() throws {
        let runtime = CmsRuntime(cmsId: "test", client: CmsClient(config: CmsClientConfig(getToken: { nil }, baseUrl: "https://example.invalid", origin: "https://example.invalid")))
        let node = try JSONDecoder().decode(CmsJSON.self, from: Data(#"{"kind":"row","when":{"column":"can_change","equals":true},"children":[]}"#.utf8))
        XCTAssertTrue(CmsMastheadBlockView.shows(node, row: ["can_change": .bool(true)], runtime: runtime))
        XCTAssertFalse(CmsMastheadBlockView.shows(node, row: ["can_change": .bool(false)], runtime: runtime))
        XCTAssertFalse(CmsMastheadBlockView.shows(node, row: [:], runtime: runtime))
        XCTAssertTrue(CmsMastheadBlockView.shows(.object(["kind": .string("row")]), row: [:], runtime: runtime))
    }

    /// The site's Back button is everybody's, unless it lets each person choose. A site that says nothing leaves it to them.
    func testTheSiteChoosesTheBackButton() throws {
        func back(_ theme: String, _ viewer: String?) throws -> CmsMasthead.BackStyle {
            CmsMasthead.BackStyle.of(try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(theme.utf8)), viewer: viewer)
        }
        let fixed = #"{"backButton":{"default":"arrow"}}"#, open = #"{"backButton":{"default":"arrow","viewerChoice":true}}"#
        for viewer in [nil, "", "native", "arrow"] { XCTAssertEqual(try back(fixed, viewer), .arrow, "an old choice no longer counts") }
        XCTAssertEqual(try back(open, "native"), .native)
        for viewer in [nil, "", "a word from later"] { XCTAssertEqual(try back(open, viewer), .arrow) }
        for (viewer, own) in [(nil, .native), ("", .native), ("arrow", .arrow)] as [(String?, CmsMasthead.BackStyle)] { XCTAssertEqual(try back("{}", viewer), own, "as before") }
        XCTAssertEqual(try back(#"{"backButton":{"default":"swipe"}}"#, "arrow"), .native, "an unknown one is iOS's")
        XCTAssertEqual(CmsMasthead.BackStyle.of(nil, viewer: "arrow"), .arrow)
    }

}
