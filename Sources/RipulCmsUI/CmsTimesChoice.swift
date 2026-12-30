import SwiftUI

/// Choosing a free time in a form (`choiceStyle: "times"`): a week of days, and under it the day's times. The website's
/// `TimesField.tsx`; the rules both follow are `CmsTimes`.
struct CmsTimesChoice: View {
    @ObservedObject var runtime: CmsRuntime
    let input: CmsActionInputDef
    let label: String
    @Binding var selection: String
    let formValues: [String: CmsJSON]
    let labelFor: (String) -> String
    /// Whether the form can't do without another input's answer.
    let required: (String) -> Bool
    /// The time the record came with: its own to keep, though nobody could book it now.
    var own = ""
    var disabled = false

    /// The first day of the week shown, once somebody has turned to it, and the day picked in it.
    @State private var week: String?
    @State private var day: String?
    /// The fortnights asked for besides the first, so that a time chosen stays known while another week is looked at.
    @State private var asked: [String] = []
    @State private var gone = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var theme: CmsPortalTheme { runtime.theme }
    private var query: String { input.optionsQuery?.querySlug ?? "" }
    private var today: String { CmsTimes.today() }
    /// Where else to look for the time chosen, before it is said to have gone.
    private var elsewhere: String? { CmsTimes.from(selection, asked: [today] + asked, today: today) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch CmsTimes.params(input.optionsQuery?.params, values: formValues, required: required) {
            case .waiting(let on):
                title(nil)
                Text("Choose \(on.map { CmsFormText.named(labelFor($0)) }.joined(separator: " and ")) first.")
                    .font(theme.lettered(.formHint, theme.words(.subheadline))).foregroundStyle(theme.formHint(theme.textSecondary))
            case .ready(let params):
                VStack(alignment: .leading, spacing: 12) { chooser(params) }
                    .task(id: CmsRuntime.optionListKey(query, params: params) + String(runtime.optionListGeneration)) {
                        // What was free when the form was last open may not be now.
                        for list in lists(params) { runtime.ensureOptionList(query, params: list, reload: true) }
                    }
                    .onChange(of: asked) { _, _ in for list in lists(params) { runtime.ensureOptionList(query, params: list) } }
                    .onChange(of: params) { _, _ in (week, day, asked) = (nil, nil, []) }
                    .onChange(of: elsewhere, initial: true) { _, from in if let from { asked.append(from) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .cmsInspectorID("Cms.times")
    }

    /// The first fortnight goes with no days of its own: the list every other reader of the form's choices knows.
    private func lists(_ params: [String: CmsJSON]) -> [[String: CmsJSON]] {
        [params] + asked.map { from in
            params.merging(["from": .string(from), "to": .string(CmsTimes.adding(CmsTimes.asks - 1, to: from))]) { $1 }
        }
    }

    @ViewBuilder
    private func chooser(_ params: [String: CmsJSON]) -> some View {
        let states = lists(params).map { runtime.optionList(query, params: $0) }
        let rows = Self.rows(states)
        let begins = week ?? CmsTimes.weekStart(rows, chosen: selection, today: today)
        let days = CmsTimes.days(rows, from: begins, count: CmsTimes.week)
        let first = CmsTimes.first(rows, chosen: selection, from: today)
        let shown = [day, first].compactMap { $0 }.first { d in days.contains { $0.day == d } } ?? days.first(where: \.free)?.day
        let chosen = rows.first { $0.id == selection }
        let loading = states.contains { if case .loading = $0 { return true }; if case .idle = $0 { return true }; return false }
        let failure: String? = states.lazy.compactMap { if case .error(let message) = $0 { return message }; return nil }.first
        let settled = !loading && failure == nil

        title(days, loading: loading) { by in turn(to: by < 0 ? max(today, CmsTimes.adding(by, to: begins)) : CmsTimes.adding(by, to: begins), rows: rows) } canGoBack: { begins > today }
        if gone, selection.isEmpty {
            Text("That time has gone. Choose another.")
                .font(theme.lettered(.formError, theme.words(.subheadline, weight: .semibold))).foregroundStyle(theme.formError(theme.error))
                .fixedSize(horizontal: false, vertical: true)
                .cmsInspectorID("Cms.times.gone")
        }
        strip(days, on: shown, begins: begins)
        if let failure {
            VStack(alignment: .leading, spacing: 4) {
                Text(failure).font(theme.lettered(.formError, theme.words(.footnote))).foregroundStyle(theme.formError(theme.error)).fixedSize(horizontal: false, vertical: true)
                Button { for list in lists(params) { runtime.ensureOptionList(query, params: list, reload: true) } } label: {
                    Label("Try again", systemImage: "arrow.clockwise").frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
            }
        } else if settled, !days.contains(where: \.free) {
            Text(rows.isEmpty ? "There is nothing free to book." : "Nothing free on these days.")
                .font(theme.lettered(.formHint, theme.words(.subheadline))).foregroundStyle(theme.formHint(theme.textSecondary))
            if let next = rows.first(where: { $0.day > days[days.count - 1].day }) {
                Button("Next free: \(CmsTimes.short(next.day))") {
                    turn(to: CmsTimes.weekStart([next], chosen: "", today: today), rows: rows)
                    day = next.day
                }
                .font(theme.words(.subheadline, weight: .semibold)).foregroundStyle(theme.accent)
                .frame(minHeight: 44).buttonStyle(.plain)
                .cmsInspectorID("Cms.times.next")
            }
        } else if let shown {
            ForEach(CmsTimes.parts(rows, on: shown), id: \.part) { part, times in
                VStack(alignment: .leading, spacing: 6) {
                    Text(part.rawValue).font(theme.words(.caption)).foregroundStyle(theme.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    grid(times, begins: begins)
                }
            }
        }
        Group {
            if let chosen {
                Text("\(chosen.words), until \(chosen.until)").foregroundStyle(theme.textPrimary)
            } else if let about = input.description, !about.isEmpty {
                Text(about).cmsLettered(theme, .formHint).foregroundStyle(theme.formHint(theme.textSecondary))
            }
        }
        .font(theme.words(.subheadline)).fixedSize(horizontal: false, vertical: true)
        .cmsInspectorID("Cms.times.said")
        // Somebody else has it since it was chosen, a moment ago or before this form was left to finish later.
        .onChange(of: settled && CmsTimes.gone(rows, chosen: selection, own: own, asked: [today] + asked, today: today), initial: true) { _, lost in
            if lost { (gone, selection) = (true, "") }
        }
    }

    static func rows(_ states: [CmsRuntime.QueryState]) -> [CmsTimes.Free] {
        var known: [String: CmsTimes.Free] = [:]
        for case .ok(let result) in states { for row in result.rows.compactMap(CmsTimes.Free.init) { known[row.id] = row } }
        // An id begins with the moment, in UTC.
        return known.values.sorted { $0.id < $1.id }
    }

    private func turn(to first: String, rows: [CmsTimes.Free]) {
        week = first
        day = nil
        let covered = CmsTimes.adding(CmsTimes.asks - 1, to: today)
        if CmsTimes.adding(CmsTimes.week - 1, to: first) > covered, !asked.contains(first) { asked.append(first) }
    }

    // MARK: Drawing

    @ViewBuilder
    private func title(_ days: [CmsTimes.Day]?, loading: Bool = false, turn: ((Int) -> Void)? = nil, canGoBack: () -> Bool = { false }) -> some View {
        HStack(spacing: 4) {
            Text(label).font(theme.lettered(.formLabel, theme.words(.headline))).foregroundStyle(theme.formLabel(theme.textPrimary))
            Spacer(minLength: 8)
            if loading { ProgressView().controlSize(.small).accessibilityLabel("Finding free times") }
            if let days, let first = days.first, let last = days.last, let turn {
                if !typeSize.isAccessibilitySize {
                    Text(first.month == last.month ? first.month : "\(first.month) – \(last.month)")
                        .font(theme.words(.subheadline)).foregroundStyle(theme.textSecondary)
                }
                arrow("chevron.left", "Earlier days", off: disabled || !canGoBack()) { turn(-CmsTimes.week) }
                arrow("chevron.right", "Later days", off: disabled) { turn(CmsTimes.week) }
            }
        }
    }

    private func arrow(_ symbol: String, _ name: String, off: Bool, _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Image(systemName: symbol).font(theme.words(.subheadline, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(off ? theme.textSecondary.opacity(0.4) : theme.accent)
        .disabled(off)
        .accessibilityLabel(name)
        .cmsInspectorID("Cms.times." + symbol)
    }

    @ViewBuilder
    private func strip(_ days: [CmsTimes.Day], on shown: String?, begins: String) -> some View {
        // Seven don't fit across a phone at the largest text: then they are swiped through.
        if typeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(days) { cell($0, on: $0.day == shown, begins: begins).frame(minWidth: 88) } }
            }
        } else {
            HStack(spacing: 4) { ForEach(days) { cell($0, on: $0.day == shown, begins: begins) } }
        }
    }

    private func cell(_ d: CmsTimes.Day, on: Bool, begins: String) -> some View {
        let chosen = on && d.free
        return Button { (week, day) = (begins, d.day) } label: {
            VStack(spacing: 2) {
                Text(d.weekday).font(theme.words(.caption2))
                Text(d.date).font(theme.words(.headline)).monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(chosen ? fill : d.free ? theme.surfaceMuted : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(chosen ? ink : d.free ? theme.textPrimary : theme.textSecondary.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled || !d.free)
        .accessibilityLabel(CmsTimes.spoken(d.day))
        .accessibilityValue(d.free ? "" : "Nothing free")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .cmsInspectorID("Cms.times.day")
    }

    private func grid(_ times: [CmsTimes.Free], begins: String) -> some View {
        let across = typeSize.isAccessibilitySize ? 2 : typeSize >= .xxLarge ? 3 : 4
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: times.count, by: across)), id: \.self) { at in
                GridRow {
                    ForEach(0..<across, id: \.self) { i in
                        if at + i < times.count { button(times[at + i], begins: begins) } else { Color.clear.gridCellUnsizedAxes(.vertical) }
                    }
                }
            }
        }
    }

    private func button(_ t: CmsTimes.Free, begins: String) -> some View {
        let on = t.id == selection
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            (gone, week, day) = (false, begins, t.day)
            selection = t.id
        } label: {
            VStack(spacing: 0) {
                Text(t.time).font(theme.words(.subheadline, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if !t.nearlyFull.isEmpty { Text(t.nearlyFull).font(theme.words(.caption2)) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(on ? fill : theme.paper, in: shape)
            .overlay { shape.strokeBorder(on ? .clear : theme.divider, lineWidth: 1) }
            .foregroundStyle(on ? ink : theme.textPrimary)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(t.whoName.isEmpty ? t.time : "\(t.time) with \(t.whoName)")
        .accessibilityValue(t.nearlyFull)
        .accessibilityAddTraits(on ? .isSelected : [])
        .cmsInspectorID("Cms.times.time")
    }

    private var fill: Color { theme.formSelected(theme.accent) }
    private var ink: Color { runtime.color("color.accent.contrast") ?? theme.paper }
}
