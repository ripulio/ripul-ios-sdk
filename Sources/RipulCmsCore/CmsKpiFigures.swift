import Foundation

/// What a headline number says beside itself: how much it has changed, and how close it is to a goal. The web's rules
/// (`cmsKpi.ts`), held to the same cases (`cmsKpi.cases.json`).
package enum CmsKpiFigures {
    /// Whether the news is good, which gives the change its colour.
    package enum Tone: String { case good, bad, neutral }

    package struct Change: Equatable {
        package let text: String
        package let tone: Tone
    }

    package struct Goal: Equatable {
        /// What is written: 100 only once the goal is reached, and past it when it is passed.
        package let percent: Int
        /// How much of the bar is filled, 0 to 1.
        package let fraction: Double
    }

    private static let pattern = try! NSRegularExpression(pattern: #"([-−])?[^\d.\-−]{0,3}(\d[\d,]*(?:\.\d+)?|\.\d+)"#)

    /// The first number in a value as it is shown: "£1,234.50" is 1234.5 and "−£40" is -40.
    package static func number(_ shown: String) -> Double? {
        let all = NSRange(shown.startIndex..., in: shown)
        guard let match = pattern.firstMatch(in: shown, range: all), let digits = Range(match.range(at: 2), in: shown),
              let n = Double(shown[digits].replacingOccurrences(of: ",", with: "")) else { return nil }
        return match.range(at: 1).location == NSNotFound ? n : -n
    }

    /// The change beside a number, or nothing: as written, else worked out from what the number was. From nothing there is
    /// no per cent, so then it is the difference itself.
    package static func change(value: String, written: String = "", previous: String = "", rising: String? = nil) -> Change? {
        let written = written.trimmingCharacters(in: .whitespacesAndNewlines)
        if !written.isEmpty { return toned(written, direction(written), rising) }
        guard let now = number(value), let before = number(previous) else { return nil }
        let by = now - before
        let way = by > 0 ? 1 : by < 0 ? -1 : 0
        let sign = by > 0 ? "+" : "−"
        if before == 0 {
            return way == 0 ? toned("0%", 0, rising) : toned(sign + grouped(abs(by), decimals: 2), way, rising)
        }
        let percent = abs(by / before) * 100
        let shown = grouped(percent, decimals: percent < 10 ? 1 : 0)
        return shown == "0" ? toned("0%", 0, rising) : toned("\(sign)\(shown)%", way, rising)
    }

    /// How close a number is to its goal, or nothing when either isn't a number or the goal is nothing.
    package static func goal(value: String, goal: String) -> Goal? {
        guard let now = number(value), let goal = number(goal), goal > 0 else { return nil }
        let share = now / goal
        let percent = max(0, Int((share * 100).rounded(.toNearestOrAwayFromZero)))
        return Goal(percent: share < 1 ? min(99, percent) : percent, fraction: max(0, min(1, share)))
    }

    private static func toned(_ text: String, _ way: Int, _ rising: String?) -> Change {
        if way == 0 || rising == "neutral" { return Change(text: text, tone: .neutral) }
        return Change(text: text, tone: (way > 0) == (rising != "bad") ? .good : .bad)
    }

    /// 1 for "+12%" and "▲ 3", -1 for "-4" and "↓ 2%", 0 for words that don't say.
    private static func direction(_ text: String) -> Int {
        guard let first = text.first else { return 0 }
        return "+▲↑".contains(first) ? 1 : "-−–▼↓".contains(first) ? -1 : 0
    }

    private static func grouped(_ n: Double, decimals: Int) -> String {
        let power = decimals == 0 ? 1 : decimals == 1 ? 10 : 100
        let scaled = (n * Double(power)).rounded(.toNearestOrAwayFromZero)
        guard scaled < 1e15 else { return String(format: "%.0f", n) }
        let whole = Int(scaled) / power
        var rest = String(Int(scaled) % power)
        while rest.count < decimals { rest = "0" + rest }
        while rest.hasSuffix("0") { rest.removeLast() }
        var out = ""
        for (i, digit) in String(whole).reversed().enumerated() {
            if i > 0, i % 3 == 0 { out.append(",") }
            out.append(digit)
        }
        return String(out.reversed()) + (decimals == 0 || rest.isEmpty ? "" : "." + rest)
    }
}
