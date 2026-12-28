import XCTest

/// A form that is left and finished later (docs/cms-record-form.md, "Finishing it later"): kept as it is typed, asked about on
/// leaving, brought back, listed, and gone once it is saved. `LOOK` draws it light, dark or largest (the largest text), and names the pictures.
final class KeptFormChecks: XCTestCase {
    private let app = XCUIApplication()
    private var mode: String { ProcessInfo.processInfo.environment["CMS_LOOK"] ?? "light" }

    private func open(fresh: Bool = true) {
        continueAfterFailure = false
        app.launchArguments = ["--kept-forms"] + (fresh ? ["--forget"] : [])
            + (mode == "dark" ? ["--dark"] : [])
            + (mode == "largest" ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["Start a site visit"].waitForExistence(timeout: 30))
    }
    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.6)
        let picture = app.screenshot()
        let kept = XCTAttachment(screenshot: picture)
        (kept.name, kept.lifetime) = ("kept-\(name)-\(mode)", .keepAlways)
        add(kept)
        guard let folder = ProcessInfo.processInfo.environment["CMS_SHOTS"] else { return }
        try? picture.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("kept-\(name)-\(mode).png"))
    }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func says(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
    private func startVisit() {
        app.buttons["Start a site visit"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10))
    }
    private func enter(_ words: String) {
        let site = app.textFields.firstMatch
        site.tap()
        site.typeText(words)
    }

    func testItIsAskedAboutOnLeavingAndComesBack() {
        open()
        startVisit()
        enter("Harbour")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(says("Finish it later?").waitForExistence(timeout: 5))
        XCTAssertTrue(says("opens on your other devices too").exists)
        shot("ask")
        app.buttons["Finish later"].firstMatch.tap()
        XCTAssertTrue(says("Site visit Harbour").waitForExistence(timeout: 10), "in the list, by its title")
        shot("list")
        startVisit()
        XCTAssertTrue(says("Started today at").waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Harbour")
        shot("form")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start a site visit"].waitForExistence(timeout: 5), "nothing was entered since, so nothing is asked")
        startVisit()
        XCTAssertTrue(says("Started today at").waitForExistence(timeout: 10))
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Start a site visit"].waitForExistence(timeout: 10))
        XCTAssertTrue(says("Site visit Harbour").waitForNonExistence(timeout: 10), "saved, it is over")
    }

    func testWhatWasTypedIsThereAfterTheAppHasGone() {
        open()
        startVisit()
        enter("Pier")
        Thread.sleep(forTimeInterval: 1)
        app.terminate()
        open(fresh: false)
        startVisit()
        XCTAssertTrue(says("Started today at").waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Pier")
        // What is typed and taken back again isn't kept, or asked about.
        enter("s")
        Thread.sleep(forTimeInterval: 0.8)
        app.textFields.firstMatch.typeText(XCUIKeyboardKey.delete.rawValue)
        Thread.sleep(forTimeInterval: 0.8)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start a site visit"].waitForExistence(timeout: 5))
        startVisit()
        XCTAssertTrue(says("Started today at").waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Pier")
        app.buttons["Start again"].firstMatch.tap()
        XCTAssertTrue(says("What you’ve entered goes.").waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label == %@", "Start again")).allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(says("Started today at").waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(app.textFields.firstMatch.value as? String, "Pier")
    }

    func testOneLeftOnAnotherDeviceOpensFromTheList() {
        open()
        let row = says("Repair in the print room")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(says("Started yesterday at").waitForExistence(timeout: 10))
        XCTAssertTrue(says("too large to come with it").exists)
        XCTAssertTrue(says("What was added to “Photo”").exists)
        shot("page")
        app.buttons["Report it"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start a site visit"].waitForExistence(timeout: 10))
        XCTAssertTrue(says("Repair in the print room").waitForNonExistence(timeout: 10))
    }
}
