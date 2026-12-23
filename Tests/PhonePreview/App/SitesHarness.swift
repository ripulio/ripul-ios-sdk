import SwiftUI
@testable import RipulAgent
@testable import RipulSites

/// The Sites section on a public site, with nothing saved anywhere: the definition is the one its
/// site key gives anyone, and drafts live in this app's memory. With `-server`, it works against the
/// server's own code on this Mac instead (`SitesFlow.swift`), and the rows are still the public site's.
struct SitesHarness: View {
    @State private var server: SiteServer?

    var body: some View {
        Group {
            if let server {
                RipulSitesView(clientConfig: CmsClientConfig(getToken: { nil }, origin: setting("origin"), visitorSendsSiteKey: true), server: server)
            } else {
                ProgressView()
            }
        }
        .modifier(HarnessSize())
        .task {
            let key = setting("key")
            if !setting("server").isEmpty {
                let token = setting("admin")
                server = LocalServer(client: SitesClient(config: CmsClientConfig(getToken: { token }, baseUrl: setting("server"))), visitorKey: key)
                return say("READY")
            }
            guard let url = URL(string: RipulDomain.demoURL),
                  let config = await SiteKeyValidator.validate(siteKey: key, baseURL: url, origin: setting("origin")).configJSON,
                  var site = try? SiteJSON.decode(Data(config.utf8)).objectValue?.object("cms") else { return say("the site could not be read") }
            site["id"] = .string(setting("cms"))
            site["name"] = site["name"] ?? .string("Playground")
            site["updatedAt"] = .string("2026-12-22T00:00:00.000Z")
            server = MemoryServer(live: SiteDocument(json: site), visitorKey: key)
            say("READY \(site["pages"]?.arrayValue?.count ?? 0) pages")
            await cover()
        }
    }
}

extension SitesHarness {
    /// `-cover <seconds>`: then, for four seconds, a page of the app's own opens over everything in
    /// its window, as New Chat's card does. The phones must go behind it and come back.
    private func cover() async {
        guard let wait = Double(setting("cover")) else { return }
        try? await Task.sleep(for: .seconds(wait))
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.traitCollection[RipulPhoneTrait.self] == nil }
        let page = UIHostingController(rootView: Text("Something of the app's own").frame(maxWidth: .infinity, maxHeight: .infinity).background(.yellow.opacity(0.9)))
        page.modalPresentationStyle = .overFullScreen
        window?.rootViewController?.present(page, animated: false)
        say("COVERED")
        try? await Task.sleep(for: .seconds(4))
        page.dismiss(animated: false)
        say("UNCOVERED")
    }
}

/// The real client, with the pages' rows read as anyone with the site's key.
private struct LocalServer: SiteServer {
    let client: SitesClient
    let visitorKey: String?

    func sites() async throws -> [SiteSummary] { try await client.sites() }
    func site(_ id: String) async throws -> SiteDocument { try await client.site(id) }
    func save(_ id: String, _ parts: [String: CmsJSON], base: String?) async throws -> String { try await client.save(id, parts, base: base) }
    func drafts(of siteId: String) async throws -> [SiteDraft] { try await client.drafts(of: siteId) }
    func makeDraft(of siteId: String, named name: String) async throws -> SiteDraft { try await client.makeDraft(of: siteId, named: name) }
    func review(_ draft: SiteDraft) async throws -> SiteReview { try await client.review(draft) }
    func site(_ siteId: String, asOf version: String) async throws -> SiteDocument { try await client.site(siteId, asOf: version) }
    func publish(_ draft: SiteDraft, keeping: [String: SitePreference]) async throws -> SiteVersion? { try await client.publish(draft, keeping: keeping) }
    func discard(_ draft: SiteDraft) async throws { try await client.discard(draft) }
    func versions(of siteId: String) async throws -> [SiteVersion] { try await client.versions(of: siteId) }
    func keepVersion(of siteId: String, label: String) async throws -> SiteVersion? { try await client.keepVersion(of: siteId, label: label) }
    func restore(_ version: SiteVersion, of siteId: String) async throws { try await client.restore(version, of: siteId) }
    func delete(_ siteId: String) async throws { try await client.delete(siteId) }
}

struct HarnessSize: ViewModifier {
    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content.frame(width: 1500, height: 860)
        #else
        content
        #endif
    }
}
