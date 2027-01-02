import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsScreens
@testable import RipulCmsUI

final class CmsListEditorLibraryTests: XCTestCase {
    typealias Library = CmsListEditorLibrary
    typealias Row = Library.Row
    typealias Session = Library.Session

    private func function(_ slug: String, _ code: String) -> CmsFunctionDef {
        .init(id: slug, slug: slug, name: slug,
              inputs: [.init(name: "action", type: "string"), .init(name: "data", type: "json")],
              resultType: "string", code: "function compute(input) { const {action, data} = input; \(code) }")
    }

    private let index = """
        return JSON.stringify({schemaVersion: 1, editors: [
            {name: "deliveries", kind: "collection", add: "Add delivery", page: "choose", action: "select",
             requires: "dispatch", function: "items", reading: ["region"]},
            {name: "charges", kind: "amounts", function: "items", symbol: "$", editTitle: "Charge",
             options: [{id: "fee", title: "Fee"}], calculated: {id: "parcel", title: "Parcel"}, reading: ["rate"]}
        ]});
        """

    private let handler = """
        if (action === 'open') return JSON.stringify({
            form: {title: "Parcels", sections: [{items: ["count", "arrival"]}]},
            inputs: [{name: "count", type: "integer"}, {name: "arrival", type: "timestamp"}],
            values: {count: data.item?.count || data.selection.count || 1},
            bounds: {arrival: ["2026-11-05T09:00:00Z", "2026-11-05T11:00:00Z"]}
        });
        if (action === "commit") {
            const count = data.values.count;
            if (!(count > 0)) return JSON.stringify({error: "Choose a quantity."});
            const row = {...data.item, name: "Box", kind: "parcel", count};
            return JSON.stringify({rows: data.selection.pair ? [row, row] : [row], message: "Ready"});
        }
        if (action === "price") return JSON.stringify({rows: data.items.map(row =>
           ({...row, minorUnits: row.count * data.context.rate}))});
        if (action === "detail") return JSON.stringify({detail: data.item.count + " boxes"});
        if (action === "summary") return JSON.stringify({title: data.item.name, detail: data.context.region});
        return null;
        """

    private func library() throws -> Library {
        try Library(functions: [function("list_editors", index), function("items", handler)])
    }

    func testOnlyNamedSiteAndUniqueWellDefinedEditorsAreAccepted() throws {
        let defs = [function("list_editors", index), function("items", handler)]
        let site = try JSONEncoder().encode(defs)
        let config = Data(#"{"cmsDefinitionId":"store","cms":{"functions":"#.utf8) + site + Data("}}".utf8)
        let library = try Library(config: config, siteID: "store")
        XCTAssertEqual(library.editors.map(\.name), ["deliveries", "charges"])
        XCTAssertEqual(library.editors[0].reading, ["region"])
        XCTAssertEqual(library.editors[0].capability, "dispatch")
        XCTAssertThrowsError(try Library(config: config, siteID: "other"))
        XCTAssertThrowsError(try Library(functions: [defs[0]]))
        XCTAssertThrowsError(try Library(functions: defs + [defs[1]]))
        for (key, value) in [("charges", "deliveries"), ("schemaVersion: 1", "schemaVersion: 2"),
                             ("page: \"choose\",", ""), ("parcel", "fee")] {
            let bad = function("list_editors", index.replacingOccurrences(of: key, with: value))
            XCTAssertThrowsError(try Library(functions: [bad, defs[1]]))
        }
    }

    /// What a list's own function says may be done with it, and the plan that would open it: Add and the rows then lead to the offer,
    /// and an app with nothing to offer says the words in its place.
    func testAListSaysWhichPlanOpensIt() throws {
        let shut: Row = ["notice": .string("This needs a plan."), "canAdd": .bool(false), "canEdit": .bool(false),
                         "needs": .object(["entitlement": .string("routes"), "source": .string("depot")])]
        let offered = Library.Access(shut, offers: true), told = Library.Access(shut, offers: false)
        XCTAssertEqual([offered.needs?.entitlement, offered.needs?.source], ["routes", "depot"])
        XCTAssertNil(told.needs)
        for access in [offered, told] { XCTAssertEqual([access.add, access.edit, access.delete], [false, false, true]) }
        // Why it can't be changed for another reason, a list that says nothing, and one whose app lacks what it requires
        XCTAssertNil(Library.Access(["notice": .string("Not yet.")], offers: true).needs)
        XCTAssertEqual([Library.Access(nil, offers: true).add, Library.Access([:], offers: true).edit, Library.Access.none.delete], [true, true, false])
        // Its mark is the editor's own.
        let marked = index.replacingOccurrences(of: #"requires: "dispatch","#, with: #"requires: "dispatch", unavailable: {label: "Plus", image: "https://a.test/plus.png"},"#)
        let editors = try Library(functions: [function("list_editors", marked), function("items", handler)]).editors
        XCTAssertEqual(editors[0].unavailable?.string("image"), "https://a.test/plus.png")
        XCTAssertNil(editors[1].unavailable)
    }

    private func site(pages: String, index: String? = nil) throws -> CmsReadySite? {
        let functions = try JSONEncoder().encode([function("list_editors", index ?? self.index), function("items", handler)])
        let config = #"{"cmsDefinitionId":"store","cms":{"pages":"# + pages + #","functions":"# + String(decoding: functions, as: UTF8.self) + "}}"
        return try Library(config: Data(config.utf8), siteID: "store", visitorSiteKey: "pk_test").site
    }
    private let choices = #"""
        [{"id": "p1", "slug": "choose", "title": "Choose", "bodyType": "blocks", "requiresAuth": false, "blocks": {"layout": "list",
            "items": [{"id": "b1", "type": "hostSlot", "props": {"slotKey": "inner"}}]}},
         {"id": "p2", "slug": "members", "title": "Members", "bodyType": "blocks"}]
        """#
    private var visitor: CmsClientConfig {
        .init(getToken: { nil }, baseUrl: "https://visitor.invalid", origin: "https://visitor.invalid")
    }

    /// The page a new item is picked from comes from the site the app already holds: loaded from the start.
    @MainActor func testThePageToPickFromIsThereFromTheStart() throws {
        let ready = try XCTUnwrap(site(pages: choices))
        let loader = CmsPageLoader(ready: ready, pageSlug: "choose", clientConfig: visitor)
        XCTAssertEqual(loader.loadedPage?.title, "Choose")
        XCTAssertEqual(loader.availablePages.map(\.slug), ["choose"])
        // One this copy doesn't have, or a visitor may not see, is left to be fetched as usual.
        for slug in ["gone", "members"] {
            guard case .idle = CmsPageLoader(ready: ready, pageSlug: slug, clientConfig: visitor).state
            else { return XCTFail("Not left to be fetched: \(slug)") }
        }
        // A site whose editors pick from no page keeps none.
        let plain = index.replacingOccurrences(of: #"page: "choose", action: "select","#, with: "")
        XCTAssertNil(try site(pages: choices, index: plain))
    }

    #if os(iOS)
    /// An app's start-up screen is for its own start, never for what loads inside it afterwards.
    @MainActor func testTheStartUpScreenStaysOutOfWhatLoadsInsideTheApp() throws {
        struct Probe: View {
            let saw: (Bool) -> Void
            @Environment(\.cmsLoadingView) private var loadingView
            var body: some View { let _ = saw(loadingView != nil); Text("Inner") }
        }
        var shown = 0, inherited: [Bool] = []
        let ready = try XCTUnwrap(site(pages: choices))
        func draw(_ page: CmsPageView) {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
            window.rootViewController = UIHostingController(rootView: page.cmsLoadingView { let _ = (shown += 1); Color.red })
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.isHidden = true
        }
        draw(CmsPageView(ready: ready, pageSlug: "choose", clientConfig: visitor, edgeSwipeEnabled: false,
                         hostSlots: ["inner": { _ in AnyView(Probe { inherited.append($0) }) }], showsDesignTools: false))
        XCTAssertEqual(shown, 0)
        XCTAssertFalse(inherited.isEmpty)
        XCTAssertFalse(inherited.contains(true))
        // A page that still has to load shows it.
        draw(CmsPageView(cmsId: "store", pageSlug: "choose", clientConfig: visitor, visitorSiteKey: "pk_test"))
        XCTAssertGreaterThan(shown, 0)
    }
    #endif

    func testOneCommitAddsSeveralDistinctItemsAndEditsOnlyTheSelectedItem() throws {
        let editor = try library().editors[0]
        let context: Row = ["region": .string("North")]
        let new = try Session(program: editor.program, context: context, items: [], item: nil,
                              selection: ["pair": .bool(true), "count": .number(2)])
        XCTAssertEqual(new.child.form.title, "Parcels")
        let range = try XCTUnwrap(new.child.limits()["arrival"])
        XCTAssertEqual(range.upperBound.timeIntervalSince(range.lowerBound), 7200)
        XCTAssertEqual(new.child.values.double("count"), 2)
        XCTAssertFalse(new.feedback(["count": .number(0)]).canSave)
        XCTAssertEqual(new.feedback(["count": .number(0)]).message, "Choose a quantity.")
        XCTAssertThrowsError(try new.applying([:], to: [], context: context))
        let rows = try new.applying(new.child.values, to: [], context: context)
        XCTAssertEqual(rows.count, 2)
        XCTAssertNotNil(rows[0].string("id"))
        XCTAssertNotEqual(rows[0]["id"], rows[1]["id"])
        let edit = try Session(program: editor.program, context: context, items: rows, item: rows[1], selection: [:])
        let updated = try edit.applying(["count": .number(3)], to: rows, context: context)
        XCTAssertEqual(rows[0], updated[0])
        XCTAssertEqual(rows[1]["id"], updated[1]["id"])
        XCTAssertEqual(updated[1].double("count"), 3)
        let summary = try editor.program.call("summary", ["item": .object(updated[1]), "context": .object(context)])
        XCTAssertEqual(summary.string("detail"), "North")
        XCTAssertThrowsError(try edit.applying(["count": .number(4)], to: updated, context: context))
        XCTAssertThrowsError(try edit.applying(["count": .number(4)], to: rows, context: [:]))
    }

    func testIdentitySpoofsAndDuplicatedRowsAreRejectedBeforeBindingWrites() throws {
        let code = handler.replacingOccurrences(of: "{...data.item,", with: "{id: 'invented',")
        let program = try Library.Program(definition: function("items", code))
        let row: Row = ["id": .string("first"), "count": .number(2)]
        for rows in [[row, row], [[:]], []] {
            XCTAssertThrowsError(try Session(program: program, context: [:], items: rows, item: row, selection: [:]))
        }
        for original in [nil, row] {
            let edit = try Session(program: program, context: [:], items: [row], item: original, selection: [:])
            XCTAssertThrowsError(try edit.applying(["count": .number(5)], to: [row], context: [:]))
        }
    }

    func testInvalidTimeBoundsNestedEditorsAndQueriesCannotOpen() throws {
        for (key, value) in [("T09:00", "T12:00"), ("T11:00", "bad"),
                             ("type: \"integer\"", "type: \"list\", listEditor: \"recursive\""),
                             ("type: \"integer\"", "type: \"list\", fields: []"),
                             ("name: \"count\"", "name: \"arrival\""),
                             ("type: \"integer\"", "type: \"integer\", optionsQuery: {querySlug: 'lookup', valueColumn: 'k'}")] {
            let program = try Library.Program(definition: function("items", handler.replacingOccurrences(of: key, with: value)))
            XCTAssertThrowsError(try Session(program: program, context: [:], items: [], item: nil, selection: [:]))
        }
    }

    func testAmountsAndTheirDetailUseTheParentRecordsCurrency() throws {
        let named = index.replacingOccurrences(of: #"symbol: "$","#, with: #"symbol: "$", symbolFrom: "currency","#)
        let priced = handler.replacingOccurrences(of: #"data.item.count + " boxes""#,
                                                  with: #"data.item.count + " at " + data.context.currency + data.context.rate"#)
        for (config, symbol) in [(index, "$"), (named, "€")] {
            let editor = try Library(functions: [function("list_editors", config), function("items", priced)]).editors[1]
            guard case let .amounts(spec, option) = editor.style else { return XCTFail("Missing amounts") }
            let context: Row = ["rate": .number(75), "currency": .string("€")]
            XCTAssertEqual(editor.amounts(spec, context: context).symbol, symbol)
            // A record that names no currency has the site's own.
            for blank in [Row(), ["currency": .string("")], ["currency": .null]] {
                XCTAssertEqual(editor.amounts(spec, context: blank).symbol, "$")
            }
            let shown = editor.amounts(spec, context: context)
            XCTAssertEqual(shown.options, spec.options)
            XCTAssertEqual(shown.flatOptions, spec.flatOptions)
            let calc = editor.calculator(option, context: context)
            let row: Row = ["id": .string("a"), "kind": .string("parcel"), "name": .string("Box"), "count": .number(3), "minorUnits": .number(0)]
            XCTAssertEqual(try spec.receipt([row], calculation: calc).lines[0].detail, "3 at €75")
        }
    }

    /// The parent's own lines go among the items: what has a time by it, then the items without one, then its other lines.
    func testTheParentsOwnLinesAreShownAmongTheItems() throws {
        let config = index.replacingOccurrences(of: #"options: [{id: "fee", title: "Fee"}]"#,
            with: #"linesFrom: ["found", "bonuses"], options: [{id: "fee", title: "Fee", detail: "No tax"}]"#)
        let priced = handler.replacingOccurrences(of: #"{detail: data.item.count + " boxes"}"#,
                                                  with: #"{detail: data.item.count + " × $75", accent: "$75"}"#)
        let editor = try Library(functions: [function("list_editors", config), function("items", priced)]).editors[1]
        XCTAssertEqual(editor.reading, ["rate", "found", "bonuses"], "the names that hold lines are read too")
        XCTAssertTrue(editor.listsLines, "a receipt's line that sums them up is left out")
        guard case let .amounts(spec, option) = editor.style else { return XCTFail("Missing amounts") }

        // One value is text and the other a list. A line with no name is no line.
        let found = #"[{"name":"After 6pm","detail":"5h","amount":"$9","start":1797616800},{"name":"Friday","detail":"","amount":"$8","start":"2026-12-18T16:00:00.000Z"},{"amount":"$1"}]"#
        let context: Row = ["rate": .number(75), "found": .string(found), "bonuses": .array([.object(["name": .string("Call out"), "amount": .string("$20")])])]
        let (lines, rest) = editor.lines(context)
        XCTAssertEqual(rest, ["rate": .number(75)], "a line that changes while an item is open is no change to the item")
        XCTAssertEqual(lines?.map(\.name), ["After 6pm", "Friday", "Call out"])
        XCTAssertEqual(lines?.map(\.detail), ["5h", nil, nil])

        let rows: CmsListItems = [
            ["id": .string("f"), "kind": .string("fee"), "name": .string("Fee"), "minorUnits": .number(100)],
            ["id": .string("p"), "kind": .string("parcel"), "name": .string("Early"), "count": .number(2), "minorUnits": .number(0), "start": .string("2026-12-18T14:00:00Z")],
        ]
        let receipt = try spec.receipt(rows, calculation: editor.calculator(option, context: rest))
        XCTAssertEqual(receipt.lines.map(\.detail), ["No tax", "2 × $75"])
        XCTAssertEqual(receipt.lines.map(\.accent), [nil, "$75"])
        let shown = CmsAmountList.arranged(receipt.lines, rows: receipt.rows, among: lines ?? [])
        XCTAssertEqual(shown.map(\.id), ["item.p", "line.1", "line.0", "item.f", "line.2"])

        // Two that start together keep their order, the item first.
        let together = try XCTUnwrap(CmsAmountList.Line(["name": .string("Same"), "start": .string("2026-12-18T14:00:00Z")]))
        XCTAssertEqual(CmsAmountList.arranged(receipt.lines, rows: receipt.rows, among: [together]).map(\.id), ["item.p", "line.0", "item.f"])
        // An editor that names none keeps the items in the list's own order.
        let plain = try library().editors[1]
        XCTAssertNil(plain.lines(context).lines)
        XCTAssertFalse(plain.listsLines)
        XCTAssertEqual(plain.lines(context).context, context)
    }

    func testOnlyTheEndOfALineIsAccented() {
        func accented(_ text: String, _ end: String?) -> [String] {
            let styled = CmsAmountLine.accented(text, end: end, .red)
            return styled.runs.filter { $0.foregroundColor != nil }.map { String(styled[$0.range].characters) }
        }
        XCTAssertEqual(accented("$5 × $5", "$5"), ["$5"])
        XCTAssertEqual(accented("$5 × 2", "$5"), [])
        XCTAssertEqual(accented("2h", nil), [])
        XCTAssertEqual(accented("2h", ""), [])
    }

    func testAmountChildRepricesWithConfiguredRateAndPreservesOrdinaryItems() throws {
        let editor = try library().editors[1]
        guard case let .amounts(spec, option) = editor.style else { return XCTFail("Missing amounts") }
        let calc = editor.calculator(option, context: ["rate": .number(75)])
        let normal = try XCTUnwrap(spec.item(kind: "fee", name: "", amount: "2")).row
        let new = try XCTUnwrap(CmsAmountList.Edit(calc, rows: [normal]))
        let rows = try new.applying(["count": .number(3)], to: [normal], spec: spec, calculation: calc)
        XCTAssertEqual(rows[1], normal)
        let receipt = try spec.receipt(rows, calculation: calc)
        XCTAssertEqual(receipt.lines.map(\.minorUnits), [225, 200])
        XCTAssertEqual(receipt.lines[0].detail, "3 boxes")
        let changed = editor.calculator(option, context: ["rate": .number(100)])
        XCTAssertThrowsError(try new.applying(["count": .number(3)], to: [normal], spec: spec, calculation: changed))
        let updated = try spec.receipt(rows, calculation: changed)
        XCTAssertEqual(updated.lines.map(\.minorUnits), [300, 200])
        let existing = try XCTUnwrap(CmsAmountList.Edit(changed, rows: updated.rows, editing: updated.lines[0]))
        let result = try existing.applying(["count": .number(4)], to: updated.rows, spec: spec, calculation: changed)
        XCTAssertEqual(result[0]["id"], rows[0]["id"])
        XCTAssertEqual(result[0].double("minorUnits"), 400)
    }
}
