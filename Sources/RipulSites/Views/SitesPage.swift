#if os(iOS)
import SwiftUI
import RipulAgent

/// One of the CMS pages this section is made of, with what it is given to draw and what its buttons do.
///
/// They are pages of Ripul's own site, changed there as any site's are. The package carries a copy, for an app that isn't
/// Ripul and has the editor in it, and for one that has never been online.
struct SitesPage: View {
    let slug: String
    let rows: [String: SitesListRows.Rows]
    /// What only code can draw, by the name of the page's slot for it.
    var slots: [String: @MainActor ([String: CmsJSON]) -> AnyView] = [:]
    var refresh: (() async -> Void)?
    /// In a sheet of its own, whose bar the page runs on under.
    var isSheet = false
    let act: @MainActor (String, [String: CmsJSON]) -> Void
    @ObservedObject private var ripul = RipulFirstPartyCms.shared

    var body: some View {
        CmsPageView(cmsId: RipulFirstPartyCms.ripulAppCmsId, pageSlug: slug, clientConfig: ripul.clientConfig(), visitorSiteKey: ripul.isConfigured ? ripul.siteKey : nil,
                    edgeSwipeEnabled: false, themeSource: .host, hostData: rows, hostActionHandler: act, hostSlots: slots, onHostRefresh: refresh,
                    scrollPerfPath: slug, managesNavigationTitle: false, hidesTopEdgeEffect: !isSheet, bundledSnapshot: ripul.bundledSnapshotData, fallbackPage: Self.copies[slug])
    }

    /// The package's own.
    static let copies: [String: CmsPage] = {
        struct Kept: Decodable { let pages: [CmsPage] }
        guard let url = Bundle.module.url(forResource: "sites-pages", withExtension: "json"),
              let kept = try? JSONDecoder().decode(Kept.self, from: Data(contentsOf: url)) else { return [:] } // main-thread-ok: once, a page or two, and there is nothing to show before it
        return Dictionary(kept.pages.map { ($0.slug, $0) }, uniquingKeysWith: { $1 })
    }()
}
#endif
