import Foundation
import RipulAgentCore

/// The sites as a person sees them: in their folders, one card for each that stands by itself with whatever only serves
/// it, and apart from those the ones that were put away.
///
/// A website that shows an app's pages and the site its server calls on are parts of the app to whoever built it.
/// Listed beside it, all under one name, nobody could tell which to open.
struct SiteShelf: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        let site: SiteSummary
        let parts: [SiteSummary]
        /// The folder it is in. Nil at the top.
        var folder: SiteFolder.ID?
        var id: String { site.id }

        /// A part's own name, without what it shares with the site's: "Web Portal" of "WAC Next · Web Portal".
        func name(of part: SiteSummary) -> String {
            guard part.name.lowercased().hasPrefix(site.name.lowercased()) else { return part.name }
            let rest = part.name.dropFirst(site.name.count).trimmingCharacters(in: Self.joins)
            return rest.isEmpty ? part.name : rest
        }
        private static let joins = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·:-–—,/"))
    }

    /// Those that weren't put away, in the order they come in.
    private(set) var out: [Row] = []
    private(set) var away: [Row] = []
    /// The card each site is on, its own or that of the site it goes with.
    private var cards: [SiteSummary.ID: Row] = [:]
    /// Those that were put away have a folder too, for as long as there is one. Nobody made it: it has this name, and stays
    /// where it is.
    static let awayFolder = SiteFolder(id: "away", name: "Put Away")
    /// By name.
    let folders: [SiteFolder]
    /// The folder each folder is in, for those that are in one.
    private let above: [SiteFolder.ID: SiteFolder.ID]

    init(_ list: SiteList = SiteList()) {
        let sites = list.sites
        folders = list.folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        above = Self.above(list.folders)
        let places = Set(folders.map(\.id)), ids = Set(sites.map(\.id))
        func folder(of site: SiteSummary) -> SiteFolder.ID? { site.folderId.flatMap { places.contains($0) ? $0 : nil } }
        let known = Dictionary(sites.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mains = Dictionary(uniqueKeysWithValues: sites.compactMap { site -> (String, String)? in
            guard let main = site.partOf, main != site.id, ids.contains(main) else { return nil }
            // One put in a folder its own site isn't in was put there by somebody.
            if let own = folder(of: site), let main = known[main], own != folder(of: main) { return nil }
            return (site.id, main)
        })
        let parts = Dictionary(grouping: sites.filter { mains[$0.id] != nil }, by: { mains[$0.id] ?? "" })
        for site in sites {
            // One whose own site is a part of something else has a card of its own.
            guard mains[site.id].map({ mains[$0] != nil }) ?? true else { continue }
            let row = Row(site: site, parts: mains[site.id] == nil ? parts[site.id] ?? [] : [], folder: folder(of: site))
            if site.isAway { away.append(row) } else { out.append(row) }
            for one in [site] + row.parts { cards[one.id] = row }
        }
    }

    /// Two people moving two folders at once can leave each inside the other, and a folder may be gone. Whatever has no
    /// way up to the top is at the top.
    private static func above(_ folders: [SiteFolder]) -> [SiteFolder.ID: SiteFolder.ID] {
        let said = Dictionary(folders.map { ($0.id, $0.parentId) }, uniquingKeysWith: { first, _ in first })
        return said.reduce(into: [:]) { found, entry in
            guard let parent = entry.value else { return }
            var seen: Set = [entry.key], next: SiteFolder.ID? = parent
            while let here = next {
                guard let up = said[here], seen.insert(here).inserted else { return }
                next = up
            }
            found[entry.key] = parent
        }
    }

    // MARK: - Folders

    func folder(_ id: SiteFolder.ID?) -> SiteFolder? {
        id == Self.awayFolder.id ? away.isEmpty ? nil : Self.awayFolder : id.flatMap { id in folders.first { $0.id == id } }
    }

    /// The folders in one, or at the top.
    func folders(in parent: SiteFolder.ID?) -> [SiteFolder] { folders.filter { above[$0.id] == parent } }

    func rows(in folder: SiteFolder.ID?) -> [Row] { folder == Self.awayFolder.id ? away : out.filter { $0.folder == folder } }

    /// The folder a site is seen in: its own, or that of the site it goes with.
    func place(of site: SiteSummary.ID) -> SiteFolder.ID? { card(of: site)?.folder }

    /// The way to a folder: the outermost first, itself last.
    func path(to folder: SiteFolder.ID?) -> [SiteFolder] {
        var path: [SiteFolder] = [], next = self.folder(folder)
        while let here = next { path.insert(here, at: 0); next = self.folder(above[here.id]) }
        return path
    }

    /// "Customers › WAC".
    func name(of folder: SiteFolder.ID) -> String { path(to: folder).map(\.name).joined(separator: " › ") }

    /// The sites in a folder, its own first, then those in the folders in it.
    func sites(under folder: SiteFolder.ID) -> [SiteSummary] {
        rows(in: folder).map(\.site) + folders(in: folder).flatMap { sites(under: $0.id) }
    }

    /// "2 folders, 3 sites", of what is seen on opening it. Nil is the top.
    func contents(of folder: SiteFolder.ID?) -> String {
        func some(_ count: Int, _ word: String) -> String? { count == 0 ? nil : count == 1 ? "1 \(word)" : "\(count) \(word)s" }
        let said = [some(folders(in: folder).count, "folder"), some(rows(in: folder).count, "site")].compactMap { $0 }
        return said.isEmpty ? "Empty" : said.joined(separator: ", ")
    }

    /// The folders something could be put in, by their whole names. A folder goes in neither itself nor one inside it.
    func destinations(for folder: SiteFolder.ID? = nil) -> [SiteFolder] {
        folders.filter { place in !path(to: place.id).contains { $0.id == folder } }
            .sorted { name(of: $0.id).localizedStandardCompare(name(of: $1.id)) == .orderedAscending }
    }

    // MARK: - Dragging

    /// What is dragged.
    enum Thing: Hashable, Sendable {
        case site(SiteSummary.ID), folder(SiteFolder.ID)

        /// What is handed to iOS for it, and looked for when it is let go of: words from somewhere else are no site.
        var text: String {
            switch self {
            case .site(let id): "ripul.site:\(id)"
            case .folder(let id): "ripul.siteFolder:\(id)"
            }
        }

        init?(text: String) {
            guard let spot = Spot(text: text) else { return nil }
            switch spot {
            case .site(let id): self = .site(id)
            case .folder(let id?): self = .folder(id)
            case .folder(nil), .away: return nil
            }
        }
    }

    /// Where it is let go of.
    enum Spot: Hashable, Sendable {
        /// A folder, or the page of one. Nil is the top.
        case folder(SiteFolder.ID?)
        case site(SiteSummary.ID)
        /// With those that were put away.
        case away

        /// As the page has it: the words of the thing that stands there, or of a folder with no name for the top.
        var text: String {
            switch self {
            case .site(let id): Thing.site(id).text
            case .folder(let id): Thing.folder(id ?? "").text
            case .away: Thing.folder(SiteShelf.awayFolder.id).text
            }
        }

        init?(text: String) {
            func after(_ start: String) -> String? { text.hasPrefix(start) ? String(text.dropFirst(start.count)) : nil }
            if let id = after(Thing.site("").text), !id.isEmpty { self = .site(id) }
            else if let id = after(Thing.folder("").text) { self = .folder(id.isEmpty ? nil : id) }
            else { return nil }
        }
    }

    /// What then happens to it.
    enum Landing: Equatable, Sendable {
        case into(SiteFolder.ID?)
        /// A new folder for the two.
        case together(with: SiteSummary.ID)
        case away
    }

    private func card(of site: SiteSummary.ID) -> Row? { cards[site] }

    /// Whatever can't be let go of there, or would change nothing.
    func refused(at spot: Spot) -> [Thing] {
        ((out + away).map { .site($0.id) } + folders.map { .folder($0.id) }).filter { landing(of: $0, on: spot) == nil }
    }

    /// Nil where it changes nothing, or can't go.
    func landing(of thing: Thing, on spot: Spot) -> Landing? {
        switch (thing, spot) {
        case (_, .folder(Self.awayFolder.id)):
            return landing(of: thing, on: .away)
        case (.site(let id), .folder(let target)):
            guard let row = card(of: id), row.site.isAway || row.folder != target, target == nil || folder(target) != nil else { return nil }
            return .into(target)
        case (.site(let id), .site(let other)):
            guard let row = card(of: id), let under = card(of: other), row != under, !under.site.isAway else { return nil }
            // On one beside it, the two go in a folder, as on a Home Screen. Where it was brought to others, it joins them.
            return row.site.isAway || row.folder != under.folder ? .into(under.folder) : .together(with: under.id)
        case (.site(let id), .away):
            return card(of: id)?.id == id && card(of: id)?.site.isAway == false ? .away : nil
        case (.folder(let id), .folder(let target)):
            guard folder(id) != nil, above[id] != target, target == nil || folder(target) != nil, !path(to: target).contains(where: { $0.id == id }) else { return nil }
            return .into(target)
        case (.folder, .site(let other)):
            return card(of: other).flatMap { landing(of: thing, on: .folder($0.folder)) }
        case (.folder, .away):
            return nil
        }
    }
}
