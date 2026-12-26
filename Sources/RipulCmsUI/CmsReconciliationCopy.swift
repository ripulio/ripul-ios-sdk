import Foundation

/// The site's words (`CmsSiteWords`) with what reading its rows and reports needs.
struct CmsReconciliationCopy {
    let words: CmsSiteWords
    /// Kinds the site's saved queries use beside the ones every site has.
    let inKind: String?
    let outKind: String?

    init(_ words: CmsSiteWords = CmsSiteWords(), _ props: [String: CmsJSON] = [:]) {
        func text(_ key: String) -> String? {
            guard let value = props.string(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        self.words = words
        inKind = text("clockInKind")
        outKind = text("clockOutKind")
    }

    var brand: String { words.brand }
    var configuredBrand: String? { words.brandName }
    var assistant: String { words.assistant }
    var assistantFirst: String { words.assistantFirst }
    var clockIn: String { words.clockIn }
    var clockOut: String { words.clockOut }
    var rangePrefix: String { words.brandName ?? "worked" }

    // Legacy identifiers are input only. Action keys and stored rows remain unchanged.
    func kind(_ value: String) -> String {
        if value == "clock_in" || value == "clock_out" { return value }
        if value == "wac_in" || value == inKind { return "clock_in" }
        if value == "wac_out" || value == outKind { return "clock_out" }
        return value
    }

    static let legacyClockOutSavedAt = "wac_out_saved_at"

    private func alternatives(_ values: String...) -> String {
        "(?:" + values.map { NSRegularExpression.escapedPattern(for: $0.lowercased()) }.joined(separator: "|") + ")"
    }
    var inPattern: String { alternatives(clockIn, "clock in", "wac in") }
    var outPattern: String { alternatives(clockOut, "clock out", "wac out") }
    var rangePattern: String { alternatives(rangePrefix, "worked", "wac") }
}
