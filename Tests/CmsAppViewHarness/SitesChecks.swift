import XCTest

/// The Sites section in Ripul's own app (docs/sites.md), on a site whose people sign in at a website of its own.
final class SitesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--sites"]
        app.launchEnvironment["PLAYGROUND_SITE_KEY"] = ScratchSite.key
    }

    func testTheSiteIsLookedAtAsOneOfItsPeople() {
        app.launch()
        let site = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Scratch'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 30), "the list of sites")
        site.tap()
        XCTAssertTrue(element("Sites.saveState").waitForExistence(timeout: 20), "the site is open")
        XCTAssertFalse(said("Ada's own shift").waitForExistence(timeout: 3), "nobody's rows")
        shot("sign-0-open")

        signIn()
        // The number is known, and a wrong code may be typed again.
        type("07700 900000", in: "phone")
        shot("sign-1-form")
        app.buttons["Send code"].tap()
        XCTAssertTrue(field("code").waitForExistence(timeout: 10), "then the code")
        type("000000", in: "code")
        app.buttons["Sign in"].firstMatch.tap()
        XCTAssertTrue(element("Sites.signIn.problem").waitForExistence(timeout: 10))
        shot("sign-2-wrong")
        type("123456", in: "code")
        app.buttons["Sign in"].firstMatch.tap()
        XCTAssertTrue(field("code").waitForNonExistence(timeout: 10), "signed in")

        // It says where, for as long as it lasts, and warns when the app is used.
        XCTAssertTrue(said("Signed in at pretend.example").waitForExistence(timeout: 10))
        XCTAssertTrue(said("Ada's own shift").waitForExistence(timeout: 10), "the phone shows that person's rows")
        shot("sign-3-signed-in")
        element("Sites.tools").tap()
        app.buttons["Use the App"].firstMatch.tap()
        XCTAssertTrue(said("What you press really happens").waitForExistence(timeout: 5))
        shot("sign-4-using")

        element("Sites.person").tap()
        let out = app.buttons["Sign Out"].firstMatch
        XCTAssertTrue(out.waitForExistence(timeout: 5))
        out.tap()
        XCTAssertTrue(said("Signed in at pretend.example").waitForNonExistence(timeout: 10))
        XCTAssertTrue(said("Ada's own shift").waitForNonExistence(timeout: 10), "and nothing of theirs is left")
        shot("sign-5-out")
    }

    /// Google signs in to one website and nowhere else, so its own page is opened, and sends the session back.
    func testASiteIsSignedInToOnItsOwnPage() {
        app.launch()
        let site = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Scratch'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 30), "the list of sites")
        site.tap()
        XCTAssertTrue(element("Sites.person").waitForExistence(timeout: 20))
        element("Sites.person").tap()
        let there = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign In at localhost:8126'")).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 5))
        there.tap()
        let visit = app.buttons["Continue at localhost:8126"]
        XCTAssertTrue(visit.waitForExistence(timeout: 10), "it asks for nothing here")
        XCTAssertFalse(field("phone").exists)
        shot("page-1-sheet")
        visit.tap()
        // iOS says first which website the app will use to sign in.
        let goesOn = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        if goesOn.waitForExistence(timeout: 5) { shot("page-2-asked"); goesOn.tap() }
        let google = app.webViews.buttons["Continue with pretend Google"]
        XCTAssertTrue(google.waitForExistence(timeout: 20), "the site's own page")
        shot("page-3-page")
        google.tap()
        let allow = app.webViews.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        // By its place: with the first window behind it, nothing in it counts as there to be pressed.
        sleep(1)
        allow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(said("Signed in at localhost:8126").waitForExistence(timeout: 20), "and back, signed in")
        XCTAssertTrue(said("Ada's own shift").waitForExistence(timeout: 10), "the phone shows that person's rows")
        shot("page-4-signed-in")
    }

    /// The list is put in order from the list itself: a long press on a card.
    func testASiteIsRenamedAndDeletedFromTheList() {
        app.launch()
        let old = card("Old copy")
        XCTAssertTrue(old.waitForExistence(timeout: 30), "the list of sites")
        old.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Rename…"].firstMatch.waitForExistence(timeout: 5))
        shot("list-1-menu")
        app.buttons["Rename…"].firstMatch.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Old copy")
        name.tap()
        name.typeText(" 2")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(card("Old copy 2").waitForExistence(timeout: 10), "the list says its new name")

        // Nobody opens it anywhere, so it is asked once.
        card("Old copy 2").press(forDuration: 1)
        app.buttons["Delete…"].firstMatch.tap()
        let go = element("Sites.delete.go")
        XCTAssertTrue(go.waitForExistence(timeout: 10))
        XCTAssertFalse(element("Sites.delete.warning").exists)
        shot("list-2-delete")
        go.tap()
        XCTAssertTrue(card("Old copy 2").waitForNonExistence(timeout: 10), "and it is gone")

        // One with an address of its own goes only by its name.
        card("Scratch").press(forDuration: 1)
        app.buttons["Delete…"].firstMatch.tap()
        XCTAssertTrue(element("Sites.delete.warning").waitForExistence(timeout: 10))
        XCTAssertFalse(go.isEnabled)
        let typed = app.textFields["Sites.delete.name"].firstMatch
        typed.tap()
        typed.typeText("scratch")
        XCTAssertTrue(go.isEnabled)
        shot("list-3-by-name")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(go.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card("Scratch").exists, "it is still there")
    }

    /// A box low in the settings, where they stand beside the desk of phones (B171). For a phone wide enough on
    /// its side: `PHONE=iPhone-16-Pro-Max`.
    func testALowBoxBesideTheDeskIsTypedIn() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let site = card("Scratch")
        XCTAssertTrue(site.waitForExistence(timeout: 30), "the list of sites")
        site.tap()
        XCTAssertTrue(element("Sites.saveState").waitForExistence(timeout: 20), "the site is open")
        guard app.windows.firstMatch.frame.width > 700 else { throw XCTSkip("too narrow for the settings to stand beside the desk") }
        let words = said("Home row 2")
        XCTAssertTrue(words.waitForExistence(timeout: 15))
        words.tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        if app.buttons["Sites.holder"].firstMatch.exists { app.buttons["Sites.holder"].firstMatch.tap() }
        shot("desk-0-block")
        let publish = app.buttons["Sites.publishButton"].firstMatch, stood = publish.frame.minY
        app.typeInTheLastBox(shot) { XCTAssertEqual(publish.frame.minY, stood, accuracy: 1, "the site's own bar stays where it is") }
    }

    // MARK: -

    private func card(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Sites.card' AND label CONTAINS %@", name)).firstMatch }

    private func signIn() {
        XCTAssertTrue(element("Sites.person").waitForExistence(timeout: 10), "a way to sign in")
        element("Sites.person").tap()
        let there = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign In at pretend.example'")).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 5))
        there.tap()
        XCTAssertTrue(field("phone").waitForExistence(timeout: 10), "the form the site describes")
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func field(_ name: String) -> XCUIElement { app.textFields["Sites.signIn.\(name)"].firstMatch }
    private func said(_ words: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }

    private func type(_ words: String, in name: String) {
        let box = field(name)
        box.tap()
        let before = (box.value as? String) ?? ""
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: before.filter { $0.isNumber }.count) + words)
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
