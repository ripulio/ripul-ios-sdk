import SwiftUI

private struct ScreenIsShownKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while the screen a view is on is not on screen: a tab behind
    /// another (the app's `HiddenTabHold` sets it). A view that follows
    /// frequent changes, such as the session list's recency, stops following
    /// them while this is false and catches up when it turns true: hidden
    /// screens do no work (docs/main-thread.md, rule 5).
    public var screenIsShown: Bool {
        get { self[ScreenIsShownKey.self] }
        set { self[ScreenIsShownKey.self] = newValue }
    }
}

/// `screenIsShown` for a view whose body need not follow it (`screenShownLeaves`). Its
/// closures read `shown` at the moment they run, and only the small `ScreenShownTracker` it
/// carries depends on the environment value, so a tab switch no longer re-runs the whole body.
@MainActor
final class ScreenShownBox {
    var shown = true
}

/// When the owner's body runs again for a flip of `screenIsShown`.
enum ScreenShownRender {
    /// Never: nothing the body draws depends on it (its closures read the box).
    case never
    /// Only on being shown again, to catch up: hiding needs no render of its own, the next
    /// change the body follows draws it with the box already false.
    case onShown
}

/// Keeps a `ScreenShownBox` equal to `screenIsShown` and, on a flip, runs `onChange` and asks
/// the owner's body to run again by `render`. With `NativeChatPerformance.screenShownLeaves`
/// off the owner runs again on every flip, as when it read the environment value itself; on,
/// only as `policy` says. Measured on tab switches (`tabBench`): each flip re-ran the Agents
/// screen, the session list and the chat whole, 175-300 ms busy per switch on the 15 Pro Max
/// (19 November 2026).
struct ScreenShownTracker: ViewModifier {
    let box: ScreenShownBox
    let policy: ScreenShownRender
    @Binding var renders: Int
    var onChange: ((Bool) -> Void)? = nil
    @Environment(\.screenIsShown) private var shown

    func body(content: Content) -> some View {
        // Before anything the owner lays out runs, so its closures see the right value from
        // the first render.
        let _ = { box.shown = shown }()
        content.onChange(of: shown) { _, now in
            box.shown = now
            let leaves = NativeChatPerformance.isEnabled(.screenShownLeaves)
            if !leaves || (policy == .onShown && now) { renders &+= 1 }
            onChange?(now)
        }
    }
}

extension View {
    /// See `ScreenShownTracker`.
    func screenShownTracker(_ box: ScreenShownBox, policy: ScreenShownRender, renders: Binding<Int>,
                            onChange: ((Bool) -> Void)? = nil) -> some View {
        modifier(ScreenShownTracker(box: box, policy: policy, renders: renders, onChange: onChange))
    }
}
