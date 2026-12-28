#if os(iOS)
import SwiftUI
import RipulCmsUI

/// Everything that can be set on what is selected: a block, or one of its cards.
struct SiteInspector: View {
    @ObservedObject var workspace: SiteWorkspace
    @State var memories = SiteSettingsMemories()

    var body: some View {
        let editor = workspace.editor
        Group {
            if let ref = editor.selection, let block = editor.document.block(ref) {
                // The same pages for whatever is picked next, with other rows on them.
                SiteSettings(ref: ref, block: block, item: editor.item, workspace: workspace, memory: memories.of(ref, editor.item?.part))
            } else {
                #if targetEnvironment(macCatalyst)
                let how = "Click a block on a phone, or in the outline."
                #else
                let how = "Tap a block on the phone, or in the outline."
                #endif
                ContentUnavailableView(themed: "Nothing selected", systemImage: "hand.tap", description: Text(how))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SiteShade.ground)
    }
}

/// The settings of one thing, as Ripul's `site_settings` page draws them: what can be done with it, its words, and then
/// everything else, in groups. Its name and what it is in are a page of their own over them (`site_settings_head`), and
/// stay while they scroll.
private struct SiteSettings: View {
    let ref: SiteBlockRef
    let block: [String: CmsJSON]
    let item: SiteItem?
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject var memory: SiteSettingsMemory

    /// The groups a person turned over, whichever way they start.
    @StoredDefault("ripul.sites.closedGroups") private var closed = ""
    @Environment(\.siteHomeBar) private var homeBar

    private var editor: SiteEditor { workspace.editor }
    private var type: SiteBlockCatalogue.BlockType? { workspace.catalogue[block.string("type") ?? ""] }
    private var isPageTitle: Bool { ref.blockId == CmsMasthead.pageBlockId }
    /// The words that were tapped, of what is shown here.
    private var touched: [SiteKey]? { workspace.seen.flatMap { $0.block == ref ? $0.touched : nil } }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let rows = rows()
        VStack(spacing: 0) {
            SitesPage(slug: "site_settings_head", rows: ["host:site_settings_head": [head]], within: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12 + SitePanelRoom.close), act: act)
            ScrollViewReader { reader in
                ScrollView {
                    Color.clear.frame(height: 0).id(Self.top)
                    // One of many words is brought into sight.
                    SitesPage(slug: "site_settings", rows: ["host:site_settings_state": [state], "host:site_settings": rows.map(\.cells)],
                              slots: ["settings.day": { [memory] row in
                                  AnyView(SiteDayBox(day: row.string("value") ?? "", hint: row.string("hint") ?? "") { memory.rows[row.string("key") ?? ""]?.act("set", $0) })
                              }],
                              within: EdgeInsets(top: 10, leading: SitePanelRoom.side, bottom: 32 + homeBar, trailing: SitePanelRoom.side), shows: rowOfTouched ?? "", act: act)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: memory.name) { reader.scrollTo(Self.top, anchor: .top) }
                .accessibilityIdentifier("Sites.inspector")
                // They go under the name, and not up against it.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [SiteShade.ground, SiteShade.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10).allowsHitTesting(false)
                }
            }
        }
    }

    private static let top = "Sites.settings.top"
    private var rowOfTouched: String? {
        touched.flatMap { words in memory.rows.keys.first { $0.hasSuffix("|\(SiteSettingsRows.name(words))") } }
    }

    // MARK: - What it is, and what can be done with it

    private struct Holder { let title: String, pick: () -> Void }

    /// What holds it, outermost first: a tap that went too deep is a tap from being put right.
    private var holders: [Holder] {
        let editor = editor, blocks = editor.document.ancestors(of: ref) + (item == nil ? [] : [ref])
        let parts = item?.part.holders(in: block).compactMap { SiteItem($0, in: block) } ?? []
        return blocks.map { holder in Holder(title: workspace.title(of: holder)) { (editor.selection, editor.selectedPart) = (holder, nil) } }
            + parts.map { part in Holder(title: workspace.title(of: part, in: ref)) { editor.selectedPart = part.part } }
    }

    private var head: [String: CmsJSON] {
        let title = item.map { workspace.title(of: $0, in: ref) } ?? workspace.title(of: ref), holders = holders
        // "Card in", "Cards in", "Cards". A block with no name of its own goes by its kind already, and so does a card's design.
        var kind = item.map { $0.cardPath == nil ? type?.itemName(at: $0.path) ?? "Item" : "Card" } ?? type?.label ?? block.string("type") ?? ""
        if item == nil, kind == title { kind = "Block" }
        let isDesign = item?.query != nil
        return [
            "sf": .string(SiteBlockLooks.symbol(type?.type ?? "")), "material": .string("widgets"), "title": .string(title), "name": .string(block.string("name") ?? ""),
            "canName": SiteSettingsRows.yes(item == nil && !isPageTitle), "kindWords": .string(isPageTitle ? "The page’s own title" : isDesign ? "In" : holders.isEmpty ? kind : kind + " in"),
            "holder": .string(holders.last?.title ?? ""), "holderId": .string("\(holders.count - 1)"),
            "holders": .array(holders.count > 1 ? holders.enumerated().map { .object(["id": .string("\($0)"), "label": .string($1.title)]) } : []),
        ]
    }

    private struct Action { let id: String, name: String, word: String, sf: String, material: String, isOff: Bool, act: () -> Void }

    private var actions: [Action] {
        guard item != nil || editor.document.place(of: ref) != nil else { return [] }
        let title = item.map { workspace.title(of: $0, in: ref) } ?? workspace.title(of: ref), isHidden = block.bool("hidden") ?? false, isItem = item != nil
        let up = isItem ? editor.canMoveItem(by: -1) : editor.canNudge(ref, by: -1), down = isItem ? editor.canMoveItem(by: 1) : editor.canNudge(ref, by: 1)
        var all = [
            Action(id: "up", name: "Move Up", word: "Up", sf: "arrow.up", material: "arrow_upward", isOff: !up) { if isItem { editor.moveItem(by: -1, called: title) } else { editor.nudge(ref, by: -1, called: title) } },
            Action(id: "down", name: "Move Down", word: "Down", sf: "arrow.down", material: "arrow_downward", isOff: !down) { if isItem { editor.moveItem(by: 1, called: title) } else { editor.nudge(ref, by: 1, called: title) } },
            Action(id: "duplicate", name: "Duplicate", word: "Duplicate", sf: "plus.square.on.square", material: "content_copy", isOff: false) { if isItem { editor.duplicateItem(called: title) } else { editor.duplicate(ref, called: title) } },
        ]
        if !isItem {
            all.append(Action(id: "hide", name: isHidden ? "Show" : "Hide", word: isHidden ? "Show" : "Hide", sf: isHidden ? "eye" : "eye.slash", material: isHidden ? "visibility" : "visibility_off", isOff: false) {
                editor.set(ref, ["hidden"], to: isHidden ? nil : .bool(true), name: isHidden ? "Show \(title)" : "Hide \(title)")
            })
        }
        all.append(Action(id: "delete", name: "Delete", word: "Delete", sf: "trash", material: "delete", isOff: false) { if isItem { editor.removeItem(called: title) } else { editor.remove(ref, called: title) } })
        return all
    }

    private var state: [String: CmsJSON] {
        func note(_ words: String, _ sf: String, _ material: String, id: String = "Sites.note") -> CmsJSON { .object(["id": .string(sf), "words": .string(words), "sf": .string(sf), "material": .string(material), "testId": .string(id)]) }
        var notes: [CmsJSON] = []
        // It is not one job's card that is changed, but every one's.
        if let item, item.query != nil {
            let one = item.firstWords.flatMap { workspace.reads($0, in: ref) }
            notes.append(note("Every item in this list uses this design." + (one.map { " This one is \($0)." } ?? ""), "info.circle", "info"))
        }
        if let use = type?.replacedBy, item == nil { notes.append(note(use.isEmpty ? "An older block, kept for sites that have it." : use, "clock.arrow.circlepath", "history")) }
        if let foreign = workspace.seen?.foreign, workspace.seen?.block == ref {
            notes.append(note("“\(foreign)” isn’t written in the site. It comes from its data, or from the app.", "info.circle", "info", id: "Sites.foreign"))
        }
        let actions = actions
        return [
            "isMac": SiteSettingsRows.yes(Self.isMac), "hasActions": SiteSettingsRows.yes(!actions.isEmpty), "hasNotes": SiteSettingsRows.yes(!notes.isEmpty), "notes": .array(notes),
            "actions": .array(actions.map { action in
                .object(["id": .string(action.id), "name": .string(action.name), "word": .string(Self.isMac ? "" : action.word), "sf": .string(action.sf), "material": .string(action.material),
                         "ink": .string(action.isOff ? "mutedText" : action.id == "delete" ? "error" : "primary"), "isOff": SiteSettingsRows.yes(action.isOff)])
            }),
        ]
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        func word(_ key: String) -> String { said.string(key) ?? "" }
        switch name {
        case "settings.do": memory.rows[word("key")]?.act(word("what"), word("to"))
        case "settings.act": actions.first { $0.id == word("id") }?.act()
        case "settings.holder": if let index = Int(word("id")), holders.indices.contains(index) { holders[index].pick() }
        case "settings.name": if word("to") != block.string("name") ?? "" { editor.set(ref, ["name"], to: word("to").isEmpty ? nil : .string(word("to")), name: "Rename") }
        default: break
        }
    }

    // MARK: - Its settings, a line each

    private func rows() -> [SiteSettingRow] {
        let type = type, props = (type?.defaults ?? [:]).merging(block.object("props") ?? [:]) { _, own in own }
        let context = SiteFieldContext(ref: ref, block: block, workspace: workspace, props: props, open: Binding(get: { [memory] in memory.open }, set: { [memory] in memory.open = $0 }))
        // Words that were asked for under Add are typed where they came up. With the first letter they are words like the rest,
        // and in the lists of those the box would be another one, without the keyboard.
        let words = workspace.words(of: block, ref), asked = memory.open
        let showing = words.showing.filter { !asked.contains($0.path) }, hidden = words.hidden.flatMap(\.phrases).filter { !asked.contains($0.path) }
        for phrase in showing + hidden where memory.found[phrase.path] == nil { memory.found[phrase.path] = phrase }
        /// Settings that are all in the lists of words, and need no place further down.
        let listed = Set((showing + hidden).flatMap { [$0.path] + $0.copies })
        func lines(_ add: (inout SiteLines) -> Void) -> [SiteLine] {
            var lines = SiteLines(context)
            add(&lines)
            return lines.all
        }
        var rows = SiteSettingsRows(context, memory)
        func group(_ title: String, _ symbol: String, key: String, startsClosed: Bool, isHeldOpen: Bool = false, _ add: (inout SiteSettingsRows) -> Void) {
            let isShut = !isHeldOpen && closed.split(separator: "|").contains(Substring(key)) != startsClosed
            rows.group(title, symbol, key: key, isShut: isShut, fold: { fold(key) }, add)
        }

        // What it says comes first: that is what most people want to change.
        if showing.count > 8 {
            // A calendar picked whole has many small ones. Shut by a person or not, a tap on words is answered with them.
            group("Words", "character.cursor.ibeam", key: "words", startsClosed: true, isHeldOpen: touched != nil) { $0.add(showing, touched: touched) }
        } else {
            rows.plain("words") { $0.add(showing, touched: touched) }
        }
        if !hidden.isEmpty {
            // An empty state, a question asked first, a card's other looks.
            group("Words not showing now", "character.bubble", key: "hiddenWords", startsClosed: true) {
                $0.add(hidden, isShowing: false, looks: Dictionary(words.hidden.flatMap { look in look.phrases.map { ($0.path, look.name) } }) { first, _ in first })
            }
        }
        if let item {
            var waiting: [SiteAsked] = []
            for part in type.map({ item.settings(in: $0, without: listed) }) ?? [] {
                let asked = context.asked(part.settings.map { SiteAsked(field: $0.field, path: $0.path) })
                waiting += asked.waiting
                guard !asked.listed.isEmpty else { continue }
                group(part.title, SiteBlockLooks.symbol(ofGroup: part.title), key: "item.\(part.title)", startsClosed: false) {
                    $0.add(lines { lines in for one in asked.listed { lines.add(one.field, at: one.path) } })
                }
            }
            if !waiting.isEmpty {
                group(item.cardPath == nil ? "Add to this" : "Add to this card", "plus", key: "item.add", startsClosed: false) { $0.add(lines { $0.add(waiting, at: item.path) }) }
            }
        } else {
            for part in type?.sections(for: block.object("props") ?? [:]) ?? [] {
                let fields = part.fields.filter { !listed.contains(["props", .key($0.key)]) }
                guard !fields.isEmpty else { continue }
                let id = part.group?.id ?? "", name = part.group?.label
                group(name ?? "Settings", SiteBlockLooks.symbol(ofGroup: "\(name ?? "") \(id)"), key: "\(type?.type ?? "").\(id)", startsClosed: part.group?.startsClosed ?? false) {
                    $0.add(lines { lines in
                        if let only = fields.first, fields.count == 1 {
                            lines.addOnly(only, at: ["props", .key(only.key)], fallback: type?.defaults[only.key])
                        } else {
                            lines.add(fields, at: ["props"], fallbacks: type?.defaults ?? [:])
                        }
                    })
                }
            }
            if type == nil {
                // A kind this app has never heard of: its settings, read from the ones it has.
                group("Settings", SiteBlockLooks.symbol(ofGroup: ""), key: "undescribed", startsClosed: false) {
                    $0.add(lines { $0.add((block.object("props") ?? [:]).keys.sorted().map { SiteBlockCatalogue.Field(key: $0, label: SiteFieldShape.words($0), kind: .value(shape: nil)) }, at: ["props"]) })
                }
            }
            // A page's header is no block of its own: it can't be put elsewhere, or anywhere else but there.
            if editor.document.place(of: ref) != nil {
                group("Size and spacing", "arrow.up.left.and.arrow.down.right", key: "frame", startsClosed: true) { $0.add(lines { $0.add(Self.frame, at: ["frame"]) }) }
                group("Where it shows", "eye", key: "where", startsClosed: true) { $0.addWhereItShows() }
            }
        }
        let all = rows.finished
        memory.rows = Dictionary(all.map { ($0.key, $0) }) { first, _ in first }
        return all
    }

    private func fold(_ key: String) {
        var keys = closed.split(separator: "|").map(String.init)
        if let index = keys.firstIndex(of: key) { keys.remove(at: index) } else { keys.append(key) }
        withAnimation(.snappy) { closed = keys.joined(separator: "|") }
    }

    /// The box around a block, the same for every kind (`BlockFrame`).
    private static let frame: [SiteBlockCatalogue.Field] = [
        .init(key: "width", label: "Width", kind: .size),
        .init(key: "height", label: "Height", kind: .size),
        .init(key: "minHeight", label: "Least height", kind: .size),
        .init(key: "padding", label: "Space inside", kind: .size),
        .init(key: "margin", label: "Space around", kind: .size),
        .init(key: "background", label: "Background", kind: .colour),
        .init(key: "borderRadius", label: "Corners", kind: .size),
        .init(key: "borderColor", label: "Border colour", kind: .colour),
        .init(key: "borderWidth", label: "Border width", kind: .size),
        .init(key: "bleed", label: "Edge to edge", kind: .toggle),
    ]
}
#endif
