import Foundation

/// A site's masthead and how its record forms open: the web's
/// `packages/shared-types/src/cmsMasthead.ts`, held to the same table
/// (`cmsMasthead.cases.json`, `CmsMastheadTests`). docs/cms-masthead.md.
///
/// - `theme.mastheads` / `defaultMasthead`: named masthead styles.
/// - a page's `masthead`: a `masthead` block put first, bleeding, pinned behind,
///   what follows cutting in by the style's `overlap`; the page's title moves into it.
/// - `theme.formPresentation` and a form's `presentation`: `sheet` or `page`.
/// - the viewer's choice, kept on the device (`UserDefaults`).
public enum CmsMasthead {
    public static let builtin = "standard"
    public static let pageBlockId = "page_masthead"

    /// Distance from the top of a standard control to the bottom of the inline bar.
    static var backRowInset: CGFloat {
        #if os(iOS)
        if #available(iOS 26, *) { return 54 }
        #endif
        return 44
    }

    /// One style with every value filled.
    public struct Style: Equatable {
        public var name = CmsMasthead.builtin
        /// A palette role, or nil for the brand gradient.
        public var fill: CmsPaletteRole? = .primary
        public var text: CmsPaletteRole = .paper
        public var subtitleOpacity: Double = 0.75
        public var centred = false
        public var titleSize: Double = 28
        public var titleWeight: Double = 700
        public var subtitleSize: Double = 15
        public var height: Double = 96
        public var padding: Double = 20
        public var overlap: Double = 24
        /// `over` (what follows rides over the band) or `under` (it goes under at the cut-in line).
        public var scroll = "over"
        /// With `under`: `rounded` (a card's corners kept at the line) or `straight`.
        public var cut = "rounded"

        public var isGradient: Bool { fill == nil }

        /// Only pushed screens can share the native bar with Back. A choice
        /// page inherits its parent's placement along with the colour and type.
        public var titlePlacement = "band"
        var titleInBar = false
        /// A title next to Back, or a centred metric sharing the row with Back.
        var barTitleLeading = false
        var navigationOverlap: Double = 0
        /// How far the title stands from the top of the screen, whatever the phone's status bar. Nil: under the status bar.
        var contentTop: Double?
        var lightStatusBar = false

        var leadingTitle: Bool { titleInBar && barTitleLeading }

        var sharesNavigationRow: Bool {
            titleInBar ? barTitleLeading : centred && navigationOverlap > 0
        }

        func placingTitle(_ placement: String?) -> Self {
            var copy = self
            copy.titleInBar = placement == "navigationBar"
            return copy
        }
    }

    /// How what follows scrolls: a page's or form's own setting, else the style's.
    static func scrolling(_ style: Style, scroll: String?, cut: String?) -> (under: Bool, rounded: Bool, away: Bool) {
        let s = scroll.flatMap { scrolls.contains($0) ? $0 : nil } ?? style.scroll
        let c = cut == "rounded" || cut == "straight" ? cut! : style.cut
        return (s != "over", c == "rounded", s == "away")
    }
    /// What follows rides over the band, goes under it at the line it is cut at, or that with the band going with the page, all but its row with Back.
    static let scrolls: Set<String> = ["over", "under", "away"]

    static func hasStyle(_ theme: CmsPortalThemeConfig?, _ name: String) -> Bool {
        name == builtin || theme?.mastheads?[name]?.objectValue != nil
    }

    /// The style a name means: the named one (unknown or unset = `defaultMasthead`,
    /// else the built-in), over the built-in's values; a wrong value is ignored.
    public static func style(_ theme: CmsPortalThemeConfig?, named name: String?) -> Style {
        func pick(_ n: String?) -> String? { n.flatMap { !$0.isEmpty && hasStyle(theme, $0) ? $0 : nil } }
        let chosen = pick(name) ?? pick(theme?.defaultMasthead) ?? builtin
        var s = Style()
        s.name = chosen
        guard chosen != builtin, let o = theme?.mastheads?[chosen]?.objectValue else { return s }
        func num(_ key: String, _ lo: Double, _ hi: Double) -> Double? {
            guard let v = o.double(key), v.isFinite, v >= lo, v <= hi else { return nil }
            return v
        }
        if o.string("fill") == "gradient" { s.fill = nil } else if let r = o.string("fill").flatMap(CmsPaletteRole.init(rawValue:)) { s.fill = r }
        if let r = o.string("text").flatMap(CmsPaletteRole.init(rawValue:)) { s.text = r }
        if let v = num("subtitleOpacity", 0, 1) { s.subtitleOpacity = v }
        if let a = o.string("align"), a == "center" || a == "leading" { s.centred = a == "center" }
        if let v = num("titleSize", 8, 200) { s.titleSize = v }
        if let v = num("titleWeight", 100, 900) { s.titleWeight = v }
        if let v = num("subtitleSize", 6, 100) { s.subtitleSize = v }
        if let v = num("height", 0, 600) { s.height = v }
        if let v = num("padding", 0, 100) { s.padding = v }
        if let v = num("overlap", 0, 300) { s.overlap = v }
        if o.string("titlePlacement") == "navigationBar" { s.titlePlacement = "navigationBar" }
        s.barTitleLeading = o.bool("barTitleLeading") == true
        s.lightStatusBar = o.bool("lightStatusBar") == true
        if let v = num("navigationOverlap", 0, 44) { s.navigationOverlap = v }
        s.contentTop = num("contentTop", 0, 200)
        if let v = o.string("scroll"), scrolls.contains(v) { s.scroll = v }
        if let v = o.string("cut"), v == "rounded" || v == "straight" { s.cut = v }
        return s
    }

    /// A list may know a count or summary absent from the detail query.
    /// Never use another record's summary while a different row loads.
    static func headerRow(detail: [String: CmsJSON]?, selection: [String: CmsJSON]?) -> [String: CmsJSON] {
        guard let detail else { return selection ?? [:] }
        guard let selection, let id = detail["id"]?.displayString, !id.isEmpty,
              id == selection["id"]?.displayString else { return detail }
        return selection.merging(detail) { _, current in current }
    }

    /// The row a header is filled in from (`record`): the one that was opened, or else the first of its list.
    @MainActor
    static func headerRow(for record: [String: CmsJSON], runtime: CmsRuntime) -> [String: CmsJSON] {
        let fallback = record.string("fallbackQuery")
        return headerRow(detail: record.string("querySlug").flatMap { runtime.recordRow(for: $0, fallback: fallback) }, selection: fallback.flatMap { runtime.selectedRow($0) })
    }

    /// What the row of its list has a header's `title` or `subtitle` say (`CmsRowWords`). Nil while it has nothing, and then what is
    /// typed shows. The web's `mastheadSays`.
    static func says(_ key: String, in record: [String: CmsJSON], row: [String: CmsJSON]) -> String? {
        let said = row.isEmpty ? "" : CmsRowWords.says(record.words(key), row)
        return said.isEmpty ? nil : said
    }

    /// A page's masthead setting as the block's props, or nil for none.
    public static func pageProps(_ masthead: CmsJSON?, title: String?) -> [String: CmsJSON]? {
        switch masthead {
        case .bool(true)?:
            return ["title": .string(title ?? "")]
        case .string(let name)? where !name.trimmingCharacters(in: .whitespaces).isEmpty:
            return ["style": .string(name.trimmingCharacters(in: .whitespaces)), "title": .string(title ?? "")]
        case .object(let o)?:
            var props: [String: CmsJSON] = ["title": .string(o.string("title") ?? title ?? "")]
            if let s = o.string("style"), !s.isEmpty { props["style"] = .string(s) }
            if let s = o.string("subtitle"), !s.isEmpty { props["subtitle"] = .string(s) }
            if let value = o.string("titlePlacement"), ["band", "navigationBar"].contains(value) {
                props["titlePlacement"] = .string(value)
            }
            for key in ["trailing", "body"] where o.object(key) != nil { props[key] = o[key] }
            // For its words, or for what it holds beside them.
            if let record = o.object("record"), !(record.string("querySlug") ?? "").isEmpty,
               props["trailing"] != nil || props["body"] != nil || ["titleTemplate", "titleColumn", "subtitleTemplate", "subtitleColumn"].contains(where: { !(record.string($0) ?? "").isEmpty }) { props["record"] = .object(record) }
            if case .array(let a)? = o["actions"], !a.isEmpty { props["actions"] = .array(a) }
            if let v = o.string("scroll"), scrolls.contains(v) { props["scroll"] = .string(v) }
            if let v = o.string("cut"), v == "rounded" || v == "straight" { props["cut"] = .string(v) }
            return props
        default:
            return nil
        }
    }

    /// The page's blocks with its masthead put first, where `CmsLevers.firstBlock`
    /// looks: a list's items, or a template's or sidebar's `main` slot (else its first).
    static func withMasthead(_ blocks: CmsPageBlocks?, masthead: CmsJSON?, title: String?, theme: CmsPortalThemeConfig?,
                             pushed: Bool = false) -> CmsPageBlocks? {
        guard let blocks, var props = pageProps(masthead, title: title) else { return blocks }
        // Root pages can hide their navigation bar. Keep their title in the band.
        let style = style(theme, named: props["style"]?.stringValue)
        if !pushed {
            props.removeValue(forKey: "titlePlacement")
        } else if props["titlePlacement"] == nil && style.titlePlacement == "navigationBar" {
            props["titlePlacement"] = .string(style.titlePlacement)
        }
        // over: what scrolls rides over the band, cut at its content's top (pinKeep 0), below
        // the status bar. under: it goes under the band at the cut-in line (pinUnder), as WAC does.
        let how = scrolling(style, scroll: props["scroll"]?.stringValue, cut: props["cut"]?.stringValue)
        var frame: [String: CmsJSON] = ["bleed": .bool(true), "pin": .string("behind")]
        if how.under { frame["pinUnder"] = .string(how.rounded ? "rounded" : "straight") } else { frame["pinKeep"] = .number(0) }
        if how.away { frame["pinAway"] = .bool(true) }
        if style.overlap > 0 { frame["overlap"] = .number(style.overlap) }
        let raw: CmsJSON = .object(["id": .string(pageBlockId), "type": .string("masthead"), "props": .object(props), "frame": .object(frame)])
        guard let data = try? JSONEncoder().encode(raw), let block = try? JSONDecoder().decode(CmsBlock.self, from: data) else { return blocks }
        func place(_ c: CmsPageBlocks) -> CmsPageBlocks? {
            switch c {
            case .list(let items, let frame):
                return items.contains { $0.id == pageBlockId } ? c : .list(items: [block] + items, frame: frame)
            case .canvas(let items, let columns, let rowHeight, let frame):
                return items.contains { $0.id == pageBlockId } ? c : .canvas(items: [block] + items, columns: columns, rowHeight: rowHeight, frame: frame)
            case .carousel(let items, let frame):
                return items.contains { $0.id == pageBlockId } ? c : .carousel(items: [block] + items, frame: frame)
            case .template(let id, var slots, let frame):
                guard let key = slots["main"] != nil ? "main" : slots.keys.sorted().first, let inner = slots[key].flatMap(place) else { return nil }
                slots[key] = inner
                return .template(templateId: id, slots: slots, frame: frame)
            case .sidebar(let variant, var slots, let frame):
                guard let key = slots["main"] != nil ? "main" : slots.keys.sorted().first, let inner = slots[key].flatMap(place) else { return nil }
                slots[key] = inner
                return .sidebar(variant: variant, slots: slots, frame: frame)
            }
        }
        return place(blocks) ?? blocks
    }

    package static func isUnset(_ setting: CmsJSON?) -> Bool {
        setting == nil || setting == .null || setting == .string("")
    }

    static func effectivePageMasthead(_ page: CmsPage, theme: CmsPortalThemeConfig?, isShell: Bool = false) -> CmsJSON? {
        if !isUnset(page.masthead) { return page.masthead }
        guard !isShell, page.hideShell != true else { return nil }
        switch theme?.defaultPageMasthead {
        case .bool(true)?: return .bool(true)
        case .string(let name)?:
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .string(trimmed)
        default: return nil
        }
    }

    /// A page's `scrolledMasthead` as a block to draw over its top once the page is scrolled (`CmsScrolledMasthead`). What only a header
    /// in the page has is left out: buttons of the bar, a title in the bar, and how what follows scrolls.
    static func scrolledBlock(_ page: CmsPage) -> CmsBlock? {
        guard var props = pageProps(page.scrolledMasthead, title: page.title) else { return nil }
        for key in ["actions", "titlePlacement", "scroll", "cut"] { props[key] = nil }
        let raw: CmsJSON = .object(["id": .string("page_masthead_scrolled"), "type": .string("masthead"), "props": .object(props)])
        return (try? JSONEncoder().encode(raw)).flatMap { try? JSONDecoder().decode(CmsBlock.self, from: $0) } // main-thread-ok: a handful of settings, once as the page is made
    }

    /// The page as it is viewed: its masthead put first and its title hidden (the band shows it).
    public static func applied(_ page: CmsPage, theme: CmsPortalThemeConfig?, pushed: Bool = false) -> CmsPage {
        let setting = effectivePageMasthead(page, theme: theme)
        guard pageProps(setting, title: page.title) != nil, page.bodyType == "blocks" else { return page }
        var out = page
        out.blocks = withMasthead(page.blocks, masthead: setting, title: page.title, theme: theme, pushed: pushed)
        out.titleDisplay = "hidden"
        return out
    }

    // MARK: How a record form opens

    public enum Presentation: String, Equatable { case sheet, page }
    /// The viewer's choice; `site` follows each form's and the theme's setting.
    public enum ViewerChoice: String, CaseIterable, Equatable {
        case site, sheet, page
        public var label: String {
            switch self {
            case .site: return "As the site sets"
            case .sheet: return "Sheets"
            case .page: return "Pages"
            }
        }
        public init(stored: String?) { self = ViewerChoice(rawValue: stored ?? "") ?? .site }
    }

    static func viewerChoiceAllowed(_ theme: CmsPortalThemeConfig?) -> Bool {
        theme?.formPresentation?.objectValue?.bool("viewerChoice") == true
    }

    /// The device setting can remain available without adding a switch to every toolbar.
    static func quickFlipAllowed(_ theme: CmsPortalThemeConfig?) -> Bool {
        viewerChoiceAllowed(theme) && theme?.formPresentation?.objectValue?.bool("quickFlip") != false
    }

    /// The viewer's choice when the theme allows one and it isn't `site`; else
    /// the form's own; else the theme's default; else a sheet.
    public static func presentation(form: String?, theme: CmsPortalThemeConfig?, viewer: String?) -> Presentation {
        if viewerChoiceAllowed(theme), let v = viewer.flatMap(Presentation.init(rawValue:)) { return v }
        if let f = form.flatMap(Presentation.init(rawValue:)) { return f }
        if let d = theme?.formPresentation?.objectValue?.string("default").flatMap(Presentation.init(rawValue:)) { return d }
        return .sheet
    }

    /// Where the viewer's choice is kept (the web's localStorage key).
    public static func storageKey(cmsId: String) -> String { "ripul.cms.\(cmsId).formPresentation" }

    static func storedChoice(cmsId: String) -> String? {
        UserDefaults.standard.string(forKey: storageKey(cmsId: cmsId))
    }

    static func setChoice(_ choice: ViewerChoice, cmsId: String) {
        if choice == .site {
            UserDefaults.standard.removeObject(forKey: storageKey(cmsId: cmsId))
        } else {
            UserDefaults.standard.set(choice.rawValue, forKey: storageKey(cmsId: cmsId))
        }
    }

    /// How a form opens for this viewer now.
    @MainActor static func presentation(of form: CmsFormDef?, runtime: CmsRuntime) -> Presentation {
        guard let form else { return .sheet }
        return presentation(form: form.presentation, theme: runtime.themeConfig, viewer: storedChoice(cmsId: runtime.cmsId))
    }

    static func flipLabel(_ current: Presentation) -> String { current == .page ? "Open as sheet" : "Open as page" }
}

/// The Back button of a pushed page (`theme.backButton`): iOS's own, or the arrow the app was built with (`cmsBackArrow`).
extension CmsMasthead {
    enum BackStyle: String {
        case native, arrow

        init(stored: String?) {
            self = stored.flatMap(BackStyle.init(rawValue:)) ?? .native
        }

        static func key(_ cmsId: String) -> String { "ripul.cms.\(cmsId).backButtonStyle" }

        /// The one a pushed page has: what the site says (`theme.backButton`), and somebody's own choice where it leaves them one. A site that
        /// says nothing leaves it to them, and starts with iOS's.
        static func of(_ theme: CmsPortalThemeConfig?, viewer: String?) -> BackStyle {
            guard let site = theme?.backButton?.objectValue else { return BackStyle(stored: viewer) }
            if site.bool("viewerChoice") == true, let own = viewer.flatMap(BackStyle.init(rawValue:)) { return own }
            return BackStyle(stored: site.string("default"))
        }
    }
}
