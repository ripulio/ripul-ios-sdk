import Foundation
import SwiftUI
import RipulAgent

/// Hold the four local replies until the UI test has captured the shell.
/// The first three complete well before the last one.
struct MuseumLaunchFixture: View {
    @State private var config: CmsClientConfig?

    var body: some View {
        VStack {
            if let config {
                CmsAppView(cmsId: "museum", clientConfig: config, visitorSiteKey: "offline-museum",
                           initialPageSlug: "exhibit")
            }
            Button("Release responses") { MuseumLoadingTransport.release() }
        }
        .task {
            let transport = URLSessionConfiguration.ephemeral
            transport.protocolClasses = [MuseumLoadingTransport.self]
            let session = URLSession(configuration: transport)
            let origin = "https://museum.invalid"
            var config = CmsClientConfig(getToken: { nil }, baseUrl: origin, origin: origin, visitorSendsSiteKey: true)
            config.urlSession = session
            config.launchSession = try? await CmsLaunchSession.start(origin: origin, cacheScopeKey: "visitor",
                projections: [CmsPublicProjection(cmsId: "museum", querySlug: "guides", fields: ["count": .count(maximum: 20)])],
                sites: CmsSiteCache(transport: session))
            if config.launchSession != nil { self.config = config }
        }
    }
}

private final class MuseumLoadingTransport: URLProtocol {
    private static let lock = NSLock()
    private static var held = [() -> Void]()
    private static var released = false

    static func release() {
        let replies = lock.withLock {
            released = true
            defer { held = [] }
            return held
        }
        for reply in replies { reply() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        if url.path.hasSuffix("/site-key/validate") {
            do {
                let source = try Data(contentsOf: Bundle.main.url(forResource:"FeatureTab", withExtension:"json")!)
                var site = try JSONSerialization.jsonObject(with: source) as! [String:Any]
                var pages = site["pages"] as! [[String:Any]]
                for i in pages.indices { pages[i]["requiresAuth"] = false }
                let items = [
                    ["id":"intro","type":"layout","props":["root":["kind":"text","text":"Museum today"]]],
                    ["id":"plans","type":"cards","props":["items":[
                        ["card":["id":"guides","query":"guides","title":"Guided tours {count}","body":"Meet a curator in the atrium"]],
                        ["card":["id":"rooms","query":"rooms","title":"Open rooms {count}","body":"Explore the permanent collection"]],
                        ["card":["id":"prints","query":"prints","title":"New prints {count}","body":"Upstairs in the print gallery"]]
                    ]]],
                    ["id":"footer","type":"layout","props":["root":["kind":"text","text":"Visitor information"]]]
                ] as [[String:Any]]
                let index = pages.firstIndex { $0["slug"] as? String == "exhibit" }!
                pages[index]["blocks"] = ["layout":"list","items":items] as [String:Any]
                site["pages"] = pages
                site["queries"] = ["visit","guides","rooms","prints"].map { ["slug":$0] }
                let config = ["cmsDefinitionId":"museum","cms":site] as [String:Any]
                let payload = try JSONSerialization.data(withJSONObject: ["valid":true, "config":config] as [String:Any])
                reply(url, data: payload)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
            return
        }
        let slug = url.deletingLastPathComponent().lastPathComponent
        let count = ["guides":4,"rooms":12,"prints":8,"visit":0][slug]
        guard url.host == "museum.invalid", let count else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let respond: () -> Void = { [self] in
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(slug == "prints" ? 130 : 10)) {
                self.reply(url, data: Data(#"{"ok":true,"rows":[{"count":\#(count)}]}"#.utf8))
            }
        }
        let ready = Self.lock.withLock {
            if !Self.released { Self.held.append(respond) }
            return Self.released
        }
        if ready { respond() }
    }

    private func reply(_ url: URL, data: Data) {
        let response = HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self, didReceive:response, cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self, didLoad:data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
