import SwiftUI
import XCTest
@testable import RipulAgent

/// Ranking, tie-breaking, case normalization, toggle rules, and single-row
/// header layout for the session list's top-5 quick-filter tag lozenges.
@available(macOS 26.0, *)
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

    func testToggleSelectionActivatesSwitchesAndClearsCaseInsensitively() {
        XCTAssertEqual(SessionQuickTagFilters.toggledSelection(tapped: "ios", current: nil), "ios")
        XCTAssertEqual(SessionQuickTagFilters.toggledSelection(tapped: "bug", current: "ios"), "bug")
        XCTAssertNil(SessionQuickTagFilters.toggledSelection(tapped: "ios", current: "ios"))
        XCTAssertNil(SessionQuickTagFilters.toggledSelection(tapped: "iOS", current: "ios"))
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

    #if os(macOS)
    @MainActor
    func testSessionsHeaderStaysSingleRowAcrossWidthsAndTagCounts() throws {
        _ = NSApplication.shared

        func measureHeaderHeight(
            width: CGFloat,
            tags: [String],
            activeTag: String?,
            isApplyingToSelection: Bool = false,
            appliedToAllSelectedTags: Set<String> = []
        ) -> CGFloat {
            let panel = GlassSectionPanel(
                title: "Sessions",
                isExpanded: .constant(true),
                collapsible: false,
                titleAccessory: {
                    SessionsHeaderLozenges(
                        needsAnswerOnly: .constant(false),
                        topTags: tags,
                        activeTag: activeTag,
                        isApplyingToSelection: isApplyingToSelection,
                        appliedToAllSelectedTags: appliedToAllSelectedTags,
                        onTapTag: { _ in }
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
            let fiveApplyMode = measureHeaderHeight(
                width: width,
                tags: fiveTags,
                activeTag: nil,
                isApplyingToSelection: true,
                appliedToAllSelectedTags: ["ios"]
            )

            XCTAssertEqual(twoTags, baseline, accuracy: 2, "2 tags should keep single-row header height at width \(width)")
            XCTAssertEqual(fiveUnselected, baseline, accuracy: 2, "5 tags should keep single-row header height at width \(width)")
            XCTAssertEqual(fiveSelected, baseline, accuracy: 2, "selecting a tag should keep single-row header height at width \(width)")
            XCTAssertEqual(fiveApplyMode, baseline, accuracy: 2, "select-mode apply pills should keep single-row header height at width \(width)")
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
    #endif
}
