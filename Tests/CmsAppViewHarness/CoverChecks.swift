import XCTest

/// What is laid over a site's page is pressed, and what is behind it isn't.
///
/// From 21 to 26 December 2026 every page at rest was handed its touches without SwiftUI being asked what was there
/// (`CoastScrollTouchFastPath`), and the chat's button and the bar for several rows heard nothing. A site's app has no such
/// shortcut now. Ripul's own has, and steps aside there for what is drawn over a page.
class CoverChecks: XCTestCase {
    private let app = XCUIApplication()
    var how: [String] { [] }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--covers"] + how
        app.launch()
        XCTAssertTrue(app.buttons["Ask the guide"].firstMatch.waitForExistence(timeout: 30))
    }

    private func any(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testTheFloatingChatOpens() {
        app.buttons["Ask the guide"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Here to help"].waitForExistence(timeout: 8), "the chat, over the page")
        shot("covers-chat")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Here to help"].waitForNonExistence(timeout: 5))
    }

    func testTheBarForSeveralRowsIsPressed() {
        app.buttons["Choose several"].firstMatch.tap()
        any("Atlas").tap()
        let remove = app.buttons["Remove (1)"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "the bar, over the page")
        shot("covers-bar")
        remove.tap()
        XCTAssertTrue(any("Remove 1 tour?").waitForExistence(timeout: 5), "it asks first")
        shot("covers-bar-asks")
    }

    /// The round button is on the page after this one: a page keeps the room under it clear, and what is laid over a page in
    /// that room was never passed over.
    func testADaysPanelAndTheRoundButtonArePressed() {
        openToday()
        shot("covers-day")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.93)).tap()
        XCTAssertTrue(any("On this day").waitForNonExistence(timeout: 5), "a tap beside it")
        openToday()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Poster")).firstMatch.tap()
        XCTAssertTrue(any("The tour's own page").waitForExistence(timeout: 5), "a tap on one of its rows")
        app.buttons["Add"].firstMatch.tap()
        XCTAssertTrue(any("A room of its own").waitForExistence(timeout: 5), "the round button")
    }

    private func openToday() {
        let day = Date().formatted(.dateTime.day())
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label == %@", Date().formatted(.dateTime.day().month(.wide)), day)).firstMatch.tap()
        XCTAssertTrue(any("On this day").waitForExistence(timeout: 5))
    }
}

/// The same as in Ripul's own app.
final class CoverChecksWithTheShortcut: CoverChecks { override var how: [String] { ["--touch-shortcut"] } }
