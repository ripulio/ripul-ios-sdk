import XCTest

/// Light, Dark or Automatic, on a site that starts light (cmsColorMode.md). Offline: every answer is the app's own.
///
/// Run it on a phone that is dark and on one that is light, saying which: `xcrun simctl ui <udid> appearance dark`,
/// then `TEST_RUNNER_LOOK=dark`. (`XCUIDevice.appearance` does nothing on iOS 27.0's simulator.)
final class AppearanceChecks: XCTestCase {
    private let app = XCUIApplication()
    private let phoneIsDark = ProcessInfo.processInfo.environment["LOOK"] == "dark"

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testAPersonChoosesLightDarkOrAsTheirPhoneIs() {
        open("--fresh")
        expect(dark: false, "light to start with, whatever the phone is")
        openTheSetting()
        XCTAssertTrue(choice("Light").isSelected, "what the site starts in is the one in use")
        shot("1-starts-light")
        let place = choice("Dark").frame

        choose("Dark", at: place)
        expect(dark: true, "dark")
        shot("2-dark")
        expectSheet(dark: true)

        // Straight after Dark: a sheet takes the last mode its window was given, and could stay dark on a light phone.
        choose("Automatic", at: place)
        expect(dark: phoneIsDark, "as the phone is")
        shot("3-automatic")
        expectSheet(dark: phoneIsDark)

        choose("Light", at: place)
        expect(dark: false, "light again")
        shot("4-light")
        expectSheet(dark: false)

        choose("Automatic", at: place)
        expect(dark: phoneIsDark, "and as the phone is, after Light")
        expectSheet(dark: phoneIsDark)
    }

    func testTheChoiceIsKept() {
        open("--fresh")
        openTheSetting()
        press("Dark")
        expect(dark: true, "dark")
        app.terminate()
        open()
        expect(dark: true, "dark from the start")
        shot("5-kept")
    }

    private func open(_ more: String...) {
        app.launchArguments = ["--presentations", "--appearance"] + more
        app.launch()
        XCTAssertTrue(app.staticTexts["Welcome"].firstMatch.waitForExistence(timeout: 15))
    }

    /// Two pages in, and down one of them: what a page built again from its start would lose.
    private func openTheSetting() {
        app.tabBars.buttons["Settings"].firstMatch.tap()
        let way = app.buttons["On this phone"].firstMatch
        XCTAssertTrue(way.waitForExistence(timeout: 5))
        way.tap()
        XCTAssertTrue(app.staticTexts["Setting 1"].firstMatch.waitForExistence(timeout: 5))
        // Clear of the tab bar, with the row under it in sight as well.
        for _ in 0..<14 where !(choice("Dark").exists && choice("Dark").frame.maxY < app.frame.height * 0.66) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.7))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertLessThan(choice("Dark").frame.maxY, app.frame.height * 0.66)
    }

    /// Where it is on the screen, and not by asking whether it can be pressed: iOS 27.0 goes on giving SwiftUI's rows
    /// the places they had before the page was scrolled, and takes one of them to be over it.
    private func press(_ name: String) { choice(name).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }

    /// The row under the setting, which opens a form as a sheet.
    private func tapTheRowBelow() {
        choice("Light").coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 112)).tap()
    }

    private func choice(_ name: String) -> XCUIElement { app.segmentedControls.buttons[name].firstMatch }

    /// Picks one, and sees that the page is the one that was there, where it was.
    private func choose(_ name: String, at place: CGRect) {
        press(name)
        sleep(1)
        XCTAssertTrue(choice(name).isSelected, name)
        XCTAssertEqual(choice("Dark").frame, place, "the page is where it was after \(name), and not one built again")
        XCTAssertTrue(app.navigationBars["On this phone"].exists)
    }

    private func expectSheet(dark: Bool) {
        tapTheRowBelow()
        XCTAssertTrue(app.staticTexts["Words"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        let seen = brightness(at: CGPoint(x: 0.12, y: 0.62))
        shot("sheet-\(dark ? "dark" : "light")")
        XCTAssertTrue(dark ? seen < 0.35 : seen > 0.7, "what opens over the page is \(dark ? "dark" : "light") too: \(seen)")
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Cancel'}")).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()
        XCTAssertTrue(app.staticTexts["Words"].firstMatch.waitForNonExistence(timeout: 5))
    }

    private func expect(dark: Bool, _ why: String) {
        sleep(1)
        let seen = brightness(at: CGPoint(x: 0.004, y: 0.5))
        XCTAssertTrue(dark ? seen < 0.3 : seen > 0.7, "\(why): \(seen)")
    }

    /// Of one spot of the screen, 0 to 1. The page has nothing drawn on it at its left edge.
    private func brightness(at spot: CGPoint) -> CGFloat {
        guard let whole = XCUIScreen.main.screenshot().image.cgImage else { return -1 }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let one = whole.cropping(to: CGRect(x: Int(spot.x * CGFloat(whole.width)) + 1, y: Int(spot.y * CGFloat(whole.height)), width: 1, height: 1)),
              let ground = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        ground.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGFloat(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 765
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
