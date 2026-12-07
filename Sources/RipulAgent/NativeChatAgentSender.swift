import SwiftUI

/// Agent traffic is stored as user input in the receiving chat, but its author
/// is another chat. Keep that identity separate from a person's avatar.
public struct NativeChatAgentSender: Equatable {
    public let agentId: String
    public let model: String?
    public let runtime: String?
    let iconKeys: [String]

    init?(wire: [String: Any]) {
        guard let id = wire["agentId"] as? String, !id.isEmpty else { return nil }
        agentId = id
        model = wire["model"] as? String
        runtime = wire["runtime"] as? String
        // Cross-Mac comms qualify an id with machine-…/. The list's icons are
        // keyed by the chat itself, including its deterministic CLI UUID.
        let localId = id.split(separator: "/").last.map(String.init) ?? id
        iconKeys = [id, localId, UnifiedSession.cliUuid(for: localId)]
    }
    var accentColor: Color {
        ModelIdentity.resolve(modelId: model ?? runtime)?.color ?? Color.ripul(.accent)
    }
}

/// Shared icon glyph for an incoming agent/chat sender — used at 20pt in
/// `NativeChatAgentAvatar` and compactly in room top-edge sender tabs.
@available(iOS 16.0, macOS 14.0, *)
struct NativeChatAgentIcon: View {
    let sender: NativeChatAgentSender
    let sessionList: SessionListStore?
    var size: CGFloat = 20

    var body: some View {
        let identity = ModelIdentity.resolve(modelId: sender.model ?? sender.runtime)
        Group {
            if let icon = sessionList?.customIcon(anyOf: sender.iconKeys) {
                Image(systemName: icon)
                    .font(.ripulIcon(size: size))
            } else if let identity {
                Text(identity.glyph)
                    .font(.ripul(size: size))
            } else {
                Image(systemName: "cpu")
                    .font(.ripulIcon(size: size))
            }
        }
        .foregroundStyle(identity?.color ?? Color.ripul(.accent))
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatAgentAvatar: View {
    let sender: NativeChatAgentSender
    let sessionList: SessionListStore?

    var body: some View {
        NativeChatAgentIcon(sender: sender, sessionList: sessionList, size: 20)
            .frame(width: 30, height: 30)
            .accessibilityIdentifier("NativeChat.agentAvatar.\(sender.agentId)")
    }
}
