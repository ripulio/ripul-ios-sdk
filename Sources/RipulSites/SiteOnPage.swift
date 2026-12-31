#if os(iOS)
import Foundation
import RipulCmsUI

/// What of a block is on the page now, for people. A block's settings hold every card it can ever show, and a person compares
/// them with the phone beside them. Asked for once each time something is drawn: it settles all the block's cards.
@MainActor
struct SiteOnPage {
    private let block: [String: CmsJSON], now: CmsCardsNow?, all: [CmsBlockPlaces.Drawn]
    /// Of a form that is open, the boxes that are on it.
    private let shows: Set<Int>?
    /// Why the block itself isn't there; or something it is in, and which.
    let away: (why: CmsBlockPlaces.Absence, holder: SiteBlockRef?)?

    init(_ ref: SiteBlockRef, _ block: [String: CmsJSON], of document: SiteDocument, on phone: SitePhone?) {
        let own = phone?.places.cards(in: block)
        shows = phone?.form.flatMap { $0.slug == ref.form ? $0.shows : nil }
        (self.block, now, all) = (block, own?.now, own?.cards ?? [])
        away = phone.flatMap { phone in
            phone.places.absence(of: block).map { ($0, nil) }
                ?? document.ancestors(of: ref).lazy.compactMap { holder in document.block(holder).flatMap(phone.places.absence).map { ($0, holder) } }.first
        }
    }

    /// How many cards a person sees. Nil for a block of anything else, one that isn't there, and while one of its lists is on its way.
    var count: Int? { away == nil ? now.flatMap { $0.waiting.isEmpty ? all.count : nil } : nil }

    /// How many of them a list draws, or its design for one `kind` of row. Nil while the list is on its way.
    func count(of item: SiteItem, _ kind: String?) -> Int? {
        guard let now, item.query != nil, !now.waiting.contains(item.index) else { return nil }
        return cards(of: item, kind).count
    }

    private func cards(of item: SiteItem, _ kind: String?) -> [CmsBlockPlaces.Drawn] {
        all.filter { $0.item?.index == item.index && (kind == nil || $0.item?.kind == kind) }
    }

    /// Whether a person sees it, or a card it draws. Not so while that isn't known yet.
    func isShown(_ item: SiteItem) -> Bool { away == nil && !cards(of: item, nil).isEmpty }

    /// What keeps one of the block's cards off the page. Nil when nothing does, or it isn't known yet.
    func absence(of item: SiteItem) -> CmsCardsNow.Absence? { item.path.count == 3 ? now?.away[item.index] : nil }

    /// What of the thing that is picked is on the phone only while it is changed. `item`: one of the block's, or the block.
    enum Guest: Equatable { case block, card, look }

    func guest(_ item: SiteItem?) -> Guest? {
        if let shows {
            guard let item, let mark = item.part.marked?.mark, mark.list == "inputs" else { return nil }
            return shows.contains(mark.index) ? nil : .card
        }
        if let away { return away.why == .tab ? nil : .block }
        guard let item, let now, item.path.count == 3, item.cardPath != nil, !now.waiting.contains(item.index), now.away[item.index] != .unfinished else { return nil }
        let own = cards(of: item, item.part.kind)
        return own.isEmpty ? .card : own.contains { $0.item?.look == item.part.look } ? nil : .look
    }

    /// What the cards a list draws say first, down the page: "Accountant, Bar manager and 3 more". Nil with none to name.
    func names(of item: SiteItem) -> String? {
        let own = cards(of: item, nil), names = own.compactMap { card in
            SiteItem(SitePart(path: item.path, kind: card.item?.kind, look: card.item?.look), in: block)?.firstWords.flatMap { card.reads($0.text) }
        }
        guard !names.isEmpty else { return nil }
        let few = names.prefix(own.count > 3 ? 2 : 3)
        return few.joined(separator: ", ") + (own.count > few.count ? " and \(own.count - few.count) more" : "")
    }
}

extension SiteWorkspace {
    /// One of a block's things as the page's outline has it.
    struct Outlined: Equatable { var title: String, isAway: Bool, isForEachRow: Bool }

    /// All of a block's things for the outline, by their place in its list: by the names its settings have for them, and those that
    /// aren't on the page now known from the rest. Cards that say the same are told apart by a number, if a person sees several.
    func outlined(_ ref: SiteBlockRef) -> [Int: Outlined] {
        guard let block = editor.document.block(ref) else { return [:] }
        let onPage = SiteOnPage(ref, block, of: editor.document, on: active)
        var out: [Int: Outlined] = [:], shown: Set<Int> = []
        for index in (block.object("props")?["items"]?.arrayValue ?? []).indices {
            guard let item = SiteItem(SitePart(path: ["props", "items", .index(index)]), in: block) else { continue }
            out[index] = Outlined(title: name(of: item, in: ref, onPage), isAway: onPage.absence(of: item) != nil, isForEachRow: item.query != nil)
            if onPage.isShown(item) { shown.insert(index) }
        }
        for (title, same) in Dictionary(grouping: out.filter { shown.contains($0.key) }, by: \.value.title) where same.count > 1 {
            for (number, one) in same.map(\.key).sorted().enumerated() { out[one]?.title = "\(title) \(number + 1)" }
        }
        return out
    }

    /// Keep what is picked on the phone while it is changed, as it is being changed.
    func hold(on phone: SitePhone) {
        guard tool is SiteBlocksTool, let ref = editor.selection else { return phone.places.hold(nil) }
        if ref.form != nil { return phone.places.hold(.init(blockId: ref.blockId, item: editor.item?.part.marked?.mark)) }
        let within = Set(editor.document.ancestors(of: ref).map(\.blockId))
        guard let item = editor.item, item.cardPath != nil, let index = item.part.item else { return phone.places.hold(.init(blockId: ref.blockId, within: within)) }
        let row = item.query == nil ? nil : phone.places.drawn(at: .init(pageId: ref.pageId, blockId: ref.blockId, item: index), kind: item.part.kind).first?.row
        phone.places.hold(.init(blockId: ref.blockId, within: within, item: CmsBlockItem(index: index, kind: item.part.kind, look: item.part.look), row: row))
    }
}
#endif
