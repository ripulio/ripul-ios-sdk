import XCTest

/// The centre disc is a touch overlay. Tap its screen position so the tests
/// exercise the real gesture recognizers, including when the slot is selected.
final class FeatureTabChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(feature: Bool = true, restore: Bool = false) {
        app.launchArguments = ["--presentations"] + (feature ? ["--feature-tab"] : []) + (restore ? ["--restore-tab"] : [])
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(collection.waitForExistence(timeout: 6))
    }

    private var tabs: XCUIElementQuery { app.tabBars.firstMatch.buttons }
    private var visit: XCUIElement { tabs["Visit"].firstMatch }
    private var collection: XCUIElement { tabs["Collection"].firstMatch }
    private var tour: XCUIElement { tabs.element(boundBy: 2) }

    private func disc(index: Int = 2) -> XCUICoordinate {
        let slot = tabs.element(boundBy: index)
        XCTAssertTrue(slot.waitForExistence(timeout: 4))
        return slot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    private func expectCount(_ page: String, _ count: Int) {
        let label = app.staticTexts["\(page) count \(count)"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        XCTAssertTrue(label.isHittable)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.navigationBars["Fallback action"].exists)
    }

    private func assertTourRoot(count: Int = 0) {
        expectCount("Tour", count)
        let bar = app.navigationBars["Guided tour"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 3))
        XCTAssertFalse(bar.buttons.firstMatch.exists)
        XCTAssertTrue(tour.isSelected)
        XCTAssertFalse(collection.isSelected)
        XCTAssertFalse(visit.isSelected)
        let content = app.staticTexts["Tour count \(count)"].firstMatch
        XCTAssertGreaterThanOrEqual(content.frame.minY, bar.frame.maxY - 1)
    }

    func testDiscSelectsRootAndDeepLinkDoesNotPush() {
        launch()
        expectCount("Visit", 0)
        collection.tap()
        expectCount("Collection", 0)
        XCTAssertTrue(collection.isSelected)
        capture("feature-collection")
        disc().tap()
        assertTourRoot()
        capture("feature-tour")
        collection.tap()
        expectCount("Collection", 0)
        XCTAssertTrue(collection.isSelected)
        XCTAssertFalse(app.navigationBars.buttons.firstMatch.exists)
        visit.tap()
        app.buttons["Open tour"].firstMatch.tap()
        assertTourRoot()
        capture("feature-link")
        visit.tap()
        expectCount("Visit", 0)
        XCTAssertTrue(visit.isSelected)
    }

    func testFeatureHiddenPushThenBackStillSelectsEveryTab() {
        launch()
        collection.tap()
        expectCount("Collection", 0)
        disc().tap()
        assertTourRoot()
        app.buttons["View map"].firstMatch.tap()
        let back = app.navigationBars["Floor plan"].buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertFalse(collection.exists && collection.isHittable)
        capture("feature-hidden-map")
        back.tap()
        assertTourRoot()
        for name in ["Collection", "Visit", "Shop", "About"] {
            let tab = tabs[name].firstMatch
            tab.tap()
            expectCount(name, 0)
            XCTAssertTrue(tab.isSelected)
            XCTAssertFalse(tour.isSelected)
            capture("feature-after-map-\(name)")
        }
        disc().tap()
        assertTourRoot()
        capture("feature-after-map-tour")
    }

    func testFeatureRetapPopsThenScrollsToTop() {
        launch()
        expectCount("Visit", 0)
        disc().tap()
        assertTourRoot()
        app.buttons["See stop"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Tour stop"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.exists)
        capture("feature-detail")
        disc().tap()
        assertTourRoot()
        app.swipeUp()
        let top = app.staticTexts["Tour count 0"].firstMatch
        XCTAssertFalse(top.exists && top.isHittable)
        disc().tap()
        let scrolled = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: top)
        wait(for: [scrolled], timeout: 4)
        assertTourRoot()
        capture("feature-retap")
    }

    func testHoldFromEveryTabRunsOnceWithoutSelectingOrPushing() {
        launch()
        expectCount("Visit", 0)
        let centre = disc()
        centre.press(forDuration: 0.1, thenDragTo: centre.withOffset(CGVector(dx: 0, dy: -112)),
                     withVelocity: .fast, thenHoldForDuration: 0.85)
        expectCount("Visit", 0)
        disc().press(forDuration: 1.15)
        expectCount("Visit", 1)
        XCTAssertTrue(visit.isSelected)
        capture("feature-hold-visit")
        collection.tap()
        expectCount("Collection", 1)
        disc().press(forDuration: 1.15)
        expectCount("Collection", 2)
        XCTAssertTrue(collection.isSelected)
        capture("feature-hold-collection")
        disc().tap()
        assertTourRoot(count: 2)
        disc().press(forDuration: 1.15)
        assertTourRoot(count: 3)
        capture("feature-hold-tour")
    }

    func testRelaunchRestoresFeatureAndFallsBackWhenRemoved() {
        launch()
        expectCount("Visit", 0)
        disc().tap()
        assertTourRoot()
        app.terminate()
        launch(restore: true)
        assertTourRoot()
        capture("feature-restored")
        app.terminate()
        launch(feature: false, restore: true)
        XCTAssertTrue(app.buttons["Open gallery"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(visit.isSelected)
    }

    func testActionOnlyDiscStillPushesOnTheCurrentStack() {
        launch(feature: false)
        collection.tap()
        XCTAssertTrue(app.staticTexts["Exhibit 1"].firstMatch.waitForExistence(timeout: 5))
        disc(index: 1).tap()
        XCTAssertTrue(app.staticTexts["Departures 0"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(collection.isSelected)
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        capture("feature-action-only")
        back.tap()
        XCTAssertTrue(app.staticTexts["Exhibit 1"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(collection.isSelected)
    }
}
