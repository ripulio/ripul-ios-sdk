import Foundation
import SwiftUI
#if os(iOS)
import UIKit
import AudioToolbox
#endif

/// Speech-to-text controller for Waiting on You answer cards.
///
/// Streams live transcription directly into the active card's text draft using
/// the user's configured dictation provider (ElevenLabs buffered stream or
/// Apple on-device). Honours `SpeechPreferences.voiceSendMode` via
/// `VoiceSendPolicy`: in `.sendCommand` mode, finishing with the closing phrase
/// ("Send command", "Send request", etc.) and a short quiet gap strips the
/// phrase and submits the answer automatically; in `.automatic` mode, a natural
/// pause submits it. Tapping the mic again stops dictation and keeps the words
/// in the text box for editing; tapping Send drains and submits immediately.
///
/// Availability-free on the type itself (SDK floor < 26); all speech-layer
/// calls sit behind `#available(iOS 26.0, macOS 26.0, *)` with providers stored
/// type-erased, mirroring `VoiceModeController`.
@MainActor
final class AnswerCardDictationController: ObservableObject {
    @Published private(set) var activeItemId: String?
    @Published private(set) var captureLive = false
    @Published private(set) var isFinalizing = false
    @Published private(set) var recoveryMessage: String?
    @Published private(set) var errorItemId: String?
    @Published private(set) var errorNotice: String?
    /// Surfaced through `SpeechInputWarningModifier` (includes Open Settings).
    @Published var microphoneWarning: String?

    var isListening: Bool { activeItemId != nil }

    static var isAvailable: Bool {
        guard #available(iOS 26.0, macOS 26.0, *) else { return false }
        return SpeechPreferences.voiceEnabled
    }

    var sendMode: VoiceSendMode { sendModeProvider() }

    var statusText: String {
        if let recoveryMessage {
            return isFinalizing
                ? recoveryMessage.replacingOccurrences(of: "still recording", with: "audio saved")
                : recoveryMessage
        }
        if isFinalizing { return "Finishing transcription…" }
        guard captureLive else { return "Starting mic…" }
        return sendMode == .sendCommand
            ? "Listening — say \"Send command\" or tap Send"
            : "Listening — pause to send, or tap Send"
    }

    func isListening(to itemId: String) -> Bool {
        activeItemId == itemId
    }

    func errorNotice(for itemId: String) -> String? {
        errorItemId == itemId ? errorNotice : nil
    }

    // MARK: - Private state

    private static let minSpeechRms: Float = 0.012
    private static let noiseAdaptDelay: TimeInterval = 2.0

    private var provider: Any?
    private var fallbackProvider: Any?
    private var providerID = "unknown"
    private var attemptID: UUID?
    private var cloudConnected = false
    private var fellBack = false

    private var baseText = ""
    private var committedText = ""
    private var partialText = ""

    private var onDraftChange: ((String, String) -> Void)?
    private var onSend: ((String, String) -> Void)?

    private var silenceTicker: Task<Void, Never>?
    private var lastVoiceActivityAt: TimeInterval = 0
    private var lastTranscriptAt: TimeInterval = 0
    private var lastAudioFrameAt: TimeInterval = 0
    private var noiseFloor: Float = AnswerCardDictationController.minSpeechRms

    // Injectable dependencies for deterministic tests.
    private let providerFactory: ((AgentBridge?) -> Any?)?
    private let fallbackFactory: (() -> Any?)?
    private let privacyValidator: (Bool) throws -> Void
    private let sendModeProvider: () -> VoiceSendMode
    private let clock: () -> TimeInterval
    private let announceMicLive: () -> Void
    private let announceAutoSend: () -> Void
    private let silenceTickNanoseconds: UInt64

    init() {
        self.providerFactory = nil
        self.fallbackFactory = nil
        self.privacyValidator = { requiresSpeechRecognition in
            if #available(iOS 26.0, macOS 26.0, *) {
                try SpeechPrivacyRequirements.validate(requiresSpeechRecognition: requiresSpeechRecognition)
            }
        }
        self.sendModeProvider = { SpeechPreferences.voiceSendMode }
        self.clock = { ProcessInfo.processInfo.systemUptime }
        self.announceMicLive = {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            AudioServicesPlaySystemSound(1113)
            #endif
        }
        self.announceAutoSend = {
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #endif
        }
        self.silenceTickNanoseconds = 100_000_000
    }

    @available(iOS 26.0, macOS 26.0, *)
    init(
        transcriptionProvider: any NativeSpeechProviding,
        fallback: (any NativeSpeechProviding)? = nil,
        sendMode: @escaping () -> VoiceSendMode = { .sendCommand },
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        silenceTickNanoseconds: UInt64 = 100_000_000,
        privacyValidator: @escaping (Bool) throws -> Void = { _ in }
    ) {
        self.providerFactory = { _ in transcriptionProvider }
        self.fallbackFactory = { fallback }
        self.privacyValidator = privacyValidator
        self.sendModeProvider = sendMode
        self.clock = clock
        self.announceMicLive = {}
        self.announceAutoSend = {}
        self.silenceTickNanoseconds = silenceTickNanoseconds
    }

    // MARK: - Public controls

    func toggle(
        itemId: String,
        existingText: String,
        bridge: AgentBridge? = nil,
        onDraftChange: @escaping (String, String) -> Void,
        onSend: @escaping (String, String) -> Void
    ) {
        if activeItemId == itemId {
            stopAndKeepDraft()
            return
        }
        start(
            itemId: itemId,
            existingText: existingText,
            bridge: bridge,
            onDraftChange: onDraftChange,
            onSend: onSend
        )
    }

    func start(
        itemId: String,
        existingText: String,
        bridge: AgentBridge? = nil,
        onDraftChange: @escaping (String, String) -> Void,
        onSend: @escaping (String, String) -> Void
    ) {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        cancel()
        microphoneWarning = nil
        errorNotice = nil
        errorItemId = nil

        NativeChatReadAloudController.shared.stop()

        do {
            try privacyValidator(SpeechPreferences.dictationProviderId != "elevenlabs")
        } catch {
            microphoneWarning = error.localizedDescription
            return
        }

        let resolvedProvider: Any?
        if let providerFactory {
            resolvedProvider = providerFactory(bridge)
        } else {
            resolvedProvider = Self.makeDefaultProvider(bridge: bridge)
        }
        guard let stt = resolvedProvider as? any NativeSpeechProviding else { return }
        (stt as? any BufferedConversationSpeechProviding)?.bufferedConversationTranscription = true

        provider = stt
        providerID = stt.id
        fallbackProvider = fallbackFactory?() ?? AppleSpeechProvider()
        cloudConnected = false
        fellBack = false

        baseText = existingText.trimmingCharacters(in: .whitespacesAndNewlines)
        committedText = ""
        partialText = ""
        self.onDraftChange = onDraftChange
        self.onSend = onSend
        activeItemId = itemId
        noiseFloor = Self.minSpeechRms

        startSilenceTicker()
        beginAttempt(keepCommitted: false)
    }

    /// Stops dictation and leaves the transcribed words in the card's draft.
    func stopAndKeepDraft() {
        guard let itemId = activeItemId else { return }
        guard #available(iOS 26.0, macOS 26.0, *) else {
            cancel()
            return
        }
        if !isFinalizing, let buffered = provider as? any BufferedConversationSpeechProviding {
            let attempt = attemptID
            isFinalizing = true
            setCaptureLive(false)
            Task { @MainActor [weak self] in
                do {
                    try await buffered.finishBufferedTranscription()
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.partialText = ""
                    let finalDraft = Self.join(self.baseText, self.committedText)
                    let draftCallback = self.onDraftChange
                    self.resetSession(stopProvider: true)
                    draftCallback?(itemId, finalDraft)
                } catch {
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.foldPartialIntoCommitted()
                    let kept = Self.join(self.baseText, self.committedText)
                    let draftCallback = self.onDraftChange
                    self.resetSession(stopProvider: true)
                    draftCallback?(itemId, kept)
                    self.errorItemId = itemId
                    self.errorNotice = error.localizedDescription + " Your transcribed text was kept."
                }
            }
            return
        }
        foldPartialIntoCommitted()
        let kept = Self.join(baseText, committedText)
        let draftCallback = onDraftChange
        resetSession(stopProvider: true)
        draftCallback?(itemId, kept)
    }

    /// Stops dictation (draining buffered audio if needed) and submits the answer.
    /// Manual taps preserve the full text without stripping a closing phrase.
    func finishAndSend(for itemId: String, fallbackText: String) {
        guard activeItemId == itemId else {
            cancel()
            let trimmed = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { onSend?(itemId, fallbackText) }
            return
        }
        guard !isFinalizing else { return }
        guard #available(iOS 26.0, macOS 26.0, *) else {
            cancel()
            return
        }
        if let buffered = provider as? any BufferedConversationSpeechProviding {
            let attempt = attemptID
            isFinalizing = true
            setCaptureLive(false)
            Task { @MainActor [weak self] in
                do {
                    try await buffered.finishBufferedTranscription()
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.partialText = ""
                    let drained = Self.join(self.baseText, self.committedText)
                    let answer = drained.isEmpty ? fallbackText.trimmingCharacters(in: .whitespacesAndNewlines) : drained
                    let draftCallback = self.onDraftChange
                    let sendCallback = self.onSend
                    self.resetSession(stopProvider: true)
                    guard !answer.isEmpty else {
                        self.errorItemId = itemId
                        self.errorNotice = "No speech was recognised. Try again."
                        return
                    }
                    draftCallback?(itemId, answer)
                    sendCallback?(itemId, answer)
                } catch {
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.foldPartialIntoCommitted()
                    let kept = Self.join(self.baseText, self.committedText)
                    let draftCallback = self.onDraftChange
                    self.resetSession(stopProvider: true)
                    draftCallback?(itemId, kept)
                    self.errorItemId = itemId
                    self.errorNotice = error.localizedDescription + " Your transcribed text was kept."
                }
            }
            return
        }
        let spoken = currentFullText
        let answer = spoken.isEmpty ? fallbackText.trimmingCharacters(in: .whitespacesAndNewlines) : spoken
        let draftCallback = onDraftChange
        let sendCallback = onSend
        resetSession(stopProvider: true)
        guard !answer.isEmpty else { return }
        draftCallback?(itemId, answer)
        sendCallback?(itemId, answer)
    }

    /// Immediately ends dictation without sending. Leaves whatever was already
    /// written into the card's draft intact.
    func cancel() {
        resetSession(stopProvider: true)
    }

    /// Exposed for unit tests that advance an injected clock and check policy directly.
    func evaluateSilenceNow() {
        evaluateSilence()
    }

    // MARK: - Capture lifecycle

    @available(iOS 26.0, macOS 26.0, *)
    private func beginAttempt(keepCommitted: Bool) {
        guard let itemId = activeItemId,
              let stt = provider as? any NativeSpeechProviding else {
            resetSession(stopProvider: false)
            return
        }
        if !keepCommitted {
            committedText = ""
            partialText = ""
        } else {
            partialText = ""
        }
        isFinalizing = false
        recoveryMessage = nil
        setCaptureLive(false)
        lastAudioFrameAt = 0
        noteTranscript()

        let attempt = UUID()
        attemptID = attempt
        Task { @MainActor [weak self] in
            do {
                try await stt.startTranscription { [weak self] event in
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.handleTranscription(event)
                }
                guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                if !self.isFinalizing { self.setCaptureLive(true) }
                self.noteTranscript()
            } catch {
                guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                if error is SpeechPrivacyRequirements.MissingUsageDescription
                    || Self.isMicrophonePermissionError(error) {
                    self.resetSession(stopProvider: true)
                    self.microphoneWarning = error.localizedDescription
                } else if stt is any BufferedConversationSpeechProviding {
                    self.handleFailure(error.localizedDescription, allowStartupFallback: false, isSetupFailure: true)
                } else {
                    self.handleFailure(error.localizedDescription, allowStartupFallback: true, isSetupFailure: true)
                }
            }
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func handleTranscription(_ event: SpeechService.TranscriptionEvent) {
        guard activeItemId != nil else { return }
        switch event {
        case .connectionReady:
            if providerID == "elevenlabs" { cloudConnected = true }
        case .recovery(let message):
            recoveryMessage = message
            noteTranscript()
        case .partial(let text):
            if providerID == "elevenlabs", !text.isEmpty { cloudConnected = true }
            if !isFinalizing { setCaptureLive(true) }
            partialText = text
            publishDraft()
            noteTranscript()
        case .committed(let text):
            if providerID == "elevenlabs" { cloudConnected = true }
            if !isFinalizing { setCaptureLive(true) }
            if !text.isEmpty {
                committedText = Self.join(committedText, text)
            }
            partialText = ""
            publishDraft()
            noteTranscript()
        case .audioLevel(let rms):
            guard !isFinalizing else { return }
            let stamp = clock()
            lastAudioFrameAt = stamp
            setCaptureLive(true)
            let threshold = max(Self.minSpeechRms, noiseFloor * 3)
            if rms <= threshold {
                noiseFloor += (rms - noiseFloor) * 0.25
            } else if stamp - lastTranscriptAt >= Self.noiseAdaptDelay {
                noiseFloor += (rms - noiseFloor) * 0.002
            }
            if rms > threshold {
                lastVoiceActivityAt = stamp
            }
        case .error(let message):
            handleFailure(message, allowStartupFallback: true, isSetupFailure: false)
        case .audioGap(let message):
            handleFailure(message, allowStartupFallback: false, isSetupFailure: false)
        case .ended:
            guard !isFinalizing else { return }
            if provider is any BufferedConversationSpeechProviding {
                handleFailure(
                    "Recording stopped before all audio was transcribed. Some speech may be missing.",
                    allowStartupFallback: false,
                    isSetupFailure: false
                )
            } else {
                foldPartialIntoCommitted()
                publishDraft()
                resetSession(stopProvider: false)
            }
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private func handleFailure(_ message: String, allowStartupFallback: Bool, isSetupFailure: Bool) {
        guard let itemId = activeItemId else { return }
        foldPartialIntoCommitted()
        let kept = Self.join(baseText, committedText)
        let failedProvider = provider as? any NativeSpeechProviding
        if allowStartupFallback, !fellBack, !cloudConnected, providerID == "elevenlabs",
           let fallback = fallbackProvider as? any NativeSpeechProviding {
            fellBack = true
            attemptID = nil
            failedProvider?.stopTranscription()
            provider = fallback
            providerID = fallback.id
            onDraftChange?(itemId, kept)
            errorItemId = itemId
            errorNotice = "ElevenLabs unavailable — using Apple dictation."
            beginAttempt(keepCommitted: true)
            return
        }
        let draftCallback = onDraftChange
        resetSession(stopProvider: true)
        draftCallback?(itemId, kept)
        if isSetupFailure {
            microphoneWarning = message
        } else {
            errorItemId = itemId
            errorNotice = message + (kept.isEmpty ? "" : " Your transcribed text was kept.")
        }
    }

    // MARK: - Silence & magic-phrase auto-send

    private func startSilenceTicker() {
        silenceTicker?.cancel()
        let interval = silenceTickNanoseconds
        silenceTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.evaluateSilence()
            }
        }
    }

    private func evaluateSilence() {
        guard let itemId = activeItemId, captureLive, !isFinalizing, recoveryMessage == nil else { return }
        let spoken = Self.join(committedText, partialText)
        // Wait until the person has actually spoken before auto-sending, even
        // when the field already held typed words before tapping the mic.
        guard !spoken.isEmpty else { return }
        let full = Self.join(baseText, spoken)
        let stamp = clock()
        let mode = sendMode
        guard let matched = VoiceSendPolicy.messageToSend(
            mode: mode,
            text: full,
            quietFor: stamp - lastVoiceActivityAt,
            transcriptIdleFor: stamp - lastTranscriptAt,
            audioIsFresh: stamp - lastAudioFrameAt < 0.5
        ) else { return }
        completeAutoSend(itemId: itemId, mode: mode, matched: matched)
    }

    private func completeAutoSend(itemId: String, mode: VoiceSendMode, matched: String) {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        if let buffered = provider as? any BufferedConversationSpeechProviding {
            let attempt = attemptID
            isFinalizing = true
            setCaptureLive(false)
            Task { @MainActor [weak self] in
                do {
                    try await buffered.finishBufferedTranscription()
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.isFinalizing = false
                    self.recoveryMessage = nil
                    self.partialText = ""
                    let finalFull = Self.join(self.baseText, self.committedText)
                    guard !finalFull.isEmpty else {
                        self.resetSession(stopProvider: true)
                        self.errorItemId = itemId
                        self.errorNotice = "No speech was recognised. Try again."
                        return
                    }
                    if mode == .sendCommand {
                        guard let body = VoiceSendPolicy.messageBeforeCommand(finalFull) else {
                            // A partial guessed the closing phrase, but the authoritative
                            // final transcript does not end with it: keep listening.
                            self.attemptID = nil
                            buffered.stopTranscription()
                            self.beginAttempt(keepCommitted: true)
                            return
                        }
                        let draftCallback = self.onDraftChange
                        let sendCallback = self.onSend
                        self.resetSession(stopProvider: true)
                        draftCallback?(itemId, body)
                        self.announceAutoSend()
                        sendCallback?(itemId, body)
                    } else {
                        let draftCallback = self.onDraftChange
                        let sendCallback = self.onSend
                        self.resetSession(stopProvider: true)
                        draftCallback?(itemId, finalFull)
                        self.announceAutoSend()
                        sendCallback?(itemId, finalFull)
                    }
                } catch {
                    guard let self, self.activeItemId == itemId, self.attemptID == attempt else { return }
                    self.handleFailure(error.localizedDescription, allowStartupFallback: false, isSetupFailure: false)
                }
            }
            return
        }
        let draftCallback = onDraftChange
        let sendCallback = onSend
        resetSession(stopProvider: true)
        draftCallback?(itemId, matched)
        announceAutoSend()
        sendCallback?(itemId, matched)
    }

    // MARK: - Helpers

    private var currentFullText: String {
        Self.join(baseText, Self.join(committedText, partialText))
    }

    private func publishDraft() {
        guard let itemId = activeItemId else { return }
        onDraftChange?(itemId, currentFullText)
    }

    private func foldPartialIntoCommitted() {
        let partial = partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty {
            committedText = Self.join(committedText, partial)
            partialText = ""
        }
    }

    private func noteTranscript() {
        let stamp = clock()
        lastTranscriptAt = stamp
        lastVoiceActivityAt = stamp
    }

    private func setCaptureLive(_ live: Bool) {
        guard captureLive != live else { return }
        captureLive = live
        if live { announceMicLive() }
    }

    private func resetSession(stopProvider: Bool) {
        // Invalidate capture callbacks BEFORE stopping the provider: providers
        // can synchronously emit `.ended` during shutdown.
        attemptID = nil
        silenceTicker?.cancel()
        silenceTicker = nil
        let providerToStop = provider
        provider = nil
        fallbackProvider = nil
        activeItemId = nil
        captureLive = false
        isFinalizing = false
        recoveryMessage = nil
        onDraftChange = nil
        onSend = nil
        baseText = ""
        committedText = ""
        partialText = ""
        if stopProvider, #available(iOS 26.0, macOS 26.0, *) {
            (providerToStop as? any NativeSpeechProviding)?.stopTranscription()
        }
    }

    static func join(_ left: String, _ right: String) -> String {
        let a = left.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = right.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func isMicrophonePermissionError(_ error: Error) -> Bool {
        if case ElevenLabsNativeSpeechProvider.ProviderError.microphoneDenied = error {
            return true
        }
        if let speechError = error as? SpeechService.SpeechServiceError {
            switch speechError {
            case .microphoneDenied, .speechRecognitionDenied:
                return true
            default:
                return false
            }
        }
        return false
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func makeDefaultProvider(bridge: AgentBridge?) -> any NativeSpeechProviding {
        let tokens: () -> String? = {
            BundledAgentRuntime.isEnabled ? nil : MachineTokenStore.token
        }
        let mintToken: (() async -> String?)? = bridge.map { bridge in
            { [weak bridge] in
                guard let bridge else { return nil }
                let result = try? await bridge.callAsyncJavaScript(
                    "if (window.__ripulAuth?.getToken) { return (await window.__ripulAuth.getToken({ skipCache: true })) || ''; } return (await window.Clerk?.session?.getToken({ skipCache: true })) || '';"
                )
                let minted = (result as? String) ?? ""
                return minted.isEmpty ? nil : minted
            }
        }
        return NativeSpeechProviderFactory.dictation(tokenProvider: tokens, tokenRefresher: mintToken)
    }
}
