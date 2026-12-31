#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulCmsUI

/// What Ripul's pages of the theme are given to draw.
///
/// It reads what the studio had when the last slider was let go (`listed`, `pickedRow`), and never what it has at each step
/// of one (`map`, `pick`, and whatever reads those): asked for here, they would have every row made again as often as the
/// screen is drawn. What must keep up with a slider is a part of the page that asks the studio itself: the colour beside
/// the name (`SiteThemeNow`), the sliders, and whether it can be read.
@MainActor
struct SiteThemeRows {
    typealias Row = [String: CmsJSON]
    let studio: SiteThemeStudio

    private var map: SiteThemeMap { studio.listed }
    private var pick: SiteThemeStudio.Pick? { studio.pickedRow }

    #if targetEnvironment(macCatalyst)
    private static let isMac = true, listHeight = 30.0
    #else
    private static let isMac = false, listHeight = 44.0
    #endif

    init(_ studio: SiteThemeStudio) { self.studio = studio }

    // MARK: - Names

    /// What a page calls a colour, or something that has one.
    static func id(of pick: SiteThemeStudio.Pick) -> String {
        switch pick {
        case .item(let id): return "item." + id
        case .colour(let id): return "colour." + id
        case .font(let name): return "font." + name
        }
    }

    static func pick(_ id: String) -> SiteThemeStudio.Pick? {
        if id.hasPrefix("item.") { return .item(String(id.dropFirst("item.".count))) }
        if id.hasPrefix("font.") { return .font(String(id.dropFirst("font.".count).prefix { $0 != "@" })) }
        return id.hasPrefix("colour.") ? .colour(String(id.dropFirst("colour.".count))) : nil
    }

    /// Whose version of a font a row is of: `font.brand@android`.
    static func platform(_ id: String) -> CmsThemePlatform? { id.split(separator: "@").dropFirst().last.flatMap { CmsThemePlatform(rawValue: String($0)) } }

    private static func yes(_ isSo: Bool) -> CmsJSON { SiteSettingsRows.yes(isSo) }
    /// As the page writes a colour. Nothing for a link that leads nowhere: the site's own names mean nothing on Ripul's page.
    static func hex(_ css: String?) -> CmsJSON { .string(css.flatMap { CmsRGBA(css: $0) }?.css ?? "") }

    private func title(of pick: SiteThemeStudio.Pick) -> String {
        switch pick {
        case .item(let id): return map.item(id)?.title ?? id
        case .colour(let id): return map.colour(id)?.title ?? id
        case .font(let name): return SiteThemeFonts.title(name)
        }
    }

    private func css(of pick: SiteThemeStudio.Pick) -> String? {
        switch pick {
        case .item(let id): return map.css(of: id)
        case .colour(let id): return map.colour(id)?.css
        case .font: return nil
        }
    }

    private func chip(_ pick: SiteThemeStudio.Pick, _ words: String = "") -> CmsJSON {
        .object(["id": .string(Self.id(of: pick)), "title": .string(title(of: pick)), "css": Self.hex(css(of: pick)), "words": .string(words)])
    }

    // MARK: - The list

    func list(finding words: String) -> [Row] {
        fonts(finding: words) + SiteThemeShelf.shelves(of: map, finding: words).flatMap { shelf in shelf.rows.map { line($0, in: shelf) } }
    }

    /// The theme's fonts by name, and under each what is said of it for another platform, and what follows it. What we chose isn't
    /// among them: nobody said it.
    private func fonts(finding words: String) -> [Row] {
        let fonts = studio.fonts, asked = words.lowercased().split(separator: " ")
        @MainActor func row(_ key: String, _ depth: Int, _ kind: String, _ title: String, _ more: Row) -> Row {
            ["key": .string(key), "section": "Fonts".cell, "kind": .string(kind), "depth": .number(Double(depth)), "title": .string(title), "css": "".cell, "height": .number(Self.listHeight),
             "lit": .string(pick.map(Self.id) == key ? "accent" : ""), "value": "".cell, "count": "".cell, "ink": "text".cell, "uses": "".cell, "isChanged": Self.yes(studio.changed.contains(key))].merging(more) { $1 }
        }
        @MainActor func rows(_ font: SiteThemeFonts.Font, _ depth: Int) -> [Row] {
            let title = SiteThemeFonts.title(font.name), usual = font.usual ?? "Each device’s own"
            let said = fonts.exceptions(font.name).map { platform -> Row in
                let found = fonts.read.found(font.name, on: platform), symbol = SiteThemeFonts.symbol(platform), size = found.size == 1 ? "" : ", \(SiteThemeFonts.size(found.size))"
                return row("font.\(font.name)@\(platform.rawValue)", depth + 1, "fontOn", "\(SiteThemeFonts.title(platform)): \(SiteThemeFonts.family(found, on: platform))\(size)", ["sf": .string(symbol.sf), "material": .string(symbol.material)])
            }
            let followers = fonts.all.filter { $0.follows == font.name }.flatMap { rows($0, depth + 1) }
            let text = (["font", title, usual, fonts.uses(font)] + said.compactMap { $0.string("title") }).joined(separator: " ").lowercased(), isAsked = asked.allSatisfy { text.contains($0) }
            return isAsked || !followers.isEmpty ? [row("font." + font.name, depth, "font", title, ["font": .string(font.usual ?? ""), "uses": .string(font.follows == nil ? usual : ""), "ink": .string(font.uses.isEmpty ? "mutedText" : "text")])] + said + followers : []
        }
        return fonts.all.filter { $0.follows == nil || fonts.font($0.follows!) == nil }.flatMap { rows($0, 0) }
    }

    private func line(_ row: SiteThemeShelf.Row, in shelf: SiteThemeShelf) -> Row {
        var cells: Row = ["key": .string(row.id), "section": .string(shelf.title), "depth": .number(Double(row.depth)), "css": Self.hex(row.css), "height": .number(Self.listHeight),
                          "lit": .string(pick.map(Self.id) == row.id ? "accent" : ""), "value": .string(""), "count": .string(""), "ink": .string("text")]
        switch row.what {
        case .colour(let colour):
            cells.merge(["kind": .string(colour.name == nil ? "bare" : "colour"), "title": .string(colour.title), "value": .string(colour.name == nil ? "" : colour.css), "isChanged": Self.yes(studio.changed.contains(colour.id))]) { $1 }
        case .item(let item):
            let count = studio.uses?.count([item.id]) ?? 0
            cells.merge(["kind": "item".cell, "title": .string(item.title), "ink": .string(item.isSet ? "text" : "mutedText"), "count": .string(count > 0 ? "\(count)" : ""), "isChanged": Self.yes(studio.changed.contains(item.id))]) { $1 }
        }
        return cells
    }

    func listState(finding words: String) -> Row {
        ["isMac": Self.yes(Self.isMac), "isEmpty": Self.yes(SiteThemeShelf.shelves(of: map, finding: words).isEmpty && fonts(finding: words).isEmpty),
         "none": .string(words.isEmpty ? "This site has no colours of its own yet." : "No font, colour or thing by that name.")]
    }

    /// The row of what is picked, and the family it is in: a colour let go of in another family has moved.
    func shown(finding words: String) -> (row: String, turn: String)? {
        guard words.isEmpty, let id = pick.map(Self.id) else { return nil }
        if case .font = pick { return (id, "Fonts") }
        return (id, SiteThemeShelf.shelves(of: map).first { $0.rows.contains { $0.id == id } }?.title ?? "")
    }

    // MARK: - What is picked

    var head: Row {
        var (title, about) = ("Point at anything", Self.isMac ? "Click a word, a button or a card on a phone to see what colours it." : "Tap a word, a button or a card to see what colours it.")
        var symbol = ("hand.tap", "touch_app")
        switch pick {
        case .item(let id): if let item = map.item(id) { (title, about) = (item.title, item.about ?? "") }
        case .colour(let id): if let colour = map.colour(id) { (title, about) = (colour.title, colour.everything.isEmpty ? "Nothing uses it." : "Used by \(reach(of: colour.id)).") }
        case .font: if let font = studio.font { (title, about) = (SiteThemeFonts.title(font.name), studio.fonts.uses(font)) }
        case nil: if studio.missed != nil { (title, about, symbol) = ("The theme doesn’t colour that", "It may be a picture, iOS’s own, or a colour set on the block itself.", ("questionmark", "question_mark")) }
        }
        return ["title": .string(title), "about": .string(about), "hasColour": Self.yes(pick != nil), "sf": .string(symbol.0), "material": .string(symbol.1)].merging(Self.names(studio)) { $1 }
    }

    /// The same over a panel with two sides (`siteTurnsOver`): what is picked, or the list of all there is. What turns it over, and
    /// the button for the names, are where the outline's button and the … are over a block's settings.
    func head(isList: Bool) -> Row {
        var head = head
        if isList {
            head.merge(["title": "Fonts and Colours".cell, "about": "Pick one, or tap anything on the page.".cell, "hasColour": Self.yes(false), "sf": "paintpalette".cell, "material": "palette".cell]) { $1 }
        } else if pick == nil {
            // There is less room for it here.
            head.merge(["title": "Not the theme’s".cell, "about": "A picture, iOS’s own, or set on the block.".cell]) { $1 }
        }
        return head.merging(["turn": .string(!isList ? "off" : studio.hasPicked ? "on" : ""), "hasNames": "beside".cell]) { $1 }
    }

    /// The button for the names on the page, wherever one stands.
    static func names(_ studio: SiteThemeStudio?) -> Row {
        let isOn = studio?.showsNames ?? false
        return ["hasNames": yes(studio != nil), "namesInk": .string(isOn ? "accent" : "text"), "namesSf": .string(isOn ? "tag.fill" : "tag"), "namesSays": .string(isOn ? "On" : "Off")]
    }

    /// "9 things, 143 places": how much changes with an item or a colour, and how much of that the site names.
    func reach(of id: String) -> String {
        let all = map.changes(with: id), places = studio.uses?.count(all.map(\.id)) ?? 0
        let things = all.count == 1 ? "1 thing" : "\(all.count) things"
        return places == 0 ? things : things + (places == 1 ? ", 1 place" : ", \(places) places")
    }

    /// Everything on the panel, and which of its cards there are.
    func panel(showsWhere: Bool, showsWires: Bool, isRefused: Bool) -> Row {
        var row: Row = ["why": .string(""), "mixTitle": .string("Mix it"), "mixWhy": .string(""), "back": .string("")]
        for card in ["hasDrift", "canSplit", "hasMixTitle", "hasWires", "showsWires", "hasBack", "hasWhy", "hasLinks", "isColour", "isItem", "hasPalette", "hasMix", "hasFollows", "hasPlaces", "canUsual", "hasMissed", "isStart", "isDark", "isTitled", "compares", "isRefused", "hasLettering", "canLetter", "hasFonts"] { row[card] = Self.yes(false) }
        switch pick {
        case .item(let id): if let item = map.item(id) { add(item, showsWires, to: &row) }
        case .colour(let id):
            if let colour = map.colour(id) {
                row.merge(["isColour": Self.yes(true), "isRefused": Self.yes(isRefused), "name": .string(colour.name ?? ""), "nameHint": .string(colour.name == nil ? "Give it one: plum" : ""), "compares": Self.yes(!colour.everything.isEmpty)]) { $1 }
                addFollows(colour.everything, title: "What follows it", to: &row)
            }
        case .font: return row
        case nil:
            let missed = studio.missed?.block.map { studio.title(of: $0) } ?? ""
            row.merge(["isStart": Self.yes(true), "most": .array(most.map { chip(.item($0.id)) }), "hasMissed": Self.yes(studio.missed?.block != nil), "missed": .string(missed),
                       "hasFonts": Self.yes(studio.missed == nil), "fonts": .array(studio.fonts.all.map { .object(["id": .string("font." + $0.name), "font": .string($0.usual ?? ""), "title": .string(SiteThemeFonts.title($0.name)), "family": .string($0.follows.map { "As \(SiteThemeFonts.title($0))" } ?? $0.usual ?? "Each device’s own")]) })]) { $1 }
        }
        if let drifted = studio.drifted {
            let known = studio.scope?.known(drifted.css)
            row.merge(["hasDrift": Self.yes(true), "drift": .string("This isn’t \(drifted.name) any more"), "canSplit": Self.yes(studio.scope != nil),
                       "driftWhy": .string(studio.scope == nil ? "Give it a name that fits, or bring it back." : "It would still be called \(drifted.name), wherever it is used."),
                       "split": .string("Keep \(drifted.name), and " + (known.map { "use \(SiteThemeWords.title($0).lowercased())" } ?? "save this as \(SiteThemeWords.title(SiteThemeReach.newName(for: drifted.css, in: map)).lowercased())")), "splitCss": Self.hex(drifted.css)]) { $1 }
        }
        row["hasMixTitle"] = Self.yes(true)
        if let pick {
            row["hasMix"] = Self.yes(css(of: pick) != nil)
            let id: String = switch pick { case .item(let id), .colour(let id), .font(let id): id }
            addPlaces(of: map.changes(with: id).map(\.id), isOpen: showsWhere, to: &row)
        }
        return row
    }

    private func add(_ item: SiteThemeMap.Item, _ showsWires: Bool, to row: inout Row) {
        // What leads where is for whoever builds a theme: on the larger panel, and folded (Peter, 29 December 2026: "In what
        // world does “from ACCENT TEAL on CARD PAGE” make sense"). Each stands after an arrow, and what is behind it by itself.
        let path = [SiteThemeStudio.Pick.item(item.id)] + map.path(from: item.id).map { map.item($0) == nil ? .colour($0) : .item($0) }
        let wires = path.enumerated().map { chip($1, $0 == 0 ? "" : "→") } + studio.behind.prefix(1).map { chip(.item($0), "drawn on") }
        let colour = map.colour(of: item.id)
        func choice(_ id: String, _ title: String, _ words: String, _ isOn: Bool, _ testId: String) -> CmsJSON {
            .object(["id": .string(id), "title": .string(title), "words": .string(words), "isOn": Self.yes(isOn), "says": .string(isOn ? "Chosen" : ""), "ring": .string(isOn ? "accent" : ""), "testId": .string("Sites.theme." + testId)])
        }
        // As many as there are steps to its colour, and each with what else it changes: all of it by name where there is room.
        let scope = studio.scope ?? SiteThemeReach(item: item.id, theme: nil, isDark: studio.isDark), theme = studio.theme
        let choices = scope.choices.enumerated().compactMap { index, step in
            scope.words(step, uses: studio.uses, isWhole: studio.isOpen).map { choice(step.id, $0.title, $0.about, studio.reach == step, index == 0 ? "only" : index == scope.choices.count - 1 ? "everywhere" : step.id) }
        }
        let why = scope.why(studio.reach, now: map, theme: theme), isChanged = map.css(of: item.id) != scope.css
        // A shade of the colour itself, where nothing but these has it. Else a colour of their own.
        let shade = scope.own(studio.reach, in: theme).map { SiteThemeWords.title($0).lowercased() }
        let all = SiteColourFamily.sorted(map.colours).flatMap(\.colours), most = 45
        row.merge([
            "isItem": Self.yes(true), "hasWires": Self.yes(true), "showsWires": Self.yes(showsWires), "wiresTurn": .number(showsWires ? 90 : 0), "links": .array(wires),
            "choices": .array(choices), "isDark": Self.yes(studio.isDark), "why": .string(why), "hasWhy": Self.yes(!why.isEmpty),
            "mixTitle": .string(shade.map { "Adjust \($0)" } ?? (all.isEmpty ? "Mix one" : "Or mix one")),
            "mixWhy": .string(shade.map { "This changes \($0) itself, and all that uses it is among what you chose." } ?? "A mixed colour is new, and only for what you chose. The old one stays."),
            "hasBack": Self.yes(isChanged && scope.css != nil), "back": .string("Put \(scope.colour.map(SiteThemeReach.name) ?? "its colour") back"), "backCss": Self.hex(scope.css),
            "hasPalette": Self.yes(!all.isEmpty), "isTitled": Self.yes(true), "compares": Self.yes(true),
            "palette": .array(all.prefix(most).map { .object(["id": .string($0.id), "title": .string($0.title), "css": Self.hex($0.css), "ring": .string($0.id == colour?.id ? "accent" : ""), "says": .string($0.id == colour?.id ? "Chosen" : "")]) }),
            "paletteMore": .string(all.count > most ? "and \(all.count - most) more, in the list of colours" : ""),
            "canUsual": Self.yes(item.isSet && (item.kind == .everySite || item.kind == .part)),
        ]) { $1 }
        addLettering(item, to: &row)
        // On the larger panel they are in the choice's own words.
        if studio.reach != .item, !studio.isOpen { addFollows(scope.changes(with: studio.reach).filter { $0.id != item.id }, title: "These change too", to: &row) }
    }

    /// The parts of a form that are words.
    private static let words = Set([CmsThemePart.listHeading, .formHeading, .formSection, .formLabel, .formChoice, .formValue, .formSum, .formAction, .formHint, .formSmallPrint, .formError,
                                    .formRaisedHeading, .formRaisedLabel, .formRaisedValue, .formRaisedChoice].map(SiteThemeMap.id(of:)))
    static let weights = [("regular", "Regular"), ("medium", "Medium"), ("semibold", "Semibold"), ("bold", "Bold")]

    /// How large and how heavy its words are, for something that has any, and where it has that from.
    private func addLettering(_ item: SiteThemeMap.Item, to row: inout Row) {
        guard item.kind == .part ? Self.words.contains(item.id) : item.kind == .own && (map.lettering(of: item.id) != nil || (studio.uses?.use(of: item.id).words ?? 0) > 0) else { return }
        let target = studio.lettered.flatMap(map.item), shown = target ?? item, has = map.lettering(of: shown.id), above = map.path(from: shown.id).lazy.compactMap(map.item).first
        // Those with their own are left as they are, whatever this one is given.
        let apart = map.changes(with: shown.id).filter { $0.id != shown.id && $0.lettering != nil }.map(\.title)
        let kept = apart.isEmpty ? "" : apart.count > 3 ? " \(apart.count) others that follow it have their own, and keep it." : " \(apart.formatted(.list(type: .and))) \(apart.count == 1 ? "has its own, and keeps it" : "have their own, and keep it")."
        let why = target == nil ? "Size and weight go by name. Choose “\(studio.scope?.words(.item, uses: studio.uses)?.title ?? item.title)” above to change them."
            : has == nil ? "Each text has its own now. Set one here, and they all have it."
            : shown.lettering == nil ? "From “\(has.flatMap { map.item($0.size?.from ?? $0.weight?.from ?? "") }?.title ?? "")”, which it follows. Changed here, it is this one’s own.\(kept)"
            : "Wherever a page says “\(shown.title)”.\(kept)"
        // Where there is little room, only what can't be seen beside it.
        let note = target == nil || has == nil ? why : shown.lettering == nil ? "From “\(has.flatMap { map.item($0.size?.from ?? $0.weight?.from ?? "") }?.title ?? "")”" : ""
        let again = shown.lettering == nil || target == nil ? nil : above.flatMap { map.lettering(of: $0.id) == nil ? nil : "Follow “\($0.title)” Again" }
        // The theme's font its words are in, by its name: that is changed for all that is in it, and not here for this one.
        let font = has?.font?.value ?? CmsThemeFonts.brand
        row.merge([
            "font": .string(font), "fontTitle": .string(SiteThemeFonts.title(font)), "fontFamily": .string(studio.fonts.usual(font) ?? "Each device’s own"),
            "hasLettering": Self.yes(true), "canLetter": Self.yes(target != nil), "letterWhy": .string(why), "letterNote": .string(note), "again": .string(again ?? ""), "unletter": .string(again ?? (shown.lettering == nil || target == nil ? "" : "Leave It to Each Text")),
            "size": .string(has?.size.map { SiteThemeWords.lettering(CmsLettering(size: $0.value)) } ?? "Varies"), "sizeNow": .number(has?.size?.value ?? 17), "sizeInk": .string(shown.lettering?.size == nil ? "mutedText" : "text"),
            "weight": .string(Self.weights.first { $0.0 == has?.weight?.value }?.1 ?? "Varies"), "weightInk": .string(shown.lettering?.weight == nil ? "mutedText" : "text"),
            "weights": .array(Self.weights.map { .object(["id": .string($0.0), "label": .string($0.1), "isChosen": Self.yes($0.0 == has?.weight?.value)]) }),
        ]) { $1 }
    }

    private func addFollows(_ all: [SiteThemeMap.Item], title: String, to row: inout Row) {
        let most = 45
        row.merge([
            "hasFollows": Self.yes(!all.isEmpty), "followsTitle": .string(title),
            "follows": .array(all.prefix(most).map { chip(.item($0.id)) }), "followsMore": .string(all.count > most ? "and \(all.count - most) more" : ""),
        ]) { $1 }
    }

    private func addPlaces(of items: [String], isOpen: Bool, to row: inout Row) {
        let all = studio.uses?.places(of: items) ?? [], shown = isOpen ? all.prefix(8) : []
        row.merge([
            "hasPlaces": Self.yes(!all.isEmpty), "placesTurn": .number(isOpen ? 90 : 0), "placesSay": .string(isOpen ? "Open" : "Closed"),
            "places": .array(shown.enumerated().map { .object(["id": .string("\($0)"), "title": .string($1.place.title), "count": .string("\($1.count)"), "isPage": Self.yes($1.place.isPage)]) }),
            "placesMore": .string(isOpen && all.count > 8 ? "and \(all.count - 8) more" : ""),
        ]) { $1 }
    }

    /// Where the site names what is picked, the most first: those on the panel, by their number there.
    func place(_ index: String) -> SiteThemeUses.Place? {
        guard let pick, let index = Int(index) else { return nil }
        let id: String = switch pick { case .item(let id), .colour(let id), .font(let id): id }
        let all = studio.uses?.places(of: map.changes(with: id).map(\.id)) ?? []
        return all.indices.contains(index) ? all[index].place : nil
    }

    /// The ones that show the most.
    private var most: [SiteThemeMap.Item] {
        let items = map.allItems.filter { $0.kind == .everySite || $0.kind == .own }
        let count = Dictionary(uniqueKeysWithValues: items.map { ($0.id, studio.uses?.count([$0.id]) ?? 0) })
        return Array(items.sorted { (count[$1.id] ?? 0, $0.id) < (count[$0.id] ?? 0, $1.id) }.prefix(5))
    }

    // MARK: - A font

    /// What one of the theme's fonts is on each device, the one it is designed on first, with what can be done about the one shown.
    var font: Row {
        let fonts = studio.fonts, home = fonts.read.home
        let designed: Row = ["home": .string(SiteThemeFonts.title(home)), "designed": .array(CmsThemePlatform.allCases.map { .object(["id": .string($0.rawValue), "label": .string(SiteThemeFonts.title($0)), "isChosen": Self.yes($0 == home)]) })]
        guard let font = studio.font else { return designed.merging(["devices": .array([]), "isFollower": Self.yes(false)]) { $1 } }
        let name = font.name, usual = font.usual, follows = font.follows
        let devices = ([home] + CmsThemePlatform.allCases.filter { $0 != home }).map { platform -> CmsJSON in
            let found = fonts.read.found(name, on: platform), isSeen = studio.platform == platform, isHome = platform == home, symbol = SiteThemeFonts.symbol(platform), family = SiteThemeFonts.family(found, on: platform)
            // One that follows another is changed there, and so is one that names no font where the site is designed.
            let isOwn = isSeen && follows == nil && (isHome || usual != nil), stands = !isHome && [.us, .author, .list].contains(found.by)
            let ours = usual.flatMap { fonts.read.canHave($0, on: platform) && fonts.read.written(name, on: platform)?.names.last.map { CmsThemeFonts.same($0, usual ?? "") } != true ? $0 : CmsThemeFonts.standIn(for: $0)?.family }
            let again = isHome ? (name == CmsThemeFonts.brand ? "" : "Follow \(SiteThemeFonts.title(CmsThemeFonts.brand))") : fonts.read.written(name, on: platform) == nil ? "" : ours.map { "Go Back to \($0)" } ?? "Leave It Out"
            let madeFor = studio.madeFor(name, on: platform)
            return .object([
                "id": .string(platform.rawValue), "title": .string(platform == .ios ? "iPhone, iPad and Mac" : SiteThemeFonts.title(platform)), "sf": .string(symbol.sf), "material": .string(symbol.material),
                "font": .string(found.family ?? ""), "family": .string(family), "why": .string(fonts.why(name, on: platform, madeFor: madeFor)), "whyInk": .string(found.by == .nobody || madeFor != nil ? "warning" : "mutedText"),
                "isSeen": Self.yes(isSeen), "isNotSeen": Self.yes(!isSeen), "ink": .string(isSeen ? "primary" : "mutedText"), "says": .string(isSeen ? "On the phone now" : ""),
                "canChange": Self.yes(isOwn), "change": .string(usual == nil ? "Choose a Font" : "Use Another Font"),
                "canSize": Self.yes(isOwn && stands), "sizeNow": .number((found.size * 100).rounded()), "size": .string(SiteThemeFonts.size(found.size)), "sizeInk": .string(found.size == 1 ? "mutedText" : "text"),
                "canAll": Self.yes(isOwn && stands && fonts.isOnSome(name, on: platform)), "isAll": Self.yes(!found.isForOthers), "all": .string("\(family) for everybody"), "allWhy": .string("Also where a device has \(usual ?? ""), so the site looks the same on all of them."),
                "again": .string(isOwn ? again : ""),
            ])
        }
        return designed.merging(["devices": .array(devices), "isFollower": Self.yes(follows != nil), "follows": .string(follows.map(SiteThemeFonts.title) ?? ""), "followsId": .string(follows.map { "font." + $0 } ?? ""), "homeId": .string(home.rawValue)]) { $1 }
    }

    /// The fonts to choose from, by where they are from.
    func choices(finding words: String) -> [Row] {
        guard let (name, platform) = studio.choosing else { return [] }
        return studio.fonts.shelves(for: name, on: platform, own: studio.ownFonts, finding: words).flatMap { shelf in
            shelf.choices.map { ["key": .string(($0.isName ? "name." : "font.") + $0.id), "section": .string(shelf.title), "font": .string($0.isName ? studio.fonts.usual($0.id) ?? "" : $0.id), "title": .string($0.title),
                                 "note": .string($0.note), "isChosen": Self.yes($0.isChosen), "says": .string($0.isChosen ? "Chosen" : "")] }
        }
    }

    // MARK: - Its changes

    /// "1 Change".
    static func changes(_ count: Int) -> String { count == 1 ? "1 Change" : "\(count) Changes" }

    var foot: Row { ["changes": .string(Self.changes(studio.changes.count)), "height": .number(Self.listHeight)] }

    var changes: [Row] {
        studio.changes.map { change in
            let colours = studio.colours(of: change), places = studio.uses?.count(change.changes) ?? 0, things = change.changes.count
            let reach = things == 0 ? "" : (things == 1 ? "1 thing" : "\(things) things") + (places == 0 ? "" : places == 1 ? ", 1 place" : ", \(places) places")
            return ["id": .string(change.id), "line": .string(change.line), "reach": .string(reach), "from": Self.hex(colours.from), "to": Self.hex(colours.to), "goes": Self.yes(colours.from != nil && colours.to != nil)]
        }
    }
}

private extension String { var cell: CmsJSON { .string(self) } }

extension SiteThemeUses.Place {
    var isPage: Bool { if case .page = self { return true }; return false }
}
#endif
