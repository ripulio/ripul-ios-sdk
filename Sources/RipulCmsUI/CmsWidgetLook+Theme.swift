import SwiftUI

public extension CmsWidgetLook {
    /// A site's look as its Home Screen widgets are drawn, worked out from its theme: the extension
    /// has neither the theme nor the fonts to search. `style` is the app's `UIUserInterfaceStyle`
    /// when it has one ("Light", "Dark"): a widget follows its app, whatever the Home Screen is.
    init(theme config: CmsPortalThemeConfig?, source: CmsThemeSource = .site, style: String? = nil) {
        func theme(dark: Bool) -> CmsPortalTheme {
            CmsPortalTheme(config: config, effectiveDark: style == "Dark" || (dark && style != "Light"), source: source)
        }
        // The 13 by name, and the site's own as a widget writes them (`color.recordPending`).
        func palette(_ theme: CmsPortalTheme) -> [String: String] {
            Dictionary(uniqueKeysWithValues: CmsPaletteRole.allCases.map { ($0.rawValue, theme.rgba(role: $0).hex) })
                .merging(theme.ownRGBA.mapValues(\.hex)) { role, _ in role }
        }
        let light = theme(dark: false)
        let weights: [String: Font.Weight] = ["regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold]
        self.init(light: palette(light), dark: palette(theme(dark: true)), fonts: light.fontFamily.map { family in
            weights.mapValues { CmsPortalTheme.faceName(family: family, weight: $0) }
        })
    }
}

extension CmsRGBA {
    /// `#RRGGBBAA`.
    var hex: String {
        "#" + [r, g, b, a].map { String(format: "%02X", Int((Swift.min(1, Swift.max(0, $0)) * 255).rounded())) }.joined()
    }
}
