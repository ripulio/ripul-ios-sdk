import XCTest
@testable import RipulThemeKit

final class RipulListStylePolicyTests: XCTestCase {
    func testDefaultPolicyMapsSemanticRoles() {
        let policy = RipulListStylePolicy.default
        XCTAssertEqual(policy.style(for: .standard), .insetPanels)
        XCTAssertEqual(policy.style(for: .logStream), .plain)
        XCTAssertEqual(policy.style(for: .customChrome), .plain)
        XCTAssertNil(policy.style(for: .automatic))
    }

    func testCustomPolicyOverridesStandardRoleInOnePlace() {
        let policy = RipulListStylePolicy(standard: .plain)
        XCTAssertEqual(policy.style(for: .standard), .plain)
        XCTAssertEqual(policy.style(for: .logStream), .plain)
        XCTAssertEqual(policy.style(for: .customChrome), .plain)
        XCTAssertNil(policy.style(for: .automatic))
    }

    func testAllCasesContainsFourVisualStyles() {
        XCTAssertEqual(
            Set(RipulListStyle.allCases),
            [.insetPanels, .plain, .grouped, .sidebar]
        )
    }
}
