import Foundation
import RipulCmsCore
import RipulCmsUI

/// A site's theme as a person reads it: each named colour, what follows it, and what follows that.
///
/// The theme itself is three lists of names linked to names (docs/cms-theme-tokens.md). This is the
/// same thing the other way round, from a colour to everything a change to it would change.
public struct SiteThemeMap: Equatable, Sendable {
    /// Something the theme gives a colour to.
    public struct Item: Identifiable, Hashable, Sendable {
        public enum Kind: Hashable, Sendable {
            /// One of the 13 meanings every site has.
            case everySite
            /// One of this site's own.
            case own
            /// Something the CMS draws by itself, such as the selected tab.
            case part
            /// One of the colours the site's fade runs through.
            case fade
        }
        /// `primary`, `recordPending`, `components.tabBar.selected`, `gradient.0`. A site may have a meaning
        /// and the CMS a part of the same name (`link`), so a part's says it is one.
        public let id: String
        public let kind: Kind
        /// Its name in the list it is written in: `tabBar.selected`.
        public let key: String
        public let title: String
        public let about: String?
        /// What it links to: a name, or an actual colour where the site has no name for it. For a part the site
        /// leaves alone, what the CMS has it follow. Empty for a meaning it leaves alone.
        public let link: String
        /// False when the site leaves this to the CMS.
        public let isSet: Bool
        /// How it says words in it are lettered. Nil where it leaves that to what it follows.
        public let lettering: CmsLettering?

        init(id: String, kind: Kind, key: String, title: String, about: String?, link: String, isSet: Bool = true, lettering: CmsLettering? = nil) {
            self.id = id; self.kind = kind; self.key = key; self.title = title; self.about = about; self.link = link; self.isSet = isSet; self.lettering = lettering
        }
    }

    /// An item, with what links to it.
    public struct Branch: Identifiable, Hashable, Sendable {
        public let item: Item
        public let followers: [Branch]
        public var id: String { item.id }
        /// This item and everything that follows it.
        public var everything: [Item] { [item] + followers.flatMap(\.everything) }
    }

    public struct Colour: Identifiable, Hashable, Sendable {
        /// Its name in the theme. Nil for a colour written where a name could be, as sites did before colours had names.
        public let name: String?
        /// `#4C2258`.
        public let css: String
        public let followers: [Branch]
        public var id: String { name ?? css }
        public var title: String { name ?? css }
        public var everything: [Item] { followers.flatMap(\.everything) }
    }

    /// Every named colour, used or not, and every colour written without a name.
    public let colours: [Colour]
    /// The meanings the site leaves to the CMS, which works a colour out for each, and what follows them.
    public let unset: [Branch]
    /// What links to nothing, or round in a circle.
    public let broken: [Item]
    private let items: [String: Item]
    /// The next name from each item, and the colour each one ends at.
    private let next: [String: String]
    private let ends: [String: String]
    /// The colours the CMS works out for the meanings left to it.
    private let chosen: [String: String]

    /// - Parameter theme: `SiteDocument.json["theme"]`.
    public init(theme: CmsJSON?, dark: Bool = false) {
        let tokens = Self.tokens(theme)
        let made = Self.items(theme, tokens, dark: dark)
        let known = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var next: [String: String] = [:], ends: [String: String] = [:]
        var broken: [Item] = [], waiting: [String: [Item]] = [:]
        for item in made where item.isSet || item.kind == .part {
            let trace = tokens.follow(item.link, dark: dark)
            switch trace.end {
            case .broken: broken.append(item); continue
            case .colour(let value):
                // The last name on the way is the colour's own, when it has one.
                ends[item.id] = trace.path.last.flatMap { tokens.primitives[$0] == nil ? nil : $0 } ?? Self.written(value)
            case .role: break
            }
            let first = trace.path.first ?? Self.written(item.link)
            next[item.id] = first
            waiting[first, default: []].append(item)
        }
        func branches(_ id: String) -> [Branch] { (waiting[id] ?? []).map { Branch(item: $0, followers: branches($0.id)) } }

        items = known
        self.next = next
        self.ends = ends
        self.broken = broken
        let named = tokens.primitives.keys.sorted().map { Colour(name: $0, css: Self.written(tokens.primitives[$0] ?? ""), followers: branches($0)) }
        let nameless = waiting.keys.filter { tokens.primitives[$0] == nil && Self.isColour($0) }.sorted().map { Colour(name: nil, css: $0, followers: branches($0)) }
        colours = named + nameless
        let left = made.filter { $0.kind == .everySite && !$0.isSet }
        unset = left.map { Branch(item: $0, followers: branches($0.id)) }
        chosen = left.isEmpty ? [:] : Self.chosen(theme, dark: dark)
    }

    // MARK: - Asking it

    public func item(_ id: String) -> Item? { items[id] }
    public var allItems: [Item] { items.values.sorted { $0.id < $1.id } }

    /// A colour by its name, or by its value when it has none.
    public func colour(_ id: String) -> Colour? { colours.first { $0.id == id } }

    /// The colour an item ends at. Nil when the CMS chooses it, or its link is broken.
    public func colour(of item: String) -> Colour? { ends[item].flatMap { colour($0) } }

    /// The colour an item has, whoever chose it: `#4C2258`.
    public func css(of item: String) -> String? {
        if let colour = colour(of: item) { return colour.css }
        return chosen[item] ?? path(from: item).last.flatMap { chosen[$0] }
    }

    /// Each name from an item to its colour: `["warning", "orange"]` for `recordPending`.
    public func path(from item: String) -> [String] {
        var out: [String] = [], at = item
        while let name = next[at], !out.contains(name) { out.append(name); at = name }
        return out
    }

    /// How words in an item are lettered, and which name it has each from: itself, or one that it follows.
    public struct Lettering: Equatable, Sendable {
        public struct Said<Value: Equatable & Sendable>: Equatable, Sendable { public let value: Value, from: String }
        public var size: Said<Double>?, weight: Said<String>?, font: Said<String>?
        var whole: CmsLettering { CmsLettering(size: size?.value, weight: weight?.value, font: font?.value) }
    }

    /// What each says of it by itself.
    var letters: [String: CmsLettering] { items.compactMapValues(\.lettering) }

    /// Nil where neither it nor what it follows says, and each text has its own.
    public func lettering(of item: String) -> Lettering? {
        var found = Lettering()
        for id in [item] + path(from: item) {
            guard let own = items[id]?.lettering else { continue }
            if found.size == nil { found.size = own.size.map { .init(value: $0, from: id) } }
            if found.weight == nil { found.weight = own.weight.map { .init(value: $0, from: id) } }
            if found.font == nil { found.font = own.font.map { .init(value: $0, from: id) } }
        }
        return found == Lettering() ? nil : found
    }

    /// Everything that changes with a colour or an item, the item itself among them.
    public func changes(with id: String) -> [Item] {
        if let colour = colour(id) { return colour.everything }
        guard let item = items[id] else { return [] }
        return [item] + items.values.filter { $0.id != id && path(from: $0.id).contains(id) }.sorted { $0.id < $1.id }
    }

    // MARK: - Reading a theme

    static func tokens(_ theme: CmsJSON?) -> CmsThemeTokens {
        let theme = theme?.objectValue ?? [:]
        func roles(_ key: String) -> [CmsPaletteRole: String] {
            var out: [CmsPaletteRole: String] = [:]
            for (name, value) in theme[key]?.objectValue ?? [:] {
                if let role = CmsPaletteRole.allCases.first(where: { $0.rawValue == name }), let link = value.stringValue { out[role] = link }
            }
            return out
        }
        return CmsThemeTokens(primitives: theme["primitives"]?.objectValue, palette: roles("palette"), darkPalette: roles("darkPalette"),
                              semantic: theme["semantic"]?.objectValue, components: theme["components"]?.objectValue)
    }

    /// The 13 in the CMS's order, then the site's own, the parts and the fade.
    private static func items(_ theme: CmsJSON?, _ tokens: CmsThemeTokens, dark: Bool) -> [Item] {
        func text(_ value: String?) -> String? { value.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
        var out: [Item] = []
        for role in CmsPaletteRole.allCases {
            let link = (dark ? text(tokens.darkPalette[role]) : nil) ?? text(tokens.palette[role])
            out.append(Item(id: role.rawValue, kind: .everySite, key: role.rawValue, title: SiteThemeWords.title(role.rawValue), about: SiteThemeWords.about(role.rawValue), link: link ?? "", isSet: link != nil))
        }
        let own = theme?.objectValue?["semantic"]?.objectValue ?? [:]
        for name in tokens.semantic.keys.sorted() {
            guard let link = (dark ? text(tokens.semantic[name]?.dark) : nil) ?? text(tokens.semantic[name]?.light) else { continue }
            out.append(Item(id: name, kind: .own, key: name, title: SiteThemeWords.title(name), about: text(own[name]?.objectValue?["about"]?.stringValue), link: link, lettering: tokens.semantic[name]?.lettering))
        }
        for part in CmsThemePart.allCases {
            let link = (dark ? text(tokens.components[part.rawValue]?.dark) : nil) ?? text(tokens.components[part.rawValue]?.light)
            out.append(Item(id: id(of: part), kind: .part, key: part.rawValue, title: SiteThemeWords.title(part: part), about: SiteThemeWords.about(part: part), link: link ?? part.usual.rawValue, isSet: link != nil, lettering: tokens.components[part.rawValue]?.lettering))
        }
        let stops = fade(theme, dark: dark)
        for (index, stop) in stops.enumerated() {
            let place = index == 0 ? "start" : index == stops.count - 1 ? "end" : "colour \(index + 1)"
            out.append(Item(id: "gradient.\(index)", kind: .fade, key: String(index), title: "Fade, \(place)", about: "The fade behind page headers and buttons that ask for it", link: stop))
        }
        return out
    }

    /// What the CMS draws with for the meanings a site leaves out: some are shades of ones it has.
    private static func chosen(_ theme: CmsJSON?, dark: Bool) -> [String: String] {
        let theme = theme?.objectValue ?? [:]
        func palette(_ key: String) -> CmsPortalThemeConfig.Palette {
            let own = theme[key]?.objectValue ?? [:]
            func link(_ role: CmsPaletteRole) -> String? { own[role.rawValue]?.stringValue }
            return .init(primary: link(.primary), secondary: link(.secondary), background: link(.background), paper: link(.paper), text: link(.text),
                         mutedText: link(.mutedText), divider: link(.divider), accent: link(.accent), tint: link(.tint), surfaceMuted: link(.surfaceMuted),
                         success: link(.success), warning: link(.warning), error: link(.error))
        }
        // Handed over as it is, not by way of JSON: a slider asks at every step.
        var config = CmsPortalThemeConfig(palette: palette("palette"), darkPalette: palette("darkPalette"))
        (config.primitives, config.semantic) = (theme["primitives"]?.objectValue, theme["semantic"]?.objectValue)
        let drawn = CmsPortalTheme(config: config, effectiveDark: dark)
        return Dictionary(uniqueKeysWithValues: CmsPaletteRole.allCases.map { ($0.rawValue, drawn.rgba(role: $0).css) })
    }

    static func id(of part: CmsThemePart) -> String { "components." + part.rawValue }

    static func fade(_ theme: CmsJSON?, dark: Bool) -> [String] {
        let fade = theme?.objectValue?["gradient"]?.objectValue
        let stops = (dark ? fade?["darkStops"]?.arrayValue : nil) ?? fade?["stops"]?.arrayValue ?? []
        return stops.compactMap(\.stringValue)
    }

    /// One way of writing each colour, so two spellings of it are one.
    static func written(_ css: String) -> String { CmsRGBA(css: css)?.css ?? css }
    static func isColour(_ value: String) -> Bool { value.hasPrefix("#") || value.contains("(") }
}

extension CmsThemePart {
    /// The meaning a part is nearest to when a site gives it no colour ("Usually" in cmsThemeTokens.md).
    var usual: CmsPaletteRole {
        switch self {
        case .tabBarSelected, .link, .formSelected, .formNumber, .formAction, .formSave, .formCancel: return .primary
        case .listHeading, .formValue, .formChoice, .formSum, .formRaisedLabel, .formRaisedValue, .formRaisedChoice: return .text
        case .formDelete, .formError: return .error
        case .badgeIcon: return .paper
        case .formLabel, .formHeading, .formSection, .formHint, .formSmallPrint, .formRaisedHeading: return .mutedText
        case .formLine, .formRaisedLine: return .divider
        }
    }
}

/// The theme's names in words.
enum SiteThemeWords {
    private static let known: [String: (title: String, about: String)] = [
        "primary": ("Main", "The site's own colour: buttons, headings and amounts"),
        "secondary": ("Second", "Beside the main colour"),
        "accent": ("Accent", "Links, and what can be tapped"),
        "tint": ("Tint", "A pale wash behind icons and chosen rows"),
        "background": ("Page", "Behind everything"),
        "paper": ("Card", "Cards and sheets"),
        "surfaceMuted": ("Inset", "Fields and wells inside a card"),
        "divider": ("Line", "Lines between rows"),
        "text": ("Text", "Words"),
        "mutedText": ("Quiet text", "Labels and details"),
        "success": ("Success", "Saved, done"),
        "warning": ("Warning", "Needs attention"),
        "error": ("Error", "Problems, and deleting"),
    ]
    /// "17, semibold".
    static func lettering(_ lettering: CmsLettering?) -> String {
        [lettering?.size.map { $0.formatted(.number.precision(.fractionLength(0...1))) }, lettering?.weight].compactMap(\.self).joined(separator: ", ")
    }

    private static func words(_ part: CmsThemePart) -> (title: String, about: String) {
        switch part {
        case .tabBarSelected: return ("Selected tab", "The tab you are on")
        case .link: return ("Links in text", "Words that open something")
        case .listHeading: return ("Headings in lists", "Over some of a list's rows, such as a week")
        case .badgeIcon: return ("Symbols on badges", "On a round of a row's own colour. Black or white by itself, whichever is read there")
        case .formSelected: return ("Ticks and switches", "What is ticked, chosen or switched on")
        case .formValue: return ("Filled-in answers", "What people type or choose on a form")
        case .formHeading: return ("Form headings", "Over several fields")
        case .formSection: return ("Folding sections", "The name on the chip that folds a part of a form")
        case .formNumber: return ("Card numbers", "The round behind a numbered card's number")
        case .formLabel: return ("Field names", "What each field on a form is called")
        case .formChoice: return ("Choices", "What a switch, a tick box or a choice says")
        case .formSum: return ("Lines of a sum", "What each amount is for, and the amount. The total is a heading")
        case .formAction: return ("Words you tap", "Add another, and what else does something on a form")
        case .formHint: return ("Hints", "What an empty field says, and the line that explains one")
        case .formSmallPrint: return ("Small print", "What a form says about itself, or about a part of it")
        case .formLine: return ("Form lines", "Under a field, and between the parts of a form")
        case .formError: return ("Form errors", "What is wrong with an answer, or with saving")
        case .formSave: return ("Save button", "The fill of a form's Save")
        case .formCancel: return ("Cancel", "A form's Cancel")
        case .formDelete: return ("Delete", "A form's Delete")
        case .formRaisedHeading: return ("Headings over cards", "On a form made of cards, where it isn't as on other forms")
        case .formRaisedLabel: return ("Field names on cards", "On a form made of cards, where they aren't as on other forms")
        case .formRaisedValue: return ("Answers on cards", "On a form made of cards, where they aren't as on other forms")
        case .formRaisedChoice: return ("Choices on cards", "On a form made of cards, where they aren't as on other forms")
        case .formRaisedLine: return ("Lines on cards", "On a form made of cards, where they aren't as on other forms")
        }
    }

    static func title(part: CmsThemePart) -> String { words(part).title }
    static func about(part: CmsThemePart) -> String { words(part).about }

    static func about(_ id: String) -> String? { known[id]?.about }

    /// What a place in the theme is called: `semantic.recordPending.dark` is "Record pending, in the dark". Nil for
    /// what isn't a colour.
    static func title(path: [String]) -> String? {
        guard let list = path.first, path.count > 1 else { return nil }
        var name = Array(path.dropFirst()), rest = ""
        switch list {
        case "primitives": return name.joined(separator: ".")
        case "palette": return title(name[0])
        case "darkPalette": return title(name[0]) + ", in the dark"
        case "semantic", "components":
            // `components` has keys with a dot in them: `components.tabBar.selected.light`.
            if name.count > 1, let end = ["light": "", "dark": ", in the dark", "about": ", what it is for"][name[name.count - 1]] {
                rest = end
                name.removeLast()
            }
            let key = name.joined(separator: "."), part = list == "components" ? CmsThemePart(rawValue: key) : nil
            return (part.map(title(part:)) ?? title(key)) + rest
        default: return nil
        }
    }

    /// `recordPendingText` is "Record pending text".
    static func title(_ id: String) -> String {
        if let known = known[id] { return known.title }
        var words = ""
        for character in id {
            if character.isUppercase || (character.isNumber && words.last?.isNumber == false) { words += " " }
            words += character.lowercased()
        }
        let trimmed = words.trimmingCharacters(in: .whitespaces)
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }
}

/// Colours that belong together, for a list of them.
public enum SiteColourFamily: String, CaseIterable, Sendable {
    case purples = "Purples", pinks = "Pinks", reds = "Reds", oranges = "Oranges", yellows = "Yellows"
    case greens = "Greens", teals = "Teals", blues = "Blues", greys = "Greys"

    public init(css: String) {
        guard let rgba = CmsRGBA(css: css) else { self = .greys; return }
        let colour = SiteColour(rgba)
        guard colour.strength >= 0.025 else { self = .greys; return }
        switch colour.hue {
        case 38..<78: self = .oranges
        case 78..<115: self = .yellows
        case 115..<157: self = .greens
        case 157..<212: self = .teals
        case 212..<280: self = .blues
        case 280..<336: self = .purples
        case 336..., ..<8: self = .pinks
        default: self = .reds
        }
    }

    /// The families a theme has, the one with the most following it first and greys last. In each, the
    /// colour with the most following it comes first.
    static func sorted(_ colours: [SiteThemeMap.Colour]) -> [(family: SiteColourFamily, colours: [SiteThemeMap.Colour])] {
        let count = Dictionary(uniqueKeysWithValues: colours.map { ($0.id, $0.everything.count) })
        return Dictionary(grouping: colours) { SiteColourFamily(css: $0.css) }
            .map { family, colours in (family, colours.sorted { (count[$1.id] ?? 0, $0.id) < (count[$0.id] ?? 0, $1.id) }) }
            .sorted { a, b in
                if (a.family == .greys) != (b.family == .greys) { return b.family == .greys }
                let x = a.colours.reduce(0) { $0 + (count[$1.id] ?? 0) }, y = b.colours.reduce(0) { $0 + (count[$1.id] ?? 0) }
                return x != y ? x > y : a.family.rawValue < b.family.rawValue
            }
    }
}
