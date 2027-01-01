import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Shared measured geometry for the 2×2 compact toolbar controls (segmented
/// category tabs, trailing toggle button, Search field, combined Filter button).
/// Kept in a leaf `@Observable` box so measuring header dimensions never
/// invalidates sibling list rows.
@MainActor
@Observable
private final class CmsCompactToolbarMetrics {
    var tabBarHeight: CGFloat = 0
    var toggleWidth: CGFloat = 0
    private(set) var prefersCompactToggle: Bool = false
    @ObservationIgnored private var compactLayout = SessionsTrailingCompactLayout()

    func setTabBarHeight(_ value: CGFloat) {
        guard value > 0, abs(tabBarHeight - value) >= 0.25 else { return }
        tabBarHeight = value
    }

    func setToggleWidth(_ value: CGFloat) {
        guard value > 0 else { return }
        if abs(toggleWidth - value) >= 0.25 {
            toggleWidth = value
        }
        if compactLayout.updateTrailingWidth(value, canCompact: true) {
            prefersCompactToggle = compactLayout.isCompact
        }
    }

    func updateTabWidths(viewportWidth: CGFloat, naturalWidth: CGFloat) {
        if compactLayout.updateTabs(viewportWidth: viewportWidth, naturalWidth: naturalWidth) {
            prefersCompactToggle = compactLayout.isCompact
        }
    }

    func resetTabWidths() {
        if compactLayout.resetTabs() {
            prefersCompactToggle = compactLayout.isCompact
        }
    }
}

/// Generic compact 2-row panel header toolbar for `filterBar` (`layout: "compactToolbar"`):
/// Row 1: optional title + leading host slot + scrollable native segmented tabs (which morph
///        into interactive apply/drop pills while rows are selected or being dragged) +
///        optional trailing toggle button (e.g. Select / Done) or inline Filter menu.
/// Row 2: conditional search field + combined multi-facet Filter menu aligned to Row 1.
/// Row 3: optional search-mode toggle pills + subtle searching indicator.
struct CmsFilterBarCompactToolbar: View {
    let block: CmsBlock
    let props: [String: CmsJSON]
    let slug: String
    @Binding var values: [String: String]
    @Binding var searchDraft: String
    let setValue: (String, String?) -> Void
    let scheduleSearch: (String, String, Int) -> Void

    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.openURL) private var openURL
    @StateObject private var runner = CmsItemActionRunner()
    @State private var metrics = CmsCompactToolbarMetrics()

    private var testIdPrefix: String {
        props.string("testId").flatMap { $0.isEmpty ? nil : $0 } ?? "Cms.filterBar"
    }

    private var stateRow: [String: CmsJSON]? {
        guard let sq = props.string("stateQuery"), !sq.isEmpty,
              case .ok(let res) = runtime.state(for: sq) else { return nil }
        return res.rows.first
    }

    private func stateString(_ column: String?) -> String {
        guard let stateRow, let column, !column.isEmpty else { return "" }
        return CmsRichListRow.string(stateRow, column)
    }

    private func stateBool(_ column: String?) -> Bool {
        guard let stateRow, let column, !column.isEmpty else { return false }
        return CmsRichListRow.bool(stateRow, column)
    }

    private var searchConfig: (column: String, placeholder: String, whenColumn: String?, debounceMs: Int)? {
        guard let obj = props.object("search") else { return nil }
        let col = obj.string("column") ?? "q"
        let placeholder = obj.string("placeholder") ?? "Search…"
        let whenCol = obj.string("whenColumn").flatMap { $0.isEmpty ? nil : $0 }
        let debounceMs = Int(obj.double("debounceMs") ?? 0)
        return (col, placeholder, whenCol, debounceMs)
    }

    private var showsSearch: Bool {
        guard let search = searchConfig else { return false }
        if let whenCol = search.whenColumn {
            return stateBool(whenCol) || !searchDraft.isEmpty
        }
        return true
    }

    private struct PillSpec {
        let column: String
        let staticItems: [(value: String, label: String)]
        let optionsQuerySlug: String?
        let valueColumn: String
        let labelColumn: String
        let applyModeColumn: String?
        let appliedValuesColumn: String?
        let applyAction: CmsCardAction?
        let dragGroup: String?
        let dropAction: CmsCardAction?
    }

    private var pillsSpec: PillSpec? {
        guard let obj = props.object("pills"),
              let col = obj.string("column"), !col.isEmpty else { return nil }
        let staticItems: [(String, String)] = (obj["items"]?.arrayValue ?? []).compactMap { entry in
            guard let o = entry.objectValue, let v = o.string("value"), let l = o.string("label") else { return nil }
            return (v, l)
        }
        let oq = obj.object("optionsQuery")
        let oqSlug = oq?.string("querySlug").flatMap { $0.isEmpty ? nil : $0 }
        guard !staticItems.isEmpty || oqSlug != nil else { return nil }
        return PillSpec(
            column: col,
            staticItems: staticItems,
            optionsQuerySlug: oqSlug,
            valueColumn: oq?.string("valueColumn") ?? "value",
            labelColumn: oq?.string("labelColumn") ?? "label",
            applyModeColumn: obj.string("applyModeColumn").flatMap { $0.isEmpty ? nil : $0 },
            appliedValuesColumn: obj.string("appliedValuesColumn").flatMap { $0.isEmpty ? nil : $0 },
            applyAction: CmsCardAction(obj["applyAction"]),
            dragGroup: obj.string("dragGroup").flatMap { $0.isEmpty ? nil : $0 },
            dropAction: CmsCardAction(obj["dropAction"])
        )
    }

    private func pillItems(for spec: PillSpec) -> [(value: String, label: String)] {
        if let qSlug = spec.optionsQuerySlug, case .ok(let res) = runtime.state(for: qSlug) {
            let dynamic: [(String, String)] = res.rows.compactMap { row in
                guard let val = row[spec.valueColumn].map({ CmsCards.text($0) }) else { return nil }
                let lbl = row[spec.labelColumn].map({ CmsCards.text($0) })
                let resolvedLabel = (lbl?.isEmpty == false) ? lbl! : val
                guard !resolvedLabel.isEmpty else { return nil }
                return (val, resolvedLabel)
            }
            return dynamic
        }
        return spec.staticItems
    }

    private struct TrailingToggleSpec {
        let label: String
        let activeLabel: String
        let activeColumn: String
        let disabledColumn: String?
        let whenColumn: String?
        let action: CmsCardAction
    }

    private var trailingToggleSpec: TrailingToggleSpec? {
        guard let obj = props.object("trailingToggle"),
              let activeCol = obj.string("activeColumn"), !activeCol.isEmpty,
              let action = CmsCardAction(obj["action"]) else { return nil }
        return TrailingToggleSpec(
            label: obj.string("label") ?? "Select",
            activeLabel: obj.string("activeLabel") ?? "Done",
            activeColumn: activeCol,
            disabledColumn: obj.string("disabledColumn").flatMap { $0.isEmpty ? nil : $0 },
            whenColumn: obj.string("whenColumn").flatMap { $0.isEmpty ? nil : $0 },
            action: action
        )
    }

    private struct FacetSpec: Identifiable {
        let column: String
        let label: String
        let allLabel: String
        let icon: String?
        let hideWhenEmpty: Bool
        let staticOptions: [(value: String, label: String)]
        let optionsQuerySlug: String?
        let valueColumn: String
        let labelColumn: String?
        var id: String { column }
    }

    private var facets: [FacetSpec] {
        guard let arr = props["facets"]?.arrayValue else { return [] }
        return arr.compactMap { entry in
            guard let o = entry.objectValue, let col = o.string("column"), !col.isEmpty else { return nil }
            let label = o.string("label") ?? col
            let allLabel = o.string("allLabel").flatMap { $0.isEmpty ? nil : $0 } ?? "All \(label)"
            let staticOpts: [(String, String)] = (o["options"]?.arrayValue ?? []).compactMap { opt in
                guard let oo = opt.objectValue, let v = oo.string("value") else { return nil }
                return (v, oo.string("label") ?? v)
            }
            let oq = o.object("optionsQuery")
            return FacetSpec(
                column: col,
                label: label,
                allLabel: allLabel,
                icon: o.string("icon"),
                hideWhenEmpty: o.bool("hideWhenEmpty") == true,
                staticOptions: staticOpts,
                optionsQuerySlug: oq?.string("querySlug"),
                valueColumn: oq?.string("valueColumn") ?? "id",
                labelColumn: oq?.string("labelColumn")
            )
        }
    }

    private func facetOptions(for facet: FacetSpec) -> [(value: String, label: String)] {
        var out = facet.staticOptions
        var seen = Set(out.map(\.value))
        if let qSlug = facet.optionsQuerySlug, case .ok(let res) = runtime.state(for: qSlug) {
            for row in res.rows {
                guard let val = row[facet.valueColumn].map({ CmsCards.text($0) }), !val.isEmpty else { continue }
                guard seen.insert(val).inserted else { continue }
                let lbl = facet.labelColumn.flatMap { row[$0].map { CmsCards.text($0) } }
                out.append((val, (lbl?.isEmpty == false ? lbl! : val)))
            }
        }
        return out
    }

    private struct SearchToggleSpec: Identifiable {
        let id: String
        let label: String
        let icon: String?
        let activeIcon: String?
        let activeColumn: String
        let action: CmsCardAction
    }

    private var searchToggles: [SearchToggleSpec] {
        guard let arr = props["searchToggles"]?.arrayValue else { return [] }
        return arr.compactMap { entry in
            guard let o = entry.objectValue,
                  let id = o.string("id"), !id.isEmpty,
                  let label = o.string("label"), !label.isEmpty,
                  let activeCol = o.string("activeColumn"), !activeCol.isEmpty,
                  let action = CmsCardAction(o["action"]) else { return nil }
            return SearchToggleSpec(
                id: id,
                label: label,
                icon: o.string("icon"),
                activeIcon: o.string("activeIcon"),
                activeColumn: activeCol,
                action: action
            )
        }
    }

    var body: some View {
        let titleText = stateString(props.string("titleColumn"))
        let leadingSlotKey = props.string("leadingSlotKey").flatMap { $0.isEmpty ? nil : $0 }
        let resolvedPills = pillsSpec.map { pillItems(for: $0) } ?? []
        let nonAllPillValues = resolvedPills.filter { !$0.value.isEmpty }.map(\.value)
        let hasTabs = !nonAllPillValues.isEmpty

        let dragGroup = pillsSpec?.dragGroup ?? ""
        let isDraggingInGroup = !dragGroup.isEmpty && runtime.dragChannel.isDragging(group: dragGroup)
        let isApplyingToSelection = stateBool(pillsSpec?.applyModeColumn) && !isDraggingInGroup
        let appliedCommonSet: Set<String> = {
            guard isApplyingToSelection, let col = pillsSpec?.appliedValuesColumn else { return [] }
            let raw = stateString(col)
            guard !raw.isEmpty else { return [] }
            return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        }()

        let filterMenuObj = props.object("filterMenu")
        let visibleFacets = facets.filter { facet in
            !facet.hideWhenEmpty || !facetOptions(for: facet).isEmpty || !(values[facet.column] ?? "").isEmpty
        }
        let showsFilter: Bool = {
            if let col = filterMenuObj?.string("showsColumn"), !col.isEmpty {
                return stateBool(col)
            }
            return !visibleFacets.isEmpty
        }()
        let filterActive: Bool = {
            if let col = filterMenuObj?.string("activeColumn"), !col.isEmpty {
                return stateBool(col)
            }
            return visibleFacets.contains { !(values[$0.column] ?? "").isEmpty }
        }()
        let filterLabel: String = {
            if let col = filterMenuObj?.string("labelColumn"), !col.isEmpty {
                let s = stateString(col)
                if !s.isEmpty { return s }
            }
            let active = visibleFacets.compactMap { f -> String? in
                let v = values[f.column] ?? ""
                return v.isEmpty ? nil : v
            }
            return active.joined(separator: " · ")
        }()

        let toggleSpec = trailingToggleSpec
        let showsToggle = toggleSpec.map { spec in
            spec.whenColumn.map { stateBool($0) } ?? true
        } ?? false
        let toggleActive = toggleSpec.map { stateBool($0.activeColumn) } ?? false
        let toggleDisabled = toggleSpec?.disabledColumn.map { stateBool($0) } ?? false
        let hidesTrailingForDrag = isDraggingInGroup && hasTabs
        let headerBottomPadding: CGFloat = showsSearch ? (hasTabs ? 6 : 8) : 10
        let isSearching = !searchDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isSearchingRemote = stateBool(props.string("searchingColumn"))

        VStack(spacing: 0) {
            // Row 1: optional title + slot + segmented tabs / apply-or-drop chips + trailing toggle
            HStack(spacing: 8) {
                if !titleText.isEmpty {
                    Text(titleText)
                        .font(runtime.theme.words(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .textCase(.uppercase)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if !isDraggingInGroup, let slotKey = leadingSlotKey, let builder = runtime.hostSlots[slotKey] {
                    builder([:])
                }
                if let pSpec = pillsSpec, hasTabs {
                    if #available(iOS 26.0, macOS 26.0, *) {
                        let activeTag: String? = {
                            let cur = values[pSpec.column] ?? ""
                            return cur.isEmpty ? nil : cur
                        }()
                        SessionsHeaderLozenges(
                            topTags: nonAllPillValues,
                            activeTag: activeTag,
                            isApplyingToSelection: isApplyingToSelection,
                            appliedToAllSelectedTags: appliedCommonSet,
                            isDragTargetMode: isDraggingInGroup,
                            onSelectTagFilter: { selected in
                                setValue(pSpec.column, selected)
                            },
                            onApplyTag: { tag in
                                if let action = pSpec.applyAction {
                                    runner.perform(action, label: tag, destructive: false, row: ["value": .string(tag)], query: slug, runtime: runtime, openURL: { openURL($0) })
                                }
                            },
                            onDropToTag: { carried, tag in
                                if !dragGroup.isEmpty {
                                    runtime.dragChannel.setDragging(false, group: dragGroup)
                                }
                                if let action = pSpec.dropAction {
                                    runner.perform(action, label: tag, destructive: false, row: ["payload": .string(carried), "value": .string(tag)], query: slug, runtime: runtime, openURL: { openURL($0) })
                                }
                            },
                            onDragSessionEnded: {
                                if !dragGroup.isEmpty {
                                    runtime.dragChannel.setDragging(false, group: dragGroup)
                                }
                            },
                            onTabBarHeightChange: { height in
                                metrics.setTabBarHeight(height)
                            },
                            onTabWidthsChange: { viewportWidth, naturalWidth in
                                metrics.updateTabWidths(viewportWidth: viewportWidth, naturalWidth: naturalWidth)
                            }
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: hasTabs) { _, visible in
                            if !visible { metrics.resetTabWidths() }
                        }
                    } else {
                        fallbackPillStrip(spec: pSpec, items: resolvedPills)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Spacer(minLength: 8)
                }

                if !hidesTrailingForDrag, (showsFilter && !showsSearch) || showsToggle {
                    CmsCompactToolbarTrailing(
                        metrics: metrics,
                        hasTabs: hasTabs,
                        showsInlineFilter: showsFilter && !showsSearch,
                        showsToggle: showsToggle,
                        isToggleActive: toggleActive,
                        isToggleDisabled: toggleDisabled,
                        toggleLabel: toggleSpec?.label ?? "Select",
                        toggleActiveLabel: toggleSpec?.activeLabel ?? "Done",
                        testIdPrefix: testIdPrefix,
                        onToggle: {
                            if let spec = toggleSpec {
                                runner.perform(spec.action, label: spec.label, destructive: false, row: stateRow ?? [:], query: slug, runtime: runtime, openURL: { openURL($0) })
                            }
                        },
                        inlineFilterMenu: { matchedHeight in
                            combinedFilterMenu(
                                facets: visibleFacets,
                                besideSearch: false,
                                active: filterActive,
                                label: filterLabel,
                                minWidth: nil,
                                minHeight: matchedHeight
                            )
                        }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, headerBottomPadding)
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        #if os(iOS)
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        #endif
                    }
            }

            // Row 2: Search + aligned Filter menu + optional search-mode toggle pills
            if showsSearch, let search = searchConfig {
                VStack(spacing: 8) {
                    CmsCompactToolbarSearchRow(
                        metrics: metrics,
                        hasTabs: hasTabs,
                        alignsFilterWithToggle: showsToggle && !toggleDisabled,
                        showsFilterMenu: showsFilter,
                        placeholder: search.placeholder,
                        testIdPrefix: testIdPrefix,
                        searchText: Binding(
                            get: { searchDraft },
                            set: { next in
                                searchDraft = next
                                if search.debounceMs <= 0 {
                                    setValue(search.column, next)
                                } else {
                                    scheduleSearch(search.column, next, search.debounceMs)
                                }
                            }
                        ),
                        filterMenu: { matchedWidth, matchedHeight in
                            combinedFilterMenu(
                                facets: visibleFacets,
                                besideSearch: true,
                                active: filterActive,
                                label: filterLabel,
                                minWidth: matchedWidth,
                                minHeight: matchedHeight
                            )
                        }
                    )

                    if isSearching && !searchToggles.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(searchToggles) { toggle in
                                let isOn = stateBool(toggle.activeColumn)
                                let iconName = (isOn ? (toggle.activeIcon ?? toggle.icon) : toggle.icon)
                                Button {
                                    runner.perform(
                                        toggle.action,
                                        label: toggle.label,
                                        destructive: false,
                                        row: ["active": .string(isOn ? "false" : "true")],
                                        query: slug,
                                        runtime: runtime,
                                        openURL: { openURL($0) }
                                    )
                                } label: {
                                    HStack(spacing: 4) {
                                        if let iconName, !iconName.isEmpty {
                                            Image(systemName: iconName)
                                                .font(.ripulIcon(.caption2))
                                                .ripulEvenIcon()
                                        }
                                        Text(toggle.label)
                                            .font(runtime.theme.words(.caption))
                                    }
                                    .foregroundStyle(isOn ? Color.accentColor : Color.ripul(.textSecondary))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(isOn
                                                  ? Color.accentColor.opacity(0.14)
                                                  : Color.ripul(.textSecondary).opacity(0.12))
                                    )
                                }
                                .buttonStyle(.plain)
                                .uiKitIdentifier("\(testIdPrefix).toggle.\(toggle.id)")
                            }
                            Spacer(minLength: 8)
                            if isSearchingRemote {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("Searching…")
                                        .font(runtime.theme.words(.caption))
                                        .foregroundStyle(.ripul(.textSecondary))
                                }
                                .uiKitIdentifier("\(testIdPrefix).searchingIndicator")
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            if let sq = props.string("stateQuery"), !sq.isEmpty {
                runtime.ensureLoaded(sq)
            }
        }
        .modifier(CmsItemActionRunnerPresenter(runner: runner, runtime: runtime))
        .cmsInspectorID(testIdPrefix)
    }

    @ViewBuilder
    private func fallbackPillStrip(spec: PillSpec, items: [(value: String, label: String)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.value) { item in
                    let active = (values[spec.column] ?? "") == item.value
                    Button {
                        setValue(spec.column, active ? nil : item.value)
                    } label: {
                        Text(item.label)
                            .font(runtime.theme.words(.caption, weight: active ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? runtime.theme.primary.opacity(0.16) : runtime.theme.surfaceMuted, in: Capsule())
                            .foregroundStyle(active ? runtime.theme.primary : runtime.theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func combinedFilterMenu(
        facets: [FacetSpec],
        besideSearch: Bool,
        active: Bool,
        label: String,
        minWidth: CGFloat?,
        minHeight: CGFloat?
    ) -> some View {
        let icon = props.object("filterMenu")?.string("icon") ?? "line.3.horizontal.decrease"
        RipulMenu {
            MenuIcons {
                ForEach(facets) { facet in
                    let opts = facetOptions(for: facet)
                    if !opts.isEmpty {
                        let selection = Binding<String>(
                            get: { values[facet.column] ?? "" },
                            set: { setValue(facet.column, $0.isEmpty ? nil : $0) }
                        )
                        RipulMenuPicker("Filter by \(facet.label)", selection: selection) {
                            Text(facet.allLabel).tag("")
                            ForEach(opts, id: \.value) { opt in
                                if let fIcon = facet.icon, !fIcon.isEmpty {
                                    Label(opt.label, systemImage: fIcon).tag(opt.value)
                                } else {
                                    Text(opt.label).tag(opt.value)
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.ripulIcon(besideSearch ? .caption : .caption2, weight: .bold))
                if active, !label.isEmpty {
                    Text(label)
                        .font(besideSearch ? .ripul(.subheadline, weight: .semibold) : .ripul(.caption, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 120)
                        .fixedSize()
                }
            }
            .foregroundStyle(.ripul(active ? .accent : .textSecondary))
            .modifier(CmsCompactFilterChrome(besideSearch: besideSearch, active: active, minWidth: minWidth, minHeight: minHeight))
        }
        .accessibilityLabel(active && !label.isEmpty ? "Filter: \(label)" : "Filter")
        .uiKitIdentifier("\(testIdPrefix).filterMenu")
    }
}

private struct CmsCompactFilterChrome: ViewModifier {
    let besideSearch: Bool
    let active: Bool
    var minWidth: CGFloat? = nil
    var minHeight: CGFloat? = nil

    func body(content: Content) -> some View {
        if besideSearch {
            let horizontalPadding: CGFloat = (!active && (minWidth ?? .infinity) < 42) ? 4 : 10
            content
                .frame(minWidth: 22, minHeight: 22)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, minHeight != nil ? 4 : 6)
                .frame(minWidth: minWidth, minHeight: minHeight)
                .background(.ripul(.accent).opacity(active ? 0.15 : 0), in: .rect(cornerRadius: 10))
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 10))
                .contentShape(.rect(cornerRadius: 10))
        } else if active {
            content
                .padding(.horizontal, minHeight != nil ? 12 : 8)
                .padding(.vertical, minHeight != nil ? 0 : 4)
                .frame(height: minHeight)
                .frame(maxHeight: minHeight == nil ? .infinity : nil)
                .background(.ripul(.accent).opacity(0.15), in: Capsule())
                .contentShape(Capsule())
        } else {
            content
                .padding(.horizontal, minHeight != nil ? 12 : 8)
                .padding(.vertical, minHeight != nil ? 0 : 4)
                .frame(height: minHeight)
                .frame(maxHeight: minHeight == nil ? .infinity : nil)
                .modifier(GlassCapsuleBackground())
                .contentShape(Capsule())
        }
    }
}

private struct CmsCompactToolbarTrailing<FilterMenu: View>: View {
    let metrics: CmsCompactToolbarMetrics
    let hasTabs: Bool
    let showsInlineFilter: Bool
    let showsToggle: Bool
    let isToggleActive: Bool
    let isToggleDisabled: Bool
    let toggleLabel: String
    let toggleActiveLabel: String
    let testIdPrefix: String
    let onToggle: () -> Void
    @ViewBuilder let inlineFilterMenu: (_ matchedHeight: CGFloat?) -> FilterMenu

    var body: some View {
        let matchedHeight: CGFloat? = (hasTabs && metrics.tabBarHeight > 0) ? metrics.tabBarHeight : nil
        HStack(spacing: 8) {
            if showsInlineFilter {
                inlineFilterMenu(matchedHeight)
            }
            if showsToggle {
                GlassSelectButton(
                    isSelecting: isToggleActive,
                    height: matchedHeight,
                    iconOnly: hasTabs && metrics.prefersCompactToggle,
                    action: onToggle
                )
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        metrics.setToggleWidth(width)
                    }
                    .uiKitIdentifier("\(testIdPrefix).selectButton")
                    .opacity(isToggleDisabled ? 0 : 1)
                    .disabled(isToggleDisabled)
            }
        }
        .fixedSize()
    }
}

private struct CmsCompactToolbarSearchRow<FilterMenu: View>: View {
    let metrics: CmsCompactToolbarMetrics
    let hasTabs: Bool
    let alignsFilterWithToggle: Bool
    let showsFilterMenu: Bool
    let placeholder: String
    let testIdPrefix: String
    @Binding var searchText: String
    @ViewBuilder let filterMenu: (_ matchedWidth: CGFloat?, _ matchedHeight: CGFloat?) -> FilterMenu

    var body: some View {
        let matchedHeight: CGFloat? = (hasTabs && metrics.tabBarHeight > 0) ? metrics.tabBarHeight : nil
        let matchedWidth: CGFloat? = (alignsFilterWithToggle && metrics.toggleWidth > 0) ? metrics.toggleWidth : nil
        HStack(spacing: 8) {
            GlassSearchField(placeholder, text: $searchText, minHeight: matchedHeight)
                .uiKitIdentifier("\(testIdPrefix).searchField")
            if showsFilterMenu {
                filterMenu(matchedWidth, matchedHeight)
            }
        }
        .padding(.horizontal, 16)
    }
}
