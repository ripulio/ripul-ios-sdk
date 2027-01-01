import SwiftUI
import XCTest
@testable import RipulCmsCore
@testable import RipulCmsUI

@MainActor
final class CmsParityFeaturesTests: XCTestCase {
    func testLocationTrailSummaryPartialTrackingAndUploadSpec() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // 0 points
        let empty = CmsLocationTrailSummary.compute([])
        XCTAssertFalse(empty.hasPoints)
        XCTAssertFalse(empty.partiallyTracked)

        // 1 point -> partially tracked
        let single = CmsLocationTrailSummary.compute([CmsLocationTrailPoint(lat: 51.5, lng: -0.1, timestamp: t0)])
        XCTAssertTrue(single.hasPoints)
        XCTAssertTrue(single.partiallyTracked)

        // 2 points 10 minutes apart -> fully tracked
        let full = CmsLocationTrailSummary.compute([
            CmsLocationTrailPoint(lat: 51.5, lng: -0.1, timestamp: t0),
            CmsLocationTrailPoint(lat: 51.501, lng: -0.1, timestamp: t0.addingTimeInterval(600)),
        ])
        XCTAssertTrue(full.hasPoints)
        XCTAssertFalse(full.partiallyTracked)

        // Gap >= 3600s -> partially tracked
        let gapped = CmsLocationTrailSummary.compute([
            CmsLocationTrailPoint(lat: 51.5, lng: -0.1, timestamp: t0),
            CmsLocationTrailPoint(lat: 51.501, lng: -0.1, timestamp: t0.addingTimeInterval(3600)),
        ])
        XCTAssertTrue(gapped.hasPoints)
        XCTAssertTrue(gapped.partiallyTracked)

        let rawSpec: CmsJSON = .object([
            "query": .string("running_shift"),
            "upload": .object([
                "kind": .string("firestore"),
                "parentCollection": .string("users"),
                "parentIdField": .string("user_id"),
                "collection": .string("track_hours"),
                "idField": .string("track_hour_id"),
                "pointsField": .string("data"),
                "auth": .string("anonymous"),
            ]),
        ])
        let spec = try XCTUnwrap(CmsLocationTrailSpec(rawSpec))
        XCTAssertEqual(spec.upload?.kind, "firestore")
        XCTAssertEqual(spec.upload?.collection, "track_hours")
        XCTAssertEqual(spec.upload?.auth, "anonymous")
    }

    func testFormRequireAnyAndConfirmOnSubmitDecode() throws {
        let json = """
        {
          "title": "A little more about you",
          "sections": [{"items": ["notify_by_email", "s_emp", "s_stu"]}],
          "requireAny": [{"fields": ["s_emp", "s_stu"], "message": "Select at least 1 box"}],
          "confirmOnSubmit": [{
            "field": "notify_by_email",
            "equals": false,
            "message": "Are you sure you want to continue?",
            "confirmLabel": "Ok, take my email",
            "cancelLabel": "Continue",
            "onConfirmSet": {"notify_by_email": true}
          }]
        }
        """
        let form = try JSONDecoder().decode(CmsFormDef.self, from: Data(json.utf8))
        XCTAssertEqual(form.requireAny?.count, 1)
        XCTAssertEqual(form.requireAny?.first?.message, "Select at least 1 box")
        XCTAssertEqual(form.confirmOnSubmit?.count, 1)
        XCTAssertEqual(form.confirmOnSubmit?.first?.confirmLabel, "Ok, take my email")
        XCTAssertEqual(form.confirmOnSubmit?.first?.onConfirmSet?["notify_by_email"], .bool(true))
    }

    func testLocalImageStorePreferenceSuppression() {
        let key = "test.jobIcons.companyLogos.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }

        CmsLocalImageStore.shared.bindSourceSuppression(source: "test_brand_logos", preferenceKey: key, defaultValue: true)
        XCTAssertFalse(CmsLocalImageStore.shared.isSourceSuppressed("test_brand_logos"))

        CmsLocalImageStore.shared.setPreference(false, forKey: key)
        XCTAssertTrue(CmsLocalImageStore.shared.isSourceSuppressed("test_brand_logos"))

        CmsLocalImageStore.shared.setPreference(true, forKey: key)
        XCTAssertFalse(CmsLocalImageStore.shared.isSourceSuppressed("test_brand_logos"))
    }

    func testLocalImageURLAcceptedInImageCandidates() {
        let row: [String: CmsJSON] = [
            "local_icon": .string("cms-local-image://JobIcons/543480"),
            "company": .string("Costa"),
        ]
        let chain: [CmsCalendarDecorations.ImageEntry] = [
            .init(column: "local_icon", source: nil),
            .init(column: "company", source: "brand_logos"),
        ]
        let candidates = CmsCalendarDecorations.imageCandidates(row, chain)
        XCTAssertEqual(candidates, [
            .url("cms-local-image://JobIcons/543480"),
            .source("brand_logos", value: "Costa"),
        ])

        let media = CmsCards.mediaCandidates("cms-local-image://JobIcons/543480", chain: [], row: row) { _ in
            CmsColumnPresentation(key: "local_icon", json: [:])
        }
        XCTAssertEqual(media, [.url("cms-local-image://JobIcons/543480")])

        let col = CmsColumnPresentation(key: "local_icon", json: ["image": .object([:])])
        XCTAssertEqual(col.pictureCandidates(row), [.url("cms-local-image://JobIcons/543480")])
    }

    func testLocationTrailSinkDefaultFetchAndCustomFetch() async throws {
        @MainActor final class UploadOnlySink: CmsLocationTrailSink {
            let kind = "memory"
            func upload(recordKey: String, account: String, points: [CmsLocationTrailPoint],
                        config: CmsLocationTrailUploadConfig, serviceSettings: [String: String]) async throws {}
        }
        let config = try XCTUnwrap(CmsLocationTrailUploadConfig(.object(["kind": .string("memory")])))
        let empty = try await UploadOnlySink().fetch(recordKey: "123", account: "42", config: config, serviceSettings: [:])
        XCTAssertTrue(empty.isEmpty)

        @MainActor final class RoundTripSink: CmsLocationTrailSink {
            let kind = "memory"
            var stored: [String: [CmsLocationTrailPoint]] = [:]
            func upload(recordKey: String, account: String, points: [CmsLocationTrailPoint],
                        config: CmsLocationTrailUploadConfig, serviceSettings: [String: String]) async throws {
                stored["\(account)/\(recordKey)"] = points
            }
            func fetch(recordKey: String, account: String,
                       config: CmsLocationTrailUploadConfig, serviceSettings: [String: String]) async throws -> [CmsLocationTrailPoint] {
                stored["\(account)/\(recordKey)"] ?? []
            }
        }
        let sink = RoundTripSink()
        let pts = [
            CmsLocationTrailPoint(lat: 51.5074, lng: -0.1278, timestamp: Date(timeIntervalSince1970: 1_700_000_000)),
            CmsLocationTrailPoint(lat: 51.5082, lng: -0.1265, timestamp: Date(timeIntervalSince1970: 1_700_000_600)),
        ]
        try await sink.upload(recordKey: "77", account: "489495", points: pts, config: config, serviceSettings: [:])
        let fetched = try await sink.fetch(recordKey: "77", account: "489495", config: config, serviceSettings: [:])
        XCTAssertEqual(fetched, pts)
    }

    func testRichListGridEffectiveColumnsForAccessibilityDynamicType() {
        // Standard sizes preserve the requested column count verbatim.
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 3, dynamicTypeSize: .large), 3)
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 3, dynamicTypeSize: .xxxLarge), 3)
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 2, dynamicTypeSize: .medium), 2)

        // AX1–AX2 step 3+ columns down to 2 so tiles stay readable.
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 3, dynamicTypeSize: .accessibility1), 2)
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 3, dynamicTypeSize: .accessibility2), 2)
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 1, dynamicTypeSize: .accessibility1), 1)

        // AX3–AX5 stack to a single column so brand titles never wrap mid-word.
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 3, dynamicTypeSize: .accessibility3), 1)
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 3, dynamicTypeSize: .accessibility5), 1)
        XCTAssertEqual(CmsRichListSpec.Grid.effectiveColumns(requested: 2, dynamicTypeSize: .accessibility3), 1)
    }

    func testPublicAssetsPrefixRegistration() {
        defer { CmsPublicAssets.resetForTesting() }
        let gcsImage = URL(string: "https://storage.googleapis.com/wac-app-assets/assets/cms_abc/asset_123.png")!
        XCTAssertFalse(CmsImageCache.isPublicAsset(gcsImage))

        CmsPublicAssets.register(prefix: URL(string: "https://storage.googleapis.com/wac-app-assets/assets")!)
        XCTAssertTrue(CmsImageCache.isPublicAsset(gcsImage))
        // Reject query strings, non-image extensions, and other buckets.
        XCTAssertFalse(CmsImageCache.isPublicAsset(URL(string: "https://storage.googleapis.com/wac-app-assets/assets/cms_abc/asset_123.png?token=1")!))
        XCTAssertFalse(CmsImageCache.isPublicAsset(URL(string: "https://storage.googleapis.com/wac-app-assets/cms/layout.json")!))
        XCTAssertFalse(CmsImageCache.isPublicAsset(URL(string: "https://storage.googleapis.com/other-bucket/assets/a.png")!))
        XCTAssertFalse(CmsImageCache.isPublicAsset(URL(string: "http://storage.googleapis.com/wac-app-assets/assets/a.png")!))
    }

    func testStaticDefinitionURLFetchAndETag304() async throws {
        final class StaticStubProtocol: URLProtocol, @unchecked Sendable {
            static let lock = NSLock()
            static var calls: [(method: String, ifNoneMatch: String?)] = []
            static var payload = Data()
            static var etag = "\"CKi+abc/123==\""

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func stopLoading() {}
            override func startLoading() {
                let url = request.url!
                let ifNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
                let method = request.httpMethod ?? "GET"
                let (data, tag) = Self.lock.withLock { () -> (Data, String) in
                    Self.calls.append((method, ifNoneMatch))
                    return (Self.payload, Self.etag)
                }
                if ifNoneMatch == tag {
                    let resp = HTTPURLResponse(url: url, statusCode: 304, httpVersion: nil, headerFields: ["ETag": tag])!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocolDidFinishLoading(self)
                    return
                }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json", "ETag": tag])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cms-static-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StaticStubProtocol.self]
        let session = URLSession(configuration: config)
        let cache = CmsSiteCache(transport: session, directory: dir)

        let body: [String: Any] = [
            "cmsDefinitionId": "cms_static_test",
            "cms": [
                "pages": [["id": "p1", "slug": "home", "title": "Home", "blocks": []]],
                "landingPageId": "p1",
            ],
        ]
        StaticStubProtocol.lock.withLock {
            StaticStubProtocol.calls = []
            StaticStubProtocol.payload = try! JSONSerialization.data(withJSONObject: body)
        }

        let url = URL(string: "https://storage.googleapis.com/wac-app-assets/cms/layout.json")!
        let site = CmsPublicSite(origin: "https://wac-next.app", cmsId: "cms_static_test", definitionURL: url)

        let first = try await cache.latest(for: site)
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: first) as? [String: Any])
        XCTAssertEqual(decoded["cmsDefinitionId"] as? String, "cms_static_test")

        let second = try await cache.latest(for: site)
        XCTAssertEqual(second, first)

        let calls = StaticStubProtocol.lock.withLock { StaticStubProtocol.calls }
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].method, "GET")
        XCTAssertNil(calls[0].ifNoneMatch)
        XCTAssertEqual(calls[1].method, "GET")
        XCTAssertEqual(calls[1].ifNoneMatch, "\"CKi+abc/123==\"")
    }

    func testCustomImageSourceResolverRegistration() async {
        let source = "test_brand_logos_\(UUID().uuidString)"
        defer { CmsImageSources.unregister(source: source) }

        XCTAssertNil(CmsImageSources.resolver(for: source))
        CmsImageSources.register(source: source) { value, size in
            guard value == "Tesco", size > 0 else { return nil }
            return Data([0x89, 0x50, 0x4E, 0x47])
        }
        let resolver = CmsImageSources.resolver(for: source)
        XCTAssertNotNil(resolver)
        let hit = await resolver?("Tesco", 100)
        XCTAssertEqual(hit, Data([0x89, 0x50, 0x4E, 0x47]))
        let miss = await resolver?("Unknown", 100)
        XCTAssertNil(miss)
    }

    func testCardsSharedSurfaceCarouselAndEqualStyledButtons() {
        let props = CmsCardsProps([
            "carousel": .object([
                "indicator": .string("both"),
                "height": .string("card"),
                "sharedSurface": .bool(true),
            ]),
            "items": .array([]),
        ])
        XCTAssertTrue(props.carousel.sharedSurface)

        let insideProps = CmsCardsProps([
            "carousel": .object(["indicatorPlacement": .string("inside")]),
            "items": .array([]),
        ])
        XCTAssertTrue(insideProps.carousel.sharedSurface)

        let button = CmsCardButton(.object([
            "label": .string("Yes, it matched"),
            "look": .string("outlined"),
            "color": .string("accent"),
            "textColor": .string("text"),
            "run": .string("answer_payday"),
        ]))
        XCTAssertEqual(button?.color, "accent")
        XCTAssertEqual(button?.textColor, "text")

        let parts = CmsCardParts([
            "title": .string("How did payday go for…"),
            "buttonLayout": .string("equal"),
        ])
        XCTAssertEqual(parts.buttonLayout, .equal)
    }

    func testCardsAnimatedCarouselInitialColumnAndFromColumn() {
        // animateHeight defaults to true, stopPerCard defaults to false, and both are configurable.
        let defaultProps = CmsCardsProps(["items": .array([])])
        XCTAssertTrue(defaultProps.carousel.animateHeight)
        XCTAssertFalse(defaultProps.carousel.stopPerCard)

        let optOutProps = CmsCardsProps([
            "carousel": .object([
                "animateHeight": .bool(false),
                "initialColumn": .string("is_current"),
                "stopPerCard": .bool(true),
            ]),
            "items": .array([]),
        ])
        XCTAssertFalse(optOutProps.carousel.animateHeight)
        XCTAssertEqual(optOutProps.carousel.initialColumn, "is_current")
        XCTAssertTrue(optOutProps.carousel.stopPerCard)

        // Per-group carousel inherits unspecified options from block carousel.
        let parent = CmsCardsProps.Carousel(indicator: "both", sharedSurface: true, animateHeight: true, stopPerCard: true)
        let merged = CmsCardsProps.Carousel(["indicator": .string("dots"), "initialColumn": .string("is_current")], fallback: parent)
        XCTAssertEqual(merged.indicator, "dots")
        XCTAssertTrue(merged.sharedSurface)
        XCTAssertTrue(merged.animateHeight)
        XCTAssertTrue(merged.stopPerCard)
        XCTAssertEqual(merged.initialColumn, "is_current")
        XCTAssertFalse(merged.hasSmallDots)
        XCTAssertTrue(CmsCardsProps.Carousel(["loop": .bool(true)], fallback: .init(["dots": .string("small")])).hasSmallDots)

        // fromColumn expands a nested array-of-objects column from a summary row into cards, and initialCardID picks the truthy middle row.
        let rowsSpec = CmsCardsProps([
            "items": .array([
                .object([
                    "rows": .object([
                        "query": .string("home_records"),
                        "fromColumn": .string("records_months"),
                        "key": .string("month_key"),
                        "group": .object([
                            "display": .string("carousel"),
                            "carousel": .object(["indicator": .string("dots"), "initialColumn": .string("is_current")]),
                        ]),
                        "card": .object(["title": .string("Records")]),
                    ]),
                ]),
            ]),
        ])
        let summaryRows: [[String: CmsJSON]] = [[
            "records_months": .array([
                .object(["month_key": .string("prev"), "is_current": .bool(false)]),
                .object(["month_key": .string("current"), "is_current": .bool(true)]),
                .object(["month_key": .string("next"), "is_current": .bool(false)]),
            ]),
        ]]
        let places = CmsCards.places(items: rowsSpec.items, rows: { $0 == "home_records" ? summaryRows : nil },
                                     visible: { _ in true }, header: { _, _, _ in nil })
        XCTAssertEqual(places.count, 1)
        if case .group(_, _, let display, let cards, let carouselOverride) = places[0] {
            XCTAssertEqual(display, "carousel")
            XCTAssertEqual(cards.map(\.rowKey), ["prev", "current", "next"])
            let resolved = carouselOverride.map { CmsCardsProps.Carousel($0, fallback: parent) } ?? parent
            XCTAssertEqual(resolved.indicator, "dots")
            XCTAssertEqual(CmsCardsProps.Carousel.initialCardID(in: cards, column: resolved.initialColumn), "row:0:current")
        } else {
            XCTFail("expected carousel group from fromColumn")
        }

        // Continuous drag height interpolation between slides.
        let ids = ["a", "b", "c"]
        let heights: [String: CGFloat] = ["a": 200, "b": 160, "c": 120]
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: 0.0, ids: ids, heights: heights, fallback: nil), 200)
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: 0.5, ids: ids, heights: heights, fallback: nil), 180)
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: 1.0, ids: ids, heights: heights, fallback: nil), 160)
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: 1.25, ids: ids, heights: heights, fallback: nil), 150)
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: 2.0, ids: ids, heights: heights, fallback: nil), 120)
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: -0.5, ids: ids, heights: heights, fallback: nil), 200)
        XCTAssertEqual(CmsPagedCarousel<EmptyView>.interpolatedHeight(progress: 3.0, ids: ids, heights: heights, fallback: nil), 120)
    }
}
