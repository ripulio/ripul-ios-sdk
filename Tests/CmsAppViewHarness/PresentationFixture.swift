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
        if let url = request.url, let answer = VisitsFixture.answer(request) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: answer.body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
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
        } : url.path.contains("/files/photos/") ? Self.stored(url.lastPathComponent == "content" ? url.deletingLastPathComponent().lastPathComponent : "") : body
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// A file in the made-up site's store: a roof against the sky, or a signature.
    private static func stored(_ id: String) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 800, height: id == "f_sign" ? 400 : 600)).pngData { context in
            let draw = context.cgContext
            draw.setFillColor(UIColor(red: 0.55, green: 0.75, blue: 0.92, alpha: 1).cgColor)
            if id == "f_sign" { draw.setFillColor(UIColor.white.cgColor) }
            draw.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            draw.setLineWidth(8)
            draw.setStrokeColor(UIColor(white: 0.1, alpha: 1).cgColor)
            draw.addLines(between: id == "f_sign" ? [.init(x: 100, y: 300), .init(x: 250, y: 90), .init(x: 380, y: 310), .init(x: 700, y: 180)]
                          : [.init(x: 60, y: 420), .init(x: 400, y: 140), .init(x: 740, y: 420), .init(x: 60, y: 420)])
            draw.setFillColor(UIColor(red: 0.70, green: 0.29, blue: 0.20, alpha: 1).cgColor)
            draw.drawPath(using: id == "f_sign" ? .stroke : .fillStroke)
        }
    }

    /// The visit a form saved, and in words what each of its files is: read out of what was sent, as a server would.
    private static var visit: [String: Any]?

    private static func kept(from request: URLRequest) -> [String: Any]? {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var part = [UInt8](repeating: 0, count: 65536)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { data.append(part, count: n) }
        }
        guard let params = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["params"] as? [String: [String: Any]] else { return nil }
        var row = params.compactMapValues { $0["value"] }
        row["kept"] = params.keys.sorted().compactMap { name -> String? in
            guard let value = params[name]?["value"], !(value is NSNull) else { return nil }
            guard let text = value as? String, text.hasPrefix("{"),
                  let file = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return "\(name) \(value)" }
            if let place = file["address"] { return "\(name) \(place) at \(file["lat"] ?? "nowhere")" }
            guard let address = file["dataUrl"] as? String, let bytes = Data(base64Encoded: String(address.split(separator: ",")[1])),
                  bytes.count == file["size"] as? Int else { return nil }
            let picture = UIImage(data: bytes)
            return "\(name) \(file["mimeType"] ?? "") \(Int(picture?.size.width ?? 0)) by \(Int(picture?.size.height ?? 0))"
        }.joined(separator: ", ")
        return row
    }

    private func reply(_ path: String) throws -> Data {
        switch path {
        case "/admin/cms-definitions/museum":
            let standard = CommandLine.arguments.contains("--feature-tab") ? "FeatureTab" : "Presentation"
            let resource = CommandLine.arguments.contains("--gallery") ? "OrderGallery"
                : CommandLine.arguments.contains("--rooms") ? "MuseumRooms"
                : CommandLine.arguments.contains("--appearance") ? "Appearance"
                : CommandLine.arguments.contains("--embeds") ? "Embeds"
                : CommandLine.arguments.contains("--covers") ? "Covers"
                : CommandLine.arguments.contains("--forms-kept") ? "FormsKept"
                : CommandLine.arguments.contains("--forms") ? "Forms"
                : CommandLine.arguments.contains("--maps") ? "Maps"
                : CommandLine.arguments.contains("--figures") ? "Figures"
                : VisitsFixture.isOn ? "Visits" : standard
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
        case "/v1/cms-definitions/museum/queries/visits/run":
            if CommandLine.arguments.contains("--forms-kept") {
                // As a server with a file store keeps them: which file each is, no bytes.
                let kept = { (name: String, type: String, id: String) in #"{"name":"\#(name)","mimeType":"\#(type)","size":48213,"store":"photos","fileId":"\#(id)"}"# }
                return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": [["id": 1, "site": "14 Harbour Road",
                    "photo": kept("Roof.jpg", "image/jpeg", "f_roof"), "signature": kept("Signature.png", "image/png", "f_sign")]]] as [String: Any])
            }
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": Self.visit.map { [$0] } ?? []] as [String: Any])
        case "/v1/cms-definitions/museum/mutations/add_visit/run", "/v1/cms-definitions/museum/mutations/add_visit_cards/run",
             "/v1/cms-definitions/museum/mutations/check_asset/run", "/v1/cms-definitions/museum/mutations/check_asset_cards/run":
            Self.visit = Self.kept(from: request)
        case let file where file.hasPrefix("/v1/cms-definitions/museum/files/photos/"): break
        case "/v1/cms-definitions/museum/queries/assets/run":
            return Data(#"{"ok":true,"rows":[{"id":1,"name":"Scissor lift","barcode":"BIN-1"},{"id":2,"name":"Tower light","barcode":"BIN-2"},{"id":3,"name":"Water pump","barcode":"BIN-3"}]}"#.utf8)
        case "/v1/cms-definitions/museum/queries/figures/run":
            return Data(#"{"ok":true,"rows":[{"now":4820,"before":4100,"target":6000,"late":7,"late_before":4}]}"#.utf8)
        case let path where path.hasPrefix("/v1/cms-definitions/museum/queries/map_"):
            // The maps' rows are kept beside their site, in Maps.json.
            let site = try JSONSerialization.jsonObject(with: Data(contentsOf: Bundle.main.url(forResource: "Maps", withExtension: "json")!)) as! [String: Any]
            let slug = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": (site["rows"] as! [String: Any])[slug] ?? []] as [String: Any])
        case "/v1/cms-definitions/museum/queries/events/run":
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-"
            let month = formatter.string(from: Date())
            let rows = [("01", "School visit", "#0A7D4F"), ("03", "Boiler service", "#C2410C"), ("03", "Trustees", "#1D4ED8"), ("09", "Members' evening", "#7C3AED"),
                        ("14", "School visit", "#0A7D4F"), ("14", "Key handover", ""), ("14", "Gas check", "#C2410C"), ("14", "Inventory", "#1D4ED8"),
                        ("18", "Annual inspection of the roof", "#1D4ED8"), ("25", "Closed", "#B91C1C"), ("26", "Closed", "#B91C1C")]
                .map { ["on": month + $0.0, "who": $0.1, "colour": $0.2] }
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": rows] as [String: Any])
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
