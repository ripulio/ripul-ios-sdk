#if os(iOS)
import QuartzCore
import XCTest
@testable import RipulAgentCore

/// The change watcher reports a layer as changed only when one of its values did.
/// UIKit's Liquid Glass lens keeps NaN as its corner radius, and a still lens read as
/// changing at every wake (16 November 2026).
@MainActor
final class LayerChangeWatcherTests: XCTestCase {
    func testAStillLayerWithANaNRadiusHasNotChanged() {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 74, height: 54)
        layer.cornerRadius = .nan
        let before = LayerChangeWatcher.State(layer)
        let after = LayerChangeWatcher.State(layer)
        XCTAssertEqual(after.differences(from: before), [])
        XCTAssertEqual(after, before)
    }

    func testARadiusLeavingNaNHasChanged() {
        let layer = CALayer()
        layer.cornerRadius = .nan
        let before = LayerChangeWatcher.State(layer)
        layer.cornerRadius = 12
        XCTAssertEqual(LayerChangeWatcher.State(layer).differences(from: before), ["radius"])
    }

    func testRealChangesAreStillSeen() {
        let layer = CALayer()
        let before = LayerChangeWatcher.State(layer)
        layer.position = CGPoint(x: 10, y: 0)
        layer.bounds = CGRect(x: 0, y: 5, width: 20, height: 20)
        layer.opacity = 0.5
        XCTAssertEqual(LayerChangeWatcher.State(layer).differences(from: before), ["position", "size", "scroll", "opacity"])
    }
}
#endif
