#if os(iOS)
import Foundation
import RipulCmsUI

/// What fills a text in on the page now: each row it is drawn from, and the values there are.
@MainActor
struct SiteFilling {
    let source: SiteTextSource
    /// Its values can be written any way, and what is always there can be among them.
    let isWritten: Bool
    /// The rows it is drawn from, the one picked first. One with nothing in it, for a text that has no list.
    let drawn: [CmsBlockPlaces.Drawn]
    /// Each of them is a card on the page, and the first of those is the one that was picked.
    let isOfCards: Bool
    let values: SiteValues
    /// How far its list has got. Nil for a text that has none.
    let list: SiteListState?
    /// The block fills it in, with these few and no others.
    var isGiven = false
    /// It is on a form, and filled in from the answers there.
    var isOfForm = false

    /// The first of them that has something to say.
    func saying(_ text: String) -> Int { drawn.firstIndex { $0.reads(text) != nil } ?? 0 }
}

enum SiteListState { case waiting, empty, ready }

/// What texts are filled in from, looked at once for all that are drawn from the same.
@MainActor
struct SiteFillings {
    private struct Home: Hashable { let source: SiteTextSource, item: Int?, kind: String?, kinds: SiteBlockCatalogue.Field.Values }

    private let context: SiteFieldContext
    private let memory: SiteSettingsMemory
    private var known: [Home: SiteFilling] = [:]
    /// The one there is on a form.
    private var answers: SiteFilling?

    init(_ context: SiteFieldContext, _ memory: SiteSettingsMemory) { (self.context, self.memory) = (context, memory) }

    /// Nil for a text that is shown as it is written.
    mutating func of(_ phrase: SitePhrase) -> SiteFilling? {
        let block = context.block, ref = context.ref
        guard let kinds = phrase.takes ?? memory.kinds(of: phrase.path, { context.workspace.catalogue[block.string("type") ?? ""]?.values(at: phrase.path, in: block) }) else { return having(phrase) }
        if case .given = kinds { return at(phrase.path, SiteTextSource(), kinds) }
        if let form = ref.form { return ofForm(form) }
        // A page's title fills in nothing until it stands on a band.
        if ref.blockId == CmsMasthead.pageBlockId, context.props["style"] == nil, context.props["record"] == nil { return nil }
        // A text of a row is of the list that its setting names; any other, of the one its place is drawn from.
        let source = phrase.isOfRow ? rowSource(of: phrase.path) : SiteTextSource(of: phrase.path, in: block)
        if source.list == nil, kinds == .plain { return nil }
        return at(phrase.path, source, kinds)
    }

    private mutating func ofForm(_ slug: String) -> SiteFilling {
        if let answers { return answers }
        let now = context.workspace.active?.places.drawn(at: CmsBlockPlaces.key(ofForm: slug)) ?? []
        let unseen = SiteForm.boxes(in: context.block).filter { $0.bool("hidden") == true }.compactMap { SiteFormBox($0) }
        let values = SiteValues(boxes: context.boxes(beside: ["props"]), unseen: unseen, computed: (context.value(["props", "computed"])?.objectValue ?? [:]).keys.sorted()) { now.first?.reads($0) }
        let filling = SiteFilling(source: SiteTextSource(), isWritten: true, drawn: now, isOfCards: false, values: values, list: nil, isOfForm: true)
        answers = filling
        return filling
    }

    private func rowSource(of path: [SiteKey]) -> SiteTextSource {
        let queryKey = memory.queryKey(of: path) {
            if case .column(let key)? = context.workspace.catalogue[context.block.string("type") ?? ""]?.rowText(at: path, in: context.block)?.kind { key } else { "querySlug" }
        }
        return context.source(queryKey, at: path)
    }

    /// The values of some rows, as the page has them.
    mutating func values(of source: SiteTextSource) -> SiteValues {
        source.list == nil ? SiteValues(rows: []) : at([], source, .all).values
    }

    /// Nobody said that it takes values, and it has one of its list's: what an action is told of the row it is on (`{id}`).
    private mutating func having(_ phrase: SitePhrase) -> SiteFilling? {
        let values = SiteTemplate(context.text(of: phrase) ?? "").values, source = SiteTextSource(of: phrase.path, in: context.block)
        guard !values.isEmpty, source.list != nil else { return nil }
        let filling = at(phrase.path, source, .all)
        return values.contains { filling.values[$0.name] != nil } ? filling : nil
    }

    /// What is filled in anywhere in the block: what a condition there can ask about.
    mutating func at(_ path: [SiteKey]) -> SiteFilling { at(path, SiteTextSource(of: path, in: context.block), .all) }

    private mutating func at(_ path: [SiteKey], _ source: SiteTextSource, _ kinds: SiteBlockCatalogue.Field.Values) -> SiteFilling {
        let home = Home(source: source, item: path.count > 3 ? SitePart(path: Array(path[..<3])).item : nil, kind: SiteItem.kind(in: path), kinds: kinds)
        if let same = known[home] { return same }
        let filling = make(home)
        known[home] = filling
        return filling
    }

    /// Whether a text with conditions is there on the card that stands for the rest. Nil for one that always is, and while
    /// nobody can say.
    mutating func isThere(_ phrase: SitePhrase) -> Bool? {
        guard !phrase.rules.isEmpty else { return nil }
        for rule in phrase.rules {
            let filling = at(rule.path)
            guard filling.list != .waiting, let first = filling.drawn.first else { return nil }
            // One that is repeated in the card is there when any of its rows has it.
            let isRepeated = filling.source.isOfRepeat || !filling.source.inside.isEmpty
            if !(isRepeated ? filling.drawn.contains { $0.holds(rule.json) } : first.holds(rule.json)) { return false }
        }
        return true
    }

    private func make(_ home: Home) -> SiteFilling {
        let source = home.source, columns = context.props["columns"]?.arrayValue
        if case .given(let given) = home.kinds {
            // With what one of each is like, so that the text is seen as it reads. Only a day is written any other way.
            let like = given.reduce(into: [String: CmsJSON]()) { $0[$1.name] = $1.like }, values = SiteValues(given: given)
            let isWritten = values.list.contains { if case .day = $0.kind { true } else { false } }
            return SiteFilling(source: source, isWritten: isWritten, drawn: (context.workspace.active?.places.drawn(from: like)).map { [$0] } ?? [], isOfCards: false, values: values, list: nil, isGiven: true)
        }
        guard let places = context.workspace.active?.places else { return SiteFilling(source: source, isWritten: home.kinds == .all, drawn: [], isOfCards: false, values: SiteValues(rows: []), list: source.list.map { _ in .waiting }) }
        let own = source.isOfRepeat || source.isOther ? [] : context.workspace.headerRow(of: context.block).map { [$0] } ?? places.drawn(at: .init(pageId: context.ref.pageId, blockId: context.ref.blockId, item: home.item), kind: home.kind)
        let all = source.list.flatMap { places.drawn(from: $0, columns: columns) }
        // With no card of its design on the page, the rows there would be one of.
        let column = home.kind == nil ? nil : home.item.flatMap { CmsJSON.object(context.block)[["props", "items", .index($0), "rows", "cardsBy", "column"]]?.stringValue }
        let others = (all ?? []).filter { one in column.map { one.row[$0]?.displayString == home.kind } ?? true }
        var drawn = own.isEmpty ? others : own, rows = own.map(\.row).filter { !$0.isEmpty } + (all ?? []).map(\.row)
        for column in source.inside {
            // A text drawn over and over in one card has a row of its own each time.
            func inner(_ row: [String: CmsJSON]) -> [[String: CmsJSON]] { row[column]?.arrayValue?.compactMap(\.objectValue) ?? [] }
            drawn = drawn.flatMap { inner($0.row) }.map { places.drawn(from: $0) }
            rows = rows.flatMap(inner)
        }
        let list: SiteListState? = source.list == nil ? nil : !rows.isEmpty ? .ready : all == nil ? .waiting : .empty
        if source.list == nil, drawn.isEmpty { drawn = [places.drawn(from: [:])] }
        return SiteFilling(source: source, isWritten: home.kinds == .all, drawn: Array(drawn.prefix(60)), isOfCards: !own.isEmpty && source.inside.isEmpty, values: memory.values(of: source, rows), list: list)
    }
}

extension SiteSettingsMemory {
    /// Which setting names the list whose rows say a text, found once: where a text is told of doesn't change.
    fileprivate func queryKey(of path: [SiteKey], _ find: () -> String) -> String {
        if let known = queryKeys[path] { return known }
        let found = find()
        queryKeys[path] = found
        return found
    }

    /// Which values a text takes, which is not worked out again with every letter.
    fileprivate func kinds(of path: [SiteKey], _ find: () -> SiteBlockCatalogue.Field.Values?) -> SiteBlockCatalogue.Field.Values? {
        if let known = kinds[path] { return known }
        let found = find()
        kinds[path] = .some(found)
        return found
    }

    fileprivate func values(of source: SiteTextSource, _ rows: [[String: CmsJSON]]) -> SiteValues {
        if let known = values[source], known.rows == rows { return known.values }
        let made = SiteValues(rows: rows)
        values[source] = (rows, made)
        return made
    }
}
#endif
