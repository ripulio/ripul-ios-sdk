import SwiftUI

/// The form owns the overlay, so the same duration panel works on a row
/// anywhere in the scroll view. A pattern has durations, no dated instants.
struct CmsRangeDuration {
    let field: String
    let index: Int
    let label: String
    let spec: CmsDurationList
    let rows: CmsListItems

    func panel(at anchor: CGRect, theme: CmsPortalTheme, commit: @escaping (CmsListItems) -> Void) -> some View {
        let input = CmsActionInputDef(name: field, label: label, type: "list")
        return CmsDurationListPanel(input: input, spec: spec, draft: [field: .list(rows, removed: [])],
                                    anchor: anchor, theme: theme) { items, _ in commit(items) }
    }
}

#if os(iOS)
struct CmsTimeRangeList: View {
    typealias Row = [String: CmsJSON]
    let input: CmsActionInputDef
    let spec: CmsTimeRanges
    let theme: CmsPortalTheme
    let excluded: Set<String>
    let overlapping: Set<Int>
    /// What a row can start from (`timeRanges.saved`).
    var saved: [CmsFormPreset] = []
    @Binding var rows: CmsListItems
    @Binding var editing: CmsRangeDuration?
    var visibleMonth: ((Date) -> Void)?
    @Environment(\.dynamicTypeSize) private var size
    @State private var missingTimes = false

    // Draw a single empty row without changing the form's dirty state.
    private var visibleRows: CmsListItems { rows.isEmpty ? [[:]] : rows }

    private func change(_ index: Int, _ update: (inout Row) -> Void) {
        var values = visibleRows
        guard values.indices.contains(index) else { return }
        update(&values[index])
        rows = values == [[:]] ? [] : values
    }

    var body: some View {
        let current = visibleRows
        let selections = current.map { Set(CmsDateSets.value(itemField: nil, $0["days"])) }
        let counts = selections.reduce(into: [String: Int]()) { counts, days in
            for day in days { counts[day, default: 0] += 1 }
        }
        LazyVStack(alignment: .leading, spacing: 11) {
            ForEach(current.indices, id: \.self) { index in
                panel(current[index], index: index, days: selections[index], counts: counts)
            }
            HStack(spacing: 8) {
                Button {
                    rows = visibleRows + [[:]]
                } label: {
                    Text("+ " + (input.addLabel ?? "Add another"))
                        .font(theme.lettered(.formAction, theme.font(size: 15, weight: .semibold)))
                        .foregroundStyle(theme.formAction(theme.accent)).frame(minHeight: 34)
                }
                .buttonStyle(.plain)
                .cmsInspectorID("Cms.timeRanges.add")
                Spacer(minLength: 0)
                if !saved.isEmpty {
                    CmsPresetPicker(label: spec.saved?.label, day: nil, theme: theme, options: saved, selected: nil) { copy, _ in
                        guard let row = spec.row(from: copy.row) else { return false }
                        rows = CmsTimeRanges.adding(row, to: rows)
                        return true
                    }
                }
            }
        }
        .ripulAlert("Choose a start and end time first.", isPresented: $missingTimes) {
            Button("OK", role: .cancel) {}
        }
    }

    private func panel(_ row: Row, index: Int, days: Set<String>, counts: [String: Int]) -> some View {
        let other = counts.keys.filter { !days.contains($0) || counts[$0] != 1 }
        let conflict = !days.isDisjoint(with: excluded)
        let outlined = conflict || overlapping.contains(index)
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return VStack(alignment: .leading, spacing: 7) {
            layout {
                clock(row, index: index, start: true)
                if let spec = spec.durations { durations(row, index: index, list: spec) }
                clock(row, index: index, start: false)
            }
            .modifier(CmsRangeGlass())
            HStack {
                CmsRangeDays(theme: theme, title: spec.daysTitle, placeholder: input.placeholder ?? "Add days",
                             blockedText: input.excludedDaysMessage, tint: theme.formSelected(theme.accent), marker: theme.primary,
                             days: days, excluded: excluded, other: Set(other), visibleMonth: visibleMonth) { selected in
                    change(index) { $0["days"] = .array(selected.sorted().map(CmsJSON.string)) }
                }
                Spacer(minLength: 0)
                if rows.count > 1 {
                    Button(role: .destructive) {
                        guard rows.indices.contains(index) else { return }
                        var next = rows
                        next.remove(at: index)
                        rows = next == [[:]] ? [] : next
                    } label: {
                        Image(systemName: "minus.circle").foregroundStyle(theme.error).frame(width: 40, height: 36)
                    }
                    .accessibilityLabel("Remove \(input.displayLabel) \(index + 1)")
                    .cmsInspectorID("Cms.timeRanges.remove")
                }
            }
            if conflict {
                Text(input.excludedDaysMessage ?? "A selected day is unavailable.")
                    .font(theme.lettered(.formError, theme.font(.footnote))).foregroundStyle(theme.formError(theme.error))
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).padding(.vertical, 10)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(outlined ? theme.formError(theme.error) : Color.secondary.opacity(0.25),
                                                                   lineWidth: 1.5))
    }

    private func clock(_ row: Row, index: Int, start: Bool) -> some View {
        CmsRangeClock(theme: theme, title: start ? "Start" : "End", value: row.string(start ? "start" : "end"),
                      tint: theme.formSelected(theme.accent)) { minute in
            change(index) { CmsTimeRanges.setClock(minute, start: start, row: &$0) }
        }
    }

    private func durations(_ row: Row, index: Int, list: CmsDurationList) -> some View {
        let pauses = row["durations"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let total = pauses.reduce(0) { $0 + list.minutes($1) }
        let active = editing?.field == input.name && editing?.index == index
        let label = pauses.isEmpty ? spec.durationLabel : spec.editDurationLabel ?? spec.durationLabel
        let summary = (pauses.count > 1 ? "\(pauses.count) · " : "") + "\(total) min"
        return Button {
            guard CmsTimeRanges.hasTimes(row) else { missingTimes = true; return }
            editing = CmsRangeDuration(field: input.name, index: index, label: label, spec: list, rows: pauses)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: input.icon ?? "timer").font(.title3)
                Text(label).font(theme.font(.caption, weight: .medium)).minimumScaleFactor(0.8)
                if total > 0 { Text(summary).font(theme.font(.caption2)) }
            }
            .foregroundStyle(CmsTimeRanges.hasTimes(row) ? theme.formValue(theme.accent) : Color.secondary)
            .frame(minWidth: 65, minHeight: 44)
        }
        .accessibilityLabel(label)
        .accessibilityValue(total == 0 ? "" : CmsFormText.duration(Double(total)))
        .anchorPreference(key: CmsDurationTileAnchor.self, value: .bounds) { active ? $0 : nil }
        .cmsInspectorID("Cms.timeRanges.durations")
    }
}

private struct CmsRangeGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) { GlassEffectContainer(spacing: 0) { content } }
        else { content }
    }
}

private struct CmsRangeClock: View {
    let theme: CmsPortalTheme
    let title: String
    let value: String?
    let tint: Color
    let apply: (Int) -> Void
    @State private var open = false
    @State private var selection = Date()

    var body: some View {
        Button {
            let calendar = Calendar(identifier: .gregorian)
            let now = Date()
            if let m = CmsTimeRanges.minute(value) {
                selection = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: now) ?? now
            } else { selection = now }
            open = true
        } label: {
            HStack(spacing: 4) {
                Text(value ?? title).font(theme.font(.body, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .foregroundStyle(value == nil ? Color.secondary : tint)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Capsule()).cmsCapsule(theme)
        }
        .accessibilityLabel(title).accessibilityValue(value ?? "")
        .cmsInspectorID("Cms.timeRanges." + title.lowercased())
        .cmsAnchoredPopover(isPresented: $open, tint: tint, popoverSize: CmsFloatingDatePicker.popoverSize, onClose: {
            let parts = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: selection)
            if let h = parts.hour, let m = parts.minute { apply(h * 60 + m) }
        }) {
            CmsFloatingDatePicker(label: title, selection: $selection, lower: nil, dateOnly: false,
                                  timeOnly: true, theme: theme, done: { open = false })
        }
    }
}

private struct CmsRangeDays: View {
    let theme: CmsPortalTheme
    let title: String
    let placeholder: String
    let blockedText: String?
    let tint: Color
    let marker: Color
    let days: Set<String>
    let excluded: Set<String>
    let other: Set<String>
    let visibleMonth: ((Date) -> Void)?
    let apply: (Set<String>) -> Void
    @State private var open = false
    @State private var pending = Set<String>()
    @State private var blocked = false

    var body: some View {
        let color = days.isEmpty ? Color.secondary : tint
        Button {
            pending = days
            blocked = false
            open = true
        } label: {
            Label(CmsDateSets.groupedCaption(days) ?? placeholder, systemImage: "calendar")
                .font(theme.font(.subheadline, weight: .semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(color).padding(.horizontal, 14).padding(.vertical, 8)
                .background(color.opacity(0.13), in: Capsule())
        }
        .cmsInspectorID("Cms.timeRanges.days")
        .cmsSheet(isPresented: $open, size: .form, onDismiss: {
            if pending != days { apply(pending) }
        }) {
            ScrollView {
                VStack(spacing: 8) {
                    HStack {
                        Text(title).font(theme.font(.subheadline, weight: .semibold))
                        Spacer()
                        Button("Done") { open = false }.font(theme.font(.body, weight: .semibold)).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 12)
                    if !excluded.isEmpty || !other.isEmpty {
                        // Size the area to both messages. A new drag clears
                        // the warning on its first day and must not move the
                        // remaining dates out from under the finger.
                        let warning = blocked || !pending.isDisjoint(with: excluded)
                        ZStack {
                            HStack {
                                if !other.isEmpty {
                                    Label("Other entries here", systemImage: "circle.fill").foregroundStyle(marker)
                                }
                                if !excluded.isEmpty {
                                    Label("Already saved", systemImage: "circle.fill").foregroundStyle(.secondary)
                                }
                            }
                            .font(theme.font(.caption))
                            .opacity(warning ? 0 : 1)
                            .accessibilityHidden(warning)
                            if !excluded.isEmpty {
                                Text(blockedText ?? "This day is unavailable. Choose another date.")
                                    .font(theme.font(.footnote)).multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .opacity(warning ? 1 : 0)
                                    .accessibilityHidden(!warning)
                            }
                        }
                    }
                    CmsDayCalendar(days: $pending, blocked: $blocked, allowed: nil, excluded: excluded,
                                   tint: tint, marked: other, markerColor: marker, allowsDayDrag: true, visibleMonth: visibleMonth)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .tint(tint)
            .cmsSheetHeights([.height(540), .large])
            .presentationDragIndicator(.visible)
        }
    }
}
#endif
