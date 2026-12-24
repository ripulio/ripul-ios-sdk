import XCTest

/// Record navigators on a phone (Diary.json's Weeks): one that hides, and one with its arrows at the two ends.
final class NavigatorChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--calendar"]
        app.launch()
        XCTAssertTrue(app.buttons["Weeks"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Weeks"].firstMatch.tap()
    }

    /// Until 24 December 2026 one that hides (`hideWhenTrivial`) never asked for its records, so nothing on the page did.
    func testOneThatHidesStillChoosesTheRecordAndLeavesNoGap() {
        XCTAssertTrue(app.staticTexts["Weeks of Ada"].waitForExistence(timeout: 10), "the one record there is, though nothing is shown to choose it")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Choose record'")).count, 1, "only the weeks'")
        let gaps = zip(["Above", "Weeks of Ada"], ["Weeks of Ada", "Below"]).map { app.staticTexts[$1].frame.minY - app.staticTexts[$0].frame.maxY }
        XCTAssertEqual(gaps[0], gaps[1], accuracy: 1, "the hidden one is between the first two")
    }

    func testTheArrowsAreAtTheTwoEndsAndTheRecordBetweenThem() {
        XCTAssertTrue(app.staticTexts["Tours on 8 – 14 June"].waitForExistence(timeout: 10), "it opens on the week under way")
        let back = app.buttons["Previous record"], on = app.buttons["Next record"], which = app.buttons["Choose record"], page = app.windows.firstMatch.frame
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "navigator-spread"
        picture.lifetime = .keepAlways
        add(picture)
        XCTAssertEqual(back.frame.minX, page.maxX - on.frame.maxX, accuracy: 2)
        XCTAssertLessThan(back.frame.minX, 40)
        XCTAssertEqual(which.frame.midX, page.midX, accuracy: 2)
        XCTAssertEqual(back.frame.midY, which.frame.midY, accuracy: 2, "all in one row")
        back.tap()
        XCTAssertTrue(app.staticTexts["Tours on 1 – 7 June"].waitForExistence(timeout: 5))
        XCTAssertFalse(back.isEnabled)
    }

    /// Until 24 December 2026 a day chosen halfway down a small phone opened a popover too short for its calendar.
    func testADaysCalendarIsWholeWhereverItsFieldIs() {
        let plan = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Plan a round'")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        plan.tap()
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Day, '")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(day.frame.minY, app.frame.height * 0.35, "it is halfway down")
        day.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        usleep(700_000)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "navigator-day"
        picture.lifetime = .keepAlways
        add(picture)
        let calendar = app.datePickers.firstMatch
        XCTAssertGreaterThanOrEqual(done.frame.minY, calendar.frame.maxY, "calendar \(calendar.frame), done \(done.frame), field \(day.frame)")
        XCTAssertLessThanOrEqual(done.frame.maxY, app.frame.maxY - 20)
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }
}
