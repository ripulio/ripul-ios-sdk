import Foundation

/// Describes an in-place editor for a list of durations stored in seconds. New
/// items are whole minutes; one a clock timed keeps the seconds it came with.
/// The item keys and both states of the toggle belong to the site.
public struct CmsDurationList: Codable, Equatable {
    public typealias Row = [String: CmsJSON]

    public let seconds: String
    public let flag: String
    public let offLabel: String
    public let onLabel: String
    public let presets: [Int]
    public let windowStart: String
    public let windowEnd: String
    public let startField: String
    public let endField: String
    public let startLabel: String
    public let endLabel: String
    public var timedDefaults: Row?
    public var popover: CmsPopoverOptions?
    public var question: Question?

    /// A yes or no asked, as the panel closes, about each item just added as a
    /// length alone with the switch off. Such an item then says its answer.
    public struct Question: Codable, Equatable {
        /// The item's field that keeps the answer.
        public var field: String
        public var text: String
        public var onLabel: String
        public var offLabel: String
        /// Asked and shown only while this holds, for an input or a computed value of the form.
        public var when: CmsShowWhen?
        /// Names an input or a computed value: the most minutes the items answered yes may
        /// come to together. One that takes them over it is answered no, with `limitMessage`.
        public var limit: String?
        public var limitMessage: String?

        public init(field: String, text: String, onLabel: String, offLabel: String,
                    when: CmsShowWhen? = nil, limit: String? = nil, limitMessage: String? = nil) {
            self.field = field; self.text = text; self.onLabel = onLabel; self.offLabel = offLabel
            self.when = when; self.limit = limit; self.limitMessage = limitMessage
        }
    }

    public init(seconds: String, flag: String, offLabel: String, onLabel: String, presets: [Int],
                windowStart: String, windowEnd: String, startField: String, endField: String,
                startLabel: String, endLabel: String, timedDefaults: Row? = nil, popover: CmsPopoverOptions? = nil,
                question: Question? = nil) {
        self.seconds = seconds
        self.flag = flag
        self.offLabel = offLabel
        self.onLabel = onLabel
        self.presets = presets
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.startField = startField
        self.endField = endField
        self.startLabel = startLabel
        self.endLabel = endLabel
        self.timedDefaults = timedDefaults
        self.popover = popover
        self.question = question
    }

    /// An item's own seconds.
    func length(_ row: Row) -> Int {
        max(0, Int(row[seconds]?.displayString ?? "") ?? 0)
    }

    /// Several items in the whole minutes they are shown as.
    func minutes(_ rows: [Row]) -> Int { rows.reduce(0) { $0 + length($1) } / 60 }

    func minutes(_ row: Row) -> Int { minutes([row]) }

    func range(_ row: Row) -> Range<Date>? {
        guard let start = row.string(startField).flatMap(Self.date), let end = row.string(endField).flatMap(Self.date),
              start <= end else { return nil }
        return start..<end
    }

    /// Items with times of their own, on the day their period has moved to and at the same hours. Nil with nothing to move.
    func moved(_ rows: [Row], from: Date, to: Date, calendar: Calendar = CmsCalendar.current) -> [Row]? {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
        guard days != 0, rows.contains(where: { range($0) != nil }) else { return nil }
        let iso = ISO8601DateFormatter()
        return rows.map { row in
            guard let time = range(row), let start = calendar.date(byAdding: .day, value: days, to: time.lowerBound) else { return row }
            return row.merging([startField: .string(iso.string(from: start)),
                                endField: .string(iso.string(from: start.addingTimeInterval(time.upperBound.timeIntervalSince(time.lowerBound))))]) { $1 }
        }
    }

    /// The service's own times carry a fraction of a second, those written here don't.
    private static func date(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: text) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        return iso.date(from: text)
    }

    /// An item that came with the record, rather than one added here.
    private func saved(_ row: Row) -> Bool { row["id"].map { $0 != .null } ?? false }

    func item(fields: [CmsActionInputDef], minutes: Int, enabled: Bool,
              time: Range<Date>? = nil, existing: Row? = nil) -> Row {
        var row = existing ?? [:]
        for field in fields where row[field.name] == nil { row[field.name] = field.defaultValue }
        if let time {
            let iso = ISO8601DateFormatter()
            row.merge(timedDefaults ?? [:]) { _, value in value }
            row[startField] = .string(iso.string(from: time.lowerBound))
            row[endField] = .string(iso.string(from: time.upperBound))
        }
        row[seconds] = .number(time.map { $0.upperBound.timeIntervalSince($0.lowerBound).rounded() } ?? Double(minutes) * 60)
        row[flag] = .bool(enabled)
        return row
    }

    /// Use the same checks on the draft and at submission. The parent window
    /// may have changed while this editor was closed. Adjacent ranges are fine.
    public func problem(in rows: [Row], from start: Date, to end: Date) -> String? {
        guard end > start else { return "Choose a later end time." }
        let window = start..<end
        var remaining = end.timeIntervalSince(start)
        var intervals: [Range<Date>] = []
        for row in rows {
            let length = Double(self.length(row))
            guard length > 0 || saved(row), row.bool(flag) != nil else { return "Check the duration and type of each item." }
            if row[startField] != nil || row[endField] != nil {
                guard let range = range(row), range.upperBound.timeIntervalSince(range.lowerBound) == length else {
                    return "Check the start, end and duration."
                }
                guard range.lowerBound >= window.lowerBound, range.upperBound <= window.upperBound else {
                    return "Choose times within the selected period."
                }
                guard !intervals.contains(where: { $0.overlaps(range) }) else { return "These times overlap another entry." }
                intervals.append(range)
            }
            remaining -= length
            if remaining < 0 { return "That’s longer than the time from start to end." }
        }
        return nil
    }

    /// The first item whose question is still open.
    func unanswered(_ rows: [Row], _ question: Question) -> Int? {
        rows.firstIndex { !saved($0) && asks($0) && $0.bool(question.field) == nil }
    }

    /// Whether the question is about this item: a length alone, with the switch off.
    func asks(_ row: Row) -> Bool { row[startField] == nil && row[endField] == nil && row.bool(flag) == false }

    /// Whether the items answered yes are together within the most they may cover.
    func fits(_ rows: [Row], _ question: Question, limit: Double?) -> Bool {
        guard let limit else { return true }
        return Double(rows.filter { asks($0) && $0.bool(question.field) == true }.reduce(0) { $0 + length($1) }) <= limit * 60
    }

    static func removal(_ row: Row, previous: [Row]) -> [Row] {
        guard let id = row["id"], id != .null else { return previous }
        return previous + [row]
    }

    static let customMinutes = 1...120

    /// Clearing the input reveals the current selection. Invalid edits leave it alone.
    static func acceptedMinuteText(_ text: String) -> String? {
        if text.isEmpty { return "" }
        guard text.allSatisfy({ $0.isNumber }), let minutes = Int(text),
              customMinutes.contains(minutes) else { return nil }
        return String(minutes)
    }
}

extension CmsActionInputDef {
    /// Unrelated or incomplete configurations keep the standard list editor.
    var durationTile: CmsDurationList? {
        guard type == "list", let spec = durationList, let fields,
              fields.contains(where: { $0.name == spec.seconds && $0.unit == "seconds" && $0.type == "integer" }),
              fields.contains(where: { $0.name == spec.flag && $0.type == "boolean" }),
              Set([spec.seconds, spec.flag, spec.startField, spec.endField]).count == 4,
              !spec.presets.isEmpty, spec.presets.count <= 5,
              Set(spec.presets).count == spec.presets.count,
              spec.presets.allSatisfy({ (1...1440).contains($0) }) else { return nil }
        return spec
    }
}
