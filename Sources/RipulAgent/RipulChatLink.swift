import Foundation

/// Deep link targeting another Ripul chat or agent session.
///
/// Agents write `[Title](ripul://open-chat?id=<agentId>)` in Markdown replies
/// using the exact `agentId` returned by `list_agents`, `spawn_agent`,
/// `send_to_agent`, `search_chats`, `read_milestones`, or an incoming agent
/// message header. Also accepts `ripul://chat/<agentId>` as an alias.
///
/// Cross-Mac ids use `<machineId>/<localId>` (where `machineId` starts with
/// `machine-`, matching `parseQualifiedId` in `remoteAgents.ts`); parsing
/// splits them into `sessionId` and `machineId`.
public struct RipulChatLink: Equatable, Sendable {
    public let sessionId: String
    public let machineId: String?

    private static let machinePrefix = "machine-"

    public init(sessionId: String, machineId: String? = nil) {
        self.sessionId = sessionId
        self.machineId = machineId
    }

    public static func parse(_ url: URL) -> RipulChatLink? {
        guard url.scheme?.lowercased() == "ripul",
              let host = url.host?.lowercased() else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        let explicitMachine = queryItems
            .first(where: { $0.name == "machine" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitMachineValue = (explicitMachine?.isEmpty == false) ? explicitMachine : nil

        let rawId: String
        switch host {
        case "open-chat":
            guard let id = queryItems
                .first(where: { $0.name == "id" })?
                .value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else { return nil }
            rawId = id
        case "chat":
            let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return nil }
            rawId = path
        default:
            return nil
        }

        if let qualified = splitQualifiedId(rawId) {
            return RipulChatLink(
                sessionId: qualified.localId,
                machineId: explicitMachineValue ?? qualified.machineId
            )
        }
        return RipulChatLink(sessionId: rawId, machineId: explicitMachineValue)
    }

    /// Canonical `ripul://open-chat?id=…[&machine=…]` URL for in-app routing.
    public var openChatURL: URL {
        var components = URLComponents()
        components.scheme = "ripul"
        components.host = "open-chat"
        var items = [URLQueryItem(name: "id", value: sessionId)]
        if let machineId, !machineId.isEmpty {
            items.append(URLQueryItem(name: "machine", value: machineId))
        }
        components.queryItems = items
        return components.url!
    }

    /// Strips `<provider>:` and `cli_` prefixes so `cli_<uuid>`,
    /// `claude-cli:<uuid>`, `codex-shared-cli:<uuid>`, and `<uuid>` match.
    public static func canonicalMatchKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let afterProvider: String
        if let colon = trimmed.firstIndex(of: ":"), colon != trimmed.startIndex {
            afterProvider = String(trimmed[trimmed.index(after: colon)...])
        } else {
            afterProvider = trimmed
        }
        if afterProvider.hasPrefix("cli_") {
            return String(afterProvider.dropFirst(4)).lowercased()
        }
        return afterProvider.lowercased()
    }

    /// Normalizes a CLI-shaped session id (`claude-cli:<uuid>`, `cli_<uuid>`,
    /// or bare `<uuid>`) into an id `agent:openSession` can resurrect from disk
    /// even when the session is outside the recent list window.
    public static func directOpenSessionId(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(":") {
            return trimmed
        }
        if trimmed.hasPrefix("cli_") {
            let suffix = String(trimmed.dropFirst(4))
            return UUID(uuidString: suffix) != nil ? trimmed : nil
        }
        if UUID(uuidString: trimmed) != nil {
            return "cli_\(trimmed.lowercased())"
        }
        return nil
    }

    private static func splitQualifiedId(_ id: String) -> (machineId: String, localId: String)? {
        guard id.hasPrefix(machinePrefix),
              let slash = id.firstIndex(of: "/") else { return nil }
        let machine = String(id[..<slash]).trimmingCharacters(in: .whitespacesAndNewlines)
        let local = String(id[id.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard machine.count > machinePrefix.count, !local.isEmpty else { return nil }
        return (machine, local)
    }
}
