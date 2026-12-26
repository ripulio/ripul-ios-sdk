import Foundation

/// The calendar a site's pages count in: the Gregorian one, whatever the phone is set to.
///
/// A phone may count by another (Buddhist, Japanese, Islamic, Persian), and there today is 26 December 2569. A site's
/// dates are Gregorian in its database, in what its server is asked and in the words its functions write, and the website
/// shows them so; the pages here do too. Everything on a page goes through these: never `Calendar.current`, `.dateTime`,
/// or a `DateFormatter` left with the phone's own calendar.
public enum CmsCalendar {
    /// The phone's own zone, language and first day of the week, counted in the Gregorian calendar.
    public static var current: Calendar { gregorian(.current) }

    /// `.dateTime`, in that calendar.
    public static var style: Date.FormatStyle { Date.FormatStyle(calendar: current) }

    /// `.formatted(date:time:)`, in that calendar.
    public static func style(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> Date.FormatStyle {
        Date.FormatStyle(date: date, time: time, calendar: current)
    }

    package static func gregorian(_ own: Calendar) -> Calendar {
        guard own.identifier != .gregorian else { return own }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = own.locale
        calendar.timeZone = own.timeZone
        calendar.firstWeekday = own.firstWeekday
        calendar.minimumDaysInFirstWeek = own.minimumDaysInFirstWeek
        return calendar
    }
}
