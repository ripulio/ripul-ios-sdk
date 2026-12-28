import Foundation

/// A place as a form's answer (`type: "location"`): the web's `cmsPlaceAnswer.ts`, held to `cmsPlaceAnswer.cases.json`.
struct CmsPlaceAnswer: Equatable, Sendable {
    var address = ""
    var lat: Double?
    var lng: Double?
    var radiusMeters: Int?

    var point: (lat: Double, lng: Double)? { if let lat, let lng { return (lat, lng) } else { return nil } }

    init(address: String = "", lat: Double? = nil, lng: Double? = nil, radiusMeters: Int? = nil) {
        (self.address, self.lat, self.lng, self.radiusMeters) = (address, lat, lng, radiusMeters)
    }

    /// What a saved value holds: its own shape, one with `latitude`, `longitude` and `label`, "51.5, -0.12", or an address in words.
    init(_ raw: CmsJSON?) {
        self.init()
        switch raw {
        case .object(let at)?:
            func number(_ names: String...) -> Double? {
                for name in names { if case .number(let n)? = at[name], n.isFinite { return n } }
                return nil
            }
            address = at.string("address") ?? at.string("label") ?? ""
            (lat, lng) = (number("lat", "latitude"), number("lng", "longitude"))
            radiusMeters = number("radiusMeters").flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        case .string(let text)?:
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if words.hasPrefix("{"), let object = Self.object(words) { self.init(.object(object)); return }
            address = words
            guard words.range(of: #"^-?\d+(\.\d+)?\s*,\s*-?\d+(\.\d+)?$"#, options: .regularExpression) != nil else { return }
            let pair = words.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if pair.count == 2, abs(pair[0]) <= 90, abs(pair[1]) <= 180 { (lat, lng) = (pair[0], pair[1]) }
        default: break
        }
    }

    private static func object(_ text: String) -> [String: CmsJSON]? {
        (try? JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)))?.objectValue // main-thread-ok: one address
    }

    /// What is saved: the point to a tenth of a metre, both of its numbers or neither. Blank with no address and no point.
    var saved: String {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty || point != nil else { return "" }
        let encoder = JSONEncoder() // main-thread-ok: one address
        encoder.outputFormatting = .withoutEscapingSlashes
        var fields = ["\"address\":" + ((try? encoder.encode(address)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\"")] // main-thread-ok: one address
        if let point { fields.append("\"lat\":\(Self.degrees(point.lat)),\"lng\":\(Self.degrees(point.lng))") }
        if let radiusMeters, radiusMeters > 0 { fields.append("\"radiusMeters\":\(radiusMeters)") }
        return "{" + fields.joined(separator: ",") + "}"
    }

    /// To six places, with no noughts at its end.
    static func degrees(_ value: Double) -> String {
        var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// What is wrong with a saved place, or nil: a point off the map, or an object that isn't one. Words alone are a place.
    static func refusal(_ text: String, label: String) -> String? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.hasPrefix("{") else { return nil }
        guard let at = object(words) else { return "\(label) must be valid location JSON." }
        if at["lat"] == nil, at["lng"] == nil { return nil }
        func off(_ name: String, _ most: Double) -> Bool {
            switch at[name] {
            case .number(let n)?: return !n.isFinite || abs(n) > most
            case .string(let text)?: return Double(text).map { !$0.isFinite || abs($0) > most } ?? true
            default: return true
            }
        }
        return off("lat", 90) || off("lng", 180) ? "\(label) coordinates must have valid latitude (-90..90) and longitude (-180..180)." : nil
    }

    /// Where Maps opens on it.
    var mapsURL: URL? {
        let words = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty || point != nil else { return nil }
        var parts = URLComponents(string: "https://maps.apple.com/")
        let at = point.map { Self.degrees($0.lat) + "," + Self.degrees($0.lng) }
        parts?.queryItems = [URLQueryItem(name: "q", value: words.isEmpty ? at : words)] + (at.map { [URLQueryItem(name: "ll", value: $0)] } ?? [])
        return parts?.url
    }
}

/// A rating as a form's answer (`type: "rating"`): the web's `cmsRating.ts`, held to `cmsRating.cases.json`.
struct CmsRating: Codable, Equatable {
    var max: Double?
    var icon: String?
    var labels: [String]?
    var allowClear: Bool?

    static func steps(_ max: Double?) -> Int { Int(Swift.min(10, Swift.max(2, (max ?? 5).rounded()))) }
    var steps: Int { Self.steps(max) }

    static func answer(_ text: String, steps: Int) -> Int? {
        guard let n = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), n.rounded() == n, n >= 1, n <= Double(steps) else { return nil }
        return Int(n)
    }

    /// The words beside the steps: the step's own where it has some, else "3 / 5". Nil with none chosen.
    static func words(_ chosen: Int, steps: Int, labels: [String]) -> String? {
        guard chosen > 0 else { return nil }
        return labels.indices.contains(chosen - 1) && !labels[chosen - 1].isEmpty ? labels[chosen - 1] : "\(chosen) / \(steps)"
    }
}
