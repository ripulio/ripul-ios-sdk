import Foundation
import AVFoundation

/// Swift-side speech provider abstraction — the native mirror of the web
/// app's ISpeechProvider. The native chat surface (and the debug sandbox)
/// switch engines through this protocol exactly the way the web layer
/// switches through SpeechProviderFactory. Both ElevenLabs implementations
/// (web + native) share the same worker routes and key custody.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public protocol NativeSpeechProviding: AnyObject {
    var id: String { get }
    var label: String { get }
    func listVoices() async throws -> [SpeechService.Voice]
    /// Begins playback; returns once playback has started. `onPlaybackEnd`
    /// fires when playback finishes naturally (not on stopSpeaking()).
    func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws
    /// As above, with the ElevenLabs model for this utterance (nil = default).
    /// Providers without a model choice ignore it.
    func speak(text: String, voiceId: String?, modelId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws
    func stopSpeaking()
    /// Freeze playback mid-utterance; resumeSpeaking() continues from the
    /// same position. onPlaybackEnd does not fire while paused.
    func pauseSpeaking()
    func resumeSpeaking()
    func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws
    func stopTranscription()
}

@available(iOS 26.0, macOS 26.0, *)
public extension NativeSpeechProviding {
    func speak(text: String, voiceId: String?, modelId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {
        try await speak(text: text, voiceId: voiceId, onPlaybackEnd: onPlaybackEnd)
    }
}

@available(iOS 26.0, macOS 26.0, *)
@MainActor
protocol BufferedConversationSpeechProviding: NativeSpeechProviding {
    var bufferedConversationTranscription: Bool { get set }
    func finishBufferedTranscription() async throws
}

// MARK: - Apple (on-device)

/// Thin adapter over the shared SpeechService engine.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class AppleSpeechProvider: NativeSpeechProviding {
    public let id = "apple"
    public let label = "Apple (on-device)"

    public init() {}
    private let service = SpeechService.shared

    public func listVoices() async throws -> [SpeechService.Voice] {
        service.listVoices()
    }

    public func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {
        try service.speak(text: text, voiceId: voiceId, onFinished: onPlaybackEnd)
    }

    public func pauseSpeaking() { service.pauseSpeaking() }
    public func resumeSpeaking() { service.continueSpeaking() }

    public func stopSpeaking() {
        service.stopSpeaking()
    }

    public func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {
        service.onTranscriptionEvent = onEvent
        do {
            try await service.startTranscription()
        } catch {
            service.onTranscriptionEvent = nil
            throw error
        }
    }

    public func stopTranscription() {
        service.stopTranscription()
    }
}

// MARK: - ElevenLabs (via worker)

/// ElevenLabs from native Swift: TTS/voices proxy through the worker's
/// /v1/speech/* routes (API key stays server-side), realtime STT mints a
/// single-use token from the worker and streams mic PCM16 straight to the
/// ElevenLabs WebSocket — the same wire protocol the web provider uses.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class ElevenLabsNativeSpeechProvider: NSObject, NativeSpeechProviding, BufferedConversationSpeechProviding, AVAudioPlayerDelegate {
    public let id = "elevenlabs"
    public let label = "ElevenLabs"

    public enum ProviderError: LocalizedError {
        case notAuthenticated
        case httpError(Int, String)
        case voiceRequired
        case unsupportedSampleRate(Double)
        case microphoneDenied

        public var errorDescription: String? {
            switch self {
            case .notAuthenticated: return "No auth token available for the worker API"
            case .httpError(let code, let body): return "Worker API error \(code): \(body)"
            case .voiceRequired: return "ElevenLabs requires a voice selection"
            case .unsupportedSampleRate(let rate): return "Unsupported capture rate \(Int(rate)) Hz"
            case .microphoneDenied: return "Microphone permission denied"
            }
        }
    }

    /// Audio-thread → socket handoff. The mic is brought up before the
    /// WebSocket exists (see `startTranscription`), so chunks recorded in the
    /// meantime are held here, in order, and flushed on attach. Lock-guarded
    /// rather than actor-isolated: the tap runs on the audio thread and must
    /// not hop actors, which would reorder the audio.
    private final class PendingAudioSink: @unchecked Sendable {
        /// 4096 frames ≈ 85 ms at 48 kHz, so 200 chunks ≈ 17 s of audio — well
        /// past any plausible handshake, and a hard stop if one never lands.
        private static let maxChunks = 200

        private let lock = NSLock()
        /// Every `send` on the task goes through here, one at a time.
        ///
        /// `attach` used to drain up to 200 backlog chunks outside the lock
        /// while the audio tap was already pushing live chunks — two threads
        /// calling `URLSessionWebSocketTask.send` concurrently, which Apple
        /// nowhere documents as safe and which corrupts the TLS record stream
        /// when it interleaves. The failure that produces is `OSStatus -9820`,
        /// `errSSLBadRecordMac`, observed on device killing a live session.
        ///
        /// Note the drain is enqueued right after `resume()`, before the
        /// handshake completes, so the overlap lands whenever the socket
        /// actually opens — not at a moment the timeline can pin down. The
        /// race is unconditional either way; the -9820 is consistent with it
        /// rather than proof of it.
        ///
        /// The `async` hop also keeps the real-time audio thread off the send
        /// path entirely: it now enqueues and returns rather than waiting.
        private let sendQueue = DispatchQueue(label: "io.ripul.speech.ws-send")
        private var socket: URLSessionWebSocketTask?
        private var pending: [String] = []
        private var closed = false

        func push(_ text: String) {
            lock.lock()
            defer { lock.unlock() }
            if closed { return }
            if let socket {
                // Enqueued under the lock so dispatch order matches lock order:
                // a push racing `attach` must not jump ahead of the backlog.
                sendQueue.async { socket.send(.string(text)) { _ in } }
                return
            }
            if pending.count < Self.maxChunks { pending.append(text) }
        }

        func attach(_ socket: URLSessionWebSocketTask) {
            lock.lock()
            defer { lock.unlock() }
            guard !closed else { return }
            self.socket = socket
            let backlog = pending
            pending = []
            sendQueue.async { for text in backlog { socket.send(.string(text)) { _ in } } }
        }

        func close() {
            lock.lock()
            closed = true
            socket = nil
            pending = []
            lock.unlock()
        }
    }

    private let tokenProvider: () -> String?
    private let directAPI: ElevenLabsDirectAPI?
    private var credentialObserver: NSObjectProtocol?
    /// Forces the host to mint a NEW token, rather than handing back the
    /// cached one `tokenProvider` returns. Optional: surfaces that some
    /// construction sites (the sandbox, settings screens) have no bridge to
    /// refresh through, and those keep the old passive behaviour.
    private let tokenRefresher: (() async -> String?)?
    /// Every token the worker has rejected this session, not just the last
    /// one. A single slot could not tell "the host is still serving the dead
    /// token" from "the host is serving a DIFFERENT dead token" — and the
    /// second case is what a conversation crossing two expiry boundaries
    /// looks like. Tokens never come back to life, so this only ever grows
    /// more accurate.
    ///
    /// Bounded FIFO: only the handful in play around an expiry boundary
    /// matter, and forgetting an ancient one costs at most one 401 that the
    /// retry path already handles.
    private var deadTokens: [String] = []
    private static let maxDeadTokens = 8
    /// Token we minted ourselves after a rejection. Used only while the host
    /// is still serving a dead one.
    private var mintedToken: String?
    /// Ceiling on a mint. The refresher round-trips into the web view's JS
    /// engine to reach Clerk, and `callAsyncJavaScript` has no timeout of its
    /// own — so when the web view is suspended (backgrounded app, locked
    /// screen: the *normal* hands-free case) an un-deadlined mint hangs the
    /// speech call outright instead of failing it into the Apple-voice
    /// fallback.
    private static let mintTimeoutNanos: UInt64 = 5_000_000_000

    private func markDead(_ token: String) {
        guard !deadTokens.contains(token) else { return }
        deadTokens.append(token)
        if deadTokens.count > Self.maxDeadTokens { deadTokens.removeFirst() }
    }

    /// A token the worker just accepted is by definition not dead — clears a
    /// stale entry so one 401 can't poison a token the host later re-serves.
    private func markAlive(_ token: String) {
        deadTokens.removeAll { $0 == token }
    }

    /// One-shot latch so a mint and its deadline can race without resuming the
    /// continuation twice. MainActor-confined, hence unlocked.
    @MainActor
    private final class Latch {
        private var claimed = false
        func claim() -> Bool {
            if claimed { return false }
            claimed = true
            return true
        }
    }

    /// Mints a fresh token, giving up after `mintTimeoutNanos`.
    ///
    /// Cancellation is not enough here: the refresher ends in a
    /// `callAsyncJavaScript` continuation that does not observe cancellation,
    /// so cancelling the task would leave us awaiting it anyway. The deadline
    /// therefore has to race the mint rather than interrupt it.
    private func mintFreshToken() async -> String? {
        guard let tokenRefresher else { return nil }
        let latch = Latch()
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            Task { @MainActor in
                let token = await tokenRefresher()
                if latch.claim() { continuation.resume(returning: token) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.mintTimeoutNanos)
                if latch.claim() { continuation.resume(returning: nil) }
            }
        }
    }
    private let baseURL = AgentConfiguration.defaultBaseURL
    private var player: AVAudioPlayer?
    private var wsTask: URLSessionWebSocketTask?
    private lazy var directSocketSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
    private var audioEngine: AVAudioEngine?
    private var audioSink: PendingAudioSink?
    var bufferedConversationTranscription = false
    private var bufferedAudio: BufferedSpeechAudio?
    private var transcriptionStream: ElevenLabsTranscriptionStream?
    private var cloudPreviouslyConnected = false
    private var onEvent: (@MainActor (SpeechService.TranscriptionEvent) -> Void)?
    private var transcriptionID: UUID?
    private var transcribing: Bool { transcriptionID != nil }
    private var onPlaybackEnd: (@MainActor () -> Void)?
    private var cachedDefaultVoiceId: String?
    private var playbackGeneration = 0

    public init(
        tokenProvider: @escaping () -> String?,
        tokenRefresher: (() async -> String?)? = nil,
        deviceKeyProvider: (() throws -> String?)? = nil
    ) {
        self.tokenProvider = tokenProvider
        self.tokenRefresher = tokenRefresher
        self.directAPI = deviceKeyProvider.map { ElevenLabsDirectAPI(apiKey: $0) }
        super.init()
        if directAPI != nil {
            credentialObserver = NotificationCenter.default.addObserver(forName: DeviceSpeechCredentials.changed, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.stopSpeaking(); self?.stopTranscription(); self?.cachedDefaultVoiceId = nil }
            }
        }
    }

    deinit { if let credentialObserver { NotificationCenter.default.removeObserver(credentialObserver) } }

    /// The token to send. Prefers whatever the host currently holds, and only
    /// falls back to one we minted ourselves while the host is still serving a
    /// token the worker has already rejected.
    private func currentToken() -> String? {
        let hosted = tokenProvider()
        if let hosted, !deadTokens.contains(hosted) {
            // The host's poll has caught up — drop ours and trust it again.
            mintedToken = nil
            return hosted
        }
        if let mintedToken, !deadTokens.contains(mintedToken) { return mintedToken }
        // Everything we hold is known-dead. Send one anyway rather than
        // failing here: the 401 path is what mints, and it cannot run if we
        // never make the request.
        return mintedToken ?? hosted
    }

    // MARK: HTTP helpers

    /// - Parameter token: Sends exactly this token instead of resolving one.
    ///   The retry path needs it: it validates a specific candidate, and
    ///   re-deriving through `currentToken()` could hand back a different —
    ///   possibly already-rejected — token than the one it approved.
    private func request(
        path: String,
        method: String,
        jsonBody: [String: Any]? = nil,
        token override: String? = nil
    ) throws -> (URLRequest, String) {
        guard let token = override ?? currentToken() else { throw ProviderError.notAuthenticated }
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }
        return (request, token)
    }

    /// Calls a worker speech route, minting a fresh token and retrying once if
    /// the worker rejects the one we sent.
    ///
    /// Auth tokens are short-lived and the host refreshes them on a poll, but
    /// this provider captured a *closure* at voice-mode entry and re-reads it
    /// per request. A conversation that crosses an expiry boundary therefore
    /// 401s on every speech call until the poll happens to catch up.
    ///
    /// The passive version of this retry — re-read the closure, retry only if
    /// it yields something different — could not fix that. Inside the expiry
    /// window the host is still serving the dead token by definition, so the
    /// guard fell straight through to the error every time. Observed on device
    /// 2026-08-24: two 401s 1.8 s apart, both dropping mid-conversation to the
    /// Apple voice, and another five minutes later. So the retry now asks the
    /// host to MINT one (`getToken({ skipCache: true })` via the bridge) rather
    /// than hoping a newer one has already landed.
    private func send(path: String, method: String, jsonBody: [String: Any]? = nil) async throws -> Data {
        if let directAPI { return try await directAPI.send(path: path, method: method, jsonBody: jsonBody) }
        guard !BundledAgentRuntime.isEnabled else { throw ElevenLabsDirectAPI.Failure.missingKey }
        let (first, usedToken) = try request(path: path, method: method, jsonBody: jsonBody)
        do {
            let payload = try await data(for: first)
            markAlive(usedToken)
            return payload
        } catch ProviderError.httpError(let code, let body) where code == 401 || code == 403 {
            markDead(usedToken)
            // The host's poll may already have landed a newer one between our
            // two calls; that costs nothing to check.
            var next = tokenProvider()
            if next == nil || deadTokens.contains(next!) {
                next = await mintFreshToken()
                if let next { mintedToken = next }
            }
            guard let fresh = next, !deadTokens.contains(fresh) else {
                throw ProviderError.httpError(code, body)
            }
            // Sends exactly the candidate the guard approved. Re-deriving via
            // currentToken() here could pick a DIFFERENT token: once a token we
            // minted ourselves went dead, currentToken() read the host's
            // differing token as "the host has moved on" and returned it — even
            // when that was the token rejected an expiry boundary earlier. The
            // retry then went out already-dead, 401'd, and threw. Reachable
            // whenever the host's 30s poll is stalled (a suspended web view —
            // a locked screen, which is the normal hands-free case) while our
            // own minted token ages out.
            let (retry, _) = try request(path: path, method: method, jsonBody: jsonBody, token: fresh)
            let payload = try await data(for: retry)
            markAlive(fresh)
            return payload
        }
    }

    private func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw ProviderError.httpError(status, body)
        }
        return data
    }

    // MARK: Voices + TTS

    public func listVoices() async throws -> [SpeechService.Voice] {
        try await catalog().map { voice in
            SpeechService.Voice(
                id: voice.id,
                name: voice.name,
                region: Self.formatRegionLabel(voice.labels?["accent"]),
                gender: Self.formatGenderLabel(voice.labels?["gender"])
            )
        }
    }

    private static func formatRegionLabel(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        switch trimmed.lowercased() {
        case "american", "us", "en-us", "united states": return "US"
        case "british", "uk", "en-gb", "english", "united kingdom": return "UK"
        case "australian", "au", "en-au": return "AU"
        case "canadian", "ca", "en-ca": return "CA"
        case "irish", "ie", "en-ie": return "IE"
        case "indian", "in", "en-in": return "IN"
        case "scottish": return "Scotland"
        default: return trimmed.capitalized
        }
    }

    private static func formatGenderLabel(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed.capitalized
    }

    private struct CatalogVoice: Decodable {
        let id: String
        let name: String
        let labels: [String: String]?
    }

    private func catalog() async throws -> [CatalogVoice] {
        struct VoicesResponse: Decodable { let voices: [CatalogVoice] }
        let data = try await send(path: "api/v1/speech/voices", method: "GET")
        return try JSONDecoder().decode(VoicesResponse.self, from: data).voices
    }

    public func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {
        try await speak(text: text, voiceId: voiceId, modelId: nil, onPlaybackEnd: onPlaybackEnd)
    }

    public func speak(text: String, voiceId: String?, modelId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {
        playbackGeneration += 1
        let generation = playbackGeneration
        let resolvedVoiceId: String
        if let voiceId {
            resolvedVoiceId = voiceId
        } else if let pinned = directAPI != nil ? SpeechPreferences.deviceVoiceId : SpeechPreferences.pinnedVoiceId {
            // The site key's voice profile chose a voice — honour it over the
            // catalog default.
            resolvedVoiceId = pinned
        } else {
            // No caller-chosen voice: resolve the region default ONCE and
            // persist it. The catalog endpoint returns voices in unstable
            // order, so re-picking "first match" per provider instance
            // rotated through the region's voices session to session — the
            // persisted id (with a deterministic name sort underneath) keeps
            // one stable voice per region.
            if cachedDefaultVoiceId == nil {
                let key = (directAPI != nil ? "elevenLabsDeviceDefaultVoiceId." : SpeechPreferences.elevenDefaultVoiceKeyPrefix) + SpeechPreferences.preferredAccent()
                if let saved = SpeechPreferences.store.string(forKey: key) {
                    cachedDefaultVoiceId = saved
                } else {
                    let voices = try await catalog()
                    guard generation == playbackGeneration else { throw CancellationError() }
                    let accent = SpeechPreferences.preferredAccent()
                    let matches = voices.filter {
                        ($0.labels?["accent"] ?? "").lowercased().contains(accent)
                    }
                    if let picked = (matches.isEmpty ? voices : matches)
                        .min(by: { $0.name < $1.name })?.id {
                        cachedDefaultVoiceId = picked
                        SpeechPreferences.store.set(picked, forKey: key)
                    }
                }
            }
            guard let cached = cachedDefaultVoiceId else { throw ProviderError.voiceRequired }
            resolvedVoiceId = cached
        }
        guard generation == playbackGeneration else { throw CancellationError() }
        let expressiveness = SpeechPreferences.speechExpressiveness
        var body: [String: Any] = [
            "text": text,
            "voiceId": resolvedVoiceId,
            "voiceSettings": [
                "speed": SpeechPreferences.speechPace,
                // Expressiveness fans out to two ElevenLabs knobs:
                // more style, less stability as it rises. Models that
                // dropped speed and style have them removed downstream.
                "style": 0.6 * expressiveness,
                "stability": 0.9 - 0.6 * expressiveness,
            ],
        ]
        if let modelId { body["modelId"] = modelId }
        let audio: Data
        do {
            audio = try await send(
                path: "api/v1/speech/synthesize",
                method: "POST",
                jsonBody: body
            )
        } catch {
            // A stale persisted region default (voice since removed from the
            // account) would 4xx forever — drop it so the next attempt
            // re-picks from the live catalog. This attempt still throws so
            // the caller's Apple fallback covers the current utterance.
            // Only voice-shaped errors clear the pick — 401/402/403 are
            // auth/funding problems, not a bad voice id.
            if voiceId == nil, SpeechPreferences.pinnedVoiceId == nil,
               case ProviderError.httpError(let code, _) = error,
               [400, 404, 422].contains(code) {
                cachedDefaultVoiceId = nil
                SpeechPreferences.store.removeObject(
                    forKey: (directAPI != nil ? "elevenLabsDeviceDefaultVoiceId." : SpeechPreferences.elevenDefaultVoiceKeyPrefix) + SpeechPreferences.preferredAccent())
            }
            throw error
        }
        guard generation == playbackGeneration else { throw CancellationError() }
        VoiceAudioSession.configureForPlayback()
        self.onPlaybackEnd = onPlaybackEnd
        player = try AVAudioPlayer(data: audio)
        player?.delegate = self
        player?.play()
    }

    public func pauseSpeaking() { player?.pause() }
    public func resumeSpeaking() { player?.play() }

    public func stopSpeaking() {
        playbackGeneration += 1
        onPlaybackEnd = nil
        player?.stop()
        player = nil
    }

    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            let callback = self.onPlaybackEnd
            self.onPlaybackEnd = nil
            self.player = nil
            callback?()
        }
    }

    // MARK: Realtime STT

    /// What `startCapture` brought up: the running engine, the rate its chunks are sent at,
    /// and the buffer a conversation's capture keeps.
    private struct CaptureStart: @unchecked Sendable {
        let engine: AVAudioEngine
        let sampleRate: Int
        let retained: BufferedSpeechAudio?
    }

    /// The queue the microphone is brought up on with `voiceStartOffMain`: one at a time, in
    /// order with the session's deactivations.
    private nonisolated static var audioSetupQueue: DispatchQueue { VoiceAudioSession.captureQueue }

    /// The session (when asked), the engine, its tap and its start. Safe on any thread: it
    /// touches only AVFoundation and what it is given, and reaches the provider only through
    /// `level`, which hops to the main actor itself.
    private nonisolated static func startCapture(configureSession: Bool, buffered: Bool, sink: PendingAudioSink,
                                                 level: @escaping @Sendable (Float) -> Void) throws -> CaptureStart {
        if configureSession { try VoiceAudioSession.configureForRecordingOnAnyThread() }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // The microphone's own rate goes no further than the tap.
        guard let downsampler = SpeechAudioDownsampler(input: format) else {
            throw ProviderError.unsupportedSampleRate(format.sampleRate)
        }
        let sampleRate = downsampler.sampleRate
        let retainedAudio = buffered ? BufferedSpeechAudio(sampleRate: sampleRate) : nil
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let frames = Int(buffer.frameLength)
            var energy: Float = 0
            for i in 0..<frames {
                let sample = max(-1.0, min(1.0, channel[i]))
                energy += sample * sample
            }
            if frames > 0 { level((energy / Float(frames)).squareRoot()) }
            guard let payloadData = downsampler.convert(buffer), !payloadData.isEmpty else { return }
            if let retainedAudio {
                retainedAudio.append(payloadData, voiced: frames > 0 && (energy / Float(frames)).squareRoot() > 0.012)
                return
            }
            let payload: [String: Any] = [
                "message_type": "input_audio_chunk",
                "audio_base_64": payloadData.base64EncodedString(),
                "sample_rate": sampleRate,
            ]
            if let json = try? JSONSerialization.data(withJSONObject: payload),
               let text = String(data: json, encoding: .utf8) {
                sink.push(text)
            }
        }
        engine.prepare()
        try engine.start()
        return CaptureStart(engine: engine, sampleRate: sampleRate, retained: retainedAudio)
    }

    /// Brings the mic up FIRST, then mints the token and opens the socket.
    ///
    /// The original order did the network work first and started capture last,
    /// so the entire round trip — an authenticated token mint plus a WebSocket
    /// handshake, comfortably a second on cellular — sat between the UI saying
    /// "Listening" and any audio being recorded. Everything said in that window
    /// was gone. Now capture starts immediately and chunks recorded before the
    /// socket attaches are held in order and flushed the moment it does.
    public func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {
        guard !transcribing else { return }
        let captureID = UUID()
        transcriptionID = captureID
        self.onEvent = onEvent

        do {
            try SpeechPrivacyRequirements.validate(requiresSpeechRecognition: false)
            // Use the shared Mac capture-permission path on Catalyst.
            // AVAudioApplication also supports Catalyst; either API requires
            // the host's audio-input entitlement when Hardened Runtime is on.
            #if os(iOS) && !targetEnvironment(macCatalyst)
            let permitted = await AVAudioApplication.requestRecordPermission()
            #else
            let permitted = await AVCaptureDevice.requestAccess(for: .audio)
            #endif
            guard transcriptionID == captureID else { return }
            guard permitted else { throw ProviderError.microphoneDenied }

            // Captured strongly by the tap so the audio thread never reaches back
            // through `self` for the socket (it may not exist yet).
            let sink = PendingAudioSink()
            let buffered = bufferedConversationTranscription
            // Mic energy tells the caller the user is still talking even when
            // the transcript stream has gone quiet — see TranscriptionEvent.
            let level: @Sendable (Float) -> Void = { [weak self] rms in
                Task { @MainActor [weak self] in
                    guard let self, self.transcriptionID == captureID else { return }
                    self.onEvent?(.audioLevel(rms))
                }
            }
            let started: CaptureStart
            #if DEBUG
            let setupBegan = DebugProbes.off ? nil : CACurrentMediaTime()
            #endif
            let offMain = NativeChatPerformance.isEnabled(.voiceStartOffMain)
            if offMain {
                // `voiceStartOffMain`: the session, the engine and its start on a queue of
                // their own. On Peter's Duo they held the main thread 116-245 ms each time
                // voice mode started (AVFAudio waiting in mach_msg, 19 November 2026).
                let configure = !VoiceAudioSession.isHeld
                started = try await withCheckedThrowingContinuation { continuation in
                    Self.audioSetupQueue.async {
                        do {
                            continuation.resume(returning: try Self.startCapture(
                                configureSession: configure, buffered: buffered, sink: sink, level: level))
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
                // stopTranscription() while the engine was starting: this capture is no
                // longer wanted, and nothing else knows about its engine.
                guard transcriptionID == captureID else {
                    started.engine.stop()
                    started.engine.inputNode.removeTap(onBus: 0)
                    VoiceAudioSession.releaseIfIdleOnCaptureQueue()
                    return
                }
            } else {
                try VoiceAudioSession.configureForRecording()
                started = try Self.startCapture(configureSession: false, buffered: buffered, sink: sink, level: level)
            }
            #if DEBUG
            if let setupBegan {
                PerfJournal.append(String(format: "[VOICESTART] offMain=%@ live after %.0f ms", offMain ? "on" : "off",
                                          (CACurrentMediaTime() - setupBegan) * 1000))
            }
            #endif
            audioSink = sink
            audioEngine = started.engine
            bufferedAudio = started.retained
            let sampleRate = started.sampleRate
            let retainedAudio = started.retained

            if let retainedAudio {
                let streamID = UUID().uuidString
                let stream = ElevenLabsTranscriptionStream(
                    audio: retainedAudio, previouslyConnected: cloudPreviouslyConnected, diagnosticID: streamID,
                    connect: { [weak self] in
                        guard let self, self.transcriptionID == captureID else { throw CancellationError() }
                        return try await self.makeBufferedSocket(sampleRate: sampleRate, captureID: captureID, streamID: streamID)
                    }, event: { [weak self] event in
                        guard let self, self.transcriptionID == captureID else { return }
                        switch event {
                        case .connectionReady:
                            self.cloudPreviouslyConnected = true
                            self.onEvent?(event)
                        case .error(let message): self.finish(error: message)
                        case .audioGap(let message): self.finish(error: message, audioGap: true)
                        default: self.onEvent?(event)
                        }
                    })
                transcriptionStream = stream
                stream.start()
                return
            }

            // Mic is hot from here — the handshake below no longer costs the user
            // the start of their sentence.
            struct TokenResponse: Decodable { let token: String }
            let tokenData = try await send(path: "api/v1/speech/realtime-token", method: "POST")
            let singleUseToken = try JSONDecoder().decode(TokenResponse.self, from: tokenData).token
            // stopTranscription() while the token was in flight.
            guard transcriptionID == captureID else { return }

            var components = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
            var queryItems = [
                URLQueryItem(name: "token", value: singleUseToken),
                URLQueryItem(name: "model_id", value: "scribe_v2_realtime"),
                URLQueryItem(name: "audio_format", value: "pcm_\(sampleRate)"),
                URLQueryItem(name: "commit_strategy", value: "vad"),
            ]
            let language = SpeechPreferences.speechLanguage
            if language != "auto", !language.isEmpty {
                queryItems.append(URLQueryItem(name: "language_code", value: language))
            }
            for keyterm in SpeechPreferences.speechKeyterms {
                queryItems.append(URLQueryItem(name: "keyterms", value: keyterm))
            }
            components.queryItems = queryItems
            let ws = (directAPI == nil ? URLSession.shared : directSocketSession).webSocketTask(with: components.url!)
            wsTask = ws
            ws.resume()
            listen(on: ws, captureID: captureID)
            sink.attach(ws)
        } catch {
            // A cancelled attempt may fail after another attempt has started.
            // Its failure must never tear down that newer microphone/socket.
            guard transcriptionID == captureID else { return }
            voiceDiagnostic("[VOICE-STT] capture setup failed \(voiceErrorMetadata(error))", level: .error)
            teardownCapture()
            throw error
        }
    }

    private func makeBufferedSocket(sampleRate: Int, captureID: UUID, streamID: String) async throws -> any RealtimeSpeechSocket {
        struct TokenResponse: Decodable { let token: String }
        let data = try await send(path: "api/v1/speech/realtime-token", method: "POST")
        let token = try JSONDecoder().decode(TokenResponse.self, from: data).token
        guard transcriptionID == captureID else { throw CancellationError() }
        var url = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        var query = [URLQueryItem(name: "token", value: token),
                     URLQueryItem(name: "model_id", value: "scribe_v2_realtime"),
                     URLQueryItem(name: "audio_format", value: "pcm_\(sampleRate)"),
                     URLQueryItem(name: "commit_strategy", value: "manual")]
        let language = SpeechPreferences.speechLanguage
        if language != "auto", !language.isEmpty { query.append(URLQueryItem(name: "language_code", value: language)) }
        for term in SpeechPreferences.speechKeyterms { query.append(URLQueryItem(name: "keyterms", value: term)) }
        url.queryItems = query
        let task = (directAPI == nil ? URLSession.shared : directSocketSession).webSocketTask(with: url.url!)
        // Before resume: the handshake's metrics are what gets logged.
        task.delegate = SpeechSocketMetrics.shared
        task.taskDescription = streamID
        return URLSessionSpeechSocket(task)
    }

    func finishBufferedTranscription() async throws {
        guard let stream = transcriptionStream, let audio = bufferedAudio else { return }
        // Stop accepting new audio, but keep the stream alive until every
        // recorded frame has a final transcript. No partial message is sent.
        audio.finishCapture()
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        try await stream.finish()
    }

    /// Tears the mic down without emitting `.ended` — used when start-up fails
    /// after capture is already running. The caller is throwing, and the
    /// controller answers `.ended` by scheduling a restart.
    private func teardownCapture() {
        transcriptionID = nil
        transcriptionStream?.stop()
        transcriptionStream = nil
        bufferedAudio?.clear()
        bufferedAudio = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        audioSink?.close()
        audioSink = nil
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
        onEvent = nil
        if NativeChatPerformance.isEnabled(.voiceStartOffMain) {
            VoiceAudioSession.releaseIfIdleOnCaptureQueue()
        } else {
            VoiceAudioSession.releaseIfIdle()
        }
    }

    public func stopTranscription() {
        finish(error: nil)
    }

    private func listen(on socket: URLSessionWebSocketTask, captureID: UUID) {
        socket.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.transcriptionID == captureID, self.wsTask === socket else { return }
                switch result {
                case .failure(let error):
                    var detail = self.directAPI == nil ? error.localizedDescription : "ElevenLabs transcription disconnected. Check your network and ElevenLabs account."
                    if self.directAPI == nil, socket.closeCode != .invalid {
                        let reason = socket.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        detail += " [ws close \(socket.closeCode.rawValue)\(reason.isEmpty ? "" : ": " + reason)]"
                    }
                    self.finish(error: detail)
                case .success(let message):
                    let text: String?
                    switch message {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let text { self.handleFrame(text) }
                    // An error frame may have finished this capture. Process
                    // it before scheduling another receive on the SAME socket.
                    if self.transcriptionID == captureID, self.wsTask === socket {
                        self.listen(on: socket, captureID: captureID)
                    }
                }
            }
        }
    }

    private func handleFrame(_ frame: String) {
        guard transcribing,
              let data = frame.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = json["message_type"] as? String else { return }
        let text = json["text"] as? String ?? ""
        switch kind {
        case "partial_transcript":
            onEvent?(.partial(text))
        case "committed_transcript", "committed_transcript_with_timestamps":
            if !text.isEmpty { onEvent?(.committed(text)) }
        default:
            // Failures arrive as frames (auth_error, quota_exceeded, …) right
            // before the server closes the socket. Surface the server's own
            // words — the close alone only yields a useless POSIX
            // "Socket is not connected".
            if kind.contains("error") || kind == "quota_exceeded" {
                let detail = (json["error"] as? String)
                    ?? (json["message"] as? String)
                    ?? kind
                finish(error: directAPI == nil ? "ElevenLabs: \(detail)" : (kind == "quota_exceeded" ? "ElevenLabs quota reached. Check your account." : "ElevenLabs transcription failed. Check your key permissions and account."))
            }
        }
    }

    private func finish(error: String?, audioGap: Bool = false) {
        guard transcribing else { return }
        let callback = onEvent
        teardownCapture()
        if let error { callback?(audioGap ? .audioGap(error) : .error(error)) }
        callback?(.ended)
    }
}
