#if os(iOS)
import SwiftUI
import RipulCmsUI

/// Everything that can be set on what is selected: a block, or one of its cards.
struct SiteInspector: View {
    @ObservedObject var workspace: SiteWorkspace
    @State var memories = SiteSettingsMemories()
    @Environment(\.siteTurnsOver) private var turnsOver

    var body: some View {
        let editor = workspace.editor, picked = editor.selection.flatMap { editor.document.block($0) }, isOutline = turnsOver && (workspace.showsOutline || picked == nil)
        Group {
            if isOutline {
                SiteOutlineSide(workspace: workspace, canTurn: picked != nil).transition(.opacity)
            } else if let ref = editor.selection, let block = picked {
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
        .animation(.snappy, value: isOutline)
    }
}

/// The other side of settings that stand beside the page: what is on it, to pick from. Under a heading like theirs, whose button to
/// turn it over is where theirs is.
///
/// Peter, 30 December 2026, of an open Duo: "I would like the outline to appear where the property inspector is now … plucking an
/// item from the tree selects it and toggle back".
private struct SiteOutlineSide: View {
    @ObservedObject var workspace: SiteWorkspace
    /// Something is picked, and has settings to go back to.
    let canTurn: Bool

    var body: some View {
        let form = workspace.openForm
        VStack(spacing: 0) {
            SitesPage(slug: "site_settings_head", rows: ["host:site_settings_head": [[
                "sf": .string("list.bullet.indent"), "material": .string("format_list_bulleted"), "title": .string(form == nil ? "On This Page" : "On This Form"), "name": .string(""), "canName": SiteSettingsRows.yes(false),
                "kindWords": .string(form.map(workspace.title(of:)) ?? workspace.page(workspace.active?.pageId)?.title ?? ""), "holder": .string(""), "holderId": .string(""), "holders": .array([]), "hasMenu": .string(""), "actions": .array([]),
                "turn": .string(canTurn ? "on" : ""), "canAdd": SiteSettingsRows.yes(form == nil), "keepsPlace": SiteSettingsRows.yes(form != nil && canTurn),
            ]]], within: SiteSettings.headRoom(turnsOver: true)) { name, _ in
                switch name {
                case "settings.turn": workspace.showsOutline = false
                case "settings.add": workspace.adds = SiteAddition(place: nil, index: nil)
                default: break
                }
            }
            // A page draws on past what holds it, for a bar to be over: here that was the strip under the desk.
            workspace.tool?.list(workspace).goesUnderItsName().clipped()
        }
    }
}

/// The settings of one thing, as Ripul's `site_settings` page draws them: what can be done with it, its words, and then
/// everything else, in groups. Its name and what it is in are a page of their own over them (`site_settings_head`), and
/// stay while they scroll.
struct SiteSettings: View {
    let ref: SiteBlockRef
    let block: [String: CmsJSON]
    let item: SiteItem?
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject var memory: SiteSettingsMemory

    /// The groups a person turned over, whichever way they start.
    @StoredDefault("ripul.sites.closedGroups") private var closed = ""
    @Environment(\.siteHomeBar) private var homeBar
    @Environment(\.siteTurnsOver) private var turnsOver

    /// Round their name. Where they are put away by a button there is room for that at its end; where they never are, what can be
    /// done with the thing goes there, over the edge of the cards under it.
    static func headRoom(turnsOver: Bool) -> EdgeInsets { EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: turnsOver ? 7 : 12 + SitePanelRoom.close) }

    private var editor: SiteEditor { workspace.editor }
    private var type: SiteBlockCatalogue.BlockType? { workspace.catalogue[block.string("type") ?? ""] }
    private var isPageTitle: Bool { ref.blockId == CmsMasthead.pageBlockId }
    private var isForm: Bool { ref.form != nil }
    /// What is picked of a form, as the outline has it. Nil for what is in one of its boxes.
    private var formPart: SiteFormPart? { isForm ? workspace.parts(of: ref, block).first { $0.path == item?.path ?? ["props"] } : nil }
    /// The words that were tapped, of what is shown here, by the line they have.
    private var touched: [SiteKey]? { workspace.seen.flatMap { $0.block == ref ? $0.touched : nil }.map { memory.lines[$0] ?? $0 } }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif

    var body: some View {
        let rows = rows(), sight = sight(in: rows)
        VStack(spacing: 0) {
            SitesPage(slug: "site_settings_head", rows: ["host:site_settings_head": [head]], within: Self.headRoom(turnsOver: turnsOver), act: act)
            ScrollView {
                // One of many words is brought into sight.
                SitesPage(slug: "site_settings", rows: ["host:site_settings_state": [state], "host:site_settings": rows.map(\.cells)],
                          slots: ["settings.day": { [memory] row in
                              AnyView(SiteDayBox(day: row.string("value") ?? "", hint: row.string("hint") ?? "") { memory.rows[row.string("key") ?? ""]?.act("set", $0) })
                          }, "settings.words": { [memory] row in Self.words(row, memory) }],
                          within: EdgeInsets(top: 10, leading: SitePanelRoom.side, bottom: 32 + homeBar, trailing: SitePanelRoom.side),
                          shows: sight.row, turn: sight.turn, isAtTop: sight.isAtTop, isFromTop: sight.isFromTop, act: act)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: memory.choosing != nil, initial: true) { _, isChoosing in workspace.isChoosing = isChoosing }
            // Other words tapped on the page are what is wanted now; the same ones of another card, that card's.
            .onChange(of: touched) { if touched != memory.choosing?.path { memory.choosing = nil } }
            .onChange(of: workspace.touched) { if memory.choosing != nil { memory.choosing?.row = 0 } }
            .accessibilityIdentifier("Sites.inspector")
            .goesUnderItsName()
        }
    }

    /// The box for a text with values among its words.
    private static func words(_ row: [String: CmsJSON], _ memory: SiteSettingsMemory) -> AnyView {
        let key = row.string("key") ?? "", path = row.string("path") ?? ""
        return AnyView(SiteWordsBox(text: row.string("value") ?? "", tags: SiteTagLook.read(row.string("tags") ?? ""), isTall: row.string("isTall") == "true", isAsked: row.string("isAsked") == "true",
                                    label: row.string("phrase") ?? "", place: Binding(get: { memory.places[path] }, set: { memory.places[path] = $0 })) { memory.rows[key]?.act($0, $1) })
    }

    /// The words that were tapped, or the top; or, with something to choose for a text, the text and what there is under it.
    /// Nothing is moved when that is put away.
    ///
    /// The top is asked for by its row too. SwiftUI's own way to it (`ScrollViewReader`) went to the foot of the settings on an
    /// iPhone whenever others came up in them (iOS 27, 28 December 2026).
    private func sight(in rows: [SiteSettingRow]) -> SiteSettingsSight {
        if let path = memory.choosing.map({ SiteSettingsRows.name($0.path) }) {
            #if targetEnvironment(macCatalyst)
            // Most of it is in sight beside the page. What isn't comes up as far as a few of them.
            let row = rows.filter { $0.key.contains("|\(path)|") }.prefix(5).last, isAtTop = false
            #else
            // Over the page's foot there is less room, and it is growing as this is asked.
            let row = rows.first { $0.key.hasSuffix("|\(path)") }, isAtTop = true
            #endif
            memory.sight = SiteSettingsSight(row: row?.key ?? "", turn: "\(memory.times)", isAtTop: isAtTop)
        } else if memory.sight.row.isEmpty {
            memory.sight = SiteSettingsSight(row: rowOfTouched ?? rows.first?.key ?? "", isFromTop: true)
        } else if memory.touched != touched {
            memory.sight = SiteSettingsSight(row: rowOfTouched ?? "none")
        }
        memory.touched = touched
        return memory.sight
    }
    private var rowOfTouched: String? {
        touched.flatMap { words in memory.rows.keys.first { $0.hasSuffix("|\(SiteSettingsRows.name(words))") } }
    }

    // MARK: - What it is, and what can be done with it

    private struct Holder { let title: String, pick: () -> Void }

    /// What holds it, outermost first: a tap that went too deep is a tap from being put right.
    private var holders: [Holder] {
        let editor = editor
        if isForm {
            return item.map { workspace.holders(of: $0.part, in: ref, block) }?.map { holder in Holder(title: holder.title) { editor.selectedPart = holder.part } } ?? []
        }
        let blocks = editor.document.ancestors(of: ref) + (item == nil ? [] : [ref])
        let parts = item?.part.holders(in: block).compactMap { SiteItem($0, in: block) } ?? []
        return blocks.map { holder in Holder(title: workspace.title(of: holder)) { (editor.selection, editor.selectedPart) = (holder, nil) } }
            + parts.map { part in Holder(title: workspace.title(of: part, in: ref)) { editor.selectedPart = part.part } }
    }

    var head: [String: CmsJSON] {
        let title = item.map { workspace.title(of: $0, in: ref) } ?? workspace.title(of: ref), holders = holders
        // "Card in", "Cards in", "Cards". A block with no name of its own goes by its kind already, and so does a card's design.
        var kind = item.map { $0.cardPath == nil ? type?.itemName(at: $0.path) ?? "Item" : "Card" } ?? type?.label ?? block.string("type") ?? ""
        if item == nil, kind == title { kind = "Block" }
        if let item, isForm { kind = SiteForm.called(at: item.path, in: block)?.kind ?? kind }
        // A block of cards is known by the ones a person sees.
        let onPage = SiteOnPage(ref, block, of: editor.document, on: workspace.active)
        if item == nil, let cards = onPage.count { kind = "\(cards == 0 ? "No" : "\(cards)") \(cards == 1 ? "card" : "cards") on the page now" }
        let actions = actions
        // How many a design is for stays in sight while its settings scroll.
        let isDesign = item?.query != nil, many = item.flatMap { onPage.count(of: $0, $0.part.kind) } ?? 0
        let reach = many == 0 ? "In" : "For \(many) \(many == 1 ? "card" : "cards") in"
        return [
            "sf": .string(isForm ? formPart?.symbol ?? "checklist" : SiteBlockLooks.symbol(type?.type ?? "")), "material": .string("widgets"), "title": .string(title), "name": .string(block.string("name") ?? ""),
            "canName": SiteSettingsRows.yes(item == nil && !isPageTitle), "kindWords": .string(isPageTitle ? "At the top of “\(workspace.page(ref.pageId)?.title ?? "")”" : isDesign ? reach : holders.isEmpty ? kind : kind + " in"),
            "holder": .string(holders.last?.title ?? ""), "holderId": .string("\(holders.count - 1)"),
            "hasMenu": .string(actions.isEmpty ? "" : Self.isMac ? "mac" : "touch"), "actions": .array(actions.map { action in
                .object(["id": .string(action.id), "label": .string(action.name), "sf": .string(action.sf), "material": .string(action.material), "isRed": .bool(action.id == "delete"), "isOff": .bool(action.isOff)])
            }),
            "holders": .array(holders.count > 1 ? holders.enumerated().map { .object(["id": .string("\($0)"), "label": .string($1.title)]) } : []),
            // To the outline, on the other side. It stays in one place whether or not there is something beside it.
            "turn": .string(turnsOver ? "off" : ""), "keepsPlace": SiteSettingsRows.yes(turnsOver && actions.isEmpty),
        ]
    }

    private struct Action { let id: String, name: String, sf: String, material: String, isOff: Bool, act: () -> Void }

    /// First of all the way to the others like it: the words that were tapped, or else the thing itself.
    private var actions: [Action] {
        let own = ownActions
        guard !isPageTitle, !isForm || item.map({ $0.path.starts(with: SiteForm.inputs) }) == true else { return own }
        return [Action(id: "like", name: "Find All Like This", sf: "square.on.square", material: "filter_none", isOff: false) {
            workspace.findAllLike(touched.flatMap(SitePiece.path(holding:)) ?? touched ?? item.map { $0.path + ($0.cardPath ?? []) } ?? [], in: ref)
        }] + own
    }

    private var ownActions: [Action] {
        if isForm {
            // What a box is saved as is no more to be copied or thrown away here than changed.
            guard let part = formPart, part.spot != nil else { return [] }
            return [
                Action(id: "up", name: "Move Up", sf: "arrow.up", material: "arrow_upward", isOff: !workspace.canMove(part, by: -1, in: ref)) { workspace.move(part, by: -1, in: ref) },
                Action(id: "down", name: "Move Down", sf: "arrow.down", material: "arrow_downward", isOff: !workspace.canMove(part, by: 1, in: ref)) { workspace.move(part, by: 1, in: ref) },
            ]
        }
        // A list's design is no thing to move or delete: these would act on the list and all its cards, whichever one was tapped.
        // They are with the list's own settings.
        guard item.map({ $0.query == nil }) ?? (editor.document.place(of: ref) != nil) else { return [] }
        let title = item.map { workspace.title(of: $0, in: ref) } ?? workspace.title(of: ref), isHidden = block.bool("hidden") ?? false, isItem = item != nil
        let up = isItem ? editor.canMoveItem(by: -1) : editor.canNudge(ref, by: -1), down = isItem ? editor.canMoveItem(by: 1) : editor.canNudge(ref, by: 1)
        var all = [
            Action(id: "up", name: "Move Up", sf: "arrow.up", material: "arrow_upward", isOff: !up) { if isItem { editor.moveItem(by: -1, called: title) } else { editor.nudge(ref, by: -1, called: title) } },
            Action(id: "down", name: "Move Down", sf: "arrow.down", material: "arrow_downward", isOff: !down) { if isItem { editor.moveItem(by: 1, called: title) } else { editor.nudge(ref, by: 1, called: title) } },
            Action(id: "duplicate", name: "Duplicate", sf: "plus.square.on.square", material: "content_copy", isOff: false) { if isItem { editor.duplicateItem(called: title) } else { editor.duplicate(ref, called: title) } },
        ]
        if !isItem {
            all.append(Action(id: "hide", name: isHidden ? "Show" : "Hide", sf: isHidden ? "eye" : "eye.slash", material: isHidden ? "visibility" : "visibility_off", isOff: false) {
                editor.set(ref, ["hidden"], to: isHidden ? nil : .bool(true), name: isHidden ? "Show \(title)" : "Hide \(title)")
            })
        }
        all.append(Action(id: "delete", name: "Delete", sf: "trash", material: "delete", isOff: false) { if isItem { editor.removeItem(called: title) } else { editor.remove(ref, called: title) } })
        return all
    }

    var state: [String: CmsJSON] {
        func note(_ words: String, _ sf: String, _ material: String, id: String = "Sites.note") -> CmsJSON { .object(["id": .string(sf), "words": .string(words), "sf": .string(sf), "material": .string(material), "testId": .string(id)]) }
        var notes: [CmsJSON] = []
        if let use = type?.replacedBy, item == nil { notes.append(note(use.isEmpty ? "An older block, kept for sites that have it." : use, "clock.arrow.circlepath", "history")) }
        if let foreign = workspace.seen?.foreign, workspace.seen?.block == ref {
            notes.append(note(isForm ? "“\(foreign)” isn’t written in the form. It’s an answer, or it comes from the app." : "“\(foreign)” isn’t written in the site. It comes from its data, or from the app.", "info.circle", "info", id: "Sites.foreign"))
        }
        let others = workspace.otherPages(opening: ref)
        if !others.isEmpty {
            let names = others.map { "“\($0)”" }, few = names.count > 3 ? "\(names[0]), \(names[1]) and \(names.count - 2) more pages" : names.formatted(.list(type: .and))
            notes.append(note("This form opens from \(few) too. What you change here changes there.", "square.on.square", "content_copy", id: "Sites.form.pages"))
        }
        // What can be done with it is behind one button beside its name. The page has room for a row of them still, for apps from
        // before there was one.
        return ["isMac": SiteSettingsRows.yes(Self.isMac), "hasActions": SiteSettingsRows.yes(false), "hasNotes": SiteSettingsRows.yes(!notes.isEmpty), "notes": .array(notes), "actions": .array([])]
    }

    private func act(_ name: String, _ said: [String: CmsJSON]) {
        func word(_ key: String) -> String { said.string(key) ?? "" }
        switch name {
        case "settings.do": memory.rows[word("key")]?.act(word("what"), word("to"))
        case "settings.turn": workspace.showsOutline = true
        case "settings.act": actions.first { $0.id == word("id") }?.act()
        case "settings.holder": if let index = Int(word("id")), holders.indices.contains(index) { holders[index].pick() }
        case "settings.name": if word("to") != block.string("name") ?? "" { editor.set(ref, ["name"], to: word("to").isEmpty ? nil : .string(word("to")), name: "Rename") }
        default: break
        }
    }

    // MARK: - Its settings, a line each

    /// `isWhole`: with every heading opened, to be read through by a check.
    func rows(isWhole: Bool = false) -> [SiteSettingRow] {
        let type = type, props = (type?.defaults ?? [:]).merging(block.object("props") ?? [:]) { _, own in own }
        // Words that were asked for under Add are typed where they came up. With the first letter they are words like the rest,
        // and in the lists of those the box would be another one, without the keyboard.
        let words = workspace.words(of: block, ref), asked = memory.open
        func isAsked(_ phrase: SitePhrase) -> Bool { phrase.places.contains(where: asked.contains) }
        // A text with nothing in it says nothing of this block, and waits under Add like what was never set. One that was emptied
        // here is still being changed.
        func isWanted(_ phrase: SitePhrase) -> Bool { !isAsked(phrase) && (!phrase.text.isEmpty || memory.found[phrase.path] != nil) }
        let showing = words.showing.filter(isWanted), hidden = words.hidden.flatMap(\.phrases).filter(isWanted)
        for phrase in showing + hidden where memory.found[phrase.path] == nil { memory.found[phrase.path] = phrase }
        memory.lines = Dictionary((showing + hidden).flatMap { phrase in phrase.copies.map { ($0, phrase.path) } }) { first, _ in first }
        /// Settings that are all in the lists of words, and need no place further down.
        let listed = Set((showing + hidden).flatMap(\.places))
        let context = SiteFieldContext(ref: ref, block: block, workspace: workspace, props: props, open: Binding(get: { [memory] in memory.open }, set: { [memory] in memory.open = $0 }),
                                       item: item, changesAlike: memory.changesAlike, listed: listed, twins: SitePiece.twins(of: showing + hidden), onPage: SiteOnPage(ref, block, of: editor.document, on: workspace.active))
        func lines(_ add: (inout SiteLines) -> Void) -> [SiteLine] {
            var lines = SiteLines(context)
            add(&lines)
            return lines.all
        }
        var rows = SiteSettingsRows(context, memory)
        func group(_ title: String, _ symbol: String, key: String, startsClosed: Bool, isHeldOpen: Bool = false, says: String, _ add: (inout SiteSettingsRows) -> Void) {
            let isShut = !isWhole && !isHeldOpen && closed.split(separator: "|").contains(Substring(key)) != startsClosed
            rows.group(title, symbol, key: key, isShut: isShut, says: says, fold: { fold(key) }, add)
        }

        // What a change reaches is said before there is anything to change.
        rows.plain("scope") { rows in
            if isForm { rows.addAway(item) } else { rows.addGuest(item) }
            if let item { rows.addScope(of: item) }
        }

        // Every setting under one of the same few headings, whatever is picked. One a block has a name of its own for keeps it.
        var under: [SiteHeading: [SiteAsked]] = [:], own: [(title: String, id: String, startsClosed: Bool, settings: [SiteAsked])] = [], advanced: [SiteAsked] = []
        func take(_ settings: [SiteAsked], under heading: SiteHeading?, _ group: SiteBlockCatalogue.Group? = nil) {
            for one in settings where !listed.contains(one.path) {
                // Its parts are questions of their own, though a site keeps them as one thing.
                if one.field.asking.isApart {
                    let parts = context.value(one.path).map(one.field.parts(of:)) ?? []
                    if parts.isEmpty { under[one.field.asking.section.flatMap(SiteHeading.init(title:)) ?? .from, default: []].append(SiteAsked(field: one.field.waiting(), path: one.path)) }
                    for part in parts { take([SiteAsked(field: part, path: one.path + [.key(part.key)])], under: part.asking.section.flatMap(SiteHeading.init(title:))) }
                    continue
                }
                if one.field.asking.isAdvanced { advanced.append(one); continue }
                if let heading = heading ?? SiteHeading(one.field.settled(for: context.value(one.path)), in: group) { under[heading, default: []].append(one); continue }
                guard let group else { continue }
                if let index = own.firstIndex(where: { $0.id == group.id }) { own[index].settings.append(one) } else { own.append((group.label, group.id, group.startsClosed, [one])) }
            }
        }
        if let item, let schema = isForm ? type : nil {
            // Under the headings its own description gives them.
            take(item.settings(in: schema, without: listed).flatMap(\.settings).map { SiteAsked(field: $0.field, path: $0.path) }, under: nil)
        } else if let item {
            for part in type.map({ item.settings(in: $0, without: listed) }) ?? [] { take(part.settings.map { SiteAsked(field: $0.field, path: $0.path) }, under: SiteHeading(title: part.title)) }
        } else if let type {
            for part in type.sections(for: block.object("props") ?? [:]) {
                take(part.fields.map { SiteAsked(field: $0.isUsual(in: type) ? $0 : $0.waiting(), path: ["props", .key($0.key)]) }.filter { !listed.contains($0.path) }, under: nil, part.group)
            }
        } else {
            // A kind this app has never heard of: its settings, read from the ones it has.
            take((block.object("props") ?? [:]).keys.sorted().map { SiteAsked(field: .init(key: $0, label: SiteFieldShape.words($0), kind: .value(shape: nil)), path: ["props", .key($0)]) }, under: nil)
        }
        // A page's header is no block of its own: it can't be put elsewhere, or anywhere else but there.
        let isPlaced = item == nil && editor.document.place(of: ref) != nil
        if isPlaced { under[.looks, default: []] += Self.frame.map { SiteAsked(field: $0, path: ["frame", .key($0.key)]) } }

        func usual(_ one: SiteAsked) -> CmsJSON? { one.path.count == 2 && one.path[0] == "props" ? type?.defaults[one.field.key] : nil }
        func put(_ settings: [SiteAsked], into rows: inout SiteSettingsRows) {
            let asked = context.asked(settings)
            rows.add(lines { lines in
                // The first list of what there is in it is the heading's own: a block's cards need no line called Cards.
                var listed = asked.listed
                if let at = listed.firstIndex(where: { if case .list = $0.field.settled(for: context.value($0.path) ?? usual($0)).kind { true } else { false } }), item == nil || isForm, SiteHeading(listed[at].field, in: nil) == .holds || settings.count == 1 {
                    lines.addOnly(listed[at].field, at: listed[at].path, fallback: usual(listed[at]))
                    listed.remove(at: at)
                }
                for one in listed { lines.add(one.field, at: one.path, fallback: usual(one)) }
                lines.add(asked.waiting, at: item?.path ?? ["props"])
            })
        }

        // What there is on a form, or in a part of it, is a line each to go to.
        // A sum's are its lines, which are listed as they are written.
        let parts: [SiteFormPart] = formPart.flatMap { $0.kind == .sum || $0.kind == .link ? nil : $0 }.map { own in
            let all = workspace.parts(of: ref, block), from = all.firstIndex { $0.id == own.id }.map { $0 + 1 } ?? all.endIndex
            let inside = all[from...].prefix { $0.depth > own.depth }, sides = Set(inside.filter { $0.kind == .row && $0.depth == own.depth + 1 }.map(\.id))
            // Those that stand side by side are no further in for that.
            var isBeside = false
            return inside.filter { part in
                if part.depth == own.depth + 1 { isBeside = sides.contains(part.id); return part.canBePicked }
                return isBeside && part.depth == own.depth + 2
            }
        } ?? []
        if !parts.isEmpty { under[.holds] = (under[.holds] ?? []).filter { ![SiteForm.inputs, SiteForm.sections, SiteForm.steps].contains($0.path) && !["fields", "sections", "items"].contains($0.path.last) } }

        for heading in SiteHeading.allCases {
            let all = under[heading] ?? [], isWhen = heading == .when && isPlaced
            // The list first, and then what is taken from it.
            let settings = heading == .from ? all.filter { SiteHeading.isList($0.field) } + all.filter { !SiteHeading.isList($0.field) } : all
            let holds: [SiteFormPart] = heading == .holds ? parts : []
            // A heading over nothing, and nothing to put under it, says that something is missing.
            if isForm, holds.isEmpty, heading != .says || showing.isEmpty, case let asked = context.asked(settings), asked.listed.isEmpty, asked.waiting.isEmpty { continue }
            guard !settings.isEmpty || isWhen || heading == .says && !showing.isEmpty || !holds.isEmpty else { continue }
            let isLong = heading == .says && item == nil && showing.count > 12, isWaiting = context.asked(settings).listed.isEmpty
            // With no list asked for, what it says is written here.
            let isTyped = heading == .from && (isWaiting || item != nil || type?.type == "masthead")
            // With nothing in it but what could be put there, it waits like the rest.
            let isBare = heading == .holds && isWaiting && holds.isEmpty
            // The choices of a box are words of its, and those are over this. A month of days is a long way to scroll past.
            let choices = heading == .holds && isForm ? item?.json[["options", "choices"]]?.arrayValue?.count ?? 0 : 0
            group(heading.title, heading.symbol, key: "h.\(heading.rawValue)", startsClosed: heading.startsClosed || isLong || isBare || choices > 0, isHeldOpen: heading == .says && touched != nil,
                  says: isLong ? "\(showing.count) texts" : !holds.isEmpty ? holds.count == 1 ? "1 thing" : "\(holds.count) things" : choices > 0 ? choices == 1 ? "1 choice" : "\(choices) choices"
                      : heading == .from && isForm && item != nil ? SiteForm.source(of: item?.json.objectValue ?? [:], list: workspace.title(ofQuery:))
                      : rows.summary(of: settings, else: isTyped ? "Typed here" : isBare ? "Nothing" : heading.unset, hiddenOn: isWhen ? block : nil)) { rows in
                if heading == .says { rows.add(showing, touched: touched) }
                rows.add(parts: holds)
                put(settings, into: &rows)
                if heading == .from, isForm, let item { rows.addSaved(item) }
                if isWhen { rows.addWhereItShows() }
            }
            if heading == .says, !hidden.isEmpty {
                // An empty state, a question asked first, a card's other looks.
                group("What it says at other times", "character.bubble", key: "hiddenWords", startsClosed: true, says: hidden.count == 1 ? "1 text" : "\(hidden.count) texts") {
                    $0.add(hidden, isShowing: false, looks: Dictionary(words.hidden.flatMap { look in look.phrases.map { ($0.path, look.name) } }) { first, _ in first })
                }
            }
        }
        for one in own {
            group(one.title, SiteBlockLooks.symbol(ofGroup: one.title), key: "\(type?.type ?? "").\(one.id)", startsClosed: true, says: "") { put(one.settings, into: &$0) }
        }
        if let item, item.query != nil {
            let ofList = (type.map(item.listSettings) ?? []).map { SiteAsked(field: $0.field, path: $0.path) }
            advanced += ofList.filter(\.field.asking.isAdvanced)
            let asked = context.asked(ofList.filter { !$0.field.asking.isAdvanced })
            group("The whole list", "list.bullet.rectangle", key: "item.list", startsClosed: true, says: item.query.map(workspace.title(ofQuery:)).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "") {
                $0.add(lines { lines in
                    for one in asked.listed { lines.add(one.field, at: one.path) }
                    lines.add(asked.waiting, at: item.path + ["rows"])
                })
                $0.addListTools(for: item)
            }
        }
        if !advanced.isEmpty {
            group("Advanced", "wrench.and.screwdriver", key: "advanced", startsClosed: true, says: "") {
                let asked = context.asked(advanced.map { SiteAsked(field: $0.field.waiting(), path: $0.path) })
                $0.add(lines { lines in
                    for one in asked.listed { lines.add(one.field, at: one.path, fallback: usual(one)) }
                    // They are what was asked for by opening this.
                    lines.add(asked.waiting.map { SiteAsked(field: $0.field.plain(), path: $0.path) }, at: item?.path ?? ["props"])
                })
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
    private static let frame = ([
        .init(key: "width", label: "Width", kind: .size),
        .init(key: "height", label: "Height", kind: .size),
        .init(key: "padding", label: "Space inside", kind: .size),
        .init(key: "margin", label: "Space around", kind: .size),
        .init(key: "background", label: "Background", kind: .colour),
        .init(key: "borderRadius", label: "Corners", kind: .size),
        .init(key: "borderColor", label: "Border colour", kind: .colour),
        .init(key: "borderWidth", label: "Border width", kind: .size, asking: .init(beside: "borderColor")),
        .init(key: "minHeight", label: "Least height", kind: .size, asking: .init(isAdvanced: true)),
        .init(key: "bleed", label: "Edge to edge", kind: .toggle, asking: .init(isAdvanced: true)),
    ] as [SiteBlockCatalogue.Field]).map { $0.waiting() }
}
#endif
