import Foundation

/// What a `{slot}` in a site's text is, apart from the rows it reads: its name
/// and format, the built-in ones, and how a number is written.
package enum CmsSlots {
    /// The device's clock, replaceable in tests.
    nonisolated(unsafe) package static var now: () -> Date = { Date() }

    /// `{today}` and `{timeOfDay}` on the viewer's clock and calendar (see
    /// `CmsLevers.builtIn`). nil for any other name.
    package static func builtIn(_ name: String, format: String?, now: Date = CmsSlots.now(),
                                calendar: Calendar = CmsCalendar.current) -> String? {
        switch name {
        case "today":
            // Formatted directly as a date, not through the column format
            // engine, which reads a pattern with no y, M, d or H (`EEEE`) as
            // a number pattern. Double quotes are literal text, as in formats.
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = (format ?? "d MMM yyyy")
                .replacingOccurrences(of: #""([^"]*)""#, with: "'$1'", options: .regularExpression)
            return f.string(from: now)
        case "timeOfDay":
            let hour = calendar.component(.hour, from: now)
            // `{timeOfDay|17}`: the hour evening begins, 18 when the site doesn't say.
            let evening = format.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.flatMap { (13...23).contains($0) ? $0 : nil } ?? 18
            return hour < 12 ? "morning" : hour < evening ? "afternoon" : "evening"
        default:
            return nil
        }
    }

    /// A slot's name and its own format (`{pay|£#,##0.00}`).
    package static func split(_ slot: String) -> (column: String, format: String?) {
        guard let bar = slot.firstIndex(of: "|") else { return (slot, nil) }
        let format = String(slot[slot.index(after: bar)...])
        return (String(slot[..<bar]).trimmingCharacters(in: .whitespaces), format.isEmpty ? nil : format)
    }

    /// Whether a slot reads its query's row (not a built-in like `{today}`,
    /// nor an `@query.column` token).
    package static func waitsOnQuery(_ slot: String) -> Bool {
        let name = split(slot).column
        if name.hasPrefix("@") { return false }
        return builtIn(name, format: nil) == nil
    }

    /// A number as JavaScript's `String(n)` writes it: `5`, `7.5`.
    package static func numberString(_ n: Double) -> String {
        if n.rounded() == n, abs(n) < 9_007_199_254_740_992 { return String(Int64(n)) }
        return String(n)
    }
}
