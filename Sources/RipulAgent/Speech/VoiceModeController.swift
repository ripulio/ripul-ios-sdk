import Foundation
import Combine
import SwiftUI
import MediaPlayer
#if os(iOS)
import UIKit
import AudioToolbox
#elseif os(macOS)
import AppKit
#endif

/// Hands-free voice conversation loop:
/// listening → sending → thinking → speaking → listening.
///
/// - Listening: live transcription (provider follows the dictation
///   preference). Sends after a pause or a closing command, per user setting.
/// - Thinking: the agent turn runs (minutes are normal in Ripul); reply text
///   arrives over native chat forwarding, which the controller enables
///   independently of the debug scroller.
/// - Speaking: the completion prose is read aloud (ElevenLabs default voice,
///   Apple fallback). No barge-in in v1 — the mic is off while speaking,
///   which also prevents the speaker→mic feedback loop. Tap to interrupt.
///   That includes the agent's own `speak` calls, which play as ambient
///   speech during `.thinking` rather than as a `.speaking` readout.
///
/// The class itself is availability-free (SDK floor < 26): all speech-layer
/// use is behind #available with providers stored type-erased, mirroring
/// NativeChatInput's dictation pattern.
@MainActor
public final class VoiceModeController: ObservableObject {
    public enum Phase: Equatable {
        case inactive
        case listening
        case sending
        case thinking
        case speaking
        /// Conversation frozen by the user (AirPods squeeze, lock-screen
        /// pause): mic off, playback held mid-utterance, agent turn (if any)
        /// still running but its reply held until resume.
        case paused
        case notice(String)
    }

    @Published public private(set) var phase: Phase = .inactive {
        didSet {
            if phase != .listening { listeningID = nil }
            // Leaving .speaking discards the clip — skip, stop, notice and
            // every listening path route through here, so this is the one
            // place the flag can't be forgotten. `.paused` is excluded: a
            // frozen utterance still has audio loaded, and resuming it must
            // not have to re-derive that.
            if phase != .speaking, phase != .paused { playbackLive = false }
            refreshStopListener()
            updateNowPlaying()
            // One line per genuine transition. `didSet` fires on same-value
            // assignment too, hence the guard. This is the spine of any
            // "what happened during that drop?" read of the buffer.
            if phase != oldValue { voiceDiagnostic("[VOICE] phase \(Self.phaseLabel(oldValue)) -> \(Self.phaseLabel(phase))") }
        }
    }

    /// Log-safe name for a phase. `.notice` carries user-facing text, so it is
    /// named rather than printed — a notice body can be an error string of
    /// arbitrary length and this line must stay one line.
    private static func phaseLabel(_ phase: Phase) -> String {
        switch phase {
        case .inactive: return "inactive"
        case .listening: return "listening"
        case .sending: return "sending"
        case .thinking: return "thinking"
        case .speaking: return "speaking"
        case .paused: return "paused"
        case .notice: return "notice"
        }
    }
    /// In-flight partial for the current utterance (grey in the UI).
    @Published public private(set) var partialText = ""
    /// Committed segments of the current utterance.
    @Published public private(set) var committedText = ""
    /// Elapsed seconds in the thinking phase (agent working).
    @Published public private(set) var thinkingSeconds = 0
    /// Survives stopping voice mode so the chat can present a dismissible warning.
    @Published public var microphoneWarning: String?

    /// Where the live conversation is drawn. Runtime state, not a setting:
    /// `SpeechPreferences.voiceModeStyle` decides how a session OPENS, this
    /// decides where it is right now. Minimising has to be reachable
    /// mid-conversation — wanting to see the chat is not a reason to hang up,
    /// and the X was previously the only way out of the full-screen view.
    public enum Presentation { case fullscreen, compact }
    @Published public var presentation: Presentation = .fullscreen

    public var isActive: Bool { phase != .inactive }

    /// Read on each decision so changing the setting applies to a live call.
    public var sendMode: VoiceSendMode { SpeechPreferences.voiceSendMode }

    public var listeningHint: String {
        if isCommandSession { return "Listening — pause to run" }
        return sendMode == .sendCommand ? "Listening — say \"Send command\"" : "Listening — pause to send"
    }

    /// The host's router while this is a command session; nil in ordinary
    /// voice mode. See `RipulVoiceModeRequest.CommandOutcome`.
    private var commandRouter: ((String) async -> RipulVoiceModeRequest.CommandOutcome)?
    public var isCommandSession: Bool { commandRouter != nil }
    /// Reports from the recogniser since the words last changed. Command
    /// sessions only; see `VoiceSendPolicy.commandToRun`.
    private var unchangedRepeats = 0
    private var lastPartialWords = ""
    /// The loudest microphone level since listening began, for the log line
    /// that says whether the level check can hear the speaker at all.
    private var loudestSinceListening: Float = 0

    public var listeningStatus: String {
        if let transcriptionRecovery {
            return isFinalizingTranscription
                ? transcriptionRecovery.replacingOccurrences(of: "still recording", with: "audio saved")
                : transcriptionRecovery
        }
        if isFinalizingTranscription { return "Finishing transcription…" }
        return captureLive ? listeningHint : "Starting mic…"
    }

    @Published public private(set) var transcriptionRecovery: String?
    @Published public private(set) var isFinalizingTranscription = false

    /// Absolute noise gate — below this, a frame is silence regardless of what
    /// the adaptive floor has drifted to.
    private static let minSpeechRms: Float = 0.012

    /// How long the recognizer must have produced nothing before loud audio is
    /// treated as room noise rather than the user. This is what separates "a
    /// television is on" from "someone is mid-sentence": both are loud, only
    /// one produces words.
    private static let noiseAdaptDelay: TimeInterval = 2.0

    private weak var bridge: AgentBridge?
    private var submitVoiceMessage: ((String) async -> Bool)?
    private var sttProvider: Any?
    private var sttFallback: Any?
    /// Events and startup completions belong to one capture attempt. A stopped
    /// provider can still complete asynchronously after listening has restarted.
    private var listeningID: UUID?
    private var ttsProvider: Any?
    private var runningSink: AnyCancellable?
    private var lastRunning = false
    private var silenceTicker: Task<Void, Never>?
    /// Monotonic clock (never wall time — that jumps) for the send decision.
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    /// Last evidence the user is still speaking: a transcript event, mic energy
    /// above the floor, or capture coming up after a restart.
    private var lastVoiceActivityAt: TimeInterval = 0
    /// Last actual transcript event, so energy can't hold the send open forever.
    private var lastTranscriptAt: TimeInterval = 0
    private var lastAudioFrameAt: TimeInterval = 0
    /// When capture last went down, so the up edge can report how long the mic
    /// was genuinely dead. That gap IS the drop the user feels, and nothing
    /// else in the app measures it.
    private var micDownAt: TimeInterval = 0
    /// Engine id carried as a plain string: `NativeSpeechProviding` is gated to
    /// iOS 26 and the capture edges that log it are not, so the cast cannot
    /// happen at the logging site.
    private var sttProviderID = "unknown"
    /// True only while the engine is genuinely capturing. The window cannot
    /// expire while the mic is down (dropped socket, engine restart) — that gap
    /// is not the user being silent, and sending into it truncated the
    /// utterance to whatever had been transcribed before the drop.
    ///
    /// Published because it is also the honest answer to "can I talk yet?".
    /// `phase` flips to `.listening` the instant the overlay opens, but the mic
    /// is not up until permission round-trips, the audio session, the model
    /// check and `AVAudioEngine.start()` (plus, on ElevenLabs, a token mint and
    /// a WebSocket) have all completed. Speaking into that window is simply
    /// lost, so the UI must not claim to be listening during it.
    @Published public private(set) var captureLive = false
    /// True once audio for the current utterance has actually begun — the
    /// speaking-phase counterpart to `captureLive`, and true for the same
    /// reason.
    ///
    /// `phase` flips to `.speaking` the moment we have a reply to read, but
    /// the default provider synthesizes over the network and NOT as a stream:
    /// the whole clip is generated server-side and downloaded before the first
    /// sample plays. On a long completion that gap runs to seconds, and the UI
    /// spent all of it saying "Speaking — tap to skip" over silence.
    ///
    /// Stays true across a pause (the clip is loaded, merely frozen); only
    /// consulted while the phase is `.speaking`.
    @Published public private(set) var playbackLive = false {
        didSet {
            updateNowPlaying()
            refreshStopListener()
        }
    }
    /// Adaptive noise floor (EMA of quiet frames) so the speech threshold
    /// tracks the room rather than a fixed constant.
    private var noiseFloor: Float = VoiceModeController.minSpeechRms
    private var thinkingTicker: Task<Void, Never>?
    private var replyWaitTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    /// Message ids present at send time — the reply is the newest assistant
    /// prose NOT in this set.
    private var baselineIds: Set<String> = []
    /// Ambient speech (send acks, progress round-ups) — spoken without
    /// changing phase, so the thinking state machine keeps running.
    private var ambientBusy = false
    /// True while ambient speech — the agent's own `speak` call, prose
    /// narration, a round-up — is audibly playing. Phase stays `.thinking`
    /// through it, so this is what lets the overlay offer "tap to skip" and
    /// gives a tap or a pause something to act on. Agents answer through
    /// `speak` on every voice turn, so without it nearly everything the user
    /// heard could be neither skipped nor paused.
    @Published public private(set) var ambientPlaybackLive = false {
        didSet { refreshStopListener() }
    }
    /// Bumped whenever ambient speech is cut off or replaced, so a stale
    /// utterance's callbacks can't clear a newer one's state, and a failed
    /// skip can't fall back to Apple and read the text anyway.
    private var ambientGeneration = 0
    /// Ambient speech frozen by a pause from `.thinking`; resume continues it.
    private var ambientPaused = false
    /// The words of the utterance now playing, readout or ambient. The
    /// stop-word listener ignores a command the phone is itself saying.
    private var spokenNow = ""
    /// `StopWordListener`, type-erased because the class is availability-free.
    private var stopListener: AnyObject?
    /// Assistant prose already read aloud this turn — progress messages and
    /// the completion alike, so nothing is ever spoken twice.
    private var narratedMessageIds: Set<String> = []
    /// Prose waiting to be read. Queued rather than spoken on arrival so a
    /// burst of progress messages is read in order instead of being dropped
    /// by the `ambientBusy` guard.
    private var narrationQueue: [String] = []
    private var narratedThisTurn: Bool { !narratedMessageIds.isEmpty }
    /// One automatic ElevenLabs→Apple swap per activation.
    private var sttFellBack = false
    /// Never reset between utterances. Apple is eligible only before the first
    /// successful cloud connection in this voice activation.
    private var cloudConnectedThisConversation = false
    /// Consecutive mic failures with nothing transcribed; bounded so a mic
    /// that can never start doesn't loop notices forever.
    private var micFailureCount = 0
    private var lastRoundupSecond = 0
    /// `thinkingSeconds` at the last piece of AUDIBLE narration — prose the
    /// pump queued, or agent speech from the `speak` tool. The round-up waits
    /// this out rather than standing down for the whole turn.
    private var lastNarrationSecond = 0
    private var roundupStepBaseline = 0

    private enum PausedContext { case listening, speaking, thinking }
    private var pausedFrom: PausedContext = .listening
    /// Reply that completed while paused — spoken on resume.
    private var pendingReply: String?
    /// A spoken message sent while the agent was working: it steers the
    /// running task, and the agent's `answer: true` speech ends it.
    private(set) var steer = VoiceSteerExchange()
    /// One item in the FIFO queue of agent-authored `speak` utterances.
    private struct QueuedAgentSpeech: Equatable {
        let speech: VoiceAgentSpeech
        let fromActiveChat: Bool
    }
    /// Bounded FIFO queue for agent-authored speech so back-to-back or
    /// multi-agent `speak` calls play in arrival order instead of cutting each
    /// other off or playing into a live microphone.
    private var agentSpeechQueue: [QueuedAgentSpeech] = []
    private static let maxQueuedAgentSpeech = 12
    /// The agent-authored utterance currently synthesizing or playing, if any.
    /// Nil during canned client-side narration/round-ups, which real agent
    /// speech may preempt.
    private var activeAgentSpeech: QueuedAgentSpeech?
    /// Reopen the microphone once `agentSpeechQueue` drains (set when closing
    /// an idle listening mic for speech, or when an active-chat steer answer
    /// finishes an exchange). Cleared when the user submits a new turn.
    private var reopenMicAfterQueue = false
    /// Speaker attribution key of the last spoken queued item so consecutive
    /// utterances from the same background chat aren't prefixed repeatedly.
    private var lastSpokenSpeakerKey: String?
    /// Timestamp of the last microphone audio frame whose RMS exceeded the
    /// adaptive speech threshold. Separate from `lastVoiceActivityAt` (which
    /// also resets on `beginListening` before any audio arrives) so we protect
    /// the ~0.5–1.5 s before the first transcript token lands without treating
    /// a quiet newly-opened mic as speaking.
    private var lastVoiceEnergyAt: TimeInterval = 0
    private static let recentSpeechGrace: TimeInterval = 1.5
    /// Tests stand in for the bridge's running state, chat identity, titles, and clock.
    var agentRunningProbe: (() -> Bool)?
    var activeChatIdProbe: (() -> Set<String>)?
    var chatTitleLookup: ((String) -> String?)?
    var clockProbe: (() -> TimeInterval)?
    private var currentTime: TimeInterval { clockProbe?() ?? Self.now }
    private var agentRunning: Bool { agentRunningProbe?() ?? bridge?.isAgentRunning ?? false }
    /// The user has started an utterance that is not sent yet, or active voice
    /// energy was just heard on the live microphone.
    private var userIsSpeaking: Bool {
        if isFinalizingTranscription { return true }
        if !(committedText + partialText).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        guard captureLive, lastVoiceEnergyAt > 0 else { return false }
        return currentTime - lastVoiceEnergyAt < Self.recentSpeechGrace
    }
    /// Queued utterance count, for diagnostics and tests.
    var queuedAgentSpeechCount: Int { agentSpeechQueue.count }

    /// Registered remote-command targets, removed precisely on deactivate.
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var remoteCommandsActive = false

    private let playsSystemCues: Bool

    public init() {
        playsSystemCues = true
        #if DEBUG
        Self.debugLatest = self
        #endif
    }

    #if DEBUG
    /// The controller of the chat view that appeared last (`AgentView.handleAppear`; until one
    /// has, the one made last): `ripul://perf?voiceBench=on|off` drives it.
    public static weak var debugLatest: VoiceModeController?

    /// `voiceBench`: voice mode on screen, waiting on the agent, its second-by-second count
    /// running, with no microphone and nothing sent; off stops it. For an A/B of what each
    /// tick redraws (`NativeChatPerformance.voiceModeLeaf`) without a spoken turn.
    public func debugBenchThinking(_ on: Bool) {
        if on {
            guard phase == .inactive else { return }
            presentation = .compact
            thinkingSeconds = 0
            phase = .thinking
            startThinkingTicker()
            // As a real start does (`VoiceModeWatch`), so the floating panel shows.
            VoiceModePresence.shared.began(self, tokenProvider: nil)
            let presence = VoiceModePresence.shared
            PerfJournal.append("[VOICEBENCH] on phase=\(Self.phaseLabel(phase)) compact=\(presentation == .compact) presence=\(presence.controller === self) floats=\(presence.floats)")
        } else {
            thinkingTicker?.cancel()
            thinkingTicker = nil
            VoiceModePresence.shared.ended(self)
            if phase != .inactive { phase = .inactive }
            if thinkingSeconds != 0 { thinkingSeconds = 0 }
        }
    }
    #endif

    @available(iOS 26.0, macOS 26.0, *)
    init(transcriptionProvider: any NativeSpeechProviding, fallback: any NativeSpeechProviding,
         ttsProvider: (any NativeSpeechProviding)? = nil,
         submit: ((String) async -> Bool)? = nil) {
        // Stub transports own their audio I/O. Do not ask headless macOS
        // test runners to resolve an AppKit sound or audio output device.
        playsSystemCues = false
        sttProvider = transcriptionProvider
        sttFallback = fallback
        sttProviderID = transcriptionProvider.id
        self.ttsProvider = ttsProvider
        submitVoiceMessage = submit
    }

    // MARK: - Lifecycle

    /// Starts the hands-free loop. When `initialUtterance` carries text (the
    /// composer was holding a typed message on long-press), that text stands
    /// in for the first spoken utterance: it takes the same send path the
    /// silence window would, so the reply is spoken and the loop continues.
    /// - Parameter presentation: Forces how this session OPENS, ignoring the
    ///   preference. Siri passes `.compact` because a voice command is a
    ///   request to talk *while looking at* the conversation, and because the
    ///   preference chain (stored ?? profile ?? fallback, with the profile
    ///   pushed from the web) has three layers a caller cannot see. Nil keeps
    ///   the preference, which is what the mic long-press wants.
    public func start(
        bridge: AgentBridge,
        tokenProvider: (() -> String?)?,
        initialUtterance: String? = nil,
        presentation forced: Presentation? = nil,
        commands: ((String) async -> RipulVoiceModeRequest.CommandOutcome)? = nil
    ) {
        guard phase == .inactive else { return }
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        NativeChatReadAloudController.shared.stop()
        self.bridge = bridge
        commandRouter = commands
        microphoneWarning = nil
        do {
            // Check before activating the shared recording session as well as
            // inside each provider (which also protects dictation and fallback).
            try SpeechPrivacyRequirements.validate(
                requiresSpeechRecognition: SpeechPreferences.dictationProviderId != "elevenlabs"
            )
        } catch {
            handleMicrophoneSetupFailure(error)
            return
        }
        // The preference chooses the opening presentation; the overlay's own
        // controls take over from here.
        let fromPreference: Presentation = SpeechPreferences.voiceModeStyle == "compact" ? .compact : .fullscreen
        presentation = forced ?? fromPreference
        // Logged because "why did it open full screen" is otherwise a
        // three-layer question with no visible answer.
        bridge.handleConsoleLog(
            "LOG: [VOICE] start presentation=\(presentation) preference=\(SpeechPreferences.voiceModeStyle) forced=\(forced.map(String.init(describing:)) ?? "none")"
        )

        let tokens: () -> String? = { tokenProvider?() ?? MachineTokenStore.token }
        // Forces Clerk to mint a token instead of returning its cached one.
        // A voice conversation easily outlives a token, and the host's poll
        // refreshes on its own schedule — without this, every speech call
        // inside the expiry window fails and drops to the Apple voice.
        let mintToken: () async -> String? = { [weak bridge] in
            guard let bridge else { return nil }
            let result = try? await bridge.callAsyncJavaScript(
                "if (window.__ripulAuth?.getToken) { return (await window.__ripulAuth.getToken({ skipCache: true })) || ''; } return (await window.Clerk?.session?.getToken({ skipCache: true })) || '';"
            )
            let minted = (result as? String) ?? ""
            return minted.isEmpty ? nil : minted
        }
        sttProvider = NativeSpeechProviderFactory.dictation(tokenProvider: tokens, tokenRefresher: mintToken)
        (sttProvider as? any BufferedConversationSpeechProviding)?.bufferedConversationTranscription = true
        sttFallback = AppleSpeechProvider()
        sttProviderID = (sttProvider as? any NativeSpeechProviding)?.id ?? "unknown"
        ttsProvider = NativeSpeechProviderFactory.speaking(tokenProvider: tokens, tokenRefresher: mintToken)

        // Reply text rides native chat forwarding — enabled here explicitly;
        // the debug scroller has its own toggle for the same channel.
        bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(true, 'voice', null, \(NativeChatMessageStore.forwardingFeaturesJSON))")

        sttFellBack = false
        cloudConnectedThisConversation = false
        micFailureCount = 0
        pendingReply = nil
        setCaptureLive(false, reason: "session-start")
        noiseFloor = Self.minSpeechRms
        noteTranscript()

        // One audio session for the whole conversation. Playback and capture
        // alternate constantly here; letting each configure the session for
        // itself is what let a spoken ack tear down the live mic.
        VoiceAudioSession.begin()
        startSilenceTicker()

        lastRunning = bridge.isAgentRunning
        runningSink = bridge.turnState.$isRunning.sink { [weak self] running in
            Task { @MainActor [weak self] in
                self?.handleRunningChange(running)
            }
        }

        // Agent-authored speech: the `speak` tool publishes here.
        VoiceModeCoordinator.shared.beginSession { [weak self] speech in
            self?.handleAgentSpeech(speech) ?? .notListening
        }

        activateRemoteCommands()

        let typed = initialUtterance?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if typed.isEmpty {
            beginListening(keepText: false)
        } else {
            // Seeded utterance rides the same slot a spoken one would, so the
            // overlay shows what was "said" and sendUtterance's modality:
            // "voice" submit marks the turn for the speak-back rider.
            committedText = typed
            sendUtterance(flushSpeech: false)
        }
    }

    public func stop() {
        // Invalidate callbacks BEFORE providers synchronously emit .ended.
        phase = .inactive
        // AgentView holds this controller, and stop() also runs with voice
        // already off (e.g. on every speech-credential change): don't publish
        // fields that are already at rest. `phase` keeps its unconditional
        // write — its didSet has effects that must run.
        if isFinalizingTranscription { isFinalizingTranscription = false }
        if transcriptionRecovery != nil { transcriptionRecovery = nil }
        cancelTasks()
        runningSink = nil
        stopAllSpeech()
        clearAmbientState()
        // Forwarding stays on only if the debug scroller wants the channel.
        if let bridge {
            bridge.evaluateJavaScript("window.__ripulSetNativeChatForwarding?.(false, 'voice')")
        }
        deactivateRemoteCommands()
        VoiceModeCoordinator.shared.endSession()
        VoiceModePresence.shared.ended(self)
        setCaptureLive(false, reason: "stop")
        if #available(iOS 26.0, macOS 26.0, *) {
            VoiceAudioSession.end()
        }
        pendingReply = nil
        steer.reset()
        agentSpeechQueue = []
        activeAgentSpeech = nil
        reopenMicAfterQueue = false
        lastSpokenSpeakerKey = nil
        lastVoiceEnergyAt = 0
        narratedMessageIds = []
        narrationQueue = []
        if !partialText.isEmpty { partialText = "" }
        if !committedText.isEmpty { committedText = "" }
        if thinkingSeconds != 0 { thinkingSeconds = 0 }
        commandRouter = nil
        phase = .inactive
    }

    // MARK: - Headphone / remote controls

    /// While voice mode is active, Ripul owns the Now Playing session:
    /// AirPods stem presses (play/pause/next) route to the same
    /// context-sensitive action as tapping the overlay — skip the readout
    /// while speaking, send-now while listening. Released on exit so music
    /// apps regain the controls.
    private func activateRemoteCommands() {
        guard !remoteCommandsActive else { return }
        remoteCommandsActive = true
        let center = MPRemoteCommandCenter.shared()
        func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> Void) {
            command.isEnabled = true
            let target = command.addTarget { _ in
                Task { @MainActor in action() }
                return .success
            }
            commandTargets.append((command, target))
        }
        // Media semantics: pause freezes the conversation, play resumes it,
        // a single AirPods squeeze (toggle) does whichever applies. The
        // context action (skip readout / send now) moves to next-track — a
        // double squeeze.
        bind(center.pauseCommand) { [weak self] in self?.pauseConversation() }
        bind(center.playCommand) { [weak self] in
            guard let self else { return }
            if self.phase == .paused { self.resumeConversation() } else { self.handleTap() }
        }
        bind(center.togglePlayPauseCommand) { [weak self] in
            guard let self else { return }
            if self.phase == .paused { self.resumeConversation() } else { self.pauseConversation() }
        }
        bind(center.nextTrackCommand) { [weak self] in self?.handleTap() }
        updateNowPlaying()
    }

    private func deactivateRemoteCommands() {
        guard remoteCommandsActive else { return }
        remoteCommandsActive = false
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
        commandTargets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func updateNowPlaying() {
        guard remoteCommandsActive else { return }
        let title: String
        switch phase {
        case .listening: title = "Listening"
        case .sending: title = "Sending"
        case .thinking: title = "Working…"
        case .speaking: title = playbackLive ? "Speaking" : "Preparing speech…"
        case .paused: title = "Paused"
        case .notice(let message): title = message
        case .inactive: title = "Voice mode"
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Ripul voice conversation",
            // Only claim the transport is running once audio truly is — the
            // lock screen draws a pause button off this.
            MPNowPlayingInfoPropertyPlaybackRate: phase == .speaking && playbackLive ? 1.0 : 0.0,
        ]
    }

    /// Whether there is an utterance to send right now — drives the overlay's
    /// send button. Anything other than listening already has a turn in
    /// flight, and an empty transcript would submit nothing.
    public var canSendNow: Bool {
        guard phase == .listening, !isFinalizingTranscription else { return false }
        if transcriptionRecovery != nil { return true }
        return !(committedText + " " + partialText)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Send the current utterance immediately instead of waiting out the
    /// silence window. The window is tuned to tolerate thinking-out-loud
    /// pauses, which necessarily makes it slow when you already know you're
    /// finished — this is the override for that.
    public func sendNow() {
        guard canSendNow else { return }
        sendUtterance()
    }

    /// Tap anywhere on the overlay: skip playback, or force-send while listening.
    public func handleTap() {
        switch phase {
        case .speaking:
            stopAllSpeech()
            if !agentSpeechQueue.isEmpty {
                phase = .thinking
                reopenMicAfterQueue = true
                drainAgentSpeechQueue()
                listenAfterAgentSpeech()
            } else {
                beginListening(keepText: false)
            }
        case .thinking where ambientBusy:
            // The agent is talking while its turn runs: skip what it is
            // saying and advance to the next queued utterance (or reopen the
            // mic once the queue empties).
            stopAmbientSpeech()
            if !agentSpeechQueue.isEmpty {
                drainAgentSpeechQueue()
            }
        case .listening:
            sendUtterance()
        case .paused:
            resumeConversation()
        default:
            break
        }
    }

    /// Freeze the conversation: mic off (utterance text kept), playback held
    /// mid-word, a running agent turn left to finish quietly.
    public func pauseConversation() {
        switch phase {
        case .listening:
            if #available(iOS 26.0, macOS 26.0, *),
               let provider = sttProvider as? any BufferedConversationSpeechProviding {
                guard !isFinalizingTranscription else { return }
                let attempt = listeningID
                isFinalizingTranscription = true
                setCaptureLive(false, reason: "pause-drain")
                Task { @MainActor [weak self] in
                    do {
                        try await provider.finishBufferedTranscription()
                        guard let self, self.phase == .listening, self.listeningID == attempt else { return }
                        self.isFinalizingTranscription = false
                        self.transcriptionRecovery = nil
                        // Drained: committed text is complete; a partial now is stale.
                        self.partialText = ""
                        self.pausedFrom = .listening
                        self.phase = .paused
                        provider.stopTranscription()
                    } catch {
                        guard let self, self.phase == .listening, self.listeningID == attempt else { return }
                        self.handleTranscriptionFailure(error.localizedDescription)
                    }
                }
                return
            }
            setCaptureLive(false, reason: "pause")
            pausedFrom = .listening
            phase = .paused
            if #available(iOS 26.0, macOS 26.0, *) {
                (sttProvider as? any NativeSpeechProviding)?.stopTranscription()
            }
        case .speaking:
            pauseAllSpeech()
            pausedFrom = .speaking
            phase = .paused
        case .thinking:
            if ambientBusy {
                // Hold the agent's words mid-sentence; resume continues them.
                pauseAllSpeech()
                ambientPaused = true
            }
            pausedFrom = .thinking
            phase = .paused
        case .notice:
            // Notices auto-resume to listening after ~2 s; pausing holds
            // that off (the typed-command keyboard opened mid-notice) —
            // resume lands back in listening with the transcript kept.
            noticeTask?.cancel()
            pausedFrom = .listening
            phase = .paused
        default:
            break
        }
    }

    public func resumeConversation() {
        guard phase == .paused else { return }
        switch pausedFrom {
        case .listening:
            if !agentSpeechQueue.isEmpty, !userIsSpeaking {
                phase = .thinking
                reopenMicAfterQueue = true
                drainAgentSpeechQueue()
                listenAfterAgentSpeech()
            } else {
                beginListening(keepText: true)
            }
        case .speaking:
            phase = .speaking
            resumeAllSpeech()
        case .thinking:
            let heldAmbient = ambientPaused
            ambientPaused = false
            if let reply = pendingReply {
                pendingReply = nil
                // The reply outranks the rest of a frozen narration line.
                if heldAmbient { stopAmbientSpeech() }
                speak(reply)
            } else if agentRunning {
                phase = .thinking
                if heldAmbient {
                    resumeAllSpeech()
                } else if !agentSpeechQueue.isEmpty {
                    drainAgentSpeechQueue()
                }
                startThinkingTicker()
                if reopenMicAfterQueue { listenAfterAgentSpeech() }
            } else if heldAmbient || !agentSpeechQueue.isEmpty {
                // The turn ended while paused, or utterances queued while paused:
                // finish playing them in order, then reopen the mic.
                phase = .thinking
                reopenMicAfterQueue = true
                if heldAmbient {
                    resumeAllSpeech()
                } else {
                    drainAgentSpeechQueue()
                }
                listenAfterAgentSpeech()
            } else {
                // Turn finished while paused with nothing held back (the
                // agent spoke pre-pause, or produced no prose) — listen.
                beginListening(keepText: false)
            }
        }
    }

    // MARK: - Typed commands

    /// A typed command mid-session, treated exactly as if it had been
    /// spoken: it rides the same send path the silence window would
    /// (modality "voice" — the reply is spoken back). Submitting while
    /// speaking barges in (playback stops); from paused it doubles as the
    /// resume; while thinking it queues as a mid-run steer.
    public func submitTypedUtterance(_ text: String) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, isActive, phase != .sending else { return }
        listeningID = nil
        isFinalizingTranscription = false
        transcriptionRecovery = nil
        setCaptureLive(false, reason: "typed-utterance")
        noticeTask?.cancel()
        // Interrupt any in-flight readout — a typed command is an explicit
        // barge-in, same as tapping while it speaks.
        stopAllSpeech()
        clearAmbientState()
        // The typed command replaces any half-heard transcript: it IS the
        // utterance, shown in the overlay's committed slot. sendUtterance
        // submits with modality "voice", marking the turn for speak-back.
        partialText = ""
        committedText = typed
        sendUtterance(flushSpeech: false)
    }

    private func cancelTasks() {
        silenceTicker?.cancel(); silenceTicker = nil
        thinkingTicker?.cancel(); thinkingTicker = nil
        replyWaitTask?.cancel(); replyWaitTask = nil
        noticeTask?.cancel(); noticeTask = nil
    }

    private func stopAllSpeech() {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        (sttProvider as? any NativeSpeechProviding)?.stopTranscription()
        (ttsProvider as? any NativeSpeechProviding)?.stopSpeaking()
    }

    /// Freeze playback mid-utterance on whichever provider owns it.
    private func pauseAllSpeech() {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        (ttsProvider as? any NativeSpeechProviding)?.pauseSpeaking()
    }

    private func resumeAllSpeech() {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        (ttsProvider as? any NativeSpeechProviding)?.resumeSpeaking()
    }

    // MARK: - Listening

    func beginListening(keepText: Bool) {
        guard #available(iOS 26.0, macOS 26.0, *),
              let stt = sttProvider as? any NativeSpeechProviding else {
            phase = .inactive
            return
        }
        if !keepText {
            partialText = ""
            committedText = ""
        }
        isFinalizingTranscription = false
        transcriptionRecovery = nil
        unchangedRepeats = 0
        lastPartialWords = ""
        loudestSinceListening = 0
        lastVoiceEnergyAt = 0
        reopenMicAfterQueue = false
        phase = .listening
        let attemptID = UUID()
        listeningID = attemptID
        // Back to the capture category before the engine starts. Safe here and
        // only here: nothing is capturing yet, and `captureLive` keeps the UI
        // honest about the extra beat this costs.
        VoiceAudioSession.conversationCapture()
        // The mic is not up yet. Until it is, the send decision must not run —
        // and the clock restarts from capture, so a slow engine start doesn't
        // eat into the user's window.
        setCaptureLive(false, reason: "engine-start")
        lastAudioFrameAt = 0
        noteTranscript()
        Task { @MainActor [weak self] in
            do {
                try await stt.startTranscription { [weak self] event in
                    guard let self, self.listeningID == attemptID else { return }
                    self.handleTranscription(event)
                }
                guard let self, self.phase == .listening, self.listeningID == attemptID else { return }
                if !self.isFinalizingTranscription { self.setCaptureLive(true) }
                self.noteTranscript()
            } catch {
                guard let self, self.phase == .listening, self.listeningID == attemptID else { return }
                if error is SpeechPrivacyRequirements.MissingUsageDescription {
                    self.handleMicrophoneSetupFailure(error)
                } else if stt is any BufferedConversationSpeechProviding {
                    // Network setup is managed asynchronously by the buffered
                    // stream. A thrown start here is a capture/setup failure,
                    // not evidence that ElevenLabs is unavailable.
                    self.handleTranscriptionFailure(error.localizedDescription, allowStartupFallback: false)
                } else {
                    self.handleTranscriptionFailure(error.localizedDescription)
                }
            }
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func handleTranscription(_ event: SpeechService.TranscriptionEvent) {
        guard phase == .listening else { return }
        switch event {
        case .connectionReady:
            if sttProviderID == "elevenlabs" { cloudConnectedThisConversation = true }
        case .recovery(let message):
            transcriptionRecovery = message
            noteTranscript()
        case .partial(let text):
            if sttProviderID == "elevenlabs", !text.isEmpty { cloudConnectedThisConversation = true }
            micFailureCount = 0
            if !isFinalizingTranscription { setCaptureLive(true) }
            // Recognisers re-send identical partials. Scribe repeats the open
            // segment's about once a second for as long as audio arrives,
            // silence included.
            let changed = partialText != text
            if changed { partialText = text }
            // In a command session a repeat is not the person speaking: it is
            // the recogniser saying a further second held nothing new, and it
            // is what ends the sentence (VoiceSendPolicy.commandToRun). So it
            // is counted, and must not restart the clock. Ordinary voice mode
            // keeps counting every report as activity: its closing phrase
            // needs only 0.7 seconds, which fits between repeats, and its
            // timings are tuned around that.
            if isCommandSession {
                // New WORDS, not new punctuation: the recogniser re-punctuates
                // and re-capitalises what it already had, and that is not the
                // person saying more.
                let words = VoiceSendPolicy.words(text)
                if words != lastPartialWords {
                    lastPartialWords = words
                    unchangedRepeats = 0
                    noteTranscript()
                } else if !words.isEmpty {
                    unchangedRepeats += 1
                }
            } else {
                noteTranscript()
            }
        case .committed(let text):
            if sttProviderID == "elevenlabs" { cloudConnectedThisConversation = true }
            micFailureCount = 0
            if !isFinalizingTranscription { setCaptureLive(true) }
            if !text.isEmpty {
                committedText = committedText.isEmpty ? text : committedText + " " + text
            }
            if !partialText.isEmpty { partialText = "" }
            unchangedRepeats = 0
            lastPartialWords = ""
            noteTranscript()
        case .audioLevel(let rms):
            guard !isFinalizingTranscription else { return }
            let stamp = currentTime
            lastAudioFrameAt = stamp
            if rms > loudestSinceListening { loudestSinceListening = rms }
            // Audio is flowing, so the engine is genuinely up — this is the
            // most reliable proof of that we get.
            setCaptureLive(true)
            let threshold = max(Self.minSpeechRms, noiseFloor * 3)
            if rms <= threshold {
                // Quiet frame — this is the room. Fall fast so a lull
                // re-baselines quickly.
                noiseFloor += (rms - noiseFloor) * 0.25
            } else if stamp - lastTranscriptAt >= Self.noiseAdaptDelay {
                // Loud, but the recognizer has produced nothing for a while:
                // a fan, a road, a television. Absorb it slowly so a noisy room
                // still reaches a send.
                noiseFloor += (rms - noiseFloor) * 0.002
            }
            // The third case — loud WHILE words are arriving — deliberately
            // leaves the floor alone. It used to adapt on every loud frame, so
            // a long utterance fed the user's own voice into the floor until
            // `noiseFloor * 3` overtook their speaking level and they stopped
            // counting as speech. Modelled: 10.4 s at an rms of 0.08, and only
            // 5.6 s for a quiet speaker. Past that the silence window expired
            // mid-sentence and sent — truncating exactly the long, unhurried
            // utterances it was widened to protect.
            guard !ambientBusy else { return }
            if rms > threshold {
                lastVoiceActivityAt = stamp
                lastVoiceEnergyAt = stamp
            }
        case .error(let message):
            handleTranscriptionFailure(message)
        case .audioGap(let message):
            handleTranscriptionFailure(message, allowStartupFallback: false)
        case .ended:
            guard !isFinalizingTranscription else { return }
            if sttProvider is any BufferedConversationSpeechProviding {
                handleTranscriptionFailure("Recording stopped before all audio was transcribed. Some speech may be missing.", allowStartupFallback: false)
                return
            }
            // Engine ended on its own while we still want the mic — restart,
            // preserving whatever the user already said. The mic is down for
            // the whole restart (a token mint plus a WS handshake, on
            // ElevenLabs), which is emphatically not the user falling silent.
            // Logged as a warning because this is the path that produces a
            // "it dropped and came back a few seconds later" with nothing
            // wrong on screen: no error, no notice, just a dead mic for a
            // 300ms backoff plus a token mint and a WS handshake. It ran
            // completely silently until now.
            voiceDiagnostic("[VOICE] STT engine ended on its own — restarting provider=\(sttProviderID) keptText=\(!(committedText.isEmpty && partialText.isEmpty))", level: .warn)
            setCaptureLive(false, reason: "engine-ended")
            let endedID = listeningID
            Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                guard let self, self.phase == .listening, self.listeningID == endedID else {
                    // The attempt was superseded (a send, a stop, a newer
                    // restart). Worth a line: it is the difference between
                    // "restart never happened" and "restart was overtaken".
                    voiceDiagnostic("[VOICE] STT restart abandoned — attempt superseded")
                    return
                }
                self.beginListening(keepText: true)
            }
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func handleTranscriptionFailure(_ message: String, allowStartupFallback: Bool = true) {
        isFinalizingTranscription = false
        transcriptionRecovery = nil
        setCaptureLive(false, reason: "stt-error")
        let failedProvider = sttProvider as? any NativeSpeechProviding
        voiceDiagnostic("[VOICE] STT failure provider=\(failedProvider?.id ?? "unknown") cloudConnected=\(cloudConnectedThisConversation) audioGap=\(!allowStartupFallback)", level: .error)
        nerror("[VOICE] STT error provider=\(failedProvider?.id ?? "unknown"): \(message)")
        micFailureCount += 1
        if allowStartupFallback, !sttFellBack, !cloudConnectedThisConversation, failedProvider?.id == "elevenlabs" {
            if !partialText.isEmpty {
                committedText = committedText.isEmpty ? partialText : committedText + " " + partialText
                partialText = ""
            }
            sttFellBack = true
            sttProvider = sttFallback ?? AppleSpeechProvider()
            sttProviderID = (sttProvider as? any NativeSpeechProviding)?.id ?? "unknown"
            microphoneWarning = "ElevenLabs could not start. Using Apple dictation for this conversation. Please repeat anything said while connecting."
            showNotice("ElevenLabs unavailable at startup — using Apple dictation")
            voiceDiagnostic("[VOICE] STT startup fallback: Apple on-device dictation")
        } else if failedProvider?.id == "elevenlabs" {
            // The provider has exhausted buffered recovery or lost capture.
            // Pause explicitly; never swap engines or auto-send partial text.
            if !partialText.isEmpty {
                committedText = committedText.isEmpty ? partialText : committedText + " " + partialText
                partialText = ""
            }
            pausedFrom = .listening
            phase = .paused
            microphoneWarning = message + " Transcription is paused. Review the saved text, then resume and repeat anything missing."
            voiceDiagnostic("[VOICE] STT recovery exhausted — paused without changing provider", level: .warn)
        } else if micFailureCount >= 5 {
            stop()
        } else {
            showNotice("Transcription interrupted: \(message)")
        }
        // Invalidate the attempt via the phase change above BEFORE stopping:
        // a provider may synchronously emit `.ended` from stopTranscription.
        failedProvider?.stopTranscription()
    }

    private func noteTranscript() {
        let stamp = currentTime
        lastTranscriptAt = stamp
        lastVoiceActivityAt = stamp
    }

    /// Publishes capture state on the edges only. The `.audioLevel` path sets
    /// this ~12 times a second, and `captureLive` is `@Published` on a
    /// controller that `AgentView.body` observes — an unguarded write would
    /// re-render the view hosting the WKWebView at buffer rate.
    ///
    /// The false→true edge is the "you can talk now" moment, so it also fires
    /// a haptic: hands-free means not watching the screen for the cue.
    private func setCaptureLive(_ live: Bool, reason: String = "unspecified") {
        guard captureLive != live else { return }
        captureLive = live
        // Edge-gated, so this costs ~2 lines per turn — and it is the most
        // useful pair in the buffer. The `after=` on the up edge is exactly
        // the "dropped for a few seconds" number; `reason` on the down edge
        // separates an expected mic close (sending, speaking, pause) from an
        // engine that fell over. Provider is named because an ElevenLabs
        // socket dying and Apple's engine restarting are indistinguishable
        // from the UI.
        if live {
            let downMs = micDownAt > 0 ? Int((Self.now - micDownAt) * 1000) : 0
            voiceDiagnostic("[VOICE] mic UP provider=\(sttProviderID) down=\(downMs)ms")
            announceMicLive()
        } else {
            micDownAt = Self.now
            voiceDiagnostic("[VOICE] mic DOWN provider=\(sttProviderID) reason=\(reason)")
        }
    }

    /// The "you can talk now" cue, on both channels.
    ///
    /// A haptic alone is the wrong instrument for a hands-free mode: it only
    /// lands if the phone is actually in your hand, and it does not exist at
    /// all on macOS — so the Mac had no go-live cue whatsoever. The chime
    /// reaches you through whatever the audio route already is, AirPods
    /// included, which is where a hands-free listener's attention is.
    ///
    /// Safe to play into a live mic. The conversation session runs
    /// `.voiceChat`, which has echo cancellation, and the send decision cannot
    /// trip on the tone regardless: `evaluateSilence` bails while the
    /// transcript is empty, which it always is the moment capture opens.
    private func announceMicLive() {
        guard playsSystemCues else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // 1113 is the system "begin recording" tone — the one Voice Memos
        // uses to mean exactly this.
        AudioServicesPlaySystemSound(1113)
        #elseif os(macOS)
        NSSound(named: "Tink")?.play()
        #endif
    }

    /// Polls the send decision rather than arming a one-shot timer per
    /// transcript event. A one-shot cannot represent "the mic went down at
    /// t+0.4 and came back at t+2.1" — it just fires at t+1.8 into the gap.
    private func startSilenceTicker() {
        silenceTicker?.cancel()
        silenceTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.evaluateSilence()
            }
        }
    }

    /// Auto-send once the user has actually stopped talking. Every guard here
    /// is a state that previously looked like silence and sent mid-sentence.
    func evaluateSilence() {
        guard phase == .listening, captureLive, !ambientBusy,
              !isFinalizingTranscription, transcriptionRecovery == nil else { return }
        // Queued agent speech held while the mic heard brief noise (with no
        // transcript words) drains as soon as the mic returns to quiet.
        if !agentSpeechQueue.isEmpty, !userIsSpeaking {
            reopenMicAfterQueue = true
            leaveListeningForAgent()
            drainAgentSpeechQueue()
            listenAfterAgentSpeech()
            return
        }
        let text = (committedText + " " + partialText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let stamp = currentTime
        // A command session ends a sentence on a pause alone, whatever the
        // voice chat preference says: nobody should have to say a closing
        // phrase after "go back to my chats".
        let message = isCommandSession
            ? VoiceSendPolicy.commandToRun(
                text: text,
                quietFor: stamp - lastVoiceActivityAt,
                wordsUnchangedFor: stamp - lastTranscriptAt,
                unchangedRepeats: unchangedRepeats,
                audioIsFresh: stamp - lastAudioFrameAt < 0.5)
            : VoiceSendPolicy.messageToSend(
                mode: sendMode, text: text,
                quietFor: stamp - lastVoiceActivityAt,
                transcriptIdleFor: stamp - lastTranscriptAt,
                audioIsFresh: stamp - lastAudioFrameAt < 0.5)
        guard let message else { return }
        if isCommandSession {
            // The numbers behind every ending, because "it cut me off" and "it
            // never sends" are both settled by reading them, and neither can
            // be reproduced without a voice.
            voiceDiagnostic("[VOICE] command ended repeats=\(unchangedRepeats) "
                + "unchangedMs=\(Int((stamp - lastTranscriptAt) * 1000)) "
                + "quietMs=\(Int((stamp - lastVoiceActivityAt) * 1000)) "
                + "floor=\(String(format: "%.4f", noiseFloor)) peak=\(String(format: "%.4f", loudestSinceListening)) "
                + "unfinished=\(VoiceSendPolicy.looksUnfinished(message)) chars=\(message.count)")
        }
        sendUtterance(message: message)
    }

    // MARK: - Sending + thinking

    private func sendUtterance(message: String? = nil, flushSpeech: Bool = true) {
        guard !isFinalizingTranscription else { return }
        let raw = (committedText + " " + partialText).trimmingCharacters(in: .whitespacesAndNewlines)
        // Explicit taps still work without the command. Only an automatic
        // command send removes its closing phrase; manual sends preserve text.
        let text = message ?? raw
        guard !text.isEmpty || (flushSpeech && transcriptionRecovery != nil),
              bridge != nil || submitVoiceMessage != nil else { return }
        if flushSpeech, #available(iOS 26.0, macOS 26.0, *),
           let provider = sttProvider as? any BufferedConversationSpeechProviding {
            let attempt = listeningID
            let stripCommand = message != nil && sendMode == .sendCommand && !isCommandSession
            isFinalizingTranscription = true
            setCaptureLive(false, reason: "send-drain")
            Task { @MainActor [weak self] in
                do {
                    try await provider.finishBufferedTranscription()
                    guard let self, self.phase == .listening, self.listeningID == attempt else { return }
                    self.isFinalizingTranscription = false
                    self.transcriptionRecovery = nil
                    // Every recorded frame is now acknowledged, so the committed
                    // text is the whole utterance. Any partial still showing is
                    // stale — a late copy of text already committed — and
                    // appending it sent "A. Send command. A".
                    self.partialText = ""
                    let finalText = self.committedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !finalText.isEmpty else {
                        self.pausedFrom = .listening
                        self.phase = .paused
                        provider.stopTranscription()
                        self.microphoneWarning = "No speech was recognised. Tap to resume and try again."
                        return
                    }
                    if stripCommand {
                        guard let body = VoiceSendPolicy.messageBeforeCommand(finalText) else {
                            // A partial may have guessed "send command". The
                            // final result is authoritative; keep listening.
                            self.listeningID = nil
                            provider.stopTranscription()
                            self.beginListening(keepText: true)
                            return
                        }
                        self.submitFinalUtterance(body)
                    } else {
                        self.submitFinalUtterance(finalText)
                    }
                } catch {
                    guard let self, self.phase == .listening, self.listeningID == attempt else { return }
                    self.handleTranscriptionFailure(error.localizedDescription)
                }
            }
            return
        }
        submitFinalUtterance(text)
    }

    private func submitFinalUtterance(_ text: String) {
        guard !text.isEmpty, bridge != nil || submitVoiceMessage != nil else { return }
        setCaptureLive(false, reason: "send")
        // Invalidate capture callbacks before stopping the provider, which may
        // synchronously deliver a final result or .ended during shutdown.
        phase = .sending
        if #available(iOS 26.0, macOS 26.0, *) {
            (sttProvider as? any NativeSpeechProviding)?.stopTranscription()
        }
        baselineIds = Set(bridge?.nativeChat.messages.map(\.id) ?? [])
        // Sent while the agent works, the message steers the running task:
        // the turn will not end on its answer (VoiceSteerExchange).
        let steering = agentRunning
        Task { @MainActor [weak self] in
            guard let self, self.phase == .sending else { return }
            var text = text
            // A read-back is local playback even in ordinary hands-free mode.
            // Resolve it before a command model or agent sees the words.
            if let reader = RipulVoiceModeRequest.readBack {
                let utterance = VoiceSendPolicy.messageBeforeCommand(text) ?? text
                let response = await reader(utterance)
                guard self.phase == .sending else { return }
                if let response {
                    self.committedText = ""
                    self.partialText = ""
                    self.speak(response, prepared: true)
                    return
                }
            }
            if let router = self.commandRouter {
                // The closing phrase, said out of habit, is not part of the
                // command.
                text = VoiceSendPolicy.messageBeforeCommand(text) ?? text
                let outcome = await router(text)
                guard self.phase == .sending else { return }
                switch outcome {
                case .ran(let notice):
                    // The app doing the thing is the confirmation; the cue is
                    // for when nobody is looking.
                    self.playSendAccepted()
                    self.committedText = ""
                    self.partialText = ""
                    if let notice { self.showNotice(notice) } else { self.beginListening(keepText: false) }
                    return
                case .sent:
                    // The host may have opened another chat to send it. What
                    // is there now is not the reply; only what comes after is.
                    self.baselineIds = Set(self.bridge?.nativeChat.messages.map(\.id) ?? [])
                    self.enterThinking()
                    return
                case .finished:
                    self.stop()
                    return
                case .forAgent:
                    break
                }
            }
            let ok: Bool
            if let submit = self.submitVoiceMessage { ok = await submit(text) }
            else { ok = await self.bridge?.submitMessage(text, modality: "voice") ?? false }
            guard self.phase == .sending else { return }
            if ok {
                self.steer.sent(whileAgentRunning: steering && self.commandRouter == nil)
                self.enterThinking()
            } else {
                self.showNotice("Send failed")
            }
        }
    }

    private func enterThinking() {
        replyWaitTask?.cancel(); replyWaitTask = nil
        phase = .thinking
        // The user just submitted a new turn: keep the mic shut while waiting
        // on the active agent, even if queued speech arrived while listening.
        reopenMicAfterQueue = false
        lastSpokenSpeakerKey = nil
        VoiceModeCoordinator.shared.markTurnStarted()
        thinkingSeconds = 0
        lastRoundupSecond = 0
        lastNarrationSecond = 0
        roundupStepBaseline = 0
        clearAmbientState()
        narratedMessageIds = []
        narrationQueue = []
        // Acknowledge that the message went in — silence after sending is the
        // most disorienting moment of a voice session.
        playSendAccepted()
        startThinkingTicker()
        // Any agent speech held while the user was speaking drains now in FIFO order.
        if !agentSpeechQueue.isEmpty {
            drainAgentSpeechQueue()
        }
    }

    private func startThinkingTicker() {
        thinkingTicker?.cancel()
        thinkingTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled, let self, self.phase == .thinking else { return }
                self.thinkingSeconds += 1
                self.pumpNarration()
                self.maybeSpeakRoundup()
            }
        }
    }

    /// Convenience wrapper for callers and tests without caller chat metadata.
    @discardableResult
    func handleAgentSpeech(_ text: String, answer: Bool = false) -> VoiceSpeechDelivery {
        handleAgentSpeech(VoiceAgentSpeech(text: text, answer: answer))
    }

    /// Speech an agent authored via the `speak` tool.
    ///
    /// Invariants:
    /// 1. Never plays TTS while `phase == .listening` (mic open) — either holds
    ///    the utterance in the FIFO queue while the user is speaking, or closes
    ///    the idle mic first and reopens it once the queue drains.
    /// 2. Never cuts off another agent's `speak` call — concurrent or back-to-back
    ///    calls serialize in FIFO order (canned client round-ups may still be
    ///    preempted by real agent speech).
    /// 3. Turn state (`spokeThisTurn`, `steer`, `narrationQueue`) is updated only
    ///    for the chat owning this voice session; background chats queue with a
    ///    spoken attribution prefix ("From <title>: …").
    @discardableResult
    func handleAgentSpeech(_ speech: VoiceAgentSpeech) -> VoiceSpeechDelivery {
        guard isActive else { return .notListening }
        let fromActiveChat = isFromActiveChat(speech.callerChatId)

        if fromActiveChat {
            // Only attribute turn-level narration when the active chat is
            // mid-turn (not a stray pre-turn utterance held while the user is
            // dictating a brand-new message).
            if phase == .thinking || phase == .sending || steer.listeningMidTask
                || (phase == .paused && pausedFrom == .thinking) {
                VoiceModeCoordinator.shared.markSpokeThisTurn()
            }
            // The active agent has taken over narration for this turn; drop
            // client-side prose guesses rather than reading them twice.
            narrationQueue.removeAll()
            lastNarrationSecond = thinkingSeconds
            if steer.agentSpoke(answer: speech.answer, agentRunning: agentRunning) {
                reopenMicAfterQueue = true
            }
        }

        enqueueAgentSpeech(QueuedAgentSpeech(speech: speech, fromActiveChat: fromActiveChat))

        switch phase {
        case .listening:
            reopenMicAfterQueue = true
            if userIsSpeaking {
                return .queued("Queued until the user finishes speaking.")
            }
            leaveListeningForAgent()
            drainAgentSpeechQueue()
            listenAfterAgentSpeech()
            return .spoken

        case .sending:
            return .queued("Queued behind outgoing message.")

        case .paused:
            if pausedFrom == .listening { reopenMicAfterQueue = true }
            return .queued("Queued while voice conversation is paused.")

        case .speaking:
            return .queued("Queued behind current speech.")

        case .notice:
            reopenMicAfterQueue = true
            return .queued("Queued behind status notice.")

        case .thinking:
            if ambientBusy {
                if activeAgentSpeech != nil {
                    // Another agent-authored utterance is already playing or
                    // synthesizing: keep strict FIFO order without cutting it off.
                    if reopenMicAfterQueue, replyWaitTask == nil { listenAfterAgentSpeech() }
                    return .queued("Queued behind current agent speech.")
                }
                // Preempt canned client-side round-up / prose filler with real
                // agent speech.
                stopAmbientSpeech()
            }
            drainAgentSpeechQueue()
            if reopenMicAfterQueue { listenAfterAgentSpeech() }
            return .spoken

        case .inactive:
            return .notListening
        }
    }

    private func enqueueAgentSpeech(_ item: QueuedAgentSpeech) {
        if agentSpeechQueue.count >= Self.maxQueuedAgentSpeech {
            agentSpeechQueue.removeFirst()
        }
        agentSpeechQueue.append(item)
    }

    private func activeChatIdentifiers() -> Set<String> {
        if let probed = activeChatIdProbe?() { return probed }
        guard let bridge else { return [] }
        var ids = Set<String>()
        if let current = bridge.currentSourceChatId, !current.isEmpty {
            ids.insert(current)
            if let canonical = bridge.canonicalHostChatId(for: current), !canonical.isEmpty {
                ids.insert(canonical)
            }
        }
        if let active = bridge.activeSession {
            if !active.id.isEmpty { ids.insert(active.id) }
            if !active.sourceChatId.isEmpty { ids.insert(active.sourceChatId) }
            if let host = active.hostChatId, !host.isEmpty { ids.insert(host) }
        }
        return ids
    }

    private func isFromActiveChat(_ callerChatId: String?) -> Bool {
        guard let caller = callerChatId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !caller.isEmpty else {
            return true
        }
        let activeIds = activeChatIdentifiers()
        // When the controller has no chat identity (e.g. standalone/unbridged),
        // treat the utterance as belonging to this session.
        guard !activeIds.isEmpty else { return true }
        return activeIds.contains(caller)
    }

    private func resolveCallerTitle(for speech: VoiceAgentSpeech) -> String? {
        if let clean = VoiceSpeechAttribution.cleanTitle(speech.callerTitle) {
            return clean
        }
        guard let callerId = speech.callerChatId, !callerId.isEmpty else { return nil }
        if let lookedUp = chatTitleLookup?(callerId),
           let clean = VoiceSpeechAttribution.cleanTitle(lookedUp) {
            return clean
        }
        if let session = bridge?.sessions.first(where: {
            $0.id == callerId || $0.sourceChatId == callerId || $0.hostChatId == callerId
        }), let clean = VoiceSpeechAttribution.cleanTitle(session.displayName) {
            return clean
        }
        return nil
    }

    private func drainAgentSpeechQueue() {
        guard phase == .thinking, !ambientBusy, !agentSpeechQueue.isEmpty else { return }
        let next = agentSpeechQueue.removeFirst()
        activeAgentSpeech = next
        let attributed = VoiceSpeechAttribution.spokenText(
            for: next.speech,
            fromActiveChat: next.fromActiveChat,
            resolvedTitle: next.fromActiveChat ? nil : resolveCallerTitle(for: next.speech),
            previousSpeakerKey: lastSpokenSpeakerKey
        )
        lastSpokenSpeakerKey = attributed.speakerKey
        speakAmbient(attributed.text, force: true)
    }

    private func finishAmbientUtterance() {
        ambientBusy = false
        ambientPlaybackLive = false
        activeAgentSpeech = nil
        if phase == .thinking, !agentSpeechQueue.isEmpty {
            drainAgentSpeechQueue()
            return
        }
        if agentSpeechQueue.isEmpty {
            lastSpokenSpeakerKey = nil
        }
        if phase == .thinking, reopenMicAfterQueue, replyWaitTask == nil {
            listenAfterAgentSpeech()
        }
    }

    /// Close the mic so the agent can be heard; `listenAfterAgentSpeech`
    /// opens it again. Phase first: it invalidates capture callbacks before
    /// the provider, stopping, delivers its last events.
    private func leaveListeningForAgent() {
        setCaptureLive(false, reason: "agent-speech")
        lastVoiceEnergyAt = 0
        phase = .thinking
        if #available(iOS 26.0, macOS 26.0, *) {
            (sttProvider as? any NativeSpeechProviding)?.stopTranscription()
        }
        partialText = ""
        committedText = ""
    }

    /// "Sent, and it's working" — the bookend to `announceMicLive()`.
    ///
    /// This used to be a spoken phrase drawn at random from a small list ("On
    /// it.", "Okay, give me a minute."). Two problems. It read as contrived,
    /// because it was: canned filler rotating to disguise the fact that it is
    /// always the same event. And it overclaimed — "just handling that" implies
    /// the request was understood, when the only thing that has actually
    /// happened is a successful submit.
    ///
    /// A tone claims nothing, lands in a fraction of the time, and pairs with
    /// the mic-live cue into a two-tone language: rising = your turn to talk,
    /// falling = got it, working. Deliberately the record-stop tone, so the two
    /// are heard as a matched pair rather than two unrelated noises.
    private func playSendAccepted() {
        guard playsSystemCues else { return }
        #if os(iOS)
        AudioServicesPlaySystemSound(1114)
        #elseif os(macOS)
        NSSound(named: "Pop")?.play()
        #endif
    }

    /// Reads the agent's in-flight prose aloud as it arrives.
    ///
    /// A turn used to be silent between the send ack and the completion: the
    /// "here's what I found, now doing X" messages an agent emits while it
    /// works were added to the chat and never voiced, so the only thing a
    /// listener heard during a multi-minute run was a canned step count. They
    /// are now queued and spoken in arrival order.
    ///
    /// Safe to speak on sight: prose crosses the bridge as a complete `add`
    /// with its full `content` (only `thinking` streams in deltas), so there
    /// is no half-written sentence to catch.
    ///
    /// Skipped entirely when the agent is narrating deliberately through the
    /// `speak` tool — that is a purpose-written voice track, and reading its
    /// prose on top would say everything twice.
    private func pumpNarration() {
        guard phase == .thinking, !VoiceModeCoordinator.shared.spokeThisTurn else { return }
        for message in newProseRows() where !narratedMessageIds.contains(message.id) {
            narratedMessageIds.insert(message.id)
            if let spoken = Self.narrationText(for: message.content) {
                narrationQueue.append(spoken)
                // Only audible narration silences the fallback round-up. A
                // message that sanitized away to nothing produced no speech,
                // so it must not buy silence.
                lastNarrationSecond = thinkingSeconds
            }
        }
        guard !ambientBusy, activeAgentSpeech == nil, agentSpeechQueue.isEmpty, !narrationQueue.isEmpty else { return }
        speakAmbient(narrationQueue.removeFirst())
    }

    /// Occasional spoken progress during long turns — deliberately NOT one
    /// per tool call: first round-up after ~30 s, then every ~45 s, and only
    /// when new steps actually happened since the last one.
    private func maybeSpeakRoundup() {
        // Suppressed by RECENT narration, not by any narration. This gate used
        // to be a pair of whole-turn latches (`spokeThisTurn`, `narratedThisTurn`)
        // that, once set, stayed set: one sentence written at second five bought
        // silence for the remaining four minutes of a long turn. That is exactly
        // the disorienting dead air the round-up exists to fill — and the fallback
        // was disabled precisely when it was needed most. So the agent has to
        // have gone quiet for a full interval before the count speaks up.
        let interval = lastRoundupSecond == 0 ? 30 : 45
        guard thinkingSeconds - lastRoundupSecond >= interval else { return }
        guard thinkingSeconds - lastNarrationSecond >= interval else { return }
        let steps = newStepRows()
        guard steps.count > roundupStepBaseline else { return }
        lastRoundupSecond = thinkingSeconds
        roundupStepBaseline = steps.count
        // Count only, never the step's name. A row's `label`/`method` is a tool
        // identifier written to be read on a screen — "Bash", "mcp__ripul_tools
        // __host_browser_run_js" — and speaking it aloud produces noise rather
        // than progress. This phrase is the fallback for an agent that isn't
        // narrating; how far along it is, is the whole of what it can honestly
        // convey.
        guard activeAgentSpeech == nil, agentSpeechQueue.isEmpty else { return }
        let noun = steps.count == 1 ? "step" : "steps"
        speakAmbient("Still working. \(steps.count) \(noun) so far.")
    }

    /// Tool/step rows for this turn: new since send, no prose content.
    private func newStepRows() -> [NativeChatMessage] {
        guard let bridge else { return [] }
        return bridge.nativeChat.messages.filter { message in
            message.role == .assistant
                && message.content.isEmpty
                && message.askUser == nil
                && !baselineIds.contains(message.id)
        }
    }

    /// Speaks without touching phase (used during .thinking). Skipped when a
    /// previous ambient utterance is still playing; the reply speak path
    /// preempts ambient speech outright.
    private func stopAmbientSpeech() {
        clearAmbientState()
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        (ttsProvider as? any NativeSpeechProviding)?.stopSpeaking()
    }

    /// Forget ambient speech without touching the players — for callers that
    /// have already stopped them, or are about to start a readout over them.
    /// Bumping the generation keeps a stale utterance's callbacks out.
    private func clearAmbientState() {
        ambientGeneration += 1
        ambientBusy = false
        ambientPlaybackLive = false
        ambientPaused = false
        activeAgentSpeech = nil
    }

    /// Run the stop-word listener exactly while something is audibly playing
    /// and the user has opted in. Called from every flag it depends on, so a
    /// transition can't leave the mic open: `beginListening` sets `.listening`
    /// before it reconfigures the session for capture, and this stops the
    /// listener at that assignment.
    private func refreshStopListener() {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        let wanted = SpeechPreferences.sayStopToInterrupt
            && ((phase == .speaking && playbackLive) || (phase == .thinking && ambientPlaybackLive))
        if wanted, stopListener == nil { stopListener = StopWordListener() }
        guard let listener = stopListener as? StopWordListener else { return }
        if wanted, !listener.isRunning {
            // Heard "stop": exactly what a tap does — a readout ends and the
            // mic opens; the agent's own speech is skipped.
            listener.start(speaking: spokenNow) { [weak self] in self?.handleTap() }
        } else if !wanted, listener.isRunning {
            listener.stop()
        }
    }

    private func speakAmbient(_ text: String, force: Bool = false) {
        // Hard invariant: never play TTS while the microphone is capturing, or
        // the phone will transcribe its own speaker audio.
        guard #available(iOS 26.0, macOS 26.0, *), phase != .listening, force || !ambientBusy else { return }
        VoiceAudioSession.conversationPlayback()
        spokenNow = text
        ambientGeneration += 1
        let generation = ambientGeneration
        ambientBusy = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let done: @MainActor () -> Void = { [weak self] in
                guard let self, self.ambientGeneration == generation else { return }
                self.finishAmbientUtterance()
            }
            // `speak` returns once audio has started. A skip or pause that
            // landed during synthesis could not reach a player that did not
            // exist yet, so it is applied here, to the clip just begun.
            let began: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                guard self.ambientGeneration == generation else {
                    if !self.ambientBusy, self.phase != .speaking { self.stopAmbientSpeech() }
                    return
                }
                self.ambientPlaybackLive = true
                if self.ambientPaused { self.pauseAllSpeech() }
            }
            do {
                guard let tts = self.ttsProvider as? any NativeSpeechProviding else {
                    throw CocoaError(.featureUnsupported)
                }
                try await tts.speak(text: text, voiceId: nil,
                                    modelId: SpeechPreferences.ttsModelId(for: .acknowledgement), onPlaybackEnd: done)
                began()
            } catch {
                guard self.ambientGeneration == generation else { return }
                nerror("[VOICE] ambient TTS failed: \(error.localizedDescription)")
                self.finishAmbientUtterance()
            }
        }
    }

    /// Open the mic once all queued/playing agent utterances have finished,
    /// or we'd transcribe our own speaker. A skip advances through the queue
    /// and reopens the mic once the last item ends.
    private func listenAfterAgentSpeech() {
        replyWaitTask?.cancel()
        replyWaitTask = Task { @MainActor [weak self] in
            do {
                let finished = try await VoiceReplyWait.untilPlaybackEnds { [weak self] in
                    guard let self, self.isActive, self.phase == .thinking else { return false }
                    if !self.ambientBusy, !self.agentSpeechQueue.isEmpty {
                        self.drainAgentSpeechQueue()
                    }
                    return self.ambientBusy || !self.agentSpeechQueue.isEmpty
                }
                if !finished {
                    self?.agentSpeechQueue.removeAll()
                    self?.stopAmbientSpeech()
                }
            } catch { return }
            guard !Task.isCancelled, let self, self.phase == .thinking,
                  !self.ambientBusy, self.agentSpeechQueue.isEmpty else { return }
            self.reopenMicAfterQueue = false
            self.replyWaitTask = nil
            // Reopening while the task runs: what the agent says or writes
            // from here belongs to the task, so its end is handled as a turn
            // ends today (spoken, or the written reply read). Done after the
            // speech, so a task ending mid-answer doesn't read over it.
            if self.steer.listeningMidTask { VoiceModeCoordinator.shared.markTurnStarted() }
            self.beginListening(keepText: false)
        }
    }

    func handleRunningChange(_ running: Bool) {
        let wasRunning = lastRunning
        lastRunning = running
        // Note: awaitingInput (permission prompts) keeps isAgentRunning true,
        // so this edge only fires on genuine turn completion.
        guard wasRunning, !running else { return }
        // The task a spoken message steered has ended while the mic was open
        // again: end it as a turn ends today, unless the user is mid-sentence
        // (what they are saying will start a turn of its own).
        if steer.taskEnded(), phase == .listening {
            guard !userIsSpeaking else { return }
            leaveListeningForAgent()
        }
        if phase == .paused, pausedFrom == .thinking {
            // The agent answered through `speak`: there is no written reply to
            // read, and resume finishes whatever the pause froze.
            if VoiceModeCoordinator.shared.spokeThisTurn { return }
            // Finished while frozen: capture the reply quietly; resume speaks it.
            replyWaitTask?.cancel()
            replyWaitTask = Task { @MainActor [weak self] in
                for _ in 0..<10 {
                    guard !Task.isCancelled, let self, self.phase == .paused else { return }
                    if let reply = self.findNewReply() {
                        self.pendingReply = reply
                        return
                    }
                    do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                }
            }
            return
        }
        guard phase == .thinking else { return }
        // Tier 1: the agent narrated the answer itself via the `speak` tool
        // (the tool description asks it to close with the answer). Reading
        // the written reply on top of that would say everything twice.
        if VoiceModeCoordinator.shared.spokeThisTurn {
            listenAfterAgentSpeech()
            return
        }

        // Tiers 2 and 3: no agent-authored speech this turn — fall back to
        // reading the completion (preferring a <spoken> lead if one exists).
        replyWaitTask?.cancel()
        replyWaitTask = Task { @MainActor [weak self] in
            // Forwarding may deliver the reply moments after the flag flips.
            for _ in 0..<10 {
                guard !Task.isCancelled, let self, self.phase == .thinking else { return }
                if let reply = self.findNewReply() {
                    // Do not cut off an in-flight or queued agent `speak` call
                    // (for example, a background agent announcing a completion).
                    if self.activeAgentSpeech != nil || !self.agentSpeechQueue.isEmpty {
                        do {
                            let finished = try await VoiceReplyWait.untilPlaybackEnds { [weak self] in
                                guard let self, self.isActive, self.phase == .thinking else { return false }
                                if !self.ambientBusy, !self.agentSpeechQueue.isEmpty {
                                    self.drainAgentSpeechQueue()
                                }
                                return self.activeAgentSpeech != nil || !self.agentSpeechQueue.isEmpty
                            }
                            if !finished {
                                self.agentSpeechQueue.removeAll()
                                self.stopAmbientSpeech()
                            }
                        } catch { return }
                        guard !Task.isCancelled, self.phase == .thinking else { return }
                    }
                    self.speak(reply)
                    return
                }
                do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            }
            guard !Task.isCancelled, let self, self.phase == .thinking else { return }
            guard self.narratedThisTurn || self.activeAgentSpeech != nil || !self.agentSpeechQueue.isEmpty else {
                self.showNotice("Turn finished (no reply text)")
                return
            }
            // Everything this turn was already read aloud as it arrived (or a
            // background agent is finishing its queued speech). Let all
            // playback finish before reopening the mic, or we'd transcribe our
            // own speaker.
            do {
                let finished = try await VoiceReplyWait.untilPlaybackEnds { [weak self] in
                    guard let self, self.isActive, self.phase == .thinking else { return false }
                    if !self.ambientBusy, !self.agentSpeechQueue.isEmpty {
                        self.drainAgentSpeechQueue()
                    }
                    let pending = self.ambientBusy || !self.agentSpeechQueue.isEmpty || !self.narrationQueue.isEmpty
                    if pending, self.activeAgentSpeech == nil, self.agentSpeechQueue.isEmpty {
                        self.pumpNarration()
                    }
                    return pending
                }
                if !finished {
                    self.agentSpeechQueue.removeAll()
                    self.narrationQueue.removeAll()
                    self.stopAmbientSpeech()
                }
            } catch { return }
            guard !Task.isCancelled, self.phase == .thinking else { return }
            self.beginListening(keepText: false)
        }
    }

    /// Assistant prose added since send, oldest first. The mirror of
    /// `newStepRows()`, which selects the content-*less* tool rows. Question
    /// cards (askUser with options) are excluded — those need the screen.
    private func newProseRows() -> [NativeChatMessage] {
        guard let bridge else { return [] }
        return bridge.nativeChat.messages.filter { message in
            message.role == .assistant
                && !message.content.isEmpty
                && message.askUser == nil
                && !baselineIds.contains(message.id)
        }
    }

    /// Newest assistant prose that wasn't present at send time AND hasn't
    /// already been read aloud as progress narration. Without the second
    /// clause, a closing message the pump happened to catch a beat before the
    /// turn ended would be spoken twice.
    private func findNewReply() -> String? {
        newProseRows().last(where: { !narratedMessageIds.contains($0.id) })?.content
    }

    // MARK: - Speaking

    private func speak(_ text: String, prepared: Bool = false) {
        guard #available(iOS 26.0, macOS 26.0, *) else {
            beginListening(keepText: false)
            return
        }
        phase = .speaking
        // Preempt any in-flight ambient ack/round-up.
        stopAllSpeech()
        clearAmbientState()
        // stopAllSpeech() has just closed the mic, so the capture category is
        // no longer earning its keep — hand playback a real media session.
        VoiceAudioSession.conversationPlayback()
        // Voice rider protocol: prefer the model's purpose-composed <spoken>
        // block; otherwise summarize complex panels through Haiku (falling back
        // to sanitizing the reply when offline).
        let explicitSpoken = prepared ? text : Self.extractSpokenBlock(text).map(Self.sanitizeForSpeech)
        if let explicitSpoken {
            guard !explicitSpoken.isEmpty else {
                beginListening(keepText: false)
                return
            }
            spokenNow = explicitSpoken
        }
        let currentBridge = bridge
        Task { @MainActor [weak self] in
            guard let self else { return }
            let spoken: String
            if let explicitSpoken {
                spoken = explicitSpoken
            } else {
                spoken = await NativeChatReadAloudController.shared.summarizeForSpeech(
                    panelText: text,
                    messageId: "",
                    bridge: currentBridge
                )
            }
            guard !Task.isCancelled, self.phase == .speaking || (self.phase == .paused && self.pausedFrom == .speaking) else { return }
            guard !spoken.isEmpty else {
                self.beginListening(keepText: false)
                return
            }
            self.spokenNow = spoken
            let resume: @MainActor () -> Void = { [weak self] in
                guard let self, self.phase == .speaking else { return }
                if !self.agentSpeechQueue.isEmpty {
                    self.phase = .thinking
                    self.reopenMicAfterQueue = true
                    self.drainAgentSpeechQueue()
                    self.listenAfterAgentSpeech()
                } else {
                    self.beginListening(keepText: false)
                }
            }
            // `speak` returns once playback has actually started (protocol
            // contract), so this is the honest moment to claim we're speaking.
            // Synthesis is a multi-second window the user can act in, and
            // neither stopSpeaking() nor pauseSpeaking() could reach a player
            // that did not exist yet — so whatever they asked for has to be
            // applied here instead, to the clip that has only just begun.
            let playbackBegan: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                switch self.phase {
                case .speaking:
                    self.playbackLive = true
                case .paused where self.pausedFrom == .speaking:
                    // Frozen mid-synthesis: hold the clip at its start rather
                    // than letting it blurt out over a paused conversation.
                    self.pauseAllSpeech()
                    self.playbackLive = true
                default:
                    // Skipped, stopped, or barged in on.
                    self.stopAllSpeech()
                }
            }
            do {
                guard let tts = self.ttsProvider as? any NativeSpeechProviding else {
                    throw CocoaError(.featureUnsupported)
                }
                try await tts.speak(text: spoken, voiceId: nil,
                                    modelId: SpeechPreferences.ttsModelId(for: .reply), onPlaybackEnd: resume)
                playbackBegan()
            } catch {
                guard self.phase == .speaking else { return }
                nerror("[VOICE] reply TTS failed: \(error.localizedDescription)")
                self.showNotice("Speech failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Notices

    private func handleMicrophoneSetupFailure(_ error: Error) {
        if let missing = error as? SpeechPrivacyRequirements.MissingUsageDescription {
            bridge?.handleConsoleLog("ERROR: [VOICE] Host app is missing \(missing.key)")
        }
        // Configuration cannot heal during this process. Stop the audio session
        // and retry timers, then let the user dismiss the warning and keep typing.
        if isActive { stop() }
        microphoneWarning = error.localizedDescription
    }

    private func showNotice(_ message: String) {
        guard isActive else { return }
        phase = .notice(message)
        noticeTask?.cancel()
        noticeTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 2_200_000_000)
            } catch {
                return
            }
            guard let self, case .notice = self.phase else { return }
            if !self.agentSpeechQueue.isEmpty, !self.userIsSpeaking {
                self.phase = .thinking
                self.reopenMicAfterQueue = true
                self.drainAgentSpeechQueue()
                self.listenAfterAgentSpeech()
            } else {
                self.beginListening(keepText: true)
            }
        }
    }

    /// Inner text of the reply's leading <spoken>…</spoken> block, if the
    /// model followed the voice rider protocol. Nil → caller falls back.
    static func extractSpokenBlock(_ text: String) -> String? {
        guard let open = text.range(of: "<spoken>"),
              let close = text.range(of: "</spoken>", range: open.upperBound..<text.endIndex) else {
            return nil
        }
        let inner = text[open.upperBound..<close.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return inner.isEmpty ? nil : inner
    }

    /// Ceiling on a single mid-run progress readout. Uncapped, one long
    /// intermediate message (an analysis, a pasted plan, a diff walkthrough)
    /// would hold the conversation for minutes in the middle of a turn. The
    /// completion readout is deliberately NOT capped this way — that one is
    /// the answer, and the user asked for it.
    private static let maxNarrationChars = 600

    /// Shapes in-flight prose for speech: the model's `<spoken>` block when it
    /// composed one, otherwise the sanitized text clipped to a whole sentence
    /// within the budget. Nil when there is nothing left worth saying (a
    /// message that was pure markdown scaffolding, say).
    static func narrationText(for content: String) -> String? {
        let source = extractSpokenBlock(content) ?? content
        let spoken = sanitizeForSpeech(source)
        guard !spoken.isEmpty else { return nil }
        guard spoken.count > maxNarrationChars else { return spoken }
        let clipped = spoken.prefix(maxNarrationChars)
        if let lastSentence = clipped.lastIndex(where: { ".!?".contains($0) }) {
            return String(clipped[...lastSentence])
        }
        return String(clipped)
    }

    /// Read the actual answer. Don't run it through the optional summary
    /// service or repeat the voice-only preamble ahead of the same text.
    static func replyForReadBack(_ raw: String) -> String? {
        let body = raw.replacingOccurrences(of: #"(?s)<spoken>.*?</spoken>"#, with: " ", options: .regularExpression)
        let prose = sanitizeForSpeech(body)
        if !prose.isEmpty { return prose }
        guard let spoken = extractSpokenBlock(raw) else { return nil }
        let fallback = sanitizeForSpeech(spoken)
        return fallback.isEmpty ? nil : fallback
    }

    /// Markdown reads badly aloud — strip structure, keep prose.
    /// Mirrors the web ReadAloudController's sanitizeForSpeech.
    static func sanitizeForSpeech(_ markdown: String) -> String {
        var text = markdown
        text = text.replacingOccurrences(of: "</?spoken>", with: " ", options: .regularExpression)
        // Dropped silently, like images. Announcing the omission is commentary
        // on the rendering rather than content, and it interrupts the prose to
        // report something the listener cannot act on. Every other strip here
        // is already silent; this was the lone exception.
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "`([^`]+)`", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^)]*\\)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s*\\|?[\\s:-]+\\|[\\s|:-]*$", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^#{1,6}\\s+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[*_~|]+", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^>\\s?", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(4900))
    }
}
