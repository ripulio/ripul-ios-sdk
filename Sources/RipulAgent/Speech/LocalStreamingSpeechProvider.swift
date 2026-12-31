import Foundation
import AVFoundation

/// Lifecycle status for an on-demand local streaming STT model (FluidAudio
/// Nemotron Core ML or Voxtral Mini 4B Realtime MLX).
public enum LocalSTTModelStatus: Equatable, Sendable {
    case notInstalled
    case downloading(Double)
    case loading
    case ready
    case failed(String)
}

/// An active streaming speech-to-text session backed by a local model.
/// All closures are invoked sequentially off the main thread.
public struct LocalSTTSession: Sendable {
    /// Feed 16 kHz mono Float32 PCM samples (`-1.0 ... 1.0`).
    public var feedSamples: @Sendable ([Float]) async throws -> Void
    /// Flush any buffered tail audio and return the finalized transcript text.
    public var finish: @Sendable () async throws -> String
    /// Abort the session without waiting for finalization.
    public var cancel: @Sendable () async -> Void

    public init(
        feedSamples: @escaping @Sendable ([Float]) async throws -> Void,
        finish: @escaping @Sendable () async throws -> String,
        cancel: @escaping @Sendable () async -> Void
    ) {
        self.feedSamples = feedSamples
        self.finish = finish
        self.cancel = cancel
    }
}

/// Injectable bridge to a platform-specific local streaming STT runtime
/// (`FluidAudio` Core ML or `MLXAudioSTT` Voxtral Realtime) so `RipulAgentCore`
/// stays free of heavy ML dependencies on targets that do not link them.
@available(iOS 26.0, macOS 26.0, *)
public struct LocalSTTBackend: Sendable {
    /// Fast, non-network check for whether the model weights are cached locally.
    public var isInstalled: @Sendable () -> Bool
    /// Downloads (if needed) and warms the model, emitting status updates.
    public var ensureInstalled: @Sendable (
        _ onStatus: @escaping @Sendable (LocalSTTModelStatus) -> Void
    ) async throws -> Void
    /// Starts a fresh streaming session on the loaded model.
    public var startSession: @Sendable (
        _ language: String,
        _ keyterms: [String],
        _ onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> LocalSTTSession

    public init(
        isInstalled: @escaping @Sendable () -> Bool,
        ensureInstalled: @escaping @Sendable (_ onStatus: @escaping @Sendable (LocalSTTModelStatus) -> Void) async throws -> Void,
        startSession: @escaping @Sendable (_ language: String, _ keyterms: [String], _ onPartial: @escaping @Sendable (String) -> Void) async throws -> LocalSTTSession
    ) {
        self.isInstalled = isInstalled
        self.ensureInstalled = ensureInstalled
        self.startSession = startSession
    }
}

/// Tracks availability, installation, and download progress for one local STT engine.
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class LocalSTTModelStore: ObservableObject {
    public let id: String
    public let modelDisplayName: String
    public let sizeHint: String

    @Published public private(set) var status: LocalSTTModelStatus = .notInstalled
    @Published public private(set) var isAvailable: Bool = false

    fileprivate var backend: LocalSTTBackend?
    private var installTask: Task<Void, Error>?

    public init(id: String, modelDisplayName: String, sizeHint: String) {
        self.id = id
        self.modelDisplayName = modelDisplayName
        self.sizeHint = sizeHint
    }

    public func registerBackend(_ backend: LocalSTTBackend) {
        self.backend = backend
        self.isAvailable = true
        refreshStatus()
    }

    /// Re-checks whether weights are cached locally off the main thread.
    public func refreshStatus() {
        guard let backend else {
            isAvailable = false
            return
        }
        isAvailable = true
        switch status {
        case .downloading, .loading:
            return
        case .notInstalled, .ready, .failed:
            break
        }
        Task.detached(priority: .utility) { [weak self] in
            let installed = backend.isInstalled()
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch self.status {
                case .downloading, .loading:
                    return
                case .notInstalled, .ready, .failed:
                    self.status = installed ? .ready : .notInstalled
                }
            }
        }
    }

    /// Ensures the model is downloaded and warmed, deduplicating concurrent requests.
    public func ensureInstalled() async throws {
        guard let backend else {
            throw LocalStreamingSpeechProvider.ProviderError.runtimeUnavailable(modelDisplayName)
        }
        if let existing = installTask {
            return try await existing.value
        }
        let task = Task<Void, Error> { [weak self] in
            try await backend.ensureInstalled { [weak self] next in
                Task { @MainActor [weak self] in
                    self?.status = next
                }
            }
            await MainActor.run { [weak self] in
                self?.status = .ready
            }
        }
        installTask = task
        do {
            try await task.value
            installTask = nil
        } catch {
            installTask = nil
            status = .failed(error.localizedDescription)
            throw error
        }
    }
}

/// Converts hardware-rate microphone buffers into 16 kHz mono Float32 samples.
/// Confined to the `AVAudioEngine` tap callback that owns it.
private final class Float16kResampler: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let ratio: Double

    init?(input: AVAudioFormat) {
        guard input.sampleRate > 0,
              let output = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: 16_000,
                  channels: 1,
                  interleaved: false
              ),
              let converter = AVAudioConverter(from: input, to: output) else {
            return nil
        }
        if input.channelCount > 1 {
            converter.channelMap = [0]
        }
        self.converter = converter
        self.outputFormat = output
        self.ratio = 16_000.0 / input.sampleRate
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            return []
        }
        var supplied = false
        var failure: NSError?
        let status = converter.convert(to: converted, error: &failure) { _, state in
            if supplied {
                state.pointee = .noDataNow
                return nil
            }
            supplied = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, failure == nil,
              let channel = converted.floatChannelData?[0] else {
            return []
        }
        let count = Int(converted.frameLength)
        guard count > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: count))
    }
}

/// Native on-device streaming speech-to-text provider backed by an injected
/// `LocalSTTBackend` (FluidAudio Nemotron Core ML or Voxtral Mini 4B Realtime MLX).
@available(iOS 26.0, macOS 26.0, *)
@MainActor
public final class LocalStreamingSpeechProvider: NativeSpeechProviding {
    public static let fluidAudioID = "fluidaudio"
    public static let voxtralID = "voxtral"

    public static let fluidAudio = LocalStreamingSpeechProvider(
        id: fluidAudioID,
        label: "FluidAudio (Nemotron 0.6B)",
        store: LocalSTTModelStore(
            id: fluidAudioID,
            modelDisplayName: "Nemotron Streaming 0.6B",
            sizeHint: "~450 MB · Apple Neural Engine"
        )
    )

    public static let voxtral = LocalStreamingSpeechProvider(
        id: voxtralID,
        label: "Voxtral Realtime 4B (MLX)",
        store: LocalSTTModelStore(
            id: voxtralID,
            modelDisplayName: "Voxtral Mini 4B Realtime",
            sizeHint: "~2.5 GB · Apple Silicon MLX"
        )
    )

    public enum ProviderError: LocalizedError {
        case runtimeUnavailable(String)
        case microphoneDenied
        case unsupportedAudioFormat(Double)
        case ttsUnsupported

        public var errorDescription: String? {
            switch self {
            case .runtimeUnavailable(let name):
                return "\(name) is not available on this platform build."
            case .microphoneDenied:
                return "Microphone permission denied"
            case .unsupportedAudioFormat(let rate):
                return "Unsupported microphone sample rate \(Int(rate)) Hz"
            case .ttsUnsupported:
                return "This provider is speech-to-text only; use Phonon or ElevenLabs for text-to-speech."
            }
        }
    }

    public let id: String
    public let label: String
    public let store: LocalSTTModelStore

    public var isAvailable: Bool { store.isAvailable }

    private var audioEngine: AVAudioEngine?
    private var sampleContinuation: AsyncStream<[Float]>.Continuation?
    private var workerTask: Task<Void, Never>?
    private var activeSession: LocalSTTSession?
    private var onEvent: (@MainActor (SpeechService.TranscriptionEvent) -> Void)?
    private var transcriptionID: UUID?
    private var lastPartialText: String = ""
    private var isStopping = false

    private init(id: String, label: String, store: LocalSTTModelStore) {
        self.id = id
        self.label = label
        self.store = store
    }

    public static func registerBackend(_ backend: LocalSTTBackend, for id: String) {
        switch id {
        case fluidAudioID:
            fluidAudio.store.registerBackend(backend)
        case voxtralID:
            voxtral.store.registerBackend(backend)
        default:
            break
        }
    }

    // MARK: - TTS (unsupported; STT-only providers)

    public func listVoices() async throws -> [SpeechService.Voice] { [] }

    public func speak(text: String, voiceId: String?, onPlaybackEnd: (@MainActor () -> Void)?) async throws {
        throw ProviderError.ttsUnsupported
    }

    public func pauseSpeaking() {}
    public func resumeSpeaking() {}
    public func stopSpeaking() {}

    // MARK: - Live streaming STT

    public func startTranscription(onEvent: @escaping @MainActor (SpeechService.TranscriptionEvent) -> Void) async throws {
        if transcriptionID != nil {
            cancelImmediately()
        }
        guard let backend = store.backend else {
            throw ProviderError.runtimeUnavailable(store.modelDisplayName)
        }

        let captureID = UUID()
        transcriptionID = captureID
        self.onEvent = onEvent
        lastPartialText = ""
        isStopping = false

        do {
            try SpeechPrivacyRequirements.validate(requiresSpeechRecognition: false)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            let permitted = await AVAudioApplication.requestRecordPermission()
            #else
            let permitted = await AVCaptureDevice.requestAccess(for: .audio)
            #endif
            guard transcriptionID == captureID else { return }
            guard permitted else { throw ProviderError.microphoneDenied }

            try await store.ensureInstalled()
            guard transcriptionID == captureID else { return }

            let language = SpeechPreferences.speechLanguage
            let keyterms = SpeechPreferences.speechKeyterms
            let session = try await backend.startSession(language, keyterms) { [weak self] partial in
                Task { @MainActor [weak self] in
                    guard let self, self.transcriptionID == captureID, !self.isStopping else { return }
                    let cleaned = partial.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty, cleaned != self.lastPartialText else { return }
                    self.lastPartialText = cleaned
                    self.onEvent?(.partial(cleaned))
                }
            }
            guard transcriptionID == captureID else {
                await session.cancel()
                return
            }
            activeSession = session

            let (sampleStream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .unbounded)
            sampleContinuation = continuation

            let level: @Sendable (Float) -> Void = { [weak self] rms in
                Task { @MainActor [weak self] in
                    guard let self, self.transcriptionID == captureID, !self.isStopping else { return }
                    self.onEvent?(.audioLevel(rms))
                }
            }
            let engine = try await Self.startAudioCapture(continuation: continuation, level: level)
            guard transcriptionID == captureID else {
                engine.stop()
                engine.inputNode.removeTap(onBus: 0)
                continuation.finish()
                await session.cancel()
                VoiceAudioSession.releaseIfIdle()
                return
            }
            audioEngine = engine
            onEvent(.connectionReady)

            workerTask = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    for await samples in sampleStream {
                        if Task.isCancelled { break }
                        try await session.feedSamples(samples)
                    }
                    if Task.isCancelled {
                        await session.cancel()
                        return
                    }
                    let finalized = try await session.finish()
                    await MainActor.run { [weak self] in
                        self?.completeStop(captureID: captureID, finalText: finalized, errorMessage: nil)
                    }
                } catch {
                    if Task.isCancelled {
                        await session.cancel()
                        return
                    }
                    await MainActor.run { [weak self] in
                        self?.completeStop(captureID: captureID, finalText: nil, errorMessage: error.localizedDescription)
                    }
                }
            }
        } catch {
            if transcriptionID == captureID {
                cancelImmediately()
            }
            throw error
        }
    }

    public func stopTranscription() {
        guard let captureID = transcriptionID, !isStopping else { return }
        isStopping = true
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        sampleContinuation?.finish()
        sampleContinuation = nil

        // Watchdog so a slow model flush can never wedge voice mode or dictation.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.transcriptionID == captureID else { return }
            self.workerTask?.cancel()
            self.completeStop(captureID: captureID, finalText: nil, errorMessage: nil)
        }
    }

    private func completeStop(captureID: UUID, finalText: String?, errorMessage: String?) {
        guard transcriptionID == captureID else { return }
        let callback = onEvent
        let fallbackPartial = lastPartialText
        transcriptionID = nil
        onEvent = nil
        activeSession = nil
        workerTask = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        sampleContinuation?.finish()
        sampleContinuation = nil
        lastPartialText = ""
        isStopping = false
        VoiceAudioSession.releaseIfIdle()

        let resolved = (finalText ?? fallbackPartial).trimmingCharacters(in: .whitespacesAndNewlines)
        if !resolved.isEmpty {
            callback?(.committed(resolved))
        }
        if let errorMessage, !errorMessage.isEmpty {
            callback?(.error(errorMessage))
        }
        callback?(.ended)
    }

    private func cancelImmediately() {
        let session = activeSession
        transcriptionID = nil
        onEvent = nil
        activeSession = nil
        workerTask?.cancel()
        workerTask = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        sampleContinuation?.finish()
        sampleContinuation = nil
        lastPartialText = ""
        isStopping = false
        if let session {
            Task.detached(priority: .utility) { await session.cancel() }
        }
        VoiceAudioSession.releaseIfIdle()
    }

    private nonisolated static func startAudioCapture(
        continuation: AsyncStream<[Float]>.Continuation,
        level: @escaping @Sendable (Float) -> Void
    ) async throws -> AVAudioEngine {
        try await withCheckedThrowingContinuation { resume in
            VoiceAudioSession.captureQueue.async {
                do {
                    try VoiceAudioSession.configureForRecordingOnAnyThread()
                    let engine = AVAudioEngine()
                    let input = engine.inputNode
                    let format = input.outputFormat(forBus: 0)
                    guard let resampler = Float16kResampler(input: format) else {
                        throw ProviderError.unsupportedAudioFormat(format.sampleRate)
                    }
                    input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                        if let channel = buffer.floatChannelData?[0] {
                            let frames = Int(buffer.frameLength)
                            if frames > 0 {
                                var energy: Float = 0
                                for i in 0..<frames {
                                    let sample = max(-1.0, min(1.0, channel[i]))
                                    energy += sample * sample
                                }
                                level((energy / Float(frames)).squareRoot())
                            }
                        }
                        let samples = resampler.convert(buffer)
                        if !samples.isEmpty {
                            continuation.yield(samples)
                        }
                    }
                    engine.prepare()
                    try engine.start()
                    resume.resume(returning: engine)
                } catch {
                    resume.resume(throwing: error)
                }
            }
        }
    }
}
