import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// A card's accessory and host actions, against the table the web runs too:
/// `chrome-extension/packages/shared-types/src/cmsCardAccessory.cases.json`
/// (cmsCardAccessory.test.ts).
final class CmsCardAccessoryTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsCardAccessory.cases.json", from: #filePath)
    }

    private func json(_ any: Any) -> CmsJSON {
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try! JSONDecoder().decode(CmsJSON.self, from: data)
    }

    func testInitials() throws {
        let cases = try Self.table.get()["initials"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            XCTAssertEqual(CmsCardAccessory.initials(c["text"] as? String), c["expect"] as? String, c["name"] as! String)
        }
    }

    func testSizes() throws {
        let cases = try Self.table.get()["sizes"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let raw = c["size"].flatMap { $0 is NSNull ? nil : json($0) }
            XCTAssertEqual(CmsCardAccessory.size(raw), CGFloat((c["expect"] as! NSNumber).doubleValue), c["name"] as! String)
        }
    }

    func testAccessoryReadsItsActionAndNeedsALabel() {
        let parts = CmsCardParts(json([
            "accessory": ["label": "Profile", "initials": "{preferred_name}", "open": ["page": "account"]],
        ]).objectValue!)
        XCTAssertEqual(parts.accessory?.label, "Profile")
        XCTAssertEqual(parts.accessory?.initials, "{preferred_name}")
        XCTAssertEqual(parts.accessory?.action, .openPage("account", params: [:]))
        XCTAssertEqual(parts.accessory?.size, 40)
        XCTAssertNil(CmsCardAccessory(json(["open": ["page": "account"]])), "no label, no accessory")
        // A variant's accessory replaces the card's.
        let over = CmsCardParts(json(["accessory": ["label": "Settings", "symbol": "settings", "open": ["page": "settings"]]]).objectValue!)
        XCTAssertEqual(parts.applying(over).accessory?.label, "Settings")
        XCTAssertEqual(parts.applying(CmsCardParts()).accessory?.label, "Profile")
    }

    func testHostActionsAreOnlyAvailableWhereTheAppHandlesThem() {
        let action = CmsCardAction(json(["open": ["host": "signOut"]]))
        XCTAssertEqual(action, .openHost("signOut", params: [:]))
        XCTAssertTrue(action!.available(hostActions: ["signOut"]))
        XCTAssertFalse(action!.available(hostActions: []))
        XCTAssertTrue(CmsCardAction.openPage("x", params: [:]).available(hostActions: []))
        XCTAssertNil(CmsCardAction(json(["open": ["host": ""]])))
    }

    func testAHostActionCanAskFirst() throws {
        let action = CmsCardAction(json(["open": ["host": "signOut", "confirm": ["title": "Log out", "message": "Are you sure you want to log out?"]]]))
        guard case .openHost(let name, _, let asks) = action else { return XCTFail("Expected a host action") }
        XCTAssertEqual(name, "signOut")
        XCTAssertEqual(asks?.title, "Log out")
        XCTAssertEqual(asks?.message, "Are you sure you want to log out?")
        XCTAssertNil(asks?.label, "the button then says what the action is called")
        XCTAssertTrue(try XCTUnwrap(action).available(hostActions: ["signOut"]))
        // Nothing to ask is no question.
        XCTAssertEqual(CmsCardAction(json(["open": ["host": "signOut", "confirm": ["title": "Log out", "message": ""]]])), .openHost("signOut"))
    }

    func testAHostTabGivesWayToASiteTabOfTheSameId() {
        XCTAssertEqual(CmsAppLayout.shownHostTabIDs(["account", "help"], sitePageSlugs: ["home", "account"]), ["help"])
        XCTAssertEqual(CmsAppLayout.shownHostTabIDs(["account"], sitePageSlugs: ["home"]), ["account"])
        // The remembered host tab becomes the site tab that took it over.
        XCTAssertEqual(CmsAppLayout.rememberedTab(CmsAppTabID.host("account"), shownHostTabIDs: [], sitePageSlugs: ["account"]),
                       CmsAppTabID.site("account"))
        XCTAssertEqual(CmsAppLayout.rememberedTab(CmsAppTabID.host("account"), shownHostTabIDs: ["account"], sitePageSlugs: []),
                       CmsAppTabID.host("account"))
        XCTAssertEqual(CmsAppLayout.rememberedTab(CmsAppTabID.site("home"), shownHostTabIDs: [], sitePageSlugs: ["home"]),
                       CmsAppTabID.site("home"))
    }
}
