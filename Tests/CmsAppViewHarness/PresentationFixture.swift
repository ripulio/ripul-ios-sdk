import Foundation
import SwiftUI
import UIKit
import RipulAgent

/// Independent, local-only exercise of the real renderer. No visitor key,
/// network path, persisted account or real mutation is involved.
struct PresentationFixture: View {
    private let config: CmsClientConfig

    init() {
        var client = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://museum.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [ExhibitionTransport.self]
        client.urlSession = URLSession(configuration: session)
        client.siteKeyId = "offline"
        client.operationHost = .init(origin: "museum") { try ExhibitionTransport.booking($0) }
        config = client
    }

    var body: some View {
        let app = CmsAppView(cmsId: "museum", clientConfig: config,
                             initialPageSlug: CommandLine.arguments.contains("--restore-tab") ? nil : "exhibit")
        if CommandLine.arguments.contains("--large-header") {
            app.dynamicTypeSize(.accessibility3)
        } else {
            app
        }
    }
}

private final class ExhibitionTransport: URLProtocol {
    private static let lock = NSLock()
    private static var departures = 0
    private static var folded = false
    private static var open = false
    private static var bookingState = "Pending"
    private static var audio = false
    private static var visitors = CmsJSON.number(2)

    static func booking(_ request: CmsApiOperationRunner.Request) throws -> CmsApiOperationRunner.Row {
        try lock.withLock {
            if request.path == "/members/current" {
                if request.method == "PATCH" {
                    guard let nested = request.body?["member"]?.objectValue?["details"]?.objectValue,
                          nested.count == 1, let value = nested["audio"]?.boolValue else { throw URLError(.badURL) }
                    audio = value
                } else if request.method != "GET" { throw URLError(.badURL) }
                return ["success": .bool(true), "member": .object(["id": .number(9),
                    "details": .object(["audio": .bool(audio), "code": .string("test-only")])])]
            }
            guard bookingState == "Pending" else { throw URLError(.unsupportedURL) }
            switch (request.method, request.path) {
            case ("GET", "/bookings/42/read"): break
            case ("PATCH", "/bookings/42/edit"):
                guard let count = request.body?["visitors"] else { throw URLError(.badURL) }
                visitors = count
            case ("POST", "/bookings/42/save"): bookingState = "Submitted"
            case ("POST", "/bookings/42/undo"): bookingState = "Open"
            case ("DELETE", "/bookings/42/delete"): bookingState = "Removed"
            default: throw URLError(.unsupportedURL)
            }
            return ["id": .number(42), "visitors": visitors, "success": .bool(true), "confirmed": .bool(true)]
        }
    }
    private static let opened = Date().addingTimeInterval(-3732).timeIntervalSince1970

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "museum.invalid",
              let body = try? Self.lock.withLock({ try reply(url.path) }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let picture = url.path.contains("/images/")
        let found = picture && URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains(URLQueryItem(name: "v", value: "ring")) == true
        let response = HTTPURLResponse(url: url, statusCode: picture && !found ? 404 : 200, httpVersion: nil,
                                       headerFields: ["Content-Type": found ? "image/png" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let bytes = found ? UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
            context.cgContext.setStrokeColor(CGColor(red: 0, green: 0.55, blue: 0.38, alpha: 1))
            context.cgContext.setLineWidth(6)
            context.cgContext.strokeEllipse(in: CGRect(x: 5, y: 5, width: 54, height: 54))
        } : body
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func reply(_ path: String) throws -> Data {
        switch path {
        case "/admin/cms-definitions/museum":
            let standard = CommandLine.arguments.contains("--feature-tab") ? "FeatureTab" : "Presentation"
            let resource = CommandLine.arguments.contains("--gallery") ? "OrderGallery"
                : CommandLine.arguments.contains("--rooms") ? "MuseumRooms"
                : CommandLine.arguments.contains("--appearance") ? "Appearance"
                : CommandLine.arguments.contains("--embeds") ? "Embeds"
                : CommandLine.arguments.contains("--covers") ? "Covers" : standard
            let url = Bundle.main.url(forResource: resource, withExtension: "json")!
            let data = try Data(contentsOf: url)
            if resource == "OrderGallery", let mode = CommandLine.arguments.first(where: { ["--inherit", "--opt-out"].contains($0) }) {
                var root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
                var pages = root["pages"] as! [[String: Any]]
                pages[0]["masthead"] = mode == "--inherit" ? nil : false
                pages[0]["titleDisplay"] = "hidden"
                root["pages"] = pages
                return try JSONSerialization.data(withJSONObject: root)
            }
            if CommandLine.arguments.contains("--large-header") {
                typealias Row = [String: Any]
                guard var root = try JSONSerialization.jsonObject(with: data) as? Row,
                      var pages = root["pages"] as? [Row], var blocks = pages.first?["blocks"] as? Row,
                      var items = blocks["items"] as? [Row], var props = items.first?["props"] as? Row,
                      var tree = props["root"] as? Row else { throw URLError(.badServerResponse) }
                tree["minHeight"] = 420
                props["root"] = tree
                items[0]["frame"] = ["pin": "behind", "pinUnder": "straight"]
                items[0]["props"] = props
                blocks["items"] = items
                pages[0]["blocks"] = blocks
                root["pages"] = pages
                return try JSONSerialization.data(withJSONObject: root)
            }
            return data
        case "/v1/cms-definitions/museum/queries/map/run":
            return Data(#"{"ok":true,"rows":[{"room":"Atrium"}]}"#.utf8)
        case "/v1/cms-definitions/museum/queries/orders/run":
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let date = formatter.string(from: Date())
            let rows = [
                ["id":"a","key":"ring","missing":"absent","name":"Atlas","symbol":"star.fill","date":date],
                ["id":"b","key":"absent","name":"Poster","symbol":"star.fill","date":date]
            ]
            return try JSONSerialization.data(withJSONObject: ["ok":true,"rows":rows] as [String:Any])
        case "/v1/cms-definitions/museum/images/prints", "/v1/cms-definitions/museum/images/crests":
            return Data()
        case "/v1/cms-definitions/museum/mutations/fold/run":
            Self.folded.toggle()
        case "/v1/cms-definitions/museum/mutations/reveal/run":
            Self.open.toggle()
        case "/v1/cms-definitions/museum/queries/rooms/run":
            var rooms: [[String:Any]] = [
                ["id":"floor","name":"West wing","period":"Level 2","kind":"fold",
                 "action":Self.folded ? "Open wing" : "Close wing",
                 "arrow":Self.folded ? "chevron.right" : "chevron.down"]
            ]
            if !Self.folded {
                for index in 1...4 {
                    rooms.append(["id":"painting\(index)", "name":"Portrait \(index)", "symbol":"photo"])
                }
            }
            rooms.append(["id":"maps","name":"Maps","parent":true,"open":Self.open,
                          "action":Self.open ? "Hide maps" : "Show maps","symbol":"map"])
            if Self.open { rooms.append(["id":"north","name":"Northern atlas","symbol":"globe"]) }
            for index in 1...16 {
                rooms.append(["id":"study\(index)", "name":"Study \(index)", "symbol":"pencil"])
            }
            if CommandLine.arguments.contains("--tall-tail") {
                // Only later, recycled cells have captions. The initial
                // window must underestimate the final scrollable extent.
                for index in 17...32 {
                    rooms.append(["id":"study\(index)", "name":"Study \(index)",
                                  "symbol":"pencil", "caption":"Display case \(index)"])
                }
            }
            return try JSONSerialization.data(withJSONObject: ["ok":true,"rows":rooms] as [String:Any])
        case "/v1/cms-definitions/museum/queries/booking/run":
            let booking: [String: Any] = ["id":42, "state":Self.bookingState]
            return try JSONSerialization.data(withJSONObject: ["ok":true, "rows":[booking]] as [String:Any])
        case "/v1/cms-definitions/museum/queries/visit/run":
            let row: [String:Any] = ["id": "room", "opened": Self.opened, "departures": Self.departures,
                                    "times": [["id":"m","name":"Morning","price":"€12.00"],
                                              ["id":"a","name":"Afternoon","price":"€12.00"]]]
            return try JSONSerialization.data(withJSONObject: ["ok":true, "rows":[row]] as [String:Any])
        case "/v1/cms-definitions/museum/queries/collection/run":
            let rows = (1...165).map { ["id": String($0), "name": "Exhibit \($0)", "room": "Gallery \(($0-1)/12+1)"] }
            return try JSONSerialization.data(withJSONObject: ["ok":true, "rows": rows] as [String:Any])
        case "/v1/cms-definitions/museum/mutations/leave/run":
            Self.departures += 1
        case "/v1/cms-definitions/museum/mutations/enter/run",
             "/v1/cms-definitions/museum/mutations/book/run":
            break
        default:
            throw URLError(.unsupportedURL)
        }
        return Data(#"{"ok":true,"affectedRows":1}"#.utf8)
    }
}
