import SwiftUI

// MARK: - Connection diagnosis (friendly summary + expandable runtime details)
//
// Replaces the bare "Connection Failed: <raw error>" alert. The raw error string
// the app already produces is classified into a friendly one-line summary + an
// actionable hint; the raw error (plus the live connect-phase trace from
// window.__ripulConnectPhase) is preserved verbatim in an expandable "Technical
// details" section the end user can copy and send to us. No call sites change —
// presenters just swap `.alert(...)` for `.connectionDiagnosis($error, bridge:)`.

/// What a failure sheet is about: the action that failed and the chat it
/// failed on. Without it every failure read as a connection failure — on
/// 2026-10-01 an archive the host refused was headlined "Couldn't connect",
/// and was reported as a phone that could not reach its Mac.
public struct ConnectionDiagnosisSubject: Equatable {
    public enum Action: String {
        case open, archive, delete, move

        /// The headline for a failure no classified code explains.
        var failureSummary: String {
            switch self {
            case .open: return "Couldn’t open this chat"
            case .archive: return "Couldn’t archive this chat"
            case .delete: return "Couldn’t delete this chat"
            case .move: return "Couldn’t move this chat"
            }
        }

        var failureHint: String {
            switch self {
            case .move:
                return "It’s still on its original machine. The reason is below. Try again; if it keeps failing, copy the report and send it to us."
            default:
                return "It’s still in your list. The reason is below. Try again; if it keeps failing, copy the report and send it to us."
            }
        }
    }

    public let action: Action
    public let chatId: String?
    /// The error this subject belongs to. A model keeps one subject beside one
    /// error string, and other paths set the string alone; matching it keeps a
    /// stale subject from relabelling a later, different failure.
    public let rawError: String
    /// When the action failed. The sheet collects its diagnostics only when
    /// Details is tapped, which can be long after: on 2026-12-14 a report taken
    /// 19 minutes later read as the state at the failure.
    public let failedAt: Date

    public init(action: Action, chatId: String?, rawError: String, failedAt: Date = Date()) {
        self.action = action
        self.chatId = chatId
        self.rawError = rawError
        self.failedAt = failedAt
    }

    /// The subject when it belongs to `error`, else nil.
    public func matching(_ error: String?) -> ConnectionDiagnosisSubject? {
        error == rawError ? self : nil
    }
}

/// Friendly classification of a raw connection/new-session error. Pure data — no
/// availability gate — so it can be computed anywhere.
public struct ConnectionDiagnosis {
    public let summary: String
    public let hint: String?
    public let details: String

    /// The report's line for when the action failed, in this device's time like
    /// its log lines, and how long before the report's diagnostics that was.
    public static func failureTimeLine(failedAt: Date, reportedAt: Date?, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm:ss"
        let line = "Failed at: \(formatter.string(from: failedAt))"
        guard let reportedAt else { return line }
        let seconds = max(0, Int(reportedAt.timeIntervalSince(failedAt)))
        let gap: String
        switch seconds {
        case ..<60: gap = "\(seconds) s"
        case ..<3600: gap = "\(seconds / 60) min"
        default: gap = "\(seconds / 3600) h \(seconds % 3600 / 60) min"
        }
        return "\(line) (\(gap) before this report)"
    }

    /// Map a raw error (+ optional live connect-phase trace) into a friendly
    /// summary/hint while preserving the raw text in `details`.
    public static func classify(rawError: String?, phase: String?, action: ConnectionDiagnosisSubject.Action? = nil) -> ConnectionDiagnosis {
        let raw = (rawError?.isEmpty == false) ? rawError! : "Unknown error"
        let lower = raw.lowercased()
        var lines: [String] = []
        if let action { lines.append("Action: \(action.rawValue)") }
        if let phase, !phase.isEmpty { lines.append("Last connect phase: \(phase)") }
        lines.append("Reason: \(raw)")
        let details = lines.joined(separator: "\n")

        func d(_ summary: String, _ hint: String) -> ConnectionDiagnosis {
            ConnectionDiagnosis(summary: summary, hint: hint, details: details)
        }

        // Classified codes from AgentBridge.classifyJsCallFailure and the web
        // callables' errorCode field are a STABLE PREFIX on the raw string, and
        // the raw text they wrap routinely contains keywords belonging to a
        // DIFFERENT case — "not-ready: … (was: …unsupported type)" is the common
        // one. Substring-sniffing that string picked the wrong case and told the
        // user the app had reloaded itself when the code path had deliberately
        // NOT reloaded it. So: match prefixes first and return; only genuinely
        // unclassified errors reach the keyword sniffs further down.
        func code(_ prefix: String) -> Bool { lower.hasPrefix(prefix + ":") }

        if code("session-restore-timeout") {
            return d("This chat didn't finish restoring",
                     "Try opening it again. If it keeps failing, restart Ripul and try again.")
        }
        if code("session-open-incomplete") {
            return d("This chat couldn't be loaded",
                     "Try opening it again. Make sure Ripul is open and awake on the host machine.")
        }
        if code("session-not-found") {
            return d("This chat is no longer on its host",
                     "It may have been deleted or archived. Refresh the list to see the available chats.")
        }
        if code("invited-chat-closed") {
            return d("This invited chat isn't open on this device any more",
                     "Open it again from Invites.")
        }
        if code("machine-unavailable") {
            return d("This chat's machine isn't connected",
                     "Make sure Ripul is open and awake on that machine, then try again.")
        }
        if code("web-context-dead") {
            return d("The app stopped responding and reloaded itself",
                     "Wait a few seconds for it to come back, then try again. If this keeps happening, copy the details below and send them to us.")
        }
        if code("web-crashed") {
            return d("The app hit an internal error and reloaded itself",
                     "Wait a few seconds, then try again. The crash details below tell us exactly what broke — please send them to us.")
        }
        if code("callables-absent") {
            return d("The app loaded without its connection bridge",
                     "It's been reloaded automatically — try again in a few seconds. This one is a bug on our side: please copy the details below and send them to us.")
        }
        if code("not-ready") {
            return d("Ripul is still starting up",
                     "Give it a moment, then try again.")
        }
        if code("no-web-view") {
            return d("The app view isn't ready yet",
                     "Give it a moment, then try again. If it persists, restart Ripul.")
        }
        if code("machine-offline") {
            return d("That machine looks offline",
                     "Its Ripul app hasn't checked in recently. Make sure Ripul is open and awake on it (and the machine isn't asleep), then try again.")
        }

        // Archive, delete and move reached a machine that refused them; the
        // keyword sniffs below describe connect failures and would misname it.
        if let action, action != .open {
            return d(action.failureSummary, action.failureHint)
        }

        // Unclassified — fall back to keyword sniffing on the raw text.
        if lower.contains("machine-offline") {
            return d("That machine looks offline",
                     "Its Ripul app hasn't checked in recently. Make sure Ripul is open and awake on it (and the machine isn't asleep), then try again.")
        }
        if lower.contains("timed out") || lower.contains("timeout") || lower.contains("didn't come back") || lower.contains("unresponsive") {
            return d("Couldn’t reach the machine in time",
                     "It usually IS online — this is most often a stale link after the app was in the background. Try again; it normally connects on the second attempt. If it keeps failing, expand the details and send them to us.")
        }
        if lower.contains("offline") {
            return d("That machine looks offline",
                     "Make sure Ripul is open and awake on it, then try again.")
        }
        if lower.contains("not found") {
            return d("That machine isn’t in your list",
                     "Pull to refresh your machines, or check it’s signed in to the same account.")
        }
        if lower.contains("not ready") || lower.contains("bridge") || lower.contains("starting") {
            return d("Ripul is still starting up",
                     "Give it a moment, then try again.")
        }
        // Last resort: a bare WKError#5 that never went through classifyJsCallFailure.
        if lower.contains("unsupported type") {
            return d("The app stopped responding",
                     "Wait a few seconds, then try again. If this keeps happening, copy the details below and send them to us.")
        }
        return d(action?.failureSummary ?? "Couldn’t connect",
                 "Try again. If it keeps happening, expand the details below and send them to us.")
    }
}

/// A compact, friendly sheet: summary headline + actionable hint + a structured
/// breakdown of the client diagnostics snapshot (stall point, machine presence,
/// transport health), with the raw error and raw JSON still one tap from the
/// clipboard.
@available(iOS 17.0, macOS 14.0, *)
public struct ConnectionDiagnosisSheet: View {
    let rawError: String
    var subject: ConnectionDiagnosisSubject?
    var bridge: AgentBridge?
    var onClose: () -> Void

    @State private var showDetails = false
    @State private var livePhase: String?
    @State private var webDiagnostics: String?
    /// When the diagnostics below were collected: when Details was tapped.
    @State private var reportedAt: Date?
    @State private var chatLogLines: [String] = []
    @State private var report: ConnectionDiagnosticsReport?
    @State private var diagnosticsLoaded = false
    @State private var copied: CopyTarget?
    #if os(iOS)
    @State private var detent: PresentationDetent = .medium
    #endif

    private enum CopyTarget: Equatable { case report, json }

    public init(rawError: String, subject: ConnectionDiagnosisSubject? = nil, bridge: AgentBridge? = nil, onClose: @escaping () -> Void) {
        self.rawError = rawError
        self.subject = subject?.matching(rawError)
        self.bridge = bridge
        self.onClose = onClose
    }

    private var diagnosis: ConnectionDiagnosis {
        ConnectionDiagnosis.classify(rawError: rawError, phase: livePhase, action: subject?.action)
    }

    /// Technical details + the one-shot client diagnostics snapshot (build,
    /// crash state, machine last-seen, transport states) so a copied report
    /// contains the actual client state, not just the error string.
    private var fullDetails: String {
        var text = diagnosis.details
        if let failedAt = subject?.failedAt {
            text += "\n" + ConnectionDiagnosis.failureTimeLine(failedAt: failedAt, reportedAt: reportedAt)
        }
        if let chatId = subject?.chatId { text += "\nChat: \(chatId)" }
        if !chatLogLines.isEmpty {
            text += "\n\nRecent log lines for this chat:\n" + chatLogLines.joined(separator: "\n")
        }
        if let webDiagnostics {
            text += "\n\nClient diagnostics:\n\(webDiagnostics)"
        }
        return text
    }

    /// A connect failure keeps the no-signal symbol; an action the machine
    /// refused is not a connection problem.
    private var headlineSymbol: String {
        if let action = subject?.action, action != .open { return "exclamationmark.triangle" }
        return "antenna.radiowaves.left.and.right.slash"
    }

    /// What the "Copy JSON" button puts on the clipboard: the diagnostics
    /// payload pretty-printed when it parsed, verbatim when it didn't.
    private var diagnosticsJSON: String? {
        report?.rawJSON ?? webDiagnostics
    }

    public var body: some View {
        let diag = diagnosis
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: headlineSymbol)
                            .font(.ripulIcon(.title2))
                            .foregroundStyle(.ripul(.warning))
                        Text(diag.summary).ripulText()
                            .font(.ripul(.headline))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let hint = diag.hint {
                        Text(hint)
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let report {
                        ConnectionDiagnosticsView(report: report)
                    } else if !diagnosticsLoaded {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Collecting diagnostics…")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }

                    rawDetailsDisclosure
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }

            Divider()
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button { copy(fullDetails, as: .report) } label: {
                        Label(copied == .report ? "Copied" : "Copy report",
                              systemImage: copied == .report ? "checkmark" : "doc.on.doc")
                            .font(.ripul(.caption))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    if let diagnosticsJSON {
                        Button { copy(diagnosticsJSON, as: .json) } label: {
                            Label(copied == .json ? "Copied" : "Copy JSON",
                                  systemImage: copied == .json ? "checkmark" : "curlybraces")
                                .font(.ripul(.caption))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .ripulEvenButtons()
                Button { onClose() } label: {
                    Text("Close").frame(maxWidth: .infinity)
                }
                .ripulProminentButtonStyle()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        #if os(iOS)
        .ripulSheet(.page, detents: [.medium, .large], selection: $detent)
        // A raw-JSON dump inside a half sheet is a four-line window onto a
        // 5KB payload; opening it is a request for the room to read it.
        .onChange(of: showDetails) { _, expanded in
            if expanded { detent = .large }
        }
        #endif
        // Best-effort: pull the live connect-phase trace so the details name WHERE
        // the connect actually stalled (local IDB vs the relay handshake), plus
        // the full client diagnostics snapshot for the copyable report.
        .task {
            if let p = await bridge?.getConnectPhase() { livePhase = p }
            if let chatId = subject?.chatId, let bridge { chatLogLines = Self.recentLogLines(mentioning: chatId, bridge: bridge) }
            reportedAt = Date()
            webDiagnostics = await bridge?.fetchWebDiagnostics(focusChatId: subject?.chatId, action: subject?.action.rawValue)
            // Parsed once here rather than computed from `body`: re-running
            // JSONSerialization over a multi-KB payload on every disclosure
            // toggle and copy-confirmation tick is pure waste.
            report = webDiagnostics.flatMap { ConnectionDiagnosticsReport.parse(json: $0) }
            diagnosticsLoaded = true
            #if os(iOS)
            // Structured sections need the room; a half sheet crops them to the
            // headline. Only grow once there is actually something to show.
            if report != nil { detent = .large }
            #endif
        }
    }

    /// The verbatim error + raw JSON, demoted below the structured sections but
    /// never dropped — it is what gets pasted into a bug report.
    private var rawDetailsDisclosure: some View {
        DisclosureGroup(isExpanded: $showDetails) {
            Text(fullDetails)
                .font(.ripul(.caption2, family: .code))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        } label: {
            Text("Raw details").font(.ripul(.subheadline, weight: .medium))
        }
    }

    /// The last lines in this device's log that name the chat. Logs cite a
    /// chat by its last 8 characters (`chat=8e0d31c1`) as often as in full.
    private static func recentLogLines(mentioning chatId: String, bridge: AgentBridge, limit: Int = 12) -> [String] {
        let key = String(chatId.suffix(8))
        guard key.count == 8 else { return [] }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return RipulLog.merged(with: bridge.consoleLogs)
            .filter { $0.message.contains(key) }
            .suffix(limit)
            .map { "\(formatter.string(from: $0.timestamp)) \($0.level) \($0.message.prefix(300))" }
    }

    private func copy(_ text: String, as target: CopyTarget) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        withAnimation { copied = target }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { if copied == target { copied = nil } }
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
public extension View {
    /// Present a friendly, expandable connection-failure diagnosis instead of a
    /// bare alert. Drives off the existing `String?` error binding — non-nil shows
    /// the sheet, dismiss clears it.
    /// `subject` names the action and chat the error belongs to, when known.
    func connectionDiagnosis(_ error: Binding<String?>, subject: ConnectionDiagnosisSubject? = nil, bridge: AgentBridge? = nil) -> some View {
        ripulSheet(isPresented: Binding(
            get: { error.wrappedValue != nil },
            set: { if !$0 { error.wrappedValue = nil } }
        )) {
            ConnectionDiagnosisSheet(
                rawError: error.wrappedValue ?? "",
                subject: subject,
                bridge: bridge,
                onClose: { error.wrappedValue = nil }
            )
        }
    }
}
