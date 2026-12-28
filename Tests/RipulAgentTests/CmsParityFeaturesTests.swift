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
}
