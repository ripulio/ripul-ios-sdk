#if os(iOS)
import SwiftUI
import UIKit

/// Draws `CmsRuntime.pendingAfter`: a full-screen countdown in the brand
/// gradient (WAC's 3-2-1 after WAC in), then the summary as a sheet (WAC's
/// "Shift completed"), then the page `after.open` names. Between the two,
/// `after.round` asks to round the saved times (WAC's "Round shift times?").
struct CmsMutationAfterOverlay: ViewModifier {
    @ObservedObject var runtime: CmsRuntime
    @State private var counting: CmsRuntime.PendingAfter?
    @State private var presentation: UUID?
    @State private var summary: CmsRuntime.PendingAfter?
    @State private var rounding: RoundStage?
    @State private var applying = false
    /// The page `after.round.off` opens, over the record, before the steps go on.
    @State private var settings: SettingsStage?

    /// The round step's question: what it would change, from the shared rules.
    struct RoundStage: Identifiable {
        let id = UUID()
        let pending: CmsRuntime.PendingAfter
        let round: CmsMutationAfter.Round
        let start: Date
        let end: Date
        let q: CmsMutationAfter.Quantised
    }

    struct SettingsStage: Identifiable {
        let id = UUID()
        let pending: CmsRuntime.PendingAfter
        let page: String
    }

    func body(content: Content) -> some View {
        content
            .onAppear { runtime.drawsAfter = true }
            .onReceive(runtime.$pendingAfter) { pending in
                guard let pending else { return }
                runtime.pendingAfter = nil
                presentation = pending.id
                runtime.showingAfter = pending.after.hasSteps
                // A form that ran the mutation is still closing: present
                // once it has gone (a cover over a closing sheet doesn't show).
                // A step over a page with nothing on it has nothing to wait for;
                // going on to another page still lets a pushed form close.
                let wait = pending.after.hasSteps && !Self.somethingIsPresented ? 0 : 0.6
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                    guard presentation == pending.id else { return }
                    if pending.after.countdown != nil {
                        counting = pending
                        runtime.phoneLayer?.show(.init(id: pending.id, slides: true, view: AnyView(CmsCountdownCover(runtime: runtime, pending: pending) { end(pending) }), close: { end(pending) }))
                    } else {
                        afterCountdown(pending)
                    }
                }
            }
            .onDisappear {
                guard counting == nil else { return }
                presentation = nil
                runtime.showingAfter = false
            }
            .fullScreenCover(item: runtime.phoneLayer == nil ? $counting : .constant(nil)) { pending in
                CmsCountdownCover(runtime: runtime, pending: pending) { end(pending) }
                    .id(pending.id)
                    .cmsSeeThroughCover()
            }
            .ripulAlert(rounding?.round.title ?? "", isPresented: Binding(get: { rounding != nil }, set: { if !$0, !applying { skipRound() } }), presenting: rounding) { stage in
                Button("Apply") { apply(stage) }
                    .cmsInspectorID("Cms.afterRound.apply")
                // No cancel role: the system would put it last, under the way to the setting.
                Button("Keep exact") { skipRound() }
                    .cmsInspectorID("Cms.afterRound.keep")
                if let page = stage.round.offPage, runtime.sitePage != nil {
                    Button(stage.round.offLabel) { openSetting(page) }
                        .cmsInspectorID("Cms.afterRound.off")
                } else {
                    Button(stage.round.offLabel, role: .destructive) {
                        CmsMutationAfter.setRounding(stage.round.setting, on: false)
                        skipRound()
                    }
                    .cmsInspectorID("Cms.afterRound.off")
                }
            } message: { stage in
                Text(roundLines(stage))
            }
            .overlay { if applying { CmsWorkingPanel(theme: runtime.theme) } }
            .cmsSheet(item: $settings) { stage in settingsPage(stage) }
            .cmsSheet(item: $summary, size: .form) { pending in
                summarySheet(pending)
            }
    }

    private static var somethingIsPresented: Bool {
        UIApplication.shared.connectedScenes.contains { scene in
            (scene as? UIWindowScene)?.windows.contains { $0.rootViewController?.presentedViewController != nil } == true
        }
    }

    private func finish(_ pending: CmsRuntime.PendingAfter) {
        runtime.showingAfter = false
        if let fill = pending.after.fillRecord, case let came = fill.row(pending.result), !came.isEmpty {
            runtime.setSelectedRows(fill.query, rows: [(runtime.selectedRow(fill.query) ?? [:]).merging(came) { $1 }])
        }
        if let pick = pending.after.pick, let value = pick.value(result: pending.result, sent: pending.sent) { runtime.tick(value, in: pick.list) }
        let done = pending.after.closePages
        for _ in done { guard done.contains(where: { runtime.closePushedPage?($0) == true }) else { break } }
        if let record = pending.after.openRecord, let row = record.row(pending.result) {
            runtime.setSelectedRows(record.query, rows: [row])
            runtime.navigate(toPage: record.page)
        } else if let page = pending.after.openPage {
            // One that is open underneath is gone back to. Opened again, Back would lead to what was just finished with.
            if !runtime.returnToPage(page) { runtime.navigate(toPage: page) }
        }
        runtime.endWith(pending.offer, pending.review)
    }

    private func end(_ pending: CmsRuntime.PendingAfter) {
        guard counting?.id == pending.id, presentation == pending.id else { return }
        counting = nil
        runtime.phoneLayer?.take(pending.id)
        // Let the cover go before the alert or sheet comes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard presentation == pending.id else { return }
            afterCountdown(pending)
        }
    }

    /// The round step (when it would change something), else the summary, else the page.
    private func afterCountdown(_ pending: CmsRuntime.PendingAfter) {
        if let stage = roundStage(pending) { rounding = stage } else { toSummary(pending) }
    }

    private func toSummary(_ pending: CmsRuntime.PendingAfter) {
        if pending.after.summary != nil { summary = pending } else { finish(pending) }
    }

    private static func date(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: text) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }

    /// What rounding would change, or nil when it is off or changes nothing (the web's roundPlan).
    private func roundStage(_ pending: CmsRuntime.PendingAfter) -> RoundStage? {
        guard let r = pending.after.round else { return nil }
        let setting = runtime.rounding(r.setting, kept: r.kept)
        guard setting.on else { return nil }
        let run = CmsJSON.object(["result": pending.result ?? .null])
        func time(_ t: String?) -> Date? { t.flatMap { Self.date(CmsMutationAfter.fill($0, run: run).text) } }
        guard let start = time(r.start), let end = time(r.end) else { return nil }
        let q = CmsMutationAfter.quantise(start: start, end: end, plannedStart: time(r.plannedStart), plannedEnd: time(r.plannedEnd),
                                          windowMinutes: setting.windowMinutes, granularityMinutes: r.granularityMinutes)
        guard q.startChanged || q.endChanged else { return nil }
        return RoundStage(pending: pending, round: r, start: start, end: end, q: q)
    }

    private func roundLines(_ stage: RoundStage) -> String {
        let f = DateFormatter()
        f.calendar = CmsCalendar.current
        f.dateFormat = "HH:mm"
        return [
            stage.q.startChanged ? "Start  \(f.string(from: stage.start)) → \(f.string(from: stage.q.start))" : nil,
            stage.q.endChanged ? "End  \(f.string(from: stage.end)) → \(f.string(from: stage.q.end))" : nil,
        ].compactMap { $0 }.joined(separator: "\n")
    }

    private func skipRound() {
        guard let stage = rounding else { return }
        rounding = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { toSummary(stage.pending) }
    }

    /// The times stay exact, and the page with the setting opens once the question has gone.
    private func openSetting(_ page: String) {
        guard let stage = rounding else { return }
        rounding = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { settings = SettingsStage(pending: stage.pending, page: page) }
    }

    private func settingsPage(_ stage: SettingsStage) -> some View {
        NavigationStack {
            (runtime.sitePage?(stage.page) ?? AnyView(EmptyView()))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { settings = nil }.cmsInspectorID("Cms.afterRound.setting.done")
                    }
                }
        }
        .environmentObject(runtime)
        // However it is closed, by Done or a swipe, the steps go on once it has gone.
        .onDisappear { toSummary(stage.pending) }
    }

    /// Runs `apply.run` with `{start}` and `{end}` as the rounded times; the
    /// summary then shows the record as saved after rounding when the call returns it.
    private func apply(_ stage: RoundStage) {
        applying = true
        rounding = nil
        let iso = ISO8601DateFormatter()
        let run = CmsJSON.object(["result": stage.pending.result ?? .null,
                                  "start": .string(iso.string(from: stage.q.start)),
                                  "end": .string(iso.string(from: stage.q.end))])
        let inputs = runtime.mutationDefs[stage.round.applyRun]?.action?.inputs ?? []
        var params: [String: CmsJSON] = [:]
        for (name, template) in stage.round.applyInputs {
            let type = inputs.first { $0.name == name }?.type ?? "string"
            let known = ["integer", "float", "boolean", "timestamp", "date"].contains(type) ? type : "string"
            params[name] = .object(["value": .string(CmsMutationAfter.fill(template, run: run).text), "type": .string(known)])
        }
        Task { @MainActor in
            let result = await runtime.runMutationResult(stage.round.applyRun, params: params)
            applying = false
            var next = stage.pending
            if case .success(let saved?) = result, case .object = saved {
                next = CmsRuntime.PendingAfter(after: stage.pending.after, result: saved, sent: stage.pending.sent, offer: stage.pending.offer, review: stage.pending.review)
            } else if case .failure(let refusal) = result {
                // The record is saved as it was: say so rather than show the exact times as if they were chosen.
                runtime.showNotice(refusal.message)
            }
            toSummary(next)
        }
    }

    @ViewBuilder
    private func summarySheet(_ pending: CmsRuntime.PendingAfter) -> some View {
        let run = CmsJSON.object(["result": pending.result ?? .null])
        let s = pending.after.summary!
        NavigationStack {
            List {
                if let subtitle = s.subtitle {
                    let text = CmsMutationAfter.fill(subtitle, run: run).text
                    if !text.isEmpty {
                        Text(text).font(runtime.theme.words(.headline)).foregroundStyle(.ripul(.textSecondary))
                    }
                }
                Section {
                    ForEach(Array(s.lines.enumerated()), id: \.offset) { _, line in
                        let filled = CmsMutationAfter.fill(line.value, run: run)
                        if !filled.missing, !filled.text.trimmingCharacters(in: .whitespaces).isEmpty {
                            LabeledContent(line.label) {
                                Text(filled.text).font(runtime.theme.font(.body, weight: .semibold)).monospacedDigit()
                            }
                        }
                    }
                }
                .cmsSiteLettering(runtime.theme)
            }
            .navigationTitle(CmsMutationAfter.fill(s.title, run: run).text)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.done ?? "Done") {
                        summary = nil
                        finish(pending)
                    }
                    .cmsInspectorID("Cms.afterSummary.done")
                }
            }
        }
        .cmsInspectorID("Cms.afterSummary")
    }
}

/// Created per presentation, including repeat presentations with the same duration.
struct CmsCountdown {
    private(set) var value: Int
    private(set) var completed = false

    init(_ seconds: Int) { value = max(1, seconds) }

    mutating func tick() -> Bool {
        guard !completed else { return false }
        if value == 1 { return finish() }
        value -= 1
        return false
    }

    mutating func finish() -> Bool {
        guard !completed else { return false }
        completed = true
        return true
    }
}

private struct CmsCountdownCover: View {
    let runtime: CmsRuntime
    let pending: CmsRuntime.PendingAfter
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var clock: CmsCountdown
    /// The cover has finished sliding up. Counted from when it began, the first
    /// number was gone before anyone could read it: the slide takes half its
    /// second, and the page underneath reads itself again at the same time.
    @State private var up = false
    private var counting: Bool { up && phase == .active }

    init(runtime: CmsRuntime, pending: CmsRuntime.PendingAfter, done: @escaping () -> Void) {
        self.runtime = runtime
        self.pending = pending
        self.done = done
        _clock = State(initialValue: CmsCountdown(pending.after.countdown ?? 1))
    }

    private func finish() {
        if clock.finish() { done() }
    }

    var body: some View {
        ZStack {
            runtime.theme.gradient.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("\(clock.value)")
                    .font(runtime.theme.font(exactly: 160, weight: .heavy).monospacedDigit())
                    .foregroundStyle(runtime.theme.color(role: .paper))
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                    .id(clock.value)
                    .transition(reduceMotion ? .identity : .asymmetric(insertion: .scale(scale: 1.4).combined(with: .opacity), removal: .opacity))
                if let text = pending.after.countdownText {
                    Text(text)
                        .font(runtime.theme.words(.title3))
                        .foregroundStyle(runtime.theme.color(role: .paper).opacity(0.9))
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .background { if !up { PresentationEndReader { up = true; runtime.pageCovered() } } }
        .task(id: counting) {
            guard counting else { return }
            while !clock.completed {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
                guard counting, !Task.isCancelled else { return }
                if withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35), { clock.tick() }) {
                    done()
                    return
                }
            }
        }
    }
}
#endif
