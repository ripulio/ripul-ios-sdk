import Foundation

/// A day as a site keeps it (`2026-12-28`), and as a person reads it.
enum SiteDay {
    private static func style(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    static func date(_ day: String) -> Date? { style("yyyy-MM-dd").date(from: day) }
    static func kept(_ date: Date) -> String { style("yyyy-MM-dd").string(from: date) }
    /// Nil for what is no day.
    static func words(_ day: String) -> String? { date(day)?.formatted(date: .abbreviated, time: .omitted) }
}
