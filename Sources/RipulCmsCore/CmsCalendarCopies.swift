import Foundation

/// `portalConfig.calendarCopies`: things of a person's own on the site, copied into the calendar on their phone: an event, a booking,
/// a class (docs/architecture/cmsCalendarCopies.md). This is what the site says of them, as the phone reads it.
public struct CmsCalendarCopies: Equatable, Sendable {
    /// Tells one kind from another: a form's switch and the setting name it.
    package var id: String
    package var query: String
    /// The column a row is known by.
    package var key: String
    package var title: String
    /// The columns with its start and its end.
    package var from, to: String
    package var notes, place: String
    /// How many days back the rows go. A copy that ended before that is left as it is once its row is gone.
    package var back: Int

    package init?(_ raw: CmsJSON?) {
        guard let o = raw?.objectValue, let query = o.string("query"), !query.isEmpty, let title = o.string("title"), !title.isEmpty,
              let from = o.string("from"), !from.isEmpty, let to = o.string("to"), !to.isEmpty else { return nil }
        self.query = query
        self.title = title
        self.from = from
        self.to = to
        id = o.string("id").flatMap { $0.isEmpty ? nil : $0 } ?? query
        key = o.string("key").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
        notes = o.string("notes") ?? ""
        place = o.string("place") ?? ""
        back = min(max(Int(o.double("back") ?? 0), 0), 366)
    }

    /// One of a kind: the first of two with the same name counts.
    package static func list(_ raw: CmsJSON?) -> [Self] {
        var seen = Set<String>()
        return (raw?.arrayValue ?? []).compactMap(Self.init).filter { seen.insert($0.id).inserted }
    }

    /// The rows as their copies would say them. One with no title or no times has none.
    package func says(_ rows: [[String: CmsJSON]]) -> [String: CmsCalendarCopy] {
        var out = [String: CmsCalendarCopy]()
        for row in rows {
            let known = CmsPrimitives.text(row[key])
            guard !known.isEmpty, out[known] == nil, let start = CmsTimeReminder.instant(row[from]), let end = CmsTimeReminder.instant(row[to]), end > start else { continue }
            func words(_ template: String) -> String {
                (CmsPrimitives.fill(template) { column, _ in CmsPrimitives.text(CmsPrimitives.rowValue(row, column)) } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let name = words(title)
            guard !name.isEmpty else { continue }
            out[known] = .init(title: name, start: start, end: end, notes: words(notes), place: words(place))
        }
        return out
    }
}

/// What a copy says in the calendar.
public struct CmsCalendarCopy: Codable, Equatable, Sendable {
    public let title: String
    public let start, end: Date
    public let notes, place: String

    public init(title: String, start: Date, end: Date, notes: String = "", place: String = "") {
        self.title = title
        self.start = start
        self.end = end
        self.notes = notes
        self.place = place
    }
}

/// A calendar a copy can go to: "Home", of "iCloud".
public struct CmsCalendarPlace: Identifiable, Equatable, Sendable {
    public let id, title, account: String
    /// Where the phone puts a new event by itself.
    public let isDefault: Bool

    public init(id: String, title: String, account: String = "", isDefault: Bool = false) {
        self.id = id
        self.title = title
        self.account = account
        self.isDefault = isDefault
    }

    package var words: String { account.isEmpty || account == title ? title : "\(title) \u{00B7} \(account)" }
}

/// One thing to do in the calendar.
public struct CmsCalendarChange: Equatable, Sendable {
    public let key: String
    /// The copy that is there and what it was left saying; nil for one that isn't made yet.
    public let event: String?
    public let said: CmsCalendarCopy?
    /// What it is to say, or nil to take it out.
    public let says: CmsCalendarCopy?
    /// Made again where the person has taken it out of their calendar: they asked for it just now.
    public let again: Bool

    public init(key: String, event: String?, said: CmsCalendarCopy?, says: CmsCalendarCopy?, again: Bool = false) {
        self.key = key
        self.event = event
        self.said = said
        self.says = says
        self.again = again
    }
}

/// What came of it.
public enum CmsCalendarOutcome: Equatable, Sendable {
    /// It is there, under this name.
    case there(String)
    /// It isn't there: taken out, by this or by the person.
    case gone
    /// The calendar wouldn't have it. It is tried again another time.
    case refused
}

/// What the phone remembers of the copies of one kind. Kept on the phone: a calendar's names mean nothing on another one.
package struct CmsCalendarBook: Codable, Equatable, Sendable {
    package struct Entry: Codable, Equatable, Sendable {
        /// Whether it is to have a copy.
        package var wanted: Bool
        /// The copy, and what it says.
        package var event: String?
        package var says: CmsCalendarCopy?
        /// The person has just asked for it.
        package var asked = false
        /// Its row was among those of whoever is signed in. Somebody else's say nothing of it.
        package var theirs = false
    }

    package var entries = [String: Entry]()
    /// New ones have a copy of their own accord.
    package var on = false
    /// The calendar they go to; nil for the phone's own choice.
    package var place: String?
    /// Turned on, and the rows not read since: what there is already was there before, and stays as it is.
    package var settling = false
    /// What the app before this one had copied has been taken over (`CmsEarlierApp`). Nil in a book from before there was any.
    package var adopted: Bool?

    package init() {}

    /// Nothing is read and nothing is done for a kind nobody uses.
    package var isUsed: Bool { on || entries.values.contains { $0.wanted || $0.event != nil } }

    package mutating func turn(on next: Bool) {
        guard next != on else { return }
        on = next
        settling = next
    }

    /// What the person said of one, as they saved it.
    package mutating func choose(_ key: String, _ wanted: Bool) {
        guard !key.isEmpty else { return }
        var entry = entries[key] ?? Entry(wanted: wanted)
        entry.wanted = wanted
        entry.asked = wanted
        entry.theirs = true
        entries[key] = entry
    }

    /// Takes over what the app before this one had copied, once: its copies by the rows they are of, whether new ones had one, and
    /// the calendar they went to. A row with no copy there stays without. What the person has set here stands.
    package mutating func adopt(_ links: [String: String], on: Bool, place: String?) {
        guard adopted != true else { return }
        adopted = true
        if !self.on, self.place == nil {
            self.place = place.flatMap { $0.isEmpty ? nil : $0 }
            turn(on: on)
        }
        for (key, event) in links where !key.isEmpty && !event.isEmpty && entries[key]?.event == nil && entries[key]?.asked != true {
            entries[key] = Entry(wanted: true, event: event)
        }
    }

    /// What a form's switch shows for one: as it was chosen, or as new ones have it.
    package func wants(_ key: String?) -> Bool {
        guard let key, !key.isEmpty, let entry = entries[key] else { return on }
        return entry.wanted
    }

    /// Nobody is signed in any more, or somebody else is. Their copies stay in the calendar, and are found again when they come back.
    package mutating func leave() {
        for key in entries.keys { entries[key]?.theirs = false }
    }

    /// The copies whose row is gone, for as long back as the rows go.
    package func missing(_ rows: [String: CmsCalendarCopy], back: Int, now: Date) -> Set<String> {
        let since = now.addingTimeInterval(-Double(back) * 86_400)
        return Set(entries.filter { key, entry in entry.theirs && entry.event != nil && rows[key] == nil && (entry.says?.end ?? .distantPast) > since }.keys)
    }

    /// What there is to do now that these rows have been read. `gone`: the ones to take out, looked at twice (`missing`).
    package mutating func plan(_ rows: [String: CmsCalendarCopy], gone: Set<String> = []) -> [CmsCalendarChange] {
        var out = [CmsCalendarChange]()
        for (key, says) in rows.sorted(by: { ($0.value.start, $0.key) < ($1.value.start, $1.key) }) {
            var entry = entries[key] ?? Entry(wanted: on && !settling)
            entry.theirs = true
            entries[key] = entry
            if entry.wanted {
                if entry.event == nil || entry.says != says || entry.asked { out.append(.init(key: key, event: entry.event, said: entry.says, says: says, again: entry.asked)) }
            } else if let event = entry.event {
                out.append(.init(key: key, event: event, said: entry.says, says: nil))
            }
        }
        settling = false
        for key in gone.sorted() where rows[key] == nil {
            guard let entry = entries[key], let event = entry.event else { continue }
            out.append(.init(key: key, event: event, said: entry.says, says: nil))
        }
        return out
    }

    /// What came of them. One the person took out of their calendar themselves stays out, until they ask for it again.
    package mutating func settle(_ changes: [CmsCalendarChange], _ outcomes: [String: CmsCalendarOutcome], now: Date) {
        for change in changes {
            guard var entry = entries[change.key], let outcome = outcomes[change.key] else { continue }
            switch outcome {
            case .there(let event): (entry.event, entry.says, entry.asked) = (event, change.says ?? entry.says, false)
            case .gone:
                if change.says != nil { entry.wanted = false }
                (entry.event, entry.says, entry.asked) = (nil, nil, false)
            case .refused: break
            }
            entries[change.key] = entry
        }
        // One long over is forgotten. So is one there is nothing to remember of, once there are very many.
        let old = now.addingTimeInterval(-400 * 86_400)
        entries = entries.filter { ($0.value.says?.end ?? .distantFuture) > old }
        if entries.count > 4000 { entries = entries.filter { $0.value.wanted || $0.value.event != nil } }
    }
}
