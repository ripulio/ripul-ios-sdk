import Foundation
#if os(iOS)
import SwiftUI
#endif

/// A project's coordinator (D12 in Projects, Peter, 25 November 2026: "Start Coordinator"): a chat started from the
/// project's card or page to take its brief forward. It reads the briefing and the project's progress, and starts
/// agents for the areas. The card and page name it; a fresh one can be started at any time, and the one before stays a
/// chat of the project.
///
/// Starting one makes a Claude Code chat on the Mac most of the project's chats are on, in the folder most of them work
/// in there (else on the Mac this app runs on, or another of the person's own Macs, in that Mac's folder). The server
/// names it on the project before its first turn, so the briefing ends its first message. It opens with that message in
/// its composer, for the person to read, change and send.
@MainActor
package enum ProjectCoordinator {
    /// Its first message: what a coordinator does. The briefing follows it, from the server.
    static func prompt(for projectName: String) -> String {
        """
        You are the coordinator of the project “\(projectName)”. Its briefing ends this message: the brief, the standing \
        rules and the decisions in force.

        1. Read where it stands: the project tool's progress and chats.
        2. Take the brief forward: start agents for the work with spawn_agent, each with a complete task and its area, \
        and follow their replies.
        3. Keep your rulings with the decision tool, and ask me on a card marked as a decision for strategic decisions \
        and release calls.
        4. Report here, in a few lines, where the project stands and what you started.
        """
    }

    /// The chat's name.
    static func title(for projectName: String) -> String { "\(projectName) coordinator" }

    struct Place: Equatable {
        let machineId: String
        let folder: String?
    }

    /// The person's own Macs that can run a chat now.
    static func macs(_ machines: [RemoteMachine], cache: RipulSessionCache) -> [RemoteMachine] {
        machines.filter { $0.isOnline && !$0.isSharedWithMe && !$0.isBrowserHost && $0.can("cli") && !$0.isDisabled(cache: cache) }
    }

    /// Where it starts: the Mac most of the project's listed chats are on, among `macs`, and the folder most of them
    /// work in there; else the Mac this app runs on, else the first of `macs`, in that Mac's own folder. A tie goes to
    /// the first by name, so the same list always gives the same place.
    static func place(chatIds: [String], sessions: [UnifiedSession], macs: [RemoteMachine]) -> Place? {
        guard !macs.isEmpty else { return nil }
        let wanted = Set(chatIds.map(PendingQuestionStore.canonical))
        let members = sessions.filter { session in
            session.attentionKeys.contains { wanted.contains(PendingQuestionStore.canonical($0)) }
        }
        let usable = Set(macs.map(\.machineId))
        func most(_ counts: [String: Int]) -> String? {
            counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
        var perMac: [String: Int] = [:]
        for session in members {
            if let mac = session.machineId, usable.contains(mac) { perMac[mac, default: 0] += 1 }
        }
        if let mac = most(perMac) {
            var perFolder: [String: Int] = [:]
            for session in members where session.machineId == mac {
                if let folder = session.projectPath, !folder.isEmpty { perFolder[folder, default: 0] += 1 }
            }
            return Place(machineId: mac, folder: most(perFolder))
        }
        return Place(machineId: (macs.first(where: \.isLocalHost) ?? macs[0]).machineId, folder: nil)
    }
}

#if os(iOS)
extension ProjectCoordinator {
    /// Start one for the project and open it. Answers the new chat's id once the project names it, or why it could
    /// not start.
    @available(iOS 26.0, *)
    package static func start(projectId: String, projectName: String, chatIds: [String],
                      source: ProjectChatsSource) async -> Result<String, ProjectRequestError> {
        let bridge = source.bridge
        let macs = macs(await bridge.listMachines(), cache: source.cache)
        guard let place = place(chatIds: chatIds, sessions: source.model.unifiedSessionsUnobserved, macs: macs) else {
            return .failure(ProjectRequestError(message: "None of your Macs is online to run the coordinator. Reconnect one and try again."))
        }
        let macName = macs.first { $0.machineId == place.machineId }?.displayName ?? "your Mac"
        let provider = ProviderConstants.claude.providerKey ?? "claude-cli"
        var made = await bridge.connectToMachineWithProvider(machineId: place.machineId, providerKey: provider,
                                                             workingDirectory: place.folder)
        // A folder the Mac no longer has: the Mac's own folder instead.
        if made.tabId == nil, place.folder != nil {
            bridge.handleConsoleLog("LOG: [project-coordinator] \(place.folder ?? "") refused on \(macName): \(made.error ?? "no reason"); its own folder instead")
            made = await bridge.connectToMachineWithProvider(machineId: place.machineId, providerKey: provider)
        }
        guard let tabId = made.tabId else {
            bridge.handleConsoleLog("LOG: [project-coordinator] could not start on \(macName): \(made.error ?? "no reason")")
            return .failure(ProjectRequestError(message: "The coordinator could not start on \(macName). Check that it is connected, then try again."))
        }
        // The id the server files the chat under, once the list carries it.
        for _ in 0..<20 where !bridge.sessions.contains(where: { $0.id == tabId }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let session = bridge.sessions.first { $0.id == tabId }
        let chatId = session.map(ProjectChatTitles.chatId(of:)) ?? tabId
        let title = title(for: projectName)
        if case .failure(let error) = await PendingQuestionStore.shared.setCoordinator(chatId, title: title, in: projectId) {
            return .failure(error)
        }
        bridge.renameSession(id: tabId, sourceChatId: session?.sourceChatId ?? tabId, displayName: title)
        source.open(tabId, place.machineId)
        await prefill(tabId, with: prompt(for: projectName), bridge: bridge)
        return .success(chatId)
    }

    /// The composer restores a chat's own draft as it becomes the open chat, so the message goes in only once the new
    /// chat is open, as New Chat's does; never into another chat's composer. No event says a new chat has become the
    /// open one, so this looks every 100 ms, for ten seconds at most, after a person's press.
    private static func prefill(_ tabId: String, with text: String, bridge: AgentBridge) async {
        for _ in 0..<100 {
            if let source = bridge.sessions.first(where: { $0.id == tabId })?.sourceChatId, bridge.currentSourceChatId == source {
                // One more beat, so the composer has seen the change of chat first.
                try? await Task.sleep(for: .milliseconds(50))
                bridge.pendingInputText = text
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        bridge.handleConsoleLog("LOG: [project-coordinator] \(tabId.suffix(8)) was not opened in time: its first message is not in the composer")
    }
}

/// The project's coordinator on its card and page (D12): the chat that coordinates it, opened with a tap, with Start a
/// Fresh Coordinator in its menu; or Start Coordinator while it has none. With no `start` (a page without the app's
/// session list), it only names the coordinator.
@available(iOS 26.0, *)
struct ProjectCoordinatorRow: View {
    let coordinatorChatId: String?
    /// The coordinator's name, from this device's list or the server.
    let name: String?
    let starting: Bool
    let start: (() -> Void)?
    /// Nil where the reader cannot open it: a team member it is not shared with (D13).
    let open: ((String) -> Void)?

    var body: some View {
        if starting {
            HStack(spacing: 10) {
                ProgressView()
                Text("Starting the coordinator…")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .uiKitIdentifier("ProjectCoordinator.starting")
        } else if let coordinatorChatId {
            HStack(spacing: 8) {
                if let open {
                    Button { open(coordinatorChatId) } label: { coordinatorLabel }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the coordinator's chat.")
                        .uiKitIdentifier("ProjectCoordinator.open")
                } else {
                    coordinatorLabel
                        .uiKitIdentifier("ProjectCoordinator.name")
                }
                if let start {
                    RipulMenu {
                        Button(action: start) {
                            Label("Start a Fresh Coordinator", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.ripulIcon(.title3))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Coordinator")
                    .uiKitIdentifier("ProjectCoordinator.menu")
                }
            }
        } else if let start {
            Button(action: start) {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.ripulIcon(.title3))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start Coordinator")
                            .font(.ripul(.body))
                        Text("A new chat that takes the brief forward and starts agents for the areas. You read its first message, then send it.")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .uiKitIdentifier("ProjectCoordinator.start")
        }
    }

    private var coordinatorLabel: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.ripulIcon(.title3))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Coordinator")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                Text(name ?? "The coordinator's chat")
                    .font(.ripul(.body))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
#endif
