#if os(iOS)
import SwiftUI
import UIKit
import RipulAgent

/// The text sizes Sites uses. A Mac's body text is the size of an iPhone's footnote, so the same
/// role reads too small on one or too large on the other.
enum SiteText {
    /// A line of a list, a name.
    static let row: RipulTextRole = .body
    #if targetEnvironment(macCatalyst)
    /// A setting's name, and what it is set to.
    static let setting: RipulTextRole = .callout
    /// What a button or a notice says.
    static let label: RipulTextRole = .callout
    /// What explains something.
    static let small: RipulTextRole = .subheadline
    /// A site's name on its card, which on a phone is too narrow for "Bookings · autumn layout" in one line.
    static let name = row, nameLines = 1
    #else
    static let setting: RipulTextRole = .body
    static let label: RipulTextRole = .subheadline
    static let small: RipulTextRole = .footnote
    static let name = label, nameLines = 2
    #endif
    static let tiny: RipulTextRole = .caption
}

/// What the settings' own name leaves for the button that puts them away. A Mac's stay, and have none.
enum SitePanelRoom {
    #if targetEnvironment(macCatalyst)
    static let close: CGFloat = 0
    #else
    static let close: CGFloat = 40
    #endif
}

/// A line of a list: close together under a pointer, further apart under a finger.
enum SiteRow {
    #if targetEnvironment(macCatalyst)
    static let height: CGFloat = 30, arrow: CGFloat = 20
    #else
    static let height: CGFloat = 44, arrow: CGFloat = 30
    #endif
}

/// What the settings stand on. On an iPhone they are over a page, so in the dark they take the lighter of
/// iOS's two sets of colours, as its own sheets do: the darker ones are lost on a dark page.
enum SiteShade {
    static var ground: Color { raised(.surfaceSunken) }
    static var card: Color { raised(.surface) }

    private static func raised(_ role: RipulColorRole) -> Color {
        #if targetEnvironment(macCatalyst)
        return .ripul(role)
        #else
        let colour = UIColor.ripul(role)
        return Color(uiColor: UIColor { colour.resolvedColor(with: $0.modifyingTraits { $0.userInterfaceLevel = .elevated }) }) // theme-exempt: the theme's own colour, as a sheet has it
        #endif
    }
}

/// A symbol on a square of the accent, in front of a name.
struct SiteSymbolTile: View {
    let symbol: String
    var isLarge = false

    #if targetEnvironment(macCatalyst)
    private var size: CGFloat { isLarge ? 30 : 20 }
    #else
    private var size: CGFloat { isLarge ? 40 : 28 }
    #endif

    var body: some View {
        Image(systemName: symbol)
            .font(.ripul(isLarge ? .title3 : SiteText.small, weight: .semibold))
            .foregroundStyle(.ripul(.accent))
            .frame(width: size, height: size)
            .background(Color.ripul(.accent).opacity(0.14), in: .rect(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Dims under a finger. For a button drawn whole, which has nothing of the system's to do it.
struct SitePressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.45 : 1) }
}

/// A menu that looks like the words or the symbol it is on, not a Mac's grey pop-up button.
struct SitePlainMenu: ViewModifier {
    func body(content: Content) -> some View {
        content.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
    }
}
#endif
