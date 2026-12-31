import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
import RipulThemeKit

/// Words no part of a theme speaks for, and the places a site puts an icon of its own.
@MainActor
final class CmsSiteInkAndIconsTests: XCTestCase {
    private func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }
    private func props(_ text: String) throws -> [String: CmsJSON] { try XCTUnwrap(json(text).objectValue) }
    private func theme(_ text: String) throws -> CmsPortalTheme { CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(text.utf8))) }

    func testInkIsTheSitesOwnWhereItNamesOneAndTheAppsWhereItDoesNot() throws {
        XCTAssertEqual(try theme(##"{ "palette": { "text": "#373635" } }"##).ink, CmsRGBA(css: "#373635")?.color)
        XCTAssertEqual(try theme(##"{ "palette": { "primary": "#6F2D80" } }"##).ink, Color.ripul(.text))
        XCTAssertEqual(CmsPortalTheme(config: nil).ink, Color.ripul(.text))
    }

    func testALineHeightIsALengthOrTimesTheSizeAndSpacingIsPoints() throws {
        XCTAssertEqual(CmsTypography.lineHeight(try props(#"{ "lineHeight": "37px" }"#), size: 12), 37)
        XCTAssertEqual(CmsTypography.lineHeight(try props(#"{ "lineHeight": 1.5 }"#), size: 12), 18)
        XCTAssertEqual(CmsTypography.lineHeight(try props(#"{ "lineHeight": "1.5" }"#), size: 12), 18)
        XCTAssertNil(CmsTypography.lineHeight(try props(#"{ "size": "12px" }"#), size: 12))
        XCTAssertEqual(CmsTypography.tracking(try props(#"{ "letterSpacing": "normal" }"#)), 0)
        XCTAssertEqual(CmsTypography.tracking(try props(#"{ "letterSpacing": "0.5px" }"#)), 0.5)
        XCTAssertNil(CmsTypography.tracking(nil))
    }

    func testATabHasAnIconForWhileItIsOpen() throws {
        XCTAssertEqual(CmsNavItem.decode(try json(#"{ "label": "Home", "icon": "home", "activeIcon": "house.fill" }"#))?.activeIcon, "house.fill")
        XCTAssertNil(CmsNavItem.decode(try json(#"{ "label": "Home", "icon": "home", "activeIcon": "" }"#))?.activeIcon)
    }

    func testAFloatingButtonShowsItsSymbolOrAPictureOfTheSites() throws {
        let plain = CmsFloatingMark(try props("{}"))
        XCTAssertTrue(plain.isPlus)
        XCTAssertNil(plain.image)
        let own = CmsFloatingMark(try props(#"{ "icon": "add", "media": { "image": "https://example.com/plus.png", "template": true } }"#))
        XCTAssertTrue(own.isPlus)
        XCTAssertEqual(own.image, "https://example.com/plus.png")
        XCTAssertTrue(own.isGlyph)
        XCTAssertNil(CmsFloatingMark(try props(#"{ "media": { "image": "" } }"#)).image)
    }

    func testTheKeyTakesAPictureOnlyByItsAddress() throws {
        let groups = #""groups": [{ "id": "a", "title": "A", "items": [{ "id": "b", "title": "B" }] }]"#
        XCTAssertEqual(CmsCalendarReportKey(try json(#"{ "title": "Key", "icon": "https://example.com/i.png", \#(groups) }"#), fill: nil)?.picture, "https://example.com/i.png")
        XCTAssertNil(CmsCalendarReportKey(try json(#"{ "title": "Key", "icon": "info", \#(groups) }"#), fill: nil)?.picture)
        XCTAssertNil(CmsCalendarReportKey(try json(#"{ "title": "Key", \#(groups) }"#), fill: nil)?.picture)
    }

    /// A block that draws a card or its words by itself (a kept report, a document) follows the site's cards, and only where the site has some.
    func testABlocksOwnCardFollowsTheSitesCards() throws {
        let runtime = CmsRuntime(cmsId: "cms_cards", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        func say(_ text: String) throws { runtime.themeConfig = try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(text.utf8)) }
        runtime.themeConfig = nil
        XCTAssertNil(runtime.siteCards)
        try say(#"{ "cardStyles": { "ours": { "base": "elevated" } } }"#)
        XCTAssertNil(runtime.siteCards, "it has styles, and names none for every card")
        try say(#"{ "defaultCardStyle": "theirs", "cardStyles": { "ours": { "base": "elevated" } } }"#)
        XCTAssertNil(runtime.siteCards, "a name of no style")
        try say(#"{ "defaultCardStyle": "ours", "cardStyles": { "ours": { "base": "elevated", "title": { "size": 17 }, "surface": { "padding": 14 } } } }"#)
        XCTAssertEqual(runtime.siteCards?.name, "ours")
        XCTAssertEqual(runtime.siteCards?.number("title", "size"), 17)
        XCTAssertEqual(runtime.siteCards?.number("surface", "padding"), 14)
    }
}
