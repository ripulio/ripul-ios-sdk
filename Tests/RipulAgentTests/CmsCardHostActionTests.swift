import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

final class CmsCardHostActionTests: XCTestCase {
    /// A picture or button is centred on one line of words, as on the web, and level with the first of several.
    func testWhatCountsAsOneLine() {
        func card(_ json: String) -> CmsCardParts { CmsCardParts(try! JSONDecoder().decode([String: CmsJSON].self, from: Data(json.utf8))) }
        XCTAssertTrue(card(#"{"title":"{name}","media":{"symbol":"account"},"accessory":{"label":"Sign out","open":{"host":"signOut"}}}"#).isOneLine)
        XCTAssertFalse(card(#"{"title":"{name}","body":"Since May"}"#).isOneLine)
        XCTAssertFalse(card(#"{"title":"{name}","chip":"status"}"#).isOneLine)
        XCTAssertFalse(card(#"{"title":"{name}","layout":{"kind":"text","text":"{name}"}}"#).isOneLine)
    }

    /// VoiceOver reads a card's words as one thing to press when its tap is all there is in them; its buttons stand apart.
    func testACardWithOneTapSaysOneThing() {
        func card(_ more: String) -> CmsCardParts {
            CmsCardParts(try! JSONDecoder().decode([String: CmsJSON].self, from: Data(#"{"title":"Records","tap":{"open":{"tab":"shifts"}}\#(more)}"#.utf8)))
        }
        let words = #","layout":{"kind":"stack","children":[{"kind":"row","children":[{"kind":"text","text":"Worked"},{"kind":"image","src":"a.png"}]}]}"#
        XCTAssertTrue(card("").saysOneThing)
        XCTAssertTrue(card(words).saysOneThing)
        XCTAssertTrue(card(#","buttons":[{"label":"Yes, it matched","run":"answer"}]"#).saysOneThing)
        XCTAssertFalse(card(#","close":{"remember":"device"}"#).saysOneThing)
        XCTAssertFalse(card(#","layout":{"kind":"stack","children":[{"kind":"text","text":"wac in","tap":{"run":"start"}}]}"#).saysOneThing)
        XCTAssertFalse(card(#","layout":{"kind":"row","children":[{"kind":"toggle"}]}"#).saysOneThing)
        XCTAssertFalse(CmsCardParts(["title": .string("Records")]).saysOneThing)
    }

    func testOnlyOneActionCanOwnTheWholeTextCard() {
        let open: CmsJSON = .object(["host": .string("choose")])
        var card: [String: CmsJSON] = ["title": .string("One"), "body": .string("Explanation")]
        XCTAssertFalse(CmsCardParts(card).hasSingleTextAction)
        card["tap"] = .object(["open": open])
        XCTAssertTrue(CmsCardParts(card).hasSingleTextAction)
        let action = CmsJSON.object(["label": .string("Edit"), "open": open])
        let children: [String: CmsJSON] = [
            "accessory": action, "buttons": .array([action]), "close": .object(["remember": .string("device")]),
            "layout": .object([:]), "swipe": .object(["leading": .array([action])]),
            "figures": .array([.object(["label": .string("Items"), "value": .string("{total}")])])
        ]
        for (key, child) in children {
            var compound = card
            compound[key] = child
            XCTAssertFalse(CmsCardParts(compound).hasSingleTextAction, key)
        }
    }

    @MainActor
    func testNativeActionsReceiveDeclaredValuesExactlyOnce() {
        let runtime = CmsRuntime(cmsId: "sample", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        let row: [String: CmsJSON] = ["id": .number(7), "name": .string("{private}"), "private": .string("hidden")]
        let params: [String: CmsJSON] = [
            "choice": .string("First"), "item": .string("{id}"), "enabled": .bool(true),
            "label": .string("Open {name}"), "missing": .string("{unknown}")
        ]
        var calls = 0
        runtime.onHostAction = { name, values in
            calls += 1
            XCTAssertEqual(name, "choose")
            XCTAssertEqual(values, [
                "choice": .string("First"), "item": .number(7), "enabled": .bool(true),
                "label": .string("Open {private}"), "missing": .null
            ])
        }
        runtime.invokeCardHostAction("choose", params: params, row: row)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(CmsCards.inputs(params, row: row)["item"],
                       .object(["type": .string("integer"), "value": .string("7")]))
    }

    @MainActor
    func testUnparameterisedCardStillUsesItsRegisteredAction() {
        let runtime = CmsRuntime(cmsId: "sample", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        var calls = 0
        runtime.hostActions["close"] = { calls += 1 }
        runtime.onHostAction = { _, _ in XCTFail("Unexpected fallback") }
        runtime.invokeCardHostAction("close", params: [:], row: nil)
        XCTAssertEqual(calls, 1)
    }
}
