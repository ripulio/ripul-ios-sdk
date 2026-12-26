#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI

/// The cold card in job627's assistant row grew 178 -> 278 points during a flick.
final class NativeMarkdownCmsScrollTests: XCTestCase {
    @MainActor
    func testColdCardWaitsForScrollRest() async throws {
        NativeCmsBlockParser.purgeCache()
        let hold = "cms-card-baseline"
        ChatSlideProbe.holdForScroll(hold, true)
        let (window, host) = visibleHost(NativeChatMarkdownBody(content: Self.fixture))
        defer {
            ChatSlideProbe.holdForScroll(hold, false)
            window.isHidden = true
            window.rootViewController = nil
        }

        let proposal = CGSize(width: 392, height: 100_000)
        let initial = host.sizeThatFits(in: proposal).height
        XCTAssertTrue(ChatSlideProbe.isHolding)
        try await Task.sleep(for: .milliseconds(600))
        host.view.layoutIfNeeded()
        let duringHold = host.sizeThatFits(in: proposal).height
        XCTAssertTrue(ChatSlideProbe.isHolding)
        XCTAssertGreaterThan(initial, 50, "The complete message must be measured.")
        XCTAssertEqual(duringHold, initial, accuracy: 0.5,
                       "Preparing a card must not change row height during a coast.")
        ChatSlideProbe.holdForScroll(hold, false)
        try await Task.sleep(for: .milliseconds(650))
        let settled = host.sizeThatFits(in: proposal).height
        XCTAssertGreaterThan(settled, initial + 20, "The complete card must appear once the scroll settles.")
        print("[CMSCOAST] initial=\(initial) held=\(duringHold) settled=\(settled)")
    }

    @MainActor
    func testCachedCardIsPresentBeforeScrolling() async throws {
        NativeCmsBlockParser.purgeCache()
        let parsed = await NativeCmsBlockParser.shared.parse(Self.cardSource)
        guard case .ok = parsed else { return XCTFail("Expected a valid fixture") }
        let hold = "cms-cached"
        ChatSlideProbe.holdForScroll(hold, true)
        let (window, host) = visibleHost(NativeMarkdownCmsBlockView(source: Self.cardSource))
        defer { ChatSlideProbe.holdForScroll(hold, false); window.isHidden = true }
        let initial = height(host)
        XCTAssertGreaterThan(initial, 100, "A cached card must not fall back to the short placeholder.")
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(height(host), initial, accuracy: 0.5)
    }

    @MainActor
    func testIdenticalCardsBothFinishAfterTheScroll() async throws {
        NativeCmsBlockParser.purgeCache()
        let hold = "cms-identical"
        ChatSlideProbe.holdForScroll(hold, true)
        let (window, host) = visibleHost(VStack(spacing: 0) {
            NativeMarkdownCmsBlockView(source: Self.cardSource)
            NativeMarkdownCmsBlockView(source: Self.cardSource)
        })
        defer { ChatSlideProbe.holdForScroll(hold, false); window.isHidden = true }
        let initial = height(host)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(height(host), initial, accuracy: 0.5)
        ChatSlideProbe.holdForScroll(hold, false)
        try await Task.sleep(for: .milliseconds(650))
        let expected = height(rowHost(NativeMarkdownCmsBlockView(source: Self.cardSource)))
        XCTAssertGreaterThan(expected, 100)
        XCTAssertEqual(height(host), expected * 2, accuracy: 1,
                       "Identical source text must not coalesce away another card's waiting task.")
    }

    @MainActor
    func testReplacingSourceCancelsTheWaitingPublication() async throws {
        NativeCmsBlockParser.purgeCache()
        let hold = "cms-replaced"
        ChatSlideProbe.holdForScroll(hold, true)
        let (window, host) = visibleHost(NativeMarkdownCmsBlockView(source: Self.cardSource))
        defer { ChatSlideProbe.holdForScroll(hold, false); window.isHidden = true }
        try await Task.sleep(for: .milliseconds(600))
        let replacement = #"{"type":"kpiStrip","appearance":"strip","compact":true,"items":[{"label":"Replacement","value":"Ready"}]}"#
        host.rootView = NativeMarkdownCmsBlockView(source: replacement)
        try await Task.sleep(for: .milliseconds(600))
        ChatSlideProbe.holdForScroll(hold, false)
        try await Task.sleep(for: .milliseconds(650))
        let expected = height(rowHost(NativeMarkdownCmsBlockView(source: replacement)))
        let old = height(rowHost(NativeMarkdownCmsBlockView(source: Self.cardSource)))
        XCTAssertGreaterThan(abs(old - expected), 20, "Fixtures must have distinguishable layouts.")
        XCTAssertEqual(height(host), expected, accuracy: 0.5,
                       "A cancelled old source must never overwrite the replacement.")
    }

    @MainActor
    private func visibleHost<V: View>(_ view: V) -> (UIWindow, UIHostingController<V>) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 956))
        let host = rowHost(view)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        return (window, host)
    }

    @MainActor
    private func rowHost<V: View>(_ view: V) -> UIHostingController<V> {
        let host = UIHostingController(rootView: view)
        // NativeChatList's row hosts exclude the window's safe area. Use that
        // same environment for both mounted views and cached-size comparisons.
        host.safeAreaRegions = []
        return host
    }

    @MainActor
    private func height<V: View>(_ host: UIHostingController<V>) -> CGFloat {
        host.sizeThatFits(in: CGSize(width: 392, height: 100_000)).height
    }

    private static var cardSource: String {
        fixture.components(separatedBy: "```cms-block\n")[1].components(separatedBy: "```")[0]
    }

    private static let fixture = """
    The first matched mock-chat comparison found no classified late frames during deceleration in either host.
    
    ```cms-block
    {"type":"kpiStrip","title":"Matched mock-chat coasts · 17 Pro Max","appearance":"strip","compact":true,"items":[{"label":"Rig inside Ripul","value":"0 / 1,850","subtitle":"Late presented coast frames · 8 coasts"},{"label":"Standalone rig","value":"0 / 1,848","subtitle":"Late presented coast frames · 8 coasts"}]}
    ```
    
    This hasn’t reproduced your Duo hitching. Deliberate main-thread pauses are now being tested to verify what the measurements detect.
    """
}
#endif
