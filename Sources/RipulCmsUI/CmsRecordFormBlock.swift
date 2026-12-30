import SwiftUI

/// Generic inline record form block (`type: "recordForm"`): renders a saved
/// mutation's declared inputs inline inside a card (ideal for detail page tabs
/// such as Resolution notes, Follow-up notes, or inline settings), prefilled
/// from `sourceQuerySlug` (with optional `fallbackQuery`), with dirty tracking
/// and inline Save confirmation.
struct CmsRecordFormBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsBlockHidden) private var blockHidden

    @State private var draft: [String: String] = [:]
    @State private var lastSeedKey = ""
    @State private var saving = false
    @State private var savedNotice = false
    @State private var saveError: String?

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var mutationSlug: String { props.string("mutationSlug") ?? "" }
    private var sourceQuerySlug: String? { props.string("sourceQuerySlug").flatMap { $0.isEmpty ? nil : $0 } }
    private var fallbackQuery: String? { props.string("fallbackQuery").flatMap { $0.isEmpty ? nil : $0 } }
    private var title: String? { props.string("title").flatMap { $0.isEmpty ? nil : $0 } }
    private var wrapInCard: Bool { props.bool("card") ?? true }

    private var mutation: CmsMutationDef? { runtime.mutationDefs[mutationSlug] }

    private var currentRow: [String: CmsJSON]? {
        if let sourceQuerySlug {
            return runtime.recordRow(for: sourceQuerySlug, fallback: fallbackQuery)
        }
        return fallbackQuery.flatMap { runtime.recordRow(for: $0) }
    }

    private var visibleInputs: [CmsActionInputDef] {
        let fixedKeys = Set(props.object("paramMap")?.keys.map { String($0) } ?? [])
        return (mutation?.action?.inputs ?? []).filter { inp in
            inp.hidden != true && !fixedKeys.contains(inp.name)
        }
    }

    private var seededValues: [String: String] {
        let row = currentRow ?? [:]
        let templates = props.object("values") ?? [:]
        var out: [String: String] = [:]
        for inp in visibleInputs {
            if let tpl = templates.string(inp.name) {
                out[inp.name] = Self.interpolate(tpl, row: row)
            } else if let raw = row[inp.name], raw != .null {
                out[inp.name] = raw.displayString
            } else {
                out[inp.name] = ""
            }
        }
        return out
    }

    private var seedKey: String {
        let id = currentRow?["id"]?.displayString ?? ""
        let pairs = visibleInputs.map { "\($0.name)=\(seededValues[$0.name] ?? "")" }.joined(separator: "\u{1f}")
        return "\(id)|\(pairs)"
    }

    private var isDirty: Bool {
        visibleInputs.contains { inp in
            let cur = (draft[inp.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let orig = (seededValues[inp.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return cur != orig
        }
    }

    private var submitLabel: String {
        if let custom = props.string("submitLabel"), !custom.isEmpty { return custom }
        if let formLabel = mutation?.action?.form?.submitLabel, !formLabel.isEmpty { return formLabel }
        return mutation?.action?.usualSubmitLabel ?? "Save"
    }

    private var usesStructuredForm: Bool {
        guard let form = mutation?.action?.form else { return false }
        return !form.sections.isEmpty || ["cards", "numberedCards", "singleCard"].contains(form.style ?? "")
    }

    private var structuredValues: [String: CmsJSON] {
        let row = currentRow ?? [:]
        var out: [String: CmsJSON] = [:]
        if let paramMap = props.object("paramMap") {
            for (k, v) in paramMap {
                let raw = CmsCards.text(v)
                let resolved = Self.interpolate(raw, row: row)
                if !resolved.isEmpty { out[k] = .string(resolved) }
            }
        }
        if let templates = props.object("values") {
            for (k, v) in templates {
                if case .string(let tpl) = v {
                    let resolved = Self.interpolate(tpl, row: row)
                    if !resolved.isEmpty { out[k] = .string(resolved) }
                    else if !tpl.contains("{") { out[k] = .string(tpl) }
                } else if v != .null {
                    out[k] = v
                }
            }
        }
        for inp in mutation?.action?.inputs ?? [] where out[inp.name] == nil {
            if let raw = row[inp.name], raw != .null { out[inp.name] = raw }
        }
        return out
    }

    private var structuredIdentity: String {
        var parts = [mutationSlug]
        let paramKeys = (props.object("paramMap")?.keys.map { String($0) } ?? []).sorted()
        if !paramKeys.isEmpty {
            let vals = structuredValues
            for k in paramKeys { parts.append("\(k)=\(vals[k]?.displayString ?? "")") }
        } else if let id = currentRow?["id"], id != .null {
            parts.append("id=\(id.displayString)")
        }
        return parts.joined(separator: "|")
    }

    var body: some View {
        let hiddenByCond = !runtime.isHeld(block) && props.object("visibleWhen").map { !runtime.conditionHolds($0) } ?? false
        Group {
            if blockHidden || hiddenByCond {
                EmptyView()
            } else if props["pendingReview"] != nil {
                if let trigger = CmsReviewTrigger(props), !runtime.isDesignMode {
                    CmsReviewLauncher(trigger: trigger)
                }
            } else if usesStructuredForm, let mutation {
                structuredBody(mutation)
            } else if wrapInCard {
                formBody
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                formBody
            }
        }
        .onAppear { if props["pendingReview"] == nil && !usesStructuredForm { syncSeedIfNeeded() } }
        .onChange(of: seedKey) { _ in if props["pendingReview"] == nil && !usesStructuredForm { syncSeedIfNeeded() } }
        .task(id: sourceQuerySlug) {
            if let sourceQuerySlug { runtime.ensureLoaded(sourceQuerySlug) }
        }
        .cmsInspectorID("Cms.recordFormBlock")
    }

    @ViewBuilder
    private func structuredBody(_ mutation: CmsMutationDef) -> some View {
        let inputs = mutation.action?.inputs ?? []
        let sheet = CmsRecordFormSheet(
            runtime: runtime,
            mutation: mutation,
            inputs: inputs,
            values: structuredValues,
            onSave: { values in
                await saveStructured(mutation: mutation, values: values)
            },
            kept: .init(unseen: Array((props.object("paramMap") ?? [:]).keys)),
            presentation: .page,
            inline: true
        )
        .id(structuredIdentity)

        if wrapInCard {
            VStack(alignment: .leading, spacing: 10) {
                if let title {
                    Text(title)
                        .font(runtime.theme.lettered(.formHeading, runtime.theme.font(size: 12, weight: .semibold)))
                        .foregroundStyle(runtime.theme.formHeading(runtime.theme.textSecondary))
                }
                sheet
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let title {
                    Text(title)
                        .font(runtime.theme.lettered(.formHeading, runtime.theme.font(size: 12, weight: .semibold)))
                        .foregroundStyle(runtime.theme.formHeading(runtime.theme.textSecondary))
                }
                sheet
            }
        }
    }

    /// `CmsRecordFormSheet` delivers mutation params already encoded as
    /// `{ "value": ..., "type": ... }` envelopes via `CmsListSave.parentParams`.
    /// Merge any missing `paramMap` bindings (encoding only those additions)
    /// without double-wrapping values already encoded by the sheet.
    internal static func mergeStructuredParams(
        inputs: [CmsActionInputDef],
        params: [String: CmsJSON],
        paramMap: [String: CmsJSON]?,
        row: [String: CmsJSON]
    ) -> [String: CmsJSON] {
        var merged = params
        var missing: [String: CmsJSON] = [:]
        if let paramMap {
            for (k, v) in paramMap {
                let isEmptyEnvelope: Bool
                if let existing = merged[k] {
                    if existing == .null {
                        isEmptyEnvelope = true
                    } else if let obj = existing.objectValue, let inner = obj["value"] {
                        isEmptyEnvelope = inner == .null || (inner.stringValue?.isEmpty == true)
                    } else {
                        isEmptyEnvelope = false
                    }
                } else {
                    isEmptyEnvelope = true
                }
                guard isEmptyEnvelope else { continue }
                let raw = CmsCards.text(v)
                let resolved = Self.interpolate(raw, row: row)
                if !resolved.isEmpty { missing[k] = .string(resolved) }
            }
        }
        if !missing.isEmpty {
            for (k, v) in CmsActionForm.typedParams(inputs, values: missing) {
                merged[k] = v
            }
        }
        return merged
    }

    private func saveStructured(mutation: CmsMutationDef, values: [String: CmsJSON]) async -> String? {
        let row = currentRow ?? [:]
        let inputs = mutation.action?.inputs ?? []
        let typed = Self.mergeStructuredParams(
            inputs: inputs,
            params: values,
            paramMap: props.object("paramMap"),
            row: row
        )
        switch await runtime.runMutation(mutation.slug, params: typed) {
        case .done(_, let text):
            runtime.showNotice(text)
            if let sourceQuerySlug, !(mutation.invalidateQueries ?? []).contains(sourceQuerySlug) {
                runtime.invalidate(sourceQuerySlug)
            }
            return nil
        case .failed(let message):
            return message
        }
    }

    private var formBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(runtime.theme.lettered(.formHeading, runtime.theme.font(size: 12, weight: .semibold)))
                    .foregroundStyle(runtime.theme.formHeading(runtime.theme.textSecondary))
            }

            ForEach(visibleInputs, id: \.name) { inp in
                inputView(inp)
            }

            if let saveError {
                Text(saveError)
                    .font(runtime.theme.lettered(.formError, runtime.theme.font(size: 12, weight: .regular)))
                    .foregroundStyle(runtime.theme.formError(runtime.theme.error))
            }

            HStack(spacing: 10) {
                Button(action: save) {
                    if saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(submitLabel)
                            .font(runtime.theme.font(size: 13, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(runtime.theme.part(.formSave) ?? runtime.theme.primary)
                .controlSize(.small)
                .disabled(saving || !isDirty || mutationSlug.isEmpty)
                .cmsInspectorID("Cms.recordFormBlock.save")

                if savedNotice {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(runtime.theme.font(size: 12, weight: .regular))
                        .foregroundStyle(runtime.theme.success)
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func inputView(_ inp: CmsActionInputDef) -> some View {
        let binding = Binding<String>(
            get: { draft[inp.name] ?? seededValues[inp.name] ?? "" },
            set: { next in
                draft[inp.name] = next
                if savedNotice { savedNotice = false }
            }
        )
        let hideLabel = visibleInputs.count == 1
            && title != nil
            && inp.displayLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(title!.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        if inp.type == "markdown" {
            VStack(alignment: .leading, spacing: 6) {
                if !hideLabel {
                    Text(inp.displayLabel)
                        .font(runtime.theme.lettered(.formLabel, runtime.theme.font(size: 12, weight: .semibold)))
                        .foregroundStyle(runtime.theme.formLabel(runtime.theme.textSecondary))
                }
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    RipulMarkdownEditor(
                        text: binding,
                        placeholder: inp.placeholder ?? "Write Markdown…",
                        minHeight: 96,
                        maxHeight: 240,
                        maxCharacters: inp.validation?.maxLength,
                        compact: true,
                        showTemplates: inp.showTemplates == true,
                        isDisabled: saving,
                        identifier: "Cms.recordFormBlock.markdown.\(inp.name)"
                    )
                } else {
                    TextEditor(text: binding)
                        .frame(minHeight: 96)
                        .padding(8)
                        .background(runtime.theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .disabled(saving)
                }
                #else
                TextEditor(text: binding)
                    .frame(minHeight: 96)
                    .padding(8)
                    .background(runtime.theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .disabled(saving)
                #endif
            }
        } else {
            CmsLabeledTextField(
                theme: runtime.theme,
                label: inp.displayLabel,
                placeholder: inp.placeholder ?? "",
                text: binding,
                icon: CmsButtonMenu.symbolName(inp.icon),
                monospace: inp.monospace == true,
                disabled: saving
            )
        }
    }

    private func syncSeedIfNeeded() {
        guard seedKey != lastSeedKey else { return }
        lastSeedKey = seedKey
        draft = seededValues
        saveError = nil
    }

    private func save() {
        guard !saving, isDirty, !mutationSlug.isEmpty else { return }
        saving = true
        savedNotice = false
        saveError = nil
        let row = currentRow ?? [:]
        var params: [String: CmsJSON] = [:]
        if let paramMap = props.object("paramMap") {
            for (k, v) in paramMap {
                let raw = CmsCards.text(v)
                let resolved = Self.interpolate(raw, row: row)
                if !resolved.isEmpty {
                    params[k] = CmsParameterKinds.typedParam(resolved, type: "string")
                }
            }
        }
        for inp in visibleInputs {
            let val = (draft[inp.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            params[inp.name] = CmsParameterKinds.typedParam(val, type: "string")
        }
        Task {
            let outcome = await runtime.runMutationResult(mutationSlug, params: params)
            await MainActor.run {
                saving = false
                switch outcome {
                case .success:
                    savedNotice = true
                    if let sourceQuerySlug { runtime.invalidate(sourceQuerySlug) }
                case .failure(let refusal):
                    saveError = refusal.message
                }
            }
        }
    }

    private static func interpolate(_ template: String, row: [String: CmsJSON]) -> String {
        let trimmed = template.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"), trimmed.filter({ $0 == "{" }).count == 1 {
            let col = String(trimmed.dropFirst().dropLast())
            if let v = row[col], v != .null { return v.displayString }
            return ""
        }
        let pattern = try? NSRegularExpression(pattern: #"\{([A-Za-z_]\w*)\}"#)
        let ns = template as NSString
        let matches = pattern?.matches(in: template, range: NSRange(location: 0, length: ns.length)) ?? []
        guard !matches.isEmpty else { return template }
        var out = ""
        var cursor = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let col = ns.substring(with: m.range(at: 1))
            if let v = row[col], v != .null { out += v.displayString }
            cursor = m.range.location + m.range.length
        }
        out += ns.substring(from: cursor)
        return out
    }
}

/// Present once per transition into the eligible state, once anything shown after the run that got it there
/// (`action.after`) has gone. An invalidation while
/// repricing must not replace the mounted editor or lose its original revision.
private struct CmsReviewLauncher: View {
    @EnvironmentObject private var runtime: CmsRuntime
    let trigger: CmsReviewTrigger
    @State private var request: CmsRecordFormRequest?
    @State private var presentedKey: [CmsJSON]?
    /// The record is read before its page opens, so the page opens filled in. The latest reading; a row that
    /// changes meanwhile starts another.
    @State private var opening: UUID?
    /// The button is for a review that was closed: not while its page is still coming up over this one.
    @State private var offersButton = false

    private struct Ready: Equatable {
        let key: [CmsJSON]?
        let waiting: Bool
    }

    private var rows: [CmsApiRow]? {
        if case .ok(let result) = runtime.state(for: trigger.query) { return result.rows }
        return nil
    }

    var body: some View {
        let records = rows
        let key = records.flatMap(trigger.identity)
        VStack {
            if opening != nil || (key != nil && !offersButton && !runtime.showingAfter) {
                ProgressView().controlSize(.large).tint(runtime.theme.primary)
                    .frame(maxWidth: .infinity, minHeight: 90)
                    .cmsInspectorID("Cms.recordForm.review.opening")
            } else if let key, let row = records?.first, !runtime.showingAfter {
                Button(trigger.label) { Task { await present(row, key: key) } }
                    .buttonStyle(.borderedProminent)
                    .cmsInspectorID("Cms.recordForm.review.open")
            }
        }
        .modifier(CmsRecordFormPresenter(runtime: runtime, request: $request))
        .task(id: Ready(key: records.map { _ in key ?? [] }, waiting: runtime.showingAfter)) {
            guard !runtime.showingAfter, let records, !Task.isCancelled else { return }
            guard let key, let row = records.first else { presentedKey = nil; offersButton = false; return }
            await present(row, key: key, again: false)
        }
    }

    private func present(_ row: CmsApiRow, key: [CmsJSON], again: Bool = true) async {
        if again || presentedKey != key {
            offersButton = false
            await open(row, key: key)
        }
        guard presentedKey == key, !offersButton else { return }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if !Task.isCancelled { offersButton = true }
    }

    private func open(_ row: CmsApiRow, key: [CmsJSON]) async {
        let reading = UUID()
        opening = reading
        defer { if opening == reading { opening = nil } }
        var next = CmsRecordFormRequest(spec: .init(mutationSlug: trigger.form), row: row)
        next.pendingReview = trigger
        if let form = runtime.mutationDefs[trigger.form], trigger.accepts(form) {
            // One that can't be read opens anyway: its page says so and offers to try again.
            next.opened = try? await next.destination(form, client: runtime.client, runner: runtime.operationRunner, allowPrivate: false)
        }
        guard !Task.isCancelled, opening == reading else { return }
        presentedKey = key
        request = next
    }
}
