#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulCmsUI

/// "Aa" in a font: what one of the theme's fonts has where a colour has a swatch.
struct SiteFontTile: View {
    let studio: SiteThemeStudio
    let font: String
    let size: CGFloat

    var body: some View {
        CmsFontSample("Aa", font: font.isEmpty ? nil : font, files: studio.files(of: font), size: size * 0.52)
            .lineLimit(1).minimumScaleFactor(0.7)
            .dynamicTypeSize(.large)  // on a tile that doesn't grow
            .foregroundStyle(.ripul(.text))
            .frame(width: size, height: size)
            .background(Color.ripul(.surfaceSunken), in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Color.ripul(.separator)) }
            .accessibilityHidden(true)
    }
}

/// A font's name in its own letters.
struct SiteFontFamily: View {
    let studio: SiteThemeStudio
    let name: String
    /// What is written, where that isn't the name: each device's own font goes by one no site can give.
    var words: String?

    #if targetEnvironment(macCatalyst)
    private static let size: CGFloat = 13
    #else
    private static let size: CGFloat = 17
    #endif

    var body: some View {
        CmsFontSample(words.flatMap { $0.isEmpty ? nil : $0 } ?? name, font: name.isEmpty ? nil : name, files: studio.files(of: name), size: Self.size)
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(.ripul(.text))
    }
}

/// The fonts one of the theme's can be, each in its own letters: Ripul's `site_theme_fonts` page. Only those that will be on the
/// device it is for.
struct SiteThemeFontsView: View {
    let studio: SiteThemeStudio
    @State private var words = ""
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        guard let (name, platform) = studio.choosing else { return "Fonts" }
        return SiteThemeFonts.title(name) + (platform == studio.fonts.read.home ? "" : " on \(SiteThemeFonts.title(platform))")
    }

    var body: some View {
        let rows = SiteThemeRows(studio).choices(finding: words)
        NavigationStack {
            SitesPage(slug: "site_theme_fonts", rows: ["host:site_theme_fonts": rows, "host:site_theme_fonts_state": [["isEmpty": SiteSettingsRows.yes(rows.isEmpty)]]],
                      slots: ["theme.family": { [studio] said in AnyView(SiteFontFamily(studio: studio, name: said.string("font") ?? "", words: said.string("words"))) }], isSheet: true,
                      shows: words.isEmpty ? rows.first { $0.string("isChosen") == "true" }?.string("key") ?? "" : "") { name, said in
                guard name == "theme.useFont", let id = said.string("id") else { return }
                if id.hasPrefix("name.") { studio.follow(font: String(id.dropFirst("name.".count))) } else { studio.use(font: String(id.dropFirst("font.".count))) }
                dismiss()
            }
            .background(Color.ripul(.surfaceSunken))
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a font")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .accessibilityIdentifier("Sites.theme.fonts")
    }
}
#endif
