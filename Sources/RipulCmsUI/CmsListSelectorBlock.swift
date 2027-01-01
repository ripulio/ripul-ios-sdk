import SwiftUI

// MARK: - listSelector, natively (docs/plans/cms-sidebar.md)
//
// A choice list: options written or from a query, pick one or several. Its
// choice is the block's output, the web's exactly (`value`, comma-joined for
// several; `count`), so the queries bound to it work alike. Drawn in the
// sidebar's idiom (clean rows, the chosen one on a glass lozenge, tick boxes
// tinted with each option's colour), the filter panel WAC's RecordMenu is.

private extension [String: CmsJSON] {
    /// What a field says, trimmed: nil where it says nothing.
    func said(_ key: String) -> String? {
        string(key).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// One option of a choice list.
struct CmsChoiceOption: Equatable, Identifiable {
    var value: String?
    var label: String
    var symbol: String?
    var image: String?
    /// The image as a glyph: its shape in the colour of the words, so it reads in light and dark.
    var template = false
    /// A palette role or a CSS colour: the tick box's tint.
    var color: String?
    /// A symbol after its words (`accessoryIconColumn`): what else is so of it, such as a link to somebody.
    var accessory: String? = nil
    /// A date-period option: writes a date predicate instead of a value.
    var predicate: String?
    var placeholder: Bool
    /// The heading it is under, one that folds (`sectionColumn`).
    var section: String? = nil
    /// Not to be chosen: a tap does the list's `lockedAction` (`lockedWhen`).
    var locked = false
    /// Without the row's button (`hideActionWhen`).
    var hidesAction = false
    /// The row it came from (a query's), or `{ value, label }` for a written
    /// one: what `{column}` slots in a row action fill from.
    var row: [String: CmsJSON]

    /// A value option's value; a period option's `predicate:<operator>`.
    var id: String { value ?? "predicate:\(predicate ?? "")" }
}

/// The list's settings, decoded leniently.
struct CmsChoiceList: Equatable {
    var multi: Bool
    /// `highlight` (pick one on a lozenge), `check` (tick boxes), `field` (one line with what is chosen, which opens the rest), or nil.
    var look: String?
    var showCheckboxes: Bool
    var minSelected: Int
    /// `all`, `first`, or the values (or period operators) chosen at first.
    var defaultSelection: [String]?
    var defaultAll: Bool
    var defaultFirst: Bool
    var selectNewOptions: Bool
    /// What somebody chose is there again the next time the app opens (`CmsRememberedChoice`).
    var remember: Bool

    init(_ props: [String: CmsJSON]) {
        multi = props.string("selectionMode") == "multi"
        remember = props.bool("remember") == true
        selectNewOptions = multi && props.bool("selectNewOptions") == true
        let look = props.string("look")
        // One line can say one choice. A list of several has its boxes.
        self.look = multi && look == "field" ? "check" : ["highlight", "check", "field"].contains(look ?? "") ? look : nil
        showCheckboxes = props.bool("showCheckboxes") ?? true
        minSelected = max(0, Int(props.double("minSelected") ?? 0))
        switch props["defaultSelection"] {
        case .string(let s)?:
            defaultAll = s == "all"
            defaultFirst = s == "first"
            defaultSelection = (defaultAll || defaultFirst) ? nil : [s]
        case .array(let values)?:
            defaultAll = false
            defaultFirst = false
            defaultSelection = values.compactMap { $0.stringValue ?? ($0 == .null ? nil : $0.displayString) }
        default:
            defaultAll = false
            defaultFirst = false
            defaultSelection = nil
        }
    }

    /// Written options: `options` (with media, colours, periods), else the
    /// older `manualOptions` text (comma or line separated).
    static func writtenOptions(_ props: [String: CmsJSON]) -> [CmsChoiceOption] {
        if case .array(let raw)? = props["options"] {
            return raw.compactMap { entry in
                guard let o = entry.objectValue else { return nil }
                let predicate = o.object("predicate")?.string("operator")
                    .flatMap { CmsRangePredicateOperator(rawValue: $0) != nil ? $0 : nil }
                let value = predicate == nil ? (o.string("value") ?? o.string("label")) : nil
                guard let label = o.string("label") ?? value, !label.isEmpty else { return nil }
                let media = o.object("media")
                return CmsChoiceOption(value: value, label: label,
                                       symbol: media?.string("symbol"), image: media?.string("image"),
                                       template: media?.bool("template") == true,
                                       color: o.string("color"), predicate: predicate,
                                       placeholder: o.bool("placeholder") ?? false, section: o.said("section"), locked: o.bool("locked") == true,
                                       row: ["value": .string(value ?? ""), "label": .string(label)])
            }
        }
        let text = props.string("manualOptions") ?? ""
        return text.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { CmsChoiceOption(value: $0, label: $0, placeholder: false, row: ["value": .string($0), "label": .string($0)]) }
    }

    /// A query's rows as options: `valueColumn`, `labelColumn` (or `labelTemplate`),
    /// `imageColumn`, `iconColumn` and `colorColumn`. A repeated value is left out.
    static func queryOptions(_ rows: [[String: CmsJSON]], props: [String: CmsJSON]) -> [CmsChoiceOption] {
        guard let valueColumn = props.string("valueColumn"), !valueColumn.isEmpty else { return [] }
        let words = props.words("label")
        var seen = Set<String>()
        return rows.compactMap { row in
            let value = row[valueColumn].map { CmsCards.text($0) } ?? ""
            guard !value.isEmpty, seen.insert(value).inserted else { return nil }
            let label = CmsRowWords.says(words, row) { CmsCards.text($0) }
            func said(_ column: String) -> String? { props.string(column).flatMap { row.said($0) } }
            return CmsChoiceOption(value: value, label: label.isEmpty ? value : label, symbol: said("iconColumn"),
                                   color: props.string("colorColumn").flatMap { row[$0] }.map { CmsCards.text($0) },
                                   accessory: said("accessoryIconColumn"), placeholder: false, section: said("sectionColumn"),
                                   locked: isSo(props.object("lockedWhen"), row), hidesAction: isSo(props.object("hideActionWhen"), row), row: row)
        }
    }

    /// The website's condition on an option's row: `{ column, equals }`, or `{ column, truthy }` for a column that says yes (or, false, one that doesn't).
    static func isSo(_ rule: [String: CmsJSON]?, _ row: [String: CmsJSON]) -> Bool {
        guard let rule, let column = rule.string("column"), !column.isEmpty else { return false }
        let text = row[column].map { CmsCards.text($0) } ?? ""
        if let wanted = rule["equals"] { return text == CmsCards.text(wanted) }
        let yes = !["", "0", "false", "no"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        return rule.bool("truthy") == false ? !yes : yes
    }

    /// The options under their headings, each where its first option is. Without headings, one group of them all.
    static func groups(_ options: [CmsChoiceOption]) -> [(section: String?, options: [CmsChoiceOption])] {
        options.reduce(into: []) { groups, option in
            if let at = groups.firstIndex(where: { $0.section == option.section }) { groups[at].options.append(option) } else { groups.append((option.section, [option])) }
        }
    }

    /// The choice the list starts with, once its options are known.
    func initialSelection(_ options: [CmsChoiceOption]) -> [String] {
        // Never a placeholder, one that is locked, or a period (a period follows the date parameter).
        let live = options.filter { !$0.placeholder && !$0.locked && $0.predicate == nil }
        if defaultAll { return multi ? live.map(\.id) : Array(live.prefix(1).map(\.id)) }
        if defaultFirst { return Array(live.prefix(1).map(\.id)) }
        if let wanted = defaultSelection {
            let picked = live.filter { wanted.contains($0.value ?? "") }.map(\.id)
            return multi ? picked : Array(picked.prefix(1))
        }
        return []
    }

    /// The period the list starts with: `defaultPeriod`, while nothing has set one (a calendar, another list, an
    /// earlier visit). One of its own options, and never `between`, which needs dates only a person can give.
    static func startingPeriod(_ props: [String: CmsJSON], parameter: CmsJSON?) -> String? {
        guard period(of: parameter) == nil, let wanted = props.string("defaultPeriod"),
              wanted != CmsRangePredicateOperator.between.rawValue,
              writtenOptions(props).contains(where: { $0.predicate == wanted && !$0.placeholder }) else { return nil }
        return wanted
    }

    /// The choice after a tap on a value option: one list picks one (a
    /// second tap clears it, as on the web, unless at least one must stay
    /// chosen); several toggle; never below `minSelected`.
    func toggled(_ selection: [String], option: CmsChoiceOption) -> [String] {
        let id = option.id
        let chosen = selection.contains(id)
        if !multi {
            if chosen { return (minSelected >= 1 || look == "highlight" || look == "field") ? selection : [] }
            return [id]
        }
        if chosen {
            guard selection.count > minSelected else { return selection }
            return selection.filter { $0 != id }
        }
        return selection + [id]
    }

    /// Keep deliberate exclusions. Include only options first seen in this result,
    /// remove retired values, then satisfy the minimum from the remaining options.
    func refreshed(_ selection: [String], previous: Set<String>, available: [String]) -> [String] {
        guard selectNewOptions else { return selection }
        let live = Set(available)
        var next = selection.filter(live.contains)
        var seen = Set(next)
        for id in available where !previous.contains(id) && seen.insert(id).inserted {
            next.append(id)
        }
        for id in available where next.count < minSelected && seen.insert(id).inserted {
            next.append(id)
        }
        return next
    }

    /// The block's output for a choice, the web's: `value` (comma-joined),
    /// `count`, of the real values only; nil when none is chosen. A period
    /// isn't a value: it writes the date parameter instead (`parameterValue`).
    static func output(_ selection: [String], options: [CmsChoiceOption]) -> [String: CmsJSON]? {
        let values = selection.compactMap { id in options.first { $0.id == id && $0.predicate == nil }?.value }
        guard !values.isEmpty else { return nil }
        return row(values)
    }

    /// `only` is the one that is chosen, where it is one alone: what goes by a single choice waits while there are several.
    static func row(_ values: [String]) -> [String: CmsJSON] {
        var row: [String: CmsJSON] = ["value": .string(values.joined(separator: ",")), "count": .number(Double(values.count))]
        if values.count == 1 { row["only"] = .string(values[0]) }
        return row
    }

    /// What a period option writes into the list's `parameterId`, the
    /// shared date parameter the calendar writes: `{ operator, start, end }`,
    /// with the dates (ISO) only for `between`.
    static func parameterValue(_ op: String, range: (String, String)? = nil) -> CmsJSON {
        .object([
            "operator": .string(op),
            "start": op == "between" ? range.map { .string($0.0) } ?? .null : .null,
            "end": op == "between" ? range.map { .string($0.1) } ?? .null : .null,
        ])
    }

    /// `2027-01-04..2027-01-10`: a first and a last day. Nil for anything else.
    static func days(_ text: String) -> (String, String)? {
        let parts = text.components(separatedBy: "..")
        guard parts.count == 2, parts.allSatisfy({ $0.count == 10 && CmsDatePredicate.date(fromIso: $0) != nil }), parts[0] <= parts[1] else { return nil }
        return (parts[0], parts[1])
    }

    /// The period the date parameter holds, for the list's highlight.
    static func period(of parameter: CmsJSON?) -> String? {
        let raw = parameter?.objectValue
        let op = raw?.string("operator")
        return op == "between" ? raw?.string("period") ?? op : op
    }
}

extension CmsRuntime {
    /// What a card picks in the lists of the page it opens (`open.choose`), its values from the card's row. One that comes to nothing, or a list
    /// that isn't there, leaves things as they were. It is how the page is opened, not what somebody chose: a list that remembers keeps theirs.
    func pick(_ choices: [String: CmsJSON], on page: String, row: [String: CmsJSON]?) {
        guard !choices.isEmpty, let blocks = pagesOnOffer[page]?.blocks?.allBlocks() else { return }
        for (slug, raw) in CmsCards.resolvedInputs(choices, row: row) {
            let value = CmsPrimitives.text(raw)
            guard !value.isEmpty, let list = blocks.first(where: { $0.slug == slug && $0.type == "listSelector" }) else { continue }
            pick(value, in: list)
        }
    }

    /// Picks an option in a choice list as a tap on it would, loaded or not: a value of its own, a period by its operator (`thisWeek`), or the
    /// days of a list that lets somebody choose them (`2027-01-04..2027-01-10`).
    func pick(_ value: String, in list: CmsBlock) {
        let props = resolvedProps(for: list), slug = list.slug ?? list.id, written = CmsChoiceList.writtenOptions(props)
        let days = CmsChoiceList.days(value), period = days == nil ? value : "between"
        if days != nil || written.contains(where: { $0.predicate == value }) {
            // `between` by itself needs its dates, which only a person can give.
            guard days != nil || value != "between", written.contains(where: { $0.predicate == period }),
                  let parameter = props.string("parameterId"), !parameter.isEmpty else { return }
            return setParameter(parameter, value: CmsChoiceList.parameterValue(period, range: days))
        }
        // A query's options may still be coming. A list's own are all here.
        guard props.string("optionsSource") == "query" || written.contains(where: { $0.value == value && !$0.placeholder }) else { return }
        listChoices[slug] = .init(selection: [value], range: nil, knownOptionIDs: listChoices[slug]?.knownOptionIDs)
        setSelectedRows(slug, rows: [CmsChoiceList.row([value])])
    }

    /// Ticks one more choice in a list of several (`action.after.pick`). One nobody has narrowed has it already, and so
    /// has one that hasn't been shown yet.
    func tick(_ value: String, in slug: String) {
        guard var choice = listChoices[slug], !choice.selection.isEmpty, !choice.selection.contains(value) else { return }
        choice.selection.append(value)
        listChoices[slug] = choice
        if var kept = rememberedChoices[slug], kept.selection != nil {
            kept.selection = choice.selection
            remember(kept, in: slug)
        }
        setSelectedRows(slug, rows: [CmsChoiceList.row(choice.selection)])
    }

    /// Whether finished times are offered rounded, and how near a planned one counts: as the person's account keeps it
    /// (`kept`), else as this phone does.
    func rounding(_ key: String, kept: CmsMutationAfter.Kept?) -> (on: Bool, windowMinutes: Int) {
        let phone = CmsMutationAfter.roundingSetting(key)
        guard let kept else { return phone }
        ensureLoaded(kept.query)
        return kept.setting(rowsShown(kept.query)?.first, otherwise: phone)
    }

    /// Keeps the choice on this phone, and with the account where the site says how. A refusal puts back what was there.
    func setRounding(_ key: String, on: Bool, windowMinutes: Int, kept: CmsMutationAfter.Kept?) async -> Bool {
        let was = CmsMutationAfter.roundingSetting(key)
        CmsMutationAfter.setRounding(key, on: on)
        CmsMutationAfter.setRoundingWindow(key, minutes: windowMinutes)
        guard let run = kept?.run else { return true }
        guard case .failure(let refusal) = await runMutationResult(run, params: ["on": .object(["value": .string(on ? "true" : "false"), "type": .string("boolean")]),
                                                                                "window": .object(["value": .string(String(windowMinutes)), "type": .string("integer")])]) else { return true }
        CmsMutationAfter.setRounding(key, on: was.on)
        CmsMutationAfter.setRoundingWindow(key, minutes: was.windowMinutes)
        showWarning(refusal.message)
        return false
    }
}

struct CmsListSelectorBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsInDrawer) private var inDrawer
    @State private var note: String?
    @State private var askingRange = false
    @State private var closeAfterRange = false
    @State private var rangeStart = Date()
    @State private var rangeEnd = Date()
    /// The add row's own periods were asked for before they had come.
    @State private var awaitsCycles = false
    /// The headings somebody has folded or opened here.
    @State private var folded: [String: Bool] = [:]
    @Environment(\.openURL) private var openURL

    /// The choice, kept in the runtime (`listChoices`) so every copy of the
    /// list shares it.
    private var selection: [String] { runtime.listChoices[slug]?.selection ?? [] }

    private func setChoice(_ selection: [String]) {
        let known = runtime.listChoices[slug]?.knownOptionIDs
        runtime.listChoices[slug] = .init(selection: selection, range: nil, knownOptionIDs: known)
        guard list.remember else { return }
        var left = runtime.remembered(slug) ?? .init()
        (left.selection, left.known) = (selection, options.filter { $0.predicate == nil }.map(\.id))
        runtime.remember(left, in: slug)
    }

    private var parameterId: String? { props.string("parameterId").flatMap { $0.isEmpty ? nil : $0 } }

    /// Whether an option is chosen: a value in the choice, a period in the
    /// date parameter (so a period picked on the calendar shows here too).
    private func isChosen(_ option: CmsChoiceOption) -> Bool {
        if let op = option.predicate {
            return parameterId.flatMap { CmsChoiceList.period(of: runtime.parameters[$0]) } == op
        }
        return selection.contains(option.id)
    }

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var list: CmsChoiceList { CmsChoiceList(props) }
    private var slug: String { block.slug ?? block.id }
    private var querySlug: String? {
        props.string("optionsSource") == "query" ? props.string("querySlug").flatMap { $0.isEmpty ? nil : $0 } : nil
    }

    private var options: [CmsChoiceOption] {
        if let querySlug {
            guard case .ok(let result) = runtime.state(for: querySlug) else { return [] }
            return CmsChoiceList.queryOptions(result.rows, props: props)
        }
        return CmsChoiceList.writtenOptions(props)
    }

    private var loading: Bool {
        guard let querySlug else { return false }
        switch runtime.state(for: querySlug) {
        case .idle, .loading, .waiting: return true
        default: return false
        }
    }

    var body: some View {
        let options = self.options
        VStack(alignment: .leading, spacing: 0) {
            if let label = props.string("label"), !label.isEmpty {
                Text(label)
                    .font(runtime.theme.font(size: 17, weight: .semibold))
                    .foregroundStyle(runtime.theme.textPrimary)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            if loading && options.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            if list.look == "field" {
                if !options.isEmpty { field(options) }
            } else {
                addRow(isFirst: true)
                ForEach(CmsChoiceList.groups(options), id: \.section) { group in
                    if let section = group.section { heading(section) }
                    if group.section.map(isFolded) != true { ForEach(group.options) { row($0) } }
                }
            }
            addRow(isFirst: false)
            if let note {
                Label(note, systemImage: "clock")
                    .font(runtime.theme.font(size: 13, weight: .regular))
                    .foregroundStyle(runtime.theme.textSecondary)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if let querySlug { runtime.ensureLoaded(querySlug) }
            seed(options)
            guard let parameterId else { return }
            let now = runtime.parameters[parameterId]
            if list.remember, let left = CmsChoiceList.restoredPeriod(runtime.remembered(slug), props, parameter: now) {
                runtime.setParameter(parameterId, value: left)
            } else if let period = CmsChoiceList.startingPeriod(props, parameter: now) {
                runtime.setParameter(parameterId, value: CmsChoiceList.parameterValue(period))
            }
        }
        .onChange(of: optionIDs(options)) { _, _ in seed(self.options) }
        .cmsSheet(isPresented: $askingRange, size: .form, onDismiss: {
            if closeAfterRange {
                closeAfterRange = false
                runtime.closeDrawer()
            }
        }) {
            if props.string("rangePicker") == "calendar", let parameterId {
                CmsCalendarRangePicker(value: runtime.parameters[parameterId], tint: runtime.theme.primary,
                                       accent: runtime.theme.color(role: .accent), theme: runtime.theme, save: saveRange)
            } else {
                rangeSheet
            }
        }
        .cmsInspectorID("Cms.listSelector")
    }

    // MARK: Choosing

    /// A transient loading state isn't a successful empty query. The distinction
    /// matters when the last option is archived and the filter must be cleared.
    private func optionIDs(_ options: [CmsChoiceOption]) -> [String]? {
        if let querySlug {
            guard case .ok = runtime.state(for: querySlug) else { return nil }
        }
        // One that opens later is new then, and is ticked as a new one is.
        return options.filter { !$0.locked }.map(\.id)
    }

    private func seed(_ options: [CmsChoiceOption]) {
        guard let ids = optionIDs(options) else { return }
        let sync = querySlug != nil && list.selectNewOptions
        if var current = runtime.listChoices[slug] {
            guard sync, current.knownOptionIDs != Set(ids) else { return }
            let next = list.refreshed(current.selection, previous: current.knownOptionIDs ?? Set(ids), available: ids)
            let changed = next != current.selection
            current.knownOptionIDs = Set(ids)
            current.selection = next
            runtime.listChoices[slug] = current
            if changed { publish(options) }
        } else if !ids.isEmpty {
            let left = list.remember ? list.restored(runtime.remembered(slug), options) : nil
            runtime.listChoices[slug] = .init(selection: left ?? list.initialSelection(options), range: nil,
                                               knownOptionIDs: sync ? Set(ids) : nil)
            publish(options)
        }
    }

    /// What a locked option does in place of being chosen: the website's `lockedAction`, a page, a pop-up, an address or something of the app's own, or only says so.
    private func openLocked(_ option: CmsChoiceOption) {
        let action = props.object("lockedAction"), done = { if props.bool("closeOnChoice") == true { runtime.closeDrawer() } }
        if let modal = action?.said("modal") {
            runtime.setSelectedRows(CmsCardAction.modalOpenKey(modal), rows: [["open": .bool(true)]])
            done()
        } else if let page = action?.said("page") {
            runtime.closeDrawer()
            runtime.navigate(toPage: page)
        } else if let address = action?.said("url").flatMap(URL.init(string:)), ["http", "https"].contains(address.scheme?.lowercased() ?? "") {
            openURL(address)
        } else if let host = action?.said("host") {
            runtime.invokeCardHostAction(host, params: ["value": .string(option.id)], row: option.row)
        } else {
            Task { await showNote(action?.said("message") ?? "\(option.label) is locked") }
        }
    }

    private func choose(_ option: CmsChoiceOption) {
        if option.locked { return openLocked(option) }
        if option.placeholder {
            Task { await showNote("\(option.label) is coming soon") }
            return
        }
        if let op = option.predicate {
            // A period writes the shared date parameter; `between` asks for its dates first.
            if op == CmsRangePredicateOperator.between.rawValue {
                askingRange = true
            } else if let parameterId {
                runtime.setParameter(parameterId, value: CmsChoiceList.parameterValue(op))
                keepPeriod(op)
                if props.bool("closeOnChoice") == true { runtime.closeDrawer() }
            }
            return
        }
        // At once, no animation: the tick or lozenge must change as the finger lifts.
        setChoice(list.toggled(selection, option: option))
        publish(options)
    }

    private func publish(_ options: [CmsChoiceOption]) {
        let row = CmsChoiceList.output(selection, options: options)
        runtime.setSelectedRows(slug, rows: row.map { [$0] } ?? [])
    }

    private func showNote(_ message: String) async {
        withAnimation { note = message }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        withAnimation { if note == message { note = nil } }
    }

    private func keepPeriod(_ period: String, days: (String, String)? = nil) {
        guard list.remember else { return }
        var left = runtime.remembered(slug) ?? .init()
        (left.period, left.from, left.to) = (period, days?.0, days?.1)
        runtime.remember(left, in: slug)
    }

    private func saveRange(_ first: Date, _ last: Date) {
        guard let parameterId else { return }
        let picked = (CmsDatePredicate.iso(first), CmsDatePredicate.iso(max(first, last)))
        runtime.setParameter(parameterId, value: CmsChoiceList.parameterValue("between", range: picked))
        keepPeriod("between", days: picked)
        closeAfterRange = props.bool("closeOnChoice") == true
    }

    /// `between`: a date range, then the period is chosen.
    private var rangeSheet: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: $rangeStart, displayedComponents: .date)
                DatePicker("To", selection: $rangeEnd, in: rangeStart..., displayedComponents: .date)
            }
            .navigationTitle(options.first { $0.predicate == "between" }?.label ?? "Custom")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { askingRange = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saveRange(rangeStart, rangeEnd)
                        askingRange = false
                    }
                }
            }
        }
    }

    // MARK: On one line

    /// What is chosen, with its picture, as a form's own drop-down has it (`CmsDropdownChoice`): the rest open from it.
    private func field(_ options: [CmsChoiceOption]) -> some View {
        // The pictures' chain, written alone or in an object, or only their column.
        let image = props["image"]?.objectValue ?? props["image"]?.arrayValue.map { ["chain": .array($0)] } ?? [:], column = props.string("imageColumn") ?? ""
        let picture = image["chain"]?.arrayValue?.isEmpty != false && column.isEmpty ? nil : CmsColumnPresentation(key: column, json: ["image": .object(image)])
        return CmsDropdownChoice(runtime: runtime, label: props.string("label") ?? "",
                                 options: options.filter { !$0.placeholder }.map {
                                     CmsFormChoice(value: $0.id, label: $0.label, row: $0.row, icon: $0.symbol, color: $0.color)
                                 },
                                 picture: picture, allowsNone: list.minSelected == 0 && !list.defaultFirst,
                                 selection: Binding(get: { options.first(where: isChosen)?.id ?? "" }, set: { id in
                                     if let option = options.first(where: { $0.id == id }) { choose(option) } else { setChoice([]); publish(options) }
                                 }),
                                 capsule: true)
            .cmsInspectorID("Cms.listSelector.field")
    }

    // MARK: A row

    /// The room before the words (`leadingWidth`), for the words of several lists to stand under one another; nil, what is there needs.
    private var leadingWidth: CGFloat? { props.double("leadingWidth").flatMap { $0 > 0 ? CGFloat($0) : nil } }
    /// A picture's or a symbol's side (`iconSize`), else each kind's own.
    private var iconSize: CGFloat? { props.double("iconSize").flatMap { (10...40).contains($0) ? CGFloat($0) : nil } }

    /// A row as it is read: its tick, its picture and its words. The whole of its height is pressed.
    private func rowFace(_ option: CmsChoiceOption, chosen: Bool) -> some View {
        let ticks = list.look == "check" || (list.look == nil && list.multi && list.showCheckboxes)
        return HStack(spacing: leadingWidth == nil ? 12 : 0) {
            HStack(spacing: 12) {
                if ticks { tickBox(chosen: chosen, tint: optionColor(option)) }
                media(option)
            }
            .frame(width: leadingWidth, alignment: .leading)
            Text(option.label)
                .font(runtime.theme.font(size: 16, weight: .medium))
                .foregroundStyle(option.placeholder ? runtime.theme.textSecondary : runtime.theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let accessory = CmsButtonMenu.symbolName(option.accessory) {
                Image(systemName: accessory)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(runtime.color(props.string("accessoryColor")) ?? runtime.theme.color(role: .primary))
                    .accessibilityHidden(true)
            }
            if list.look == nil && !ticks && chosen {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(runtime.theme.color(role: .primary))
            }
        }
        .frame(height: 40)
        .contentShape(Rectangle())
    }

    /// The row that does something rather than being chosen: the last one, in the accent colour, or with `placement: 'first'` before
    /// the options and drawn as one of them.
    @ViewBuilder
    private func addRow(isFirst: Bool) -> some View {
        if let add = props.object("addRow"), (add.string("placement") == "first") == isFirst {
            let media = add.object("media")
            let option = CmsChoiceOption(label: add.string("label") ?? "", symbol: media?.string("symbol") ?? add.string("icon"),
                                         image: media?.string("image"), template: media?.bool("template") == true, placeholder: false, row: [:])
            if let named = CmsReportCycles(add["cycles"]), let cycles = cycles(named) {
                cyclesRow(option, named, cycles)
            } else {
                CmsActionButtonBlockView(block: .action(id: block.id + ".addRow", props: add), chrome: .row, leadingWidth: leadingWidth,
                                         face: isFirst ? AnyView(rowFace(option, chosen: false)) : nil)
                    // It was pressed while they were on their way, and there are none.
                    .onAppear {
                        guard awaitsCycles else { return }
                        awaitsCycles = false
                        if let page = add.string("targetPageSlug"), !page.isEmpty { runtime.navigate(toPage: page) }
                    }
            }
        }
    }

    // MARK: The site's own periods

    private enum Cycles: Equatable { case coming, known([CmsReportCycles.One]) }

    /// Nil where there are none, and the row does its action: a page that says why, or where one can be chosen.
    private func cycles(_ named: CmsReportCycles) -> Cycles? {
        switch runtime.state(for: named.query) {
        case .ok(let result):
            let list = named.list(result.rows)
            return list.isEmpty ? nil : .known(list)
        case .idle, .loading: return .coming
        default: return nil
        }
    }

    /// The row that puts the site's own periods in force (`cycles`), a period like the others: it is marked while one of them is shown.
    private func cyclesRow(_ option: CmsChoiceOption, _ named: CmsReportCycles, _ cycles: Cycles) -> some View {
        let chosen = parameterId.flatMap { CmsChoiceList.period(of: runtime.parameters[$0]) } == CmsReportCycles.period
        return Button { if cycles == .coming { awaitsCycles = true } else { enter(cycles) } } label: {
            rowFace(option, chosen: chosen).overlay(alignment: .trailing) { if awaitsCycles { ProgressView() } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .background { lozenge(chosen) }
        // Not before the menu is opened: they are asked of the site's server.
        .onAppear { if inDrawer { runtime.ensureLoaded(named.query) } }
        .onChange(of: cycles) { _, cycles in
            guard awaitsCycles, cycles != .coming else { return }
            awaitsCycles = false
            enter(cycles)
        }
        .cmsInspectorID("Cms.listSelector.cycles")
    }

    private func enter(_ cycles: Cycles) {
        guard let parameterId, case .known(let list) = cycles, let now = CmsReportCycles.underWay(list) else { return }
        runtime.setParameter(parameterId, value: now.parameter)
        if props.bool("closeOnChoice") == true { runtime.closeDrawer() }
    }

    /// What marks the chosen row reaches past its words on both sides, which stay under the list's heading.
    @ViewBuilder
    private func lozenge(_ isShown: Bool) -> some View {
        if isShown, list.look == "highlight" {
            // On a drawer, which is glass, clear glass; on a page the site's colour.
            Color.clear.modifier(GlassLozengeModifier(tint: inDrawer ? nil : runtime.theme.color(role: .primary)))
                .padding(.horizontal, -10)
        }
    }

    private func isFolded(_ section: String) -> Bool { folded[section] ?? (props.bool("collapsedSectionsByDefault") == true) }

    /// The heading over some of the options, which a tap folds them under.
    private func heading(_ section: String) -> some View {
        let isFolded = self.isFolded(section)
        return Button { folded[section] = !isFolded } label: {
            HStack(spacing: 8) {
                Text(section).font(runtime.theme.font(size: 16, weight: .bold)).foregroundStyle(runtime.theme.textPrimary).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: isFolded ? "chevron.right" : "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(runtime.theme.textPrimary)
                    .frame(width: 32)
                    .accessibilityHidden(true)
            }
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isFolded ? "Collapsed" : "Expanded")
        .cmsInspectorID("Cms.listSelector.section")
    }

    private func row(_ option: CmsChoiceOption) -> some View {
        let chosen = isChosen(option)
        return HStack(spacing: 10) {
            Button { choose(option) } label: { rowFace(option, chosen: chosen) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityHint(option.locked ? "Locked" : "")
            if option.locked {
                // One with a symbol of its own after its words says so by that.
                if option.accessory == nil {
                    Image(systemName: "lock").font(.system(size: 14)).foregroundStyle(runtime.theme.textSecondary).frame(width: 32).accessibilityHidden(true)
                }
            } else if let action = props.object("rowAction"), !option.hidesAction {
                // `form` keeps its templates; the presenter fills them from the row.
                CmsActionButtonBlockView(block: .action(id: "\(block.id).rowAction.\(option.id)",
                                                        props: filled(action, row: option.row)
                                                            .merging(["_formRow": .object(option.row)]) { a, _ in a }),
                                         // A picture of the site's own fills its square, and a symbol doesn't.
                                         chrome: .icon, iconSize: action.object("media")?.string("image") == nil ? 16 : 12)
                    .foregroundStyle(runtime.color(props.string("rowActionColor")) ?? runtime.theme.color(role: .primary))
            }
        }
        .frame(height: 40)
        .background { lozenge(chosen) }
        .cmsInspectorID("Cms.listSelector.option")
    }

    /// A tick box tinted with the option's colour: filled with a white tick
    /// when chosen, an outline when not.
    private func tickBox(chosen: Bool, tint: Color) -> some View {
        // `checkShape`: a box, or a round one, which is drawn a little smaller to look as large.
        let isRound = props.string("checkShape") == "circle", side: CGFloat = isRound ? 18 : 22
        let box = RoundedRectangle(cornerRadius: isRound ? side / 2 : 5, style: isRound ? .circular : .continuous)
        return ZStack {
            if chosen {
                box.fill(tint)
                Image(systemName: "checkmark")
                    .font(.system(size: isRound ? 9 : 12, weight: .bold))
                    .foregroundStyle(runtime.theme.color(role: .paper))
            } else {
                box.strokeBorder(tint, lineWidth: isRound ? 1.4 : 1.6)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// The option's icon: a symbol (nav icon key or SF Symbol), an image
    /// address, or a query row's picture through `imageColumn` (and its
    /// image chain, as a list row's).
    @ViewBuilder
    private func media(_ option: CmsChoiceOption) -> some View {
        let chain = CmsCalendarDecorations.imageChain(props["image"])
        if !chain.isEmpty {
            ZStack {
                if let symbol = option.symbol {
                    CmsMarkerView.badge(symbol, color: optionColor(option), size: 24)
                }
                CmsBadgePicture(row: option.row, chain: chain, background: props.string("imageBackground"), size: 24, radius: 12)
            }
            .accessibilityHidden(true)
        } else {
            legacyMedia(option)
        }
    }

    @ViewBuilder
    private func legacyMedia(_ option: CmsChoiceOption) -> some View {
        if let symbol = option.symbol, props.string("iconStyle") == "badge" {
            CmsMarkerView.badge(symbol, color: optionColor(option), size: 24)
        } else if let imageColumn = props.string("imageColumn"), !imageColumn.isEmpty, querySlug != nil {
            // `image: { chain }`, a list row picture's chain; else the column holds an address.
            let chain = props.object("image")?["chain"] ?? .array([])
            let picture = CmsColumnPresentation(key: imageColumn, json: ["image": .object(["chain": chain])])
            let candidates = picture.pictureCandidates(option.row)
            if !candidates.isEmpty {
                CmsColumnPicture(candidates: candidates, size: 26, cornerRadius: 13)
                    .accessibilityHidden(true)
            }
        } else if let image = option.image, !image.isEmpty {
            // Through the page's image cache: the drawer is made each time it opens, and its icons came in after it.
            CmsColumnPicture(candidates: [.url(image)], size: iconSize ?? 24, cornerRadius: 0,
                             fallback: AnyView(Color.clear.frame(width: iconSize ?? 24, height: iconSize ?? 24)), // keeps the labels in line
                             template: option.template
                                 ? (option.placeholder ? runtime.theme.textSecondary : runtime.theme.textPrimary) : nil,
                             fit: true)
                .accessibilityHidden(true)
        } else if let symbol = CmsButtonMenu.symbolName(option.symbol) {
            Image(systemName: symbol)
                .font(.system(size: iconSize ?? 18, weight: .medium))
                .foregroundStyle(option.placeholder ? runtime.theme.textSecondary : runtime.theme.textPrimary.opacity(0.85))
                .frame(width: iconSize ?? 26)
                .accessibilityHidden(true)
        }
    }

    /// An option's colour: a palette role, a CSS colour, else `primary`.
    private func optionColor(_ option: CmsChoiceOption) -> Color {
        if let raw = option.color, !raw.isEmpty {
            if let role = CmsPaletteRole(rawValue: raw) { return runtime.theme.color(role: role) }
            if let css = runtime.color(raw) { return css }
        }
        return runtime.theme.color(role: .primary)
    }

    /// A row action's text fields with `{column}` slots filled from the option's row.
    private func filled(_ action: [String: CmsJSON], row: [String: CmsJSON]) -> [String: CmsJSON] {
        action.mapValues { value in
            guard case .string(let text) = value, text.contains("{") else { return value }
            return .string(CmsListRowLayout.fill(text, row: row) { CmsColumnPresentation(key: $0, json: nil) } ?? text)
        }
    }
}
