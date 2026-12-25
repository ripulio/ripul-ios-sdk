import Foundation

/// `portalConfig.reminders`: a notification before something of a person's own, at the moment a row gives: an event, a booking,
/// a class (docs/architecture/cmsTimeReminders.md). This is what the site says of them, as the phone reads it.
public struct CmsTimeReminder: Equatable {
    /// Tells one kind from another on the phone.
    package var id: String
    package var query: String
    /// The column a row is known by, and the one with the moment it is said at.
    package var key: String
    package var at: String
    package var title: String
    package var body: String
    /// Where a tap goes, as a card's `open`.
    package var open: CmsJSON?

    package init?(_ raw: CmsJSON?) {
        guard let o = raw?.objectValue, let query = o.string("query"), !query.isEmpty, let at = o.string("at"), !at.isEmpty,
              let title = o.string("title"), !title.isEmpty else { return nil }
        self.query = query
        self.at = at
        self.title = title
        id = o.string("id").flatMap { $0.isEmpty ? nil : $0 } ?? query
        key = o.string("key").flatMap { $0.isEmpty ? nil : $0 } ?? "id"
        body = o.string("body") ?? ""
        open = o["open"]
    }

    /// One of a kind: the first of two with the same name counts.
    package static func list(_ raw: CmsJSON?) -> [Self] {
        var seen = Set<String>()
        return (raw?.arrayValue ?? []).compactMap(Self.init).filter { seen.insert($0.id).inserted }
    }

    package struct Note: Equatable {
        /// The same for the same thing on every look, so that one that moved takes its own place.
        package var id: String
        package var at: Date
        package var title: String
        package var body: String
        package var link: CmsWidgetLink?
    }

    /// iOS keeps 64 of an app's, and the rest of the app has some of its own.
    package static let most = 48

    /// What this kind has to say of these rows, soonest first. A moment that is past, or that can't be read, says nothing.
    package func notes(_ rows: [[String: CmsJSON]], now: Date) -> [Note] {
        var seen = Set<String>()
        return rows.compactMap { row -> Note? in
            let known = CmsPrimitives.text(row[key])
            guard !known.isEmpty, seen.insert(known).inserted, let moment = Self.instant(row[at]), moment > now else { return nil }
            func words(_ template: String) -> String {
                (CmsPrimitives.fill(template) { column, _ in CmsPrimitives.text(CmsPrimitives.rowValue(row, column)) } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let title = words(title)
            guard !title.isEmpty else { return nil }
            return Note(id: id + "/" + known, at: moment, title: title, body: words(body), link: CmsWidgetLink(open, from: row))
        }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    package static func instant(_ value: CmsJSON?) -> Date? {
        guard let text = value?.stringValue else { return nil }
        let reader = ISO8601DateFormatter()
        if let date = reader.date(from: text) { return date }
        reader.formatOptions.insert(.withFractionalSeconds)
        return reader.date(from: text)
    }
}
