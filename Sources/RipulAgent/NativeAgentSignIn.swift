import Foundation

/// A coding agent's sign-in notice in a chat, as its buttons need it: which
/// agent, on which Mac, and whether the chat has been sent on since. From the
/// notice's payload, the web's `cli.agentSignIn` (agentSignIn.ts) or Claude's
/// `cli.claudeSignIn` (claudeSignInRecovery.ts). Peter, 11 November 2026, after
/// signing Antigravity in on the Mac mini by its page: "we should be able to
/// show a card in chat (for all sign ins) so we can take them straight into
/// account sign up".
public struct NativeAgentSignIn: Equatable {
    /// "claude", "codex" or "antigravity".
    public let agent: String
    public let machineId: String
    /// The chat's id on its Mac, for Claude's chat-scoped account sheet.
    public let hostChatId: String?
    /// Claude's profile that failed, when the payload names one.
    public let profile: String?
    /// The chat was sent on (or there was nothing to send): the buttons go.
    public let resolved: Bool

    private static let names = ["claude": "Claude", "codex": "Codex", "antigravity": "Antigravity"]

    public init?(rawJson: String?) {
        guard let data = rawJson?.data(using: .utf8),
              // main-thread-ok: one notice's payload of a few hundred bytes, parsed once when its row is made
              let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let method = payload["method"] as? String
        guard let agent = (payload["agent"] as? String) ?? (method == "cli.claudeSignIn" ? "claude" : nil),
              Self.names[agent] != nil,
              let machineId = payload["machineId"] as? String, !machineId.isEmpty else { return nil }
        self.agent = agent
        self.machineId = machineId
        hostChatId = (payload["hostChatId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        profile = (payload["profile"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        resolved = payload["resolution"].map { !($0 is NSNull) } ?? false
    }

    public var agentName: String { Self.names[agent] ?? agent }

    /// The app link that opens this agent's accounts on that Mac:
    /// `ripul://claude-account` for Claude (its own link, which the app already
    /// handles), `ripul://agent-account` for the others (ContentView).
    public var accountLink: URL? {
        var parts = URLComponents()
        parts.scheme = "ripul"
        parts.host = agent == "claude" ? "claude-account" : "agent-account"
        var items: [URLQueryItem] = []
        if agent != "claude" { items.append(URLQueryItem(name: "agent", value: agent)) }
        items.append(URLQueryItem(name: "machine", value: machineId))
        if let hostChatId { items.append(URLQueryItem(name: "chat", value: hostChatId)) }
        if agent == "claude", let profile { items.append(URLQueryItem(name: "profile", value: profile)) }
        items.append(URLQueryItem(name: "action", value: "sign-in"))
        parts.queryItems = items
        return parts.url
    }
}
