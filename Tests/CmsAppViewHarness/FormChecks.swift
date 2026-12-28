import XCTest

/// A form's answers that aren't typed (chrome-extension/docs/architecture/cmsRecordForm.md): a photo, a file and a signature, a scanned
/// code, stars and a place.
final class FormChecks: XCTestCase {
    private let app = XCUIApplication()

    private func open(_ button: String = "Add a visit", _ how: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--forms"] + how
        app.launch()
        let opens = app.descendants(matching: .any)[button].firstMatch
        XCTAssertTrue(opens.waitForExistence(timeout: 30))
        opens.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10))
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        guard let folder = ProcessInfo.processInfo.environment["CMS_SHOTS"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    override func tearDown() {
        if let run = testRun, run.totalFailureCount > 0 { shot("failed-" + name.filter(\.isLetter)) }
    }

    private func any(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func sign() {
        app.buttons["Customer's signature"].tap()
        let pad = app.descendants(matching: .any)["Cms.signature.sheet.pad"].firstMatch
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Done"].isEnabled, "nothing to keep yet")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { pad.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        at(0.15, 0.6).press(forDuration: 0.05, thenDragTo: at(0.35, 0.25))
        at(0.35, 0.25).press(forDuration: 0.05, thenDragTo: at(0.5, 0.65))
        at(0.5, 0.65).press(forDuration: 0.05, thenDragTo: at(0.85, 0.4))
        XCTAssertTrue(app.buttons["Done"].isEnabled)
    }

    /// The library's first photo, through the system's own picker.
    private func choosePhoto() {
        app.buttons["Add Photo"].tap()
        let choose = app.buttons["Choose a photo"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()
        let photo = app.scrollViews.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 20))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Change Photo"].waitForExistence(timeout: 20))
    }

    func testAPhotoAndASignatureAreSaved() {
        open()
        shot("form-empty")
        choosePhoto()
        sign()
        shot("form-signing")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Clear Customer's signature"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("form-filled")
        app.buttons["Save"].tap()
        let kept = any("Kept: photo image/")
        XCTAssertTrue(kept.waitForExistence(timeout: 10), "what arrived opens as the pictures it says it is")
        XCTAssertTrue(kept.label.contains("signature image/png"))
        XCTAssertFalse(kept.label.contains(" 0 by"))
    }

    func testASignatureCanBeWipedAndTakenAway() {
        open()
        sign()
        app.buttons["Clear"].tap()
        XCTAssertFalse(app.buttons["Done"].isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
    }

    func testOnCards() {
        open("Add a visit on cards")
        choosePhoto()
        sign()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Clear Customer's signature"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("form-cards")
    }

    func testAtTheLargestText() {
        open("Add a visit", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        shot("form-largest")
        for _ in 0..<4 where !app.buttons["Customer's signature"].isHittable { app.swipeUp() }
        shot("form-largest-2")
        sign()
        shot("form-largest-signing")
    }

    /// Photos kept in the site's file store, wherever a picture is drawn, and in the form that changes them.
    func testKeptPhotosAreDrawn() {
        continueAfterFailure = false
        app.launchArguments = ["--presentations", "--forms-kept"]
        app.launch()
        let opens = app.descendants(matching: .any)["Open 14 Harbour Road"].firstMatch
        XCTAssertTrue(opens.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        shot("kept")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        shot("kept-2")
        app.swipeDown()
        opens.tap()
        XCTAssertTrue(app.buttons["Change Photo"].waitForExistence(timeout: 10))
        XCTAssertTrue(any("Roof.jpg").exists, "the form knows the file by its name")
        Thread.sleep(forTimeInterval: 1)
        shot("kept-form")
    }

    /// Reads the code in the library's newest photo (FormCode.png, which run.sh puts there): BIN-2.
    private func scan(_ field: String) {
        app.buttons["Scan " + field].tap()
        let usePhoto = app.buttons["Use a photo"].firstMatch
        XCTAssertTrue(usePhoto.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        shot("scan-sheet")
        usePhoto.tap()
        let photo = app.scrollViews.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 20))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Scan " + field].waitForExistence(timeout: 20))
    }

    private func rate(_ label: String, _ x: Double, _ y: Double) {
        let steps = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).matching(identifier: "Cms.rating").firstMatch
        for _ in 0..<4 where !steps.isHittable { app.swipeUp() }
        steps.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: x, dy: y)).tap()
    }

    private func checkAnAsset(_ button: String, _ name: String) {
        open(button)
        scan("Asset")
        XCTAssertTrue(any("Tower light").waitForExistence(timeout: 10), "the asset that holds the code")
        scan("Serial number")
        rate("Condition", 24 + 52 * 3, 22)
        rate("Would you hire it again?", 24 + 56 * 2, 22)
        shot(name + "-rated")
        let here = app.buttons["Use where I am"].firstMatch
        for _ in 0..<4 where !here.isHittable { app.swipeUp() }
        here.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        XCTAssertTrue(any("Coordinates 51.51").waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        shot(name + "-place")
        app.buttons["Save"].firstMatch.tap()
        let kept = any("Kept: asset 2")
        XCTAssertTrue(kept.waitForExistence(timeout: 10))
        for part in ["serial BIN-2", "state 4", "likely 3", "at 51.51"] { XCTAssertTrue(kept.label.contains(part), kept.label) }
    }

    func testAnAssetIsScannedRatedAndPlaced() { checkAnAsset("Check an asset", "asset") }

    func testAnAssetOnCards() { checkAnAsset("Check an asset on cards", "asset-cards") }

    func testAnAssetAtTheLargestText() {
        open("Check an asset", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        shot("asset-largest")
        app.swipeUp()
        shot("asset-largest-2")
        app.swipeUp()
        shot("asset-largest-3")
    }
}
