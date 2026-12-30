import Foundation
import RipulCmsUI

/// A block, by its page and its id. Copies of a page can share block ids, so the page is part of it.
public struct SiteBlockRef: Hashable, Sendable {
    public var pageId: String
    public var blockId: String

    public init(pageId: String, blockId: String) {
        self.pageId = pageId
        self.blockId = blockId
    }
}

/// A list blocks sit in: a page's body, a region of its layout, the blocks inside a
/// container block, or one cell of a form's grid.
public struct SitePlace: Hashable, Sendable {
    public var pageId: String
    /// The block that holds the list; nil for the page itself.
    public var blockId: String?
    /// Named regions between that and the list, outermost first. A grid's cell is `cell:<name>`.
    public var path: [String]

    public init(pageId: String, blockId: String? = nil, path: [String] = []) {
        self.pageId = pageId
        self.blockId = blockId
        self.path = path
    }

    static let cellPrefix = "cell:"
}

/// A CMS site as the server keeps it, and every change the editor makes to it.
///
/// It stays JSON throughout. A save sends whole pages back, and the renderer's own
/// types leave out what the phone has no use for (scripts, canvas positions, a
/// website's settings), so editing those would quietly delete the rest.
///
/// It holds values only: no network, no screen. `SiteEditor` keeps one, with its
/// undo history, and shows it on the phones.
public struct SiteDocument: Equatable, Sendable {
    public private(set) var json: [String: CmsJSON]

    public init(json: [String: CmsJSON]) { self.json = json }

    public init(data: Data) throws {
        guard let object = try SiteJSON.decode(data).objectValue else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "A site is a JSON object"))
        }
        json = object
    }

    public func data() throws -> Data { try SiteJSON.encode(.object(json)) }

    public var id: String { json.string("id") ?? "" }
    public var name: String { json.string("name") ?? "" }
    /// The save this copy was read at. Sent back with a save, so one made over a newer one is refused.
    public var updatedAt: String? { json.string("updatedAt") }

    /// Set a value anywhere outside the pages (the theme, the landing page). Nil takes it away.
    public mutating func set(_ path: [SiteKey], to value: CmsJSON?) {
        json = CmsJSON.object(json).setting(path[...], to: value)?.objectValue ?? json
    }

    public subscript(path: [SiteKey]) -> CmsJSON? { CmsJSON.object(json)[path] }

    // MARK: - Pages

    var rawPages: [CmsJSON] {
        get { json["pages"]?.arrayValue ?? [] }
        set { json["pages"] = .array(newValue) }
    }

    public var pageIds: [String] { rawPages.compactMap { $0.objectValue?.string("id") } }

    public func page(_ id: String) -> [String: CmsJSON]? {
        rawPages.first { $0.objectValue?.string("id") == id }?.objectValue
    }

    public func page(slug: String) -> [String: CmsJSON]? {
        rawPages.first { $0.objectValue?.string("slug") == slug }?.objectValue
    }

    @discardableResult
    public mutating func setPage(_ id: String, _ path: [SiteKey], to value: CmsJSON?) -> Bool {
        changePage(id) { page in
            page = CmsJSON.object(page).setting(path[...], to: value)?.objectValue ?? page
        }
    }

    /// A new, empty page after `after` (or last). Its address is made from the title.
    @discardableResult
    public mutating func addPage(title: String, after: String? = nil) -> String {
        let id = SiteNames.newID("page")
        let page: [String: CmsJSON] = [
            "id": .string(id),
            "slug": .string(freePageSlug(SiteNames.slug(title, fallback: "page"))),
            "title": .string(title),
            "bodyType": .string("blocks"),
            "body": .string(""),
            "blocks": .object(["layout": .string("list"), "items": .array([])]),
        ]
        insertPage(page, after: after)
        return id
    }

    /// A copy of a page, beside it. Its blocks keep their names, so ones that refer to each
    /// other still do, and get ids of their own. A web address belongs to one page, so the
    /// copy has none.
    @discardableResult
    public mutating func copyPage(_ id: String, title: String? = nil) -> String? {
        guard var page = page(id) else { return nil }
        let newId = SiteNames.newID("page")
        let newTitle = title ?? "\(page.string("title") ?? "Page") copy"
        page["id"] = .string(newId)
        page["slug"] = .string(freePageSlug(title.map { SiteNames.slug($0, fallback: "page") } ?? page.string("slug") ?? "page"))
        page["title"] = .string(newTitle)
        page.removeValue(forKey: "path")
        if let blocks = page["blocks"] { page["blocks"] = Self.withFreshIDs(blocks) }
        insertPage(page, after: id)
        return newId
    }

    @discardableResult
    public mutating func removePage(_ id: String) -> Bool {
        let count = rawPages.count
        rawPages.removeAll { $0.objectValue?.string("id") == id }
        for key in ["landingPageId", "loginPageId", "shellPageId"] where json.string(key) == id { json.removeValue(forKey: key) }
        return rawPages.count != count
    }

    /// Put in a page made earlier (`SiteEditor` makes one once, so making the change again gives the same page).
    mutating func insertMade(_ page: [String: CmsJSON], after: String?) -> Bool {
        guard let id = page.string("id"), self.page(id) == nil else { return false }
        var page = page
        page["slug"] = .string(freePageSlug(page.string("slug") ?? "page"))
        insertPage(page, after: after)
        return true
    }

    private mutating func insertPage(_ page: [String: CmsJSON], after: String?) {
        var pages = rawPages
        let index = after.flatMap { id in pages.firstIndex { $0.objectValue?.string("id") == id } }.map { $0 + 1 }
        pages.insert(.object(page), at: index ?? pages.count)
        rawPages = pages
    }

    /// `base`, or `base-2`, `base-3`… where a page has it already.
    func freePageSlug(_ base: String) -> String {
        let taken = Set(rawPages.compactMap { $0.objectValue?.string("slug") })
        return SiteNames.free(base, taken: taken, separator: "-")
    }

    @discardableResult
    private mutating func changePage(_ id: String, _ change: (inout [String: CmsJSON]) -> Void) -> Bool {
        var pages = rawPages
        guard let index = pages.firstIndex(where: { $0.objectValue?.string("id") == id }),
              var page = pages[index].objectValue else { return false }
        change(&page)
        pages[index] = .object(page)
        rawPages = pages
        return true
    }

    // MARK: - Blocks

    public func block(_ ref: SiteBlockRef) -> [String: CmsJSON]? {
        if let form = ref.form { return self.form(form) }
        guard var block = kept(ref) else { return ref.blockId == CmsMasthead.pageBlockId ? header(of: ref.pageId) : nil }
        // A header is changed in the same way wherever it is kept.
        if block.string("type") == "masthead", let own = block.object("props") { block["props"] = .object(SiteHeader(own: own).props) }
        return block
    }

    /// A block as its page keeps it, to be put somewhere else.
    func kept(_ ref: SiteBlockRef) -> [String: CmsJSON]? {
        var found: [String: CmsJSON]?
        walk(ref.pageId) { _, blocks in
            found = blocks.lazy.compactMap(\.objectValue).first { $0.string("id") == ref.blockId }
            return found == nil
        }
        return found
    }

    /// A page's title, and the band it may stand on. They are set on the page, and drawn, picked and
    /// changed as if they were its first block.
    private func header(of pageId: String) -> [String: CmsJSON]? {
        pageHeader(pageId).map { ["id": .string(CmsMasthead.pageBlockId), "type": .string("masthead"), "name": .string("Page header"), "props": .object($0.props)] }
    }

    private func pageHeader(_ pageId: String) -> SiteHeader? {
        guard let page = page(pageId) else { return nil }
        let own = page["masthead"] ?? .null, isPlain = own.objectValue == nil && own != .null && own != .string("")
        return SiteHeader(own: own.objectValue ?? page.string("masthead").map { $0.isEmpty ? [:] : ["style": .string($0)] } ?? [:], name: page.string("title") ?? "",
                          usual: isPlain ? own : own.objectValue == nil ? self[["theme", "defaultPageMasthead"]] ?? .null : nil)
    }

    private mutating func changeHeader(of pageId: String, _ change: (inout [String: CmsJSON]) -> Void) -> Bool {
        guard var block = header(of: pageId), let before = pageHeader(pageId) else { return false }
        change(&block)
        let after = before.setting(block.object("props") ?? [:])
        return changePage(pageId) { page in
            if after.name != before.name { page["title"] = .string(after.name ?? "") }
            if after.own != before.own { page["masthead"] = .object(after.own) }
        }
    }

    /// The list a block sits in, and its position there.
    public func place(of ref: SiteBlockRef) -> (place: SitePlace, index: Int)? {
        var found: (SitePlace, Int)?
        walk(ref.pageId) { place, blocks in
            if let index = blocks.firstIndex(where: { $0.objectValue?.string("id") == ref.blockId }) { found = (place, index) }
            return found == nil
        }
        return found
    }

    /// The blocks a block sits inside, outermost first.
    public func ancestors(of ref: SiteBlockRef) -> [SiteBlockRef] {
        var out: [SiteBlockRef] = []
        var current = ref
        while let holder = place(of: current)?.place.blockId {
            current = SiteBlockRef(pageId: ref.pageId, blockId: holder)
            out.insert(current, at: 0)
        }
        return out
    }

    /// How many blocks a place holds, or nil when there is no such place.
    public func count(in place: SitePlace) -> Int? {
        var found: Int?
        walk(place.pageId) { here, blocks in
            if here == place { found = blocks.count }
            return found == nil
        }
        return found
    }

    /// Set one value of a block, by its path from the block itself (`["props", "title"]`).
    /// Nil takes it away, which is how a setting goes back to its default.
    @discardableResult
    public mutating func set(_ ref: SiteBlockRef, _ path: [SiteKey], to value: CmsJSON?) -> Bool {
        changeBlock(ref) { block in
            block = CmsJSON.object(block).setting(path[...], to: value)?.objectValue ?? block
        }
    }

    /// Say this in a text. One that a row says is kept in two settings (`SiteRowText`).
    @discardableResult
    mutating func say(_ ref: SiteBlockRef, _ path: [SiteKey], _ text: String, isOfRow: Bool) -> Bool {
        guard isOfRow, let column = SiteRowText.column(of: path) else { return set(ref, path, to: .string(text)) }
        return changeBlock(ref) { block in
            let json = CmsJSON.object(block), kept = SiteRowText.kept(text, column: json[column])
            block = json.setting(path[...], to: kept.words)?.setting(column[...], to: kept.column)?.objectValue ?? block
        }
    }

    /// Put a block at a position in a place. A container that has no list yet is given one.
    @discardableResult
    public mutating func insert(_ block: [String: CmsJSON], in place: SitePlace, at index: Int) -> Bool {
        changeList(place) { $0.insert(.object(block), at: min(max(index, 0), $0.count)) }
    }

    @discardableResult
    public mutating func remove(_ ref: SiteBlockRef) -> [String: CmsJSON]? {
        guard let at = place(of: ref), let block = kept(ref) else { return nil }
        return changeList(at.place) { $0.remove(at: at.index) } ? block : nil
    }

    /// Move a block to a position in a place on the same page. `index` counts the list as it
    /// is before the move, as a drag reports it. Refuses to put a block inside itself.
    @discardableResult
    public mutating func move(_ ref: SiteBlockRef, to place: SitePlace, at index: Int) -> Bool {
        guard place.pageId == ref.pageId, let from = self.place(of: ref), let block = kept(ref) else { return false }
        if let holder = place.blockId {
            let inside = SiteBlockRef(pageId: ref.pageId, blockId: holder)
            if holder == ref.blockId || ancestors(of: inside).contains(ref) { return false }
        }
        var target = index
        if from.place == place {
            if index == from.index || index == from.index + 1 { return false }  // it is there already
            if index > from.index { target -= 1 }
        }
        var next = self
        guard next.remove(ref) != nil, next.insert(block, in: place, at: target) else { return false }
        self = next
        return true
    }

    /// Copy a block to just after itself: new ids, and new names where one is taken.
    public mutating func copy(_ ref: SiteBlockRef) -> SiteBlockRef? {
        guard let at = place(of: ref), let block = kept(ref) else { return nil }
        let copy = Self.fresh(block, taken: blockSlugs())
        guard insert(copy, in: at.place, at: at.index + 1), let id = copy.string("id") else { return nil }
        return SiteBlockRef(pageId: ref.pageId, blockId: id)
    }

    /// Every block name on the site. A new block's is made to differ from all of them.
    public func blockSlugs() -> Set<String> {
        var slugs = Set<String>()
        for id in pageIds {
            walk(id) { _, blocks in
                for block in blocks { if let slug = block.objectValue?.string("slug") { slugs.insert(slug) } }
                return true
            }
        }
        return slugs
    }

    @discardableResult
    private mutating func changeBlock(_ ref: SiteBlockRef, _ change: (inout [String: CmsJSON]) -> Void) -> Bool {
        if let form = ref.form { return changeForm(form, change) }
        if ref.blockId == CmsMasthead.pageBlockId { return changeHeader(of: ref.pageId, change) }
        guard let blocks = page(ref.pageId)?["blocks"], let changed = Self.changing(blocks, block: ref.blockId, { block in
            guard block.string("type") == "masthead", let own = block.object("props") else { return change(&block) }
            let header = SiteHeader(own: own)
            block["props"] = .object(header.props)
            change(&block)
            block["props"] = .object(header.setting(block.object("props") ?? [:]).own)
        }) else { return false }
        return changePage(ref.pageId) { $0["blocks"] = changed }
    }

    private mutating func changeList(_ place: SitePlace, _ change: (inout [CmsJSON]) -> Void) -> Bool {
        guard let holder = place.blockId else {
            guard let changed = Self.changing(page(place.pageId)?["blocks"], list: place.path[...], change) else { return false }
            return changePage(place.pageId) { $0["blocks"] = changed }
        }
        let ref = SiteBlockRef(pageId: place.pageId, blockId: holder)
        guard let block = block(ref) else { return false }
        if let cell = place.path.first, cell.hasPrefix(SitePlace.cellPrefix) {
            let path: [SiteKey] = ["props", "gridLayout", "slots", .key(String(cell.dropFirst(SitePlace.cellPrefix.count)))]
            guard let changed = Self.changing(CmsJSON.object(block)[path], list: place.path.dropFirst(), change) else { return false }
            return set(ref, path, to: changed)
        }
        guard let changed = Self.changing(block["children"], list: place.path[...], change) else { return false }
        return set(ref, ["children"], to: changed)
    }

    // MARK: - Walking the tree

    /// Every list of blocks on a page, outermost first, until `visit` returns false.
    /// Nothing has been put on the page yet.
    func isEmpty(_ pageId: String) -> Bool {
        var isEmpty = page(pageId) != nil
        walk(pageId) { _, blocks in
            isEmpty = isEmpty && blocks.isEmpty
            return isEmpty
        }
        return isEmpty
    }

    func walk(_ pageId: String, _ visit: (SitePlace, [CmsJSON]) -> Bool) {
        guard let blocks = page(pageId)?["blocks"] else { return }
        _ = Self.walk(blocks, at: SitePlace(pageId: pageId), visit)
    }

    private static func walk(_ container: CmsJSON, at place: SitePlace, _ visit: (SitePlace, [CmsJSON]) -> Bool) -> Bool {
        guard let object = container.objectValue else { return true }
        if let items = object["items"]?.arrayValue {
            guard visit(place, items) else { return false }
            for block in items.lazy.compactMap(\.objectValue) {
                guard let id = block.string("id") else { continue }
                for held in heldContainers(block) {
                    let inside = SitePlace(pageId: place.pageId, blockId: id, path: held.name.map { [$0] } ?? [])
                    guard walk(held.container, at: inside, visit) else { return false }
                }
            }
        }
        if let slots = object["slots"]?.objectValue {
            for name in regionNames(slots) {
                var inside = place
                inside.path.append(name)
                guard walk(slots[name] ?? .null, at: inside, visit) else { return false }
            }
        }
        return true
    }

    /// What a block holds: its own blocks (no name), and the cells of a form's grid.
    static func heldContainers(_ block: [String: CmsJSON]) -> [(name: String?, container: CmsJSON)] {
        var out: [(String?, CmsJSON)] = []
        if let children = block["children"], children.objectValue != nil { out.append((nil, children)) }
        if let cells = block.object("props")?.object("gridLayout")?.object("slots") {
            for name in cellNames(block) where cells[name]?.objectValue != nil { out.append((SitePlace.cellPrefix + name, cells[name]!)) }
        }
        return out
    }

    /// A grid's cells as they are read: along each row, then down.
    static func cellNames(_ block: [String: CmsJSON]) -> [String] {
        let grid = block.object("props")?.object("gridLayout") ?? [:]
        func spot(_ name: String) -> (Double, Double) {
            let at = grid.object("placements")?.object("__slot:\(name)") ?? [:]
            return (at.double("row") ?? .infinity, at.double("col") ?? .infinity)
        }
        return (grid.object("slots") ?? [:]).keys.sorted { a, b in
            let x = spot(a), y = spot(b)
            return x == y ? a < b : x < y
        }
    }

    /// A layout's regions in the order they are read: what is above and to the left first.
    static func regionNames(_ slots: [String: CmsJSON]) -> [String] {
        let order = ["header", "top", "left", "sidebar", "main", "content", "right", "bottom", "footer"]
        return slots.keys.sorted {
            let a = order.firstIndex(of: $0) ?? order.count, b = order.firstIndex(of: $1) ?? order.count
            return a == b ? $0.localizedStandardCompare($1) == .orderedAscending : a < b
        }
    }

    /// `container` with a block inside it changed, or nil when it isn't there.
    private static func changing(_ container: CmsJSON, block id: String, _ change: (inout [String: CmsJSON]) -> Void) -> CmsJSON? {
        guard var object = container.objectValue else { return nil }
        if var items = object["items"]?.arrayValue {
            for index in items.indices {
                guard var block = items[index].objectValue else { continue }
                if block.string("id") == id {
                    change(&block)
                } else if let children = block["children"], let changed = changing(children, block: id, change) {
                    block["children"] = changed
                } else if let (name, changed) = changingCell(block, block: id, change) {
                    block["props"] = block["props"]?.setting(["gridLayout", "slots", .key(name)], to: changed)
                } else {
                    continue
                }
                items[index] = .object(block)
                object["items"] = .array(items)
                return .object(object)
            }
        }
        if var slots = object["slots"]?.objectValue {
            for (name, slot) in slots {
                guard let changed = changing(slot, block: id, change) else { continue }
                slots[name] = changed
                object["slots"] = .object(slots)
                return .object(object)
            }
        }
        return nil
    }

    private static func changingCell(_ block: [String: CmsJSON], block id: String,
                                     _ change: (inout [String: CmsJSON]) -> Void) -> (String, CmsJSON)? {
        for (name, cell) in block.object("props")?.object("gridLayout")?.object("slots") ?? [:] {
            if let changed = changing(cell, block: id, change) { return (name, changed) }
        }
        return nil
    }

    /// `container` with the list at the end of `path` changed. A missing container is an
    /// empty list; one laid out in regions needs one of them named.
    private static func changing(_ container: CmsJSON?, list path: ArraySlice<String>, _ change: (inout [CmsJSON]) -> Void) -> CmsJSON? {
        var object = container?.objectValue ?? ["layout": .string("list"), "items": .array([])]
        guard let region = path.first else {
            guard object["slots"] == nil else { return nil }
            var items = object["items"]?.arrayValue ?? []
            change(&items)
            object["items"] = .array(items)
            return .object(object)
        }
        guard var slots = object["slots"]?.objectValue, let slot = slots[region],
              let changed = changing(slot, list: path.dropFirst(), change) else { return nil }
        slots[region] = changed
        object["slots"] = .object(slots)
        return .object(object)
    }

    // MARK: - Copies

    /// A copy ready to insert: every block in it gets a new id, one whose name is taken a new
    /// name, and anything in the copy that used an old name of a block inside it follows.
    static func fresh(_ block: [String: CmsJSON], taken: Set<String>) -> [String: CmsJSON] {
        var taken = taken
        var renamed: [String: String] = [:]
        let own = block.string("slug")
        func visit(_ json: CmsJSON) -> CmsJSON {
            switch json {
            case .array(let list): return .array(list.map(visit))
            case .object(var object):
                if isBlock(object) {
                    object["id"] = .string(SiteNames.newID("block"))
                    if let slug = object.string("slug") {
                        let next = SiteNames.free(slug, taken: taken, separator: "_")
                        taken.insert(next)
                        if next != slug {
                            object["slug"] = .string(next)
                            if slug != own { renamed[slug] = next }
                        }
                    }
                }
                return .object(object.mapValues(visit))
            default: return json
            }
        }
        var copy = visit(.object(block))
        for (old, new) in renamed { copy = SiteReferences.renaming(old, to: new, in: copy) }
        var out = copy.objectValue ?? block
        out.removeValue(forKey: "position")  // a place on a canvas is the original's
        return out
    }

    /// New ids for every block in a container, names kept.
    static func withFreshIDs(_ json: CmsJSON) -> CmsJSON {
        switch json {
        case .array(let list): return .array(list.map(withFreshIDs))
        case .object(var object):
            if isBlock(object) { object["id"] = .string(SiteNames.newID("block")) }
            return .object(object.mapValues(withFreshIDs))
        default: return json
        }
    }

    /// The first of its kind: a card is born saying something, or there is nothing to see or tap.
    static func newItem(_ new: [String: CmsJSON]) -> CmsJSON {
        let item = CmsJSON.object(new)
        return freshItem(item[["card"]]?.objectValue?.isEmpty == true ? item.setting(["card", "title"], to: .string("New card")) ?? item : item)
    }

    /// A copy of one of a block's items. A written card is told apart by its id, and isn't drawn without one.
    static func freshItem(_ item: CmsJSON) -> CmsJSON {
        if item[["card"]]?.objectValue != nil { return item.setting(["card", "id"], to: .string(SiteNames.newID("card"))) ?? item }
        guard item[["id"]] != nil else { return item }
        return item.setting(["id"], to: .string(SiteNames.newID("item"))) ?? item
    }

    static func isBlock(_ object: [String: CmsJSON]) -> Bool {
        object.string("type") != nil && object.string("id") != nil && object["props"]?.objectValue != nil
    }
}

/// Ids and names, made as the web's designer makes them.
enum SiteNames {
    static func newID(_ kind: String) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return "\(kind)_" + String((0..<8).map { _ in letters.randomElement()! })
    }

    /// "Holiday & leave" as "holiday-leave".
    static func slug(_ text: String, fallback: String, separator: Character = "-") -> String {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).lowercased()
        let words = plain.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return words.isEmpty ? fallback : words.joined(separator: String(separator))
    }

    /// `base`, or the first of `base2`, `base3`… (with the separator between) nobody has.
    static func free(_ base: String, taken: Set<String>, separator: String) -> String {
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base)\(separator)\(number)") { number += 1 }
        return "\(base)\(separator)\(number)"
    }
}

/// Where one block's settings name another block, by the web's rules (`findSlugReferences`).
enum SiteReferences {
    private static let blockKey = try! NSRegularExpression(pattern: "^(gridSlug|targetGridId|targetBlockSlug|blockSlug|columnDefsRef)$|(Block|Grid)(Slug|Id)$")
    private static let viewKey = try! NSRegularExpression(pattern: "(^v|V)iew$")

    static func renaming(_ old: String, to new: String, in json: CmsJSON) -> CmsJSON {
        let token = try! NSRegularExpression(pattern: "(?<![\\\\\\w])@\(NSRegularExpression.escapedPattern(for: old))(?=\\.)")
        func visit(_ json: CmsJSON, key: String?, ofBlock: Bool) -> CmsJSON {
            switch json {
            case .array(let list): return .array(list.map { visit($0, key: nil, ofBlock: false) })
            case .object(let object):
                let isBlock = SiteDocument.isBlock(object)
                return .object(Dictionary(uniqueKeysWithValues: object.map { ($0.key, visit($0.value, key: $0.key, ofBlock: isBlock)) }))
            case .string(let text):
                guard let key, !(ofBlock && (key == "slug" || key == "id")) else { return json }
                if text == old, matches(blockKey, key) { return .string(new) }
                if text.hasPrefix("\(old):"), matches(viewKey, key) { return .string(new + text.dropFirst(old.count)) }
                guard text.contains("@\(old).") else { return json }
                return .string(token.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                              withTemplate: NSRegularExpression.escapedTemplate(for: "@\(new)")))
            default: return json
            }
        }
        return visit(json, key: nil, ofBlock: false)
    }

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
