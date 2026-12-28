import XCTest

/// What the KPI Strip, Page tabs and the Calendar Strip took over from blocks an iPhone never drew
/// (chrome-extension/docs/architecture/cmsFiguresAndTabs.md): a figure's change and goal, a tab that shows another page, and
/// what's on written under each day.
final class FigureChecks: XCTestCase {
    private let app = XCUIApplication()

    private func open(_ how: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--figures"] + how
        app.launch()
        XCTAssertTrue(app.staticTexts["The lift is back on Thursday"].waitForExistence(timeout: 30), "the first tab's page")
    }

    private func any(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        guard let folder = ProcessInfo.processInfo.environment["CMS_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    func testAFigureSaysItsChangeAndHowCloseItsGoalIs() {
        open()
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "+18%")).count, 3, "in the strip, the tiles and the band")
        XCTAssertTrue(app.staticTexts["+75%"].firstMatch.exists, "worked out from the number before")
        XCTAssertTrue(app.staticTexts["+12%"].firstMatch.exists, "as it was written")
        XCTAssertEqual(any("Tickets this week: of the target").value as? String, "80%")
        XCTAssertEqual(any("Tours: Goal 120").value as? String, "107%")
        shot("figures")
    }

    func testATabShowsAnotherPageOfTheSite() {
        open()
        XCTAssertFalse(app.buttons["Gone"].exists, "a page that is gone has no tab")
        let diary = app.buttons["Diary"].firstMatch
        for _ in 0..<4 where !diary.isHittable { app.swipeUp() }
        diary.tap()
        XCTAssertTrue(app.staticTexts["Under the month"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["The lift is back on Thursday"].exists)
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["The lift is back on Thursday"].waitForExistence(timeout: 10))
    }

    func testADayHasWhatIsOnWrittenUnderIt() {
        open()
        let diary = app.buttons["Diary"].firstMatch
        for _ in 0..<4 where !diary.isHittable { app.swipeUp() }
        diary.tap()
        XCTAssertTrue(app.staticTexts["Under the month"].waitForExistence(timeout: 10))
        let day = app.buttons.matching(NSPredicate(format: "value CONTAINS %@", "School visit, Key handover, 2 more")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10), "VoiceOver has the names after the date")
        for _ in 0..<3 where !app.staticTexts["Under the month"].isHittable { app.swipeUp() }
        shot("diary")
    }

    /// On a simulator set to dark (`xcrun simctl ui <udid> appearance dark`) these are the pictures to look at.
    func testAsTheDeviceIsSet() {
        open()
        shot("figures-device")
        let diary = app.buttons["Diary"].firstMatch
        for _ in 0..<4 where !diary.isHittable { app.swipeUp() }
        diary.tap()
        XCTAssertTrue(app.staticTexts["Under the month"].waitForExistence(timeout: 10))
        for _ in 0..<3 where !app.staticTexts["Under the month"].isHittable { app.swipeUp() }
        XCTAssertFalse(any("Pick a date").exists, "a calendar told to hide its dates' words does")
        shot("diary-device")
    }
}
