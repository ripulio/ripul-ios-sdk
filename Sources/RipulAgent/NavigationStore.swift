import Foundation
import Observation

/// Per-session navigation spinner cell so setting or clearing
/// `NavigationStore.navigatingToSessionId` only invalidates the one row that
/// started or finished navigating instead of the whole `GlassSessionsList`.
@MainActor
@Observable
private final class SessionNavigationCell {
    var isNavigating = false
}

/// How a chat shows the agent's thinking: the web's `showThinking` setting
/// (`FlowSettings`), which every chat view on the device follows.
public enum ThinkingDisplayMode: String, CaseIterable, Sendable {
    /// Not shown.
    case none
    /// A lozenge that opens the thinking when tapped.
    case folded
    /// Shown in full where it happened. The web's default.
    case open

    /// The setting as the page stores it. Anything else reads as `open`, as
    /// the web's `normalizeThinkingMode` reads it.
    public init(setting: String?) {
        self = setting.flatMap(Self.init(rawValue:)) ?? .open
    }
}

/// Leaf ObservableObject for navigation + model-display state.
///
/// Extracted off AgentBridge so that session-navigation gestures and
/// thinking-mode changes don't fire bridge.objectWillChange — which would
/// otherwise re-render every view that observes the full 53-field bridge,
/// including the WKWebView host (AgentView) and all session-list containers.
///
/// Same pattern as SessionListStore and ChatStatusStore.
@MainActor
public final class NavigationStore: ObservableObject {
    /// Set while a session-switch slide animation is in flight; cleared once
    /// the animation completes. Session list rows use this to keep their
    /// spinner running through the full sweep, not just until focusSession starts.
    @Published public var navigatingToSessionId: String? = nil {
        didSet {
            guard oldValue != navigatingToSessionId else { return }
            if let oldValue, !oldValue.isEmpty, let cell = navigationCells[oldValue] {
                cell.isNavigating = false
            }
            if let current = navigatingToSessionId, !current.isEmpty {
                navigationCell(for: current).isNavigating = true
            }
        }
    }

    private var navigationCells: [String: SessionNavigationCell] = [:]

    private func navigationCell(for sessionId: String) -> SessionNavigationCell {
        if let existing = navigationCells[sessionId] { return existing }
        let created = SessionNavigationCell()
        created.isNavigating = (navigatingToSessionId == sessionId)
        navigationCells[sessionId] = created
        return created
    }

    /// Fine-grained per-row navigation check: when `observed` is true, subscribes
    /// only to the cell(s) for this row's IDs rather than `objectWillChange`.
    public func isNavigating(sessionId: String, ripulSessionId: String?, observed: Bool = true) -> Bool {
        if !observed {
            guard let current = navigatingToSessionId, !current.isEmpty else { return false }
            return current == sessionId || current == ripulSessionId
        }
        var active = navigationCell(for: sessionId).isNavigating
        if let ripulSessionId, !ripulSessionId.isEmpty, ripulSessionId != sessionId {
            if navigationCell(for: ripulSessionId).isNavigating {
                active = true
            }
        }
        return active
    }

    /// How thinking is displayed: "none", "folded", or "open", as the page
    /// stores it. Starts at the web's default until the page (or the value
    /// the bridge remembered from it) says otherwise.
    @Published public var showThinkingMode: String = ThinkingDisplayMode.open.rawValue

    /// `showThinkingMode`, read the way the web reads it.
    public var thinkingDisplayMode: ThinkingDisplayMode { ThinkingDisplayMode(setting: showThinkingMode) }

    /// How working screenshots (tool-result images the agent inspected for its
    /// own checks, not deliberate `presentImages`) are displayed: "none",
    /// "folded", or "open". Independent of Thinking and Status updates.
    @Published public var showWorkingImagesMode: String = ThinkingDisplayMode.open.rawValue

    /// `showWorkingImagesMode`, parsed as a display mode.
    public var workingImagesDisplayMode: ThinkingDisplayMode { ThinkingDisplayMode(setting: showWorkingImagesMode) }

    /// How mid-turn working status updates (progress narration that is not a
    /// direct reply to the user) are displayed: "none", "folded", or "open".
    @Published public var showStatusUpdatesMode: String = ThinkingDisplayMode.open.rawValue

    /// `showStatusUpdatesMode`, parsed as a display mode.
    public var statusUpdatesDisplayMode: ThinkingDisplayMode { ThinkingDisplayMode(setting: showStatusUpdatesMode) }

    public init() {}
}
