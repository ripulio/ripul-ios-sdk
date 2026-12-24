#if os(iOS)
import SwiftUI
import RipulAgent

/// Everything that can be set on what is selected: a block, or one of its cards.
struct SiteInspector: View {
    @ObservedObject var workspace: SiteWorkspace

    private struct Selected: Hashable { let ref: SiteBlockRef, part: SitePart? }

    var body: some View {
        let editor = workspace.editor
        Group {
            if let ref = editor.selection, let block = editor.document.block(ref) {
                SiteSettings(ref: ref, block: block, item: editor.item, workspace: workspace).id(Selected(ref: ref, part: editor.item?.part))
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

/// The settings of one thing: its name, what can be done with it, its words, and then everything else, in groups.
private struct SiteSettings: View {
    let ref: SiteBlockRef
    let block: [String: CmsJSON]
    let item: SiteItem?
    @ObservedObject var workspace: SiteWorkspace

    /// The groups a person turned over, whichever way they start.
    @StoredDefault("ripul.sites.closedGroups") private var closed = ""
    /// The settings that are opened, to show what is in them.
    @State private var open: Set<[SiteKey]> = []
    /// Each phrase as it was found: once its box is emptied, nothing else ties the places it is kept in.
    @State private var found: [[SiteKey]: SitePhrase] = [:]
    @FocusState private var typing: [SiteKey]?

    private var editor: SiteEditor { workspace.editor }
    private var type: SiteBlockCatalogue.BlockType? { workspace.catalogue[block.string("type") ?? ""] }
    /// The words that were tapped, of what is shown here.
    private var touched: [SiteKey]? { workspace.seen.flatMap { $0.block == ref ? $0.touched : nil } }

    var body: some View {
        let type = type
        let props = (type?.defaults ?? [:]).merging(block.object("props") ?? [:]) { _, own in own }
        let context = SiteFieldContext(ref: ref, block: block, workspace: workspace, props: props, open: $open)
        let words = workspace.words(of: block, ref)
        VStack(spacing: 0) {
            SiteSettingsHead(ref: ref, block: block, type: type, item: item, workspace: workspace)
            ScrollViewReader { reader in
                List {
                    actions
                    self.words(words, context)
                    if let item { settings(of: item, type, context, without: Self.listed(words)) } else { settings(type, context, without: Self.listed(words)) }
                }
                .ripulThemedList()
                .modifier(SiteSettingsList())
                .animation(.snappy, value: closed)
                .animation(.snappy, value: open)
                // One of many words is brought into sight.
                .onChange(of: touched, initial: true) { _, path in if let path { reader.scrollTo(path) } }
                .accessibilityIdentifier("Sites.inspector")
                // They go under the name, and not up against it.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [SiteShade.ground, SiteShade.ground.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10).allowsHitTesting(false)
                }
            }
        }
        .onChange(of: (words.showing + words.hidden.flatMap(\.phrases)).map(\.path), initial: true) {
            for phrase in words.showing + words.hidden.flatMap(\.phrases) where found[phrase.path] == nil { found[phrase.path] = phrase }
        }
    }

    // MARK: - What can be done with it

    @ViewBuilder
    private var actions: some View {
        if item != nil || editor.document.place(of: ref) != nil {
            // Over a section, and not a row of one: iOS rounds the corners of whatever is in a row.
            Section {} header: { SiteActions(actions: item.map(actions(on:)) ?? actionsOnBlock).textCase(nil).listRowInsets(EdgeInsets()) } // theme-exempt: buttons, and no heading
        }
        if let query = item?.query { note("One is drawn for each row of \(workspace.title(ofQuery: query)).", "square.stack") }
        if let use = type?.replacedBy, item == nil { note(use.isEmpty ? "An older block, kept for sites that have it." : use, "clock.arrow.circlepath") }
        if let foreign = workspace.seen?.foreign, workspace.seen?.block == ref {
            note("“\(foreign)” isn’t written in the site. It comes from its data, or from the app.", "info.circle", id: "Sites.foreign")
        }
    }

    private var actionsOnBlock: [SiteActions.Action] {
        let title = workspace.title(of: ref), isHidden = block.bool("hidden") ?? false
        return [
            .init(name: "Move Up", word: "Up", symbol: "arrow.up", isOff: !editor.canNudge(ref, by: -1)) { editor.nudge(ref, by: -1, called: title) },
            .init(name: "Move Down", word: "Down", symbol: "arrow.down", isOff: !editor.canNudge(ref, by: 1)) { editor.nudge(ref, by: 1, called: title) },
            .init(name: "Duplicate", word: "Duplicate", symbol: "plus.square.on.square") { editor.duplicate(ref, called: title) },
            .init(name: isHidden ? "Show" : "Hide", word: isHidden ? "Show" : "Hide", symbol: isHidden ? "eye" : "eye.slash") {
                editor.set(ref, ["hidden"], to: isHidden ? nil : .bool(true), name: isHidden ? "Show \(title)" : "Hide \(title)")
            },
            .init(name: "Delete", word: "Delete", symbol: "trash", isGrave: true) { editor.remove(ref, called: title) },
        ]
    }

    private func actions(on item: SiteItem) -> [SiteActions.Action] {
        let title = workspace.title(of: item, in: ref)
        return [
            .init(name: "Move Up", word: "Up", symbol: "arrow.up", isOff: !editor.canMoveItem(by: -1)) { editor.moveItem(by: -1, called: title) },
            .init(name: "Move Down", word: "Down", symbol: "arrow.down", isOff: !editor.canMoveItem(by: 1)) { editor.moveItem(by: 1, called: title) },
            .init(name: "Duplicate", word: "Duplicate", symbol: "plus.square.on.square") { editor.duplicateItem(called: title) },
            .init(name: "Delete", word: "Delete", symbol: "trash", isGrave: true) { editor.removeItem(called: title) },
        ]
    }

    private func note(_ words: String, _ symbol: String, id: String = "Sites.note") -> some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).foregroundStyle(.ripul(.accent)).accessibilityHidden(true)
                Text(verbatim: words).foregroundStyle(.ripul(.textSecondary)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.ripul(SiteText.small))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(id)
            .modifier(SiteSettingLine())
        }
        .ripulThemedListRows()
    }

    // MARK: - Words

    private typealias Words = (showing: [SitePhrase], hidden: [(name: String, phrases: [SitePhrase])])

    /// What it says comes first: that is what most people want to change.
    @ViewBuilder
    private func words(_ words: Words, _ context: SiteFieldContext) -> some View {
        if words.showing.count > 8 {
            // A calendar picked whole has many small ones. Shut by a person or not, a tap on words is answered with them.
            group("Words", "character.cursor.ibeam", key: "words", startsClosed: true, isHeldOpen: touched != nil) { phrases(words.showing, context) }
        } else if !words.showing.isEmpty {
            Section { phrases(words.showing, context) }.ripulThemedListRows()
        }
        if !words.hidden.isEmpty {
            // An empty state, a question asked first, a card's other looks.
            group("Words not showing now", "character.bubble", key: "hiddenWords", startsClosed: true) {
                phrases(words.hidden.flatMap(\.phrases), context, isShowing: false,
                        looks: Dictionary(words.hidden.flatMap { look in look.phrases.map { ($0.path, look.name) } }) { first, _ in first })
            }
        }
    }

    private func phrases(_ phrases: [SitePhrase], _ context: SiteFieldContext, isShowing: Bool = true, looks: [[SiteKey]: String] = [:]) -> some View {
        ForEach(phrases) { phrase in
            SitePhraseRow(phrase: found[phrase.path] ?? phrase, look: looks[phrase.path] ?? "", context: context, isShowing: isShowing,
                          isTouched: isShowing && phrases.count > 1 && touched == phrase.path, isAsked: workspace.types == phrase.path, typing: $typing)
        }
    }

    /// Settings that are all in the lists of words, and need no place further down.
    private static func listed(_ words: Words) -> Set<[SiteKey]> {
        Set((words.showing + words.hidden.flatMap(\.phrases)).flatMap { [$0.path] + $0.copies })
    }

    // MARK: - Everything else

    private func lines(_ context: SiteFieldContext, _ add: (inout SiteLines) -> Void) -> [SiteLine] {
        var lines = SiteLines(context)
        add(&lines)
        return lines.all
    }

    @ViewBuilder
    private func settings(_ type: SiteBlockCatalogue.BlockType?, _ context: SiteFieldContext, without listed: Set<[SiteKey]>) -> some View {
        let sections = (type?.sections(for: block.object("props") ?? [:]) ?? []).map { section in (group: section.group, fields: section.fields.filter { !listed.contains(["props", .key($0.key)]) }) }
        ForEach(Array(sections.enumerated()).filter { !$0.element.fields.isEmpty }, id: \.offset) { _, section in
            let id = section.group?.id ?? "", name = section.group?.label
            group(name ?? "Settings", SiteBlockLooks.symbol(ofGroup: "\(name ?? "") \(id)"), key: "\(type?.type ?? "").\(id)", startsClosed: section.group?.startsClosed ?? false) {
                SiteLineRows(lines: lines(context) { lines in
                    if let only = section.fields.first, section.fields.count == 1 {
                        lines.addOnly(only, at: ["props", .key(only.key)], fallback: type?.defaults[only.key])
                    } else {
                        lines.add(section.fields, at: ["props"], fallbacks: type?.defaults ?? [:])
                    }
                }, context: context)
            }
        }
        if type == nil { undescribed(context) }
        // A page's header is no block of its own: it can't be put elsewhere, or anywhere else but there.
        if editor.document.place(of: ref) != nil {
            group("Size and spacing", "arrow.up.left.and.arrow.down.right", key: "frame", startsClosed: true) {
                SiteLineRows(lines: lines(context) { $0.add(Self.frame, at: ["frame"]) }, context: context)
            }
            group("Where it shows", "eye", key: "where", startsClosed: true) { whereItShows }
        }
    }

    @ViewBuilder
    private func settings(of item: SiteItem, _ type: SiteBlockCatalogue.BlockType?, _ context: SiteFieldContext, without listed: Set<[SiteKey]>) -> some View {
        if let type {
            ForEach(item.settings(in: type, without: listed), id: \.title) { group in
                self.group(group.title, SiteBlockLooks.symbol(ofGroup: group.title), key: "item.\(group.title)", startsClosed: group.title == "Rows") {
                    SiteLineRows(lines: lines(context) { lines in for setting in group.settings { lines.add(setting.field, at: setting.path) } }, context: context)
                }
            }
        }
    }

    /// A kind this app has never heard of: its settings, read from the ones it has.
    private func undescribed(_ context: SiteFieldContext) -> some View {
        group("Settings", SiteBlockLooks.symbol(ofGroup: ""), key: "undescribed", startsClosed: false) {
            let fields = (block.object("props") ?? [:]).keys.sorted().map { SiteBlockCatalogue.Field(key: $0, label: SiteFieldShape.words($0), kind: .value(shape: nil)) }
            SiteLineRows(lines: lines(context) { $0.add(fields, at: ["props"]) }, context: context)
        }
    }

    @ViewBuilder
    private var whereItShows: some View {
        let on = block["visibleOn"]?.arrayValue?.compactMap(\.stringValue) ?? []
        SitePopUp(title: "Devices", options: [("mobile", "Phones only"), ("desktop", "Computers only")], current: on.count == 1 ? on[0] : "", none: "All", isSet: on.count == 1) { new in
            editor.set(ref, ["visibleOn"], to: new.isEmpty ? nil : .array([.string(new)]), name: "Change Devices")
        }
        .modifier(SiteSettingLine())
        Toggle(isOn: Binding(get: { block.bool("hidden") ?? false }, set: { editor.set(ref, ["hidden"], to: $0 ? .bool(true) : nil, name: $0 ? "Hide" : "Show") })) { SiteSettingName("Hidden") }
            .modifier(SiteSettingLine())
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

    // MARK: - A group

    private func isClosed(_ key: String, _ startsClosed: Bool) -> Bool { closed.split(separator: "|").contains(Substring(key)) != startsClosed }

    private func group<Content: View>(_ title: String, _ symbol: String, key: String, startsClosed: Bool, isHeldOpen: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let isShut = !isHeldOpen && isClosed(key, startsClosed)
        return Section {
            SiteOpener(isOpen: !isShut) {
                var keys = closed.split(separator: "|").map(String.init)
                if let index = keys.firstIndex(of: key) { keys.remove(at: index) } else { keys.append(key) }
                closed = keys.joined(separator: "|")
            } label: {
                SiteSymbolTile(symbol: symbol)
                Text(verbatim: title).font(.ripul(SiteText.setting, weight: .semibold)).foregroundStyle(.ripul(.text))
                Spacer(minLength: 0)
            }
            .modifier(SiteSettingLine())
            .accessibilityIdentifier("Sites.group.\(title)")
            if !isShut { content() }
        }
        .ripulThemedListRows()
    }
}

/// How a list of settings stands in its panel.
private struct SiteSettingsList: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .listSectionSpacing(SitePanelRoom.gap)
            .contentMargins(.horizontal, SitePanelRoom.side, for: .scrollContent)
            .contentMargins(.top, 10, for: .scrollContent)
            .contentMargins(.bottom, 32, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 1)
            .environment(\.defaultMinListHeaderHeight, 0)
            .scrollDismissesKeyboard(.interactively)
    }
}
#endif
