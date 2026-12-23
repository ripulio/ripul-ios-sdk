import SwiftUI

extension View {
    /// Excludes a credential-entry presentation from agent inspection and
    /// capture, and retires existing screen/voice capture before entry begins.
    /// Apply to the presented sheet, so protection lasts through AutoFill UI.
    @MainActor public func ripulPrivateInput() -> some View {
        modifier(PrivateInputModifier())
    }
}

public enum RipulPrivateInput {
    /// Pauses the agent tools that look at or press this app's screen for as long as the app says
    /// somebody is signing in on it: a password box in a web page it shows, say. Asked when such a
    /// tool runs, so it must be quick, and costs nothing otherwise.
    @MainActor public static func pauseScreenTools(while signingIn: @escaping () -> Bool) {
        SecureInputProtection.signingIn.append(signingIn)
    }
}

private struct PrivateInputModifier: ViewModifier {
    @State private var protection: UUID?

    func body(content: Content) -> some View {
        content
            .ripulAIContextExcluded()
            .onAppear {
                guard protection == nil else { return }
                protection = SecureInputProtection.begin()
                #if os(iOS)
                LiveStreamHost.shared.pauseForSecureInput()
                RipulViewExplorer.dismiss()
                VoiceModePresence.shared.controller?.stop()
                #endif
            }
            .onDisappear {
                if let protection { SecureInputProtection.end(protection) }
                protection = nil
            }
    }
}
