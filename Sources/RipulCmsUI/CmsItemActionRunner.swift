import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(SafariServices) && os(iOS)
import SafariServices
#endif

struct CmsInAppBrowserLink: Identifiable {
    let id = UUID()
    let url: URL
}

enum CmsClipboardHelper {
    static func copy(_ value: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = value
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        #endif
    }
}

#if canImport(SafariServices) && os(iOS)
struct CmsSafariSheetView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
#endif

/// Runs a card-shaped action for one row, outside a cards block: a swipe
/// action on a grid list row or a link list row (CmsSwipe). The cards' rules:
/// a run's inputs filled from the row's slots, inputs left out asked for in
/// the mutation's form, a confirm before it runs (the action's own text, else
/// the mutation's), its success message, and a failure said.
@MainActor
final class CmsItemActionRunner: ObservableObject {
    struct Confirm: CmsAsks {
        var slug: String
        var params: [String: CmsJSON]
        var title: String?
        var message: String
        var label: String
        var cancel = "Cancel"
        var destructive: Bool
        var query: String?
        /// A host action waiting on its question, with the row it is for, in place of a mutation.
        var host: String?
        var row: [String: CmsJSON]?
    }
    struct Ask { var slug: String; var params: [String: CmsJSON]; var inputs: [CmsActionInputDef]; var label: String }

    @Published var confirm: Confirm?
    @Published var asking: Ask?
    @Published var failure: String?
    @Published var note: String?
    @Published var recordForm: CmsRecordFormRequest?
    @Published var safariLink: CmsInAppBrowserLink?
    #if os(iOS)
    @Published var upload: CmsFileUpload?
    #endif
    /// The mutation a press started, until the page shows what it did.
    @Published private(set) var working: String?
    /// The row whose swipe it was, for that row alone to show.
    let atWork = CmsRowAtWork()
    private var swiped: String?

    /// A swipe action on a row: asks first when it says to.
    func perform(_ swipe: CmsSwipe.Action, row: [String: CmsJSON]?, query: String?, runtime: CmsRuntime, openURL: (URL) -> Void) {
        perform(swipe.action, label: swipe.label, confirm: swipe.confirm, confirmTitle: swipe.confirmTitle,
                confirmLabel: swipe.confirmLabel, destructive: swipe.confirmsInRed(runtime.themeConfig),
                row: row, query: query, swiped: row.map(CmsSwipeRowKey.of), runtime: runtime, openURL: openURL)
    }

    /// Any card-shaped action for a row (a swipe's, or a primitives node's tap). A mutation it runs at once is returned,
    /// to wait for.
    @discardableResult
    func perform(_ action: CmsCardAction, label: String, held: Bool = false, confirm ownConfirm: String? = nil,
                 confirmTitle: String? = nil, confirmLabel: String? = nil, destructive: Bool = false,
                 row: [String: CmsJSON]?, query: String?, swiped: String? = nil, runtime: CmsRuntime,
                 openURL: (URL) -> Void) -> Task<String?, Never>? {
        self.swiped = swiped
        switch action {
        case .openPage(let page, let params, let other, let choices):
            runtime.choose(other, from: query, row: row, params: params)
            runtime.pick(choices, on: page, row: row)
            runtime.navigate(toPage: page)
        case .openTab(let page):
            runtime.navigate(toPage: page)
        case .openURL(let address, let inApp, let copy, let copyMessage):
            let fill: (String) -> String = { template in
                guard let row else { return template.contains("{") ? "" : template }
                return CmsListRowLayout.fill(template, row: row) { CmsColumnPresentation(key: $0, json: [:]) } ?? ""
            }
            if let copy {
                let value = fill(copy).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    CmsClipboardHelper.copy(value)
                    let msg = copyMessage.map(fill).flatMap { $0.isEmpty ? nil : $0 } ?? "Copied"
                    showNote(msg)
                }
            }
            let filled = fill(address).trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: filled) {
                #if canImport(SafariServices) && os(iOS)
                if inApp, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    safariLink = CmsInAppBrowserLink(url: url)
                    return nil
                }
                #endif
                openURL(url)
            }
        case .openCopy(let template, let message):
            let fill: (String) -> String = { text in
                guard let row else { return text.contains("{") ? "" : text }
                return CmsListRowLayout.fill(text, row: row) { CmsColumnPresentation(key: $0, json: [:]) } ?? ""
            }
            let value = fill(template).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                CmsClipboardHelper.copy(value)
                let msg = message.map(fill).flatMap { $0.isEmpty ? nil : $0 } ?? "Copied"
                showNote(msg)
            }
        case .openShare(let share):
            share.filled { template in
                guard let row else { return template.contains("{") ? "" : template }
                return CmsListRowLayout.fill(template, row: row) { CmsColumnPresentation(key: $0, json: [:]) } ?? ""
            }?.present()
        case .openModal(let slug):
            let hasRow = row.map { !$0.isEmpty } ?? false
            if let query, let row, hasRow {
                runtime.setSelectedRows(query, rows: [row])
            }
            let key = CmsCardAction.modalOpenKey(slug)
            if !key.isEmpty {
                runtime.setSelectedRows(key, rows: [hasRow ? (row ?? [:]) : ["open": .bool(true)]])
            }
        case .openPermission(let channel):
            channel.turnOn()
        case .openSidebar(let edge):
            runtime.openSidebar(edge: edge)
        case .openForm(let spec):
            if let row, let offline = CmsRecordFormRequest.offlineQueuedItem(from: row, runtime: runtime) {
                recordForm = offline
            } else {
                recordForm = .opening(spec, row: row ?? [:], runtime: runtime)
            }
        case .openHost(let name, let params, let asks):
            if let asks, !held {
                confirm = Confirm(slug: "", params: params, title: asks.title, message: asks.message,
                                  label: asks.label ?? label, destructive: true, host: name, row: row)
            } else {
                runtime.invokeCardHostAction(name, params: params, row: row)
            }
        case .openWeb(let address, let title):
            CmsWebPage.open(address, title: title, row: row, runtime: runtime)
        case .openFile(let address, let title):
            #if os(iOS)
            CmsFilePage.open(address, title: title, row: row, query: query, runtime: runtime)
            #endif
        case .upload(let spec):
            #if os(iOS)
            upload = CmsFileUpload(spec, row: row)
            #endif
        case .gated(let need, let inner):
            guard runtime.allows(need, row: row, then: inner, query: query) else { return nil }
            return perform(inner, label: label, held: held, confirm: ownConfirm, confirmTitle: confirmTitle, confirmLabel: confirmLabel,
                           destructive: destructive, row: row, query: query, runtime: runtime, openURL: openURL)
        case .telling(let tell, let opening):
            defer { runtime.tell(tell, row: row) }
            return perform(opening, label: label, held: held, row: row, query: query, runtime: runtime, openURL: openURL)
        case .store(let action):
            runtime.selling?.perform(action, row: row)
        case .run(let slug, let inputs, _):
            let params = CmsCards.inputs(inputs, row: row)
            let def = runtime.mutationDefs[slug]
            let asked = CmsActionForm.askedInputs(def, paramMap: inputs)
            if !asked.isEmpty {
                asking = Ask(slug: slug, params: params, inputs: asked, label: label)
            } else if !held, let asks = ownConfirm.map({ CmsQuestion(title: confirmTitle, message: $0, label: confirmLabel ?? label) })
                        ?? def?.question(confirmLabel ?? label) {
                confirm = Confirm(slug: slug, params: params, title: asks.title ?? confirmTitle, message: asks.message, label: asks.label,
                                  cancel: asks.cancel, destructive: destructive || asks.destructive, query: query)
            } else {
                return Task { await execute(slug, params: params, runtime: runtime, shownBy: query) }
            }
        case .onboarding(let onb):
            switch onb {
            case .reset:
                runtime.resetOnboarding()
            case .complete(let page, let tab):
                let fill: (String?) -> String? = { raw in
                    guard let raw else { return nil }
                    guard let row else { return raw }
                    return CmsListRowLayout.fill(raw, row: row) { CmsColumnPresentation(key: $0, json: [:]) } ?? raw
                }
                runtime.completeOnboarding(page: fill(page), tab: fill(tab))
            }
        case .show, .close, .flip:
            break
        }
        return nil
    }

    /// Returns a failure's message (for the input sheet, which shows it). `shownBy` is the query whose row shows the
    /// change: a press is still working until that row is in.
    @discardableResult
    func execute(_ slug: String, params: [String: CmsJSON], runtime: CmsRuntime, reportFailure: Bool = true,
                 shownBy query: String? = nil) async -> String? {
        working = slug
        let row = swiped
        if let row { withAnimation(.easeOut(duration: 0.15)) { atWork.key = row } }
        defer {
            working = nil
            if atWork.key == row { withAnimation(.easeOut(duration: 0.2)) { atWork.key = nil } }
        }
        let shown = query.flatMap { runtime.mutationDefs[slug]?.invalidateQueries?.contains($0) == true ? $0 : nil }
        let before = shown.map { runtime.rowsShown($0) }
        let outcome = await runtime.runMutation(slug, params: params)
        if case .failed(let message) = outcome {
            if reportFailure { failure = message }
            return message
        }
        if let message = runtime.mutationDefs[slug]?.successMessage, !message.isEmpty {
            // A swipe's is said at the foot of the page, where a form's is: the foot of its list may be many screens down.
            if row == nil { showNote(message) } else { runtime.showNotice(message) }
        }
        if let shown, let before { await runtime.rows(shown, differFrom: before) }
        return nil
    }

    func showNote(_ message: String) {
        withAnimation { note = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation { if note == message { note = nil } }
        }
    }
}

/// The row something is being done to by its swipe.
@MainActor
final class CmsRowAtWork: ObservableObject {
    @Published fileprivate(set) var key: String?
}

/// What a card or a button says for a moment: with a tick where something was done (copied, saved), as the runtime's own notice has one, and without
/// where it is advice ("Please choose again").
struct CmsPassingNote: View {
    let text: String
    var done = true
    let theme: CmsPortalTheme

    var body: some View {
        Group { if done { Label(text, systemImage: "checkmark.circle.fill") } else { Text(text) } }
            .font(theme.words(.subheadline))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The runner's confirm, its asked inputs, its failure, its note and its record form.
struct CmsItemActionRunnerPresenter: ViewModifier {
    @ObservedObject var runner: CmsItemActionRunner
    let runtime: CmsRuntime

    func body(content: Content) -> some View {
        content
            .ripulAlert(runner.confirm?.heading ?? "", isPresented: Binding(get: { runner.confirm != nil }, set: { if !$0 { runner.confirm = nil } })) {
                Button(runner.confirm?.cancel ?? "Cancel", role: .cancel) {}
                Button(runner.confirm?.label ?? "OK", role: runner.confirm?.destructive == true ? .destructive : nil) {
                    guard let c = runner.confirm else { return }
                    if let host = c.host { runtime.invokeCardHostAction(host, params: c.params, row: c.row) }
                    else { Task { await runner.execute(c.slug, params: c.params, runtime: runtime, shownBy: c.query) } }
                }
            } message: {
                if let detail = runner.confirm?.detail { Text(detail) }
            }
            .cmsSheet(isPresented: Binding(get: { runner.asking != nil }, set: { if !$0 { runner.asking = nil } })) {
                if let ask = runner.asking {
                    let def = runtime.mutationDefs[ask.slug]
                    let save: ([String: CmsJSON]) async -> String? = { form in
                        var merged = ask.params
                        merged.merge(form) { _, new in new }
                        return await runner.execute(ask.slug, params: merged, runtime: runtime, reportFailure: false)
                    }
                    if let def, def.opensRecordForm {
                        CmsRecordFormSheet(runtime: runtime, mutation: def, inputs: ask.inputs, values: ask.params, onSave: save, kept: .given(ask.params))
                    } else {
                        CmsActionInputSheet(
                            runtime: runtime,
                            title: def?.name.flatMap { $0.isEmpty ? nil : $0 } ?? ask.label,
                            inputs: ask.inputs, mutation: def,
                            question: def?.question(ask.label),
                            onSave: save
                        )
                    }
                }
            }
            .ripulAlert("That didn’t work", isPresented: Binding(get: { runner.failure != nil }, set: { if !$0 { runner.failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(runner.failure ?? "")
            }
            #if os(iOS)
            .modifier(CmsFileUploadPresenter(runtime: runtime, request: $runner.upload))
            #endif
            .overlay(alignment: .bottom) {
                if let note = runner.note {
                    CmsPassingNote(text: note, theme: runtime.theme)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .modifier(CmsRecordFormPresenter(runtime: runtime, request: $runner.recordForm))
            #if canImport(SafariServices) && os(iOS)
            .cmsSheet(item: $runner.safariLink) { link in
                CmsSafariSheetView(url: link.url).ignoresSafeArea()
            }
            #endif
    }
}
