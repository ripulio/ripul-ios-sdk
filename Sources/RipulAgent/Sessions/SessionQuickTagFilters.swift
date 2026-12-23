import CoreGraphics
import Foundation

/// Chooses the agents list's quick-filter tag tabs: the top N most common
/// user-visible tags across the list.
enum SessionQuickTagFilters {
    static let maxTags = 5
    static let allTabTitle = "All"

    /// Top `limit` user tags ranked by how many distinct sessions in `sessions`
    /// carry each tag (case-insensitively grouped), breaking ties by the most
    /// recently active session carrying the tag, then alphabetically.
    ///
    /// - Internal tags (`plan:...`) and empty/whitespace-only tags are ignored.
    /// - Duplicate tags on the same session only count once.
    /// - When multiple casings exist for the same tag (e.g. `"iOS"` and `"ios"`),
    ///   the most common spelling wins (tie-broken by most recent session, then
    ///   lexicographically), guaranteeing the returned label comes directly from
    ///   the session list's tags.
    static func topTags(in sessions: [UnifiedSession], limit: Int = maxTags) -> [String] {
        guard limit > 0, !sessions.isEmpty else { return [] }

        struct VariantStats {
            var count: Int = 0
            var latest: Date = .distantPast
        }

        struct TagStats {
            var sessionCount: Int = 0
            var latest: Date = .distantPast
            var variants: [String: VariantStats] = [:]
        }

        var statsByKey: [String: TagStats] = [:]

        for session in sessions {
            guard !session.tags.isEmpty else { continue }
            var seenOnSession: Set<String> = []
            for rawTag in session.tags {
                guard !SessionTagVisibility.isInternal(rawTag) else { continue }
                let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let key = trimmed.lowercased()
                guard seenOnSession.insert(key).inserted else { continue }

                var entry = statsByKey[key] ?? TagStats()
                entry.sessionCount += 1
                if session.lastUsed > entry.latest {
                    entry.latest = session.lastUsed
                }
                var variant = entry.variants[rawTag] ?? VariantStats()
                variant.count += 1
                if session.lastUsed > variant.latest {
                    variant.latest = session.lastUsed
                }
                entry.variants[rawTag] = variant
                statsByKey[key] = entry
            }
        }

        guard !statsByKey.isEmpty else { return [] }

        let ranked: [(display: String, count: Int, latest: Date)] = statsByKey.values.compactMap { entry in
            guard let bestVariant = entry.variants.max(by: { lhs, rhs in
                if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
                if lhs.value.latest != rhs.value.latest { return lhs.value.latest < rhs.value.latest }
                return lhs.key.compare(rhs.key) == .orderedDescending
            })?.key else { return nil }
            return (display: bestVariant, count: entry.sessionCount, latest: entry.latest)
        }

        return ranked
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                if lhs.latest != rhs.latest { return lhs.latest > rhs.latest }
                let ci = lhs.display.localizedCaseInsensitiveCompare(rhs.display)
                if ci != .orderedSame { return ci == .orderedAscending }
                return lhs.display < rhs.display
            }
            .prefix(limit)
            .map(\.display)
    }

    /// Outcome of tapping a header tag lozenge: apply to the selected rows when
    /// select mode has a batch selection, otherwise toggle the list's tag filter.
    enum TapAction: Equatable {
        case setFilter(String?)
        case applyToSelected(String)
    }

    /// Display text for a tag tab or chip (plain tag name, matching row pills).
    static func label(for tag: String) -> String {
        tag
    }

    /// Ordered tag tabs shown after "All" in the native segmented control.
    /// Includes `activeTag` at the end when the user picked a tag outside
    /// `topTags` (e.g. via the filter menu) so the tabs always reflect the
    /// active filter.
    static func tabTags(topTags: [String], activeTag: String?) -> [String] {
        guard let activeTag, !activeTag.isEmpty else { return topTags }
        if topTags.contains(where: { $0.caseInsensitiveCompare(activeTag) == .orderedSame }) {
            return topTags
        }
        return topTags + [activeTag]
    }

    /// Segment titles for the native tag-filter tabs (`["All", ...]` or empty
    /// when there are no tags to filter by).
    static func tabTitles(topTags: [String], activeTag: String?) -> [String] {
        let tags = tabTags(topTags: topTags, activeTag: activeTag)
        guard !tags.isEmpty else { return [] }
        return [allTabTitle] + tags.map(label(for:))
    }

    /// Selected segment index in `["All"] + tabTags` (0 for "All").
    static func selectedTabIndex(activeTag: String?, in tabTags: [String]) -> Int {
        guard let activeTag,
              let idx = tabTags.firstIndex(where: { $0.caseInsensitiveCompare(activeTag) == .orderedSame }) else {
            return 0
        }
        return idx + 1
    }

    /// Tag filter corresponding to a selected segment index (`nil` for "All").
    static func tagFilter(forTabIndex index: Int, in tabTags: [String]) -> String? {
        guard index > 0, index - 1 < tabTags.count else { return nil }
        return tabTags[index - 1]
    }

    /// Initial tags to attach automatically when starting a new chat from the
    /// Agents screen while `activeTag` is selected (`[]` when "All" is selected
    /// or the tag is blank/internal).
    static func initialTagsForNewChat(activeTag: String?) -> [String] {
        guard let activeTag else { return [] }
        return NewChatLaunch.normalizedTags([activeTag])
    }

    /// Toggle a quick-filter tag against the currently active tag filter.
    static func toggledSelection(tapped tag: String, current: String?) -> String? {
        if let current, current.caseInsensitiveCompare(tag) == .orderedSame {
            return nil
        }
        return tag
    }

    /// Decide whether tapping a header tag lozenge applies the tag to selected
    /// rows or toggles the session list filter.
    static func actionForTap(
        tag: String,
        currentFilter: String?,
        hasSelectedSessions: Bool,
        canApplyTags: Bool
    ) -> TapAction {
        if canApplyTags && hasSelectedSessions {
            return .applyToSelected(tag)
        }
        return .setFilter(toggledSelection(tapped: tag, current: currentFilter))
    }

    /// Resolve the sessions referenced by a dragged row payload (`ripul-session:...`).
    /// Preserves the payload's order and ignores plain text or unknown ids.
    static func sessionsToTag(
        fromDragPayload payload: String,
        in sessions: [UnifiedSession]
    ) -> [UnifiedSession] {
        let ids = SessionFamilies.draggedSessionIds(payload)
        guard !ids.isEmpty else { return [] }
        let byId = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }

    /// Tracks which header tag pill is actively accepting a row drag so moving
    /// directly from one pill to an adjacent pill never lets a late exit from the
    /// previous pill clear the newly entered pill's highlight.
    struct DragDropTargetState: Equatable {
        private(set) var targetedTag: String?

        init(targetedTag: String? = nil) {
            self.targetedTag = targetedTag
        }

        mutating func enter(_ tag: String) {
            targetedTag = tag
        }

        mutating func exit(_ tag: String) {
            if targetedTag == tag {
                targetedTag = nil
            }
        }

        mutating func reset() {
            targetedTag = nil
        }

        func isTargeted(_ tag: String) -> Bool {
            targetedTag == tag
        }

        func isDimmed(_ tag: String, isDragTargetMode: Bool) -> Bool {
            isDragTargetMode && targetedTag != nil && targetedTag != tag
        }
    }
}

/// Oscillation-free state machine that collapses a toolbar's trailing pill
/// button (such as `Select`) to an icon-only circle whenever the sibling
/// segmented tag tabs plus the expanded button exceed their shared row budget,
/// and restores the full label once the row widens enough (with hysteresis).
///
/// The shared row budget (`tabsViewportWidth + trailingWidth`) is invariant
/// across collapsing and expanding the trailing button. Tracking a pending
/// transition prevents a transient frame — where the tabs widen before the
/// trailing button reports its smaller width (or vice versa) — from falsely
/// flipping the state back.
struct SessionsTrailingCompactLayout: Equatable, Sendable {
    /// Minimum overflow (in points) before collapsing the trailing button.
    /// Matches `SessionTagSegmentedScrollView`'s `0.5pt` overflow threshold so
    /// any overflow that would clip or scroll the tabs collapses the trailing pill.
    static let collapseTolerance: CGFloat = 0.5
    /// Extra breathing room (in points) required before re-expanding.
    static let expandHysteresis: CGFloat = 4
    /// Minimum width delta confirming the trailing button actually resized.
    static let transitionDelta: CGFloat = 2

    enum PendingTransition: Equatable, Sendable {
        case collapsing
        case expanding
    }

    private(set) var isCompact: Bool = false
    private(set) var pendingTransition: PendingTransition? = nil
    private(set) var expandedTrailingWidth: CGFloat = 0
    private(set) var compactTrailingWidth: CGFloat = 0
    private(set) var currentTrailingWidth: CGFloat = 0
    private(set) var trailingCanCompact: Bool = false
    private(set) var tabsViewportWidth: CGFloat = 0
    private(set) var tabsNaturalWidth: CGFloat = 0

    /// Record the trailing button's measured width. Returns `true` if
    /// `isCompact` changed.
    @discardableResult
    mutating func updateTrailingWidth(_ width: CGFloat, canCompact: Bool = true) -> Bool {
        guard width > 0 else { return false }
        trailingCanCompact = canCompact
        if !canCompact {
            currentTrailingWidth = width
            expandedTrailingWidth = width
            pendingTransition = nil
            if isCompact {
                isCompact = false
                return true
            }
            return false
        }

        if let pending = pendingTransition {
            switch pending {
            case .collapsing:
                guard expandedTrailingWidth <= 0 || width < expandedTrailingWidth - Self.transitionDelta else {
                    return false
                }
                pendingTransition = nil
                compactTrailingWidth = width
            case .expanding:
                guard compactTrailingWidth <= 0 || width > compactTrailingWidth + Self.transitionDelta else {
                    return false
                }
                pendingTransition = nil
                expandedTrailingWidth = width
            }
        } else if isCompact {
            compactTrailingWidth = width
        } else {
            expandedTrailingWidth = width
        }

        currentTrailingWidth = width
        return evaluate()
    }

    /// Record the segmented tag tabs' viewport width and natural (uncropped)
    /// content width. Returns `true` if `isCompact` changed.
    @discardableResult
    mutating func updateTabs(viewportWidth: CGFloat, naturalWidth: CGFloat) -> Bool {
        guard viewportWidth > 0 else { return false }
        tabsViewportWidth = viewportWidth
        tabsNaturalWidth = max(0, naturalWidth)
        guard pendingTransition == nil else { return false }
        return evaluate()
    }

    /// Clear tab measurements (for example when there are no tag tabs to show),
    /// restoring the full trailing button label. Returns `true` if `isCompact` changed.
    @discardableResult
    mutating func resetTabs() -> Bool {
        tabsViewportWidth = 0
        tabsNaturalWidth = 0
        if isCompact {
            isCompact = false
            pendingTransition = .expanding
            return true
        }
        pendingTransition = nil
        return false
    }

    private mutating func evaluate() -> Bool {
        guard trailingCanCompact,
              tabsViewportWidth > 0,
              currentTrailingWidth > 0,
              expandedTrailingWidth > 0 else {
            return false
        }
        guard tabsNaturalWidth > 0 else {
            if isCompact {
                isCompact = false
                pendingTransition = .expanding
                return true
            }
            return false
        }

        let sharedBudget = tabsViewportWidth + currentTrailingWidth
        let requiredForExpanded = tabsNaturalWidth + expandedTrailingWidth

        if !isCompact {
            if requiredForExpanded > sharedBudget + Self.collapseTolerance {
                isCompact = true
                pendingTransition = .collapsing
                return true
            }
        } else {
            if requiredForExpanded <= sharedBudget - Self.expandHysteresis {
                isCompact = false
                pendingTransition = .expanding
                return true
            }
        }
        return false
    }
}
