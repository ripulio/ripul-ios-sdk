import XCTest
import RipulTestSupport
@testable import RipulCmsCore

/// A notification on arriving at one of somebody's places, and on leaving it: what the site says of them
/// (`portalConfig.placeReminders`) and when nothing is said.
final class CmsPlaceReminderTests: XCTestCase {
    private func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }

    private func shop() throws -> CmsJSON {
        try json(#"""
        {"setting":"shop_reminders","places":{"query":"my_shops","id":"shop","latitude":"lat","longitude":"lng","radius":20},
         "arrive":{"when":{"rows":"open_visit","empty":true},"title":"You’re near {name}","body":"Ready when you are.","open":{"page":"visit"},
           "buttons":[{"label":"Start","open":{"page":"visit","run":"start_visit","inputs":{"shop_id":"{shop}"},"when":{"rows":"open_visit","empty":true}}},{"label":"","open":{"page":"visit"}}]},
         "leave":{"when":{"rows":"open_visit","empty":false,"matches":{"shop_id":"{shop}"}},"title":"Leaving?","body":"{open_visit.minutes} so far.",
           "buttons":[{"label":"Finish","open":{"page":"visit","run":"end_visit","inputs":{"id":"{open_visit.id}"}}}]}}
        """#)
    }

    private func kept(_ visit: String?) throws -> CmsKeptPlaces {
        let site = try shop(), reminder = try XCTUnwrap(CmsPlaceReminder(site))
        let rows = [["shop": CmsJSON.number(7), "name": .string("Corner Shop"), "lat": .string("51.5"), "lng": .number(-0.12)],
                    ["shop": .number(8), "name": .string("The Annexe"), "lat": .number(51.6), "lng": .number(-0.13)],
                    ["shop": .number(9), "name": .string("Nowhere"), "lat": .number(0), "lng": .number(0)],
                    ["shop": .number(10), "name": .string("Typed by hand"), "lat": .null, "lng": .null]]
        return CmsKeptPlaces(site: "cms_1", reminder: site, places: reminder.places(rows), rows: try visit.map { ["open_visit": try json($0)] } ?? [:])
    }

    func testOnlyPlacesOnTheMapAreWatched() throws {
        let kept = try kept("null")
        XCTAssertEqual(kept.places.map(\.id), ["7", "8"])
        let reminder = try XCTUnwrap(CmsPlaceReminder(try shop()))
        XCTAssertEqual(reminder.radius, 50, "iOS can't tell less")
        XCTAssertEqual(reminder.states, ["open_visit"])
        let many = (1...30).map { ["shop": CmsJSON.number(Double($0)), "lat": .number(51), "lng": .number(1)] }
        XCTAssertEqual(reminder.places(many).count, 20, "what iOS watches for an app")
    }

    func testArrivingOffersToStartWithThePlaceItself() throws {
        let note = try XCTUnwrap(try kept("null").note(arriving: true, at: "7"))
        XCTAssertEqual([note.title, note.body], ["You’re near Corner Shop", "Ready when you are."])
        XCTAssertEqual(note.open?.page, "visit")
        XCTAssertEqual(note.buttons.map(\.label), ["Start"], "one with no words isn't a button")
        XCTAssertEqual(note.buttons[0].link.run, "start_visit")
        XCTAssertEqual(note.buttons[0].link.inputs, ["shop_id": .number(7)])
        XCTAssertEqual(note.buttons[0].when, try json(#"{"rows":"open_visit","empty":true}"#))
    }

    func testNothingIsSaidWhenItIsNotTheMoment() throws {
        let visiting = #"{"id":31,"shop_id":7,"minutes":"2 hours"}"#
        XCTAssertNil(try kept(visiting).note(arriving: true, at: "7"), "already started")
        XCTAssertNil(try kept("null").note(arriving: false, at: "7"), "nothing to finish")
        XCTAssertNil(try kept(visiting).note(arriving: false, at: "8"), "leaving somewhere else")
        XCTAssertNil(try kept("null").note(arriving: true, at: "99"), "a place that has gone since")
        XCTAssertNil(try kept(nil).note(arriving: true, at: "7"), "nobody has read how things stand")
    }

    func testLeavingOffersToFinishWhatIsOpenThere() throws {
        let note = try XCTUnwrap(try kept(#"{"id":31,"shop_id":7,"minutes":"2 hours"}"#).note(arriving: false, at: "7"))
        XCTAssertEqual([note.title, note.body], ["Leaving?", "2 hours so far."])
        XCTAssertEqual(note.buttons[0].link.inputs, ["id": .number(31)])
        XCTAssertNil(note.open, "a tap only opens the app")
    }

    /// A visit that has ended and waits to be looked over is not one that is going on.
    func testOnlyTheRowsThatCountAreTaken() throws {
        let reminder = try XCTUnwrap(CmsPlaceReminder(try json(#"""
        {"places":{"query":"my_shops"},"arrive":{"title":"Hello","when":{"rows":"visit","empty":true,"filter":{"column":"state","in":["Started","Break"]}}}}
        """#)))
        XCTAssertEqual(reminder.stands("visit", [["id": .number(1), "state": .string("Ended")]]), .null)
        XCTAssertEqual(reminder.stands("visit", [["state": .string("Ended")], ["id": .number(2), "state": .string("Break")]]).objectValue?["id"], .number(2))
        XCTAssertEqual(reminder.stands("visit", []), .null)
    }

    func testASiteWithoutPlacesOrWordsHasNoReminders() throws {
        XCTAssertNil(CmsPlaceReminder(try json(#"{"arrive":{"title":"Hello"}}"#)))
        XCTAssertNil(CmsPlaceReminder(try json(#"{"places":{"query":"my_shops"}}"#)))
        XCTAssertNil(CmsPlaceReminder(nil))
    }

    func testWhatIsKeptComesBackAsItWas() throws {
        let kept = try kept(#"{"id":31,"shop_id":7}"#)
        XCTAssertEqual(try JSONDecoder().decode(CmsKeptPlaces.self, from: JSONEncoder().encode(kept)), kept)
    }
}
