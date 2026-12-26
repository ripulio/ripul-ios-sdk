import XCTest

/// The blocks of a page that are drawn above the renderer (docs/modules.md): a site's agent, docked and as the floating
/// button, and an HTML embed. An app that doesn't have them joined shows a gap or a few plain words instead.
final class EmbedChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--embeds"]
        app.launch()
    }

    func testAnEmbedAndASitesAgentAreDrawnInThePage() {
        let words = app.webViews.staticTexts["Dinosaurs are in the east hall"]
        XCTAssertTrue(words.waitForExistence(timeout: 30), "the embed's own page is drawn")
        XCTAssertTrue(app.staticTexts["Talk to the museum"].exists, "the docked chat's title")
        XCTAssertFalse(app.staticTexts["This app has no chat to show here"].exists, "the chat is the app's own")
        XCTAssertGreaterThanOrEqual(app.webViews.count, 2, "the embed's and the chat's")
        shot("embeds-page")
    }

    func testTheFloatingButtonOpensTheSitesAgent() {
        let button = app.buttons["Ask the guide"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30))
        button.tap()
        XCTAssertTrue(app.staticTexts["Museum guide"].waitForExistence(timeout: 10), "its title, over the chat")
        XCTAssertTrue(app.staticTexts["Here to help"].exists)
        XCTAssertFalse(app.staticTexts["This app has no chat to show here"].exists)
        shot("embeds-chat")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(button.waitForExistence(timeout: 10), "back on the page")
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["CMS_SHOTS"] ?? NSTemporaryDirectory()).appendingPathComponent(name + ".png"))
    }
}
