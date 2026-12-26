import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

/// Ranking, tie-breaking, case normalization, toggle rules, and single-row
/// header layout for the agents list's top-5 quick-filter tag tabs.
@available(iOS 26.0, macOS 26.0, *)
final class SessionQuickTagFiltersTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_764_000_000)

    private func session(_ id: String, offsetMinutes: Double = 0, tags: [String]) -> UnifiedSession {
        UnifiedSession(
            id: id,
            title: id,
            lastUsed: baseDate.addingTimeInterval(offsetMinutes * 60),
            gitBranch: nil,
            messageCount: nil,
            projectName: nil,
            provider: nil,
            providerLabel: nil,
            machineName: nil,
            tags: tags,
            ripulSession: nil
        )
    }

    func testEmptyAndUntaggedSessionsProduceNoQuickFilters() {
        XCTAssertEqual(SessionQuickTagFilters.topTags(in: []), [])
        XCTAssertEqual(SessionQuickTagFilters.topTags(in: [
            session("a", tags: []),
            session("b", tags: ["plan:abc", "   ", ""]),
        ]), [])
    }

    func testSelectsTopFiveMostCommonUserTagsBySessionCount() {
        let sessions = [
            session("1", offsetMinutes: 1, tags: ["ios", "bug", "perf", "wac", "cms", "rare"]),
            session("2", offsetMinutes: 2, tags: ["ios", "bug", "perf", "wac", "cms"]),
            session("3", offsetMinutes: 3, tags: ["ios", "bug", "perf", "wac"]),
            session("4", offsetMinutes: 4, tags: ["ios", "bug", "perf"]),
            session("5", offsetMinutes: 5, tags: ["ios", "bug"]),
            session("6", offsetMinutes: 6, tags: ["ios"]),
            // Newer session with a single-occurrence tag must not beat more common tags.
            session("7", offsetMinutes: 99, tags: ["newest-once", "plan:hidden"]),
        ]

        XCTAssertEqual(
            SessionQuickTagFilters.topTags(in: sessions),
            ["ios", "bug", "perf", "wac", "cms"]
        )
    }

    func testReturnsAllTagsWhenFewerThanFiveExist() {
        let sessions = [
            session("1", offsetMinutes: 1, tags: ["alpha"]),
            session("2", offsetMinutes: 2, tags: ["beta", "alpha"]),
        ]
        XCTAssertEqual(SessionQuickTagFilters.topTags(in: sessions), ["alpha", "beta"])
    }

    func testBreaksCountTiesByMostRecentSessionThenAlphabetically() {
        let sessions = [
            session("1", offsetMinutes: 10, tags: ["zeta", "alpha"]),
            session("2", offsetMinutes: 20, tags: ["beta"]),
            session("3", offsetMinutes: 30, tags: ["gamma"]),
            session("4", offsetMinutes: 10, tags: ["zeta", "alpha"]),
            session("5", offsetMinutes: 20, tags: ["beta"]),
            session("6", offsetMinutes: 30, tags: ["gamma"]),
        ]
        // All four appear in 2 sessions:
        // gamma (t=30) > beta (t=20) > alpha (t=10, alphabetical before zeta) > zeta (t=10)
        XCTAssertEqual(
            SessionQuickTagFilters.topTags(in: sessions),
            ["gamma", "beta", "alpha", "zeta"]
        )
    }

    func testIgnoresInternalTagsAndDedupesPerSessionAndCase() {
        let sessions = [
            session("1", offsetMinutes: 1, tags: ["plan:p1", "iOS", "ios", "IOS"]),
            session("2", offsetMinutes: 2, tags: ["plan:p1", "iOS"]),
            session("3", offsetMinutes: 3, tags: ["plan:p1", "ios"]),
            session("4", offsetMinutes: 4, tags: ["bug"]),
            session("5", offsetMinutes: 5, tags: ["bug"]),
        ]
        // "iOS"/"ios" appears on 3 distinct sessions (not 5), with "iOS" most common (2 vs 1).
        XCTAssertEqual(SessionQuickTagFilters.topTags(in: sessions), ["iOS", "bug"])
    }

    func testVariantSpellingTieBreaksByMostRecentSession() {
        let sessions = [
            session("1", offsetMinutes: 1, tags: ["wac"]),
            session("2", offsetMinutes: 50, tags: ["WAC"]),
        ]
        XCTAssertEqual(SessionQuickTagFilters.topTags(in: sessions), ["WAC"])
    }

    func testLabelUsesPlainTagNameWithoutHashPrefix() {
        XCTAssertEqual(SessionQuickTagFilters.label(for: "ios"), "ios")
        XCTAssertEqual(SessionQuickTagFilters.label(for: "wac"), "wac")
    }

    func testTabTagsAndSelectionIndexMapAllTopTagsAndOutOfBandActiveTag() {
        XCTAssertEqual(SessionQuickTagFilters.tabTags(topTags: [], activeTag: nil), [])
        XCTAssertEqual(SessionQuickTagFilters.tabTitles(topTags: [], activeTag: nil), [])

        let top = ["ripul", "wac", "ios"]
        XCTAssertEqual(SessionQuickTagFilters.tabTags(topTags: top, activeTag: nil), top)
        XCTAssertEqual(SessionQuickTagFilters.tabTitles(topTags: top, activeTag: nil), ["All", "ripul", "wac", "ios"])
        XCTAssertEqual(SessionQuickTagFilters.selectedTabIndex(activeTag: nil, in: top), 0)
        XCTAssertEqual(SessionQuickTagFilters.selectedTabIndex(activeTag: "wac", in: top), 2)
        XCTAssertEqual(SessionQuickTagFilters.selectedTabIndex(activeTag: "IOS", in: top), 3)
        XCTAssertEqual(SessionQuickTagFilters.selectedTabIndex(activeTag: "unknown", in: top), 0)

        // Active tag outside the top list is appended so the tabs reflect the active filter.
        let withExtra = SessionQuickTagFilters.tabTags(topTags: top, activeTag: "urgent")
        XCTAssertEqual(withExtra, ["ripul", "wac", "ios", "urgent"])
        XCTAssertEqual(SessionQuickTagFilters.tabTitles(topTags: top, activeTag: "urgent"), ["All", "ripul", "wac", "ios", "urgent"])
        XCTAssertEqual(SessionQuickTagFilters.selectedTabIndex(activeTag: "urgent", in: withExtra), 4)

        // Even with no top tags, an active tag from the filter menu gets an All | <tag> bar.
        XCTAssertEqual(SessionQuickTagFilters.tabTitles(topTags: [], activeTag: "legacy"), ["All", "legacy"])

        // Selecting index 0 clears the filter ("All"); positive indices return the matching tag.
        XCTAssertNil(SessionQuickTagFilters.tagFilter(forTabIndex: 0, in: top))
        XCTAssertEqual(SessionQuickTagFilters.tagFilter(forTabIndex: 1, in: top), "ripul")
        XCTAssertEqual(SessionQuickTagFilters.tagFilter(forTabIndex: 3, in: top), "ios")
        XCTAssertNil(SessionQuickTagFilters.tagFilter(forTabIndex: 99, in: top))
        XCTAssertNil(SessionQuickTagFilters.tagFilter(forTabIndex: -1, in: top))
    }

    func testToggleSelectionActivatesSwitchesAndClearsCaseInsensitively() {
        XCTAssertEqual(SessionQuickTagFilters.toggledSelection(tapped: "ios", current: nil), "ios")
        XCTAssertEqual(SessionQuickTagFilters.toggledSelection(tapped: "bug", current: "ios"), "bug")
        XCTAssertNil(SessionQuickTagFilters.toggledSelection(tapped: "ios", current: "ios"))
        XCTAssertNil(SessionQuickTagFilters.toggledSelection(tapped: "iOS", current: "ios"))
    }

    func testInitialTagsForNewChatFollowsSelectedTagTabAndDropsAllOrInternal() {
        XCTAssertEqual(SessionQuickTagFilters.initialTagsForNewChat(activeTag: nil), [])
        XCTAssertEqual(SessionQuickTagFilters.initialTagsForNewChat(activeTag: ""), [])
        XCTAssertEqual(SessionQuickTagFilters.initialTagsForNewChat(activeTag: "   "), [])
        XCTAssertEqual(SessionQuickTagFilters.initialTagsForNewChat(activeTag: "plan:abc"), [])
        XCTAssertEqual(SessionQuickTagFilters.initialTagsForNewChat(activeTag: "ios"), ["ios"])
        XCTAssertEqual(SessionQuickTagFilters.initialTagsForNewChat(activeTag: "  WAC  "), ["WAC"])
    }

    @MainActor
    func testSessionListModelTracksActiveTagFilterAndAppliesOptimisticTags() {
        let suite = "io.ripul.tests.activeTagNewChat.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let bridge = AgentBridge()
        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)

        XCTAssertNil(model.activeTagFilter)
        XCTAssertEqual(model.newChatTagsForActiveFilter, [])

        model.activeTagFilter = "ios"
        XCTAssertEqual(model.newChatTagsForActiveFilter, ["ios"])

        model.activeTagFilter = "plan:hidden"
        XCTAssertEqual(model.newChatTagsForActiveFilter, [])

        model.activeTagFilter = nil
        XCTAssertEqual(model.newChatTagsForActiveFilter, [])

        // Optimistic tag updates populate allKnownTags and preserve internal tags while normalizing cli_ keys.
        model.applyOptimisticTags(["  ios  ", "IOS", "plan:keep"], for: "cli_11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(model.allKnownTags, ["ios"])

        model.applyOptimisticTags([], for: "cli_11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(model.allKnownTags, [])
    }

    @MainActor
    func testSessionListModelReloadsFactsWhenSessionsReadyArrivesAndRetriesNilService() async throws {
        let suite = "io.ripul.tests.factsReady.\(UUID().uuidString)"
        let cache = UserDefaultsSessionCache(suiteName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let bridge = AgentBridge()
        let model = RipulSessionListModel(bridge: bridge, tokenProvider: { nil }, cache: cache)
        model.factsRetryDelaysNs = [30_000_000, 30_000_000]

        var availableFacts: (tags: [String: [String]], placedUnder: [String: String], icons: [String: String]?, pins: [String: Bool]?)? = nil
        var calls = 0
        model.fetchSessionListFactsOverride = {
            calls += 1
            return availableFacts
        }

        // Visible before web bridge connects: initial facts fetch sees nil and stays dirty.
        model.setListVisible(true)
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(model.allKnownTags, [])
        XCTAssertGreaterThanOrEqual(calls, 1)

        // Web bridge finishes booting and delivers sessions:ready while still on the same screen.
        availableFacts = (
            tags: ["11111111-1111-1111-1111-111111111111": ["wac", "ripul"]],
            placedUnder: [:],
            icons: nil,
            pins: nil
        )
        bridge.isSessionsReady = true

        for _ in 0..<20 where model.allKnownTags.isEmpty {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(model.allKnownTags, ["ripul", "wac"])

        // Also verify bounded retry when getSessionListFacts() returns nil once right after auth
        // while the web metadata service finishes mounting.
        let retrySuite = "io.ripul.tests.factsRetry.\(UUID().uuidString)"
        let retryCache = UserDefaultsSessionCache(suiteName: retrySuite)
        defer { UserDefaults.standard.removePersistentDomain(forName: retrySuite) }
        let retryBridge = AgentBridge()
        retryBridge.isSessionsReady = true
        let retryModel = RipulSessionListModel(bridge: retryBridge, tokenProvider: { nil }, cache: retryCache)
        retryModel.factsRetryDelaysNs = [30_000_000, 30_000_000]
        var attempt = 0
        retryModel.fetchSessionListFactsOverride = {
            attempt += 1
            if attempt < 2 { return nil }
            return (tags: ["22222222-2222-2222-2222-222222222222": ["cms"]], placedUnder: [:], icons: nil, pins: nil)
        }
        retryModel.setListVisible(true)
        for _ in 0..<20 where retryModel.allKnownTags.isEmpty {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertEqual(attempt, 2)
        XCTAssertEqual(retryModel.allKnownTags, ["cms"])
    }

    func testActionForTapAppliesTagWhenRowsAreSelectedOtherwiseFilters() {
        XCTAssertEqual(
            SessionQuickTagFilters.actionForTap(tag: "ios", currentFilter: nil, hasSelectedSessions: false, canApplyTags: true),
            .setFilter("ios")
        )
        XCTAssertEqual(
            SessionQuickTagFilters.actionForTap(tag: "ios", currentFilter: "ios", hasSelectedSessions: false, canApplyTags: true),
            .setFilter(nil)
        )
        XCTAssertEqual(
            SessionQuickTagFilters.actionForTap(tag: "ios", currentFilter: nil, hasSelectedSessions: true, canApplyTags: true),
            .applyToSelected("ios")
        )
        // Even when the same tag is already the active filter, tapping with selected rows applies it instead of clearing the filter.
        XCTAssertEqual(
            SessionQuickTagFilters.actionForTap(tag: "ios", currentFilter: "ios", hasSelectedSessions: true, canApplyTags: true),
            .applyToSelected("ios")
        )
        // Without cloud tagging enabled, taps stay filters.
        XCTAssertEqual(
            SessionQuickTagFilters.actionForTap(tag: "ios", currentFilter: nil, hasSelectedSessions: true, canApplyTags: false),
            .setFilter("ios")
        )
    }

    func testSessionsToTagFromDragPayloadResolvesSingleAndMultiRowPayloadsAndRejectsPlainText() {
        let a = session("claude-cli:a", offsetMinutes: 1, tags: [])
        let b = session("claude-cli:b", offsetMinutes: 2, tags: ["ios"])
        let c = session("claude-cli:c", offsetMinutes: 3, tags: [])
        let all = [a, b, c]

        let single = SessionFamilies.dragPayload(for: b)
        XCTAssertEqual(SessionQuickTagFilters.sessionsToTag(fromDragPayload: single, in: all).map(\.id), [b.id])

        let multi = SessionFamilies.dragPayload(for: [c, a])
        XCTAssertEqual(SessionQuickTagFilters.sessionsToTag(fromDragPayload: multi, in: all).map(\.id), [c.id, a.id])

        let withUnknown = "\(SessionFamilies.dragPayload(for: a))\nripul-session:missing"
        XCTAssertEqual(SessionQuickTagFilters.sessionsToTag(fromDragPayload: withUnknown, in: all).map(\.id), [a.id])

        XCTAssertTrue(SessionQuickTagFilters.sessionsToTag(fromDragPayload: "just some text", in: all).isEmpty)
        XCTAssertTrue(SessionQuickTagFilters.sessionsToTag(fromDragPayload: "", in: all).isEmpty)
    }

    func testDragDropTargetStateProtectsAdjacentPillTransitionsAndDimsSiblings() {
        var state = SessionQuickTagFilters.DragDropTargetState()
        XCTAssertNil(state.targetedTag)
        XCTAssertFalse(state.isTargeted("ripul"))
        XCTAssertFalse(state.isDimmed("ripul", isDragTargetMode: true))

        // Hovering "ripul" targets it and dims sibling pills while in drag mode.
        state.enter("ripul")
        XCTAssertTrue(state.isTargeted("ripul"))
        XCTAssertFalse(state.isDimmed("ripul", isDragTargetMode: true))
        XCTAssertFalse(state.isTargeted("wac"))
        XCTAssertTrue(state.isDimmed("wac", isDragTargetMode: true))
        XCTAssertFalse(state.isDimmed("wac", isDragTargetMode: false))

        // Sliding directly onto "wac" before "ripul" reports exit keeps "wac" active.
        state.enter("wac")
        state.exit("ripul")
        XCTAssertEqual(state.targetedTag, "wac")
        XCTAssertTrue(state.isTargeted("wac"))
        XCTAssertFalse(state.isDimmed("wac", isDragTargetMode: true))
        XCTAssertTrue(state.isDimmed("ripul", isDragTargetMode: true))

        // Leaving "wac" clears the target and restores sibling pills.
        state.exit("wac")
        XCTAssertNil(state.targetedTag)
        XCTAssertFalse(state.isDimmed("ripul", isDragTargetMode: true))
        XCTAssertFalse(state.isDimmed("wac", isDragTargetMode: true))

        // Reset clears any active target when a drag ends abruptly.
        state.enter("ios")
        state.reset()
        XCTAssertNil(state.targetedTag)
    }

    func testTrailingCompactLayoutCollapsesUnderPressureWithoutOscillating() {
        // Order A: tabs widen before the trailing button reports its smaller circle width.
        var layoutA = SessionsTrailingCompactLayout()
        XCTAssertFalse(layoutA.updateTrailingWidth(82, canCompact: true))
        XCTAssertFalse(layoutA.isCompact)
        // Shared budget = 264 + 82 = 346; required = 277 + 82 = 359 > 347 -> collapse.
        XCTAssertTrue(layoutA.updateTabs(viewportWidth: 264, naturalWidth: 277))
        XCTAssertTrue(layoutA.isCompact)
        XCTAssertEqual(layoutA.pendingTransition, .collapsing)
        // Tabs now widen to 315 while trailing is still reporting stale 82 -> must NOT bounce back.
        XCTAssertFalse(layoutA.updateTabs(viewportWidth: 315, naturalWidth: 277))
        XCTAssertTrue(layoutA.isCompact)
        // Trailing button confirms its shrunk 31pt circle width -> settles compact.
        XCTAssertFalse(layoutA.updateTrailingWidth(31, canCompact: true))
        XCTAssertNil(layoutA.pendingTransition)
        XCTAssertTrue(layoutA.isCompact)
        XCTAssertFalse(layoutA.updateTabs(viewportWidth: 315, naturalWidth: 277))
        XCTAssertTrue(layoutA.isCompact)

        // Order B: trailing button reports shrunk width before tabs widen.
        var layoutB = SessionsTrailingCompactLayout()
        XCTAssertFalse(layoutB.updateTrailingWidth(82, canCompact: true))
        XCTAssertTrue(layoutB.updateTabs(viewportWidth: 264, naturalWidth: 277))
        XCTAssertFalse(layoutB.updateTrailingWidth(31, canCompact: true))
        XCTAssertNil(layoutB.pendingTransition)
        XCTAssertFalse(layoutB.updateTabs(viewportWidth: 315, naturalWidth: 277))
        XCTAssertTrue(layoutB.isCompact)

        // Hysteresis: budget 361 (330 + 31) is within the 4pt hysteresis band (359 > 357), stays compact.
        XCTAssertFalse(layoutB.updateTabs(viewportWidth: 330, naturalWidth: 277))
        XCTAssertTrue(layoutB.isCompact)

        // Unfolding / widening to budget 365 (334 + 31): 359 <= 361 -> re-expands cleanly.
        XCTAssertTrue(layoutB.updateTabs(viewportWidth: 334, naturalWidth: 277))
        XCTAssertFalse(layoutB.isCompact)
        XCTAssertEqual(layoutB.pendingTransition, .expanding)
        // Tabs narrow back to 283 before Select reports 82 -> stays expanded.
        XCTAssertFalse(layoutB.updateTabs(viewportWidth: 283, naturalWidth: 277))
        XCTAssertFalse(layoutB.isCompact)
        XCTAssertFalse(layoutB.updateTrailingWidth(82, canCompact: true))
        XCTAssertNil(layoutB.pendingTransition)
        XCTAssertFalse(layoutB.isCompact)

        // Order B on expand: trailing reports 82 before tabs narrow to 283 -> stays expanded.
        XCTAssertTrue(layoutA.updateTabs(viewportWidth: 334, naturalWidth: 277))
        XCTAssertFalse(layoutA.isCompact)
        XCTAssertFalse(layoutA.updateTrailingWidth(82, canCompact: true))
        XCTAssertFalse(layoutA.updateTabs(viewportWidth: 283, naturalWidth: 277))
        XCTAssertFalse(layoutA.isCompact)

        // Clearing tabs while compact restores expanded Select and guards until 82pt arrives.
        XCTAssertTrue(layoutA.updateTabs(viewportWidth: 264, naturalWidth: 277))
        XCTAssertFalse(layoutA.updateTrailingWidth(31, canCompact: true))
        XCTAssertTrue(layoutA.isCompact)
        XCTAssertTrue(layoutA.resetTabs())
        XCTAssertFalse(layoutA.isCompact)
        XCTAssertEqual(layoutA.pendingTransition, .expanding)
        XCTAssertFalse(layoutA.updateTrailingWidth(82, canCompact: true))
        XCTAssertNil(layoutA.pendingTransition)

        // A trailing button without an icon (canCompact == false) never collapses.
        var nonCompactable = SessionsTrailingCompactLayout()
        XCTAssertFalse(nonCompactable.updateTrailingWidth(82, canCompact: false))
        XCTAssertFalse(nonCompactable.updateTabs(viewportWidth: 120, naturalWidth: 300))
        XCTAssertFalse(nonCompactable.isCompact)
    }

    #if os(macOS)
    @MainActor
    func testSessionsHeaderStaysSingleRowAcrossWidthsAndTagCounts() throws {
        _ = NSApplication.shared

        func measureHeaderHeight(
            title: String = "",
            width: CGFloat,
            tags: [String],
            activeTag: String?,
            isApplyingToSelection: Bool = false,
            appliedToAllSelectedTags: Set<String> = []
        ) -> CGFloat {
            let panel = GlassSectionPanel(
                title: title,
                isExpanded: .constant(true),
                collapsible: false,
                titleAccessory: {
                    SessionsHeaderLozenges(
                        topTags: tags,
                        activeTag: activeTag,
                        isApplyingToSelection: isApplyingToSelection,
                        appliedToAllSelectedTags: appliedToAllSelectedTags,
                        onSelectTagFilter: { _ in },
                        onApplyTag: { _ in }
                    )
                },
                trailing: {
                    GlassSelectButton(isSelecting: isApplyingToSelection) {}
                }
            ) {
                EmptyView()
            }
            .frame(width: width)
            let host = NSHostingView(rootView: panel)
            host.frame = CGRect(x: 0, y: 0, width: width, height: 200)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }

        let fiveTags = ["ios", "bug", "performance", "notifications", "a-very-long-tag-name-that-should-truncate-cleanly"]
        for width: CGFloat in [350, 374, 424, 600] {
            let baseline = measureHeaderHeight(width: width, tags: [], activeTag: nil)
            let twoTags = measureHeaderHeight(width: width, tags: ["ios", "bug"], activeTag: nil)
            let fiveUnselected = measureHeaderHeight(width: width, tags: fiveTags, activeTag: nil)
            let fiveSelected = measureHeaderHeight(width: width, tags: fiveTags, activeTag: "ios")
            let fiveWithDuoTitle = measureHeaderHeight(title: "Agents", width: width, tags: fiveTags, activeTag: "ios")
            let fiveApplyMode = measureHeaderHeight(
                width: width,
                tags: fiveTags,
                activeTag: nil,
                isApplyingToSelection: true,
                appliedToAllSelectedTags: ["ios"]
            )

            XCTAssertEqual(twoTags, fiveUnselected, accuracy: 2, "2 and 5 tag tabs should keep the same single-row header height at width \(width)")
            XCTAssertEqual(fiveSelected, fiveUnselected, accuracy: 2, "selecting a tag tab should keep single-row header height at width \(width)")
            XCTAssertEqual(fiveWithDuoTitle, fiveUnselected, accuracy: 2, "closed Duo Agents title + tabs should keep single-row header height at width \(width)")
            XCTAssertLessThanOrEqual(fiveUnselected, baseline + 16, "native segmented tag tabs should stay a compact single row at width \(width)")
            XCTAssertEqual(fiveApplyMode, baseline, accuracy: 6, "select-mode apply pills should keep single-row header height at width \(width)")
        }
    }

    @MainActor
    func testTagChipStaysTightForShortTagsAndCapsVeryLongTags() {
        _ = NSApplication.shared

        func chipSize(tag: String, selected: Bool, applying: Bool = false, alreadyApplied: Bool = false) -> CGSize {
            let view = SessionTagQuickFilterChip(
                tag: tag,
                isSelected: selected,
                isApplyingToSelection: applying,
                alreadyOnAllSelected: alreadyApplied
            ) {}
                .fixedSize()
            let host = NSHostingView(rootView: view)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }

        let shortUnselected = chipSize(tag: "ios", selected: false)
        let shortSelected = chipSize(tag: "ios", selected: true)
        let shortApplying = chipSize(tag: "ios", selected: false, applying: true)
        let shortApplied = chipSize(tag: "ios", selected: false, applying: true, alreadyApplied: true)
        let longChip = chipSize(tag: "this-is-a-very-long-forty-character-tag!", selected: false)

        XCTAssertLessThan(shortUnselected.width, 70, "Short tag chip should stay compact, not stretch to maxWidth")
        XCTAssertLessThanOrEqual(longChip.width, 160, "Very long tag chip should cap its width cleanly")
        XCTAssertEqual(shortUnselected.height, shortSelected.height, accuracy: 1, "Selected and unselected chips must match height")
        XCTAssertEqual(shortUnselected.height, shortApplying.height, accuracy: 1, "Apply-mode chip must match height")
        XCTAssertEqual(shortUnselected.height, shortApplied.height, accuracy: 1, "Already-applied chip must match height")

        // Drag-target mode enlarges the pill into a generous drop target.
        let dragView = SessionTagQuickFilterChip(
            tag: "ios",
            isSelected: false,
            isDragTarget: true,
            onDropPayload: { _ in }
        ) {}
            .fixedSize()
        let dragHost = NSHostingView(rootView: dragView)
        dragHost.layoutSubtreeIfNeeded()
        let dragSize = dragHost.fittingSize
        XCTAssertGreaterThanOrEqual(dragSize.height, shortUnselected.height + 10, "Drag-target tag pill should enlarge vertically")
        XCTAssertGreaterThan(dragSize.width, shortUnselected.width + 10, "Drag-target tag pill should enlarge horizontally")

        // Active drop-targeted and dimmed sibling states keep the same layout bounds so
        // hovering never jitters adjacent pill hit rects.
        let targetedHost = NSHostingView(
            rootView: SessionTagQuickFilterChip(
                tag: "ios",
                isSelected: false,
                isDragTarget: true,
                isDropTargeted: true,
                onDropPayload: { _ in }
            ) {}.fixedSize()
        )
        targetedHost.layoutSubtreeIfNeeded()
        let dimmedHost = NSHostingView(
            rootView: SessionTagQuickFilterChip(
                tag: "ios",
                isSelected: false,
                isDragTarget: true,
                isDimmedForDrag: true,
                onDropPayload: { _ in }
            ) {}.fixedSize()
        )
        dimmedHost.layoutSubtreeIfNeeded()
        XCTAssertEqual(targetedHost.fittingSize.width, dragSize.width, accuracy: 2)
        XCTAssertEqual(targetedHost.fittingSize.height, dragSize.height, accuracy: 2)
        XCTAssertEqual(dimmedHost.fittingSize.width, dragSize.width, accuracy: 2)
        XCTAssertEqual(dimmedHost.fittingSize.height, dragSize.height, accuracy: 2)
    }

    @MainActor
    func testGlassSelectButtonMatchesRequestedTabBarHeight() {
        _ = NSApplication.shared
        let matched = NSHostingView(rootView: GlassSelectButton(isSelecting: false, height: 36) {}.fixedSize())
        matched.layoutSubtreeIfNeeded()
        XCTAssertEqual(matched.fittingSize.height, 36, accuracy: 0.5)

        let compact = NSHostingView(rootView: GlassSelectButton(isSelecting: false) {}.fixedSize())
        compact.layoutSubtreeIfNeeded()
        XCTAssertLessThan(compact.fittingSize.height, 32)
    }
    #endif

    #if os(iOS)
    @MainActor
    private func mountInWindow<V: View>(_ view: V, size: CGSize) -> (UIWindow, UIHostingController<V>) {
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
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (window, host)
    }

    @MainActor
    func testIOSTagTabsRenderNativeSegmentedControlWithContentWidthsAndSelection() throws {
        var selectedFilter: String? = nil
        let tags = ["ios", "bug", "wac", "a-very-long-tag-name-that-should-truncate-cleanly"]

        let panel = GlassSectionPanel(
            title: "",
            isExpanded: .constant(true),
            collapsible: false,
            titleAccessory: {
                SessionsHeaderLozenges(
                    topTags: tags,
                    activeTag: nil,
                    onSelectTagFilter: { selectedFilter = $0 },
                    onApplyTag: { _ in }
                )
            },
            trailing: {
                GlassSelectButton(isSelecting: false) {}
            }
        ) {
            EmptyView()
        }

        let (window, host) = mountInWindow(panel, size: CGSize(width: 390, height: 120))
        defer { window.isHidden = true; window.rootViewController = nil }

        func findSegmented(in view: UIView) -> UISegmentedControl? {
            if let seg = view as? UISegmentedControl { return seg }
            for child in view.subviews {
                if let found = findSegmented(in: child) { return found }
            }
            return nil
        }

        let segmented = try XCTUnwrap(findSegmented(in: host.view), "Expected native UISegmentedControl for tag filter tabs")
        XCTAssertTrue(segmented.apportionsSegmentWidthsByContent)
        XCTAssertEqual(segmented.numberOfSegments, 5)
        XCTAssertEqual(segmented.titleForSegment(at: 0), "All")
        XCTAssertEqual(segmented.titleForSegment(at: 1), "ios")
        XCTAssertEqual(segmented.titleForSegment(at: 2), "bug")
        XCTAssertEqual(segmented.titleForSegment(at: 3), "wac")
        XCTAssertEqual(segmented.titleForSegment(at: 4), "a-very-long-tag-name-that-should-truncate-cleanly")
        XCTAssertEqual(segmented.selectedSegmentIndex, 0)
        // Very long tag is capped while short tags stay auto-apportioned (0).
        XCTAssertEqual(segmented.widthForSegment(at: 0), 0)
        XCTAssertEqual(segmented.widthForSegment(at: 1), 0)
        XCTAssertEqual(segmented.widthForSegment(at: 4), SessionTagSegmentedControl.maxSegmentWidth)
        // Content-apportioned total width stays far below 5 * 140pt (700pt).
        let fitted = segmented.sizeThatFits(.zero)
        XCTAssertGreaterThan(fitted.width, 150)
        XCTAssertLessThan(fitted.width, 460)
        XCTAssertGreaterThan(fitted.height, 24)
        XCTAssertLessThan(fitted.height, 48)

        // Selecting a tag fires onSelectTagFilter with that tag; selecting All clears it.
        segmented.selectedSegmentIndex = 2
        segmented.sendActions(for: .valueChanged)
        XCTAssertEqual(selectedFilter, "bug")

        segmented.selectedSegmentIndex = 0
        segmented.sendActions(for: .valueChanged)
        XCTAssertNil(selectedFilter)

        // Short tag sets expand to fill the available horizontal width up to Select.
        let (wideWindow, wideHost) = mountInWindow(
            SessionTagFilterTabs(
                tabTags: ["ios", "bug", "wac"],
                activeTag: nil,
                availableWidth: 420,
                onSelectTagFilter: { _ in }
            ),
            size: CGSize(width: 420, height: 60)
        )
        defer { wideWindow.isHidden = true; wideWindow.rootViewController = nil }
        let wideSegmented = try XCTUnwrap(findSegmented(in: wideHost.view))
        XCTAssertEqual(wideSegmented.bounds.width, 420, accuracy: 2)
    }

    @MainActor
    func testIOSTagTabsApplyCapsuleClipOnlyWhileOverflowingAndAllowControlDragScroll() throws {
        let (window, host) = mountInWindow(
            SessionTagFilterTabs(
                tabTags: ["wac", "3.1", "ripul", "cms", "ios"],
                activeTag: nil,
                onSelectTagFilter: { _ in }
            ),
            size: CGSize(width: 150, height: 48)
        )
        defer { window.isHidden = true; window.rootViewController = nil }

        func findTabsScrollView(in view: UIView) -> SessionTagSegmentedScrollView? {
            if let sv = view as? SessionTagSegmentedScrollView { return sv }
            for child in view.subviews {
                if let found = findTabsScrollView(in: child) { return found }
            }
            return nil
        }

        // Narrow closed Duo viewport: overflows, scrolls, cancels control drag touches, clips as Capsule.
        let scrollView = try XCTUnwrap(findTabsScrollView(in: host.view))
        XCTAssertTrue(scrollView.isScrollEnabled)
        XCTAssertTrue(scrollView.clipsToBounds)
        XCTAssertEqual(scrollView.layer.cornerCurve, .continuous)
        XCTAssertEqual(scrollView.layer.cornerRadius, scrollView.bounds.height / 2, accuracy: 0.5)
        XCTAssertGreaterThan(scrollView.control.bounds.width, 150)
        XCTAssertTrue(scrollView.touchesShouldCancel(in: scrollView.control))

        // Scroll right, then widen (simulating unfolding Duo): offset clamps to 0 and capsule clip turns off.
        scrollView.contentOffset = CGPoint(x: 40, y: 0)
        window.frame = CGRect(x: 0, y: 0, width: 460, height: 48)
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        XCTAssertFalse(scrollView.isScrollEnabled)
        XCTAssertFalse(scrollView.clipsToBounds)
        XCTAssertEqual(scrollView.layer.cornerRadius, 0, accuracy: 0.25)
        XCTAssertEqual(scrollView.contentOffset.x, 0, accuracy: 0.5)
        XCTAssertEqual(scrollView.control.bounds.width, 460, accuracy: 2)
    }
    #endif
}
