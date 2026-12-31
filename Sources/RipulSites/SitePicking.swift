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
        var block = phone.isOnBar(point) ? phone.form.map { SiteBlockRef(form: $0.slug, over: phone.pageId) } ?? SiteBlockRef(pageId: phone.pageId, blockId: CmsMasthead.pageBlockId) : found?.block
        // A block may draw outside its own place, its heading under that bar: the words say whose they are.
        if phone.form == nil, let words, !(block.map { says(words.word, $0) } ?? false), let other = speaker(of: words.word, at: point, on: phone) { block = other }
        guard let block, editor.document.block(block) != nil else {
            editor.selection = nil
            seen = nil
            return
        }
        editor.selection = block
        editor.selectedPart = block == found?.block ? found?.item.map(SitePart.init).map { block.form == nil ? $0 : part(tapped: $0, in: block) } : nil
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
        let part = editor.selectedPart
        var area = ref.form != nil ? phone.frame(of: ref, part, in: block) : part?.kind == nil ? phone.frame(of: ref, item: part?.item) ?? phone.frame(of: ref) : phone.frames(of: ref, item: part?.item, kind: part?.kind).first
        // A page's title may be in iOS's own bar.
        if ref.blockId == CmsMasthead.pageBlockId || ref.form != nil && part == nil, let bar = phone.barFrame { area = area?.union(bar) ?? bar }
        let words = written.filter { word in word == touched || area?.insetBy(dx: -2, dy: -2).contains(CGPoint(x: word.frame.midX, y: word.frame.midY)) ?? false }
        let readings = readings(in: ref, block)
        // What waits to stand in for a title may be the very words that the title says now, and isn't what is seen.
        func onPage() -> [SitePhrase] { self.phrases(of: block).filter { standIn($0.path, in: block)?.isShowing != false } }
        var phrases = onPage(), said = SiteSight.match(words, to: phrases, readings: readings)
        var next = SiteSeen(block: ref, part: editor.item?.part)
        next.touched = touched.flatMap(words.firstIndex).flatMap { said[$0].first }.map { phrases[$0].path }
        if next.part == nil, let touched = next.touched, let part = ref.form == nil ? SitePart(holding: touched, in: block) : SitePart(path: touched).marked {
            // Its words are in one of a list of things: that is what was tapped.
            let places = said.indices.filter { said[$0].contains { phrases[$0].path.starts(with: part.path) } }
            next = SiteSeen(block: ref, part: part, touched: touched)
            if let home = phone.frame(of: ref) {
                next.frame = places.map { words[$0].frame }.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -6, dy: -4).offsetBy(dx: -home.minX, dy: -home.minY)
            }
            editor.selectedPart = part
            phrases = onPage()
            said = SiteSight.match(words, to: phrases, readings: readings)
        }
        var listed = Set<Int>()
        for place in SiteSight.inOrder(Array(words.indices), of: words) {
            for index in said[place] where listed.insert(index).inserted { next.phrases.append(phrases[index]) }
        }
        seen = next
    }

    /// The one row a header is filled in from now: the one that was opened, or else the first of its list. Nil for any other
    /// block, and while its list has none.
    func headerRow(of block: [String: CmsJSON]) -> CmsBlockPlaces.Drawn? {
        guard block.string("type") == "masthead", let places = active?.places, let record = block.object("props")?.object("record") else { return nil }
        return places.headerRow(for: record).map { places.drawn(from: $0) }
    }

    /// For what is typed in case a header's list has nothing to say: which list, and whether it is showing now. Nil for any other text.
    func standIn(_ path: [SiteKey], in block: [String: CmsJSON]) -> (list: String, isShowing: Bool)? {
        guard block.string("type") == "masthead", path.count == 2, case .key(let key) = path[1], let text = SiteHeader.standIn(key)?.text,
              let props = block.object("props"), let list = props.object("record")?.string("querySlug") else { return nil }
        return (title(ofQuery: list), headerRow(of: block)?.reads(props.string(text) ?? "") == nil)
    }

    private func phrases(of block: [String: CmsJSON]) -> [SitePhrase] {
        let place = editor.item?.path ?? ["props"]
        if block.string("type") == SiteDocument.formType { return SiteForm.read(editor.item?.phrases ?? SitePhrase.all(in: block["props"], at: place)) }
        return (editor.item?.phrases ?? SitePhrase.all(in: block["props"], at: place)) + (catalogue[block.string("type") ?? ""]?.rowTexts(at: place, in: block) ?? [])
    }

    /// Its words. A card has all that it can say, in the order it is put together: whichever of its cards was tapped, there is
    /// the same to change. Of anything else, those on the page now, and then those that aren't.
    func words(of block: [String: CmsJSON], _ ref: SiteBlockRef) -> (showing: [SitePhrase], hidden: [(name: String, phrases: [SitePhrase])]) {
        let item = editor.item, place = item?.path ?? ["props"], json = CmsJSON.object(block), type = block.string("type") ?? ""
        let fields = catalogue[type]?.fields(at: place, in: block) ?? []
        /// By what its piece of a design looks like, or by the name its own setting has and those that hold it.
        func named(_ phrases: [SitePhrase]) -> [SitePhrase] {
            var inside: Set<[SiteKey]> = []
            let named = phrases.map { phrase in
                guard case .key(let key)? = phrase.path.last else { return phrase }
                if let home = SitePiece.path(holding: phrase.path), let node = json[home]?.objectValue, let piece = catalogue.piece(node.string("kind") ?? "") {
                    return phrase.called(key == "text" ? SitePiece.name(of: node, catalogue) : piece.fields.first { $0.key == key }?.label ?? phrase.label)
                }
                if type == "masthead", let own = SiteHeader.standIn(key) { return phrase.called(own.label) }
                guard Array(phrase.path.dropLast()) == place else {
                    guard let name = name(ofText: phrase.path, in: block, ref) else { return phrase }
                    inside.insert(phrase.path)
                    return phrase.called(name)
                }
                return fields.first { $0.key == key }.map { phrase.called($0.label) } ?? phrase
            }
            // "Kind of day 1" and "Kind of day 2", where there are two.
            let count = Dictionary(grouping: named, by: \.label).mapValues(\.count)
            var seen: [String: Int] = [:]
            return named.map { phrase in
                guard inside.contains(phrase.path), count[phrase.label, default: 0] > 1 else { return phrase }
                seen[phrase.label, default: 0] += 1
                return phrase.called("\(phrase.label) \(seen[phrase.label, default: 0])")
            }
        }
        let now = seen.flatMap { $0.block == ref && $0.part == item?.part ? $0.phrases : nil } ?? []
        if let item, item.cardPath != nil {
            // What a swipe or a button at its corner says is with the swipe and the button.
            let own = phrases(of: block).filter { $0.isWords && !item.isShownWithItsAction($0) }, paths = Set(own.flatMap { [$0.path] + $0.copies })
            return (SitePhrase.joined(named(own + now.filter { !paths.contains($0.path) }), and: []).showing, [])
        }
        if ref.form != nil {
            // All that it can say: a hint is seen only in an empty box. What is picked by itself has its own words with it.
            let own = item?.part.marked == item?.part ? item?.part.path : nil
            let all = phrases(of: block).filter { phrase in
                guard phrase.isWords, item != nil && own == nil || SitePart(path: phrase.path).marked?.path == own else { return false }
                // What there is no name for is how the form works, and none of its words.
                return Array(phrase.path.dropLast()) == place ? fields.contains { .key($0.key) == phrase.path.last } : name(ofText: phrase.path, in: block, ref) != nil
            }
            // The choices are listed by themselves, and a month of days is no list of words.
            let choices = all.filter { $0.path.contains("choices") }, touched = seen?.block == ref ? seen?.touched : nil
            let few = choices.count > 12 ? all.filter { !$0.path.contains("choices") || $0.path == touched } : all
            // In the order its settings are asked for, and not that of a card: a hint before the line under the box. A sum's lines
            // stand over its total.
            let isSum = place.count > 1 && place[place.count - 2] == "items", order = isSum ? [:] : Dictionary(fields.enumerated().map { ($1.key, $0) }) { first, _ in first }
            func at(_ phrase: SitePhrase) -> Int { if phrase.path.count > place.count, case .key(let key) = phrase.path[place.count] { order[key] ?? fields.count } else { fields.count } }
            return (named(few.enumerated().sorted { (at($0.element), $0.offset) < (at($1.element), $1.offset) }.map(\.element)), [])
        }
        // Cards that are picked one by one have their own words with them.
        let isOfItems = item == nil && CmsBlockPlaces.itemised.contains(type)
        func isOwn(_ phrase: SitePhrase) -> Bool { !isOfItems || !phrase.path.starts(with: ["props", "items"]) }
        let all = phrases(of: block).filter(isOwn), here = now.filter(isOwn)
        // Nothing of it seen, it may be off the page: then all of it, as its settings tell.
        let showing = here.isEmpty ? all.filter(\.isWords) : here
        let paths = Set(showing.flatMap { [$0.path] + $0.copies })
        let texts = SitePhrase.joined(named(showing), and: named(all.filter { $0.isWords && !paths.contains($0.path) }))
        return (texts.showing, (texts.rest.isEmpty ? [] : [("", texts.rest)]) + (item?.otherWords ?? []))
    }

    /// What a text inside other settings is called, found once for each while a block is picked: what it is in seldom changes, and
    /// all of them are asked for again with every letter that is typed.
    private func name(ofText path: [SiteKey], in block: [String: CmsJSON], _ ref: SiteBlockRef) -> String? {
        // A swipe's are called by the way it goes, and a card's form has its own names for what is on it.
        if path.contains("swipe") || path.contains("swipeActions") || path.starts(with: ["props", "items"]) && CmsBlockPlaces.itemised.contains(block.string("type") ?? "") { return nil }
        if textNames.ref != ref { textNames = (ref, [:]) }
        if let known = textNames.names[path] { return known }
        let name = catalogue[block.string("type") ?? ""]?.name(ofText: path, in: block)
        textNames.names[path] = .some(name)
        return name
    }

    /// What words with `{ }` in them say on the page now. Nil for words without.
    func reads(_ phrase: SitePhrase, in ref: SiteBlockRef) -> String? {
        guard phrase.text.contains("{"), let block = editor.document.block(ref) else { return nil }
        return readings(in: ref, block)(phrase).first
    }

    /// What a text of the block says on the page, each of the ways it is drawn.
    private func readings(in ref: SiteBlockRef, _ block: [String: CmsJSON]) -> (SitePhrase) -> [String] {
        let props = block.object("props") ?? [:]
        if ref.form != nil {
            // By what is answered on it now.
            let own = active?.places.drawn(at: CmsBlockPlaces.key(ofForm: ref.form ?? "")).first
            return { phrase in phrase.text.contains("{") ? own?.reads(phrase.text).map { [$0] } ?? [] : [phrase.text] }
        }
        lazy var queries = SitePhrase.all(in: .object(props)).filter { !$0.isWords }.map(\.text)
        let header = headerRow(of: block)
        return { [active] phrase in
            guard phrase.text.contains("{") || phrase.text.contains("@") else { return [phrase.text] }
            if let header { return header.reads(phrase.text).map { [$0] } ?? [] }
            let item = phrase.path.count > 3 ? SitePart(path: Array(phrase.path[..<3])).item : nil
            return active?.places.readings(of: phrase.text, at: .init(pageId: ref.pageId, blockId: ref.blockId, item: item), kind: SiteItem.kind(in: phrase.path),
                                           queries: queries, columns: props["columns"]?.arrayValue) ?? []
        }
    }

    // MARK: - A design and its cards

    /// The card that stands for all of its design's, by the first thing it says: "Bar manager".
    func example(of item: SiteItem, in ref: SiteBlockRef) -> String? {
        guard item.query != nil, let words = item.firstWords else { return nil }
        return active?.places.drawn(at: .init(pageId: ref.pageId, blockId: ref.blockId, item: item.part.item), kind: item.part.kind).first?.reads(words.text)
    }

    /// The next card down the page stands for them, or the one before.
    func turnExample(by step: Int) {
        guard let ref = editor.selection, let item = editor.item, let phone = active else { return }
        phone.places.turn(.init(pageId: ref.pageId, blockId: ref.blockId, item: item.part.item), kind: item.part.kind, by: step)
        look(on: phone)
        turned += 1
    }

    /// The rows a list has now. Nil while they are on their way.
    func rows(of query: String) -> [[String: CmsJSON]]? {
        guard case .ok(let result)? = active?.places.runtime?.state(for: query) else { return nil }
        return result.rows
    }

    /// The part a list's own line picks. With a design for each kind of row, that is one there is a card of now.
    func part(at path: [SiteKey], in block: [String: CmsJSON]) -> SitePart {
        let rows = CmsJSON.object(block)[path + ["rows"]]
        guard let kinds = rows?[["cardsBy", "cards"]]?.objectValue?.keys.sorted(), let column = rows?[["cardsBy", "column"]]?.stringValue else { return SitePart(path: path) }
        let now = rows?[["query"]]?.stringValue.flatMap(self.rows)?.lazy.compactMap { $0[column]?.displayString }.first(where: kinds.contains)
        return SitePart(path: path, kind: now ?? kinds.first)
    }

    /// Something in a block, by the first thing it says, as it reads on the page.
    func title(of item: SiteItem, in ref: SiteBlockRef) -> String {
        if ref.form != nil, let called = editor.document.block(ref).flatMap({ SiteForm.called(at: item.path, in: $0) }) { return called.title }
        let words = item.title
        guard words.contains("{") else { return words }
        // Not on the page, it goes by the name of what would fill it in.
        return item.phrases.first { $0.text == words }.flatMap { reads($0, in: ref) } ?? SiteTemplate(words).plain { SiteValue.label($0, among: []) }
    }

    /// What one of a block's things goes by in a list of them. One that is drawn for each row of a query goes by those cards, as they
    /// are called on the phone, and by the query's name while there are none.
    func name(of item: SiteItem, in ref: SiteBlockRef, _ onPage: SiteOnPage) -> String {
        guard let query = item.query else { return title(of: item, in: ref) }
        let name = title(ofQuery: query)
        return onPage.names(of: item) ?? name.prefix(1).uppercased() + name.dropFirst()
    }

    /// A query or a view, by the name the site gives it.
    func title(ofQuery slug: String) -> String {
        let all = ["queries", "views"].flatMap { editor.document.json[$0]?.arrayValue ?? [] }.compactMap(\.objectValue)
        // One of the app's own has no name but that.
        return all.first { $0.string("slug") == slug }?.string("name") ?? SiteFieldShape.words(slug.hasPrefix("host:") ? String(slug.dropFirst(5)) : slug)
    }
}
#endif
