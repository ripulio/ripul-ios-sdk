import XCTest
@testable import RipulCmsUI

/// Where a field's list of choices opens as a sheet of glass: over its field, and all of it on the screen.
final class CmsChoiceSheetTests: XCTestCase {
    /// An iPhone 13 mini: 375 by 812, with 50 for the clock and 34 for the home indicator.
    private func place(_ field: CGRect, width: CGFloat = 400, height: CGFloat) -> CGRect {
        CmsChoiceSheetPlace.frame(field: field, width: width, height: height, screen: CGSize(width: 375, height: 812), top: 50, bottom: 34)
    }

    func testAShortListHasItsMiddleOnTheFields() {
        let field = CGRect(x: 76, y: 400, width: 260, height: 40)
        XCTAssertEqual(place(field, width: 260, height: 200), CGRect(x: 76, y: 320, width: 260, height: 200))
    }

    func testAListUnderTheClockIsMovedDownToClearIt() {
        let field = CGRect(x: 76, y: 160, width: 260, height: 40)
        XCTAssertEqual(place(field, width: 260, height: 560).minY, 58)
    }

    func testAListAtTheFootIsMovedUpToClearTheHomeIndicator() {
        let field = CGRect(x: 76, y: 700, width: 260, height: 40)
        XCTAssertEqual(place(field, width: 260, height: 300).maxY, 770)
    }

    func testALongListIsAsTallAsTheScreenHasRoomFor() {
        let frame = place(CGRect(x: 76, y: 160, width: 260, height: 40), height: 1200)
        XCTAssertEqual(frame, CGRect(x: 24, y: 58, width: 343, height: 712))
    }

    /// One wider than what is right of its field starts further left, and a field at the edge keeps the list off it.
    func testItStaysOffTheSides() {
        XCTAssertEqual(place(CGRect(x: 120, y: 300, width: 200, height: 40), width: 320, height: 100).maxX, 367)
        XCTAssertEqual(place(CGRect(x: 0, y: 300, width: 200, height: 40), width: 260, height: 100).minX, 8)
    }
}
