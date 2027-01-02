import RipulCmsCore
import SwiftUI
import XCTest
@testable import RipulCmsUI

/// A layout the site sends, on a screen of the app's own (`CmsLayoutView`).
@MainActor
final class CmsLayoutViewTests: XCTestCase {
    private let runtime = CmsRuntime(cmsId: "site", client: CmsClient(config: .init(getToken: { nil }, baseUrl: "https://local.invalid", origin: "https://local.invalid")))

    private func layout(_ json: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(json.utf8)) }

    #if os(macOS)
    private func height(_ layout: CmsJSON, _ values: [String: CmsJSON]) -> CGFloat {
        NSHostingView(rootView: CmsLayoutView(layout, values: values, runtime: runtime).frame(width: 300)).fittingSize.height
    }

    func testItsSlotsHoldTheAppsValuesAndItsConditionsGoByThem() throws {
        let page = try layout(#"{"kind":"stack","children":[{"kind":"text","text":"Asked"},{"kind":"text","text":"Allowed by {who}","when":{"column":"allowed","equals":"yes"}}]}"#)
        let before = height(page, [:]), after = height(page, ["allowed": .string("yes"), "who": .string("Sam")])
        XCTAssertGreaterThan(before, 0)
        XCTAssertGreaterThan(after, before)
    }
    #endif

    /// What a tap asks the app for is the app's to do, by name.
    func testATapGoesToTheApp() throws {
        var asked: [String] = []
        runtime.onHostAction = { name, _ in asked.append(name) }
        let action = try XCTUnwrap(CmsCardAction(layout(#"{"open":{"host":"notifications"}}"#)))
        CmsItemActionRunner().perform(action, label: "", row: nil, query: nil, runtime: runtime, openURL: { _ in })
        XCTAssertEqual(asked, ["notifications"])
    }
}
