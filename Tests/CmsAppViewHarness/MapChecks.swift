import XCTest

/// The `map` block on Apple's map (chrome-extension/docs/architecture/cmsMap.md): the pin tapped is the row picked, a row
/// picked elsewhere is shown on the map, and VoiceOver has every pin by name. The maps need a network; the pins don't.
final class MapChecks: XCTestCase {
    private let app = XCUIApplication()

    private func open(_ how: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--maps"] + how
        app.launch()
        XCTAssertTrue(named("Bay Stores").waitForExistence(timeout: 30), "a pin, by its name")
    }

    private func named(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    private func shot(_ name: String) {
        // The map's own tiles arrive in their own time.
        Thread.sleep(forTimeInterval: 2)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        guard let folder = ProcessInfo.processInfo.environment["CMS_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    func testAPinIsTheRowPickedAndItsCardOpensIt() {
        open()
        XCTAssertTrue(named("Bay Stores, 23 Made Up Street · Done").exists, "with what its colour says")
        XCTAssertTrue(app.staticTexts["1 has no place, so it isn’t on the map."].exists)
        shot("maps")
        named("Bay Stores, 23").tap()
        XCTAssertTrue(app.buttons["Open the job"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Directions"].exists)
        shot("maps-tapped")
        app.buttons["Open the job"].tap()
        XCTAssertTrue(app.staticTexts["Job"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "23 Made Up Street")).firstMatch.exists)
    }

    func testClosingTheCardLetsTheRowGo() {
        open()
        named("Bay Stores, 23").tap()
        XCTAssertTrue(app.buttons["Open the job"].waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open the job"].waitForNonExistence(timeout: 5))
    }

    func testARowPickedElsewhereIsShown() {
        open()
        let next = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "next")).firstMatch
        for _ in 0..<4 where !next.isHittable { app.swipeUp(velocity: .slow) }
        next.tap()
        XCTAssertTrue(app.buttons["Open the job"].waitForExistence(timeout: 5), "the first row, which stood in a group")
        XCTAssertTrue(app.staticTexts["Harbour Cafe"].exists)
        shot("maps-picked-elsewhere")
    }

    /// A finger that starts on a map scrolls the page past it, so nobody is stuck on one.
    func testOnePlaceARoundAndAWalk() {
        open()
        let page = app.windows.firstMatch
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)), withVelocity: .slow, thenHoldForDuration: 0.3)
        shot("maps-place-round")
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["A walk"].isHittable, "the heading at the end of the page, past the other maps")
        XCTAssertTrue(named("Cliff walk, Start").exists)
        XCTAssertTrue(app.staticTexts["2.2 km · 54 min"].exists)
        shot("maps-walk")
    }

    func testAtTheLargestText() {
        open(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        named("Bay Stores, 23").tap()
        XCTAssertTrue(app.buttons["Open the job"].waitForExistence(timeout: 5))
        shot("maps-largest")
        for _ in 0..<4 where !app.buttons["Directions"].isHittable { app.swipeUp(velocity: .slow) }
        shot("maps-largest-card")
    }
}
