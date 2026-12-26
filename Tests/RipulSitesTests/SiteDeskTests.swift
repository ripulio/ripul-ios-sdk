import XCTest
@testable import RipulAgentCore
@testable import RipulSites

/// Phones on the desk, and finding a block to add (Sites/Model).
final class SiteDeskTests: XCTestCase {
    private let phone = CGSize(width: 402, height: 874)

    func testANewPhoneStandsBesideTheLast() {
        XCTAssertEqual(SiteDeskLayout.spot(beside: [], for: phone), .zero)
        let first = CGRect(x: 0, y: 20, width: 375, height: 667)
        XCTAssertEqual(SiteDeskLayout.spot(beside: [first], for: phone), CGPoint(x: 447, y: 20))
        // The place beside the last is taken: past what is there, not on it.
        let taken = CGRect(x: 460, y: 0, width: 402, height: 874)
        XCTAssertEqual(SiteDeskLayout.spot(beside: [taken, first], for: phone), CGPoint(x: 934, y: 20))
    }

    func testADraggedPhoneLinesUp() {
        let other = CGRect(x: 0, y: 0, width: 402, height: 874)
        func snap(_ x: CGFloat, _ y: CGFloat) -> CGPoint { SiteDeskLayout.snapped(CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: 375, height: 667)), to: [other], within: 10) }
        XCTAssertEqual(snap(480, 6), CGPoint(x: 474, y: 0), "the usual gap, and level tops")
        XCTAssertEqual(snap(480, 201), CGPoint(x: 474, y: 207), "or level feet")
        XCTAssertEqual(snap(600, 100), CGPoint(x: 600, y: 103.5), "or level middles")
        XCTAssertEqual(snap(600, 60), CGPoint(x: 600, y: 60), "anywhere else is where it was put")
    }

    func testFindingABlockByWhatItIsFor() async {
        let types = await SiteBlockCatalogue.bundled().types
        func first(_ words: String) -> String? { SiteBlockSearch.find(words, in: types).first?.type }
        XCTAssertEqual(first("text"), "text")
        XCTAssertEqual(first("sign in"), "authForm")
        XCTAssertEqual(first("qr"), "qrCode")
        XCTAssertNotNil(first("booking calendar"))
        XCTAssertNil(first("zebra crossing"))
        let all = SiteBlockSearch.find("", in: types)
        XCTAssertFalse(all.contains { $0.type == "offerGrid" }, "a replaced block is not offered")
        XCTAssertTrue(SiteBlockSearch.find("offers", in: types).contains { $0.type == "offerGrid" }, "but can be found")
        XCTAssertEqual(all.map(\.label), all.map(\.label).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }
}
