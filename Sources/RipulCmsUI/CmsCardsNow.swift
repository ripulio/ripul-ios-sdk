import Foundation
import RipulCmsCore

/// What of a block's cards is on its page now, and why the rest isn't, settled as the block itself settles it. The editor
/// lists every card a block can ever have beside a phone that shows a few of them.
package struct CmsCardsNow {
    /// `unfinished`: it lacks something no block can draw it without.
    package enum Absence: Equatable { case condition, day, closed, emptyList, notFirst, unfinished }

    /// Down the page, those further down than the screen too. What is there only while it is changed isn't among them.
    let shown: [CmsCardInstance]
    /// Of the block's `items`, by their place, the ones with no card there.
    package let away: [Int: Absence]
    /// The ones whose list is still on its way, so nobody can say yet.
    package let waiting: Set<Int>

    /// `rows` gives a list's rows, and nil while it is on its way. `closed` has the cards that were put away here.
    init(_ props: [String: CmsJSON], closed: Set<String>, rows: (String) -> [[String: CmsJSON]]?) {
        let raw = props["items"]?.arrayValue ?? [], props = CmsCardsProps(props)
        func absence(_ card: CmsCardInstance) -> Absence? {
            if closed.contains(card.closeKey) { return .closed }
            guard card.card.inWindow() else { return .day }
            return card.card.when.map { $0.holds(row: card.row, rows: rows) } ?? true ? nil : .condition
        }
        var shown = CmsCards.places(items: props.items, rows: rows, visible: { absence($0) == nil }, header: { _, _, _ in nil }).flatMap { place in
            if case .group(_, _, "first", let cards, _) = place { Array(cards.prefix(1)) } else { place.cards }
        }
        if props.display == "first" { shown = Array(shown.prefix(1)) }

        let there = Set(shown.compactMap { CmsCards.item(of: $0, look: nil, in: raw)?.index })
        var away: [Int: Absence] = [:], waiting = Set<Int>()
        for (index, json) in raw.enumerated() {
            guard let item = CmsCardsItem(json) else { away[index] = .unfinished; continue }
            var list: [[String: CmsJSON]]?
            if let query = switch item { case .card(let card): card.query; case .rows(let spec): spec.query } {
                guard let given = rows(query) else { waiting.insert(index); continue }
                list = given
            }
            if there.contains(index) { continue }
            if list?.isEmpty == true { away[index] = .emptyList; continue }
            switch item {
            case .card(let card):
                away[index] = absence(CmsCardInstance(id: "", closeKey: card.id ?? "", card: card, row: list?.first)) ?? .notFirst
            case .rows(let spec):
                // Each of its rows for a reason of its own: the first of them says it.
                var reason: Absence?
                for row in list ?? [] where reason == nil {
                    reason = spec.template(for: row).map { absence(CmsCardInstance(id: "", closeKey: CmsCards.text(CmsColumnPresentation.field(row, spec.key)), card: $0, row: row)) } ?? .condition
                }
                away[index] = reason ?? .notFirst
            }
        }
        (self.shown, self.away, self.waiting) = (shown, away, waiting)
    }
}

#if canImport(UIKit)
extension CmsBlockPlaces {
    /// Why a block isn't on its page for people. `tab`: it is in one that isn't open.
    package enum Absence: Equatable { case hidden, otherDevice, condition, tab }

    /// Asked of the block alone, and not of what it is in. Nil for one that is there, and with no site running.
    package func absence(of block: [String: CmsJSON]) -> Absence? {
        guard let runtime else { return nil }
        if block.bool("hidden") == true { return .hidden }
        if let on = block["visibleOn"]?.arrayValue?.compactMap(\.stringValue), !on.isEmpty, !on.contains("mobile") { return .otherDevice }
        let names = ["id", "slug"].compactMap { block.string($0) }
        if runtime.tabsHidden.values.contains(where: { hidden in names.contains(where: hidden.contains) }) { return .tab }
        guard let condition = block.object("props")?.object("visibleWhen"), runtime.unread(condition) == nil else { return nil }
        return runtime.conditionHolds(condition) ? nil : .condition
    }

    /// The row a header is filled in from now. Nil with no site running, and while its list is on its way.
    package func headerRow(for record: [String: CmsJSON]) -> [String: CmsJSON]? {
        runtime.map { CmsMasthead.headerRow(for: record, runtime: $0) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Nil for a block of any other kind, and with no site running.
    package func cards(in block: [String: CmsJSON]) -> (now: CmsCardsNow, cards: [Drawn])? {
        guard block.string("type") == "cards", let runtime, let props = block.object("props") else { return nil }
        func rows(_ slug: String) -> [[String: CmsJSON]]? { if case .ok(let result) = runtime.state(for: slug) { result.rows } else { nil } }
        let now = CmsCardsNow(props, closed: CmsCardsClosedStore.closed(cmsId: runtime.cmsId, blockId: block.string("slug") ?? block.string("id") ?? ""), rows: rows)
        return (now, now.shown.map { card in
            var one = drawn(from: card.row ?? [:], columns: card.columns)
            one.item = CmsCards.item(of: card, look: card.card.resolvedParts(row: card.row, requested: nil, rows: rows).variant, in: props["items"]?.arrayValue ?? [])
            return one
        })
    }
}
#endif
