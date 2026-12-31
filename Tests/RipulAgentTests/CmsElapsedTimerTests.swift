import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// The elapsed timer against the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsElapsedTimer.cases.json`.
final class CmsElapsedTimerTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsElapsedTimer.cases.json", from: #filePath)
    }

    private func json(_ any: Any?) -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(CmsJSON.self, from: data)
    }

    func testState() throws {
        let cases = try Self.table.get()["state"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as! String
            let timer = CmsElapsedTimer(json(c["props"])?.objectValue ?? [:])
            let now = Date(timeIntervalSince1970: (c["now"] as! Double) / 1000)
            let got = timer.state(row: json(c["row"])?.objectValue, now: now)
            let expect = c["expect"] as! [String: Any]
            if let v = expect["mode"] as? String { XCTAssertEqual(got.mode.rawValue, v, name) }
            if let v = expect["seconds"] as? Int { XCTAssertEqual(got.seconds, v, name) }
            if let v = expect["label"] as? String { XCTAssertEqual(got.label, v, name) }
            if let v = expect["main"] as? String { XCTAssertEqual(got.main, v, name) }
            if let v = expect["sub"] as? String { XCTAssertEqual(got.sub, v, name) }
        }
    }

    /// Its figures are in the font its colour's name asks for, and `book` is that font's own Book where it has one.
    @MainActor
    func testItsFiguresTakeTheFontOfTheirColoursName() throws {
        let theme = CmsPortalTheme(config: try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data("""
        { "typography": { "fontFamily": "Avenir Next, sans-serif" }, "fonts": { "clock": "Avenir" },
          "semantic": { "clockFigures": { "light": "#FFFFFF", "dark": "#FFFFFF", "font": "clock" } } }
        """.utf8)))
        let clock = try XCTUnwrap(theme.face(of: theme.ownLettering["color.clockFigures"]))
        XCTAssertEqual(clock.family, "Avenir")
        XCTAssertEqual(clock.book, "Avenir-Book")
        XCTAssertNil(theme.face(of: theme.ownLettering["color.primary"]), "a colour that names no font leaves them in the site's own")
        XCTAssertNil(theme.bodyFace?.book, "Avenir Next has no Book: its light stands in")
        XCTAssertEqual(CmsElapsedTimerBlockView.drop(under: 96), 12, "the seconds are close under large figures")
    }

    /// A countdown needs only the time it ends at.
    func testItTicksWithATimeToCountFromOrDownTo() {
        func ticks(_ props: [String: String]) -> Bool { CmsElapsedTimer(props.mapValues(CmsJSON.string)).ticks }
        XCTAssertTrue(ticks(["direction": "down", "end": "ends_at"]))
        XCTAssertTrue(ticks(["direction": "down", "start": "ends_at"]))
        XCTAssertTrue(ticks(["start": "began"]))
        XCTAssertFalse(ticks(["end": "ends_at"]), "counting up from nothing")
    }
}
