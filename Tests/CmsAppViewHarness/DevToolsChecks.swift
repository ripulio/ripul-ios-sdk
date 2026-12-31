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
        // What it fills in goes by its name, and typed out in braces is one like it.
        change("Good ", in: "Large title", from: "Good Time of day", to: "Hello, {timeOfDay}", reads: "Hello, ", shot: "greeting", staysOpen: true)
        XCTAssertEqual(box("Large title").value as? String, "Hello, Time of day")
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
        change("Invite a friend", in: "Heading", to: "Bring a friend", shot: "layout")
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
        open("How it looks")
        // What isn't set waits to be asked for, and is typed in where it comes up.
        let add = app.buttons["Add Width"].firstMatch, width = app.textFields["Sites.field.width"].firstMatch
        XCTAssertFalse(width.exists, "an empty box says nothing of the block")
        for _ in 0..<4 where !add.isHittable { settings.swipeUp(velocity: .slow) }
        add.tap()
        XCTAssertTrue(width.waitForExistence(timeout: 5))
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
        XCTAssertEqual(box("Small heading").value as? String, "Hours", "every letter, in the box it began in")
        XCTAssertTrue(words("HOURS").waitForExistence(timeout: 5) || words("Hours").exists, "and the page says it")
        XCTAssertFalse(app.buttons["Add Small heading"].exists, "it has it now")
        XCTAssertTrue(app.staticTexts["Shift timing"].exists, "it is still called by its title")
        shot("add-2-typed")
        app.typeText("\n")
        open("When it shows")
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

    /// Peter, 28 December 2026: "why can I edit the instance of a specific card, a specific role?" Whichever card is tapped it is
    /// one design, with the same to change, that says how many it is for and when each of its texts is there.
    func testADesignIsOneForAllItsCards() {
        launch("--dev-tools", "--designs")
        startEditing()
        words("KFC").tap()
        let settings = element("Sites.inspector")
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let grip = element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -260)))
        XCTAssertTrue(app.staticTexts["One design for 2 cards"].waitForExistence(timeout: 5))
        XCTAssertTrue(says("when it has rules") && says("when it has no rules"), "when each is there")
        XCTAssertTrue(says("Not on KFC"))
        XCTAssertFalse(app.buttons["Delete Active card design"].exists, "nothing that would take the list away with it")
        shot("design-1-kfc")
        app.buttons["The next card"].firstMatch.tap()
        XCTAssertTrue(says("Not on Harbour Café"), "another of them stands for it, with the same texts")
        shot("design-2-next")

        // Its words, and how they look.
        words("No overtime rules").tap()
        let small = box("Small text")
        XCTAssertTrue(small.waitForExistence(timeout: 5))
        let look = app.buttons["Sites.look.Small text"].firstMatch
        for _ in 0..<4 where !look.isHittable { settings.swipeUp(velocity: .slow) }
        look.tap()
        XCTAssertTrue(says("What decides"))
        shot("design-3-look")
        let copy = app.buttons["Sites.tool.duplicate"].firstMatch
        for _ in 0..<6 where !copy.isHittable { settings.swipeUp(velocity: .slow) }
        shot("design-4-tools")
        copy.tap()
        let twice = XCTNSPredicateExpectation(predicate: NSPredicate { [app] _, _ in (app?.staticTexts.matching(NSPredicate(format: "label == 'No overtime rules'")).count ?? 0) >= 2 }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [twice], timeout: 5), .completed, "the page has it twice")
    }

    /// Peter, 28 December 2026, shown it drawn: "love it, let's do it". A block's settings list every card it can have. One that
    /// isn't on the phone says why, and is there while it is changed.
    func testACardThatIsNotThereIsShownWhileItIsChanged() {
        launch("--dev-tools", "--designs")
        startEditing()
        words("KFC").tap()
        XCTAssertTrue(element("Sites.inspector").waitForExistence(timeout: 10))
        let grip = element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -260)))
        XCTAssertFalse(element("Sites.actions").exists, "a design is no one card's to move or delete")
        app.buttons["Sites.holder"].firstMatch.tap()
        XCTAssertTrue(says("2 cards on the page now"))
        /// A card's line in the list is one thing to press, and says all of itself.
        func line(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'Sites.line.item' AND label BEGINSWITH %@", start)).firstMatch }
        let jobs = line("KFC, Harbour Café"), tax = line("Tax year ended")
        XCTAssertTrue(jobs.waitForExistence(timeout: 5) && jobs.label.contains("2 cards, one for each in “my job totals”"), "by what they are on the phone: \(jobs.label)")
        XCTAssertTrue(tax.label.contains("Not showing: only") && tax.label.contains("when “Tax ended” is yes"), "and why the other isn't there: \(tax.label)")
        XCTAssertLessThan(jobs.frame.minY, tax.frame.minY)
        XCTAssertFalse(words("See what changed").exists)
        shot("away-1-list")

        tax.tap()
        XCTAssertTrue(says("Not on the page now"))
        XCTAssertTrue(app.staticTexts["Not on the page now"].firstMatch.isHittable, "its settings start at their top")
        XCTAssertTrue(words("See what changed").waitForExistence(timeout: 5), "it is on the phone, to be changed where it is seen")
        shot("away-2-changed")

        // One button for all that can be done with it.
        element("Sites.actions").tap()
        let up = app.buttons["Move Up"].firstMatch
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Duplicate"].firstMatch.exists && app.buttons["Delete"].firstMatch.exists)
        shot("away-3-menu")
        up.tap()
        XCTAssertTrue(says("Not on the page now"), "it is still what is picked")
        app.buttons["Sites.holder"].firstMatch.tap()
        XCTAssertTrue(words("See what changed").waitForNonExistence(timeout: 5), "and gone again, for everybody")
        XCTAssertTrue(jobs.waitForExistence(timeout: 5))
        XCTAssertLessThan(tax.frame.minY, jobs.frame.minY, "it was moved")
        shot("away-4-moved")
    }

    /// What a text fills in is a tag among its words: chosen from a list by what it says, and written as one of its examples.
    func testAValueIsChosenAndNotTypedOut() {
        launch("--dev-tools", "--jobs")
        startEditing()
        words("Team Member").tap()
        let body = box("Body"), keyboard = app.keyboards.firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        XCTAssertEqual(body.value as? String, "Role", "by its name, and not as the site keeps it")
        shot("value-1-tag")
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.typeText(" · ")
        atRest(element("Sites.insert.Body")).tap()
        let pay = app.buttons["Pay"].firstMatch
        XCTAssertTrue(pay.waitForExistence(timeout: 5), "what there is, under the text")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "in the keyboard's room")
        XCTAssertEqual(pay.value as? String, "£1,103.20", "with what it says for this job")
        XCTAssertTrue(body.isHittable && pay.isHittable, "and the text is in sight over it")
        shot("value-2-list")
        pay.tap()
        XCTAssertTrue(words("Team Member · £1,103.20").waitForExistence(timeout: 5), "the page says it")
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "and typing goes on after it")
        app.typeText(" so far")
        XCTAssertTrue(words("Team Member · £1,103.20 so far").waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "Role · Pay so far")
        shot("value-3-typed")

        // A tap on it says how it is written, and does not type.
        atRest(body).coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 84, dy: body.frame.height / 2)).tap()
        let whole = app.buttons["£1,103, whole pounds"].firstMatch
        XCTAssertTrue(whole.waitForExistence(timeout: 5), "from what it says each way")
        XCTAssertTrue(body.isHittable && app.buttons["£1,103.20, pounds and pence"].firstMatch.isHittable, "with the text, and the way it is written now, in sight")
        shot("value-4-ways")
        whole.tap()
        XCTAssertTrue(words("Team Member · £1,103 so far").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Barista · £412 so far"].firstMatch.exists, "and the other jobs are there to see")
        shot("value-5-whole")
        XCTAssertFalse(keyboard.exists)
        // Straight on to the list, and typing goes on once something is chosen, though the keyboard was away.
        app.buttons["Sites.insert.Body"].firstMatch.tap()
        let shifts = app.buttons["Shifts"].firstMatch
        XCTAssertTrue(shifts.waitForExistence(timeout: 5))
        for _ in 0..<4 where !shifts.isHittable { element("Sites.inspector").swipeUp(velocity: .slow) }
        shifts.tap()
        XCTAssertTrue(words("Team Member · £1,103 so far 12").waitForExistence(timeout: 5), "after the last word typed")
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "Role · Pay so far Shifts")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(body.value as? String, "Role · Pay so far ", "one press takes all of it out")
        atRest(body).coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 84, dy: body.frame.height / 2)).tap()
        let out = app.buttons["Take Pay out"].firstMatch
        for _ in 0..<4 where !out.isHittable { element("Sites.inspector").swipeUp(velocity: .slow) }
        out.tap()
        XCTAssertTrue(words("Team Member so far").waitForExistence(timeout: 5))
        XCTAssertTrue(whole.waitForNonExistence(timeout: 5))

        // One that isn't there is said to be missing, before anybody is shown nothing.
        for _ in 0..<4 where !body.isHittable { element("Sites.inspector").swipeDown(velocity: .slow) }
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.typeText(" {payy}")
        XCTAssertTrue(app.staticTexts["Nothing in my job totals is called “payy”, so it shows nothing."].waitForExistence(timeout: 5))
        shot("value-6-missing")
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

    /// The square of colour opens the panel up: the two choices are pictures of the page, a colour given goes from one to the
    /// other, and one press puts the old one back.
    func testTheThemeOpensUpAndExplainsItself() {
        launch("--dev-tools", "--themed")
        startEditing()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10))
        element("SiteAppBar.more").tap()
        app.buttons["Theme"].firstMatch.tap()
        let names = element("SiteAppBar.names")
        XCTAssertTrue(names.waitForExistence(timeout: 10), "the button for the names on the page")
        XCTAssertEqual(names.value as? String, "On")
        sleep(2)
        shot("opens-0-names")
        names.tap()
        XCTAssertEqual(names.value as? String, "Off")
        shot("opens-0-no-names")
        names.tap()
        pick("Under the header", expecting: "Quiet text")
        shot("opens-1-small")
        XCTAssertTrue(says("Quiet text, and what follows it") && says("Everything that follows Text"), "a choice for each step, in plain words")
        // By what it says: the page gives all that is on it its own name. The grip's begins the same way.
        func square(_ says: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", says)).firstMatch }
        square("Show more, with").tap()
        XCTAssertTrue(words("What should change?").waitForExistence(timeout: 10))
        sleep(2)
        shot("opens-2-large")
        XCTAssertFalse(element("Sites.theme.back").exists, "nothing to put back yet")
        let colour = app.buttons.matching(NSPredicate(format: "identifier == 'Sites.theme.palette' AND label == 'plum'")).firstMatch
        for _ in 0..<3 where !colour.isHittable { element("Sites.theme.panel").swipeUp(velocity: .slow) }
        colour.tap()
        let back = element("Sites.theme.back")
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        sleep(2)
        shot("opens-3-alone")
        for _ in 0..<4 where !element("Sites.theme.everywhere").isHittable { element("Sites.theme.panel").swipeDown(velocity: .slow) }
        element("Sites.theme.everywhere").tap()
        XCTAssertTrue(words("Text points at plum now. Ink is as it was.").waitForExistence(timeout: 10), "it is pointed at, and ink isn't painted over")
        sleep(2)
        shot("opens-4-everywhere")
        for _ in 0..<5 where !back.isHittable { element("Sites.theme.panel").swipeUp(velocity: .slow) }
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 10), "as it was")
        app.buttons.matching(NSPredicate(format: "label == 'Show less'")).firstMatch.tap()
        XCTAssertTrue(words("What should change?").waitForNonExistence(timeout: 5), "small again")
        shot("opens-5-small")
    }

    /// Peter, 30 December 2026, of the colour square beside a name: "This is dangerous as it allows decoupling from the theme
    /// without realising it". A colour that follows the theme has no picker, says so, and leaves it only when that is asked for.
    func testAColourFollowsTheThemeUntilItIsToldNotTo() {
        launch("--dev-tools", "--themed")
        startEditing()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10))
        words("Both of you").tap()
        let settings = element("Sites.inspector"), look = app.buttons["Sites.look.Text"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertTrue(says("Invite note"), "the text goes by the theme's name for it")
        for _ in 0..<4 where !look.isHittable { settings.swipeUp(velocity: .slow) }
        look.tap()
        let grip = element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -300)))
        let colour = element("Sites.field.color.menu"), well = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Another colour'")).firstMatch
        XCTAssertTrue(colour.waitForExistence(timeout: 5))
        XCTAssertEqual(colour.value as? String, "Invite note, follows the theme")
        XCTAssertFalse(well.exists, "nothing beside it that would take its place")
        XCTAssertTrue(says("The theme decides what has this tag. The rest is set here."))
        shot("follows-1")
        colour.tap()
        XCTAssertTrue(app.buttons["Use Another Name"].firstMatch.waitForExistence(timeout: 5))
        shot("follows-2-menu")
        app.buttons["Fixed Colour, Just Here…"].firstMatch.tap()
        XCTAssertTrue(says("No longer follows the theme"))
        XCTAssertTrue(well.waitForExistence(timeout: 5))
        shot("follows-3-fixed")
        app.buttons["Follow “Invite note” Again"].firstMatch.tap()
        XCTAssertTrue(well.waitForNonExistence(timeout: 5))
        XCTAssertEqual(colour.value as? String, "Invite note, follows the theme")
        colour.tap()
        app.buttons["Change “Invite note” Everywhere…"].firstMatch.tap()
        XCTAssertTrue(element("Sites.theme.panel").waitForExistence(timeout: 10), "the theme's own settings of it")
        XCTAssertTrue(app.staticTexts["Invite note"].firstMatch.waitForExistence(timeout: 5))
        shot("follows-4-theme")
    }

    /// The same of how large and heavy words are, which came with their name: "certain aspects of the site have drifted from
    /// being theme controlled" (Peter, 30 December 2026). In the theme it is changed for all that have the name.
    func testASizeFollowsTheThemeUntilItIsToldNotTo() {
        launch("--dev-tools", "--themed")
        startEditing()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10))
        words("Both of you").tap()
        let settings = element("Sites.inspector"), look = app.buttons["Sites.look.Text"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        for _ in 0..<4 where !look.isHittable { settings.swipeUp(velocity: .slow) }
        look.tap()
        let grip = element("Sites.grip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: -300)))
        let size = element("Sites.field.style.menu"), weight = element("Sites.field.weight.menu")
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertEqual(size.value as? String, "Invite note, 15, follows the theme", "the name, as its colour has it, and what that gives")
        XCTAssertEqual(weight.value as? String, "Invite note, Medium, follows the theme")
        shot("size-1-follows")
        // Another name, from here as from the colour: one name says all three.
        size.tap()
        app.buttons["Use Another Name"].firstMatch.tap()
        let other = app.buttons["Invite title · 20, bold"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5), "each with what it gives")
        shot("size-1-names")
        other.tap()
        XCTAssertEqual(size.value as? String, "Invite title, 20, follows the theme")
        XCTAssertEqual(weight.value as? String, "Invite title, Bold, follows the theme")
        XCTAssertEqual(element("Sites.field.color.menu").value as? String, "Invite title, follows the theme")
        shot("size-1-other")
        // Or one nobody has yet, which looks as this does until it is changed.
        size.tap()
        app.buttons["Use Another Name"].firstMatch.tap()
        app.buttons["New Name…"].firstMatch.tap()
        let box = app.alerts.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.typeText("Welcome line")
        shot("size-1-new")
        app.alerts.buttons["Add"].firstMatch.tap()
        let named = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Welcome line, 20, follows the theme'"), object: size)
        XCTAssertEqual(XCTWaiter().wait(for: [named], timeout: 5), .completed)
        XCTAssertEqual(element("Sites.field.color.menu").value as? String, "Welcome line, follows the theme")
        shot("size-1-named")
        // And back, from the weight's. The panel is over the bar with Undo on it.
        weight.tap()
        app.buttons["Use Another Name"].firstMatch.tap()
        app.buttons["Invite note · 15, medium"].firstMatch.tap()
        XCTAssertEqual(size.value as? String, "Invite note, 15, follows the theme")
        size.tap()
        app.buttons["Its Own Size and Weight, Just Here…"].firstMatch.tap()
        XCTAssertTrue(says("Size and weight no longer follow the theme"))
        XCTAssertEqual(size.value as? String, "15, its own", "it looks as it did")
        XCTAssertFalse(weight.exists, "and its weight is a setting like any other")
        shot("size-2-own")
        app.buttons["Follow “Invite note” Again"].firstMatch.tap()
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        XCTAssertEqual(size.value as? String, "Invite note, 15, follows the theme")
        size.tap()
        app.buttons["Change “Invite note” Everywhere…"].firstMatch.tap()
        let panel = element("Sites.theme.panel"), number = element("Sites.theme.size"), more = app.buttons["Size, Increment"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the theme's own settings of it")
        XCTAssertTrue(number.waitForExistence(timeout: 5))
        for _ in 0..<4 where !number.isHittable { pull(panel, by: -70) }
        let text = words("Both of you"), stood = text.frame.height
        shot("size-3-theme")
        for _ in 0..<5 { more.tap() }
        XCTAssertEqual(number.label, "20")
        XCTAssertGreaterThan(text.frame.height, stood, "drawn larger on the page behind it")
        element("Sites.theme.weight").tap()
        app.buttons["Bold"].firstMatch.tap()
        let changes = element("Sites.theme.changes")
        XCTAssertTrue(changes.waitForExistence(timeout: 10))
        XCTAssertEqual(changes.label, "2 Changes", "this, and the new name")
        shot("size-4-changed")
        changes.tap()
        XCTAssertTrue(words("Invite note is 20, bold instead of 15, medium").waitForExistence(timeout: 10))
        shot("size-5-review")
    }

    /// The fonts of the theme go by names, and each name says what it is on every device: "the token has explicit mappings for the
    /// OS" (Peter, 30 December 2026). From a word on the page to the name of its font, and what that is on Android chosen, seen on
    /// the page, and taken back.
    func testAFontIsAnotherOnAndroidByItsName() {
        launch("--dev-tools", "--themed")
        startEditing()
        app.buttons["tabbar.home"].firstMatch.tap()
        XCTAssertTrue(words("Good ").waitForExistence(timeout: 10))
        element("SiteAppBar.more").tap()
        app.buttons["Theme"].firstMatch.tap()
        XCTAssertTrue(element("SiteAppBar.names").waitForExistence(timeout: 10))
        pick("Both of you", expecting: "Invite note")
        let panel = element("Sites.theme.panel"), font = element("Sites.theme.fontRow")
        XCTAssertTrue(font.waitForExistence(timeout: 5), "the font its words are in, by name")
        for _ in 0..<6 where !font.isHittable { pull(panel, by: -70) }
        XCTAssertEqual(font.value as? String, "Brand font, Avenir Next")
        shot("font-0-name")
        font.tap()
        let android = element("Sites.theme.font.android"), web = element("Sites.theme.font.web")
        XCTAssertTrue(android.waitForExistence(timeout: 10))
        XCTAssertTrue(says("Every word on the site"))
        XCTAssertEqual(android.label, "Android: Nunito Sans. Chosen for you")
        XCTAssertEqual(web.label, "Web: Nunito Sans. Chosen for you, where a device has no Avenir Next")
        shot("font-1-devices")
        let text = words("Both of you"), wide = text.frame.width
        android.tap()
        XCTAssertEqual(android.value as? String, "On the phone now")
        let change = element("Sites.theme.font.change")
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        XCTAssertFalse(element("Sites.theme.font.again").exists, "nothing was said yet, so there is nothing to take back")
        for _ in 0..<4 where !change.isHittable { pull(panel, by: -70) }
        change.tap()
        let find = app.searchFields.firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 10))
        sleep(2)
        shot("font-2-choose")
        find.tap()
        find.typeText("Libre")
        let libre = element("Sites.theme.fonts.font.Libre Baskerville")
        XCTAssertTrue(libre.waitForExistence(timeout: 5))
        libre.tap()
        XCTAssertTrue(libre.waitForNonExistence(timeout: 5))
        XCTAssertTrue(android.waitForExistence(timeout: 5))
        XCTAssertEqual(android.label, "Android: Libre Baskerville. Your choice")
        // It is fetched, and the page behind is drawn in it: a much wider one.
        for _ in 0..<20 where text.frame.width <= wide * 1.05 { usleep(250_000) }
        XCTAssertGreaterThan(text.frame.width, wide * 1.05, "drawn as Android will")
        shot("font-3-android")
        let changes = element("Sites.theme.changes")
        XCTAssertTrue(changes.waitForExistence(timeout: 10))
        changes.tap()
        XCTAssertTrue(words("On Android, Brand font is Libre Baskerville instead of Nunito Sans").waitForExistence(timeout: 10))
        shot("font-4-review")
        app.buttons["Done"].firstMatch.tap()
        let again = element("Sites.theme.font.again")
        for _ in 0..<4 where !again.isHittable { pull(panel, by: -70) }
        XCTAssertEqual(again.label, "Go Back to Nunito Sans")
        again.tap()
        XCTAssertTrue(again.waitForNonExistence(timeout: 5))
        XCTAssertEqual(android.label, "Android: Nunito Sans. Chosen for you")
        XCTAssertTrue(changes.waitForNonExistence(timeout: 5), "as if nothing had been said")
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
        XCTAssertTrue(element("SiteAppBar.names").waitForExistence(timeout: 10), "names on the page, where Blocks has Add")
        XCTAssertFalse(element("SiteAppBar.add").exists, "there is no block to add with it")

        // Beside its words, on the card itself.
        pick("Second card", expecting: "Card", beside: 200)
        shot("theme-2-card")
        pick("First card", expecting: "Text")
        shot("theme-2-picked")
        let first = element("Sites.theme.only")
        XCTAssertGreaterThan(first.frame.minY, element("Sites.theme.panel").frame.minY + 40, "the panel begins at its top for the second thing picked too")
        XCTAssertFalse(element("Sites.theme.everywhere").exists, "nothing but Text and what follows it has ink: no choice to make")
        // A finger going up a slider scrolls what it is in, and one going along it mixes.
        let exact = app.textFields["Sites.theme.exact"].firstMatch, hue = element("Sites.theme.slider.Hue")
        // A little at a time: a swipe takes a short panel past it. In sight is above the screen's foot, with room to go up.
        let panel = element("Sites.theme.panel"), foot = panel.frame.maxY - 60
        for _ in 0..<8 where hue.frame.maxY > foot { pull(panel, by: -70) }
        XCTAssertTrue(hue.frame.minY > panel.frame.minY + 110 && hue.frame.maxY <= foot, "in sight: \(hue.frame) of \(panel.frame)")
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
    private func pick(_ start: String, expecting title: String, beside: CGFloat = 0) {
        let there = words(start)
        XCTAssertTrue(there.waitForExistence(timeout: 10), start)
        there.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: beside, dy: 0)).tap()
        XCTAssertTrue(element("Sites.theme.panel").waitForExistence(timeout: 10), "the panel comes up")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), "\(start) is coloured by \(title)")
    }

    /// A form is no part of the page it opens over, and a tap on one found nothing (Peter, 29 December 2026: "I cannot tap on the
    /// form to bring up a property inspector"). Each of its boxes comes up as anything on a page does.
    func testAFormIsChangedInTheAppThatRunsIt() {
        launch("--dev-tools", "--forms")
        startEditing()
        element("SiteAppBar.use").tap()
        XCTAssertTrue(element("SiteAppBar.edit").waitForExistence(timeout: 5))
        app.buttons["Change my job"].firstMatch.tap()
        XCTAssertTrue(words("Workplace").waitForExistence(timeout: 10), "the form, as people have it")
        XCTAssertFalse(words("Hours a week").exists, "asked only of somebody full-time")
        element("SiteAppBar.edit").tap()
        XCTAssertTrue(element("SiteAppBar.use").waitForExistence(timeout: 5))
        shot("form-1-open")

        change("Workplace", in: "Name", to: "Where you work", shot: "form")
        // One of its choices is tapped, and has the words of it.
        change("Full-time", in: "Choice 1", to: "All week")
        // The line under a box is that box's.
        words("Before tax").tap()
        XCTAssertTrue(box("Line under it").waitForExistence(timeout: 10))
        XCTAssertEqual(box("Name").value as? String, "Hourly rate")
        XCTAssertTrue(says("Your pay"), "and it says what it is in")
        shot("form-2-under")
        close(box("Name"))
        // Its title, on the header or in iOS's own bar, is the whole form's.
        app.staticTexts["Tesco"].firstMatch.tap()
        XCTAssertTrue(box("Save button").waitForExistence(timeout: 10), "the whole of it")
        say("Keep it", in: box("Save button"))
        XCTAssertTrue(app.buttons["Keep it"].firstMatch.waitForExistence(timeout: 10), "the form says it")
        shot("form-3-whole")
        close(box("Save button"))

        // It is saved with the site and published as anything else is.
        element("SiteAppBar.publish").tap()
        XCTAssertTrue(app.buttons["Sites.publish.go"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(says("Form “Change a job”") || words("Form “Change a job”").exists, "Publish names the form")
        shot("form-4-publish")
    }

    /// One that opens as a sheet becomes a page to be changed: iOS brings a sheet up over the whole of the screen.
    func testAFormThatIsASheetIsChangedAsAPage() {
        launch("--dev-tools", "--forms")
        startEditing()
        element("SiteAppBar.use").tap()
        XCTAssertTrue(element("SiteAppBar.edit").waitForExistence(timeout: 5))
        app.buttons["Write a note"].firstMatch.tap()
        XCTAssertTrue(words("Your note").waitForExistence(timeout: 10))
        shot("sheet-1-open")
        element("SiteAppBar.edit").tap()
        XCTAssertTrue(element("SiteAppBar.use").waitForExistence(timeout: 5))
        sleep(1)
        change("Your note", in: "Name", to: "What to remember", shot: "sheet")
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

    /// Said on the page or in the settings, whether or not it can be pressed.
    private func says(_ words: String) -> Bool { app.staticTexts.matching(NSPredicate(format: "label == %@", words)).firstMatch.waitForExistence(timeout: 5) || app.buttons.matching(NSPredicate(format: "label == %@", words)).firstMatch.exists }

    /// One of the settings' headings, brought into sight and opened.
    private func open(_ heading: String) {
        let group = element("Sites.group.\(heading)")
        for _ in 0..<8 where !group.isHittable { element("Sites.inspector").swipeUp(velocity: .slow) }
        if (group.value as? String)?.hasPrefix("Closed") == true { group.tap() }
    }

    /// The bar is under them, where they come up over the page's foot.
    private func closeSettings() { close(contentBox) }

    /// Pressed as the keyboard was on its way back up, ✕ was no longer where it had been found (28 December 2026, twice in a day).
    private func close(_ box: XCUIElement) {
        let cross = element("SiteAppBar.closeSettings")
        if app.keyboards.firstMatch.waitForExistence(timeout: 2) { atRest(cross).tap() } else { cross.tap() }
        XCTAssertTrue(box.waitForNonExistence(timeout: 5), "the settings are put away")
    }

    /// The box the text block's words are typed in.
    private var contentBox: XCUIElement { box("Words") }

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

    /// A simulator puts its keyboard away while a test types, and the settings go down with it and come up again: a tap
    /// meant for something there lands beside it.
    private func atRest(_ there: XCUIElement) -> XCUIElement {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard is back")
        var stood = CGRect.null
        for _ in 0..<12 {
            let stands = there.frame
            if stands == stood { break }
            stood = stands
            usleep(400_000)
        }
        return there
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
        let group = descendants(matching: .any)["Sites.group.How it looks"].firstMatch
        let add = buttons["Add Corners"].firstMatch, box = textFields["Sites.field.borderRadius"].firstMatch
        for _ in 0..<20 where !group.isHittable && !add.isHittable { settings.swipeUp() }
        // As a person left it the last time.
        if !add.isHittable, (group.value as? String)?.hasPrefix("Closed") == true { group.tap() }
        for _ in 0..<8 where !add.isHittable { settings.swipeUp(velocity: .slow) }
        shot("low-box-1")
        add.tap()
        XCTAssertTrue(box.waitForExistence(timeout: 5))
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
