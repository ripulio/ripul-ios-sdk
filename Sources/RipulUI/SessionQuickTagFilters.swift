import CoreGraphics
import Foundation

/// Chooses the agents list's quick-filter tag tabs: the top N most common
/// user-visible tags across the list.
package enum SessionQuickTagFilters {
    package static let maxTags = 5
    package static let allTabTitle = "All"

    /// Outcome of tapping a header tag lozenge: apply to the selected rows when
    /// select mode has a batch selection, otherwise toggle the list's tag filter.
    enum TapAction: Equatable {
        case setFilter(String?)
        case applyToSelected(String)
    }

    /// Display text for a tag tab or chip (plain tag name, matching row pills).
    package static func label(for tag: String) -> String {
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
package struct SessionsTrailingCompactLayout: Equatable, Sendable {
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

    package private(set) var isCompact: Bool = false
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
    package mutating func updateTrailingWidth(_ width: CGFloat, canCompact: Bool = true) -> Bool {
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
    package mutating func updateTabs(viewportWidth: CGFloat, naturalWidth: CGFloat) -> Bool {
        guard viewportWidth > 0 else { return false }
        tabsViewportWidth = viewportWidth
        tabsNaturalWidth = max(0, naturalWidth)
        guard pendingTransition == nil else { return false }
        return evaluate()
    }

    /// Clear tab measurements (for example when there are no tag tabs to show),
    /// restoring the full trailing button label. Returns `true` if `isCompact` changed.
    @discardableResult
    package mutating func resetTabs() -> Bool {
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

    package init() {}
}
