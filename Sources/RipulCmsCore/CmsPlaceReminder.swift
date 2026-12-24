import Foundation

/// `portalConfig.placeReminders`: a notification as somebody arrives at one of their own places, or leaves one
/// (docs/architecture/cmsPlaceReminders.md). This is what the site says of them, as the phone reads it.
public struct CmsPlaceReminder: Equatable {
    /// Rows another query must have, or not: `{ rows, empty, filter?, matches? }`. `filter` (`{ column, in }`) says which
    /// rows count, as in a widget. `matches` is what the first of those must say, so that leaving one place says nothing
    /// about work somewhere else.
    package struct Condition: Equatable {
        package var rows: String
        package var empty: Bool
        package var filter: (column: String, values: [String])?
        package var matches: [String: String] = [:]

        package static func == (a: Self, b: Self) -> Bool {
            a.rows == b.rows && a.empty == b.empty && a.matches == b.matches
                && a.filter?.column == b.filter?.column && a.filter?.values == b.filter?.values
        }

        func counts(_ row: [String: CmsJSON]) -> Bool {
            filter.map { $0.values.contains(CmsPrimitives.text(CmsPrimitives.rowValue(row, $0.column))) } ?? true
        }

        init?(_ raw: CmsJSON?) {
            guard let o = raw?.objectValue, let rows = o.string("rows"), !rows.isEmpty else { return nil }
            self.rows = rows
            empty = o.bool("empty") ?? false
            matches = (o.object("matches") ?? [:]).compactMapValues(\.stringValue)
            if let f = o.object("filter"), let column = f.string("column") { filter = (column, (f["in"]?.arrayValue ?? []).map { CmsPrimitives.text($0) }) }
        }
    }

    package struct Moment: Equatable {
        package var when: Condition?
        package var title: String
        package var body: String
        /// Where a tap goes, as a card's `open`. Its buttons may also `run` an action once the page is open.
        package var open: CmsJSON?
        package var buttons: [(label: String, open: CmsJSON)]

        init?(_ raw: CmsJSON?) {
            guard let o = raw?.objectValue, let title = o.string("title"), !title.isEmpty else { return nil }
            self.title = title
            body = o.string("body") ?? ""
            when = Condition(o["when"])
            open = o["open"]
            // iOS shows four at most.
            buttons = (o["buttons"]?.arrayValue ?? []).prefix(4).compactMap { b in
                guard let b = b.objectValue, let label = b.string("label"), !label.isEmpty, let open = b["open"] else { return nil }
                return (label, open)
            }
        }

        package static func == (a: Self, b: Self) -> Bool {
            a.when == b.when && a.title == b.title && a.body == b.body && a.open == b.open
                && a.buttons.map(\.label) == b.buttons.map(\.label) && a.buttons.map(\.open) == b.buttons.map(\.open)
        }
    }

    public struct Place: Codable, Equatable {
        package var id: String
        package var latitude: Double
        package var longitude: Double
        package var row: [String: CmsJSON]
    }

    /// The device setting that turns them on (`deviceSetting` with `setting: "placeReminders"`).
    package var setting: String
    package var query: String
    package var columns: (id: String, latitude: String, longitude: String)
    /// Metres. iOS tells the difference from about a hundred.
    package var radius: Double
    package var arrive: Moment?
    package var leave: Moment?

    package init?(_ raw: CmsJSON?) {
        guard let o = raw?.objectValue, let places = o.object("places"), let query = places.string("query"), !query.isEmpty else { return nil }
        self.query = query
        func named(_ key: String) -> String { places.string(key).flatMap { $0.isEmpty ? nil : $0 } ?? key }
        columns = (named("id"), named("latitude"), named("longitude"))
        radius = min(1000, max(50, places.double("radius") ?? 120))
        setting = o.string("setting").flatMap { $0.isEmpty ? nil : $0 } ?? "place_reminders"
        arrive = Moment(o["arrive"])
        leave = Moment(o["leave"])
        guard arrive != nil || leave != nil else { return nil }
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.setting == b.setting && a.query == b.query && a.columns == b.columns && a.radius == b.radius && a.arrive == b.arrive && a.leave == b.leave
    }

    /// The queries a moment waits on, whose first row its words and buttons can name too (`{running.id}`).
    package var states: [String] {
        var seen = Set<String>()
        return [arrive, leave].compactMap { $0?.when?.rows }.filter { seen.insert($0).inserted }
    }

    /// How one of those stands: the first row that counts, or null.
    package func stands(_ query: String, _ rows: [[String: CmsJSON]]) -> CmsJSON {
        let when = [arrive, leave].compactMap { $0?.when }.first { $0.rows == query }
        return rows.first { when?.counts($0) ?? true }.map { .object($0) } ?? .null
    }

    /// The places a phone can watch. iOS takes twenty from an app, the first ones listed.
    package func places(_ rows: [[String: CmsJSON]]) -> [Place] {
        Array(rows.compactMap { row -> Place? in
            let id = CmsPrimitives.text(row[columns.id])
            guard !id.isEmpty, let latitude = Self.number(row[columns.latitude]), let longitude = Self.number(row[columns.longitude]),
                  abs(latitude) <= 90, abs(longitude) <= 180, latitude != 0 || longitude != 0 else { return nil }
            return Place(id: id, latitude: latitude, longitude: longitude, row: row)
        }.prefix(20))
    }

    private static func number(_ value: CmsJSON?) -> Double? {
        switch value {
        case .number(let n)?: return n
        case .string(let s)?: return Double(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }
}

/// What the phone needs when iOS wakes the app at a place with nobody looking: the site's words, the places, and how
/// things stood when the app was last open.
package struct CmsKeptPlaces: Codable, Equatable {
    package var site: String
    package var reminder: CmsJSON
    package var places: [CmsPlaceReminder.Place]
    /// The first row of each query a moment waits on, `null` for one that had none. One that was never read isn't here.
    package var rows: [String: CmsJSON]

    package init(site: String, reminder: CmsJSON, places: [CmsPlaceReminder.Place], rows: [String: CmsJSON]) {
        self.site = site
        self.reminder = reminder
        self.places = places
        self.rows = rows
    }

    package struct Note: Equatable {
        package var title: String
        package var body: String
        package var open: CmsWidgetLink?
        package var buttons: [Button]

        package struct Button: Equatable {
            package var label: String
            package var link: CmsWidgetLink
            /// Asked again before it runs: a reminder can be answered an hour later.
            package var when: CmsJSON?
        }
    }

    /// What to say on arriving at a place, or leaving it. Nil when there is nothing to: the site has no words for it, or
    /// it isn't the moment.
    package func note(arriving: Bool, at id: String) -> Note? {
        guard let site = CmsPlaceReminder(reminder), let place = places.first(where: { $0.id == id }),
              let moment = arriving ? site.arrive : site.leave, holds(moment.when, at: place) else { return nil }
        // `{name}` is the place's; `{running.id}` is of the query the moment waits on.
        var row = place.row
        for (query, first) in rows { for (column, value) in first.objectValue ?? [:] { row[query + "." + column] = value } }
        func words(_ template: String) -> String {
            CmsPrimitives.fill(template) { column, _ in CmsPrimitives.text(CmsPrimitives.rowValue(row, column)) } ?? ""
        }
        let title = words(moment.title)
        guard !title.isEmpty else { return nil }
        return Note(title: title, body: words(moment.body), open: CmsWidgetLink(moment.open, from: row),
                    buttons: moment.buttons.compactMap { button in
                        CmsWidgetLink(button.open, from: row).map { .init(label: button.label, link: $0, when: button.open.objectValue?["when"]) }
                    })
    }

    /// A query nobody has read yet says nothing either way, and neither does the phone.
    private func holds(_ when: CmsPlaceReminder.Condition?, at place: CmsPlaceReminder.Place) -> Bool {
        guard let when else { return true }
        guard let kept = rows[when.rows] else { return false }
        guard (kept == .null) == when.empty else { return false }
        return when.matches.allSatisfy { column, template in
            let wanted = CmsPrimitives.fill(template) { name, _ in CmsPrimitives.text(CmsPrimitives.rowValue(place.row, name)) }
            return CmsPrimitives.text(kept.objectValue?[column]) == wanted
        }
    }
}
