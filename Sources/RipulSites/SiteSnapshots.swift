import Foundation
import RipulAgent

/// The site being edited, as the renderer reads it, made again after each change.
///
/// A whole definition takes the decoder a noticeable time, and a change touches one page. So
/// each page and each other part is decoded once and kept until its JSON differs. Comparing is
/// quick: parts nobody changed still share their storage with the copy before. An actor, so a
/// keystroke never waits for it.
actor SiteSnapshots {
    private var pages: [String: (json: CmsJSON, page: CmsPage)] = [:]
    private var parts: [String: (json: CmsJSON, value: Any)] = [:]
    /// The blocks the site defines once: a page is drawn with them where it places them, so a
    /// change to one changes every page.
    private var components: [CmsJSON] = []
    /// Says which drawing this is, so that a page never takes another's for the one it has.
    private let id = UUID().uuidString
    private var count = 0

    func snapshot(of site: SiteDocument) -> CmsSiteSnapshot {
        count += 1
        let shared = site.json["components"]?.arrayValue ?? []
        if shared != components {
            components = shared
            pages = [:]
        }
        let library = CmsComponents(shared)
        var kept: [String: (json: CmsJSON, page: CmsPage)] = [:]
        let list = site.rawPages.compactMap { json -> CmsPage? in
            guard let id = json.objectValue?.string("id") else { return nil }
            if let before = pages[id], before.json == json {
                kept[id] = before
                return before.page
            }
            guard let page = Self.decode(CmsPage.self, json).flatMap({ library.expanded([$0]).first }) else {
                // Half-made (a setting typed so far makes no sense yet): the page as it last drew.
                if let before = pages[id] { kept[id] = before }
                return pages[id]?.page
            }
            kept[id] = (json, page)
            return page
        }
        pages = kept
        return CmsSiteSnapshot(
            pages: list,
            queries: part("queries", of: site) ?? [],
            views: part("views", of: site) ?? [],
            theme: part("theme", of: site),
            shellPageId: site.json.string("shellPageId"),
            landingPageId: site.json.string("landingPageId"),
            columnViews: part("columnViews", of: site) ?? [],
            cardViews: part("cardViews", of: site) ?? [],
            mutations: part("mutations", of: site) ?? [],
            functions: part("functions", of: site) ?? [],
            widgets: [],  // a phone in an editor is nobody's Home Screen
            components: shared,
            apiOperations: site.json["apiOperations"]?.arrayValue,
            recordEditSessions: site.json["recordEditSessions"]?.arrayValue,
            portalConfig: part("portalConfig", of: site),
            updatedAt: site.updatedAt,
            digest: "edit-\(id)-\(count)"
        )
    }

    private func part<T: Decodable>(_ key: String, of site: SiteDocument) -> T? {
        guard let json = site.json[key], json != .null else { return nil }
        if let before = parts[key], before.json == json { return before.value as? T }
        guard let value = Self.decode(T.self, json) else { return parts[key]?.value as? T }
        parts[key] = (json, value)
        return value
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ json: CmsJSON) -> T? {
        guard let data = try? SiteJSON.encode(json) else { return nil }
        return try? JSONDecoder().decode(type, from: data) // main-thread-ok: an actor's own work
    }

    /// A theme being tried on one phone.
    static let themes = SiteSnapshots()

    func theme(_ json: CmsJSON) -> CmsPortalThemeConfig? { Self.decode(CmsPortalThemeConfig.self, json) }
}
