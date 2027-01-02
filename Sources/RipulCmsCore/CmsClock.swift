import Foundation

/// A time of day as this phone writes it: 13:45, or 1:45 pm where somebody has its clock in twelve hours (Settings, 24-Hour Time). A site's patterns, and the
/// times its queries have written out, are of twenty-four. Only `Locale.current` knows the phone's way: a locale made from a name has that country's.
public enum CmsClock {
    public static var hasTwelveHours: Bool { Kept.phone.hasTwelveHours }

    /// A date pattern for this phone: `EEE d MMM, HH:mm` is `EEE d MMM, h:mm a` where the clock has twelve hours. What is in quotes is words.
    package static func pattern(_ pattern: String, twelve: Bool = hasTwelveHours) -> String {
        guard twelve else { return pattern }
        return replacing(patterns, in: pattern) { text, match in
            guard match.range(at: 1).location != NSNotFound else { return text(0) ?? "" }
            return "h:mm" + (text(2) ?? "") + " a"
        }
    }

    /// An hour and a minute on their own: `13:45`, `1:45 pm`.
    package static func time(hour: Int, minute: Int, twelve: Bool = hasTwelveHours) -> String {
        guard twelve else { return String(format: "%02d:%02d", hour, minute) }
        return String(format: "%d:%02d ", (hour + 11) % 12 + 1, minute) + half(hour)
    }

    /// A moment's time of day, where the phone is.
    package static func time(_ moment: Date, twelve: Bool = hasTwelveHours) -> String {
        let at = CmsCalendar.current.dateComponents([.hour, .minute], from: moment)
        return time(hour: at.hour ?? 0, minute: at.minute ?? 0, twelve: twelve)
    }

    /// Words that have times in them (the `clock` format), as this phone has them: `8:00 – 12:00` is `8:00am – 12:00pm`, and `13:45 – 13:50` is
    /// `1:45 – 1:50pm`, where both are on the same side of noon on one day.
    package static func words(_ text: String, twelve: Bool = hasTwelveHours) -> String {
        guard twelve, text.contains(":") else { return text }
        func short(_ hour: Int, _ minute: String, says: Bool) -> String { "\((hour + 11) % 12 + 1):\(minute)" + (says ? half(hour) : "") }
        return replacing(times, in: text) { text, _ in
            guard let from = text(1).flatMap({ Int($0) }), let minute = text(2) else { return text(0) ?? "" }
            guard let to = text(4).flatMap({ Int($0) }), let last = text(5) else { return short(from, minute, says: true) }
            let later = text(6) ?? ""
            return short(from, minute, says: !later.isEmpty || (from < 12) != (to < 12)) + (text(3) ?? "") + short(to, last, says: true) + later
        }
    }

    private static func half(_ hour: Int) -> String { hour < 12 ? Kept.phone.am : Kept.phone.pm }

    private static let patterns = try! NSRegularExpression(pattern: #""[^"]*"|'[^']*'|(H{1,2}:mm(:ss)?)"#)
    /// A time, and the one it goes on to. One that says am or pm already is left as it is.
    private static let times = try! NSRegularExpression(
        pattern: #"(?<![\d:.])([01]?\d|2[0-3]):([0-5]\d)(?![\d:]|\s?[AaPp]\.?[Mm])(?:(\s*[–-]\s*)([01]?\d|2[0-3]):([0-5]\d)(?![\d:]|\s?[AaPp]\.?[Mm])(\s*\+\d)?)?"#)

    private static func replacing(_ expression: NSRegularExpression, in text: String, with: ((Int) -> String?, NSTextCheckingResult) -> String) -> String {
        let whole = text as NSString
        var out = "", at = 0
        for match in expression.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            out += whole.substring(with: NSRange(location: at, length: match.range.location - at))
            out += with({ part in match.range(at: part).location == NSNotFound ? nil : whole.substring(with: match.range(at: part)) }, match)
            at = NSMaxRange(match.range)
        }
        return out + whole.substring(from: at)
    }

    /// Asked of the phone once, and again when somebody changes it.
    private final class Kept: @unchecked Sendable {
        static let phone = Kept()
        private let lock = NSLock()
        private var twelve: Bool?
        let am: String, pm: String

        private init() {
            let words = DateFormatter()
            words.calendar = CmsCalendar.current
            func plain(_ symbol: String?) -> String { (symbol ?? "").lowercased().replacingOccurrences(of: " ", with: "") }
            (am, pm) = (plain(words.amSymbol), plain(words.pmSymbol))
            // perf-ok: somebody has changed the phone's region or its clock
            NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
                self?.lock.withLock { self?.twelve = nil }
            }
        }

        var hasTwelveHours: Bool {
            lock.withLock {
                if let twelve { return twelve }
                let now = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == true
                twelve = now
                return now
            }
        }
    }
}
