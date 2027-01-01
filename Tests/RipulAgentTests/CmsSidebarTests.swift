import XCTest
import Combine
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulLiveStream

/// The sidebar round (docs/plans/cms-sidebar.md): the native choice list,
/// a side region's pinned foot, `openSidebar`, and the drawer's width.
final class CmsSidebarTests: XCTestCase {
    private func json<T: Decodable>(_ type: T.Type, _ s: String) -> T {
        try! JSONDecoder().decode(type, from: Data(s.utf8))
    }

    private func props(_ s: String) -> [String: CmsJSON] { json([String: CmsJSON].self, s) }

    // MARK: Options

    func testWrittenOptionsCarryMediaColoursAndPeriods() {
        let p = props(#"""
        { "options": [
            { "label": "Pay cycle", "media": { "symbol": "calendar" }, "placeholder": true },
            { "label": "Month", "predicate": { "operator": "thisMonth" } },
            { "value": "worked", "label": "Worked", "color": "primary", "media": { "image": "https://x.test/a.png", "template": true } },
            { "label": "Custom", "media": { "image": "https://x.test/b.png" }, "predicate": { "operator": "between" } },
            { "label": "Odd", "predicate": { "operator": "sometime" } },
            { "media": { "symbol": "x" } } ] }
        """#)
        let options = CmsChoiceList.writtenOptions(p)
        XCTAssertEqual(options.map(\.label), ["Pay cycle", "Month", "Worked", "Custom", "Odd"], "an option without a label is left out")
        XCTAssertTrue(options[0].placeholder)
        XCTAssertEqual(options[0].symbol, "calendar")
        XCTAssertEqual(options[1].predicate, "thisMonth")
        XCTAssertNil(options[1].value, "a period option writes a predicate, not a value")
        XCTAssertEqual(options[1].id, "predicate:thisMonth")
        XCTAssertEqual(options[2].value, "worked")
        XCTAssertEqual(options[2].color, "primary")
        XCTAssertEqual(options[2].image, "https://x.test/a.png")
        XCTAssertTrue(options[2].template, "its shape in the words' colour")
        XCTAssertFalse(options[3].template, "in its own colours unless it says")
        XCTAssertNil(options[4].predicate, "an operator that isn't a range operator is no period")
        XCTAssertEqual(options[4].value, "Odd", "and the label stands as its value")
        let old = CmsChoiceList.writtenOptions(props(#"{ "manualOptions": "Red, Green\nBlue" }"#))
        XCTAssertEqual(old.map(\.value), ["Red", "Green", "Blue"], "manualOptions still works")
    }

    func testQueryOptions() {
        let rows: [[String: CmsJSON]] = [
            ["id": .number(7), "name": .string("Corner Shop"), "colour": .string("#6F2D80")],
            ["id": .number(9), "name": .string("Costa")],
            ["id": .number(7), "name": .string("Again")],
        ]
        let options = CmsChoiceList.queryOptions(rows, props: props(#"{ "valueColumn": "id", "labelColumn": "name", "colorColumn": "colour" }"#))
        XCTAssertEqual(options.map(\.value), ["7", "9"], "values as text, a value seen before left out")
        XCTAssertEqual(options.map(\.label), ["Corner Shop", "Costa"])
        XCTAssertEqual(options[0].color, "#6F2D80")
        XCTAssertEqual(options[0].row["name"], .string("Corner Shop"), "the row, for a row action's slots")
        XCTAssertTrue(CmsChoiceList.queryOptions(rows, props: [:]).isEmpty, "no value column: no options")
    }

    func testQuerySymbolsUseTheFirstDistinctRowAndLeaveOtherListsAlone() throws {
        let rows = [
            props(##"{"id":1,"badge":"  cup.and.saucer.fill ","ink":"#256C66","name":"Cafe","tie":"link"}"##),
            props(#"{"id":1,"badge":"bag.fill","name":"Second role"}"#),
            props(#"{"id":2,"badge":"  "}"#),
            props(#"{"id":3,"badge":false}"#)
        ]
        let config = props(#"{"valueColumn":"id","labelColumn":"name","iconColumn":"badge","colorColumn":"ink","accessoryIconColumn":"tie"}"#)
        let options = CmsChoiceList.queryOptions(rows, props: config)
        XCTAssertEqual(options.map(\.id), ["1", "2", "3"])
        XCTAssertEqual(options.compactMap(\.symbol), ["cup.and.saucer.fill"])
        XCTAssertEqual(options.map(\.accessory), ["link", nil, nil])
        XCTAssertEqual(options.first?.color, "#256C66")
        XCTAssertEqual(options.first?.row, rows.first)
        XCTAssertTrue(CmsChoiceList.queryOptions(rows, props: ["valueColumn": .string("id")]).allSatisfy { $0.symbol == nil })
    }

    /// The website's own example (CalendarAndRichListExtensions.test.ts): headings, a locked one and one without its button.
    func testHeadingsLocksAndRowsWithoutTheirButton() {
        let rows = [props(#"{"id":"a","name":"Alpha","group_name":"Active","is_locked":false,"archived":"0"}"#), props(#"{"id":"b","name":"Beta","group_name":"Archived","is_locked":false,"archived":"1"}"#),
                    props(#"{"id":"c","name":"Gamma","group_name":"Active","is_locked":true,"archived":"0"}"#)]
        let config = props(#"{"valueColumn":"id","labelColumn":"name","selectionMode":"multi","defaultSelection":"all","selectNewOptions":true,"remember":true,"sectionColumn":"group_name","lockedWhen":{"column":"is_locked","truthy":true},"hideActionWhen":{"column":"archived","equals":"1"}}"#)
        let options = CmsChoiceList.queryOptions(rows, props: config), list = CmsChoiceList(config)
        XCTAssertEqual(options.map(\.section), ["Active", "Archived", "Active"]); XCTAssertEqual(options.map(\.locked), [false, false, true]); XCTAssertEqual(options.map(\.hidesAction), [false, true, false])
        XCTAssertEqual(CmsChoiceList.groups(options).map(\.section), ["Active", "Archived"]); XCTAssertEqual(CmsChoiceList.groups(options).map { $0.options.map(\.id) }, [["a", "c"], ["b"]])
        XCTAssertEqual(list.initialSelection(options), ["a", "b"], "a locked one is never ticked")
        XCTAssertEqual(list.restored(.init(selection: ["a", "c"], known: ["a", "b", "c"]), options), ["a"], "nor one that was locked since")
        XCTAssertEqual(CmsChoiceList.groups(CmsChoiceList.queryOptions(rows, props: ["valueColumn": .string("id")])).count, 1, "no headings: one list of them")
        for (rule, row, so) in [(#"{"column":"x","truthy":false}"#, #"{"x":"0"}"#, true), (#"{"column":"x"}"#, #"{"x":"No"}"#, false), (#"{"column":"x"}"#, #"{"x":2}"#, true), (#"{"column":"x"}"#, "{}", false), (#"{"equals":"1"}"#, #"{"x":"1"}"#, false)] {
            XCTAssertEqual(CmsChoiceList.isSo(props(rule), props(row)), so, rule + row)
        }
    }

    // MARK: Choosing

    func testDefaultsTogglesAndMinimum() {
        let options = CmsChoiceList.writtenOptions(props(#"""
        { "options": [ { "value": "a", "label": "A" }, { "value": "b", "label": "B" }, { "value": "c", "label": "C", "placeholder": true } ] }
        """#))
        let all = CmsChoiceList(props(#"{ "selectionMode": "multi", "defaultSelection": "all", "minSelected": 1, "look": "check" }"#))
        XCTAssertEqual(all.initialSelection(options), ["a", "b"], "all, placeholders left out")
        var chosen = all.toggled(["a", "b"], option: options[0])
        XCTAssertEqual(chosen, ["b"])
        chosen = all.toggled(chosen, option: options[1])
        XCTAssertEqual(chosen, ["b"], "the last one can't be unticked with minSelected 1")
        XCTAssertEqual(all.toggled(chosen, option: options[0]), ["b", "a"])

        let one = CmsChoiceList(props(#"{ "defaultSelection": "first" }"#))
        XCTAssertEqual(one.initialSelection(options), ["a"])
        XCTAssertEqual(one.toggled(["a"], option: options[1]), ["b"], "pick one")
        XCTAssertEqual(one.toggled(["a"], option: options[0]), [], "a second tap clears it, as on the web")
        let highlight = CmsChoiceList(props(#"{ "look": "highlight" }"#))
        XCTAssertEqual(highlight.toggled(["a"], option: options[0]), ["a"], "a highlight stays chosen")
        XCTAssertEqual(CmsChoiceList(props(#"{ "defaultSelection": ["b"] }"#)).initialSelection(options), ["b"])
        XCTAssertEqual(CmsChoiceList(props(#"{ "look": "fancy" }"#)).look, nil)
        // One line has room for one: choosing it again keeps it, and a list of several has its boxes.
        let field = CmsChoiceList(props(#"{ "look": "field" }"#)), only = CmsChoiceOption(value: "a", label: "A", placeholder: false, row: [:])
        XCTAssertEqual(field.look, "field")
        XCTAssertEqual(field.toggled(["a"], option: only), ["a"])
        XCTAssertEqual(CmsChoiceList(props(#"{ "look": "field", "selectionMode": "multi" }"#)).look, "check")
    }

    /// Twin of listSelectorModel.test.ts, "the period a list starts with".
    func testThePeriodAListStartsWith() {
        func starts(_ period: String?, at parameter: CmsJSON? = nil) -> String? {
            CmsChoiceList.startingPeriod([
                "defaultPeriod": period.map(CmsJSON.string) ?? .null,
                "options": .array([
                    .object(["label": .string("Month"), "predicate": .object(["operator": .string("thisMonth")])]),
                    .object(["label": .string("Year"), "predicate": .object(["operator": .string("thisYear")]), "placeholder": .bool(true)]),
                    .object(["label": .string("Custom"), "predicate": .object(["operator": .string("between")])]),
                    .object(["label": .string("Anything")])
                ])
            ], parameter: parameter)
        }
        XCTAssertEqual(starts("thisMonth"), "thisMonth")
        // A period set anywhere else stays, one with dates of its own included.
        XCTAssertNil(starts("thisMonth", at: CmsChoiceList.parameterValue("thisWeek")))
        XCTAssertNil(starts("thisMonth", at: CmsChoiceList.parameterValue("between", range: ("2026-12-01", "2026-12-07"))))
        for wrong in ["thisWeek", "thisYear", "between", "", nil] { XCTAssertNil(starts(wrong), wrong ?? "none") }
    }

    func testRefreshSelectsOnlyNewOptionsAndRetiresMissingOnes() {
        let list = CmsChoiceList(props(#"{"selectionMode":"multi","minSelected":1,"selectNewOptions":true}"#))
        let known: Set<String> = ["a", "b"]
        XCTAssertEqual(list.refreshed(["b"], previous: known, available: ["b", "a", "c"]), ["b", "c"])
        XCTAssertEqual(list.refreshed(["b"], previous: known, available: ["a", "b"]), ["b"])
        XCTAssertEqual(list.refreshed(["a"], previous: known, available: ["b", "c"]), ["c"])
        XCTAssertEqual(list.refreshed(["b"], previous: known, available: ["a"]), ["a"])
        XCTAssertEqual(list.refreshed(["a"], previous: known, available: []), [])
        XCTAssertEqual(list.refreshed([], previous: [], available: ["c"]), ["c"])
        XCTAssertFalse(CmsChoiceList(props(#"{"selectionMode":"multi"}"#)).selectNewOptions)
        XCTAssertFalse(CmsChoiceList(props(#"{"selectNewOptions":true}"#)).selectNewOptions)
    }

    /// A list that remembers starts with what was left in it (the web's `restoredSelection`, the same cases).
    func testAListStartsWithWhatWasLeftInIt() {
        func options(_ ids: [String]) -> [CmsChoiceOption] { ids.map { .init(value: $0, label: $0, placeholder: false, row: [:]) } }
        func start(_ props: [String: CmsJSON], left: [String]?, known: [String]?, now: [String]) -> [String]? {
            CmsChoiceList(props).restored(.init(selection: left, known: known), options(now))
        }
        let ticks: [String: CmsJSON] = ["selectionMode": .string("multi"), "minSelected": .number(1), "selectNewOptions": .bool(true)]
        XCTAssertEqual(start(ticks, left: ["a", "c"], known: ["a", "b", "c"], now: ["a", "b", "c"]), ["a", "c"], "what was unticked stays so")
        XCTAssertEqual(start(ticks, left: ["a"], known: ["a", "b"], now: ["a", "b", "new"]), ["a", "new"], "one added since is ticked")
        XCTAssertEqual(start(ticks, left: ["a"], known: ["a", "b"], now: ["b"]), ["b"], "what is gone is dropped, and one stays ticked")
        XCTAssertEqual(start(ticks, left: ["a"], known: ["a", "b"], now: ["x", "y"]), ["x", "y"], "somebody else's: all of theirs are new")
        XCTAssertNil(start(ticks, left: nil, known: nil, now: ["a"]), "nothing left yet: as for anybody")
        let plain: [String: CmsJSON] = ["selectionMode": .string("multi")]
        XCTAssertEqual(start(plain, left: ["a", "b"], known: ["a", "b"], now: ["b", "new"]), ["b"], "a list that doesn't take new ones")
        XCTAssertNil(start(plain, left: ["a"], known: ["a"], now: ["b"]), "nothing of it is left")
        XCTAssertEqual(start(plain, left: [], known: ["a"], now: ["a"]), [], "none, on purpose")
        XCTAssertEqual(start(["selectionMode": .string("single")], left: ["b"], known: ["a", "b"], now: ["a", "b"]), ["b"])
    }

    /// Its period too, worked out again from today, or its two days.
    func testAPeriodThatWasLeftIsThereAgain() {
        let props: [String: CmsJSON] = ["options": .array(["thisMonth", "thisWeek", "between"].map {
            .object(["label": .string($0), "predicate": .object(["operator": .string($0)])])
        })]
        func start(_ kept: CmsRememberedChoice?, now: CmsJSON? = nil) -> CmsJSON? { CmsChoiceList.restoredPeriod(kept, props, parameter: now) }
        XCTAssertEqual(start(.init(period: "thisWeek")), CmsChoiceList.parameterValue("thisWeek"))
        XCTAssertEqual(start(.init(period: "between", from: "2026-12-01", to: "2026-12-12")), CmsChoiceList.parameterValue("between", range: ("2026-12-01", "2026-12-12")))
        XCTAssertNil(start(.init(period: "between")), "with no days there is nothing to go by")
        XCTAssertNil(start(.init(period: "thisYear")), "no longer one of its options")
        XCTAssertNil(start(.init(period: "thisWeek"), now: CmsChoiceList.parameterValue("thisMonth")), "a link or a calendar has set one already")
        XCTAssertNil(start(nil))
    }

    /// What is kept comes back as it was, through the phone's own settings.
    func testWhatIsKeptComesBackAsItWas() {
        for choice in [CmsRememberedChoice(selection: ["a"], known: ["a", "b"]), .init(selection: [], known: []), .init(period: "between", from: "2026-12-01", to: "2026-12-12"), .init()] {
            XCTAssertEqual(CmsRememberedChoice(choice.kept), choice)
        }
    }

    // MARK: Output

    func testTheOutputIsTheWebs() {
        let options = CmsChoiceList.writtenOptions(props(#"""
        { "options": [ { "value": "7", "label": "Corner Shop" }, { "value": "9", "label": "Costa" },
                       { "label": "Month", "predicate": { "operator": "thisMonth" } },
                       { "label": "Custom", "predicate": { "operator": "between" } } ] }
        """#))
        XCTAssertNil(CmsChoiceList.output([], options: options), "nothing chosen: no row, as the web's null")
        let several = CmsChoiceList.output(["7", "9"], options: options)
        XCTAssertEqual(several?["value"], .string("7,9"), "comma-joined")
        XCTAssertEqual(several?["count"], .number(2))
        XCTAssertNil(several?["only"], "several: what goes by one choice waits")
        XCTAssertEqual(CmsChoiceList.output(["9"], options: options)?["only"], .string("9"))
        XCTAssertNil(CmsChoiceList.output(["predicate:thisMonth"], options: options),
                     "a period isn't a value: it writes the date parameter, the output stays null")
        XCTAssertEqual(CmsChoiceList.output(["predicate:thisMonth", "7"], options: options)?["value"], .string("7"))
        XCTAssertEqual(CmsChoiceList.parameterValue("thisMonth"),
                       .object(["operator": .string("thisMonth"), "start": .null, "end": .null]),
                       "the calendar's shared date parameter")
        XCTAssertEqual(CmsChoiceList.parameterValue("between", range: ("2026-10-01", "2026-10-14")),
                       .object(["operator": .string("between"), "start": .string("2026-10-01"), "end": .string("2026-10-14")]))
        XCTAssertEqual(CmsChoiceList.period(of: .object(["operator": .string("thisWeek")])), "thisWeek",
                       "the list's highlight follows the parameter")
        let periods = CmsChoiceList(props(#"{ "look": "highlight", "defaultSelection": ["thisMonth"] }"#))
        XCTAssertEqual(periods.initialSelection(options), [], "a default never picks a period")
    }

    // MARK: The drawer, openSidebar, sidebarWidth

    func testPageReservesOnlyAnOptedInFinalHostSlot() throws {
        let page = json(CmsPage.self, #"""
        { "id": "p", "slug": "example", "title": "Page", "bodyType": "blocks",
          "blocks": { "layout": "list", "items": [
            { "id": "heading", "type": "masthead", "props": {} },
            { "id": "fields", "type": "hostSlot", "props": {} },
            { "id": "actions", "type": "hostSlot", "props": {}, "frame": { "pin": "bottom" } } ] } }
        """#)
        let parts = CmsLevers.pageParts(page.blocks)
        XCTAssertEqual(parts.body?.allBlocks().map(\.id), ["heading", "fields"])
        XCTAssertEqual(parts.footer?.id, "actions")
        XCTAssertNil(CmsLevers.pageParts(parts.body).footer)
        var footer = try XCTUnwrap(parts.footer)
        let heading = try XCTUnwrap(parts.body?.allBlocks().first)
        XCTAssertNil(CmsLevers.pageParts(.list(items: [footer, heading], frame: nil)).footer)
        footer.hidden = true
        XCTAssertNil(CmsLevers.pageParts(.list(items: [heading, footer], frame: nil)).footer)
        footer.hidden = nil
        footer.frame?.size = "fill"
        XCTAssertNil(CmsLevers.pageParts(.list(items: [heading, footer], frame: nil)).footer)
        footer.frame?.size = nil
        footer.type = "cards"
        XCTAssertNil(CmsLevers.pageParts(.list(items: [heading, footer], frame: nil)).footer)
    }

    func testPinBottomSplitsTheRegion() {
        let page = json(CmsPage.self, #"""
        { "id": "p", "slug": "records", "title": "Records", "bodyType": "blocks", "mobileBurgers": "none",
          "blocks": { "layout": "list", "items": [
            { "id": "cal", "type": "listSelector", "props": {} },
            { "id": "me", "type": "cards", "props": {}, "frame": { "pin": "bottom" } },
            { "id": "jobs", "type": "listSelector", "props": {}, "frame": { "pin": "sideways" } } ] } }
        """#)
        XCTAssertEqual(page.mobileBurgers, "none")
        guard let blocks = page.blocks else { return XCTFail("blocks") }
        let (body, footer) = CmsDrawerOverlay.splitPinnedBottom(blocks)
        guard case .list(let scrolling, _) = body, case .list(let pinned, _)? = footer else { return XCTFail("two lists") }
        XCTAssertEqual(scrolling.map(\.id), ["cal", "jobs"])
        XCTAssertEqual(pinned.map(\.id), ["me"], "pinned to the drawer's foot")
        XCTAssertNil(scrolling[1].frame?.pin, "an unknown pin is unset")
        let (_, none) = CmsDrawerOverlay.splitPinnedBottom(.list(items: [scrolling[0]], frame: nil))
        XCTAssertNil(none)
    }

    func testTheDrawerWidthLivesOnTheSidebarLayout() {
        let blocks = json(CmsPageBlocks.self, #"""
        { "layout": "sidebar", "variant": "both", "sidebarWidth": 321, "rightSidebarWidth": 280,
          "slots": { "main": { "layout": "list", "items": [] }, "left": { "layout": "list", "items": [] } } }
        """#)
        guard case .sidebar(_, _, let frame) = blocks else { return XCTFail("a sidebar layout") }
        XCTAssertEqual(frame?.sidebarWidth(left: true), 321, "WAC's")
        XCTAssertEqual(frame?.sidebarWidth(left: false), 280, "a side's own width wins")
        let again = try! JSONDecoder().decode(CmsPageBlocks.self, from: JSONEncoder().encode(blocks))
        XCTAssertEqual(again, blocks, "kept when the page is stored")
    }

    func testADrawerCanBeAShareOfTheScreen() throws {
        func frame(_ drawer: String) throws -> CmsContainerFrame? {
            let blocks = try JSONDecoder().decode(CmsPageBlocks.self, from: Data("""
            { "layout": "sidebar", "variant": "left", "sidebarWidth": 321, "drawerWidth": \(drawer),
              "slots": { "main": { "layout": "list", "items": [] } } }
            """.utf8))
            // It survives being saved, as the other widths do.
            return try JSONDecoder().decode(CmsPageBlocks.self, from: JSONEncoder().encode(blocks)).containerFrame
        }
        let share = try frame(#""80%""#)
        XCTAssertEqual(try XCTUnwrap(share?.drawerWidth(on: 393)), 314.4, accuracy: 0.01, "an ordinary iPhone's")
        XCTAssertEqual(try XCTUnwrap(share?.drawerWidth(on: 669)), 535.2, accuracy: 0.01, "an iPhone Duo's, open")
        XCTAssertEqual(share?.sidebarWidth(left: true), 321, "beside the page it is as wide as it was")
        XCTAssertEqual(try frame("300")?.drawerWidth(on: 393), 300, "points")
        XCTAssertNil(try frame(#""140%""#)?.drawerWidth(on: 393))
        XCTAssertNil(try frame(#""wide""#)?.drawerWidth(on: 393))
        XCTAssertNil(try frame("null")?.drawerWidth(on: 393))
    }

    func testOnASidebarPageTheLeversReadTheMainRegion() {
        let page = json(CmsPage.self, #"""
        { "id": "p", "slug": "records", "title": "Records", "bodyType": "blocks", "titleDisplay": "hidden",
          "blocks": { "layout": "sidebar", "variant": "left", "slots": {
            "left": { "layout": "list", "items": [
              { "id": "leftFab", "type": "actionButton", "props": { "placement": "floating" } },
              { "id": "period", "type": "listSelector", "props": {} } ] },
            "main": { "layout": "list", "items": [
              { "id": "cal", "type": "simpleCalendar", "props": {}, "frame": { "bleed": true, "pin": "behind", "overlap": 48 } },
              { "id": "add", "type": "actionButton", "props": { "placement": "floating" } } ] } } } }
        """#)
        XCTAssertEqual(CmsLevers.firstBlock(page.blocks)?.id, "cal", "the main region's first block bleeds and pins")
        XCTAssertEqual(CmsLevers.pinnedBlock(page.blocks)?.id, "cal")
        XCTAssertEqual(CmsLevers.floatingButton(page.blocks)?.id, "add", "the main region's floating button, before a side region's")
    }

    func testAnEdgeDragStartsWithin22PointsOfTheEdge() {
        XCTAssertTrue(CmsEdgeDrag.startsAtEdge(6, width: 402, leading: true))
        XCTAssertTrue(CmsEdgeDrag.startsAtEdge(22, width: 402, leading: true))
        XCTAssertFalse(CmsEdgeDrag.startsAtEdge(30, width: 402, leading: true), "further in: the content's")
        XCTAssertTrue(CmsEdgeDrag.startsAtEdge(395, width: 402, leading: false))
        XCTAssertFalse(CmsEdgeDrag.startsAtEdge(200, width: 402, leading: false))
    }

    @MainActor
    func testRowActionPushesDetailsWithoutChangingTheListFilter() {
        let runtime = CmsRuntime(cmsId: "c", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.openDrawer = CmsRuntime.DrawerRequest(edge: .leading, slot: .list(items: [], frame: nil))
        let filter = props(#"{ "value": [2, 4] }"#)
        runtime.setSelectedRows("filter", rows: [filter])
        runtime.setSelectedRows("jobs", rows: [props(#"{ "id": 2 }"#)])
        var action = props(#"""
        {"actionType":"navigatePage","targetPageSlug":"details","selectRowForQuery":"jobs",
         "form":{"mutationSlug":"edit_job"},"_formRow":{"id":4,"name":"Second job"}}
        """#)
        XCTAssertTrue(runtime.navigateFromRow(action))
        XCTAssertEqual(runtime.selectedRow("jobs"), action.object("_formRow"))
        XCTAssertEqual(runtime.selectedRow("filter"), filter)
        XCTAssertEqual(runtime.pendingNavigation?.pageSlug, "details")
        XCTAssertNil(runtime.openDrawer)
        action["selectRowForQuery"] = nil
        XCTAssertFalse(runtime.navigateFromRow(action))
        action["selectRowForQuery"] = .string("jobs")
        action["actionType"] = .string("mutation")
        XCTAssertFalse(runtime.navigateFromRow(action))
        action["actionType"] = .string("navigatePage")
        action["_formRow"] = nil
        XCTAssertFalse(runtime.navigateFromRow(action))
    }

    /// A widget's tap picks before the list has loaded, and the list keeps it.
    @MainActor
    func testAPickIsATapOnTheOption() throws {
        let runtime = CmsRuntime(cmsId: "c", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        func list(_ props: String) throws -> CmsBlock {
            try JSONDecoder().decode(CmsBlock.self, from: Data(#"{"id":"b1","slug":"shops","type":"listSelector","props":\#(props)}"#.utf8))
        }
        runtime.pick("3", in: try list(#"{"optionsSource":"query","querySlug":"my_shops","valueColumn":"id","selectNewOptions":true}"#))
        XCTAssertEqual(runtime.listChoices["shops"]?.selection, ["3"])
        XCTAssertEqual(runtime.selectedRow("shops"), CmsChoiceList.output(["3"], options: [CmsChoiceOption(value: "3", label: "Tea shop", placeholder: false, row: [:])]))

        let periods = try list(#"{"parameterId":"range","options":[{"label":"Week","predicate":{"operator":"thisWeek"}},{"label":"Custom","predicate":{"operator":"between"}}]}"#)
        runtime.pick("thisWeek", in: periods)
        XCTAssertEqual(CmsChoiceList.period(of: runtime.parameters["range"]), "thisWeek")
        runtime.pick("between", in: periods)
        XCTAssertEqual(CmsChoiceList.period(of: runtime.parameters["range"]), "thisWeek", "a range needs its dates")
        XCTAssertEqual(runtime.listChoices["shops"]?.selection, ["3"], "a period isn't a value")

        runtime.pick("2027-01-04..2027-01-10", in: periods)
        XCTAssertEqual(CmsChoiceList.period(of: runtime.parameters["range"]), "between")
        let week = runtime.parameters["range"]
        XCTAssertEqual(week?.objectValue?.string("start"), "2027-01-04")
        XCTAssertEqual(week?.objectValue?.string("end"), "2027-01-10")
        runtime.pick("2027-01-11..2027-01-17", in: try list(#"{"parameterId":"range","options":[{"label":"Week","predicate":{"operator":"thisWeek"}}]}"#))
        XCTAssertEqual(runtime.parameters["range"], week, "a list with no days of its own")
        for nothing in ["..", "2027-01-04..", "2027-01-10..2027-01-04", "2027-13-04..2027-13-10", "4 Jan..10 Jan"] { XCTAssertNil(CmsChoiceList.days(nothing), nothing) }
    }

    /// A card says what to pick in the lists of the page it opens, with values of its own row. A list that remembers keeps what somebody left it with.
    @MainActor
    func testACardPicksInTheListsOfThePageItOpens() throws {
        var config = CmsClientConfig(getToken: { nil })
        config.keepsNothing = true
        let runtime = CmsRuntime(cmsId: "c", client: CmsClient(config: config))
        let page = try JSONDecoder().decode(CmsPage.self, from: Data(#"""
        {"id":"p1","slug":"shifts","title":"Shifts","bodyType":"blocks","blocks":{"layout":"list","items":[
          {"id":"b0","slug":"side","type":"container","props":{},"children":{"layout":"list","items":[
            {"id":"b1","slug":"jobs","type":"listSelector","props":{"optionsSource":"query","querySlug":"my_jobs","valueColumn":"id"}}]}},
          {"id":"b2","slug":"period","type":"listSelector","props":{"parameterId":"range","options":[{"label":"Custom","predicate":{"operator":"between"}}]}},
          {"id":"b3","slug":"note","type":"text","props":{}}]}}
        """#.utf8))
        runtime.pagesOnOffer = ["shifts": page]
        let card = json([String: CmsJSON].self, #"{"open":{"page":"shifts","choose":{"jobs":"{id}","period":"{from}..{to}","note":"{id}","gone":"{id}"}}}"#)
        guard case .openPage("shifts", params: [:], query: nil, choose: let choices)? = CmsCardAction(.object(card)) else { return XCTFail("no page to open") }

        runtime.pick(choices, on: "shifts", row: ["from": .string("2027-01-04")])
        XCTAssertNil(runtime.listChoices["jobs"], "a row with no id picks nothing")
        XCTAssertNil(runtime.parameters["range"])
        runtime.pick(choices, on: "elsewhere", row: ["id": .number(3)])
        XCTAssertNil(runtime.listChoices["jobs"])

        runtime.pick(choices, on: "shifts", row: ["id": .number(3), "from": .string("2027-01-04"), "to": .string("2027-01-10")])
        XCTAssertEqual(runtime.listChoices["jobs"]?.selection, ["3"])
        XCTAssertEqual(CmsChoiceList.period(of: runtime.parameters["range"]), "between")
        XCTAssertEqual(Set(runtime.listChoices.keys), ["jobs"])

        // A swipe and a menu row read it as a card does.
        XCTAssertEqual(CmsSwipe.action(card), CmsCardAction(.object(card)))
    }

    func testOpenSidebarOnACard() {
        XCTAssertEqual(CmsCardAction(.object(["open": .object(["sidebar": .string("left")])])), .openSidebar("left"))
        XCTAssertEqual(CmsCardAction(.object(["open": .object(["sidebar": .string("right")])])), .openSidebar("right"))
        XCTAssertEqual(CmsCardAction(.object(["open": .object(["sidebar": .string("up")])])), .openSidebar("left"), "unset or unknown: left")
    }

    @MainActor
    func testOpenSidebarOpensTheRegionOnThatEdge() {
        let runtime = CmsRuntime(cmsId: "c", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.openSidebar(edge: "left")
        XCTAssertNil(runtime.openDrawer, "no region on that edge: nothing")
        let slot = CmsPageBlocks.list(items: [], frame: nil)
        runtime.edgeSwipeLeftSlot = slot
        runtime.openSidebar(edge: nil)
        XCTAssertEqual(runtime.openDrawer?.edge, .leading)
        runtime.openDrawer = nil
        runtime.openSidebar(edge: "right")
        XCTAssertNil(runtime.openDrawer)
    }

    // MARK: Following the finger (CmsDrawerTrack)

    func testAReleaseSettlesByPositionAndSpeed() {
        XCTAssertTrue(CmsDrawerTrack.settlesOpen(progress: 0.6, velocity: 0, width: 321), "past halfway, still: open")
        XCTAssertFalse(CmsDrawerTrack.settlesOpen(progress: 0.4, velocity: 0, width: 321), "short of halfway, still: closed")
        XCTAssertTrue(CmsDrawerTrack.settlesOpen(progress: 0.2, velocity: 1200, width: 321), "a quick flick opens from a short pull")
        XCTAssertFalse(CmsDrawerTrack.settlesOpen(progress: 0.8, velocity: -1200, width: 321), "a quick flick back closes it")
    }

    @MainActor
    func testAnEdgePanMovesTheTrackNotPublishedState() {
        let runtime = CmsRuntime(cmsId: "c", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.edgeSwipeLeftWidth = 321
        var publishes = 0
        let watch = runtime.objectWillChange.sink { publishes += 1 }
        runtime.beginInteractiveDrawer(edge: .leading, slot: .list(items: [], frame: nil))
        XCTAssertEqual(runtime.openDrawer?.edge, .leading)
        let afterBegin = publishes
        for pulled in stride(from: 0.0, through: 300.0, by: 10.0) {
            runtime.dragDrawer(pulled: pulled, edge: .leading)
        }
        XCTAssertEqual(publishes, afterBegin, "a finger's moves publish nothing (no page re-render per frame)")
        XCTAssertEqual(runtime.drawerTrack.progress, 300 / 321, accuracy: 0.001)
        runtime.dragDrawer(pulled: 500, edge: .leading)
        XCTAssertEqual(runtime.drawerTrack.progress, 1, "held to fully open")
        watch.cancel()
    }

    @MainActor
    func testClosingWithoutAViewRemovesTheDrawerAndCallsItsHook() {
        let runtime = CmsRuntime(cmsId: "c", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        var dismissed = false
        runtime.openDrawer = CmsRuntime.DrawerRequest(edge: .leading, slot: .list(items: [], frame: nil),
                                                      onDismiss: { dismissed = true })
        runtime.closeDrawer()
        XCTAssertNil(runtime.openDrawer)
        XCTAssertTrue(dismissed)
        XCTAssertEqual(runtime.drawerTrack.progress, 0)
    }
}
