import SwiftUI

/// Which dates a day-of-month grid shows in place of 1 to 31: from one input's day up to another's. The last
/// is the day they lead to, such as a pay day: it is shown and can't be chosen. Until both are known the grid
/// shows no days, only the choices that aren't one.
public struct CmsDayRange: Codable, Equatable {
    public var from: String
    public var until: String
    /// What the chosen day is, beside a dot of its colour under the days.
    public var legend: String?
}

/// The dates of a `dayRange`, from calendar days alone, so no time zone moves them.
struct CmsDayGridDates: Equatable {
    struct Day: Identifiable, Equatable {
        /// `yyyy-MM-dd`.
        let id: String
        var number: String { String(Int(id.suffix(2)) ?? 0) }
    }

    let days: [Day]
    /// The day they lead to.
    let last: Day

    init?(from: CmsJSON?, until: CmsJSON?) {
        let all = CmsDateSets.daysBetween(from, until)
        // Past a month and a day, two dates would have the same number.
        guard all.count > 1, all.count <= 32, let end = all.last, end == CmsDateSets.day(of: until) else { return nil }
        days = all.dropLast().map(Day.init)
        last = Day(id: end)
    }

    /// Empty places before the first day, in a week that starts on `firstWeekday` (1 is Sunday).
    func blanks(firstWeekday: Int) -> Int {
        guard let first = CmsDateSets.parse(days[0].id) else { return 0 }
        return (Self.utc.component(.weekday, from: first) - firstWeekday + 7) % 7
    }

    /// "November – December 2026", or one month on its own.
    func title(locale: Locale = .current) -> String {
        guard let first = CmsDateSets.parse(days[0].id), let end = CmsDateSets.parse(last.id) else { return "" }
        let whole = Self.text(end, "LLLLyyyy", locale)
        if Self.utc.isDate(first, equalTo: end, toGranularity: .month) { return whole }
        let sameYear = Self.utc.isDate(first, equalTo: end, toGranularity: .year)
        return Self.text(first, sameYear ? "LLLL" : "LLLLyyyy", locale) + " – " + whole
    }

    static func spoken(_ day: Day, locale: Locale = .current) -> String {
        CmsDateSets.parse(day.id).map { text($0, "dMMMM", locale) } ?? day.number
    }

    private static func text(_ date: Date, _ template: String, _ locale: Locale) -> String {
        let format = DateFormatter()
        format.locale = locale
        format.calendar = utc
        format.timeZone = utc.timeZone
        format.setLocalizedDateFormatFromTemplate(template)
        return format.string(from: date)
    }

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
}

/// A day of the month (`choiceStyle: "dayOfMonthGrid"`): 1 to 31, or the dates of a `dayRange`, shaded up to the
/// one chosen. Choices that aren't a day, such as the month's last, are full-width buttons under it.
struct CmsDayOfMonthGridPicker: View {
    enum Days: Equatable {
        case month
        case dates(CmsDayGridDates, legend: String?)
        /// A `dayRange` whose dates aren't known.
        case unknown
    }

    let theme: CmsPortalTheme
    let label: String
    var days: Days = .month
    var extras: [CmsFormChoice] = []
    @Binding var selection: String
    var disabled: Bool = false

    private static let numbers: Set<String> = Set((1...31).map(String.init))

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch days {
            case .month: month
            case .dates(let dates, let legend): calendar(dates, legend: legend)
            case .unknown: EmptyView()
            }
            ForEach(extras.filter { !Self.numbers.contains($0.value) }) { option in
                CmsPillChoice(theme: theme, label: option.label, selected: selection == option.value) {
                    selection = option.value
                }
            }
        }
        .disabled(disabled)
        .cmsInspectorID("Cms.recordForm.dayGrid")
    }

    private var month: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !label.isEmpty {
                Text(label)
                    .font(theme.lettered(.formLabel, theme.font(size: 13, weight: .medium)))
                    .foregroundStyle(theme.formLabel(theme.textSecondary))
            }
            VStack(spacing: 8) {
                ForEach(Array(stride(from: 1, through: 29, by: 7)), id: \.self) { first in
                    HStack(spacing: 6) {
                        ForEach(first..<first + 7, id: \.self) { day in
                            if day <= 31 {
                                numbered(day)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 36)
                            }
                        }
                    }
                }
            }
        }
    }

    private func numbered(_ day: Int) -> some View {
        let value = String(day)
        let selected = selection == value
        return Button { selection = value } label: {
            Text(value)
                .font(theme.font(size: 14, weight: selected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.white : theme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    Circle()
                        .fill(selected ? theme.formSelected(theme.accent) : theme.surfaceMuted.opacity(0.6))
                        .frame(width: 36, height: 36)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Day \(day)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func calendar(_ dates: CmsDayGridDates, legend: String?) -> some View {
        let first = CmsCalendar.current.firstWeekday
        let symbols = CmsCalendar.current.veryShortStandaloneWeekdaySymbols
        let chosen = dates.days.firstIndex { $0.number == selection }
        return VStack(alignment: .leading, spacing: 10) {
            Text(dates.title().localizedUppercase)
                .font(theme.font(.caption, weight: .semibold))
                .foregroundStyle(theme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { at in
                    Text(symbols[(first - 1 + at) % 7])
                        .font(theme.font(.caption, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                        .accessibilityHidden(true)
                }
                ForEach(0..<dates.blanks(firstWeekday: first), id: \.self) { _ in Color.clear.frame(height: 40) }
                ForEach(Array(dates.days.enumerated()), id: \.element.id) { index, day in
                    let selected = index == chosen
                    Button { selection = day.number } label: {
                        face(day, bold: selected, ink: selected ? .white : theme.textPrimary)
                            .background {
                                if selected {
                                    Circle().fill(theme.formSelected(theme.accent)).padding(2)
                                } else if let chosen, index < chosen {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.formSelected(theme.accent).opacity(0.12))
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(CmsDayGridDates.spoken(day))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                face(dates.last, bold: true, ink: theme.textPrimary)
                    .accessibilityLabel(CmsDayGridDates.spoken(dates.last))
            }
            if let legend {
                HStack(spacing: 6) {
                    Circle().fill(theme.formSelected(theme.accent)).frame(width: 12, height: 12)
                    Text(legend).font(theme.lettered(.formHint, theme.font(.caption))).foregroundStyle(theme.formHint(theme.textSecondary))
                }
                .accessibilityHidden(true)
            }
        }
        .cmsInspectorID("Cms.recordForm.dayGrid.dates")
    }

    private func face(_ day: CmsDayGridDates.Day, bold: Bool, ink: Color) -> some View {
        Text(day.number)
            .font(theme.font(size: 14, weight: bold ? .bold : .medium))
            .monospacedDigit()
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
    }
}

/// One of a few choices as a full-width capsule, filled when it is the chosen one.
struct CmsPillChoice: View {
    let theme: CmsPortalTheme
    let label: String
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Text(label)
                .font(theme.font(.subheadline, weight: .semibold, size: 14))
                .foregroundStyle(selected ? Color.white : theme.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? theme.formSelected(theme.accent) : theme.paper, in: Capsule())
                .overlay(Capsule().stroke(selected ? theme.formSelected(theme.accent) : theme.divider, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A whole number changed one at a time (`look: "stepper"`): its label, the number and two round buttons. It
/// starts at the least it may be, so what is shown is what a save sends.
struct CmsStepperField: View {
    let theme: CmsPortalTheme
    let label: String
    @Binding var text: String
    /// The least and most it may be. While `least` is unknown, a blank number stays blank.
    let least: Int?
    let most: Int?
    var disabled = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var value: Int? { Int(text.trimmingCharacters(in: .whitespaces)) }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(label)
                .font(theme.font(.headline, weight: .medium, size: 18))
                .foregroundStyle(theme.textPrimary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                Text(value.map(String.init) ?? "–")
                    .font(theme.font(.headline, weight: .bold, size: 18))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                HStack(spacing: 10) {
                    step("minus", "Decrease", enabled: value.map { $0 > least ?? 0 } ?? false) { (value ?? 0) - 1 }
                    step("plus", "Increase", enabled: value.map { $0 < most ?? .max } ?? true) { value.map { $0 + 1 } ?? least ?? 0 }
                }
            }
        }
        .disabled(disabled)
        .onAppear(perform: start)
        .onChange(of: least) { _, _ in start() }
        .accessibilityElement(children: .contain)
        .cmsInspectorID("Cms.recordForm.stepper")
    }

    private func start() {
        if text.isEmpty, let least { text = String(least) }
    }

    private func step(_ symbol: String, _ verb: String, enabled: Bool, to next: @escaping () -> Int) -> some View {
        Button { text = String(next()) } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold)) // theme-exempt: an SF Symbol's size, not text
                .foregroundStyle(enabled ? theme.accent : theme.textSecondary.opacity(0.4))
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(theme.divider, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("\(verb) \(label)")
        .accessibilityValue(text)
        .cmsInspectorID("Cms.recordForm.stepper.\(symbol)")
    }
}
