#if os(iOS)
import SwiftUI
import RipulAgent

/// One line of a list of settings, known before it is drawn.
///
/// A `List` can't tell how many lines a row is whose view may be several until the row has been on screen. At the
/// next change it then takes the row out and puts it in again, and the keyboard goes from whoever had just tapped a
/// box in it (B171). So a group's lines are all worked out first, and each is one view with a name that stays.
struct SiteLine: Identifiable {
    enum Kind {
        /// A setting beside its control.
        case setting(SiteBlockCatalogue.Field, fallback: CmsJSON?)
        /// One that holds others, and opens to show them. `help` is its block's own.
        case opener(SiteBlockCatalogue.Field, value: CmsJSON?, help: String?)
        /// One thing of a list, and the line that adds another.
        case item(SiteItemList, Int), newItem(SiteItemList)
        /// One of some plain words.
        case word(SiteWordList, Int), newWord(SiteWordList)
        /// A name and its value, both the person's own.
        case pair(SitePairList, String), newPair(SitePairList)
        /// One of several, ticked or not.
        case option(SiteTickList, SiteBlockCatalogue.Field.Option)
        case nothing(String)
    }

    let path: [SiteKey]
    let depth: Int
    let kind: Kind
    let id: String

    init(_ kind: Kind, at path: [SiteKey], depth: Int) {
        (self.kind, self.path, self.depth) = (kind, path, depth)
        let place = path.map { switch $0 { case .key(let key): key; case .index(let index): "\(index)" } }.joined(separator: "/")
        id = switch kind {
        case .setting, .opener, .item: place
        case .word(_, let index): "\(place)/\(index)"
        case .pair(_, let key): "\(place)/\(key)"
        case .option(_, let option): "\(place)=\(option.value)"
        case .newItem, .newWord, .newPair: place + "+"
        case .nothing: place + "-"
        }
    }

    /// It can be dragged to another place in its list.
    var isItem: Bool { if case .item = kind { true } else { false } }
}

/// Works out the lines of a group.
@MainActor
struct SiteLines {
    private let context: SiteFieldContext
    private(set) var all: [SiteLine] = []

    init(_ context: SiteFieldContext) { self.context = context }

    mutating func add(_ fields: [SiteBlockCatalogue.Field], at path: [SiteKey], depth: Int = 0, fallbacks: [String: CmsJSON] = [:]) {
        for field in fields { add(field, at: path + [.key(field.key)], fallback: fallbacks[field.key], depth: depth) }
    }

    /// A setting, and what is in it when it is open. `fallback` is what stands when it isn't set.
    mutating func add(_ field: SiteBlockCatalogue.Field, at path: [SiteKey], fallback: CmsJSON? = nil, depth: Int = 0) {
        let value = context.value(path) ?? fallback, settled = field.settled(for: value)
        guard settled.holdsMore else { return put(.setting(field, fallback: fallback), path, depth) }
        put(.opener(settled, value: value, help: field.help), path, depth)
        if context.isOpen(path) { addInside(settled, described: field, at: path, value, depth + 1) }
    }

    /// The one setting of a group. When it holds others they are the group's: a block's cards need no line
    /// called Cards under a heading called Cards.
    mutating func addOnly(_ field: SiteBlockCatalogue.Field, at path: [SiteKey], fallback: CmsJSON?) {
        let value = context.value(path) ?? fallback, settled = field.settled(for: value)
        if settled.holdsMore { addInside(settled, described: field, at: path, value, 0) } else { add(field, at: path, fallback: fallback) }
    }

    /// `described` is the setting as its block describes it, before it was settled for the value it has.
    private mutating func addInside(_ field: SiteBlockCatalogue.Field, described: SiteBlockCatalogue.Field, at path: [SiteKey], _ value: CmsJSON?, _ depth: Int) {
        switch field.kind {
        case .group(let fields): add(fields, at: path, depth: depth)
        case .link: add(Self.link, at: path, depth: depth)
        case .typography(let without): add(Self.typography.filter { !without.contains($0.key) }, at: path, depth: depth)
        case .styledText(let multiline, let without):
            add([.init(key: "text", label: "Text", kind: .text(multiline: multiline, code: false, names: nil))], at: path, depth: depth)
            add(Self.typography.filter { !without.contains($0.key) }, at: path + ["typography"], depth: depth)
        case .list(_, let new):
            let list = SiteItemList(field: field, fields: described.fields, new: new, path: path, items: value?.arrayValue ?? [], context: context)
            for (index, item) in list.items.enumerated() {
                put(.item(list, index), list.place(index), depth)
                // The item's own keys too, so one the others don't have is not hidden.
                if !list.arePicked, context.isOpen(list.place(index)) { add(list.fields(item), at: list.place(index), depth: depth + 1) }
            }
            if list.canAdd { put(.newItem(list), path, depth) }
        case .words:
            let list = SiteWordList(label: field.label, words: value?.arrayValue?.map(\.displayString) ?? [], path: path, value: value, context: context)
            for index in list.words.indices { put(.word(list, index), path, depth) }
            put(.newWord(list), path, depth)
        case .pairs:
            let list = SitePairList(label: field.label, pairs: value?.objectValue ?? [:], path: path, value: value, context: context)
            for key in list.pairs.keys.sorted() { put(.pair(list, key), path, depth) }
            put(.newPair(list), path, depth)
        case .choices(let options): tick(options, field, path, value, depth)
        case .columns(let queryKey): tick(context.columns(of: context.props.string(queryKey)).map { .init(value: $0, label: $0) }, field, path, value, depth)
        default: break
        }
    }

    private mutating func tick(_ options: [SiteBlockCatalogue.Field.Option], _ field: SiteBlockCatalogue.Field, _ path: [SiteKey], _ value: CmsJSON?, _ depth: Int) {
        let list = SiteTickList(label: field.label, chosen: value?.arrayValue?.compactMap(\.stringValue) ?? [], path: path, context: context)
        if options.isEmpty { put(.nothing("Nothing to choose from yet."), path, depth) }
        for option in options { put(.option(list, option), path, depth) }
    }

    private mutating func put(_ kind: SiteLine.Kind, _ path: [SiteKey], _ depth: Int) { all.append(SiteLine(kind, at: path, depth: depth)) }

    private static let link: [SiteBlockCatalogue.Field] = [
        .init(key: "url", label: "Address", kind: .text(multiline: false, code: false, names: nil)),
        .init(key: "label", label: "Words", kind: .text(multiline: false, code: false, names: nil)),
        .init(key: "target", label: "Opens", kind: .choice([.init(value: "_self", label: "Here"), .init(value: "_blank", label: "New tab")], sideBySide: true)),
    ]

    private static let typography: [SiteBlockCatalogue.Field] = [
        .init(key: "size", label: "Size", kind: .size),
        .init(key: "weight", label: "Weight", kind: .number(min: 100, max: 900, step: 100)),
        .init(key: "color", label: "Colour", kind: .colour),
        .init(key: "textAlign", label: "Align", kind: .choice(["left", "center", "right"].map { .init(value: $0, label: $0.capitalized) }, sideBySide: true)),
        .init(key: "textTransform", label: "Capitals", kind: .choice(["none", "uppercase", "lowercase", "capitalize"].map { .init(value: $0, label: $0.capitalized) }, sideBySide: false)),
        .init(key: "lineHeight", label: "Line height", kind: .size),
        .init(key: "letterSpacing", label: "Letter spacing", kind: .size),
        .init(key: "family", label: "Font", kind: .text(multiline: false, code: false, names: nil)),
    ]
}

/// The lines, in a section of the list.
struct SiteLineRows: View {
    let lines: [SiteLine]
    let context: SiteFieldContext

    var body: some View {
        ForEach(lines) { line in SiteLineRow(line: line, context: context).moveDisabled(!line.isItem) }
            .onMove { from, to in
                guard let at = from.first, case .item(let list, let index) = lines[at].kind else { return }
                // Its place among its own, whatever else stands between them.
                list.move([index], to: lines[..<to].filter { if case .item(let other, _) = $0.kind { other.path == list.path } else { false } }.count)
            }
    }
}

/// A line as it is drawn: one view, whatever it holds.
private struct SiteLineRow: View {
    let line: SiteLine
    let context: SiteFieldContext

    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .modifier(SiteSettingLine(depth: line.depth))
            .contextMenu { if let label = ownLabel { usual(label) } }
            .swipeActions(edge: .trailing) {
                if let label = ownLabel { usual(label).tint(.ripul(.accent)) }
                if case .item(let list, let index) = line.kind, list.canRemove { Button("Delete", systemImage: "trash", role: .destructive) { list.remove(index) } }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch line.kind {
        case .setting(let field, let fallback):
            let own = context.value(line.path), value = own ?? fallback
            setting(field.key, help: field.help) {
                SiteFieldControl(field: field.settled(for: value), path: line.path, value: value, isSet: own != nil, context: context)
            }
        case .opener(let field, let value, let help):
            let isOpen = context.isOpen(line.path)
            setting(field.key, help: help) {
                SiteOpener(isOpen: isOpen) { context.toggle(line.path) } label: {
                    SiteSettingName(field.label)
                    Spacer(minLength: 0)
                    if !isOpen, let summary = SiteFieldSummary.of(value) {
                        Text(verbatim: summary).font(.ripul(SiteText.setting)).foregroundStyle(.ripul(.textSecondary)).lineLimit(1)
                    }
                }
            }
        case .item(let list, let index): SiteItemLine(list: list, index: index)
        case .newItem(let list): SiteAddButton(title: "Add \(list.name)", add: list.add)
        case .word(let list, let index):
            HStack(spacing: 8) {
                SiteTextField(placeholder: "Not set", text: Binding(get: { list.words[index] }, set: { list.type($0, at: index) }))
                SiteRemoveButton { list.remove(index) }
            }
        case .newWord(let list): SiteAddButton(title: "Add", add: list.add)
        case .pair(let list, let key):
            HStack(spacing: 8) {
                SiteStackedLine(name: key) { SiteTextField(placeholder: "Not set", text: Binding(get: { list.pairs[key]?.displayString ?? "" }, set: { list.type($0, at: key) })) }
                SiteRemoveButton { list.remove(key) }
            }
        case .newPair(let list): SiteNewPair(list: list)
        case .option(let list, let option):
            let isOn = list.chosen.contains(option.value)
            Button { list.toggle(option.value) } label: {
                HStack {
                    SiteSettingName(option.label)
                    Spacer(minLength: 8)
                    if isOn { Image(systemName: "checkmark").font(.ripul(SiteText.setting, weight: .semibold)).foregroundStyle(.ripul(.accent)) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SitePressed())
            .accessibilityAddTraits(isOn ? .isSelected : [])
        case .nothing(let words): Text(verbatim: words).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textSecondary))
        }
    }

    private func setting<Control: View>(_ key: String, help: String?, @ViewBuilder _ control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            control()
            if let help, !help.isEmpty { SiteHelp(text: help) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Sites.field.\(key)")
    }

    /// The setting's name, when it is set here and can go back to what stands by itself.
    private var ownLabel: String? {
        switch line.kind {
        case .setting(let field, _), .opener(let field, _, _): context.value(line.path) == nil ? nil : field.label
        default: nil
        }
    }

    private func usual(_ label: String) -> some View {
        Button("Set Back to Default", systemImage: "arrow.uturn.backward") { context.set(line.path, to: nil, name: "Reset \(label)") }
    }
}
#endif
