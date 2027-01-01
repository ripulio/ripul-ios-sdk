import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// The theme editor's model (Sites/Theme): what follows what, where it is used, what an edit does to the
/// theme, what a draft changed, and whether words can be read.
final class SiteThemeTests: XCTestCase {
    /// WACNext's colours, less the ones that make no difference here.
    private let theme = """
    {"primitives":{"plum":"#6F2D80","lilac":"#A17AB1","teal":"#12CEA8","orange":"#E67B19","rust":"#B65D1F","ink":"#373635","grey":"#878686","white":"#FFFFFF","mist":"#EFEFEF","spare":"#123456"},
     "palette":{"primary":"plum","accent":"teal","success":"accent","warning":"orange","text":"ink","mutedText":"grey","paper":"white","background":"mist"},
     "darkPalette":{"primary":"lilac"},
     "semantic":{"recordScheduled":{"light":"lilac","about":"A shift that is planned"},"recordPending":"warning","recordPendingText":{"light":"rust","dark":"orange"},"onBand":"white","link":"accent"},
     "components":{"tabBar.selected":"accent","form.save":"primary","link":"accent"},
     "gradient":{"stops":["plum","lilac"],"angle":45},
     "typography":{"fontFamily":"Avenir Next"},
     "cardStyles":{"surface":{"surface":{"fill":"paper"},"title":{"color":"text"},"lines":{"color":"mutedText"}}}}
    """
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }
    private var site: SiteDocument { SiteDocument(json: ["id": .string("cms_1"), "theme": json(theme)]) }
    private func map(_ site: SiteDocument, dark: Bool = false) -> SiteThemeMap { SiteThemeMap(theme: site.themeJSON, dark: dark) }

    // MARK: - How far a change goes

    private func reach(_ item: String, _ theme: String? = nil) -> SiteThemeReach { SiteThemeReach(item: item, theme: json(theme ?? self.theme), isDark: false) }

    /// As many choices as there are steps that make a difference, from a flat theme and from a deep one.
    func testTheChoicesAreTheStepsOfTheWay() {
        XCTAssertEqual(reach("accent").choices, [.item], "nothing else has teal: no choice to make")
        XCTAssertEqual(reach("components.tabBar.selected").choices, [.item, .follows("accent")])
        XCTAssertEqual(reach("onBand").choices, [.item, .colour], "white is the cards' too, by a way of its own")
        let deep = ##"{"primitives":{"orange":"#E67B19","ink":"#222222"},"palette":{"warning":"orange","text":"ink"},"semantic":{"brandWarning":"orange","stopMessage":"brandWarning","lateMessage":"brandWarning","stopIcon":"stopMessage"}}"##
        XCTAssertEqual(reach("stopIcon", deep).choices, [.item, .follows("stopMessage"), .follows("brandWarning"), .colour])
        XCTAssertEqual(reach("stopMessage", deep).choices, [.item, .follows("brandWarning"), .colour])
        for choice in reach("stopIcon", deep).choices { XCTAssertEqual(SiteThemeReach.Choice(id: choice.id), choice) }
    }

    /// Peter, 29 December 2026: "1 thing" was every filled-in answer on every form, and "9 things" were nameless.
    func testTheChoicesSayWhatTheyChange() {
        let tab = reach("components.tabBar.selected")
        XCTAssertEqual(tab.words(.item, uses: nil), .init(title: "Just the selected tab", about: "Wherever the tabs are"))
        XCTAssertEqual(tab.words(.follows("accent"), uses: nil), .init(title: "Everything that follows Accent", about: "Links in text, link and success"))
        XCTAssertEqual(reach("accent").words(.item, uses: nil)?.title, "Accent, and what follows it")
        XCTAssertEqual(reach("onBand").words(.item, uses: nil), .init(title: "Just On band", about: "Nothing else changes"))
        XCTAssertEqual(reach("onBand").words(.colour, uses: nil)?.title, "Everything white")
        XCTAssertEqual(tab.why(.item, now: tab.map, theme: tab.theme), "Teal, because it follows Accent. Choose a colour here and it follows that one.")
        XCTAssertEqual(tab.why(.follows("accent"), now: tab.map, theme: tab.theme), "Choose a colour and Accent points at it. Teal stays as it is.")
    }

    /// Teal painted red would still be called teal, so a colour is pointed at and none is painted over.
    func testAColourIsPointedAtFromEveryChoice() {
        let tab = reach("components.tabBar.selected")
        let alone = SiteThemeMap(theme: tab.theme(giving: "#6F2D80", named: "plum", to: .item)), all = SiteThemeMap(theme: tab.theme(giving: "#6F2D80", named: "plum", to: .follows("accent")))
        XCTAssertEqual(alone.item("components.tabBar.selected")?.link, "plum")
        XCTAssertEqual(alone.css(of: "accent"), "#12CEA8")
        XCTAssertEqual(all.item("components.tabBar.selected")?.link, "accent", "it has its own link back")
        XCTAssertEqual(all.item("accent")?.link, "plum")
        XCTAssertEqual([alone, all].map { $0.colour("teal")?.css }, ["#12CEA8", "#12CEA8"])
        let white = SiteThemeMap(theme: reach("onBand").theme(giving: "#6F2D80", named: "plum", to: .colour))
        XCTAssertEqual([white.item("onBand")?.link, white.item("paper")?.link], ["plum", "plum"], "all that pointed at it")
        XCTAssertEqual(white.colour("white")?.css, "#FFFFFF")
        XCTAssertEqual(tab.choice(of: alone), .item)
        XCTAssertEqual(tab.choice(of: all), .follows("accent"))
        XCTAssertEqual(tab.named(.follows("accent"), in: all), "plum")
    }

    /// A shade is of the colour itself where all that uses it is among what was chosen, and a new colour where it isn't.
    func testAShadeIsTheColoursOwnOnlyWhereNothingElseHasIt() {
        let tab = reach("components.tabBar.selected")
        XCTAssertNil(tab.own(.item, in: tab.theme))
        XCTAssertEqual(tab.own(.follows("accent"), in: tab.theme), "teal")
        let darker = SiteThemeMap(theme: tab.theme(giving: "#0FAE8E", to: .follows("accent")))
        XCTAssertEqual(darker.colour("teal")?.css, "#0FAE8E")
        let alone = SiteThemeMap(theme: tab.theme(giving: "#0FAE8E", to: .item))
        XCTAssertEqual(alone.colour("teal")?.css, "#12CEA8")
        XCTAssertEqual(alone.css(of: "components.tabBar.selected"), "#0FAE8E")
        // Orange is something else's in the dark, so it isn't this one's to change.
        XCTAssertNil(reach("warning").own(.item, in: reach("warning").theme))
    }

    func testAShadeThatIsAnotherColourSaysSo() {
        XCTAssertFalse(SiteThemeReach.hasDrifted(from: "#12CEA8", to: "#067768"), "a deep teal is teal")
        XCTAssertFalse(SiteThemeReach.hasDrifted(from: "#12CEA8", to: "#7FE3CF"), "and so is a pale one")
        for other in ["#FF453A", "#6F2D80", "#E67B19", "#3D63DD"] { XCTAssertTrue(SiteThemeReach.hasDrifted(from: "#12CEA8", to: other), other) }
        XCTAssertTrue(SiteThemeReach.hasDrifted(from: "#12CEA8", to: "#808080"))
        XCTAssertFalse(SiteThemeReach.hasDrifted(from: "#373635", to: "#878686"))
        let tab = reach("components.tabBar.selected"), split = SiteThemeMap(theme: tab.splitting("#FF453A", for: .follows("accent")))
        XCTAssertEqual(split.colour("teal")?.css, "#12CEA8")
        XCTAssertEqual(split.item("accent")?.link, "red")
        XCTAssertEqual(split.colour("red")?.css, "#FF453A")
        let known = SiteThemeMap(theme: tab.splitting("#6F2D80", for: .follows("accent")))
        XCTAssertEqual(known.item("accent")?.link, "plum", "the theme has that one already")
        XCTAssertEqual(known.colours.count, tab.map.colours.count)
    }

    func testThePictureShowsWhatSetsTheTwoApart() throws {
        let answers = [CGRect(x: 32, y: 60, width: 50, height: 20), CGRect(x: 32, y: 400, width: 90, height: 20)], label = CGRect(x: 32, y: 375, width: 60, height: 14)
        let part = try XCTUnwrap(SiteThemeReach.part(of: CGSize(width: 400, height: 800), showing: answers, among: answers + [label], width: 230, height: 164))
        XCTAssertTrue(part.contains(answers[1]) && part.contains(label), "the answer with something beside it that only the other choice changes")
        XCTAssertNil(SiteThemeReach.part(of: CGSize(width: 400, height: 800), showing: [], among: [label], width: 230, height: 164))
    }

    // MARK: - What follows what

    func testAColourKnowsWhatFollowsIt() {
        let map = map(site)
        let teal = map.colour("teal")!
        XCTAssertEqual(teal.followers.map(\.id), ["accent"])
        XCTAssertEqual(teal.followers[0].followers.map(\.id), ["success", "link", "components.tabBar.selected", "components.link"])
        XCTAssertEqual(teal.everything.count, 5)
        XCTAssertEqual(map.colour("lilac")!.everything.map(\.id), ["recordScheduled", "gradient.1"])
        XCTAssertEqual(map.colour("spare")!.followers, [])
        XCTAssertEqual(map.path(from: "recordPending"), ["warning", "orange"])
        XCTAssertEqual(map.colour(of: "recordPending")?.name, "orange")
        XCTAssertEqual(map.changes(with: "warning").map(\.id), ["warning", "recordPending"])
        XCTAssertEqual(map.changes(with: "orange").map(\.id), ["warning", "recordPending"])
        XCTAssertEqual(map.broken, [])
    }

    func testDarkFollowsItsOwnLinks() {
        let map = map(site, dark: true)
        XCTAssertEqual(map.colour(of: "primary")?.name, "lilac")
        XCTAssertEqual(map.colour(of: "recordPendingText")?.name, "orange")
        XCTAssertEqual(map.colour(of: "recordScheduled")?.name, "lilac", "no dark link of its own: the light one")
    }

    func testAPartAndAMeaningMayShareAName() {
        let map = map(site)
        XCTAssertEqual(map.item("link")?.kind, .own)
        XCTAssertEqual(map.item("components.link")?.title, "Links in text")
        var site = site
        XCTAssertTrue(site.relink("components.link", to: "plum"))
        XCTAssertEqual(site[["theme", "components", "link"]], .string("plum"))
        XCTAssertEqual(site[["theme", "semantic", "link"]], .string("accent"))
    }

    func testASiteThatNamedNoColoursIsReadTheSame() {
        let map = SiteThemeMap(theme: json(##"{"palette":{"primary":"#6f2d80","secondary":"#6F2D80","accent":"rgb(18,206,168)"}}"##))
        XCTAssertEqual(map.colours.map(\.id), ["#12CEA8", "#6F2D80"])
        XCTAssertEqual(map.colour("#6F2D80")?.followers.map(\.id), ["primary", "secondary"], "two spellings of one colour are one")
        XCTAssertNil(map.colours[0].name)
    }

    func testWhatLeadsNowhereIsSaid() {
        let map = SiteThemeMap(theme: json(##"{"primitives":{"plum":"#4C2258"},"semantic":{"a":"b","b":"a","c":"nothing","d":"success"}}"##))
        XCTAssertEqual(map.broken.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(map.unset.first { $0.id == "success" }?.followers.map(\.id), ["d"], "it follows one of the 13 this site leaves to the CMS")
        XCTAssertNil(map.colour(of: "d"))
        XCTAssertEqual(map.css(of: "d"), "#2E7D32", "which has the CMS's own green")
        XCTAssertNil(map.css(of: "a"))
        XCTAssertEqual(SiteThemeMap(theme: nil).colours, [])
    }

    func testWhatASiteLeavesToTheCMSIsThereToo() {
        let map = SiteThemeMap(theme: json(##"{"palette":{"primary":"#6F2D80","text":"#222222"}}"##))
        XCTAssertEqual(map.colour("#6F2D80")?.everything.map(\.id), ["primary", "components.tabBar.selected", "components.link", "components.form.selected", "components.form.number", "components.form.action", "components.form.save", "components.form.cancel"])
        XCTAssertEqual(map.item("components.link")?.isSet, false)
        XCTAssertEqual(map.css(of: "components.form.value"), "#222222")
        XCTAssertEqual(map.unset.map(\.id), ["secondary", "accent", "tint", "background", "paper", "surfaceMuted", "divider", "mutedText", "success", "warning", "error"])
        XCTAssertEqual(map.css(of: "paper"), "#FFFFFF")
        XCTAssertEqual(map.css(of: "components.form.delete"), "#D32F2F")
        XCTAssertNotEqual(map.css(of: "accent"), map.css(of: "primary"), "the accent is a deeper main colour")
        XCTAssertEqual(CmsPaletteRole.allCases.filter { map.css(of: $0.rawValue) == nil }, [])
        // Choosing one, and leaving it to the CMS again.
        var site = SiteDocument(json: ["theme": json(##"{"palette":{"primary":"#6F2D80"}}"##)])
        let before = site
        XCTAssertTrue(site.relink("components.link", to: "primary"), "the same colour, but the site's own choice now")
        XCTAssertTrue(site.give("accent", colour: "#12CEA8"))
        XCTAssertEqual(SiteThemeChange.between(before.themeJSON, site.themeJSON).map(\.sentence), ["Accent uses #12CEA8 instead of the usual colour", "Links in text uses Main instead of the usual colour"])
        XCTAssertTrue(site.leaveToCMS("components.link"))
        XCTAssertTrue(site.leaveToCMS("accent"))
        XCTAssertFalse(site.leaveToCMS("accent"))
        XCTAssertEqual(self.map(site).item("accent")?.isSet, false)
        XCTAssertFalse(self.site.canName("teal"))
    }

    func testNamesInWords() {
        XCTAssertEqual(SiteThemeWords.title("recordPendingText"), "Record pending text")
        XCTAssertEqual(SiteThemeWords.title("mutedText"), "Quiet text")
        XCTAssertEqual(SiteThemeWords.title("step2"), "Step 2")
    }

    func testColoursAreShelvedWithTheirOwnKind() {
        let families = SiteColourFamily.sorted(map(site).colours)
        XCTAssertEqual(families.last?.family, .greys)
        XCTAssertEqual(families.last?.colours.map(\.id).sorted(), ["grey", "ink", "mist", "white"])
        for (css, family) in [("#6F2D80", SiteColourFamily.purples), ("#A17AB1", .purples), ("#12CEA8", .teals), ("#067768", .teals), ("#E67B19", .oranges),
                              ("#FF0000", .reds), ("#F947FF", .purples), ("#88E77B", .greens), ("#0069FF", .blues), ("#FFED00", .yellows), ("#878686", .greys)] {
            XCTAssertEqual(SiteColourFamily(css: css), family, css)
        }
    }

    func testTheListHasEveryColourWithWhatFollowsItUnderIt() {
        let map = map(site), shelves = SiteThemeShelf.shelves(of: map)
        XCTAssertEqual(shelves.map(\.title), ["Purples", "Teals", "Oranges", "Blues", "Greys", "The usual colours"])
        XCTAssertEqual(shelves[1].rows.map { "\($0.depth) \($0.id)" }, ["0 colour.teal", "1 item.accent", "2 item.success", "2 item.link", "2 item.components.tabBar.selected", "2 item.components.link"])
        XCTAssertEqual(shelves[1].rows.map(\.css), Array(repeating: "#12CEA8", count: 6))
        XCTAssertEqual(Set(shelves.flatMap(\.rows).map(\.id)).count, shelves.flatMap(\.rows).count)
        XCTAssertEqual(shelves.flatMap(\.rows).filter { $0.id.hasPrefix("item.") }.count, map.allItems.count, "nothing is left out")

        func find(_ words: String) -> [String] { SiteThemeShelf.shelves(of: map, finding: words).flatMap(\.rows).map(\.id) }
        XCTAssertEqual(find("planned"), ["colour.lilac", "item.recordScheduled"], "by what it is for")
        XCTAssertEqual(find("selected tab"), ["colour.teal", "item.accent", "item.components.tabBar.selected"], "with what it follows on the way")
        XCTAssertEqual(find("ORANGE"), ["colour.orange", "item.warning", "item.recordPending"], "a colour comes with all that follows it")
        XCTAssertEqual(find("#a17ab1"), ["colour.lilac", "item.recordScheduled", "item.gradient.1"])
        XCTAssertEqual(find("nonsense"), [])
        XCTAssertEqual(SiteThemeShelf.shelves(of: SiteThemeMap(theme: json(##"{"semantic":{"a":"nothing"}}"##))).map(\.title), ["The usual colours", "Links that lead nowhere"])
    }

    // MARK: - Where it is used

    func testUsesAreCountedByPlace() throws {
        let site = SiteDocument(json: json("""
        {"theme":{"cardStyles":{"surface":{"surface":{"fill":"paper"},"title":{"color":"text"}}}},
         "pages":[
          {"id":"p1","title":"Records","blocks":{"items":[
            {"id":"b","type":"simpleCalendar","props":{"dayFill":{"values":[{"value":"s","color":"color.recordScheduled"}]},"style":{"fg":"color.recordScheduled"},"label":"primary","color":"primary","soft":"color.primary.soft"}}]}},
          {"id":"p2","slug":"home","blocks":{"items":[{"props":{"text":"text","when":"{late} ? color.recordPending : color.text.secondary"}}]}}],
         "mutations":[{"slug":"edit","name":"Edit shift","action":{"inputs":[{"badge":{"values":{"s":{"color":"color.recordScheduled"}}}}]},"description":"color.recordScheduled"}],
         "functions":[{"slug":"totals","code":"add('Worked','color.recordScheduled')"}]}
        """).objectValue!)
        let uses = SiteThemeUses(site)
        XCTAssertEqual(uses.count(["recordScheduled"]), 4, "a form's description isn't drawn")
        XCTAssertEqual(uses.places(of: ["recordScheduled"]).map(\.place.title), ["Records", "Edit shift", "totals"])
        XCTAssertEqual(uses.places(of: ["recordScheduled"]).first?.count, 2)
        XCTAssertEqual(uses.use(of: "recordScheduled"), .init(words: 3, fills: 1), "a day's fill is behind its number")
        XCTAssertEqual(uses.count(["primary"]), 2, "a label that says primary is a word")
        XCTAssertEqual(uses.count(["recordPending"]), 1)
        XCTAssertEqual(uses.count(["mutedText"]), 1, "color.text.secondary is the same colour")
        XCTAssertEqual(uses.places["paper"], [.styles: .init(words: 0, fills: 1)])
        XCTAssertEqual(uses.count(["nothing"]), 0)
    }

    // MARK: - Edits

    func testRecolouringAColour() {
        var site = site
        XCTAssertTrue(site.recolour("lilac", to: "#7a5489"))
        XCTAssertEqual(site[["theme", "primitives", "lilac"]], .string("#7A5489"))
        XCTAssertFalse(site.recolour("lilac", to: "#7A5489"), "it is that already")
        XCTAssertFalse(site.recolour("lilac", to: "mauve"))
        XCTAssertFalse(site.recolour("nothing", to: "#000000"))
    }

    func testRelinkingKeepsWhatAnItemSaysOfItself() {
        var site = site
        XCTAssertTrue(site.relink("recordScheduled", to: "teal"))
        XCTAssertEqual(site[["theme", "semantic", "recordScheduled"]], json(#"{"light":"teal","about":"A shift that is planned"}"#))
        XCTAssertTrue(site.relink("recordPending", to: "rust", dark: true))
        XCTAssertEqual(site[["theme", "semantic", "recordPending"]], json(#"{"light":"warning","dark":"rust"}"#))
        XCTAssertTrue(site.relink("primary", to: "teal"))
        XCTAssertEqual(site[["theme", "palette", "primary"]], .string("teal"))
        XCTAssertTrue(site.relink("gradient.1", to: "orange"))
        XCTAssertEqual(site[["theme", "gradient", "stops"]], json(#"["plum","orange"]"#))
        XCTAssertEqual(site[["theme", "gradient", "angle"]], .number(45))
    }

    func testALinkCantGoRoundInACircle() {
        var site = site
        XCTAssertFalse(site.relink("warning", to: "recordPending"))
        XCTAssertFalse(site.relink("warning", to: "warning"))
        XCTAssertFalse(site.relink("recordPending", to: "warning"), "it does already")
        XCTAssertEqual(site, self.site)
    }

    func testGivingAnItemAColourKeepsTheNamesTidy() {
        var site = site
        XCTAssertTrue(site.give("recordScheduled", colour: "#12cea8"))
        XCTAssertEqual(map(site).item("recordScheduled")?.link, "teal", "a colour with a name is used by its name")

        site = self.site
        XCTAssertTrue(site.give("onBand", colour: "#FAFAFA", called: "Soft"))
        XCTAssertEqual(map(site).item("onBand")?.link, "whiteSoft", "white is the cards' too, so this gets one of its own")
        XCTAssertEqual(map(site).colour("white")?.css, "#FFFFFF")

        site = self.site
        XCTAssertTrue(site.give("recordPendingText", colour: "#9A4A12"))
        XCTAssertEqual(map(site).item("recordPendingText")?.link, "rust", "nothing else uses rust, so rust itself changes")
        XCTAssertEqual(map(site).colour("rust")?.css, "#9A4A12")
        XCTAssertEqual(map(site).colours.count, map(self.site).colours.count)

        XCTAssertTrue(site.give("recordPending", colour: "#101010", called: "Deep"))
        XCTAssertEqual(map(site).item("recordPending")?.link, "orangeDeep")
        XCTAssertEqual(map(site).colour(of: "warning")?.name, "orange", "what it followed is left alone")
        XCTAssertFalse(site.give("recordPending", colour: "#101010"))
        XCTAssertFalse(site.give("nothing", colour: "#101010"))
    }

    func testASiteWithoutNamesKeepsWritingColours() {
        var site = SiteDocument(json: ["theme": json(##"{"palette":{"primary":"#6F2D80"}}"##)])
        XCTAssertTrue(site.give("primary", colour: "#123456"))
        XCTAssertEqual(site.themeJSON, json(##"{"palette":{"primary":"#123456"}}"##))
    }

    func testASiteWithNoThemeTakesItsFirstColour() {
        var site = SiteDocument(json: ["id": .string("cms_2")])
        XCTAssertEqual(SiteThemeShelf.shelves(of: map(site)).map(\.title), ["The usual colours"])
        XCTAssertTrue(site.give("primary", colour: "#6F2D80"))
        XCTAssertTrue(site.relink("components.link", to: "primary"))
        XCTAssertEqual(site.themeJSON, json(##"{"palette":{"primary":"#6F2D80"},"components":{"link":"primary"}}"##))
        XCTAssertTrue(site.nameColour("#6F2D80", "plum"))
        XCTAssertEqual(map(site).css(of: "components.link"), "#6F2D80")
    }

    func testNewNamesAreOnesAThemeCanHave() {
        XCTAssertEqual(SiteDocument.newName(like: "lilac2", "Deep", taken: []), "lilacDeep")
        XCTAssertEqual(SiteDocument.newName(like: "lilac", "Deep", taken: ["lilacDeep", "lilacDeep2"]), "lilacDeep3")
        XCTAssertEqual(SiteDocument.newName(like: "form.save", "Deep", taken: []), "formSaveDeep")
        XCTAssertEqual(SiteDocument.newName(like: "0", "New", taken: []), "colourNew")
        XCTAssertNotEqual(SiteDocument.newName(like: "", "", taken: []), "")
        XCTAssertLessThanOrEqual(SiteDocument.newName(like: String(repeating: "a", count: 60), "Deep", taken: []).count, 40)
    }

    func testNamingAColourNobodyNamed() {
        var site = SiteDocument(json: ["theme": json(##"{"palette":{"primary":"#6F2D80","secondary":"#6f2d80","accent":"#12CEA8"},"darkPalette":{"accent":"#6F2D80"}}"##)])
        XCTAssertTrue(site.nameColour("#6F2D80", "plum"))
        XCTAssertEqual(site.themeJSON, json(##"{"primitives":{"plum":"#6F2D80"},"palette":{"primary":"plum","secondary":"plum","accent":"#12CEA8"},"darkPalette":{"accent":"plum"}}"##))
        XCTAssertFalse(site.nameColour("#12CEA8", "plum"), "taken")
        XCTAssertFalse(site.nameColour("#000000", "ink"), "nothing has it")
        // Without a name, a colour is its followers' own.
        XCTAssertTrue(site.paint(["accent"], "#FFFFFF"))
        XCTAssertEqual(map(site).item("accent")?.link, "#FFFFFF")
        XCTAssertFalse(site.paint(["accent"], "#ffffff"))
    }

    /// A slider's steps go past other colours on their way, and must not take hold of them.
    func testMixingAColourLeavesTheOthersAlone() {
        var site = site
        for css in ["#A17AB1", "#FFFFFF", "#12CEA8", "#101010"] { site.giveOwn("recordPending", "orange2", css) }
        XCTAssertEqual(map(site).item("recordPending")?.link, "orange2")
        XCTAssertEqual(map(site).colour("orange2")?.css, "#101010")
        XCTAssertEqual(map(site).colour("white")?.followers, map(self.site).colour("white")?.followers)
        XCTAssertFalse(site.giveOwn("recordPending", "orange2", "#101010"))
        XCTAssertFalse(site.giveOwn("nothing", "orange2", "#202020"))
        XCTAssertEqual(map(site).colours.count, map(self.site).colours.count + 1)
        // Then a colour the theme has already: the one just made has nothing left to colour.
        site.relink("recordPending", to: "teal")
        site.removeStrays(keeping: Set(map(self.site).colours.compactMap(\.name)))
        XCTAssertEqual(map(site).colours.map(\.id), map(self.site).colours.map(\.id), "the spare colour was the live theme's own")
    }

    func testRenamingAColourTakesItsLinksWithIt() {
        var site = site
        XCTAssertTrue(site.renameColour("lilac", to: "heather"))
        let map = map(site)
        XCTAssertNil(map.colour("lilac"))
        XCTAssertEqual(map.colour("heather")?.everything.map(\.id), ["recordScheduled", "gradient.1"])
        XCTAssertEqual(self.map(site, dark: true).colour(of: "primary")?.name, "heather")
        XCTAssertEqual(map.item("recordScheduled")?.about, "A shift that is planned")
        for bad in ["teal", "primary", "recordPending", "Heather", "two words", "", "9lives"] { XCTAssertFalse(site.renameColour("heather", to: bad), bad) }
    }

    func testOnlyAnUnusedColourCanBeRemoved() {
        var site = site
        XCTAssertTrue(site.removeUnusedColour("spare"))
        XCTAssertFalse(site.removeUnusedColour("lilac"))
        XCTAssertFalse(site.removeUnusedColour("rust"), "light words use it, though dark ones don't")
        XCTAssertFalse(site.removeUnusedColour("spare"))
    }

    // MARK: - What a draft changed

    func testChangesAreSaidOnceEach() {
        var draft = site
        draft.recolour("teal", to: "#0FA88A")
        draft.relink("recordScheduled", to: "orange")
        draft.give("recordPending", colour: "#101010", called: "Deep")
        let changes = SiteThemeChange.between(site.themeJSON, draft.themeJSON)
        XCTAssertEqual(changes.map(\.sentence), ["teal goes from #12CEA8 to #0FA88A", "Record pending uses orangeDeep instead of Warning", "Record scheduled uses orange instead of lilac"])
        XCTAssertEqual(changes[0].changes.count, 5)
        XCTAssertEqual(SiteThemeChange.between(site.themeJSON, site.themeJSON), [])
    }

    func testAChangeCanBeSeenAloneAndUndoneAlone() {
        var draft = site
        draft.recolour("teal", to: "#0FA88A")
        draft.give("recordPending", colour: "#101010", called: "Deep")
        draft.relink("primary", to: "teal")
        let live = site.themeJSON, made = draft.themeJSON
        for change in SiteThemeChange.between(live, made) {
            let alone = change.alone(live: live, draft: made)
            XCTAssertEqual(SiteThemeChange.between(live, alone).map(\.id), [change.id], change.id)
            let undone = change.undone(live: live, draft: made)
            XCTAssertEqual(Set(SiteThemeChange.between(live, undone).map(\.id)), Set(SiteThemeChange.between(live, made).map(\.id)).subtracting([change.id]), change.id)
        }
        // Undone one after another, nothing is left of any of them.
        let none = SiteThemeChange.between(live, made).reduce(made) { $1.undone(live: live, draft: $0) }
        XCTAssertEqual(none, live)
    }

    /// What was changed on a phone in the dark is in the review whichever phone is in hand.
    func testChangesInOneModeAreSaidWithTheRest() {
        var draft = site
        draft.relink("primary", to: "teal")                                     // it has a dark link of its own
        draft.relink("recordScheduled", to: "orange", dark: true)               // it had none
        draft.relink("recordPendingText", to: "plum")
        draft.relink("recordPendingText", to: "teal", dark: true)
        draft.relink("recordPending", to: "rust")                               // the same in both
        let live = site.themeJSON, made = draft.themeJSON, changes = SiteThemeChange.between(live, made)
        XCTAssertEqual(changes.map(\.sentence), [
            "In the light, Main uses teal instead of plum", "Record pending uses rust instead of Warning", "In the light, Record pending text uses plum instead of rust",
            "In the dark, Record pending text uses teal instead of orange", "In the dark, Record scheduled uses orange instead of lilac",
        ])
        XCTAssertEqual(Set(changes.map(\.id)).count, changes.count)
        for change in changes {
            XCTAssertEqual(SiteThemeChange.between(live, change.alone(live: live, draft: made)).map(\.sentence), [change.sentence])
            let undone = SiteThemeChange.between(live, change.undone(live: live, draft: made))
            XCTAssertEqual(Set(undone.map(\.sentence)), Set(changes.map(\.sentence)).subtracting([change.sentence]))
        }
        XCTAssertEqual(changes.reduce(made) { $1.undone(live: live, draft: $0) }, live, "undone one after another, nothing is left")
    }

    func testTypeAndStylesAreChangesToo() {
        var draft = site
        draft.set(["theme", "typography", "fontFamily"], to: .string("Inter"))
        draft.set(["theme", "semantic", "extra"], to: .string("teal"))
        draft.set(["theme", "components", "form.save"], to: nil)
        draft.set(["theme", "primitives", "new"], to: .string("#010203"))
        let changes = SiteThemeChange.between(site.themeJSON, draft.themeJSON)
        XCTAssertEqual(changes.map(\.sentence), ["new is new", "Save button uses the usual colour instead of Main", "Extra is new", "Brand font is Inter instead of Avenir Next"])
        XCTAssertEqual(changes.reduce(draft.themeJSON) { $1.undone(live: site.themeJSON, draft: $0) }, site.themeJSON)
    }

    // MARK: - Colours

    func testAColourGoesThereAndBack() {
        for css in ["#6F2D80", "#12CEA8", "#FFFFFF", "#000000", "#E67B19", "#0069FF", "#878686"] {
            XCTAssertEqual(SiteColour(CmsRGBA(css: css)!).rgba.css, css)
        }
        XCTAssertEqual(CmsRGBA(css: "rgba(1,2,3,0.5)")?.css, "#01020380")
        let vivid = SiteColour(lightness: 0.7, strength: 0.4, hue: 150)
        XCTAssertEqual(SiteColour(vivid.rgba).hue, 150, accuracy: 1.5, "too strong a colour is weakened, not moved")
    }

    func testVersionsOfAColour() {
        let versions = SiteColourVersion.versions(of: "#A17AB1", among: ["lilac": "#A17AB1", "mauve": "#876090", "teal": "#12CEA8"])
        XCTAssertEqual(versions.map(\.title), ["As it is", "Deeper", "Softer", "Like mauve"])
        XCTAssertEqual(Set(versions.map(\.css)).count, 4)
        XCTAssertEqual(SiteColourVersion.versions(of: "nonsense", among: [:]), [])
        XCTAssertFalse(SiteColourVersion.versions(of: "#000000", among: [:]).isEmpty)
    }

    func testWordsThatCantBeReadGetAShadeThatCan() {
        let map = map(site)
        let words = SiteThemeReading("accent", map: map, use: .init(words: 3, fills: 0))
        XCTAssertEqual(words.checks.map(\.title), ["As words on a card", "As words on the page"])
        XCTAssertEqual(words.checks.map(\.verdict), [.poorly, .poorly])
        let better = CmsRGBA(css: words.better)!
        XCTAssertGreaterThanOrEqual(better.contrast(on: CmsRGBA(css: "#EFEFEF")!), 4.5, "on the harder of the two")
        XCTAssertEqual(SiteColourFamily(css: words.better!), .teals, "the same colour, only deeper")

        XCTAssertNil(SiteThemeReading("text", map: map, use: .init(words: 1, fills: 0)).better)
        XCTAssertEqual(SiteThemeReading("recordScheduled", map: map, use: .init(words: 0, fills: 2)).checks.map(\.title), ["Under words"])
        XCTAssertEqual(SiteThemeReading("paper", map: map, use: .init()).checks.map(\.verdict), [.well, .whenLarge])
        XCTAssertEqual(CmsRGBA(css: "#000000")!.contrast(on: CmsRGBA(css: "#FFFFFF")!), 21, accuracy: 0.01)
    }

    // MARK: - What drew a pixel

    private func drawn(_ key: SiteColourKey) throws -> CmsPortalTheme {
        CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: SiteJSON.encode(key.theme)))
    }

    /// A colour as a picture in `space` has it: red in the lowest byte.
    private func pixel(_ c: SIMD3<Double>) -> UInt32 { UInt32(c.x.rounded()) | UInt32(c.y.rounded()) << 8 | UInt32(c.z.rounded()) << 16 }
    private func hex(_ c: CmsRGBA) -> UInt32 { UInt32((c.r * 255).rounded()) << 16 | UInt32((c.g * 255).rounded()) << 8 | UInt32((c.b * 255).rounded()) }

    func testEveryItemIsFoundByItsColour() throws {
        let key = SiteColourKey(theme: site.themeJSON), drawn = try drawn(key)
        let own = ["recordScheduled", "recordPending", "recordPendingText", "onBand", "link"]
        for space in [SiteColourKey.Space.sRGB, .p3] {
            let reader = SiteColourKey.Reader(key, space: space)
            for name in CmsPaletteRole.allCases.map(\.rawValue) + own {
                let role = try XCTUnwrap(CmsPaletteRole.allCases.first { $0.rawValue == name } ?? CmsPaletteRole(rawValue: "color.\(name)"), name)
                let found = reader.read(pixel(space.of(hex(drawn.rgba(role: role)))), over: nil, isWide: false)
                XCTAssertEqual(found.item >= 0 ? key.ids[Int(found.item)] : "nobody", name)
                XCTAssertEqual(found.how, .solid)
            }
            for nobody in [0xFFFFFF, 0, 0x808080] as [UInt32] { XCTAssertEqual(reader.read(pixel(space.of(nobody)), over: nil, isWide: true), .init()) }
        }
        XCTAssertEqual(key.theme.objectValue?["typography"], site.themeJSON?.objectValue?["typography"], "only colours change")
        let many = SiteColourKey(theme: json("{\"semantic\":{" + (0..<300).map { "\"m\($0)\":\"primary\"" }.joined(separator: ",") + "}}"))
        XCTAssertEqual(many.ids.count, 331, "more than there are colours for")
    }

    /// WAC Next's headers: a title and a see-through line under it, on a fade that is another colour every pixel or two.
    func testWordsOnAFadeAreReadByWhatIsBehindThem() throws {
        let theme = json("{\"mastheads\":{\"top\":{\"text\":\"color.onBand\"}},\"gradient\":{\"stops\":[\"plum\",\"lilac\"]},\"primitives\":{\"plum\":\"#82318F\",\"lilac\":\"#683392\"},\"semantic\":{\"onBand\":\"plum\"," + (0..<70).map { "\"m\($0)\":\"plum\"" }.joined(separator: ",") + "}}")
        let page = json("[" + (0..<36).map { "\"color.m\($0)\"" }.joined(separator: ",") + "]"), key = SiteColourKey(theme: theme, page: [page])
        let stops = ["gradient.0", "gradient.1"].map { key.ids.firstIndex(of: $0)! }
        XCTAssertEqual(stops, SiteColourKey.fadeEnds)
        for space in [SiteColourKey.Space.sRGB, .p3] {
            let from = space.of(SiteColourKey.flat[stops[0]]), to = space.of(SiteColourKey.flat[stops[1]]), ink = space.of(SiteColourKey.flat[key.ids.firstIndex(of: "onBand")!])
            // Letters three pixels wide and three apart, all of them there, three quarters or half.
            for part in [1, 0.75, 0.5] {
                let width = 200, height = 24
                var bytes: [UInt8] = []
                for y in 0..<height {
                    for x in 0..<width {
                        var c = from + (to - from) * (Double(x) / Double(width))
                        if (8..<18).contains(y), (40..<160).contains(x), x % 6 < 3 { c += (ink - c) * part }
                        bytes += [UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()), 255]
                    }
                }
                let picture = SiteColourPicture(pixels: bytes, width: width, height: height, scale: 1, key: key, space: space)
                XCTAssertEqual(picture.piece(at: CGPoint(x: 101, y: 13))?.item, "onBand", "\(part) in \(space)")
                XCTAssertEqual(picture.items.subtracting(["onBand", "gradient.0", "gradient.1"]), [], "\(part) in \(space)")
            }
        }
    }

    /// A paragraph's lines stand a few points apart, and a fingertip often comes down between two of them.
    func testATapBetweenTwoLinesIsTheParagraphs() throws {
        let key = SiteColourKey(theme: site.themeJSON)
        let picture = try picture(CGSize(width: 200, height: 160), key: key, [
            ("paper", CGRect(x: 0, y: 0, width: 200, height: 160), 1),
            ("mutedText", CGRect(x: 20, y: 40, width: 120, height: 10), 1), ("mutedText", CGRect(x: 20, y: 57, width: 90, height: 10), 1), ("text", CGRect(x: 20, y: 90, width: 90, height: 10), 1),
        ])
        XCTAssertEqual(picture.piece(at: CGPoint(x: 60, y: 53.5), within: 0)?.item, "mutedText")
        XCTAssertEqual(picture.piece(at: CGPoint(x: 130, y: 63), within: 0)?.item, "mutedText", "past the end of the last line")
        XCTAssertEqual(picture.piece(at: CGPoint(x: 160, y: 53.5), within: 0)?.item, "paper", "beside it")
        XCTAssertEqual(picture.piece(at: CGPoint(x: 60, y: 79), within: 0)?.item, "paper", "two different things")
    }

    /// WAC Next's theme has 73 names of its own (29 December 2026), and there are 61 colours to tell things apart by.
    func testAPageOfAThemeWithManyNamesKeepsThemApart() throws {
        let theme = json("{\"palette\":{\"primary\":\"#6F2D80\"},\"cardStyles\":{\"row\":{\"title\":{\"color\":\"color.m199\"}}},\"semantic\":{" + (0..<200).map { "\"m\($0)\":\"primary\"" }.joined(separator: ",") + "}}")
        let used = (0..<36).map { "m\(199 - $0 * 5)" }
        let page = json("{\"blocks\":[" + used.dropFirst(2).map { "{\"kind\":\"text\",\"color\":\"color.\($0)\"}" }.joined(separator: ",") + ",{\"kind\":\"row\",\"background\":\"color.\(used[1]).soft\"}]}")
        let key = SiteColourKey(theme: theme, page: [page]), reader = SiteColourKey.Reader(key, space: .p3), drawn = try drawn(key)
        XCTAssertEqual(key.ids.count, Set(key.ids).count)
        XCTAssertTrue(key.ids.prefix(5).contains(used[1]), "what words stand on has one of the five clean colours")
        for name in CmsPaletteRole.allCases.map(\.rawValue) + used {
            let role = CmsPaletteRole.allCases.first { $0.rawValue == name } ?? CmsPaletteRole(rawValue: "color.\(name)")!
            let found = reader.read(pixel(SiteColourKey.Space.p3.of(hex(drawn.rgba(role: role)))), over: nil, isWide: false)
            XCTAssertEqual(found.item >= 0 ? key.ids[Int(found.item)] : "nobody", name)
        }
        // One that isn't on the page, and that no colour is left for, is nobody's rather than another's.
        let other = try XCTUnwrap(key.ids.last), found = reader.read(pixel(SiteColourKey.Space.p3.of(hex(drawn.rgba(role: CmsPaletteRole(rawValue: "color.\(other)")!)))), over: nil, isWide: false)
        XCTAssertLessThan(found.item, 0)
    }

    // MARK: - The names of what is on a phone

    private let jobs = """
    {"palette":{"primary":"plum","text":"charcoal","mutedText":"#808080"},"primitives":{"plum":"#6F2D80","charcoal":"#333333"},
     "semantic":{"rowTitle":"text","rowSubtitle":"mutedText","jobName":"rowTitle","jobTitle":"rowSubtitle","rowArrow":"mutedText","brandBand":"primary","cardLine":"divider"}}
    """

    /// As a tag 6 points to a letter would be laid out over some pieces of a screen.
    private func tags(_ pieces: [(String, CGRect)], in size: CGSize = CGSize(width: 400, height: 800)) -> [SiteThemeTags.Tag] {
        let made = pieces.map { SiteColourPicture.Piece(item: $0.0, frame: $0.1) }.sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        let tags = SiteThemeTags(SiteColourPicture(pieces: made), of: SiteThemeMap(theme: json(jobs)), in: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)) { words in
            CGSize(width: CGFloat((words.name + (words.follows.map { " > " + $0 } ?? "")).count) * 6 + 14, height: 20)
        }.tags
        for (index, tag) in tags.enumerated() {
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(tag.frame), "\(tag)")
            for other in tags[(index + 1)...] { XCTAssertFalse(tag.frame.intersects(other.frame), "\(tag) is over \(other)") }
        }
        return tags
    }

    /// wac's Job Settings: two jobs on two cards, under a header.
    func testEachNameIsOnceBesideWhatHasIt() throws {
        let page: [(String, CGRect)] = [("background", CGRect(x: 0, y: 0, width: 400, height: 800)), ("gradient.0", CGRect(x: 0, y: 0, width: 400, height: 150))]
            + [110, 210].flatMap { y -> [(String, CGRect)] in
                [("paper", CGRect(x: 12, y: y, width: 376, height: 90)), ("jobName", CGRect(x: 70, y: y + 14, width: 50, height: 14)), ("jobTitle", CGRect(x: 70, y: y + 42, width: 90, height: 12)),
                 ("rowArrow", CGRect(x: 366, y: y + 38, width: 8, height: 14)), ("divider", CGRect(x: 12, y: y + 88, width: 376, height: 1))]
            }
        let tags = tags(page)
        XCTAssertEqual(Set(tags.map(\.item)), ["jobName", "jobTitle", "rowArrow"], "not the card, the page, the fade or a line")
        XCTAssertEqual(tags.count, 3)
        let name = try XCTUnwrap(tags.first { $0.item == "jobName" })
        XCTAssertEqual(name.words, .init(name: "Job name", follows: "Row title"))
        XCTAssertEqual([name.side, tags.first { $0.item == "rowArrow" }?.side], [.right, .left])
        XCTAssertEqual(name.frame.midY, name.piece.frame.midY)
        for tag in tags { for (item, frame) in page where frame.height < 64 && item != "divider" { XCTAssertFalse(tag.frame.intersects(frame), "\(tag.item) hides \(item)") } }
    }

    func testATagGoesWhereNothingIsHidden() {
        // A figure right beside its label, and another under it.
        let page: [(String, CGRect)] = [("paper", CGRect(x: 0, y: 0, width: 400, height: 800)), ("rowSubtitle", CGRect(x: 20, y: 100, width: 60, height: 12)), ("rowTitle", CGRect(x: 90, y: 98, width: 280, height: 16)), ("rowTitle", CGRect(x: 20, y: 120, width: 350, height: 16))]
        let tags = tags(page), label = tags.first { $0.item == "rowSubtitle" }
        XCTAssertEqual(label?.side, .above)
        XCTAssertEqual(tags.count, 2)
    }

    func testAShadowAndAPhotoHaveNoName() {
        let styles = json("{\"cardStyles\":{\"a\":{\"surface\":{\"shadow\":{\"color\":\"color.cardShadow\"}},\"title\":{\"color\":\"color.rowTitle\"}}}}")
        XCTAssertEqual(SiteThemeTags.shadows(in: styles), ["cardShadow"])
        let art = tags([("components.form.cancel", CGRect(x: 37, y: 300, width: 31, height: 11)), ("jobName", CGRect(x: 90, y: 300, width: 60, height: 14))])
        XCTAssertEqual(art.map(\.item), ["jobName"], "a form's Cancel, with no form there")
        let form = tags([("components.form.cancel", CGRect(x: 37, y: 300, width: 41, height: 11)), ("components.form.label", CGRect(x: 90, y: 340, width: 60, height: 12))])
        XCTAssertEqual(form.count, 2)
    }

    func testATagSaysLessWhereThereIsLessRoom() {
        let tags = tags([("rowSubtitle", CGRect(x: 10, y: 60, width: 30, height: 12))], in: CGSize(width: 120, height: 200))
        XCTAssertEqual(tags.map(\.words), [.init(name: "Row subtitle")])
        XCTAssertEqual(tags.first?.item, "rowSubtitle")
    }

    /// A header the site has a name for has it, on it: there is nothing beside a header.
    func testAnAreaWithANameHasItOnIt() {
        let tags = tags([("brandBand", CGRect(x: 0, y: 0, width: 400, height: 270)), ("cardLine", CGRect(x: 20, y: 400, width: 300, height: 14))])
        XCTAssertEqual(tags.first?.side, .inside)
        XCTAssertEqual(tags.map(\.words.follows), ["Main", "Line"])
        XCTAssertEqual(SiteThemeTags.words(for: SiteThemeMap(theme: json(jobs)).item("text")!, in: SiteThemeMap(theme: json(jobs))), .init(name: "Text", follows: "charcoal"))
        XCTAssertNil(SiteThemeTags.words(for: SiteThemeMap(theme: json(jobs)).item("mutedText")!, in: SiteThemeMap(theme: json(jobs))).follows, "a colour nobody named")
    }

    func testFlatColoursCantBeTakenForEachOther() {
        let space = SiteColourKey.Space.p3, flat = SiteColourKey.flat.map(space.of), inks = flat + [SIMD3(repeating: 255), SIMD3(repeating: 0)]
        func gap(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { let d = a - b; return max(abs(d.x), abs(d.y), abs(d.z)) }
        for (index, colour) in flat.enumerated() {
            for other in flat[(index + 1)...] { XCTAssertGreaterThan(gap(colour, other), 29) }
            for behind in flat.prefix(5) where behind != colour {
                for step in 3...24 {
                    let edge = behind + (colour - behind) * (Double(step) / 25)
                    for third in inks where third != colour && third != behind { XCTAssertGreaterThan(gap(third, edge), 7.6) }
                }
            }
        }
    }

    /// A thin letter has no pixel of its own colour: every one is partly what is behind it.
    func testAThinWordIsReadByWhatIsBehindIt() {
        let key = SiteColourKey(theme: site.themeJSON), white = SIMD3<Double>(repeating: 255), black = SIMD3<Double>(repeating: 0)
        for space in [SiteColourKey.Space.sRGB, .p3] {
            let reader = SiteColourKey.Reader(key, space: space), flat = SiteColourKey.flat.prefix(key.ids.count).map(space.of)
            func read(_ ink: SIMD3<Double>, _ part: Double, over behind: SIMD3<Double>, isWide: Bool = false) -> SiteColourKey.Reader.Found {
                reader.read(pixel(behind + (ink - behind) * part), over: pixel(behind), isWide: isWide)
            }
            var slips: [String] = [], all = 0
            for behind in 0..<5 {
                // One end of the fade over the other is the fade.
                for item in flat.indices where item != behind && Set([behind, item]) != Set(SiteColourKey.fadeEnds) {
                    for part in [0.4, 0.55, 0.7, 0.9] {
                        all += 1
                        if read(flat[item], part, over: flat[behind]).item != item { slips.append("\(key.ids[item]) at \(part) over \(key.ids[behind])") }
                    }
                    // A wash of it over an area, however strong: a badge's is 18%, a status's 14%.
                    for part in [0.14, 0.18] {
                        let wash = read(flat[item], part, over: flat[behind], isWide: true)
                        XCTAssertTrue(wash.item == Int32(item) || wash.item < 0, "\(key.ids[item]).soft over \(key.ids[behind]) read as \(wash)")
                    }
                }
                for part in [0.1, 0.25, 0.6] {
                    XCTAssertLessThan(read(white, part, over: flat[behind], isWide: true).item, 0, "white words on a fill are nobody's")
                    XCTAssertLessThan(read(black, part, over: flat[behind], isWide: true).item, 0, "nor is a shadow")
                }
            }
            // The set was made for how today's screens mix; an older one slips a little more. A word outvotes a pixel.
            XCTAssertLessThanOrEqual(slips.count, all / (space == .p3 ? 200 : 50), "\(space): \(slips)")
        }
    }

    // MARK: - Reading a picture

    /// A drawing in an item's flat colours, `scale` pixels to a point. `part` of each colour, over what is there.
    private func picture(_ size: CGSize, scale: Int = 1, key: SiteColourKey, glass: [CGRect] = [], _ parts: [(item: String, frame: CGRect, part: Double)]) throws -> SiteColourPicture {
        let drawn = try drawn(key), width = Int(size.width) * scale, height = Int(size.height) * scale
        var pixels = [SIMD3<Double>](repeating: SIMD3(repeating: 255), count: width * height)
        for (item, frame, part) in parts {
            let ink: SIMD3<Double>
            switch item {
            case "white": ink = SIMD3(repeating: 255)
            case "black": ink = SIMD3(repeating: 0)
            default: ink = SiteColourKey.Space.p3.of(hex(drawn.rgba(role: CmsPaletteRole.allCases.first { $0.rawValue == item } ?? CmsPaletteRole(rawValue: "color.\(item)")!)))
            }
            for y in Int(frame.minY * CGFloat(scale))..<Int(frame.maxY * CGFloat(scale)) {
                for x in Int(frame.minX * CGFloat(scale))..<Int(frame.maxX * CGFloat(scale)) { pixels[y * width + x] += (ink - pixels[y * width + x]) * part }
            }
        }
        let bytes = pixels.flatMap { c -> [UInt8] in [UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()), 255] }
        return SiteColourPicture(pixels: bytes, width: width, height: height, scale: CGFloat(scale), key: key, space: .p3, glass: glass)
    }

    func testAPictureIsReadInPieces() throws {
        let key = SiteColourKey(theme: site.themeJSON)
        // A page, two cards on it, and on the first a word of three letters, a line under it, a button and a badge.
        for scale in [1, 2] {
            let picture = try picture(CGSize(width: 200, height: 160), scale: scale, key: key, [
                ("background", CGRect(x: 0, y: 0, width: 200, height: 160), 1),
                ("paper", CGRect(x: 10, y: 10, width: 180, height: 80), 1), ("paper", CGRect(x: 10, y: 110, width: 180, height: 40), 1),
                ("black", CGRect(x: 10, y: 90, width: 180, height: 2), 0.12), ("black", CGRect(x: 10, y: 92, width: 180, height: 2), 0.07),
                ("mutedText", CGRect(x: 20, y: 20, width: 2, height: 9), 0.6), ("mutedText", CGRect(x: 27, y: 20, width: 2, height: 9), 0.45), ("mutedText", CGRect(x: 34, y: 20, width: 2, height: 9), 0.9),
                ("mutedText", CGRect(x: 120, y: 20, width: 20, height: 9), 1),
                ("divider", CGRect(x: 20, y: 40, width: 160, height: 1), 0.5),
                ("recordScheduled", CGRect(x: 20, y: 50, width: 60, height: 24), 1), ("white", CGRect(x: 40, y: 58, width: 20, height: 8), 1),
                ("primary", CGRect(x: 100, y: 50, width: 40, height: 24), 0.18), ("primary", CGRect(x: 110, y: 58, width: 2, height: 8), 0.7),
            ])
            XCTAssertEqual(picture.pieces(of: ["mutedText"]).map(\.frame), [CGRect(x: 20, y: 20, width: 16, height: 9), CGRect(x: 120, y: 20, width: 20, height: 9)], "thin letters are one word, and two columns are two")
            XCTAssertEqual(picture.pieces(of: ["paper"]).count, 2)
            XCTAssertEqual(picture.pieces(of: ["primary"]).map(\.frame), [CGRect(x: 100, y: 50, width: 40, height: 24)], "a badge and the letter on it")
            let word = try XCTUnwrap(picture.piece(at: CGPoint(x: 25, y: 24)))
            XCTAssertEqual(word.item, "mutedText", "between two letters: the word")
            XCTAssertEqual(picture.behind(word), ["paper", "background"], "and what it lies on, not what is near it")
            XCTAssertEqual(picture.piece(at: CGPoint(x: 100, y: 42))?.item, "divider", "a hair line can be hit")
            XCTAssertEqual(picture.piece(at: CGPoint(x: 50, y: 62))?.item, "recordScheduled", "white words on a button are the button's")
            XCTAssertEqual(picture.piece(at: CGPoint(x: 50, y: 48), within: 8)?.item, "recordScheduled", "a fingertip that just misses a button")
            XCTAssertEqual(picture.piece(at: CGPoint(x: 30, y: 27), within: 14)?.item, "mutedText", "right under it, though a line is near")
            XCTAssertEqual(picture.piece(at: CGPoint(x: 160, y: 84))?.item, "paper")
            XCTAssertEqual(picture.piece(at: CGPoint(x: 100, y: 98))?.item, "background", "a card's shadow is nobody's")
            XCTAssertEqual(picture.items, ["background", "paper", "mutedText", "divider", "recordScheduled", "primary"])
        }
        XCTAssertEqual(SiteColourPicture(pixels: [], width: 10, height: 10, scale: 1, key: key, space: .p3).pieces, [], "no picture, no pieces")
    }

    func testAParagraphHasOneOutline() throws {
        let key = SiteColourKey(theme: site.themeJSON)
        func line(_ item: String, _ x: Int, _ y: Int, _ width: Int) -> (item: String, frame: CGRect, part: Double) { (item, CGRect(x: x, y: y, width: width, height: 9), 1) }
        let picture = try picture(CGSize(width: 200, height: 120), key: key, [
            ("paper", CGRect(x: 0, y: 0, width: 200, height: 120), 1),
            line("mutedText", 10, 10, 90), line("mutedText", 10, 25, 70), line("mutedText", 10, 40, 84), line("mutedText", 120, 25, 40),
            line("mutedText", 10, 70, 30), line("text", 10, 85, 60),
        ])
        XCTAssertEqual(picture.pieces(of: ["mutedText"]).count, 5)
        XCTAssertEqual(Set(picture.outlines(of: ["mutedText"]).map(\.frame)), [CGRect(x: 10, y: 10, width: 90, height: 39), CGRect(x: 120, y: 25, width: 40, height: 9), CGRect(x: 10, y: 70, width: 30, height: 9)])
        XCTAssertEqual(picture.outlines(of: ["mutedText", "text"]).count, 4, "another colour's words are another piece")
    }

    /// The larger words are, the further apart they stand: "My documents" at 24 points was two outlines.
    func testLargeWordsOnALineHaveOneOutline() throws {
        let key = SiteColourKey(theme: site.themeJSON)
        func word(_ item: String, _ x: Int, _ width: Int, _ height: Int, y: Int = 10) -> (item: String, frame: CGRect, part: Double) { (item, CGRect(x: x, y: y, width: width, height: height), 1) }
        let picture = try picture(CGSize(width: 260, height: 90), key: key, [
            ("paper", CGRect(x: 0, y: 0, width: 260, height: 90), 1),
            word("text", 10, 30, 20), word("text", 49, 80, 18), word("text", 160, 40, 18), word("mutedText", 210, 30, 18),
            word("text", 10, 30, 9, y: 60), word("text", 49, 30, 9, y: 60),
        ])
        XCTAssertEqual(picture.pieces(of: ["text"]).count, 5)
        XCTAssertEqual(Set(picture.outlines(of: ["text"]).map(\.frame)), [CGRect(x: 10, y: 10, width: 119, height: 20), CGRect(x: 160, y: 10, width: 40, height: 18), CGRect(x: 10, y: 60, width: 30, height: 9), CGRect(x: 49, y: 60, width: 30, height: 9)],
                       "one line, and not what stands further off, nor small things beside each other")
    }

    func testWordsOnWhatTheThemeDoesntColour() throws {
        let key = SiteColourKey(theme: site.themeJSON)
        let picture = try picture(CGSize(width: 120, height: 60), key: key, [
            ("white", CGRect(x: 0, y: 0, width: 120, height: 60), 1), ("accent", CGRect(x: 20, y: 20, width: 2, height: 10), 0.6), ("accent", CGRect(x: 26, y: 20, width: 2, height: 10), 0.8),
        ])
        XCTAssertEqual(picture.pieces.map(\.item), ["accent"])
        XCTAssertEqual(picture.pieces.map(\.frame), [CGRect(x: 20, y: 20, width: 8, height: 10)])
    }

    func testWhatShowsThroughGlassIsNobodys() throws {
        let key = SiteColourKey(theme: site.themeJSON), bar = CGRect(x: 0, y: 60, width: 120, height: 40)
        let parts: [(item: String, frame: CGRect, part: Double)] = [
            ("background", CGRect(x: 0, y: 0, width: 120, height: 100), 1), ("accent", CGRect(x: 20, y: 72, width: 14, height: 10), 1), ("primary", CGRect(x: 60, y: 62, width: 30, height: 30), 1),
        ]
        XCTAssertEqual(try picture(CGSize(width: 120, height: 100), key: key, parts).items, ["background", "accent", "primary"])
        let covered = try picture(CGSize(width: 120, height: 100), key: key, glass: [bar], parts)
        XCTAssertEqual(covered.items, ["background", "primary"], "the round button stands on the bar")
        let tab = SiteColourPicture.Piece(item: "components.tabBar.selected", frame: CGRect(x: 20, y: 66, width: 30, height: 24))
        XCTAssertEqual(covered.adding(tab).piece(at: CGPoint(x: 30, y: 76))?.item, "components.tabBar.selected")
    }

    /// Another colour put where some items were is what drawing it all again in that colour would give.
    func testATintIsWhatDrawingItAgainWouldGive() throws {
        let key = SiteColourKey(theme: site.themeJSON), size = CGSize(width: 120, height: 90), space = SiteColourKey.Space.p3
        let parts: [(item: String, frame: CGRect, part: Double)] = [
            ("background", CGRect(x: 0, y: 0, width: 120, height: 90), 1), ("paper", CGRect(x: 10, y: 10, width: 100, height: 70), 1),
            ("primary", CGRect(x: 20, y: 20, width: 40, height: 20), 1),  // a button, with white words on it and their soft edges
            ("white", CGRect(x: 30, y: 26, width: 4, height: 8), 1), ("white", CGRect(x: 34, y: 26, width: 1, height: 8), 0.5), ("white", CGRect(x: 29, y: 26, width: 1, height: 8), 0.4),
            ("primary", CGRect(x: 70, y: 20, width: 2, height: 10), 0.7), ("primary", CGRect(x: 75, y: 20, width: 1, height: 10), 0.45),  // thin words
            ("primary", CGRect(x: 20, y: 50, width: 30, height: 14), 0.18), ("primary", CGRect(x: 30, y: 54, width: 2, height: 6), 0.8),  // a badge, and a letter on it
            ("accent", CGRect(x: 60, y: 50, width: 30, height: 14), 1), ("mutedText", CGRect(x: 70, y: 66, width: 12, height: 6), 1),  // left alone
            ("divider", CGRect(x: 61, y: 20, width: 1, height: 20), 0.3), ("accent", CGRect(x: 60, y: 20, width: 1, height: 20), 0.5),  // two of them mixed, right beside the button
            ("white", CGRect(x: 42, y: 26, width: 1, height: 8), 0.2), ("white", CGRect(x: 44, y: 26, width: 1, height: 8), 0.1),  // the faintest edge of a word on the button
            ("black", CGRect(x: 50, y: 36, width: 10, height: 1), 0.08), ("black", CGRect(x: 50, y: 37, width: 10, height: 1), 0.15), ("black", CGRect(x: 50, y: 38, width: 10, height: 1), 0.25),  // and a shadow on it
            ("text", CGRect(x: 40, y: 36, width: 3, height: 1), 0.06), ("text", CGRect(x: 43, y: 37, width: 3, height: 1), 0.12), ("text", CGRect(x: 46, y: 38, width: 3, height: 1), 0.2),  // and one in a colour of the site's own
        ]
        let map = map(site), colours = Dictionary(uniqueKeysWithValues: map.allItems.compactMap { item in map.css(of: item.id).flatMap { CmsRGBA(css: $0) }.map { (item.id, hex($0)) } })
        /// The drawing with each item in a colour of its own, as `colour` says.
        func draw(_ colour: (String) -> SIMD3<Double>) -> [SIMD3<Double>] {
            var pixels = [SIMD3<Double>](repeating: SIMD3(repeating: 255), count: Int(size.width * size.height))
            for (item, frame, part) in parts {
                let ink = item == "white" ? SIMD3(repeating: 255) : item == "black" ? SIMD3(repeating: 0) : colour(item)
                for y in Int(frame.minY)..<Int(frame.maxY) { for x in Int(frame.minX)..<Int(frame.maxX) { pixels[y * 120 + x] += (ink - pixels[y * 120 + x]) * part } }
            }
            return pixels.map { $0.rounded(.toNearestOrAwayFromZero) }
        }
        let flat = draw { item in space.of(SiteColourKey.flat[key.ids.firstIndex(of: item)!]) }.flatMap { c -> [UInt8] in [UInt8(c.x), UInt8(c.y), UInt8(c.z), 255] }
        let tint = SiteColourTint(pixels: flat, width: 120, height: 90, key: key, space: space, items: ["primary"], colours: colours)
        let new = space.of(0x067768), wanted = draw { $0 == "primary" ? new : space.of(colours[$0]!) }, before = draw { space.of(colours[$0]!) }
        var worst = 0.0, changed = 0
        for index in wanted.indices {
            guard tint.shape[index] == 255 else { XCTAssertEqual(wanted[index], before[index], "left as it was at \(index % 120), \(index / 120)"); continue }
            changed += 1
            let at = index * 4, share = Double(tint.rest[at + 3]) / 255
            let made = SIMD3(Double(tint.rest[at]), Double(tint.rest[at + 1]), Double(tint.rest[at + 2])) + new * (1 - share)
            let off = made - wanted[index]
            worst = max(worst, abs(off.x), abs(off.y), abs(off.z))
        }
        XCTAssertLessThanOrEqual(worst, 4, "of 255")
        XCTAssertEqual(changed, wanted.indices.filter { wanted[$0] != before[$0] }.count)
        let barred = SiteColourTint(pixels: flat, width: 120, height: 90, key: key, space: space, items: ["primary"], colours: colours, glass: [CGRect(x: 0, y: 0, width: 120, height: 45)])
        XCTAssertFalse(barred.shape[0..<(45 * 120)].contains(255))
        let standing = SiteColourTint(pixels: flat, width: 120, height: 90, key: key, space: space, items: ["primary"], colours: colours, glass: [CGRect(x: 0, y: 0, width: 120, height: 45)], standing: [CGRect(x: 20, y: 20, width: 40, height: 20)])
        XCTAssertEqual(standing.shape[30 * 120 + 21], 255, "a button that stands on the bar")
        XCTAssertEqual(standing.shape[25 * 120 + 70], 0, "a word behind it")
        XCTAssertTrue(barred.shape.contains(255))
    }

    /// The fade, a wash over what the theme doesn't draw, and two items changing at once.
    func testATintOfAFadeAndOfWhatFollows() {
        let key = SiteColourKey(theme: site.themeJSON), space = SiteColourKey.Space.sRGB
        let stops = ["gradient.0", "gradient.1"].map { space.of(SiteColourKey.flat[key.ids.firstIndex(of: $0)!]) }
        let pixels = (0..<24).map { stops[0] + (stops[1] - stops[0]) * (Double($0) / 23) }.flatMap { c -> [UInt8] in [UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()), 255] }
        let colours: [String: UInt32] = ["gradient.0": 0x6F2D80, "gradient.1": 0xA17AB1]
        let one = SiteColourTint(pixels: pixels, width: 24, height: 1, key: key, space: space, items: ["gradient.1"], colours: colours)
        for x in 2..<22 { XCTAssertEqual(Double(one.rest[x * 4 + 3]) / 255, 1 - Double(x) / 23, accuracy: 0.05, "the other end's share, \(x) along") }
        let both = SiteColourTint(pixels: pixels, width: 24, height: 1, key: key, space: space, items: ["gradient.0", "gradient.1"], colours: colours)
        XCTAssertEqual(Set(both.shape), [255])
        XCTAssertEqual(both.rest.max(), 0, "nothing is left of what was there")
    }

    /// The edge of a phone's screen in a card's shadow: on a band that changes, then on the page below, which doesn't.
    func testRowsThatBeginInAShadow() {
        let key = SiteColourKey(theme: site.themeJSON), space = SiteColourKey.Space.sRGB, width = 24
        func flat(_ item: String) -> SIMD3<Double> { space.of(SiteColourKey.flat[key.ids.firstIndex(of: item)!]) }
        let shade = (0..<width).map { 0.06 + Double($0) * 0.012 }
        let rows: [(on: String, by: [Double])] = [("primary", [Double](repeating: 0, count: width)), ("primary", shade), ("background", shade), ("background", shade)]
        for ink in ["black", "text"] {
            let shadow = ink == "black" ? SIMD3(repeating: 0) : flat(ink)
            let pixels = rows.flatMap { row in row.by.map { flat(row.on) + (shadow - flat(row.on)) * $0 } }.flatMap { c -> [UInt8] in [UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()), 255] }
            let tint = SiteColourTint(pixels: pixels, width: width, height: rows.count, key: key, space: space, items: ["primary"], colours: ["primary": 0x6F2D80, "text": 0x202020, "background": 0xEFEFEF])
            XCTAssertFalse(tint.shape[0..<(2 * width)].contains(0), "all of the band changes, in a shadow or not")
            XCTAssertFalse(tint.shape[(2 * width)...].contains(255), "and none of the page")
            for x in 0..<width { XCTAssertEqual(Double(tint.rest[(width + x) * 4 + 3]) / 255, shade[x], accuracy: 0.03, "the share of a shadow in \(ink)") }
        }
    }

    /// A row of a shadow that happens to be a wash's colour isn't one: the rows by it are other colours.
    func testAWashIsAnArea() {
        let key = SiteColourKey(theme: site.themeJSON), space = SiteColourKey.Space.sRGB, width = 30
        func flat(_ item: String) -> SIMD3<Double> { space.of(SiteColourKey.flat[key.ids.firstIndex(of: item)!]) }
        func row(_ part: Double) -> [SIMD3<Double>] { (0..<width).map { (5..<25).contains($0) ? flat("background") + (flat("primary") - flat("background")) * part : flat("background") } }
        let rows = [row(0), row(0.06), row(0.1), row(0.14), row(0), row(0.14), row(0.14), row(0)]
        let pixels = rows.flatMap { $0 }.flatMap { c -> [UInt8] in [UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()), 255] }
        let tint = SiteColourTint(pixels: pixels, width: width, height: rows.count, key: key, space: space, items: ["primary"], colours: ["primary": 0x6F2D80, "background": 0xEFEFEF])
        XCTAssertEqual(rows.indices.map { tint.shape[$0 * width + 12] }, [0, 0, 0, 0, 0, 255, 255, 0])
    }

    /// A card on a band, with the band's edge on each side of it all in the card's shadow.
    func testBothSidesOfACardInItsShadow() {
        let key = SiteColourKey(theme: site.themeJSON), space = SiteColourKey.Space.sRGB, width = 40
        func flat(_ item: String) -> SIMD3<Double> { space.of(SiteColourKey.flat[key.ids.firstIndex(of: item)!]) }
        let band = (0..<width).map { _ in flat("primary") }
        let beside = (0..<width).map { x -> SIMD3<Double> in (10..<30).contains(x) ? flat("paper") : flat("primary") * (1 - 0.2 + 0.012 * Double(min(abs(x - 9), abs(x - 30)))) }
        let pixels = (band + band + beside + beside).flatMap { c -> [UInt8] in [UInt8(c.x.rounded()), UInt8(c.y.rounded()), UInt8(c.z.rounded()), 255] }
        let tint = SiteColourTint(pixels: pixels, width: width, height: 4, key: key, space: space, items: ["primary"], colours: ["primary": 0x6F2D80, "paper": 0xFFFFFF])
        for x in 0..<width { XCTAssertEqual(tint.shape[3 * width + x] == 255, !(10..<30).contains(x), "at \(x)") }
    }

    func testTheFadeIsFoundAllTheWayAlong() {
        let key = SiteColourKey(theme: site.themeJSON), space = SiteColourKey.Space.p3
        let stops = key.theme.objectValue!["gradient"]!.objectValue!["stops"]!.arrayValue!.compactMap { CmsRGBA(css: $0.stringValue) }.map { space.of(hex($0)) }
        XCTAssertEqual(stops.count, 2)
        let reader = SiteColourKey.Reader(key, space: space)
        XCTAssertEqual([0, 0.3, 0.7, 1].map { at -> String in
            let found = reader.read(pixel(stops[0] + (stops[1] - stops[0]) * at), over: nil, isWide: false)
            return found.most < 0 ? "nobody" : key.ids[Int(found.most)]
        }, ["gradient.0", "gradient.0", "gradient.1", "gradient.1"])
    }
}
