#if os(iOS)
import SwiftUI
import RipulCmsUI

/// Every colour the site has, and under each what follows it: Ripul's `site_theme_list` page. Point at one to see where it
/// is on the phones.
struct SiteThemeList: View {
    let studio: SiteThemeStudio
    /// Something was picked: on an iPhone this list is a sheet, and what was picked is in the next one.
    let picked: () -> Void
    @State private var words = ""
    @State private var raisesPanel = false
    @Environment(\.dismiss) private var dismiss

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let rows = SiteThemeRows(studio), shown = rows.shown(finding: words)
        SitesPage(slug: "site_theme_list", rows: ["host:site_theme_list": rows.list(finding: words), "host:site_theme_list_state": [rows.listState(finding: words)]],
                  slots: ["theme.under": { [studio] row in AnyView(SiteThemeUnder(studio: studio, id: row.string("id") ?? "")) }],
                  isSheet: !Self.isMac, shows: shown?.row ?? "", turn: shown?.turn ?? "", act: act)
            .siteList("Colours", finding: .init(hint: "Find a colour, or what uses it", name: "Sites.theme.find", words: $words))
            .onDisappear { if raisesPanel { picked() } }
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
            #if !targetEnvironment(macCatalyst)
            raisesPanel = true
            dismiss()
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
