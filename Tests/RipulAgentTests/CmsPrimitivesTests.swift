import SwiftUI
import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulRepoNavigator

/// Primitives against the table every renderer shares:
/// `chrome-extension/packages/shared-types/src/cmsPrimitives.cases.json` (the web runs it in cmsPrimitives.test.ts).
final class CmsPrimitivesTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsPrimitives.cases.json", from: #filePath)
    }

    private func json(_ any: Any?) -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(CmsJSON.self, from: data)
    }

    func testSharedTable() throws {
        let cases = try Self.table.get()["cases"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = c["name"] as! String
            let given = (c["rows"] as? [String: Any]) ?? [:]
            let rows: (String) -> CmsPrimitiveRows = { slug in
                switch given[slug] {
                case let s as String where s == "error": return .error
                case let list as [Any]: return .ready(list.compactMap { self.json($0)?.objectValue })
                default: return .loading
                }
            }
            let caps = c["capabilities"] as? [String]
            let got = CmsPrimitives.resolve(json(c["tree"]), row: json(c["row"])?.objectValue, rows: rows,
                                            supports: caps.map { list in { list.contains($0) } }, width: (c["width"] as? NSNumber)?.doubleValue)
            if let expect = c["expect"] as? [String: Any] {
                guard let root = got.root else { XCTFail("\(name): nothing resolved"); continue }
                XCTAssertEqual(NSDictionary(dictionary: root.caseJSON), NSDictionary(dictionary: expect), name)
            } else {
                XCTAssertNil(got.root, name)
            }
        }
    }

    /// The web's test has the same tree.
    func testAMenuBehindAnEntry() {
        let tree = json([
            "kind": "text", "text": "{name}",
            "contextMenu": [
                ["label": "Rename…", "action": ["open": ["host": "sites.rename"]]],
                ["label": "Move to Folder", "sf": "folder",
                 "menu": ["fromColumn": "places", "sfColumn": "sf", "checkedColumn": "here", "action": ["open": ["host": "sites.move", "params": ["to": "{id}"]]]]],
                ["label": "More", "menu": [["label": "Copy", "action": ["open": ["host": "sites.copy"]]], ["label": "Deeper", "menu": [["label": "No", "action": ["close": true]]]]]],
                ["label": "Nothing here", "menu": ["fromColumn": "none", "action": ["open": ["host": "x"]]]],
            ],
        ])
        let row = json(["id": "s1", "name": "WAC", "places": [["id": "f1", "label": "Customers", "sf": "folder", "here": true], ["id": "f2", "label": "Tests"]]])?.objectValue
        let menu = CmsPrimitives.resolve(tree, row: row).root?.contextMenu ?? []
        XCTAssertEqual(menu.map(\.label), ["Rename…", "Move to Folder", "More"])
        XCTAssertNil(menu.first?.items)
        XCTAssertNil(menu[1].action)
        XCTAssertEqual(menu[1].items?.map(\.label), ["Customers", "Tests"])
        XCTAssertEqual(menu[1].items?.map(\.checked), [true, false])
        XCTAssertEqual(menu[1].items?.map { $0.row?.string("id") }, ["f1", "f2"])
        XCTAssertEqual(menu[1].items?.first?.row?.string("name"), "WAC", "with the card's own row under it")
        XCTAssertEqual(menu[2].items?.map(\.label), ["Copy"], "one level deep")
    }

    func testWhatADropRefuses() {
        func root(_ drop: [String: Any], _ row: [String: Any]) -> CmsPrimitive? {
            CmsPrimitives.resolve(json(["kind": "text", "text": "{name}", "drop": drop]), row: json(row)?.objectValue).root
        }
        let action = ["open": ["host": "sites.drop"]]
        let folder = root(["action": action, "refuseColumn": "has", "springLoad": true], ["name": "Customers", "has": ["site:1", "", "folder:9"]])
        XCTAssertEqual(folder?.dropRefuses, ["site:1", "folder:9"])
        XCTAssertEqual(folder?.springLoads, true)
        let plain = root(["action": action], ["name": "Customers"])
        XCTAssertNotNil(plain?.drop)
        XCTAssertNil(plain?.dropRefuses)
        XCTAssertEqual(plain?.springLoads, false)
        XCTAssertEqual(plain?.dropsBetween, false)
        XCTAssertEqual(root(["action": action, "between": true], ["name": "Customers"])?.dropsBetween, true)
    }

    /// The web's test has the same tree.
    func testTheWidthsATreeIsDrawnAgainAt() {
        let tree = json(["kind": "row", "sizeBelow": ["420": ["gap": "sm"]], "when": ["rows": "alerts"], "children": [
            ["kind": "text", "text": "Payday", "sizeBelow": ["380": ["style": "footnote"], "wide": ["style": "title"], "90": ["style": "title"], "0420": ["style": "title"]]],
            ["kind": "repeat", "rows": "r", "child": ["kind": "text", "text": "{name}", "sizeBelow": ["600": ["style": "body"]]]],
        ]])
        XCTAssertEqual(CmsPrimitives.reads(tree).widths, [380, 420, 600])
        XCTAssertEqual(CmsPrimitives.reads(tree).queries, ["alerts", "r"])
        XCTAssertEqual(CmsPrimitives.reads(json(["kind": "text", "text": "Plain"])).widths, [])
    }

    /// Words that take only their letters' room begin at their capitals and end where the last of them stand, one line or several.
    func testABoxThatIsOnlyItsLetters() {
        let one = CmsLettersOnly.box(first: 23, last: 23, capitals: 0.708), two = CmsLettersOnly.box(first: 10, last: 24, capitals: 0.7)
        XCTAssertEqual(one.top, 6.716, accuracy: 0.001)
        XCTAssertEqual(one.height, 16.284, accuracy: 0.001)
        XCTAssertEqual(two.top, 3, accuracy: 0.001)
        XCTAssertEqual(two.height, 21, accuracy: 0.001)
    }

    /// A list written as the lines of one text, as far apart as lines of their own would stand.
    func testATextMayHaveRoomBetweenItsLines() {
        func gap(_ said: String?) -> Double? {
            var text: [String: CmsJSON] = ["kind": .string("text"), "text": .string("One\nTwo")]
            if let said { text["gap"] = .string(said) }
            return CmsPrimitives.resolve(.object(text)).root?.gap
        }
        XCTAssertEqual(gap("xs"), 4)
        for none in ["none", nil, "wide"] { XCTAssertNil(gap(none)) }
    }

    /// A card's whole row (it has a least height) is as far from every edge once its parts are one under another. Any other row is as it was.
    func testACardsRowHasTheSameRoomOnEverySideOnceStacked() {
        func room(_ more: [String: CmsJSON]) -> EdgeInsets? {
            CmsPrimitives.resolve(.object(["kind": .string("row"), "stackAtLargeText": .bool(true), "children": .array([.object(["kind": .string("text"), "text": .string("8h")])])]
                .merging(more) { $1 })).root?.roomWhenStacked
        }
        let sides = CmsJSON.object(["leading": .string("xs"), "trailing": .string("md"), "y": .string("xxs")])
        XCTAssertEqual(room(["minHeight": .number(66), "padding": sides]), EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 0))
        XCTAssertEqual(room(["padding": sides]), EdgeInsets())
        XCTAssertEqual(room(["minHeight": .number(66)]), EdgeInsets())
    }

    func testCutsPastTheDepthLimit() {
        var tree: CmsJSON = .object(["kind": .string("text"), "text": .string("deep")])
        for _ in 0..<(CmsPrimitives.maxDepth + 2) { tree = .object(["kind": .string("stack"), "children": .array([tree])]) }
        XCTAssertEqual(CmsPrimitives.resolve(tree).cut, 1)
    }

    func testCutsPastTheNodeLimit() {
        let rows = (0..<50).map { ["id": CmsJSON.number(Double($0))] }
        let tree = CmsJSON.object(["kind": .string("stack"), "children": .array((1...5).map { n in
            .object(["kind": .string("repeat"), "rows": .string("r"), "max": .number(50),
                     "child": .object(["kind": .string("text"), "text": .string("\(n):{id}")])])
        })])
        let got = CmsPrimitives.resolve(tree, rows: { _ in .ready(rows) })
        XCTAssertEqual(got.root?.children?.count, 199)
        XCTAssertEqual(got.cut, 51)
    }

    func testCapabilitiesNameEveryKind() {
        XCTAssertEqual(CmsPrimitives.capabilities.first, "layout@1")
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.repeat"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.sparkline"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.meter"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.spinner"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.toggle"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.hostSlot"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.markdown"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.code"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.diff"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.searchField"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.disclosure"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.segmented"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.timer"))
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.ring"))
        XCTAssertEqual(CmsPrimitives.capabilities.count, 32)
        for kind in CmsPrimitives.kinds { XCTAssertTrue(CmsPrimitives.capabilities.contains("node." + kind)) }
        // What a node can do besides being drawn: said to the server with the kinds, once each.
        for feature in ["node.hold@1", "node.choice@1", "node.image.transparent@1", "node.timer.amount@1"] {
            XCTAssertTrue(CmsPrimitives.featureCapabilities.contains(feature))
            XCTAssertTrue(CmsBlockRegistry.capabilities.contains(feature))
        }
        XCTAssertEqual(Set(CmsBlockRegistry.capabilities).count, CmsBlockRegistry.capabilities.count)
    }

    /// The web's flex row: content-sized children are laid out before spacers
    /// and `fill` children, so text keeps one line while a spacer has room.
    @MainActor
    func testRowGivesContentItsWidthBeforeSpacers() {
        let tree = json([
            "kind": "row", "children": [
                ["kind": "text", "text": "£32.00"],
                ["kind": "spacer"],
                ["kind": "text", "text": "40 in stock", "width": "fill"],
                ["kind": "badge", "text": "New"],
            ],
        ])
        let kids = CmsPrimitives.resolve(tree).root?.children ?? []
        XCTAssertEqual(kids.map(CmsPrimitiveView.rowPriority), [1, 0, 0, 1])
    }

    #if os(macOS)
    /// A name in a box beside a short word: each as wide as it wants to be where there is room for both, and no wider than
    /// there is room for where there isn't.
    @MainActor
    func testNothingInARowIsCutWithRoomToSpare() throws {
        func drawn(_ children: [Any], in width: CGFloat) throws -> CGSize {
            let node = try XCTUnwrap(CmsPrimitives.resolve(json(["kind": "row", "gap": "xs", "children": children])).root)
            return NSHostingController(rootView: CmsPrimitiveView(node: node, theme: CmsPortalTheme(config: nil)) { _, _ in }).sizeThatFits(in: CGSize(width: width, height: 200))
        }
        let word: [String: Any] = ["kind": "text", "text": "From", "style": "footnote", "lines": 1]
        let chip: [String: Any] = ["kind": "row", "gap": "xs", "padding": ["x": "sm"], "children": [["kind": "shape", "fill": "primary", "width": 16, "height": 16], ["kind": "text", "text": "ink", "style": "subheadline", "lines": 1]]]
        let wide = try drawn([word, chip], in: 1_000), alone = try drawn([chip], in: 1_000)
        XCTAssertGreaterThan(alone.width, wide.width / 2, "the chip wants more than half of it")
        XCTAssertEqual(try drawn([word, chip], in: wide.width).width, wide.width, accuracy: 0.5)
        XCTAssertLessThanOrEqual(try drawn([word, chip], in: wide.width - 10).width, wide.width - 10 + 0.5)
        XCTAssertLessThanOrEqual(try drawn([word, chip, ["kind": "stack", "children": [["kind": "text", "text": "A much longer line than there is any room for here"]]]], in: 160).width, 160.5)
    }

    /// A heading that wraps over a list with one line that wraps: offered the height it asked for, a column is still that tall. A
    /// stack shared it out, and cut the line. A spacer in one takes what is left, as before.
    @MainActor
    func testNothingInAColumnIsCutWithRoomToSpare() throws {
        func drawn(_ children: [Any], in size: CGSize) throws -> CGSize {
            let node = try XCTUnwrap(CmsPrimitives.resolve(json(["kind": "stack", "gap": "xs", "children": children])).root)
            return NSHostingController(rootView: CmsPrimitiveView(node: node, theme: CmsPortalTheme(config: nil)) { _, _ in }).sizeThatFits(in: size)
        }
        func line(_ words: String) -> [String: Any] {
            ["kind": "row", "gap": "sm", "align": "center", "children": [["kind": "shape", "fill": "primary", "width": 16, "height": 16], ["kind": "text", "text": words, "style": "subheadline", "width": "fill"]]]
        }
        let heading: [String: Any] = ["kind": "text", "text": "Never miss overtime or holiday pay again", "style": "title2", "weight": "bold"]
        let list: [String: Any] = ["kind": "stack", "gap": "sm", "padding": ["top": "sm"], "children": [
            line("Every report you need, as a spreadsheet or a PDF you can send"), line("Unlimited jobs and roles"), line("Payslip estimates as you go")]]
        for width in stride(from: CGFloat(240), through: 340, by: 10) {
            let wanted = try drawn([heading, list], in: CGSize(width: width, height: 5_000)).height
            XCTAssertEqual(try drawn([heading, list], in: CGSize(width: width, height: wanted)).height, wanted, accuracy: 0.5, "\(width) wide")
        }
        XCTAssertEqual(try drawn([heading, ["kind": "spacer"], list], in: CGSize(width: 300, height: 600)).height, 600, accuracy: 0.5, "a spacer takes the rest")
        XCTAssertLessThan(try drawn([heading, list], in: CGSize(width: 300, height: 60)).height, try drawn([heading, list], in: CGSize(width: 300, height: 5_000)).height, "too little is still shared out")
    }

    /// The line round a shape shows, as it does on the web: a white one on a white card has nothing else.
    @MainActor
    func testAShapesLineIsNotUnderIt() throws {
        let node = try XCTUnwrap(CmsPrimitives.resolve(json(["kind": "shape", "fill": "{fill}", "border": "{line}", "borderWidth": 4, "width": 40, "height": 40]), row: ["fill": .string("#ffffff"), "line": .string("#000000")]).root)
        let picture = try XCTUnwrap(ImageRenderer(content: CmsPrimitiveView(node: node, theme: CmsPortalTheme(config: nil)) { _, _ in }).cgImage)
        let bitmap = NSBitmapImageRep(cgImage: picture)
        let edge = try XCTUnwrap(bitmap.colorAt(x: 1, y: picture.height / 2)?.usingColorSpace(.sRGB)), middle = try XCTUnwrap(bitmap.colorAt(x: picture.width / 2, y: picture.height / 2)?.usingColorSpace(.sRGB))
        for (drawn, red) in [(edge, 0.0), (middle, 1.0)] {
            XCTAssertEqual(drawn.redComponent, red, accuracy: 0.02)
            XCTAssertEqual(drawn.alphaComponent, 1, accuracy: 0.02)
        }
    }
    #endif

    func testQuerySlugsIncludeFallbacks() {
        let tree = json([
            "kind": "stack", "children": [
                ["kind": "repeat", "rows": "offers", "child": ["kind": "text", "text": "{name}"]],
                ["kind": "gauge", "fallback": ["kind": "text", "text": "x", "when": ["rows": "gone"]]],
            ],
        ])
        XCTAssertEqual(CmsPrimitives.querySlugs(tree).sorted(), ["gone", "offers"])
    }

    func testSparklineMeterDynamicTintsAndRepeatDividers() {
        let tree = json([
            "kind": "stack",
            "gap": "md",
            "children": [
                ["kind": "sparkline", "values": "cpuHistory", "min": 0, "max": 100, "color": "{tint}", "height": 36],
                ["kind": "meter", "valueColumn": "usedPct", "max": 100, "color": "{meterColor}", "height": 6],
                [
                    "kind": "repeat",
                    "rows": "host:items",
                    "key": "id",
                    "divider": true,
                    "dividerInset": 60,
                    "child": [
                        "kind": "row",
                        "gap": "md",
                        "children": [
                            ["kind": "icon", "sf": "{icon}", "material": "{material}", "color": "{tint}", "background": "{tint}", "backgroundOpacity": 0.12, "radius": "md", "width": 34, "height": 34],
                            ["kind": "text", "text": "{title}", "style": "headline", "lines": 2, "reserveLines": true, "monospacedDigits": true],
                        ],
                    ],
                ],
            ],
        ])
        let row = json(["cpuHistory": [10, 45, 80], "tint": "indigo", "usedPct": 72, "meterColor": "warning"])?.objectValue
        let list = [
            json(["id": "a", "icon": "sparkles", "material": "auto_awesome", "tint": "purple", "title": "One"])!.objectValue!,
            json(["id": "b", "icon": "desktopcomputer", "material": "computer", "tint": "blue", "title": "Two"])!.objectValue!,
        ]
        let got = CmsPrimitives.resolve(tree, row: row, rows: { _ in .ready(list) })
        let kids = got.root?.children ?? []
        XCTAssertEqual(kids.count, 5)
        XCTAssertEqual(kids[0].kind, "sparkline")
        XCTAssertEqual(kids[0].color, .tint("indigo"))
        XCTAssertEqual(kids[0].points?.count, 3)
        XCTAssertEqual(kids[1].kind, "meter")
        XCTAssertEqual(kids[1].color, .role(.warning))
        XCTAssertEqual(kids[1].meterFraction ?? 0, 0.72, accuracy: 0.001)
        XCTAssertEqual(kids[2].key, "root.2[a]")
        XCTAssertEqual(kids[3].kind, "divider")
        XCTAssertEqual(kids[3].insetLeading, 60)
        XCTAssertEqual(kids[4].key, "root.2[b]")
    }

    func testDisabledConditionAndSpinner() {
        let tree = json([
            "kind": "row",
            "gap": "sm",
            "disabled": ["column": "busy", "equals": "true"],
            "tap": ["open": ["host": "machine.restart"]],
            "children": [
                ["kind": "spinner", "size": "small", "color": "mutedText"],
                ["kind": "text", "text": "Restarting…"],
            ],
        ])
        let busyRow = json(["busy": "true"])?.objectValue
        let busy = CmsPrimitives.resolve(tree, row: busyRow)
        XCTAssertEqual(busy.root?.disabled, true)
        XCTAssertEqual(busy.root?.children?.first?.kind, "spinner")
        XCTAssertEqual(busy.root?.children?.first?.spinnerSize, "small")
        XCTAssertEqual(busy.root?.children?.first?.color, .role(.mutedText))

        let idleRow = json(["busy": "false"])?.objectValue
        let idle = CmsPrimitives.resolve(tree, row: idleRow)
        XCTAssertEqual(idle.root?.disabled, false)
    }

    func testRepeatFromColumnIteratesNestedRowArray() {
        let tree = json([
            "kind": "stack",
            "gap": "sm",
            "children": [
                [
                    "kind": "repeat",
                    "fromColumn": "choices",
                    "key": "id",
                    "child": ["kind": "text", "text": "{label}"],
                ],
            ],
        ])
        let row = json([
            "choices": [
                ["id": "a", "label": "Keep live"],
                ["id": "b", "label": "Freeze snapshot"],
            ],
        ])?.objectValue
        let res = CmsPrimitives.resolve(tree, row: row)
        XCTAssertEqual(res.root?.children?.compactMap(\.text), ["Keep live", "Freeze snapshot"])
        XCTAssertEqual(CmsPrimitives.querySlugs(tree), [])
    }

    func testHostSlotAspectContextMenuAndDropTarget() {
        let tree = json([
            "kind": "grid",
            "minWidthColumn": "cardMinWidth",
            "gap": "md",
            "children": [
                [
                    "kind": "stack",
                    "gap": "xs",
                    "contextMenu": [
                        ["label": "Open {name}", "sf": "arrow.up.forward.square", "action": ["open": ["host": "projects.open", "params": ["id": "{id}"]]]],
                        ["label": "Change Picture…", "sf": "photo", "whenColumn": "canEdit", "action": ["open": ["host": "projects.picture", "params": ["id": "{id}"]]]],
                    ],
                    "drop": [
                        "when": ["column": "canEdit", "equals": "true"],
                        "action": ["open": ["host": "projects.dropChat", "params": ["id": "{id}"]]],
                    ],
                    "children": [
                        [
                            "kind": "overlay",
                            "aspectColumn": "pictureAspect",
                            "radius": "md",
                            "children": [
                                [
                                    "kind": "hostSlot",
                                    "slotKey": "project.picture",
                                    "params": ["artefactId": "{artefactId}", "large": true],
                                    "fallback": ["kind": "icon", "sf": "{icon}", "material": "work", "size": 28, "color": "primary"],
                                ],
                            ],
                        ],
                        ["kind": "stack", "heightColumn": "bannerHeight", "children": [["kind": "text", "text": "{name}"]]],
                    ],
                ],
            ],
        ])
        let row = json([
            "id": "proj_1",
            "name": "Ripul",
            "cardMinWidth": "220",
            "pictureAspect": "1.6",
            "bannerHeight": 220,
            "artefactId": "art_1",
            "icon": "briefcase",
            "canEdit": "true",
        ])?.objectValue

        let resolved = CmsPrimitives.resolve(tree, row: row)
        XCTAssertEqual(resolved.root?.kind, "grid")
        XCTAssertEqual(resolved.root?.minWidth, 220)
        let tile = resolved.root?.children?.first
        XCTAssertEqual(tile?.contextMenu?.map(\.label), ["Open Ripul", "Change Picture…"])
        XCTAssertNotNil(tile?.drop)
        let media = tile?.children?.first
        XCTAssertEqual(media?.aspect ?? 0, 1.6, accuracy: 0.0001)
        let slot = media?.children?.first
        XCTAssertEqual(slot?.kind, "hostSlot")
        XCTAssertEqual(slot?.slotKey, "project.picture")
        XCTAssertEqual(slot?.slotParams?["artefactId"]?.stringValue, "art_1")
        XCTAssertEqual(slot?.slotParams?["large"]?.stringValue, "true")
        XCTAssertEqual(slot?.resolvedFallback?.kind, "icon")
        XCTAssertEqual(slot?.resolvedFallback?.sf, "briefcase")
        XCTAssertEqual(tile?.children?.last?.height, .points(220))

        // Older binary without node.hostSlot resolves straight to the fallback icon
        let older = CmsPrimitives.resolve(tree, row: row, supports: { $0 != "node.hostSlot" })
        XCTAssertEqual(older.root?.children?.first?.children?.first?.children?.first?.kind, "icon")

        // Team member row hides edit contextMenu entry and drop target
        var memberRow = row ?? [:]
        memberRow["canEdit"] = .string("false")
        let member = CmsPrimitives.resolve(tree, row: memberRow)
        XCTAssertEqual(member.root?.children?.first?.contextMenu?.map(\.label), ["Open Ripul"])
        XCTAssertNil(member.root?.children?.first?.drop)
    }

    func testStaticAndDynamicSingleTapMenuAndSelectableText() {
        let tree = json([
            "kind": "stack",
            "gap": "sm",
            "children": [
                ["kind": "text", "text": "{brief}", "selectable": true],
                [
                    "kind": "row",
                    "menu": [
                        ["id": "sched", "label": "Schedules only", "checked": ["column": "placement", "equals": "schedules"], "action": ["open": ["host": "setPlacement", "params": ["placement": "schedules"]]]],
                        ["id": "stand", "label": "Standalone", "checked": ["column": "placement", "equals": "standalone"], "action": ["open": ["host": "setPlacement", "params": ["placement": "standalone"]]]],
                    ],
                    "children": [["kind": "text", "text": "{placementLabel}"]],
                ],
                [
                    "kind": "row",
                    "menu": [
                        "rows": "host:specialists",
                        "key": "id",
                        "labelColumn": "label",
                        "checkedColumn": "selected",
                        "action": ["open": ["host": "setSpecialist", "params": ["specialistId": "{id}", "scheduleId": "{scheduleId}"]]],
                    ],
                    "children": [["kind": "text", "text": "{specialistLabel}"]],
                ],
                [
                    "kind": "row",
                    "menu": [
                        "fromColumn": "cleanupOptions",
                        "key": "tag",
                        "labelColumn": "label",
                        "checkedColumn": "selected",
                        "action": ["open": ["host": "setCleanup", "params": ["tag": "{tag}"]]],
                    ],
                    "children": [["kind": "text", "text": "{cleanupLabel}"]],
                ],
            ],
        ])

        let row = json([
            "scheduleId": "sch_1",
            "brief": "Check deploys daily",
            "placement": "standalone",
            "placementLabel": "Standalone",
            "specialistLabel": "Release",
            "cleanupLabel": "Archive after 24h",
            "cleanupOptions": [
                ["tag": "keep:0", "label": "Keep all", "selected": "false"],
                ["tag": "archive:24", "label": "Archive after 24h", "selected": "true"],
            ],
        ])?.objectValue

        let specRows: [[String: CmsJSON]] = [
            json(["id": "", "label": "None", "selected": "false"])!.objectValue!,
            json(["id": "spc_1", "label": "Release", "selected": "true"])!.objectValue!,
        ]
        let resolved = CmsPrimitives.resolve(tree, row: row, rows: { slug in
            slug == "host:specialists" ? .ready(specRows) : .loading
        })

        let kids = resolved.root?.children ?? []
        XCTAssertEqual(kids.count, 4)
        XCTAssertEqual(kids[0].selectable, true)
        XCTAssertEqual(kids[1].menu?.map(\.id), ["sched", "stand"])
        XCTAssertEqual(kids[1].menu?.map(\.checked), [false, true])
        XCTAssertEqual(kids[2].menu?.map(\.label), ["None", "Release"])
        XCTAssertEqual(kids[2].menu?.map(\.checked), [false, true])
        XCTAssertEqual(kids[2].menu?.last?.row?["id"]?.stringValue, "spc_1")
        XCTAssertEqual(kids[2].menu?.last?.row?["scheduleId"]?.stringValue, "sch_1")
        XCTAssertEqual(kids[3].menu?.map(\.id), ["keep:0", "archive:24"])
        XCTAssertEqual(kids[3].menu?.map(\.checked), [false, true])
        XCTAssertEqual(CmsPrimitives.querySlugs(tree), ["host:specialists"])
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.menu@1"))
    }

    func testRowWrapAndSafeRasterDataImages() {
        let dataUri = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let tree = json([
            "kind": "stack",
            "children": [
                [
                    "kind": "row",
                    "wrap": true,
                    "gap": "sm",
                    "rowGap": "xs",
                    "children": [
                        ["kind": "badge", "text": "Control"],
                        ["kind": "badge", "text": "Float"],
                    ],
                ],
                ["kind": "image", "src": dataUri, "fit": "fit", "width": 58, "height": 118],
                ["kind": "image", "src": "thumbCol", "fit": "fill", "width": 58, "height": 118],
            ],
        ])
        let resolved = CmsPrimitives.resolve(tree, row: json(["thumbCol": dataUri])?.objectValue)
        let kids = resolved.root?.children ?? []
        XCTAssertEqual(kids.count, 3)
        XCTAssertTrue(kids[0].wrap)
        XCTAssertEqual(kids[0].gap, 8)
        XCTAssertEqual(kids[0].rowGap, 4)
        XCTAssertEqual(kids[1].src, dataUri)
        XCTAssertEqual(kids[2].src, dataUri)
        XCTAssertNotNil(CmsDataImageCache.image(forDataURL: dataUri))
        XCTAssertNil(CmsDataImageCache.image(forDataURL: "data:image/svg+xml;base64,PHN2Zz48L3N2Zz4="))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.rowWrap@1"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.dataImage@1"))
    }

    func testDragPayloadImageAlignAndAspectColumn() {
        let dataUri = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        let tree = json([
            "kind": "stack",
            "drag": "{dragPayload}",
            "drop": ["action": ["open": ["host": "artefacts.reorder", "params": ["draggedId": "{payload}", "targetId": "{id}"]]]],
            "children": [
                ["kind": "image", "src": "thumb", "fit": "fill", "align": "top", "aspectColumn": "cardAspect"],
            ],
        ])
        let resolved = CmsPrimitives.resolve(tree, row: json(["id": "art_1", "dragPayload": "art_1", "thumb": dataUri, "cardAspect": "0.68"])?.objectValue)
        XCTAssertEqual(resolved.root?.drag, "art_1")
        XCTAssertNotNil(resolved.root?.drop)
        XCTAssertEqual(resolved.root?.children?.first?.align, "top")
        XCTAssertEqual(resolved.root?.children?.first?.aspect ?? 0, 0.68, accuracy: 0.0001)

        let notDraggable = CmsPrimitives.resolve(tree, row: json(["id": "art_2", "dragPayload": "", "thumb": dataUri, "cardAspect": "1.6"])?.objectValue)
        XCTAssertNil(notDraggable.root?.drag)
        XCTAssertEqual(notDraggable.root?.children?.first?.aspect ?? 0, 1.6, accuracy: 0.0001)

        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.drag@1"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.imageAlign@1"))
    }

    func testTogglePrimitiveResolvesCheckedStatesAndNextChecked() {
        let tree = json([
            "kind": "row",
            "children": [
                [
                    "kind": "toggle",
                    "checked": ["column": "enabled", "equals": "true"],
                    "color": "primary",
                    "label": "Use {name}",
                    "tap": ["open": ["host": "memories.toggleCategory", "params": ["id": "{id}", "enabled": "{nextChecked}"]]],
                ],
                [
                    "kind": "toggle",
                    "checked": "{otherEnabled}",
                    "disabled": ["column": "busy", "equals": "true"],
                ],
            ],
        ])
        let onRow = json(["id": "cat_1", "name": "Core", "enabled": "true", "otherEnabled": "false", "busy": "true"])?.objectValue
        let on = CmsPrimitives.resolve(tree, row: onRow)
        let first = on.root?.children?.first
        let second = on.root?.children?.last
        XCTAssertEqual(first?.kind, "toggle")
        XCTAssertEqual(first?.checked, true)
        XCTAssertEqual(first?.label, "Use Core")
        XCTAssertEqual(first?.row?["nextChecked"]?.stringValue, "false")
        XCTAssertEqual(second?.checked, false)
        XCTAssertEqual(second?.disabled, true)

        let offRow = json(["id": "cat_1", "name": "Core", "enabled": "false", "otherEnabled": "true", "busy": "false"])?.objectValue
        let off = CmsPrimitives.resolve(tree, row: offRow)
        XCTAssertEqual(off.root?.children?.first?.checked, false)
        XCTAssertEqual(off.root?.children?.first?.row?["nextChecked"]?.stringValue, "true")
        XCTAssertEqual(off.root?.children?.last?.checked, true)
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.toggle"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.toggle@1"))
    }

    func testTextUnderlineIconRotateAndCollapsibleStackDisclosure() {
        let tree = json([
            "kind": "stack",
            "children": [
                [
                    "kind": "row",
                    "children": [
                        [
                            "kind": "text",
                            "text": "{title}",
                            "color": "primary",
                            "underline": ["column": "isLink", "equals": "true"],
                        ],
                        [
                            "kind": "text",
                            "text": "Always",
                            "underline": true,
                        ],
                        [
                            "kind": "icon",
                            "sf": "chevron.right",
                            "material": "chevron_right",
                            "rotate": [
                                "when": ["column": "expanded", "equals": "true"],
                                "degrees": 90,
                            ],
                        ],
                        [
                            "kind": "icon",
                            "sf": "arrow.up",
                            "material": "arrow_upward",
                            "rotate": "{angle}",
                        ],
                    ],
                ],
                [
                    "kind": "stack",
                    "expanded": ["column": "expanded", "equals": "true"],
                    "children": [
                        ["kind": "text", "text": "Child A"],
                        ["kind": "text", "text": "Child B"],
                    ],
                ],
            ],
        ])

        let collapsedRow = json(["title": "Mac mini", "isLink": "true", "expanded": "false", "angle": "180"])?.objectValue
        let collapsed = CmsPrimitives.resolve(tree, row: collapsedRow).root
        let collapsedHeader = collapsed?.children?.first?.children ?? []
        XCTAssertEqual(collapsedHeader[0].underline, true)
        XCTAssertEqual(collapsedHeader[1].underline, true)
        XCTAssertEqual(collapsedHeader[2].rotate, 0)
        XCTAssertEqual(collapsedHeader[3].rotate, 180)
        let collapsedBody = collapsed?.children?.last
        XCTAssertEqual(collapsedBody?.kind, "stack")
        XCTAssertEqual(collapsedBody?.expanded, false)
        XCTAssertEqual(collapsedBody?.children?.isEmpty, true)

        let expandedRow = json(["title": "Machine", "isLink": "false", "expanded": "true", "angle": "45"])?.objectValue
        let expanded = CmsPrimitives.resolve(tree, row: expandedRow).root
        let expandedHeader = expanded?.children?.first?.children ?? []
        XCTAssertEqual(expandedHeader[0].underline, false)
        XCTAssertEqual(expandedHeader[2].rotate, 90)
        XCTAssertEqual(expandedHeader[3].rotate, 45)
        let expandedBody = expanded?.children?.last
        XCTAssertEqual(expandedBody?.kind, "stack")
        XCTAssertEqual(expandedBody?.expanded, true)
        XCTAssertEqual(expandedBody?.children?.count, 2)
        XCTAssertEqual(expandedBody?.children?.first?.text, "Child A")

        let slugTree = json([
            "kind": "stack",
            "expanded": ["rows": "q_open"],
            "children": [
                ["kind": "text", "text": "Link", "underline": ["rows": "q_link"]],
                ["kind": "icon", "sf": "chevron.right", "material": "chevron_right", "rotate": ["when": ["rows": "q_rot"], "degrees": 90]],
            ],
        ])
        XCTAssertEqual(CmsPrimitives.querySlugs(slugTree).sorted(), ["q_link", "q_open", "q_rot"])
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.textUnderline@1"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.iconRotate@1"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.iconEffect@1"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.disclosure@1"))

        let effectTree = json([
            "kind": "row",
            "children": [
                ["kind": "icon", "sf": "gearshape.2", "material": "settings", "effect": "{eff}"],
                ["kind": "icon", "sf": "door.left.hand.open", "material": "meeting_room", "effect": "breathe"],
                ["kind": "icon", "sf": "checkmark.circle", "material": "check_circle", "effect": "none"],
            ],
        ])
        let effResolved = CmsPrimitives.resolve(effectTree, row: ["eff": .string("rotate")]).root
        XCTAssertEqual(effResolved?.children?[0].effect, "rotate")
        XCTAssertEqual(effResolved?.children?[1].effect, "breathe")
        XCTAssertNil(effResolved?.children?[2].effect)
    }

    func testMarkdownCodeDiffSearchFieldAndStrikethrough() {
        let tree = json([
            "kind": "stack",
            "children": [
                ["kind": "text", "text": "Done task", "strikethrough": ["column": "done", "equals": "true"]],
                ["kind": "badge", "text": "{status}", "sf": "{statusSf}", "material": "{statusMat}", "color": "success"],
                ["kind": "markdown", "column": "md", "collapsedHeight": 160, "copyable": true],
                ["kind": "code", "column": "src", "title": "Command", "language": "shell", "numbered": true, "firstLineColumn": "startLine", "commandBreakLinesColumn": "breaks", "commandPipeLinesColumn": "pipes"],
                ["kind": "diff", "oldColumn": "before", "newColumn": "after", "pathColumn": "file"],
                ["kind": "searchField", "placeholder": "Search {scope}", "valueColumn": "q", "onChange": ["open": ["host": "toolCalls.search", "params": ["query": "{value}"]]]],
            ],
        ])
        let row: [String: CmsJSON] = [
            "done": .string("true"),
            "status": .string("Completed"),
            "statusSf": .string("checkmark.circle"),
            "statusMat": .string("check_circle"),
            "md": .string("## Note\nKeep `{literal}` braces intact."),
            "src": .string("echo hi |\nwc -l"),
            "startLine": .number(10),
            "breaks": .array([.number(1)]),
            "pipes": .array([.number(1)]),
            "before": .string("let x = 1"),
            "after": .string("let x = 2"),
            "file": .string("App.swift"),
            "scope": .string("logs"),
            "q": .string("warn"),
        ]
        let root = CmsPrimitives.resolve(tree, row: row).root
        XCTAssertEqual(root?.children?.count, 6)
        XCTAssertEqual(root?.children?[0].strikethrough, true)
        XCTAssertEqual(root?.children?[1].sf, "checkmark.circle")
        XCTAssertEqual(root?.children?[1].material, "check_circle")
        XCTAssertEqual(root?.children?[2].kind, "markdown")
        XCTAssertEqual(root?.children?[2].text, "## Note\nKeep `{literal}` braces intact.")
        XCTAssertEqual(root?.children?[2].collapsedHeight, 160)
        XCTAssertEqual(root?.children?[2].copyable, true)
        XCTAssertEqual(root?.children?[3].kind, "code")
        XCTAssertEqual(root?.children?[3].title, "Command")
        XCTAssertEqual(root?.children?[3].language, "shell")
        XCTAssertEqual(root?.children?[3].numbered, true)
        XCTAssertEqual(root?.children?[3].firstLine, 10)
        XCTAssertEqual(root?.children?[3].commandBreakLines, [1])
        XCTAssertEqual(root?.children?[3].commandPipeLines, [1])
        XCTAssertEqual(root?.children?[4].kind, "diff")
        XCTAssertEqual(root?.children?[4].oldText, "let x = 1")
        XCTAssertEqual(root?.children?[4].newText, "let x = 2")
        XCTAssertEqual(root?.children?[4].filePath, "App.swift")
        XCTAssertEqual(root?.children?[5].kind, "searchField")
        XCTAssertEqual(root?.children?[5].placeholder, "Search logs")
        XCTAssertEqual(root?.children?[5].text, "warn")
        XCTAssertNotNil(root?.children?[5].onChange)
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.textStrikethrough@1"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("primitive.textRedacted@1"))
    }

    func testDisplayRedactedDisclosureAndSegmented() {
        let tree = json([
            "kind": "stack",
            "gap": "md",
            "children": [
                ["kind": "text", "text": "{amount}", "style": "display", "redacted": true, "label": "Hidden total"],
                [
                    "kind": "disclosure",
                    "title": "More details",
                    "openTitle": "Hide details",
                    "defaultOpen": false,
                    "children": [
                        ["kind": "text", "text": "Bonus: {bonus}", "style": "subheadline"],
                    ],
                ],
                [
                    "kind": "segmented",
                    "value": "{mode}",
                    "options": [
                        ["value": "auto", "label": "Auto", "action": ["run": "set_mode", "values": ["mode": "auto"]]],
                        ["value": "manual", "label": "Manual", "action": ["run": "set_mode", "values": ["mode": "manual"]]],
                    ],
                ],
            ],
        ])
        let row: [String: CmsJSON] = [
            "amount": .string("£2,122.75"),
            "bonus": .string("£50.00"),
            "mode": .string("auto"),
        ]
        let root = CmsPrimitives.resolve(tree, row: row).root
        XCTAssertEqual(root?.children?.count, 3)
        let hero = root?.children?[0]
        XCTAssertEqual(hero?.style, "display")
        XCTAssertEqual(hero?.redacted, true)
        XCTAssertEqual(hero?.text, "£2,122.75")
        let disc = root?.children?[1]
        XCTAssertEqual(disc?.kind, "disclosure")
        XCTAssertEqual(disc?.title, "More details")
        XCTAssertEqual(disc?.openTitle, "Hide details")
        XCTAssertEqual(disc?.children?.count, 1)
        XCTAssertEqual(disc?.children?.first?.text, "Bonus: £50.00")
        let seg = root?.children?[2]
        XCTAssertEqual(seg?.kind, "segmented")
        XCTAssertEqual(seg?.segmentedValue, "auto")
        XCTAssertEqual(seg?.segmentedOptions?.count, 2)
        XCTAssertEqual(seg?.segmentedOptions?[1].label, "Manual")
        XCTAssertNotNil(seg?.segmentedOptions?[1].action)
    }

    func testTransparentImageKeepsFallbackAndDoesNotChangeDefault() throws {
        for (placeholder, transparent) in [("transparent", true), ("surface", false), ("", false)] {
            let props = json(["kind":"image", "src":"https://museum.invalid/map.png", "placeholder":placeholder])
            let image = try XCTUnwrap(CmsPrimitives.resolve(props, row: nil, rows: { _ in .loading }).root)
            XCTAssertEqual(image.transparentPlaceholder, transparent)
        }
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("node.image.transparent@1"))
    }

    func testATimerReadsItsRow() throws {
        let tree = json(["kind": "timer", "startColumn": "from", "minusSecondsColumn": "off", "pausedAtColumn": "paused",
                         "rateColumn": "rate", "baseAmountColumn": "base", "currencySymbol": "£", "format": "amount",
                         "style": "largeTitle", "color": "primary", "align": "trailing"])
        let row = json(["from": "2026-12-22T09:00:00Z", "off": 1800, "rate": 20, "base": 1000])!.objectValue!
        let now = try XCTUnwrap(CmsElapsedTimer.time(.string("2026-12-22T11:00:00Z")))
        let node = try XCTUnwrap(CmsPrimitives.resolve(tree, row: row).root)
        XCTAssertEqual(node.kind, "timer")
        XCTAssertEqual(node.style, "largeTitle")
        XCTAssertEqual(node.align, "trailing")
        let face = try XCTUnwrap(node.timer).state(row: node.row, now: now)
        XCTAssertEqual(face.main, "£1,030.00", "an hour and a half at £20, on top of £1,000")
        XCTAssertEqual(face.sub, "")
        XCTAssertNil(CmsPrimitives.resolve(tree, row: nil).root)
        XCTAssertNil(CmsPrimitives.resolve(json(["kind": "timer", "format": "hm"]), row: row).root, "nothing to count from")
        let down = json(["kind": "timer", "direction": "down", "endColumn": "to", "format": "hm", "labelText": "Ends in"])
        let to = json(["to": "2026-12-22T13:30:00Z"])!.objectValue!
        let left = try XCTUnwrap(try XCTUnwrap(CmsPrimitives.resolve(down, row: to).root).timer).state(row: to, now: now)
        XCTAssertEqual(left.main, "2:30")
        XCTAssertEqual(left.label, "Ends in")
        XCTAssertTrue(CmsPrimitives.capabilities.contains("node.timer"))
        XCTAssertTrue(CmsPrimitives.featureCapabilities.contains("node.timer.amount@1"))
    }

    // MARK: - Controls that say what they now have

    private func drawn(_ tree: [String: Any], _ row: [String: Any] = [:]) -> CmsPrimitive? { CmsPrimitives.resolve(json(tree), row: json(row)?.objectValue).root }

    func testABoxToTypeInIsFilledFromItsRow() throws {
        let save: [String: Any] = ["open": ["host": "settings.set"]]
        let row: [String: Any] = ["now": "Hello {name}", "hint": "Name", "typing": true]
        let box = try XCTUnwrap(drawn(["kind": "textField", "valueColumn": "now", "placeholder": "{hint}", "onChange": save, "onFocus": save, "focusColumn": "typing",
                                       "commit": "end", "input": "url", "lines": 4, "align": "trailing", "placeholderColor": "text"], row))
        XCTAssertEqual(box.width, .fill)
        XCTAssertEqual(box.text, "Hello {name}", "a column's words are nobody's template")
        XCTAssertEqual([box.placeholder, box.input, box.align, box.style], ["Name", "url", "trailing", "body"])
        XCTAssertEqual(box.lines, 4)
        XCTAssertEqual(box.placeholderColor?.rawValue, "text")
        XCTAssertTrue(box.isFocused && box.commitsAtEnd && box.holdsTyping)
        XCTAssertNotNil(box.onChange)
        XCTAssertNotNil(box.onFocus)
        let plain = try XCTUnwrap(drawn(["kind": "textField", "value": "{none}", "commit": "typing", "input": "text", "lines": 1, "focusColumn": "none"], row))
        XCTAssertEqual(plain.text, "")
        XCTAssertFalse(plain.isFocused || plain.commitsAtEnd)
        XCTAssertNil(plain.input)
        XCTAssertNil(plain.lines)
        XCTAssertEqual(drawn(["kind": "textField", "lines": 400])?.lines, 20)
        XCTAssertEqual(drawn(["kind": "stack", "children": [["kind": "row", "children": [["kind": "textField"]]]]])?.holdsTyping, true, "what it is in knows")
        XCTAssertEqual(drawn(["kind": "stack", "children": [["kind": "text", "text": "a"]]])?.holdsTyping, false)
    }

    func testANumberIsSteppedWithinItsEnds() throws {
        func at(_ tree: [String: Any], _ row: [String: Any] = [:]) throws -> CmsPrimitive { try XCTUnwrap(drawn(["kind": "stepper"].merging(tree) { $1 }, row)) }
        var seats = try at(["valueColumn": "seats", "minColumn": "least", "max": 4], ["seats": "3", "least": 1])
        XCTAssertEqual([seats.number, seats.low, seats.high, seats.step], [3, 1, 4, 1])
        XCTAssertEqual([seats.stepped(by: 1), seats.stepped(by: -1)], [4, 2])
        seats.number = 4
        XCTAssertEqual(seats.stepped(by: 1), 4)
        XCTAssertEqual(try at(["value": "0.2", "step": 0.1]).stepped(by: 1), 0.3)
        XCTAssertEqual(try at(["value": "1.25", "step": 0.5]).stepped(by: -1), 0.75)
        let unset = try at(["value": "{none}", "min": 100, "step": 0])
        XCTAssertNil(unset.number)
        XCTAssertEqual(unset.step, 1)
        XCTAssertEqual([unset.stepped(by: 1), unset.stepped(by: -1)], [101, 100])
    }

    func testTheChoicesAndColoursOfARow() throws {
        let save: [String: Any] = ["open": ["host": "settings.set"]]
        XCTAssertEqual(drawn(["kind": "colorWell", "valueColumn": "ink", "alpha": true], ["ink": "#0F766E80"])?.text, "#0F766E80")
        XCTAssertNil(drawn(["kind": "colorWell", "value": "{ink}"])?.text)

        let ways: [[String: Any]] = [["value": "", "label": "Auto {x}"], ["value": "left", "label": "Left", "sf": "text.alignleft", "material": "format_align_left"], ["value": "right"]]
        let choices = try XCTUnwrap(drawn(["kind": "segmented", "value": "{now}", "optionsColumn": "ways", "onChange": save], ["key": "align", "now": "left", "ways": ways])?.segmentedOptions)
        XCTAssertEqual(choices.map(\.value), ["", "left"], "none of them may be one to choose")
        XCTAssertEqual(choices.map(\.label), ["Auto {x}", "Left"])
        XCTAssertEqual(choices.map(\.sf), [nil, "text.alignleft"])
        XCTAssertEqual(choices.first?.row?.string("key"), "align")
        XCTAssertEqual(choices.last?.row?.string("value"), "left")
        let own = drawn(["kind": "segmented", "value": "a", "onChange": save, "options": [["value": "a", "label": "A", "action": ["run": "go"]], ["value": "b", "label": "B"], ["value": "", "label": "None"]]])
        XCTAssertEqual(own?.segmentedOptions?.map { $0.action?.objectValue?.string("run") }, ["go", nil])
        XCTAssertEqual(own?.segmentedOptions?.map { $0.row?.string("value") }, [nil, "b"])

        let menu: [String: Any] = ["fromColumn": "inks", "key": "name", "labelColumn": "name", "colorColumn": "hex", "action": save]
        let inks = drawn(["kind": "text", "text": "Ink", "menu": menu, "widthColumn": "wide"], ["wide": 40, "inks": [["name": "Brand", "hex": "#0F766E"], ["name": "None"]]])
        XCTAssertEqual(inks?.menu?.map(\.color), ["#0F766E", nil])
        XCTAssertEqual(inks?.width, .points(40))
        XCTAssertEqual(drawn(["kind": "text", "text": "Ink", "widthColumn": "wide"])?.width, .fit)
    }

    func testAMenuInAMenuWhereItsRowsHoldMore() {
        let inside: [[String: Any]] = [["id": "pro", "name": "Pro", "on": true, "in": [["id": "x", "name": "Deeper"]]], ["id": "air", "name": ""]]
        let models: [[String: Any]] = [["id": "se", "name": "iPhone SE"], ["id": "17", "name": "iPhone 17", "in": inside], ["id": "dark", "name": "Always Dark", "off": true, "first": true]]
        let menu: [String: Any] = ["fromColumn": "models", "labelColumn": "name", "itemsColumn": "in", "checkedColumn": "on", "disabledColumn": "off", "dividerBeforeColumn": "first", "action": ["run": "choose"]]
        let got = drawn(["kind": "text", "text": "iPhone", "menu": menu], ["key": "one", "models": models])?.menu ?? []
        XCTAssertEqual(got.map(\.id), ["se", "17", "dark"])
        XCTAssertEqual(got.map { $0.action != nil }, [true, false, true])
        XCTAssertEqual(got.map(\.disabled), [false, false, true])
        XCTAssertEqual(got.map(\.dividerBefore), [false, false, true])
        XCTAssertEqual(got.map { $0.items?.map(\.id) }, [nil, ["pro"], nil])
        XCTAssertEqual(got[1].items?.first?.checked, true)
        XCTAssertNil(got[1].items?.first?.items, "one level deep")
        XCTAssertEqual(got[1].items?.first?.row?.string("key"), "one")
    }

    func testOneRowIsDrawnSeveralWays() throws {
        func ways(_ labels: String, _ step: Int) -> [String: Any] {
            ["kind": "segmented", "value": "{tool}", "look": "glass", "labels": labels, "when": ["column": "step", "equals": step],
             "options": [["value": "play", "label": "Play", "sf": "play.fill"], ["value": "blocks", "label": "Blocks", "sf": "square.stack"]]]
        }
        let row: [String: Any] = ["kind": "row", "children": [ways("all", 0), ways("chosen", 1), ways("", 2), ["kind": "text", "text": "Undo", "when": ["column": "step", "equals": 0]]]]
        let versions = try XCTUnwrap(drawn(["kind": "fits", "steps": 3, "child": row], ["tool": "blocks"])?.children)
        XCTAssertEqual(versions.map { $0.children?.map(\.kind) }, [["segmented", "text"], ["segmented"], ["segmented"]])
        XCTAssertEqual(versions.map { $0.children?.first?.segmentedOptions?.map(\.hasLabel) }, [[true, true], [false, true], [false, false]])
        XCTAssertEqual(versions.first?.children?.first?.look, "glass")
        XCTAssertEqual(versions.first?.children?.first?.segmentedValue, "blocks")
        let keys = versions.flatMap { [$0.key] + ($0.children ?? []).map(\.key) }
        XCTAssertEqual(Set(keys).count, keys.count, "each has a name of its own")
        XCTAssertEqual(drawn(["kind": "fits", "children": [["kind": "text", "text": "Side by side"], ["kind": "text", "text": "Side"]]])?.children?.map(\.text), ["Side by side", "Side"])
        XCTAssertEqual(drawn(["kind": "fits", "steps": 40, "child": ["kind": "text", "text": "a"]])?.children?.count, 8)
        XCTAssertEqual(drawn(["kind": "fits", "child": ["kind": "text", "text": "a"]])?.children?.count, 2)
    }

    func testGlassAndWhatIsPointedAt() {
        let button = drawn(["kind": "row", "surface": "glass", "radius": "full", "background": "accent", "hover": ["open": ["host": "point"]], "children": [["kind": "text", "text": "Go"]]], ["id": 7])
        XCTAssertEqual(button?.isGlass, true)
        XCTAssertNotNil(button?.background)
        XCTAssertNotNil(button?.hover)
        XCTAssertEqual(button?.row?["id"], .number(7))
        let plain = drawn(["kind": "row", "surface": "mud", "children": [["kind": "text", "text": "Go"]]])
        XCTAssertEqual(plain?.isGlass, false)
        XCTAssertNil(plain?.hover)
    }

    /// A layer that clips isn't held to half its side by itself: a picture with `radius: "full"` was clipped away.
    func testALayersRadiusIsAtMostHalfItsShorterSide() {
        let full = CmsPrimitives.radii["full"]!
        XCTAssertEqual(CmsPrimitives.layerRadius(full, width: 40, height: 40), 20)
        XCTAssertEqual(CmsPrimitives.layerRadius(full, width: 120, height: 40), 20)
        XCTAssertEqual(CmsPrimitives.layerRadius(10, width: 120, height: 40), 10, "one that fits stays")
        XCTAssertEqual(CmsPrimitives.layerRadius(10, width: 0, height: 0), 0, "before it has a size")
        XCTAssertEqual(CmsPrimitives.layerRadius(-4, width: 40, height: 40), 0)
    }

    func testAnEchoIsNoNews() {
        var echo = CmsEcho()
        echo.say("a")
        echo.say("ab")
        XCTAssertFalse(echo.isNews("a"), "a letter ago")
        XCTAssertEqual(echo.said, ["ab"])
        XCTAssertFalse(echo.isNews("ab"))
        XCTAssertTrue(echo.isNews("Theirs"))
        echo.say("b")
        XCTAssertTrue(echo.isNews("Theirs, again"))
        XCTAssertEqual(echo.said, [], "what was on its way when somebody else set it is over")
        XCTAssertEqual(CmsHex.of(.init(red: 1, green: 0, blue: 0.5)), "#FF0080")
        XCTAssertEqual(CmsHex.of(.init(red: 1, green: 0, blue: 0.5, opacity: 0.5)), "#FF008080")
    }
}
