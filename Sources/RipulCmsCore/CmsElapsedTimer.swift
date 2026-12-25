import Foundation

/// The `elapsedTimer` block's rules (the web's
/// `packages/shared-types/src/cmsElapsedTimer.ts`, held equal by
/// `cmsElapsedTimer.cases.json` in CmsElapsedTimerTests): a live time counting
/// up from a start column of a query's first row, less a column of seconds
/// (finished unpaid breaks), or a pause's own time while `pausedAt` has a value.
/// It can also count down to an end, and work out an amount that grows with the
/// time (`rate` an hour on top of `baseAmount`), which stands still in a pause.
/// A record that has ended (`stopped`) shows the time it came to.
package struct CmsElapsedTimer: Equatable {
    package var querySlug: String?
    package var countsDown: Bool
    package var start: String?
    package var end: String?
    package var minusSeconds: String?
    package var pausedAt: String?
    /// `pausedTime: "held"`: while paused, the time so far stands still. Without it, the pause's own time counts up.
    package var held: Bool
    /// `stopped: { start?, at, label? }`: while `at` has a value the timer stands still at the time from its start to then.
    package var stoppedStart: String?
    package var stoppedAt: String?
    package var stoppedLabel: String?
    package var label: String?
    package var pausedLabel: String?
    package var completeLabel: String?
    package var emptyText: String?
    /// The columns of an hourly rate and of an amount to start from.
    package var rate: String?
    package var baseAmount: String?
    package var currencySymbol: String?
    package var currencySymbolColumn: String?
    /// `hm-s` (H:MM with "SS seconds" under it), `hms`, `dhms`, `hm`, or `amount` (the amount alone).
    package var format: String
    package var centred: Bool
    package var foreground: String?
    package var fontSize: Double
    package enum Weight: String { case book, regular, semibold, bold }
    package var weight: Weight

    package init(_ props: [String: CmsJSON]) {
        func text(_ k: String) -> String? { props.string(k).flatMap { $0.isEmpty ? nil : $0 } }
        querySlug = text("querySlug")
        countsDown = props.string("direction") == "down"
        start = text("start")
        end = text("end")
        minusSeconds = text("minusSeconds")
        pausedAt = text("pausedAt")
        held = props.string("pausedTime") == "held"
        let stopped = props.object("stopped")
        stoppedAt = stopped?.string("at").flatMap { $0.isEmpty ? nil : $0 }
        stoppedStart = stopped?.string("start").flatMap { $0.isEmpty ? nil : $0 } ?? start
        stoppedLabel = stopped?.string("label")
        label = props.string("label")
        pausedLabel = props.string("pausedLabel")
        completeLabel = props.string("completeLabel")
        emptyText = props.string("emptyText")
        rate = text("rate")
        baseAmount = text("baseAmount")
        currencySymbol = text("currencySymbol")
        currencySymbolColumn = text("currencySymbolColumn")
        format = props.string("format").flatMap { ["hms", "dhms", "hm", "amount"].contains($0) ? $0 : nil } ?? "hm-s"
        centred = props.string("align") != "leading"
        foreground = text("foreground")
        let requestedSize = props.double("fontSize") ?? 64
        fontSize = requestedSize.isFinite ? min(128, max(24, requestedSize)) : 64
        weight = text("fontWeight").flatMap(Weight.init(rawValue:)) ?? .bold
    }

    /// Read the query again at most this often when the app becomes active.
    package static let foregroundRefetch: TimeInterval = 15

    package enum Mode: String { case running, paused, stopped, complete, empty }

    package struct State: Equatable {
        package var mode: Mode
        package var seconds: Int
        package var label: String
        package var main: String
        package var sub: String
        /// The amount so far, when there is a rate and the face is a time.
        package var accrued: String?

        package static func empty(_ label: String) -> State { State(mode: .empty, seconds: 0, label: label, main: "", sub: "") }
    }

    /// A column's value as a date: ISO 8601 (with or without fractions or a
    /// zone; none is UTC, as a database time), or epoch seconds or milliseconds.
    package static func time(_ v: CmsJSON?) -> Date? {
        switch v {
        case .number(let n)?: return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n)
        case .string(let raw)?:
            let s = raw.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { return nil }
            var iso = s.replacingOccurrences(of: " ", with: "T")
            if !(iso.hasSuffix("Z") || iso.range(of: #"[+-]\d\d:?\d\d$"#, options: .regularExpression) != nil) { iso += "Z" }
            let withFraction = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = withFraction.date(from: iso) { return d }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            return plain.date(from: iso)
        default: return nil
        }
    }

    package static func format(_ seconds: Int, _ format: String) -> (main: String, sub: String) {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        switch format {
        case "hms": return (String(format: "%d:%02d:%02d", h, m, sec), "")
        case "hm": return (String(format: "%d:%02d", h, m), "")
        case "dhms" where h >= 24: return (String(format: "%dd %02d:%02d:%02d", h / 24, h % 24, m, sec), "")
        case "dhms": return (String(format: "%d:%02d:%02d", h, m, sec), "")
        default: return (String(format: "%d:%02d", h, m), String(format: "%02d seconds", sec))
        }
    }

    private static func number(_ v: CmsJSON?) -> Double? {
        switch v {
        case .number(let n)?: return n.isFinite ? n : nil
        case .string(let t)?: return Double(t.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        default: return nil
        }
    }

    /// "£1,234.50".
    package static func amount(_ total: Double, symbol: String) -> String {
        var whole = String(format: "%.2f", abs(total)), cents = ""
        if let dot = whole.firstIndex(of: ".") { cents = String(whole[dot...]); whole = String(whole[..<dot]) }
        var out = ""
        for (i, digit) in whole.enumerated() {
            if i > 0, (whole.count - i) % 3 == 0 { out += "," }
            out.append(digit)
        }
        return (total < 0 ? "-" : "") + symbol + out + cents
    }

    /// The amount after so many seconds of running; nil with no rate.
    private func accrued(_ row: [String: CmsJSON], seconds: Int) -> String? {
        guard let hourly = rate.flatMap({ Self.number(row[$0]) }) else { return nil }
        let base = baseAmount.flatMap { Self.number(row[$0]) } ?? 0
        let symbol = currencySymbolColumn.flatMap { row[$0]?.stringValue }.flatMap { $0.isEmpty ? nil : $0 } ?? currencySymbol ?? ""
        return Self.amount(base + Double(max(0, seconds)) / 3600 * hourly, symbol: symbol)
    }

    /// The timer's face for a time and the amount that goes with it.
    private func face(_ mode: Mode, seconds: Int, label: String, accrued: String?) -> State {
        if format == "amount" {
            guard let accrued else { return .empty("") }
            return State(mode: mode, seconds: seconds, label: label, main: accrued, sub: "")
        }
        let f = Self.format(seconds, format)
        return State(mode: mode, seconds: seconds, label: label, main: f.main, sub: f.sub, accrued: accrued)
    }

    /// Whether there is a time to count from, or down to. Without one nothing ticks.
    package var ticks: Bool { (countsDown ? end ?? start : start) != nil }

    package func state(row: [String: CmsJSON]?, now: Date) -> State {
        if countsDown {
            guard let row, let column = end ?? start, let target = Self.time(row[column]) else { return .empty(emptyText ?? "") }
            let left = target.timeIntervalSince(now)
            guard left > 0 else {
                let f = Self.format(0, format)
                return State(mode: .complete, seconds: 0, label: completeLabel ?? label ?? "", main: f.main, sub: f.sub)
            }
            let seconds = Int(left.rounded(.up)), f = Self.format(seconds, format)
            return State(mode: .running, seconds: seconds, label: label ?? "", main: f.main, sub: f.sub)
        }
        let minus = row.flatMap { row in minusSeconds.flatMap { Self.number(row[$0]) } } ?? 0
        if let row, let stoppedAt, let ended = Self.time(row[stoppedAt]), let began = stoppedStart.flatMap({ Self.time(row[$0]) }) {
            let seconds = max(0, Int(floor(ended.timeIntervalSince(began) - minus)))
            return face(.stopped, seconds: seconds, label: stoppedLabel ?? "", accrued: accrued(row, seconds: seconds))
        }
        guard let row, let start, let started = Self.time(row[start]) else { return .empty(emptyText ?? "") }
        if let pausedAt, let paused = Self.time(row[pausedAt]) {
            let worked = max(0, Int(floor(paused.timeIntervalSince(started) - minus)))
            let seconds = held ? worked : max(0, Int(floor(now.timeIntervalSince(paused))))
            return face(.paused, seconds: seconds, label: pausedLabel ?? (format == "amount" || held ? "" : "Paused"),
                        accrued: accrued(row, seconds: worked))
        }
        let seconds = max(0, Int(floor(now.timeIntervalSince(started) - minus)))
        return face(.running, seconds: seconds, label: label ?? "", accrued: accrued(row, seconds: seconds))
    }
}
