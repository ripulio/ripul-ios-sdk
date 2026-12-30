import XCTest
import RipulTestSupport
import RipulCmsCore
@testable import RipulCmsUI

/// A site's first-run onboarding gate (`portalConfig.onboarding`), held to the
/// shared table `cmsOnboarding.cases.json` (cmsOnboarding.test.ts).
final class CmsOnboardingTests: XCTestCase {
    private func json(_ any: Any?) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any ?? NSNull(), options: .fragmentsAllowed))
    }

    func testSharedCasesMatchWebRenderer() throws {
        let table = try RepositoryFixtures.sharedTable("cmsOnboarding.cases.json", from: #filePath)
        let cases = try XCTUnwrap(table["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases {
            let name = c["name"] as? String ?? ""
            let cfg = try CmsSiteOnboarding(json(c["config"]))
            let platformRaw = try XCTUnwrap(c["platform"] as? String, name)
            let platform = try XCTUnwrap(CmsSiteOnboarding.Platform(rawValue: platformRaw), name)
            let completed = c["completed"] as? Int
            XCTAssertEqual(CmsSiteOnboarding.applies(cfg, platform: platform), c["applies"] as? Bool, name)
            XCTAssertEqual(CmsSiteOnboarding.needsOnboarding(cfg, platform: platform, completedVersion: completed), c["needs"] as? Bool, name)
        }

        let targetCases = try XCTUnwrap(table["targetCases"] as? [[String: Any]])
        XCTAssertGreaterThan(targetCases.count, 4)
        for tc in targetCases {
            let name = tc["name"] as? String ?? ""
            let raw = tc["raw"] as? String
            let expected = tc["resolved"] as? String
            XCTAssertEqual(CmsSiteOnboarding.resolveTargetSlug(raw), expected, name)
        }
    }

    func testSiteCachePreservesOnboardingConfig() throws {
        let raw: [String: Any] = [
            "cmsDefinitionId": "cms_onb",
            "portalConfig": [
                "onboarding": [
                    "pageSlug": "onboarding-welcome",
                    "version": 2,
                    "platforms": ["native"],
                ]
            ],
            "cms": [
                "pages": [
                    ["id": "p1", "slug": "home", "title": "Home", "bodyType": "blocks", "body": "", "requiresAuth": false]
                ]
            ]
        ]
        let projected = try CmsSiteCache.project(raw, expected: "cms_onb")
        let portal = try XCTUnwrap(CmsPortalConfig.read(from: projected))
        let onboarding = try XCTUnwrap(CmsSiteOnboarding(portal.onboarding))
        XCTAssertEqual(onboarding.pageSlug, "onboarding-welcome")
        XCTAssertEqual(onboarding.normalizedVersion, 2)
        XCTAssertEqual(onboarding.platforms, [.native])
    }

    func testCardActionParsesOnboardingCompleteAndReset() throws {
        let complete = CmsCardAction(try json(["onboarding": ["action": "complete", "page": "@cottages.key", "tab": "home"]]))
        XCTAssertEqual(complete, .onboarding(.complete(page: "@cottages.key", tab: "home")))

        let reset = CmsCardAction(try json(["onboarding": ["action": "reset"]]))
        XCTAssertEqual(reset, .onboarding(.reset))

        let menuComplete = CmsCardAction(menuRow: ["actionType": .string("completeOnboarding"), "targetPageSlug": .string("east-hampton")])
        XCTAssertEqual(menuComplete, .onboarding(.complete(page: "east-hampton", tab: nil)))

        let menuReset = CmsCardAction(menuRow: ["actionType": .string("resetOnboarding")])
        XCTAssertEqual(menuReset, .onboarding(.reset))
    }

    func testOnboardingStorePersistsAndResets() throws {
        let suiteName = "CmsOnboardingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(CmsOnboardingStore.completedVersion(cmsId: "cms_x", defaults: defaults), 0)
        CmsOnboardingStore.markCompleted(cmsId: "cms_x", version: 2, defaults: defaults)
        XCTAssertEqual(CmsOnboardingStore.completedVersion(cmsId: "cms_x", defaults: defaults), 2)
        CmsOnboardingStore.reset(cmsId: "cms_x", defaults: defaults)
        XCTAssertEqual(CmsOnboardingStore.completedVersion(cmsId: "cms_x", defaults: defaults), 0)
    }

    @MainActor
    func testRuntimeCompleteOnboardingResolvesTemplateTokens() {
        let runtime = CmsRuntime(cmsId: "cms_x", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.setSelectedRows("sandsend_cottages_select", rows: [["key": .string("montauk"), "name": .string("Montauk")]])
        var captured: (String?, String?)?
        runtime.onCompleteOnboarding = { page, tab in captured = (page, tab) }

        runtime.completeOnboarding(page: "@sandsend_cottages_select.key")
        XCTAssertEqual(captured?.0, "montauk")
        XCTAssertNil(captured?.1)

        // Unresolved token falls back to nil (lands on default home/tab).
        runtime.completeOnboarding(page: "@missing.key")
        XCTAssertNil(captured?.0)
    }

    func testCssViewportHeightUnitsResolveWithViewportHeight() {
        XCTAssertEqual(CmsCssLength.points("100dvh", viewport: 390, viewportHeight: 844), 844)
        XCTAssertEqual(CmsCssLength.points("100vh", viewport: 390, viewportHeight: 844), 844)
        XCTAssertEqual(CmsCssLength.points("50svh", viewport: 390, viewportHeight: 844), 422)
        XCTAssertEqual(CmsCssLength.points("75lvh", viewport: 390, viewportHeight: 800), 600)
        // Without an explicit viewportHeight, falls back to viewport * 2.
        XCTAssertEqual(CmsCssLength.points("100dvh", viewport: 390), 780)
    }

    func testDarkTopBackgroundDetectionForStatusBarContrast() {
        let lightTheme = CmsPortalTheme(config: nil, effectiveDark: false)
        XCTAssertTrue(CmsCssBackground.isDarkTop(pageFill: "#24386b", topBleedBackground: nil, theme: lightTheme))
        XCTAssertFalse(CmsCssBackground.isDarkTop(pageFill: "#f7f3ec", topBleedBackground: nil, theme: lightTheme))
        XCTAssertTrue(CmsCssBackground.isDarkTop(
            pageFill: nil,
            topBleedBackground: "linear-gradient(rgba(13,20,40,0.58) 0%, rgba(13,20,40,0.22) 32%, rgba(13,20,40,0.82) 100%), url('https://example.com/hero.jpg') center / cover no-repeat",
            theme: lightTheme
        ))
        // Nearly transparent top scrim over a bright photo stays light-top.
        XCTAssertFalse(CmsCssBackground.isDarkTop(
            pageFill: nil,
            topBleedBackground: "linear-gradient(rgba(13,20,40,0.05) 0%, rgba(13,20,40,0.72) 100%), url('https://example.com/hero.jpg') center / cover no-repeat",
            theme: lightTheme
        ))
        XCTAssertFalse(CmsCssBackground.isDarkTop(pageFill: nil, topBleedBackground: nil, theme: lightTheme))
    }
}
