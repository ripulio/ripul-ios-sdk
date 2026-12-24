import RipulAgent
import RipulSubscriptions
import SwiftUI

/// A museum that sells memberships, by its site alone (Membership.json): the real renderer, Apple's test store
/// (Membership.storekit) and a server in memory. The Staff tab changes what that server says, as its staff would.
struct MembershipFixture: View {
    private let config: CmsClientConfig

    init() {
        var client = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://museum.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [MembershipServer.self]
        client.urlSession = URLSession(configuration: session)
        client.siteKeyId = "offline"
        client.selling = CmsSellingSetup(store: CmsAppStore(), account: { "visitor-9" })
        config = client
        if CommandLine.arguments.contains("--till-off") {
            // The same phone, opened again while the museum still can't put a payment on record.
            MembershipServer.change { $0.till = false }
        } else {
            // Each check starts with a phone that has never seen this museum.
            for key in ["ripul.cms.purchases:museum", "ripul.cms.entitlements:museum"] { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    var body: some View {
        CmsAppView(cmsId: "museum", clientConfig: config, hostTabs: [
            CmsAppHostTab(id: "staff", title: "Staff", systemImage: "wrench") {
                List {
                    Button("Change the offer") { MembershipServer.change { $0.halfTerm.toggle() } }
                    Button("Server off or on") { MembershipServer.change { $0.reachable.toggle() } }
                    Button("Till off or on") { MembershipServer.change { $0.till.toggle() } }
                    // The address in the museum's newsletter, as iOS hands it to an app.
                    Button("Follow the newsletter") { CmsAppController.open(link: URL(string: "https://museum.invalid/go/reserve")!) }
                    BookingsRow()
                }
            }
        ], initialPageSlug: "visit")
    }
}

private struct BookingsRow: View {
    @State private var said = "Show the bookings"
    var body: some View { Button(said) { said = "Bookings: " + MembershipServer.bookings } }
}

/// The museum's server: what is on offer, who is a member, and which offer sold it.
private final class MembershipServer: URLProtocol {
    struct State {
        var halfTerm = false
        var reachable = true
        /// Whether it can put a payment on record.
        var till = true
        /// The offer that sold it, once somebody is a member.
        var soldBy: String?
        /// Each visit booked, as the server was told of it.
        var bookings: [String] = []
    }
    private static let lock = NSLock()
    private static var state = State()
    static func change(_ edit: (inout State) -> Void) { lock.withLock { edit(&state) } }
    static var bookings: String { lock.withLock { state.bookings.joined(separator: ", ") } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "museum.invalid", let body = try? Self.lock.withLock({ try reply(url.path) }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func reply(_ path: String) throws -> Data {
        if path == "/admin/cms-definitions/museum" {
            return try Data(contentsOf: Bundle.main.url(forResource: "Membership", withExtension: "json")!)
        }
        guard Self.state.reachable else { throw URLError(.notConnectedToInternet) }
        let member = Self.state.soldBy != nil, halfTerm = Self.state.halfTerm
        switch path {
        case "/v1/cms-definitions/museum/queries/my_membership/run":
            return rows([["key": "print_room", "active": member, "store": member ? "apple" : "", "account_stamp": "6d757365-756d-4000-8000-000000000009"]])
        case "/v1/cms-definitions/museum/queries/my_visit/run":
            return rows([["name": "Grace", "guest": true]])
        case "/v1/cms-definitions/museum/queries/sign_offer/run":
            // Apple's promotional offers are signed by the server that makes them. The check hands this one its key.
            let told = try told()
            guard let key = MuseumOfferKey(handed: ProcessInfo.processInfo.environment["MUSEUM_KEY"]) else { return rows([]) }
            let offer = told["offer_id"] ?? "", plan = told["product_id"] ?? "", app = Bundle.main.bundleIdentifier ?? ""
            return rows([CommandLine.arguments.contains("--signed-in-parts")
                ? try key.signsInParts(offer, of: plan, for: told["account_stamp"] ?? "", in: app)
                : try key.signs(offer, of: plan, in: app)])
        case "/v1/cms-definitions/museum/queries/join_offer/run":
            if try told()["placement"] == "leaving" { return rows([["headline": "Before you go", "credit": ["offer": "leaving"]]]) }
            return rows([halfTerm
                ? ["headline": "Half-term in the print room", "subheadline": "Bring somebody small. {first_offer}, then {price}.", "credit": ["offer": "half-term"]]
                : ["headline": "The print room is for members", "subheadline": "Twelve prints, changed each month.", "credit": ["offer": "standard"]]])
        case "/v1/cms-definitions/museum/queries/memberships/run":
            let bullets = ["Every print, up close", "Bring a guest", "No tours booked out"]
            if try told()["placement"] == "leaving" {
                return rows([["product_id": "museum.member.monthly", "offer_id": "stay", "title": "Monthly", "button": "Stay for {first_saving_percent}% off", "entitlements": ["print_room"]]])
            }
            let month: [String: Any] = ["product_id": "museum.member.monthly", "title": "Monthly", "subtitle": halfTerm ? "{first_offer}" : "",
                                        "button": "Join for {price} a month", "bullets": bullets, "entitlements": ["print_room"]]
            let year: [String: Any] = ["product_id": "museum.member.yearly", "title": "Yearly", "subtitle": "{price_per_month} a month", "badge": "Save {saving_percent}%",
                                       "button": "Start {trial} free", "bullets": bullets, "entitlements": ["print_room"], "is_default": true]
            return rows(halfTerm ? [month] : [year, month])
        case "/v1/cms-definitions/museum/mutations/confirm_membership/run":
            guard Self.state.till else { throw URLError(.timedOut) }
            Self.state.soldBy = try told()["offer"] ?? "nobody"
            let message = "Welcome. You joined with the \(Self.state.soldBy!) offer."
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1, "result": ["outcome": "granted", "message": message]] as [String: Any])
        case "/v1/cms-definitions/museum/mutations/say_why/run":
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1] as [String: Any])
        case "/v1/cms-definitions/museum/mutations/book_visit/run":
            Self.state.bookings.append(try told()["guest"] == nil ? "alone" : "with a guest")
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1] as [String: Any])
        default:
            throw URLError(.unsupportedURL)
        }
    }

    /// What the phone sent with it. A parameter is sent as itself, or as `{ type, value }`.
    private func told() throws -> [String: String] {
        let params = (try JSONSerialization.jsonObject(with: sent()) as? [String: Any])?["params"] as? [String: Any] ?? [:]
        return params.compactMapValues { value in (((value as? [String: Any])?["value"]) ?? value).map { "\($0)" } }
    }

    private func rows(_ rows: [[String: Any]]) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["ok": true, "rows": rows] as [String: Any])) ?? Data()
    }

    /// The body: a session hands it over as a stream.
    private func sent() -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
