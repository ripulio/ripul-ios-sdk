import Foundation
import RipulCmsCore

/// Deep link targeting a Ripul artefact (`ripul://open-artefact?id=<artefactId>`,
/// `ripul://artefact/<artefactId>`, or an internal Ripul workspace URL such as
/// `https://demo.ripul.io/popup#/artefacts/<artefactId>`).
///
/// Mirrors `RipulChatLink`: SDK surfaces (Waiting on You review cards, Projects,
/// chat links) post `.ripulOpenAppURL` with `openArtefactURL`, and the host app
/// (`ContentView` / `StandaloneWorkspace`) opens `ArtefactDetailScreen` natively.
/// Public share links (`/a/<token>`), site shared links (`/shared/<id>`),
/// external sites, and credential capture links are never matched.
public struct RipulArtefactLink: Equatable, Sendable {
    public let artefactId: String

    public init(artefactId: String) {
        self.artefactId = artefactId
    }

    public static func parse(_ url: URL) -> RipulArtefactLink? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "ripul" {
            guard let host = url.host?.lowercased() else { return nil }
            switch host {
            case "open-artefact":
                let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                guard let id = queryItems
                    .first(where: { $0.name == "id" })?
                    .value?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !id.isEmpty, !id.contains("/") else { return nil }
                return RipulArtefactLink(artefactId: id)
            case "artefact", "artefacts":
                let path = url.path
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty {
                    guard !path.contains("/") else { return nil }
                    return RipulArtefactLink(artefactId: path)
                }
                let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                guard let id = queryItems
                    .first(where: { $0.name == "id" })?
                    .value?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !id.isEmpty, !id.contains("/") else { return nil }
                return RipulArtefactLink(artefactId: id)
            default:
                return nil
            }
        }

        // Internal Ripul workspace URL: `https://<app-host>/popup#/artefacts/<artefactId>`
        guard scheme == "https",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(),
              allowedAppHosts.contains(host),
              parts.path == "/popup" || parts.path == "/popup/",
              let fragment = parts.fragment,
              fragment.hasPrefix("/artefacts/") else { return nil }

        let tail = String(fragment.dropFirst("/artefacts/".count))
        let idPart = tail.split(separator: "?", maxSplits: 1).first.map(String.init) ?? tail
        let trimmed = (idPart.removingPercentEncoding ?? idPart).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else { return nil }
        return RipulArtefactLink(artefactId: trimmed)
    }

    private static var allowedAppHosts: Set<String> {
        var hosts: Set<String> = [RipulDomain.demoHost.lowercased()]
        if let defaultHost = AgentConfiguration.defaultBaseURL.host?.lowercased(), !defaultHost.isEmpty {
            hosts.insert(defaultHost)
        }
        return hosts
    }

    /// Canonical `ripul://open-artefact?id=…` URL for in-app routing.
    public var openArtefactURL: URL {
        var components = URLComponents()
        components.scheme = "ripul"
        components.host = "open-artefact"
        components.queryItems = [URLQueryItem(name: "id", value: artefactId)]
        return components.url!
    }

    /// Extracts the artefact id from a grouped Waiting on You review question id
    /// (`artefact_review:<artefactId>:r<revision>`).
    public static func artefactId(fromReviewQuestionId questionId: String) -> String? {
        let prefix = "artefact_review:"
        guard questionId.hasPrefix(prefix) else { return nil }
        let rest = String(questionId.dropFirst(prefix.count))
        guard !rest.isEmpty else { return nil }
        let raw: String
        if let revRange = rest.range(of: ":r", options: .backwards) {
            let revSuffix = rest[revRange.upperBound...]
            if !revSuffix.isEmpty && revSuffix.allSatisfy(\.isNumber) {
                raw = String(rest[..<revRange.lowerBound])
            } else {
                raw = rest
            }
        } else {
            raw = rest
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Resolves the target artefact id for a pending question card, preferring its
    /// explicit `artefactId` and falling back to the `artefact_review:<id>:r<rev>` key.
    public static func artefactId(from item: PendingAgentQuestion) -> String? {
        if let explicit = item.artefactId?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        return artefactId(fromReviewQuestionId: item.questionId)
    }
}
