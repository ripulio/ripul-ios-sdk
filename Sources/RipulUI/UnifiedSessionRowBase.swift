import SwiftUI

/// An animation that runs only while the session list can be seen: a new tool
/// coming into a row, rows changing places. On an iPhone the list stays in
/// place behind an open chat, where it would animate every tool event unseen
/// (on 18 October 2026 a phone saw 43-83 a minute). A modifier of its own, so
/// that the list being covered or uncovered re-evaluates this and not the rows.
struct WhileSessionListSeenAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @State private var wasSeen = false

    func body(content: Content) -> some View {
        // Require `wasSeen` as well as `listCanBeSeen`: when a hidden list is
        // uncovered (e.g. a deep link landing on the sessions list, or swiping
        // back from a chat), `listCanBeSeen` flips false -> true in the same
        // pass that `ListWhileHidden` flushes every row change accumulated
        // while hidden. Animating that catch-up pass runs a 350-row animated
        // `UICollectionView` batch diff on the uncover frame; snapping on
        // uncover and arming `wasSeen` afterwards keeps live seen animations.
        content
            .animation(listCanBeSeen && wasSeen ? animation : nil, value: value)
            .onAppear { wasSeen = listCanBeSeen }
            .onChange(of: listCanBeSeen) { _, seen in wasSeen = seen }
    }
}

extension View {
    /// `animation(_:value:)`, while the session list can be seen.
    package func animationWhileSessionListSeen<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(WhileSessionListSeenAnimation(animation: animation, value: value))
    }
}

/// A symbol that changes replaces itself with the symbol effect, while the
/// session list can be seen. The effect runs on every change whatever the
/// transaction says, and behind an open chat on an iPhone it ran unseen on every
/// tool event: in the families harness, three rows getting a tool every 0.75 s
/// cost 2.2 s of the app's processor and 1.7 s of the render server's in 30 s
/// (23 October 2026). A modifier of its own, like the animations above.
package struct SymbolReplaceWhileSessionListSeen: ViewModifier {
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen

    package func body(content: Content) -> some View {
        content.contentTransition(listCanBeSeen ? .symbolEffect(.replace) : .identity)
    }

    package init() {
    }
}

private struct SessionListCanBeSeenKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while something covers the whole session list (a chat, on a
    /// narrow screen). Looping decorations in the list stop for that long.
    public var ripulSessionListCanBeSeen: Bool {
        get { self[SessionListCanBeSeenKey.self] }
        set { self[SessionListCanBeSeenKey.self] = newValue }
    }
}
