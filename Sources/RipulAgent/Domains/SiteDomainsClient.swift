import Foundation
import Combine
import RipulCmsCore

package struct ManagedDomainZone: Decodable, Identifiable {
    package let id: String
    package let name: String
    package let status: String
    package let nameservers: [String]
}
package struct DomainSiteChoice: Decodable, Identifiable {
    struct Key: Decodable, Identifiable { let id: String; let name: String }
    package let id: String
    package let name: String
    let keys: [Key]
}
package struct SiteDomainAddress: Decodable, Identifiable {
    package let hostname: String
    package let cmsId: String?
    package let siteKeyId: String?
    package let status: String
    package let message: String?
    package let managed: Bool
    package let `protected`: Bool
    package var id: String { hostname }
    package var statusTitle: String {
        switch status {
        case "live": return "Live"
        case "error": return "Needs attention"
        case "disconnected": return "Disconnected"
        default: return "Setting up"
        }
    }
}
package struct SiteDomainsOverview: Decodable {
    package let configured: Bool
    package let connectionError: String?
    package let zones: [ManagedDomainZone]
    package let sites: [DomainSiteChoice]
    package let addresses: [SiteDomainAddress]
}
package struct DomainDNSRecord: Decodable, Identifiable {
    package let id: String
    package let type: String
    package let name: String
    package let content: String
    package let priority: Int?
}
package struct DomainZoneReview: Decodable {
    package let zone: ManagedDomainZone
    package let records: [DomainDNSRecord]
    package let discovered: [DomainDNSRecord]
}

/// Why a domain request failed, in words for the screen.
package struct SiteDomainsError: LocalizedError {
    package let errorDescription: String?
    init(_ words: String) { errorDescription = words }
}

/// Admin transport. Tokens come from the signed-in app; Cloudflare keys never enter this client.
package struct SiteDomainsClient {
    private struct Failure: Decodable { let error: String }
    let getToken: () async -> String?
    let baseURL: String
    package func request<T: Decodable>(_ tail: String = "", method: String = "GET", body: [String: CmsJSON]? = nil) async throws -> T {
        guard let token = await getToken(), !token.isEmpty else { throw SiteDomainsError("No auth token available") }
        guard let url = URL(string: baseURL + "/admin/site-domains" + tail) else { throw SiteDomainsError("Bad URL: \(tail)") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let reason = (try? JSONDecoder().decode(Failure.self, from: data).error) ?? "The domain request failed. Refresh to check its status."
            throw SiteDomainsError(reason)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
    package func perform(_ tail: String, method: String = "POST", body: [String: CmsJSON] = [:]) async throws {
        struct Result: Decodable {}
        let _: Result = try await request(tail, method: method, body: method == "DELETE" ? nil : body)
    }
    package static func encode(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value }
}

@MainActor
package final class SiteDomainsModel: ObservableObject {
    @Published package var overview: SiteDomainsOverview?
    @Published package var busy = false
    @Published package var error: String?
    package let client: SiteDomainsClient
    init(client: SiteDomainsClient) { self.client = client }
    package func refresh() async throws { overview = try await client.request() }
    package func act(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do { try await work() } catch { self.error = error.localizedDescription }
    }
}
