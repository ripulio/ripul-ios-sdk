import XCTest

/// Pictures of a block's settings and the theme's as a person meets them, for looking at how they look. Each is kept with
/// the run. By name: `-only-testing:CmsAppViewUITests/PanelPictures`.
final class PanelPictures: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait  // a test that failed on its side leaves it there
        app = XCUIApplication()
        app.launchArguments = ["--fresh", "--page", "settings", "--dev-tools"]
        app.launchEnvironment["PLAYGROUND_SITE_KEY"] = ScratchSite.key
    }

    func testLight() { take("light") }

    func testDark() {
        app.launchArguments.append("--dark")
        take("dark")
    }

    /// Beside the page, as on a phone opened out. For a phone wide enough on its side: `PHONE=iPhone-16-Pro-Max`.
    func testBeside() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        start()
        guard app.windows.firstMatch.frame.width > 700 else { throw XCTSkip("too narrow for the settings to stand beside the page") }
        words("Shift timing").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        sleep(1)
        shot("beside-1-card")
        app.buttons["Sites.holder"].firstMatch.tap()
        sleep(1)
        element("Sites.inspector").swipeUp(velocity: .slow)
        shot("beside-2-block")
    }

    func testThemeLight() { theme("light") }

    func testThemeDark() {
        app.launchArguments.append("--dark")
        theme("dark")
    }

    /// The theme's: something picked, all there is to do with it, and its colour everywhere.
    private func theme(_ look: String) {
        app.launchArguments.append("--themed")
        app.launch()
        start()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10))
        element("SiteAppBar.more").tap()
        app.buttons["Theme"].firstMatch.tap()
        words("First card").tap()
        XCTAssertTrue(element("Sites.theme.panel").waitForExistence(timeout: 10))
        sleep(1)
        shot("\(look)-theme-1-picked")
        up()
        shot("\(look)-theme-2-tall")
        if element("Sites.theme.everywhere").exists { element("Sites.theme.everywhere").tap() }
        sleep(1)
        shot("\(look)-theme-3-everywhere")
        element("Sites.theme.panel").swipeUp(velocity: .slow)
        sleep(1)
        shot("\(look)-theme-4-further")
    }

    private func take(_ look: String) {
        app.launch()
        start()
        // One card of a block, low, typed in, and then pulled up.
        // By its place: once the settings are up, the same words are in them too.
        let place = words("Shift timing").frame
        let card = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.midY))
        card.tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        shot("\(look)-1-card")
        card.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "tapped twice, it is typed over")
        sleep(1)
        shot("\(look)-2-typing")
        close()
        // Back at the page's top, where it was: iOS goes on giving the place words had before a page moved.
        app.swipeDown()
        sleep(1)
        card.tap()
        up()
        element("Sites.group.What it does").tap()
        open("Buttons")
        shot("\(look)-3-card-tall")
        // The block it is one of, and the box round it.
        app.buttons["Sites.holder"].firstMatch.tap()
        sleep(1)
        shot("\(look)-4-block")
        for _ in 0..<4 where !element("Sites.group.When it shows").isHittable { element("Sites.inspector").swipeUp(velocity: .slow) }
        element("Sites.group.When it shows").tap()
        element("Sites.group.How it looks").tap()
        element("Sites.inspector").swipeUp(velocity: .slow)
        shot("\(look)-5-box")
        close()
        // A block with figures and numbers, and a list.
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10))
        let figure = words("Earned")
        for _ in 0..<4 where !figure.isHittable { app.swipeUp(velocity: .slow) }
        figure.tap()
        _ = element("Sites.inspector").waitForExistence(timeout: 5)
        up()
        app.buttons["Sites.holder"].firstMatch.tap()
        sleep(1)
        shot("\(look)-6-figures")
        element("Sites.inspector").swipeUp(velocity: .slow)
        shot("\(look)-7-figures-further")
        close()
        let row = words("Support articles")
        for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        _ = element("Sites.inspector").waitForExistence(timeout: 5)
        up()
        shot("\(look)-8-row")
    }

    /// Pulled up by its grip.
    private func up() {
        let grip = element("Sites.grip")
        guard grip.waitForExistence(timeout: 5) else { return }
        let start = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -300)))
        sleep(1)
    }

    private func close() {
        element("SiteAppBar.closeSettings").tap()
        XCTAssertTrue(element("Sites.inspector").waitForNonExistence(timeout: 5))
    }

    private func open(_ name: String) {
        let line = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex.last { $0.isHittable }
        line?.tap()
        sleep(1)
    }

    private func start() {
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Developer tools' AND identifier != 'DevTools'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        card.tap()
        element("DevTools.signIn").tap()
        let enter = app.webViews.buttons["Let me in"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15))
        enter.tap()
        XCTAssertTrue(element("DevTools.edit").waitForExistence(timeout: 15))
        element("DevTools.edit").tap()
        XCTAssertTrue(element("SiteAppBar.use").waitForExistence(timeout: 15))
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func words(_ start: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH[c] %@", start)).firstMatch }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
