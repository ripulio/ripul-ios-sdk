import SwiftUI

/// The way back to the screen a root screen was opened from.
///
/// The Ripul app's Home pushes the screens it opens (Peter, 4 November 2026:
/// "When we navigate down from the home screen it's important to maintain the
/// navigation context so we can go back to the place we came from"). Those
/// screens are otherwise roots, whose leading button opens the app's sidebar.
/// With this in the environment that button goes back instead: `GlassTopBar`
/// draws a back chevron where it would draw its sidebar button, and the agent
/// screen does the same for its list. With `includesChat`, the open chat is
/// one the host opened itself, so the chat's back button goes back too, and
/// its swipe back is handed to the host, which carries the whole screen.
@MainActor
public protocol RipulRootBackHandling: AnyObject {
    /// The back button: go back to where the screen was opened from.
    func goBack()
    /// The chat's swipe back, while `includesChat`: how far the finger has
    /// carried it from the left edge.
    func backSwipeChanged(_ offset: CGFloat)
    func backSwipeEnded(offset: CGFloat, velocity: CGFloat)
    func backSwipeCancelled()
}

public struct RipulRootBack: Equatable {
    /// What the back goes to, for its label: "Back to Home".
    public let title: String
    /// The open chat was opened from there too: its back goes there rather
    /// than to the chat list.
    public let includesChat: Bool
    public let handler: any RipulRootBackHandling

    public init(title: String, includesChat: Bool = false, handler: any RipulRootBackHandling) {
        self.title = title
        self.includesChat = includesChat
        self.handler = handler
    }

    /// The symbol a root's sidebar button shows. A bar showing it is a root.
    public static let sidebarSymbol = "line.3.horizontal"

    /// Compared without the handler's state: the environment re-renders the
    /// screens that read it only when where the back goes has changed.
    public static func == (lhs: RipulRootBack, rhs: RipulRootBack) -> Bool {
        lhs.title == rhs.title && lhs.includesChat == rhs.includesChat && lhs.handler === rhs.handler
    }
}

/// The host's way back for the Agents screen, read live. A chat on its own
/// layer (Ripul's `ChatOwnLayer`) is drawn by another hosting controller,
/// with a copy of the host's environment taken when the host last drew it: a
/// way back set after that (a chat opened from Projects) never reached the
/// chat's back button, which went to the list (23 November 2026). The screen
/// reads a source in its body, so it follows the host's changes wherever it
/// is drawn (an `@Observable` source is observed).
@MainActor
public protocol RipulRootBackSource: AnyObject {
    /// Where the Agents screen's back goes now, or nil for its own (the
    /// sidebar, or the chat's list).
    var agentScreenRootBack: RipulRootBack? { get }
}

private struct RipulRootBackKey: EnvironmentKey {
    static let defaultValue: RipulRootBack? = nil
}

private struct RipulRootBackSourceKey: EnvironmentKey {
    static let defaultValue: (any RipulRootBackSource)? = nil
}

extension EnvironmentValues {
    /// Where this root screen goes back to, when it was opened from another
    /// screen rather than from the sidebar or the tab bar (see `RipulRootBack`).
    public var ripulRootBack: RipulRootBack? {
        get { self[RipulRootBackKey.self] }
        set { self[RipulRootBackKey.self] = newValue }
    }

    /// The host's live way back for the Agents screen (`RipulRootBackSource`).
    /// Where a host gives one, the screen takes its way back from it rather
    /// than from `ripulRootBack`.
    public var ripulRootBackSource: (any RipulRootBackSource)? {
        get { self[RipulRootBackSourceKey.self] }
        set { self[RipulRootBackSourceKey.self] = newValue }
    }
}
