import XCTest
import RipulCmsCore
@testable import RipulSites

/// What a colour on a block goes by, and what Publish says of one that no longer goes by the theme.
final class SiteColourLinkTests: XCTestCase {
    private func json(_ text: String) -> CmsJSON { try! JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }

    func testAColourIsTheThemesOrItsOwn() {
        XCTAssertEqual(SiteColourLink("color.jobName"), .theme("jobName"))
        XCTAssertEqual(SiteColourLink("color.jobName").title, "Job name")
        XCTAssertEqual(SiteColourLink("color.text.secondary").title, "Quiet text")
        XCTAssertEqual(SiteColourLink("primary").title, "Main", "a piece of a design names a role alone")
        XCTAssertEqual(SiteColourLink("color.badge.soft").title, "Badge, faint")
        for fixed in ["#6F2D80", "#fff", "rgba(1,2,3,0.5)", " #6F2D80 "] { XCTAssertEqual(SiteColourLink(fixed), .fixed, fixed) }
        for other in ["{status_colour}", "color.{status}", "onFill", "color.gradient", "#{hex}"] { XCTAssertEqual(SiteColourLink(other), .other, other) }
        for none in [nil, "", " "] as [String?] { XCTAssertEqual(SiteColourLink(none), .unset) }
    }

    private let card = """
    {"items":[{"card":{"layout":{"kind":"stack","children":[
      {"kind":"text","id":"title","text":"{name}","color":"color.jobName"},{"kind":"text","id":"body","text":"{role_label}","color":"mutedText"},{"kind":"badge","text":"New","color":"color.badge"}]},
      "variants":[{"layout":{"kind":"text","text":"{name}","color":"color.jobName"}}]}}]}
    """

    func testWhatLeavesTheThemeIsSaidOnce() {
        let cut = card.replacingOccurrences(of: "color.jobName", with: "#6F2D80")
        XCTAssertEqual(SiteThemeCut.all(from: json(card), to: json(cut)).map(\.line), ["“Name” no longer follows “Job name” in the theme"])
        let role = card.replacingOccurrences(of: "\"mutedText\"", with: "\"rgb(1,2,3)\"")
        XCTAssertEqual(SiteThemeCut.all(from: json(card), to: json(role)).map(\.name), ["Quiet text"])
    }

    func testAnotherNameOrNoneIsNoCut() {
        for next in ["color.rowTitle", "primary", "{colour}"] { XCTAssertEqual(SiteThemeCut.all(from: json(card), to: json(card.replacingOccurrences(of: "color.jobName", with: next))), [], next) }
        XCTAssertEqual(SiteThemeCut.all(from: json(card), to: json(card)), [])
        XCTAssertEqual(SiteThemeCut.all(from: json(card.replacingOccurrences(of: "color.jobName", with: "#111111")), to: json(card)), [], "one that follows it again")
        XCTAssertEqual(SiteThemeCut.all(from: json(##"{"text":"text"}"##), to: json(##"{"text":"#1 job"}"##)), [], "words are no colour")
    }

    func testAPieceThatMovedIsTheSamePiece() {
        let before = json(##"[{"kind":"text","id":"a","text":"One","color":"color.a"},{"kind":"text","id":"b","text":"Two","color":"color.b"}]"##)
        let after = json(##"[{"kind":"spacer"},{"kind":"text","id":"b","text":"Two","color":"#123456"},{"kind":"text","id":"a","text":"One","color":"color.a"}]"##)
        XCTAssertEqual(SiteThemeCut.all(from: before, to: after).map(\.line), ["“Two” no longer follows “B” in the theme"])
        XCTAssertEqual(SiteThemeCut.all(from: json(##"{"backgroundColor":"color.primaryButton"}"##), to: json(##"{"backgroundColor":"#000000"}"##)).map(\.line), ["A colour no longer follows “Primary button” in the theme"])
    }

    /// A text goes by the site's own name for it, and by its size where there is none.
    func testATextGoesByItsNameInTheTheme() {
        func name(_ colour: String) -> String? { SitePiece.themeName(of: json("{\"kind\":\"text\",\"color\":\"\(colour)\"}").objectValue!) }
        XCTAssertEqual(name("color.jobName"), "Job name")
        XCTAssertEqual([name("text"), name("color.text.primary"), name("#111111"), name("{colour}")], [nil, nil, nil, nil])
    }
}
