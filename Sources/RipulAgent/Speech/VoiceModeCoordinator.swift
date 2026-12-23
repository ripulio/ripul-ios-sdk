import Foundation

/// One utterance delivered by an agent calling the `speak` tool.
struct VoiceAgentSpeech: Equatable {
    let text: String
    let answer: Bool
    /// Canonical chat ID of the calling agent, injected by the host bridge
    /// (never supplied by the agent itself). Nil for legacy hosts or local
    /// callers, which are treated as belonging to the active voice chat.
    let callerChatId: String?
    /// Human-readable title of the calling chat, when known.
    let callerTitle: String?

    init(text: String, answer: Bool = false, callerChatId: String? = nil, callerTitle: String? = nil) {
        self.text = text
        self.answer = answer
        self.callerChatId = callerChatId
        self.callerTitle = callerTitle
    }
}

/// Outcome of delivering agent speech to the active voice conversation.
enum VoiceSpeechDelivery: Equatable {
    /// Accepted and started immediately.
    case spoken
    /// Accepted into the FIFO speech queue (behind active speech, user speech,
    /// or while paused) and will play in order without interrupting the mic.
    case queued(String)
    /// No active voice conversation is running.
    case notListening

    var wasAccepted: Bool {
        switch self {
        case .spoken, .queued: return true
        case .notListening: return false
        }
    }
}

/// Formats agent utterances for the ear when multiple chats speak into one
/// voice session. Active-chat speech plays as written; background-chat speech
/// gets a brief "From <title>: " prefix whenever the speaker changes so the
/// listener knows which agent is talking without repeating the prefix on
/// consecutive utterances from the same chat.
enum VoiceSpeechAttribution {
    static let activeSpeakerKey = "__active__"
    static let fallbackBackgroundSpeakerKey = "__background__"

    static func spokenText(
        for speech: VoiceAgentSpeech,
        fromActiveChat: Bool,
        resolvedTitle: String?,
        previousSpeakerKey: String?
    ) -> (text: String, speakerKey: String) {
        let speakerKey = fromActiveChat
            ? activeSpeakerKey
            : (speech.callerChatId?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? fallbackBackgroundSpeakerKey)
        guard !fromActiveChat else {
            return (speech.text, speakerKey)
        }
        guard previousSpeakerKey != speakerKey else {
            return (speech.text, speakerKey)
        }
        let label = cleanTitle(resolvedTitle) ?? "another chat"
        let prefix = "From \(label)"
        if speech.text.lowercased().hasPrefix(prefix.lowercased()) {
            return (speech.text, speakerKey)
        }
        return ("\(prefix): \(speech.text)", speakerKey)
    }

    /// Normalizes a chat title for speech and rejects raw chat IDs (`cli_...`,
    /// UUIDs) so internal identifiers are never read aloud.
    static func cleanTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":.- "))
        guard !collapsed.isEmpty, !looksLikeRawChatId(collapsed) else { return nil }
        guard collapsed.count > 48 else { return collapsed }
        let cut = collapsed.prefix(48)
        if let space = cut.lastIndex(of: " "), space > cut.startIndex {
            return String(cut[..<space]).trimmingCharacters(in: CharacterSet(charactersIn: ":.- "))
        }
        return String(cut)
    }

    static func looksLikeRawChatId(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.hasPrefix("cli_") || lower.hasPrefix("chat_") || lower.hasPrefix("tab_") || lower.hasPrefix("room_") {
            return true
        }
        return UUID(uuidString: value) != nil
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Rendezvous between the agent-callable `speak` tool and the voice loop.
///
/// The tool is registered once and is always present in the CLI's tool list;
/// it reports here whether a voice conversation is actually listening. That
/// keeps the tool's availability truthful without rebuilding the tool list
/// per turn (a changing tool list invalidates the whole prompt-cache prefix,
/// which costs far more than the tool's schema ever saves).
///
/// The tool never holds a reference to a controller — it publishes utterances
/// here, and whichever VoiceModeController is active consumes and queues them.
@MainActor
public final class VoiceModeCoordinator {
    public static let shared = VoiceModeCoordinator()

    /// True while a hands-free voice conversation is running. The `speak`
    /// tool returns a "nobody is listening" result when false, so the agent
    /// learns not to keep calling it in typed sessions.
    public private(set) var isListening = false

    /// Set by the active VoiceModeController; receives agent-authored speech
    /// (with optional caller chat attribution) and reports whether it started
    /// immediately or was queued.
    var onAgentSpeech: ((VoiceAgentSpeech) -> VoiceSpeechDelivery)?

    /// Whether the active voice chat's agent has spoken at least once during
    /// the current turn. The loop uses this to decide whether to also read the
    /// completion message aloud (it shouldn't, if the active agent already
    /// narrated). Speech from background chats never sets this flag.
    public private(set) var spokeThisTurn = false

    private init() {}

    func beginSession(onAgentSpeech: @escaping (VoiceAgentSpeech) -> VoiceSpeechDelivery) {
        self.onAgentSpeech = onAgentSpeech
        isListening = true
        spokeThisTurn = false
    }

    func endSession() {
        onAgentSpeech = nil
        isListening = false
        spokeThisTurn = false
    }

    /// Called at the start of each agent turn so `spokeThisTurn` reflects
    /// only the turn in flight.
    func markTurnStarted() {
        spokeThisTurn = false
    }

    /// Marks that the active voice chat's agent spoke during this turn.
    func markSpokeThisTurn() {
        spokeThisTurn = true
    }

    /// Invoked by the `speak` tool. Returns `.notListening` when no voice
    /// conversation is active, so the tool can tell the agent its speech
    /// wasn't heard.
    @discardableResult
    func deliver(_ speech: VoiceAgentSpeech) -> VoiceSpeechDelivery {
        guard isListening, let onAgentSpeech else { return .notListening }
        return onAgentSpeech(speech)
    }

    /// Convenience for callers without chat attribution.
    @discardableResult
    func deliver(_ text: String, answer: Bool = false) -> Bool {
        deliver(VoiceAgentSpeech(text: text, answer: answer)).wasAccepted
    }
}
