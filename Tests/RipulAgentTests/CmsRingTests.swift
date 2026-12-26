import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore

/// The `ring` node, resolved as the web's (`cmsPrimitives.test.ts`, "resolves and validates ring, …") and drawn within
/// the width it is given.
final class CmsRingTests: XCTestCase {
    private func ring(_ node: [String: Any], row: [String: CmsJSON]? = nil) throws -> CmsPrimitive? {
        var tree = node
        tree["kind"] = "ring"
        let json = try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: tree))
        return CmsPrimitives.resolve(json, row: row).root
    }

    func testItIsResolvedAsOnTheWeb() throws {
        let got = try XCTUnwrap(ring(["valueColumn": "earned", "maxColumn": "target", "size": 160, "thickness": 14, "startAngle": 150,
                                      "sweepAngle": 240, "children": [["kind": "text", "text": "{earned}", "style": "title2"]]],
                                     row: ["earned": .number(75), "target": .number(100)]))
        XCTAssertEqual(got.meterFraction, 0.75)
        XCTAssertEqual(got.size, 160)
        XCTAssertEqual(got.width, .points(160))
        XCTAssertEqual(got.height, .points(160))
        XCTAssertEqual(got.ring, .init(thickness: 14, startAngle: 150, sweepAngle: 240, roundEnds: true))
        XCTAssertEqual(got.children?.first?.text, "75")
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.ring"))
    }

    func testWhatIsLeftOutHasTheWebsDefaults() throws {
        let got = try XCTUnwrap(ring(["value": 30]))
        XCTAssertEqual(got.meterFraction, 0.3)
        XCTAssertEqual(got.size, 120)
        XCTAssertEqual(got.ring, .init(thickness: 10, startAngle: -90, sweepAngle: 360, roundEnds: true))
        XCTAssertEqual(got.color, .role(.primary))
        XCTAssertEqual(got.trackColor, .role(.surfaceMuted))
        XCTAssertNil(got.children)
    }

    func testItsLimitsAreTheWebs() throws {
        let big = try XCTUnwrap(ring(["value": 240, "max": 200, "size": 9000, "thickness": 900, "sweepAngle": 720, "lineCap": "butt"]))
        XCTAssertEqual(big.meterFraction, 1)
        XCTAssertEqual(big.size, 480)
        XCTAssertEqual(big.ring, .init(thickness: 240, startAngle: -90, sweepAngle: 360, roundEnds: false))
        let small = try XCTUnwrap(ring(["value": -5, "size": 10, "thickness": 1, "sweepAngle": 5]))
        XCTAssertEqual(small.meterFraction, 0)
        XCTAssertEqual(small.size, 120)
        XCTAssertEqual(small.ring, .init(thickness: 10, startAngle: -90, sweepAngle: 30, roundEnds: true))
        // `maxColumn` comes before `max`, and a number written as text counts.
        XCTAssertEqual(try ring(["valueColumn": "day", "maxColumn": "days", "max": 7], row: ["day": .number(3), "days": .string("12")])?.meterFraction, 0.25)
    }

    /// With no number there is no ring, rather than an empty one.
    func testNothingToShowDrawsNothing() throws {
        XCTAssertNil(try ring([:]))
        XCTAssertNil(try ring(["valueColumn": "missing"], row: ["day": .number(3)]))
        XCTAssertNil(try ring(["valueColumn": "missing", "value": 40], row: ["day": .number(3)]))
    }

    func testWhatStandsInTheMiddleIsClearOfTheBand() {
        XCTAssertEqual(CmsRingLayout.room(inside: 220, thickness: 14), 182)
        XCTAssertEqual(CmsRingLayout.room(inside: 30, thickness: 14), 24)
    }

    #if os(macOS)
    @MainActor
    func testItStaysSquareAndInsideTheWidthItIsGiven() {
        func drawn(_ side: CGFloat, in width: CGFloat, words: Bool = true) -> CGSize {
            let view = CmsRingView(ring: .init(thickness: 14, startAngle: -90, sweepAngle: 360, roundEnds: true), side: side, fraction: 0.4,
                                   tint: .primary, track: .secondary, hasMiddle: words) { Text("£84.20") }
            return NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2_000))
        }
        XCTAssertEqual(drawn(220, in: 340), CGSize(width: 220, height: 220))
        XCTAssertEqual(drawn(400, in: 300), CGSize(width: 300, height: 300))
        XCTAssertEqual(drawn(120, in: 340, words: false), CGSize(width: 120, height: 120))
    }
    #endif
}
