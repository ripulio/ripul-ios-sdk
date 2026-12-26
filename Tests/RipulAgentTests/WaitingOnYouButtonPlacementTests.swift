import XCTest
@testable import RipulAgentCore

final class WaitingOnYouButtonPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 393, height: 852)
    private let safe = CGRect(x: 0, y: 59, width: 393, height: 759)

    func testUnmovedButtonStartsInsideDefaultSafeArea() {
        let frame = WaitingOnYouButtonPlacement.frame(position: nil, in: screen, defaultSafe: safe)
        XCTAssertEqual(frame.size, CGSize(width: 64, height: 64))
        XCTAssertEqual(frame.maxX, safe.maxX - 12)
        XCTAssertEqual(frame.maxY, safe.maxY - 96)
    }

    func testADragCanLeaveTheButtonAnywhereAndRestoreIt() {
        let dragged = WaitingOnYouButtonPlacement.frame(origin: CGPoint(x: 120, y: 300), in: screen)
        let saved = WaitingOnYouButtonPlacement.position(of: dragged, in: screen)
        let restored = WaitingOnYouButtonPlacement.frame(position: saved, in: screen)
        XCTAssertEqual(restored.minX, 120, accuracy: 0.001)
        XCTAssertEqual(restored.minY, 300, accuracy: 0.001)
    }

    func testDraggingReachesEveryContainerEdgeWithoutArtificialMargins() {
        let topLeft = WaitingOnYouButtonPlacement.frame(origin: CGPoint(x: -400, y: -400), in: screen)
        let bottomRight = WaitingOnYouButtonPlacement.frame(origin: CGPoint(x: 2000, y: 2000), in: screen)
        XCTAssertEqual(topLeft.minX, screen.minX)
        XCTAssertEqual(topLeft.minY, screen.minY)
        XCTAssertEqual(bottomRight.maxX, screen.maxX)
        XCTAssertEqual(bottomRight.maxY, screen.maxY)
        XCTAssertEqual(WaitingOnYouButtonPlacement.position(of: topLeft, in: screen), .zero)
        XCTAssertEqual(WaitingOnYouButtonPlacement.position(of: bottomRight, in: screen), CGPoint(x: 1, y: 1))
    }

    func testRotationKeepsTheRememberedEdgeAndRelativeHeight() {
        let landscape = CGRect(x: 0, y: 0, width: 852, height: 393)
        let position = CGPoint(x: 1, y: 0.5)
        let frame = WaitingOnYouButtonPlacement.frame(position: position, in: landscape)
        XCTAssertTrue(landscape.contains(frame))
        XCTAssertEqual(frame.maxX, landscape.maxX)
        XCTAssertEqual(frame.midY, landscape.midY)
        XCTAssertEqual(WaitingOnYouButtonPlacement.position(of: frame, in: landscape), position)
    }

    func testSmallWindowDoesNotSaveAnInvalidPosition() {
        let tiny = CGRect(x: 0, y: 0, width: 64, height: 64)
        let frame = WaitingOnYouButtonPlacement.frame(position: CGPoint(x: 1, y: 1), in: tiny)
        XCTAssertEqual(frame, tiny)
        XCTAssertEqual(WaitingOnYouButtonPlacement.position(of: frame, in: tiny), .zero)
        XCTAssertTrue(WaitingOnYouButtonPlacement.frame(position: nil, in: CGRect(x: 0, y: 0, width: 40, height: 40)).isNull)
    }

    @MainActor
    func testWaitingOnYouCentreShowsButtonTracksOfferAndPresentation() {
        let centre = WaitingOnYouCentre.shared
        let store = PendingQuestionStore.shared
        let originalQuestions = store.questions
        defer {
            centre.close()
            centre.clearButton()
            store.replace(originalQuestions)
        }

        centre.close()
        centre.clearButton()
        store.replace([])
        XCTAssertFalse(centre.showsButton)

        centre.offer(asButton: true)
        XCTAssertFalse(centre.showsButton, "Zero waiting items must keep showsButton false")

        let sample = PendingAgentQuestion(
            chatId: "cli_test",
            questionId: "q_1",
            title: "Test Chat",
            question: "Proceed?",
            blocking: 1,
            createdAt: 1_700_000_000_000,
            expiresAt: nil
        )
        store.replace([sample])
        XCTAssertTrue(centre.showsButton)

        centre.open()
        XCTAssertFalse(centre.showsButton, "Presented centre must hide the toolbar/floating button")

        centre.close()
        XCTAssertTrue(centre.showsButton)

        centre.clearButton()
        XCTAssertFalse(centre.showsButton)
    }
}
