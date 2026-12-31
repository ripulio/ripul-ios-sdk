import XCTest
@testable import RipulCmsUI

final class CmsKpiStripSkeletonTests: XCTestCase {

    func testUnresolvedAtTokensDetectedAndEmailsIgnored() {
        XCTAssertTrue(CmsKpiTemplate.hasUnresolvedAtToken("@rw_balances.has_points_sum"))
        XCTAssertTrue(CmsKpiTemplate.hasUnresolvedAtToken("£@rw_balances.worth_pounds_sum"))
        XCTAssertTrue(CmsKpiTemplate.hasUnresolvedAtToken("@bk_list.takings_sum|{£#,##0}"))
        // Plain numbers and ordinary email addresses must NOT trigger skeleton placeholders.
        XCTAssertFalse(CmsKpiTemplate.hasUnresolvedAtToken("156"))
        XCTAssertFalse(CmsKpiTemplate.hasUnresolvedAtToken("£2,256"))
        XCTAssertFalse(CmsKpiTemplate.hasUnresolvedAtToken("escape@sandsendretreats.com"))
        XCTAssertFalse(CmsKpiTemplate.hasUnresolvedAtToken("Contact us at escape@sandsendretreats.com"))
        XCTAssertFalse(CmsKpiTemplate.hasUnresolvedAtToken("\\@literal.token"))
    }

    func testAggregateTokenWaitsUntilResolvedThenStopsWaitingEvenIfEmpty() {
        let raw = "@rw_balances.has_points_sum"
        // Before grid finishes loading, resolveTemplate leaves the literal token → waiting = true (skeleton).
        XCTAssertTrue(CmsKpiTemplate.isWaiting(raw: raw, resolved: raw, source: nil, queryLoading: false))
        XCTAssertTrue(CmsKpiTemplate.isDynamic(raw: raw, source: nil))
        // Once grid publishes its aggregate row, resolveTemplate produces a value (or "" for null) → waiting = false.
        XCTAssertFalse(CmsKpiTemplate.isWaiting(raw: raw, resolved: "14", source: nil, queryLoading: false))
        XCTAssertFalse(CmsKpiTemplate.isWaiting(raw: raw, resolved: "", source: nil, queryLoading: false))
    }

    func testQueryBoundTokenWaitsWhileQueryIsLoading() {
        XCTAssertTrue(CmsKpiTemplate.isWaiting(raw: "{total_bookings}", resolved: "", source: "bk_summary", queryLoading: true))
        XCTAssertFalse(CmsKpiTemplate.isWaiting(raw: "{total_bookings}", resolved: "", source: "bk_summary", queryLoading: false))
        XCTAssertFalse(CmsKpiTemplate.isWaiting(raw: "{total_bookings}", resolved: "42", source: "bk_summary", queryLoading: false))
        // Static value on a query-backed strip never shows a skeleton.
        XCTAssertFalse(CmsKpiTemplate.isWaiting(raw: "15:00", resolved: "15:00", source: "bk_summary", queryLoading: true))
        XCTAssertFalse(CmsKpiTemplate.isDynamic(raw: "15:00", source: "bk_summary"))
    }

    func testSkeletonSampleMatchesCurrencyAndNumberFormats() {
        XCTAssertEqual(CmsKpiTemplate.skeletonSample(format: "£#,##0"), "£1,200")
        XCTAssertEqual(CmsKpiTemplate.skeletonSample(format: "#,##0"), "1,200")
        XCTAssertEqual(CmsKpiTemplate.skeletonSample(format: "0%"), "45%")
        XCTAssertEqual(CmsKpiTemplate.skeletonSample(format: nil), "120")
    }
}
