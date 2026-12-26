import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// How far a slide draws the views it carries from where they rest, as of the
/// frame last drawn. SwiftUI carries out a slide by moving the frames of the
/// UIKit views it carries, not by transforming them (measured on the Duo
/// simulator, 1 November 2026: no transform anywhere up the chain), so a view
/// inside that asks UIKit where it is in its window (`RailGutters`, the
/// composer's resting place) is told where the finger has it. Deciding a
/// layout by that changed the layout under the finger: on an iPhone Duo the
/// chat's back swipe carries it toward the tab rail, and the moment it moved
/// the messages and composer lost 12pt of width and the composer rose 26pt,
/// then all of it sprang back when the swipe was given up (Peter). Such a view
/// takes `x` off what UIKit reports. Plain storage, not observable: writing it
/// as each frame is drawn re-renders nothing. Public for a host's own slide
/// of a screen holding the chat (Home's way back, in the Ripul app), which
/// carries the chat's own slide: the views inside take off both (`total`).
public final class SlideDisplacement {
    public var x: CGFloat = 0
    /// How far a UIKit transform carries the views beyond `x`: the chat pane's live slide
    /// (`NativeChatPerformance.liveSlides`) moves it by transform while SwiftUI holds it near
    /// rest, and `convert(_:to:)` includes transforms.
    package var carried: CGFloat = 0
    /// The slide carrying this one, if any.
    package weak var outer: SlideDisplacement?
    /// How far every slide carrying the view has it from where it rests.
    package var total: CGFloat { x + carried + (outer?.total ?? 0) }
    public init() {}
}
#endif

#if os(iOS)
private struct RipulSlideDisplacementKey: EnvironmentKey {
    static let defaultValue: SlideDisplacement? = nil
}
#endif

#if os(iOS)
extension EnvironmentValues {
    /// The slide carrying this view, if any (see `SlideDisplacement`).
    package var ripulSlideDisplacement: SlideDisplacement? {
        get { self[RipulSlideDisplacementKey.self] }
        set { self[RipulSlideDisplacementKey.self] = newValue }
    }
}
#endif
