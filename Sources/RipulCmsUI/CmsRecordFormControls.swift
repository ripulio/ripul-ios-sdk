import SwiftUI

// MARK: - Generic Reusable Native Form Controls for CMS Record Forms

/// A single selection or a row of independent toggles. At accessibility
/// sizes the full labels replace initials. The values stay in the form draft.
struct CmsCircleChoices: View {
    struct Item: Identifiable {
        let id: String
        let label: String
        let selected: Bool
        let select: () -> Void
    }

    let theme: CmsPortalTheme
    let items: [Item]
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Side by side they go from edge to edge, as what stands over and under them does.
    var body: some View {
        if typeSize.isAccessibilitySize || items.count > 7 {
            VStack(spacing: 4) { ForEach(items) { circle($0, expanded: true) } }
        } else {
            HStack(spacing: 0) {
                ForEach(items) { item in
                    if item.id != items.first?.id { Spacer(minLength: 2) }
                    circle(item, expanded: false)
                }
            }
        }
    }

    private func circle(_ item: Item, expanded: Bool) -> some View {
        Button(action: item.select) {
            Text(expanded ? item.label : String(item.label.prefix(1)))
                .font(theme.font(.body, weight: .semibold))
                .foregroundStyle(item.selected ? Color.white : theme.textPrimary)
                .frame(minWidth: expanded ? nil : 36, minHeight: 36)
                .padding(.horizontal, expanded ? 12 : 0)
                .background(item.selected ? theme.formSelected(theme.accent) : theme.surfaceMuted, in: Capsule())
                .frame(maxWidth: expanded ? .infinity : nil, minHeight: 44)
                // A finger has some of the room between two as well.
                .contentShape(Rectangle().inset(by: expanded ? 0 : -5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(item.selected ? .isSelected : [])
        .cmsFormBox(item.id)
    }
}

/// A text some of whose lines are somebody else's (`keptLines`), apart from the person's own words.
enum CmsKeptLines {
    /// Those a record came with. One the person begins that way themselves is their own.
    static func found(in text: String, beginning: String?) -> [String] {
        guard let beginning, !beginning.isEmpty else { return [] }
        return text.components(separatedBy: "\n").filter { $0.hasPrefix(beginning) }
    }
    static func own(_ text: String, without kept: [String]) -> String {
        kept.isEmpty ? text : text.components(separatedBy: "\n").filter { !kept.contains($0) }.joined(separator: "\n")
    }
    static func text(_ kept: [String], own: String) -> String { (kept + (own.isEmpty ? [] : [own])).joined(separator: "\n") }
}

/// A longer text, with the lines that are somebody else's over the field and the person's own in it.
struct CmsKeptLinesField: View {
    let input: CmsActionInputDef
    let theme: CmsPortalTheme
    /// The text as the record came.
    let before: String
    var isOnFill = false
    @Binding var text: String

    var body: some View {
        let kept = CmsKeptLines.found(in: before, beginning: input.keptLines)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(kept.indices, id: \.self) { index in
                Text(kept[index]).foregroundStyle(theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            CmsGrowingField(input: input, theme: theme, isOnFill: isOnFill, text: kept.isEmpty ? $text :
                Binding(get: { CmsKeptLines.own(text, without: kept) }, set: { text = CmsKeptLines.text(kept, own: $0) }))
        }
        .padding(.vertical, kept.isEmpty ? 0 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Why most of a form can't be changed (`readOnly.note` of one drawn whole), beside a padlock. Nothing without words.
struct CmsFormLockNote: View {
    let note: String?
    let theme: CmsPortalTheme

    var body: some View {
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "lock.fill").accessibilityHidden(true)
                Text(note).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .font(theme.lettered(.formSmallPrint, theme.font(.subheadline))).foregroundStyle(theme.formSmallPrint(theme.textSecondary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .cmsInspectorID("Cms.recordForm.lockNote")
        }
    }
}

/// Text that grows with its lines. Its return key starts a new one, so the keyboard has a Done of its own.
struct CmsGrowingField: View {
    let input: CmsActionInputDef
    let theme: CmsPortalTheme
    /// In a box of a colour, on which the system's own words for an empty field can hardly be read.
    var isOnFill = false
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        let words = input.placeholder ?? input.displayLabel
        TextField(words, text: $text, prompt: isOnFill ? Text(verbatim: words).foregroundStyle(theme.formHint(theme.textSecondary)) : theme.formPrompt(words), axis: .vertical)
            .foregroundStyle(theme.textPrimary)
            .lineLimit(1...8)
            .focused($focused)
            .accessibilityLabel(input.displayLabel)
            #if os(iOS)
            .keyboardDoneButton(when: focused) { focused = false }
            #endif
    }
}

/// An icon on a colour of its own, or an empty frame while no colour is chosen.
struct CmsIconTile: View {
    let icon: String?
    let fill: Color?
    let theme: CmsPortalTheme
    var size: CGFloat = 30

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        shape.fill(fill ?? .clear)
            .overlay {
                if fill == nil { shape.stroke(theme.divider) }
                if let symbol = icon.map({ CmsNavIcon.symbol(for: $0) ?? $0 }), !symbol.isEmpty {
                    Image(systemName: symbol).resizable().scaledToFit()
                        .foregroundStyle(fill == nil ? theme.textSecondary : .white) // theme-exempt: on a colour that is data
                        .padding(size * 0.24)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The name over a field that has a raised card to itself.
struct CmsRaisedLabel: View {
    let input: CmsActionInputDef
    let theme: CmsPortalTheme

    var body: some View {
        Text(input.displayLabel).font(theme.lettered(.formLabel, theme.font(size: 14, weight: .medium)))
            .foregroundStyle(input.labelColor.flatMap(CmsPaletteRole.init(rawValue:)).map(theme.color(role:)) ?? theme.formLabel(theme.textPrimary))
    }
}

/// `choiceStyle: "iconGrid"` and `"colorGrid"`: every choice in sight at once, eight to a line, as its icon or its colour. Choices
/// with pictures of their own (the query's `imageColumn`) are larger, six to a line, and a long list of them starts folded.
/// With `look: "tiles"` they are as large as an app's own icons: each icon on a tile, a colour with a tick on it, as many to a line as there is
/// room for. Those that say which heading they belong under (`group`) stand under it, and a great many of them have a search over them.
struct CmsChoiceGrid: View {
    let runtime: CmsRuntime
    /// The form's: a raised card letters its fields' names in its own way.
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    let options: [CmsFormChoice]
    var picture: CmsColumnPresentation? = nil
    @Binding var selection: String
    let disabled: Bool
    /// What another input of the form holds as the icon's colour (`tile.color`): the chosen icon's tile is in it, as the thing itself will be.
    var chosenColour: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var unfolded = false
    @State private var sought = ""
    @State private var choosing = false
    @FocusState private var searching: Bool
    @ScaledMetric(relativeTo: .body) private var tileSide: CGFloat = 56

    private var pictures: Bool { input.choiceStyle == "iconGrid" && picture != nil }
    private var tiles: Bool { input.look == "tiles" && !pictures }
    /// More than anybody takes in at a glance.
    static let searchedFrom = 48

    /// The choices under their headings, each where it is first met; those with none come first. A search finds one by its name, and all of a
    /// heading's by the heading's.
    static func headed(_ options: [CmsFormChoice], sought: String = "") -> [(heading: String?, options: [CmsFormChoice])] {
        let words = sought.trimmingCharacters(in: .whitespacesAndNewlines)
        var order: [String] = [], under: [String: [CmsFormChoice]] = [:]
        for option in options where words.isEmpty || [option.label, option.group ?? ""].contains(where: { $0.localizedCaseInsensitiveContains(words) }) {
            let heading = option.group ?? ""
            if under[heading] == nil { order.append(heading) }
            under[heading, default: []].append(option)
        }
        return (order.filter(\.isEmpty) + order.filter { !$0.isEmpty }).map { ($0.isEmpty ? nil : $0, under[$0] ?? []) }
    }
    private var across: Int { typeSize.isAccessibilitySize ? (pictures ? 4 : 5) : (pictures ? 6 : 8) }

    /// Three lines of a list that has more than four, with the chosen one among them wherever it is.
    static func folded(_ options: [CmsFormChoice], across: Int, chosen: String) -> [CmsFormChoice] {
        guard options.count > across * 4 else { return options }
        let first = Array(options.prefix(across * 3))
        guard let one = options.first(where: { $0.value == chosen }), !first.contains(where: { $0.value == chosen }) else { return first }
        return first.dropLast() + [one]
    }

    var body: some View {
        if input.look == "picture" { square } else if tiles { tiled.disabled(disabled) } else { lines }
    }

    /// The chosen one by itself on a square, or a plus while there is none (`look: "picture"`): it stands beside what it is a picture of. A tap
    /// brings up all there are to choose from.
    private var square: some View {
        let chosen = options.first { $0.value == selection }
        return Button { choosing = true } label: {
            Group {
                if let chosen { filled(chosen) } else {
                    Image(systemName: "plus.circle").font(.system(size: tileSide * 0.46, weight: .light)).foregroundStyle(theme.textSecondary)
                }
            }
            .frame(width: tileSide, height: tileSide)
            .background(theme.divider)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)) // scroll-ok: one small picture
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(input.displayLabel)
        .accessibilityValue(chosen?.label ?? "None")
        .cmsInspectorID("Cms.recordForm.picture")
        .cmsSheet(isPresented: $choosing) { all }
    }

    @ViewBuilder
    private func filled(_ option: CmsFormChoice) -> some View {
        if let candidates = pictures ? picture?.pictureCandidates(option.row) : nil, !candidates.isEmpty {
            CmsColumnPicture(candidates: candidates, size: tileSide, cornerRadius: 0)
        } else {
            let icon = option.icon ?? option.value
            Image(systemName: CmsNavIcon.symbol(for: icon) ?? icon).font(.system(size: tileSide * 0.42, weight: .medium))
                .foregroundStyle(theme.primaryContrast)
                .frame(width: tileSide, height: tileSide)
                .background(runtime.color(chosenColour) ?? theme.formSelected(theme.accent))
        }
    }

    /// Everything there is to choose from, under what the field says to do.
    private var all: some View {
        CmsTitledSheet(title: input.placeholder ?? input.displayLabel, theme: theme, close: { choosing = false }) { grid(options) }
            .onChange(of: selection) { _, _ in choosing = false }
    }

    private var tiled: some View {
        let parts = Self.headed(options, sought: sought)
        return VStack(alignment: .leading, spacing: 18) {
            if options.count > Self.searchedFrom {
                VStack(alignment: .leading, spacing: 10) {
                    heading(input.displayLabel)
                    #if os(iOS)
                    CmsFormSearchField(theme: theme, text: $sought, focus: $searching, id: "Cms.recordForm.grid.search")
                    #endif
                }
            }
            ForEach(parts.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 10) {
                    if let words = parts[i].heading ?? (options.count > Self.searchedFrom ? nil : input.displayLabel) { heading(words) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: input.choiceStyle == "iconGrid" ? tileSide : 40), spacing: 12)], spacing: 12) {
                        ForEach(parts[i].options) { tile($0) }
                    }
                }
            }
            if parts.isEmpty {
                Text("Nothing is called “\(sought)”.").font(theme.words(.subheadline)).foregroundStyle(theme.textSecondary)
            }
        }
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(theme.font(size: 15, weight: .semibold, relativeTo: .subheadline)).foregroundStyle(theme.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func tile(_ option: CmsFormChoice) -> some View {
        let chosen = option.value == selection, own = runtime.color(chosenColour)
        return Button { selection = option.value } label: {
            if input.choiceStyle == "iconGrid" {
                let icon = option.icon ?? option.value
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(chosen ? own ?? theme.formSelected(theme.accent) : theme.surfaceMuted)
                    .frame(height: tileSide)
                    .overlay {
                        Image(systemName: CmsNavIcon.symbol(for: icon) ?? icon).font(.system(size: tileSide * 0.4, weight: .medium))
                            .foregroundStyle(!chosen ? theme.ink : own == nil ? theme.primaryContrast : .white) // theme-exempt: on a colour that is data
                            .accessibilityHidden(true)
                    }
            } else {
                Circle().fill(runtime.color(option.color ?? option.value) ?? theme.surfaceMuted)
                    .frame(height: 40)
                    .overlay {
                        if chosen {
                            Circle().stroke(theme.ink, lineWidth: 3)
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white) // theme-exempt: on a colour that is data
                                .accessibilityHidden(true)
                        }
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .cmsInspectorID("Cms.recordForm.grid." + option.value)
    }

    private var lines: some View {
        let shown = pictures && !unfolded ? Self.folded(options, across: across, chosen: selection) : options
        return VStack(alignment: .leading, spacing: 12) {
            CmsRaisedLabel(input: input, theme: theme)
            grid(shown)
            if shown.count < options.count {
                Button("Show all") { withAnimation { unfolded = true } }
                    .font(theme.font(size: 15, weight: .medium)).foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .buttonStyle(.plain)
                    .cmsInspectorID("Cms.recordForm.grid.all")
            }
        }
        .disabled(disabled)
    }

    private func grid(_ shown: [CmsFormChoice]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: across), spacing: 8) {
            ForEach(shown) { option in
                let chosen = option.value == selection
                // A picture can be taken away again where none is needed.
                Button { selection = chosen && pictures && !input.isRequired ? "" : option.value } label: {
                    face(option, chosen: chosen).frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .cmsInspectorID("Cms.recordForm.grid." + option.value)
            }
        }
    }

    @ViewBuilder
    private func face(_ option: CmsFormChoice, chosen: Bool) -> some View {
        if let candidates = pictures ? picture?.pictureCandidates(option.row) : nil, !candidates.isEmpty {
            let tile = RoundedRectangle(cornerRadius: 10)
            CmsColumnPicture(candidates: candidates, size: 30, cornerRadius: 4)
                .frame(width: 44, height: 44)
                .background(chosen ? theme.formSelected(theme.accent).opacity(0.14) : theme.surfaceMuted, in: tile)
                .overlay { tile.strokeBorder(chosen ? theme.formSelected(theme.accent) : .clear, lineWidth: 2) }
        } else if input.choiceStyle == "iconGrid" {
            let icon = option.icon ?? option.value
            Image(systemName: CmsNavIcon.symbol(for: icon) ?? icon)
                .resizable().scaledToFit().frame(width: 20, height: 20)
                .accessibilityHidden(true) // a tick would say it is chosen
                .foregroundStyle(chosen ? theme.primaryContrast : theme.textPrimary)
                .frame(width: 39, height: 39)
                .background(chosen ? theme.formSelected(theme.accent) : .clear, in: Circle())
        } else {
            Circle().fill(runtime.color(option.color ?? option.value) ?? theme.surfaceMuted)
                .overlay { Circle().stroke(theme.divider, lineWidth: 0.5) }
                .frame(width: 28, height: 28)
                .padding(4)
                .overlay { Circle().stroke(chosen ? theme.formSelected(theme.accent) : .clear, lineWidth: 2.5) }
        }
    }
}

/// Compact number entry with an optional menu or row of direct shortcuts.
/// Selecting a shortcut changes the same text binding as typing a number.
struct CmsInlineNumber: View {
    let theme: CmsPortalTheme
    let input: CmsActionInputDef
    let placeholder: String
    var prefix: String? = nil
    var suffix: String? = nil
    let suggestions: [String]
    @Binding var text: String
    /// The input `toggle` flips, when it names one. The suggested values belong to its off side.
    var toggled: Binding<Bool>? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let inline = input.look == "inlineValue"
        let menu = input.suggestionStyle == "menu" && !suggestions.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            if input.suggestionStyle == "buttons", !suggestions.isEmpty {
                let layout = typeSize.isAccessibilitySize || suggestions.count > 4
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    ForEach(suggestions, id: \.self) { value in
                        let selected = toggled?.wrappedValue != true && text.replacingOccurrences(of: ",", with: ".") == value
                        Button {
                            if toggled?.wrappedValue == true { toggled?.wrappedValue = false }
                            text = value
                        } label: {
                            Text(input.suggestionLabels?[value] ?? value)
                                .font(theme.font(size: 15, weight: .semibold))
                                .foregroundStyle(selected ? Color.white : theme.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selected ? theme.formSelected(theme.accent) : theme.surfaceMuted,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if inline {
                    CmsNameBeside(theme: theme, name: input.displayLabel, usual: theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    if let prefix { Text(prefix).font(theme.font(size: 17, weight: .regular)).foregroundStyle(theme.textSecondary) }
                    TextField(placeholder, text: $text, prompt: theme.formPrompt(placeholder))
                        .font(theme.font(size: 17, weight: inline ? .regular : .medium))
                        .multilineTextAlignment(inline ? .trailing : .leading)
                        .foregroundStyle(theme.textPrimary)
                        .tint(theme.accent)
                        .accessibilityLabel(input.displayLabel)
                        .frame(minWidth: 52)
                        #if os(iOS)
                        .numberPad(input.type == "integer" ? .numberPad : .decimalPad)
                        .cmsAmount(input.validation?.format, text: $text)
                        #endif
                    if let suffix { Text(suffix).font(theme.font(size: 17, weight: .regular)).foregroundStyle(theme.textSecondary) }
                    if let toggled, let words = input.toggle?.label { toggleButton(words, on: toggled) }
                    if menu {
                        RipulMenu {
                            ForEach(suggestions, id: \.self) { value in
                                Button(input.suggestionLabels?[value] ?? value) { text = value }
                            }
                        } label: {
                            Image(systemName: "chevron.down.circle.fill")
                                .font(.title3).foregroundStyle(theme.accent)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(input.suggestionsTitle ?? input.displayLabel)
                    }
                }
            }
            .frame(minHeight: menu ? 44 : 30)
        }
    }

    private func toggleButton(_ words: String, on: Binding<Bool>) -> some View {
        Button {
            on.wrappedValue.toggle()
            text = ""
        } label: {
            Text(words)
                .font(theme.font(size: 13, weight: .semibold))
                .foregroundStyle(on.wrappedValue ? Color.white : theme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(on.wrappedValue ? theme.formSelected(theme.accent) : theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 8))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The larger touch target must not make the row any taller.
        .padding(.vertical, -7)
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
        .cmsInspectorID("Cms.recordForm.toggle")
    }
}

/// 1-tap equal-width tinted pill selector (`choiceStyle: "segmented"`).
/// Designed for compact 2–4 option choice sets (e.g. kind, billing cycle, priority).
/// `look: "pill"` draws them as capsules and `look: "outline"` in one thin line, each under the field's name with what its choices mean behind an "i".
struct CmsSegmentedChoicePicker: View {
    let theme: CmsPortalTheme
    let label: String
    let options: [CmsFormChoice]
    @Binding var selection: String
    var disabled: Bool = false
    var pill = false
    var outline = false
    @State private var showHelp = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if pill || outline {
            let help = options.compactMap { choice in
                choice.description.map { choice.label + "\n" + $0 }
            }.joined(separator: "\n\n")
            HStack(spacing: 6) {
                Text(label).cmsLettered(theme, .formLabel).foregroundStyle(theme.formLabel(theme.textSecondary))
                if !help.isEmpty {
                    Button { showHelp = true } label: {
                        Image(systemName: "info.circle").foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("About \(label)")
                    .ripulAlert(label, isPresented: $showHelp) {
                        Button("OK", role: .cancel) {}
                    } message: { Text(help) }
                }
            }
        }
        if outline {
            CmsSegmentedOutline(theme: theme, options: options.map { .init(value: $0.value, label: $0.label, symbol: CmsNavIcon.symbol(for: $0.icon)) },
                                selection: $selection, disabled: disabled, chosen: theme.formSelected(theme.accent), other: theme.textPrimary, size: 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
                .cmsInspectorID("Cms.recordForm.segmented")
        } else {
            boxes
        }
    }

    private var boxes: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            ForEach(options) { option in
                let selected = selection == option.value
                let tint = theme.resolve(option.color) ?? (pill ? theme.formSelected(theme.accent) : theme.primary)
                let symbol = CmsNavIcon.symbol(for: option.icon)
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: 5) {
                        if let symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 12, weight: .semibold))
                        } else if option.dot == true, let dotColor = theme.resolve(option.color) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 7, height: 7)
                        }
                        Text(option.label)
                            .font(theme.font(size: 12, weight: selected ? .semibold : .medium))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .frame(minHeight: pill ? 48 : 44)
                    .background {
                        if pill {
                            Capsule().fill(selected ? tint : Color.clear)
                        } else {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? tint.opacity(0.16) : theme.surfaceMuted)
                        }
                    }
                    .overlay {
                        if selected && !pill {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(tint.opacity(0.45), lineWidth: 1)
                        }
                    }
                    .foregroundStyle(pill ? (selected ? Color.white : theme.textPrimary) : (selected ? tint : theme.textSecondary))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .cmsInspectorID("Cms.recordForm.segmented")
    }
}

/// The system's segmented control (`choiceStyle: "segmented"` with `look: "system"`), in the site's typeface,
/// which SwiftUI's own picker can't take. A site with no typeface keeps SwiftUI's.
struct CmsSystemSegments: View {
    let theme: CmsPortalTheme
    let label: String
    let options: [CmsFormChoice]
    @Binding var selection: String

    var body: some View {
        #if os(iOS)
        if let font = theme.uiFont(size: 14, weight: .semibold) {
            Segments(label: label, options: options, font: font, selection: $selection)
        } else {
            picker
        }
        #else
        picker
        #endif
    }

    private var picker: some View {
        Picker(label, selection: $selection) {
            ForEach(options) { Text($0.label).tag($0.value) }
        }
        .labelsHidden().pickerStyle(.segmented)
    }

    #if os(iOS)
    private struct Segments: UIViewRepresentable {
        let label: String
        let options: [CmsFormChoice]
        let font: UIFont
        @Binding var selection: String

        final class Target: NSObject {
            var choose: (Int) -> Void = { _ in }
            @objc func changed(_ control: UISegmentedControl) { choose(control.selectedSegmentIndex) }
        }

        func makeCoordinator() -> Target { Target() }

        func makeUIView(context: Context) -> UISegmentedControl {
            let control = UISegmentedControl()
            for state: UIControl.State in [.normal, .selected] {
                control.setTitleTextAttributes([.font: font], for: state)
            }
            control.addTarget(context.coordinator, action: #selector(Target.changed), for: .valueChanged)
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return control
        }

        func updateUIView(_ control: UISegmentedControl, context: Context) {
            context.coordinator.choose = { index in
                if options.indices.contains(index) { selection = options[index].value }
            }
            let shown = (0..<control.numberOfSegments).map { control.titleForSegment(at: $0) ?? "" }
            if shown != options.map(\.label) {
                control.removeAllSegments()
                for (index, option) in options.enumerated() {
                    control.insertSegment(withTitle: option.label, at: index, animated: false)
                }
            }
            let chosen = options.firstIndex { $0.value == selection } ?? UISegmentedControl.noSegment
            if control.selectedSegmentIndex != chosen { control.selectedSegmentIndex = chosen }
            control.accessibilityLabel = label
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
            let own = uiView.intrinsicContentSize
            return CGSize(width: proposal.width ?? own.width, height: own.height)
        }
    }
    #endif
}

/// Compact native property tile label used for choice pickers in rows or `look: "tile"`.
/// Shows explicit top field label, optional coloured dot or SF Symbol icon, tinted selected value,
/// and menu chevron on a recessed surface well.
struct CmsPropertyTileLabel: View {
    let theme: CmsPortalTheme
    let title: String
    let value: String
    var icon: String? = nil
    var dotColor: Color? = nil
    var tint: Color? = nil
    var isPlaceholder: Bool = false
    var isLoading: Bool = false

    private var tertiaryInk: Color { theme.textSecondary.opacity(0.75) }
    private var resolvedTint: Color { tint ?? theme.textPrimary }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(theme.lettered(.formLabel, theme.font(size: 11, weight: .semibold)))
                .foregroundStyle(theme.formLabel(tertiaryInk))
                .lineLimit(1)

            HStack(spacing: 6) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isPlaceholder ? tertiaryInk : resolvedTint)
                }
                Text(value)
                    .font(theme.font(size: 15, weight: isPlaceholder ? .regular : .semibold))
                    .foregroundStyle(isPlaceholder ? theme.formHint(theme.textSecondary) : resolvedTint)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tertiaryInk)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// Interactive property tile for static (`options`) and query-backed (`optionsQuery`) choice inputs.
/// Uses `RipulMenu` by default, or pushes `CmsChoiceListScreen` when `searchable`, `choiceStyle == "list"`,
/// or `optionsQuery.create != nil`.
struct CmsPropertyTileChoice: View {
    @ObservedObject var runtime: CmsRuntime
    let input: CmsActionInputDef
    let label: String
    @Binding var selection: String
    let formValues: [String: CmsJSON]
    let labelFor: (String) -> String
    var fill: (String) -> String = { _ in "" }
    var disabled: Bool = false

    @State private var added: CmsFormChoice?

    private var emptyChoiceLabel: String {
        if let custom = input.optionsQuery?.emptyChoice?.label, !custom.isEmpty { return custom }
        return input.isRequired ? "Choose" : "None"
    }

    var body: some View {
        Group {
            if let query = input.optionsQuery {
                switch CmsFormSteps.optionsParams(query.params, values: formValues) {
                case .waiting(let on):
                    CmsPropertyTileLabel(
                        theme: runtime.theme,
                        title: label,
                        value: "Choose \(on.map(labelFor).joined(separator: ", "))",
                        icon: CmsNavIcon.symbol(for: input.icon),
                        isPlaceholder: true
                    )
                case .ready(let params):
                    if (query.params ?? [:]).isEmpty {
                        queryTile(state: runtime.state(for: query.querySlug), query: query, params: params)
                    } else {
                        queryTile(state: runtime.optionList(query.querySlug, params: params), query: query, params: params)
                            .task(id: String(runtime.optionListGeneration) + ":" + CmsRuntime.optionListKey(query.querySlug, params: params)) {
                                runtime.ensureOptionList(query.querySlug, params: params)
                            }
                    }
                }
            } else {
                let options = (CmsActionForm.resolvedRules(input, formValues).options?.choices ?? []).map {
                    CmsFormChoice(
                        value: $0.value,
                        label: $0.label ?? $0.value,
                        description: $0.description,
                        row: [:],
                        icon: $0.icon,
                        color: $0.color,
                        dot: $0.dot
                    )
                }
                choiceTrigger(options: options, picture: nil, query: nil, params: [:], loading: false)
            }
        }
        .cmsInspectorID("Cms.recordForm.propertyTile")
    }

    @ViewBuilder
    private func queryTile(state: CmsRuntime.QueryState, query: CmsActionOptionsQuery, params: [String: CmsJSON]) -> some View {
        switch state {
        case .ok(let result):
            var options = runtime.marked(CmsActionForm.options(from: result.rows, query: query).map { choice in
                let row = result.rows.first { $0[query.valueColumn].map { CmsCards.text($0) } == choice.value } ?? [:]
                return CmsFormChoice(value: choice.value, label: choice.label, description: query.describe(row), row: row)
            }, of: input)
            let _ = {
                if let added, !options.contains(where: { $0.value == added.value }) { options.append(added) }
            }()
            let picture: CmsColumnPresentation? = {
                guard let imageColumn = query.imageColumn ?? input.imageColumn, !imageColumn.isEmpty else { return nil }
                let chain = (query.image ?? input.image)?.objectValue?["chain"] ?? .array([])
                return CmsColumnPresentation(key: imageColumn, json: ["image": .object(["chain": chain])])
            }()
            choiceTrigger(options: options, picture: picture, query: query, params: params, loading: false)
        case .error:
            Button {
                if (query.params ?? [:]).isEmpty {
                    runtime.invalidate(query.querySlug)
                } else {
                    runtime.ensureOptionList(query.querySlug, params: params, reload: true)
                }
            } label: {
                CmsPropertyTileLabel(
                    theme: runtime.theme,
                    title: label,
                    value: selection.isEmpty ? "Retry" : selection,
                    icon: CmsNavIcon.symbol(for: input.icon),
                    tint: runtime.theme.formError(runtime.theme.error),
                    isPlaceholder: selection.isEmpty
                )
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        default:
            CmsPropertyTileLabel(
                theme: runtime.theme,
                title: label,
                value: selection.isEmpty ? emptyChoiceLabel : selection,
                icon: CmsNavIcon.symbol(for: input.icon),
                isPlaceholder: selection.isEmpty,
                isLoading: true
            )
        }
    }

    @ViewBuilder
    private func choiceTrigger(options: [CmsFormChoice], picture: CmsColumnPresentation?,
                               query: CmsActionOptionsQuery?, params: [String: CmsJSON], loading: Bool) -> some View {
        let selected = options.first { $0.value == selection }
        let isPlaceholder = selection.isEmpty
        let displayValue = selected?.label ?? (isPlaceholder ? emptyChoiceLabel : selection)
        let resolvedColor = selected.flatMap { runtime.theme.resolve($0.color) }
        let resolvedSymbol = CmsNavIcon.symbol(for: selected?.icon) ?? CmsNavIcon.symbol(for: input.icon)
        let showDot = !isPlaceholder && resolvedColor != nil && (selected?.dot == true || resolvedSymbol == nil)
        let tint: Color = {
            if isPlaceholder { return runtime.theme.formHint(runtime.theme.textSecondary) }
            if let resolvedColor { return resolvedColor }
            if input.optionsQuery != nil && resolvedSymbol != nil { return runtime.theme.info }
            return runtime.theme.textPrimary
        }()
        let tileLabel = CmsPropertyTileLabel(
            theme: runtime.theme,
            title: label,
            value: displayValue,
            icon: showDot ? nil : resolvedSymbol,
            dotColor: showDot ? resolvedColor : nil,
            tint: tint,
            isPlaceholder: isPlaceholder,
            isLoading: loading
        )

        let resolvedStyle = CmsActionForm.choiceStyle(input, themeInputs: runtime.themeConfig?.inputs)
        let needsList = resolvedStyle == "list" || picture != nil || input.searchable == true || query?.create != nil
        if needsList {
            NavigationLink {
                CmsChoiceListScreen(
                    runtime: runtime,
                    title: label,
                    options: options,
                    picture: picture,
                    searchable: input.searchable == true,
                    query: query,
                    listParams: params,
                    selection: $selection,
                    added: $added,
                    empty: CmsActionForm.emptyChoice(input).map { .init(value: "", label: $0.label, description: nil, row: [:]) }
                )
                .environmentObject(runtime)
            } label: {
                tileLabel
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        } else {
            RipulMenu {
                RipulPicker(label, selection: $selection) {
                    if !input.isRequired {
                        Text(emptyChoiceLabel).tag("")
                    } else if selection.isEmpty {
                        Text("Choose").tag("")
                    }
                    ForEach(options) { option in
                        if let sym = CmsNavIcon.symbol(for: option.icon) {
                            Label(option.menuLabel, systemImage: sym).tag(option.value)
                        } else {
                            Text(option.menuLabel).tag(option.value)
                        }
                    }
                }
            } label: {
                tileLabel
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
    }
}

/// Prominent bold title input (`look: "headline"`), with live maxLength counter when nearing the limit.
struct CmsHeadlineTextField: View {
    let theme: CmsPortalTheme
    let label: String
    let placeholder: String
    @Binding var text: String
    var maxLength: Int? = nil
    var disabled: Bool = false

    private var tertiaryInk: Color { theme.textSecondary.opacity(0.75) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(theme.lettered(.formLabel, theme.font(size: 12, weight: .semibold)))
                    .foregroundStyle(theme.formLabel(theme.textSecondary))
                Spacer()
                if let maxLength, text.count >= Int(Double(maxLength) * 0.7) {
                    let over = text.count > maxLength
                    Text("\(text.count) / \(maxLength)")
                        .font(.system(size: 11, weight: over ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(over ? theme.formError(theme.error) : tertiaryInk)
                }
            }
            TextField(placeholder, text: $text, prompt: theme.formPrompt(placeholder), axis: .vertical)
                .font(theme.font(size: 20, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(1...3)
                .disabled(disabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .cmsInspectorID("Cms.recordForm.headline")
    }
}

/// A field's `suggestions` as a list (`suggestionStyle: "list"`), each put in it by a tap: under its line, or on a card of their own where the field
/// ends a raised one (`onCard`), as they aren't part of the answer.
struct CmsSuggestionRows: View {
    let theme: CmsPortalTheme
    let title: String?
    let suggestions: [String]
    var onCard = false
    let pick: (String) -> Void

    var body: some View {
        if let title {
            if onCard {
                Text(title).font(theme.lettered(.formSmallPrint, theme.font(.footnote))).foregroundStyle(theme.formSmallPrint(theme.textSecondary))
            } else {
                Text(title).font(theme.lettered(.formLabel, theme.font(.footnote))).foregroundStyle(theme.formLabel(theme.textSecondary)).padding(.top, 12)
            }
        }
        ForEach(suggestions, id: \.self) { item in
            Button { pick(item) } label: {
                HStack {
                    Text(item).font(theme.lettered(.formAction, theme.font(.body, weight: .semibold)))
                    Spacer()
                    Image(systemName: "arrow.up.left").accessibilityHidden(true)
                }
                .frame(minHeight: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(theme.formAction(theme.accent))
        }
    }
}

/// Always-labeled recessed text/number input with optional icon, monospace font, clear (`×`) button,
/// and quick-pick horizontal suggestion chips.
struct CmsLabeledTextField: View {
    let theme: CmsPortalTheme
    let label: String
    let placeholder: String
    @Binding var text: String
    var icon: String? = nil
    var monospace: Bool = false
    var isInteger: Bool = false
    var isFloat: Bool = false
    /// `validation.format`, which chooses the keyboard.
    var format: String? = nil
    var disabled: Bool = false
    var suggestions: [String] = []
    var suggestionStyle: String? = nil
    var suggestionsTitle: String? = nil
    var prefix: String? = nil
    var suffix: String? = nil
    var suggestionTint: Color? = nil
    var underlined: Bool = false
    /// On a raised card the label is plain ink: the value alone takes the accent.
    var raised: Bool = false
    var hint: String? = nil
    var reviewValue: String? = nil
    var hideLabel: Bool = false
    var helpAction: CmsInputHelpAction? = nil
    @FocusState private var typing: Bool
    /// A form shuts a field from outside it: one that can't be changed has nothing to clear.
    @Environment(\.isEnabled) private var enabled
    @Environment(\.cmsSuggestionsApart) private var apart

    /// A number and its unit read as one, so the unit follows what is typed rather than standing at the line's end.
    private var hugsUnit: Bool { underlined && suffix != nil }

    private var tertiaryInk: Color { theme.textSecondary.opacity(0.75) }
    private var chipTint: Color { suggestionTint ?? theme.primary }
    private var presetMenu: Bool { reviewValue == nil && suggestionStyle == "menu" && !suggestions.isEmpty }
    private var presetTarget: CGFloat? {
        presetMenu || (reviewValue == nil && isFloat && !suggestions.isEmpty) ? 44 : nil
    }

    private var fieldFont: Font {
        if monospace {
            return .system(size: 15, weight: .regular, design: .monospaced)
        }
        return theme.lettered(.formValue, theme.font(size: underlined ? 18 : 16, weight: underlined ? .medium : .regular))
    }

    /// A field that is the whole of its card: its presets stand beside it, clear of its line.
    private var alone: Bool { raised && underlined }
    /// What is typed is the rest of what stands before it: INV-2027-0004.
    private var runsOn: Bool { prefix.map(CmsActionForm.prefixRunsOn) ?? false }

    var body: some View {
        if alone {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    caption
                    VStack(spacing: 4) {
                        entry
                        CmsFormLine(theme: theme)
                    }
                    suggestionRows
                }
                if presetMenu {
                    // The icon keeps its own width; the tap area reaches past it.
                    presets.frame(width: 16).padding(.vertical, -8)
                }
            }
            .padding(.top, 5)
            .cmsInspectorID("Cms.recordForm.labeledText")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                caption
                entry
                if underlined { CmsFormLine(theme: theme) }
                suggestionRows
            }
            .cmsInspectorID("Cms.recordForm.labeledText")
        }
    }

    @ViewBuilder
    private var caption: some View {
        if !hideLabel {
            HStack(spacing: 6) {
                Text(label)
                    .font(theme.lettered(.formLabel, theme.font(size: raised ? 13 : underlined ? 14 : 12, weight: underlined ? .regular : .semibold)))
                    .foregroundStyle(theme.formLabel(raised ? theme.textPrimary : underlined && suggestionStyle != nil ? theme.accent : theme.textSecondary))
                if let helpAction { CmsHelpMark(help: helpAction, label: label, theme: theme) }
            }
        }
        if let hint, !hint.isEmpty {
            Text(hint).font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(theme.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var presets: some View {
        RipulMenu {
            ForEach(suggestions, id: \.self) { item in
                Button((prefix ?? "") + item) { text = item }
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .foregroundStyle(theme.accent)
        }
        .accessibilityLabel(suggestionsTitle ?? label)
        .disabled(disabled)
        .cmsInspectorID("Cms.recordForm.presets")
    }

    private var entry: some View {
        HStack(spacing: runsOn ? 0 : alone ? 5 : 8) {
            if let symbol = CmsNavIcon.symbol(for: icon) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(tertiaryInk)
            }
            if let reviewValue {
                Text(reviewValue)
                    .font(fieldFont)
                    .foregroundStyle(underlined ? theme.formValue(theme.accent) : theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                if let prefix {
                    Text(prefix).font(theme.lettered(.formValue, fieldFont)).foregroundStyle(theme.formValue(theme.accent))
                        // On a line of its own it is written as money is: £15.00.
                        .padding(.trailing, underlined && !alone && !runsOn ? -7 : 0)
                }
                TextField(placeholder, text: $text, prompt: theme.formPrompt(placeholder))
                    .font(fieldFont)
                    .foregroundStyle(underlined ? theme.formValue(theme.accent) : theme.textPrimary)
                    .accessibilityLabel(label)
                    #if os(iOS)
                    .cmsTyping(CmsTyping(format: format, integer: isInteger, decimal: isFloat))
                    .textInputAutocapitalization(monospace ? .never : CmsTyping.capitals(format))
                    .cmsAmount(format, text: $text)
                    #endif
                    .autocorrectionDisabled(monospace || isInteger || isFloat || format != nil)
                    .disabled(disabled)
                    .focused($typing)
                    .fixedSize(horizontal: hugsUnit, vertical: false)
                if let suffix { Text(suffix).font(theme.lettered(.formValue, fieldFont)).foregroundStyle(theme.formValue(theme.accent)) }
            }
            if presetMenu && !alone { presets }

            if reviewValue == nil && !text.isEmpty && !disabled && enabled && !underlined {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(tertiaryInk)
                        .frame(minWidth: presetTarget, minHeight: presetTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(label)")
            }
            if hideLabel, let helpAction { CmsHelpMark(help: helpAction, label: label, theme: theme) }
            if hugsUnit { Spacer(minLength: 0) }
        }
        .frame(minHeight: alone ? nil : presetTarget)
        .contentShape(Rectangle())
        // The rest of the line is the field's too.
        .onTapGesture { if hugsUnit && !disabled { typing = true } }
        .padding(.horizontal, underlined ? 0 : 11)
        .padding(.vertical, underlined ? 3 : (presetTarget == nil ? 9 : 6))
        .background(underlined ? Color.clear : theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var suggestionRows: some View {
        if reviewValue == nil, suggestionStyle == "list", !suggestions.isEmpty, !disabled {
            if !apart { CmsSuggestionRows(theme: theme, title: suggestionsTitle, suggestions: suggestions) { text = $0 } }
        } else if reviewValue == nil, suggestionStyle != "menu", !suggestions.isEmpty, !disabled {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(suggestions.prefix(10)), id: \.self) { item in
                        let isSelected = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            .caseInsensitiveCompare(item) == .orderedSame
                        Button {
                            text = isSelected ? "" : item
                        } label: {
                            Text(item)
                                .font(theme.font(size: 12, weight: isSelected ? .semibold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    isSelected ? chipTint.opacity(0.16) : theme.surfaceMuted,
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? chipTint : theme.textSecondary)
                                .frame(minWidth: presetTarget, minHeight: presetTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }
}

/// A field's "?" (`helpAction`): what it is, in an alert, with a link where it has one.
struct CmsHelpMark: View {
    let help: CmsInputHelpAction
    let label: String
    let theme: CmsPortalTheme
    @State private var isShown = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { isShown = true } label: {
            // In the site's main colour: what is chosen or entered has the accent, and this is neither.
            Image(systemName: "questionmark.circle")
                .font(.system(size: 15))
                .foregroundStyle(theme.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(label)")
        .cmsInspectorID("Cms.recordForm.help")
        .ripulAlert(help.title ?? label, isPresented: $isShown) {
            if let url = help.url.flatMap(URL.init(string:)) {
                Button(help.linkLabel ?? "Learn more") { openURL(url) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            if let body = help.body, !body.isEmpty { Text(body) }
        }
    }
}

/// 2-column capsule chip grid choice picker (`choiceStyle: "chips"`).
/// When the number of options is odd (> 2), the final option spans full width below the pairs.
struct CmsChipsChoicePicker: View {
    let theme: CmsPortalTheme
    let label: String
    let hideLabel: Bool
    let options: [CmsFormChoice]
    @Binding var selection: String
    var disabled: Bool = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hasTrailingFull: Bool {
        options.count > 2 && options.count % 2 == 1
    }

    private var gridOptions: [CmsFormChoice] {
        hasTrailingFull ? Array(options.dropLast()) : options
    }

    private var trailingOption: CmsFormChoice? {
        hasTrailingFull ? options.last : nil
    }

    var body: some View {
        let cols = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        VStack(alignment: .leading, spacing: 8) {
            if !hideLabel && !label.isEmpty {
                Text(label)
                    .font(theme.lettered(.formLabel, theme.font(size: 13, weight: .medium)))
                    .foregroundStyle(theme.formLabel(theme.textSecondary))
            }
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(gridOptions) { option in
                    chipButton(option)
                }
            }
            if let last = trailingOption {
                chipButton(last)
            }
        }
        .cmsInspectorID("Cms.recordForm.chips")
    }

    private func chipButton(_ option: CmsFormChoice) -> some View {
        let selected = selection == option.value
        return Button { selection = option.value } label: {
            Text(option.label)
                .font(theme.font(size: 14, weight: .semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.82)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(selected ? Color.white : theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(selected ? theme.formSelected(theme.accent) : Color.clear))
                .overlay(Capsule().stroke(selected ? Color.clear : theme.formLine(theme.divider), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .cmsInspectorID("Cms.recordForm.chips.option")
    }
}
