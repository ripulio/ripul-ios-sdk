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
        // They signed in to use it, and it is in use.
        XCTAssertTrue(said("What you press really happens").waitForExistence(timeout: 5))
        shot("sign-3-signed-in")

        element("Sites.more").tap()
        let out = app.buttons["Sign Out"].firstMatch
        XCTAssertTrue(out.waitForExistence(timeout: 5))
        shot("sign-4-menu")
        out.tap()
        XCTAssertTrue(element("Sites.phone.signIn").waitForExistence(timeout: 10), "and it asks again")
        XCTAssertTrue(said("Ada's own shift").waitForNonExistence(timeout: 10), "and nothing of theirs is left")
        shot("sign-5-out")
    }

    /// Google signs in to one website and nowhere else, so its own page is opened, and sends the session back.
    func testASiteIsSignedInToOnItsOwnPage() {
        app.launchArguments.append("--own-page")
        app.launch()
        let site = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Scratch'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 30), "the list of sites")
        site.tap()
        // The app asks who it is where an app does: on its own screen, with one button.
        let google = app.buttons["Sites.phone.signIn.localhost:8126"].firstMatch
        XCTAssertTrue(google.waitForExistence(timeout: 20))
        XCTAssertEqual(google.label, "Continue with Google")
        XCTAssertFalse(element("Sites.person").exists, "and there is nothing to find on the bar")
        shot("page-0-asks")
        google.tap()
        // iOS says first which website the app will use to sign in.
        let goesOn = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        if goesOn.waitForExistence(timeout: 5) { shot("page-2-asked"); goesOn.tap() }
        let theirs = app.webViews.buttons["Continue with pretend Google"]
        XCTAssertTrue(theirs.waitForExistence(timeout: 20), "the site's own page")
        shot("page-3-page")
        theirs.tap()
        let allow = app.webViews.buttons["Allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        // By its place: with the first window behind it, nothing in it counts as there to be pressed.
        sleep(1)
        allow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(said("Signed in at localhost:8126").waitForExistence(timeout: 20), "and back, signed in")
        XCTAssertTrue(said("Ada's own shift").waitForExistence(timeout: 10), "the phone shows that person's rows")
        XCTAssertFalse(element("Sites.phone.signIn").exists)
        XCTAssertTrue(said("What you press really happens").waitForExistence(timeout: 5), "straight into the app")
        shot("page-4-using")
    }

    /// Whoever only changes the site goes past it, and it asks again when the app is to be used.
    func testThePagesAreEditedWithNobodyIn() {
        app.launchArguments.append("--own-page")
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        shot("edit-1-pages")
        said("Home row 2").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10), "a tap picks what is under it again")
        element("SiteAppBar.closeSettings").tap()
        // They slide away over the button pressed next.
        XCTAssertTrue(element("Sites.inspector").waitForNonExistence(timeout: 5))
        sleep(1)
        element("Sites.tools").tap()
        app.buttons["Use the App"].firstMatch.tap()
        XCTAssertTrue(element("Sites.phone.signIn").waitForExistence(timeout: 5))
        shot("edit-2-asks-again")
    }

    /// What only serves a site goes with it, and one can be kept without being in the way.
    func testTheListIsPutInOrder() {
        app.launchArguments.append("--with-website")
        app.launch()
        let scratch = card("Scratch"), old = card("Old copy")
        XCTAssertTrue(scratch.waitForExistence(timeout: 30), "the list of sites")
        XCTAssertTrue(scratch.label.contains("With Web Portal"), scratch.label)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Sites.card'")).count, 2, "the website has no card of its own")
        scratch.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Open Web Portal"].firstMatch.waitForExistence(timeout: 5))
        shot("order-1-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()

        XCTAssertFalse(element("Sites.away").exists)
        old.press(forDuration: 1)
        app.buttons["Put Away"].firstMatch.tap()
        XCTAssertTrue(element("Sites.away").waitForExistence(timeout: 10), "in a fold at the end")
        XCTAssertFalse(old.exists)
        shot("order-2-away")
        element("Sites.away").tap()
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        shot("order-3-open")
        old.press(forDuration: 1)
        app.buttons["Bring Back"].firstMatch.tap()
        XCTAssertTrue(element("Sites.away").waitForNonExistence(timeout: 10), "and back again")
        XCTAssertTrue(old.exists)

        // By name, each is found by itself.
        app.textFields["Find a site"].firstMatch.tap()
        app.typeText("portal")
        XCTAssertTrue(card("Scratch · Web Portal").waitForExistence(timeout: 5))
        shot("order-4-found")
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
        justEdit()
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

    /// A way in on the phone's own screen, for each of the site's websites.
    private func signIn() {
        let there = app.buttons["Sites.phone.signIn.pretend.example"].firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 20), "the app asks who it is, on its own screen")
        there.tap()
        XCTAssertTrue(field("phone").waitForExistence(timeout: 10), "the form the site describes")
    }

    /// Past what the phone asks first, to the site's pages.
    private func justEdit() {
        let edits = app.buttons["Sites.phone.justEdit"].firstMatch
        XCTAssertTrue(edits.waitForExistence(timeout: 20))
        edits.tap()
        XCTAssertTrue(element("Sites.phone.signIn").waitForNonExistence(timeout: 5))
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
