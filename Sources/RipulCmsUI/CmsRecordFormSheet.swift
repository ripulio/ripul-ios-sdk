import SwiftUI

/// A record's form opened from a list row or a card (`openRowForm`, a card's
/// `open: { form }`): the mutation, the values it opens with (filled from
/// the row), the delete mutation, and an optional query loading the record.
struct CmsRecordFormRequest: Identifiable {
    var id = UUID()
    var spec: CmsRowFormSpec
    /// The row the form was opened from: what `{column}` templates fill from.
    var row: [String: CmsJSON]
    /// An action button's own form: its inputs and its save, in place of the spec's run.
    var custom: Custom?
    /// Reopening the same edit must keep its original revision, including any
    /// values fetched by `load`. Fetching again would overwrite unsaved edits.
    struct Snapshot {
        let draft: [String: CmsActionForm.Draft]
        let baseline: [String: CmsActionForm.Draft]
        let record: [String: CmsJSON]
    }
    var snapshot: Snapshot?
    var updates: CmsRecordSource.Updates?
    /// Resolved input values are local to this form. Keep them off the tapped row.
    var sessionFields: [String: CmsJSON]?
    /// An optional choice to resolve before a calendar entry offers its first time.
    var initialChoice: CmsDayChoice?
    var pendingReview: CmsReviewTrigger?
    /// Its record, read before the form opened.
    var opened: Destination?
    /// Which form it is, for one that is left to finish later.
    var kept = CmsKeptFormSource()
    /// What was tapped, before its row chose a form of it.
    private var link: CmsRowFormSpec?

    struct Custom {
        var title: String? = nil
        var inputs: [CmsActionInputDef]
        var values: [String: CmsJSON] = [:]
        var deleteMutation: CmsMutationDef? = nil
        var deleteLabel: String? = nil
        var onSave: ([String: CmsJSON]) async -> String?
        var onDelete: (([String: CmsJSON]) async -> String?)? = nil
        var editableValues: Bool = false
    }

    /// An action button's form: the mutation, the inputs it asks, optional starting values, its save.
    init(
        mutationSlug: String,
        title: String? = nil,
        inputs: [CmsActionInputDef],
        values: [String: CmsJSON] = [:],
        deleteMutation: CmsMutationDef? = nil,
        deleteLabel: String? = nil,
        editableValues: Bool = false,
        kept: CmsKeptFormSource = .init(),
        onSave: @escaping ([String: CmsJSON]) async -> String?,
        onDelete: (([String: CmsJSON]) async -> String?)? = nil
    ) {
        self.kept = kept
        self.spec = CmsRowFormSpec(mutationSlug: mutationSlug)
        self.row = [:]
        self.custom = Custom(
            title: title,
            inputs: inputs,
            values: values,
            deleteMutation: deleteMutation,
            deleteLabel: deleteLabel,
            onSave: onSave,
            onDelete: onDelete,
            editableValues: editableValues
        )
    }

    /// Opens a queued offline mutation for in-place editing and deletion when
    /// the tapped row is an optimistic overlay stamped with `_offline_queue_id`.
    @MainActor
    static func offlineQueuedItem(from row: [String: CmsJSON], runtime: CmsRuntime) -> CmsRecordFormRequest? {
        guard let idText = row["_offline_queue_id"]?.stringValue,
              let queueId = UUID(uuidString: idText),
              let item = runtime.outbox.items.first(where: { $0.id == queueId }),
              let mutation = runtime.mutationDefs[item.mutationSlug] else { return nil }
        let inputs = mutation.action?.inputs ?? []
        guard !inputs.isEmpty else { return nil }
        var startingValues: [String: CmsJSON] = [:]
        for (key, raw) in item.params {
            if let unwrapped = CmsOfflineOutbox.unwrapScalar(raw) {
                startingValues[key] = unwrapped
            }
        }
        let inputNames = Set(inputs.map(\.name))
        return CmsRecordFormRequest(
            mutationSlug: item.mutationSlug,
            inputs: inputs,
            values: startingValues,
            deleteLabel: "Delete",
            editableValues: true,
            onSave: { newParams in
                guard let current = runtime.outbox.items.first(where: { $0.id == queueId }) else {
                    return "This offline change has already synced. Close and reopen the record to edit it."
                }
                var merged = current.params
                for name in inputNames { merged.removeValue(forKey: name) }
                for (k, v) in newParams { merged[k] = v }
                switch runtime.updateOfflineOutboxItem(queueId, params: merged) {
                case .updated:
                    runtime.showNotice("Offline change updated")
                    return nil
                case .syncingInProgress:
                    return "This change is currently syncing — please wait a moment and try again."
                case .notFound:
                    return "This offline change has already synced. Close and reopen the record to edit it."
                }
            },
            onDelete: { _ in
                guard let current = runtime.outbox.items.first(where: { $0.id == queueId }) else {
                    return "This offline change has already synced. Close and reopen the record to delete it."
                }
                if case .syncing = current.status {
                    return "This change is currently syncing — please wait a moment and try again."
                }
                runtime.discardOfflineOutboxItem(queueId)
                runtime.showNotice("Offline change deleted")
                return nil
            }
        )
    }

    /// What a tapped row opens: its form, or nil where it leads to a page instead (`CmsRowFormSpec.Opens`), which opens now,
    /// or to the paywall (`CmsRowFormSpec.needs`), which opens the form once they have bought it.
    @MainActor
    static func opening(_ spec: CmsRowFormSpec, row: [String: CmsJSON], runtime: CmsRuntime) -> CmsRecordFormRequest? {
        let form = spec.form(for: row)
        guard !form.needsNewerApp else {
            runtime.showNotice("Update the app to open this.")
            return nil
        }
        if let need = CmsNeed(form.needs), !runtime.allows(need, row: row, then: .openForm(spec), query: nil) { return nil }
        guard let opens = form.opens else { return CmsRecordFormRequest(spec: spec, row: row) }
        if let query = opens.query {
            runtime.setSelectedRows(query, rows: [row.merging(values(templates: opens.params, row: row)) { _, new in new }])
        }
        runtime.navigate(toPage: opens.page)
        return nil
    }

    /// A form as it stands, as the row that what it leads to is opened on: its record, what has been entered over that, and what is worked out.
    static func row(from values: CmsFormValues, record: [String: CmsJSON]) -> [String: CmsJSON] {
        var row = record.merging(CmsActionForm.showValues(values.inputs, draft: values.draft)) { $1 }
        for def in values.computed {
            switch values.value(def.name) {
            case .number(let n): row[def.name] = .number(n)
            case .text(let t): row[def.name] = .string(t)
            case .blank: row[def.name] = nil
            }
        }
        return row
    }

    /// What a form asks its record with (`load`), from the row it is opened on.
    static func params(_ load: CmsRowFormSpec.Load, row: [String: CmsJSON]) -> [String: String] {
        load.params.mapValues { CmsFormText.fill($0) { name, _ in row[name].map { CmsCards.text($0) } ?? "" } }
    }

    /// What a form's link opens, its `values` filled from that form as it stands. One slot alone is the value itself, as on a card's row.
    @MainActor
    static func linked(_ spec: CmsRowFormSpec, from values: CmsFormValues, record: [String: CmsJSON], runtime: CmsRuntime) -> CmsRecordFormRequest? {
        let row = row(from: values, record: record)
        // One that reads its own record is filled from that. This form only says which.
        guard spec.load == nil else { return opening(spec, row: row, runtime: runtime) }
        let given = spec.values.mapValues { template in slot(template).flatMap { row[$0] } ?? .string(values.fill(template)) }
        var spec = spec
        // Filled already: a brace somebody typed is not a slot.
        spec.values = Dictionary(uniqueKeysWithValues: given.keys.map { ($0, "{\($0)}") })
        return opening(spec, row: row.merging(given) { $1 }, runtime: runtime)
    }

    /// The form the row opens: the spec's first variant whose `when` holds, else the spec.
    init(spec: CmsRowFormSpec, row: [String: CmsJSON]) {
        self.spec = spec.form(for: row)
        self.row = row
        link = spec
    }

    /// The form of its card's other side, for one opened from a card with two (`row.flip`).
    var turned: CmsRecordFormRequest? {
        guard let link, let other = row.object(CmsRichListSpec.otherSide) else { return nil }
        var (next, back) = (CmsRecordFormRequest(spec: link, row: other), row)
        guard next.spec.applies(to: other), !next.spec.needsNewerApp, next.spec.opens == nil, next.spec.needs == nil else { return nil }
        back[CmsRichListSpec.otherSide] = nil
        next.row[CmsRichListSpec.otherSide] = .object(back)
        return next
    }

    /// What is shut on the form, and why, in this record's words.
    var locked: CmsRowFormSpec.Locked? {
        spec.locked.map { lock in
            .init(open: lock.open, note: lock.note.map { CmsFormText.fill($0) { name, _ in row[name].map { CmsCards.text($0) } ?? "" } })
        }
    }

    func readOnlyRecord(_ mutation: CmsMutationDef) -> CmsReadOnlyRecord? {
        guard spec.isReadOnly, spec.mutationSlug == mutation.slug else { return nil }
        return CmsReadOnlyRecord(mutation, bindings: sessionFields ?? Self.values(spec, row: row),
                                 placeholders: spec.readOnly?.placeholders ?? [:],
                                 note: spec.readOnly?.note.map { CmsFormText.fill($0) { name, _ in row[name].map { CmsCards.text($0) } ?? "" } })
    }

    func resolved(_ mutation: CmsMutationDef, client: CmsClient, runner: CmsApiOperationRunner? = nil) async throws -> Self {
        guard case .regular(let form) = try await destination(mutation, client: client, runner: runner, allowPrivate: false)
        else { throw CmsApiFailure.invalidOperation }
        return form
    }

    indirect enum Destination {
        case regular(CmsRecordFormRequest)
        case protected(CmsPrivateRecord)
    }

    func destination(_ mutation: CmsMutationDef, client: CmsClient, runner: CmsApiOperationRunner?,
                     allowPrivate: Bool) async throws -> Destination {
        if let trigger = pendingReview {
            guard trigger.accepts(mutation), spec.mutationSlug == trigger.form,
                  client.readOnlyReason == nil, !spec.isReadOnly, custom == nil,
                  trigger.identity([row]) != nil else { throw CmsApiFailure.invalidOperation }
            let library: CmsApiOperationRunner
            if let external = client.operationLibrary { library = try await external() }
            else if let runner { library = runner }
            else { throw CmsApiFailure.invalidOperation }
            guard let definition = library.sessions[trigger.session],
                  definition.review?.formSlug == trigger.form else { throw CmsApiFailure.invalidOperation }
            let detail = try await CmsRecordEditSession.open(definition, row: row, runner: library, readOnly: false)
            var loaded = self
            loaded.sessionFields = detail.fields
            loaded.updates = detail.updates
            return .regular(loaded)
        }
        let declared = mutation.action?.form?.editSessionSlug
        let localSource = spec.source.flatMap { client.recordSource($0, for: mutation.slug) }
        if declared != nil || (spec.source != nil && localSource == nil && client.operationLibrary != nil) {
            guard mutation.slug == spec.mutationSlug, spec.isReadOnly || client.readOnlyReason == nil,
                  spec.load == nil, custom == nil else { throw CmsApiOperationRunner.Failure.invalidOperation }
            let library: CmsApiOperationRunner
            if let runner, declared != nil { library = runner }
            else if let external = client.operationLibrary { library = try await external() }
            else { throw CmsApiOperationRunner.Failure.invalidOperation }
            let slug = try library.binding(mutation: mutation.slug, source: spec.source, declared: declared)
            if library.privateReceipts[slug] != nil {
                guard allowPrivate, !spec.isReadOnly, spec.values.isEmpty, spec.actions.isEmpty,
                      spec.deleteMutationSlug == nil, spec.applies(to: row), snapshot == nil,
                      mutation.action?.enabled != false, mutation.action?.inputs?.isEmpty != false,
                      mutation.action?.computed?.isEmpty != false, mutation.action?.after == nil,
                      mutation.action?.form?.steps.isEmpty != false, mutation.action?.form?.sections.isEmpty != false,
                      mutation.action?.form?.computed.isEmpty != false, mutation.action?.form?.presets == nil,
                      mutation.paramSources?.isEmpty != false else { throw CmsApiFailure.invalidOperation }
                return .protected(try await CmsPrivateRecord.open(slug, mutation: mutation.slug, row: row, runner: library))
            }
            let detail = try await library.resolve(editSessionSlug: slug, mutation: mutation.slug, row: row, readOnly: spec.isReadOnly)
            var loaded = self
            if spec.isReadOnly && !spec.values.isEmpty {
                loaded.sessionFields = Self.values(spec, row: row.merging(detail.fields) { _, fresh in fresh })
            } else { loaded.sessionFields = detail.fields }
            loaded.updates = detail.updates
            return .regular(loaded)
        }
        if localSource == nil, spec.mutationSlug == mutation.slug, spec.source != nil,
           spec.load == nil, custom == nil, client.embedsRecord(for: mutation.slug),
           spec.isReadOnly || client.readOnlyReason == nil { return .regular(self) }
        guard let source = localSource, spec.mutationSlug == mutation.slug else { throw URLError(.unsupportedURL) }
        var resolved = self
        let detail = try await source.record(row)
        resolved.row.merge(detail.fields) { _, new in new }
        if !spec.isReadOnly { resolved.updates = detail.updates }
        return .regular(resolved)
    }

    func resolvedReadOnlyRecord(_ mutation: CmsMutationDef, client: CmsClient) async throws -> CmsReadOnlyRecord {
        guard spec.isReadOnly else { throw URLError(.unsupportedURL) }
        let loaded = try await resolved(mutation, client: client)
        guard let record = loaded.readOnlyRecord(mutation) else { throw URLError(.cannotParseResponse) }
        return record
    }

    /// `values`' templates filled from a row.
    static func values(_ spec: CmsRowFormSpec, row: [String: CmsJSON]) -> [String: CmsJSON] {
        values(templates: spec.values, row: row)
    }

    /// The name in a template that is one slot and nothing else.
    private static func slot(_ template: String) -> String? {
        let trimmed = template.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"), trimmed.dropFirst().dropLast().allSatisfy({ $0 != "{" && $0 != "}" && $0 != "|" }) else { return nil }
        return String(trimmed.dropFirst().dropLast())
    }

    static func values(templates: [String: String], row: [String: CmsJSON]) -> [String: CmsJSON] {
        templates.mapValues { template in
            // A template that is one slot keeps the column's own value (a
            // list's array, a number), else the filled text.
            if let column = slot(template) { return row[column] ?? .null }
            return .string(CmsFormText.fill(template) { name, _ in row[name].map { CmsCards.text($0) } ?? "" })
        }
    }
}

/// A full-row target for a checkbox with the same accessibility semantics as a switch.
private struct CmsCheckboxStyle: ToggleStyle {
    let tint: Color
    /// The box while it isn't ticked, as quiet as the ring of an option that isn't chosen.
    let idle: Color
    var font: Font = .ripul(.subheadline, weight: .medium)
    var round = false
    /// Alone on a card, the row is as tall as its line; the tap area stays full size.
    var compact = false
    /// One of the small rows at a form's foot, its ring in the same colour ticked or not.
    var foot = false

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: compact ? 9 : 10) {
                Image(systemName: round ? (configuration.isOn ? "checkmark.circle.fill" : "circle")
                                        : (configuration.isOn ? "checkmark.square.fill" : "square"))
                    .font(foot ? .system(size: 18, weight: .light) : compact ? .system(size: 21) : .title3) // theme-exempt: an SF Symbol's size, not text
                    .frame(width: foot ? 18 : nil)
                    .foregroundStyle(configuration.isOn ? tint : idle)
                    .accessibilityHidden(true)
                configuration.label
                    .font(font)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(tint)
            // At the foot, as far under the line over it as the next row's words are, and close to that row.
            .frame(maxWidth: .infinity, minHeight: foot ? 30 : compact ? 23 : 44, alignment: foot ? .bottomLeading : .leading)
            .contentShape(Rectangle().inset(by: compact ? -12 : foot ? -6 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

/// A sheet's title in the site's typeface, as its cards are.
struct CmsSheetTitle: ToolbarContent {
    let title: String
    let theme: CmsPortalTheme

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(title).font(theme.font(.headline, weight: .semibold)).foregroundStyle(theme.textPrimary).lineLimit(1)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A choice's ring on a raised card, the chosen one all but filled by its dot, as the system's `largecircle.fill.circle` is.
private struct CmsRadioRing: View {
    let theme: CmsPortalTheme
    let selected: Bool
    var size: CGFloat = 24

    var body: some View {
        Circle()
            .strokeBorder(selected ? theme.formSelected(theme.accent) : theme.textSecondary, lineWidth: size * 0.078)
            .overlay { if selected { Circle().fill(theme.formSelected(theme.accent)).padding(size * 0.157) } }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// One item of a review, retaining its original identity during query refresh.
struct CmsFormReviewItem {
    let spec: CmsRowFormSpec.Review
    let context: String?
    let progress: String?
    /// Goes on to the next: whether this one was saved, or another of its actions was run, and whether nothing on it was changed.
    let complete: (_ saved: Bool, _ asItWas: Bool) -> Void
}

public extension CmsActionForm {
    /// Local checks can explain a refusal or show a running estimate next to
    /// an inline or pinned sheet button. A blank, incomplete draft needs no message.
    struct LocalFeedback: Equatable {
        public let canSave: Bool
        public let message: String?

        public init(canSave: Bool, message: String? = nil) {
            self.canSave = canSave
            self.message = message
        }
    }

    /// Use the record form in the host's navigation stack for a local draft,
    /// or set presentation to sheet when presenting it as a sheet's content.
    /// Callbacks get validated values before mutation parameter encoding.
    /// A refusal keeps the draft open. Back belongs to the enclosing stack, or is onBack's on a page nothing pushed.
    /// Supply onDelete only for an existing item. The form confirms removal.
    /// Bounded timestamp rows use the system picker, showing the date only
    /// when the interval spans days. Feedback must have no side effects.
    @MainActor
    static func localEditor(runtime: CmsRuntime, form: CmsFormDef, inputs: [CmsActionInputDef],
                            values: [String: CmsJSON] = [:],
                            timestampBounds: [String: ClosedRange<Date>] = [:],
                            canSave: @escaping ([String: CmsJSON]) -> Bool = { _ in true },
                            feedback: (([String: CmsJSON]) -> LocalFeedback)? = nil,
                            onDelete: (() -> String?)? = nil,
                            onBack: (() -> Void)? = nil,
                            onClose: @escaping () -> Void,
                            onSave: @escaping ([String: CmsJSON]) -> String?) -> some View {
        var action = CmsActionConfigDef(inputs: inputs)
        action.form = form
        let definition = CmsMutationDef(slug: "local", name: form.title, action: action)
        let editor = LocalEditor(timestampBounds: timestampBounds, canSave: canSave, feedback: feedback, back: onBack)
        let deletion: (([String: CmsJSON]) async -> String?)? = onDelete.map { remove in { _ in remove() } }
        return CmsRecordFormSheet(runtime: runtime, mutation: definition, inputs: inputs, values: values,
                                  onSave: { onSave($0) }, localEditor: editor, onDelete: deletion,
                                  presentation: form.presentation == "sheet" ? .sheet : .page,
                                  onClose: { _ in onClose() })
    }

    internal struct LocalEditor {
        let timestampBounds: [String: ClosedRange<Date>]
        let canSave: ([String: CmsJSON]) -> Bool
        let feedback: (([String: CmsJSON]) -> LocalFeedback)?
        var back: (() -> Void)?

        func check(_ values: [String: CmsJSON]) -> LocalFeedback {
            for (key, range) in timestampBounds {
                guard let value = values[key], value != .null else { continue }
                guard case .string(let text) = value, let date = CmsActionForm.parseTimestamp(text), range.contains(date) else {
                    return LocalFeedback(canSave: false, message: "Choose a time within the available range.")
                }
            }
            guard canSave(values) else { return LocalFeedback(canSave: false) }
            return feedback?(values) ?? LocalFeedback(canSave: true)
        }
    }
}

/// The record form: the mutation's `action.form` laid out natively (sections,
/// rows of tiles, a summary with a total, a list input's items), a title
/// from its computed values, Save in the bar, Delete at the foot. Closing
/// with changes asks first. Without a `form`, the inputs in one section.
struct CmsRecordFormSheet: View {
    @ObservedObject var runtime: CmsRuntime
    let mutation: CmsMutationDef
    private let readOnly: CmsReadOnlyRecord?
    /// Drawn whole, with only some of its inputs open (`readOnly.open`).
    private let locked: CmsRowFormSpec.Locked?
    /// The inputs the form asks for (the button's supplied ones left out).
    let inputs: [CmsActionInputDef]
    let deleteMutation: CmsMutationDef?
    let titleOverride: String?
    /// The delete button's word (`deleteLabel`, "Archive"), else "Delete".
    let deleteLabel: String
    /// `load`: the query that reads the whole record, its params, and the
    /// values it fills (the request's templates over its first row).
    let load: (slug: String, params: [String: CmsJSON], fill: ([String: CmsJSON]) -> [String: CmsJSON])?
    let onSave: ([String: CmsJSON]) async -> String?
    /// Only local editors submit values directly, without a mutation or its conflict state.
    let localEditor: CmsActionForm.LocalEditor?
    /// Delete, given the record's values: the row's, with the loaded record's over them.
    let onDelete: (([String: CmsJSON]) async -> String?)?
    /// `actions`: more buttons, each running another mutation with the record.
    let actions: [(label: String, run: ([String: CmsJSON]) async -> String?)]
    let reviewItem: CmsFormReviewItem?
    /// The page a pending review opened from: its words for Save, Undo and Delete, and where each goes.
    let reviewPage: CmsReviewTrigger?
    /// An undo that was refused: the next Back leaves the review as it is, so the page is never a trap offline.
    @State private var undoRefused = false
    /// `sheet` (in its own stack) or `page` (pushed on the tab's stack, under the site's masthead).
    var presentation: CmsMasthead.Presentation = .sheet
    /// Embedded directly inside a page (`recordForm` block) with no modal or nested `ScrollView`.
    var inline: Bool = false
    /// The quick flip to the other presentation, with what was typed; nil when the site doesn't offer it.
    var onFlip: ((CmsRecordFormRequest.Snapshot) -> Void)?
    /// Closes a pushed form and its steps. A save may name a chooser to close as well.
    var onClose: ((String?) -> Void)?

    @State private var dismiss = CmsDismissal()
    @State private var draft: [String: CmsActionForm.Draft]
    /// Choices that follow from what is entered (`optionsQuery.suggest`), by input, until the person makes their own.
    @State private var suggestions: [String: String] = [:]
    /// Inputs whose choice has just been added: what it fills comes with its row, once the list is read again.
    @State private var addedChoices: Set<String> = []
    /// The calendar a copy goes to, by name.
    @State private var copyPlace: String?
    @State private var baseline: [String: CmsActionForm.Draft]
    /// The choices the form asked for by itself as it opened (`autoOpen`), from nothing.
    @State private var startedWith: Set<String> = []
    private let updates: CmsRecordSource.Updates?
    @State private var receipt: CmsRecordSource.Receipt?
    @State private var acknowledged: [String: CmsActionForm.Draft]?
    @State private var pendingChange: Task<Void, Never>?
    private enum FormAlert {
        case discard(String)
        case restoreFailure(String)
        case changeFailure(String)
        case timeIssue(String)
        case rangeOverlap(title: String, message: String)
        case conflict(CmsMutationConflict, [String: CmsJSON])
        case confirmSave(params: [String: CmsJSON], CmsQuestion)
        case confirmRule(values: [String: CmsJSON], rule: CmsFormDef.ConfirmOnSubmitRule)
        case confirmDelete(String, detail: String?)
        case confirmUndo(String)
        /// A review's other action (`review.confirmation`). Asked here, not beside its button: the form's own accent is on everything
        /// in it, and would be on the answers.
        case confirmAlternative(String)

        var title: String {
            switch self {
            case .discard(let message): return message
            case .restoreFailure: return "Couldn’t restore the saved record"
            case .changeFailure(let message), .timeIssue(let message): return message
            case .rangeOverlap(let title, _): return title
            case .conflict(let conflict, _): return conflict.message
            case .confirmSave(_, let asks): return asks.heading
            case .confirmRule(_, let rule): return rule.heading
            case .confirmDelete(let title, _), .confirmUndo(let title), .confirmAlternative(let title): return title
            }
        }

        var message: String? {
            switch self {
            case .discard, .changeFailure, .timeIssue, .confirmUndo, .confirmAlternative:
                return nil
            case .confirmDelete(_, let detail):
                return detail
            case .restoreFailure(let detail):
                return detail
            case .rangeOverlap(_, let detail):
                return detail
            case .conflict(let conflict, _):
                return conflict.summaryText() ?? "Proceed anyway?"
            case .confirmSave(_, let asks):
                return asks.detail
            case .confirmRule(_, let rule):
                return rule.detail
            }
        }
    }

    /// A local editor's check runs the site's function, and one pass over the form asks for it in several places.
    private final class FeedbackMemo {
        private var last: (values: [String: CmsJSON], result: CmsActionForm.LocalFeedback)?

        func check(_ editor: CmsActionForm.LocalEditor, _ values: [String: CmsJSON]) -> CmsActionForm.LocalFeedback {
            if let last, last.values == values { return last.result }
            let result = editor.check(values)
            last = (values, result)
            return result
        }
    }
    @State private var feedbackMemo = FeedbackMemo()
    @Environment(\.cmsFormTurn) private var formTurn

    @State private var restoreRequired = false
    @State private var running = false
    /// A review being undone or deleted: the whole page is on its way out, so the wait isn't Save's.
    @State private var ending = false
    @State private var failure: String?
    /// The address being typed, whose places are suggested under it.
    @State private var typedAddress: String?
    @State private var confirmDiscard = false
    /// The question is whether to begin again, not whether to leave.
    @State private var startingAgain = false
    /// The form as it is kept to be finished later (`form.finishLater`).
    @StateObject private var hold = CmsKeptFormHold()
    private let keptAs: CmsKeptFormSource?
    @State private var activeAlert: FormAlert?
    @State private var durationInput: String?
    @State private var rangeDuration: CmsRangeDuration?
    @StateObject private var rangeBatch = CmsRangeBatch()
    @State private var rangeOverlap: (field: String, title: String, clash: CmsTimeRanges.Overlap)?
    @State private var switchingPresentation = false
    /// What a link on it opens over it, and what opens once it has gone.
    @State private var linked: CmsRecordFormRequest?
    @State private var leadsTo: CmsRecordFormRequest?
    private let editLabel: String?
    private let dateReview: CmsDateReview?
    @State private var editingReviewedDate = false
    @State private var editingRecord = false
    private var reviewing: Bool { editLabel != nil && !editingRecord }
    /// One of a review whose records are only read (`editable: false`): nothing on it can be changed, and Save is its yes.
    private var asItCame: Bool { reviewItem?.spec.editable == false }
    @State private var collapsed: Set<Int>
    @State private var pickingDate: String?
    /// The locked field the paywall is over this form for, when the form is in a sheet.
    @State private var paywallFor: String?
    /// The choice of that input which it is about, where one choice is out of reach and not the whole field.
    @State private var paywallChoice: String?
    /// What a list's own function said has to open it, where it is the list that the paywall is for.
    @State private var paywallNeed: CmsNeed?
    /// A tile's `floating` popover, and the tile whose `inline` picker is open under its row.
    @State private var floatingDate: String?
    @State private var carried = CmsCarriedMoments()
    @State private var proposedDate: Date?
    @State private var pendingTimeIssue: String?
    @State private var offeredDayPicker = false
    private let initialChoice: CmsDayChoice?
    @State private var inlineDate: String?
    @State private var editingItem: ItemEdit?
    @Environment(\.cmsListFields) private var listFields
    @Environment(\.cmsBlockPlaces) private var places
    #if os(iOS)
    @State private var previewAttachment: CmsFormAttachment?
    /// Files chosen before the record is saved. They follow it (`CmsRuntime.send`).
    @State private var waitingFiles: [CmsFormAttachment] = []
    #endif
    @Environment(\.dynamicTypeSize) private var presetTextSize
    /// The room a capsule has on a form's row.
    @ScaledMetric(relativeTo: .body) private var capsuleRow = 40.0
    /// The circle a card's number stands on, as large as the number is for whoever reads it.
    @ScaledMetric(relativeTo: .body) private var numberCircle = 28.0
    /// The copy picked or just kept, and the values it gave: it is the form's until one of them changes.
    @State private var selectedPreset: (id: String, values: CmsFormPresets.Row)?
    @State private var keepingPreset = false
    /// What is said while the form stays open is said on it, not on the page it covers. As it goes, that page says it.
    @State private var leaving = false
    @State private var editingInput: String?
    @State private var editingChoice: Int?
    @State private var loaded: Bool
    @State private var loading: Bool
    @State private var loadFailure: String?
    /// The record's values: `values` from the row, then the loaded record's over them (Delete's key).
    @State private var recordValues: [String: CmsJSON]
    /// `form.steps`: the steps pushed after the first, by their place among the shown steps.
    @State private var stepPath: [Int] = []
    /// Inputs a step's Next or a Save found wanting: each says why beside it until put right.
    @State private var flagged: Set<String> = []
    /// The first of those a Save found, to bring into view.
    @State private var showing: String?
    @State private var functionCache = CmsFunctionResultCache()
    @State private var functionRevision = 0
    /// What the computed values last came to, on screen while a function works out the next ones.
    @State private var settledValues: [String: CmsFormEvalState] = [:]
    /// The inputs `values` bound (the row's key): sent, shown only when laid out.
    private let bound: Set<String>

    /// A list item being added or changed.
    struct ItemEdit: Identifiable {
        let id = UUID()
        var list: String
        var index: Int?
        var item: [String: CmsJSON]
    }

    init(runtime: CmsRuntime, mutation: CmsMutationDef, inputs: [CmsActionInputDef], values: [String: CmsJSON],
         titleOverride: String? = nil,
         readOnly: CmsReadOnlyRecord? = nil,
         locked: CmsRowFormSpec.Locked? = nil,
         updates: CmsRecordSource.Updates? = nil,
         deleteMutation: CmsMutationDef? = nil,
         deleteLabel: String? = nil,
         editLabel: String? = nil,
         load: (slug: String, params: [String: CmsJSON], fill: ([String: CmsJSON]) -> [String: CmsJSON])? = nil,
         onSave: @escaping ([String: CmsJSON]) async -> String?,
         localEditor: CmsActionForm.LocalEditor? = nil,
         onDelete: (([String: CmsJSON]) async -> String?)? = nil,
         actions: [(label: String, run: ([String: CmsJSON]) async -> String?)] = [],
         reviewItem: CmsFormReviewItem? = nil,
         reviewPage: CmsReviewTrigger? = nil,
         editableValues: Bool = false,
         kept: CmsKeptFormSource = .init(),
         presentation: CmsMasthead.Presentation = .sheet,
         inline: Bool = false,
         snapshot: CmsRecordFormRequest.Snapshot? = nil,
         initialChoice: CmsDayChoice? = nil,
         onFlip: ((CmsRecordFormRequest.Snapshot) -> Void)? = nil,
         onClose: ((String?) -> Void)? = nil) {
        self.presentation = presentation
        self.inline = inline
        self.initialChoice = snapshot == nil && load == nil ? initialChoice : nil
        self.onFlip = onFlip
        self.onClose = onClose
        self.runtime = runtime
        self.mutation = mutation
        self.readOnly = readOnly
        self.locked = readOnly == nil ? locked : nil
        self.updates = readOnly == nil && (updates?.save != nil || mutation.action?.form?.revertOnCancel == true) ? updates : nil
        self.inputs = reviewPage?.drawn(inputs) ?? inputs
        self.titleOverride = titleOverride
        self.deleteMutation = deleteMutation
        self.deleteLabel = updates?.review?.definition.delete?.label ?? deleteLabel ?? mutation.action?.form?.delete?.label ?? "Delete"
        self.load = load
        self.onSave = onSave
        self.localEditor = localEditor
        self.onDelete = onDelete
        self.actions = actions
        self.reviewItem = reviewItem
        self.reviewPage = reviewPage
        bound = editableValues ? [] : kept.copy.map { Set($0.unseen ?? []) } ?? Set(values.keys)
        keptAs = mutation.action?.form?.finishLaterDays != nil && readOnly == nil && localEditor == nil && reviewItem == nil && reviewPage == nil
            && updates == nil && !editableValues ? kept : nil
        let needsLoad = load != nil && snapshot == nil
        _loaded = State(initialValue: !needsLoad)
        _loading = State(initialValue: needsLoad)
        let privateFields = updates?.privateFields ?? []
        let record = snapshot?.record ?? values
        _recordValues = State(initialValue: privateFields.isEmpty ? record : record.filter { !privateFields.contains($0.key) })
        let start = snapshot?.baseline ?? CmsActionForm.draft(inputs, values: values)
        _draft = State(initialValue: snapshot?.draft ?? start)
        _baseline = State(initialValue: start)
        let form = readOnly?.form ?? mutation.action?.form
        dateReview = presentation == .sheet && snapshot == nil && load == nil &&
            form?.style == "cards" && form?.steps.isEmpty == true && form?.stepButtonPlacement == "inline" &&
            form?.computed.isEmpty == true && mutation.action?.computed?.isEmpty != false
            ? CmsDateReview(inputs: inputs, values: values) : nil
        self.editLabel = form?.style == "singleCard" && form?.stepButtonPlacement == "inCard"
            && form?.steps.isEmpty == true ? editLabel : nil
        _editingRecord = State(initialValue: snapshot.map { $0.draft != $0.baseline } ?? false)
        _collapsed = State(initialValue: Set((form?.sections ?? []).enumerated().compactMap { $0.element.collapsed ? $0.offset : nil }))
    }

    private var form: CmsFormDef? { readOnly?.form ?? mutation.action?.form }
    /// None on a page that finishes a record: there is nothing to start from, or to keep, until it is one.
    private var presets: CmsFormPresets? { panelSections && readOnly == nil && locked == nil && !asItCame && updates?.review == nil ? form?.presets : nil }
    private func shut(_ input: CmsActionInputDef) -> Bool { asItCame || locked?.shuts(input.name) == true }
    /// The mutation whose form names a copy of what is on this one.
    private var presetSave: (spec: CmsFormPresets.Save, mutation: CmsMutationDef)? {
        guard let spec = presets?.save, let target = runtime.mutationDefs[spec.mutationSlug], target.action?.enabled == true else { return nil }
        return (spec, target)
    }
    private var presetParams: [String: CmsJSON]? {
        guard loaded, let presets, case .ready(let params) = CmsFormSteps.optionsParams(presets.params, values: showValues) else { return nil }
        return params
    }
    private var presetOptions: [CmsFormPreset] {
        guard let presets, let params = presetParams,
              case .ok(let result) = runtime.optionList(presets.querySlug, params: params) else { return [] }
        return result.rows.compactMap { CmsFormPreset($0, description: presets.description) }
    }
    /// What a row of a list of hours can start from (`timeRanges.saved`): its query's parameters, once each has a value.
    private func savedRangeParams(_ saved: CmsTimeRanges.Saved?) -> [String: CmsJSON]? {
        guard loaded, let saved, case .ready(let params) = CmsFormSteps.optionsParams(saved.params, values: showValues) else { return nil }
        return params
    }
    private func savedRanges(_ saved: CmsTimeRanges.Saved?) -> [CmsFormPreset] {
        guard let saved, let params = savedRangeParams(saved),
              case .ok(let result) = runtime.optionList(saved.querySlug, params: params) else { return [] }
        return result.rows.compactMap { CmsFormPreset($0, description: saved.description) }
    }
    private var raisedCards: Bool { form?.style == "cards" && form?.sectionStyle == "raised" }
    /// Each of its steps is a page of such cards.
    private var raisedSteps: Bool { raisedCards && hasSteps }
    /// The site's theme as this form's fields have it.
    private var theme: CmsPortalTheme { raisedSteps ? runtime.theme.onRaisedSteps : raisedCards ? runtime.theme.onRaisedCards : runtime.theme }
    /// Cards that hold their own headings sit closer together.
    private var headingsInside: Bool { raisedCards && form?.headingPlacement == "inside" }
    /// A short form's cards, each with a small grey heading over what it asks.
    private var smallHeadings: Bool { headingsInside && !ringed }
    private var numberedCards: Bool { form?.style == "numberedCards" && !hasSteps }
    private var isProgressBadges: Bool { numberedCards && (form?.badgeStyle == "progress" || form?.badgeStyle == "ring") }
    /// Raised cards with their headings on them, each with its number in a ring beside it.
    private var ringed: Bool { raisedCards && form?.badgeStyle == "ring" }
    private var panelSections: Bool { form?.style == "singleCard" && form?.sectionStyle == "panels" && !hasSteps }
    private var isCardStyle: Bool { numberedCards || ((form?.style == "cards" || form?.style == "singleCard") && !hasSteps) }
    /// Its fields stand on cards of the form's own, and not in the system's grouped list.
    private var onCards: Bool { isCardStyle || raisedSteps }
    private var mastheadStyle: CmsMasthead.Style {
        CmsMasthead.style(runtime.themeConfig, named: form?.masthead)
            .placingTitle(presentation == .page && form?.mastheadOff != true ? form?.titlePlacement : nil)
    }
    /// How far in from the page's sides its cards start.
    private var cardSides: CGFloat { (raisedCards && !headingsInside) || numberedCards ? 20 : 16 }
    /// An opaque scroll background covers the band where the first card
    /// should overlap it. Put the page colour behind both surfaces instead.
    private var mastheadCardFill: Color? {
        guard isCardStyle || raisedSteps, presentation == .page, form?.mastheadOff != true else { return nil }
        return raisedCards || numberedCards || form?.style == "singleCard" ? runtime.theme.paper : runtime.theme.background
    }
    private var computed: [CmsComputedDef] {
        guard readOnly == nil else { return [] }
        let definitions = (form?.computed ?? []) + (mutation.action?.computed ?? [])
        guard let numbers = (receipt ?? updates?.initial)?.numbers else { return definitions }
        // The source owns these values. Dependent templates consume the same
        // acknowledged amounts while a newer change is still being confirmed.
        return definitions.map { definition in
            guard let n = numbers[definition.name], n.isFinite else { return definition }
            return CmsComputedDef(name: definition.name, expr: String(n), format: definition.format)
        }
    }
    private var validation: CmsActionForm.Validation {
        _ = functionRevision
        let leftOut = leftOut
        return CmsActionForm.validate(leftOut.isEmpty ? inputs : inputs.filter { !leftOut.contains($0.name) }, draft: draft, computedStates: values.computedStates)
    }
    private var dirty: Bool { restoreRequired || draft != baseline || hasWaitingFiles }
    /// Files that go with the record once it is saved are as much to lose as anything typed.
    private var hasWaitingFiles: Bool {
        #if os(iOS)
        return !waitingFiles.isEmpty
        #else
        return false
        #endif
    }
    private var interceptBack: Bool {
        if hold.isOn { return running || leavingAsks }
        return running || restoreRequired || (dirty && (form?.discardOnBack != true || form?.discardMessage != nil))
    }
    /// Leaving would lose something, or leave it unsaid whether it is to be finished later.
    private var leavingAsks: Bool { hold.isOn ? hold.touched(draft, baseline: baseline) : dirty }

    private var canTapSave: Bool { submission.canSave }

    /// Save isn't ready for want of something on the form. It looks so, and a press points at what: a button that only stays grey leaves
    /// the person to find the line that is empty (25 December 2026).
    private var explainsSave: Bool {
        !hasSteps && loaded && !running && !reviewing && readOnly == nil && !hasDateConflict
            && !(offersRevert && !dirty && updates?.review == nil) && !validation.ready
    }

    /// The inputs in the order they stand on the form.
    private var inputOrder: [String] {
        let sections = form?.sections ?? []
        return sections.flatMap { $0.items.flatMap(Self.names) } + unlisted.map(\.name)
    }

    private static func names(_ item: CmsFormDef.Item) -> [String] {
        switch item {
        case .input(let name): return [name]
        case .row(let names): return names
        case .summary, .message, .link, .layout, .setting: return []
        }
    }

    /// Marks what is wanting, opens the section the first of it is in, brings that into view and says it to VoiceOver.
    private func explain(_ check: CmsActionForm.Validation) {
        flagged.formUnion(check.missing + check.errors.map(\.field))
        guard let first = check.firstWanting(in: inputOrder.filter { !hiddenNow.contains($0) }) else { return }
        if let index = form?.sections.firstIndex(where: { $0.items.contains { Self.names($0).contains(first) } }) { collapsed.remove(index) }
        showing = first
        if let words = issue(first) { AccessibilityNotification.Announcement(words).post() }
    }

    /// Where an input stands, for the page to scroll to.
    private static func place(_ name: String) -> String { "field." + name }
    /// Where the form says why it wasn't saved.
    private static let refusal = "refusal"

    /// Free times being read again because of a refusal: somebody else has the one chosen, and the times say so themselves.
    private var timesReadAgain: CmsActionInputDef? {
        inputs.first { field in
            guard field.choiceStyle == "times", let query = field.optionsQuery, !hiddenNow.contains(field.name),
                  case .ready(let params) = CmsTimes.params(query.params, values: showValues, required: { input($0)?.isRequired ?? false })
            else { return false }
            if case .ok = runtime.optionList(query.querySlug, params: params) { return false }
            return true
        }
    }

    private var submission: CmsActionForm.LocalFeedback {
        let blocked = CmsActionForm.LocalFeedback(canSave: false)
        guard !hasDateConflict else { return blocked }
        for input in inputs where input.dateChoicesFrom != nil && !hiddenNow.contains(input.name) {
            guard let key = input.dateChoicesFrom, let choices = CmsDateChoices(recordValues[key]) else { return blocked }
            if case .date(let selected?)? = draft[input.name], !choices.range.contains(selected) { return blocked }
        }
        // An unchanged edit has nothing to write. A review still has a final command.
        if offersRevert && !dirty && updates?.review == nil { return blocked }
        let check = validation
        if let localEditor { return check.ready ? feedbackMemo.check(localEditor, check.values) : blocked }
        // One with no end yet isn't ready either, and looks so. A press still says what it wants (`explainsSave`, `save`).
        return .init(canSave: check.ready)
    }

    private func requestDiscard() {
        pendingChange?.cancel()
        startingAgain = false
        if let message = form?.discardMessage, !hold.isOn { activeAlert = .discard(message) }
        else { confirmDiscard = true }
    }

    private func exitReview() {
        if updates?.review?.definition.undo != nil, reviewPage?.undo?.onBack == true, !undoRefused {
            askToUndo()
            return
        }
        if interceptBack { requestDiscard() } else { close() }
    }

    // MARK: Finishing it later

    /// The record is in the form: what was left of it comes back.
    private func beginKept() async {
        guard loaded, let keptAs, let days = form?.finishLaterDays else { return }
        let opened = recordValues.merging(keptAs.supplied) { $1 }
        let unseen = keptAs.copy.map { $0.unseen ?? [] } ?? keptAs.unseen ?? CmsKeptFormSource.unseen(form, given: bound)
        let opening = CmsKeptForms.Opening(mutation: mutation.slug, opened: opened, unseen: unseen.sorted(), adds: mutation.action?.operation == "insert")
        await hold.begin(.init(mutation: mutation, inputs: inputs, days: days, opening: opening, key: keptAs.copy?.key ?? opening.key,
                               draft: { draft }, baseline: { baseline }, title: { keptTitle }, step: { stepPath.count },
                               put: { put($0, step: $1) }),
                         shelf: runtime.keptForms, copy: keptAs.copy, over: !inline)
    }

    private func put(_ next: [String: CmsActionForm.Draft], step: Int) {
        draft = next
        if next != baseline { editingRecord = true }
        (failure, inlineDate, flagged) = (nil, nil, [])
        let last = min(step, shownSteps.count - 1)
        stepPath = last > 0 ? Array(1...last) : []
    }

    /// What it is called in a list, with nothing in it that is never kept.
    private var keptTitle: String {
        guard let template = form?.title, !template.isEmpty else { return mutation.name ?? "Details" }
        let secret = Set(inputs.filter(CmsKeptForms.neverKept).map(\.name) + (form?.presets?.privateFills ?? []))
        let text = (secret.isEmpty ? values : values(of: publicDraft.filter { !secret.contains($0.key) })).fill(template)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? mutation.name ?? "Details" : text
    }

    private var showsKeptLine: Bool { hold.brought != nil || hold.newer != nil }
    private var keptLine: some View {
        CmsKeptFormLine(hold: hold, theme: runtime.theme, missing: hold.missing(draft).map { input($0)?.displayLabel ?? $0 }) {
            (startingAgain, confirmDiscard) = (true, true)
        }
        .disabled(running)
    }

    private func finishRecord(asItWas: Bool = false) {
        hold.end()
        if inline { baseline = draft; return }
        if let reviewItem { reviewItem.complete(true, asItWas) }
        else { close(dismissingParent: form?.dismissParentOnSave) }
    }
    private var reloadAfterSave: Bool { form?.stayOpenOnSave == true && load != nil && !hasSteps }
    private func input(_ name: String) -> CmsActionInputDef? { inputs.first { $0.name == name } }

    /// A `header` choice's chip, for the value the record itself has.
    private func badge(_ input: CmsActionInputDef) -> CmsDropdownChoice.Badge? {
        guard let spec = input.badge?.objectValue, let column = spec.string("column"),
              let look = spec.object("values")?.object(CmsCards.text(recordValues[column])),
              let text = look.string("text"), !text.isEmpty else { return nil }
        return .init(text: text, color: runtime.color(look.string("color")) ?? runtime.theme.textSecondary, label: look.string("label"),
                     turns: formTurn != nil && spec.object("tap")?.bool("flip") == true, isReady: !interceptBack)
    }

    /// The draft as `showWhen` and a choice list's `params` read it.
    private var showValues: [String: CmsJSON] {
        guard let keys = updates?.privateFields, !keys.isEmpty else { return CmsActionForm.showValues(inputs, draft: draft) }
        return CmsActionForm.showValues(inputs.filter { !keys.contains($0.name) }, draft: publicDraft)
    }
    /// Inputs a `showWhen` keeps out now: not drawn, not required, not sent.
    private var hiddenNow: Set<String> {
        guard let held = heldInput else { return leftOffNow }
        return leftOffNow.subtracting([held])
    }
    private var leftOffNow: Set<String> {
        CmsFormSteps.hidden(inputs, values: showValues).union(whenOneNow.filter { $0.value.hide }.map(\.key)).union(copiesNowhere)
    }

    // MARK: While it is changed in the editor

    /// The part of this form that somebody is changing now. Nil everywhere but in the editor.
    private var heldPart: CmsBlockItem? { runtime.held.flatMap { $0.blockId == CmsBlockPlaces.blockId(ofForm: mutation.slug) ? $0.item : nil } }
    /// The box that is. It is drawn whether or not it would be: nobody can change what they can't see.
    private var heldInput: String? {
        guard let part = heldPart, part.list == "inputs", let all = mutation.action?.inputs, all.indices.contains(part.index) else { return nil }
        return all[part.index].name
    }
    private func isHeld(section index: Int) -> Bool { heldPart.map { $0.list == "sections" && $0.index == index || $0.list?.hasPrefix("sections.\(index).") == true } ?? false }

    /// Brings up what is picked in the editor's list and isn't on the screen: a step further on, a section that is folded, a box
    /// further down. One that was tapped is there already, and nothing moves.
    private func reveal(_ part: CmsBlockItem?) {
        guard let part, let places, !places.isDrawn(CmsBlockPlaces.key(ofForm: mutation.slug, item: part.index, list: part.list)) else { return }
        let way = (part.list ?? "").split(separator: ".").map(String.init), name = heldInput
        func holds(_ sections: [CmsFormDef.Section]) -> Int? { name.flatMap { name in sections.firstIndex { $0.items.contains { Self.names($0).contains(name) } } } }
        if hasSteps {
            let step = way.first == "steps" ? way.count > 1 ? Int(way[1]) : part.index : form?.steps.firstIndex { holds($0.sections) != nil }
            if let step, let position = shownSteps.firstIndex(where: { $0.index == step }), position != stepPath.count { stepPath = position == 0 ? [] : Array(1...position) }
        } else if let section = way.first == "sections" ? way.count > 1 ? Int(way[1]) : part.index : holds(form?.sections ?? []) {
            collapsed.remove(section)
        }
        // Once what was folded has come out.
        if let name { DispatchQueue.main.async { showing = name } }
    }

    /// Where a part of the form that is no box is, for whoever is changing it. `section` as the form draws it (`stepSections`).
    private static func list(ofSection section: Int) -> (list: String, index: Int) {
        section < 10_000 ? ("sections", section) : ("steps.\((section - 10_000) / 100).sections", (section - 10_000) % 100)
    }
    private func sectionPlace(_ index: Int) -> CmsFormPartPlace {
        let at = Self.list(ofSection: index)
        return CmsFormPartPlace(list: at.list, index: at.index)
    }
    /// A sum or a link. A box says for itself where it is.
    private func entryPlace(_ entry: CmsFormDef.Item, in section: CmsFormDef.Section, at index: Int) -> CmsFormPartPlace {
        switch entry {
        case .input, .row: return CmsFormPartPlace()
        case .summary, .message, .link, .layout, .setting:
            let at = Self.list(ofSection: index)
            return CmsFormPartPlace(list: "\(at.list).\(at.index).items", index: section.items.firstIndex(of: entry))
        }
    }

    /// The switches for a copy in a calendar that this app can't write to.
    private var copiesNowhere: [String] {
        #if os(iOS)
        inputs.filter { $0.calendarCopy != nil && runtime.calendarKind($0.calendarCopy?.copies) == nil }.map(\.name)
        #else
        inputs.filter { $0.calendarCopy != nil }.map(\.name)
        #endif
    }

    #if os(iOS)
    /// Each such switch as the phone has it: as it was chosen for this record, else as new ones have it.
    private func readCalendarCopies() async {
        for input in inputs {
            guard let copy = input.calendarCopy, let kind = runtime.calendarKind(copy.copies), let calendar = runtime.client.calendar else { continue }
            let key = copy.key.map { CmsCards.text(recordValues[$0]) }, book = await CmsCalendarCopyKeeper.shared.book(runtime.cmsId, kind.id)
            let places = await calendar.places()
            copyPlace = (places.first { $0.id == book.place } ?? places.first(where: \.isDefault))?.title
            guard draft[input.name] == baseline[input.name] else { continue }
            let wanted = CmsActionForm.Draft.bool(calendar.allowed == true && book.wants(key))
            hold.settled(input.name, from: draft[input.name], to: wanted)
            (draft[input.name], baseline[input.name]) = (wanted, wanted)
        }
    }

    /// Asked for as it is turned on, and turned off again where it isn't allowed.
    private func askForCalendar(_ name: String) {
        guard let calendar = runtime.client.calendar, calendar.allowed != true else { return }
        Task {
            if calendar.allowed == nil, await calendar.ask() { return await readCalendarPlace(calendar) }
            draft[name] = .bool(false)
            failure = "Allow this app to use your calendar in Settings first, with Full Access."
        }
    }
    private func readCalendarPlace(_ calendar: any CmsCalendarSource) async {
        copyPlace = await calendar.places().first(where: \.isDefault)?.title
    }

    /// What was chosen, once it is saved. The copy itself follows the site's rows (`CmsCalendarCopyWork`).
    private func keepCalendarCopies(_ params: [String: CmsJSON]) async {
        var any = false
        for input in inputs {
            guard let copy = input.calendarCopy, let kind = runtime.calendarKind(copy.copies), let name = copy.key, case .bool(let wanted)? = draft[input.name] else { continue }
            let sent = params[name], key = CmsCards.text(sent?.objectValue?["value"] ?? sent ?? recordValues[name])
            guard !key.isEmpty else { continue }
            await CmsCalendarCopyKeeper.shared.change(runtime.cmsId, kind.id) { $0.choose(key, wanted) }
            any = true
        }
        if any { CmsCalendarCopyKeeper.changed.send() }
    }
    #endif

    /// `optionsQuery.whenOne: 'pick'` for each input that has it, from its
    /// choices as they stand (`CmsFormSteps.whenOne`).
    private var whenOneNow: [String: CmsFormSteps.WhenOne] {
        var out: [String: CmsFormSteps.WhenOne] = [:]
        for input in inputs {
            guard let query = input.optionsQuery, query.whenOne != nil || query.whenNone != nil || query.defaultChoice != nil else { continue }
            let rows: CmsFormSteps.ChoiceRows
            if (query.params ?? [:]).isEmpty {
                rows = CmsFormSteps.choiceRows(runtime.state(for: query.querySlug))
            } else if case .ready(let params) = CmsFormSteps.optionsParams(query.params, values: showValues) {
                rows = CmsFormSteps.choiceRows(runtime.optionList(query.querySlug, params: params))
            } else {
                rows = .loading
            }
            out[input.name] = CmsFormSteps.whenOne(query, rows, optional: !input.isRequired, offline: !runtime.connectivity.isOnline) {
                runtime.lacking(query, $0) != nil
            }
        }
        return out
    }

    /// Loads a `whenOne` input's list though it isn't drawn, and sets the
    /// value it decides.
    private func applyWhenOne() {
        for input in inputs {
            guard let query = input.optionsQuery, query.whenOne != nil || query.whenNone != nil || query.defaultChoice != nil else { continue }
            if !input.isRequired, query.whenNone == "hide", !runtime.connectivity.isOnline { continue }
            if (query.params ?? [:]).isEmpty { runtime.ensureLoaded(query.querySlug) }
            else if case .ready(let params) = CmsFormSteps.optionsParams(query.params, values: showValues) {
                runtime.ensureOptionList(query.querySlug, params: params)
            }
        }
        for (name, outcome) in whenOneNow {
            guard let value = outcome.value else { continue }
            let next = CmsActionForm.Draft.text(value ?? "")
            guard draft[name] != next else { continue }
            let query = input(name)?.optionsQuery
            let isDefault = query?.whenOne == "select" || (query?.whenOne != "pick" && query?.defaultChoice != nil)
            if isDefault {
                // Picking the sole/default choice on a new form is a default.
                // Don't overwrite loaded values, pre-filled choices, or mark unrelated edits clean.
                let fillsSet = (query?.fills?.keys ?? [:].keys).contains { k in
                    if case .text(let t)? = draft[k] { return !t.isEmpty }
                    return false
                }
                guard load == nil, draft[name] == .text(""), !bound.contains(name), !fillsSet else { continue }
                setDefault(name, next)
            } else {
                set(name, next)
            }
        }
    }

    /// What a suggestion is asked with: what was entered, and what the form works out from it.
    private var askedValues: [String: CmsJSON] {
        let values = values
        return computed.reduce(into: showValues) { asked, def in
            guard asked[def.name] == nil, case .value(let worth) = values.state(def.name) else { return }
            switch worth {
            case .number(let n): asked[def.name] = .number(n)
            case .text(let t): asked[def.name] = .string(t)
            case .blank: break
            }
        }
    }

    /// Choices that follow from what else is entered (`optionsQuery.suggest`), until the person makes their own. Each is a
    /// default: it isn't something to lose on the way out.
    private func applySuggestions() {
        for input in inputs {
            guard let query = input.optionsQuery, let suggest = query.suggest, load == nil, !bound.contains(input.name) else { continue }
            var now = ""
            if case .text(let text)? = draft[input.name] { now = text }
            guard now.isEmpty || now == suggestions[input.name] else { suggestions[input.name] = nil; continue }
            var rows = CmsFormSteps.ChoiceRows.rows([])
            if case .ready(let params) = CmsFormSteps.optionsParams(suggest.params, values: askedValues) {
                runtime.ensureOptionList(suggest.querySlug, params: params)
                rows = CmsFormSteps.choiceRows(runtime.optionList(suggest.querySlug, params: params))
            }
            guard let next = CmsFormSteps.suggested(now: now, mine: suggestions[input.name], rows: rows, column: suggest.valueColumn ?? query.valueColumn) else { continue }
            setDefault(input.name, .text(next))
            addedChoices.remove(input.name) // its row is the suggestion's own
            suggestions[input.name] = next.isEmpty ? nil : next
            guard let fills = suggest.fills, case .rows(let list) = rows else { continue }
            for (name, column) in fills {
                let text = next.isEmpty ? nil : list.first?[column].flatMap { $0 == .null ? nil : CmsCards.text($0) }
                setDefault(name, CmsActionForm.filled(text, self.input(name)))
            }
        }
    }

    private static let answered = "\u{1}"
    /// Changes with what each suggestion goes by, and again as its answer comes.
    private var suggestionKey: String {
        inputs.compactMap { input -> String? in
            guard let query = input.optionsQuery, let suggest = query.suggest else { return nil }
            guard case .ready(let params) = CmsFormSteps.optionsParams(suggest.params, values: askedValues) else { return input.name }
            let key = CmsRuntime.optionListKey(suggest.querySlug, params: params)
            guard case .rows(let rows) = CmsFormSteps.choiceRows(runtime.optionList(suggest.querySlug, params: params)) else { return key }
            return key + "=" + (rows.first?[suggest.valueColumn ?? query.valueColumn].map { CmsCards.text($0) } ?? "") + Self.answered
        }.joined(separator: "|")
    }

    /// What stands in for an input's description while its value is a suggestion.
    private func suggestionNote(_ input: CmsActionInputDef) -> String? {
        guard let mine = suggestions[input.name], draft[input.name] == .text(mine) else { return nil }
        return input.optionsQuery?.suggest?.note
    }

    /// Defaults must populate the same dependent fields as a manual choice.
    /// Preserve any edits made while the options were loading.
    private func setDefault(_ name: String, _ next: CmsActionForm.Draft) {
        let previous = draft
        set(name, next)
        for (key, value) in draft where previous[key] != value {
            if baseline[key] == previous[key] { baseline[key] = value }
            hold.settled(key, from: previous[key], to: value)
        }
    }

    /// Changes whenever a `whenOne` list or the values it reads change.
    private var whenOneKey: String {
        whenOneNow.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.hide)/\(String(describing: $0.value.value))" }.joined(separator: ";")
            + "|" + String(describing: showValues.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
    }
    private var hasSteps: Bool { !(form?.steps.isEmpty ?? true) }
    private var inlineStepButton: Bool { hasSteps && presentation == .page && form?.stepButtonPlacement == "inline" }
    private var inCardSave: Bool {
        isCardStyle && (presentation == .page || editLabel != nil) && form?.style == "singleCard" && form?.stepButtonPlacement == "inCard"
    }
    /// The same on raised cards: the last of them holds the buttons. Where none can, they are under the cards.
    private var raisedHoldsSave: Bool {
        raisedCards && !hasSteps && !inline && presentation == .page && form?.stepButtonPlacement == "inCard" && cardWithButtons != nil
    }
    private var pinnedSave: Bool {
        form?.stepButtonPlacement == "pinned" && (sheetFooter || (isCardStyle && presentation == .page))
    }
    private var sheetFooter: Bool {
        presentation == .sheet && form?.usesSheetFooter == true
    }
    private var reservesFeedback: Bool {
        pinnedSave && sheetFooter && localEditor?.feedback != nil && !placesMessages
    }
    /// The form says where its message goes (`{ message: … }`), so it isn't said again above Save.
    private var placesMessages: Bool {
        form?.sections.contains { $0.items.contains { if case .message = $0 { return true } else { return false } } } == true
    }
    /// What the editor says now, for an item that keeps to refusals or to the rest.
    private func message(_ kind: CmsFormDef.Message) -> (text: String, refused: Bool)? {
        let result = submission
        guard let text = result.message, !text.isEmpty, kind == .any || (kind == .error) != result.canSave else { return nil }
        return (text, !result.canSave)
    }
    private var inlineSave: Bool {
        inline || sheetFooter || inCardSave || raisedHoldsSave || pinnedSave || (isCardStyle && presentation == .page && form?.stepButtonPlacement == "inline")
    }
    private var offersRevert: Bool {
        form?.revertOnCancel == true && !hasSteps && inlineSave && !inCardSave && !numberedCards
    }
    /// Cancel and Save are there and off: nothing has changed yet (`submitWhenChanged: "off"`).
    private var rests: Bool { form?.submitRests == true && !dirty && !running && updates?.review == nil }
    private var showSubmit: Bool { readOnly == nil && !hasSteps && (updates?.review != nil || reviewItem != nil || form?.submitWhenChanged != true && locked == nil || dirty || running) }
    private var shownSteps: [CmsFormSteps.VisibleStep] {
        CmsFormSteps.visible(inputs, form: form, values: showValues, fixed: bound)
    }

    private var unlisted: [CmsActionInputDef] {
        let laidOut = Set(form?.namesUsed ?? [])
        let hiddenNow = hiddenNow
        return inputs.filter { input in
            guard input.hidden != true, input.fromComputed == nil, !laidOut.contains(input.name),
                  !hiddenNow.contains(input.name) else { return false }
            return (form == nil || laidOut.isEmpty) ? input.name != "id" : !bound.contains(input.name)
        }
    }

    private var values: CmsFormValues { values(of: publicDraft) }
    private func values(of draft: [String: CmsActionForm.Draft]) -> CmsFormValues {
        if let readOnly { return readOnly.values }
        _ = functionRevision
        let leftOut = leftOut
        return CmsFormValues(
            inputs: inputs,
            computed: computed,
            draft: leftOut.isEmpty ? draft : draft.filter { !leftOut.contains($0.key) },
            chosenRow: chosenRow,
            functions: runtime.functionDefs,
            siteRevision: runtime.cmsId,
            functionCache: functionCache,
            settled: settledValues
        )
    }

    private var usesSiteFunctions: Bool {
        computed.contains { CmsFormExpr.parse($0.expr)?.usesFunctions == true || $0.expr.contains("fn.") }
    }

    private var publicDraft: [String: CmsActionForm.Draft] {
        guard let keys = updates?.privateFields, !keys.isEmpty else { return draft }
        return draft.filter { !keys.contains($0.key) }
    }

    private var functionEvalKey: String {
        guard usesSiteFunctions else { return "" }
        let draft = publicDraft
        let draftSig = draft.keys.sorted().map { "\($0)=\(String(describing: draft[$0]))" }.joined(separator: ";")
        return "\(runtime.cmsId)|\(draftSig)|\(fillsKey)"
    }

    // MARK: What a plan has to open

    /// Fields this person's plan doesn't have. One that holds something already shows it, can't be changed and is sent as it
    /// was: leaving it out of an edit could take away what is there. When nobody can say, the field works, and the site's
    /// server still refuses what the plan doesn't open.
    private var lockedNow: Set<String> {
        guard readOnly == nil, let selling = runtime.selling else { return [] }
        return CmsActionForm.locked(inputs) { need in
            selling.answer(need, granted: need.grantedBy.flatMap { path in
                // `job.opens`: a column of what is chosen in another field, or one of the record's own.
                let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
                return parts.count == 2 ? chosenRow(parts[0])?[parts[1]] : recordValues[path]
            })
        }
    }

    /// Those with nothing in them: only their name shows. They are neither required nor sent, and no part of a total.
    private var leftOut: Set<String> {
        let locked = lockedNow
        return locked.isEmpty ? [] : Set(inputs.filter { locked.contains($0.name) && !CmsActionForm.holds($0, recordValues[$0.name]) }.map(\.name))
    }

    /// The field, or what stands in its place while the person's plan doesn't have it.
    ///
    /// The locked half is an `AnyView` on purpose. With the field named in both halves, each layer around it doubled the
    /// form's type, and an optimised build stopped at it ("Possible non-terminating type substitution detected").
    @ViewBuilder
    private func unlessLocked(_ input: CmsActionInputDef, @ViewBuilder _ content: () -> some View) -> some View {
        if let need = CmsNeed(input.needs), lockedNow.contains(input.name) {
            let shown = CmsActionForm.holds(input, recordValues[input.name])
            AnyView(VStack(alignment: .leading, spacing: 4) {
                if shown { content().disabled(true) }
                CmsLockedField(name: input.displayLabel, showsName: !shown, adds: isAmounts(input), mark: input.unavailable?.objectValue, theme: runtime.theme) {
                    offer(need, for: input.name)
                }
                .cmsInspectorID("Cms.recordForm.locked." + input.name)
            })
        } else {
            content()
        }
    }

    /// A list of amounts under a heading that says what they are.
    private func isAmounts(_ input: CmsActionInputDef) -> Bool {
        input.type == "list" && input.listEditor != nil && form?.sections.contains { $0.heading != nil && $0.items.contains(.input(input.name)) } == true
    }

    /// Opens the paywall, for a field, for one choice of it, or for a list whose own function asks for it. It is a page of its own after a form
    /// that is one, and over the form everywhere else: a page pushed from a later step would take the steps before it away, and coming back
    /// would be to the first.
    private func offer(_ need: CmsNeed, for name: String, choice: String? = nil, ofList: Bool = false) {
        guard presentation != .page || !stepPath.isEmpty, runtime.drawnPage != nil else { runtime.selling?.offer(for: need); return }
        runtime.selling?.offerInPlace(for: need)
        (paywallFor, paywallChoice, paywallNeed) = (name, choice, ofList ? need : nil)
    }

    @ViewBuilder
    private var paywallPage: some View {
        if let paywall = runtime.selling?.site.paywall, let page = runtime.drawnPage?(paywall) {
            NavigationStack {
                page.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { paywallFor = nil } } }
            }
        }
    }

    /// Whether what the paywall over the form is for is still out of reach. It goes as soon as it isn't.
    private var paywallOver: Bool {
        guard let name = paywallFor else { return false }
        if let paywallNeed { return runtime.selling?.answer(paywallNeed, granted: nil) == .no }
        guard let choice = paywallChoice else { return lockedNow.contains(name) }
        return input(name).flatMap { lacking($0, choice) } != nil
    }

    /// What a choice needs that this person's plan doesn't have.
    private func lacking(_ input: CmsActionInputDef, _ choice: String) -> CmsNeed? {
        guard let query = input.optionsQuery, query.needs != nil,
              let row = choiceRows(input)?.first(where: { $0[query.valueColumn].map { CmsCards.text($0) } == choice }) else { return nil }
        return runtime.lacking(query, row)
    }

    /// What a person picks in a list. One that their plan doesn't have opens the paywall, once the list has closed, and what
    /// was chosen stays.
    private func choiceBinding(_ input: CmsActionInputDef) -> Binding<String> {
        var chosen = textBinding(input.name)
        if input.autoOpen == true {
            let pick = chosen
            chosen = Binding(get: { pick.wrappedValue }, set: { next in
                // What the form asks by itself as it opens, such as which job, is how it starts: nothing is lost by leaving with only that
                // said, or said again, so nobody is asked about it.
                guard !dirty, startedWith.contains(input.name) || baselineText(input.name).isEmpty else { pick.wrappedValue = next; return }
                startedWith.insert(input.name)
                setDefault(input.name, .text(next))
            })
        }
        guard input.optionsQuery?.needs != nil else { return chosen }
        return Binding(get: { chosen.wrappedValue }, set: { pick in
            guard let need = lacking(input, pick) else { chosen.wrappedValue = pick; return }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                offer(need, for: input.name, choice: pick)
            }
        })
    }

    /// The chosen option's row of a choice from a query (`job.rate`).
    private func chosenRow(_ name: String) -> [String: CmsJSON]? {
        guard let input = input(name), let query = input.optionsQuery,
              case .text(let chosen)? = draft[name], !chosen.isEmpty else { return nil }
        // A list with `params` (a job's roles) was run for these params, not as the plain query.
        let state: CmsRuntime.QueryState
        if (query.params ?? [:]).isEmpty {
            state = runtime.state(for: query.querySlug)
        } else if case .ready(let params) = CmsFormSteps.optionsParams(query.params, values: showValues) {
            state = runtime.optionList(query.querySlug, params: params)
        } else {
            return nil
        }
        guard case .ok(let result) = state else { return nil }
        return result.rows.first { $0[query.valueColumn].map { CmsCards.text($0) } == chosen }
    }

    /// The icon and colour of what a choice holds now.
    private func chosenLook(_ name: String) -> (icon: String?, color: String?)? {
        if let query = input(name)?.optionsQuery {
            guard let row = chosenRow(name) else { return nil }
            return (query.iconColumn.flatMap { row.string($0) }, query.colorColumn.flatMap { row.string($0) })
        }
        guard let field = input(name), case .text(let value)? = draft[name], !value.isEmpty,
              let choice = CmsActionForm.resolvedRules(field, showValues).options?.choices.first(where: { $0.value == value }) else { return nil }
        return (choice.icon, choice.color)
    }

    private var title: String {
        // While the record loads, the title waits with the fields (the
        // defaults would read a length that isn't the record's).
        if loading { return "" }
        if let override = titleOverride, !override.isEmpty { return override }
        if let template = form?.title, !template.isEmpty {
            let text = values.fill(template)
            if !text.isEmpty { return text }
        }
        return mutation.name ?? "Details"
    }

    /// A sheet holds its own stack; a page-form is already on the tab's, and
    /// its steps push there in turn (each step presents the next).
    @ViewBuilder
    private var root: some View {
        if inline {
            inlineFormBody
        } else if presentation == .page {
            page(0)
        } else if let review = dateReview, !editingReviewedDate, !hiddenNow.contains(review.field), canTapSave {
            CmsDateReviewView(review: review, theme: runtime.theme, failure: failure, onEdit: {
                failure = nil
                editingReviewedDate = true
            }, onRestore: {
                restoreDate(review)
            }, onDone: { close() })
            .disabled(running)
        } else {
            NavigationStack(path: $stepPath) {
                page(0)
                    .navigationDestination(for: Int.self) { page($0) }
            }
            .ripulSheet(detents: editingReviewedDate ? [.large] : nil)
        }
    }

    /// Closes the form: a sheet dismisses; a page-form pops itself and its steps.
    private func close(dismissingParent slug: String? = nil) {
        leaving = true
        if let onClose { onClose(slug) } else { dismiss() }
    }

    // Building the stack, page modifiers and single card in one call exhausted
    // the main thread stack on device while Swift resolved the view types.
    // Let SwiftUI evaluate each layer separately. Keep state here and preserve
    // the concrete identities of the lazy rows inside each layer.
    private struct FormLayer: View {
        let render: () -> AnyView

        var body: some View { render() }
    }

    private func editor(_ prompt: CmsDayChoice.Prompt?) -> some View {
        FormLayer { AnyView(self.root) }
        .cmsDismisses(dismiss)
        .overlay { if ending { CmsWorkingPanel(theme: runtime.theme) } }
        .background { Color.clear.modifier(CmsRecordFormPresenter(runtime: runtime, request: $linked)) }
        // A review's own cover says them.
        .overlay(alignment: .bottom) {
            if !leaving, !inline, reviewPage == nil, reviewItem == nil { CmsNoticeView(runtime: runtime) }
        }
        .overlay(alignment: .top) {
            if case .menu(let field, let options) = prompt, let initialChoice {
                CmsDayChoiceMenu(choice: initialChoice, options: options, onPage: presentation == .page) { selected in
                    offeredDayPicker = true
                    if let selected, let time = input(field) {
                        setDefault(initialChoice.name, .text(selected.value))
                        openFloating(time)
                    }
                }
            }
        }
        .onChange(of: watchedDraft) { _ in scheduleChange() }
        .onChange(of: hold.isOn ? draft : [:]) { hold.changed() }
        .onChange(of: stepPath) { hold.changed() }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in hold.flush() } // perf-ok: once as the app is left, for a form that is open
        #endif
        .onDisappear {
            pendingChange?.cancel()
            hold.gone()
            if let next = leadsTo {
                leadsTo = nil
                runtime.switchedForm = next
            }
            guard switchingPresentation else { return }
            switchingPresentation = false
            onFlip?(.init(draft: draft, baseline: baseline, record: recordValues))
        }
        .ripulConfirmationDialog(startingAgain ? "Start again?" : hold.isOn ? "Finish it later?" : "Discard your changes?",
                                 isPresented: $confirmDiscard, titleVisibility: .visible) {
            if startingAgain {
                Button("Start again", role: .destructive) { hold.end(startAgain: true) }
                Button("Cancel", role: .cancel) {}
            } else {
                if hold.isOn { Button("Finish later") { hold.later(); close() } }
                Button("Discard", role: .destructive) { hold.end(); discard(leaving: true) }
                Button("Keep editing", role: .cancel) {}
            }
        } message: {
            if startingAgain { Text("What you’ve entered goes.") } else if hold.isOn { Text(hold.promise) }
        }
    }

    private var saveLabel: String {
        guard let review = updates?.review else { return form?.submitLabel ?? mutation.action?.usualSubmitLabel ?? "Save" }
        return reviewPage?.save?.label ?? review.definition.save.label
    }

    private var saveQuestion: CmsQuestion? {
        guard let review = updates?.review else { return mutation.question(saveLabel, words: values.fill) }
        guard reviewPage?.save?.asks != false else { return nil }
        let message = reviewPage?.save?.question ?? review.definition.save.confirmation
        return message.isEmpty ? nil : CmsQuestion(message: message, label: saveLabel)
    }

    private var deleteConfirmation: String {
        if let prompt = updates?.review?.definition.delete?.confirmation { return reviewPage?.delete?.question ?? prompt }
        if let by = form?.delete?.titleBy?.objectValue, let column = by.string("column"),
           let own = by.object("values")?.string(CmsCards.text(recordValues[column])), !own.isEmpty { return values.fill(own) }
        if let title = form?.delete?.title.map(values.fill), !title.isEmpty { return title }
        if let prompt = deleteMutation?.confirmMessage, !prompt.isEmpty { return prompt }
        return "\(deleteLabel) this?"
    }

    private func askToUndo() {
        guard let undo = updates?.review?.definition.undo, !running, loaded else { return }
        pendingChange?.cancel()
        activeAlert = .confirmUndo(reviewPage?.undo?.question ?? undo.confirmation)
    }

    /// What the page says once one of the review's commands is done, and where it goes.
    private func follow(_ command: CmsReviewTrigger.Command?, result: CmsJSON? = nil) {
        if let notice = command?.notice { runtime.showNotice(notice) }
        if let page = command?.page { runtime.navigate(toPage: page) }
        runtime.endWith(CmsAfterOffer(command?.offer, result: result), CmsReviewRequest(command?.askForReview, result: result, app: runtime.siteApp))
    }

    private func askToDelete() {
        pendingChange?.cancel()
        activeAlert = .confirmDelete(deleteConfirmation, detail: form?.delete?.message.map(values.fill))
    }

    /// A single `.ripulAlert` presenter for every form alert so SwiftUI never
    /// stacks sibling `.alert` modifiers on the same view (which can strand an
    /// invisible `UITransitionView` over the screen on iOS 26/27 when an alert
    /// presents immediately after a UIKit popover dismisses).
    private func confirmedEditor(_ prompt: CmsDayChoice.Prompt?) -> some View {
        let presented = Binding<Bool>(get: { activeAlert != nil }, set: { if !$0 { activeAlert = nil } })
        return editor(prompt)
        .ripulAlert(activeAlert?.title ?? "", isPresented: presented, presenting: activeAlert) { alert in
            switch alert {
            case .discard:
                Button("Cancel", role: .cancel) {}
                Button("Discard") { discard(leaving: true) }
            case .restoreFailure:
                Button("Keep editing", role: .cancel) {}
                Button("Leave without restoring", role: .destructive) {
                    refreshAfterUpdate()
                    close()
                }
            case .changeFailure, .timeIssue, .rangeOverlap:
                Button("OK", role: .cancel) {}
            case .conflict(let conflict, let params):
                Button(conflict.confirmLabel ?? "Continue anyway") {
                    var retried = params
                    retried[conflict.retryParam] = .object([
                        "value": .bool(true),
                        "type": .string("boolean"),
                    ])
                    run(retried)
                }
                Button("Cancel", role: .cancel) {}
            case .confirmSave(let params, let asks):
                Button(asks.cancel, role: .cancel) { scheduleChange() }
                Button(asks.label, role: asks.destructive ? .destructive : nil) { run(params) }
            case .confirmRule(let values, let rule):
                Button(rule.cancelLabel, role: .cancel) { proceedSubmit(values) }
                Button(rule.confirmLabel) {
                    var updated = values
                    for (k, v) in rule.onConfirmSet ?? [:] {
                        updated[k] = v
                        if case .bool(let b) = v { draft[k] = .bool(b) }
                        else if case .string(let s) = v { draft[k] = .text(s) }
                    }
                    proceedSubmit(updated)
                }
            case .confirmDelete:
                Button((updates?.review == nil ? nil : reviewPage?.delete?.confirm) ?? form?.delete?.confirmLabel ?? deleteLabel,
                       role: .destructive) { delete() }
                Button(deleteMutation?.cancelLabel ?? "Cancel", role: .cancel) { scheduleChange() }
            case .confirmUndo:
                Button(reviewPage?.undo?.confirm ?? updates?.review?.definition.undo?.label ?? "Undo") { undoReview() }
                Button("Cancel", role: .cancel) { scheduleChange() }
            case .confirmAlternative:
                if let reviewItem, let action = actions.first {
                    Button(reviewItem.spec.confirmLabel) { runAction(action.run) }
                }
                Button("Cancel", role: .cancel) {}
            }
        } message: { alert in
            if let detail = alert.message {
                Text(detail)
            }
        }
    }

    private func loadChoicesAndRecord() async {
        for input in inputs {
            if let q = input.optionsQuery, q.params?.isEmpty != false {
                runtime.registerChoiceQuery(q.querySlug)
                ensureOrRetry(q.querySlug)
            }
            if let sq = input.suggestionsQuery { ensureOrRetry(sq.querySlug) }
        }
        await runLoad()
        #if os(iOS)
        await readCalendarCopies()
        #endif
    }

    var body: some View {
        let prompt = dayPrompt
        confirmedEditor(prompt)
        .cmsSheet(item: $editingItem, size: .form) { edit in itemEditor(edit) }
        .onChange(of: [floatingDate, pickingDate, inlineDate]) { _, _ in carried.settle() }
        .cmsSheet(isPresented: Binding(get: { pickingDate != nil }, set: { if !$0 { pickingDate = nil } }), size: .form) {
            if let name = pickingDate { datePickerSheet(name) }
        }
        .cmsSheet(isPresented: Binding(get: { editingInput != nil }, set: { if !$0 { editingInput = nil } }), size: .form) {
            if let name = editingInput { inputEditor(name) }
        }
        .cmsInteractiveDismissDisabled(running || leavingAsks)
        .tint(runtime.theme.primary)
        .environmentObject(runtime)
        .environment(\.ripulAlertTint, runtime.themeSource == .host ? nil : .primary)
        .task { await loadChoicesAndRecord() }
        .task(id: loaded) { await beginKept() }
        .task(id: rangeRequest) {
            await rangeBatch.load(rangeRequest, using: batchLibrary)
        }
        .task(id: prompt) {
            guard case .time(let field, let value) = prompt, !offeredDayPicker, let time = input(field) else { return }
            offeredDayPicker = true
            if let value, let initialChoice { setDefault(initialChoice.name, .text(value)) }
            openFloating(time)
        }
        .task(id: whenOneKey) { applyWhenOne() }
        .task(id: suggestionKey) {
            // What a suggestion goes by may still be being typed. An answer that has come is taken at once.
            if !suggestionKey.hasSuffix(Self.answered) { try? await Task.sleep(nanoseconds: 350_000_000) }
            if !Task.isCancelled { applySuggestions() }
        }
        .task(id: presetKey) {
            if let presets, presets.beside != nil, let params = presetParams { runtime.ensureOptionList(presets.querySlug, params: params) }
        }
        .onChange(of: runtime.optionListGeneration) { _, _ in applyWhenOne(); applySuggestions() }
        .task(id: fillsKey) { applyLoadedChoice(); fillFromAdded() }
        .task(id: functionEvalKey) {
            guard usesSiteFunctions else { return }
            let settled = await values.resolveAllFunctions()
            if !Task.isCancelled {
                settledValues = settled
                functionRevision &+= 1
            }
        }
        .modifier(mark)
        .onChange(of: runtime.formsArePages, initial: true) { _, isAsked in if isAsked { becomePage() } }
    }

    /// The same form as a page of the app's, for whoever is changing it there. It is drawn from the site as that is now.
    private func becomePage() {
        guard presentation == .sheet, localEditor == nil, let push = runtime.pushFormPage else { return }
        let id = UUID(), runtime = runtime, slug = mutation.slug, own = mutation, names = Set(inputs.map(\.name)), was = inputs
        let snapshot = CmsRecordFormRequest.Snapshot(draft: draft, baseline: baseline, record: recordValues)
        let (values, readOnly, locked, updates, editLabel, save, delete) = (recordValues.filter { bound.contains($0.key) }, readOnly, locked, updates, editLabel, onSave, onDelete)
        let isPushed = push(id) {
            let mutation = runtime.mutationDefs[slug] ?? own, inputs = mutation.action?.inputs?.filter { names.contains($0.name) } ?? was
            return AnyView(CmsRecordFormSheet(runtime: runtime, mutation: mutation, inputs: inputs, values: values, readOnly: readOnly, locked: locked, updates: updates, editLabel: editLabel, onSave: save, onDelete: delete,
                                              presentation: .page, snapshot: snapshot, onClose: { runtime.closeFormPage?(id, $0) }).environmentObject(runtime))
        }
        if isPushed { close() }
    }

    /// Which form this is, for the editor. A step that is pushed is a page of its own, and says so too.
    private var mark: CmsFormMark {
        CmsFormMark(mutation: localEditor == nil ? mutation : nil, isOver: !inline, asks: { asked }, shows: { asked.subtracting(leftOffNow) }, row: { showValues }, reads: { text in Optional(values.fill(text)).flatMap { $0.isEmpty ? nil : $0 } },
                    bringsUp: .init(runtime: runtime) { reveal($0) })
    }

    /// The boxes that are its own to ask for, as it was opened: not what goes with it unseen, nor what the page gave it.
    private var asked: Set<String> {
        let laidOut = Set(form?.namesUsed ?? []), all = readOnly.map { Array($0.fields.values) } ?? inputs
        return Set(all.filter { input in
            guard input.hidden != true else { return false }
            return laidOut.contains(input.name) || input.fromComputed == nil && (form == nil || laidOut.isEmpty ? input.name != "id" : !bound.contains(input.name))
        }.map(\.name))
    }

    /// Changes when the copies to start from may have.
    private var presetKey: String {
        presetParams.map { CmsRuntime.optionListKey(presets?.querySlug ?? "", params: $0) + ":" + String(runtime.optionListGeneration) } ?? ""
    }

    /// A form opened for a day asks for its choice and time itself (`dayPrompt`): no list opens over that.
    private var opensChoices: Bool {
        loaded && initialChoice == nil && !inputs.contains { $0.pickerDayFrom.flatMap { recordValues.string($0) } != nil }
    }

    private var dayPrompt: CmsDayChoice.Prompt? {
        guard !offeredDayPicker, loaded, let time = inputs.first(where: {
            guard let key = $0.pickerDayFrom, let day = recordValues.string(key) else { return false }
            return $0.startEmpty == true && !hasDate($0.name) && !hiddenNow.contains($0.name)
                && CmsActionForm.parseDate(day, calendar: CmsCalendar.current) != nil && CmsDatePickerStyle.resolve($0, form: form) == .floating
        }) else { return nil }
        guard let choice = initialChoice, let field = input(choice.name), let query = field.optionsQuery,
              (query.params ?? [:]).isEmpty, field.hidden != true, !hiddenNow.contains(choice.name),
              !bound.contains(choice.name), draft[choice.name] == .text("") else { return .time(time.name, nil) }
        switch runtime.state(for: query.querySlug) {
        case .idle, .loading: return nil
        case .error, .waiting: return .time(time.name, nil)
        case .ok(let result):
            let options = CmsDropdownChoice.options(rows: result.rows, query: query)
            return choice.prompt(time: time.name, options: options)
        }
    }

    /// The step before this one, with what was entered kept.
    private func stepBack(from position: Int) {
        guard position > 0, stepPath.count == position else { return }
        stepPath.removeLast()
    }

    /// One screen of the form: the whole form, or with `form.steps` the
    /// shown step at `position` (each pushed in this sheet's own stack, so
    /// the system's back button and swipe go back with what was entered).
    @ViewBuilder
    private func page(_ position: Int) -> some View {
        let steps = hasSteps ? shownSteps : []
        let step = steps.indices.contains(position) ? steps[position] : nil
        let advance = step?.advancingChoice(in: inputs, hasNext: position + 1 < steps.count)
        ScrollViewReader { proxy in
            FormLayer {
                if self.isCardStyle {
                    return AnyView(self.cardsFormBody(position: position).cmsSiteLettering(self.runtime.theme))
                }
                if self.raisedSteps {
                    return AnyView(self.raisedStepBody(position: position, steps: steps, step: step, advance: advance).cmsSiteLettering(self.runtime.theme))
                }
                return AnyView(self.groupedFormBody(position: position, steps: steps, step: step, advance: advance))
            }
            .onChange(of: showing) { _, name in
                guard let name else { return }
                showing = nil
                withAnimation { proxy.scrollTo(Self.place(name), anchor: .center) }
            }
            // Save is in the bar, and why it was refused may be a screen away. In sight already, nothing moves.
            .onChange(of: failure) { _, words in
                guard let words else { return }
                let times = timesReadAgain.map { Self.place($0.name) }
                withAnimation { proxy.scrollTo(times ?? Self.refusal, anchor: times == nil ? nil : .top) }
                AccessibilityNotification.Announcement(words).post()
            }
        }
        .redacted(reason: loading ? .placeholder : [])
        .scrollDismissesKeyboard(.interactively)
        .dismissesKeyboardOnTapAway()
        .disabled(loading)
        .modifier(CmsFormAtRest(isHeld: running))
        .cmsFormFields(theme)
        .modifier(CmsFormPageChrome(enabled: presentation == .page, style: mastheadStyle, showsBand: form?.mastheadOff != true,
                                    title: bandTitle(step), subtitle: bandSubtitle(step, position: position, count: steps.count),
                                    scroll: form?.mastheadScroll, cut: form?.mastheadCut, cardFill: mastheadCardFill,
                                    cardInset: cardSides, cardRadius: raisedCards ? CmsRaisedCard.radius : 12,
                                    trailingInset: (showSubmit && !inlineSave ? 96 : 0) + (onFlip != nil ? 48 : 0)))
        .navigationTitle(presentation == .page && form?.mastheadOff != true ? "" : title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CmsNavigationBack(runtime: runtime, pushed: presentation == .page && reviewItem?.progress == nil,
                                    joinsTitle: mastheadStyle.leadingTitle && form?.mastheadOff != true
                                        && onFlip == nil && (!showSubmit || inlineSave),
                                    words: mastheadStyle.lightStatusBar ? bandText : nil,
                                    busy: position == 0 && running,
                                    confirm: position == 0 && (interceptBack || reviewItem != nil || updates?.review != nil) ? exitReview : nil,
                                    back: position > 0 ? { stepBack(from: position) } : localEditor?.back))
        .modifier(CmsTitleRowClose(runtime: runtime, shown: presentation == .page && reviewItem?.progress != nil,
                                   joinsTitle: mastheadStyle.leadingTitle && form?.mastheadOff != true && (!showSubmit || inlineSave),
                                   words: mastheadStyle.lightStatusBar ? bandText : nil, busy: running, close: exitReview))
        .navigationDestination(item: $previewAttachment) { item in
            CmsAttachmentPreview(item: item)
                .navigationTitle(item.name)
                .navigationBarTitleDisplayMode(.inline)
                .modifier(CmsNavigationBack(runtime: runtime, busy: false, confirm: nil))
        }
        #endif
        // From the step on the screen: one under it has no window to present from.
        .cmsSheet(isPresented: Binding(get: { paywallOver && position == stepPath.count },
                                       set: { if !$0 { (paywallFor, paywallChoice, paywallNeed) = (nil, nil, nil) } })) { paywallPage }
        .navigationDestination(isPresented: Binding(
            get: { presentation == .page && hasSteps && stepPath.count > position },
            set: { shown in if !shown, stepPath.count > position { stepPath = Array(stepPath.prefix(position)) } }
        )) {
            // SwiftUI builds a destination as the page draws: only a step that exists
            // builds the next, so a form without steps (or its last step) stops here.
            if presentation == .page, hasSteps, position + 1 < shownSteps.count {
                AnyView(page(position + 1).modifier(mark).environmentObject(runtime))
            } else {
                AnyView(EmptyView())
            }
        }
        .navigationDestination(item: $editingChoice) { index in
            if let section = form?.sections[index], let page = choicePage(section) {
                CmsChoicePageView(runtime: runtime, page: page, draft: draft, style: mastheadStyle) { saved in
                    page.apply(saved, draft: &draft, baseline: &baseline, record: &recordValues)
                    failure = nil
                    editingChoice = nil
                }
                .environmentObject(runtime)
            }
        }
        .toolbar {
            if raisedCards && inSheet {
                CmsSheetTitle(title: title, theme: runtime.theme)
            }
            #if !os(iOS)
            if let reviewItem, reviewItem.progress != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: exitReview) { Label("Close", systemImage: "xmark") }
                        .disabled(running)
                        .cmsInspectorID("Cms.recordForm.review.close")
                }
            }
            #endif
            if position == 0 && presentation == .sheet && !sheetFooter && (!inCardSave || reviewing) {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if leavingAsks { requestDiscard() } else { close() } }
                        .disabled(running)
                        .keyboardShortcut(.cancelAction)
                        .cmsFormCancel(runtime.theme)
                        .cmsInspectorID("Cms.recordForm.cancel")
                }
            }
            #if !os(iOS)
            if position == 0 && presentation == .page && (interceptBack || reviewItem != nil || updates?.review != nil) && reviewItem?.progress == nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: exitReview) { Label("Back", systemImage: "chevron.backward") }
                        .disabled(running)
                        .cmsInspectorID("Cms.recordForm.back")
                }
            }
            #endif
            if onFlip != nil, position == 0 {
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        switchingPresentation = true
                        close()
                    } label: {
                        Label(CmsMasthead.flipLabel(presentation),
                              systemImage: presentation == .page ? "rectangle.bottomthird.inset.filled" : "arrow.up.left.and.arrow.down.right")
                    }
                    .disabled(running || !loaded || (updates != nil && dirty))
                    .cmsInspectorID("Cms.recordForm.flip")
                    .cmsOnBand(mastheadStyle.lightStatusBar ? bandText : nil)
                }
            }
            if showSubmit && !inlineSave {
                ToolbarItem(placement: .confirmationAction) {
                    if running {
                        ProgressView()
                    } else {
                        let ready = canTapSave && loaded && (!reloadAfterSave || dirty) && !rests
                        // A sheet has no band, whatever the site's pages have.
                        let onBand = mastheadStyle.lightStatusBar ? bandText : nil
                        Button(form?.submitLabel.flatMap { $0.isEmpty ? nil : $0 } ?? (mutation.action?.payment == nil ? "Save" : "Pay"), action: save)
                            .fontWeight(.semibold)
                            // A colour of its own isn't dimmed by the system while the button is off, and nor is one that says why.
                            .foregroundColor(onBand?.opacity(ready ? 1 : 0.45))
                            .opacity(!ready && explainsSave && onBand == nil ? 0.45 : 1)
                            .disabled(rests || !ready && !explainsSave)
                            .keyboardShortcut("s", modifiers: .command)
                            .cmsFormSave(runtime.theme)
                            .cmsInspectorID("Cms.recordForm.save")
                    }
                }
            }
        }
        // Give the focused line's surrounding control and clear target room too.
        .safeAreaInset(edge: .bottom, spacing: reservesFeedback ? 24 : 0) {
            if hasSteps, !inlineStepButton, advance == nil, let step {
                stepButton(step, position: position, count: steps.count)
            } else if pinnedSave && showSubmit {
                FormLayer { AnyView(self.pinnedActions) }
            }
        }
        .modifier(CmsFormAtRest(isHeld: durationInput != nil || rangeDuration != nil))
        .accessibilityHidden(durationInput != nil || rangeDuration != nil)
        .overlayPreferenceValue(CmsDurationTileAnchor.self) { anchor in
            if let anchor, let edit = rangeDuration {
                // scroll-ok: resolve one anchor in the root overlay only while the range panel is open.
                GeometryReader { proxy in
                    edit.panel(at: proxy[anchor], theme: runtime.theme) { pauses in
                        var rows = CmsActionForm.listItems(draft[edit.field])
                        if rows.indices.contains(edit.index), pauses != edit.rows {
                            rows[edit.index]["durations"] = .array(pauses.map(CmsJSON.object))
                            set(edit.field, .list(rows, removed: []))
                        }
                        rangeDuration = nil
                    }
                }
            } else if let anchor, let name = durationInput, let field = input(name), let spec = field.durationTile {
                // scroll-ok: resolve one anchor in the root overlay only while the duration panel is open.
                GeometryReader { proxy in
                    let values = self.values
                    let question = spec.question.flatMap { values.holds($0.when) ? $0 : nil }
                    CmsDurationListPanel(input: field, spec: spec, draft: draft,
                                         anchor: proxy[anchor], theme: runtime.theme, question: question,
                                         limit: question?.limit.flatMap { values.value($0).number },
                                         timeOnly: input(spec.windowStart)?.asksTimeOnly == true) { items, removed in
                        set(name, .list(items, removed: removed))
                        durationInput = nil
                    }
                    .id(name)
                }
            }
        }
    }

    private func groupedFormBody(position: Int, steps: [CmsFormSteps.VisibleStep],
                                 step: CmsFormSteps.VisibleStep?, advance: CmsActionInputDef?) -> some View {
        Form {
            if showsKeptLine, position == stepPath.count {
                Section { keptLine.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            }
            if position == 0, let loadFailure {
                Section {
                    Label(loadFailure, systemImage: "exclamationmark.triangle.fill").cmsLettered(runtime.theme, .formError).foregroundStyle(runtime.theme.formError(Color.ripul(.danger)))
                    Button("Try again") { Task { await runLoad() } }
                }
            } else if hasSteps {
                if let step {
                    // On a page-form the step's question and progress are in the band.
                    if bandText == nil { stepHeader(step, position: position, count: steps.count) }
                    if position > 0, let label = step.step.previousLabel, !label.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                if let summary = step.step.previousSummary { CmsStepRecap(text: values.fill(summary), theme: runtime.theme) }
                                Button(label) { stepBack(from: position) }
                                .buttonStyle(.plain).foregroundStyle(runtime.theme.accent)
                                .cmsInspectorID("Cms.recordForm.previous")
                            }
                            .padding(.vertical, 6)
                        }
                        .cmsSiteLettering(runtime.theme)
                    }
                    if let advance {
                        choiceSteps(advance, position: position)
                    } else {
                        stepSections(step)
                    }
                }
            } else {
                if locked?.note?.isEmpty == false { Section { lockNote }.cmsSiteLettering(runtime.theme) }
                if let form {
                    ForEach(Array(form.sections.enumerated()), id: \.offset) { index, section in
                        if summaryVisible(section) || isHeld(section: index) { sectionView(section, index: index) }
                    }
                }
                // Inputs no section names follow in a last section: not
                // hidden, and not bound by `values` (without a layout, only
                // `id` is kept back).
                let rest = unlisted
                if !rest.isEmpty {
                    Section { ForEach(rest) { item(.input($0.name)) } }.cmsSiteLettering(runtime.theme)
                }
            }
            if let failure, !hasSteps || position == steps.count - 1 {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .cmsLettered(runtime.theme, .formError).foregroundStyle(runtime.theme.formError(Color.ripul(.danger)))
                        .id(Self.refusal)
                }
                .cmsSiteLettering(runtime.theme)
            }
            if loaded, !actions.isEmpty, !hasSteps || position == 0 {
                Section {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                        Button { runAction(action.run) } label: {
                            Text(action.label).frame(maxWidth: .infinity)
                        }
                        .cmsInspectorID("Cms.recordForm.action")
                    }
                }
                .cmsSiteLettering(runtime.theme)
            }
            if loaded, offersDeletion, !hasSteps || position == 0 {
                Section {
                    Button(role: .destructive) { askToDelete() } label: {
                        Label(deleteLabel, systemImage: "trash")
                            .foregroundStyle(runtime.theme.part(.formDelete) ?? Color.ripul(.danger))
                            .frame(maxWidth: .infinity)
                    }
                    .cmsInspectorID("Cms.recordForm.delete")
                }
                .cmsSiteLettering(runtime.theme)
            }
            if inlineStepButton, advance == nil, let step {
                Section {
                    stepButton(step, position: position, count: steps.count)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        .listRowBackground(Color.clear)
                }
            }
        }
        .modifier(CmsFormStepSpacing(compact: inlineStepButton))
        .modifier(CmsHostGroupedFormChrome(theme: runtime.theme, isHost: runtime.themeSource == .host))
    }

    private var singleCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reviewItem {
                reviewHeading(reviewItem)
                CmsFormLine(theme: runtime.theme).padding(.horizontal, 24).padding(.top, 12)
            }
            if let readOnly {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "eye").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Read only").cmsInspectorID("Cms.recordForm.readOnly")
                        if let note = readOnly.note { Text(note).cmsInspectorID("Cms.recordForm.readOnlyNote") }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .font(runtime.theme.lettered(.formSmallPrint, runtime.theme.font(.subheadline))).foregroundStyle(runtime.theme.formSmallPrint(runtime.theme.textSecondary))
                .padding(.horizontal, 24).padding(.top, 16)
            }
            lockNote.padding(.horizontal, 24).padding(.top, 16)
            formCards.disabled(reviewing)
            if reviewing, let editLabel {
                editButton(editLabel)
            } else {
                if let presets, loaded { presetFooter(presets) }
                if panelSections && loaded && offersDeletion { deleteButton.padding(.top, presetSave == nil ? 0 : -6) }
                if inCardSave && (showSubmit || editLabel != nil) {
                    if reviewItem != nil {
                        CmsFormLine(theme: runtime.theme).padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 22)
                    }
                    submitRow
                }
                if inCardSave && !panelSections && loaded && offersDeletion { deleteButton }
                if inCardSave && !endings.isEmpty { endingRows.padding(.horizontal, 24).padding(.bottom, 7) }
            }
        }
        .padding(.bottom, panelSections && reviewItem == nil ? (offersDeletion ? 13 : 22) : 0)
        .frame(maxWidth: .infinity, minHeight: CGFloat(form?.minCardHeight ?? 0), alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(runtime.theme.paper)
                .shadow(color: .black.opacity(0.08), radius: 10, y: 5)
        }
    }

    /// Why most of the form can't be changed, over it.
    private var lockNote: CmsFormLockNote { CmsFormLockNote(note: locked?.note, theme: runtime.theme) }

    /// A text as the record came.
    private func baselineText(_ name: String) -> String {
        if case .text(let text)? = baseline[name] { return text }
        return ""
    }

    private func cardsFormBody(position: Int) -> some View {
        // A lazy stack guesses the height of cards out of sight: as the keyboard went away over a form of three it placed
        // them again without end, and the app froze (24 December 2026).
        // scroll-ok: a form's few cards, all of them needed; a long list inside one is a section's own
        ScrollView {
            VStack(alignment: .leading, spacing: headingsInside ? 14 : raisedCards ? 12 : form?.style == "singleCard" ? 20 : 14) {
                if showsKeptLine { keptLine }
                if position == 0, let loadFailure {
                    cardBanner(loadFailure, retry: { Task { await runLoad() } })
                }
                if let failure, !inlineSave {
                    cardBanner(failure, retry: nil).id(Self.refusal)
                }
                if loadFailure == nil {
                    if form?.style == "singleCard" {
                        FormLayer { AnyView(self.singleCard) }
                    } else {
                        if position == 0 {
                            // On the site's header its words can't be read: there it is a card, as the rest are.
                            if mastheadCardFill != nil, locked?.note?.isEmpty == false {
                                lockNote.modifier(CmsRaisedCard(theme: theme))
                            } else {
                                lockNote.padding(.horizontal, 4)
                            }
                        }
                        formCards
                    }
                }
                if deletesAboveSave, loaded, offersDeletion { deleteButton }
                if inlineSave && !inCardSave && !raisedHoldsSave && !pinnedSave && showSubmit {
                    if numberedCards { numberedSubmit } else { submitRow }
                }
                if let instructions = reviewItem?.spec.instructions {
                    Text(instructions)
                        .font(runtime.theme.lettered(.formSmallPrint, runtime.theme.font(size: 13, weight: .regular)))
                        .foregroundStyle(runtime.theme.formSmallPrint(runtime.theme.textSecondary))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity)
                }
                if loaded, !actions.isEmpty, !reviewing, reviewItem == nil { cardActions }
                if loaded, offersDeletion, !panelSections && !inCardSave && !deletesAboveSave { deleteButton }
                if !inCardSave && !raisedHoldsSave, !endings.isEmpty { FormLayer { AnyView(self.endingRows) } }
            }
            .padding(.horizontal, cardSides)
            .padding(.top, mastheadCardFill == nil ? 14 : (panelSections ? 4 : 0))
            .padding(.bottom, 14)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .modifier(CmsCardFormChrome(isSheet: presentation == .sheet,
                                    heading: sheetFooter && onFlip == nil ? title : nil,
                                    theme: runtime.theme))
        .background(mastheadCardFill == nil ? (sheetFooter || raisedCards || numberedCards || form?.style == "singleCard" ? runtime.theme.paper : runtime.theme.background) : Color.clear)
        .cmsInspectorID("Cms.recordForm.cards")
    }

    private var cardActions: some View {
        VStack(spacing: 10) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button { runAction(action.run) } label: {
                    Text(action.label)
                        .font(runtime.theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(runtime.theme.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .modifier(CmsPieceMark("action"))
                .cmsInspectorID("Cms.recordForm.action")
            }
        }
    }

    /// One step of a form whose sections are cards of their own (`sectionStyle: "raised"`): its cards on the page, and its button under them.
    private func raisedStepBody(position: Int, steps: [CmsFormSteps.VisibleStep],
                                step: CmsFormSteps.VisibleStep?, advance: CmsActionInputDef?) -> some View {
        // scroll-ok: a step's few cards, all of them needed
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if showsKeptLine, position == stepPath.count { keptLine }
                if position == 0, let loadFailure {
                    cardBanner(loadFailure, retry: { Task { await runLoad() } })
                } else if let step {
                    if let failure, position == steps.count - 1 { cardBanner(failure, retry: nil).id(Self.refusal) }
                    // On a page-form the step's question and progress are in the band.
                    if bandText == nil { stepHeader(step, position: position, count: steps.count).padding(.horizontal, 4) }
                    if position > 0, let label = step.step.previousLabel, !label.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            if let summary = step.step.previousSummary { CmsStepRecap(text: values.fill(summary), theme: theme) }
                            Button(label) { stepBack(from: position) }
                                .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(theme.formAction(theme.accent))
                                .cmsInspectorID("Cms.recordForm.previous")
                        }
                        .modifier(CmsRaisedCard(theme: theme))
                    }
                    if let advance {
                        ForEach(CmsActionForm.resolvedRules(advance, showValues).options?.choices ?? [], id: \.value) { option in
                            advanceChoice(option, of: advance, position: position).modifier(CmsRaisedCard(theme: theme))
                        }
                    } else {
                        let asked = askedSections(step)
                        ForEach(asked.sections, id: \.offset) { cardSectionView($0.section, index: stepPlace(step, $0.offset)) }
                        if !asked.rest.isEmpty { cardSectionView(.init(items: asked.rest.map { .input($0) }), index: stepPlace(step, 99)) }
                    }
                }
                if loaded, position == 0 {
                    if !actions.isEmpty { cardActions }
                    if offersDeletion { deleteButton }
                }
                if inlineStepButton, advance == nil, let step {
                    stepButton(step, position: position, count: steps.count).frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, mastheadCardFill == nil ? 14 : 0)
            .padding(.bottom, 14)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .environment(\.cmsRaisedSteps, true)
        .modifier(CmsCardFormChrome(isSheet: presentation == .sheet, heading: nil, theme: runtime.theme))
        .background(mastheadCardFill == nil ? runtime.theme.paper : Color.clear)
        .cmsInspectorID("Cms.recordForm.cards")
    }

    private func editButton(_ label: String) -> some View {
        Button { editingRecord = true } label: {
            Text(label)
                .font(runtime.theme.font(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(minWidth: 134, minHeight: 60)
                .background(runtime.theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!loaded || running)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 24)
        .padding(.bottom, 18)
        .cmsInspectorID("Cms.recordForm.edit")
    }

    private var offersDeletion: Bool {
        if let review = updates?.review { return review.definition.delete != nil }
        return onDelete != nil
    }

    /// A form with its own words for deleting keeps the button with its fields, above Cancel and Save.
    private var deletesAboveSave: Bool { raisedCards && form?.delete != nil }

    private var deleteButton: some View {
        Button(role: .destructive) { askToDelete() } label: {
            Group {
                if deletesAboveSave { Text(deleteLabel) } else { Label(deleteLabel, systemImage: "trash").imageScale(.small) }
            }
                .font(runtime.theme.font(size: deletesAboveSave ? 16 : 15, weight: .semibold))
                .foregroundStyle(runtime.theme.part(.formDelete) ?? runtime.theme.error)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                // In a card that is paper already: a second one would cut the shadow of the panel above it.
                .background(form?.style == "singleCard" ? Color.clear : runtime.theme.paper,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(CmsPieceMark("delete"))
        .cmsInspectorID("Cms.recordForm.delete")
    }

    private var inlineFormBody: some View {
        let numbered = numberedCards && form?.submitHeading != nil
        return VStack(alignment: .leading, spacing: 12) {
            if showsKeptLine { keptLine }
            // What went wrong is said beside the button. A form whose button has no place for it says it here.
            if let failure, !showSubmit || (isProgressBadges && !numbered) || ringed { cardBanner(failure, retry: nil).id(Self.refusal) }
            if form?.style == "singleCard" {
                FormLayer { AnyView(self.singleCard) }
            } else {
                formCards
            }
            if showSubmit {
                if numbered {
                    numberedSubmit
                } else if isProgressBadges {
                    cardSaveButton(ready: canTapSave)
                } else if ringed {
                    // The steps of a page that is there all along have nothing to cancel.
                    cardSaveButton(ready: canTapSave).frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    submitRow
                }
            }
            if hold.isOn, leavingAsks {
                Button("Finish later") { hold.later() }
                    .font(runtime.theme.font(.body, weight: .medium)).foregroundStyle(runtime.theme.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                    .buttonStyle(.plain)
                    .disabled(running)
                    .cmsInspectorID("Cms.recordForm.finishLater")
            }
        }
        .cmsInspectorID("Cms.recordForm.inline")
    }

    private func sectionNumber(at index: Int) -> Int {
        let prior = (form?.sections ?? []).prefix(index).filter { section in
            section.heading != nil && !section.collapsible && summaryVisible(section) && section.items.contains(where: isEntryVisible)
        }
        let start = max(1, form?.numberStart ?? 1)
        return start + prior.count
    }

    private func isSectionDone(_ section: CmsFormDef.Section) -> Bool {
        let names = section.items.flatMap { item -> [String] in
            switch item {
            case .input(let n): return [n]
            case .row(let row): return row
            case .summary, .message, .link, .layout, .setting: return []
            }
        }.filter { name in
            guard let inp = input(name) else { return false }
            return inp.hidden != true && !hiddenNow.contains(name)
        }
        guard !names.isEmpty else { return false }
        let check = validation
        let missingSet = Set(check.missing)
        let errorFields = Set(check.errors.map(\.field))
        var hasValueOrToggle = false
        for name in names {
            if missingSet.contains(name) || errorFields.contains(name) { return false }
            guard let inp = input(name) else { continue }
            let empty: Bool
            switch draft[name] {
            case .bool?: empty = false
            case .text(let s)?: empty = s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .date(let d)?: empty = (d == nil)
            case .list(let items, _)?: empty = items.isEmpty
            case .tags(let items)?: empty = items.isEmpty
            case .preserved?: empty = false
            case .none: empty = true
            }
            if inp.isRequired && inp.type != "boolean" && empty { return false }
            if !empty || inp.type == "boolean" { hasValueOrToggle = true }
        }
        return hasValueOrToggle
    }

    private func resolvedSectionDescription(_ section: CmsFormDef.Section) -> String? {
        guard let raw = section.description, !raw.isEmpty else { return nil }
        let filled = raw.contains("{") ? values.fill(raw) : raw
        let trimmed = filled.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A step's number in a ring. `progress` has a tick in its place once the step is done. `ring` keeps the number, and says so to VoiceOver alone.
    @ViewBuilder
    private func progressBadge(number: Int, done: Bool) -> some View {
        let side = max(26, numberCircle - 2)
        if form?.badgeStyle == "ring" {
            let side = max(20, numberCircle * 5 / 7)
            Text(String(number))
                .font(runtime.theme.font(size: 13, weight: .semibold))
                .foregroundStyle(runtime.theme.accent)
                .fixedSize()
                .frame(width: side, height: side)
                .overlay(Circle().stroke(runtime.theme.accent, lineWidth: 1))
                .accessibilityLabel("Done").accessibilityHidden(!done)
                .cmsInspectorID("Cms.recordForm.badge")
        } else if done {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: side - 2))
                .foregroundStyle(runtime.theme.success)
                .frame(width: side, height: side)
                .accessibilityLabel("Done")
                .cmsInspectorID("Cms.recordForm.badgeDone")
        } else {
            Text(String(number))
                .font(runtime.theme.font(size: 13, weight: .semibold))
                .foregroundStyle(runtime.theme.accent)
                .fixedSize()
                .frame(width: side, height: side)
                .overlay(Circle().stroke(runtime.theme.accent, lineWidth: 1.5))
                .accessibilityHidden(true)
                .cmsInspectorID("Cms.recordForm.badge")
        }
    }

    private func numberedHeading(_ title: String, index: Int) -> some View {
        let number = sectionNumber(at: index)
        return HStack(spacing: 10) {
            Text(String(number))
                .font(runtime.theme.font(size: 15, weight: .bold)).foregroundStyle(.white)
                .fixedSize()
                .frame(minWidth: max(28, numberCircle), minHeight: max(28, numberCircle)).background(runtime.theme.formNumber(runtime.theme.primary), in: Circle())
            Text(title).font(runtime.theme.font(size: 17, weight: .semibold)).foregroundStyle(runtime.theme.textPrimary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var pinnedActions: some View {
        VStack(spacing: 8) {
            if sheetFooter {
                submitRow
            } else {
                if let failure { cardBanner(failure, retry: nil).id(Self.refusal) }
                cardSaveButton(ready: canTapSave)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(runtime.theme.paper)
    }

    /// Save as the last of the numbered cards, where the form has a heading for it (`submitHeading`), else under them.
    private var numberedSubmit: some View {
        let isCard = form?.submitHeading != nil
        return VStack(alignment: .leading, spacing: 12) {
            if let title = form?.submitHeading { numberedHeading(title, index: form?.sections.count ?? 0) }
            if let failure { cardBanner(failure, retry: nil).id(Self.refusal) }
            cardSaveButton(ready: canTapSave)
        }
        .padding(isCard ? 16 : 0)
        .padding(.top, isCard ? 0 : 6)
        .background { if isCard { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(runtime.theme.paper).shadow(color: .black.opacity(0.08), radius: 10, y: 5) } }
    }

    /// The field of a numbered card that is hours alone, which can start from one that was saved (`timeRanges.saved`).
    private func startsFromSaved(_ section: CmsFormDef.Section) -> CmsActionInputDef? {
        guard numberedCards, section.heading != nil, !section.collapsible, section.items.count == 1, case .input(let name) = section.items[0],
              let field = input(name), field.timeRanges?.saved != nil else { return nil }
        return field
    }

    /// What was saved, opened beside the card's heading rather than under its hours.
    @ViewBuilder
    private func savedStarts(in section: CmsFormDef.Section) -> some View {
        #if os(iOS)
        if let field = startsFromSaved(section), let ranges = field.timeRanges {
            let saved = savedRanges(ranges.saved)
            if !saved.isEmpty {
                CmsPresetPicker(label: ranges.saved?.label, day: nil, theme: theme, options: saved, selected: nil) { copy, _ in
                    guard let row = ranges.row(from: copy.row) else { return false }
                    set(field.name, .list(CmsTimeRanges.adding(row, to: CmsActionForm.listItems(draft[field.name])), removed: []))
                    return true
                }
            }
        }
        #endif
    }

    private func cardSaveButton(ready: Bool) -> some View {
        let countLabel = inputs.first(where: {
            ($0.timeRanges != nil || $0.listSubmitLabel != nil) && !hiddenNow.contains($0.name)
        }).flatMap { input -> String? in
            let items = CmsActionForm.listItems(draft[input.name])
            if let ranges = input.timeRanges { return ranges.submitLabel(items) }
            guard !items.isEmpty else { return nil }
            return input.listSubmitLabel?.replacingOccurrences(of: "{count}", with: String(items.count))
        }
        let label = updates?.review == nil ? countLabel ?? saveLabel : saveLabel
        let enabled = runtime.showsFormsReady || !running && ready && loaded && (!reloadAfterSave || dirty) && !rests
        // At the foot of a page, and not after its cards, it is as wide as they are.
        let isAtFoot = pinnedSave && presentation == .page
        let compact = sheetFooter || inCardSave || (!isAtFoot && (panelSections || raisedCards))
        let explains = explainsSave && !rests
        return Button(action: save) {
            Group {
                if running && !ending { ProgressView().tint(.white) }
                else { Text(label).font(runtime.theme.font(size: 17, weight: .semibold)).multilineTextAlignment(.center).cmsWholeWords(label) }
            }
            .foregroundStyle(runtime.theme.formSaveInk)
            .padding(.horizontal, compact ? 24 : 0)
            .frame(minWidth: compact ? runtime.theme.controls.save?.minWidth ?? 134 : nil, maxWidth: compact ? nil : .infinity,
                   minHeight: compact ? runtime.theme.controls.save?.height ?? 60 : runtime.theme.controls.save?.wideHeight ?? 52)
            .background(runtime.theme.fill(.formSave, runtime.theme.primary).opacity(enabled ? 1 : 0.5), in: Capsule())
        }
        // The system would make it paler still while it is off.
        .buttonStyle(CmsUndimmedButtonStyle()).disabled(!enabled && !explains)
        .modifier(CmsPieceMark("save"))
        .cmsInspectorID("Cms.recordForm.save")
    }

    private func reviewHeading(_ item: CmsFormReviewItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                if let label = item.spec.contextLabel {
                    Text(label).font(runtime.theme.lettered(.formSmallPrint, runtime.theme.font(size: 15, weight: .regular))).foregroundStyle(runtime.theme.formSmallPrint(runtime.theme.textSecondary))
                }
                if let context = item.context {
                    Text(context).font(runtime.theme.font(size: 17, weight: .semibold)).foregroundStyle(runtime.theme.ink)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 5) {
                Text(item.spec.heading).font(runtime.theme.font(size: 17, weight: .semibold))
                if let progress = item.progress { Text(progress).font(runtime.theme.font(size: 15, weight: .regular)) }
            }
            .multilineTextAlignment(.trailing)
            .foregroundStyle(runtime.theme.warning)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .cmsInspectorID("Cms.recordForm.review.heading")
    }

    // The keyboard reveals the insertion point before the first keystroke.
    // Keep that inset stable as feedback appears or wraps. Only the hidden
    // sizing text has a line limit, so longer explanations remain readable.
    static func feedbackText(_ message: String?, reserveSpace: Bool, font: Font = .subheadline) -> some View {
        ZStack(alignment: .bottomLeading) {
            if reserveSpace {
                Text(verbatim: " ")
                    .lineLimit(3, reservesSpace: true)
                    .hidden()
                    .accessibilityHidden(true)
            }
            if let message {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                    .cmsInspectorID("Cms.recordForm.feedback")
            }
        }
        .font(font)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var submitRow: some View {
        let result = submission
        // On one card it is as far in as the fields over it.
        if let failure { cardBanner(failure, retry: nil).padding(.horizontal, inCardSave ? 24 : 0).id(Self.refusal) }
        else if !placesMessages, reservesFeedback || result.message != nil {
            Self.feedbackText(result.message, reserveSpace: reservesFeedback, font: runtime.theme.font(.subheadline))
                .foregroundStyle(result.canSave ? runtime.theme.textPrimary : runtime.theme.formError(runtime.theme.error))
                .padding(.horizontal, pinnedSave ? 0 : (inCardSave ? 24 : 16))
                .padding(.bottom, pinnedSave ? 0 : 8)
        }
        HStack(spacing: raisedCards ? 24 : 16) {
            if let review = updates?.review, let undo = review.definition.undo {
                if reviewPage?.undo?.onBack != true {
                    Button(reviewPage?.undo?.label ?? undo.label) { askToUndo() }
                        .font(runtime.theme.font(.body, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(runtime.theme.warning)
                        .disabled(running || !loaded)
                        .cmsInspectorID("Cms.recordForm.review.undo")
                }
            } else if let reviewItem, let action = actions.first {
                Button { activeAlert = .confirmAlternative(reviewItem.spec.confirmation) } label: {
                    Text(action.label)
                        .font(runtime.theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(runtime.theme.warning)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                // Beside a button that has the page's own weight: a few words of its own, over two lines when they are many.
                .frame(maxWidth: 128, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .buttonStyle(.plain)
                .disabled(running || !loaded)
                .cmsInspectorID("Cms.recordForm.review.alternative")
            } else if (offersRevert && dirty) || editLabel != nil {
                Button("Cancel") { discard(leaving: false) }
                .font(runtime.theme.font(.body, weight: .medium))
                .foregroundStyle(runtime.theme.part(.formCancel) ?? runtime.theme.warning)
                .frame(minHeight: 44)
                .disabled(running)
                .modifier(CmsPieceMark("cancel"))
                .cmsInspectorID("Cms.recordForm.revert")
            // A page whose way back is the app's own (`onBack`) has its arrow, and needs no second way out.
            } else if inCardSave || sheetFooter || raisedCards, localEditor?.back == nil {
                Button {
                    if leavingAsks && (hold.isOn || form?.discardMessage != nil) { requestDiscard() } else { close() }
                } label: {
                    // At its own width: a row shares itself out evenly, and with large text the other button had a word broken beside it.
                    Text("Cancel").fixedSize().frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .font(runtime.theme.font(size: 17, weight: raisedCards ? .semibold : .medium))
                .foregroundStyle(runtime.theme.part(.formCancel) ?? runtime.theme.warning)
                .opacity(rests && !runtime.showsFormsReady ? 0.4 : 1)
                .disabled(rests)
                .modifier(CmsPieceMark("cancel"))
                .cmsInspectorID("Cms.recordForm.cancel")
            }
            if panelSections || sheetFooter || raisedCards || (inCardSave && offersDeletion) {
                cardSaveButton(ready: result.canSave)
            } else {
                standardSubmit(enabled: result.canSave)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        // Under cards of their own it stands a little further off than they do from each other.
        .padding(.top, raisedCards && !raisedHoldsSave && !sheetFooter && !pinnedSave ? 8 : 0)
        .padding(.horizontal, sheetFooter || raisedCards ? 0 : (inCardSave ? 24 : 16))
        .padding(.bottom, !inCardSave ? 0 : endings.isEmpty ? 18 : 6)
    }

    private func standardSubmit(enabled: Bool) -> some View {
        Button(action: save) {
            Group {
                if running { ProgressView() }
                else { Text(saveLabel).font(runtime.theme.font(.body, weight: .semibold)) }
            }
            .frame(minWidth: 88, minHeight: 32)
        }
        .cmsFormButton(runtime.theme, isOff: !enabled && !runtime.showsFormsReady)
        .disabled(!runtime.showsFormsReady && (rests || !explainsSave && (running || !enabled || !loaded || (reloadAfterSave && !dirty))))
        .modifier(CmsPieceMark("save"))
        .cmsInspectorID("Cms.recordForm.save")
    }

    @ViewBuilder
    private var formCards: some View {
        if let form {
            let atFoot = footChecks?.section
            ForEach(Array(form.sections.enumerated()), id: \.offset) { index, section in
                if index != atFoot, summaryVisible(section) || isHeld(section: index) {
                    Group {
                        if panelSections && section.choicePage == nil {
                            panelSection(section, index: index)
                        } else {
                            cardSectionView(section, index: index)
                        }
                    }
                    .modifier(sectionPlace(index))
                }
            }
        }
        let rest = unlisted
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(rest) { cardItem(.input($0.name)) }
            }
            .padding(.horizontal, inCardSave ? 24 : 16)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    @ViewBuilder
    private func panelSection(_ section: CmsFormDef.Section, index: Int) -> some View {
        let entries = section.items.filter { entry in
            // A sum with none of its lines to show would leave its room over what follows.
            if readOnly == nil, case .summary(let lines, nil) = entry, receipt(lines).isEmpty { return false }
            return isEntryVisible(entry)
        }
        if !entries.isEmpty {
            if section.collapsible, let heading = section.heading {
                let open = !collapsed.contains(index)
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.snappy) {
                            if open { collapsed.insert(index) } else { collapsed.remove(index) }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(heading).font(runtime.theme.lettered(.formSection, runtime.theme.lettered(.formHeading, runtime.theme.font(size: 14, weight: .regular))))
                            if !open, let holds = foldedWords(section) {
                                Text(holds).font(runtime.theme.font(size: 13, weight: .regular)).lineLimit(1).opacity(0.65).frame(maxWidth: 160, alignment: .leading)
                                    .fixedSize(horizontal: holds.count < 20, vertical: false)
                            }
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2)
                        }
                        .foregroundStyle(runtime.theme.formSection(runtime.theme.textSecondary))
                        .padding(.horizontal, 13)
                        .frame(minHeight: 30)
                        .contentShape(Capsule())
                        .cmsPanelChip(runtime.theme)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(open ? "Expanded" : "Collapsed")
                    .cmsInspectorID("Cms.recordForm.panel")
                    if open {
                        ForEach(Array(entries.enumerated()), id: \.offset) { at, entry in
                            cardItem(entry).modifier(entryPlace(entry, in: section, at: index))
                                .padding(.top, panelGap(over: at, of: entries))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Folded, its card is a strip as far under its name as its name is over it.
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(runtime.theme.paper)
                        .shadow(color: .black.opacity(0.11), radius: 10, y: 3)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 24)
                .padding(.top, isUnderLine(index) ? 14 : 23)
            } else {
                VStack(alignment: .leading, spacing: 37) {
                    if let heading = section.heading { Text(heading).font(runtime.theme.lettered(.formHeading, runtime.theme.font(.headline, weight: .semibold))).cmsFormHeading(runtime.theme) }
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in cardItem(entry).modifier(entryPlace(entry, in: section, at: index)) }
                }
                .padding(.top, 13)
                .padding(.horizontal, 24)
                if let form, form.sections.dropFirst(index + 1).contains(where: {
                    $0.collapsible && summaryVisible($0) && $0.items.contains(where: isEntryVisible)
                }) {
                    CmsFormLine(theme: runtime.theme).padding(.horizontal, 24).padding(.top, 13)
                }
            }
        }
    }

    /// A capsule that opens a list, on a row of a form with panels.
    private func keepsRowHeight(_ input: CmsActionInputDef) -> Bool {
        panelSections && input.look == "compactCapsule" && !presetTextSize.isAccessibilitySize
    }

    /// The first of the panels: the fields over it end in a line.
    private func isUnderLine(_ index: Int) -> Bool {
        guard let before = form?.sections[..<index].last(where: { summaryVisible($0) && $0.items.contains(where: isEntryVisible) }) else { return false }
        return !before.collapsible
    }

    /// The room over what is in a panel. A sum's own lines stand closer to each other, and lower under the panel's name, than fields do.
    private func panelGap(over at: Int, of entries: [CmsFormDef.Item]) -> CGFloat {
        func isSum(_ entry: CmsFormDef.Item) -> Bool {
            switch entry {
            case .summary: true
            case .input(let name): input(name)?.type == "list"
            case .row, .message, .link, .layout, .setting: false
            }
        }
        guard at > 0 else { return isSum(entries[at]) ? 11 : 9 }
        // A link has a row's height of its own under the total.
        if case .link = entries[at], isSum(entries[at - 1]) { return 3 }
        return isSum(entries[at]) && isSum(entries[at - 1]) ? 5 : 8
    }

    private func cardBanner(_ message: String, retry: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(runtime.theme.formError(runtime.theme.error))
                Text(message)
                    .font(runtime.theme.lettered(.formError, runtime.theme.font(size: 14, weight: .regular)))
                    .foregroundStyle(runtime.theme.formError(runtime.theme.error))
            }
            if let retry {
                Button("Try again", action: retry)
                    .font(runtime.theme.font(size: 14, weight: .semibold))
                    .foregroundStyle(runtime.theme.primary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(runtime.theme.formError(runtime.theme.error).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func cardSectionView(_ section: CmsFormDef.Section, index: Int) -> some View {
        let visibleEntries = section.items.filter { isEntryVisible($0) }
        if visibleEntries.count == 1, case .input(let name) = visibleEntries[0],
           let input = input(name), CmsActionForm.control(for: input) == .date, let key = input.dateChoicesFrom {
            if let choices = CmsDateChoices(recordValues[key]) {
                CmsDateChoicesView(choices: choices, theme: theme, title: input.displayLabel,
                                   selected: hasDate(name) ? dateBinding(name).wrappedValue : nil) { date in
                    dateBinding(name).wrappedValue = date
                }
                .cmsFormBox(name)
            } else {
                cardBanner("No dates are available. Reopen the record to try again.", retry: nil).cmsFormBox(name)
            }
        } else if raisedCards, !visibleEntries.isEmpty, !section.collapsible {
            raisedSection(section, entries: visibleEntries, at: index)
        } else if isProgressBadges, !visibleEntries.isEmpty, !section.collapsible, let heading = section.heading {
            let desc = resolvedSectionDescription(section)
            HStack(alignment: .top, spacing: 12) {
                progressBadge(number: sectionNumber(at: index), done: isSectionDone(section))
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(heading)
                            .font(theme.lettered(.formHeading, theme.font(size: 16, weight: .semibold)))
                            .foregroundStyle(theme.part(.formHeading) ?? theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if let desc {
                            Text(desc)
                                .font(theme.lettered(.formSmallPrint, theme.font(size: 13, weight: .medium)))
                                .foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        if let page = choicePage(section) {
                            choicePageRow(page, index: index)
                        } else {
                            ForEach(Array(visibleEntries.enumerated()), id: \.offset) { _, entry in
                                cardItem(entry).modifier(entryPlace(entry, in: section, at: index))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.paper)
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 5)
            }
        } else if !visibleEntries.isEmpty {
            let open = !collapsed.contains(index)
            let tertiaryInk = theme.textSecondary.opacity(0.75)
            VStack(alignment: .leading, spacing: 12) {
                if let heading = section.heading {
                    if numberedCards && !section.collapsible {
                        CmsSideBySide(spacing: 8) {
                            numberedHeading(heading, index: index).frame(maxWidth: .infinity, alignment: .leading)
                            savedStarts(in: section)
                        }
                    } else if section.collapsible {
                        Button {
                            withAnimation(.snappy) {
                                if open { collapsed.insert(index) } else { collapsed.remove(index) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(heading)
                                    .font(theme.lettered(.formHeading, theme.font(size: 12, weight: .semibold)))
                                    .foregroundStyle(theme.formHeading(theme.textSecondary))
                                Spacer()
                                if !open, let summary = collapsedSummary(for: section) {
                                    Text(summary)
                                        .font(theme.font(size: 12, weight: .regular))
                                        .foregroundStyle(tertiaryInk)
                                        .lineLimit(1)
                                }
                                Image(systemName: open ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(tertiaryInk)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isHeader)
                    } else {
                        Text(heading)
                            .font(theme.lettered(.formHeading, theme.font(size: 12, weight: .semibold)))
                            .foregroundStyle(theme.formHeading(theme.textSecondary))
                    }
                    if open, let desc = resolvedSectionDescription(section) {
                        Text(desc)
                            .font(theme.lettered(.formSmallPrint, theme.font(size: 13, weight: .regular)))
                            .foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if open {
                    if let page = choicePage(section) {
                        choicePageRow(page, index: index)
                    } else if singleFields {
                        singleFields(visibleEntries, of: section, at: index)
                    } else {
                        ForEach(Array(visibleEntries.enumerated()), id: \.offset) { _, entry in
                            cardItem(entry).modifier(entryPlace(entry, in: section, at: index))
                        }
                    }
                }
            }
            // The one card a form is stands as far from its fields as one with panels does.
            .padding(form?.style == "singleCard" ? 24 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: numberedCards ? 12 : 16, style: .continuous)
                    .fill(theme.paper)
                    .shadow(color: .black.opacity(numberedCards || (form?.style != "singleCard" && theme.pageIsPaper) ? 0.08 : 0), radius: 10, y: 5)
            }
        }
    }

    /// The form is one card with its fields straight on it, no panels.
    private var singleFields: Bool { form?.style == "singleCard" && !panelSections && !hasSteps }

    /// The fields of such a card. Each stands with what belongs to it, its name, its small print and the line under it, and a good step
    /// from the next. Rows with their answers opposite are a list, and stay as close as a list's.
    private func singleFields(_ entries: [CmsFormDef.Item], of section: CmsFormDef.Section, at index: Int) -> some View {
        func field(_ at: Int) -> CmsActionInputDef? {
            guard entries.indices.contains(at), case .input(let name) = entries[at] else { return nil }
            return input(name)
        }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.offset) { at, entry in
                VStack(alignment: .leading, spacing: 6) {
                    cardItem(entry)
                    if at + 1 < entries.count, field(at)?.look == "compactCapsule" { CmsFormLine(theme: theme) }
                }
                .modifier(entryPlace(entry, in: section, at: index))
                .padding(.top, at == 0 ? 0 : field(at - 1)?.look == "valueRow" ? 12 : 24)
            }
        }
    }

    /// Shown over the page: a sheet, or a list item's own form, which its list presents as one.
    private var inSheet: Bool { presentation == .sheet || localEditor != nil }

    /// Card groups can put their heading on the page and reserve the
    /// raised surface for the editable values. Keep the same field paths.
    @ViewBuilder
    private func raisedSection(_ section: CmsFormDef.Section, entries: [CmsFormDef.Item], at place: Int) -> some View {
        let words = resolvedSectionDescription(section)
        // On its card and not over it: one with words under it, a step's, and the first under a page's header, which that card cuts into.
        // Where that first one has a heading, the form's others have theirs where it does: one form had headings of two kinds.
        let first = mastheadCardFill == nil ? nil : firstSection
        let isOnCard = headingsInside || ringed || hasSteps || words != nil || place == first || first.flatMap { form?.sections[$0].heading } != nil
        // A message on its own is a line between the cards, and some lists draw each item as a card.
        let bare = entries.allSatisfy { if case .message = $0 { return true } else { return drawsCards($0) } }
        let sheet = inSheet
        let listed = listedLast(entries)
        VStack(alignment: .leading, spacing: sheet ? 8 : 12) {
            if !isOnCard, let heading = section.heading {
                raisedHeading(heading, size: 13, weight: sheet ? .semibold : .regular)
                    .padding(.horizontal, 4).padding(.top, sheet ? 8 : 10)
            }
            HStack(alignment: .top, spacing: 18) {
                if ringed, !bare, section.heading != nil {
                    progressBadge(number: sectionNumber(at: place), done: isSectionDone(section)).padding(.top, 1)
                }
                // A step asks few things, and they stand further apart.
                VStack(alignment: .leading, spacing: hasSteps ? 20 : 12) {
                    if isOnCard, section.heading != nil || words != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            if let heading = section.heading {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    raisedHeading(heading, size: smallHeadings ? 14 : 17, weight: .semibold, onCard: !smallHeadings)
                                    if let help = named(by: section)?.helpAction { CmsHelpMark(help: help, label: heading, theme: runtime.theme) }
                                }
                            }
                            if let words {
                                Text(words)
                                    .font(theme.lettered(.formSmallPrint, theme.font(size: 13, weight: .regular)))
                                    .foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if let page = choicePage(section) {
                        choicePageRow(page, index: place)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                            if index > 0 && section.dividers { CmsFormLine(theme: theme) }
                            // Each in a layer of its own, and the buttons below in theirs: the optimised build gives up
                            // on a card's type with the types of everything that may be on it inside it.
                            FormLayer {
                                AnyView(Group {
                                    if self.drawsCards(entry) { self.cardItem(entry) } else { self.cardItem(entry).padding(.horizontal, bare ? 4 : 0) }
                                }
                                .modifier(self.entryPlace(entry, in: section, at: place))
                                .padding(.top, self.nudge(over: index, of: entries)))
                            }
                            .environment(\.cmsSuggestionsApart, listed != nil && index == entries.count - 1)
                        }
                    }
                    if raisedHoldsSave, place == cardWithButtons { FormLayer { AnyView(self.heldButtons) } }
                }
                .environment(\.cmsEvenFields, !hasSteps)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .modifier(CmsRaisedCard(theme: theme, inset: bare ? nil : sheet || headingsInside || hasSteps ? 16 : 20))
            if let listed {
                VStack(alignment: .leading, spacing: 3) {
                    CmsSuggestionRows(theme: theme, title: listed.suggestionsTitle, suggestions: textSuggestions(for: listed), onCard: true) {
                        textBinding(listed.name).wrappedValue = $0
                    }
                }
                .disabled(loading)
                .modifier(CmsRaisedCard(theme: theme, inset: sheet || headingsInside || hasSteps ? 16 : 20))
            }
        }
        .padding(.top, standsApart(section, entries) ? 8 : 0)
    }

    /// The field that ends a raised card with a list of suggestions, which then has a card of its own under it.
    private func listedLast(_ entries: [CmsFormDef.Item]) -> CmsActionInputDef? {
        guard readOnly == nil, case .input(let name)? = entries.last, let input = input(name), input.suggestionStyle == "list", !shut(input),
              CmsActionForm.control(for: input) == .text, !textSuggestions(for: input).isEmpty else { return nil }
        return input
    }

    /// What an entry on a raised card is, for how far it stands from the one over it.
    private enum Standing { case line, tick, other }
    private func standing(_ entry: CmsFormDef.Item) -> Standing {
        switch entry {
        case .input(let name):
            guard let field = input(name) else { return .other }
            return field.look == "underline" ? .line : field.look == "checkbox" && CmsActionForm.control(for: field) == .toggle ? .tick : .other
        case .link(let link): return link.look == "field" ? .line : .other
        // Two of them side by side, as a first and a last day.
        case .row(let names): return names.allSatisfy { ["underline", "picture"].contains(input($0)?.look) } ? .line : .other
        case .summary, .message, .layout, .setting: return .other
        }
    }

    /// Answers over a line are evenly apart, 80 points from line to line, and ticks that belong together closer: what each needs over the card's own gap.
    private func nudge(over at: Int, of entries: [CmsFormDef.Item]) -> CGFloat {
        guard at > 0, !hasSteps else { return 0 }
        switch (standing(entries[at - 1]), standing(entries[at])) {
        case (.line, .line): return 6
        case (.tick, .tick): return -3
        default: return 0
        }
    }

    /// The first field of a raised card, where it has the heading's own name: it is said once, in the heading, with the field's help beside it.
    private func named(by section: CmsFormDef.Section) -> CmsActionInputDef? {
        guard raisedCards, let heading = section.heading, case .input(let name)? = section.items.first,
              let field = input(name), field.displayLabel == heading else { return nil }
        return field
    }
    private func isNamedByHeading(_ name: String) -> Bool { raisedCards && form?.sections.contains { named(by: $0)?.name == name } == true }

    /// A tick alone on its card is a question of its own, set a little apart from the cards above it.
    private func standsApart(_ section: CmsFormDef.Section, _ entries: [CmsFormDef.Item]) -> Bool {
        guard section.heading == nil, entries.count == 1, case .input(let name) = entries[0], let field = input(name)
        else { return false }
        return field.look == "checkbox" && CmsActionForm.control(for: field) == .toggle
    }

    /// A raised form's list whose items are cards of their own stands on the page, not in a card.
    private func drawsCards(_ entry: CmsFormDef.Item) -> Bool {
        guard raisedCards, case .input(let name) = entry, let editor = input(name)?.listEditor else { return false }
        return listFields[editor]?.drawsCards == true
    }

    /// A receipt's lines, without those a list beside it shows itself.
    private func receipt(_ lines: [CmsFormDef.Line]) -> [CmsFormValues.SummaryLine] {
        values.summary(lines.filter { line in
            guard let editor = line.unlessListed.flatMap(input)?.listEditor else { return true }
            return listFields[editor]?.listsLines != true
        })
    }

    /// On its card it is a heading as on any other form (`form.heading`); `form.raised.heading` is for one on the page, and for the small
    /// ones of a form that puts them all on its cards.
    private func raisedHeading(_ heading: String, size: CGFloat, weight: Font.Weight, onCard: Bool = false) -> some View {
        let theme = onCard ? runtime.theme : theme
        return Text(heading)
            .font(theme.lettered(.formHeading, theme.font(size: size, weight: weight)))
            .foregroundStyle(theme.formHeading(onCard ? theme.textPrimary : theme.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// The first of the form's sections that is on the page now.
    private var firstSection: Int? {
        form?.sections.indices.first { at in
            guard let section = form?.sections[at] else { return false }
            return summaryVisible(section) && section.items.contains(where: isEntryVisible)
        }
    }

    /// What ends it all (`look: "destructive"`) is under the form's buttons, where those are on the page with its cards.
    private var endsUnderButtons: Bool { isCardStyle && inlineSave && !inline }
    private var endings: [CmsFormDef.Link] {
        guard endsUnderButtons, loaded, readOnly == nil, !reviewing, reviewItem == nil else { return [] }
        return form?.links.filter { $0.look == "destructive" && shows($0) } ?? []
    }
    /// Cancel and Save on the last raised card, and under them what ends it all.
    private var heldButtons: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showSubmit { submitRow }
            if !endings.isEmpty { endingRows.padding(.top, -6).padding(.bottom, -13) }
        }
        .padding(.top, 18)
    }
    @ViewBuilder
    private var endingRows: some View {
        ForEach(Array(endings.enumerated()), id: \.offset) { _, link in linkRow(link) }
    }

    /// The last of them that is a raised card (`cardSectionView`): one that folds, or that offers a payday's dates, is drawn another way, and a form that
    /// ended in one had no Cancel and no Save. What ends it all goes with the buttons, so where that is written says nothing of where they are (and to
    /// ask whether it is there is to ask this again).
    private var cardWithButtons: Int? {
        form?.sections.indices.last { at in
            guard let section = form?.sections[at], !section.collapsible, summaryVisible(section) else { return false }
            let entries = section.items.filter { !$0.endsForm && isEntryVisible($0) }
            return !entries.isEmpty && !offersDates(entries)
        }
    }

    /// A section that is one day out of a few the record offers.
    private func offersDates(_ entries: [CmsFormDef.Item]) -> Bool {
        guard entries.count == 1, case .input(let name) = entries[0], let input = input(name) else { return false }
        return CmsActionForm.control(for: input) == .date && input.dateChoicesFrom != nil
    }

    private func summaryVisible(_ section: CmsFormDef.Section) -> Bool {
        guard let rule = section.summaryWhen, panelSections || section.items.allSatisfy({
            if case .summary = $0 { return true }
            return false
        }) else { return true }
        return CmsFormSteps.holds(rule, showValues[rule.input])
    }

    private func isEntryVisible(_ entry: CmsFormDef.Item) -> Bool {
        if readOnly != nil { return true } // Already filtered to available values.
        switch entry {
        case .input(let name):
            guard let inp = input(name) else { return false }
            return inp.hidden != true && !hiddenNow.contains(name) && !CmsActionForm.asksNothing(inp, showValues)
        case .row(let names):
            return names.compactMap(input).contains { $0.hidden != true && !hiddenNow.contains($0.name) }
        case .summary:
            return true
        case .link(let link):
            return shows(link) && !(entry.endsForm && endsUnderButtons)
        case .message(let kind):
            return message(kind) != nil
        case .layout(let node):
            return CmsPrimitiveTree.hasSomething(in: node, row: values.row)
        case .setting:
            return readOnly == nil
        }
    }

    /// One of the phone's own settings among the fields, kept as it is chosen. The card or the panel it stands on is the form's.
    private func settingOnForm(_ setting: [String: CmsJSON]) -> some View {
        var props = setting
        if let item = setting.string("itemId") { props["itemId"] = .string(values.fill(item)) }
        return CmsDeviceSettingBlockView(block: CmsBlock(id: "form.setting", type: "deviceSetting", props: props))
            .environmentObject(runtime)
            .environment(\.cmsSettingOnCard, true)
    }

    /// A layout of the site's own among the fields, drawn from what the form holds now. The fields are what is pressed.
    private func layoutOnForm(_ node: CmsJSON) -> some View {
        CmsPrimitiveTree(tree: node, row: values.row) { _, _ in }
            .environmentObject(runtime)
            .allowsHitTesting(false)
            .cmsInspectorID("Cms.recordForm.layout")
    }

    /// What a folded panel says beside its name, where it has words for being empty (`collapsedHint`): what was written in it, and how many files it has.
    private func foldedWords(_ section: CmsFormDef.Section) -> String? {
        guard let hint = section.collapsedHint else { return nil }
        var said: [String] = []
        for case .input(let name) in section.items {
            if case .text(let words)? = draft[name], case let words = words.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty { said.append(words) }
            let files = input(name)?.attachments.map(filesKept) ?? 0
            if files > 0 { said.append(files == 1 ? "1 file" : "\(files) files") }
        }
        return said.isEmpty ? hint : said.joined(separator: " · ")
    }

    private func filesKept(_ spec: CmsInputAttachments) -> Int {
        var count = 0
        #if os(iOS)
        count = waitingFiles.count
        #endif
        if let params = attachmentParams(spec), case .ok(let kept) = runtime.optionList(spec.querySlug, params: params) { count += kept.rows.count }
        return count
    }

    private func collapsedSummary(for section: CmsFormDef.Section) -> String? {
        let names = section.items.flatMap { item -> [String] in
            switch item {
            case .input(let n): return [n]
            case .row(let row): return row
            case .summary, .message, .link, .layout, .setting: return []
            }
        }
        var bits: [String] = []
        for name in names {
            guard let inp = input(name), inp.hidden != true, !hiddenNow.contains(name) else { continue }
            switch draft[name] {
            case .tags(let items)? where !items.isEmpty:
                bits.append("\(items.count) \(inp.displayLabel.lowercased())")
            case .text(let s)? where !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                bits.append(inp.displayLabel)
            case .bool(true)?, .preserved?:
                bits.append(inp.displayLabel)
            case .list(let items, _)? where !items.isEmpty:
                bits.append("\(items.count) \(inp.displayLabel.lowercased())")
            default:
                break
            }
        }
        if !bits.isEmpty { return bits.prefix(3).joined(separator: " · ") }
        return section.collapsedHint
    }

    /// Keeps the form's values as a copy, unless they are one already.
    @ViewBuilder
    private func presetFooter(_ presets: CmsFormPresets) -> some View {
        let checks = footChecks?.inputs ?? []
        let kept = presetSave.flatMap { save in
            save.spec.showWhen.map { CmsFormSteps.holds($0, showValues[$0.input] ?? .string(values.text($0.input, format: nil))) } != false
                && selectedPreset?.values != presets.values(inputs, draft: draft) ? save : nil
        }
        if kept != nil || !checks.isEmpty {
            VStack(spacing: 0) {
                CmsFormLine(theme: theme, isStrong: true)
                ForEach(checks) { self.field($0) }
                if let kept { CmsPresetSaveButton(spec: kept.spec, theme: theme) { keepingPreset = true } }
            }
            .padding(.horizontal, 24).padding(.top, 25)
            .cmsSheet(isPresented: $keepingPreset) {
                if let target = kept?.mutation {
                    let fields = target.action?.inputs ?? [], names = Set(fields.map(\.name))
                    CmsRecordFormSheet(runtime: runtime, mutation: target, inputs: fields,
                                       values: CmsFormPresets.values(inputs.filter { names.contains($0.name) }, draft: draft),
                                       onSave: { await keepPreset(target, params: $0) })
                }
            }
        }
    }

    /// The tick boxes that end a form of panels one can keep to use again. They stand with that, under the form's line: each is about the whole of it, as
    /// that is. The section they are, and those of them there are to see.
    private var footChecks: (section: Int, inputs: [CmsActionInputDef])? {
        guard panelSections, loaded, !reviewing, presets?.save != nil, let form, let last = form.sections.last else { return nil }
        let boxes = form.endingBoxes(inputs)
        return boxes.isEmpty ? nil : (form.sections.count - 1, summaryVisible(last) ? boxes.filter { isEntryVisible(.input($0.name)) } : [])
    }

    private func keepPreset(_ target: CmsMutationDef, params: [String: CmsJSON]) async -> String? {
        switch await runtime.runMutationResult(target.slug, params: params) {
        case .failure(let refusal): return refusal.message
        case .success(let result):
            guard let presets else { return nil }
            if let id = result?.objectValue?["id"].map({ CmsCards.text($0) }), !id.isEmpty {
                selectedPreset = (id, presets.values(inputs, draft: draft))
            }
            if presets.beside != nil, let list = presetParams { runtime.ensureOptionList(presets.querySlug, params: list, reload: true) }
            if let message = target.successMessage { runtime.showNotice(message) }
            return nil
        }
    }

    /// False when the copy no longer fits this form.
    private func pickPreset(_ item: CmsFormPreset, on day: Date, from presets: CmsFormPresets) -> Bool {
        guard let filling = presets.filling(item.row, on: day, inputs: inputs) else { return false }
        for (name, value) in filling.choices.sorted(by: { $0.key < $1.key }) {
            guard let field = input(name), let query = field.optionsQuery,
                  choiceRows(field)?.contains(where: { $0[query.valueColumn].map { CmsCards.text($0) } == value }) == true else { continue }
            set(name, .text(value))
        }
        draft.merge(filling.draft) { _, new in new }
        selectedPreset = (item.id, presets.values(inputs, draft: draft))
        failure = nil
        if let names = presets.privateFills, !names.isEmpty {
            Task {
                let text = await runtime.privateValues(presets.querySlug, row: item.row)
                guard selectedPreset?.id == item.id, selectedPreset?.values == presets.values(inputs, draft: draft) else { return }
                for name in names { draft[name] = .text(text?.string(name) ?? "") }
                selectedPreset = (item.id, presets.values(inputs, draft: draft))
            }
        }
        return true
    }

    private func presetDay(_ presets: CmsFormPresets) -> Date {
        if case .date(let day?)? = draft[presets.day] { return day }
        if let key = input(presets.day)?.pickerDayFrom, let text = recordValues.string(key),
           let day = CmsDateSets.date(text) { return day }
        return Date()
    }

    @ViewBuilder
    private func fieldWithPresets(_ field: CmsActionInputDef, presets: CmsFormPresets) -> some View {
        let choices = presetOptions
        if choices.isEmpty {
            self.field(field)
        } else {
            let stacked = presetTextSize > .xLarge
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                 : AnyLayout(HStackLayout(spacing: 8))
            layout {
                self.field(field, sharesRow: !stacked)
                CmsPresetPicker(label: presets.label, day: presets.dayLabel ?? "Date", theme: theme, options: choices,
                                selected: selectedPreset?.values == presets.values(inputs, draft: draft) ? selectedPreset?.id : nil,
                                initialDay: presetDay(presets)) { pickPreset($0, on: $1, from: presets) }
                // Let short labels hug their content. A long preset name must
                // still leave room to identify the selected choice.
                .frame(maxWidth: stacked ? nil : 144)
                .fixedSize(horizontal: !stacked, vertical: true)
                .disabled(loading)
            }
        }
    }

    /// Share the control faces with the editor. Limit the immutable path to
    /// display-only content so no choice loader, picker or text binding is made.
    @ViewBuilder
    private func recordedField(_ field: CmsActionInputDef, in record: CmsReadOnlyRecord) -> some View {
        let control = CmsActionForm.control(for: field)
        if let rows = record.receipts[field.name] {
            ForEach(rows.indices, id: \.self) { index in
                CmsAmountLine(name: rows[index].name, detail: nil, amount: rows[index].amount,
                              editable: false, theme: theme)
                    .accessibilityElement(children: .combine)
                    .cmsInspectorID("Cms.amountList.line")
            }
        } else if control == .choice, CmsActionForm.choiceStyle(field, themeInputs: runtime.themeConfig?.inputs) == "dropdown" {
            let choice = record.choice(field)
            CmsDropdownChoice(runtime: runtime, label: field.displayLabel, options: [choice], picture: nil,
                              allowsNone: false, selection: .constant(choice.value),
                              compact: field.look == "compact" || field.look == "compactCapsule",
                              capsule: field.look == "capsule" || field.look == "compactCapsule",
                              underlined: field.look == "underline", readOnly: true)
                .cmsInspectorID("Cms.recordForm.choice")
        } else if control == .multiline && field.look == "compact" {
            compactMultiline(field)
        } else if control == .file {
            #if os(iOS)
            CmsFileAnswerField(runtime: runtime, input: field, answer: .constant(CmsActionForm.fileAnswer(record.values.draft[field.name])))
                .disabled(true)
            #endif
        } else if control == .rating || control == .location {
            #if os(iOS)
            let held = Binding.constant(record.values.text(field.name, format: nil))
            if control == .rating { CmsRatingField(theme: theme, input: field, text: held).disabled(true) }
            else { CmsPlaceField(theme: theme, input: field, text: held, fixed: true) }
            #endif
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(field.displayLabel).font(theme.lettered(.formLabel, theme.font(.subheadline))).foregroundStyle(theme.formLabel(theme.textSecondary))
                if field.type == "timestamp", record.values.moment(field.name) != nil {
                    Text(record.values.text(field.name, format: "HH:mm")).font(theme.font(.title3, weight: .medium)).monospacedDigit()
                    Text(record.values.text(field.name, format: field.detail ?? "d MMM yyyy")).font(theme.font(.subheadline))
                } else {
                    Text(record.displayText(field)).font(theme.lettered(.formValue, theme.font(.body, weight: .medium)))
                }
            }
            .foregroundStyle(theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func cardItem(_ entry: CmsFormDef.Item) -> some View {
        switch entry {
        case .input(let name):
            if let readOnly {
                if let field = readOnly.fields[name] { recordedField(field, in: readOnly).cmsFormBox(name) }
            } else if let input = input(name), input.hidden != true, !hiddenNow.contains(name) {
                Group {
                    if let presets, name == presets.beside {
                        fieldWithPresets(input, presets: presets)
                    } else {
                        field(input)
                    }
                }
                // A second line in it, such as a role, is taken from the room round the row: what follows stays where it was.
                .fixedSize(horizontal: false, vertical: keepsRowHeight(input))
                .frame(height: keepsRowHeight(input) ? capsuleRow : nil)
                .cmsFormBox(name)
                .id(Self.place(name))
                // Over a line it is a typed field's hint, or the list's own; a dropdown has no place for it but under the line.
                if let rawDesc = input.description, !rawDesc.isEmpty,
                   input.look != "underline" || (input.choiceStyle == "dropdown" && CmsActionForm.control(for: input) == .choice),
                   input.choicePresentation != "fullScreen",
                   ![.multiline, .markdown].contains(CmsActionForm.control(for: input)) {
                    let filled = rawDesc.contains("{") ? values.fill(rawDesc) : rawDesc
                    let trimmed = filled.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        Text(trimmed)
                            .font(theme.lettered(.formHint, theme.font(size: 12, weight: .regular)))
                            .foregroundStyle(theme.formHint(theme.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                            .cmsFormBox(name)
                    }
                }
                if let issue = issue(name) { issueLine(issue) }
            }
        case .row(let names):
            let fields = names.compactMap { readOnly?.fields[$0] ?? input($0) }.filter { $0.hidden != true }
            let row = fields.filter { readOnly != nil || !hiddenNow.contains($0.name) }
            if !row.isEmpty, readOnly == nil, row.allSatisfy({ $0.type == "boolean" && $0.look == "circle" }) {
                CmsCircleChoices(theme: theme, items: row.map { field in
                    let binding = boolBinding(field.name)
                    return .init(id: field.name, label: field.displayLabel, selected: binding.wrappedValue) {
                        binding.wrappedValue.toggle()
                    }
                })
                .disabled(loading)
            } else if readOnly == nil, row.contains(where: { $0.look == "picture" }) {
                besidePicture(row)
                ForEach(row.compactMap { issue($0.name) }, id: \.self) { issueLine($0) }
            } else if !row.isEmpty {
                let spacing: CGFloat = 10
                let stackTiles = presetTextSize.isAccessibilitySize && fields.contains { ["timestamp", "date"].contains($0.type) }
                let layout = stackTiles ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
                layout {
                    // Keep the start and end controls in place as the duration tile appears.
                    ForEach(fields) { field in
                        if readOnly != nil || !hiddenNow.contains(field.name) { tile(field).cmsFormBox(field.name).id(Self.place(field.name)) }
                        else if field.durationTile != nil && !stackTiles {
                            Color.clear.frame(height: tileHeight).accessibilityHidden(true)
                        }
                    }
                }
                if readOnly == nil, let open = row.first(where: { $0.name == inlineDate }) {
                    CmsInlineDatePicker(label: open.displayLabel, selection: dateBinding(open.name), lower: lowerBound(open),
                                        dateOnly: CmsActionForm.control(for: open) == .date, timeOnly: open.asksTimeOnly)
                }
                if readOnly == nil {
                    ForEach(row.filter { $0.type == "list" && $0.durationTile == nil }) { listItems($0).cmsFormBox($0.name) }
                    ForEach(row.compactMap { issue($0.name) }, id: \.self) { issueLine($0) }
                }
            }
        case .summary(let lines, let total):
            VStack(alignment: .leading, spacing: panelSections ? 4 : 8) {
                ForEach(Array(receipt(lines).enumerated()), id: \.offset) { _, line in summaryLine(line, bold: false) }
                if let total, let shown = values.summary([total]).first {
                    if (inCardSave || singleFields) && reviewItem == nil && lines.isEmpty && total.input == nil && total.detail == nil {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shown.label).font(theme.lettered(.formHeading, theme.font(.subheadline, weight: .semibold))).cmsFormHeading(theme)
                            Text(shown.amount).font(theme.font(.title2, weight: .bold)).foregroundStyle(theme.primary)
                        }
                        .opacity(canTapSave ? 1 : 0.45)
                        .cmsInspectorID("Cms.recordForm.total")
                        CmsFormLine(theme: theme)
                    } else {
                        CmsFormLine(theme: theme, isStrong: true)
                        summaryLine(shown, bold: true)
                    }
                }
            }
        case .message(let kind):
            if let message = message(kind) { messageText(message) }
        case .link(let link):
            linkRow(link)
        case .layout(let node):
            layoutOnForm(node)
        case .setting(let setting):
            settingOnForm(setting)
        }
    }

    private func messageText(_ message: (text: String, refused: Bool)) -> some View {
        Text(message.text)
            .font(theme.lettered(message.refused ? .formError : .formSmallPrint, theme.font(size: 13, weight: .regular)))
            .foregroundStyle(message.refused ? theme.formError(theme.error) : theme.formSmallPrint(theme.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cmsInspectorID("Cms.recordForm.feedback")
    }

    /// Closes the form, unsaved, and opens a page on a record. What was typed here is dropped, as Cancel drops it.
    private func leave(for page: String, query: String?, params: [String: CmsJSON]?) {
        close()
        if let query, let params { runtime.setSelectedRows(query, rows: [params]) }
        runtime.navigate(toPage: page)
    }

    /// Another form, filled from this one, which is there as it was to come back to. Only a sheet makes way, for a page: a page can't
    /// come up over it.
    private func open(_ form: CmsRowFormSpec) {
        guard let next = CmsRecordFormRequest.linked(form, from: values, record: recordValues, runtime: runtime) else { return }
        if presentation == .sheet, CmsRecordFormPresenter.isPage(next, runtime: runtime) {
            leadsTo = next
            close()
        } else {
            linked = next
        }
    }

    /// An action works from the record as it is saved, so a link to one waits until everything on the form is. One still under
    /// review isn't saved yet.
    private func shows(_ link: CmsFormDef.Link) -> Bool {
        if let when = link.when, !CmsFormSteps.holds(when, showValues[when.input]) { return false }
        guard let slug = link.run else {
            guard let form = CmsRowFormSpec(link.open?.form) else { return true }
            return loaded && runtime.mutationDefs[form.mutationSlug]?.action?.enabled == true
        }
        return loaded && !dirty && !reviewing && !asItCame && updates?.review == nil && runtime.mutationDefs[slug]?.action?.enabled == true
    }

    private func follow(_ link: CmsFormDef.Link) {
        if let need = CmsNeed(link.needs), !runtime.allows(need, row: recordValues, then: nil, query: nil) { return }
        guard let slug = link.run, let target = runtime.mutationDefs[slug] else {
            if let form = CmsRowFormSpec(link.open?.form) { open(form) }
            else if let copy = link.open?.copy.map(values.fill), !copy.isEmpty {
                CmsClipboardHelper.copy(copy)
                runtime.showNotice(link.open?.message.map(values.fill) ?? "Copied")
            } else if let open = link.open, let page = open.page { leave(for: page, query: open.query, params: open.params) }
            return
        }
        let inputs = target.action?.inputs ?? [], given = (link.inputs ?? [:]).mapValues { CmsJSON.string(values.fill($0)) }
        let params = CmsActionForm.typedParams(inputs, values: CmsActionForm.validate(inputs, draft: CmsActionForm.draft(inputs, values: given)).values)
        runAction { _ in
            switch await runtime.runMutation(slug, params: params) {
            case .done(_, let text):
                runtime.showNotice(text)
                return nil
            case .failed(let refusal): return refusal
            }
        }
    }

    /// The record of the form a link opens, where that reads its own.
    private func linkedRecord(_ link: CmsFormDef.Link) -> (slug: String, params: [String: CmsJSON])? {
        guard let load = CmsRowFormSpec(link.open?.form)?.load else { return nil }
        return (load.querySlug, CmsRecordFormRequest.params(load, row: CmsRecordFormRequest.row(from: values, record: recordValues)).mapValues(CmsJSON.string))
    }

    /// What a link says, or nil while that is still being read.
    private func words(_ link: CmsFormDef.Link) -> String? {
        guard let record = linkedRecord(link) else { return link.detail.map(values.fill) ?? "" }
        return Self.words(link.detail ?? "", from: runtime.optionList(record.slug, params: record.params))
    }

    /// A line over another form's record, as a card's is over its row.
    static func words(_ template: String, from record: CmsRuntime.QueryState) -> String? {
        guard case .ok(let read) = record else { return nil }
        return CmsListRowLayout.fill(template, row: read.rows.first ?? [:]) { CmsCards.presentation($0, columns: []) } ?? ""
    }

    private func linkRow(_ link: CmsFormDef.Link) -> some View {
        let record = linkedRecord(link)
        return linkButton(link, words: words(link))
            .task(id: record.map { String(runtime.optionListGeneration) + ":" + CmsRuntime.optionListKey($0.slug, params: $0.params) }) {
                if let record { runtime.ensureOptionList(record.slug, params: record.params) }
            }
    }

    @ViewBuilder
    private func linkButton(_ link: CmsFormDef.Link, words: String?) -> some View {
        let detail = words ?? ""
        switch link.look {
        case "field":
            let empty = words?.isEmpty == true ? link.placeholder : nil
            Button { follow(link) } label: {
                CmsUnderlinedValue(theme: theme, label: link.title, value: empty ?? (detail.isEmpty ? " " : detail),
                                   tint: empty == nil ? theme.formValue(theme.accent) : theme.formHint(theme.textSecondary),
                                   mark: link.open?.copy == nil ? "chevron.right" : "doc.on.doc", lines: nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel((empty ?? detail).isEmpty ? link.title : "\(link.title), \(empty ?? detail)")
            .accessibilityHint(link.open?.copy == nil ? "" : "Copies it")
            .cmsInspectorID("Cms.recordForm.link")
        case "destructive":
            Button(role: .destructive) { follow(link) } label: {
                Text(link.title)
                    .font(theme.lettered(.formAction, theme.font(size: 14, weight: .medium)))
                    .foregroundStyle(theme.error)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cmsInspectorID("Cms.recordForm.link")
        default:
            listRow(link, detail: detail)
        }
    }

    private func listRow(_ link: CmsFormDef.Link, detail: String) -> some View {
        // One that runs an action has the look of the form's own "＋ Add"; one that opens a page, that of a row in a list.
        let runs = link.run != nil
        return Button { follow(link) } label: {
            HStack(spacing: runs ? 8 : 12) {
                if let symbol = CmsNavIcon.symbol(for: link.icon) {
                    Image(systemName: symbol)
                        .font(.system(size: runs ? 15 : 18, weight: runs ? .medium : .semibold)) // theme-exempt: an SF Symbol's size, not text
                        .foregroundStyle(runs ? theme.formAction(theme.accent) : theme.primary)
                        .frame(width: runs ? nil : 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title)
                        .font(runs ? theme.lettered(.formAction, theme.font(size: 14, weight: .medium)) : theme.font(size: 16, weight: .semibold))
                        .foregroundStyle(runs ? theme.formAction(theme.accent) : theme.textPrimary)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(theme.lettered(.formHint, theme.font(size: 13, weight: .regular)))
                            .foregroundStyle(theme.formHint(theme.textSecondary))
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: runs ? 11 : 13, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: runs ? 44 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cmsInspectorID("Cms.recordForm.link")
    }

    // MARK: Steps

    /// The step's progress (a bar, "Step 2 of 4" or nothing), its title, its
    /// question big and its description.
    private func stepHeader(_ step: CmsFormSteps.VisibleStep, position: Int, count: Int) -> some View {
        let progress = CmsFormSteps.progress(position + 1, of: count)
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                switch form?.progress ?? "bar" {
                case "none":
                    EmptyView()
                case "count":
                    Text(progress.text).font(theme.lettered(.formSmallPrint, theme.words(.footnote))).foregroundStyle(theme.formSmallPrint(Color.ripul(.textSecondary)))
                        .cmsInspectorID("Cms.recordForm.stepCount")
                default:
                    ProgressView(value: progress.fraction)
                        .accessibilityLabel(progress.text)
                        .cmsInspectorID("Cms.recordForm.stepProgress")
                }
                if let title = step.step.title, !title.isEmpty {
                    Text(values.fill(title)).font(theme.lettered(.formHeading, theme.words(.footnote, weight: .semibold))).foregroundStyle(theme.formHeading(Color.ripul(.textSecondary)))
                        .modifier(CmsOnBandText(color: bandText))
                }
                if let question = step.step.question, !question.isEmpty {
                    Text(values.fill(question)).font(theme.words(.title2, weight: .bold)).foregroundStyle(theme.ink)
                        .modifier(CmsOnBandText(color: bandText))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .cmsInspectorID("Cms.recordForm.stepQuestion")
                }
                if let description = step.step.description, !description.isEmpty {
                    Text(values.fill(description)).font(theme.lettered(.formSmallPrint, theme.words(.subheadline))).foregroundStyle(theme.formSmallPrint(Color.ripul(.textSecondary)))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .cmsFormPart("steps", step.index)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        }
    }

    /// The step's sections, each holding only the inputs the step asks for
    /// now; inputs no step names follow on the last step.
    @ViewBuilder
    private func stepSections(_ step: CmsFormSteps.VisibleStep) -> some View {
        let asked = askedSections(step)
        ForEach(asked.sections, id: \.offset) { sectionView($0.section, index: stepPlace(step, $0.offset), stepOnBand: bandText != nil) }
        if !asked.rest.isEmpty {
            Section { ForEach(asked.rest, id: \.self) { item(.input($0)) } }.cmsSiteLettering(theme)
        }
    }

    /// Where a section of a step is among all the form's.
    private func stepPlace(_ step: CmsFormSteps.VisibleStep, _ offset: Int) -> Int { 10_000 + step.index * 100 + offset }

    /// The step's sections with what each asks for now, and then the inputs no section names.
    private func askedSections(_ step: CmsFormSteps.VisibleStep) -> (sections: [(offset: Int, section: CmsFormDef.Section)], rest: [String]) {
        // One that is being changed in the editor is there whatever has been answered.
        let asked = Set(step.inputs + (heldInput.map { [$0] } ?? []))
        let laidOut = CmsFormSteps.inputNames(step.step)
        let sections = step.step.sections.enumerated().compactMap { offset, section -> (offset: Int, section: CmsFormDef.Section)? in
            var kept = section
            kept.items = section.items.compactMap { item -> CmsFormDef.Item? in
                switch item {
                case .input(let name): return asked.contains(name) ? item : nil
                case .row(let names):
                    let there = names.filter(asked.contains)
                    return there.isEmpty ? nil : .row(there)
                case .summary, .message, .link, .layout, .setting: return item
                }
            }
            return kept.items.isEmpty ? nil : (offset, kept)
        }
        return (sections, step.inputs.filter { !laidOut.contains($0) })
    }

    /// A tap, including one on the current value after Back, advances exactly
    /// one page in the new visible path. Only an explicit submit can save.
    @ViewBuilder
    private func choiceSteps(_ input: CmsActionInputDef, position: Int) -> some View {
        ForEach(CmsActionForm.resolvedRules(input, showValues).options?.choices ?? [], id: \.value) { option in
            Section { advanceChoice(option, of: input, position: position) }
        }
    }

    private func advanceChoice(_ option: CmsColumnChoice, of input: CmsActionInputDef, position: Int) -> some View {
        Button {
            guard stepPath.count == position else { return }
            set(input.name, .text(option.value))
            if position + 1 < shownSteps.count { stepPath.append(position + 1) }
        } label: {
            HStack(spacing: 8) {
                CmsChoiceRow(option: CmsFormChoice(value: option.value, label: option.label ?? option.value,
                                                  description: option.description, row: [:]),
                             picture: nil, theme: theme, leads: true)
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(theme.textSecondary)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!loaded)
        .cmsInspectorID("Cms.recordForm.advanceChoice")
        .cmsFormBox(input.name)
    }

    /// The button at the step's foot: its `nextLabel` ("Continue"), and on
    /// the last step `form.submitLabel` ("Save"), which runs the mutation.
    private func stepButton(_ step: CmsFormSteps.VisibleStep, position: Int, count: Int) -> some View {
        let last = position >= count - 1
        let blocked = step.step.disableUntilValid && !stepIssues(step).isEmpty
        let label = last ? (form?.submitLabel.flatMap { $0.isEmpty ? nil : $0 } ?? "Save")
                         : (step.step.nextLabel.flatMap { $0.isEmpty ? nil : $0 } ?? "Continue")
        return Button { next(step, position: position, count: count) } label: {
            Group {
                if running && last { ProgressView() } else { Text(label).font(theme.font(.body, weight: .semibold)) }
            }
            .frame(minWidth: inlineStepButton ? 88 : nil, maxWidth: inlineStepButton ? nil : .infinity, minHeight: 32)
        }
        .cmsFormButton(theme, isWide: !inlineStepButton)
        .disabled(!runtime.showsFormsReady && (running || !loaded || blocked))
        .modifier(CmsPieceMark(last ? "save" : "next"))
        .padding(.horizontal, inlineStepButton ? 0 : 20)
        .padding(.vertical, inlineStepButton ? 0 : 12)
        .cmsInspectorID(last ? "Cms.recordForm.submit" : "Cms.recordForm.next")
    }

    private func stepIssues(_ step: CmsFormSteps.VisibleStep) -> Set<String> {
        let check = validation
        return Set(step.inputs).intersection(Set(check.missing).union(check.errors.map(\.field)))
    }

    /// Next: only this step's inputs are checked, by the shared rules; what's
    /// wanting says why beside it. The last step saves.
    private func next(_ step: CmsFormSteps.VisibleStep, position: Int, count: Int) {
        let wanting = stepIssues(step)
        guard wanting.isEmpty else { flagged.formUnion(wanting); return }
        if position >= count - 1 { save() } else { stepPath.append(position + 1) }
    }

    /// Why an input flagged by Next is wanting, while it still is. An amount that can't be read says so at once: it
    /// keeps Save off, and looks right to whoever typed it.
    private func issue(_ name: String) -> String? {
        guard flagged.contains(name) || input(name)?.look == "valueRow" || unread(name) else { return nil }
        let check = validation
        if let error = check.errors.first(where: { $0.field == name }) { return error.message }
        guard flagged.contains(name) else { return nil }
        return check.missing.contains(name) ? CmsActionForm.missing(input(name)?.displayLabel ?? name) : nil
    }

    private func unread(_ name: String) -> Bool {
        guard case .text(let typed)? = draft[name] else { return false }
        return CmsTypedAmount.isUnread(typed, format: input(name)?.validation?.format)
    }

    // MARK: Incremental record updates

    private typealias Fields = [String: CmsActionForm.Draft]

    private func watched(_ fields: Fields) -> Fields {
        guard let updates else { return [:] }
        return fields.filter { updates.watching.contains($0.key) }
    }

    // Do not dispatch partially typed values from a child editor. Closing
    // the editor yields one validated change to the parent form.
    private var watchedDraft: Fields? {
        guard updates != nil, loaded, editingInput == nil, editingItem == nil,
              floatingDate == nil, durationInput == nil, pickingDate == nil else { return nil }
        return watched(draft)
    }

    private func scheduleChange() {
        pendingChange?.cancel()
        guard let updates, let next = watchedDraft, !running,
              next != (acknowledged ?? watched(baseline)) else { return }
        pendingChange = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            guard !Task.isCancelled, !running, next == watchedDraft, !hasDateConflict else { return }
            let check = validation
            guard check.ready else { return }
            // Once a write starts it owns the form until the service has replied.
            // A view disappearing must not cancel a dispatched request.
            pendingChange = nil
            running = true
            restoreRequired = true
            failure = nil
            defer { running = false }
            do {
                let result = try await updates.change(check.values)
                accept(result, restoring: false)
            } catch {
                // Nobody pressed Save, so the line at the page's foot may be out of sight.
                let message = await updates.words(error)
                failure = message
                activeAlert = .changeFailure(message)
            }
        }
    }

    private func refreshAfterUpdate() {
        for slug in mutation.invalidateQueries ?? [] { runtime.invalidate(slug) }
    }

    private func accept(_ result: CmsRecordSource.Receipt, restoring: Bool) {
        if restoring { draft = baseline }
        result.merge(into: &draft, inputs: inputs)
        recordValues.merge(result.fields) { _, new in new }
        receipt = result
        acknowledged = watched(draft)
        if restoring {
            baseline = draft
            restoreRequired = false
        }
        refreshAfterUpdate()
    }

    private func discard(leaving: Bool) {
        guard !running else { return }
        pendingChange?.cancel()
        func finish() {
            if leaving { close(); return }
            draft = baseline
            editingRecord = false
            failure = nil
            flagged.removeAll()
            rangeOverlap = nil
            inlineDate = nil
        }
        guard restoreRequired, let updates else { finish(); return }
        running = true
        failure = nil
        Task { @MainActor in
            defer { running = false }
            do {
                accept(try await updates.restore(), restoring: true)
                finish()
            } catch {
                let message = await updates.words(error)
                failure = message
                activeAlert = .restoreFailure(message)
            }
        }
    }

    // MARK: Saving, deleting, loading

    /// A named list editor submits only on an explicit commit, never while
    /// typing. Keep the committed list visible until the action succeeds.
    private func saveList(_ items: CmsListItems, using save: CmsListSave) {
        guard loaded, !running else { return }
        guard let params = save.params(items) else {
            failure = "Couldn't save these changes. Reopen the record and try again."
            return
        }
        running = true
        failure = nil
        Task {
            defer { running = false }
            switch await runtime.runMutationResult(save.spec.mutationSlug, params: params) {
            case .success(let result):
                if !save.apply(items, result: result, draft: &draft, baseline: &baseline, record: &recordValues) {
                    failure = "The record changed. Reopen it to check the latest version."
                }
            case .failure(let refusal):
                failure = refusal.message
            }
        }
    }

    private func save() {
        guard readOnly == nil, loaded, !running, !reviewing, !hasDateConflict else { return }
        if !hasSteps, let message = validation.missingEndAlert(inputs) {
            activeAlert = .timeIssue(message)
            return
        }
        // `fromComputed`: the computed value goes in its input at save when ready.
        for input in inputs {
            guard let name = input.fromComputed else { continue }
            if case .value(let v) = values.state(name) {
                draft[input.name] = .text(v.text ?? "")
            }
        }
        let check = validation
        guard check.ready else {
            explain(check)
            if let computedErr = check.errors.first(where: { err in inputs.contains { $0.name == err.field && $0.fromComputed != nil } }) {
                failure = computedErr.message
            } else if hasSteps {
                failure = "Some answers in earlier steps need a look."
            }
            return
        }
        for rule in form?.requireAny ?? [] {
            let satisfied = rule.fields.contains { name in
                switch check.values[name] {
                case .bool(let b)?: return b
                case .string(let s)?: return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                case .number(let n)?: return n > 0
                default: return false
                }
            }
            if !satisfied {
                failure = rule.message
                return
            }
        }
        for field in inputs where field.timeRanges?.overlapTitle != nil && !hiddenNow.contains(field.name) {
            if let title = field.timeRanges?.overlapTitle,
               let clash = CmsTimeRanges.firstOverlap(CmsActionForm.listItems(draft[field.name])) {
                rangeOverlap = (field.name, title, clash)
                activeAlert = .rangeOverlap(title: title, message: clash.message)
                return
            }
        }
        submit(check.values)
    }

    /// Validate a copy so a rejected restore or a cancelled confirmation
    /// keeps the original selection when opening the editor.
    private func restoreDate(_ review: CmsDateReview) {
        guard !running, loaded, !hiddenNow.contains(review.field), canTapSave else { return }
        var restored = draft
        restored[review.field] = .date(review.original.date)
        let check = CmsActionForm.validate(inputs, draft: restored, computedStates: values.computedStates)
        guard check.ready else {
            failure = check.errors.first?.message ?? "Open the date editor to check this date."
            return
        }
        submit(check.values)
    }

    private func submit(_ values: [String: CmsJSON]) {
        if let rule = (form?.confirmOnSubmit ?? []).first(where: { values[$0.field] == $0.equals }) {
            pendingChange?.cancel()
            activeAlert = .confirmRule(values: values, rule: rule)
            return
        }
        proceedSubmit(values)
    }

    private func proceedSubmit(_ values: [String: CmsJSON]) {
        if let localEditor {
            guard localEditor.check(values).canSave else { return }
            run(values)
            return
        }
        // Never write independently saved lists again with a sibling edit.
        let params = CmsListSave.parentParams(inputs, values: values, updates: updates)
        if let saveQuestion {
            pendingChange?.cancel()
            activeAlert = .confirmSave(params: params, saveQuestion)
        } else { run(params) }
    }

    private var rangeField: CmsActionInputDef? {
        inputs.first { $0.timeRanges?.batch != nil && !hiddenNow.contains($0.name) }
    }

    private var rangeRequest: CmsRangeRequest? {
        guard let field = rangeField, let spec = field.timeRanges?.batch else { return nil }
        return CmsRangeRequest(spec, values: showValues, month: rangeBatch.month,
                               rows: CmsActionForm.listItems(draft[field.name]))
    }

    private func batchLibrary() async throws -> CmsApiOperationRunner {
        if let provider = runtime.client.operationLibrary { return try await provider() }
        guard let runner = runtime.operationRunner else { throw CmsApiFailure.invalidOperation }
        return runner
    }

    private func submitRanges(_ field: CmsActionInputDef) async {
        defer { running = false }
        guard let request = rangeRequest, localEditor == nil, updates == nil, readOnly == nil,
              inputs.filter({ $0.timeRanges?.batch != nil }).count == 1 else {
            failure = "Check the selection before saving."
            return
        }
        do {
            let rows = CmsActionForm.listItems(draft[field.name])
            let runner = try await batchLibrary()
            let result = try await rangeBatch.submit(request, rows: rows, runner: runner)
            if result.confirmed > 0 { refreshAfterUpdate() }
            if result.remaining.isEmpty { finishRecord(); return }
            draft[field.name] = .list(result.remaining, removed: [])
            var messages = [String]()
            if result.confirmed > 0 { messages.append("Saved \(result.confirmed).") }
            if result.refused > 0 { messages.append(result.refused == 1 ? "1 wasn’t accepted. Check it and save again." : "\(result.refused) weren’t accepted. Check them and save again.") }
            if result.absent > 0 { messages.append(result.absent == 1 ? "1 wasn’t saved. Save again to add it." : "\(result.absent) weren’t saved. Save again to add them.") }
            if result.unavailable > 0 { messages.append("Some of these days can’t be used any more. Check them and save again.") }
            if result.unresolved > 0 { messages.append("No answer yet about \(result.unresolved). Save again to look for \(result.unresolved == 1 ? "it" : "them").") }
            failure = messages.joined(separator: " ")
        } catch {
            failure = "Couldn’t check these dates. Try again."
        }
    }

    private func run(_ params: [String: CmsJSON]) {
        pendingChange?.cancel()
        activeAlert = nil
        failure = nil
        running = true
        let asItWas = !dirty
        Task {
            if let field = rangeField {
                await submitRanges(field)
                return
            }
            if let save = updates?.save {
                defer { running = false }
                restoreRequired = true
                do {
                    let receipt = try await save(params)
                    accept(receipt, restoring: false)
                    restoreRequired = false
                    if updates?.review == nil, let said = mutation.successMessage, !said.isEmpty { runtime.showNotice(said) }
                    finishRecord(asItWas: asItWas)
                    if updates?.review != nil { follow(reviewPage?.save, result: receipt.reply) }
                } catch {
                    if let receipt = await updates?.review?.lastUpdate() {
                        accept(receipt, restoring: false)
                    }
                    failure = await updates?.words(error) ?? error.localizedDescription
                }
                return
            }
            #if os(iOS)
            if !waitingFiles.isEmpty, let spec = inputs.compactMap(\.attachments).first {
                runtime.waitingFiles = .init(mutation: mutation.slug, spec: spec, files: waitingFiles, values: recordValues.merging(showValues) { $1 })
            }
            #endif
            let refusal = await onSave(params)
            if refusal == nil, let field = inputs.first(where: { $0.phoneCalendar != nil }) {
                await CmsSentEvents.shared.add(CmsActionForm.listItems(draft[field.name]), site: runtime.cmsId)
            }
            #if os(iOS)
            if refusal == nil { await keepCalendarCopies(params) }
            if runtime.waitingFiles?.mutation == mutation.slug {
                // Nothing was saved to put them with, or it waits for a connection.
                runtime.waitingFiles = nil
                if refusal == nil { runtime.showWarning("Files can be attached once this is saved. Open it again then.") }
            }
            #endif
            running = false
            if localEditor == nil, let conflict = runtime.lastMutationConflict {
                runtime.lastMutationConflict = nil
                activeAlert = .conflict(conflict, params)
            } else if let refusal {
                failure = refusal
            } else if reloadAfterSave {
                // Save succeeded. Retry only the read if refreshing the record fails.
                hold.end()
                baseline = draft
                loaded = false
                await runLoad()
            } else {
                finishRecord(asItWas: asItWas)
            }
        }
    }

    private func runAction(_ run: @escaping ([String: CmsJSON]) async -> String?) {
        failure = nil
        running = true
        Task {
            let refusal = await run(recordValues)
            running = false
            if let refusal { failure = refusal }
            else if let reviewItem { reviewItem.complete(false, true) }
            else { close() }
        }
    }

    private func undoReview() {
        guard let review = updates?.review else { return }
        undoRefused = false
        endReview(review.undo, then: reviewPage?.undo) { undoRefused = true }
    }

    private func endReview(_ command: @escaping () async throws -> Void, then next: CmsReviewTrigger.Command?,
                           refused: @escaping () -> Void = {}) {
        guard !running, loaded, !reviewing else { return }
        pendingChange?.cancel()
        running = true
        ending = true
        failure = nil
        Task { @MainActor in
            defer { running = false; ending = false }
            do {
                try await command()
                restoreRequired = false
                refreshAfterUpdate()
                finishRecord()
                follow(next)
            } catch {
                failure = await updates?.words(error) ?? error.localizedDescription
                refused()
            }
        }
    }

    private func delete() {
        if let review = updates?.review { endReview(review.delete, then: reviewPage?.delete); return }
        guard !reviewing, let onDelete else { return }
        failure = nil
        running = true
        Task {
            let refusal = await onDelete(recordValues)
            running = false
            if let refusal { failure = refusal } else { hold.end(); close() }
        }
    }

    /// `load`: the whole record (its nested items) read for the form; the
    /// row's values show meanwhile, the rest as placeholders.
    private func runLoad() async {
        guard let load, !loaded else { return }
        loading = true
        loadFailure = nil
        do {
            let result = try await runtime.client.runSavedQuery(cmsId: runtime.cmsId, querySlug: load.slug, params: load.params)
            loading = false
            guard let row = result.rows.first else {
                loadFailure = "This entry couldn't be found."
                return
            }
            let loadedValues = load.fill(row)
            // A value the loaded record lacks keeps the row's.
            recordValues = recordValues.merging(loadedValues.filter { $0.value != .null }) { _, loaded in loaded }
            let filled = CmsActionForm.draft(inputs, values: recordValues)
            draft = filled
            baseline = filled
            loaded = true
        } catch {
            loading = false
            loadFailure = "Couldn't load this entry. \(error.localizedDescription)"
        }
    }

    // MARK: Sections

    private func choicePage(_ section: CmsFormDef.Section) -> CmsChoicePage? {
        guard !hasSteps, loaded, !asItCame, section.choicePage != nil else { return nil }
        return CmsChoicePage(section, inputs: inputs, record: recordValues, mutations: runtime.mutationDefs)
    }

    private func choicePageRow(_ page: CmsChoicePage, index: Int) -> some View {
        Button { editingChoice = index } label: {
            if raisedCards {
                let chosen = page.text(draft)
                CmsUnderlinedValue(theme: theme, label: page.selector.displayLabel, value: chosen ?? "Choose",
                                   tint: chosen == nil ? theme.formHint(theme.textSecondary) : theme.formValue(theme.accent))
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(page.selector.displayLabel)
                            .font(theme.lettered(.formLabel, theme.font(size: 14, weight: .regular)))
                            .foregroundStyle(theme.formLabel(theme.textSecondary))
                        Text(page.text(draft) ?? "Choose")
                            .font(theme.lettered(.formValue, theme.font(size: 18, weight: .medium)))
                            .foregroundStyle(page.text(draft) == nil ? theme.formHint(theme.textSecondary) : theme.formValue(theme.accent))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(theme.textSecondary)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .cmsFormBox(page.selector.name)
    }

    @ViewBuilder
    private func sectionView(_ section: CmsFormDef.Section, index: Int, stepOnBand: Bool = false) -> some View {
        let open = !collapsed.contains(index)
        // A stepped page overlaps the masthead. Keep its group headings on the card,
        // including when conditional fields hide the first group.
        let headingInside = stepOnBand && !section.collapsible
        Section {
            if headingInside, let heading = section.heading {
                Text(heading)
                    .modifier(sectionPlace(index))
                    .font(theme.lettered(.formHeading, theme.words(.title3, weight: .bold))).cmsFormHeading(theme)
                    .accessibilityAddTraits(.isHeader)
                    .listRowSeparator(.hidden)
            }
            if open {
                if let page = choicePage(section) {
                    choicePageRow(page, index: index)
                } else {
                    ForEach(Array(section.items.enumerated()), id: \.offset) { _, entry in
                        item(entry).modifier(entryPlace(entry, in: section, at: index)).cmsSiteLettering(theme)
                    }
                }
            }
        } header: {
            if !headingInside, let heading = section.heading {
                if section.collapsible {
                    Button {
                        withAnimation(.snappy) {
                            if open { collapsed.insert(index) } else { collapsed.remove(index) }
                        }
                    } label: {
                        HStack {
                            Text(heading)
                            Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 0 : -90))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isHeader)
                    .modifier(CmsGroupHeading(theme: theme, onBand: index == 0 ? bandText : nil))
                    .modifier(sectionPlace(index))
                } else {
                    Text(heading)
                        .modifier(CmsGroupHeading(theme: theme, onBand: index == 0 ? bandText : nil))
                        .modifier(sectionPlace(index))
                }
            }
        }
    }

    /// A page-form's band: a step's question, else the form's title.
    private func bandTitle(_ step: CmsFormSteps.VisibleStep?) -> String {
        if let q = step?.step.question, !q.isEmpty { return values.fill(q) }
        return title
    }

    /// Under it: a step's progress and title ("Step 1 of 3 · Room"), else the form's `subtitle`.
    private func bandSubtitle(_ step: CmsFormSteps.VisibleStep?, position: Int, count: Int) -> String? {
        guard let step else {
            guard let template = form?.subtitle else { return nil }
            // Resolve {@query.column} alongside {field} in one pass. Names
            // containing braces or an email address are always literal data.
            var missingSelection = false
            let subtitle = CmsFormText.fill(template) { name, format in
                guard name.hasPrefix("@") else { return values.text(name, format: format) }
                let parts = name.dropFirst().split(separator: ".", maxSplits: 1)
                guard parts.count == 2, let value = runtime.selectedRow(String(parts[0]))?[String(parts[1])],
                      value != .null, !value.displayString.isEmpty else {
                    missingSelection = true
                    return ""
                }
                return value.displayString
            }
            return missingSelection ? nil : subtitle
        }
        var parts: [String] = []
        if form?.progress != "none" { parts.append(CmsFormSteps.progress(position + 1, of: count).text) }
        if let t = step.step.title, !t.isEmpty { parts.append(values.fill(t)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A page-form's band text colour: what sits above its first card is on the band.
    private var bandText: Color? {
        presentation == .page && form?.mastheadOff != true ? theme.color(role: mastheadStyle.text) : nil
    }

    @ViewBuilder
    private func item(_ entry: CmsFormDef.Item) -> some View {
        switch entry {
        case .input(let name):
            if let input = input(name), input.hidden != true, !hiddenNow.contains(name) {
                // An underlined input has a line of its own already.
                field(input).cmsFormBox(name).listRowSeparator(input.look == "underline" ? .hidden : .automatic, edges: .bottom).id(Self.place(name))
                if let issue = issue(name) { issueLine(issue) }
            }
        case .row(let names):
            let row = names.compactMap(input).filter { $0.hidden != true && !hiddenNow.contains($0.name) }
            if row.contains(where: { $0.look == "picture" }) {
                besidePicture(row)
            } else {
                HStack(spacing: 10) {
                    ForEach(row) { tile($0).cmsFormBox($0.name).id(Self.place($0.name)) }
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            }
            // A tile's `inline` picker opens straight under its row.
            if let open = row.first(where: { $0.name == inlineDate }) {
                CmsInlineDatePicker(label: open.displayLabel, selection: dateBinding(open.name), lower: lowerBound(open),
                                    dateOnly: CmsActionForm.control(for: open) == .date, timeOnly: open.asksTimeOnly)
            }
            // A list input in the row lists its items under the tiles.
            ForEach(row.filter { $0.type == "list" && $0.durationTile == nil }) { listItems($0).cmsFormBox($0.name) }
            ForEach(row.compactMap { issue($0.name) }, id: \.self) { issueLine($0) }
        case .summary(let lines, let total):
            ForEach(Array(receipt(lines).enumerated()), id: \.offset) { _, line in summaryLine(line, bold: false) }
            if let total, let shown = values.summary([total]).first { summaryLine(shown, bold: true) }
        case .message(let kind):
            if let message = message(kind) { messageText(message) }
        case .link(let link):
            linkRow(link)
        case .layout(let node):
            layoutOnForm(node)
        case .setting(let setting):
            settingOnForm(setting)
        }
    }

    /// A picture's square and what it is a picture of: the square is as wide as it is, and the field beside it has the rest.
    private func besidePicture(_ row: [CmsActionInputDef]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(row) { input in
                field(input)
                    .frame(maxWidth: input.look == "picture" ? nil : .infinity, alignment: .leading)
                    .cmsFormBox(input.name).id(Self.place(input.name))
            }
        }
    }

    // MARK: Tiles

    /// How tall a day, a time or breaks are on a row, at the usual text size.
    private var tileHeight: CGFloat { theme.controls.tile.minHeight ?? (panelSections ? 69 : 72) }

    @ViewBuilder
    private func dateTileFace(_ input: CmsActionInputDef, tint tileTint: Color) -> some View {
        let control = CmsActionForm.control(for: input)
        let underlined = control == .date && input.look == "underline"
        let style = CmsDatePickerStyle.resolve(input, form: form)
        let empty = values.moment(input.name) == nil, opens = readOnly == nil && !shut(input) && style == .floating
        let day = control == .dateTime && !input.asksTimeOnly && !empty ? values.text(input.name, format: input.detail ?? "d MMM") : nil
        if control == .time && input.look == "inlineValue" {
            HStack {
                CmsNameBeside(theme: theme, name: input.displayLabel, usual: theme.textPrimary)
                Spacer()
                Text(empty ? input.placeholder ?? "Choose" : values.text(input.name, format: "HH:mm"))
                    .cmsLettered(theme, .formValue)
                    .foregroundStyle(empty ? tileTint : theme.textPrimary)
                    // Words alone end where the answers over and under them do.
                    .padding(.horizontal, empty ? 0 : 12).padding(.vertical, 6)
                    .background(empty ? Color.clear : theme.surfaceMuted, in: Capsule())
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        } else if underlined {
            CmsUnderlinedValue(theme: theme, label: input.displayLabel,
                               value: empty ? "Add" : values.text(input.name, format: input.detail ?? "d MMM yyyy"),
                               tint: tileTint)
        } else if input.look == "compact" {
            CmsTimeTileFace(theme: theme, name: input.displayLabel, value: empty ? "Add" : values.text(input.name, format: control == .date ? "d MMM" : "HH:mm"),
                            day: day, ink: tileTint, showsArrows: opens, minimumHeight: tileHeight)
        } else {
            let tile = theme.controls.tile, quiet = Color.ripul(.textSecondary)
            VStack(spacing: 2) {
                Text(input.displayLabel)
                    .font(theme.words(.caption2)).foregroundStyle(theme.formLabel(quiet)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(empty ? "Add" : values.text(input.name, format: control == .date ? "d MMM" : "HH:mm"))
                        .font((tile.valueSize.map { theme.font(near: $0, weight: tile.valueWeight ?? .semibold) } ?? theme.font(.title3, weight: tile.valueWeight ?? .semibold)).monospacedDigit())
                        .foregroundStyle(inlineDate == input.name ? Color.accentColor : theme.formValue(theme.ink))
                    if opens {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.ripul(.caption)).foregroundStyle(quiet)
                    }
                }
                if let day { Text(day).font(theme.words(.caption)).foregroundStyle(quiet) }
            }
            .frame(maxWidth: .infinity, minHeight: tileHeight)
            .contentShape(theme.tileShape)
        }
    }

    @ViewBuilder
    private func tile(_ input: CmsActionInputDef) -> some View {
        unlessLocked(input) { openTile(input) }
    }

    @ViewBuilder
    private func openTile(_ input: CmsActionInputDef) -> some View {
        let control = CmsActionForm.control(for: input)
        let tileTint = reviewItem == nil ? theme.formValue(theme.accent) : theme.warning
        let borderless = (control == .date && input.look == "underline") || (control == .time && input.look == "inlineValue")
        if [.file, .rating, .location].contains(control) {
            // It has a face of its own.
            if let readOnly { recordedField(input, in: readOnly) } else { field(input) }
        } else if control == .choice, let readOnly {
            recordedField(input, in: readOnly)
        } else if control == .choice {
            CmsPropertyTileChoice(
                runtime: runtime,
                input: input,
                label: input.displayLabel,
                selection: choiceBinding(input),
                formValues: showValues,
                labelFor: { self.input($0)?.displayLabel ?? $0 },
                fill: { values.fill($0) },
                disabled: loading
            )
            .cmsInspectorID("Cms.recordForm.tile")
            #if os(iOS)
            .modifier(scanning(input))
            #endif
        } else {
            Group {
                // One face for a date that can't be changed here, read or shut. Named once for each it doubled the form's type (`unlessLocked`).
                if readOnly == nil ? shut(input) : values.moment(input.name) != nil, [.date, .dateTime, .time].contains(control) {
                    dateTileFace(input, tint: readOnly == nil ? theme.textPrimary : tileTint)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(input.displayLabel)
                        .accessibilityValue(values.text(input.name, format: input.asksTimeOnly ? "HH:mm" :
                            control == .date ? "d MMM yyyy" : "d MMM yyyy, HH:mm"))
                } else if let readOnly {
                    if input.durationTile != nil {
                        CmsDurationTileFace(input: input, text: input.displayLabel, detail: readOnly.displayText(input),
                                            theme: theme, tint: tileTint, minimumHeight: tileHeight)
                            .accessibilityElement(children: .combine)
                    } else {
                        recordedField(input, in: readOnly)
                    }
                } else {
                    editableTile(input, tint: shut(input) ? theme.textPrimary : tileTint)
                        .disabled(shut(input))
                }
            }
            .buttonStyle(.plain)
            .cmsTile(theme, isBare: borderless)
            .cmsInspectorID("Cms.recordForm.tile")
        }
    }

    @ViewBuilder
    private func editableTile(_ input: CmsActionInputDef, tint tileTint: Color) -> some View {
        let control = CmsActionForm.control(for: input)
        switch control {
        case .date where input.confirmsDay:
            confirmedDay(input)
                .padding(10)
        case .date, .dateTime, .time:
            let style = CmsDatePickerStyle.resolve(input, form: form)
            let empty = !hasDate(input.name)
            Button {
                switch style {
                case .sheet: pickingDate = input.name
                case .floating: openFloating(input)
                case .inline: withAnimation(.snappy) { inlineDate = inlineDate == input.name ? nil : input.name }
                }
            } label: {
                dateTileFace(input, tint: tileTint)
            }
            .accessibilityLabel("\(input.displayLabel), \(empty ? "Add" : values.text(input.name, format: input.asksTimeOnly ? "HH:mm" : control == .date ? "d MMM yyyy" : "d MMM, HH:mm"))")
            .cmsAnchoredPopover(isPresented: Binding(get: { floatingDate == input.name }, set: { if !$0 { floatingDate = nil } }),
                                tint: theme.primary, popoverSize: CmsFloatingDatePicker.popoverSize, onClose: showTimeIssue) {
                CmsFloatingDatePicker(label: input.displayLabel, selection: floatingBinding(input),
                                      lower: checksTimeOnPick(input) ? nil : lowerBound(input),
                                      dateOnly: control == .date, timeOnly: input.asksTimeOnly, theme: theme) {
                    if let proposedDate = proposedDate.map({ moment($0, for: input) }) {
                        if let message = CmsActionForm.timePickerIssue(input, proposed: proposedDate, draft: draft) {
                            pendingTimeIssue = message
                        } else {
                            dateBinding(input.name).wrappedValue = proposedDate
                        }
                    }
                    floatingDate = nil
                }
            }
        case .list where input.durationTile != nil:
            if let spec = input.durationTile {
                CmsDurationListTile(input: input, spec: spec, rows: CmsActionForm.listItems(draft[input.name]),
                                    theme: theme, tint: tileTint, active: $durationInput,
                                    minimumHeight: tileHeight, shut: shut(input))
            }
        case .list:
            Button { addItem(to: input) } label: {
                VStack(spacing: 4) {
                    Image(systemName: "plus.circle.fill").font(.title3)
                    Text(input.addLabel ?? "Add").font(theme.lettered(.formAction, theme.words(.subheadline, weight: .semibold)))
                        .multilineTextAlignment(.center)
                    let count = CmsActionForm.listItems(draft[input.name]).count
                    if count > 0 {
                        Text("\(count) added").font(theme.lettered(.formHint, theme.words(.caption))).foregroundStyle(theme.formHint(Color.ripul(.textSecondary)))
                    }
                }
                .foregroundStyle(theme.formAction(theme.primary))
                .frame(maxWidth: .infinity, minHeight: tileHeight)
                .contentShape(theme.tileShape)
            }
        default:
            VStack(spacing: 2) {
                Text(input.displayLabel).font(theme.lettered(.formLabel, theme.words(.caption2))).foregroundStyle(theme.formLabel(Color.ripul(.textSecondary)))
                field(input).labelsHidden()
            }
            .frame(maxWidth: .infinity, minHeight: 72)
        }
    }

    // MARK: Lists

    @ViewBuilder
    private func listItems(_ input: CmsActionInputDef) -> some View {
        let items = CmsActionForm.listItems(draft[input.name])
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            Button { editingItem = ItemEdit(list: input.name, index: index, item: item) } label: {
                HStack(spacing: 10) {
                    if let icon = CmsNavIcon.symbol(for: input.icon) {
                        Image(systemName: icon).foregroundStyle(theme.primary)
                    }
                    let words = CmsFormValues.itemWords(input, item: item)
                    Text(words.isEmpty ? "\(input.displayLabel) \(index + 1)" : words)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if let end = CmsFormValues.itemEnd(input, item: item, inputs: inputs, draft: draft) {
                        Text(end).monospacedDigit()
                    }
                    Image(systemName: "chevron.right").font(.ripul(.footnote)).foregroundStyle(theme.textSecondary)
                }
                .foregroundStyle(theme.textPrimary)
                .frame(minHeight: onCards ? 44 : nil)
                .contentShape(Rectangle())
            }
            .swipeActions {
                if canRemove(item, from: input) {
                    Button("Remove", role: .destructive) { removeItem(input.name, at: index) }
                }
            }
            .cmsInspectorID("Cms.recordForm.listItem")
        }
    }

    private func canRemove(_ item: [String: CmsJSON], from list: CmsActionInputDef?) -> Bool {
        list?.allowRemoveWhen.map { CmsFormSteps.holds($0, item[$0.input]) } ?? true
    }

    private func addItem(to input: CmsActionInputDef) {
        var item: [String: CmsJSON] = [:]
        for field in input.fields ?? [] {
            if let value = field.defaultValue { item[field.name] = value }
            else if field.type == "boolean" { item[field.name] = .bool(false) }
        }
        editingItem = ItemEdit(list: input.name, index: nil, item: item)
    }

    private func removeItem(_ list: String, at index: Int) {
        guard case .list(var items, var removed)? = draft[list], items.indices.contains(index) else { return }
        let gone = items.remove(at: index)
        if gone["id"] != nil { removed.append(gone) }
        draft[list] = .list(items, removed: removed)
    }

    private func itemEditor(_ edit: ItemEdit) -> some View {
        let list = input(edit.list), adding = edit.index == nil
        return CmsActionInputSheet(
            runtime: runtime, title: adding ? list?.addLabel ?? "Add" : list?.displayLabel ?? "Edit", inputs: list?.fields ?? [],
            item: .init(values: edit.item, saveLabel: adding ? "Add" : "Done",
                        onDone: { item in
                            guard case .list(var items, let removed)? = draft[edit.list] else { return }
                            if let index = edit.index, items.indices.contains(index) { items[index] = item } else { items.append(item) }
                            draft[edit.list] = .list(items, removed: removed)
                        },
                        onRemove: canRemove(edit.item, from: list) ? edit.index.map { index in { removeItem(edit.list, at: index) } } : nil))
            .modifier(CmsFormItemMark(list: edit.list, fields: list?.fields ?? []))
    }

    // MARK: Summary

    private func summaryLine(_ line: CmsFormValues.SummaryLine, bold: Bool) -> some View {
        let target = line.input.flatMap(input)
        let isPrompt = target?.look == "amountPrompt"
        let editable = target.flatMap { field -> CmsActionInputDef? in
            if hiddenNow.contains(field.name) || shut(field) { return nil }
            if let rule = field.readOnlyWhen, CmsFormSteps.holds(rule, showValues[rule.input]) { return nil }
            return field
        }
        let content = Group {
            if panelSections {
                // The rows of the list beside it (CmsAmountList).
                CmsAmountLine(name: line.label, detail: line.detail, accent: isPrompt ? changed(line.detail, prefix: editable.flatMap(sign)) : nil,
                              amount: line.amount, editable: editable != nil, isTotal: bold, theme: theme)
                    .frame(minHeight: 48)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.label).font(theme.lettered(bold ? .formHeading : .formSum, theme.font(.body, weight: bold ? .bold : .regular)))
                            .foregroundStyle(theme.part(bold ? .formHeading : .formSum) ?? theme.ink)
                        if let detail = line.detail {
                            Text(CmsAmountLine.accented(detail, end: isPrompt ? changed(detail, prefix: editable.flatMap(sign)) : nil, theme.accent))
                                .font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(Color.ripul(.textSecondary)))
                        }
                    }
                    Spacer()
                    Text(line.amount).font(theme.lettered(bold ? .formHeading : .formSum, theme.font(.body, weight: bold ? .bold : .medium))).monospacedDigit()
                        .foregroundStyle(theme.part(bold ? .formHeading : .formSum) ?? theme.ink)
                    if editable != nil {
                        Image(systemName: "chevron.right").font(.ripul(.footnote)).foregroundStyle(.ripul(.textTertiary))
                    }
                }
                .foregroundStyle(theme.ink)
            }
        }
        return Group {
            if let editable, isPrompt {
                CmsSummaryAmountButton(input: editable, sign: sign(editable), value: textBinding(editable.name), label: content)
            } else if let editable {
                Button { editingInput = editable.name } label: { content.contentShape(Rectangle()) }.buttonStyle(.plain)
            } else {
                content
            }
        }
        .cmsInspectorID(bold ? "Cms.recordForm.total" : "Cms.recordForm.summaryLine")
    }

    /// What stands before an amount: the field's own, or the sign of the account's currency (`prefixFrom`).
    private func sign(_ input: CmsActionInputDef) -> String? {
        input.prefixFrom.map { values.text($0, format: nil) }.flatMap { $0.isEmpty ? nil : $0 } ?? input.prefix
    }

    /// The part of a line's detail that a tap on it changes: the last amount in it.
    private func changed(_ detail: String?, prefix: String?) -> String? {
        guard let detail, let prefix, !prefix.isEmpty, let start = detail.range(of: prefix, options: .backwards)?.lowerBound
        else { return nil }
        return String(detail[start...])
    }

    private func inputEditor(_ name: String) -> some View {
        NavigationStack {
            Form { if let input = input(name) { field(input).cmsSiteLettering(theme) } }
                .navigationTitle(input(name)?.displayLabel ?? "")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editingInput = nil } } }
        }
    }

    private func datePickerSheet(_ name: String) -> some View {
        let control = input(name).map { CmsActionForm.control(for: $0) }
        let components: DatePickerComponents = control == .date ? [.date] : input(name)?.asksTimeOnly == true ? [.hourAndMinute]
            : [.date, .hourAndMinute]
        return NavigationStack {
            Form {
                DatePicker(input(name)?.displayLabel ?? "", selection: dateBinding(name), displayedComponents: components)
                    .datePickerStyle(.graphical)
            }
            .navigationTitle(input(name)?.displayLabel ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { pickingDate = nil } } }
        }
    }

    // MARK: Fields

    @ViewBuilder
    private func field(_ input: CmsActionInputDef, sharesRow: Bool = false) -> some View {
        unlessLocked(input) {
            formField(input, sharesRow: sharesRow)
                .environment(\.cmsListShut, shut(input))
                .disabled(shut(input) || held(input))
        }
    }

    /// Read here, and changed nowhere in this form: `lockWhenBound` with a value of the record's own, or `readOnlyWhen` while it holds.
    private func held(_ input: CmsActionInputDef) -> Bool {
        if input.lockWhenBound == true, !CmsCards.text(recordValues[input.name]).isEmpty { return true }
        return input.readOnlyWhen.map { CmsFormSteps.holds($0, showValues[$0.input]) } ?? false
    }

    @ViewBuilder
    private func formField(_ input: CmsActionInputDef, sharesRow: Bool) -> some View {
        #if os(iOS)
        Group {
        if input.look == "valueRow", input.optionsQuery == nil,
           [.text, .choice, .dateTime, .toggle].contains(CmsActionForm.control(for: input)) {
            CmsFormValueRow(theme: theme, input: input, tint: theme.formValue(theme.accent), selection: textBinding(input.name),
                            date: givenMoment(input), usual: { usualMoment(input) }, toggle: boolBinding(input.name),
                            placeholder: values.fill(input.placeholder ?? "None"), on: input.calendarCopy == nil ? nil : copyPlace)
        } else {
            standardField(input, sharesRow: sharesRow)
        }
        }
        .modifier(scanning(input))
        #else
        standardField(input, sharesRow: sharesRow)
        #endif
    }

    #if os(iOS)
    /// The button beside a field that reads a code into it, where it asks for one.
    private func scanning(_ input: CmsActionInputDef) -> CmsScanning {
        CmsScanning(theme: theme, input: input, value: choiceBinding(input), choices: {
            guard CmsActionForm.control(for: input) == .choice else { return nil }
            if let query = input.optionsQuery { return .init(rows: choiceRows(input), valueColumn: query.valueColumn) }
            return .init(rows: (CmsActionForm.resolvedRules(input, showValues).options?.choices ?? []).map { ["value": .string($0.value)] }, valueColumn: "value")
        })
    }
    #endif

    @ViewBuilder
    private func standardField(_ input: CmsActionInputDef, sharesRow: Bool) -> some View {
        let label = input.displayLabel
        switch CmsActionForm.control(for: input) {
        case .toggle where input.look == "checkbox" && footChecks?.inputs.contains { $0.name == input.name } == true:
            Toggle(isOn: boolBinding(input.name)) { Text(label) }
                .toggleStyle(CmsCheckboxStyle(tint: theme.accent, idle: theme.accent, font: theme.font(size: 14, weight: .regular), round: true, foot: true))
                .cmsInspectorID("Cms.recordForm.checkbox." + input.name)
        case .toggle where input.look == "checkbox":
            Toggle(isOn: boolBinding(input.name)) { CmsFieldName(label, isChoice: true) }
                .toggleStyle(CmsCheckboxStyle(tint: theme.formSelected(theme.accent), idle: theme.textSecondary,
                                              font: raisedCards ? theme.font(.footnote)
                                                                : theme.font(.subheadline, weight: .medium),
                                              round: raisedCards || panelSections, compact: raisedCards))
                .cmsInspectorID("Cms.recordForm.checkbox." + input.name)
        case .toggle:
            Toggle(isOn: boolBinding(input.name)) { CmsFieldName(label, isChoice: true) }
                .font(theme.font(.body))
                // Words beside a switch are a line of the form's, whatever a choice's are on its cards.
                .cmsFormFields(runtime.theme)
        case .date where input.confirmsDay || opensEmpty(input.name):
            confirmedDay(input)
        case .dateTime where opensEmpty(input.name), .time where opensEmpty(input.name):
            // Nothing was given: a switch adds one, as in an action's own sheet, so that now is never taken for an answer.
            Toggle(isOn: hasMoment(input)) { CmsFieldName(label) }
                .cmsFormFields(theme)
                .cmsInspectorID("Cms.recordForm.dateToggle." + input.name)
            if hasDate(input.name) { momentField(input, label: "") }
        case .date, .dateTime, .time:
            momentField(input, label: label)
        case .choice:
            choiceField(input, label: label, sharesRow: sharesRow)
        case .multiline:
            if onCards && input.look == "compact" {
                compactMultiline(input)
            } else if onCards {
                VStack(alignment: .leading, spacing: 6) {
                    Text(label)
                        .font(theme.lettered(.formLabel, theme.font(size: 12, weight: .semibold)))
                        .foregroundStyle(theme.formLabel(theme.textSecondary))
                    TextField(input.placeholder ?? input.description ?? label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? input.description ?? label), axis: .vertical)
                        .font(theme.lettered(.formValue, theme.font(size: 16, weight: .regular)))
                        .foregroundStyle(theme.formValue(theme.textPrimary))
                        .lineLimit(3...8)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .cmsInspectorID("Cms.recordForm.multiline")
            } else {
                TextField(label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? label), axis: .vertical)
                    .lineLimit(3...8)
                    .cmsFormValue(theme)
                    .cmsInspectorID("Cms.recordForm.multiline")
            }
        case .markdown:
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(theme.lettered(.formLabel, theme.font(size: 12, weight: .semibold)))
                    .foregroundStyle(theme.formLabel(theme.textSecondary))
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    RipulMarkdownEditor(
                        text: textBinding(input.name),
                        placeholder: input.placeholder ?? input.description ?? "Write in Markdown…",
                        minHeight: onCards ? 190 : 160,
                        maxHeight: 440,
                        maxCharacters: input.validation?.maxLength,
                        compact: false,
                        showTemplates: input.showTemplates == true,
                        isDisabled: loading,
                        identifier: "Cms.recordForm.markdown.\(input.name)"
                    )
                } else {
                    TextField(input.placeholder ?? label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? label), axis: .vertical)
                        .lineLimit(4...12)
                }
                #else
                TextField(input.placeholder ?? label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? label), axis: .vertical)
                    .lineLimit(4...12)
                #endif
            }
            .cmsInspectorID("Cms.recordForm.markdown")
        case .tags:
            CmsTagChipField(
                label: label,
                placeholder: input.placeholder ?? input.description ?? "Add tag…",
                tags: tagsBinding(input.name),
                suggestions: tagSuggestions(for: input),
                accent: theme.primary,
                icon: CmsNavIcon.symbol(for: input.icon) ?? "tag",
                monospace: input.monospace == true,
                maxItems: input.validation?.max.map(Int.init),
                maxLength: input.validation?.maxLength,
                surfaceMuted: theme.surfaceMuted,
                textPrimary: theme.textPrimary,
                textSecondary: theme.textSecondary,
                labelInk: theme.part(.formLabel),
                hintInk: theme.part(.formHint),
                face: theme.bodyFace,
                disabled: loading
            )
            .onAppear {
                if let query = input.optionsQuery {
                    ensureOrRetry(query.querySlug)
                }
                if let sq = input.suggestionsQuery {
                    ensureOrRetry(sq.querySlug)
                }
            }
        case .duration:
            CmsDurationField(label: label, unit: input.unit ?? "minutes", value: textBinding(input.name))
        case .list:
            if let calendar = input.phoneCalendar {
                #if os(iOS)
                CmsPhoneCalendarList(input: input, spec: calendar, runtime: runtime, values: showValues,
                                     items: Binding(get: { CmsActionForm.listItems(draft[input.name]) },
                                                    set: { set(input.name, .list($0, removed: [])) }))
                #else
                Text("Open this form on an iPhone to pick from its calendar.")
                #endif
            } else if let ranges = input.timeRanges, input.removedItems == nil, input.listSave == nil {
                #if os(iOS)
                if ranges.batch != nil {
                    if rangeBatch.loading { ProgressView("Checking dates…") }
                    if rangeBatch.unavailable { Text("Dates will be checked again before saving.").font(theme.font(.footnote)) }
                }
                CmsTimeRangeList(input: input, spec: ranges, theme: theme,
                                 excluded: excludedDays(input).union(ranges.batch == nil ? [] : rangeBatch.exclusions),
                                 overlapping: rangeOverlap?.field == input.name ? rangeOverlap?.clash.indices ?? [] : [],
                                 saved: form?.sections.contains { startsFromSaved($0)?.name == input.name } == true ? [] : savedRanges(ranges.saved),
                                 rows: Binding(get: { CmsActionForm.listItems(draft[input.name]) },
                                               set: { set(input.name, .list($0, removed: [])) }),
                                 editing: $rangeDuration, visibleMonth: ranges.batch == nil ? nil : { rangeBatch.month = $0 })
                    .task(id: savedRangeParams(ranges.saved).map { CmsRuntime.optionListKey(ranges.saved?.querySlug ?? "", params: $0) } ?? "") {
                        if let saved = ranges.saved, let params = savedRangeParams(saved) { runtime.ensureOptionList(saved.querySlug, params: params) }
                    }
                #else
                Text("Open this form on iOS to edit \(input.displayLabel).")
                #endif
            } else if let editor = input.listEditor, input.removedItems == nil {
                if let build = listFields[editor], updates?.privateFields.contains(input.name) != true {
                    let items = { CmsActionForm.listItems(draft[input.name]) }
                    let sells: ((CmsNeed) -> Void)? = runtime.selling == nil || readOnly != nil ? nil : { offer($0, for: input.name, ofList: true) }
                    if let spec = input.listSave {
                        if !hasSteps, spec.mutationSlug != mutation.slug,
                           let save = CmsListSave(input, inputs: inputs, record: recordValues, mutations: runtime.mutationDefs) {
                            // Independently saved lists see requested values from the loaded record only.
                            build(Binding(get: items, set: { saveList($0, using: save) }), theme,
                                  values: recordValues)
                                .environment(\.cmsAmountMenu, input.amountMenu)
                                .environment(\.cmsRaisedCards, raisedCards)
                                .environment(\.cmsListOffer, sells)
                        } else if loaded {
                            Text("Can't edit \(input.displayLabel) on this record.").cmsLettered(theme, .formHint).foregroundStyle(theme.formHint(theme.textSecondary))
                        }
                    } else {
                        build(Binding(get: items, set: { set(input.name, .list($0, removed: [])) }),
                              theme, values: showValues, draft: publicDraft,
                              computed: { name in computed.contains { $0.name == name } ? values.text(name, format: nil) : nil })
                            .environment(\.cmsAmountMenu, input.amountMenu)
                            .environment(\.cmsRaisedCards, raisedCards)
                            .environment(\.cmsListOffer, sells)
                            .environment(\.cmsListStart, form?.start == input.name ? CmsListStart(cancel: { close() }, commit: save) : nil)
                    }
                } else {
                    Text("Open this form in an app that supports \(input.displayLabel).")
                        .cmsLettered(theme, .formHint).foregroundStyle(theme.formHint(theme.textSecondary))
                }
            } else {
                listItems(input)
                Button { addItem(to: input) } label: {
                    Label(input.addLabel ?? "Add", systemImage: "plus.circle.fill")
                        .cmsFormAction(theme)
                        .frame(minHeight: onCards ? 44 : nil)
                        .contentShape(Rectangle())
                }
                .modifier(CmsPieceMark("add.\(input.name)"))
            }
        case .dates:
            dateSetField(input)
        case .file where input.keepsFiles:
            #if os(iOS)
            if locked == nil, let spec = input.attachments, runtime.mutationDefs[spec.add]?.action?.enabled == true {
                CmsAttachmentField(spec: spec, runtime: runtime, params: attachmentParams(spec), waiting: $waitingFiles,
                                   preview: $previewAttachment, name: label) {
                    // As a field over a line has its name.
                    Text(label).font(theme.lettered(.formLabel, theme.font(size: raisedCards ? 13 : 14, weight: .regular)))
                        .foregroundStyle(theme.formLabel(raisedCards ? theme.textPrimary : theme.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .disabled(loading)
            }
            #endif
        case .file:
            #if os(iOS)
            CmsFileAnswerField(runtime: runtime, input: input, answer: Binding(
                get: { CmsActionForm.fileAnswer(draft[input.name]) },
                set: { set(input.name, $0.map { .preserved($0) } ?? .text("")) }))
                .disabled(loading)
            #else
            Text("Open this form on an iPhone to add \(label).")
            #endif
        case .rating:
            #if os(iOS)
            CmsRatingField(theme: theme, input: input, text: textBinding(input.name)).disabled(loading)
            #endif
        case .location:
            #if os(iOS)
            CmsPlaceField(theme: theme, input: input, text: textBinding(input.name)).disabled(loading)
            #endif
        case .unsupported:
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(theme.font(.subheadline, weight: .medium))
                Text("Requires a newer version of the app to edit. Existing value will be preserved.")
                    .font(theme.font(.caption))
                    .foregroundStyle(.secondary)
                #if DEBUG || RIPUL_DEVELOPER_BUILD
                Text("Unsupported input type '\(input.type)'")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                #endif
            }
            .padding(.vertical, 2)
        case .number, .text:
            let control = CmsActionForm.control(for: input)
            let onlyRead = reviewing || asItCame
            if control == .number, !onlyRead, input.look == "stepper", input.type == "integer" {
                let bounds = CmsActionForm.stepperBounds(input, inputs: inputs, values: showValues)
                CmsStepperField(theme: theme, label: label, text: textBinding(input.name),
                                least: bounds.least, most: bounds.most, disabled: loading)
            } else if control == .number, !onlyRead,
               input.look == "inlineValue" || input.look == "plain" || input.suggestionStyle == "buttons" {
                let now = CmsActionForm.matchingCase(input, showValues)
                CmsInlineNumber(theme: theme, input: input,
                                placeholder: now?.placeholder ?? input.placeholder ?? "",
                                prefix: now?.prefix ?? input.prefix, suffix: now?.suffix ?? input.suffix,
                                suggestions: textSuggestions(for: input), text: textBinding(input.name),
                                toggled: input.toggle.map { boolBinding($0.input) })
                    .disabled(loading)
            } else if control == .text, raisedCards, let tile = input.tile {
                HStack(spacing: 14) {
                    CmsIconTile(icon: tile.icon.flatMap(chosenLook)?.icon, fill: runtime.color(tile.color.flatMap(chosenLook)?.color),
                                theme: theme, size: 48)
                    VStack(alignment: .leading, spacing: 6) {
                        CmsRaisedLabel(input: input, theme: theme)
                        TextField(input.placeholder ?? label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? label))
                            .font(theme.font(size: 17, weight: .regular))
                            .foregroundStyle(theme.accent)
                            .tint(theme.accent)
                            .submitLabel(.done)
                            .accessibilityLabel(label)
                            .disabled(loading)
                            .cmsInspectorID("Cms.recordForm.text.\(input.name)")
                    }
                }
            } else if control == .text, input.look == "plain", raisedCards {
                // The card is the field.
                TextField(input.placeholder ?? label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? label))
                    .font(theme.font(size: 17, weight: .regular))
                    .foregroundStyle(theme.textPrimary)
                    .tint(theme.accent)
                    .accessibilityLabel(label)
                    .disabled(loading)
                    .cmsInspectorID("Cms.recordForm.text.\(input.name)")
            } else if control == .text && input.look == "headline" {
                CmsHeadlineTextField(
                    theme: theme,
                    label: label,
                    placeholder: input.placeholder ?? input.description ?? label,
                    text: textBinding(input.name),
                    maxLength: input.validation?.maxLength,
                    disabled: loading
                )
            } else if onCards || input.look == "underline" {
                let hint = input.look == "underline" && control == .number ? input.detail : nil
                let format = onlyRead && control == .number ? input.reviewFormat : nil
                CmsLabeledTextField(
                    theme: theme,
                    label: label,
                    placeholder: input.placeholder ?? (input.isRequired ? "Required" : "Optional"),
                    text: textBinding(input.name),
                    icon: input.icon,
                    monospace: input.monospace == true,
                    isInteger: input.type == "integer",
                    isFloat: input.usesDecimalPad,
                    format: input.validation?.format,
                    disabled: loading,
                    suggestions: control == .text || input.suggestionStyle == "menu" ? textSuggestions(for: input) : [],
                    suggestionStyle: input.suggestionStyle,
                    suggestionsTitle: input.suggestionsTitle,
                    prefix: sign(input),
                    suffix: input.suffix,
                    underlined: input.look == "underline",
                    raised: raisedCards,
                    hint: hint,
                    reviewValue: format.map { values.text(input.name, format: $0) },
                    hideLabel: input.look == "plain" || isNamedByHeading(input.name),
                    helpAction: isNamedByHeading(input.name) ? nil : input.helpAction
                )
            } else {
                LabeledContent {
                    HStack(spacing: 8) {
                    TextField(label, text: textBinding(input.name), prompt: theme.formPrompt(input.placeholder ?? (input.isRequired ? "Required" : "Optional")) ?? Text(input.placeholder ?? (input.isRequired ? "Required" : "Optional")))
                        .multilineTextAlignment(.trailing)
                        .cmsFormValue(theme)
                        #if os(iOS)
                        .cmsTyping(CmsTyping(input))
                        .textInputAutocapitalization(CmsTyping.capitals(input.validation?.format))
                        .autocorrectionDisabled(input.validation?.format != nil)
                        .cmsAmount(input.validation?.format, text: textBinding(input.name))
                        #endif
                    // `image` on a text input: a live picture of what's typed.
                    if let chain = input.image?.objectValue?["chain"], control == .text {
                        CmsTypedPicture(chain: chain, shape: input.image?.objectValue?.string("shape"),
                                        name: input.name, text: textBinding(input.name).wrappedValue)
                    }
                    }
                } label: { Text(label).cmsLettered(theme, .formLabel).cmsFormLabel(theme) }
            }
            #if os(iOS)
            if control == .text, !reviewing, input.address != nil, typedAddress == input.name {
                CmsAddressSuggestions(theme: theme, text: textBinding(input.name).wrappedValue) { choose($0, for: input) }
                    .disabled(loading)
            }
            #endif
        }
    }

    #if os(iOS)
    /// A place chosen for an address: its words, and its parts in the inputs `address.fills` names.
    private func choose(_ place: CmsAddress, for input: CmsActionInputDef) {
        let changes = CmsAddress.changes(of: input, among: inputs, to: place)
        if let own = changes[input.name] { set(input.name, .text(own)) }
        for (name, value) in changes where name != input.name { draft[name] = .text(value) }
        typedAddress = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    #endif

    @ViewBuilder
    private func dateSetField(_ input: CmsActionInputDef) -> some View {
        let allowed = input.range.map { CmsDateSets.daysBetween(showValues[$0.from], showValues[$0.to]) }
        let field = CmsDateSetField(theme: theme, input: input, days: allowed ?? [], selection: textBinding(input.name))
        #if os(iOS)
        // The form default only applies to single dates. Existing sets stay inline.
        if input.picker == "floating" {
            let excluded = excludedDays(input)
            CmsFloatingDateSet(input: input, allowed: allowed.map { Set($0) }, excluded: excluded,
                               tint: theme.formSelected(theme.accent), theme: theme,
                               selection: textBinding(input.name))
            if conflicts(input, with: excluded) {
                issueLine(input.excludedDaysMessage ?? "A selected date is unavailable. Choose another date.")
            }
            if let description = input.description, !description.isEmpty {
                Text(description).font(theme.lettered(.formHint, theme.font(.footnote))).foregroundStyle(theme.formHint(theme.textSecondary))
            }
        } else { field }
        #else
        field
        #endif
    }

    private var hasDateConflict: Bool {
        #if os(iOS)
        return inputs.contains { field in
            guard field.excludedDaysFrom != nil, !hiddenNow.contains(field.name) else { return false }
            if field.timeRanges != nil {
                let excluded = excludedDays(field)
                return CmsActionForm.listItems(draft[field.name]).contains {
                    !excluded.isDisjoint(with: CmsDateSets.value(itemField: nil, $0["days"]))
                }
            }
            return field.type == "dates" && field.picker == "floating" && conflicts(field, with: excludedDays(field))
        }
        #else
        return false
        #endif
    }

    private func conflicts(_ input: CmsActionInputDef, with excluded: Set<String>) -> Bool {
        guard !excluded.isEmpty, case .text(let current)? = draft[input.name] else { return false }
        return !excluded.isDisjoint(with: CmsDateSets.value(itemField: nil, .string(current)))
    }

    private func excludedDays(_ input: CmsActionInputDef) -> Set<String> {
        guard let source = input.excludedDaysFrom else { return [] }
        let parts = source.split(separator: ".", maxSplits: 1)
        guard parts.count == 2, let row = chosenRow(String(parts[0])) else { return [] }
        let choice = String(parts[0])
        return CmsDateSets.exclusions(row[String(parts[1])], input: input, choice: choice,
                                      selected: showValues[choice], record: recordValues)
    }

    private func textBinding(_ name: String) -> Binding<String> {
        Binding(get: { if case .text(let t)? = draft[name] { return t } else { return "" } },
                set: { set(name, .text($0)) })
    }

    private func boolBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { if case .bool(let b)? = draft[name] { return b } else { return false } },
                set: { set(name, .bool($0)) })
    }

    private func tagsBinding(_ name: String) -> Binding<[String]> {
        Binding(get: { if case .tags(let items)? = draft[name] { return items } else { return [] } },
                set: { set(name, .tags($0)) })
    }

    /// Loads an idle query, or retries one stuck in `.error` from an earlier transient failure.
    private func ensureOrRetry(_ querySlug: String) {
        if case .error = runtime.state(for: querySlug) {
            runtime.invalidate(querySlug)
        } else {
            runtime.ensureLoaded(querySlug)
        }
    }

    private func textSuggestions(for input: CmsActionInputDef) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for raw in input.suggestions ?? [] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && seen.insert(trimmed.lowercased()).inserted { out.append(trimmed) }
        }
        if let sq = input.suggestionsQuery, case .ok(let result) = runtime.state(for: sq.querySlug) {
            for row in result.rows {
                guard let val = row[sq.valueColumn].map({ CmsCards.text($0) }).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }),
                      !val.isEmpty else { continue }
                if seen.insert(val.lowercased()).inserted { out.append(val) }
            }
        }
        return out
    }

    private func tagSuggestions(for input: CmsActionInputDef) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for val in textSuggestions(for: input) {
            if seen.insert(val.lowercased()).inserted { out.append(val) }
        }
        if let query = input.optionsQuery, let rows = choiceRows(input) {
            for row in rows {
                guard let val = row[query.valueColumn].map({ CmsCards.text($0) }), !val.isEmpty else { continue }
                if seen.insert(val.lowercased()).inserted { out.append(val) }
            }
        }
        for choice in input.options?.choices ?? [] {
            if !choice.value.isEmpty && seen.insert(choice.value.lowercased()).inserted { out.append(choice.value) }
        }
        return out
    }

    /// What names the saved record to its files, or nil while there is no such record.
    private func attachmentParams(_ spec: CmsInputAttachments) -> [String: CmsJSON]? {
        guard loaded, case .ready(let params) = CmsFormSteps.optionsParams(spec.params, values: recordValues.merging(showValues) { $1 }) else { return nil }
        return params
    }

    @ViewBuilder
    private func compactMultiline(_ input: CmsActionInputDef) -> some View {
        let editor = Group {
            if let readOnly {
                Text(readOnly.displayText(input))
                    .foregroundStyle(readOnly.values.draft[input.name] == nil
                                     ? theme.formHint(theme.textSecondary) : theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                CmsKeptLinesField(input: input, theme: theme, before: baselineText(input.name), isOnFill: true, text: textBinding(input.name))
            }
        }
        .font(theme.lettered(.formValue, theme.font(size: 16, weight: .regular)))
        .padding(.horizontal, 9)
        .frame(minHeight: 44)
        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .cmsInspectorID("Cms.recordForm.multiline")
        #if os(iOS)
        if readOnly == nil, locked == nil, !asItCame, let spec = input.attachments, runtime.mutationDefs[spec.add]?.action?.enabled == true {
            CmsAttachmentField(spec: spec, runtime: runtime, params: attachmentParams(spec), waiting: $waitingFiles,
                               preview: $previewAttachment) { editor }
        } else { editor }
        #else
        editor
        #endif
    }

    /// A choice input's rows as they stand (its list with `params` runs for these values).
    private func choiceRows(_ input: CmsActionInputDef) -> [[String: CmsJSON]]? {
        guard let query = input.optionsQuery else { return nil }
        let state: CmsRuntime.QueryState
        if (query.params ?? [:]).isEmpty {
            state = runtime.state(for: query.querySlug)
        } else if case .ready(let params) = CmsFormSteps.optionsParams(query.params, values: showValues) {
            state = runtime.optionList(query.querySlug, params: params)
        } else {
            return nil
        }
        if case .ok(let result) = state { return result.rows }
        return nil
    }

    /// A record loaded into the form: a choice that fills other inputs takes the
    /// row those inputs describe (`CmsActionOptionsQuery.choice(forValues:)`).
    private func applyLoadedChoice() {
        for input in inputs {
            guard let query = input.optionsQuery, query.fills != nil, let rows = choiceRows(input) else { continue }
            if case .text(let t)? = draft[input.name], !t.isEmpty { continue }
            var values: [String: String] = [:]
            for name in (query.fills ?? [:]).keys { if case .text(let t)? = draft[name] { values[name] = t } }
            guard let v = query.choice(forValues: values, rows: rows) else { continue }
            // Said by what the record holds already: it isn't something entered, to be kept.
            if keptAs != nil {
                if baseline[input.name] == draft[input.name] { baseline[input.name] = .text(v) }
                hold.settled(input.name, from: draft[input.name], to: .text(v))
            }
            draft[input.name] = .text(v)
        }
    }

    /// A choice somebody has just added fills what any other of its list does, once the list has it.
    private func fillFromAdded() {
        for name in addedChoices {
            guard let input = input(name), let query = input.optionsQuery, case .text(let chosen)? = draft[name],
                  let row = choiceRows(input)?.first(where: { $0[query.valueColumn].map { CmsCards.text($0) } == chosen }) else { continue }
            addedChoices.remove(name)
            draft.merge(CmsActionForm.lateFills(query, row: row, inputs: inputs, draft: draft)) { $1 }
        }
    }

    /// Changes when a filling choice's rows or value do.
    private var fillsKey: String {
        inputs.filter { $0.optionsQuery?.fills != nil }.map { input in
            let rows = choiceRows(input)?.count ?? -1
            let value: String = { if case .text(let t)? = draft[input.name] { return t } else { return "" } }()
            return "\(input.name)=\(rows)/\(value)"
        }.joined(separator: ";")
    }

    /// Sets an input; a choice list whose `params` name it loses its choice.
    private func set(_ name: String, _ value: CmsActionForm.Draft) {
        let changed = draft[name] != value
        if changed && rangeOverlap?.field == name { rangeOverlap = nil }
        draft[name] = value
        if changed, case .text(let answer) = value, let field = input(name), field.options != nil,
           let choice = CmsActionForm.resolvedRules(field, showValues).options?.choices.first(where: { $0.value == answer }),
           choice.suggestions != nil {
            CmsActionForm.suggest(choice, in: inputs, draft: &draft)
        }
        #if os(iOS)
        if changed, value == .bool(true), input(name)?.calendarCopy != nil { askForCalendar(name) }
        #endif
        // A choice that fills other inputs (`optionsQuery.fills`: a role sets its job and rate) sets them too.
        if changed, let input = input(name), let query = input.optionsQuery, query.fills != nil, case .text(let chosen) = value {
            let row = chosen.isEmpty ? nil : choiceRows(input)?.first { $0[query.valueColumn].map { CmsCards.text($0) } == chosen }
            for (k, v) in query.fillValues(row) { draft[k] = CmsActionForm.filled(v, self.input(k)) }
            if row == nil, !chosen.isEmpty { addedChoices.insert(name) } else { addedChoices.remove(name) }
        }
        // Or it leads elsewhere (`optionsQuery.opens`), once this change is over.
        if changed, let input = input(name), let query = input.optionsQuery, let opens = query.opens, case .text(let chosen) = value, !chosen.isEmpty,
           let record = opens.record(choiceRows(input)?.first { $0[query.valueColumn].map { CmsCards.text($0) } == chosen }) {
            DispatchQueue.main.async { leave(for: opens.page, query: opens.query, params: record) }
        }
        // An address typed by hand: where the one chosen before was no longer holds.
        if changed {
            if let input = input(name) {
                for (k, v) in CmsAddress.changes(of: input, among: inputs, to: nil) { draft[k] = .text(v) }
            }
            typedAddress = input(name)?.address == nil ? nil : name
        }
        failure = nil
        guard changed else { return }
        CmsActionForm.reconcileChoices(after: name, inputs: inputs, draft: &draft)
        resetDateSets(reading: name)
        for dependent in inputs where CmsFormSteps.dependsOn(dependent.optionsQuery?.params).contains(name) {
            if case .text(let t)? = draft[dependent.name], !t.isEmpty { set(dependent.name, .text("")) }
        }
    }

    private func issueLine(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .font(theme.lettered(.formError, theme.words(.footnote)))
            .foregroundStyle(theme.formError(Color.ripul(.danger)))
            .cmsInspectorID("Cms.recordForm.issue")
    }

    /// The earliest a date that must come after another (`after`) may take, as the input sheet's.
    private func lowerBound(_ input: CmsActionInputDef) -> Date? {
        if input.type == "timestamp", input.asksTimeOnly { return nil } // any time will do: an earlier one is the next day's
        if input.type == "date", input.after == nil, let key = input.minimumDateFrom,
           case .date(let start?)? = draft[key] { return start }
        guard let rule = input.after, case .date(let start?)? = draft[rule.input] else { return nil }
        return CmsActionForm.earliest(after: start, control: CmsActionForm.control(for: input))
    }

    /// Its day and time, or one of them, in the form's way of choosing one.
    @ViewBuilder
    private func momentField(_ input: CmsActionInputDef, label: String) -> some View {
        let control = CmsActionForm.control(for: input)
        let style = CmsDatePickerStyle.resolve(input, form: form)
        if control == .dateTime, let range = localEditor?.timestampBounds[input.name] {
            let justTime = input.asksTimeOnly || CmsCalendar.current.isDate(range.lowerBound, inSameDayAs: range.upperBound)
            DatePicker(selection: dateBinding(input.name), in: input.asksTimeOnly ? .distantPast ... .distantFuture : range,
                       displayedComponents: justTime ? [.hourAndMinute] : [.date, .hourAndMinute]) {
                CmsNameBeside(theme: theme, name: label, usual: raisedCards ? theme.textPrimary : .primary)
            }
            .font(raisedCards ? theme.font(size: 17, weight: .regular) : theme.font(.body))
        } else if style == .sheet {
            DatePicker(selection: dateBinding(input.name),
                       displayedComponents: control == .date ? [.date] : input.asksTimeOnly ? [.hourAndMinute] : [.date, .hourAndMinute]) { CmsFieldName(label) }
        } else {
            CmsDatePickerRow(label: label, selection: dateBinding(input.name), lower: lowerBound(input),
                             dateOnly: control == .date, style: style,
                             tint: theme.formSelected(theme.primary), timeOnly: input.asksTimeOnly) { carried.settle() }
                .lettered(theme)
                .underlined(input.look == "underline" ? theme : nil)
        }
    }

    /// What one that has to be given starts at, and never before what it must come after.
    private func usualMoment(_ input: CmsActionInputDef) -> Date {
        var asked = CmsActionInputDef(name: input.name, type: input.type, required: true)
        asked.timeOnly = input.timeOnly
        guard case .date(let usual?)? = CmsActionForm.initialDraft([asked])[input.name] else { return Date() }
        return max(usual, lowerBound(input) ?? .distantPast)
    }

    /// The moment as it is given, nil while it isn't.
    private func givenMoment(_ input: CmsActionInputDef) -> Binding<Date?> {
        Binding(get: { if case .date(let day)? = draft[input.name] { return day } else { return nil } }, set: { day in
            if let day { dateBinding(input.name).wrappedValue = day } else { draft[input.name] = .date(nil); failure = nil }
        })
    }

    private func hasMoment(_ input: CmsActionInputDef) -> Binding<Bool> {
        let given = givenMoment(input)
        return Binding(get: { given.wrappedValue != nil }, set: { given.wrappedValue = $0 ? usualMoment(input) : nil })
    }

    @ViewBuilder
    private func choiceField(_ input: CmsActionInputDef, label: String, sharesRow: Bool) -> some View {
        if input.look == "tile", input.choiceStyle != "times" {
            CmsPropertyTileChoice(
                runtime: runtime,
                input: input,
                label: label,
                selection: choiceBinding(input),
                formValues: showValues,
                labelFor: { self.input($0)?.displayLabel ?? $0 },
                fill: { values.fill($0) },
                disabled: loading
            )
        } else {
            CmsRecordChoicePicker(runtime: runtime, input: input, label: label, selection: choiceBinding(input),
                                  formValues: showValues, labelFor: { self.input($0)?.displayLabel ?? $0 },
                                  fill: { values.fill($0) }, disabled: loading, inCard: onCards,
                                  sharesRow: sharesRow, raised: raisedCards,
                                  badge: reviewPage?.fixed.contains(input.name) == true ? nil : badge(input),
                                  fixed: reviewPage?.fixed.contains(input.name) == true || shut(input),
                                  autoOpen: input.autoOpen == true && opensChoices,
                                  stepTitle: form?.steps.first { CmsFormSteps.inputNames($0).contains(input.name) }?.title,
                                  note: suggestionNote(input),
                                  required: { self.input($0)?.isRequired ?? false }, own: baselineText(input.name),
                                  tileColour: input.tile?.color.flatMap(chosenLook)?.color)
                // The heading belongs with the times under it, closer than a panel's other rows.
                .padding(.top, panelSections && input.look == "header" ? 3 : 0)
                .padding(.bottom, panelSections && input.look == "header" ? -25 : 0)
        }
    }

    private func confirmedDay(_ input: CmsActionInputDef) -> some View {
        let dates = input.dayPickerDates()
        let selection = Binding<Date?>(get: {
            if case .date(let day) = draft[input.name] { return day }
            return nil
        }, set: { day in
            if let day { dateBinding(input.name).wrappedValue = day }
        })
        return CmsDatePickerRow(input: input, form: form, selection: selection,
                                suggestion: dates.suggestion, lower: lowerBound(input),
                                upper: dates.latest, tint: theme.primary)
            .lettered(theme)
            .underlined(input.look == "underline" ? theme : nil)
    }

    private func checksTimeOnPick(_ input: CmsActionInputDef) -> Bool {
        input.type == "timestamp" && input.after?.checkOnPick == true
    }

    // A UIKit popover must finish dismissing before another presentation can begin.
    // Defer to the next run-loop turn so UIKit finishes tearing down the popover's
    // `UITransitionView` before SwiftUI presents the alert.
    private func showTimeIssue() {
        guard let message = pendingTimeIssue else { return }
        pendingTimeIssue = nil
        DispatchQueue.main.async {
            activeAlert = .timeIssue(message)
        }
    }

    /// What was picked, on the day a `timeOnly` input has.
    private func moment(_ picked: Date, for input: CmsActionInputDef) -> Date {
        guard input.type == "timestamp", input.asksTimeOnly else { return picked }
        func held(_ name: String?) -> Date? { name.flatMap { if case .date(let day)? = draft[$0] { return day } else { return nil } } }
        // Between bounds it is the first such time in them.
        let least = localEditor?.timestampBounds[input.name]?.lowerBound.addingTimeInterval(-60)
        return CmsTimeOnly.moment(picked, current: held(input.name), after: held(input.after?.input) ?? least)
    }

    private func openFloating(_ input: CmsActionInputDef) {
        proposedDate = nil
        if checksTimeOnPick(input), case .date(let value?)? = draft[input.name] {
            proposedDate = value
        } else if (input.startEmpty == true || checksTimeOnPick(input)) && !hasDate(input.name) {
            let day = input.pickerDayFrom.flatMap { recordValues.string($0) }
            let start = input.after.flatMap { rule -> Date? in
                if case .date(let from)? = draft[rule.input] { return from }
                return nil
            }
            if input.type == "time", case .string(let clock)? = input.defaultValue {
                proposedDate = CmsActionForm.parseTime(clock)
            }
            if proposedDate == nil {
                proposedDate = CmsActionForm.pickerSuggestion(day: day, after: start, useStart: checksTimeOnPick(input))
            }
        }
        floatingDate = input.name
    }

    private func floatingBinding(_ input: CmsActionInputDef) -> Binding<Date> {
        guard let initial = proposedDate, floatingDate == input.name else { return dateBinding(input.name) }
        return Binding(get: { proposedDate ?? initial }, set: { proposedDate = $0 })
    }

    /// A day with nothing in it when the form opened. The system's picker would show today, as though it had been answered.
    private func opensEmpty(_ name: String) -> Bool {
        if case .date(nil)? = baseline[name] { return true } else { return false }
    }

    private func hasDate(_ name: String) -> Bool {
        if case .date(_?)? = draft[name] { return true } else { return false }
    }

    /// A set of days whose range reads `name` starts again for the new range
    /// (all its days, or none), as the web's form does (CmsDateSets).
    private func resetDateSets(reading name: String) {
        for set in CmsDateSets.readingRange(inputs, changed: name) {
            guard let range = set.range else { continue }
            let values = showValues
            draft[set.name] = .text(CmsDateSets.forRange(defaultSelection: set.defaultSelection,
                                                         values[range.from], values[range.to]).joined(separator: ","))
        }
    }

    /// A date; moving one that another must come after moves that one too,
    /// keeping the length between (as moving an event's start does).
    private func dateBinding(_ name: String) -> Binding<Date> {
        Binding(
            get: { if case .date(let d?)? = draft[name] { return d } else { return Date() } },
            set: { picked in
                let value = input(name).map { moment(picked, for: $0) } ?? picked
                let previous: Date? = { if case .date(let d)? = draft[name] { return d } else { return nil } }()
                draft[name] = .date(value)
                failure = nil
                for later in inputs where later.type == "date" && later.minimumDateFrom == name && later.after == nil {
                    if case .date(let end?)? = draft[later.name], end < value {
                        draft[later.name] = .date(value)
                        resetDateSets(reading: later.name)
                    }
                }
                if previous.map({ CmsActionForm.dateString($0) }) != CmsActionForm.dateString(value) { resetDateSets(reading: name) }
                if let previous {
                    for later in inputs {
                        guard let rule = later.after, rule.input == name, case .date(let own?)? = draft[later.name] else { continue }
                        draft[later.name] = .date(carried.move(later.name, own, by: rule, from: previous, to: value))
                    }
                    for list in inputs where list.durationList?.windowStart == name {
                        if case .list(let items, let removed)? = draft[list.name],
                           let moved = list.durationList?.moved(items, from: previous, to: value) { draft[list.name] = .list(moved, removed: removed) }
                    }
                }
            })
    }
}

/// A duration (an integer in `seconds` or `minutes`), edited as hours and minutes.
struct CmsDurationField: View {
    let label: String
    let unit: String
    @Binding var value: String

    private var perMinute: Int { unit == "seconds" ? 60 : 1 }
    private var minutes: Int { (Int(Double(value) ?? 0)) / perMinute }

    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                RipulPicker("Hours", selection: Binding(get: { minutes / 60 }, set: { set($0 * 60 + minutes % 60) })) {
                    ForEach(0..<24) { Text("\($0) h").tag($0) }
                }
                RipulPicker("Minutes", selection: Binding(get: { minutes % 60 }, set: { set(minutes / 60 * 60 + $0) })) {
                    ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        } label: { CmsFieldName(label) }
        .accessibilityValue(CmsFormText.duration(Double(minutes)))
    }

    private func set(_ minutes: Int) { value = String(minutes * perMinute) }
}

/// A choice from a query, with a picture beside each choice when the input
/// names an `imageColumn` (a pushed list); a menu otherwise.
struct CmsRecordChoicePicker: View {
    @ObservedObject var runtime: CmsRuntime
    let input: CmsActionInputDef
    let label: String
    @Binding var selection: String
    /// The form's values, for `optionsQuery.params`.
    let formValues: [String: CmsJSON]
    /// Another input's label ("Choose Industry first").
    let labelFor: (String) -> String
    /// The form's template filler (`optionsQuery.emptyChoice`'s line).
    var fill: (String) -> String = { _ in "" }
    var disabled: Bool = false
    var inCard: Bool = false
    var sharesRow: Bool = false
    /// On a raised card of its own: the ring is drawn, and each has a line's room to be pressed in.
    var raised: Bool = false
    @Environment(\.cmsRaisedSteps) private var isInSteps
    private var theme: CmsPortalTheme { !raised ? runtime.theme : isInSteps ? runtime.theme.onRaisedSteps : runtime.theme.onRaisedCards }
    /// A `header` choice's chip, and whether what is chosen can be changed here.
    var badge: CmsDropdownChoice.Badge? = nil
    var fixed = false
    /// Its list opens with the form, once, when there is a choice to make.
    var autoOpen = false
    var stepTitle: String? = nil
    /// Under the choice in place of the input's description, such as where a suggested one comes from.
    var note: String? = nil
    @State private var presentingChoices = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The empty choice's own label and line, when the list names one.
    private var empty: CmsDropdownChoice.Empty? {
        guard let e = input.optionsQuery?.emptyChoice else { return nil }
        let line = e.description.map(fill).flatMap { $0.isEmpty ? nil : $0 }
        return CmsDropdownChoice.Empty(label: e.label, description: line)
    }

    private var gridDays: CmsDayOfMonthGridPicker.Days {
        guard let range = input.dayRange else { return .month }
        return CmsDayGridDates(from: formValues[range.from], until: formValues[range.until])
            .map { .dates($0, legend: range.legend) } ?? .unknown
    }

    private func cardRadioBox(_ option: CmsFormChoice, picture: CmsColumnPresentation?) -> some View {
        let selected = option.value == selection
        return Button { selection = option.value } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(selected ? theme.formSelected(theme.accent) : theme.textSecondary)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    CmsChoiceName(mark: option.mark, theme: theme) {
                        Text(option.label)
                            .font(theme.lettered(.formChoice, theme.font(size: 16, weight: .semibold)))
                            .foregroundStyle(theme.formChoice(theme.textPrimary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let desc = option.description, !desc.isEmpty {
                        Text(desc)
                            .font(theme.lettered(.formHint, theme.font(size: 13, weight: .regular)))
                            .foregroundStyle(theme.formHint(theme.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? theme.formSelected(theme.accent).opacity(0.06) : theme.paper)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? theme.formSelected(theme.accent) : theme.formLine(theme.divider), lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// On a raised card: bold names a good step apart, read one by one, where the site has no lettering of its own for them.
    private var isSpaced: Bool { raised && theme.partFont(.formChoice) == nil }
    @Environment(\.cmsEvenFields) private var isEven
    /// Each as tall as its line, ten apart, and pressed up to halfway to the next: small words in a list, as ticks that follow each other are.
    private var isClose: Bool { isEven && !isSpaced }

    private func cardOption(_ option: CmsFormChoice, _ picture: CmsColumnPresentation?) -> some View {
        let selected = option.value == selection
        return Button { selection = option.value } label: {
            HStack(spacing: isSpaced ? 12 : isClose ? 8 : 10) {
                if raised {
                    CmsRadioRing(theme: theme, selected: selected, size: isSpaced ? 24 : 20).frame(width: isSpaced ? 22 : 20)
                } else {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? theme.formSelected(theme.accent) : theme.textSecondary)
                        .accessibilityHidden(true)
                }
                CmsChoiceRow(option: option, picture: picture, theme: theme, raised: raised)
            }
            .frame(maxWidth: .infinity, minHeight: isClose ? 22.5 : 40, alignment: .leading)
            .contentShape(Rectangle().inset(by: isClose ? -5 : 0))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func lineOption(_ option: CmsFormChoice, _ picture: CmsColumnPresentation?) -> some View {
        let selected = option.value == selection
        return Button { selection = option.value } label: {
            HStack(spacing: 12) {
                CmsChoiceRow(option: option, picture: picture, theme: theme, raised: raised)
                Spacer(minLength: 0)
                CmsRadioRing(theme: theme, selected: selected, size: 22)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choiceFailure(_ message: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(theme.lettered(.formLabel, theme.words(.subheadline))).cmsFormLabel(theme)
            Text(message).font(theme.lettered(.formError, theme.words(.footnote))).foregroundStyle(theme.formError(Color.ripul(.danger)))
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) {
                Label("Try again", systemImage: "arrow.clockwise").frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Retry \(label)")
            .cmsInspectorID("Cms.recordForm.retryChoice")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A choice just added, shown until the list has it.
    @State private var added: CmsFormChoice?

    /// Whether the form can't do without another input's answer, for a chooser of free times (`CmsTimesChoice`).
    var required: (String) -> Bool = { _ in true }
    /// What the form opened with, for the same.
    var own = ""
    /// The colour of what the input's `tile.color` names has chosen, where that choice has one of its own.
    var tileColour: String? = nil

    var body: some View {
        Group {
            if input.choiceStyle == "times", input.optionsQuery != nil {
                CmsTimesChoice(runtime: runtime, input: input, label: label, selection: $selection, formValues: formValues,
                               labelFor: labelFor, required: required, own: own, disabled: disabled || fixed)
            } else if let query = input.optionsQuery {
                switch CmsFormSteps.optionsParams(query.params, values: formValues) {
                case .waiting(let on):
                    // Waits on the inputs its params name.
                    let first = "Choose \(on.map { CmsFormText.named(labelFor($0)) }.joined(separator: ", ")) first"
                    // Beside answers the site letters, as quiet as "Choose" is on one that can be answered.
                    let quiet = theme.formHint(theme.partFont(.formValue) == nil ? Color.ripul(.textTertiary) : theme.textSecondary)
                    Group {
                        if input.look == "underline", CmsActionForm.choiceStyle(input, themeInputs: runtime.themeConfig?.inputs) == "dropdown" {
                            // The field it will be, so that the form stays as it is when it has its list.
                            CmsUnderlinedValue(theme: theme, label: label, value: first, tint: quiet, mark: "chevron.up.chevron.down")
                        } else {
                            LabeledContent { Text(first).cmsLettered(theme, .formValue).foregroundStyle(quiet) } label: { CmsFieldName(label) }
                        }
                    }
                    .cmsInspectorID("Cms.recordForm.choiceWaiting")
                case .ready(let params):
                    if (query.params ?? [:]).isEmpty {
                        switch runtime.state(for: query.querySlug) {
                        case .ok(let result):
                            choices(rows: result.rows, query: query, params: params)
                        case .error(let message):
                            if !input.isRequired, query.whenNone == "hide", !runtime.connectivity.isOnline {
                                EmptyView()
                            } else {
                                choiceFailure(message) { runtime.invalidate(query.querySlug) }
                            }
                        default:
                            LabeledContent { ProgressView() } label: { CmsFieldName(label) }
                        }
                    } else {
                        // A list with `params` runs its query for these params,
                        // once, in the runtime (`ensureOptionList`).
                        Group {
                            switch runtime.optionList(query.querySlug, params: params) {
                            case .ok(let result):
                                choices(rows: result.rows, query: query, params: params)
                            case .error(let message):
                                if !input.isRequired, query.whenNone == "hide", !runtime.connectivity.isOnline {
                                    EmptyView()
                                } else {
                                    choiceFailure(message) {
                                        runtime.ensureOptionList(query.querySlug, params: params, reload: true)
                                    }
                                }
                            default:
                                LabeledContent { ProgressView() } label: { CmsFieldName(label) }
                            }
                        }
                        .task(id: String(runtime.optionListGeneration) + ":" + CmsRuntime.optionListKey(query.querySlug, params: params)) {
                            runtime.ensureOptionList(query.querySlug, params: params)
                        }
                    }
                }
            } else {
                let options = CmsActionForm.resolvedRules(input, formValues).options
                choices(options: (options?.choices ?? []).map(CmsFormChoice.init(column:)),
                        picture: nil, query: nil, params: [:])
            }
        }
        .cmsInspectorID("Cms.recordForm.choice")
    }

    private func choices(rows: [[String: CmsJSON]], query: CmsActionOptionsQuery, params: [String: CmsJSON]) -> some View {
        var options = runtime.marked(CmsDropdownChoice.options(rows: rows, query: query), of: input)
        if let added, !options.contains(where: { $0.value == added.value }) { options.append(added) }
        let picture = CmsDropdownChoice.picture(input: input, query: query)
        return choices(options: options, picture: picture, query: query, params: params)
    }

    /// `choiceStyle`: `menu` (the default without pictures), a pushed `list`
    /// (with pictures, a search field or an add row), or `inline` rows.
    @ViewBuilder
    private func choices(options: [CmsFormChoice], picture: CmsColumnPresentation?,
                         query: CmsActionOptionsQuery?, params: [String: CmsJSON]) -> some View {
        let resolved = CmsActionForm.choiceStyle(input, themeInputs: runtime.themeConfig?.inputs)
        // A dropdown can't search, and adds only by asking for a name: else those keep the list.
        let listed = input.searchable == true || (query?.create != nil && !(resolved == "dropdown" && query?.create?.ask != nil))
        let style = (resolved == "dropdown" && listed ? nil : resolved) ?? (picture != nil || listed ? "list" : "menu")
        switch style == "menu" && listed ? "list" : style {
        case "menu" where input.look == "inlineValue" && inCard && input.isRequired && theme.partFont(.formValue) == nil:
            LabeledContent {
                RipulPicker(label, selection: $selection) {
                    if selection.isEmpty { Text(input.placeholder ?? "Choose").tag("") }
                    ForEach(options) { Text($0.menuLabel).tag($0.value) }
                }
                .labelsHidden().pickerStyle(.menu).tint(theme.formValue(theme.accent))
                .disabled(disabled)
            } label: {
                CmsNameBeside(theme: theme, name: label, usual: theme.textSecondary)
            }
        case "segmented" where input.look == "system" && !typeSize.isAccessibilitySize:
            CmsSystemSegments(theme: theme, label: label, options: options, selection: $selection)
                .disabled(disabled)
        case "inline" where input.look == "circle" && input.isRequired:
            CmsCircleChoices(theme: theme, items: options.map { option in
                .init(id: option.value, label: option.label, selected: selection == option.value) {
                    selection = option.value
                }
            }).disabled(disabled)
        case "segmented" where input.look == "track":
            CmsSegmentedTrack(theme: theme, options: options.map { .init(value: $0.value, label: $0.label) },
                              selection: $selection, disabled: disabled)
                .accessibilityLabel(label)
                .cmsInspectorID("Cms.recordForm.segmented")
                .padding(.bottom, 6)
        case "segmented":
            CmsSegmentedChoicePicker(theme: theme, label: label, options: options, selection: $selection,
                                     disabled: disabled, pill: input.look == "pill", outline: input.look == "outline")
        case "dropdown":
            CmsDropdownChoice(runtime: runtime, label: label, options: options, picture: picture,
                              allowsNone: !input.isRequired, empty: empty, query: query, selection: $selection,
                              compact: input.look == "compact" || input.look == "compactCapsule",
                              capsule: input.look == "capsule" || input.look == "compactCapsule",
                              underlined: input.look == "underline", raised: raised, fallbackIcon: input.icon, sharesRow: sharesRow,
                              readOnly: fixed, header: input.look == "header", badge: badge,
                              placeholder: input.placeholder, autoOpen: autoOpen && !fixed && !disabled, ownList: input.autoOpen == true,
                              adding: query?.create?.ask.map { .init(ask: $0, listParams: params, added: $added) })
        case "iconGrid", "colorGrid":
            CmsChoiceGrid(runtime: runtime, theme: theme, input: input, options: options, picture: picture, selection: $selection, disabled: disabled,
                          chosenColour: tileColour ?? input.tile?.color.flatMap { formValues[$0]?.displayString })
        case "chips":
            CmsChipsChoicePicker(
                theme: theme,
                label: label,
                hideLabel: input.look == "plain",
                options: options,
                selection: $selection,
                disabled: disabled
            )
        case "cards":
            VStack(alignment: .leading, spacing: 10) {
                if !label.isEmpty {
                    Text(label)
                        .font(theme.lettered(.formLabel, theme.font(size: 14, weight: .regular)))
                        .foregroundStyle(theme.formLabel(theme.textSecondary))
                }
                if let none = CmsActionForm.emptyChoice(input) {
                    let noneOpt = CmsFormChoice(value: "", label: empty?.label ?? none.label, description: empty?.description, row: [:])
                    cardRadioBox(noneOpt, picture: nil)
                }
                ForEach(options) { option in
                    cardRadioBox(option, picture: picture)
                }
            }
        case "dayOfMonthGrid":
            CmsDayOfMonthGridPicker(theme: theme, label: label, days: gridDays, extras: options,
                                    selection: $selection, disabled: disabled)
        case "inline" where inCard:
            // Inline Picker outside a system Form falls back to a wheel.
            VStack(alignment: .leading, spacing: isSpaced ? 18 : isClose ? 10 : raised ? 0 : 4) {
                if !raised || input.look != "plain" {
                    Text(label).font(theme.lettered(.formLabel, theme.font(size: 14, weight: .regular)))
                        .foregroundStyle(theme.formLabel(theme.textSecondary))
                }
                if let none = CmsActionForm.emptyChoice(input) {
                    cardOption(CmsFormChoice(value: "", label: none.label, description: empty?.description, row: [:]), picture)
                }
                if raised && isInSteps {
                    // A step's own question: a line to each, with its ring at the end.
                    ForEach(options) { option in
                        lineOption(option, picture)
                        if option.id != options.last?.id { CmsFormLine(theme: theme) }
                    }
                } else {
                    ForEach(options) { cardOption($0, picture) }
                }
            }
            .padding(.top, isClose && input.look != "plain" ? 6 : 0).padding(.bottom, isClose ? 6 : 0)
        case "inline":
            let picker = RipulPicker(selection: $selection) {
                // An optional input's empty choice is the first row, so a choice made can be taken back.
                if let none = CmsActionForm.emptyChoice(input) {
                    CmsChoiceRow(option: CmsFormChoice(value: "", label: none.label, description: empty?.description, row: [:]),
                                 picture: nil, theme: theme).tag("")
                }
                ForEach(options) { option in
                    CmsChoiceRow(option: option, picture: picture, theme: theme).tag(option.value)
                }
            } label: { CmsFieldName(label) }
            #if os(iOS)
            .pickerStyle(.inline)
            #endif
            // `look: "plain"`: the heading above it asks already; VoiceOver still reads the label.
            if input.look == "plain" { picker.labelsHidden() } else { picker }
        case "list":
            let fullScreen = input.choicePresentation == "fullScreen"
            let destination = CmsChoiceListScreen(runtime: runtime, title: fullScreen ? input.placeholder ?? label : label,
                                    options: options, picture: picture,
                                    searchable: input.searchable == true, query: query,
                                    listParams: params, selection: $selection, added: $added,
                                    empty: CmsActionForm.emptyChoice(input).map {
                                        .init(value: "", label: empty?.label ?? $0.label, description: empty?.description, row: [:])
                                    },
                                    fullScreen: fullScreen, subtitle: stepTitle)
                .environmentObject(runtime)
            #if os(iOS)
            if fullScreen {
                Button { presentingChoices = true } label: { choiceLabel(options, fullScreen: true) }
                    .buttonStyle(.plain)
                    .cmsCover(isPresented: $presentingChoices) { destination }
            } else {
                NavigationLink { destination } label: { choiceLabel(options) }
            }
            #else
            NavigationLink { destination } label: { choiceLabel(options) }
            #endif
        default:
            CmsMenuChoice(theme: theme, label: label, selection: $selection, shown: options.first { $0.value == selection }?.menuLabel ?? (input.isRequired ? "Choose" : empty?.label ?? "None"),
                          waits: selection.isEmpty && input.isRequired) {
                // One that has to be answered has nothing to go back to once it is.
                if !input.isRequired || selection.isEmpty { Text(input.isRequired ? "Choose" : empty?.label ?? "None").tag("") }
                ForEach(options) { Text($0.menuLabel).tag($0.value) }
            }
        }
    }

    @ViewBuilder
    private func choiceLabel(_ options: [CmsFormChoice], fullScreen: Bool = false) -> some View {
        let answer = fullScreen && selection.isEmpty ? input.placeholder ?? "Choose" :
            options.first { $0.value == selection }?.label ?? (selection.isEmpty ? input.placeholder ?? "Choose" : selection)
        if input.look == "underline" {
            VStack(alignment: .leading, spacing: 7) {
                Text(label).font(theme.lettered(.formLabel, theme.font(size: 14, weight: .regular)))
                    .foregroundStyle(theme.formLabel(fullScreen ? theme.accent : theme.textSecondary))
                HStack {
                    Text(answer).font(theme.lettered(.formValue, theme.font(size: 18, weight: .medium)))
                        .foregroundStyle(selection.isEmpty ? theme.formHint(theme.textSecondary) : theme.formValue(theme.accent))
                    Spacer()
                    if inCard {
                        Image(systemName: "chevron.right").font(raised ? .footnote.weight(.semibold) : nil).foregroundStyle(theme.textSecondary).accessibilityHidden(true)
                    }
                }
                CmsFormLine(theme: theme)
                if let hint = note ?? (fullScreen && selection.isEmpty ? input.description : nil), !hint.isEmpty {
                    Text(hint).font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(theme.textSecondary))
                }
            }
            .padding(.top, 6).padding(.bottom, isEven ? 0 : 6)
            .contentShape(Rectangle())
        } else if inCard {
            VStack(alignment: .leading, spacing: 6) {
                if input.look != "plain" && !label.isEmpty {
                    Text(label)
                        .font(theme.lettered(.formLabel, theme.font(size: 12, weight: .semibold)))
                        .foregroundStyle(theme.formLabel(theme.textSecondary))
                }
                HStack(spacing: 8) {
                    Text(answer)
                        .font(theme.lettered(.formValue, theme.font(size: 15, weight: selection.isEmpty ? .regular : .medium)))
                        .foregroundStyle(selection.isEmpty ? theme.formHint(theme.textSecondary) : theme.formValue(theme.textPrimary))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        } else {
            LabeledContent {
                Text(answer).cmsLettered(theme, .formValue)
                    .foregroundStyle(selection.isEmpty ? theme.formHint(Color.ripul(.textSecondary)) : theme.formValue(Color.ripul(.textSecondary)))
            } label: { CmsFieldName(label) }
                // All of the row, and not its words alone: a plain button is pressed where something is drawn.
                .contentShape(Rectangle())
        }
    }
}

/// One choice: its value, label, a line under it, its row (for a picture), and optional visual styling.
struct CmsFormChoice: Identifiable, Equatable {
    var value: String
    var label: String
    var description: String?
    var trailing: String? = nil
    var row: [String: CmsJSON]
    var icon: String? = nil
    var color: String? = nil
    var dot: Bool? = nil
    /// The heading it stands under in a grid of many.
    var group: String? = nil
    /// How it says that a plan has to open it (the input's `unavailable`), on one that this person's plan doesn't have.
    var mark: [String: CmsJSON]? = nil
    var id: String { value }

    /// In a system menu the mark is words: beside the name where a row has one line, or before the line under it.
    var menuLabel: String { [label, mark?.string("label")].compactMap { $0 }.joined(separator: " · ") }
    var menuLine: String? {
        let words = [mark?.string("label"), description].compactMap { $0 }.joined(separator: " · ")
        return words.isEmpty ? nil : words
    }

    /// Keep static choice icons and row-driven dropdown badges independent.
    var rowIcon: String? {
        guard !row.isEmpty, let icon, !icon.isEmpty else { return nil }
        return icon
    }
}

extension CmsFormChoice {
    init(column: CmsColumnChoice) {
        self.init(value: column.value, label: column.label ?? column.value,
                  description: column.description, row: [:], icon: column.icon, color: column.color, dot: column.dot,
                  group: column.group.flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// A choice's label with its description under it, and its picture.
/// What the step before was answered with, over the way back to it: a name, and under it what goes with the name.
private struct CmsStepRecap: View {
    let text: String
    let theme: CmsPortalTheme

    var body: some View {
        let lines = text.split(separator: "\n", maxSplits: 1).map(String.init)
        VStack(alignment: .leading, spacing: 2) {
            if let name = lines.first { Text(name).font(theme.font(.headline, weight: .semibold)).foregroundStyle(theme.textPrimary) }
            if lines.count > 1 { Text(lines[1]).font(theme.font(.callout)).foregroundStyle(theme.textSecondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct CmsChoiceRow: View {
    let option: CmsFormChoice
    let picture: CmsColumnPresentation?
    let theme: CmsPortalTheme
    var raised = false
    /// A tap goes on to the next step: it is the title of a card that leads somewhere, as a page's rows are.
    var leads = false

    var body: some View {
        HStack(spacing: 10) {
            if let candidates = picture?.pictureCandidates(option.row), !candidates.isEmpty {
                CmsColumnPicture(candidates: candidates, size: 28, cornerRadius: 6)
            }
            VStack(alignment: .leading, spacing: 2) {
                CmsChoiceName(mark: option.mark, theme: theme) {
                    Text(option.label)
                        .font(theme.lettered(.formChoice, raised ? theme.font(.headline, weight: .semibold, size: 18) : theme.font(.body)))
                        .fontWeight(leads ? .semibold : nil)
                        .foregroundStyle(theme.formChoice(theme.textPrimary))
                }
                if let description = option.description {
                    Text(description)
                        .font(theme.lettered(.formHint, theme.font(.footnote)))
                        .foregroundStyle(theme.formHint(theme.textSecondary))
                }
            }
        }
    }
}

extension CmsChoiceListScreen {
    /// Present the same full-screen choice list from a host with local options.
    public init(runtime: CmsRuntime, title: String, choices: [CmsColumnChoice],
                selection: Binding<String>, searchable: Bool = false) {
        self.init(runtime: runtime, title: title, options: choices.map(CmsFormChoice.init(column:)),
                  picture: nil, searchable: searchable, query: nil, listParams: [:],
                  selection: selection, fullScreen: true)
    }
}

/// A choice list pushed in the form's stack: the system's rows with a
/// checkmark, a search field with `searchable`, and with `create` a row that
/// adds the searched text as a new choice.
public struct CmsChoiceListScreen: View {
    @ObservedObject var runtime: CmsRuntime
    let title: String
    let options: [CmsFormChoice]
    let picture: CmsColumnPresentation?
    let searchable: Bool
    /// The list's own query, for one that can be added to (`create`).
    let query: CmsActionOptionsQuery?
    let listParams: [String: CmsJSON]
    @Binding var selection: String
    /// One that was added, shown until the list has it. A binding, and nothing here is a closure: with one of those this screen
    /// looked new each time the form was drawn, and on iOS 18 that drew the form again, for good (25 December 2026, `ChoiceChecks`).
    var added: Binding<CmsFormChoice?>?
    /// What an optional input offers to take its choice back.
    var empty: CmsFormChoice? = nil
    var fullScreen = false
    var subtitle: String? = nil
    @State private var dismiss = CmsDismissal()
    @State private var search = ""
    @State private var creating = false
    @State private var failure: String?
    /// There was a choice to take back as the list opened.
    @State private var hadChoice = false

    private var create: CmsOptionsCreate? { query?.create }

    private var shown: [CmsFormChoice] {
        let t = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return options }
        return options.filter { $0.label.localizedCaseInsensitiveContains(t) || ($0.description?.localizedCaseInsensitiveContains(t) ?? false) }
    }

    /// The rows: the empty choice first, unless something is searched for.
    private var offered: [CmsFormChoice] {
        guard hadChoice, let empty, search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return shown }
        return [empty] + shown
    }

    /// Under the headings the site gives them, and one list while something is searched for.
    private var headed: [(heading: String?, choices: [CmsFormChoice])] {
        guard let query, search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [(nil, offered)] }
        return query.headed(offered, row: \.row)
    }

    @FocusState private var searchFocused: Bool
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.cmsBackArrow) private var arrow
    #endif

    public var body: some View {
        Group {
            #if os(iOS)
            if fullScreen { fullScreenBody } else { pushedList }
            #else
            pushedList
            #endif
        }
        .onAppear { hadChoice = !selection.isEmpty }
        .cmsDismisses(dismiss)
    }

    private var pushedList: some View {
        rows
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .modifier(CmsChoiceSearch(enabled: searchable || create != nil, text: $search))
    }

    #if os(iOS)
    private var fullScreenBody: some View {
        let theme = runtime.theme
        let own = CmsMasthead.style(runtime.themeConfig, named: nil)
        // A site whose pages have their title beside Back has it so here too, beside an open iPhone Duo's clock.
        let style = own.barTitleLeading && !typeSize.isAccessibilitySize ? own.placingTitle("navigationBar") : own
        return Group {
            if style.leadingTitle {
                // scroll-ok: round the whole page, which doesn't scroll: only the list on its card does
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        CmsMastheadBand(style: style, theme: theme, title: title, subtitle: subtitle,
                                        topInset: geometry.safeAreaInsets.top, extraBottom: style.overlap)
                            .environment(\.cmsLeadingBack, AnyView(closeArrow))
                            .fixedSize(horizontal: false, vertical: true)
                        choicesCard(style)
                    }
                    .ignoresSafeArea(edges: .top)
                }
            } else {
                VStack(spacing: 0) {
                    ownHeader(style)
                    choicesCard(style)
                }
            }
        }
        .background(theme.background.ignoresSafeArea())
        .modifier(CmsMastheadBars(lightContent: style.lightStatusBar))
        .tint(theme.primary)
    }

    /// The site's arrow, as its pages have it.
    private var closeArrow: some View {
        CmsBandArrow(image: arrow, identifier: "Cms.recordForm.choiceBack") { dismiss() }
    }

    private func ownHeader(_ style: CmsMasthead.Style) -> some View {
        let theme = runtime.theme
        return HStack(spacing: 12) {
            closeArrow
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(theme.font(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(theme.font(.subheadline)).opacity(style.subtitleOpacity) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.color(role: style.text))
        .padding(.horizontal, 10).padding(.vertical, 20)
        .padding(.bottom, style.overlap)
        .background(CmsMastheadFill(style: style, theme: theme).ignoresSafeArea(edges: [.top, .horizontal]))
    }

    /// The search and the choices on one card, down to the foot of the screen.
    private func choicesCard(_ style: CmsMasthead.Style) -> some View {
        let theme = runtime.theme
        return VStack(spacing: 0) {
            if searchable || create != nil {
                CmsFormSearchField(theme: theme, text: $search, focus: $searchFocused, id: "Cms.recordForm.choiceSearch")
                    .padding(.horizontal, 24).padding(.vertical, 20)
            }
            rows.listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.interactively)
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous).fill(theme.paper)
                .shadow(color: .black.opacity(theme.pageIsPaper ? 0.08 : 0), radius: 10, y: 5)
                .ignoresSafeArea(edges: .bottom)
        }
        .padding(.horizontal, 20).padding(.top, -style.overlap)
    }
    #endif

    private var rows: some View {
        List {
            if let failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle.fill").cmsLettered(runtime.theme, .formError).foregroundStyle(runtime.theme.formError(Color.ripul(.danger))) }
            }
            if let create, CmsFormSteps.offersCreate(search, labels: options.map(\.label)) {
                Section {
                    Button(action: add) {
                        HStack {
                            Label(CmsFormSteps.createLabel(create, text: search), systemImage: "plus.circle.fill")
                            Spacer()
                            if creating { ProgressView() }
                        }
                    }
                    .disabled(creating)
                    .cmsInspectorID("Cms.recordForm.choiceAdd")
                }
                .listRowInsets(fullScreen ? Self.cardInsets() : nil)
            }
            ForEach(Array(headed.enumerated()), id: \.offset) { _, part in
                if fullScreen {
                    // On the page's card a heading is small and quiet, a step out from the words under it, and goes by with them.
                    if let heading = part.heading {
                        Text(heading).font(runtime.theme.font(.footnote)).foregroundStyle(runtime.theme.textSecondary)
                            .padding(.top, 16).padding(.bottom, 4)
                            .listRowInsets(Self.cardInsets(leading: 32))
                            .listRowSeparator(.hidden)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(part.choices) { row($0) }
                } else {
                    Section {
                        ForEach(part.choices) { row($0) }
                    } header: {
                        if let heading = part.heading {
                            Text(heading).font(runtime.theme.lettered(.formHeading, runtime.theme.font(.footnote, weight: .semibold))).foregroundStyle(runtime.theme.formHeading(runtime.theme.textSecondary)).textCase(nil)
                        }
                    }
                }
            }
        }
        .transformEnvironment(\.defaultMinListRowHeight) { if fullScreen { $0 = 44 } }
    }

    private static func cardInsets(leading: CGFloat = 40, vertical: CGFloat = 0) -> EdgeInsets {
        EdgeInsets(top: vertical, leading: leading, bottom: vertical, trailing: 32)
    }

    private func row(_ option: CmsFormChoice) -> some View {
        Button {
            selection = option.value
            dismiss()
        } label: {
            HStack {
                if option.dot == true, let color = runtime.theme.resolve(option.color) {
                    Circle().fill(color).frame(width: 12, height: 12).accessibilityHidden(true)
                }
                CmsChoiceRow(option: option, picture: picture, theme: runtime.theme)
                Spacer()
                if option.value == selection {
                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                }
            }
            .contentShape(Rectangle())
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
        }
        .buttonStyle(.plain)
        // On the page's card the words start a step in from the search over them, and the line under them goes no further than they may.
        .listRowInsets(fullScreen ? Self.cardInsets(vertical: 4) : nil)
        .listRowSeparatorTint(fullScreen ? runtime.theme.divider : nil)
        .cmsInspectorID("Cms.recordForm.choiceRow")
    }

    /// Runs the create mutation with the searched text, chooses what it made,
    /// and closes; a failure keeps the list open and says why.
    private func add() {
        guard let query else { return }
        let text = search
        creating = true
        failure = nil
        Task {
            let made = await CmsFormChoice.make(text, in: query, listParams: listParams, runtime: runtime)
            creating = false
            switch made {
            case .failure(let refusal):
                failure = refusal.message
            case .success(let choice):
                added?.wrappedValue = choice
                selection = choice.value
                dismiss()
            }
        }
    }
}

extension CmsFormChoice {
    /// Adds `text` to a list that can grow, has the list read again, and gives the choice it became.
    @MainActor
    static func make(_ text: String, in query: CmsActionOptionsQuery, listParams: [String: CmsJSON],
                     runtime: CmsRuntime) async -> Result<CmsFormChoice, CmsMutationRefusal> {
        guard let create = query.create else { return .failure(.init(message: "Nothing can be added here.")) }
        let params = CmsFormSteps.createParams(create, listParams: listParams, text: text)
        switch await runtime.runMutationResult(create.mutationSlug, params: CmsRuntime.textParams(params)) {
        case .failure(let refusal):
            return .failure(refusal)
        case .success(let result):
            guard let made = CmsFormSteps.createdChoice(create, result: result, text: text) else {
                return .failure(.init(message: "It was added, but its new choice couldn't be read."))
            }
            if (query.params ?? [:]).isEmpty { runtime.invalidate(query.querySlug) }
            else { runtime.ensureOptionList(query.querySlug, params: listParams, reload: true) }
            return .success(CmsFormChoice(value: made.value, label: made.label, description: nil, row: [:]))
        }
    }
}

private struct CmsChoiceSearch: ViewModifier {
    let enabled: Bool
    @Binding var text: String
    func body(content: Content) -> some View {
        if enabled { content.searchable(text: $text) } else { content }
    }
}

/// `image` on a text input: a live picture of what's typed, through the
/// site's image sources, after a short pause; nothing when none matches.
private struct CmsTypedPicture: View {
    let chain: CmsJSON
    let shape: String?
    let name: String
    let text: String
    @State private var settled = ""

    var body: some View {
        let value = settled.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = value.isEmpty ? [] : CmsCalendarDecorations.imageCandidates(
            ["value": .string(value), name: .string(value)], CmsCalendarDecorations.imageChain(chain))
        // A zero-size anchor: an empty view would never run the task.
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if !candidates.isEmpty {
                CmsColumnPicture(candidates: candidates, size: 32, cornerRadius: shape == "circle" ? 16 : 7)
                    .id(value)
            }
        }
        .task(id: text) {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled { settled = text }
        }
        .cmsInspectorID("Cms.recordForm.typedPicture")
    }
}

// MARK: - Presenting a row's form

/// Keep edits separate from the form until Save. Cancelling a prompt must
/// leave the receipt, dependent lists and the form's dirty state untouched.
private struct CmsSummaryAmountButton<Label: View>: View {
    let input: CmsActionInputDef
    let sign: String?
    @Binding var value: String
    let label: Label
    @State private var presented = false
    @State private var draft = ""

    private var amount: String? { CmsAmountList.promptValue(draft, prefix: sign) }

    var body: some View {
        Button {
            let initial = CmsAmountList.promptValue(value, prefix: sign) ?? value
            draft = initial.isEmpty ? "" : (sign ?? "") + initial
            presented = true
        } label: {
            label.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .ripulAlert(input.displayLabel, isPresented: $presented) {
            TextField(input.placeholder ?? "0.00", text: $draft)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let amount { value = amount } }.disabled(amount == nil)
        } message: {
            if let detail = input.description { Text(detail) }
        }
    }
}

/// Page mastheads paint their own scroll edge. Sheets with a toolbar need the
/// system edge. With all actions inline we can put the heading outside the
/// scroll view so a tall input never scrolls through it.
private struct CmsCardFormChrome: ViewModifier {
    let isSheet: Bool
    let heading: String?
    let theme: CmsPortalTheme

    func body(content: Content) -> some View {
        #if os(iOS)
        if let heading, !heading.isEmpty {
            VStack(spacing: 0) {
                Text(heading)
                    .font(theme.font(size: 17, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
                content
            }
            .toolbar(.hidden, for: .navigationBar)
            .presentationDragIndicator(.visible)
        } else if !isSheet, #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct CmsFormStepSpacing: ViewModifier {
    let compact: Bool
    func body(content: Content) -> some View {
        #if os(iOS)
        if compact { content.listSectionSpacing(.custom(12)) } else { content }
        #else
        content
        #endif
    }
}

private struct CmsHostGroupedFormChrome: ViewModifier {
    let theme: CmsPortalTheme
    let isHost: Bool
    func body(content: Content) -> some View {
        if isHost {
            content
                .scrollContentBackground(.hidden)
                .background(theme.background)
        } else {
            content
        }
    }
}

/// Text that sits on a page-form's masthead band takes the band's text colour.
struct CmsOnBandText: ViewModifier {
    let color: Color?
    func body(content: Content) -> some View {
        if let color { content.foregroundStyle(color) } else { content }
    }
}

/// A record form opened as a page (CmsMasthead.swift): the site's masthead
/// behind, under the status and navigation bars, with the form's title big in
/// it; the form's grouped sections start the style's `overlap` up into it and
/// scroll over it; the bar stays clear so the system's back button sits on the
/// band. With `masthead: false`, a plain page with the title in the bar.
struct CmsFormPageChrome: ViewModifier {
    let enabled: Bool
    let style: CmsMasthead.Style
    let showsBand: Bool
    let title: String
    let subtitle: String?
    /// The form's own `mastheadScroll` (nil = the style's) and `mastheadCut`. Without one it keeps its card's corners: the style's is for the pages
    /// that are lists of cards, which a form isn't.
    var scroll: String? = nil
    var cut: String? = nil
    var cardFill: Color? = nil
    /// Where its cards start from the sides, and their corners.
    var cardInset: CGFloat = 16
    var cardRadius: CGFloat = 12
    var trailingInset: CGFloat = 0
    @EnvironmentObject var runtime: CmsRuntime

    func body(content: Content) -> some View {
        if enabled && showsBand {
            let how = CmsMasthead.scrolling(style, scroll: scroll, cut: cut ?? "rounded")
            content.modifier(CmsMastheadChrome(style: style, theme: runtime.theme, title: title, subtitle: subtitle,
                                               under: how.under, rounded: how.rounded,
                                               cutInset: cardFill == nil ? nil : cardInset,
                                               cutRadius: cardFill == nil ? CmsMastheadChrome.formRadius : cardRadius,
                                               pageFill: cardFill, trailingInset: trailingInset))
        } else if enabled {
            content.navigationTitle(title)
        } else {
            content
        }
    }
}

/// Turns a form to the one of its card's other side.
struct CmsFormTurn { let turn: () -> Void }
private struct CmsFormTurnKey: EnvironmentKey { static var defaultValue: CmsFormTurn? { nil } }
extension EnvironmentValues {
    /// Set on a form opened from a card with two sides.
    var cmsFormTurn: CmsFormTurn? {
        get { self[CmsFormTurnKey.self] }
        set { self[CmsFormTurnKey.self] = newValue }
    }
}

/// A form opened from a card with two sides (`row.flip`). The chip of its heading (`badge.tap: { flip: true }`) turns it to the form of the other one, as
/// the card turns, and back.
private struct CmsTurningForm<Page: View>: View {
    let runtime: CmsRuntime
    let first: CmsRecordFormRequest
    @ViewBuilder let page: (CmsRecordFormRequest) -> Page
    @State private var shown: Side?
    @State private var turned = false

    private struct Side: Equatable {
        let request: CmsRecordFormRequest
        static func == (a: Side, b: Side) -> Bool { a.request.id == b.request.id }
    }

    var body: some View {
        CmsFlippingCard(value: shown ?? Side(request: first), flipped: turned) { side in
            page(side.request)
                .environment(\.cmsFormTurn, CmsFormTurn { turn(side.request) })
                .id(side.request.id)
        }
    }

    private func turn(_ request: CmsRecordFormRequest) {
        guard let next = request.turned else { return }
        (shown, turned) = (Side(request: next), !turned)
        runtime.cardTurned.send(next.row)
    }
}

/// Presents a record's form for a request (a row's, a card's or an action
/// button's) as the site sets: a sheet, or a page pushed on the tab's stack
/// under the site's masthead (CmsMasthead.swift). Runs its mutation or its
/// delete, refreshes and shows the success message. The quick flip closes it
/// and opens it the other way with what was typed.
struct CmsRecordFormPresenter: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    @Binding var request: CmsRecordFormRequest?
    /// The app's own, which shows what the blocks on its pages open. A block goes as soon as it is out of sight, and as the keyboard
    /// comes up over a form the page under it is that much shorter: a sheet or a review of the block's own closed with nothing typed.
    var isApps = false
    @Environment(\.cmsOverPage) private var overPage
    @State private var sheetRequest: CmsRecordFormRequest?
    @State private var reviewRequest: CmsRecordFormRequest?

    func body(content: Content) -> some View {
        content
            .cmsSheet(item: $sheetRequest) { request in
                form(request, presentation: .sheet, close: nil)
            }
            #if os(iOS)
            .cmsCover(item: $reviewRequest) { reviewBody($0) }
            #else
            .cmsSheet(item: $reviewRequest) { reviewBody($0) }
            #endif
            .onChange(of: request?.id) { _ in
                guard let next = request else { return }
                request = nil
                show(next)
            }
    }

    @ViewBuilder
    private func reviewBody(_ request: CmsRecordFormRequest) -> some View {
        if let trigger = request.pendingReview {
            NavigationStack {
                form(request, presentation: .page, close: { _ in
                    reviewRequest = nil
                    runtime.invalidate(trigger.query)
                })
            }
            // The page that says a notice is under this one.
            .overlay(alignment: .bottom) { CmsNoticeView(runtime: runtime) }
            .environmentObject(runtime)
        } else if let review = request.spec.review {
            CmsReviewSequence(runtime: runtime, spec: request.spec, review: review, rows: review.rows(from: request.row)) { current, item in
                form(current, presentation: .page, close: { _ in reviewRequest = nil }, reviewItem: item)
            }
            .environmentObject(runtime)
        }
    }

    /// An unfinished form, by its key: read from this phone and the server, whichever was touched last, and opened as it was left.
    private func show(kept template: String, _ request: CmsRecordFormRequest) {
        let key = CmsFormText.fill(template) { name, _ in request.row[name].map { CmsCards.text($0) } ?? "" }
        let runtime = runtime
        Task {
            guard !key.isEmpty, let owner = await runtime.keptForms.owner() else { return }
            let here = await runtime.keptForms.here(key, owner)
            let there = await runtime.keptForms.there(key, owner)
            guard let copy = CmsKeptForms.newest(here, there, now: Date()) else {
                await runtime.keptForms.forget(key, owner)
                return runtime.showNotice("This form was finished, or was kept too long ago.")
            }
            guard runtime.mutationDefs[copy.mutation]?.action?.form?.finishLaterDays != nil else {
                return runtime.showNotice("This form can’t be opened here any more.")
            }
            guard copy.missingOpened == nil || request.spec.load != nil else {
                return runtime.showNotice("Open this from where it was started to finish it.")
            }
            await runtime.keptForms.keep(copy, owner)
            var next = request
            next.spec.kept = nil
            next.spec.mutationSlug = copy.mutation
            next.row.merge(copy.opened) { $1 }
            next.kept.copy = copy
            show(next)
        }
    }

    private func show(_ request: CmsRecordFormRequest) {
        if let template = request.spec.kept { return show(kept: template, request) }
        if !request.spec.isReadOnly, let reason = runtime.client.readOnlyReason {
            runtime.showNotice(reason)
            return
        }
        let form = runtime.mutationDefs[request.spec.mutationSlug]?.action?.form
        if let review = request.pendingReview {
            guard let mutation = runtime.mutationDefs[review.form], review.accepts(mutation) else {
                runtime.showNotice("This review is unavailable.")
                return
            }
            reviewRequest = request
            return
        }
        if let review = request.spec.review {
            guard !review.rows(from: request.row).isEmpty, form?.style == "singleCard",
                  form?.stepButtonPlacement == "inCard", form?.steps.isEmpty == true,
                  let action = request.spec.actions.first, runtime.mutationDefs[action.mutationSlug] != nil else {
                runtime.showNotice("This review is unavailable.")
                return
            }
            if appShowsIt { runtime.switchedForm = request } else { reviewRequest = request }
            return
        }
        if Self.isPage(request, runtime: runtime), let push = runtime.pushFormPage {
            let id = UUID()
            let runtime = runtime
            let pushed = push(id) { [self] in
                AnyView(self.form(request, presentation: .page, close: { runtime.closeFormPage?(id, $0) })
                    .environmentObject(runtime))
            }
            if pushed { return }
        }
        if appShowsIt { runtime.switchedForm = request } else { sheetRequest = request }
    }

    /// It is pushed, where there is a stack to push it on.
    static func isPage(_ request: CmsRecordFormRequest, runtime: CmsRuntime) -> Bool {
        runtime.pushFormPage != nil
            && (runtime.formsArePages || CmsMasthead.presentation(of: runtime.mutationDefs[request.spec.mutationSlug]?.action?.form, runtime: runtime) == .page)
    }

    /// The app can, and this isn't it, nor inside something it would have to come up over.
    private var appShowsIt: Bool { !isApps && !overPage && runtime.pushFormPage != nil }

    /// The other presentation, remembered on this device, with what was typed.
    private func flip(_ request: CmsRecordFormRequest, from current: CmsMasthead.Presentation, snapshot: CmsRecordFormRequest.Snapshot) {
        CmsMasthead.setChoice(current == .page ? .sheet : .page, cmsId: runtime.cmsId)
        var next = request
        next.id = UUID()
        next.snapshot = snapshot
        // The disappearing form's original presenter may no longer be mounted.
        // Use the stable app-level presenter once the form has left the screen.
        if runtime.pushFormPage != nil {
            runtime.switchedForm = next
        } else {
            show(next)
        }
    }

    @ViewBuilder
    private func form(_ request: CmsRecordFormRequest, presentation: CmsMasthead.Presentation,
                      close: ((String?) -> Void)?, reviewItem: CmsFormReviewItem? = nil) -> some View {
        if reviewItem == nil, request.turned != nil {
            CmsTurningForm(runtime: runtime, first: request) { page($0, presentation: presentation, close: close, reviewItem: nil) }
        } else {
            page(request, presentation: presentation, close: close, reviewItem: reviewItem)
        }
    }

    @ViewBuilder
    private func page(_ request: CmsRecordFormRequest, presentation: CmsMasthead.Presentation,
                      close: ((String?) -> Void)?, reviewItem: CmsFormReviewItem?) -> some View {
        if let mutation = runtime.mutationDefs[request.spec.mutationSlug] {
            if request.custom == nil && (request.pendingReview != nil || request.spec.source != nil || mutation.action?.form?.editSessionSlug != nil) && request.snapshot == nil {
                CmsRecordLookup(runtime: runtime, request: request, mutation: mutation, presentation: presentation, close: close) { loaded in
                    recordSheet(loaded, mutation: mutation, presentation: presentation, close: close, reviewItem: reviewItem)
                }.id(request.id)
            } else {
                recordSheet(request, mutation: mutation, presentation: presentation, close: close, reviewItem: reviewItem)
            }
        } else {
            ContentUnavailableView("Form unavailable", systemImage: "doc.questionmark",
                                   description: Text("The mutation \(request.spec.mutationSlug) isn't in this site."))
        }
    }

    @ViewBuilder
    private func recordSheet(_ request: CmsRecordFormRequest, mutation: CmsMutationDef,
                             presentation: CmsMasthead.Presentation, close: ((String?) -> Void)?,
                             reviewItem: CmsFormReviewItem?) -> some View {
        let flips = request.pendingReview == nil && reviewItem == nil && mutation.action?.form != nil && CmsMasthead.quickFlipAllowed(runtime.themeConfig)
        let onFlip: ((CmsRecordFormRequest.Snapshot) -> Void)? = flips ? { snapshot in flip(request, from: presentation, snapshot: snapshot) } : nil
        if request.spec.isReadOnly {
            // An immutable presentation cannot reach the edit path, even if a
            // site accidentally supplies mutation details alongside the bindings.
            if let record = request.readOnlyRecord(mutation) {
                CmsRecordFormSheet(runtime: runtime, mutation: mutation, inputs: [], values: [:],
                                   readOnly: record, onSave: { _ in "Read only" },
                                   presentation: presentation, onClose: close)
            } else {
                Text("These details are unavailable.")
            }
        } else if let custom = request.custom {
            CmsRecordFormSheet(runtime: runtime, mutation: mutation, inputs: custom.inputs, values: custom.values,
                               titleOverride: custom.title,
                               deleteMutation: custom.deleteMutation,
                               deleteLabel: custom.deleteLabel,
                               onSave: custom.onSave,
                               onDelete: custom.onDelete,
                               editableValues: custom.editableValues, kept: request.kept,
                               presentation: presentation, snapshot: request.snapshot, onFlip: onFlip, onClose: close)
        } else {
            let copy = request.kept.copy
            let filled = request.sessionFields ?? CmsRecordFormRequest.values(request.spec, row: request.row)
            let values = copy.map { filled.merging($0.opened) { $1 } } ?? filled
            // What it was opened with, and over that the record as it is now.
            let again = Set(copy.map { Array($0.opened.keys) + ($0.missingOpened ?? []) } ?? [])
            let delete = request.spec.deleteMutationSlug.flatMap { runtime.mutationDefs[$0] }
            CmsRecordFormSheet(
                runtime: runtime, mutation: mutation, inputs: Self.inputs(mutation, of: copy), values: values,
                locked: request.locked, updates: request.updates,
                deleteMutation: delete,
                deleteLabel: request.spec.deleteLabel,
                editLabel: request.spec.editLabel,
                load: request.spec.load.map { load in
                    (slug: load.querySlug,
                     params: CmsRecordFormRequest.params(load, row: request.row).mapValues { CmsParameterKinds.typedParam($0, type: "string") },
                     fill: { loaded in
                         loaded.filter { again.contains($0.key) }.merging(CmsRecordFormRequest.values(request.spec, row: loaded)) { $1 }
                     })
                },
                onSave: { params in await run(mutation.slug, params: params) },
                onDelete: delete.map { def in { values in
                    // The delete runs with the record's values (its key), as the web's does.
                    let inputs = def.action?.inputs ?? []
                    let typed = inputs.isEmpty
                        ? values.mapValues { CmsParameterKinds.typedParam(CmsCards.text($0), type: "string") }
                        : CmsActionForm.typedParams(inputs, values: CmsActionForm.validate(inputs, draft: CmsActionForm.draft(inputs, values: values)).values)
                    return await run(def.slug, params: typed)
                } },
                actions: request.spec.actions.compactMap { action in
                    guard let def = runtime.mutationDefs[action.mutationSlug] else { return nil }
                    return (label: action.label, run: { values in
                        let inputs = def.action?.inputs ?? []
                        let picked = CmsRowFormSpec.actionParams(action, inputNames: inputs.map(\.name), record: values)
                        let typed = inputs.isEmpty
                            ? picked.mapValues { CmsParameterKinds.typedParam(CmsCards.text($0), type: "string") }
                            : CmsActionForm.typedParams(inputs, values: CmsActionForm.validate(inputs, draft: CmsActionForm.draft(inputs, values: picked)).values)
                        return await run(def.slug, params: typed)
                    })
                },
                reviewItem: reviewItem, reviewPage: request.pendingReview, kept: request.kept,
                presentation: presentation, snapshot: request.snapshot, initialChoice: request.initialChoice,
                onFlip: onFlip, onClose: close)
        }
    }

    /// One opened from a list asks for what it did where it was started: what the page gave it isn't on it.
    private static func inputs(_ mutation: CmsMutationDef, of copy: CmsKeptForm?) -> [CmsActionInputDef] {
        let unseen = Set(copy?.unseen ?? [])
        return (mutation.action?.inputs ?? []).map { input in
            guard unseen.contains(input.name) else { return input }
            var input = input
            input.hidden = true
            return input
        }
    }

    private func run(_ slug: String, params: [String: CmsJSON]) async -> String? {
        switch await runtime.runMutation(slug, params: params) {
        case .done(_, let text):
            runtime.showNotice(text)
            return nil
        case .failed(let refusal):
            return refusal
        }
    }
}

/// A set of days (`type: "dates"`): the range's days to mark, the system's
/// own multi-date calendar bounded to the range on iPhone (`MultiDatePicker`),
/// a toggle per day elsewhere. The selection is the days joined with commas.
struct CmsDateSetField: View {
    /// The site's font and text colours.
    var theme = CmsPortalTheme(config: nil)
    let input: CmsActionInputDef
    /// The range's days (`yyyy-MM-dd`); empty until both ends are set.
    let days: [String]
    @Binding var selection: String

    /// No range: any day, on an unbounded calendar.
    private var free: Bool { input.range == nil }
    private var chosen: [String] {
        let all = CmsDateSets.value(itemField: nil, .string(selection))
        return free ? all : all.filter(days.contains)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(input.displayLabel).font(theme.lettered(.formLabel, theme.words(.body, weight: .semibold))).cmsFormLabel(theme)
                Spacer()
                if free, !chosen.isEmpty {
                    Text(chosen.count == 1 ? "1 day" : "\(chosen.count) days")
                        .font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(Color.ripul(.textSecondary))).monospacedDigit()
                        .cmsInspectorID("Cms.recordForm.dateSet.count")
                } else if !days.isEmpty {
                    Text("\(chosen.count) of \(days.count)")
                        .font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(Color.ripul(.textSecondary))).monospacedDigit()
                        .cmsInspectorID("Cms.recordForm.dateSet.count")
                }
            }
            if free {
                freePicker
            } else if days.isEmpty {
                Text("Choose the dates first.")
                    .font(theme.lettered(.formHint, theme.words(.subheadline))).foregroundStyle(theme.formHint(Color.ripul(.textSecondary)))
            } else {
                picker
            }
            if let description = input.description, !description.isEmpty {
                Text(description).font(theme.lettered(.formHint, theme.words(.footnote))).foregroundStyle(theme.formHint(Color.ripul(.textSecondary)))
            }
        }
        .padding(.vertical, 4)
        .cmsInspectorID("Cms.recordForm.dateSet")
    }

    @ViewBuilder
    private var picker: some View {
        #if os(iOS)
        // The bounds: the first day's start up to just after the last day's
        // start, so the picker offers the last day and not the one after it.
        if let first = days.first.flatMap({ CmsDateSets.date($0) }),
           let lastDay = days.last.flatMap({ CmsDateSets.date($0) }) {
            MultiDatePicker(input.displayLabel, selection: components, in: first..<lastDay.addingTimeInterval(1))
                .labelsHidden()
                // The picker keeps the binding and bounds it was made with, so
                // a new range makes a new picker (else a tap writes the old range).
                .id("\(days.first ?? "")…\(days.last ?? "")")
                .cmsInspectorID("Cms.recordForm.dateSet.picker")
        }
        #else
        ForEach(days, id: \.self) { day in
            Toggle(day, isOn: Binding(get: { chosen.contains(day) }, set: { on in toggle(day, on) }))
        }
        #endif
    }

    /// Any day: the system's multi-date calendar, unbounded.
    @ViewBuilder
    private var freePicker: some View {
        #if os(iOS)
        MultiDatePicker(input.displayLabel, selection: components)
            .labelsHidden()
            .cmsInspectorID("Cms.recordForm.dateSet.picker")
        #else
        Text(chosen.joined(separator: ", ")).font(theme.words(.subheadline)).foregroundStyle(.ripul(.textSecondary))
        #endif
    }

    /// The selection as the picker holds it: each chosen day's calendar components.
    private var components: Binding<Set<DateComponents>> {
        Binding(
            get: { Set(chosen.compactMap { CmsDateSets.components($0) }) },
            set: { picked in
                let next = picked.compactMap { CmsDateSets.day($0) }.filter { free || days.contains($0) }
                selection = Array(Set(next)).sorted().joined(separator: ",")
            })
    }

    private func toggle(_ day: String, _ on: Bool) {
        var set = Set(chosen)
        if on { set.insert(day) } else { set.remove(day) }
        selection = set.sorted().joined(separator: ",")
    }
}

/// An answer over a line, under its name, with what says that it opens something at its end: a page or a calendar, or a list in place.
struct CmsUnderlinedValue: View {
    let theme: CmsPortalTheme
    let label: String
    let value: String
    let tint: Color
    var image: CmsPlatformImage?
    var mark = "chevron.right"
    /// Nil for as many as it takes, as an address does.
    var lines: Int? = 1
    @Environment(\.cmsEvenFields) private var isEven

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(theme.lettered(.formLabel, theme.font(.subheadline))).foregroundStyle(theme.formLabel(.secondary))
            HStack(spacing: 6) {
                if let image { Image(cmsPlatformImage: image).resizable().frame(width: 24, height: 24) }
                Text(value).font(theme.lettered(.formValue, theme.font(.body, weight: .medium))).foregroundStyle(tint)
                    .lineLimit(lines).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // Its own grey: on a menu's label the system's is a paler tint.
                Image(systemName: mark).font(.footnote.weight(.semibold)).foregroundStyle(theme.textSecondary).accessibilityHidden(true)
            }
            // A picture is as tall as it is, so this line is offered its share of the height before the others: too little, and the words were drawn small.
            .fixedSize(horizontal: false, vertical: true)
            CmsFormLine(theme: theme)
        }
        .frame(maxWidth: .infinity, minHeight: isEven ? 62 : 64, alignment: isEven ? .bottom : .center)
        .contentShape(Rectangle())
    }
}

extension EnvironmentValues {
    /// On a raised card, whose answers over a line end at it: the room is all over an answer's name, as over one that is typed.
    @Entry var cmsEvenFields = false
}

/// `choiceStyle: "dropdown"`: a glass capsule showing the chosen option's
/// picture, label and subtitle, opening the system's own menu (a `Menu`,
/// which morphs from the trigger and is Liquid Glass on iOS 26) with a toggle
/// per option: its picture, label and subtitle, ticked when chosen. Menus can't load images while open, so every option's
/// picture is loaded through the page's image cache and drawn into a tile
/// before the menu opens, in its own colours (`alwaysOriginal`). An option
/// with no picture, or one that fails, gets a tile of its initials instead.
struct CmsDropdownChoice: View {
    @Environment(\.cmsBadgeImages) private var badgeImages
    @ObservedObject var runtime: CmsRuntime
    let label: String
    let options: [CmsFormChoice]
    let picture: CmsColumnPresentation?
    let allowsNone: Bool
    /// The empty choice's own label and line (`optionsQuery.emptyChoice`); "None" without.
    var empty: Empty? = nil
    var query: CmsActionOptionsQuery? = nil
    @Binding var selection: String
    var compact = false
    var capsule = false
    var underlined = false
    /// On one of a form's cards of their own (`onRaisedCards`).
    var raised = false
    @Environment(\.cmsRaisedSteps) private var isInSteps
    private var theme: CmsPortalTheme { !raised ? runtime.theme : isInSteps ? runtime.theme.onRaisedSteps : runtime.theme.onRaisedCards }
    var fallbackIcon: String?
    var sharesRow = false
    var readOnly = false
    /// The record's heading: its picture, the label over what is chosen, and the chip.
    var header = false
    var badge: Badge?
    /// What shows with nothing chosen.
    var placeholder: String?
    /// With nothing chosen and more than one to choose from, the list opens by itself, once.
    var autoOpen = false
    /// The list is drawn by the app, as one that may open by itself has to be: the system's menu opens on a touch alone.
    var ownList = false
    /// A choice that isn't there yet can be added, by its name.
    var adding: Adding?
    @State private var offered = false
    @State private var asking = false
    @State private var newName = ""
    @State private var making = false
    @State private var refusal: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `optionsQuery.create` with an `ask`.
    struct Adding {
        /// The row at the menu's foot, and the question's title.
        let ask: String
        let listParams: [String: CmsJSON]
        /// Shown until the list, read again, has it.
        let added: Binding<CmsFormChoice?>
    }

    struct Badge: Equatable {
        let text: String
        let color: Color
        /// What VoiceOver says of one that can be pressed.
        var label: String?
        /// A press turns the form to the one of its card's other side (`CmsTurningForm`), once what was changed here is saved.
        var turns = false
        var isReady = true
    }
    @Environment(\.cmsFormTurn) private var formTurn

    private var horizontal: Bool { compact && !typeSize.isAccessibilitySize }

    struct Empty: Equatable {
        var label: String
        var description: String?
    }
    /// Each option's picture as a ready tile, by value.
    @State private var tiles: [String: CmsPlatformImage] = [:]
    @State private var showingGroupedPopover = false
    @State private var fieldWidth: CGFloat = 0

    static let menuTileSize: CGFloat = 28
    static let badgeSize: CGFloat = 26

    /// A query's rows as choices: label, `descriptionColumn` as the subtitle, `trailingColumn`, and the row (for its picture).
    static func options(rows: [[String: CmsJSON]], query: CmsActionOptionsQuery) -> [CmsFormChoice] {
        CmsActionForm.options(from: rows, query: query).map { choice in
            let row = rows.first { $0[query.valueColumn].map { CmsCards.text($0) } == choice.value } ?? [:]
            return CmsFormChoice(value: choice.value, label: choice.label, description: query.describe(row),
                                 trailing: query.trailing(row), row: row,
                                 icon: query.iconColumn.flatMap { row.string($0) },
                                 color: query.colorColumn.flatMap { row.string($0) })
        }
    }

    /// The options' picture: the query's (or input's) image column and chain.
    static func picture(input: CmsActionInputDef, query: CmsActionOptionsQuery) -> CmsColumnPresentation? {
        let imageColumn = query.imageColumn ?? input.imageColumn
        let chain = (query.image ?? input.image)?.objectValue?["chain"]
        let hasChain = !(chain?.arrayValue ?? []).isEmpty
        guard (imageColumn?.isEmpty == false) || hasChain else { return nil }
        var image = ["chain": chain ?? .array([])]
        image["fit"] = (query.image ?? input.image)?.objectValue?["fit"]
        return CmsColumnPresentation(key: imageColumn ?? "", json: ["image": .object(image)])
    }
    static let triggerTileSize: CGFloat = 34

    private var opensItself: Bool {
        autoOpen && !offered && !readOnly && selection.isEmpty && options.count > 1 && usesGroupedPopover
    }

    private var groupedEntries: [CmsGroupedChoice<CmsFormChoice>] {
        query?.groupChoices(options, label: \.label, row: \.row)
            ?? options.map { .single(choice: $0, groupKey: nil) }
    }

    private var usesGroupedPopover: Bool {
        let hasHeaders = groupedEntries.contains { if case .header = $0 { return true }; return false }
        let hasTrailing = options.contains { $0.trailing != nil }
        // Choices with pictures, such as jobs, are the same sheet of glass wherever they are chosen from. The system's menu is in its own
        // typeface whatever the site's, and is for plain words.
        return ownList || hasHeaders || hasTrailing || (picture != nil && CmsChoiceSheetPlace.isUsed(on: runtime))
    }

    private func groupFallback() -> (choice: CmsFormChoice, title: String)? {
        guard !selection.isEmpty, let query, let groupCol = query.groupBy, !groupCol.isEmpty else { return nil }
        let fillCols = Array((query.fills ?? [:]).values)
        guard let rep = options.first(where: { opt in
            if opt.row[groupCol].map({ CmsCards.text($0) }) == selection { return true }
            return fillCols.contains { col in opt.row[col].map({ CmsCards.text($0) }) == selection }
        }) else { return nil }
        let title = query.groupLabelColumn.flatMap { rep.row[$0].map { CmsCards.text($0) } }.flatMap { $0.isEmpty ? nil : $0 }
            ?? query.triggerTitleColumn.flatMap { rep.row[$0].map { CmsCards.text($0) } }.flatMap { $0.isEmpty ? nil : $0 }
            ?? rep.label
        return (rep, title)
    }

    var body: some View {
        let chosen = options.first { $0.value == selection }
        let singleLocked = (compact || header) && !allowsNone && options.count == 1 && chosen != nil && adding == nil
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            if (!capsule || compact) && !underlined && !header {
                Text(label)
                    .font(runtime.theme.lettered(.formLabel, runtime.theme.words(.footnote, weight: .semibold)))
                    .foregroundStyle(runtime.theme.formLabel(horizontal ? runtime.theme.accent : Color.ripul(.textSecondary)))
            }
            if header, badge?.turns == true {
                // Beside the control: a button of its own can't be pressed inside another.
                let big = typeSize.isAccessibilitySize
                (big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))) {
                    control(chosen, singleLocked: singleLocked)
                    chip.padding(.leading, big ? 50 : 0)
                }
            } else {
                control(chosen, singleLocked: singleLocked)
            }
        }
        // In the form's own card, as WAC's capsule sits in its white card. Over a line on a raised one, it keeps the room its neighbours do.
        .padding(.vertical, capsule || (underlined && raised) ? 0 : 4)
        .ripulAlert(adding?.ask ?? "", isPresented: $asking) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add", action: add).disabled(newName.allSatisfy(\.isWhitespace))
        } message: {
            if let refusal { Text(refusal) }
        }
        .task(id: opensItself) {
            guard opensItself else { return }
            // Nothing is presented over a page that is still arriving.
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard opensItself else { return }
            offered = true
            showingGroupedPopover = true
        }
        .task(id: options.map { option in
            TileKey(value: option.value, icon: option.rowIcon, color: option.color,
                    image: option.rowIcon.flatMap { badgeImages[$0] },
                    pictureCandidates: picture?.pictureCandidates(option.row) ?? [])
        }) {
            await loadTiles()
        }
    }

    @ViewBuilder
    private func control(_ chosen: CmsFormChoice?, singleLocked: Bool) -> some View {
        if readOnly {
            dropdownFace(chosen)
                .accessibilityElement(children: .combine)
                .cmsInspectorID("Cms.recordForm.dropdown")
        } else if usesGroupedPopover {
            Button { showingGroupedPopover = true } label: { dropdownFace(chosen) }
                .buttonStyle(.plain)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { fieldWidth = $0 }
                .disabled(singleLocked)
                .opacity(compact && capsule && singleLocked ? 0.45 : 1)
                .modifier(CmsChoiceListOpener(isOpen: $showingGroupedPopover, runtime: runtime, width: sheetWidth) { leave in
                    VStack(alignment: .leading, spacing: 0) { choiceList(onGlass: true, leave: leave) }.padding(.vertical, 8)
                } popover: {
                    groupedPopoverContent()
                })
                .cmsInspectorID("Cms.recordForm.dropdown")
        } else {
            RipulMenu {
                // One toggle per option: in a menu a toggle is an action with a tick, and
                // keeps both its picture and a second line (a Picker's rows drop the second line).
                if allowsNone {
                    Toggle(isOn: Binding(get: { selection.isEmpty }, set: { if $0 { selection = "" } })) {
                        Text(empty?.label ?? "None")
                        if let line = empty?.description { Text(line) }
                    }
                }
                ForEach(options) { option in
                    Toggle(isOn: Binding(get: { selection == option.value }, set: { if $0 { selection = option.value } })) {
                        // A menu row reads its label's parts: the first text as the title, the
                        // second as the subtitle, an image as the icon (a Label's title drops the second).
                        Text(option.label)
                        if let line = option.menuLine { Text(line) }
                        if let tile = tiles[option.value] { Image(cmsPlatformImage: tile) }
                    }
                }
                if let adding {
                    Divider()
                    Button { ask() } label: { Label(adding.ask, systemImage: "plus") }
                }
            } label: {
                dropdownFace(chosen)
            }
            .disabled(singleLocked)
            .opacity(compact && capsule && singleLocked ? 0.45 : 1)
            .cmsInspectorID("Cms.recordForm.dropdown")
        }
    }

    private func ask(leaving leave: (() -> Void)? = nil) {
        (newName, refusal) = ("", nil)
        guard let leave else { asking = true; return }
        leave()
        // One thing is presented at a time: the question waits until the list has gone.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            asking = true
        }
    }

    /// Adds what was typed and chooses it. Refused, the question comes back with the reason, and what was typed.
    private func add() {
        guard let adding, let query, !making else { return }
        making = true
        Task {
            let made = await CmsFormChoice.make(newName, in: query, listParams: adding.listParams, runtime: runtime)
            making = false
            switch made {
            case .success(let choice):
                adding.added.wrappedValue = choice
                selection = choice.value
            case .failure(let why):
                refusal = why.message
                asking = true
            }
        }
    }

    /// The sheet of glass: as wide as its field, and where each choice has a figure of its own, as wide as the screen has room for.
    private var sheetWidth: CGFloat {
        let named = groupedEntries.contains { if case .header = $0 { return true }; return false } || options.contains { $0.trailing != nil }
        return max(named ? 400 : 260, fieldWidth)
    }

    private func groupedPopoverContent() -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) { choiceList(onGlass: false) { showingGroupedPopover = false } }
                .padding(.vertical, 6)
        }
        // As wide as its field, where that is wider than a phone's list, and as tall as the choices need; the system keeps it on the screen.
        .frame(minWidth: 260, idealWidth: max(320, min(fieldWidth, 560)), maxHeight: 520)
        .cmsInspectorID("Cms.recordForm.dropdown.popover")
    }

    /// The choices, one under another: a sheet's further in from its edge and further apart than a pop-over's, as the system's own glass
    /// menus have theirs, and without lines between a group and the next.
    @ViewBuilder
    private func choiceList(onGlass: Bool, leave: @escaping () -> Void) -> some View {
        let entries = groupedEntries
        let hasTiles = !tiles.isEmpty
        let hasTrailing = options.contains { $0.trailing != nil }
        let side: CGFloat = onGlass ? 18 : 14, gap: CGFloat = onGlass ? 14 : 12, tileSize = onGlass ? 30 : Self.menuTileSize
        if allowsNone {
            Button {
                selection = ""
                leave()
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(empty?.label ?? "None")
                            .font(runtime.theme.words(.body, weight: .medium))
                            .foregroundStyle(.ripul(.text))
                        if let line = empty?.description {
                            Text(line).font(runtime.theme.lettered(.formHint, runtime.theme.words(.footnote))).foregroundStyle(runtime.theme.formHint(Color.ripul(.textSecondary)))
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark")
                        .font(.ripul(onGlass ? .body : .footnote, weight: .semibold))
                        .foregroundStyle(runtime.theme.formSelected(runtime.theme.accent))
                        .frame(width: 18)
                        .opacity(selection.isEmpty ? 1 : 0)
                }
                .padding(.leading, !onGlass ? 14 : hasTiles ? side + tileSize + gap : side + 4)
                .padding(.trailing, side)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        ForEach(Array(entries.enumerated()), id: \.offset) { idx, entry in
            let prev: CmsGroupedChoice<CmsFormChoice>? = idx > 0 ? entries[idx - 1] : nil
            let needsDivider: Bool = {
                guard let prev else { return false }
                if case .header = entry { return true }
                if case .single = entry, case .child = prev { return true }
                return false
            }()
            if needsDivider, !onGlass {
                Divider().padding(.horizontal, 14).padding(.vertical, 4)
            }
            switch entry {
            case .header(_, let title, let rep):
                HStack(spacing: gap) {
                    if let tile = tiles[rep.value] {
                        Image(cmsPlatformImage: tile)
                            .resizable()
                            .frame(width: tileSize, height: tileSize)
                    }
                    Text(title)
                        .font(runtime.theme.words(.body, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, side)
                .padding(.top, onGlass ? 13 : idx == 0 ? 8 : 6)
                .padding(.bottom, onGlass ? 6 : 4)
                .cmsInspectorID("Cms.recordForm.dropdown.groupHeader")
            case .child(_, let title, let option):
                let isSelected = selection == option.value
                Button {
                    selection = option.value
                    leave()
                } label: {
                    HStack(spacing: onGlass ? gap : 10) {
                        // On glass the tick alone says which, as in the system's menus.
                        choiceWords(title, weight: isSelected && !onGlass ? .semibold : .regular, option, describes: !hasTrailing, onGlass: onGlass)
                        Image(systemName: "checkmark")
                            .font(.ripul(onGlass ? .body : .footnote, weight: .semibold))
                            .foregroundStyle(runtime.theme.formSelected(runtime.theme.accent))
                            .frame(width: 18)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .padding(.leading, hasTiles ? side + tileSize + gap : side + 4)
                    .padding(.trailing, side)
                    .padding(.vertical, onGlass ? 10 : 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cmsInspectorID("Cms.recordForm.dropdown.childOption")
            case .single(let option, let groupKey):
                let isSelected = selection == option.value
                let detail = query?.singleDetail(label: option.label, row: option.row, groupKey: groupKey)
                Button {
                    selection = option.value
                    leave()
                } label: {
                    HStack(spacing: gap) {
                        if let tile = tiles[option.value] {
                            Image(cmsPlatformImage: tile)
                                .resizable()
                                .frame(width: tileSize, height: tileSize)
                        }
                        choiceWords(option.label, weight: .semibold, option, describes: !hasTrailing, detail: detail, onGlass: onGlass)
                        Image(systemName: "checkmark")
                            .font(.ripul(onGlass ? .body : .footnote, weight: .semibold))
                            .foregroundStyle(runtime.theme.formSelected(runtime.theme.accent))
                            .frame(width: 18)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .padding(.horizontal, side)
                    .padding(.vertical, onGlass ? 5 : 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cmsInspectorID("Cms.recordForm.dropdown.option")
            }
        }
        if let adding {
            Divider().padding(.horizontal, 14).padding(.vertical, 4)
            Button { ask(leaving: leave) } label: {
                Label(adding.ask, systemImage: "plus")
                    .font(runtime.theme.words(.body, weight: .medium))
                    .foregroundStyle(runtime.theme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cmsInspectorID("Cms.recordForm.dropdown.add")
        }
    }

    /// A choice's name with what stands at the row's end. The name takes a second line at the larger text sizes, and at the
    /// largest, where the two don't fit side by side, the other goes under it.
    @ViewBuilder
    private func choiceWords(_ name: String, weight: Font.Weight, _ option: CmsFormChoice, describes: Bool, detail: String? = nil,
                             onGlass: Bool = false) -> some View {
        let under = typeSize.isAccessibilitySize
        let lines = typeSize > .large ? 2 : 1
        // A choice's figure is on the line that says what it is a figure of, which is its last.
        let layout = under ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: onGlass ? .lastTextBaseline : .center, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                CmsChoiceName(mark: option.mark, theme: runtime.theme) {
                    Text(name)
                        .font(runtime.theme.words(.body, weight: weight))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(lines)
                }
                if let description = detail ?? (describes ? option.description : nil) {
                    Text(description)
                        .font(onGlass ? runtime.theme.words(.subheadline) : runtime.theme.lettered(.formHint, runtime.theme.words(.footnote)))
                        .foregroundStyle(runtime.theme.formHint(Color.ripul(.textSecondary))).lineLimit(lines)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing = option.trailing {
                Text(trailing)
                    .font(runtime.theme.words(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private func fallbackSymbol(_ option: CmsFormChoice) -> String? {
        guard compact && capsule, let fallbackIcon else { return nil }
        let symbol = CmsFormText.fill(fallbackIcon) { name, _ in option.row[name]?.stringValue ?? "" }
        return symbol.isEmpty ? nil : symbol
    }

    @ViewBuilder
    private func dropdownFace(_ chosen: CmsFormChoice?) -> some View {
        if underlined {
            let title = chosen.map { query?.triggerDisplay(label: $0.label, description: $0.description, row: $0.row).title ?? $0.label }
            // Nothing chosen is as quiet as any other field with nothing in it.
            CmsUnderlinedValue(theme: theme, label: label, value: title ?? (allowsNone ? empty?.label : nil) ?? placeholder ?? "Choose",
                               tint: title == nil ? theme.formHint(theme.textSecondary) : theme.formValue(theme.accent),
                               image: chosen.flatMap { tiles[$0.value] }, mark: "chevron.up.chevron.down")
        } else if header {
            heading(chosen)
        } else {
            trigger(chosen)
        }
    }

    /// The chosen option's name and line, else its group's name.
    private func display(_ chosen: CmsFormChoice?, _ fallback: (choice: CmsFormChoice, title: String)?) -> (title: String, subtitle: String?)? {
        chosen.map { opt in
            query?.triggerDisplay(label: opt.label, description: opt.description, row: opt.row) ?? (opt.label, opt.description)
        } ?? fallback.map { ($0.title, nil) }
    }

    private func heading(_ chosen: CmsFormChoice?) -> some View {
        let fallback = chosen == nil ? groupFallback() : nil
        let shown = display(chosen, fallback)
        let locked = readOnly || (!allowsNone && options.count == 1 && chosen != nil)
        let ink = shown == nil ? runtime.theme.formHint(runtime.theme.textSecondary) : locked ? runtime.theme.textPrimary : runtime.theme.formValue(runtime.theme.accent)
        return HStack(spacing: 10) {
            if let tileChoice = chosen ?? fallback?.choice, let tile = tiles[tileChoice.value] {
                Image(cmsPlatformImage: tile).resizable().scaledToFit().frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                // Over the record's own name it is a caption, as quiet as the line under it.
                Text(label).font(runtime.theme.lettered(.formHint, runtime.theme.font(size: 14, weight: .regular))).foregroundStyle(runtime.theme.formHint(runtime.theme.textSecondary))
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        let title = shown?.title ?? placeholder ?? "Choose"
                        Text(title)
                            .font(runtime.theme.lettered(.formHeading, runtime.theme.font(size: 18, weight: .bold))).foregroundStyle(ink)
                            .cmsWholeWords(title)
                        if let line = shown?.subtitle {
                            Text(line).font(runtime.theme.lettered(.formHint, runtime.theme.font(size: 13, weight: .regular))).foregroundStyle(runtime.theme.formHint(runtime.theme.textSecondary))
                        }
                    }
                    if !locked {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                            .foregroundStyle(ink).accessibilityHidden(true)
                    }
                }
                // Beside it there's no room for the name.
                if typeSize.isAccessibilitySize, badge?.turns != true { chip.padding(.top, 4) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if !typeSize.isAccessibilitySize, badge?.turns != true { chip }
        }
        .frame(minHeight: 57)
        .contentShape(Rectangle())
        .cmsInspectorID("Cms.recordForm.dropdown.trigger")
    }

    @ViewBuilder
    private var chip: some View {
        if let badge {
            let words = HStack(spacing: 4) {
                if badge.turns {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 8, weight: .bold)) // theme-exempt: an SF Symbol's size, not text
                }
                Text(badge.text).font(runtime.theme.font(size: 11, weight: .semibold))
            }
            .foregroundStyle(badge.color)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .overlay { Capsule().stroke(badge.color.opacity(0.75), lineWidth: 1) }
            .fixedSize()
            if badge.turns, let formTurn {
                // A finger's room around a small chip, with none of it taken from what is beside it.
                Button(action: formTurn.turn) { words.padding(.horizontal, 6).padding(.vertical, 12).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .padding(.horizontal, -6).padding(.vertical, -12)
                    .allowsHitTesting(badge.isReady)
                    .accessibilityLabel(badge.label ?? badge.text)
                    .cmsInspectorID("Cms.recordForm.badge")
            } else {
                words.cmsInspectorID("Cms.recordForm.badge")
            }
        }
    }

    /// Beside another button there may be no room for the name: then all in it stands closer together.
    @ViewBuilder
    private func trigger(_ chosen: CmsFormChoice?) -> some View {
        if sharesRow && compact && capsule && !readOnly {
            ViewThatFits(in: .horizontal) {
                trigger(chosen, paired: false)
                trigger(chosen, paired: true)
            }
        } else {
            trigger(chosen, paired: false)
        }
    }

    private func trigger(_ chosen: CmsFormChoice?, paired: Bool) -> some View {
        let single = (horizontal || capsule) && !allowsNone && options.count == 1
        let fallback = chosen == nil ? groupFallback() : nil
        let tileChoice = chosen ?? fallback?.choice
        let display = display(chosen, fallback)
        let hasSubtitle = (readOnly || !single || query?.triggerSubtitleColumn != nil) && (display?.subtitle != nil)
        let normal = single || compact ? Self.menuTileSize : Self.triggerTileSize
        let tileSize = paired ? 24 : (tileChoice?.rowIcon != nil && picture == nil ? Self.badgeSize : normal)
        return HStack(spacing: paired ? 6 : 12) {
            if let tileChoice, let tile = tiles[tileChoice.value] {
                Image(cmsPlatformImage: tile)
                    .resizable()
                    .frame(width: tileSize, height: tileSize)
            } else if let tileChoice, let symbol = fallbackSymbol(tileChoice) {
                Image(systemName: symbol)
                    .foregroundStyle(runtime.theme.paper)
                    .frame(width: tileSize, height: tileSize)
                    .background(runtime.theme.textSecondary, in: RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 2) {
                let emptyShown = display == nil && allowsNone && empty != nil
                Text(display?.title ?? (emptyShown ? empty!.label : placeholder ?? "Choose"))
                    // It is a button, and says what is chosen as buttons do.
                    .font(runtime.theme.words(.body, weight: .semibold))
                    // Nothing is chosen where "No job" stands, so it is as quiet as "Choose".
                    .foregroundStyle(display == nil ? runtime.theme.formHint(runtime.theme.textSecondary) :
                                        (capsule ? runtime.theme.formValue(runtime.theme.accent) : runtime.theme.ink))
                    .lineLimit(readOnly ? nil : 1)
                    .minimumScaleFactor(paired ? 0.82 : 1)
                if hasSubtitle, let description = display?.subtitle {
                    Text(description)
                        .font(runtime.theme.lettered(.formHint, runtime.theme.words(.footnote)))
                        .foregroundStyle(runtime.theme.formHint(Color.ripul(.textSecondary)))
                        .lineLimit(readOnly ? nil : 1)
                } else if emptyShown, let description = empty?.description {
                    Text(description)
                        .font(runtime.theme.lettered(.formHint, runtime.theme.words(.footnote)))
                        .foregroundStyle(runtime.theme.formHint(Color.ripul(.textSecondary)))
                        .lineLimit(readOnly ? nil : 1)
                }
            }
            Spacer(minLength: paired ? 0 : 8)
            if making {
                ProgressView().controlSize(.small)
            } else if !readOnly && (!single || capsule) {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.ripul(.footnote, weight: .semibold))
                    .foregroundStyle(runtime.theme.textSecondary)
            }
        }
        .padding(.horizontal, paired ? 8 : 16)
        .padding(.vertical, single || capsule ? 6 : 8)
        .frame(minHeight: single || capsule ? 40 : (hasSubtitle ? 48 : 44))
        .contentShape(Capsule())
        .cmsCapsule(runtime.theme)
        .cmsInspectorID("Cms.recordForm.dropdown.trigger")
    }

    /// Artwork may change while the job or role ID stays the same.
    private struct TileKey: Equatable {
        let value: String
        let icon: String?
        let color: String?
        let image: Image?
        let pictureCandidates: [CmsCalendarDecorations.ImageCandidate]
    }

    /// Native menus take a single bitmap. Draw the same tile once for the
    /// option and its selected value, preserving colour when the menu tints.
    @MainActor
    static func badgeTile(_ name: String, color: Color, image: Image? = nil) -> CmsPlatformImage? {
        let content = RoundedRectangle(cornerRadius: 6)
            .fill(image == nil ? color : .white)
            .frame(width: badgeSize, height: badgeSize)
            .overlay {
                if let image {
                    image.resizable().scaledToFit().padding(3)
                } else {
                    Image(systemName: CmsNavIcon.symbol(for: name) ?? name)
                        .resizable().scaledToFit().fontWeight(.semibold)
                        .foregroundStyle(.white).padding(6)
                }
            }
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        #if canImport(UIKit)
        return renderer.uiImage?.withRenderingMode(.alwaysOriginal)
        #else
        return renderer.nsImage
        #endif
    }

    @MainActor
    private func loadTiles() async {
        var next: [String: CmsPlatformImage] = [:]
        let cache = picture.map { _ in CmsMarkerImageCache.forPage(runtime) }
        for option in options {
            if let picture, let cache {
                let candidates = picture.pictureCandidates(option.row)
                if !candidates.isEmpty,
                   let image = await cache.resolve(candidates, size: CmsCalendarDecorations.imageRequestSize(Double(Self.triggerTileSize))) {
                    next[option.value] = Self.tile(image, whole: picture.image?.fit == "contain")
                    continue
                }
            }
            if let name = option.rowIcon {
                let color = runtime.color(option.color) ?? runtime.theme.textSecondary
                next[option.value] = Self.badgeTile(name, color: color, image: badgeImages[name])
                continue
            }
            if picture != nil, fallbackSymbol(option) == nil {
                // No picture or symbol. Use the initials to keep the labels aligned.
                next[option.value] = Self.initialsTile(option)
            }
        }
        guard !Task.isCancelled else { return }
        tiles = next
    }

    /// The initials an option's fallback tile draws (the web's `choiceInitials`):
    /// the first letter or digit of each of its label's first two words that have
    /// one, upper-cased; with no label, the key's first.
    static func initials(label: String, key: String) -> String {
        let first: (Substring) -> Character? = { $0.first { $0.isLetter || $0.isNumber } }
        let letters = label.split(whereSeparator: \.isWhitespace).compactMap(first).prefix(2)
        if !letters.isEmpty { return String(letters).uppercased() }
        return (first(Substring(key)).map { String($0) } ?? String(key.prefix(1))).uppercased()
    }

    /// An option with no picture as a tile of its initials on the calendar
    /// markers' palette colour hashed from its value: the picture tile's size and shape.
    static func initialsTile(_ option: CmsFormChoice) -> CmsPlatformImage {
        let text = initials(label: option.label, key: option.value)
        let hex = CmsCalendarDecorations.paletteColor(option.value)
        #if canImport(UIKit)
        let size = CGSize(width: triggerTileSize, height: triggerTileSize)
        let fill = CmsCss.color(hex).map { UIColor($0) } ?? .gray // theme-exempt: data palette, the markers'
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: 8).addClip()
            fill.setFill()
            UIRectFill(rect)
            let font = UIFont.systemFont(ofSize: (text.count > 1 ? 0.38 : 0.46) * size.width, weight: .bold)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white] // theme-exempt: text on a palette tile
            let drawn = (text as NSString).size(withAttributes: attributes)
            (text as NSString).draw(at: CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2),
                                    withAttributes: attributes)
        }.withRenderingMode(.alwaysOriginal)
        #else
        return CmsPlatformImage(size: NSSize(width: triggerTileSize, height: triggerTileSize))
        #endif
    }

    /// A picture drawn into a rounded tile, in its own colours, for a menu's icon slot. It fills the tile; `whole` (`image.fit: "contain"`), all of it is
    /// there with a margin round it, as a company's logo stands on its own white square.
    static func tile(_ image: CmsPlatformImage, whole: Bool = false) -> CmsPlatformImage {
        #if canImport(UIKit)
        let size = CGSize(width: triggerTileSize, height: triggerTileSize)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: 8).addClip()
            UIColor.white.setFill() // theme-exempt: a logo's own backdrop, as WAC's job tiles
            UIRectFill(rect)
            let s = image.size, room = size.width * (whole ? 20.0 / 26 : 1)
            let across = room / max(s.width, 1), down = room / max(s.height, 1), scale = whole ? min(across, down) : max(across, down)
            let drawn = CGSize(width: s.width * scale, height: s.height * scale)
            image.draw(in: CGRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
        }.withRenderingMode(.alwaysOriginal)
        #else
        return image
        #endif
    }
}

/// A capsule of glass: Liquid Glass on iOS 26, else the thin material. Regular,
/// not clear, glass: a clear capsule all but vanishes on a form's light ground
/// (WAC's own job trigger is regular glass too).


/// A form while it is saved, or under a panel of its own: nothing on it can be touched, and it looks as it did.
/// Turned off by the system, its buttons and choices faded and its labels, sums and typed answers didn't.
private struct CmsFormAtRest: ViewModifier {
    let isHeld: Bool

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!isHeld)
            .onChange(of: isHeld) { _, held in
                #if canImport(UIKit)
                // Nothing more is typed either.
                if held { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                #endif
            }
    }
}

/// Local-only details are not published to a site query, mutation or parameter.
private struct CmsRecordLookup<Content: View>: View {
    @ObservedObject var runtime: CmsRuntime
    let request: CmsRecordFormRequest
    let mutation: CmsMutationDef
    let presentation: CmsMasthead.Presentation
    let close: ((String?) -> Void)?
    @ViewBuilder let content: (CmsRecordFormRequest) -> Content
    @State private var dismiss = CmsDismissal()
    @State private var record: CmsRecordFormRequest.Destination?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let record = record ?? request.opened {
                switch record {
                case .regular(let form):
                    content(form)
                case .protected(let editor):
                    CmsPrivateRecordEditor(editor: editor, title: mutation.action?.form?.title ?? mutation.name ?? "Edit") { saved in
                        if saved { for slug in mutation.invalidateQueries ?? [] { runtime.invalidate(slug) } }
                        if let close { close(nil) } else { dismiss() }
                    }
                }
            } else if presentation == .page {
                waitingPage
            } else {
                VStack(spacing: 16) {
                    waiting
                    Button("Back", action: leave)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .cmsDismisses(dismiss)
        .task(id: attempt) {
            guard record == nil, request.opened == nil, !failed else { return }
            do {
                let value = try await request.destination(mutation, client: runtime.client, runner: runtime.operationRunner, allowPrivate: true)
                guard !Task.isCancelled else {
                    if case .protected(let editor) = value { editor.dismiss() }
                    return
                }
                record = value
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func leave() { if let close { close(nil) } else { dismiss() } }

    @ViewBuilder
    private var waiting: some View {
        if failed {
            Text("These details couldn’t be loaded.").multilineTextAlignment(.center)
            Button("Try again") { failed = false; attempt += 1 }
        } else {
            ProgressView().controlSize(.large).accessibilityLabel("Loading details")
        }
    }

    /// The page as it will open, its header and its card in place, while its record is read.
    private var waitingPage: some View {
        let form = mutation.action?.form
        let style = CmsMasthead.style(runtime.themeConfig, named: form?.masthead)
            .placingTitle(form?.mastheadOff != true ? form?.titlePlacement : nil)
        let banded = form?.mastheadOff != true
        let card = banded && style.sharesNavigationRow ? runtime.theme.paper : nil
        return ScrollView {
            VStack(spacing: 16) { waiting }
                .cmsSiteLettering(runtime.theme)
                .frame(maxWidth: .infinity, minHeight: 420)
                .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(runtime.theme.paper).shadow(color: .black.opacity(0.08), radius: 10, y: 5) }
                .padding(.horizontal, 16)
                .padding(.top, card == nil ? 14 : (form?.sectionStyle == "panels" ? 10 : 0))
        }
        .background(card == nil ? runtime.theme.paper : Color.clear)
        .modifier(CmsFormPageChrome(enabled: true, style: style, showsBand: banded, title: "", subtitle: nil,
                                    scroll: form?.mastheadScroll, cut: form?.mastheadCut, cardFill: card))
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CmsNavigationBack(runtime: runtime, joinsTitle: style.leadingTitle && banded,
                                    words: style.lightStatusBar && banded ? runtime.theme.color(role: style.text) : nil, busy: false,
                                    confirm: close == nil ? nil : leave))
        #endif
        .tint(runtime.theme.primary)
        .environmentObject(runtime)
        .cmsInspectorID("Cms.recordForm.loading")
    }
}
