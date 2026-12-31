import XCTest

/// The Sites section in Ripul's own app (docs/sites.md), on a site whose people sign in at a website of its own.
final class SitesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--sites"]
        app.launchEnvironment["PLAYGROUND_SITE_KEY"] = ScratchSite.key
        Settling.watch()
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
        XCTAssertTrue(app.buttons["iPhone Duo"].firstMatch.waitForExistence(timeout: 5))
        shot("way-2-phones")
        pickPhone("iPhone 17 Pro Max")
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

    /// A phone is as light or dark as the device until it is told otherwise, says which it is, and goes back (B177).
    /// On a device that is dark: `LOOK=dark`.
    func testAPhoneIsLightOrDarkAsItSays() throws {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        sleep(1)
        guard brightness(ofTheApp: true) < 0.3 else { throw XCTSkip("the device is light") }
        XCTAssertLessThan(brightness(), 0.3, "the device is dark, and so is the phone")
        choose("Light")
        XCTAssertGreaterThan(brightness(), 0.7, "the first press shows it light")
        choose("Dark")
        XCTAssertLessThan(brightness(), 0.3)
        choose("Light")
        choose("Same as This iPhone")
        XCTAssertLessThan(brightness(), 0.3, "and it follows the device again")
        shot("look-followed")
    }

    /// A site that starts light and lets people choose: its phone is light on any device, and can be shown dark, as
    /// somebody who chose Dark has it. Otherwise nobody could see the colours it has for the dark, or change them.
    /// On a device that is dark: `xcrun simctl ui <udid> appearance dark`.
    func testAPhoneOfASiteThatStartsLightCanBeShownDark() throws {
        app.launchArguments += ["--starts-light"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        sleep(1)
        guard brightness(ofTheApp: true) < 0.3 else { throw XCTSkip("the device is light") }
        XCTAssertGreaterThan(brightness(), 0.7, "and the site starts light")
        choose("Dark")
        XCTAssertLessThan(brightness(), 0.3, "as somebody who chose Dark has it")
        choose("Same as This iPhone")
        XCTAssertLessThan(brightness(), 0.3)
        choose("Light")
        XCTAssertGreaterThan(brightness(), 0.7)
        shot("look-starts-light")
    }

    private func choose(_ look: String) {
        app.buttons["Sites.phone.size"].firstMatch.tap()
        let one = app.buttons[look].firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5), look)
        // The last of a long menu. Pressed while that still runs on, it is the one above or below that is chosen.
        for _ in 0..<3 where !one.isHittable { app.swipeUp() }
        sleep(1)
        shot("look-menu")
        one.tap()
        sleep(1)
    }

    /// Of the phone's page, over its title where there is nothing on it; or of the app, at the screen's edge beside it.
    private func brightness(ofTheApp: Bool = false) -> CGFloat {
        let button = app.buttons["Sites.phone.page"].firstMatch.frame
        return light(at: CGPoint(x: ofTheApp ? 6 : button.midX, y: button.maxY + 40))
    }

    /// How light the screen is at a point, from 0 to 1.
    private func light(at point: CGPoint) -> CGFloat {
        guard let whole = XCUIScreen.main.screenshot().image.cgImage else { return -1 }
        let scale = CGFloat(whole.width) / app.windows.firstMatch.frame.width
        let spot = CGRect(x: point.x * scale, y: point.y * scale, width: 1, height: 1)
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let one = whole.cropping(to: spot), let ground = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        ground.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGFloat(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 765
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
        XCTAssertTrue(wait { theme.isSelected })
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
        element("Sites.actions").tap()
        choose(app.buttons["Duplicate"].firstMatch)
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

        // The title says so for as long as it lasts, and nothing stands in front of the app, which they signed in to use.
        XCTAssertTrue(title("Signed in").waitForExistence(timeout: 10))
        XCTAssertTrue(said("Ada's own shift").waitForExistence(timeout: 10), "the phone shows that person's rows")
        XCTAssertFalse(element("Sites.notice").exists)
        shot("sign-3-signed-in")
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
        let google = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Sites.phone.signIn.localhost:'")).firstMatch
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
        XCTAssertTrue(title("Signed in").waitForExistence(timeout: 20), "and back, signed in")
        XCTAssertTrue(said("Ada's own shift").waitForExistence(timeout: 10), "the phone shows that person's rows")
        XCTAssertFalse(element("Sites.phone.signIn").exists, "straight into the app")
        shot("page-4-using")

        // Signed out by the website itself, it says why, over the phone, and is closed there.
        app.tabBars.buttons["Elsewhere"].firstMatch.tap()
        app.buttons["End Their Sign-In"].firstMatch.tap()
        app.tabBars.buttons["Sites"].firstMatch.tap()
        XCTAssertTrue(said("That sign-in has ended").waitForExistence(timeout: 10))
        shot("page-5-ended")
        app.buttons["Dismiss"].firstMatch.tap()
        XCTAssertTrue(said("That sign-in has ended").waitForNonExistence(timeout: 5), "what lies over the phone is pressed, and not what is under it")
        XCTAssertTrue(element("Sites.phone.signIn").exists, "and the phone asks who it is again")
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
        hold(scratch)
        XCTAssertTrue(app.buttons["Open Web Portal"].firstMatch.waitForExistence(timeout: 5))
        shot("order-1-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()

        XCTAssertFalse(element("Sites.away").exists)
        hold(old)
        choose(app.buttons["Put Away"].firstMatch)
        XCTAssertTrue(element("Sites.away").waitForExistence(timeout: 10), "in a folder of their own, at the end")
        XCTAssertFalse(old.exists)
        shot("order-2-away")
        element("Sites.away").tap()
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        shot("order-3-open")
        hold(old)
        choose(app.buttons["Bring Back"].firstMatch)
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
        hold(old)
        XCTAssertTrue(app.buttons["Rename…"].firstMatch.waitForExistence(timeout: 5))
        shot("list-1-menu")
        choose(app.buttons["Rename…"].firstMatch)
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Old copy")
        name.tap()
        name.typeText(" 2")
        choose(app.alerts.buttons["Rename"])
        XCTAssertTrue(card("Old copy 2").waitForExistence(timeout: 10), "the list says its new name")

        // Nobody opens it anywhere, so it is asked once.
        hold(card("Old copy 2"))
        choose(app.buttons["Delete…"].firstMatch)
        let go = app.alerts.buttons["Delete Site"].firstMatch, typed = app.alerts.textFields.firstMatch
        XCTAssertTrue(go.waitForExistence(timeout: 10))
        XCTAssertFalse(typed.exists)
        shot("list-2-delete")
        choose(go)
        XCTAssertTrue(card("Old copy 2").waitForNonExistence(timeout: 10), "and it is gone")

        // One with an address of its own goes only by its name.
        hold(card("Scratch"))
        choose(app.buttons["Delete…"].firstMatch)
        XCTAssertTrue(said("People open it at").waitForExistence(timeout: 10))
        XCTAssertFalse(go.isEnabled)
        typed.tap()
        typed.typeText("scratch")
        XCTAssertTrue(go.isEnabled)
        shot("list-3-by-name")
        app.alerts.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(go.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card("Scratch").exists, "it is still there")
    }

    /// A folder is made, filled by dragging a site onto it, gone into and back out of, and emptied by dragging the site to
    /// the way back.
    func testSitesAreDraggedIntoFolders() {
        app.launch()
        let old = card("Old copy"), scratch = card("Scratch"), customers = folder("Customers")
        XCTAssertTrue(scratch.waitForExistence(timeout: 30), "the list of sites")
        finger(app.buttons["Sites.layout"].firstMatch, app.buttons["GlassTopBar.actionButton"].firstMatch)
        make("Customers")
        XCTAssertTrue(customers.waitForExistence(timeout: 5))
        XCTAssertTrue(customers.label.contains("Empty"), customers.label)
        XCTAssertLessThan(customers.frame.minY, old.frame.minY + 1, "folders are first")
        shot("folder-0-made")

        drag(old, to: customers)
        XCTAssertTrue(old.waitForNonExistence(timeout: 5), "it went in")
        XCTAssertTrue(wait(for: customers, toSay: "1 site"))
        XCTAssertTrue(scratch.exists)
        shot("folder-1-in")

        customers.tap()
        XCTAssertTrue(title("Customers").waitForExistence(timeout: 5), "a page of its own, under the app's bar")
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        XCTAssertFalse(scratch.isHittable, "with what is in it, and nothing else")
        sleep(1)
        let top = app.buttons["Sites.trail.top"].firstMatch
        finger(top)
        XCTAssertLessThan(top.frame.minX, 30, "the way back begins at the left")
        shot("folder-2-page")
        drag(old, to: top)
        XCTAssertTrue(app.staticTexts["Nothing in this folder"].waitForExistence(timeout: 5), "and out again")
        shot("folder-3-empty")
        swipeFromTheEdge(to: 0.2)
        XCTAssertTrue(title("Customers").exists, "half a swipe comes back")
        swipeFromTheEdge(to: 0.85)
        XCTAssertTrue(title("Sites").waitForExistence(timeout: 5), "and a whole one goes")
        XCTAssertTrue(old.isHittable && scratch.isHittable)

        // Held over it for a moment, it opens, and what is dragged can be let go of anywhere on its page.
        drag(old, to: customers, andHold: 2.5)
        XCTAssertTrue(title("Customers").waitForExistence(timeout: 5), "it opened under the finger")
        XCTAssertTrue(old.waitForExistence(timeout: 5), "with the site in it")
        shot("folder-4-opened")
        goBack()
        XCTAssertTrue(title("Sites").waitForExistence(timeout: 5), "back by the button")
        XCTAssertTrue(wait(for: customers, toSay: "1 site"))
        // A site in a folder is opened as any other, and comes back to the folder.
        drag(scratch, to: customers)
        XCTAssertTrue(wait(for: customers, toSay: "2 sites"))
        customers.tap()
        XCTAssertTrue(scratch.waitForExistence(timeout: 5))
        sleep(1)
        shot("folder-5-two")
        scratch.tap()
        justEdit()
        goBack()
        XCTAssertTrue(app.buttons["Sites.phone.page"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(title("Customers").waitForExistence(timeout: 5))
        XCTAssertTrue(scratch.isHittable)
    }

    /// Without dragging: from holding down a site or a folder. A folder goes in another, and leaves what is in it behind.
    func testFoldersArePutInOrder() {
        app.launch()
        let old = card("Old copy"), scratch = card("Scratch")
        XCTAssertTrue(scratch.waitForExistence(timeout: 30), "the list of sites")
        // A new folder for it.
        hold(old)
        pick("Move to Folder", "New Folder…")
        name("Tests")
        XCTAssertTrue(folder("Tests").waitForExistence(timeout: 5))
        XCTAssertTrue(wait(for: folder("Tests"), toSay: "1 site"))
        // One there already.
        hold(scratch)
        pick("Move to Folder", "Tests")
        XCTAssertTrue(wait(for: folder("Tests"), toSay: "2 sites"))
        XCTAssertFalse(scratch.exists)

        // One in another: from its own page's menu.
        folder("Tests").tap()
        XCTAssertTrue(title("Tests").waitForExistence(timeout: 5))
        element("GlassTopBar.trailingMenu").tap()
        shot("order-1-folder-menu")
        choose(app.buttons["New Folder…"].firstMatch)
        name("Old ones")
        XCTAssertTrue(folder("Old ones").waitForExistence(timeout: 5))
        drag(old, to: folder("Old ones"))
        XCTAssertTrue(wait(for: folder("Old ones"), toSay: "1 site"))
        XCTAssertTrue(title("1 folder, 1 site").waitForExistence(timeout: 5), "the bar counts what is in it")
        folder("Old ones").tap()
        XCTAssertTrue(app.buttons["Sites.trail.Tests"].waitForExistence(timeout: 5), "the way back has a step for each")
        sleep(1)
        shot("order-2-deep")
        app.buttons["Sites.trail.top"].firstMatch.tap()
        XCTAssertTrue(title("Sites").waitForExistence(timeout: 5), "all the way out at once")
        XCTAssertTrue(wait(for: folder("Tests"), toSay: "1 folder, 1 site"))

        // By name, a folder is found as well, and a site says which it is in.
        app.textFields["Find a site"].firstMatch.tap()
        app.typeText("old")
        XCTAssertTrue(folder("Old ones").waitForExistence(timeout: 5))
        XCTAssertTrue(old.label.contains("Tests › Old ones"), old.label)
        shot("order-3-found")
        app.buttons["Clear search"].firstMatch.tap()
        app.swipeDown()

        hold(folder("Tests"))
        choose(app.buttons["Rename…"].firstMatch)
        name(" and more", "Rename")
        XCTAssertTrue(folder("Tests and more").waitForExistence(timeout: 5))
        // With something in it, it is asked about first.
        hold(folder("Tests and more"))
        choose(app.buttons["Delete Folder…"].firstMatch)
        let go = app.buttons["Delete Folder"].firstMatch
        XCTAssertTrue(go.waitForExistence(timeout: 5))
        shot("order-4-delete")
        go.tap()
        XCTAssertTrue(folder("Tests and more").waitForNonExistence(timeout: 5))
        XCTAssertTrue(scratch.waitForExistence(timeout: 5), "what was in it is where it was")
        XCTAssertTrue(folder("Old ones").exists)

        // One dropped on another, the two go in a folder.
        hold(folder("Old ones"))
        choose(app.buttons["Delete Folder…"].firstMatch)
        choose(app.buttons["Delete Folder"].firstMatch)
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        sleep(1)
        drag(old, to: scratch)
        XCTAssertTrue(app.alerts.staticTexts["For “Scratch” and “Old copy”."].waitForExistence(timeout: 5))
        shot("order-5-together")
        name("Both")
        XCTAssertTrue(folder("Both").waitForExistence(timeout: 5))
        XCTAssertTrue(wait(for: folder("Both"), toSay: "2 sites"))
    }

    /// A phone goes from its desk to a window over the whole app, is used there and goes back, with the app on it as it was.
    func testAPhoneFloatsOverTheApp() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        let float = app.buttons["Sites.phone.float"].firstMatch, window = element("Sites.float")
        XCTAssertTrue(float.waitForExistence(timeout: 5))
        finger(float)
        shot("float-0-desk")
        float.tap()
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sites.phone.bringBack"].waitForExistence(timeout: 5), "its place on the desk says where it is")
        sleep(1)
        shot("float-1-over")

        // Over another of the app's screens, which is used as before.
        app.tabBars.buttons["Elsewhere"].firstMatch.tap()
        let under = app.buttons["Elsewhere.press"].firstMatch
        XCTAssertTrue(under.waitForExistence(timeout: 5))
        under.tap()
        XCTAssertTrue(wait(for: under, toSay: "Pressed 1"), "a touch beside it is the app's")
        XCTAssertTrue(window.exists)

        // And it is the app itself, not a picture: a tap on it goes to another page, and what others change is seen.
        func on(_ words: String) -> XCUIElement { window.descendants(matching: .any).matching(NSPredicate(format: "label == %@", words)).firstMatch }
        XCTAssertTrue(on("Open shift detail").waitForExistence(timeout: 5), "its page is there")
        app.buttons["Change the Site"].firstMatch.tap()
        XCTAssertTrue(on("Changed by an agent").waitForExistence(timeout: 12), "a change made in a chat")
        shot("float-2-elsewhere")
        on("Go to Jobs").tap()
        XCTAssertTrue(window.staticTexts["Jobs"].firstMatch.waitForExistence(timeout: 5), "it goes where it is sent")
        shot("float-3-jobs")

        // Put down to a button, and up again on the same page.
        app.buttons["Sites.float.down"].firstMatch.tap()
        let up = app.buttons["Sites.float.up"].firstMatch
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        sleep(1)
        shot("float-4-down")
        up.tap()
        XCTAssertTrue(window.staticTexts["Jobs"].firstMatch.waitForExistence(timeout: 5), "as it was put down")

        // Moved by its bar, and not by the page under it.
        sleep(1)
        let stood = window.frame
        // To where it isn't: it stands low on a large iPhone, and high on a small one.
        let to = CGVector(dx: 0.4, dy: stood.minY > app.frame.height * 0.3 ? 0.15 : 0.45)
        app.buttons["Sites.float.menu"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: to))
        sleep(1)
        XCTAssertNotEqual(window.frame.minY, stood.minY, accuracy: 20, "it is carried by its bar")

        app.buttons["Sites.float.back"].firstMatch.tap()
        XCTAssertTrue(wait(for: app.buttons["Sites.phone.page"].firstMatch, toSay: "Jobs"), "back on its desk, on the page it was on")
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Sites.phone.bringBack"].exists)
        sleep(1)
        shot("float-5-back")
    }

    /// It stays up with its site closed. The same site opened again is the same work, and has it back.
    func testAFloatingPhoneOutlivesItsSitesPage() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Sites.phone.float"].firstMatch.tap()
        let window = element("Sites.float")
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        let jobs = window.descendants(matching: .any).matching(NSPredicate(format: "label == 'Go to Jobs'")).firstMatch
        XCTAssertTrue(jobs.waitForExistence(timeout: 5))
        jobs.tap()
        XCTAssertTrue(window.staticTexts["Jobs"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Sites.back"].firstMatch.tap()
        XCTAssertTrue(title("Sites").waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertTrue(window.staticTexts["Jobs"].firstMatch.exists, "still up, on its page")
        shot("float-6-list")
        card("Scratch").tap()
        let back = app.buttons["Sites.phone.bringBack"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 20), "the same work, with its phone away")
        back.tap()
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        XCTAssertTrue(wait(for: app.buttons["Sites.phone.page"].firstMatch, toSay: "Jobs"))
        XCTAssertTrue(app.staticTexts["Jobs"].firstMatch.waitForExistence(timeout: 5), "with the app on it as it was")
        sleep(1)
        shot("float-7-home")
        // Every phone hears from one place what is around it, wherever it stands: the app turning dark, too.
        XCTAssertGreaterThan(brightness(), 0.7)
        app.tabBars.buttons["Elsewhere"].firstMatch.tap()
        app.buttons["Turn Dark"].firstMatch.tap()
        app.tabBars.buttons["Sites"].firstMatch.tap()
        XCTAssertTrue(wait { self.brightness(ofTheApp: true) < 0.3 }, "the app has turned dark")
        let phoneIsDark = wait { self.brightness() < 0.3 }
        shot("float-8-dark")
        XCTAssertTrue(phoneIsDark, "and so has the phone on it")
    }

    /// The page with all that a site opens over everything (`--opens`), signed in, on a phone on its side: the shortest screen
    /// there is for it. What is given is that phone's screen.
    private func openWhatOpens(on model: String = "iPhone Duo, closed", turned: Bool = true) -> XCUIElement {
        app.launchArguments.append("--opens")
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        XCTAssertTrue(app.buttons["Sites.phone.signIn.pretend.example"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["Sites.phone.size"].firstMatch.tap()
        pickPhone(model)
        if turned {
            sleep(1)
            app.buttons["Sites.phone.size"].firstMatch.tap()
            app.buttons["Turn"].firstMatch.tap()
            sleep(1)
        }
        signIn()
        type("07700 900000", in: "phone")
        app.buttons["Send code"].tap()
        XCTAssertTrue(field("code").waitForExistence(timeout: 10))
        type("123456", in: "code")
        app.buttons["Sign in"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Begin"].firstMatch.waitForExistence(timeout: 20), "the app, as that person")
        let phone = element("Sites.phone.screen")
        XCTAssertTrue(phone.exists)
        return phone
    }

    private func isOn(_ phone: XCUIElement, _ words: String, line: UInt = #line) {
        let one = any(words)
        XCTAssertTrue(one.waitForExistence(timeout: 10), words, line: line)
        XCTAssertTrue(wait { phone.frame.insetBy(dx: -1, dy: -1).contains(one.frame) }, "\(words) at \(one.frame), its phone at \(phone.frame)", line: line)
    }

    /// A round button's menu came up over the whole of the iPhone, larger than the phone it was opened on (Peter, 25 December
    /// 2026). It opens on its phone, and what is around that is still there to use.
    func testAMenuOpensOnItsPhone() {
        let phone = openWhatOpens()
        XCTAssertGreaterThan(phone.frame.width, phone.frame.height, "on its side")
        shot("opens-0-page")
        let add = app.buttons.matching(NSPredicate(format: "label == 'Add'")).firstMatch
        add.tap()
        for words in ["Add a shift", "Sick day", "Holiday", "Multi-add", "Bulk import", "To the jobs", "Add an entry"] { isOn(phone, words) }
        shot("opens-1-menu")
        XCTAssertTrue(app.buttons["Sites.back"].firstMatch.isHittable)
        app.buttons["Close menu"].firstMatch.tap()
        XCTAssertTrue(any("Sick day").waitForNonExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(any("To the jobs").waitForExistence(timeout: 5))
        sleep(1)
        any("To the jobs").tap()
        XCTAssertTrue(wait(for: app.buttons["Sites.phone.page"].firstMatch, toSay: "Jobs"), "what is chosen is done")
        shot("opens-2-chosen")
    }

    /// A form is a sheet of iOS's, which knows only the real screen. On a phone here it is drawn there, and is the same form: it
    /// is typed in, saved, put away by its own buttons and pulled down.
    func testAFormOpensOnItsPhone() {
        let phone = openWhatOpens(on: "iPhone 17", turned: false).frame
        func isOnIt(_ one: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(one.waitForExistence(timeout: 10), line: line)
            XCTAssertTrue(wait { phone.insetBy(dx: -1, dy: -1).contains(one.frame) }, "\(one.frame), its phone at \(phone)", line: line)
        }
        let save = app.buttons["Save"].firstMatch, cancel = app.buttons["Cancel"].firstMatch
        let boxes = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Optional'")), box = boxes.firstMatch
        openTheForm()
        isOnIt(save)
        isOnIt(cancel)
        isOnIt(box)
        shot("form-0-open")
        box.tap()
        box.typeText("Opening up")
        XCTAssertEqual(box.value as? String, "Opening up")
        sleep(1)
        shot("form-1-typed")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), "saved, it goes")
        XCTAssertTrue(roundButton.isHittable, "and the page is there again")
        shot("form-2-saved")

        openTheForm()
        isOnIt(box)
        XCTAssertNotEqual(box.value as? String, "Opening up", "another, and not the last one again")
        // A sheet that a sheet opens is over that one, on the same phone.
        any("Add a break").tap()
        XCTAssertTrue(wait { boxes.count == 3 }, "its one box, over the form's two")
        // The page's round button is called Add as well, and is still there under them both.
        let add = app.buttons.matching(NSPredicate(format: "label == 'Add' AND NOT identifier BEGINSWITH 'Cms.actionButton'")).firstMatch
        guard let note = boxes.allElementsBoundByIndex.last else { return XCTFail("the sheet over the form") }
        isOnIt(note)
        isOnIt(add)
        note.tap()
        note.typeText("Lunch")
        shot("form-4-on-a-form")
        add.tap()
        XCTAssertTrue(wait { boxes.count == 2 }, "and the form is there again")
        isOnIt(any("Lunch"))
        // A page a form opens over the whole screen has all of the phone, and no more.
        any("Kind").tap()
        let late = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Late' AND NOT label CONTAINS 'shift'")).firstMatch
        isOnIt(late)
        sleep(1)
        shot("form-5-choices")
        late.tap()
        isOnIt(save)
        cancel.tap()
        putAside()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))

        openTheForm()
        isOnIt(save)
        sleep(1)
        let head = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: phone.midX, dy: save.frame.midY - 14))
        head.press(forDuration: 0.05, thenDragTo: head.withOffset(CGVector(dx: 0, dy: phone.height * 0.5)))
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), "pulled down")
        XCTAssertTrue(app.buttons["Sites.back"].firstMatch.isHittable)
    }

    /// A form that is a sheet is over the editor as well. From there it becomes a page, and its boxes are tapped like anything on a
    /// page. While it is up the outline is of the form (Peter, 29 December 2026: "we need a component tree view for a form").
    func testAFormIsChangedOnItsPhone() {
        _ = openWhatOpens(on: "iPhone 17", turned: false)
        openTheForm()
        let change = app.buttons["Sites.form.change"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 10), "the way to change it, over what iOS holds")
        sleep(1)
        shot("change-0-sheet")
        change.tap()
        XCTAssertTrue(change.waitForNonExistence(timeout: 10))
        func label(_ words: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label == %@", words)).firstMatch }
        XCTAssertTrue(label("Place").waitForExistence(timeout: 10), "the same form, as a page")
        shot("change-1-page")
        label("Place").tap()
        let name = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'Sites.phrase.Name' AND elementType IN %@", [XCUIElement.ElementType.textView, .textField].map(\.rawValue))).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the settings of the box that was tapped")
        XCTAssertEqual(name.value as? String, "Place")
        shot("change-2-box")
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.8)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "Where")
        XCTAssertTrue(label("Where").waitForExistence(timeout: 10), "the form says it")
        element("SiteAppBar.closeSettings").tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))

        app.buttons["Outline"].firstMatch.tap()
        let list = element("Sites.outline")
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["On This Form"].firstMatch.waitForExistence(timeout: 5))
        func line(_ name: String) -> XCUIElement { list.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch }
        for part in ["Add a shift", "What", "Title", "Where", "Kind", "When", "Day", "Breaks"] { XCTAssertTrue(line(part).waitForExistence(timeout: 5), part) }
        XCTAssertGreaterThan(line("Title").frame.minX, 0)
        shot("change-3-outline")
        let title = line("Title"), place = line("Where")
        hold(title)
        choose(app.buttons["Move Down"].firstMatch)
        XCTAssertTrue(wait { title.frame.minY > place.frame.minY }, "it is under the other")
        shot("change-4-moved")
        line("Kind").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 10), "picked, its settings are what is up")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(name.value as? String, "Kind")
        XCTAssertLessThan(label("Where").frame.minY, label("Title").frame.minY, "and so they are on the phone")
        shot("change-5-picked")
    }

    private var roundButton: XCUIElement { app.buttons.matching(NSPredicate(format: "label == 'Add'")).firstMatch }

    /// As in an app that has one: from its round button's menu.
    private func openTheForm(line: UInt = #line) { fromTheMenu("Add a shift", line: line) }

    private func fromTheMenu(_ words: String, line: UInt = #line) {
        XCTAssertTrue(roundButton.waitForExistence(timeout: 10), line: line)
        roundButton.tap()
        XCTAssertTrue(any(words).waitForExistence(timeout: 10), line: line)
        sleep(1)
        any(words).tap()
    }

    /// An alert is iOS's, in the middle of the real screen, and so is a question with several answers. On a phone here each is in
    /// the middle of that phone, says what iOS's was to say, and does what its buttons do.
    func testAQuestionIsAskedOnItsPhone() {
        let phone = openWhatOpens(on: "iPhone 17", turned: false)
        fromTheMenu("Holiday")
        let ask = app.staticTexts["Book this holiday?"].firstMatch, book = app.buttons["Book it"].firstMatch
        isOn(phone, "Book this holiday?")
        isOn(phone, "Your manager is told at once.")
        XCTAssertTrue(wait { abs(book.frame.maxX + self.app.buttons["Cancel"].firstMatch.frame.minX - 2 * phone.frame.midX) < 3 }, "in the middle, its two answers side by side")
        sleep(1)
        shot("ask-0-alert")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5))
        XCTAssertFalse(any("Ada's own holiday").exists, "not done")
        fromTheMenu("Holiday")
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        sleep(1)
        book.tap()
        // The page says so once it has read itself again.
        isOn(phone, "Ada's own holiday")

        fromTheMenu("Multi-add")
        isOn(phone, "That didn’t work")
        sleep(1)
        shot("ask-1-refused")
        app.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(any("That didn’t work").waitForNonExistence(timeout: 5))

        // From a form, over the form.
        openTheForm()
        let box = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Optional'")).firstMatch, save = app.buttons["Save"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        box.tap()
        box.typeText("Opening up")
        app.buttons["Cancel"].firstMatch.tap()
        isOn(phone, "Discard your changes?")
        sleep(1)
        shot("ask-2-several")
        // As iOS has it: a bubble with what can be done, and a tap beside it to leave things as they are.
        XCTAssertFalse(app.buttons["Keep editing"].exists)
        phone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        XCTAssertTrue(any("Discard your changes?").waitForNonExistence(timeout: 5))
        XCTAssertEqual(box.value as? String, "Opening up", "still there")
        app.buttons["Cancel"].firstMatch.tap()
        putAside()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        XCTAssertTrue(roundButton.isHittable)
    }

    /// Asked whether what was typed may go, yes.
    private func putAside() {
        let discard = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Discard'")).firstMatch
        if discard.waitForExistence(timeout: 3) { discard.tap() }
    }

    /// The calendar a date opens is a pop-over beside it. On a phone here it is beside it there, at the phone's scale.
    func testADateIsPickedOnItsPhone() {
        let phone = openWhatOpens(on: "iPhone 17", turned: false)
        openTheForm()
        let day = element("Cms.datePicker.row"), done = element("Cms.datePicker.done")
        XCTAssertTrue(day.waitForExistence(timeout: 10))
        sleep(1)
        day.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        let calendar = element("Cms.datePicker.floating")
        XCTAssertTrue(wait { phone.frame.insetBy(dx: -1, dy: -1).contains(calendar.frame) }, "\(calendar.frame), its phone at \(phone.frame)")
        sleep(1)
        shot("pick-0-calendar")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        day.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        sleep(1)
        phone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "a tap beside it puts it away")
        XCTAssertTrue(app.buttons["Save"].firstMatch.exists, "and the form is still there")
    }

    /// On its side a phone has no room for a sheet: iOS gives it the whole screen, and here the whole of the phone.
    func testAFormOnAPhoneOnItsSideHasAllOfIt() {
        let phone = openWhatOpens().frame
        openTheForm()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(wait { phone.insetBy(dx: -1, dy: -1).contains(save.frame) }, "\(save.frame), its phone at \(phone)")
        sleep(1)
        shot("form-3-on-its-side")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    }

    /// iOS opens one thing over the screen at a time. Drawn on the phones, each of two driven together has its own.
    func testAMenuOpensOnEachPhoneDrivenTogether() {
        _ = openWhatOpens(on: "iPhone 17", turned: false)
        app.buttons["Side by Side"].firstMatch.tap()
        put("iPhone SE")
        sleep(2)
        app.buttons["Move Together"].firstMatch.tap()
        let phones = app.descendants(matching: .any).matching(identifier: "Sites.phone.screen")
        XCTAssertEqual(phones.count, 2)
        func each(_ words: String) -> [XCUIElement] { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX } }
        app.buttons.matching(NSPredicate(format: "label == 'Add'")).allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }?.tap()
        XCTAssertTrue(wait { each("Sick day").count == 2 }, "opened on one, and open on both")
        sleep(1)
        shot("opens-7-together")
        for (row, phone) in zip(each("Sick day"), phones.allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }) { XCTAssertTrue(phone.frame.contains(row.frame), "\(row.frame) in \(phone.frame)") }
        each("To the jobs").first?.tap()
        XCTAssertTrue(wait { self.app.buttons.matching(identifier: "Sites.phone.page").allElementsBoundByIndex.allSatisfy { $0.label.contains("Jobs") } }, "and both go where it leads")
        shot("opens-8-together-chosen")
    }

    func testAPictureADayAndACountDownOpenOnTheirPhone() {
        let phone = openWhatOpens()
        // By its head: on so short a phone its middle is under the tab bar.
        any("A green picture").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        isOn(phone, "Done")
        isOn(phone, "1 of 2")
        shot("opens-3-picture")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(any("1 of 2").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Begin"].firstMatch.exists, "the page it was opened from is still there")

        let today = Date().formatted(.dateTime.day())
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label == %@", Date().formatted(.dateTime.day().month(.wide)), today)).firstMatch.tap()
        isOn(phone, "Late shift")
        shot("opens-4-day")
        phone.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        XCTAssertTrue(any("Late shift").waitForNonExistence(timeout: 5))

        app.buttons["Begin"].firstMatch.tap()
        isOn(phone, "Get ready")
        shot("opens-5-count")
        XCTAssertTrue(any("Get ready").waitForNonExistence(timeout: 10), "it goes by itself")
        XCTAssertTrue(app.buttons["Begin"].firstMatch.isHittable)
        shot("opens-6-done")
    }

    /// Two phones side by side do what is done on one of them: they go to the same page, are as far down it, have the same
    /// typed and pressed. What is saved is saved once.
    func testPhonesAreDrivenTogether() {
        app.launchArguments.append("--together")
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        signIn()
        type("07700 900000", in: "phone")
        app.buttons["Send code"].tap()
        XCTAssertTrue(field("code").waitForExistence(timeout: 10))
        type("123456", in: "code")
        app.buttons["Sign in"].firstMatch.tap()
        XCTAssertTrue(any("Pressed 0").waitForExistence(timeout: 20), "the app, as that person")
        app.buttons["Side by Side"].firstMatch.tap()
        put("iPhone SE")
        sleep(2)
        let together = app.buttons["Move Together"].firstMatch
        XCTAssertTrue(together.waitForExistence(timeout: 5))
        together.tap()
        shot("together-0-on")
        let first = app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 0), second = app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 1)
        /// On each phone, from the left.
        func each(_ words: String) -> [XCUIElement] { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX } }

        // Pressed on one, it is asked of the server once, and both see it.
        XCTAssertTrue(wait { each("Pressed 0").count == 2 }, "both have it")
        app.buttons.matching(NSPredicate(format: "label == 'Press'")).allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }?.tap()
        XCTAssertTrue(wait { each("Pressed 1").count == 2 }, "pressed on one, and seen on both")
        sleep(3)
        XCTAssertEqual(each("Pressed 1").count, 2, "and once, not once for each phone")
        XCTAssertEqual(each("Pressed 2").count, 0)
        shot("together-1-pressed")

        // What a phone keeps to itself is done on each.
        app.buttons.matching(NSPredicate(format: "label == 'Show more'")).allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }?.tap()
        XCTAssertTrue(wait { each("Shown more").count == 2 }, "opened on both")
        shot("together-2-more")

        // To another page, from either.
        let tab = { (name: String) in self.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex.filter { $0.frame.minY > first.frame.maxY }.sorted { $0.frame.minX < $1.frame.minX } }
        XCTAssertEqual(tab("Jobs").count, 2)
        tab("Jobs").first?.tap()
        XCTAssertTrue(wait(for: first, toSay: "Jobs"))
        XCTAssertTrue(wait(for: second, toSay: "Jobs"), "the other goes there too")
        shot("together-3-jobs")
        tab("Home").last?.tap()
        XCTAssertTrue(wait(for: first, toSay: "Home"), "and the first follows the second")

        // Down the page the other goes down too, and what comes up there is pressed on both, whichever of them it is pressed on.
        let pressable = { (words: String) in self.app.buttons.matching(NSPredicate(format: "label == %@", words)).allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX } }
        let below = { pressable("Show the rest").map(\.frame.midY) }, stood = below()
        first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 8)).press(forDuration: 0.05, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 5)))
        sleep(1)
        print("[SITETRY] row of the card, on each phone: \(stood), then \(below())")
        shot("together-4-down")
        XCTAssertEqual(below().count, 2)
        XCTAssertTrue(zip(below(), stood).allSatisfy { $0 < $1 - 20 }, "each has gone down, and says so")
        pressable("Show the rest").first?.tap()
        XCTAssertTrue(wait { each("All of it").count == 2 }, "pressed on the one that was scrolled")
        // On the smaller of them it may still be under the app's own bar.
        for _ in 0..<3 {
            guard let button = pressable("Open it").last, let bar = each("Clocked in").last, button.frame.maxY > bar.frame.minY - 6 else { break }
            first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 8)).press(forDuration: 0.05, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 7)), withVelocity: 120, thenHoldForDuration: 0.3)
            sleep(1)
        }
        pressable("Open it").last?.tap()
        XCTAssertTrue(wait { each("Opened").count == 2 }, "and on the one that followed")
        shot("together-5-rest")

        // By themselves again. The first one's bar has shrunk to one tab by now.
        app.buttons["Move by Themselves"].firstMatch.tap()
        tab("Jobs").last?.tap()
        XCTAssertTrue(wait(for: second, toSay: "Jobs"))
        sleep(1)
        XCTAssertTrue(first.label.contains("Home"), "the other stays where it was")
        shot("together-6-apart")
    }

    /// The row of phones is scrolled, for the app to say in its log how busy that kept it (`--count`): `[SITETRY] second`.
    func testTheRowOfPhonesIsScrolled() {
        app.launchArguments.append("--count")
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Side by Side"].firstMatch.tap()
        let add = app.buttons["Sites.phone.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for model in ["iPhone SE", "iPhone 17 Pro Max", "iPhone 16"] {
            // Beyond the edge of the screen it is nowhere to be asked about.
            for _ in 0..<5 where add.frame.midX > app.windows.firstMatch.frame.width - 20 { app.swipeLeft() }
            put(model)
        }
        // The app moves the row itself (`Sweep`): this tool's own look at the app takes it as long as a frame does.
        sleep(20)
        shot("scroll-1-after")
    }

    /// What comes up over an open site: its pages, a new one, the blocks to add, what publishing does, and going back.
    func testTheSheetsOfASite() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        let page = app.buttons["Sites.phone.page"].firstMatch
        func line(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'Sites.pages.page' AND label CONTAINS %@", name)).firstMatch }
        func openPages() { page.tap(); choose(app.buttons["All Pages…"].firstMatch); XCTAssertTrue(line("Reports").waitForExistence(timeout: 10)) }

        openPages()
        XCTAssertTrue(line("Home").exists && line("Jobs").exists)
        XCTAssertGreaterThanOrEqual(line("Home").frame.height, 44)
        shot("sheet-1-pages")
        line("Reports").press(forDuration: 1)
        shot("sheet-1-menu")
        choose(app.buttons["Rename…"].firstMatch)
        name(" 2", "Rename")
        XCTAssertTrue(line("Reports 2").waitForExistence(timeout: 5))
        line("Reports 2").tap()
        XCTAssertTrue(wait(for: page, toSay: "Reports 2"), "a page is gone to by a tap")

        // A new page is asked for by its name.
        page.tap()
        choose(app.buttons["New Page…"].firstMatch)
        name("Fresh", "Add")
        XCTAssertTrue(wait(for: page, toSay: "Fresh"), "and is on the phone")
        openPages()
        line("Fresh").press(forDuration: 1)
        choose(app.buttons["Delete…"].firstMatch)
        choose(app.buttons["Delete Page"].firstMatch)
        XCTAssertTrue(line("Fresh").waitForNonExistence(timeout: 5))
        line("Jobs").tap()
        XCTAssertTrue(wait(for: page, toSay: "Jobs"))

        // The blocks to add, found by what they are for.
        app.buttons["Add Block"].firstMatch.tap()
        let words = app.textFields["What do you need?"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        shot("sheet-2-blocks")
        words.tap()
        words.typeText("divider")
        let divider = app.buttons["Sites.addBlock.divider"].firstMatch
        XCTAssertTrue(divider.waitForExistence(timeout: 5))
        shot("sheet-2-found")
        divider.tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10), "it is on the page, and picked")
        element("SiteAppBar.closeSettings").tap()

        // What publishing does, and then it is done.
        let publish = app.buttons["Sites.publishButton"].firstMatch
        XCTAssertTrue(publish.waitForExistence(timeout: 10))
        publish.tap()
        XCTAssertTrue(said("Changes").waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Sites.publish.discard"].firstMatch.exists)
        shot("sheet-3-publish")
        app.buttons["Sites.publish.go"].firstMatch.tap()
        XCTAssertTrue(said("Published.").waitForExistence(timeout: 10))
        XCTAssertTrue(publish.waitForNonExistence(timeout: 10), "nothing left to publish")

        element("GlassTopBar.trailingMenu").tap()
        choose(app.buttons["Versions"].firstMatch)
        let back = app.buttons["Sites.versions.goBack"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        shot("sheet-4-versions")
        back.tap()
        choose(app.buttons["Go Back to It"].firstMatch)
        XCTAssertTrue(back.waitForNonExistence(timeout: 10))
        openPages()
        XCTAssertFalse(line("Reports 2").exists, "as it was before")
    }

    /// What is on a page, one inside another: folded, hidden, picked, and put in another place under a finger.
    func testTheOutlineOfAPage() {
        app.launchArguments += ["--outlined"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Outline"].firstMatch.tap()
        let list = element("Sites.outline")
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        func line(_ name: String) -> XCUIElement { list.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS 'old '", name)).firstMatch }
        let first = line("First"), group = line("Group"), inside = line("Inside"), last = line("Last")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(group.exists && inside.exists && last.exists, "everything on the page, whatever it is in")
        shot("outline-1")

        app.buttons["Fold Group"].firstMatch.tap()
        XCTAssertTrue(inside.waitForNonExistence(timeout: 5))
        app.buttons["Open Group"].firstMatch.tap()
        XCTAssertTrue(inside.waitForExistence(timeout: 5))

        hold(first)
        shot("outline-2-menu")
        choose(app.buttons["Hide"].firstMatch)
        XCTAssertTrue(wait { !app.buttons["Hide"].exists })
        hold(first)
        XCTAssertTrue(app.buttons["Show"].firstMatch.waitForExistence(timeout: 5), "it was hidden")
        choose(app.buttons["Show"].firstMatch)

        // Over the first, and then into the group, under what is in it.
        letItRest()
        carry(last, to: first, 0.15)
        XCTAssertTrue(wait { last.frame.minY < first.frame.minY }, "it is over the one it was let go of over")
        shot("outline-3-moved")
        carry(first, to: inside, 0.85)
        XCTAssertTrue(wait { first.frame.minY > inside.frame.minY }, "and in the group, under what was there")
        hold(first)
        let out = app.buttons["Move Out of Group"].firstMatch
        XCTAssertTrue(out.waitForExistence(timeout: 5))
        shot("outline-4-in")
        choose(out)
        XCTAssertTrue(wait { first.frame.minX < inside.frame.minX }, "and out of it")

        inside.tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10), "a tap picks it, and its settings come up")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'Sites.holder' AND label == 'Group'")).firstMatch.exists, "with what it is in over them")
        shot("outline-5-picked")
    }

    /// A page of cards: each has a line under its block's, by which it is picked, and moved from its menu or under a finger.
    /// Peter, 30 December 2026, of such a page, whose outline had a line for the block and none for the cards: "this seems wrong".
    func testTheOutlineHasTheCardsOfABlock() {
        app.launchArguments += ["--hub"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Outline"].firstMatch.tap()
        let list = element("Sites.outline")
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        func line(_ name: String) -> XCUIElement { list.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch }
        let hub = line("Hub"), jobs = line("Jobs"), settings = line("Settings"), papers = line("Papers")
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertTrue(line("Page header").exists && hub.exists && jobs.exists && papers.exists, "whatever a tap on the page picks")
        XCTAssertTrue(line("Winter").exists, "and one that isn't on it today")
        XCTAssertGreaterThan(jobs.frame.minX, hub.frame.minX, "in their block")
        shot("hub-1-outline")
        app.buttons["Fold Hub"].firstMatch.tap()
        XCTAssertTrue(jobs.waitForNonExistence(timeout: 5))
        app.buttons["Open Hub"].firstMatch.tap()
        XCTAssertTrue(jobs.waitForExistence(timeout: 5))

        hold(jobs)
        shot("hub-2-menu")
        choose(app.buttons["Move Down"].firstMatch)
        XCTAssertTrue(wait { jobs.frame.minY > settings.frame.minY }, "it is under the next")
        letItRest()
        carry(papers, to: settings, 0.15)
        XCTAssertTrue(wait { papers.frame.minY < settings.frame.minY }, "it is over the one it was let go of over")
        shot("hub-3-moved")

        settings.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 10), "a tap picks it, and the outline is put away")
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'Sites.holder' AND label == 'Hub'")).firstMatch.waitForExistence(timeout: 5), "the card's settings, with its block over them")
        func words(_ said: String) -> CGFloat { app.staticTexts.matching(NSPredicate(format: "label == %@", said)).firstMatch.frame.minY }
        XCTAssertLessThan(words("Keep them in one place"), words("Manage your account"), "and so they are on the page")
        shot("hub-4-picked")
    }

    /// With room for the settings beside the page, as on an open Duo, the outline is their panel's other side: there while nothing is
    /// picked, a button away once something is, and turned back by picking a line. Peter, 30 December 2026: "I would like the outline
    /// to appear where the property inspector is now … plucking an item from the tree selects it and toggle back".
    func testTheOutlineIsTheOtherSideOfTheSettings() throws {
        app.launchArguments += ["--hub"]
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        let list = element("Sites.outline"), settings = element("Sites.inspector"), turn = element("Sites.turn")
        guard list.waitForExistence(timeout: 10) else { throw XCTSkip("too narrow for the settings to stand beside the page") }
        // By what they are: the page has an empty element by the list's name beside it, which `list` may be.
        func line(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'Sites.outline.' AND label == %@", name)).firstMatch }
        func isIn(_ block: String) -> Bool { app.buttons.matching(NSPredicate(format: "identifier == 'Sites.holder' AND label == %@", block)).firstMatch.waitForExistence(timeout: 5) }
        XCTAssertFalse(turn.exists, "with nothing picked there are no settings to go back to")
        XCTAssertFalse(app.navigationBars["On This Page"].exists, "it is in no sheet")
        XCTAssertTrue(line("Settings").waitForExistence(timeout: 10))
        shot("turn-1-nothing")

        line("Settings").tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "picked, its settings are there")
        XCTAssertTrue(list.waitForNonExistence(timeout: 5), "in the outline's place")
        XCTAssertTrue(isIn("Hub"))
        shot("turn-2-settings")
        let stood = turn.frame
        turn.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        XCTAssertEqual(turn.frame.midX, stood.midX, accuracy: 1, "the way back is where the way there was")
        shot("turn-3-outline")

        // Another line, of something there is nothing to be done with: the button is where it was.
        line("Page header").tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertFalse(element("Sites.actions").exists)
        XCTAssertEqual(turn.frame.midX, stood.midX, accuracy: 1)
        turn.tap()

        // Back without picking anything, and the outline is as it was left. The bar's own button does the same.
        XCTAssertTrue(app.buttons["Fold Hub"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Fold Hub"].firstMatch.tap()
        XCTAssertTrue(line("Jobs").waitForNonExistence(timeout: 5))
        turn.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let bars = app.buttons.matching(NSPredicate(format: "label == 'Outline' AND identifier != 'Sites.turn'")).firstMatch
        bars.tap()
        XCTAssertTrue(app.buttons["Open Hub"].firstMatch.waitForExistence(timeout: 5), "still folded")
        bars.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        bars.tap()
        XCTAssertTrue(app.buttons["Open Hub"].firstMatch.waitForExistence(timeout: 5))

        // A tap on the page turns it back too, and then the outline is opened out to show what that picked. Its line, picked
        // already, turns it back as any other does.
        app.staticTexts.matching(NSPredicate(format: "label == 'Manage your jobs'")).firstMatch.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertTrue(isIn("Hub"))
        turn.tap()
        XCTAssertTrue(line("Jobs").waitForExistence(timeout: 5))
        line("Jobs").tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))
        shot("turn-4-page")
    }

    /// With Theme in hand the site's fonts and colours are that panel's other side, in the same way, between the same heading and foot.
    /// Peter, 30 December 2026: "I think the outline for the theme should work the same way".
    func testTheThemesListIsTheOtherSideOfItsPanel() throws {
        app.launchArguments += ["--hub", "--themed"]
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        guard element("Sites.outline").waitForExistence(timeout: 10) else { throw XCTSkip("too narrow for the settings to stand beside the page") }
        app.buttons["Theme"].firstMatch.tap()
        func row(_ name: String) -> XCUIElement { app.buttons.matching(identifier: "Sites.theme.row.\(name)").firstMatch }
        func names(_ title: String) -> Bool { app.staticTexts[title].firstMatch.waitForExistence(timeout: 5) }
        let find = app.textFields["Cms.filterBar.site_theme_find"].firstMatch, turn = element("Sites.turn"), tags = element("Sites.theme.names")
        // What a change to it would reach: the first thing under the name of what is picked.
        let settings = element("Sites.theme.only")
        XCTAssertTrue(row("font.brand").waitForExistence(timeout: 10), "with nothing picked, all there is to pick")
        XCTAssertFalse(turn.exists, "and nothing to go back to")
        XCTAssertFalse(app.navigationBars["Fonts and Colours"].exists, "it is in no sheet")
        XCTAssertTrue(tags.exists)
        shot("theme-turn-1-nothing")

        // What is typed to find one leaves the first found in sight over the keyboard, also on a phone on its side.
        find.tap()
        find.typeText("accent")
        XCTAssertTrue(row("font.brand").waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("colour.leaf").waitForExistence(timeout: 5))
        sleep(1)
        shot("theme-turn-2-found")
        XCTAssertLessThanOrEqual(row("colour.leaf").frame.maxY, app.keyboards.firstMatch.frame.minY, "found, and in sight")
        find.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        row("item.accent").tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "picked, what can be done with it is there")
        XCTAssertTrue(find.waitForNonExistence(timeout: 5), "in the list's place")
        XCTAssertTrue(names("Accent"))
        shot("theme-turn-3-settings")
        let stood = turn.frame, tagsStood = tags.frame
        turn.tap()
        let next = row("item.inviteTitle")
        XCTAssertTrue(next.waitForExistence(timeout: 5), "all of them again, with what is picked in sight")
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        XCTAssertEqual(turn.frame.midX, stood.midX, accuracy: 1, "the way back is where the way there was")
        XCTAssertEqual(turn.frame.midY, stood.midY, accuracy: 1)
        XCTAssertEqual(tags.frame.midX, tagsStood.midX, accuracy: 1)
        shot("theme-turn-4-list")

        // Back without picking anything, and by the bar's own button there and back.
        turn.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(names("Accent"))
        let bars = app.buttons.matching(NSPredicate(format: "label == 'Outline'")).firstMatch
        bars.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        bars.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))

        // Something changed, the foot is there on both sides, and what is picked is in sight over it.
        let plum = app.buttons.matching(NSPredicate(format: "identifier == 'Sites.theme.palette' AND label == 'plum'")).firstMatch
        for _ in 0..<4 where !plum.isHittable { element("Sites.theme.panel").swipeUp(velocity: .slow) }
        plum.tap()
        let changes = element("Sites.theme.changes")
        XCTAssertTrue(changes.waitForExistence(timeout: 10))
        turn.tap()
        XCTAssertTrue(row("item.accent").waitForExistence(timeout: 5))
        XCTAssertTrue(changes.exists && element("Sites.theme.hold").exists)
        XCTAssertLessThanOrEqual(row("item.accent").frame.maxY, changes.frame.minY)
        shot("theme-turn-5-changed")

        // A tap on the page turns it back too.
        app.staticTexts.matching(NSPredicate(format: "label == 'Manage your jobs'")).firstMatch.tap()
        XCTAssertTrue(row("item.accent").waitForNonExistence(timeout: 10))
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        shot("theme-turn-6-page")
    }

    /// On an upright iPhone it is a sheet, put away for the panel at the foot of the screen once something in it is picked.
    func testTheThemesListIsASheetOnAnUprightPhone() throws {
        app.launchArguments += ["--hub", "--themed"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Theme"].firstMatch.tap()
        app.buttons["Outline"].firstMatch.tap()
        let sheet = app.navigationBars["Fonts and Colours"].firstMatch, text = app.buttons.matching(identifier: "Sites.theme.row.item.text").firstMatch
        guard sheet.waitForExistence(timeout: 5) else { throw XCTSkip("wide enough to have it beside the page") }
        shot("theme-sheet-1")
        for _ in 0..<4 where !text.isHittable { element("Sites.theme.list").swipeUp(velocity: .slow) }
        text.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("Sites.theme.only").waitForExistence(timeout: 10), "picked, what can be done with it is there")
        XCTAssertFalse(element("Sites.turn").exists, "a panel that goes away has no other side")
        XCTAssertTrue(element("Sites.theme.names").exists)
        shot("theme-sheet-2")
    }

    /// A phone turned on its side with something picked, as a Duo that is opened: what was at the foot of the screen stands beside the
    /// page, and has its other side. Upright again it is at the foot, and has none.
    func testThePanelGoesBesideThePageAndBack() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("iOS 26 ends the app when it is turned with a panel up: obs_myaqy4hb_4cef16eb") }
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments += ["--hub", "--themed"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        guard !element("Sites.outline").waitForExistence(timeout: 3) else { throw XCTSkip("wide enough however it is held") }
        let turn = element("Sites.turn"), words = app.staticTexts.matching(NSPredicate(format: "label == 'Manage your jobs'")).firstMatch
        func hold(_ way: UIDeviceOrientation) { XCUIDevice.shared.orientation = way; sleep(2) }
        for (tool, panel, list) in [("Theme", "Sites.theme.only", "Sites.theme.list"), ("Blocks", "Sites.inspector", "Sites.outline")] {
            app.buttons[tool].firstMatch.tap()
            sleep(1)  // the theme's looks at the page first
            words.tap()
            XCTAssertTrue(element(panel).waitForExistence(timeout: 10), tool)
            XCTAssertFalse(turn.exists, "\(tool), at the foot")
            hold(.landscapeLeft)
            guard app.windows.firstMatch.frame.width > 700 else { throw XCTSkip("too narrow for the settings to stand beside the page") }
            XCTAssertTrue(turn.waitForExistence(timeout: 5), "\(tool), beside the page")
            XCTAssertTrue(element(panel).exists)
            turn.tap()
            XCTAssertTrue(element(list).waitForExistence(timeout: 5))
            hold(.portrait)
            XCTAssertTrue(element(panel).waitForExistence(timeout: 5), "\(tool), at the foot again, with what is picked")
            XCTAssertFalse(turn.exists)
            shot("foot-\(tool)")
            hold(.landscapeLeft)
            XCTAssertTrue(element(list).waitForExistence(timeout: 5), "\(tool), as it was left")
            shot("beside-\(tool)")
            turn.tap()
            XCTAssertTrue(element(panel).waitForExistence(timeout: 5))
            hold(.portrait)
            // At the foot it lies over the strip, and the other tool.
            element("SiteAppBar.closeSettings").tap()
            XCTAssertTrue(element(panel).waitForNonExistence(timeout: 5))
        }
    }

    /// *Compare*, opened on the test site, once everything of its kind has been drawn.
    private func compare(_ kind: String) -> XCUIElement {
        app.launchArguments += ["--ask", "--pressed"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        element("GlassTopBar.trailingMenu").tap()
        XCTAssertTrue(app.buttons["Compare"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Compare"].firstMatch.tap()
        XCTAssertTrue(element("Sites.question.\(kind)").waitForExistence(timeout: 10))
        element("Sites.question.\(kind)").tap()
        let says = element("Sites.compare.says"), reading = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Drawing the' OR label == 'Reading the site'")).firstMatch
        XCTAssertTrue(says.waitForExistence(timeout: 30), "some have been read")
        XCTAssertTrue(reading.waitForNonExistence(timeout: 60), "and then all of them")
        sleep(1)
        shot("compare-\(kind)")
        return says
    }
    private func compared(_ what: String, _ words: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "Sites.compare.\(what).\(words)")).firstMatch }

    /// Every button of a site is on one sheet, by how it looks. A tap goes to one where it is, on a card that is there on no day too.
    func testEveryButtonIsOnOneSheet() {
        let says = compare("Buttons"), red = compared("look", "Red, white words")
        XCTAssertTrue(says.label.contains("buttons on"), says.label)
        for _ in 0..<3 where !red.isHittable { app.swipeUp(velocity: 700) }
        XCTAssertTrue(red.isHittable, "the one of a winter that has gone, by its look")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'Sites.compare.look.' AND identifier CONTAINS 'outline'")).firstMatch.exists, "and one with a line round it")
        shot("compare-Buttons-odd")
        red.tap()
        let winter = compared("thing", "offers/props/items/1/card/layout/children/1")
        XCTAssertTrue(winter.waitForExistence(timeout: 10))
        shot("compare-Buttons-look")
        winter.tap()
        XCTAssertTrue(says.waitForNonExistence(timeout: 5), "the sheet is away")
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 15), "and it is picked on its page")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'Sites.phrase' AND (label CONTAINS 'Only in winter' OR value CONTAINS 'Only in winter')")).firstMatch.waitForExistence(timeout: 10), "with its words")
        sleep(1)
        shot("compare-Buttons-page")
    }

    /// Peter, 31 December 2026: "It’s not sounding very extensible". So a question is made from anything on a page, with no code for it:
    /// a heading is tapped, the others like it are found, and that is kept under a name.
    func testAQuestionIsMadeFromAnythingOnAPage() {
        app.launchArguments += ["--pressed", "-ripul.sites.questions", ""]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        let heading = app.staticTexts["An offer"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 20))
        heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 15))
        element("Sites.actions").tap()
        XCTAssertTrue(app.buttons["Find All Like This"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Find All Like This"].firstMatch.tap()
        let found = element("Sites.ask.found"), size = element("Sites.ask.way.size")
        XCTAssertTrue(found.waitForExistence(timeout: 20))
        XCTAssertTrue(size.waitForExistence(timeout: 5), "how large it is, to choose by")
        sleep(1)
        shot("ask-1-facts")
        XCTAssertTrue(app.staticTexts["Bold"].exists, "by how it looks, and not only by how it is set")
        let first = found.label, part = element("Sites.ask.way.set.part")
        part.tap()
        app.buttons["Same"].firstMatch.tap()
        XCTAssertTrue(wait { found.label != first }, "there are fewer that are a card's title too: \(first)")
        size.tap()
        app.buttons["Ignore"].firstMatch.tap()
        XCTAssertTrue(wait { size.label.contains("Ignore") }, size.label)
        shot("ask-2-chosen")
        element("Sites.ask.show").tap()
        XCTAssertTrue(element("Sites.compare.says").waitForExistence(timeout: 30))
        shot("ask-3-found")
        element("Sites.compare.save").tap()
        let box = app.alerts.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.typeText("Headings")
        app.alerts.buttons["Save"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(found.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("Sites.question.Headings").waitForExistence(timeout: 5), "with the ones that were there")
        XCTAssertTrue(element("Sites.question.Buttons").exists)
        shot("ask-4-kept")
    }

    /// The same of its text boxes, filled in or empty, and each on its own form.
    func testEveryTextBoxIsOnOneSheet() {
        let says = compare("Text Boxes")
        XCTAssertTrue(says.label.contains("boxes on"), says.label)
        // On a light card, just over the name of its form.
        let under = app.staticTexts["Ask us"].firstMatch.frame
        XCTAssertGreaterThan(light(at: CGPoint(x: under.minX + 3, y: under.minY - 9)), 0.8, "with a picture of one, and not a black one")
        app.buttons["Empty"].firstMatch.tap()
        sleep(3)
        shot("compare-Text Boxes-empty")
        compared("look", "").tap()
        let box = compared("thing", "ask_us")
        XCTAssertTrue(box.waitForExistence(timeout: 10), "each with its form")
        box.tap()
        XCTAssertTrue(says.waitForNonExistence(timeout: 5), "the sheet is away")
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 15), "and the box is picked on its form")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'Sites.holder' AND label CONTAINS 'Anything at all'")).firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot("compare-Text Boxes-form")
    }

    /// A form that is one of the page's blocks has its boxes under it there, and one is picked by its line as by a tap on it.
    func testTheOutlineHasAFormThatIsOnThePage() {
        app.launchArguments += ["--ask"]
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Outline"].firstMatch.tap()
        let list = element("Sites.outline")
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["On This Page"].firstMatch.exists, "it is the page's, and not the form's alone")
        func line(_ name: String) -> XCUIElement { list.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch }
        let question = line("Question"), reply = line("Reply to")
        for one in ["Page header", "Ask", "Ask us", "Anything at all", "Question", "Reply to", "Mine"] { XCTAssertTrue(line(one).waitForExistence(timeout: 5), one) }
        XCTAssertGreaterThan(question.frame.minX, line("Ask").frame.minX)
        hold(question)
        choose(app.buttons["Move Down"].firstMatch)
        XCTAssertTrue(wait { question.frame.minY > reply.frame.minY }, "it is under the other")
        shot("ask-1-outline")
        question.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 10))
        let name = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'Sites.phrase.Name' AND elementType IN %@", [XCUIElement.ElementType.textView, .textField].map(\.rawValue))).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the settings of the box")
        XCTAssertEqual(name.value as? String, "Question")
        shot("ask-2-picked")
    }

    private func carry(_ one: XCUIElement, to place: XCUIElement, _ height: Double) {
        one.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.6, thenDragTo: place.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: height)), withVelocity: 400, thenHoldForDuration: 0.4)
        sleep(1)
    }

    /// The sites are shown as rows, or as pictures in two sizes, as the app's other lists are. The device remembers which.
    func testTheListIsShownThreeWays() {
        app.launch()
        let scratch = card("Scratch"), old = card("Old copy")
        XCTAssertTrue(scratch.waitForExistence(timeout: 30), "the list of sites")
        XCTAssertEqual(scratch.frame.minY, old.frame.minY, accuracy: 1, "side by side at first")
        make("Customers")
        XCTAssertTrue(folder("Customers").waitForExistence(timeout: 5))
        shot("view-0-small")
        show("Large Thumbnails")
        XCTAssertGreaterThan(scratch.frame.width, app.windows.firstMatch.frame.width * 0.8, "one across")
        shot("view-1-large")
        show("List")
        XCTAssertLessThan(scratch.frame.height, 90)
        XCTAssertGreaterThanOrEqual(scratch.frame.height, 44)
        shot("view-2-list")
        drag(old, to: folder("Customers"))
        XCTAssertTrue(wait(for: folder("Customers"), toSay: "1 site"), "a row is dragged as a picture is")

        app.terminate()
        app.launchArguments.append("--as-left")
        app.launch()
        XCTAssertTrue(scratch.waitForExistence(timeout: 30))
        XCTAssertLessThan(scratch.frame.height, 90, "still a list")
    }

    /// The phones a site is left with are there the next time: which they are, their pages, and how they stand.
    func testASiteHasItsPhonesTheNextTime() {
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        card("Scratch").tap()
        justEdit()
        app.buttons["Side by Side"].firstMatch.tap()
        put("iPhone SE")
        app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 1).tap()
        app.buttons["Reports"].firstMatch.tap()
        XCTAssertTrue(wait(for: app.buttons.matching(identifier: "Sites.phone.page").element(boundBy: 1), toSay: "Reports"))
        shot("again-0-left")
        goBack()
        XCTAssertTrue(app.buttons["Sites.back"].waitForNonExistence(timeout: 5))
        sleep(1)

        func asLeft(_ when: String) {
            card("Scratch").tap()
            justEdit()
            XCTAssertTrue(app.buttons["Phone: iPhone SE"].waitForExistence(timeout: 10), when)
            XCTAssertEqual(models(), ["iPhone 17", "iPhone SE"], when)
            let pages = app.buttons.matching(identifier: "Sites.phone.page").allElementsBoundByIndex.map(\.label)
            XCTAssertEqual(pages, ["Page: Home", "Page: Reports"], when)
            XCTAssertTrue(app.buttons["Sites.phone.add"].exists, "\(when), side by side")
        }
        asLeft("gone back into")
        sleep(1)
        shot("again-1-back")

        // One at a time, the one in hand is the one seen.
        app.buttons["One Phone"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Sites.phone.add"].waitForNonExistence(timeout: 5))
        let shown = app.buttons.matching(identifier: "Sites.phone.size").allElementsBoundByIndex.first(where: \.isHittable)?.label
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.terminate()
        app.launchArguments.append("--as-left")
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30))
        card("Scratch").tap()
        justEdit()
        sleep(1)
        XCTAssertFalse(app.buttons["Sites.phone.add"].exists, "one at a time, as it was")
        XCTAssertEqual(app.buttons.matching(identifier: "Sites.phone.size").allElementsBoundByIndex.first(where: \.isHittable)?.label, shown)
        shot("again-2-relaunched")
        app.buttons["Side by Side"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Phone: iPhone SE"].waitForExistence(timeout: 10), "and the other is still beside it")
    }

    /// Ripul puts iOS's tab bar away and draws its own. The app inside a site's phone has a bar too, and nothing it does
    /// with that one reaches Ripul's.
    func testTheAppsHiddenBarStaysAway() {
        app.launchArguments.append("--own-bar")
        app.launch()
        XCTAssertTrue(card("Scratch").waitForExistence(timeout: 30), "the list of sites")
        let said = app.staticTexts["OwnBar.said"].firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 5))
        var heard: [String] = []
        func hear(_ when: String) { sleep(1); heard.append("\(when): \(said.label)") }
        hear("the list")
        card("Scratch").tap()
        justEdit()
        hear("a site")
        shot("own-0-site")
        app.buttons["Sites.phone.page"].firstMatch.tap()
        app.buttons["Reports"].firstMatch.tap()
        hear("another page")
        app.buttons["Side by Side"].firstMatch.tap()
        put("iPhone SE")
        hear("two phones")
        app.buttons["One Phone"].firstMatch.tap()
        app.buttons["Sites.way.play"].firstMatch.tap()
        hear("in use")
        shot("own-1-use")
        goBack()
        hear("back")
        print("[TRY] " + heard.joined(separator: " / "))
        XCTAssertTrue(heard.allSatisfy { $0.hasSuffix("is away") }, heard.joined(separator: " / "))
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

    /// Hold a tile, or a line of the outline, down for its menu. It can be dragged too, and iOS keeps that lift half way while the menu is up.
    private func hold(_ tile: XCUIElement) {
        letItRest()
        tile.press(forDuration: 1)
    }

    /// Hold a tile down, move it there, stay a moment and let go. Held any longer its menu opens, and a finger that then
    /// moves towards the menu picks from it, as on the Home Screen.
    private func drag(_ tile: XCUIElement, to place: XCUIElement, andHold seconds: Double = 0.3) {
        letItRest()
        tile.press(forDuration: 0.6, thenDragTo: place, withVelocity: 600, thenHoldForDuration: seconds)
    }

    /// In place of XCTest's own wait for what moves, which the lift would keep for a minute at every step from here on.
    private func letItRest() {
        sleep(1)
        Settling.skipsAnimations = true
    }

    private func folder(_ name: String) -> XCUIElement { app.buttons["Sites.folder.\(name)"].firstMatch }

    /// A new folder where the list is, from the bar.
    private func make(_ name: String) {
        app.buttons["GlassTopBar.actionButton"].firstMatch.tap()
        self.name(name)
    }

    /// From a menu or a question that has come to rest: iOS takes no tap while one is still opening, and with `letItRest`
    /// nothing else waits for it.
    private func choose(_ button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(button)")
        var stood = CGRect.null
        for _ in 0..<10 {
            let stands = button.frame
            if stands == stood { break }
            stood = stands
            usleep(500_000)
        }
        button.tap()
    }

    /// Answers what a folder is to be called.
    private func name(_ words: String, _ button: String = "Create") {
        let box = app.alerts.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.tap()
        box.typeText(words)
        choose(app.alerts.buttons[button])
        XCTAssertTrue(box.waitForNonExistence(timeout: 5))
    }

    /// From a menu, and the one that opens in it.
    private func pick(_ item: String, _ next: String) {
        choose(app.buttons[item].firstMatch)
        XCTAssertTrue(app.buttons[next].firstMatch.waitForExistence(timeout: 5))
        shot("order-0-move")
        choose(app.buttons[next].firstMatch)
    }

    private func show(_ view: String) {
        app.buttons["Sites.layout"].firstMatch.tap()
        XCTAssertTrue(app.buttons[view].firstMatch.waitForExistence(timeout: 5))
        app.buttons[view].firstMatch.tap()
        sleep(1)
    }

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

    /// From the open menu of phones, where they are by year.
    private func pickPhone(_ model: String) {
        if model != "iPhone SE" {
            let year = model.hasPrefix("iPhone Duo") ? "iPhone Duo" : model == "iPhone Air" ? "iPhone 17" : "iPhone \(model.filter(\.isNumber))"
            XCTAssertTrue(app.buttons[year].firstMatch.waitForExistence(timeout: 5), year)
            app.buttons[year].firstMatch.tap()
        }
        let one = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", model + ", ")).firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 5), model)
        one.tap()
    }

    private func put(_ model: String) {
        app.buttons["Sites.phone.add"].firstMatch.tap()
        pickPhone(model)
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

    /// Asked again until it is so.
    private func wait(_ isSo: () -> Bool) -> Bool {
        for _ in 0..<40 { if isSo() { return true }; usleep(250_000) }
        return false
    }

    private func any(_ words: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch }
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
        // Of the app, and not the device's first screen: on an open Duo that is the one that is off.
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}

/// How long XCTest waits before each step: until nothing is animated, or a minute.
enum Settling {
    /// Set while iOS leaves an animation half way on purpose.
    nonisolated(unsafe) static var skipsAnimations = false
    nonisolated(unsafe) private static var isWatched = false

    static func watch() {
        skipsAnimations = false
        let wait = NSSelectorFromString("waitForQuiescenceIncludingAnimationsIdle:usingActivity:isPreEvent:")
        guard !isWatched, let process = NSClassFromString("XCUIApplicationProcess"), let method = class_getInstanceMethod(process, wait) else { return }
        isWatched = true
        typealias Wait = @convention(c) (AnyObject, Selector, Bool, Bool, Bool) -> Void
        let asItWas = unsafeBitCast(method_getImplementation(method), to: Wait.self)
        let instead: @convention(block) (AnyObject, Bool, Bool, Bool) -> Void = { asItWas($0, wait, $1 && !skipsAnimations, $2, $3) }
        method_setImplementation(method, imp_implementationWithBlock(instead))
    }
}
