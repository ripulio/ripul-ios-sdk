import RipulTestSupport
import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Light or dark: what a site starts in, and what a person chose (cmsColorMode.md). The rule is the web's:
/// `chrome-extension/packages/shared-types/src/cmsColorMode.cases.json`.
final class CmsColorModeTests: XCTestCase {
    private func config(_ json: String) throws -> CmsPortalThemeConfig {
        try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(json.utf8))
    }

    private let startsLight = ##"{ "mode": "light", "modeViewerChoice": true, "palette": { "background": "#eeeeee" }, "darkPalette": { "background": "#111111" } }"##

    func testTheRuleTheWebAndAndroidKeep() throws {
        let table = try RepositoryFixtures.sharedTable("cmsColorMode.cases.json", from: #filePath)
        let cases = try XCTUnwrap(table["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 12)
        for one in cases {
            let name = one["name"] as? String ?? "?"
            let theme = try (one["theme"] as? [String: Any]).map { try JSONDecoder().decode(CmsPortalThemeConfig.self, from: JSONSerialization.data(withJSONObject: $0)) }
            let chosen = (one["chosen"] as? String).flatMap(CmsColorMode.init(rawValue:))
            XCTAssertEqual(theme?.letsPeopleChooseMode ?? false, one["mayChoose"] as? Bool, name)
            XCTAssertEqual(CmsColorMode.drawn(mode: theme?.mode, viewerChoice: theme?.modeViewerChoice, chosen: chosen)?.rawValue, one["draws"] as? String, name)
        }
    }

    @MainActor func testASiteThatStartsLightIsDrawnAsThePersonChose() throws {
        let runtime = CmsRuntime(cmsId: "cms_mode", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.themeConfig = try config(startsLight)
        runtime.rebuildTheme()
        // On a phone in the dark, light until they say otherwise.
        runtime.updateEffectiveDark(true)
        XCTAssertFalse(runtime.theme.isDark)
        XCTAssertEqual(runtime.drawnTheme?.forcedColorScheme, .light)
        runtime.updateColorMode(.dark)
        XCTAssertTrue(runtime.theme.isDark)
        XCTAssertEqual(runtime.drawnTheme?.forcedColorScheme, .dark)
        // Automatic: as the phone is, whichever way it goes.
        runtime.updateColorMode(.system)
        XCTAssertNil(runtime.drawnTheme?.forcedColorScheme)
        XCTAssertTrue(runtime.theme.isDark)
        runtime.updateEffectiveDark(false)
        XCTAssertFalse(runtime.theme.isDark)
        // The site's own theme is as it was, and still lets them choose.
        XCTAssertEqual(runtime.themeConfig?.mode, "light")
        XCTAssertEqual(runtime.drawnTheme?.letsPeopleChooseMode, true)
        runtime.updateColorMode(nil)
        XCTAssertEqual(runtime.drawnTheme?.mode, "light")
    }

    @MainActor func testASiteFixedToLightHearsNoChoice() throws {
        let runtime = CmsRuntime(cmsId: "cms_fixed", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.themeConfig = try config(#"{ "mode": "light" }"#)
        runtime.updateColorMode(.dark)
        XCTAssertFalse(runtime.theme.isDark)
        XCTAssertEqual(runtime.drawnTheme?.forcedColorScheme, .light)
    }

    /// A key's dot is the calendar's own colour, so one that would be lost on a dark card is lined, as on the web.
    func testADeepColourIsLostOnADarkCardAlone() throws {
        let site = try config(##"{ "primitives": { "plum": "#4C2258", "lilac": "#A17AB1", "card": "#1C1C1E" }, "palette": { "paper": "#FFFFFF" }, "darkPalette": { "paper": "card" }, "semantic": { "worked": "plum", "planned": "lilac" } }"##)
        let (dark, light) = (CmsPortalTheme(config: site, effectiveDark: true), CmsPortalTheme(config: site, effectiveDark: false))
        XCTAssertEqual(["color.worked", "#4C2258", "color.planned", nil].map(dark.isLostOnACard), [true, true, false, false])
        XCTAssertEqual(["color.worked", "color.planned", "#88E77B"].map(light.isLostOnACard), [false, false, false])
    }

    #if os(iOS)
    func testItsWidgetsFollowTheChoice() throws {
        let site = try config(startsLight)
        XCTAssertEqual(CmsWidgetLook(theme: site).dark["background"], "#EEEEEEFF", "light, whatever the Home Screen is")
        XCTAssertEqual(CmsWidgetLook(theme: site.drawn(in: .dark)).light["background"], "#111111FF")
        let automatic = CmsWidgetLook(theme: site.drawn(in: .system))
        XCTAssertEqual([automatic.light["background"], automatic.dark["background"]], ["#EEEEEEFF", "#111111FF"])
    }

    /// Choosing with the page open changes its colours and nothing else: the page is the one that was there.
    @MainActor func testThePageStaysWhenTheModeChanges() async throws {
        let seen = Seen()
        let host = UIHostingController(rootView: Page(seen: seen, scheme: .light))
        // The package's tests run in no app, so there may be no scene.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for scheme in [ColorScheme.light, .dark, nil, .light, nil, .dark] {
            host.rootView = Page(seen: seen, scheme: scheme)
            try await Task.sleep(for: .milliseconds(150))
            if let scheme { XCTAssertEqual(seen.scheme, scheme) }
        }
        XCTAssertEqual(seen.appearances, 1, "built once")
    }

    private final class Seen { var appearances = 0; var scheme: ColorScheme? }

    private struct Page: View {
        let seen: Seen
        let scheme: ColorScheme?
        var body: some View { Leaf(seen: seen).modifier(CmsHeldColorScheme(scheme: scheme, ownsWindow: true)) }
    }

    private struct Leaf: View {
        let seen: Seen
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            seen.scheme = scheme
            return Color.clear.onAppear { seen.appearances += 1 }
        }
    }
    #endif
}
