import SwiftUI

/// Periods that are the site's own and not the calendar's: a job's pay cycles. They are a query's rows, one each, with a column for the
/// first day, one for the last, and one that says which is under way: `cycles: { query, start, end, current }` on a report, and on the
/// row of a choice list that puts them in force. They are while the date parameter says `period: "cycle"` beside its two dates.
struct CmsReportCycles: Equatable {
    static let period = "cycle"

    /// Its days as `yyyy-MM-dd`, both in it.
    struct One: Equatable {
        let first: String
        let last: String
        let isCurrent: Bool

        /// What the shared date parameter holds while this one is shown.
        var parameter: CmsJSON {
            .object(["operator": .string("between"), "period": .string(CmsReportCycles.period), "start": .string(first), "end": .string(last)])
        }
    }

    let query: String
    private let start: String
    private let end: String
    private let current: String

    init?(_ raw: CmsJSON?) {
        guard let config = raw?.objectValue, let query = config.string("query"), !query.isEmpty else { return nil }
        self.query = query
        start = config.string("start") ?? "start_date"
        end = config.string("end") ?? "end_date"
        current = config.string("current") ?? "current"
    }

    /// The rows that are periods, in the order of time.
    func list(_ rows: [[String: CmsJSON]]) -> [One] {
        func day(_ value: CmsJSON?) -> String? { value?.stringValue.map { String($0.prefix(10)) }.flatMap { CmsDatePredicate.date(fromIso: $0) == nil ? nil : $0 } }
        return rows.compactMap { row -> One? in
            guard let first = day(row[start]), let last = day(row[end]), first <= last else { return nil }
            return One(first: first, last: last, isCurrent: row.bool(current) == true)
        }
        .sorted { $0.first < $1.first }
    }

    /// The one under way, else the last.
    static func underWay(_ list: [One]) -> One? { list.last(where: \.isCurrent) ?? list.last }

    /// The one `step` along from the one that starts on `first`.
    static func beside(_ first: String, _ step: Int, in list: [One]) -> One? {
        guard let at = list.firstIndex(where: { $0.first == first }), list.indices.contains(at + step) else { return nil }
        return list[at + step]
    }
}


/// A calendar that drives a report publishes a concrete inclusive selection.
/// The existing datePredicate projection converts the end into an exclusive
/// query bound. The preset survives paging, including non-Monday weeks.
struct CmsReportPeriod: Equatable {
    typealias Mode = CmsRangePredicateOperator
    enum Display { case days, months, grid, date }
    let mode: Mode
    let first: Date
    let last: Date
    let calendar: Calendar
    /// One of the site's own periods (`CmsReportCycles`): dates, as a chosen range has, that are stepped through as months are.
    var isCycle = false

    init(_ mode: Mode, at date: Date, through end: Date? = nil, calendar: Calendar) {
        self.calendar = calendar
        let day = calendar.startOfDay(for: date)
        let component: Calendar.Component
        switch mode {
        case .between:
            let other = calendar.startOfDay(for: end ?? day)
            self.mode = .between
            first = min(day, other)
            last = max(day, other)
            return
        case .thisWeek: component = .weekOfYear
        case .thisYear: component = .year
        case .today: component = .day
        default: component = .month
        }
        self.mode = component == .month ? .thisMonth : mode
        let span = calendar.dateInterval(of: component, for: day)
        first = span?.start ?? day
        last = span.flatMap { calendar.date(byAdding: .day, value: -1, to: $0.end) } ?? day
    }

    init(parameter: CmsJSON?, calendar: Calendar, now: Date = Date(), resetRelative: Bool = false) {
        let raw = parameter?.objectValue
        let op = raw?.string("operator").flatMap(Mode.init(rawValue:)) ?? .thisMonth
        // One left from before is over, or another job's: a fresh start is on the month.
        let cycle = op == .between && raw?.string("period") == CmsReportCycles.period
        if cycle, resetRelative { self.init(.thisMonth, at: now, calendar: calendar); return }
        let mode = op == .between ? raw?.string("period").flatMap(Mode.init(rawValue:)) ?? .between : op
        let start = raw?.string("start").flatMap(CmsDatePredicate.date(fromIso:))
        let end = raw?.string("end").flatMap(CmsDatePredicate.date(fromIso:))
        let useSaved = op == .between && (mode == .between || !resetRelative)
        self.init(mode, at: useSaved ? start ?? now : now, through: end, calendar: calendar)
        isCycle = cycle
    }

    var parameter: CmsJSON {
        var value: [String: CmsJSON] = ["operator": .string("between"),
                                         "start": .string(CmsDatePredicate.iso(first)),
                                         "end": .string(CmsDatePredicate.iso(last))]
        if isCycle { value["period"] = .string(CmsReportCycles.period) } else if mode != .between { value["period"] = .string(mode.rawValue) }
        return .object(value)
    }

    var dayCount: Int { (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1 }

    /// A fixed interval may use a different day action and markers from a
    /// paged report. Keep these overrides local to an explicit range.
    func customRange(in report: [String: CmsJSON]?) -> [String: CmsJSON]? {
        mode == .between && !isCycle ? report?.object("customRange") : nil
    }

    func today(in report: [String: CmsJSON], now: Date = Date()) -> Self {
        if customRange(in: report)?.bool("keepOnToday") == true { return self }
        return Self(mode == .between ? .thisMonth : mode, at: now, calendar: calendar)
    }

    func pickerValue(in report: [String: CmsJSON]) -> CmsJSON? {
        customRange(in: report)?.bool("pickerStartsToday") == true ? nil : parameter
    }

    var display: Display {
        switch mode {
        case .thisYear: return .months
        case .thisWeek: return .days
        case .today: return .date
        case .between: return isCycle && dayCount < 40 ? .grid : dayCount <= 7 ? .days : dayCount >= 40 ? .months : .grid
        default: return .grid
        }
    }

    func moved(_ amount: Int) -> Self {
        let component: Calendar.Component
        switch mode {
        case .today: component = .day
        case .thisWeek: component = .weekOfYear
        case .thisYear: component = .year
        case .thisMonth: component = .month
        default: return self
        }
        let date = calendar.date(byAdding: component, value: amount, to: first) ?? first
        return Self(mode, at: date, calendar: calendar)
    }

    var title: String {
        let f = DateFormatter()
        f.calendar = calendar
        switch mode {
        case .thisYear: f.dateFormat = "yyyy"
        case .today: f.dateFormat = "EEEE, d MMMM yyyy"
        case .thisWeek: f.dateFormat = "dd MMM"
        case .between: f.dateFormat = "dd MMMM yyyy"
        default: f.dateFormat = "MMMM yyyy"
        }
        if mode == .thisWeek || mode == .between {
            return f.string(from: first) + " - " + f.string(from: last)
        }
        return f.string(from: first)
    }

    /// Only build the few week rows intersecting a short custom range.
    var weeks: [[Date]] {
        guard display == .grid, let start = calendar.dateInterval(of: .weekOfYear, for: first)?.start else { return [] }
        let n = (calendar.dateComponents([.day], from: start, to: last).day ?? 0) / 7
        return (0...n).map { week in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0, to: start) }
        }
    }

    /// A filtered series keeps its own slot even on days or months without a value.
    /// This keeps the position and colour of each category stable along the chart.
    struct Series {
        struct Item {
            let value: String
            let label: String
            let color: String?
        }

        let column: String
        let items: [Item]

        init?(_ config: [String: CmsJSON], params: [String: CmsJSON]) {
            guard let column = config.string("column"), !column.isEmpty,
                  let definitions = config["items"]?.arrayValue, !definitions.isEmpty else { return nil }
            let filter = config.string("filterParam").flatMap { params[$0]?.objectValue }
            // A listSelector publishes its selected values as one comma-joined
            // string. A multi-value parameter instead sends a typed array.
            let selection: [String]
            if let values = filter?["values"]?.arrayValue {
                selection = values.compactMap(\.stringValue)
            } else {
                selection = (filter?.string("value") ?? "").split(separator: ",").map(String.init)
            }
            var keys = Set<String>()
            var items: [Item] = []
            for definition in definitions {
                guard let fields = definition.objectValue, let key = fields.string("value"),
                      !key.isEmpty, keys.insert(key).inserted else { return nil }
                if selection.isEmpty || selection.contains(key) {
                    items.append(Item(value: key, label: fields.string("label") ?? key, color: fields.string("color")))
                }
            }
            self.column = column
            self.items = items
        }
    }

    struct Bucket: Equatable, Identifiable {
        let id: Date
        let label: String
        let values: [Double]
        var value: Double { values.reduce(0, +) }

        func description(series: [Series.Item]) -> String {
            let amounts = zip(series, values).compactMap { item, amount in
                amount == 0 ? nil : "\(item.label) \(amount.formatted())"
            }
            return label + " " + (amounts.isEmpty ? value.formatted() : amounts.joined(separator: ", "))
        }
    }

    func buckets(rows: [[String: CmsJSON]], dateColumn: String, valueColumn: String,
                 series: Series? = nil) -> [Bucket] {
        guard display == .days || display == .months else { return [] }
        let component: Calendar.Component = display == .days ? .day : .month
        guard let base = calendar.dateInterval(of: component, for: first)?.start else { return [] }
        // Keep multi-year custom ranges readable with annual groups.
        let group: Calendar.Component = component == .month &&
            (calendar.dateComponents([.month], from: base, to: last).month ?? 0) >= 12 ? .year : component
        let empty = Array(repeating: 0.0, count: series?.items.count ?? 1)
        var totals: [Date: [Double]] = [:]
        for row in rows {
            guard let text = row.string(dateColumn), let day = CmsDatePredicate.date(fromIso: text),
                  (first...last).contains(day), let value = CmsChartData.numeric(row[valueColumn]),
                  let start = calendar.dateInterval(of: group, for: day)?.start else { continue }
            let index: Int
            if let series {
                guard let key = row.string(series.column),
                      let match = series.items.firstIndex(where: { $0.value == key }) else { continue }
                index = match
            } else {
                index = 0
            }
            totals[start, default: empty][index] += value
        }
        let f = DateFormatter()
        f.calendar = calendar
        f.dateFormat = group == .year ? "yyyy" : group == .month ? "MMM" : "EEE"
        guard let origin = calendar.dateInterval(of: group, for: first)?.start else { return [] }
        let count = calendar.dateComponents([group], from: origin, to: last).value(for: group) ?? 0
        return (0...count).compactMap { index in
            guard let date = calendar.date(byAdding: group, value: index, to: origin) else { return nil }
            return Bucket(id: date, label: f.string(from: date), values: totals[date] ?? empty)
        }
    }
}

/// A small inline plot in the same colour scheme as the calendar. Missing
/// dates retain their place on the axis, even with no matching records.
struct CmsReportBars: View {
    let buckets: [CmsReportPeriod.Bucket]
    let horizontal: Bool
    let unit: String
    let tint: Color
    let minimum: Double
    let series: [CmsReportPeriod.Series.Item]
    let colors: [Color]
    let theme: CmsPortalTheme

    var body: some View {
        let steps = horizontal ? 6 : 3
        let peak = max(1, minimum, buckets.compactMap { $0.values.max() }.max() ?? 0)
        let increment = ceil(peak / Double(steps))
        let limit = increment * Double(steps)
        VStack(spacing: 6) {
            if !horizontal { Text(unit).frame(maxWidth: .infinity, alignment: .trailing) }
            Canvas { context, size in
                let box = CGRect(x: horizontal ? 42 : 10, y: 8, width: max(1, size.width - 62), height: size.height - 30)
                for index in 0...steps {
                    let t = CGFloat(index) / CGFloat(steps)
                    let x = box.minX + t * box.width
                    let y = box.maxY - t * box.height
                    var line = Path()
                    line.move(to: horizontal ? CGPoint(x: x, y: box.minY) : CGPoint(x: box.minX, y: y))
                    line.addLine(to: horizontal ? CGPoint(x: x, y: box.maxY) : CGPoint(x: box.maxX, y: y))
                    context.stroke(line, with: .foreground, lineWidth: index == 0 ? 1 : 0.3)
                    let label = Text((increment * Double(index)).formatted()).font(theme.font(.caption))
                    context.draw(label, at: horizontal ? CGPoint(x: x, y: box.maxY + 13) : CGPoint(x: box.maxX + 12, y: y))
                }
                let spacing = (horizontal ? box.height : box.width) / CGFloat(max(1, buckets.count))
                for (index, point) in buckets.enumerated() {
                    let offset = (CGFloat(index) + 0.5) * spacing
                    let label = Text(point.label).font(theme.font(.caption))
                    let place = horizontal ? CGPoint(x: box.minX - 22, y: box.minY + offset)
                                           : CGPoint(x: box.minX + offset, y: box.maxY + 13)
                    context.draw(label, at: place)
                    let count = max(1, point.values.count)
                    let slot = spacing * 0.6 / CGFloat(count)
                    let width = min(slot * 0.8, count == 1 ? 12 : count == 2 ? 7 : 4)
                    for (i, value) in point.values.enumerated() where value > 0 {
                        let scale = CGFloat(value / limit)
                        let bar: CGRect
                        if horizontal {
                            let h = series.isEmpty ? 12 : width
                            let y = place.y + (CGFloat(i) - CGFloat(count - 1) / 2) * slot
                            bar = CGRect(x: box.minX, y: y - h / 2, width: box.width * scale, height: h)
                        } else {
                            let w = series.isEmpty ? 16 : width
                            let x = place.x + (CGFloat(i) - CGFloat(count - 1) / 2) * slot
                            bar = CGRect(x: x - w / 2, y: box.maxY - box.height * scale,
                                         width: w, height: box.height * scale)
                        }
                        let color = colors.indices.contains(i) ? colors[i] : tint
                        context.fill(Path(roundedRect: bar, cornerRadius: series.isEmpty ? 3 : 2), with: .color(color))
                    }
                }
            }
            .frame(height: horizontal ? 395 : 184)
            if horizontal { Text(unit).font(theme.font(.subheadline, weight: .medium)) }
        }
        .font(theme.font(.caption))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unit)
        .accessibilityValue(buckets.map { $0.description(series: series) }.joined(separator: ", "))
    }
}
