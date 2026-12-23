import Foundation

/// A list of local clock ranges, each repeated on a set of calendar days.
/// Keep clock times separate from dates until the receiving app expands them.
/// A duration list, when supplied, applies to each occurrence of its own row.
public struct CmsTimeRanges: Codable, Equatable {
    public var daysTitle: String
    public var durationLabel: String
    public var editDurationLabel: String?
    public var durations: CmsDurationList?
    /// Set to explain a conflict and mark both rows when Save is pressed.
    public var overlapTitle: String?
    public var submitOne: String?
    public var submitMany: String?
    /// Optional per-occurrence delivery through the bound operation library.
    public var batch: CmsRangeBatchSpec?

    public init(daysTitle: String, durationLabel: String = "Add duration", durations: CmsDurationList? = nil,
                editDurationLabel: String? = nil, overlapTitle: String? = nil,
                submitOne: String? = nil, submitMany: String? = nil) {
        self.daysTitle = daysTitle
        self.durationLabel = durationLabel
        self.editDurationLabel = editDurationLabel
        self.durations = durations
        self.overlapTitle = overlapTitle
        self.submitOne = submitOne
        self.submitMany = submitMany
    }

    static func minute(_ clock: String?) -> Int? {
        guard let clock, clock.utf8.count == 5, clock.dropFirst(2).first == ":",
              let hour = Int(clock.prefix(2)), let minute = Int(clock.suffix(2)),
              (0..<24).contains(hour), (0..<60).contains(minute),
              clock == String(format: "%02d:%02d", hour, minute) else { return nil }
        return hour * 60 + minute
    }

    static func setClock(_ minute: Int, start: Bool, row: inout [String: CmsJSON]) {
        func clock(_ m: Int) -> CmsJSON { .string(String(format: "%02d:%02d", m / 60, m % 60)) }
        row[start ? "start" : "end"] = clock(minute)
        if start && row["end"] == nil { row["end"] = clock((minute + 60) % 1440) }
    }

    public static func hasTimes(_ row: [String: CmsJSON]) -> Bool {
        minute(row.string("start")) != nil && minute(row.string("end")) != nil
    }

    static func count(_ rows: CmsListItems) -> Int {
        rows.filter(hasTimes).reduce(0) { $0 + CmsDateSets.value(itemField: nil, $1["days"]).count }
    }

    func submitLabel(_ rows: CmsListItems) -> String? {
        let count = Self.count(rows)
        guard count > 0 else { return nil }
        return (count == 1 ? submitOne : submitMany)?.replacingOccurrences(of: "{count}", with: String(count))
    }

    struct Overlap {
        let indices: Set<Int>
        let message: String
    }

    /// In chronological order a first clash is always an adjacent pair.
    /// Compare the actual intervals so a night can clash with the next morning.
    static func firstOverlap(_ rows: CmsListItems) -> Overlap? {
        var slots: [(index: Int, span: Range<Date>)] = []
        for (index, row) in rows.enumerated() {
            for day in CmsDateSets.value(itemField: nil, row["days"]) {
                guard let span = interval(day: day, row: row) else { continue }
                slots.append((index, span))
            }
        }
        slots.sort { $0.span.lowerBound < $1.span.lowerBound }
        for (a, b) in zip(slots, slots.dropFirst()) where a.span.overlaps(b.span) {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_GB")
            format.dateFormat = "EEE d MMM"
            let day = format.string(from: b.span.lowerBound)
            format.dateFormat = "HH:mm"
            func times(_ span: Range<Date>) -> String {
                format.string(from: span.lowerBound) + "–" + format.string(from: span.upperBound)
            }
            return Overlap(indices: [a.index, b.index],
                           message: "\(times(a.span)) and \(times(b.span)) overlap on \(day). Change a time or a day to save.")
        }
        return nil
    }

    /// An end at or before the start means the next local day. Reject a
    /// non-existent wall time instead of silently moving it across a DST gap.
    public static func interval(day: String, row: [String: CmsJSON],
                                calendar: Calendar = Calendar(identifier: .gregorian)) -> Range<Date>? {
        guard let start = minute(row.string("start")), let end = minute(row.string("end")),
              let base = CmsDateSets.date(day, calendar: calendar),
              CmsDateSets.day(calendar.dateComponents([.year, .month, .day], from: base), calendar: calendar) == day,
              let last = calendar.date(byAdding: .day, value: end <= start ? 1 : 0, to: base) else { return nil }
        func moment(_ date: Date, _ m: Int) -> Date? {
            guard let result = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date,
                                             matchingPolicy: .strict),
                  calendar.isDate(result, inSameDayAs: date) else { return nil }
            return result
        }
        guard let from = moment(base, start), let to = moment(last, end), from < to else { return nil }
        return from..<to
    }
}
