import XCTest

/// A form that picks events from the calendar on the phone: found while somebody types, sent on, and known the next time.
final class CalendarChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--calendar"]
        app.launch()
        openForm()
    }

    private func label(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    private func button(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
    private var search: XCUIElement { app.textFields["Cms.phoneCalendar.search"].firstMatch }

    private func openForm() {
        XCTAssertTrue(label("From my calendar").waitForExistence(timeout: 20))
        label("From my calendar").tap()
        XCTAssertTrue(label("Pick the tours").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Add from my calendar"].firstMatch.isHittable, "the form says what it is")
    }
    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        if let folder = ProcessInfo.processInfo.environment["CMS_SHOTS"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    /// Until 24 December 2026 what it found was behind the keyboard, on a small phone.
    func testWhatASearchFindsCanBeSeenWhileTyping() throws {
        XCTAssertTrue(label("14 events").waitForExistence(timeout: 5))
        search.tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else { throw XCTSkip("this simulator types with the Mac's keyboard") }
        search.typeText("west school")
        XCTAssertTrue(label("1 event").waitForExistence(timeout: 5))
        let found = button("School visit"), add = button("Add")
        XCTAssertTrue(found.waitForExistence(timeout: 5))
        // The form is still moving when it has found it.
        let deadline = Date().addingTimeInterval(4)
        while found.frame.maxY > min(keyboard.frame.minY, add.frame.minY), Date() < deadline { usleep(200_000) }
        shot("calendar-search")
        XCTAssertLessThanOrEqual(found.frame.maxY, min(keyboard.frame.minY, add.frame.minY),
                                 "found \(found.frame), typed in \(search.frame), add \(add.frame), keyboard \(keyboard.frame)")
        XCTAssertGreaterThan(found.frame.minY, search.frame.maxY)
        found.tap()
        XCTAssertTrue(button("Add 1 tours").waitForExistence(timeout: 5))
    }

    /// The button at a form's foot stays above the keyboard, and the form's last row above the button.
    func testAFormsEndCanBeReachedWhileTyping() throws {
        XCTAssertTrue(label("14 events").waitForExistence(timeout: 5))
        search.tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else { throw XCTSkip("this simulator types with the Mac's keyboard") }
        let last = button("Festival"), add = button("Add")
        for _ in 0..<8 {
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 180, dy: add.frame.minY - 30))
            from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -210)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        shot("calendar-end")
        XCTAssertTrue(keyboard.exists)
        XCTAssertTrue(last.waitForExistence(timeout: 2))
        XCTAssertLessThanOrEqual(last.frame.maxY, add.frame.minY, "last \(last.frame), add \(add.frame), keyboard \(keyboard.frame)")
    }

    func testPickedEventsGoOnAndAreMarkedTheNextTime() {
        XCTAssertTrue(button("Select all").waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["Hide tours already booked"].exists, "nothing is booked yet")
        button("Select all").tap()
        XCTAssertTrue(button("Add 13 tours").waitForExistence(timeout: 5), "the festival is too long to be one")
        button("Deselect all").tap()
        button("Print room").tap()
        shot("calendar-picked")
        button("Add 1 tours").tap()
        XCTAssertTrue(label("Added to your tours.").waitForExistence(timeout: 5))
        openForm()
        shot("calendar-again")
        XCTAssertTrue(label("Booked at East door").waitForExistence(timeout: 5))
        XCTAssertFalse(button("Booked at East door").isEnabled, "it can't be sent twice")
        XCTAssertTrue(label("14 events · 1 added").exists)
        XCTAssertTrue(button("Booked at East door").label.hasSuffix("Added"), "it says so, and nothing in it reads as Remove")
        shot("calendar-booked")
        // The switch itself is at the end of its row.
        app.switches["Hide tours already booked"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(label("Booked at East door").waitForNonExistence(timeout: 5))
    }
}
