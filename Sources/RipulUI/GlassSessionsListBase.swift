import Combine
import SwiftUI
import UniformTypeIdentifiers
import Foundation
#if os(iOS)
import UIKit
#endif

/// Header strip for the agents panel: first-class native tag filter tabs
/// ("All" plus the top 5 most common tags), expanding to fill the available
/// horizontal space beside Select and scrolling cleanly if tags overflow.
///
/// While rows are selected in select mode, tapping a tag pill applies that
/// tag to the selected rows instead of filtering. While an agent row is being
/// dragged, the tag pills enlarge into drop targets that tag the dragged
/// row(s).
@available(iOS 26.0, macOS 26.0, *)
package struct SessionsHeaderLozenges: View {
    package let topTags: [String]
    package let activeTag: String?
    package var isApplyingToSelection: Bool = false
    package var appliedToAllSelectedTags: Set<String> = []
    package var isDragTargetMode: Bool = false
    package let onSelectTagFilter: (String?) -> Void
    package var onApplyTag: ((String) -> Void)? = nil
    package var onDropToTag: ((String, String) -> Void)? = nil
    package var onDragSessionEnded: (() -> Void)? = nil
    package var onTabBarHeightChange: ((CGFloat) -> Void)? = nil
    package var onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil

    @State private var dropTargetState = SessionQuickTagFilters.DragDropTargetState()
    #if !os(iOS)
    @State private var availableWidth: CGFloat = 0
    #endif

    private var showsInteractiveChips: Bool {
        (isDragTargetMode || isApplyingToSelection) && !topTags.isEmpty
    }

    private var filterTabTags: [String] {
        SessionQuickTagFilters.tabTags(topTags: topTags, activeTag: activeTag)
    }

    package var body: some View {
        let tabTags = filterTabTags
        if showsInteractiveChips || !tabTags.isEmpty {
            Group {
                if showsInteractiveChips {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: isDragTargetMode ? 8 : 6) {
                            ForEach(topTags, id: \.self) { tag in
                                let alreadyOnAllSelected = isApplyingToSelection
                                    && appliedToAllSelectedTags.contains(tag.lowercased())
                                let isTargeted = isDragTargetMode && dropTargetState.isTargeted(tag)
                                let isDimmed = dropTargetState.isDimmed(tag, isDragTargetMode: isDragTargetMode)
                                SessionTagQuickFilterChip(
                                    tag: tag,
                                    isSelected: false,
                                    isApplyingToSelection: isApplyingToSelection,
                                    alreadyOnAllSelected: alreadyOnAllSelected,
                                    isDragTarget: isDragTargetMode,
                                    isDropTargeted: isTargeted,
                                    isDimmedForDrag: isDimmed,
                                    onDropTargetChanged: { targeted in
                                        if targeted {
                                            dropTargetState.enter(tag)
                                        } else {
                                            dropTargetState.exit(tag)
                                        }
                                    },
                                    onDropPayload: onDropToTag.map { handler in { carried in handler(carried, tag) } },
                                    onDragSessionEnded: {
                                        dropTargetState.reset()
                                        onDragSessionEnded?()
                                    }
                                ) {
                                    onApplyTag?(tag)
                                }
                                .zIndex(isTargeted ? 10 : 0)
                            }
                        }
                        .padding(.vertical, isDragTargetMode ? 8 : 2)
                        .padding(.horizontal, isDragTargetMode ? 8 : 0)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .scrollEdgeEffectHidden(true, for: .all)
                } else {
                    #if os(iOS)
                    SessionTagFilterTabs(
                        tabTags: tabTags,
                        activeTag: activeTag,
                        onSelectTagFilter: onSelectTagFilter,
                        onTabWidthsChange: onTabWidthsChange
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        onTabBarHeightChange?(height)
                    }
                    .padding(.vertical, 2)
                    #else
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            SessionTagFilterTabs(
                                tabTags: tabTags,
                                activeTag: activeTag,
                                availableWidth: availableWidth,
                                onSelectTagFilter: onSelectTagFilter
                            )
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                onTabBarHeightChange?(height)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        if abs(availableWidth - width) >= 0.25 {
                            availableWidth = width
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .scrollEdgeEffectHidden(true, for: .all)
                    #endif
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .animation(.spring(duration: 0.22, bounce: 0.18), value: isDragTargetMode)
            .onChange(of: isDragTargetMode) { _, active in
                if !active { dropTargetState.reset() }
            }
            .uiKitIdentifier("GlassSessionsList.tagQuickFilters")
        }
    }

    package init(
        topTags: [String],
        activeTag: String?,
        isApplyingToSelection: Bool = false,
        appliedToAllSelectedTags: Set<String> = [],
        isDragTargetMode: Bool = false,
        onSelectTagFilter: @escaping (String?) -> Void,
        onApplyTag: ((String) -> Void)? = nil,
        onDropToTag: ((String, String) -> Void)? = nil,
        onDragSessionEnded: (() -> Void)? = nil,
        onTabBarHeightChange: ((CGFloat) -> Void)? = nil,
        onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil
    ) {
        self.topTags = topTags
        self.activeTag = activeTag
        self.isApplyingToSelection = isApplyingToSelection
        self.appliedToAllSelectedTags = appliedToAllSelectedTags
        self.isDragTargetMode = isDragTargetMode
        self.onSelectTagFilter = onSelectTagFilter
        self.onApplyTag = onApplyTag
        self.onDropToTag = onDropToTag
        self.onDragSessionEnded = onDragSessionEnded
        self.onTabBarHeightChange = onTabBarHeightChange
        self.onTabWidthsChange = onTabWidthsChange
    }
}

/// First-class native segmented tabs for filtering agents by tag ("All" plus
/// the top tags). Uses `UISegmentedControl` with content-apportioned segment
/// widths on iOS / Catalyst, filling the available horizontal header width
/// when all tabs fit and scrolling smoothly when they overflow; falls back to
/// SwiftUI's segmented `Picker` on macOS.
@available(iOS 26.0, macOS 26.0, *)
struct SessionTagFilterTabs: View {
    let tabTags: [String]
    let activeTag: String?
    var availableWidth: CGFloat = 0
    let onSelectTagFilter: (String?) -> Void
    var onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil

    private var titles: [String] {
        [SessionQuickTagFilters.allTabTitle] + tabTags.map(SessionQuickTagFilters.label(for:))
    }

    private var selectedIndex: Int {
        SessionQuickTagFilters.selectedTabIndex(activeTag: activeTag, in: tabTags)
    }

    var body: some View {
        #if os(iOS)
        SessionTagSegmentedControl(
            titles: titles,
            selectedIndex: selectedIndex,
            availableWidth: availableWidth,
            onSelectIndex: { index in
                onSelectTagFilter(SessionQuickTagFilters.tagFilter(forTabIndex: index, in: tabTags))
            },
            onTabWidthsChange: onTabWidthsChange
        )
        #else
        Picker("Filter by tag", selection: Binding(
            get: { selectedIndex },
            set: { index in
                onSelectTagFilter(SessionQuickTagFilters.tagFilter(forTabIndex: index, in: tabTags))
            }
        )) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Text(title).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(minWidth: availableWidth > 0 ? availableWidth : nil)
        .fixedSize(horizontal: availableWidth <= 0, vertical: true)
        .accessibilityLabel("Filter by tag")
        .uiKitIdentifier("GlassSessionsList.tagQuickFilters.tabs")
        #endif
    }
}

#if os(iOS)
/// Horizontal scroll container around `UISegmentedControl` for tag filter tabs.
/// Expands the segmented control to fill its viewport when all tabs fit (keeping
/// `clipsToBounds = false` and `cornerRadius = 0` so there is zero offscreen
/// `roundedClip` pass and iOS 26 Liquid Glass thumb optics stay unclipped), and
/// enables horizontal scrolling with a matching capsule clip only while segments
/// overflow the viewport — preventing a sharp rectangular right edge on narrow
/// headers such as closed Duo portrait.
@available(iOS 26.0, *)
final class SessionTagSegmentedScrollView: UIScrollView {
    let control = UISegmentedControl()
    var onLayoutWidthChanged: ((CGFloat) -> Void)?
    var onWidthsChanged: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)?
    private var lastReportedLayoutWidth: CGFloat = 0
    private var lastReportedViewportWidth: CGFloat = 0
    private var lastReportedNaturalWidth: CGFloat = 0
    private var widthsNotificationScheduled = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        bounces = true
        delaysContentTouches = false
        canCancelContentTouches = true
        contentInsetAdjustmentBehavior = .never
        topEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true
        backgroundColor = .clear
        clipsToBounds = false

        control.apportionsSegmentWidthsByContent = true
        control.accessibilityLabel = "Filter by tag"
        control.accessibilityIdentifier = "GlassSessionsList.tagQuickFilters.tabs"
        addSubview(control)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }

    var naturalControlSize: CGSize {
        let intrinsic = control.intrinsicContentSize
        let fallback = control.sizeThatFits(.zero)
        let width = ceil((intrinsic.width != UIView.noIntrinsicMetric && intrinsic.width > 0)
            ? intrinsic.width
            : fallback.width)
        let height = ceil((intrinsic.height != UIView.noIntrinsicMetric && intrinsic.height > 0)
            ? intrinsic.height
            : fallback.height)
        return CGSize(width: width, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let viewportWidth = bounds.width
        let viewportHeight = bounds.height
        guard viewportWidth > 0, viewportHeight > 0 else { return }

        if abs(lastReportedLayoutWidth - viewportWidth) >= 0.5 {
            lastReportedLayoutWidth = viewportWidth
            onLayoutWidthChanged?(viewportWidth)
        }

        let naturalWidth = naturalControlSize.width
        if abs(lastReportedViewportWidth - viewportWidth) >= 0.5
            || abs(lastReportedNaturalWidth - naturalWidth) >= 0.5 {
            lastReportedViewportWidth = viewportWidth
            lastReportedNaturalWidth = naturalWidth
            if !widthsNotificationScheduled {
                widthsNotificationScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.widthsNotificationScheduled = false
                    self.onWidthsChanged?(self.lastReportedViewportWidth, self.lastReportedNaturalWidth)
                }
            }
        }
        let contentWidth = max(naturalWidth, viewportWidth)
        let targetFrame = CGRect(x: 0, y: 0, width: contentWidth, height: viewportHeight)
        if control.frame != targetFrame {
            control.frame = targetFrame
        }
        let targetContentSize = CGSize(width: contentWidth, height: viewportHeight)
        if contentSize != targetContentSize {
            contentSize = targetContentSize
        }

        let overflows = contentWidth > viewportWidth + 0.5
        if isScrollEnabled != overflows {
            isScrollEnabled = overflows
        }
        let maxOffsetX = max(0, contentWidth - viewportWidth)
        if contentOffset.x > maxOffsetX {
            contentOffset.x = maxOffsetX
        }

        if overflows {
            let radius = viewportHeight / 2
            if !clipsToBounds { clipsToBounds = true }
            if layer.cornerCurve != .continuous { layer.cornerCurve = .continuous }
            if abs(layer.cornerRadius - radius) >= 0.25 { layer.cornerRadius = radius }
        } else {
            if clipsToBounds { clipsToBounds = false }
            if layer.cornerRadius != 0 { layer.cornerRadius = 0 }
        }
    }
}
#endif

#if os(iOS)
@available(iOS 26.0, *)
struct SessionTagSegmentedControl: UIViewRepresentable {
    let titles: [String]
    let selectedIndex: Int
    var availableWidth: CGFloat = 0
    let onSelectIndex: (Int) -> Void
    var onTabWidthsChange: ((_ viewportWidth: CGFloat, _ naturalWidth: CGFloat) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let maxSegmentWidth: CGFloat = 140
    private static let horizontalTitlePadding: CGFloat = 24
    private static let minUncappedRowWidth: CGFloat = 320

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectIndex: onSelectIndex)
    }

    func makeUIView(context: Context) -> SessionTagSegmentedScrollView {
        let scrollView = SessionTagSegmentedScrollView()
        let coordinator = context.coordinator
        scrollView.control.addTarget(
            coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        scrollView.onLayoutWidthChanged = { [weak scrollView, weak coordinator] width in
            guard let scrollView, let coordinator else { return }
            coordinator.applyWidthCapsIfNeeded(
                on: scrollView.control,
                availableWidth: width,
                force: false
            )
        }
        scrollView.onWidthsChanged = onTabWidthsChange
        sync(scrollView, coordinator: coordinator)
        return scrollView
    }

    func updateUIView(_ uiView: SessionTagSegmentedScrollView, context: Context) {
        context.coordinator.onSelectIndex = onSelectIndex
        uiView.onWidthsChanged = onTabWidthsChange
        sync(uiView, coordinator: context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SessionTagSegmentedScrollView, context: Context) -> CGSize? {
        let natural = uiView.naturalControlSize
        let idealWidth = max(natural.width, availableWidth)
        let width: CGFloat
        if let proposed = proposal.width {
            width = proposed.isFinite ? max(0, proposed) : idealWidth
        } else {
            width = idealWidth
        }
        return CGSize(width: width, height: natural.height)
    }

    private func sync(_ scrollView: SessionTagSegmentedScrollView, coordinator: Coordinator) {
        let control = scrollView.control
        let titlesChanged = coordinator.currentTitles != titles
        let typeSizeChanged = coordinator.currentDynamicTypeSize != dynamicTypeSize
        let effectiveWidth = scrollView.bounds.width > 0 ? scrollView.bounds.width : availableWidth

        if titlesChanged {
            coordinator.currentTitles = titles
            control.removeAllSegments()
            for (index, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: index, animated: false)
            }
        }
        if titlesChanged || typeSizeChanged {
            coordinator.currentDynamicTypeSize = dynamicTypeSize
        }
        let widthsUpdated = coordinator.applyWidthCapsIfNeeded(
            on: control,
            availableWidth: effectiveWidth,
            force: titlesChanged || typeSizeChanged
        )
        if titlesChanged || widthsUpdated {
            scrollView.setNeedsLayout()
        }
        let target = (0..<titles.count).contains(selectedIndex)
            ? selectedIndex
            : UISegmentedControl.noSegment
        if control.selectedSegmentIndex != target {
            control.selectedSegmentIndex = target
        }
    }

    final class Coordinator: NSObject {
        var currentTitles: [String] = []
        var currentDynamicTypeSize: DynamicTypeSize?
        var currentShouldCapLongSegments: Bool?
        var onSelectIndex: (Int) -> Void

        init(onSelectIndex: @escaping (Int) -> Void) {
            self.onSelectIndex = onSelectIndex
        }

        @discardableResult
        func applyWidthCapsIfNeeded(
            on control: UISegmentedControl,
            availableWidth: CGFloat,
            force: Bool
        ) -> Bool {
            let font = UIFont.ripul(.footnote, weight: .semibold)
            let estimatedWidths = currentTitles.map {
                ceil(($0 as NSString).size(withAttributes: [.font: font]).width)
                    + SessionTagSegmentedControl.horizontalTitlePadding
            }
            let totalEstimated = estimatedWidths.reduce(0, +)
            let shouldCapLongSegments = totalEstimated
                > max(availableWidth, SessionTagSegmentedControl.minUncappedRowWidth)
            let capChanged = currentShouldCapLongSegments != shouldCapLongSegments
            guard force || capChanged else { return false }
            currentShouldCapLongSegments = shouldCapLongSegments
            for (index, estimated) in estimatedWidths.enumerated() {
                let capped = (shouldCapLongSegments && estimated > SessionTagSegmentedControl.maxSegmentWidth)
                    ? SessionTagSegmentedControl.maxSegmentWidth
                    : 0
                control.setWidth(capped, forSegmentAt: index)
            }
            control.invalidateIntrinsicContentSize()
            return true
        }

        @objc func valueChanged(_ sender: UISegmentedControl) {
            onSelectIndex(sender.selectedSegmentIndex)
        }
    }
}
#endif

/// One tag pill shown on the agents panel header row in select-apply or
/// drag-to-tag mode, matching `GlassSelectButton` in height and pill chrome.
/// Enlarges into a drop target while an agent row is being dragged, and pops
/// to solid accent in front of the drag when actively accepting a drop.
@available(iOS 26.0, macOS 26.0, *)
struct SessionTagQuickFilterChip: View {
    let tag: String
    let isSelected: Bool
    var isApplyingToSelection: Bool = false
    var alreadyOnAllSelected: Bool = false
    var isDragTarget: Bool = false
    var isDropTargeted: Bool = false
    var isDimmedForDrag: Bool = false
    var onDropTargetChanged: ((Bool) -> Void)? = nil
    var onDropPayload: ((String) -> Void)? = nil
    var onDragSessionEnded: (() -> Void)? = nil
    let action: () -> Void

    private var highlighted: Bool { isSelected || isApplyingToSelection || isDragTarget }

    var body: some View {
        Button(action: action) {
            HStack(spacing: isDragTarget ? 5 : 3) {
                if isDragTarget {
                    Image(systemName: isDropTargeted ? "tag.fill" : "tag")
                        .font(.ripulIcon(.caption, weight: .semibold))
                } else if isApplyingToSelection {
                    Image(systemName: alreadyOnAllSelected ? "checkmark" : "plus")
                        .font(.ripulIcon(.caption2, weight: .semibold))
                }
                Text(SessionQuickTagFilters.label(for: tag))
                    .font(.ripul(isDragTarget ? .subheadline : .caption, weight: highlighted ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isDragTarget ? 180 : 140)
            }
            .foregroundStyle(.ripul(foregroundRole))
            .padding(.horizontal, isDragTarget ? 14 : 8)
            .padding(.vertical, isDragTarget ? 10 : 4)
            .background(
                .ripul(highlighted ? .accent : .textSecondary).opacity(backgroundOpacity),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    .ripul(borderRole).opacity(borderOpacity),
                    lineWidth: isDropTargeted ? 1.5 : (isDragTarget ? 1.5 : 1)
                )
            )
            .shadow(
                color: Color.ripul(.accent).opacity(isDropTargeted ? 0.45 : 0),
                radius: isDropTargeted ? 8 : 0,
                y: isDropTargeted ? 2 : 0
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isDimmedForDrag ? 0.42 : 1)
        .scaleEffect(chipScale)
        .animation(.spring(duration: 0.18, bounce: 0.25), value: isDropTargeted)
        .animation(.easeOut(duration: 0.15), value: isDimmedForDrag)
        .overlay {
            if isDragTarget, let onDropPayload {
                TagChipDropSurface(
                    tag: tag,
                    onTargetChanged: { targeted in
                        onDropTargetChanged?(targeted)
                    },
                    onDrop: onDropPayload,
                    onSessionEnded: {
                        onDropTargetChanged?(false)
                        onDragSessionEnded?()
                    }
                )
            }
        }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(accessibilityHintText)
        .uiKitIdentifier("GlassSessionsList.tagQuickFilter.\(tag)")
    }

    private var foregroundRole: RipulColorRole {
        if isDropTargeted { return .onAccent }
        return highlighted ? .accent : .textSecondary
    }

    private var borderRole: RipulColorRole {
        if isDropTargeted { return .onAccent }
        return highlighted ? .accent : .textSecondary
    }

    private var chipScale: CGFloat {
        if isDropTargeted { return 1.12 }
        if isDimmedForDrag { return 0.95 }
        return 1
    }

    private var backgroundOpacity: Double {
        if isDropTargeted { return 1 }
        if isDragTarget { return 0.16 }
        if isSelected { return 0.18 }
        if isApplyingToSelection { return 0.14 }
        return 0.12
    }

    private var borderOpacity: Double {
        if isDropTargeted { return 0.38 }
        if isDragTarget { return 0.55 }
        if isSelected { return 0.45 }
        if isApplyingToSelection { return 0.38 }
        return 0.22
    }

    private var accessibilityTitle: String {
        if isDragTarget {
            return "Drop to tag \(tag)"
        }
        if isApplyingToSelection {
            return alreadyOnAllSelected ? "Tag \(tag), already on selected sessions" : "Apply tag \(tag) to selected sessions"
        }
        return "Tag \(tag)"
    }

    private var accessibilityHintText: String {
        if isDragTarget {
            return "Adds tag \(tag) to the dragged session"
        }
        if isApplyingToSelection {
            return "Applies tag \(tag) to the selected sessions"
        }
        return isSelected ? "Clears the tag filter" : "Filters sessions by tag \(tag)"
    }
}

/// Same plain-text UTType list as `GlassRichList`'s row drag payload so
/// `NSItemProvider(object: payload as NSString)` matches on iOS, Catalyst, and macOS.
package let tagDropTypes: [UTType] = [.utf8PlainText, .plainText, .text]

#if canImport(UIKit)
/// Coordinates temporary `UIDragItem.previewProvider` overrides across the header
/// tag drop targets so hovering an accepting tag replaces the full-width dragged
/// row platter in UIKit's frontmost drag layer with the accepting tag pill.
///
/// Tracks the active target owner so sliding directly from tag A to tag B never
/// lets tag A's late `sessionDidExit` clobber tag B's preview, and restores the
/// dragged row's original preview when dragging back off the tags.
@available(iOS 17.0, *)
@MainActor
private final class TagDropPreviewCoordinator {
    static let shared = TagDropPreviewCoordinator()

    private struct SavedItem {
        weak var item: UIDragItem?
        let originalPreviewProvider: (() -> UIDragPreview?)?
    }

    private var activeOwner: ObjectIdentifier?
    private var activeTag: String?
    private var savedItems: [ObjectIdentifier: SavedItem] = [:]

    func activate(
        owner: ObjectIdentifier,
        tag: String,
        session: any UIDropSession,
        sourceView: UIView?
    ) {
        let items = deduplicatedItems(from: session)
        guard !items.isEmpty else { return }

        let alreadyActive = activeOwner == owner
            && activeTag == tag
            && items.allSatisfy { savedItems[ObjectIdentifier($0)] != nil }
        if alreadyActive { return }

        activeOwner = owner
        activeTag = tag

        let traits = sourceView?.traitCollection ?? UITraitCollection.current
        let sourceTintColor = sourceView?.tintColor

        for item in items {
            let key = ObjectIdentifier(item)
            if savedItems[key] == nil {
                savedItems[key] = SavedItem(
                    item: item,
                    originalPreviewProvider: item.previewProvider
                )
            }
            item.previewProvider = {
                Self.makeAcceptingTagPreview(
                    tag: tag,
                    traits: traits,
                    sourceTintColor: sourceTintColor
                )
            }
        }
    }

    func deactivate(owner: ObjectIdentifier) {
        guard activeOwner == owner else { return }
        restoreAll()
    }

    func finishAfterDrop(owner: ObjectIdentifier) {
        if activeOwner == owner {
            savedItems.removeAll()
            activeOwner = nil
            activeTag = nil
        } else {
            savedItems = savedItems.filter { $0.value.item != nil }
        }
    }

    private func restoreAll() {
        for saved in savedItems.values {
            saved.item?.previewProvider = saved.originalPreviewProvider
        }
        savedItems.removeAll()
        activeOwner = nil
        activeTag = nil
    }

    private func deduplicatedItems(from session: any UIDropSession) -> [UIDragItem] {
        var result: [UIDragItem] = []
        var seen: Set<ObjectIdentifier> = []
        for item in session.items {
            if seen.insert(ObjectIdentifier(item)).inserted {
                result.append(item)
            }
        }
        if let localItems = session.localDragSession?.items {
            for item in localItems {
                if seen.insert(ObjectIdentifier(item)).inserted {
                    result.append(item)
                }
            }
        }
        return result
    }

    private static func makeAcceptingTagPreview(
        tag: String,
        traits: UITraitCollection,
        sourceTintColor: UIColor?
    ) -> UIDragPreview {
        let accentBase: UIColor = RipulTheme.isDefault(.accent)
            ? (sourceTintColor ?? UIColor.ripul(.accent))
            : UIColor.ripul(.accent)
        let accentColor = accentBase.resolvedColor(with: traits)
        let onAccentColor = UIColor.ripul(.onAccent).resolvedColor(with: traits)

        let font = UIFont.ripul(.subheadline, weight: .semibold)
        let iconConfig = UIImage.SymbolConfiguration(font: font)
        let iconView = UIImageView(image: UIImage(systemName: "tag.fill", withConfiguration: iconConfig))
        iconView.tintColor = onAccentColor
        iconView.sizeToFit()

        let titleLabel = UILabel()
        titleLabel.text = SessionQuickTagFilters.label(for: tag)
        titleLabel.font = font
        titleLabel.textColor = onAccentColor
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        let labelFit = titleLabel.sizeThatFits(CGSize(width: 180, height: 44))
        let labelWidth = min(ceil(labelFit.width), 180)
        let labelHeight = ceil(labelFit.height)

        let horizontalPadding: CGFloat = 16
        let verticalPadding: CGFloat = 10
        let iconSpacing: CGFloat = 6
        let contentHeight = max(ceil(iconView.bounds.height), labelHeight)
        let pillWidth = horizontalPadding * 2 + ceil(iconView.bounds.width) + iconSpacing + labelWidth
        let pillHeight = max(40, contentHeight + verticalPadding * 2)

        let pill = UIView(frame: CGRect(x: 0, y: 0, width: pillWidth, height: pillHeight))
        pill.overrideUserInterfaceStyle = traits.userInterfaceStyle
        pill.backgroundColor = accentColor
        pill.layer.cornerRadius = pillHeight / 2
        pill.layer.cornerCurve = .continuous
        pill.layer.borderWidth = 1.5
        pill.layer.borderColor = onAccentColor.withAlphaComponent(0.35).cgColor

        iconView.frame = CGRect(
            x: horizontalPadding,
            y: (pillHeight - iconView.bounds.height) / 2,
            width: iconView.bounds.width,
            height: iconView.bounds.height
        )
        titleLabel.frame = CGRect(
            x: iconView.frame.maxX + iconSpacing,
            y: (pillHeight - labelHeight) / 2,
            width: labelWidth,
            height: labelHeight
        )
        pill.addSubview(iconView)
        pill.addSubview(titleLabel)

        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        let capsulePath = UIBezierPath(roundedRect: pill.bounds, cornerRadius: pillHeight / 2)
        parameters.visiblePath = capsulePath
        parameters.shadowPath = capsulePath
        return UIDragPreview(view: pill, parameters: parameters)
    }
}
#endif

#if canImport(UIKit)
@available(iOS 17.0, *)
private struct TagChipDropSurface: UIViewRepresentable {
    let tag: String
    package let onTargetChanged: (Bool) -> Void
    package let onDrop: (String) -> Void
    let onSessionEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            tag: tag,
            onTargetChanged: onTargetChanged,
            onDrop: onDrop,
            onSessionEnded: onSessionEnded
        )
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.tag = tag
        context.coordinator.onTargetChanged = onTargetChanged
        context.coordinator.onDrop = onDrop
        context.coordinator.onSessionEnded = onSessionEnded
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.cleanupOnDismantle()
    }

    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var tag: String
        var onTargetChanged: (Bool) -> Void
        var onDrop: (String) -> Void
        var onSessionEnded: () -> Void
        private var isPerformingDrop = false

        private var ownerId: ObjectIdentifier { ObjectIdentifier(self) }

        init(
            tag: String,
            onTargetChanged: @escaping (Bool) -> Void,
            onDrop: @escaping (String) -> Void,
            onSessionEnded: @escaping () -> Void
        ) {
            self.tag = tag
            self.onTargetChanged = onTargetChanged
            self.onDrop = onDrop
            self.onSessionEnded = onSessionEnded
        }

        func cleanupOnDismantle() {
            if isPerformingDrop {
                TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
            } else {
                TagDropPreviewCoordinator.shared.deactivate(owner: ownerId)
            }
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
            session.hasItemsConforming(toTypeIdentifiers: tagDropTypes.map(\.identifier))
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) {
            isPerformingDrop = false
            onTargetChanged(true)
            TagDropPreviewCoordinator.shared.activate(
                owner: ownerId,
                tag: tag,
                session: session,
                sourceView: interaction.view
            )
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
            onTargetChanged(true)
            TagDropPreviewCoordinator.shared.activate(
                owner: ownerId,
                tag: tag,
                session: session,
                sourceView: interaction.view
            )
            let proposal = UIDropProposal(operation: .copy)
            proposal.prefersFullSizePreview = false
            return proposal
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) {
            onTargetChanged(false)
            TagDropPreviewCoordinator.shared.deactivate(owner: ownerId)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
            isPerformingDrop = true
            guard let provider = session.items.first?.itemProvider,
                  provider.canLoadObject(ofClass: NSString.self) else {
                onTargetChanged(false)
                TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
                onSessionEnded()
                return
            }
            let handleDrop = onDrop
            _ = provider.loadObject(ofClass: NSString.self) { carried, _ in
                guard let carried = carried as? String else { return }
                Task { @MainActor in
                    handleDrop(carried)
                }
            }
        }

        func dropInteraction(
            _ interaction: UIDropInteraction,
            previewForDropping item: UIDragItem,
            withDefault defaultPreview: UITargetedDragPreview
        ) -> UITargetedDragPreview? {
            guard let view = interaction.view, view.window != nil else { return nil }
            let target = UIDragPreviewTarget(
                container: view,
                center: CGPoint(x: view.bounds.midX, y: view.bounds.midY),
                transform: CGAffineTransform(scaleX: 0.88, y: 0.88)
            )
            return defaultPreview.retargetedPreview(with: target)
        }

        func dropInteraction(_ interaction: UIDropInteraction, concludeDrop session: any UIDropSession) {
            isPerformingDrop = false
            onTargetChanged(false)
            TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) {
            if isPerformingDrop {
                TagDropPreviewCoordinator.shared.finishAfterDrop(owner: ownerId)
            } else {
                TagDropPreviewCoordinator.shared.deactivate(owner: ownerId)
            }
            isPerformingDrop = false
            onTargetChanged(false)
            onSessionEnded()
        }
    }
}
#endif

#if !canImport(UIKit)
@available(macOS 14.0, *)
private struct TagChipDropSurface: View {
    let tag: String
    package let onTargetChanged: (Bool) -> Void
    package let onDrop: (String) -> Void
    let onSessionEnded: () -> Void

    var body: some View {
        Color.clear
            .contentShape(Capsule())
            .onDrop(
                of: tagDropTypes,
                delegate: TagChipDropDelegate(onTargetChanged: onTargetChanged, onDrop: onDrop)
            )
    }
}

@available(macOS 14.0, *)
private struct TagChipDropDelegate: DropDelegate {
    let onTargetChanged: (Bool) -> Void
    let onDrop: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: tagDropTypes)
    }

    func dropEntered(info: DropInfo) {
        onTargetChanged(true)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        onTargetChanged(false)
    }

    func performDrop(info: DropInfo) -> Bool {
        onTargetChanged(false)
        guard let provider = info.itemProviders(for: tagDropTypes).first(where: {
            $0.canLoadObject(ofClass: NSString.self)
        }) else { return false }
        let handleDrop = onDrop
        _ = provider.loadObject(ofClass: NSString.self) { carried, _ in
            guard let carried = carried as? String else { return }
            Task { @MainActor in
                handleDrop(carried)
            }
        }
        return true
    }
}
#endif
