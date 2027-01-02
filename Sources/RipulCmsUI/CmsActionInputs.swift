import Foundation

// MARK: - The action contract (mirror of packages/shared-types/src/cmsActions.ts)

/// A mutation's action contract, as much of it as a form needs: the inputs a
/// person is asked for before an action button runs it.
public struct CmsActionConfigDef: Codable, Equatable {
    public var enabled: Bool?
    public var operation: String?
    public var inputs: [CmsActionInputDef]?
    /// The record form's layout, and its computed values.
    public var form: CmsFormDef?
    public var computed: [CmsComputedDef]?
    /// After a success: a countdown, a summary, a page (CmsMutationAfter).
    public var after: CmsJSON?
    /// Declarative offline queuing, temporary ID chaining, and optimistic cached-query overlays.
    public var offline: CmsJSON?
    /// It is paid for before it runs (CmsPayments.swift). The server works out what is due; the app only has to know that it is.
    public var payment: CmsJSON?

    /// The button that saves, where the form gives it no words of its own.
    var usualSubmitLabel: String { payment == nil ? "Save" : "Continue to payment" }

    private enum CodingKeys: String, CodingKey { case enabled, operation, inputs, form, computed, after, offline, payment }

    /// Lenient: an input that does not decode is dropped, not the contract.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try? c.decodeIfPresent(Bool.self, forKey: .enabled)
        operation = try? c.decodeIfPresent(String.self, forKey: .operation)
        if let raw = try? c.decodeIfPresent([CmsJSON].self, forKey: .inputs) {
            inputs = raw.compactMap { item in
                guard let data = try? JSONEncoder().encode(item) else { return nil }
                return try? JSONDecoder().decode(CmsActionInputDef.self, from: data)
            }
        }
        form = try? c.decodeIfPresent(CmsFormDef.self, forKey: .form)
        after = try? c.decodeIfPresent(CmsJSON.self, forKey: .after)
        offline = try? c.decodeIfPresent(CmsJSON.self, forKey: .offline)
        payment = try? c.decodeIfPresent(CmsJSON.self, forKey: .payment)
        if let raw = try? c.decodeIfPresent([CmsJSON].self, forKey: .computed) {
            computed = raw.compactMap { item in
                guard let o = item.objectValue, let name = o.string("name"), let expr = o.string("expr") else { return nil }
                return CmsComputedDef(name: name, expr: expr, format: o.string("format"))
            }
        }
    }

    public init(enabled: Bool? = nil, operation: String? = nil, inputs: [CmsActionInputDef]?,
                after: CmsJSON? = nil, offline: CmsJSON? = nil) {
        self.enabled = enabled
        self.operation = operation
        self.inputs = inputs
        self.after = after
        self.offline = offline
    }
}

/// `CmsActionInput`: one value the action takes.
public struct CmsActionInputDef: Codable, Equatable, Identifiable {
    public var name: String
    public var label: String?
    public var description: String?
    /// string, integer, float, boolean, date, timestamp, json, blob.
    public var type: String
    public var required: Bool?
    public var nullable: Bool?
    public var defaultValue: CmsJSON?
    /// Date-only defaults use the viewer's calendar at the time the form opens.
    /// A literal default or the value on an existing record takes precedence.
    public var defaultOffset: DateOffset?
    /// Inclusive last day, relative to today in the viewer's calendar.
    public var maximumDateOffset: DateOffset?

    /// A day years from today, such as a date of birth: chosen on wheels, as iOS asks for one, where a calendar opens on a month to be
    /// paged from.
    var isYearsAway: Bool {
        type == "date" && [defaultOffset, maximumDateOffset].contains { $0.map { $0.unit == "year" && abs($0.value) >= 5 } == true }
    }

    var confirmsDay: Bool {
        type == "date" && (maximumDateOffset != nil || (startEmpty == true && defaultOffset != nil))
    }

    /// Opening an empty picker suggests a day. Only Done supplies a value.
    func dayPickerDates(now: Date = Date(), calendar: Calendar = CmsCalendar.current) -> (suggestion: Date, latest: Date?) {
        let suggested = defaultOffset?.resolve(from: now, calendar: calendar) ?? calendar.startOfDay(for: now)
        let latest = maximumDateOffset?.resolve(from: now, calendar: calendar)
        return (min(suggested, latest ?? suggested), latest)
    }

    public struct DateOffset: Codable, Equatable {
        public let unit: String
        public let value: Int

        func resolve(from now: Date, calendar: Calendar) -> Date? {
            let part: Calendar.Component
            switch unit {
            case "day": part = .day
            case "month": part = .month
            case "year": part = .year
            default: return nil
            }
            guard (-3650...3650).contains(value) else { return nil }
            return calendar.date(byAdding: part, value: value, to: calendar.startOfDay(for: now))
        }
    }
    /// A required date, time or timestamp can wait for an explicit choice.
    public var startEmpty: Bool? = nil
    /// A timestamp whose day says nothing, as in hours kept to use again: only its time is shown and asked. It still holds a day,
    /// so that another can come `after` it and a list can measure between them (`CmsTimeOnly`).
    public var timeOnly: Bool? = nil
    var asksTimeOnly: Bool { type == "time" || (type == "timestamp" && timeOnly == true) }
    /// For a date in its own form card, the bound record field supplying
    /// labelled dates, a custom calendar range and optional explanatory copy.
    public var dateChoicesFrom: String?
    /// When the caller supplies an ISO date here, open an empty floating timestamp picker on that day.
    public var pickerDayFrom: String? = nil
    public var options: CmsColumnOptions?
    public var validation: CmsColumnValidation?
    public var conditional: CmsColumnConditional?
    public var optionsQuery: CmsActionOptionsQuery?
    /// This input must come after another input of the action: an end after
    /// its start (dates, timestamps, numbers; an equal value is refused).
    public var after: CmsActionAfter?
    /// Cross-field inclusive lower bound (`>=` another input's value).
    public var minFrom: CmsActionAfter? = nil
    /// Cross-field inclusive upper bound (`<=` another input's value).
    public var maxFrom: CmsActionAfter? = nil
    /// On a day-of-month grid, the dates it shows in place of 1 to 31.
    public var dayRange: CmsDayRange?
    /// Optional inline help icon opening an explanation alert/link.
    public var helpAction: CmsInputHelpAction? = nil
    // The record form (docs/plans/cms-record-form.md):
    /// Tile, headline or underline. A compact dropdown places its label beside the selection.
    /// On a string, decimal requests a decimal pad while preserving the exact
    /// text for validation (including trailing digits and the local separator).
    /// On a summary line, amountPrompt edits a nonnegative two-decimal amount in an alert.
    /// On a boolean, checkbox places the control before the label in a tappable row.
    /// "circle" gives a row of toggles or one inline choice short labels and full accessible names.
    /// "inlineValue" pairs a label with a number, menu or time, "plain" omits a number's visible label.
    /// "system" requests the platform's segmented picker, "track" a white segment on a grey track, which isn't
    /// drawn while there is one choice. "stepper" changes a whole number one at a time between its bounds.
    /// "header" draws a dropdown as the record's heading: its picture, the label over what is chosen, and `badge`.
    public var look: String? = nil
    /// On a `header` choice, a chip at its end for one of the record's own columns:
    /// `{ column, values: { <value>: { text, color } } }`. A value with no entry shows none.
    public var badge: CmsJSON? = nil
    /// On a dropdown: with nothing chosen and more than one to choose from, its list opens with the form, once.
    public var autoOpen: Bool? = nil
    /// Placeholder text shown inside empty text, markdown, or tags inputs (falls back to `description`), and on a dropdown with nothing chosen.
    public var placeholder: String? = nil
    /// Lines of a longer text that begin with this are somebody else's ("Employer: "). They are shown over the field and stay in the
    /// text as they are.
    public var keptLines: String? = nil
    /// Optional leading icon key (CMS nav icon key or SF Symbol name) for labeled inputs, tag fields, and property tiles.
    public var icon: String? = nil
    /// Render text or tags in a monospace/code font (paths, SHAs, repository keys).
    public var monospace: Bool? = nil
    /// For `markdown` inputs: show the built-in template picker in rich editors.
    public var showTemplates: Bool? = nil
    /// Quick-pick suggestion chips shown below free-text or tags inputs.
    public var suggestions: [String]? = nil
    /// `buttons` offers presets above an editable number. Display labels never replace the submitted values.
    public var suggestionLabels: [String: String]?
    /// `menu` keeps a number editable beside preset values. `list` gives each suggestion a row.
    public var suggestionStyle: String?
    public var suggestionsTitle: String?
    /// A text that is an address: places are suggested as it is typed (`CmsAddressField.swift`).
    public var address: CmsAddressInput? = nil
    /// A list of events picked from the person's own calendar (`CmsPhoneCalendarList.swift`).
    public var phoneCalendar: CmsPhoneCalendarSpec? = nil
    /// A switch for whether this one has a copy in the person's own calendar (`portalConfig.calendarCopies`).
    public var calendarCopy: CmsCalendarCopyInput? = nil
    public var prefix: String?
    public var suffix: String?
    /// The input or computed value that holds this number's prefix, such as the account's currency sign.
    public var prefixFrom: String?
    /// A number's second mode: a small button beside it flips a boolean input of the form and clears what was typed,
    /// such as "£/hr" beside a multiplier. Choosing one of the suggested values turns it off again.
    public var toggle: CmsInputToggle?
    /// For numeric record fields in review mode, show the formatted value
    /// in place of the editor and its affixes. Editing keeps the raw number.
    public var reviewFormat: String?
    /// A text input's tile, drawn from what two choices of the form hold now: `{ icon, color }`, their names.
    public var tile: CmsInputTile?
    /// The label's colour, a palette role, on a raised card.
    public var labelColor: String?
    /// Dynamic quick-pick suggestions read from a saved query column for free-text or tags inputs.
    public var suggestionsQuery: CmsActionSuggestionsQuery? = nil
    /// A date pattern for a moment tile, or a short hint below an underlined number.
    public var detail: String? = nil
    /// Text over several lines.
    public var multiline: Bool? = nil
    /// A choice from a query: a picture beside each choice, from this column
    /// (`image: { chain }` as a list row's picture).
    public var imageColumn: String? = nil
    public var image: CmsJSON? = nil
    /// `type: 'list'`: each item's fields, how an item reads, the add button's words.
    public var fields: [CmsActionInputDef]? = nil
    public var itemLabel: String? = nil
    public var addLabel: String? = nil
    /// `type: 'list'`: an item's row as a sentence over its fields (`CmsFormValues.itemSentence`), what stands at
    /// the row's end, the values worked out for it per item, and which items may be taken away.
    public var itemTemplate: String? = nil
    public var itemPreviewTemplate: String? = nil
    public var itemComputed: [String: String]? = nil
    public var allowRemoveWhen: CmsShowWhen? = nil
    /// A named native editor registered by the host for an array of draft items.
    public var listEditor: String?
    /// Ordered options and submenus for an amount list. Decode at the editor
    /// so an invalid presentation never drops a list from the form draft.
    public var amountMenu: CmsJSON?
    /// The photos and files kept with the record: beside a compact, multiline field, or, on a `file` or `image` input, in place of one.
    public var attachments: CmsInputAttachments?
    /// Its files are kept with the record (`attachments`), so it has no answer of its own and nothing is sent for it.
    var keepsFiles: Bool { attachments != nil && ["file", "image"].contains(type) }
    /// For a non-empty selection, replace {count} with the number of rows.
    public var listSubmitLabel: String?
    /// Inclusive lower bound for a date, e.g. a one-day range is valid.
    public var minimumDateFrom: String?
    /// A tile that manages a list of durations inside the current form.
    public var durationList: CmsDurationList?
    /// Repeatable rows with independent start, end, dates and optional durations.
    public var timeRanges: CmsTimeRanges?
    /// An existing record can save a replacement list separately from the rest of the form.
    public var listSave: CmsListSaveSpec?
    /// A list's removed items sent as `{ id, <flag>: true }` (Rails' `_destroy`).
    public var removedItems: CmsRemovedItems? = nil
    /// An integer duration: `seconds` or `minutes`, shown and edited as hours and minutes.
    public var unit: String? = nil
    /// Sent with its `defaultValue`, never shown.
    public var hidden: Bool? = nil
    /// Never kept with a form that is left to finish later, as a password never is (`CmsKeptForms.neverKept`).
    public var `private`: Bool? = nil
    /// Keep a value supplied by the record visible but fixed in its editor.
    public var lockWhenBound: Bool?
    /// Sends a computed value (the only way one is sent).
    public var fromComputed: String? = nil
    /// A date or timestamp's picker: `sheet`, `floating` or `inline` (wins over `form.picker`).
    public var picker: String? = nil
    // Steps, conditions and choices (docs/plans/cms-add-job.md):
    /// Shown only while another input holds a value; not shown is not required and not sent.
    public var showWhen: CmsShowWhen? = nil
    /// Non-editable while another input matches this condition; value stays visible and submitted.
    public var readOnlyWhen: CmsShowWhen? = nil
    /// `{ entitlement, source?, placement?, grantedBy? }`: for somebody whose plan doesn't have it the field shows locked
    /// (`unavailable: { label, symbol }`) and a tap opens the site's paywall. With nothing in it, it isn't required and isn't
    /// sent. What a record already has in it stays in sight and is sent as it was.
    public var needs: CmsJSON? = nil
    public var unavailable: CmsJSON? = nil
    /// How a choice is offered: `menu`, a pushed `list`, or `inline` rows.
    public var choiceStyle: String? = nil
    /// An iOS list choice in a record form may open a full-screen search instead of pushing.
    public var choicePresentation: String? = nil
    /// A choice list with a search field.
    public var searchable: Bool? = nil
    // A set of days (docs/plans/cms-sick-holiday.md; CmsDateSets):
    /// `type: "dates"`: the two date inputs whose days, inclusive, can be chosen.
    public var range: CmsDateRange? = nil
    /// `type: "dates"`: what a new range starts with, `all` its days or `none`.
    public var defaultSelection: String? = nil
    /// `type: "dates"`: each day sent, and read from a row, as `{ <itemField>: day }`.
    public var itemField: String? = nil
    /// Optional "choice.column" containing unavailable days for a floating dates picker.
    public var excludedDaysFrom: String?
    /// The source includes this record's own days. Offer those again only
    /// while the original choice that owns the dates remains selected.
    public var allowOriginalDays: Bool?
    /// Shown on an unavailable day tap or when a different choice conflicts with selected dates.
    public var excludedDaysMessage: String?
    /// `type: "file" | "image"`: the kinds taken (`image/*,.pdf`), the most megabytes (20 unless set), the most pixels a picture
    /// is across (1600 unless set) and the camera opened at once (`user` in front, `environment` on the back).
    public var accept: String? = nil
    public var maxSizeMb: Double? = nil
    public var maxDimension: Double? = nil
    public var capture: String? = nil
    /// A text or a choice read from a barcode or QR code: `true`, or `{ formats, column, auto }` (`CmsScan`).
    public var scan: CmsJSON? = nil
    /// `type: "rating"`: how many steps, what they are drawn as and their words.
    var rating: CmsRating? = nil
    /// `type: "location"`: a radius round the place, on a slider.
    public var showRadius: Bool? = nil
    /// Graceful degradation hint when an older binary does not know `type`
    /// (`multiline`, `text`, or `readonly` preserving the original value on save).
    public var fallbackType: String? = nil

    public var id: String { name }
    public var displayLabel: String { (label?.isEmpty == false ? label : nil) ?? name }
    var isRequired: Bool { required == true }
    var usesDecimalPad: Bool { type == "float" || (type == "string" && look == "decimal") }

    public init(name: String, label: String? = nil, description: String? = nil, type: String,
                required: Bool? = nil, nullable: Bool? = nil, defaultValue: CmsJSON? = nil,
                options: CmsColumnOptions? = nil, validation: CmsColumnValidation? = nil,
                conditional: CmsColumnConditional? = nil, optionsQuery: CmsActionOptionsQuery? = nil,
                after: CmsActionAfter? = nil) {
        self.name = name; self.label = label; self.description = description; self.type = type
        self.required = required; self.nullable = nullable; self.defaultValue = defaultValue
        self.options = options; self.validation = validation; self.conditional = conditional
        self.optionsQuery = optionsQuery
        self.after = after
    }
}

/// `CmsActionInputDef.toggle`: the boolean input it flips and the button's words.
public struct CmsInputToggle: Codable, Equatable {
    public var input: String
    public var label: String

    public init(input: String, label: String) { self.input = input; self.label = label }
}

/// `CmsActionInputDef.calendarCopy`: which kind of copy it is about (the first, unless named), and the input with the record's key.
public struct CmsCalendarCopyInput: Codable, Equatable {
    public var copies: String?
    public var key: String?

    public init(copies: String? = nil, key: String? = nil) { self.copies = copies; self.key = key }
}

/// A picture beside a text input: the icon and the colour chosen by two other inputs of the form.
public struct CmsInputTile: Codable, Equatable {
    public var icon: String?
    public var color: String?
}

/// Inline help popover/alert attached to a form input (`helpAction`).
public struct CmsInputHelpAction: Codable, Equatable {
    public var title: String?
    public var body: String?
    public var url: String?
    public var linkLabel: String?

    public init(title: String? = nil, body: String? = nil, url: String? = nil, linkLabel: String? = nil) {
        self.title = title; self.body = body; self.url = url; self.linkLabel = linkLabel
    }
}

/// A list input's `removedItems`: the flag a removed item is sent with.
public struct CmsRemovedItems: Codable, Equatable {
    public var flag: String
}

/// `CmsActionInput.after`: the other input's name, or `{ input, message }`.
public struct CmsActionAfter: Codable, Equatable {
    public var input: String
    public var message: String?
    /// On a floating timestamp tile, propose the earlier time and check the
    /// pair on Done. A supplied missing-end alert can also be shown on Save.
    public var checkOnPick: Bool?
    public var missingStartMessage: String?
    public var missingEndMessage: String?
    /// What becomes of this moment as the one before it is moved. Unset, it moves as far, so the length between them stays, as in
    /// Apple's Calendar. `needed`: it stays where it is, as in a time sheet, unless the other goes on past it, or to another day by six hours or
    /// more (less is the same one with its start put right, across midnight), or so early that what was a day long at most would be longer.
    public var carry: String?

    /// This moment, once the one it comes after has been moved.
    func moved(_ own: Date, from previous: Date, to next: Date, calendar: Calendar = CmsCalendar.current) -> Date {
        let along = own.addingTimeInterval(next.timeIntervalSince(previous))
        guard carry == "needed" else { return along }
        // One that wasn't after the other has no length to keep: it is wrong already, and moving it would hide that.
        guard own.timeIntervalSince(previous) >= 60 else { return own }
        let day = 86_400.0
        let isAnother = !calendar.isDate(next, inSameDayAs: previous) && abs(next.timeIntervalSince(previous)) >= day / 4
        let isTooLong = own.timeIntervalSince(next) > day && own.timeIntervalSince(previous) <= day
        let isPast = calendar.compare(next, to: own, toGranularity: .minute) != .orderedAscending
        return isPast || isAnother || isTooLong ? along : own
    }

    public init(input: String, message: String? = nil, checkOnPick: Bool? = nil,
                missingStartMessage: String? = nil, missingEndMessage: String? = nil) {
        self.input = input
        self.message = message
        self.checkOnPick = checkOnPick
        self.missingStartMessage = missingStartMessage
        self.missingEndMessage = missingEndMessage
    }

    private enum CodingKeys: String, CodingKey { case input, message, checkOnPick, missingStartMessage, missingEndMessage, carry }

    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            input = name
            message = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input = try c.decode(String.self, forKey: .input)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        checkOnPick = try? c.decodeIfPresent(Bool.self, forKey: .checkOnPick)
        missingStartMessage = try? c.decodeIfPresent(String.self, forKey: .missingStartMessage)
        missingEndMessage = try? c.decodeIfPresent(String.self, forKey: .missingEndMessage)
        carry = try? c.decodeIfPresent(String.self, forKey: .carry)
    }
}

/// Where the moments that come after another were, before somebody began to move it. A picker's wheel stops at hours on its way, and an end is
/// worked out from where both stood at first, not from the last hour the wheel stopped at: 9 to 18 gives the same whether or not by way of 14.
struct CmsCarriedMoments {
    private struct Move { var start: Date, own: Date, now: Date }
    private var moves: [String: Move] = [:]

    /// `own`, once the moment before it has gone from `previous` to `next`.
    mutating func move(_ name: String, _ own: Date, by rule: CmsActionAfter, from previous: Date, to next: Date,
                       calendar: Calendar = CmsCalendar.current) -> Date {
        // One changed since by other hands begins again from there.
        var move = moves[name].flatMap { $0.now == own ? $0 : nil } ?? Move(start: previous, own: own, now: own)
        move.now = rule.moved(move.own, from: move.start, to: next, calendar: calendar)
        moves[name] = move
        return move.now
    }

    /// The picker has closed: what it left is where the next move begins.
    mutating func settle() { moves = [:] }
}

/// Choices read from a saved query, run as the signed-in member.
public struct CmsActionOptionsQuery: Codable, Equatable {
    public var querySlug: String
    public var valueColumn: String
    public var labelColumn: String?
    /// A picture beside each choice: this column, through `image: { chain }`
    /// as a list row's picture.
    public var imageColumn: String? = nil
    public var image: CmsJSON? = nil
    /// A row can supply a local badge for both the selected value and its menu.
    /// An icon is an SF Symbol, a nav icon key or a registered badge image.
    public var iconColumn: String? = nil
    public var colorColumn: String? = nil
    /// A line under each choice's label.
    public var descriptionColumn: String? = nil
    /// The query's params as templates over the form's values; the list waits until each has one.
    public var params: [String: String]? = nil
    /// Choices a person can add to.
    public var create: CmsOptionsCreate? = nil
    /// `pick`: one choice is made for the person and hidden; none hides the
    /// input and sends nothing; several ask (`CmsFormSteps.whenOne`).
    /// `select` makes the sole choice but keeps the field visible.
    public var whenOne: String? = nil
    /// `"hide"`: shown only when there is something to choose; one or more
    /// are asked, never picked (`CmsFormSteps.whenOne`).
    public var whenNone: String? = nil
    /// A cell format for `descriptionColumn`'s value ("£#,##0.00": 12.5 → £12.50).
    public var descriptionFormat: String? = nil
    /// The empty choice an optional input offers ("None" when unset): its
    /// label, and a line under it, a template over the form (WAC's "Default rate").
    public var emptyChoice: EmptyChoice? = nil
    /// Inputs one choice also sets: an input's name → a column of the chosen
    /// row (`job_id: "id"`, `hourly_pay: "role.base_rate"`); an empty column clears it.
    public var fills: [String: String]? = nil
    /// Each choice's subtitle, a template over its row, when every slot has a value.
    public var description: String? = nil
    /// Column grouping related choices together in a dropdown menu.
    public var groupBy: String? = nil
    /// Column supplying a multi-item group header's label (falls back to `labelColumn` / group key).
    public var groupLabelColumn: String? = nil
    /// Column supplying each child row's label inside a multi-item group (falls back to `labelColumn`).
    public var itemLabelColumn: String? = nil
    /// Column for a line under a choice that is its group's only one: the role of a job that has one.
    public var singleDetailColumn: String? = nil
    /// Column rendered right-aligned on each selectable menu row beside the checkmark slot.
    public var trailingColumn: String? = nil
    /// Optional cell format pattern for `trailingColumn` (e.g. `"£#,##0.00"`).
    public var trailingFormat: String? = nil
    /// Optional column for the resting dropdown trigger title (falls back to `labelColumn`).
    public var triggerTitleColumn: String? = nil
    /// Optional column for the resting dropdown trigger subtitle; when set, blank keeps the trigger single-line.
    public var triggerSubtitleColumn: String? = nil
    /// Automatic default choice on a fresh form (`first` or `singleGroup`) while keeping the input visible.
    public var defaultChoice: String? = nil
    /// A choice that follows from what else is entered, until the person makes one of their own (`CmsFormSteps.suggested`).
    public var suggest: Suggest? = nil
    /// Choices that lead to another page instead.
    public var opens: Opens? = nil
    /// What a plan has to open (`CmsNeed`), for each choice by its own row: `grantedBy` names the column that lists what
    /// the row itself opens. One the person's plan doesn't have carries the input's `unavailable`. Picking it opens the
    /// paywall, and what was chosen stays.
    public var needs: CmsJSON? = nil

    /// A row with something in `column` leads to `page`: the form closes, unsaved, as it is chosen, by the person or for
    /// them. `params`, templates over the row, become the selected row of `query`.
    public struct Opens: Codable, Equatable {
        public var column: String
        public var page: String
        public var query: String?
        public var params: [String: String]?

        /// The record the page opens on, or nil for a row that stays in the form.
        func record(_ row: [String: CmsJSON]?) -> [String: CmsJSON]? {
            guard let row, let said = row[column], said != .bool(false), !CmsCards.text(said).isEmpty else { return nil }
            return CmsRecordFormRequest.values(templates: params ?? [:], row: row)
        }
    }

    /// The first row of `querySlug`, asked with `params` (templates over the form's values), is chosen, with its `fills`;
    /// none takes the last one back. `note` stands in for the input's description meanwhile.
    public struct Suggest: Codable, Equatable {
        public var querySlug: String
        public var params: [String: String]?
        public var valueColumn: String?
        public var fills: [String: String]?
        public var note: String?
    }

    public struct EmptyChoice: Codable, Equatable {
        public var label: String
        public var description: String?

        public init(label: String, description: String? = nil) {
            self.label = label
            self.description = description
        }
    }

    /// An option's subtitle (the web's `choiceDescription`): `description` filled
    /// from the row when every slot has a value, else `descriptionColumn`'s value,
    /// in `descriptionFormat`. A slot's or the column's format is a number
    /// pattern (`£#,##0.00`) or a date pattern (`HH:mm`, in the viewer's zone).
    public func describe(_ row: [String: CmsJSON]) -> String? {
        if let template = description, !template.isEmpty {
            var blank = false
            let text = CmsFormText.fill(template) { name, format in
                guard let v = row[name], v != .null, !CmsCards.text(v).isEmpty else { blank = true; return "" }
                if let format { return Self.formatted(v, format) }
                return CmsCards.text(v)
            }
            if !blank, !text.trimmingCharacters(in: .whitespaces).isEmpty { return text }
        }
        guard let column = descriptionColumn, let value = row[column] else { return nil }
        let text = descriptionFormat.map { Self.formatted(value, $0) } ?? CmsCards.text(value)
        return text.isEmpty ? nil : text
    }

    /// A value in a format, as the web's `applyFormatPattern`: a date pattern on
    /// a moment (`2026-11-01T17:36:00.000Z` with `HH:mm` is 17:36 in London), a
    /// number pattern on a number, anything else as written.
    static func formatted(_ value: CmsJSON, _ format: String) -> String {
        if !CmsFormatValue.isDatePattern(format), let n = CmsFormScope.number(value) {
            return CmsFormText.show(number: n, format: format)
        }
        return CmsFormatValue.apply(CmsCards.text(value), pattern: format)
    }

    /// The values a chosen row gives the inputs `fills` names (nil clears one), or all cleared with no row.
    public func fillValues(_ row: [String: CmsJSON]?) -> [String: String?] {
        var out: [String: String?] = [:]
        for (input, column) in fills ?? [:] {
            let text = row?[column].flatMap { $0 == .null ? nil : CmsCards.text($0) }
            out[input] = (text?.isEmpty ?? true) ? nil : text
        }
        return out
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        let x = a.flatMap { $0.isEmpty ? nil : $0 }, y = b.flatMap { $0.isEmpty ? nil : $0 }
        guard let x, let y else { return x == nil && y == nil }
        if let p = Double(x), let q = Double(y) { return p == q }
        return x == y
    }

    /// Which choice the form's values already describe (the web's `choiceForFills`).
    public func choice(forValues values: [String: String], rows: [[String: CmsJSON]]) -> String? {
        let entries = (fills ?? [:]).sorted { $0.key < $1.key }
        let filled = entries.filter { !Self.same(values[$0.key], nil) }
        guard !filled.isEmpty else { return nil }
        func text(_ row: [String: CmsJSON], _ column: String) -> String? { row[column].flatMap { $0 == .null ? nil : CmsCards.text($0) } }
        var matches = rows.filter { row in filled.allSatisfy { Self.same(text(row, $0.value), values[$0.key]) } }
        // None: match on the inputs whose column every row has (a job's, not its role's).
        if matches.isEmpty {
            let shared = filled.filter { entry in rows.allSatisfy { !Self.same(text($0, entry.value), nil) } }
            if !shared.isEmpty { matches = rows.filter { row in shared.allSatisfy { Self.same(text(row, $0.value), values[$0.key]) } } }
        }
        let best = matches.first { row in entries.allSatisfy { Self.same(text(row, $0.value), values[$0.key]) } } ?? matches.first
        return best.flatMap { text($0, valueColumn) }
    }

    private static func nonEmpty(_ value: CmsJSON?) -> String? {
        guard let value, value != .null else { return nil }
        let s = CmsCards.text(value).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Right-aligned value text for a choice row (`trailingColumn` + optional `trailingFormat`).
    public func trailing(_ row: [String: CmsJSON]) -> String? {
        guard let column = trailingColumn, let value = row[column], value != .null else { return nil }
        let raw = trailingFormat.map { Self.formatted(value, $0) } ?? CmsCards.text(value)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : raw
    }

    /// Resting trigger title & optional subtitle for a selected choice (the web's `choiceTriggerDisplay`).
    public func triggerDisplay(label: String, description: String?, row: [String: CmsJSON]) -> (title: String, subtitle: String?) {
        let title = triggerTitleColumn.flatMap { Self.nonEmpty(row[$0]) } ?? label
        if let subCol = triggerSubtitleColumn {
            return (title, Self.nonEmpty(row[subCol]))
        }
        return (title, description)
    }

    /// Organises flat choices into single selectable rows and multi-item groups (the web's `groupDropdownChoices`).
    public func groupChoices<Choice: Equatable>(
        _ choices: [Choice],
        label: (Choice) -> String,
        row: (Choice) -> [String: CmsJSON]
    ) -> [CmsGroupedChoice<Choice>] {
        guard let groupCol = groupBy, !groupCol.isEmpty else {
            return choices.map { .single(choice: $0, groupKey: nil) }
        }
        var buckets: [(key: String?, items: [Choice])] = []
        var indexByKey: [String: Int] = [:]
        for choice in choices {
            let key = Self.nonEmpty(row(choice)[groupCol])
            if let key {
                if let idx = indexByKey[key] {
                    buckets[idx].items.append(choice)
                } else {
                    indexByKey[key] = buckets.count
                    buckets.append((key: key, items: [choice]))
                }
            } else {
                buckets.append((key: nil, items: [choice]))
            }
        }
        var out: [CmsGroupedChoice<Choice>] = []
        for bucket in buckets {
            if bucket.key == nil || bucket.items.count == 1 {
                out.append(.single(choice: bucket.items[0], groupKey: bucket.key))
                continue
            }
            let key = bucket.key!
            let first = bucket.items[0]
            let firstRow = row(first)
            let headerLabel = groupLabelColumn.flatMap { Self.nonEmpty(firstRow[$0]) }
                ?? (label(first).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : label(first))
                ?? key
            out.append(.header(groupKey: key, label: headerLabel, representative: first))
            for choice in bucket.items {
                let childLabel = itemLabelColumn.flatMap { Self.nonEmpty(row(choice)[$0]) } ?? label(choice)
                out.append(.child(groupKey: key, label: childLabel, choice: choice))
            }
        }
        return out
    }

    /// The line under a choice that is its group's only one, when it says more than the choice's own label.
    public func singleDetail(label: String, row: [String: CmsJSON], groupKey: String?) -> String? {
        guard groupKey != nil, let text = singleDetailColumn.flatMap({ Self.nonEmpty(row[$0]) }) else { return nil }
        return text == label ? nil : text
    }

    public init(querySlug: String, valueColumn: String, labelColumn: String? = nil) {
        self.querySlug = querySlug; self.valueColumn = valueColumn; self.labelColumn = labelColumn
    }
}

/// One row in a grouped dropdown menu (`CmsActionOptionsQuery.groupChoices`).
public enum CmsGroupedChoice<Choice: Equatable>: Equatable {
    case single(choice: Choice, groupKey: String?)
    case header(groupKey: String, label: String, representative: Choice)
    case child(groupKey: String, label: String, choice: Choice)
}

extension CmsActionOptionsQuery {
    /// A long list of choices under its headings: those that follow one another with the same `groupBy` value, headed by
    /// `groupLabelColumn` or that value. One with none stands under no heading. Without `groupBy`, one list.
    func headed<Choice>(_ choices: [Choice], row: (Choice) -> [String: CmsJSON]) -> [(heading: String?, choices: [Choice])] {
        guard let groupBy, !groupBy.isEmpty else { return [(nil, choices)] }
        func text(_ value: CmsJSON?) -> String? { value.map { CmsCards.text($0) }.flatMap { $0.isEmpty ? nil : $0 } }
        var out: [(key: String?, heading: String?, choices: [Choice])] = []
        for choice in choices {
            let values = row(choice), key = text(values[groupBy])
            if let last = out.indices.last, out[last].key == key { out[last].choices.append(choice) }
            else { out.append((key, key == nil ? nil : groupLabelColumn.flatMap { text(values[$0]) } ?? key, [choice])) }
        }
        return out.map { ($0.heading, $0.choices) }
    }
}

/// Quick-pick suggestions read from a saved query's column for free-text or tags inputs.
public struct CmsActionSuggestionsQuery: Codable, Equatable {
    public var querySlug: String
    public var valueColumn: String
    public init(querySlug: String, valueColumn: String) {
        self.querySlug = querySlug
        self.valueColumn = valueColumn
    }
}

public struct CmsColumnChoice: Codable, Equatable {
    public var value: String
    public var label: String?
    /// Literal values suggested on selection, only for editable fields that are still blank.
    public var suggestions: [String: String]?
    /// A line under the choice's label (a record form's choice list).
    public var description: String? = nil
    /// Optional icon key (CMS nav icon key or SF Symbol name) for segmented controls and property tiles.
    public var icon: String? = nil
    /// Optional colour token (e.g. `color.error`, `color.warning`, `color.info`, `color.primary`) or CSS hex.
    public var color: String? = nil
    /// Draw a small coloured dot beside the choice label when `color` is set.
    public var dot: Bool? = nil
    /// The heading it stands under in a grid of many (`choiceStyle: "iconGrid"`).
    public var group: String? = nil
    public init(value: String, label: String? = nil, description: String? = nil,
                icon: String? = nil, color: String? = nil, dot: Bool? = nil, group: String? = nil) {
        self.value = value
        self.label = label
        self.description = description
        self.icon = icon
        self.color = color
        self.dot = dot
        self.group = group
    }
}

public struct CmsColumnOptions: Codable, Equatable {
    public var choices: [CmsColumnChoice]
    public var strict: Bool
    public init(choices: [CmsColumnChoice], strict: Bool) { self.choices = choices; self.strict = strict }

    private enum CodingKeys: String, CodingKey { case choices, strict }

    /// `strict` left out is false, as the web reads it. Required, an input
    /// whose choices didn't say (most written for a form) failed to decode and
    /// was dropped from the form, so the iPhone never asked for it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        choices = try c.decode([CmsColumnChoice].self, forKey: .choices)
        strict = try c.decodeIfPresent(Bool.self, forKey: .strict) ?? false
    }
}

public struct CmsColumnValidation: Codable, Equatable {
    public var format: String?
    public var pattern: String?
    public var min: Double?
    public var max: Double?
    public var minLength: Int?
    public var maxLength: Int?
    public var message: String?
    public init(format: String? = nil, pattern: String? = nil, min: Double? = nil, max: Double? = nil,
                minLength: Int? = nil, maxLength: Int? = nil, message: String? = nil) {
        self.format = format; self.pattern = pattern; self.min = min; self.max = max
        self.minLength = minLength; self.maxLength = maxLength; self.message = message
    }
}

public struct CmsColumnConditional: Codable, Equatable {
    public struct Case: Codable, Equatable {
        public var `in`: [String]
        public var options: CmsColumnOptions?
        public var validation: CmsColumnValidation?
        public var placeholder: String?
        /// What stands before and after a number while this case holds.
        public var prefix: String?
        public var suffix: String?
        public init(in values: [String], options: CmsColumnOptions? = nil, validation: CmsColumnValidation? = nil,
                    placeholder: String? = nil, prefix: String? = nil, suffix: String? = nil) {
            self.placeholder = placeholder
            self.prefix = prefix
            self.suffix = suffix
            self.in = values
            self.options = options
            self.validation = validation
        }
    }
    public var on: String
    public var cases: [Case]
    public init(on: String, cases: [Case]) { self.on = on; self.cases = cases }
}

// MARK: - The form's logic (mirror of src/cms/actions/actionInputForm.ts)

/// What an action button asks for before it runs a mutation, and the values
/// it sends: the native twin of the web's `actionInputForm.ts`, judged by the
/// same rules as `validateActionValues`.
public enum CmsActionForm {
    /// What is typed after a prefix that ends in punctuation is the rest of it, and stands straight after it: INV-2027-0004, @sam. A
    /// currency's sign keeps its room.
    static func prefixRunsOn(_ prefix: String) -> Bool { prefix.unicodeScalars.last.map(CharacterSet.punctuationCharacters.contains) ?? false }

    /// The choice styles an input can name.
    static let choiceStyles: Set<String> = ["menu", "list", "inline", "cards", "chips", "dropdown", "segmented", "dayOfMonthGrid", "iconGrid", "colorGrid", "times"]

    /// How a choice input is offered: its own `choiceStyle`, else the site's default
    /// (`theme.inputs.choiceStyle`), else nil (the renderer's own). Only an input
    /// with choices takes one. The web's `choiceStyleFor`, held to `cmsFormSteps.cases.json`.
    static func choiceStyle(_ input: CmsActionInputDef, themeInputs: CmsJSON?) -> String? {
        if input.choiceStyle == "dayOfMonthGrid" { return "dayOfMonthGrid" }
        guard input.options != nil || input.optionsQuery != nil else { return nil }
        if let own = input.choiceStyle, choiceStyles.contains(own) { return own }
        if let site = themeInputs?.objectValue?.string("choiceStyle"), choiceStyles.contains(site) { return site }
        return nil
    }

    /// The empty row an optional choice offers, first in every style (an inline
    /// list's first row, so a choice made can be taken back): its
    /// `optionsQuery.emptyChoice` (the line a template the form fills), else
    /// "None". A required input offers none. The web's `emptyChoiceFor`, held to
    /// `cmsFormSteps.cases.json`.
    static func emptyChoice(_ input: CmsActionInputDef) -> CmsActionOptionsQuery.EmptyChoice? {
        guard !input.isRequired else { return nil }
        if let own = input.optionsQuery?.emptyChoice, !own.label.isEmpty { return own }
        return CmsActionOptionsQuery.EmptyChoice(label: "None", description: nil)
    }

    public enum Control: Equatable { case text, multiline, markdown, tags, number, toggle, date, dateTime, choice, unsupported, list, duration, dates, time, file, rating, location }

    /// Static choices can suggest values for other editable inputs in this draft.
    /// Never write identifiers, calculated fields or an answer already entered.
    static func suggest(_ choice: CmsColumnChoice, in inputs: [CmsActionInputDef], draft: inout [String: Draft]) {
        for (name, suggestion) in choice.suggestions ?? [:] {
            guard let field = inputs.first(where: { $0.name == name }),
                  field.hidden != true, field.fromComputed == nil, field.optionsQuery == nil,
                  case .text(let current)? = draft[name], current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            switch control(for: field) {
            case .choice where field.options?.choices.contains(where: { $0.value == suggestion }) == true, .text:
                draft[name] = .text(suggestion)
            default: break
            }
        }
    }

    /// What a chosen row's `fills` puts in an input: yes or no in a tick box, money with its pennies, the words in any
    /// other (the web's `filledInputs`).
    static func filled(_ text: String?, _ input: CmsActionInputDef?) -> Draft {
        input?.type == "boolean" ? .bool(isYes(text)) : .text(shownAmount(text ?? "", format: input?.validation?.format))
    }

    private static func isYes(_ text: String?) -> Bool { ["true", "1", "yes"].contains((text ?? "").lowercased()) }

    /// What a choice somebody has just added (`optionsQuery.create`) fills once the list, read again, has its row: the inputs
    /// that are still blank. What has been typed since stays (the web's `lateFills`).
    static func lateFills(_ query: CmsActionOptionsQuery, row: [String: CmsJSON], inputs: [CmsActionInputDef],
                          draft: [String: Draft]) -> [String: Draft] {
        var out: [String: Draft] = [:]
        for (name, text) in query.fillValues(row) {
            guard let text else { continue }
            switch draft[name] {
            case nil, .text("")?, .bool(false)?: out[name] = filled(text, inputs.first { $0.name == name })
            default: continue
            }
        }
        return out
    }

    /// Input types understood by this version of the SDK.
    public static let knownInputTypes: Set<String> = [
        "string", "integer", "float", "boolean", "date", "timestamp", "time", "json", "blob", "list", "dates", "markdown", "tags",
        "file", "image", "rating", "location",
    ]

    /// What a control holds while the person edits.
    public enum Draft: Equatable {
        case text(String)
        case bool(Bool)
        case date(Date?)
        /// A tags input's deduplicated string chips.
        case tags([String])
        /// An unsupported input's original value, preserved untouched on Save, or a file's answer as the text that is saved
        /// (`CmsFileAnswer`): big enough that nothing here may read through it.
        case preserved(CmsJSON)
        /// A list input's items (each keeping its own keys), and the items
        /// removed that came with the record.
        case list([[String: CmsJSON]], removed: [[String: CmsJSON]])
    }

    public struct Issue: Equatable {
        public var field: String
        public var message: String
    }

    public struct Validation: Equatable {
        /// The values in the contract's formats: dates `YYYY-MM-DD`,
        /// timestamps ISO 8601 with the zone offset, numbers as numbers.
        public var values: [String: CmsJSON]
        /// Required inputs still blank.
        public var missing: [String]
        public var errors: [Issue]
        public var ready: Bool { missing.isEmpty && errors.isEmpty }

        /// The first of these inputs that is still blank, or can't be read.
        public func firstWanting(in order: [String]) -> String? {
            let wanting = Set(missing).union(errors.map(\.field))
            return order.first(where: wanting.contains)
        }

        /// Allows a tap to explain a missing end. The form is still incomplete
        /// and cannot proceed to its mutation.
        func missingEndAlert(_ inputs: [CmsActionInputDef]) -> String? {
            guard errors.isEmpty, missing.count == 1,
                  let end = inputs.first(where: { $0.name == missing[0] }), end.type == "timestamp",
                  let rule = end.after, rule.checkOnPick == true,
                  let start = values.string(rule.input), !start.isEmpty,
                  let message = rule.missingEndMessage, !message.isEmpty else { return nil }
            return message
        }
    }

    public static func control(for input: CmsActionInputDef) -> Control {
        if input.type == "list" { return .list }
        // A set of days: its draft is the days joined with commas.
        if input.type == "dates" { return .dates }
        if input.type == "markdown" { return .markdown }
        if input.type == "tags" { return .tags }
        if input.type == "file" || input.type == "image" { return .file }
        if input.type == "rating" { return .rating }
        if input.type == "location" { return .location }
        if !knownInputTypes.contains(input.type) {
            if input.fallbackType == "multiline" { return .multiline }
            if input.fallbackType == "text" { return .text }
            return .unsupported
        }
        if input.type == "integer", ["seconds", "minutes"].contains(input.unit ?? "") { return .duration }
        if input.multiline == true, input.type == "string" { return .multiline }
        if input.choiceStyle == "dayOfMonthGrid", (input.type == "integer" || input.type == "string") { return .choice }
        if input.optionsQuery != nil || (!(input.options?.choices.isEmpty ?? true) && input.type != "boolean") { return .choice }
        switch input.type {
        case "integer", "float": return .number
        case "boolean": return .toggle
        case "date": return .date
        case "timestamp": return .dateTime
        case "time": return .time
        case "json": return .multiline
        case "blob": return .unsupported
        default: return .text
        }
    }

    /// A file or a picture a record came with, as the text that is saved.
    static func fileDraft(_ raw: CmsJSON) -> Draft {
        switch raw {
        case .string(let text): return text.isEmpty ? .text("") : .preserved(raw)
        case .object: return CmsFileAnswer(raw).map { .preserved(.string($0.saved)) } ?? .text("")
        default: return .text("")
        }
    }

    /// A file input's answer; nil for none.
    static func fileAnswer(_ draft: Draft?) -> CmsJSON? { if case .preserved(let answer)? = draft { return answer } else { return nil } }

    /// Normalize a tags value (array, JSON array string, or comma-separated string) into deduplicated tags.
    public static func tagsValue(_ raw: CmsJSON?) -> [String] {
        guard let raw else { return [] }
        let items: [String]
        switch raw {
        case .array(let arr):
            items = arr.compactMap { el -> String? in
                switch el {
                case .string(let s): return s
                case .number(let n): return numberString(n)
                default: return nil
                }
            }
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return [] }
            if trimmed.hasPrefix("["),
               let data = trimmed.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String].self, from: data) { // main-thread-ok: tiny tag-array JSON string (<1KB) parsed on form open
                items = decoded
            } else {
                items = trimmed.split(separator: ",").map(String.init)
            }
        default:
            return []
        }
        var seen = Set<String>()
        var out: [String] = []
        for item in items {
            let cleaned = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted { out.append(cleaned) }
        }
        return out
    }

    /// The mutation's declared inputs that neither its `paramSources` nor the
    /// button's `paramMap` supply. Empty without a contract: the mutation
    /// runs exactly as before. Empty too when only hidden ones are left: a
    /// form of them has nothing on it to fill in.
    public static func askedInputs(_ mutation: CmsMutationDef?, paramMap: [String: CmsJSON]?) -> [CmsActionInputDef] {
        guard let inputs = mutation?.action?.inputs, !inputs.isEmpty else { return [] }
        let supplied = Set((mutation?.paramSources ?? [:]).keys).union((paramMap ?? [:]).keys)
        let left = inputs.filter { !supplied.contains($0.name) }
        return left.allSatisfy { $0.hidden == true } ? [] : left
    }

    /// The draft a form opens with: each input's default; a required date or
    /// time starts at today or the next whole hour (a picker always shows a
    /// value), an optional one starts unset.
    public static func initialDraft(_ inputs: [CmsActionInputDef], now: Date = Date(),
                                    calendar: Calendar = CmsCalendar.current) -> [String: Draft] {
        var draft: [String: Draft] = [:]
        for input in inputs {
            let text: String? = {
                switch input.defaultValue {
                case .string(let s): return s
                case .number(let n): return numberString(n)
                case .bool(let b): return b ? "true" : "false"
                default: return nil
                }
            }()
            switch control(for: input) {
            case .list:
                draft[input.name] = .list(input.defaultValue.map(listValue) ?? [], removed: [])
            case .tags:
                draft[input.name] = .tags(tagsValue(input.defaultValue))
            case .file:
                draft[input.name] = input.defaultValue.map(fileDraft) ?? .text("")
            case .location:
                draft[input.name] = .text(CmsPlaceAnswer(input.defaultValue).saved)
            case .unsupported:
                if let def = input.defaultValue { draft[input.name] = .preserved(def) }
                else { draft[input.name] = .text("") }
            case .dates:
                draft[input.name] = .text(CmsDateSets.value(itemField: input.itemField, input.defaultValue).joined(separator: ","))
            case .toggle:
                draft[input.name] = .bool(isYes(text))
            case .date:
                let parsed = text.flatMap { parseDate($0, calendar: calendar) }
                let relative = input.startEmpty == true ? nil : input.defaultOffset?.resolve(from: now, calendar: calendar)
                let today = input.isRequired && input.startEmpty != true ? calendar.startOfDay(for: now) : nil
                // Retain stored dates for review. Never manufacture an invalid
                // initial value when a required field ends before today.
                let seed = relative ?? today
                let latest = input.maximumDateOffset?.resolve(from: now, calendar: calendar)
                draft[input.name] = .date(parsed ?? seed.flatMap { day in
                    if let latest, day > latest { return nil }
                    return day
                })
            case .dateTime:
                let parsed = text.flatMap(parseTimestamp)
                draft[input.name] = .date(parsed ?? (input.isRequired && input.startEmpty != true ? nextHour(after: now, calendar: calendar) : nil))
            case .time:
                let parsed = text.flatMap { parseTime($0, on: now, calendar: calendar) }
                draft[input.name] = .date(input.startEmpty == true ? nil :
                    (parsed ?? (input.isRequired ? nextHour(after: now, calendar: calendar) : nil)))
            default:
                draft[input.name] = .text(text ?? "")
            }
        }
        // A set of days with no value of its own whose range opens filled (a
        // required date starts today) starts with its default selection, as
        // it would once the range is chosen.
        for input in inputs where input.type == "dates" && input.defaultValue == nil {
            guard let range = input.range, case .date(let from?)? = draft[range.from], case .date(let to?)? = draft[range.to] else { continue }
            let days = CmsDateSets.forRange(defaultSelection: input.defaultSelection,
                                            .string(dateString(from, timeZone: calendar.timeZone)), .string(dateString(to, timeZone: calendar.timeZone)))
            draft[input.name] = .text(days.joined(separator: ","))
        }
        // A required end that opened by default starts after its start, as a
        // new event in Calendar ends an hour after it begins.
        for input in inputs where input.isRequired && input.defaultValue == nil && input.startEmpty != true {
            guard let rule = input.after, let start = inputs.first(where: { $0.name == rule.input }),
                  case .date(let from?)? = draft[start.name] else { continue }
            switch control(for: input) {
            case .dateTime:
                draft[input.name] = .date(calendar.date(byAdding: .hour, value: 1, to: from) ?? from)
            case .date:
                if input.defaultOffset?.resolve(from: now, calendar: calendar) != nil { continue }
                draft[input.name] = .date(earliest(after: from, control: .date, calendar: calendar))
            default:
                break
            }
        }
        return draft
    }

    // MARK: Formats

    /// `YYYY-MM-DD` for the day `date` falls on in `timeZone`.
    public static func dateString(_ date: Date, timeZone: TimeZone = .current) -> String {
        formatter("yyyy-MM-dd", timeZone).string(from: date)
    }

    /// ISO 8601 with the zone's offset at that moment, e.g.
    /// `2026-10-27T09:00:00+00:00`.
    public static func timestampString(_ date: Date, timeZone: TimeZone = .current) -> String {
        formatter("yyyy-MM-dd'T'HH:mm:ssxxx", timeZone).string(from: date)
    }

    static func parseDate(_ text: String, calendar: Calendar) -> Date? {
        guard isValidDate(text) else { return nil }
        let f = formatter("yyyy-MM-dd", calendar.timeZone)
        return f.date(from: text)
    }

    /// `HH:mm` (or a timestamp's time) as that time on `day`'s date.
    static func parseTime(_ text: String, on day: Date = Date(), calendar: Calendar = CmsCalendar.current) -> Date? {
        let t = text.trimmingCharacters(in: .whitespaces)
        let hm: [Int]
        if t.count == 5, t[t.index(t.startIndex, offsetBy: 2)] == ":" {
            hm = t.split(separator: ":").compactMap { Int($0) }
        } else if let moment = parseTimestamp(t) {
            let c = calendar.dateComponents([.hour, .minute], from: moment)
            hm = [c.hour ?? 0, c.minute ?? 0]
        } else { return nil }
        guard hm.count == 2, (0..<24).contains(hm[0]), (0..<60).contains(hm[1]) else { return nil }
        // A recurring wall time has no date. Anchor it on a full day even if
        // today's clock change would otherwise turn a valid 01:30 into 02:00.
        let anchor = calendar.dateInterval(of: .day, for: day)?.duration == 86400
            ? day : (calendar.date(byAdding: .day, value: 1, to: day) ?? day)
        return calendar.date(bySettingHour: hm[0], minute: hm[1], second: 0, of: anchor)
    }

    /// A time of day as `HH:mm` in `timeZone`.
    public static func timeString(_ date: Date, timeZone: TimeZone = .current) -> String {
        formatter("HH:mm", timeZone).string(from: date)
    }

    static func parseTimestamp(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text)
    }

    static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = format
        return f
    }

    /// The initial wheel position for an empty timestamp is just a suggestion.
    /// It does not become a value until the picker is confirmed.
    static func pickerSuggestion(day: String?, after: Date?, useStart: Bool = false, now: Date = Date(),
                                 calendar: Calendar = CmsCalendar.current) -> Date {
        if useStart, let after { return after }
        if let after { return calendar.date(byAdding: .hour, value: 1, to: after) ?? after }
        let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        guard let day, let date = parseDate(day, calendar: calendar) else { return hour }
        return calendar.date(bySettingHour: calendar.component(.hour, from: hour),
                             minute: 0, second: 0, of: date) ?? date
    }

    static func timePickerIssue(_ input: CmsActionInputDef, proposed: Date, draft: [String: Draft]) -> String? {
        guard input.type == "timestamp", let rule = input.after, rule.checkOnPick == true else { return nil }
        guard case .date(let start?)? = draft[rule.input] else {
            return rule.missingStartMessage.flatMap { $0.isEmpty ? nil : $0 } ?? "Choose a start time first."
        }
        guard CmsCalendar.current.compare(proposed, to: start, toGranularity: .minute) == .orderedDescending else {
            return rule.message.flatMap { $0.isEmpty ? nil : $0 } ?? "Choose an end time after the start."
        }
        return nil
    }

    private static func nextHour(after now: Date, calendar: Calendar) -> Date {
        let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        return calendar.date(byAdding: .hour, value: 1, to: hour) ?? now
    }

    /// A number as JavaScript's `String(n)` writes it: `5`, `7.5`.
    static func numberString(_ n: Double) -> String {
        CmsSlots.numberString(n)
    }

    /// A date, timestamp or time as the contract writes it.
    static func wireMoment(_ d: Date, control: Control, timeZone: TimeZone) -> String {
        switch control {
        case .date: return dateString(d, timeZone: timeZone)
        case .time: return timeString(d, timeZone: timeZone)
        default: return timestampString(d, timeZone: timeZone)
        }
    }

    // MARK: Validation

    /// What is said under a field that has to be filled in and isn't. "What day?" is a question, and no name to say it with.
    static func missing(_ label: String) -> String {
        label.hasSuffix("?") ? "An answer is required." : "\(label) is required."
    }

    /// The draft in the contract's formats, judged by the shared rules. A blank
    /// required input is missing; a blank optional one is sent as null.
    public static func validate(_ inputs: [CmsActionInputDef], draft: [String: Draft],
                                timeZone: TimeZone = .current,
                                computedStates: [String: CmsFormEvalState]? = nil) -> Validation {
        var supplied: [String: CmsJSON] = [:]
        var missing: [String] = []
        var computedIssues: [Issue] = []
        // An input its `showWhen` keeps out is neither required nor sent.
        let hiddenNow = CmsFormSteps.hidden(inputs, values: showValues(inputs, draft: draft, timeZone: timeZone))
        for input in inputs where !hiddenNow.contains(input.name) && !input.keepsFiles {
            if let fromComputed = input.fromComputed, let st = computedStates?[fromComputed] {
                switch st {
                case .pending:
                    computedIssues.append(Issue(field: input.name, message: "\"\(input.displayLabel)\" is still being calculated."))
                    continue
                case .error(let msg):
                    computedIssues.append(Issue(field: input.name, message: "\"\(input.displayLabel)\" could not be calculated: \(msg)"))
                    continue
                case .value(let formVal):
                    if !formVal.isBlank {
                        if input.type == "integer", let n = formVal.number {
                            supplied[input.name] = .number(n.rounded())
                        } else if input.type == "float", let n = formVal.number {
                            supplied[input.name] = .number(n)
                        } else if let t = formVal.text {
                            supplied[input.name] = .string(t)
                        }
                    } else if input.isRequired {
                        missing.append(input.name)
                    } else {
                        supplied[input.name] = .null
                    }
                    continue
                }
            }
            let value: CmsJSON?
            switch draft[input.name] {
            case .bool(let b):
                value = .bool(b)
            case .date(let d):
                if let d { value = .string(wireMoment(d, control: control(for: input), timeZone: timeZone)) }
                else { value = nil }
            case .list(let items, let removed):
                if input.timeRanges != nil, !items.isEmpty,
                   !items.allSatisfy(CmsTimeRanges.hasTimes) || CmsTimeRanges.count(items) == 0 {
                    missing.append(input.name)
                    continue
                }
                value = items.isEmpty && removed.isEmpty && input.isRequired ? nil : listWire(input, items: items, removed: removed)
            case .tags(let tags):
                value = tags.isEmpty && input.isRequired ? nil : .array(tags.map(CmsJSON.string))
            case .preserved(let raw):
                value = raw
            case .text(let t) where control(for: input) == .dates:
                let days = CmsDateSets.value(itemField: nil, .string(t))
                value = days.isEmpty && input.isRequired ? nil : .array(days.map(CmsJSON.string))
            case .text(let t):
                let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { value = nil }
                else if [.number, .duration].contains(control(for: input)) {
                    value = CmsTypedAmount.number(t, format: input.validation?.format).map(CmsJSON.number) ?? .string(t)
                } else { value = .string(t) }
            case .none:
                value = nil
            }
            if let value { supplied[input.name] = value }
            else if input.isRequired { missing.append(input.name) }
            else if control(for: input) == .toggle { supplied[input.name] = .bool(false) }
            else { supplied[input.name] = .null }
        }
        let checked = validateValues(inputs, supplied, timeZone: timeZone)
        return Validation(values: checked.values, missing: missing, errors: computedIssues + checked.errors)
    }

    /// The draft as `showWhen` reads it: text, toggles, dates as their text; a
    /// list reads as nothing. An input without a draft reads its default.
    public static func showValues(_ inputs: [CmsActionInputDef], draft: [String: Draft],
                                  timeZone: TimeZone = .current) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for input in inputs {
            switch draft[input.name] {
            case .text(let t)?: out[input.name] = .string(t)
            case .bool(let b)?: out[input.name] = .bool(b)
            case .date(let d?)?:
                out[input.name] = .string(wireMoment(d, control: control(for: input), timeZone: timeZone))
            case .date(nil)?: break
            // So a question can wait until a list has something in it (`showWhen: { input, filled: true }`).
            case .list(let rows, _)?: if !rows.isEmpty { out[input.name] = .array(rows.map(CmsJSON.object)) }
            case .tags(let items)?: out[input.name] = .array(items.map(CmsJSON.string))
            case .preserved(let raw)?: out[input.name] = raw
            case nil: if let d = input.defaultValue { out[input.name] = d }
            }
        }
        return out
    }

    /// `validateActionValues` over supplied values: an input its `showWhen`
    /// keeps out is skipped; a required one with no value is missing.
    public static func check(_ inputs: [CmsActionInputDef], supplied: [String: CmsJSON]) -> Validation {
        var offered: [String: CmsJSON] = [:]
        for input in inputs { if let v = supplied[input.name] ?? input.defaultValue { offered[input.name] = v } }
        let hiddenNow = CmsFormSteps.hidden(inputs, values: offered)
        let shown = inputs.filter { !hiddenNow.contains($0.name) }
        var missing: [String] = []
        var given: [String: CmsJSON] = [:]
        for input in shown {
            if let v = offered[input.name] { given[input.name] = v } else if input.isRequired { missing.append(input.name) }
        }
        let checked = validateValues(shown, given)
        return Validation(values: checked.values, missing: missing, errors: checked.errors)
    }

    /// `validateActionValues` for values already in hand.
    static func validateValues(_ inputs: [CmsActionInputDef], _ supplied: [String: CmsJSON],
                               now: Date = Date(), timeZone: TimeZone = .current) -> (values: [String: CmsJSON], errors: [Issue]) {
        var values: [String: CmsJSON] = [:]
        var errors: [Issue] = []
        for input in inputs {
            guard let raw = supplied[input.name] else { continue }
            let label = input.displayLabel
            if raw == .null { values[input.name] = .null; continue }
            if input.type == "list" {
                if case .array = raw { values[input.name] = raw }
                else { errors.append(Issue(field: input.name, message: "\(label) requires a list.")) }
                continue
            }
            if input.type == "tags" {
                let normalized = tagsValue(raw)
                values[input.name] = .array(normalized.map(CmsJSON.string))
                continue
            }
            if control(for: input) == .file {
                if case .object = raw { values[input.name] = CmsFileAnswer(raw).map { .string($0.saved) } ?? .null } else { values[input.name] = raw }
                continue
            }
            if !knownInputTypes.contains(input.type) && control(for: input) == .unsupported {
                values[input.name] = raw
                continue
            }
            if input.type == "dates" {
                if let issue = CmsDateSets.issue(input, raw, values: supplied) { errors.append(Issue(field: input.name, message: issue)) }
                else { values[input.name] = .array(CmsDateSets.value(itemField: input.itemField, raw).map(CmsJSON.string)) }
                continue
            }
            let text: String
            switch raw {
            case .string(let s): text = s
            case .number(let n): text = numberString(n)
            case .bool(let b): text = b ? "true" : "false"
            default:
                errors.append(Issue(field: input.name, message: "\(label) requires a \(input.type) value."))
                continue
            }
            var value = raw
            var invalid: String?
            // Money is read as it was typed: 12,50 is 12.50, and 1,250 is 1250.
            let rules = resolvedRules(input, supplied).validation, given = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let money = given.isEmpty ? nil : rules?.format.flatMap(CmsTypedAmount.Kind.init)
            let read = money.map { CmsTypedAmount.read(given, as: $0) } ?? given, trimmed = read ?? given
            if money != nil, let read, input.type == "string" { value = .string(read) }
            switch input.type {
            case _ where money != nil && read == nil:
                invalid = rules?.message ?? "\(label) must be \(formatRules[money!.rawValue]!.expects)."
            case "integer", "float":
                if let n = Double(trimmed), n.isFinite,
                   input.type == "float" || (n.rounded() == n && abs(n) <= 9_007_199_254_740_991) {
                    value = .number(n)
                } else {
                    invalid = "\(label) must be a valid \(input.type == "integer" ? "integer" : "number")."
                }
            case "boolean":
                let options = resolvedRules(input, supplied).options
                if options?.choices.contains(where: { $0.value == text }) == true { value = .string(text) }
                else if ["true", "1", "yes", "y"].contains(trimmed.lowercased()) { value = .bool(true) }
                else if ["false", "0", "no", "n"].contains(trimmed.lowercased()) { value = .bool(false) }
                else { invalid = "\(label) must be true or false." }
            case "date":
                if !isValidDate(text) { invalid = "\(label) must be a valid date (YYYY-MM-DD)." }
                else if input.after == nil, let key = input.minimumDateFrom,
                        let start = supplied.string(key), isValidDate(start), text < start {
                    invalid = "\(label) cannot be before \(inputs.first { $0.name == key }?.displayLabel ?? key)."
                }
                if invalid == nil, let offset = input.maximumDateOffset {
                    var calendar = CmsCalendar.current
                    calendar.timeZone = timeZone
                    if let limit = offset.resolve(from: now, calendar: calendar) {
                        let day = dateString(limit, timeZone: timeZone)
                        if text > day { invalid = "\(label) must be on or before \(day)." }
                    } else {
                        invalid = "\(label) has an invalid date limit."
                    }
                }
            case "time":
                if trimmed.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) == nil {
                    invalid = "\(label) must be a time of day (HH:mm)."
                }
            case "timestamp":
                if text.range(of: #"^\d{4}-\d{2}-\d{2}T.*(?:Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) == nil
                    || parseTimestamp(text) == nil {
                    invalid = "\(label) must include a date, time and timezone."
                }
            case "rating":
                let steps = CmsRating.steps(input.rating?.max)
                if let chosen = CmsRating.answer(text, steps: steps) { value = .number(Double(chosen)) }
                else { invalid = "\(label) must be a whole rating between 1 and \(steps)." }
            case "location":
                invalid = CmsPlaceAnswer.refusal(text, label: label)
            case "json":
                if (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)) == nil {
                    invalid = "\(label) must be valid JSON."
                }
            default:
                break
            }
            if let invalid { errors.append(Issue(field: input.name, message: invalid)) }
            else { values[input.name] = value }
        }
        for input in inputs {
            guard control(for: input) != .file, let value = values[input.name],
                  let message = columnError(input, value: value, row: values) else { continue }
            errors.append(Issue(field: input.name, message: message))
        }
        // Only between values that passed their own rules.
        let valid = values.filter { name, _ in !errors.contains { $0.field == name } }
        errors.append(contentsOf: orderIssues(inputs, valid))
        errors.append(contentsOf: boundIssues(inputs, valid))
        return (values, errors)
    }

    /// Cross-field inclusive `minFrom` (`>=`) and `maxFrom` (`<=`) numeric/date/timestamp bounds.
    public static func boundIssues(_ inputs: [CmsActionInputDef], _ values: [String: CmsJSON]) -> [Issue] {
        var out: [Issue] = []
        for input in inputs {
            guard let mine = orderKey(type: input.type, values[input.name]) else { continue }
            let myLabel = input.displayLabel
            if let rule = input.minFrom, !rule.input.isEmpty,
               let other = inputs.first(where: { $0.name == rule.input }),
               let lower = orderKey(type: other.type, values[other.name]),
               mine < lower {
                let message = (rule.message?.isEmpty == false ? rule.message : nil)
                    ?? "\(myLabel) must be at least \(other.displayLabel)."
                out.append(Issue(field: input.name, message: message))
            }
            if let rule = input.maxFrom, !rule.input.isEmpty,
               let other = inputs.first(where: { $0.name == rule.input }),
               let upper = orderKey(type: other.type, values[other.name]),
               mine > upper {
                let message = (rule.message?.isEmpty == false ? rule.message : nil)
                    ?? "\(myLabel) cannot exceed \(other.displayLabel)."
                out.append(Issue(field: input.name, message: message))
            }
        }
        return out
    }

    /// A track with one choice left asks nothing: its answer stands and it isn't drawn.
    static func asksNothing(_ input: CmsActionInputDef, _ values: [String: CmsJSON]) -> Bool {
        guard input.look == "track", input.choiceStyle == "segmented", input.optionsQuery == nil else { return false }
        return (resolvedRules(input, values).options?.choices.count ?? 0) < 2
    }

    /// What a stepper may count between: its own `validation` and the inputs `minFrom` and `maxFrom` name,
    /// whichever is tighter. The least is unknown while the input it comes from is blank.
    static func stepperBounds(_ input: CmsActionInputDef, inputs: [CmsActionInputDef],
                              values: [String: CmsJSON]) -> (least: Int?, most: Int?) {
        func other(_ rule: CmsActionAfter?) -> Double? {
            guard let rule, let field = inputs.first(where: { $0.name == rule.input }) else { return nil }
            return orderKey(type: field.type, values[field.name])
        }
        func whole(_ n: Double?, _ rule: FloatingPointRoundingRule) -> Int? {
            n.flatMap { Int(exactly: $0.rounded(rule)) }
        }
        let own = resolvedRules(input, values).validation, low = other(input.minFrom)
        let least = input.minFrom != nil && low == nil ? nil : [own?.min, low].compactMap { $0 }.max()
        return (whole(least, .up), whole([own?.max, other(input.maxFrom)].compactMap { $0 }.min(), .down))
    }

    // MARK: Order (`after`, mirror of actionOrderIssues)

    /// A value as a number to order by: a date as its UTC midnight, a timestamp
    /// as its instant, a number as itself. Nil for anything else.
    static func orderKey(type: String, _ value: CmsJSON?) -> Double? {
        switch (type, value) {
        case ("integer", .number(let n)?), ("float", .number(let n)?):
            return n.isFinite ? n : nil
        case ("integer", .string(let s)?), ("float", .string(let s)?):
            return Double(s.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        case ("date", .string(let s)?):
            guard isValidDate(s) else { return nil }
            return formatter("yyyy-MM-dd", TimeZone(identifier: "UTC")!).date(from: s)?.timeIntervalSince1970
        case ("timestamp", .string(let s)?):
            return parseTimestamp(s)?.timeIntervalSince1970
        case ("time", .string(let s)?):
            // A time of day: its minutes since midnight.
            guard s.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil else { return nil }
            return Double(Int(s.prefix(2))! * 60 + Int(s.suffix(2))!)
        default:
            return nil
        }
    }

    /// Each input that must come after another and does not. Values not given,
    /// or not readable as their type, are left to the other rules.
    public static func orderIssues(_ inputs: [CmsActionInputDef], _ values: [String: CmsJSON]) -> [Issue] {
        inputs.compactMap { input in
            guard let rule = input.after, !rule.input.isEmpty,
                  let other = inputs.first(where: { $0.name == rule.input }),
                  let later = orderKey(type: input.type, values[input.name]),
                  let earlier = orderKey(type: other.type, values[other.name]),
                  later <= earlier else { return nil }
            let message = (rule.message?.isEmpty == false ? rule.message : nil)
                ?? "\(input.label?.isEmpty == false ? input.label! : input.name) must be after \(other.label?.isEmpty == false ? other.label! : other.name)."
            return Issue(field: input.name, message: message)
        }
    }

    /// The earliest a later date or time may be, given its earlier one: a
    /// minute after a time, a day after a date.
    public static func earliest(after start: Date, control: Control, calendar: Calendar = CmsCalendar.current) -> Date {
        control == .date
            ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? start
            : start.addingTimeInterval(60)
    }

    static func isValidDate(_ text: String) -> Bool {
        guard text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return false }
        let utc = TimeZone(identifier: "UTC")!
        guard let d = formatter("yyyy-MM-dd", utc).date(from: text) else { return false }
        return formatter("yyyy-MM-dd", utc).string(from: d) == text
    }

    /// `resolveColumnRules`: a conditional case chosen by a sibling's value.
    static func resolvedRules(_ input: CmsActionInputDef, _ row: [String: CmsJSON]) -> (options: CmsColumnOptions?, validation: CmsColumnValidation?) {
        let hit = matchingCase(input, row)
        return (hit?.options ?? input.options, hit?.validation ?? input.validation)
    }

    static func matchingCase(_ input: CmsActionInputDef, _ row: [String: CmsJSON]) -> CmsColumnConditional.Case? {
        guard let cond = input.conditional, !cond.cases.isEmpty else { return nil }
        let key: String = {
            switch row[cond.on] {
            case .none, .some(.null): return ""
            case .some(.string(let s)): return s
            case .some(.number(let n)): return numberString(n)
            case .some(.bool(let b)): return b ? "true" : "false"
            case .some(let other): return other.displayString
            }
        }()
        return cond.cases.first { $0.in.contains(key) }
    }

    /// A strict dependent choice can become unavailable after changing a
    /// sibling field. Keep valid choices and any other fields in the draft.
    static func reconcileChoices(after name: String, inputs: [CmsActionInputDef], draft: inout [String: Draft]) {
        for input in inputs where input.conditional?.on == name && input.optionsQuery == nil {
            guard control(for: input) == .choice, case .text(let selected)? = draft[input.name], !selected.isEmpty,
                  let options = resolvedRules(input, showValues(inputs, draft: draft)).options,
                  options.strict, !options.choices.contains(where: { $0.value == selected }) else { continue }
            let fallback = input.defaultValue?.displayString ?? ""
            draft[input.name] = .text(options.choices.contains(where: { $0.value == fallback }) ? fallback : "")
        }
    }

    /// `validateColumnValue`. Choices from a query are offered, never
    /// enforced: only the backend knows which values it accepts.
    static func columnError(_ input: CmsActionInputDef, value: CmsJSON, row: [String: CmsJSON]) -> String? {
        let name = input.label ?? input.name
        let s: String
        switch value {
        case .null: return nil
        case .string(let t): s = t
        case .number(let n): s = numberString(n)
        case .bool(let b): s = b ? "true" : "false"
        default: s = value.displayString
        }
        if s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        var (options, validation) = resolvedRules(input, row)
        if input.optionsQuery != nil { options = nil }
        if let options, options.strict, !options.choices.isEmpty, !options.choices.contains(where: { $0.value == s }) {
            let labels = options.choices.map { ($0.label?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? $0.value }
            return validation?.message ?? "\(name) must be one of: \(labels.joined(separator: ", "))."
        }
        guard let v = validation else { return nil }
        if let format = v.format, let rule = formatRules[format], s.range(of: rule.pattern, options: rule.options) == nil {
            return v.message ?? "\(name) must be \(rule.expects)."
        }
        if let pattern = v.pattern, let re = try? NSRegularExpression(pattern: pattern),
           re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil {
            return v.message ?? "\(name) is not in the required format."
        }
        // JavaScript counts UTF-16 code units.
        if let minLength = v.minLength, s.utf16.count < minLength { return v.message ?? "\(name) must be at least \(minLength) characters." }
        if let maxLength = v.maxLength, s.utf16.count > maxLength { return v.message ?? "\(name) must be at most \(maxLength) characters." }
        if v.min != nil || v.max != nil, let n = Double(s), n.isFinite {
            if let min = v.min, n < min { return v.message ?? "\(name) must be at least \(numberString(min))." }
            if let max = v.max, n > max { return v.message ?? "\(name) must be at most \(numberString(max))." }
        }
        return nil
    }

    private static let formatRules: [String: (pattern: String, options: String.CompareOptions, expects: String)] = [
        "email": (#"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, .regularExpression, "a valid email address"),
        "url": (#"^https?://\S+$"#, [.regularExpression, .caseInsensitive], "a valid URL (https://…)"),
        "phone": (#"^[+]?[\d\s().-]{7,}$"#, .regularExpression, "a valid phone number"),
        "uuid": (#"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#, [.regularExpression, .caseInsensitive], "a valid UUID"),
        "code": (#"^[0-9]+$"#, .regularExpression, "the digits of the code"),
        "digits": (#"^[0-9]+(?:[ -][0-9]+)*$"#, .regularExpression, "digits only"),
        "reference": (#"^[A-Za-z0-9][A-Za-z0-9 ./_-]*$"#, .regularExpression, "letters, numbers and dashes"),
        "amount": (#"^-?[0-9]+(?:\.[0-9]{1,2})?$"#, .regularExpression, "an amount, with up to two decimal places"),
        "rate": (#"^-?[0-9]+(?:\.[0-9]{1,2})?$"#, .regularExpression, "a number like 12.50"),
    ]

    /// An amount of money, or a rate, as it is read, with its pennies: 12.5 is 12.50. Any other text is left as it is.
    static func shownAmount(_ text: String, format: String?) -> String {
        format.flatMap(CmsTypedAmount.Kind.init).map { CmsTypedAmount.shown(text, as: $0) } ?? text
    }

    // MARK: Params

    /// The values as typed mutation params, as `actionTypedParams` writes them:
    /// `{ value: String | null, type }`.
    public static func typedParams(_ inputs: [CmsActionInputDef], values: [String: CmsJSON]) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for (name, value) in values {
            let input = inputs.first { $0.name == name }
            var type = input?.type ?? "string"
            if type == "boolean", case .string(let s) = value,
               let input, resolvedRules(input, values).options?.choices.contains(where: { $0.value == s }) == true {
                type = "string"
            }
            if !["integer", "float", "boolean", "date", "timestamp"].contains(type) { type = "string" }
            let wire: CmsJSON
            switch value {
            case .null: wire = .null
            case .string(let s): wire = .string(s)
            case .number(let n): wire = .string(numberString(n))
            case .bool(let b): wire = .string(b ? "true" : "false")
            case .array, .object:
                // A list goes as its JSON text, as a json input does.
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = (try? encoder.encode(value)) ?? Data("[]".utf8)
                wire = .string(String(decoding: data, as: UTF8.self))
            default: wire = .string(value.displayString)
            }
            out[name] = .object(["value": wire, "type": .string(type)])
        }
        return out
    }

    /// Choices a query's rows offer: distinct non-blank values, labelled by
    /// `labelColumn` when it is named and present.
    public static func options(from rows: [[String: CmsJSON]], query: CmsActionOptionsQuery) -> [(value: String, label: String)] {
        var seen = Set<String>()
        var out: [(value: String, label: String)] = []
        for row in rows {
            guard let raw = row[query.valueColumn], raw != .null else { continue }
            let value = raw.displayString
            guard !value.isEmpty, seen.insert(value).inserted else { continue }
            var label = value
            if let column = query.labelColumn, let l = row[column], l != .null, !l.displayString.isEmpty { label = l.displayString }
            out.append((value, label))
        }
        return out
    }
}
