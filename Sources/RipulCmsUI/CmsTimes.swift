import Foundation

/// The rules of choosing a free time (`choiceStyle: "times"`): the website's (`cmsTimes.ts`), held to the same cases
/// (`cmsTimesChoice.cases.json`). What is free is worked out by the server and claimed there as the form is saved
/// (chrome-extension/docs/architecture/cmsTimes.md); the phone only draws it.
enum CmsTimes {
    /// How many days are shown at once, and asked for at a time.
    static let week = 7, asks = 14

    /// One free time, from a row of the query.
    struct Free: Equatable, Identifiable {
        let id: String
        let day: String
        let time: String
        let until: String
        let label: String
        let whoName: String
        let left: Int
        let places: Int

        init(id: String, day: String, time: String = "", until: String = "", label: String = "", whoName: String = "", left: Int = 1, places: Int = 1) {
            (self.id, self.day, self.time, self.until, self.label, self.whoName, self.left, self.places) = (id, day, time, until, label, whoName, left, places)
        }

        init?(_ row: [String: CmsJSON]) {
            guard let id = row.string("id"), let day = row.string("day"), let time = row.string("time") else { return nil }
            self.init(id: id, day: day, time: time, until: row.string("until") ?? "", label: row.string("label") ?? "",
                      whoName: row.string("who_name") ?? "", left: Int(row["left"]?.doubleValue ?? 1), places: Int(row["places"]?.doubleValue ?? 1))
        }

        /// The time in words: "Tue 29 Dec, 09:00 with Ana".
        var words: String { whoName.isEmpty ? label : "\(label) with \(whoName)" }
        /// What it says beside itself when it is nearly full, where a time has several places.
        var nearlyFull: String { places > 1 && left <= 5 ? "\(left) left" : "" }
    }

    struct Day: Equatable, Identifiable {
        let day: String
        let weekday: String
        let date: String
        let month: String
        let free: Bool
        var id: String { day }
    }

    enum Part: String, CaseIterable { case morning = "Morning", afternoon = "Afternoon", evening = "Evening" }

    /// The query's params for the form's answers so far. It waits for an answer the form can't do without; any other left
    /// blank goes as nothing, which is how nobody chosen means anybody.
    static func params(_ templates: [String: String]?, values: [String: CmsJSON], required: (String) -> Bool) -> CmsFormSteps.OptionsParams {
        var out: [String: CmsJSON] = [:]
        var waiting: [String] = []
        for (name, template) in (templates ?? [:]).sorted(by: { $0.key < $1.key }) {
            let filled = CmsFormSteps.fill(template, values: values)
            for blank in filled.missing where required(blank) && !waiting.contains(blank) { waiting.append(blank) }
            out[name] = filled.missing.isEmpty ? filled.value : .null
        }
        return waiting.isEmpty ? .ready(out) : .waiting(waiting)
    }

    /// Where to ask from for a time chosen before to be among what comes back, given the days already asked from; nil when they
    /// cover it. So a visit three weeks away opens on its own week, and one that isn't there is known to have gone.
    static func from(_ chosen: String, asked: [String], today: String) -> String? {
        guard chosen.range(of: #"^\d{4}-\d{2}-\d{2}T"#, options: .regularExpression) != nil else { return nil }
        // An id is in UTC: where the site is, the day may be the one before or after.
        let day = String(chosen.prefix(10)), after = adding(1, to: day), first = max(adding(-1, to: day), today)
        return asked.contains { $0 <= first && after <= adding(asks - 1, to: $0) } ? nil : first
    }

    /// Whether somebody else has the time chosen here: it was looked for and isn't there. One that came with the record is its own to keep.
    static func gone(_ rows: [Free], chosen: String, own: String, asked: [String], today: String) -> Bool {
        !chosen.isEmpty && chosen != own && !rows.contains { $0.id == chosen } && from(chosen, asked: asked, today: today) == nil
    }

    /// So many days from the first, and whether each has anything free.
    static func days(_ rows: [Free], from first: String, count: Int = asks) -> [Day] {
        let free = Set(rows.map(\.day))
        return (0..<count).map { i in
            let day = adding(i, to: first), parts = names(day)
            return Day(day: day, weekday: parts.weekday, date: parts.date, month: parts.month, free: free.contains(day))
        }
    }

    /// A day's times under Morning, Afternoon and Evening; a part with none is left out.
    static func parts(_ rows: [Free], on day: String) -> [(part: Part, rows: [Free])] {
        let mine = rows.filter { $0.day == day }
        return Part.allCases.compactMap { part in
            let some = mine.filter { ($0.time < "12:00" ? Part.morning : $0.time < "17:00" ? .afternoon : .evening) == part }
            return some.isEmpty ? nil : (part, some)
        }
    }

    /// The first day to show: the one chosen, else the first with anything free, else the first asked for.
    static func first(_ rows: [Free], chosen: String, from: String) -> String {
        rows.first { $0.id == chosen }?.day ?? rows.first?.day ?? from
    }

    /// The day its week begins on: today, unless the first time there is comes after the week that would show.
    static func weekStart(_ rows: [Free], chosen: String, today: String) -> String {
        let day = first(rows, chosen: chosen, from: today)
        guard day > today else { return today }
        return adding(between(today, day) / week * week, to: today)
    }

    // MARK: Days, as `yyyy-MM-dd`, whatever the phone's zone

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func today(_ now: Date = Date(), calendar: Calendar = CmsCalendar.current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        return written(c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func adding(_ n: Int, to day: String) -> String {
        guard let date = CmsDateSets.parse(day), let next = utc.date(byAdding: .day, value: n, to: date) else { return day }
        let c = utc.dateComponents([.year, .month, .day], from: next)
        return written(c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func between(_ a: String, _ b: String) -> Int {
        guard let from = CmsDateSets.parse(a), let to = CmsDateSets.parse(b) else { return 0 }
        return utc.dateComponents([.day], from: from, to: to).day ?? 0
    }

    static func names(_ day: String) -> (weekday: String, date: String, month: String) {
        guard let date = CmsDateSets.parse(day) else { return ("", "", "") }
        let c = utc.dateComponents([.weekday, .day, .month], from: date)
        return (weekdays[(c.weekday ?? 1) - 1], String(c.day ?? 0), months[(c.month ?? 1) - 1])
    }

    /// "Tuesday 29 December", for VoiceOver.
    static func spoken(_ day: String) -> String {
        guard let date = CmsDateSets.parse(day) else { return day }
        let format = DateFormatter()
        format.calendar = utc
        format.timeZone = utc.timeZone
        format.dateFormat = "EEEE d MMMM"
        return format.string(from: date)
    }

    /// "Tue 6 Jan"
    static func short(_ day: String) -> String {
        let n = names(day)
        return "\(n.weekday) \(n.date) \(n.month)"
    }

    private static func written(_ y: Int, _ m: Int, _ d: Int) -> String { String(format: "%04d-%02d-%02d", y, m, d) }
}
