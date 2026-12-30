import XCTest
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// The values in a text: which of its words are values, what they are called, how they can be written and where they
/// come from (Model/SiteTemplate.swift, SiteValue.swift).
final class SiteValueTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }
    private let pounds = SiteValueStyle(money: "£")
    private let mark = SiteTemplate.mark

    /// As the jobs list has them. The last has no role and no pay.
    private var jobs: [[String: CmsJSON]] {
        json(#"""
        [{"id":101,"user_id":"u1","name":"KFC","job_logo":"https://x.test/k.png","color":"#C2410C","role_label":"Team Member","shifts":12,"hours":96.5,"pay":1103.2,"starts":"2026-12-28T09:30:00"},
         {"id":102,"user_id":"u1","name":"Harbour Café","job_logo":null,"color":"#0F766E","role_label":"Barista","shifts":4,"hours":31,"pay":412,"starts":"2026-12-29T17:00:00"},
         {"id":103,"user_id":"u1","name":"City Library","job_logo":null,"color":null,"role_label":null,"shifts":0,"hours":0,"pay":null,"starts":null}]
        """#).arrayValue!.compactMap(\.objectValue)
    }

    // MARK: - A text and the values in it

    func testATextIsReadAndWrittenBackToTheLetter() {
        for text in ["", "KFC", "{name}", "{role_label} · {shifts} shifts", "{pay|£#,##0.00}", "{pay|}", "{ name }", "Good {timeOfDay} {name}", "{job.name}{role}", "{today|EEE d MMM, HH:mm}",
                     "{@jobs.name}", "{\"a\": 1}", "a { b", "}{", "{Job Name}", "Line one\n{name}\n\nLine four", "👩‍🍳 {name} 🍟"] {
            XCTAssertEqual(SiteTemplate(text).text, text)
            let read = SiteTemplate(text)
            XCTAssertEqual(SiteTemplate(shown: read.shown, values: read.values).text, text, "and from a box")
        }
    }

    func testOnlyWhatIsFilledInIsAValue() {
        XCTAssertEqual(SiteTemplate("{role_label} · {pay|£#,##0.00}").values.map(\.name), ["role_label", "pay"])
        XCTAssertEqual(SiteTemplate("{role_label} · {pay|£#,##0.00}").values.map(\.format), [nil, "£#,##0.00"])
        XCTAssertEqual(SiteTemplate("{Job Name} {@jobs.name} { name } {\"a\": 1} {}").values, [], "the website shows these as they are written")
        XCTAssertEqual(SiteTemplate("Hi {name}!").shown, "Hi \(mark)!")
    }

    /// The same as the app that draws it: a text has a value here if, and only if, it is filled in there.
    func testTheAppFillsInTheSameOnes() {
        let row = json(#"{"name":"KFC","pay":1103.2,"job.name":"Kitchen"}"#).objectValue!
        for text in ["{name}", "{pay|£#,##0.00}", "{job.name}", "Hi {name}!"] {
            let line = CmsListRowLayout.fill(text, row: row) { CmsCards.presentation($0, columns: nil) }
            XCTAssertFalse(line?.contains("{") ?? true, text)
            XCTAssertEqual(SiteTemplate(text).values.count, 1, text)
        }
    }

    // MARK: - Putting one in

    private func put(_ name: String, in text: String, at place: Range<Int>) -> String {
        let (template, caret) = SiteTemplate(text).putting(.init(name), in: place), shown = template.shown as NSString
        return SiteTemplate(shown: shown.substring(to: caret) + "‸" + shown.substring(from: caret), values: template.values).text
    }

    func testAValueGoesWhereSomebodyIsTyping() {
        XCTAssertEqual(put("name", in: "", at: 0..<0), "{name}‸")
        XCTAssertEqual(put("pay", in: "{role} · ", at: 4..<4), "{role} · {pay}‸")
        XCTAssertEqual(put("pay", in: "{role} · {shifts} shifts", at: 4..<4), "{role} · {pay} ‸{shifts} shifts", "apart from the one it lands against")
        XCTAssertEqual(put("name", in: "Good", at: 4..<4), "Good {name}‸", "and from words")
        XCTAssertEqual(put("name", in: "Hi !", at: 3..<3), "Hi {name}‸!")
        XCTAssertEqual(put("pay", in: "£", at: 1..<1), "£{pay}‸")
        XCTAssertEqual(put("name", in: "Dear friend,", at: 5..<11), "Dear {name}‸,", "in place of what was chosen")
        XCTAssertEqual(put("pay", in: "{a} {b} {c}", at: 0..<3), "{pay}‸ {c}")
        XCTAssertEqual(put("name", in: "Hi", at: 99..<120), "Hi {name}‸", "a place that has gone is the end")
        XCTAssertEqual(put("name", in: "👩‍🍳 ", at: 6..<6), "👩‍🍳 {name}‸", "counted as a box counts")
    }

    // MARK: - Taking one out

    func testAValueGoesWithWhatOnlyJoinedIt() {
        func without(_ index: Int, _ text: String) -> String { SiteTemplate(text).without(index).text }
        XCTAssertEqual(without(1, "{role} · {pay}"), "{role}")
        XCTAssertEqual(without(0, "{role} · {pay}"), "{pay}")
        XCTAssertEqual(without(1, "{a} · {b} · {c}"), "{a} · {c}")
        XCTAssertEqual(without(1, "{a} · {b} {c}"), "{a} · {c}", "what can be seen joins better than a space")
        XCTAssertEqual(without(1, "{a} {b} · {c}"), "{a} · {c}")
        XCTAssertEqual(without(1, "Good {timeOfDay} {name}"), "Good {timeOfDay}")
        XCTAssertEqual(without(0, "Good {timeOfDay} {name}"), "Good {name}")
        XCTAssertEqual(without(0, "Worked {hours} hours"), "Worked hours", "words are somebody's, and stay")
        XCTAssertEqual(without(1, "{role} · {shifts} shifts"), "{role} shifts")
        XCTAssertEqual(without(0, "{name}"), "")
        XCTAssertEqual(without(0, "Hi {name}"), "Hi")
        XCTAssertEqual(without(5, "{name}"), "{name}", "one that isn't there")
    }

    func testAnotherWayOfWritingIt() {
        let text = SiteTemplate("{role} · {pay}")
        XCTAssertEqual(text.changing(1, to: .init("pay", as: "£#,##0")).text, "{role} · {pay|£#,##0}")
        XCTAssertEqual(text.changing(1, to: .init("pay", as: nil)).text, "{role} · {pay}")
        XCTAssertEqual(text.changing(1, to: .init("hours")).text, "{role} · {hours}")
    }

    /// Said of a value before it is seen: so it is held to what the app does with the same text and a row that has nothing.
    func testWhatGoesWithAValueThatHasNothingToShow() {
        func going(_ text: String, _ index: Int, inLayout: Bool = false) -> [String]? { SiteTemplate(text).wordsGoing(with: index, inLayout: inLayout) }
        XCTAssertNil(going("Hi {name}", 0), "all of it")
        XCTAssertEqual(going("{role} · {pay}", 1), ["·"])
        XCTAssertEqual(going("{role} · {shifts} shifts", 1), ["·", "shifts"])
        XCTAssertEqual(going("At {place}, {role}", 0), ["At", ","])
        XCTAssertEqual(going("{a}{b}", 1), [])

        let full = json(#"{"a":"A","b":"B","c":"C"}"#).objectValue!
        for text in ["{a} - {b} + {c}", "x {a} - {b} + {c} y", "{a} - {b}", "x {a} - {b} y"] {
            let template = SiteTemplate(text)
            for (index, value) in template.values.enumerated() {
                let row = full.filter { $0.key != value.name }
                for inLayout in [false, true] {
                    let said = inLayout ? CmsPrimitives.fill(text) { name, _ in row[name]?.stringValue ?? "" } : CmsListRowLayout.fill(text, row: row) { CmsCards.presentation($0, columns: nil) }
                    let gone = template.wordsGoing(with: index, inLayout: inLayout) ?? [], stays = ["x", "-", "+", "y"].filter { text.contains($0) && !gone.contains($0) }
                    for word in gone { XCTAssertFalse(said!.contains(word), "\(text) without \(value.name): \(word) goes, but \(said!)") }
                    for word in stays { XCTAssertTrue(said!.contains(word), "\(text) without \(value.name): \(word) stays, but \(said!)") }
                }
            }
        }
    }

    // MARK: - What they are called

    func testAValueGoesByItsPlainName() {
        XCTAssertEqual(SiteValue.label("role_label", among: ["role_label", "name"]), "Role")
        XCTAssertEqual(SiteValue.label("role_label", among: ["role_label", "role"]), "Role label", "not two called Role")
        XCTAssertEqual(SiteValue.label("role", among: ["role_label", "role"]), "Role")
        XCTAssertEqual(SiteValue.label("job.name", among: []), "Job name")
        XCTAssertEqual(SiteValue.label("startsAt", among: []), "Starts at")
        XCTAssertEqual(SiteValue.label("label", among: []), "Label")
    }

    func testTheJobsListAsAPersonReadsIt() {
        let values = SiteValues(rows: jobs)
        XCTAssertEqual(values.list.map(\.label), ["Name", "Role", "Hours", "Shifts", "Pay", "Starts"], "names, words, numbers, sums and then days")
        XCTAssertEqual(values.codes.map(\.label), ["Colour", "Id", "Job logo", "User id"], "what few texts want is by itself")
        XCTAssertEqual(values.always.map(\.label), ["Today’s date", "Time of day"])
        XCTAssertEqual(values["pay"]?.kind, .money)
        XCTAssertEqual(values["hours"]?.kind, .number(hasParts: true))
        XCTAssertEqual(values["shifts"]?.kind, .number(hasParts: false))
        XCTAssertEqual(values["starts"]?.kind, .day(hasTime: true))
        XCTAssertEqual(values.label("role_label"), "Role")
        XCTAssertEqual(values.label("payy"), "Payy")
    }

    func testWhatKindAValueIs() {
        func kind(_ name: String, _ values: String) -> SiteValue.Kind { SiteValue.kind(of: name, json("[\(values)]").arrayValue!) }
        XCTAssertEqual(kind("total_pay", "12"), .money)
        XCTAssertEqual(kind("net_pay", #""12.50""#), .money, "kept as words because it has parts")
        XCTAssertEqual(kind("pay_periods", "12"), .number(hasParts: false))
        XCTAssertEqual(kind("tax_year", "2026"), .number(hasParts: false))
        XCTAssertEqual(kind("paid", "1, 0"), .number(hasParts: false), "a yes or a no")
        XCTAssertEqual(kind("pay", "0"), .money, "nothing earned yet")
        XCTAssertEqual(kind("phone", #""07700900123""#), .words)
        XCTAssertEqual(kind("day", #""2026-12-28""#), .day(hasTime: false))
        XCTAssertEqual(kind("day", #""2026-12-28", "", null"#), .day(hasTime: false), "a blank says nothing about it")
        XCTAssertEqual(kind("day", #""2026-12-28", "Tomorrow""#), .words)
        XCTAssertEqual(kind("created_at", "1766900000"), .day(hasTime: true))
        XCTAssertEqual(kind("note", ##""#hashtag day""##), .words)
        XCTAssertEqual(kind("shade", ##""#C2410C""##), .code)
        XCTAssertEqual(kind("site", #""https://ripul.io""#), .code)
        XCTAssertEqual(kind("anything", ""), .words)
    }

    func testAViewsOtherListsAreInItsRows() {
        let values = SiteValues(rows: [json(##"{"hours":3,"job":{"name":"KFC","color":"#C2410C"},"breaks":[{}]}"##).objectValue!])
        XCTAssertEqual(values.list.map(\.name), ["job.name", "hours"])
        XCTAssertEqual(values.codes.map(\.name), ["job.color"])
        XCTAssertTrue(values.isMissing("job.nmae"))
        XCTAssertFalse(values.isMissing("place.name"), "that part of the rows may be on its way")
        XCTAssertTrue(values.isMissing("breaks"), "a list says nothing in words")
    }

    func testAValueTheListHasNotGot() {
        let values = SiteValues(rows: jobs)
        XCTAssertTrue(values.isMissing("payy"))
        XCTAssertFalse(values.isMissing("pay"), "though one of them has none")
        XCTAssertFalse(values.isMissing("today"))
        XCTAssertFalse(SiteValues(rows: []).isMissing("payy"), "nobody knows, before the list is there")
    }

    func testFindingOne() {
        let values = SiteValues(rows: jobs)
        XCTAssertEqual(values.finding("ro").list.map(\.name), ["role_label"])
        XCTAssertEqual(values.finding("LOGO").codes.map(\.name), ["job_logo"])
        XCTAssertEqual(values.finding("day").always.map(\.name), ["today", "timeOfDay"])
        XCTAssertEqual(values.finding("  ").list.count, 6)
    }

    // MARK: - How they are written

    private func said(_ value: SiteValue, _ style: SiteValueStyle, _ row: [String: CmsJSON]) -> [String] {
        value.ways(style).map { way in CmsListRowLayout.fill(SiteTemplate.Value(value.name, as: way.format).written, row: row) { CmsCards.presentation($0, columns: nil) } ?? "" }
    }

    func testASumIsPutInAsMoney() {
        let pay = SiteValues(rows: jobs)["pay"]!
        XCTAssertEqual(pay.usual(pounds).written, "{pay|£#,##0.00}")
        XCTAssertEqual(said(pay, pounds, jobs[0]), ["£1,103.20", "£1,103", "1,103.2"])
        XCTAssertEqual(pay.ways(pounds).map(\.words), ["pounds and pence", "whole pounds", "just the number"])
        XCTAssertEqual(pay.ways(SiteValueStyle(money: "$")).map(\.words), ["dollars and cents", "whole dollars", "just the number"])
    }

    func testANumberIsPutInAsItComes() {
        let hours = SiteValues(rows: jobs)["hours"]!
        XCTAssertEqual(hours.usual(pounds).written, "{hours}")
        XCTAssertEqual(said(hours, pounds, jobs[0]), ["96.5", "96", "96.50", "£96.50"])
    }

    func testADayIsPutInAsPeopleWriteIt() {
        let starts = SiteValues(rows: jobs)["starts"]!
        XCTAssertEqual(starts.usual(pounds).written, "{starts|EEE d MMM, HH:mm}")
        XCTAssertTrue(said(starts, pounds, jobs[0]).contains("Monday"))
        XCTAssertTrue(said(starts, pounds, jobs[0]).contains("09:30"))
        XCTAssertEqual(SiteValues.builtIn[0].usual(pounds).written, "{today|EEE d MMM}")
        XCTAssertEqual(SiteValues.builtIn[1].usual(pounds).written, "{timeOfDay}")
    }

    func testASiteIsFollowedInHowItWritesThem() {
        let style = SiteValueStyle(of: json(#"""
        {"pages":[{"title":"Pay {pay|€#,##0}"},{"title":"{pay|€#,##0} and {pay|€#,##0.00}"},{"columns":[{"key":"hours","format":"0.0\"h\""}]},{"title":"{today|EEEE}"}]}
        """#), locale: Locale(identifier: "en_GB"))
        XCTAssertEqual(style.money, "€")
        XCTAssertEqual(style.formats["pay"], "€#,##0", "the way it is written most")
        let values = SiteValues(rows: jobs)
        XCTAssertEqual(values["pay"]!.usual(style).written, "{pay|€#,##0}")
        XCTAssertEqual(values["pay"]!.ways(style).map(\.words), ["whole euros", "euros and cents", "just the number"])
        XCTAssertEqual(values["hours"]!.usual(style).written, #"{hours|0.0"h"}"#)
        XCTAssertEqual(values["hours"]!.ways(style).first?.words, "as elsewhere on this site")
        XCTAssertEqual(SiteValues.builtIn[0].usual(style).written, "{today|EEE d MMM}", "a day by itself is no rule for today")
        XCTAssertEqual(SiteValueStyle(of: json(#"{"pages":[]}"#), locale: Locale(identifier: "en_GB")).money, "£", "with nothing to go by, this device's")
    }

    // MARK: - Where they come from

    private func source(_ props: String, _ path: [SiteKey]) -> SiteTextSource { SiteTextSource(of: ["props"] + path, in: ["props": json(props)]) }

    func testATextIsFilledInByTheRowItIsDrawnFor() {
        let cards = #"{"items":[{"rows":{"query":"my_job_totals","card":{"query":"me","title":"{name}","layout":{"kind":"stack","children":[{"kind":"text","text":"{name}"}]}}}},{"card":{"query":"me","title":"{name}"}},{"card":{"title":"Hi"}}]}"#
        XCTAssertEqual(source(cards, ["items", 0, "rows", "card", "title"]), .init(list: "my_job_totals"), "and not by a list of the card's own")
        XCTAssertEqual(source(cards, ["items", 0, "rows", "card", "layout", "children", 0, "text"]), .init(list: "my_job_totals", isInLayout: true))
        XCTAssertEqual(source(cards, ["items", 1, "card", "title"]), .init(list: "me"))
        XCTAssertEqual(source(cards, ["items", 2, "card", "title"]), .init(list: nil))
    }

    func testATextThatIsRepeatedHasARowOfItsOwn() {
        let layout = #"""
        {"query":"week","root":{"kind":"stack","children":[{"kind":"text","text":"{total}"},{"kind":"repeat","fromColumn":"days","child":{"kind":"repeat","fromColumn":"shifts","child":{"kind":"text","text":"{start}"}}},
          {"kind":"repeat","rows":"jobs","child":{"kind":"text","text":"{name}"}}]}}
        """#
        XCTAssertEqual(source(layout, ["root", "children", 0, "text"]), .init(list: "week", isInLayout: true))
        XCTAssertEqual(source(layout, ["root", "children", 1, "child", "child", "text"]), .init(list: "week", inside: ["days", "shifts"], isInLayout: true))
        XCTAssertEqual(source(layout, ["root", "children", 2, "child", "text"]), .init(list: "jobs", isInLayout: true, isOfRepeat: true))
    }

    func testAPlainBlocksList() {
        XCTAssertEqual(source(#"{"querySlug":"totals","items":[{"value":"{takings}"}]}"#, ["items", 0, "value"]), .init(list: "totals"))
        XCTAssertEqual(source(#"{"headerQuery":"home","heading":"{n} jobs"}"#, ["heading"]), .init(list: "home"))
        XCTAssertEqual(source(#"{"title":"Good {timeOfDay}"}"#, ["title"]), .init(list: nil))
    }

    // MARK: - Which texts have them

    func testABlockSaysWhichOfItsTextsTakeValues() async {
        let catalogue = await SiteBlockCatalogue.bundled()
        func takes(_ type: String, _ props: String, _ path: [SiteKey]) -> SiteBlockCatalogue.Field.Values? {
            catalogue[type]!.values(at: ["props"] + path, in: ["type": .string(type), "props": json(props)])
        }
        let card = #"{"title":"Hi","body":{"text":"There"},"lines":["One",{"text":"Two"}],"figures":[{"label":"Pay","value":"1"}],"buttons":[{"label":"Go"}],"layout":{"kind":"stack","children":[{"kind":"text","text":"Hi"},{"kind":"code","text":"{a}"}]}}"#
        for (props, home) in [(#"{"items":[{"card":\#(card)}]}"#, ["items", 0, "card"] as [SiteKey]), (#"{"items":[{"rows":{"query":"q","card":\#(card)}}]}"#, ["items", 0, "rows", "card"])] {
            for path in [["title"], ["body", "text"], ["lines", 0], ["lines", 1, "text"], ["figures", 0, "value"], ["layout", "children", 0, "text"]] as [[SiteKey]] {
                XCTAssertEqual(takes("cards", props, home + path), .all, "\(path)")
            }
            XCTAssertNil(takes("cards", props, home + ["layout", "children", 1, "text"]), "code is shown as it is written")
            XCTAssertNil(takes("cards", props, home + ["buttons", 0, "label"]), "a button says what is written")
            XCTAssertNil(takes("cards", props, home + ["figures", 0, "label"]))
        }
        XCTAssertEqual(takes("masthead", #"{"title":"Hi"}"#, ["title"]), .all)
        XCTAssertEqual(takes("map", #"{"title":"{name}"}"#, ["title"]), .all)
        XCTAssertEqual(takes("agGrid", #"{"listRow":{"title":"{name}","lines":["{pay}"]}}"#, ["listRow", "lines", 0]), .all)
        XCTAssertEqual(takes("section", #"{"heading":"Hi"}"#, ["heading"]), .plain, "a heading fills them in as they come")
        XCTAssertEqual(takes("kpiStrip", #"{"items":[{"label":"Pay","value":"{pay}"}]}"#, ["items", 0, "value"]), .plain, "and a figure has a setting of its own for how it is written")
        XCTAssertNil(takes("text", #"{"content":"Hi"}"#, ["content"]))
        XCTAssertNil(takes("trialBanner", #"{"text":"{days}"}"#, ["text"]), "its own words in braces are not a list's")
    }
}
