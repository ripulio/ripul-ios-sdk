import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Hours kept to use again put in a list of hours (`cmsSavedRanges.cases.json`), and a time whose day says nothing
/// (`cmsTimeOnly.cases.json`): both tables are the web's too.
final class CmsSavedRangesTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func json(_ any: Any?) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any ?? NSNull(), options: .fragmentsAllowed))
    }

    func testARowFromACopy() throws {
        let table = try RepositoryFixtures.sharedTable("cmsSavedRanges.cases.json", from: #filePath)
        for c in table["rows"] as! [[String: Any]] {
            let name = c["name"] as! String
            var saved = c["saved"] as? [String: Any] ?? [:]
            saved["querySlug"] = "q"
            let spec = try JSONDecoder().decode(CmsTimeRanges.self, from: JSONSerialization.data(withJSONObject:
                ["daysTitle": "", "durationLabel": "", "durations": table["durations"]!, "saved": saved]))
            let row = spec.row(from: try json(c["copy"]).objectValue!, calendar: utc)
            XCTAssertEqual(row.map(CmsJSON.object) ?? .null, try json(c["expect"]), name)
        }
    }

    func testWhereItGoes() throws {
        let table = try RepositoryFixtures.sharedTable("cmsSavedRanges.cases.json", from: #filePath)
        let row: [String: CmsJSON] = ["start": .string("09:00"), "end": .string("17:00")]
        for c in table["adding"] as! [[String: Any]] {
            let rows = try json(c["rows"]).arrayValue!.compactMap(\.objectValue)
            XCTAssertEqual(CmsJSON.array(CmsTimeRanges.adding(row, to: rows).map(CmsJSON.object)), try json(c["expect"]), c["name"] as! String)
        }
    }

    func testATimeAlone() throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let data = try Data(contentsOf: RepositoryFixtures.sharedTypes("cmsTimeOnly.cases.json", from: #filePath))
        for c in try JSONSerialization.jsonObject(with: data) as! [[String: String]] {
            func date(_ key: String) -> Date? { c[key].map { format.date(from: $0)! } }
            let picked = format.date(from: "1999-05-05T" + c["clock"]!)!, now = format.date(from: c["today"]! + "T12:00")!
            let moment = CmsTimeOnly.moment(picked, current: date("current"), after: date("after"), now: now, calendar: utc)
            XCTAssertEqual(format.string(from: moment), c["expect"], c["name"]!)
        }
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(#"{"name":"starts_at","type":"timestamp","timeOnly":true}"#.utf8))
        XCTAssertTrue(input.asksTimeOnly)
        XCTAssertEqual(CmsActionForm.control(for: input), .dateTime, "it is sent as a moment")
        XCTAssertFalse(CmsActionInputDef(name: "day", type: "date").asksTimeOnly)
    }
}
