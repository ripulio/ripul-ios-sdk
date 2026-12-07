import SwiftUI
import Combine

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
    let target: Target
    var sent: String? = nil
    let status: Status
    var reply: String? = nil
    var caption: String? = nil
    var details: [Detail]? = nil
    var sessions: [SessionItem]? = nil
    /// The output could not be read as this tool's result; show it as it is.
    var unreadResult: Bool? = nil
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onClose: () -> Void
    var onViewSimulator: ((SimulatorTarget, String, String) -> Void)? = nil

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
              ScrollView {
                if let request = store.request {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(request.calls.enumerated().reversed()), id: \.element.id) { index, call in
                            ToolCallDisclosure(call: call, number: index + 1, count: request.calls.count,
                                isExpanded: Binding(
                                    get: { store.expandedCallIds.contains(call.id) },
                                    set: { store.setExpanded($0, callId: call.id) }
                                ), onViewSimulator: request.machineId.flatMap { machineId in
                                    guard let chatId = request.chatId, !machineId.isEmpty, let onViewSimulator else { return nil }
                                    return { target in
                                        onClose()
                                        onViewSimulator(target, machineId, chatId)
                                    }
                                })
                                .id(call.id)
                                .transition(reduceMotion ? .identity : .asymmetric(
                                    insertion: .move(edge: .top).combined(with: .opacity),
                                    removal: .opacity
                                ))
                        }
                    }
                    // Animate membership, not streaming output. A fresh request
                    // starts a new stack so opening a sheet never replays arrivals.
                    .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: request.calls.map(\.id))
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(request.requestId)
                }
              }
              .task(id: store.request.map { "\($0.requestId):\($0.initialExpandedCallId ?? "")" }) {
                  if let callId = store.request?.initialExpandedCallId {
                      proxy.scrollTo(callId, anchor: .top)
                      await Task.yield()
                      proxy.scrollTo(callId, anchor: .top)
                  }
              }
            }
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
            .onReceive(NotificationCenter.default.publisher(for: RipulOpenSessionRequest.notification)) { _ in
                onClose()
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
}

private struct ToolCallDisclosure: View {
    let call: ToolCallDetail
    let number: Int
    let count: Int
    @Binding var isExpanded: Bool
    var onViewSimulator: ((SimulatorTarget) -> Void)? = nil

    var body: some View {
        let summary = NativeToolSummary(call)
        DisclosureGroup(isExpanded: $isExpanded) {
            // Do not build renderers or highlight output for closed calls.
            if isExpanded {
                VStack(alignment: .leading, spacing: 16) {
                    if let onViewSimulator, let targets = call.simulatorTargets {
                        ForEach(Array(targets.enumerated()), id: \.offset) { index, target in
                            Button {
                                onViewSimulator(target)
                            } label: {
                                Label(targets.count == 1 ? "View Simulator" : "View Simulator \(index + 1)", systemImage: "iphone")
                            }
                            .ripulProminentButtonStyle()
                            .accessibilityIdentifier("ToolCallDetails.viewSimulator.\(call.id).\(index)")
                        }
                    }
                    if let task = call.task {
                        ToolTaskActivityView(task: task)
                        if !task.synthetic {
                            DisclosureGroup("Launch details") {
                                NativeToolCallRenderer(call: call, summaryTitle: summary.title)
                                if let error = call.error { detailSection("Launch error", text: error) }
                            }
                            .accessibilityIdentifier("ToolTask.launchDetails")
                        }
                    } else {
                        NativeToolCallRenderer(call: call, summaryTitle: call.commandPresentation == nil ? summary.title : summary.subtitle)
                        if let error = call.error { detailSection("Error", text: error) }
                    }
                    DisclosureGroup("Call information") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(call.toolName).font(.ripul(.subheadline))
                            Text(call.id).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary))
                            if let task = call.task { Text("Task \(task.id)").font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary)) }
                            if call.commandPresentation != nil, let command = call.recordedCommand {
                                NativeToolCodeBlock(text: command, syntax: .shell, identifier: "ToolCallDetails.invocation")
                            }
                            NativeToolCodeBlock(text: call.diagnostics, syntax: .json, identifier: "ToolCallDetails.diagnostics")
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(call.task?.kindTitle ?? "Call \(number) of \(count)")
                        .fontWeight(.semibold)
                        .textCase(.uppercase)
                    if call.timestamp > 0 {
                        Text("·")
                        Text(Date(timeIntervalSince1970: call.timestamp / 1000), format: .dateTime.hour().minute())
                    }
                    Spacer(minLength: 4)
                    if let task = call.task { ToolTaskStatus(status: task.status) } else { statusBadge }
                }
                .font(.ripul(.caption2))
                .foregroundStyle(.ripul(.textSecondary))
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: summary.symbol)
                        .font(.ripulIcon(size: 14, weight: .medium))
                        .foregroundStyle(call.commandPresentation?.color.map { Color(hex: $0) } ?? Color.ripul(.textSecondary))  // theme-exempt: a command's colour is data
                        .frame(width: 30, height: 30)
                        .background(.ripul(.textQuaternary), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(call.task?.title ?? summary.title)
                            .font(.ripul(.subheadline, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(2)
                            .accessibilityIdentifier("ToolCallDetails.summary.\(call.id)")
                        if call.task == nil, let context = call.commandPresentation?.executionContext {
                            Text(context)
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(2)
                                .accessibilityIdentifier("ToolCallDetails.executionContext.\(call.id)")
                        }
                        if let subtitle = call.task == nil ? summary.subtitle : call.task?.variant {
                            Text(subtitle)
                                .font(.ripul(.caption, family: summary.isCode ? .code : nil))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(2)
                                .accessibilityIdentifier("ToolCallDetails.subtitle.\(call.id)")
                        }
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disclosureGroupStyle(ToolCallPanelStyle(callId: call.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ToolCallDetails.call.\(call.id)")
    }

    private var statusBadge: some View {
        let failed = call.statusTitle == "Failed"
        let running = call.statusTitle == "Running"
        let color: Color = failed ? .ripul(.danger) : running ? .ripul(.warning) : call.statusTitle == "Completed" ? .ripul(.success) : .ripul(.textSecondary)
        return Label(call.statusTitle, systemImage: failed ? "exclamationmark.circle.fill" : running ? "clock" : "checkmark.circle")
            .font(.ripul(.caption2, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.08), in: Capsule())
            .fixedSize()
            .accessibilityIdentifier("ToolCallDetails.status")
    }

    private func detailSection(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).ripulText().font(.ripul(.headline))
            Text(text).ripulText()
                .font(.ripul(.callout, family: .code))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("ToolCallDetails.\(title.lowercased())")
        }
    }
}

/// Matches the Files screen's GlassSectionPanel: shared glass surface, 16-point
/// corners/insets and an animated leading chevron, with room for a call summary.
private struct ToolCallPanelStyle: DisclosureGroupStyle {
    let callId: String

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { configuration.isExpanded.toggle() }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.ripulIcon(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    configuration.label
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("ToolCallDetails.toggle.\(callId)")

            if configuration.isExpanded {
                Divider().padding(.horizontal, 16)
                configuration.content
                    .disclosureGroupStyle(.automatic)
                    .padding(16)
            }
        }
        .modifier(GlassPanelBackground())
    }
}
