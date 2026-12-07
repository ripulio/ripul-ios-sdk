import Combine

/// The active chat's turn phase, split off `AgentBridge`. Every turn start,
/// pause and finish flipped these on the bridge, and every view observing the
/// bridge re-rendered — the whole app shell included, measured on iPhone as an
/// 84-107ms hitch mid-swipe. Only the composer draws them; it observes this.
@MainActor
public final class RipulAgentTurnState: ObservableObject {
    @Published public internal(set) var phase: AgentTurnPhase = .idle {
        didSet {
            // As the composer observed this whole object, every phase change redrew it.
            if !NativeChatPerformance.isEnabled(.composerRoomQuiet), phase != oldValue {
                flags.objectWillChange.send()
            }
        }
    }
    @Published public internal(set) var isRunning = false {
        didSet {
            if flags.isRunning != isRunning {
                HostLayoutTimer.turn("turn \(isRunning ? "start" : "end")")
                flags.isRunning = isRunning
            }
        }
    }
    @Published public internal(set) var isPaused = false {
        didSet {
            if flags.isPaused != isPaused {
                HostLayoutTimer.turn("turn \(isPaused ? "pause" : "resume")")
                flags.isPaused = isPaused
            }
        }
    }
    /// True when the active chat is awaiting an answer to a question or permission card
    /// (as opposed to paused by the user). Kept separate from `isPaused` so the composer
    /// shows an answer/send bar instead of Play/Stop.
    @Published public internal(set) var isAwaitingQuestion = false {
        didSet {
            if flags.isAwaitingQuestion != isAwaitingQuestion {
                flags.isAwaitingQuestion = isAwaitingQuestion
            }
        }
    }
    /// What the composer draws of the turn, published only when it changes.
    public let flags = RipulAgentTurnFlags()
    public init() {}
}

/// The turn's running, paused, and question-wait flags alone, for the composer.
///
/// The composer drew only these, but observed the whole turn state, so every change of
/// phase (a room's agents posting) redrew it and its input: Peter's Duo counted 148
/// composer bodies in one minute of Central Command (17 November 2026). With
/// `NativeChatPerformance.composerRoomQuiet` off, a phase change still publishes here, as
/// before.
@MainActor
public final class RipulAgentTurnFlags: ObservableObject {
    @Published public internal(set) var isRunning = false
    @Published public internal(set) var isPaused = false
    @Published public internal(set) var isAwaitingQuestion = false
}
