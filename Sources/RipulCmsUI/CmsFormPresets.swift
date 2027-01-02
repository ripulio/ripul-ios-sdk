import SwiftUI

/// `form.presets`: copies of a form's values a person keeps by name, to start the next one from. One of the
/// site's queries lists them and one of its mutations keeps a new one. Picking a copy only fills the form in:
/// its usual Save, with the usual checks, is still what writes a record.
public struct CmsFormPresets: Codable, Equatable {
    typealias Row = [String: CmsJSON]

    /// Each row is a copy: `id`, `name`, an `icon` and a `color` for its tile, and a column for each input it
    /// fills in, named and shaped as that input's.
    public var querySlug: String
    /// The query's parameters, templates over the form's values. It waits until each has one.
    public var params: [String: String]?
    /// The input the picker stands beside. Without one a form only keeps copies, as when a record is edited.
    public var beside: String?
    /// The picker's words until a copy is picked.
    public var label: String?
    /// The line under each name, a template over its row.
    public var description: String?
    /// The time a copy puts on the chosen day, at its own hour. Every other time keeps its distance from it.
    public var day: String
    public var dayLabel: String?
    /// The inputs a copy fills in. A choice is made only while it is still on offer.
    public var fills: [String]
    /// Those of them that hold private text, which the host gives for a copy itself: they are in none of its columns.
    public var privateFills: [String]?
    public var save: Save?

    /// The row that keeps what is on the form as a new copy, by opening a mutation's own form over it.
    public struct Save: Codable, Equatable {
        /// Its form asks for the name, icon and colour, and is given those of this form's values it has inputs for.
        public var mutationSlug: String
        public var label: String?
        public var icon: String?
        public var showWhen: CmsShowWhen?
    }

    private var inputs: Set<String> { Set(fills + (privateFills ?? [])) }

    /// The form's values for the inputs a copy fills in: a picked copy is the form's for as long as these stay the same.
    func values(_ all: [CmsActionInputDef], draft: [String: CmsActionForm.Draft]) -> Row {
        Self.values(all.filter { inputs.contains($0.name) }, draft: draft)
    }

    static func values(_ fields: [CmsActionInputDef], draft: [String: CmsActionForm.Draft]) -> Row {
        var result = CmsActionForm.showValues(fields, draft: draft)
        for field in fields where field.type == "list" {
            result[field.name] = .array(CmsActionForm.listItems(draft[field.name]).map(CmsJSON.object))
        }
        return result
    }

    /// What a copy gives the form: values to put in as they are, and choices to make as a person would.
    struct Filling {
        var draft: [String: CmsActionForm.Draft]
        var choices: [String: String]
    }

    /// A copy on `day`. Nil when one of its values doesn't fit its input, so that a form is never half filled in.
    /// An input the copy says nothing of is emptied; a choice it says nothing of stays as it is.
    func filling(_ row: Row, on day: Date, inputs all: [CmsActionInputDef], calendar: Calendar = CmsCalendar.current) -> Filling? {
        let named = all.filter { inputs.contains($0.name) }
        guard named.count == inputs.count, named.allSatisfy({
            $0.hidden != true && $0.fromComputed == nil && $0.listSave == nil && $0.removedItems == nil
        }), let from = row.string(self.day).flatMap(CmsActionForm.parseTimestamp) else { return nil }
        let clock = calendar.dateComponents([.hour, .minute, .second], from: from)
        guard let to = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0,
                                     second: clock.second ?? 0, of: day) else { return nil }
        let distance = to.timeIntervalSince(from)
        func moved(_ value: CmsJSON) -> CmsJSON {
            guard case .string(let text) = value, let time = CmsActionForm.parseTimestamp(text) else { return value }
            return .string(CmsActionForm.timestampString(time.addingTimeInterval(distance), timeZone: calendar.timeZone))
        }
        var values = Row(), choices = [String: String]()
        for field in named {
            guard let raw = row[field.name], raw != .null else { continue }
            if field.optionsQuery != nil { choices[field.name] = CmsCards.text(raw); continue }
            switch field.type {
            case "timestamp": values[field.name] = moved(raw)
            case "list":
                // Its items are new to the form, so none keeps the copy's own id.
                let items = CmsActionForm.listValue(raw)
                if let sent = raw.arrayValue, sent.count != items.count { return nil }
                values[field.name] = .array(items.map { item in
                    var copy = item.mapValues(moved)
                    if copy["id"] != nil { copy["id"] = .string(UUID().uuidString) }
                    return .object(copy)
                })
            default: values[field.name] = raw
            }
        }
        let draft = CmsActionForm.draft(named.filter { $0.optionsQuery == nil }, values: values, calendar: calendar)
        for (name, value) in values {
            if case .date(nil)? = draft[name] { return nil }
            if case .list(let items, _)? = draft[name], items.count != value.arrayValue?.count { return nil }
        }
        return Filling(draft: draft, choices: choices.filter { !$0.value.isEmpty })
    }
}

/// A copy as the picker shows it.
struct CmsFormPreset: Identifiable, Equatable {
    let id, name: String
    let icon, color: String?
    let detail: String
    let row: [String: CmsJSON]

    init?(_ row: [String: CmsJSON], description: String?) {
        guard let id = row["id"].map({ CmsCards.text($0) }), !id.isEmpty else { return nil }
        self.id = id
        name = row.string("name") ?? ""
        icon = row.string("icon")
        color = row.string("color")
        detail = description.map { template in
            CmsFormText.fill(template) { name, format in
                guard let value = row[name], value != .null else { return "" }
                return format.map { CmsActionOptionsQuery.formatted(value, $0) } ?? CmsCards.text(value)
            }.trimmingCharacters(in: .whitespaces)
        } ?? ""
        self.row = row
    }
}

/// The copies to start from, and the day they go on.
struct CmsPresetPicker: View {
    let label: String?
    /// The words of the row that asks for their day. None: it isn't asked.
    let day: String?
    let theme: CmsPortalTheme
    let options: [CmsFormPreset]
    let selected: String?
    var initialDay = Date()
    /// False when the copy no longer fits the form.
    let apply: (CmsFormPreset, Date) -> Bool

    @State private var open = false
    @State private var pickingDate = false
    @State private var chosen = Date()
    @State private var refused = false

    var body: some View {
        let current = options.first { $0.id == selected }
        Button {
            chosen = initialDay
            pickingDate = false
            refused = false
            open = true
        } label: {
            HStack(spacing: 10) {
                if let current { CmsIconTile(icon: current.icon, fill: theme.resolve(current.color), theme: theme, size: 26) }
                else { Image(systemName: "bookmark.fill").font(.subheadline) }
                Text(current?.name ?? label ?? "Saved")
                    .font(theme.font(size: 17, weight: .semibold)).lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(theme.formValue(theme.accent))
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .contentShape(Capsule())
            .cmsCapsule(theme)
        }
        .buttonStyle(.plain)
        .cmsInspectorID("Cms.presets.open")
        .cmsPopover(isPresented: $open) { panel }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            if let day { dayRow(day) }
            if pickingDate, let day {
                DatePicker(day, selection: $chosen, displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden()
                    .padding(.horizontal, 8)
                    .onChange(of: chosen) { _, _ in withAnimation(.easeInOut(duration: 0.25)) { pickingDate = false } }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(options) { line($0) } }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(6, options.count)) * 56)
                if refused {
                    Text("This saved entry no longer fits the form. Enter the details yourself.")
                        .font(theme.lettered(.formError, theme.font(size: 13, weight: .regular))).foregroundStyle(theme.formError(theme.error))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.bottom, 10)
                }
            }
        }
        .frame(width: 320)
        .tint(theme.formSelected(theme.accent))
    }

    @ViewBuilder
    private func dayRow(_ label: String) -> some View {
        row(CmsIconTile(icon: "calendar", fill: theme.formSelected(theme.accent), theme: theme, size: 30)) {
            Text(label).font(theme.font(size: 17, weight: .semibold)).foregroundStyle(theme.textPrimary)
            Spacer(minLength: 8)
            Text(chosen, format: .dateTime.day().month().year())
                .font(theme.font(size: 15, weight: .regular)).foregroundStyle(theme.textSecondary)
            Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(theme.textSecondary)
                .rotationEffect(.degrees(pickingDate ? 180 : 0))
        } action: {
            withAnimation(.easeInOut(duration: 0.25)) { pickingDate.toggle() }
            refused = false
        }
        .accessibilityValue(pickingDate ? "Expanded" : "Collapsed")
        .cmsInspectorID("Cms.presets.date")
        CmsFormLine(theme: theme).padding(.horizontal, 14)
    }

    private func line(_ item: CmsFormPreset) -> some View {
        row(CmsIconTile(icon: item.icon, fill: theme.resolve(item.color), theme: theme, size: 30)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(theme.font(size: 17, weight: .semibold)).foregroundStyle(theme.textPrimary)
                if !item.detail.isEmpty {
                    Text(item.detail).font(theme.lettered(.formHint, theme.font(size: 15, weight: .regular))).foregroundStyle(theme.formHint(theme.textSecondary))
                }
            }
            Spacer(minLength: 0)
            if item.id == selected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(theme.formSelected(theme.accent)) }
        } action: {
            if apply(item, chosen) { open = false } else { refused = true }
        }
        .accessibilityAddTraits(item.id == selected ? .isSelected : [])
        .cmsInspectorID("Cms.presets.apply")
    }

    private func row(_ tile: CmsIconTile, @ViewBuilder _ content: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                tile
                content()
            }
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The row that keeps what is on the form as a copy.
struct CmsPresetSaveButton: View {
    let spec: CmsFormPresets.Save
    let theme: CmsPortalTheme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: CmsNavIcon.symbol(for: spec.icon) ?? spec.icon ?? "bookmark")
                    .font(.system(size: 17, weight: .light)) // theme-exempt: an SF Symbol's size, not text
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(spec.label ?? "Save to use again").font(theme.font(size: 14, weight: .regular))
            }
            .foregroundStyle(theme.accent)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cmsInspectorID("Cms.presets.save")
    }
}

extension CmsFormDef {
    /// The tick boxes alone, under no heading, that end the form. None where its last section is anything else.
    func endingBoxes(_ inputs: [CmsActionInputDef]) -> [CmsActionInputDef] {
        guard let last = sections.last, last.heading == nil, last.choicePage == nil else { return [] }
        let boxes = last.items.compactMap { item -> CmsActionInputDef? in
            guard case .input(let name) = item else { return nil }
            return inputs.first { $0.name == name && $0.look == "checkbox" }
        }
        return boxes.count == last.items.count ? boxes : []
    }
}
