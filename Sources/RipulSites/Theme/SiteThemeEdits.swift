import Foundation
import RipulCmsCore
import RipulCmsUI

/// The theme editor's changes to a site. Each says what it does, not what the theme becomes, so it can
/// be made again on a newer copy of the draft (`SiteEditor.change`). Each returns whether it did anything.
public extension SiteDocument {
    var themeJSON: CmsJSON? { json["theme"] }

    /// Give a named colour another value: everything that follows it changes.
    @discardableResult
    mutating func recolour(_ name: String, to css: String) -> Bool {
        guard let colour = CmsRGBA(css: css), let old = self[["theme", "primitives", .key(name)]]?.stringValue,
              SiteThemeMap.written(old) != colour.css else { return false }
        set(["theme", "primitives", .key(name)], to: .string(colour.css))
        return true
    }

    /// Give several items one colour. A colour nobody named is changed this way: it is its followers' own.
    @discardableResult
    mutating func paint(_ items: [String], _ css: String, dark: Bool = false) -> Bool {
        guard let colour = CmsRGBA(css: css)?.css else { return false }
        return items.reduce(false) { relink($1, to: colour, dark: dark) || $0 }
    }

    /// Leave one of the 13, or a part, to the CMS, which draws it as it does for a site that never chose.
    @discardableResult
    mutating func leaveToCMS(_ item: String) -> Bool {
        guard let found = [false, true].lazy.compactMap({ [themeJSON] in SiteThemeMap(theme: themeJSON, dark: $0).item(item) }).first(where: \.isSet) else { return false }
        switch found.kind {
        case .everySite: for list in ["palette", "darkPalette"] { set(["theme", .key(list), .key(found.key)], to: nil) }
        // Its colour: how large and heavy its words are is another thing.
        case .part: set(["theme", "components", .key(found.key)], to: found.lettering?.said(by: nil))
        case .own, .fade: return false
        }
        return true
    }

    /// Point one item at another colour or meaning. What follows the item changes with it.
    @discardableResult
    mutating func relink(_ item: String, to link: String, dark: Bool = false) -> Bool {
        let map = SiteThemeMap(theme: themeJSON, dark: dark)
        guard let found = map.item(item), found.link != link || !found.isSet, link != item, !map.path(from: link).contains(item) else { return false }
        switch found.kind {
        case .everySite:
            set(["theme", dark ? "darkPalette" : "palette", .key(found.key)], to: .string(link))
        case .own, .part:
            let path: [SiteKey] = ["theme", found.kind == .own ? "semantic" : "components", .key(found.key)]
            // `{ light, dark, about }` keeps the rest of what it says.
            if let whole = self[path], whole.objectValue != nil || dark {
                if whole.objectValue == nil { set(path, to: .object(["light": whole])) }
                set(path + [dark ? "dark" : "light"], to: .string(link))
            } else {
                set(path, to: .string(link))
            }
        case .fade:
            guard let index = Int(found.key) else { return false }
            let stops: SiteKey = dark && self[["theme", "gradient", "darkStops"]] != nil ? "darkStops" : "stops"
            set(["theme", "gradient", stops, .index(index)], to: .string(link))
        }
        return true
    }

    /// Say how words in one of the site's names, or in one of the CMS's parts, are lettered. What is nil it has from the name it
    /// follows, so everything that follows it changes, and it changes with what it follows.
    @discardableResult
    mutating func letter(_ item: String, _ lettering: CmsLettering) -> Bool {
        guard let found = SiteThemeMap(theme: themeJSON).item(item), found.kind == .own || found.kind == .part, found.lettering ?? CmsLettering() != lettering else { return false }
        let path: [SiteKey] = ["theme", found.kind == .own ? "semantic" : "components", .key(found.key)]
        // A part the site has given no colour keeps the usual one.
        set(path, to: lettering.said(by: self[path]))
        return true
    }

    /// Take the colours of this theme, and leave words as large and as heavy as they are: going back to a colour, or giving it to
    /// more than it was given to, says nothing of that.
    mutating func recolour(from theme: CmsJSON?) {
        let now = SiteThemeMap(theme: themeJSON), next = SiteThemeMap(theme: theme)
        set(["theme"], to: theme)
        for item in now.allItems { if let other = next.item(item.id), other.lettering != item.lettering { letter(item.id, item.lettering ?? CmsLettering()) } }
    }

    /// Make one item an exact colour, and keep the theme's names tidy while doing it:
    ///
    /// 1. a colour the theme has a name for is linked to by that name;
    /// 2. a colour nothing else follows is changed itself;
    /// 3. otherwise the theme gets a new named colour, `lilacDeep`, and only this item links to it.
    ///
    /// A site that has named no colours keeps writing them where it did.
    @discardableResult
    mutating func give(_ item: String, colour css: String, called word: String = "New", dark: Bool = false) -> Bool {
        guard let colour = CmsRGBA(css: css)?.css else { return false }
        let map = SiteThemeMap(theme: themeJSON, dark: dark)
        guard let found = map.item(item) else { return false }
        let now = map.colour(of: item)
        if map.css(of: item) == colour { return false }
        let named = map.colours.filter { $0.name != nil }
        guard !named.isEmpty else { return relink(item, to: colour, dark: dark) }
        if let same = named.first(where: { $0.css == colour })?.name { return relink(item, to: same, dark: dark) }
        if let name = now?.name, found.isSet, found.link == name, now?.everything.count == 1, !dark { return recolour(name, to: colour) }
        let name = Self.newName(like: now?.name ?? found.key, word, taken: Set(named.compactMap(\.name) + map.allItems.map(\.id)))
        set(["theme", "primitives", .key(name)], to: .string(colour))
        return relink(item, to: name, dark: dark)
    }

    /// Give an item a colour of its own by this name, made if the theme has none: every step of a slider.
    @discardableResult
    mutating func giveOwn(_ item: String, _ name: String, _ css: String, dark: Bool = false) -> Bool {
        guard let colour = CmsRGBA(css: css)?.css, SiteThemeMap(theme: themeJSON, dark: dark).item(item) != nil else { return false }
        let path: [SiteKey] = ["theme", "primitives", .key(name)], isNew = self[path]?.stringValue != colour
        if isNew { set(path, to: .string(colour)) }
        return relink(item, to: name, dark: dark) || isNew
    }

    /// Take away the colours a draft made and no longer uses. `kept` are the live theme's own, used or not.
    mutating func removeStrays(keeping kept: Set<String>) {
        for name in (themeJSON?.objectValue?["primitives"]?.objectValue ?? [:]).keys where !kept.contains(name) { removeUnusedColour(name) }
    }

    /// `lilacDeep`, then `lilacDeep2`: letters and digits, a small letter first, at most 40 (the web's `TOKEN_NAME`).
    internal static func newName(like base: String, _ word: String, taken: Set<String>) -> String {
        // `form.save` gives `formSave`.
        let plain = base.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.enumerated()
            .map { $0 == 0 ? String($1) : $1.prefix(1).uppercased() + $1.dropFirst() }.joined()
        let stem = String(plain.drop(while: \.isNumber).reversed().drop(while: \.isNumber).reversed().prefix(30))
        let name = (stem.isEmpty ? "colour" : stem.prefix(1).lowercased() + stem.dropFirst()) + word
        let reserved = taken.union(CmsPaletteRole.allCases.map(\.rawValue))
        guard reserved.contains(name) else { return name }
        return (2...).lazy.map { "\(name)\($0)" }.first { !reserved.contains($0) }!
    }

    /// Whether a colour can be called this: letters and digits, a small letter first, and nothing else's name.
    func canName(_ name: String) -> Bool {
        let map = SiteThemeMap(theme: themeJSON)
        return name.first.map { $0.isASCII && $0.isLowercase } == true && name.count <= 40 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            && map.colour(name) == nil && map.item(name) == nil
    }

    /// What a new name for words is kept as: "Settings subtitle" is `settingsSubtitle`. Nil where nothing can be made of it.
    static func ownName(from typed: String) -> String? {
        let words = typed.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en")).lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let name = String(words.enumerated().map { $0 == 0 ? String($1) : $1.prefix(1).uppercased() + $1.dropFirst() }.joined().prefix(40))
        // Some words mean something else after `color.`.
        guard name.first?.isLetter == true, case .theme(name, nil) = SiteColourLink("color.\(name)") else { return nil }
        return name
    }

    /// Add a name of the site's own that follows another: in its colour, and as large and heavy, until it is given its own.
    @discardableResult
    mutating func addOwn(_ name: String, following item: String) -> Bool {
        guard canName(name), SiteThemeMap(theme: themeJSON).item(item) != nil else { return false }
        set(["theme", "semantic", .key(name)], to: .string(item))
        return true
    }

    /// Have what goes by a name that is gone go by the one it followed, so nothing is left with a name that is nobody's.
    mutating func replaceOwn(_ name: String, with item: String) {
        guard SiteThemeMap(theme: themeJSON).item(name) == nil, SiteThemeMap(theme: themeJSON).item(item).map({ $0.kind == .own || $0.kind == .everySite }) == true else { return }
        let old = "color.\(name)", new = item == "text" ? "color.text.primary" : item == "mutedText" ? "color.text.secondary" : "color.\(item)"
        func replaced(_ json: CmsJSON) -> CmsJSON {
            switch json {
            case .string(let text): return text == old ? .string(new) : text == old + ".soft" || text == old + ".contrast" ? .string(new + text.dropFirst(old.count)) : json
            case .object(let o): return .object(o.mapValues(replaced))
            case .array(let list): return .array(list.map(replaced))
            default: return json
            }
        }
        for (key, value) in json where key != "theme" {
            let made = replaced(value)
            if made != value { set([.key(key)], to: made) }
        }
    }

    /// Give a colour nobody named a name, and link what has it to the name.
    @discardableResult
    mutating func nameColour(_ css: String, _ name: String) -> Bool {
        guard canName(name), let colour = CmsRGBA(css: css)?.css else { return false }
        let has = [false, true].map { SiteThemeMap(theme: themeJSON, dark: $0).colour(colour)?.followers.map(\.item.id) ?? [] }
        guard has.contains(where: { !$0.isEmpty }) else { return false }
        set(["theme", "primitives", .key(name)], to: .string(colour))
        for item in has[0] { relink(item, to: name) }
        // What has the colour in the dark alone; the rest follow their light link.
        for item in SiteThemeMap(theme: themeJSON, dark: true).colour(colour)?.followers.map(\.item.id) ?? [] { relink(item, to: name, dark: true) }
        return true
    }

    /// Rename a colour, and every link to it. False when the name is taken or can't be one.
    @discardableResult
    mutating func renameColour(_ name: String, to new: String) -> Bool {
        guard canName(new), let value = self[["theme", "primitives", .key(name)]], var theme = themeJSON?.objectValue else { return false }
        var primitives = theme["primitives"]?.objectValue ?? [:]
        primitives[name] = nil
        primitives[new] = value
        theme["primitives"] = .object(primitives)
        // A meaning may share a colour's name, but a link always means the colour (the web's rule).
        func renamed(_ json: CmsJSON) -> CmsJSON {
            switch json {
            case .string(let link): return link == name || link == "color.\(name)" ? .string(new) : json
            case .object(let o): return .object(Dictionary(uniqueKeysWithValues: o.map { ($0, $0 == "about" ? $1 : renamed($1)) }))
            case .array(let list): return .array(list.map(renamed))
            default: return json
            }
        }
        for key in ["palette", "darkPalette", "semantic", "components", "gradient"] { theme[key] = theme[key].map(renamed) }
        set(["theme"], to: .object(theme))
        return true
    }

    /// Take away a colour nothing follows, in light or dark.
    @discardableResult
    mutating func removeUnusedColour(_ name: String) -> Bool {
        guard [false, true].allSatisfy({ SiteThemeMap(theme: themeJSON, dark: $0).colour(name)?.followers.isEmpty == true }) else { return false }
        set(["theme", "primitives", .key(name)], to: nil)
        return true
    }
}
