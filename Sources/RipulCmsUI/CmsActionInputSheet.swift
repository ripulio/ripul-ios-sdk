import SwiftUI

/// The form an action button shows before it runs a mutation whose action
/// contract names inputs nothing on the page supplies: the native twin of the
/// web's `ActionInputDialog`. A system `Form` with Cancel and Save in the
/// toolbar, one native control per input type (text and number fields, a
/// toggle, date pickers, a picker for choices). Save is enabled once the
/// required inputs are filled and the shared rules pass (`CmsActionForm`).
///
/// Save confirms (when the mutation asks to) and runs through `onSave`, which
/// returns the server's refusal or nil. A refusal stays in the form with the
/// values; success closes it.
///
/// With `item` it is the form of one item of a form's list: it opens with the
/// item's values and hands them back, and nothing is sent.
struct CmsActionInputSheet: View {
    struct Item {
        var values: [String: CmsJSON]
        /// "Add" for a new one, "Done" for one that was there.
        var saveLabel: String
        var onDone: ([String: CmsJSON]) -> Void
        /// Takes the item away; nil when it can't be.
        var onRemove: (() -> Void)?
    }

    @ObservedObject var runtime: CmsRuntime
    let title: String
    let inputs: [CmsActionInputDef]
    /// The saved action it is the form of. Nil for one thing of a form's list.
    var mutation: CmsMutationDef?
    /// Asked once what is typed is right, before it is sent.
    let question: CmsQuestion?
    let onSave: ([String: CmsJSON]) async -> String?
    let item: Item?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: [String: CmsActionForm.Draft]
    @State private var carried = CmsCarriedMoments()
    @State private var running = false
    @State private var failure: String?
    @State private var pending: [String: CmsJSON]?
    @State private var pendingConflict: (conflict: CmsMutationConflict, params: [String: CmsJSON])?

    init(runtime: CmsRuntime, title: String, inputs: [CmsActionInputDef], mutation: CmsMutationDef?, question: CmsQuestion?,
         onSave: @escaping ([String: CmsJSON]) async -> String?) {
        self.runtime = runtime
        self.title = title
        self.inputs = inputs
        self.mutation = mutation
        self.question = question
        self.onSave = onSave
        item = nil
        _draft = State(initialValue: CmsActionForm.initialDraft(inputs))
    }

    init(runtime: CmsRuntime, title: String, inputs: [CmsActionInputDef], item: Item) {
        self.runtime = runtime
        self.title = title
        self.inputs = inputs
        self.item = item
        question = nil
        onSave = { _ in nil }
        _draft = State(initialValue: CmsActionForm.draft(inputs, values: item.values))
    }

    /// Hidden and computed inputs are the record form's; never drawn here. An item's are also shown by their `showWhen`.
    private var shown: [CmsActionInputDef] {
        let kept = item == nil ? [] : CmsFormSteps.hidden(inputs, values: CmsActionForm.showValues(inputs, draft: draft))
        return inputs.filter { $0.hidden != true && $0.fromComputed == nil && !kept.contains($0.name) }
    }

    /// An item is checked by what is drawn of it: what isn't came with it.
    private var validation: CmsActionForm.Validation { CmsActionForm.validate(item == nil ? inputs : shown, draft: draft) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(shown) { input in
                        field(input).cmsFormBox(input.name)
                        if let message = validation.errors.first(where: { $0.field == input.name })?.message {
                            Text(message)
                                .font(runtime.theme.lettered(.formError, .ripul(.footnote)))
                                .foregroundStyle(runtime.theme.formError(Color.ripul(.danger)))
                                .cmsInspectorID("Cms.actionInputSheet.fieldError")
                        } else if let note = input.description, !note.isEmpty {
                            Text(note)
                                .font(runtime.theme.lettered(.formHint, .ripul(.footnote)))
                                .foregroundStyle(runtime.theme.formHint(Color.ripul(.textSecondary)))
                                .cmsFormBox(input.name)
                        }
                    }
                    .cmsSiteLettering(runtime.theme)
                }
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(runtime.theme.formError(Color.ripul(.danger)))
                            .cmsInspectorID("Cms.actionInputSheet.failure")
                    }
                }
                if let remove = item?.onRemove {
                    Section {
                        Button(role: .destructive) { remove(); dismiss() } label: {
                            // Its picture too: a list's tint is the colour of what it offers.
                            Label("Remove", systemImage: "trash").frame(maxWidth: .infinity)
                                .foregroundStyle(runtime.theme.part(.formDelete) ?? runtime.theme.error)
                        }
                        .cmsSiteLettering(runtime.theme)
                        .cmsInspectorID("Cms.actionInputSheet.remove")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(running)
            .cmsFormFields(runtime.theme)
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(running)
                        .cmsFormCancel(runtime.theme)
                        .cmsInspectorID("Cms.actionInputSheet.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if running {
                        ProgressView()
                    } else {
                        Button(item?.saveLabel ?? "Save", action: save)
                            .disabled(!validation.ready)
                            .cmsFormSave(runtime.theme)
                            .cmsInspectorID("Cms.actionInputSheet.save")
                    }
                }
            }
            .ripulAlert(question?.heading ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button(question?.cancel ?? "Cancel", role: .cancel) {}
                Button(question?.label ?? "Save", role: question?.destructive == true ? .destructive : nil) { if let params = pending { run(params) } }
            } message: {
                if let detail = question?.detail { Text(detail) }
            }
            .ripulAlert(
                pendingConflict?.conflict.message ?? "Conflict",
                isPresented: Binding(get: { pendingConflict != nil }, set: { if !$0 { pendingConflict = nil } })
            ) {
                Button(pendingConflict?.conflict.confirmLabel ?? "Continue anyway") {
                    if let pendingConflict {
                        var retried = pendingConflict.params
                        retried[pendingConflict.conflict.retryParam] = .object([
                            "value": .bool(true),
                            "type": .string("boolean"),
                        ])
                        run(retried)
                    }
                }
                Button("Cancel", role: .cancel) { pendingConflict = nil }
            } message: {
                Text(pendingConflict?.conflict.summaryText() ?? "Matching items already exist.")
            }
        }
        .cmsInteractiveDismissDisabled(running)
        .tint(runtime.theme.primary)
        .modifier(CmsFormOfAction(mutation: mutation) { Set(shown.map(\.name)) })
        .onChange(of: runtime.formsArePages, initial: true) { _, isAsked in if isAsked { becomePage() } }
    }

    /// The same as a page of the app's, for whoever is changing it there (`CmsRecordFormSheet.becomePage`).
    private func becomePage() {
        guard let mutation, item == nil, let push = runtime.pushFormPage else { return }
        let id = UUID(), runtime = runtime, names = Set(inputs.map(\.name)), was = inputs, save = onSave
        let snapshot = CmsRecordFormRequest.Snapshot(draft: draft, baseline: draft, record: [:])
        let isPushed = push(id) {
            let now = runtime.mutationDefs[mutation.slug] ?? mutation, inputs = now.action?.inputs?.filter { names.contains($0.name) } ?? was
            return AnyView(CmsRecordFormSheet(runtime: runtime, mutation: now, inputs: inputs, values: [:], onSave: save, presentation: .page, snapshot: snapshot, onClose: { runtime.closeFormPage?(id, $0) }).environmentObject(runtime))
        }
        if isPushed { dismiss() }
    }

    private func save() {
        let check = validation
        guard check.ready else { return }
        if let item {
            item.onDone(CmsFormValues.item(item.values, saved: check.values, fields: inputs))
            dismiss()
            return
        }
        let params = CmsActionForm.typedParams(inputs, values: check.values)
        if question != nil { pending = params } else { run(params) }
    }

    private func run(_ params: [String: CmsJSON]) {
        pending = nil
        pendingConflict = nil
        failure = nil
        running = true
        Task {
            let refusal = await onSave(params)
            running = false
            if let conflict = runtime.lastMutationConflict {
                runtime.lastMutationConflict = nil
                pendingConflict = (conflict, params)
            } else if let refusal {
                failure = refusal
            } else {
                dismiss()
            }
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private func field(_ input: CmsActionInputDef) -> some View {
        #if os(iOS)
        Group { plainField(input) }
            .modifier(CmsScanning(theme: runtime.theme, input: input, value: textBinding(input.name), choices: {
                guard CmsActionForm.control(for: input) == .choice else { return nil }
                guard let query = input.optionsQuery else { return .init(rows: (input.options?.choices ?? []).map { ["value": .string($0.value)] }, valueColumn: "value") }
                if case .ok(let result) = runtime.state(for: query.querySlug) { return .init(rows: result.rows, valueColumn: query.valueColumn) }
                return .init(rows: nil, valueColumn: query.valueColumn)
            }))
        #else
        plainField(input)
        #endif
    }

    @ViewBuilder
    private func plainField(_ input: CmsActionInputDef) -> some View {
        let label = input.displayLabel
        switch CmsActionForm.control(for: input) {
        case .toggle:
            Toggle(isOn: boolBinding(input.name)) { CmsFieldName(label, isChoice: true) }
                .cmsInspectorID("Cms.actionInputSheet.toggle")
        case .date, .dateTime, .time:
            dateField(input, label: label)
        case .choice:
            if let query = input.optionsQuery {
                CmsActionQueryPicker(runtime: runtime, input: input, query: query, label: label, selection: textBinding(input.name))
            } else {
                choicePicker(input, theme: runtime.theme, label: label,
                             choices: (input.options?.choices ?? []).map { ($0.value, ($0.label?.isEmpty == false ? $0.label : nil) ?? $0.value) },
                             selection: textBinding(input.name))
            }
        case .multiline:
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(runtime.theme.lettered(.formLabel, .ripul(.footnote))).foregroundStyle(runtime.theme.formLabel(Color.ripul(.textSecondary)))
                TextField(input.isRequired ? "Required" : "Optional", text: textBinding(input.name), axis: .vertical)
                    .lineLimit(3...8)
                    .cmsFormValue(runtime.theme)
                    .autocorrectionDisabled()
                    .cmsInspectorID("Cms.actionInputSheet.multiline")
            }
        case .markdown:
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(runtime.theme.lettered(.formLabel, .ripul(.footnote))).foregroundStyle(runtime.theme.formLabel(Color.ripul(.textSecondary)))
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    RipulMarkdownEditor(
                        text: textBinding(input.name),
                        placeholder: input.description ?? "Write in Markdown…",
                        minHeight: 150,
                        maxCharacters: input.validation?.maxLength,
                        showTemplates: false,
                        identifier: "Cms.actionInputSheet.markdown.\(input.name)"
                    )
                } else {
                    TextField(label, text: textBinding(input.name), axis: .vertical).lineLimit(4...10)
                }
                #else
                TextField(label, text: textBinding(input.name), axis: .vertical).lineLimit(4...10)
                #endif
            }
        case .tags:
            CmsTagChipField(
                label: label,
                placeholder: input.description ?? "Add tag…",
                tags: tagsBinding(input.name),
                suggestions: tagSuggestions(for: input),
                accent: runtime.theme.primary
            )
            .onAppear {
                if let query = input.optionsQuery { runtime.ensureLoaded(query.querySlug) }
            }
        case .file:
            #if os(iOS)
            CmsFileAnswerField(runtime: runtime, input: input, answer: Binding(
                get: { CmsActionForm.fileAnswer(draft[input.name]) },
                set: { draft[input.name] = $0.map { .preserved($0) } ?? .text(""); failure = nil }))
            #else
            Text("Open this form on an iPhone to add \(label).")
            #endif
        case .rating:
            #if os(iOS)
            CmsRatingField(theme: runtime.theme, input: input, text: textBinding(input.name))
            #endif
        case .location:
            #if os(iOS)
            CmsPlaceField(theme: runtime.theme, input: input, text: textBinding(input.name))
            #endif
        case .unsupported, .list, .dates:
            // A list or a set of days is entered in the record form (CmsRecordFormSheet).
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(runtime.theme.font(.subheadline, weight: .medium))
                Text("Requires a newer version of the app to edit.")
                    .font(runtime.theme.font(.caption))
                    .foregroundStyle(.secondary)
            }
        case .duration:
            CmsDurationField(label: label, unit: input.unit ?? "minutes", value: textBinding(input.name))
        case .number, .text:
            LabeledContent {
                TextField(label, text: textBinding(input.name), prompt: runtime.theme.formPrompt(input.isRequired ? "Required" : "Optional") ?? Text(input.isRequired ? "Required" : "Optional"))
                    .multilineTextAlignment(.trailing)
                    .cmsFormValue(runtime.theme)
                    #if os(iOS)
                    .cmsTyping(CmsTyping(input))
                    #endif
                    .cmsInspectorID("Cms.actionInputSheet.textField")
            } label: { CmsFieldName(label) }
        }
    }

    /// A required date shows a picker straight away; an optional one has a
    /// toggle that adds it, as Reminders does for a due date. A date that must
    /// come after another (`after`) offers nothing earlier than it, as an
    /// event's end does in Calendar.
    @ViewBuilder
    private func dateField(_ input: CmsActionInputDef, label: String) -> some View {
        let control = CmsActionForm.control(for: input)
        let components: DatePickerComponents = control == .date ? [.date] : input.asksTimeOnly ? [.hourAndMinute] : [.date, .hourAndMinute]
        let binding = dateBinding(input.name)
        let lower = lowerBound(for: input)
        let style = CmsDatePickerStyle.resolve(input, form: nil)
        if control == .date, input.confirmsDay {
            let dates = input.dayPickerDates()
            CmsDatePickerRow(input: input, form: nil, selection: binding.binding,
                             suggestion: dates.suggestion, lower: lower, upper: dates.latest,
                             tint: runtime.theme.primary).lettered(runtime.theme)
            if !input.isRequired, binding.wrappedValue != nil {
                Button("Clear") { binding.wrappedValue = nil }
            }
        } else if style != .sheet {
            // `floating` or `inline` (`picker` on the input): a row showing the value.
            if !input.isRequired {
                Toggle(label, isOn: Binding(
                    get: { binding.wrappedValue != nil },
                    set: { binding.wrappedValue = $0 ? (binding.wrappedValue ?? max(defaultDate(components), lower ?? .distantPast)) : nil }
                ))
                .cmsInspectorID("Cms.actionInputSheet.dateToggle")
            }
            if input.isRequired || binding.wrappedValue != nil {
                CmsDatePickerRow(label: input.isRequired ? label : "", selection: binding.unwrapped, lower: lower,
                                 dateOnly: components == [.date], style: style, tint: runtime.theme.primary,
                                 timeOnly: components == [.hourAndMinute]) { carried.settle() }.lettered(runtime.theme)
            }
        } else if input.isRequired {
            datePicker(label, selection: binding.unwrapped, from: lower, components: components)
                .cmsInspectorID("Cms.actionInputSheet.datePicker")
        } else {
            Toggle(label, isOn: Binding(
                get: { binding.wrappedValue != nil },
                set: { binding.wrappedValue = $0 ? (binding.wrappedValue ?? max(defaultDate(components), lower ?? .distantPast)) : nil }
            ))
            .cmsInspectorID("Cms.actionInputSheet.dateToggle")
            if binding.wrappedValue != nil {
                datePicker(label, selection: binding.unwrapped, from: lower, components: components)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .cmsInspectorID("Cms.actionInputSheet.datePicker")
            }
        }
    }

    @ViewBuilder
    private func datePicker(_ label: String, selection: Binding<Date>, from lower: Date?,
                            components: DatePickerComponents) -> some View {
        if let lower {
            DatePicker(selection: selection, in: lower..., displayedComponents: components) { CmsFieldName(label) }
        } else {
            DatePicker(selection: selection, displayedComponents: components) { CmsFieldName(label) }
        }
    }

    /// The earliest value an input that must come after another may take.
    private func lowerBound(for input: CmsActionInputDef) -> Date? {
        if input.type == "timestamp", input.asksTimeOnly { return nil } // any time will do: an earlier one is the next day's
        if input.type == "date", input.after == nil, let key = input.minimumDateFrom,
           case .date(let start?)? = draft[key] { return start }
        guard let rule = input.after,
              case .date(let start?)? = draft[rule.input] else { return nil }
        return CmsActionForm.earliest(after: start, control: CmsActionForm.control(for: input))
    }

    /// Sets a date. Moving one that others must come after moves them with it
    /// and keeps the length between, as moving an event's start does (`after.carry`).
    private func setDate(_ name: String, _ picked: Date?) {
        func held(_ name: String?) -> Date? { name.flatMap { if case .date(let day)? = draft[$0] { return day } else { return nil } } }
        let previous = held(name), input = inputs.first { $0.name == name }
        let value = picked.map { input?.type == "timestamp" && input?.asksTimeOnly == true
            ? CmsTimeOnly.moment($0, current: previous, after: held(input?.after?.input)) : $0 }
        draft[name] = .date(value)
        failure = nil
        guard let previous, let value else { return }
        for input in inputs {
            guard let rule = input.after, rule.input == name, case .date(let own?)? = draft[input.name] else { continue }
            draft[input.name] = .date(carried.move(input.name, own, by: rule, from: previous, to: value))
        }
    }

    private func defaultDate(_ components: DatePickerComponents) -> Date {
        let draft = CmsActionForm.initialDraft([CmsActionInputDef(name: "d", type: components.contains(.hourAndMinute) ? "timestamp" : "date", required: true)])
        if case .date(let d)? = draft["d"], let d { return d }
        return Date()
    }

    // MARK: - Bindings

    private func textBinding(_ name: String) -> Binding<String> {
        Binding(
            get: { if case .text(let t)? = draft[name] { return t } else { return "" } },
            set: { draft[name] = .text($0); failure = nil }
        )
    }

    private func boolBinding(_ name: String) -> Binding<Bool> {
        Binding(
            get: { if case .bool(let b)? = draft[name] { return b } else { return false } },
            set: { draft[name] = .bool($0); failure = nil }
        )
    }

    private func tagsBinding(_ name: String) -> Binding<[String]> {
        Binding(
            get: { if case .tags(let items)? = draft[name] { return items } else { return [] } },
            set: { draft[name] = .tags($0); failure = nil }
        )
    }

    private func tagSuggestions(for input: CmsActionInputDef) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        if let query = input.optionsQuery, case .ok(let res) = runtime.state(for: query.querySlug) {
            for row in res.rows {
                guard let val = row[query.valueColumn].map({ CmsCards.text($0) }), !val.isEmpty else { continue }
                if seen.insert(val.lowercased()).inserted { out.append(val) }
            }
        }
        for choice in input.options?.choices ?? [] {
            if !choice.value.isEmpty && seen.insert(choice.value.lowercased()).inserted { out.append(choice.value) }
        }
        return out
    }

    private func dateBinding(_ name: String) -> DateDraftBinding {
        DateDraftBinding(binding: Binding(
            get: { if case .date(let d)? = draft[name] { return d } else { return nil } },
            set: { setDate(name, $0) }
        ))
    }
}

/// An optional date with a non-optional view for a picker.
private struct DateDraftBinding {
    let binding: Binding<Date?>
    var wrappedValue: Date? {
        get { binding.wrappedValue }
        nonmutating set { binding.wrappedValue = newValue }
    }
    var unwrapped: Binding<Date> {
        Binding(get: { binding.wrappedValue ?? Date() }, set: { binding.wrappedValue = $0 })
    }
}

/// A picker of an input's choices: a menu for a few, a pushed list for many.
@ViewBuilder
private func choicePicker(_ input: CmsActionInputDef, theme: CmsPortalTheme, label: String, choices: [(value: String, label: String)],
                          selection: Binding<String>) -> some View {
    let none = input.isRequired ? "Choose" : "None"
    // Something that has to be answered isn't put back to nothing: "Choose" is there until it is (as in a form's page).
    let all = (!input.isRequired || selection.wrappedValue.isEmpty ? [(value: "", label: none)] : []) + choices
    let picker = RipulPicker(label, selection: selection) { ForEach(all, id: \.value) { Text($0.label).tag($0.value) } }
    let menu = CmsMenuChoice(theme: theme, label: label, selection: selection, shown: choices.first { $0.value == selection.wrappedValue }?.label ?? none,
                             waits: selection.wrappedValue.isEmpty && input.isRequired) { ForEach(all, id: \.value) { Text($0.label).tag($0.value) } }
    #if os(iOS)
    if choices.count > 7 {
        picker.pickerStyle(.navigationLink).cmsInspectorID("Cms.actionInputSheet.picker")
    } else {
        menu.pickerStyle(.menu).cmsInspectorID("Cms.actionInputSheet.picker")
    }
    #else
    menu.pickerStyle(.menu).cmsInspectorID("Cms.actionInputSheet.picker")
    #endif
}

/// Choices from a saved query, run through the runtime as the page's queries
/// are: as the signed-in member, with the query's own parameter sources.
private struct CmsActionQueryPicker: View {
    @ObservedObject var runtime: CmsRuntime
    let input: CmsActionInputDef
    let query: CmsActionOptionsQuery
    let label: String
    let selection: Binding<String>

    var body: some View {
        Group {
            switch runtime.state(for: query.querySlug) {
            case .ok(let result):
                let choices = CmsActionForm.options(from: result.rows, query: query)
                if choices.isEmpty {
                    LabeledContent { Text("No choices") } label: { CmsFieldName(label) }
                } else if CmsActionForm.choiceStyle(input, themeInputs: runtime.themeConfig?.inputs) == "dropdown" {
                    // As in a record form: each option's picture, its descriptionColumn as a subtitle.
                    CmsDropdownChoice(runtime: runtime, label: label,
                                      options: CmsDropdownChoice.options(rows: result.rows, query: query),
                                      picture: CmsDropdownChoice.picture(input: input, query: query),
                                      allowsNone: !input.isRequired, selection: selection)
                } else {
                    choicePicker(input, theme: runtime.theme, label: label, choices: choices, selection: selection)
                }
            case .error(let message):
                LabeledContent {
                    Text(message).font(runtime.theme.lettered(.formError, .ripul(.footnote))).foregroundStyle(runtime.theme.formError(Color.ripul(.danger))).lineLimit(3)
                } label: { CmsFieldName(label) }
            case .waiting(let reason):
                LabeledContent { Text(reason).font(runtime.theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary)) } label: { CmsFieldName(label) }
            case .idle, .loading:
                LabeledContent { ProgressView() } label: { CmsFieldName(label) }
            }
        }
        .onAppear { runtime.ensureLoaded(query.querySlug) }
    }
}
