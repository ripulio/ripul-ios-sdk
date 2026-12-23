import SwiftUI
import Combine
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Read-only call data projected by the same web pipeline that owns the lozenge.
struct ToolCallDetail: Decodable, Identifiable, Equatable {
    let id: String
    let toolName: String
    let status: String
    let timestamp: Double
    let arguments: String
    let result: String?
    let error: String?
    let diagnostics: String
    let rendererName: String?
    let renderArguments: CmsJSON?
    let commandPresentation: ShellToolPresentation?
    var agentComms: AgentCommsPresentation? = nil
    var simulatorTargets: [SimulatorTarget]? = nil
    var task: ToolTaskActivity? = nil

    var statusTitle: String {
        switch status {
        case "success", "complete", "completed": return "Completed"
        case "error", "failed": return "Failed"
        case "pending", "running", "streaming": return "Running"
        default: return status.prefix(1).uppercased() + status.dropFirst()
        }
    }

    var resultText: String {
        result ?? (statusTitle == "Running" ? "Waiting for result…" : "No result was recorded.")
    }

    var recordedCommand: String? {
        let args = ToolValue.parse(arguments).objectValue ?? [:]
        return ["command", "cmd", "CommandLine"].compactMap { args[$0]?.displayString }.first
    }
}

/// Executable identity and readable source supplied by the shared web parser.
struct ShellToolPresentation: Decodable, Equatable {
    let label: String
    var executionContext: String? = nil
    let symbol: String
    let color: String?
    let command: String
    let commandBreakLines: [Int]?
    let commandPipeLines: [Int]?
    let summary: String
    let source: String?
    let language: String?
}

/// A message to, start of, wait on or archive of another agent, or a list/search/presentation
/// of sessions, worked out by the shared web presentation: who, what was sent, where it stands,
/// the reply, and any session items. Ids, handles and settings arrive as `details`, to be kept off the face.
struct AgentCommsPresentation: Codable, Equatable {
    struct Target: Codable, Equatable {
        let name: String
        /// A model id; `ModelIdentity` gives its glyph, colour and label.
        var model: String? = nil
        var harness: String? = nil
        var machine: String? = nil
    }
    struct Status: Codable, Equatable {
        let text: String
        /// `pending`, `ok` or `error`.
        let tone: String
    }
    struct Detail: Codable, Equatable {
        let label: String
        let value: String
    }
    struct Snippet: Codable, Equatable {
        var line: Int? = nil
        var role: String? = nil
        var at: String? = nil
        let text: String
    }
    struct SessionItem: Codable, Equatable, Identifiable {
        let chatId: String
        var agentId: String? = nil
        var sessionId: String? = nil
        var title: String? = nil
        var harness: String? = nil
        var model: String? = nil
        var machine: String? = nil
        var machineId: String? = nil
        var cwd: String? = nil
        var gitBranch: String? = nil
        var status: String? = nil
        var lastActive: String? = nil
        var archived: Bool? = nil
        var reference: String? = nil
        var note: String? = nil
        var currentTask: String? = nil
        var lastReply: String? = nil
        var snippets: [Snippet]? = nil

        var id: String { agentId ?? sessionId ?? chatId }
    }
    var kind: String? = nil
    var title: String? = nil
    let verb: String
    var target: Target
    var sent: String? = nil
    let status: Status
    var reply: String? = nil
    var caption: String? = nil
    var details: [Detail]? = nil
    var sessions: [SessionItem]? = nil
    /// The output could not be read as this tool's result; show it as it is.
    var unreadResult: Bool? = nil

    var targetAgentId: String? {
        details?.first(where: { $0.label == "Agent ID" })?.value
    }

    enum RowVisualState: Equatable {
        /// Tool call failed (`tone == "error"`).
        case error
        /// Active work in progress (call still executing, or awaiting an expected reply).
        case spinning
        /// Warning/pending notice where no reply will ever arrive to clear it (e.g. `notSteered`).
        case waitingNotice
        /// Finished/settled (`tone == "ok"`, or a one-way delivered note).
        case settled
    }

    /// Resolves how an inline agent-comms row renders its leading badge and status colour.
    /// Guards against infinite spinners on one-way messages ("Delivered. No reply needed.")
    /// and settled no-reply notices (such as `notSteered`) even when reading cached snapshots.
    func rowVisualState(callStatus: String?) -> RowVisualState {
        if status.tone == "error" { return .error }
        if status.tone != "pending" { return .settled }
        if status.text == "Delivered. No reply needed." { return .settled }
        let normalizedStatus = callStatus?.lowercased()
        let callIsLive = normalizedStatus == nil || normalizedStatus == "pending" || normalizedStatus == "running" || normalizedStatus == "streaming"
        let replyNotExpected = details?.contains(where: { $0.label == "Reply" && $0.value == "Not expected" }) == true
        if !callIsLive && replyNotExpected {
            return .waitingNotice
        }
        return .spinning
    }
}

struct ToolCallDetailsRequest: Decodable, Equatable {
    let requestId: String
    let title: String
    let calls: [ToolCallDetail]
    let initialCallId: String?
    var chatId: String? = nil
    var machineId: String? = nil

    var initialExpandedCallId: String? {
        calls.first(where: { $0.id == initialCallId })?.id ?? calls.last?.id
    }
}

/// A leaf store: streaming result updates redraw the sheet, not AgentView's WKWebView.
@MainActor
public final class ToolCallDetailsStore: ObservableObject {
    @Published private(set) var request: ToolCallDetailsRequest?
    @Published private(set) var expandedCallIds: Set<String> = []

    func setExpanded(_ expanded: Bool, callId: String) {
        guard request?.calls.contains(where: { $0.id == callId }) == true else { return }
        if expanded { expandedCallIds.insert(callId) }
        else { expandedCallIds.remove(callId) }
    }

    func receive(_ message: [String: Any], opening: Bool) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let next = try? JSONDecoder().decode(ToolCallDetailsRequest.self, from: data) else { return }
        apply(next, opening: opening)
    }

    func apply(_ next: ToolCallDetailsRequest, opening: Bool) {
        guard !next.requestId.isEmpty, !next.calls.isEmpty,
              Set(next.calls.map(\.id)).count == next.calls.count else { return }
        // Late updates after dismissal must never reopen the sheet, and another
        // chat's old updates must never replace the currently inspected call.
        guard opening || request?.requestId == next.requestId else { return }
        if request?.requestId != next.requestId
            || (opening && (request?.initialCallId != next.initialCallId
                || request?.initialExpandedCallId != next.initialExpandedCallId)) {
            expandedCallIds = [next.initialExpandedCallId!]
        } else {
            // Results and new calls preserve every disclosure choice, including
            // deliberately closing all calls. New iterations start collapsed.
            let retained = expandedCallIds.intersection(next.calls.map(\.id))
            if retained != expandedCallIds { expandedCallIds = retained }
        }
        if request != next { request = next }
    }

    @discardableResult
    func close(requestId: String? = nil) -> String? {
        guard let current = request, requestId == nil || requestId == current.requestId else { return nil }
        request = nil
        expandedCallIds = []
        return current.requestId
    }
}

struct ToolCallDetailsPresenter: ViewModifier {
    @ObservedObject var store: ToolCallDetailsStore
    let onDismiss: (String) -> Void
    var onViewSimulator: ((SimulatorTarget, String, String) -> Void)? = nil

    private func close() {
        if let id = store.close() { onDismiss(id) }
    }

    func body(content: Content) -> some View {
        content.ripulSheet(isPresented: Binding(get: { store.request != nil }, set: { if !$0 { close() } })) {
            ToolCallDetailsSheet(store: store, onClose: close, onViewSimulator: onViewSimulator)
        }
    }
}

struct ToolCallDetailsSheet: View {
    @ObservedObject var store: ToolCallDetailsStore
    @ObservedObject private var cmsConfig = RipulFirstPartyCms.shared
    @Environment(\.ripulSessionListModel) private var listModel
    @Environment(\.openURL) private var openURL
    let onClose: () -> Void
    var onViewSimulator: ((SimulatorTarget, String, String) -> Void)? = nil

    @State private var cmsState = ToolCallDetailsCmsState()
    @State private var hostDataRevision: Int = 0
    @State private var zoomedImage: ZoomedToolImage? = nil
    @State private var copyClearTasks: [String: Task<Void, Never>] = [:]

    private struct ZoomedToolImage: Identifiable {
        let id = UUID()
        let src: String
        let title: String
    }

    private var hasSimulatorAction: Bool {
        guard let request = store.request,
              let machineId = request.machineId, !machineId.isEmpty,
              request.chatId != nil,
              onViewSimulator != nil else { return false }
        return true
    }

    private var effectiveState: ToolCallDetailsCmsState {
        var copy = cmsState
        copy.expandedCallIds = store.expandedCallIds
        copy.savedSecureConnectionIds.formUnion(NativeChatRowStateRegistry.savedSecureConnectionIds)
        return copy
    }

    private func resolveAgentComms(_ call: ToolCallDetail) -> ToolCallDetail {
        guard let comms = call.agentComms else { return call }
        let resolved = NativeChatSessionListResolver.resolvedPresentation(
            for: comms,
            fallbackAgentId: call.renderArguments?.objectValue?.string("agentId"),
            listModel: listModel,
            bridge: nil
        )
        guard resolved != comms else { return call }
        var copy = call
        copy.agentComms = resolved
        return copy
    }

    private var currentHostData: [String: [[String: CmsJSON]]] {
        guard let request = store.request else { return [ToolCallDetailsCmsHostDataBuilder.rowsQuerySlug: []] }
        return ToolCallDetailsCmsHostDataBuilder.build(
            request: request,
            state: effectiveState,
            hasSimulatorAction: hasSimulatorAction,
            resolveAgentComms: resolveAgentComms
        )
    }

    private var initialScrollTarget: CmsRuntime.ScrollToRowRequest? {
        guard let request = store.request,
              let callId = request.initialExpandedCallId,
              callId != request.calls.last?.id else { return nil }
        return CmsRuntime.ScrollToRowRequest(
            rowId: "\(callId):header",
            token: "\(request.requestId):\(callId)"
        )
    }

    var body: some View {
        NavigationStack {
            CmsPageView(
                cmsId: RipulFirstPartyCms.ripulAppCmsId,
                pageSlug: ToolCallDetailsCmsPage.pageSlug,
                clientConfig: cmsConfig.clientConfig(),
                visitorSiteKey: cmsConfig.siteKey,
                edgeSwipeEnabled: false,
                themeSource: .host,
                authReady: true,
                hostData: currentHostData,
                hostDataRevision: hostDataRevision,
                hostActionHandler: handleHostAction,
                showsDesignTools: false,
                managesNavigationTitle: false,
                hidesTopEdgeEffect: false,
                ignoresTopSafeArea: false,
                bundledSnapshot: cmsConfig.bundledSnapshotData,
                fallbackPage: ToolCallDetailsCmsPage.fallbackPage,
                scrollToRow: initialScrollTarget
            )
            #if os(iOS)
            .background(Color.ripul(.surfaceSunken))
            #else
            .background(Color(nsColor: .windowBackgroundColor))
            #endif
            .navigationTitle(store.request?.title ?? "Tool details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onClose).accessibilityIdentifier("ToolCallDetails.done")
                }
            }
            .onChange(of: store.request) { _, _ in
                hostDataRevision &+= 1
            }
            .onChange(of: store.expandedCallIds) { _, _ in
                hostDataRevision &+= 1
            }
            .onChange(of: cmsState) { _, _ in
                hostDataRevision &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: RipulOpenSessionRequest.notification)) { _ in
                onClose()
            }
            .onReceive(NotificationCenter.default.publisher(for: RipulSecureConnection.didSave)) { note in // perf-ok: discrete NotificationCenter event when user saves a credential
                if let connId = note.object as? String, !connId.isEmpty {
                    cmsState.savedSecureConnectionIds.insert(connId)
                    hostDataRevision &+= 1
                }
            }
            .onDisappear {
                for task in copyClearTasks.values { task.cancel() }
                copyClearTasks.removeAll()
            }
            .ripulSheet(item: $zoomedImage) { item in
                NavigationStack {
                    ScrollView([.horizontal, .vertical]) {
                        ToolCallZoomedImageView(source: item.src)
                            .padding()
                    }
                    .navigationTitle(item.title)
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { zoomedImage = nil }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("ToolCallDetails.sheet")
        #if os(iOS)
        .ripulSheet(.page, detents: [.large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 520, idealWidth: 720, minHeight: 420, idealHeight: 650)
        #endif
    }

    @MainActor
    private func handleHostAction(_ name: String, _ params: [String: CmsJSON]) {
        if name == "toolCalls.action" {
            guard let inner = params.string("action"), !inner.isEmpty, inner != "toolCalls.action" else { return }
            handleHostAction(inner, params)
            return
        }
        let callId = params.string("callId") ?? ""
        switch name {
        case "toolCalls.toggle":
            guard !callId.isEmpty else { return }
            store.setExpanded(!store.expandedCallIds.contains(callId), callId: callId)
            hostDataRevision &+= 1

        case "toolCalls.toggleSub":
            guard let key = params.string("key"), !key.isEmpty else { return }
            if cmsState.expandedSubKeys.contains(key) {
                cmsState.expandedSubKeys.remove(key)
            } else {
                cmsState.expandedSubKeys.insert(key)
            }
            hostDataRevision &+= 1

        case "toolCalls.setSearch":
            guard !callId.isEmpty else { return }
            cmsState.searchQueries[callId] = params.string("query") ?? ""
            hostDataRevision &+= 1

        case "toolCalls.setFilter":
            guard !callId.isEmpty else { return }
            cmsState.activeFilters[callId] = params.string("filter") ?? ""
            hostDataRevision &+= 1

        case "toolCalls.setOrder":
            guard !callId.isEmpty else { return }
            let newest = params.string("newestFirst") != "false"
            cmsState.newestFirst[callId] = newest
            hostDataRevision &+= 1

        case "toolCalls.resetFilter":
            guard !callId.isEmpty else { return }
            cmsState.searchQueries[callId] = ""
            cmsState.activeFilters[callId] = ""
            hostDataRevision &+= 1

        case "toolCalls.showMore":
            guard let key = params.string("key"), !key.isEmpty,
                  let nextVal = Int(params.string("value") ?? ""), nextVal > 0 else { return }
            cmsState.visibleLimits[key] = nextVal
            hostDataRevision &+= 1

        case "toolCalls.copy":
            guard !callId.isEmpty,
                  let call = store.request?.calls.first(where: { $0.id == callId }) else { return }
            let key = params.string("key") ?? ""
            guard let text = ToolCallDetailsCmsHostDataBuilder.copyText(for: call, key: key, state: effectiveState) else { return }
            #if os(iOS)
            UIPasteboard.general.string = text
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #endif
            let copiedKey = "\(callId):\(key)"
            cmsState.copiedKeys.insert(copiedKey)
            hostDataRevision &+= 1
            copyClearTasks[copiedKey]?.cancel()
            copyClearTasks[copiedKey] = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                cmsState.copiedKeys.remove(copiedKey)
                hostDataRevision &+= 1
            }

        case "toolCalls.viewSimulator":
            guard let request = store.request,
                  let machineId = request.machineId, !machineId.isEmpty,
                  let chatId = request.chatId,
                  let onViewSimulator,
                  let call = request.calls.first(where: { $0.id == callId }),
                  let targets = call.simulatorTargets else { return }
            let idx = Int(params.string("target") ?? "0") ?? 0
            guard targets.indices.contains(idx) else { return }
            let target = targets[idx]
            onClose()
            onViewSimulator(target, machineId, chatId)

        case "toolCalls.openSecureConnection":
            guard let raw = params.string("url"), let url = URL(string: raw) else { return }
            if !RipulSecureConnection.open(url) { openURL(url) }

        case "toolCalls.zoomImage":
            guard let src = params.string("src"), !src.isEmpty else { return }
            zoomedImage = ZoomedToolImage(src: src, title: params.string("title") ?? "Image")

        case "toolCalls.openUrl":
            guard let raw = params.string("url"), let url = URL(string: raw),
                  ["http", "https"].contains(url.scheme?.lowercased()) else { return }
            openURL(url)

        case "toolCalls.itemAction":
            let act = params.string("action") ?? ""
            if act == "openChat", let chatId = params.string("chatId"), !chatId.isEmpty {
                RipulOpenSessionRequest.open(sessionId: chatId)
            } else if act == "openUrl", let raw = params.string("url"), let url = URL(string: raw),
                      ["http", "https"].contains(url.scheme?.lowercased()) {
                openURL(url)
            }

        default:
            break
        }
    }
}

private struct ToolCallZoomedImageView: View {
    let source: String

    var body: some View {
        if source.hasPrefix("data:"), let encoded = source.components(separatedBy: ",").last, let data = Data(base64Encoded: encoded) {
            #if os(iOS)
            if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFit() }
            else { Text("Image preview unavailable") }
            #else
            if let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit() }
            else { Text("Image preview unavailable") }
            #endif
        } else if let url = URL(string: source), ["https", "http"].contains(url.scheme?.lowercased()) {
            AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { ProgressView() }
        } else {
            Text("Image preview unavailable")
        }
    }
}
