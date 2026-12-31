import Foundation
import RipulCmsCore
import RipulCmsUI

/// One line of the outline of a page, or of a form that is open over it. Whatever a tap there picks has one: the page's header, a
/// block, each of the things a block is made of, and a form's boxes. A page of cards had a line for the block and none for the
/// cards (Peter, 30 December 2026: "this seems wrong"). Beside those, a named region of its layout, and the empty space in one that
/// holds nothing yet, which is somewhere to drop and to add.
struct SiteOutlineRow: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The page's title, and the band it may stand on.
        case header(SiteBlockRef)
        case block(SiteBlockRef, type: String)
        /// One of a block's own list, by its place in that: a card, a tab, a figure.
        case item(SiteBlockRef, index: Int, type: String)
        /// A form or a part of one, which is open over the page or is one of its blocks.
        case part(SiteBlockRef, SiteFormPart)
        case region
        case empty
    }

    let id: String
    let kind: Kind
    let title: String
    /// What kind of block it is, when the title is a name or the block's own words.
    var detail: String?
    let depth: Int
    var isHidden = false
    /// The list the row is in and its position there; a region has none.
    var place: SitePlace?
    var index = 0
    /// Where something put inside it goes: a region, a block that holds blocks, or an empty space.
    var inside: SitePlace?
    /// How many blocks it holds directly.
    var count = 0

    var ref: SiteBlockRef? {
        if case .block(let ref, _) = kind { return ref }
        return nil
    }

    /// What a tap on it picks, as one on the page would. Nil for what is no thing of the page's.
    var picks: Pick? {
        switch kind {
        case .header(let ref), .block(let ref, _): Pick(block: ref, path: nil)
        case .item(let ref, let index, _): Pick(block: ref, path: ["props", "items", .index(index)])
        case .part(let ref, let part): part.canBePicked ? Pick(block: ref, path: part.part?.path) : nil
        case .region, .empty: nil
        }
    }
    /// `path`: the thing in the block that is picked. Nil for the whole of it.
    struct Pick: Equatable { let block: SiteBlockRef, path: [SiteKey]? }

    /// What it is a thing of, for one that goes among the others there and nowhere else: a block's card, a part of a form.
    var owner: SiteBlockRef? {
        switch kind {
        case .item(let ref, _, _), .part(let ref, _): ref
        case .header, .block, .region, .empty: nil
        }
    }

    /// Blocks go before it, after it or in it.
    fileprivate var isPlace: Bool {
        switch kind {
        case .block, .region, .empty: true
        case .header, .item, .part: false
        }
    }
}

extension [SiteOutlineRow] {
    /// The line of what is picked, or of what that is in: a button on a card has none of its own, nor has a choice in a box.
    func line(of block: SiteBlockRef, _ part: SitePart?) -> SiteOutlineRow? {
        let path = part.flatMap { part -> [SiteKey]? in
            if block.form != nil { return (part.marked ?? part).path }
            guard part.path.count > 2, part.path.starts(with: ["props", "items"]), case .index = part.path[2] else { return nil }
            return [SiteKey](part.path.prefix(3))
        }
        return first { $0.picks == .init(block: block, path: path) } ?? first { $0.picks == .init(block: block, path: nil) }
    }
}

extension SiteDocument {
    /// What is on a page in reading order, each with how deep it sits. `parts`: those of a form that is one of its blocks, where more is
    /// known of it than the site says.
    func outline(_ pageId: String, catalogue: SiteBlockCatalogue, parts: ((SiteBlockRef) -> [SiteFormPart])? = nil) -> [SiteOutlineRow] {
        guard let blocks = page(pageId)?["blocks"] else { return [] }
        let parts = parts ?? { ref in self.block(ref).map { SiteForm.parts(of: $0) } ?? [] }
        var rows: [SiteOutlineRow] = []
        let header = SiteBlockRef(pageId: pageId, blockId: CmsMasthead.pageBlockId)
        if showsHeader(pageId), let block = block(header) {
            rows.append(SiteOutlineRow(id: "\(pageId)/\(header.blockId)", kind: .header(header), title: Self.title(block, type: nil), depth: 0))
        }
        list(blocks, at: SitePlace(pageId: pageId), depth: 0, catalogue, parts, into: &rows)
        return rows
    }

    /// A form from the top down: its steps, its sections and their boxes. `home`: the line of the block it is in, for one that is.
    static func outline(ofForm ref: SiteBlockRef, _ parts: [SiteFormPart], in home: String? = nil, depth: Int = 0) -> [SiteOutlineRow] {
        parts.map { SiteOutlineRow(id: "\(home ?? "\(ref.pageId)/\(ref.blockId)")/\($0.id)", kind: .part(ref, $0), title: $0.title, depth: depth + $0.depth, count: $0.count) }
    }

    private func list(_ container: CmsJSON, at place: SitePlace, depth: Int, _ catalogue: SiteBlockCatalogue, _ parts: (SiteBlockRef) -> [SiteFormPart], into rows: inout [SiteOutlineRow]) {
        guard let object = container.objectValue else { return }
        if object["slots"] == nil, object["items"]?.arrayValue?.isEmpty ?? true { rows.append(Self.emptyRow(place, depth: depth)); return }
        for (index, item) in (object["items"]?.arrayValue ?? []).enumerated() {
            guard let block = item.objectValue, let id = block.string("id"), let type = block.string("type") else { continue }
            let known = catalogue[type]
            let held = Self.heldContainers(block)
            let takesBlocks = known?.isContainer == true || block["children"] != nil
            let regions = block["children"]?.objectValue?["slots"] != nil
            let title = Self.title(block, type: known)
            let kindName = known?.label ?? type
            rows.append(SiteOutlineRow(
                id: "\(place.pageId)/\(id)", kind: .block(SiteBlockRef(pageId: place.pageId, blockId: id), type: type),
                title: title, detail: title == kindName ? nil : kindName, depth: depth, isHidden: block.bool("hidden") ?? false,
                place: place, index: index,
                inside: takesBlocks && !regions ? SitePlace(pageId: place.pageId, blockId: id) : nil,
                count: block["children"]?.objectValue?["items"]?.arrayValue?.count ?? 0))
            for thing in Self.things(in: block, known) {
                rows.append(SiteOutlineRow(id: "\(place.pageId)/\(id)#\(thing.index)", kind: .item(SiteBlockRef(pageId: place.pageId, blockId: id), index: thing.index, type: type),
                                           title: thing.title, depth: depth + 1, index: thing.index))
            }
            if type == "recordForm", let form = block.object("props")?.string("mutationSlug"), !form.isEmpty {
                let ref = SiteBlockRef(form: form, over: place.pageId)
                rows += Self.outline(ofForm: ref, parts(ref), in: "\(place.pageId)/\(id)", depth: depth + 1)
            }
            if takesBlocks, block["children"] == nil { rows.append(Self.emptyRow(SitePlace(pageId: place.pageId, blockId: id), depth: depth + 1)) }
            var cells = 0
            for (name, container) in held {
                let inner = SitePlace(pageId: place.pageId, blockId: id, path: name.map { [$0] } ?? [])
                if name != nil {
                    cells += 1
                    region("Cell \(cells)", container, at: inner, depth: depth + 1, catalogue, parts, into: &rows)
                } else {
                    list(container, at: inner, depth: depth + 1, catalogue, parts, into: &rows)
                }
            }
        }
        guard let slots = object["slots"]?.objectValue else { return }
        let names = Self.regionNames(slots)
        for name in names {
            var inner = place
            inner.path.append(name)
            // One region alone is the page: naming it would only push everything in by a step.
            if names.count == 1 {
                list(slots[name] ?? .null, at: inner, depth: depth, catalogue, parts, into: &rows)
            } else {
                region(name, slots[name] ?? .null, at: inner, depth: depth, catalogue, parts, into: &rows)
            }
        }
    }

    /// The things a block is made of, which are its `items` in every block that is made of any.
    private static func things(in block: [String: CmsJSON], _ type: SiteBlockCatalogue.BlockType?) -> [SiteItem] {
        guard type?.fields.contains(where: { $0.key == "items" }) == true else { return [] }
        return (block.object("props")?["items"]?.arrayValue ?? []).indices.compactMap { SiteItem(SitePart(path: ["props", "items", .index($0)]), in: block) }
    }

    /// Whether a page has its title on it, in a band or in iOS's own bar.
    private func showsHeader(_ pageId: String) -> Bool {
        guard let page = page(pageId), json.string("shellPageId") != pageId, page.string("bodyType") ?? "blocks" == "blocks" else { return false }
        let own = page["masthead"], usual = page.bool("hideShell") == true ? nil : self[["theme", "defaultPageMasthead"]]
        return page.string("titleDisplay") != "hidden" || CmsMasthead.pageProps(CmsMasthead.isUnset(own) ? usual : own, title: page.string("title") ?? "") != nil
    }

    private func region(_ name: String, _ container: CmsJSON, at place: SitePlace, depth: Int, _ catalogue: SiteBlockCatalogue, _ parts: (SiteBlockRef) -> [SiteFormPart], into rows: inout [SiteOutlineRow]) {
        let holdsList = container.objectValue?["slots"] == nil
        rows.append(SiteOutlineRow(
            id: "\(place.pageId)/\(place.blockId ?? "page")/\(place.path.joined(separator: "/"))", kind: .region,
            title: name.prefix(1).uppercased() + name.dropFirst(), depth: depth, inside: holdsList ? place : nil,
            count: container.objectValue?["items"]?.arrayValue?.count ?? 0))
        list(container, at: place, depth: depth + 1, catalogue, parts, into: &rows)
    }

    private static func emptyRow(_ place: SitePlace, depth: Int) -> SiteOutlineRow {
        SiteOutlineRow(id: "\(place.pageId)/\(place.blockId ?? "page")/\(place.path.joined(separator: "/"))/empty", kind: .empty,
                       title: "Nothing here yet", depth: depth, inside: place)
    }

    /// What a person would call a block: the name it was given, else its own words, else its kind.
    static func title(_ block: [String: CmsJSON], type: SiteBlockCatalogue.BlockType?) -> String {
        if let name = block.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        let props = block.object("props") ?? [:]
        for key in ["title", "heading", "text", "label", "content", "message"] {
            let words = props.string(key) ?? props.object(key)?.string("text")
            // A value read from data ("@people.name") says nothing here.
            guard let line = words?.split(whereSeparator: \.isNewline).first.map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: " #*_>-")) }),
                  !line.isEmpty, !line.contains("@"), !line.hasPrefix("<") else { continue }
            return line.count > 48 ? line.prefix(47).trimmingCharacters(in: .whitespaces) + "…" : line
        }
        return type?.label ?? block.string("type") ?? "Block"
    }
}

/// Where a row dragged in the outline lands.
enum SiteOutlineDrop {
    /// `gap` counts the rows above the gap it was dropped in, with the dragged rows still in
    /// place, as a list's move reports it. Nil when nothing can go there.
    ///
    /// Beside an empty space means in it. A gap at the end of a container, before a row
    /// further out, belongs to the container: no other gap can mean "last inside".
    ///
    /// Blocks go among blocks. Over the cards of one means after that, and over the page's header means first.
    static func target(_ all: [SiteOutlineRow], moving: SiteOutlineRow, to gap: Int) -> (place: SitePlace, index: Int)? {
        let rows = all.filter(\.isPlace), gap = all.prefix(gap).filter(\.isPlace).count
        guard let start = rows.firstIndex(where: { $0.id == moving.id }) else { return nil }
        let end = rows[(start + 1)...].firstIndex { $0.depth <= moving.depth } ?? rows.count
        if gap > start, gap < end { return nil }  // into itself
        // The rows it would sit between, once it has left where it was.
        let above = rows.indices.last { $0 < gap && !(start..<end).contains($0) }.map { rows[$0] }
        let below = rows.indices.first { $0 >= gap && !(start..<end).contains($0) }.map { rows[$0] }
        for row in [above, below] { if let row, row.kind == .empty, let inside = row.inside { return (inside, 0) } }
        if let below, let place = below.place, below.depth >= (above?.depth ?? 0) { return (place, below.index) }
        if let above, let place = above.place { return (place, above.index + 1) }
        return nil
    }

    /// The place one of a block's things has once it is let go of in this gap. It goes among the others of its block and nowhere
    /// else. Nil for that, and for where it is.
    static func place(_ rows: [SiteOutlineRow], moving: SiteOutlineRow, to gap: Int) -> Int? {
        guard case .item(let block, let from, _) = moving.kind else { return nil }
        let own = rows.indices.filter { if case .item(block, _, _) = rows[$0].kind { true } else { false } }
        guard let first = own.first, let last = own.last, (first...(last + 1)).contains(gap) else { return nil }
        let above = own.last { $0 < gap && rows[$0].id != moving.id }.map { rows[$0].index }
        let to = above.map { $0 < from ? $0 + 1 : $0 } ?? 0
        return to == from ? nil : to
    }

    /// The place on its form that a part of it has then, which is nowhere off that form.
    static func spot(_ rows: [SiteOutlineRow], moving: SiteOutlineRow, to gap: Int) -> SiteFormPart.Spot? {
        guard case .part(let form, let part) = moving.kind else { return nil }
        let own = rows.indices.compactMap { index -> (at: Int, part: SiteFormPart)? in if case .part(form, let part) = rows[index].kind { (index, part) } else { nil } }
        guard let first = own.first?.at, let last = own.last?.at, (first...(last + 1)).contains(gap) else { return nil }
        return SiteForm.target(own.map(\.part), moving: part, to: gap - first)
    }
}
