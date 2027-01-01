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

/// What the site's cards stand on, for a box of a layout that is one (`surface: "card"`): the default card style's fill, corners, line and shadow.
struct CmsCardGround {
    let fill: Color
    /// The site's gradient stands in its place.
    let hasGradient: Bool
    let corner: CGFloat
    let line: Color?
    let lineWidth: CGFloat
    let shadow: CmsCardShadow?
}

extension CmsPortalTheme {
    /// Nil on Ripul's own screens, whose cards are their own.
    var cardGround: CmsCardGround? {
        guard let spec = cardSurfaceSpec else { return nil }
        let line = spec.object("border"), width = line?.double("width") ?? 0
        return .init(fill: resolve(spec.string("fill")) ?? paper, hasGradient: spec.bool("gradient") == true, corner: spec.double("cornerRadius") ?? cardRadius,
                     line: width > 0 ? resolve(line?.string("color")) : nil, lineWidth: width, shadow: shadow(spec.object("shadow")))
    }

    private func shadow(_ spec: [String: CmsJSON]?) -> CmsCardShadow? {
        let opacity = spec?.double("opacity") ?? 0, radius = spec?.double("radius") ?? 0
        guard opacity > 0, radius > 0 else { return nil }
        return .init(color: (resolve(spec?.string("color")) ?? textPrimary).opacity(min(1, opacity)), radius: radius, y: spec?.double("offsetY") ?? 0)
    }

    /// Nil where a card can be told from the page by its colour, where the site's cards have no shadow, and on Ripul's own screens.
    var cardShadow: CmsCardShadow? {
        pageIsPaper ? shadow(cardSurfaceSpec?.object("shadow")) : nil
    }

    /// For a block's frame: one in paper is a card.
    func cardShadow(under fill: String?) -> CmsCardShadow? { Self.isPaper(fill) ? cardShadow : nil }
    static func isPaper(_ fill: String?) -> Bool { ["color.paper", "paper"].contains(fill) }
}

extension View {
    func cmsCardShadow(_ shadow: CmsCardShadow?) -> some View {
        self.shadow(color: shadow?.color ?? .clear, radius: shadow?.radius ?? 0, y: shadow?.y ?? 0)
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
