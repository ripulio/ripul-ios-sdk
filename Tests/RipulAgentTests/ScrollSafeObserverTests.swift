import Observation
import XCTest
@testable import RipulAgentCore

@MainActor
final class ScrollSafeObserverTests: XCTestCase {
    @Observable final class Source { var value = 0; var other = 0 }

    /// Holds work as a moving scroll does.
    private final class Scroll {
        var moving = false
        private(set) var held: [String: () -> Void] = [:]
        private(set) var asked = 0
        func wait(_ key: String, _ work: @escaping () -> Void) {
            asked += 1
            if moving { held[key] = work } else { work() }
        }
        func rest() {
            moving = false
            let work = held.values
            held = [:]
            work.forEach { $0() }
        }
    }

    private func nextTurn() async {
        await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
    }

    private func observer(_ scroll: Scroll) -> ScrollSafeObserver<Int> {
        ScrollSafeObserver("test", wait: { scroll.wait($0, $1) })
    }

    func testAScrollIsToldOnceWithTheLastValueWhenItRests() async {
        let source = Source(), scroll = Scroll(), observer = observer(scroll)
        var reads = 0, told: [[Int]] = []
        observer.start(read: { reads += 1; return source.value }, changed: { told.append([$0, $1]) })
        scroll.moving = true
        for value in 1...50 { source.value = value; await nextTurn() }
        XCTAssertEqual(reads, 1, "nothing is read while the page moves")
        XCTAssertEqual(scroll.asked, 1)
        XCTAssertEqual(told, [])
        scroll.rest()
        XCTAssertEqual(told, [[0, 50]])
        source.value = 51
        await nextTurn()
        XCTAssertEqual(told, [[0, 50], [50, 51]], "still followed afterwards")
    }

    func testAChangeUndoneBeforeTheRestSaysNothing() async {
        let source = Source(), scroll = Scroll(), observer = observer(scroll)
        var told = 0
        observer.start(read: { source.value }, changed: { _, _ in told += 1 })
        scroll.moving = true
        source.value = 1; await nextTurn()
        source.value = 0; await nextTurn()
        scroll.rest()
        XCTAssertEqual(told, 0)
    }

    func testStoppedSaysNothingEvenForWorkAlreadyWaiting() async {
        let source = Source(), scroll = Scroll(), observer = observer(scroll)
        var told = 0
        observer.start(read: { source.value }, changed: { _, _ in told += 1 })
        scroll.moving = true
        source.value = 1; await nextTurn()
        observer.stop()
        scroll.rest()
        source.value = 2; await nextTurn()
        XCTAssertEqual(told, 0)
        observer.start(read: { source.value }, changed: { _, _ in told += 1 })
        source.value = 3; await nextTurn()
        XCTAssertEqual(told, 1, "started again")
    }

    func testOtherSourcesAreFollowedWithoutSubscribingTheBodyThatNamedThem() async {
        let source = Source(), scroll = Scroll(), observer = observer(scroll)
        var readsOther = false, told: [Int] = [], bodyRuns = 0
        observer.start(read: { readsOther ? source.other : source.value }, changed: { told.append($1) })
        // As a view's body does: its reads are tracked while it names the new sources.
        withObservationTracking { readsOther = true; observer.sourcesChanged() } onChange: { bodyRuns += 1 }
        await nextTurn()
        source.other = 7; await nextTurn()
        XCTAssertEqual(told, [7])
        XCTAssertEqual(bodyRuns, 0)
        source.value = 9; await nextTurn()
        XCTAssertEqual(told, [7], "the old source is let go")
    }
}
