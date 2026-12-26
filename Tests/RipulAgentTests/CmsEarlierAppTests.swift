import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore

/// What an app of the same name before this one left on a phone (docs/architecture/cmsEarlierApp.md).
final class CmsEarlierAppTests: XCTestCase {
    private func site(_ json: String) throws -> CmsEarlierApp? { CmsEarlierApp(try JSONDecoder().decode(CmsJSON.self, from: Data(json.utf8))) }

    func testWhatASiteSaysOfItIsReadAndNothingOutOfNothing() throws {
        let app = try XCTUnwrap(site(#"{"notifications":["shop.reminder.","a",""],"places":true,"calendarCopies":{"links":"copies.{me.id}","on":"copies.on"},"run":[{"run":"looks","inputs":{"symbols":"icons.v1","empty":""}},{"run":"looks","inputs":{"x":"y"}},{"run":"none"}]}"#))
        XCTAssertEqual(app.notifications, ["shop.reminder."], "one letter would take in other people's")
        XCTAssertTrue(app.places)
        XCTAssertEqual(app.copies, .init(kind: nil, links: "copies.{me.id}", on: "copies.on", place: nil))
        XCTAssertEqual(app.runs, [.init(run: "looks", inputs: ["symbols": "icons.v1"])])
        for nothing in ["null", "{}", #"{"notifications":[]}"#, #"{"places":"yes"}"#, #"{"calendarCopies":{"on":"x"}}"#, #"{"run":[{"run":"looks"}]}"#] { XCTAssertNil(try site(nothing), nothing) }
        let config = try JSONDecoder().decode(CmsPortalConfig.self, from: Data(#"{"earlierApp":{"places":true}}"#.utf8))
        XCTAssertEqual(CmsEarlierApp(config.earlierApp)?.places, true)
        XCTAssertTrue(CmsPortalConfig.read.contains("earlierApp"), "the copy of a site the phone keeps has it")
    }

    func testANameIsFilledFromThePersonsRowsOnceTheyAreThere() {
        XCTAssertEqual(CmsEarlierApp.queries(["events.*|{me.id}.links", "icons.v1", "{me.id}{plan.tier}"]), ["me", "plan"])
        let rows: [String: [String: CmsJSON]] = ["me": ["id": .number(42)]]
        XCTAssertEqual(CmsEarlierApp.filled("events.*|{me.id}.links") { rows[$0] }, "events.*|42.links")
        XCTAssertEqual(CmsEarlierApp.filled("icons.v1") { rows[$0] }, "icons.v1")
        XCTAssertNil(CmsEarlierApp.filled("events.{me.email}.links") { rows[$0] }, "half a name is somebody else's setting")
        XCTAssertNil(CmsEarlierApp.filled("events.{plan.tier}") { rows[$0] })
    }

    func testASettingIsFoundByItsNameOrAroundAStarAndNeverOneOfThePhones() {
        let all = ["events.https://b|42.links", "events.https://a|42.links", "events.https://a|420.links", "io.ripul.x", "AppleLanguages"]
        XCTAssertEqual(CmsEarlierApp.setting("events.*|42.links", among: all), "events.https://a|42.links")
        XCTAssertNil(CmsEarlierApp.setting("events.*|7.links", among: all))
        XCTAssertEqual(CmsEarlierApp.setting("icons.v1", among: all), "icons.v1")
        for name in ["*", "ev*", "io.ripul.calendar.copies.x", "AppleLanguages", "NSAllowed", "com.apple.x"] { XCTAssertNil(CmsEarlierApp.setting(name, among: all), name) }
    }

    func testWhatItKeptIsGivenAsItWas() {
        XCTAssertEqual(CmsEarlierApp.value(["21": "cup.and.saucer.fill", "22": Data()]), .object(["21": .string("cup.and.saucer.fill")]))
        XCTAssertEqual(CmsEarlierApp.value([1, true, "x", Date()] as [Any]), .array([.number(1), .bool(true), .string("x")]))
        XCTAssertEqual(CmsEarlierApp.value(NSNumber(value: false)), .bool(false))
        XCTAssertNil(CmsEarlierApp.value(nil))
        XCTAssertNil(CmsEarlierApp.value(Date()))
        XCTAssertEqual(CmsEarlierApp.links(["a": "E1", "b": "", "c": 3]), ["a": "E1"])
    }

    func testItsCalendarCopiesBecomeTheSites() {
        let now = ISO8601DateFormatter().date(from: "2026-12-25T12:00:00Z")!, copy = { (at: Double) in CmsCalendarCopy(title: "Fitting", start: now.addingTimeInterval(at), end: now.addingTimeInterval(at + 3600)) }
        var book = CmsCalendarBook()
        // The rows were read before its settings were.
        XCTAssertEqual(book.plan(["a": copy(0), "b": copy(9000)]), [])
        book.adopt(["a": "E1", "gone": "E9", "": "E2", "c": ""], on: true, place: "work")
        XCTAssertTrue(book.on && book.isUsed)
        XCTAssertEqual(book.place, "work")
        XCTAssertEqual(book.plan(["a": copy(0), "b": copy(9000)]), [.init(key: "a", event: "E1", said: nil, says: copy(0))], "one that had no copy still has none")
        book.settle(book.plan(["a": copy(0)]), ["a": .there("E1")], now: now)
        XCTAssertEqual(book.plan(["a": copy(60)]).map(\.event), ["E1"], "a moved event moves the copy that was there")
        XCTAssertEqual(book.plan(["a": copy(0), "new": copy(20_000)]).map(\.key), ["new"], "and a new one is copied, as it was")
        // Once: what is said here afterwards stands.
        book.choose("a", false)
        book.adopt(["a": "E1"], on: false, place: nil)
        XCTAssertFalse(book.wants("a"))
        XCTAssertTrue(book.on)
    }

    func testWhatThePersonSetHereStandsAndABookFromBeforeIsRead() throws {
        var book = CmsCalendarBook()
        book.place = "home"
        book.turn(on: true)
        book.adopt([:], on: false, place: "work")
        XCTAssertEqual([book.place, String(book.on)], ["home", "true"])
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as? [String: Any])
        fields["adopted"] = nil
        let old = try JSONDecoder().decode(CmsCalendarBook.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual([old.place, String(old.on)], ["home", "true"])
        XCTAssertNil(old.adopted)
    }

    func testItsSettingsAreReadAndWhatIsDoneIsKept() async throws {
        let name = "earlier-app-\(UUID().uuidString)", store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(["e1": "EK-1"], forKey: "events.device.https://a|42.links")
        store.set(true, forKey: "events.device.https://a|42.on")
        store.set(["21": "cup.and.saucer.fill"], forKey: "icons.v1")
        let settings = CmsEarlierSettings(store)
        let had = await settings.copies(("events.device.*|42.links", "events.device.*|42.on", "events.device.*|42.place"))
        XCTAssertEqual(had.links, ["e1": "EK-1"])
        XCTAssertTrue(had.on)
        XCTAssertNil(had.place)
        let given = await settings.inputs(["symbols": "icons.v1", "colours": "colours.v1"]), none = await settings.inputs(["colours": "colours.v1"])
        XCTAssertEqual(given, ["symbols": .string(#"{"21":"cup.and.saucer.fill"}"#)], "an action's inputs are text")
        store.set("work", forKey: "place.v1")
        store.set(3, forKey: "count.v1")
        let plain = await settings.inputs(["place": "place.v1", "count": "count.v1"])
        XCTAssertEqual(plain, ["place": .string("work"), "count": .number(3)])
        XCTAssertNil(none)
        let before = await settings.isDone("cms_1", "looks")
        await settings.finish("cms_1", "looks")
        let after = await settings.isDone("cms_1", "looks"), other = await settings.isDone("cms_2", "looks")
        XCTAssertEqual([before, after, other], [false, true, false])
    }

    /// In an app that shows other people's sites, what a site names would be that app's own.
    @MainActor
    func testOnlyAnAppThatSaysItTookAnothersPlaceIsAsked() {
        var config = CmsClientConfig(getToken: { nil })
        XCTAssertFalse(CmsClient(config: config).followsEarlierApp)
        config.followsEarlierApp = true
        XCTAssertTrue(CmsClient(config: config).followsEarlierApp)
        config.keepsNothing = true
        XCTAssertFalse(CmsClient(config: config).followsEarlierApp)
    }
}
