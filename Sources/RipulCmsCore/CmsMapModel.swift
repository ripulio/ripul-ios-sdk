import Foundation

/// What a `map` block draws: the web's rules (`cmsMap.ts`), held to the same cases (`cmsMap.cases.json`).
/// chrome-extension/docs/architecture/cmsMap.md.
package struct CmsMapModel: Equatable {
    package typealias Row = [String: CmsJSON]

    package struct Point: Hashable {
        package let lat: Double, lng: Double

        package init(lat: Double, lng: Double) { self.lat = lat; self.lng = lng }

        /// A latitude and a longitude that are on the earth. 0, 0 is a place nobody filled in, so it is none.
        package init?(_ lat: CmsJSON?, _ lng: CmsJSON?) {
            guard let y = CmsMapModel.number(lat), let x = CmsMapModel.number(lng), abs(y) <= 90, abs(x) <= 180, y != 0 || x != 0 else { return nil }
            self.init(lat: y, lng: x)
        }
    }

    package struct TrailPoint: Equatable {
        package let point: Point
        /// Milliseconds since 1970, when the point says.
        package let at: Double?

        package init(point: Point, at: Double?) { self.point = point; self.at = at }
    }

    package enum End: String { case start, finish }

    package struct Pin: Equatable {
        package let point: Point
        /// The row (or written place) it is, by its position in them.
        package let row: Int
        package var title = "", subtitle = ""
        /// A symbol's name, and a palette role, a theme colour or a colour; blank = a plain pin in the brand's colour.
        package var icon = "", color = ""
        /// Its place in the rows, from 1, on a numbered map.
        package var number: Int?
        package var end: End?
        package var at: Double?
    }

    package struct Trail: Equatable {
        package let row: Int
        package let points: [TrailPoint]
        package let color: String
    }

    package var pins: [Pin] = []
    package var trails: [Trail] = []
    /// The pins joined in order (`line` without `points`), when there are two or more.
    package var joined: [Point] = []
    /// Rows with nowhere to draw them.
    package var missing = 0

    /// `rows` are the query's; with no query the places written on the block are drawn. `fill` reads a line's slots over a row.
    package init(_ props: Row, rows: [Row], fill: (String, Row) -> String) {
        let numbered = props["numbered"]?.boolValue == true
        let line = props["line"]?.objectValue
        let name = { (key: String) in Self.text(props[key]) }

        if name("querySlug").isEmpty {
            for (i, written) in (props["places"]?.arrayValue ?? []).enumerated() {
                let place = written.objectValue ?? [:]
                guard let point = Point(place["lat"], place["lng"]) else { missing += 1; continue }
                let own = { (key: String) in [Self.text(place[key]), name(key)].first { !$0.isEmpty } ?? "" }
                pins.append(Pin(point: point, row: i, title: Self.text(place["title"]), subtitle: Self.text(place["subtitle"]),
                                icon: own("icon"), color: own("color"), number: numbered ? i + 1 : nil))
            }
        } else {
            let column = name("place"), track = Self.text(line?["points"])
            for (i, row) in rows.enumerated() {
                let said = column.isEmpty ? nil : Self.place(row[column])
                let point = column.isEmpty ? Point(row[name("lat").isEmpty ? "lat" : name("lat")], row[name("lng").isEmpty ? "lng" : name("lng")]) : said?.point
                let address = said?.address ?? "", titled = !name("title").isEmpty
                var pin = Pin(point: point ?? Point(lat: 0, lng: 0), row: i)
                pin.title = titled ? fill(name("title"), row) : address
                pin.subtitle = !name("subtitle").isEmpty ? fill(name("subtitle"), row) : titled ? address : ""
                pin.icon = name("icon").isEmpty ? "" : fill(name("icon"), row).trimmingCharacters(in: .whitespaces)
                pin.color = Self.color(props, row: row, fill: fill)
                let points = track.isEmpty ? [] : Self.trail(row[track])
                if point != nil {
                    var numberedPin = pin
                    numberedPin.number = numbered ? i + 1 : nil
                    pins.append(numberedPin)
                }
                if let first = points.first, let last = points.last {
                    let own = Self.text(line?["color"])
                    trails.append(Trail(row: i, points: points, color: own.isEmpty ? pin.color : own))
                    if line?["ends"]?.boolValue != false {
                        pins.append(Pin(point: first.point, row: i, title: pin.title, subtitle: pin.subtitle, color: "success", end: .start, at: first.at))
                        if points.count > 1 {
                            pins.append(Pin(point: last.point, row: i, title: pin.title, subtitle: pin.subtitle, color: "error", end: .finish, at: last.at))
                        }
                    }
                }
                if point == nil, points.isEmpty { missing += 1 }
            }
        }
        if let line, Self.text(line["points"]).isEmpty, pins.count > 1 { joined = pins.map(\.point) }
    }

    /// Everything the map draws, to fit on it.
    package var points: [Point] { pins.map(\.point) + trails.flatMap { $0.points.map(\.point) } }

    // MARK: Reading values

    private static func text(_ value: CmsJSON?) -> String { (value?.displayString ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A number, or text that is nothing but one.
    private static func number(_ value: CmsJSON?) -> Double? {
        if let n = value?.doubleValue { return n.isFinite ? n : nil }
        guard let said = value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              said.range(of: #"^[+-]?(\d+\.?\d*|\.\d+)$"#, options: .regularExpression) != nil else { return nil }
        return Double(said)
    }

    /// Text that is JSON, read; anything else as it is.
    private static func parsed(_ value: CmsJSON?) -> CmsJSON? {
        guard let said = value?.stringValue, let first = said.first(where: { !$0.isWhitespace }), first == "{" || first == "[" else { return value }
        return try? JSONDecoder().decode(CmsJSON.self, from: Data(said.utf8)) // main-thread-ok: the block works its model out in a detached task
    }

    /// A place in one column: what a form's `location` input saves (or its JSON text), or "51.5, -0.12".
    package static func place(_ value: CmsJSON?) -> (point: Point, address: String)? {
        let value = parsed(value)
        if let place = value?.objectValue {
            return Point(place["lat"] ?? place["latitude"], place["lng"] ?? place["longitude"]).map { ($0, text(place["address"])) }
        }
        guard let pair = value?.stringValue?.components(separatedBy: ","), pair.count == 2 else { return nil }
        return Point(.string(pair[0]), .string(pair[1])).map { ($0, "") }
    }

    /// The points of a trail's column: a list, or its JSON text. One that is nowhere is left out.
    package static func trail(_ value: CmsJSON?) -> [TrailPoint] {
        (parsed(value)?.arrayValue ?? []).compactMap { item in
            guard let item = item.objectValue, let point = Point(item["lat"] ?? item["latitude"], item["lng"] ?? item["longitude"]) else { return nil }
            return TrailPoint(point: point, at: moment(item["timestamp"] ?? item["time"] ?? item["recorded_at"]))
        }
    }

    /// When a point was, in milliseconds: a date, or a number of seconds or milliseconds since 1970.
    private static func moment(_ value: CmsJSON?) -> Double? {
        if let n = number(value) { return n <= 0 ? nil : (n < 1e12 ? n * 1000 : n).rounded() }
        // A trail may have thousands of points, so the usual form is read without a formatter for each.
        if let said = value?.stringValue, let date = try? Date(said, strategy: .iso8601) { return (date.timeIntervalSince1970 * 1000).rounded() }
        guard let said = value?.stringValue, let date = CmsFormatValue.toDate(said, naiveUTC: false, localZone: .current) else { return nil }
        return (date.timeIntervalSince1970 * 1000).rounded()
    }

    /// `colorBy`'s colour for the row's value, else its `other`, else `color` read over the row.
    private static func color(_ props: Row, row: Row, fill: (String, Row) -> String) -> String {
        if let by = props["colorBy"]?.objectValue, !text(by["column"]).isEmpty {
            let value = text(row[text(by["column"])])
            let named = by["values"]?.objectValue?.first { $0.key.trimmingCharacters(in: .whitespaces) == value }.map { text($0.value) } ?? ""
            if let said = [named, text(by["other"])].first(where: { !$0.isEmpty }) { return said }
        }
        let own = text(props["color"])
        return own.isEmpty ? "" : fill(own, row).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Lengths and boxes

    /// Metres between two places, over the ground.
    package static func metres(_ a: Point, _ b: Point) -> Double {
        let rad = Double.pi / 180
        let h = pow(sin((b.lat - a.lat) * rad / 2), 2) + cos(a.lat * rad) * cos(b.lat * rad) * pow(sin((b.lng - a.lng) * rad / 2), 2)
        return 2 * 6_371_000 * asin(min(1, h.squareRoot()))
    }

    package static func metres(along points: [Point]) -> Double { zip(points, points.dropFirst()).reduce(0) { $0 + metres($1.0, $1.1) } }

    /// "850 m", "4.3 km".
    package static func distanceText(_ metres: Double) -> String {
        let m = metres.rounded()
        return m < 1000 ? "\(Int(m)) m" : String(format: "%.1f km", locale: Locale(identifier: "en_US_POSIX"), (m / 100).rounded() / 10)
    }

    /// "58 min", "1 h 5 min", from a trail's first moment to its last; blank when it has none.
    package static func timeText(_ points: [TrailPoint]) -> String {
        let times = points.compactMap(\.at)
        guard times.count > 1, let first = times.min(), let last = times.max() else { return "" }
        let minutes = Int(((last - first) / 60_000).rounded())
        return [minutes / 60 > 0 ? "\(minutes / 60) h" : "", minutes % 60 > 0 ? "\(minutes % 60) min" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// How far a trail goes and how long it took: "4.3 km · 58 min".
    package static func trailText(_ points: [TrailPoint]) -> String {
        [distanceText(metres(along: points.map(\.point))), timeText(points)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    package struct Box: Equatable { package let south: Double, west: Double, north: Double, east: Double }

    /// The smallest box round the places. Across the 180° line `east` is past 180, so the box never goes round the world.
    package static func box(_ points: [Point]) -> Box? {
        let lngs = Set(points.map(\.lng)).sorted()
        guard var west = lngs.first, var east = lngs.last, let south = points.map(\.lat).min(), let north = points.map(\.lat).max() else { return nil }
        var gap = west + 360 - east
        for (before, after) in zip(lngs, lngs.dropFirst()) where after - before > gap {
            gap = after - before
            west = after
            east = before + 360
        }
        return Box(south: south, west: west, north: north, east: east)
    }

    /// Whether coming nearer never parts these: they are one building, so they are offered as a list.
    package static func inOnePlace(_ points: [Point]) -> Bool {
        guard let box = box(points) else { return true }
        return metres(Point(lat: box.south, lng: box.west), Point(lat: box.north, lng: box.east)) < 12
    }

    /// Which row the query's selected one is: the row with its `id`, else the row whose every column it has.
    package static func selected(_ row: Row?, in rows: [Row]) -> Int? {
        guard let row else { return nil }
        let id = text(row["id"])
        if !id.isEmpty, rows.contains(where: { !text($0["id"]).isEmpty }) { return rows.firstIndex { text($0["id"]) == id } }
        return rows.firstIndex { !$0.isEmpty && $0.allSatisfy { key, value in value == (row[key] ?? .null) } }
    }
}
