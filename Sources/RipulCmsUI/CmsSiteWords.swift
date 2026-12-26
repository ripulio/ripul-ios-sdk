import Foundation

/// A site's own words for the things the blocks name: the product, its
/// assistant, clocking in and clocking out. Twin of `cmsSiteWords.ts`.
///
/// Set once for the whole site (`portalConfig.words`), so nothing here knows
/// any one site. A site that sets nothing gets plain words.
public struct CmsSiteWords: Codable, Equatable, Sendable {
    /// What the site calls its product, in its own casing.
    public var brandName: String?
    /// What it calls its assistant.
    public var assistantName: String?
    /// Its words for clocking in, as a verb.
    public var clockInVerb: String?
    /// Its words for clocking out, as a verb.
    public var clockOutVerb: String?

    public init(brandName: String? = nil, assistantName: String? = nil, clockInVerb: String? = nil, clockOutVerb: String? = nil) {
        self.brandName = Self.word(brandName)
        self.assistantName = Self.word(assistantName)
        self.clockInVerb = Self.word(clockInVerb)
        self.clockOutVerb = Self.word(clockOutVerb)
    }

    /// A definition is data: a word that isn't text is no word, and never costs the site its other settings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
        self.init(brandName: text(.brandName), assistantName: text(.assistantName),
                  clockInVerb: text(.clockInVerb), clockOutVerb: text(.clockOutVerb))
    }

    private static func word(_ raw: String?) -> String? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    // MARK: Ready to write with

    public var brand: String { brandName ?? "the app" }
    /// To begin a sentence: a site's own casing is kept, plain words get their capital.
    public var brandFirst: String { brandName ?? "The app" }
    public var assistant: String { assistantName ?? "the assistant" }
    public var assistantFirst: String { assistantName ?? "The assistant" }
    public var clockIn: String { clockInVerb ?? "clock in" }
    public var clockOut: String { clockOutVerb ?? "clock out" }
    /// A button that asks about something: "Ask Acme", or "Ask".
    public var ask: String { brandName.map { "Ask \($0)" } ?? "Ask" }
}
