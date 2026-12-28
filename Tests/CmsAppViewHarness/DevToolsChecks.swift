import XCTest

/// The developer tools in an app's dev build (docs/dev-and-prod-builds.md): the card on its Settings
/// page, signing in to Ripul, and the site edited in the app that is running it.
final class DevToolsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait  // a test that failed on its side leaves it there
        app = XCUIApplication()
        app.launchEnvironment["PLAYGROUND_SITE_KEY"] = ScratchSite.key
    }

    func testTheSiteIsEditedInTheAppThatRunsIt() {
        launch("--dev-tools")
        startEditing()

        // A tap picks a block, and its settings come up. Nothing on the page acts on it.
        words("Settings.").tap()
        XCTAssertTrue(contentBox.waitForExistence(timeout: 10), "the block's settings, with the words it says")
        XCTAssertTrue((contentBox.value as? String ?? "").hasPrefix("Settings."))
        shot("dev-2-settings")
        say("Changed in the app")
        XCTAssertTrue(words("Changed in the app").waitForExistence(timeout: 10), "the running app draws the draft")
        XCTAssertFalse(card.exists, "the card is no part of the page being edited")
        shot("dev-3-changed")
        closeSettings()

        // The bars still work while editing, and with nothing in hand so does the page.
        element("SiteAppBar.use").tap()
        XCTAssertTrue(element("SiteAppBar.edit").waitForExistence(timeout: 5))
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open shift detail"].waitForExistence(timeout: 10))
        app.buttons["Open shift detail"].tap()
        XCTAssertTrue(words("One shift, pushed").waitForExistence(timeout: 10), "a link on the page goes where it does")

        // Published, the app shows it at once, with the card back on Settings.
        element("SiteAppBar.publish").tap()
        let publish = app.buttons["Sites.publish.go"].firstMatch
        XCTAssertTrue(publish.waitForExistence(timeout: 10))
        publish.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Sites.notice"].firstMatch.waitForExistence(timeout: 10), "says it is published, with a way back")
        element("SiteAppBar.stop").tap()
        XCTAssertTrue(element("SiteAppBar.stop").waitForNonExistence(timeout: 5))
        openSettings()
        XCTAssertTrue(words("Changed in the app").waitForExistence(timeout: 10))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        shot("dev-6-published")
    }

    func testChangesNotPublishedAreKeptAsADraft() {
        launch("--dev-tools")
        startEditing()
        words("Settings.").tap()
        XCTAssertTrue(contentBox.waitForExistence(timeout: 10))
        say("Only a draft")
        XCTAssertTrue(words("Only a draft").waitForExistence(timeout: 10))
        closeSettings()
        element("SiteAppBar.stop").tap()
        let stop = app.buttons.matching(NSPredicate(format: "label == 'Stop Editing' AND identifier != 'SiteAppBar.stop'")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "asked first, because something is unpublished")
        shot("dev-4-stop")
        stop.tap()
        XCTAssertTrue(words("Settings.").waitForExistence(timeout: 10), "the app goes back to the live site")
        XCTAssertFalse(words("Only a draft").exists)
        card.tap()
        let draft = element("DevTools.draft")
        XCTAssertTrue(draft.waitForExistence(timeout: 10), "and the draft is there to carry on with")
        shot("dev-5-draft")
        draft.tap()
        XCTAssertTrue(words("Only a draft").waitForExistence(timeout: 10))
    }

    func testABlockIsPickedOnAPageWithAPinnedHeader() {
        launch("--dev-tools")
        startEditing()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10), "the draft's Home")
        shot("dev-7-pinned")
        words("Second card").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 5), "the card's settings")
        shot("dev-8-pinned-picked")
        XCTAssertEqual(box("Title").value as? String, "Second card", "of the one card tapped, not the first of them or the header")

        // Up from the card to the block it is one of, and down to another card.
        app.buttons.matching(NSPredicate(format: "identifier == 'Sites.holder' AND label == 'Pinned cards'")).firstMatch.tap()
        let name = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Pinned cards' OR value == 'Pinned cards'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "the whole block's settings")
    }

    /// Whatever draws them and however deep they are kept, the words on a page come up to be typed over.
    func testAnyWordsOnThePageAreTypedOver() {
        launch("--dev-tools")
        startEditing()
        // The page's own title, in iOS's bar.
        change("Settings", in: "Title", to: "Choices")
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10), "the draft's Home")
        change("Good ", in: "Greeting", from: "Good {timeOfDay}", to: "Hello, {timeOfDay}", reads: "Hello, ", shot: "greeting", staysOpen: true)
        // While one is typed the page is there to see and to tap, and the keyboard goes on to the next.
        words("First card").tap()
        XCTAssertTrue(box("Title").waitForExistence(timeout: 5))
        XCTAssertEqual(box("Title").value as? String, "First card")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(" of all")
        XCTAssertTrue(words("First card of all").waitForExistence(timeout: 5), "typed with no tap in its box")
        shot("words-next")
        close(box("Title"))
        change("Earned", in: "Label", to: "Paid", shot: "tile")
        change("Invite a friend", in: "Headline", to: "Bring a friend", shot: "layout")
        change("Support articles", in: "Label", to: "Help", shot: "row")
    }

    /// A box takes the keyboard with the site as it was, and goes on taking words.
    func testAnEmptyBoxIsTypedIn() {
        launch("--dev-tools")
        startEditing()
        words("Shift timing").tap()
        let settings = element("Sites.inspector")
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        // The block the card is one of, pulled up by its grip: its size is its own.
        let grip = element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -300)))
        app.buttons["Sites.holder"].firstMatch.tap()
        let group = element("Sites.group.Size and spacing")
        for _ in 0..<6 where !group.isHittable { settings.swipeUp(velocity: .slow) }
        group.tap()
        let width = app.textFields["Sites.field.width"].firstMatch
        for _ in 0..<4 where !width.isHittable { settings.swipeUp(velocity: .slow) }
        width.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "it takes the keyboard")
        sleep(1)
        XCTAssertFalse(element("SiteAppBar.undo").isEnabled, "with nothing changed")
        shot("box-1-empty")
        app.typeText("200px")
        XCTAssertEqual(width.value as? String, "200px", "every letter, in the box it began in")
        XCTAssertTrue(element("SiteAppBar.undo").isEnabled, "and that is a change")
        shot("box-2-typed")
    }

    /// What a card hasn't got waits under Add. Pressed, it is there to be typed in, letter after letter in the one box, and
    /// the page shows it; a day is chosen on a calendar.
    func testWhatACardHasNotGotIsAdded() {
        launch("--dev-tools")
        startEditing()
        words("Shift timing").tap()
        let settings = element("Sites.inspector")
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let grip = element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -300)))
        func press(_ name: String) {
            let chip = app.buttons["Add \(name)"].firstMatch
            for _ in 0..<8 where !chip.isHittable { settings.swipeUp(velocity: .slow) }
            XCTAssertTrue(chip.isHittable, name)
            chip.tap()
        }
        press("Small heading")
        shot("add-1-asked")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "it is typed in at once")
        app.typeText("Hours")
        XCTAssertEqual(app.textFields["Sites.field.eyebrow"].firstMatch.value as? String, "Hours", "every letter, in the box it began in")
        XCTAssertTrue(words("HOURS").waitForExistence(timeout: 5) || words("Hours").exists, "and the page says it")
        XCTAssertFalse(app.buttons["Add Small heading"].exists, "it has it now")
        XCTAssertTrue(app.staticTexts["Shift timing"].exists, "it is still called by its title")
        shot("add-2-typed")
        app.typeText("\n")
        press("From this day")
        let day = app.buttons.matching(NSPredicate(format: "label == 'Any day'")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        for _ in 0..<6 where !day.isHittable { settings.swipeDown(velocity: .slow) }
        day.tap()
        let choose = app.buttons["Choose"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        shot("add-3-calendar")
        choose.tap()
        XCTAssertTrue(day.waitForNonExistence(timeout: 5), "the day is there instead")
        shot("add-4-day")
    }

    /// One that was scrolled to, and not on screen as its group opened (B171).
    func testALowBoxOverThePagesFootIsTypedIn() {
        launch("--dev-tools")
        startEditing()
        words("Shift timing").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        app.buttons["Sites.holder"].firstMatch.tap()
        app.typeInTheLastBox(shot)
    }

    /// Beside the page the keyboard comes up over the settings' foot, where this box is (B171). For a phone wide
    /// enough on its side: `PHONE=iPhone-16-Pro-Max`.
    func testALowBoxBesideThePageIsTypedIn() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launch("--dev-tools")
        startEditing()
        // An iPhone 16 has them over the page's foot, where they rise for a keyboard.
        guard app.windows.firstMatch.frame.width > 900 else { throw XCTSkip("too narrow for the settings to stand beside the page") }
        words("Shift timing").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        app.buttons["Sites.holder"].firstMatch.tap()
        let close = element("SiteAppBar.closeSettings"), stood = close.frame.minY
        app.typeInTheLastBox(shot) { XCTAssertEqual(close.frame.minY, stood, accuracy: 1, "the settings stay where they are") }
    }

    /// The first tap each time editing begins, and those after it with the settings up beside the page
    /// or over its foot.
    func testEveryTapOnThePageLands() {
        launch("--dev-tools")
        startEditing()
        var lost: [String] = []
        for round in 1...3 {
            if round > 1 {
                card.tap()
                XCTAssertTrue(element("DevTools.edit").waitForExistence(timeout: 10))
                element("DevTools.edit").tap()
                XCTAssertTrue(element("SiteAppBar.use").waitForExistence(timeout: 15))
            }
            for (tap, name) in ["Shift timing", "Reminders", "Shift timing"].enumerated() {
                words(name).tap()
                let shows = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: box("Title"))
                if XCTWaiter().wait(for: [shows], timeout: 2) != .completed { lost.append("round \(round) tap \(tap + 1)") }
            }
            if round == 1 { shot("taps") }
            close(box("Title"))
            element("SiteAppBar.stop").tap()
            XCTAssertTrue(card.waitForExistence(timeout: 10), "the app is back as it was")
        }
        XCTAssertEqual(lost, [], "\(lost.count) of 9 taps did nothing")
    }

    /// Theme in hand, a word says what colours it, and the running app is drawn in the change.
    func testTheThemeIsChangedInTheAppThatRunsIt() {
        launch("--dev-tools", "--themed")
        startEditing()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10), "the draft's Home")
        element("SiteAppBar.more").tap()
        let theme = app.buttons["Theme"].firstMatch
        XCTAssertTrue(theme.waitForExistence(timeout: 5), "one of the ways to work, in the bar's menu")
        shot("theme-1-menu")
        theme.tap()
        XCTAssertFalse(element("SiteAppBar.add").isEnabled, "there is no block to add with it")

        // This card's words are the whole of it to a test, so the tap lands beside them.
        pick("Second card", expecting: "Card")
        shot("theme-2-card")
        pick("First card", expecting: "Text")
        shot("theme-2-picked")
        // Everywhere. A finger going up a slider scrolls what it is in, and one going along it mixes.
        element("Sites.theme.everywhere").tap()
        let exact = app.textFields["Sites.theme.exact"].firstMatch, hue = element("Sites.theme.slider.Hue")
        for _ in 0..<4 where !hue.isHittable { element("Sites.theme.panel").swipeUp(velocity: .slow) }
        let was = exact.value as? String, stood = hue.frame.minY
        pull(hue, by: -60)
        shot("theme-3-scrolled")
        XCTAssertEqual(exact.value as? String, was, "scrolled, and not mixed")
        XCTAssertLessThan(hue.frame.minY, stood, "and it did scroll")
        let along = hue.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        along.press(forDuration: 0.05, thenDragTo: along.withOffset(CGVector(dx: 80, dy: 6)))
        XCTAssertNotEqual(exact.value as? String, was, "mixed")
        shot("theme-3-mixed")
        // By its exact value, a short pull further down: the changes have come up over it.
        for _ in 0..<4 where exact.frame.maxY > element("Sites.theme.hold").frame.minY { pull(element("Sites.theme.slider.Strength"), by: -60) }
        say("#C2410C", in: exact)
        app.typeText("\n")
        let changes = element("Sites.theme.changes")
        XCTAssertTrue(changes.waitForExistence(timeout: 10))
        XCTAssertEqual(changes.label, "1 Change")
        shot("theme-3-changed")
        // Held, the app is as people have it; let go, as the draft has it.
        element("Sites.theme.hold").press(forDuration: 1.5)
        changes.tap()
        XCTAssertTrue(words("Ink goes from #2B2140 to #C2410C").waitForExistence(timeout: 10))
        XCTAssertTrue(words("Live").waitForExistence(timeout: 10) && words("This change").exists, "in pictures of the app itself")
        shot("theme-4-review")
        app.buttons["Done"].firstMatch.tap()
        element("SiteAppBar.closeSettings").tap()
        XCTAssertTrue(element("Sites.theme.panel").waitForNonExistence(timeout: 5))

        // Undone from the bar, the typed colour and then the mixed one, and the app used for a moment: Edit takes up the same tool.
        element("SiteAppBar.undo").tap()
        XCTAssertTrue(element("SiteAppBar.undo").isEnabled, "each is a step of its own")
        element("SiteAppBar.undo").tap()
        element("SiteAppBar.use").tap()
        XCTAssertTrue(element("SiteAppBar.edit").waitForExistence(timeout: 5))
        shot("theme-5-undone")
        element("SiteAppBar.edit").tap()
        pick("Invite a friend", expecting: "Text")
        shot("theme-6-low")
        XCTAssertFalse(changes.exists, "the change went with the undo")
    }

    /// The panel beside the page, as on a phone opened out: what is typed in it stands clear of the
    /// keyboard. On its side, for a phone wide enough: `PHONE=iPhone-17-Pro-Max`.
    func testWhatIsTypedBesideThePageIsInSight() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launch("--dev-tools", "--themed")
        startEditing()
        guard app.windows.firstMatch.frame.width > 700 else { throw XCTSkip("too narrow for the settings to stand beside the page") }

        use("Theme")
        pick("Shift timing", expecting: "Text")
        shot("beside-1-theme")
        let exact = app.textFields["Sites.theme.exact"].firstMatch
        let panel = element("Sites.theme.panel")
        for _ in 0..<10 where exact.frame.maxY > panel.frame.maxY - 8 { pull(panel, by: -70) }
        typed(in: exact, "beside-2-exact")
    }

    /// A finger up or down from here, that stops before it lifts.
    private func pull(_ here: XCUIElement, by points: CGFloat) {
        let start = here.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Take up this way of working from the bar's menu.
    private func use(_ tool: String) {
        element("SiteAppBar.more").tap()
        let line = app.buttons[tool].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), "\(tool) is in the bar's menu")
        line.tap()
    }

    /// Tap this box, and see that the keyboard isn't over it.
    private func typed(in box: XCUIElement, _ picture: String) {
        XCTAssertTrue(box.waitForExistence(timeout: 5), picture)
        box.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "the keyboard is up")
        sleep(1)  // the settings and the keyboard come to rest
        shot(picture)
        XCTAssertFalse(element("SiteAppBar.undo").isEnabled, "nothing typed yet, so nothing changed")
        XCTAssertLessThanOrEqual(box.frame.maxY, keyboard.frame.minY, "what is typed is in sight")
        app.typeText("\n")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
    }

    /// Tap these words with Theme in hand, and see its panel name what colours them.
    private func pick(_ start: String, expecting title: String) {
        let there = words(start)
        XCTAssertTrue(there.waitForExistence(timeout: 10), start)
        there.tap()
        XCTAssertTrue(element("Sites.theme.panel").waitForExistence(timeout: 10), "the panel comes up")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), "\(start) is coloured by \(title)")
    }

    func testAnAppWithoutTheToolsHasNoCard() {
        launch()
        XCTAssertTrue(words("Settings.").waitForExistence(timeout: 30))
        XCTAssertFalse(card.exists)
    }

    // MARK: -

    private func launch(_ arguments: String...) {
        app.launchArguments = ["--fresh", "--page", "settings"] + arguments
        app.launch()
    }

    private func startEditing() {
        XCTAssertTrue(card.waitForExistence(timeout: 30), "the card on the Settings page")
        shot("dev-0-card")
        card.tap()
        let signIn = element("DevTools.signIn")
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        signIn.tap()
        let enter = app.webViews.buttons["Let me in"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15), "Ripul's sign-in page")
        enter.tap()
        let edit = element("DevTools.edit")
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "signed in, back on the tools")
        shot("dev-1-tools")
        edit.tap()
        XCTAssertTrue(element("SiteAppBar.use").waitForExistence(timeout: 15), "the bar over the app")
    }

    private func openSettings() {
        // A phone's bar keeps it under More; a wide screen has room for every tab.
        let tab = app.buttons["tabbar.settings"].firstMatch
        if tab.exists { return tab.tap() }
        app.buttons["More"].firstMatch.tap()
        let row = element("tabbar.settings")
        if row.waitForExistence(timeout: 5) { row.tap() } else { app.staticTexts["Settings"].firstMatch.tap() }
    }

    private var card: XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Developer tools' AND identifier != 'DevTools'")).firstMatch }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func words(_ start: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH[c] %@", start)).firstMatch }

    /// Said on the page, or by its title: an open Duo's bar tells a test its new name and goes on
    /// giving the old one for the words it draws.
    private func onPage(_ start: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "(elementType == %d AND label BEGINSWITH[c] %@) OR (elementType == %d AND identifier BEGINSWITH[c] %@)",
                                                             XCUIElement.ElementType.staticText.rawValue, start, XCUIElement.ElementType.navigationBar.rawValue, start)).firstMatch
    }

    /// The bar is under them, where they come up over the page's foot.
    private func closeSettings() { close(contentBox) }

    private func close(_ box: XCUIElement) {
        element("SiteAppBar.closeSettings").tap()
        XCTAssertTrue(box.waitForNonExistence(timeout: 5), "the settings are put away")
    }

    /// The box the text block's words are typed in.
    private var contentBox: XCUIElement { box("Content") }

    /// The box for the words of this name.
    private func box(_ name: String) -> XCUIElement {
        let kinds = [XCUIElement.ElementType.textView, .textField].map(\.rawValue)
        return app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND elementType IN %@", "Sites.phrase.\(name)", kinds)).firstMatch
    }

    /// Put these words in the box, in place of what is there.
    private func say(_ words: String, in box: XCUIElement? = nil) {
        let box = box ?? contentBox
        // After its last word, for the deletes to take them all.
        box.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.9)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "the bar's window takes the keyboard")
        let before = (box.value as? String) ?? ""
        box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: before.count) + words)
    }

    /// Tap these words on the page and type others over them, and see the page say those.
    private func change(_ seen: String, in name: String, from kept: String? = nil, to next: String, reads: String? = nil, shot: String? = nil, staysOpen: Bool = false) {
        let there = words(seen)
        XCTAssertTrue(there.waitForExistence(timeout: 10), seen)
        for _ in 0..<4 where !there.isHittable { app.swipeUp(velocity: .slow) }
        there.tap()
        let box = box(name)
        XCTAssertTrue(box.waitForExistence(timeout: 10), "\(seen): its words come up")
        XCTAssertEqual(box.value as? String, kept ?? seen)
        if let shot { self.shot("words-\(shot)-1") }
        say(next, in: box)
        XCTAssertTrue(onPage(reads ?? next).waitForExistence(timeout: 10), "\(next): the page says it")
        if let shot { self.shot("words-\(shot)-2") }
        if !staysOpen { close(box) }
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}

extension XCUIApplication {
    /// Opens a block's own size, scrolls to its last box, low in its list, and types in it.
    func typeInTheLastBox(_ shot: (String) -> Void, whileUp: () -> Void = {}) {
        let settings = descendants(matching: .any)["Sites.inspector"].firstMatch
        let group = descendants(matching: .any)["Sites.group.Size and spacing"].firstMatch
        let box = textFields["Sites.field.borderWidth"].firstMatch
        for _ in 0..<20 where !group.isHittable && !box.isHittable { settings.swipeUp() }
        // As a person left it the last time.
        if !box.isHittable, group.value as? String == "Closed" { group.tap() }
        for _ in 0..<8 where !box.isHittable { settings.swipeUp(velocity: .slow) }
        shot("low-box-1")
        box.tap()
        XCTAssertTrue(keyboards.firstMatch.waitForExistence(timeout: 5), "it takes the keyboard")
        sleep(1)
        shot("low-box-2")
        XCTAssertTrue(keyboards.firstMatch.exists, "and keeps it")
        XCTAssertLessThanOrEqual(box.frame.maxY, keyboards.firstMatch.frame.minY, "and is seen over it")
        whileUp()
        typeText("2px")
        XCTAssertEqual(box.value as? String, "2px", "every letter")
        shot("low-box-3")
    }
}
