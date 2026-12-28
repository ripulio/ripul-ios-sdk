import RipulTestSupport
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

/// The names a calendar writes on its days, by the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsCalendarNames.cases.json`.
final class CmsCalendarNamesTests: XCTestCase {
    typealias D = CmsCalendarDecorations
    private static let table = Result { try RepositoryFixtures.sharedTable("cmsCalendarNames.cases.json", from: #filePath) }

    private func json(_ any: Any?) -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(CmsJSON.self, from: data)
    }

    func testLinesADay() throws {
        for pair in try Self.table.get()["lines"] as! [[Any]] {
            XCTAssertEqual(D.dayNames(column: .string("who"), colorColumn: nil, perDay: json(pair[0]))?.lines, pair[1] as? Int, "\(pair[0])")
        }
    }

    func testNamesOnTheDays() throws {
        for c in try Self.table.get()["cases"] as! [[String: Any]] {
            let name = c["name"] as! String, props = c["props"] as! [String: Any]
            let config = D.dayNames(column: json(props["nameColumn"]), colorColumn: json(props["nameColorColumn"]), perDay: json(props["namesPerDay"]))
            let rows = (c["rows"] as! [[String: Any]]).map { $0.compactMapValues { json($0) } }
            let days = D.decorate(rows: rows, dateColumn: "on", fill: nil, markers: nil, names: config)
            let want = c["days"] as! [String: [String: Any]]
            XCTAssertEqual(Set(days.keys), Set(want.keys), name)
            for (day, expected) in want {
                let names = (expected["names"] as! [[Any]]).map { D.DayName(text: $0[0] as! String, color: $0[1] as? String) }
                XCTAssertEqual(days[day]?.names, names, "\(name): \(day)")
                XCTAssertEqual(days[day]?.moreNames, expected["more"] as? Int, "\(name): \(day)")
            }
        }
    }

    func testWhatVoiceOverSays() {
        XCTAssertEqual(D.Day(markers: [], overflow: 0, names: [.init(text: "Smith"), .init(text: "Jones")], moreNames: 2).spokenNames, ["Smith", "Jones", "2 more"])
        XCTAssertEqual(D.Day(markers: [], overflow: 0).spokenNames, [])
    }

    /// Tabs that show pages stay in the page: pinned above the scroll view, a page under them couldn't scroll.
    func testTabsWithPagesAreNotPinned() {
        func tabs(_ tab: [String: CmsJSON]) -> CmsBlock {
            CmsBlock(id: "t", type: "pageTabs", props: ["pinned": .bool(true), "tabs": .array([.object(tab)])])
        }
        XCTAssertTrue(CmsLevers.isPinnedPageTabs(tabs(["label": .string("Notes"), "blocks": .string("notes")])))
        XCTAssertFalse(CmsLevers.isPinnedPageTabs(tabs(["label": .string("Vet"), "page": .string("vet")])))
    }
}
