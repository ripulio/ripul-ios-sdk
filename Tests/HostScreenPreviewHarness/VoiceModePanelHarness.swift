import SwiftUI
@testable import RipulAgentCore
@testable import RipulCmsUI

struct VoiceModePanelHarness: View {
    @StateObject private var controller = VoiceModeController()
    @State private var behindTaps = 0
    @State private var started = false

    private var stateLabel: String {
        let mode: String
        if !controller.isActive {
            mode = "inactive"
        } else {
            mode = controller.presentation == .compact ? "compact" : "fullscreen"
        }
        return "\(mode); behind=\(behindTaps); win=\(VoiceModePanelWindow.window != nil)"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 24) {
                Text(stateLabel)
                    .accessibilityIdentifier("voiceModePanelHarness.state")
                Button("Behind button") {
                    behindTaps += 1
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("voiceModePanelHarness.behind")
                Spacer()
            }
            .padding(.top, 80)

            if controller.isActive, controller.presentation == .fullscreen {
                VoiceModeOverlay(controller: controller)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .voiceModeFloatingPanel()
        .onAppear {
            guard !started else { return }
            started = true
            #if DEBUG
            controller.debugBenchThinking(true)
            controller.pauseConversation()
            controller.presentation = .fullscreen
            #endif
        }
    }
}
