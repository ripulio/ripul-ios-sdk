import Foundation

// A CMS site's colours in three tiers (docs/cms-theme-tokens.md):
//
//   primitives  raw colours by name (`plum`: `#4C2258`). The only place an actual
//               colour is written.
//   meanings    the 13 every site has (`palette`, relinked in dark mode by
//               `darkPalette`) and the site's own (`semantic`). Each links to a
//               primitive, or to another meaning: `recordPending`: `warning`.
//   parts       `components`: what the CMS draws by itself, such as the selected tab.
//
// The twin of `chrome-extension/packages/shared-types/src/cmsThemeTokens.ts`, held to
// what the web gives by `cmsThemeTokens.cases.json` (CmsThemeTokensTests).

// MARK: - A colour's name

/// A `color.*` name read: which meaning, and which variant of it.
public struct CmsColourName: Equatable, Sendable {
    public enum Variant: String, Sendable {
        /// The colour at 14%, a wash behind words in it.
        case soft
        /// The ink that reads on it.
        case contrast

        /// This variant of a colour, as 0…1 channels (MUI's `alpha` and `getContrastText`).
        public func of(r: Double, g: Double, b: Double) -> (r: Double, g: Double, b: Double, a: Double) {
            switch self {
            case .soft:
                return (r, g, b, 0.14)
            case .contrast:
                func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
                let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
                return 1.05 / (luminance + 0.05) >= 3 ? (1, 1, 1, 1) : (0, 0, 0, 0.87)
            }
        }
    }

    /// A role (`primary`), or the bare name of one of the site's own (`recordPending`).
    public let name: String
    /// The role, when it is one of the 13 every site has.
    public let role: CmsPaletteRole?
    public let variant: Variant?

    public var isRole: Bool { role != nil }

    /// `color.*` names that are neither: they stay what they always were.
    static let fixed: Set<String> = ["color.info", "color.text.disabled", "color.common.white", "color.common.black"]
    /// Words that already have another sense after `color.`. The gradient is a fill, not a colour.
    private static let taken: Set<String> = ["common", "gradient", "info"]

    /// nil for the gradient, one of the fixed names, or anything that isn't a colour's name.
    public init?(_ value: String) {
        let whole = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard whole.hasPrefix("color."), !Self.fixed.contains(whole) else { return nil }
        var word = String(whole.dropFirst("color.".count))
        var found: Variant?
        if Self.role(word) == nil, let dot = word.lastIndex(of: "."), dot != word.startIndex,
           let v = Variant(rawValue: String(word[word.index(after: dot)...])) {
            found = v
            word = String(word[..<dot])
        }
        let role = Self.role(word)
        guard role != nil || (Self.isWord(word) && !Self.taken.contains(word)) else { return nil }
        name = role?.rawValue ?? word
        self.role = role
        variant = found
    }

    /// A block writes `text` and `mutedText` as `color.text.primary` and `color.text.secondary`.
    private static func role(_ word: String) -> CmsPaletteRole? {
        switch word {
        case "text.primary": return .text
        case "text.secondary": return .mutedText
        default: return CmsPaletteRole.role(named: word)
        }
    }

    /// Letters and digits, a letter first.
    private static func isWord(_ s: String) -> Bool {
        func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) }
        guard let first = s.utf8.first, isLetter(first) else { return false }
        return s.utf8.allSatisfy { isLetter($0) || (48...57).contains($0) }
    }
}

// MARK: - The parts the CMS draws by itself

/// Something the CMS draws without a page saying how. A site gives one a colour in its
/// theme's `components`; one it leaves out keeps the colour it always had.
public enum CmsThemePart: String, CaseIterable, Sendable {
    /// The selected tab's icon and label.
    case tabBarSelected = "tabBar.selected"
    /// Links in text.
    case link
    /// A ticked box, a chosen option, a switch that is on.
    case formSelected = "form.selected"
    /// What has been entered or chosen in a field.
    case formValue = "form.value"
    /// A field's name, and a heading over several.
    case formLabel = "form.label"
    /// What an empty field says, and the line that explains one.
    case formHint = "form.hint"
    /// Words about the whole form, or a part of it.
    case formSmallPrint = "form.smallPrint"
    /// The line under a field, and between a form's parts.
    case formLine = "form.line"
    /// What is wrong with an answer, or with saving.
    case formError = "form.error"
    /// The fill of a form's Save button.
    case formSave = "form.save"
    /// A form's Cancel.
    case formCancel = "form.cancel"
    /// A form's Delete.
    case formDelete = "form.delete"
}

// MARK: - The links

/// The part of a site's theme that is names linked to names, and the way through them.
public struct CmsThemeTokens: Equatable, Sendable {
    /// What a meaning or a part links to. `dark` unset is the light link.
    public struct Link: Equatable, Sendable {
        public var light: String?
        public var dark: String?

        public init(light: String?, dark: String? = nil) { self.light = light; self.dark = dark }

        /// A name, or `{ light, dark, about }`; nil for anything else.
        init?(_ json: CmsJSON) {
            if let name = json.stringValue { self.init(light: name); return }
            guard let o = json.objectValue else { return nil }
            self.init(light: o["light"]?.stringValue, dark: o["dark"]?.stringValue)
        }

        func link(dark isDark: Bool) -> String? {
            (isDark ? CmsThemeTokens.text(dark) : nil) ?? CmsThemeTokens.text(light)
        }
    }

    public var primitives: [String: String]
    /// The 13, each a link or a colour.
    public var palette: [CmsPaletteRole: String]
    public var darkPalette: [CmsPaletteRole: String]
    public var semantic: [String: Link]
    public var components: [String: Link]

    public init(primitives: [String: String] = [:], palette: [CmsPaletteRole: String] = [:], darkPalette: [CmsPaletteRole: String] = [:],
                semantic: [String: Link] = [:], components: [String: Link] = [:]) {
        self.primitives = primitives; self.palette = palette; self.darkPalette = darkPalette
        self.semantic = semantic; self.components = components
    }

    /// From a theme's JSON. A value of the wrong kind is left out, as unset.
    package init(primitives: [String: CmsJSON]?, palette: [CmsPaletteRole: String], darkPalette: [CmsPaletteRole: String],
                 semantic: [String: CmsJSON]?, components: [String: CmsJSON]?) {
        self.init(primitives: primitives?.compactMapValues(\.stringValue) ?? [:], palette: palette, darkPalette: darkPalette,
                  semantic: semantic?.compactMapValues(Link.init) ?? [:], components: components?.compactMapValues(Link.init) ?? [:])
    }

    /// Where a link leads.
    public enum End: Equatable, Sendable {
        /// An actual colour, as the theme writes it.
        case colour(String)
        /// A meaning every site has that this theme leaves unset: the renderer's own colour for it.
        case role(CmsPaletteRole)
        /// A name that is nothing, or links that go round in a circle.
        case broken
    }

    public struct Trace: Equatable, Sendable {
        /// Every name passed through, in order: `recordPending`, `warning`, `orange`.
        public var path: [String]
        public var end: End

        /// The first of the 13 it goes through: what an app that draws the site in its
        /// own colours follows (`CmsThemeSource.host`).
        public var role: CmsPaletteRole? { path.lazy.compactMap(CmsPaletteRole.role(named:)).first }
    }

    /// An actual colour, `#4C2258` or `rgb(…)`, as opposed to a name.
    private static func isColourValue(_ v: String) -> Bool { v.hasPrefix("#") || v.contains("(") }

    private static func text(_ v: String?) -> String? {
        guard let t = v?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private enum Step { case link(String), unset(End), notAMeaning }

    /// A meaning's own link. The 13 are reserved, so a site can't have one of its own called `primary`.
    private func step(_ name: String, dark: Bool) -> Step {
        if let role = CmsPaletteRole.role(named: name) {
            let link = (dark ? Self.text(darkPalette[role]) : nil) ?? Self.text(palette[role])
            return link.map(Step.link) ?? .unset(.role(role))
        }
        guard let own = semantic[name] else { return .notAMeaning }
        return own.link(dark: dark).map(Step.link) ?? .unset(.broken)
    }

    /// Follow a link written inside the theme. A primitive's name wins over a meaning's.
    public func follow(_ link: String, dark: Bool) -> Trace { follow(link, dark: dark, from: []) }

    private func follow(_ start: String, dark: Bool, from passed: [String]) -> Trace {
        var link = start.trimmingCharacters(in: .whitespacesAndNewlines)
        var path = passed
        var seen = Set(passed)
        while true {
            if Self.isColourValue(link) { return Trace(path: path, end: .colour(link)) }
            let name = link.hasPrefix("color.") ? String(link.dropFirst("color.".count)) : link
            if let primitive = Self.text(primitives[name]) {
                path.append(name)
                return Trace(path: path, end: Self.isColourValue(primitive) ? .colour(primitive) : .broken)
            }
            let next = step(name, dark: dark)
            if case .notAMeaning = next { return Trace(path: path, end: .broken) }
            path.append(name)
            guard seen.insert(name).inserted else { return Trace(path: path, end: .broken) }
            if case .unset(let end) = next { return Trace(path: path, end: end) }
            if case .link(let onward) = next { link = onward }
        }
    }

    /// Where a meaning leads in one mode: one of the 13 or of the site's own, by its bare name.
    public func meaning(_ name: String, dark: Bool) -> Trace {
        switch step(name, dark: dark) {
        case .notAMeaning: return Trace(path: [name], end: .broken)
        case .unset(let end): return Trace(path: [name], end: end)
        case .link(let link): return follow(link, dark: dark, from: [name])
        }
    }

    /// Where the theme sends one of the CMS's parts; nil when it names none, or one that leads nowhere.
    public func part(_ part: CmsThemePart, dark: Bool) -> Trace? {
        guard let link = components[part.rawValue]?.link(dark: dark) else { return nil }
        let trace = follow(link, dark: dark)
        return trace.end == .broken ? nil : trace
    }

    /// The palette in one mode with every link followed to its colour. A role left unset, or
    /// linked to nothing, is left out, so the renderer's own colour stands.
    public func colours(dark: Bool) -> [CmsPaletteRole: String] {
        var out: [CmsPaletteRole: String] = [:]
        for role in CmsPaletteRole.allCases {
            if case .colour(let colour) = meaning(role.rawValue, dark: dark).end { out[role] = colour }
        }
        return out
    }

    /// Whether a colour of the site's own leads to `role`, however many names are between them, in light.
    public func follows(_ colour: CmsPaletteRole, _ role: CmsPaletteRole) -> Bool {
        if colour == role { return true }
        guard let name = CmsColourName(colour.rawValue), name.variant == nil else { return false }
        return meaning(name.name, dark: false).path.contains(role.rawValue)
    }

    /// Whether this theme has the colour: any the CMS has, and one of the site's own that leads
    /// somewhere. A style that names another keeps its built-in colour (the web's `knownThemeColour`).
    public func knows(_ colour: CmsPaletteRole) -> Bool {
        guard let name = CmsColourName(colour.rawValue), !name.isRole else { return true }
        return semantic[name.name] != nil && meaning(name.name, dark: false).end != .broken
    }

    /// A style's JSON less the settings that name a colour of the site's own it doesn't have.
    package func withoutUnknownColours(_ json: CmsJSON) -> CmsJSON {
        switch json {
        case .object(let o):
            return .object(o.compactMapValues { value in
                if let role = value.stringValue.flatMap(CmsPaletteRole.init(rawValue:)), !knows(role) { return nil }
                return withoutUnknownColours(value)
            })
        case .array(let list):
            return .array(list.map(withoutUnknownColours))
        default:
            return json
        }
    }
}
