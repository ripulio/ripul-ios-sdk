import Foundation

/// A list of local clock ranges, each repeated on a set of calendar days.
/// Keep clock times separate from dates until the receiving app expands them.
/// A duration list, when supplied, applies to each occurrence of its own row.
public struct CmsTimeRanges: Codable, Equatable {
    public var daysTitle: String
    public var durationLabel: String
    public var editDurationLabel: String?
    public var durations: CmsDurationList? {
        get { heldDurations?.value }
        set { heldDurations = newValue.map(CmsHeld.value) }
    }
    /// Set to explain a conflict and mark both rows when Save is pressed.
    public var overlapTitle: String?
    public var submitOne: String?
    public var submitMany: String?
    /// Optional per-occurrence delivery through the bound operation library.
    public var batch: CmsRangeBatchSpec?
    /// Hours kept to use again, to start a row from.
    public var saved: Saved? {
        get { heldSaved?.value }
        set { heldSaved = newValue.map(CmsHeld.value) }
    }

    private var heldDurations: CmsHeld<CmsDurationList>?
    private var heldSaved: CmsHeld<Saved>?
    private enum CodingKeys: String, CodingKey {
        case daysTitle, durationLabel, editDurationLabel, heldDurations = "durations", overlapTitle, submitOne, submitMany, batch
        case heldSaved = "saved"
    }

    public struct Saved: Codable, Equatable {
        /// Each row is a copy: `id`, `name`, an `icon` and a `color` for its tile, its times and its durations.
        public var querySlug: String
        /// The query's parameters, templates over the form's values. It waits until each has one.
        public var params: [String: String]?
        /// The button's words.
        public var label: String?
        /// The line under each name, a template over its row.
        public var description: String?
        /// Its columns: `starts_at`, `ends_at` and `breaks` unless they are named.
        public var start: String?
        public var end: String?
        public var durations: String?
    }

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

    /// The row a copy gives, its times as clocks, and those of its durations too, for whoever puts the row on its days. Nil when it
    /// has no times.
    func row(from copy: [String: CmsJSON], calendar: Calendar = CmsCalendar.current) -> [String: CmsJSON]? {
        func clock(_ value: CmsJSON?) -> CmsJSON? {
            guard let text = value?.stringValue, let time = CmsActionForm.parseTimestamp(text) else { return nil }
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return .string(String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
        }
        let columns = saved
        guard let start = clock(copy[columns?.start ?? "starts_at"]), let end = clock(copy[columns?.end ?? "ends_at"]) else { return nil }
        var row = ["start": start, "end": end]
        let kept = (copy[columns?.durations ?? "breaks"]?.arrayValue ?? []).compactMap(\.objectValue).map { item in
            var duration = item
            duration["id"] = nil // new to this list
            for key in [durations?.startField, durations?.endField].compactMap({ $0 }) { duration[key] = clock(item[key]) }
            return CmsJSON.object(duration)
        }
        if durations != nil, !kept.isEmpty { row["durations"] = .array(kept) }
        return row
    }

    /// The rows with one more: in place of the last while that has no times and no durations, its days kept.
    static func adding(_ row: [String: CmsJSON], to rows: CmsListItems) -> CmsListItems {
        guard let last = rows.last, last["start"] == nil, last["end"] == nil,
              last["durations"]?.arrayValue?.isEmpty != false else { return rows + [row] }
        return rows.dropLast() + [last.merging(row) { $1 }]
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
            format.dateFormat = CmsClock.pattern("HH:mm")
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

/// A setting held away from what it belongs to. A form copies its inputs onto the stack over and over (`CmsFormStackTests`), so
/// what few of them have, and is large, is held like this.
indirect enum CmsHeld<Value: Codable & Equatable>: Codable, Equatable {
    case value(Value)

    init(from decoder: Decoder) throws { self = .value(try Value(from: decoder)) }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    var value: Value { switch self { case .value(let value): return value } }
}
