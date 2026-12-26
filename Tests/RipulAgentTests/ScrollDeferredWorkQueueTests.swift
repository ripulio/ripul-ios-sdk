import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

@MainActor
final class ScrollDeferredWorkQueueTests: XCTestCase {
    /// Also delivers cancelled callbacks, to exercise callbacks already queued
    /// when cancellation happened. No wall-clock sleeps or display link needed.
    @MainActor private final class Clock {
        var now: TimeInterval = 0
        private var nextID = 0
        private var jobs: [(id: Int, at: TimeInterval, action: @MainActor () -> Void)] = []

        func schedule(after delay: TimeInterval, action: @escaping @MainActor () -> Void) -> () -> Void {
            nextID += 1
            jobs.append((nextID, now + delay, action))
            return {}
        }

        func advance(to end: TimeInterval) {
            while let job = jobs.filter({ $0.at <= end }).min(by: {
                $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at
            }) {
                jobs.removeAll { $0.id == job.id }
                now = job.at
                job.action()
            }
            now = end
        }
    }

    func testIdleWorkRunsImmediately() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var calls = 0
        queue.enqueue("idle") { calls += 1 }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(queue.isHolding)
    }

    func testLongCoastDoesNotReleaseWorkAtTheOldTenSecondDeadline() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var calls = 0
        queue.holdForScroll("chat", true)
        queue.enqueue("sessions") { calls += 1 }
        clock.advance(to: 30)
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(queue.isHolding)
        queue.holdForScroll("chat", false)
        clock.advance(to: 30.39)
        XCTAssertEqual(calls, 0)
        clock.advance(to: 30.41)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(queue.isHolding)
    }

    func testSlideHoldWorksWithoutAnyDiagnosticDisplayLink() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var calls = 0
        queue.beginSlide()
        queue.enqueue("shell") { calls += 1 }
        clock.advance(to: 30)
        XCTAssertEqual(calls, 0)
        queue.endSlide()
        XCTAssertEqual(calls, 1)
    }

    func testFinishingSlideOrOneScrollDoesNotReleaseAnotherScroll() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var calls = 0
        queue.beginSlide()
        queue.holdForScroll("chat", true)
        queue.holdForScroll("sessions", true)
        queue.enqueue("recency") { calls += 1 }
        queue.endSlide()
        queue.holdForScroll("chat", false)
        clock.advance(to: 30)
        XCTAssertEqual(calls, 0)
        queue.holdForScroll("sessions", false)
        clock.advance(to: 30.41)
        XCTAssertEqual(calls, 1)
    }

    func testFallbackCannotBypassTheQuietIntervalAfterARelease() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var calls = 0
        queue.holdForScroll("chat", true)
        queue.enqueue("rows") { calls += 1 }
        clock.advance(to: 2.8)
        queue.holdForScroll("chat", false)
        clock.advance(to: 3.05) // Fallback fires, but rest lasts until 3.2.
        XCTAssertEqual(calls, 0)
        clock.advance(to: 3.21)
        XCTAssertEqual(calls, 1)
    }

    func testAnotherFlickCancelsTheOldRestAndKeepsOnlyTheLatestWork() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var values: [Int] = []
        queue.holdForScroll("chat", true)
        queue.enqueue("rows") { values.append(1) }
        queue.holdForScroll("chat", false)
        clock.advance(to: 0.2)
        queue.holdForScroll("chat", true)
        queue.enqueue("rows") { values.append(2) }
        clock.advance(to: 0.5) // Delivers the cancelled 0.4-second callback too.
        XCTAssertTrue(values.isEmpty)
        queue.holdForScroll("chat", false)
        clock.advance(to: 0.91)
        XCTAssertEqual(values, [2])
        clock.advance(to: 30)
        XCTAssertEqual(values, [2])
    }

    func testASlideStartingDuringRestKeepsWorkHeld() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var calls = 0
        queue.holdForScroll("chat", true)
        queue.enqueue("rows") { calls += 1 }
        queue.holdForScroll("chat", false)
        clock.advance(to: 0.2)
        queue.beginSlide()
        clock.advance(to: 30)
        XCTAssertEqual(calls, 0)
        queue.endSlide()
        XCTAssertEqual(calls, 1)
    }

    func testAFlushCanCreateANewBatchWithoutOldTimersReleasingIt() {
        let clock = Clock()
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule)
        var values: [Int] = []
        queue.beginSlide()
        queue.enqueue("first") {
            values.append(1)
            queue.holdForScroll("next", true)
            queue.enqueue("second") { values.append(2) }
        }
        queue.endSlide()
        clock.advance(to: 30) // Includes the cancelled first batch's timer.
        XCTAssertEqual(values, [1])
        queue.holdForScroll("next", false)
        clock.advance(to: 30.41)
        XCTAssertEqual(values, [1, 2])
    }

    func testEmptyCompletionsDoNotEraseTheLastRealFlushRecord() {
        let clock = Clock()
        var flushed: [[String]] = []
        let queue = ScrollDeferredWorkQueue(schedule: clock.schedule, now: { clock.now },
                                            didFlush: { keys, _, _ in flushed.append(keys) })
        queue.beginSlide()
        queue.enqueue("rows") {}
        queue.endSlide()
        queue.endSlide()
        queue.holdForScroll("empty", true)
        queue.holdForScroll("empty", false)
        clock.advance(to: 30)
        XCTAssertEqual(flushed, [["rows"]])
    }

    #if canImport(UIKit)
    func testProbeSlideCompletionHonorsTheRemainingScrollHold() async throws {
        let key = "deferred-work-integration"
        var calls = 0
        ChatSlideProbe.holdForScroll(key, true)
        defer { ChatSlideProbe.holdForScroll(key, false) }
        ChatSlideProbe.shared.begin()
        ChatSlideProbe.afterSlide(key) { calls += 1 }
        ChatSlideProbe.shared.release(settle: 0, label: "deferred-work-test")
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(ChatSlideProbe.isHolding)
        ChatSlideProbe.holdForScroll(key, false)
        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertEqual(calls, 1)
    }
    #endif
}
