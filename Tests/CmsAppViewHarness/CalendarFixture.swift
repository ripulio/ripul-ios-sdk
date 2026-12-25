import RipulAgent
import SwiftUI

/// A museum's guide adds tours from the calendar on their phone (Diary.json). The calendar is made up, and so is the
/// server, which keeps the tours it is sent.
struct CalendarFixture: View {
    private let config: CmsClientConfig

    init() {
        var client = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://diary.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [DiaryServer.self]
        client.urlSession = URLSession(configuration: session)
        client.siteKeyId = "offline"
        client.calendar = MadeUpCalendar()
        client.account = { "guide-7" }
        config = client
        // Each check starts with a phone that has sent nothing on.
        for key in ["io.ripul.calendar.sent.diary", "io.ripul.calendar.hidesKnown"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    var body: some View { CmsAppView(cmsId: "diary", clientConfig: config, initialPageSlug: "tours") }
}

/// Twelve mornings with a tour each, from tomorrow, and a festival that lasts too long to be one.
private struct MadeUpCalendar: CmsCalendarSource {
    var allowed: Bool? { true }
    func ask() async -> Bool { true }

    func events(from: Date, to: Date) async -> [CmsCalendarEvent] {
        let calendar = Calendar.current, tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        func at(_ day: Int, _ hour: Int) -> Date { calendar.date(byAdding: DateComponents(day: day, hour: hour), to: tomorrow)! }
        let names = ["Print room", "Members’ evening", "Atrium", "School visit"]
        return (0..<12).map { .init(id: "tour-\($0)", title: names[$0 % 3], start: at($0, 9), end: at($0, 11), place: "East door", calendar: "Work") }
            + [.init(id: "school", title: names[3], start: at(12, 13), end: at(12, 14), place: "West door", calendar: "Work"),
               .init(id: "festival", title: "Festival", start: at(13, 9), end: at(15, 18), calendar: "Work")]
    }
}

final class DiaryServer: URLProtocol {
    private static let lock = NSLock()
    private static var tours: [[String: Any]] = []
    private static var heard: [String] = []
    private static var schools = ["Hillside"]
    /// What it was asked to do, as `check_in guide=7 tour=12`.
    static var told: [String] { lock.withLock { heard } }
    static func forget() { lock.withLock { (tours, heard) = ([], []) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "diary.invalid", let body = try? Self.lock.withLock({ try reply(url.path) }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func reply(_ path: String) throws -> Data {
        switch path {
        case "/admin/cms-definitions/diary":
            return try Data(contentsOf: Bundle.main.url(forResource: "Diary", withExtension: "json")!)
        case "/v1/cms-definitions/diary/queries/booked/run":
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": Self.tours] as [String: Any])
        case "/v1/cms-definitions/diary/queries/guides/run":
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": [["id": 7, "name": "Ada"]]] as [String: Any])
        case "/v1/cms-definitions/diary/queries/schools/run":
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": Self.schools.map { ["id": $0.lowercased(), "name": $0] }] as [String: Any])
        case "/v1/cms-definitions/diary/mutations/add_guide/run":
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1, "result": ["id": 8, "name": said("name")]] as [String: Any])
        case "/v1/cms-definitions/diary/mutations/add_school/run":
            let name = try said("name")
            if name == "Nowhere" { return try JSONSerialization.data(withJSONObject: ["ok": false, "error": "There is no such school."] as [String: Any]) }
            Self.schools.append(name)
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1, "result": ["id": name.lowercased(), "name": name]] as [String: Any])
        case "/v1/cms-definitions/diary/queries/weeks/run":
            // Asked for once the guide is known.
            let asked = String(decoding: sent(), as: UTF8.self).contains("7")
            let weeks: [[String: Any]] = ["1 – 7 June", "8 – 14 June", "15 – 21 June"].enumerated().map { ["id": $0, "label": $1, "current": $0 == 1] }
            return try JSONSerialization.data(withJSONObject: ["ok": true, "rows": asked ? weeks : []] as [String: Any])
        case "/v1/cms-definitions/diary/mutations/add_tours/run":
            // A list goes as its JSON text.
            let params = (try JSONSerialization.jsonObject(with: sent()) as? [String: Any])?["params"] as? [String: Any]
            let text = (params?["tours"] as? [String: Any])?["value"] as? String ?? "[]"
            for tour in try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] ?? [] {
                func moment(_ day: String, _ time: String) -> String { "\(tour[day] ?? "")T\(tour[time] ?? "")" }
                Self.tours.append(["start": moment("day", "start"), "end": moment("end_day", "end"), "place": tour["place"] ?? ""])
            }
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1] as [String: Any])
        case "/v1/cms-definitions/diary/mutations/save_phone/run", "/v1/cms-definitions/diary/mutations/check_in/run":
            let params = (try JSONSerialization.jsonObject(with: sent()) as? [String: Any])?["params"] as? [String: Any] ?? [:]
            Self.heard.append((path.split(separator: "/").dropLast().suffix(1).map(String.init)
                + params.keys.sorted().map { "\($0)=\((params[$0] as? [String: Any])?["value"] ?? "")" }).joined(separator: " "))
            return try JSONSerialization.data(withJSONObject: ["ok": true, "affectedRows": 1] as [String: Any])
        default:
            throw URLError(.unsupportedURL)
        }
    }

    /// One value it was sent.
    private func said(_ name: String) throws -> String {
        let params = (try JSONSerialization.jsonObject(with: sent()) as? [String: Any])?["params"] as? [String: Any]
        return (params?[name] as? [String: Any])?["value"] as? String ?? ""
    }

    /// The body: a session hands it over as a stream.
    private func sent() -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), part = [UInt8](repeating: 0, count: 4096)
        while case let n = stream.read(&part, maxLength: part.count), n > 0 { data.append(part, count: n) }
        return data
    }
}
