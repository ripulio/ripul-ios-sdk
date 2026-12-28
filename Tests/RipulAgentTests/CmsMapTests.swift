import RipulTestSupport
import XCTest
@testable import RipulCmsUI
import RipulCmsCore

/// What the map block draws, by the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsMap.cases.json`.
final class CmsMapTests: XCTestCase {
    private typealias Case = [String: CmsJSON]
    private static let table = Result { try JSONDecoder().decode(Case.self, from: JSONSerialization.data(withJSONObject: RepositoryFixtures.sharedTable("cmsMap.cases.json", from: #filePath))) }

    private func cases(_ name: String, atLeast count: Int) throws -> [Case] {
        let found = try Self.table.get()[name]?.arrayValue?.compactMap(\.objectValue) ?? []
        XCTAssertGreaterThanOrEqual(found.count, count, name)
        return found
    }

    private func numbers(_ value: CmsJSON?) -> [Double]? { value?.arrayValue?.compactMap(\.doubleValue) }
    private func points(_ value: CmsJSON?) -> [CmsMapModel.Point] { (value?.arrayValue ?? []).compactMap { numbers($0).map { .init(lat: $0[0], lng: $0[1]) } } }
    private func pair(_ p: CmsMapModel.Point) -> [Double] { [p.lat, p.lng] }

    func testPointsAndPlaces() throws {
        for c in try cases("points", atLeast: 9) {
            XCTAssertEqual(CmsMapModel.Point(c["lat"], c["lng"]).map(pair), numbers(c["is"]), c["name"]!.displayString)
        }
        for c in try cases("places", atLeast: 8) {
            let got = CmsMapModel.place(c["value"])
            XCTAssertEqual(got.map { pair($0.point) }, numbers(c["is"]), c["name"]!.displayString)
            XCTAssertEqual(got?.address, c["is"]?.arrayValue?.last?.stringValue, c["name"]!.displayString)
        }
    }

    /// The real filler, so the iPhone's lines are what is tested.
    func testModels() throws {
        for c in try cases("models", atLeast: 13) {
            let name = c["name"]!.displayString
            let model = CmsMapModel(c["props"]!.objectValue!, rows: c["rows"]!.arrayValue!.compactMap(\.objectValue)) { CmsMapWords.fill($0, $1) }
            let want = c["pins"]!.arrayValue!.compactMap(\.objectValue)
            XCTAssertEqual(model.pins.count, want.count, name)
            for (pin, want) in zip(model.pins, want) {
                XCTAssertEqual(pin.row, want["row"]?.doubleValue.map(Int.init), name)
                if let lat = want["lat"]?.doubleValue { XCTAssertEqual(pin.point.lat, lat, name) }
                if let lng = want["lng"]?.doubleValue { XCTAssertEqual(pin.point.lng, lng, name) }
                for (key, got) in ["title": pin.title, "subtitle": pin.subtitle, "icon": pin.icon, "color": pin.color] {
                    if let said = want[key]?.stringValue { XCTAssertEqual(got, said, "\(name): \(key)") }
                }
                XCTAssertEqual(pin.number, want["number"]?.doubleValue.map(Int.init), name)
                XCTAssertEqual(pin.end?.rawValue, want["end"]?.stringValue, name)
                XCTAssertEqual(pin.at, want["at"]?.doubleValue, name)
            }
            let trails = (c["trails"]?.arrayValue ?? []).compactMap(\.objectValue)
            XCTAssertEqual(model.trails.map { $0.points.map(\.point) }, trails.map { points($0["points"]) }, name)
            XCTAssertEqual(model.trails.map(\.color), trails.map { $0["color"]!.displayString }, name)
            XCTAssertEqual(model.joined, points(c["joined"]), name)
            XCTAssertEqual(model.missing, c["missing"]?.doubleValue.map(Int.init) ?? 0, name)
        }
    }

    func testLengthsTimesAndBoxes() throws {
        for c in try cases("metres", atLeast: 4) {
            let far = CmsMapModel.metres(along: points(c["points"]))
            XCTAssertEqual(far.rounded(), c["is"]?.doubleValue)
            XCTAssertEqual(CmsMapModel.distanceText(far), c["text"]?.stringValue)
        }
        for c in try cases("times", atLeast: 6) {
            let trail = numbers(c["minutes"])!.map { CmsMapModel.TrailPoint(point: .init(lat: 1, lng: 1), at: 1_796_115_600_000 + $0 * 60_000) }
            XCTAssertEqual(CmsMapModel.timeText(trail), c["is"]?.stringValue)
        }
        for c in try cases("bounds", atLeast: 4) {
            XCTAssertEqual(CmsMapModel.box(points(c["points"])).map { [$0.south, $0.west, $0.north, $0.east] }, numbers(c["is"]), c["name"]!.displayString)
        }
    }

    func testThePickedRow() throws {
        for c in try cases("selected", atLeast: 5) {
            let rows = c["rows"]!.arrayValue!.compactMap(\.objectValue)
            XCTAssertEqual(CmsMapModel.selected(c["row"]?.objectValue, in: rows) ?? -1, c["is"]?.doubleValue.map(Int.init), c["name"]!.displayString)
        }
    }
}
