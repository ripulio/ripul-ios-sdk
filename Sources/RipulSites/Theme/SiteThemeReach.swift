import Foundation
import RipulCmsCore
import RipulCmsUI

/// How far a new colour goes: to the thing that was picked, to all that follows one of the names it goes by, or to all that has
/// its colour.
///
/// A theme may be flat or deep: "Stop message", "Brand warning", orange. The choices are the steps of that way, as many as there
/// are, and one that changes no more than the one before it isn't a choice (Peter, 29 December 2026). Each is about the theme as
/// it was when the thing was picked: once it is purple, the others are still about teal, and going over takes the purple along.
///
/// A colour chosen is pointed at, and the old one stays as it was: teal painted red would still be called teal. Only mixing
/// changes a colour itself, and only where all that uses it is among what is to change.
struct SiteThemeReach: Equatable, Sendable {
    /// The thing itself; everything that follows this name; everything of its colour.
    enum Choice: Hashable, Sendable {
        case item, follows(String), colour

        var id: String { switch self { case .item: "item"; case .follows(let name): "follows." + name; case .colour: "colour" } }
        init(id: String) { self = id == "colour" ? .colour : id.hasPrefix("follows.") ? .follows(String(id.dropFirst("follows.".count))) : .item }
    }

    /// What is picked, the theme it was picked in, and whether that is seen in the dark.
    let item: String
    let theme: CmsJSON?
    let isDark: Bool
    let map: SiteThemeMap
    /// The nearest first.
    let choices: [Choice]

    init(item: String, theme: CmsJSON?, isDark: Bool) {
        (self.item, self.theme, self.isDark) = (item, theme, isDark)
        let map = SiteThemeMap(theme: theme, dark: isDark)
        self.map = map
        var steps: [Choice] = [.item], most = map.changes(with: item).count
        for name in map.path(from: item) where map.item(name) != nil {
            let count = map.changes(with: name).count
            if count > most { steps.append(.follows(name)); most = count }
        }
        if let colour = map.colour(of: item), colour.everything.count > most { steps.append(.colour) }
        choices = steps
    }

    /// The colour it had.
    var colour: SiteThemeMap.Colour? { map.colour(of: item) }
    var css: String? { map.css(of: item) }

    /// What is given another link by a choice.
    func targets(of choice: Choice) -> [String] {
        switch choice {
        case .item: [item]
        case .follows(let name): [name]
        case .colour: colour?.followers.map(\.item.id) ?? []
        }
    }

    /// Everything a choice changes.
    func changes(with choice: Choice) -> [SiteThemeMap.Item] { Self.changes(of: targets(of: choice), in: map) }

    private static func changes(of targets: [String], in map: SiteThemeMap) -> [SiteThemeMap.Item] {
        var seen: Set<String> = []
        return targets.flatMap { map.changes(with: $0) }.filter { seen.insert($0.id).inserted }
    }

    /// The colour these have to themselves, in the light and in the dark, so that it can be changed and nothing else is. Nil
    /// where others use it too, or it has no name.
    func own(_ choice: Choice, in theme: CmsJSON?) -> String? {
        let targets = targets(of: choice), now = SiteThemeMap(theme: theme, dark: isDark)
        guard let name = now.colour(of: item)?.name, targets.allSatisfy({ now.item($0).map { $0.isSet && $0.link == name } == true }) else { return nil }
        return [false, true].allSatisfy { dark in
            let map = SiteThemeMap(theme: theme, dark: dark), mine = Set(Self.changes(of: targets, in: map).map(\.id))
            return (map.colour(name)?.everything ?? []).allSatisfy { mine.contains($0.id) }
        } ? name : nil
    }

    // MARK: - Giving it a colour

    /// The theme with another colour given as far as this goes. A `name` is one of the theme's colours, which is pointed at.
    /// Any other is a shade of the one it has where that is only theirs, and a new colour where it isn't.
    func theme(giving css: String, named name: String? = nil, to choice: Choice, called word: String = "") -> CmsJSON? {
        var site = SiteDocument(json: ["theme": theme ?? .object([:])])
        let targets = targets(of: choice)
        if let name, map.colour(name) != nil { for id in targets { site.relink(id, to: name, dark: isDark) } }
        else if let own = own(choice, in: theme) { site.recolour(own, to: css) }
        else { for id in targets { site.give(id, colour: css, called: word, dark: isDark) } }
        return site.themeJSON
    }

    /// The name all of these point at now, when it is one the theme had.
    func named(_ choice: Choice, in now: SiteThemeMap) -> String? {
        let links = Set(targets(of: choice).map { now.item($0)?.link ?? "" })
        guard let link = links.first, links.count == 1, let colour = map.colour(link), colour.name == link, now.colour(link)?.css == colour.css else { return nil }
        return link
    }

    /// Which choice a theme is the outcome of, after an undo. Nil where nothing says.
    func choice(of now: SiteThemeMap) -> Choice? {
        let moved = Set(map.allItems.filter { now.item($0.id)?.link != $0.link }.map(\.id))
        return moved.isEmpty ? nil : choices.first { Set(targets(of: $0)) == moved }
    }

    // MARK: - A shade that isn't one any more

    /// Whether a colour has gone so far from what it was that its name says something else.
    static func hasDrifted(from old: String, to new: String) -> Bool {
        guard let a = CmsRGBA(css: old).map({ SiteColour($0) }), let b = CmsRGBA(css: new).map({ SiteColour($0) }) else { return false }
        let wasGrey = a.strength < 0.03, isGrey = b.strength < 0.03
        if wasGrey || isGrey { return wasGrey != isGrey && max(a.strength, b.strength) > 0.08 }
        let turn = abs(a.hue - b.hue).truncatingRemainder(dividingBy: 360)
        return min(turn, 360 - turn) > 42
    }

    /// `red`, `red2`: a name for a colour by how it looks.
    static func newName(for css: String, in map: SiteThemeMap) -> String {
        let plain: [SiteColourFamily: String] = [.purples: "purple", .pinks: "pink", .reds: "red", .oranges: "orange", .yellows: "yellow", .greens: "green", .teals: "teal", .blues: "blue", .greys: "grey"]
        return SiteDocument.newName(like: plain[SiteColourFamily(css: css)] ?? "colour", "", taken: Set(map.colours.compactMap(\.name) + map.allItems.map(\.id)))
    }

    /// One of the theme's that is this very colour already.
    func known(_ css: String) -> String? { map.colours.first { $0.name != nil && $0.css == SiteThemeMap.written(css) }?.name }

    /// The old colour as it was, and these pointing at this one: the theme's own where it has it, or else a new one.
    func splitting(_ css: String, for choice: Choice) -> CmsJSON? {
        var site = SiteDocument(json: ["theme": theme ?? .object([:])])
        let known = known(css), name = known ?? Self.newName(for: css, in: map)
        for id in targets(of: choice) { if known == nil { site.giveOwn(id, name, css, dark: isDark) } else { site.relink(id, to: name, dark: isDark) } }
        return site.themeJSON
    }

    // MARK: - In words

    struct Words: Equatable, Sendable { let title: String, about: String }

    /// - Parameter isWhole: every name there is, and not the first few.
    func words(_ choice: Choice, uses: SiteThemeUses?, isWhole: Bool = false) -> Words? {
        guard let found = map.item(item) else { return nil }
        let all = changes(with: choice), others = all.filter { $0.id != item }
        let count = uses?.count(all.map(\.id)) ?? 0, places = count == 0 ? "" : count == 1 ? ", in 1 place" : ", in \(count) places"
        func also(_ list: [SiteThemeMap.Item]) -> String { Self.list(list, uses, isWhole: isWhole) + places }
        switch choice {
        case .item:
            if let part = Self.part(found) { return part }
            guard !others.isEmpty else { return Words(title: "Just \(found.title)", about: count == 0 ? "Nothing else changes" : Self.capital(String(places.dropFirst(2)))) }
            return Words(title: "\(found.title), and what follows it", about: Self.capital(also(others)))
        case .follows(let name):
            guard let above = map.item(name) else { return nil }
            return Words(title: "Everything that follows \(above.title)", about: Self.capital(also(all.filter { $0.id != name && $0.id != item })))
        case .colour:
            return colour.map { Words(title: "Everything \(Self.name(of: $0))", about: Self.capital(also(others))) }
        }
    }

    /// Why these have the colour they have now, and what choosing another does. `now` is the theme as it is by now.
    func why(_ choice: Choice, now: SiteThemeMap, theme: CmsJSON?) -> String {
        guard let found = now.item(item), let old = colour.map(Self.name) else { return "" }
        let colour = now.colour(of: item), name = colour.map(Self.name) ?? "", isPointed = now.css(of: item) != css && colour?.id != self.colour?.id
        if colour?.id == self.colour?.id, now.css(of: item) != css { return "\(Self.capital(old)) itself has another shade now, wherever it is used." }
        guard choice == .item else {
            let who = switch choice { case .follows(let id): map.item(id)?.title ?? id; default: "All of these" }
            let points = choice == .colour ? "point" : "points"
            return isPointed ? "\(who) \(points) at \(name) now. \(Self.capital(old)) is as it was." : "Choose a colour and \(who.prefix(1) == "A" && choice == .colour ? "all of these" : who) \(points) at it. \(Self.capital(old)) stays as it is."
        }
        if let above = now.item(found.link), colour?.name != found.link { return "\(Self.capital(name)), because it follows \(above.title). Choose a colour here and it follows that one." }
        guard let colour, colour.name != nil else { return "A colour of its own. It follows nothing." }
        return colour.everything.count == 1 ? "\(Self.capital(name)). Nothing else uses it." : "\(Self.capital(name)). If \(name) is changed later, this changes with it."
    }

    /// `warmPurple` is "warm purple". One nobody named goes by its value.
    static func name(of colour: SiteThemeMap.Colour) -> String { colour.name.map { SiteThemeWords.title($0).lowercased() } ?? colour.css }

    /// The parts the CMS draws by itself: no page names them, so what is said is where they are met.
    private static func part(_ item: SiteThemeMap.Item) -> Words? {
        guard item.kind == .part, let part = CmsThemePart(rawValue: item.key) else { return nil }
        switch part {
        case .formValue: return Words(title: "Just these answers", about: "On every form that shows them like this")
        case .formHeading: return Words(title: "Just form headings", about: "On every form")
        case .formSection: return Words(title: "Just folding sections", about: "On every form")
        case .formNumber: return Words(title: "Just card numbers", about: "On forms made of numbered cards")
        case .formLabel: return Words(title: "Just field names", about: "On every form")
        case .formChoice: return Words(title: "Just choices", about: "On every form")
        case .formSum: return Words(title: "Just lines of a sum", about: "On every form")
        case .formAction: return Words(title: "Just words you tap", about: "On every form")
        case .formHint: return Words(title: "Just hints", about: "On every form")
        case .formSmallPrint: return Words(title: "Just small print", about: "On every form")
        case .formLine: return Words(title: "Just form lines", about: "On every form")
        case .formError: return Words(title: "Just form errors", about: "On every form")
        case .formSelected: return Words(title: "Just ticks and switches", about: "On every form")
        case .formSave: return Words(title: "Just Save", about: "On every form")
        case .formCancel: return Words(title: "Just Cancel", about: "On every form")
        case .formDelete: return Words(title: "Just Delete", about: "On every form")
        case .formRaisedHeading: return Words(title: "Just headings over cards", about: "On forms made of cards")
        case .formRaisedLabel: return Words(title: "Just field names on cards", about: "On forms made of cards")
        case .formRaisedValue: return Words(title: "Just answers on cards", about: "On forms made of cards")
        case .formRaisedChoice: return Words(title: "Just choices on cards", about: "On forms made of cards")
        case .formRaisedLine: return Words(title: "Just lines on cards", about: "On forms made of cards")
        case .tabBarSelected: return Words(title: "Just the selected tab", about: "Wherever the tabs are")
        case .link: return Words(title: "Just links in text", about: "Wherever words open something")
        case .badgeIcon: return Words(title: "Just symbols on badges", about: "On every round of a row's own colour")
        case .listHeading: return Words(title: "Just headings in lists", about: "Over some of a list's rows, such as a week")
        }
    }

    /// The three a person is likeliest to know by sight, and how many more: the parts first, then what pages name the most.
    private static func list(_ items: [SiteThemeMap.Item], _ uses: SiteThemeUses?, isWhole: Bool) -> String {
        struct Ranked { let item: SiteThemeMap.Item, isPart: Bool, count: Int }
        let counted: [Ranked] = items.map { Ranked(item: $0, isPart: $0.kind == .part, count: uses?.count([$0.id]) ?? 0) }
        let sorted: [Ranked] = counted.sorted { a, b in
            if a.isPart != b.isPart { return a.isPart }
            return a.count != b.count ? a.count > b.count : a.item.id < b.item.id
        }
        let ranked: [String] = sorted.map(\.item.title)
        let most = isWhole ? 14 : ranked.count == 4 ? 4 : 3
        let shown: [String] = ranked.prefix(most).map { $0.prefix(1).lowercased() + $0.dropFirst() }
        if ranked.count > most { return shown.joined(separator: ", ") + " and \(ranked.count - most) more" }
        return shown.count < 2 ? shown.first ?? "nothing else" : shown.dropLast().joined(separator: ", ") + " and " + shown[shown.count - 1]
    }

    private static func capital(_ words: String) -> String { words.prefix(1).uppercased() + words.dropFirst() }

    // MARK: - The part of a page that shows it

    /// Where to look on a screen for the difference between them: something the nearest one changes, with as much as can be of
    /// what only the others do beside it. Nil with none of it in sight.
    static func part(of size: CGSize, showing only: [CGRect], among all: [CGRect], width: CGFloat, height: CGFloat) -> CGRect? {
        let wide = min(width, size.width), tall = min(height, size.height), others = all.filter { !only.contains($0) }
        var best: (part: CGRect, score: Double)?
        for piece in only where piece.height < tall && piece.minY >= 0 && piece.maxY <= size.height {
            for down in [0.5, 0.3, 0.7] {
                let part = CGRect(x: min(max(piece.minX - 16, 0), size.width - wide), y: min(max(piece.midY - tall * down, 0), size.height - tall), width: wide, height: tall)
                guard part.insetBy(dx: -2, dy: -2).contains(CGRect(x: piece.minX, y: piece.minY, width: min(piece.width, wide - 20), height: piece.height)) else { continue }
                func count(_ list: [CGRect]) -> Double { Double(list.filter { part.contains($0) }.count) }
                let score = min(count(others), 3) * 3 + min(count(only), 3) + (down == 0.5 ? 0.5 : 0)
                if score > best?.score ?? -1 { best = (part, score) }
            }
        }
        return best?.part.integral
    }
}
