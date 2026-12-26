import XCTest
@testable import RipulAgentCore

final class RipulChooseModeTests: XCTestCase {
    func testOnlyTheDocumentedCallbackMayEnterChooseMode() {
        let mode = RipulChooseMode()
        for target in ["javascript:example", "data:text/plain,example", "file:///tmp/example",
                       "ripul://siri-command", "https://example.test", "custom://ripul-session",
                       "wac://other", "wac://ripul-session:1234", "wac://user@ripul-session",
                       "wac://ripul-session/other", "wac://ripul-session#other"] {
            XCTAssertFalse(mode.begin(callback: URL(string: target)!, appName: "Trusted App"), target)
            XCTAssertFalse(mode.active, target)
        }
        XCTAssertTrue(mode.begin(callback: URL(string: "WAC://ripul-session")!, appName: "Not WAC"))
        XCTAssertEqual(mode.appName, "WAC")
        XCTAssertTrue(mode.active)
    }

    func testSDKHostCanRegisterItsOwnExactCallbackButCannotEnableUnsafeSchemes() {
        let target = URL(string: "example-app://return/session")!
        let mode = RipulChooseMode(allowedCallback: target)
        XCTAssertFalse(mode.begin(callback: URL(string: "example-app://return/other")!, appName: nil))
        XCTAssertTrue(mode.begin(callback: target, appName: nil))
        let unsafe = URL(string: "ripul://siri-command")!
        XCTAssertFalse(RipulChooseMode(allowedCallback: unsafe).begin(callback: unsafe, appName: nil))
    }
}
