import Foundation

/// A colour as a style, a layout node or an action names it: one of the 13 meanings
/// every site has (`primary`), or any other `color.*` name: one the site's own theme
/// adds (`color.recordPending`), or a colour's `.soft` wash or `.contrast` ink
/// (docs/cms-theme-tokens.md). Never a value, so the dark palette and any change to
/// the theme restyle everything that names it.
///
/// Whether the site *has* a name of its own is its theme's to say
/// (`CmsThemeTokens.knows`): this only says the words are a colour's name.
public struct CmsPaletteRole: RawRepresentable, Hashable, Sendable, Codable, CaseIterable {
    public let rawValue: String

    /// Twin of the web's `themeColour`: nil for the gradient (a fill, not a colour),
    /// for a value (`#4C2258`), and for a word that is no colour's name.
    public init?(rawValue: String) {
        if let role = Self.role(named: rawValue) { self = role; return }
        let name = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if CmsColourName.fixed.contains(name) { self.rawValue = name; return }
        guard let colour = CmsColourName(name) else { return nil }
        // `color.primary` is `primary`, so one meaning is one value.
        self.rawValue = colour.isRole && colour.variant == nil ? colour.name : name
    }

    private init(role: String) { rawValue = role }

    public static let primary = CmsPaletteRole(role: "primary")
    public static let secondary = CmsPaletteRole(role: "secondary")
    public static let accent = CmsPaletteRole(role: "accent")
    public static let tint = CmsPaletteRole(role: "tint")
    public static let background = CmsPaletteRole(role: "background")
    public static let paper = CmsPaletteRole(role: "paper")
    public static let surfaceMuted = CmsPaletteRole(role: "surfaceMuted")
    public static let divider = CmsPaletteRole(role: "divider")
    public static let text = CmsPaletteRole(role: "text")
    public static let mutedText = CmsPaletteRole(role: "mutedText")
    public static let success = CmsPaletteRole(role: "success")
    public static let warning = CmsPaletteRole(role: "warning")
    public static let error = CmsPaletteRole(role: "error")

    /// The 13 every site has, in the web's order.
    public static let allCases: [CmsPaletteRole] = [
        .primary, .secondary, .accent, .tint,
        .background, .paper, .surfaceMuted, .divider,
        .text, .mutedText,
        .success, .warning, .error,
    ]

    private static let byName = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0) })

    /// One of the 13 by its own bare name, and nothing else.
    static func role(named name: String) -> CmsPaletteRole? { byName[name] }
}
