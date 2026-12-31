import Foundation

// A theme's fonts by name, and what a site's theme is on each platform that draws it: iPhone, Android and the web
// (docs/architecture/cmsThemePlatforms.md in the web app).
//
//   "designedFor": "ios",
//   "fonts": { "brand": { "ios": "Avenir Next", "android": "Lato" }, "heading": "brand" },
//   "platforms": { "web": { "defaultControlStyle": "ios" } }
//
// The rest of a theme points at a font's name, as it does at a colour's. Every word is in `brand` and every heading in `heading`,
// which follows `brand` until it says otherwise. A site that names no fonts has the two all the same: `brand` is what its
// `typography.fontFamily` begins with. Nothing there means the same there, and never that something is missing: a font a device lacks
// has a stand-in by itself (`CmsFreeFonts`).
//
// The twin of `chrome-extension/packages/shared-types/src/cmsThemePlatforms.ts`, held to it by
// `cmsThemePlatforms.cases.json` (CmsThemePlatformsTests).

/// The iPhone's stands for all of Apple's: iPad and Mac draw with the same kit.
public enum CmsThemePlatform: String, CaseIterable, Sendable {
    case ios, android, web
}

/// What a font's name is on one platform.
public struct CmsFontThere: Hashable, Sendable {
    /// The font, or several, of which the first there is gets drawn.
    public var names: [String]
    /// How large it is drawn against the font it is instead of, so the two take up the same room: 1.05 draws 17 as 17.85.
    public var size: Double?

    /// One no smaller or larger than this is one somebody meant.
    public static let sizes: ClosedRange<Double> = 0.7...1.3

    public init(names: [String] = [], size: Double? = nil) { (self.names, self.size) = (names, size) }
    public init(_ name: String, size: Double? = nil) { self.init(names: [name], size: size) }

    /// A font or a list of them, or `{ family, size }`. Nil for anything else.
    init?(_ json: CmsJSON?) {
        let whole = json?.objectValue
        names = CmsThemeFonts.real(json?.stringValue ?? whole?["family"]?.stringValue)
        size = whole?["size"]?.doubleValue.flatMap { Self.sizes.contains($0) ? $0 : nil }
        if names.isEmpty, size == nil { return nil }
    }

    /// As short as it can be written.
    public var json: CmsJSON {
        guard let size else { return .string(CmsThemeFonts.list(names)) }
        return .object(names.isEmpty ? ["size": .number(size)] : ["family": .string(CmsThemeFonts.list(names)), "size": .number(size)])
    }
}

/// A theme's fonts by name, and what each is on every platform.
public struct CmsThemeFonts: Equatable, Sendable {
    /// A font to try, and how large it is drawn.
    public struct Choice: Equatable, Sendable {
        public let family: String, size: Double
        public init(_ family: String, _ size: Double = 1) { (self.family, self.size) = (family, size) }
    }

    /// One of the theme's fonts, written or not.
    public struct Named: Equatable, Sendable {
        public let name: String
        /// False for one the theme has without having said so: what its lists begin with.
        public let isWritten: Bool
        /// The font it is where the site is designed. Nil for a site that names none, where each device has its own.
        public let usual: String?
        /// The name it follows, where it is another's.
        public let follows: String?
        /// Where it is: `body`, `heading`, or the text styles that are in it.
        public internal(set) var uses: [String]
    }

    /// What is drawn for a name on a platform, as far as can be known without a device to ask.
    public struct Found: Equatable, Sendable {
        /// The platform it is designed on, the same font there, the author's choice, ours, the next in the theme's own list, or nothing.
        public enum By: String, Sendable { case home, same, author, us, list, nobody }
        /// Nil: the device's own font.
        public let family: String?
        public let size: Double
        public let by: By
        /// The usual font is drawn on the devices there that have it, and this on the others.
        public let isForOthers: Bool
    }

    /// What every word is in, and what headings are.
    public static let brand = "brand", heading = "heading"

    /// The platform the theme is designed on, whose fonts are the usual ones.
    public let home: CmsThemePlatform
    /// Every font of the theme's, `brand` first and `heading` after it, with those it has without having named them.
    public let named: [Named]
    /// What each written name comes to, wherever it leads.
    private let read: [String: Font]
    private let body: String?, headings: String?, styles: [String: String]
    /// The site's own files, by font in lower case, then by weight.
    private let files: [String: [String: String]]

    private struct Font: Equatable, Sendable { let usual: [String], on: [CmsThemePlatform: CmsFontThere] }

    /// - Parameter theme: as the site has it.
    public init(theme: CmsJSON?) {
        let theme = theme?.objectValue ?? [:], typography = theme["typography"]?.objectValue ?? [:]
        self.init(designedFor: theme["designedFor"]?.stringValue, fonts: theme["fonts"], fontFiles: theme["fontFiles"],
                  body: typography["fontFamily"]?.stringValue, heading: typography["headingFontFamily"]?.stringValue,
                  styles: (typography["styles"]?.objectValue ?? [:]).compactMapValues { $0.objectValue?["fontFamily"]?.stringValue })
    }

    public init(designedFor: String? = nil, fonts: CmsJSON? = nil, fontFiles: CmsJSON? = nil, body: String? = nil, heading: String? = nil, styles: [String: String] = [:]) {
        home = designedFor.flatMap(CmsThemePlatform.init(rawValue:)) ?? .ios
        let written = fonts?.objectValue ?? [:]
        read = Dictionary(uniqueKeysWithValues: written.keys.compactMap { [home] name in Self.read(name, in: written, home).map { (name, $0) } })
        (self.body, headings, self.styles) = (body, heading, styles)
        files = Dictionary((fontFiles?.objectValue ?? [:]).sorted { $0.key < $1.key }.compactMap { family, all -> (String, [String: String])? in
            let good = (all.objectValue ?? [:]).compactMapValues(\.stringValue).filter { Self.isWeight($0) && $1.hasPrefix("https://") }
            return good.isEmpty ? nil : (Self.key(family), good)
        }, uniquingKeysWith: { first, _ in first })
        named = Self.names(written, read, body: body, heading: heading, styles: styles)
    }

    // MARK: A list of fonts

    private static let generic: Set<String> = ["sans-serif", "serif", "monospace", "system-ui", "-apple-system", "inherit", "cursive", "fantasy"]
    /// Whatever the device has of a kind. Everything after one is never reached.
    public static func isGeneric(_ name: String) -> Bool { generic.contains(name.lowercased()) }

    /// A CSS list of fonts, each by its bare name.
    public static func names(_ stack: String?) -> [String] {
        (stack ?? "").split(separator: ",").compactMap { part in
            var name = part.trimmingCharacters(in: .whitespacesAndNewlines)[...]
            if let first = name.first, first == "'" || first == "\"" { name = name.dropFirst() }
            if let last = name.last, last == "'" || last == "\"" { name = name.dropLast() }
            let bare = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return bare.isEmpty ? nil : bare
        }
    }

    static func real(_ stack: String?) -> [String] { names(stack).filter { !isGeneric($0) } }

    /// Names as CSS writes a list of them. One with a digit by itself in it (Source Sans 3) is no name without quotes.
    public static func list(_ names: [String]) -> String {
        names.map { $0.range(of: #"^-?[A-Za-z][\w-]*( [A-Za-z][\w-]*)*$"#, options: .regularExpression) == nil ? "\"\($0)\"" : $0 }.joined(separator: ", ")
    }

    public static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
    private static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private static func isWeight(_ key: String) -> Bool { key.count == 3 && key.hasSuffix("00") && key.first.map { ("1"..."9").contains($0) } == true }
    /// What stands in for a font of Apple's where a device lacks it.
    public static func standIn(for font: String?) -> Choice? { font.flatMap { CmsFreeFonts.standIns[$0.lowercased()] }.map { Choice($0.family, $0.size) } }
    /// Whatever a device has of a font's own kind.
    private static func kind(of font: String) -> String {
        switch CmsFreeFonts.kind(of: font) ?? standIn(for: font).flatMap({ CmsFreeFonts.kind(of: $0.family) }) {
        case .serif: "serif"
        case .mono: "monospace"
        default: "sans-serif"
        }
    }

    // MARK: The theme's names

    /// A font by its name, wherever that leads. Nil where it leads nowhere, or round in a circle.
    private static func read(_ name: String, in fonts: [String: CmsJSON], _ home: CmsThemePlatform, seen: Set<String> = []) -> Font? {
        guard let value = fonts[name], !seen.contains(name) else { return nil }
        if let text = value.stringValue {
            let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if fonts[link] != nil { return read(link, in: fonts, home, seen: seen.union([name])) }
            let usual = real(text)
            return usual.isEmpty ? nil : Font(usual: usual, on: [:])
        }
        guard let all = value.objectValue else { return nil }
        var on: [CmsThemePlatform: CmsFontThere] = [:]
        for platform in CmsThemePlatform.allCases { on[platform] = CmsFontThere(all[platform.rawValue]) }
        guard let usual = ([home] + CmsThemePlatform.allCases).lazy.compactMap({ on[$0]?.names }).first(where: { !$0.isEmpty }) else { return nil }
        on[home] = nil
        return Font(usual: usual, on: on)
    }

    /// A name for a font nobody named, by where it is.
    private static func name(for use: String, taken: Set<String>) -> String {
        let bare = String(use.reversed().drop(while: \.isNumber).reversed())
        let base = use == "body" ? brand : use == "heading" || ["h1", "h2", "h3", "h4", "h5", "h6"].contains(use) ? heading : bare == "body" ? "text" : bare
        return taken.contains(base) ? (2...).lazy.map { "\(base)\($0)" }.first { !taken.contains($0) }! : base
    }

    private static func order(_ a: Named, _ b: Named) -> Bool {
        func rank(_ name: String) -> Int { name == brand ? 0 : name == heading ? 1 : 2 }
        return rank(a.name) == rank(b.name) ? a.name < b.name : rank(a.name) < rank(b.name)
    }

    private static func names(_ written: [String: CmsJSON], _ read: [String: Font], body: String?, heading: String?, styles: [String: String]) -> [Named] {
        var out = read.map { name, font -> Named in
            let link = written[name]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Named(name: name, isWritten: true, usual: font.usual.first, follows: link.flatMap { written[$0] == nil ? nil : $0 }, uses: [])
        }.sorted(by: order)
        func index(_ name: String?) -> Int? { name.flatMap { name in out.firstIndex { $0.name == name } } }
        func give(_ use: String, _ stack: String?) {
            let usual = real(stack).first
            if let at = index(names(stack).first) ?? usual.flatMap({ usual in out.firstIndex { $0.follows == nil && $0.usual.map { same($0, usual) } == true } }) {
                out[at].uses.append(use)
            } else if usual != nil || use == "body" {
                out.append(Named(name: name(for: use, taken: Set(out.map(\.name))), isWritten: false, usual: usual, follows: nil, uses: [use]))
            }
        }
        if let at = index(brand) { out[at].uses.append("body") } else { give("body", body) }
        if let at = index(self.heading) ?? index(names(heading).first) {
            out[at].uses.append("heading")
        } else if let own = real(heading).first, !same(own, index(brand).flatMap { out[$0].usual } ?? "") {
            give("heading", heading)
        }
        for (style, stack) in styles.sorted(by: { $0.key < $1.key }) where !names(stack).isEmpty { give(style, stack) }
        if index(self.heading) == nil { out.append(Named(name: self.heading, isWritten: false, usual: index(brand).flatMap { out[$0].usual }, follows: brand, uses: ["heading"])) }
        return out.sorted(by: order)
    }

    /// A font of the theme's by its name.
    public func font(_ name: String) -> Named? { named.first { $0.name == name } }

    /// What an author wrote of a name on a platform. Nothing for the one the site is designed on, whose fonts are the usual ones.
    public func written(_ name: String, on platform: CmsThemePlatform) -> CmsFontThere? { read[name]?.on[platform] }

    /// What a name is where the site is designed, with the rest of its list there.
    public func usual(_ name: String) -> [String] {
        guard let font = font(name) else { return [] }
        return whole(font).usual
    }

    /// What a name comes to, or the lists of a theme that names none.
    private func whole(_ font: Named) -> Font {
        if let own = read[font.name] ?? font.follows.flatMap({ read[$0] }) { return own }
        guard let usual = font.usual else { return Font(usual: [], on: [:]) }
        let list = ([body, headings] + styles.sorted { $0.key < $1.key }.map(\.value)).first { stack in Self.real(stack).first.map { Self.same($0, usual) } == true }
        return Font(usual: list.map { Self.real($0) } ?? [usual], on: [:])
    }

    // MARK: What is drawn

    private func choices(_ font: Font, on platform: CmsThemePlatform) -> [Choice] {
        guard let first = font.usual.first else { return [] }
        var out: [Choice] = []
        func add(_ family: String, _ size: Double = 1) { if !out.contains(where: { Self.same($0.family, family) }) { out.append(Choice(family, size)) } }
        let said = font.on[platform], stand = Self.standIn(for: first), list = said.flatMap { $0.names.isEmpty ? nil : $0.names } ?? font.usual
        for family in list {
            // The size is for what is instead of the usual font. That one has it only where it is alone, and so is what was meant.
            add(family, Self.same(family, first) && list.count > 1 ? 1 : said?.size ?? stand.flatMap { Self.same($0.family, family) ? $0.size : nil } ?? 1)
        }
        // The rest is for while those are on their way, and for where none of them comes.
        if said?.names.isEmpty == false { font.usual.forEach { add($0) } }
        for one in [list[0], first] { if let last = Self.standIn(for: one) { add(last.family, last.size) } }
        add(Self.kind(of: list[0]))
        return out
    }

    /// The fonts to try for one of the theme's names on a platform, the first there is being drawn. Nil for a name it hasn't got.
    public func choices(named name: String, on platform: CmsThemePlatform) -> [Choice]? { read[name].map { choices($0, on: platform) } }

    /// The same for a list as a theme or a block writes it. One that begins with a name of the theme's is that font, and the rest of it
    /// is for apps from before fonts had names. Any other is as it is written, with what we would have stand in for its first font
    /// before whatever the device has.
    public func choices(_ stack: String?, on platform: CmsThemePlatform) -> [Choice] {
        let names = Self.names(stack)
        if let named = names.first.flatMap({ choices(named: $0, on: platform) }) { return named }
        var out: [Choice] = []
        for name in names where !out.contains(where: { Self.same($0.family, name) }) { out.append(Choice(name)) }
        if let last = Self.standIn(for: names.first), !out.contains(where: { Self.same($0.family, last.family) }) {
            out.insert(last, at: out.firstIndex { Self.isGeneric($0.family) } ?? out.endIndex)
        }
        return out
    }

    /// What every word is in on a platform. Empty for a site that names no font, where each device has its own.
    public func bodyChoices(on platform: CmsThemePlatform) -> [Choice] { choices(named: Self.brand, on: platform) ?? choices(body, on: platform) }
    /// What headings are in, where that is said. Empty where they are in what every word is.
    public func headingChoices(on platform: CmsThemePlatform) -> [Choice] { choices(named: Self.heading, on: platform) ?? choices(headings, on: platform) }

    public func found(_ name: String, on platform: CmsThemePlatform) -> Found {
        guard let known = font(name), let usual = known.usual else { return Found(family: nil, size: 1, by: platform == home ? .home : .same, isForOthers: false) }
        if platform == home { return Found(family: usual, size: 1, by: .home, isForOthers: false) }
        let font = whole(known), tried = choices(font, on: platform).filter { !Self.isGeneric($0.family) }
        // Some computers have the usual font, and nobody else can be given it.
        let isForOthers = platform == .web && tried.first.map { Self.same($0.family, usual) } == true && !canHave(usual, on: platform)
        guard let found = tried.first(where: { canHave($0.family, on: platform) }) else { return Found(family: nil, size: 1, by: .nobody, isForOthers: isForOthers) }
        let by: Found.By = font.on[platform] != nil ? .author : Self.same(found.family, usual) ? .same : Self.standIn(for: usual).map { Self.same($0.family, found.family) } == true ? .us : .list
        return Found(family: found.family, size: found.size, by: by, isForOthers: isForOthers)
    }

    // MARK: Apps from before fonts had names

    /// The two lists those read, as the names have them where the site is designed: what each should be, or nil for none. The lists
    /// themselves where they are in step, or nothing is named.
    public var plainLists: (body: String?, heading: String?) {
        func list(_ name: String, _ now: String?) -> String? {
            guard let font = read[name] else { return now }
            if Self.real(now).first.map({ Self.same($0, font.usual[0]) }) == true { return now }
            return Self.list(choices(Font(usual: font.usual, on: [:]), on: home).map(\.family))
        }
        // Headings that follow the rest have no list of their own.
        let follows = read[Self.heading] != nil && read[Self.brand] != nil && font(Self.heading)?.follows == Self.brand
        return (list(Self.brand, body), follows ? nil : list(Self.heading, headings))
    }

    // MARK: Having them

    /// Where a font's files are, by weight: the site's own, else a free one's. Nil for one only a device can have.
    public func files(of family: String) -> [String: String]? { files[Self.key(family)] ?? CmsFreeFonts.files(of: family) }

    /// The files are the site's own. Two sites may have a font each by one name.
    public func hasOwnFiles(of family: String) -> Bool { files[Self.key(family)] != nil }

    /// Fonts that come with a platform. For the web, those nearly every computer has.
    private static let comesWith: [CmsThemePlatform: Set<String>] = [
        // A Mac has Times and Monaco too, and no iPhone has.
        .ios: Set(CmsFreeFonts.standIns.keys).subtracting(["times", "monaco"]).union(["optima", "didot", "trebuchet ms", "american typewriter", "hoefler text", "charter", "rockwell"]),
        .android: ["roboto", "noto serif", "droid sans mono", "cutive mono", "coming soon", "dancing script"],
        .web: ["arial", "verdana", "georgia", "times new roman", "courier new", "trebuchet ms", "helvetica", "times", "courier"],
    ]
    public static func comes(_ family: String, with platform: CmsThemePlatform) -> Bool { comesWith[platform]?.contains(key(family)) == true }

    /// Whether a font can be drawn on a platform: it comes with it, is free, or the site has its files. Or the author says so, by
    /// giving a name its usual font again there: an Android app can have Avenir Next in it, which nothing here could know.
    public func canHave(_ family: String, on platform: CmsThemePlatform) -> Bool {
        Self.comes(family, with: platform) || files(of: family) != nil
            || (platform == .android && read.values.contains { Self.same($0.usual[0], family) && $0.on[.android]?.names.contains { Self.same($0, family) } == true })
    }
}
