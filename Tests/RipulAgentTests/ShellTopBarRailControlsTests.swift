import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class ShellTopBarRailControlsTests: XCTestCase {
    private func makeSpec(
        leadingIcon: String = "chevron.left",
        showLeading: Bool = true,
        actionIcon: String? = nil,
        actionLabel: String? = nil,
        showsMenu: Bool = true,
        hasTrailingOuter: Bool = false,
        hidden: Bool = false
    ) -> RipulShellTopBarSpec {
        RipulShellTopBarSpec(
            title: "3.1 Project",
            subtitle: nil,
            scope: nil,
            leadingIcon: leadingIcon,
            showLeading: showLeading,
            leadingIdentifier: "AgentScreen.topBar.leadingButton",
            leadingAccessibilityLabel: "Back to sessions",
            screenKey: "chat",
            actionIcon: actionIcon,
            actionLabel: actionLabel,
            centerInPill: true,
            centerOwnsPadding: true,
            centerExpanded: false,
            centerIdentifier: "RipulAgentScreen.chatTitleMorphLozenge",
            centerInset: 56,
            switcherEnabled: true,
            showsMenu: showsMenu,
            menuKey: "k1",
            hasCustomCenter: true,
            hasTrailingAccessory: false,
            hasTrailingOuter: hasTrailingOuter,
            hasScreenTip: false,
            usesRailGutters: true,
            hidden: hidden,
            customRevision: "rev1",
            closures: RipulShellTopBarClosures(
                onLeading: showLeading ? {} : nil,
                onAction: actionIcon != nil ? {} : nil,
                onMenuOpen: nil,
                onTapTitle: nil,
                onDoubleTapTitle: nil,
                screenTip: nil,
                customCenter: { AnyView(Text("3.1 Project")) },
                trailingAccessory: nil,
                trailingOuter: hasTrailingOuter ? { AnyView(EmptyView()) } : nil,
                menu: { AnyView(Button("Session Info") {}) }
            )
        )
    }

    func testRailControlsExposeChatButtonsOnlyWhenRouteIsRailHosted() throws {
        guard #available(macOS 14.0, iOS 17.0, *) else { throw XCTSkip("Requires macOS 14 / iOS 17") }
        let host = RipulShellTopBarHost()
        host.enabled = true
        host.activeRoute = "agent"
        let id = UUID()
        host.publish(makeSpec(actionIcon: "bubble.left.and.text.bubble.right", actionLabel: "Topics"), sourceId: id, for: "agent")

        // Before opting the route into the Duo side rail, no rail controls are emitted.
        XCTAssertNil(host.railControls(for: "agent"))

        // Opting the route in exposes Back + Topics + Overflow Menu (3 buttons).
        host.railHostedRoutes = ["agent"]
        let roomControls = try XCTUnwrap(host.railControls(for: "agent"))
        XCTAssertEqual(roomControls.leadingIcon, "chevron.left")
        XCTAssertEqual(roomControls.actionIcon, "bubble.left.and.text.bubble.right")
        XCTAssertTrue(roomControls.showsMenu)
        XCTAssertEqual(roomControls.buttonCount, 3)

        // Switching to a regular chat (no Topics button) drops cleanly to 2 buttons (Back + Menu).
        host.publish(makeSpec(actionIcon: nil), sourceId: id, for: "agent")
        let chatControls = try XCTUnwrap(host.railControls(for: "agent"))
        XCTAssertNil(chatControls.actionIcon)
        XCTAssertEqual(chatControls.buttonCount, 2)

        // Returning to list mode (hidden spec) clears chat rail controls so listControls takes over.
        host.publish(makeSpec(hidden: true), sourceId: id, for: "agent")
        XCTAssertNil(host.railControls(for: "agent"))

        // Overlaid host accessory (e.g. WAC minimize button) keeps the bar horizontal, never moves to rail.
        host.publish(makeSpec(hasTrailingOuter: true), sourceId: id, for: "agent")
        XCTAssertNil(host.railControls(for: "agent"))
    }
}
