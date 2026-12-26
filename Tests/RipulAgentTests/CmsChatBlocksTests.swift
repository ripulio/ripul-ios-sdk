import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI

/// Inline CMS chat blocks tested against the shared cross-platform contract table:
/// `chrome-extension/packages/shared-types/src/cmsChatBlocks.cases.json`
final class CmsChatBlocksTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsChatBlocks.cases.json", from: #filePath)
    }

    func testSharedTable() throws {
        let cases = try Self.table.get()["cases"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)

        for c in cases {
            let name = c["name"] as! String
            let source = c["source"] as! String
            let streaming = c["streaming"] as? Bool ?? false
            let expect = c["expect"] as! [String: Any]
            let expectStatus = expect["status"] as! String

            let got = CmsChatBlocks.parse(source, streaming: streaming)
            switch (expectStatus, got) {
            case ("preparing", .preparing):
                continue
            case ("invalid", .invalid):
                continue
            case ("ok", .ok(let block)):
                let expectedBlock = expect["block"] as! [String: Any]
                XCTAssertEqual(NSDictionary(dictionary: block.caseJSON), NSDictionary(dictionary: expectedBlock), name)
            default:
                XCTFail("\(name): expected \(expectStatus), got \(got)")
            }
        }
    }

    func testStandalonePrimitiveResolutionStripsActions() {
        let source = """
        {
          "type": "layout",
          "row": { "env": "prod" },
          "rows": { "items": [{ "name": "API", "status": "OK" }] },
          "root": {
            "kind": "stack",
            "tap": { "open": { "page": "home" } },
            "children": [
              { "kind": "text", "text": "Env: {env}" },
              {
                "kind": "repeat",
                "rows": "items",
                "child": {
                  "kind": "row",
                  "longPress": { "run": "drop" },
                  "children": [
                    { "kind": "text", "text": "{name}" },
                    { "kind": "badge", "text": "{status}" }
                  ]
                }
              }
            ]
          }
        }
        """
        guard case .ok(.layout(let layout)) = CmsChatBlocks.parse(source) else {
            XCTFail("Expected valid layout block")
            return
        }
        let resolved = CmsPrimitives.resolve(
            layout.root,
            row: layout.row,
            rows: { slug in .ready(layout.rows?[slug] ?? []) }
        )
        guard let root = resolved.root else {
            XCTFail("Expected non-nil resolved root")
            return
        }
        XCTAssertNil(root.tap)
        XCTAssertEqual(root.children?.count, 2)
        XCTAssertEqual(root.children?.first?.text, "Env: prod")
        XCTAssertNil(root.children?.last?.longPress)
    }

    @MainActor
    func testImageGridOpensTappedOccurrenceInResolvedOrder() throws {
        let source = """
        {
          "type": "layout", "title": "Before",
          "rows": { "slides": [{ "url": "https://example.org/b.jpg" }, { "url": "https://example.org/a.jpg" }] },
          "root": { "kind": "grid", "columns": 2, "children": [
            { "kind": "image", "src": "https://example.org/a.jpg", "tap": { "open": { "page": "home" } } },
            { "kind": "image", "src": "file:///private/photo.jpg" },
            { "kind": "image", "src": "https://example.org/mask.svg", "template": true },
            { "kind": "scroll", "children": [
              { "kind": "repeat", "rows": "slides", "child": { "kind": "image", "src": "{url}" } }
            ]}
          ]}
        }
        """
        guard case .ok(.layout(let layout)) = CmsChatBlocks.parse(source) else { return XCTFail("Invalid grid") }
        let root = try XCTUnwrap(CmsPrimitives.resolve(
            layout.root, row: layout.row, rows: { .ready(layout.rows?[$0] ?? []) }
        ).root)
        var gallery: NativeChatImageGallery?
        let standalone = CmsPrimitiveView.Standalone(root: root, title: layout.title) { gallery = $0 }
        XCTAssertNil(root.children?.first?.tap)
        XCTAssertEqual(standalone.imagePreviews.count, 3)
        let last = try XCTUnwrap(root.children?.last?.children?.last)
        try XCTUnwrap(standalone.imagePreviews[last.key]).open()
        let selection = try XCTUnwrap(gallery)
        XCTAssertEqual(selection.initialIndex, 2)
        XCTAssertEqual(selection.attachments.compactMap(\.url), [
            "https://example.org/a.jpg", "https://example.org/b.jpg", "https://example.org/a.jpg"
        ])
        XCTAssertEqual(selection.pages(around: 2).map(\.id), selection.attachments.suffix(2).map(\.id))
        XCTAssertEqual(selection.pages(around: 1).count, 3)
        XCTAssertEqual(selection.pages(around: 0).count, 2)
    }

    /// The recipes and examples `describe_block_type` hands agents
    /// (`chrome-extension/packages/shared-types/src/cmsChatBlockCatalog.json`). Every recipe must draw here
    /// as it does on the web, or agents would be told a block works that the apps can't show.
    private static let catalog = Result {
        try RepositoryFixtures.sharedTable("cmsChatBlockCatalog.json", from: #filePath)
    }

    private static func source(_ block: Any) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: block), encoding: .utf8)!
    }

    private static func pictures(_ node: CmsPrimitive) -> [String] {
        (node.kind == "image" ? [node.src ?? ""] : []) + (node.children ?? []).flatMap(pictures)
    }

    func testCatalogRecipesDrawHere() throws {
        let recipes = try Self.catalog.get()["recipes"] as! [[String: Any]]
        XCTAssertFalse(recipes.isEmpty)
        for recipe in recipes {
            let id = recipe["id"] as! String
            let parsed = CmsChatBlocks.parse(Self.source(recipe["block"]!))
            guard case .ok(let block) = parsed else {
                XCTFail("\(id): \(parsed)")
                continue
            }
            guard case .layout(let layout) = block else { continue }
            let resolved = CmsPrimitives.resolve(layout.root, row: layout.row, rows: { slug in .ready(layout.rows?[slug] ?? []) })
            guard let root = resolved.root else {
                XCTFail("\(id): resolves to nothing")
                continue
            }
            XCTAssertEqual(resolved.cut, 0, id)
            for src in Self.pictures(root) {
                XCTAssertTrue(src.hasPrefix("https://"), "\(id): picture \(src) isn't an https link")
            }
        }
    }

    func testCatalogSupportExamplesParseHere() throws {
        let support = try Self.catalog.get()["support"] as! [[String: Any]]
        XCTAssertFalse(support.isEmpty)
        for entry in support where (entry["ios"] as? String) != "no" {
            let feature = entry["feature"] as! String
            guard case .ok = CmsChatBlocks.parse(Self.source(entry["example"]!)) else {
                XCTFail("\(feature): its example doesn't parse in the apps")
                continue
            }
        }
    }

    func testChartNormalizationAndPieSlices() {
        let rows: [[String: CmsJSON]] = [
            ["day": .string("Mon"), "ios": .number(10), "web": .number(5)],
            ["day": .string("Tue"), "ios": .number(20), "web": .number(15)],
        ]
        let grouped = CmsChartData.summarize(xColumn: "day", yColumns: ["ios", "web"], rows: rows, stacked: false)
        XCTAssertEqual(grouped.points.count, 2)
        XCTAssertEqual(grouped.minValue, 0)
        XCTAssertEqual(grouped.maxValue, 20)

        let stacked = CmsChartData.summarize(xColumn: "day", yColumns: ["ios", "web"], rows: rows, stacked: true)
        XCTAssertEqual(stacked.maxValue, 35)

        let slices = CmsChartData.pieSlices(xColumn: "day", yColumn: "ios", rows: rows)
        XCTAssertEqual(slices.count, 2)
        XCTAssertEqual(slices[0].fraction, 10.0 / 30.0, accuracy: 0.0001)
        XCTAssertEqual(slices[1].fraction, 20.0 / 30.0, accuracy: 0.0001)
    }

    @MainActor
    func testTerminalBlockOversizedCommandRejectedAndMachineSelectionPrefersOwnerMac() {
        let oversized = String(repeating: "a", count: CmsChatBlocks.maxTerminalCommandBytes + 1)
        let badSource = "{\"type\":\"terminal\",\"command\":\"\(oversized)\"}"
        if case .invalid(let reason) = CmsChatBlocks.parse(badSource) {
            XCTAssertTrue(reason.contains("16 KB"))
        } else {
            XCTFail("Expected oversized terminal command to be rejected")
        }

        let now = ISO8601DateFormatter().string(from: Date())
        let studio = RemoteMachine(
            machineId: "mac-studio",
            displayName: "Studio",
            userId: "u1",
            roomId: "r1",
            registeredAt: now,
            lastSeenAt: now,
            meta: ["hostKind": "native", "caps": "cli,files"]
        )
        let sharedMac = RemoteMachine(
            machineId: "mac-team",
            displayName: "Team Mac",
            userId: "u2",
            roomId: "r2",
            registeredAt: now,
            lastSeenAt: now,
            meta: ["hostKind": "native", "caps": "cli,files"],
            shared: true
        )
        let browser = RemoteMachine(
            machineId: "chrome-1",
            displayName: "Chrome",
            userId: "u1",
            roomId: "r3",
            registeredAt: now,
            lastSeenAt: now,
            meta: ["hostKind": "browser", "caps": "tabs"]
        )
        let mini = RemoteMachine(
            machineId: "mac-mini",
            displayName: "Mac mini",
            userId: "u1",
            roomId: "r4",
            registeredAt: now,
            lastSeenAt: now,
            meta: ["hostKind": "native", "caps": "cli,files"]
        )

        let owners = CmsTerminalSessionState.ownerTerminalMachines(from: [sharedMac, browser, mini, studio])
        XCTAssertEqual(owners.map(\.machineId), ["mac-mini", "mac-studio"])
        XCTAssertEqual(
            CmsTerminalSessionState.pickInitialMachineId(requested: "Studio", defaultMachineId: "mac-mini", machines: owners),
            "mac-studio"
        )
        XCTAssertEqual(
            CmsTerminalSessionState.pickInitialMachineId(requested: nil, defaultMachineId: "mac-mini", machines: owners),
            "mac-mini"
        )
    }
}
