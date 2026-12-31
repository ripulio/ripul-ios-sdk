import XCTest
import Combine
@testable import RipulAgentCore
@testable import RipulCmsUI

/// The Calendar Strip's paging rules (CmsCalendarPaging): which week or month
/// each of the pager's three pages shows, what a scroll at rest means, and the
/// rotation that keeps the page on screen in its own view.
final class CmsCalendarPagingTests: XCTestCase {
    typealias P = CmsCalendarPaging

    func testFixedGridRedistributesWeeksWithoutChangingHeight() throws {
        let grid = try XCTUnwrap(P.FixedGrid(height: 314, inset: 4, minimumRow: 50.5))
        for weeks in 4...6 {
            XCTAssertEqual(grid.step(weeks) * CGFloat(weeks) + 8, 314, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(grid.step(weeks), 50.5)
        }
        XCTAssertNil(P.FixedGrid(height: nil, inset: 4, minimumRow: 50))
        XCTAssertNil(P.FixedGrid(height: .infinity, inset: 4, minimumRow: 50))
        XCTAssertEqual(P.FixedGrid(height: 220, inset: 4, minimumRow: 50)?.step(6), 49, "a point closer than they stand by themselves, and no more")
        XCTAssertEqual(P.FixedGrid(height: 296, inset: 0, minimumRow: 50)?.height, 296)
    }

    func testDayPanelPreservesTheTappedWeekWithAndWithoutAHostedPager() {
        let grid = CGRect(x: 12, y: 175, width: 366, height: 314)
        let safeArea = CGRect(x: 0, y: 47, width: 390, height: 763)
        for row in [1, 4] {
            let local = CGRect(x: 106, y: CGFloat(row) * 61 + 4, width: 47, height: 61)
            let hosted = CmsCalendarDayDetails.panelAnchor(cell: local, pager: grid, gridOrigin: .zero)
            let plain = CmsCalendarDayDetails.panelAnchor(cell: local, pager: nil, gridOrigin: grid.origin)
            XCTAssertEqual(hosted, plain)
            XCTAssertEqual(hosted.minX, 118)
            let source = hosted.offsetBy(dx: 0, dy: -safeArea.minY)
            let panel = CmsCalendarDayDetails.panelFrame(cell: source, available: safeArea.size)
            XCTAssertEqual(panel.minY + safeArea.minY, row == 1 ? 309 : 492)
        }
    }

    func testDayPanelCentresBelowTheCellOrFlipsAbove() {
        let size = CGSize(width: 390, height: 760)
        let cell = CGRect(x: 230, y: 175, width: 47, height: 60)
        let below = CmsCalendarDayDetails.panelFrame(cell: cell, available: size)
        XCTAssertEqual(below.midX, 195)
        XCTAssertEqual(below.width, 358)
        XCTAssertEqual(below.minY, cell.maxY + 8)
        let last = cell.offsetBy(dx: 0, dy: 450)
        XCTAssertEqual(CmsCalendarDayDetails.panelFrame(cell: last, available: size).maxY, last.minY - 8)
    }

    private let cal: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        return cal
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testThreePagesAreTheMonthBeforeTheMonthAndTheMonthAfter() {
        let anchor = date(2026, 10, 30)
        let keys = (-1...1).map { P.pageKey(P.pageDate(anchor, offset: $0, months: true, calendar: cal), months: true, calendar: cal) }
        XCTAssertEqual(keys, ["m2026-9", "m2026-10", "m2026-11"])
        // Across a year.
        let january = date(2027, 1, 31)
        XCTAssertEqual(P.pageKey(P.pageDate(january, offset: -1, months: true, calendar: cal), months: true, calendar: cal), "m2026-12")
    }

    func testThreePagesAreTheWeekBeforeTheWeekAndTheWeekAfter() {
        let anchor = date(2026, 10, 30)
        let dates = (-1...1).map { P.pageDate(anchor, offset: $0, months: false, calendar: cal) }
        XCTAssertEqual(dates.map { cal.component(.day, from: $0) }, [23, 30, 6])
        let keys = dates.map { P.pageKey($0, months: false, calendar: cal) }
        XCTAssertEqual(Set(keys).count, 3)
        // Every day of a week has its week's key (Monday to Sunday here).
        XCTAssertEqual(P.pageKey(date(2026, 10, 26), months: false, calendar: cal), keys[1])
        XCTAssertEqual(P.pageKey(date(2026, 11, 1), months: false, calendar: cal), keys[1])
        XCTAssertNotEqual(P.pageKey(date(2026, 11, 2), months: false, calendar: cal), keys[1])
    }

    func testOffsetZeroIsTheAnchorItself() {
        let anchor = date(2026, 10, 30)
        XCTAssertEqual(P.pageDate(anchor, offset: 0, months: true, calendar: cal), anchor)
    }

    func testTheStepOfAScrollAtRest() {
        let w: CGFloat = 378
        XCTAssertEqual(P.settledStep(offsetX: w, width: w), 0)
        XCTAssertEqual(P.settledStep(offsetX: 0, width: w), -1)
        XCTAssertEqual(P.settledStep(offsetX: 2 * w, width: w), 1)
        // Paging rests on a page; a fraction rounds to the nearest and never past a neighbour.
        XCTAssertEqual(P.settledStep(offsetX: 1.6 * w, width: w), 1)
        XCTAssertEqual(P.settledStep(offsetX: 0.4 * w, width: w), -1)
        XCTAssertEqual(P.settledStep(offsetX: 3 * w, width: w), 1)
        XCTAssertEqual(P.settledStep(offsetX: -w, width: w), -1)
        // No width yet: nothing happened.
        XCTAssertEqual(P.settledStep(offsetX: 100, width: 0), 0)
        XCTAssertEqual(P.settledStep(offsetX: .nan, width: w), 0)
    }

    func testTheHeightFollowsTheScrollTowardsANeighbourOfOtherRows() {
        let step: CGFloat = 44
        // October (5) shown, September (5) before, November (6) after.
        let rows = [5, 5, 6]
        XCTAssertEqual(P.growth(progress: 0, rows: rows, rowStep: step), 0)
        XCTAssertEqual(P.growth(progress: 0.5, rows: rows, rowStep: step), 22)
        XCTAssertEqual(P.growth(progress: 1, rows: rows, rowStep: step), 44)
        // Towards September: as many rows, no change.
        XCTAssertEqual(P.growth(progress: -0.7, rows: rows, rowStep: step), 0)
        // February 2027 (4) shown: towards March (5) a row, back from it none.
        XCTAssertEqual(P.growth(progress: 0.25, rows: [5, 4, 5], rowStep: step), 11)
        XCTAssertEqual(P.growth(progress: -0.25, rows: [5, 4, 5], rowStep: step), 11)
        // November (6) shown, towards October (5): shrinks.
        XCTAssertEqual(P.growth(progress: -0.5, rows: [5, 6, 5], rowStep: step), -22)
        // A rubber band past the neighbour stops at its height; nothing measured, nothing grows.
        XCTAssertEqual(P.growth(progress: 1.4, rows: rows, rowStep: step), 44)
        XCTAssertEqual(P.growth(progress: 0.5, rows: rows, rowStep: 0), 0)
        XCTAssertEqual(P.growth(progress: .nan, rows: rows, rowStep: step), 0)
        // Weeks: one row each, never grows.
        XCTAssertEqual(P.growth(progress: 0.8, rows: [1, 1, 1], rowStep: step), 0)
    }

    func testGrowthPublishesWholePixels() {
        let growth = CmsCalendarGrowth()
        var published = 0
        let watch = growth.objectWillChange.sink { published += 1 }
        growth.follow(0.1, scale: 3)
        XCTAssertEqual(growth.extra, 0)
        XCTAssertEqual(published, 0)
        growth.follow(0.2, scale: 3)
        XCTAssertEqual(growth.extra, 1.0 / 3, accuracy: 0.0001)
        growth.follow(0.3, scale: 3)
        XCTAssertEqual(published, 1)
        growth.follow(0, scale: 3)
        XCTAssertEqual(growth.extra, 0)
        XCTAssertEqual(published, 2)
        watch.cancel()
    }

    func testRotationKeepsThePageShownInItsOwnView() {
        let hosts = ["before", "shown", "after"]
        // Swiped on to the page after: that view moves to the middle, keeping what it
        // draws, and the old page before comes round to be drawn as the new page after.
        XCTAssertEqual(P.rotated(hosts, step: 1), ["shown", "after", "before"])
        XCTAssertEqual(P.rotated(hosts, step: -1), ["after", "before", "shown"])
        XCTAssertEqual(P.rotated(hosts, step: 0), hosts)
        for step in [-1, 1] {
            XCTAssertEqual(P.rotated(hosts, step: step)[1], hosts[1 + step])
        }
    }

    func testBoundedPagingStepsAndRubberBandInsets() {
        XCTAssertEqual(P.boundedStep(-1, canBack: false, canForward: true), 0)
        XCTAssertEqual(P.boundedStep(1, canBack: false, canForward: true), 1)
        XCTAssertEqual(P.boundedStep(1, canBack: true, canForward: false), 0)
        XCTAssertEqual(P.boundedStep(-1, canBack: true, canForward: false), -1)
        XCTAssertEqual(P.boundedStep(3, canBack: true, canForward: true), 1)

        let leftBlocked = P.boundaryHorizontalInsets(width: 360, canBack: false, canForward: true)
        XCTAssertEqual(leftBlocked.left, -360)
        XCTAssertEqual(leftBlocked.right, 0)

        let rightBlocked = P.boundaryHorizontalInsets(width: 360, canBack: true, canForward: false)
        XCTAssertEqual(rightBlocked.left, 0)
        XCTAssertEqual(rightBlocked.right, -360)

        let open = P.boundaryHorizontalInsets(width: 360, canBack: true, canForward: true)
        XCTAssertEqual(open.left, 0)
        XCTAssertEqual(open.right, 0)
    }
}
