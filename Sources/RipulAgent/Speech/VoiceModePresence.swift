import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Where the rest of the app finds a voice conversation that is under way.
///
/// The controller belongs to the chat view, so the compact panel that says
/// "listening" was drawn inside the chat and nowhere else. That was enough
/// while voice mode only ever talked to the agent in the chat on screen. A
/// command session is used to move around the app, and on the chat list the
/// microphone was live with nothing on screen to say so (Peter, 10 October
/// 2026). So the chat view announces its controller here, and a host that
/// installs `voiceModeFloatingPanel()` at its root draws the compact panel
/// over every screen instead.
@MainActor
public final class VoiceModePresence: ObservableObject {
    public static let shared = VoiceModePresence()

    /// The conversation under way, if there is one.
    @Published public private(set) var controller: VoiceModeController?
    var tokenProvider: (() -> String?)?

    /// Whether a host has installed the floating panel. While it has, the chat
    /// view leaves the compact panel to it, so there is one panel, not two.
    /// A host that has not keeps the panel where it always was, in the chat.
    public private(set) var floats = false

    private init() {}

    func began(_ controller: VoiceModeController, tokenProvider: (() -> String?)?) {
        self.tokenProvider = tokenProvider
        if self.controller !== controller { self.controller = controller }
        #if os(iOS)
        if floats { VoiceModePanelWindow.show(controller, tokenProvider: tokenProvider) }
        #endif
    }

    func ended(_ controller: VoiceModeController) {
        guard self.controller === controller else { return }
        self.controller = nil
        tokenProvider = nil
        #if os(iOS)
        VoiceModePanelWindow.hide()
        #endif
    }

    fileprivate func installed() {
        floats = true
        #if os(iOS)
        if let controller, VoiceModePanelWindow.window == nil {
            VoiceModePanelWindow.show(controller, tokenProvider: tokenProvider)
        }
        #endif
    }
}

/// Draws the compact voice panel over every screen for as long as a conversation is under
/// way in compact form.
///
/// On iOS the panel has a window of its own (`VoiceModePanelWindow`), made when a conversation
/// begins and dropped when it ends. As an overlay on the root it was covered by every screen
/// hosted above that root: the chat on its own layer and the session list in its own host, so
/// the compact panel showed nowhere at all (Test iPhone 12, 20 November 2026). Elsewhere it
/// stays an overlay.
private struct VoiceModeFloatingPanel: ViewModifier {
    #if os(iOS)
    func body(content: Content) -> some View {
        // Nothing observed here: the window is shown and hidden by `began` and `ended`.
        content.onAppear { VoiceModePresence.shared.installed() }
    }
    #else
    @ObservedObject private var presence = VoiceModePresence.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let controller = presence.controller {
                    FloatingCompactPanel(controller: controller, tokenProvider: presence.tokenProvider)
                }
            }
            .onAppear { presence.installed() }
    }
    #endif
}

#if os(iOS)
/// The compact voice panel's own window: above the app's (normal + 1, as the Waiting on You
/// button's), non-key, taking only the panel's touches, and there only while a conversation is.
@MainActor
enum VoiceModePanelWindow {
    static private(set) var window: PanelWindow?

    static func show(_ controller: VoiceModeController, tokenProvider: (() -> String?)?) {
        guard let scene = targetScene() else { return }
        show(controller, tokenProvider: tokenProvider, in: scene)
    }

    private static func targetScene() -> UIWindowScene? {
        if let scene = RipulChrome.appWindow()?.windowScene { return scene }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    static func show(_ controller: VoiceModeController, tokenProvider: (() -> String?)?, in scene: UIWindowScene) {
        hide()
        let next = PanelWindow(windowScene: scene)
        next.controller = controller
        next.accessibilityIdentifier = "VoiceMode.floatingPanelWindow"
        next.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        next.backgroundColor = .clear
        // Where the panel is, for the Waiting on You button to keep clear of, as it keeps
        // clear of the chat's composer (`ComposerAvoidance`): both stay visible.
        let marker = UIView()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        let panel = FloatingCompactPanel(controller: controller, tokenProvider: tokenProvider) { [weak next, weak marker] frame in
            next?.panelFrame = frame
            guard let marker else { return }
            if frame.isEmpty {
                ComposerAvoidance.remove(marker)
            } else {
                marker.frame = frame
                ComposerAvoidance.update(marker)
            }
        }
        let host = UIHostingController(rootView: panel.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom))
        host.view.backgroundColor = .clear
        next.installRoot(host)
        next.addSubview(marker)
        next.isHidden = false
        window = next
        self.marker = marker
    }

    static func hide() {
        if let marker { ComposerAvoidance.remove(marker) }
        marker = nil
        window?.panelFrame = .zero
        window?.relinquishKey()
        window?.isHidden = true
        window = nil
    }

    private static var marker: UIView?

    final class PanelWindow: RipulChromeWindow {
        weak var controller: VoiceModeController?
        /// The compact capsule's frame in this window's coordinates; empty when hidden or fullscreen.
        var panelFrame: CGRect = .zero

        override var acceptsPresentation: Bool { false }

        /// Only the compact panel (or a sheet presented from it, such as Voice Settings) takes
        /// touches; everything else passes through to the app beneath — including while voice
        /// mode is fullscreen (`VoiceModeOverlay` lives in the app window). Do not reject
        /// `hit === rootViewController?.view`: pure SwiftUI buttons inside a `UIHostingController`
        /// hit-test to the hosting view itself.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let presented = rootViewController?.presentedViewController, !presented.isBeingDismissed {
                return super.hitTest(point, with: event)
            }
            guard let controller, controller.isActive, controller.presentation == .compact,
                  !panelFrame.isEmpty, panelFrame.contains(point) else {
                return nil
            }
            return super.hitTest(point, with: event)
        }
    }
}
#endif

/// Observes the controller itself, which the presence only points at.
private struct FloatingCompactPanel: View {
    @ObservedObject var controller: VoiceModeController
    var tokenProvider: (() -> String?)?
    /// The panel's frame in its window as it changes, and empty when it goes.
    var onFrame: ((CGRect) -> Void)? = nil

    var body: some View {
        if controller.isActive, controller.presentation == .compact {
            VoiceModeCompactPanel(controller: controller, tokenProvider: tokenProvider, onCapsuleFrame: onFrame)
                .onDisappear { onFrame?(.zero) }
                // Where it sat in the chat: clear of the composer.
                .padding(.bottom, 92)
                .transition(.opacity)
        }
    }
}

public extension View {
    /// Attach once, at the root of the app's window. The compact voice panel
    /// then floats over every screen, not only the chat it was started in.
    func voiceModeFloatingPanel() -> some View { modifier(VoiceModeFloatingPanel()) }
}
