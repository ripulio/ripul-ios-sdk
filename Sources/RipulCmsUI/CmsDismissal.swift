import SwiftUI

/// SwiftUI's `dismiss`, read by a small view of its own and kept for whoever closes something with it.
///
/// Whoever reads `dismiss` is drawn again each time anything is pushed over it. Before iOS 26 a view that is, and that opens the
/// next page itself (`navigationDestination`), then goes round for good: on iOS 18.3 a form with steps stopped answering at its
/// first Next (24 December 2026).
@MainActor
final class CmsDismissal {
    fileprivate var action: DismissAction?

    func callAsFunction() { action?() }
}

private struct CmsDismissReader: View {
    let kept: CmsDismissal
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let _: Void = kept.action = dismiss
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

extension View {
    /// What `dismissal()` closes: whatever this view is presented in.
    func cmsDismisses(_ dismissal: CmsDismissal) -> some View {
        background { CmsDismissReader(kept: dismissal) }
    }
}
