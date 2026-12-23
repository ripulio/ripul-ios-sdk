import SwiftUI

public struct ClaudeAccountsSettingsScreen: View {
    let bridge: AgentBridge
    let suppliedMachines: [RemoteMachine]?

    public init(bridge: AgentBridge, machines: [RemoteMachine]? = nil) {
        self.bridge = bridge
        self.suppliedMachines = machines
    }

    public var body: some View {
        CodingAccountsSettingsList(provider: .claude, bridge: bridge, machines: suppliedMachines)
    }
}
