#if os(iOS)
import SwiftUI
import UIKit
import RipulThemeKit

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

/// The room things have in the settings, whichever tool's they are.
enum SitePanelRoom {
    #if targetEnvironment(macCatalyst)
    /// What their own name leaves for the button that puts them away. A Mac's stay, and have none.
    static let close: CGFloat = 0
    /// From the panel's edge to its cards, from one card to the next, and from a card's edge to its words.
    static let side: CGFloat = 10, gap: CGFloat = 8, line: CGFloat = 10
    /// How round iOS's own lists have the corners of a card.
    static let corner: CGFloat = 12
    #else
    static let close: CGFloat = 40
    static let side: CGFloat = 12, gap: CGFloat = 10, line: CGFloat = 14
    static var corner: CGFloat { if #available(iOS 26.0, *) { 26 } else { 10 } }
    #endif
}

extension EnvironmentValues {
    /// How much of the settings' foot an iPhone's home bar lies over.
    @Entry var siteHomeBar: CGFloat = 0
    /// The keyboard is up, and the settings have little room over it.
    @Entry var siteIsTyping = false
    /// The settings stand beside the page and never go, as on an open Duo, where nothing else shows what there is to pick. So their
    /// panel has the tool's list on its other side: the page's outline, or the theme's fonts and colours.
    @Entry var siteTurnsOver = false
}

extension View {
    /// What is scrolled goes under the name of what it is about, and not up against it.
    func goesUnderItsName() -> some View {
        overlay(alignment: .top) {
            LinearGradient(colors: [SiteShade.ground, SiteShade.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10).allowsHitTesting(false)
        }
    }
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
    static let small: CGFloat = 20, large: CGFloat = 30
    #else
    static let small: CGFloat = 28, large: CGFloat = 40
    #endif
    private var size: CGFloat { isLarge ? Self.large : Self.small }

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
