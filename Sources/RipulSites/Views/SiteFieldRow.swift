#if os(iOS)
import SwiftUI
import RipulAgent

/// What the settings of one block read and write, whatever they are.
@MainActor
struct SiteFieldContext {
    let ref: SiteBlockRef
    let workspace: SiteWorkspace
    /// The block's settings with its kind's defaults under them.
    let props: [String: CmsJSON]

    var site: SiteDocument { workspace.editor.document }

    func value(_ path: [SiteKey]) -> CmsJSON? { site.block(ref).flatMap { CmsJSON.object($0)[path] } }

    func set(_ path: [SiteKey], to value: CmsJSON?, name: String) { workspace.editor.set(ref, path, to: value, name: name) }

    /// Names to pick from, for a setting that names another part of the site.
    func names(_ kind: String) -> [(value: String, label: String)] {
        func list(_ key: String) -> [(String, String)] {
            (site.json[key]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { item in
                (item.string("slug") ?? item.string("id")).map { ($0, item.string("name") ?? $0) }
            }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
        }
        switch kind {
        case "query": return list("queries") + list("views")
        case "mutation": return list("mutations")
        case "table": return list("tables")
        case "columnView": return list("columnViews")
        case "cardView": return list("cardViews")
        case "fileStore": return list("fileStores")
        case "pageSlug": return workspace.pages.map { ($0.slug, $0.title) }
        case "grid", "block", "columnDefs":
            var out: [(String, String)] = []
            site.walk(ref.pageId) { _, blocks in
                for block in blocks.compactMap(\.objectValue) {
                    let type = block.string("type") ?? ""
                    guard let slug = block.string("slug"), kind == "block" || (kind == "grid" && type == "agGrid") || (kind == "columnDefs" && type == "columnDefs") else { continue }
                    out.append((slug, SiteDocument.title(block, type: workspace.catalogue[type])))
                }
                return true
            }
            return out
        default: return []
        }
    }

    /// What a written setting may say, where that is a list of names: another part of the site, or a
    /// style, its theme's own after the ones every site has.
    func choices(for field: SiteBlockCatalogue.Field) -> (names: [(value: String, label: String)], none: String)? {
        guard case .text(_, _, let kind) = field.kind else { return nil }
        let (key, everySite): (String, [String])
        switch field.key {
        case "listStyle": (key, everySite) = ("listStyles", ["system", "plain", "cards"])
        case "cardStyle": (key, everySite) = ("cardStyles", ["plain", "elevated", "outlined"])
        case "style" where site.block(ref)?.string("type") == "masthead": (key, everySite) = ("mastheads", ["standard"])
        default:
            guard let kind else { return nil }
            let list = names(kind)
            if list.isEmpty { return nil }
            return (names: list, none: field.emptyLabel ?? "None")
        }
        let own = (site.json.object("theme")?.object(key) ?? [:]).keys.sorted().filter { !everySite.contains($0) }
        return (names: (everySite + own).map { (value: $0, label: SiteFieldShape.words($0)) }, none: "The site's usual")
    }

    /// The columns a query gives, read from the rows a phone has shown.
    func columns(of query: String?) -> [String] { query.map(workspace.columns(of:)) ?? [] }
}

/// One setting: its name, its control, and what it does if that needs saying.
struct SiteFieldRow: View {
    let field: SiteBlockCatalogue.Field
    let path: [SiteKey]
    /// What stands when it isn't set.
    let fallback: CmsJSON?
    let context: SiteFieldContext
    @State private var isOpen = false

    private var own: CmsJSON? { context.value(path) }
    private var value: CmsJSON? { own ?? fallback }
    private var settled: SiteBlockCatalogue.Field { field.settled(for: value) }

    var body: some View {
        let field = settled
        VStack(alignment: .leading, spacing: 5) {
            switch field.kind {
            case .choice(let options, true) where SiteFieldControl.fitsSideBySide(options):
                label(field)
                control(field)
            case .toggle, .choice, .query, .mutation, .table, .grid, .columnDefs, .columnView, .cardView, .column, .colour, .number: beside(field)
            case .text where context.choices(for: field) != nil: beside(field)
            case .group, .list, .pairs, .words, .typography, .styledText, .choices, .columns, .link:
                DisclosureGroup(isExpanded: $isOpen) {
                    if isOpen { control(field).padding(.leading, 10).padding(.top, 6) }
                } label: {
                    HStack {
                        label(field)
                        Spacer(minLength: 8)
                        if let summary = SiteFieldSummary.of(value) {
                            Text(verbatim: summary).font(.ripul(SiteText.small)).foregroundStyle(.ripul(.textTertiary)).lineLimit(1)
                        }
                    }
                }
                .tint(.ripul(.textTertiary))
            default:
                label(field)
                control(field)
            }
            if let help = field.help, !help.isEmpty { SiteHelp(text: help) }
        }
        .contextMenu {
            if own != nil { Button("Set Back to Default", systemImage: "arrow.uturn.backward") { context.set(path, to: nil, name: "Reset \(field.label)") } }
        }
        .accessibilityIdentifier("Sites.field.\(field.key)")
    }

    /// A short control stands beside its name; a long one under it.
    private func beside(_ field: SiteBlockCatalogue.Field) -> some View {
        HStack(alignment: .center, spacing: 10) {
            label(field)
            Spacer(minLength: 8)
            control(field)
        }
    }

    private func control(_ field: SiteBlockCatalogue.Field) -> some View {
        SiteFieldControl(field: field, described: self.field, path: path, value: value, isSet: own != nil, context: context)
    }

    private func label(_ field: SiteBlockCatalogue.Field) -> some View {
        Text(verbatim: field.label)
            .font(.ripul(SiteText.label))
            // A colour and not a style: a style takes the arrow's tint, and all but goes.
            .foregroundStyle(own == nil ? Color.ripul(.textSecondary) : Color.ripul(.text))
            .lineLimit(2)
    }
}

/// What explains a setting: its first lines, and the rest when they are clicked.
private struct SiteHelp: View {
    let text: String
    @State private var isWhole = false

    var body: some View {
        Text(verbatim: text)
            .font(.ripul(SiteText.small))
            .foregroundStyle(.ripul(.textTertiary))
            .lineLimit(isWhole ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
            .onTapGesture { isWhole.toggle() }
    }
}

/// "3 items", "On", a colour's name: a closed setting in a word.
enum SiteFieldSummary {
    static func of(_ value: CmsJSON?) -> String? {
        switch value {
        case .array(let list): list.isEmpty ? "None" : "\(list.count)"
        case .object(let object): object.string("text") ?? object.string("label") ?? (object.isEmpty ? "None" : "Set")
        case .string(let text): text
        default: nil
        }
    }
}

/// The control for a setting's kind of value. Every one is the system's own.
struct SiteFieldControl: View {
    let field: SiteBlockCatalogue.Field
    /// The setting as its block describes it, before it was settled for the value it has.
    let described: SiteBlockCatalogue.Field
    let path: [SiteKey]
    let value: CmsJSON?
    let isSet: Bool
    let context: SiteFieldContext

    private var text: Binding<String> {
        Binding(get: { value?.displayString ?? "" },
                set: { context.set(path, to: $0.isEmpty && field.isOptional ? nil : .string($0), name: "Change \(field.label)") })
    }

    private func pick(_ new: String) {
        context.set(path, to: new.isEmpty ? nil : .string(new), name: "Change \(field.label)")
        for key in field.resets { context.set(Array(path.dropLast()) + [.key(key)], to: nil, name: "Change \(field.label)") }
    }

    var body: some View {
        switch field.kind {
        case .toggle:
            Toggle("", isOn: Binding(get: { value?.boolValue ?? false }, set: { context.set(path, to: .bool($0), name: "Change \(field.label)") }))
                .labelsHidden()
        case .choice(let options, let sideBySide): choice(options, sideBySide: sideBySide)
        case .number(let min, let max, let step): SiteNumberField(value: value, range: (min ?? -100_000)...(max ?? 100_000), step: step ?? 1) { context.set(path, to: $0, name: "Change \(field.label)") }
        case .text(let multiline, let code, _):
            if let choices = context.choices(for: field) { picker(choices.names, none: choices.none) }
            else { SiteTextField(placeholder: field.placeholder, text: text, isMultiline: multiline, isCode: code) }
        case .size: SiteSizeField(text: text, placeholder: field.placeholder)
        case .format, .image: SiteTextField(placeholder: field.placeholder ?? (field.kind == .image ? "https://" : "#,##0.00"), text: text)
        case .slot: SiteTextField(placeholder: field.placeholder ?? "page.region", text: text)
        case .colour: SiteColourField(value: value?.stringValue, workspace: context.workspace) { context.set(path, to: $0.map(CmsJSON.string), name: "Change \(field.label)") }
        case .query: picker(context.names("query"), none: field.emptyLabel ?? "None")
        case .mutation: picker(context.names("mutation"), none: field.emptyLabel ?? "None")
        case .table: picker(context.names("table"), none: field.emptyLabel ?? "None")
        case .grid: picker(context.names("grid"), none: field.emptyLabel ?? "None")
        case .columnDefs: picker(context.names("columnDefs"), none: field.emptyLabel ?? "Its own")
        case .columnView: picker(context.names("columnView"), none: field.emptyLabel ?? "Its own")
        case .cardView: picker(context.names("cardView"), none: field.emptyLabel ?? "Automatic")
        case .column(let queryKey): column(queryKey)
        case .columns(let queryKey): several(context.columns(of: context.props.string(queryKey)).map { .init(value: $0, label: $0) })
        case .choices(let options): several(options)
        case .link: SiteFieldGroup(fields: Self.linkFields, path: path, context: context)
        case .typography(let without): SiteFieldGroup(fields: Self.typographyFields.filter { !without.contains($0.key) }, path: path, context: context)
        case .styledText(let multiline, let without):
            SiteFieldGroup(fields: [.init(key: "text", label: "Text", kind: .text(multiline: multiline, code: false, names: nil))], path: path, context: context)
            SiteFieldGroup(fields: Self.typographyFields.filter { !without.contains($0.key) }, path: path + ["typography"], context: context)
        case .group(let fields): SiteFieldGroup(fields: fields, path: path, context: context)
        case .list(_, let new): SiteItemList(field: field, fields: described.fields, new: new, path: path, items: value?.arrayValue ?? [], context: context)
        case .words: SiteWordList(words: value?.arrayValue?.map(\.displayString) ?? []) { context.set(path, to: .array($0.map(CmsJSON.string)), name: "Change \(field.label)") }
        case .pairs: SitePairList(pairs: value?.objectValue ?? [:]) { context.set(path, to: .object($0), name: "Change \(field.label)") }
        case .value: EmptyView()  // settled before it gets here
        }
    }

    static func fitsSideBySide(_ options: [SiteBlockCatalogue.Field.Option]) -> Bool {
        options.count <= 4 && options.map(\.label.count).reduce(0, +) <= 30
    }

    @ViewBuilder
    private func choice(_ options: [SiteBlockCatalogue.Field.Option], sideBySide: Bool) -> some View {
        let selection = Binding(get: { value?.stringValue ?? "" }, set: { pick($0) })
        if sideBySide, Self.fitsSideBySide(options) {
            Picker("", selection: selection) { ForEach(options) { Text(verbatim: $0.label).tag($0.value) } }
                .pickerStyle(.segmented)
                .labelsHidden()
        } else {
            picker(options.map { ($0.value, $0.label) }, none: options.contains { $0.value.isEmpty } ? nil : "Default")
        }
    }

    private func picker(_ options: [(value: String, label: String)], none: String?) -> some View {
        SitePopUp(options: options, current: value?.stringValue ?? "", none: none, pick: pick)
    }

    @ViewBuilder
    private func column(_ queryKey: String) -> some View {
        let columns = context.columns(of: context.props.string(queryKey))
        if columns.isEmpty { SiteTextField(placeholder: "column", text: text).frame(maxWidth: 160) }
        else { picker(columns.map { ($0, $0) }, none: field.emptyLabel ?? "None") }
    }

    private func several(_ options: [SiteBlockCatalogue.Field.Option]) -> some View {
        let chosen = value?.arrayValue?.compactMap(\.stringValue) ?? []
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(options) { option in
                Toggle(isOn: Binding(get: { chosen.contains(option.value) }, set: { on in
                    let next = on ? chosen + [option.value] : chosen.filter { $0 != option.value }
                    context.set(path, to: .array(next.map(CmsJSON.string)), name: "Change \(field.label)")
                })) { Text(verbatim: option.label).font(.ripul(SiteText.label)) }
            }
        }
    }

    static let linkFields: [SiteBlockCatalogue.Field] = [
        .init(key: "url", label: "Address", kind: .text(multiline: false, code: false, names: nil)),
        .init(key: "label", label: "Words", kind: .text(multiline: false, code: false, names: nil)),
        .init(key: "target", label: "Opens", kind: .choice([.init(value: "_self", label: "Here"), .init(value: "_blank", label: "New tab")], sideBySide: true)),
    ]

    static let typographyFields: [SiteBlockCatalogue.Field] = [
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

/// Settings that sit inside another.
struct SiteFieldGroup: View {
    let fields: [SiteBlockCatalogue.Field]
    let path: [SiteKey]
    let context: SiteFieldContext

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(fields) { SiteFieldRow(field: $0, path: path + [.key($0.key)], fallback: nil, context: context) }
        }
        .padding(.bottom, 4)
    }
}
#endif
