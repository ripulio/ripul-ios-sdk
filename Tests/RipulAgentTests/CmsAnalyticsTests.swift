import XCTest
@testable import RipulCmsCore
@testable import RipulCmsUI

@MainActor
final class CmsAnalyticsTests: XCTestCase {
    private final class MockProvider: CmsAnalyticsProvider {
        let kind: String
        var configuredWith: [String: CmsJSON]?
        var identified: [(userId: String, traits: [String: Any])] = []
        var tracked: [(event: String, properties: [String: Any])] = []
        var screens: [(name: String, properties: [String: Any])] = []
        var resetCount = 0
        var triggerAttribution: (@MainActor (CmsAttributionData) -> Void)?
        var attributionId: String?

        init(kind: String, attributionId: String? = nil) {
            self.kind = kind
            self.attributionId = attributionId
        }

        func configure(settings: [String: CmsJSON], onAttribution: @escaping @MainActor (CmsAttributionData) -> Void) {
            configuredWith = settings
            triggerAttribution = onAttribution
        }

        func identify(userId: String, traits: [String: Any]) {
            identified.append((userId, traits))
        }

        func track(event: String, properties: [String: Any]) {
            tracked.append((event, properties))
        }

        func screen(name: String, properties: [String: Any]) {
            screens.append((name, properties))
        }

        func reset() {
            resetCount += 1
        }
    }

    override func tearDown() {
        CmsAnalytics.clearReferralCode()
        CmsAnalytics.clearIntentMarker("employer_invite")
        CmsAnalytics.shared.apply(nil, bundle: nil)
        super.tearDown()
    }

    func testBundleScopedActivationAndPublicFieldCompliance() throws {
        let raw: [String: Any] = [
            "apps": [
                [
                    "bundle": "com.example.live",
                    "providers": [
                        "firebase": ["appId": "1:123:ios:abc", "senderId": "123", "projectId": "demo-proj", "webKey": "AIzaSyTestKey123456789012345678901234567"],
                        "appsflyer": ["devKey": "af_dev", "appleAppId": "123456789", "oneLinkId": "a1b2"],
                        "facebook": ["appId": "416539", "clientKey": "client_public_key", "displayName": "demo"],
                        "customerio": ["siteId": "site_1", "writeKey": "cio_write", "region": "us"],
                        "plotline": ["writeKey": "pl_write"],
                    ],
                ],
            ],
            "identity": [
                "query": "me_profile",
                "userIdColumn": "id",
                "traits": [
                    ["name": "email", "column": "email", "provider": "customerio"],
                    ["name": "Gender", "column": "gender", "provider": "firebase"],
                ],
            ],
            "screens": [
                "home": ["screenName": "Home", "event": "homepage_load", "providerEvents": ["firebase": "home_page"]],
            ],
            "mutations": [
                "wac_in": ["event": "wac_in", "providerEvents": ["facebook": "D02_user_track_hours_wac_in"]],
            ],
            "attribution": [
                "referralKeys": ["deep_link_sub2", "uid", "af_sub1"],
                "intentMarkers": [["keys": ["deep_link_value", "campaign"], "value": "connectemployer", "name": "employer_invite"]],
                "installEvent": "install_ios_app",
                "mediaSourceEvent": "install_source",
                "referLinkEvent": "referLink",
            ],
        ]
        // Every key in portalConfig.analytics must pass CmsPublicField validation.
        XCTAssertTrue(CmsPublicField.validates(["portalConfig": ["analytics": raw]]))

        let data = try JSONSerialization.data(withJSONObject: raw)
        let json = try JSONDecoder().decode(CmsJSON.self, from: data)
        let config = try XCTUnwrap(CmsSiteAnalytics(json))

        let fb = MockProvider(kind: "facebook")
        let af = MockProvider(kind: "appsflyer", attributionId: "af-uid-42")
        let fi = MockProvider(kind: "firebase")
        CmsAnalytics.start(providers: [fb, af, fi])

        // Non-matching bundle activates zero providers.
        CmsAnalytics.shared.apply(config, bundle: "com.example.dev")
        XCTAssertNil(fb.configuredWith)
        XCTAssertNil(af.configuredWith)

        // Matching bundle activates all matching providers.
        CmsAnalytics.shared.apply(config, bundle: "com.example.live")
        XCTAssertNotNil(fb.configuredWith)
        XCTAssertNotNil(af.configuredWith)
        XCTAssertEqual(CmsAnalytics.attributionId, "af-uid-42")

        // Page event routes per-provider overrides.
        CmsAnalytics.shared.pageOpened("home")
        XCTAssertEqual(fi.screens.last?.name, "Home")
        XCTAssertEqual(fi.tracked.last?.event, "home_page")
        XCTAssertEqual(fb.tracked.last?.event, "homepage_load")

        // Mutation event routes per-provider overrides.
        CmsAnalytics.shared.mutationFinished(slug: "wac_in", succeeded: true, params: nil)
        XCTAssertEqual(fi.tracked.last?.event, "wac_in")
        XCTAssertEqual(fb.tracked.last?.event, "D02_user_track_hours_wac_in")

        // Attribution extracts referral code and intent markers.
        af.triggerAttribution?(CmsAttributionData(
            isFirstLaunch: true,
            isNonOrganic: true,
            mediaSource: "tiktok",
            shortlink: "https://wac.onelink.me/xyz",
            conversionInfo: ["deep_link_sub2": "FRIEND99", "campaign": "ConnectEmployer"]
        ))
        XCTAssertEqual(CmsAnalytics.referralCode, "FRIEND99")
        XCTAssertTrue(CmsAnalytics.intentMarkers.contains("employer_invite"))
        XCTAssertTrue(fi.tracked.contains { $0.event == "install_ios_app" })
        XCTAssertTrue(fi.tracked.contains { $0.event == "install_source" })
        XCTAssertTrue(fi.tracked.contains { $0.event == "referLink" })

        // Identify deduplicates identical calls and resets cleanly on sign-out.
        let resolved = try XCTUnwrap(config.resolvedIdentity(from: [
            "id": .number(77),
            "email": .string("test@example.com"),
            "gender": .string("female"),
        ]))
        CmsAnalytics.shared.identify(userId: resolved.userId, sharedTraits: resolved.shared, byProvider: resolved.byProvider)
        CmsAnalytics.shared.identify(userId: resolved.userId, sharedTraits: resolved.shared, byProvider: resolved.byProvider)
        XCTAssertEqual(fi.identified.count, 1)
        XCTAssertEqual(fi.identified[0].traits["Gender"] as? String, "female")

        CmsAnalytics.signedOut()
        XCTAssertEqual(fi.resetCount, 1)
        XCTAssertEqual(af.resetCount, 1)
    }
}
