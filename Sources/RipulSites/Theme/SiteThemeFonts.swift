import Foundation
import RipulCmsCore

/// The fonts of a site's theme as its editor shows them: by name, with what each is on every device, and why.
///
/// Peter, 30 December 2026: "we nominate one platform as canonical then allow an author to explicitly map how one font maps
/// between platforms", on the name the rest of the theme points at, as a colour's has light and dark. What nobody chose is said to
/// be chosen for them, so a site with nothing written is seen to be whole.
struct SiteThemeFonts: Equatable, Sendable {
    typealias Font = CmsThemeFonts.Named
    typealias Found = CmsThemeFonts.Found

    let read: CmsThemeFonts

    init(theme: CmsJSON?) { read = CmsThemeFonts(theme: theme) }

    /// `brand` first and `heading` after it.
    var all: [Font] { read.named }
    func font(_ name: String) -> Font? { read.font(name) }
    /// The font a name is where the site is designed.
    func usual(_ name: String) -> String? { font(name)?.usual }

    /// The platforms an author said something of a name for.
    func exceptions(_ name: String) -> [CmsThemePlatform] { CmsThemePlatform.allCases.filter { read.written(name, on: $0) != nil } }

    /// Some computers have a name's usual font, and nobody else can be given it.
    func isOnSome(_ name: String, on platform: CmsThemePlatform) -> Bool { platform == .web && usual(name).map { !read.canHave($0, on: .web) } == true }

    // MARK: - In words

    /// "Brand font", "Heading font", "Figures font".
    static func title(_ name: String) -> String {
        let words = SiteThemeWords.title(name)
        return words.lowercased().hasSuffix("font") ? words : words + " font"
    }

    static func title(_ platform: CmsThemePlatform) -> String {
        switch platform {
        case .ios: "iPhone"
        case .android: "Android"
        case .web: "Web"
        }
    }

    /// Where it says "on the web", and "on Android".
    static func inside(_ platform: CmsThemePlatform) -> String { platform == .web ? "the web" : title(platform) }

    static func symbol(_ platform: CmsThemePlatform) -> (sf: String, material: String) {
        switch platform {
        case .ios: ("iphone", "phone_iphone")
        case .android: ("candybarphone", "phone_android")
        case .web: ("globe", "language")
        }
    }

    static func size(_ size: Double) -> String { "\(Int((size * 100).rounded()))%" }

    /// The font as a device has it: its own, where the site names none or nothing stands in.
    static func family(_ found: Found, on platform: CmsThemePlatform) -> String {
        if let family = found.family { return family }
        switch platform {
        case .ios: return "San Francisco"
        case .android: return "Roboto"
        case .web: return "The browser’s own"
        }
    }

    /// Why it is that one, and for whom.
    ///
    /// - Parameter madeFor: the font an author's choice was made beside, where the name is another by now. It is worth another look
    /// (Peter was told, 30 December 2026: "If you change the main font, Android keeps its old one. The editor should point that out as
    /// you do it").
    func why(_ name: String, on platform: CmsThemePlatform, madeFor was: String? = nil) -> String {
        guard let usual = usual(name) else { return "The site names no font" }
        let found = read.found(name, on: platform), size = found.size == 1 ? "" : ", at \(Self.size(found.size))"
        let others = found.isForOthers ? ", where a device has no \(usual)" : ""
        switch found.by {
        case .home: return "The site is designed on it"
        case .same: return "The same"
        case .us: return "Chosen for you" + others + size
        case .list: return "Next in the site’s own list" + others
        case .nobody: return "Nothing stands in for \(usual)"
        case .author:
            if platform == .android, found.family.map({ CmsThemeFonts.same($0, usual) }) == true, !CmsThemeFonts.comes(usual, with: platform), read.files(of: usual) == nil { return "Built into the app" }
            if let was { return "Your choice for \(was). Does it go with \(usual)?" }
            return "Your choice" + (others.isEmpty && isOnSome(name, on: platform) ? ", for everybody" : others) + size
        }
    }

    /// The font an author's choice for a platform was made beside in an earlier theme, where that choice stands and the name is another.
    func madeFor(_ name: String, on platform: CmsThemePlatform, before: SiteThemeFonts?) -> String? {
        guard let before, let was = before.usual(name), let usual = usual(name), !CmsThemeFonts.same(was, usual),
              let said = read.written(name, on: platform), said == before.read.written(name, on: platform) else { return nil }
        return was
    }

    private static func place(_ use: String) -> String {
        switch use {
        case "body": "Words"
        case "heading": "Headings"
        case "subtitle1", "subtitle2": "Subtitles"
        case "body1": "Paragraphs"
        case "body2": "Small paragraphs"
        case "caption": "Captions"
        case "overline": "Overlines"
        case "button": "Buttons"
        default: use.count == 2 && use.hasPrefix("h") ? "Heading \(use.dropFirst())" : SiteThemeWords.title(use)
        }
    }

    /// What is in it: "Every word on the site", "Headings", "Heading 1, Captions and 2 more".
    func uses(_ font: Font) -> String {
        if font.name == CmsThemeFonts.brand {
            let apart = all.filter { $0.name != font.name && $0.follows != font.name && !$0.uses.isEmpty }
            return apart.isEmpty ? "Every word on the site" : "Every word, but where another font is named"
        }
        let places = font.uses.map(Self.place).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if font.name == CmsThemeFonts.heading, places == ["Headings"] { return "Page titles and headings" }
        if places.isEmpty { return "Nothing is in it yet" }
        return places.count > 3 ? "\(places.prefix(2).joined(separator: ", ")) and \(places.count - 2) more" : places.formatted(.list(type: .and))
    }

    // MARK: - To choose from

    struct Choice: Identifiable, Equatable, Sendable {
        /// A font, or another of the theme's names.
        let id: String
        let title: String
        var note = ""
        var isChosen = false
        /// It is one of the theme's names: what is chosen is to be whatever that is.
        var isName = false
    }
    struct Shelf: Identifiable, Equatable, Sendable {
        let title: String
        let choices: [Choice]
        var id: String { title }
    }

    /// Those an iPhone comes with that something stands in for wherever they are missing.
    static let apples = ["Avenir Next", "Avenir", "Helvetica Neue", "Arial", "Futura", "Gill Sans", "Verdana", "Georgia", "Times New Roman", "Baskerville", "Palatino", "Courier New", "Menlo"]
    private static let everywhere = ["Arial", "Verdana", "Georgia", "Times New Roman", "Trebuchet MS", "Courier New"]

    /// Only fonts that will be there: those that come with the platform, free ones, and the site's own files.
    func shelves(for name: String, on platform: CmsThemePlatform, own: [String], finding words: String = "") -> [Shelf] {
        let isHome = platform == read.home, font = font(name), usual = font?.usual, now = font?.follows == nil || !isHome ? read.found(name, on: platform).family : nil
        func choice(_ family: String, _ note: String = "") -> Choice { Choice(id: family, title: family, note: note, isChosen: now.map { CmsThemeFonts.same($0, family) } == true) }
        var out: [Shelf] = []
        if isHome, name != CmsThemeFonts.brand {
            let brand = all.first { $0.name == CmsThemeFonts.brand }
            out.append(Shelf(title: "From the theme", choices: [Choice(id: CmsThemeFonts.brand, title: Self.title(CmsThemeFonts.brand), note: brand?.usual.map { "\($0), and whatever it becomes" } ?? "", isChosen: font?.follows == CmsThemeFonts.brand, isName: true)]))
        }
        if !isHome, let usual, let ours = CmsThemeFonts.standIn(for: usual), !read.canHave(usual, on: platform) || read.written(name, on: platform) != nil { out.append(Shelf(title: "Closest to \(usual)", choices: [choice(ours.family, "Chosen for you")])) }
        if !own.isEmpty { out.append(Shelf(title: "The site’s own files", choices: own.sorted().map { choice($0) })) }
        if platform == .android, !isHome, let usual, !CmsThemeFonts.comes(usual, with: .android), read.files(of: usual) == nil { out.append(Shelf(title: "Built into the app", choices: [choice(usual, "Only if your Android app has it")])) }
        switch platform {
        case .ios: out.append(Shelf(title: "On every iPhone", choices: Self.apples.map { choice($0) }))
        case .android: out.append(Shelf(title: "On every Android phone", choices: [choice("Roboto")]))
        case .web: out.append(Shelf(title: "On nearly every computer", choices: Self.everywhere.map { choice($0) }))
        }
        let had = Set(out.flatMap(\.choices).map { $0.id.lowercased() })
        for (kind, title) in [(CmsFreeFonts.Kind.sans, "Free, plain"), (.serif, "Free, with serifs"), (.mono, "Free, for code")] {
            out.append(Shelf(title: title, choices: CmsFreeFonts.names.filter { CmsFreeFonts.kind(of: $0) == kind && !had.contains($0.lowercased()) }.map { choice($0) }))
        }
        let asked = words.lowercased().split(separator: " ")
        return out.map { shelf in Shelf(title: shelf.title, choices: shelf.choices.filter { one in asked.allSatisfy { one.title.lowercased().contains($0) } }) }.filter { !$0.choices.isEmpty }
    }
}

// MARK: - Changing them

extension SiteDocument {
    var themeFonts: SiteThemeFonts { SiteThemeFonts(theme: themeJSON) }
    /// The fonts the site has files of its own for.
    var ownFonts: [String] { (self[["theme", "fontFiles"]]?.objectValue ?? [:]).keys.sorted() }

    private static let type: [SiteKey] = ["theme", "typography"]
    private static func path(_ name: String) -> [SiteKey] { ["theme", "fonts", .key(name)] }

    /// Give one of the theme's fonts another font where the site is designed. What was said of it for a platform stays as it is.
    @discardableResult
    mutating func useFont(_ font: String, for name: String) -> Bool {
        let before = CmsThemeFonts(theme: themeJSON)
        guard !font.isEmpty, before.font(name)?.follows != nil || before.usual(name).first.map({ CmsThemeFonts.same($0, font) }) != true else { return false }
        write(name, usual: font, on: before.font(name)?.follows == nil ? before : CmsThemeFonts())
        return true
    }

    /// Say what one of the theme's fonts is on a platform, in as few words as it can be said: none at all where it is what we would
    /// choose for it.
    @discardableResult
    mutating func say(_ there: CmsFontThere?, of name: String, on platform: CmsThemePlatform) -> Bool {
        let fonts = CmsThemeFonts(theme: themeJSON)
        guard platform != fonts.home, let font = fonts.font(name), font.follows == nil, let usual = font.usual else { return false }
        let short = there.flatMap { Self.short($0, instead: usual, on: platform, fonts) }
        guard short != fonts.written(name, on: platform) else { return false }
        write(name, usual: nil, on: fonts, saying: [platform: short])
        return true
    }

    /// What we would choose needs no saying, nor does a size that is the usual one.
    private static func short(_ there: CmsFontThere, instead usual: String, on platform: CmsThemePlatform, _ fonts: CmsThemeFonts) -> CmsFontThere? {
        let ours = CmsThemeFonts.standIn(for: usual), last = there.names.last ?? usual, isUsual = CmsThemeFonts.same(last, usual), isOurs = ours.map { CmsThemeFonts.same($0.family, last) } == true
        let size = there.size.flatMap { size in abs(size - (isOurs ? ours?.size ?? 1 : 1)) < 0.004 ? nil : size }
        if size == nil {
            // The very font, where it can be had without an author's word for it.
            if isUsual, platform != .android || CmsThemeFonts.comes(usual, with: platform) || fonts.files(of: usual) != nil { return nil }
            // Ours: on the web, for those whose device lacks the usual one.
            if isOurs, !CmsThemeFonts.comes(usual, with: platform), fonts.files(of: usual) == nil, platform != .web || there.names.count > 1 { return nil }
        }
        return CmsFontThere(names: there.names, size: size)
    }

    /// Have one of the theme's fonts be whatever another is.
    @discardableResult
    mutating func followFont(_ name: String, _ other: String) -> Bool {
        let fonts = CmsThemeFonts(theme: themeJSON)
        guard name != other, fonts.font(other) != nil, fonts.font(name)?.follows != other else { return false }
        // Headings do by themselves.
        let isUsual = name == CmsThemeFonts.heading && other == CmsThemeFonts.brand
        link(fonts.font(name)?.uses ?? [], to: name)
        set(Self.path(name), to: isUsual ? nil : .string(other))
        if !isUsual, fonts.font(other)?.isWritten == false { write(other, usual: nil, on: fonts, keeps: true) }
        if name == CmsThemeFonts.heading { set(Self.type + ["headingFontFamily"], to: nil) }
        tidy()
        return true
    }

    @discardableResult
    mutating func design(on platform: CmsThemePlatform) -> Bool {
        let fonts = CmsThemeFonts(theme: themeJSON)
        guard fonts.home != platform else { return false }
        // A name keeps the font it has where it was designed, which is only one of its platforms now.
        for font in fonts.named where font.follows == nil && font.usual != nil && !CmsThemePlatform.allCases.allSatisfy({ fonts.written(font.name, on: $0) == nil }) {
            var all = self[Self.path(font.name)]?.objectValue ?? [:]
            if all[platform.rawValue] == nil { all[platform.rawValue] = .string(CmsThemeFonts.list(fonts.usual(font.name))) }
            set(Self.path(font.name), to: .object(all))
        }
        set(["theme", "designedFor"], to: platform == .ios ? nil : .string(platform.rawValue))
        keepLists()
        return true
    }

    /// Write a name with what it is where the site is designed, what is said of it already, and what is to be.
    private mutating func write(_ name: String, usual: String?, on fonts: CmsThemeFonts, saying: [CmsThemePlatform: CmsFontThere?] = [:], keeps: Bool = false) {
        let home = CmsThemeFonts(theme: themeJSON).home, path = Self.path(name), had = self[path], uses = CmsThemeFonts(theme: themeJSON).font(name)?.uses ?? []
        // The rest of its list is for a device that lacks the first, and none does that the first comes with or can be fetched for.
        let list = usual.map { [$0] } ?? fonts.usual(name), first = list.first ?? ""
        let whole = usual != nil || CmsThemeFonts.comes(first, with: home) || fonts.files(of: first) != nil ? [first] : list
        var all: [String: CmsJSON] = [home.rawValue: .string(CmsThemeFonts.list(whole))]
        for platform in CmsThemePlatform.allCases where platform != home {
            let said = saying[platform] ?? fonts.written(name, on: platform)
            all[platform.rawValue] = said?.json
        }
        all["about"] = had?.objectValue?["about"]
        link(uses, to: name)
        set(path, to: all.count == 1 ? all[home.rawValue] : .object(all))
        keepLists()
        // The site's own says no more than its list does, and needn't be written. One that was written as plainly stays.
        if all.count == 1, had?.stringValue == nil, !keeps, name == CmsThemeFonts.brand, !isAskedFor(name) { set(path, to: nil) }
        tidy()
    }

    /// Text styles that have a font by listing it have it by its name.
    private mutating func link(_ uses: [String], to name: String) {
        for use in uses where use != "body" && use != "heading" {
            let path = Self.type + ["styles", .key(use), "fontFamily"], now = self[path]?.stringValue ?? ""
            if CmsThemeFonts.names(now).first != name { set(path, to: .string("\(name), \(now)")) }
        }
    }

    /// A text style, a colour or another font of the theme's names it.
    private func isAskedFor(_ name: String) -> Bool {
        let styles = self[Self.type + ["styles"]]?.objectValue ?? [:], theme = themeJSON?.objectValue ?? [:]
        return styles.values.contains { CmsThemeFonts.names($0.objectValue?["fontFamily"]?.stringValue).first == name }
            || (theme["fonts"]?.objectValue ?? [:]).contains { $0 != name && $1.stringValue == name }
            || ["semantic", "components"].contains { theme[$0]?.objectValue?.values.contains { $0.objectValue?["font"]?.stringValue == name } == true }
    }

    /// The lists that apps from before fonts had names read, as the names have them.
    private mutating func keepLists() {
        let fonts = CmsThemeFonts(theme: themeJSON), plain = fonts.plainLists
        for (key, list) in [("fontFamily", plain.body), ("headingFontFamily", plain.heading)] as [(SiteKey, String?)] where self[Self.type + [key]]?.stringValue != list {
            set(Self.type + [key], to: list.map(CmsJSON.string))
        }
        // And in a text style, after the name.
        for style in (self[Self.type + ["styles"]]?.objectValue ?? [:]).keys {
            let path = Self.type + ["styles", .key(style), "fontFamily"], names = CmsThemeFonts.names(self[path]?.stringValue)
            guard let name = names.first, fonts.choices(named: name, on: fonts.home) != nil, let usual = fonts.usual(name).first, names.dropFirst().first.map({ CmsThemeFonts.same($0, usual) }) != true else { continue }
            set(path, to: .string(CmsThemeFonts.list([name] + (fonts.choices(named: name, on: fonts.home) ?? []).map(\.family))))
        }
    }

    /// Nothing is left where there is nothing to say.
    private mutating func tidy() {
        for path: [SiteKey] in [["theme", "fonts"], ["theme", "typography"]] where self[path]?.objectValue?.isEmpty == true { set(path, to: nil) }
    }
}
