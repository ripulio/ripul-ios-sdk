import SwiftUI

/// A review's records, one after another (`review.queueColumn`). They keep the order they had when it opened while each
/// decision refreshes the query they came from, and each has a form and a revision of its own: the form its own values choose, where
/// there are `variants`. A refusal stays put.
///
/// After a few saves in a row it can offer to save the rest at once (`review.batchFollowUp`), with the form the queue itself has. One
/// that was changed first isn't counted: somebody who puts each right doesn't want them all saved as they are.
struct CmsReviewSequence<Content: View>: View {
    @ObservedObject var runtime: CmsRuntime
    let spec: CmsRowFormSpec
    let review: CmsRowFormSpec.Review
    let rows: [[String: CmsJSON]]
    let content: (CmsRecordFormRequest, CmsFormReviewItem) -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    /// The form on screen, one for as long as it is there: a form that reads its record first starts again for another request
    /// (`CmsRecordLookup`), and this view is drawn again whenever anything on the site is.
    @State private var current: CmsRecordFormRequest?
    /// The next one, its record read while this one is on screen, so that it is there at once.
    @State private var ahead: (place: Int, request: CmsRecordFormRequest)?
    @State private var inARow = 0
    /// Those saved together, which are not shown again.
    @State private var saved: Set<Int> = []
    @State private var asked = false
    @State private var asking = false
    /// How many of the rest are done, while they are being saved.
    @State private var working: (done: Int, of: Int)?

    var body: some View {
        let row = rows[index]
        let item = CmsFormReviewItem(spec: review, context: review.contextColumn.flatMap { row.string($0) },
                                     progress: review.queueColumn == nil ? nil : "\(index + 1) of \(rows.count)", complete: next)
        NavigationStack {
            if let current { content(current, item) }
        }
        .id(index)
        .onAppear { if current == nil { current = CmsRecordFormRequest(spec: spec, row: row) } }
        .task(id: index) { await readAhead() }
        .cmsInteractiveDismissDisabled()
        .disabled(working != nil)
        .overlay { if let working { progress(working) } }
        // The page that says a notice is under this one.
        .overlay(alignment: .bottom) { CmsNoticeView(runtime: runtime) }
        .ripulAlert(words(review.followUp?.title) ?? "", isPresented: $asking) {
            Button(review.followUp?.cancelLabel ?? "Not now", role: .cancel) {}
            Button(words(review.followUp?.confirmLabel, one: review.followUp?.confirmLabelOne) ?? "") { saveRest() }
        } message: {
            Text(words(review.followUp?.message, one: review.followUp?.messageOne) ?? "")
        }
    }

    /// The next that is still waiting.
    private var following: Int? { rows.indices.first { $0 > index && !saved.contains($0) } }

    private func show(_ place: Int) {
        current = ahead?.place == place ? ahead?.request : CmsRecordFormRequest(spec: spec, row: rows[place])
        ahead = nil
        index = place
    }

    private func readAhead() async {
        guard let next = following else { return }
        var request = CmsRecordFormRequest(spec: spec, row: rows[next])
        guard let mutation = runtime.mutationDefs[request.spec.mutationSlug],
              request.spec.source != nil || mutation.action?.form?.editSessionSlug != nil else { return }
        // One that can't be read now is read again as it comes up, and says so there.
        request.opened = try? await request.destination(mutation, client: runtime.client, runner: runtime.operationRunner, allowPrivate: false)
        guard !Task.isCancelled, request.opened != nil else { return }
        ahead = (next, request)
    }

    private func progress(_ working: (done: Int, of: Int)) -> some View {
        ProgressView(value: Double(working.done), total: Double(max(1, working.of))) {
            Text("\(min(working.done + 1, working.of)) of \(working.of)").font(runtime.theme.words(.subheadline))
        }
        .progressViewStyle(.linear)
        .padding(20)
        .frame(maxWidth: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var rest: [Int] { review.followUp?.rest(rows, from: index, without: saved) ?? [] }

    private func words(_ text: String?, one: String? = nil) -> String? {
        review.followUp?.fill(text, one: one, count: max(1, rest.count), row: rows[index])
    }

    private func next(_ wasSaved: Bool, _ asItWas: Bool) {
        inARow = CmsRowFormSpec.Review.FollowUp.count(inARow, saved: wasSaved, asItWas: asItWas)
        guard let following else { return dismiss() }
        show(following)
        guard let followUp = review.followUp, wasSaved, !asked, inARow >= followUp.threshold,
              runtime.conditionHolds(followUp.visibleWhen) else { return }
        asked = true
        asking = true
    }

    /// The follow-up's own command, then each of the rest as its form would save it. What shows them is read again once, at
    /// the end. The first refusal's words are kept: they are the service's own reason.
    private func saveRest() {
        guard let followUp = review.followUp, working == nil else { return }
        let going = rest, row = rows[index]
        working = (0, max(1, going.count))
        Task { @MainActor in
            var refusal: String?
            var stale = Set<String>()
            var done = 0
            @MainActor func run(_ slug: String, templates: [String: String], row: [String: CmsJSON]) async -> Bool {
                let inputs = runtime.mutationDefs[slug]?.action?.inputs ?? []
                let values = CmsRecordFormRequest.values(templates: templates, row: row)
                let params = CmsActionForm.typedParams(inputs, values: CmsActionForm.validate(inputs, draft: CmsActionForm.draft(inputs, values: values)).values)
                let (outcome, queries) = await runtime.runMutationDeferringInvalidation(slug, params: params)
                stale.formUnion(queries)
                if case .failed(let words) = outcome { refusal = refusal ?? words; return false }
                return true
            }
            var goesOn = true
            if let slug = followUp.mutationSlug { goesOn = await run(slug, templates: followUp.values, row: row) }
            if goesOn {
                for place in going {
                    if await run(spec.mutationSlug, templates: spec.values, row: rows[place]) { saved.insert(place); done += 1 }
                    working = (min(done, going.count), max(1, going.count))
                }
            }
            for query in stale { runtime.invalidate(query) }
            working = nil
            finish(followUp, done: done, of: going.count, goesOn: goesOn, refusal: refusal, row: row)
        }
    }

    private func finish(_ followUp: CmsRowFormSpec.Review.FollowUp, done: Int, of count: Int, goesOn: Bool, refusal: String?, row: [String: CmsJSON]) {
        if goesOn, done == count {
            let words = followUp.fill(followUp.successMessage, one: followUp.successMessageOne, count: max(1, count), row: row)
            runtime.showNotice(words ?? followUp.mutationSlug.flatMap { runtime.mutationDefs[$0]?.successMessage } ?? "Done")
        } else {
            let some = done > 0 ? "\(done) of \(count) saved. " : ""
            runtime.showWarning(some + (refusal ?? "The rest are still waiting."))
        }
        // One that was refused stays on screen; otherwise the next that is still waiting, of any other kind.
        if count == 0 ? goesOn : saved.contains(index) {
            guard count > 0, let following else { return dismiss() }
            show(following)
        }
        inARow = 0
    }
}
