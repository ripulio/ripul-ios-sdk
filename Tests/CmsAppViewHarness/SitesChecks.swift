import XCTest

/// The Sites section in Ripul's own app (docs/sites.md), on a site whose people sign in at a website of its own.
final class SitesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--sites"]
        app.launchEnvironment["PLAYGROUND_SITE_KEY"] = ScratchSite.key
        // A test that failed on its side leaves it there.
        XCUIDevice.shared.orientation = .portrait
    }

    /// A site is gone to as a repo is: its page slides in under the app's bar, over the app's tabs, and goes back by the
    /// bar's button or from the left edge.
    func testASiteHasAPageOfItsOwn() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        shot("way-0-list")
        card("Scratch").tap()
        justEdit()
        let page = app.buttons["Sites.phone.page"].firstMatch, phone = app.buttons["Sites.phone.size"].firstMatch
        XCTAssertTrue(page.exists && phone.exists)
        XCTAssertTrue(app.tabBars.buttons["Elsewhere"].firstMatch.isHittable, "the app's own tabs are still there")
        XCTAssertTrue(title("Scratch").exists && title("Live").exists, "the bar says which site it is, and which version")
        XCTAssertFalse(app.buttons["Sites.publishButton"].exists, "with nothing changed there is nothing to publish")
        shot("way-1-page")
        finger(page, phone)

        // Which iPhone it is, and which page.
        phone.tap()
        let max = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'iPhone 17 Pro Max'")).firstMatch
        XCTAssertTrue(max.waitForExistence(timeout: 5))
        shot("way-2-phones")
        max.tap()
        XCTAssertTrue(wait(for: phone, toSay: "17 Pro Max"))
        page.tap()
        // Not on the phone's own tab bar, where a name would be found as well.
        let other = app.buttons["Reports"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        shot("way-3-pages")
        other.tap()
        XCTAssertTrue(wait(for: page, toSay: "Reports"))
        shot("way-4-other")

        // Side by side the phones are smaller, and their buttons are not.
        app.buttons["Side by Side"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Sites.phone.add"].waitForExistence(timeout: 5))
        finger(page, phone)

        // Half a swipe comes back, and a whole one goes.
        swipeFromTheEdge(to: 0.2)
        XCTAssertTrue(app.buttons["Sites.back"].exists)
        swipeFromTheEdge(to: 0.85)
        XCTAssertTrue(app.buttons["Sites.back"].waitForNonExistence(timeout: 5), "back at the list")
        XCTAssertTrue(card("Scratch").isHittable)
        shot("way-6-back")

        card("Scratch").tap()
        justEdit()
        goBack()
        XCTAssertTrue(app.buttons["Sites.phone.page"].waitForNonExistence(timeout: 5), "and by the button")
        XCTAssertTrue(card("Scratch").isHittable)
    }

    /// Side by side are the phones somebody put there, and no others.
    func testPhonesAreAddedAndRemoved() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        element("GlassTopBar.trailingMenu").tap()
        XCTAssertTrue(app.buttons["Versions"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["This Page on Every Size"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)).tap()

        app.buttons["Side by Side"].firstMatch.tap()
        let add = app.buttons["Sites.phone.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertEqual(models(), ["iPhone 17"])
        XCTAssertFalse(app.buttons["Sites.phone.remove"].exists, "the only one stays")
        shot("row-0-one")

        put("iPhone SE")
        XCTAssertEqual(models(), ["iPhone 17", "iPhone SE"])
        sleep(2)
        shot("row-1-two")
        let phones = app.buttons.matching(identifier: "Sites.phone.size").allElementsBoundByIndex
        XCTAssertTrue(phones.allSatisfy(\.isHittable), "two of them fill the screen")
        finger(phones[0], phones[1], app.buttons["Sites.phone.remove"].firstMatch)

        // Each has its own page.
        app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 1).tap()
        app.buttons["Reports"].firstMatch.tap()
        XCTAssertTrue(wait(for: app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 1), toSay: "Reports"))
        XCTAssertTrue(app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 0).label.contains("Home"))
        shot("row-2-pages")

        for _ in 0..<3 where !add.isHittable { app.swipeLeft() }
        put("iPhone 17 Pro Max")
        XCTAssertTrue(app.buttons["Remove iPhone 17 Pro Max"].waitForExistence(timeout: 5))
        sleep(2)
        shot("row-3-three")
        XCTAssertGreaterThan(app.buttons.matching(NSPredicate(format: "identifier == 'Sites.phone.page' AND label == 'Page: Reports'")).allElementsBoundByIndex.map(\.frame.width).min() ?? 0, 60, "the page's name is there to read")

        // Over the page, and the page doesn't take the tap.
        app.buttons["Remove iPhone SE"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove iPhone SE"].waitForNonExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(models().contains("iPhone SE"))
        shot("row-4-removed")
    }

    /// A Duo is folded, and a phone turned, with a site open: the page is as tall as the screen is then, both ways.
    func testThePageFitsAScreenThatChanges() {
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        let strip = app.buttons["Side by Side"].firstMatch, phone = app.buttons["Sites.phone.size"].firstMatch
        let stood = strip.frame.maxY
        shot("turn-0-upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        shot("turn-1-side")
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThan(screen.height, screen.width)
        XCTAssertLessThan(strip.frame.maxY, screen.height, "what is under the phone is still on the screen")
        XCTAssertGreaterThan(phone.frame.minY, 0)
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        XCTAssertEqual(strip.frame.maxY, stood, accuracy: 2, "and back where it was")
        shot("turn-2-back")
    }

    /// With room for them, what is under the phone has names. For a wide one on its side: `PHONE=iPhone-16-Pro-Max`.
    func testTheStripHasNamesWhereThereIsRoom() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        guard app.windows.firstMatch.frame.width > 900 else { throw XCTSkip("too narrow for names") }
        justEdit()
        for name in ["Outline", "Undo", "Side by Side"] {
            XCTAssertTrue(app.buttons[name].firstMatch.staticTexts[name].exists || app.staticTexts[name].firstMatch.exists, "\(name) is written on its button")
        }
        shot("names-0-blocks")
        app.buttons["Sites.way.play"].firstMatch.tap()
        sleep(1)
        shot("names-1-play")
    }

    /// What there is to do is in sight under the phone, and the phone can have the whole screen.
    func testThePhoneFillsTheScreen() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        let play = app.buttons["Sites.way.play"].firstMatch, blocks = app.buttons["Sites.way.blocks"].firstMatch, theme = app.buttons["Sites.way.theme"].firstMatch
        XCTAssertTrue(play.isHittable && blocks.isHittable && theme.isHittable, "none of them is in a menu")
        XCTAssertTrue(blocks.isSelected)
        for name in ["Outline", "Add Block", "Side by Side"] { XCTAssertTrue(app.buttons[name].firstMatch.isHittable, name) }
        shot("strip-0-blocks")
        theme.tap()
        XCTAssertTrue(theme.isSelected)
        sleep(1)
        shot("strip-1-theme")
        blocks.tap()

        app.buttons["Sites.phone.fill"].firstMatch.tap()
        let shrink = element("Sites.phone.shrink")
        XCTAssertTrue(shrink.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(app.buttons["Sites.back"].exists || play.exists, "nothing is around it")
        XCTAssertFalse(app.tabBars.buttons["Elsewhere"].firstMatch.isHittable, "not the app's own tabs either")
        shot("fill-0-whole")
        // It is worked on there as it is anywhere.
        said("Home row 2").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        shot("fill-1-picked")
        pullUpTheSettings()
        element("SiteAppBar.closeSettings").tap()
        XCTAssertTrue(element("Sites.inspector").waitForNonExistence(timeout: 5))
        sleep(1)
        // Out of the way of what is under it, and then back.
        let before = shrink.frame
        shrink.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)))
        sleep(1)
        XCTAssertLessThan(shrink.frame.midX, before.midX)
        shot("fill-2-moved")
        shrink.tap()
        XCTAssertTrue(app.buttons["Sites.back"].waitForExistence(timeout: 5))
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.tabBars.buttons["Elsewhere"].firstMatch.isHittable)
        shot("fill-3-back")
    }

    /// Nothing is asked on the way in: a site opens as it was left, and its name goes to its other versions.
    func testASiteOpensAsItWasLeft() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        said("Home row 2").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        app.buttons["Duplicate"].firstMatch.tap()
        let publish = app.buttons["Sites.publishButton"].firstMatch
        XCTAssertTrue(publish.waitForExistence(timeout: 10), "now there is something to publish")
        element("SiteAppBar.closeSettings").tap()
        XCTAssertTrue(title("edits").waitForExistence(timeout: 15), "the first change makes a draft, and the bar says so")
        shot("draft-1-made")
        finger(publish)

        goBack()
        XCTAssertTrue(app.buttons["Sites.back"].waitForNonExistence(timeout: 5))
        sleep(1)
        card("Scratch").tap()
        XCTAssertTrue(publish.waitForExistence(timeout: 20), "back on the draft, with nothing asked")
        XCTAssertTrue(title("edits").waitForExistence(timeout: 5))

        title("Scratch").tap()
        let live = app.buttons.matching(NSPredicate(format: "identifier == 'GlassTopBar.scope.option' AND label CONTAINS 'Live'")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 5), "its versions are under its name")
        shot("draft-2-versions")
        live.tap()
        XCTAssertTrue(publish.waitForNonExistence(timeout: 20), "the live site")
        XCTAssertTrue(title("Live").waitForExistence(timeout: 5))
        shot("draft-3-live")
        goBack()
        XCTAssertTrue(app.buttons["Sites.back"].waitForNonExistence(timeout: 5))
        sleep(1)
        card("Scratch").tap()
        XCTAssertTrue(app.buttons["Sites.phone.page"].waitForExistence(timeout: 20))
        XCTAssertTrue(title("Live").waitForExistence(timeout: 5))
        XCTAssertFalse(publish.exists, "and it opens live again")
    }

    func testTheSiteIsLookedAtAsOneOfItsPeople() {
        app.launch()
        let site = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Scratch'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 30), "the list of sites")
        site.tap()
        XCTAssertTrue(element("Sites.phone.page").waitForExistence(timeout: 20), "the site is open")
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
        // It lies over the phone, and is closed there. Then the app is used.
        app.buttons["Dismiss"].firstMatch.tap()
        XCTAssertTrue(said("What you press really happens").waitForNonExistence(timeout: 5), "what lies over the phone is pressed, and not the page under it")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open shift detail'")).firstMatch.tap()
        XCTAssertTrue(said("One shift").waitForExistence(timeout: 10), "a link in the app goes where it says")
        shot("sign-3-used")

        element("GlassTopBar.trailingMenu").tap()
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
        pullUpTheSettings()
        element("SiteAppBar.closeSettings").tap()
        // They slide away over the button pressed next.
        XCTAssertTrue(element("Sites.inspector").waitForNonExistence(timeout: 5))
        sleep(1)
        app.buttons["Sites.way.play"].firstMatch.tap()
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
        XCTAssertTrue(element("Sites.phone.page").waitForExistence(timeout: 20), "the site is open")
        guard app.windows.firstMatch.frame.width > 900 else { throw XCTSkip("too narrow for the settings to stand beside the desk") }
        justEdit()
        let words = said("Home row 2")
        XCTAssertTrue(words.waitForExistence(timeout: 15))
        words.tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        if app.buttons["Sites.holder"].firstMatch.exists { app.buttons["Sites.holder"].firstMatch.tap() }
        shot("desk-0-block")
        let back = app.buttons["Sites.back"].firstMatch, stood = back.frame.minY
        app.typeInTheLastBox(shot) { XCTAssertEqual(back.frame.minY, stood, accuracy: 1, "the bar stays where it is") }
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

    /// The phones there are to see, as their buttons name them.
    private func models() -> [String] { app.buttons.matching(identifier: "Sites.phone.size").allElementsBoundByIndex.map { $0.label.replacingOccurrences(of: "Phone: ", with: "") } }

    private func put(_ model: String) {
        app.buttons["Sites.phone.add"].firstMatch.tap()
        let one = app.buttons[model].firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5))
        one.tap()
        XCTAssertTrue(app.buttons["Phone: \(model)"].waitForExistence(timeout: 10), "\(model) is beside the others")
    }

    /// By their grip, which lies over the phone's page and is not to lose its touches to it.
    private func pullUpTheSettings() {
        sleep(1)
        let stood = element("Sites.inspector").frame.minY
        element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
        sleep(1)
        XCTAssertLessThan(element("Sites.inspector").frame.minY, stood - 150, "the settings come up with their grip")
    }

    /// Buttons no smaller than a finger.
    private func finger(_ buttons: XCUIElement...) {
        for button in buttons {
            XCTAssertGreaterThanOrEqual(button.frame.height, 43, button.label)
            XCTAssertGreaterThanOrEqual(button.frame.width, 43, button.label)
        }
    }

    /// By its place at the left of the bar: iOS says that it is as wide as the bar is.
    private func goBack() { app.buttons["Sites.back"].firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 22, dy: 22)).tap() }

    /// What the bar says in its middle: the site's name, or which version it is.
    private func title(_ words: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "identifier == 'GlassTopBar.titleLozenge' AND label CONTAINS %@", words)).firstMatch }

    private func swipeFromTheEdge(to end: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.003, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
    }

    private func wait(for button: XCUIElement, toSay words: String) -> Bool {
        let said = expectation(for: NSPredicate(format: "label CONTAINS %@", words), evaluatedWith: button)
        return XCTWaiter().wait(for: [said], timeout: 10) == .completed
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
