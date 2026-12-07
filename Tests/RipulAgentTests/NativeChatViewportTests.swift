import XCTest
@testable import RipulAgent

/// The one viewport owner's rules (docs/plans/native-chat-viewport-owner.md): history
/// above the reader moves nothing on screen, only tail growth and clearance glide, a
/// glide in flight survives history, a layout is consumed once.
final class NativeChatViewportTests: XCTestCase {
    /// Rows stacked 10 pt apart from `origin` (room above the first row, as the list leaves
    /// for the bar and the load-more banner), as the list lays them out.
    private func geometry(_ rows: [(String, CGFloat)], viewport: CGFloat = 800, origin: CGFloat = 0,
                          topInset: CGFloat = 0, bottomInset: CGFloat = 170) -> NativeChatViewport.Geometry {
        var g = NativeChatViewport.Geometry()
        var y: CGFloat = origin
        for (id, height) in rows {
            g.append(id, top: y)
            y += height + 10
        }
        g.contentHeight = max(0, y - 10)
        g.viewportHeight = viewport
        g.topInset = topInset
        g.bottomInset = bottomInset
        return g
    }

    private func chat(_ count: Int) -> [(String, CGFloat)] {
        (0..<count).map { ("m\($0)", CGFloat(60 + ($0 * 37) % 140)) }
    }

    /// Peter's Duo, 8 Nov 2026: seven 430 pt screenshot cards landed above a 29-row chat
    /// following its end. Each must move the offset by exactly 430 and glide nothing.
    func testHistoryAboveAFollowingChatMovesNothingOnScreen() {
        var rows = chat(29)
        var model = NativeChatViewport()
        model.follow()
        var offset = model.commit(geometry(rows), liveOffset: 0, now: 10)
        XCTAssertEqual(offset, geometry(rows).end)
        for card in 0..<7 {
            rows.insert(("card\(card)", 420), at: 6 + card)
            let next = geometry(rows)
            let lastRowScreenBefore = (model.geometry?.tops["m28"] ?? 0) - offset
            offset = model.commit(next, liveOffset: offset, now: 10)
            XCTAssertEqual(offset, next.end, "card \(card) left the chat off its end")
            XCTAssertEqual((next.tops["m28"] ?? 0) - offset, lastRowScreenBefore, accuracy: 0.001,
                           "card \(card) moved the last row on screen")
            XCTAssertNil(model.advance(by: 1 / 60, now: 10), "card \(card) started a glide")
        }
    }

    /// A glide in flight keeps its distance through history above: neither consumed nor doubled.
    func testHistoryAboveKeepsAGlideInFlight() {
        var rows = chat(20)
        var model = NativeChatViewport()
        model.follow()
        var offset = model.commit(geometry(rows), liveOffset: 0, now: 10)
        rows.append(("reply", 100))   // the tail grows: 110 pt to glide
        offset = model.commit(geometry(rows), liveOffset: offset, now: 10)
        XCTAssertEqual(model.lag, 110, accuracy: 0.001)
        rows.insert(("card", 420), at: 3)
        let next = geometry(rows)
        let before = offset
        offset = model.commit(next, liveOffset: offset, now: 10)
        XCTAssertEqual(offset - before, 430, accuracy: 0.001, "history above must rebase by its translation")
        XCTAssertEqual(model.lag, 110, accuracy: 0.001, "the glide's distance must survive history above")
    }

    /// Growth at the tail glides in, and the glide arrives without passing the end.
    func testTailGrowthGlidesToTheEnd() {
        var rows = chat(20)
        var model = NativeChatViewport()
        model.follow()
        let start = model.commit(geometry(rows), liveOffset: 0, now: 10)
        rows[rows.count - 1].1 += 200   // a streaming reply grows
        let next = geometry(rows)
        XCTAssertEqual(model.commit(next, liveOffset: start, now: 10), start, "tail growth must not jump")
        var steps = 0
        var last = start
        while let step = model.advance(by: 1 / 60, now: 10) {
            XCTAssertGreaterThanOrEqual(step, last)
            XCTAssertLessThanOrEqual(step, next.end + 0.001)
            last = step
            steps += 1
            XCTAssertLessThan(steps, 120, "the glide never arrived")
        }
        XCTAssertEqual(last, next.end, accuracy: 0.5)
    }

    /// UIKit keeps the offset on whole pixels. A glide within a point of the end, its offset
    /// read back rounded each pass, stepped in place for good on Peter's Duo (12 November
    /// 2026: lag 0.7 pt, velocity 5 pt/s, about 22 frames a second for minutes). Read within a
    /// pixel as the model's own offset, it arrives; the old reading is the control.
    func testAGlideArrivesThoughUIKitKeepsTheOffsetOnPixels() {
        let pixel: CGFloat = 1 / 3
        func onPixels(_ y: CGFloat) -> CGFloat { (y / pixel).rounded() * pixel }
        func frames(readingWithin within: CGFloat) -> (frames: Int, lag: CGFloat) {
            var rows = chat(20)
            var model = NativeChatViewport()
            model.follow()
            var live = onPixels(model.commit(geometry(rows), liveOffset: 0, now: 10, pixel: within))
            rows[rows.count - 1].1 += 0.7   // the tail grows by less than a point
            let next = geometry(rows)
            live = onPixels(model.commit(next, liveOffset: live, now: 10, pixel: within))
            var count = 0
            while model.isGliding, count < 240 {
                guard let y = model.advance(by: 1 / 60, now: 10) else { break }
                live = onPixels(y)   // the offset written, kept on pixels
                live = onPixels(model.commit(next, liveOffset: live, now: 10, pixel: within))
                count += 1
            }
            return (count, model.lag)
        }
        let fixed = frames(readingWithin: pixel)
        XCTAssertLessThan(fixed.frames, 60, "the glide stepped in place: lag \(fixed.lag)")
        XCTAssertLessThanOrEqual(abs(fixed.lag), 0.5)
        let control = frames(readingWithin: 0)
        XCTAssertEqual(control.frames, 240, "the control should step in place, as on the Duo")
    }

    /// Codex's counterexample: history grows above (+40) as the composer's clearance drops
    /// 300. The rows hold still at once; the chat comes down with the clearance on the stiff spring.
    func testHistoryAboveWhileTheClearanceDrops() {
        var rows = chat(20)
        var model = NativeChatViewport()
        model.follow()
        let start = model.commit(geometry(rows, bottomInset: 470), liveOffset: 0, now: 10)
        rows[2].1 += 40
        let next = geometry(rows, bottomInset: 170)
        model.clearanceMoving(now: 10)
        let offset = model.commit(next, liveOffset: start, now: 10)
        XCTAssertEqual(offset - start, 40, accuracy: 0.001, "the rows must not move in this commit")
        XCTAssertEqual(model.lag, -300 + 0, accuracy: 0.001)
        var last = offset
        var steps = 0
        while let step = model.advance(by: 1 / 60, now: 10.01) {
            XCTAssertLessThanOrEqual(step, last + 0.001, "coming down, the glide must not go back up")
            last = step
            steps += 1
            XCTAssertLessThan(steps, 60)
        }
        XCTAssertEqual(last, next.end, accuracy: 0.5)
    }

    /// Reading, a row stays where it is on screen whatever changes above it.
    func testReadingHoldsItsRow() {
        var rows = chat(40)
        var model = NativeChatViewport()
        let g = geometry(rows)
        _ = model.commit(g, liveOffset: 0, now: 10)
        model.read(rowID: "m20", screenOffset: 120)
        rows[3].1 += 250
        rows.insert(("older", 90), at: 0)
        let next = geometry(rows)
        let offset = model.commit(next, liveOffset: (g.tops["m20"] ?? 0) - 120, now: 10)
        XCTAssertEqual((next.tops["m20"] ?? 0) - offset, 120, accuracy: 0.001)
        XCTAssertNil(model.advance(by: 1 / 60, now: 10), "reading never glides")
    }

    /// The row being read went: the nearest row that stayed holds its place instead.
    func testReadingRowRemovedHoldsTheNearestSurvivor() {
        var rows = chat(30)
        var model = NativeChatViewport()
        let g = geometry(rows)
        _ = model.commit(g, liveOffset: 0, now: 10)
        let live = (g.tops["m15"] ?? 0) - 50
        model.read(rowID: "m15", screenOffset: 50)
        let survivorScreen = (g.tops["m14"] ?? 0) - live
        rows.removeAll { $0.0 == "m15" }
        let next = geometry(rows)
        let offset = model.commit(next, liveOffset: live, now: 10)
        XCTAssertEqual((next.tops["m14"] ?? 0) - offset, survivorScreen, accuracy: 0.001)
    }

    /// Entering, the chat is at its end on every commit, without a glide, until the hold ends.
    func testEnteringSitsAtTheEnd() {
        var rows = chat(10)
        var model = NativeChatViewport()
        model.enter(now: 10)
        var offset = model.commit(geometry(rows), liveOffset: 0, now: 10)
        for _ in 0..<3 {
            rows.append(("more\(rows.count)", 300))
            let next = geometry(rows)
            offset = model.commit(next, liveOffset: offset, now: 11)
            XCTAssertEqual(offset, next.end)
            XCTAssertNil(model.advance(by: 1 / 60, now: 11))
        }
        rows.append(("after", 200))
        _ = model.commit(geometry(rows), liveOffset: offset, now: 14)
        XCTAssertEqual(model.intent, .following)
        XCTAssertNotNil(model.advance(by: 1 / 60, now: 14), "after the hold, tail growth glides")
    }

    /// The same layout committed twice is consumed once.
    func testTheSameLayoutIsConsumedOnce() {
        var rows = chat(20)
        var model = NativeChatViewport()
        model.follow()
        var offset = model.commit(geometry(rows), liveOffset: 0, now: 10)
        rows.insert(("card", 420), at: 2)
        let next = geometry(rows)
        offset = model.commit(next, liveOffset: offset, now: 10)
        XCTAssertEqual(model.commit(next, liveOffset: offset, now: 10), offset, "a repeated commit moved the chat")
    }

    /// A jump or a row to hold is placed by the next commit, though the layout is the same.
    func testAnIntentIsPlacedOnTheSameLayout() {
        let rows = chat(40)
        var model = NativeChatViewport()
        let g = geometry(rows)
        var offset = model.commit(g, liveOffset: 0, now: 10)
        model.read(rowID: "m10", screenOffset: 200)
        offset = model.commit(g, liveOffset: offset, now: 10)
        XCTAssertEqual((g.tops["m10"] ?? 0) - offset, 200, accuracy: 0.001, "the row to hold was not placed")
        model.follow(instantly: true)
        offset = model.commit(g, liveOffset: offset, now: 10)
        XCTAssertEqual(offset, g.end, "the jump to the end was not placed")
        XCTAssertNil(model.advance(by: 1 / 60, now: 10))
        XCTAssertEqual(model.commit(g, liveOffset: offset, now: 10), offset, "the jump was placed twice")
    }

    /// Under a finger, the first row on screen holds still through a layout change.
    func testManualKeepsTheFirstRowOnScreenStill() {
        var rows = chat(40)
        var model = NativeChatViewport()
        let g = geometry(rows)
        _ = model.commit(g, liveOffset: 0, now: 10)
        model.beginManual()
        let live = (g.tops["m12"] ?? 0) + 5
        model.noteManualOffset(live)
        let first = g.firstVisible(at: live)
        rows.insert(("card", 420), at: 1)
        let next = geometry(rows)
        let offset = model.commit(next, liveOffset: live, now: 10)
        XCTAssertEqual((next.tops[first?.id ?? ""] ?? 0) - offset, (first?.top ?? 0) - live, accuracy: 0.001)
    }

    /// Peter's Duo, 12 November 2026: flung to the top, the reader is above the first row,
    /// in the room the list leaves for the load-more banner (which it keeps out of the
    /// geometry, `NativeChatListScroller.geometry()`). A page of older rows landing keeps
    /// the row that was first where it was on screen, coasting or bouncing into the top
    /// and at rest there, so the page lands above the screen rather than in view.
    func testAPageLandingAtTheTopKeepsTheFirstRowStill() {
        let rows = chat(40)
        let page = (0..<49).map { ("old\($0)", CGFloat(60 + ($0 * 53) % 200)) }
        for live in [CGFloat(0), -40] {
            for settles in [false, true] {
                var model = NativeChatViewport()
                let g = geometry(rows, origin: 96)
                _ = model.commit(g, liveOffset: 0, now: 10)
                model.beginManual()
                model.noteManualOffset(live)
                if settles { model.settle() }
                let before = (g.tops["m0"] ?? 0) - live
                let next = geometry(page + rows, origin: 96)
                let offset = model.commit(next, liveOffset: live, now: 10)
                let label = "offset \(live), \(settles ? "at rest" : "coasting")"
                XCTAssertEqual((next.tops["m0"] ?? 0) - offset, before, accuracy: 0.001, label)
                // The page's newest row ends at most in the banner's room above the first row.
                XCTAssertLessThanOrEqual((next.tops["old48"] ?? 0) - offset, before, label)
            }
        }
    }

    /// When the finger and coast are done: near the end follows, elsewhere reads.
    func testSettleFollowsNearTheEndAndReadsElsewhere() {
        let rows = chat(40)
        var model = NativeChatViewport()
        let g = geometry(rows)
        _ = model.commit(g, liveOffset: 0, now: 10)
        model.beginManual()
        model.noteManualOffset(g.end - 20)
        model.settle()
        XCTAssertEqual(model.intent, .following)
        model.beginManual()
        model.noteManualOffset(400)
        model.settle()
        guard case .reading = model.intent else { return XCTFail("expected reading, got \(model.intent)") }
    }

    /// The tops kept by place, with the ids shared between layouts as the list builds
    /// them (11 November 2026), answer as the dictionary by id did.
    func testGeometryByPlaceAnswersAsByID() {
        let g = geometry(chat(50))
        for (at, id) in g.order.enumerated() {
            XCTAssertEqual(g.top(of: id), g.topList[at])
            XCTAssertEqual(g.tops[id], g.topList[at])
            XCTAssertEqual(g.firstVisible(at: g.topList[at])?.id, id, "a row whose top is the offset")
            XCTAssertEqual(g.firstVisible(at: g.topList[at] + 0.5)?.id, id, "just below a row's top")
        }
        XCTAssertNil(g.top(of: "missing"))
        XCTAssertEqual(g.firstVisible(at: -100)?.id, "m0", "above every row: the first")
        XCTAssertNil(NativeChatViewport.Geometry().firstVisible(at: 0))

        // Built from shared ids and new tops, as the list does after a measurement.
        var rebuilt = NativeChatViewport.Geometry(order: g.order, index: g.index, tops: g.topList)
        rebuilt.contentHeight = g.contentHeight
        rebuilt.viewportHeight = g.viewportHeight
        rebuilt.topInset = g.topInset
        rebuilt.bottomInset = g.bottomInset
        XCTAssertEqual(rebuilt, g)
        var taller = NativeChatViewport.Geometry(order: g.order, index: g.index, tops: g.topList.map { $0 + 1 })
        taller.contentHeight = g.contentHeight
        taller.viewportHeight = g.viewportHeight
        taller.bottomInset = g.bottomInset
        XCTAssertNotEqual(taller, g, "the same ids with other tops are another layout")

        // Survivors when rows go: the newest that stayed, and the nearest to a row that went.
        var rows = chat(50)
        rows.removeLast()
        rows.remove(at: 20)
        let next = geometry(rows)
        XCTAssertEqual(NativeChatViewport.newestSurvivor(g, next), "m48")
        XCTAssertEqual(NativeChatViewport.nearestSurvivor(of: "m20", g, next), "m19")
        XCTAssertEqual(NativeChatViewport.nearestSurvivor(of: "gone", g, next), "m48")
    }
}
