import Foundation

/// What somebody typed in a number's box, as the number it is read as: the same whatever the phone's region, and never
/// guessed at. The website's is `typedAmount` (cmsColumnRules.ts), and both follow `cmsTypedAmounts.cases.json`.
package enum CmsTypedAmount {
    /// `validation.format`: money, or an amount for an hour, a mile or an item.
    package enum Kind: String { case amount, rate }

    /// An amount as "12.50" or "1250", or nil where it isn't one:
    /// - `12,50` is 12.50.
    /// - A comma before three figures groups thousands: `1,250` is 1250 and `12,345.67` is 12345.67. A rate could as well
    ///   be 1.25, so there it isn't read.
    /// - `1.250` is neither: an amount has two decimals at most.
    ///
    /// Spaces and a currency's sign in front are left out.
    package static func read(_ text: String, as kind: Kind = .amount) -> String? {
        var typed = figures(text).filter { !$0.isWhitespace }
        let minus = typed.hasPrefix("-") ? "-" : ""
        typed.removeFirst(minus.count)
        if typed.first?.isCurrencySymbol == true { typed.removeFirst() }
        if matches(typed, #"[0-9]+([.,][0-9]{0,2})?|[.,][0-9]{1,2}"#) {
            let parts = typed.split(whereSeparator: { $0 == "." || $0 == "," })
            let whole = typed.first?.isNumber == true ? String(parts[0]) : "0", pennies = typed.first?.isNumber == true ? parts.dropFirst().first : parts.first
            return minus + whole + (pennies.map { "." + $0 } ?? "")
        }
        guard kind == .amount, matches(typed, #"[1-9][0-9]{0,2}((,[0-9]{3})+(\.[0-9]{1,2})?|(\.[0-9]{3})+,[0-9]{1,2})"#),
              let last = typed.lastIndex(where: { $0 == "." || $0 == "," }) else { return nil }
        let end = typed[typed.index(after: last)...]
        return minus + (end.count > 2 ? typed.filter(\.isNumber) : typed[..<last].filter(\.isNumber) + "." + end)
    }

    /// The number in a box, whatever kind it holds. One that isn't money may have any number of decimals, and its comma is
    /// always the decimal point: `7,333` hours are 7.333.
    package static func number(_ text: String, format: String? = nil) -> Double? {
        if let kind = format.flatMap(Kind.init) { return read(text, as: kind).flatMap(Double.init) }
        return Double(figures(text).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }

    /// Whether somebody has typed figures that can't be read as the amount a box holds. A start such as "£" isn't wrong yet.
    package static func isUnread(_ text: String, format: String?) -> Bool {
        guard let kind = format.flatMap(Kind.init), text.contains(where: \.isNumber) else { return false }
        return read(text, as: kind) == nil
    }

    /// An amount with its pennies, as it is shown: 12.5 is 12.50. What isn't one is left as it was typed.
    package static func shown(_ text: String, as kind: Kind = .amount) -> String {
        guard let read = read(text, as: kind) else { return text }
        let parts = read.split(separator: ".")
        return parts[0] + "." + (parts.count > 1 ? String(parts[1]) : "").padding(toLength: 2, withPad: "0", startingAt: 0)
    }

    /// Figures of other scripts as 0 to 9: a phone's number keyboard may write them.
    private static func figures(_ text: String) -> String {
        guard !text.utf8.allSatisfy({ $0 < 0x80 }) else { return text }
        return String(text.map { mark -> Character in
            if mark == "\u{066B}" { return "." }
            if mark == "\u{066C}" { return "," }
            guard !mark.isASCII, mark.unicodeScalars.count == 1, mark.unicodeScalars.first?.properties.generalCategory == .decimalNumber,
                  let figure = mark.wholeNumberValue else { return mark }
            return Character(String(figure))
        })
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:" + pattern + ")$", options: .regularExpression) != nil
    }
}
