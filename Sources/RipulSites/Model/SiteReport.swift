import Foundation
import RipulCmsCore

/// What publishing a draft would do, in the words the site's own lists use. The server knows a page
/// by its address and a setting by its path; a person knows the page's title and the block's words.
public struct SiteReport: Equatable, Sendable {
    public struct Change: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let kind: SiteChange.Kind
        /// What is different in it, a line each.
        public let details: [String]
    }

    /// Something changed both here and on the live site, to choose between.
    public struct Clash: Identifiable, Equatable, Sendable {
        /// The server's path for it, which a choice is given by.
        public let id: String
        public let title: String
        /// The page it is on.
        public let place: String?
        public let mine: String
        public let live: String
    }

    public let changes: [Change]
    public let clashes: [Clash]
    /// What the server would refuse, in its words.
    public let problems: [String]

    /// `before` is the site as it was when the draft was made. Without it the pages are named and what changed on them is not.
    init(_ review: SiteReview, now: SiteDocument, before: SiteDocument?, catalogue: SiteBlockCatalogue) {
        var changes: [Change] = [], theme: [String] = []
        for change in review.changes {
            let parts = change.id.split(separator: ".", maxSplits: 1).map(String.init)
            switch parts[0] {
            case "pages" where parts.count == 2:
                let details = change.kind == .modified ? before.map { now.differences(on: parts[1], since: $0, catalogue: catalogue) } ?? [] : []
                changes.append(Change(id: change.id, title: Self.page(parts[1], now, before) ?? change.label, kind: change.kind, details: details))
            // A site's saved actions are changed here by their forms alone.
            case "mutations" where parts.count == 2:
                let details = change.kind == .modified ? before.map { now.differences(onForm: parts[1], since: $0, catalogue: catalogue) } ?? [] : []
                changes.append(Change(id: change.id, title: Self.form(parts[1], now, before) ?? change.label, kind: change.kind, details: details))
            case "theme": theme.append(parts.count == 2 ? SiteFieldShape.words(parts[1]) : "")
            case "landingPageId", "loginPageId", "shellPageId":
                changes.append(Change(id: change.id, title: Self.parts[parts[0]]!, kind: change.kind, details: [Self.page(now.json.string(parts[0]) ?? "", now, before)].compactMap { $0 }))
            default: changes.append(Change(id: change.id, title: Self.parts[parts[0]] ?? change.label, kind: change.kind, details: []))
            }
        }
        if !theme.isEmpty {
            // Colour by colour, as the theme editor lists them. Without the old copy, which parts of it.
            let lines = before.map { SiteThemeChange.between($0.themeJSON, now.themeJSON).map(\.line) } ?? []
            changes.append(Change(id: "theme", title: "Theme", kind: .modified, details: lines.isEmpty ? theme.filter { !$0.isEmpty } : lines))
        }
        self.changes = changes
        clashes = review.conflicts.map { Self.clash($0, now, before, catalogue) }
        problems = review.problems
    }

    private static let parts = ["name": "The site's name", "description": "The site's description", "landingPageId": "The page it opens on",
                                "loginPageId": "Its sign-in page", "shellPageId": "The frame around its pages"]

    private static func page(_ id: String, _ now: SiteDocument, _ before: SiteDocument?) -> String? {
        (now.page(id) ?? before?.page(id)).map { $0.string("title").flatMap { $0.isEmpty ? nil : $0 } ?? $0.string("slug") ?? id }
    }

    private static func form(_ slug: String, _ now: SiteDocument, _ before: SiteDocument?) -> String? { (now.form(slug) ?? before?.form(slug))?.string("name").map { "Form “\($0)”" } }

    /// "pages.<page>.blocks.items.<block>.props.content" is the content of a block, on a page.
    private static func clash(_ conflict: SiteConflict, _ now: SiteDocument, _ before: SiteDocument?, _ catalogue: SiteBlockCatalogue) -> Clash {
        let steps = conflict.id.split(separator: ".").map(String.init)
        var title = conflict.label, place: String?
        if steps.count > 1, steps[0] == "pages", let page = page(steps[1], now, before) {
            var setting = steps[2...], block: [String: CmsJSON]?
            for index in steps.indices.dropFirst(2) {
                let ref = SiteBlockRef(pageId: steps[1], blockId: steps[index])
                // By the words both sides know it by: its own may be what they changed.
                guard let found = before?.block(ref) ?? now.block(ref) else { continue }
                (block, setting) = (found, steps[(index + 1)...])
            }
            let type = block.flatMap { catalogue[$0.string("type") ?? ""] }
            if setting.first == "props" { setting = setting.dropFirst() }
            let words = setting.first.map { type?.name(of: $0) ?? SiteFieldShape.words($0) }
            title = [block.map { SiteDocument.title($0, type: type) }, words].compactMap { $0 }.joined(separator: ": ")
            if title.isEmpty { title = page } else { place = page }
        } else if steps.count > 1, steps[0] == "mutations", let form = form(steps[1], now, before) {
            // The boxes are kept as one list, whichever of them was changed.
            let setting = steps.count > 4 && steps[3] == "form" ? catalogue[SiteDocument.formType]?.name(of: steps[4]) ?? SiteFieldShape.words(steps[4]) : steps.contains("inputs") ? "Its boxes" : nil
            title = [form, setting].compactMap { $0 }.joined(separator: ": ")
        } else if steps.first == "theme" {
            let place = Array(steps.dropFirst())
            title = (["Theme"] + (SiteThemeWords.title(path: place).map { [$0] } ?? place.map(SiteFieldShape.words))).joined(separator: ": ")
        }
        // One side took it away: which of its settings the other changed is no matter.
        let isGone = conflict.mine == nil || conflict.live == nil
        return Clash(id: conflict.id, title: title, place: place, mine: words(conflict.mine, isGone), live: words(conflict.live, isGone))
    }

    private static func words(_ value: CmsJSON?, _ isGone: Bool) -> String {
        switch value {
        case nil: return "Deleted"
        case .string(let text):
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return line.isEmpty ? "Empty" : line.count > 90 ? "“\(line.prefix(89))…”" : "“\(line)”"
        case .number(let number): return number.formatted(.number.precision(.fractionLength(0...4)).grouping(.never))
        case .bool(let isOn): return isOn ? "On" : "Off"
        case .array(let list) where !isGone: return list.count == 1 ? "1 item" : "\(list.count) items"
        case .null: return "Nothing"
        default: return isGone ? "Changed" : "Set another way"
        }
    }
}

extension SiteBlockCatalogue.BlockType {
    /// What a setting is called, by the key it is kept under.
    func name(of key: String) -> String? { fields.first { $0.key == key }?.label }
}

extension SiteDocument {
    /// What is different on a page since an earlier copy of the site, in reading order, a line each.
    func differences(on pageId: String, since before: SiteDocument, catalogue: SiteBlockCatalogue) -> [String] {
        guard let new = page(pageId), let old = before.page(pageId) else { return [] }
        var out: [String] = []
        let was = old.string("title") ?? ""
        if was != new.string("title") ?? "" { out.append("Was called “\(was)”") }
        var settings = Set(new.keys).union(old.keys).subtracting(["title", "blocks"]).filter { new[$0] != old[$0] }.map(SiteFieldShape.words).sorted()
        if Self.bare(new["blocks"]) != Self.bare(old["blocks"]) { settings.append("Layout") }
        if !settings.isEmpty { out.append("Page settings: \(settings.joined(separator: ", "))") }
        out += SiteThemeCut.all(from: old["masthead"], to: new["masthead"]).map(\.line)

        let here = standing(on: pageId), there = before.standing(on: pageId)
        let isHere = Dictionary(here.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let wasThere = Dictionary(there.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let moved = Self.moved(from: wasThere, to: here)
        for block in here {
            let type = catalogue[block.json.string("type") ?? ""], name = Self.title(block.json, type: type)
            guard let earlier = wasThere[block.id] else {
                // What came inside something new came with it.
                if block.holder.map({ wasThere[$0] != nil }) ?? true { out.append("Added “\(name)”") }
                continue
            }
            if moved.contains(block.id) { out.append("Moved “\(name)”") }
            if let line = Self.change(from: earlier.json, to: block.json, called: name, type: type) { out.append(line) }
            out += SiteThemeCut.all(from: .object(Self.own(earlier.json)), to: .object(Self.own(block.json))).map(\.line)
        }
        for block in there where isHere[block.id] == nil && block.holder.map({ isHere[$0] != nil }) ?? true {
            out.append("Deleted “\(Self.title(block.json, type: catalogue[block.json.string("type") ?? ""]))”")
        }
        return out
    }

    /// The same of a form: its own settings, its boxes by what each is saved as, and how they are laid out.
    func differences(onForm slug: String, since before: SiteDocument, catalogue: SiteBlockCatalogue) -> [String] {
        guard let new = form(slug), let old = before.form(slug), new != old else { return [] }
        let type = catalogue[SiteDocument.formType], lists = ["inputs", "sections", "steps"]
        var out: [String] = []
        func changed(_ a: [String: CmsJSON], _ b: [String: CmsJSON], but left: [String]) -> [String] { Set(a.keys).union(b.keys).subtracting(left).filter { a[$0] != b[$0] }.sorted() }
        func said(_ keys: [String], at path: [SiteKey], in block: [String: CmsJSON]) -> String {
            let fields = path.count == 1 ? type?.fields ?? [] : type?.fields(at: path, in: block) ?? [], order = Dictionary(fields.enumerated().map { ($1.key, $0) }) { first, _ in first }
            let names = keys.sorted { (order[$0] ?? .max, $0) < (order[$1] ?? .max, $1) }.map { key in fields.first { $0.key == key }?.label ?? SiteFieldShape.words(key) }
            return names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
        }
        if new.string("name") != old.string("name") { out.append("Was called “\(old.string("name") ?? "")”") }
        let own = changed(old.object("props") ?? [:], new.object("props") ?? [:], but: lists)
        if !own.isEmpty { out.append(said(own, at: ["props"], in: new)) }

        let there = Dictionary(SiteForm.boxes(in: old).compactMap { box in box.string("name").map { ($0, box) } }) { first, _ in first }
        for (index, box) in SiteForm.boxes(in: new).enumerated() {
            guard let was = box.string("name").flatMap({ there[$0] }) else { continue }
            let keys = changed(was, box, but: []), name = SiteForm.name(of: box)
            if keys.isEmpty { continue }
            out.append(keys == ["label"] ? "“\(SiteForm.name(of: was))” is now “\(name)”" : "“\(name)”: \(said(keys, at: SiteForm.inputs + [.index(index)], in: new))")
        }
        // A section that has what it had is the same one.
        func parts(_ block: [String: CmsJSON]) -> [SiteFormPart] { SiteForm.parts(of: block).filter { $0.kind == .section || $0.kind == .step } }
        func content(_ block: [String: CmsJSON]) -> [String] { SiteForm.parts(of: block).filter { $0.kind != .form }.map { "\($0.depth) \($0.kind) \($0.boxes.compactMap { SiteForm.boxes(in: block)[$0].string("name") }.sorted())" } }
        if content(new) == content(old) {
            for (now, was) in zip(parts(new), parts(old)) {
                let a = CmsJSON.object(old)[was.path]?.objectValue ?? [:], b = CmsJSON.object(new)[now.path]?.objectValue ?? [:], keys = changed(a, b, but: ["items", "sections"])
                if !keys.isEmpty { out.append("“\(now.title)”: \(said(keys, at: now.path, in: new))") }
            }
        } else {
            out.append("Its boxes in another order")
        }
        out += SiteThemeCut.all(from: old["props"], to: new["props"]).map(\.line)
        return out
    }

    private struct Standing {
        let id: String
        let json: [String: CmsJSON]
        let place: SitePlace
        let index: Int
        var holder: String? { place.blockId }
    }

    private func standing(on pageId: String) -> [Standing] {
        var lists: [SitePlace: [CmsJSON]] = [:], first: [SitePlace] = []
        walk(pageId) { place, blocks in
            lists[place] = blocks
            if place.blockId == nil { first.append(place) }
            return true
        }
        // Reading order: a block, then what it holds.
        var out: [Standing] = []
        func add(_ place: SitePlace) {
            for (index, block) in (lists[place] ?? []).enumerated() {
                guard let json = block.objectValue, let id = json.string("id") else { continue }
                out.append(Standing(id: id, json: json, place: place, index: index))
                lists.keys.filter { $0.blockId == id }.sorted { $0.path.joined() < $1.path.joined() }.forEach(add)
            }
        }
        first.forEach(add)
        return out
    }

    /// The fewest blocks that had to move to get from one order to the other.
    private static func moved(from before: [String: Standing], to now: [Standing]) -> Set<String> {
        var out = Set(now.filter { block in before[block.id].map { $0.place != block.place } ?? false }.map(\.id))
        for (_, list) in Dictionary(grouping: now.filter { before[$0.id]?.place == $0.place }, by: \.place) {
            let stood = list.map { before[$0.id]!.index }
            // The longest run still in its old order stayed; the rest moved round it.
            var length = [Int](repeating: 1, count: stood.count), previous = [Int?](repeating: nil, count: stood.count)
            for i in stood.indices { for j in 0..<i where stood[j] < stood[i] && length[j] >= length[i] { (length[i], previous[i]) = (length[j] + 1, j) } }
            var stayed = Set<Int>(), at = length.indices.max { length[$0] < length[$1] }
            while let i = at { stayed.insert(i); at = previous[i] }
            out.formUnion(list.indices.filter { !stayed.contains($0) }.map { list[$0].id })
        }
        return out
    }

    /// A list of blocks without the blocks: its layout, its gaps, the names of its regions.
    private static func bare(_ container: CmsJSON?) -> CmsJSON? {
        guard var object = container?.objectValue else { return container }
        object["items"] = nil
        if let slots = object["slots"]?.objectValue { object["slots"] = .object(slots.mapValues { bare($0) ?? .null }) }
        return .object(object)
    }

    private static func own(_ block: [String: CmsJSON]) -> [String: CmsJSON] {
        var own = block
        if own["children"] != nil { own["children"] = bare(own["children"]) }
        if var props = own.object("props"), props["gridLayout"] != nil { props["gridLayout"] = bare(props["gridLayout"]); own["props"] = .object(props) }
        return own
    }

    private static func change(from before: [String: CmsJSON], to now: [String: CmsJSON], called name: String, type: SiteBlockCatalogue.BlockType?) -> String? {
        let old = own(before), new = own(now)
        guard old != new else { return nil }
        let a = old.object("props") ?? [:], b = new.object("props") ?? [:]
        let keys = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
        let order = Dictionary((type?.fields ?? []).enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        var settings = keys.sorted { (order[$0] ?? .max, $0) < (order[$1] ?? .max, $1) }.map { type?.name(of: $0) ?? SiteFieldShape.words($0) }
        settings += Set(old.keys).union(new.keys).subtracting(["props", "hidden", "slug"]).filter { old[$0] != new[$0] }.sorted().map(SiteFieldShape.words)
        let wasHidden = old.bool("hidden") ?? false, isHidden = new.bool("hidden") ?? false
        if wasHidden != isHidden, settings.isEmpty { return isHidden ? "Hid “\(name)”" : "Showed “\(name)”" }
        if wasHidden != isHidden { settings.append(isHidden ? "hidden" : "shown") }
        let was = title(before, type: type)
        if was != name, settings.count == 1 { return "“\(was)” is now “\(name)”" }
        let said = settings.prefix(3).joined(separator: ", ") + (settings.count > 3 ? " and \(settings.count - 3) more" : "")
        return settings.isEmpty ? nil : "“\(name)”: \(said)"
    }
}
