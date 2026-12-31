import MarkdownUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A markdown block in the site's text styles, as the web's MarkdownBlock: its
/// text in the block's typography (else the site's body1), the source's headings
/// in the site's h1–h6 (in the block's own colour when it sets one, never its
/// alignment), and the theme's paragraph spacing after paragraphs and lists (half
/// after headings). Nil when nothing of the site's applies: the block keeps the
/// renderer's own look, as the web's does.
struct CmsSiteMarkdown {
    let body: CmsSiteText
    let headings: [Int: CmsSiteText]
    /// The block's own colour, which its headings take too.
    let ownColour: String?
    /// Points after a paragraph or list.
    let spacing: CGFloat?
    let linkColour: String?

    init?(typography: [String: CmsJSON]?, config: CmsPortalThemeConfig.Typography?, linkColour: String?, viewport: CGFloat) {
        guard let body = CmsSiteText.resolve(typography: typography, element: "p", styles: config?.styles, viewport: viewport) else { return nil }
        self.body = body
        var headings: [Int: CmsSiteText] = [:]
        for level in 1...6 where config?.styles?["h\(level)"] != nil {
            if var h = CmsSiteText.resolve(typography: ["variant": .string("h\(level)")], element: "h\(level)",
                                            styles: config?.styles, viewport: viewport) {
                h.align = nil
                headings[level] = h
            }
        }
        self.headings = headings
        ownColour = typography?.string("color")
        let size = body.size ?? 16
        spacing = CmsCssLength.points(config?.paragraphSpacing, viewport: viewport, base: size)
        self.linkColour = linkColour.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Dynamic Type: the site's points scaled as the body text style is.
    private static func scaled(_ points: CGFloat) -> CGFloat {
        #if os(iOS)
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: points)
        #else
        return points
        #endif
    }

    /// `fonts`: the site's theme, whose typefaces are for text whose style names none, as on the web.
    @MainActor
    func theme(colour: (String?) -> Color?, fallback: Color, link siteLink: Color? = nil, fonts: CmsPortalTheme? = nil) -> Theme {
        let bodyColour = body.color.flatMap { colour($0) } ?? fallback
        let bodySize = Self.scaled(body.size ?? 16)
        let bodyWeight = CmsTypography.weight(css: body.weight ?? 400)
        // One a style names goes by its family, and the site's by the very font: a family of one file each can't be asked for a weight.
        func family(_ stack: String?, _ site: CmsFontFace?, _ weight: Font.Weight) -> (name: String, scale: CGFloat)? {
            if stack == nil { return site.map { ($0.name(weight), $0.scale) } }
            return (fonts.map { $0.face(stack) } ?? CmsSiteText.installedFamily(stack: stack).map { CmsFontFace(family: $0) }).map { face in
                (CmsFontLibrary.shared.face(face.family, CmsTypography.css(weight)) ?? face.family, face.scale)
            }
        }
        let bodyFace = family(body.family, fonts?.bodyFace, bodyWeight)
        let bodyFamily = bodyFace?.name, strongFamily = body.family == nil ? family(nil, fonts?.bodyFace, .bold)?.name : nil
        let drawnSize = bodySize * (bodyFace?.scale ?? 1)
        let italic = body.italic
        let spacing = self.spacing
        let lineExtra = body.lineHeight.map { max(0, $0 - 1.2) } ?? 0.2
        var theme = Theme.basic
            .text {
                if let bodyFamily { FontFamily(.custom(bodyFamily)) }
                FontSize(drawnSize)
                FontWeight(bodyWeight)
                if italic { FontStyle(.italic) }
                ForegroundColor(bodyColour)
            }
            .strong {
                if let strongFamily { FontFamily(.custom(strongFamily)) }
                FontWeight(.bold)
            }
            .paragraph { configuration in
                configuration.label
                    .relativeLineSpacing(.em(lineExtra))
                    .markdownMargin(top: 0, bottom: spacing ?? 12)
            }
            .list { configuration in
                configuration.label.markdownMargin(top: 0, bottom: spacing ?? 12)
            }
        // Links underlined, as the web's (MUI's) are, in the block's linkColor when it sets one,
        // else the site's own colour for them (`components.link`).
        if let link = linkColour.flatMap({ colour($0) }) ?? siteLink {
            theme = theme.link {
                ForegroundColor(link)
                UnderlineStyle(.single)
            }
        } else {
            theme = theme.link { UnderlineStyle(.single) }
        }
        for (level, style) in headings {
            let headingColour = (ownColour ?? style.color).flatMap { colour($0) } ?? bodyColour
            let size = Self.scaled(style.size ?? bodySize)
            let weight = CmsTypography.weight(css: style.weight ?? 600)
            let face = family(style.family, fonts?.headingFace, weight) ?? bodyFace
            let headingItalic = style.italic
            let extra = style.lineHeight.map { max(0, $0 - 1.2) } ?? 0.1
            let look = HeadingLook(family: face?.name, size: size * (face?.scale ?? 1), weight: weight, italic: headingItalic, colour: headingColour,
                                   extra: extra, after: spacing.map { $0 / 2 } ?? 8)
            switch level {
            case 1: theme = theme.heading1 { look.view($0) }
            case 2: theme = theme.heading2 { look.view($0) }
            case 3: theme = theme.heading3 { look.view($0) }
            case 4: theme = theme.heading4 { look.view($0) }
            case 5: theme = theme.heading5 { look.view($0) }
            default: theme = theme.heading6 { look.view($0) }
            }
        }
        return theme
    }

    /// A heading in one of the site's heading styles.
    private struct HeadingLook {
        let family: String?
        let size: CGFloat
        let weight: Font.Weight
        let italic: Bool
        let colour: Color
        let extra: CGFloat
        let after: CGFloat

        func view(_ configuration: BlockConfiguration) -> some View {
            configuration.label
                .markdownTextStyle {
                    if let family { FontFamily(.custom(family)) }
                    FontSize(size)
                    FontWeight(weight)
                    if italic { FontStyle(.italic) }
                    ForegroundColor(colour)
                }
                .relativeLineSpacing(.em(extra))
                .markdownMargin(top: 0, bottom: after)
        }
    }

    var alignment: TextAlignment {
        body.align == "center" ? .center : body.align == "right" || body.align == "end" ? .trailing : .leading
    }

    var frameAlignment: Alignment {
        body.align == "center" ? .center : body.align == "right" || body.align == "end" ? .trailing : .leading
    }
}

/// A markdown block none of the site's text styles reach: the renderer's own look, in the site's typeface.
struct CmsSiteMarkdownFamily: ViewModifier {
    let face: CmsFontFace?

    func body(content: Content) -> some View {
        content.markdownTextStyle {
            if let face { FontFamily(.custom(CmsSiteText.deviceFamily(face.family) ?? face.name(.regular))) }
        }
    }
}
