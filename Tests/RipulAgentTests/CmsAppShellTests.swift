import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsScreens
@testable import RipulCmsUI
import RipulThemeKit
@testable import RipulUI

/// Step 2 contract tests for `CmsAppView` v2 (full CMS app shell):
/// offline frame-0 snapshot boot, interleaved `hostRoute` tabs, `@host.<key>`
/// live badges, unified routing, lazy `CmsHostModule` lifecycle, `CmsShellChrome`,
/// and `CmsAppTabLayout` overflow/grouping/reorder rules.
@MainActor
final class CmsAppShellTests: XCTestCase {

    // MARK: - Helpers

    private func visitorSnapshotJSON(
        updatedAt: String? = nil,
        extraTabBarProps: String = "",
        extraPages: String = ""
    ) -> Data {
        let updatedField = updatedAt.map { #""updatedAt": "\#($0)","# } ?? ""
        let extraProps = extraTabBarProps.isEmpty ? "" : ", \(extraTabBarProps)"
        let morePages = extraPages.isEmpty ? "" : ", \(extraPages)"
        let json = """
        {
          "cmsDefinitionId": "cms_shell_test",
          \(updatedField)
          "cms": {
            "shellPageId": "page_shell",
            "landingPageId": "page_home",
            "pages": [
              {
                "id": "page_shell",
                "slug": "shell",
                "title": "Shell",
                "bodyType": "blocks",
                "blocks": {
                  "layout": "list",
                  "items": [
                    {
                      "id": "tb_1",
                      "type": "tabBar",
                      "props": {
                        "allowOverflow": true,
                        "morePageSlug": "shell_more",
                        "drawerPageSlug": "shell_sidebar",
                        "items": [
                          {"label": "Home", "icon": "home", "targetPageSlug": "home", "badge": "@host.home"},
                          {"label": "Agent", "icon": "chat", "hostRoute": "agent", "badge": "@host.agent"},
                          {"label": "Browser", "icon": "public", "hostRoute": "browser"},
                          {"label": "Projects", "icon": "folder", "targetPageSlug": "projects", "requiresAccount": true},
                          {"label": "Machine", "icon": "settings", "hostRoute": "machine", "group": "machine"}
                        ]\(extraProps)
                      }
                    }
                  ]
                }
              },
              {
                "id": "page_home",
                "slug": "home",
                "title": "Home",
                "bodyType": "blocks",
                "blocks": {
                  "layout": "list",
                  "items": [
                    {
                      "id": "b_recent",
                      "type": "richList",
                      "props": {"querySlug": "host:home_recent"},
                      "bindings": {"subtitle": {"querySlug": "host:home_status", "column": "text"}}
                    }
                  ]
                }
              },
              {
                "id": "page_projects",
                "slug": "projects",
                "title": "Projects",
                "bodyType": "blocks",
                "blocks": {
                  "layout": "list",
                  "items": [
                    {"id": "b_proj", "type": "richList", "props": {"querySlug": "host:projects_list"}}
                  ]
                }
              },
              {
                "id": "page_more",
                "slug": "shell_more",
                "title": "More",
                "bodyType": "blocks",
                "blocks": {"layout": "list", "items": []}
              },
              {
                "id": "page_sidebar",
                "slug": "shell_sidebar",
                "title": "Sidebar",
                "bodyType": "blocks",
                "blocks": {"layout": "list", "items": []}
              }\(morePages)
            ]
          }
        }
        """
        return Data(json.utf8)
    }

    private func adminSnapshotJSON(updatedAt: String? = nil) -> Data {
        let updatedField = updatedAt.map { #""updatedAt": "\#($0)","# } ?? ""
        let json = """
        {
          "id": "cms_admin_test",
          \(updatedField)
          "landingPageId": "p_1",
          "pages": [
            {"id": "p_1", "slug": "overview", "title": "Overview", "bodyType": "blocks", "blocks": {"layout": "list", "items": []}}
          ]
        }
        """
        return Data(json.utf8)
    }

    private func makeTempStore() -> (CmsSiteSnapshotStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cms-snapshot-tests-\(UUID().uuidString)", isDirectory: true)
        return (CmsSiteSnapshotStore(directory: dir), dir)
    }

    // MARK: - 1. Offline Cold Boot & Snapshot Store

    func testSnapshotDecodesVisitorAndAdminPayloadsAndRejectsInvalidJSON() {
        let visitor = CmsSiteSnapshot.decode(from: visitorSnapshotJSON())
        XCTAssertNotNil(visitor)
        XCTAssertEqual(visitor?.pages.count, 5)
        XCTAssertEqual(visitor?.shellPageId, "page_shell")
        XCTAssertEqual(visitor?.landingPageId, "page_home")

        let admin = CmsSiteSnapshot.decode(from: adminSnapshotJSON())
        XCTAssertNotNil(admin)
        XCTAssertEqual(admin?.pages.map(\.slug), ["overview"])

        XCTAssertNil(CmsSiteSnapshot.decode(from: Data("not json".utf8)))
        XCTAssertNil(CmsSiteSnapshot.decode(from: Data(#"{"cms":{"pages":[]}}"#.utf8)))
    }

    func testSnapshotStorePrecedenceDiskVsBundledAndTimestampUpgrade() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldDisk = visitorSnapshotJSON(updatedAt: "2026-12-10T00:00:00Z")
        let newerDisk = visitorSnapshotJSON(updatedAt: "2026-12-15T12:00:00Z")
        let bundled = visitorSnapshotJSON(updatedAt: "2026-12-12T00:00:00Z")

        // No disk cache -> falls back to bundled snapshot.
        let fromBundle = store.resolveColdBootSnapshot(cmsId: "cms_1", visitorSiteKey: "pk_1", bundledSnapshot: bundled)
        XCTAssertEqual(fromBundle?.updatedAt, "2026-12-12T00:00:00Z")

        // Newer disk cache beats bundled snapshot (live CMS publish wins).
        store.saveSync(newerDisk, cmsId: "cms_1", visitorSiteKey: "pk_1")
        let fromDisk = store.resolveColdBootSnapshot(cmsId: "cms_1", visitorSiteKey: "pk_1", bundledSnapshot: bundled)
        XCTAssertEqual(fromDisk?.updatedAt, "2026-12-15T12:00:00Z")

        // App binary upgrade with a newer bundled snapshot beats an older disk cache.
        store.saveSync(oldDisk, cmsId: "cms_1", visitorSiteKey: "pk_1")
        let fromUpgradedBundle = store.resolveColdBootSnapshot(cmsId: "cms_1", visitorSiteKey: "pk_1", bundledSnapshot: bundled)
        XCTAssertEqual(fromUpgradedBundle?.updatedAt, "2026-12-12T00:00:00Z")

        // Corrupt disk cache safely falls back to bundled snapshot.
        store.saveSync(Data("{corrupt".utf8), cmsId: "cms_1", visitorSiteKey: "pk_1")
        let afterCorrupt = store.resolveColdBootSnapshot(cmsId: "cms_1", visitorSiteKey: "pk_1", bundledSnapshot: bundled)
        XCTAssertEqual(afterCorrupt?.updatedAt, "2026-12-12T00:00:00Z")
    }

    func testPageLoaderHydratesSynchronouslyOnFrameZeroFromBundledSnapshot() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let config = CmsClientConfig(getToken: { nil }, preferClerkToken: true)
        let loader = CmsPageLoader(
            cmsId: "cms_shell_test",
            clientConfig: config,
            visitorSiteKey: "pk_test",
            bundledSnapshot: visitorSnapshotJSON(),
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )

        // Immediately loaded on frame 0 without awaiting network!
        XCTAssertNotNil(loader.loadedPage)
        XCTAssertTrue(loader.isUsingOfflineSnapshot)
        XCTAssertNotNil(loader.loadedSnapshotDigest)
        XCTAssertEqual(loader.shellPage?.slug, "shell")
        XCTAssertEqual(loader.availablePages.count, 5)
        let tabBar = CmsTabBarConfig.find(shell: loader.shellPage)
        XCTAssertEqual(tabBar?.allowOverflow, true)
        XCTAssertEqual(tabBar?.morePageSlug, "shell_more")
        XCTAssertEqual(tabBar?.drawerPageSlug, "shell_sidebar")
    }

    // MARK: - 2. Interleaved Tabs & @host.<key> Badges

    func testVisibleShellTabsInterleavePagesAndRegisteredHostRoutes() throws {
        let snapshot = try XCTUnwrap(CmsSiteSnapshot.decode(from: visitorSnapshotJSON()))
        let shell = try XCTUnwrap(snapshot.pages.first { $0.slug == "shell" })
        let config = try XCTUnwrap(CmsTabBarConfig.find(shell: shell))

        let resolved = config.visibleShellTabs(
            openableSlugs: ["home", "projects"],
            registeredHostRoutes: ["agent", "machine"], // "browser" intentionally omitted
            hostDefaults: ["agent": ("Chat", "bubble.left")],
            membership: nil,
            canDesign: false,
            hasAccount: true
        )
        XCTAssertEqual(resolved.map(\.id), ["page:home", "host:agent", "page:projects", "host:machine"])
        XCTAssertEqual(resolved[3].item.group, "machine")

        // When signed out (hasAccount: false), requiresAccount items hide cleanly.
        let signedOut = config.visibleShellTabs(
            openableSlugs: ["home", "projects"],
            registeredHostRoutes: ["agent", "browser", "machine"],
            membership: nil,
            canDesign: false,
            hasAccount: false
        )
        XCTAssertEqual(signedOut.map(\.id), ["page:home", "host:agent", "host:browser", "host:machine"])
    }

    func testHostBadgeTokensResolveLiveAndHideWhenAbsentOrZero() throws {
        let snapshot = try XCTUnwrap(CmsSiteSnapshot.decode(from: visitorSnapshotJSON()))
        let shell = try XCTUnwrap(snapshot.pages.first { $0.slug == "shell" })
        let config = try XCTUnwrap(CmsTabBarConfig.find(shell: shell))
        let runtime = CmsRuntime(cmsId: "cms_shell_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))

        let agentItem = try XCTUnwrap(config.items.first { $0.hostRoute == "agent" })
        // Absent -> never leaks raw "@host.agent".
        XCTAssertNil(agentItem.badgeText(runtime: runtime))

        // Live badge via CmsShellChrome -> synced into runtime.hostBadges.
        let chrome = CmsShellChrome()
        chrome.setBadge("4", for: "agent")
        runtime.hostBadges = chrome.badges
        XCTAssertEqual(agentItem.badgeText(runtime: runtime), "4")

        // "0" or empty clears the badge cleanly.
        chrome.setBadge("0", for: "agent")
        runtime.hostBadges = chrome.badges
        XCTAssertNil(chrome.badges["agent"])
        XCTAssertNil(agentItem.badgeText(runtime: runtime))
    }

    // MARK: - 3. Unified Routing (CMS Pages + Native Host Routes)

    func testUnifiedNavigationSelectsAndPushesHostRoutesAndPages() {
        var nav = CmsAppNavigationState(
            siteTabs: [(id: "page:home", rootSlug: "home")],
            hostTabs: [
                (id: "host:agent", hostRoute: "agent", stackManaged: false),
                (id: "host:browser", hostRoute: "browser", stackManaged: true),
            ],
            tabIDs: ["page:home", "host:agent", "host:browser"],
            selected: "page:home"
        )
        let openable: Set<String> = ["home", "projects", "project_detail"]
        let registered: Set<String> = ["agent", "browser", "console"]

        // Selecting a root host tab switches to it.
        XCTAssertEqual(nav.open(hostRoute: "agent", registeredHostRoutes: registered), .selectedTab("host:agent"))
        XCTAssertEqual(nav.selected, "host:agent")

        // Pushing a non-root host screen from a non-stack-managed host tab goes onto the first stack-managed tab (page:home).
        XCTAssertEqual(nav.open(hostRoute: "console", params: ["mac": "studio"], registeredHostRoutes: registered), .pushed(tab: "page:home"))
        XCTAssertEqual(nav.paths["page:home"], [CmsAppRoute(hostRoute: "console", params: ["mac": "studio"])])

        // Duplicate push of identical top route is a no-op.
        XCTAssertEqual(nav.open(hostRoute: "console", params: ["mac": "studio"], registeredHostRoutes: registered), .unchanged)

        // Stack-managed native tab ("host:browser") can push CMS pages onto its OWN stack!
        XCTAssertEqual(nav.open(hostRoute: "browser", registeredHostRoutes: registered), .selectedTab("host:browser"))
        XCTAssertEqual(nav.open(pageSlug: "project_detail", params: ["id": "p1"], openableSlugs: openable), .pushed(tab: "host:browser"))
        XCTAssertEqual(nav.paths["host:browser"], [CmsAppRoute(pageSlug: "project_detail", params: ["id": "p1"])])

        // Unknown hostRoute is ignored safely.
        XCTAssertEqual(nav.open(hostRoute: "unknown_screen", registeredHostRoutes: registered), .ignored)
    }

    // MARK: - 4. Lazy Scoped Host Modules

    private final class StubHostModule: CmsHostModule {
        let id: String
        let queryPrefixes: [String]
        let actionPrefixes: [String]
        var activations = 0
        var deactivations = 0
        var refreshes = 0
        var handledActions: [String] = []

        init(id: String, queryPrefixes: [String], actionPrefixes: [String] = []) {
            self.id = id
            self.queryPrefixes = queryPrefixes
            self.actionPrefixes = actionPrefixes
        }

        @MainActor func activate(runtime: CmsRuntime, controller: CmsAppController, chrome: CmsShellChrome) {
            activations += 1
        }
        @MainActor func deactivate() {
            deactivations += 1
        }
        @MainActor func handleAction(_ name: String, params: [String: CmsJSON], runtime: CmsRuntime, controller: CmsAppController, chrome: CmsShellChrome) -> Bool {
            handledActions.append(name)
            return true
        }
        @MainActor func refresh(runtime: CmsRuntime) async {
            refreshes += 1
        }
    }

    func testHostModuleCoordinatorLazilyActivatesDeactivatesAndRoutesActions() async throws {
        let snapshot = try XCTUnwrap(CmsSiteSnapshot.decode(from: visitorSnapshotJSON()))
        let homePage = try XCTUnwrap(snapshot.pages.first { $0.slug == "home" })
        let projectsPage = try XCTUnwrap(snapshot.pages.first { $0.slug == "projects" })

        let homeQueries = CmsHostModuleCoordinator.collectHostQueries(in: homePage)
        XCTAssertEqual(homeQueries, ["host:home_recent", "host:home_status"])

        let shellMod = StubHostModule(id: "shell", queryPrefixes: ["*"], actionPrefixes: ["shell."])
        let homeMod = StubHostModule(id: "home", queryPrefixes: ["host:home_"], actionPrefixes: ["home."])
        let projMod = StubHostModule(id: "projects", queryPrefixes: ["host:projects_"], actionPrefixes: ["projects."])

        let coordinator = CmsHostModuleCoordinator(modules: [shellMod, homeMod, projMod])
        let runtime = CmsRuntime(cmsId: "cms_shell_test", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        let controller = CmsAppController()
        let chrome = CmsShellChrome()

        // Navigate to Home -> activates shell ("*") and home, leaves projects inactive.
        coordinator.syncActiveModules(forHostQueries: homeQueries, runtime: runtime, controller: controller, chrome: chrome)
        XCTAssertEqual(coordinator.activeModuleIDs, ["shell", "home"])
        XCTAssertEqual(homeMod.activations, 1)
        XCTAssertEqual(projMod.activations, 0)

        // Refresh only touches active modules.
        await coordinator.refreshActive(runtime: runtime)
        XCTAssertEqual(shellMod.refreshes, 1)
        XCTAssertEqual(homeMod.refreshes, 1)
        XCTAssertEqual(projMod.refreshes, 0)

        // Switch to Projects -> deactivates home, activates projects, keeps shell active.
        let projQueries = CmsHostModuleCoordinator.collectHostQueries(in: projectsPage)
        coordinator.syncActiveModules(forHostQueries: projQueries, runtime: runtime, controller: controller, chrome: chrome)
        XCTAssertEqual(coordinator.activeModuleIDs, ["shell", "projects"])
        XCTAssertEqual(homeMod.deactivations, 1)
        XCTAssertEqual(projMod.activations, 1)
        XCTAssertEqual(shellMod.activations, 1)

        // Action dispatch matches by prefix.
        XCTAssertTrue(coordinator.handleAction("projects.open", params: [:], runtime: runtime, controller: controller, chrome: chrome))
        XCTAssertEqual(projMod.handledActions, ["projects.open"])
        XCTAssertFalse(coordinator.handleAction("unknown.op", params: [:], runtime: runtime, controller: controller, chrome: chrome))
    }

    // MARK: - 5. Overflow, Recent Slot, Grouping & Custom Order Engine

    func testTabLayoutOverflowRecentSlotGroupingAndCustomOrderMerge() {
        let items: [CmsAppTabLayout.Item] = [
            .init(id: "page:home", target: .page("home"), title: "Home", systemImage: "house"),
            .init(id: "host:agent", target: .host("agent"), title: "Agent", systemImage: "bubble.left"),
            .init(id: "host:browser", target: .host("browser"), title: "Browser", systemImage: "globe"),
            .init(id: "host:files", target: .host("files"), title: "Files", systemImage: "folder"),
            .init(id: "page:projects", target: .page("projects"), title: "Projects", systemImage: "square.stack"),
            .init(id: "page:memories", target: .page("memories"), title: "Memories", systemImage: "brain"),
            .init(id: "host:machine", target: .host("machine"), title: "Machine", systemImage: "desktopcomputer", group: "machine"),
            .init(id: "host:dock", target: .host("dock"), title: "Dock", systemImage: "dock.rectangle", group: "machine"),
        ]

        // 5-slot phone: 4 fixed + More (no recent slot).
        let compact = CmsAppTabLayout(items: items, barSlots: 5, recentID: "page:memories")
        XCTAssertTrue(compact.showsOverflow)
        XCTAssertFalse(compact.hasRecentSlot)
        XCTAssertEqual(compact.barItems.map(\.id), ["page:home", "host:agent", "host:browser", "host:files"])
        XCTAssertEqual(compact.overflowItems.map(\.id), ["page:projects", "page:memories"])
        XCTAssertEqual(compact.groupedOverflowSections.map(\.id), ["machine"])
        XCTAssertEqual(compact.groupedOverflowSections.first?.items.map(\.id), ["host:machine", "host:dock"])

        // 6-slot wide phone (430pt+): 4 fixed + 1 recent slot (Memories) + More; Memories is not duplicated in overflow.
        XCTAssertEqual(CmsAppTabLayout.barSlots(windowWidth: 390), 5)
        XCTAssertEqual(CmsAppTabLayout.barSlots(windowWidth: 430), 6)
        let wide = CmsAppTabLayout(items: items, barSlots: 6, recentID: "page:memories")
        XCTAssertTrue(wide.hasRecentSlot)
        XCTAssertEqual(wide.barItems.map(\.id), ["page:home", "host:agent", "host:browser", "host:files", "page:memories"])
        XCTAssertEqual(wide.overflowItems.map(\.id), ["page:projects"])

        // Custom order preserves user's pinned tabs, drops deleted items, and appends new CMS items to More!
        let suiteName = "CmsAppShellTests.order.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let orderStore = CmsAppTabOrderStore(cmsId: "cms_shell_test", defaults: defaults)
        orderStore.storedOrder = ["page:projects", "page:home", "page:deleted_old", "host:agent"]

        let custom = CmsAppTabLayout(items: items, customOrder: orderStore.storedOrder, barSlots: 5)
        XCTAssertEqual(custom.configurableItems.map(\.id), [
            "page:projects", "page:home", "host:agent", "host:browser", "host:files", "page:memories",
        ])

        // Dynamic rail fits capacity with current/recent slot + More.
        let rail = custom.dynamicRail(capacity: 4, currentID: "host:dock")
        XCTAssertTrue(rail.needsMore)
        XCTAssertEqual(rail.bar.map(\.id), ["page:projects", "page:home", "host:dock"])
        XCTAssertEqual(rail.groupedOverflow.first?.items.map(\.id), ["host:machine"])

        // Default More rows expose non-bar overflow + grouped sections cleanly.
        let moreRows = wide.defaultMoreRows(selectedID: "host:machine")
        XCTAssertEqual(moreRows.compactMap { $0["id"]?.stringValue }, ["page:projects", "host:machine", "host:dock"])
        XCTAssertEqual(moreRows[1]["is_selected"]?.boolValue, true)
    }

    func testColdBootSnapshotResolverRespectsRoleAndHeadlessTabBarShellDoesNotWrapStandalonePage() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshotData = visitorSnapshotJSON()
        let layout = CmsAppShellSnapshotResolver.resolveColdBootLayout(
            cmsId: "cms_shell_test",
            visitorSiteKey: "pk_test",
            bundledSnapshot: snapshotData,
            registeredHostRoutes: ["agent", "browser", "machine"],
            membership: CmsPortalMembership(isMember: true, role: "admin", canDesign: false, email: nil),
            hasAccount: true,
            barSlots: 5,
            snapshotStore: store
        )
        XCTAssertEqual(layout?.configurableItems.map(\.id), ["page:home", "host:agent", "host:browser", "page:projects"])
        XCTAssertEqual(layout?.groupedSections.first?.items.map(\.id), ["host:machine"])

        // Standalone CmsPageLoader with a headless tabBar-only shell presents the target page directly
        // (outletPage remains nil so per-section scroll culling and reorder hosts are never broken).
        let config = CmsClientConfig(getToken: { nil }, userRole: "admin", preferClerkToken: true)
        let loader = CmsPageLoader(
            cmsId: "cms_shell_test",
            clientConfig: config,
            visitorSiteKey: "pk_test",
            initialPageSlug: "home",
            bundledSnapshot: snapshotData,
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )
        XCTAssertEqual(loader.loadedPage?.slug, "home")
        XCTAssertNil(loader.runtime.outletPage)
        XCTAssertEqual(loader.runtime.membership?.role, "admin")
    }

    func testSharedMemorySnapshotHydratesChildLoadersSynchronouslyWithoutDuplicateBundledSnapshot() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshotData = visitorSnapshotJSON()
        let config = CmsClientConfig(getToken: { nil }, userRole: "admin", preferClerkToken: true)

        // 1. Root CmsAppView / CmsPageLoader hydrates from bundled snapshot and warms memory cache.
        let rootLoader = CmsPageLoader(
            cmsId: "cms_shell_test",
            clientConfig: config,
            visitorSiteKey: "pk_test",
            initialPageSlug: "home",
            bundledSnapshot: snapshotData,
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )
        XCTAssertEqual(rootLoader.loadedPage?.slug, "home")
        XCTAssertTrue(rootLoader.isUsingOfflineSnapshot)
        XCTAssertNotNil(store.cachedMemorySnapshot(cmsId: "cms_shell_test", visitorSiteKey: "pk_test"))

        // 2. Child CmsPageLoader without bundledSnapshot or enableOfflineSnapshotCache boots
        //    synchronously on frame 0 from the shared in-memory decoded snapshot.
        let childLoader = CmsPageLoader(
            cmsId: "cms_shell_test",
            clientConfig: config,
            visitorSiteKey: "pk_test",
            initialPageSlug: "projects",
            bundledSnapshot: nil,
            enableOfflineSnapshotCache: false,
            snapshotStore: store
        )
        XCTAssertEqual(childLoader.loadedPage?.slug, "projects")
        XCTAssertTrue(childLoader.isUsingOfflineSnapshot, "Cold-boot memory snapshot should still allow one background live refresh")

        // 3. Once verified live, subsequent preferClerkToken child loaders skip duplicate /validate calls within 30s.
        store.markLiveRefreshed(cmsId: "cms_shell_test", visitorSiteKey: "pk_test")
        let freshChildLoader = CmsPageLoader(
            cmsId: "cms_shell_test",
            clientConfig: config,
            visitorSiteKey: "pk_test",
            initialPageSlug: "projects",
            bundledSnapshot: nil,
            enableOfflineSnapshotCache: false,
            snapshotStore: store
        )
        XCTAssertEqual(freshChildLoader.loadedPage?.slug, "projects")
        XCTAssertFalse(freshChildLoader.isUsingOfflineSnapshot, "Fresh live-verified memory snapshot should skip duplicate /validate for preferClerkToken")

        // 4. Clearing memory cache evicts in-memory entries cleanly.
        store.clearMemoryCache()
        XCTAssertNil(store.cachedMemorySnapshot(cmsId: "cms_shell_test", visitorSiteKey: "pk_test"))
    }

    func testHostUserRolePromotionRestoresAdminOnlySolutionsTabAndUpdatesClientRole() throws {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshotJSON = """
        {
          "cmsDefinitionId": "cms_shell_admin_test",
          "cms": {
            "shellPageId": "page_shell",
            "landingPageId": "page_home",
            "pages": [
              {
                "id": "page_shell",
                "slug": "shell",
                "title": "Shell",
                "bodyType": "blocks",
                "blocks": {
                  "layout": "list",
                  "items": [
                    {
                      "id": "tb_1",
                      "type": "tabBar",
                      "props": {
                        "allowOverflow": true,
                        "items": [
                          {"label": "Home", "icon": "house", "targetPageSlug": "home"},
                          {"label": "Agent", "icon": "message", "hostRoute": "agent"},
                          {
                            "label": "Solutions",
                            "icon": "slider.horizontal.3",
                            "targetPageSlug": "solutions",
                            "visibility": "roles",
                            "requiredRoles": ["admin"],
                            "requiresAccount": true
                          }
                        ]
                      }
                    }
                  ]
                }
              },
              {
                "id": "page_home",
                "slug": "home",
                "title": "Home",
                "bodyType": "blocks",
                "blocks": {"layout": "list", "items": []}
              },
              {
                "id": "page_solutions",
                "slug": "solutions",
                "title": "Solutions",
                "requiredRoles": ["admin"],
                "bodyType": "blocks",
                "blocks": {"layout": "list", "items": []}
              }
            ]
          }
        }
        """

        // Cold boot starts with `authToken.isAdmin == false` ("member"), hiding admin-only Solutions.
        let config = CmsClientConfig(getToken: { nil }, userRole: "member", preferClerkToken: true)
        let loader = CmsPageLoader(
            cmsId: "cms_shell_admin_test",
            clientConfig: config,
            visitorSiteKey: "pk_test",
            bundledSnapshot: Data(snapshotJSON.utf8),
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )

        let tabBar = try XCTUnwrap(CmsTabBarConfig.find(shell: loader.shellPage))
        let initialTabs = tabBar.visibleShellTabs(
            openableSlugs: Set(loader.availablePages.map(\.slug)),
            registeredHostRoutes: ["agent"],
            membership: loader.runtime.membership,
            canDesign: loader.runtime.canDesign,
            hasAccount: true
        )
        XCTAssertFalse(loader.availablePages.contains { $0.slug == "solutions" })
        XCTAssertEqual(initialTabs.map(\.id), ["page:home", "host:agent"])
        let initialGeneration = loader.runtime.signInGeneration

        // Once auth resolves `isAdmin == true`, updating the host role immediately restores Solutions
        // in both `availablePages` and `visibleShellTabs`, and updates `client.userRole` for refreshes.
        loader.updateHostUserRole("admin", hasAccount: true)
        XCTAssertEqual(loader.runtime.client.userRole, "admin")
        XCTAssertEqual(loader.runtime.membership?.role, "admin")
        XCTAssertTrue(loader.availablePages.contains { $0.slug == "solutions" })
        XCTAssertGreaterThan(loader.runtime.signInGeneration, initialGeneration)

        let adminTabs = tabBar.visibleShellTabs(
            openableSlugs: Set(loader.availablePages.map(\.slug)),
            registeredHostRoutes: ["agent"],
            membership: loader.runtime.membership,
            canDesign: loader.runtime.canDesign,
            hasAccount: true
        )
        XCTAssertEqual(adminTabs.map(\.id), ["page:home", "host:agent", "page:solutions"])

        // Demoting back to "member" hides Solutions again.
        loader.updateHostUserRole("member", hasAccount: true)
        XCTAssertEqual(loader.runtime.client.userRole, "member")
        XCTAssertFalse(loader.availablePages.contains { $0.slug == "solutions" })
        let demotedTabs = tabBar.visibleShellTabs(
            openableSlugs: Set(loader.availablePages.map(\.slug)),
            registeredHostRoutes: ["agent"],
            membership: loader.runtime.membership,
            canDesign: loader.runtime.canDesign,
            hasAccount: true
        )
        XCTAssertEqual(demotedTabs.map(\.id), ["page:home", "host:agent"])
    }

    func testExplicitRoleGatedPageSlugNeverSilentlyFallsBackToHomeLandingPage() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let snapshotJSON = """
        {
          "cmsDefinitionId": "cms_solutions_test",
          "cms": {
            "landingPageId": "page_home",
            "pages": [
              {
                "id": "page_home",
                "slug": "home",
                "title": "Home",
                "bodyType": "blocks",
                "blocks": {"layout": "list", "items": []}
              },
              {
                "id": "page_solutions",
                "slug": "solutions",
                "title": "Solutions",
                "requiredRoles": ["admin"],
                "bodyType": "blocks",
                "blocks": {"layout": "list", "items": []}
              }
            ]
          }
        }
        """

        // Anonymous visitor mode (`preferClerkToken: false`) asking explicitly for "solutions"
        // must never silently present "home" in its place.
        let anonLoader = CmsPageLoader(
            cmsId: "cms_solutions_test",
            clientConfig: CmsClientConfig(getToken: { nil }, preferClerkToken: false),
            visitorSiteKey: "pk_test",
            initialPageSlug: "solutions",
            bundledSnapshot: Data(snapshotJSON.utf8),
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )
        XCTAssertNil(anonLoader.loadedPage, "Explicit role-gated slug must not fall back to Home")

        // Clerk-authed admin config hydrates "solutions" synchronously on frame 0.
        let adminLoader = CmsPageLoader(
            cmsId: "cms_solutions_test",
            clientConfig: CmsClientConfig(getToken: { nil }, userRole: "admin", preferClerkToken: true),
            visitorSiteKey: "pk_test",
            initialPageSlug: "solutions",
            bundledSnapshot: Data(snapshotJSON.utf8),
            enableOfflineSnapshotCache: true,
            snapshotStore: store
        )
        XCTAssertEqual(adminLoader.loadedPage?.slug, "solutions")
    }
}
