import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
import RipulThemeKit

final class CmsPresentationTests: XCTestCase {
    typealias Row = [String: CmsJSON]

    func testElapsedStyleAndDefaultAndBoundedSize() throws {
        let plain = CmsElapsedTimer([:])
        XCTAssertEqual(plain.fontSize, 64)
        XCTAssertEqual(plain.weight, .bold)
        XCTAssertNil(plain.foreground)
        let timer = CmsElapsedTimer(["start": .string("departure"), "foreground": .string("onFill"),
                                     "fontSize": .number(96), "fontWeight": .string("book"), "format": .string("hms")])
        XCTAssertEqual(timer.foreground, "onFill")
        XCTAssertEqual(timer.fontSize, 96)
        XCTAssertEqual(timer.weight, .book)
        XCTAssertEqual(timer.state(row: ["departure": .number(1)], now: Date(timeIntervalSince1970: 3662)).main, "1:01:01")
        for name in ["book", "regular", "semibold", "bold"] {
            XCTAssertEqual(CmsElapsedTimer(["fontWeight": .string(name)]).weight.rawValue, name)
        }
        XCTAssertEqual(CmsElapsedTimer(["fontSize": .number(1)]).fontSize, 24)
        XCTAssertEqual(CmsElapsedTimer(["fontSize": .number(4_000)]).fontSize, 128)
        var frame = CmsBlockFrame()
        frame.background = "paper"
        frame.padding = "8"
        frame.overlap = 60
        var block = CmsBlock(id: "watch", type: "elapsedTimer", props: [:], frame: frame)
        XCTAssertEqual(block.presentationFrame?.background, "paper")
        block.props["surface"] = .string("transparent")
        XCTAssertNil(block.presentationFrame?.background)
        XCTAssertEqual(block.presentationFrame?.padding, "8")
        XCTAssertEqual(block.presentationFrame?.overlap, 60)
    }

    #if os(iOS)
    func testFirstFrameAndRepeatPresentationHaveSameNonzeroSequence() {
        for _ in 0..<3 {
            var clock = CmsCountdown(3)
            var visible: [Int] = []
            repeat { visible.append(clock.value) } while !clock.tick()
            XCTAssertEqual(visible, [3,2,1])
            XCTAssertEqual(clock.value, 1)
            XCTAssertFalse(clock.tick())
            XCTAssertFalse(clock.finish())
        }
    }

    func testDismissalAndInterruptionInvalidateEarlierCountdown() {
        var first = CmsCountdown(3)
        XCTAssertFalse(first.tick())
        XCTAssertTrue(first.finish())
        XCTAssertFalse(first.tick())
        XCTAssertFalse(first.finish())
        var next = CmsCountdown(1)
        XCTAssertEqual(next.value, 1)
        XCTAssertTrue(next.tick())
        XCTAssertEqual(CmsCountdown(0).value, 1)
    }
    #endif

    func testDestinationOverrideDoesNotCarryIntoAFormOrAnotherPage() throws {
        let data = Data(#"{"id":"p","slug":"tools","title":"Tools","bodyType":"blocks","keepTabBarVisible":true}"#.utf8)
        var destination = try JSONDecoder().decode(CmsPage.self, from: data)
        let top = CmsAppRoute(pageSlug: "tools")
        XCTAssertTrue(top.keepsTabBar(destination))
        XCTAssertFalse(CmsAppRoute(pageSlug: "edit").keepsTabBar(destination))
        XCTAssertFalse(CmsAppRoute(pageSlug: "tools", formID: UUID()).keepsTabBar(destination))
        destination.keepTabBarVisible = nil
        XCTAssertFalse(top.keepsTabBar(destination))
        XCTAssertFalse(top.keepsTabBar(nil))
    }

    func testShortReleaseDragOutCancellationStaleCompletionAndOneDispatch() throws {
        var state = CmsTimedHold.Press()
        state.move(inside: true)
        let short = try XCTUnwrap(state.token)
        XCTAssertTrue(state.release())
        XCTAssertFalse(state.complete(short))
        state.move(inside: true)
        let interrupted = try XCTUnwrap(state.token)
        state.move(inside: false)
        state.move(inside: true)
        XCTAssertNil(state.token)
        XCTAssertFalse(state.complete(interrupted))
        XCTAssertFalse(state.release())
        state.move(inside: true)
        let fresh = try XCTUnwrap(state.token)
        XCTAssertFalse(state.complete(interrupted))
        XCTAssertTrue(state.complete(fresh))
        state.move(inside: true)
        XCTAssertFalse(state.complete(fresh))
        XCTAssertNil(state.token)
        XCTAssertFalse(state.release())
    }

    func testHoldOverridesTapAndLongPressWithCapabilityFallback() throws {
        let action: CmsJSON = .object(["run":.string("finish")])
        var tree: Row = ["kind":.string("text"), "text":.string("Finish"),
                         "tap":action, "longPress":action,
                         "requires":.array([.string("node.hold@1")]),
                         "fallback":.object(["kind":.string("text"),"text":.string("Manual")]),
                         "hold":.object(["seconds":.number(0.8), "action":action,
                                         "confirmLabel":.string("Finish session")])]
        let node = try XCTUnwrap(CmsPrimitives.resolve(.object(tree)).root)
        XCTAssertNil(node.tap)
        XCTAssertNil(node.longPress)
        let hold = try XCTUnwrap(CmsTimedHold(node))
        XCTAssertEqual(hold.duration, 0.8)
        XCTAssertEqual(hold.label, "Finish session")
        XCTAssertEqual(hold.action, .run("finish", inputs: [:], pending: nil))
        let old = CmsPrimitives.resolve(.object(tree), supports: { $0 != "node.hold@1" })
        XCTAssertEqual(old.root?.text,"Manual")
        tree["hold"] = .object(["seconds":.number(0), "action":action])
        let malformed = try XCTUnwrap(CmsPrimitives.resolve(.object(tree)).root)
        XCTAssertNil(CmsTimedHold(malformed))
        XCTAssertNil(malformed.tap)
    }

    /// A sentence from the row under the title, and the first option marked as the one to expect.
    func testAChoiceCanSayMoreAndPreferItsFirstOption() throws {
        func choice(_ row: Row, _ extra: Row) throws -> CmsActionChoice {
            var config: Row = ["title": .string("Which seat?"), "selection": .string("seat"), "fromColumn": .string("seats"),
                               "action": .object(["run": .string("reserve")])]
            config.merge(extra) { _, new in new }
            var row = row
            row["seats"] = .array([.object(["id": .string("a"), "name": .string("Aisle"), "fare": .string("£12")]),
                                   .object(["id": .string("b"), "name": .string("Window")])])
            return try XCTUnwrap(CmsActionChoice(try XCTUnwrap(CmsPrimitives.resolve(
                .object(["kind": .string("text"), "text": .string("Reserve"), "choice": .object(config)]), row: row).root)))
        }
        let asked = try choice(["train": .string("the 09:15")],
                               ["message": .string("Pick a seat on {train}."), "prefer": .string("first")])
        XCTAssertEqual(asked.message, "Pick a seat on the 09:15.")
        XCTAssertTrue(asked.prefersFirst)
        XCTAssertNil(try choice([:], ["message": .string("{train}")]).message, "nothing to say, so no empty line")
        XCTAssertFalse(try choice([:], ["prefer": .string("cheapest")]).prefersFirst)
        XCTAssertEqual(try choice([:], ["detailColumn": .string("fare"), "separator": .string("  ")]).options.map(\.title), ["Aisle  £12", "Window"])
    }

    /// The hint shows above the control, or in a bubble beside it.
    func testARefreshThatLeavesWhatAHoldWouldSendDoesNotEndIt() throws {
        let node = try XCTUnwrap(CmsPrimitives.resolve(.object([
            "kind": .string("stack"), "id": .string("stop"),
            "hold": .object(["seconds": .number(0.8), "action": .object(["run": .string("finish"), "inputs": .object(["id": .string("{id}")])])]),
        ])).root)
        let hold = try XCTUnwrap(CmsTimedHold(node))
        let running: [String: CmsJSON] = ["id": .number(7), "break_seconds": .number(0)]
        XCTAssertEqual(hold.subject(running), hold.subject(["id": .number(7), "break_seconds": .number(17), "state": .string("Started")]))
        XCTAssertNotEqual(hold.subject(running), hold.subject(["id": .number(8), "break_seconds": .number(0)]))
        XCTAssertNotEqual(hold.subject(running), hold.subject(nil))
    }

    func testAHoldsHintCanSitBesideIt() throws {
        func hold(_ extra: Row) throws -> CmsTimedHold {
            var config: Row = ["seconds": .number(1), "action": .object(["run": .string("finish")])]
            config.merge(extra) { _, new in new }
            return try XCTUnwrap(CmsTimedHold(try XCTUnwrap(CmsPrimitives.resolve(
                .object(["kind": .string("text"), "text": .string("Finish"), "hold": .object(config)])).root)))
        }
        XCTAssertNil(try hold([:]).hintEdge)
        XCTAssertEqual(try hold(["hintEdge": .string("leading")]).hintEdge, .leading)
        XCTAssertEqual(try hold(["hintEdge": .string("trailing")]).hintEdge, .trailing)
        XCTAssertNil(try hold(["hintEdge": .string("under")]).hintEdge)
    }

    func testNativeChoiceKeepsIdentityWhenPricesMatchAndNeverDefaults() throws {
        let tree: CmsJSON = .object(["kind":.string("text"), "text":.string("Reserve"),
            "choice":.object(["title":.string("Choose a seat"), "selection":.string("seat"),
                              "fromColumn":.string("available"), "detailColumn":.string("price"),
                              "action":.object(["run":.string("reserve")])])])
        func choice(_ identifiers: [String]) throws -> CmsActionChoice? {
            let items = identifiers.map { id in
                CmsJSON.object(["id":.string(id),"name":.string("Seat " + id),"price":.string("€12.00")])
            }
            let node = try XCTUnwrap(CmsPrimitives.resolve(tree, row:["id":.string("trip"),
                                                       "available":.array(items)]).root)
            return CmsActionChoice(node)
        }
        let valid = try XCTUnwrap(try choice(["10A","12A"]))
        XCTAssertNil(valid.selecting(nil))
        XCTAssertNil(valid.selecting("removed"))
        XCTAssertEqual(valid.options.map(\.title), ["Seat 10A · €12.00","Seat 12A · €12.00"])
        XCTAssertEqual(valid.selecting("12A")?["seat"], .string("12A"))
        XCTAssertEqual(valid.selecting("12A")?["id"], .string("trip"))
        XCTAssertNil(valid.message)
        XCTAssertFalse(valid.prefersFirst)
        XCTAssertNil(try choice([]))
        XCTAssertNil(try choice(["","2"]))
        XCTAssertNil(try choice(["2","2"]))
        XCTAssertNil(try choice((1...7).map(String.init)))
    }

    @MainActor
    func testExplicitConfirmationLabelAndVisibleTextFallback() throws {
        var tap: Row = ["run": .string("archive"), "confirmLabel": .string("Archive entry")]
        func resolve() throws -> CmsPrimitive {
            try XCTUnwrap(CmsPrimitives.resolve(.object(["kind":.string("text"), "text":.string("Archive"), "tap":.object(tap)])).root)
        }
        let node = try resolve()
        let runtime = CmsRuntime(cmsId: "library", client: CmsClient(config: .init(getToken: { nil })))
        let data = Data(#"{"slug":"archive","confirmMessage":"Archive this entry?"}"#.utf8)
        runtime.mutationDefs["archive"] = try JSONDecoder().decode(CmsMutationDef.self, from: data)
        let runner = CmsItemActionRunner()
        runner.perform(try XCTUnwrap(CmsCardAction(node.tap)), label: node.actionLabel(node.tap), row: nil,
                       query: nil, runtime: runtime, openURL: { _ in })
        XCTAssertEqual(runner.confirm?.label, "Archive entry")
        tap["confirmLabel"] = nil
        XCTAssertEqual(try resolve().actionLabel(.object(tap)), "Archive")
    }

    func testAnActionAsksInItsOwnWords() throws {
        func question(_ json: String) throws -> CmsQuestion? {
            try JSONDecoder().decode(CmsMutationDef.self, from: Data(json.utf8)).question("Cancel holiday")
        }
        XCTAssertEqual(try question(#"{"slug":"a","confirmTitle":"Cancel your holiday?","confirmMessage":"They will be told.","cancelLabel":"Keep it","destructive":true}"#),
                       CmsQuestion(title: "Cancel your holiday?", message: "They will be told.", label: "Cancel holiday", cancel: "Keep it", destructive: true))
        XCTAssertEqual(try question(#"{"slug":"a","confirmMessage":"Sure?","confirmLabel":"Yes","cancelLabel":""}"#), CmsQuestion(message: "Sure?", label: "Yes"))
        XCTAssertNil(try question(#"{"slug":"a","confirmTitle":"Sure?","confirmMessage":""}"#))
    }

    /// A question with no title of its own is the alert's heading, and what follows it stands under that. It was headed "Confirm".
    func testAQuestionHeadsItsOwnAlert() {
        func said(_ message: String, title: String? = nil) -> [String?] {
            let asks = CmsQuestion(title: title, message: message, label: "Delete")
            return [asks.heading, asks.detail]
        }
        XCTAssertEqual(said("Delete this invoice? It can’t be brought back."), ["Delete this invoice?", "It can’t be brought back."])
        XCTAssertEqual(said("Are you sure you want to delete this?"), ["Are you sure you want to delete this?", nil])
        XCTAssertEqual(said("Delete “Who?” for good? It goes today."), ["Delete “Who?” for good?", "It goes today."])
        XCTAssertEqual(said("It goes for every date to come."), ["Delete", "It goes for every date to come."])
        XCTAssertEqual(said("Sure? It goes.", title: "Delete this?"), ["Delete this?", "Sure? It goes."])
    }

    /// `open: { page, query, params }`: the row that was pressed goes with it, and from a card with none the params are the record.
    @MainActor
    func testAPageIsOpenedWithItsRecord() throws {
        let runtime = CmsRuntime(cmsId: "library", client: CmsClient(config: .init(getToken: { nil })))
        func open(_ json: String, row: [String: CmsJSON]?, from query: String?) throws {
            let action = try XCTUnwrap(CmsCardAction(.object(["open": try JSONDecoder().decode(CmsJSON.self, from: Data(json.utf8))])))
            CmsItemActionRunner().perform(action, label: "Open", row: row, query: query, runtime: runtime, openURL: { _ in })
        }
        try open(#"{"page":"join","query":"invite","params":{"code":"-"}}"#, row: nil, from: nil)
        XCTAssertEqual(runtime.selectedRow("invite")?.string("code"), "-")
        try open(#"{"page":"join","query":"invite","params":{"code":"{ref}"}}"#, row: ["ref": .string("HM-7")], from: "shifts")
        XCTAssertEqual(runtime.selectedRow("invite")?.string("code"), "HM-7")
        XCTAssertNil(runtime.selectedRow("shifts"), "the one named, not its own")
        try open(#"{"page":"join"}"#, row: ["ref": .string("HM-8")], from: "shifts")
        XCTAssertEqual(runtime.selectedRow("shifts")?.string("ref"), "HM-8")
        try open(#"{"page":"join","query":"other"}"#, row: nil, from: nil)
        XCTAssertNil(runtime.selectedRow("other"), "nothing to choose, so the page's own state stays")
    }

    /// `confirmMessage: "{asks}"`: worded from the form as it saves, and not asked where there is nothing to ask.
    func testAFormWordsItsOwnQuestion() throws {
        let mutation = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"""
        {"slug":"a","confirmTitle":"Mark {day} as sick?","confirmMessage":"{asks}","confirmLabel":"OK","action":{"inputs":[
          {"name":"day","type":"string"},{"name":"asks","type":"string","hidden":true}],"form":{"sections":[{"items":["day"]}]}}}
        """#.utf8))
        XCTAssertTrue(mutation.opensRecordForm)
        func asked(_ typed: [String: CmsJSON]) -> CmsQuestion? {
            let inputs = mutation.action?.inputs ?? []
            let values = CmsFormValues(inputs: inputs, computed: [], draft: CmsActionForm.draft(inputs, values: typed))
            return mutation.question("Save", words: values.fill)
        }
        XCTAssertEqual(asked(["day": .string("Mon 29 Dec"), "asks": .string("It comes off your holiday.")]),
                       CmsQuestion(title: "Mark Mon 29 Dec as sick?", message: "It comes off your holiday.", label: "OK"))
        XCTAssertNil(asked(["day": .string("Mon 29 Dec")]))
        XCTAssertNil(asked(["day": .string("Mon 29 Dec"), "asks": .string(" ")]))
    }

    @MainActor
    func testRichListFallbackRemainsReadableForAnOlderRenderer() throws {
        let block = CmsBlock(id:"list", type:"richList", props:["fallback":.object([
            "type":.string("agGrid"), "props":.object(["nativePresentation":.string("list")])])])
        XCTAssertTrue(CmsBlockRegistry.supports(block.type))
        let old = try XCTUnwrap(block.fallbackBlock)
        XCTAssertTrue(CmsBlockRegistry.supports(old.type))
        XCTAssertEqual(old.props.string("nativePresentation"), "list")
    }
}
