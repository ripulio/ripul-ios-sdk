import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI

/// A site's own apps and which are too old for it (`portalConfig.apps`), against the table the web and Android
/// share: `cmsSiteApps.cases.json` (cmsSiteApps.test.ts, CmsSiteAppsTest.kt).
final class CmsSiteAppsTests: XCTestCase {
    private func json(_ any: Any?) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any ?? NSNull(), options: .fragmentsAllowed))
    }

    func testEveryRendererAgreesOnWhichAppsAreTheSitesAndWhichAreTooOld() throws {
        let cases = try XCTUnwrap(RepositoryFixtures.sharedTable("cmsSiteApps.cases.json", from: #filePath)["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 15)
        for c in cases {
            let name = c["name"] as? String ?? ""
            let r = try XCTUnwrap(c["running"] as? [String: Any], name)
            let running = CmsSiteApp.Running(platform: try XCTUnwrap(r["platform"] as? String), app: try XCTUnwrap(r["app"] as? String),
                                             version: r["version"] as? String, build: r["build"] as? String)
            let apps = try json(c["apps"])
            XCTAssertEqual(CmsSiteApp.place(apps, running), c["own"] as? Int, name)
            XCTAssertEqual(CmsSiteApp.running(apps, running)?.tooOld ?? false, c["tooOld"] as? Bool, name)
        }
    }

    func testTheWayToTheNewestOneIsAWebAddressOrNothing() throws {
        let running = CmsSiteApp.Running(app: "com.example.app", version: "1.0", build: "1")
        func entry(_ more: [String: String]) throws -> CmsSiteApp? {
            .running(try json([["platform": "ios", "app": "com.example.app"].merging(more) { $1 }]), running)
        }
        XCTAssertEqual(try entry(["store": "https://apps.apple.com/app/id1", "updateMessage": "Reports have moved.", "oldestVersion": "2"]),
                       CmsSiteApp(store: URL(string: "https://apps.apple.com/app/id1"), updateMessage: "Reports have moved.", tooOld: true))
        XCTAssertEqual(try entry(["store": "javascript:alert(1)", "updateMessage": ""]), CmsSiteApp())
    }

    private func site(oldestBuild: String?) throws -> Data {
        var portal: [String: Any] = ["words": ["brandName": "Acme"]]
        if let oldestBuild { portal["apps"] = [["platform": "ios", "app": CmsSiteApp.Running.this.app, "oldestBuild": oldestBuild]] }
        return try JSONSerialization.data(withJSONObject: [
            "cmsDefinitionId": "cms_apps", "portalConfig": portal,
            "cms": ["pages": [["id": "p1", "slug": "home", "title": "Home", "bodyType": "blocks", "body": "", "requiresAuth": false]]]
        ])
    }

    /// The copy an app keeps, for opening before the network answers, says so too.
    func testTheKeptCopyKeepsTheApps() throws {
        let kept = try CmsSiteCache.project(JSONSerialization.jsonObject(with: try site(oldestBuild: "7")), expected: "cms_apps")
        let portal = try XCTUnwrap(CmsPortalConfig.read(from: kept))
        XCTAssertEqual(portal.words?.brandName, "Acme")
        XCTAssertEqual(portal.apps?.arrayValue?.count, 1)
    }

    @MainActor
    func testAnAppThatIsTooOldIsToldAndOneThatIsNotGoesOn() throws {
        let build = try XCTUnwrap(CmsSiteApp.Running.this.build, "the test runner has a build number")
        let config = CmsClientConfig(getToken: { nil }, baseUrl: "https://example.com")
        func loader(_ oldestBuild: String?) throws -> CmsPageLoader {
            CmsPageLoader(ready: try CmsReadySite(config: try site(oldestBuild: oldestBuild), id: "cms_apps", key: "pk_test"), pageSlug: "home", clientConfig: config)
        }
        let another = try loader(nil)
        XCTAssertNil(another.update)
        XCTAssertNil(another.runtime.siteApp)
        let current = try loader(build)
        XCTAssertNil(current.update)
        XCTAssertEqual(current.runtime.siteApp, CmsSiteApp())
        let old = try loader("999999999999999")
        XCTAssertEqual(old.update?.tooOld, true)
        // The site is there behind the page that says so, so one it takes back goes on.
        XCTAssertEqual(old.loadedPage?.slug, "home")
    }

    // MARK: Asking for a review (`askForReview`)

    func testAReviewIsAskedForInTheSitesOwnAppWhenTheMomentIsGood() throws {
        func request(_ setting: [String: Any]?, result: Any? = ["good": true, "fine": "yes"], app: CmsSiteApp? = CmsSiteApp()) throws -> CmsReviewRequest? {
            CmsReviewRequest(try json(setting), result: try json(result), app: app)
        }
        XCTAssertEqual(try request([:])?.afterDays, 7)
        XCTAssertEqual(try request(["afterDays": 30])?.afterDays, 30)
        XCTAssertNotNil(try request(["when": "result.good"]))
        // Another app that shows the site, a moment the server doesn't call good, and a save that asks for nothing.
        XCTAssertNil(try request([:], app: nil))
        for when in ["result.fine", "result.missing", "good"] { XCTAssertNil(try request(["when": when]), when) }
        XCTAssertNil(try request(["when": "result.good"], result: nil))
        XCTAssertNil(try request(nil))
    }

    func testNobodyIsAskedOnTheirFirstDays() throws {
        let request = try XCTUnwrap(CmsReviewRequest(.object([:]), result: nil, app: CmsSiteApp()))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(request.isDue(installed: now.addingTimeInterval(-6.9 * 86_400), now: now))
        XCTAssertTrue(request.isDue(installed: now.addingTimeInterval(-7 * 86_400), now: now))
        XCTAssertFalse(request.isDue(installed: nil, now: now))
    }
}
