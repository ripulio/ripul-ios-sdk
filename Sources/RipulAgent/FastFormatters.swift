import Foundation

/// Zero-ICU formatting and parsing helpers for hot `@MainActor` UI data paths
/// (such as CMS Home dataset builds), avoiding synchronous `icu::TimeZoneFormat`,
/// `icu::DateFormatSymbols::loadArraysFromResources`, and `ListFormatter` stalls.
public enum RipulFastFormatters {
    /// Parses RFC 3339 / ISO-8601 internet timestamps (`YYYY-MM-DDTHH:MM:SSZ`,
    /// optional `.fractional` seconds, optional `±HH:MM` / `±HHMM` offset) purely
    /// in UTF-8 bytes without touching Foundation's ICU `ISO8601DateFormatter`.
    public static func parseISO8601Date(_ string: String) -> Date? {
        let bytes = Array(string.utf8)
        let count = bytes.count
        // Minimum length: "YYYY-MM-DDTHH:MM:SSZ" (20 bytes)
        guard count >= 20 else { return nil }

        func digit(_ index: Int) -> Int? {
            guard index < count else { return nil }
            let b = bytes[index]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            return Int(b - 0x30)
        }

        func parseDigits(_ start: Int, _ length: Int) -> Int? {
            var value = 0
            for offset in 0..<length {
                guard let d = digit(start + offset) else { return nil }
                value = value * 10 + d
            }
            return value
        }

        // Separators: YYYY-MM-DD[T|t| ]HH:MM:SS
        guard bytes[4] == 0x2D, bytes[7] == 0x2D,
              (bytes[10] == 0x54 || bytes[10] == 0x74 || bytes[10] == 0x20),
              bytes[13] == 0x3A, bytes[16] == 0x3A else {
            return nil
        }
        guard let year = parseDigits(0, 4),
              let month = parseDigits(5, 2), month >= 1 && month <= 12,
              let day = parseDigits(8, 2), day >= 1 && day <= daysInMonth(year: year, month: month),
              let hour = parseDigits(11, 2), hour >= 0 && hour <= 23,
              let minute = parseDigits(14, 2), minute >= 0 && minute <= 59,
              let second = parseDigits(17, 2), second >= 0 && second <= 60 else {
            return nil
        }

        var idx = 19
        var fractionalSeconds: Double = 0
        if idx < count && (bytes[idx] == 0x2E || bytes[idx] == 0x2C) {
            idx += 1
            var scale = 0.1
            var sawDigit = false
            while idx < count, let d = digit(idx) {
                sawDigit = true
                fractionalSeconds += Double(d) * scale
                scale *= 0.1
                idx += 1
            }
            guard sawDigit else { return nil }
        }

        guard idx < count else { return nil }
        let tzOffsetSeconds: Int
        let tzByte = bytes[idx]
        if tzByte == 0x5A || tzByte == 0x7A {
            // 'Z' or 'z'
            idx += 1
            guard idx == count else { return nil }
            tzOffsetSeconds = 0
        } else if tzByte == 0x2B || tzByte == 0x2D {
            let sign = tzByte == 0x2B ? 1 : -1
            idx += 1
            guard let tzHour = parseDigits(idx, 2), tzHour <= 23 else { return nil }
            idx += 2
            if idx < count && bytes[idx] == 0x3A {
                idx += 1
            }
            guard let tzMinute = parseDigits(idx, 2), tzMinute <= 59 else { return nil }
            idx += 2
            guard idx == count else { return nil }
            tzOffsetSeconds = sign * (tzHour * 3600 + tzMinute * 60)
        } else {
            return nil
        }

        let days = daysFromCivil(year: year, month: month, day: day)
        let wholeSeconds = days * 86_400 + hour * 3600 + minute * 60 + second - tzOffsetSeconds
        return Date(timeIntervalSince1970: Double(wholeSeconds) + fractionalSeconds)
    }

    /// Pure-Swift English list formatting matching `ListFormatter.localizedString(byJoining:)`
    /// without initializing ICU locale list patterns on the main thread.
    public static func joinEnglishList(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default:
            return "\(items.dropLast().joined(separator: ", ")), and \(items[items.count - 1])"
        }
    }

    /// Howard Hinnant's civil-date to Unix days since 1970-01-01 formula.
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2:
            let leap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return leap ? 29 : 28
        default:
            return 0
        }
    }
}
