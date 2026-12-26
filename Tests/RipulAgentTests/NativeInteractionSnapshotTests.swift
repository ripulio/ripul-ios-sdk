import XCTest
@testable import RipulAgentCore

/// The in-chat question card's snapshot, as the web sends it (UnifiedAgentQuestionPanelProviderReact.tsx). Peter, 24 November
/// 2026: answering takes two steps, a pick and OK; and D10 in Projects: a card marked as a decision says so.
final class NativeInteractionSnapshotTests: XCTestCase {
    private func snapshot(_ extra: [String: Any] = [:]) throws -> NativeInteractionSnapshot {
        let base: [String: Any] = [
            "question": "Ship the fix in 3.1?", "severity": "info",
            "options": [["index": 0, "label": "In 3.1", "description": ""], ["index": 1, "label": "Wait for 3.2", "description": ""]],
            "multiSelect": false, "expectsResponse": true, "selectedIndices": [Int](), "selectedDate": "", "text": "",
            "editSequence": 0, "disabled": false, "completed": false, "busy": false, "error": "", "answer": "",
            "tabs": [Any](), "headers": [String](), "rows": [Any](),
        ]
        return try NativeInteractionSnapshot.decode(base.merging(extra) { _, new in new })
    }

    func testAWebBuildThatConfirmsSaysSoAndAnOlderOneDoesNot() throws {
        XCTAssertNil(try snapshot().confirmAnswer, "An older web build: the tap sends, as before")
        XCTAssertNil(try snapshot().decision)
        XCTAssertEqual(try snapshot(["confirmAnswer": true]).confirmAnswer, true)
        XCTAssertEqual(try snapshot(["confirmAnswer": false]).confirmAnswer, false, "A permission request stays one tap")
    }

    func testADecisionCardCarriesItsLevelAndTitle() throws {
        let marked = try snapshot(["confirmAnswer": true,
            "decision": ["level": "release", "title": "Pay-in-advance fix in 3.1", "levelName": "Release call"],
            "recipients": ["Peter Maude", "Sam Rivers"],
            "answeredBy": "Sam Rivers",
            "isPermission": false])
        XCTAssertEqual(marked.decision?.level, "release")
        XCTAssertEqual(marked.decision?.title, "Pay-in-advance fix in 3.1")
        XCTAssertEqual(marked.decision?.levelName, "Release call")
        XCTAssertEqual(marked.recipients, ["Peter Maude", "Sam Rivers"])
        XCTAssertEqual(marked.answeredBy, "Sam Rivers")
        XCTAssertEqual(marked.isPermission, false)
    }
}
