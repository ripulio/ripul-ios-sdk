import XCTest
import RipulTestSupport
import SwiftUI
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
import RipulThemeKit
@testable import RipulUI

/// A site's own colours (docs/cms-theme-tokens.md) against what the web gives, from
/// `chrome-extension/packages/shared-types/src/cmsThemeTokens.cases.json`: how a colour's
/// name reads, where a theme's links lead in light and dark, and what a style or a layout
/// node that names one resolves to.
final class CmsThemeTokensTests: XCTestCase {
    private func table() throws -> [String: Any] {
        try RepositoryFixtures.sharedTable("cmsThemeTokens.cases.json", from: #filePath)
    }

    private func config(_ json: Any) throws -> CmsPortalThemeConfig {
        try JSONDecoder().decode(CmsPortalThemeConfig.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func config(_ json: String) throws -> CmsPortalThemeConfig {
        try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(json.utf8))
    }

    /// The table's channels are 0–255 with a 0–1 alpha.
    private func assertColour(_ c: CmsRGBA?, _ expected: Any?, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let e = expected as? [String: Double] else { return XCTAssertNil(c, what, file: file, line: line) }
        guard let c else { return XCTFail("\(what): no colour", file: file, line: line) }
        for (name, mine, theirs) in [("r", c.r, e["r"]! / 255), ("g", c.g, e["g"]! / 255), ("b", c.b, e["b"]! / 255), ("a", c.a, e["a"]!)] {
            XCTAssertEqual(mine, theirs, accuracy: 0.004, "\(what).\(name)", file: file, line: line)
        }
    }

    // MARK: Against the web

    func testNamesReadAsOnTheWeb() throws {
        for case let entry as [String: Any] in try XCTUnwrap(try table()["names"] as? [Any]) {
            let value = try XCTUnwrap(entry["value"] as? String)
            XCTAssertEqual(CmsPaletteRole(rawValue: value)?.rawValue, entry["colour"] as? String, "'\(value)' as a style reads it")
            let name = CmsColourName(value)
            let parsed = entry["parsed"] as? [String: String]
            XCTAssertEqual(name?.name, parsed?["name"], "'\(value)'.name")
            XCTAssertEqual(name?.role?.rawValue, parsed?["role"], "'\(value)'.role")
            XCTAssertEqual(name?.variant?.rawValue, parsed?["variant"], "'\(value)'.variant")
        }
    }

    func testLinksLeadWhereTheyDoOnTheWeb() throws {
        for case let entry as [String: Any] in try XCTUnwrap(try table()["themes"] as? [Any]) {
            let mode = try XCTUnwrap(entry["mode"] as? String)
            let what = "\(entry["name"] ?? ""), \(mode)"
            let theme = CmsPortalTheme(config: try config(try XCTUnwrap(entry["theme"])), effectiveDark: mode == "dark")
            for (role, colour) in try XCTUnwrap(entry["roles"] as? [String: Any]) {
                assertColour(theme.rgba(role: try XCTUnwrap(CmsPaletteRole(rawValue: role))), colour, "\(what), \(role)")
            }
            let own = try XCTUnwrap(entry["semantic"] as? [String: Any])
            XCTAssertEqual(Set(theme.ownRGBA.keys), Set(own.keys.map { "color.\($0)" }), "\(what): the site's own names")
            for (name, colour) in own {
                assertColour(theme.lookup("color.\(name)"), colour, "\(what), \(name)")
                // A page's colour setting, and a style that names one, give the same.
                XCTAssertEqual(theme.resolve("color.\(name)"), theme.color(role: try XCTUnwrap(CmsPaletteRole(rawValue: "color.\(name)"))), "\(what), \(name)")
            }
            for variant in ["soft", "contrast"] {
                for (name, colour) in try XCTUnwrap(entry[variant] as? [String: Any]) {
                    assertColour(theme.lookup("color.\(name).\(variant)"), colour, "\(what), \(name).\(variant)")
                }
            }
            let parts = try XCTUnwrap(entry["parts"] as? [String: Any])
            XCTAssertEqual(Set(theme.partRGBA.keys.map(\.rawValue)), Set(parts.keys), "\(what): the parts it sets")
            for (part, colour) in parts {
                assertColour(theme.partRGBA[try XCTUnwrap(CmsThemePart(rawValue: part))], colour, "\(what), \(part)")
            }
            // What a fill of each runs to.
            let runs = try XCTUnwrap(entry["runs"] as? [String: Any]), partRuns = try XCTUnwrap(entry["partRuns"] as? [String: Any])
            XCTAssertEqual(Set(theme.runsRGBA.keys), Set(runs.keys.map { "color.\($0)" }), "\(what): the ones that run")
            for (name, colour) in runs { assertColour(theme.runsRGBA["color.\(name)"], colour, "\(what), \(name) runs to") }
            XCTAssertEqual(Set(theme.partRuns.keys.map(\.rawValue)), Set(partRuns.keys), "\(what): the parts that run")
            for (part, colour) in partRuns { assertColour(theme.partRuns[try XCTUnwrap(CmsThemePart(rawValue: part))], colour, "\(what), \(part) runs to") }
            // A name the site doesn't have draws in the muted text colour.
            XCTAssertNil(theme.lookup("color.nothing"), what)
            XCTAssertEqual(theme.resolve("color.nothing"), theme.textSecondary, what)
            assertColour(theme.rgba(role: try XCTUnwrap(CmsPaletteRole(rawValue: "color.nothing"))), entry["unknown"], "\(what), a name it doesn't have")
        }
    }

    /// From corner to corner, the other two corners are halfway, however wide it is: a sweep's lines are square to it.
    func testAGradientFromCornerToCorner() throws {
        let theme = CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(##"{"gradient":{"stops":["#000000","#FFFFFF"],"angle":45,"corners":true}}"##.utf8)))
        XCTAssertTrue(theme.gradientCorners)
        for size in [CGSize(width: 100, height: 100), CGSize(width: 669, height: 118), CGSize(width: 60, height: 300)] {
            for (angle, start) in [(45.0, CGPoint(x: 0, y: 1)), (135, CGPoint(x: 0, y: 0)), (225, CGPoint(x: 1, y: 0)), (315, CGPoint(x: 1, y: 1))] {
                let ends = CmsPortalTheme.cornerPoints(angle: angle, size: size)
                func far(_ corner: CGPoint) -> Double {
                    let a = CGPoint(x: ends.start.x * size.width, y: ends.start.y * size.height), b = CGPoint(x: ends.end.x * size.width, y: ends.end.y * size.height)
                    let p = CGPoint(x: corner.x * size.width, y: corner.y * size.height), d = CGPoint(x: b.x - a.x, y: b.y - a.y)
                    return ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / (d.x * d.x + d.y * d.y)
                }
                XCTAssertEqual(far(start), 0, accuracy: 1e-6, "\(angle), \(size)")
                XCTAssertEqual(far(CGPoint(x: 1 - start.x, y: 1 - start.y)), 1, accuracy: 1e-6, "\(angle), \(size)")
                XCTAssertEqual(far(CGPoint(x: 1 - start.x, y: start.y)), 0.5, accuracy: 1e-6, "\(angle), \(size)")
            }
        }
        XCTAssertFalse(CmsPortalTheme(config: nil).gradientCorners)
    }

    /// A page's header and the block under it have one gradient between them: at every height each part is where the whole is.
    func testPartsOfAGradientMeet() throws {
        for corners in [true, false] {
            let theme = CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(##"{"gradient":{"stops":["#000000","#FFFFFF"],"angle":45,"corners":\##(corners)}}"##.utf8)))
            let whole = CGSize(width: 390, height: 520)
            /// How far along the sweep a place on the whole is, by the ends of the part from `top` down.
            func along(_ x: CGFloat, _ y: CGFloat, from top: CGFloat, height: CGFloat) -> CGFloat {
                let ends = theme.gradientEnds(across: whole, from: top, height: height)
                let a = CGPoint(x: ends.start.x * whole.width, y: top + ends.start.y * height), b = CGPoint(x: ends.end.x * whole.width, y: top + ends.end.y * height)
                let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
                return ((x - a.x) * d.x + (y - a.y) * d.y) / (d.x * d.x + d.y * d.y)
            }
            for (x, y) in [(0, 0), (390, 0), (17, 96), (200, 120), (390, 340), (0, 520), (390, 520)] as [(CGFloat, CGFloat)] {
                let all = along(x, y, from: 0, height: 520)
                XCTAssertEqual(along(x, y, from: 0, height: 120), all, accuracy: 1e-9, "the header's part at \(x), \(y)")
                XCTAssertEqual(along(x, y, from: 96, height: 424), all, accuracy: 1e-9, "the block's part at \(x), \(y)")
            }
            // Nothing to draw yet: the whole's own.
            XCTAssertEqual(theme.gradientEnds(across: whole, from: 96, height: 0).start, theme.gradientEnds(across: whole, from: 0, height: 520).start)
        }
    }

    func testAGradientsStopsFollowLinks() throws {
        for case let entry as [String: Any] in try XCTUnwrap(try table()["themes"] as? [Any]) {
            let theme = CmsPortalTheme(config: try config(try XCTUnwrap(entry["theme"])), effectiveDark: entry["mode"] as? String == "dark")
            // `linear-gradient(45deg, #82318F, #683392)`, or `rgb(…)` stops.
            let css = try XCTUnwrap(entry["gradient"] as? String)
            let body = css.dropFirst("linear-gradient(".count).dropLast()
            let parts = CmsCss.topLevelParts(body.replacingOccurrences(of: ", ", with: ",")
                .replacingOccurrences(of: ",#", with: " #").replacingOccurrences(of: ",rgb", with: " rgb"))
            let stops = parts.dropFirst().compactMap { CmsRGBA(css: $0.replacingOccurrences(of: ",", with: ", ")) }
            XCTAssertEqual(stops.count, theme.gradientStops.count, css)
            for (mine, theirs) in zip(theme.gradientStops, stops) {
                XCTAssertEqual(mine.r, theirs.r, accuracy: 0.004, css)
                XCTAssertEqual(mine.g, theirs.g, accuracy: 0.004, css)
                XCTAssertEqual(mine.b, theirs.b, accuracy: 0.004, css)
            }
        }
    }

    func testStylesThatNameOneResolveAsOnTheWeb() throws {
        let styles = try XCTUnwrap(try table()["styles"] as? [String: Any])
        let config = try config(try XCTUnwrap(styles["theme"]))

        var expected = try XCTUnwrap((styles["list"] as? [String: Any])?["rows"] as? [String: Any])
        expected["basedOn"] = expected.removeValue(forKey: "layout")
        expected["name"] = nil
        let want = try JSONDecoder().decode(CmsListStyle.self, from: JSONSerialization.data(withJSONObject: expected))
        XCTAssertEqual(config.listStyle(block: "rows").style, want)

        let card = CmsCardStyles.resolve(config: config, name: "entry").json
        let wantCard = try XCTUnwrap((styles["card"] as? [String: Any])?["entry"] as? [String: Any])
        func string(_ json: [String: Any], _ path: [String]) -> String? {
            var current: Any? = json
            for key in path { current = (current as? [String: Any])?[key] }
            return current as? String
        }
        let tones = ["highlight", "accent", "tint", "success", "warning", "error", "pending"].flatMap { tone in
            ["fill", "text", "muted", "accent"].map { ["tones", tone, $0] }
        }
        for path in CmsCardStyles.colourPaths + tones {
            XCTAssertEqual(CmsCardStyles.get(card, path)?.stringValue, string(wantCard, path), path.joined(separator: "."))
        }

        for (name, raw) in try XCTUnwrap(styles["masthead"] as? [String: Any]) {
            let wantBand = try XCTUnwrap(raw as? [String: Any])
            let band = CmsMasthead.style(config, named: name)
            XCTAssertEqual(band.fill?.rawValue, wantBand["fill"] as? String, "\(name).fill")
            XCTAssertEqual(band.text.rawValue, wantBand["text"] as? String, "\(name).text")
        }
    }

    /// A row's words step down on a phone narrower than so many points, as wac's own list does, and so does all that follows the name.
    func testWordsAreSmallerOnNarrowerScreensAsOnTheWeb() throws {
        let sized = try XCTUnwrap(try table()["sized"] as? [String: Any]), site = try config(try XCTUnwrap(sized["theme"]))
        for case let want as [String: Any] in try XCTUnwrap(sized["at"] as? [Any]) {
            let width = try XCTUnwrap(want["width"] as? Double), config = site.at(width: width)
            for (name, size) in try XCTUnwrap(want["names"] as? [String: Any]) { XCTAssertEqual(config.tokens.lettering(of: name)?.size, size as? Double, "\(name) at \(width)") }
            XCTAssertEqual(config.tokens.lettering(of: .formLabel)?.size, want["label"] as? Double, "the part, at \(width)")
            XCTAssertEqual(CmsCardStyles.get(CmsCardStyles.resolve(config: config, name: "entry").json, ["title", "size"])?.doubleValue, want["card"] as? Double, "a card's title, at \(width)")
            XCTAssertEqual(config.listStyle(block: "rows").style.title?.size, want["list"] as? Double, "a list's, at \(width)")
        }
        XCTAssertEqual(site.at(width: 800).semantic, site.semantic, "and as it is written on any wider")
    }

    func testWordsAreLetteredAsOnTheWeb() throws {
        let cases = try XCTUnwrap(try table()["lettering"] as? [String: Any]), config = try config(try XCTUnwrap(cases["theme"]))
        func expected(_ value: Any?) -> CmsLettering? { (value as? [String: Any]).map { CmsLettering(size: $0["size"] as? Double, weight: $0["weight"] as? String) } }
        for (name, want) in try XCTUnwrap(cases["names"] as? [String: Any]) { XCTAssertEqual(config.tokens.lettering(of: name), expected(want), name) }
        let parts = try XCTUnwrap(cases["parts"] as? [String: Any])
        XCTAssertEqual(Set(parts.keys), Set(CmsThemePart.allCases.map(\.rawValue)))
        for part in CmsThemePart.allCases { XCTAssertEqual(config.tokens.lettering(of: part), expected(parts[part.rawValue]), part.rawValue) }
        let card = CmsCardStyles.resolve(config: config, name: "entry").json
        for (part, want) in try XCTUnwrap(cases["card"] as? [String: [String: Any]]) {
            for key in ["size", "weight"] { XCTAssertEqual(CmsCardStyles.get(card, [part, key])?.doubleValue, want[key] as? Double, "\(part).\(key)") }
        }
    }

    func testLayoutNodesThatNameOneResolveAsOnTheWeb() throws {
        for case let entry as [String: Any] in try XCTUnwrap(try table()["primitives"] as? [Any]) {
            func json(_ v: Any) throws -> CmsJSON {
                try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: v))
            }
            let node = try json(try XCTUnwrap(entry["node"]))
            let row = try (entry["row"].map(json))?.objectValue ?? [:]
            let resolved = try XCTUnwrap(CmsPrimitives.resolve(node, row: row).root)
            let what = "\(entry["node"] ?? "")"
            XCTAssertEqual(resolved.color?.rawValue ?? "text", entry["color"] as? String ?? "text", what)
            XCTAssertEqual(resolved.background?.rawValue, entry["background"] as? String, what)
        }
    }

    // MARK: This side's own

    func testASiteWithoutTiersDrawsAsBefore() throws {
        let theme = CmsPortalTheme(config: try config(##"{"palette":{"primary":"#6F2D80","accent":"#12CEA8"},"darkPalette":{"primary":"#A17AB1"}}"##))
        XCTAssertEqual(theme.primaryRGBA, CmsRGBA(css: "#6F2D80"))
        XCTAssertTrue(theme.ownRGBA.isEmpty)
        for part in CmsThemePart.allCases { XCTAssertNil(theme.part(part), part.rawValue) }
        XCTAssertEqual(theme.resolve("color.accent"), theme.accent)
        XCTAssertEqual(theme.resolve("color.accent.soft"), CmsRGBA(css: "#12CEA8")!.withAlpha(0.14).color, "a wash of any role")
        XCTAssertNil(theme.resolve("tomato"), "a CSS colour's name is still nothing here")
    }

    func testAFormsOwnCardsHavePartsOfTheirOwn() throws {
        let theme = CmsPortalTheme(config: try config(##"""
        {"palette":{"accent":"#12CEA8","text":"#373635"},"typography":{"fontFamily":"Avenir Next"},
         "components":{"form.label":{"light":"accent","size":15},"form.value":"accent","form.raised.label":{"light":"text","size":13}}}
        """##)), there = theme.onRaisedCards
        XCTAssertEqual(theme.part(.formLabel), CmsRGBA(css: "#12CEA8")?.color)
        XCTAssertEqual(there.part(.formLabel), CmsRGBA(css: "#373635")?.color)
        XCTAssertEqual(there.partFont(.formLabel), theme.partFont(.formRaisedLabel))
        XCTAssertNotEqual(there.partFont(.formLabel), theme.partFont(.formLabel))
        XCTAssertEqual(there.part(.formValue), theme.part(.formValue), "one left out is as on any other form")
        for part in CmsThemePart.allCases where part.onRaisedCards != nil {
            XCTAssertEqual(part.onRaisedCards?.rawValue, part.rawValue.replacingOccurrences(of: "form.", with: "form.raised."), "its name says which")
        }
    }

    func testAHostsColoursReachWhatGoesThroughARole() throws {
        let site = try config(##"""
        {"primitives":{"orange":"#E67B19","plum":"#4C2258"},"palette":{"warning":"orange","primary":"plum"},
         "semantic":{"recordPending":"warning","recordWorked":"plum"},"components":{"tabBar.selected":"warning"}}
        """##)
        let host = CmsPortalTheme(config: site, source: .host)
        XCTAssertEqual(host.lookup("color.recordPending"), host.rgba(role: .warning), "the app's warning, not the site's orange")
        XCTAssertEqual(host.partRGBA[.tabBarSelected], host.rgba(role: .warning))
        XCTAssertEqual(host.lookup("color.recordWorked"), CmsRGBA(css: "#4C2258"), "a colour that is the site's alone stays")
    }

    func testChartsAndListsTakeANameWithOrWithoutItsPrefix() throws {
        let theme = CmsPortalTheme(config: try config(##"{"primitives":{"plum":"#4C2258"},"semantic":{"recordWorked":"plum"}}"##))
        let plum = CmsRGBA(css: "#4C2258")!.color
        #if os(iOS)
        XCTAssertEqual(CmsRichListRow.resolveColor("recordWorked", theme: theme, fallback: .black), plum)
        XCTAssertEqual(CmsRichListRow.resolveColor("color.recordWorked", theme: theme, fallback: .black), plum)
        XCTAssertEqual(CmsRichListRow.resolveColor("nonsense", theme: theme, fallback: .black), .black, "an unknown word keeps the fallback, not the muted colour")
        #endif
        XCTAssertTrue(CmsCalendarDecorations.isColor("color.recordWorked"))
        XCTAssertFalse(CmsCalendarDecorations.isColor("color.gradient"), "a fill, not a colour")
        XCTAssertFalse(CmsCalendarDecorations.isColor("recordWorked"))
        XCTAssertEqual(theme.lookup("color.recordWorked")?.color, plum)
    }

    /// A widget's extension has only the look the app leaves it: the site's own colours go too.
    func testWidgetsCarryTheSitesOwnColours() throws {
        let look = CmsWidgetLook(theme: try config(##"""
        {"primitives":{"plum":"#4C2258","lilac":"#A17AB1"},"palette":{"primary":"plum"},"semantic":{"recordWorked":{"light":"plum","dark":"lilac"}}}
        """##))
        XCTAssertEqual(look.light["primary"], "#4C2258FF")
        XCTAssertEqual(look.light["color.recordWorked"], "#4C2258FF")
        XCTAssertEqual(look.dark["color.recordWorked"], "#A17AB1FF")
        XCTAssertEqual(look.light.count, CmsPaletteRole.allCases.count + 1)
    }

    /// Words in a text role are in the font a site names, at the role's size, each weight in the family's
    /// own face. A site that names none keeps the app's lettering, and so does one in the app's theme.
    func testWordsTakeTheFontASiteNames() throws {
        let named = try config(##"{"typography":{"fontFamily":"Avenir Next"}}"##)
        let site = CmsPortalTheme(config: named)
        XCTAssertEqual(site.words(.footnote), .custom("AvenirNext-Regular", size: 13, relativeTo: .footnote))
        XCTAssertEqual(site.words(.headline), .custom("AvenirNext-DemiBold", size: 17, relativeTo: .headline))
        XCTAssertEqual(site.words(.title2, weight: .bold), .custom("AvenirNext-Bold", size: 22, relativeTo: .title2))
        let plain = CmsPortalTheme(config: try config("{}"))
        for role in RipulTextRole.allCases {
            XCTAssertEqual(plain.words(role, weight: .semibold), .ripul(role, weight: .semibold), role.rawValue)
        }
        XCTAssertEqual(CmsPortalTheme(config: named, source: .host).words(.footnote), .ripul(.footnote))
    }

    func testTheAppSaysItReadsAThemesOwnColours() {
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("theme.tokens@1"), "without it the server writes every colour out")
    }

    /// The check of a site's key answers with its design, so it says so as well.
    func testASiteKeysCheckSaysItToo() async {
        URLProtocol.registerClass(SiteKeyRequest.self)
        defer { URLProtocol.unregisterClass(SiteKeyRequest.self) }
        _ = await SiteKeyValidator.validate(siteKey: "pk_test_theme_tokens", baseURL: URL(string: "https://\(SiteKeyRequest.host)")!)
        let said = SiteKeyRequest.capabilities.map { $0.split(separator: ",").map(String.init) }
        XCTAssertEqual(said, CmsBlockRegistry.capabilities)
    }

    /// Answers the site-key check of one made-up host, keeping what the request said it can draw.
    private final class SiteKeyRequest: URLProtocol {
        static let host = "theme-tokens.invalid"
        nonisolated(unsafe) static var capabilities: String?

        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            Self.capabilities = request.value(forHTTPHeaderField: CmsPrimitives.capabilitiesHeader)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    /// A swiped action's question is red for a colour of the site's own that leads to the error colour, as for that one.
    func testASwipeInANameThatFollowsErrorAsksInRed() throws {
        let theme = CmsThemeTokens(primitives: ["red": "#FF0000"], palette: [.error: "red", .accent: "red"],
                                   semantic: ["problem": .init(light: "error"), "deleteAction": .init(light: "problem"), "other": .init(light: "accent")])
        func follows(_ name: String) throws -> Bool { theme.follows(try XCTUnwrap(CmsPaletteRole(rawValue: name)), .error) }
        XCTAssertTrue(try follows("color.deleteAction"))
        XCTAssertTrue(try follows("error"))
        XCTAssertFalse(try follows("color.other"), "the same colour by another way is not an error")
        XCTAssertFalse(try follows("accent"))
    }

    /// A form in steps has the cards' line and its words as any other form has them; a page of settings has all five.
    func testAFormInStepsTakesOnlyTheLineFromTheCards() throws {
        let json = ##"{"primitives":{"a":"#111111","b":"#222222"},"components":{"form.label":"a","form.line":"a","form.raised.label":"b","form.raised.line":"b"}}"##
        let theme = CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(json.utf8)))
        XCTAssertEqual([theme.onRaisedCards.part(.formLabel), theme.onRaisedCards.part(.formLine)], [theme.part(.formRaisedLabel), theme.part(.formRaisedLine)])
        XCTAssertEqual([theme.onRaisedSteps.part(.formLabel), theme.onRaisedSteps.part(.formLine)], [theme.part(.formLabel), theme.part(.formRaisedLine)])
    }

    /// As the website reads it (cmsThemeTokens.test.ts).
    func testABadgesSymbolTakesTheSitesShareOfItsRound() throws {
        func share(_ scale: String) throws -> CGFloat {
            CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(#"{"components":{"badge.icon":{"scale":\#(scale)}}}"#.utf8))).badgeScale
        }
        XCTAssertEqual(try ["0.47", "0.3", "0.2", "1", "\"0.5\""].map(share), [0.47, 0.3, 0.6, 0.6, 0.6]); XCTAssertEqual(CmsPortalTheme(config: nil).badgeScale, 0.6)
    }
}
