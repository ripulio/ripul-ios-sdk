import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// A site's own words (`portalConfig.words`): twin of `cmsSiteWords.test.ts`.
final class CmsSiteWordsTests: XCTestCase {
    private func config(_ json: String) throws -> CmsPortalConfig {
        try JSONDecoder().decode(CmsPortalConfig.self, from: Data(json.utf8))
    }

    func testPlainWordsUntilTheSiteHasItsOwn() {
        let words = CmsSiteWords()
        XCTAssertEqual([words.brand, words.brandFirst, words.assistant, words.assistantFirst, words.clockIn, words.clockOut, words.ask],
                       ["the app", "The app", "the assistant", "The assistant", "clock in", "clock out", "Ask"])
    }

    func testTheSitesOwnWordsKeepTheirCasing() throws {
        let words = try XCTUnwrap(config(#"{"words":{"brandName":"acme","assistantName":" ask acme ","clockInVerb":"badge in","clockOutVerb":" "}}"#).words)
        XCTAssertEqual([words.brandFirst, words.assistantFirst, words.clockIn, words.clockOut, words.ask],
                       ["acme", "ask acme", "badge in", "clock out", "Ask acme"])
    }

    /// A definition is data: a word that isn't text is no word, and the designs beside it still count.
    func testAWrongWordCostsNothingElse() throws {
        let portal = try config(#"{"designs":[{"id":"a","label":"A"}],"words":{"brandName":7,"clockInVerb":"badge in"}}"#)
        XCTAssertEqual(portal.designs?.count, 1)
        XCTAssertEqual(portal.words, CmsSiteWords(clockInVerb: "badge in"))
        XCTAssertNil(try config(#"{"words":"acme"}"#).words)
        XCTAssertNil(try config("{}").words)
    }

    func testTheSitesOwnEntriesAreSignedWithItsName() {
        let acme = CmsSiteWords(brandName: "Acme")
        XCTAssertTrue(CmsActivityThreadsBlockView.isFromSite("acme (location check)", acme))
        XCTAssertFalse(CmsActivityThreadsBlockView.isFromSite("acme (location check)", CmsSiteWords()))
        XCTAssertFalse(CmsActivityThreadsBlockView.isFromSite("Dashboard", acme))
        for by in ["", "Seen on the grid", "Location check"] { XCTAssertTrue(CmsActivityThreadsBlockView.isFromSite(by, CmsSiteWords()), by) }
        XCTAssertEqual(CmsActivityThreadsBlockView.senderName("", viewer: "", words: acme), "Acme")
        XCTAssertEqual(CmsActivityThreadsBlockView.senderName("", viewer: "", words: CmsSiteWords()), "The app")
    }
}
