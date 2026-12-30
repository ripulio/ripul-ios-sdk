import XCTest
import RipulCmsCore
@testable import RipulCmsUI

/// What of a block's cards is on its page, why the rest isn't, and what is drawn while one of them is being changed.
final class CmsCardsNowTests: XCTestCase {
    private func json(_ s: String) -> CmsJSON { try! JSONDecoder().decode(CmsJSON.self, from: Data(s.utf8)) }
    private func props(_ items: String, _ more: String = "") -> [String: CmsJSON] { json(#"{"items":[\#(items)]\#(more)}"#).objectValue! }

    /// A job's settings, as WAC Next has them: five things in the list and three cards on the phone.
    private let items = #"""
        {"card":{"id":"salary","title":"Fixed income","query":"job","when":{"column":"is_salary","equals":true}}},
        {"card":{"id":"freelance","title":"Freelance","query":"job","when":{"column":"is_freelance","equals":true}}},
        {"rows":{"query":"roles","key":"id","cardsBy":{"column":"status","cards":{"active":{"title":"{name}"},"archived":{"title":"Archived {name}"},"single":{"title":"{name}"}}}}},
        {"card":{"id":"add","title":"Add a role"}},
        {"card":{"id":"tip","title":"A tip","close":true}},
        {"card":{"id":"past","title":"Last year's","until":"2020-01-01"}}
        """#
    private let lists: [String: [[String: CmsJSON]]] = [
        "job": [["is_salary": .bool(false), "is_freelance": .bool(false)]],
        "roles": [["id": .number(1), "name": .string("Accountant"), "status": .string("active")], ["id": .number(2), "name": .string("Bar manager"), "status": .string("active")]],
        "none": [],
    ]
    private func now(_ props: [String: CmsJSON], closed: Set<String> = [], without: Set<String> = []) -> CmsCardsNow {
        CmsCardsNow(props, closed: closed) { [lists] in without.contains($0) ? nil : lists[$0] }
    }

    func testWhatIsThereAndWhyTheRestIsNot() {
        let now = now(props(items), closed: ["tip"])
        XCTAssertEqual(now.shown.map(\.id), ["row:2:1", "row:2:2", "card:add"], "three cards on the phone")
        XCTAssertEqual(now.away, [0: .condition, 1: .condition, 4: .closed, 5: .day], "and why the others aren't")
        XCTAssertEqual(now.waiting, [])
    }

    func testAListWithNothingInIt() {
        let empty = #"{"rows":{"query":"none","key":"id","card":{"title":"{name}"}}},{"card":{"id":"one","title":"{name}","query":"none"}}"#
        XCTAssertEqual(now(props(empty)).away, [0: .emptyList, 1: .emptyList])
        let withheld = #"{"rows":{"query":"roles","key":"id","card":{"title":"{name}","when":{"column":"status","equals":"archived"}}}}"#
        XCTAssertEqual(now(props(withheld)).away, [0: .condition], "it has rows, and none of them has a card")
        XCTAssertEqual(now(props(#"{"card":{"title":"No id"}},{"rows":{"card":{"title":"No list"}}}"#)).away, [0: .unfinished, 1: .unfinished], "no block can draw these")
    }

    func testNobodyCanSayWhileAListIsOnItsWay() {
        let now = now(props(items), without: ["roles"])
        XCTAssertEqual(now.waiting, [2])
        XCTAssertNil(now.away[2])
        XCTAssertEqual(now.away[0], .condition, "of the others it is known")
    }

    func testOnlyTheFirstThatCanBeThere() {
        let now = now(props(items, #","display":"first""#))
        XCTAssertEqual(now.shown.map(\.id), ["row:2:1"])
        XCTAssertEqual([now.away[1], now.away[3], now.away[4]], [.condition, .notFirst, .notFirst])
    }

    // MARK: - While it is changed

    private func places(_ held: (place: Int, kind: String?)?, _ items: String? = nil) -> [String] {
        CmsCards.places(items: CmsCardsProps(props(items ?? self.items)).items, held: held, rows: { [lists] in lists[$0] }, visible: { card in
            card.card.inWindow() && (card.card.when.map { $0.holds(row: card.row, rows: { [lists] in lists[$0] }) } ?? true)
        }, header: { _, _, _ in nil }).flatMap(\.cards).map(\.id)
    }

    func testACardThatIsNotThereIsDrawnWhileItIsChanged() {
        XCTAssertEqual(places(nil), ["row:2:1", "row:2:2", "card:add", "card:tip"], "for people")
        XCTAssertEqual(places((1, nil)), ["card:freelance", "row:2:1", "row:2:2", "card:add", "card:tip"], "in its own place, and no other with it")
        XCTAssertEqual(places((5, nil)).last, "card:past", "whatever the day")
        XCTAssertEqual(places((3, nil)), places(nil), "one that is there is there once")
        XCTAssertEqual(places((0, nil), #"{"card":{"id":"one","title":"{name}","query":"none"}}"#), ["card:one"], "with nothing to fill it in from")
    }

    func testADesignThatNoRowHasIsDrawnWithOne() throws {
        XCTAssertEqual(places((2, "active")), places(nil), "this one has two")
        XCTAssertEqual(places((2, "archived")), ["row:2:held", "row:2:1", "row:2:2", "card:add", "card:tip"])
        let all = CmsCards.places(items: CmsCardsProps(props(items)).items, held: (2, "archived"), rows: { [lists] in lists[$0] }, visible: { _ in true }, header: { _, _, _ in nil }).flatMap(\.cards)
        let held = try XCTUnwrap(all.first { $0.id == "row:2:held" })
        XCTAssertEqual(held.card.parts.title?.text, "Archived {name}", "it is that design")
        XCTAssertEqual(held.row?["name"], .string("Accountant"), "with somebody's details")
        XCTAssertEqual(CmsCards.item(of: held, look: nil, in: props(items)["items"]?.arrayValue ?? []), CmsBlockItem(index: 2, kind: "archived"), "and says which it is")
        XCTAssertEqual(places((0, "active"), #"{"rows":{"query":"none","key":"id","cardsBy":{"column":"status","cards":{"active":{"title":"{name}"}}}}}"#), [], "with no rows there is nobody's")
    }

    func testTheLookThatIsChangedIsTheOneDrawn() throws {
        let card = try XCTUnwrap(CmsCard(json(#"{"id":"a","title":"Now","variants":[{"name":"next","title":"Next","when":{"column":"is_next","equals":true}},{"name":"done","title":"Done"}]}"#)))
        func title(_ asked: String?, isNext: Bool) -> String? { card.resolvedParts(row: ["is_next": .bool(isNext)], requested: asked, rows: { _ in nil }).parts.title?.text }
        XCTAssertEqual([title(nil, isNext: true), title(nil, isNext: false)], ["Next", "Now"], "as people see it")
        XCTAssertEqual([title("done", isNext: true), title("next", isNext: false)], ["Done", "Next"])
        XCTAssertEqual(title(CmsCard.usualLook, isNext: true), "Now", "its usual one, though another is on")
    }
}
