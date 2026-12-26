import SwiftUI

private struct NativeChatBridgeKey: EnvironmentKey {
    static let defaultValue: AgentBridge? = nil
}

extension EnvironmentValues {
    package var nativeChatBridge: AgentBridge? {
        get { self[NativeChatBridgeKey.self] }
        set { self[NativeChatBridgeKey.self] = newValue }
    }
}
