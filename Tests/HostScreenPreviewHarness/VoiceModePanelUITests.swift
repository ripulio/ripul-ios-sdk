import XCTest

final class VoiceModePanelUITests: XCTestCase {
    private func tapCoordinates(of element: XCUIElement, in app: XCUIApplication) {
        let frame = element.frame
        XCTAssertFalse(frame.isEmpty, "Element \(element) has an empty frame")
        // Coordinate taps exercise UIKit's real window hitTest(_:with:) path.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
            .tap()
    }

    func testMinimizedVoiceBarCanOpenSettingsMaximizeAndCloseWhilePassingThroughOutsideTaps() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--voice-mode-panel-ui-tests"]
        app.launch()

        let state = app.staticTexts["voiceModePanelHarness.state"]
        let behind = app.buttons["voiceModePanelHarness.behind"]
        let minimise = app.buttons["VoiceModeOverlay.minimise"]
        let panelWindow = app.windows["VoiceMode.floatingPanelWindow"]
        let expand = panelWindow.buttons["Go Up"]
        let exit = panelWindow.buttons["Close"]
        let settings = panelWindow.buttons["Conversation settings"]
        let settingsDone = app.buttons["VoiceConversationSettings.done"]

        // Starts fullscreen over the app; tapping minimise drops to the floating compact bar.
        XCTAssertTrue(minimise.waitForExistence(timeout: 15))
        tapCoordinates(of: minimise, in: app)

        XCTAssertTrue(expand.waitForExistence(timeout: 5), "Missing expand button. Hierarchy:\n\(app.debugDescription)")
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        XCTAssertTrue(state.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == %@", "compact; behind=0; win=true"), evaluatedWith: state)
        waitForExpectations(timeout: 5)

        // Touches outside the minimized bar pass through to the app underneath.
        tapCoordinates(of: behind, in: app)
        expectation(for: NSPredicate(format: "label == %@", "compact; behind=1; win=true"), evaluatedWith: state)
        waitForExpectations(timeout: 5)

        // Settings button on the minimized bar opens the sheet and its Done button takes touches.
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        tapCoordinates(of: settings, in: app)
        XCTAssertTrue(settingsDone.waitForExistence(timeout: 5), "Settings sheet did not open. Hierarchy:\n\(app.debugDescription)")
        tapCoordinates(of: settingsDone, in: app)
        XCTAssertTrue(expand.waitForExistence(timeout: 5))

        // Maximize button returns to the full-screen overlay.
        tapCoordinates(of: expand, in: app)
        XCTAssertTrue(minimise.waitForExistence(timeout: 5), "Did not return to fullscreen. Hierarchy:\n\(app.debugDescription)")

        // Minimize again, then close from the minimized bar.
        tapCoordinates(of: minimise, in: app)
        XCTAssertTrue(exit.waitForExistence(timeout: 5))
        tapCoordinates(of: exit, in: app)

        expectation(for: NSPredicate(format: "label == %@", "inactive; behind=1; win=false"), evaluatedWith: state)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(exit.exists)

        // App underneath stays interactive after closing.
        tapCoordinates(of: behind, in: app)
        expectation(for: NSPredicate(format: "label == %@", "inactive; behind=2; win=false"), evaluatedWith: state)
        waitForExpectations(timeout: 5)
    }
}
