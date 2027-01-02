import SwiftUI

private struct CmsAmountMenuKey: EnvironmentKey {
    static let defaultValue: CmsJSON? = nil
}

extension EnvironmentValues {
    var cmsAmountMenu: CmsJSON? {
        get { self[CmsAmountMenuKey.self] }
        set { self[CmsAmountMenuKey.self] = newValue }
    }
}

/// Line items for a two-decimal currency. The form can use
/// sum(items, minorUnits) without adding fractional currency values.
public struct CmsAmountList {
    public typealias Row = [String: CmsJSON]
    static let addWords = "＋ Add"

    public struct Option: Identifiable, Equatable {
        public enum Presentation { case amount, named, sheet }
        public let id: String
        let title: String
        let symbol: String
        let presentation: Presentation
        let defaultName: String
        /// Under the item's name in the list, e.g. how the amount is taxed.
        let detail: String?
        var itemForm: String?

        public init(_ id: String, title: String, symbol: String, presentation: Presentation = .amount,
                    defaultName: String? = nil, detail: String? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.presentation = presentation
            self.defaultName = defaultName ?? title
            self.detail = detail
        }
    }

    public struct Item: Identifiable, Equatable {
        public let id: String
        public let kind: String
        public let name: String
        public let minorUnits: Int
        var detail: String? = nil
        /// The end of the detail that a tap changes, drawn in the accent colour.
        var accent: String? = nil
        var pricing: UnitPrice? = nil
        /// The answers of its kind's switches (`addition.switches`), beside its name and amount on the row.
        var flags: [String: Bool] = [:]

        public var row: [String: CmsJSON] {
            var values: Row = ["id": .string(id), "kind": .string(kind), "name": .string(name),
                               "minorUnits": .number(Double(minorUnits))]
            if let pricing {
                values["quantity"] = .number(pricing.quantity)
                values["unitRateMinor"] = .number(pricing.rate)
            }
            for (name, on) in flags { values[name] = .bool(on) }
            return values
        }
    }

    /// A line of the parent form's own that is shown among the list's and changed elsewhere,
    /// e.g. what a rule added.
    public struct Line: Equatable {
        let name: String
        let detail: String?
        let amount: String
        let start: Date?

        /// `start` is a time, or a number of seconds since 1970.
        init?(_ row: Row) {
            guard let name = row.string("name"), !name.isEmpty else { return nil }
            self.name = name
            detail = row.string("detail").flatMap { $0.isEmpty ? nil : $0 }
            amount = row.string("amount") ?? ""
            start = Self.moment(row["start"])
        }

        static func moment(_ value: CmsJSON?) -> Date? {
            if case .number(let seconds)? = value { return Date(timeIntervalSince1970: seconds) }
            return CmsOperationValues.instant(value)
        }
    }

    enum Shown: Identifiable, Equatable {
        case item(Item)
        case line(Line, Int)

        var id: String {
            switch self {
            case .item(let item): "item." + item.id
            case .line(_, let index): "line.\(index)"
            }
        }
        var detail: String? {
            switch self {
            case .item(let item): item.detail
            case .line(let line, _): line.detail
            }
        }
    }

    /// What has a time goes by it. After those come the list's other items, then the parent's other lines.
    static func arranged(_ items: [Item], rows: CmsListItems, among lines: [Line]) -> [Shown] {
        let own = zip(items, rows).map { (shown: Shown.item($0), start: Line.moment($1["start"])) }
        let others = lines.enumerated().map { (shown: Shown.line($1, $0), start: $1.start) }
        let timed = (own + others).enumerated()
            .compactMap { index, entry in entry.start.map { (shown: entry.shown, start: $0, index: index) } }
            .sorted { ($0.start, $0.index) < ($1.start, $1.index) }
        return timed.map(\.shown) + (own + others).filter { $0.start == nil }.map(\.shown)
    }

    /// An optional item kind priced by the host, e.g. a rental for a date
    /// range. Plain amounts never go to the calculator or the child form.
    public struct Calculation {
        let option: Option
        let context: Row
        let price: (CmsListItems) throws -> CmsListItems
        let detail: (Row) -> (text: String, accent: String?)
        let editor: ((Row?, CmsListItems) -> ItemForm?)?

        public init(option: Option, context: Row, price: @escaping (CmsListItems) throws -> CmsListItems,
                    detail: @escaping (Row) -> String, editor: ((Row?, CmsListItems) -> ItemForm?)?) {
            self.init(option: option, context: context, price: price, accented: { (detail($0), nil) }, editor: editor)
        }

        init(option: Option, context: Row, price: @escaping (CmsListItems) throws -> CmsListItems,
             accented detail: @escaping (Row) -> (text: String, accent: String?), editor: ((Row?, CmsListItems) -> ItemForm?)?) {
            self.option = option
            self.context = context
            self.price = price
            self.detail = detail
            self.editor = editor
        }
    }

    /// A normal CMS record form. Saving returns one row with a stable ID.
    /// The receipt checks and reprices the complete group before committing.
    public struct ItemForm {
        let form: CmsFormDef
        let inputs: [CmsActionInputDef]
        let values: Row
        let bounds: [String: ClosedRange<Date>]
        let feedback: ((Row) -> CmsActionForm.LocalFeedback)?
        let save: (Row) throws -> Row

        public init(form: CmsFormDef, inputs: [CmsActionInputDef], values: Row = [:],
                    timestampBounds: [String: ClosedRange<Date>] = [:],
                    feedback: ((Row) -> CmsActionForm.LocalFeedback)? = nil,
                    save: @escaping (Row) throws -> Row) {
            var sheet = form
            sheet.presentation = "sheet"
            self.form = sheet
            self.inputs = inputs
            self.values = values
            self.bounds = timestampBounds
            self.feedback = feedback
            self.save = save
        }
    }

    let options: [Option]
    let flatOptions: [Option]
    let editTitle: String
    let symbol: String
    /// One page to add or change any plain amount on; nil keeps each kind's own prompt.
    var addition: CmsAmountAddition?

    /// Extra registered kinds can be added through a configured menu and
    /// edited on old receipts, without enlarging the default flat menu.
    public init(options: [Option], editTitle: String, symbol: String, menuOptions: [Option] = []) {
        flatOptions = options
        self.options = options + menuOptions
        self.editTitle = editTitle
        self.symbol = symbol
    }

    enum MenuItem: Equatable {
        case option(Option)
        case group(String, symbol: String?, items: [Option])
    }

    /// Resolve display choices against the host's current capabilities. The
    /// menu cannot create kinds, enable a disabled calculator or change a row.
    func menu(_ value: CmsJSON?, calculation: Calculation?) -> [MenuItem]? {
        guard let entries = value?.arrayValue else { return nil }
        var available = options
        if let calculation, calculation.editor != nil { available.append(calculation.option) }
        var seen = Set<String>()
        func text(_ value: CmsJSON?) -> String? {
            guard let s = value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !s.isEmpty else { return nil }
            return s
        }
        func choice(_ raw: CmsJSON, inGroup: Bool) -> Option? {
            guard let row = raw.objectValue, row["items"] == nil, let id = row.string("option"),
                  let option = available.first(where: { $0.id == id }),
                  seen.insert(id).inserted else { return nil }
            var choice = Option(id, title: text(row["label"]) ?? option.title,
                                symbol: text(row["symbol"]) ?? (inGroup ? "" : option.symbol),
                                presentation: option.presentation, defaultName: option.defaultName, detail: option.detail)
            if id != calculation?.option.id { choice.itemForm = text(row["itemForm"]) }
            return choice
        }
        let menu = entries.compactMap { raw -> MenuItem? in
            guard let row = raw.objectValue else { return nil }
            if let items = row["items"] {
                guard row["option"] == nil, let title = text(row["label"]),
                      let children = items.arrayValue else { return nil }
                let choices = children.compactMap { choice($0, inGroup: true) }
                return choices.isEmpty ? nil : .group(title, symbol: text(row["symbol"]), items: choices)
            }
            return choice(raw, inGroup: false).map(MenuItem.option)
        }
        return menu.isEmpty ? nil : menu
    }

    /// The complete text is read as one amount or not at all (`CmsTypedAmount`), so that an exponent or a third
    /// decimal cannot turn into a different amount on Save.
    public static func minorUnits(_ text: String, allowZero: Bool = false) -> Int? {
        guard let value = CmsTypedAmount.read(text), !value.hasPrefix("-") else { return nil }
        let parts = value.split(separator: ".")
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard let amount = Int32(String(parts[0]) + (fraction + "00").prefix(2)),
              allowZero || amount > 0 else { return nil }
        return Int(amount)
    }

    /// A summary can set a rate to zero. Keep that distinct from clearing a
    /// field, and do not relax the positive-amount rule for extra line items.
    static func promptValue(_ text: String, prefix: String?) -> String? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let prefix, !prefix.isEmpty, raw.hasPrefix(prefix) {
            raw.removeFirst(prefix.count)
            guard raw.first?.isCurrencySymbol != true else { return nil }
        }
        guard let amount = minorUnits(raw, allowZero: true) else { return nil }
        return String(format: "%d.%02d", amount / 100, amount % 100)
    }

    public func item(kind: String, name: String, amount: String, replacing old: Item? = nil) -> Item? {
        guard let option = options.first(where: { $0.id == kind }),
              let units = Self.minorUnits(amount), old == nil || old?.kind == kind else { return nil }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Item(id: old?.id ?? UUID().uuidString, kind: kind,
                    name: label.isEmpty ? old?.name ?? option.defaultName : label, minorUnits: units)
    }

    /// Validate the complete draft again at the receiving end. Never silently
    /// skip a bad line or bill one identifier twice.
    public func decode(_ rows: CmsListItems) -> [Item]? {
        decode(rows, calculated: nil)
    }

    private func decode(_ rows: CmsListItems, calculated: Calculation?) -> [Item]? {
        var ids = Set<String>()
        var result: [Item] = []
        for row in rows {
            guard let id = row["id"]?.stringValue, !id.isEmpty, ids.insert(id).inserted,
                  let kind = row["kind"]?.stringValue,
                  let name = row["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let raw = row["minorUnits"]?.doubleValue, let units = Int32(exactly: raw), units >= 0 else { return nil }
            let priced = kind == calculated?.option.id
            guard priced || (units > 0 && options.contains { $0.id == kind }) else { return nil }
            let detail = priced ? calculated?.detail(row) : options.first { $0.id == kind }?.detail.map { ($0, nil) }
            var line = Item(id: id, kind: kind, name: name, minorUnits: Int(units), detail: detail?.text, accent: detail?.accent)
            if !priced, row["quantity"] != nil || row["unitRateMinor"] != nil {
                guard let pricing = UnitPrice(row), pricing.minorUnits == line.minorUnits else { return nil }
                line.pricing = pricing
            }
            for one in addition?.switches[kind] ?? [] { if case .bool(let on)? = row[one.name] { line.flags[one.name] = on } }
            if let own = addition?.detail(line) { line.detail = own }
            result.append(line)
        }
        return result
    }

    enum Problem: LocalizedError {
        case changed, invalid
        var errorDescription: String? {
            switch self {
            case .changed: "This entry changed. Reopen the item and try again."
            case .invalid: "Check the amounts before saving."
            }
        }
    }

    /// Keep extra fields (periods, rate overrides, etc.) on the actual rows.
    /// A refresh can update prices but must not remove, reorder or add items.
    func receipt(_ rows: CmsListItems, calculation: Calculation?) throws -> (rows: CmsListItems, lines: [Item]) {
        var updated = rows
        if let calculation {
            let kind = calculation.option.id
            guard !options.contains(where: { $0.id == kind }) else { throw Problem.invalid }
            let indices = rows.indices.filter { rows[$0].string("kind") == kind }
            if !indices.isEmpty {
                let priced = try calculation.price(indices.map { rows[$0] })
                guard priced.count == indices.count else { throw Problem.invalid }
                for (index, row) in zip(indices, priced) {
                    guard row.string("kind") == kind, row["id"] == rows[index]["id"] else { throw Problem.invalid }
                    updated[index] = row
                }
            }
        }
        guard let lines = decode(updated, calculated: calculation) else { throw Problem.invalid }
        return (updated, lines)
    }

    struct Edit: Identifiable {
        let id = UUID()
        let original: CmsListItems
        let context: Row?
        let kind: String
        let index: Int?
        let input: ItemForm

        init?(_ calculation: Calculation, rows: CmsListItems, editing: Item? = nil) {
            guard let make = calculation.editor else { return nil }
            let key = calculation.option.id
            let position = editing.flatMap { item in
                rows.firstIndex { $0.string("kind") == key && $0.string("id") == item.id }
            }
            guard editing == nil || (editing?.kind == key && position != nil) else { return nil }
            index = position
            original = rows
            context = calculation.context
            kind = key
            guard let form = make(position.map { rows[$0] }, rows.filter { $0.string("kind") == key })
            else { return nil }
            input = form
        }

        init?(option: Option, form: ItemForm, rows: CmsListItems, editing: Item?) {
            let position = editing.flatMap { rows.firstIndex(of: $0.row) }
            guard editing == nil || (editing?.kind == option.id && position != nil) else { return nil }
            index = position
            original = rows
            context = nil
            kind = option.id
            input = form
        }

        func applying(_ values: Row?, to rows: CmsListItems, spec: CmsAmountList,
                      calculation: Calculation?) throws -> CmsListItems {
            guard rows == original else { throw Problem.changed }
            if let context {
                guard let calculation, calculation.context == context,
                      calculation.option.id == kind, calculation.editor != nil else { throw Problem.changed }
            } else {
                guard calculation?.option.id != kind, spec.options.contains(where: { $0.id == kind })
                else { throw Problem.changed }
            }
            var result = rows
            if let values {
                let row = try input.save(values)
                guard row.string("kind") == kind else { throw Problem.invalid }
                if let index {
                    guard row["id"] == rows[index]["id"] else { throw Problem.invalid }
                    result[index] = row
                } else if context != nil {
                    result.insert(row, at: rows.prefix { $0.string("kind") == kind }.count)
                } else {
                    result.append(row)
                }
            } else if let index {
                result.remove(at: index)
            } else { throw Problem.invalid }
            return try spec.receipt(result, calculation: calculation).rows
        }
    }
}

/// A list field registered by the host. Add and edit have separate temporary
/// text from the parent form. A successful edit writes one whole list.
public struct CmsAmountListEditor<Actions: View>: View {
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsAmountMenu) private var amountMenu
    @Environment(\.cmsListShut) private var shut
    @Binding private var items: CmsListItems
    private let spec: CmsAmountList
    private let theme: CmsPortalTheme
    private let additionalActions: Actions
    private var calculation: CmsAmountList.Calculation?
    /// The parent's own lines to show among the items. Nil keeps the items in the list's order.
    private var others: [CmsAmountList.Line]?
    @State private var entry: CmsAmountList.Edit?
    @State private var openFailed = false
    @State private var selected: CmsAmountList.Option?
    @State private var editing: CmsAmountList.Item?
    @State private var name = ""
    @State private var amount = ""
    @State private var prompt = false
    @State private var sheet = false
    @State private var adding: CmsAmountAddition.Draft?
    @ScaledMetric(relativeTo: .body) private var rowHeight = 44.0
    @ScaledMetric(relativeTo: .body) private var detailHeight = 52.0

    public init(items: Binding<CmsListItems>, spec: CmsAmountList, theme: CmsPortalTheme) where Actions == EmptyView {
        self.init(items: items, spec: spec, theme: theme) { EmptyView() }
    }

    /// Use inside a CMS list field, where the parent supplies the runtime.
    public init(items: Binding<CmsListItems>, spec: CmsAmountList, theme: CmsPortalTheme,
                calculation: CmsAmountList.Calculation) where Actions == EmptyView {
        self.init(items: items, spec: spec, theme: theme)
        self.calculation = calculation
    }

    package init(items: Binding<CmsListItems>, spec: CmsAmountList, theme: CmsPortalTheme,
         calculation: CmsAmountList.Calculation, among others: [CmsAmountList.Line]?) where Actions == EmptyView {
        self.init(items: items, spec: spec, theme: theme, calculation: calculation)
        self.others = others
    }

    /// A host may include a specialised action before the free-form item.
    public init(items: Binding<CmsListItems>, spec: CmsAmountList, theme: CmsPortalTheme,
                @ViewBuilder additionalActions: () -> Actions) {
        _items = items
        self.spec = spec
        self.theme = theme
        self.additionalActions = additionalActions()
    }

    private var draft: CmsAmountList.Item? {
        guard let selected else { return nil }
        return spec.item(kind: selected.id, name: name, amount: amount, replacing: editing)
    }

    private func begin(_ option: CmsAmountList.Option, editing item: CmsAmountList.Item? = nil) {
        if option.itemForm != nil || item?.pricing != nil,
           let form = spec.localForm(option, definitions: runtime.mutationDefs, editing: item) {
            entry = .init(option: option, form: form, rows: items, editing: item)
            return
        }
        if let addition = spec.addition {
            adding = addition.draft(option, editing: item)
            return
        }
        selected = option
        editing = item
        name = item?.name ?? ""
        amount = item.map { String(format: "%d.%02d", $0.minorUnits / 100, $0.minorUnits % 100) } ?? ""
        if option.presentation == .sheet && item == nil { sheet = true } else { prompt = true }
    }

    private func commit() {
        guard let draft else { return }
        var updated = items
        if let editing {
            guard let index = updated.firstIndex(of: editing.row) else { return }
            updated[index] = draft.row
        } else {
            updated.append(draft.row)
        }
        items = updated
    }

    /// What the page came to: a new line at the end, or the changed one where it was.
    private func keep(_ item: CmsAmountList.Item, replacing old: CmsAmountList.Item?) {
        guard let old else { items.append(item.row); return }
        guard let index = items.firstIndex(where: { $0.string("id") == old.id && $0.string("kind") == old.kind }) else { return }
        items[index] = item.row
    }

    private func remove(_ item: CmsAmountList.Item) {
        guard let index = items.firstIndex(where: { $0.string("id") == item.id && $0.string("kind") == item.kind }) else { return }
        items.remove(at: index)
    }

    private var promptTitle: String {
        if selected?.presentation == .sheet { return selected?.title ?? spec.editTitle }
        if editing != nil || selected?.presentation == .named { return spec.editTitle }
        return selected?.title ?? spec.editTitle
    }

    public var body: some View {
        let original = items
        let result = Result { try spec.receipt(original, calculation: calculation) }
        let refreshed = try? result.get().rows
        VStack(alignment: .leading, spacing: 0) {
            switch result {
            case .success(let receipt):
                // The first of its rows is as far from the line over it as the rest are from each other.
                lines(receipt.lines, rows: receipt.rows).padding(.top, receipt.lines.isEmpty ? 0 : -3)
                if !shut { addMenu(calculation) }
            case .failure(let problem):
                Text(problem.localizedDescription).font(theme.lettered(.formError, theme.font(.subheadline))).foregroundStyle(theme.formError(theme.error))
                if let calculation { recovery(original, option: calculation.option) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: refreshed, initial: true) { _, updated in
            if let updated, updated != original, original == items { items = updated }
        }
        .cmsSheet(item: $entry) { edit in
            let input = edit.input
            let remove: (() -> String?)? = edit.index == nil ? nil : { apply(edit, values: nil) }
            CmsActionForm.localEditor(runtime: runtime, form: input.form, inputs: input.inputs,
                                      values: input.values, timestampBounds: input.bounds,
                                      feedback: input.feedback, onDelete: remove,
                                      onClose: { entry = nil }) { values in
                apply(edit, values: values)
            }
            .tint(theme.accent)
        }
        .ripulAlert("Unable to open this item", isPresented: $openFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check the form values and try again.")
        }
        .ripulAlert(promptTitle, isPresented: $prompt) {
            if editing != nil || selected?.presentation == .named {
                TextField("Name", text: $name)
            }
            amountField("Amount")
            Button(editing == nil ? "Add" : "Save") { commit() }
                .disabled(draft == nil)
            if let editing {
                Button("Delete", role: .destructive) { remove(editing) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .cmsSheet(isPresented: $sheet) { sheetForm }
        .cmsSheet(item: $adding) { draft in
            if let addition = spec.addition {
                CmsAmountAdditionSheet(addition: addition, spec: spec, theme: theme.onRaisedCards,
                                       save: { keep($0, replacing: draft.editing) },
                                       remove: draft.editing.map { item in { remove(item) } }, draft: draft)
            }
        }
    }

    @ViewBuilder
    private func menuLabel(_ title: String, symbol: String?) -> some View {
        if let symbol, !symbol.isEmpty { Label(title, systemImage: symbol) }
        else { Text(title) }
    }

    private func action(_ option: CmsAmountList.Option, _ calculation: CmsAmountList.Calculation?) -> some View {
        Button {
            if let calculation, calculation.option.id == option.id {
                entry = .init(calculation, rows: items)
                openFailed = entry == nil
            } else {
                begin(option)
            }
        } label: { menuLabel(option.title, symbol: option.symbol) }
    }

    private func addMenu(_ calculation: CmsAmountList.Calculation?) -> some View {
        RipulMenu { Group {
            if let menu = spec.menu(amountMenu, calculation: calculation) {
                ForEach(menu.indices, id: \.self) { index in
                    switch menu[index] {
                    case .option(let option):
                        action(option, calculation)
                    case .group(let title, let symbol, let choices):
                        RipulMenu {
                            ForEach(choices) { action($0, calculation) }
                        } label: { menuLabel(title, symbol: symbol) }
                    }
                }
                additionalActions
            } else {
                ForEach(spec.flatOptions.filter { $0.presentation != .named }) { action($0, nil) }
                if let calculation, calculation.editor != nil {
                    action(calculation.option, calculation)
                }
                additionalActions
                ForEach(spec.flatOptions.filter { $0.presentation == .named }) { action($0, nil) }
            }
        }.tint(Color.primary) } label: {
            Text(CmsAmountList.addWords)
                .font(theme.font(size: 14, weight: .medium))
                .foregroundStyle(theme.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .fixedSize()
        .menuOrder(.fixed)
        // It takes a tap over 44 points and the room of its one line of text.
        .padding(.vertical, -12)
        .cmsInspectorID("Cms.amountList.add")
    }

    /// A range change can invalidate a priced row. Leave ordinary amounts
    /// editable and let the user remove the row without trusting its totals.
    @ViewBuilder
    private func recovery(_ rows: CmsListItems, option: CmsAmountList.Option) -> some View {
        let indices = rows.indices.filter { rows[$0].string("kind") == option.id }
        if !indices.isEmpty {
            List(indices, id: \.self) { index in
                Button("Remove " + (rows[index].string("name") ?? option.title), role: .destructive) {
                    if items == rows { items.remove(at: index) }
                }
                .frame(minHeight: rowHeight)
                .listRowInsets(EdgeInsets())
            }
            .listStyle(.plain).scrollDisabled(true)
            .frame(height: rowHeight * CGFloat(indices.count))
        }
        let plain = rows.filter { $0.string("kind") != option.id }
        if let valid = spec.decode(plain) {
            lines(valid, rows: plain)
            addMenu(nil)
        }
    }

    private func apply(_ edit: CmsAmountList.Edit, values: CmsAmountList.Row?) -> String? {
        do {
            items = try edit.applying(values, to: items, spec: spec, calculation: calculation)
            return nil
        } catch { return error.localizedDescription }
    }

    @ViewBuilder
    private func lines(_ items: [CmsAmountList.Item], rows: CmsListItems) -> some View {
        let shown = others.map { CmsAmountList.arranged(items, rows: rows, among: $0) } ?? items.map(CmsAmountList.Shown.item)
        if !shown.isEmpty {
            List(shown) { row in
                Group {
                    switch row {
                    case .item(let item): itemLine(item)
                    case .line(let line, _):
                        CmsAmountLine(name: line.name, detail: line.detail, amount: line.amount, editable: false, theme: theme)
                            .accessibilityElement(children: .combine)
                            .cmsInspectorID("Cms.amountList.fixedLine")
                    }
                }
                .frame(minHeight: height(row))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, rowHeight)
            .scrollDisabled(true)
            .frame(height: shown.reduce(0) { $0 + height($1) })
        }
    }

    private func height(_ row: CmsAmountList.Shown) -> CGFloat { row.detail == nil ? rowHeight : detailHeight }

    private func itemLine(_ item: CmsAmountList.Item) -> some View {
        let calculated = item.kind == calculation?.option.id
        let editable = !shut && (!calculated || calculation?.editor != nil)
        return Button {
            if calculated, let calculation {
                entry = .init(calculation, rows: items, editing: item)
                openFailed = entry == nil
            } else if let option = spec.editOption(item.kind, menu: amountMenu, calculation: calculation) {
                begin(option, editing: item)
            }
        } label: {
            // What a tap changes is in the accent colour: the amount, or the part of the detail it is worked out from.
            CmsAmountLine(name: item.name, detail: item.detail, accent: item.accent,
                          amount: spec.symbol + CmsFormText.show(number: Double(item.minorUnits) / 100, format: "#,##0.00"),
                          accentsAmount: others != nil && !calculated && !shut, editable: editable, theme: theme)
            .frame(minHeight: height(.item(item)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!editable)
        .cmsInspectorID("Cms.amountList.line")
        .swipeActions(edge: .trailing, allowsFullSwipe: !shut) {
            if !shut { Button("Delete", role: .destructive) { remove(item) } }
        }
    }

    private func amountField(_ placeholder: String) -> some View {
        TextField(placeholder, text: $amount)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
    }

    private func sheetCard<Content: View>(_ label: String, @ViewBuilder field: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(theme.lettered(.formLabel, theme.font(size: 14, weight: .medium))).foregroundStyle(theme.formLabel(theme.textSecondary))
            field().font(theme.font(size: 17, weight: .regular)).accessibilityLabel(label)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var sheetForm: some View {
        VStack(spacing: 8) {
            Text(selected?.title ?? "")
                .font(theme.font(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 18)
            ScrollView {
                VStack(spacing: 14) {
                    sheetCard("Description (optional)") {
                        TextField(selected?.defaultName ?? "", text: $name)
                    }
                    sheetCard("Amount (\(spec.symbol))") { amountField("0.00") }
                    HStack(spacing: 20) {
                        Spacer()
                        Button("Cancel") { sheet = false }
                            .foregroundStyle(theme.warning).frame(minHeight: 44)
                        Button("Add") {
                            guard draft != nil else { return }
                            commit()
                            sheet = false
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(theme.primaryContrast)
                        .controlSize(.large)
                        .buttonBorderShape(.capsule)
                        .disabled(draft == nil)
                        .cmsInspectorID("Cms.amountList.submit")
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(theme.textPrimary)
        .background(theme.background.ignoresSafeArea())
        .tint(theme.primary)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}


/// Shared by editable lists and read-only records. The caller supplies interactivity.
struct CmsAmountLine: View {
    let name: String
    let detail: String?
    var accent: String? = nil
    let amount: String
    var accentsAmount = false
    let editable: Bool
    var isTotal = false
    let theme: CmsPortalTheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                // The rows' heights are worked out before they are drawn: a long name shrinks rather than taking another line.
                Text(name).font(theme.lettered(isTotal ? .formHeading : .formSum, usual)).foregroundStyle(ink)
                    .lineLimit(detail == nil ? 2 : 1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(Self.accented(detail, end: accent, theme.accent))
                        .font(theme.lettered(.formHint, theme.font(size: 12, weight: .regular))).foregroundStyle(theme.formHint(theme.textSecondary))
                }
            }
            Spacer(minLength: 0)
            Text(amount).font(theme.lettered(isTotal ? .formHeading : .formSum, usual))
                .foregroundStyle(accentsAmount ? theme.formValue(theme.accent) : ink)
                .fixedSize()
            if editable {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .font(usual)
        .foregroundStyle(theme.textPrimary)
    }

    private var usual: Font { theme.font(size: isTotal ? 16 : 15, weight: isTotal ? .semibold : .regular) }
    private var ink: Color { theme.part(isTotal ? .formHeading : .formSum) ?? theme.textPrimary }

    /// The text with its end, when it ends so, in another colour.
    static func accented(_ text: String, end: String?, _ colour: Color) -> AttributedString {
        var styled = AttributedString(text)
        if let end, !end.isEmpty, text.hasSuffix(end), let range = styled.range(of: end, options: .backwards) {
            styled[range].foregroundColor = colour
        }
        return styled
    }
}
