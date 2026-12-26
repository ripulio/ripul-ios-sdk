#if os(iOS) && DEBUG
import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class VoiceModePanelWindowTests: XCTestCase {
    private func activeScene() throws -> UIWindowScene {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("VoiceModePanelWindow tests need a hosted app scene: run scripts/test-host-screen-preview.sh.")
        }
        return scene
    }

    private func waitForPanelFrame(of window: VoiceModePanelWindow.PanelWindow, timeout: TimeInterval = 3.0) async -> CGRect {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            window.layoutIfNeeded()
            if !window.panelFrame.isEmpty { return window.panelFrame }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return window.panelFrame
    }

    func testCompactPanelTakesTouchesInsideCapsuleAndPassesThroughElsewhere() async throws {
        let scene = try activeScene()
        let controller = VoiceModeController()
        controller.debugBenchThinking(true)
        defer {
            controller.stop()
            VoiceModePanelWindow.hide()
        }

        VoiceModePanelWindow.show(controller, tokenProvider: nil, in: scene)
        let window = try XCTUnwrap(VoiceModePanelWindow.window)
        let frame = await waitForPanelFrame(of: window)
        XCTAssertFalse(frame.isEmpty, "Compact voice panel should report its capsule frame")
        // Outer 16 pt horizontal padding should stay outside the capsule frame.
        XCTAssertGreaterThanOrEqual(frame.minX, 15, "Capsule frame should exclude leading outer padding")
        XCTAssertLessThanOrEqual(frame.maxX, window.bounds.width - 15, "Capsule frame should exclude trailing outer padding")

        // Taps inside the pill (body, expand chevron area, close X area) must hit the hosting view, not nil.
        XCTAssertNotNil(window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil),
                        "Tap on compact pill body must hit the panel window")
        XCTAssertNotNil(window.hitTest(CGPoint(x: frame.maxX - 58, y: frame.midY), with: nil),
                        "Tap on expand chevron area must hit the panel window")
        XCTAssertNotNil(window.hitTest(CGPoint(x: frame.maxX - 24, y: frame.midY), with: nil),
                        "Tap on close button area must hit the panel window")

        // Taps outside the pill must pass through to the app underneath.
        XCTAssertNil(window.hitTest(CGPoint(x: frame.midX, y: max(20, frame.minY - 40)), with: nil),
                     "Space above the compact pill must pass through")
        XCTAssertNil(window.hitTest(CGPoint(x: frame.midX, y: min(window.bounds.height - 20, frame.maxY + 40)), with: nil),
                     "Composer area below the compact pill must pass through")
        XCTAssertNil(window.hitTest(CGPoint(x: 4, y: frame.midY), with: nil),
                     "Leading horizontal margin outside the capsule must pass through")
        XCTAssertNil(window.hitTest(CGPoint(x: window.bounds.width - 4, y: frame.midY), with: nil),
                     "Trailing horizontal margin outside the capsule must pass through")

        // Returning to fullscreen must pass through immediately so VoiceModeOverlay underneath takes touches.
        controller.presentation = .fullscreen
        XCTAssertNil(window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil),
                     "Fullscreen presentation must pass through immediately")

        // Minimising back to compact restores hit-testing on the pill.
        controller.presentation = .compact
        let restoredFrame = await waitForPanelFrame(of: window)
        XCTAssertFalse(restoredFrame.isEmpty)
        XCTAssertNotNil(window.hitTest(CGPoint(x: restoredFrame.midX, y: restoredFrame.midY), with: nil))

        // Presenting a sheet from the compact panel (Voice Settings) must let the whole sheet take touches.
        let sheet = UIViewController()
        sheet.modalPresentationStyle = .pageSheet
        sheet.view.backgroundColor = .systemBackground
        let root = try XCTUnwrap(window.rootViewController)
        await withCheckedContinuation { continuation in
            root.present(sheet, animated: false) { continuation.resume() }
        }
        XCTAssertNotNil(window.hitTest(CGPoint(x: window.bounds.midX, y: window.bounds.midY), with: nil),
                        "Presented settings sheet must receive touches outside the pill")
        await withCheckedContinuation { continuation in
            root.dismiss(animated: false) { continuation.resume() }
        }
        XCTAssertNil(window.hitTest(CGPoint(x: restoredFrame.midX, y: max(20, restoredFrame.minY - 40)), with: nil),
                     "Pass-through must resume after the settings sheet dismisses")

        // Stopping the controller tears down the floating panel window directly.
        controller.stop()
        XCTAssertNil(VoiceModePresence.shared.controller)
        XCTAssertNil(VoiceModePanelWindow.window)
    }
}
#endif
