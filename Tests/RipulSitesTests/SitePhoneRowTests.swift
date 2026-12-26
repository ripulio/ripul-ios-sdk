import XCTest
@testable import RipulAgentCore
@testable import RipulUI
@testable import RipulSites

/// The phones a site was left with, as they are kept on the device.
final class SitePhoneRowTests: XCTestCase {
    private let row = SitePhoneRow(phones: [
        .init(setup: RipulPhoneSetup(phone: RipulPhone.sizes[0]), look: nil, pageId: "home", origin: .zero),
        .init(setup: RipulPhoneSetup(phone: RipulPhone.sizes[5], isTurned: true), look: .dark, pageId: "reports", origin: CGPoint(x: 447, y: -20.5)),
        .init(setup: RipulPhoneSetup().resized(to: CGSize(width: 430, height: 900)), look: .system, pageId: "home", origin: .zero),
    ], inHand: 1, isSideBySide: true)

    func testARowComesBackAsItWasLeft() {
        let site = "test-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "ripul.sites.phones.\(site)") }
        XCTAssertNil(SitePhoneRow.left(at: site), "a site that was never opened here")
        row.keep(at: site)
        XCTAssertEqual(SitePhoneRow.left(at: site), row)
    }

    func testWhatCannotBeReadIsLeftOut() {
        XCTAssertNil(SitePhoneRow(kept: [:]))
        XCTAssertNil(SitePhoneRow(kept: ["phones": [[String: Any]]()]))
        var kept = row.kept
        var phones = kept["phones"] as! [[String: Any]]
        phones[0]["model"] = "iphone-of-another-year"
        phones[1]["page"] = nil
        kept["phones"] = phones
        let left = SitePhoneRow(kept: kept)
        XCTAssertEqual(left?.phones.map(\.pageId), ["home", "home"])
        XCTAssertEqual(left?.phones.first?.setup, RipulPhoneSetup(), "a model there is no more is the usual one")
    }
}
