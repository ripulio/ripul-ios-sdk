import Foundation
import RipulCmsCore
import Security

/// Where a site's widgets read, and as whom: the backend's address and the headers the app sends
/// with a read. The app keeps it where only it and its widget extension can (a Keychain item of
/// their App Group, on this phone alone), and takes it away when the person signs out.
public struct CmsReadAccess: Codable, Equatable {
    public var base: URL
    public var headers: [String: String]
    /// How the backend says it no longer knows the person, when not with a 401: a reply with
    /// every one of the fields in one of these.
    public var ended: [[String: CmsJSON]]

    public init(base: URL, headers: [String: String], ended: [[String: CmsJSON]] = []) {
        self.base = base
        self.headers = headers
        self.ended = ended
    }

    /// The backend no longer knows the person: nothing is asked again until the app says so.
    package struct Refused: Error {}
    /// An answer that is no use, and what the log may say of it: its fields' names, not what is in them.
    package struct Unusable: Error, CustomStringConvertible {
        package var description: String
    }

    // MARK: Asking

    /// A read, as the app would send it. Nothing else gets through.
    package func send(_ request: CmsApiOperationRunner.Request) async throws -> CmsApiRow {
        guard request.method == "GET", request.body == nil, base.scheme == "https", request.path.hasPrefix("/"),
              var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw CmsApiFailure.invalidOperation }
        parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + request.path
        parts.queryItems = request.query.isEmpty ? nil : request.query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw CmsApiFailure.invalidOperation }
        var ask = URLRequest(url: url)
        for (name, value) in headers { ask.setValue(value, forHTTPHeaderField: name) }
        let (data, answer) = try await Self.session.data(for: ask)
        guard let http = answer as? HTTPURLResponse, http.url == url, data.count <= 2_000_000 else { throw CmsApiFailure.invalidReply }
        let row = try? JSONDecoder().decode(CmsApiRow.self, from: data) // main-thread-ok: async, on no actor
        if refused(status: http.statusCode, row: row) { throw Refused() }
        guard (200..<300).contains(http.statusCode), let row else {
            throw Unusable(description: "HTTP \(http.statusCode), \(http.mimeType ?? "no type"), \(row?.keys.sorted().joined(separator: " ") ?? "\(data.count) bytes")")
        }
        return row
    }

    package func refused(status: Int, row: CmsApiRow?) -> Bool {
        // Not a 403: a firewall in front of the backend gives those too, to anyone.
        if status == 401 { return true }
        guard let row else { return false }
        return ended.contains { fields in !fields.isEmpty && fields.allSatisfy { row[$0.key] == $0.value } }
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 8
        settings.timeoutIntervalForResource = 10
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        return URLSession(configuration: settings, delegate: StayPut(), delegateQueue: nil)
    }()

    /// The headers must not follow a redirect to another address.
    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // MARK: Keeping it (Keychain work: call these off the main thread)

    private static func item(_ appGroup: String, _ siteId: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.ripul.widgets", kSecAttrAccount: siteId,
         kSecAttrAccessGroup: appGroup, kSecUseDataProtectionKeychain: true]
    }

    package static func load(appGroup: String, siteId: String) -> CmsReadAccess? {
        var found: CFTypeRef?
        let query = item(appGroup, siteId).merging([kSecReturnData: true]) { _, new in new }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil } // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
        return try? JSONDecoder().decode(CmsReadAccess.self, from: data) // main-thread-ok: as above
    }

    /// True once it is there, whether or not it had to be written.
    @discardableResult
    package func save(appGroup: String, siteId: String) -> Bool {
        if Self.load(appGroup: appGroup, siteId: siteId) == self { return true }
        guard let data = try? JSONEncoder().encode(self) else { return false } // main-thread-ok: callers are off it (CmsWidgetSync)
        Self.remove(appGroup: appGroup, siteId: siteId)
        // Readable with the phone locked, once it has been unlocked after a restart, as the rows are.
        let new = Self.item(appGroup, siteId).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { _, new in new }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess // main-thread-ok: as above
    }

    package static func remove(appGroup: String, siteId: String) {
        SecItemDelete(item(appGroup, siteId) as CFDictionary) // main-thread-ok: callers are off it (CmsWidgetSync, the extension)
    }
}
