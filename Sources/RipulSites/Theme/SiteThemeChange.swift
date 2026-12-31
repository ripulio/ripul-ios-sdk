import Foundation
import RipulCmsCore

/// One difference between a draft's theme and the one it was made from, for a person to look at before it is published.
public struct SiteThemeChange: Identifiable, Equatable, Sendable {
    public enum What: Equatable, Sendable {
        /// A named colour has another value.
        case colour(name: String, from: String, to: String)
        /// An item uses another colour.
        case link(item: SiteThemeMap.Item, from: String, to: String)
        /// Words in an item have another size or weight.
        case lettering(item: SiteThemeMap.Item, from: String, to: String)
        /// A colour (`item` nil) or an item the live theme doesn't have, or has and the draft doesn't.
        case added(String, item: SiteThemeMap.Item?), removed(String, item: SiteThemeMap.Item?)
        /// One of the theme's fonts, by its name, is another font where the site is designed, or a new name, or gone.
        case font(String, said: String)
        /// It is something else on one platform than it was there.
        case fontOn(String, CmsThemePlatform, said: String)
        /// The platform the site is designed on is another.
        case designed(from: CmsThemePlatform, to: CmsThemePlatform)
        /// Anything else in the theme: its type, corners, styles.
        case other(key: String)
    }
    /// The modes it is seen in. A thing with a link of its own for the dark can change in one alone.
    public enum Mode: Sendable { case both, light, dark }

    public let what: What
    /// Everything it changes, by id.
    public let changes: [String]
    public private(set) var mode = Mode.both

    public var id: String {
        switch what {
        case .colour(let name, _, _): return "colour." + name
        case .link(let item, _, _): return "link." + item.id + (mode == .both ? "" : mode == .dark ? ".dark" : ".light")
        case .lettering(let item, _, _): return "lettering." + item.id
        case .added(let name, let item): return "added." + (item?.id ?? "colour." + name)
        case .removed(let name, let item): return "removed." + (item?.id ?? "colour." + name)
        case .font(let name, _): return "font." + name
        case .fontOn(let name, let platform, _): return "font.\(name)@\(platform.rawValue)"
        case .designed: return "designed"
        case .other(let key): return "other." + key
        }
    }

    /// Whose version of the theme it is seen in.
    var platform: CmsThemePlatform? { if case .fontOn(_, let platform, _) = what { return platform }; return nil }
    /// It is in all of a page's words, and not in one place of it.
    var isOfFonts: Bool { switch what { case .font, .fontOn: true; default: false } }

    /// `lilac goes from #A17AB1 to #7A5489`, `Scheduled uses teal instead of lilac`.
    public var sentence: String {
        switch what {
        case .colour(let name, let from, let to): return "\(name) goes from \(from) to \(to)"
        case .link(let item, let from, let to): return (mode == .both ? "" : mode == .dark ? "In the dark, " : "In the light, ") + "\(item.title) uses \(to) instead of \(from)"
        case .lettering(let item, let from, let to): return "\(item.title) is \(to) instead of \(from)"
        case .added(let name, let item): return "\(item?.title ?? name) is new"
        case .removed(let name, let item): return "\(item?.title ?? name) is gone"
        case .font(_, let said), .fontOn(_, _, let said): return said
        case .designed(let from, let to): return "The site is designed on \(SiteThemeFonts.inside(to)) instead of \(SiteThemeFonts.inside(from))"
        case .other(let key): return "The theme's \(SiteThemeWords.title(key).lowercased()) changed"
        }
    }

    /// The sentence, as a line of its own.
    public var line: String { sentence.prefix(1).uppercased() + sentence.dropFirst() }

    /// The parts of a theme this names colour by colour. A new colour nothing but a changed item uses is said with the item.
    private static let tiers: Set<String> = ["primitives", "palette", "darkPalette", "semantic", "components", "gradient"]

    /// What a draft changes, colours first, in the light and in the dark. The same in both is said once.
    public static func between(_ live: CmsJSON?, _ draft: CmsJSON?) -> [SiteThemeChange] {
        let light = between(live, draft, dark: false), dark = between(live, draft, dark: true)
        func only(_ change: SiteThemeChange, in mode: Mode, not others: [SiteThemeChange]) -> SiteThemeChange? {
            guard case .link = change.what else { return mode == .light || !others.contains { $0.id == change.id } ? change : nil }
            guard !others.contains(where: { $0.what == change.what }) else { return mode == .light ? change : nil }
            var change = change
            change.mode = mode
            return change
        }
        return light.compactMap { only($0, in: .light, not: dark) } + dark.compactMap { only($0, in: .dark, not: light) }
    }

    private static func between(_ live: CmsJSON?, _ draft: CmsJSON?, dark: Bool) -> [SiteThemeChange] {
        let old = SiteThemeMap(theme: live, dark: dark), new = SiteThemeMap(theme: draft, dark: dark)
        var out: [SiteThemeChange] = []
        for colour in new.colours {
            guard let name = colour.name else { continue }
            if let before = old.colour(name) {
                if before.css != colour.css { out.append(.init(what: .colour(name: name, from: before.css, to: colour.css), changes: colour.everything.map(\.id))) }
            } else if colour.followers.isEmpty {
                out.append(.init(what: .added(name, item: nil), changes: []))
            }
        }
        for item in new.allItems {
            guard let before = old.item(item.id) else { out.append(.init(what: .added(item.key, item: item), changes: [item.id])); continue }
            if before.lettering != item.lettering, !dark {
                func said(_ map: SiteThemeMap) -> String { map.lettering(of: item.id).map { SiteThemeWords.lettering($0.whole) } ?? "as each text has it" }
                out.append(.init(what: .lettering(item: item, from: said(old), to: said(new)), changes: new.changes(with: item.id).map(\.id)))
            }
            guard SiteThemeMap.written(before.link) != SiteThemeMap.written(item.link) || before.isSet != item.isSet else { continue }
            func said(_ item: SiteThemeMap.Item, _ map: SiteThemeMap) -> String {
                if !item.isSet, item.kind == .everySite || before.link == item.link { return "the usual colour" }
                return map.item(item.link)?.title ?? item.link
            }
            out.append(.init(what: .link(item: item, from: said(before, old), to: said(item, new)), changes: new.changes(with: item.id).map(\.id)))
        }
        out += old.allItems.filter { new.item($0.id) == nil }.map { .init(what: .removed($0.key, item: $0), changes: [$0.id]) }
        out += old.colours.compactMap(\.name).filter { new.colour($0) == nil }.map { .init(what: .removed($0, item: nil), changes: []) }
        // The fonts are said by themselves, and what else is beside them as anything else is.
        if !dark { out += fonts(live, draft) }
        let a = withoutFonts(live), b = withoutFonts(draft)
        out += Set(a.keys).union(b.keys).subtracting(tiers).filter { a[$0] != b[$0] }.sorted().map { .init(what: .other(key: $0), changes: []) }
        return out
    }

    // MARK: Fonts

    private static func fonts(_ live: CmsJSON?, _ draft: CmsJSON?) -> [SiteThemeChange] {
        let old = SiteThemeFonts(theme: live), new = SiteThemeFonts(theme: draft)
        var out: [SiteThemeChange] = []
        for name in new.all.map(\.name) + old.all.map(\.name).filter({ new.font($0) == nil }) {
            let title = SiteThemeFonts.title(name), was = old.font(name), now = new.font(name)
            func family(_ font: SiteThemeFonts.Font?) -> String { font?.usual ?? "each device’s own" }
            var said: String?
            switch (was, now) {
            case (nil, let now?): said = "\(title) is new: \(now.follows.map(SiteThemeFonts.title) ?? family(now))"
            case (_?, nil): said = "\(title) is gone"
            case (let was?, let now?) where was.follows != now.follows:
                said = now.follows.map { "\(title) follows \(SiteThemeFonts.title($0)) instead of being \(family(was))" } ?? "\(title) is \(family(now)) instead of following \(was.follows.map(SiteThemeFonts.title) ?? "")"
            case (let was?, let now?) where now.follows == nil && was.usual.map({ usual in now.usual.map { !CmsThemeFonts.same($0, usual) } ?? true }) ?? (now.usual != nil):
                // What an author chose for a platform was chosen beside the old one, and stays.
                let kept = CmsThemePlatform.allCases.compactMap { platform in new.madeFor(name, on: platform, before: old).flatMap { _ in new.read.found(name, on: platform).family }.map { "\(platform == .web ? "The web" : SiteThemeFonts.title(platform)) keeps \($0)" } }
                said = (["\(title) is \(family(now)) instead of \(family(was))"] + kept).joined(separator: ". ")
            default: break
            }
            if let said { out.append(.init(what: .font(name, said: said), changes: [])) }
            guard let was, let now, now.follows == nil else { continue }
            for platform in CmsThemePlatform.allCases where platform != new.read.home && old.read.written(name, on: platform) != new.read.written(name, on: platform) {
                let before = Self.said(old, name, platform), after = Self.said(new, name, platform)
                if before != after, was.usual != nil { out.append(.init(what: .fontOn(name, platform, said: "On \(SiteThemeFonts.inside(platform)), \(title) is \(after) instead of \(before)"), changes: [])) }
            }
        }
        if old.read.home != new.read.home { out.append(.init(what: .designed(from: old.read.home, to: new.read.home), changes: [])) }
        return out
    }

    /// "Nunito Sans at 98%", "Lato for everybody".
    private static func said(_ fonts: SiteThemeFonts, _ name: String, _ platform: CmsThemePlatform) -> String {
        let found = fonts.read.found(name, on: platform)
        return SiteThemeFonts.family(found, on: platform) + (found.size == 1 ? "" : " at \(SiteThemeFonts.size(found.size))") + (found.isForOthers ? " where \(fonts.usual(name) ?? "it") is missing" : fonts.isOnSome(name, on: platform) ? " for everybody" : "")
    }

    /// Where a theme lists a font, for apps from before they had names or for want of one, and the name each is in.
    private static func lists(_ theme: CmsJSON?) -> [(path: [SiteKey], name: String)] {
        CmsThemeFonts(theme: theme).named.flatMap { font in font.uses.map { use in
            (use == "body" ? ["typography", "fontFamily"] : use == "heading" ? ["typography", "headingFontFamily"] : ["typography", "styles", .key(use), "fontFamily"], font.name)
        } }
    }

    /// `to` with one of the theme's fonts as `from` has it: on one platform, or where the site is designed.
    private static func font(_ name: String, on platform: CmsThemePlatform?, from: CmsJSON?, to: CmsJSON?) -> CmsJSON {
        var site = SiteDocument(json: ["theme": to ?? .object([:])])
        let source = CmsThemeFonts(theme: from), font = source.font(name)
        if let platform {
            site.say(source.written(name, on: platform), of: name, on: platform)
        } else if let other = font?.follows {
            site.followFont(name, other)
        } else if let usual = font?.usual {
            site.useFont(usual, for: name)
        } else {
            // It had none: neither the name nor a list says one.
            site.set(["theme", "fonts", .key(name)], to: nil)
            for list in lists(site.themeJSON) where list.name == name { site.set(["theme"] + list.path, to: nil) }
        }
        return settled(site.themeJSON ?? .object([:]), like: from)
    }

    /// Written as `theme` has it wherever it says the same: a list there may have more fonts in it, or a name be left unsaid.
    private static func settled(_ made: CmsJSON, like theme: CmsJSON?) -> CmsJSON {
        let mine = CmsThemeFonts(theme: made), theirs = CmsThemeFonts(theme: theme)
        func usual(_ fonts: CmsThemeFonts, _ name: String) -> [String?] { [fonts.font(name)?.follows, fonts.font(name)?.usual?.lowercased()] }
        func elsewhere(_ fonts: CmsThemeFonts, _ name: String) -> [String?] { CmsThemePlatform.allCases.map { fonts.written(name, on: $0).map { "\($0.names) \($0.size ?? 1)" } } }
        // A list says which it is where the site is designed, and the name says the rest.
        let listed = Set((mine.named + theirs.named).map(\.name).filter { usual(mine, $0) == usual(theirs, $0) }), same = listed.filter { elsewhere(mine, $0) == elsewhere(theirs, $0) }
        var out = made
        func take(_ path: [SiteKey]) { if out[path] != theme?[path] { out = out.setting(path[...], to: theme?[path]) ?? .object([:]) } }
        for name in same { take(["fonts", .key(name)]) }
        for list in lists(theme) + lists(made) where listed.contains(list.name) { take(list.path) }
        for path: [SiteKey] in [["fonts"], ["typography"]] where theme?[path] == nil && out[path]?.objectValue?.isEmpty == true { out = out.setting(path[...], to: nil) ?? .object([:]) }
        return out
    }

    /// The rest of a theme, once its fonts have been said.
    private static func withoutFonts(_ theme: CmsJSON?) -> [String: CmsJSON] {
        guard var rest = theme else { return [:] }
        for list in lists(theme) where rest[list.path] != nil { rest = rest.setting(list.path[...], to: nil) ?? .object([:]) }
        // Styles that only said a font are not a change by being there or not.
        for path: [SiteKey] in lists(theme).map({ Array($0.path.dropLast()) }).filter({ $0.count > 1 }) + [["typography", "styles"], ["typography"]] where rest[path]?.objectValue?.isEmpty == true {
            rest = rest.setting(path[...], to: nil) ?? .object([:])
        }
        var out = rest.objectValue ?? [:]
        (out["designedFor"], out["fonts"]) = (nil, nil)
        return out
    }

    /// Where this difference lives in the theme, with what it links to when only the draft has that.
    private func paths(live: CmsJSON?, draft: CmsJSON?) -> [[SiteKey]] {
        func place(of item: SiteThemeMap.Item) -> [[SiteKey]] {
            switch item.kind {
            case .everySite:
                let light: [SiteKey] = ["palette", .key(item.key)], dark: [SiteKey] = ["darkPalette", .key(item.key)]
                return mode == .both ? [light, dark] : mode == .dark ? [dark] : [light]
            case .own, .part:
                let whole: [SiteKey] = [item.kind == .own ? "semantic" : "components", .key(item.key)]
                // `{ light, dark, about }`: all of it, unless the other mode's link is a change of its own.
                let other = [live, draft].map { SiteThemeMap(theme: $0, dark: mode == .light).item(item.id)?.link }
                return mode == .both || other[0] == other[1] ? [whole] : [whole + [mode == .dark ? "dark" : "light"]]
            case .fade: return [["gradient"]]
            }
        }
        switch what {
        case .colour(let name, _, _): return [["primitives", .key(name)]]
        case .link(let item, _, _): return [["primitives", .key(item.link)]] + place(of: item)
        case .lettering: return []
        // Changed, and taken back, by what each says of the name.
        case .font, .fontOn, .designed: return []
        case .added(let name, let item), .removed(let name, let item):
            return item.map(place) ?? [["primitives", .key(name)]]
        case .other(let key): return [[.key(key)]]
        }
    }

    private static func copy(_ paths: [[SiteKey]], from: CmsJSON?, to: CmsJSON?) -> CmsJSON {
        paths.reduce(to ?? .object([:])) { theme, path in theme.setting(path[...], to: from?[path]) ?? .object([:]) }
    }

    /// A change of a font, or of the platform the site is designed on, made to one theme as another has it. Nil for any other.
    private func fontsCopied(from: CmsJSON?, to: CmsJSON?) -> CmsJSON? {
        switch what {
        case .font(let name, _): return Self.font(name, on: nil, from: from, to: to)
        case .fontOn(let name, let platform, _): return Self.font(name, on: platform, from: from, to: to)
        case .designed:
            var site = SiteDocument(json: ["theme": to ?? .object([:])])
            site.design(on: CmsThemeFonts(theme: from).home)
            return Self.settled(site.themeJSON ?? .object([:]), like: from)
        default: return nil
        }
    }

    /// `to` with this item lettered as in `from`, and the colour it has: the two are changed, and taken back, by themselves.
    private static func letter(_ item: SiteThemeMap.Item, from: CmsJSON?, to: CmsJSON) -> CmsJSON {
        guard item.kind == .own || item.kind == .part else { return to }
        let path: [SiteKey] = [item.kind == .own ? "semantic" : "components", .key(item.key)]
        return to.setting(path[...], to: (CmsLettering(from?[path]) ?? CmsLettering()).said(by: to[path])) ?? to
    }

    /// The live theme with only this change, for a picture of it before and after.
    public func alone(live: CmsJSON?, draft: CmsJSON?) -> CmsJSON {
        if case .lettering(let item, _, _) = what { return Self.letter(item, from: draft, to: live ?? .object([:])) }
        if let made = fontsCopied(from: draft, to: live) { return made }
        // A colour the live theme has already keeps its live value: that it changed is another change.
        let paths = paths(live: live, draft: draft).filter { path in
            if case .link = what, path.first == "primitives" { return live?[path] == nil && draft?[path] != nil }
            return true
        }
        let made = Self.copy(paths, from: draft, to: live)
        if case .link(let item, _, _) = what { return Self.letter(item, from: live, to: made) }
        return made
    }

    /// The draft without this change.
    public func undone(live: CmsJSON?, draft: CmsJSON?) -> CmsJSON {
        if case .lettering(let item, _, _) = what { return Self.letter(item, from: live, to: draft ?? .object([:])) }
        if let made = fontsCopied(from: live, to: draft) { return made }
        var paths = paths(live: live, draft: draft)
        if case .link(let item, _, _) = what {
            // The colour made for it goes too, unless something else has come to use it.
            let followers = [false, true].map { SiteThemeMap(theme: draft, dark: $0).colour(item.link)?.followers.map(\.item.id) }
            let mine = [mode != .dark, mode != .light]
            let others = followers.allSatisfy { $0 == nil } || zip(followers, mine).contains { all, isMine in (all ?? []).contains { $0 != item.id || !isMine } }
            paths.removeAll { $0.first == "primitives" && (live?[$0] != nil || others) }
        }
        let made = Self.copy(paths, from: live, to: draft)
        if case .link(let item, _, _) = what { return Self.letter(item, from: draft, to: made) }
        return made
    }
}
