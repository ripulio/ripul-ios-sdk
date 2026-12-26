import Foundation
import RipulCmsCore

/// One line of a page's outline: a block, a named region of its layout, or the empty
/// space in one that holds nothing yet, which is somewhere to drop and to add.
public struct SiteOutlineRow: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case block(SiteBlockRef, type: String)
        case region
        case empty
    }

    public let id: String
    public let kind: Kind
    public let title: String
    /// What kind of block it is, when the title is a name or the block's own words.
    public let detail: String?
    public let depth: Int
    public let isHidden: Bool
    /// The list the row is in and its position there; a region has none.
    public let place: SitePlace?
    public let index: Int
    /// Where something put inside it goes: a region, a block that holds blocks, or an empty space.
    public let inside: SitePlace?
    /// How many blocks it holds directly.
    public let count: Int

    public var ref: SiteBlockRef? {
        if case .block(let ref, _) = kind { return ref }
        return nil
    }
}

extension SiteDocument {
    /// A page's blocks in reading order, each with how deep it sits.
    public func outline(_ pageId: String, catalogue: SiteBlockCatalogue) -> [SiteOutlineRow] {
        guard let blocks = page(pageId)?["blocks"] else { return [] }
        var rows: [SiteOutlineRow] = []
        list(blocks, at: SitePlace(pageId: pageId), depth: 0, catalogue: catalogue, into: &rows)
        return rows
    }

    private func list(_ container: CmsJSON, at place: SitePlace, depth: Int, catalogue: SiteBlockCatalogue, into rows: inout [SiteOutlineRow]) {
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
            if takesBlocks, block["children"] == nil { rows.append(Self.emptyRow(SitePlace(pageId: place.pageId, blockId: id), depth: depth + 1)) }
            var cells = 0
            for (name, container) in held {
                let inner = SitePlace(pageId: place.pageId, blockId: id, path: name.map { [$0] } ?? [])
                if name != nil {
                    cells += 1
                    region("Cell \(cells)", container, at: inner, depth: depth + 1, catalogue: catalogue, into: &rows)
                } else {
                    list(container, at: inner, depth: depth + 1, catalogue: catalogue, into: &rows)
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
                list(slots[name] ?? .null, at: inner, depth: depth, catalogue: catalogue, into: &rows)
            } else {
                region(name, slots[name] ?? .null, at: inner, depth: depth, catalogue: catalogue, into: &rows)
            }
        }
    }

    private func region(_ name: String, _ container: CmsJSON, at place: SitePlace, depth: Int, catalogue: SiteBlockCatalogue, into rows: inout [SiteOutlineRow]) {
        let holdsList = container.objectValue?["slots"] == nil
        rows.append(SiteOutlineRow(
            id: "\(place.pageId)/\(place.blockId ?? "page")/\(place.path.joined(separator: "/"))", kind: .region,
            title: name.prefix(1).uppercased() + name.dropFirst(),
            detail: nil, depth: depth, isHidden: false, place: nil, index: 0, inside: holdsList ? place : nil,
            count: container.objectValue?["items"]?.arrayValue?.count ?? 0))
        list(container, at: place, depth: depth + 1, catalogue: catalogue, into: &rows)
    }

    private static func emptyRow(_ place: SitePlace, depth: Int) -> SiteOutlineRow {
        SiteOutlineRow(id: "\(place.pageId)/\(place.blockId ?? "page")/\(place.path.joined(separator: "/"))/empty", kind: .empty,
                       title: "Nothing here yet", detail: nil, depth: depth, isHidden: false, place: nil, index: 0, inside: place, count: 0)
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
public enum SiteOutlineDrop {
    /// `gap` counts the rows above the gap it was dropped in, with the dragged rows still in
    /// place, as a list's move reports it. Nil when nothing can go there.
    ///
    /// Beside an empty space means in it. A gap at the end of a container, before a row
    /// further out, belongs to the container: no other gap can mean "last inside".
    public static func target(_ rows: [SiteOutlineRow], moving: SiteOutlineRow, to gap: Int) -> (place: SitePlace, index: Int)? {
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
}
