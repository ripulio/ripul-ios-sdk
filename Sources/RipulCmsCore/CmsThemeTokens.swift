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
// A meaning or a part may also say how large and how heavy words in it are (`size`, `weight`), and one that
// doesn't has it from the meaning it links to: Job name → Row title.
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
    /// The symbol on a badge, a round in a row's own colour. One the site leaves out is black or white, whichever is read on it.
    case badgeIcon = "badge.icon"
    /// The heading over some of a list's rows, such as a week's. One the site leaves out is in its text colour, as large as a row's title.
    case listHeading = "list.heading"
    /// A ticked box, a chosen option, a switch that is on.
    case formSelected = "form.selected"
    /// What has been entered or chosen in a field.
    case formValue = "form.value"
    /// The heading over several fields.
    case formHeading = "form.heading"
    /// The name of a section that folds, on the chip that folds it.
    case formSection = "form.section"
    /// The round behind a numbered card's number, such as 1 Choose the job.
    case formNumber = "form.number"
    /// A field's name.
    case formLabel = "form.label"
    /// What a switch, a tick box or a choice says.
    case formChoice = "form.choice"
    /// A line of a sum: what it is for, and how much. Its total is a heading.
    case formSum = "form.sum"
    /// Words on a form that do something when they are tapped, such as Add another.
    case formAction = "form.action"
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
    /// The same five where a form is cards of their own (`sectionStyle: "raised"`): there a heading is on the page and a field's name
    /// over its answer. One that a site leaves out is as it is on any other form.
    case formRaisedHeading = "form.raised.heading"
    case formRaisedLabel = "form.raised.label"
    case formRaisedValue = "form.raised.value"
    case formRaisedChoice = "form.raised.choice"
    case formRaisedLine = "form.raised.line"

    /// One of those five.
    package var isOnRaisedCards: Bool { rawValue.hasPrefix("form.raised.") }

    /// Until a site says it, something else is drawn there: another part, or black or white by what is behind it.
    package var waitsToBeSaid: Bool { isOnRaisedCards || self == .badgeIcon || self == .listHeading }

    /// The part that stands before this one on such a card.
    package var onRaisedCards: CmsThemePart? {
        switch self {
        case .formHeading: .formRaisedHeading
        case .formLabel: .formRaisedLabel
        case .formValue: .formRaisedValue
        case .formChoice: .formRaisedChoice
        case .formLine: .formRaisedLine
        default: nil
        }
    }
}

// MARK: - Lettering

/// How words in a meaning are lettered, as far as the theme says.
public struct CmsLettering: Hashable, Sendable {
    /// In points, at the phone's usual text size.
    public var size: Double?
    /// One of `weights`.
    public var weight: String?
    /// The name of one of the theme's fonts (`CmsThemeFonts`). Where nothing says, words are in the site's own.
    public var font: String?

    public init(size: Double? = nil, weight: String? = nil, font: String? = nil) { (self.size, self.weight, self.font) = (size, weight, font) }

    public static let weights = ["regular", "medium", "semibold", "bold"]
    /// Outside these a slip would hide words, or fill the screen with one.
    public static let sizes: ClosedRange<Double> = 8...96

    /// What a token says of it: nil for a bare link, and a value of the wrong kind is left out.
    package init?(_ token: CmsJSON?) {
        guard let token = token?.objectValue else { return nil }
        size = token["size"]?.doubleValue.flatMap { Self.sizes.contains($0) ? $0 : nil }
        weight = token["weight"]?.stringValue.flatMap { Self.weights.contains($0) ? $0 : nil }
        font = token["font"]?.stringValue.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.range(of: "^[a-z][A-Za-z0-9]{0,39}$", options: .regularExpression) == nil ? nil : $0 }
        if isEmpty { return nil }
    }

    public var isEmpty: Bool { size == nil && weight == nil && font == nil }

    /// A token that says this of it, and keeps the rest of what it says. One that says no more than its link is that link again.
    package func said(by token: CmsJSON?) -> CmsJSON? {
        var o = token?.objectValue ?? token.map { ["light": $0] } ?? [:]
        // Made larger or smaller, it is so on every screen: a narrower one keeps its share of the size, in whole points.
        if let below = o["sizeBelow"]?.objectValue {
            if let size, let was = o["size"]?.doubleValue, was > 0, size != was {
                o["sizeBelow"] = .object(below.mapValues { own in own.doubleValue.map { .number(min(max(($0 * size / was).rounded(), Self.sizes.lowerBound), Self.sizes.upperBound)) } ?? own })
            } else if size == nil { o["sizeBelow"] = nil }
        }
        o["size"] = size.map(CmsJSON.number)
        o["weight"] = weight.map(CmsJSON.string)
        o["font"] = font.map(CmsJSON.string)
        return o.isEmpty ? nil : o.count == 1 ? o["light"] ?? .object(o) : .object(o)
    }

    /// This, and what `other` says where this says nothing.
    func over(_ other: CmsLettering?) -> CmsLettering { CmsLettering(size: size ?? other?.size, weight: weight ?? other?.weight, font: font ?? other?.font) }

    /// The screens a token has a size of its own for, narrowest first (`sizeBelow`: the size on one narrower than so many points, by that
    /// width). What no screen or no text can have is left out.
    static func narrow(_ token: CmsJSON) -> [(below: Double, size: Double)] {
        CmsThemeTokens.below(token.objectValue?["sizeBelow"]).compactMap { below, said in
            said.doubleValue.flatMap { sizes.contains($0) ? (below, $0) : nil }
        }
    }

    /// A theme's meanings, or its parts, as a screen this wide has them: each with a size for one as narrow is that large. Nil where
    /// nothing is. The web's `themeAt`.
    package static func at(width: Double, _ tokens: [String: CmsJSON]?) -> [String: CmsJSON]? {
        var out = tokens, changed = false
        for (name, token) in tokens ?? [:] {
            guard let own = narrow(token).first(where: { width < $0.below })?.size, var o = token.objectValue, o["size"]?.doubleValue != own else { continue }
            o["size"] = .number(own)
            out?[name] = .object(o)
            changed = true
        }
        return changed ? out : nil
    }

    /// The nearest of the CMS's own text sizes, which says how it grows with the phone's.
    public static func style(near size: Double) -> String {
        // `headline` and `body` are as large as each other.
        CmsPrimitives.textStyles.filter { $0.key != "headline" }.min { (abs($0.value - size), $0.value) < (abs($1.value - size), $1.value) }?.key ?? "body"
    }
}

// MARK: - The links

/// The part of a site's theme that is names linked to names, and the way through them.
public struct CmsThemeTokens: Equatable, Sendable {
    /// What a `sizeBelow` says, by the screens it says it for, narrowest first: what is so on one narrower than that many points. A width
    /// no screen has is left out. The web's `belowWidths`.
    package static func below(_ sizeBelow: CmsJSON?) -> [(below: Double, said: CmsJSON)] {
        (sizeBelow?.objectValue ?? [:]).compactMap { width, said in
            let digits = Array(width.utf8)
            guard digits.count == 3 || digits.count == 4, digits[0] != UInt8(ascii: "0"), digits.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                  let below = Double(width) else { return nil }
            return (below, said)
        }.sorted { $0.below < $1.below }
    }

    /// What a meaning or a part links to. `dark` unset is the light link.
    public struct Link: Equatable, Sendable {
        public var light: String?
        public var dark: String?
        /// The same in both modes.
        public var lettering: CmsLettering?
        /// What a fill of it runs to, from the leading side to the trailing one: another name, the same in both modes.
        public var to: String?

        public init(light: String?, dark: String? = nil, lettering: CmsLettering? = nil, to: String? = nil) {
            self.light = light; self.dark = dark; self.lettering = lettering; self.to = to
        }

        /// A name, or `{ light, dark, to, about, size, weight }`; nil for anything else.
        init?(_ json: CmsJSON) {
            if let name = json.stringValue { self.init(light: name); return }
            guard let o = json.objectValue else { return nil }
            self.init(light: o["light"]?.stringValue, dark: o["dark"]?.stringValue, lettering: CmsLettering(json), to: o["to"]?.stringValue)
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

    // MARK: Fills that run

    /// Where a fill of a meaning runs to: what it says itself, else what the next on its way does. Nil where none says.
    public func run(of name: String, dark: Bool) -> Trace? { run(along: meaning(name, dark: dark).path, from: nil, dark: dark) }

    /// The same of one of the CMS's parts.
    public func run(of part: CmsThemePart, dark: Bool) -> Trace? {
        guard let own = components[part.rawValue] else { return nil }
        return run(along: own.link(dark: dark).map { follow($0, dark: dark).path } ?? [], from: own.to, dark: dark)
    }

    private func run(along path: [String], from own: String?, dark: Bool) -> Trace? {
        guard let to = Self.text(own) ?? path.lazy.compactMap({ Self.text(semantic[$0]?.to) }).first else { return nil }
        let trace = follow(to, dark: dark)
        return trace.end == .broken ? nil : trace
    }

    // MARK: Lettering

    /// How words in a meaning are lettered: what it says itself, else what the next on its way does. Nil where none says.
    public func lettering(of name: String) -> CmsLettering? { lettering(along: meaning(name, dark: false).path, from: semantic[name]?.lettering) }

    /// The same of one of the CMS's parts.
    public func lettering(of part: CmsThemePart) -> CmsLettering? {
        guard let own = components[part.rawValue] else { return nil }
        return lettering(along: own.link(dark: false).map { follow($0, dark: false).path } ?? [], from: own.lettering)
    }

    private func lettering(along path: [String], from own: CmsLettering?) -> CmsLettering? {
        let all = path.reduce(own ?? CmsLettering()) { $0.over(semantic[$1]?.lettering) }
        return all.isEmpty ? nil : all
    }

    /// A style's JSON with the size and weight of each part whose colour's name says them. One name has one look, wherever it is.
    package func lettered(_ json: CmsJSON) -> CmsJSON {
        switch json {
        case .object(var o):
            for (key, value) in o { o[key] = lettered(value) }
            guard o["size"] != nil || o["weight"] != nil, let name = o["color"]?.stringValue.flatMap(CmsColourName.init), !name.isRole, name.variant == nil, let own = lettering(of: name.name) else { return .object(o) }
            if let size = own.size { o["size"] = .number(size) }
            let weights: [String: Double] = ["regular": 400, "medium": 500, "semibold": 600, "bold": 700]
            if let weight = own.weight.flatMap({ weights[$0] }) { o["weight"] = .number(weight) }
            return .object(o)
        case .array(let list): return .array(list.map(lettered))
        default: return json
        }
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
