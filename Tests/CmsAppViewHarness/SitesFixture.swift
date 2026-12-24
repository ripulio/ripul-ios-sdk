import SwiftUI
@testable import RipulAgent
@testable import RipulSites

/// The Sites section on the scratch site, saved to this app's memory, with a website its people sign in at
/// (`PretendWebsite`).
struct SitesFixture: View {
    @State private var server: MemoryServer?
    @State private var fills = false

    private var config: CmsClientConfig {
        var config = CmsClientConfig(getToken: { "admin" }, userEmail: "admin@example.invalid", origin: RipulDomain.demoURL)
        config.urlSession = PretendWebsite.session
        return config
    }

    var body: some View {
        if let server {
            // Over the app's tabs, and under its bar, as in Ripul.
            TabView {
                RipulSitesView(clientConfig: config, fillsScreen: $fills, server: server, openSidebar: {})
                    .toolbar(fills ? .hidden : .automatic, for: .tabBar)
                    .tabItem { Label("Sites", systemImage: "rectangle.3.group") }
                Color.clear.tabItem { Label("Elsewhere", systemImage: "ellipsis") }
            }
        } else {
            ProgressView().task {
                PretendWebsite.kept = nil
                PretendPage.serve()
                // `--as-left`: what this device remembers of the sites is kept from the last test.
                if !CommandLine.arguments.contains("--as-left") {
                    UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix("ripul.sites.") || $0 == "sites.layout" }.forEach(UserDefaults.standard.removeObject(forKey:))
                }
                await Task.detached { CmsKeychainAccountSessionStore.forgetAll() }.value
                guard let url = URL(string: RipulDomain.demoURL),
                      let config = await SiteKeyValidator.validate(siteKey: CmsAppViewHost.key, baseURL: url, origin: nil).configJSON,
                      var site = try? SiteJSON.decode(Data(config.utf8)).objectValue?.object("cms") else { return }
                site["id"] = .string(CmsAppViewHost.cmsId)
                site["name"] = .string("Scratch")
                site["updatedAt"] = .string("2026-12-23T00:00:00.000Z")
                // A card for each row of a query that only somebody signed in may read.
                site["queries"] = .array((site["queries"]?.arrayValue ?? []) + [.object(["id": .string("q_mine"), "slug": .string("mine"), "name": .string("Mine"), "sql": .string("select 1")])])
                var document = SiteDocument(json: site)
                // `--starts-light`: light whatever the device is, until somebody says otherwise on it.
                if CommandLine.arguments.contains("--starts-light") {
                    document.set(["theme", "mode"], to: .string("light"))
                    document.set(["theme", "modeViewerChoice"], to: .bool(true))
                }
                if let home = document.page(slug: "home")?.string("id"), let mine = try? SiteJSON.decode(Data(#"""
                    {"id":"mine","slug":"mine","type":"cards","name":"Mine","props":{"display":"stack","items":[{"rows":{"query":"mine","key":"id","card":{"title":"{name}"}}}]}}
                    """#.utf8)).objectValue { document.insert(mine, in: SitePlace(pageId: home), at: 0) }
                // One that nobody opens, for the list to be cleared of.
                let old = SiteDocument(json: ["id": .string("cms_old"), "name": .string("Old copy"), "updatedAt": .string("2026-10-31T00:00:00.000Z"), "pages": .array([])])
                // `--with-website`: and one that shows the site's pages, which goes with it.
                let web = SiteDocument(json: ["id": .string("cms_web"), "name": .string("Scratch · Web Portal"), "updatedAt": .string("2026-11-01T00:00:00.000Z"), "wrapper": .object(["baseCmsId": .string(CmsAppViewHost.cmsId)])])
                server = MemoryServer(live: document, others: CommandLine.arguments.contains("--with-website") ? [old, web] : [old], visitorKey: CmsAppViewHost.key)
            }
        }
    }
}

/// A website with one person: 07700 900000, and the code 123456. It answers as Ripul's server does for a
/// site whose people have accounts of their own; everything else asked goes on to the real server.
///
/// A second one, on this phone's own port 8126, signs in with Google alone, on its own page (`PretendPage`).
final class PretendWebsite: URLProtocol {
    static let key = "pk_pretend"
    /// The session it gave out, while it stands.
    nonisolated(unsafe) static var kept: String?

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PretendWebsite.self]
        return URLSession(configuration: config)
    }()

    override class func canInit(with request: URLRequest) -> Bool {
        let path = request.url?.path ?? ""
        return path == "/admin/site-keys" || path.hasPrefix("/v1/portal/site-sign-in") || path == "/v1/site-key/me" || request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer rss_") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body) = answer()
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func answer() -> (Int, String) {
        let path = request.url?.path ?? "", bearer = request.value(forHTTPHeaderField: "Authorization") ?? ""
        switch path {
        // `--own-page`: the site has one website, and that signs in on its own page alone, as WAC's does.
        case "/admin/site-keys" where CommandLine.arguments.contains("--own-page"):
            return (200, """
            {"siteKeys":[{"id":"sk_page","name":"Page","publishableKey":"\(Self.key)","cmsDefinitionId":"\(CmsAppViewHost.cmsId)","customDomains":["localhost:8126"],
              "portalAuthOpaque":{"provider":"opaque","signIn":{"title":"Sign in","providers":[{"id":"google"}],"fields":[]}}}]}
            """)
        case "/admin/site-keys":
            return (200, """
            {"siteKeys":[{"id":"sk_pretend","name":"Pretend","publishableKey":"\(Self.key)","cmsDefinitionId":"\(CmsAppViewHost.cmsId)","customDomains":["pretend.example"],
              "portalAuthOpaque":{"provider":"opaque","signIn":{"title":"Sign in","submitLabel":"Send code","providers":[{"id":"google"}],
                "fields":[{"name":"phone","label":"Mobile number","type":"tel","placeholder":"07700 900000","helperText":"We'll text you a code."}]}}},
             {"id":"sk_page","name":"Page","publishableKey":"\(Self.key)","cmsDefinitionId":"\(CmsAppViewHost.cmsId)","customDomains":["localhost:8126"],
              "portalAuthOpaque":{"provider":"opaque","signIn":{"title":"Sign in","providers":[{"id":"google"}],"fields":[]}}}]}
            """)
        case "/v1/site-key/me":
            guard bearer == "Bearer admin" || bearer == Self.kept.map({ "Bearer " + $0 }) else { return (401, #"{"error":"Signed out"}"#) }
            return (200, #"{"isMember":true,"role":"member"}"#)
        case "/v1/portal/site-sign-in/app/exchange":
            let asked = body()
            guard request.value(forHTTPHeaderField: "Origin") == "http://localhost:8126" else { return (403, #"{"error":"Sign in from the site itself."}"#) }
            guard bearer == "Bearer admin" else { return (403, #"{"error":"Sign in to Ripul with an account that can work on sites."}"#) }
            guard asked["code"] as? String == PretendPage.code, let verifier = asked["verifier"] as? String, CmsPKCE.challenge(for: verifier) == PretendPage.challenge else {
                return (400, #"{"error":"That sign-in could not be finished; please sign in again."}"#)
            }
            Self.kept = "rss_" + UUID().uuidString
            return (200, #"{"done":true,"token":"\#(Self.kept!)","expiresAt":"2099-01-01T00:00:00.000Z","sub":"pretend:7"}"#)
        case "/v1/portal/site-sign-in":
            guard request.httpMethod == "POST" else { Self.kept = nil; return (200, #"{"signedOut":true}"#) }
            guard request.value(forHTTPHeaderField: "Origin") == "https://pretend.example" else { return (403, #"{"error":"Sign in from the site itself."}"#) }
            let asked = body()
            func code(_ error: String?) -> String {
                """
                {\(error.map { "\"error\":\"\($0)\"," } ?? "")"flow":"\(UUID().uuidString)","prompt":{"message":"Enter the 6-digit code we sent to 07700 900000.","resendAfterSeconds":30,"submitLabel":"Sign in",
                  "field":{"name":"code","label":"Code","pattern":"^[0-9]{6}$","patternMessage":"The code has six digits."}}}
                """
            }
            if let answer = asked["answer"] as? String {
                guard answer == "123456" else { return (401, code("That code isn't right.")) }
                Self.kept = "rss_" + UUID().uuidString
                return (200, #"{"done":true,"token":"\#(Self.kept!)","expiresAt":"2099-01-01T00:00:00.000Z","sub":"pretend:7"}"#)
            }
            if asked["resend"] != nil { return (200, code(nil)) }
            guard ((asked["fields"] as? [String: String])?["phone"] ?? "").filter(\.isNumber) == "07700900000" else { return (400, #"{"error":"We don't know that number."}"#) }
            return (200, code(nil))
        default:
            // Asked as the person: only their session gets here.
            guard bearer == Self.kept.map({ "Bearer " + $0 }) else { return (401, #"{"error":"Signed out"}"#) }
            guard path.hasSuffix("/queries/mine/run") else { return (200, #"{"ok":true,"rows":[],"schema":[]}"#) }
            return (200, #"{"ok":true,"rows":[{"id":1,"name":"Ada's own shift"}],"schema":[{"name":"id","type":"number"},{"name":"name","type":"string"}]}"#)
        }
    }

    private func body() -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var some = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&some, maxLength: some.count), count > 0 { data.append(contentsOf: some.prefix(count)) }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
