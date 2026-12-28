import XCTest

/// Choosing a free time in a form and paying for it before it is saved (chrome-extension/docs/architecture/cmsTimes.md and
/// cmsPayments.md), in a made-up museum.
final class VisitChecks: XCTestCase {
    private let app = XCUIApplication()

    private func open(_ how: [String] = [], largest: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--visits"] + how
            + (largest ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launch()
        let book = app.buttons["Book a tour"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 30))
        book.tap()
        if !largest { XCTAssertTrue(any("Choose “Which tour?” first").waitForExistence(timeout: 10), "no times until the tour is chosen") }
        XCTAssertTrue(any("Behind the scenes").waitForExistence(timeout: 10))
        any("Behind the scenes").tap()
        if largest {
            shot("visit-largest")
            for _ in 0..<4 where !time("09:00").exists { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(time("09:00").waitForExistence(timeout: 10))
    }

    private var save: XCUIElement { app.buttons.matching(identifier: "Cms.recordForm.save").firstMatch }
    private var pretend: XCUIElement { app.buttons["Pretend to pay £42.00"].firstMatch }
    private func inSight(_ it: XCUIElement) -> Bool { app.frame.insetBy(dx: 0, dy: 34).contains(it.frame) }

    private func any(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
    private func time(_ at: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", at)).firstMatch }
    private func reach(_ it: XCUIElement) { for _ in 0..<5 where !it.isHittable { app.swipeUp(velocity: .slow) } }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        guard let folder = ProcessInfo.processInfo.environment["CMS_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private func name(_ who: String) {
        let field = app.textFields.firstMatch
        reach(field)
        field.tap()
        field.typeText(who + "\n")
    }

    func testATimeIsChosenPaidForAndBooked() {
        open()
        reach(time("14:00"))
        shot("visit-times")
        time("14:00").tap()
        XCTAssertTrue(time("14:00").isSelected)
        XCTAssertTrue(any(", 14:00, until 15:00").waitForExistence(timeout: 5), "what was chosen, in words")
        name("Ada")
        shot("visit-chosen")
        save.tap()
        let pay = pretend
        XCTAssertTrue(pay.waitForExistence(timeout: 10), "in front of the form, with what it is for")
        XCTAssertTrue(any("A tour for Ada").exists)
        XCTAssertTrue(any("2 × Guidebook").exists)
        Thread.sleep(forTimeInterval: 0.6)
        shot("visit-pay")
        pay.tap()
        XCTAssertTrue(app.staticTexts["A tour for Ada"].waitForExistence(timeout: 15), "saved, and its list read again")
        XCTAssertFalse(pay.exists)
        Thread.sleep(forTimeInterval: 1)
        shot("visit-booked")
    }

    func testClosingThePaymentSavesNothing() {
        open()
        time("09:30").tap()
        name("Ada")
        save.tap()
        XCTAssertTrue(app.buttons["Close without paying"].waitForExistence(timeout: 10))
        app.buttons["Close without paying"].tap()
        let said = any("You haven’t paid, so nothing was saved.")
        XCTAssertTrue(said.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(inSight(said), "brought into view, wherever the form was")
        XCTAssertTrue(save.isEnabled, "the form is as it was, to try again")
    }

    func testATimeSomebodyElseTookIsTakenAwayAndSaid() {
        open(["--taken"])
        time("09:30").tap()
        name("Ada")
        save.tap()
        let said = any("That time has gone. Choose another.")
        XCTAssertTrue(said.waitForExistence(timeout: 10), "said with the times")
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(inSight(said), "and in sight")
        XCTAssertFalse(time("09:30").exists, "it isn't offered any more")
        save.tap()
        XCTAssertFalse(pretend.waitForExistence(timeout: 2), "nothing is paid for until another is chosen")
        shot("visit-taken")
        time("10:00").tap()
        XCTAssertFalse(said.exists)
        save.tap()
        XCTAssertTrue(pretend.waitForExistence(timeout: 10), "and what was typed is still there")
    }

    func testInDarkAndAtTheLargestText() {
        open(["--dark"])
        reach(time("14:00"))
        time("14:00").tap()
        name("Ada")
        shot("visit-dark")
        save.tap()
        XCTAssertTrue(pretend.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.6)
        shot("visit-pay-dark")
        app.terminate()
        open(largest: true)
        reach(time("14:00"))
        time("14:00").tap()
        shot("visit-largest-times")
        name("Ada")
        save.tap()
        XCTAssertTrue(pretend.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.6)
        shot("visit-pay-largest")
        reach(pretend)
        XCTAssertTrue(pretend.isHittable, "the button can be reached at the largest text")
    }

    func testAnotherWeekAndOnePersonsTimes() {
        open()
        app.buttons["Later days"].firstMatch.tap()
        app.buttons["Later days"].firstMatch.tap()
        XCTAssertTrue(time("09:00").waitForExistence(timeout: 10), "a fortnight on, asked for as it is turned to")
        app.buttons["Earlier days"].firstMatch.tap()
        app.buttons["Earlier days"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Earlier days"].firstMatch.isEnabled, "nothing before today")
        shot("visit-week")
    }
}
