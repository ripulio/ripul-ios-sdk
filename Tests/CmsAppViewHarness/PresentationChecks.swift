import XCTest

/// Run only this class for the offline fixture. Every action and reply is local.
final class PresentationChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--presentations"]
        app.launch()
        XCTAssertTrue(app.buttons["Open gallery"].firstMatch.waitForExistence(timeout: 10))
    }

    // The native tab bar exposes the authored title on the button. Its
    // SwiftUI label's identifier can be absent from the system hierarchy.
    private var collectionTab: XCUIElement { app.tabBars.buttons["Collection"].firstMatch }

    private func waitForTap(_ element: XCUIElement, timeout: TimeInterval = 5) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout))
        let ready = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: element)
        wait(for: [ready], timeout: timeout)
    }

    private func openGallery() {
        app.buttons["Open gallery"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Departures 0"].firstMatch.waitForExistence(timeout: 4))
        waitForTap(collectionTab)
    }

    private func review(_ action: String, expecting status: String) {
        app.buttons["Review booking"].firstMatch.tap()
        let submit = app.buttons["Submit booking"].firstMatch
        waitForTap(submit)
        XCTAssertTrue(submit.isEnabled, "A pending booking can be submitted without edits")
        XCTAssertTrue(app.buttons["Reopen booking"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Remove booking"].firstMatch.exists)
        capture("review-" + status)
        let button = app.buttons[action].firstMatch
        button.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        button.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons[action].tap()
        XCTAssertTrue(app.staticTexts["Status " + status].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.exists)
    }

    func testReviewSubmitsUntouchedRecord() { review("Submit booking", expecting: "Submitted") }
    func testReviewUndoIsExplicitAndDismisses() { review("Reopen booking", expecting: "Open") }
    func testReviewDeletesOnlyAfterConfirmation() { review("Remove booking", expecting: "Removed") }

    func testClosingReviewLeavesPendingBookingAvailableToReopen() {
        app.buttons["Review booking"].firstMatch.tap()
        let submit = app.buttons["Submit booking"].firstMatch
        waitForTap(submit)
        let back = app.buttons["Back"].firstMatch
        waitForTap(back)
        back.tap()
        let reopen = app.buttons["Edit booking"].firstMatch
        waitForTap(reopen)
        XCTAssertTrue(app.staticTexts["Status Pending"].firstMatch.exists)
        XCTAssertFalse(submit.exists)
        reopen.tap()
        waitForTap(submit)
        XCTAssertTrue(submit.isEnabled)
        capture("review-reopened")
    }

    /// Looks at once and keeps looking. XCTest's own wait takes its first look a second late (Xcode 27.1), and a
    /// countdown's digit is gone by then.
    private func soon(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return element.exists
    }

    func testFirstRepeatAndDismissedCountdown() {
        let start = app.buttons["Start countdown"].firstMatch
        for attempt in 1...2 {
            start.tap()
            let digit = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["0","1","2","3"])).firstMatch
            XCTAssertTrue(soon(digit, within: 3))
            XCTAssertEqual(digit.label, "3")
            capture("countdown-\(attempt)")
            if attempt == 1 {
                for n in ["2","1"] {
                    let expected = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", n)).firstMatch
                    XCTAssertTrue(soon(expected, within: 2))
                }
            } else { digit.tap() }
            let dismissed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: digit)
            wait(for: [dismissed], timeout: 4)
            XCTAssertTrue(start.waitForExistence(timeout: 4))
        }
    }

    func testCountdownInterruptedAndReopened() {
        app.buttons["Start countdown"].firstMatch.tap()
        let first = app.descendants(matching: .any).matching(NSPredicate(format:"label == '3'")).firstMatch
        XCTAssertTrue(soon(first, within: 4))
        XCUIDevice.shared.press(.home)
        // Require a real interruption before activating. The Home press can
        // return before the simulator finishes its background transition.
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        let start = app.buttons["Start countdown"].firstMatch
        // The launching page can be in the accessibility tree while the
        // resumed countdown still covers it. Wait for the cover to finish.
        let digit = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["0","1","2","3"])).firstMatch
        let dismissed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: digit)
        wait(for: [dismissed], timeout: 6)
        waitForTap(start)
        start.tap()
        XCTAssertTrue(soon(digit, within: 4))
        XCTAssertEqual(digit.label, "3")
        capture("countdown-reopened")
        digit.tap()
        waitForTap(start)
    }

    func testReleaseDragCancelAndOneConfirmedHold() {
        openGallery()
        let finish = app.buttons["Finish visit"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 3))
        capture("gallery")
        finish.tap()
        XCTAssertTrue(app.staticTexts["Departures 0"].firstMatch.exists)
        let middle = finish.coordinate(withNormalizedOffset: CGVector(dx:0.5,dy:0.5))
        middle.press(forDuration: 0.15, thenDragTo: middle.withOffset(CGVector(dx: 0,dy: -110)),
                     withVelocity: .fast, thenHoldForDuration: 1.1)
        XCTAssertTrue(app.staticTexts["Departures 0"].firstMatch.exists)
        finish.press(forDuration: 1.6)
        XCTAssertTrue(app.staticTexts["Departures 1"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Departures 2"].firstMatch.exists)
        capture("completed-once")
    }

    func testChoicesCancelAndNamedConfirmation() {
        openGallery()
        app.buttons["Pick a time"].firstMatch.tap()
        for option in ["Morning · €12.00","Afternoon · €12.00","Cancel"] {
            XCTAssertTrue(app.buttons[option].firstMatch.waitForExistence(timeout: 3))
        }
        capture("choices")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Book visit"].firstMatch.exists)
        app.buttons["Make a reservation"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Book visit"].firstMatch.waitForExistence(timeout: 3))
        capture("confirm")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Details"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Detail"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(collectionTab.exists && collectionTab.isHittable)
        capture("editor")
    }

    func testActionOnlyHiddenPushThenBackPreservesTabsAndDisc() {
        let visit = app.tabBars.buttons["Visit"].firstMatch
        let exhibit = app.staticTexts["Exhibit 1"].firstMatch
        let disc = app.tabBars.firstMatch.buttons.element(boundBy: 1)
        // Each trip hides the bar, then exercises native selection and the overlay.
        for pass in 1...2 {
            waitForTap(collectionTab)
            collectionTab.tap()
            waitForTap(exhibit)
            exhibit.tap()
            let back = app.navigationBars["Detail"].buttons.firstMatch
            waitForTap(back)
            XCTAssertFalse(visit.exists && visit.isHittable)
            capture("legacy-hidden-\(pass)")
            back.tap()
            waitForTap(visit)
            visit.tap()
            waitForTap(app.buttons["Open gallery"].firstMatch)
            XCTAssertTrue(visit.isSelected)
            XCTAssertFalse(collectionTab.isSelected)
            capture("legacy-after-detail-\(pass)")
            disc.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            waitForTap(app.staticTexts["Departures 0"].firstMatch)
            XCTAssertTrue(visit.isSelected)
            XCTAssertFalse(disc.isSelected)
            app.navigationBars["Gallery"].buttons.firstMatch.tap()
            waitForTap(app.buttons["Open gallery"].firstMatch)
        }
    }

    func testSectionedListRecyclesRowsAndNavigates() {
        waitForTap(collectionTab)
        collectionTab.tap()
        let first = app.staticTexts["Exhibit 1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        capture("rows-top")
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(first.exists && first.isHittable)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format:"label BEGINSWITH 'Exhibit '"))
        let visible = rows.allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY > 180 && $0.frame.midY < 600 }
        XCTAssertNotNil(visible)
        capture("rows-scrolled")
        visible?.tap()
        XCTAssertTrue(app.navigationBars["Detail"].firstMatch.waitForExistence(timeout: 4))
    }
}

extension XCTestCase {
    func capture(_ name: String) {
        let image = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let path = ProcessInfo.processInfo.environment["CMS_SHOTS"] {
            try? image.pngRepresentation.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
    }
}
