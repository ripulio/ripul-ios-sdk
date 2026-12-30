import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulRepoNavigator
@testable import RipulSites

/// What Publish says a draft changes, and what it clashes with (Sites/Model/SiteReport.swift).
final class SiteReportTests: XCTestCase {
    private var before: SiteDocument!
    private var catalogue: SiteBlockCatalogue!

    override func setUpWithError() throws {
        before = try SiteDocument(data: Data("""
        {"id":"live","name":"Demo","landingPageId":"p","pages":[
          {"id":"p","slug":"home","title":"Home","blocks":{"layout":"list","items":[
            {"id":"a","slug":"a","type":"text","props":{"content":"Hello"}},
            {"id":"b","slug":"b","type":"section","props":{"heading":"Hours"},"children":{"layout":"list","items":[
              {"id":"c","slug":"c","type":"text","props":{"content":"Nine to five"}}]}},
            {"id":"d","slug":"d","type":"text","props":{"content":"Bye"}}]}},
          {"id":"q","slug":"more","title":"More","blocks":{"layout":"list","items":[]}}]}
        """.utf8))
        catalogue = SiteBlockCatalogue(json: try SiteJSON.decode(Data("""
        {"blocks":[
          {"type":"text","label":"Text","fields":[{"key":"content","label":"Content","kind":"text"},{"key":"color","label":"Colour","kind":"color"}]},
          {"type":"section","label":"Section","container":true,"fields":[{"key":"heading","label":"Heading","kind":"text"}]}]}
        """.utf8)))
    }

    private func ref(_ block: String) -> SiteBlockRef { SiteBlockRef(pageId: "p", blockId: block) }
    private func block(_ json: String) throws -> [String: CmsJSON] { try XCTUnwrap(try SiteJSON.decode(Data(json.utf8)).objectValue) }
    private func differences(_ change: (inout SiteDocument) throws -> Void) rethrows -> [String] {
        var now = before!
        try change(&now)
        return now.differences(on: "p", since: before, catalogue: catalogue)
    }

    func testAPageThatIsTheSameHasNothingToSay() { XCTAssertEqual(differences { _ in }, []) }

    func testWhatChangedOnAPage() throws {
        XCTAssertEqual(differences { $0.set(self.ref("a"), ["props", "content"], to: .string("Hi there")) }, ["“Hello” is now “Hi there”"])
        XCTAssertEqual(differences { $0.set(self.ref("a"), ["props", "color"], to: .string("red")) }, ["“Hello”: Colour"])
        XCTAssertEqual(differences { $0.set(self.ref("c"), ["props", "color"], to: .string("red")) }, ["“Nine to five”: Colour"], "not the section it is in")
        XCTAssertEqual(differences { $0.set(self.ref("a"), ["props", "content"], to: .string("Hi")); $0.set(self.ref("a"), ["props", "color"], to: .string("red")) }, ["“Hi”: Content, Colour"])
        XCTAssertEqual(differences { $0.set(self.ref("a"), ["hidden"], to: .bool(true)) }, ["Hid “Hello”"])
        XCTAssertEqual(differences { $0.setPage("p", ["title"], to: .string("Start")); $0.setPage("p", ["requiresAuth"], to: .bool(false)) }, ["Was called “Home”", "Page settings: Requires auth"])
    }

    /// Peter, 30 December 2026: "This is dangerous as it allows decoupling from the theme without realising it".
    func testAColourThatLeftTheThemeIsSaidToHave() throws {
        before.set(ref("a"), ["props", "color"], to: .string("color.jobName"))
        XCTAssertEqual(differences { $0.set(self.ref("a"), ["props", "color"], to: .string("#6F2D80")) }, ["“Hello”: Colour", "“Hello” no longer follows “Job name” in the theme"])
        XCTAssertEqual(differences { $0.set(self.ref("a"), ["props", "color"], to: .string("color.rowTitle")) }, ["“Hello”: Colour"], "another name is the theme's too")
        before.setPage("p", ["masthead"], to: .object(["title": .string("Jobs"), "color": .string("color.onBrand")]))
        XCTAssertEqual(differences { $0.setPage("p", ["masthead"], to: .object(["title": .string("Jobs"), "color": .string("#FFFFFF")])) }, ["Page settings: Masthead", "“Jobs” no longer follows “On brand” in the theme"])
    }

    func testBlocksThatCameAndWent() throws {
        let section = try block(#"{"id":"n","slug":"n","type":"section","props":{"heading":"Prices"},"children":{"layout":"list","items":[{"id":"o","slug":"o","type":"text","props":{"content":"Free"}}]}}"#)
        XCTAssertEqual(differences { $0.insert(section, in: SitePlace(pageId: "p"), at: 1) }, ["Added “Prices”"], "what is in it came with it")
        XCTAssertEqual(differences { _ = $0.remove(self.ref("b")) }, ["Deleted “Hours”"])
        XCTAssertEqual(differences { _ = $0.remove(self.ref("c")) }, ["Deleted “Nine to five”"])
    }

    func testOnlyTheBlockThatMovedIsSaidToHave() throws {
        XCTAssertEqual(differences { $0.move(self.ref("d"), to: SitePlace(pageId: "p"), at: 0) }, ["Moved “Bye”"])
        XCTAssertEqual(differences { $0.move(self.ref("a"), to: SitePlace(pageId: "p"), at: 3) }, ["Moved “Hello”"])
        XCTAssertEqual(differences { $0.move(self.ref("a"), to: SitePlace(pageId: "p", blockId: "b"), at: 0) }, ["Moved “Hello”"])
        XCTAssertEqual(differences { _ = $0.remove(self.ref("a")) }, ["Deleted “Hello”"], "the rest moved up, and nobody moved them")
    }

    private func review(_ json: String) throws -> SiteReview {
        let object = try block(json)
        return SiteReview(changes: (object["changes"]?.arrayValue ?? []).compactMap(SiteChange.init), conflicts: (object["conflicts"]?.arrayValue ?? []).compactMap(SiteConflict.init), problems: [])
    }

    func testPagesAreNamedAsTheListNamesThem() throws {
        var now = before!
        now.setPage("p", ["title"], to: .string("Start"))
        now.removePage("q")
        now.set(["name"], to: .string("Shop"))
        let changes = try review("""
        {"changes":[{"path":"pages.p","label":"Page \\"home\\"","kind":"modified"},{"path":"pages.q","label":"Page \\"more\\"","kind":"removed"},
          {"path":"name","label":"name","kind":"modified"},{"path":"theme.palette","label":"theme.palette","kind":"modified"},{"path":"theme.listStyles","label":"theme.listStyles","kind":"added"},
          {"path":"queries.shifts","label":"Query \\"shifts\\"","kind":"modified"}]}
        """)
        let report = SiteReport(changes, now: now, before: before, catalogue: catalogue)
        XCTAssertEqual(report.changes.map(\.title), ["Start", "More", "The site's name", "Query \"shifts\"", "Theme"])
        XCTAssertEqual(report.changes.map(\.details), [["Was called “Home”"], [], [], [], ["Palette", "List styles"]])
        XCTAssertEqual(SiteReport(changes, now: now, before: nil, catalogue: catalogue).changes.map(\.title).prefix(2), ["Start", "Page \"more\""], "without the old copy, the server's name")
    }

    func testAClashIsSaidWithBothSides() throws {
        let clashes = SiteReport(try review("""
        {"conflicts":[
          {"path":"pages.p.blocks.items.a.props.content","label":"x","branch":"Mine","target":"Theirs","base":"Hello"},
          {"path":"pages.p.blocks.items.b.children.items.c","label":"x","target":{"id":"c"},"base":{"id":"c"}},
          {"path":"pages.p.title","label":"x","branch":"","target":"Front"},
          {"path":"pages.p.blocks.items.a.hidden","label":"x","branch":true,"target":false},
          {"path":"theme.palette.primary","label":"theme.palette › primary","branch":"#111","target":"#222"}]}
        """), now: before, before: before, catalogue: catalogue).clashes
        XCTAssertEqual(clashes.map(\.title), ["Hello: Content", "Nine to five", "Title", "Hello: Hidden", "Theme: Main"])
        XCTAssertEqual(clashes.map(\.place), ["Home", "Home", "Home", "Home", nil])
        XCTAssertEqual(clashes.map(\.mine), ["“Mine”", "Deleted", "Empty", "On", "“#111”"])
        XCTAssertEqual(clashes.map(\.live), ["“Theirs”", "Changed", "“Front”", "Off", "“#222”"])
        XCTAssertEqual(clashes[0].id, "pages.p.blocks.items.a.props.content", "the choice goes back by the server's own path")
    }

    func testAThemeIsSaidColourByColour() throws {
        before.set(["theme"], to: try SiteJSON.decode(Data("""
        {"primitives":{"lilac":"#A17AB1","teal":"#12CEA8"},"palette":{"primary":"lilac"},"semantic":{"recordLive":{"about":"The shift running now","light":"teal"}}}
        """.utf8)))
        var now = before!
        now.set(["theme", "primitives", "teal"], to: .string("#0FA88A"))
        now.set(["theme", "palette", "primary"], to: .string("teal"))
        let changes = try review("""
        {"changes":[{"path":"theme.primitives","label":"theme.primitives","kind":"modified"},{"path":"theme.palette","label":"theme.palette","kind":"modified"}],
         "conflicts":[{"path":"theme.primitives.teal","label":"x","branch":"#0FA88A","target":"#00AA88"},{"path":"theme.darkPalette.mutedText","label":"x","branch":"a","target":"b"},
          {"path":"theme.semantic.recordLive.light","label":"x","branch":"a","target":"b"},{"path":"theme.semantic.recordLive.dark","label":"x","branch":"a","target":"b"},
          {"path":"theme.components.tabBar.selected","label":"x","branch":"a","target":"b"},{"path":"theme.components.form.save.dark","label":"x","branch":"a","target":"b"},
          {"path":"theme.listStyles.cards.gap","label":"x","branch":1,"target":2}]}
        """)
        let report = SiteReport(changes, now: now, before: before, catalogue: catalogue)
        XCTAssertEqual(report.changes.map(\.title), ["Theme"])
        XCTAssertEqual(report.changes[0].details, ["Teal goes from #12CEA8 to #0FA88A", "Main uses teal instead of lilac"])
        XCTAssertEqual(SiteReport(changes, now: now, before: nil, catalogue: catalogue).changes[0].details, ["Primitives", "Palette"], "without the old copy, which parts of it")
        XCTAssertEqual(report.clashes.map(\.title), ["Theme: teal", "Theme: Quiet text, in the dark", "Theme: Record live", "Theme: Record live, in the dark",
                                                     "Theme: Selected tab", "Theme: Save button, in the dark", "Theme: List styles: Cards: Gap"])
    }

    func testVersionsAreNamedForAPerson() throws {
        func title(_ kind: String, _ label: String?) throws -> String {
            var json: [String: CmsJSON] = ["versionId": .string("v"), "seq": .number(4), "kind": .string(kind)]
            json["label"] = label.map(CmsJSON.string)
            return try XCTUnwrap(SiteVersion(json: .object(json))).title
        }
        XCTAssertEqual(try title("branch_base", "Branch base: edits-22-dec"), "When “edits-22-dec” was started")
        XCTAssertEqual(try title("pre_merge", "Auto-saved before merging branch \"edits-22-dec\""), "Before “edits-22-dec” was published")
        XCTAssertEqual(try title("pre_restore", "Auto-saved before restoring v12"), "Before going back to version 12")
        XCTAssertEqual(try title("manual", "Before the Sites section"), "Before the Sites section")
        XCTAssertEqual(try title("manual", nil), "Version 4")
    }
}
