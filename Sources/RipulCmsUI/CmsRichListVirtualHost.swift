import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Shared Row Entry

struct CmsRichListEntry: Identifiable, Equatable {
    let id: String
    let row: [String: CmsJSON]
    let slice: GlassRowGroupSlice?
    let showsGroupDivider: Bool
    let hidesOuterBottomSeparator: Bool
}

// MARK: - Platform-Independent Virtual Layout Engine

/// Pure vertical layout engine for virtualized stacked and sectioned `richList` blocks.
///
/// Flattens section headers, rows, and optional pagination footer into a single linear
/// list with `O(N)` prefix-sum vertical geometry, `O(log N)` binary-search viewport
/// lookup, and per-section `"card"` backdrop spans so iOS can recycle a small pool of
/// `UIHostingController` cells across hundreds or thousands of rows.
struct CmsRichListVirtualLayoutEngine {
    enum ItemKind: Equatable {
        case sectionHeader(title: String, surface: String)
        case sectionFooter(text: String)
        case row(entryIndex: Int, id: String)
        case paginationFooter(showTopDivider: Bool)
    }

    struct Item: Equatable {
        let id: String
        let kind: ItemKind
        /// Non-nil when this item sits inside a `"card"` rounded surface backdrop.
        let cardGroupId: String?
        /// Vertical spacing inserted immediately before this item.
        let topSpacing: CGFloat
        /// Fallback estimated height before first layout measurement.
        let defaultHeight: CGFloat
    }

    struct CardGroup: Equatable {
        let id: String
        let firstIndex: Int
        let lastIndex: Int
        var minY: CGFloat
        var maxY: CGFloat

        var height: CGFloat { max(0, maxY - minY) }
    }

    private(set) var items: [Item] = []
    private(set) var heights: [CGFloat] = []
    private(set) var measured: [Bool] = []
    private(set) var originsY: [CGFloat] = []
    private(set) var cardGroups: [CardGroup] = []
    private(set) var totalHeight: CGFloat = 0

    /// Flattens `entries` (and optional section headers / pagination footer) into
    /// linear virtual items matching `CmsRichListBody`'s exact spacing and divider rules.
    static func build(
        entries: [CmsRichListEntry],
        sectionColumn: String?,
        sectionTitleColumn: String? = nil,
        sectionFooterColumn: String? = nil,
        sectionHeaderHidden: Bool = false,
        effectiveSurface: String,
        rowGap: CGFloat = 12,
        headingLift: (CmsRichListEntry) -> CGFloat = { _ in 0 },
        hasPagination: Bool,
        defaultRowHeight: CGFloat = 76
    ) -> (engine: CmsRichListVirtualLayoutEngine, normalizedEntries: [CmsRichListEntry]) {
        var items: [Item] = []
        var normalizedEntries: [CmsRichListEntry] = []

        if let sectionColumn {
            struct SectionBucket {
                let id: String
                let title: String
                var footer: String
                var entries: [CmsRichListEntry]
            }
            var groups: [SectionBucket] = []
            var indexByKey: [String: Int] = [:]
            for entry in entries {
                let key = CmsRichListRow.string(entry.row, sectionColumn)
                let footerVal = sectionFooterColumn.map { CmsRichListRow.string(entry.row, $0) } ?? ""
                if let idx = indexByKey[key] {
                    groups[idx].entries.append(entry)
                    if groups[idx].footer.isEmpty && !footerVal.isEmpty {
                        groups[idx].footer = footerVal
                    }
                } else {
                    indexByKey[key] = groups.count
                    let title = sectionTitleColumn.map { CmsRichListRow.string(entry.row, $0) } ?? key
                    let groupId = key.isEmpty ? "__section_\(groups.count)" : key
                    groups.append(SectionBucket(id: groupId, title: title, footer: footerVal, entries: [entry]))
                }
            }

            items.reserveCapacity(entries.count + groups.count * 2 + (hasPagination ? 1 : 0))
            normalizedEntries.reserveCapacity(entries.count)

            for (gIndex, group) in groups.enumerated() {
                let cardGroupId = effectiveSurface == "card" ? "card:\(group.id)" : nil
                let sectionGap: CGFloat = (gIndex > 0 && effectiveSurface == "card") ? 18 : 0
                let showHeader = !sectionHeaderHidden && !group.title.isEmpty
                if showHeader {
                    items.append(Item(
                        id: "__hdr:\(group.id)",
                        kind: .sectionHeader(title: group.title, surface: effectiveSurface),
                        cardGroupId: nil,
                        topSpacing: sectionGap,
                        defaultHeight: effectiveSurface == "plain" ? 30 : 18
                    ))
                }
                for (eIndex, rawEntry) in group.entries.enumerated() {
                    let isLastInGroup = eIndex == group.entries.count - 1
                    let normalized = CmsRichListEntry(
                        id: rawEntry.id,
                        row: rawEntry.row,
                        slice: rawEntry.slice,
                        showsGroupDivider: rawEntry.showsGroupDivider,
                        hidesOuterBottomSeparator: isLastInGroup ? true : rawEntry.hidesOuterBottomSeparator
                    )
                    let entryIndex = normalizedEntries.count
                    normalizedEntries.append(normalized)
                    let topSpacing: CGFloat
                    if eIndex == 0 {
                        topSpacing = showHeader ? (effectiveSurface == "card" ? 6 : 0) : sectionGap
                    } else {
                        topSpacing = 0
                    }
                    items.append(Item(
                        id: "row:\(normalized.id)",
                        kind: .row(entryIndex: entryIndex, id: normalized.id),
                        cardGroupId: cardGroupId,
                        topSpacing: topSpacing,
                        defaultHeight: defaultRowHeight
                    ))
                }
                if !group.footer.isEmpty {
                    items.append(Item(
                        id: "__ftr:\(group.id)",
                        kind: .sectionFooter(text: group.footer),
                        cardGroupId: nil,
                        topSpacing: effectiveSurface == "card" ? 6 : 4,
                        defaultHeight: 28
                    ))
                }
            }

            if hasPagination {
                items.append(Item(
                    id: "__pagination",
                    kind: .paginationFooter(showTopDivider: false),
                    cardGroupId: nil,
                    topSpacing: (!groups.isEmpty && effectiveSurface == "card") ? 18 : 0,
                    defaultHeight: 44
                ))
            }
        } else if effectiveSurface == "cards" {
            items.reserveCapacity(entries.count)
            normalizedEntries = entries
            for (idx, entry) in entries.enumerated() {
                items.append(Item(
                    id: "row:\(entry.id)",
                    kind: .row(entryIndex: idx, id: entry.id),
                    cardGroupId: nil,
                    topSpacing: idx > 0 ? max(0, rowGap - headingLift(entry)) : 0,
                    defaultHeight: defaultRowHeight
                ))
            }
        } else {
            let cardGroupId = effectiveSurface == "card" ? "card:__all" : nil
            items.reserveCapacity(entries.count + (hasPagination ? 1 : 0))
            normalizedEntries = entries
            for (idx, entry) in entries.enumerated() {
                items.append(Item(
                    id: "row:\(entry.id)",
                    kind: .row(entryIndex: idx, id: entry.id),
                    cardGroupId: cardGroupId,
                    topSpacing: 0,
                    defaultHeight: defaultRowHeight
                ))
            }
            if hasPagination {
                items.append(Item(
                    id: "__pagination",
                    kind: .paginationFooter(showTopDivider: !entries.isEmpty),
                    cardGroupId: cardGroupId,
                    topSpacing: 0,
                    defaultHeight: 44
                ))
            }
        }

        var engine = CmsRichListVirtualLayoutEngine()
        engine.items = items
        engine.heights = items.map(\.defaultHeight)
        engine.measured = Array(repeating: false, count: items.count)
        engine.buildCardGroupSkeleton()
        engine.recomputeOrigins()
        return (engine, normalizedEntries)
    }

    /// Restores previously measured heights for surviving item ids.
    mutating func applyCachedHeights(_ cached: [String: CGFloat]) {
        guard !cached.isEmpty else { return }
        var changed = false
        for i in items.indices {
            if let h = cached[items[i].id], h.isFinite, h > 0 {
                heights[i] = h
                measured[i] = true
                changed = true
            }
        }
        if changed {
            recomputeOrigins()
        }
    }

    /// Seeds all unmeasured `.row` items to `averageHeight` so initial scrollbar
    /// height and bottom bounds closely match the real list without mounting offscreen rows.
    mutating func seedUnmeasuredRowHeights(with averageHeight: CGFloat) {
        guard averageHeight.isFinite, averageHeight > 0 else { return }
        var changed = false
        for i in items.indices where !measured[i] {
            if case .row = items[i].kind {
                if abs(heights[i] - averageHeight) > 0.25 {
                    heights[i] = averageHeight
                    changed = true
                }
            }
        }
        if changed {
            recomputeOrigins()
        }
    }

    /// Marks every item unmeasured (e.g. after width or Dynamic Type change) without discarding items.
    mutating func invalidateMeasurements() {
        for i in measured.indices { measured[i] = false }
    }

    /// Updates a single item's measured height and updates subsequent prefix sums in `O(N)`.
    /// Returns `delta = newHeight - oldHeight`.
    @discardableResult
    mutating func updateHeight(at index: Int, to rawHeight: CGFloat) -> CGFloat {
        guard items.indices.contains(index) else { return 0 }
        let newHeight = max(0, rawHeight.isFinite ? rawHeight : heights[index])
        let delta = newHeight - heights[index]
        heights[index] = newHeight
        measured[index] = true
        guard abs(delta) > 0.25 else { return 0 }

        var j = index + 1
        while j < originsY.count {
            originsY[j] += delta
            j += 1
        }
        totalHeight = max(0, totalHeight + delta)

        for g in cardGroups.indices {
            if index < cardGroups[g].firstIndex {
                cardGroups[g].minY += delta
                cardGroups[g].maxY += delta
            } else if index <= cardGroups[g].lastIndex {
                cardGroups[g].maxY += delta
            }
        }
        return delta
    }

    /// `O(log N)` binary search returning all item indices intersecting `[minY, maxY]`.
    func visibleIndexRange(minY: CGFloat, maxY: CGFloat) -> Range<Int> {
        let count = items.count
        guard count > 0, maxY >= 0, minY <= totalHeight else { return 0..<0 }

        // Lower bound: first index whose bottom edge (`originsY[i] + heights[i]`) > minY.
        var lo = 0
        var hi = count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if originsY[mid] + heights[mid] <= minY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let first = lo
        if first >= count { return count..<count }

        // Upper bound: first index whose top edge (`originsY[i]`) >= maxY.
        lo = first
        hi = count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if originsY[mid] < maxY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return first..<lo
    }

    /// Returns only the `"card"` surface groups intersecting `[minY, maxY]`.
    func intersectingCardGroups(minY: CGFloat, maxY: CGFloat) -> [CardGroup] {
        guard !cardGroups.isEmpty else { return [] }
        return cardGroups.filter { $0.maxY >= minY && $0.minY <= maxY }
    }

    private mutating func buildCardGroupSkeleton() {
        cardGroups.removeAll(keepingCapacity: true)
        var i = 0
        while i < items.count {
            guard let groupId = items[i].cardGroupId else {
                i += 1
                continue
            }
            let start = i
            while i + 1 < items.count, items[i + 1].cardGroupId == groupId {
                i += 1
            }
            cardGroups.append(CardGroup(id: groupId, firstIndex: start, lastIndex: i, minY: 0, maxY: 0))
            i += 1
        }
    }

    private mutating func recomputeOrigins() {
        originsY = Array(repeating: 0, count: items.count)
        var y: CGFloat = 0
        for i in items.indices {
            y += items[i].topSpacing
            originsY[i] = y
            y += heights[i]
        }
        totalHeight = y

        for g in cardGroups.indices {
            let first = cardGroups[g].firstIndex
            let last = cardGroups[g].lastIndex
            cardGroups[g].minY = originsY[first]
            cardGroups[g].maxY = originsY[last] + heights[last]
        }
    }
}

// MARK: - iOS Viewport-Virtualized Host

#if os(iOS)
private struct CmsRichListVirtualEnvSignature: Equatable {
    let colorScheme: ColorScheme
    let dynamicTypeSize: DynamicTypeSize
    let horizontalSizeClass: UserInterfaceSizeClass?
    let verticalSizeClass: UserInterfaceSizeClass?
    let layoutDirection: LayoutDirection
    let themeVersion: Int
    let ripulThemeVersion: Int
    let screenIsShown: Bool
    let isNarrowWidth: Bool
    let effectiveSurface: String
    var isSelecting: Bool = false
    var selectionVersion: Int = 0

    func layoutDiffers(from other: Self) -> Bool {
        dynamicTypeSize != other.dynamicTypeSize
            || horizontalSizeClass != other.horizontalSizeClass
            || verticalSizeClass != other.verticalSizeClass
            || layoutDirection != other.layoutDirection
            || isNarrowWidth != other.isNarrowWidth
            || effectiveSurface != other.effectiveSurface
            || isSelecting != other.isSelecting
    }
}

private extension UIScrollView {
    /// A page's own scroll view says when it moves (a jump it makes itself counts too); any
    /// other is moving while a finger or a fling moves it.
    var cmsViewportMoving: Bool {
        (self as? CmsSectionScrollView)?.isViewportScrolling ?? (isTracking || isDragging || isDecelerating)
    }
}

/// Generic iOS cell-recycling virtual host for large `richList` blocks. Keeps only the
/// visible rows plus a bounded pre-warm buffer (`~16–22` recycled `UIHostingController`s
/// instead of hundreds) and scopes touch-down hit-testing to the single cell under the
/// finger. Inside `CmsSectionScrollHost` it moves straight from the page's own scroll
/// callbacks, with zero KVO and zero SwiftUI body churn mid-scroll; in any other scroll
/// view (a form's, a sheet's, a page SwiftUI scrolls) it follows that one's bounds.
struct CmsRichListVirtualHost: View {
    let motion: CmsRichListMotion
    let entries: [CmsRichListEntry]
    let sectionColumn: String?
    let effectiveSurface: String
    let hasPagination: Bool
    let paginationHasMore: Bool
    let paginationLoading: Bool
    let spec: CmsRichListSpec
    let queryVersion: Int
    let stateQueryVersion: Int
    let theme: CmsPortalTheme
    let themeVersion: Int
    let isNarrowWidth: Bool
    var isSelecting: Bool = false
    var selectionVersion: Int = 0
    /// The cards that show their other side (`row.flip`): their rows say something else with no new answer from the query.
    var flipped: Set<String> = []
    let runtime: CmsRuntime
    var scrollToRow: CmsRuntime.ScrollToRowRequest? = nil
    let makeHeader: (String, String) -> AnyView
    let makeFooter: (String) -> AnyView
    let makeRow: (CmsRichListEntry) -> AnyView
    let makePagination: (Bool) -> AnyView

    @Environment(\.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.screenIsShown) private var screenIsShown
    @Environment(\.cmsInsideSectionScrollHost) private var insideSectionScrollHost

    @State private var committedHeight: CGFloat = 0

    var body: some View {
        let envSignature = CmsRichListVirtualEnvSignature(
            colorScheme: colorScheme,
            dynamicTypeSize: dynamicTypeSize,
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass,
            layoutDirection: layoutDirection,
            themeVersion: themeVersion,
            ripulThemeVersion: RipulTheme.version,
            screenIsShown: screenIsShown,
            isNarrowWidth: isNarrowWidth,
            effectiveSurface: effectiveSurface,
            isSelecting: isSelecting,
            selectionVersion: selectionVersion
        )
        CmsRichListVirtualRepresentable(
            motion: motion,
            entries: entries,
            sectionColumn: sectionColumn,
            effectiveSurface: effectiveSurface,
            hasPagination: hasPagination,
            paginationHasMore: paginationHasMore,
            paginationLoading: paginationLoading,
            spec: spec,
            queryVersion: queryVersion,
            stateQueryVersion: stateQueryVersion,
            flipped: flipped,
            paperColor: UIColor(theme.paper),
            envSignature: envSignature,
            environment: environment,
            runtime: runtime,
            scrollToRow: scrollToRow,
            committedHeight: committedHeight,
            makeHeader: makeHeader,
            makeFooter: makeFooter,
            makeRow: makeRow,
            makePagination: makePagination,
            onCommittedHeightChange: { next in
                if abs(committedHeight - next) > 0.5 {
                    committedHeight = next
                }
            }
        )
        // Changing a representable input alone need not invalidate its parent's cached
        // measurement, so where SwiftUI scrolls the page the measured extent is reserved
        // here. The section scroll host measures each section itself.
        .frame(height: !insideSectionScrollHost && committedHeight > 0 ? committedHeight : nil, alignment: .top)
        .frame(maxWidth: .infinity)
    }
}

private struct CmsRichListVirtualRepresentable: UIViewControllerRepresentable {
    let motion: CmsRichListMotion
    let entries: [CmsRichListEntry]
    let sectionColumn: String?
    let effectiveSurface: String
    let hasPagination: Bool
    let paginationHasMore: Bool
    let paginationLoading: Bool
    let spec: CmsRichListSpec
    let queryVersion: Int
    let stateQueryVersion: Int
    let flipped: Set<String>
    let paperColor: UIColor
    let envSignature: CmsRichListVirtualEnvSignature
    let environment: EnvironmentValues
    let runtime: CmsRuntime
    let scrollToRow: CmsRuntime.ScrollToRowRequest?
    let committedHeight: CGFloat
    let makeHeader: (String, String) -> AnyView
    let makeFooter: (String) -> AnyView
    let makeRow: (CmsRichListEntry) -> AnyView
    let makePagination: (Bool) -> AnyView
    let onCommittedHeightChange: (CGFloat) -> Void

    func makeUIViewController(context: Context) -> CmsRichListVirtualController {
        CmsRichListVirtualController()
    }

    func updateUIViewController(_ controller: CmsRichListVirtualController, context: Context) {
        controller.update(
            motion: motion,
            entries: entries,
            sectionColumn: sectionColumn,
            effectiveSurface: effectiveSurface,
            hasPagination: hasPagination,
            paginationHasMore: paginationHasMore,
            paginationLoading: paginationLoading,
            spec: spec,
            queryVersion: queryVersion,
            stateQueryVersion: stateQueryVersion,
            flipped: flipped,
            paperColor: paperColor,
            envSignature: envSignature,
            environment: environment,
            runtime: runtime,
            scrollToRow: scrollToRow,
            makeHeader: makeHeader,
            makeFooter: makeFooter,
            makeRow: makeRow,
            makePagination: makePagination,
            onCommittedHeightChange: onCommittedHeightChange
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: CmsRichListVirtualController, context: Context) -> CGSize? {
        let width = (proposal.width ?? 0) > 0 ? proposal.width! : uiViewController.measuredWidth
        guard width > 0 else { return nil }
        let height = uiViewController.ensureHeight(forWidth: width)
        return CGSize(width: width, height: height)
    }
}

private struct CmsVirtualCellBridge: View {
    let itemId: String
    let content: AnyView
    let onHeight: (String, CGFloat) -> Void

    var body: some View {
        CmsSectionMeasureLayout {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height in
                    onHeight(itemId, height)
                }
        }
    }
}

/// Non-clipping `CALayer` rounded backdrop for `"card"` surface sections (`roundedClip=0`).
private final class CmsVirtualCardBackdropView: UIView {
    private var dynamicColor: UIColor = .clear

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.masksToBounds = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(color: UIColor) {
        dynamicColor = color
        refreshColor()
    }

    private func refreshColor() {
        layer.backgroundColor = dynamicColor.resolvedColor(with: traitCollection).cgColor
    }
}

private final class CmsRichListVirtualView: UIView {
    weak var enclosingScrollView: UIScrollView?
    var onWindowChanged: (() -> Void)?
    var hitTestMountedCell: ((CGPoint, UIEvent?) -> UIView?)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChanged?()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let scroller = enclosingScrollView, scroller.isDecelerating {
            return nil
        }
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01, self.point(inside: point, with: event) else {
            return nil
        }
        return hitTestMountedCell?(point, event)
    }
}

@MainActor
private final class CmsRichListVirtualController: UIViewController {
    private final class MountedCell {
        let hosting: UIHostingController<AnyView>
        var itemId: String
        var itemIndex: Int
        var boundRow: [String: CmsJSON]?
        var boundHeaderTitle: String?
        var boundFooterText: String?
        var boundPagination: (hasMore: Bool, loading: Bool, showDivider: Bool)?

        init(hosting: UIHostingController<AnyView>, itemId: String, itemIndex: Int) {
            self.hosting = hosting
            self.itemId = itemId
            self.itemIndex = itemIndex
        }
    }

    private static let initialSeedCount = 14
    private static let maxPoolSize = 12
    private static let scrollPrewarmBudgetSec: CFTimeInterval = 0.0025
    /// Cap offscreen buffer mounts to 1 per active scroll frame so SwiftUI's subsequent
    /// `ViewGraph` render commit stays well under the 8.3 ms 120 Hz frame budget.
    private static let maxPrewarmMountsPerScrollFrame = 1

    private let hostView = CmsRichListVirtualView()
    private var viewportObservation: NSKeyValueObservation?
    private var idleWork: DispatchWorkItem?
    private weak var enclosingScrollView: UIScrollView?

    private var engine = CmsRichListVirtualLayoutEngine()
    private var normalizedEntries: [CmsRichListEntry] = []
    private var mountedByIndex: [Int: MountedCell] = [:]
    private var freePool: [UIHostingController<AnyView>] = []
    private var cardBackdropsById: [String: CmsVirtualCardBackdropView] = [:]

    private var measuredHeightsById: [String: CGFloat] = [:]
    private var measuredRowById: [String: [String: CmsJSON]] = [:]
    private var lastAverageRowHeight: CGFloat = 76
    private var hasSeededInitialHeights = false

    private(set) var measuredWidth: CGFloat = 0
    private var yRenderOffset: CGFloat = 0
    private var lastCommittedHeight: CGFloat = 0
    private var needsIdleHeightCommit = false
    private var heightCommitScheduled = false
    private var isUpdatingFromSwiftUI = false

    private var lastSpec: CmsRichListSpec?
    private var lastQueryVersion: Int?
    private var lastStateQueryVersion: Int?
    private var lastEntryCount: Int = -1
    private var lastSectionColumn: String?
    private var lastFlipped: Set<String> = []
    private var lastEffectiveSurface: String = ""
    private var lastHasPagination = false
    private var lastPaginationHasMore = false
    private var lastPaginationLoading = false
    private var lastEnvSignature: CmsRichListVirtualEnvSignature?
    private var pendingScrollToRow: CmsRuntime.ScrollToRowRequest?
    private var lastAppliedScrollToken: String?

    private var paperColor: UIColor = .clear
    private var environment = EnvironmentValues()
    private var runtime: CmsRuntime?
    private var makeHeader: ((String, String) -> AnyView)?
    private var makeFooter: ((String) -> AnyView)?
    private var makeRow: ((CmsRichListEntry) -> AnyView)?
    private var makePagination: ((Bool) -> AnyView)?
    private var onCommittedHeightChange: ((CGFloat) -> Void)?

    override func loadView() {
        hostView.backgroundColor = .clear
        hostView.clipsToBounds = false
        hostView.onWindowChanged = { [weak self] in
            self?.handleWindowChanged()
        }
        hostView.hitTestMountedCell = { [weak self] point, event in
            self?.hitTestCell(at: point, with: event)
        }
        view = hostView
    }

    override func willMove(toParent parent: UIViewController?) {
        super.willMove(toParent: parent)
        if parent == nil {
            detachScrollListener()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        attachScrollListenerIfNeeded()
        let width = view.bounds.width
        if width > 0 {
            _ = ensureHeight(forWidth: width)
            syncVisibleWindow(fromScroll: false)
            applyPendingScrollToRowIfNeeded()
        }
    }

    func update(
        motion: CmsRichListMotion,
        entries: [CmsRichListEntry],
        sectionColumn: String?,
        effectiveSurface: String,
        hasPagination: Bool,
        paginationHasMore: Bool,
        paginationLoading: Bool,
        spec: CmsRichListSpec,
        queryVersion: Int,
        stateQueryVersion: Int,
        flipped: Set<String>,
        paperColor: UIColor,
        envSignature: CmsRichListVirtualEnvSignature,
        environment: EnvironmentValues,
        runtime: CmsRuntime,
        scrollToRow: CmsRuntime.ScrollToRowRequest? = nil,
        makeHeader: @escaping (String, String) -> AnyView,
        makeFooter: @escaping (String) -> AnyView,
        makeRow: @escaping (CmsRichListEntry) -> AnyView,
        makePagination: @escaping (Bool) -> AnyView,
        onCommittedHeightChange: @escaping (CGFloat) -> Void
    ) {
        isUpdatingFromSwiftUI = true
        defer { isUpdatingFromSwiftUI = false }

        let oldPaper = self.paperColor
        self.paperColor = paperColor
        self.environment = environment
        self.runtime = runtime
        self.makeHeader = makeHeader
        self.makeFooter = makeFooter
        self.makeRow = makeRow
        self.makePagination = makePagination
        self.onCommittedHeightChange = onCommittedHeightChange
        if let scrollToRow, scrollToRow.token != lastAppliedScrollToken {
            pendingScrollToRow = scrollToRow
        }

        let envChanged = lastEnvSignature != envSignature
        let layoutEnvChanged = lastEnvSignature.map { envSignature.layoutDiffers(from: $0) } ?? false
        let paginationChanged = lastHasPagination != hasPagination
            || lastPaginationHasMore != paginationHasMore
            || lastPaginationLoading != paginationLoading
        let dataChanged = lastSpec != spec
            || lastQueryVersion != queryVersion
            || lastStateQueryVersion != stateQueryVersion
            || lastFlipped != flipped
            || lastEntryCount != entries.count
            || lastSectionColumn != sectionColumn
            || lastEffectiveSurface != effectiveSurface
            || paginationChanged

        if envChanged || oldPaper != paperColor {
            for backdrop in cardBackdropsById.values {
                backdrop.apply(color: paperColor)
            }
        }

        if !dataChanged && !envChanged {
            applyPendingScrollToRowIfNeeded()
            return
        }

        let expanding = entries.count > lastEntryCount
        let structureChanged = lastEntryCount > 0 && lastEntryCount != entries.count
        let eligible = lastSpec == spec && !layoutEnvChanged && !paginationChanged &&
            envSignature.screenIsShown && measuredWidth > 0 && enclosingScrollView?.cmsViewportMoving == false
        var priorFrames: [String: CGRect]?
        if layoutEnvChanged || !envSignature.screenIsShown || environment.accessibilityReduceMotion {
            finishTransitions()
        }
        lastSpec = spec
        lastQueryVersion = queryVersion
        lastStateQueryVersion = stateQueryVersion
        lastFlipped = flipped
        lastEntryCount = entries.count
        lastSectionColumn = sectionColumn
        lastEffectiveSurface = effectiveSurface
        lastHasPagination = hasPagination
        lastPaginationHasMore = paginationHasMore
        lastPaginationLoading = paginationLoading
        lastEnvSignature = envSignature

        if layoutEnvChanged {
            // Recycled rows must be measured again when they re-enter the buffer.
            engine.invalidateMeasurements()
            measuredHeightsById.removeAll(keepingCapacity: true)
            measuredRowById.removeAll(keepingCapacity: true)
            hasSeededInitialHeights = false
            yRenderOffset = 0
        }

        if dataChanged {
            let built = CmsRichListVirtualLayoutEngine.build(
                entries: entries,
                sectionColumn: sectionColumn,
                sectionTitleColumn: spec.grouping?.sectionTitleColumn,
                sectionFooterColumn: spec.grouping?.sectionFooterColumn,
                sectionHeaderHidden: spec.grouping?.sectionHeaderHidden ?? false,
                effectiveSurface: effectiveSurface,
                rowGap: spec.rowGap,
                headingLift: { spec.headingLift($0, theme: runtime.theme) },
                hasPagination: hasPagination,
                defaultRowHeight: lastAverageRowHeight
            )
            var nextEngine = built.engine
            let nextEntries = built.normalizedEntries

            // Retain cached heights for items whose content did not change.
            // Because cached hostData builders reuse CoW dictionaries for untouched rows,
            // unchanged rows pass `==` in O(1) pointer equality.
            var validCachedHeights: [String: CGFloat] = [:]
            if !layoutEnvChanged && !measuredHeightsById.isEmpty {
                validCachedHeights.reserveCapacity(min(measuredHeightsById.count, nextEngine.items.count))
                for item in nextEngine.items {
                    guard let cachedH = measuredHeightsById[item.id] else { continue }
                    switch item.kind {
                    case .row(let entryIndex, _):
                        if let cachedRow = measuredRowById[item.id], cachedRow == nextEntries[entryIndex].row {
                            validCachedHeights[item.id] = cachedH
                        }
                    case .sectionHeader:
                        validCachedHeights[item.id] = cachedH
                    case .sectionFooter:
                        validCachedHeights[item.id] = cachedH
                    case .paginationFooter:
                        if !paginationChanged {
                            validCachedHeights[item.id] = cachedH
                        }
                    }
                }
            }
            nextEngine.applyCachedHeights(validCachedHeights)

            // Remap currently mounted cells by item id so untouched rows skip rootView rebuilds.
            var newIndexById: [String: Int] = [:]
            newIndexById.reserveCapacity(nextEngine.items.count)
            for (idx, item) in nextEngine.items.enumerated() {
                newIndexById[item.id] = idx
            }

            let toggle = motion.consume(changed: structureChanged,
                                        reduced: !eligible || environment.accessibilityReduceMotion ||
                                            UIAccessibility.isReduceMotionEnabled) {
                newIndexById["row:" + $0] != nil
            }
            if toggle {
                priorFrames = mountedFrames()
                finishTransitions()
            } else if structureChanged {
                finishTransitions()
            }
            let previousMounted = mountedByIndex
            mountedByIndex.removeAll(keepingCapacity: true)
            engine = nextEngine
            normalizedEntries = nextEntries

            for (_, cell) in previousMounted {
                guard let newIdx = newIndexById[cell.itemId] else {
                    if toggle && !cell.hosting.view.isHidden {
                        cell.hosting.view.isUserInteractionEnabled = false
                        cell.hosting.view.accessibilityElementsHidden = true
                        retiring.append(cell)
                    } else {
                        recycle(cell)
                    }
                    continue
                }
                cell.itemIndex = newIdx
                mountedByIndex[newIdx] = cell
                let item = engine.items[newIdx]
                let contentChanged = itemContentChanged(cell: cell, item: item)
                if envChanged || contentChanged {
                    rebind(cell: cell, item: item)
                    if measuredWidth > 0 && (layoutEnvChanged || contentChanged || !engine.measured[newIdx]) {
                        measureAndRecord(cell: cell, item: item, width: measuredWidth)
                    }
                }
            }

            // Drop backdrops for card groups that no longer exist.
            let activeCardIds = Set(engine.cardGroups.map(\.id))
            for (id, backdrop) in cardBackdropsById where !activeCardIds.contains(id) {
                backdrop.removeFromSuperview()
                cardBackdropsById.removeValue(forKey: id)
            }
        } else if envChanged {
            for (idx, cell) in mountedByIndex {
                guard engine.items.indices.contains(idx) else { continue }
                let item = engine.items[idx]
                rebind(cell: cell, item: item)
                if layoutEnvChanged, measuredWidth > 0 {
                    measureAndRecord(cell: cell, item: item, width: measuredWidth)
                }
            }
        }

        if measuredWidth > 0 {
            if !hasSeededInitialHeights {
                seedInitialItemsIfNeeded(width: measuredWidth)
            }
            repositionMountedViews()
            syncVisibleWindow(fromScroll: false)
            if let priorFrames { animateDisclosure(from: priorFrames, expanding: expanding) }
            applyPendingScrollToRowIfNeeded()
            if abs(ceil(engine.totalHeight) - lastCommittedHeight) > 0.5 {
                scheduleIdleHeightCommit()
            }
        }
    }

    // Work only on mounted cells. Retiring rows remain noninteractive until
    // their fade finishes, and never enter the reuse pool mid-animation.
    private var retiring: [MountedCell] = []
    private var transitionEnd: DispatchWorkItem?
    private var transitionID = 0

    private func mountedFrames() -> [String: CGRect] {
        var frames = [String: CGRect]()
        for cell in mountedByIndex.values where !cell.hosting.view.isHidden {
            let layer = cell.hosting.view.layer
            frames[cell.itemId] = (layer.presentation() ?? layer).frame
        }
        for (key, backdrop) in cardBackdropsById where !backdrop.isHidden {
            frames[key] = (backdrop.layer.presentation() ?? backdrop.layer).frame
        }
        return frames
    }

    private func animateDisclosure(from previous: [String: CGRect], expanding: Bool) {
        let travel = CmsRichListMotion.travel
        let fade = CmsRichListMotion.fade
        func interpolate(_ layer: CALayer, _ property: String, _ start: CGFloat, _ end: CGFloat,
                         delay: Double, span: Double, timing: CAMediaTimingFunctionName) {
            guard abs(start - end) > 0.1 else { return }
            let animation = CABasicAnimation(keyPath: property)
            animation.fromValue = start
            animation.toValue = end
            animation.timingFunction = CAMediaTimingFunction(name: timing)
            animation.duration = CmsRichListMotion.duration * span
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + CmsRichListMotion.duration * delay
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: "disclosure." + property)
        }
        func move(_ layer: CALayer, _ property: String, _ start: CGFloat, _ end: CGFloat) {
            interpolate(layer, property, start, end, delay: expanding ? 0 : fade,
                        span: travel, timing: expanding ? .easeOut : .easeIn)
        }
        // Never paint incoming labels on top of moving siblings. Restrict
        // geometry and fades to the mounted window, including its buffer.
        let removed = retiring.reduce(CGRect.null) { $0.union($1.hosting.view.frame) }
        var inserted = CGRect.null
        for cell in mountedByIndex.values where !cell.hosting.view.isHidden && previous[cell.itemId] == nil {
            inserted = inserted.union(cell.hosting.view.frame)
        }
        for cell in retiring {
            let layer = cell.hosting.view.layer
            let delay = CmsRichListMotion.fadeDelay(layer.frame, band: removed, opening: false)
            interpolate(layer, "opacity", CGFloat(layer.presentation()?.opacity ?? 1), 0,
                        delay: delay, span: fade, timing: .easeInEaseOut)
        }
        for cell in mountedByIndex.values where !cell.hosting.view.isHidden {
            let layer = cell.hosting.view.layer
            let end = layer.position.y
            if let frame = previous[cell.itemId] {
                move(layer, "position.y", frame.midY, end)
            } else if !expanding, !removed.isNull, layer.frame.minY >= removed.minY {
                // Newly visible rows entering the viewport from below.
                move(layer, "position.y", end + removed.height, end)
            } else {
                let delay = CmsRichListMotion.fadeDelay(layer.frame, band: inserted, opening: true)
                interpolate(layer, "opacity", 0, 1, delay: delay, span: fade, timing: .easeInEaseOut)
            }
        }
        for (key, backdrop) in cardBackdropsById where !backdrop.isHidden {
            guard let old = previous[key] else { continue }
            move(backdrop.layer, "position.y", old.midY, backdrop.frame.midY)
            move(backdrop.layer, "bounds.size.height", old.height, backdrop.frame.height)
        }
        let id = transitionID
        let work = DispatchWorkItem { [weak self] in
            if self?.transitionID == id { self?.finishTransitions() }
        }
        transitionEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + CmsRichListMotion.duration, execute: work)
    }

    private func clearMotion(_ layer: CALayer) {
        for key in ["position.y", "opacity", "bounds.size.height"] {
            layer.removeAnimation(forKey: "disclosure." + key)
        }
    }

    private func finishTransitions() {
        guard transitionEnd != nil || !retiring.isEmpty else { return }
        transitionID &+= 1
        transitionEnd?.cancel()
        transitionEnd = nil
        for cell in retiring { recycle(cell) }
        retiring.removeAll()
        for cell in mountedByIndex.values { clearMotion(cell.hosting.view.layer) }
        for backdrop in cardBackdropsById.values { clearMotion(backdrop.layer) }
    }

    func ensureHeight(forWidth width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let widthChanged = abs(width - measuredWidth) > 0.5
        if widthChanged {
            measuredWidth = width
            measuredHeightsById.removeAll(keepingCapacity: true)
            measuredRowById.removeAll(keepingCapacity: true)
            engine.invalidateMeasurements()
            hasSeededInitialHeights = false
            yRenderOffset = 0
            for (idx, cell) in mountedByIndex {
                guard engine.items.indices.contains(idx) else { continue }
                measureAndRecord(cell: cell, item: engine.items[idx], width: width)
            }
        }
        if !hasSeededInitialHeights {
            seedInitialItemsIfNeeded(width: width)
        }
        // UIKit probes this during scrolling too. Only an idle callback to
        // SwiftUI can mark a height as committed, otherwise later rows may
        // extend past the scrollable page even after deceleration ends.
        let height = ceil(engine.totalHeight)
        if abs(height - lastCommittedHeight) > 0.5 && !needsIdleHeightCommit {
            scheduleIdleHeightCommit()
        }
        return height
    }

    private func seedInitialItemsIfNeeded(width: CGFloat) {
        guard !hasSeededInitialHeights, width > 0, !engine.items.isEmpty else { return }
        _ = view // Ensure loadView() has executed so mounted cells attach as subviews.
        let count = min(engine.items.count, Self.initialSeedCount)
        var rowHeightSum: CGFloat = 0
        var rowHeightCount = 0

        for idx in 0..<count {
            let item = engine.items[idx]
            let cell = mountedByIndex[idx] ?? dequeueAndMountCell(at: idx, item: item)
            if !engine.measured[idx] {
                measureAndRecord(cell: cell, item: item, width: width)
            }
            if case .row = item.kind {
                rowHeightSum += engine.heights[idx]
                rowHeightCount += 1
            }
        }

        if rowHeightCount > 0 {
            lastAverageRowHeight = max(24, (rowHeightSum / CGFloat(rowHeightCount)).rounded())
            engine.seedUnmeasuredRowHeights(with: lastAverageRowHeight)
        }
        hasSeededInitialHeights = true
        repositionMountedViews()
        updateCardBackdrops(minY: 0, maxY: max(1200, engine.totalHeight > 0 ? min(engine.totalHeight, 1600) : 1200))
    }

    private func handleWindowChanged() {
        if view.window == nil {
            detachScrollListener()
        } else {
            attachScrollListenerIfNeeded()
            if measuredWidth > 0 {
                syncVisibleWindow(fromScroll: false)
            }
        }
    }

    private func attachScrollListenerIfNeeded() {
        guard view.window != nil else { return }
        if let existing = enclosingScrollView,
           existing.window != nil,
           view.isDescendant(of: existing)
            || ((existing as? CmsSectionScrollView)?.contentViewport.map { view.isDescendant(of: $0) } ?? false) {
            return
        }
        detachScrollListener()
        // The page's own scroll view wherever it is above, else the nearest one: a form's, a
        // sheet's, or a page SwiftUI scrolls.
        var nearest: UIScrollView?
        var page: CmsSectionScrollView?
        var ancestor = view.superview
        while let current = ancestor, page == nil {
            page = (current as? CmsSectionScrollView)
                ?? (current as? CmsSectionContentViewportView)?.associatedScrollView
            if nearest == nil { nearest = current as? UIScrollView }
            ancestor = current.superview
        }
        guard let scroller = page ?? nearest else { return }
        enclosingScrollView = scroller
        hostView.enclosingScrollView = scroller
        if let page {
            page.addViewportListener(
                owner: self,
                onScroll: { [weak self] in self?.viewportScrolled() },
                onIdle: { [weak self] in self?.handleViewportIdle() }
            )
        } else {
            // Followed without taking its delegate. It says nothing when it comes to rest.
            viewportObservation = scroller.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                MainActor.assumeIsolated { self?.viewportChanged() }
            }
        }
    }

    private func detachScrollListener() {
        finishTransitions()
        (enclosingScrollView as? CmsSectionScrollView)?.removeViewportListener(owner: self)
        viewportObservation?.invalidate()
        viewportObservation = nil
        idleWork?.cancel()
        idleWork = nil
        enclosingScrollView = nil
        hostView.enclosingScrollView = nil
    }

    private func viewportScrolled() {
        if enclosingScrollView?.cmsViewportMoving == true { finishTransitions() }
        syncVisibleWindow(fromScroll: true)
    }

    private func viewportChanged() {
        viewportScrolled()
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.handleViewportIdle() }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func handleViewportIdle() {
        syncVisibleWindow(fromScroll: false)
        commitIdleHeightIfNeeded()
    }

    private func syncVisibleWindow(fromScroll: Bool) {
        guard measuredWidth > 0, !engine.items.isEmpty else { return }
        guard let scroller = enclosingScrollView else {
            repositionMountedViews()
            return
        }
        // The page's own answer, not whether the rows are told they are shown: a page kept in
        // place (`cmsKeepsSectionsInPlace`) has its rows there while they are not. A scroll view
        // that isn't a page's has none to give: there it is what the rows are told.
        let screenShown = (scroller as? CmsSectionScrollView)?.isViewportScreenShown
            ?? (scroller.window != nil && (lastEnvSignature?.screenIsShown ?? true))
        if !screenShown {
            for cell in mountedByIndex.values where !cell.hosting.view.isHidden {
                cell.hosting.view.isHidden = true
            }
            for backdrop in cardBackdropsById.values where !backdrop.isHidden {
                backdrop.isHidden = true
            }
            return
        }

        let scrollerBounds = (scroller as? CmsSectionScrollView)?.pageBounds ?? scroller.bounds
        let visibleRect = scroller.convert(scrollerBounds, to: view)
        let viewportHeight = max(scrollerBounds.height, 600)
        let engineVisMinY = visibleRect.minY - yRenderOffset
        let engineVisMaxY = visibleRect.maxY - yRenderOffset
        let isScrolling = fromScroll || scroller.cmsViewportMoving

        let bufferAhead = max(viewportHeight * 0.85, 650)
        let keepMargin = bufferAhead + 260

        let visibleRange = engine.visibleIndexRange(minY: engineVisMinY, maxY: engineVisMaxY)
        let bufferRange = engine.visibleIndexRange(minY: engineVisMinY - bufferAhead, maxY: engineVisMaxY + bufferAhead)
        let keepRange = engine.visibleIndexRange(minY: engineVisMinY - keepMargin, maxY: engineVisMaxY + keepMargin)

        // 1. Recycle cells outside the hysteresis keep window first so newly entering
        //    rows immediately pop them from `freePool` with zero fresh allocations.
        var toRecycle: [Int] = []
        for idx in mountedByIndex.keys where !keepRange.contains(idx) {
            toRecycle.append(idx)
        }
        for idx in toRecycle {
            if let cell = mountedByIndex.removeValue(forKey: idx) {
                recycle(cell)
            }
        }

        // 2. Mount visible cells unconditionally (never leave a blank gap on screen).
        let frameStart = CACurrentMediaTime()
        var geometryChanged = false

        for idx in visibleRange where mountedByIndex[idx] == nil {
            if mountAndMeasureIfNeeded(at: idx, visibleMinY: engineVisMinY, isScrolling: isScrolling) {
                geometryChanged = true
            }
        }

        // 3. Pre-warm offscreen buffer cells closest-to-viewport first, bounded by a tight
        //    per-frame budget and cell cap during active scroll so fast flings never spike
        //    SwiftUI's post-scroll `ViewGraph` commit on 120 Hz displays.
        if !bufferRange.isEmpty {
            let belowStart = min(visibleRange.upperBound, bufferRange.upperBound)
            let aboveEnd = max(visibleRange.lowerBound, bufferRange.lowerBound)
            var belowIdx = belowStart
            var aboveIdx = aboveEnd - 1
            var prewarmedThisFrame = 0

            while belowIdx < bufferRange.upperBound || aboveIdx >= bufferRange.lowerBound {
                if isScrolling && (prewarmedThisFrame >= Self.maxPrewarmMountsPerScrollFrame
                    || (CACurrentMediaTime() - frameStart) > Self.scrollPrewarmBudgetSec) {
                    break
                }
                if belowIdx < bufferRange.upperBound {
                    if mountedByIndex[belowIdx] == nil {
                        if mountAndMeasureIfNeeded(at: belowIdx, visibleMinY: engineVisMinY, isScrolling: isScrolling) {
                            geometryChanged = true
                        }
                        prewarmedThisFrame += 1
                    }
                    belowIdx += 1
                }
                if isScrolling && (prewarmedThisFrame >= Self.maxPrewarmMountsPerScrollFrame
                    || (CACurrentMediaTime() - frameStart) > Self.scrollPrewarmBudgetSec) {
                    break
                }
                if aboveIdx >= bufferRange.lowerBound {
                    if mountedByIndex[aboveIdx] == nil {
                        if mountAndMeasureIfNeeded(at: aboveIdx, visibleMinY: engineVisMinY, isScrolling: isScrolling) {
                            geometryChanged = true
                        }
                        prewarmedThisFrame += 1
                    }
                    aboveIdx -= 1
                }
            }
        }

        // 4. Position all mounted cells and visible card backdrops.
        repositionMountedViews()
        updateCardBackdrops(minY: engineVisMinY - keepMargin, maxY: engineVisMaxY + keepMargin)

        if geometryChanged {
            needsIdleHeightCommit = true
        }
        if !isScrolling && needsIdleHeightCommit {
            commitIdleHeightIfNeeded()
        }
    }

    /// Mounts `index`, measures it only if unmeasured at the current width/content,
    /// and compensates `yRenderOffset` when an item strictly above the viewport changes height.
    /// Returns `true` if `engine` geometry changed.
    private func mountAndMeasureIfNeeded(at index: Int, visibleMinY: CGFloat, isScrolling: Bool) -> Bool {
        let item = engine.items[index]
        let cell = dequeueAndMountCell(at: index, item: item)
        guard !engine.measured[index] else { return false }

        let oldMaxY = engine.originsY[index] + engine.heights[index]
        let delta = measureAndRecord(cell: cell, item: item, width: measuredWidth)
        guard abs(delta) > 0.25 else { return false }

        // If an unmeasured item strictly above the visible screen changed height while
        // scrolling upward into unvisited rows, pin every on-screen row to its exact pixel
        // via `yRenderOffset` instead of mutating `scrollView.contentOffset` mid-deceleration.
        if isScrolling && oldMaxY <= visibleMinY + 1 {
            yRenderOffset -= delta
        }
        return true
    }

    private func dequeueAndMountCell(at index: Int, item: CmsRichListVirtualLayoutEngine.Item) -> MountedCell {
        let rootView = buildCellRootView(for: item)
        let hosting: UIHostingController<AnyView>
        if let recycled = freePool.popLast() {
            recycled.rootView = rootView
            hosting = recycled
        } else {
            let created = UIHostingController(rootView: rootView)
            created.sizingOptions = []
            created.safeAreaRegions = []
            created.view.backgroundColor = .clear
            addChild(created)
            view.addSubview(created.view)
            created.didMove(toParent: self)
            hosting = created
        }
        let cell = MountedCell(hosting: hosting, itemId: item.id, itemIndex: index)
        recordBoundContent(on: cell, item: item)
        mountedByIndex[index] = cell
        return cell
    }

    private func recycle(_ cell: MountedCell) {
        let view = cell.hosting.view!
        if transitionEnd != nil || !view.isUserInteractionEnabled {
            clearMotion(view.layer)
            view.isUserInteractionEnabled = true
            view.accessibilityElementsHidden = false
        }
        view.isHidden = true
        if freePool.count < Self.maxPoolSize {
            freePool.append(cell.hosting)
        } else {
            cell.hosting.willMove(toParent: nil)
            cell.hosting.view.removeFromSuperview()
            cell.hosting.removeFromParent()
        }
    }

    private func rebind(cell: MountedCell, item: CmsRichListVirtualLayoutEngine.Item) {
        cell.hosting.rootView = buildCellRootView(for: item)
        recordBoundContent(on: cell, item: item)
    }

    @discardableResult
    private func measureAndRecord(
        cell: MountedCell,
        item: CmsRichListVirtualLayoutEngine.Item,
        width: CGFloat
    ) -> CGFloat {
        let proposal = CGSize(width: width, height: .greatestFiniteMagnitude)
        let measuredH = max(1, ceil(cell.hosting.sizeThatFits(in: proposal).height))
        measuredHeightsById[item.id] = measuredH
        if case .row(let entryIndex, _) = item.kind, normalizedEntries.indices.contains(entryIndex) {
            measuredRowById[item.id] = normalizedEntries[entryIndex].row
        }
        return engine.updateHeight(at: cell.itemIndex, to: measuredH)
    }

    private func itemContentChanged(cell: MountedCell, item: CmsRichListVirtualLayoutEngine.Item) -> Bool {
        switch item.kind {
        case .row(let entryIndex, _):
            guard normalizedEntries.indices.contains(entryIndex) else { return true }
            return cell.boundRow != normalizedEntries[entryIndex].row
        case .sectionHeader(let title, _):
            return cell.boundHeaderTitle != title
        case .sectionFooter(let text):
            return cell.boundFooterText != text
        case .paginationFooter(let showDivider):
            guard let bound = cell.boundPagination else { return true }
            return bound.hasMore != lastPaginationHasMore
                || bound.loading != lastPaginationLoading
                || bound.showDivider != showDivider
        }
    }

    private func recordBoundContent(on cell: MountedCell, item: CmsRichListVirtualLayoutEngine.Item) {
        switch item.kind {
        case .row(let entryIndex, _):
            cell.boundRow = normalizedEntries.indices.contains(entryIndex) ? normalizedEntries[entryIndex].row : nil
            cell.boundHeaderTitle = nil
            cell.boundFooterText = nil
            cell.boundPagination = nil
        case .sectionHeader(let title, _):
            cell.boundRow = nil
            cell.boundHeaderTitle = title
            cell.boundFooterText = nil
            cell.boundPagination = nil
        case .sectionFooter(let text):
            cell.boundRow = nil
            cell.boundHeaderTitle = nil
            cell.boundFooterText = text
            cell.boundPagination = nil
        case .paginationFooter(let showDivider):
            cell.boundRow = nil
            cell.boundHeaderTitle = nil
            cell.boundFooterText = nil
            cell.boundPagination = (lastPaginationHasMore, lastPaginationLoading, showDivider)
        }
    }

    private func buildCellRootView(for item: CmsRichListVirtualLayoutEngine.Item) -> AnyView {
        let inner: AnyView
        switch item.kind {
        case .sectionHeader(let title, let surface):
            inner = makeHeader?(title, surface) ?? AnyView(EmptyView())
        case .sectionFooter(let text):
            inner = makeFooter?(text) ?? AnyView(EmptyView())
        case .row(let entryIndex, _):
            if normalizedEntries.indices.contains(entryIndex), let makeRow {
                inner = makeRow(normalizedEntries[entryIndex])
            } else {
                inner = AnyView(EmptyView())
            }
        case .paginationFooter(let showDivider):
            inner = makePagination?(showDivider) ?? AnyView(EmptyView())
        }
        let bridged = CmsVirtualCellBridge(itemId: item.id, content: inner) { [weak self] id, height in
            self?.cellReportedHeight(itemId: id, height: height)
        }
        .cmsInheriting(environment)

        if let runtime {
            return AnyView(bridged.environmentObject(runtime))
        }
        return AnyView(bridged)
    }

    private func cellReportedHeight(itemId: String, height: CGFloat) {
        guard height.isFinite, height > 0.5, !isUpdatingFromSwiftUI else { return }
        if let scroller = enclosingScrollView, scroller.cmsViewportMoving { return }
        guard let (_, cell) = mountedByIndex.first(where: { $0.value.itemId == itemId }),
              engine.items.indices.contains(cell.itemIndex)
        else { return }
        let currentH = engine.heights[cell.itemIndex]
        guard abs(height - currentH) > 1.0 else { return }

        measuredHeightsById[itemId] = height
        engine.updateHeight(at: cell.itemIndex, to: height)
        repositionMountedViews()
        if let scroller = enclosingScrollView {
            let visibleRect = scroller.convert(scroller.bounds, to: view)
            let margin = max(scroller.bounds.height, 600)
            updateCardBackdrops(minY: visibleRect.minY - margin, maxY: visibleRect.maxY + margin)
        }
        scheduleIdleHeightCommit()
    }

    private func repositionMountedViews() {
        for (idx, cell) in mountedByIndex {
            guard engine.items.indices.contains(idx) else { continue }
            let target = CGRect(
                x: 0,
                y: engine.originsY[idx] + yRenderOffset,
                width: measuredWidth,
                height: engine.heights[idx]
            )
            let cur = cell.hosting.view.frame
            if abs(cur.origin.x - target.origin.x) > 0.25
                || abs(cur.origin.y - target.origin.y) > 0.25
                || abs(cur.size.width - target.size.width) > 0.25
                || abs(cur.size.height - target.size.height) > 0.25 {
                cell.hosting.view.frame = target
            }
            if cell.hosting.view.isHidden {
                cell.hosting.view.isHidden = false
            }
        }
    }

    private func updateCardBackdrops(minY: CGFloat, maxY: CGFloat) {
        guard !engine.cardGroups.isEmpty else {
            for backdrop in cardBackdropsById.values where !backdrop.isHidden {
                backdrop.isHidden = true
            }
            return
        }
        let visibleGroups = engine.intersectingCardGroups(minY: minY, maxY: maxY)
        var visibleIds = Set<String>()
        visibleIds.reserveCapacity(visibleGroups.count)

        for group in visibleGroups {
            visibleIds.insert(group.id)
            let backdrop: CmsVirtualCardBackdropView
            if let existing = cardBackdropsById[group.id] {
                backdrop = existing
            } else {
                let created = CmsVirtualCardBackdropView()
                created.apply(color: paperColor)
                view.insertSubview(created, at: 0)
                cardBackdropsById[group.id] = created
                backdrop = created
            }
            let target = CGRect(
                x: 0,
                y: group.minY + yRenderOffset,
                width: measuredWidth,
                height: group.height
            )
            if abs(backdrop.frame.origin.y - target.origin.y) > 0.25
                || abs(backdrop.frame.size.width - target.size.width) > 0.25
                || abs(backdrop.frame.size.height - target.size.height) > 0.25 {
                backdrop.frame = target
            }
            if backdrop.isHidden {
                backdrop.isHidden = false
            }
        }

        for (id, backdrop) in cardBackdropsById where !visibleIds.contains(id) {
            if !backdrop.isHidden {
                backdrop.isHidden = true
            }
        }
    }

    private func commitIdleHeightIfNeeded() {
        guard let scroller = enclosingScrollView, !scroller.cmsViewportMoving else { return }
        if abs(yRenderOffset) > 0.25 {
            let correction = -yRenderOffset
            yRenderOffset = 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            repositionMountedViews()
            let minOffset = -scroller.contentInset.top
            let maxOffset = max(minOffset, scroller.contentSize.height - scroller.bounds.height + scroller.contentInset.bottom)
            let targetY = min(maxOffset, max(minOffset, scroller.contentOffset.y + correction))
            if abs(targetY - scroller.contentOffset.y) > 0.25 {
                scroller.contentOffset.y = targetY
            }
            let visibleRect = scroller.convert(scroller.bounds, to: view)
            let margin = max(scroller.bounds.height, 600)
            updateCardBackdrops(minY: visibleRect.minY - margin, maxY: visibleRect.maxY + margin)
            CATransaction.commit()
        }
        needsIdleHeightCommit = false
        let nextHeight = ceil(engine.totalHeight)
        guard abs(nextHeight - lastCommittedHeight) > 0.5 else { return }
        scheduleIdleHeightCommit()
    }

    private func scheduleIdleHeightCommit() {
        guard !heightCommitScheduled else { return }
        heightCommitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.heightCommitScheduled = false
            if let scroller = self.enclosingScrollView, scroller.cmsViewportMoving {
                self.needsIdleHeightCommit = true
                return
            }
            let nextHeight = ceil(self.engine.totalHeight)
            guard abs(nextHeight - self.lastCommittedHeight) > 0.5 else { return }
            self.lastCommittedHeight = nextHeight
            self.onCommittedHeightChange?(nextHeight)
        }
    }

    private func applyPendingScrollToRowIfNeeded() {
        guard let req = pendingScrollToRow,
              req.token != lastAppliedScrollToken,
              measuredWidth > 0,
              let scroller = enclosingScrollView,
              scroller.bounds.height > 0,
              let idx = engine.items.firstIndex(where: { $0.id == "row:\(req.rowId)" })
        else { return }
        lastAppliedScrollToken = req.token
        pendingScrollToRow = nil
        func place(of index: Int) -> CGRect {
            view.convert(CGRect(x: 0, y: engine.originsY[index] + yRenderOffset, width: measuredWidth, height: engine.heights[index]), to: scroller)
        }
        if let to = req.offset(for: place(of: idx), in: scroller) {
            scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: to), animated: false)
        }
        syncVisibleWindow(fromScroll: false)
        DispatchQueue.main.async { [weak self] in
            guard let self, let scroller = self.enclosingScrollView,
                  let settledIdx = self.engine.items.firstIndex(where: { $0.id == "row:\(req.rowId)" }) else { return }
            let settled = self.view.convert(CGRect(x: 0, y: self.engine.originsY[settledIdx] + self.yRenderOffset, width: self.measuredWidth, height: self.engine.heights[settledIdx]), to: scroller)
            if let to = req.offset(for: settled, in: scroller), abs(to - scroller.contentOffset.y) > 2 {
                scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: to), animated: false)
                self.syncVisibleWindow(fromScroll: false)
            }
        }
    }

    private func hitTestCell(at point: CGPoint, with event: UIEvent?) -> UIView? {
        for cell in mountedByIndex.values {
            guard let cellView = cell.hosting.view, !cellView.isHidden else { continue }
            if cellView.frame.contains(point) {
                let local = cellView.convert(point, from: view)
                if let hit = cellView.hitTest(local, with: event) {
                    return hit
                }
            }
        }
        return nil
    }
}

/// Zero-size one-shot anchor attached only to the single non-virtualized `richList` row
/// matching `runtime.scrollToRow?.rowId` so enclosing `UIScrollView`s scroll it into view.
struct CmsScrollToRowAnchor: UIViewRepresentable {
    let request: CmsRuntime.ScrollToRowRequest

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let v = AnchorView()
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        v.backgroundColor = .clear
        v.onMovedToWindow = { [weak coordinator = context.coordinator] view in
            coordinator?.scrollIfNeeded(from: view, request)
        }
        return v
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        uiView.onMovedToWindow = { [weak coordinator = context.coordinator] view in
            coordinator?.scrollIfNeeded(from: view, request)
        }
        context.coordinator.scrollIfNeeded(from: uiView, request)
    }

    final class AnchorView: UIView {
        var onMovedToWindow: ((UIView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { onMovedToWindow?(self) }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            if window != nil { onMovedToWindow?(self) }
        }
    }

    @MainActor
    final class Coordinator {
        private var appliedToken: String?

        func scrollIfNeeded(from view: UIView, _ request: CmsRuntime.ScrollToRowRequest) {
            guard appliedToken != request.token, view.window != nil else { return }
            guard let scroller = findEnclosingScrollView(from: view), scroller.bounds.height > 0 else { return }
            appliedToken = request.token
            performScroll(request, from: view, in: scroller)
            DispatchQueue.main.async { [weak view, weak scroller] in
                guard let view, let scroller else { return }
                self.performScroll(request, from: view, in: scroller)
            }
        }

        private func performScroll(_ request: CmsRuntime.ScrollToRowRequest, from view: UIView, in scroller: UIScrollView) {
            guard let targetY = request.offset(for: view.convert(view.bounds, to: scroller), in: scroller) else { return }
            if abs(targetY - scroller.contentOffset.y) > 1 {
                scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: targetY), animated: false)
            }
        }

        private func findEnclosingScrollView(from view: UIView) -> UIScrollView? {
            var ancestor = view.superview
            while let current = ancestor {
                if let viewport = current as? CmsSectionContentViewportView, let scroller = viewport.associatedScrollView {
                    return scroller
                }
                if let sv = current as? UIScrollView, sv.alwaysBounceVertical || sv.contentSize.height > sv.bounds.height || current is CmsSectionScrollView {
                    return sv
                }
                ancestor = current.superview
            }
            return nil
        }
    }
}
#endif
