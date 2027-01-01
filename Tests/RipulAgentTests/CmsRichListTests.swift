import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI
import RipulThemeKit
@testable import RipulUI

final class CmsRichListTests: XCTestCase {
    func testSpecParsesDefaultsAndNestedSections() {
        let props: [String: CmsJSON] = [
            "querySlug": .string("host:recent_items"),
            "rowKey": .string("uid"),
            "scroll": .string("self"),
            "height": .number(360),
            "surface": .string("plain"),
            "density": .string("compact"),
            "row": .object([
                "leading": .object([
                    "glyphColumn": .string("glyph"),
                    "iconColumn": .string("icon"),
                    "colorColumn": .string("color"),
                    "badgeIconColumn": .string("badge"),
                ]),
                "title": .object([
                    "textColumn": .string("name"),
                    "boldColumn": .string("unread"),
                    "countPillColumn": .string("childCount"),
                ]),
                "subtitle": .object([
                    "segmentsColumn": .string("segments"),
                    "tagsColumn": .string("tags"),
                ]),
                "trailing": .object([
                    "textColumn": .string("when"),
                    "pulseIconColumn": .string("pulse"),
                ]),
            ]),
            "grouping": .object([
                "sliceColumn": .string("slice"),
                "joinsNextColumn": .string("joins"),
                "rowKindColumn": .string("kind"),
                "disclosure": .object([
                    "column": .string("hasKids"),
                    "expandedColumn": .string("expanded"),
                    "action": .object(["open": .object(["host": .string("toggle")])]),
                ]),
            ]),
            "interactions": .object([
                "tap": .object(["open": .object(["host": .string("open"), "params": .object(["id": .string("{uid}")])])]),
                "contextMenu": .array([
                    .object([
                        "label": .string("Mark Read"),
                        "icon": .string("envelope.open"),
                        "whenColumn": .string("unread"),
                        "action": .object(["open": .object(["host": .string("markRead")])]),
                    ]),
                    .object([
                        "label": .string("Mark Unread"),
                        "icon": .string("envelope.badge"),
                        "whenColumn": .string("unread"),
                        "whenFalsy": .bool(true),
                        "action": .object(["open": .object(["host": .string("markUnread")])]),
                    ]),
                ]),
            ]),
        ]

        let spec = CmsRichListSpec(props: props)
        XCTAssertEqual(spec.querySlug, "host:recent_items")
        XCTAssertEqual(spec.rowKey, "uid")
        XCTAssertEqual(spec.scroll, "self")
        XCTAssertEqual(spec.height, 360)
        XCTAssertEqual(spec.surface, "plain")
        XCTAssertEqual(spec.density, "compact")
        XCTAssertEqual(spec.title.textColumn, "name")
        XCTAssertEqual(spec.title.boldColumn, "unread")
        XCTAssertEqual(spec.grouping?.sliceColumn, "slice")
        XCTAssertNotNil(spec.grouping?.disclosure)
        XCTAssertEqual(spec.interactions?.contextMenu.count, 2)

        let unreadRow: [String: CmsJSON] = ["uid": .string("a"), "unread": .string("true")]
        XCTAssertTrue(spec.interactions!.contextMenu[0].isVisible(for: unreadRow))
        XCTAssertFalse(spec.interactions!.contextMenu[1].isVisible(for: unreadRow))

        let readRow: [String: CmsJSON] = ["uid": .string("b"), "unread": .string("false")]
        XCTAssertFalse(spec.interactions!.contextMenu[0].isVisible(for: readRow))
        XCTAssertTrue(spec.interactions!.contextMenu[1].isVisible(for: readRow))
    }

    /// Every text of a row may be words with the row's values among them, over the one column that older apps read.
    func testWordsWithARowsValuesAmongThem() throws {
        let props = try JSONDecoder().decode([String: CmsJSON].self, from: Data(#"""
        {"querySlug":"jobs","row":{"title":{"textColumn":"job","textTemplate":"{job} – {role}"},"subtitle":{"textTemplate":"Paid {pay|£#,##0.00}","badgeColumn":"role"},"fold":{"labelTemplate":"{count} more"}},"grouping":{"sectionColumn":"group","sectionTitleTemplate":"Jobs in {city}"}}
        """#.utf8))
        let spec = CmsRichListSpec(props: props), row: [String: CmsJSON] = ["job": .string("Tesco"), "role": .string("Accountant"), "pay": .number(20), "count": .number(4), "city": .string("Leeds")]
        XCTAssertEqual(CmsRichListRow.string(row, spec.title.textColumn), "Tesco – Accountant")
        XCTAssertEqual(CmsRichListRow.string(row.merging(["role": .string("")]) { $1 }, spec.title.textColumn), "Tesco", "with nothing to join, nothing joins")
        XCTAssertEqual(CmsRichListRow.string(row, spec.subtitle?.textColumn), "Paid £20.00")
        XCTAssertEqual(CmsRichListRow.string(row, spec.subtitle?.badgeColumn), "Accountant", "one column by itself, as before")
        XCTAssertEqual(CmsRichListRow.string(row, spec.fold?.labelColumn), "4 more")
        XCTAssertEqual(CmsRichListRow.string(row, spec.grouping?.sectionTitleColumn), "Jobs in Leeds")
        XCTAssertEqual(CmsRichListSpec(props: ["querySlug": .string("jobs")]).title.textColumn, "title", "and what it reads by itself")
    }

    /// A card whose other side is another row of the list (the website's rules, CalendarAndRichListExtensions.test.ts): the two are one card, which stays the
    /// row it is, where it is.
    func testACardShowsTheRowThatIsItsOtherSide() throws {
        func decoded<T: Decodable>(_ json: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }
        let spec = CmsRichListSpec(props: try decoded(#"{"querySlug":"entries","rowKey":"key","row":{"flip":{"sideOf":"side_of"}},"grouping":{"sectionColumn":"week"}}"#))
        let rows: [[String: CmsJSON]] = try decoded(#"""
        [{"key":"plan","side_of":"a","week":"1","hours":"5h","note":"As planned"},{"key":"a","week":"2","hours":"4h","pay":"£40"},{"key":"b","hours":"1h"},
         {"key":"again","side_of":"a","hours":"6h"},{"key":"lost","side_of":"nobody","hours":"7h"}]
        """#)
        // Each side comes with the other one, for a form opened from it to turn to.
        func sides(_ flipped: Set<String>) -> [(shown: [String: CmsJSON], back: [String: CmsJSON]?)] {
            spec.showing(rows, flipped: flipped).map { row in
                var shown = row
                let back = shown.removeValue(forKey: CmsRichListSpec.otherSide)?.objectValue
                return (shown, back)
            }
        }
        let first = sides([]).map(\.shown)
        XCTAssertEqual(first.map { $0["key"] }, ["a", "b", "again", "lost"].map(CmsJSON.string), "one that says it is another side too, and one whose other isn't listed, are cards of their own")
        XCTAssertEqual(first.map { $0["__flipped"] }, [.bool(false), nil, nil, nil], "a part of its design can be for a card with two sides, and for one of them")
        XCTAssertEqual(first[0]["hours"], .string("4h"))
        let turned = sides(["a", "b", "lost"]).map(\.shown)
        XCTAssertEqual(turned[0], ["key": .string("a"), "side_of": .string("a"), "week": .string("2"), "hours": .string("5h"), "note": .string("As planned"), "__flipped": .bool(true)],
                       "all the other row says, in its own place")
        XCTAssertEqual(Array(turned.dropFirst()), Array(first.dropFirst()), "one with no other side has nothing else to show")
        XCTAssertEqual(sides([]).map(\.back), [turned[0], nil, nil, nil])
        XCTAssertEqual(sides(["a"]).map(\.back), [first[0], nil, nil, nil])
        XCTAssertEqual(spec.showing([rows[1], rows[2]], flipped: ["a"]), [rows[1], rows[2]])
        XCTAssertEqual(CmsRichListSpec(props: ["rowKey": .string("key")]).showing(rows, flipped: ["a"]), rows, "a list whose cards have one side")
        // Column by column, as the website's first flip was written.
        let mapped = CmsRichListSpec(props: try decoded(#"{"rowKey":"key","row":{"flip":{"columnMap":{"hours":"pay"},"whenColumn":"pay"}}}"#))
        XCTAssertEqual(mapped.showing(rows, flipped: ["a", "b"]).map { $0["hours"] }, ["5h", "£40", "1h", "6h", "7h"].map(CmsJSON.string))
        XCTAssertEqual(mapped.showing(rows, flipped: ["a"]).map { $0["__flipped"] }, [nil, .bool(true), nil, nil, nil])
        guard case .flip? = CmsCardAction(.object(["flip": .bool(true)])) else { return XCTFail("the action that turns it") }
        XCTAssertNil(CmsCardAction(.object(["flip": .bool(false)])))
    }

    /// A form opened from a card with two sides can turn to the one the other side opens, and back.
    func testAFormTurnsToTheOneOfItsCardsOtherSide() throws {
        func decoded<T: Decodable>(_ json: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }
        let spec = CmsRichListSpec(props: try decoded(#"{"querySlug":"entries","rowKey":"key","row":{"flip":{"sideOf":"side_of"}}}"#))
        let rows: [[String: CmsJSON]] = try decoded(#"""
        [{"key":"a","kind":"shift","hours":"4h"},{"key":"plan","side_of":"a","kind":"planned","hours":"5h"},{"key":"b","kind":"shift","hours":"1h"}]
        """#)
        let link = try XCTUnwrap(CmsRowFormSpec(try decoded(#"""
        {"mutationSlug":"edit","onlyWhen":{"column":"kind","in":["shift","planned"]},"variants":[{"when":{"column":"kind","equals":"planned"},"mutationSlug":"edit_planned"}]}
        """#)))
        let shown = spec.showing(rows, flipped: []), opened = CmsRecordFormRequest(spec: link, row: shown[0])
        XCTAssertEqual(opened.spec.mutationSlug, "edit")
        let other = try XCTUnwrap(opened.turned)
        XCTAssertEqual(other.spec.mutationSlug, "edit_planned")
        XCTAssertEqual(other.row["hours"], .string("5h"))
        XCTAssertEqual(other.row["__flipped"], .bool(true), "what the card is told, to show the side last open")
        XCTAssertEqual(other.row["key"], .string("a"))
        let back = try XCTUnwrap(other.turned)
        XCTAssertEqual([back.spec.mutationSlug, back.row.string("hours")], ["edit", "4h"])
        XCTAssertNotEqual(back.id, opened.id, "a form of its own, read again")
        XCTAssertNil(CmsRecordFormRequest(spec: link, row: shown[1]).turned, "a card with one side")
        let shifts = try XCTUnwrap(CmsRowFormSpec(try decoded(#"{"mutationSlug":"edit","onlyWhen":{"column":"kind","in":["shift"]}}"#)))
        XCTAssertNil(CmsRecordFormRequest(spec: shifts, row: shown[0]).turned, "the other side has no form")
    }

    /// The cards of a list stand off the page as the site's list style has its cards do.
    func testCardsHaveTheShadowOfTheSitesListStyle() throws {
        let config = try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(#"""
        {"defaultListStyle":"rows","listStyles":{"rows":{"basedOn":"cards","card":{"shadow":{"opacity":0.2,"radius":10,"offsetY":2}}},
         "tile":{"basedOn":"cards","card":{"shadow":{"opacity":0.3,"radius":5,"offsetY":1}}},"flat":{"basedOn":"system"}}}
        """#.utf8))
        func shadow(_ name: String?) -> CmsListCardShadow { CmsListCardShadow(CmsResolvedListStyle(config: config, block: name, dark: false)) }
        XCTAssertEqual(shadow(nil).radius, 10, "the theme's own where the list names none")
        XCTAssertEqual(shadow("tile").radius, 5)
        XCTAssertEqual(shadow("tile").offsetY, 1)
        XCTAssertEqual(shadow("flat").radius, 3, "a style with none leaves the faint one")
    }

    func testRowFieldExtractionAndTemplateInterpolation() {
        let row: [String: CmsJSON] = [
            "slice": .string("top"),
            "parentTitle": .string("Release 3.1"),
            "segments": .array([
                .object(["icon": .string("macstudio"), "color": .string("mutedText")]),
                .object(["text": .string("Opus 5.5"), "color": .string("#D97706"), "priority": .number(1)]),
                .object(["text": .string("ripul"), "separatorBefore": .bool(true)]),
            ]),
            "tags": .array([
                .string("3.1"),
                .object(["text": .string("ios"), "color": .string("primary")]),
            ]),
            "icons": .array([
                .object(["icon": .string("iphone"), "color": .string("accent"), "label": .string("Using iPhone 17 Pro simulator"), "placement": .string("beforeText")]),
                .object(["icon": .string("person.2.fill"), "label": .string("Group")]),
            ]),
        ]

        XCTAssertEqual(CmsRichListRow.groupSlice(row, "slice"), .top)
        XCTAssertEqual(CmsRichListRow.segments(row, "segments").count, 3)
        XCTAssertEqual(CmsRichListRow.segments(row, "segments")[2].separatorBefore, true)
        XCTAssertEqual(CmsRichListRow.tags(row, "tags").map(\.text), ["3.1", "ios"])
        let trailingIcons = CmsRichListRow.trailingIcons(row, "icons")
        XCTAssertEqual(trailingIcons.map(\.icon), ["iphone", "person.2.fill"])
        XCTAssertEqual(trailingIcons.map(\.placement), ["beforeText", nil])
        XCTAssertEqual(
            CmsRichListRow.fillTemplate("Take Out From Under “{parentTitle}”", row: row),
            "Take Out From Under “Release 3.1”"
        )
    }

    @MainActor
    func testRegistrySupportsRichListAndAdvertisesCapability() {
        XCTAssertTrue(CmsBlockRegistry.supports("richList"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.richList@1"))
    }

    @MainActor
    func testInvokeHostActionUnwrapsTypedParamsAndTemplates() {
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        var capturedName: String?
        var capturedParams: [String: CmsJSON]?
        runtime.onHostAction = { name, params in
            capturedName = name
            capturedParams = params
        }

        let row: [String: CmsJSON] = ["id": .string("chat_42"), "verb": .string("open")]
        runtime.invokeHostAction(
            "home.recentSessionAction",
            params: [
                "id": .object(["value": .string("{id}"), "type": .string("text")]),
                "verb": .string("{verb}"),
                "count": .object(["value": .number(5), "type": .string("number")]),
            ],
            row: row
        )

        XCTAssertEqual(capturedName, "home.recentSessionAction")
        XCTAssertEqual(capturedParams?.string("id"), "chat_42")
        XCTAssertEqual(capturedParams?.string("verb"), "open")
        XCTAssertEqual(capturedParams?.double("count"), 5)
    }

    func testSpecParsesRowLayoutSectionGroupingStateAndPagination() {
        let props: [String: CmsJSON] = [
            "querySlug": .string("host:decisions_rows"),
            "stateQuery": .string("host:decisions_state"),
            "loadingColumn": .string("loading"),
            "emptyTextColumn": .string("emptyText"),
            "surfaceColumn": .string("listSurface"),
            "testId": .string("DecisionList"),
            "row": .object([
                "layout": .object([
                    "kind": .string("stack"),
                    "children": .array([.object(["kind": .string("text"), "text": .string("{title}")])]),
                ]),
            ]),
            "grouping": .object([
                "sectionColumn": .string("sectionTitle"),
            ]),
            "pagination": .object([
                "stateQuery": .string("host:decisions_state"),
                "hasMoreColumn": .string("hasMore"),
                "loadingColumn": .string("loading"),
                "label": .string("Show More"),
                "autoTrigger": .bool(true),
                "action": .object(["open": .object(["host": .string("decisions.loadMore")])]),
            ]),
        ]
        let spec = CmsRichListSpec(props: props)
        XCTAssertNotNil(spec.rowLayout)
        XCTAssertEqual(spec.grouping?.sectionColumn, "sectionTitle")
        XCTAssertEqual(spec.stateQuery, "host:decisions_state")
        XCTAssertEqual(spec.emptyTextColumn, "emptyText")
        XCTAssertEqual(spec.surfaceColumn, "listSurface")
        XCTAssertEqual(spec.testId, "DecisionList")
        XCTAssertEqual(spec.pagination?.hasMoreColumn, "hasMore")
        XCTAssertEqual(spec.pagination?.autoTrigger, true)
    }

    func testVirtualLayoutEngineBuildsSectionedCardAndPlainGeometry() {
        let entries: [CmsRichListEntry] = [
            .init(id: "d1", row: ["id": .string("d1"), "section": .string("Strategic")], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: false),
            .init(id: "d2", row: ["id": .string("d2"), "section": .string("Strategic")], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: false),
            .init(id: "d3", row: ["id": .string("d3"), "section": .string("Working")], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: true),
        ]

        // Sectioned "card": 2 headers + 3 rows + pagination = 6 items, 2 card groups.
        let cardBuilt = CmsRichListVirtualLayoutEngine.build(
            entries: entries,
            sectionColumn: "section",
            effectiveSurface: "card",
            hasPagination: true,
            defaultRowHeight: 80
        )
        XCTAssertEqual(cardBuilt.engine.items.count, 6)
        XCTAssertEqual(cardBuilt.engine.cardGroups.count, 2)
        // Last entry in each section must suppress outer bottom separator.
        XCTAssertFalse(cardBuilt.normalizedEntries[0].hidesOuterBottomSeparator)
        XCTAssertTrue(cardBuilt.normalizedEntries[1].hidesOuterBottomSeparator)
        XCTAssertTrue(cardBuilt.normalizedEntries[2].hidesOuterBottomSeparator)

        // Header 0 at y=0 (h=18), gap 6 -> row d1 at y=24 (h=80), row d2 at y=104 (h=80) => card 0: [24, 184].
        XCTAssertEqual(cardBuilt.engine.originsY[0], 0)
        XCTAssertEqual(cardBuilt.engine.originsY[1], 24)
        XCTAssertEqual(cardBuilt.engine.originsY[2], 104)
        XCTAssertEqual(cardBuilt.engine.cardGroups[0].minY, 24)
        XCTAssertEqual(cardBuilt.engine.cardGroups[0].maxY, 184)

        // Section gap 18 -> Header 1 at y=202 (h=18), gap 6 -> row d3 at y=226 (h=80) => card 1: [226, 306].
        XCTAssertEqual(cardBuilt.engine.originsY[3], 202)
        XCTAssertEqual(cardBuilt.engine.originsY[4], 226)
        XCTAssertEqual(cardBuilt.engine.cardGroups[1].minY, 226)
        XCTAssertEqual(cardBuilt.engine.cardGroups[1].maxY, 306)

        // Pagination footer sits 18pt below last card: y=324, h=44 => total 368.
        XCTAssertEqual(cardBuilt.engine.originsY[5], 324)
        XCTAssertEqual(cardBuilt.engine.totalHeight, 368)

        // Sectioned "plain": zero card groups, zero gaps between sections.
        let plainBuilt = CmsRichListVirtualLayoutEngine.build(
            entries: entries,
            sectionColumn: "section",
            effectiveSurface: "plain",
            hasPagination: false,
            defaultRowHeight: 80
        )
        XCTAssertTrue(plainBuilt.engine.cardGroups.isEmpty)
        XCTAssertEqual(plainBuilt.engine.originsY[0], 0)
        XCTAssertEqual(plainBuilt.engine.originsY[1], 30)
        XCTAssertEqual(plainBuilt.engine.originsY[3], 190)

        // A card for each row: twelve points between them, or as many as the site says (rowGap).
        func cards(_ props: [String: CmsJSON]) -> [CGFloat] {
            let spec = CmsRichListSpec(props: props)
            return CmsRichListVirtualLayoutEngine.build(entries: entries, sectionColumn: nil, effectiveSurface: spec.surface, rowGap: spec.rowGap, hasPagination: false, defaultRowHeight: 80).engine.originsY
        }
        XCTAssertEqual(Array(cards(["surface": .string("cards")]).prefix(3)), [0, 92, 184]); XCTAssertEqual(Array(cards(["surface": .string("cards"), "rowGap": .number(10)]).prefix(3)), [0, 90, 180])
        XCTAssertEqual(CmsRichListSpec(props: ["rowGap": .number(900)]).rowGap, 40)
    }

    /// With words alone a swipe's button is as wide as they need, and never less than iOS's own; with a symbol over them they are all alike.
    func testASwipesButtonIsAsWideAsItsWords() {
        func width(_ label: String, symbol: String? = nil) -> CGFloat { CmsSwipeButton.width(of: .init(id: label, label: label, systemImage: symbol, tint: .red) {}) }
        XCTAssertEqual(width("Edit"), 62)
        XCTAssertGreaterThan(width("Cancel holiday"), width("Approve"))
        XCTAssertEqual([width("Edit", symbol: "pencil"), width("Cancel holiday", symbol: "xmark")], [78, 78])
    }

    /// A week's heading in a site's list has the gap over it among its own 44 points, and the first has none to have.
    @MainActor
    func testTheGapOverASectionsHeadingIsPartOfIt() {
        let entries: [CmsRichListEntry] = ["fold", "item", "fold", "item"].enumerated().map { i, kind in
            .init(id: "r\(i)", row: ["row_kind": .string(kind)], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: false)
        }
        func tops(style: String = "section", gap: Double = 10, source: CmsThemeSource = .site) -> [CGFloat] {
            let spec = CmsRichListSpec(props: ["surface": .string("cards"), "rowGap": .number(gap), "grouping": .object(["rowKindColumn": .string("row_kind")]),
                                               "row": .object(["title": .object(["textColumn": .string("job")]), "fold": .object(["style": .string(style)])])])
            let theme = CmsPortalTheme(config: nil, effectiveDark: false, source: source)
            return CmsRichListVirtualLayoutEngine.build(entries: entries, sectionColumn: nil, effectiveSurface: spec.surface, rowGap: spec.rowGap,
                                                        headingLift: { spec.headingLift($0, theme: theme) }, hasPagination: false, defaultRowHeight: 44).engine.originsY
        }
        XCTAssertEqual(Array(tops().prefix(4)), [0, 54, 98, 152], "the second heading starts where the row over it ends")
        XCTAssertEqual(Array(tops(gap: 40).prefix(4)), [0, 84, 144, 228], "and its words are never nearer it than the gap")
        XCTAssertEqual(Array(tops(style: "fold").prefix(4)), [0, 54, 108, 162], "a fold that is no heading is a row as the others")
        XCTAssertEqual(Array(tops(source: .host).prefix(4)), [0, 54, 108, 162], "as is one in an app's own list")
    }

    func testVirtualLayoutEngineBinarySearchHeightUpdatesAndSeeding() {
        let entries: [CmsRichListEntry] = (0..<450).map { i in
            .init(
                id: "r\(i)",
                row: ["id": .string("r\(i)")],
                slice: nil,
                showsGroupDivider: false,
                hidesOuterBottomSeparator: i == 449
            )
        }
        var (engine, _) = CmsRichListVirtualLayoutEngine.build(
            entries: entries,
            sectionColumn: nil,
            effectiveSurface: "card",
            hasPagination: true,
            defaultRowHeight: 76
        )
        XCTAssertEqual(engine.items.count, 451)
        XCTAssertEqual(engine.cardGroups.count, 1)

        // Measure first 10 rows at 100pt, then seed unmeasured rows to 100pt.
        for i in 0..<10 {
            let delta = engine.updateHeight(at: i, to: 100)
            XCTAssertEqual(delta, 24)
        }
        engine.seedUnmeasuredRowHeights(with: 100)
        // 450 rows * 100 + 44 pagination = 45,044.
        XCTAssertEqual(engine.totalHeight, 45_044)
        XCTAssertEqual(engine.cardGroups[0].minY, 0)
        XCTAssertEqual(engine.cardGroups[0].maxY, 45_044)

        // Binary search viewport [2000, 2850] -> rows 20..28 (inclusive -> 20..<29).
        XCTAssertEqual(engine.visibleIndexRange(minY: 2000, maxY: 2850), 20..<29)
        XCTAssertEqual(engine.visibleIndexRange(minY: -500, maxY: -10), 0..<0)
        XCTAssertEqual(engine.visibleIndexRange(minY: 50_000, maxY: 51_000), 0..<0)

        // Expanding row 22 by +160pt shifts all later origins and cardGroup.maxY.
        let delta = engine.updateHeight(at: 22, to: 260)
        XCTAssertEqual(delta, 160)
        XCTAssertEqual(engine.originsY[23], 2460)
        XCTAssertEqual(engine.totalHeight, 45_204)
        XCTAssertEqual(engine.cardGroups[0].maxY, 45_204)
    }

    @MainActor
    func testDecisionsHostDataCacheMutatesOnlyToggledRow() {
        XCTAssertEqual(RipulCmsDecisionsHostDataBuilder.trimTrailingColon("Cache layout: "), "Cache layout")
        XCTAssertEqual(RipulCmsDecisionsHostDataBuilder.trimTrailingColon("Cache layout："), "Cache layout")
        XCTAssertEqual(RipulCmsDecisionsHostDataBuilder.trimTrailingColon("Cache layout"), "Cache layout")

        let decisions: [ProjectDecision] = (1...5).map { n in
            ProjectDecision(
                id: "dec-\(n)",
                projectId: "proj-1",
                projectName: "Wac 3.1",
                number: n,
                level: "working",
                title: "Decision \(n): ",
                decision: "Use option A",
                state: "in_force",
                createdAt: 1_760_000_000_000
            )
        }

        let cache = RipulCmsDecisionsHostDataCache()
        let initial = cache.hostData(
            decisions: decisions,
            openIds: [],
            loading: false,
            failed: false,
            canOpenChats: true,
            embedded: true
        )
        let initialRows = initial["host:decisions_rows"] ?? []
        XCTAssertEqual(initialRows.count, 5)
        XCTAssertEqual(initialRows[2]["title"]?.stringValue, "Decision 3")
        XCTAssertEqual(initialRows[2]["isExpanded"]?.stringValue, "false")
        XCTAssertEqual(initialRows[2]["chevronIcon"]?.stringValue, "chevron.right")

        // Toggle only dec-3; verify dec-3 flips and all other rows remain untouched.
        let toggled = cache.hostData(
            decisions: decisions,
            openIds: ["dec-3"],
            loading: false,
            failed: false,
            canOpenChats: true,
            embedded: true
        )
        let toggledRows = toggled["host:decisions_rows"] ?? []
        XCTAssertEqual(toggledRows[2]["isExpanded"]?.stringValue, "true")
        XCTAssertEqual(toggledRows[2]["isFolded"]?.stringValue, "false")
        XCTAssertEqual(toggledRows[2]["chevronIcon"]?.stringValue, "chevron.down")
        XCTAssertEqual(toggledRows[0], initialRows[0])
        XCTAssertEqual(toggledRows[4], initialRows[4])
    }

    func testVirtualLayoutEngineSectionHeaderHiddenKeepsCardGroupsWithoutHeaders() {
        let entries: [CmsRichListEntry] = [
            .init(id: "c1-hdr", row: ["id": .string("c1-hdr"), "cat": .string("cat-1")], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: false),
            .init(id: "c1-m1", row: ["id": .string("c1-m1"), "cat": .string("cat-1")], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: true),
            .init(id: "c2-hdr", row: ["id": .string("c2-hdr"), "cat": .string("cat-2")], slice: nil, showsGroupDivider: false, hidesOuterBottomSeparator: true),
        ]
        let built = CmsRichListVirtualLayoutEngine.build(
            entries: entries,
            sectionColumn: "cat",
            sectionHeaderHidden: true,
            effectiveSurface: "card",
            hasPagination: false,
            defaultRowHeight: 60
        )
        // Zero sectionHeader items emitted; 3 row items across 2 distinct rounded cards with an 18pt gap.
        XCTAssertEqual(built.engine.items.count, 3)
        XCTAssertEqual(built.engine.cardGroups.count, 2)
        XCTAssertEqual(built.engine.originsY, [0, 60, 138])
        XCTAssertEqual(built.engine.cardGroups[0].minY, 0)
        XCTAssertEqual(built.engine.cardGroups[0].maxY, 120)
        XCTAssertEqual(built.engine.cardGroups[1].minY, 138)
        XCTAssertEqual(built.engine.cardGroups[1].maxY, 198)
    }

    func testVirtualLayoutEngineSectionTitleAndFooterColumnsSeparateUntitledCards() {
        let entries: [CmsRichListEntry] = [
            .init(
                id: "r1",
                row: [
                    "id": .string("r1"),
                    "secId": .string("s_steps"),
                    "secTitle": .string("Steps"),
                    "secFooter": .string("Each step runs in order."),
                ],
                slice: nil,
                showsGroupDivider: false,
                hidesOuterBottomSeparator: true
            ),
            .init(
                id: "r2",
                row: [
                    "id": .string("r2"),
                    "secId": .string("s_action_1"),
                    "secTitle": .string(""),
                    "secFooter": .string("Runs immediately."),
                ],
                slice: nil,
                showsGroupDivider: false,
                hidesOuterBottomSeparator: true
            ),
            .init(
                id: "r3",
                row: [
                    "id": .string("r3"),
                    "secId": .string("s_action_2"),
                    "secTitle": .string(""),
                    "secFooter": .string(""),
                ],
                slice: nil,
                showsGroupDivider: false,
                hidesOuterBottomSeparator: true
            ),
        ]
        let built = CmsRichListVirtualLayoutEngine.build(
            entries: entries,
            sectionColumn: "secId",
            sectionTitleColumn: "secTitle",
            sectionFooterColumn: "secFooter",
            sectionHeaderHidden: false,
            effectiveSurface: "card",
            hasPagination: false,
            defaultRowHeight: 50
        )
        // Expected items: [header(Steps), row(r1), footer(Each step...), row(r2), footer(Runs...), row(r3)]
        XCTAssertEqual(built.engine.items.count, 6)
        XCTAssertEqual(built.engine.cardGroups.count, 3)
        XCTAssertEqual(built.engine.items[0].kind, .sectionHeader(title: "Steps", surface: "card"))
        XCTAssertEqual(built.engine.items[2].kind, .sectionFooter(text: "Each step runs in order."))
        XCTAssertNil(built.engine.items[2].cardGroupId)
        XCTAssertEqual(built.engine.items[4].kind, .sectionFooter(text: "Runs immediately."))
        XCTAssertEqual(built.engine.items[5].kind, .row(entryIndex: 2, id: "r3"))
    }

    func testSpecParsesShowSeparatorsRowPaddingAndReorder() {
        let props: [String: CmsJSON] = [
            "querySlug": .string("host:shell_more"),
            "surface": .string("plain"),
            "showSeparators": .bool(false),
            "rowPadding": .string("none"),
            "interactions": .object([
                "reorder": .object([
                    "enabledColumn": .string("editing"),
                    "action": .object([
                        "open": .object([
                            "host": .string("shell.more.reorder"),
                            "params": .object(["orderedKeys": .string("{orderedKeys}")]),
                        ]),
                    ]),
                ]),
            ]),
        ]
        let spec = CmsRichListSpec(props: props)
        XCTAssertFalse(spec.showSeparators)
        XCTAssertEqual(spec.rowPadding, "none")
        XCTAssertEqual(spec.interactions?.reorder?.enabledColumn, "editing")
        XCTAssertNotNil(spec.interactions?.reorder?.action)

        let defaultSpec = CmsRichListSpec(props: ["querySlug": .string("host:plain")])
        XCTAssertTrue(defaultSpec.showSeparators)
        XCTAssertEqual(defaultSpec.rowPadding, "default")
        XCTAssertNil(defaultSpec.interactions?.reorder)
    }

    func testSpecParsesGridFixedColumnsAndFillsRowHeight() {
        let spec = CmsRichListSpec(props: [
            "querySlug": .string("get_on_this_offers"),
            "surface": .string("cards"),
            "grid": .object([
                "columns": .number(3),
                "gap": .number(10),
                "rowGap": .number(12),
                "fillsRowHeight": .bool(true),
            ]),
        ])
        XCTAssertEqual(spec.grid?.columns, 3)
        XCTAssertEqual(spec.grid?.gap, 10)
        XCTAssertEqual(spec.grid?.rowGap, 12)
        XCTAssertEqual(spec.grid?.fillsRowHeight, true)

        let clamped = CmsRichListSpec(props: [
            "querySlug": .string("items"),
            "grid": .object(["columns": .number(99)]),
        ])
        XCTAssertEqual(clamped.grid?.columns, 6)
    }

    func testSpecParsesTemporaryLeadingIconAndLozengeDebounce() {
        let spec = CmsRichListSpec(props: [
            "querySlug": .string("host:agents_rows"),
            "row": .object([
                "leading": .object([
                    "iconColumn": .string("icon"),
                    "glyphColumn": .string("glyph"),
                    "temporaryIconColumn": .string("activeToolIcon"),
                    "temporaryKeyColumn": .string("activeToolKey"),
                    "temporaryColorColumn": .string("activeToolColor"),
                    "temporaryDurationMs": .number(5000),
                ]),
                "subtitle": .object([
                    "lozengeTextColumn": .string("lozengeText"),
                    "lozengeDetailColumn": .string("lozengeDetail"),
                    "lozengeDebounceMs": .number(750),
                ]),
            ]),
        ])
        XCTAssertEqual(spec.leading?.temporaryIconColumn, "activeToolIcon")
        XCTAssertEqual(spec.leading?.temporaryKeyColumn, "activeToolKey")
        XCTAssertEqual(spec.leading?.temporaryColorColumn, "activeToolColor")
        XCTAssertEqual(spec.leading?.temporaryDurationMs, 5000)
        XCTAssertEqual(spec.subtitle?.lozengeDebounceMs, 750)

        let defaults = CmsRichListSpec(props: [
            "querySlug": .string("host:agents_rows"),
            "row": .object([
                "leading": .object(["temporaryIconColumn": .string("activeToolIcon")]),
                "subtitle": .object(["lozengeTextColumn": .string("lozengeText")]),
            ]),
        ])
        XCTAssertEqual(defaults.leading?.temporaryDurationMs, 8000)
        XCTAssertEqual(defaults.subtitle?.lozengeDebounceMs, 0)
    }

    @MainActor
    func testLocalMultiSelectSpecAndBatchForEachRowExecution() async throws {
        let props: [String: CmsJSON] = [
            "querySlug": .string("records_list"),
            "rowKey": .string("record_id"),
            "scroll": .string("page"),
            "surface": .string("cards"),
            "grouping": .object(["rowKindColumn": .string("row_kind")]),
            "interactions": .object([
                "selection": .object([
                    "mode": .string("local"),
                    "selectLabel": .string("Select"),
                    "doneLabel": .string("Done"),
                    "longPressToSelect": .bool(true),
                    "selectableWhen": .array([
                        .object(["column": .string("can_delete_shift"), "equals": .bool(true)]),
                        .object(["column": .string("sample_editor"), "equals": .string("event")]),
                        .object(["column": .string("sample_editor"), "in": .array([.string("sample_edit_holiday")])]),
                    ]),
                ]),
                "batchActions": .array([
                    .object([
                        "id": .string("bulk_delete"),
                        "label": .string("Delete ({count})"),
                        "icon": .string("trash"),
                        "tone": .string("danger"),
                        "confirm": .string("Delete {count} selected {items}?"),
                        "confirmLabel": .string("Delete {count}"),
                        "progressLabel": .string("Deleting {done} of {total}…"),
                        "itemSingular": .string("entry"),
                        "itemPlural": .string("entries"),
                        "forEachRow": .array([
                            .object([
                                "when": .object(["column": .string("can_delete_shift"), "equals": .bool(true)]),
                                "run": .string("sample_delete_shift"),
                                "inputs": .object(["id": .string("{id}"), "job_id": .string("{job_id}")]),
                            ]),
                            .object([
                                "when": .object(["column": .string("sample_editor"), "equals": .string("event")]),
                                "run": .string("delete_event"),
                                "inputs": .object(["uuid": .string("{uuid}")]),
                            ]),
                            .object([
                                "when": .object(["column": .string("sample_editor"), "equals": .string("sample_edit_holiday")]),
                                "run": .string("sample_delete_leave"),
                                "inputs": .object(["leave_id": .string("{leave_id}")]),
                            ]),
                        ]),
                    ]),
                ]),
            ]),
        ]
        let spec = CmsRichListSpec(props: props)
        let sel = try XCTUnwrap(spec.interactions?.selection)
        XCTAssertTrue(sel.isLocal)
        XCTAssertEqual(sel.selectLabel, "Select")
        XCTAssertEqual(sel.doneLabel, "Done")
        XCTAssertTrue(sel.longPressToSelect)
        XCTAssertEqual(spec.interactions?.batchActions.count, 1)
        let batch = try XCTUnwrap(spec.interactions?.batchActions.first)
        XCTAssertEqual(batch.forEachRow.count, 3)

        // Format singular/plural & progress templates.
        XCTAssertEqual(
            CmsRichListBatchExecutor.formatText("Delete {count} selected {items}?", count: 1, singular: "entry", plural: "entries"),
            "Delete 1 selected entry?"
        )
        XCTAssertEqual(
            CmsRichListBatchExecutor.formatText("Delete {count} selected {items}?", count: 4, singular: "entry", plural: "entries"),
            "Delete 4 selected entries?"
        )
        XCTAssertEqual(
            CmsRichListBatchExecutor.formatText("Deleting {done} of {total}…", count: 3, done: 2, total: 3),
            "Deleting 2 of 3…"
        )

        // Selectability checks: folds & paydays excluded, shifts/events/holidays included.
        XCTAssertFalse(CmsRichListBatchExecutor.isRowSelectable(
            ["row_kind": .string("fold"), "can_delete_shift": .bool(true)],
            rowKindColumn: "row_kind", selectableColumn: nil, selectableWhen: sel.selectableWhen
        ))
        XCTAssertFalse(CmsRichListBatchExecutor.isRowSelectable(
            ["row_kind": .string("entry"), "sample_editor": .string("check_payday")],
            rowKindColumn: "row_kind", selectableColumn: nil, selectableWhen: sel.selectableWhen
        ))
        XCTAssertTrue(CmsRichListBatchExecutor.isRowSelectable(
            ["row_kind": .string("entry"), "can_delete_shift": .bool(true)],
            rowKindColumn: "row_kind", selectableColumn: nil, selectableWhen: sel.selectableWhen
        ))

        // Plan steps: 2 multi-day holiday cards with the same leave_id coalesce into 1 op,
        // and an offline-queued shift maps to .offlineDiscard.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("bulk-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let connectivity = CmsConnectivityMonitor(startMonitoring: false)
        connectivity.setTestingOverride(true)
        let client = CmsClient(config: CmsClientConfig(getToken: { "t" }, baseUrl: "https://example.invalid"))
        let runtime = CmsRuntime(cmsId: "cms_bulk_test", client: client, connectivity: connectivity, outboxDirectory: tempDir)
        let offlineSpec = CmsActionOfflineSpec(mode: "queue", creates: .init(entity: "shift", responseIdPath: "id"))
        let (queuedItem, _) = runtime.outbox.enqueue(slug: "add_shift", displayName: "Add shift", params: [:], spec: offlineSpec, invalidateQueries: ["records_list"])

        let selected: [(id: String, row: [String: CmsJSON])] = [
            ("shift-1", ["id": .number(10), "job_id": .number(1), "can_delete_shift": .bool(true)]),
            ("hol-day-1", ["sample_editor": .string("sample_edit_holiday"), "leave_id": .string("1/worked/99")]),
            ("hol-day-2", ["sample_editor": .string("sample_edit_holiday"), "leave_id": .string("1/worked/99")]),
            ("evt-1", ["sample_editor": .string("event"), "uuid": .string("evt-uuid-1")]),
            ("offline-1", ["_offline_pending": .bool(true), "_offline_queue_id": .string(queuedItem.id.uuidString), "can_delete_shift": .bool(true)]),
        ]

        let steps = CmsRichListBatchExecutor.planSteps(entries: selected, rules: batch.forEachRow)
        XCTAssertEqual(steps.count, 4) // offline discard first + 2 holiday cards deduplicated into 1!
        XCTAssertEqual(steps[0].target, .offlineDiscard(queuedItem.id))
        XCTAssertEqual(steps[2].rowIds, ["hol-day-1", "hol-day-2"])

        // Execute sequentially: verify maxConcurrent == 1, offline item discarded, and partial failure keeps failed row.
        var active = 0
        var maxConcurrent = 0
        var executedSlugs: [String] = []
        runtime.mutationExecutor = { slug, _ in
            active += 1
            maxConcurrent = max(maxConcurrent, active)
            executedSlugs.append(slug)
            try await Task.sleep(nanoseconds: 15_000_000)
            active -= 1
            if slug == "delete_event" {
                throw CmsClientError.http(422, "{\"error\":\"Event changed\"}")
            }
            return CmsClient.MutationRunResult(affectedRows: 1, result: .object(["ok": .bool(true)]))
        }

        var progressMarks: [(Int, Int)] = []
        let result = await CmsRichListBatchExecutor.execute(
            entries: selected,
            rules: batch.forEachRow,
            querySlug: "records_list",
            runtime: runtime
        ) { done, total in
            progressMarks.append((done, total))
        }

        XCTAssertEqual(maxConcurrent, 1)
        XCTAssertEqual(executedSlugs, ["sample_delete_shift", "sample_delete_leave", "delete_event"])
        XCTAssertEqual(progressMarks.map(\.0), [1, 2, 3, 4])
        XCTAssertEqual(result.totalOps, 4)
        XCTAssertEqual(result.succeededOps, 3)
        XCTAssertFalse(result.allSucceeded)
        XCTAssertEqual(result.succeededRowIds, ["shift-1", "hol-day-1", "hol-day-2", "offline-1"])
        XCTAssertEqual(result.failedRowIds, ["evt-1"])
        XCTAssertEqual(result.firstError, "Event changed")
        XCTAssertTrue(runtime.outbox.items.isEmpty)
    }

    func testFoldPresentationIsOptIn() throws {
        let legacy = try XCTUnwrap(CmsRichListSpec.Fold(.object([:])))
        XCTAssertEqual(legacy.style, "compact")
        XCTAssertEqual(legacy.chevronPlacement, "leading")
        XCTAssertNil(legacy.detailColumn)
        let section = try XCTUnwrap(CmsRichListSpec.Fold(.object([
            "style": .string("section"), "chevronPlacement": .string("trailing"),
            "detailColumn": .string("period")
        ])))
        XCTAssertEqual(section.style, "section")
        XCTAssertEqual(section.chevronPlacement, "trailing")
        XCTAssertEqual(section.detailColumn, "period")
        let pair = section.headerText(" Gallery  East ", detail: " East ")
        XCTAssertEqual(pair.label, "Gallery")
        XCTAssertEqual(pair.detail, "East")
        XCTAssertEqual(section.headerText("Gallery East", detail: "East").label, "Gallery East")
        XCTAssertEqual(section.headerText("Gallery  East", detail: nil).label, "Gallery  East")
        XCTAssertNil(section.headerText(" East ", detail: "East").detail)
        XCTAssertNil(section.headerText("Gallery", detail: " ").detail)
    }

    func testOversizedPinBecomesInlineAndLeavesAnInteractiveViewport() {
        XCTAssertTrue(CmsPinnedGeometry.canKeep(288, viewport: 720))
        XCTAssertTrue(CmsPinnedGeometry.canKeep(374, viewport: 720))
        XCTAssertFalse(CmsPinnedGeometry.canKeep(375, viewport: 720))
        XCTAssertFalse(CmsPinnedGeometry.canKeep(420, viewport: 740))
        #if os(iOS)
        for grid in [CGFloat(0), 160, 344] {
            let line = CmsReportViewport.retainedHeight(total: 279 + grid, grid: grid)
            XCTAssertEqual(line, 279)
            XCTAssertTrue(CmsPinnedGeometry.canKeep(line, viewport: 658))
        }
        #endif
        XCTAssertTrue(CmsPinnedGeometry.canKeep(295, viewport: 679))
        XCTAssertFalse(CmsPinnedGeometry.canKeep(516, viewport: 678))
        XCTAssertFalse(CmsPinnedGeometry.canKeep(614, viewport: 812))
        XCTAssertFalse(CmsPinnedGeometry.canKeep(120, viewport: 320))
        XCTAssertTrue(CmsPinnedGeometry.canKeep(42, viewport: 320))
        XCTAssertTrue(CmsPinnedGeometry.canKeep(nil, viewport: 320))
    }

    func testDisclosureWaitsForRoomBeforeRevealingLabelsAndReversesOnClose() {
        let band = CGRect(x: 0, y: 410, width: 320, height: 180)
        let first = CGRect(x: 0, y: 410, width: 320, height: 45)
        let last = CGRect(x: 0, y: 490, width: 320, height: 100)
        let travel = CmsRichListMotion.travel
        XCTAssertEqual(CmsRichListMotion.fadeDelay(first, band: band, opening: true), travel / 4)
        XCTAssertEqual(CmsRichListMotion.fadeDelay(last, band: band, opening: true), travel)
        XCTAssertEqual(CmsRichListMotion.fadeDelay(last, band: band, opening: false), 0)
        XCTAssertEqual(CmsRichListMotion.fadeDelay(first, band: band, opening: false), travel * 0.75)
        XCTAssertEqual(travel + CmsRichListMotion.fade, 1)
    }

    func testMotionRequiresFreshUserActionSurvivingIdentityAndStructureChange() {
        let motion = CmsRichListMotion()
        func change(_ id: String, reduced: Bool = false, changed: Bool = true) -> Bool {
            motion.consume(changed: changed, reduced: reduced) { $0 == id }
        }
        XCTAssertFalse(change("floor"))
        motion.arm("floor")
        XCTAssertFalse(change("floor", changed: false))
        XCTAssertTrue(change("floor"))
        XCTAssertFalse(change("floor"))
        motion.arm("floor")
        XCTAssertFalse(change("floor", reduced: true))
        XCTAssertFalse(change("floor"))
        motion.arm("floor")
        XCTAssertFalse(change("gallery"))
        motion.arm("floor", now: ProcessInfo.processInfo.systemUptime - 2)
        XCTAssertFalse(change("floor"))
    }

    @MainActor
    func testInvokeCardHostActionResolvesTypedParamsAndTemplates() {
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        var capturedName: String?
        var capturedParams: [String: CmsJSON]?
        runtime.onHostAction = { name, params in
            capturedName = name
            capturedParams = params
        }

        let row: [String: CmsJSON] = ["id": .string("chat_42"), "verb": .string("open")]
        runtime.invokeCardHostAction(
            "home.recentSessionAction",
            params: [
                "id": .string("{id}"),
                "verb": .string("{verb}"),
                "count": .number(5),
            ],
            row: row
        )

        XCTAssertEqual(capturedName, "home.recentSessionAction")
        XCTAssertEqual(capturedParams?.string("id"), "chat_42")
        XCTAssertEqual(capturedParams?.string("verb"), "open")
        XCTAssertEqual(capturedParams?.double("count"), 5)
    }

    func testRecycledMeasurementsAreDiscardedWhenTextSizeChanges() {
        let entries: [CmsRichListEntry] = (0..<38).map { i in
            .init(id: "card\(i)", row: [:], slice: nil, showsGroupDivider: false,
                  hidesOuterBottomSeparator: i == 37)
        }
        var engine = CmsRichListVirtualLayoutEngine.build(
            entries: entries, sectionColumn: nil, effectiveSurface: "card",
            hasPagination: false, defaultRowHeight: 50
        ).engine
        for i in 22..<38 { engine.updateHeight(at: i, to: 110) }
        XCTAssertEqual(engine.totalHeight, 2_860)
        engine.invalidateMeasurements()
        engine.updateHeight(at: 0, to: 70)
        engine.seedUnmeasuredRowHeights(with: 70)
        XCTAssertFalse(engine.measured[37])
        XCTAssertEqual(engine.totalHeight, 2_660)
        engine.updateHeight(at: 37, to: 90)
        XCTAssertEqual(engine.cardGroups[0].maxY, 2_680)
        XCTAssertEqual(engine.visibleIndexRange(minY: 2_670, maxY: 2_680), 37..<38)
    }

    /// A row asked for goes to the top, or no further than it takes to see it.
    @MainActor
    func testARowIsBroughtIntoSight() {
        func to(_ row: ClosedRange<CGFloat>, from now: CGFloat, isBroughtIntoSight: Bool = true, isFromTop: Bool = false) -> CGFloat? {
            CmsRuntime.ScrollToRowRequest(rowId: "a", token: "a", isBroughtIntoSight: isBroughtIntoSight, isFromTop: isFromTop).offset(for: row, now: now, height: 500, of: 2000, top: 10, foot: 40)
        }
        XCTAssertNil(to(100...150, from: 0), "it is in sight")
        XCTAssertNil(to(410...460, from: 0), "just")
        XCTAssertEqual(to(430...480, from: 0), 32, "under the foot")
        XCTAssertEqual(to(300...350, from: 400), 278, "over the top")
        XCTAssertEqual(to(0...50, from: 400), -10, "no further than the page goes")
        XCTAssertEqual(to(1950...2000, from: 0), 1540)
        XCTAssertEqual(to(600...1400, from: 0), 578, "one taller than the screen, from its top")
        XCTAssertEqual(to(100...150, from: 0, isBroughtIntoSight: false), 78, "at the top, wherever it was")
        // Of a page whose rows are other ones now.
        XCTAssertEqual(to(0...40, from: 700, isFromTop: true), -10, "its top, wherever the last ones had been left")
        XCTAssertNil(to(0...40, from: -10, isFromTop: true), "where it is already")
        XCTAssertEqual(to(900...950, from: 1200, isFromTop: true), to(900...950, from: -10), "and no further down than from there")
    }
}
