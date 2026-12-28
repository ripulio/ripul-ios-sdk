import RipulTestSupport
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulCmsCore

/// A headline number's change and goal, by the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsKpi.cases.json`.
final class CmsKpiFiguresTests: XCTestCase {
    private static let table = Result { try RepositoryFixtures.sharedTable("cmsKpi.cases.json", from: #filePath) }

    /// As the strip reads a value: numbers as they are written.
    private func shown(_ any: Any?) -> String {
        guard let any, !(any is NSNull) else { return "" }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return (try? JSONDecoder().decode(CmsJSON.self, from: data))?.displayString ?? ""
    }

    func testNumbers() throws {
        for pair in try Self.table.get()["numbers"] as! [[Any]] {
            XCTAssertEqual(CmsKpiFigures.number(shown(pair[0])), (pair[1] as? NSNumber)?.doubleValue, "\(pair[0])")
        }
    }

    func testChangesAndGoals() throws {
        let cases = try Self.table.get()["cases"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 25)
        for c in cases {
            let name = c["name"] as! String, figure = c["figure"] as! [String: Any]
            if c.keys.contains("change") {
                let got = CmsKpiFigures.change(value: shown(figure["value"]), written: shown(figure["change"]),
                                               previous: shown(figure["previous"]), rising: figure["rising"] as? String)
                let want = c["change"] as? [String: String]
                XCTAssertEqual(got?.text, want?["text"], name)
                XCTAssertEqual(got?.tone.rawValue, want?["tone"], name)
            }
            if c.keys.contains("goal") {
                let got = CmsKpiFigures.goal(value: shown(figure["value"]), goal: shown(figure["goal"]))
                let want = c["goal"] as? [String: Any]
                XCTAssertEqual(got?.percent, want?["percent"] as? Int, name)
                XCTAssertEqual(got?.fraction ?? -1, (want?["fraction"] as? NSNumber)?.doubleValue ?? -1, accuracy: 0.0001, name)
            }
        }
    }

    @MainActor
    func testWordsReadFromTheStripsOwnQuery() throws {
        for c in try Self.table.get()["slots"] as! [[Any]] {
            let row = (c[1] as! [String: Any]).compactMapValues { value -> CmsJSON? in
                let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
                return try? JSONDecoder().decode(CmsJSON.self, from: data)
            }
            XCTAssertEqual(CmsKpiStripBlockView.fillWords(c[0] as! String, row: row), c[2] as? String, "\(c[0]) over \(c[1])")
        }
        XCTAssertEqual(CmsKpiStripBlockView.fillWords("{takings}", row: nil), "")
    }

    func testAFigureInAChat() throws {
        let source = #"{"type":"kpiStrip","items":[{"label":"Orders","value":120,"previous":100,"goal":200,"goalLabel":"of the target"},{"label":"Late","value":4,"change":"+3","rising":"bad"},{"label":"Stay","value":"3 nights"}]}"#
        guard case .ok(.kpiStrip(let strip)) = CmsChatBlocks.parse(source) else { return XCTFail("not read") }
        XCTAssertEqual(strip.items.map { $0.changeShown?.text }, ["+20%", "+3", nil])
        XCTAssertEqual(strip.items.map { $0.changeShown?.tone }, [.good, .bad, nil])
        XCTAssertEqual(strip.items[0].goalShown?.label, "of the target")
        XCTAssertEqual(strip.items[0].goalShown?.share.percent, 60)
    }
}
