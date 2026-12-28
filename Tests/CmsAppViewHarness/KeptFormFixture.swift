import Foundation
import RipulAgent
import SwiftUI

/// Forms that can be finished later, against a server in memory that has one kept on another device
/// (docs/cms-record-form.md, "Finishing it later"). `--forget` starts with nothing on this phone.
struct KeptFormFixture: View {
    private let config: CmsClientConfig

    init() {
        if CommandLine.arguments.contains("--forget"),
           let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("RipulCmsKeptForms"))
        }
        var client = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://museum.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [KeptFormTransport.self]
        client.urlSession = URLSession(configuration: session)
        client.siteKeyId = "offline"
        config = client
    }

    var body: some View { CmsAppView(cmsId: "museum", clientConfig: config, initialPageSlug: "exhibit") }
}

private final class KeptFormTransport: URLProtocol {
    private typealias Row = [String: Any]
    private static let lock = NSLock()
    private static var forms: [String: Row] = {
        let started = Date().addingTimeInterval(-86_400)
        let form: Row = ["key": "add_repair.new", "mutation": "add_repair", "title": "Repair in the print room", "startedAt": stamp(started),
                         "changedAt": stamp(started), "until": stamp(started.addingTimeInterval(7 * 86_400)), "opened": Row(), "missing": ["photo"],
                         "values": ["what": "The blind won’t come down", "room": "the print room", "urgent": false, "photo": NSNull()] as Row]
        return ["add_repair.new": form]
    }()

    private static func stamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, answer) = Self.lock.withLock { reply() }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func reply() -> (Int, Data) {
        func json(_ row: Row, _ status: Int = 200) -> (Int, Data) { (status, (try? JSONSerialization.data(withJSONObject: row)) ?? Data()) }
        let path = request.url?.path ?? "", kept = "/v1/cms-definitions/museum/kept-forms"
        if path == "/admin/cms-definitions/museum" {
            return (200, Bundle.main.url(forResource: "KeptForms", withExtension: "json").flatMap { try? Data(contentsOf: $0) } ?? Data())
        }
        if path.hasSuffix("/run") { return json(["ok": true, "affectedRows": 1]) }
        guard path.hasPrefix(kept) else { return json(["error": "Not here"], 404) }
        let key = String(path.dropFirst(kept.count + 1))
        switch request.httpMethod {
        case "PUT":
            guard var form = body()?["form"] as? Row else { return json(["error": "No form"], 422) }
            form["changedAt"] = Self.stamp(Date())
            Self.forms[key] = form
            return json(["form": form])
        case "DELETE":
            Self.forms[key] = nil
            return json(["ok": true])
        default:
            if key.isEmpty { return json(["forms": Array(Self.forms.values)]) }
            return Self.forms[key].map { json(["form": $0]) } ?? json(["error": "Not found"], 404)
        }
    }

    private func body() -> Row? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        return (try? JSONSerialization.jsonObject(with: stream)) as? Row
    }
}
