import SwiftUI

extension View {
    /// `onChange(of:)`, for something that has to end up matching the value.
    ///
    /// SwiftUI runs a view's `onChange` action once in a frame. A value that changes twice before the frame is
    /// drawn has its second change dropped, with only a line in the system's log ("onChange(of:) action tried to
    /// update multiple times per frame"), and what the action keeps then stays at the first value until something
    /// else changes. Ripul's left-hand menu opened without Sites that way: that the account is an admin, and the
    /// rows an admin has, came in one frame (B170, 23 December 2026).
    ///
    /// The action runs as `onChange` has it, at once and in the change's own transaction. A change SwiftUI dropped
    /// is taken on the next turn.
    public func onSettledChange<Value: Equatable>(of value: Value,
                                                  perform action: @escaping @MainActor (Value) -> Void) -> some View {
        modifier(SettledChange(value: value, action: action))
    }
}

private struct SettledChange<Value: Equatable>: ViewModifier {
    let value: Value
    let action: @MainActor (Value) -> Void
    @State private var memory = SettledChangeMemory<Value>()

    func body(content: Content) -> some View {
        let _ = memory.look(at: value, action)
        content.onChange(of: value) { [memory] _, next in memory.give(next) }
    }
}

/// The value and the action of a view's last look, and the value the action was last given. A reference, so
/// keeping them changes no state and draws nothing.
@MainActor
final class SettledChangeMemory<Value: Equatable> {
    private var value: Value?
    private var given: Value?
    private var action: (@MainActor (Value) -> Void)?
    private var looked = false
    private var settling = false

    /// Every look at the view, before SwiftUI says whether anything changed. The first is where it starts from.
    func look(at value: Value, _ action: @escaping @MainActor (Value) -> Void) {
        if !looked { given = value; looked = true }
        self.value = value
        self.action = action
        guard value != given, !settling else { return }
        settling = true
        DispatchQueue.main.async { [weak self] in self?.settle() }
    }

    func give(_ next: Value) {
        given = next
        action?(next)
    }

    /// By now `onChange` has run for the value, or never will.
    private func settle() {
        settling = false
        if let value, value != given { give(value) }
    }
}
