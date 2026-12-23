import Foundation
import RipulCmsCore

/// Raw responses terminate here. Only a local, temporary file is presented.
/// The host pins the authenticated origin and, separately, any file origins.
public struct CmsDocumentTransport {
    package enum Format: String {
        case pdf, xlsx
        package var mime: String {
            self == .pdf ? "application/pdf" : "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        }

        package func accepts(_ bytes: Data) -> Bool {
            switch self {
            case .pdf: return bytes.starts(with: "%PDF-".utf8)
            case .xlsx: return bytes.starts(with: [80, 75, 3, 4]) &&
                bytes.range(of: Data("[Content_Types].xml".utf8)) != nil &&
                bytes.range(of: Data("xl/workbook.xml".utf8)) != nil
            }
        }
    }

    package struct Request {
        package let path: String
        package let query: [String: String]
        package let format: Format
        package var linkPath: [String] = []
        package var pathParams: [String: CmsJSON] = [:]
        package var mimeAliases: [String] = []

        package init(path: String, query: [String: String], format: Format, linkPath: [String] = [],
                     pathParams: [String: CmsJSON] = [:], mimeAliases: [String] = []) {
            self.path = path
            self.query = query
            self.format = format
            self.linkPath = linkPath
            self.pathParams = pathParams
            self.mimeAliases = mimeAliases
        }

        /// Resolve values once as individual segments. Do not allow a raw URL,
        /// encoded delimiter or an unbound token to reach the signing closure.
        package var resolvedPath: String? {
            guard pathParams.count <= 16, query.count <= 64,
                  path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "/_-.{}".contains($0)) }),
                  pathParams.allSatisfy({ name, value in
                      path.contains("{" + name + "}") &&
                      !value.displayString.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                  }) else { return nil }
            return try? CmsOperationHTTP.expand(path, pathParams)
        }

        package var acceptedTypes: [String]? {
            // Only explicit application subtypes of this format can extend
            // the canonical type. The signature check remains mandatory.
            let allowed = ["application/" + format.rawValue, "application/x-" + format.rawValue]
            guard mimeAliases.count <= 2, mimeAliases.allSatisfy(allowed.contains) else { return nil }
            return [format.mime] + mimeAliases.filter { $0 != format.mime }
        }
    }

    package enum Failure: Error, Equatable { case unavailable, expired, invalid, tooLarge }

    private final class Direct: NSObject, URLSessionTaskDelegate {
        package func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let origin: URL
    private let signedOrigins: [URL]
    private let configuration: URLSessionConfiguration
    private let authorize: (String) throws -> URLRequest
    private let rejected: () -> Void
    private let limit: Int

    public init(origin: URL, session: URLSession, signedOrigins: [URL] = [],
                maximumBytes: Int = 12_000_000, rejected: @escaping () -> Void = {},
                authorize: @escaping (String) throws -> URLRequest) {
        self.origin = origin
        let config = session.configuration
        config.httpAdditionalHeaders = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        self.configuration = config
        self.signedOrigins = signedOrigins
        self.limit = min(maximumBytes, 25_000_000)
        self.rejected = rejected
        self.authorize = authorize
    }

    private static func matches(_ url: URL, origin: URL) -> Bool {
        url.scheme == "https" && origin.scheme == "https" && url.host != nil &&
        url.host == origin.host && (url.port ?? 443) == (origin.port ?? 443) &&
        url.user == nil && url.password == nil && url.fragment == nil
    }

    package func fetch(_ document: Request) async throws -> Data {
        do {
            try Task.checkCancellation()
            guard limit > 0, let path = document.resolvedPath,
                  let types = document.acceptedTypes else { throw Failure.invalid }
            var request = try authorize(path)
            guard let url = request.url, Self.matches(url, origin: origin), url.query == nil,
                  request.httpMethod == "GET", request.httpBody == nil,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw Failure.invalid }
            if !document.query.isEmpty {
                parts.queryItems = document.query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            }
            guard let resolved = parts.url, resolved.absoluteString.utf8.count <= 8192 else { throw Failure.invalid }
            request.url = resolved
            if !document.linkPath.isEmpty {
                guard !signedOrigins.isEmpty, document.linkPath.count <= 8 else { throw Failure.unavailable }
                let json = try await receive(request, types: ["application/json"], cap: 64_000, authenticated: true)
                var node: Any = try JSONSerialization.jsonObject(with: json) // main-thread-ok: a download runs off the main actor
                for key in document.linkPath {
                    guard let value = (node as? [String: Any])?[key] else { throw Failure.invalid }
                    node = value
                }
                guard let value = node as? String, value.utf8.count <= 8192, let link = URL(string: value),
                      signedOrigins.contains(where: { Self.matches(link, origin: $0) }) else { throw Failure.invalid }
                // A signed location never receives session headers, cookies or credentials.
                request = URLRequest(url: link)
            }
            let bytes = try await receive(request, types: types, cap: limit,
                                          authenticated: document.linkPath.isEmpty)
            guard document.format.accepts(bytes) else { throw Failure.invalid }
            return bytes
        } catch let error as Failure { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw Failure.unavailable }
    }

    private func receive(_ raw: URLRequest, types: [String], cap: Int, authenticated: Bool) async throws -> Data {
        try Task.checkCancellation()
        var request = raw
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        request.setValue(types.joined(separator: ", "), forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: configuration, delegate: Direct(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.invalid }
        if http.statusCode == 401 && authenticated { rejected() }
        if [401,403,410].contains(http.statusCode) { throw Failure.expired }
        guard http.statusCode == 200, let received = http.mimeType?.lowercased(), types.contains(received) else { throw Failure.invalid }
        guard http.expectedContentLength <= Int64(cap) else { throw Failure.tooLarge }
        var data = Data()
        for try await byte in stream {
            guard data.count < cap else { throw Failure.tooLarge }
            data.append(byte)
            if data.count.isMultiple(of: 8192) { try Task.checkCancellation() }
        }
        try Task.checkCancellation()
        return data
    }
}
