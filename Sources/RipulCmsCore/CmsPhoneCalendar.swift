import Foundation

/// An event of the calendar on a person's phone.
public struct CmsCalendarEvent: Identifiable, Equatable, Sendable {
    /// One for each time a repeating event happens.
    public let id: String
    public let title: String
    public let start, end: Date
    public let place: String?
    /// The calendar it is in, e.g. "Work".
    public let calendar: String

    public init(id: String, title: String, start: Date, end: Date, place: String? = nil, calendar: String = "") {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.place = place
        self.calendar = calendar
    }
}

/// Where the events come from: Apple's calendar (`CmsDeviceCalendar` in the SDK's `RipulCalendar`), or made-up ones.
public protocol CmsCalendarSource: Sendable {
    /// Nil until the person has been asked.
    var allowed: Bool? { get }
    func ask() async -> Bool
    /// The events with a start and an end that begin between these two, in any order. All-day ones have neither.
    func events(from: Date, to: Date) async -> [CmsCalendarEvent]
    /// The calendars a copy can go to (`portalConfig.calendarCopies`). None where this only reads, and then no copies are offered.
    func places() async -> [CmsCalendarPlace]
    /// Makes, changes and takes out copies, a new one in this calendar or in the phone's own choice. What came of each, by its key.
    func make(_ changes: [CmsCalendarChange], in place: String?) async -> [String: CmsCalendarOutcome]
    /// Whether it can.
    var copies: Bool { get }
}

public extension CmsCalendarSource {
    var copies: Bool { false }
    func places() async -> [CmsCalendarPlace] { [] }
    func make(_ changes: [CmsCalendarChange], in place: String?) async -> [String: CmsCalendarOutcome] { [:] }
}

/// `phoneCalendar` on a `list` input (docs/architecture/cmsRecordForm.md): its items are events the person picks from the
/// calendar on their phone.
///
///     { "name": "events", "type": "list", "required": true, "listSubmitLabel": "Import {count} selected",
///       "phoneCalendar": { "from": "from", "to": "to",
///         "known": { "querySlug": "entries", "params": { "from": "{from}", "to": "{to}" }, "label": "{status} in {job}" } } }
public struct CmsPhoneCalendarSpec: Codable, Equatable {
    /// The inputs with the first and the last day.
    public var from, to: String
    /// An event longer than this is shown and can't be picked, e.g. 24 where each becomes a shift.
    public var maxHours: Double?
    public var known: Known?

    /// What the site has over those days already. An event with the same start and end is marked with its words, and can't
    /// be picked again. So is one sent on from this phone whose times were put right afterwards, while the site has
    /// something over it.
    public struct Known: Codable, Equatable {
        public var querySlug: String
        public var params: [String: String]?
        /// The columns with when each one starts and ends, `start` and `end` unless named.
        public var start, end: String?
        public var label: String?
        /// The words of a switch that leaves them out of the list, e.g. "Hide what I've added already". No switch without it.
        public var hide: String?
    }
}

/// What the list shows and gives the form, with no phone in it.
package enum CmsPhoneCalendar {
    package struct Day: Identifiable, Equatable {
        /// `2026-12-24`
        package let id: String
        package let start: Date
        package let events: [CmsCalendarEvent]
    }
    /// Why an event can't be picked: the site has it already, or it is too long.
    package struct Closed: Equatable {
        package let why: String
        package let known: Bool
    }

    /// "3 events · 2 added": the events on show, and how many of them the site has already.
    package static func count(_ events: Int, added: Int, hidden: Bool) -> String {
        (events == 1 ? "1 event" : "\(events) events") + (added == 0 ? "" : " · \(added) added" + (hidden ? ", hidden" : ""))
    }

    /// The first moment of one day and the last of another, as a date input gives them. Nil when they are the wrong way round.
    package static func range(_ from: String?, _ to: String?, calendar: Calendar = CmsCalendar.current) -> (from: Date, to: Date)? {
        guard let first = moment(from, calendar), let last = moment(to, calendar), first <= last,
              let after = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) else { return nil }
        return (calendar.startOfDay(for: first), after)
    }

    /// Day by day, in order: the events that have every word looked for in their title, place or calendar.
    package static func days(_ events: [CmsCalendarEvent], matching search: String = "", calendar: Calendar = CmsCalendar.current) -> [Day] {
        let words = plain(search).split(separator: " ")
        let found = words.isEmpty ? events : events.filter { event in
            let text = plain([event.title, event.place ?? "", event.calendar].joined(separator: " "))
            return words.allSatisfy { text.contains($0) }
        }
        return Dictionary(grouping: found) { calendar.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }.map { day, events in
            Day(id: stamp(day, calendar).day, start: day, events: events.sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) })
        }
    }

    /// A picked event as the form sends it. Times are the person's own, as they read them on the phone.
    package static func item(_ event: CmsCalendarEvent, calendar: Calendar = CmsCalendar.current) -> [String: CmsJSON] {
        let start = stamp(event.start, calendar), end = stamp(event.end, calendar)
        return ["id": .string(event.id), "title": .string(event.title), "place": event.place.map(CmsJSON.string) ?? .null,
                "calendar": .string(event.calendar), "day": .string(start.day), "start": .string(start.time),
                "end_day": .string(end.day), "end": .string(end.time)]
    }

    /// The events that can't be picked, by their id. `sent` has the ones that went on from this phone before.
    package static func closed(_ events: [CmsCalendarEvent], rows: [[String: CmsJSON]] = [], sent: Set<String> = [],
                               spec: CmsPhoneCalendarSpec, calendar: Calendar = CmsCalendar.current) -> [String: Closed] {
        let there = spec.known.map { known in rows.compactMap { entry($0, known, calendar) } } ?? []
        let exact = Dictionary(there.map { (key($0.start, $0.end), $0.words) }, uniquingKeysWith: { first, _ in first })
        var closed = [String: Closed]()
        for event in events {
            if let words = exact[key(event.start, event.end)]
                ?? (sent.contains(event.id) ? there.first { $0.start < event.end && $0.end > event.start }?.words : nil) {
                closed[event.id] = .init(why: words, known: true)
            } else if let most = spec.maxHours, event.end.timeIntervalSince(event.start) > most * 3600 {
                closed[event.id] = .init(why: "Longer than \(most.formatted()) hours", known: false)
            }
        }
        return closed
    }

    private static func entry(_ row: [String: CmsJSON], _ spec: CmsPhoneCalendarSpec.Known,
                              _ calendar: Calendar) -> (start: Date, end: Date, words: String)? {
        guard let start = moment(CmsPrimitives.text(row[spec.start ?? "start"]), calendar),
              let end = moment(CmsPrimitives.text(row[spec.end ?? "end"]), calendar) else { return nil }
        let words = spec.label.flatMap { CmsPrimitives.fill($0) { column, _ in CmsPrimitives.text(CmsPrimitives.rowValue(row, column)) } }
        return (start, end, words ?? "")
    }

    private static func key(_ start: Date, _ end: Date) -> String {
        "\(Int((start.timeIntervalSince1970 / 60).rounded(.down)))-\(Int((end.timeIntervalSince1970 / 60).rounded(.down)))"
    }
    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }

    static func stamp(_ date: Date, _ calendar: Calendar) -> (day: String, time: String) {
        let p = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return (String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0), String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0))
    }

    /// `2026-12-24`, `2026-12-24T09:00` as somebody's clock says it, or a moment with its zone.
    private static func moment(_ text: String?, _ calendar: Calendar) -> Date? {
        guard let text, text.count >= 10 else { return nil }
        if text.dropFirst(16).contains(where: { "Z+-".contains($0) }) { return zoned.lazy.compactMap { try? $0.parse(text) }.first }
        let parts = text.prefix(16).split(whereSeparator: { "-T: ".contains($0) }).map { Int($0) }
        guard parts.count >= 3, let y = parts[0], let m = parts[1], let d = parts[2] else { return nil }
        let time = parts.count >= 5 ? (parts[3] ?? 0, parts[4] ?? 0) : (0, 0)
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: time.0, minute: time.1))
    }
    private static let zoned = [Date.ISO8601FormatStyle(includingFractionalSeconds: true), .init(includingFractionalSeconds: false)]
}

/// The events that went on from this phone to a site, so each is still marked when its times are put right there.
package actor CmsSentEvents {
    package static let shared = CmsSentEvents()
    private let store: UserDefaults

    package init(_ store: UserDefaults = .standard) { self.store = store }

    /// By an event's id, the day it is on.
    private func days(_ site: String) -> [String: String] { store.dictionary(forKey: Self.key(site)) as? [String: String] ?? [:] }
    private static func key(_ site: String) -> String { "io.ripul.calendar.sent." + site }

    package func ids(_ site: String) -> Set<String> { Set(days(site).keys) }

    /// The picked events of a form that was sent. One is forgotten a year or so after its day.
    package func add(_ items: [[String: CmsJSON]], site: String, now: Date = Date()) {
        let oldest = CmsPhoneCalendar.stamp(now.addingTimeInterval(-400 * 86_400), CmsCalendar.current).day
        var sent = days(site)
        for item in items { if let id = item.string("id") { sent[id] = item.string("day") } }
        store.set(sent.filter { $0.value >= oldest }, forKey: Self.key(site))
    }
}
