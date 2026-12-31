import RipulCmsCore
import SwiftUI

/// The shadow the site's cards have (`cardStyles`, the default one's). On a page of the cards' own colour whatever stands in paper is seen by
/// its shadow alone, so a block that draws a card of its own there has the same one. It had none, and a site whose pages went from grey to
/// white lost the edges of its settings and its sections (31 December 2026).
struct CmsCardShadow: Equatable {
    let color: Color
    let radius: CGFloat
    let y: CGFloat
}

extension CmsPortalTheme {
    /// Nil where a card can be told from the page by its colour, where the site's cards have no shadow, and on Ripul's own screens.
    var cardShadow: CmsCardShadow? {
        guard pageIsPaper, let shadow = cardShadowSpec else { return nil }
        let opacity = shadow.double("opacity") ?? 0, radius = shadow.double("radius") ?? 0
        guard opacity > 0, radius > 0 else { return nil }
        let ink = resolve(shadow.string("color")) ?? textPrimary
        return .init(color: ink.opacity(min(1, opacity)), radius: radius, y: shadow.double("offsetY") ?? 0)
    }

    /// For a block's frame: one in paper is a card.
    func cardShadow(under fill: String?) -> CmsCardShadow? { ["color.paper", "paper"].contains(fill) ? cardShadow : nil }
}

extension View {
    func cmsCardShadow(_ shadow: CmsCardShadow?) -> some View {
        self.shadow(color: shadow?.color ?? .clear, radius: shadow?.radius ?? 0, y: shadow?.y ?? 0)
    }

    /// Under a setting: the system's own colour for a group of rows, and the site's corners and shadow.
    func cmsSettingCard(_ theme: CmsPortalTheme) -> some View {
        background {
            RoundedRectangle(cornerRadius: theme.cardShadow == nil ? 12 : theme.cardRadius, style: .continuous)
                .fill(Color.ripul(system: .secondarySystemGroupedBackground)).cmsCardShadow(theme.cardShadow)
        }
    }

    /// A block's own card.
    func cmsPaperCard(_ theme: CmsPortalTheme, radius: CGFloat? = nil) -> some View {
        background { RoundedRectangle(cornerRadius: radius ?? theme.cardRadius, style: .continuous).fill(theme.paper).cmsCardShadow(theme.cardShadow) }
    }
}

extension CmsRuntime {
    /// How the site's cards look, for a block that draws a card or a card's words of its own. Nil where the site says nothing of its cards: such
    /// a block then looks as it always has.
    var siteCards: CmsResolvedCardStyle? {
        guard let name = themeConfig?.defaultCardStyle, CmsCardStyles.exists(name, config: themeConfig) else { return nil }
        return CmsResolvedCardStyle(config: themeConfig, block: nil, theme: theme)
    }
}

/// Words in one of a card style's looks (`title`, `body`, `eyebrow`), growing with the person's text size.
struct CmsCardWords: ViewModifier {
    let style: CmsResolvedCardStyle
    let look: String

    func body(content: Content) -> some View {
        content
            .modifier(CmsScaledFont(theme: style.theme, size: style.number(look, "size"),
                                    weight: CmsTypography.weight(css: Double(style.number(look, "weight"))),
                                    relativeTo: look == "title" ? .headline : .body))
            .foregroundStyle(style.color(look, "color"))
    }
}
