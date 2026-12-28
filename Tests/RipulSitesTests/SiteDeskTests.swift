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

    func testMultiPhoneGridUsesVerticalSpace() {
        let desk = CGSize(width: 1600, height: 1100)
        // Two phones stay side by side in a single row.
        let two = SiteDeskLayout.grid(sizes: [phone, phone], in: desk)
        XCTAssertEqual(Set(two.map(\.y)), [0])
        XCTAssertEqual(two[1].x, phone.width + SiteDeskLayout.gap)

        // Six phones on a MacBook desk wrap into 2 rows of 3 for a larger fitting scale.
        let six = SiteDeskLayout.grid(sizes: Array(repeating: phone, count: 6), in: desk)
        let sixRows = Set(six.map(\.y)).sorted()
        XCTAssertEqual(sixRows.count, 2, "6 phones should arrange in 2 rows of 3")
        XCTAssertEqual(sixRows[1], phone.height + SiteDeskLayout.rowGap, "row 2 clears row 1 plus title bar room")
        XCTAssertEqual(six[0].y, six[2].y)
        XCTAssertEqual(six[3].y, six[5].y)
        XCTAssertEqual(six[3].x, 0)

        // Four phones stay in 1 row at 100% zoom (2 rows wouldn't fit vertically),
        // then wrap into a 2x2 grid once zoomed out so 2 rows fit vertically.
        let fourZoomedIn = SiteDeskLayout.grid(sizes: Array(repeating: phone, count: 4), in: desk, zoom: 0.9)
        XCTAssertEqual(Set(fourZoomedIn.map(\.y)).count, 1)
        let fourZoomedOut = SiteDeskLayout.grid(sizes: Array(repeating: phone, count: 4), in: desk, zoom: 0.55)
        let fourRows = Set(fourZoomedOut.map(\.y)).sorted()
        XCTAssertEqual(fourRows.count, 2, "4 phones should use 2 rows when zoom permits")
        XCTAssertEqual(fourZoomedOut[2].x, 0)
        XCTAssertEqual(fourZoomedOut[3].x, phone.width + SiteDeskLayout.gap)
    }

    func testFindingABlockByWhatItIsFor() async {
        let types = await SiteBlockCatalogue.bundled().types
        func first(_ words: String) -> String? { SiteBlockSearch.find(words, in: types).first?.type }
        XCTAssertEqual(first("text"), "text")
        XCTAssertEqual(first("sign in"), "authForm")
        XCTAssertEqual(SiteBlockSearch.find("qr", in: types).map(\.type), ["layout", "qrCode"], "the block that draws one now, then the one it replaced")
        XCTAssertEqual(first("booking calendar"), "availabilityCalendar")
        XCTAssertNil(first("zebra crossing"))
        // Half a word, and a plain word that several blocks have in their names.
        XCTAssertEqual(first("calen"), "simpleCalendar")
        XCTAssertEqual(first("form"), "recordForm")
        // A whole request, with words in it that no block says.
        XCTAssertEqual(first("a list of everyone in our swimming club"), "richList")
        XCTAssertEqual(first("the opening times of our bakery, as questions and answers"), "accordion")
        let all = SiteBlockSearch.find("", in: types)
        XCTAssertFalse(all.contains { $0.type == "offerGrid" }, "a replaced block is not offered")
        XCTAssertFalse(all.contains { $0.type == "ripulBug" }, "nor one of Ripul's own")
        XCTAssertEqual(first("ripul bug"), "ripulBug", "but by name it is there")
        XCTAssertTrue(SiteBlockSearch.find("offers", in: types).contains { $0.type == "offerGrid" }, "but can be found")
        XCTAssertEqual(all.map(\.label), all.map(\.label).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }
}
