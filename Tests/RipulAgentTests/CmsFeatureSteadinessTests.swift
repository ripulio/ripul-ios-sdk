import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

final class CmsFeatureSteadinessTests: XCTestCase {
    private let home = CGPoint(x: 201, y: 822)

    func testWideLabelKeepsTheRealCentreButtonWithoutAccessibilityLabels() {
        // Five buttons on a 390 pt iPhone, the fourth with a label wider than its share.
        let row: [CmsFeatureTabRow.Button] = [
            (65, 80, 1), (125, 80, 1), (185, 80, 1), (251.5, 93, 1), (321.5, 87, 1)
        ]
        let indices = CmsFeatureTabRow.indices(row, tabCount: 5)
        XCTAssertEqual(indices.map { row[$0].position }, [65, 125, 185, 251.5, 321.5])
    }

    func testCompactAndLensCopiesStayOutOfTheFullRow() {
        let row: [CmsFeatureTabRow.Button] = [
            (70, 85, 0.2), (140, 85, 1), (280, 104, 1), (350, 85, 1),
            (210, 85, 1), (71, 85, 1), (30, 48, 1)
        ]
        XCTAssertEqual(CmsFeatureTabRow.indices(row, tabCount: 5), [5, 1, 4, 2, 3])
    }

    func testARealGapRetainsTheNeighbourFallbackEvenWithAnUnrelatedWideControl() {
        let row: [CmsFeatureTabRow.Button] = [(65, 80, 1), (125, 80, 1), (245, 80, 1), (305, 80, 1)]
        XCTAssertEqual(CmsFeatureTabRow.indices(row, tabCount: 5), [0, 1, 2, 3])
        XCTAssertEqual(CmsFeatureTabRow.indices(row + [(86, 145, 1)], tabCount: 5), [0, 1, 2, 3])
        XCTAssertEqual(CmsFeatureTabRow.indices([], tabCount: 5), [])
    }

    /// As UIKit had them on an iPhone 17 Pro (iOS 27.2): a page with two carousels, come back to. Each button is there twice.
    func testAPagesOwnDotsArentTheBarsButtons() {
        let bar = CGRect(x: 0, y: 791, width: 402, height: 83)
        let buttons = [(25.0, 82.2), (87.2, 82.2), (149.4, 82.2), (211.5, 96.0), (287.5, 89.5)].map { CGRect(x: $0.0, y: 795, width: $0.1, height: 54) }
        let dots = [CGRect(x: 173.3, y: 651, width: 55.3, height: 25.7), CGRect(x: 164.7, y: 972, width: 73, height: 25.7)]
        func slots(_ frames: [CGRect]) -> [CGFloat] {
            let (members, vertical) = CmsFeatureTabRow.row(frames, bar: bar)
            XCTAssertFalse(vertical, "it runs across")
            let row: [CmsFeatureTabRow.Button] = members.map { (frames[$0].midX, frames[$0].width, 1) }
            return CmsFeatureTabRow.indices(row, tabCount: 5).map { row[$0].position }
        }
        XCTAssertEqual(slots(dots + buttons + buttons), buttons.map(\.midX))
        XCTAssertEqual(slots(buttons + buttons), buttons.map(\.midX))
        // Dots that have scrolled behind the bar are in it, on another line.
        XCTAssertEqual(slots([CGRect(x: 173.3, y: 797, width: 55.3, height: 25.7)] + buttons), buttons.map(\.midX))
        // Most of the buttons aren't there yet: not a strip, and not the dots.
        XCTAssertEqual(slots(dots + buttons.prefix(2)), buttons.prefix(2).map(\.midX))
    }

    /// The iPhone Duo's outer screen: the buttons run down the side, outside the bar.
    func testAStripOutsideTheBarIsFoundByTheLineMostShare() {
        let strip = (0..<5).map { CGRect(x: 330, y: 200 + 70 * CGFloat($0), width: 60, height: 60) }
        let (members, vertical) = CmsFeatureTabRow.row([CGRect(x: 120, y: 640, width: 60, height: 26)] + strip, bar: CGRect(x: 0, y: 800, width: 400, height: 60))
        XCTAssertTrue(vertical)
        XCTAssertEqual(members, [1, 2, 3, 4, 5])
        XCTAssertTrue(CmsFeatureTabRow.row([], bar: .zero).members.isEmpty)
    }

    func testSmallMovesPassAtOnce() {
        var s = CmsFeatureSteadiness()
        XCTAssertTrue(s.next(CGPoint(x: 201, y: 818), shown: home, now: 0).accept)
        XCTAssertTrue(s.next(CGPoint(x: 205, y: 812), shown: CGPoint(x: 201, y: 818), now: 0.016).accept)
    }

    func testATabChangeGlitchIsIgnored() {
        // Measured: x 180 for about 33 ms, then back.
        var s = CmsFeatureSteadiness()
        XCTAssertEqual(s.next(CGPoint(x: 180, y: 822), shown: home, now: 1.000).accept, false)
        XCTAssertEqual(s.next(CGPoint(x: 180, y: 822), shown: home, now: 1.017).accept, false)
        XCTAssertEqual(s.next(CGPoint(x: 180, y: 822), shown: home, now: 1.033).accept, false)
        XCTAssertTrue(s.next(home, shown: home, now: 1.050).accept)
        // And the y one.
        XCTAssertEqual(s.next(CGPoint(x: 201, y: 31), shown: home, now: 2.0).accept, false)
        XCTAssertTrue(s.next(home, shown: home, now: 2.017).accept)
    }

    func testARealJumpIsFollowedOnceItHolds() {
        var s = CmsFeatureSteadiness()
        let rotated = CGPoint(x: 437, y: 380)
        XCTAssertEqual(s.next(rotated, shown: home, now: 0).accept, false)
        XCTAssertEqual(s.next(rotated, shown: home, now: 0.05).waiting, true)
        XCTAssertTrue(s.next(rotated, shown: home, now: 0.09).accept)
    }

    func testAMovingJumpStartsItsHoldAgain() {
        var s = CmsFeatureSteadiness()
        XCTAssertEqual(s.next(CGPoint(x: 100, y: 822), shown: home, now: 0).accept, false)
        XCTAssertEqual(s.next(CGPoint(x: 60, y: 822), shown: home, now: 0.09).accept, false)
        XCTAssertTrue(s.next(CGPoint(x: 60, y: 822), shown: home, now: 0.18).accept)
    }

    func testNothingShownYetIsAccepted() {
        var s = CmsFeatureSteadiness()
        XCTAssertTrue(s.next(home, shown: nil, now: 0).accept)
    }
}
