import Combine
import RipulCmsCore
import SwiftUI

// An app shell's tabs and bars as plain values, for the app that draws its own around the pages
// (`RipulCmsShell`). The renderer works them out (RipulCmsUI's CmsAppShell.swift).

/// Live app-shell chrome state shared between `CmsAppView`, CMS blocks (via
/// `@host.<key>` badge tokens), and registered native `CmsHostScreen`s.
@MainActor
public final class CmsShellChrome: ObservableObject {
    /// Live badge text keyed by logical badge key (e.g. `"agent"`, `"questions"`).
    /// Mirrored into `CmsRuntime.hostBadges` so `@host.<key>` tokens on CMS nav
    /// items and tabs stay live automatically.
    @Published public var badges: [String: String] = [:]
    /// True when the compact tab bar should tuck/minimize (e.g. active chat or scroll down).
    @Published public var tabBarTucked: Bool = false
    /// True when the tab bar should hide completely (e.g. full-screen viewer/composer).
    @Published public var tabBarHidden: Bool = false
    /// True when a cross-tab overlay (such as Ripul's raised floating chat layer)
    /// covers the underlying active tab so hidden-screen throttling (`screenIsShown`)
    /// pauses off-screen work on the covered tab.
    @Published public var overlayCoversScreen: Bool = false
    /// Whether the shell's CMS slide-over drawer (`drawerPageSlug`) is currently open.
    @Published public var isDrawerOpen: Bool = false
    /// Whether the shell's CMS overflow More sheet (`morePageSlug`) is currently open.
    @Published public var isMoreSheetOpen: Bool = false

    public init() {}

    /// Set or clear a live host badge. Empty strings and `"0"` clear the badge.
    public func setBadge(_ value: String?, for key: String) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed == nil || trimmed == "" || trimmed == "0") ? nil : trimmed
        if badges[key] == normalized { return }
        badges[key] = normalized
    }

    public func setTabBarTucked(_ tucked: Bool) {
        if tabBarTucked != tucked { tabBarTucked = tucked }
    }

    public func setTabBarHidden(_ hidden: Bool) {
        if tabBarHidden != hidden { tabBarHidden = hidden }
    }

    public func setOverlayCoversScreen(_ covered: Bool) {
        if overlayCoversScreen != covered { overlayCoversScreen = covered }
    }

    public func openDrawer() {
        if !isDrawerOpen { isDrawerOpen = true }
    }

    public func closeDrawer() {
        if isDrawerOpen { isDrawerOpen = false }
    }

    public func openMore() {
        if !isMoreSheetOpen { isMoreSheetOpen = true }
    }

    public func closeMore() {
        if isMoreSheetOpen { isMoreSheetOpen = false }
    }
}

private struct CmsShellChromeKey: EnvironmentKey {
    static let defaultValue: CmsShellChrome? = nil
}

public extension EnvironmentValues {
    /// The enclosing `CmsAppView`'s live shell chrome controller, when rendered
    /// inside a CMS app shell.
    var cmsShellChrome: CmsShellChrome? {
        get { self[CmsShellChromeKey.self] }
        set { self[CmsShellChromeKey.self] = newValue }
    }
}

/// Destination target of a shell tab: a CMS page slug or a native host screen route.
public enum CmsAppTabTarget: Hashable, Sendable {
    case page(String)
    case host(String)

    public var tabID: String {
        switch self {
        case .page(let slug): return "page:\(slug)"
        case .host(let route): return "host:\(route)"
        }
    }
}

/// Pure, unit-tested tab bar overflow, recent-slot, grouping, and custom-order
/// layout engine for flagship CMS app shells (generalised from `WorkspaceTabLayout`).
public struct CmsAppTabLayout: Equatable {
    public struct Item: Identifiable, Equatable {
        public let id: String
        public let target: CmsAppTabTarget
        public var title: String
        public var systemImage: String
        public var badge: String?
        /// Optional logical group name (e.g. `"machine"`). Grouped items stay
        /// in their own section in More/Sidebar rather than joining the user's
        /// reorderable primary bar pool.
        public var group: String?
        public var isEnabled: Bool
        public var accessibilityIdentifier: String

        public init(
            id: String,
            target: CmsAppTabTarget,
            title: String,
            systemImage: String,
            badge: String? = nil,
            group: String? = nil,
            isEnabled: Bool = true,
            accessibilityIdentifier: String? = nil
        ) {
            self.id = id
            self.target = target
            self.title = title
            self.systemImage = systemImage
            self.badge = badge
            self.group = group
            self.isEnabled = isEnabled
            if let accessibilityIdentifier {
                self.accessibilityIdentifier = accessibilityIdentifier
            } else {
                switch target {
                case .page(let slug): self.accessibilityIdentifier = "tabbar.\(slug)"
                case .host(let route): self.accessibilityIdentifier = "tabbar.\(route)"
                }
            }
        }
    }

    public struct GroupSection: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let items: [Item]
    }

    /// Ungrouped destinations in effective order (custom order folded over CMS default order).
    public var configurableItems: [Item]
    /// Grouped destinations (e.g. `"machine"`), preserving first-seen group order.
    public var groupedSections: [GroupSection]
    /// Total slots on the compact bar, More included (5 on standard phones, 6 on 430pt+).
    public var barSlots: Int
    /// Last destination opened from More; fills the pre-More recent slot on 6-slot bars.
    public var recentID: String?

    public init(
        items: [Item],
        customOrder: [String] = [],
        barSlots: Int = 5,
        recentID: String? = nil
    ) {
        let ungrouped = items.filter { ($0.group ?? "").isEmpty }
        self.configurableItems = Self.ordered(available: ungrouped, customOrder: customOrder)

        var groupOrder: [String] = []
        var byGroup: [String: [Item]] = [:]
        for item in items {
            guard let raw = item.group?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            if byGroup[raw] == nil { groupOrder.append(raw) }
            byGroup[raw, default: []].append(item)
        }
        self.groupedSections = groupOrder.map { key in
            GroupSection(
                id: key,
                title: key.prefix(1).uppercased() + key.dropFirst(),
                items: byGroup[key] ?? []
            )
        }
        self.barSlots = max(3, barSlots)
        self.recentID = recentID
    }

    /// Six labels fit from 430pt wide up (Plus / Pro Max / landscape); narrower keeps 5.
    public static func barSlots(windowWidth: CGFloat) -> Int {
        windowWidth >= 430 ? 6 : 5
    }

    /// Fold a user's persisted tab order over the CMS-authored available pool:
    /// - Items removed by the CMS or hidden by visibility/role are dropped cleanly.
    /// - Newly added CMS items join the end (More) rather than displacing tabs the
    ///   user deliberately pinned to the bar.
    /// - An empty `customOrder` yields the CMS-authored default order verbatim.
    public static func ordered(available: [Item], customOrder: [String]) -> [Item] {
        guard !customOrder.isEmpty else { return available }
        let byID = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var result: [Item] = []
        for id in customOrder {
            if let item = byID[id], seen.insert(id).inserted {
                result.append(item)
            }
        }
        for item in available where seen.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }

    public var allGroupedItems: [Item] {
        groupedSections.flatMap(\.items)
    }

    public var allItems: [Item] {
        configurableItems + allGroupedItems
    }

    /// True when the bar needs a trailing More slot.
    public var showsOverflow: Bool {
        !groupedSections.isEmpty || configurableItems.count > barSlots
    }

    /// A 6+ slot bar with overflow reserves the slot right before More for the
    /// destination last picked from More.
    public var hasRecentSlot: Bool {
        showsOverflow && barSlots >= 6
    }

    /// Destinations pinned directly to the bar regardless of recent More picks.
    public var fixedItems: [Item] {
        let count = showsOverflow ? max(1, barSlots - (hasRecentSlot ? 2 : 1)) : barSlots
        return Array(configurableItems.prefix(count))
    }

    /// Occupant of the dynamic pre-More slot on 6+ slot bars.
    public var recentItem: Item? {
        guard hasRecentSlot else { return nil }
        let fixed = fixedItems
        let fixedIDs = Set(fixed.map(\.id))
        if let recentID, !fixedIDs.contains(recentID),
           let match = allItems.first(where: { $0.id == recentID }) {
            return match
        }
        return configurableItems.dropFirst(fixed.count).first ?? allGroupedItems.first
    }

    /// The exact items placed on the bottom bar (excluding the More button itself).
    public var barItems: [Item] {
        fixedItems + (recentItem.map { [$0] } ?? [])
    }

    /// Configurable items shown in the More sheet (never duplicating `barItems`).
    public var overflowItems: [Item] {
        let onBar = Set(barItems.map(\.id))
        return configurableItems.filter { !onBar.contains($0.id) }
    }

    /// Grouped sections filtered to exclude anything currently shown in the recent bar slot.
    public var groupedOverflowSections: [GroupSection] {
        let onBar = Set(barItems.map(\.id))
        return groupedSections.compactMap { section in
            let remaining = section.items.filter { !onBar.contains($0.id) }
            guard !remaining.isEmpty else { return nil }
            return GroupSection(id: section.id, title: section.title, items: remaining)
        }
    }

    /// Dynamic layout for vertical side rails (e.g. iPhone Duo / compact landscape rail).
    public func dynamicRail(
        capacity: Int,
        currentID: String?
    ) -> (bar: [Item], overflow: [Item], groupedOverflow: [GroupSection], needsMore: Bool) {
        let all = allItems
        let clamped = max(3, capacity)
        guard all.count > clamped else {
            return (all, [], [], false)
        }
        var bar = Array(all.prefix(clamped - 2))
        let rest = all.dropFirst(bar.count)
        if let slot = rest.first(where: { $0.id == currentID })
            ?? rest.first(where: { $0.id == recentID })
            ?? rest.first {
            bar.append(slot)
        }
        let onBar = Set(bar.map(\.id))
        let overflow = configurableItems.filter { !onBar.contains($0.id) }
        let grouped = groupedSections.compactMap { section -> GroupSection? in
            let remaining = section.items.filter { !onBar.contains($0.id) }
            return remaining.isEmpty ? nil : GroupSection(id: section.id, title: section.title, items: remaining)
        }
        return (bar, overflow, grouped, true)
    }

    /// Default `host:shell_more_rows` rows when a CMS shell renders a generic
    /// `morePageSlug` without a custom host module overriding it.
    public func defaultMoreRows(selectedID: String?) -> [[String: CmsJSON]] {
        var rows: [[String: CmsJSON]] = []
        func makeRow(_ item: Item, sectionTitle: String) -> [String: CmsJSON] {
            var dict: [String: CmsJSON] = [
                "id": .string(item.id),
                "title": .string(item.title),
                "icon": .string(item.systemImage),
                "section": .string(sectionTitle),
                "is_selected": .bool(item.id == selectedID),
                "is_enabled": .bool(item.isEnabled),
            ]
            if let badge = item.badge, !badge.isEmpty {
                dict["badge"] = .string(badge)
            }
            switch item.target {
            case .page(let slug): dict["page_slug"] = .string(slug)
            case .host(let route): dict["host_route"] = .string(route)
            }
            return dict
        }
        for item in overflowItems {
            rows.append(makeRow(item, sectionTitle: "More"))
        }
        for section in groupedOverflowSections {
            for item in section.items {
                rows.append(makeRow(item, sectionTitle: section.title))
            }
        }
        return rows
    }
}
