import SwiftUI
import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
#if os(iOS)
import UIKit
#endif

@MainActor
final class CmsFilterPrimitivesTests: XCTestCase {
    func testGranularFilterBlocksAreRegisteredAndAdvertisedInCapabilities() {
        XCTAssertTrue(CmsBlockRegistry.supports("filterScope"))
        XCTAssertTrue(CmsBlockRegistry.supports("filterPills"))
        XCTAssertTrue(CmsBlockRegistry.supports("searchInput"))
        XCTAssertTrue(CmsBlockRegistry.supports("filterMenu"))

        let caps = CmsBlockRegistry.capabilities
        XCTAssertTrue(caps.contains("block.filterScope@1"))
        XCTAssertTrue(caps.contains("block.filterPills@1"))
        XCTAssertTrue(caps.contains("block.searchInput@1"))
        XCTAssertTrue(caps.contains("block.filterMenu@1"))
    }

    func testGranularFilterBlocksStayMountedOffstageForDefaultPublishing() {
        for type in ["filterScope", "filterPills", "searchInput", "filterMenu"] {
            let block = CmsBlock(id: "b_\(type)", slug: nil, type: type, props: [:])
            XCTAssertTrue(
                CmsBlockView.keepsMountedOffstage(block),
                "\(type) must stay mounted offstage so defaults publish"
            )
        }
    }

    func testFilterScopeStoreMergesColumnsPublishesRowInvokesHostActionAndResets() {
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        var hostEvents: [(name: String, params: [String: CmsJSON])] = []
        runtime.onHostAction = { name, params in
            hostEvents.append((name, params))
        }

        let store = CmsFilterScopeStore(
            scopeSlug: "agents_toolbar",
            defaults: ["status": "active"],
            syncControlMetrics: true,
            hostAction: "agents.filterChanged"
        )
        store.publish(runtime: runtime, notifyHost: false)
        XCTAssertEqual(hostEvents.count, 0)
        XCTAssertEqual(runtime.selectedRow("agents_toolbar")?["status"], CmsJSON.string("active"))
        XCTAssertEqual(runtime.selectedRow("agents_toolbar")?["q"], CmsJSON.string(""))

        let searchRowCond: [String: CmsJSON] = [
            "querySlug": .string("agents_toolbar"),
            "column": .string("q"),
            "notEquals": .string(""),
        ]
        XCTAssertFalse(runtime.conditionHolds(searchRowCond))

        store.setValue("tag", "ripul", runtime: runtime)
        store.setValue("q", "cms", runtime: runtime)
        XCTAssertEqual(hostEvents.count, 2)
        XCTAssertEqual(hostEvents.last?.name, "agents.filterChanged")
        XCTAssertEqual(hostEvents.last?.params["tag"], .string("ripul"))
        XCTAssertEqual(hostEvents.last?.params["q"], .string("cms"))
        XCTAssertTrue(runtime.conditionHolds(searchRowCond))

        store.clearColumns(["tag"], runtime: runtime)
        XCTAssertEqual(runtime.selectedRow("agents_toolbar")?["tag"], CmsJSON.string(""))
        XCTAssertEqual(runtime.selectedRow("agents_toolbar")?["q"], CmsJSON.string("cms"))

        store.resetToDefaults(runtime: runtime)
        XCTAssertEqual(store.resetGeneration, 1)
        XCTAssertEqual(runtime.selectedRow("agents_toolbar")?["q"], CmsJSON.string(""))
        XCTAssertEqual(runtime.selectedRow("agents_toolbar")?["status"], CmsJSON.string("active"))
        XCTAssertFalse(runtime.conditionHolds(searchRowCond))

        // Metrics guard ignores tiny sub-0.25 jitter and exposes matched values cleanly.
        store.setControlHeight(36)
        store.setTrailingWidth(84)
        XCTAssertEqual(store.matchedHeight, 36)
        XCTAssertEqual(store.matchedTrailingWidth, 84)
        store.setControlHeight(36.1)
        XCTAssertEqual(store.matchedHeight, 36)
    }

    func testColdBootLoaderAppliesLiveSnapshotBroadcastInPlaceWithoutRestart() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cms-live-refresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = CmsSiteSnapshotStore(directory: tempDir)

        func makeSnapshotData(rowSlugs: [String], updatedAt: String) throws -> Data {
            let childBlocks: [[String: Any]] = rowSlugs.enumerated().map { idx, slug in
                [
                    "id": "b_\(idx)_\(slug)",
                    "slug": slug,
                    "type": "container",
                    "props": [:],
                    "children": ["layout": "list", "items": []],
                ]
            }
            let payload: [String: Any] = [
                "cmsDefinitionId": "cms_live_test",
                "updatedAt": updatedAt,
                "cms": [
                    "updatedAt": updatedAt,
                    "pages": [[
                        "id": "page_agents",
                        "slug": "agents",
                        "title": "Agents",
                        "bodyType": "blocks",
                        "blocks": [
                            "layout": "list",
                            "items": [[
                                "id": "b_scope",
                                "slug": "agents_toolbar",
                                "type": "filterScope",
                                "props": [:],
                                "children": [
                                    "layout": "list",
                                    "items": childBlocks,
                                ],
                            ]],
                        ],
                    ]],
                ],
            ]
            return try JSONSerialization.data(withJSONObject: payload)
        }

        let initialData = try makeSnapshotData(
            rowSlugs: ["agents_toolbar_row_tabs", "agents_toolbar_row_search"],
            updatedAt: "2026-12-15T16:46:00Z"
        )
        let loader = CmsPageLoader(
            cmsId: "cms_live_test",
            clientConfig: CmsClientConfig(getToken: { nil }, preferClerkToken: true),
            visitorSiteKey: "pk_live_test",
            themeSource: .host,
            initialPageSlug: "agents",
            bundledSnapshot: initialData,
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )

        func toolbarRowSlugs() -> [String] {
            guard case .loaded(let page) = loader.state,
                  let toolbar = page.blocks?.allBlocks().first(where: { $0.slug == "agents_toolbar" }),
                  case .list(let items, _) = toolbar.children else { return [] }
            return items.compactMap(\.slug)
        }

        XCTAssertEqual(toolbarRowSlugs(), ["agents_toolbar_row_tabs", "agents_toolbar_row_search"])
        XCTAssertTrue(loader.isUsingOfflineSnapshot)

        // Simulate CmsAppView or a sibling CmsPageView completing a live /validate fetch
        // with the rows swapped in CMS — mounted loaders must update in place immediately.
        let swappedData = try makeSnapshotData(
            rowSlugs: ["agents_toolbar_row_search", "agents_toolbar_row_tabs"],
            updatedAt: "2026-12-15T17:00:36Z"
        )
        let swappedSnapshot = try XCTUnwrap(CmsSiteSnapshot.decode(from: swappedData))
        store.recordMemorySnapshot(swappedSnapshot, cmsId: "cms_live_test", visitorSiteKey: "pk_live_test", liveRefreshedAt: Date())

        XCTAssertEqual(toolbarRowSlugs(), ["agents_toolbar_row_search", "agents_toolbar_row_tabs"])
        XCTAssertFalse(loader.isUsingOfflineSnapshot)
    }

    func testAConditionReadsTrueAndNumbersAsItReadsWords() {
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        func holds(_ rule: String, _ value: CmsJSON) -> Bool {
            runtime.conditionHolds(["querySlug": .string("host:settings_state"), "column": .string("total"), rule: value])
        }
        runtime.applyHostData(["host:settings_state": [["id": .string("state")]]])
        XCTAssertFalse(holds("equals", .bool(true)), "the row says nothing of it")
        XCTAssertTrue(holds("notEquals", .bool(true)))
        runtime.applyHostData(["host:settings_state": [["id": .string("state"), "total": .bool(true)]]])
        XCTAssertTrue(holds("equals", .bool(true)))
        XCTAssertTrue(holds("equals", .string("true")))
        XCTAssertFalse(holds("notEquals", .bool(true)))
        runtime.applyHostData(["host:settings_state": [["id": .string("state"), "total": .number(3)]]])
        XCTAssertTrue(holds("equals", .number(3)))
        XCTAssertFalse(holds("equals", .number(4)))
    }

    func testSettingsUpdateBannerNotEqualsFalseCondition() {
        let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        let cond: [String: CmsJSON] = [
            "querySlug": .string("host:settings_state"),
            "column": .string("showUpdateBanner"),
            "notEquals": .string("false"),
        ]

        // Older builds that omit showUpdateBanner still mount the update banner slot.
        runtime.applyHostData(["host:settings_state": [["id": .string("state")]]])
        XCTAssertTrue(runtime.conditionHolds(cond))

        // New builds hide the slot cleanly with no phantom gap when up to date.
        runtime.applyHostData(["host:settings_state": [["id": .string("state"), "showUpdateBanner": .string("false")]]])
        XCTAssertFalse(runtime.conditionHolds(cond))

        // New builds show the slot when a newer build is available.
        runtime.applyHostData(["host:settings_state": [["id": .string("state"), "showUpdateBanner": .string("true")]]])
        XCTAssertTrue(runtime.conditionHolds(cond))
    }

    #if os(iOS)
    private struct TestFrameProbe: UIViewRepresentable {
        let identifier: String
        func makeUIView(context: Context) -> UIView {
            let v = UIView()
            v.isUserInteractionEnabled = false
            v.backgroundColor = .clear
            v.accessibilityIdentifier = identifier
            return v
        }
        func updateUIView(_ uiView: UIView, context: Context) {
            uiView.accessibilityIdentifier = identifier
        }
    }

    @available(iOS 26.0, *)
    func testClosedDuoAgentsToolbarRowHugsTitleAndHelpSlotAndCapsulesOverflowingTabs() throws {
        func makeToolbar(tags: [String], panelTitle: String = "Agents") throws -> (CmsRuntime, CmsBlock, CmsFilterScopeStore) {
            let runtime = CmsRuntime(cmsId: "cms_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
            runtime.applyHostData([
                "host:agents_state": [[
                    "id": .string("state"),
                    "panelTitle": .string(panelTitle),
                    "showsSelect": .bool(true),
                    "isSelecting": .bool(false),
                    "selectDisabled": .bool(false),
                ]],
                "host:agents_tags": [["value": .string(""), "label": .string("All")]]
                    + tags.map { ["value": .string($0), "label": .string($0)] },
            ])
            runtime.hostSlots = [
                "agents.helpTip": { _ in
                    AnyView(
                        GlassTopBarLozengeDisc(systemImage: "questionmark", isActive: false)
                            .background(TestFrameProbe(identifier: "test.agents.helpTip"))
                    )
                }
            ]

            let titleBlock = CmsBlock(
                id: "b_title",
                slug: "agents_toolbar_panel_title",
                type: "layout",
                props: [
                    "query": .string("host:agents_state"),
                    "visibleWhen": .object([
                        "querySlug": .string("host:agents_state"),
                        "column": .string("panelTitle"),
                        "notEquals": .string(""),
                    ]),
                    "root": .object([
                        "kind": .string("text"),
                        "text": .string("{panelTitle}"),
                        "style": .string("caption"),
                        "weight": .string("semibold"),
                        "color": .string("mutedText"),
                        "lines": .number(1),
                    ]),
                ]
            )
            let helpBlock = CmsBlock(
                id: "b_help",
                slug: "agents_toolbar_help_tip",
                type: "hostSlot",
                props: [
                    "slotKey": .string("agents.helpTip"),
                    "visibleWhen": .object([
                        "querySlug": .string("host:agents_state"),
                        "column": .string("panelTitle"),
                        "equals": .string("Agents"),
                    ]),
                ]
            )
            let fillFrame = try JSONDecoder().decode(CmsBlockFrame.self, from: Data(#"{"size":"fill"}"#.utf8))
            let tabsBlock = CmsBlock(
                id: "b_tabs",
                slug: "agents_tag_tabs",
                type: "filterPills",
                props: [
                    "column": .string("tag"),
                    "style": .string("segmented"),
                    "stateQuery": .string("host:agents_state"),
                    "optionsQuery": .object([
                        "querySlug": .string("host:agents_tags"),
                        "valueColumn": .string("value"),
                        "labelColumn": .string("label"),
                    ]),
                ],
                frame: fillFrame
            )
            let selectBlock = CmsBlock(
                id: "b_select",
                slug: "agents_select_button",
                type: "actionButton",
                props: [
                    "actionType": .string("hostAction"),
                    "hostAction": .string("agents.toggleSelectMode"),
                    "label": .string("Select"),
                    "activeLabel": .string("Cancel"),
                    "variant": .string("glassPill"),
                    "icon": .string("checkmark.circle"),
                    "activeIcon": .string("xmark"),
                    "syncTrailingWidth": .bool(true),
                    "stateQuery": .string("host:agents_state"),
                    "activeColumn": .string("isSelecting"),
                    "disabledColumn": .string("selectDisabled"),
                ]
            )
            var rowFrame = CmsContainerFrame()
            rowFrame.direction = "row"
            rowFrame.alignItems = "center"
            rowFrame.gap = "8px"
            let rowBlock = CmsBlock(
                id: "b_row",
                slug: "agents_toolbar_row_tabs",
                type: "container",
                props: ["gap": .string("sm")],
                children: .list(items: [titleBlock, helpBlock, tabsBlock, selectBlock], frame: rowFrame)
            )
            let scope = CmsFilterScopeStore(scopeSlug: "agents_toolbar", syncControlMetrics: true)
            return (runtime, rowBlock, scope)
        }

        func findView(id: String, in root: UIView) -> UIView? {
            if root.accessibilityIdentifier == id { return root }
            for child in root.subviews {
                if let found = findView(id: id, in: child) { return found }
            }
            return nil
        }

        func findTabsScrollView(in root: UIView) -> SessionTagSegmentedScrollView? {
            if let sv = root as? SessionTagSegmentedScrollView { return sv }
            for child in root.subviews {
                if let found = findTabsScrollView(in: child) { return found }
            }
            return nil
        }

        func settle(_ host: UIViewController) {
            for _ in 0..<3 {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }

        func mount<V: View>(_ view: V, size: CGSize) -> (UIWindow, UIHostingController<V>) {
            let host = UIHostingController(rootView: view)
            let window: UIWindow
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                window = UIWindow(windowScene: scene)
            } else {
                window = UIWindow(frame: CGRect(origin: .zero, size: size))
            }
            window.frame = CGRect(origin: .zero, size: size)
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            settle(host)
            return (window, host)
        }

        // 1) Closed Duo portrait with a single tag: Select stays expanded ("Select") and tabs fit unclipped.
        let (fittingRuntime, fittingRow, fittingScope) = try makeToolbar(tags: ["wac"])
        let (fittingWindow, fittingHost) = mount(
            CmsBlockView(block: fittingRow, axis: .vertical)
                .padding(.horizontal, 16)
                .environment(\.cmsFilterScope, fittingScope)
                .environmentObject(fittingRuntime),
            size: CGSize(width: 366, height: 80)
        )
        defer { fittingWindow.isHidden = true; fittingWindow.rootViewController = nil }

        let helpView = try XCTUnwrap(findView(id: "test.agents.helpTip", in: fittingHost.view))
        let tabsScroll = try XCTUnwrap(findTabsScrollView(in: fittingHost.view))
        let helpFrame = helpView.convert(helpView.bounds, to: fittingHost.view)
        let tabsFrame = tabsScroll.convert(tabsScroll.bounds, to: fittingHost.view)

        // "Agents" hugs its natural width (~40-50pt) so "?" sits right beside it instead of 1/3 across.
        XCTAssertLessThan(helpFrame.minX, 85, "Help button should sit beside Agents title, got minX=\(helpFrame.minX)")
        XCTAssertEqual(helpFrame.width, 28, accuracy: 2)
        // Tag tabs start immediately after "?" (8pt gap) and claim the full remaining strip to Select.
        XCTAssertEqual(tabsFrame.minX - helpFrame.maxX, 8, accuracy: 2)
        XCTAssertGreaterThan(tabsFrame.width, 130, "Tag tabs should fill remaining width, got \(tabsFrame.width)")
        // Select stays expanded when tabs fit comfortably.
        XCTAssertFalse(fittingScope.prefersCompactTrailing)
        XCTAssertGreaterThan(fittingScope.trailingWidth, 55)
        // Two short segments ("All", "wac") fit in the full strip with zero offscreen capsule clip.
        XCTAssertFalse(tabsScroll.isScrollEnabled)
        XCTAssertFalse(tabsScroll.clipsToBounds)
        XCTAssertEqual(tabsScroll.layer.cornerRadius, 0, accuracy: 0.25)
        XCTAssertEqual(tabsScroll.control.bounds.width, tabsScroll.bounds.width, accuracy: 2)

        // 2) Standard iPhone 17 width (402pt) with 5 tags: width pressure collapses Select to an icon-only circle,
        //    reclaiming enough space for all 6 tabs to fit without clipping or oscillating.
        let (phoneRuntime, phoneRow, phoneScope) = try makeToolbar(
            tags: ["wac", "ripul", "cms", "low-code", "3.1"],
            panelTitle: ""
        )
        let (phoneWindow, phoneHost) = mount(
            CmsBlockView(block: phoneRow, axis: .vertical)
                .padding(.horizontal, 16)
                .environment(\.cmsFilterScope, phoneScope)
                .environmentObject(phoneRuntime),
            size: CGSize(width: 402, height: 80)
        )
        defer { phoneWindow.isHidden = true; phoneWindow.rootViewController = nil }

        let phoneScroll = try XCTUnwrap(findTabsScrollView(in: phoneHost.view))
        XCTAssertTrue(
            phoneScope.prefersCompactTrailing,
            "Select should collapse to icon-only under width pressure (viewport=\(phoneScroll.bounds.width), natural=\(phoneScroll.naturalControlSize.width), trailing=\(phoneScope.trailingWidth))"
        )
        XCTAssertEqual(phoneScope.trailingWidth, phoneScope.controlHeight, accuracy: 1.5, "Compact Select should be circular")
        XCTAssertLessThanOrEqual(phoneScope.trailingWidth, 40)
        XCTAssertFalse(phoneScroll.isScrollEnabled, "Reclaiming Select label width lets all 6 tabs fit without scrolling")
        XCTAssertFalse(phoneScroll.clipsToBounds)
        XCTAssertEqual(phoneScroll.layer.cornerRadius, 0, accuracy: 0.25)
        // Extra layout passes confirm zero oscillation.
        settle(phoneHost)
        XCTAssertTrue(phoneScope.prefersCompactTrailing)

        // 3) Closed Duo portrait (366pt) with Agents + ? + 5 tags: Select collapses to a circle AND remaining overflow clips as a capsule.
        let (overflowRuntime, overflowRow, overflowScope) = try makeToolbar(tags: ["wac", "3.1", "ripul", "cms", "ios"])
        let (overflowWindow, overflowHost) = mount(
            CmsBlockView(block: overflowRow, axis: .vertical)
                .padding(.horizontal, 16)
                .environment(\.cmsFilterScope, overflowScope)
                .environmentObject(overflowRuntime),
            size: CGSize(width: 366, height: 80)
        )
        defer { overflowWindow.isHidden = true; overflowWindow.rootViewController = nil }

        let overflowScroll = try XCTUnwrap(findTabsScrollView(in: overflowHost.view))
        XCTAssertTrue(overflowScope.prefersCompactTrailing)
        XCTAssertEqual(overflowScope.trailingWidth, overflowScope.controlHeight, accuracy: 1.5)
        XCTAssertGreaterThan(overflowScroll.bounds.width, 180, "Collapsing Select should give closed Duo tabs extra room")
        XCTAssertTrue(overflowScroll.isScrollEnabled)
        XCTAssertTrue(overflowScroll.clipsToBounds)
        XCTAssertEqual(overflowScroll.layer.cornerCurve, .continuous)
        XCTAssertEqual(overflowScroll.layer.cornerRadius, overflowScroll.bounds.height / 2, accuracy: 0.5)
        XCTAssertGreaterThan(overflowScroll.control.bounds.width, overflowScroll.bounds.width + 1)
    }
    #endif
}
