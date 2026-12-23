#if os(iOS)
import SwiftUI
import XCTest
@testable import RipulAgent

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
