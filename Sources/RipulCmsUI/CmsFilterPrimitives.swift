import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Shared Filter Scope Store & Environment

/// Shared state and 2×2 toolbar geometry coordinator for composable filter blocks
/// (`filterScope`, `filterPills`, `searchInput`, `filterMenu`, `actionButton`).
///
/// Kept `@Observable` so SwiftUI tracks property-level dependencies per leaf block:
/// measuring segmented-tab height or trailing button width never invalidates sibling
/// list rows outside the scope.
@MainActor
@Observable
final class CmsFilterScopeStore {
    let scopeSlug: String
    var values: [String: String]
    var defaults: [String: String]
    var resetGeneration: Int = 0
    var controlHeight: CGFloat = 0
    var trailingWidth: CGFloat = 0
    private(set) var prefersCompactTrailing: Bool = false
    @ObservationIgnored private var compactLayout = SessionsTrailingCompactLayout()
    var syncControlMetrics: Bool
    var hostAction: String?

    init(
        scopeSlug: String,
        defaults: [String: String] = [:],
        syncControlMetrics: Bool = true,
        hostAction: String? = nil
    ) {
        self.scopeSlug = scopeSlug
        self.values = defaults
        self.defaults = defaults
        self.syncControlMetrics = syncControlMetrics
        self.hostAction = hostAction
    }

    var matchedHeight: CGFloat? {
        (syncControlMetrics && controlHeight > 0) ? controlHeight : nil
    }

    var matchedTrailingWidth: CGFloat? {
        (syncControlMetrics && trailingWidth > 0) ? trailingWidth : nil
    }

    func setControlHeight(_ value: CGFloat) {
        guard syncControlMetrics, value > 0, abs(controlHeight - value) >= 0.25 else { return }
        controlHeight = value
    }

    func setTrailingWidth(_ value: CGFloat, canCompact: Bool = true) {
        guard syncControlMetrics, value > 0 else { return }
        if abs(trailingWidth - value) >= 0.25 {
            trailingWidth = value
        }
        if compactLayout.updateTrailingWidth(value, canCompact: canCompact) {
            prefersCompactTrailing = compactLayout.isCompact
        }
    }

    func updateTabWidths(viewportWidth: CGFloat, naturalWidth: CGFloat) {
        guard syncControlMetrics else { return }
        if compactLayout.updateTabs(viewportWidth: viewportWidth, naturalWidth: naturalWidth) {
            prefersCompactTrailing = compactLayout.isCompact
        }
    }

    func resetTabWidths() {
        guard syncControlMetrics else { return }
        if compactLayout.resetTabs() {
            prefersCompactTrailing = compactLayout.isCompact
        }
    }

    func setValue(_ column: String, _ value: String?, runtime: CmsRuntime) {
        guard !column.isEmpty else { return }
        let normalized = value ?? ""
        let previous = values[column] ?? ""
        guard previous != normalized else { return }
        if normalized.isEmpty {
            values.removeValue(forKey: column)
        } else {
            values[column] = normalized
        }
        publish(runtime: runtime, notifyHost: true)
    }

    func clearColumns(_ columns: [String]?, runtime: CmsRuntime) {
        if let columns, !columns.isEmpty {
            for col in columns {
                values.removeValue(forKey: col)
            }
        } else {
            values = defaults
        }
        publish(runtime: runtime, notifyHost: true)
    }

    func resetToDefaults(runtime: CmsRuntime) {
        values = defaults
        resetGeneration += 1
        publish(runtime: runtime, notifyHost: false)
    }

    func publish(runtime: CmsRuntime, notifyHost: Bool) {
        var cols: Set<String> = ["q", "tag", "group", "project", "status"]
        for k in defaults.keys { cols.insert(k) }
        for k in values.keys { cols.insert(k) }
        var row: [String: CmsJSON] = [:]
        for col in cols {
            row[col] = .string(values[col] ?? "")
        }
        runtime.setSelectedRows(scopeSlug, rows: [row])
        if notifyHost, let action = hostAction, !action.isEmpty {
            runtime.invokeHostAction(action, params: row)
        }
    }
}

private struct CmsFilterScopeKey: EnvironmentKey {
    static let defaultValue: CmsFilterScopeStore? = nil
}

extension EnvironmentValues {
    var cmsFilterScope: CmsFilterScopeStore? {
        get { self[CmsFilterScopeKey.self] }
        set { self[CmsFilterScopeKey.self] = newValue }
    }
}

// MARK: - filterScope Block

/// Container block (`type: "filterScope"`) that coordinates granular child filter
/// blocks (`filterPills`, `searchInput`, `filterMenu`, `actionButton`) arranged in
/// standard CMS `container` rows. Publishes one merged output row under its slug,
/// dispatches an optional `hostAction`, resets children on `resetQuery`, and shares
/// 2×2 toolbar geometry metrics.
struct CmsFilterScopeBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @State private var store: CmsFilterScopeStore
    @State private var initialized = false
    @State private var lastResetToken: String?

    init(block: CmsBlock) {
        self.block = block
        let slug = block.slug.flatMap { $0.isEmpty ? nil : $0 } ?? block.id
        let defaults = Self.parseDefaults(block.props)
        let sync = block.props.bool("syncControlMetrics") ?? true
        let hostAction = block.props.string("hostAction").flatMap { $0.isEmpty ? nil : $0 }
        _store = State(initialValue: CmsFilterScopeStore(
            scopeSlug: slug,
            defaults: defaults,
            syncControlMetrics: sync,
            hostAction: hostAction
        ))
    }

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }

    private static func parseDefaults(_ props: [String: CmsJSON]) -> [String: String] {
        guard let obj = props.object("defaults") else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj {
            let s = CmsCards.text(v)
            if !s.isEmpty { out[k] = s }
        }
        return out
    }

    private var resetQueryConfig: (slug: String, column: String)? {
        guard let obj = props.object("resetQuery"),
              let qSlug = obj.string("querySlug"), !qSlug.isEmpty else { return nil }
        return (qSlug, obj.string("column").flatMap { $0.isEmpty ? nil : $0 } ?? "resetToken")
    }

    private var currentResetToken: String {
        guard let rc = resetQueryConfig,
              case .ok(let res) = runtime.state(for: rc.slug),
              let first = res.rows.first,
              let raw = first[rc.column] else { return "" }
        return CmsCards.text(raw)
    }

    var body: some View {
        let testId = props.string("testId").flatMap { $0.isEmpty ? nil : $0 } ?? "Cms.filterScope"
        Group {
            if let children = block.children {
                CmsBlockContainerView(container: children, defaultGap: 8)
                    .environment(\.cmsFilterScope, store)
            }
        }
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    #if os(iOS)
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    #endif
                }
        }
        .onAppear {
            if let rc = resetQueryConfig {
                runtime.ensureLoaded(rc.slug)
            }
            store.syncControlMetrics = props.bool("syncControlMetrics") ?? true
            store.hostAction = props.string("hostAction").flatMap { $0.isEmpty ? nil : $0 }
            if !initialized {
                initialized = true
                lastResetToken = currentResetToken
                var initial = Self.parseDefaults(props)
                if let seeded = runtime.selectedRow(store.scopeSlug) {
                    for (k, v) in seeded {
                        let text = CmsCards.text(v)
                        if !text.isEmpty { initial[k] = text }
                    }
                }
                store.defaults = Self.parseDefaults(props)
                store.values = initial
                store.publish(runtime: runtime, notifyHost: false)
            }
        }
        .onChange(of: currentResetToken) { _, nextToken in
            guard initialized else { return }
            if lastResetToken == nil {
                lastResetToken = nextToken
                return
            }
            if !nextToken.isEmpty, nextToken != lastResetToken {
                lastResetToken = nextToken
                store.resetToDefaults(runtime: runtime)
            }
        }
        .cmsInspectorID(testId)
    }
}

// MARK: - filterPills Block

/// Granular segmented tabs / pill strip block (`type: "filterPills"`).
/// Renders native iOS 26 `UISegmentedControl` (`SessionsHeaderLozenges` / `SessionTagFilterTabs`)
/// or segmented `Picker` when `style == "segmented"`, and horizontal capsule pills when `style == "pills"`.
struct CmsFilterPillsBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsFilterScope) private var scope
    @Environment(\.openURL) private var openURL
    @StateObject private var runner = CmsItemActionRunner()
    @State private var localValue: String = ""
    @State private var seededLocal = false

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var slug: String { block.slug.flatMap { $0.isEmpty ? nil : $0 } ?? block.id }
    private var column: String { props.string("column").flatMap { $0.isEmpty ? nil : $0 } ?? "status" }
    private var style: String { props.string("style") ?? "segmented" }
    private var dragGroup: String { props.string("dragGroup") ?? "" }
    private var testId: String { props.string("testId").flatMap { $0.isEmpty ? nil : $0 } ?? "Cms.filterPills" }

    private var stateRow: [String: CmsJSON]? {
        guard let sq = props.string("stateQuery"), !sq.isEmpty,
              case .ok(let res) = runtime.state(for: sq) else { return nil }
        return res.rows.first
    }

    private func stateString(_ col: String?) -> String {
        guard let stateRow, let col, !col.isEmpty else { return "" }
        return CmsRichListRow.string(stateRow, col)
    }

    private func stateBool(_ col: String?) -> Bool {
        guard let stateRow, let col, !col.isEmpty else { return false }
        return CmsRichListRow.bool(stateRow, col)
    }

    private var resolvedItems: [(value: String, label: String)] {
        if let oq = props.object("optionsQuery"),
           let qSlug = oq.string("querySlug"), !qSlug.isEmpty,
           case .ok(let res) = runtime.state(for: qSlug),
           !res.rows.isEmpty {
            let vc = oq.string("valueColumn") ?? "value"
            let lc = oq.string("labelColumn") ?? "label"
            var seen = Set<String>()
            var dynamic: [(String, String)] = []
            for row in res.rows {
                let v = row[vc].map { CmsCards.text($0) } ?? ""
                guard seen.insert(v).inserted else { continue }
                let l = row[lc].map { CmsCards.text($0) } ?? ""
                dynamic.append((v, l.isEmpty ? v : l))
            }
            if !dynamic.isEmpty { return dynamic }
        }
        return (props["items"]?.arrayValue ?? []).compactMap { item in
            guard let o = item.objectValue, let v = o.string("value") else { return nil }
            return (v, o.string("label") ?? v)
        }
    }

    private var currentValue: String {
        if let scope {
            return scope.values[column] ?? scope.defaults[column] ?? ""
        }
        return localValue
    }

    private func setSelected(_ next: String?) {
        let normalized = next ?? ""
        if let scope {
            scope.setValue(column, normalized.isEmpty ? nil : normalized, runtime: runtime)
        } else {
            localValue = normalized
            var row: [String: CmsJSON] = ["value": .string(normalized)]
            if column != "value" { row[column] = .string(normalized) }
            runtime.setSelectedRows(slug, rows: [row])
        }
    }

    var body: some View {
        let items = resolvedItems
        let nonAllValues = items.filter { !$0.value.isEmpty }.map(\.value)
        let hasAllItem = items.first?.value == ""
        let applyMode = stateBool(props.string("applyModeColumn"))
        let appliedSet = Set(
            stateString(props.string("appliedValuesColumn"))
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        let isDragging = !dragGroup.isEmpty && runtime.dragChannel.isDragging(group: dragGroup)
        let showsSegmentedLozenges = style == "segmented" && (hasAllItem || applyMode || !dragGroup.isEmpty)
        let hasTabs = showsSegmentedLozenges ? !nonAllValues.isEmpty : !items.isEmpty

        Group {
            if hasTabs {
                if style == "segmented" {
                    if #available(iOS 26.0, macOS 26.0, *), (hasAllItem || applyMode || !dragGroup.isEmpty) {
                        let activeTag: String? = currentValue.isEmpty ? nil : currentValue
                        SessionsHeaderLozenges(
                            topTags: nonAllValues,
                            activeTag: activeTag,
                            isApplyingToSelection: applyMode,
                            appliedToAllSelectedTags: appliedSet,
                            isDragTargetMode: isDragging,
                            onSelectTagFilter: { selected in
                                setSelected(selected)
                            },
                            onApplyTag: { tag in
                                if let action = CmsCardAction(props["applyAction"]) {
                                    runner.perform(
                                        action,
                                        label: tag,
                                        destructive: false,
                                        row: ["value": .string(tag)],
                                        query: slug,
                                        runtime: runtime,
                                        openURL: { openURL($0) }
                                    )
                                }
                            },
                            onDropToTag: { carried, tag in
                                if !dragGroup.isEmpty {
                                    runtime.dragChannel.setDragging(false, group: dragGroup)
                                }
                                if let action = CmsCardAction(props["dropAction"]) {
                                    runner.perform(
                                        action,
                                        label: tag,
                                        destructive: false,
                                        row: ["payload": .string(carried), "value": .string(tag)],
                                        query: slug,
                                        runtime: runtime,
                                        openURL: { openURL($0) }
                                    )
                                }
                            },
                            onDragSessionEnded: {
                                if !dragGroup.isEmpty {
                                    runtime.dragChannel.setDragging(false, group: dragGroup)
                                }
                            },
                            onTabBarHeightChange: { height in
                                scope?.setControlHeight(height)
                            },
                            onTabWidthsChange: { viewportWidth, naturalWidth in
                                scope?.updateTabWidths(viewportWidth: viewportWidth, naturalWidth: naturalWidth)
                            }
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Picker(props.string("ariaLabel") ?? "Filter", selection: Binding(
                            get: { currentValue },
                            set: { setSelected($0) }
                        )) {
                            ForEach(items, id: \.value) { item in
                                Text(item.label).tag(item.value)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            scope?.setControlHeight(height)
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(items, id: \.value) { item in
                                let active = currentValue == item.value
                                Button {
                                    let fallback = scope?.defaults[column] ?? props.string("defaultValue") ?? ""
                                    setSelected(active ? fallback : item.value)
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
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: hasTabs) { _, visible in
            if !visible { scope?.resetTabWidths() }
        }
        .onAppear {
            if let sq = props.string("stateQuery"), !sq.isEmpty {
                runtime.ensureLoaded(sq)
            }
            if let qSlug = props.object("optionsQuery")?.string("querySlug"), !qSlug.isEmpty {
                runtime.ensureLoaded(qSlug)
            }
            if scope == nil && !seededLocal {
                seededLocal = true
                let def = props.string("defaultValue") ?? ""
                localValue = def
                setSelected(def)
            }
        }
        .modifier(CmsItemActionRunnerPresenter(runner: runner, runtime: runtime))
        .cmsInspectorID(testId)
    }
}

// MARK: - searchInput Block

/// Granular search field block (`type: "searchInput"`).
/// Renders native `GlassSearchField` matched to the enclosing `filterScope`'s row height.
struct CmsSearchInputBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsFilterScope) private var scope
    @State private var draft = ""
    @State private var debounceTask: Task<Void, Never>?

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var slug: String { block.slug.flatMap { $0.isEmpty ? nil : $0 } ?? block.id }
    private var column: String { props.string("column").flatMap { $0.isEmpty ? nil : $0 } ?? "q" }
    private var placeholder: String { props.string("placeholder") ?? "Search…" }
    private var debounceMs: Int { Int(props.double("debounceMs") ?? 0) }
    private var testId: String { props.string("testId").flatMap { $0.isEmpty ? nil : $0 } ?? "Cms.searchInput" }

    private func commit(_ text: String) {
        if let scope {
            scope.setValue(column, text.isEmpty ? nil : text, runtime: runtime)
        } else {
            var row: [String: CmsJSON] = ["value": .string(text)]
            if column != "value" { row[column] = .string(text) }
            runtime.setSelectedRows(slug, rows: text.isEmpty ? [] : [row])
        }
    }

    private func schedule(_ text: String) {
        debounceTask?.cancel()
        if debounceMs <= 0 {
            debounceTask = nil
            commit(text)
            return
        }
        let delay = UInt64(debounceMs) * 1_000_000
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            debounceTask = nil
            commit(text)
        }
    }

    var body: some View {
        let matchedHeight = scope?.matchedHeight
        GlassSearchField(
            placeholder,
            text: Binding(
                get: { draft },
                set: { next in
                    draft = next
                    schedule(next)
                }
            ),
            minHeight: matchedHeight
        )
        .uiKitIdentifier(testId)
        .cmsInspectorID(testId)
        .onAppear {
            if let scope {
                draft = scope.values[column] ?? scope.defaults[column] ?? ""
            }
        }
        .onChange(of: scope?.resetGeneration ?? 0) { _, _ in
            debounceTask?.cancel()
            debounceTask = nil
            draft = scope?.values[column] ?? scope?.defaults[column] ?? ""
        }
        .onChange(of: scope?.values[column] ?? "") { _, next in
            if next.isEmpty && !draft.isEmpty && debounceTask == nil {
                draft = ""
            }
        }
        .onDisappear {
            debounceTask?.cancel()
        }
    }
}

// MARK: - filterMenu Block

/// Granular multi-facet filter menu button (`type: "filterMenu"`).
/// Renders native `RipulMenu` with `MenuIcons` and matches the enclosing `filterScope`'s
/// control height and trailing-button width for 2×2 toolbar alignment.
struct CmsFilterMenuBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsFilterScope) private var scope
    @State private var localValues: [String: String] = [:]

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var slug: String { block.slug.flatMap { $0.isEmpty ? nil : $0 } ?? block.id }
    private var testId: String { props.string("testId").flatMap { $0.isEmpty ? nil : $0 } ?? "Cms.filterMenu" }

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
        (props["facets"]?.arrayValue ?? []).compactMap { entry in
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
        if let qSlug = facet.optionsQuerySlug, !qSlug.isEmpty, case .ok(let res) = runtime.state(for: qSlug) {
            for row in res.rows {
                guard let val = row[facet.valueColumn].map({ CmsCards.text($0) }), !val.isEmpty else { continue }
                guard seen.insert(val).inserted else { continue }
                let lbl = facet.labelColumn.flatMap { row[$0].map { CmsCards.text($0) } }
                out.append((val, (lbl?.isEmpty == false ? lbl! : val)))
            }
        }
        return out
    }

    private var stateRow: [String: CmsJSON]? {
        guard let sq = props.string("stateQuery"), !sq.isEmpty,
              case .ok(let res) = runtime.state(for: sq) else { return nil }
        return res.rows.first
    }

    private func value(for column: String) -> String {
        scope?.values[column] ?? localValues[column] ?? ""
    }

    private func setValue(_ column: String, _ next: String?) {
        if let scope {
            scope.setValue(column, next, runtime: runtime)
        } else {
            if let next, !next.isEmpty { localValues[column] = next }
            else { localValues.removeValue(forKey: column) }
            var row: [String: CmsJSON] = [:]
            for f in facets { row[f.column] = .string(localValues[f.column] ?? "") }
            runtime.setSelectedRows(slug, rows: [row])
        }
    }

    var body: some View {
        let visibleFacets = facets.filter { f in
            !f.hideWhenEmpty || !facetOptions(for: f).isEmpty || !value(for: f.column).isEmpty
        }
        let icon = props.string("icon").flatMap { $0.isEmpty ? nil : $0 } ?? "line.3.horizontal.decrease"
        let appearance = props.string("appearance") ?? "field"
        let besideSearch = appearance != "capsule"
        let active: Bool = {
            if let col = props.string("activeColumn"), !col.isEmpty, let stateRow {
                return CmsRichListRow.bool(stateRow, col)
            }
            return visibleFacets.contains { !value(for: $0.column).isEmpty }
        }()
        let label: String = {
            if let col = props.string("labelColumn"), !col.isEmpty, let stateRow {
                return CmsRichListRow.string(stateRow, col)
            }
            return ""
        }()
        let matchTrailing = besideSearch && (props.bool("matchTrailingWidth") ?? true)
        let matchedWidth = matchTrailing ? scope?.matchedTrailingWidth : nil
        let matchedHeight = scope?.matchedHeight

        Group {
            if !visibleFacets.isEmpty {
                RipulMenu {
                    MenuIcons {
                        ForEach(visibleFacets) { facet in
                            let opts = facetOptions(for: facet)
                            if !opts.isEmpty {
                                let selection = Binding<String>(
                                    get: { value(for: facet.column) },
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
                        if active {
                            Divider()
                            Button {
                                let cols = visibleFacets.map(\.column)
                                if let scope {
                                    scope.clearColumns(cols, runtime: runtime)
                                } else {
                                    for c in cols { localValues.removeValue(forKey: c) }
                                    runtime.setSelectedRows(slug, rows: [[:]])
                                }
                            } label: {
                                Label("Clear filters", systemImage: "arrow.counterclockwise")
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
                    .modifier(CmsFilterMenuChrome(besideSearch: besideSearch, active: active, minWidth: matchedWidth, minHeight: matchedHeight))
                }
                .accessibilityLabel(active && !label.isEmpty ? "Filter: \(label)" : "Filter")
                .uiKitIdentifier(testId)
                .cmsInspectorID(testId)
            }
        }
        .onAppear {
            if let sq = props.string("stateQuery"), !sq.isEmpty {
                runtime.ensureLoaded(sq)
            }
            for f in facets {
                if let qSlug = f.optionsQuerySlug, !qSlug.isEmpty {
                    runtime.ensureLoaded(qSlug)
                }
            }
        }
    }
}

private struct CmsFilterMenuChrome: ViewModifier {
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
