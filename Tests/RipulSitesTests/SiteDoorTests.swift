import XCTest
import RipulAgent
@testable import RipulSites

final class SiteDoorTests: XCTestCase {
    private func site(_ id: String, showing base: String? = nil) throws -> SiteSummary {
        let wrapper = base.map { #","wrapperOf":{"baseCmsId":"\#($0)"}"# } ?? ""
        return try XCTUnwrap(SiteSummary(json: SiteJSON.decode(Data(#"{"id":"\#(id)","name":"\#(id) site","slug":"\#(id)"\#(wrapper)}"#.utf8))))
    }

    private let form = CmsAccountSignInForm(fields: [.init(name: "phone", label: "Mobile number")])

    func testASiteIsLookedAtThroughAWebsiteThatShowsItsPages() throws {
        let app = try site("app"), web = try site("web", showing: "app"), other = try site("other")
        let keys = [
            CmsSiteKeySummary(id: "k-app", publishableKey: "pk_app", cmsDefinitionId: "app"),
            CmsSiteKeySummary(id: "k-web", name: "Web", publishableKey: "pk_web", cmsDefinitionId: "web", customDomains: ["site.example"], accountSignIn: form),
            CmsSiteKeySummary(id: "k-off", publishableKey: "pk_off", cmsDefinitionId: "web", enabled: false, accountSignIn: form),
            CmsSiteKeySummary(id: "k-other", publishableKey: "pk_other", cmsDefinitionId: "other", accountSignIn: form),
        ]
        let doors = SiteDoor.all(of: app, among: [app, web, other], keys: keys)
        XCTAssertEqual(doors.map(\.id), ["k-web"])
        XCTAssertEqual(doors.first?.name, "site.example")
        XCTAssertEqual(doors.first?.address?.absoluteString, "https://site.example")
        XCTAssertEqual(doors.first?.cmsId, "web", "its rows are read through the website, which is what knows its people")
        XCTAssertEqual(SiteDoor.all(of: web, among: [app, web, other], keys: keys).map(\.id), ["k-web"], "and so is the website itself")
        XCTAssertEqual(SiteDoor.all(of: app, among: [app], keys: keys), [], "a site nobody signs in to has none")
        let plain = CmsSiteKeySummary(id: "k-app", name: "App", publishableKey: "pk_app", cmsDefinitionId: "app", slug: "plain", accountSignIn: form)
        XCTAssertEqual(SiteDoor.all(of: app, among: [app], keys: [plain]).first?.address?.absoluteString, "https://plain.ripul.io", "one with no address of its own has Ripul's")
    }
}
