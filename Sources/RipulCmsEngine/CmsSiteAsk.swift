import Foundation
import RipulCmsCore

/// A saved query or mutation of another CMS site, asked by a step of kind `site` in one of this site's operations.
///
/// It goes to Ripul's own service with that site's public key, as that site's pages ask it. Nothing of the person's
/// sign-in here goes with it: only the values the step names.
public struct CmsSiteAsk: Equatable {
    package typealias V = CmsOperationValues

    /// A site this one's operations may ask: an entry of `sites` in the library's index.
    public struct Site: Equatable {
        public let cmsId: String
        /// The public key its pages use (`pk_…`), and the address it may be used from.
        public let siteKey: String
        public let origin: String

        package init(_ json: CmsJSON) throws {
            guard let row = json.objectValue, Set(row.keys) == ["cmsId", "siteKey", "origin"],
                  let id = row.string("cmsId"), let key = row.string("siteKey"), let origin = row.string("origin"),
                  CmsSiteAsk.word(id), CmsSiteAsk.word(key), key.hasPrefix("pk_"),
                  let address = URLComponents(string: origin), address.scheme == "https", address.host?.isEmpty == false,
                  address.path.isEmpty, address.query == nil, address.fragment == nil, address.user == nil else {
                throw CmsApiFailure.invalidOperation
            }
            cmsId = id
            siteKey = key
            self.origin = origin
        }

        package var json: CmsJSON { .object(["cmsId": .string(cmsId), "siteKey": .string(siteKey), "origin": .string(origin)]) }
    }

    public let site: Site
    /// The saved query's or mutation's name on that site, and whether it writes there.
    public let slug: String
    public let writes: Bool
    /// By name: its value as text (null where there is none) and its type, as the service takes them.
    public let params: [String: CmsJSON]

    /// `POST` to this, under the service's address.
    public var path: String { "/v1/cms-definitions/\(site.cmsId)/\(writes ? "mutations" : "queries")/\(slug)/run" }

    package static func word(_ text: String) -> Bool {
        (1...256).contains(text.utf8.count) && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45
        }
    }

    // MARK: The step

    package static let types: Set<String> = ["string", "integer", "float", "boolean", "date", "timestamp"]

    package static func validate(_ step: CmsApiRow, writing: Bool) throws {
        try V.check((step["query"] != nil) != (step["mutation"] != nil))
        guard let name = step.string("site"), V.name(name),
              let slug = step.string("query") ?? step.string("mutation"), word(slug) else { throw CmsApiFailure.invalidOperation }
        if step["mutation"] != nil { try V.check(writing) }
        guard let params = step["params"] else { return }
        guard let rows = params.objectValue, rows.count <= 64, rows.keys.allSatisfy(V.name) else { throw CmsApiFailure.invalidOperation }
        for value in rows.values {
            guard let fields = value.objectValue, fields["ref"] == nil else { continue }
            guard Set(fields.keys) == ["value", "type"], let type = fields.string("type"), types.contains(type)
            else { throw CmsApiFailure.invalidOperation }
        }
    }

    package init(_ step: CmsApiRow, _ scope: CmsApiRow, sites: [String: Site]) throws {
        guard let name = step.string("site"), let site = sites[name],
              let slug = step.string("mutation") ?? step.string("query") else { throw CmsApiFailure.invalidOperation }
        self.site = site
        self.slug = slug
        writes = step["mutation"] != nil
        params = try (step.object("params") ?? [:]).mapValues { expr in
            if let fields = expr.objectValue, let value = fields["value"], let type = fields.string("type") {
                return try Self.param(V.resolve(value, scope), type: type)
            }
            return try Self.param(V.resolve(expr, scope), type: nil)
        }
    }

    /// A value says its own type unless the step does: a date, or a whole number in a column of decimals.
    private static func param(_ value: CmsJSON, type: String?) throws -> CmsJSON {
        func said(_ own: String) -> CmsJSON { .string(type ?? own) }
        switch value {
        case .null: return .object(["value": .null, "type": said("string")])
        case .string(let text): return .object(["value": .string(text), "type": said("string")])
        case .bool: return .object(["value": .string(value.displayString), "type": said("boolean")])
        case .number(let number): return .object(["value": .string(value.displayString), "type": said(V.integer(number) ? "integer" : "float")])
        case .array(let items):
            let kinds = Set(try items.map { item -> String in
                switch item {
                case .string: return "string"
                case .number(let number): return V.integer(number) ? "integer" : "float"
                default: throw CmsApiFailure.invalidInput
                }
            })
            let own = kinds.count == 1 ? kinds.first ?? "string" : kinds == ["integer", "float"] ? "float" : "string"
            return .object(["mode": .string("multi"), "type": said(own), "values": .array(items.map { .string($0.displayString) })])
        case .object: throw CmsApiFailure.invalidInput
        }
    }

    /// What the step gives when it doesn't say: a query's rows, or how many a mutation changed.
    package static func reply(_ step: CmsApiRow) -> CmsApiRow {
        guard step["extract"] == nil else { return step }
        var step = step
        step["extract"] = step["mutation"] == nil
            ? .object(["rows": .object(["paths": .array([.string("rows")]), "type": .string("array")])])
            : .object(["changed": .object(["paths": .array([.string("affectedRows")]), "type": .string("number"), "optional": .bool(true)])])
        return step
    }
}

/// Ripul's service, asked for another site's rows. An app has nothing to set up: a library's host asks through this
/// unless it is given another way.
public struct CmsSiteService {
    public let base: URL
    public static let standard = CmsSiteService(base: URL(string: RipulDomain.llmProxyURL)!)

    public init(base: URL) { self.base = base }

    /// The site's own answer. A definite no is `Failure.refused`; anything else that isn't an answer says nothing about
    /// whether a mutation ran.
    public func send(_ ask: CmsSiteAsk) async throws -> [String: CmsJSON] {
        guard let url = URL(string: ask.path, relativeTo: base)?.absoluteURL, url.scheme == "https" else { throw CmsApiFailure.invalidOperation }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ask.site.siteKey, forHTTPHeaderField: "X-Site-Key")
        request.setValue(ask.site.origin, forHTTPHeaderField: "Origin")
        request.httpBody = try JSONEncoder().encode(["params": ask.params]) // main-thread-ok: an operation runs off the main actor
        let (data, answer) = try await Self.session.data(for: request)
        guard let http = answer as? HTTPURLResponse, http.url == url else { throw CmsApiFailure.invalidReply }
        return try Self.answer(status: http.statusCode, data)
    }

    package static func answer(status: Int, _ data: Data) throws -> [String: CmsJSON] {
        // Too long a wait may have ended after the mutation ran; every other 4xx came before it did.
        if (400..<500).contains(status), status != 408 { throw CmsApiFailure.refused }
        guard (200..<300).contains(status), data.count <= 2_000_000,
              let row = try? JSONDecoder().decode([String: CmsJSON].self, from: data) // main-thread-ok: as above
        else { throw CmsApiFailure.invalidReply }
        if row["ok"] == .bool(false) || (row["error"] ?? .null) != .null { throw CmsApiFailure.refused }
        return row
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.timeoutIntervalForResource = 30
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        return URLSession(configuration: settings, delegate: StayPut(), delegateQueue: nil)
    }()

    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
