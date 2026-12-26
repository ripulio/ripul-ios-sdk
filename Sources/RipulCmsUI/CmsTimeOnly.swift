import Foundation

/// A `timeOnly` timestamp's value once a time is picked for it, held to `cmsTimeOnly.cases.json` as the web's is.
enum CmsTimeOnly {
    /// The time goes on the day the input has, else today. One that comes `after` another is the first such time later than it,
    /// so a night's end is the next day.
    static func moment(_ picked: Date, current: Date?, after: Date?, now: Date = Date(), calendar: Calendar = CmsCalendar.current) -> Date {
        let clock = calendar.dateComponents([.hour, .minute], from: picked)
        func on(_ day: Date) -> Date {
            calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day) ?? day
        }
        let same = on(after ?? current ?? now)
        guard let after, same <= after else { return same }
        return calendar.date(byAdding: .day, value: 1, to: after).map(on) ?? same
    }
}
