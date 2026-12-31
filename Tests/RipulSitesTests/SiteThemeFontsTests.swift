import XCTest
import RipulCmsCore
@testable import RipulSites

/// The fonts of a theme in its editor, by name: what each is on every device and why, the words for that, and changing it so that
/// nothing is written that needn't be.
final class SiteThemeFontsTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }
    private func site(_ theme: String) -> SiteDocument { SiteDocument(json: ["theme": json(theme)]) }
    private let wac = #"{"typography":{"fontFamily":"Avenir Next, Avenir, Nunito Sans, sans-serif"}}"#

    private func said(_ site: SiteDocument, _ name: String = "brand", before: SiteDocument? = nil) -> [String] {
        let fonts = site.themeFonts
        return CmsThemePlatform.allCases.map { "\(SiteThemeFonts.family(fonts.read.found(name, on: $0), on: $0)): \(fonts.why(name, on: $0, madeFor: fonts.madeFor(name, on: $0, before: before?.themeFonts)))" }
    }

    // MARK: What each is, with nothing written

    func testASiteThatSaysNothingIsWhole() {
        XCTAssertEqual(said(site(wac)), ["Avenir Next: The site is designed on it", "Nunito Sans: Chosen for you", "Nunito Sans: Chosen for you, where a device has no Avenir Next"])
        XCTAssertEqual(said(site(wac), "heading"), said(site(wac)), "headings follow it")
        XCTAssertEqual(said(site(#"{"typography":{"fontFamily":"Lora, serif"}}"#)), ["Lora: The site is designed on it", "Lora: The same", "Lora: The same"])
        XCTAssertEqual(said(site(#"{"typography":{"fontFamily":"Futura"}}"#))[1], "Jost: Chosen for you, at 107%")
        XCTAssertEqual(said(site(#"{"typography":{"fontFamily":"Optima, sans-serif"}}"#))[1], "Roboto: Nothing stands in for Optima")
        XCTAssertEqual(said(site(#"{"typography":{"fontFamily":"freight-sans-pro, \"Source Sans 3\", sans-serif"}}"#))[1], "Source Sans 3: Next in the site’s own list")
        XCTAssertEqual(said(site(#"{"designedFor":"android","fonts":{"brand":"Roboto"}}"#)), ["Roboto: The same", "Roboto: The site is designed on it", "Roboto: The same"])
        XCTAssertEqual(said(site("{}")).map { $0.prefix(while: { $0 != ":" }) }, ["San Francisco", "Roboto", "The browser’s own"])
    }

    func testAFontIsKnownByItsName() {
        let fonts = site(#"{"fonts":{"brand":"Lora","figures":"Menlo","heading":{"ios":"Inter"}},"typography":{"styles":{"caption":{"fontFamily":"figures, Menlo"},"overline":{"fontFamily":"figures"},"h1":{"fontFamily":"figures"},"subtitle1":{"fontFamily":"figures"}}}}"#).themeFonts
        XCTAssertEqual(fonts.all.map { "\(SiteThemeFonts.title($0.name)): \(fonts.uses($0))" }, ["Brand font: Every word, but where another font is named", "Heading font: Page titles and headings", "Figures font: Captions, Heading 1 and 2 more"])
        XCTAssertEqual(site(wac).themeFonts.all.map { "\(SiteThemeFonts.title($0.name)): \($0.follows.map(SiteThemeFonts.title) ?? site(wac).themeFonts.uses($0))" }, ["Brand font: Every word on the site", "Heading font: Brand font"])
    }

    // MARK: Saying something

    func testWhatIsChosenIsWrittenAsShortAsItCanBe() {
        var site = site(wac)
        let path: [SiteKey] = ["theme", "fonts"]
        XCTAssertTrue(site.say(CmsFontThere("Lato"), of: "brand", on: .android))
        XCTAssertEqual(site[path], json(#"{"brand":{"ios":"Avenir Next","android":"Lato"}}"#))
        XCTAssertEqual(site[["theme", "typography"]], json(wac)[["typography"]], "apps from before fonts had names draw as they did")
        XCTAssertEqual(said(site)[1], "Lato: Your choice")
        XCTAssertFalse(site.say(CmsFontThere("Lato"), of: "brand", on: .android))
        XCTAssertTrue(site.say(CmsFontThere("Lato", size: 1.04), of: "brand", on: .android))
        XCTAssertEqual(said(site)[1], "Lato: Your choice, at 104%")
        XCTAssertTrue(site.say(CmsFontThere("Nunito Sans"), of: "brand", on: .web))
        XCTAssertEqual(said(site)[2], "Nunito Sans: Your choice, for everybody")
        XCTAssertTrue(site.say(CmsFontThere(names: ["Avenir Next", "Lato"]), of: "brand", on: .web))
        XCTAssertEqual(said(site)[2], "Lato: Your choice, where a device has no Avenir Next")
        XCTAssertEqual(site.themeFonts.exceptions("brand"), [.android, .web])
        // What we would choose is no choice, and what is empty goes.
        XCTAssertTrue(site.say(CmsFontThere(names: ["Avenir Next", "Nunito Sans"], size: 1), of: "brand", on: .web))
        XCTAssertEqual(site[path], json(#"{"brand":{"ios":"Avenir Next","android":{"family":"Lato","size":1.04}}}"#))
        XCTAssertTrue(site.say(CmsFontThere("Nunito Sans"), of: "brand", on: .android))
        XCTAssertEqual(site.themeJSON, json(wac), "as if nothing had been said")
        XCTAssertFalse(site.say(CmsFontThere("Lato"), of: "brand", on: .ios), "it is designed there")
        XCTAssertFalse(site.say(CmsFontThere("Lato"), of: "heading", on: .android), "that follows another, and is changed there")
        // An app can have the font in it, which only its author knows.
        XCTAssertTrue(site.say(CmsFontThere("Avenir Next"), of: "brand", on: .android))
        XCTAssertEqual(said(site)[1], "Avenir Next: Built into the app")
    }

    // MARK: Another font for a name

    func testAnotherFontLeavesWhatWasChosenForAPlatform() {
        let before = site(#"{"typography":{"fontFamily":"Avenir Next, sans-serif"},"fonts":{"brand":{"ios":"Avenir Next","android":"Lato","about":"Every word"}}}"#)
        var site = before
        XCTAssertTrue(site.useFont("Baskerville", for: "brand"))
        XCTAssertEqual(site.themeJSON, json(#"{"typography":{"fontFamily":"Baskerville, Libre Baskerville, serif"},"fonts":{"brand":{"ios":"Baskerville","android":"Lato","about":"Every word"}}}"#))
        XCTAssertEqual(said(site, before: before), ["Baskerville: The site is designed on it", "Lato: Your choice for Avenir Next. Does it go with Baskerville?", "Libre Baskerville: Chosen for you, where a device has no Baskerville, at 80%"])
        XCTAssertFalse(site.useFont("Baskerville", for: "brand"))
        // Chosen again for this one, it is not asked about.
        XCTAssertTrue(site.say(CmsFontThere("Lora"), of: "brand", on: .android))
        XCTAssertEqual(said(site, before: before)[1], "Lora: Your choice")
    }

    func testAFontNobodyNamedIsNamedOnceThereIsSomethingToSay() {
        // Another font alone is what a list can say, as it always did.
        var site = site(wac)
        XCTAssertTrue(site.useFont("Source Sans 3", for: "brand"))
        XCTAssertEqual(site.themeJSON, json(#"{"typography":{"fontFamily":"\"Source Sans 3\", sans-serif"}}"#))
        var none = self.site("{}")
        XCTAssertTrue(none.useFont("Lora", for: "brand"))
        XCTAssertEqual(none.themeJSON, json(#"{"typography":{"fontFamily":"Lora, serif"}}"#))

        // The styles that list it have it by its name from then on.
        var styled = self.site(#"{"typography":{"fontFamily":"freight-sans-pro, \"Source Sans 3\", sans-serif","styles":{"h1":{"fontFamily":"Playfair Display, serif","fontSize":"30px"},"body1":{"fontFamily":"freight-sans-pro"}}}}"#)
        XCTAssertTrue(styled.say(CmsFontThere("Inter"), of: "brand", on: .android))
        XCTAssertTrue(styled.say(CmsFontThere("Lora"), of: "heading", on: .web))
        XCTAssertEqual(styled[["theme", "fonts"]], json(#"{"brand":{"ios":"freight-sans-pro, \"Source Sans 3\"","android":"Inter"},"heading":{"ios":"Playfair Display","web":"Lora"}}"#))
        XCTAssertEqual(styled[["theme", "typography", "styles"]], json(#"{"h1":{"fontFamily":"heading, Playfair Display, serif","fontSize":"30px"},"body1":{"fontFamily":"brand, freight-sans-pro"}}"#))
        XCTAssertTrue(styled.useFont("Georgia", for: "heading"))
        XCTAssertEqual(styled[["theme", "typography", "styles", "h1", "fontFamily"]], .string("heading, Georgia, Gelasio, serif"))
    }

    func testHeadingsHaveTheirOwnAndFollowAgain() {
        var site = site(wac)
        XCTAssertTrue(site.useFont("Georgia", for: "heading"))
        XCTAssertEqual(site[["theme", "typography", "headingFontFamily"]], .string("Georgia, Gelasio, serif"))
        XCTAssertEqual(site[["theme", "fonts"]], json(#"{"heading":"Georgia"}"#), "by name, so a page's title has it too")
        XCTAssertNil(site.themeFonts.font("heading")?.follows)
        XCTAssertTrue(site.say(CmsFontThere("Lora"), of: "heading", on: .android))
        XCTAssertEqual(site[["theme", "fonts"]], json(#"{"heading":{"ios":"Georgia","android":"Lora"}}"#))
        XCTAssertTrue(site.followFont("heading", "brand"))
        XCTAssertEqual(site.themeJSON, json(wac))
        XCTAssertFalse(site.followFont("heading", "brand"))
    }

    func testDesignedOnAnotherEachNameKeepsWhatItIsThere() {
        var site = site(#"{"typography":{"fontFamily":"Avenir Next, Nunito Sans, sans-serif"},"fonts":{"brand":{"ios":"Avenir Next","android":"Lato"}}}"#)
        XCTAssertTrue(site.design(on: .android)); XCTAssertFalse(site.design(on: .android))
        XCTAssertEqual(site.themeJSON, json(#"{"designedFor":"android","typography":{"fontFamily":"Lato, sans-serif"},"fonts":{"brand":{"ios":"Avenir Next","android":"Lato"}}}"#))
        XCTAssertEqual(said(site), ["Avenir Next: Your choice", "Lato: The site is designed on it", "Lato: The same"])
        XCTAssertTrue(site.design(on: .ios))
        XCTAssertNil(site[["theme", "designedFor"]])
        XCTAssertEqual(said(site)[1], "Lato: Your choice")
    }

    // MARK: To choose from

    func testOnlyFontsThatWillBeThereAreOffered() {
        let fonts = site(wac).themeFonts
        let android = fonts.shelves(for: "brand", on: .android, own: ["Brand Sans"])
        XCTAssertEqual(android.map(\.title), ["Closest to Avenir Next", "The site’s own files", "Built into the app", "On every Android phone", "Free, plain", "Free, with serifs", "Free, for code"])
        XCTAssertEqual(android.flatMap(\.choices).filter(\.isChosen).map(\.id), ["Nunito Sans"])
        let names = android.flatMap(\.choices).map(\.id)
        XCTAssertEqual(names.count, Set(names).count, "each once")
        for name in names where !["Brand Sans", "Avenir Next"].contains(name) { XCTAssertTrue(fonts.read.canHave(name, on: .android), name) }
        XCTAssertTrue(fonts.shelves(for: "brand", on: .ios, own: []).first?.choices.first?.isChosen == true)
        XCTAssertEqual(fonts.shelves(for: "brand", on: .web, own: [], finding: "source  se").flatMap(\.choices).map(\.id), ["Source Serif 4"])
        // A heading can be whatever the brand is, which is what it is now.
        let heading = fonts.shelves(for: "heading", on: .ios, own: [])
        XCTAssertEqual(heading.first?.choices, [.init(id: "brand", title: "Brand font", note: "Avenir Next, and whatever it becomes", isChosen: true, isName: true)])
        XCTAssertEqual(heading.flatMap(\.choices).filter(\.isChosen).count, 1)
        // Whatever is chosen for the site has something to stand in for it wherever it is missing.
        for apple in SiteThemeFonts.apples { XCTAssertNotNil(CmsFreeFonts.standIns[apple.lowercased()], apple) }
    }

    // MARK: What a draft changes

    private func changes(_ live: SiteDocument, _ draft: SiteDocument) -> [SiteThemeChange] { SiteThemeChange.between(live.themeJSON, draft.themeJSON) }

    func testEachChangeOfAFontIsSaidByItsName() {
        let live = site(#"{"typography":{"fontFamily":"Avenir Next, sans-serif","headingFontFamily":"Georgia","headingWeight":700}}"#)
        var draft = live
        XCTAssertTrue(draft.say(CmsFontThere("Lato"), of: "brand", on: .android))
        XCTAssertTrue(draft.say(CmsFontThere("Nunito Sans", size: 0.98), of: "brand", on: .web))
        XCTAssertTrue(draft.useFont("Lora", for: "heading"))
        XCTAssertEqual(changes(live, draft).map(\.line), [
            "On Android, Brand font is Lato instead of Nunito Sans",
            "On the web, Brand font is Nunito Sans at 98% for everybody instead of Nunito Sans where Avenir Next is missing",
            "Heading font is Lora instead of Georgia",
        ])
        XCTAssertEqual(changes(draft, live).first?.line, "On Android, Brand font is Nunito Sans instead of Lato")
        // The rest of a theme's type is told apart from its fonts.
        draft.set(["theme", "typography", "headingWeight"], to: .number(800))
        XCTAssertTrue(changes(live, draft).map(\.line).contains("The theme's typography changed"))
        XCTAssertTrue(draft.design(on: .web))
        XCTAssertTrue(changes(live, draft).map(\.line).contains("The site is designed on the web instead of iPhone"))
    }

    func testWhatStaysOnAnotherPlatformIsPointedOut() {
        let live = site(#"{"typography":{"fontFamily":"Avenir Next"},"fonts":{"brand":{"ios":"Avenir Next","android":"Lato"}}}"#)
        var draft = live
        XCTAssertTrue(draft.useFont("Futura", for: "brand"))
        XCTAssertEqual(changes(live, draft).map(\.line), ["Brand font is Futura instead of Avenir Next. Android keeps Lato"])
        XCTAssertTrue(draft.followFont("heading", "brand") == false)
        XCTAssertTrue(draft.useFont("Georgia", for: "heading"))
        XCTAssertEqual(changes(live, draft).last?.line, "Heading font is Georgia instead of following Brand font")
        XCTAssertEqual(changes(draft, live).last?.line, "Heading font follows Brand font instead of being Georgia")
    }

    func testEachIsTakenBackByItself() throws {
        let live = site(#"{"typography":{"fontFamily":"Avenir Next, Avenir, sans-serif","headingFontFamily":"Georgia"},"fonts":{"brand":{"ios":"Avenir Next","android":"Lato"}}}"#)
        var draft = live
        XCTAssertTrue(draft.say(CmsFontThere("Inter"), of: "heading", on: .android))
        XCTAssertTrue(draft.useFont("Futura", for: "brand"))
        XCTAssertTrue(draft.say(CmsFontThere("Outfit"), of: "brand", on: .web))
        let all = changes(live, draft)
        XCTAssertEqual(all.map(\.line), ["Brand font is Futura instead of Avenir Next. Android keeps Lato", "On the web, Brand font is Outfit for everybody instead of Nunito Sans where Avenir Next is missing", "On Android, Heading font is Inter instead of Gelasio"])
        for change in all {
            XCTAssertEqual(SiteThemeChange.between(live.themeJSON, change.undone(live: live.themeJSON, draft: draft.themeJSON)).map(\.id), all.map(\.id).filter { $0 != change.id }, change.line)
            XCTAssertEqual(SiteThemeChange.between(live.themeJSON, change.alone(live: live.themeJSON, draft: draft.themeJSON)).map(\.id), [change.id], change.line)
        }
        XCTAssertEqual(all.first?.undone(live: live.themeJSON, draft: draft.themeJSON)[["typography", "fontFamily"]], .string("Avenir Next, Avenir, sans-serif"), "the list as it was")
        XCTAssertEqual(all.last?.platform, .android)
        // All of them taken back, in any order, is the live one.
        for order in [all, all.reversed()] { XCTAssertEqual(order.reduce(draft.themeJSON) { $1.undone(live: live.themeJSON, draft: $0) }, live.themeJSON) }
    }

    func testAFirstFontIsSaidToBeOne() {
        var draft = site("{}")
        XCTAssertTrue(draft.useFont("Lora", for: "brand"))
        XCTAssertEqual(changes(site("{}"), draft).map(\.line), ["Brand font is Lora instead of each device’s own"])
        XCTAssertEqual(changes(site("{}"), draft).first?.undone(live: json("{}"), draft: draft.themeJSON), json("{}"))
        XCTAssertEqual(changes(draft, draft).count, 0)
    }
}
