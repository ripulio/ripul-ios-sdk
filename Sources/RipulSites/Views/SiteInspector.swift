#if os(iOS)
import SwiftUI
import RipulAgent

/// Everything that can be set on what is selected: a block, or one of its cards.
struct SiteInspector: View {
    @ObservedObject var workspace: SiteWorkspace
    @StoredDefault("ripul.sites.closedGroups") private var closed = ""

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        if let ref = editor.selection, let block = editor.document.block(ref) {
            let type = workspace.catalogue[block.string("type") ?? ""]
            let props = (type?.defaults ?? [:]).merging(block.object("props") ?? [:]) { _, own in own }
            let context = SiteFieldContext(ref: ref, workspace: workspace, props: props)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let item = editor.item { self.item(item, block, type, context) } else { whole(block, type, context) }
                    }
                    .padding(.bottom, 40)
                }
                // One of many words: in sight, under the name of what it is in when there is room for both.
                .onChange(of: touched, initial: true) { _, path in if let path { reader.scrollTo(path) } }
            }
            .scrollDismissesKeyboard(.interactively)
            .id(Selected(ref: ref, part: editor.item?.part))
            .accessibilityIdentifier("Sites.inspector")
        } else {
            VStack(spacing: 8) {
                Image(systemName: "hand.tap").font(.ripul(.title2)).foregroundStyle(.ripul(.textTertiary))
                Text("Nothing selected").font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text))
                Text("Click a block on a phone, or in the outline.")
                    .font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary)).multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private struct Selected: Hashable { let ref: SiteBlockRef, part: SitePart? }

    /// The words that were tapped, of what is shown here.
    private var touched: [SiteKey]? { workspace.seen.flatMap { $0.block == editor.selection ? $0.touched : nil } }

    // MARK: - A block

    @ViewBuilder
    private func whole(_ block: [String: CmsJSON], _ type: SiteBlockCatalogue.BlockType?, _ context: SiteFieldContext) -> some View {
        SiteInspectorHeader(ref: context.ref, block: block, type: type, workspace: workspace)
        let words = workspace.words(of: block, context.ref), listed = Self.listed(words)
        self.words(words, context)
        ForEach(Array((type?.sections(for: block.object("props") ?? [:]) ?? []).enumerated()), id: \.offset) { _, section in
            let fields = section.fields.filter { !listed.contains(["props", .key($0.key)]) }
            if !fields.isEmpty {
                group(section.group?.label ?? "Settings", key: "\(type?.type ?? "").\(section.group?.id ?? "")", startsClosed: section.group?.startsClosed ?? false) {
                    ForEach(fields) { field in
                        SiteFieldRow(field: field, path: ["props", .key(field.key)], fallback: type?.defaults[field.key], context: context)
                    }
                }
            }
        }
        if type == nil { undescribed(block, context) }
        // A page's header is no block of its own: it can't be put elsewhere, or anywhere else but there.
        if editor.document.place(of: context.ref) != nil {
            group("Size and spacing", key: "frame", startsClosed: true) {
                ForEach(Self.frame) { SiteFieldRow(field: $0, path: ["frame", .key($0.key)], fallback: nil, context: context) }
            }
            group("Where it shows", key: "where", startsClosed: true) { whereItShows(context.ref, block) }
        }
    }

    // MARK: - Something in it

    @ViewBuilder
    private func item(_ item: SiteItem, _ block: [String: CmsJSON], _ type: SiteBlockCatalogue.BlockType?, _ context: SiteFieldContext) -> some View {
        SiteItemHeader(item: item, block: block, ref: context.ref, workspace: workspace)
        let words = workspace.words(of: block, context.ref)
        self.words(words, context)
        if let type {
            ForEach(item.settings(in: type, without: Self.listed(words)), id: \.title) { group in
                self.group(group.title, key: "item.\(group.title)", startsClosed: group.title == "Rows") {
                    ForEach(group.settings) { SiteFieldRow(field: $0.field, path: $0.path, fallback: nil, context: context) }
                }
            }
        }
    }

    // MARK: - Words

    private typealias Words = (showing: [SitePhrase], hidden: [(name: String, phrases: [SitePhrase])])

    /// What it says comes first: that is what most people want to change.
    @ViewBuilder
    private func words(_ words: Words, _ context: SiteFieldContext) -> some View {
        if let foreign = workspace.seen?.foreign, workspace.seen?.block == context.ref {
            Text("“\(foreign)” isn’t written in the site. It comes from its data, or from the app.")
                .font(.ripul(SiteText.small))
                .foregroundStyle(.ripul(.textSecondary))
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                .accessibilityIdentifier("Sites.foreign")
        }
        if !words.showing.isEmpty {
            // Shut by a person or not, a tap on words is answered with them. A calendar picked whole has many small ones.
            group("Words", key: "words", startsClosed: words.showing.count > 8, isHeldOpen: touched != nil) { SitePhraseList(phrases: words.showing, context: context) }
        }
        if !words.hidden.isEmpty {
            // An empty state, a question asked first, a card's other looks.
            group("Words not showing now", key: "hiddenWords", startsClosed: true) {
                ForEach(words.hidden, id: \.name) { hidden in
                    if !hidden.name.isEmpty { Text(verbatim: hidden.name).font(.ripul(SiteText.small, weight: .semibold)).foregroundStyle(.ripul(.textTertiary)) }
                    SitePhraseList(phrases: hidden.phrases, context: context, isShowing: false)
                }
            }
        }
    }

    /// Settings that are all in the lists of words, and need no place further down.
    private static func listed(_ words: Words) -> Set<[SiteKey]> {
        Set((words.showing + words.hidden.flatMap(\.phrases)).flatMap { [$0.path] + $0.copies })
    }

    // MARK: - Parts

    private func isClosed(_ key: String, _ startsClosed: Bool) -> Bool { closed.split(separator: "|").contains(Substring(key)) != startsClosed }

    private func group<Content: View>(_ title: String, key: String, startsClosed: Bool, isHeldOpen: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        let shut = !isHeldOpen && isClosed(key, startsClosed)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                // Remembered as the ones a person turned over, whichever way they start.
                var keys = closed.split(separator: "|").map(String.init)
                if let index = keys.firstIndex(of: key) { keys.remove(at: index) } else { keys.append(key) }
                closed = keys.joined(separator: "|")
            } label: {
                HStack {
                    Text(verbatim: title).font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.text))
                    Spacer()
                    Image(systemName: "chevron.right").font(.ripul(SiteText.tiny)).foregroundStyle(.ripul(.textTertiary)).rotationEffect(.degrees(shut ? 0 : 90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !shut { content() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Divider() }
    }

    /// A kind this app has never heard of: its settings, read from the ones it has.
    private func undescribed(_ block: [String: CmsJSON], _ context: SiteFieldContext) -> some View {
        group("Settings", key: "undescribed", startsClosed: false) {
            ForEach((block.object("props") ?? [:]).keys.sorted(), id: \.self) { key in
                SiteFieldRow(field: .init(key: key, label: SiteFieldShape.words(key), kind: .value(shape: nil)), path: ["props", .key(key)], fallback: nil, context: context)
            }
        }
    }

    @ViewBuilder
    private func whereItShows(_ ref: SiteBlockRef, _ block: [String: CmsJSON]) -> some View {
        Toggle(isOn: Binding(get: { block.bool("hidden") ?? false }, set: { editor.set(ref, ["hidden"], to: $0 ? .bool(true) : nil, name: $0 ? "Hide" : "Show") })) {
            Text("Hidden").font(.ripul(SiteText.label))
        }
        HStack {
            Text("Devices").font(.ripul(SiteText.label)).foregroundStyle(.ripul(.textSecondary))
            Spacer()
            let on = block["visibleOn"]?.arrayValue?.compactMap(\.stringValue) ?? []
            SitePopUp(options: [("mobile", "Phones only"), ("desktop", "Computers only")], current: on.count == 1 ? on[0] : "", none: "All") { new in
                editor.set(ref, ["visibleOn"], to: new.isEmpty ? nil : .array([.string(new)]), name: "Change Devices")
            }
        }
    }

    /// The box around a block, the same for every kind (`BlockFrame`).
    private static let frame: [SiteBlockCatalogue.Field] = [
        .init(key: "width", label: "Width", kind: .size),
        .init(key: "height", label: "Height", kind: .size),
        .init(key: "minHeight", label: "Least height", kind: .size),
        .init(key: "padding", label: "Space inside", kind: .value(shape: .object(["type": .string("string")]))),
        .init(key: "margin", label: "Space around", kind: .value(shape: .object(["type": .string("string")]))),
        .init(key: "background", label: "Background", kind: .colour),
        .init(key: "borderRadius", label: "Corners", kind: .size),
        .init(key: "borderColor", label: "Border colour", kind: .colour),
        .init(key: "borderWidth", label: "Border width", kind: .size),
        .init(key: "bleed", label: "Edge to edge", kind: .toggle),
    ]
}

/// The block's name, where it sits, and what can be done with it.
struct SiteInspectorHeader: View {
    let ref: SiteBlockRef
    let block: [String: CmsJSON]
    let type: SiteBlockCatalogue.BlockType?
    @ObservedObject var workspace: SiteWorkspace

    private var editor: SiteEditor { workspace.editor }
    private var title: String { workspace.title(of: ref) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let holders = editor.document.ancestors(of: ref)
            SiteHolders(holders: holders, workspace: workspace).padding(.trailing, SitePanelRoom.close)
            HStack(spacing: 10) {
                Image(systemName: SiteBlockLooks.symbol(type?.type ?? "")).font(.ripul(.title3)).foregroundStyle(.ripul(.accent)).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    if ref.blockId == CmsMasthead.pageBlockId {
                        Text(verbatim: title).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text))
                        Text("The page’s own title").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
                    } else {
                        TextField(title, text: Binding(get: { block.string("name") ?? "" }, set: { editor.set(ref, ["name"], to: $0.isEmpty ? nil : .string($0), name: "Rename") }),
                                  prompt: Text(verbatim: title).foregroundStyle(Color.ripul(.text)))
                            .textFieldStyle(.plain)
                            .font(.ripul(SiteText.row, weight: .semibold))
                        Text(verbatim: type?.label ?? block.string("type") ?? "").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            .padding(.trailing, holders.isEmpty ? SitePanelRoom.close : 0)
            if editor.document.place(of: ref) != nil { tools }
            if let use = type?.replacedBy {
                Label(use.isEmpty ? "An older block, kept for sites that have it." : use, systemImage: "clock.arrow.circlepath")
                    .font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(14)
    }

    private var tools: some View {
        HStack(spacing: 4) {
            SiteHeaderTool("Move Up", "arrow.up", !editor.canNudge(ref, by: -1)) { editor.nudge(ref, by: -1, called: title) }
            SiteHeaderTool("Move Down", "arrow.down", !editor.canNudge(ref, by: 1)) { editor.nudge(ref, by: 1, called: title) }
            SiteHeaderTool("Duplicate", "plus.square.on.square") { editor.duplicate(ref, called: title) }
            let isHidden = block.bool("hidden") ?? false
            SiteHeaderTool(isHidden ? "Show" : "Hide", isHidden ? "eye" : "eye.slash") {
                editor.set(ref, ["hidden"], to: isHidden ? nil : .bool(true), name: isHidden ? "Show \(title)" : "Hide \(title)")
            }
            Spacer(minLength: 0)
            SiteHeaderTool("Delete", "trash") { editor.remove(ref, called: title) }
        }
    }
}

/// What something in a block is called, what it is in, and what can be done with it.
struct SiteItemHeader: View {
    let item: SiteItem
    let block: [String: CmsJSON]
    let ref: SiteBlockRef
    @ObservedObject var workspace: SiteWorkspace

    private var editor: SiteEditor { workspace.editor }

    var body: some View {
        let title = workspace.title(of: item, in: ref)
        VStack(alignment: .leading, spacing: 10) {
            SiteHolders(holders: editor.document.ancestors(of: ref) + [ref], parts: item.part.holders(in: block).compactMap { SiteItem($0, in: block) }, workspace: workspace)
                .padding(.trailing, SitePanelRoom.close)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.ripul(SiteText.row, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(2)
                if let query = item.query {
                    Text(verbatim: "One for each row of \(name(of: query))").font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
                }
            }
            HStack(spacing: 4) {
                SiteHeaderTool("Move Up", "arrow.up", !editor.canMoveItem(by: -1)) { editor.moveItem(by: -1, called: title) }
                SiteHeaderTool("Move Down", "arrow.down", !editor.canMoveItem(by: 1)) { editor.moveItem(by: 1, called: title) }
                SiteHeaderTool("Duplicate", "plus.square.on.square") { editor.duplicateItem(called: title) }
                Spacer(minLength: 0)
                SiteHeaderTool("Delete", "trash") { editor.removeItem(called: title) }
            }
        }
        .padding(14)
    }

    private func name(of query: String) -> String {
        let all = ["queries", "views"].flatMap { editor.document.json[$0]?.arrayValue ?? [] }.compactMap(\.objectValue)
        return all.first { $0.string("slug") == query }?.string("name") ?? SiteFieldShape.words(query)
    }
}

/// What holds the selected thing, so a click that went too deep is a click from being put right.
private struct SiteHolders: View {
    let holders: [SiteBlockRef]
    /// Things in the last of them that hold the one picked: a form's section.
    var parts: [SiteItem] = []
    let workspace: SiteWorkspace

    var body: some View {
        if !holders.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(holders, id: \.self) { holder in
                        link(workspace.title(of: holder)) {
                            workspace.editor.selection = holder
                            workspace.editor.selectedPart = nil
                        }
                    }
                    if let ref = holders.last {
                        ForEach(parts, id: \.part) { part in link(workspace.title(of: part, in: ref)) { workspace.editor.selectedPart = part.part } }
                    }
                }
                .font(.ripul(SiteText.small))
                .foregroundStyle(.ripul(.textTertiary))
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func link(_ title: String, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) { Text(verbatim: title).lineLimit(1) }.accessibilityIdentifier("Sites.holder")
        Image(systemName: "chevron.compact.right")
    }
}

private struct SiteHeaderTool: View {
    let name: LocalizedStringKey
    let symbol: String
    let isOff: Bool
    let action: () -> Void

    init(_ name: LocalizedStringKey, _ symbol: String, _ isOff: Bool = false, _ action: @escaping () -> Void) {
        (self.name, self.symbol, self.isOff, self.action) = (name, symbol, isOff, action)
    }

    var body: some View {
        Button(name, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .font(.ripul(SiteText.label))
            .frame(width: 34, height: 28)
            .background(Color.ripul(system: .tertiarySystemFill), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .foregroundStyle(isOff ? .ripul(.textQuaternary) : .ripul(.text))
            .disabled(isOff)
            .help(Text(name))
    }
}
#endif
