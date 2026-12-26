#if DEBUG
import XCTest
#if os(iOS)
import UIKit
#endif
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

final class ScrollHitchBufferTests: XCTestCase {
    func testOverlappingUIKitFlagsDoNotTurnDecelerationIntoTouch() {
        let phase = ScrollHitchPhase(tracking: true, dragging: true, decelerating: true)
        XCTAssertEqual(phase.name, "coast")
        XCTAssertTrue(phase.tracking && phase.dragging && phase.decelerating)
        XCTAssertTrue(phase.isMoving)
        XCTAssertEqual(ScrollHitchPhase(tracking: false, dragging: true, decelerating: false).name, "drag")
        XCTAssertEqual(ScrollHitchPhase(tracking: true, dragging: false, decelerating: false).name, "tracking")
        XCTAssertEqual(ScrollHitchPhase.rest.name, "rest")
        XCTAssertFalse(ScrollHitchPhase.rest.isMoving)
    }

    func testLongScrollKeepsTheWorstPauseAndRecentFramesWithinABound() {
        var buffer = ScrollHitchBuffer(capacity: 4)
        let start = Date(timeIntervalSince1970: 1_000)
        for index in 0..<1_000 {
            buffer.record(at: start.addingTimeInterval(Double(index)),
                          gapMs: index == 10 ? 180 : 17, line: "frame \(index)")
        }
        let report = buffer.finish()
        XCTAssertEqual(report.total, 1_000)
        XCTAssertEqual(report.omitted, 995)
        XCTAssertEqual(report.entries.map(\.line), ["frame 10", "frame 996", "frame 997", "frame 998", "frame 999"])
        XCTAssertEqual(report.entries.first?.time, start.addingTimeInterval(10))
        XCTAssertEqual(report.entries.last?.time, start.addingTimeInterval(999))
    }

    func testALaterWorsePauseIsKeptOnceAfterTheWindowIsFull() {
        var buffer = ScrollHitchBuffer(capacity: 2)
        let time = Date(timeIntervalSince1970: 1_000.125)
        for (index, gap) in [40.0, 17, 17, 180].enumerated() {
            buffer.record(at: time, gapMs: gap, line: "frame \(index)")
        }
        let report = buffer.finish()
        XCTAssertEqual(report.total, 4)
        XCTAssertEqual(report.omitted, 2)
        XCTAssertEqual(report.entries.map(\.line), ["frame 2", "frame 3"])
        XCTAssertTrue(report.entries.allSatisfy { $0.time == time })
    }

    func testShortScrollKeepsEveryLateFrameAndTheNextGestureStartsEmpty() {
        var buffer = ScrollHitchBuffer()
        let time = Date(timeIntervalSince1970: 1_000.125)
        buffer.record(at: time, gapMs: 80, line: "phase=coast->coast")
        buffer.record(at: time.addingTimeInterval(0.08), gapMs: 17, line: "phase=coast->touch")
        let report = buffer.finish()
        XCTAssertEqual(report.entries.map(\.line), ["phase=coast->coast", "phase=coast->touch"])
        XCTAssertEqual(report.omitted, 0)
        XCTAssertEqual(buffer.finish().total, 0)

        buffer.record(at: time, gapMs: 20, line: "cancelled gesture")
        buffer.reset()
        buffer.record(at: time, gapMs: 17, line: "new gesture")
        let next = buffer.finish()
        XCTAssertEqual(next.total, 1)
        XCTAssertEqual(next.entries.map(\.line), ["new gesture"])
    }

    #if os(iOS)
    @MainActor
    func testCoastPauseIsPersistedOnlyAfterTheScrollRests() async throws {
        XCTAssertFalse(DebugProbes.off, "This integration test needs the existing scroll probe enabled")
        guard !DebugProbes.off else { return }
        let path = "kept-coast-\(UUID().uuidString)"
        let scroll = CoastScrollView()
        let probe = NativeChatScrollFrames(path: path)
        let ready = expectation(description: "display link has sampled the coast")
        let paused = expectation(description: "deliberate pause sampled during the coast")
        let finished = expectation(description: "scroll has rested")
        var callbacks = 0
        var sawPause = false
        probe.frameWork = { busy in
            callbacks += 1
            if callbacks == 4 { ready.fulfill() }
            return busy ? "layouts=0 layoutMs=0.0" : nil
        }
        probe.log = { line in
            if line.contains("[LISTPERF]") { finished.fulfill() }
            if !sawPause, line.contains("[LISTHITCH]"), line.contains("phase=coast->coast"),
               let value = line.components(separatedBy: "gap=").dropFirst().first,
               let gap = Double(value.prefix { $0.isNumber || $0 == "." }), gap >= 60 {
                sawPause = true
                paused.fulfill()
            }
        }
        probe.begin(scroll)
        await fulfillment(of: [ready], timeout: 3)
        // Positive control only: keep the main thread busy long enough to miss frames.
        // No app layout or gesture synthesis is needed to test the probe/journal wiring.
        let deadline = CACurrentMediaTime() + 0.08
        while CACurrentMediaTime() < deadline {}
        await fulfillment(of: [paused], timeout: 3)
        XCTAssertTrue(PerfJournal.lines(last: 100, containing: path).isEmpty,
                      "Detailed records must stay buffered while coasting")

        scroll.coasting = false
        await fulfillment(of: [finished], timeout: 3)
        let saved = PerfJournal.lines(last: 100, containing: path)
        XCTAssertTrue(saved.contains { $0.contains("[LISTHITCH]") && $0.contains("phase=coast->coast") && $0.contains("eventUnix=") })
        XCTAssertTrue(saved.contains { $0.contains("phase=coast->coast") && $0.contains("tracking=0->0 dragging=1->1 decelerating=1->1") },
                      "Keep raw flags when UIKit reports dragging alongside deceleration")
        XCTAssertTrue(saved.contains { $0.contains("[LISTPERF]") && $0.contains("lateKept=") && $0.contains("lateOmitted=0") })
        XCTAssertFalse(probe.isRecording)
    }

    func testJournalWritesBufferedEventsAtTheirOriginalTimes() {
        // iOS tests have their own app container. Do not write the Mac host's journal.
        let marker = "hitch-buffer-test-\(UUID().uuidString)"
        var buffer = ScrollHitchBuffer()
        buffer.record(at: Date(timeIntervalSince1970: 1_000.125), gapMs: 80,
                      line: "[LISTHITCH] \(marker) eventUnix=1000.125 phase=coast->coast")
        buffer.record(at: Date(timeIntervalSince1970: 1_002.25), gapMs: 17,
                      line: "[LISTHITCH] \(marker) eventUnix=1002.250 phase=coast->touch")
        PerfJournal.append(buffer.finish().entries)
        // The journal's serial queue drains the submitted batch before this read.
        let lines = PerfJournal.lines(last: 10, containing: marker)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.first?.hasPrefix("1970-01-01T00:16:40Z ") == true)
        XCTAssertTrue(lines.last?.hasPrefix("1970-01-01T00:16:42Z ") == true)
        XCTAssertTrue(lines.first?.contains("eventUnix=1000.125 phase=coast->coast") == true)
        XCTAssertTrue(lines.last?.contains("eventUnix=1002.250 phase=coast->touch") == true)
    }
    #endif
}

#if os(iOS)
@MainActor
private final class CoastScrollView: UIScrollView {
    var coasting = true
    override var isDecelerating: Bool { coasting }
    override var isDragging: Bool { coasting }
}
#endif
#endif
