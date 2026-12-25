import XCTest

/// The lists and menus a form's answers are chosen from (Diary.json's "Book a guide" and "Ask a guide", forms that are pages of their own).
final class ChoiceChecks: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchArguments = ["--calendar"]
        app.launch()
    }

    private func open(_ form: String) {
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", form)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        XCTAssertTrue(field("Guide").waitForExistence(timeout: 10))
    }
    /// An answer of the form: what it is called, then what is chosen.
    private func field(_ name: String, _ chosen: String? = nil) -> XCUIElement {
        let named = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name))
        return (chosen.map { named.matching(NSPredicate(format: "label CONTAINS %@", $0)) } ?? named).firstMatch
    }
    private func tap(_ button: String) {
        let found = app.buttons[button].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), button)
        found.tap()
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

    /// Until 25 December 2026 the app stopped for good at the tap on iOS 18.
    func testAListOpensOverAFormThatIsAPageAndComesBack() {
        open("Book a guide")
        field("Guide").tap()
        XCTAssertTrue(app.buttons["Ada"].firstMatch.waitForExistence(timeout: 10))
        shot("choice-list")
        tap("Ada")
        XCTAssertTrue(field("Guide", "Ada").waitForExistence(timeout: 5))
        shot("choice-chosen")
    }

    func testAListOpensOverTheSystemsOwnForm() {
        open("Ask a guide")
        field("Guide").tap()
        tap("Ada")
        XCTAssertTrue(field("Guide", "Ada").waitForExistence(timeout: 5))
        shot("choice-system")
    }

    func testAChoiceThatNeedNotBeMadeCanBeTakenBack() {
        open("Book a guide")
        field("Helper").tap()
        XCTAssertTrue(app.buttons["Ada"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Nobody"].exists, "there is nothing to take back yet")
        tap("Ada")
        XCTAssertTrue(field("Helper", "Ada").waitForExistence(timeout: 5))
        field("Helper").tap()
        shot("choice-none")
        tap("Nobody")
        XCTAssertTrue(field("Helper", "Choose").waitForExistence(timeout: 5))
    }

    /// A menu's button says only what is chosen: its name stands beside it.
    private func menu(_ chosen: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", chosen)).firstMatch
    }

    func testAMenuAsksForTheNameOfOneThatIsNotThere() {
        open("Book a guide")
        XCTAssertTrue(menu("No school").waitForExistence(timeout: 5))
        menu("No school").tap()
        XCTAssertTrue(app.buttons["Add a school"].firstMatch.waitForExistence(timeout: 5))
        shot("choice-menu")
        tap("Add a school")
        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.buttons["Add"].firstMatch.isEnabled, "it has no name yet")
        name.typeText("Nowhere")
        shot("choice-ask")
        app.alerts.buttons["Add"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["There is no such school."].waitForExistence(timeout: 10), "why it couldn't be added")
        XCTAssertEqual(name.value as? String, "Nowhere", "with what was typed")
        shot("choice-refused")
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7) + "Westgate")
        app.alerts.buttons["Add"].firstMatch.tap()
        XCTAssertTrue(menu("Westgate").waitForExistence(timeout: 10), "it is chosen")
        menu("Westgate").tap()
        XCTAssertTrue(app.buttons["Hillside"].firstMatch.waitForExistence(timeout: 5))
        shot("choice-added")
        tap("Hillside")
        XCTAssertTrue(menu("Hillside").waitForExistence(timeout: 5))
    }
}
