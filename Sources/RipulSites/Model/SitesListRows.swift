import Foundation
import RipulCmsCore

/// What the page of the sites is given to draw (`sites`, in Ripul's own CMS): the folders and sites of one place, the way to
/// it, and what else there is to say. How they look, and what can be done with each, is the page's.
struct SitesListRows: Equatable {
    var shelf = SiteShelf()
    /// Nil: the top.
    var folder: SiteFolder.ID?
    /// What is typed to find one by name.
    var words = ""
    /// In rows, or as small or large pictures.
    var view = "grid"
    /// The narrowest a picture's card may be, so that as many stand side by side as can.
    var widths = (small: 158.0, large: 300.0)
    var isRead = false
    var problem: String?
    /// The site being opened.
    var opening: SiteSummary.ID?
    /// Each site's picture, as a page has one.
    var pictures: [SiteSummary.ID: String] = [:]

    typealias Rows = [[String: CmsJSON]]

    static func == (one: Self, other: Self) -> Bool {
        one.shelf == other.shelf && one.folder == other.folder && one.words == other.words && one.view == other.view && one.widths == other.widths
            && one.isRead == other.isRead && one.problem == other.problem && one.opening == other.opening && one.pictures == other.pictures
    }

    func rows() -> [String: Rows] {
        let found = found
        var tiles = found.map { found in found.folders.map { tile($0, isFound: true) } + found.rows.map { tile($0, isFound: true) } }
            ?? shelf.folders(in: folder).map { tile($0) } + shelf.rows(in: folder).map { tile($0) }
        // Last, whatever its name.
        if folder == nil, found == nil, shelf.folder(SiteShelf.awayFolder.id) != nil { tiles.append(tile(SiteShelf.awayFolder)) }
        return ["host:sites_state": [state(isEmpty: tiles.isEmpty, isFound: found != nil)], "host:sites_trail": trail, "host:sites_rows": tiles]
    }

    /// By name, each is there by itself, whatever it goes with and wherever it was put.
    private var found: (folders: [SiteFolder], rows: [SiteShelf.Row])? {
        let asked = words.lowercased().split(separator: " ")
        guard folder == nil, !asked.isEmpty else { return nil }
        func has(_ texts: String?...) -> Bool {
            let text = texts.compactMap { $0?.lowercased() }.joined(separator: " ")
            return asked.allSatisfy { text.contains($0) }
        }
        let sites = (shelf.out + shelf.away).flatMap { [$0.site] + $0.parts }.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        return (shelf.folders.filter { has($0.name) },
                sites.filter { has($0.name, $0.slug, $0.summary) }.map { SiteShelf.Row(site: $0, parts: [], folder: shelf.place(of: $0.id)) })
    }

    // MARK: - What there is to say

    private func state(isEmpty: Bool, isFound: Bool) -> [String: CmsJSON] {
        let isBroken = !isRead && problem != nil
        let (symbol, material, title, detail) = isFound ? ("magnifyingglass", "search", "Nothing by that name", "")
            : folder != nil ? ("folder", "folder", "Nothing in this folder", "Drag a site onto a folder, or hold one down and choose Move to Folder.")
            : ("rectangle.3.group", "dashboard", "No sites yet", "")
        return [
            "isTop": yes(folder == nil), "isFolder": yes(folder != nil), "tiles": .string(isRead && !isEmpty ? view : ""),
            "smallWidth": .number(widths.small), "largeWidth": .number(widths.large),
            "isBroken": yes(isBroken), "problem": .string(problem ?? ""), "isWaiting": yes(!isRead && !isBroken),
            "isEmpty": yes(isRead && isEmpty), "emptySf": .string(symbol), "emptyMaterial": .string(material), "emptyTitle": .string(title), "emptyDetail": .string(detail),
        ]
    }

    /// Each step of the way to the folder on the page, which takes what should go there.
    private var trail: Rows {
        guard folder != nil else { return [] }
        let way: [SiteFolder?] = [nil] + shelf.path(to: folder)
        return way.enumerated().map { at, step in
            let spot = SiteShelf.Spot.folder(step?.id)
            return [
                "key": .string(spot.text), "id": .string(step?.id ?? ""), "name": .string(step?.name ?? "Sites"),
                "sf": .string(step == nil ? "rectangle.3.group" : "folder"), "material": .string(step == nil ? "dashboard" : "folder"),
                "isFirst": yes(at == 0), "isHere": yes(at == way.count - 1), "testId": .string("Sites.trail.\(step?.name ?? "top")"), "refuses": refuses(spot),
            ]
        }
    }

    // MARK: - A site, and a folder

    private func tile(_ row: SiteShelf.Row, isFound: Bool = false) -> [String: CmsJSON] {
        let site = row.site, thing = SiteShelf.Thing.site(site.id)
        let parts = row.parts.isEmpty ? "" : row.parts.count == 1 ? "With \(row.name(of: row.parts[0]))" : "With \(row.parts.count) others"
        let place = isFound ? row.folder.map(shelf.name(of:)) ?? "" : ""
        let another: [String: CmsJSON] = ["id": .string(Self.newFolder), "label": .string("New Folder…"), "sf": .string("folder.badge.plus"), "material": .string("create_new_folder"), "divides": yes(true)]
        var tile = face(of: site)
        tile.merge([
            "key": .string(thing.text), "kind": .string("site"), "id": .string(site.id), "of": .string(site.id), "name": .string(site.name),
            "kindName": .string(site.isApp ? "App" : "Website"), "kindSf": .string(site.isApp ? "iphone" : "globe"), "kindMaterial": .string(site.isApp ? "smartphone" : "language"),
            "pages": .string(site.pageCount == 1 ? "1 page" : "\(site.pageCount) pages"), "isWrapper": yes(site.showsPagesOf != nil),
            "parts": .string(parts), "place": .string(place), "besides": .string(parts + place), "changed": .string(ago(site.updatedAt)),
            "drafts": .string(site.draftCount == 0 ? "" : site.draftCount == 1 ? "Draft" : "\(site.draftCount) drafts"),
            "isOpening": yes(opening == site.id || row.parts.contains { $0.id == opening }), "isAway": yes(site.isAway),
            "lifts": .string(thing.text), "refuses": refuses(.site(site.id)), "testId": .string("Sites.card.\(site.slug ?? site.id)"),
            "places": .array((places(shelf.destinations(), from: row.folder) + [another]).map(CmsJSON.object)),
        ]) { $1 }
        for (at, part) in row.parts.prefix(3).enumerated() {
            tile["part\(at + 1)"] = .string(row.name(of: part))
            tile["partId\(at + 1)"] = .string(part.id)
        }
        return tile
    }

    /// In place of a folder's name, for one that isn't there yet.
    static let newFolder = "+"

    private func tile(_ folder: SiteFolder, isFound: Bool = false) -> [String: CmsJSON] {
        let isAway = folder.id == SiteShelf.awayFolder.id, inside = shelf.sites(under: folder.id), thing = SiteShelf.Thing.folder(folder.id)
        let above = shelf.path(to: folder.id).dropLast().last
        return [
            "key": .string(thing.text), "kind": .string("folder"), "id": .string(folder.id), "of": .string(folder.id), "name": .string(folder.name), "kindName": .string(shelf.contents(of: folder.id)),
            "contents": .string(shelf.contents(of: folder.id)), "place": .string(isFound ? above.map { shelf.name(of: $0.id) } ?? "" : ""),
            // As many lines as a site has, so that the two are as tall side by side.
            "changed": .string(inside.compactMap(\.updatedAt).max().map(ago) ?? "\u{00A0}"),
            "sf": .string(isAway ? "archivebox.fill" : "folder.fill"), "material": .string(isAway ? "archive" : "folder"),
            "isEmpty": yes(inside.isEmpty), "faces": .array(inside.prefix(4).map { .object(face(of: $0)) }),
            "lifts": .string(isAway ? "" : thing.text), "refuses": refuses(.folder(folder.id)), "testId": .string(isAway ? "Sites.away" : "Sites.folder.\(folder.name)"),
            "places": .array(isAway ? [] : places(shelf.destinations(for: folder.id), from: above?.id).map(CmsJSON.object)),
        ]
    }

    /// The top of its home page as it last looked here, or its letter on its colour until it has been opened.
    private func face(of site: SiteSummary) -> [String: CmsJSON] {
        [
            "id": .string(site.id), "letter": .string(site.name.prefix(1).uppercased()), "colour": .string(site.colour.flatMap(Self.hex) ?? "primary"), "edge": .string("#121212"),
            "picture": .string(pictures[site.id] ?? ""), "hasPicture": yes(pictures[site.id] != nil),
        ]
    }

    /// Where it could go, and out of where it is.
    private func places(_ folders: [SiteFolder], from here: SiteFolder.ID?) -> [[String: CmsJSON]] {
        let out: [[String: CmsJSON]] = here.map { [["id": .string(""), "label": .string("Out of “\(shelf.name(of: $0))”"), "sf": .string("arrow.up.left"), "material": .string("north_west")]] } ?? []
        return out + folders.map { ["id": .string($0.id), "label": .string(shelf.name(of: $0.id)), "sf": .string("folder"), "material": .string("folder"), "here": yes($0.id == here)] }
    }

    private func refuses(_ spot: SiteShelf.Spot) -> CmsJSON { .array(shelf.refused(at: spot).map { .string($0.text) }) }
    private func ago(_ date: Date?) -> String { date?.formatted(.relative(presentation: .named)) ?? "" }
    private func yes(_ holds: Bool) -> CmsJSON { .string(holds ? "true" : "false") }

    /// A page takes a colour of a row as #RRGGBB, and a theme may write it shorter.
    private static func hex(_ colour: String) -> String? {
        guard colour.hasPrefix("#") else { return nil }
        let digits = colour.count == 4 ? colour.dropFirst().map { "\($0)\($0)" }.joined() : String(colour.dropFirst())
        return digits.count == 6 && digits.allSatisfy(\.isHexDigit) ? "#" + digits : nil
    }
}
