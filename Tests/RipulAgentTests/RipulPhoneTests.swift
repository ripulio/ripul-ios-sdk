import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// The phones the CMS preview offers, and what turning or dragging one does. The numbers were read
/// from each model's simulator (docs/cms-phone-preview.md).
final class RipulPhoneTests: XCTestCase {
    private func phone(_ id: String) throws -> RipulPhone { try XCTUnwrap(RipulPhone.all.first { $0.id == id }) }

    func testEachPhoneIsNamedOnceAndListedByYear() {
        XCTAssertEqual(Set(RipulPhone.all.map(\.id)).count, RipulPhone.all.count)
        XCTAssertEqual(Set(RipulPhone.all.map(\.name)).count, RipulPhone.all.count)
        XCTAssertEqual(RipulPhone.families.map(\.name), ["Duo", "18", "17", "16", "15", "14", "13", "12", "SE"].map { "iPhone \($0)" })
        XCTAssertEqual(RipulPhone.families.flatMap(\.phones), RipulPhone.all, "none is left out of the menu")
        for family in RipulPhone.families { XCTAssertEqual(family.phones.map(\.width), family.phones.map(\.width).sorted(), family.name) }
        XCTAssertEqual(RipulPhone.standard.id, "iphone-17")
        XCTAssertEqual(RipulPhone.sizes.count, 6, "each of them is there")
        // A site's phones were kept by these before there were more.
        for id in ["iphone-se", "iphone-17e", "iphone-16", "iphone-17", "iphone-air", "iphone-17-pro-max"] { XCTAssertTrue(RipulPhone.all.contains { $0.id == id }, id) }
    }

    func testADuoIsTwoPhones() throws {
        let shut = RipulPhoneSetup(phone: try phone("iphone-duo-closed")), open = RipulPhoneSetup(phone: try phone("iphone-duo-open"))
        XCTAssertEqual([shut.size, open.size], [CGSize(width: 466, height: 678), CGSize(width: 669, height: 951)])
        XCTAssertTrue(shut.isCompactWidth)
        XCTAssertFalse(open.isCompactWidth, "open, it is laid out as something larger, upright too")
        XCTAssertEqual(RipulPhoneSetup(phone: open.phone, isTurned: true).size, CGSize(width: 951, height: 669))
    }

    func testAnUprightPhoneIsCompactAcross() throws {
        for phone in RipulPhone.all where phone.id != "iphone-duo-open" {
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
