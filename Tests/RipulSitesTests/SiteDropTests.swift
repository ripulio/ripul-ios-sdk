import XCTest
@testable import RipulAgentCore
@testable import RipulSites

/// Dragging a block on a phone (Sites/Model/SiteDropSpots.swift).
final class SiteDropTests: XCTestCase {
    /// A title, a section holding a row of two buttons under a text, an empty section, a footer.
    private let site = try! SiteDocument(data: Data("""
    {"pages":[{"id":"p","slug":"p","blocks":{"layout":"list","items":[
      {"id":"title","slug":"1","type":"text","props":{}},
      {"id":"box","slug":"2","type":"section","props":{},"children":{"layout":"list","items":[
        {"id":"words","slug":"3","type":"text","props":{}},
        {"id":"row","slug":"4","type":"section","props":{},"children":{"layout":"list","items":[
          {"id":"yes","slug":"5","type":"actionButton","props":{}},
          {"id":"no","slug":"6","type":"actionButton","props":{}}]}}]}},
      {"id":"empty","slug":"7","type":"section","props":{},"children":{"layout":"list","items":[]}},
      {"id":"foot","slug":"8","type":"text","props":{}}]}}]}
    """.utf8))
    private let frames: [String: CGRect] = [
        "title": CGRect(x: 16, y: 100, width: 370, height: 40),
        "box": CGRect(x: 16, y: 156, width: 370, height: 200),
        "words": CGRect(x: 32, y: 172, width: 338, height: 60),
        "row": CGRect(x: 32, y: 248, width: 338, height: 92),
        "yes": CGRect(x: 32, y: 248, width: 160, height: 44),
        "no": CGRect(x: 210, y: 248, width: 160, height: 44),
        "empty": CGRect(x: 16, y: 372, width: 370, height: 80),
        "foot": CGRect(x: 16, y: 468, width: 370, height: 30),
    ]

    private func drop(_ moving: String?, at x: CGFloat, _ y: CGFloat) -> String? {
        let ref = moving.map { SiteBlockRef(pageId: "p", blockId: $0) }
        return SiteDropSpots.nearest(to: CGPoint(x: x, y: y), on: "p", of: site, moving: ref) { self.frames[$0] }
            .map { "\($0.place.blockId ?? "page") \($0.index)" }
    }

    func testAColumn() {
        XCTAssertEqual(drop("foot", at: 200, 90), "page 0", "above the first")
        XCTAssertEqual(drop("foot", at: 200, 148), "page 1", "between two")
        XCTAssertEqual(drop("title", at: 200, 600), "page 4", "below the last")
        XCTAssertEqual(drop("title", at: 200, 238), "box 1", "inside a section")
        XCTAssertEqual(drop("title", at: 200, 352), "box 2", "last inside it")
        XCTAssertEqual(drop("title", at: 200, 364), "page 2", "and just past it")
    }

    func testARow() {
        XCTAssertEqual(drop("title", at: 34, 270), "row 0")
        XCTAssertEqual(drop("title", at: 201, 270), "row 1")
        XCTAssertEqual(drop("title", at: 371, 270), "row 2")
        let spot = SiteDropSpots.nearest(to: CGPoint(x: 201, y: 270), on: "p", of: site, moving: nil) { self.frames[$0] }
        XCTAssertEqual(spot?.line, CGRect(x: 199.5, y: 248, width: 3, height: 44), "an upright line, halfway between them")
    }

    func testAnEmptySectionTakesABlock() {
        XCTAssertEqual(drop("title", at: 200, 410), "empty 0")
        XCTAssertEqual(drop("empty", at: 200, 410), "box 2", "but not into itself: the nearest other gap")
    }

    func testNeverIntoItselfOrWhereItIs() {
        XCTAssertEqual(drop("box", at: 200, 240), "page 0", "the nearest gap that isn't inside it or beside it")
        XCTAssertNotEqual(drop("words", at: 200, 170), "box 0")
        XCTAssertEqual(drop(nil, at: 200, 174), "box 0", "a new block has no place of its own")
    }

    func testOnlyWhatIsOnScreenCounts() {
        let none = SiteDropSpots.nearest(to: .zero, on: "p", of: site, moving: nil) { _ in nil }
        XCTAssertNil(none)
        // The row has scrolled off: its gaps are not offered, and positions still count the blocks that did.
        let spot = SiteDropSpots.nearest(to: CGPoint(x: 200, y: 460), on: "p", of: site, moving: nil) { $0 == "foot" ? self.frames[$0] : nil }
        XCTAssertEqual(spot?.index, 3)
    }
}
