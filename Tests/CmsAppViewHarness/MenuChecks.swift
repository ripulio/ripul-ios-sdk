import XCTest

/// A round button's menu in an app of its own (Diary.json's Weeks), where it is iOS that opens it: over the page and the tab
/// bar, at the button. On a phone in Sites it is drawn on that phone (`SitesUITests.testAMenuOpensOnItsPhone`).
final class MenuChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--calendar"]
        app.launch()
        XCTAssertTrue(app.buttons["Weeks"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Weeks"].firstMatch.tap()
    }

    func testARoundButtonsMenuOpensOverTheWholeApp() {
        let add = app.buttons.matching(NSPredicate(format: "label == 'Add'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        let button = add.frame
        add.tap()
        let row = app.buttons["To the tours"].firstMatch, main = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add an entry'")).firstMatch, close = app.buttons["Close menu"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5) && main.exists && close.exists)
        sleep(1)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "menu-in-an-app"
        picture.lifetime = .keepAlways
        add_(picture)
        XCTAssertEqual(close.frame.midX, button.midX, accuracy: 1, "its way out is where the button was")
        XCTAssertEqual(close.frame.midY, button.midY, accuracy: 1)
        XCTAssertLessThan(main.frame.maxY, button.minY, "and the menu over it")
        XCTAssertLessThanOrEqual(main.frame.maxX, app.frame.maxX - 16)
        // Anywhere else puts it away, the tab bar under it too, and nothing there is pressed.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95)).tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Below"].exists, "still the same page")
        add.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        sleep(1)
        row.tap()
        XCTAssertTrue(app.staticTexts["Below"].waitForNonExistence(timeout: 10), "what is chosen is done")
    }

    private func add_(_ picture: XCTAttachment) { add(picture) }
}
