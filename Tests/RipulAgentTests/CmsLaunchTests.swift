import XCTest
import Combine
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsScreens
@testable import RipulCmsUI

/// All network responses in this suite are local. Nothing depends on a
/// logged-in device, the public service, or the app's own cache directories.
final class CmsLaunchTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let origin = "https://museum.invalid"
    private let id = "museum"
    private let icon = URL(string: RipulDomain.llmProxyURL + "/v1/files/assets/cms_hall/asset_logo.png")!
    private var site: CmsPublicSite {
        .init(origin: origin, cmsId: id, visitorSiteKey: "public-fixture", baseURL: URL(string: origin)!)
    }
    private var policy: CmsPublicProjection {
        .init(cmsId: id, querySlug: "entrance",
              fields: ["open": .flag, "rooms": .count(maximum: 50), "mode": .choice(["gallery","shop"])])
    }
    private var sample: CmsQueryResult {
        .init(rows: [["open": .bool(true), "rooms": .number(6), "mode": .string("gallery"),
                      "notes": .string("PRIVATE-CANARY"), "email": .string("CONTACT-CANARY"),
                      "bank": .string("BANK-CANARY"), "vat": .string("VAT-CANARY"),
                      "authorization": .string("BEARER-CANARY"), "error": .string("SERVER-CANARY")]], schema: [])
    }

    private final class Simulated: URLProtocol {
        struct Trace {
            var tags: [String] = []
            var icons = 0
            var images = [String]()
            var status = 200
            var imageType = "image/png"
            var cacheControl = "private, max-age=86400"
            var started: [String] = []
            var finished: [String] = []
            var firstCompletionCount = 0
            var revision = 1
            var deny = false
        }
        private static let lock = NSLock()
        private static var data = Trace()
        static var trace: Trace { lock.withLock { data } }
        static func change(_ edit: (inout Trace) -> Void) { lock.withLock { edit(&data) } }

        static func transport() -> URLSession {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.protocolClasses = [Simulated.self]
            return URLSession(configuration: config)
        }

        static func definition(_ title: String) -> Data {
            Data(#"""
            {"cmsDefinitionId":"museum","sessionToken":"TOKEN-CANARY","user":{"email":"CONTACT-CANARY"},
             "cms":{"landingPageId":"room","shellPageId":"shell","private":"PRIVATE-CANARY",
             "functions":[{"id":"fn","slug":"capacity","name":"Capacity","description":"Room limit",
                "inputs":[{"name":"rooms","type":"number"}],"resultType":"number","code":"return rooms * 5;",
                "tests":[{"name":"example","input":{"links":{"email":"help@example.invalid"},"notes":"sample"},"expect":5},
                         {"name":"missing","input":{"links":{"email":null}},"expect":0}],
                "authorComment":"AUTHOR-CANARY"}],
             "queries":[{"slug":"entrance","sql":"SQL-CANARY"},{"slug":"openings"},{"slug":"art"},{"slug":"tour"},{"slug":"hidden"}],
             "pages":[{"id":"shell","slug":"shell","bodyType":"blocks","title":"Museum","blocks":{"layout":"list","items":[
                 {"id":"bar","type":"tabBar","props":{"featureButton":{"query":"tour","label":"Map","open":{"page":"room"}}}}]}},
               {"id":"room","slug":"room","requiresAuth":false,"title":"\#(title)","bodyType":"blocks","blocks":{"layout":"list","items":[
                 {"id":"primary","type":"cards","props":{"items":[{"card":{"id":"day","query":"entrance","title":"Rooms {rooms}"}}]}},
                 {"id":"duplicate","type":"layout","props":{"query":"entrance"}},
                 {"id":"hours","type":"layout","props":{"root":{"kind":"stack","children":[{"kind":"repeat","rows":"openings"}]}}},
                 {"id":"gallery","type":"richList","props":{"querySlug":"art"}},
                 {"id":"staff","type":"layout","hidden":true,"props":{"query":"hidden"}},
                 {"id":"desktop","type":"layout","visibleOn":["desktop"],"props":{"query":"hidden"}}]}}]}}
            """#.utf8)
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            XCTAssertFalse(Thread.isMainThread)
            guard let url = request.url else { return }
            var status = 200
            var delay = 15
            var headers = ["Content-Type":"application/json"]
            var bytes = Data()
            var query: String?
            if url.path.hasSuffix("site-key/validate") {
                let state = Self.trace
                let tag = "\"v\(state.revision)\""
                let prior = request.value(forHTTPHeaderField: "If-None-Match")
                Self.change { $0.tags.append(prior ?? "-") }
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                headers["ETag"] = tag
                if state.deny { status = 403 }
                else if tag == prior { status = 304 }
                else {
                    let config = String(decoding: Self.definition("Hall \(state.revision)"), as: UTF8.self)
                    bytes = Data(#"{"valid":true,"sessionToken":"TOKEN-CANARY","error":"RAW-CANARY","config":\#(config)}"#.utf8)
                }
            } else if url.path.contains("/images/") {
                let state = Self.trace
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer TOKEN-CANARY")
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                XCTAssertNil(request.value(forHTTPHeaderField: "X-Private"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://museum.invalid")
                XCTAssertEqual(url.host, URL(string: RipulDomain.llmProxyURL)?.host)
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let value = items.first { $0.name == "v" }?.value ?? ""
                let size = items.first { $0.name == "size" }?.value ?? ""
                Self.change { $0.images.append("\(url.path):\(value):\(size)") }
                headers = ["Content-Type":state.imageType,"Cache-Control":state.cacheControl]
                status = state.status
                if value == "pending" { delay = 160 }
                bytes = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
                bytes.append(Data("METADATA-CANARY".utf8))
            } else if url.path.hasSuffix("asset_logo.png") {
                Self.change { $0.icons += 1 }
                headers = ["Content-Type":"image/png"]
                bytes = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
            } else if url.path.hasSuffix("/run") {
                let slug = url.deletingLastPathComponent().lastPathComponent
                query = slug
                Self.change { $0.started.append(slug) }
                delay = slug == "art" ? 155 : 70
                if slug == "expired" { status = 401 }
                bytes = Data(#"{"ok":true,"rows":[{"open":true,"mode":"gallery","rooms":7,"notes":"ROW-CANARY"}]}"#.utf8)
            } else { status = 404 }
            let body = bytes
            let name = query
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(delay)) { [self] in
                if let name {
                    Self.change {
                        if $0.finished.isEmpty { $0.firstCompletionCount = $0.started.count }
                        $0.finished.append(name)
                    }
                }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body)
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        Simulated.change { $0 = .init() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func definitions(_ cache: CmsSiteCache, input: CmsPublicSite? = nil) async throws -> [Data] {
        var revisions = [Data]()
        for try await data in cache.updates(for: input ?? site) { revisions.append(data) }
        return revisions
    }

    private func assertClean(_ bytes: Data) {
        XCTAssertNil(bytes.range(of: Data("CANARY".utf8)))
        XCTAssertNil(bytes.range(of: Data("public-fixture".utf8)))
    }

    private var imageRoot: URL { root.appendingPathComponent("RipulCmsSourceImages") }
    private func gallery(_ store: CmsQuerySnapshotCache, _ account: String = "visitor") async throws -> CmsLaunchSession {
        let sites = CmsSiteCache(transport: Simulated.transport(), directory: root)
        return try await .start(origin: origin, cacheScopeKey: account, sites: sites, snapshots: store)
    }

    func testGalleryDiskReplaySeparatesDimensionsAccountsAndSite() async throws {
        let store = CmsQuerySnapshotCache(directory: root)
        let first = try await gallery(store)
        let label = "A+B & Café? #CANARY"
        async let a = store.sourceImage(site, source: "art", value: label, size: 80, launch: first)
        async let b = store.sourceImage(site, source: "art", value: label, size: 80, launch: first)
        let both = await (a, b)
        XCTAssertNotNil(both.0)
        XCTAssertNotNil(both.1)
        XCTAssertEqual(Simulated.trace.images, ["/v1/cms-definitions/museum/images/art:\(label):80"])
        await store.flush()
        let files = try FileManager.default.contentsOfDirectory(at: imageRoot, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        for file in files {
            XCTAssertFalse(file.lastPathComponent.contains("CANARY"))
            try assertClean(Data(contentsOf: file))
        }
        let second = try await gallery(store)
        let cold = await store.sourceImage(site, source: "art", value: label, size: 80, launch: second)
        XCTAssertNotNil(cold)
        XCTAssertEqual(Simulated.trace.images.count, 1)
        let other = CmsPublicSite(origin: origin, cmsId: id, visitorSiteKey: "other", baseURL: site.baseURL)
        _ = await store.sourceImage(other, source: "art", value: label, size: 80, launch: second)
        _ = await store.sourceImage(site, source: "art", value: label, size: 64, launch: second)
        _ = await store.sourceImage(site, source: "guide", value: label, size: 80, launch: second)
        _ = await store.sourceImage(site, source: "art", value: "poster", size: 80, launch: second)
        XCTAssertEqual(Simulated.trace.images.count, 5)
        let next = try await gallery(store, "student")
        try await second.close()
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: imageRoot.path).isEmpty)
        _ = await store.sourceImage(site, source: "art", value: label, size: 80, launch: next)
        XCTAssertEqual(Simulated.trace.images.count, 6)
        try await next.close()
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: imageRoot.path))
    }

    func testMissingPictureExpiresAcrossRestartsAndTransientResponsesNeverPersist() async throws {
        let store = CmsQuerySnapshotCache(directory: root)
        let first = try await gallery(store)
        let start = Date()
        Simulated.change { $0.status = 404 }
        _ = await store.sourceImage(site, source: "guide", value: "hall", size: 64, launch: first, now: start)
        await store.flush()
        let next = try await gallery(store)
        Simulated.change { $0.status = 200 }
        let absent = await store.sourceImage(site, source: "guide", value: "hall", size: 64,
                                             launch: next, now: start.addingTimeInterval(3599))
        XCTAssertNil(absent)
        XCTAssertEqual(Simulated.trace.images.count, 1)
        let found = await store.sourceImage(site, source: "guide", value: "hall", size: 64,
                                            launch: next, now: start.addingTimeInterval(3601))
        XCTAssertNotNil(found)
        _ = await store.sourceImage(site, source: "guide", value: "hall", size: 64,
                                    launch: next, now: start.addingTimeInterval(90002))
        XCTAssertEqual(Simulated.trace.images.count, 3)
        for status in [429,502,404,200] {
            Simulated.change {
                $0.status = status
                $0.cacheControl = status == 404 ? "no-store" : "private, max-age=120"
                $0.imageType = "text/html"
            }
            let invalid = await store.sourceImage(site, source: "art", value: "none", size: 64, launch: next)
            XCTAssertNil(invalid)
        }
        XCTAssertEqual(Simulated.trace.images.count, 7)
        Simulated.change { $0.status = 401 }
        _ = await store.sourceImage(site, source: "art", value: "none", size: 64, launch: next)
        XCTAssertEqual(Simulated.trace.images.count, 9)
        XCTAssertTrue(next.isActive)
        try await next.close()
    }

    @MainActor
    func testMuseumChainUsesSiteSessionAndRejectsLateImageAfterLogout() async throws {
        let store = CmsQuerySnapshotCache(directory: root)
        let session = try await gallery(store)
        for try await _ in session.sites.updates(for: site, imagesFor: session) {}
        var config = CmsClientConfig(getToken: { "MEMBER-CANARY" }, baseUrl: origin,
                                     portalCredentialProvider: { ["X-Private":"MEMBER-CANARY"] }, origin: origin)
        config.launchSession = session
        config.urlSession = Simulated.transport()
        let client = CmsClient(config: config)
        client.imageSite = site
        let cache = CmsMarkerImageCache(client: client, cmsId: id)
        let image = await cache.resolve([.source("guide", value: "hall")], size: 32)
        XCTAssertNotNil(image)
        XCTAssertEqual(Simulated.trace.tags.count, 1)
        _ = await cache.resolve([.source("../x", value: "hall")], size: 32)
        XCTAssertEqual(Simulated.trace.images.count, 1)
        let pending = Task { await cache.resolve([.source("guide", value: "pending")], size: 32) }
        for _ in 0..<60 {
            if Simulated.trace.images.count == 2 { break }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertEqual(Simulated.trace.images.count, 2)
        try await session.close()
        let late = await pending.value
        XCTAssertNil(late)
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: imageRoot.path))
    }

    func testMuseumDiskReplayConditionalRefreshChangeAndDenial() async throws {
        let session = Simulated.transport()
        let cold = CmsSiteCache(transport: session, directory: root)
        async let first = definitions(cold)
        async let second = definitions(cold)
        let answers = try await (first, second)
        XCTAssertEqual(answers.0.count, 1)
        XCTAssertEqual(answers.0, answers.1)
        XCTAssertEqual(Simulated.trace.tags, ["-"])
        await cold.flush()
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("RipulCmsSites"),
                                                                includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        try assertClean(Data(contentsOf: XCTUnwrap(files.first)))
        let warm = CmsSiteCache(transport: session, directory: root)
        let cached = try await definitions(warm)
        XCTAssertEqual(cached, answers.0)
        XCTAssertEqual(Simulated.trace.tags.last, "\"v1\"")
        Simulated.change { $0.revision = 2 }
        let changed = try await definitions(warm)
        XCTAssertEqual(changed.count, 2)
        XCTAssertEqual(changed.first, cached.first)
        XCTAssertTrue(String(decoding: try XCTUnwrap(changed.last), as: UTF8.self).contains("Hall 2"))
        await warm.flush()
        Simulated.change { $0.deny = true }
        do { _ = try await definitions(warm); XCTFail("Denied definition survived") }
        catch CmsSiteCache.Failure.denied {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(files.first).path))
    }

    func testMuseumFirstLaunchSeedKeyIsolationAndValidation() async throws {
        let seed = root.appendingPathComponent("seed.json")
        try Simulated.definition("Bundled").write(to: seed)
        let cache = CmsSiteCache(transport: Simulated.transport(), directory: root)
        let input = CmsPublicSite(origin: origin, cmsId: id, visitorSiteKey: "public-fixture",
                                  baseURL: site.baseURL, capabilities: ["b","a"], seedURL: seed)
        let values = try await definitions(cache, input: input)
        XCTAssertEqual(values.count, 2)
        XCTAssertTrue(String(decoding: try XCTUnwrap(values.first), as: UTF8.self).contains("Bundled"))
        assertClean(try XCTUnwrap(values.first))
        func key(_ o: String = "https://museum.invalid", _ name: String = "museum",
                 _ visitor: String = "public-fixture", _ caps: [String] = ["a","b"]) -> String {
            CmsPublicSite(origin: o, cmsId: name, visitorSiteKey: visitor, baseURL: site.baseURL, capabilities: caps).key
        }
        XCTAssertEqual(input.key, key())
        XCTAssertEqual(Set([key(), key("another"), key(origin,"another"), key(origin,id,"other"),
                            key(origin,id,"public-fixture",["b"])]).count, 5)
        for field in ["notes","secret","Authorization","signedURL","vat","bank","sessionToken","headers"] {
            let raw: [String: Any] = ["cmsDefinitionId":id, "cms":["pages":[["props":[field:"PRIVATE-CANARY"]]]]]
            XCTAssertThrowsError(try CmsSiteCache.project(raw, expected: id))
        }
        await cache.flush()
    }

    func testMuseumProjectsOnlyRuntimeFunctionFieldsAndStillRejectsPrivateRuntimeValues() throws {
        let raw = try JSONSerialization.jsonObject(with: Simulated.definition("Exhibits"))
        let data = try CmsSiteCache.project(raw, expected: id)
        assertClean(data)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let body = try XCTUnwrap(result["cms"] as? [String: Any])
        let functions = try XCTUnwrap(body["functions"] as? [[String: Any]])
        XCTAssertEqual(functions.count, 1)
        let function = try XCTUnwrap(functions.first)
        XCTAssertEqual(Set(function.keys), ["id","slug","name","description","inputs","resultType","code"])
        let decoded = try JSONDecoder().decode(CmsFunctionDef.self, from: JSONSerialization.data(withJSONObject: function))
        XCTAssertEqual(decoded.code, "return rooms * 5;")
        XCTAssertEqual(decoded.inputs.first?.name, "rooms")
        XCTAssertNil(decoded.tests)
        for (collection, field) in [("pages","props"), ("queries","paramSources"),
                                    ("queries","cache"), ("queries","prefetch"),
                                    ("mutations","action"), ("functions","inputs")] {
            for sensitive in ["email", "notes"] {
                var cms = body
                cms[collection] = [["slug":"room", field:[sensitive:"PRIVATE-CANARY"]]] as [[String: Any]]
                let config: [String: Any] = ["cmsDefinitionId":id, "cms":cms]
                XCTAssertThrowsError(try CmsSiteCache.project(config, expected: id), "\(collection).\(field).\(sensitive)")
            }
        }
    }

    func testSiteCacheProjectPreservesQueryCacheAndPrefetchPolicies() throws {
        let raw: [String: Any] = [
            "cmsDefinitionId": id,
            "cms": [
                "pages": [["id": "p1", "slug": "shifts", "title": "Records", "bodyType": "blocks"]],
                "queries": [[
                    "slug": "my_calendar",
                    "sql": "SELECT @from, @to",
                    "paramSources": [
                        "from": ["parameter": ["id": "range", "kind": "datePredicate", "projection": "range", "toParam": "to"], "debounceMs": 0],
                    ],
                    "cache": ["staleTimeMs": 300_000],
                    "prefetch": ["mode": "adjacent-periods", "before": 2, "after": 2, "onBoot": true, "defaultPeriod": "thisMonth", "concurrency": 2],
                ]],
            ],
        ]
        struct ProjectedSite: Decodable {
            struct Body: Decodable { let queries: [CmsQueryDef] }
            let cms: Body
        }
        let projected = try CmsSiteCache.project(raw, expected: id)
        let decoded = try JSONDecoder().decode(ProjectedSite.self, from: projected)
        let query = try XCTUnwrap(decoded.cms.queries.first(where: { $0.slug == "my_calendar" }))
        XCTAssertEqual(query.cache?.staleTimeMs, 300_000)
        XCTAssertEqual(query.prefetch?.mode, "adjacent-periods")
        XCTAssertEqual(query.prefetch?.before, 2)
        XCTAssertEqual(query.prefetch?.after, 2)
        XCTAssertEqual(query.prefetch?.onBoot, true)
        XCTAssertEqual(query.prefetch?.defaultPeriod, "thisMonth")
        XCTAssertEqual(query.prefetch?.concurrency, 2)
    }

    func testMuseumReprojectsOldDiskEntryBeforeReplayAndConditionalRefresh() async throws {
        let folder = root.appendingPathComponent("RipulCmsSites")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(site.key)
        let old = Simulated.definition("Cached exhibits")
        let legacy: [String: Any] = ["etag":"\"v1\"", "definition":old]
        try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0).write(to: file)
        let cache = CmsSiteCache(transport: Simulated.transport(), directory: root)
        let values = try await definitions(cache)
        XCTAssertEqual(Simulated.trace.tags, ["\"v1\""])
        XCTAssertEqual(values.count, 1)
        let expected = try CmsSiteCache.project(JSONSerialization.jsonObject(with: old), expected: id)
        XCTAssertEqual(values.first, expected)
        await cache.flush()
        let bytes = try Data(contentsOf: file)
        assertClean(bytes)
        let plist = try PropertyListSerialization.propertyList(from: bytes, format: nil)
        let saved = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(saved["definition"] as? Data, expected)
        XCTAssertNil(bytes.range(of: Data("help@example.invalid".utf8)))
    }

    func testTheSiteKeptOnDiskHasItsWidgets() throws {
        let raw: [String: Any] = ["cmsDefinitionId": id, "cms": ["pages": [] as [Any], "widgets": [
            ["slug": "rota", "sample": ["shift": [["job": "Cafe", "starts": "+3h"]]]],
            ["slug": "visits", "sample": ["visit": [["notes": "PRIVATE-CANARY"]]]],
        ] as [[String: Any]]]]
        let data = try CmsSiteCache.project(raw, expected: id)
        assertClean(data)
        let cms = try XCTUnwrap(JSONDecoder().decode(CmsVisitorConfig.self, from: data).cms)
        XCTAssertEqual(cms.widgets?.compactMap { $0.objectValue?.string("slug") }, ["rota"],
                       "a widget with a private field is left out, and the site still opens")
    }

    func testTheSiteKeptOnDiskHasItsLooksAndItsWordsAndNoOtherPortalSetting() throws {
        let raw: [String: Any] = ["cmsDefinitionId": id, "cms": ["pages": [] as [Any]], "portalConfig": [
            "designs": [["id": "plain"]], "words": ["brandName": "Museum", "clockInVerb": "sign in"],
            "supportEmail": "CONTACT-CANARY",
        ] as [String: Any]]
        let data = try CmsSiteCache.project(raw, expected: id)
        assertClean(data)
        let portal = try JSONDecoder().decode(CmsVisitorConfig.self, from: data).portalConfig
        XCTAssertEqual(portal?.designs?.map(\.id), ["plain"])
        XCTAssertEqual(portal?.words, CmsSiteWords(brandName: "Museum", clockInVerb: "sign in"))
    }

    /// 3: before the widgets were kept. 4: before the site's own words were.
    func testASiteKeptByAnOlderAppOpensAndIsFetchedWhole() async throws {
        // The last is a copy an app kept that read fewer settings than this one.
        for projection in [3, 4, 6] {
            Simulated.change { $0 = .init() }
            try await checkOlderCopy(projection)
        }
    }

    private func checkOlderCopy(_ projection: Int) async throws {
        let folder = root.appendingPathComponent("RipulCmsSites")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kept = try CmsSiteCache.project(JSONSerialization.jsonObject(with: Simulated.definition("Kept")), expected: id)
        let entry: [String: Any] = ["projection": projection, "etag": "\"v1\"", "definition": kept]
        try PropertyListSerialization.data(fromPropertyList: entry, format: .binary, options: 0)
            .write(to: folder.appendingPathComponent(site.key))
        let cache = CmsSiteCache(transport: Simulated.transport(), directory: root)
        let values = try await definitions(cache)
        XCTAssertEqual(values.first, kept, "it opens with what it had")
        XCTAssertEqual(values.count, 2)
        XCTAssertEqual(Simulated.trace.tags, ["-"], "a 304 would leave it without them until the site next changed")
        await cache.flush()
        _ = try await definitions(CmsSiteCache(transport: Simulated.transport(), directory: root))
        XCTAssertEqual(Simulated.trace.tags, ["-", "\"v1\""], "from then on it is an ordinary entry")
    }

    func testMuseumIconDiskHitAndTransientURLsDoNotPersist() async throws {
        let cold = CmsImageCache(transport: Simulated.transport(), directory: root)
        async let a = cold.image(icon)
        async let b = cold.image(icon)
        _ = try await (a, b)
        XCTAssertEqual(Simulated.trace.icons, 1)
        await cold.flush()
        let next = CmsImageCache(transport: Simulated.transport(), directory: root)
        await next.prepare([icon])
        XCTAssertNotNil(next.cached(icon.absoluteString))
        _ = try await next.image(icon)
        XCTAssertEqual(Simulated.trace.icons, 1)
        let transient = try XCTUnwrap(URL(string: icon.absoluteString + "?access_token=TOKEN-CANARY"))
        XCTAssertFalse(CmsImageCache.isPublicAsset(transient))
        _ = try await next.image(transient)
        XCTAssertNil(next.cached(transient.absoluteString))
        await next.flush()
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("RipulCmsAssets"),
                                                                includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        assertClean(try Data(contentsOf: XCTUnwrap(files.first)))
    }

    func testOnlyExplicitPublicProjectionsSurviveDiskAccountSwitchLateReplyAndSignOut() async throws {
        let store = CmsQuerySnapshotCache(directory: root)
        let first = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "A-CANARY",
                                                     projections: [policy], snapshots: store)
        let params = ["day": CmsJSON.string("MONDAY-CANARY")]
        XCTAssertNil(first.policy(id, "unlisted"))
        let unlisted = CmsPublicProjection(cmsId: id, querySlug: "unlisted", fields: policy.fields)
        await store.save(first.id, policy: unlisted, params: params, result: sample)
        let bypass = await store.load(first.id, policy: unlisted, params: params)
        XCTAssertNil(bypass)
        await store.save(first.id, policy: policy, params: params, result: sample)
        await store.flush()
        let directory = root.appendingPathComponent("RipulCmsQueries")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        try assertClean(Data(contentsOf: XCTUnwrap(files.first)))
        let recovered = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "A-CANARY",
                                                         projections: [policy], snapshots: store)
        XCTAssertFalse(first.isActive)
        let hit = await store.load(recovered.id, policy: policy, params: params)
        XCTAssertEqual(hit?.rows.first, ["mode": .string("gallery"), "rooms": .number(6), "open": .bool(true)])
        let wrong = await store.load(recovered.id, policy: policy, params: [:])
        XCTAssertNil(wrong)
        for (name, slug) in [("other", "entrance"), ("museum", "other")] {
            let alternate = CmsPublicProjection(cmsId: name, querySlug: slug, fields: policy.fields)
            let other = await store.load(recovered.id, policy: alternate, params: params)
            XCTAssertNil(other)
        }
        await store.save(recovered.id, policy: policy, params: [:], result: sample)
        let other = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "B-CANARY",
                                                     projections: [policy], snapshots: store)
        let denied = await store.load(other.id, policy: policy, params: params)
        XCTAssertNil(denied)
        await store.save(recovered.id, policy: policy, params: params, result: sample)
        await store.flush()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        await store.save(other.id, policy: policy, params: params, result: sample)
        await store.flush()
        await store.save(other.id, policy: policy, params: [:], result: sample)
        try await other.close()
        await store.save(other.id, policy: policy, params: params, result: sample)
        await store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    @MainActor
    func testMainActorDismissalAndReplacementJoinOffMainCleanup() async throws {
        let store = CmsQuerySnapshotCache(directory: root)
        let scope = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "museum", snapshots: store)
        let files = CmsSessionResources()
        scope.bind(resources: files, readOnlyReason: nil)
        let a = try await files.prepare(Data([1]), name: "admissions.csv")
        let b = try await files.prepare(Data([2]), name: "admissions.csv")
        let individual = a.url.deletingLastPathComponent().path
        let parent = b.url.deletingLastPathComponent().deletingLastPathComponent().path
        let kept = b.url.path
        a.finish()
        await a.finish().value
        let remaining = await Task.detached {
            !FileManager.default.fileExists(atPath: individual) && FileManager.default.fileExists(atPath: kept)
        }.value
        XCTAssertTrue(remaining)
        let next = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "library", snapshots: store)
        XCTAssertTrue(files.isClosed)
        let purged = await Task.detached { !FileManager.default.fileExists(atPath: parent) }.value
        XCTAssertTrue(purged)
        let nextFiles = CmsSessionResources()
        next.bind(resources: nextFiles, readOnlyReason: nil)
        let last = try await nextFiles.prepare(Data([3]), name: "checkouts.csv")
        let lastRoot = last.url.deletingLastPathComponent().deletingLastPathComponent().path
        next.revoke()
        XCTAssertTrue(nextFiles.isClosed)
        try await next.close()
        let signedOut = await Task.detached { !FileManager.default.fileExists(atPath: lastRoot) }.value
        XCTAssertTrue(signedOut)
        await b.finish().value
        await last.finish().value
    }

    func testProjectionRejectsFreeTextOutOfRangeNumbersAndSensitiveFieldNames() {
        var row = sample.rows[0]
        for key in ["bank","notes","email","vat","secret","access_token"] {
            row[key] = .bool(true)
            let p = CmsPublicProjection(cmsId: id, querySlug: "trial", fields: [key:.flag])
            XCTAssertNil(p.project([row]))
        }
        row["rooms"] = .number(51)
        XCTAssertNil(policy.project([row]))
        row["rooms"] = .number(5)
        for bad in ["new","Alice@example.invalid","", "private-CANARY"] {
            row["mode"] = .string(bad)
            XCTAssertNil(policy.project([row]))
        }
    }

    func testQuotaAndWriteCoalescingRunOutsideMain() async throws {
        XCTAssertFalse(Thread.isMainThread)
        let files = CmsCacheFiles(folder:"tiny", quota:10, limit:8, maxCount:2, root:root)
        let queue = CmsCacheWrites(files)
        for n in 0...4 { queue.schedule(Data(repeating: UInt8(n), count: 4), key: "a") {} }
        XCTAssertEqual(queue.read("a", maxAge: 5), Data(repeating:4, count:4))
        queue.drain()
        try files.write(Data(repeating: 7, count: 5), key: "b")
        try files.write(Data(repeating: 9, count: 7), key: "c")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("tiny").path)
        XCTAssertEqual(names, ["c"])
        try files.purge()
    }

    /// Waits for `done`, for a few seconds at most: a busy machine takes longer, never less.
    @MainActor
    private func settle(until done: @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 2_000_000) }
    }

    @MainActor
    func testMuseumPreflightJoinsVisibleBindingsAndPublishesSiblingsTogether() async throws {
        let transport = Simulated.transport()
        let scope = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member", projections: [policy],
            sites: CmsSiteCache(transport: transport, directory: root), snapshots: CmsQuerySnapshotCache(directory: root))
        await scope.snapshots.save(scope.id, policy: policy, params: [:], result: sample)
        var config = CmsClientConfig(getToken: { nil }, baseUrl: origin, origin: origin, visitorSendsSiteKey: true)
        config.launchSession = scope
        config.urlSession = transport
        let loader = CmsPageLoader(cmsId: id, clientConfig: config, visitorSiteKey: "public-fixture")
        loader.load(pageSlug: nil)
        for _ in 0..<200 {
            if loader.loadedPage != nil && loader.runtime.previewRows("entrance") != nil { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        // The shell is a tab bar alone, which the app draws: the page stands by itself.
        XCTAssertNil(loader.runtime.outletPage)
        XCTAssertEqual(loader.loadedPage?.title, "Hall 1")
        XCTAssertEqual(loader.runtime.previewRows("entrance")?.first?["rooms"], .number(6))
        XCTAssertNil(loader.runtime.selectedRow("entrance"))
        loader.runtime.ensureLoaded("entrance")
        try await settle { Simulated.trace.finished.count >= 3 }
        let names: Set<String> = ["entrance","openings","art","tour"]
        XCTAssertEqual(Simulated.trace.started.count, 4)
        XCTAssertEqual(Set(Simulated.trace.started), names)
        XCTAssertEqual(Simulated.trace.firstCompletionCount, 4)
        XCTAssertFalse(Simulated.trace.finished.isEmpty)
        for name in names {
            if case .loading = loader.runtime.state(for: name) {} else { XCTFail("Early partial answer for \(name)") }
        }
        try await settle {
            names.allSatisfy { if case .ok = loader.runtime.state(for: $0) { return true } else { return false } }
        }
        XCTAssertNil(loader.runtime.previewRows("entrance"))
        for name in names {
            guard case .ok(let result) = loader.runtime.state(for: name) else { return XCTFail("Missing \(name)") }
            XCTAssertEqual(result.rows.first?["rooms"], .number(7))
        }
        Simulated.change { $0.revision = 2 }
        loader.sceneChanged(.background)
        loader.sceneChanged(.active)
        try await settle { loader.loadedPage?.title == "Hall 2" }
        XCTAssertEqual(loader.loadedPage?.title, "Hall 2")
        let bound = CmsSessionResources()
        scope.bind(resources: bound, readOnlyReason: nil)
        let invalidated = expectation(description: "Refreshed options after deferred bind")
        let observer = loader.runtime.$optionListGeneration.dropFirst().prefix(1).sink { _ in invalidated.fulfill() }
        loader.runtime.ensureOptionList("entrance", params: [:])
        bound.invalidateChoices()
        await fulfillment(of: [invalidated], timeout: 1)
        observer.cancel()
        XCTAssertTrue(loader.runtime.optionLists.isEmpty)
        await scope.snapshots.flush()
        await scope.sites.flush()
        try await scope.close()
    }

    @MainActor
    func testSlowMemberCannotPreventRevealOrReplayEarlierBatch() async throws {
        let paint = CmsInitialPaint()
        var visible = [String]()
        paint.begin(["a","b","c"])
        paint.submit("a") { visible.append("a") }
        XCTAssertTrue(visible.isEmpty)
        paint.submit("a") { visible.append("new") }
        try await Task.sleep(nanoseconds: 320_000_000)
        XCTAssertEqual(visible, ["new"])
        paint.submit("c") { visible.append("c") }
        XCTAssertEqual(visible, ["new","c"])
    }

    @MainActor
    func testHeadlessOpenJoinsConsumersRefreshesAndRevokes() async throws {
        let scope = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member",
            sites: CmsSiteCache(transport: Simulated.transport(), directory: root),
            snapshots: CmsQuerySnapshotCache(directory: root))
        var retired = [String]()
        let headless = CmsLaunchResource(session: scope, site: site, build: { String(decoding: $0, as: UTF8.self) },
                                         dispose: { retired.append($0) })
        async let a = headless.value()
        async let b = headless.value()
        let pair = try await (a,b)
        XCTAssertEqual(pair.0, pair.1)
        XCTAssertTrue(pair.0.contains("Hall 1"))
        XCTAssertEqual(Simulated.trace.tags.count, 1)
        Simulated.change { $0.revision = 2 }
        headless.refresh()
        // Until the one it had is put away, however long a busy Mac takes: a fixed wait failed there (31 December 2026).
        try await settle { !retired.isEmpty }
        let refreshed = try await headless.value()
        XCTAssertTrue(refreshed.contains("Hall 2"))
        XCTAssertEqual(retired, [pair.0])
        await scope.sites.flush()
        try await scope.close()
        headless.close()
        XCTAssertEqual(retired.count, 2)
        do { _ = try await headless.value(); XCTFail("Retired host re-entered") } catch is CancellationError {}
    }

    /// Says yes to a change, and counts them.
    private final class Changes: URLProtocol {
        private static let lock = NSLock()
        private static var made = 0
        static var count: Int { lock.withLock { made } }
        static func reset() { lock.withLock { made = 0 } }
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.lock.withLock { Self.made += 1 }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"ok":true,"affectedRows":1}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    /// The pages are drawn from what the app kept, a moment before its session is open. A button pressed then, or a
    /// widget's tap, was refused with "Opening your rooms…".
    func testAChangeAskedForAsTheAppOpensWaitsForTheSession() async throws {
        Changes.reset()
        let store = CmsQuerySnapshotCache(directory: root), id = id
        func open(_ member: String) async throws -> (CmsLaunchSession, CmsClient) {
            let session = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: member, snapshots: store)
            var config = CmsClientConfig(getToken: { "fixture" }, baseUrl: origin)
            config.launchSession = session
            config.readOnlyReason = "Opening your rooms…"
            let transport = URLSessionConfiguration.ephemeral
            transport.protocolClasses = [Changes.self]
            config.urlSession = URLSession(configuration: transport)
            return (session, CmsClient(config: config))
        }
        /// What came of a change asked for before `then`.
        func change(_ client: CmsClient, then: () -> Void) async throws -> String {
            let asked = Task { () -> String in
                do { return "changed \(try await client.runSavedMutation(cmsId: id, mutationSlug: "book"))" } catch { return error.localizedDescription }
            }
            try await Task.sleep(nanoseconds: 80_000_000)
            then()
            return await asked.value
        }

        let (session, client) = try await open("first")
        XCTAssertNil(client.refusal, "It waits, so nothing refuses it yet")
        let made = try await change(client) {
            XCTAssertEqual(Changes.count, 0)
            session.bind(resources: CmsSessionResources(), readOnlyReason: nil)
        }
        XCTAssertEqual(made, "changed 1")

        let (viewing, viewer) = try await open("second")
        let refused = try await change(viewer) { viewing.bind(resources: CmsSessionResources(), readOnlyReason: "You can only look.") }
        XCTAssertEqual(refused, "You can only look.")
        XCTAssertEqual(viewer.refusal, "You can only look.")

        let (leaving, leaver) = try await open("third")
        let signedOut = try await change(leaver) { leaving.revoke() }
        XCTAssertEqual(signedOut, "Sign in to continue.")
        XCTAssertEqual(Changes.count, 1)
    }

    /// A library published since the app was last open arrives a moment after its pages. They used to start over.
    @MainActor
    func testThePagesAskAgainWhereTheyAreForSomethingNewer() async throws {
        let session = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member", snapshots: CmsQuerySnapshotCache(directory: root))
        var config = CmsClientConfig(getToken: { nil }, baseUrl: origin)
        config.launchSession = session
        let runtime = CmsRuntime(cmsId: id, client: CmsClient(config: config), outboxDirectory: root)
        runtime.queryDefs["entrance"] = .init(slug: "entrance")
        runtime.queryDefs["tour"] = .init(slug: "tour")
        var asked = [String]()
        runtime.queryExecutor = { _, slug, _ in
            asked.append(slug)
            return CmsQueryResult(rows: [["revision": .number(Double(asked.count))]], schema: [])
        }
        func revision() -> CmsJSON? { runtime.rowsShown("entrance")?.first?["revision"] }
        runtime.ensureLoaded("entrance")
        try await settle { revision() == .number(1) }
        runtime.setSelectedRows("entrance", rows: [["id": .string("east")]])
        var emptied = false
        let watch = runtime.queriesDidChange.sink { _ in if revision() == nil { emptied = true } }
        session.refreshPages()
        try await settle { revision() == .number(2) }
        XCTAssertFalse(emptied, "It shows what it had until its answer is in")
        XCTAssertEqual(runtime.selectedRow("entrance")?["id"], .string("east"))
        XCTAssertEqual(asked, ["entrance", "entrance"], "What nobody looks at isn't asked for")
        watch.cancel()
    }

    func testTheHostMayKeepAReplacedSessionsFilesForAFormStillOpenOnIt() async throws {
        let session = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member", snapshots: CmsQuerySnapshotCache(directory: root))
        let opened = CmsSessionResources(), kept = CmsSessionResources(), now = CmsSessionResources()
        session.bind(resources: opened, readOnlyReason: nil)
        session.bind(resources: kept, readOnlyReason: nil)
        XCTAssertTrue(opened.isClosed)
        session.bind(resources: now, readOnlyReason: nil, keepingPrevious: true)
        XCTAssertFalse(kept.isClosed)
        XCTAssertTrue(session.resources === now)
        session.revoke()
        XCTAssertTrue(now.isClosed)
    }

    func testASessionThatDoesNotOpenIsNotWaitedForForLong() async throws {
        let session = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member", snapshots: CmsQuerySnapshotCache(directory: root))
        let from = Date()
        async let one: Void = session.opened(within: 0.3)
        async let other: Void = session.opened(within: 0.3)
        _ = await (one, other)
        XCTAssertTrue(session.isOpening)
        // The limit is the session's, not each change's: a second one asked for later isn't kept waiting again.
        await session.opened(within: 0.3)
        XCTAssertLessThan(Date().timeIntervalSince(from), 2)
        session.bind(resources: CmsSessionResources(), readOnlyReason: nil)
        XCTAssertFalse(session.isOpening)
        await session.opened()
    }

    func testUnauthorizedTransportRevokesScopeAndPurgesEvenWithPendingWrites() async throws {
        let store = CmsQuerySnapshotCache(directory: root)
        let scope = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member",
                                                      projections: [policy], sites: CmsSiteCache(transport: Simulated.transport(), directory: root),
                                                      snapshots: store)
        _ = await store.sourceImage(site, source: "art", value: "museum", size: 80, launch: scope)
        await store.save(scope.id, policy: policy, params: [:], result: sample)
        await store.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: imageRoot.path))
        var config = CmsClientConfig(getToken: { "fixture" }, baseUrl: origin)
        config.launchSession = scope
        config.urlSession = Simulated.transport()
        let client = CmsClient(config: config)
        do { _ = try await client.runSavedQuery(cmsId: id, querySlug: "expired"); XCTFail("Expected expiry") }
        catch CmsClientError.http(401, _) {}
        XCTAssertFalse(scope.isActive)
        XCTAssertFalse(FileManager.default.fileExists(atPath: imageRoot.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("RipulCmsQueries").path))
    }

    func testSimultaneousOrderReadsShareOnlyMatchingPathsAndParams() async throws {
        actor Counter {
            var n = 0
            func send(_ request: CmsApiOperationRunner.Request) async throws -> CmsApiRow {
                n += 1
                let id = n
                try await Task.sleep(nanoseconds: 60_000_000)
                return ["id":.number(Double(id))]
            }
        }
        let store = CmsOperationState()
        let counter = Counter()
        let first = CmsApiOperationRunner.Request(method: "GET", path:"/orders", query:["page":"1"], body:nil)
        let next = CmsApiOperationRunner.Request(method: "GET", path:"/orders", query:["page":"2"], body:nil)
        async let a = store.readRequest(first, send: counter.send)
        async let b = store.readRequest(first, send: counter.send)
        async let c = store.readRequest(next, send: counter.send)
        let replies = try await (a,b,c)
        XCTAssertEqual(replies.0, replies.1)
        XCTAssertNotEqual(replies.0, replies.2)
        let fresh = try await store.readRequest(first, send: counter.send)
        XCTAssertNotEqual(replies.0, fresh)
        let n = await counter.n
        XCTAssertEqual(n, 3)
    }

    @MainActor
    func testHeadlessResourceRecoversFromStaleInvalidDiskCacheWhenFreshNetworkRevisionSucceeds() async throws {
        // Seed disk cache with revision 1 ("Hall 1"), which the consumer rejects as invalid.
        let sites = CmsSiteCache(transport: Simulated.transport(), directory: root)
        let seedSession = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member",
            sites: sites, snapshots: CmsQuerySnapshotCache(directory: root))
        for try await _ in seedSession.sites.updates(for: site) {}
        await sites.flush()
        try await seedSession.close()

        // Server now serves revision 2 ("Hall 2"), which passes build validation.
        Simulated.change { $0.revision = 2 }
        let freshSites = CmsSiteCache(transport: Simulated.transport(), directory: root)
        let session = try await CmsLaunchSession.start(origin: origin, cacheScopeKey: "member",
            sites: freshSites, snapshots: CmsQuerySnapshotCache(directory: root))
        var failures = 0
        let resource = CmsLaunchResource<String>(
            session: session,
            site: site,
            build: { data in
                let text = String(decoding: data, as: UTF8.self)
                if text.contains("Hall 1") { throw CmsApiOperationRunner.Failure.invalidOperation }
                return text
            },
            dispose: { _ in }
        )
        resource.onFailure = { _ in failures += 1 }
        let resolved = try await resource.value()
        XCTAssertTrue(resolved.contains("Hall 2"))
        XCTAssertEqual(failures, 0)
        await freshSites.flush()
        try await session.close()
        resource.close()
    }
}
