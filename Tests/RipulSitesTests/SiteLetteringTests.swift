import XCTest
import RipulCmsCore
@testable import RipulSites

/// How large and heavy words are, said once by their name in the theme: changing it, listing and undoing that, and what Publish
/// says of a text that was given its own.
final class SiteLetteringTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! SiteJSON.decode(Data(text.utf8)) }
    private var site: SiteDocument {
        SiteDocument(json: ["theme": json(##"""
        {"primitives":{"ink":"#373635","grey":"#878686","teal":"#12CEA8"},"palette":{"text":"ink","mutedText":"grey","primary":"teal"},
         "semantic":{"rowTitle":{"light":"text","about":"The name at the top of a row","size":17,"weight":"semibold"},"jobName":"rowTitle","clientName":{"light":"rowTitle","size":20},"plain":"text"},
         "components":{"form.label":{"light":"mutedText","size":15}}}
        """##)])
    }
    private func map(_ site: SiteDocument) -> SiteThemeMap { SiteThemeMap(theme: site.themeJSON) }
    private func at(_ site: SiteDocument, _ tier: String, _ name: String) -> CmsJSON? { site[["theme", .key(tier), .key(name)]] }

    func testANameHasItFromTheOneItFollows() {
        let map = map(site)
        XCTAssertEqual(map.lettering(of: "jobName"), .init(size: .init(value: 17, from: "rowTitle"), weight: .init(value: "semibold", from: "rowTitle")))
        XCTAssertEqual(map.lettering(of: "clientName"), .init(size: .init(value: 20, from: "clientName"), weight: .init(value: "semibold", from: "rowTitle")))
        XCTAssertEqual(map.lettering(of: "components.form.label")?.whole, CmsLettering(size: 15))
        for none in ["plain", "text", "primary", "components.form.value", "nobody"] { XCTAssertNil(map.lettering(of: none), none) }
    }

    func testANameIsGivenItsOwnAndFollowsAgain() {
        var site = site
        XCTAssertTrue(site.letter("jobName", CmsLettering(size: 18)))
        XCTAssertEqual(at(site, "semantic", "jobName"), json(##"{"light":"rowTitle","size":18}"##))
        XCTAssertEqual(map(site).lettering(of: "jobName")?.whole, CmsLettering(size: 18, weight: "semibold"), "its own size, and the weight it had")
        XCTAssertFalse(site.letter("jobName", CmsLettering(size: 18)), "nothing changes")
        XCTAssertTrue(site.letter("jobName", CmsLettering()))
        XCTAssertEqual(at(site, "semantic", "jobName"), .string("rowTitle"), "a bare link, as it was")
        // What it says of itself stays, whatever it is given.
        XCTAssertTrue(site.letter("rowTitle", CmsLettering(size: 19, weight: "bold")))
        XCTAssertEqual(at(site, "semantic", "rowTitle"), json(##"{"light":"text","about":"The name at the top of a row","size":19,"weight":"bold"}"##))
        XCTAssertEqual(map(site).lettering(of: "jobName")?.whole, CmsLettering(size: 19, weight: "bold"))
        // The 13 every site has, and the colours, have none.
        XCTAssertFalse(site.letter("text", CmsLettering(size: 18))); XCTAssertFalse(site.letter("teal", CmsLettering(size: 18)))
    }

    /// Made larger, a name is so on a narrow phone too: there it keeps its share of the size. With no size of its own it has none there.
    func testANameMadeLargerIsLargerOnANarrowPhoneToo() {
        var site = site
        site.set(["theme", "semantic", "rowTitle"], to: json(##"{"light":"text","size":16,"sizeBelow":{"420":15,"380":14}}"##))
        XCTAssertTrue(site.letter("rowTitle", CmsLettering(size: 20)))
        XCTAssertEqual(at(site, "semantic", "rowTitle"), json(##"{"light":"text","size":20,"sizeBelow":{"420":19,"380":18}}"##))
        XCTAssertTrue(site.letter("rowTitle", CmsLettering(size: 20, weight: "bold")))
        XCTAssertEqual(at(site, "semantic", "rowTitle"), json(##"{"light":"text","size":20,"weight":"bold","sizeBelow":{"420":19,"380":18}}"##), "its weight is no matter of its size")
        XCTAssertTrue(site.letter("rowTitle", CmsLettering()))
        XCTAssertEqual(at(site, "semantic", "rowTitle"), .string("text"))
    }

    /// A form's part that the site gave no colour can have a size: it isn't given the usual colour with it.
    func testAPartIsLetteredWithoutAColour() {
        var site = site
        XCTAssertTrue(site.letter("components.form.value", CmsLettering(size: 17, weight: "medium")))
        XCTAssertEqual(at(site, "components", "form.value"), json(##"{"size":17,"weight":"medium"}"##))
        XCTAssertEqual(map(site).item("components.form.value")?.isSet, false)
        XCTAssertTrue(site.relink("components.form.value", to: "teal"))
        XCTAssertEqual(at(site, "components", "form.value"), json(##"{"light":"teal","size":17,"weight":"medium"}"##))
        XCTAssertTrue(site.leaveToCMS("components.form.value"), "its colour")
        XCTAssertEqual(at(site, "components", "form.value"), json(##"{"size":17,"weight":"medium"}"##))
        XCTAssertTrue(site.letter("components.form.value", CmsLettering()))
        XCTAssertNil(at(site, "components", "form.value"))
    }

    /// Going back to a colour is no way to lose a size.
    func testColoursAreTakenWithoutTheLettering() {
        var site = site
        let before = site.themeJSON
        site.letter("jobName", CmsLettering(size: 18)); site.letter("components.form.label", CmsLettering()); site.relink("jobName", to: "teal")
        site.recolour(from: before)
        XCTAssertEqual(at(site, "semantic", "jobName"), json(##"{"light":"rowTitle","size":18}"##))
        XCTAssertEqual(at(site, "components", "form.label"), .string("mutedText"))
    }

    func testChangesAreSaidSeenAloneAndUndoneAlone() {
        var draft = site
        draft.letter("rowTitle", CmsLettering(size: 18, weight: "semibold")); draft.letter("plain", CmsLettering(weight: "bold")); draft.letter("components.form.label", CmsLettering(size: 13))
        draft.relink("rowTitle", to: "teal")
        let live = site.themeJSON, made = draft.themeJSON, changes = SiteThemeChange.between(live, made)
        XCTAssertEqual(Set(changes.map(\.sentence)), ["Field names is 13 instead of 15", "Plain is bold instead of as each text has it", "Row title is 18, semibold instead of 17, semibold", "Row title uses teal instead of Text"])
        XCTAssertEqual(Set(changes.first { $0.id == "lettering.rowTitle" }?.changes ?? []), ["rowTitle", "jobName", "clientName"])
        for change in changes {
            XCTAssertEqual(SiteThemeChange.between(live, change.alone(live: live, draft: made)).map(\.id), [change.id], change.id)
            XCTAssertEqual(Set(SiteThemeChange.between(live, change.undone(live: live, draft: made)).map(\.id)), Set(changes.map(\.id)).subtracting([change.id]), change.id)
        }
        XCTAssertEqual(changes.reduce(made) { $1.undone(live: live, draft: $0) }, live)
    }

    /// The page is drawn for an instant in a colour for each name, to see where each is. Words of another size stand somewhere
    /// else: with the sizes left out, the outlines were where the words had been.
    func testThePictureOfWhatIsWhereHasTheSameLettering() throws {
        var site = site
        site.letter("rowTitle", CmsLettering(size: 24, weight: "bold")); site.letter("components.form.value", CmsLettering(size: 19))
        let flat = SiteColourKey(theme: site.themeJSON), now = map(site), drawn = SiteThemeMap(theme: flat.theme)
        for item in now.allItems where item.kind == .own || item.kind == .part { XCTAssertEqual(drawn.lettering(of: item.id)?.whole, now.lettering(of: item.id)?.whole, item.id) }
        XCTAssertEqual(drawn.lettering(of: "jobName")?.whole, CmsLettering(size: 24, weight: "bold"), "by the name it follows")
        XCTAssertNotEqual(drawn.css(of: "jobName"), drawn.css(of: "rowTitle"), "and each still has a colour of its own")
        XCTAssertNotEqual(flat.theme, SiteColourKey(theme: self.site.themeJSON).theme, "another size is another picture")
    }

    func testATextWithItsOwnIsSaidOnPublishing() {
        let row = ##"{"children":[{"kind":"text","text":"{name}","color":"color.jobName","style":"headline"}]}"##
        let own = row.replacingOccurrences(of: "\"style\"", with: "\"lettering\":\"own\",\"style\"")
        XCTAssertEqual(SiteThemeCut.all(from: json(row), to: json(own)).map(\.line), ["“Name” has a size and weight of its own, not those of “Job name” in the theme"])
        XCTAssertEqual(SiteThemeCut.all(from: json(own), to: json(row)), [], "one that follows it again")
        XCTAssertEqual(SiteThemeCut.all(from: json(own), to: json(own.replacingOccurrences(of: "headline", with: "title3"))), [], "it had its own")
    }

    func testANewNameFollowsTheOneTheTextHad() {
        XCTAssertEqual(["Settings subtitle", " café  NOTE ", "Heading 2", "PAYE"].map(SiteDocument.ownName(from:)), ["settingsSubtitle", "cafeNote", "heading2", "paye"])
        XCTAssertEqual(SiteThemeWords.title("settingsSubtitle"), "Settings subtitle")
        for none in ["", "2 pays", "!!", "Gradient", "Text", "工资"] { XCTAssertNil(SiteDocument.ownName(from: none).flatMap { site.canName($0) ? $0 : nil }, none) }
        var site = site
        XCTAssertFalse(site.addOwn("jobName", following: "text"), "taken")
        XCTAssertFalse(site.addOwn("other", following: "nobody"))
        XCTAssertTrue(site.addOwn("settingsTitle", following: "rowTitle"))
        XCTAssertEqual(at(site, "semantic", "settingsTitle"), .string("rowTitle"))
        XCTAssertEqual(map(site).lettering(of: "settingsTitle")?.whole, CmsLettering(size: 17, weight: "semibold"))
        XCTAssertEqual(map(site).css(of: "settingsTitle"), map(site).css(of: "rowTitle"))
    }

    /// Taking a new name back out of the theme leaves nothing on a page that goes by it.
    func testATextGoesBackToWhatItsNameFollowed() {
        var site = site
        _ = site.addOwn("settingsTitle", following: "rowTitle"); _ = site.addOwn("words", following: "text")
        site.set(["pages"], to: json(##"[{"a":"color.settingsTitle","b":"color.words","c":"color.settingsTitle.soft","d":"color.settingsTitles","e":"settingsTitle"}]"##))
        site.replaceOwn("words", with: "text")
        XCTAssertEqual(site[["pages", 0, "b"]], .string("color.words"), "it is still there")
        site.set(["theme", "semantic", "settingsTitle"], to: nil); site.set(["theme", "semantic", "words"], to: nil)
        site.replaceOwn("settingsTitle", with: "rowTitle"); site.replaceOwn("words", with: "text")
        XCTAssertEqual(site[["pages"]], json(##"[{"a":"color.rowTitle","b":"color.text.primary","c":"color.rowTitle.soft","d":"color.settingsTitles","e":"settingsTitle"}]"##))
    }
}
