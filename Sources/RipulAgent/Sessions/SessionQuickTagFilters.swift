import Foundation

/// Chooses the session list's quick-filter tag lozenges: the top N most common
/// user-visible tags across the session list.
enum SessionQuickTagFilters {
    static let maxTags = 5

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

    /// Display text for a tag lozenge (plain tag name, matching row pills).
    static func label(for tag: String) -> String {
        tag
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
