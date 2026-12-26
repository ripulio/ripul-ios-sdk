import SwiftUI

/// A shared, two-tap range picker. The owning parameter changes only on Done.
struct CmsCalendarRangePicker: View {
    @Environment(\.dismiss) private var dismiss
    let tint: Color
    let accent: Color
    let theme: CmsPortalTheme
    let save: (Date, Date) -> Void
    private let calendar: Calendar
    private let origin: Date
    @State private var start: Date?
    @State private var end: Date?
    @State private var firstMonth = -12
    @State private var lastMonth = 12

    init(value: CmsJSON?, tint: Color, accent: Color, theme: CmsPortalTheme, save: @escaping (Date, Date) -> Void) {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        calendar = cal
        let active = CmsReportPeriod(parameter: value, calendar: cal)
        let day = active.mode == .between ? active.first : cal.startOfDay(for: Date())
        origin = cal.dateInterval(of: .month, for: day)?.start ?? day
        _start = State(initialValue: day)
        _end = State(initialValue: active.mode == .between && active.last != day ? active.last : nil)
        self.tint = tint
        self.accent = accent
        self.theme = theme
        self.save = save
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                summary
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { day in
                        Text(calendar.shortStandaloneWeekdaySymbols[(day + 1) % 7].uppercased())
                            .font(theme.font(.caption2, weight: .bold))
                            .frame(maxWidth: .infinity)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                ScrollViewReader { proxy in
                    List {
                        Button("Earlier months") { firstMonth -= 12 }
                        ForEach(firstMonth...lastMonth, id: \.self) { offset in
                            if let month = calendar.date(byAdding: .month, value: offset, to: origin) {
                                monthGrid(month)
                                    .listRowInsets(EdgeInsets())
                                    .listRowSeparator(.hidden)
                                    .id(offset)
                            }
                        }
                        Button("Later months") { lastMonth += 12 }
                    }
                    .listStyle(.plain)
                    .onAppear { proxy.scrollTo(0, anchor: .top) }
                }
            }
            .padding(.horizontal, 12)
            .cmsSiteLettering(theme)
            .navigationTitle("Choose range")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let start { save(start, end ?? start) }
                        dismiss()
                    }
                    .disabled(start == nil)
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .tint(tint)
    }

    private var summary: some View {
        HStack {
            Spacer()
            if let start {
                let showYear = end.map { !calendar.isDate(start, equalTo: $0, toGranularity: .year) } ?? false
                let format = showYear ? CmsCalendar.style.day().month(.wide).year()
                                      : CmsCalendar.style.day().month(.wide)
                Text(start.formatted(format) + (end.map { " – " + $0.formatted(format) } ?? ""))
                    .font(theme.font(.headline, weight: .semibold)).foregroundStyle(accent).minimumScaleFactor(0.8)
            } else {
                Text("Choose dates").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 38)
        .overlay(alignment: .trailing) {
            Button { start = nil; end = nil } label: {
                Image(systemName: "xmark.circle").font(.title3).foregroundStyle(.secondary).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Clear dates")
        }
        .frame(minHeight: 40)
    }

    private func monthGrid(_ month: Date) -> some View {
        let weeks = CmsReportPeriod(.thisMonth, at: month, calendar: calendar).weeks
        return VStack(alignment: .leading, spacing: 0) {
            Text(month, format: .dateTime.month(.wide).year())
                .font(theme.font(.subheadline)).padding(.vertical, 12).padding(.leading, 8)
            ForEach(weeks, id: \.self) { days in
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        if calendar.isDate(day, equalTo: month, toGranularity: .month) {
                            cell(day)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(height: 46)
            }
        }
        .padding(.bottom, 12)
    }

    private func cell(_ day: Date) -> some View {
        let selected = day == start || day == end
        let included = start.map { a in end.map { a <= day && day <= $0 } ?? false } ?? false
        return Button {
            if let a = start, end == nil, day != a {
                start = min(a, day)
                end = max(a, day)
            } else {
                start = day
                end = nil
            }
        } label: {
            Text(day, format: .dateTime.day())
                .font(theme.font(.subheadline))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if included {
                        HStack(spacing: 0) {
                            (day == start ? Color.clear : tint.opacity(0.2))
                            (day == end ? Color.clear : tint.opacity(0.2))
                        }
                        .frame(height: 38)
                    }
                    if selected { Circle().fill(tint) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(CmsCalendar.style(date: .complete, time: .omitted)))
        .accessibilityAddTraits(selected || included ? .isSelected : [])
    }
}
