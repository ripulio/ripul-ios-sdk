import XCTest
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// A header's title and the line under it are texts like any other. Peter, 28 December 2026: "shouldn't that field be templates
/// instead of single value? If I wanted to have 'Tesco - accountant' as the hub title, I could not."
final class SiteHeaderTests: XCTestCase {
    private func json(_ text: String) throws -> CmsJSON { try SiteJSON.decode(Data(text.utf8)) }

    /// A site of one page, and the page's header.
    private func site(_ masthead: String, title: String = "Job settings") throws -> SiteDocument {
        SiteDocument(json: try json(#"{"pages":[{"id":"p","slug":"job","title":"\#(title)","masthead":\#(masthead),"blocks":{"layout":"list","items":[]}}]}"#).objectValue ?? [:])
    }
    private let header = SiteBlockRef(pageId: "p", blockId: CmsMasthead.pageBlockId)
    private func props(_ site: SiteDocument) -> [String: CmsJSON] { site.block(header)?.object("props") ?? [:] }
    private func kept(_ site: SiteDocument) -> CmsJSON? { site.page("p")?["masthead"] }

    func testOneValueByItselfIsATextWithItsTag() throws {
        let own = #"{"style":"tall","title":"Job settings","record":{"querySlug":"roles","titleColumn":"job","subtitleColumn":"role","fallbackQuery":"jobs"}}"#
        var site = try site(own)
        XCTAssertEqual(CmsJSON.object(props(site)), try json(#"{"style":"tall","title":"{job}","standInTitle":"Job settings","subtitle":"{role}","record":{"querySlug":"roles","fallbackQuery":"jobs"}}"#))
        // Looked at and put back, or changed in another setting, it is kept to the letter.
        site.set(header, ["props", "title"], to: .string("{job}"))
        XCTAssertEqual(kept(site), try json(own))
        site.set(header, ["props", "style"], to: .string("short"))
        XCTAssertEqual(kept(site), try json(own.replacingOccurrences(of: "tall", with: "short")))
    }

    func testWordsAndSeveralValues() throws {
        let own = #"{"title":"Job settings","record":{"querySlug":"roles","titleColumn":"job"}}"#
        var site = try site(own)
        site.set(header, ["props", "title"], to: .string("{job} – {role}"))
        // An app from before reads the one value, and shows it.
        XCTAssertEqual(kept(site), try json(#"{"title":"Job settings","record":{"querySlug":"roles","titleTemplate":"{job} – {role}","titleColumn":"job"}}"#))
        XCTAssertEqual(props(site).string("title"), "{job} – {role}")
        XCTAssertEqual(props(site).string("standInTitle"), "Job settings")
        // A value written its own way is more than the value by itself.
        site.set(header, ["props", "subtitle"], to: .string("{pay|£#,##0.00}"))
        XCTAssertEqual(kept(site)?[["record", "subtitleTemplate"]], .string("{pay|£#,##0.00}"))
        XCTAssertEqual(kept(site)?[["record", "subtitleColumn"]], .string("pay"))
        site.set(header, ["props", "subtitle"], to: nil)
        site.set(header, ["props", "title"], to: .string("{job}"))
        XCTAssertEqual(kept(site), try json(own), "and nothing is left of it")
    }

    func testWhatIsTypedForOneFromAList() throws {
        var site = try site(#"{"title":"Job settings","record":{"querySlug":"roles","titleTemplate":"{job} – {role}","titleColumn":"job"}}"#)
        site.set(header, ["props", "standInTitle"], to: .string("Your job"))
        XCTAssertEqual(kept(site)?[["title"]], .string("Your job"), "it stands in, and an older app says it too")
        XCTAssertEqual(site.page("p")?.string("title"), "Job settings", "and the page is called what it was")
        // Emptied on the way to something else, the page keeps its name.
        site.set(header, ["props", "title"], to: .string(""))
        XCTAssertEqual(props(site), ["title": .string(""), "record": .object(["querySlug": .string("roles")])])
        XCTAssertEqual(site.page("p")?.string("title"), "Job settings")
        site.set(header, ["props", "title"], to: .string("{role}"))
        XCTAssertEqual(kept(site), try json(#"{"record":{"querySlug":"roles","titleColumn":"role"}}"#))
        XCTAssertEqual(props(site).string("standInTitle"), "Job settings", "the page's own stands in now")
        // A date is always there, and comes from no list.
        site.set(header, ["props", "title"], to: .string("Jobs on {today|d MMM}"))
        XCTAssertEqual(kept(site), try json(#"{"title":"Jobs on {today|d MMM}","record":{"querySlug":"roles"}}"#))
        XCTAssertNil(props(site)["standInTitle"])
    }

    func testAListIsChosenAndThenItsValues() throws {
        var site = SiteDocument(json: try json(#"{"pages":[{"id":"p","slug":"job","title":"Job settings","blocks":{"layout":"list","items":[]}}]}"#).objectValue ?? [:])
        site.set(header, ["props", "record", "querySlug"], to: .string("roles"))
        XCTAssertEqual(kept(site), try json(#"{"record":{"querySlug":"roles"}}"#), "the first step is kept")
        XCTAssertEqual(props(site).string("title"), "Job settings")
        site.set(header, ["props", "title"], to: .string("Job settings {job}"))
        XCTAssertEqual(kept(site), try json(#"{"record":{"querySlug":"roles","titleTemplate":"Job settings {job}","titleColumn":"job"}}"#))
        XCTAssertEqual(site.page("p")?.string("title"), "Job settings", "its own title stands in for it")
        // With the list gone there is nothing to fill it in with.
        site.set(header, ["props", "record"], to: nil)
        XCTAssertEqual(kept(site), .object([:]))
        XCTAssertEqual(props(site).string("title"), "Job settings")
    }

    /// The same of one that is a block of a page. Moved or copied, it is still as the site keeps it.
    func testAHeaderThatIsABlock() throws {
        let own = #"{"id":"b","type":"masthead","props":{"title":"Jobs","record":{"querySlug":"roles","titleColumn":"job"}}}"#
        var site = SiteDocument(json: try json(#"{"pages":[{"id":"p","slug":"job","title":"Job","blocks":{"layout":"list","items":[\#(own),{"id":"c","type":"text","props":{}}]}}]}"#).objectValue ?? [:])
        let block = SiteBlockRef(pageId: "p", blockId: "b")
        XCTAssertEqual(site.block(block)?["props"], try json(#"{"title":"{job}","standInTitle":"Jobs","record":{"querySlug":"roles"}}"#))
        XCTAssertTrue(site.move(block, to: SitePlace(pageId: "p"), at: 2))
        XCTAssertEqual(site.kept(block), try json(own).objectValue)
        let copy = try XCTUnwrap(site.copy(block))
        XCTAssertEqual(site.kept(copy)?["props"], try json(own).objectValue?["props"])
        site.set(block, ["props", "title"], to: .string("{job}, {role}"))
        XCTAssertEqual(site.kept(block)?["props"], try json(#"{"title":"Jobs","record":{"querySlug":"roles","titleTemplate":"{job}, {role}","titleColumn":"job"}}"#))
        XCTAssertEqual(site.page("p")?.string("title"), "Job")
    }

    /// Whatever is typed can be drawn: the editor's idea of a header and the renderer's are held together here.
    func testWhatIsKeptIsWhatIsDrawn() throws {
        var site = try site(#"{"title":"Job settings"}"#)
        site.set(header, ["props", "record", "querySlug"], to: .string("roles"))
        for (title, says) in [("{job} – {role}", "Tesco – Accountant"), ("{job}", "Tesco"), ("{role} at {job}", "Accountant at Tesco"), ("{job} – {none}", "Tesco"), ("My job", "My job")] {
            site.set(header, ["props", "title"], to: .string(title))
            let drawn = try XCTUnwrap(CmsMasthead.pageProps(kept(site), title: "Job settings")), row: [String: CmsJSON] = ["job": .string("Tesco"), "role": .string("Accountant")]
            XCTAssertEqual(drawn.object("record").flatMap { CmsMasthead.says("title", in: $0, row: row) } ?? drawn.string("title"), says, title)
        }
    }

    /// All that a header says is filled in from its one list, the parts beside and under its title too.
    func testWhereItsValuesComeFrom() throws {
        let block = try json(#"{"type":"masthead","props":{"title":"{job}","record":{"querySlug":"roles"},"body":{"kind":"stack","children":[{"kind":"text","text":"{pay}"}]}}}"#).objectValue ?? [:]
        XCTAssertEqual(SiteTextSource(of: ["props", "title"], in: block), SiteTextSource(list: "roles"))
        XCTAssertEqual(SiteTextSource(of: ["props", "body", "children", 0, "text"], in: block), SiteTextSource(list: "roles", isInLayout: true))
        XCTAssertNil(SiteTextSource(of: ["props", "title"], in: ["type": .string("masthead"), "props": .object(["title": .string("Hi")])]).list)
    }
}
