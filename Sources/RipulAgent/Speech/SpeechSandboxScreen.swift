import SwiftUI

/// Native speech sandbox — reached from Settings → Debug. Switches between
/// speech engines through NativeSpeechProviding (the Swift mirror of the web
/// app's provider model): Apple's on-device engine, or ElevenLabs through the
/// same worker routes and single-use-token custody the web provider uses.
/// iOS pushes it in the settings NavigationStack; macOS presents it in a
/// sheet (macOS settings has no stack to push onto).
@available(iOS 26.0, macOS 26.0, *)
public struct SpeechSandboxScreen: View {
    let tokenProvider: () -> String?

    public init(tokenProvider: @escaping () -> String?) { self.tokenProvider = tokenProvider }

    @State private var providers: [any NativeSpeechProviding] = []
    @State private var selectedProviderId = "phonon"

    @State private var voices: [SpeechService.Voice] = []
    @State private var selectedVoiceId = ""
    @State private var voicesError: String?
    @State private var ttsText = "The quick brown fox jumps over the lazy dog."
    @State private var errorMessage: String?

    @State private var isTranscribing = false
    @State private var partialTranscript = ""
    @State private var committedSegments: [String] = []

    private var provider: (any NativeSpeechProviding)? {
        providers.first { $0.id == selectedProviderId }
    }

    public var body: some View {
        Form {
            Section(themed: "Provider") {
                RipulPicker("Provider", selection: $selectedProviderId) {
                    ForEach(providers, id: \.id) { p in
                        Text(p.label).tag(p.id)
                    }
                }
                .uiKitIdentifier("SpeechSandboxScreen.providerPicker")
            }.ripulThemedListRows()

            Section(themed: "Voice") {
                if let voicesError {
                    Text(voicesError).foregroundStyle(.ripul(.danger))
                } else {
                    RipulPicker("Voice", selection: $selectedVoiceId) {
                        ForEach(voices) { voice in
                            Text(voice.displayLabel).tag(voice.id)
                        }
                    }
                    .uiKitIdentifier("SpeechSandboxScreen.voicePicker")
                    LabeledContent("Available", value: "\(voices.count) voices")
                }
            }.ripulThemedListRows()

            Section(themed: "Text to speech") {
                TextField("Text", text: $ttsText, axis: .vertical)
                    .lineLimit(2...5)
                    .uiKitIdentifier("SpeechSandboxScreen.ttsText")
                HStack {
                    Button {
                        speak()
                    } label: {
                        Label("Speak", systemImage: "speaker.wave.2")
                    }
                    .disabled(ttsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .uiKitIdentifier("SpeechSandboxScreen.speakButton")
                    Spacer()
                    Button("Stop") { provider?.stopSpeaking() }
                        .uiKitIdentifier("SpeechSandboxScreen.stopSpeakingButton")
                }
                // Or a tap on either presses both, as everywhere in a list's row.
                .buttonStyle(.borderless)
            }.ripulThemedListRows()

            Section(themed: "Live transcription") {
                Button {
                    toggleTranscription()
                } label: {
                    Label(
                        isTranscribing ? "Stop transcribing" : "Start live transcription",
                        systemImage: isTranscribing ? "stop.circle" : "waveform"
                    )
                    .foregroundStyle(isTranscribing ? Color.ripul(.danger) : Color.accentColor)
                }
                .uiKitIdentifier("SpeechSandboxScreen.transcribeToggle")

                if isTranscribing || !partialTranscript.isEmpty || !committedSegments.isEmpty {
                    (Text(committedSegments.joined(separator: " "))
                        + Text(committedSegments.isEmpty ? "" : " ")
                        + Text(partialTranscript).foregroundStyle(.ripul(.textSecondary)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .uiKitIdentifier("SpeechSandboxScreen.transcript")
                } else {
                    Text("Transcript appears here.")
                        .foregroundStyle(.ripul(.textTertiary))
                }
            }.ripulThemedListRows()

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.ripul(.danger))
                        .uiKitIdentifier("SpeechSandboxScreen.error")
                }.ripulThemedListRows()
            }
        }.ripulThemedList()
        .navigationTitle("Speech Sandbox")
        .toolbar { ScreenHelpToolbar(key: "voice") }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .task {
            var list: [any NativeSpeechProviding] = [
                PhononNativeSpeechProvider.shared,
                NativeSpeechProviderFactory.elevenLabs(tokenProvider: tokenProvider),
                AppleSpeechProvider(),
            ]
            if LocalStreamingSpeechProvider.fluidAudio.isAvailable {
                list.append(LocalStreamingSpeechProvider.fluidAudio)
            }
            if LocalStreamingSpeechProvider.voxtral.isAvailable {
                list.append(LocalStreamingSpeechProvider.voxtral)
            }
            providers = list
            await loadVoices()
        }
        .onChange(of: selectedProviderId) {
            switchProvider()
        }
        .onDisappear {
            provider?.stopTranscription()
            provider?.stopSpeaking()
        }
    }

    private func switchProvider() {
        // The previous provider may still be speaking/transcribing — stop all.
        for p in providers {
            p.stopTranscription()
            p.stopSpeaking()
        }
        isTranscribing = false
        partialTranscript = ""
        committedSegments = []
        errorMessage = nil
        voices = []
        selectedVoiceId = ""
        Task { await loadVoices() }
    }

    private func loadVoices() async {
        voicesError = nil
        guard let provider else { return }
        do {
            let list = try await provider.listVoices()
            voices = list
            selectedVoiceId = list.first?.id ?? ""
        } catch {
            voicesError = error.localizedDescription
        }
    }

    private func speak() {
        errorMessage = nil
        guard let provider else { return }
        Task {
            do {
                try await provider.speak(
                    text: ttsText.trimmingCharacters(in: .whitespacesAndNewlines),
                    voiceId: selectedVoiceId.isEmpty ? nil : selectedVoiceId,
                    onPlaybackEnd: nil
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func toggleTranscription() {
        guard let provider else { return }
        if isTranscribing {
            provider.stopTranscription()
            return
        }
        errorMessage = nil
        partialTranscript = ""
        committedSegments = []
        Task {
            do {
                try await provider.startTranscription { event in
                    switch event {
                    case .partial(let text):
                        partialTranscript = text
                    case .committed(let text):
                        committedSegments.append(text)
                        partialTranscript = ""
                    case .audioLevel, .connectionReady, .recovery:
                        break
                    case .error(let message), .audioGap(let message):
                        errorMessage = message
                    case .ended:
                        isTranscribing = false
                        partialTranscript = ""
                    }
                }
                isTranscribing = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
