import XCTest
@testable import RipulAgentCore

/// The shape a simulator's viewer starts in, and whether its video followed a fold.
@MainActor
final class SimulatorShapesTests: XCTestCase {
    private let udid = "84D91359-DC4E-406B-AB39-345008812C16"
    private let cover = SimulatorShapes.Shape(screen: CGSize(width: 466, height: 678), chrome: .init(
        topLeftRadius: 8, topRightRadius: 60, bottomRightRadius: 60, bottomLeftRadius: 8, hingeEdge: "left",
        cutoutKind: "cornerHole", cutoutEdge: "topRight"))
    private let inner = SimulatorShapes.Shape(screen: CGSize(width: 951, height: 669), chrome: .init(
        topLeftRadius: 60, topRightRadius: 60, bottomRightRadius: 60, bottomLeftRadius: 60, foldCreaseAxis: "vertical"))

    func testRemembersEachSimulatorsOwnShape() {
        let shapes = SimulatorShapes()
        XCTAssertNil(shapes.last(udid))
        shapes.note(udid, screen: cover.screen, chrome: cover.chrome, live: false)
        XCTAssertEqual(shapes.last(udid.lowercased()), cover)
        // A picture that says no size says nothing.
        shapes.note(udid, screen: .zero, chrome: nil, live: true)
        XCTAssertEqual(shapes.last(udid), cover)
        XCTAssertNil(shapes.last("5F0C2B1E-7D3A-4C69-9E21-6A8B0D4E3F17"))
    }

    func testWhichScreenAFoldLeadsTo() {
        XCTAssertTrue(SimulatorShapes.shows(cover, after: "close", from: inner))
        XCTAssertFalse(SimulatorShapes.shows(inner, after: "close", from: inner))
        XCTAssertTrue(SimulatorShapes.shows(inner, after: "open", from: cover))
        XCTAssertFalse(SimulatorShapes.shows(cover, after: "open", from: cover))
        // Half open and open are the same screen: nothing has to change.
        XCTAssertTrue(SimulatorShapes.shows(inner, after: "halfOpen", from: inner))
        // An inner screen turned on its side is not the cover, whatever its size.
        let turned = SimulatorShapes.Shape(screen: CGSize(width: 669, height: 951), chrome: inner.chrome?.rotated(byQuarterTurnsCCW: 1))
        XCTAssertFalse(SimulatorShapes.shows(turned, after: "close", from: inner))
        // An Android foldable's Mac describes no frame: its size tells.
        let small = SimulatorShapes.Shape(screen: CGSize(width: 360, height: 800), chrome: nil)
        let large = SimulatorShapes.Shape(screen: CGSize(width: 800, height: 700), chrome: nil)
        XCTAssertTrue(SimulatorShapes.shows(small, after: "close", from: large))
        XCTAssertFalse(SimulatorShapes.shows(small, after: "close", from: small))
        XCTAssertFalse(SimulatorShapes.shows(small, after: "close", from: nil))
    }

    func testTheVideoFollowsBeforeOrAfterTheMacAnswers() async {
        let shapes = SimulatorShapes()
        shapes.note(udid, screen: inner.screen, chrome: inner.chrome, live: true)
        // As measured: the cover shows half a second before the Mac answers.
        var follow = await shapes.videoFollows("close", udid: udid, patience: .seconds(5)) {
            shapes.note(self.udid, screen: self.cover.screen, chrome: self.cover.chrome, live: true)
            return true
        }
        XCTAssertEqual(follow, .followed)
        // Over a slow link it shows afterwards.
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            shapes.note(udid, screen: inner.screen, chrome: inner.chrome, live: true)
        }
        follow = await shapes.videoFollows("open", udid: udid, patience: .seconds(5)) { true }
        XCTAssertEqual(follow, .followed)
    }

    func testAnOlderMacsVideoStaysAndARefusalIsNotWaitedFor() async {
        let shapes = SimulatorShapes()
        shapes.note(udid, screen: inner.screen, chrome: inner.chrome, live: true)
        // Its still pictures show the cover, and its video doesn't.
        let stayed = await shapes.videoFollows("close", udid: udid, patience: .milliseconds(20)) {
            shapes.note(self.udid, screen: self.cover.screen, chrome: self.cover.chrome, live: false)
            return true
        }
        XCTAssertEqual(stayed, .stayed)
        let began = Date()
        let refused = await shapes.videoFollows("close", udid: udid, patience: .seconds(5)) { false }
        XCTAssertEqual(refused, .refused)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
    }
}
