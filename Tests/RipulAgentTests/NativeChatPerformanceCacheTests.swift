import Foundation
import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// `NativeChatPerformance.isEnabled` answers from memory; a switch changed by any route must
/// be seen at once: the perf link (UserDefaults then `notifyChanged`) and Settings'
/// `@AppStorage` (UserDefaults only).
final class NativeChatPerformanceCacheTests: XCTestCase {
    private let option = NativeChatPerformance.Option.toolStripFramesByGeometryChange

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: option.key)
        super.tearDown()
    }

    func testAPlainDefaultsWriteIsSeenAtOnce() {
        UserDefaults.standard.removeObject(forKey: option.key)
        XCTAssertEqual(NativeChatPerformance.isEnabled(option), option.defaultsOn)
        UserDefaults.standard.set(!option.defaultsOn, forKey: option.key)
        XCTAssertEqual(NativeChatPerformance.isEnabled(option), !option.defaultsOn)
        UserDefaults.standard.set(option.defaultsOn, forKey: option.key)
        XCTAssertEqual(NativeChatPerformance.isEnabled(option), option.defaultsOn)
    }

    func testRemovingTheValueGoesBackToTheDefault() {
        UserDefaults.standard.set(!option.defaultsOn, forKey: option.key)
        XCTAssertEqual(NativeChatPerformance.isEnabled(option), !option.defaultsOn)
        UserDefaults.standard.removeObject(forKey: option.key)
        XCTAssertEqual(NativeChatPerformance.isEnabled(option), option.defaultsOn)
    }

    func testTheAllSwitchTurnsEveryOptionOff() {
        UserDefaults.standard.set(true, forKey: option.key)
        XCTAssertTrue(NativeChatPerformance.isEnabled(option))
        UserDefaults.standard.set(false, forKey: NativeChatPerformance.allKey)
        defer { UserDefaults.standard.removeObject(forKey: NativeChatPerformance.allKey) }
        XCTAssertFalse(NativeChatPerformance.isEnabled(option))
    }
}
