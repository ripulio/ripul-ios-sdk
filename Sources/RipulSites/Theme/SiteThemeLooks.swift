#if os(iOS)
import SwiftUI
import UIKit
import RipulAgent

/// A card in the theme's panel, as iOS's own grouped lists have them. A block's settings are in one of those,
/// in the same place, and the two share their measures (`SitePanelRoom`). These are plain views, as a slider
/// has what is in them drawn again at every step.
struct SiteThemeCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SiteShade.card, in: .rect(cornerRadius: SitePanelRoom.corner, style: .continuous))
    }
}

extension View {
    /// One line of a card.
    func siteThemeLine() -> some View { modifier(SiteSettingLine()).padding(.horizontal, SitePanelRoom.line) }
}

/// Between two lines of a card.
struct SiteThemeRule: View {
    var body: some View { Divider().padding(.horizontal, SitePanelRoom.line) }
}

/// What a card is about, on its first line.
struct SiteThemeTitle: View {
    let words: LocalizedStringKey
    let symbol: String

    init(_ words: LocalizedStringKey, _ symbol: String) { (self.words, self.symbol) = (words, symbol) }

    var body: some View {
        SiteSymbolTile(symbol: symbol)
        Text(words).font(.ripul(SiteText.setting, weight: .semibold)).foregroundStyle(.ripul(.text))
        Spacer(minLength: 0)
    }
}

/// Something to do, on a line of its own. The whole line takes the press.
struct SiteThemeAction<Icon: View>: View {
    let words: LocalizedStringKey
    let act: () -> Void
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        Button(action: act) {
            HStack(spacing: 10) {
                icon().frame(width: SiteSymbolTile.small)
                Text(words)
                Spacer(minLength: 0)
            }
            .font(.ripul(SiteText.setting))
            .foregroundStyle(.ripul(.accent))
            .siteThemeLine()
            .contentShape(Rectangle())
        }
        .buttonStyle(SitePressed())
    }
}

extension SiteThemeAction where Icon == Image {
    init(_ words: LocalizedStringKey, _ symbol: String, act: @escaping () -> Void) {
        self.init(words: words, act: act) { Image(systemName: symbol) }
    }
}

/// A button that stands on the panel itself, as those that move and hide a block do.
struct SiteThemeTile: ViewModifier {
    var isHeld = false

    func body(content: Content) -> some View {
        content
            .font(.ripul(SiteText.label, weight: .medium))
            .foregroundStyle(.ripul(.accent))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: SiteRow.height)
            .background(Color.ripul(.accent).opacity(isHeld ? 0.22 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .background(SiteShade.card, in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Does something for as long as it is held.
struct SiteHoldButton: View {
    let title: LocalizedStringKey
    let isHeld: Bool
    let hold: (Bool) -> Void
    @GestureState private var isDown = false

    var body: some View {
        Text(title)
            .modifier(SiteThemeTile(isHeld: isHeld))
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, down, _ in down = true })
            .onChange(of: isDown) { _, down in hold(down) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { hold(!isHeld) }
            .accessibilityIdentifier("Sites.theme.hold")
    }
}

/// Something the theme colours, or one of its colours: its name to press, with the colour it has.
struct SiteChip: View {
    let title: String
    let css: String?
    /// In a card, and not on the panel itself.
    var isOnCard = false
    let press: () -> Void

    #if targetEnvironment(macCatalyst)
    private static let height: CGFloat = 22, side: CGFloat = 7, dot: CGFloat = 11
    #else
    private static let height: CGFloat = 34, side: CGFloat = 10, dot: CGFloat = 16
    #endif

    var body: some View {
        Button(action: press) {
            HStack(spacing: 6) {
                SiteThemeSwatch(css: css, size: Self.dot)
                Text(verbatim: title).font(.ripul(SiteText.label)).foregroundStyle(.ripul(.text)).lineLimit(1)
            }
            .padding(.horizontal, Self.side)
            .frame(minHeight: Self.height)
            .background(isOnCard ? Color.ripul(system: .tertiarySystemFill) : SiteShade.card, in: .rect(cornerRadius: Self.height * 0.3, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(SitePressed())
    }
}

/// One after another, onto the next line when there is no room.
struct SiteFlow: Layout {
    var spacing: CGFloat = 6

    private func places(_ subviews: Subviews, in width: CGFloat) -> (places: [CGRect], size: CGSize) {
        var places: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            // Half a point to spare: it is placed in the width it asked for, which may come back rounded.
            if x > 0, x + size.width > width + 0.5 { (x, y, line) = (0, y + line + spacing, 0) }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            (line, widest) = (max(line, size.height), max(widest, x - spacing))
        }
        return (places, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(subviews, in: proposal.width ?? .greatestFiniteMagnitude).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(subviews, in: bounds.width).places) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}
#endif
