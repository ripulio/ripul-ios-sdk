#if os(iOS)
import SwiftUI
import RipulAgent

/// The text sizes Sites uses. A Mac's body text is the size of an iPhone's footnote, so the same
/// role reads too small on one or too large on the other.
enum SiteText {
    #if targetEnvironment(macCatalyst)
    /// A line of a list, a name.
    static let row: RipulTextRole = .body
    /// A setting's label, a control's words.
    static let label: RipulTextRole = .callout
    /// What explains something.
    static let small: RipulTextRole = .subheadline
    static let tiny: RipulTextRole = .caption
    #else
    static let row: RipulTextRole = .subheadline
    static let label: RipulTextRole = .footnote
    static let small: RipulTextRole = .caption
    static let tiny: RipulTextRole = .caption2
    #endif
}

/// What the settings' own name leaves for the button that puts them away. A Mac's stay, and have none.
enum SitePanelRoom {
    #if targetEnvironment(macCatalyst)
    static let close: CGFloat = 0
    #else
    static let close: CGFloat = 34
    #endif
}

/// A line of a list: close together under a pointer, further apart under a finger.
enum SiteRow {
    #if targetEnvironment(macCatalyst)
    static let height: CGFloat = 30, arrow: CGFloat = 20
    #else
    static let height: CGFloat = 40, arrow: CGFloat = 30
    #endif
}

/// A menu that looks like the words or the symbol it is on, not a Mac's grey pop-up button.
struct SitePlainMenu: ViewModifier {
    func body(content: Content) -> some View {
        content.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
    }
}
#endif
