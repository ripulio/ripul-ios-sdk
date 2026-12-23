import SwiftUI
import RipulAgent

/// Deliberately no AgentBridge/AgentView, authentication or live subscriptions.
/// Links the exact production SDK source used by the normal app.
@main
struct ChatScrollRigApp: App {
    init() {
        // Manual launches from the phone's icon need the same quiet baseline as
        // automated runs. Explicit launch arguments can still enable probes.
        UserDefaults.standard.register(defaults: [DebugProbes.defaultsKey: true])
    }

    var body: some Scene {
        WindowGroup {
            NativeChatScrollRigSurface(configuration: .init(
                arguments: ProcessInfo.processInfo.arguments, context: "isolated"))
                .ignoresSafeArea()
        }
    }
}
