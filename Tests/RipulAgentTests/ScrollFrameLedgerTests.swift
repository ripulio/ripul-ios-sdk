#if DEBUG
import XCTest
@testable import RipulAgentCore
@testable import RipulUI

final class ScrollFrameLedgerTests: XCTestCase {
    private func ledger(steps: [CGFloat], coasting: Bool = true) -> ScrollFrameLedger {
        var ledger = ScrollFrameLedger()
        for step in steps { ledger.add(step: step, coasting: coasting, busyMs: 1, folding: false, commitMs: -4) }
        return ledger
    }

    func testAHeldFrameInACoastIsStalled() {
        XCTAssertEqual(ledger(steps: [16, 16, 12, 0, 23, 11, 10, 0, 22]).stalled, 2)
        XCTAssertEqual(ledger(steps: [-16, -16, -12, 0, -23]).stalled, 1)
    }

    func testTheHandOffFromTheFingerIsNotAStall() {
        // The 17 Pro Max's own frames, 22 December 2026: every one of 12 strokes began so.
        XCTAssertEqual(ledger(steps: [3.33, 0, 16, 15.33, 15]).stalled, 0)
    }

    func testContentAtHalfTheRateIsCountedApartWithItsSpeed() {
        // The end of a bounce on the 17 Pro Max.
        let slow = ledger(steps: [5, 4, 3, 0.33, 0, 1, 0, 1.67, 0, 2, 0, 2.33, 0, 2])
        XCTAssertEqual(slow.stalled, 0)
        XCTAssertEqual(slow.halfRate, 4)
        XCTAssertEqual(slow.halfRateStep, 2.33, accuracy: 0.001)
        let fast = ledger(steps: [30, 30, 30, 0, 60, 0, 58, 0, 56])
        XCTAssertEqual(fast.halfRate, 3)
        XCTAssertEqual(fast.halfRateStep, 60)
    }

    func testANewCoastDoesNotContinueTheLastOnesAlternation() {
        var ledger = ScrollFrameLedger()
        for step in [16, 16, 16, 0, 16] as [CGFloat] { ledger.add(step: step, coasting: true, busyMs: 1, folding: false, commitMs: nil) }
        ledger.add(step: 5, coasting: false, busyMs: 1, folding: false, commitMs: nil)
        for step in [16, 16, 16, 0, 16] as [CGFloat] { ledger.add(step: step, coasting: true, busyMs: 1, folding: false, commitMs: nil) }
        XCTAssertEqual(ledger.stalled, 2)
        XCTAssertEqual(ledger.halfRate, 0)
    }

    func testStandingStillIsNotAStall() {
        XCTAssertEqual(ledger(steps: [12, 12, 12, 0, 23], coasting: false).stalled, 0, "a finger may hold still")
        XCTAssertEqual(ledger(steps: [3, 2, 1, 0.33, 0, 0.33, 0, 0.33]).stalled, 0, "a slow coast rounds to the pixel")
        XCTAssertEqual(ledger(steps: [9, 7, 4, 0, -4]).stalled, 0, "the top of a bounce")
        XCTAssertEqual(ledger(steps: [12, 6, 2, 0, 0, 0]).stalled, 0, "the coast ended")
    }

    func testALateCommitIsCountedThoughTheCallbackWasOnTime() {
        var ledger = ScrollFrameLedger()
        XCTAssertFalse(ledger.add(step: 5, coasting: true, busyMs: 2, folding: false, commitMs: -5))
        XCTAssertTrue(ledger.add(step: 5, coasting: true, busyMs: 7, folding: false, commitMs: 1.5))
        XCTAssertFalse(ledger.add(step: 5, coasting: true, busyMs: 2, folding: false, commitMs: nil))
        XCTAssertEqual(ledger.commitLate, 1)
        XCTAssertEqual(ledger.worstCommitMs, 1.5)
    }

    func testTheFoldIsReportedApartAndKeepsTheGatesKeysToThemselves() {
        var ledger = ScrollFrameLedger()
        for _ in 0..<80 { ledger.add(step: 5, coasting: true, busyMs: 1, folding: false, commitMs: -5) }
        for _ in 0..<20 { ledger.add(step: 5, coasting: true, busyMs: 6, folding: true, commitMs: -1) }
        XCTAssertEqual(ledger.summary(), "stalled=0 halfRate=0 commitLate=0 commitWorst=-1.0 foldFrames=20 foldMed=6.0 foldP90=6.0 foldMax=6.0 plainP90=1.0")
        XCTAssertFalse(ledger.summary().contains("busy"))
        ledger.reset()
        XCTAssertEqual(ledger.summary(), "stalled=0 halfRate=0 commitLate=0 foldFrames=0")
    }

    private func mark(_ label: String, at: CFTimeInterval) -> ChatSlideProbeStacks.Mark { .init(at: at, label: label) }

    func testAFoldIsPairedWithTheCommitThatDrewIt() {
        // The bars' link before the recorder's: 0.02 is this frame's fold, its commit to come.
        let marks = [mark("handle.agent:activity 0.3ms", at: 9), mark("chrome.publish p=0.10", at: 1),
                     mark("chrome.publish p=0.02", at: 8), mark("composer.follow 0.0ms", at: 8.1)]
        let split = ScrollFoldMarks.split(marks, commitEndedAt: 5)
        XCTAssertEqual(split.now.map(\.label), ["handle.agent:activity 0.3ms", "chrome.publish p=0.10"])
        XCTAssertEqual(split.next.map(\.label), ["chrome.publish p=0.02", "composer.follow 0.0ms"])
        XCTAssertEqual(ScrollFoldMarks.split(marks, commitEndedAt: 0).next.count, 3, "no commit yet: all wait")
        XCTAssertEqual(ScrollFoldMarks.split(marks, commitEndedAt: nil).now.count, 4, "commits untimed: as before")
    }

    @MainActor
    func testAHiddenBarClearsOnlyItsOwnPill() {
        let shown = NSObject(), other = NSObject()
        ScrollPerfContext.notePill(buttons: 1, by: shown)
        ScrollPerfContext.notePill(buttons: nil, by: other)
        XCTAssertEqual(ScrollPerfContext.pillButtons, 1)
        ScrollPerfContext.notePill(buttons: nil, by: shown)
        XCTAssertEqual(ScrollPerfContext.pillButtons, 0)
    }

    func testContextShowsWhatChangedInTheGesture() {
        let start = ScrollPerfContext.Snapshot(secondsUp: 31, chatCovers: 1, pillButtons: 0, pillArm: "current")
        var end = start
        end.secondsUp = 40
        end.pillButtons = 1
        XCTAssertEqual(ScrollPerfContext.describe(from: start, to: end), "ctx=[up:31s chats:1 pill:0>1 arm:current]")
    }
}
#endif
