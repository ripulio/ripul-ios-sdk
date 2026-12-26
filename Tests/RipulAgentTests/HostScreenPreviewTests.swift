#if os(iOS)
import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulUI

@MainActor
final class HostScreenPreviewTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "HostScreenPreviewTests." + UUID().uuidString
        let result = UserDefaults(suiteName: name)!
        addTeardownBlock { result.removePersistentDomain(forName: name) }
        return result
    }

    private func window(color: UIColor) throws -> UIWindow {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw XCTSkip("Host-window rendering needs a hosted app: run scripts/test-host-screen-preview.sh.")
        }
        let result = UIWindow(windowScene: scene)
        result.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        result.rootViewController = UIViewController()
        result.rootViewController?.view.backgroundColor = color
        result.isHidden = false
        result.layoutIfNeeded()
        addTeardownBlock { result.isHidden = true }
        return result
    }

    private func rgb(_ image: UIImage) throws -> [UInt8] {
        let cgImage = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes
    }

    func testCoveredHostCaptureExcludesAgentAndReflectsHostChangesWithoutInput() async throws {
        let host = try window(color: .green)
        try await Task.sleep(nanoseconds: 200_000_000)
        let chrome = RipulChromeWindow(windowScene: try XCTUnwrap(host.windowScene))
        chrome.frame = host.frame
        let root = UIViewController()
        root.view.backgroundColor = .red
        chrome.installRoot(root)
        chrome.windowLevel = .alert
        chrome.isHidden = false
        defer { chrome.isHidden = true }
        let button = UIButton(frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        var presses = 0
        button.addAction(UIAction { _ in presses += 1 }, for: .touchUpInside)
        host.rootViewController?.view.addSubview(button)

        let first = try XCTUnwrap(HostScreenPreviewState.capture(host, maxDimension: 400))
        XCTAssertEqual(first.size, CGSize(width: 200, height: 400))
        let green = try rgb(first)
        XCTAssertGreaterThan(green[1], 240)
        XCTAssertLessThan(green[0], 10)
        host.rootViewController?.view.backgroundColor = .blue
        try await Task.sleep(nanoseconds: 100_000_000)
        let second = try XCTUnwrap(HostScreenPreviewState.capture(host, maxDimension: 400))
        XCTAssertGreaterThan(try rgb(second)[2], 240)
        XCTAssertNil(HostScreenPreviewState.capture(chrome))
        XCTAssertEqual(presses, 0)
        XCTAssertTrue(button.superview === host.rootViewController?.view)
        XCTAssertFalse(host.isHidden)
    }

    func testCaptureStopsWhenCollapsedDisabledMinimisedOrBackgrounded() async throws {
        let host = try window(color: .white)
        try await Task.sleep(nanoseconds: 200_000_000)
        var captures = 0
        let state = HostScreenPreviewState(store: defaults()) { captures += 1; return host }
        state.didBecomeActive()
        XCTAssertEqual(captures, 0)
        state.setAgentExpanded(true)
        XCTAssertNotNil(state.frame.image)
        XCTAssertTrue(state.isCapturing)
        state.isCollapsed = true
        let beforeWait = captures
        try await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertEqual(captures, beforeWait)
        XCTAssertFalse(state.isCapturing)

        state.isCollapsed = false
        XCTAssertGreaterThan(captures, beforeWait)
        state.isEnabled = false
        XCTAssertFalse(state.isCapturing)
        XCTAssertNil(state.frame.image)
        state.isEnabled = true
        XCTAssertTrue(state.isCapturing)
        state.setAgentExpanded(false)
        XCTAssertFalse(state.isCapturing)
        XCTAssertNil(state.frame.image)
        state.setAgentExpanded(true)
        state.willResignActive()
        XCTAssertFalse(state.isCapturing)
        XCTAssertNil(state.frame.image)
        state.didBecomeActive()
        XCTAssertTrue(state.isCapturing)
        state.setAgentExpanded(false)
    }

    func testOffAndCollapsedPreferencesSurviveRecreationWithoutCapturing() {
        let store = defaults()
        let first = HostScreenPreviewState(store: store) { XCTFail("Hidden preview captured"); return nil }
        XCTAssertTrue(first.isEnabled)
        first.isCollapsed = true
        first.isEnabled = false
        let restored = HostScreenPreviewState(store: store) { XCTFail("Disabled preview captured"); return nil }
        restored.didBecomeActive()
        restored.setAgentExpanded(true)
        XCTAssertFalse(restored.isEnabled)
        XCTAssertTrue(restored.isCollapsed)
        XCTAssertFalse(restored.isCapturing)
        restored.isEnabled = true
        XCTAssertTrue(restored.isCollapsed)
        XCTAssertFalse(restored.isCapturing)
    }

    func testOnlyPanelTouchesAreClaimedByPreviewOverlay() {
        let overlay = HostScreenPreviewPassthroughView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        // SwiftUI may provisionally return its background instead of a panel
        // descendant. The overlay must still route the touch to the panel.
        let hostingBackground = PreviewHostingBackground(frame: overlay.bounds)
        overlay.addSubview(hostingBackground)
        let floatingRoot = RipulFloatingPanelRootView(frame: overlay.bounds)
        hostingBackground.addSubview(floatingRoot)
        let panel = UIView(frame: CGRect(x: 20, y: 80, width: 160, height: 320))
        floatingRoot.addSubview(panel)
        floatingRoot.panelView = panel
        XCTAssertTrue(overlay.hitTest(CGPoint(x: 100, y: 200), with: nil) === panel)
        XCTAssertNil(overlay.hitTest(CGPoint(x: 280, y: 200), with: nil))
        XCTAssertNil(overlay.hitTest(CGPoint(x: 100, y: 600), with: nil))
        panel.isHidden = true
        XCTAssertNil(overlay.hitTest(CGPoint(x: 100, y: 200), with: nil))
        panel.isHidden = false
        hostingBackground.isUserInteractionEnabled = false
        XCTAssertNil(overlay.hitTest(CGPoint(x: 100, y: 200), with: nil))
    }

    func testHostedMinimiseLandsOnButtonWithoutMovingPanelOrTakingTouches() throws {
        let host = try window(color: .white)
        let root = RipulFloatingPanelRootView(frame: host.bounds)
        host.rootViewController!.view.addSubview(root)
        let panel = UIView(frame: CGRect(x: 20, y: 90, width: 140, height: 280))
        let picture = UIView(frame: panel.bounds)
        root.addSubview(panel)
        panel.addSubview(picture)
        root.panelView = panel
        // A different hosting hierarchy, like the shell's toolbar.
        let toolbar = UIView(frame: CGRect(x: 200, y: 550, width: 100, height: 70))
        host.addSubview(toolbar)
        let button = UIView(frame: CGRect(x: 22, y: 5, width: 56, height: 56))
        toolbar.addSubview(button)
        let target = FloatingPanelDestination()
        target.register(button, at: "toolbar")
        target.places = ["toolbar"]
        let animator = FloatingPanelMinimiser(content: picture, hitArea: panel)
        let savedFrame = panel.frame
        animator.update(.init(collapsed: false, destination: target), reduceMotion: true)
        animator.update(.init(collapsed: true, destination: target), reduceMotion: true)
        let landing = picture.convert(picture.bounds, to: host)
        let buttonFrame = button.convert(button.bounds, to: host)
        XCTAssertEqual(landing.midX, buttonFrame.midX, accuracy: 0.01)
        XCTAssertEqual(landing.midY, buttonFrame.midY, accuracy: 0.01)
        XCTAssertEqual(landing.height, buttonFrame.height, accuracy: 0.01)
        XCTAssertEqual(panel.frame, savedFrame)
        XCTAssertTrue(picture.isHidden)
        XCTAssertNil(root.hitTest(CGPoint(x: 60, y: 150), with: nil))

        // A toolbar moved while hidden must be the next opening's origin.
        toolbar.frame.origin = CGPoint(x: 200, y: 100)
        animator.update(.init(collapsed: true, destination: target), reduceMotion: true)
        XCTAssertEqual(picture.convert(picture.bounds, to: host).midY,
                       button.convert(button.bounds, to: host).midY, accuracy: 0.01)
        animator.update(.init(collapsed: false, destination: target), reduceMotion: true)
        XCTAssertEqual(picture.transform, .identity)
        XCTAssertEqual(picture.alpha, 1)
        XCTAssertFalse(picture.isHidden)
        XCTAssertEqual(panel.frame, savedFrame)
        XCTAssertNotNil(root.hitTest(CGPoint(x: 60, y: 150), with: nil))
    }

    func testHostedMinimiseCanReverseInFlightAndReleaseItsHost() async throws {
        let host = try window(color: .white)
        let root = host.rootViewController!.view!
        let panel = UIView(frame: CGRect(x: 20, y: 90, width: 140, height: 280))
        let picture = UIView(frame: panel.bounds)
        picture.backgroundColor = .systemBlue
        root.addSubview(panel)
        panel.addSubview(picture)
        let button = UIView(frame: CGRect(x: 250, y: 550, width: 56, height: 56))
        root.addSubview(button)
        let target = FloatingPanelDestination()
        target.register(button, at: "toolbar")
        target.places = ["toolbar"]
        let animator = FloatingPanelMinimiser(content: picture, hitArea: panel)
        animator.update(.init(collapsed: false, destination: target), reduceMotion: false)
        animator.update(.init(collapsed: true, destination: target), reduceMotion: false)
        try await Task.sleep(for: .milliseconds(120))
        let moving = try XCTUnwrap(animator.snapshotForTesting?.layer.presentation())
        XCTAssertLessThan(moving.affineTransform().a, 0.99)
        XCTAssertGreaterThan(moving.opacity, 0.95, "Keep the picture visible during the flight")
        XCTAssertTrue(picture.isHidden, "The live panel is hidden while its snapshot flies")
        animator.update(.init(collapsed: false, destination: target), reduceMotion: false)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(picture.transform, .identity)
        XCTAssertEqual(picture.alpha, 1)
        XCTAssertFalse(picture.isHidden)
        XCTAssertTrue(panel.isUserInteractionEnabled)
        animator.update(.init(collapsed: true, destination: target), reduceMotion: false)
        animator.update(nil)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(picture.transform, .identity)
        XCTAssertFalse(picture.isHidden, "An old completion must not hide the unhosted panel")
        XCTAssertTrue(panel.isUserInteractionEnabled)
    }

    func testHostedMinimiseMovesTheButtonAsideAndBringsItBack() async throws {
        let host = try window(color: .white)
        let root = host.rootViewController!.view!
        let panel = UIView(frame: CGRect(x: 20, y: 90, width: 140, height: 280))
        let picture = UIView(frame: panel.bounds)
        picture.backgroundColor = .systemBlue
        root.addSubview(panel)
        panel.addSubview(picture)
        let button = UIView(frame: CGRect(x: 250, y: 550, width: 56, height: 56))
        root.addSubview(button)
        let target = FloatingPanelDestination()
        target.register(button, at: "toolbar") { _ in button }
        target.places = ["toolbar"]
        let animator = FloatingPanelMinimiser(content: picture, hitArea: panel)
        var phases: [Bool] = []
        let request = { (collapsed: Bool) in
            FloatingPanelMinimisation(collapsed: collapsed, destination: target) { phases.append($0) }
        }
        animator.update(request(false), reduceMotion: false)
        animator.update(request(true), reduceMotion: false)
        XCTAssertEqual(phases, [true])
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertLessThan(button.alpha, 1)
        XCTAssertLessThan(button.transform.a, 1)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(phases, [true, false])
        XCTAssertEqual(button.alpha, 1)
        XCTAssertEqual(button.transform, .identity)

        animator.update(request(false), reduceMotion: false)
        XCTAssertEqual(phases, [true, false, true])
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(phases, [true, false, true, false])
        XCTAssertEqual(button.alpha, 1)
        XCTAssertEqual(button.transform, .identity)
    }

    func testHostedMinimiseIgnoresInactiveAndForeignWindowAnchors() throws {
        let host = try window(color: .white)
        let other = try window(color: .black)
        let button = UIView(frame: CGRect(x: 10, y: 20, width: 56, height: 56))
        other.addSubview(button)
        let target = FloatingPanelDestination()
        target.register(button, at: "toolbar")
        target.places = ["toolbar"]
        XCTAssertNil(target.frame(in: host))
        host.addSubview(button)
        XCTAssertEqual(target.frame(in: host), button.frame)
        target.places = []
        XCTAssertNil(target.frame(in: host))
    }

    @available(iOS 26.0, *)
    func testSimulatorPanelUsesTheHostedButtonAnchorAndRestoresItsLayout() async throws {
        let host = try window(color: .white)
        let bridge = AgentBridge()
        bridge.openSimulatorPreviewFixture()
        bridge.setSimulatorPreviewButtonHost("testToolbar", holds: true)
        let root = UIHostingController(rootView: ZStack {
            Button("Simulator") { bridge.toggleSimulatorPreview() }
                .frame(width: 56, height: 56)
                .simulatorPreviewButtonAnchor(bridge, place: "testToolbar")
                .position(x: 270, y: 550)
            SimulatorPreviewPanel(state: bridge.simulatorPreview, storageKey: UUID().uuidString)
        })
        host.rootViewController = root
        try await Task.sleep(for: .milliseconds(200))
        func panelRoot(in view: UIView) -> RipulFloatingPanelRootView? {
            if let root = view as? RipulFloatingPanelRootView { return root }
            return view.subviews.lazy.compactMap { panelRoot(in: $0) }.first
        }
        func snapshot(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == "FloatingPanelMinimiseSnapshot" { return view }
            return view.subviews.lazy.compactMap { snapshot(in: $0) }.first
        }
        let floatingRoot = try XCTUnwrap(panelRoot(in: root.view))
        let panel = try XCTUnwrap(floatingRoot.panelView)
        let picture = try XCTUnwrap(panel.subviews.first)
        let expanded = panel.frame
        XCTAssertGreaterThan(expanded.width, 100)
        let target = try XCTUnwrap(bridge.simulatorPreview.buttonDestination.frame(in: host))
        bridge.toggleSimulatorPreview()
        try await Task.sleep(for: .milliseconds(100))
        let midFlight = try XCTUnwrap(snapshot(in: host) as? FloatingPanelMinimiser.MorphCarrierView,
                                      "The morph carrier flies above the chrome")
        XCTAssertEqual(midFlight.targetIconRectInWindow.midX, target.midX, accuracy: 0.5)
        XCTAssertEqual(midFlight.targetIconRectInWindow.midY, target.midY, accuracy: 0.5)
        XCTAssertLessThan(midFlight.sourceRectInWindow.height, expanded.height - 20,
                          "Only the phone chassis flies, not the floating toolbar above it")
        XCTAssertTrue(picture.isHidden)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertNil(snapshot(in: host), "The carrier removes itself once handed off to the toolbar icon")
        XCTAssertEqual(panel.frame, expanded)
        XCTAssertTrue(picture.isHidden)
        XCTAssertNil(floatingRoot.hitTest(CGPoint(x: expanded.midX, y: expanded.midY), with: nil))
        bridge.toggleSimulatorPreview()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertNil(snapshot(in: host))
        XCTAssertEqual(panel.frame, expanded)
        XCTAssertEqual(picture.transform, .identity)
        XCTAssertFalse(picture.isHidden)
        XCTAssertTrue(panel.isUserInteractionEnabled)
    }

    /// A host that lets go of the minimised panel's button while the chat stays
    /// (the drawer opening, the Duo turning) leaves the panel to float its own
    /// round button. It goes straight from one button to the other: opened on
    /// the way, it showed the whole simulator for a moment (Peter, 15 December
    /// 2026). Taken back, it goes into the host's button unseen.
    @available(iOS 26.0, *)
    func testAMinimisedPanelMovesBetweenItsHostsButtonAndItsOwnWithoutOpening() async throws {
        let host = try window(color: .white)
        let bridge = AgentBridge()
        bridge.openSimulatorPreviewFixture()
        bridge.setSimulatorPreviewButtonHost("testToolbar", holds: true)
        let root = UIHostingController(rootView: ZStack {
            Button("Simulator") { bridge.toggleSimulatorPreview() }
                .frame(width: 56, height: 56)
                .simulatorPreviewButtonAnchor(bridge, place: "testToolbar")
                .position(x: 270, y: 550)
            SimulatorPreviewPanel(state: bridge.simulatorPreview, storageKey: UUID().uuidString)
        })
        host.rootViewController = root
        try await Task.sleep(for: .milliseconds(200))
        func panelRoot(in view: UIView) -> RipulFloatingPanelRootView? {
            if let root = view as? RipulFloatingPanelRootView { return root }
            return view.subviews.lazy.compactMap { panelRoot(in: $0) }.first
        }
        let floatingRoot = try XCTUnwrap(panelRoot(in: root.view))
        let panel = try XCTUnwrap(floatingRoot.panelView)
        let picture = try XCTUnwrap(panel.subviews.first)
        let expanded = panel.frame
        XCTAssertGreaterThan(expanded.width, 100)
        bridge.toggleSimulatorPreview()
        try await Task.sleep(for: .milliseconds(650))
        XCTAssertTrue(picture.isHidden, "Minimised into the host's button")

        /// Samples the panel for half a second: any moment its picture shows larger than a button.
        func opened(_ phase: String) async throws -> [String] {
            var seen: [String] = []
            for frame in 0..<30 {
                try await Task.sleep(for: .milliseconds(16))
                host.layoutIfNeeded()
                if !picture.isHidden, picture.alpha > 0.01, panel.bounds.width > 57 || panel.bounds.height > 57 {
                    seen.append("\(phase) \(frame): \(panel.bounds.size)")
                }
            }
            return seen
        }

        bridge.setSimulatorPreviewButtonHost("testToolbar", holds: false)
        let letGo = try await opened("let go")
        XCTAssertEqual(letGo, [], "The panel opened between the host's button and its own")
        XCTAssertFalse(picture.isHidden, "Its own button shows")
        XCTAssertEqual(picture.alpha, 1)
        XCTAssertEqual(panel.bounds.size, CGSize(width: 56, height: 56))
        XCTAssertEqual(panel.frame.maxX, expanded.maxX, accuracy: 0.5, "Its own button is at the panel's top right")
        XCTAssertEqual(panel.frame.minY, expanded.minY, accuracy: 0.5)
        XCTAssertNotNil(floatingRoot.hitTest(CGPoint(x: panel.frame.midX, y: panel.frame.midY), with: nil))

        bridge.setSimulatorPreviewButtonHost("testToolbar", holds: true)
        let takenBack = try await opened("taken back")
        XCTAssertEqual(takenBack, [], "The panel opened on its way into the host's button")
        XCTAssertTrue(picture.isHidden, "Back in the host's button")

        // And it still opens out of the host's button at its whole size.
        bridge.toggleSimulatorPreview()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(picture.isHidden)
        XCTAssertEqual(picture.transform, .identity)
        XCTAssertEqual(panel.frame, expanded)
    }

    @available(iOS 26.0, *)
    func testMorphCarrierMatchesRegisteredGlyphAndCrossMorphsInFlight() async throws {
        let host = try window(color: .black)
        let root = host.rootViewController!.view!
        let panel = UIView(frame: CGRect(x: 20, y: 90, width: 150, height: 340))
        let picture = UIView(frame: panel.bounds)
        picture.backgroundColor = .systemIndigo
        root.addSubview(panel)
        panel.addSubview(picture)

        let button = UIView(frame: CGRect(x: 240, y: 540, width: 62, height: 62))
        let glyphConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        let glyph = UIImageView(image: UIImage(systemName: "iphone", withConfiguration: glyphConfig))
        glyph.tintColor = .white
        glyph.sizeToFit()
        glyph.center = CGPoint(x: button.bounds.midX, y: button.bounds.midY)
        button.addSubview(glyph)
        root.addSubview(button)

        let target = FloatingPanelDestination()
        target.register(button, at: "bottomBar")
        target.registerGlyph(glyph, at: "bottomBar")
        target.places = ["bottomBar"]

        let animator = FloatingPanelMinimiser(content: picture, hitArea: panel)
        let layout: (CGSize) -> FloatingPanelPictureLayout = { size in
            FloatingPanelPictureLayout(
                pictureRect: CGRect(x: 2, y: 48, width: size.width - 4, height: size.height - 58),
                toolbarHeight: 48,
                cornerRadius: 22
            )
        }
        let glyphFrameInHost = glyph.convert(glyph.bounds, to: host)
        animator.update(.init(collapsed: false, destination: target, pictureLayout: layout), reduceMotion: false)
        animator.update(.init(collapsed: true, destination: target, pictureLayout: layout), reduceMotion: false)

        let carrier = try XCTUnwrap(animator.snapshotForTesting as? FloatingPanelMinimiser.MorphCarrierView)
        XCTAssertEqual(carrier.targetIconRectInWindow.midX, glyphFrameInHost.midX, accuracy: 0.5)
        XCTAssertEqual(carrier.targetIconRectInWindow.midY, glyphFrameInHost.midY, accuracy: 0.5)
        XCTAssertEqual(carrier.targetIconRectInWindow.width, glyphFrameInHost.width, accuracy: 0.5)
        XCTAssertEqual(carrier.targetIconRectInWindow.height, glyphFrameInHost.height, accuracy: 0.5)
        // Stripping SF Symbol em-box padding keeps the target ink rect in true
        // portrait phone proportions while mapping `glyphView` back to the exact
        // `targetIconRectInWindow` on landing.
        XCTAssertLessThan(carrier.targetInkRectInWindow.width, carrier.targetInkRectInWindow.height)
        XCTAssertLessThan(carrier.targetInkRectInWindow.width, carrier.targetIconRectInWindow.width)
        let landedGlyphFrame = carrier.glyphView.frame.applying(
            CGAffineTransform(
                scaleX: carrier.targetInkRectInWindow.width / carrier.bounds.width,
                y: carrier.targetInkRectInWindow.height / carrier.bounds.height
            )
        ).offsetBy(dx: carrier.targetInkRectInWindow.minX, dy: carrier.targetInkRectInWindow.minY)
        XCTAssertEqual(landedGlyphFrame.minX, carrier.targetIconRectInWindow.minX, accuracy: 0.2)
        XCTAssertEqual(landedGlyphFrame.minY, carrier.targetIconRectInWindow.minY, accuracy: 0.2)
        XCTAssertEqual(landedGlyphFrame.width, carrier.targetIconRectInWindow.width, accuracy: 0.2)
        XCTAssertEqual(landedGlyphFrame.height, carrier.targetIconRectInWindow.height, accuracy: 0.2)
        // Only the glyph inside the glass button hides, never the outer glass button itself.
        XCTAssertEqual(button.alpha, 1)

        try await Task.sleep(for: .milliseconds(240))
        let midGlyphOpacity = carrier.glyphView.layer.presentation()?.opacity ?? 0
        XCTAssertGreaterThan(midGlyphOpacity, 0.2, "The iphone glyph should morph in mid-flight before landing")

        try await Task.sleep(for: .milliseconds(360))
        XCTAssertNil(animator.snapshotForTesting, "Carrier hands off and leaves no stray views")
        XCTAssertEqual(glyph.alpha, 1, "Real toolbar icon is visible immediately on handoff")
        XCTAssertEqual(glyph.transform, .identity)
    }

    func testAspectResizeFitsAvailableSpaceAndKeyboard() async throws {
        let host = try window(color: .white)
        let controller = RipulFloatingPanelController(
            content: Color.clear.frame(width: 120, height: 240),
            size: CGSize(width: 120, height: 240), minSize: CGSize(width: 80, height: 160),
            showsResizeGrip: true, gripTint: .white,
            posXKey: "x", posYKey: "y", store: defaults(), aspectRatio: 0.5,
            contentInsets: UIEdgeInsets(top: 40, left: 0, bottom: 60, right: 0),
            avoidsKeyboard: true, onResize: { _ in }, onResizeEnded: { _ in })
        host.rootViewController = controller
        try await Task.sleep(nanoseconds: 200_000_000)
        let panel = try XCTUnwrap((controller.view as? RipulFloatingPanelRootView)?.panelView)
        let large = controller.clampedSize(CGSize(width: 4000, height: 4000))
        XCTAssertEqual(large.width / large.height, 0.5, accuracy: 0.001)
        XCTAssertLessThanOrEqual(panel.frame.minY + large.height,
            controller.view.bounds.maxY - host.safeAreaInsets.bottom - 68 + 1)
        let small = controller.clampedSize(.zero)
        XCTAssertEqual(small, CGSize(width: 80, height: 160))

        let keyboardY = controller.view.bounds.maxY - 200
        let keyboard = controller.view.convert(CGRect(x: 0, y: keyboardY, width: 320, height: 200),
            to: host.screen.coordinateSpace)
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: keyboard])
        controller.view.layoutIfNeeded()
        let aboveKeyboard = controller.clampedSize(CGSize(width: 4000, height: 4000))
        XCTAssertLessThan(aboveKeyboard.height, large.height)
        XCTAssertEqual(aboveKeyboard.width / aboveKeyboard.height, 0.5, accuracy: 0.001)
        XCTAssertLessThanOrEqual(panel.frame.minY + aboveKeyboard.height, keyboardY - 68 + 1)
    }

    func testPinchKeepsThePointBetweenTheFingersAndMayTakeTheWholeRegion() async throws {
        // The point between the fingers stays where it was on the panel, a
        // point outside it counting as its nearest edge.
        let start = CGRect(x: 100, y: 200, width: 120, height: 240)
        let anchor = CGPoint(x: 130, y: 260)
        XCTAssertEqual(FloatingPanelPinch.origin(start: start, anchor: anchor, size: CGSize(width: 240, height: 480)),
                       CGPoint(x: 70, y: 140))
        XCTAssertEqual(FloatingPanelPinch.origin(start: start, anchor: anchor, size: start.size), start.origin)
        XCTAssertEqual(FloatingPanelPinch.origin(start: start, anchor: CGPoint(x: 400, y: 100), size: CGSize(width: 60, height: 120)),
                       CGPoint(x: 340, y: 100))

        // Low in the window, the grip has little room below the panel; a pinch
        // has the whole region, since the panel moves to make room.
        let host = try window(color: .white)
        let store = defaults()
        store.set(400.0, forKey: "y")
        let controller = RipulFloatingPanelController(
            content: Color.clear.frame(width: 120, height: 240),
            size: CGSize(width: 120, height: 240), minSize: CGSize(width: 80, height: 160),
            showsResizeGrip: true, gripTint: .white,
            posXKey: "x", posYKey: "y", store: store, aspectRatio: 0.5,
            contentInsets: UIEdgeInsets(top: 40, left: 0, bottom: 60, right: 0),
            onResize: { _ in }, onResizeEnded: { _ in })
        host.rootViewController = controller
        try await Task.sleep(nanoseconds: 200_000_000)
        let insets = host.safeAreaInsets
        let regionWidth = controller.view.bounds.width - insets.left - insets.right - 16
        let regionHeight = controller.view.bounds.height - insets.top - insets.bottom - 40 - 60 - 16
        let start120 = CGSize(width: 120, height: 240)
        let largest = controller.pinchedSize(from: start120, scale: 100)
        XCTAssertEqual(largest.width, min(regionWidth, regionHeight * 0.5), accuracy: 0.5)
        XCTAssertEqual(largest.width / largest.height, 0.5, accuracy: 0.001)
        XCTAssertLessThan(controller.clampedSize(CGSize(width: 4000, height: 4000)).height, largest.height)
        XCTAssertEqual(controller.pinchedSize(from: start120, scale: 1.5), CGSize(width: 180, height: 360))
        XCTAssertEqual(controller.pinchedSize(from: start120, scale: 0.01), CGSize(width: 80, height: 160))
        XCTAssertEqual(controller.pinchedSize(from: start120, scale: .nan), start120)
    }

    func testAToolbarAboveTheLockedAreaIsLeftOutOfItsRatio() async throws {
        let host = try window(color: .white)
        let controller = RipulFloatingPanelController(
            content: Color.clear.frame(width: 120, height: 270),
            size: CGSize(width: 120, height: 270), minSize: CGSize(width: 80, height: 190),
            showsResizeGrip: true, gripTint: .white,
            posXKey: "x", posYKey: "y", store: defaults(), aspectRatio: 0.5, toolbarHeight: 30,
            contentInsets: UIEdgeInsets(top: 40, left: 0, bottom: 60, right: 0),
            onResize: { _ in }, onResizeEnded: { _ in })
        host.rootViewController = controller
        try await Task.sleep(nanoseconds: 200_000_000)
        // Below the 30-point bar the ratio holds, at every size.
        let start = CGSize(width: 120, height: 270)
        XCTAssertEqual(controller.pinchedSize(from: start, scale: 1.5), CGSize(width: 180, height: 390))
        XCTAssertEqual(controller.pinchedSize(from: start, scale: 0.01), CGSize(width: 80, height: 190))
        XCTAssertEqual(controller.clampedSize(CGSize(width: 140, height: 310)), CGSize(width: 140, height: 310))
        // The largest still fits the region, bar and all.
        let insets = host.safeAreaInsets
        let regionHeight = controller.view.bounds.height - insets.top - insets.bottom - 40 - 60 - 16
        let largest = controller.pinchedSize(from: start, scale: 100)
        XCTAssertLessThanOrEqual(largest.height, regionHeight + 0.5)
        XCTAssertEqual((largest.height - 30) * 0.5, largest.width, accuracy: 0.001)
        let gripped = controller.clampedSize(CGSize(width: 4000, height: 4000))
        XCTAssertLessThanOrEqual(gripped.height, regionHeight + 0.5)
        XCTAssertEqual((gripped.height - 30) * 0.5, gripped.width, accuracy: 0.001)
    }

    func testAPanelThatMovesToTheWindowsEdgesReachesEveryEdgeAndGrowsToFullScreen() async throws {
        let host = try window(color: .white)
        let insets = host.safeAreaInsets
        var placed: [CGRect] = []
        var gripped: [CGSize] = []
        var pinched: [CGSize] = []
        // Never placed; then left past the window's top-left; then past its foot.
        for stored in [nil, CGPoint(x: -500, y: -500), CGPoint(x: 5000, y: 5000)] {
            let store = defaults()
            if let stored {
                store.set(Double(stored.x), forKey: "x")
                store.set(Double(stored.y), forKey: "y")
            }
            let controller = RipulFloatingPanelController(
                content: Color.clear.frame(width: 120, height: 270),
                size: CGSize(width: 120, height: 270), minSize: CGSize(width: 80, height: 190),
                showsResizeGrip: true, gripTint: .white,
                posXKey: "x", posYKey: "y", store: store, aspectRatio: 0.5, toolbarHeight: 30,
                contentInsets: UIEdgeInsets(top: 40, left: 0, bottom: 60, right: 0),
                avoidsKeyboard: true, onResize: { _ in }, onResizeEnded: { _ in })
            controller.movesToWindowEdges = true
            host.rootViewController = controller
            try await Task.sleep(nanoseconds: 200_000_000)
            let panel = try XCTUnwrap((controller.view as? RipulFloatingPanelRootView)?.panelView)
            placed.append(panel.frame)
            gripped.append(controller.clampedSize(CGSize(width: 4000, height: 4000)))
            pinched.append(controller.pinchedSize(from: CGSize(width: 120, height: 270), scale: 100))
        }
        // Never placed, it starts clear of the host's top bar, as a panel kept inside does.
        XCTAssertEqual(placed[0].minX, insets.left + 8, accuracy: 0.5)
        XCTAssertEqual(placed[0].minY, insets.top + 40 + 8, accuracy: 0.5)
        // Once moved, it reaches all four edges of the container — over status bar,
        // side rail, bottom bar, and home indicator alike.
        XCTAssertEqual(placed[1].minX, 0, accuracy: 0.5)
        XCTAssertEqual(placed[1].minY, 0, accuracy: 0.5)
        XCTAssertEqual(placed[2].maxX, host.bounds.width, accuracy: 0.5)
        XCTAssertEqual(placed[2].maxY, host.bounds.height, accuracy: 0.5)
        // At the window's foot the grip keeps the size it has...
        XCTAssertEqual(gripped[2].width, placed[2].width, accuracy: 0.5)
        XCTAssertEqual(gripped[2].height, placed[2].height, accuracy: 0.5)
        // ...and from the top-left both grip and pinch can grow to the full container bounds.
        let fullMaxWidth = min(host.bounds.width, (host.bounds.height - 30) * 0.5)
        XCTAssertEqual(gripped[1].width, fullMaxWidth, accuracy: 0.5)
        XCTAssertEqual(gripped[1].height, fullMaxWidth / 0.5 + 30, accuracy: 0.5)
        XCTAssertEqual(pinched[2].width, fullMaxWidth, accuracy: 0.5)
        XCTAssertEqual(pinched[2].height, fullMaxWidth / 0.5 + 30, accuracy: 0.5)
    }

    @available(iOS 26.0, *)
    func testSimulatorAndBrowserPanelsReachAllWindowEdgesInsidePreviewDockWithDuoInsets() async throws {
        let host = try window(color: .white)
        host.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        let bridge = AgentBridge()
        bridge.openSimulatorPreviewFixture()
        let dock = PreviewDockState(store: defaults())
        let root = UIHostingController(rootView: RipulPreviewDockLayout(dock: dock) {
            Color.clear
                .overlay { SimulatorPreviewPanel(state: bridge.simulatorPreview, storageKey: UUID().uuidString).ignoresSafeArea() }
        })
        root.additionalSafeAreaInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 84)
        host.rootViewController = root
        host.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        func panelRoot(in view: UIView) -> RipulFloatingPanelRootView? {
            if let root = view as? RipulFloatingPanelRootView { return root }
            return view.subviews.lazy.compactMap { panelRoot(in: $0) }.first
        }
        let floatingRoot = try XCTUnwrap(panelRoot(in: root.view))
        let rootInWindow = floatingRoot.convert(floatingRoot.bounds, to: host)
        XCTAssertEqual(rootInWindow.minX, 0, accuracy: 1, "Overlay must cover full window leading edge")
        XCTAssertEqual(rootInWindow.minY, 0, accuracy: 1, "Overlay must cover full window top edge")
        XCTAssertEqual(rootInWindow.maxX, host.bounds.width, accuracy: 1, "Overlay must cover full window trailing edge past Duo 84pt side rail")
        XCTAssertEqual(rootInWindow.maxY, host.bounds.height, accuracy: 1, "Overlay must cover full window bottom edge")
    }

    @available(iOS 26.0, *)
    func testPreviewShrinksToFABRestoresSizeAndDisablesHitRegion() async throws {
        let host = try window(color: .green)
        try await Task.sleep(nanoseconds: 200_000_000)
        let state = HostScreenPreviewState(store: defaults()) { host }
        let preview = HostScreenPreviewController(state: state)
        preview.view.backgroundColor = .systemBackground // opaque expanded agent surface
        let overlay = RipulChromeWindow(windowScene: try XCTUnwrap(host.windowScene))
        overlay.frame = host.frame
        overlay.installRoot(preview)
        overlay.isHidden = false
        defer { overlay.isHidden = true; state.setAgentExpanded(false) }
        state.didBecomeActive()
        state.setAgentExpanded(true)
        try await Task.sleep(nanoseconds: 300_000_000)
        func panel(in view: UIView) -> UIView? {
            if let root = view as? RipulFloatingPanelRootView { return root.panelView }
            return view.subviews.lazy.compactMap { panel(in: $0) }.first
        }
        let expandedPanel = try XCTUnwrap(panel(in: preview.view))
        let expandedSize = expandedPanel.bounds.size
        XCTAssertGreaterThan(expandedSize.width, 100)
        XCTAssertEqual(expandedSize.width / expandedSize.height, 0.5, accuracy: 0.02)
        state.isCollapsed = true
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(expandedPanel.bounds.width, 56, accuracy: 1)
        XCTAssertEqual(expandedPanel.bounds.height, 56, accuracy: 1)
        state.isCollapsed = false
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(expandedPanel.bounds.width, expandedSize.width, accuracy: 1)
        XCTAssertEqual(expandedPanel.bounds.height, expandedSize.height, accuracy: 1)
        let attachment = XCTAttachment(image: try XCTUnwrap(overlay.rootViewController?.view.snapshotImageForPreviewTest()))
        attachment.name = "Host screen preview"
        attachment.lifetime = .keepAlways
        add(attachment)
        state.isEnabled = false
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(preview.view.hitTest(CGPoint(x: 40, y: 150), with: nil))
    }
}

private final class PreviewHostingBackground: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { self }
}

private extension UIView {
    func snapshotImageForPreviewTest() -> UIImage {
        UIGraphicsImageRenderer(bounds: bounds).image { _ in drawHierarchy(in: bounds, afterScreenUpdates: false) }
    }
}
#endif
