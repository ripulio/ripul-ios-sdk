import StoreKitTest
import XCTest

/// A site that sells, on an iPhone with Apple's test store: a locked room, the paywall the server chose, a purchase, and
/// the room. Nothing here is the museum's own code: its pages, words and plans are all its site's and its server's.
final class MembershipChecks: XCTestCase {
    private let app = XCUIApplication()
    private var store: SKTestSession!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let key = MuseumOfferKey()
        store = try SKTestSession(contentsOf: key.configuration(Bundle(for: Self.self)))
        store.resetToDefaultState()
        store.clearTransactions()
        store.disableDialogs = true
        app.launchArguments = ["--membership"]
        app.launchEnvironment["MUSEUM_KEY"] = key.handed
        app.launch()
        XCTAssertTrue(label("Members only").waitForExistence(timeout: 20), "the room says it is locked")
    }

    override func tearDown() { store?.clearTransactions() }

    private func label(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
    private func sees(_ text: String, _ seconds: TimeInterval = 10, line: UInt = #line) {
        XCTAssertTrue(label(text).waitForExistence(timeout: seconds), "never saw “\(text)”", line: line)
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
    /// By their words, as a person finds them.
    private func button(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }
    private func tab(_ name: String) { app.tabBars.buttons[name].tap() }
    /// The museum's staff change something, and whoever was on the paywall comes back to it.
    private func staff(_ change: String) {
        tab("Staff")
        XCTAssertTrue(button(change).waitForExistence(timeout: 5))
        button(change).tap()
    }

    func testALockedRoomOpensOnceTheyAreAMember() {
        shot("1-locked")
        label("Print room").tap()
        sees("The print room is for members")
        sees("£39.99", 20)
        sees("Save 33%")
        sees("Start 7 days free")
        sees("7 days free, then £39.99 a year")
        XCTAssertFalse(label("Refreshing content").exists, "nobody pulled the page, so nothing spins over the clock")
        shot("2-paywall")

        button("Monthly").tap()
        sees("Join for £4.99 a month")
        sees("£4.99 a month. Renews until you cancel")
        shot("3-monthly-chosen")

        button("Yearly").tap()
        sees("Start 7 days free")
        button("Start 7 days free").tap()
        sees("Twelve prints from the store", 20)
        sees("You joined with the standard offer")
        shot("4-open")

        app.navigationBars.buttons.firstMatch.tap()
        sees("Open to members")
        XCTAssertFalse(label("Members only").exists, "the lock has gone from the list too")
        shot("5-unlocked")
        label("Print room").tap()
        sees("Twelve prints from the store")
    }

    /// A page that says itself what it needs, so an address in an email is stopped at its door as a tap is.
    func testAnAddressOpensAMembersPageOnlyForAMember() {
        staff("Follow the newsletter")
        sees("The print room is for members")
        XCTAssertFalse(label("What isn’t on show").exists, "the page itself never opened")
        shot("20-stopped-at-the-door")
        sees("Start 7 days free", 20)
        button("Start 7 days free").tap()
        sees("What isn’t on show", 20)
        XCTAssertFalse(label("The print room is for members").exists, "and nothing is left of the paywall")
        shot("21-in-the-reserve")
        // Now it opens at once.
        staff("Follow the newsletter")
        sees("What isn’t on show")
    }

    /// Somebody who is leaving says why, and the page that follows says itself what it sells for: an offer to stay, which
    /// the server makes them and signs as they take it.
    func testSomebodyLeavingIsAskedToStayAtAPriceOfTheirOwn() {
        joinThenLeave()
        shot("22-asked-to-stay")
        button("Stay for 50% off").tap()
        sees("You joined with the leaving offer", 20)
        sees("You’re a member")
        shot("23-stayed")
        // The paywall itself is about nothing in particular again.
        staff("Follow the newsletter")
        sees("What isn’t on show")
    }

    /// An offer the server signs wrongly: Apple says so first, then the page, and nothing is paid.
    func testAnOfferAppleDoesNotTakeBuysNothing() {
        app.launchEnvironment["MUSEUM_KEY"] = MuseumOfferKey().handed
        app.launch()
        joinThenLeave()
        button("Stay for 50% off").tap()
        let ok = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["OK"]
        XCTAssertTrue(ok.waitForExistence(timeout: 15), "Apple’s own alert")
        shot("24-refused")
        ok.tap()
        sees("The App Store didn’t take this offer")
        XCTAssertEqual(store.allTransactions().count, 1, "never the plan at its full price instead")
    }

    private func joinThenLeave() {
        tab("Membership")
        sees("See memberships")
        label("See memberships").tap()
        sees("Start 7 days free", 20)
        button("Start 7 days free").tap()
        sees("You’re a member", 20)
        label("I’m thinking of leaving").tap()
        let why = app.textFields.firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: 10))
        why.tap()
        why.typeText("More prints")
        button("Send").tap()
        sees("Before you go", 15)
        sees("£2.49 a month for 3 months, then £4.99 a month", 20)
    }

    /// A field in a form that only members have: it stays in its place, a tap opens the paywall over the form, and what
    /// was typed is still there afterwards.
    func testAFieldForMembersKeepsTheFormBehindThePaywall() {
        label("Book a visit").tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Ada")
        XCTAssertTrue(button("Bring a guest, Members").exists, "it says who it is for")
        shot("10-locked-field")
        button("Bring a guest").tap()
        sees("The print room is for members")
        sees("Start 7 days free", 20)
        button("Start 7 days free").tap()
        let guest = app.switches.firstMatch
        XCTAssertTrue(guest.waitForExistence(timeout: 20), "the field is theirs now")
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "Ada", "and what they typed is still there")
        shot("11-open-field")
        button("Book").tap()
        staffSees("Bookings: with a guest")
    }

    /// Without a plan the form is sent without the field, required or not.
    func testAFieldSomebodyDoesNotHaveIsNotSent() {
        label("Book a visit").tap()
        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Grace")
        button("Book").tap()
        staffSees("Bookings: alone")
    }

    /// A visit from when they were a member keeps its guest, whatever they pay now: it shows, and is sent as it was.
    func testWhatARecordAlreadyHasIsKeptBehindItsLock() {
        sees("Change Grace’s visit")
        label("Change Grace’s visit").tap()
        let guest = app.switches.firstMatch
        XCTAssertTrue(guest.waitForExistence(timeout: 10), "what is there stays in sight")
        XCTAssertFalse(guest.isEnabled)
        XCTAssertEqual(guest.value as? String, "1")
        XCTAssertTrue(button("Bring a guest, Members").exists)
        shot("12-kept-behind-its-lock")
        button("Book").tap()
        staffSees("Bookings: with a guest")
    }

    private func staffSees(_ words: String, line: UInt = #line) {
        sees("Any day this month", 15, line: line)
        staff("Show the bookings")
        sees(words, line: line)
    }

    /// What is sold, and how it is worded, changes on the server. The app is the same one, still running.
    func testTheOfferChangesOnTheServerAndThePaywallWithIt() {
        label("Print room").tap()
        sees("The print room is for members")
        sees("£39.99", 20)
        app.navigationBars.buttons.firstMatch.tap()
        staff("Change the offer")
        tab("Visit")
        label("Print room").tap()
        sees("Half-term in the print room")
        sees("£0.99 a month for 3 months, then £4.99")
        XCTAssertFalse(label("£39.99").exists, "the yearly plan is no longer on offer")
        shot("6-half-term")
        button("Join for £4.99").tap()
        sees("You joined with the half-term offer", 20)
    }

    func testWithNoServerNobodyIsShownAPaywall() {
        staff("Server off or on")
        tab("Membership")
        label("See memberships").tap()
        sees("The memberships didn’t load")
        shot("7-no-server")
        staff("Server off or on")
        tab("Membership")
        button("Try again").tap()
        sees("£39.99", 20)
    }

    /// The payment is taken and the server doesn't answer: it is kept, said so, and never closed. It is the plan with no trial:
    /// Apple's test store can go on saying for a while that the check before this one used theirs.
    func testAPaymentTheServerNeverHeardOfIsKept() {
        label("Print room").tap()
        sees("£4.99", 20)
        button("Monthly").tap()
        sees("Join for £4.99 a month")
        staff("Till off or on")
        tab("Visit")
        button("Join for £4.99").tap()
        sees("Payment received. We’re still confirming it.", 20)
        shot("8-kept")
        XCTAssertFalse(button("Join for").exists, "it can't be bought twice")
        // They close the app and open it again. There's still no answer.
        app.launchArguments = ["--membership", "--till-off"]
        app.launch()
        tab("Membership")
        label("See memberships").tap()
        sees("Payment received. We’re still confirming it.", 20)
        XCTAssertFalse(button("Start 7 days free").exists || button("Join").exists)
        shot("9-kept-after-reopening")
        staff("Till off or on")
        tab("Membership")
        button("Check again").tap()
        sees("You joined with the standard offer", 20)
        sees("You’re a member")
        XCTAssertEqual(store.allTransactions().count, 1, "one payment")
    }
}
