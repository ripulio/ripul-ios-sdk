import Foundation

// MARK: - A record's form (docs/plans/cms-record-form.md)
//
// One form for adding and editing a record, described once on the mutation
// (`action.form`, `action.computed`) and opened the same way from a button, a
// list row or a card. The layout (sections, rows of tiles, a summary), the
// computed values and their small expression language, list inputs, and a
// draft filled from a row live here; the sheet is CmsRecordFormSheet.

/// `action.form`: the sheet's title and its sections.
public struct CmsFormDef: Codable, Equatable {
    public struct Section: Equatable {
        public var heading: String?
        /// Optional subtitle or helper line below the section heading (supports `{field}` templates).
        public var description: String?
        public var choicePage: CmsChoicePageSpec?
        /// Show a computed summary only after its source is available.
        public var summaryWhen: CmsShowWhen?
        public var collapsible: Bool
        public var collapsed: Bool
        public var collapsedHint: String?
        /// In a raised card, a line between one entry and the next.
        public var dividers = false
        public var items: [Item]

        public init(heading: String? = nil, description: String? = nil, collapsible: Bool = false, collapsed: Bool = false,
                    collapsedHint: String? = nil, items: [Item]) {
            self.heading = heading
            self.description = description
            self.collapsible = collapsible
            self.collapsed = collapsed
            self.collapsedHint = collapsedHint
            self.items = items
        }
    }

    /// A summary's line: a label, an optional detail, an amount (templates);
    /// `input` makes it tappable, to edit that input.
    public struct Line: Codable, Equatable {
        public var label: String
        public var detail: String?
        public var amount: String
        public var input: String?
        /// The line shows only while this holds, for an input or a computed value.
        public var when: CmsShowWhen?
        /// A list input whose editor may show what this line sums up itself, among its items (an editor library's
        /// `linesFrom`): the line is left out then, and stays for an app that can't.
        public var unlessListed: String?
    }

    public enum Item: Equatable {
        case input(String)
        case row([String])
        case summary(lines: [Line], total: Line?)
        /// `{ message: true }`: what a local editor says about the values so far, here instead of above Save.
        /// `"error"` keeps to its refusals and `"note"` to the rest, so each can have its own place.
        case message(Message)
        /// `{ link: {…} }`: a row that opens a page, the form closed unsaved, or another form, copies something, or runs an action on the record.
        case link(Link)
        /// `{ layout: <node> }`: a layout such as a card's (cmsPrimitives.md), drawn from what the form holds now (`CmsFormValues.row`). It is to
        /// be seen, and nothing on it is pressed.
        case layout(CmsJSON)
        /// `{ setting: {…} }`: one of the phone's own settings (the `deviceSetting` block's), such as a photo kept on this phone. It is kept as
        /// it is chosen and is none of the form's answers. `itemId` is a template over the form's values.
        case setting([String: CmsJSON])

        /// What ends it all, in red (`look: "destructive"`): under the form's buttons, wherever it is written.
        var endsForm: Bool {
            guard case .link(let link) = self else { return false }
            return link.look == "destructive"
        }
    }

    public enum Message: String { case any, error, note }

    public struct Link: Codable, Equatable {
        public var icon: String?
        public var title: String
        /// The line under it, a template over the form's values. Where it opens a form that reads its own record (`load`), over that record:
        /// what is changed there is said here, and again once it has been.
        public var detail: String?
        /// What a `field` says while there is nothing in `detail`, as an input's own does.
        public var placeholder: String?
        /// `field`: drawn as one of the form's own, `title` its name over `detail`. `destructive`: words in red in the middle. A row of a list without.
        public var look: String?
        public var open: Open?
        /// In place of a page: a saved action, its inputs templates over the form's values. The form closes once it has run. It works from
        /// the record as it is saved, so it isn't there while something on the form isn't.
        public var run: String?
        public var inputs: [String: String]?
        /// The plan the action needs, as on a button.
        public var needs: CmsJSON?
        /// Only while this holds of the form's values.
        public var when: CmsShowWhen?

        /// A page, another form, or words to copy. Pages take no parameters: `params` becomes the selected row of `query`, as when a card
        /// opens one. A form is one a card opens (`CmsRowFormSpec`), its `values` templates over this one's values, computed ones among
        /// them; what is copied is a template too, and `message` says that it was.
        public struct Open: Codable, Equatable {
            public var page: String?
            public var query: String?
            public var params: [String: CmsJSON]?
            public var form: CmsJSON?
            public var copy: String?
            public var message: String?

            var leads: Bool { page?.isEmpty == false || copy?.isEmpty == false || CmsRowFormSpec(form) != nil }
        }
    }

    /// The words of the form's delete button and of the question it asks, with the form's values in their slots.
    public struct Delete: Codable, Equatable {
        public var label: String?
        public var title: String?
        /// The title by one of the record's own columns: `{ column, values: { <value>: title } }`.
        public var titleBy: CmsJSON?
        public var message: String?
        public var confirmLabel: String?
    }

    /// System sections by default, separate cards or a single card for all visible sections.
    public var style: String? = nil
    /// Reserve room for conditional inputs without moving the submit button on each selection.
    public var minCardHeight: Double?
    /// "panels" groups collapsible sections under disclosure labels within a single card.
    /// "raised" gives separate cards an outside heading and shadow, with paired inline actions.
    public var sectionStyle: String?
    /// `inside` puts a raised card's heading on the card.
    public var headingPlacement: String?
    /// A list input whose Add opens with the form: closing it without an item closes the form, and adding one saves.
    public var start: String?
    public var delete: Delete?
    public var title: String?
    /// The default picker for the form's date and timestamp inputs; an input's own wins.
    public var picker: String?
    public var sections: [Section]
    /// `form.steps`: the form one step at a time (docs/plans/cms-add-job.md).
    public var steps: [CmsFormStep] = []
    /// How the steps' progress shows: `bar` (the default), `count` or `none`.
    public var progress: String?
    /// The last step's button; "Save" when unset.
    public var submitLabel: String?
    /// An optional final card heading for numbered forms.
    public var submitHeading: String?
    /// Starting badge number for `numberedCards` sections (default 1).
    public var numberStart: Int?
    /// Badge style for `numberedCards`: `"filled"` (default solid circle) or `"progress"` (ring transitioning to green checkmark when complete).
    public var badgeStyle: String?
    /// Inline scrolls with the content. inCard pairs Cancel and Save in one card: the form's only one, or the last of its raised ones.
    /// Pinned keeps actions below the scroll view and above the keyboard.
    public var stepButtonPlacement: String?

    var usesSheetFooter: Bool {
        presentation == "sheet" && style == "cards" && steps.isEmpty && !submitWhenChanged
            && (stepButtonPlacement == "inline" || stepButtonPlacement == "pinned")
    }

    /// A single-screen edit with a load query can reload the saved record in place.
    public var stayOpenOnSave = false
    /// Hide the single-screen form's Save action until it has pending changes.
    public var submitWhenChanged = false
    /// `submitWhenChanged: "off"`: Cancel and Save are there all along, and off until something has changed.
    public var submitRests = false
    /// Inline card editors can offer Cancel to restore the saved draft in place.
    public var revertOnCancel = false
    /// Open an existing record using the site's operation library.
    public var editSessionSlug: String?
    /// Copies of the form's values kept by name, to start the next one from.
    public var presets: CmsFormPresets?
    /// Opt into a Cancel / Discard alert when leaving a changed form.
    public var discardMessage: String?
    /// A temporary entry page can leave with native Back even after edits.
    /// An explicit confirmation message still takes precedence.
    public var discardOnBack = false
    /// A pushed form can also close an immediately preceding chooser with this page slug.
    public var dismissParentOnSave: String?
    /// The days a half-filled one is kept for, to be finished later (`finishLater`); nil when it isn't.
    public var finishLaterDays: Int?
    /// `sheet` | `page`: how this form opens; unset follows the theme (CmsMasthead.swift).
    public var presentation: String?
    /// As a page: the masthead style it opens under (nil = the theme's default).
    public var masthead: String?
    /// As a page: `masthead: false`, no band (a plain bar with back).
    public var mastheadOff = false
    /// As a page: a template under the title in its masthead.
    public var subtitle: String?
    /// On pushed iOS forms, `navigationBar` puts both lines alongside Back.
    public var titlePlacement: String?
    /// As a page: `over` or `under` its masthead (nil = the style's).
    public var mastheadScroll: String?
    /// As a page going under: `rounded` or `straight` (nil = the style's).
    public var mastheadCut: String?
    /// Generic form rule: at least one field in `fields` must be truthy/non-empty before submit.
    public struct RequireAnyRule: Codable, Equatable {
        public var fields: [String]
        public var message: String
        public init(fields: [String], message: String) {
            self.fields = fields
            self.message = message
        }
    }

    /// Generic form submit confirmation: when `field == equals`, shows an alert whose confirm button
    /// can optionally set fields (`onConfirmSet`) before proceeding with submit, while cancel proceeds unchanged.
    public struct ConfirmOnSubmitRule: Codable, Equatable, CmsAsks {
        public var field: String
        public var equals: CmsJSON
        public var title: String?
        public var message: String
        public var confirmLabel: String
        public var cancelLabel: String
        public var onConfirmSet: [String: CmsJSON]?

        var label: String { confirmLabel }
    }

    /// `form.computed: { name: expression }`.
    public var computed: [CmsComputedDef]
    /// Generic group-requirement rules validated on submit.
    public var requireAny: [RequireAnyRule]?
    /// Generic conditional submit confirmations.
    public var confirmOnSubmit: [ConfirmOnSubmitRule]?

    public init(title: String? = nil, picker: String? = nil, sections: [Section], computed: [CmsComputedDef] = [], style: String? = nil) {
        self.style = style
        self.title = title
        self.picker = picker
        self.sections = sections
        self.computed = computed
    }

    public init(from decoder: Decoder) throws {
        let raw = try CmsJSON(from: decoder)
        guard let o = raw.objectValue else { throw DecodingError.typeMismatch(CmsFormDef.self, .init(codingPath: decoder.codingPath, debugDescription: "a form is an object")) }
        style = o.string("style")
        minCardHeight = o.double("minCardHeight").flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        sectionStyle = o.string("sectionStyle")
        headingPlacement = o.string("headingPlacement")
        start = o.string("start")
        delete = Self.decoded(o["delete"])
        title = o.string("title")
        picker = o.string("picker")
        computed = (o.object("computed") ?? [:]).compactMap { name, expr in
            expr.stringValue.map { CmsComputedDef(name: name, expr: $0, format: nil) }
        }.sorted { $0.name < $1.name }
        sections = Self.sections(o["sections"])
        if case .array(let list)? = o["steps"] {
            steps = list.compactMap { raw in
                guard let st = raw.objectValue else { return nil }
                var step = CmsFormStep(title: st.string("title"), question: st.string("question"),
                                   description: st.string("description"), sections: Self.sections(st["sections"]),
                                   nextLabel: st.string("nextLabel"), showWhen: Self.decoded(st["showWhen"]))
                step.advanceOnChoice = st.bool("advanceOnChoice") == true
                step.previousSummary = st.string("previousSummary")
                step.previousLabel = st.string("previousLabel")
                step.disableUntilValid = st.bool("disableUntilValid") == true
                return step
            }
        }
        progress = o.string("progress")
        submitLabel = o.string("submitLabel")
        submitHeading = o.string("submitHeading")
        numberStart = o.double("numberStart").flatMap { $0.isFinite && $0 >= 1 ? Int($0) : nil }
        badgeStyle = o.string("badgeStyle").flatMap { $0.isEmpty ? nil : $0 }
        stepButtonPlacement = o.string("stepButtonPlacement")
        stayOpenOnSave = o.bool("stayOpenOnSave") == true
        submitWhenChanged = o.bool("submitWhenChanged") == true
        submitRests = o.string("submitWhenChanged") == "off"
        revertOnCancel = o.bool("revertOnCancel") == true
        editSessionSlug = o.string("editSessionSlug")
        presets = Self.decoded(o["presets"])
        discardMessage = o.string("discardMessage").flatMap { $0.isEmpty ? nil : $0 }
        discardOnBack = o.bool("discardOnBack") == true
        dismissParentOnSave = o.string("dismissParentOnSave").flatMap { $0.isEmpty ? nil : $0 }
        finishLaterDays = CmsKeptForms.days(o["finishLater"])
        presentation = o.string("presentation")
        if case .bool(false)? = o["masthead"] { mastheadOff = true } else { masthead = o.string("masthead") }
        subtitle = o.string("subtitle")
        titlePlacement = o.string("titlePlacement")
        mastheadScroll = o.string("mastheadScroll")
        mastheadCut = o.string("mastheadCut")
        if case .array(let reqs)? = o["requireAny"] {
            let parsed = reqs.compactMap { Self.decoded($0) as RequireAnyRule? }.filter { !$0.fields.isEmpty && !$0.message.isEmpty }
            if !parsed.isEmpty { requireAny = parsed }
        }
        if case .array(let confirms)? = o["confirmOnSubmit"] {
            let parsed = confirms.compactMap { Self.decoded($0) as ConfirmOnSubmitRule? }.filter { !$0.field.isEmpty && !$0.message.isEmpty }
            if !parsed.isEmpty { confirmOnSubmit = parsed }
        }
    }

    /// A list of sections: items (names, rows, summaries), headings, collapsing.
    static func sections(_ raw: CmsJSON?) -> [Section] {
        var sections: [Section] = []
        if case .array(let list)? = raw {
            for entry in list {
                guard let s = entry.objectValue else { continue }
                var items: [Item] = []
                if case .array(let rawItems)? = s["items"] {
                    for item in rawItems {
                        if case .string(let name) = item, !name.isEmpty { items.append(.input(name)); continue }
                        guard let io = item.objectValue else { continue }
                        if case .array(let names)? = io["row"] {
                            let row = names.compactMap(\.stringValue).filter { !$0.isEmpty }
                            if !row.isEmpty { items.append(.row(row)) }
                        } else if case .array(let lines)? = io["summary"] {
                            items.append(.summary(lines: lines.compactMap(Self.line), total: Self.line(io["total"])))
                        } else if let message = io["message"] {
                            if message == .bool(true) { items.append(.message(.any)) }
                            else if let kind = message.stringValue.flatMap(Message.init) { items.append(.message(kind)) }
                        } else if let node = io["layout"], node.objectValue != nil {
                            items.append(.layout(node))
                        } else if let setting = io.object("setting"), setting.string("setting") != nil {
                            items.append(.setting(setting))
                        } else if let link: Link = Self.decoded(io["link"]), link.open?.leads == true || link.run?.isEmpty == false {
                            items.append(.link(link))
                        }
                    }
                }
                // `summary: { lines, total }` on the section (the settled shape).
                if let summary = s.object("summary"), case .array(let lines)? = summary["lines"] {
                    items.append(.summary(lines: lines.compactMap(Self.line), total: Self.line(summary["total"])))
                }
                // `collapsible`: starts closed, opened from its heading.
                let collapsible = s.bool("collapsible") ?? false
                let rawHeading = s.string("heading").flatMap { $0.isEmpty ? nil : $0 }
                    ?? s.string("title").flatMap { $0.isEmpty ? nil : $0 }
                let rawDesc = s.string("description").flatMap { $0.isEmpty ? nil : $0 }
                var section = Section(heading: rawHeading,
                                        description: rawDesc,
                                        collapsible: collapsible,
                                        collapsed: s.bool("collapsed") ?? collapsible,
                                        collapsedHint: s.string("collapsedHint").flatMap { $0.isEmpty ? nil : $0 },
                                        items: items)
                section.summaryWhen = Self.decoded(s["summaryWhen"])
                section.choicePage = Self.decoded(s["choicePage"])
                section.dividers = s.bool("dividers") == true
                sections.append(section)
            }
        }
        return sections
    }

    /// A small part of a form (a rule, a link, a page of choices) as its own type. Read with the
    /// rest of the site.
    private static func decoded<T: Decodable>(_ json: CmsJSON?) -> T? {
        guard let json, json.objectValue != nil else { return nil }
        // main-thread-ok: a site is read off the main thread, and each part is a few fields
        return (try? JSONEncoder().encode(json)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func encoded(_ value: some Encodable) -> CmsJSON? {
        // main-thread-ok: as above, for a form being written out
        (try? JSONEncoder().encode(value)).flatMap { try? JSONDecoder().decode(CmsJSON.self, from: $0) }
    }

    private static func line(_ json: CmsJSON?) -> Line? {
        guard let o = json?.objectValue, let label = o.string("label"), let amount = o.string("amount") else { return nil }
        var line = Line(label: label, detail: o.string("detail"), amount: amount, input: o.string("input"))
        line.when = decoded(o["when"])
        line.unlessListed = o.string("unlessListed")
        return line
    }

    public func encode(to encoder: Encoder) throws {
        var out: [String: CmsJSON] = [:]
        if let style { out["style"] = .string(style) }
        if let minCardHeight { out["minCardHeight"] = .number(minCardHeight) }
        if let sectionStyle { out["sectionStyle"] = .string(sectionStyle) }
        if let headingPlacement { out["headingPlacement"] = .string(headingPlacement) }
        if let start { out["start"] = .string(start) }
        if let delete { out["delete"] = Self.encoded(delete) }
        if let title { out["title"] = .string(title) }
        if let picker { out["picker"] = .string(picker) }
        if !computed.isEmpty {
            // Match the name-to-expression map read by init(from:).
            out["computed"] = .object(Dictionary(computed.map { ($0.name, CmsJSON.string($0.expr)) },
                                                 uniquingKeysWith: { first, _ in first }))
        }
        out["sections"] = Self.sectionsJSON(sections)
        if !steps.isEmpty {
            out["steps"] = .array(steps.map { step in
                var o: [String: CmsJSON] = ["sections": Self.sectionsJSON(step.sections)]
                if let t = step.title { o["title"] = .string(t) }
                if let q = step.question { o["question"] = .string(q) }
                if let d = step.description { o["description"] = .string(d) }
                if let n = step.nextLabel { o["nextLabel"] = .string(n) }
                if step.advanceOnChoice { o["advanceOnChoice"] = .bool(true) }
                if let text = step.previousSummary { o["previousSummary"] = .string(text) }
                if let label = step.previousLabel { o["previousLabel"] = .string(label) }
                if step.disableUntilValid { o["disableUntilValid"] = .bool(true) }
                if let rule = step.showWhen, let json = Self.encoded(rule) { o["showWhen"] = json }
                return .object(o)
            })
        }
        if let progress { out["progress"] = .string(progress) }
        if let submitLabel { out["submitLabel"] = .string(submitLabel) }
        if let submitHeading { out["submitHeading"] = .string(submitHeading) }
        if let numberStart { out["numberStart"] = .number(Double(numberStart)) }
        if let badgeStyle { out["badgeStyle"] = .string(badgeStyle) }
        if let stepButtonPlacement { out["stepButtonPlacement"] = .string(stepButtonPlacement) }
        if stayOpenOnSave { out["stayOpenOnSave"] = .bool(true) }
        if submitWhenChanged { out["submitWhenChanged"] = .bool(true) } else if submitRests { out["submitWhenChanged"] = .string("off") }
        if revertOnCancel { out["revertOnCancel"] = .bool(true) }
        if let editSessionSlug { out["editSessionSlug"] = .string(editSessionSlug) }
        if let presets, let kept = Self.encoded(presets) { out["presets"] = kept }
        if let discardMessage { out["discardMessage"] = .string(discardMessage) }
        if discardOnBack { out["discardOnBack"] = .bool(true) }
        if let dismissParentOnSave { out["dismissParentOnSave"] = .string(dismissParentOnSave) }
        if let finishLaterDays { out["finishLater"] = .object(["days": .number(Double(finishLaterDays))]) }
        if let presentation { out["presentation"] = .string(presentation) }
        if mastheadOff { out["masthead"] = .bool(false) } else if let masthead { out["masthead"] = .string(masthead) }
        if let subtitle { out["subtitle"] = .string(subtitle) }
        if let titlePlacement { out["titlePlacement"] = .string(titlePlacement) }
        if let mastheadScroll { out["mastheadScroll"] = .string(mastheadScroll) }
        if let mastheadCut { out["mastheadCut"] = .string(mastheadCut) }
        try CmsJSON.object(out).encode(to: encoder)
    }

    private static func sectionsJSON(_ sections: [Section]) -> CmsJSON {
        .array(sections.map { section in
            var s: [String: CmsJSON] = ["collapsible": .bool(section.collapsible), "collapsed": .bool(section.collapsed)]
            if let heading = section.heading { s["heading"] = .string(heading) }
            if let description = section.description { s["description"] = .string(description) }
            if let rule = section.summaryWhen { s["summaryWhen"] = Self.encoded(rule) }
            if let page = section.choicePage { s["choicePage"] = Self.encoded(page) }
            if section.dividers { s["dividers"] = .bool(true) }
            if let hint = section.collapsedHint { s["collapsedHint"] = .string(hint) }
            s["items"] = .array(section.items.map { item in
                switch item {
                case .input(let name): return .string(name)
                case .row(let names): return .object(["row": .array(names.map(CmsJSON.string))])
                case .summary(let lines, let total):
                    var o: [String: CmsJSON] = ["summary": .array(lines.map(Self.lineJSON))]
                    if let total { o["total"] = Self.lineJSON(total) }
                    return .object(o)
                case .message(let kind): return .object(["message": kind == .any ? .bool(true) : .string(kind.rawValue)])
                case .link(let link): return .object(["link": Self.encoded(link) ?? .null])
                case .layout(let node): return .object(["layout": node])
                case .setting(let setting): return .object(["setting": .object(setting)])
                }
            })
            return .object(s)
        })
    }

    private static func lineJSON(_ line: Line) -> CmsJSON {
        var o: [String: CmsJSON] = ["label": .string(line.label), "amount": .string(line.amount)]
        if let detail = line.detail { o["detail"] = .string(detail) }
        if let input = line.input { o["input"] = .string(input) }
        if let rule = line.when, let json = encoded(rule) { o["when"] = json }
        if let list = line.unlessListed { o["unlessListed"] = .string(list) }
        return .object(o)
    }

    /// The links among its entries, of every step.
    var links: [Link] {
        (sections + steps.flatMap(\.sections)).flatMap(\.items).compactMap { if case .link(let link) = $0 { return link } else { return nil } }
    }

    /// Every input or computed name the layout reads (for checks and tests).
    public var namesUsed: [String] {
        (sections + steps.flatMap(\.sections)).flatMap { section in
            section.items.flatMap { item -> [String] in
                switch item {
                case .input(let name): return [name]
                case .row(let names): return names
                case .summary(let lines, let total): return (lines + [total].compactMap { $0 }).compactMap(\.input)
                case .message, .link, .layout, .setting: return []
                }
            }
        }
    }
}

/// `action.computed`: a named read-only value worked out from the inputs.
public struct CmsComputedDef: Codable, Equatable {
    public var name: String
    public var expr: String
    public var format: String?

    public init(name: String, expr: String, format: String? = nil) {
        self.name = name
        self.expr = expr
        self.format = format
    }
}

/// `openRowForm` (a grid's phone list), a card's `open: { form }`: the
/// mutation whose form opens, the values it opens with (`{column}`
/// templates over the row), the delete mutation, and an optional query that
/// loads the whole record first.
public struct CmsRowFormSpec: Equatable {
    /// Limit a form to matching rows in a list that also contains read-only rows.
    public var onlyWhen: CmsRowCondition?

    /// A conditional permission on the same form. Older sites may also
    /// specify a separate layout and bindings for display.
    public struct ReadOnly: Equatable {
        public let when: CmsRowCondition
        public let mutationSlug: String
        public let values: [String: String]
        public let source: String?
        /// Labels for missing control values. Never inserted into the underlying record.
        public let placeholders: [String: String]
        /// Why it can't be changed, under "Read only": a template over the row.
        public let note: String?
        /// With this the form is drawn whole, as it is for editing, and only these inputs can be changed: a note on a shift that
        /// somebody else moves. Without it, the record's values alone.
        public let open: [String]?
    }
    public private(set) var readOnly: ReadOnly?
    public private(set) var isReadOnly = false

    /// A form drawn whole with its inputs shut, all but a few (`readOnly.open`), and why.
    public struct Locked: Equatable {
        public let open: Set<String>
        public let note: String?
        public func shuts(_ input: String) -> Bool { !open.contains(input) }
    }
    public private(set) var locked: Locked?
    /// Resolve the same local record in both modes, independently of its actions.
    public private(set) var source: String?
    public private(set) var deleteWhen: CmsRowCondition?

    public func applies(to row: [String: CmsJSON]) -> Bool {
        readOnly?.when.holds(row) == true || (onlyWhen?.holds(row) ?? true)
    }

    /// A read-only row can explain why it has no form. This never makes
    /// the row eligible for a mutation or pre-loads a record.
    var unavailableMessageColumn: String?
    func unavailableMessage(for row: [String: CmsJSON]) -> String? {
        guard !applies(to: row), let column = unavailableMessageColumn,
              let message = row.string(column)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else { return nil }
        return message
    }

    public struct Load: Equatable {
        public var querySlug: String
        public var params: [String: String]
    }

    public var mutationSlug: String
    public var values: [String: String]
    public var deleteMutationSlug: String?
    /// On a single card with actions inside, open in read-only mode and
    /// use this button to edit in place. Cancel restores the saved card.
    public var editLabel: String?
    /// The delete button's word, on the form and its confirm ("Archive"); nil reads "Delete".
    public var deleteLabel: String?
    public var load: Load?
    /// `actions`: more buttons, each running another mutation with the
    /// form's record (the web's `CmsRowFormAction`).
    public var actions: [Action] = []
    /// A full-screen decision on one record, or on a snapshot of a queue.
    /// The normal form submission is primary. The alternate action takes
    /// only the original record keys and always requires confirmation.
    public struct Review: Equatable {
        public let heading: String
        public let contextLabel: String?
        public let contextColumn: String?
        public let queueColumn: String?
        public let instructions: String?
        public let confirmation: String
        public let confirmLabel: String
        /// False where the records are only read on the way: each is said yes to, and saved, as it came.
        public let editable: Bool
        public let followUp: FollowUp?

        /// The rest at once (`batchFollowUp`), asked after `threshold` saves in a row: `mutationSlug` first, when there is
        /// one, then with `restBy` the form's own save for each record still waiting that has the same value in that column.
        /// Its words may name a column of the record on screen, and `{count}`; `…One` is for when one is left.
        public struct FollowUp: Equatable {
            public let threshold: Int
            public let title: String
            public let message: String?
            public let messageOne: String?
            public let confirmLabel: String
            public let confirmLabelOne: String?
            public let cancelLabel: String?
            public let successMessage: String?
            public let successMessageOne: String?
            public let mutationSlug: String?
            public let values: [String: String]
            public let restBy: String?
            public let visibleWhen: [String: CmsJSON]?

            init?(_ json: CmsJSON?) {
                guard let o = json?.objectValue, let title = o.string("title"), !title.isEmpty else { return nil }
                func words(_ key: String) -> String? { o.string(key).flatMap { $0.isEmpty ? nil : $0 } }
                mutationSlug = words("mutationSlug")
                restBy = words("restBy")
                guard mutationSlug != nil || restBy != nil else { return nil }
                threshold = max(1, Int(o.double("threshold") ?? 2))
                self.title = title
                message = words("message")
                messageOne = words("messageOne")
                confirmLabel = words("confirmLabel") ?? "Apply to all remaining"
                confirmLabelOne = words("confirmLabelOne")
                cancelLabel = words("cancelLabel")
                successMessage = words("successMessage")
                successMessageOne = words("successMessageOne")
                values = (o.object("values") ?? [:]).compactMapValues(\.stringValue)
                visibleWhen = o.object("visibleWhen")
            }

            /// How many have been saved one after another as they were. One that was put right first isn't counted, and one that
            /// had another action starts the count again.
            static func count(_ before: Int, saved: Bool, asItWas: Bool) -> Int {
                saved ? before + (asItWas ? 1 : 0) : 0
            }

            /// The places in `rows` still waiting that go with the one at `index`, itself first.
            func rest(_ rows: [[String: CmsJSON]], from index: Int, without saved: Set<Int>) -> [Int] {
                guard let restBy, rows.indices.contains(index) else { return [] }
                let group = CmsCards.text(rows[index][restBy])
                return rows.indices.filter { !saved.contains($0) && $0 >= index && CmsCards.text(rows[$0][restBy]) == group }
            }

            /// Its words with the record's own columns, and how many there are, in them.
            func fill(_ text: String?, one: String? = nil, count: Int, row: [String: CmsJSON]) -> String? {
                guard let text = count == 1 ? one ?? text : text else { return nil }
                return CmsFormText.fill(text) { name, _ in name == "count" ? String(count) : row[name].map { CmsCards.text($0) } ?? "" }
            }
        }

        init?(_ json: CmsJSON) {
            guard let o = json.objectValue,
                  let heading = o.string("heading"), !heading.isEmpty,
                  let confirmation = o.string("confirmation"), !confirmation.isEmpty,
                  let confirmLabel = o.string("confirmLabel"), !confirmLabel.isEmpty else { return nil }
            self.heading = heading
            self.confirmation = confirmation
            self.confirmLabel = confirmLabel
            contextLabel = o.string("contextLabel")
            contextColumn = o.string("contextColumn")
            instructions = o.string("instructions")
            queueColumn = o.string("queueColumn")
            editable = o.bool("editable") ?? true
            followUp = FollowUp(o["batchFollowUp"])
        }

        public func rows(from row: [String: CmsJSON]) -> [[String: CmsJSON]] {
            guard let queueColumn else { return [row] }
            return row[queueColumn]?.arrayValue?.compactMap(\.objectValue) ?? []
        }
    }
    public var review: Review?
    public struct Action: Equatable {
        public var label: String
        public var mutationSlug: String
        public var values: [String: String]
    }
    /// The row leads to a page of the site in place of a form (a variant's `opens`): `params`, templates over the row,
    /// join it as the selected row of `query`.
    public struct Opens: Equatable {
        public var page: String
        public var query: String?
        public var params: [String: String]
    }
    public var opens: Opens?
    /// The row is an unfinished form (`host:kept_forms`), and this template its key: it opens as it was left, whichever form it is.
    public var kept: String?
    /// What a plan has to open (`CmsNeed`), for these rows: anybody else gets the paywall, and the form after they buy.
    /// `grantedBy` is a column of the row. A row that is only read is open to everybody.
    public var needs: CmsJSON?

    /// Forms for some rows: the first whose `when` holds for the tapped row
    /// opens instead (`variants`, the web's `rowFormFor`).
    public var variants: [Variant] = []
    /// The site's form for these rows is one this app can't read, so it opens nothing and says why.
    private(set) var needsNewerApp = false

    /// A row form for the rows whose condition holds.
    public struct Variant: Equatable {
        public var when: CmsRowCondition
        public var form: CmsRowFormSpec
    }

    /// A form with no row: an action button's own.
    public init(mutationSlug: String) {
        self.mutationSlug = mutationSlug
        self.values = [:]
    }

    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let slug = o.string("mutationSlug"), !slug.isEmpty else { return nil }
        mutationSlug = slug
        if let raw = o["source"] {
            guard let key = raw.stringValue, key.range(of: #"^[a-z][A-Za-z0-9_]{0,63}\z"#, options: .regularExpression) != nil,
                  o["load"] == nil else { return nil }
            source = key
        }
        if let raw = o["deleteWhen"] {
            guard let condition = CmsRowCondition(raw),
                  condition.equals != nil || condition.in != nil || condition.empty != nil else { return nil }
            deleteWhen = condition
        }
        if case .bool(let flag)? = o["readOnly"] {
            isReadOnly = flag
        } else if let raw = o["readOnly"] {
            guard let view = raw.objectValue, let rule = CmsRowCondition(view["when"]),
                  rule.equals != nil || rule.in != nil || rule.empty != nil,
                  view["mutationSlug"] == nil || view.string("mutationSlug")?.isEmpty == false,
                  view["values"] == nil || view.object("values")?.isEmpty == false else { return nil }
            let name = view.string("mutationSlug") ?? slug
            let map = view.object("values") ?? o.object("values") ?? [:]
            guard map.values.allSatisfy({ $0.stringValue != nil }) else { return nil }
            let source = view.string("source")
            guard view["source"] == nil || source?.range(of: #"^[a-z][A-Za-z0-9_]{0,63}\z"#, options: .regularExpression) != nil else { return nil }
            let placeholders = view.object("placeholders") ?? [:]
            guard view["placeholders"] == nil || view.object("placeholders") != nil,
                  placeholders.allSatisfy({ key, value in
                      !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                          value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                  }), view["note"] == nil || view.string("note") != nil else { return nil }
            var open: [String]?
            if let raw = view["open"] {
                guard case .array(let names) = raw, names.allSatisfy({ $0.stringValue?.isEmpty == false }) else { return nil }
                open = names.compactMap(\.stringValue)
            }
            readOnly = ReadOnly(when: rule, mutationSlug: name, values: map.compactMapValues(\.stringValue),
                                source: source, placeholders: placeholders.compactMapValues(\.stringValue), note: view.string("note"), open: open)
        }
        needs = o["needs"]
        kept = o.string("kept").flatMap { $0.isEmpty ? nil : $0 }
        unavailableMessageColumn = o.string("unavailableMessageColumn")
        if let condition = o["onlyWhen"] {
            guard let rule = CmsRowCondition(condition) else { return nil }
            onlyWhen = rule
        }
        values = (o.object("values") ?? [:]).compactMapValues(\.stringValue)
        deleteMutationSlug = o.string("deleteMutationSlug").flatMap { $0.isEmpty ? nil : $0 }
        editLabel = o.string("editLabel")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if editLabel?.isEmpty == true { editLabel = nil }
        deleteLabel = o.string("deleteLabel").flatMap { $0.isEmpty ? nil : $0 }
        if case .array(let raw)? = o["actions"] {
            actions = raw.compactMap { entry in
                guard let a = entry.objectValue, let label = a.string("label"), !label.isEmpty,
                      let slug = a.string("mutationSlug"), !slug.isEmpty else { return nil }
                return Action(label: label, mutationSlug: slug, values: (a.object("values") ?? [:]).compactMapValues(\.stringValue))
            }
        }
        if let raw = o["review"] {
            // Records in a queue come with it. One reviewed alone may be read first.
            guard let spec = Review(raw), actions.count == 1, deleteMutationSlug == nil,
                  editLabel == nil, o["load"] == nil || spec.queueColumn == nil else { return nil }
            review = spec
        }
        if let l = o.object("load"), let q = l.string("querySlug"), !q.isEmpty {
            load = Load(querySlug: q, params: (l.object("params") ?? [:]).compactMapValues(\.stringValue))
        }
        if case .array(let raw)? = o["variants"] {
            variants = raw.compactMap { entry in
                guard let v = entry.objectValue, let when = CmsRowCondition(v["when"]) else { return nil }
                if let o = v.object("opens") {
                    guard let page = o.string("page"), !page.isEmpty else { return nil }
                    var leads = CmsRowFormSpec(mutationSlug: "")
                    leads.opens = Opens(page: page, query: o.string("query"), params: (o.object("params") ?? [:]).compactMapValues(\.stringValue))
                    leads.needs = v["needs"]
                    return Variant(when: when, form: leads)
                }
                // Kept though it can't be read: its rows would open the form that stands in its place otherwise, which is another one.
                guard var form = CmsRowFormSpec(entry) else {
                    var unread = CmsRowFormSpec(mutationSlug: "")
                    unread.needsNewerApp = true
                    return Variant(when: when, form: unread)
                }
                form.variants = []
                return Variant(when: when, form: form)
            }
        }
    }

    /// An action's inputs from the form's record (the web's `rowFormActionParams`):
    /// each input named in `values` from its template, else the record's column
    /// of the same name; blanks left out.
    public static func actionParams(_ action: Action, inputNames: [String], record: [String: CmsJSON]) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for name in inputNames.isEmpty ? Array(action.values.keys) : inputNames {
            let value: CmsJSON?
            if let template = action.values[name] {
                let t = template.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("{"), t.hasSuffix("}"), !t.dropFirst().dropLast().contains("{") {
                    value = record[String(t.dropFirst().dropLast())]
                } else {
                    value = .string(CmsFormText.fill(template) { col, _ in record[col].map { CmsCards.text($0) } ?? "" })
                }
            } else {
                value = record[name]
            }
            if let value, value != .null, CmsCards.text(value) != "" { out[name] = value }
        }
        return out
    }

    /// Resolve the restricted route before considering any edit variants.
    public func form(for row: [String: CmsJSON]) -> CmsRowFormSpec {
        var selected = self
        // Existing display bindings at the parent still take precedence.
        if !isReadOnly, readOnly?.when.holds(row) != true,
           let match = variants.first(where: { $0.when.holds(row) }) {
            selected = match.form
        }
        // The records of a queue each take the form that is theirs, as they come up (CmsReviewSequence).
        if selected.review?.queueColumn == nil { selected.variants = [] }
        if !selected.isReadOnly, let view = selected.readOnly, let open = view.open, view.when.holds(row) {
            // The form as it is for editing. What is still open is saved as any change is, and nothing else can be sent.
            selected.locked = Locked(open: Set(open), note: view.note)
            selected.readOnly = nil
            selected.source = view.source ?? selected.source
            (selected.deleteMutationSlug, selected.deleteLabel, selected.editLabel, selected.review) = (nil, nil, nil, nil)
            selected.actions = []
            return selected
        }
        if selected.isReadOnly || selected.readOnly?.when.holds(row) == true {
            // Retain the form and its data source. Strip the entire write surface.
            let view = selected.readOnly
            var result = CmsRowFormSpec(mutationSlug: view?.mutationSlug ?? selected.mutationSlug)
            result.values = view?.values ?? selected.values
            result.source = view?.source ?? selected.source
            result.readOnly = view
            result.isReadOnly = true
            return result
        }
        if selected.deleteWhen?.holds(row) == false {
            selected.deleteMutationSlug = nil
            selected.deleteLabel = nil
        }
        return selected
    }
}

/// A condition on a row's column (the web's `CmsRowCondition`, the cards'
/// column condition): every part given must hold; values compare as text;
/// `empty` is a missing value, null or blank text.
public struct CmsRowCondition: Equatable {
    public var column: String
    public var equals: CmsJSON?
    public var `in`: [CmsJSON]?
    public var empty: Bool?

    public init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let column = o.string("column"), !column.isEmpty else { return nil }
        self.column = column
        equals = o["equals"]
        if case .array(let list)? = o["in"] { self.in = list }
        if case .bool(let b)? = o["empty"] { empty = b }
    }

    private static func text(_ v: CmsJSON?) -> String {
        switch v {
        case nil, .null?: return ""
        case .string(let s)?: return s
        case .number(let n)?: return CmsActionForm.numberString(n)
        case .bool(let b)?: return b ? "true" : "false"
        case let other?: return other.displayString
        }
    }

    public func holds(_ row: [String: CmsJSON]) -> Bool {
        let v = Self.text(row[column])
        if let empty, (v.trimmingCharacters(in: .whitespaces).isEmpty) != empty { return false }
        if let equals, v != Self.text(equals) { return false }
        if let list = self.in, !list.contains(where: { Self.text($0) == v }) { return false }
        return true
    }
}


/// A local read capability. Only the named columns of a tapped row enter the
/// lookup. Its answer belongs to this form alone, outside the query cache.
public struct CmsRecordSource {
    public typealias Row = [String: CmsJSON]
    let layout: String
    let keys: Set<String>
    /// A new handler belongs to one resolved record. It never travels through
    /// the row, a template, a site function or a navigation parameter.
    public struct Record {
        public let fields: Row
        public let updates: Updates?
        public init(_ fields: Row, updates: Updates? = nil) {
            self.fields = fields
            self.updates = updates
        }
    }

    public struct Receipt {
        public let fields: Row
        public let numbers: [String: Double]
        /// What the service answered to the command that ended the record's review.
        var reply: CmsJSON?
        public init(fields: Row = [:], numbers: [String: Double] = [:]) {
            self.fields = fields
            self.numbers = numbers
        }

        func merge(into draft: inout [String: CmsActionForm.Draft], inputs: [CmsActionInputDef]) {
            let patch = CmsActionForm.draft(inputs.filter { fields[$0.name] != nil }, values: fields)
            draft.merge(patch) { _, new in new }
        }
    }

    /// Opt-in write-through for selected inputs on an existing record.
    /// A receipt may refresh revision tokens, nested IDs and computed numbers.
    /// A bound session owns Save. Other sources keep their mutation path.
    struct Review {
        let definition: CmsPendingReview
        let undo: () async throws -> Void
        let delete: () async throws -> Void
        /// If a follow-up command is refused, the preceding live update can
        /// still have succeeded. Keep its new revision for the next attempt.
        let lastUpdate: () async -> Receipt?
    }

    public struct Updates {
        var review: Review?
        /// Why a change failed, for the person.
        var words: (Error) async -> String = { $0.localizedDescription }
        public let watching: Set<String>
        public let initial: Receipt
        public let change: (Row) async throws -> Receipt
        public let restore: () async throws -> Receipt
        public let save: ((Row) async throws -> Receipt)?
        public let privateFields: Set<String>
        public init(watching: Set<String>, initial: Receipt, privateFields: Set<String> = [],
                    change: @escaping (Row) async throws -> Receipt,
                    restore: @escaping () async throws -> Receipt,
                    save: ((Row) async throws -> Receipt)? = nil) {
            self.watching = watching
            self.privateFields = privateFields
            self.initial = initial
            self.change = change
            self.restore = restore
            self.save = save
        }
    }

    private let load: (Row) async throws -> Record
    public init(layout: String, keys: Set<String>, read: @escaping (Row) async throws -> Row) {
        self.init(layout: layout, keys: keys, load: { Record(try await read($0)) })
    }

    public init(layout: String, keys: Set<String>, load: @escaping (Row) async throws -> Record) {
        self.layout = layout
        self.keys = keys
        self.load = load
    }

    func resolve(_ row: Row) async throws -> Row { try await record(row).fields }

    func record(_ row: Row) async throws -> Record {
        let key = row.filter { keys.contains($0.key) }
        guard !keys.isEmpty, key.count == keys.count else { throw URLError(.badURL) }
        try Task.checkCancellation()
        let result = try await load(key)
        try Task.checkCancellation()
        return result
    }
}


/// The existing single-card form projected onto values already in a row.
/// Reuse the inputs' appearance without editors. Never fill defaults, reprice a
/// historical record with today's rules, load choices or attach any actions.
struct CmsReadOnlyRecord {
    let form: CmsFormDef
    let values: CmsFormValues
    let fields: [String: CmsActionInputDef]
    /// Display-only receipt rows. Never initialize an editor from these strings.
    let receipts: [String: [(name: String, amount: String)]]
    let placeholders: [String: String]
    let note: String?

    init?(_ mutation: CmsMutationDef, bindings: [String: CmsJSON], placeholders: [String: String] = [:], note: String? = nil) {
        guard var layout = mutation.action?.form, layout.style == "singleCard",
              layout.steps.isEmpty else { return nil }
        let definitions = mutation.action?.inputs ?? []
        let hidden = CmsFormSteps.hidden(definitions, values: bindings)
        let visible = definitions.filter { $0.hidden != true && !hidden.contains($0.name) }
        let fields = Dictionary(visible.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var draft: [String: CmsActionForm.Draft] = [:]
        var receipts: [String: [(name: String, amount: String)]] = [:]
        for (key, value) in bindings {
            switch value {
            case .array(let rows) where fields[key]?.listEditor != nil && !rows.isEmpty && rows.count <= 100:
                let lines = rows.compactMap { item -> (String, String)? in
                    guard let label = item.objectValue?.string("name"), !label.isEmpty,
                          let amount = item.objectValue?.string("amount"), !amount.isEmpty else { return nil }
                    return (label, amount)
                }
                if lines.count == rows.count { receipts[key] = lines }
            case .string(let s) where fields[key]?.type == "timestamp":
                if let date = CmsActionForm.parseTimestamp(s) { draft[key] = .date(date) }
            case .string(let s) where !s.isEmpty: draft[key] = .text(s)
            case .number(let n): draft[key] = .text(CmsActionForm.numberString(n))
            case .bool(let b): draft[key] = .bool(b)
            default: break
            }
        }
        let values = CmsFormValues(inputs: [], computed: [], draft: draft)
        // Only explicitly named, visible controls may keep an unavailable slot.
        // A placeholder alone cannot open a record or satisfy a conditional rule.
        guard !draft.isEmpty else { return nil }
        func bound(_ name: String) -> Bool {
            fields[name] != nil && (draft[name] != nil || receipts[name] != nil || placeholders[name] != nil)
        }
        func line(_ line: CmsFormDef.Line) -> CmsFormDef.Line? {
            guard !values.summary([line]).isEmpty, values.fillComplete(line.label) != nil, values.fillComplete(line.amount) != nil else { return nil }
            var result = line
            result.input = nil
            return result
        }
        layout.sections = layout.sections.compactMap { source in
            if let rule = source.summaryWhen, !CmsFormSteps.holds(rule, bindings[rule.input]) { return nil }
            var section = source
            section.summaryWhen = nil
            section.choicePage = nil
            section.items = source.items.compactMap { item in
                switch item {
                case .input(let name): return bound(name) ? item : nil
                case .row(let names):
                    let names = names.filter(bound)
                    return names.isEmpty ? nil : .row(names)
                case .summary(let lines, let total):
                    let lines = lines.compactMap(line)
                    let total = total.flatMap(line)
                    return lines.isEmpty && total == nil ? nil : .summary(lines: lines, total: total)
                case .message, .link, .layout, .setting: return nil
                }
            }
            return section.items.isEmpty ? nil : section
        }
        guard !layout.sections.isEmpty else { return nil }
        layout.computed = []
        layout.presets = nil
        layout.stepButtonPlacement = nil
        self.form = layout
        self.values = values
        self.fields = fields
        self.placeholders = placeholders
        self.receipts = receipts
        let note = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.note = note.isEmpty ? nil : note
    }

    func displayText(_ field: CmsActionInputDef) -> String {
        guard values.draft[field.name] != nil else { return placeholders[field.name] ?? "" }
        return values.text(field.name, format: field.reviewFormat)
    }

    /// A dropdown can render the selected row from the bindings alone. The CMS
    /// supplies e.g. customer.name and customer.color using the existing columns.
    func choice(_ field: CmsActionInputDef) -> CmsFormChoice {
        let query = field.optionsQuery
        let value = displayText(field)
        func column(_ name: String?) -> String? {
            guard let name else { return nil }
            let text = values.text(field.name + "." + name, format: nil)
            return text.isEmpty ? nil : text
        }
        let description = column(query?.descriptionColumn)
        let label = column(query?.labelColumn) ?? value
        let icon = column(query?.iconColumn)
        let color = column(query?.colorColumn)
        var row: [String: CmsJSON] = [:]
        for name in [query?.labelColumn, query?.descriptionColumn, query?.iconColumn, query?.colorColumn].compactMap({ $0 }) {
            if let text = column(name) { row[name] = .string(text) }
        }
        return CmsFormChoice(value: value, label: label, description: description, row: row, icon: icon, color: color)
    }
}

// MARK: - Formats and templates

public enum CmsFormText {
    /// Another input's label inside a sentence. One that is a question is quoted: Choose “What for?” first.
    static func named(_ label: String) -> String { label.hasSuffix("?") ? "“\(label)”" : label }

    /// `duration`: minutes as "8h", "7h 30m", "45m", "0m".
    public static func duration(_ minutes: Double) -> String {
        duration(minutes, includeHours: false)
    }

    private static func duration(_ minutes: Double, includeHours: Bool, includeMinutes: Bool = false) -> String {
        guard let total = Int(exactly: minutes.rounded()), total != .min else { return "" }
        let sign = total < 0 ? "-" : ""
        let h = abs(total) / 60, m = abs(total) % 60
        if h == 0 && !includeHours { return "\(sign)\(m)m" }
        return m == 0 && !includeMinutes ? "\(sign)\(h)h" : "\(sign)\(h)h \(m)m"
    }

    /// A duration in words, as a tile or a list item reads it: "1 h 15 min",
    /// "30 min", "2 h".
    public static func durationWords(_ minutes: Double) -> String {
        guard let total = Int(exactly: minutes.rounded()), total != .min else { return "" }
        let h = abs(total) / 60, m = abs(total) % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// A value shown with a slot's format: `duration`, a two-way `Yes;No` for
    /// a truth, a number format (`0.00`, `"£"0.00`), or a date pattern for a
    /// moment. Unset: a number as written, a moment as `d MMM, HH:mm`.
    public static func show(number: Double?, moment: Date? = nil, truth: Bool? = nil,
                            text: String? = nil, format: String?) -> String {
        if let format, format.contains(";"), let truth {
            let parts = format.split(separator: ";", omittingEmptySubsequences: false)
            return String(truth ? parts[0] : parts.count > 1 ? parts[1] : "")
        }
        if let moment {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_GB")
            if format.map(CmsFormatValue.isClockPattern) == true {
                f.dateFormat = "HH:mm"
                return CmsClock.words(f.string(from: moment))
            }
            f.dateFormat = CmsClock.pattern(format ?? "d MMM, HH:mm")
            return f.string(from: moment)
        }
        if let number {
            if format == "duration" { return duration(number) }
            if format == "decimalHours" { return duration(number * 60, includeHours: true) }
            if format == "durationHours" { return duration(number, includeHours: true) }
            if format == "durationMinutes" { return duration(number, includeHours: false, includeMinutes: true) }
            if let format, !format.isEmpty { return CmsFormatValue.apply(CmsActionForm.numberString(number), pattern: format) }
            let rounded = (number * 100).rounded() / 100
            return CmsActionForm.numberString(rounded)
        }
        return format.map(CmsFormatValue.isClockPattern) == true ? CmsClock.words(text ?? "") : text ?? ""
    }

    /// Fills `{name}` and `{name|format}` slots through `value`.
    public static func fill(_ template: String, value: (String, String?) -> String) -> String {
        var out = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[..<open]
            let slot = rest[rest.index(after: open)..<close]
            let parts = slot.split(separator: "|", maxSplits: 1)
            let name = parts.first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            out += value(name, parts.count > 1 ? String(parts[1]) : nil)
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }
}

// MARK: - The form's values: draft, computed, filled from a row

extension CmsActionForm {
    /// A list input's items as they stand, keeping each item's own keys
    /// (an `id` it came with) through edits.
    public static func listItems(_ draft: Draft?) -> [[String: CmsJSON]] {
        if case .list(let items, _)? = draft { return items }
        return []
    }

    /// The draft opened from a row: each input's value from `values` (already
    /// filled from the row), over the empty form's draft. A list reads an
    /// array or its JSON text.
    public static func draft(_ inputs: [CmsActionInputDef], values: [String: CmsJSON],
                             now: Date = Date(), calendar: Calendar = CmsCalendar.current) -> [String: Draft] {
        var draft = initialDraft(inputs, now: now, calendar: calendar)
        for input in inputs {
            guard let raw = values[input.name], raw != .null else { continue }
            if input.type == "list" {
                draft[input.name] = .list(listValue(raw), removed: [])
                continue
            }
            if input.type == "tags" {
                draft[input.name] = .tags(tagsValue(raw))
                continue
            }
            if control(for: input) == .file {
                draft[input.name] = fileDraft(raw)
                continue
            }
            if control(for: input) == .location {
                draft[input.name] = .text(CmsPlaceAnswer(raw).saved)
                continue
            }
            if control(for: input) == .unsupported {
                draft[input.name] = .preserved(raw)
                continue
            }
            if input.type == "dates" {
                draft[input.name] = .text(CmsDateSets.value(itemField: input.itemField, raw).joined(separator: ","))
                continue
            }
            let text: String
            switch raw {
            case .string(let s): text = s
            case .number(let n): text = numberString(n)
            case .bool(let b): text = b ? "true" : "false"
            default: text = raw.displayString
            }
            switch control(for: input) {
            case .toggle: draft[input.name] = .bool(["true", "1", "yes"].contains(text.lowercased()))
            case .date: draft[input.name] = .date(parseDate(String(text.prefix(10)), calendar: calendar))
            case .dateTime: draft[input.name] = .date(parseTimestamp(text) ?? parseLooseTimestamp(text))
            case .time: draft[input.name] = .date(parseTime(text, on: now, calendar: calendar))
            default: draft[input.name] = .text(shownAmount(text, format: input.validation?.format))
            }
        }
        return draft
    }

    static func listValue(_ raw: CmsJSON) -> [[String: CmsJSON]] {
        switch raw {
        case .array(let items): return items.compactMap(\.objectValue)
        case .string(let s):
            guard let data = s.data(using: .utf8), let decoded = try? JSONDecoder().decode(CmsJSON.self, from: data),
                  case .array(let items) = decoded else { return [] }
            return items.compactMap(\.objectValue)
        default: return []
        }
    }

    /// A timestamp a database writes without a zone (`2026-10-29 09:00:00`),
    /// read on the viewer's clock.
    static func parseLooseTimestamp(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for pattern in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = pattern
            if let d = f.date(from: String(text.prefix(19))) { return d }
        }
        return nil
    }

    /// A list input's value as sent: its items, then, with `removedItems`,
    /// each removed item that came with the record as `{ id, <flag>: true }`.
    public static func listWire(_ input: CmsActionInputDef, items: [[String: CmsJSON]],
                                removed: [[String: CmsJSON]]) -> CmsJSON {
        var out = items.map(CmsJSON.object)
        if let flag = input.removedItems?.flag, !flag.isEmpty {
            for item in removed {
                guard let id = item["id"], id != .null else { continue }
                out.append(.object(["id": id, flag: .bool(true)]))
            }
        }
        return .array(out)
    }
}

/// The form's live values for its title, summary and expressions.
public struct CmsFormValues {
    public struct PendingFunctionCall {
        public var cacheKey: String
        public var fn: CmsFunctionDef
        public var input: [String: CmsJSON]
    }

    public let inputs: [CmsActionInputDef]
    public let computed: [CmsComputedDef]
    public let draft: [String: CmsActionForm.Draft]
    /// The chosen option's row of a choice input from a query, by input name.
    public let chosenRow: (String) -> [String: CmsJSON]?
    public let functions: [String: CmsFunctionDef]
    public let siteRevision: String
    public let functionCache: CmsFunctionResultCache?
    public let onMissingFunctionCall: ((PendingFunctionCall) -> Void)?
    /// What each computed value last came to. A slot shows it while a function is still
    /// working out the next one, so a total never blinks away between two answers.
    public let settled: [String: CmsFormEvalState]

    public init(inputs: [CmsActionInputDef], computed: [CmsComputedDef],
                draft: [String: CmsActionForm.Draft],
                chosenRow: @escaping (String) -> [String: CmsJSON]? = { _ in nil },
                functions: [String: CmsFunctionDef] = [:],
                siteRevision: String = "",
                functionCache: CmsFunctionResultCache? = nil,
                onMissingFunctionCall: ((PendingFunctionCall) -> Void)? = nil,
                settled: [String: CmsFormEvalState] = [:]) {
        self.inputs = inputs
        self.computed = computed
        self.draft = draft
        self.chosenRow = chosenRow
        self.functions = functions
        self.siteRevision = siteRevision
        self.functionCache = functionCache
        self.onMissingFunctionCall = onMissingFunctionCall
        self.settled = settled
    }

    private func input(_ name: String) -> CmsActionInputDef? { inputs.first { $0.name == name } }
    /// Whether there is one, without a copy of it on the stack: values inside one another are worked out all at once.
    private func has(_ name: some StringProtocol) -> Bool { inputs.contains { $0.name == name } }

    public var scope: CmsFormScope { scope(depth: 0) }

    private func scope(depth: Int) -> CmsFormScope {
        CmsFormScope(
            number: { name in self.number(name, depth: depth) },
            moment: { name in self.moment(name) },
            items: { name in self.items(name) },
            value: { name in self.value(name, depth: depth) },
            state: { name in self.state(name, depth: depth) },
            rawJSON: { name in self.rawJSON(name) },
            siteFunction: { slug, args in self.invokeSiteFunction(slug: slug, args: args) }
        )
    }

    private func rawJSON(_ name: String) -> CmsJSON? {
        if computed.contains(where: { $0.name == name }) { return nil }
        if let dot = name.firstIndex(of: "."), has(name[..<dot]) {
            return chosenRow(String(name[..<dot]))?[String(name[name.index(after: dot)...])]
        }
        guard let d = draft[name] else { return nil }
        switch d {
        case .bool(let b): return .bool(b)
        case .list(let list, _): return .array(list.map(CmsJSON.object))
        case .tags(let items): return .array(items.map(CmsJSON.string))
        case .preserved(let raw): return raw
        case .text(let t) where input(name)?.type == "dates":
            return .array(CmsDateSets.value(itemField: nil, .string(t)).map(CmsJSON.string))
        default: return nil
        }
    }

    private func invokeSiteFunction(slug: String, args: [CmsJSON]) -> CmsFormEvalState {
        guard let fn = functions[slug] else {
            return .error("Function \"fn.\(slug)\" is not defined on this site.")
        }
        let bound: [String: CmsJSON]
        switch CmsFunctionRunner.bindPositionalInputs(fn, args: args) {
        case .failure(let err): return .error(err.message)
        case .success(let b): bound = b
        }
        guard let functionCache else {
            return .pending
        }
        let key = CmsFunctionRunner.cacheKey(siteRevision: siteRevision, fn: fn, boundInput: bound)
        if let cached = functionCache.get(key) {
            return cached
        }
        onMissingFunctionCall?(PendingFunctionCall(cacheKey: key, fn: fn, input: bound))
        return .pending
    }

    /// A list input's items; a set of days' days, one item each (so `count` counts them).
    private func items(_ name: String) -> [[String: CmsJSON]] {
        if input(name)?.type == "dates", case .text(let t)? = draft[name] {
            return CmsDateSets.value(itemField: nil, .string(t)).map { ["day": .string($0)] }
        }
        return CmsActionForm.listItems(draft[name])
    }

    /// A name's tri-state (`value` / `pending` / `error`).
    ///
    /// A computed value often uses another, which uses another, and all of them are on the stack at once: half a megabyte is
    /// all there is on a background thread. So what nests (here, `number` and `CmsFormScope`) holds next to nothing, and
    /// whatever looks at an input, a large record, is a function of its own that calls nothing further (24 December 2026:
    /// seven deep, at 43 KB each, ended an app as somebody opened a form).
    public func state(_ name: String, depth: Int = 0) -> CmsFormEvalState {
        guard let written = computed.first(where: { $0.name == name })?.expr else { return entered(name) }
        guard depth < 16 else { return .value(.blank) }
        guard let expr = CmsFormExpr.parse(written) else {
            return written.contains("fn.") ? .error("Invalid expression in \"\(name)\".") : .value(.blank)
        }
        return scope(depth: depth + 1).evaluateState(expr)
    }

    /// What was typed or chosen, for a name that isn't computed.
    @inline(never)
    private func entered(_ name: String) -> CmsFormEvalState {
        if let n = enteredNumber(name) { return .value(.number(n)) }
        if let dot = name.firstIndex(of: "."), has(name[..<dot]) {
            let v = chosenRow(String(name[..<dot]))?[String(name[name.index(after: dot)...])]
            return .value(v.map { CmsCards.text($0) }.map { $0.isEmpty ? CmsFormValue.blank : .text($0) } ?? .blank)
        }
        if case .text(let t)? = draft[name], !t.isEmpty, input(name)?.type != "dates" { return .value(.text(t)) }
        // A moment is the text the web's own field holds: the day and the time on the viewer's clock.
        if case .date(let d?)? = draft[name] {
            let control = input(name).map { CmsActionForm.control(for: $0) }
            return .value(.text(CmsActionForm.formatter(control == .date ? "yyyy-MM-dd" : control == .time ? "HH:mm" : "yyyy-MM-dd'T'HH:mm", .current).string(from: d)))
        }
        return .value(.blank)
    }

    /// What a layout on the form reads, as a card's reads its row: every input and computed value by its name, and after a point the columns of
    /// what is chosen in one, its `label` among them. One with nothing in it isn't there.
    public var row: [String: CmsJSON] {
        var row: [String: CmsJSON] = [:]
        func put(_ name: String) {
            if let raw = rawJSON(name) { row[name] = raw; return }
            switch value(name) {
            case .number(let n): row[name] = .number(n)
            case .text(let t): row[name] = .string(t)
            case .blank: break
            }
        }
        for input in inputs {
            put(input.name)
            for (column, value) in chosenRow(input.name) ?? [:] { row[input.name + "." + column] = value }
            guard row[input.name + ".label"] == nil, let chosen = row[input.name]?.stringValue,
                  let label = input.options?.choices.first(where: { $0.value == chosen })?.label else { continue }
            row[input.name + ".label"] = .string(label)
        }
        for def in computed { put(def.name) }
        return row
    }

    /// Every computed name's tri-state (`value` / `pending` / `error`).
    public var computedStates: [String: CmsFormEvalState] {
        var out: [String: CmsFormEvalState] = [:]
        for def in computed {
            out[def.name] = state(def.name)
        }
        return out
    }

    /// Collects any uncached `fn.<slug>(...)` calls across all computed expressions.
    public func pendingFunctionCalls() -> [PendingFunctionCall] {
        var missingByKey: [String: PendingFunctionCall] = [:]
        var order: [String] = []
        let probe = CmsFormValues(
            inputs: inputs,
            computed: computed,
            draft: draft,
            chosenRow: chosenRow,
            functions: functions,
            siteRevision: siteRevision,
            functionCache: functionCache,
            onMissingFunctionCall: { call in
                if missingByKey[call.cacheKey] == nil {
                    missingByKey[call.cacheKey] = call
                    order.append(call.cacheKey)
                }
            }
        )
        for def in computed {
            _ = probe.state(def.name)
        }
        return order.compactMap { missingByKey[$0] }
    }

    /// Resolves all reachable `fn.<slug>(...)` calls off the main thread into `functionCache`.
    @discardableResult
    public func resolveAllFunctions() async -> [String: CmsFormEvalState] {
        guard let functionCache else { return computedStates }
        for _ in 0..<16 {
            let missing = pendingFunctionCalls()
            if missing.isEmpty { break }
            for call in missing {
                let outcome = await CmsFunctionRunner.evaluate(call.fn, namedInputs: call.input)
                functionCache.set(call.cacheKey, outcome)
            }
        }
        return computedStates
    }

    /// A name's value: a computed value's (a number or text), else its number, else its text.
    public func value(_ name: String, depth: Int = 0) -> CmsFormValue {
        state(name, depth: depth).formValue
    }

    public func moment(_ name: String) -> Date? {
        if case .date(let d)? = draft[name] { return d }
        return nil
    }

    /// A name's number: an input's, a computed value's, or a chosen option's column.
    public func number(_ name: String, depth: Int = 0) -> Double? {
        guard let written = computed.first(where: { $0.name == name })?.expr else { return enteredNumber(name) }
        guard depth < 16, let expr = CmsFormExpr.parse(written) else { return nil }
        return scope(depth: depth + 1).value(expr).number
    }

    @inline(never)
    private func typedNumber(_ text: String, in name: String) -> Double? { CmsTypedAmount.number(text, format: input(name)?.validation?.format) }

    @inline(never)
    private func enteredNumber(_ name: String) -> Double? {
        if let dot = name.firstIndex(of: "."), has(name[..<dot]) {
            let column = String(name[name.index(after: dot)...])
            return CmsFormScope.number(chosenRow(String(name[..<dot]))?[column])
        }
        switch draft[name] {
        case .text(let t)?: return typedNumber(t, in: name)
        case .bool(let b)?: return b ? 1 : 0
        case .list(let items, _)?: return Double(items.count)
        case .tags(let items)?: return Double(items.count)
        default: return nil
        }
    }

    /// A slot's text: a computed value or number in its format, a moment, a
    /// truth, a chosen option's column, or an input's own text.
    public func text(_ name: String, format: String?) -> String {
        if let def = computed.first(where: { $0.name == name }) {
            var state = state(name)
            if case .pending = state, let last = settled[name] { state = last }
            // A computed value that is text shows as it is, but for the times in it (`clock`).
            if case .text(let t) = state.formValue, Double(t) == nil { return CmsFormText.show(number: nil, text: t, format: format ?? def.format) }
            return CmsFormText.show(number: state.formValue.number, format: format ?? def.format)
        }
        if let dot = name.firstIndex(of: "."), has(name[..<dot]) {
            let value = chosenRow(String(name[..<dot]))?[String(name[name.index(after: dot)...])]
            if let n = CmsFormScope.number(value), format != nil { return CmsFormText.show(number: n, format: format) }
            return value.map { CmsFormText.show(number: nil, text: CmsCards.text($0), format: format) } ?? ""
        }
        switch draft[name] {
        case .date(let d)?: return d.map { CmsFormText.show(number: nil, moment: $0, format: format) } ?? ""
        case .bool(let b)?: return CmsFormText.show(number: nil, truth: b, text: b ? "Yes" : "No", format: format)
        case .text(let t)?:
            if let format, let n = Double(t) { return CmsFormText.show(number: n, format: format) }
            return CmsFormText.show(number: nil, text: t, format: format)
        case .list(let items, _)?: return "\(items.count)"
        case .tags(let items)?: return items.joined(separator: ", ")
        default: return ""
        }
    }

    public func fill(_ template: String) -> String {
        CmsFormText.fill(template) { text($0, format: $1) }
    }

    /// A summary's line in words, ready to draw.
    public struct SummaryLine: Equatable {
        public var label: String
        public var detail: String?
        public var amount: String
        public var input: String?
    }

    /// A summary's lines as they stand: one whose `when` doesn't hold is left out.
    public func summary(_ lines: [CmsFormDef.Line]) -> [SummaryLine] {
        lines.filter { holds($0.when) }.map {
            SummaryLine(label: fill($0.label), detail: $0.detail.flatMap(fillComplete), amount: fill($0.amount), input: $0.input)
        }.filter { !$0.label.isEmpty || $0.detail != nil || !$0.amount.isEmpty }
    }

    /// Whether a condition holds, for an input or a computed value.
    public func holds(_ rule: CmsShowWhen?) -> Bool {
        rule.map { CmsFormSteps.holds($0, .string(shown($0.input))) } ?? true
    }

    /// A name's text as it was entered or worked out, a moment as it is sent.
    private func shown(_ name: String) -> String {
        if case .date(let d?)? = draft[name] { return CmsActionForm.timestampString(d) }
        if case .list(let items, _)? = draft[name] { return items.isEmpty ? "" : String(items.count) }
        if case .bool(let b)? = draft[name] { return b ? "true" : "false" }
        return text(name, format: nil)
    }

    /// The template filled, or nil while any of its slots fills blank (a
    /// summary line's detail is hidden then, as on the web).
    public func fillComplete(_ template: String) -> String? {
        var blank = false
        let text = CmsFormText.fill(template) { name, format in
            let t = self.text(name, format: format)
            if t.isEmpty { blank = true }
            return t
        }
        return blank ? nil : text
    }

    /// An item of a list input as its `itemLabel` reads it.
    public static func itemText(_ template: String?, item: [String: CmsJSON], fields: [CmsActionInputDef]) -> String {
        guard let template, !template.isEmpty else {
            // The web's reading: the visible fields joined with " · ", a
            // duration in words, a true truth as its label (a false one left out).
            return fields.filter { $0.hidden != true }.compactMap { f -> String? in
                guard let v = item[f.name], v != .null else { return nil }
                if f.type == "boolean" { return CmsFormScope.truth(v) ? f.displayLabel : nil }
                if f.type == "integer", let unit = f.unit, let n = CmsFormScope.number(v) {
                    return CmsFormText.durationWords(unit == "seconds" ? n / 60 : n)
                }
                let text = CmsCards.text(v)
                return text.isEmpty ? nil : text
            }.joined(separator: " · ")
        }
        return CmsFormText.fill(template) { name, format in
            let v = item[name]
            // A duration in seconds reads as minutes for the `duration` format.
            let perMinute: Double = fields.first { $0.name == name }?.unit == "seconds" ? 60 : 1
            switch v {
            case .bool(let b)?: return CmsFormText.show(number: nil, truth: b, text: b ? "Yes" : "No", format: format)
            case .number(let n)?:
                let time = format == "duration" || format == "durationHours" || format == "durationMinutes"
                return CmsFormText.show(number: time ? n / perMinute : n, format: format)
            default:
                if let format, let n = CmsFormScope.number(v) { return CmsFormText.show(number: n, format: format) }
                if let format, format.contains(";") { return CmsFormText.show(number: nil, truth: CmsFormScope.truth(v), format: format) }
                return v.map { CmsFormText.show(number: nil, text: CmsCards.text($0), format: format) } ?? ""
            }
        }
    }
}
