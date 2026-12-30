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
            XCTAssertEqual(D.dayNames(["nameColumn": .string("who"), "namesPerDay": json(pair[0]) ?? .null])?.lines, pair[1] as? Int, "\(pair[0])")
        }
    }

    func testNamesOnTheDays() throws {
        for c in try Self.table.get()["cases"] as! [[String: Any]] {
            let name = c["name"] as! String, props = c["props"] as! [String: Any]
            let config = D.dayNames(props.compactMapValues { json($0) })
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

    /// Every other text of a calendar that a row says takes words with several of its values, over the one column of older apps.
    func testWordsWithARowsValuesAmongThem() throws {
        let row: [String: CmsJSON] = ["id": .string("7"), "job": .string("Tesco"), "role": .string("Accountant"), "pay": .number(20), "pays": .string("yes")]
        let label: [String: CmsJSON] = ["labelColumn": .string("job"), "labelTemplate": .string("{job} – {role}")]
        let chosen = D.headerSelection(label.merging(["querySlug": .string("jobs"), "manyLabel": .string("{count} jobs")]) { $1 }, rows: [row, ["id": .string("8")]], selection: "7")
        XCTAssertEqual(chosen?.label, "Tesco – Accountant")
        let markers = D.markers(.object(label.merging(["keyColumn": .string("id")]) { $1 }))
        let ring = D.dayRing(.object(label.merging(["column": .string("pays"), "values": .array([.object(["value": .string("yes"), "color": .string("#0A7D4F")])])]) { $1 }))
        let day = D.decorate(rows: [row.merging(["on": .string("2026-12-24")]) { $1 }], dateColumn: "on", fill: nil, markers: markers, ring: ring)["2026-12-24"]
        XCTAssertEqual(day?.markers.first?.label, "Tesco – Accountant")
        XCTAssertEqual(day?.ring?.labels, ["Tesco – Accountant"])
        let tiles = CmsCalendarDayDetails.Tiles(["titleColumn": .string("job"), "titleTemplate": .string("{job}, {role}"), "iconColumn": .string("icon"), "accessibilityLabelTemplate": .string("{job} pays {pay|£#,##0}")])
        XCTAssertEqual(tiles.map { CmsRowWords.says($0.titleColumn, row) }, "Tesco, Accountant")
        XCTAssertEqual(tiles?.accessibilityLabel(for: row, label: "a", title: "b", detail: "c"), "Tesco pays £20")
        let choice = CmsDayChoice(["input": .string("pick"), "subtitleColumn": .string("role"), "subtitleTemplate": .string("{role} at {job}"), "trailingColumn": .string("pay"), "trailingFormat": .string("£#,##0.00")], summary: nil)
        let option = CmsFormChoice(value: "7", label: "Tesco", row: row)
        XCTAssertEqual(choice?.subtitle(option), "Accountant at Tesco")
        XCTAssertEqual(choice?.trailing(option), "£20.00", "one column, written its own way, as before")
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
