import Foundation

/// A public, account-independent definition. Never pass a member response,
/// credentials, or the output of a query as a seed. A seed is a bundled
/// {cmsDefinitionId,cms} document with the same identifier as the site.
public struct CmsPublicSite: Sendable {
    let origin: String
    let cmsId: String
    let visitorSiteKey: String
    let baseURL: URL
    let capabilities: [String]
    let seedURL: URL?

    public init(origin: String, cmsId: String, visitorSiteKey: String, baseURL: URL,
                capabilities: [String] = CmsBlockRegistry.capabilities, seedURL: URL? = nil) {
        self.origin = origin
        self.cmsId = cmsId
        self.visitorSiteKey = visitorSiteKey
        self.baseURL = baseURL
        self.capabilities = capabilities.sorted()
        self.seedURL = seedURL
    }

    var key: String {
        CmsCacheKey.digest(["site-v1", baseURL.absoluteString, origin, cmsId, visitorSiteKey,
                            CmsCacheKey.digest(capabilities)])
    }
}

/// The stream yields the local revision, then a fresh definition only if it
/// changed. A successful refresh never issues a second initial render for a
/// 304 or an unchanged 200. Tokens and membership are outside this store.
public actor CmsSiteCache {
    public static let shared = CmsSiteCache()
    public enum Failure: Error { case invalidDefinition, denied, unavailable }
    private struct Entry: Codable {
        // Unversioned entries can include function test inputs; v2 omitted
        // query cache/prefetch policies. Bump projection so old disk entries
        // invalidate and fetch a fresh copy cleanly. v4 added the widgets, v5 the
        // site's own words.
        static let currentProjection = 6
        let projection: Int?
        let etag: String?
        let definition: Data

        init(etag: String?, definition: Data) {
            projection = Self.currentProjection
            self.etag = etag
            self.definition = definition
        }
    }
    // Only Entry is serializable. A visitor credential is handed directly
    // to the active session, never to a definition, seed or on-disk object.
    private struct Refresh {
        let entry: Entry
        let visitor: String?
    }
    private struct Flight {
        let id = UUID()
        let task: Task<Refresh, Error>
    }
    private var flights = [String: Flight]()
    private let writes: CmsCacheWrites
    nonisolated let session: URLSession
    private static let maxSize = 4 * 1024 * 1024

    public init(transport: URLSession? = nil, directory: URL? = nil) {
        session = transport ?? CmsCacheTransport.publicSession
        writes = CmsCacheWrites(.init(folder: "RipulCmsSites", quota: 24 * 1024 * 1024,
                                      limit: 6 * 1024 * 1024, maxCount: 40, root: directory))
    }

    public nonisolated func updates(for site: CmsPublicSite) -> AsyncThrowingStream<Data, Error> {
        updates(for: site, imagesFor: nil)
    }

    nonisolated func updates(for site: CmsPublicSite, imagesFor launch: CmsLaunchSession?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.load(site, imagesFor: launch, into: continuation)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func load(_ site: CmsPublicSite, imagesFor launch: CmsLaunchSession?, into output: AsyncThrowingStream<Data, Error>.Continuation) async throws {
        guard !site.visitorSiteKey.isEmpty, !site.cmsId.isEmpty, !site.origin.isEmpty,
              site.baseURL.scheme == "https", site.baseURL.host != nil else { throw Failure.invalidDefinition }
        let key = site.key
        // Supersede any legacy validation envelope for this exact key.
        SiteKeyValidator.forgetValidation(siteKey: site.visitorSiteKey, baseURL: site.baseURL)
        var local = cachedEntry(key: key, expected: site.cmsId)
        if local == nil, let seed = site.seedURL, seed.isFileURL,
           let size = try? seed.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maxSize,
           let bytes = try? Data(contentsOf: seed), let value = try? JSONSerialization.jsonObject(with: bytes), // main-thread-ok: this actor's own work
           let definition = try? Self.project(value, expected: site.cmsId) {
            local = Entry(etag: nil, definition: definition)
        }
        try Task.checkCancellation()
        if let local { output.yield(local.definition) }
        let flight: Flight
        if let current = flights[key] {
            flight = current
        } else {
            let prior = local
            flight = Flight(task: Task { try await self.refresh(site, prior: prior) })
            flights[key] = flight
        }
        defer { if flights[key]?.id == flight.id { flights[key] = nil } }
        do {
            let fresh = try await flight.task.value
            let entry = fresh.entry
            if flights[key]?.id == flight.id { store(entry, key: key) }
            try Task.checkCancellation()
            if let launch, let visitor = fresh.visitor {
                await launch.snapshots.setImageVisitor(visitor, site: key, id: launch.id)
            }
            if entry.definition != local?.definition { output.yield(entry.definition) }
        } catch Failure.denied {
            if flights[key]?.id == flight.id { writes.remove(key) }
            throw Failure.denied
        } catch {
            if local == nil || Task.isCancelled { throw error }
            // Transient transport failure. The next open or foreground retries.
        }
    }

    private func cachedEntry(key: String, expected: String) -> Entry? {
        guard let bytes = writes.read(key, maxAge: 7 * 86_400) else { return nil }
        guard let entry = try? PropertyListDecoder().decode(Entry.self, from: bytes), // main-thread-ok: this actor's own work
              entry.definition.count <= Self.maxSize else {
            writes.remove(key)
            return nil
        }
        if entry.projection == Entry.currentProjection { return entry }
        // Kept before the widgets or the words were: it still opens the app, offline too,
        // and with no etag the next answer is the whole site.
        if let kept = entry.projection, (3..<Entry.currentProjection).contains(kept) {
            return Entry(etag: nil, definition: entry.definition)
        }
        writes.remove(key)
        guard entry.projection == nil,
              let raw = try? JSONSerialization.jsonObject(with: entry.definition), // main-thread-ok: this actor's own work
              let data = try? Self.project(raw, expected: expected) else { return nil }
        let migrated = Entry(etag: entry.etag, definition: data)
        store(migrated, key: key)
        return migrated
    }

    private func store(_ entry: Entry, key: String) {
        guard let bytes = try? PropertyListEncoder().encode(entry) else { return } // main-thread-ok: this actor's own work
        writes.schedule(bytes, key: key) { [weak self] in await self?.flush() }
    }

    func flush() { writes.drain() }

    // A disk hit followed by a 304 has no visitor session. Ask for one
    // only on a source miss, sharing any ongoing definition refresh.
    func imageVisitor(_ site: CmsPublicSite) async throws -> String {
        if let flight = flights[site.key], let visitor = try await flight.task.value.visitor { return visitor }
        try Task.checkCancellation()
        guard let visitor = try await refresh(site, prior: nil).visitor else { throw Failure.denied }
        return visitor
    }

    private func refresh(_ site: CmsPublicSite, prior: Entry?) async throws -> Refresh {
        var request = URLRequest(url: site.baseURL.appendingPathComponent("api/v1/site-key/validate"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue(site.origin, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(site.capabilities.joined(separator: ","), forHTTPHeaderField: "X-Ripul-Cms-Capabilities")
        request.setValue(prior?.etag, forHTTPHeaderField: "If-None-Match")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["siteKey":site.visitorSiteKey]) // main-thread-ok: this actor's own work
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, response.url == request.url else { throw Failure.unavailable }
        if http.statusCode == 304, let prior, prior.etag != nil { return Refresh(entry: prior, visitor: nil) }
        if [401,403,404].contains(http.statusCode) { throw Failure.denied }
        guard http.statusCode == 200, bytes.count <= Self.maxSize,
              let envelope = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw Failure.unavailable } // main-thread-ok: this actor's own work
        guard envelope["valid"] as? Bool == true, let config = envelope["config"] else { throw Failure.denied }
        let tag = http.value(forHTTPHeaderField: "ETag").flatMap { value -> String? in
            guard value.utf8.count <= 160,
                  value.range(of: #"^(W/)?"[a-zA-Z0-9._:-]+"$"#, options: .regularExpression) != nil else { return nil }
            return value
        }
        let entry = Entry(etag: tag, definition: try Self.project(config, expected: site.cmsId))
        return Refresh(entry: entry, visitor: envelope["sessionToken"] as? String)
    }

    /// Explicitly project the public definition. Never serialize the validation
    /// envelope, user, identity provider, connection, request headers or errors.
    static func project(_ raw: Any, expected: String) throws -> Data {
        guard let config = raw as? [String: Any], config["cmsDefinitionId"] as? String == expected,
              let cms = config["cms"] as? [String: Any] else { throw Failure.invalidDefinition }
        let fields: Set<String> = ["pages","components","shellPageId","landingPageId","theme","apiOperations",
                                   "recordEditSessions","views","columnViews","cardViews"]
        var body = cms.filter { fields.contains($0.key) }
        // Test cases and other author metadata are outside the runtime
        // definition. Exclude them before validating any retained fields.
        for (name, keys) in [
            ("functions", Set(["id","slug","name","description","inputs","resultType","code"])),
            ("queries", Set(["slug","paramSources","cache","prefetch"])),
            ("mutations", Set(["slug","name","paramSources","confirmMessage","successMessage","invalidateQueries","action"]))
        ] {
            if let items = cms[name] as? [[String: Any]] {
                body[name] = items.map { item in item.filter { keys.contains($0.key) } }
            }
        }
        // Each by itself: a private-looking field in one widget's sample costs that widget, not the site.
        if let widgets = cms["widgets"] as? [Any] { body["widgets"] = widgets.filter { CmsPublicField.validates($0) } }
        guard body["pages"] is [Any] || body["functions"] is [Any] || body["apiOperations"] is [Any]
        else { throw Failure.invalidDefinition }
        var result: [String: Any] = ["cmsDefinitionId":expected, "cms":body]
        // Of the portal's settings, its looks, what the site calls things, its own apps and what it sells.
        if let portal = config["portalConfig"] as? [String: Any] {
            var kept = [String: Any]()
            if let designs = portal["designs"] as? [Any] { kept["designs"] = designs }
            if let words = portal["words"] as? [String: Any] { kept["words"] = words }
            if let apps = portal["apps"] as? [Any] { kept["apps"] = apps }
            if let links = portal["links"] as? [Any] { kept["links"] = links }
            if let places = portal["placeReminders"] as? [String: Any] { kept["placeReminders"] = places }
            if let notifications = portal["notifications"] as? [String: Any] { kept["notifications"] = notifications }
            if let subscriptions = portal["subscriptions"] as? [String: Any] { kept["subscriptions"] = subscriptions }
            if !kept.isEmpty { result["portalConfig"] = kept }
        }
        guard CmsPublicField.validates(result) else { throw Failure.invalidDefinition }
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes]) // main-thread-ok: only the actor above calls it
        guard data.count <= maxSize else { throw Failure.invalidDefinition }
        return data
    }
}

/// Public schemas may declare a field name, a placeholder or a binding.
/// Reject embedded credentials, personal data and raw service payloads.
enum CmsPublicField {
    private static let restricted: Set<String> = [
        "authorization", "cookie", "setcookie", "accesstoken", "refreshtoken", "sessiontoken", "authtoken",
        "apikey", "secret", "secretid", "token", "password", "credentials", "headers",
        "bank", "bankdetails", "bankaccount", "iban", "routingnumber", "accountnumber", "vat", "vatnumber",
        "notes", "privatenotes", "email", "phone", "signedurl", "rawresponse", "rawerror"
    ]

    static func permits(_ key: String) -> Bool {
        guard (1...96).contains(key.utf8.count) else { return false }
        return !restricted.contains(key.lowercased().filter(\.isLetter))
    }

    static func validates(_ data: Any, parent: String? = nil, depth: Int = 0) -> Bool {
        guard depth < 80 else { return false }
        if let object = data as? [String: Any] {
            for (key, child) in object {
                if !permits(key) {
                    guard let text = child as? String, text.utf8.count < 128,
                          parent == "placeholders" || text.range(of: #"^\{[a-zA-Z_][a-zA-Z0-9_.]*\}$"#,
                                                                  options: .regularExpression) != nil else { return false }
                }
                guard validates(child, parent: key, depth: depth + 1) else { return false }
            }
        } else if let list = data as? [Any] {
            return list.allSatisfy { validates($0, depth: depth + 1) }
        } else if let text = data as? String, text.hasPrefix("https://") || text.hasPrefix("http://") {
            guard let url = URLComponents(string: text), url.user == nil, url.password == nil else { return false }
            for item in url.queryItems ?? [] {
                if !permits(item.name) || item.name.lowercased().contains("signature") { return false }
            }
        }
        return true
    }
}

enum CmsCacheTransport {
    /// No shared cookies, HTTP response cache, credential storage or redirects.
    static let publicSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
}
