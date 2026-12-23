import SwiftUI

/// One agent's line under a person's message in a room (the web's `roomDeliveryText.ts`):
/// where it has got to with the message, and the buttons its own chat's composer would
/// show. Anyone in the room may press them (Peter, 18 November 2026).
public struct NativeRoomAgentLine: Equatable, Identifiable {
    public enum Control: String, Equatable, Identifiable {
        case pause, resume, stop
        public var id: String { rawValue }

        var symbol: String {
            switch self {
            case .pause: return "pause.fill"
            case .resume: return "play.fill"
            case .stop: return "stop.fill"
            }
        }

        /// The word for a person: on the button's label and in a choice between agents.
        var verb: String {
            switch self {
            case .pause: return "Pause"
            case .resume: return "Carry on"
            case .stop: return "Stop"
            }
        }
    }

    public let agentKey: String
    public let name: String
    /// queued, working, paused, waiting, stopped, delivered, answered, failed, not-delivered.
    public let state: String
    public let text: String
    public let live: Bool
    public let failed: Bool
    public let controls: [Control]
    public var id: String { agentKey }

    public init?(_ raw: [String: Any]) {
        guard let agentKey = raw["agentKey"] as? String, let text = raw["text"] as? String, !text.isEmpty else { return nil }
        self.agentKey = agentKey
        self.text = text
        name = raw["name"] as? String ?? ""
        state = raw["state"] as? String ?? ""
        live = raw["live"] as? Bool ?? false
        failed = raw["failed"] as? Bool ?? false
        controls = (raw["controls"] as? [String] ?? []).compactMap(Control.init(rawValue:))
    }

    static func parse(_ raw: Any?) -> [NativeRoomAgentLine] {
        (raw as? [[String: Any]] ?? []).compactMap(NativeRoomAgentLine.init)
    }
}

/// What a room's composer shows while an agent has the person's last message (the web's
/// `roomComposer.ts`): the agent's goal or "Waiting on" it, and who Pause, Play and Stop
/// act on. Sent by the page as `agent-framework:room:composer`.
public struct NativeRoomComposerStatus: Equatable {
    public let label: String
    public let agents: [NativeRoomAgentLine]
    public let pause: [String]
    public let resume: [String]
    public let stop: [String]

    /// No agent is working and one is paused: Play and Stop, as in a paused chat.
    public var isPaused: Bool { pause.isEmpty && !resume.isEmpty }

    init?(_ raw: [String: Any]) {
        guard let label = raw["label"] as? String else { return nil }
        let agents = NativeRoomAgentLine.parse(raw["agents"])
        guard !agents.isEmpty else { return nil }
        self.label = label
        self.agents = agents
        pause = raw["pause"] as? [String] ?? []
        resume = raw["resume"] as? [String] ?? []
        stop = raw["stop"] as? [String] ?? []
    }

    /// The agents a button acts on, by name.
    func targets(_ control: NativeRoomAgentLine.Control) -> [NativeRoomAgentLine] {
        let keys: [String]
        switch control {
        case .pause: keys = pause
        case .resume: keys = resume
        case .stop: keys = stop
        }
        return agents.filter { keys.contains($0.agentKey) }
    }
}

/// Each room's composer status, kept per chat as the composer goals are: a change in one
/// room redraws only a composer that reads that room.
@MainActor
@Observable
public final class RipulRoomComposerStore {
    @ObservationIgnored private var byChat: [String: RipulComposerChatEntry<NativeRoomComposerStatus>] = [:]
    @ObservationIgnored private var pendingByChat: [String: NativeRoomComposerStatus?] = [:]
    @ObservationIgnored private let deferredWork: ScrollDeferredWorkQueue?

    init(deferredWork: ScrollDeferredWorkQueue? = nil) {
        self.deferredWork = deferredWork
    }

    private var isHolding: Bool { deferredWork?.isHolding ?? ChatSlideProbe.isHolding }

    private func deferUntilRest(_ key: String, _ work: @escaping () -> Void) {
        if let deferredWork {
            deferredWork.enqueue(key, work)
        } else {
            ChatSlideProbe.afterSlide(key, work)
        }
    }

    private func entry(_ chatId: String) -> RipulComposerChatEntry<NativeRoomComposerStatus> {
        if let entry = byChat[chatId] { return entry }
        let entry = RipulComposerChatEntry<NativeRoomComposerStatus>()
        byChat[chatId] = entry
        return entry
    }

    public func status(for chatId: String?) -> NativeRoomComposerStatus? {
        guard let chatId else { return nil }
        return entry(chatId).value
    }

    func update(chatId: String, status: NativeRoomComposerStatus?) {
        if isHolding {
            pendingByChat.updateValue(status, forKey: chatId)
            deferUntilRest("roomComposer.\(chatId)") { [weak self] in
                self?.flushPending(chatId: chatId)
            }
            return
        }
        pendingByChat.removeValue(forKey: chatId)
        let entry = entry(chatId)
        guard entry.value != status else { return }
        entry.value = status
    }

    private func flushPending(chatId: String) {
        guard let next = pendingByChat.removeValue(forKey: chatId) else { return }
        let entry = entry(chatId)
        guard entry.value != next else { return }
        entry.value = next
    }

    func clear() {
        pendingByChat.removeAll()
        for entry in byChat.values where entry.value != nil { entry.value = nil }
    }
}

/// A choice between a room's agents, for a button that acts on several.
struct RoomControlChoice: Identifiable {
    let id = UUID()
    let control: NativeRoomAgentLine.Control
    let agents: [NativeRoomAgentLine]
}

/// The lines under a person's message in a room, each with its own buttons.
struct NativeRoomAgentLinesView: View {
    let lines: [NativeRoomAgentLine]
    let chatId: String?
    let bridge: AgentBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                NativeRoomAgentLineRow(line: line, chatId: chatId, bridge: bridge)
            }
        }
    }
}

private struct NativeRoomAgentLineRow: View {
    let line: NativeRoomAgentLine
    let chatId: String?
    let bridge: AgentBridge
    @State private var pending: NativeRoomAgentLine.Control?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(line.text)
                    .font(.ripul(.caption))
                    .foregroundStyle(line.failed ? .ripul(.danger) : .ripul(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(line.controls) { control in
                    Button {
                        press(control)
                    } label: {
                        Group {
                            if pending == control {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: control.symbol)
                                    .font(.ripulIcon(size: 10, weight: .bold))
                            }
                        }
                        .foregroundStyle(Self.tint(control))
                        .frame(width: 26, height: 26)
                        .background(Self.tint(control).opacity(0.14), in: Circle())
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(pending != nil || chatId == nil)
                    .accessibilityLabel("\(control.verb) \(line.name)")
                    .accessibilityIdentifier("NativeChat.roomAgentLine.\(control.rawValue)")
                }
            }
            if let problem {
                Text(problem)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.danger))
            }
        }
        .accessibilityIdentifier("NativeChat.roomAgentLine")
    }

    static func tint(_ control: NativeRoomAgentLine.Control) -> Color {
        switch control {
        case .pause: return .ripul(.warning)
        case .resume: return .ripul(.success)
        case .stop: return .ripul(.danger)
        }
    }

    private func press(_ control: NativeRoomAgentLine.Control) {
        guard let chatId, pending == nil else { return }
        pending = control
        problem = nil
        Task {
            let error = await bridge.controlRoomAgent(chatId: chatId, agentKey: line.agentKey, mode: control.rawValue)
            pending = nil
            problem = error
        }
    }
}
