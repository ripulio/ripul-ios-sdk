import XCTest
import SwiftUI
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulThemeKit

/// Parity checks for the portal theme v2 twin (portalTheme.ts deriveBrand,
/// colorTokens.ts, radiusTokens.ts) and the featurePanel / stepProgress
/// prop readers.
final class CmsPortalThemeTests: XCTestCase {
    /// A row that was drawn is drawn again when the version isn't the one it was drawn in, and only then. So at no moment may the
    /// version be the next one's while the colours are still the last one's: iOS 27.2 draws in that very moment when the phone
    /// turns dark, and the row kept dark words on a dark card (Peter's Duo, 28 December 2026).
    @MainActor func testTheColoursAndTheirVersionAreNeverApart() {
        func runtime() -> CmsRuntime {
            let one = CmsRuntime(cmsId: "test", client: CmsClient(config: CmsClientConfig(getToken: { nil }, baseUrl: "https://example.invalid", origin: "https://example.invalid")))
            one.themeSource = .host
            return one
        }
        let page = runtime(), other = runtime()
        var seen: [Int: Bool] = [:]
        func look(_ runtime: CmsRuntime, _ moment: String) {
            XCTAssertEqual(seen[runtime.themeVersion] ?? runtime.theme.isDark, runtime.theme.isDark, "\(moment): this version was other colours before")
            seen[runtime.themeVersion] = runtime.theme.isDark
        }
        // What is told of a change is told before it is there, and may draw at once.
        let telling = page.objectWillChange.sink { look(page, "as it is told") }
        defer { telling.cancel() }
        for dark in [true, false, true] {
            page.updateEffectiveDark(dark)
            look(page, "after")
            XCTAssertEqual(page.theme.isDark, dark)
        }
        // Another page has versions of its own, and is never taken for this one.
        other.updateEffectiveDark(false)
        look(other, "another page")
        XCTAssertNotEqual(page.themeVersion, other.themeVersion)
    }

    private func decode(_ json: String) throws -> CmsPortalThemeConfig {
        try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(json.utf8))
    }

    private func assertRGBA(_ c: CmsRGBA, _ r: Double, _ g: Double, _ b: Double, _ a: Double,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(c.r, r, accuracy: 0.002, file: file, line: line)
        XCTAssertEqual(c.g, g, accuracy: 0.002, file: file, line: line)
        XCTAssertEqual(c.b, b, accuracy: 0.002, file: file, line: line)
        XCTAssertEqual(c.a, a, accuracy: 0.002, file: file, line: line)
    }

    func testDerivedBrandDefaultsLight() throws {
        let theme = CmsPortalTheme(config: try decode(##"{"palette":{"primary":"#6200ea"}}"##))
        // accent = darken(primary, 0.35): channels × 0.65.
        assertRGBA(theme.accentRGBA, 0x62 / 255.0 * 0.65, 0, 0xea / 255.0 * 0.65, 1)
        // tint = alpha(primary, 0.08) light.
        assertRGBA(theme.tintRGBA, 0x62 / 255.0, 0, 0xea / 255.0, 0.08)
        // surfaceMuted = alpha(text.primary = rgba(0,0,0,.87), 0.035).
        assertRGBA(theme.surfaceMutedRGBA, 0, 0, 0, 0.035)
        XCTAssertEqual(theme.cardRadius, 8)
        XCTAssertEqual(theme.inputRadius, 4)
        XCTAssertEqual(theme.buttonRadius, 4)
        XCTAssertEqual(theme.buttonStyle, "solid")
    }

    func testDarkPaletteLayersOverPalette() throws {
        let config = try decode(##"""
        {"mode":"dark","palette":{"primary":"#112233","accent":"#000000","text":"#eeeeee"},
         "darkPalette":{"primary":"#445566"}}
        """##)
        let theme = CmsPortalTheme(config: config)
        XCTAssertTrue(theme.isDark)
        assertRGBA(theme.primaryRGBA, 0x44 / 255.0, 0x55 / 255.0, 0x66 / 255.0, 1)
        // accent kept from base palette (not overridden by darkPalette).
        assertRGBA(theme.accentRGBA, 0, 0, 0, 1)
        // dark tint/surfaceMuted alphas.
        assertRGBA(theme.tintRGBA, 0x44 / 255.0, 0x55 / 255.0, 0x66 / 255.0, 0.18)
        assertRGBA(theme.surfaceMutedRGBA, 0xee / 255.0, 0xee / 255.0, 0xee / 255.0, 0.06)

        // Light render ignores darkPalette.
        var light = config
        light.mode = "light"
        assertRGBA(CmsPortalTheme(config: light).primaryRGBA, 0x11 / 255.0, 0x22 / 255.0, 0x33 / 255.0, 1)
        // System mode follows the effective scheme.
        light.mode = "system"
        assertRGBA(CmsPortalTheme(config: light, effectiveDark: true).primaryRGBA, 0x44 / 255.0, 0x55 / 255.0, 0x66 / 255.0, 1)
    }

    func testExplicitBrandValuesWin() throws {
        let theme = CmsPortalTheme(config: try decode(##"""
        {"palette":{"primary":"#1976d2","tint":"rgba(25, 118, 210, 0.2)","surfaceMuted":"#f5f5f5"}}
        """##))
        assertRGBA(theme.tintRGBA, 25 / 255.0, 118 / 255.0, 210 / 255.0, 0.2)
        assertRGBA(theme.surfaceMutedRGBA, 0xf5 / 255.0, 0xf5 / 255.0, 0xf5 / 255.0, 1)
    }

    func testRadiusTokens() throws {
        let theme = CmsPortalTheme(config: try decode(##"{"shape":{"borderRadius":6,"buttonRadius":999,"inputRadius":10}}"##))
        XCTAssertEqual(theme.radius("radius.card"), 12)
        XCTAssertEqual(theme.radius("radius.input"), 10)
        XCTAssertEqual(theme.radius("radius.button"), 9999)
        XCTAssertEqual(theme.radius("radius.none"), 0)
        XCTAssertEqual(theme.radius("radius.sm"), 3)
        XCTAssertEqual(theme.radius("radius.md"), 6)
        XCTAssertEqual(theme.radius("radius.lg"), 12)
        XCTAssertEqual(theme.radius("radius.full"), 9999)
        XCTAssertEqual(theme.radius("14px"), 14)
        XCTAssertNil(theme.radius("radius.bogus"))
        // Unset base → MUI default 4.
        XCTAssertEqual(CmsPortalTheme(config: nil).radius("radius.card"), 8)
    }

    /// Text takes the site's palette text colour, as the web's does: when a
    /// block names none, and when it names MUI's own path (`text.primary`).
    func testTextUsesTheSitesTextColour() throws {
        let theme = CmsPortalTheme(config: try decode(##"{"palette":{"text":"#1b2a41","primary":"#c08a5b"}}"##))
        let navy = CmsRGBA(css: "#1b2a41")!.color
        XCTAssertEqual(theme.textColor(nil), navy)
        XCTAssertEqual(theme.textColor(""), navy)
        XCTAssertEqual(theme.textColor("color.text.primary"), navy)
        XCTAssertEqual(theme.textColor("text.primary"), navy)
        XCTAssertEqual(theme.resolve("primary.main"), theme.resolve("color.primary"))
        XCTAssertEqual(theme.resolve("background.paper"), theme.resolve("color.paper"))
        // Unset, the web's MUI default: rgba(0,0,0,0.87), not the system's black.
        XCTAssertEqual(CmsPortalTheme(config: nil).textColor(nil), CmsRGBA(css: "rgba(0,0,0,0.87)")!.color)
    }

    /// Native buttons take the site's corners only when it sets them (WAC sets none).
    func testButtonCornersOnlyWhenTheSiteSetsThem() throws {
        XCTAssertFalse(CmsPortalTheme(config: try decode(##"{"shape":{"cardRadius":10}}"##)).setsButtonRadius)
        XCTAssertTrue(CmsPortalTheme(config: try decode(##"{"shape":{"buttonRadius":0}}"##)).setsButtonRadius)
        XCTAssertTrue(CmsPortalTheme(config: try decode(##"{"shape":{"borderRadius":2}}"##)).setsButtonRadius)
        XCTAssertFalse(CmsPortalTheme(config: nil).setsButtonRadius)
    }

    /// A native panel (a sign-in or booking card) takes the site's card corners
    /// when it sets them, square at 0, else keeps its own.
    func testPanelCornersFollowTheSitesCards() throws {
        XCTAssertEqual(CmsPortalTheme(config: try decode(##"{"shape":{"cardRadius":0}}"##)).cardCorner(16), 0)
        XCTAssertEqual(CmsPortalTheme(config: try decode(##"{"shape":{"borderRadius":3}}"##)).cardCorner(16), 6)
        XCTAssertEqual(CmsPortalTheme(config: try decode(##"{"shape":{"buttonRadius":0}}"##)).cardCorner(16), 16)
        XCTAssertEqual(CmsPortalTheme(config: nil).cardCorner(10), 10)
    }

    func testColorTokens() {
        let theme = CmsPortalTheme(config: nil)
        XCTAssertNotNil(theme.resolve("color.accent"))
        XCTAssertNotNil(theme.resolve("color.tint"))
        XCTAssertNotNil(theme.resolve("color.surfaceMuted"))
        // The gradient is a fill, not a colour.
        XCTAssertNil(theme.resolve("color.gradient"))
        XCTAssertNotNil(theme.fill("color.gradient"))
        XCTAssertNotNil(theme.fill("color.primary"))
        XCTAssertNotNil(CmsCss.color("rgba(0, 0, 0, 0.5)"))
    }

    func testGradientDirection() {
        let p135 = CmsPortalTheme.gradientPoints(angle: 135)
        XCTAssertEqual(p135.start.x, 0, accuracy: 1e-9)
        XCTAssertEqual(p135.start.y, 0, accuracy: 1e-9)
        XCTAssertEqual(p135.end.x, 1, accuracy: 1e-9)
        XCTAssertEqual(p135.end.y, 1, accuracy: 1e-9)
        let p90 = CmsPortalTheme.gradientPoints(angle: 90)
        XCTAssertEqual(p90.start.x, 0, accuracy: 1e-9)
        XCTAssertEqual(p90.end.x, 1, accuracy: 1e-9)
        XCTAssertEqual(p90.start.y, 0.5, accuracy: 1e-9)
        let p0 = CmsPortalTheme.gradientPoints(angle: 0)
        XCTAssertEqual(p0.start.y, 1, accuracy: 1e-9) // bottom → top
        XCTAssertEqual(p0.end.y, 0, accuracy: 1e-9)
    }

    func testLenientDecodingNeverFailsTheDefinition() throws {
        let config = try decode(##"""
        {"mode":"light","palette":{"primary":42},"typography":{"headingWeight":"800","headingFontFamily":"'Inter', 'Helvetica Neue', sans-serif"},
         "shape":{"cardRadius":"16"},"buttons":{"style":"gradient","gradientAngle":"oops"}}
        """##)
        XCTAssertNil(config.palette?.primary)
        XCTAssertEqual(config.typography?.headingWeight, 800)
        XCTAssertEqual(config.shape?.cardRadius, 16)
        XCTAssertEqual(config.buttons?.style, "gradient")
        XCTAssertNil(config.buttons?.gradientAngle)
        let theme = CmsPortalTheme(config: config)
        // The first family in the stack this device has (Inter is not installed).
        XCTAssertEqual(theme.headingFace?.family, "Helvetica Neue")
        XCTAssertEqual(theme.headingWeight, .heavy)
        XCTAssertEqual(theme.cardRadius, 16)
        XCTAssertEqual(theme.gradientAngle, 135)
    }

    func testBrandGradientFollowsTheThemesOwnStops() throws {
        let palette = CmsPortalThemeConfig.Palette(primary: "#753589", accent: "#4c2258")
        // No gradient of its own: accent → primary at 135°, as before.
        let derived = CmsPortalTheme(config: CmsPortalThemeConfig(palette: palette))
        XCTAssertEqual(derived.gradientStops, [CmsRGBA(css: "#4c2258")!, CmsRGBA(css: "#753589")!])
        XCTAssertEqual(derived.gradientAngle, 135)

        let config = try decode(##"""
        {"palette":{"primary":"#753589","accent":"#4c2258"},"buttons":{"gradientAngle":90},
         "gradient":{"stops":["#6d3180",7,"#7c3b91"],"angle":"120","darkStops":["#2d1636","#4c2258"]}}
        """##)
        XCTAssertEqual(config.gradient?.stops, ["#6d3180", "#7c3b91"]) // the number is skipped
        let light = CmsPortalTheme(config: config, effectiveDark: false)
        XCTAssertEqual(light.gradientStops, [CmsRGBA(css: "#6d3180")!, CmsRGBA(css: "#7c3b91")!])
        XCTAssertEqual(light.gradientAngle, 120) // gradient.angle wins over buttons.gradientAngle
        let dark = CmsPortalTheme(config: config, effectiveDark: true)
        XCTAssertEqual(dark.gradientStops, [CmsRGBA(css: "#2d1636")!, CmsRGBA(css: "#4c2258")!])

        // One readable stop is no gradient of its own.
        let one = CmsPortalTheme(config: CmsPortalThemeConfig(palette: palette, gradient: .init(stops: ["#6d3180", "teal-ish"])))
        XCTAssertEqual(one.gradientStops, [CmsRGBA(css: "#4c2258")!, CmsRGBA(css: "#753589")!])
        // The older angle still reads when the gradient has none.
        let older = CmsPortalTheme(config: CmsPortalThemeConfig(palette: palette, buttons: .init(gradientAngle: 90)))
        XCTAssertEqual(older.gradientAngle, 90)
    }

    func testSoftStatusColours() {
        let theme = CmsPortalTheme(config: CmsPortalThemeConfig(palette: .init(success: "#0e9f78")))
        XCTAssertEqual(theme.resolve("color.success.soft"), CmsRGBA(css: "#0e9f78")!.withAlpha(0.14).color)
        XCTAssertNotNil(theme.resolve("color.warning.soft"))
        XCTAssertNotNil(theme.resolve("color.error.soft"))
        XCTAssertNotNil(theme.resolve("color.primary.soft"))
    }

    func testContrastTextMatchesMui() {
        // #1976d2 → white; #90caf9 → rgba(0,0,0,0.87) (MUI defaults).
        XCTAssertEqual(CmsRGBA(css: "#1976d2")!.contrastText, CmsRGBA(r: 1, g: 1, b: 1))
        XCTAssertEqual(CmsRGBA(css: "#90caf9")!.contrastText, CmsRGBA(r: 0, g: 0, b: 0, a: 0.87))
    }

    // MARK: - Blocks

    @MainActor
    func testStepProgressCurrentStep() {
        typealias V = CmsStepProgressBlockView
        let steps = [
            V.Step(label: "Account", pageSlug: "signup", whenValues: ""),
            V.Step(label: "Details", pageSlug: "checkout", whenValues: "details, verify"),
            V.Step(label: "Payment", pageSlug: "checkout", whenValues: "payment"),
        ]
        XCTAssertEqual(V.resolveCurrentStep(steps, pageSlug: "checkout", sourceValue: "payment"), 2)
        XCTAssertEqual(V.resolveCurrentStep(steps, pageSlug: "checkout", sourceValue: "verify"), 1)
        // Unknown source value falls back to the page.
        XCTAssertEqual(V.resolveCurrentStep(steps, pageSlug: "checkout", sourceValue: "done"), 1)
        XCTAssertEqual(V.resolveCurrentStep(steps, pageSlug: "signup", sourceValue: nil), 0)
        XCTAssertEqual(V.resolveCurrentStep(steps, pageSlug: "elsewhere", sourceValue: ""), 0)
        // Absent steps → web defaults; explicit empty array → no steps.
        XCTAssertEqual(V.steps(from: [:]).map(\.label), ["Account", "Payment", "Setup"])
        XCTAssertEqual(V.steps(from: ["steps": .array([])]).count, 0)
    }

    @MainActor
    func testStepProgressLinksAsTheWeb() {
        typealias V = CmsStepProgressBlockView
        let step = { (page: String) in V.Step(label: page, pageSlug: page, whenValues: "") }
        // Nothing links by default; linkCompleted links completed steps back.
        XCTAssertFalse(V.links(step("a"), index: 0, current: 2, pageSlug: "c", linkAll: false, linkCompleted: false, editing: false))
        XCTAssertTrue(V.links(step("a"), index: 0, current: 2, pageSlug: "c", linkAll: false, linkCompleted: true, editing: false))
        XCTAssertFalse(V.links(step("d"), index: 3, current: 2, pageSlug: "c", linkAll: false, linkCompleted: true, editing: false))
        // linkAll links every step, ahead as well as back.
        XCTAssertTrue(V.links(step("d"), index: 3, current: 2, pageSlug: "c", linkAll: true, linkCompleted: false, editing: false))
        // Never the page showing, a step with no page, or while designing.
        XCTAssertFalse(V.links(step("c"), index: 2, current: 2, pageSlug: "c", linkAll: true, linkCompleted: false, editing: false))
        XCTAssertFalse(V.links(step(""), index: 1, current: 2, pageSlug: "c", linkAll: true, linkCompleted: false, editing: false))
        XCTAssertFalse(V.links(step("a"), index: 0, current: 2, pageSlug: "c", linkAll: true, linkCompleted: false, editing: true))
    }

    @MainActor
    func testFeaturePanelItems() {
        typealias V = CmsFeaturePanelBlockView
        XCTAssertEqual(V.items(from: [:]).map(\.title), ["Everything included"])
        let items = V.items(from: ["items": .array([
            .object(["title": .string("A"), "detail": .string("")]),
            .object(["title": .string(""), "detail": .string("")]),
            .null,
            .object(["detail": .string("Only detail")]),
        ])])
        XCTAssertEqual(items.map(\.title), ["A", ""])
        XCTAssertEqual(items.last?.detail, "Only detail")
    }

    func testHostThemeSourceInheritsRipulThemeLive() throws {
        let docJSON = """
        {
          "schema": 1,
          "name": "Test Warm",
          "palette": {
            "teal": { "light": "#1f6f70", "dark": "#62b9b4" },
            "paper": { "light": "#f8f4ec", "dark": "#1b1d2e" },
            "card": { "light": "#fffdf9", "dark": "#262940" },
            "ink": { "light": "#23253a", "dark": "#f8f4ec" }
          },
          "roles": {
            "ripul.accent": "teal",
            "ripul.surfaceSunken": "paper",
            "ripul.surface": "card",
            "ripul.text": "ink"
          }
        }
        """
        let previous = RipulTheme.adoptedDocumentData
        defer { try? RipulTheme.adopt(documentData: previous ?? Data("{}".utf8)) }
        try RipulTheme.adopt(documentData: Data(docJSON.utf8))

        // Site has a completely different blue palette + forced light mode, plus cardRadius 14.
        let siteConfig = CmsPortalThemeConfig(
            mode: "light",
            palette: .init(primary: "#2563EB", background: "#F4F6FA", paper: "#FFFFFF"),
            shape: .init(borderRadius: 12, cardRadius: 14)
        )
        let hostLight = CmsPortalTheme(config: siteConfig, effectiveDark: false, source: .host)
        XCTAssertEqual(hostLight.primaryRGBA, CmsRGBA(css: "#1f6f70"))
        XCTAssertEqual(hostLight.roleRGBA[.background], CmsRGBA(css: "#f8f4ec"))
        XCTAssertEqual(hostLight.roleRGBA[.paper], CmsRGBA(css: "#fffdf9"))
        XCTAssertEqual(hostLight.roleRGBA[.text], CmsRGBA(css: "#23253a"))
        XCTAssertFalse(hostLight.setsPageBackground, "host screen owns page background")
        XCTAssertEqual(hostLight.cardRadius, 14, "structural site radii are preserved")

        let hostDark = CmsPortalTheme(config: siteConfig, effectiveDark: true, source: .host)
        XCTAssertTrue(hostDark.isDark, "host source follows OS/host appearance, ignoring site mode: light")
        XCTAssertEqual(hostDark.primaryRGBA, CmsRGBA(css: "#62b9b4"))
        XCTAssertEqual(hostDark.roleRGBA[.background], CmsRGBA(css: "#1b1d2e"))
        XCTAssertEqual(hostDark.roleRGBA[.paper], CmsRGBA(css: "#262940"))
    }

    func testFaceNameResolvesWeightedPostScriptFaces() {
        // Multi-face families like Avenir Next ignore `.weight(...)` when constructed
        // from the family name alone; resolving the installed PostScript face ensures
        // every requested weight renders with its true glyph thickness.
        XCTAssertEqual(CmsPortalTheme.faceName(family: "Avenir Next", weight: .regular), "AvenirNext-Regular")
        XCTAssertEqual(CmsPortalTheme.faceName(family: "Avenir Next", weight: .medium), "AvenirNext-Medium")
        XCTAssertEqual(CmsPortalTheme.faceName(family: "Avenir Next", weight: .semibold), "AvenirNext-DemiBold")
        XCTAssertEqual(CmsPortalTheme.faceName(family: "Avenir Next", weight: .bold), "AvenirNext-Bold")
        XCTAssertEqual(CmsPortalTheme.faceName(family: "Avenir Next", weight: .heavy), "AvenirNext-Heavy")
        // Unknown families fall back cleanly to the requested family string.
        XCTAssertEqual(CmsPortalTheme.faceName(family: "Nonexistent Font Family XYZ", weight: .bold), "Nonexistent Font Family XYZ")
    }
}
