import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// What iOS itself did, on an iPhone 16 with iOS 27.0 and a closed iPhone Duo with iOS 27.1, read from the views it made
/// (25 December 2026).
final class RipulPhoneStandTests: XCTestCase {
    private let iPhone = RipulPhoneStand.Screen(size: CGSize(width: 393, height: 852), top: 59, bottom: 34)
    private let duo = RipulPhoneStand.Screen(size: CGSize(width: 466, height: 678), bottom: 34, right: 84)

    private func check(_ stand: RipulPhoneStand, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, line: UInt = #line) {
        for (is_, was, name) in [(stand.frame.minX, x, "x"), (stand.frame.minY, y, "y"), (stand.frame.width, width, "width"), (stand.frame.height, height, "height")] {
            XCTAssertEqual(is_, was, accuracy: 1, name, line: line)
        }
    }

    func testASheetStandsAsTallAsItSays() {
        check(.sheet(on: iPhone, height: nil, display: 55), 0, 59, 393, 793)
        check(.sheet(on: iPhone, height: .medium, display: 55), 8, 403.7, 377, 440.3)
        check(.sheet(on: iPhone, height: .points(260), display: 55), 8, 562, 377, 282)
        XCTAssertEqual(RipulPhoneStand.sheet(on: iPhone, height: .medium, display: 55).foot, 47, "its corners follow the phone's")
        check(.sheet(on: duo, height: nil, display: 30), 8, 8, 450, 670)
        check(.sheet(on: duo, height: .medium, display: 30), 8, 280, 450, 390)
        check(.sheet(on: duo, height: .points(260), display: 30), 8, 376, 450, 294)
        // As tall as there is room for is all the way up.
        XCTAssertFalse(RipulPhoneStand.sheet(on: iPhone, height: .points(900), display: 55).floats)
        var turned = duo
        (turned.size, turned.isCompactHeight) = (CGSize(width: 678, height: 466), true)
        XCTAssertEqual(RipulPhoneStand.sheet(on: turned, height: .medium, display: 30).frame, turned.whole)
    }

    func testAnAlertIsInTheMiddleOfWhatIsClear() {
        check(.alert(on: iPhone, size: CGSize(width: 320, height: 172.3)), 36.7, 352.3, 320, 172.3)
        check(.alert(on: duo, size: CGSize(width: 320, height: 172)), 31, 236, 320, 172)
        var typing = iPhone
        typing.keyboard = 524
        check(.alert(on: typing, size: CGSize(width: 320, height: 216.3)), 36.7, 183.3, 320, 216.3)
    }

    func testAPopOverStandsBesideWhatOpenedIt() {
        let here = CGRect(x: 148.5, y: 420.3, width: 96, height: 36.4)
        check(.popover(on: iPhone, size: CGSize(width: 336, height: 340), from: here), 28.7, 67.3, 336, 353)
        check(.popover(on: iPhone, size: CGSize(width: 240, height: 124.3), from: here), 76.7, 283, 240, 137.3)
        check(.popover(on: iPhone, size: CGSize(width: 240, height: 209.3), from: here, sides: [.below]), 76.7, 456.7, 240, 222.3)
        // At the top it is under, at the foot over, and at the right edge, where an arrow would come out of its corner, before it.
        check(.popover(on: iPhone, size: CGSize(width: 200, height: 120), from: CGRect(x: 148.5, y: 31.3, width: 96, height: 36.4)), 96.7, 67.7, 200, 133)
        check(.popover(on: iPhone, size: CGSize(width: 200, height: 120), from: CGRect(x: 148.5, y: 809.3, width: 96, height: 36.4)), 96.7, 676.3, 200, 133)
        let side = RipulPhoneStand.popover(on: iPhone, size: CGSize(width: 200, height: 120), from: CGRect(x: 297, y: 420.3, width: 96, height: 36.4))
        check(side, 84, 378.3, 213, 120)
        XCTAssertEqual(side.side, .before)
        // Asked by a whole page, in the middle of it.
        let page = RipulPhoneStand.popover(on: iPhone, size: CGSize(width: 240, height: 124.3), from: CGRect(x: 0, y: 59, width: 393, height: 759))
        check(page, 76, 376, 240, 124.3)
        XCTAssertNil(page.side)
    }

    /// iOS takes the roomier side and cuts it down to what is there (312.7 tall on a Duo, where 353 was wanted).
    func testAPopOverWithNoRoomIsCutDown() {
        let cut = RipulPhoneStand.popover(on: duo, size: CGSize(width: 336, height: 340), from: CGRect(x: 143, y: 303.8, width: 96, height: 36.4))
        XCTAssertEqual(cut.side, .below)
        XCTAssertEqual(cut.frame.minX, 23, accuracy: 1)
        XCTAssertEqual(cut.frame.minY, 340.3, accuracy: 1)
        XCTAssertEqual(cut.frame.height, 312.7, accuracy: 10)
    }

    /// SwiftUI doesn't say how tall a sheet asked to be. It tells a debugger, and this is the first to know when that changes.
    func testASheetsHeightIsRead() {
        XCTAssertEqual(RipulPhoneStand.Height(.large), .large)
        XCTAssertEqual(RipulPhoneStand.Height(.medium), .medium)
        XCTAssertEqual(RipulPhoneStand.Height(.height(540)), .points(540))
        XCTAssertEqual(RipulPhoneStand.Height(.fraction(0.4)), .fraction(0.4))
    }
}
