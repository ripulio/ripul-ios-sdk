#if os(iOS)
import SwiftUI
import RipulCmsUI

/// The site's fonts, and every colour it has with what follows it under each: Ripul's `site_theme_list` page. Point at one to see
/// where it is on the phones. A Mac has it beside the desk and an iPhone in a sheet, or on the other side of a panel that has two.
struct SiteThemeList: View {
    let studio: SiteThemeStudio
    /// Told what is wanted next, and not watched.
    let workspace: SiteWorkspace
    @State private var words = ""
    @State private var raisesPanel = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.siteTurnsOver) private var isInPanel

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let rows = SiteThemeRows(studio), shown = rows.shown(finding: words)
        SitesPage(slug: "site_theme_list", rows: ["host:site_theme_list": rows.list(finding: words), "host:site_theme_list_state": [rows.listState(finding: words)]],
                  slots: ["theme.under": { [studio] row in AnyView(SiteThemeUnder(studio: studio, id: row.string("id") ?? "")) },
                          "theme.aa": { [studio] row in AnyView(SiteFontTile(studio: studio, font: row.string("font") ?? "", size: 20)) }],
                  isSheet: !Self.isMac && !isInPanel, shows: shown?.row ?? "", turn: shown?.turn ?? "", act: act)
            .siteList("Fonts and Colours", finding: .init(hint: "Find a font or a colour", name: "Sites.theme.find", words: $words))
            // What was picked is in the panel, which comes up once this sheet is away.
            .onDisappear { if raisesPanel { workspace.showsPanel = true } }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("Sites.theme.list")
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        let id = said.string("id") ?? ""
        switch name {
        case "theme.find": words = said.string("q") ?? ""
        case "theme.light": studio.point(at: id, said.string("on") == "true")
        case "theme.take":
            studio.take(SiteThemeRows.pick(id))
            if let platform = SiteThemeRows.platform(id) { studio.see(platform) }
            #if !targetEnvironment(macCatalyst)
            if isInPanel { (workspace.showsPanel, workspace.showsOutline) = (true, false) } else { raisesPanel = true; dismiss() }
            #endif
        default: break
        }
    }
}

extension SiteThemeStudio {
    /// Lit on the phones while a pointer is over its row, and no longer. Rows say so in any order: the one it left may
    /// speak after the one it came to.
    func point(at row: String, _ isOver: Bool) {
        let pick = SiteThemeRows.pick(row)
        light(isOver ? pick : lit == pick ? nil : lit)
    }
}

/// What a pointer is over on a phone, marked in the list. It changes as fast as the pointer moves, so it asks for itself.
private struct SiteThemeUnder: View {
    let studio: SiteThemeStudio
    let id: String

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(studio.under.map { SiteThemeRows.id(of: .item($0)) } == id ? Color.ripul(system: .tertiarySystemFill) : .clear)
    }
}

/// A colour of the site's, as it is.
struct SiteThemeSwatch: View {
    let css: String?
    var size: CGFloat = 20

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(css.flatMap { CmsCss.color($0) } ?? .clear)
            .overlay { RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Color.ripul(.separator)) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
#endif
