import XCTest

/// The system's sign-in sheet, and what a website can do in it.
final class WebSignInUITests: XCTestCase {
    private var app: XCUIApplication!

    /// A sign-in in a second window, as Google's is, and back to the app with what it brought.
    func testASecondWindowTellsTheFirst() {
        launch("popup")
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.buttons["Continue with pretend Google"].waitForExistence(timeout: 20))
        shot("web-1-first")
        page.buttons["Continue with pretend Google"].tap()
        let allow = app.webViews.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "the second window")
        shot("web-2-second")
        // By its place: with the first window behind it, nothing in it counts as there to be pressed.
        sleep(1)
        allow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        shot("web-3-told")
        let answer = app.staticTexts["WebSignIn.answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'code=rsc_pretend'"), object: answer)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 10), .completed, answer.label)
    }

    /// Looking only: the real page with Google's own button, and what a press on it opens.
    func testLookAtARealOne() throws {
        guard let address = Bundle(for: Self.self).object(forInfoDictionaryKey: "WEB_SIGN_IN_ADDRESS") as? String, address.hasPrefix("https") else { throw XCTSkip("no address given") }
        launch(address)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20))
        sleep(8)
        shot("real-1-page")
        print("SEEN", app.webViews.firstMatch.debugDescription.prefix(6000))
        let google = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'with Google'")).firstMatch
        guard google.waitForExistence(timeout: 10) else { return }
        // By its place: Google draws it in a frame of its own.
        google.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(8)
        shot("real-2-after")
        print("SEEN AFTER", app.debugDescription.prefix(6000))
    }

    private func launch(_ address: String) {
        app = XCUIApplication()
        app.launchArguments = ["--web-sign-in", address]
        app.launch()
        app.buttons["WebSignIn.open"].tap()
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
