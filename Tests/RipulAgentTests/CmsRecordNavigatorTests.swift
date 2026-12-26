import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// `startColumn`: which record it opens on, held to the web's rule (useRecordCursor.test.ts).
final class CmsRecordNavigatorStartTests: XCTestCase {
    private func opens(on column: String, _ rows: [[String: CmsJSON]]) -> CmsJSON? {
        CmsRecordNavigatorBlockView.startRow(rows, column: column)?["id"]
    }

    func testItOpensOnTheFirstRecordWhoseColumnIsTrue() {
        let rows: [[String: CmsJSON]] = [["id": .number(1), "now": .bool(false)], ["id": .number(2), "now": .bool(true)], ["id": .number(3), "now": .string("t")]]
        XCTAssertEqual([opens(on: "", rows), opens(on: "now", rows), opens(on: "now", [rows[0], rows[2]])], [.number(1), .number(2), .number(3)])
        XCTAssertEqual([opens(on: "now", [rows[0], ["id": .number(4), "now": .null]]), opens(on: "later", rows)], [.number(1), .number(1)], "none does, or it isn't there")
        XCTAssertNil(opens(on: "now", []))
    }
}

#if os(iOS)

final class CmsRecordNavigatorTests: XCTestCase {
    @MainActor
    private func measure(_ presentation: String, width: CGFloat, type: DynamicTypeSize = .large,
                         edgesAndCount: Bool = true) throws -> CGSize {
        let json = #"{"id":"nav","type":"recordNavigator","props":{"label":"Current location","querySlug":"host:places","labelColumn":"name"}}"#
        var block = try JSONDecoder().decode(CmsBlock.self, from: Data(json.utf8))
        block.props["presentation"] = .string(presentation)
        block.props["showEdges"] = .bool(edgesAndCount)
        block.props["showCount"] = .bool(edgesAndCount)
        var config = CmsClientConfig(getToken: { nil })
        config.baseUrl = "https://preview.invalid"
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: config))
        let places: [[String: CmsJSON]] = [["id": .number(1), "name": .string("North")],
                                           ["id": .number(2), "name": .string("South")]]
        runtime.applyHostData(["host:places": places])
        runtime.seedInitialSelections(["host:places": [places[1]]])
        let root = CmsRecordNavigatorBlockView(block: block)
            .environmentObject(runtime)
            .environment(\.dynamicTypeSize, type)
        let host = UIHostingController(rootView: root)
        host.view.frame = CGRect(x: 0, y: 0, width: width, height: 700)
        host.view.layoutIfNeeded()
        let size = host.sizeThatFits(in: host.view.bounds.size)
        XCTAssertEqual(runtime.selectedRow("host:places"), places[1])
        XCTAssertLessThanOrEqual(size.width, width + 1)
        return size
    }

    @MainActor
    func testWideToolbarKeepsOneRowAndRoomForButtonTargets() throws {
        for mode in ["stepper", "dropdown", "both"] {
            let size = try measure(mode, width: 700)
            XCTAssertGreaterThanOrEqual(size.height, 44, mode)
            XCTAssertLessThan(size.height, 88, mode)
        }
    }

    @MainActor
    func testMenuAndSteppersReflowInANarrowColumnAndAtLargeText() throws {
        let wide = try measure("both", width: 700)
        let narrow = try measure("both", width: 210)
        XCTAssertGreaterThanOrEqual(narrow.height, 88)
        XCTAssertGreaterThan(narrow.height, wide.height)
        let scaled = try measure("both", width: 270, type: .accessibility2, edgesAndCount: false)
        XCTAssertGreaterThanOrEqual(scaled.height, 88)
    }
}
#endif
