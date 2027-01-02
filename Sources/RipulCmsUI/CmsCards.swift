import SwiftUI

// MARK: - The `cards` block: model and rules (docs/plans/cms-cards.md §4–§7)
//
// Cards the site wrote and cards per row of a query or view, in one block,
// shown as a stack, a carousel or only the first. Each card is a fixed set of
// parts whose text lines are list-row lines (`{column}` slots in each
// column's format), with variants picked by the row's state, buttons that act
// on the card's row, and closing. Twin of `packages/shared-types/src/cmsCards.ts`;
// nothing here knows paydays or WAC. Decoding is lenient: a bad entry drops itself.

typealias CmsCardLine = CmsListRowLayout.Line

/// A condition on a card's row, or on whether a query has rows.
enum CmsCardCondition: Equatable {
    case column(String, equals: CmsJSON?, oneOf: [CmsJSON]?, empty: Bool?)
    case rows(String, empty: Bool)
    /// `{ entitled, is?, grantedBy? }`: what the person may use, on a site that sells.
    case entitled([String: CmsJSON])

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        if let key = o.string("entitled"), !key.isEmpty {
            self = .entitled(o)
        } else if let column = o.string("column"), !column.isEmpty {
            self = .column(column, equals: o["equals"], oneOf: o["in"]?.arrayValue, empty: o.bool("empty"))
        } else if let query = o.string("rows"), !query.isEmpty {
            self = .rows(query, empty: o.bool("empty") ?? false)
        } else {
            return nil
        }
    }

    /// The column it reads, if any (to wait for a pending source).
    var column: String? {
        if case .column(let c, _, _, _) = self { return c }
        return nil
    }

    /// Values compare as text; `empty` is a missing value, null or blank text.
    /// Several tests on one column must all hold; none means "not empty".
    /// `rows` reads another query: nil while it loads.
    func holds(row: [String: CmsJSON]?, rows: (String) -> [[String: CmsJSON]]?) -> Bool {
        switch self {
        case .rows(let query, let empty):
            return (rows(query) ?? []).isEmpty == empty
        case .entitled(let condition):
            return CmsSubscriptions.holds(condition, row: row, entitlements: { rows(CmsSubscriptions.entitlementsQuery) }) ?? false
        case .column(let column, let equals, let oneOf, let empty):
            let value = row.flatMap { CmsColumnPresentation.field($0, column) }
            let text = CmsCards.text(value)
            var tested = false
            if let empty {
                tested = true
                if empty != text.isEmpty { return false }
            }
            if let equals {
                tested = true
                if text != CmsCards.text(equals) { return false }
            }
            if let oneOf {
                tested = true
                if !oneOf.contains(where: { CmsCards.text($0) == text }) { return false }
            }
            return tested || !text.isEmpty
        }
    }
}

/// `upload: { mutation, inputs?, title?, accept?, check? }`: files a person chooses, each sent to a mutation as its `file`.
package struct CmsCardUpload: Equatable {
    let mutation: String
    let inputs: [String: CmsJSON]
    let title: String?
    /// File extensions: one file of these kinds. None for photos, a picture from the camera and PDFs.
    let accept: [String]
    let check: Check?

    /// Another mutation reads the file first, and what it answers is asked before the file goes on: "12 shifts found. Add
    /// them?" Its words take slots from that answer, and from the card's row.
    struct Check: Equatable {
        let mutation, message: String
        let title, label: String?
    }

    init(_ mutation: String, _ o: [String: CmsJSON]) {
        self.mutation = mutation
        inputs = o.object("inputs") ?? [:]
        title = o.string("title")
        accept = (o["accept"]?.arrayValue ?? []).compactMap { $0.stringValue?.lowercased() }.filter { !$0.isEmpty }
        check = o.object("check").flatMap { c in
            guard let mutation = c.string("mutation"), !mutation.isEmpty, let message = c.string("message"), !message.isEmpty else { return nil }
            return Check(mutation: mutation, message: message, title: c.string("title"), label: c.string("label"))
        }
    }
}

/// `tell: { run, inputs? }` beside an `open`: a mutation for a server that wants to know (a message was read, an offer looked
/// at). The opening never waits for it and nothing is said of it, done or failed. What it changes is read again.
package struct CmsTell: Equatable {
    let mutation: String
    let inputs: [String: CmsJSON]

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let run = o.string("run")?.trimmingCharacters(in: .whitespaces), !run.isEmpty else { return nil }
        mutation = run
        inputs = o.object("inputs") ?? [:]
    }
}

/// What a card or button does.
package enum CmsCardAction: Equatable {
    /// `open: { page, params?, query? }`. The row, with the params over it, becomes the selection of `query`
    /// (a page opened from another list than its own), else of the query the row came from. `choose` picks in that page's own lists,
    /// by each list's slug, as an address that opens it can: `{ jobs: "{job}", period: "{from}..{to}" }`.
    case openPage(String, params: [String: CmsJSON], query: String? = nil, choose: [String: CmsJSON] = [:])
    case openURL(String, inApp: Bool = false, copy: String? = nil, copyMessage: String? = nil)
    case openCopy(String, message: String? = nil)
    /// `open: { share: { title, text, url } }`: the system's share sheet.
    case openShare(CmsShare)
    case openModal(String)
    case openTab(String)
    /// `open: { sidebar: 'left' | 'right' }`: the page's side drawer.
    case openSidebar(String)
    /// `open: { permission: 'notifications' }`: the phone asks for it, or its Settings open once it has been asked.
    case openPermission(CmsPermissionChannel)
    /// `open: { form: { mutationSlug, values, deleteMutationSlug, load } }`:
    /// the record form, filled from the card's row.
    case openForm(CmsRowFormSpec)
    /// `open: { host: name, params?, confirm? }`: something only the app does (sign out, navigate host tab), from
    /// `CmsRuntime.hostActions` / `onHostAction`, after the question when it has one.
    case openHost(String, params: [String: CmsJSON] = [:], asks: CmsHostQuestion? = nil)
    /// `open: { web: address, title }`: a web page inside the app (CmsWebPage).
    case openWeb(String, title: String?)
    /// `open: { file: address, title }`: a photo or a PDF in the phone's own viewer (CmsFilePage).
    case openFile(String, title: String?)
    /// `upload: { mutation, inputs?, title? }`: photos and PDFs the person chooses, each kept by the mutation (CmsFileUpload).
    case upload(CmsCardUpload)
    case run(String, inputs: [String: CmsJSON], pending: String?)
    case show(String)
    case close
    /// `{ flip: true }`: a list's card shows its other side (`row.flip`), and its first again.
    case flip
    /// `{ onboarding: { action: 'complete' | 'reset', page?, tab? } }`: finish or replay the site's first-run onboarding.
    case onboarding(CmsOnboardingAction)
    /// `{ store: 'purchase', plan }` and the like: the app's store, for a site that sells (`portalConfig.subscriptions`).
    case store(CmsStoreAction)
    /// `needs` on any of the others: only for somebody entitled. The paywall opens for anybody else.
    indirect case gated(CmsNeed, CmsCardAction)
    /// `tell` beside an `open`: the site's server hears of it as it opens (CmsTell).
    indirect case telling(CmsTell, CmsCardAction)

    /// What it does, past what it needs and what it tells.
    var inner: CmsCardAction {
        switch self {
        case .gated(_, let action), .telling(_, let action): return action.inner
        default: return self
        }
    }

    /// The mutation it runs.
    var mutation: String? {
        if case .run(let slug, _, _) = inner { return slug }
        return nil
    }

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        if let need = CmsNeed(o["needs"]) {
            guard let action = CmsCardAction(.object(o.filter { $0.key != "needs" })) else { return nil }
            self = .gated(need, action)
        } else if o["open"] != nil, let tell = CmsTell(o["tell"]) {
            guard let action = CmsCardAction(.object(o.filter { $0.key != "tell" })) else { return nil }
            self = .telling(tell, action)
        } else if let store = CmsStoreAction(o) {
            self = .store(store)
        } else if let open = o.object("open") {
            if let page = open.string("page") {
                self = .openPage(page, params: open.object("params") ?? [:], query: open.string("query").flatMap { $0.isEmpty ? nil : $0 }, choose: open.object("choose") ?? [:])
            }
            else if let url = open.string("url") {
                self = .openURL(url, inApp: open.bool("inApp") == true, copy: open.string("copy"), copyMessage: open.string("copyMessage"))
            }
            else if let copy = open.string("copy"), !copy.isEmpty { self = .openCopy(copy, message: open.string("message")) }
            else if let share = CmsShare(open["share"]) { self = .openShare(share) }
            else if let modal = open.string("modal"), !modal.isEmpty { self = .openModal(modal) }
            else if let tab = open.string("tab") { self = .openTab(tab) }
            else if let edge = open.string("sidebar") { self = .openSidebar(edge == "right" ? "right" : "left") }
            else if let channel = open.string("permission").flatMap(CmsPermissionChannel.init(rawValue:)) { self = .openPermission(channel) }
            else if let form = CmsRowFormSpec(open["form"]) { self = .openForm(form) }
            else if let host = open.string("host"), !host.isEmpty { self = .openHost(host, params: open.object("params") ?? [:], asks: CmsHostQuestion(open["confirm"])) }
            else if let web = open.string("web"), !web.isEmpty { self = .openWeb(web, title: open.string("title")) }
            else if let file = open.string("file"), !file.isEmpty { self = .openFile(file, title: open.string("title")) }
            else { return nil }
        } else if let upload = o.object("upload") {
            guard let mutation = upload.string("mutation"), !mutation.isEmpty else { return nil }
            self = .upload(CmsCardUpload(mutation, upload))
        } else if let run = o.string("run"), !run.isEmpty {
            self = .run(run, inputs: o.object("inputs") ?? [:], pending: o.string("pending"))
        } else if let show = o.string("show"), !show.isEmpty {
            self = .show(show)
        } else if o.bool("close") == true {
            self = .close
        } else if o.bool("flip") == true {
            self = .flip
        } else if let onboarding = CmsOnboardingAction(o["onboarding"]) {
            self = .onboarding(onboarding)
        } else {
            return nil
        }
    }

    /// A menu row's or an action button's own fields (`actionType`, `targetPageSlug`…) as a card action.
    init?(menuRow o: [String: CmsJSON]) {
        if let need = CmsNeed(o["needs"]) {
            guard let action = CmsCardAction(menuRow: o.filter { $0.key != "needs" }) else { return nil }
            self = .gated(need, action)
        } else if let form = CmsRowFormSpec(o["form"]) {
            self = .openForm(form)
        } else {
            switch o.string("actionType") ?? "mutation" {
            case "navigatePage": if let page = o.string("targetPageSlug") { self = .openPage(page, params: [:]) } else { return nil }
            case "openUrl": if let url = o.string("url") { self = .openURL(url) } else { return nil }
            case "completeOnboarding": self = .onboarding(.complete(page: o.string("targetPageSlug"), tab: nil))
            case "resetOnboarding": self = .onboarding(.reset)
            case "mutation": if let slug = o.string("mutationSlug") { self = .run(slug, inputs: [:], pending: nil) } else { return nil }
            default: return nil
            }
        }
    }

    static func modalOpenKey(_ blockSlug: String) -> String {
        blockSlug.isEmpty ? "" : "modal:\(blockSlug)"
    }
}

/// `open: { host, confirm: { title?, message, label? } }`: asked before the app does it, as signing out should be.
package struct CmsHostQuestion: Equatable {
    var title: String?
    var message: String
    /// The button that goes ahead; the action's own label without one.
    var label: String?

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let message = o.string("message"), !message.isEmpty else { return nil }
        self.message = message
        title = o.string("title").flatMap { $0.isEmpty ? nil : $0 }
        label = o.string("label").flatMap { $0.isEmpty ? nil : $0 }
    }
}

struct CmsCardButton: Equatable {
    var action: CmsCardAction
    var label: String
    var icon: String?
    /// A picture (an address) in place of the icon, drawn as a glyph in the button's colour.
    var image: String?
    /// `filled` | `outlined` | `tinted` | `plain`.
    var look: String
    /// Optional token or CSS colour override for the button's fill or outline border.
    var color: String?
    /// Optional token or CSS colour override for the button's label text.
    var textColor: String?
    /// It stands only where this holds, as a card or one of its looks does (SDK 0.10.34).
    var when: CmsCardCondition?

    init?(_ json: CmsJSON) {
        guard let o = json.objectValue, let action = CmsCardAction(json), let label = o.string("label") else { return nil }
        self.action = action
        self.label = label
        icon = o.string("icon")
        image = o.string("image")
        look = o.string("look").flatMap { ["filled", "outlined", "tinted", "plain", "icon"].contains($0) ? $0 : nil } ?? "filled"
        color = o.string("color")
        textColor = o.string("textColor")
        when = CmsCardCondition(o["when"])
    }
}

extension CmsCardAction {
    /// Whether this can be done here: a host action only when the app handles its name (or registers a catch-all handler), a permission only when it is
    /// built to ask for it.
    func available(hostActions: Set<String>, hasCatchAll: Bool = false) -> Bool {
        if case .openHost(let name, _, _) = inner { return hasCatchAll || hostActions.contains(name) }
        if case .openPermission(let channel) = inner { return channel.isBuilt }
        return true
    }
}

/// A trailing action (`accessory`). The round button shows a picture, initials
/// or a symbol. Opt into a text button with the card's button style on iOS.
struct CmsCardAccessory: Equatable {
    var action: CmsCardAction
    var label: String
    var initials: String?
    var image: String?
    var symbol: String?
    var size: CGFloat
    var textLook: String?

    static let defaultSize: CGFloat = 40

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let action = CmsCardAction(json), let label = o.string("label"), !label.isEmpty else { return nil }
        self.action = action
        self.label = label
        initials = o.string("initials")
        image = o.string("image")
        symbol = o.string("symbol")
        size = Self.size(o["size"])
        textLook = o.string("look").flatMap { ["filled", "outlined", "tinted", "plain"].contains($0) ? $0 : nil }
    }

    /// The size, kept to 24–64 (default 40).
    static func size(_ json: CmsJSON?) -> CGFloat {
        guard case .number(let n)? = json, n.isFinite else { return defaultSize }
        return CGFloat(min(64, max(24, n.rounded(.toNearestOrAwayFromZero))))
    }

    /// The first letter or digit of the first and last words, upper-cased.
    static func initials(_ name: String?) -> String {
        let words = (name ?? "").split(whereSeparator: { $0.isWhitespace }).compactMap { word in
            word.first { $0.isLetter || $0.isNumber }
        }
        guard let first = words.first else { return "" }
        let picked = words.count == 1 ? [first] : [first, words[words.count - 1]]
        return String(picked).uppercased()
    }
}

enum CmsCardMedia: Equatable {
    case badge(iconColumn: String, colorColumn: String?)
    case symbol(String)
    /// A column's picture: its value as an address, or through an image chain.
    case image(String, chain: [CmsCalendarDecorations.ImageEntry])
    /// `{ image, template: true }`: a picture drawn as a glyph in the style's media tint.
    case glyph(String)
    case date(String)

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        if let s = o.string("symbol") { self = .symbol(s) }
        else if let c = o.string("iconColumn"), !c.isEmpty { self = .badge(iconColumn: c, colorColumn: o.string("colorColumn")) }
        else if let c = o.string("image"), o.bool("template") == true { self = .glyph(c) }
        else if let c = o.string("image") { self = .image(c, chain: CmsCalendarDecorations.imageChain(o["chain"])) }
        else if let d = o.string("date") { self = .date(d) }
        else { return nil }
    }
}

enum CmsCardClose: Equatable {
    case device
    case run(String, inputs: [String: CmsJSON])

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        if o.string("remember") == "device" { self = .device }
        else if let run = o.string("run"), !run.isEmpty { self = .run(run, inputs: o.object("inputs") ?? [:]) }
        else { return nil }
    }
}

/// A card's parts. Every part is optional; in a variant, a part it sets
/// replaces the card's and one it leaves out keeps the card's.
struct CmsCardParts: Equatable {
    var tone: String?
    var media: CmsCardMedia?
    var mediaPlacement: String?
    var eyebrow: CmsCardLine?
    var title: CmsCardLine?
    var body: CmsCardLine?
    var value: CmsCardLine?
    var figures: [Figure]?
    var lines: [CmsCardLine]?
    var chip: String?
    var buttons: [CmsCardButton]?
    /// Opt into full-width rows below a card. Unspecified variants inherit the base layout.
    enum ButtonLayout: String { case inline, rows, equal }
    var buttonLayout: ButtonLayout?
    var tap: CmsCardAction?
    var close: CmsCardClose?
    /// Swipe actions (CmsSwipe): resolved against the card's row when drawn.
    var swipe: CmsJSON?
    var accessory: CmsCardAccessory?
    /// A primitives tree (CmsPrimitives) drawn in place of the interior parts.
    var layout: CmsJSON?

    /// The title and description can share one button only when the card
    /// has no other controls, swipe actions or drillable figures.
    var hasSingleTextAction: Bool {
        tap != nil && title != nil && body != nil && layout == nil && close == nil
            && swipe == nil && accessory == nil && figures == nil && (buttons ?? []).isEmpty
    }

    /// One line of words: a picture or button beside it is centred on it, as on the web. Beside several it is level with the first.
    var isOneLine: Bool {
        layout == nil && figures == nil && chip == nil
            && [eyebrow, title, body, value].compactMap { $0 }.count + (lines ?? []).count <= 1
    }

    /// Its tap is all there is to press in what it says (its `buttons` stand apart): VoiceOver reads that whole, as one.
    var saysOneThing: Bool {
        tap != nil && close == nil && accessory == nil && figures == nil && !(layout.map(CmsPrimitives.hasControls) ?? false)
    }

    struct Figure: Equatable {
        var label: String
        var value: CmsCardLine
        var breakdownColumn: String?
        /// A marker for each of its lines, as a calendar's heading has (`titleMarkers`): `{ column, keyColumn, iconColumn, colorColumn, image }`.
        var breakdownMarkers: CmsJSON?
        var periodParameter: String?
    }

    static let maxFigures = 4, maxLines = 3, maxButtons = 3
    /// Icon-only buttons (a row of social links) count apart from the others, up to six (the web's `cardButtonsShown`).
    static let maxIconButtons = 6

    static func buttonsShown(_ all: [CmsCardButton]) -> [CmsCardButton] {
        var labelled = 0, icons = 0
        return all.filter { b in
            if b.look == "icon" { icons += 1; return icons <= maxIconButtons }
            labelled += 1
            return labelled <= maxButtons
        }
    }

    init() {}

    init(_ o: [String: CmsJSON]) {
        tone = o.string("tone")
        media = CmsCardMedia(o["media"])
        mediaPlacement = o.string("mediaPlacement")
        eyebrow = CmsListRowLayout.line(o["eyebrow"])
        title = CmsListRowLayout.line(o["title"])
        body = CmsListRowLayout.line(o["body"])
        value = CmsListRowLayout.line(o["value"])
        figures = o["figures"]?.arrayValue.map { list in
            Array(list.compactMap { f -> Figure? in
                guard let fo = f.objectValue, let value = CmsListRowLayout.line(fo["value"]) else { return nil }
                return Figure(label: fo.string("label") ?? "", value: value,
                              breakdownColumn: fo.string("breakdownColumn"),
                              breakdownMarkers: fo["breakdownMarkers"],
                              periodParameter: fo.string("periodParameter"))
            }.prefix(Self.maxFigures))
        }
        lines = o["lines"]?.arrayValue.map { Array($0.compactMap(CmsListRowLayout.line).prefix(Self.maxLines)) }
        chip = o.string("chip").flatMap { $0.isEmpty ? nil : $0 }
        buttons = o["buttons"]?.arrayValue.map { $0.compactMap(CmsCardButton.init) }
        buttonLayout = o.string("buttonLayout").flatMap(ButtonLayout.init(rawValue:))
        tap = CmsCardAction(o["tap"])
        close = CmsCardClose(o["close"])
        swipe = o["swipe"].flatMap { $0.objectValue == nil ? nil : $0 }
        accessory = CmsCardAccessory(o["accessory"])
        layout = o["layout"].flatMap { $0.objectValue == nil ? nil : $0 }
    }

    /// `self` with every part `over` sets.
    func applying(_ over: CmsCardParts) -> CmsCardParts {
        var out = self
        out.tone = over.tone ?? tone
        out.media = over.media ?? media
        out.mediaPlacement = over.mediaPlacement ?? mediaPlacement
        out.eyebrow = over.eyebrow ?? eyebrow
        out.title = over.title ?? title
        out.body = over.body ?? body
        out.value = over.value ?? value
        out.figures = over.figures ?? figures
        out.lines = over.lines ?? lines
        out.chip = over.chip ?? chip
        out.buttons = over.buttons ?? buttons
        out.buttonLayout = over.buttonLayout ?? buttonLayout
        out.tap = over.tap ?? tap
        out.close = over.close ?? close
        out.swipe = over.swipe ?? swipe
        out.accessory = over.accessory ?? accessory
        out.layout = over.layout ?? layout
        return out
    }

    /// Every line of text the card draws, for slots and their sources.
    var allLines: [CmsCardLine] {
        [eyebrow, title, body, value].compactMap { $0 } + (figures ?? []).map(\.value) + (lines ?? [])
    }
}

struct CmsCardVariant: Equatable {
    var name: String
    var when: CmsCardCondition?
    var parts: CmsCardParts
}

struct CmsCard: Equatable {
    var id: String?
    var query: String?
    var when: CmsCardCondition?
    var from: String?
    var until: String?
    var parts: CmsCardParts
    var variants: [CmsCardVariant]

    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue else { return nil }
        id = o.string("id").flatMap { $0.isEmpty ? nil : $0 }
        query = o.string("query").flatMap { $0.isEmpty ? nil : $0 }
        when = CmsCardCondition(o["when"])
        from = o.string("from")
        until = o.string("until")
        parts = CmsCardParts(o)
        variants = (o["variants"]?.arrayValue ?? []).compactMap { v in
            guard let vo = v.objectValue, let name = vo.string("name"), !name.isEmpty else { return nil }
            return CmsCardVariant(name: name, when: CmsCardCondition(vo["when"]), parts: CmsCardParts(vo))
        }
    }

    /// The parts drawn: a requested variant (`show`), else the first whose
    /// `when` holds, else the card's own. A variant without `when` shows
    /// only on request.
    func resolvedParts(row: [String: CmsJSON]?, requested: String?, rows: (String) -> [[String: CmsJSON]]?) -> (parts: CmsCardParts, variant: String?) {
        /// Of the buttons whose own `when` holds, or that have none, as many as a card has room for.
        func with(_ parts: CmsCardParts, _ variant: String?) -> (parts: CmsCardParts, variant: String?) {
            var parts = parts
            parts.buttons = parts.buttons.map { CmsCardParts.buttonsShown($0.filter { $0.when?.holds(row: row, rows: rows) ?? true }) }
            return (parts, variant)
        }
        if let requested, let v = variants.first(where: { $0.name == requested }) {
            return with(parts.applying(v.parts), v.name)
        }
        // Its usual look is wanted (`usualLook`), whatever else would hold.
        if requested == Self.usualLook { return with(parts, nil) }
        for v in variants {
            guard let when = v.when else { continue }
            if when.holds(row: row, rows: rows) { return with(parts.applying(v.parts), v.name) }
        }
        return with(parts, nil)
    }

    /// Asks for a card as it is without any of its looks. No look has this for a name.
    static let usualLook = ""

    /// Today within `from` and `until` (yyyy-MM-dd, inclusive, the viewer's calendar).
    func inWindow(today: Date = Date(), calendar: Calendar = CmsCalendar.current) -> Bool {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: today)
        if let from, !from.isEmpty, day < from { return false }
        if let until, !until.isEmpty, day > until { return false }
        return true
    }

    /// Every column the card might read for its `when`, its variants' and their buttons'.
    var conditionColumns: [String] {
        let buttons = ([parts] + variants.map(\.parts)).flatMap { $0.buttons ?? [] }
        return ([when] + variants.map(\.when) + buttons.map(\.when)).compactMap { $0?.column }
    }
}

struct CmsCardsRows: Equatable {
    var query: String
    /// Optional array-of-objects column on each row of `query` to expand into cards.
    var fromColumn: String?
    var key: String
    var card: CmsCard?
    var cardsBy: (column: String, cards: [String: CmsCard])?
    var columns: [CmsJSON]?
    var group: Group?
    var max: Int?

    struct Group: Equatable {
        var by: String?
        /// `carousel` | `stack` | `first`.
        var display: String
        var header: CmsCardLine?
        /// Optional per-group carousel overrides (merged over the block's `carousel`).
        var carousel: [String: CmsJSON]?
    }

    static func == (a: CmsCardsRows, b: CmsCardsRows) -> Bool {
        a.query == b.query && a.fromColumn == b.fromColumn && a.key == b.key && a.card == b.card
            && a.cardsBy?.column == b.cardsBy?.column && a.cardsBy?.cards == b.cardsBy?.cards
            && a.columns == b.columns && a.group == b.group && a.max == b.max
    }

    /// A rows item has `card` or `cardsBy`, never both.
    init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let query = o.string("query"), !query.isEmpty,
              let key = o.string("key"), !key.isEmpty else { return nil }
        self.query = query
        self.fromColumn = o.string("fromColumn").flatMap { $0.isEmpty ? nil : $0 }
        self.key = key
        card = CmsCard(o["card"])
        if let by = o.object("cardsBy"), let column = by.string("column") {
            var cards: [String: CmsCard] = [:]
            for (value, raw) in by.object("cards") ?? [:] { cards[value] = CmsCard(raw) }
            cardsBy = (column, cards)
        }
        guard (card == nil) != (cardsBy == nil) else { return nil }
        columns = o["columns"]?.arrayValue
        if let g = o.object("group") {
            group = Group(by: g.string("by").flatMap { $0.isEmpty ? nil : $0 },
                          display: g.string("display").flatMap { ["carousel", "stack", "first"].contains($0) ? $0 : nil } ?? "carousel",
                          header: CmsListRowLayout.line(g["header"]),
                          carousel: g.object("carousel"))
        }
        max = o.double("max").map { Int($0) }
    }

    /// The template a row draws with: the one card, or the one its kind names.
    func template(for row: [String: CmsJSON]) -> CmsCard? {
        if let card { return card }
        guard let by = cardsBy else { return nil }
        return by.cards[CmsCards.text(CmsColumnPresentation.field(row, by.column))]
    }
}

enum CmsCardsItem: Equatable {
    case card(CmsCard)
    case rows(CmsCardsRows)

    init?(_ json: CmsJSON) {
        guard let o = json.objectValue else { return nil }
        if let card = CmsCard(o["card"]) {
            guard card.id != nil else { return nil } // a written card needs its id
            self = .card(card)
        } else if let rows = CmsCardsRows(o["rows"]) {
            self = .rows(rows)
        } else {
            return nil
        }
    }
}

/// The block's props.
struct CmsCardsProps: Equatable {
    var items: [CmsCardsItem]
    /// `stack` | `carousel` | `first`.
    var display: String
    var carousel: Carousel
    var cardStyle: String?

    struct Carousel: Equatable {
        /// `dots` | `count` | `both` | `none`.
        var indicator: String = "both"
        /// Dots of six points close under the cards' words (`dots: "small"`), in place of the system's.
        var hasSmallDots: Bool = false
        /// `card` | `tallest`.
        var height: String = "card"
        var peek: CGFloat = 0
        var autoplayMs: Int?
        var loop: Bool = false
        /// Render pages inside one shared card surface with the indicator tucked inside the bottom.
        var sharedSurface: Bool = false
        /// Smoothly animate height expansion and contraction when swiping between cards of different heights (on by default).
        var animateHeight: Bool = true
        /// Optional column whose first truthy row picks the carousel's starting slide.
        var initialColumn: String? = nil
        /// Stop strictly one card per flick regardless of swipe velocity (default false: fast flicks can travel across cards).
        var stopPerCard: Bool = false
        /// The card on show in the middle, with those beside it at both sides. Not with a `peek`.
        var centered: Centered?

        init(indicator: String = "both", height: String = "card", peek: CGFloat = 0,
             autoplayMs: Int? = nil, loop: Bool = false, sharedSurface: Bool = false,
             animateHeight: Bool = true, initialColumn: String? = nil, stopPerCard: Bool = false) {
            self.indicator = indicator
            self.height = height
            self.peek = peek
            self.autoplayMs = autoplayMs
            self.loop = loop
            self.sharedSurface = sharedSurface
            self.animateHeight = animateHeight
            self.initialColumn = initialColumn
            self.stopPerCard = stopPerCard
        }

        init(_ o: [String: CmsJSON], fallback: Carousel = Carousel()) {
            indicator = o.string("indicator").flatMap { ["dots", "count", "both", "none"].contains($0) ? $0 : nil } ?? fallback.indicator
            hasSmallDots = o.string("dots").map { $0 == "small" } ?? fallback.hasSmallDots
            height = o.string("height").flatMap { ["card", "tallest"].contains($0) ? $0 : nil } ?? fallback.height
            peek = o.double("peek").map { CGFloat($0) } ?? fallback.peek
            autoplayMs = o.double("autoplayMs").map { Int($0) } ?? fallback.autoplayMs
            loop = o.bool("loop") ?? fallback.loop
            sharedSurface = o.bool("sharedSurface")
                ?? o.string("indicatorPlacement").map { $0 == "inside" }
                ?? fallback.sharedSurface
            animateHeight = o.bool("animateHeight") ?? fallback.animateHeight
            initialColumn = o.string("initialColumn").flatMap { $0.isEmpty ? nil : $0 } ?? fallback.initialColumn
            stopPerCard = o.bool("stopPerCard") ?? fallback.stopPerCard
            centered = o.object("centered").map { Centered($0) } ?? fallback.centered
            if peek > 0 { centered = nil }
        }

        /// Returns the ID of the first card whose row has a truthy value for `column`, or nil.
        static func initialCardID(in cards: [CmsCardInstance], column: String?) -> String? {
            guard let column, !column.isEmpty else { return nil }
            for card in cards {
                guard let row = card.row, let raw = CmsColumnPresentation.field(row, column) else { continue }
                switch raw {
                case .bool(true): return card.id
                case .number(let n) where n != 0: return card.id
                case .string(let s):
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !t.isEmpty && t != "false" && t != "0" { return card.id }
                default: continue
                }
            }
            return nil
        }
    }

    init(_ props: [String: CmsJSON]) {
        items = (props["items"]?.arrayValue ?? []).compactMap(CmsCardsItem.init)
        display = props.string("display").flatMap { ["stack", "carousel", "first"].contains($0) ? $0 : nil } ?? "stack"
        carousel = Carousel(props.object("carousel") ?? [:])
        cardStyle = props.string("cardStyle")
    }
}

// MARK: - Arranging a block's cards

/// One card to draw: its template, the row it reads (if any), and where that row came from.
struct CmsCardInstance: Identifiable, Equatable {
    /// The card's key, unique in the block (the web's): `card:<id>` for a
    /// written card, `row:<item index>:<row key>` for a row's card.
    var id: String
    /// What closing remembers: the written card's id, or the row's key as text.
    var closeKey: String
    var card: CmsCard
    var row: [String: CmsJSON]?
    /// The query or view the row is from.
    var source: String?
    var rowKey: String?
    /// The rows item's column definitions.
    var columns: [CmsJSON]?
    /// A written card whose `query` is still loading: it holds its place, the
    /// query's slots drawn as placeholders.
    var queryWaiting = false
    /// A written card whose `query` failed: "Couldn't load this" with Try again.
    var queryFailed: String?
}

/// One place in the block: a card, a group of cards with an optional
/// header, or a query still loading (held as a loading card by `first`).
enum CmsCardsPlace: Identifiable, Equatable {
    case card(CmsCardInstance)
    case group(id: String, header: String?, display: String, cards: [CmsCardInstance], carousel: [String: CmsJSON]? = nil)
    case loading(id: String, template: CmsCardInstance? = nil)

    var id: String {
        switch self {
        case .card(let c): return c.id
        case .group(let id, _, _, _, _): return id
        case .loading(let id, _): return id
        }
    }

    var cards: [CmsCardInstance] {
        switch self {
        case .card(let c): return [c]
        case .group(_, _, _, let cards, _): return cards
        case .loading: return []
        }
    }
}

enum CmsCards {
    /// How a slot's column draws, by the card's own `columns` and the slot's own format.
    static func presentation(_ slot: String, columns: [CmsJSON]?) -> CmsColumnPresentation {
        let (column, format) = splitSlot(slot)
        var json = (columns ?? []).compactMap(\.objectValue).first {
            $0.string("key") == column || $0.string("valueFrom") == column
        } ?? [:]
        if json["valueFrom"] == nil { json["valueFrom"] = .string(column) }
        if let format { json["format"] = .string(format) }
        return CmsColumnPresentation(key: column, json: json)
    }

    /// Which of the block's `items`, as the site wrote them, a drawn card is from.
    static func item(of card: CmsCardInstance, look: String?, in raw: [CmsJSON]) -> CmsBlockItem? {
        let parts = card.id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1 else { return nil }
        if parts[0] == "card" {
            let own = parts.dropFirst().joined(separator: ":")
            return raw.firstIndex { $0.objectValue?.object("card")?.string("id") == own }.map { CmsBlockItem(index: $0, look: look) }
        }
        // A row's card counts only the items that could be read (`CmsCardsProps`).
        guard parts[0] == "row" || parts[0] == "loading", let place = Int(parts[1]),
              let index = raw.indices.filter({ CmsCardsItem(raw[$0]) != nil }).dropFirst(place).first else { return nil }
        let column = raw[index].objectValue?.object("rows")?.object("cardsBy")?.string("column")
        return CmsBlockItem(index: index, kind: column.flatMap { by in card.row.map { text(CmsColumnPresentation.field($0, by)) } }, look: look)
    }

    /// Stands in for a slot still waiting on its query while a line is filled.
    static let waitingMark = "\u{E000}"

    /// While a written card's query loads: the row to fill a line from, the
    /// query's slots holding `waitingMark`, so the line's own words and
    /// built-in slots fill around them. nil when no slot waits.
    static func waitingRow(for text: String, row: [String: CmsJSON]?) -> [String: CmsJSON]? {
        let waiting = CmsListRowLayout.slots(text).filter(slotWaitsOnQuery)
        guard !waiting.isEmpty else { return nil }
        var out = row ?? [:]
        for slot in waiting { out[splitSlot(slot).column] = .string(waitingMark) }
        return out
    }

    /// A filled line cut at each `waitingMark`: (words, false) and ("", true)
    /// for each placeholder, in order.
    static func waitingSegments(_ filled: String) -> [(text: String, placeholder: Bool)] {
        var out: [(text: String, placeholder: Bool)] = []
        let parts = filled.components(separatedBy: waitingMark)
        for (i, part) in parts.enumerated() {
            if !part.isEmpty { out.append((part, false)) }
            if i < parts.count - 1 { out.append(("", true)) }
        }
        return out
    }

    /// While a written card's query loads: whether a slot reads the query's
    /// row (not a built-in like `{today}`, nor an `@query.column` token).
    static func slotWaitsOnQuery(_ slot: String) -> Bool {
        CmsSlots.waitsOnQuery(slot)
    }

    /// A value as text, for comparing: numbers without a trailing `.0`, empty for none.
    static func text(_ value: CmsJSON?) -> String {
        guard let value, value != .null else { return "" }
        return value.displayString.trimmingCharacters(in: .whitespaces)
    }

    /// The block's places, in its items' order. `rows(query)` gives a query's
    /// or view's rows when loaded; `visible` says whether a card shows (its
    /// `when`, dates and closing). A group whose cards are all hidden doesn't
    /// show, header included.
    /// `loading(query)` says a query is still loading (not failed): a rows
    /// item holds its place as `.loading` (drawn by `first` as a loading
    /// card); a written card holds it as itself, `queryWaiting`, and with
    /// `failure(query)` as itself, `queryFailed`.
    /// `held` is the item that is being changed, by its place, and the kind of row its design is for: it has a card whatever
    /// its conditions and its rows say.
    static func places(items: [CmsCardsItem], held: (place: Int, kind: String?)? = nil, rows: (String) -> [[String: CmsJSON]]?,
                       loading: (String) -> Bool = { _ in false },
                       failure: (String) -> String? = { _ in nil },
                       visible: (CmsCardInstance) -> Bool,
                       header: (CmsCardsRows, _ value: String, _ rows: [[String: CmsJSON]]) -> String?) -> [CmsCardsPlace] {
        var out: [CmsCardsPlace] = []
        for (index, item) in items.enumerated() {
            switch item {
            case .card(let card):
                let id = card.id ?? ""
                var instance = CmsCardInstance(id: "card:\(id)", closeKey: id, card: card)
                if let query = card.query {
                    // A written card reading a query: its first row fills the slots;
                    // no rows, no card.
                    instance.source = query
                    if let all = rows(query) {
                        guard let first = all.first ?? (held?.place == index ? [:] : nil) else { continue }
                        instance.row = first
                    } else if loading(query) {
                        instance.queryWaiting = true
                    } else if let message = failure(query) {
                        instance.queryFailed = message
                    } else {
                        continue
                    }
                }
                if held?.place == index || visible(instance) { out.append(.card(instance)) }
            case .rows(let spec):
                guard let all = rows(spec.query) else {
                    if loading(spec.query) {
                        let template: CmsCardInstance? = {
                            guard let card = spec.card, card.when?.column == nil else { return nil }
                            let hasChrome = card.parts.layout != nil || card.parts.title != nil || card.parts.body != nil
                                || card.parts.eyebrow != nil || card.parts.media != nil || !(card.parts.lines ?? []).isEmpty
                            guard hasChrome else { return nil }
                            var inst = CmsCardInstance(id: "loading:\(index)", closeKey: "", card: card, row: nil,
                                                       source: spec.query, columns: spec.columns)
                            inst.queryWaiting = true
                            return inst
                        }()
                        out.append(.loading(id: "row:\(index)", template: template))
                    }
                    continue
                }
                let sourceRows: [[String: CmsJSON]] = {
                    guard let col = spec.fromColumn else { return all }
                    return all.flatMap { row in
                        (CmsColumnPresentation.field(row, col)?.arrayValue ?? []).compactMap(\.objectValue)
                    }
                }()
                if held?.place == index, let one = standIn(for: spec, held?.kind, at: index, among: sourceRows, visible) { out.append(.card(one)) }
                let instances: [(row: [String: CmsJSON], card: CmsCardInstance)] = sourceRows.compactMap { row in
                    guard let template = spec.template(for: row) else { return nil }
                    let key = text(CmsColumnPresentation.field(row, spec.key))
                    return (row, CmsCardInstance(id: "row:\(index):\(key)", closeKey: key, card: template, row: row,
                                                 source: spec.query, rowKey: key, columns: spec.columns))
                }
                guard let group = spec.group else {
                    let shown = instances.map(\.card).filter(visible)
                    out += (spec.max.map { Array(shown.prefix($0)) } ?? shown).map(CmsCardsPlace.card)
                    continue
                }
                var order: [String] = []
                var members: [String: [(row: [String: CmsJSON], card: CmsCardInstance)]] = [:]
                for entry in instances {
                    let value = group.by.map { text(CmsColumnPresentation.field(entry.row, $0)) } ?? ""
                    if members[value] == nil { order.append(value) }
                    members[value, default: []].append(entry)
                }
                for value in order {
                    let entries = members[value] ?? []
                    var shown = entries.map(\.card).filter(visible)
                    if let max = spec.max { shown = Array(shown.prefix(max)) }
                    guard !shown.isEmpty else { continue }
                    // A group of exactly one row is a card on its own, with no
                    // header; several rows stay a group even when one card shows.
                    if entries.count == 1 {
                        out.append(.card(shown[0]))
                    } else {
                        out.append(.group(id: "row:\(index)#\(value)", header: header(spec, value, entries.map(\.row)),
                                          display: group.display, cards: shown, carousel: group.carousel))
                    }
                }
            }
        }
        return out
    }

    /// A card for a design that is being changed and that no row has on now: the first row there is, as if it were of that kind.
    private static func standIn(for spec: CmsCardsRows, _ kind: String?, at index: Int, among all: [[String: CmsJSON]], _ visible: (CmsCardInstance) -> Bool) -> CmsCardInstance? {
        func card(_ row: [String: CmsJSON], id: String) -> CmsCardInstance? {
            spec.template(for: row).map { CmsCardInstance(id: "row:\(index):\(id)", closeKey: id, card: $0, row: row, source: spec.query, rowKey: id, columns: spec.columns) }
        }
        let own = all.filter { row in kind == nil || spec.cardsBy.map { text(CmsColumnPresentation.field(row, $0.column)) } == kind }
        guard !own.contains(where: { row in card(row, id: "held").map(visible) ?? false }), var row = own.first ?? all.first else { return nil }
        if let kind, let by = spec.cardsBy { row[by.column] = .string(kind) }
        return card(row, id: "held")
    }

    /// A group header's slots: the group column gives the group's value,
    /// `{<column>_<aggFunc>}` a total in that column's format, `{row_count}`
    /// the number of rows (the grid's totals-row names).
    static func headerText(_ line: CmsCardLine, groupColumn: String?, value: String,
                           rows: [[String: CmsJSON]], columns: [CmsJSON]) -> String? {
        let defs = columns.compactMap(\.objectValue)
        let aggs = defs.compactMap { d -> CmsAgGridBlockView.AggColumn? in
            guard let key = d.string("key"), let fn = d.string("aggFunc"), !fn.isEmpty else { return nil }
            return CmsAgGridBlockView.AggColumn(key: key, valueFrom: d.string("valueFrom") ?? key, fn: fn)
        }
        let totals = CmsAgGridBlockView.computeTotals(rows: rows, columns: aggs)
        var context: [String: CmsJSON] = ["row_count": .number(Double(rows.count))]
        if let groupColumn { context[groupColumn] = .string(value) }
        for (k, v) in totals { context[k] = v }
        return CmsListRowLayout.fill(line.text, row: context) { name in
            // A total takes its column's format.
            for agg in aggs where "\(agg.key)_\(agg.fn)" == name {
                let def = defs.first { $0.string("key") == agg.key } ?? [:]
                var json = def
                json["valueFrom"] = .string(name)
                json["styleRules"] = nil
                return CmsColumnPresentation(key: name, json: json)
            }
            return CmsColumnPresentation(key: name, json: nil)
        }
    }

    /// What a card's `media: { image }` loads: a `{column}` template filled
    /// from the row (an address with slots in it included), an `http(s)://`
    /// address as it is (with or without a row), or else a column name holding
    /// an address (or with a picture of its own). `chain`, with a row, comes first.
    static func mediaCandidates(_ source: String, chain: [CmsCalendarDecorations.ImageEntry],
                                row: [String: CmsJSON]?,
                                column: (String) -> CmsColumnPresentation) -> [CmsCalendarDecorations.ImageCandidate] {
        var out: [CmsCalendarDecorations.ImageCandidate] = []
        if let row, !chain.isEmpty { out += CmsCalendarDecorations.imageCandidates(row, chain) }
        let trimmed = source.trimmingCharacters(in: .whitespaces)
        func isAddress(_ s: String) -> Bool {
            let lower = s.lowercased()
            return (lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("cms-local-image://")) && !s.contains(where: \.isWhitespace)
        }
        // A form's picture, by its column or a slot alone.
        let alone = trimmed.hasPrefix("{") && trimmed.hasSuffix("}") ? String(trimmed.dropFirst().dropLast()) : trimmed
        if let row, let held = CmsColumnPresentation.field(row, alone), CmsPictureAddress.isAnswer(held) {
            return out + (CmsCalendarDecorations.picture(at: CmsPictureAddress.address(held)).map { [$0] } ?? [])
        }
        let filled: String?
        if trimmed.contains("{") {
            // A template first, so an address with slots in it fills too.
            filled = CmsListRowLayout.fill(trimmed, row: row ?? [:], column: column)
        } else if isAddress(trimmed) {
            filled = trimmed
        } else if let row {
            let own = column(trimmed).pictureCandidates(row)
            if !own.isEmpty { return out + own }
            filled = CmsColumnPresentation.field(row, trimmed)?.stringValue
        } else {
            filled = nil
        }
        if let filled = filled?.trimmingCharacters(in: .whitespaces), isAddress(filled), !out.contains(.url(filled)) {
            out.append(.url(filled))
        }
        return out
    }

    /// A slot's name and its own format (`{pay|£#,##0.00}`).
    static func splitSlot(_ slot: String) -> (column: String, format: String?) {
        CmsSlots.split(slot)
    }

    /// The source aliases a card's drawn parts read (`alias.column`), and
    /// its conditions too when `conditions` is true.
    static func aliases(of parts: CmsCardParts, card: CmsCard, view: CmsViewDef?, conditions: Bool = true) -> Set<String> {
        guard let view else { return [] }
        let known = Set((view.sources ?? []).map(\.alias))
        var names: [String] = []
        for line in parts.allLines {
            names += CmsListRowLayout.slots(line.text).map { splitSlot($0).column }
            if let image = line.image { names.append(image) }
        }
        if conditions { names += card.conditionColumns }
        if let chip = parts.chip { names.append(chip) }
        if case .image(let column, _)? = parts.media { names.append(column) }
        if case .date(let column)? = parts.media { names.append(column) }
        return Set(names.compactMap { name in
            guard let dot = name.firstIndex(of: ".") else { return nil }
            let alias = String(name[..<dot])
            return known.contains(alias) ? alias : nil
        })
    }

    /// Existing request paths send each value in the CMS wire format.
    static func inputs(_ inputs: [String: CmsJSON], row: [String: CmsJSON]?) -> [String: CmsJSON] {
        resolvedInputs(inputs, row: row).mapValues(typed)
    }

    /// A whole column slot keeps the JSON value for a native consumer.
    /// Interpolated text stays text. Only bind parameters the card declares.
    static func resolvedInputs(_ inputs: [String: CmsJSON], row: [String: CmsJSON]?) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for (name, raw) in inputs {
            let value: CmsJSON
            if case .string(let s) = raw {
                let slots = CmsListRowLayout.slots(s)
                if slots.count == 1, s.trimmingCharacters(in: .whitespaces) == "{\(slots[0])}" {
                    value = row.flatMap { CmsColumnPresentation.field($0, splitSlot(slots[0]).column) } ?? .null
                } else if !slots.isEmpty {
                    var filled = s
                    for slot in slots {
                        filled = filled.replacingOccurrences(of: "{\(slot)}",
                            with: text(row.flatMap { CmsColumnPresentation.field($0, splitSlot(slot).column) }))
                    }
                    value = .string(filled)
                } else {
                    value = raw
                }
            } else {
                value = raw
            }
            out[name] = value
        }
        return out
    }

    /// A value as the mutation route takes it: `{ value, type }`, the value
    /// as text, as the web sends it. The worker binds only a string or null
    /// (`coerceQueryParam`): a number sent as a number was dropped, so a SQL
    /// mutation run from a card or the tab bar's hold failed with a missing
    /// param (the Playground's gym check-out, 30 October 2026).
    static func typed(_ value: CmsJSON) -> CmsJSON {
        switch value {
        case .number(let n):
            let integer = n == n.rounded() && abs(n) < 1e15
            return .object(["value": .string(integer ? String(Int64(n)) : String(n)), "type": .string(integer ? "integer" : "float")])
        case .bool(let b):
            return .object(["value": .string(b ? "true" : "false"), "type": .string("boolean")])
        case .null:
            return .object(["value": .null, "type": .string("string")])
        default:
            return .object(["value": .string(value.displayString), "type": .string("string")])
        }
    }
}

/// Closed cards remembered on the device, per site and block (the block's
/// slug, as the web keys it): written cards by id, rows' cards by row key.
enum CmsCardsClosedStore {
    static func key(cmsId: String, blockId: String) -> String { "io.ripul.cms.cards.closed.\(cmsId).\(blockId)" }

    static func closed(cmsId: String, blockId: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key(cmsId: cmsId, blockId: blockId)) ?? [])
    }

    static func close(_ cardId: String, cmsId: String, blockId: String, defaults: UserDefaults = .standard) {
        var set = closed(cmsId: cmsId, blockId: blockId, defaults: defaults)
        set.insert(cardId)
        defaults.set(Array(set).sorted(), forKey: key(cmsId: cmsId, blockId: blockId))
    }
}
