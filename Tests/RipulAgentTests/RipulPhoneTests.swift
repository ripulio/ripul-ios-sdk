import XCTest
@testable import RipulAgent

/// The phones the CMS preview offers, and what turning or dragging one does. The numbers were read
/// from each model's simulator (docs/cms-phone-preview.md).
final class RipulPhoneTests: XCTestCase {
    private func phone(_ id: String) throws -> RipulPhone { try XCTUnwrap(RipulPhone.all.first { $0.id == id }) }

    func testEachPhoneIsNamedOnceAndGoesFromNarrowToWide() {
        XCTAssertEqual(Set(RipulPhone.all.map(\.id)).count, RipulPhone.all.count)
        XCTAssertEqual(Set(RipulPhone.all.map(\.shortName)).count, RipulPhone.all.count)
        XCTAssertEqual(RipulPhone.all.map(\.width), RipulPhone.all.map(\.width).sorted())
        XCTAssertEqual(RipulPhone.standard.id, "iphone-17")
    }

    func testAnUprightPhoneIsCompactAcross() throws {
        for phone in RipulPhone.all {
            let setup = RipulPhoneSetup(phone: phone)
            XCTAssertEqual(setup.size, CGSize(width: phone.width, height: phone.height))
            XCTAssertTrue(setup.isCompactWidth, phone.name)
            XCTAssertFalse(setup.isCompactHeight, phone.name)
        }
    }

    func testTurningSwapsTheSidesAndMovesTheSafeAreas() throws {
        let setup = RipulPhoneSetup(phone: try phone("iphone-17"), isTurned: true)
        XCTAssertEqual(setup.size, CGSize(width: 874, height: 402))
        XCTAssertEqual(setup.insets, .init(0, 62, 20, 62))
        XCTAssertTrue(setup.isCompactHeight)
        XCTAssertTrue(setup.isCompactWidth, "an iPhone 17 on its side is compact both ways")
        XCTAssertFalse(RipulPhoneSetup(phone: try phone("iphone-17-pro-max"), isTurned: true).isCompactWidth,
                       "the largest phones are regular across on their side")
    }

    func testADraggedSizeKeepsTheModelAndStaysWithinReach() throws {
        let start = RipulPhoneSetup(phone: try phone("iphone-se"))
        let dragged = start.resized(to: CGSize(width: 330.4, height: 700.6))
        XCTAssertEqual(dragged.size, CGSize(width: 330, height: 701))
        XCTAssertEqual(dragged.phone, start.phone)
        XCTAssertEqual(dragged.insets, start.insets)
        XCTAssertEqual(start.resized(to: CGSize(width: 1, height: 9999)).size,
                       CGSize(width: RipulPhoneSetup.widths.lowerBound, height: RipulPhoneSetup.heights.upperBound))
    }

    func testItIsDrawnSmallerToFitAndNeverLarger() throws {
        let setup = RipulPhoneSetup(phone: try phone("iphone-17"))
        XCTAssertEqual(setup.scale(fitting: CGSize(width: 2000, height: 2000)), 1)
        XCTAssertEqual(setup.scale(fitting: CGSize(width: 2000, height: 437)), 0.5, accuracy: 0.001)
        XCTAssertEqual(setup.scale(fitting: CGSize(width: 201, height: 2000)), 0.5, accuracy: 0.001)
        XCTAssertEqual(setup.scale(fitting: .zero), 1, "a stage not laid out yet")
    }
}
