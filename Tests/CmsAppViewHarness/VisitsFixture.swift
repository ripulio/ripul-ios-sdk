import Foundation

/// A made-up museum whose guides are booked by the hour and paid for (`--visits`): free times, a time somebody else takes
/// first (`--taken`), and a payment that only pretends. The rules the real server keeps are tested there
/// (chrome-extension/packages/api/src/cmsPayments/bookAndPay.test.ts); this answers as it does.
enum VisitsFixture {
    private static let lock = NSLock()
    private static var taken = Set<String>()
    private static var booked: [[String: String]] = []
    private static var asking: [String: String] = [:]

    static var isOn: Bool { CommandLine.arguments.contains("--visits") }

    static func answer(_ request: URLRequest) -> (status: Int, body: Data)? {
        guard isOn, let path = request.url?.path else { return nil }
        let params = sent(request)
        return lock.withLock { reply(path, params) }.map { ($0, try! JSONSerialization.data(withJSONObject: $1)) }
    }

    private static func reply(_ path: String, _ params: [String: String]) -> (Int, [String: Any])? {
        func rows(_ rows: [[String: Any]]) -> (Int, [String: Any]) { (200, ["ok": true, "rows": rows]) }
        switch path {
        case "/v1/cms-definitions/museum/queries/tours/run":
            return rows([["id": 1, "name": "Highlights", "about": "30 minutes · £12", "price": 12], ["id": 2, "name": "Behind the scenes", "about": "An hour · £30", "price": 30]])
        case "/v1/cms-definitions/museum/queries/guides/run":
            return rows([["id": "iris", "name": "Iris"], ["id": "otto", "name": "Otto"]])
        case "/v1/cms-definitions/museum/queries/visits/run":
            return rows(booked)
        case "/v1/cms-definitions/museum/queries/free_times/run":
            return rows(free(from: params["from"], who: params["who"] ?? ""))
        case "/v1/cms-definitions/museum/mutations/book_tour/run":
            let slot = params["slot"] ?? ""
            if CommandLine.arguments.contains("--taken"), taken.isEmpty {
                taken.insert(String(slot.prefix(17)))
                return (409, ["ok": false, "error": "That time has just been taken. Choose another time."])
            }
            asking = params
            return (402, ["ok": false, "error": "This has to be paid for first.", "payment": [
                "id": "pay_museum", "token": "t", "amountMinor": 4200, "currency": "gbp", "words": "A tour for \(params["visitor"] ?? "")",
                "lines": [["label": "Behind the scenes", "quantity": 1, "amountMinor": 3000], ["label": "Guidebook", "quantity": 2, "amountMinor": 1200]],
                "expiresAt": "2099-01-01T00:00:00Z", "pretend": true]])
        case "/v1/cms-payments/pay_museum/pretend":
            taken.insert(String((asking["slot"] ?? "").prefix(17)))
            booked.append(["id": asking["slot"] ?? "", "what": "A tour for \(asking["visitor"] ?? "")", "when": label(asking["slot"] ?? "")])
            return (200, ["id": "pay_museum", "status": "done", "amountMinor": 4200, "currency": "gbp", "result": ["ok": true, "affectedRows": 1]])
        case "/v1/cms-payments/pay_museum/cancel":
            return (200, ["id": "pay_museum", "status": "cancelled", "amountMinor": 4200, "currency": "gbp", "message": "Nothing was charged."])
        case "/v1/cms-payments/pay_museum":
            return (200, ["id": "pay_museum", "status": "waiting", "amountMinor": 4200, "currency": "gbp"])
        default:
            return nil
        }
    }

    /// Weekdays at nine, half past, ten, two and five, for two weeks from the day asked for; Iris has mornings alone.
    private static func free(from: String?, who: String) -> [[String: Any]] {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let days = day("yyyy-MM-dd")
        let start = from.flatMap(days.date(from:)) ?? utc.startOfDay(for: Date().addingTimeInterval(86_400))
        return (0..<14).compactMap { utc.date(byAdding: .day, value: $0, to: start) }.filter { !utc.isDateInWeekend($0) }.flatMap { date in
            [("09:00", "10:00"), ("09:30", "10:30"), ("10:00", "11:00"), ("14:00", "15:00"), ("17:00", "18:00")].compactMap { time, until -> [String: Any]? in
                let id = "\(days.string(from: date))T\(time):00Z"
                guard !taken.contains(String(id.prefix(17))), who != "iris" || time < "12:00" else { return nil }
                return ["id": who.isEmpty ? "\(id)~*" : "\(id)~\(who)", "day": days.string(from: date), "time": time, "until": until,
                        "label": "\(day("EEE d MMM").string(from: date)), \(time)", "who_name": who == "iris" ? "Iris" : who == "otto" ? "Otto" : "", "left": 2, "places": 1]
            }
        }
    }

    private static func label(_ slot: String) -> String {
        guard let date = day("yyyy-MM-dd").date(from: String(slot.prefix(10))) else { return slot }
        return "\(day("EEE d MMM").string(from: date)), \(slot.dropFirst(11).prefix(5))"
    }

    private static func day(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f
    }

    /// A run's params as text. URLSession hands a protocol the body as a stream.
    private static func sent(_ request: URLRequest) -> [String: String] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
        }
        let params = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["params"] as? [String: Any] ?? [:]
        return params.compactMapValues { value in
            let plain = (value as? [String: Any])?["value"] ?? value
            return plain is NSNull ? nil : "\(plain)"
        }
    }
}
