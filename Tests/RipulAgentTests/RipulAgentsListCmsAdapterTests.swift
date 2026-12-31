import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulUI

@available(iOS 26.0, macOS 26.0, *)
@MainActor
final class RipulAgentsListCmsAdapterTests: XCTestCase {
    private func makeSession(
        id: String,
        title: String,
        lastUsed: Date,
        project: String = "ripul",
        tags: [String] = [],
        startedBy: SessionStartedBy? = nil,
        isSharedGuest: Bool = false,
        activeSimulator: SessionActiveSimulator? = nil
    ) -> UnifiedSession {
        let chat = ChatSession(
            id: "cli_\(id)",
            sourceChatId: "cli_\(id)",
            displayName: title,
            createdAt: lastUsed,
            isSharedGuest: isSharedGuest
        )
        return UnifiedSession(
            id: "claude-cli:\(id)",
            title: title,
            lastUsed: lastUsed,
            gitBranch: "main",
            messageCount: 4,
            projectName: project,
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6",
            machineName: "Studio",
            machineId: "studio",
            matchKeys: ["claude-cli:\(id)", "cli_\(id)"],
            tags: tags,
            startedBy: startedBy,
            runningOnHost: false,
            activeSimulator: activeSimulator,
            ripulSession: chat
        )
    }

    private func makeFixture() -> (RipulAgentsListCmsAdapter, RipulSessionListModel, AgentBridge, RipulSessionCache) {
        let suiteName = "RipulAgentsListCmsAdapterTests.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suiteName)
        let bridge = AgentBridge()
        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        let adapter = RipulAgentsListCmsAdapter(cache: cache)
        return (adapter, model, bridge, cache)
    }

    private func makeInputs(
        bridge: AgentBridge,
        model: RipulSessionListModel,
        cache: RipulSessionCache,
        sessions: [UnifiedSession],
        revision: Int = 1,
        selectedSessionId: String? = nil,
        cloudFeatures: Bool = true
    ) -> RipulAgentsListCmsAdapter.SyncInputs {
        .init(
            bridge: bridge,
            model: model,
            cache: cache,
            sessions: sessions,
            lastActiveBySessionId: [:],
            machineIcons: ["Studio": "macstudio"],
            selectedSessionId: selectedSessionId,
            olderChats: nil,
            remoteSearch: nil,
            inviteManager: nil,
            hasInjectedInvitesSection: false,
            showsMachinesPanel: false,
            cloudFeatures: cloudFeatures,
            sessionsPanelTitle: "",
            supportsMultipleWindows: false,
            hasOpenWindow: false,
            rowMenuAction: nil,
            hasResolvedMachines: true,
            isLoadingRemoteSessions: false,
            isSeen: true,
            sessionsRevision: revision
        )
    }

    private func makeCallbacks(
        opened: @escaping (UnifiedSession) -> Void = { _ in },
        searchChanged: @escaping (String) -> Void = { _ in }
    ) -> RipulAgentsListCmsAdapter.Callbacks {
        .init(
            onOpenUnifiedSession: opened,
            onFocusTab: { _ in },
            onOpenWindow: nil,
            onRefresh: nil,
            onListedSessionsChanged: nil,
            onActiveTagFilterChanged: nil,
            onUpdateSearchText: searchChanged
        )
    }

    // MARK: - Generic CMS Engine Specs

    func testCmsSwipeSupportsOpenHostWithCondition() {
        let config: CmsJSON = .object([
            "fullSwipe": .string("trailing"),
            "trailing": .array([
                .object([
                    "label": .string("Archive"),
                    "icon": .string("archivebox"),
                    "color": .string("primary"),
                    "when": .object(["column": .string("swipeKind"), "equals": .string("cloud")]),
                    "open": .object([
                        "host": .string("agents.rowAction"),
                        "params": .object(["verb": .string("archive"), "id": .string("{id}")]),
                    ]),
                ]),
                .object([
                    "label": .string("Remove"),
                    "icon": .string("eye.slash"),
                    "role": .string("destructive"),
                    "when": .object(["column": .string("swipeKind"), "equals": .string("guest")]),
                    "open": .object([
                        "host": .string("agents.rowAction"),
                        "params": .object(["verb": .string("removeInvited"), "id": .string("{id}")]),
                    ]),
                ]),
            ]),
        ])

        let cloudResolved = CmsSwipe.resolve(config, row: ["id": .string("s1"), "swipeKind": .string("cloud")])
        XCTAssertTrue(cloudResolved.fullSwipeTrailing)
        XCTAssertEqual(cloudResolved.trailing.count, 1)
        XCTAssertEqual(cloudResolved.trailing[0].label, "Archive")
        if case .openHost(let host, let params, _) = cloudResolved.trailing[0].action {
            XCTAssertEqual(host, "agents.rowAction")
            XCTAssertEqual(params["verb"]?.stringValue, "archive")
        } else {
            XCTFail("Expected .openHost action for cloud swipe")
        }

        let guestResolved = CmsSwipe.resolve(config, row: ["id": .string("s2"), "swipeKind": .string("guest")])
        XCTAssertEqual(guestResolved.trailing.count, 1)
        XCTAssertEqual(guestResolved.trailing[0].label, "Remove")
        XCTAssertTrue(guestResolved.trailing[0].destructive)

        let noneResolved = CmsSwipe.resolve(config, row: ["id": .string("s3"), "swipeKind": .string("none")])
        XCTAssertTrue(noneResolved.isEmpty)
    }

    func testCmsRichListSpecParsesFillViewportSelectionBatchDragAndSubmenus() {
        let props: [String: CmsJSON] = [
            "querySlug": .string("host:agents_rows"),
            "stateQuery": .string("host:agents_state"),
            "scroll": .string("fill"),
            "surface": .string("plain"),
            "row": .object([
                "title": .object(["textColumn": .string("title"), "toneColumn": .string("titleTone")]),
                "subtitle": .object([
                    "badgeColumn": .string("subtitleBadge"),
                    "badgeToneColumn": .string("subtitleBadgeTone"),
                    "snippetColumn": .string("subtitleSnippet"),
                ]),
                "trailing": .object([
                    "actionLabelColumn": .string("trailingAction"),
                    "actionToneColumn": .string("trailingActionTone"),
                ]),
            ]),
            "grouping": .object([
                "sliceColumn": .string("groupSlice"),
                "joinsNextColumn": .string("joinsNext"),
                "rowKindColumn": .string("rowKind"),
                "revealTokenColumn": .string("revealToken"),
            ]),
            "interactions": .object([
                "footerAppear": .object([
                    "whenColumn": .string("autoLoadOlder"),
                    "action": .object(["open": .object(["host": .string("agents.rowAction")])]),
                ]),
                "selection": .object([
                    "enabledColumn": .string("isSelecting"),
                    "selectedColumn": .string("isSelected"),
                    "selectableColumn": .string("canSelect"),
                    "activeColumn": .string("isActive"),
                    "activeTokenColumn": .string("activeToken"),
                    "selectedCountColumn": .string("selectedCount"),
                    "toggleAction": .object(["open": .object(["host": .string("agents.toggleRowSelection")])]),
                ]),
                "batchActions": .array([
                    .object([
                        "id": .string("archive"),
                        "label": .string("Archive ({count})"),
                        "compactLabel": .string("Archive"),
                        "icon": .string("archivebox"),
                        "iconOnlyWhenTight": .bool(true),
                        "action": .object(["open": .object(["host": .string("agents.batchAction")])]),
                    ]),
                ]),
                "dragDrop": .object([
                    "enabledColumn": .string("canDrag"),
                    "payloadColumn": .string("dragPayload"),
                    "canDropColumn": .string("canAcceptDrop"),
                    "dragGroup": .string("agents"),
                    "onDrop": .object(["open": .object(["host": .string("agents.dropOnRow")])]),
                ]),
                "contextMenu": .array([
                    .object([
                        "id": .string("move_machine"),
                        "label": .string("Move to Machine…"),
                        "icon": .string("arrow.right.circle"),
                        "submenu": .object([
                            "optionsColumn": .string("moveTargets"),
                            "action": .object(["open": .object(["host": .string("agents.rowAction")])]),
                        ]),
                    ]),
                    .object([
                        "id": .string("cold"),
                        "label": .string("Make Cold"),
                        "whenColumn": .string("canMakeCold"),
                        "children": .array([
                            .object([
                                "id": .string("cold_phone"),
                                "label": .string("This iPhone only"),
                                "action": .object(["open": .object(["host": .string("agents.rowAction")])]),
                            ]),
                        ]),
                    ]),
                ]),
            ]),
        ]

        let spec = CmsRichListSpec(props: props)
        XCTAssertEqual(spec.scroll, "fill")
        XCTAssertEqual(spec.title.toneColumn, "titleTone")
        XCTAssertEqual(spec.subtitle?.badgeColumn, "subtitleBadge")
        XCTAssertEqual(spec.subtitle?.snippetColumn, "subtitleSnippet")
        XCTAssertEqual(spec.trailing?.actionLabelColumn, "trailingAction")
        XCTAssertEqual(spec.grouping?.revealTokenColumn, "revealToken")
        XCTAssertNotNil(spec.interactions?.footerAppear)
        XCTAssertEqual(spec.interactions?.selection?.selectedCountColumn, "selectedCount")
        XCTAssertEqual(spec.interactions?.batchActions.count, 1)
        XCTAssertEqual(spec.interactions?.batchActions[0].iconOnlyWhenTight, true)
        XCTAssertEqual(spec.interactions?.dragDrop?.dragGroup, "agents")
        XCTAssertEqual(spec.interactions?.contextMenu.count, 2)

        // Dynamic submenu stays hidden when its options array is empty and appears when populated.
        let submenuItem = spec.interactions!.contextMenu[0]
        XCTAssertFalse(submenuItem.isVisible(for: ["moveTargets": .array([])]))
        XCTAssertTrue(submenuItem.isVisible(for: ["moveTargets": .array([.object(["value": .string("m1"), "label": .string("Mac")])])]))

        // Children submenu obeys its whenColumn.
        let childrenItem = spec.interactions!.contextMenu[1]
        XCTAssertFalse(childrenItem.isVisible(for: ["canMakeCold": .string("false")]))
        XCTAssertTrue(childrenItem.isVisible(for: ["canMakeCold": .string("true")]))
    }

    // MARK: - Adapter Sync, CoW Reuse, Filtering, Families & Selection

    func testAdapterSyncReusesUnchangedSnapshotAndFiltersCleanly() {
        let (adapter, model, bridge, cache) = makeFixture()
        let now = Date(timeIntervalSince1970: 1_794_400_000)
        // Use >12 sessions so search is active (matching GlassSessionsList's >12 threshold).
        var sessions: [UnifiedSession] = [
            makeSession(id: "alpha", title: "Alpha Bug Fix", lastUsed: now, project: "ripul", tags: ["ios", "perf"]),
            makeSession(id: "beta", title: "Beta Release", lastUsed: now.addingTimeInterval(-60), project: "wac", tags: ["release"]),
        ]
        for idx in 0..<12 {
            sessions.append(makeSession(id: "filler-\(idx)", title: "Routine Chat \(idx)", lastUsed: now.addingTimeInterval(Double(-120 - idx * 30)), project: "ripul", tags: ["ops"]))
        }
        model.setUnifiedSessionsForTesting(sessions)

        let inputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: sessions, revision: 1)
        let callbacks = makeCallbacks()

        adapter.prepareSync(inputs: inputs, callbacks: callbacks)
        let rev1 = adapter.dataRevision
        XCTAssertEqual(adapter.hostData["host:agents_rows"]?.count, 14)

        // Identical inputs must be an O(1) no-op (no revision bump).
        adapter.prepareSync(inputs: inputs, callbacks: callbacks)
        XCTAssertEqual(adapter.dataRevision, rev1)

        // Filtering by tag narrows rows and bumps revision.
        XCTAssertTrue(adapter.handleHostAction("agents.filterChanged", params: ["tag": .string("ios")]))
        XCTAssertGreaterThan(adapter.dataRevision, rev1)
        let iosRows = adapter.hostData["host:agents_rows"] ?? []
        XCTAssertEqual(iosRows.compactMap { $0["title"]?.stringValue }, ["Alpha Bug Fix"])

        // Filtering by search narrows across titles.
        XCTAssertTrue(adapter.handleHostAction("agents.filterChanged", params: ["q": .string("Beta")]))
        let betaRows = adapter.hostData["host:agents_rows"] ?? []
        XCTAssertEqual(betaRows.compactMap { $0["title"]?.stringValue }, ["Beta Release"])

        // Clearing filters restores all rows.
        XCTAssertTrue(adapter.handleHostAction("agents.filterChanged", params: [:]))
        XCTAssertEqual(adapter.hostData["host:agents_rows"]?.count, 14)
    }

    func testFamilyToggleUpdatesRevealTokenAndPersistsCollapsedState() {
        let (adapter, model, bridge, cache) = makeFixture()
        let now = Date(timeIntervalSince1970: 1_794_400_000)
        let parent = makeSession(id: "parent", title: "Parent Chat", lastUsed: now)
        let child = makeSession(
            id: "child",
            title: "Child Worker",
            lastUsed: now.addingTimeInterval(-30),
            startedBy: SessionStartedBy(agentId: "cli_parent", title: "Parent Chat")
        )
        model.setUnifiedSessionsForTesting([parent, child])

        let inputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: [parent, child], revision: 1)
        adapter.prepareSync(inputs: inputs, callbacks: makeCallbacks())

        let initialRows = adapter.hostData["host:agents_rows"] ?? []
        XCTAssertEqual(initialRows.count, 2)
        XCTAssertEqual(initialRows[0]["hasChildren"]?.stringValue, "true")
        XCTAssertEqual(initialRows[0]["childrenExpanded"]?.stringValue, "true")
        XCTAssertEqual(initialRows[0]["groupSlice"]?.stringValue, "top")
        XCTAssertEqual(initialRows[1]["groupSlice"]?.stringValue, "bottom")
        let tokenBefore = adapter.hostData["host:agents_state"]?.first?["revealToken"]?.stringValue

        // Toggle family closed -> child hides, parent shows +1 countPill, revealToken advances.
        XCTAssertTrue(adapter.handleHostAction("agents.rowAction", params: ["verb": .string("toggleFamily"), "id": .string(parent.id)]))
        let collapsedRows = adapter.hostData["host:agents_rows"] ?? []
        XCTAssertEqual(collapsedRows.count, 1)
        XCTAssertEqual(collapsedRows[0]["childrenExpanded"]?.stringValue, "false")
        XCTAssertEqual(collapsedRows[0]["countPill"]?.stringValue, "+1")
        let tokenAfter = adapter.hostData["host:agents_state"]?.first?["revealToken"]?.stringValue
        XCTAssertNotEqual(tokenBefore, tokenAfter)

        // Toggle family open -> child returns.
        XCTAssertTrue(adapter.handleHostAction("agents.rowAction", params: ["verb": .string("toggleFamily"), "id": .string(parent.id)]))
        XCTAssertEqual(adapter.hostData["host:agents_rows"]?.count, 2)
    }

    func testSelectionModeBatchBarAndGuestMovableCount() {
        let (adapter, model, bridge, cache) = makeFixture()
        let now = Date(timeIntervalSince1970: 1_794_400_000)
        let own = makeSession(id: "own", title: "Own Chat", lastUsed: now, tags: ["work"])
        let guest = makeSession(id: "guest", title: "Guest Chat", lastUsed: now.addingTimeInterval(-30), isSharedGuest: true)
        model.setUnifiedSessionsForTesting([own, guest])

        let inputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: [own, guest], revision: 1)
        adapter.prepareSync(inputs: inputs, callbacks: makeCallbacks())

        XCTAssertTrue(adapter.handleHostAction("agents.toggleSelectMode", params: [:]))
        XCTAssertTrue(adapter.isSelecting)

        // Selecting only a guest chat disables Move To.
        XCTAssertTrue(adapter.handleHostAction("agents.toggleRowSelection", params: ["id": .string(guest.id)]))
        let stateGuestOnly = adapter.hostData["host:agents_state"]?.first
        XCTAssertEqual(stateGuestOnly?["selectedCount"]?.doubleValue, 1)
        XCTAssertEqual(stateGuestOnly?["movableDisabled"]?.stringValue, "true")

        // Adding an own chat enables Move To.
        XCTAssertTrue(adapter.handleHostAction("agents.toggleRowSelection", params: ["id": .string(own.id)]))
        let stateBoth = adapter.hostData["host:agents_state"]?.first
        XCTAssertEqual(stateBoth?["selectedCount"]?.doubleValue, 2)
        XCTAssertEqual(stateBoth?["movableDisabled"]?.stringValue, "false")

        // Batch archive opens confirmation dialog cleanly.
        XCTAssertTrue(adapter.handleHostAction("agents.batchAction", params: ["verb": .string("archive")]))
        XCTAssertTrue(adapter.sheets.showBatchArchiveConfirm)

        // Exiting select mode clears selection.
        XCTAssertTrue(adapter.handleHostAction("agents.toggleSelectMode", params: [:]))
        XCTAssertFalse(adapter.isSelecting)
        XCTAssertTrue(adapter.selectedSessionIds.isEmpty)
    }

    func testBundledSnapshotIncludesValidFillViewportAgentsPage() throws {
        // Locate shared/ripul-app-snapshot.json relative to this test file.
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent() // RipulAgentTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ripul-ios-sdk
            .deletingLastPathComponent() // repo root
        let snapshotURL = repoRoot.appendingPathComponent("shared/ripul-app-snapshot.json")
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else {
            throw XCTSkip("Bundled snapshot not present at \(snapshotURL.path)")
        }
        let data = try Data(contentsOf: snapshotURL)
        let snapshot = try XCTUnwrap(CmsSiteSnapshot.decode(from: data), "Bundled snapshot must decode")
        let agentsPage = try XCTUnwrap(snapshot.pages.first(where: { $0.slug == "agents" }), "Expected agents page in snapshot")
        XCTAssertEqual(agentsPage.titleDisplay, "hidden")
        let blocks = try XCTUnwrap(agentsPage.blocks)
        if case .list(let items, _) = blocks {
            XCTAssertTrue(CmsPageBody.containsFillViewportBlock(items), "agents page must trigger fill-viewport List host")
        } else {
            XCTFail("Expected .list blocks on agents page")
        }
    }

    // MARK: - Tool Activity Coalescing, Leading Icon Swap, & Live Watcher Coverage

    func testToolActivityCoalescerLeadingEdgeBurstFlushAndImmediateClear() {
        var now: TimeInterval = 100.0
        var scheduled: [(delay: TimeInterval, work: @MainActor () -> Void, cancelled: Bool)] = []
        var flushCount = 0

        let coalescer = SessionToolActivityCoalescer(
            dwellInterval: 0.75,
            clock: { now },
            scheduleDelay: { delay, work in
                let index = scheduled.count
                scheduled.append((delay, work, false))
                return { scheduled[index].cancelled = true }
            },
            onFlush: { flushCount += 1 }
        )

        let read = AgentActivityEvent.toolStart(toolName: "Read", toolId: "t1", toolLabel: "Read", toolDetail: "A.swift")
        let readEnd = AgentActivityEvent.toolEnd(toolName: "Read", toolId: "t1", status: "success", toolLabel: "Read", toolDetail: "A.swift")
        let grep = AgentActivityEvent.toolStart(toolName: "Grep", toolId: "t2", toolLabel: "Grep", toolDetail: "foo")
        let edit = AgentActivityEvent.toolStart(toolName: "Edit", toolId: "t3", toolLabel: "Edit", toolDetail: "B.swift")
        let bashOther = AgentActivityEvent.toolStart(toolName: "Bash", toolId: "b1", toolLabel: "Bash", toolDetail: "swift test")

        // 1. Idle -> first tool commits immediately (leading edge)
        XCTAssertEqual(coalescer.resolve(for: "chat-a", raw: read), read)
        XCTAssertEqual(scheduled.count, 0)

        // 2. Same call start -> end is a visual no-op (no debounce flush scheduled)
        now += 0.1
        XCTAssertEqual(coalescer.resolve(for: "chat-a", raw: readEnd), readEnd)
        XCTAssertEqual(scheduled.count, 0)

        // 3. Rapid burst within 750ms holds Read and schedules ONE trailing flush
        now += 0.1 // elapsed = 0.2s
        XCTAssertEqual(coalescer.resolve(for: "chat-a", raw: grep), readEnd)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled[0].delay, 0.55, accuracy: 0.01)

        // 4. Per-chat isolation: another chat starting during chat-a's dwell commits immediately
        XCTAssertEqual(coalescer.resolve(for: "chat-b", raw: bashOther), bashOther)

        // 5. Further burst on chat-a replaces pending without scheduling another timer
        now += 0.15 // elapsed = 0.35s
        XCTAssertEqual(coalescer.resolve(for: "chat-a", raw: edit), readEnd)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(flushCount, 0)

        // 6. When dwell expires, trailing latest (edit) commits once and notifies onFlush
        now = 100.75
        scheduled[0].work()
        XCTAssertEqual(flushCount, 1)
        XCTAssertEqual(coalescer.currentDisplayed(for: "chat-a"), edit)
        XCTAssertEqual(coalescer.resolve(for: "chat-a", raw: edit), edit)

        // 7. Clearing to idle clears immediately and cancels any queued flush
        now += 0.1
        let glob = AgentActivityEvent.toolStart(toolName: "Glob", toolId: "t4", toolLabel: "Glob", toolDetail: "*.swift")
        XCTAssertEqual(coalescer.resolve(for: "chat-a", raw: glob), edit)
        XCTAssertEqual(scheduled.count, 2)
        XCTAssertFalse(scheduled[1].cancelled)

        XCTAssertNil(coalescer.resolve(for: "chat-a", raw: nil))
        XCTAssertTrue(scheduled[1].cancelled)
        XCTAssertNil(coalescer.currentDisplayed(for: "chat-a"))
    }

    func testAdapterEmitsTemporaryLeadingToolIconAndDebouncesBurst() {
        var now: TimeInterval = 50.0
        var pendingWork: (@MainActor () -> Void)?
        let coalescer = SessionToolActivityCoalescer(
            dwellInterval: 0.75,
            clock: { now },
            scheduleDelay: { _, work in
                pendingWork = work
                return { pendingWork = nil }
            }
        )

        let suiteName = "RipulAgentsListCmsAdapterTests.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suiteName)
        let bridge = AgentBridge()
        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        let adapter = RipulAgentsListCmsAdapter(cache: cache, toolCoalescer: coalescer)

        let t = Date(timeIntervalSince1970: 1_765_000_000)
        let session = makeSession(id: "s1", title: "Live Agent", lastUsed: t)
        model.setUnifiedSessionsForTesting([session])

        let read = AgentActivityEvent.toolStart(toolName: "Read", toolId: "t1", toolLabel: "Read", toolDetail: "CmsRichListBlock.swift")
        bridge.sessionList.latestActivityByChatId["cli_s1"] = read

        let inputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: [session], revision: 1)
        adapter.prepareSync(inputs: inputs, callbacks: makeCallbacks())

        let row1 = adapter.hostData["host:agents_rows"]?.first
        XCTAssertEqual(row1?["activeToolIcon"]?.stringValue, "eye")
        XCTAssertEqual(row1?["activeToolMaterial"]?.stringValue, "visibility")
        XCTAssertEqual(row1?["activeToolKey"]?.stringValue, read.toolIconKey)
        XCTAssertEqual(row1?["lozengeText"]?.stringValue, "Read")
        XCTAssertEqual(row1?["lozengeDetail"]?.stringValue, "CmsRichListBlock.swift")
        let revAfterRead = adapter.dataRevision

        // Burst within dwell window: holds Read and avoids redundant row rebuilds.
        now += 0.2
        let edit = AgentActivityEvent.toolStart(toolName: "Edit", toolId: "t2", toolLabel: "Edit", toolDetail: "UnifiedSessionRow.swift")
        bridge.sessionList.latestActivityByChatId["cli_s1"] = edit
        adapter.resyncNow()

        XCTAssertEqual(adapter.dataRevision, revAfterRead, "Rapid burst inside dwell window must not churn hostData")
        XCTAssertEqual(adapter.hostData["host:agents_rows"]?.first?["lozengeText"]?.stringValue, "Read")

        // Dwell window expires -> flushes Edit across leading icon, lozenge, and trailing icon together.
        now = 50.75
        pendingWork?()

        let row2 = adapter.hostData["host:agents_rows"]?.first
        XCTAssertGreaterThan(adapter.dataRevision, revAfterRead)
        XCTAssertEqual(row2?["activeToolIcon"]?.stringValue, "pencil")
        XCTAssertEqual(row2?["activeToolMaterial"]?.stringValue, "edit")
        XCTAssertEqual(row2?["activeToolKey"]?.stringValue, edit.toolIconKey)
        XCTAssertEqual(row2?["lozengeText"]?.stringValue, "Edit")
        XCTAssertEqual(row2?["lozengeDetail"]?.stringValue, "UnifiedSessionRow.swift")
    }

    func testWatchedVisibleKeysIncludeCollapsedPutAwayChildrenAndTabIds() {
        let (adapter, model, bridge, cache) = makeFixture()
        let t = Date(timeIntervalSince1970: 1_765_000_000)

        let parentChat = ChatSession(id: "tab_parent", sourceChatId: "cli_parent", displayName: "Parent", createdAt: t)
        let parent = UnifiedSession(
            id: "claude-cli:parent",
            title: "Parent",
            lastUsed: t,
            gitBranch: "main",
            messageCount: 2,
            projectName: "ripul",
            provider: "claude-cli",
            providerLabel: "Claude Code",
            model: "claude-opus-4-6",
            machineName: "Studio",
            machineId: "studio",
            matchKeys: ["claude-cli:parent", "cli_parent"],
            tags: [],
            startedBy: nil,
            runningOnHost: false,
            ripulSession: parentChat
        )
        let child = makeSession(
            id: "child",
            title: "Child Worker",
            lastUsed: t.addingTimeInterval(-10),
            startedBy: SessionStartedBy(agentId: "cli_parent", title: "Parent")
        )
        model.setUnifiedSessionsForTesting([parent, child])

        let inputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: [parent, child], revision: 1)
        adapter.prepareSync(inputs: inputs, callbacks: makeCallbacks())
        // Collapse parent so child is put away.
        XCTAssertTrue(adapter.handleHostAction("agents.rowAction", params: ["verb": .string("toggleFamily"), "id": .string(parent.id)]))

        XCTAssertTrue(adapter.watchedVisibleKeys.contains("tab_parent"), "Tab ID distinct from sourceChatId must be watched")
        XCTAssertTrue(adapter.watchedVisibleKeys.contains("cli_parent"))
        XCTAssertTrue(adapter.watchedVisibleKeys.contains("cli_child"), "Put-away child keys must stay watched so collapsed parent reflects child tools")

        // Child tool activity surfaces on collapsed parent's temporary leading icon.
        let childTool = AgentActivityEvent.toolStart(toolName: "Bash", toolId: "c1", toolLabel: "Bash", toolDetail: "swift test")
        bridge.sessionList.latestActivityByChatId["cli_child"] = childTool
        adapter.resyncNow()

        let parentRow = adapter.hostData["host:agents_rows"]?.first
        XCTAssertEqual(parentRow?["activeToolIcon"]?.stringValue, "terminal")
        XCTAssertEqual(parentRow?["activeToolKey"]?.stringValue, childTool.toolIconKey)
    }

    func testAgentsListAdapterSkipsColdSyncWhileHiddenAndSyncsWhenSeen() {
        let (adapter, model, bridge, cache) = makeFixture()
        let now = Date()
        let session = makeSession(id: "cold-1", title: "Cold Boot Chat", lastUsed: now)
        model.setUnifiedSessionsForTesting([session])

        var hiddenInputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: [session], revision: 1)
        hiddenInputs.isSeen = false

        // Cold boot behind Home: must not project sessions while hidden even when hostData is empty.
        adapter.prepareSync(inputs: hiddenInputs, callbacks: makeCallbacks())
        XCTAssertTrue(adapter.hostData.isEmpty)

        // Switching to Agents (`isSeen = true`) populates immediately.
        var shownInputs = hiddenInputs
        shownInputs.isSeen = true
        adapter.prepareSync(inputs: shownInputs, callbacks: makeCallbacks())
        XCTAssertFalse(adapter.hostData.isEmpty)
        XCTAssertEqual(adapter.hostData["host:agents_rows"]?.count, 1)
    }

    func testRecentSessionsAdapterSkipsRearrangeOnAgeTicksAndToolSwaps() {
        let suiteName = "RipulRecentSessionsCmsAdapterTests.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suiteName)
        let bridge = AgentBridge()
        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        let adapter = RipulRecentSessionsCmsAdapter()

        let baseTime = Date(timeIntervalSince1970: 1_797_860_000)
        let s1 = makeSession(id: "r1", title: "Session 1", lastUsed: baseTime.addingTimeInterval(-125))
        let s2 = makeSession(id: "r2", title: "Session 2", lastUsed: baseTime.addingTimeInterval(-600))
        model.setUnifiedSessionsForTesting([s1, s2])

        let rows1 = adapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 5, now: baseTime)
        XCTAssertEqual(rows1.count, 2)
        XCTAssertEqual(adapter.arrangeCountForTesting, 1)
        let initialTrailing = rows1.first?["trailing"]?.stringValue
        XCTAssertEqual(initialTrailing, "2m")

        // 15 seconds later: "2m" (125s -> 140s) and "10m" (600s -> 615s) are BOTH unchanged.
        // Tick must do zero work and must NOT bump revision or re-run SessionFamilies.arrange.
        let revBeforeNoOpTick = adapter.revision
        let changedNoOp = adapter.refreshRelativeTimeLabelsIfChanged(now: baseTime.addingTimeInterval(15))
        XCTAssertFalse(changedNoOp)
        XCTAssertEqual(adapter.revision, revBeforeNoOpTick)
        XCTAssertEqual(adapter.arrangeCountForTesting, 1)

        // 75 seconds later: "2m" -> "3m". Updates trailing label in-place without re-arranging families.
        let changedBucket = adapter.refreshRelativeTimeLabelsIfChanged(now: baseTime.addingTimeInterval(75))
        XCTAssertTrue(changedBucket)
        let rowsAfterTick = adapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 5, now: baseTime.addingTimeInterval(75))
        XCTAssertEqual(rowsAfterTick.first?["trailing"]?.stringValue, "3m")
        XCTAssertEqual(adapter.arrangeCountForTesting, 1, "Age tick must never re-run SessionFamilies.arrange")
    }

    func testActiveSimulatorEmitsBeforeTextTrailingIconForOwnRowAndCollapsedChild() {
        let (adapter, model, bridge, cache) = makeFixture()
        let now = Date(timeIntervalSince1970: 1_794_400_000)
        let iosSim = SessionActiveSimulator(platform: "ios", family: "iphone", name: "iPhone 17 Pro")
        let androidSim = SessionActiveSimulator(platform: "android", family: "android", name: "Pixel 9")

        let parent = makeSession(id: "sim-parent", title: "Parent Chat", lastUsed: now)
        let child = makeSession(
            id: "sim-child",
            title: "Child Worker",
            lastUsed: now.addingTimeInterval(-20),
            startedBy: SessionStartedBy(agentId: "cli_sim-parent", title: "Parent Chat"),
            activeSimulator: iosSim
        )
        let androidChat = makeSession(
            id: "sim-android",
            title: "Android Chat",
            lastUsed: now.addingTimeInterval(-5),
            activeSimulator: androidSim
        )
        model.setUnifiedSessionsForTesting([parent, child, androidChat])

        let inputs = makeInputs(bridge: bridge, model: model, cache: cache, sessions: [parent, child, androidChat], revision: 1)
        adapter.prepareSync(inputs: inputs, callbacks: makeCallbacks())

        let initialRows = adapter.hostData["host:agents_rows"] ?? []
        let androidRow = initialRows.first(where: { $0["title"]?.stringValue == "Android Chat" })
        let androidIcons = CmsRichListRow.trailingIcons(androidRow ?? [:], "trailingIcons")
        XCTAssertEqual(androidIcons.count, 1)
        XCTAssertEqual(androidIcons[0].icon, "candybarphone")
        XCTAssertEqual(androidIcons[0].color, "accent")
        XCTAssertEqual(androidIcons[0].placement, "beforeText")
        XCTAssertEqual(androidIcons[0].label, "Using Pixel 9 simulator")

        // When parent is expanded, parent has no simulator icon and child has the iPhone icon.
        let expandedParent = initialRows.first(where: { $0["title"]?.stringValue == "Parent Chat" })
        let expandedChild = initialRows.first(where: { $0["title"]?.stringValue == "Child Worker" })
        XCTAssertTrue(CmsRichListRow.trailingIcons(expandedParent ?? [:], "trailingIcons").isEmpty)
        let childIcons = CmsRichListRow.trailingIcons(expandedChild ?? [:], "trailingIcons")
        XCTAssertEqual(childIcons.first?.icon, "iphone")
        XCTAssertEqual(childIcons.first?.placement, "beforeText")

        // Collapsing parent puts child away -> parent surfaces child's active simulator icon.
        XCTAssertTrue(adapter.handleHostAction("agents.rowAction", params: ["verb": .string("toggleFamily"), "id": .string(parent.id)]))
        let collapsedParent = (adapter.hostData["host:agents_rows"] ?? []).first(where: { $0["title"]?.stringValue == "Parent Chat" })
        let parentIcons = CmsRichListRow.trailingIcons(collapsedParent ?? [:], "trailingIcons")
        XCTAssertEqual(parentIcons.first?.icon, "iphone")
        XCTAssertEqual(parentIcons.first?.placement, "beforeText")
        XCTAssertEqual(parentIcons.first?.label, "Using iPhone 17 Pro simulator")

        // Recent sessions adapter emits the same beforeText simulator icon.
        let recentAdapter = RipulRecentSessionsCmsAdapter()
        let recentRows = recentAdapter.buildRecentRows(model: model, bridge: bridge, cache: cache, limit: 5, now: now)
        let recentAndroid = recentRows.first(where: { $0["title"]?.stringValue == "Android Chat" })
        let recentIcons = CmsRichListRow.trailingIcons(recentAndroid ?? [:], "trailingIcons")
        XCTAssertEqual(recentIcons.first?.icon, "candybarphone")
        XCTAssertEqual(recentIcons.first?.placement, "beforeText")
    }

    func testSessionActiveSimulatorApplyMatchesWireKeysAndClearsReleasedLeases() {
        let now = Date()
        var rows = [
            RemoteSessionInfo(
                id: "claude-cli:11111111-2222-3333-4444-555555555555",
                sourceChatId: "11111111-2222-3333-4444-555555555555",
                displayName: "Row A",
                createdAt: now,
                lastModified: now,
                isRunning: true,
                projectName: "ripul",
                cwd: nil,
                gitBranch: "main",
                messageCount: 1,
                provider: "claude-cli",
                providerLabel: "Claude Code",
                model: "claude-opus-4-6",
                hostChatId: "cli_11111111-2222-3333-4444-555555555555",
                machineId: "studio"
            ),
        ]

        let acquired = SessionActiveSimulator.apply(
            wireMap: [
                "11111111-2222-3333-4444-555555555555": ["platform": "ios", "family": "ipad", "name": "iPad Pro"],
            ],
            to: &rows
        )
        XCTAssertTrue(acquired)
        XCTAssertEqual(rows[0].activeSimulator, SessionActiveSimulator(platform: "ios", family: "ipad", name: "iPad Pro"))
        XCTAssertEqual(rows[0].activeSimulator?.sfSymbol, "ipad")

        // Re-applying identical map is a no-op.
        XCTAssertFalse(SessionActiveSimulator.apply(
            wireMap: [
                "cli_11111111-2222-3333-4444-555555555555": ["platform": "ios", "family": "ipad", "name": "iPad Pro"],
            ],
            to: &rows
        ))

        // Empty map clears the active simulator.
        XCTAssertTrue(SessionActiveSimulator.apply(wireMap: [:], to: &rows))
        XCTAssertNil(rows[0].activeSimulator)
    }
}
