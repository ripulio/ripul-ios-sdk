#if os(iOS)
import SwiftUI
import RipulAgent

/// A setting's name with the control for its kind of value beside it, or under it when that needs the
/// width. Every control is the system's own.
struct SiteFieldControl: View {
    let field: SiteBlockCatalogue.Field
    let path: [SiteKey]
    let value: CmsJSON?
    let isSet: Bool
    let context: SiteFieldContext

    private var text: Binding<String> {
        Binding(get: { value?.displayString ?? "" }, set: { words in
            guard context.differ(words, at: path, usual: isSet ? nil : value) else { return }
            set(words.isEmpty && field.isOptional ? nil : .string(words))
        })
    }

    private func set(_ new: CmsJSON?) { context.set(path, to: new, name: "Change \(field.label)") }

    private func pick(_ new: String) {
        set(new.isEmpty ? nil : .string(new))
        for key in field.resets { context.set(Array(path.dropLast()) + [.key(key)], to: nil, name: "Change \(field.label)") }
    }

    var body: some View {
        switch field.kind {
        case .toggle: Toggle(isOn: Binding(get: { value?.boolValue ?? false }, set: { set(.bool($0)) })) { SiteSettingName(field.label) }
        case .choice(let options, let sideBySide): choice(options, sideBySide: sideBySide)
        case .number(100, 900, 100): weight
        case .number(let min, let max, let step): beside { SiteNumberField(value: value, range: (min ?? -100_000)...(max ?? 100_000), step: step ?? 1, set: set) }
        case .text(let multiline, let code, _):
            if let choices = context.choices(for: field) { popUp(choices.names, none: choices.none) }
            else { words(field.placeholder, isMultiline: multiline, isCode: code) }
        case .size: beside { SiteSizeField(text: text, placeholder: field.placeholder, isSpace: Self.isSpace(field.key)) }
        case .format: words(field.placeholder ?? "#,##0.00")
        case .image: words(field.placeholder ?? "https://")
        case .slot: words(field.placeholder ?? "page.region")
        case .colour: SiteColourField(title: field.label, value: value?.stringValue, isSet: isSet, workspace: context.workspace) { set($0.map(CmsJSON.string)) }
        case .query: popUp(context.names("query"), none: field.emptyLabel ?? "None")
        case .mutation: popUp(context.names("mutation"), none: field.emptyLabel ?? "None")
        case .table: popUp(context.names("table"), none: field.emptyLabel ?? "None")
        case .grid: popUp(context.names("grid"), none: field.emptyLabel ?? "None")
        case .columnDefs: popUp(context.names("columnDefs"), none: field.emptyLabel ?? "Its own")
        case .columnView: popUp(context.names("columnView"), none: field.emptyLabel ?? "Its own")
        case .cardView: popUp(context.names("cardView"), none: field.emptyLabel ?? "Automatic")
        case .column(let queryKey):
            let columns = context.columns(of: context.props.string(queryKey))
            if columns.isEmpty { words("column", isCode: true) } else { popUp(columns.map { ($0, $0) }, none: field.emptyLabel ?? "None") }
        // Several settings, on lines of their own (`SiteLines.addInside`); and `value` is settled before it gets here.
        case .group, .list, .pairs, .words, .typography, .styledText, .choices, .columns, .link, .value: EmptyView()
        }
    }

    private func beside<Control: View>(@ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: 12) {
            SiteSettingName(field.label)
            Spacer(minLength: 0)
            control()
        }
    }

    private func words(_ placeholder: String?, isMultiline: Bool = false, isCode: Bool = false) -> some View {
        SiteTextLine(name: field.label, placeholder: placeholder ?? "Not set", text: text, isMultiline: isMultiline, isCode: isCode)
    }

    private func popUp(_ options: [(value: String, label: String)], none: String?) -> some View {
        SitePopUp(title: field.label, options: options, current: value?.stringValue ?? "", none: none, isSet: isSet, pick: pick)
    }

    @ViewBuilder
    private func choice(_ options: [SiteBlockCatalogue.Field.Option], sideBySide: Bool) -> some View {
        let selection = Binding(get: { value?.stringValue ?? "" }, set: { pick($0) })
        let pictures = options.compactMap { Self.alignments[$0.value] }
        if pictures.count == options.count, options.count > 1 {
            beside {
                Picker("", selection: selection) { ForEach(options) { Image(systemName: Self.alignments[$0.value] ?? "").accessibilityLabel(Text(verbatim: $0.label)).tag($0.value) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: CGFloat(options.count) * 52)
            }
        } else if sideBySide, options.count <= 4, options.map(\.label.count).reduce(0, +) <= 30 {
            VStack(alignment: .leading, spacing: 8) {
                SiteSettingName(field.label)
                Picker("", selection: selection) { ForEach(options) { Text(verbatim: $0.label).tag($0.value) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
            }
        } else {
            popUp(options.map { ($0.value, $0.label) }, none: options.contains { $0.value.isEmpty } ? nil : "Default")
        }
    }

    private static func isSpace(_ key: String) -> Bool {
        let key = key.lowercased()
        return ["padding", "margin", "gap", "radius", "borderwidth", "spacing", "corner"].contains(where: key.contains)
    }

    private static let alignments = ["left": "text.alignleft", "center": "text.aligncenter", "right": "text.alignright", "justify": "text.justify"]

    /// A weight by its name: few people know that 600 is semibold.
    private var weight: some View {
        let words = value?.displayString ?? "", now = ["normal": "400", "bold": "700"][words] ?? words
        return SitePopUp(title: field.label, options: Self.weights, current: now, none: "Default", isSet: isSet) { set(Double($0).map(CmsJSON.number)) }
    }

    private static let weights = [("100", "Thin"), ("200", "Extra light"), ("300", "Light"), ("400", "Regular"), ("500", "Medium"),
                                  ("600", "Semibold"), ("700", "Bold"), ("800", "Extra bold"), ("900", "Black")].map { (value: $0.0, label: $0.1) }
}
/// Text to type: after its name while it is short, and under it when it is long.
private struct SiteTextLine: View {
    let name: String
    let placeholder: String
    @Binding var text: String
    let isMultiline: Bool
    let isCode: Bool
    /// As it was when it came up. A box that moved as its words grew would lose the keyboard.
    @State private var isLong: Bool?

    var body: some View {
        Group {
            if isLong ?? (isMultiline || text.count > 22) {
                SiteStackedLine(name: name) { SiteTextField(placeholder: placeholder, text: $text, isMultiline: isMultiline, isCode: isCode) }
            } else {
                HStack(spacing: 12) {
                    SiteSettingName(name)
                    SiteTextField(placeholder: placeholder, text: $text, isCode: isCode).multilineTextAlignment(.trailing).frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { if isLong == nil { isLong = isMultiline || text.count > 22 } }
    }
}
#endif
