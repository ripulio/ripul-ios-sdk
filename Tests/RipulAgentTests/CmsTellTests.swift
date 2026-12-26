import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore

/// `tell` beside an `open` (CmsTell): the page opens at once, and the site's server hears of it without a word to anybody.
final class CmsTellTests: XCTestCase {
    private func json(_ text: String) throws -> CmsJSON { try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) }
    private func action(_ text: String) throws -> CmsCardAction { try XCTUnwrap(CmsCardAction(json(text))) }
    private let note = #"{ "open": { "page": "note", "query": "notes" }, "tell": { "run": "note_seen", "inputs": { "id": "{id}", "step": "read" } } }"#

    func testItIsReadBesideAnOpeningOnly() throws {
        let opens = CmsCardAction.openPage("note", params: [:], query: "notes")
        guard case .telling(let tell, let opening) = try action(note) else { return XCTFail("nothing is told") }
        XCTAssertEqual(tell.mutation, "note_seen")
        XCTAssertEqual(tell.inputs, ["id": .string("{id}"), "step": .string("read")])
        XCTAssertEqual(opening, opens)
        XCTAssertEqual(try action(note).inner, opens)
        XCTAssertNil(try action(note).mutation, "it is not what the press does")

        // Whoever isn't entitled opens the paywall, and has read nothing.
        let locked = try action(#"{ "needs": { "entitlement": "many" }, "open": { "tab": "shop" }, "tell": { "run": "note_seen" } }"#)
        guard case .gated(_, .telling(_, .openTab("shop"))) = locked else { return XCTFail("the lock comes first") }

        // A mutation has its own server call, and half a `tell` is none.
        XCTAssertEqual(try action(#"{ "run": "save", "tell": { "run": "note_seen" } }"#), .run("save", inputs: [:], pending: nil))
        for half in [#"{}"#, #"{ "run": " " }"#, #""note_seen""#] {
            XCTAssertEqual(try action(#"{ "open": { "tab": "shop" }, "tell": \#(half) }"#), .openTab("shop"), half)
        }
    }

    func testASwipeAndAButtonReadItToo() throws {
        let swipe = try XCTUnwrap(CmsSwipe.action(XCTUnwrap(json(note).objectValue)))
        XCTAssertEqual(swipe, try action(note))
        let button = try XCTUnwrap(CmsCardButton(json(#"{ "label": "Read it", \#(note.dropFirst())"#)))
        XCTAssertEqual(button.action, try action(note))
    }

    @MainActor
    func testThePageOpensAtOnceAndNothingIsSaidOfTheRest() async throws {
        let runtime = CmsRuntime(cmsId: "cms_tell_\(UUID().uuidString)", client: CmsClient(config: CmsClientConfig(getToken: { "test" })))
        runtime.mutationDefs["note_seen"] = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"""
        { "slug": "note_seen", "successMessage": "Saved", "invalidateQueries": ["notes"],
          "action": { "enabled": true, "operation": "custom", "inputs": [], "after": { "open": { "page": "elsewhere" } } } }
        """#.utf8))
        var heard: [[String: CmsJSON]] = [], fails = false
        let told = expectation(description: "the server hears"), failed = expectation(description: "and may be out of reach")
        runtime.mutationExecutor = { slug, params in
            XCTAssertEqual(slug, "note_seen")
            heard.append(params ?? [:])
            if fails { failed.fulfill(); throw URLError(.timedOut) }
            told.fulfill()
            return CmsClient.MutationRunResult(affectedRows: 1, result: nil)
        }
        let row: [String: CmsJSON] = ["id": .number(7)], runner = CmsItemActionRunner()

        XCTAssertNil(runner.perform(try action(note), label: "", row: row, query: nil, runtime: runtime, openURL: { _ in }), "nothing to wait for")
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "note", "open before anybody has answered")
        XCTAssertEqual(runtime.selectedRow("notes")?["id"], .number(7))
        XCTAssertTrue(heard.isEmpty)
        await fulfillment(of: [told], timeout: 2)
        XCTAssertEqual(heard.first, ["id": .object(["type": .string("integer"), "value": .string("7")]),
                                     "step": .object(["type": .string("string"), "value": .string("read")])], "as any press sends them")

        fails = true
        runner.perform(try action(note), label: "", row: row, query: nil, runtime: runtime, openURL: { _ in })
        await fulfillment(of: [failed], timeout: 2)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(runner.failure)
        XCTAssertNil(runner.note)
        XCTAssertNil(runtime.notice)
        XCTAssertNil(runtime.pendingAfter, "what follows the mutation belongs to a press of its own")
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "note")
    }

    /// One record reviewed alone may be read first (a copy the server keeps of it). Those of a queue come with it.
    func testAReviewOfOneRecordMayReadItFirst() throws {
        func form(_ more: String) throws -> CmsRowFormSpec? {
            CmsRowFormSpec(try json(#"""
            { "mutationSlug": "approve", "actions": [{ "label": "Refuse", "mutationSlug": "refuse" }], "load": { "querySlug": "copy", "params": { "id": "{id}" } },
              "review": { "heading": "Is this right?", "confirmation": "Refuse it?", "confirmLabel": "Refuse"\#(more) } }
            """#))
        }
        let one = try XCTUnwrap(form(""))
        XCTAssertEqual(one.load, .init(querySlug: "copy", params: ["id": "{id}"]))
        XCTAssertEqual(one.review?.rows(from: ["id": .number(7)]), [["id": .number(7)]])
        XCTAssertNil(try form(#", "queueColumn": "all""#))
    }
}
