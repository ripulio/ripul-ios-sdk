#if os(iOS)
import CoreGraphics
import RipulCmsUI

/// What was seen of the picked thing on the page, as it was picked.
struct SiteSeen: Equatable {
    let block: SiteBlockRef
    let part: SitePart?
    /// Its words, in the order they are read. They stay while it is picked, whatever is typed in them.
    var phrases: [SitePhrase] = []
    /// The ones under the finger.
    var touched: [SiteKey]?
    /// What the finger was on, when no setting of the block says it.
    var foreign: String?
    /// Where it is in the block, in the page's points.
    var frame: CGRect?
}

extension SiteWorkspace {
    /// A tap on a page: the block there, the thing in it, and the words. On the same words again, or
    /// while others are being typed, the keyboard goes in them.
    func pick(at point: CGPoint, on phone: SitePhone) {
        let found = phone.pick(at: point), last = seen, written = phone.words()
        // The nearest to the finger, which is wider than a line of text.
        let words = written.filter(\.isInSight).map { (word: $0, away: $0.frame.distance(to: point)) }.filter { $0.away < 12 }
            .min { ($0.away, $0.word.frame.width) < ($1.away, $1.word.frame.width) }
        // A page's title may be in iOS's own bar, over whatever block is under it.
        var block = phone.isOnBar(point) ? SiteBlockRef(pageId: phone.pageId, blockId: CmsMasthead.pageBlockId) : found?.block
        // A block may draw outside its own place, its heading under that bar: the words say whose they are.
        if let words, !(block.map { says(words.word, $0) } ?? false), let other = speaker(of: words.word, at: point, on: phone) { block = other }
        guard let block, editor.document.block(block) != nil else {
            editor.selection = nil
            seen = nil
            return
        }
        editor.selection = block
        editor.selectedPart = block == found?.block ? found?.item.map(SitePart.init) : nil
        look(at: written, on: phone, touching: words?.word)
        if seen?.touched == nil, let words, words.away == 0 { seen?.foreign = words.word.text }
        if let touched = seen?.touched, isTyping || (touched == last?.touched && last?.block == seen?.block) { types = touched }
    }

    /// Whether some setting of the block says this.
    private func says(_ word: SiteSight.Seen, _ ref: SiteBlockRef) -> Bool {
        guard let block = editor.document.block(ref) else { return false }
        return !SiteSight.match([word], to: SitePhrase.all(in: block["props"], at: ["props"]), readings: readings(in: ref, block))[0].isEmpty
    }

    /// The nearest block of the page with a setting that says this in words of its own.
    private func speaker(of word: SiteSight.Seen, at point: CGPoint, on phone: SitePhone) -> SiteBlockRef? {
        var all = [CmsMasthead.pageBlockId]
        editor.document.walk(phone.pageId) { _, blocks in all += blocks.compactMap { $0.objectValue?.string("id") }; return true }
        let said = SiteSight.letters(word.text)
        return all.map { SiteBlockRef(pageId: phone.pageId, blockId: $0) }.filter { ref in
            editor.document.block(ref).map { block in
                SitePhrase.all(in: block["props"]).contains { $0.mayBeWords && SitePhrase.hasWords($0.text) && SiteSight.letters($0.text) == said }
            } ?? false
        }
        .min { (phone.frame(of: $0)?.distance(to: point) ?? .infinity) < (phone.frame(of: $1)?.distance(to: point) ?? .infinity) }
    }

    /// Read what is picked off the page, when it was picked in a list and not by a tap there.
    func look(on phone: SitePhone) { look(at: phone.words(), on: phone, touching: nil) }

    private func look(at written: [SiteSight.Seen], on phone: SitePhone, touching touched: SiteSight.Seen?) {
        guard let ref = editor.selection, let block = editor.document.block(ref) else { seen = nil; return }
        var area = phone.frame(of: ref, item: editor.selectedPart?.item) ?? phone.frame(of: ref)
        // A page's title may be in iOS's own bar.
        if ref.blockId == CmsMasthead.pageBlockId, let bar = phone.barFrame { area = area?.union(bar) ?? bar }
        let words = written.filter { word in word == touched || area?.insetBy(dx: -2, dy: -2).contains(CGPoint(x: word.frame.midX, y: word.frame.midY)) ?? false }
        let readings = readings(in: ref, block)
        var phrases = phrases(of: block), said = SiteSight.match(words, to: phrases, readings: readings)
        var next = SiteSeen(block: ref, part: editor.item?.part)
        next.touched = touched.flatMap(words.firstIndex).flatMap { said[$0].first }.map { phrases[$0].path }
        if next.part == nil, let touched = next.touched, let part = SitePart(holding: touched, in: block) {
            // Its words are in one of a list of things: that is what was tapped.
            let places = said.indices.filter { said[$0].contains { phrases[$0].path.starts(with: part.path) } }
            next = SiteSeen(block: ref, part: part, touched: touched)
            if let home = phone.frame(of: ref) {
                next.frame = places.map { words[$0].frame }.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -6, dy: -4).offsetBy(dx: -home.minX, dy: -home.minY)
            }
            editor.selectedPart = part
            phrases = self.phrases(of: block)
            said = SiteSight.match(words, to: phrases, readings: readings)
        }
        var listed = Set<Int>()
        for place in SiteSight.inOrder(Array(words.indices), of: words) {
            for index in said[place] where listed.insert(index).inserted { next.phrases.append(phrases[index]) }
        }
        seen = next
    }

    private func phrases(of block: [String: CmsJSON]) -> [SitePhrase] { editor.item?.phrases ?? SitePhrase.all(in: block["props"], at: ["props"]) }

    /// Its words: those on the page now, then those that aren't, look by look.
    func words(of block: [String: CmsJSON], _ ref: SiteBlockRef) -> (showing: [SitePhrase], hidden: [(name: String, phrases: [SitePhrase])]) {
        let item = editor.item, place = item?.path ?? ["props"]
        let fields = catalogue[block.string("type") ?? ""]?.fields(at: place, in: block) ?? []
        /// By the name its own setting has.
        func named(_ phrases: [SitePhrase]) -> [SitePhrase] {
            phrases.map { phrase in
                guard Array(phrase.path.dropLast()) == place, let field = fields.first(where: { phrase.path.last == .key($0.key) }) else { return phrase }
                return phrase.called(field.label)
            }
        }
        let all = phrases(of: block)
        let now = seen.flatMap { $0.block == ref && $0.part == item?.part ? $0.phrases : nil } ?? []
        // Nothing of it seen, it may be off the page: then all of it, as its settings tell.
        let showing = now.isEmpty ? all.filter(\.isWords) : now
        let paths = Set(showing.flatMap { [$0.path] + $0.copies })
        // What a swipe or a button at its corner says is with the swipe and the button.
        let rest = all.filter { $0.isWords && !paths.contains($0.path) && item?.isShownWithItsAction($0) != true }
        return (named(showing), (rest.isEmpty ? [] : [("", named(rest))]) + (item?.otherWords ?? []))
    }

    /// What words with `{ }` in them say on the page now. Nil for words without.
    func reads(_ phrase: SitePhrase, in ref: SiteBlockRef) -> String? {
        guard phrase.text.contains("{"), let block = editor.document.block(ref) else { return nil }
        return readings(in: ref, block)(phrase).first
    }

    /// What a text of the block says on the page, each of the ways it is drawn.
    private func readings(in ref: SiteBlockRef, _ block: [String: CmsJSON]) -> (SitePhrase) -> [String] {
        let props = block.object("props") ?? [:]
        lazy var queries = SitePhrase.all(in: .object(props)).filter { !$0.isWords }.map(\.text)
        return { [active] phrase in
            guard phrase.text.contains("{") || phrase.text.contains("@") else { return [phrase.text] }
            let item = phrase.path.count > 3 ? SitePart(path: Array(phrase.path[..<3])).item : nil
            return active?.places.readings(of: phrase.text, at: .init(pageId: ref.pageId, blockId: ref.blockId, item: item),
                                           queries: queries, columns: props["columns"]?.arrayValue) ?? []
        }
    }

    /// Something in a block, by the first thing it says, as it reads on the page.
    func title(of item: SiteItem, in ref: SiteBlockRef) -> String {
        let words = item.title
        guard words.contains("{") else { return words }
        return item.phrases.first { $0.text == words }.flatMap { reads($0, in: ref) } ?? words
    }

    /// A query or a view, by the name the site gives it.
    func title(ofQuery slug: String) -> String {
        let all = ["queries", "views"].flatMap { editor.document.json[$0]?.arrayValue ?? [] }.compactMap(\.objectValue)
        return all.first { $0.string("slug") == slug }?.string("name") ?? SiteFieldShape.words(slug)
    }
}
#endif
