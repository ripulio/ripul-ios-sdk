import XCTest
@testable import RipulAgent

final class CmsCardHostActionTests: XCTestCase {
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
