import RipulTestSupport
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// Choosing a free time, by the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsTimesChoice.cases.json`.
final class CmsTimesTests: XCTestCase {
    private static let table = Result { try RepositoryFixtures.sharedTable("cmsTimesChoice.cases.json", from: #filePath) }
    private func cases(_ name: String) throws -> [[String: Any]] { try XCTUnwrap(try Self.table.get()[name] as? [[String: Any]]) }

    private func json(_ any: Any?) -> CmsJSON {
        guard let any, !(any is NSNull), let data = try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed]) else { return .null }
        return (try? JSONDecoder().decode(CmsJSON.self, from: data)) ?? .null
    }

    func testWhatItAsksWith() throws {
        for c in try cases("params") {
            let needed = c["required"] as! [String]
            let got = CmsTimes.params(c["templates"] as? [String: String], values: (c["values"] as! [String: Any]).mapValues(json), required: needed.contains)
            let want: CmsFormSteps.OptionsParams = (c["waitingOn"] as? [String]).map { .waiting($0) } ?? .ready((c["params"] as! [String: Any]).mapValues(json))
            XCTAssertEqual(got, want, c["name"] as! String)
        }
    }

    func testDays() throws {
        for c in try cases("days") {
            let rows = (c["rows"] as! [String]).map { CmsTimes.Free(id: $0, day: $0) }
            let got = CmsTimes.days(rows, from: c["first"] as! String, count: c["count"] as! Int)
            XCTAssertEqual(got.map { "\($0.weekday) \($0.date) \($0.month) \($0.free ? "free" : "-")" }, c["expect"] as! [String], c["name"] as! String)
        }
    }

    func testPartsOfADay() throws {
        for c in try cases("parts") {
            let rows = (c["rows"] as! [[String]]).map { CmsTimes.Free(id: $0[0] + $0[1], day: $0[0], time: $0[1]) }
            let got = CmsTimes.parts(rows, on: c["day"] as! String)
            let want = c["expect"] as! [[Any]]
            XCTAssertEqual(got.map(\.part.rawValue), want.map { $0[0] as! String }, c["name"] as! String)
            XCTAssertEqual(got.map { $0.rows.map(\.time) }, want.map { $0[1] as! [String] }, c["name"] as! String)
        }
    }

    func testWhereItOpens() throws {
        for c in try cases("first") {
            let rows = (c["rows"] as! [[String]]).map { CmsTimes.Free(id: $0[0], day: $0[1]) }, chosen = c["chosen"] as! String, from = c["from"] as! String
            XCTAssertEqual(CmsTimes.first(rows, chosen: chosen, from: from), c["day"] as! String, c["name"] as! String)
            XCTAssertEqual(CmsTimes.weekStart(rows, chosen: chosen, today: from), c["week"] as! String, c["name"] as! String)
        }
    }

    func testWhenOneHasGone() throws {
        for c in try cases("gone") {
            let rows = (c["rows"] as! [String]).map { CmsTimes.Free(id: $0, day: "") }, chosen = c["chosen"] as! String
            let asked = c["asked"] as! [String], today = c["today"] as! String, name = c["name"] as! String
            XCTAssertEqual(CmsTimes.from(chosen, asked: asked, today: today), c["from"] as? String, name)
            XCTAssertEqual(CmsTimes.gone(rows, chosen: chosen, own: c["own"] as! String, asked: asked, today: today), c["gone"] as! Bool, name)
        }
    }

    func testWords() throws {
        for c in try cases("words") {
            var row = (c["row"] as! [String: Any]).mapValues(json)
            for (name, blank) in ["id": "x", "day": "2026-12-29", "time": "09:00"] { row[name] = .string(blank) }
            let free = try XCTUnwrap(CmsTimes.Free(row))
            XCTAssertEqual(free.words, c["says"] as! String)
            XCTAssertEqual(free.nearlyFull, c["left"] as! String)
        }
    }

    func testDaysOfItsOwn() {
        XCTAssertEqual(CmsTimes.adding(3, to: "2026-12-30"), "2027-01-02")
        XCTAssertEqual(CmsTimes.between("2026-12-30", "2027-01-02"), 3)
        XCTAssertEqual(CmsTimes.spoken("2026-12-29"), "Tuesday 29 December")
        XCTAssertEqual(CmsTimes.short("2027-01-06"), "Wed 6 Jan")
        XCTAssertNil(CmsTimes.Free(["id": .string("x")]))
    }
}
