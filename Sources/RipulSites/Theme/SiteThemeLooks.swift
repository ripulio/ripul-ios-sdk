#if os(iOS)
import SwiftUI
import UIKit
import RipulThemeKit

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
#endif
