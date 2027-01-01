import XCTest
import SwiftUI
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// A name in a site's theme says how large and heavy its words are, as well as their colour (docs/cms-theme-tokens.md).
///
/// Peter, 30 December 2026: "certain aspects of the site have drifted from being theme controlled". Each text of wac's had a size
/// and weight of its own.
final class CmsLetteringTests: XCTestCase {
    private func config(_ json: String) throws -> CmsPortalThemeConfig { try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(json.utf8)) }
    private func theme(_ more: String = "") throws -> CmsPortalThemeConfig {
        try config("""
        {"primitives":{"charcoal":"#333333"},"palette":{"text":"charcoal","mutedText":"#808080"},
         "semantic":{"rowTitle":{"light":"text","size":17,"weight":"semibold"},"jobName":"rowTitle","bigJob":{"light":"jobName","size":22},
           "label":{"light":"mutedText","size":15,"weight":"regular"},"plain":"text","round":"round","wild":{"light":"text","size":900,"weight":"heavy"}},
         "components":{"form.label":"label","form.heading":{"light":"rowTitle","weight":"bold"},"form.hint":"mutedText"}\(more)}
        """)
    }

    func testANameHasItFromTheOneItFollows() throws {
        let tokens = try theme().tokens
        XCTAssertEqual(tokens.lettering(of: "jobName"), .init(size: 17, weight: "semibold"))
        XCTAssertEqual(tokens.lettering(of: "bigJob"), .init(size: 22, weight: "semibold"), "its own size, and the weight of what it follows")
        for none in ["plain", "round", "wild", "text", "nobody"] { XCTAssertNil(tokens.lettering(of: none), none) }
        XCTAssertEqual(tokens.lettering(of: .formLabel), .init(size: 15, weight: "regular"))
        XCTAssertEqual(tokens.lettering(of: .formHeading), .init(size: 17, weight: "bold"))
        XCTAssertNil(tokens.lettering(of: .formHint)); XCTAssertNil(tokens.lettering(of: .formValue))
        XCTAssertEqual(tokens.meaning("bigJob", dark: false).end, .colour("#333333"), "and its colour is as it was")
    }

    func testATextIsLetteredByItsName() throws {
        let theme = CmsPortalTheme(config: try theme())
        func node(_ json: String) throws -> CmsPrimitive { try XCTUnwrap(CmsPrimitives.resolve(try JSONDecoder().decode(CmsJSON.self, from: Data(json.utf8)), row: [:]).root) }
        XCTAssertEqual(theme.lettering(of: try node(#"{"kind":"text","text":"Tesco","color":"color.jobName","style":"footnote"}"#)), .init(size: 17, weight: "semibold"))
        XCTAssertNil(theme.lettering(of: try node(#"{"kind":"text","text":"Tesco","color":"color.jobName","style":"footnote","lettering":"own"}"#)), "one that asks for its own")
        // An amount in the colour of its state, as large as the amounts are.
        let amount = try node(#"{"kind":"text","text":"£75.00","color":"color.label","lettering":"color.bigJob"}"#)
        XCTAssertEqual(theme.lettering(of: amount), .init(size: 22, weight: "semibold")); XCTAssertEqual(amount.color, .role(try XCTUnwrap(CmsPaletteRole(rawValue: "color.label"))))
        XCTAssertNil(theme.lettering(of: try node(#"{"kind":"text","text":"Tesco","color":"color.plain","lettering":"color.nobody"}"#)))
        XCTAssertEqual(theme.lettering(of: try node(#"{"kind":"text","text":"Tesco","color":"color.label","lettering":"big"}"#)), .init(size: 15, weight: "regular"), "no name of the theme, so its colour's")
        for none in ["color.plain", "text", "#333333", "color.rowTitle.soft", "onFill"] { XCTAssertNil(theme.lettering(of: try node("{\"kind\":\"text\",\"text\":\"Tesco\",\"color\":\"\(none)\"}")), none) }
    }

    /// "Add client" was 19 from a card style, and "Add Job" 17 on its own block: one name, two looks.
    func testAStyleInTheThemeTakesItToo() throws {
        let config = try theme(#","cardStyles":{"row":{"base":"elevated","title":{"color":"color.rowTitle","size":19,"weight":700},"body":{"color":"mutedText","size":14}}},"listStyles":{"rows":{"basedOn":"system","title":{"color":"color.jobName","size":12}}}"#)
        let card = CmsCardStyles.resolve(config: config, name: "row").json
        XCTAssertEqual(CmsCardStyles.get(card, ["title", "size"])?.doubleValue, 17); XCTAssertEqual(CmsCardStyles.get(card, ["title", "weight"])?.doubleValue, 600)
        XCTAssertEqual(CmsCardStyles.get(card, ["body", "size"])?.doubleValue, 14, "a role says nothing of size")
        XCTAssertEqual(config.listStyle(block: "rows").style.title?.size, 17)
    }

    func testASiteThatNamesNoSizeIsLetteredAsBefore() throws {
        let theme = CmsPortalTheme(config: try config(#"{"semantic":{"jobName":"text"},"components":{"form.label":"mutedText"}}"#)), usual = Font.system(size: 12, weight: .semibold)
        XCTAssertTrue(theme.ownLettering.isEmpty && theme.partLettering.isEmpty)
        for part in CmsThemePart.allCases { XCTAssertEqual(theme.lettered(part, usual), usual) }
        XCTAssertEqual([17, 15, 13, 14, 19, 60].map(CmsLettering.style(near:)), ["body", "subheadline", "footnote", "footnote", "title3", "display"])
    }
}
