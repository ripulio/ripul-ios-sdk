import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// What is seen on a page, found among a block's settings wherever it is kept, and one thing of
/// several edited by itself (Model/SiteSight.swift, SitePhrase.swift, SiteItem.swift).
final class SitePhraseTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }

    /// A greeting as WAC Next's Home has it: a layout of its own, the plain parts kept beside it, and
    /// another look for someone with no name.
    private let greeting = #"""
    {"card":{"id":"greeting","query":"me","tone":"highlight","eyebrow":"{today|EEEE}","value":"Good {timeOfDay} {name}",
      "accessory":{"symbol":"person","label":"Profile","open":{"page":"account"}},
      "layout":{"kind":"stack","children":[{"kind":"text","id":"date","text":"{today|EEEE}"},{"kind":"text","id":"greeting","text":"Good {timeOfDay} {name}"},
        {"kind":"image","id":"art","label":"A sun","src":"{sun}"}]},
      "variants":[{"name":"no_name","when":{"column":"name","empty":true},"value":"Good {timeOfDay}",
        "layout":{"kind":"stack","children":[{"kind":"text","id":"greeting","text":"Good {timeOfDay}"}]}}]}}
    """#

    private func block(_ props: String) -> [String: CmsJSON] { ["props": json(props)] }
    private func item(_ card: String, kind: String? = nil, look: String? = nil) -> SiteItem {
        SiteItem(SitePart(path: ["props", "items", 0], kind: kind, look: look), in: block(#"{"items":[\#(card)]}"#))!
    }
    private func said(_ phrases: [SitePhrase]) -> [String] { phrases.filter(\.isWords).map { "\($0.label): \($0.text)" } }
    /// Where in the card, or in the block.
    private func places(_ paths: [[SiteKey]]) -> [[SiteKey]] { paths.map { Array($0.dropFirst(3)) } }

    // MARK: - Words among the settings

    func testACardWithItsOwnLayoutSaysWhatTheLayoutDoes() {
        let card = item(greeting), words = card.phrases.filter(\.isWords)
        XCTAssertEqual(said(words), ["Date: {today|EEEE}", "Greeting: Good {timeOfDay} {name}"], "what is drawn, and neither the parts it replaces nor what is only spoken")
        XCTAssertEqual(words.map { places($0.copies) }, [[["card", "eyebrow"]], [["card", "value"]]], "older apps draw the plain parts, so they are kept the same")
        XCTAssertEqual(card.otherWords.map(\.name), ["No name"])
        XCTAssertEqual(said(card.otherWords[0].phrases), ["Greeting: Good {timeOfDay}"])
        XCTAssertEqual(places(card.otherWords[0].phrases[0].copies), [["card", "variants", 0, "value"]])
        XCTAssertEqual(card.title, "Good {timeOfDay} {name}", "called by its first words, which a date alone is not")
    }

    func testALookSaysItsOwnWordsAndTheCardsForTheRest() {
        let card = item(#"{"rows":{"query":"pay","key":"id","card":{"title":"Payday","body":"Nothing to do","buttons":[{"label":"Open"}],"variants":[{"name":"today","title":"It's payday","lines":["{job}","A match?"],"buttons":[{"label":"Yes"},{"label":"No"},{"label":"Share","look":"icon"}]}]}}}"#, look: "today")
        XCTAssertEqual(said(card.phrases), ["Title: It's payday", "Body: Nothing to do", "Line 1: {job}", "Line 2: A match?", "Button 1: Yes", "Button 2: No"])
        XCTAssertEqual(card.otherWords.map(\.name), ["Usually"])
        XCTAssertEqual(said(card.otherWords[0].phrases), ["Title: Payday", "Button: Open"])
    }

    func testACardForEachKindOfRow() {
        let rows = #"{"rows":{"query":"all","key":"id","cardsBy":{"column":"kind","cards":{"holiday":{"title":"Holiday"},"sick":{"title":"Off sick"}}}}}"#
        XCTAssertEqual(said(item(rows, kind: "sick").phrases), ["Title: Off sick"])
        XCTAssertEqual(item(rows, kind: "sick").otherWords.count, 0)
        XCTAssertEqual(item(rows).phrases, [])
        XCTAssertEqual(item(rows).otherWords.map(\.name), ["Holiday", "Sick"], "which was picked isn't known, so each is there")
    }

    func testWordsDeepInABlocksSettings() {
        let words = SitePhrase.all(in: json(#"{"querySlug":"q","columns":[{"key":"a","label":"Week","value":"no"},{"key":"b","label":"Hours"}],"empty":{"title":"Nothing yet"},"review":{"heading":"To approve"},"visibleWhen":{"value":"Not read"},"root":{"kind":"stack","children":[{"kind":"badge","text":"New"},{"kind":"text","text":"Hidden","hidden":true}]}}"#))
        XCTAssertEqual(said(words), ["Badge: New", "Text: Hidden", "Column 1: Week", "Column 2: Hours", "Empty: title: Nothing yet", "Review: heading: To approve"], "a piece of a design that is hidden is kept from VoiceOver, and still seen")
    }

    // MARK: - Words seen on the page

    private func seen(_ words: String...) -> [SiteSight.Seen] {
        words.enumerated().map { .init(text: $1, frame: CGRect(x: 0, y: CGFloat($0) * 30, width: 100, height: 20)) }
    }
    private func match(_ props: String, _ seen: [SiteSight.Seen], rows: [[String: String]] = [[:]]) -> [[String]] {
        let all = SitePhrase.all(in: json(props))
        return SiteSight.match(seen, to: all) { phrase in
            rows.map { row in row.reduce(phrase.text) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) } }
        }.map { $0.map { all[$0].path.map { step in switch step { case .key(let key): key; case .index(let index): "\(index)" } }.joined(separator: ".") } }
    }

    func testWhatIsSeenIsFoundWhereverItIsKept() {
        let props = #"{"kind":"text","emptyText":"Nothing here","tone":"Primary","panels":[{"strange":{"deeper":"Good {timeOfDay} {name}"}},{"title":"**Pay** day"}],"actions":[{"label":"Yes, it did"},{"label":"No"}]}"#
        XCTAssertEqual(match(props, seen("Good morning Peter", "PAY  DAY", "Tuesday"), rows: [["timeOfDay": "morning", "name": "Peter"]]),
                       [["panels.0.strange.deeper"], ["panels.1.title"], []], "by what it says, whatever the setting is called, and data is found nowhere")
        XCTAssertEqual(match(props, seen("Yes, it did", "N O", "Good mor…"), rows: [["timeOfDay": "morning", "name": "Peter"]]),
                       [["actions.0.label"], ["actions.1.label"], ["panels.0.strange.deeper"]], "set wide apart, or cut short for want of room")
        XCTAssertEqual(match(props, seen("text", "primary", "Primary")), [[], [], ["tone"]], "a name or a code is what is seen only to the letter")
    }

    func testWhatOnlySaysHowACharacterIsDrawnIsNoDifference() {
        XCTAssertEqual(match(#"{"title":"\u2757\uFE0F Remember"}"#, seen("\u{2757} Remember")), [["title"]])
        XCTAssertEqual(match(#"{"title":"Uses {today}"}"#, seen("Uses {today}"), rows: [["today": "23 Dec"]]), [["title"]], "nor is a slot left as it is")
    }

    func testAPartOfALongText() {
        let props = ##"{"description":"Hotel rooms, salon practitioners and a team rota","source":"# Opening hours\n- **Monday** to Friday\n2. See [the rota](/rota) first\n| Room | Beds |","searchPlaceholder":"Search offers"}"##
        XCTAssertEqual(match(props, seen("Hotel rooms, salon practi", "Opening hours", "Monday to Friday", "See the rota first", "Beds", "Hotel", "Search offers")),
                       [["description"], ["source"], ["source"], ["source"], ["source"], [], ["searchPlaceholder"]], "cut short, or a line of it; but not on the strength of a word")
        XCTAssertEqual(said(SitePhrase.all(in: json(#"{"searchPlaceholder":"Search offers","lockedText":"Gold only","querySlug":"q"}"#))), ["Locked text: Gold only", "Search placeholder: Search offers"])
    }

    func testARowsWordsAreItsTemplates() {
        let props = #"{"querySlug":"jobs","row":{"title":"{job}","lines":["{hours}h this week"]}}"#
        XCTAssertEqual(match(props, seen("KFC", "3h this week", "Tesco", "9h this week"), rows: [["job": "KFC", "hours": "3"], ["job": "Tesco", "hours": "9"]]),
                       [["row.title"], ["row.lines.0"], ["row.title"], ["row.lines.0"]])
    }

    func testTheSameWordsInSeveralPlaces() {
        let props = #"{"columns":[{"label":"Hours"},{"label":"Pay"},{"label":"Hours"}]}"#
        XCTAssertEqual(match(props, seen("Hours", "Pay", "Hours")), [["columns.0.label"], ["columns.1.label"], ["columns.2.label"]], "each in its turn")
        XCTAssertEqual(match(props, seen("Hours")), [["columns.0.label", "columns.2.label"]], "either, when one is out of sight")
        XCTAssertEqual(match(props, seen("Hours · 12", "Paying")), [["columns.0.label", "columns.2.label"], []], "with a figure beside it, but not inside another word")
    }

    func testReadingOrder() {
        let things = [CGRect(x: 200, y: 41, width: 10, height: 10), CGRect(x: 0, y: 90, width: 10, height: 10), CGRect(x: 0, y: 40, width: 10, height: 10)].map { SiteSight.Seen(text: "", frame: $0) }
        XCTAssertEqual(SiteSight.inOrder([0, 1, 2], of: things), [2, 0, 1])
    }

    func testTheThingThatHoldsAWord() {
        let form = block(#"{"sections":[{"title":"You","fields":[{"label":"Name"},{"label":"Age"}]}],"notes":["one two"],"cards":[{"card":{"layout":{"children":[{"text":"Hi"}]}}}],"root":{"children":[{"text":"Hi"}]}}"#)
        let field = SitePart(holding: ["props", "sections", 0, "fields", 1, "label"], in: form)
        XCTAssertEqual(field?.path, ["props", "sections", 0, "fields", 1])
        XCTAssertEqual(field?.holders(in: form).map(\.path), [["props", "sections", 0]])
        XCTAssertEqual(SitePart(holding: ["props", "cards", 0, "card", "layout", "children", 0, "text"], in: form)?.path, ["props", "cards", 0], "a layout is one thing")
        XCTAssertNil(SitePart(holding: ["props", "root", "children", 0, "text"], in: form))
        XCTAssertNil(SitePart(holding: ["props", "notes", 0], in: form), "a word is no thing of its own")
    }

    // MARK: - Its other settings

    func testTheRestOfACardsSettingsAreTheOnesItDraws() async {
        let type = await SiteBlockCatalogue.bundled()["cards"]!
        func settings(_ item: SiteItem) -> [(title: String, paths: [[SiteKey]])] {
            item.settings(in: type, without: Set(item.phrases.filter(\.isWords).flatMap { [$0.path] + $0.copies })).map { ($0.title, places($0.settings.map(\.path))) }
        }
        let laidOut = settings(item(greeting))
        XCTAssertEqual(laidOut.map(\.title), ["Where it comes from", "What it does", "How it looks", "When it shows"], "under the headings its form has")
        for key: SiteKey in ["title", "value", "eyebrow", "id"] { XCTAssertFalse(laidOut.flatMap(\.paths).contains(["card", key]), "\(key) would change nothing on the page") }
        XCTAssertEqual(laidOut[1].paths.first, ["card", "tap"], "in its order, not by name")
        for key: SiteKey in ["tone", "layout", "variants"] { XCTAssertTrue(laidOut[2].paths.contains(["card", key]), "\(key)") }
        XCTAssertTrue(laidOut[0].paths.contains(["card", "query"]))

        let drawn = settings(item(greeting, look: "no_name")).flatMap(\.paths)
        XCTAssertTrue(drawn.contains(["card", "variants", 0, "layout"]), "a look's own part is changed where the look keeps it")
        XCTAssertTrue(drawn.contains(["card", "tone"]))

        let rows = settings(item(#"{"rows":{"query":"pay","key":"id","card":{"title":"Payday"}}}"#))
        XCTAssertEqual(rows.map(\.title), ["What it says", "What it does", "How it looks", "When it shows"])
        XCTAssertTrue(rows[0].paths.contains(["rows", "card", "body"]), "a part it hasn't got can be added")
        XCTAssertFalse(rows[0].paths.contains(["rows", "card", "title"]), "its words are listed already")
        XCTAssertEqual(rows[3].paths.first, ["rows", "card", "when"])
        XCTAssertFalse(rows[3].paths.contains(["rows", "query"]), "which list it is is no one design's to say")
        XCTAssertFalse(rows[3].paths.contains(["rows", "card", "query"]), "a list of the card's own fills in nothing here")
    }

    /// WAC Next's Jobs page called the card of every job "Archive", after its swipe (Peter, 28 December 2026).
    func testACardIsNotCalledAfterWhatIsDoneToIt() {
        let swipe = #""swipe":{"trailing":[{"label":"Archive","run":"archive_job"}]}"#
        let every = item(#"{"rows":{"query":"jobs","key":"id","card":{"title":"{name}","body":"{role}",\#(swipe)}}}"#)
        XCTAssertEqual(every.title, "Card design", "it is no one job's")
        XCTAssertEqual(every.firstWords?.text, "{name}")
        let archive = every.phrases.first { $0.text == "Archive" }!
        XCTAssertTrue(every.isShownWithItsAction(archive))
        XCTAssertFalse(every.isShownWithItsAction(every.firstWords!))
        XCTAssertEqual(item(#"{"rows":{"query":"pay","cardsBy":{"column":"kind","cards":{"bonus":{"title":"{x}"}}}}}"#, kind: "bonus").title, "Bonus card design")
        XCTAssertEqual(item(#"{"card":{"id":"a","title":"{name}",\#(swipe)}}"#).title, "{name}", "which the page fills in")
        XCTAssertEqual(item(#"{"card":{"id":"a","title":"Shift timing",\#(swipe)}}"#).title, "Shift timing")
        XCTAssertEqual(item(#"{"card":{"id":"a",\#(swipe)}}"#).title, "Card 1")
        // With nothing else on it, what its buttons say is all there is to call it by. Not where they go, and not with words of its own.
        let buttons = #""buttons":[{"label":"Privacy policy","open":{"web":"{url}","title":"{name}"}},{"label":"Terms","run":"terms"}]"#
        XCTAssertEqual(item(#"{"card":{"id":"a",\#(buttons)}}"#).title, "Privacy policy, Terms")
        XCTAssertEqual(item(#"{"card":{"id":"a","body":"Read these",\#(buttons)}}"#).title, "Read these")
        XCTAssertEqual(item(#"{"card":{"id":"a","eyebrow":"Hours","title":"Shift timing"}}"#).title, "Shift timing", "not its small heading")
        XCTAssertEqual(item(#"{"card":{"id":"a","eyebrow":"Hours","body":"How long"}}"#).title, "Hours")
    }

    func testSettingsAreFollowedDownToAnyThing() async {
        let catalogue = await SiteBlockCatalogue.bundled()
        let strip = block(#"{"items":[{"label":"Hours","value":"{hours}"}]}"#)
        XCTAssertFalse(catalogue["kpiStrip"]!.fields(at: ["props", "items", 0], in: strip).isEmpty)
        XCTAssertEqual(catalogue["kpiStrip"]!.fields(at: ["props", "nothing", 0], in: strip), [])
    }

    // MARK: - Changing them

    @MainActor
    func testOneCardAmongSeveral() async {
        let site = SiteDocument(json: ["id": .string("cms_a"), "pages": json(#"[{"id":"p","slug":"home","blocks":{"layout":"list","items":[{"id":"b","type":"cards","slug":"c","props":{"items":[\#(greeting),{"card":{"id":"two","title":"Second"}}]}}]}}]"#)])
        let editor = SiteEditor(site: site, server: FakeServer(live: site), saveDelay: .seconds(600))
        let ref = SiteBlockRef(pageId: "p", blockId: "b")
        func greets() -> String? { editor.item?.phrases.first { $0.label == "Greeting" }?.text }
        func id() -> String? { editor.item?.json[["card", "id"]]?.stringValue }
        editor.selection = ref
        XCTAssertNil(editor.item)
        editor.selectedPart = SitePart(path: ["props", "items", 0])
        let phrase = editor.item!.phrases.first { $0.label == "Greeting" }!
        for text in ["Good", "", "Hey {name}"] { editor.set(ref, [phrase.path] + phrase.copies, to: text, name: "Change Greeting") }
        XCTAssertEqual(greets(), "Hey {name}")
        XCTAssertEqual(editor.item?.json[["card", "value"]], .string("Hey {name}"))
        editor.undo()
        XCTAssertEqual(greets(), "Good {timeOfDay} {name}", "what was typed in one go is one step")

        editor.duplicateItem(called: "Greeting")
        XCTAssertEqual(editor.item?.index, 1)
        let copy = id()
        XCTAssertNotNil(copy)
        XCTAssertNotEqual(copy, "greeting", "two cards of one id are one card to the app")
        editor.moveItem(by: 1, called: "Greeting")
        XCTAssertEqual(id(), copy)
        XCTAssertFalse(editor.canMoveItem(by: 1))
        editor.removeItem(called: "Greeting")
        XCTAssertEqual(editor.selection, ref)
        XCTAssertNil(editor.selectedPart, "what held it")
        editor.selectedPart = SitePart(path: ["props", "items", 5])
        XCTAssertNil(editor.item, "one that isn't there is none")
    }

    /// A page's title is on the page, and is changed as if it were a block of it.
    func testAPagesHeader() {
        var site = SiteDocument(json: ["theme": json(#"{"defaultPageMasthead":"brand"}"#), "pages": json(#"[{"id":"plain","title":"Jobs","blocks":{"items":[]}},{"id":"own","title":"Pay","masthead":{"title":"Your pay","style":"tall"},"blocks":{"items":[]}}]"#)])
        func header(_ page: String) -> SiteBlockRef { SiteBlockRef(pageId: page, blockId: CmsMasthead.pageBlockId) }
        func says(_ page: String) -> [String] { said(SitePhrase.all(in: site.block(header(page))?["props"])) }
        XCTAssertEqual(says("plain"), ["Title: Jobs"])
        XCTAssertEqual(says("own"), ["Title: Your pay"])
        XCTAssertNil(site.place(of: header("plain")), "it can't be moved, copied or deleted")

        XCTAssertTrue(site.set(header("plain"), ["props", "title"], to: .string("Work")))
        XCTAssertEqual(site.page("plain")?.string("title"), "Work")
        XCTAssertNil(site.page("plain")?["masthead"], "and nothing else is changed")
        XCTAssertTrue(site.set(header("own"), ["props", "title"], to: .string("Wages")))
        XCTAssertEqual(site.page("own")?.string("title"), "Pay")
        XCTAssertEqual(site.page("own")?["masthead"], json(#"{"title":"Wages","style":"tall"}"#))
        XCTAssertTrue(site.set(header("plain"), ["props", "subtitle"], to: .string("This week")))
        XCTAssertEqual(says("plain"), ["Title: Work", "Subtitle: This week"])
        XCTAssertNil(site.block(SiteBlockRef(pageId: "gone", blockId: CmsMasthead.pageBlockId)))
    }
}
