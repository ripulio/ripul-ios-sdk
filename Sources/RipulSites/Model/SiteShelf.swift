import Foundation

/// The sites as a person sees them: one card for each that stands by itself, with whatever only serves it, and
/// apart from those the ones that were put away.
///
/// A website that shows an app's pages and the site its server calls on are parts of the app to whoever built it.
/// Listed beside it, all under one name, nobody could tell which to open.
struct SiteShelf: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        let site: SiteSummary
        let parts: [SiteSummary]
        var id: String { site.id }

        /// A part's own name, without what it shares with the site's: "Web Portal" of "WAC Next · Web Portal".
        func name(of part: SiteSummary) -> String {
            guard part.name.lowercased().hasPrefix(site.name.lowercased()) else { return part.name }
            let rest = part.name.dropFirst(site.name.count).trimmingCharacters(in: Self.joins)
            return rest.isEmpty ? part.name : rest
        }
        private static let joins = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·:-–—,/"))
    }

    private(set) var out: [Row] = []
    private(set) var away: [Row] = []

    /// In the order they come in.
    init(_ sites: [SiteSummary] = []) {
        let ids = Set(sites.map(\.id))
        let mains = Dictionary(uniqueKeysWithValues: sites.compactMap { site in site.partOf.flatMap { $0 != site.id && ids.contains($0) ? (site.id, $0) : nil } })
        let parts = Dictionary(grouping: sites.filter { mains[$0.id] != nil }, by: { mains[$0.id] ?? "" })
        for site in sites {
            // One whose own site is a part of something else has a card of its own.
            guard mains[site.id].map({ mains[$0] != nil }) ?? true else { continue }
            let row = Row(site: site, parts: mains[site.id] == nil ? parts[site.id] ?? [] : [])
            if site.isAway { away.append(row) } else { out.append(row) }
        }
    }
}
