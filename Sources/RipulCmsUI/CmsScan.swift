import Foundation

/// A form's answer read from a barcode or QR code (`scan` on an input): the web's `cmsScan.ts`, held to `cmsScan.cases.json`.
/// Which formats are read, what a code is written as, and which of a choice's rows a code is.
struct CmsScan: Equatable, Sendable {
    static let every = ["qr", "ean13", "ean8", "upca", "upce", "code128", "code39", "code93", "itf", "codabar", "pdf417", "aztec", "datamatrix"]

    var formats: [String]
    /// On a choice: the column that holds the code, its value unless named.
    var column: String?
    /// Opens the camera with the form, once, while the input is empty.
    var auto = false

    /// What an input's `scan` asks for: `true`, or `{ formats, column, auto }`. Names nobody knows are left out; none left means all.
    init?(_ raw: CmsJSON?) {
        if raw == .bool(true) { formats = Self.every; return }
        guard let asked = raw?.objectValue else { return nil }
        var named: [String] = []
        if case .array(let names)? = asked["formats"] { named = Self.every.filter { names.contains(.string($0)) } }
        formats = named.isEmpty ? Self.every : named
        column = asked.string("column").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        auto = asked["auto"] == .bool(true)
    }

    /// The formats a reader has to look for. A UPC-A code is an EAN-13 one that begins with 0, and an iPhone reports it as that,
    /// so asking for one looks for both and `text` sorts them out.
    static func looksFor(_ formats: [String]) -> [String] {
        let both = formats.contains("upca") || formats.contains("ean13")
        return every.filter { formats.contains($0) || (both && ["upca", "ean13"].contains($0)) }
    }

    private static func digits(_ text: some StringProtocol, _ counts: Set<Int>) -> Bool {
        counts.contains(text.utf8.count) && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    /// What a code that was read is written as, or nil when it isn't a kind that was asked for. A UPC-A code has the 12 digits
    /// printed under it, whichever way it was reported, unless only EAN-13 is wanted.
    static func text(_ code: String, format: String, formats: [String]) -> String? {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{0}"..."\u{1F}")))
        guard !text.isEmpty else { return nil }
        let upca = format == "upca" && digits(text, [12]) ? text : format == "ean13" && text.hasPrefix("0") && digits(text, [13]) ? String(text.dropFirst()) : nil
        if let upca { return formats.contains("upca") ? upca : formats.contains("ean13") ? "0" + upca : nil }
        return formats.contains(format) ? text : nil
    }

    /// A product number at its full 14 digits, so that the same product written with 12, 13 or 14 is the same.
    private static func productNumber(_ text: String) -> String? {
        digits(text, [8, 12, 13, 14]) ? String(repeating: "0", count: 14 - text.utf8.count) + text : nil
    }

    /// Which of a choice's rows a code is: the first whose column holds it; else the only one that holds it in other capitals; else
    /// the first with the same product number written with more or fewer noughts.
    static func row(_ rows: [[String: CmsJSON]], column: String, code: String) -> Int? {
        let wanted = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return nil }
        let held = rows.map { row -> String in
            switch row[column] {
            case .string(let text)?: return text.trimmingCharacters(in: .whitespacesAndNewlines)
            case .number(let n)?: return CmsActionForm.numberString(n)
            case .bool(let b)?: return b ? "true" : "false"
            default: return ""
            }
        }
        if let exact = held.firstIndex(of: wanted) { return exact }
        let alike = held.indices.filter { held[$0].lowercased() == wanted.lowercased() }
        if alike.count == 1 { return alike[0] }
        guard let product = productNumber(wanted) else { return nil }
        return held.firstIndex { productNumber($0) == product }
    }
}
