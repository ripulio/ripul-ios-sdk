import SwiftUI
import ThinkingOrbs
#if os(iOS)
import AVKit

/// The system audio-route picker — speaker, phone, AirPods, or the HomePod in
/// the kitchen. Deliberately the platform control rather than a hand-rolled
/// list: it enumerates AirPlay targets we have no way to discover ourselves,
/// and it is the affordance people already recognise from every other app.
private struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .ripul(system: .white)
        picker.activeTintColor = .ripul(system: .white)
        // Audio-only session; ranking video targets first would offer the
        // wrong devices.
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}
#endif

/// How often the voice orb is redrawn.
///
/// The orb is a SwiftUI canvas drawn on the main thread, and left alone it is
/// drawn once for every refresh of the display. It is on screen for as long as
/// a voice conversation lasts, which since command sessions can be many
/// minutes. On Peter's iPhone 17 Pro Max on 10 October 2026, with the phone
/// running hot, the main thread was awake 31-32% of the time with the orb up
/// and 12-15% in the same turn with it gone, and the drawing was 59-74% of the
/// main thread's samples in every minute a voice conversation was on.
///
/// Each frame is drawn from a shared clock, so a limit changes how often the
/// motion is sampled and nothing else. The small orb in the panel is 30
/// points across, stays up for minutes, and needs fewer than the full-screen
/// one. The full-screen orb is the one thing on its screen and is not up for
/// long: at 15 a second it moved in steps (Peter, 11 October 2026), so it has
/// 30.
///
/// `-perfOff orbLimit` at launch (debug builds) draws at the display's rate
/// again, and `-perfOrbFps <n>` draws both orbs n times a second, to measure
/// what a limit saves on one build.
enum VoiceOrbFrames {
    static let fullScreen: Double = 30
    static let compact: Double = 10

    static func limit(_ shipped: Double) -> Double? {
        if PerfSwitch.isOff("orbLimit") { return nil }
        #if DEBUG
        let tried = UserDefaults.standard.double(forKey: "perfOrbFps")
        if tried >= 1 { return tried }
        #endif
        return shipped
    }
}

/// Maps a voice-loop phase to its thinking-orb animation. `nil` for phases
/// that keep a non-orb presentation (notice = warning icon, inactive = none).
///
/// `micLive` splits the listening phase in two: the mic takes a beat to come
/// up (permissions, audio session, engine start, and on ElevenLabs a token
/// mint plus a socket), and anything said before it does is lost. That
/// interval gets the `.connecting` orb, not the listening one.
///
/// `playbackLive` splits the speaking phase the same way: the reply is
/// synthesized over the network before a single sample plays, so the orb
/// shouldn't perform speech over silence.
private func voiceOrbState(
    for phase: VoiceModeController.Phase,
    micLive: Bool,
    playbackLive: Bool
) -> OrbState? {
    switch phase {
    case .listening: return micLive ? .weaving : .connecting
    case .sending: return .connecting
    case .thinking: return .working
    case .speaking: return playbackLive ? .composing : .connecting
    case .paused: return .breathing
    case .notice, .inactive: return nil
    }
}

/// Full-screen hands-free voice UI: a thinking orb keyed to the loop phase,
/// live transcript, and an exit button. Tap anywhere to interrupt playback
/// (or force-send while listening); the X ends the session. The keyboard
/// button opens a typed-command field — text sent there is treated exactly
/// as if it had been spoken (the reply is spoken back).
struct VoiceModeOverlay: View {
    @ObservedObject var controller: VoiceModeController
    /// Supplies the active session + live session-list store for the
    /// progress row. Optional so the overlay renders without a bridge
    /// (previews, hosts that don't pass one).
    var bridge: AgentBridge? = nil
    var tokenProvider: (() -> String?)? = nil
    @State private var pulsing = false
    /// Typed-command entry: whether the field is up, its text, and whether
    /// we auto-paused the mic when the keyboard opened (resumed on dismiss).
    @State private var typingActive = false
    @State private var typedCommand = ""
    @State private var pausedForTyping = false
    @FocusState private var typedFieldFocused: Bool
    #if os(iOS)
    @StateObject private var keyboard = KeyboardObserver()
    @State private var navigationClearance: CGFloat = 0
    #endif

    private var orbColor: Color {
        switch controller.phase {
        case .listening: return controller.captureLive ? .ripul(.info) : .ripul(.neutral)
        case .sending: return .ripul(.neutral)
        case .thinking: return .ripul(.warning)
        // Grey, like every other not-yet-there state, until audio starts.
        case .speaking: return controller.playbackLive ? .ripul(.success) : .ripul(.neutral)
        case .paused: return .ripul(system: .systemYellow)
        case .notice: return .ripul(.danger)
        case .inactive: return .clear
        }
    }

    private var statusText: String {
        switch controller.phase {
        // Never claim to be listening before the mic is actually capturing —
        // speech in that gap is dropped, and the old copy invited it.
        case .listening:
            return controller.listeningStatus
        case .sending: return "Sending…"
        // The agent's own `speak` calls play while the turn runs, and a tap
        // skips them just as it skips a readout — so say so.
        case .thinking where controller.ambientPlaybackLive: return "Speaking — tap to skip"
        case .thinking: return "Working… \(formattedElapsed)"
        // Likewise never claim to be speaking during the synthesis round-trip —
        // "tap to skip" over silence reads as a hang.
        case .speaking:
            return controller.playbackLive ? "Speaking — tap to skip" : "Preparing speech…"
        case .paused: return "Paused — tap to resume"
        case .notice(let message): return message
        case .inactive: return ""
        }
    }

    private var formattedElapsed: String {
        let minutes = controller.thinkingSeconds / 60
        let seconds = controller.thinkingSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private var pulseDuration: Double {
        switch controller.phase {
        case .listening: return 1.1
        case .thinking: return 2.4
        case .speaking: return 0.7
        default: return 1.6
        }
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.ripul(system: .black).opacity(0.45))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    // While the typed-command field is up, a tap outside it
                    // dismisses the keyboard rather than driving the loop.
                    if typingActive { dismissTypedEntry() } else { controller.handleTap() }
                }

            VStack(spacing: 28) {
                Spacer()

                if #available(iOS 26.0, macOS 26.0, *) {
                    VoiceConversationSettingsButton(controller: controller, tokenProvider: tokenProvider, compact: false)
                }

                ZStack {
                    if let orb = voiceOrbState(
                        for: controller.phase,
                        micLive: controller.captureLive,
                        playbackLive: controller.playbackLive
                    ) {
                        // White ink on the dark scrim, tinted to the phase
                        // color so the existing color language carries over.
                        ThinkingOrbView(state: orb, theme: .dark, renderSize: 180,
                                        framesPerSecond: VoiceOrbFrames.limit(VoiceOrbFrames.fullScreen))
                            .colorMultiply(orbColor)
                    } else {
                        // Notice keeps the original glowing warning presentation.
                        Circle()
                            .fill(orbColor.opacity(0.25))
                            .frame(width: 190, height: 190)
                            .scaleEffect(pulsing ? 1.15 : 0.9)
                        Circle()
                            .fill(orbColor.opacity(0.85))
                            .frame(width: 120, height: 120)
                            .scaleEffect(pulsing ? 1.05 : 0.95)
                            .shadow(color: orbColor.opacity(0.6), radius: 30)
                        Image(systemName: orbIcon)
                            .font(.ripulIcon(size: 40, weight: .semibold))
                            .foregroundStyle(.ripul(system: .white))
                    }
                }
                .frame(width: 190, height: 190)
                .animation(
                    .easeInOut(duration: pulseDuration).repeatForever(autoreverses: true),
                    value: pulsing
                )
                .allowsHitTesting(false)
                .uiKitIdentifier("VoiceModeOverlay.orb")

                Text(statusText)
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(system: .white).opacity(0.9))
                    .uiKitIdentifier("VoiceModeOverlay.status")

                if !controller.committedText.isEmpty || !controller.partialText.isEmpty {
                    (Text(controller.committedText)
                        + Text(controller.committedText.isEmpty ? "" : " ")
                        + Text(controller.partialText).foregroundStyle(.ripul(system: .white).opacity(0.55)))
                        .font(.ripul(.body))
                        .foregroundStyle(.ripul(system: .white))
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .padding(.horizontal, 32)
                        .uiKitIdentifier("VoiceModeOverlay.transcript")
                }

                Spacer()

                sessionProgressRow

                if typingActive {
                    typedEntryRow
                        .padding(.horizontal, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                HStack(spacing: 16) {
                    if !typingActive {
                        // Send now — the override for the silence window.
                        // That window is deliberately forgiving of
                        // thinking-out-loud pauses, which is exactly what
                        // makes it feel slow once you know you've finished.
                        // Filled, and first in the row, because it is the one
                        // primary action among four pieces of chrome — and
                        // because it keeps the widest possible distance from
                        // the X that ends the conversation.
                        Button {
                            controller.sendNow()
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.ripulIcon(size: 20, weight: .bold))
                                .foregroundStyle(controller.canSendNow ? Color.ripul(system: .black) : Color.ripul(system: .white).opacity(0.45))
                                .frame(width: 56, height: 56)
                                .background(
                                    controller.canSendNow ? Color.ripul(system: .white) : Color.ripul(system: .white).opacity(0.15),
                                    in: Circle()
                                )
                                .contentShape(Circle())
                        }
                        // Kept in place rather than hidden when there's
                        // nothing to send: a control that appears and
                        // disappears mid-utterance would shuffle the whole
                        // row under the user's thumb.
                        .disabled(!controller.canSendNow)
                        .animation(.easeInOut(duration: 0.15), value: controller.canSendNow)
                        .uiKitIdentifier("VoiceModeOverlay.send")
                    }

                    #if os(iOS)
                    if !typingActive {
                        AudioRoutePicker()
                            .frame(width: 56, height: 56)
                            .background(.ripul(system: .white).opacity(0.15), in: Circle())
                            .uiKitIdentifier("VoiceModeOverlay.routePicker")
                    }
                    #endif

                    if !typingActive {
                        // Minimise — NOT the same action as the X beside it.
                        // This drops to the docked pill so the chat is visible
                        // and usable while the conversation keeps running; the
                        // X ends the conversation.
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                controller.presentation = .compact
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.ripulIcon(size: 18, weight: .semibold))
                                .foregroundStyle(.ripul(system: .white))
                                .frame(width: 56, height: 56)
                                .background(.ripul(system: .white).opacity(0.15), in: Circle())
                                .contentShape(Circle())
                        }
                        .uiKitIdentifier("VoiceModeOverlay.minimise")

                        Button {
                            showTypedEntry()
                        } label: {
                            Image(systemName: "keyboard")
                                .font(.ripulIcon(size: 18, weight: .semibold))
                                .foregroundStyle(.ripul(system: .white))
                                .frame(width: 56, height: 56)
                                .background(.ripul(system: .white).opacity(0.15), in: Circle())
                                .contentShape(Circle())
                        }
                        .uiKitIdentifier("VoiceModeOverlay.typeCommand")
                    }

                    Button {
                        controller.stop()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.ripulIcon(size: 20, weight: .bold))
                            .foregroundStyle(.ripul(system: .white))
                            .frame(width: 56, height: 56)
                            .background(.ripul(system: .white).opacity(0.15), in: Circle())
                            .contentShape(Circle())
                    }
                    .uiKitIdentifier("VoiceModeOverlay.exit")
                }
                // These labels already draw their circular controls. Suppress
                // Catalyst's default button bezel, as in the compact panel.
                .buttonStyle(.plain)
                .padding(.bottom, controlsBottomPadding)
            }
        }
        #if os(iOS)
        .background(SessionsScrollBoundsReader(gap: 0) {
            navigationClearance = $0
        })
        #endif
        .onAppear { pulsing = true }
        .onChange(of: typedFieldFocused) { focused in
            // Keyboard dismissed (or focus stolen) without a submit: close
            // the field and resume the mic if we paused it.
            if !focused, typingActive { dismissTypedEntry() }
        }
    }

    /// The same live session row the sessions list shows for a running
    /// session (minimised-state progress: current tool lozenge, plan N/M,
    /// phase indicator), so the thinking phase shows real activity instead
    /// of just elapsed seconds. Display-only: taps fall through to the
    /// overlay's whole-screen tap.
    @ViewBuilder
    private var sessionProgressRow: some View {
        if #available(iOS 26.0, macOS 26.0, *),
           let bridge, let chat = bridge.activeSession {
            UnifiedSessionRow(
                sessionStore: bridge.sessionList,
                session: UnifiedSession(
                    id: chat.id,
                    title: chat.displayName,
                    lastUsed: chat.createdAt,
                    gitBranch: nil,
                    messageCount: nil,
                    projectName: nil,
                    provider: chat.provider,
                    providerLabel: chat.providerLabel,
                    machineName: chat.remoteMachineName,
                    ripulSession: chat
                )
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .padding(.horizontal, 24)
            .uiKitIdentifier("VoiceModeOverlay.sessionRow")
        }
    }

    // MARK: - Typed command entry

    private var canSubmitTyped: Bool {
        !typedCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Bottom clearance for the control row. While the typed-command field
    /// is up it must clear the software keyboard (this overlay's VStack
    /// respects the bottom safe area, so the safe-area-adjusted height is
    /// the right inset).
    private var bottomPadding: CGFloat {
        guard typingActive else { return 36 }
        #if os(iOS)
        return max(keyboard.height + 10, 20)
        #else
        return 36
        #endif
    }

    private var controlsBottomPadding: CGFloat {
        #if os(iOS)
        // Measure the overlay's actual window bounds: some tab destinations
        // consume the safe area already, others extend underneath the bar.
        // Keyboard clearance and navigation overlap are alternatives, not sums.
        return max(bottomPadding, navigationClearance + 36)
        #else
        return bottomPadding
        #endif
    }

    /// Opens the typed-command field. A hot mic is held while typing — the
    /// silence window could otherwise auto-send ambient noise over a
    /// half-typed command. Pausing keeps any transcript; dismissing the
    /// keyboard resumes listening.
    private func showTypedEntry() {
        withAnimation { typingActive = true }
        switch controller.phase {
        case .listening, .notice:
            controller.pauseConversation()
            pausedForTyping = true
        default:
            break
        }
        typedFieldFocused = true
    }

    private func submitTypedCommand() {
        let text = typedCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typedCommand = ""
        // The send path itself un-pauses the loop — don't resume on top.
        pausedForTyping = false
        typedFieldFocused = false
        withAnimation { typingActive = false }
        controller.submitTypedUtterance(text)
    }

    private func dismissTypedEntry() {
        typedCommand = ""
        typedFieldFocused = false
        withAnimation { typingActive = false }
        if pausedForTyping {
            pausedForTyping = false
            controller.resumeConversation()
        }
    }

    /// Single-line field (Return sends, like the chat composer) with a send
    /// button, styled for the dark scrim.
    private var typedEntryRow: some View {
        HStack(spacing: 8) {
            TextField("Type a voice command…", text: $typedCommand)
                .focused($typedFieldFocused)
                .onSubmit { submitTypedCommand() }
                .submitLabel(.send)
                .font(.ripul(.body))
                .foregroundStyle(.ripul(system: .white))
                .tint(Color.ripul(system: .white))
                .padding(.leading, 14)
                .padding(.vertical, 10)
                .uiKitIdentifier("VoiceModeOverlay.typedField")
            Button {
                submitTypedCommand()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.ripulIcon(size: 15, weight: .bold))
                    .foregroundStyle(canSubmitTyped ? Color.ripul(system: .black) : Color.ripul(system: .white).opacity(0.45))
                    .frame(width: 32, height: 32)
                    .background(canSubmitTyped ? Color.ripul(system: .white) : Color.ripul(system: .white).opacity(0.2), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSubmitTyped)
            .padding(.trailing, 6)
            .uiKitIdentifier("VoiceModeOverlay.typedSend")
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.ripul(system: .white).opacity(0.25), lineWidth: 1)
        )
        .uiKitIdentifier("VoiceModeOverlay.typedEntry")
    }

    private var orbIcon: String {
        switch controller.phase {
        case .listening: return "waveform"
        case .sending: return "arrow.up"
        case .thinking: return "brain"
        case .speaking: return "speaker.wave.2.fill"
        case .paused: return "pause.fill"
        case .notice: return "exclamationmark.triangle"
        case .inactive: return ""
        }
    }
}

/// Compact voice-mode presentation — a docked pill above the composer that
/// keeps the chat visible and interactive while the hands-free loop runs.
/// Same controller, same tap semantics (skip playback / force-send).
struct VoiceModeCompactPanel: View {
    @ObservedObject var controller: VoiceModeController
    var tokenProvider: (() -> String?)? = nil
    /// The visible capsule's frame in global coordinates; nil when the caller does not track it.
    var onCapsuleFrame: ((CGRect) -> Void)? = nil
    @State private var pulsing = false

    private var accentColor: Color {
        switch controller.phase {
        case .listening: return controller.captureLive ? .ripul(.info) : .ripul(.neutral)
        case .sending: return .ripul(.neutral)
        case .thinking: return .ripul(.warning)
        case .speaking: return controller.playbackLive ? .ripul(.success) : .ripul(.neutral)
        case .paused: return .ripul(system: .systemYellow)
        case .notice: return .ripul(.danger)
        case .inactive: return .clear
        }
    }

    private var statusText: String {
        switch controller.phase {
        case .listening: return controller.listeningStatus
        case .sending: return "Sending…"
        case .thinking where controller.ambientPlaybackLive: return "Speaking — tap to skip"
        case .thinking:
            let minutes = controller.thinkingSeconds / 60
            let seconds = controller.thinkingSeconds % 60
            return String(format: "Working %d:%02d", minutes, seconds)
        case .speaking:
            return controller.playbackLive ? "Speaking — tap to skip" : "Preparing speech…"
        case .paused: return "Paused — tap to resume"
        case .notice(let message): return message
        case .inactive: return ""
        }
    }

    private var transcriptLine: String {
        let joined = controller.committedText.isEmpty
            ? controller.partialText
            : controller.committedText + " " + controller.partialText
        return joined.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let orb = voiceOrbState(
                    for: controller.phase,
                    micLive: controller.captureLive,
                    playbackLive: controller.playbackLive
                ) {
                    // Forced-dark ink so colorMultiply yields accent-colored
                    // dots on the material regardless of system appearance.
                    ThinkingOrbView(state: orb, size: .inline, theme: .dark, renderSize: 30,
                                    framesPerSecond: VoiceOrbFrames.limit(VoiceOrbFrames.compact))
                        .colorMultiply(accentColor)
                } else {
                    Circle()
                        .fill(accentColor.opacity(0.85))
                        .frame(width: 30, height: 30)
                        .scaleEffect(pulsing ? 1.12 : 0.9)
                        .shadow(color: accentColor.opacity(0.6), radius: 8)
                        .animation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: pulsing)
                }
            }
            .frame(width: 30, height: 30)
            .allowsHitTesting(false)
            .uiKitIdentifier("VoiceModeCompactPanel.orb")

            VStack(alignment: .leading, spacing: 2) {
                Text(statusText).ripulText()
                    .font(.ripul(.footnote, weight: .semibold))
                    .lineLimit(2)
                    .uiKitIdentifier("VoiceModeCompactPanel.status")
                if !transcriptLine.isEmpty {
                    Text(transcriptLine)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .uiKitIdentifier("VoiceModeCompactPanel.transcript")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if #available(iOS 26.0, macOS 26.0, *) {
                VoiceConversationSettingsButton(controller: controller, tokenProvider: tokenProvider, compact: true)
            }

            // Back to the immersive view. Its counterpart is the overlay's
            // chevron-down; the X below still ends the conversation. Not in a
            // command session: that view covers the chat, and the session is
            // for moving around the app.
            if !controller.isCommandSession {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        controller.presentation = .fullscreen
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.ripulIcon(size: 13, weight: .bold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .uiKitIdentifier("VoiceModeCompactPanel.expand")
            }

            Button {
                controller.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.ripulIcon(size: 13, weight: .bold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("VoiceModeCompactPanel.exit")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(accentColor.opacity(0.4), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture { controller.handleTap() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onCapsuleFrame?($0) }
        .padding(.horizontal, 16)
        .onAppear { pulsing = true }
        .uiKitIdentifier("VoiceModeCompactPanel.panel")
    }
}

/// Shared entry point from either conversation presentation. Keep the draft
/// while settings are open, and only resume a conversation we paused here.
@available(iOS 26.0, macOS 26.0, *)
private struct VoiceConversationSettingsButton: View {
    @ObservedObject var controller: VoiceModeController
    var tokenProvider: (() -> String?)?
    var compact: Bool
    @State private var showingSettings = false
    @State private var pausedForSettings = false

    var body: some View {
        Button {
            pauseForSettings()
            showingSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.ripulIcon(size: compact ? 15 : 20, weight: .semibold))
                .foregroundStyle(compact ? Color.ripul(.textSecondary) : .ripul(system: .white))
                .frame(width: compact ? 30 : 44, height: compact ? 30 : 44)
                .background(compact ? Color.clear : .ripul(system: .white).opacity(0.15), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Conversation settings")
        .uiKitIdentifier(compact ? "VoiceModeCompactPanel.settings" : "VoiceModeOverlay.settings")
        .ripulSheet(isPresented: $showingSettings, onDismiss: {
            let shouldResume = pausedForSettings
            pausedForSettings = false
            if shouldResume { controller.resumeConversation() }
        }) {
            NavigationStack {
                VoiceSettingsScreen(tokenProvider: {
                    tokenProvider?() ?? (BundledAgentRuntime.isEnabled ? nil : MachineTokenStore.token)
                })
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingSettings = false }
                            .uiKitIdentifier("VoiceConversationSettings.done")
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 560)
            #endif
        }
        .onChange(of: controller.phase) { _ in
            // Sending cannot be paused; hold the next phase once it arrives.
            if showingSettings { pauseForSettings() }
        }
    }

    private func pauseForSettings() {
        guard controller.isActive, controller.phase != .paused else { return }
        controller.pauseConversation()
        if controller.phase == .paused { pausedForSettings = true }
    }
}
