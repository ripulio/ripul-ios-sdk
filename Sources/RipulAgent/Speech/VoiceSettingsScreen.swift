import SwiftUI
import Speech

/// Voice & speech hub — reached from the root of Settings (promoted out of
/// Debug once voice grew real user-facing controls). Dictation provider,
/// conversation-mode presentation, recognition language, and the sandbox.
/// iOS pushes it in the settings NavigationStack; macOS presents it in a
/// sheet wrapped in its own NavigationStack (so the sandbox link pushes).
@available(iOS 26.0, macOS 26.0, *)
public struct VoiceSettingsScreen: View {
    let tokenProvider: () -> String?

    public init(tokenProvider: @escaping () -> String?) { self.tokenProvider = tokenProvider }

    @AppStorage(SpeechPreferences.dictationProviderKey, store: SpeechPreferences.store) private var chatDictationProvider = "apple"
    @AppStorage(SpeechPreferences.ttsProviderKey, store: SpeechPreferences.store) private var ttsProvider = "elevenlabs"
    @AppStorage(SpeechPreferences.phononVoiceKey, store: SpeechPreferences.store) private var phononVoiceId = PhononNativeSpeechProvider.defaultVoiceId
    // Must match SpeechPreferences.voiceModeStyle's fallback, or the picker
    // shows a selection the app is not actually using.
    @AppStorage(SpeechPreferences.voiceModeStyleKey, store: SpeechPreferences.store) private var voiceModeStyle = "compact"
    @AppStorage(SpeechPreferences.voiceSendModeKey, store: SpeechPreferences.store) private var voiceSendMode = SpeechPreferences.defaultVoiceSendMode.rawValue
    @AppStorage(SpeechPreferences.sayStopToInterruptKey, store: SpeechPreferences.store) private var sayStopToInterrupt = false
    @AppStorage(SpeechPreferences.speechLanguageKey, store: SpeechPreferences.store) private var speechLanguage = "en"
    @AppStorage(SpeechPreferences.speechKeytermsKey, store: SpeechPreferences.store) private var speechKeyterms = "Ripul"
    @AppStorage(SpeechPreferences.speechPaceKey, store: SpeechPreferences.store) private var speechPace = 1.0
    @AppStorage(SpeechPreferences.speechExpressivenessKey, store: SpeechPreferences.store) private var speechExpressiveness = 0.35

    /// A site key's voice profile can lock speech config. When it does, these
    /// controls still show the effective values but stop accepting edits —
    /// silently ignoring them would read as a broken settings screen.
    private var isManaged: Bool { !BundledAgentRuntime.isEnabled && SpeechPreferences.isManagedByProfile }
    @State private var hasDeviceKey = DeviceSpeechCredentials.isConfigured
    @ObservedObject private var fluidAudioStore = LocalStreamingSpeechProvider.fluidAudio.store
    @ObservedObject private var voxtralStore = LocalStreamingSpeechProvider.voxtral.store

    /// What "no choice" means: the site key's model when its profile names
    /// one, otherwise the built-in default.
    private var defaultModelLabel: String {
        let id = SpeechPreferences.activeProfile?.ttsModelId ?? ElevenLabsModelOption.defaultModelId
        let label = ElevenLabsModelOption.named(id)?.label ?? id
        return SpeechPreferences.activeProfile?.ttsModelId == nil ? "Default (\(label))" : "Site default (\(label))"
    }

    public var body: some View {
        Form {
            DeviceSpeechKeySection()
            if isManaged {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Managed by \(SpeechPreferences.managingProfileName ?? "this site key")").ripulText()
                            Text("Voice and recognition settings are managed here. You can still choose when to send your messages.")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    } icon: {
                        Image(systemName: "lock.fill")
                    }
                    .uiKitIdentifier("VoiceSettingsScreen.managedBanner")
                }.ripulThemedListRows()
            }

            Section {
                RipulPicker(selection: $ttsProvider) {
                    Text("Phonon (on-device)").tag("phonon")
                    Text("ElevenLabs").tag("elevenlabs")
                        .disabled(BundledAgentRuntime.isEnabled && !hasDeviceKey)
                } label: {
                    Label("Speech provider", systemImage: "speaker.wave.2.bubble")
                }
                .uiKitIdentifier("VoiceSettingsScreen.ttsProvider")

                if ttsProvider == "phonon" || (BundledAgentRuntime.isEnabled && !hasDeviceKey) {
                    RipulPicker(selection: $phononVoiceId) {
                        ForEach(PhononNativeSpeechProvider.builtInVoiceCatalog) { voice in
                            Text(voice.displayLabel).tag(voice.id)
                        }
                    } label: {
                        Label("Phonon voice", systemImage: "person.wave.2")
                    }
                    .uiKitIdentifier("VoiceSettingsScreen.phononVoice")

                    PhononModelStatusRow()
                }
            } header: { RipulSectionHeader {
                Text("Text to speech")
            } } footer: { RipulSectionFooter {
                Text("Phonon 31m runs locally on the Apple Neural Engine with zero cloud latency or cost; ElevenLabs streams cloud voices.")
            } }.ripulThemedListRows()
            .disabled(isManaged)

            if ttsProvider == "elevenlabs" && !(BundledAgentRuntime.isEnabled && !hasDeviceKey) {
                Section {
                    ForEach(SpeechRole.allCases, id: \.self) { role in
                        ElevenLabsModelPicker(role: role, defaultLabel: defaultModelLabel)
                    }
                } header: { RipulSectionHeader {
                    Text("ElevenLabs models")
                } } footer: { RipulSectionFooter {
                    Text("Replies are what conversation mode says back, acknowledgements are the short lines while the agent works, and read aloud is the speaker button on a message. "
                         + ElevenLabsModelOption.all.map { "\($0.label): \($0.summary)" }.joined(separator: " "))
                } }.ripulThemedListRows()
                .disabled(isManaged)
            }

            Section {
                RipulPicker(selection: $chatDictationProvider) {
                    Text("Apple (on-device)").tag("apple")
                    if fluidAudioStore.isAvailable || chatDictationProvider == LocalStreamingSpeechProvider.fluidAudioID {
                        Text("FluidAudio (Nemotron 0.6B)").tag(LocalStreamingSpeechProvider.fluidAudioID)
                    }
                    if voxtralStore.isAvailable || chatDictationProvider == LocalStreamingSpeechProvider.voxtralID {
                        Text("Voxtral Realtime 4B (MLX)").tag(LocalStreamingSpeechProvider.voxtralID)
                    }
                    Text("ElevenLabs").tag("elevenlabs")
                        .disabled(BundledAgentRuntime.isEnabled && !hasDeviceKey)
                } label: {
                    Label("Dictation provider", systemImage: "mic.badge.plus")
                }
                .uiKitIdentifier("VoiceSettingsScreen.dictationProvider")

                if chatDictationProvider == LocalStreamingSpeechProvider.fluidAudioID && fluidAudioStore.isAvailable {
                    LocalSTTModelStatusRow(store: fluidAudioStore)
                } else if chatDictationProvider == LocalStreamingSpeechProvider.voxtralID && voxtralStore.isAvailable {
                    LocalSTTModelStatusRow(store: voxtralStore)
                }
            } header: { RipulSectionHeader {
                Text("Recognition")
            } } footer: { RipulSectionFooter {
                Text("Apple, FluidAudio, and Voxtral run locally on this device; ElevenLabs uses cloud transcription. Local models download on demand. Your choice is saved in this app and is not synced to other apps or devices.")
            } }.ripulThemedListRows()
            .disabled(isManaged)

            Section {
                TextField("Ripul, WKWebView, xcodegen…", text: $speechKeyterms, axis: .vertical)
                    .lineLimit(1...3)
                    .autocorrectionDisabled()
                    .uiKitIdentifier("VoiceSettingsScreen.keyterms")
            } header: { RipulSectionHeader {
                Text("Key terms")
            } } footer: { RipulSectionFooter {
                Text("Comma-separated names and jargon the recognizer should prefer — product names, technical terms. Applies to ElevenLabs and FluidAudio recognition.")
            } }.ripulThemedListRows()
            .disabled(isManaged)

            Section {
                RipulPicker(selection: $voiceModeStyle) {
                    Text("Full screen").tag("fullscreen")
                    Text("Compact panel").tag("compact")
                } label: {
                    Label("Voice mode style", systemImage: "rectangle.bottomthird.inset.filled")
                }
                .uiKitIdentifier("VoiceSettingsScreen.voiceModeStyle")
            } header: { RipulSectionHeader {
                Text("Conversation mode")
            } } footer: { RipulSectionFooter {
                Text("Tap the mic in chat to start a hands-free conversation; double-tap for dictation into the text box.")
            } }.ripulThemedListRows()
            .disabled(isManaged)

            Section {
                RipulPicker("Send messages", selection: $voiceSendMode) {
                    Text("Detect pauses automatically").tag(VoiceSendMode.automatic.rawValue)
                    Text("Say \"Send command\"").tag(VoiceSendMode.sendCommand.rawValue)
                }
                .uiKitIdentifier("VoiceSettingsScreen.voiceSendMode")
            } header: { RipulSectionHeader {
                Text("Sending in conversation mode")
            } } footer: { RipulSectionFooter {
                Text(voiceSendMode == VoiceSendMode.sendCommand.rawValue
                     ? "Finish with \"Send command\" and pause briefly. The closing phrase is removed before sending. Other pauses let you keep thinking; you can also tap Send. Saved in this app on this device."
                     : "Messages send automatically when you pause speaking. You can also tap Send. Saved in this app on this device.")
            } }.ripulThemedListRows()

            Section {
                Toggle("Say \"Stop\" to interrupt", isOn: $sayStopToInterrupt)
                    .uiKitIdentifier("VoiceSettingsScreen.sayStopToInterrupt")
                    .onChange(of: sayStopToInterrupt) { _, on in
                        // The listener uses on-device recognition, which needs
                        // this permission even when dictation uses ElevenLabs.
                        // Ask here rather than mid-readout.
                        if on { SFSpeechRecognizer.requestAuthorization { _ in } }
                    }
            } header: { RipulSectionHeader {
                Text("Interrupting")
            } } footer: { RipulSectionFooter {
                Text("Experimental. While Ripul is talking, the microphone stays on and listens only for \"stop\", \"pause\" or \"wait\", using speech recognition on this device. Tapping always works. Saved in this app on this device.")
            } }.ripulThemedListRows()

            Section {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Label("Pace", systemImage: "hare")
                        Spacer()
                        Text(String(format: "%.2f×", speechPace))
                            .foregroundStyle(.ripul(.textSecondary))
                            .monospacedDigit()
                    }
                    Slider(value: $speechPace, in: 0.7...1.2, step: 0.05)
                        .uiKitIdentifier("VoiceSettingsScreen.pace")
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Label("Expressiveness", systemImage: "theatermasks")
                        Spacer()
                        Text(String(format: "%.0f%%", speechExpressiveness * 100))
                            .foregroundStyle(.ripul(.textSecondary))
                            .monospacedDigit()
                    }
                    Slider(value: $speechExpressiveness, in: 0...1, step: 0.05)
                        .uiKitIdentifier("VoiceSettingsScreen.expressiveness")
                }
            } header: { RipulSectionHeader {
                Text("Delivery")
            } } footer: { RipulSectionFooter {
                Text("Applies to ElevenLabs speech — replies, acknowledgments, and read-aloud. Higher expressiveness is livelier but slightly less steady. Eleven v4 ignores Pace.")
            } }.ripulThemedListRows()
            .disabled(isManaged)

            Section(themed: "Language") {
                RipulPicker(selection: $speechLanguage) {
                    Text("English").tag("en")
                    Text("German").tag("de")
                    Text("Dutch").tag("nl")
                    Text("French").tag("fr")
                    Text("Spanish").tag("es")
                    Text("Italian").tag("it")
                    Text("Portuguese").tag("pt")
                    Text("Auto-detect").tag("auto")
                } label: {
                    Label("Speech language", systemImage: "globe")
                }
                .uiKitIdentifier("VoiceSettingsScreen.speechLanguage")
            }.ripulThemedListRows()
            .disabled(isManaged)

            Section(themed: "Testing") {
                NavigationLink {
                    SpeechSandboxScreen(tokenProvider: tokenProvider)
                } label: {
                    Label("Speech Sandbox", systemImage: "waveform")
                }
                .uiKitIdentifier("VoiceSettingsScreen.speechSandbox")
            }.ripulThemedListRows()
        }.ripulThemedList()
        .navigationTitle("Voice")
        .toolbar { ScreenHelpToolbar(key: "voice") }
        .onReceive(NotificationCenter.default.publisher(for: DeviceSpeechCredentials.changed)) { _ in hasDeviceKey = DeviceSpeechCredentials.isConfigured }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
    }
}

/// One job's ElevenLabs model, stored per role in the speech preferences.
@available(iOS 26.0, macOS 26.0, *)
private struct ElevenLabsModelPicker: View {
    let role: SpeechRole
    let defaultLabel: String
    @AppStorage private var modelId: String

    init(role: SpeechRole, defaultLabel: String) {
        self.role = role
        self.defaultLabel = defaultLabel
        _modelId = AppStorage(wrappedValue: "", SpeechPreferences.ttsModelKey(for: role), store: SpeechPreferences.store)
    }

    var body: some View {
        RipulPicker(selection: $modelId) {
            Text(defaultLabel).tag("")
            ForEach(ElevenLabsModelOption.all) { model in
                Text(model.label).tag(model.id)
            }
        } label: {
            Label(role.title, systemImage: icon)
        }
        .uiKitIdentifier("VoiceSettingsScreen.ttsModel.\(role.rawValue)")
    }

    private var icon: String {
        switch role {
        case .reply: return "bubble.left.and.text.bubble.right"
        case .acknowledgement: return "checkmark.bubble"
        case .readAloud: return "speaker.wave.2"
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct PhononModelStatusRow: View {
    @ObservedObject private var store = PhononModelStore.shared

    var body: some View {
        HStack(spacing: 10) {
            switch store.status {
            case .notInstalled:
                Label("Phonon 31m model", systemImage: "arrow.down.circle")
                Spacer()
                Button("Download") {
                    Task { try? await store.ensureInstalled() }
                }
                .uiKitIdentifier("VoiceSettingsScreen.phononDownload")
            case .downloading(let progress):
                Label("Downloading Phonon 31m…", systemImage: "arrow.down.circle")
                Spacer()
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .monospacedDigit()
            case .extracting:
                Label("Installing Phonon 31m…", systemImage: "shippingbox")
                Spacer()
                ProgressView()
            case .compiling:
                Label("Compiling for Neural Engine…", systemImage: "cpu")
                Spacer()
                ProgressView()
            case .ready:
                Label("Phonon 31m model", systemImage: "checkmark.circle.fill")
                Spacer()
                Text("Installed on device")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            case .failed(let message):
                VStack(alignment: .leading, spacing: 2) {
                    Label("Phonon 31m setup failed", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.ripul(.danger))
                    Text(message)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer()
                Button("Retry") {
                    Task { try? await store.ensureInstalled() }
                }
            }
        }
        .uiKitIdentifier("VoiceSettingsScreen.phononStatus")
        .onAppear { store.refreshStatus() }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct LocalSTTModelStatusRow: View {
    @ObservedObject var store: LocalSTTModelStore

    var body: some View {
        HStack(spacing: 10) {
            switch store.status {
            case .notInstalled:
                VStack(alignment: .leading, spacing: 2) {
                    Label(store.modelDisplayName, systemImage: "arrow.down.circle")
                    Text(store.sizeHint)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer()
                Button("Download") {
                    Task { try? await store.ensureInstalled() }
                }
                .uiKitIdentifier("VoiceSettingsScreen.localSTTDownload.\(store.id)")
            case .downloading(let progress):
                Label("Downloading \(store.modelDisplayName)…", systemImage: "arrow.down.circle")
                Spacer()
                if progress > 0 {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .monospacedDigit()
                } else {
                    ProgressView()
                }
            case .loading:
                Label("Loading \(store.modelDisplayName)…", systemImage: "cpu")
                Spacer()
                ProgressView()
            case .ready:
                Label(store.modelDisplayName, systemImage: "checkmark.circle.fill")
                Spacer()
                Text("Installed on device")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            case .failed(let message):
                VStack(alignment: .leading, spacing: 2) {
                    Label("\(store.modelDisplayName) setup failed", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.ripul(.danger))
                    Text(message)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer()
                Button("Retry") {
                    Task { try? await store.ensureInstalled() }
                }
            }
        }
        .uiKitIdentifier("VoiceSettingsScreen.localSTTStatus.\(store.id)")
        .onAppear { store.refreshStatus() }
    }
}
