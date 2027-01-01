import SwiftUI
import RipulThemeKit
import RipulAgentCore
import RipulCmsUI

// MARK: - Chat AgentBridge environment hook for interactive chat blocks



// MARK: - Persistent inline terminal state across NativeChatList cell recycling

@MainActor
final class CmsTerminalSessionCache {
    static let shared = CmsTerminalSessionCache()

    private let maxEntries = 24
    private var entries: [String: CmsTerminalSessionState] = [:]
    private var order: [String] = []

    func state(for cacheKey: String, block: CmsChatTerminalBlock) -> CmsTerminalSessionState {
        if let existing = entries[cacheKey] {
            touch(cacheKey)
            return existing
        }
        let created = CmsTerminalSessionState(block: block)
        entries[cacheKey] = created
        order.append(cacheKey)
        trimIfNeeded()
        return created
    }

    private func touch(_ key: String) {
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
    }

    private func trimIfNeeded() {
        while order.count > maxEntries {
            guard let oldestIdleIdx = order.firstIndex(where: { !(entries[$0]?.running ?? false) }) else {
                break
            }
            let evicted = order.remove(at: oldestIdleIdx)
            entries.removeValue(forKey: evicted)?.stopPolling()
        }
    }
}

@MainActor
final class CmsTerminalSessionState: ObservableObject {
    let initialCommand: String
    let initialCwd: String?
    let requestedMachine: String?
    let runLabel: String

    @Published var commandText: String
    @Published var machines: [RemoteMachine] = []
    @Published var selectedMachineId: String = ""
    @Published var loadingMachines: Bool = false
    @Published var sessionId: String?
    @Published var sessionMachineId: String?
    @Published var running: Bool = false
    @Published var submitting: Bool = false
    @Published var awaitingPassword: Bool = false
    @Published var output: String = ""
    @Published var cwd: String?
    @Published var exitCode: Int?
    @Published var durationMs: Int?
    @Published var machineName: String?
    @Published var errorMessage: String?

    private var pollTask: Task<Void, Never>?
    private var hasLoadedMachines = false

    init(block: CmsChatTerminalBlock) {
        self.initialCommand = block.command ?? ""
        self.initialCwd = block.cwd
        self.requestedMachine = block.machine
        self.runLabel = block.runLabel ?? "Run"
        self.commandText = block.command ?? ""
        self.cwd = block.cwd
    }

    static func ownerTerminalMachines(from all: [RemoteMachine]) -> [RemoteMachine] {
        all.filter { !$0.isSharedWithMe && !$0.isBrowserHost && $0.capabilities.contains("cli") }
    }

    static func pickInitialMachineId(
        requested: String?,
        defaultMachineId: String?,
        machines: [RemoteMachine]
    ) -> String {
        guard !machines.isEmpty else { return "" }
        if let requested = requested?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
            let needle = requested.lowercased()
            if let exactId = machines.first(where: { $0.machineId.lowercased() == needle }) {
                return exactId.machineId
            }
            if let exactName = machines.first(where: { $0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle }) {
                return exactName.machineId
            }
            if let partial = machines.first(where: { $0.displayName.lowercased().contains(needle) }) {
                return partial.machineId
            }
        }
        if let defaultMachineId, let matched = machines.first(where: { $0.machineId == defaultMachineId }) {
            return matched.machineId
        }
        return (machines.first(where: \.isOnline) ?? machines[0]).machineId
    }

    func loadMachinesIfNeeded(bridge: AgentBridge?) async {
        guard let bridge else { return }
        if hasLoadedMachines && !machines.isEmpty { return }
        loadingMachines = true
        defer { loadingMachines = false }
        let fetched = await bridge.listMachines()
        let ownerMacs = Self.ownerTerminalMachines(from: fetched)
        machines = ownerMacs
        hasLoadedMachines = true
        if selectedMachineId.isEmpty || !ownerMacs.contains(where: { $0.machineId == selectedMachineId }) {
            let defaultMachineId = Self.currentChatMachineId(bridge: bridge)
            selectedMachineId = Self.pickInitialMachineId(
                requested: requestedMachine,
                defaultMachineId: defaultMachineId,
                machines: ownerMacs
            )
        }
    }

    private static func currentChatMachineId(bridge: AgentBridge) -> String? {
        guard let rawChatId = bridge.currentSourceChatId, !rawChatId.isEmpty else { return nil }
        let canonical = bridge.canonicalHostChatId(for: rawChatId)
        return bridge.sessions.first(where: {
            $0.id == rawChatId
                || $0.sourceChatId == rawChatId
                || $0.hostChatId == rawChatId
                || (canonical != nil && $0.hostChatId == canonical)
        })?.remoteMachineId
    }

    func selectMachine(_ nextId: String, bridge: AgentBridge?) {
        guard nextId != selectedMachineId else { return }
        if let sid = sessionId, let prevMachine = sessionMachineId, let bridge {
            Task { _ = await bridge.executeRemoteAction(machineId: prevMachine, actionId: "terminal:close", params: ["sessionId": sid]) }
        }
        stopPolling()
        selectedMachineId = nextId
        sessionId = nil
        sessionMachineId = nil
        running = false
        awaitingPassword = false
        exitCode = nil
        durationMs = nil
        errorMessage = nil
    }

    func run(bridge: AgentBridge?) async {
        let trimmed = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let bridge, !selectedMachineId.isEmpty, !running, !submitting else { return }
        submitting = true
        errorMessage = nil
        defer { submitting = false }

        let activeSessionId = sessionMachineId == selectedMachineId ? sessionId : nil
        var params: [String: Any] = ["command": trimmed]
        if let activeSessionId {
            params["sessionId"] = activeSessionId
        } else if let initialCwd, !initialCwd.isEmpty {
            params["cwd"] = initialCwd
        }

        let result = await bridge.executeRemoteAction(
            machineId: selectedMachineId,
            actionId: "terminal:run",
            params: params
        )
        if (result["status"] as? String) == "error" {
            applySnapshot(result)
            errorMessage = (result["error"] as? String) ?? "Could not run command on this Mac."
            return
        }
        sessionMachineId = selectedMachineId
        applySnapshot(result)
        if activeSessionId != nil {
            commandText = ""
        }
        if running {
            startPolling(bridge: bridge)
        }
    }

    func sendInput(_ typed: String, isSecret: Bool = false, bridge: AgentBridge?) async {
        guard let bridge, let sid = sessionId, let machineId = sessionMachineId, running else { return }
        submitting = true
        defer { submitting = false }
        var text = typed
        if isSecret, let seal = SecretSealing.seal {
            do { text = try await seal(typed, .init(chatId: "", machineId: machineId)) } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        let result = await bridge.executeRemoteAction(
            machineId: machineId,
            actionId: "terminal:input",
            params: ["sessionId": sid, "text": text]
        )
        if (result["status"] as? String) == "error" {
            errorMessage = (result["error"] as? String) ?? "Could not send input to terminal."
            return
        }
        applySnapshot(result)
        if running {
            startPolling(bridge: bridge)
        } else {
            stopPolling()
        }
    }

    func cancel(bridge: AgentBridge?) async {
        guard let bridge, let sid = sessionId, let machineId = sessionMachineId else { return }
        submitting = true
        defer { submitting = false }
        let result = await bridge.executeRemoteAction(
            machineId: machineId,
            actionId: "terminal:cancel",
            params: ["sessionId": sid]
        )
        applySnapshot(result)
        if !running {
            stopPolling()
        }
    }

    func reset(bridge: AgentBridge?) {
        if let bridge, let sid = sessionId, let machineId = sessionMachineId {
            Task { _ = await bridge.executeRemoteAction(machineId: machineId, actionId: "terminal:close", params: ["sessionId": sid]) }
        }
        stopPolling()
        sessionId = nil
        sessionMachineId = nil
        running = false
        awaitingPassword = false
        output = ""
        exitCode = nil
        durationMs = nil
        errorMessage = nil
        cwd = initialCwd
        commandText = initialCommand
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func startPolling(bridge: AgentBridge) {
        stopPolling()
        guard let sid = sessionId, let machineId = sessionMachineId else { return }
        pollTask = Task { @MainActor [weak self, weak bridge] in
            // perf-ok: polls only while an owner-started terminal command is actively running; zero timers when idle.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, let bridge, self.running else { break }
                let result = await bridge.executeRemoteAction(
                    machineId: machineId,
                    actionId: "terminal:poll",
                    params: ["sessionId": sid]
                )
                guard !Task.isCancelled else { break }
                if (result["status"] as? String) == "error" {
                    self.running = false
                    self.awaitingPassword = false
                    self.errorMessage = (result["error"] as? String) ?? "Lost connection to Mac terminal."
                    break
                }
                if (result["exists"] as? Bool) == false {
                    self.running = false
                    self.awaitingPassword = false
                    self.sessionId = nil
                    break
                }
                self.applySnapshot(result)
                if !self.running { break }
            }
        }
    }

    private func applySnapshot(_ dict: [String: Any]) {
        if let sid = dict["sessionId"] as? String, !sid.isEmpty { sessionId = sid }
        if let host = dict["machineName"] as? String, !host.isEmpty { machineName = host }
        if let nextCwd = dict["cwd"] as? String, !nextCwd.isEmpty { cwd = nextCwd }
        if let text = dict["output"] as? String { output = text }
        let nextRunning = (dict["running"] as? Bool) ?? false
        running = nextRunning
        awaitingPassword = nextRunning && ((dict["awaitingPassword"] as? Bool) ?? false)
        if let code = (dict["exitCode"] as? NSNumber)?.intValue {
            exitCode = code
        } else if nextRunning {
            exitCode = nil
        }
        if let ms = (dict["durationMs"] as? NSNumber)?.intValue {
            durationMs = ms
        } else if nextRunning {
            durationMs = nil
        }
        if let err = dict["error"] as? String, !err.isEmpty {
            errorMessage = err
        } else if (dict["status"] as? String) == "ok" {
            errorMessage = nil
        }
    }

    var selectedMachine: RemoteMachine? {
        machines.first(where: { $0.machineId == selectedMachineId })
    }

    var displayMachineName: String {
        machineName ?? selectedMachine?.displayName ?? requestedMachine ?? "Mac"
    }

    var shortenedCwd: String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        if cwd.hasPrefix("/Users/") {
            let rest = cwd.dropFirst("/Users/".count)
            if let slash = rest.firstIndex(of: "/") {
                return "~" + rest[slash...]
            }
            return "~"
        }
        return cwd
    }

    var formattedDuration: String? {
        guard let durationMs, durationMs >= 0 else { return nil }
        if durationMs < 1000 { return "\(durationMs) ms" }
        return String(format: "%.1f s", Double(durationMs) / 1000.0)
    }
}

// MARK: - Inline `terminal` card for Native Chat (twin of PureTerminalView.tsx)

struct CmsTerminalView: View {
    let block: CmsChatTerminalBlock
    @ObservedObject private var state: CmsTerminalSessionState
    @Environment(\.nativeChatBridge) private var bridge
    @Environment(\.nativeChatInsertPrompt) private var insertPrompt

    @State private var secretText = ""
    @State private var stdinText = ""
    @State private var copiedOutput = false
    @State private var sentToChat = false

    init(block: CmsChatTerminalBlock, cacheKey: String) {
        self.block = block
        _state = ObservedObject(wrappedValue: CmsTerminalSessionCache.shared.state(for: cacheKey, block: block))
    }

    private var canExecute: Bool {
        bridge != nil && !state.selectedMachineId.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            machineAndStatusBar
            commandInputBar

            if !canExecute {
                Text(state.loadingMachines
                     ? "Checking connected Macs…"
                     : "No owner Mac is connected for inline terminal execution right now.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.unavailable")
            }

            if let errorMessage = state.errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.danger))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ripul(.danger).opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.ripul(.danger).opacity(0.30), lineWidth: 1)
                    )
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.error")
            }

            if !state.output.isEmpty || state.running {
                outputViewport
            }

            if state.running && state.awaitingPassword {
                passwordPromptBar
            } else if state.running {
                stdinPromptBar
            }

            if !state.output.isEmpty || state.sessionId != nil {
                footerActions
            }
        }
        .task {
            await state.loadMachinesIfNeeded(bridge: bridge)
        }
    }

    // MARK: - Subviews

    private var machineAndStatusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.ripulIcon(.caption))
                .foregroundStyle(.ripul(.textSecondary))

            if state.machines.count > 1 {
                Menu {
                    ForEach(state.machines) { machine in
                        Button {
                            state.selectMachine(machine.machineId, bridge: bridge)
                        } label: {
                            let suffix = machine.isOnline ? "" : " (offline)"
                            if machine.machineId == state.selectedMachineId {
                                Label("\(machine.displayName)\(suffix)", systemImage: "checkmark")
                            } else {
                                Text("\(machine.displayName)\(suffix)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(state.displayMachineName)
                            .font(.ripul(.caption, weight: .semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.ripulIcon(.caption2))
                    }
                    .foregroundStyle(.ripul(.text))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.ripul(.surfaceSunken), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                }
                .disabled(state.running || state.submitting)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.machinePicker")
            } else {
                Text(state.displayMachineName)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.ripul(.surfaceSunken), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.machineLabel")
            }

            if let shortCwd = state.shortenedCwd {
                Text(shortCwd)
                    .font(.ripul(.caption2, family: .code))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)
            statusBadge
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        if state.awaitingPassword {
            Label("Password", systemImage: "lock.fill")
                .font(.ripul(.caption2, weight: .semibold))
                .foregroundStyle(.ripul(.warning))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.ripul(.warning).opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.ripul(.warning).opacity(0.35), lineWidth: 1))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.status")
        } else if state.running {
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Running")
                    .font(.ripul(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.info))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.ripul(.info).opacity(0.12), in: Capsule())
            .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.status")
        } else if let exitCode = state.exitCode {
            let color: Color = exitCode == 0 ? .ripul(.success) : .ripul(.danger)
            let label = state.formattedDuration.map { "Exit \(exitCode) · \($0)" } ?? "Exit \(exitCode)"
            Text(label)
                .font(.ripul(.caption2, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(color.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(color.opacity(0.30), lineWidth: 1))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.status")
        } else {
            Text("Manual run")
                .font(.ripul(.caption2, weight: .medium))
                .foregroundStyle(.ripul(.textSecondary))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.ripul(.surfaceSunken), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.ripul(.separator), lineWidth: 1))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.status")
        }
    }

    private var commandInputBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("$")
                .font(.ripul(.caption, family: .code))
                .fontWeight(.bold)
                .foregroundStyle(.ripul(.accent))
                .padding(.top, 2)

            TextField(
                state.sessionId == nil ? "Enter a command…" : "Follow-up command…",
                text: $state.commandText,
                axis: .vertical
            )
            .font(.ripul(.caption, family: .code))
            .foregroundStyle(.ripul(.text))
            .lineLimit(1...5)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .disabled(!canExecute || state.running || state.submitting)
            .onSubmit {
                Task { await state.run(bridge: bridge) }
            }
            .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.commandInput")

            if state.running {
                Button {
                    Task { await state.cancel(bridge: bridge) }
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.ripul(.caption, weight: .semibold))
                }
                .tint(.ripul(.danger))
                .ripulProminentButtonStyle()
                .controlSize(.small)
                .disabled(state.submitting)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.stopButton")
            } else {
                Button {
                    Task { await state.run(bridge: bridge) }
                } label: {
                    Label(state.sessionId == nil ? state.runLabel : "Run", systemImage: "play.fill")
                        .font(.ripul(.caption, weight: .semibold))
                }
                .ripulProminentButtonStyle()
                .controlSize(.small)
                .disabled(!canExecute || state.submitting || state.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.runButton")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private var outputViewport: some View {
        ScrollView([.vertical, .horizontal], showsIndicators: true) {
            Text(state.output.isEmpty ? "Starting shell…" : state.output)
                .font(.ripul(.caption2, family: .code))
                .foregroundStyle(.ripul(.text))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.output")
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 240, alignment: .topLeading)
        .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.ripul(.separator), lineWidth: 1)
        )
    }

    private var passwordPromptBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.ripulIcon(.caption))
                    .foregroundStyle(.ripul(.warning))
                Text("Password for \(state.displayMachineName)’s terminal. It isn’t saved or shown in the chat.")
                    .font(.ripul(.caption, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                    .fixedSize(horizontal: false, vertical: true)
            }

            SecretSealingNote(.init(chatId: "", machineId: state.sessionMachineId))

            HStack(spacing: 8) {
                SecureField("Mac password", text: $secretText)
                    .font(.ripul(.caption, family: .code))
                    .foregroundStyle(.ripul(.text))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.ripul(.warning).opacity(0.45), lineWidth: 1)
                    )
                    .onSubmit { submitSecret() }
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.passwordInput")
                    .ripulPrivateInput()

                Button("Send") {
                    submitSecret()
                }
                .font(.ripul(.caption, weight: .semibold))
                .tint(.ripul(.warning))
                .ripulProminentButtonStyle()
                .controlSize(.small)
                .disabled(state.submitting)
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.passwordSubmit")
            }
        }
        .padding(10)
        .background(Color.ripul(.warning).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.ripul(.warning).opacity(0.38), lineWidth: 1)
        )
        .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.passwordBar")
    }

    private var stdinPromptBar: some View {
        HStack(spacing: 8) {
            TextField("Send input to running command…", text: $stdinText)
                .font(.ripul(.caption, family: .code))
                .foregroundStyle(.ripul(.text))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.ripul(.separator), lineWidth: 1)
                )
                .onSubmit { submitStdin() }
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.stdinInput")

            Button("Send") {
                submitStdin()
            }
            .font(.ripul(.caption, weight: .semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.submitting)
            .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.stdinSubmit")
        }
    }

    private var footerActions: some View {
        HStack(spacing: 12) {
            if !state.output.isEmpty {
                Button {
                    NativeMarkdownClipboard.copy(state.output)
                    copiedOutput = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1400))
                        copiedOutput = false
                    }
                } label: {
                    Label(copiedOutput ? "Copied" : "Copy output", systemImage: copiedOutput ? "checkmark" : "doc.on.doc")
                        .font(.ripul(.caption, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.copyOutput")
            }

            if !state.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let insertPrompt {
                Button {
                    let exitNote = state.exitCode.map { " (exit \($0))" } ?? ""
                    let payload = "Terminal output from \(state.displayMachineName)\(exitNote):\n```text\n\(state.output.trimmingCharacters(in: .whitespacesAndNewlines))\n```"
                    insertPrompt(payload)
                    sentToChat = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1400))
                        sentToChat = false
                    }
                } label: {
                    Label(sentToChat ? "Added to chat" : "Send output to chat", systemImage: sentToChat ? "checkmark" : "arrow.turn.down.right")
                        .font(.ripul(.caption, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.ripul(.accent))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.sendToChat")
            }

            Spacer(minLength: 4)

            if state.sessionId != nil && !state.running {
                Button {
                    state.reset(bridge: bridge)
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.ripul(.caption, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.ripul(.textSecondary))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.terminal.resetButton")
            }
        }
    }

    private func submitSecret() {
        let payload = secretText
        secretText = ""
        Task { await state.sendInput(payload, isSecret: true, bridge: bridge) }
    }

    private func submitStdin() {
        let payload = stdinText
        stdinText = ""
        Task { await state.sendInput(payload, bridge: bridge) }
    }
}
