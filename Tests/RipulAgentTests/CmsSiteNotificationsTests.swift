import XCTest
@testable import RipulAgent
@testable import RipulCmsCore

/// What the notifications of a site's own server open in its app (`portalConfig.notifications`).
final class CmsSiteNotificationsTests: XCTestCase {
    private func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }

    /// A library that writes about its loans.
    private func library() throws -> CmsSiteNotifications {
        try XCTUnwrap(CmsSiteNotifications(json(#"""
        {"kindIn":"about","linkIn":"address","otherwise":{"page":"home"},"register":{"run":"save_phone","inputs":{"address":"{token}","platform":"ios"}},
         "kinds":[
           {"kind":["due_soon","overdue"],"open":{"page":"loan","query":"my_loans","params":{"id":"{details.loan_id}"}},"refetch":["my_loans"],
            "buttons":[{"label":"Renew","open":{"page":"loan","run":"renew","inputs":{"id":"{details.loan_id}"},"when":{"rows":"my_loans"}}},{"label":"Not now"},{"label":""}]},
           {"kind":"news"},{"kind":""}]}
        """#)))
    }

    /// As iOS hands it over: Apple's part, the server's beside it, and a part of that sent as text.
    private func sent(_ about: String, _ details: String = #"{"loan_id":41,"title":"Emma"}"#, address: String = "") -> [AnyHashable: Any] {
        ["aps": ["alert": ["title": "Emma", "body": "Due tomorrow"], "category": about], "about": about, "details": details, "address": address, "badge": NSNumber(value: 2)]
    }
    private func press(_ sent: [AnyHashable: Any], button: String? = nil) throws -> CmsSiteNotifications.Press {
        try library().press(button, values: CmsSiteNotifications.values(sent), category: "")
    }

    func testWhatItCarriesCanBeNamed() {
        let values = CmsSiteNotifications.values(sent("overdue"))
        let named: [CmsJSON?] = [values["about"], values["details.loan_id"], values["details.title"], values["badge"]]
        XCTAssertEqual(named, [.string("overdue"), .number(41), .string("Emma"), .number(2)])
        XCTAssertNil(values["aps"], "Apple's own")
        let other: [String: CmsJSON] = ["details": .object(["loan_id": .number(41)]), "details.loan_id": .number(41), "note": .string("{not json"), "is_new": .bool(true)]
        XCTAssertEqual(CmsSiteNotifications.values(["details": ["loan_id": 41], "note": "{not json", "is_new": true] as [AnyHashable: Any]), other)
    }

    func testATapOpensItsKindsPageWithWhatItIsAbout() throws {
        guard case .page(let link, nil) = try press(sent("due_soon")) else { return XCTFail("a page") }
        XCTAssertEqual([link.page, link.query], ["loan", "my_loans"])
        XCTAssertEqual(link.row, ["id": .number(41)])
        XCTAssertNil(link.run)
        guard case .page(let short, _) = try press(sent("due_soon", "")) else { return XCTFail("a page") }
        XCTAssertEqual([short.page, short.query], ["loan", nil], "short of what it is about, the page itself")
    }

    func testAButtonRunsItsActionWhileItStillApplies() throws {
        guard case .page(let link, let when) = try press(sent("overdue"), button: "Renew") else { return XCTFail("a page") }
        XCTAssertEqual(link.run, "renew")
        XCTAssertEqual(link.inputs, ["id": .number(41)])
        XCTAssertEqual(when, try json(#"{"rows":"my_loans"}"#))
        XCTAssertEqual(try press(sent("overdue"), button: "Not now"), .nothing)
        XCTAssertEqual(try press(sent("overdue"), button: "Extend"), .nothing, "a button the site no longer has")
        XCTAssertEqual(try library().kinds.first?.buttons.map(\.label), ["Renew", "Not now"])
    }

    func testOneOfNoKindGoesToItsAddressOrToWhereTheRestGo() throws {
        XCTAssertEqual(try press(sent("news", address: "https://library.example/summer")), try .address(XCTUnwrap(URL(string: "https://library.example/summer"))))
        XCTAssertEqual(try press(sent("news")), .page(CmsWidgetLink(page: "home"), when: nil))
        XCTAssertEqual(try press(sent("something_new")), .page(CmsWidgetLink(page: "home"), when: nil))
        guard case .page(let link, _) = try press(sent("overdue", address: "https://library.example/summer")) else { return XCTFail("a page") }
        XCTAssertEqual(link.page, "loan", "a kind's own page comes first")
    }

    func testAnAddressOfTheSitesChoosing() throws {
        let site = try XCTUnwrap(CmsSiteNotifications(json(#"{"kinds":[{"kind":"rate_us","open":{"url":"https://apps.example/{app.id}?review=1"}}]}"#)))
        XCTAssertEqual(site.press(nil, values: ["app.id": .number(7)], category: "rate_us"), try .address(XCTUnwrap(URL(string: "https://apps.example/7?review=1"))))
    }

    func testWhatItDoesNotCarryComesFromAQueryOfTheSites() throws {
        let site = try XCTUnwrap(CmsSiteNotifications(json(#"""
        {"kinds":[{"kind":"long_break","buttons":[{"label":"Back","open":{"page":"visit","run":"end_break","inputs":{"id":"{details.visit_id}","break_id":"{current_visit.break_id}","from":"phone"}}}]}]}
        """#)))
        var values = CmsSiteNotifications.values(["details": #"{"visit_id":12}"#])
        XCTAssertEqual(site.wants("Back", values: values, category: "long_break"), ["current_visit"])
        guard case .page(let short, _) = site.press("Back", values: values, category: "long_break") else { return XCTFail("a page") }
        XCTAssertNil(short.run, "short of a value the action isn't run")
        values["current_visit.break_id"] = .number(5)
        guard case .page(let link, _) = site.press("Back", values: values, category: "long_break") else { return XCTFail("a page") }
        XCTAssertEqual(link.inputs, ["id": .number(12), "break_id": .number(5), "from": .string("phone")])
        XCTAssertEqual(site.wants(nil, values: values, category: "long_break"), [])
    }

    func testAKindIsItsAppleCategoryUnlessTheSiteSaysWhereItIs() throws {
        let site = try XCTUnwrap(CmsSiteNotifications(json(#"{"kinds":[{"kind":"overdue","open":{"page":"loan"}}]}"#)))
        XCTAssertEqual(site.press(nil, values: [:], category: "overdue"), .page(CmsWidgetLink(page: "loan"), when: nil))
        XCTAssertEqual(site.press(nil, values: [:], category: "news"), .nothing)
        XCTAssertNil(site.telling("abc"))
        XCTAssertNil(CmsSiteNotifications(.null))
        XCTAssertNil(try CmsSiteNotifications(json("{}")))
    }

    func testTheSitesServerIsToldWhereThePhoneIs() throws {
        let told = try XCTUnwrap(library().telling("a1b2"))
        XCTAssertEqual(told.run, "save_phone")
        XCTAssertEqual(told.inputs, ["address": .string("a1b2"), "platform": .string("ios")])
        XCTAssertEqual(try CmsSiteNotifications(json(#"{"register":{"run":"save_phone"}}"#))?.telling("a1b2")?.inputs, ["token": .string("a1b2")])
    }

    /// A signed-in app keeps a copy of its site, without anything that looks like a credential.
    func testTheCopyAPhoneKeepsHasThem() throws {
        let site: [String: Any] = ["config": ["cms": ["id": "library", "pages": [["id": "home", "slug": "home"]]],
                                              "portalConfig": ["notifications": try JSONSerialization.jsonObject(with: Data(#"{"register":{"run":"save_phone","inputs":{"fcm_id":"{token}"}},"kinds":[{"kind":"news"}]}"#.utf8))]]]
        XCTAssertTrue(CmsPublicField.validates((site["config"] as? [String: Any])?["portalConfig"] as Any))
        XCTAssertFalse(CmsPublicField.validates(["notifications": ["token": ["run": "save_phone"]]]), "why the setting isn't called that")
    }

    func testAPageSaysWhichPermissionsItShows() {
        XCTAssertEqual(CmsPermissionChannel.list(nil), [.notifications, .location])
        XCTAssertEqual(CmsPermissionChannel.list(" camera, Notifications,camera, wifi"), [.camera, .notifications])
        XCTAssertEqual(CmsPermissionChannel.microphone.words, "Microphone")
    }
}
