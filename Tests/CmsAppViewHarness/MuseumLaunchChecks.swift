import XCTest

final class MuseumLaunchChecks: XCTestCase {
    private let app = XCUIApplication()

    private func label(_ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", text)).firstMatch
    }

    func testGalleryCompositionAndOrderPictures() {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--gallery"]
        app.launch()
        for text in ["Print orders", "West hall", "Open", "Curated by North Gallery", "Fallback"] {
            XCTAssertTrue(label(text).waitForExistence(timeout: 8), text)
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format:"label CONTAINS %@", "Poster")).firstMatch.waitForExistence(timeout: 5))
        let summary = app.buttons["All 2 prints"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        capture("gallery-badges")
        // The paged calendar combines the day markers in the accessibility tree.
        // Tap the visible Monday-first cell relative to the preceding fixture row.
        let column = (Calendar.current.component(.weekday, from: Date()) + 5) % 7
        let width = app.frame.width
        let x = 26 + (CGFloat(column) + 0.5) * (width - 52) / 7
        let y = summary.frame.midY + 91
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
        XCTAssertTrue(label("Order details").waitForExistence(timeout: 5))
        capture("gallery-tiles")
    }

    func testDefaultMuseumTitleAndOptOut() {
        for mode in ["--inherit", "--opt-out"] {
            app.launchArguments = ["--presentations", "--gallery", mode]
            app.launch()
            XCTAssertTrue(label("Print orders").waitForExistence(timeout: 8))
            XCTAssertEqual(label("Museum").exists, mode == "--inherit")
            capture("gallery" + mode)
            app.terminate()
        }
    }

    func testWingRowsCrossVirtualThresholdAndChildDisclosureStillWorks() {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--rooms"]
        app.launch()
        let closeWing = app.buttons["Close wing"].firstMatch
        let openWing = app.buttons["Open wing"].firstMatch
        let maps = app.buttons["Show maps"].firstMatch
        XCTAssertTrue(closeWing.waitForExistence(timeout: 8))
        XCTAssertTrue(maps.waitForExistence(timeout: 3))
        let y = maps.frame.midY
        capture("wing-open")
        closeWing.tap()
        XCTAssertTrue(openWing.waitForExistence(timeout: 4))
        XCTAssertFalse(label("Portrait 1").exists)
        XCTAssertLessThan(maps.frame.midY, y - 80)
        capture("wing-closed")
        maps.tap()
        XCTAssertTrue(label("Northern atlas").waitForExistence(timeout: 4))
        capture("wing-child")
        app.buttons["Hide maps"].firstMatch.tap()
        XCTAssertTrue(maps.waitForExistence(timeout: 4))
        XCTAssertFalse(label("Northern atlas").exists)
        openWing.tap()
        XCTAssertTrue(closeWing.waitForExistence(timeout: 4))
        XCTAssertTrue(label("Portrait 1").exists)
        XCTAssertEqual(maps.frame.midY, y, accuracy: 2)
    }

    func testLargePinnedGalleryScrollsAwayWithoutLosingControls() {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--rooms", "--large-header"]
        app.launch()
        let guide = app.buttons["Gallery guide"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 8))
        let wing = app.buttons["Close wing"].firstMatch
        XCTAssertTrue(wing.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(wing.frame.minY, app.frame.height * 0.4)
        capture("large-header-start")
        app.swipeUp()
        XCTAssertFalse(guide.isHittable)
        let last = label("Study 16")
        for _ in 0..<6 where !last.isHittable { app.swipeUp() }
        XCTAssertTrue(last.isHittable)
        XCTAssertFalse(guide.isHittable)
        capture("large-header-end")
        for _ in 0..<6 where !guide.isHittable { app.swipeDown() }
        XCTAssertTrue(guide.isHittable)
        guide.tap()
        XCTAssertTrue(label("Guide settings").waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
    }

    func testLaterTallerRowsExtendThePageBeyondTheInitialEstimate() {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--rooms", "--large-header", "--tall-tail"]
        app.launch()
        let first = app.buttons["Close wing"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        let last = label("Display case 32")
        XCTAssertFalse(last.isHittable)
        for _ in 0..<10 where !last.isHittable { app.swipeUp() }
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.frame.maxY)
        capture("museum-tail")
        for _ in 0..<10 where !first.isHittable { app.swipeDown() }
        XCTAssertTrue(first.isHittable)
        first.tap()
        XCTAssertTrue(app.buttons["Open wing"].firstMatch.waitForExistence(timeout: 4))
        for _ in 0..<10 where !last.isHittable { app.swipeUp() }
        XCTAssertTrue(last.isHittable)
        capture("museum-tail-folded")
    }

    func testProtectedSettingsCancelAndFreshReadAfterSave() {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--rooms"]
        app.launch()
        let guide = app.buttons["Gallery guide"].firstMatch
        let option = app.switches["Audio guide"].firstMatch
        let save = app.buttons["Save"].firstMatch
        func open(_ expected: String) {
            XCTAssertTrue(guide.waitForExistence(timeout: 6))
            guide.tap()
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            XCTAssertEqual(option.value as? String, expected)
            XCTAssertTrue(app.secureTextFields.firstMatch.exists)
            XCTAssertFalse(save.isEnabled)
        }
        func enableGuide() {
            // SwiftUI exposes the full form row as the switch. Its centre
            // is dead space between the label and the trailing control.
            option.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.5)).tap()
            let changed = expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: option)
            wait(for: [changed], timeout: 4)
            XCTAssertTrue(save.isEnabled)
            XCTAssertTrue(save.isHittable)
        }
        func finish(_ button: XCUIElement) {
            button.tap()
            let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: option)
            wait(for: [closed], timeout: 5)
        }
        open("0")
        enableGuide()
        finish(app.buttons["Cancel"].firstMatch)
        open("0")
        enableGuide()
        finish(save)
        open("1")
        finish(app.buttons["Cancel"].firstMatch)
    }

    func testColdCardsKeepTheirGeometryAndReopenWithOnlyAllowedPreview() {
        continueAfterFailure = false
        app.launchArguments = ["--launch-museum"]
        app.launch()
        let footer = label("Visitor information")
        XCTAssertTrue(footer.waitForExistence(timeout: 8))
        XCTAssertTrue(app.tabBars.buttons["Visit"].firstMatch.exists)
        XCTAssertFalse(label("New prints 8").exists)
        let initial = footer.frame.minY
        capture("museum-loading")
        app.buttons["Release responses"].tap()
        XCTAssertTrue(label("Open rooms 12").waitForExistence(timeout: 5))
        XCTAssertTrue(label("New prints 8").exists)
        XCTAssertTrue(label("Guided tours 4").exists)
        capture("museum-loaded")
        XCTAssertEqual(footer.frame.minY, initial, accuracy: 1)
        app.terminate()
        app.launch()
        XCTAssertTrue(label("Guided tours 4").waitForExistence(timeout: 6))
        XCTAssertFalse(label("New prints 8").exists)
        XCTAssertFalse(label("Open rooms 12").exists)
        capture("museum-return")
        app.buttons["Release responses"].tap()
        XCTAssertTrue(label("New prints 8").waitForExistence(timeout: 6))
        XCTAssertEqual(footer.frame.minY, initial, accuracy: 1)
    }
}
