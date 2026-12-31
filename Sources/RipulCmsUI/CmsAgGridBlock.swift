import SwiftUI

/// Native `agGrid` twin. The projection is an AUTHORED decision
/// (`nativePresentation`: auto/list/cards/grid + `nativeColumns` reduced
/// set) — the designer knows whether readers need columnar alignment or
/// entity browsing; the renderer supplies the default (`auto` → list) and
/// renders whichever projection natively. The data role is projection-
/// invariant: the query, params, shared selection and the aggregate output
/// row (`${key}_${aggFunc}` + row_count) behave identically in all three.
struct CmsAgGridBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    @State private var searchText = ""
    /// `openRowForm`: the record form a row's tap opens.
    @State private var rowForm: CmsRecordFormRequest?
    @State private var sortKey: String?
    @State private var sortAscending = true
    /// Expanded group keys. Groups start COLLAPSED — AG Grid's
    /// groupDefaultExpanded defaults to 0, so the web shows summary rows too.
    @State private var expandedGroups: Set<String> = []
    /// Reader's presentation pick when the designer enabled the view toggle.
    /// Stored as an abstract intent ("browse"/"grid") — not a concrete
    /// presentation — so a saved view that redefines what browse means
    /// (list vs cards) is still honoured.
    @State private var userViewIntent: String?
    /// Natural height of the grid body's rows — caps the vertical scroll
    /// area so the pinned total row packs up under the last row when rows
    /// are sparse instead of sitting at the bottom of the block height.
    @State private var gridBodyHeight: CGFloat = 0
    /// Runs the phone list's swipe actions (`swipeActions`, CmsSwipe).
    @StateObject private var swipeRunner = CmsItemActionRunner()
    @Environment(\.openURL) private var openURL

    private var outputSlug: String { block.slug ?? block.id }
    /// The grid's READ query. A gridViewSwitcher view can re-bind it via the
    /// runtime query-override channel (web parity); a blank/absent override
    /// keeps the authored base `querySlug`. Editing (table/mutations) is
    /// unaffected — it stays on the base binding.
    private var querySlug: String {
        if let override = runtime.gridQueryOverrides[outputSlug], !override.isEmpty {
            return override
        }
        return props.string("querySlug") ?? ""
    }

    /// Active saved-view state applied by a gridViewSwitcher (runtime channel).
    private var viewState: [String: CmsJSON]? {
        runtime.gridViewStates[outputSlug]?.objectValue
    }

    /// Twin of the web's VIEW_STATE_EXCLUDED_KEYS plus the runtime-state keys
    /// that are applied separately (sortModel/columnOrder) or degraded
    /// (filterModel).
    private static let viewExcludedKeys: Set<String> = [
        "tableSlug", "querySlug", "editMutationSlug", "insertMutationSlug",
        "deleteMutationSlug", "filterModel", "sortModel", "columnOrder",
    ]

    /// Effective props: the base block props with the active view's prop
    /// overrides merged on top — the exact semantics of the web's
    /// setState(viewOverride) merge. No view -> base props.
    private var props: [String: CmsJSON] {
        guard let viewState else { return block.props }
        var merged = block.props
        for (key, value) in viewState where !Self.viewExcludedKeys.contains(key) {
            merged[key] = value
        }
        return merged
    }

    private var viewFingerprint: String {
        runtime.gridViewStates[outputSlug].map { CmsRuntime.stableHash($0) } ?? ""
    }

    /// Seed the sort state from the view's sortModel (first entry) — the twin
    /// of applyViewRuntimeState. No sortModel in the view -> clear the sort.
    private func seedSortFromView() {
        guard let viewState else { return }
        if case .array(let model) = viewState["sortModel"] ?? .null,
           let first = model.first?.objectValue,
           let colId = first.string("colId") {
            sortKey = colId
            sortAscending = (first.string("sort") ?? "asc") == "asc"
        } else {
            sortKey = nil
        }
    }
    private var authoredPresentation: String {
        let p = props.string("nativePresentation") ?? "auto"
        return p == "auto" ? "list" : p
    }
    /// The non-grid segment of the reader toggle: the authored browse
    /// presentation, falling back to list when the author picked grid itself.
    private var browsePresentation: String {
        authoredPresentation == "grid" ? "list" : authoredPresentation
    }
    private func viewToggleEnabled(visibleColumnCount: Int) -> Bool {
        CmsAgGridLayout.showsViewToggle(props: props, visibleColumnCount: visibleColumnCount)
    }
    private func activePresentation(visibleColumnCount: Int) -> String {
        guard viewToggleEnabled(visibleColumnCount: visibleColumnCount), let userViewIntent else { return authoredPresentation }
        return userViewIntent == "grid" ? "grid" : browsePresentation
    }
    private var viewIntentPersistenceKey: String {
        "io.ripul.cms.gridPresentation.\(runtime.cmsId).\(outputSlug)"
    }
    private func viewIntentBinding(visibleColumnCount: Int) -> Binding<String> {
        Binding(
            get: { activePresentation(visibleColumnCount: visibleColumnCount) == "grid" ? "grid" : "browse" },
            set: { intent in
                userViewIntent = intent
                UserDefaults.standard.set(intent, forKey: viewIntentPersistenceKey)
            }
        )
    }
    /// `contained` (default) scrolls records inside the block's height —
    /// parity with the web grid; `page` flows rows with the page scroll.
    private var scrollContained: Bool { (props.string("nativeScroll") ?? "contained") != "page" }
    /// True when the outer block frame pins an explicit vertical height
    /// (`frame.size == "fixed"`). In that case the inner scroll container flexes
    /// to fit the remaining height inside the frame instead of forcing a 400pt
    /// height that overflows above/below the block.
    private var hasFixedFrameHeight: Bool { CmsAgGridLayout.fixedFrameHeight(of: block.presentationFrame) != nil }
    private var effectiveScrollHeight: CGFloat? {
        CmsAgGridLayout.effectiveScrollHeight(frame: block.presentationFrame, props: props)
    }
    private var gridTitle: String? {
        let t = props.string("title")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }
    private var tableDef: CmsTableDef? {
        guard let slug = props.string("tableSlug"), !slug.isEmpty else { return nil }
        return runtime.tableDefs[slug]
    }
    private var isSiteScoped: Bool { runtime.client.siteKeyId != nil }
    private var editMutation: CmsMutationDef? {
        guard props.bool("enableCellEditing") == true,
              let slug = props.string("editMutationSlug"), !slug.isEmpty,
              let def = runtime.mutationDefs[slug],
              CmsAgGridEditing.canEdit(table: tableDef, mutation: def, membership: runtime.membership,
                                       isSiteScoped: isSiteScoped, readOnlyReason: runtime.client.readOnlyReason) else {
            return nil
        }
        return def
    }
    private var insertMutation: CmsMutationDef? {
        guard let slug = props.string("insertMutationSlug"), !slug.isEmpty,
              let def = runtime.mutationDefs[slug],
              CmsAgGridEditing.canEdit(table: tableDef, mutation: def, membership: runtime.membership,
                                       isSiteScoped: isSiteScoped, readOnlyReason: runtime.client.readOnlyReason) else {
            return nil
        }
        return def
    }
    private var deleteMutation: CmsMutationDef? {
        guard let slug = CmsAgGridEditing.resolveDeleteMutationSlug(props: props, mutations: runtime.mutationDefs),
              let def = runtime.mutationDefs[slug],
              CmsAgGridEditing.canEdit(table: tableDef, mutation: def, membership: runtime.membership,
                                       isSiteScoped: isSiteScoped, readOnlyReason: runtime.client.readOnlyReason) else {
            return nil
        }
        return def
    }
    private var canTapToEdit: Bool { editMutation != nil }
    private var hasWatchingModal: Bool { runtime.isSelectionQueryWatched(querySlug) }
    private var showsRowDisclosure: Bool { hasDrillLink || canTapToEdit || hasWatchingModal || block.props["openRowForm"] != nil }
    private var searchEnabled: Bool { props.bool("enableFiltering") ?? true }
    private var sortEnabled: Bool { props.bool("enableSorting") ?? true }
    private var showGrandTotal: Bool { (props.string("grandTotalRow") ?? "none") != "none" }
    /// Locked groups: fixed summary labels, no expand chevron.
    private var groupsLocked: Bool { props.bool("suppressGroupExpand") ?? false }
    private var selectionMode: String {
        switch props.string("rowSelectionMode") ?? "none" {
        case "multiRow": return "multi"
        case "singleRow": return "single"
        default: return "none"
        }
    }

    // MARK: - Column model

    struct Column: Identifiable {
        var key: String
        var valueFrom: String
        var label: String
        var format: String?
        var transform: String?
        var width: CGFloat?
        var rowGroup: Bool
        var aggFunc: String?
        var excludeFromTotals: Bool
        var hideDetailValue: Bool
        /// Mirrors the web column config's `visible` flag. Hidden columns are
        /// still tracked so they don't get re-appended from the query schema.
        var visible: Bool
        /// Frozen columns ('left'/'right') — the author's row-identity signal.
        var pinned: String?
        /// Explicit per-column image config — the cards projection renders it.
        var image: [String: CmsJSON]?
        /// Render the cell as a link that drills — publishes the row to the
        /// shared selection so a modal/drawer watching this query opens.
        /// Independent of `rowSelectionMode` (a drill grid needn't be selectable).
        var drillLink: Bool
        /// The column's own presentation (format, style rules, chip,
        /// picture), for a `listRow`'s slots, chip and pictures.
        var presentation: CmsColumnPresentation? = nil
        var id: String { key }
    }

    /// The columns explicitly configured on the block (`props.columns`), in the
    /// author's order (a view `columnOrder` re-sorts them). This is the
    /// CUSTOMISED subset — NOT necessarily every result column. The web only
    /// stores the columns it needs to customise; `resolvedColumns(schema:)`
    /// appends the rest of the query's schema on top (see there).
    ///
    /// Web precedence: `columnViewRef` (schema column-view) → `columnDefsRef`
    /// (page-level columnDefs block) → inline `columns`.
    private var configuredColumns: [Column] {
        let rawColumns: [CmsJSON]
        if let ref = props.string("columnViewRef"), !ref.isEmpty,
           let cv = runtime.columnViews[ref], let cvCols = cv.columns {
            rawColumns = cvCols
        } else if let ref = props.string("columnDefsRef"), !ref.isEmpty,
                  let defsColumns = runtime.columnDefs[ref] {
            rawColumns = defsColumns
        } else if case .array(let inline) = props["columns"] ?? .null {
            rawColumns = inline
        } else {
            return []
        }
        var all: [Column] = rawColumns.compactMap { entry in
            guard let obj = entry.objectValue, let key = obj.string("key") else { return nil }
            return Column(
                key: key,
                valueFrom: obj.string("valueFrom") ?? key,
                label: obj.string("label") ?? CmsRecordCardsBlockView.humanize(key),
                format: obj.string("format"),
                transform: obj.string("transform"),
                width: obj.double("width").map { CGFloat($0) },
                rowGroup: obj.bool("rowGroup") ?? false,
                aggFunc: obj.string("aggFunc"),
                excludeFromTotals: obj.bool("excludeFromTotals") ?? false,
                hideDetailValue: obj.bool("hideDetailValue") ?? false,
                visible: obj.bool("visible") ?? true,
                pinned: obj.string("pinned"),
                image: obj.object("image"),
                drillLink: obj.bool("drillLink") ?? false,
                presentation: CmsColumnPresentation(key: key, json: obj)
            )
        }
        // View columnOrder (runtime state) orders columns; unknown keys keep
        // their relative position at the end.
        if let viewState, case .array(let order) = viewState["columnOrder"] ?? .null {
            let ids = order.compactMap { $0.stringValue }
            if !ids.isEmpty {
                let index = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                all = all.enumerated().sorted { a, b in
                    let ia = index[a.element.key] ?? (order.count + a.offset)
                    let ib = index[b.element.key] ?? (order.count + b.offset)
                    return ia < ib
                }.map { $0.element }
            }
        }
        return all
    }

    /// The rendered column set. Twin of the web's `resolveColumns`: the
    /// configured columns first, then EVERY result-schema column that wasn't
    /// configured, appended in schema order — so a grid that customises only a
    /// few columns still shows the full row, exactly like the web grid. Without
    /// this append the native grid would show only the handful of columns that
    /// happened to be customised (the missing-columns bug). A configured column
    /// is matched by its slot `key`, mirroring the web's `seen.add(cfg.key)`.
    ///
    /// The native-only `nativeColumns` knob still wins when authored: it
    /// whitelists/reorders the final set (its comma order is the column order),
    /// letting a designer deliberately reduce the native grid to a subset.
    private func resolvedColumns(schema: [CmsQueryResultColumn]) -> [Column] {
        var out = configuredColumns
        let seen = Set(out.map { $0.key })
        for col in schema where !seen.contains(col.name) {
            out.append(Column(
                key: col.name,
                valueFrom: col.name,
                label: CmsRecordCardsBlockView.humanize(col.name),
                format: nil, transform: nil, width: nil, rowGroup: false, aggFunc: nil,
                excludeFromTotals: false, hideDetailValue: false, visible: true,
                pinned: nil, image: nil, drillLink: false
            ))
        }
        let reduced = (props.string("nativeColumns") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !reduced.isEmpty {
            // uniquingKeysWith (not uniqueKeysWithValues) — duplicate keys would
            // otherwise TRAP; keep the first slot for a given key.
            let byKey = Dictionary(out.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            return reduced.compactMap { byKey[$0] }
        }
        return out
    }

    // MARK: - Body

    var body: some View {
        content
            .modifier(CmsRecordFormPresenter(runtime: runtime, request: $rowForm))
            .modifier(CmsItemActionRunnerPresenter(runner: swipeRunner, runtime: runtime))
            .onAppear {
                runtime.ensureLoaded(querySlug)
                userViewIntent = UserDefaults.standard.string(forKey: viewIntentPersistenceKey)
            }
            .onChange(of: stateFingerprint) { _ in publishAggregates() }
            .onAppear { publishAggregates() }
            .onChange(of: viewFingerprint) { _ in
                seedSortFromView()
                publishAggregates()
            }
            .onAppear { seedSortFromView() }
            // A view re-bind swaps the read query — load the new one (the
            // switch itself is reactive; onAppear won't fire again).
            .onChange(of: querySlug) { newSlug in runtime.ensureLoaded(newSlug) }
    }

    @ViewBuilder
    private var content: some View {
        switch runtime.state(for: querySlug) {
        case .idle, .loading:
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.vertical, 24)
        case .waiting(let reason):
            Label(reason, systemImage: "hourglass")
                .font(runtime.theme.font(.footnote))
                .foregroundColor(runtime.theme.textSecondary)
                .padding(12)
        case .error(let message):
            CmsQueryErrorView(message: message, querySlug: querySlug)
        case .ok(let result):
            // Configured columns + every unconfigured schema column appended
            // (web parity — see resolvedColumns). No columns configured at all
            // → the full schema, unchanged from before.
            let cols = resolvedColumns(schema: result.schema)
            let visibleCols = cols.filter { $0.visible }
            let rows = displayRows(result.rows, columns: cols)
            // `groupDefaultExpanded` (AG Grid's): groups start open, and stay
            // as the viewer leaves them until the rows reload.
            let groupCol = cols.first { $0.rowGroup }
            let seedKey = groupCol.map { col in "\(result.rows.count)|" + groupedKeys(result.rows, by: col).joined(separator: "\u{1}") }
            let currentPresentation = activePresentation(visibleColumnCount: visibleCols.count)
            VStack(alignment: .leading, spacing: 8) {
                if let gridTitle {
                    Text(gridTitle)
                        .font(runtime.theme.font(.headline, weight: .semibold))
                        .foregroundColor(runtime.theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                toolbar(columns: visibleCols, allColumns: cols)
                switch currentPresentation {
                case "cards":
                    contained { cardsProjection(columns: visibleCols) }
                case "grid":
                    gridProjection(rows: rows, columns: cols)
                default:
                    contained { listProjection(rows: rows, columns: cols) }
                }
                // Grid renders its own column-aligned pinned total row.
                if showGrandTotal && currentPresentation != "grid" {
                    grandTotalRow(columns: visibleCols)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: hasFixedFrameHeight ? .infinity : nil, alignment: .topLeading)
            .clipped()
            .task(id: seedKey) {
                // Unset keeps today's behaviour exactly (closed, kept across reloads).
                guard let groupCol, props.double("groupDefaultExpanded") != nil else { return }
                expandedGroups = CmsLevers.groupsStartOpen(props.double("groupDefaultExpanded"))
                    ? Set(groupedKeys(result.rows, by: groupCol)) : []
            }
        }
    }

    /// Contained mode: records scroll inside the block's authored height
    /// instead of flowing with the page. When bounded by an explicit fixed
    /// outer frame (`hasFixedFrameHeight`), fills the remaining vertical space
    /// so the block never overflows its frame.
    @ViewBuilder
    private func contained<V: View>(@ViewBuilder _ inner: () -> V) -> some View {
        if scrollContained {
            if let height = effectiveScrollHeight {
                ScrollView(.vertical, showsIndicators: true) {
                    inner()
                }
                .frame(height: height)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    inner()
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        } else {
            inner()
        }
    }

    // MARK: - Shared toolbar (search + sort + add + view toggle)

    @ViewBuilder
    private func toolbar(columns: [Column], allColumns: [Column]) -> some View {
        let toggleShown = viewToggleEnabled(visibleColumnCount: columns.count)
        let addMutation = insertMutation
        if searchEnabled || sortEnabled || toggleShown || addMutation != nil {
            HStack(spacing: 10) {
                if searchEnabled {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundColor(runtime.theme.textSecondary)
                        TextField("Search", text: $searchText)
                            .font(runtime.theme.font(.subheadline))
                            .textFieldStyle(.plain)
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(runtime.theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(runtime.theme.divider.opacity(0.15)))
                }
                if sortEnabled {
                    RipulMenu { MenuIcons {
                        ForEach(columns) { column in
                            Button {
                                if sortKey == column.key { sortAscending.toggle() } else { sortKey = column.key; sortAscending = true }
                            } label: {
                                if sortKey == column.key {
                                    Label(column.label, systemImage: sortAscending ? "arrow.up" : "arrow.down")
                                } else {
                                    Text(column.label)
                                }
                            }
                        }
                        if sortKey != nil {
                            Divider()
                            Button("Clear sort") { sortKey = nil }
                        }
                    }} label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.subheadline)
                            .foregroundColor(sortKey == nil ? runtime.theme.textSecondary : runtime.theme.primary)
                            .padding(.vertical, 4)
                    }
                }
                if !searchEnabled { Spacer(minLength: 0) }
                if let addMutation {
                    Button {
                        openRowEditor(row: [:], columns: allColumns, isInsert: true, mutation: addMutation)
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(runtime.theme.font(.footnote, weight: .semibold))
                            .foregroundColor(runtime.theme.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(runtime.theme.primary.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("cms.agGrid.add")
                }
                if toggleShown {
                    Picker("View", selection: viewIntentBinding(visibleColumnCount: columns.count)) {
                        Image(systemName: browsePresentation == "cards" ? "square.grid.2x2" : "list.bullet")
                            .tag("browse")
                        Image(systemName: "tablecells")
                            .tag("grid")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 96)
                    .accessibilityIdentifier("cms.agGrid.viewToggle")
                }
            }
        }
    }

    // MARK: - Row pipeline (filter + sort — shared by list and grid)

    private func displayRows(_ rows: [[String: CmsJSON]], columns: [Column]) -> [[String: CmsJSON]] {
        var out = rows
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if !query.isEmpty {
            out = out.filter { row in
                columns.contains { row[$0.valueFrom]?.displayString.lowercased().contains(query) == true }
            }
        }
        if let sortKey, let column = columns.first(where: { $0.key == sortKey }) {
            out.sort { a, b in
                let va = a[column.valueFrom]?.displayString ?? ""
                let vb = b[column.valueFrom]?.displayString ?? ""
                let result: Bool
                if let na = Double(va), let nb = Double(vb) {
                    result = na < nb
                } else {
                    result = va.localizedCaseInsensitiveCompare(vb) == .orderedAscending
                }
                return sortAscending ? result : !result
            }
        }
        return out
    }

    // MARK: - List projection

    private func listProjection(rows: [[String: CmsJSON]], columns: [Column]) -> some View {
        // Row composition: first non-group column = title; first numeric/
        // formatted column = trailing value; next two = subtitle line.
        let bodyCols = columns.filter { !$0.rowGroup && $0.visible }
        let titleCol = bodyCols.first
        let trailingCol = bodyCols.dropFirst().first { $0.aggFunc != nil || $0.format != nil }
            ?? bodyCols.dropFirst().first { col in
                if case .ok(let r) = runtime.state(for: querySlug), let first = r.rows.first {
                    return first[col.valueFrom]?.doubleValue != nil
                }
                return false
            }
        let subtitleCols = bodyCols.dropFirst().filter { $0.key != trailingCol?.key }.prefix(2)
        let groupCol = columns.first { $0.rowGroup }
        let style = listStyle

        return Group {
            if style.isBareSystem && rowLayout == nil && props["swipeActions"]?.objectValue == nil {
                bareListProjection(rows: rows, columns: columns, groupCol: groupCol, title: titleCol,
                                   trailing: trailingCol, subtitle: Array(subtitleCols))
            } else {
                styledListProjection(rows: rows, columns: columns, groupCol: groupCol, title: titleCol,
                                     trailing: trailingCol, subtitle: Array(subtitleCols), style: style)
            }
        }
    }

    /// The grid's row layout (`listRow`): which columns go in which part of a
    /// list row. Without it rows are filled as they always have been.
    private var rowLayout: CmsListRowLayout? { CmsListRowLayout(props["listRow"]) }

    /// A column's presentation by key or field, for the row layout: a
    /// configured column's own, else the bare field. The configured columns
    /// are read whatever `nativeColumns` keeps (the web's reading): a row
    /// layout names its own columns, hidden ones included, and a chip or
    /// picture must still find its rules and image chain.
    private func presentation(_ name: String, in all: [Column]) -> CmsColumnPresentation {
        if let col = all.first(where: { $0.key == name }) ?? all.first(where: { $0.valueFrom == name }) {
            return col.presentation ?? CmsColumnPresentation(key: col.key, valueFrom: col.valueFrom,
                                                             json: ["format": col.format.map(CmsJSON.string) ?? .null,
                                                                    "transform": col.transform.map(CmsJSON.string) ?? .null])
        }
        return CmsColumnPresentation(key: name, json: nil)
    }

    /// The site's list style for this grid (the view's `listStyle` first).
    private var listStyle: CmsResolvedListStyle {
        CmsResolvedListStyle(config: runtime.themeConfig, block: props.string("listStyle"), theme: runtime.theme)
    }

    /// The list as it has always looked: the built-in `system` style with
    /// nothing set keeps it exactly.
    private func bareListProjection(rows: [[String: CmsJSON]], columns: [Column], groupCol: Column?,
                                    title titleCol: Column?, trailing trailingCol: Column?,
                                    subtitle subtitleCols: [Column]) -> some View {
        VStack(spacing: 0) {
            if let groupCol {
                ForEach(groupedKeys(rows, by: groupCol), id: \.self) { groupValue in
                    let groupRows = rows.filter { $0[groupCol.valueFrom]?.displayString == groupValue }
                    let expanded = expandedGroups.contains(groupValue)
                    groupHeader(groupValue, rows: groupRows, columns: columns, expanded: expanded)
                    if expanded {
                        rowList(groupRows, columns: columns, title: titleCol, trailing: trailingCol, subtitle: Array(subtitleCols))
                    }
                }
            } else {
                rowList(rows, columns: columns, title: titleCol, trailing: trailingCol, subtitle: Array(subtitleCols))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(runtime.theme.divider.opacity(0.08))
        )
    }

    /// The list in the site's list style: the rows of each group (or all
    /// rows) laid out by `CmsStyledRows`, each drawn by `CmsListRowContent`.
    private func styledListProjection(rows: [[String: CmsJSON]], columns: [Column], groupCol: Column?,
                                      title: Column?, trailing: Column?, subtitle: [Column],
                                      style: CmsResolvedListStyle) -> some View {
        let header = rowLayout?.groupHeader
        let all = configuredColumns + columns
        return VStack(spacing: style.layout == .cards ? style.gap : 8) {
            if let groupCol {
                ForEach(groupedKeys(rows, by: groupCol), id: \.self) { groupValue in
                    let groupRows = rows.filter { $0[groupCol.valueFrom]?.displayString == groupValue }
                    let expanded = expandedGroups.contains(groupValue)
                    if let header, let first = groupRows.first {
                        listGroupHeader(header, key: groupValue, row: first, columns: all, expanded: expanded)
                    } else {
                        groupHeader(
                            groupValue,
                            rows: groupRows,
                            columns: columns,
                            expanded: expanded,
                            cornerRadius: style.layout == .plain ? 0 : style.cornerRadius
                        )
                    }
                    if expanded {
                        styledRows(groupRows, columns: columns, title: title, trailing: trailing, subtitle: subtitle, style: style)
                    }
                }
            } else {
                styledRows(rows, columns: columns, title: title, trailing: trailing, subtitle: subtitle, style: style)
            }
        }
    }

    /// A row's swipe actions (`swipeActions`), run by the swipe runner; nil when the grid has none.
    private var swipeSet: (([String: CmsJSON]) -> GlassSwipeSet)? {
        guard let config = props["swipeActions"], config.objectValue != nil else { return nil }
        let slug = querySlug
        return { row in
            let key = CmsSwipeRowKey.of(row)
            return CmsSwipe.glassSet(CmsSwipe.resolve(config, row: row), theme: runtime.theme, key: key) { action in
                swipeRunner.perform(action, row: row, query: slug, runtime: runtime, openURL: { openURL($0) })
            }
        }
    }

    private func styledRows(_ rows: [[String: CmsJSON]], columns: [Column], title: Column?, trailing: Column?,
                            subtitle: [Column], style: CmsResolvedListStyle) -> some View {
        let layout = rowLayout
        let configured = configuredColumns
        let all = configured + columns
        let presentations = configured.compactMap(\.presentation)
        let separatorLeading = layout?.separatorLeadingInset(style: style) ?? style.paddingHorizontal
        return CmsStyledRows(style: style, items: rows, separatorInset: separatorLeading, swipe: swipeSet) { row in
            let selected = isSelected(row)
            Button {
                rowTapped(row, columns: columns)
            } label: {
                if let layout {
                    CmsLayoutRowContent(
                        style: style, layout: layout, row: row,
                        column: { presentation($0, in: all) },
                        // The row's tap drills or edits; its title keeps the style's colour.
                        navigates: showsRowDisclosure,
                        rowStyle: CmsColumnPresentation.rowStyle(row: row, columns: presentations)
                    ) {
                        if !showsRowDisclosure && selectionMode != "none" {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.subheadline)
                                .foregroundColor(selected ? runtime.theme.primary : runtime.theme.textSecondary.opacity(0.4))
                        }
                    }
                } else {
                CmsListRowContent(
                    style: style,
                    title: title.map { cellText(row, $0) } ?? "",
                    titleColor: hasDrillLink ? drillLinkColor : nil,
                    subtitle: subtitle.isEmpty ? nil
                        : subtitle.map { "\($0.label): \(cellText(row, $0))" }.joined(separator: " · "),
                    trailing: trailing.map { cellText(row, $0) },
                    navigates: showsRowDisclosure
                ) {
                    if !showsRowDisclosure && selectionMode != "none" {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline)
                            .foregroundColor(selected ? runtime.theme.primary : runtime.theme.textSecondary.opacity(0.4))
                    }
                }
                }
            }
            .buttonStyle(.plain)
            .cmsInspectorID("Cms.agGrid.listRow")
        }
    }

    private func groupedKeys(_ rows: [[String: CmsJSON]], by column: Column) -> [String] {
        var seen = Set<String>()
        var keys: [String] = []
        for row in rows {
            let v = row[column.valueFrom]?.displayString ?? ""
            if seen.insert(v).inserted { keys.append(v) }
        }
        return keys
    }

    private func toggleGroup(_ key: String) {
        guard !groupsLocked else { return }
        withAnimation(.snappy) {
            if expandedGroups.contains(key) { expandedGroups.remove(key) } else { expandedGroups.insert(key) }
        }
    }

    /// An optional compact heading for a list. Its templates read group-level
    /// labels from the first row. Expansion always uses the real grouping key.
    private func listGroupHeader(_ header: CmsListRowLayout.GroupHeader, key: String, row: [String: CmsJSON],
                                 columns: [Column], expanded: Bool) -> some View {
        func words(_ text: String) -> String? {
            CmsListRowLayout.fill(text, row: row, column: { presentation($0, in: columns) })
        }
        let theme = runtime.theme
        let label = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(words(header.title) ?? key)
                .modifier(CmsScaledFont(theme: theme, size: 15, weight: .semibold, relativeTo: .subheadline))
            if let detail = header.detail.flatMap(words) {
                Text(detail)
                    .modifier(CmsScaledFont(theme: theme, size: 12, weight: .regular, relativeTo: .caption))
            }
            Spacer(minLength: 0)
            if !groupsLocked {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .bottomLeading)
        .modifier(CmsListActionClearance())
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        return Group {
            if groupsLocked {
                label.accessibilityAddTraits(.isHeader)
            } else {
                Button { toggleGroup(key) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
            }
        }
    }

    /// Collapsed-group summary row: chevron (unless locked), group value,
    /// count, and the group's aggregates — the web's group row reading.
    private func groupHeader(_ value: String, rows: [[String: CmsJSON]], columns: [Column], expanded: Bool, cornerRadius: CGFloat = 0) -> some View {
        let aggCols = columns.filter { $0.aggFunc != nil && $0.visible }
        let totals = Self.computeTotals(rows: rows, columns: aggCols.map {
            AggColumn(key: $0.key, valueFrom: $0.valueFrom, fn: $0.aggFunc ?? "")
        })
        let summary = aggCols.compactMap { column -> String? in
            let value = aggregateText(column, totals: totals)
            return value.isEmpty ? nil : "\(column.label) \(value)"
        }
        return Button {
            toggleGroup(value)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if !groupsLocked {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundColor(runtime.theme.textSecondary)
                    }
                    // Pinned (frozen) fields lead in bold — the author's
                    // row identity — then the group-by value.
                    if let pinned = pinnedSummary(rows: rows, columns: columns) {
                        Text(pinned)
                            .font(runtime.theme.font(.subheadline, weight: .semibold))
                            .foregroundColor(runtime.theme.textPrimary)
                            .lineLimit(1)
                        Text(value.isEmpty ? "—" : value)
                            .font(runtime.theme.font(.subheadline))
                            .foregroundColor(runtime.theme.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text(value.isEmpty ? "—" : value)
                            .font(runtime.theme.font(.subheadline, weight: .semibold))
                            .foregroundColor(runtime.theme.textPrimary)
                    }
                    Spacer(minLength: 8)
                    Text("\(rows.count)")
                        .font(runtime.theme.font(.caption2, weight: .medium))
                        .foregroundColor(runtime.theme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(runtime.theme.divider.opacity(0.5)))
                }
                if !summary.isEmpty {
                    Text(summary.joined(separator: "  ·  "))
                        .font(runtime.theme.font(.caption))
                        .foregroundColor(runtime.theme.textSecondary)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(runtime.theme.divider.opacity(0.15), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Frozen (pinned) columns surface in the folded title row — but only
    /// values UNIFORM across the group; a varying value would misrepresent
    /// the group as a whole.
    private func pinnedSummary(rows: [[String: CmsJSON]], columns: [Column]) -> String? {
        let pinnedCols = columns.filter { $0.pinned != nil && !$0.rowGroup && $0.visible }
        guard !pinnedCols.isEmpty else { return nil }
        let parts: [String] = pinnedCols.compactMap { col in
            let values = Set(rows.map { cellTextIgnoringDetailFlag($0, col) })
            guard values.count == 1, let only = values.first, !only.isEmpty else { return nil }
            return only
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Group-level read of a cell — hideDetailValue blanks LEAF rows only,
    /// so the group header ignores it.
    private func cellTextIgnoringDetailFlag(_ row: [String: CmsJSON], _ column: Column) -> String {
        guard let value = row[column.valueFrom], value != .null else { return "" }
        let s = value.displayString
        let t = column.transform.map { CmsFormatValue.applyTransform(s, transform: $0) } ?? s
        if let format = column.format, !format.isEmpty {
            return CmsFormatValue.apply(t, pattern: format)
        }
        return t
    }

    private func rowList(_ rows: [[String: CmsJSON]], columns: [Column], title: Column?, trailing: Column?, subtitle: [Column]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
            listRow(row, columns: columns, title: title, trailing: trailing, subtitle: subtitle)
            if index < rows.count - 1 {
                Divider().padding(.leading, 12)
            }
        }
    }

    private func listRow(_ row: [String: CmsJSON], columns: [Column], title: Column?, trailing: Column?, subtitle: [Column]) -> some View {
        let selected = isSelected(row)
        return Button {
            rowTapped(row, columns: columns)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if let title {
                        Text(cellText(row, title))
                            .font(runtime.theme.font(.subheadline, weight: .medium))
                            .foregroundColor(hasDrillLink ? drillLinkColor : runtime.theme.textPrimary)
                    }
                    if !subtitle.isEmpty {
                        Text(subtitle.map { "\($0.label): \(cellText(row, $0))" }.joined(separator: " · "))
                            .font(runtime.theme.font(.caption))
                            .foregroundColor(runtime.theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let trailing {
                    Text(cellText(row, trailing))
                        .font(runtime.theme.font(.subheadline, weight: .semibold))
                        .foregroundColor(runtime.theme.textPrimary)
                }
                if showsRowDisclosure {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(runtime.theme.textSecondary.opacity(0.5))
                } else if selectionMode != "none" {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.subheadline)
                        .foregroundColor(selected ? runtime.theme.primary : runtime.theme.textSecondary.opacity(0.4))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Cards projection (reuse the Record Cards presentation)

    /// A `cardViewRef` designs the cards distinctly from the grid columns — a
    /// schema-wide Card View (own field set + card chrome). Resolved from the
    /// runtime; a blank/absent ref falls back to the auto-synth from columns.
    private var cardView: CmsCardView? {
        guard let ref = props.string("cardViewRef"), !ref.isEmpty else { return nil }
        return runtime.cardViews[ref]
    }

    private func cardsProjection(columns: [Column]) -> some View {
        // Synthesize a recordCards block for the cards presentation — the
        // projection is presentation-only, so the shared machinery (selection
        // publishing, formats, theme) behaves identically.
        var props: [String: CmsJSON] = [
            "querySlug": .string(querySlug),
            "rowSelectionMode": .string(selectionMode),
            "cardVariant": .string("outlined"),
        ]

        if let cardView, let cardFields = cardView.columns, !cardFields.isEmpty {
            // Designed cards: the Card View owns the field set (its own
            // visibility/order/labels/format/image) and the card chrome.
            props["fields"] = .array(cardFields)
            // Spread the chrome (recordCards-compatible props: title,
            // imageColumn, imageShape, imageHeight, cardVariant, showImageInCard)
            // straight onto the synthesized card.
            if case .object(let chrome)? = cardView.card {
                for (key, value) in chrome { props[key] = value }
            }
        } else {
            // Auto: derive the cards from the grid's own columns.
            props["fields"] = .array(columns.filter { $0.visible }.map { col in
                var field: [String: CmsJSON] = [
                    "key": .string(col.key),
                    "valueFrom": .string(col.valueFrom),
                    "label": .string(col.label),
                    "format": col.format.map { .string($0) } ?? .null,
                ]
                if let image = col.image { field["image"] = .object(image) }
                return .object(field)
            })
        }

        let synthetic = CmsBlock(
            id: block.id, slug: block.slug, name: block.name,
            hidden: nil, visibleOn: nil, type: "recordCards",
            props: props, frame: nil, position: nil, children: nil, bindings: nil
        )
        return CmsRecordCardsBlockView(block: synthetic)
    }

    // MARK: - Grid projection (true two-axis, read-only v1)

    /// Auto group column width. Like AG Grid, grouping hides the grouped
    /// column and adds a leading group column; leaf cells under it stay
    /// blank (the indent).
    private static let autoGroupColumnWidth: CGFloat = 180

    private func gridProjection(rows: [[String: CmsJSON]], columns: [Column]) -> some View {
        let stripes = props.bool("enableRowStripes") ?? true
        let groupCol = columns.first { $0.rowGroup }
        let bodyColumns = (groupCol == nil ? columns : columns.filter { !$0.rowGroup }).filter { $0.visible }
        return ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                gridHeader(bodyColumns: bodyColumns, groupCol: groupCol)
                Divider()
                ScrollView(.vertical, showsIndicators: true) {
                    // One FLATTENED displayed-row list (AG Grid's own model)
                    // with globally unique stable ids. Nested per-group
                    // ForEach keyed by offset gave duplicate row identities
                    // across expanded groups, and the lazy stack painted
                    // leaf rows outside their group.
                    LazyVStack(spacing: 0) {
                        ForEach(gridRowItems(rows: rows, groupCol: groupCol, stripes: stripes)) { item in
                            switch item {
                            case .group(_, let value, let groupRows, let expanded):
                                gridGroupRow(value, rows: groupRows, bodyColumns: bodyColumns, expanded: expanded)
                            case .leaf(_, let row, let stripe, let grouped):
                                gridLeafRow(row, bodyColumns: bodyColumns, allColumns: columns, grouped: grouped, stripe: stripe)
                            }
                            Divider()
                        }
                    }
                    .background(GeometryReader { g in
                        Color.clear.preference(key: GridBodyHeightKey.self, value: g.size.height)
                    })
                }
                // Cap the scroll area at the rows' natural height: sparse
                // rows pull the total row up under the last row; overflowing
                // rows still leave it pinned on screen (the stack gives the
                // scroll only the space left over after the fixed total row).
                .frame(maxHeight: gridBodyHeight > 0 ? gridBodyHeight : nil, alignment: .top)
                .onPreferenceChange(GridBodyHeightKey.self) { new in
                    if abs(new - gridBodyHeight) > 0.5 { gridBodyHeight = new }
                }
                if showGrandTotal {
                    Divider()
                    gridTotalRow(bodyColumns: bodyColumns, grouped: groupCol != nil)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: effectiveScrollHeight)
        .frame(maxHeight: effectiveScrollHeight == nil ? .infinity : nil, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(runtime.theme.divider)
        )
    }

    // Authored header styling — twin of the web's `header` inspector group
    // (headerBgColor / headerTextColor / headerFontSize / headerFontWeight).
    private var headerFont: Font {
        runtime.theme.font(exactly: props.double("headerFontSize").map { CGFloat($0) } ?? 12,
                weight: rowWeight(props.string("headerFontWeight")) ?? .semibold)
    }
    private var headerTextColor: Color {
        runtime.theme.resolve(props.string("headerTextColor")) ?? runtime.theme.textSecondary
    }
    private var headerBackground: Color {
        runtime.theme.resolve(props.string("headerBgColor")) ?? runtime.theme.divider.opacity(0.15)
    }

    // Authored BODY-cell styling — twin of the web's `rows` inspector group
    // (fontSize / fontWeight / textColor / rowHeight / rowBgColor /
    // alternateRowColor). Unset props keep the renderer defaults, same as
    // the web falling back to the AG Grid theme.
    private var bodyFont: Font {
        runtime.theme.font(exactly: props.double("fontSize").map { CGFloat($0) } ?? 12,
                weight: rowWeight(props.string("fontWeight")) ?? .regular)
    }
    private var bodyTextColor: Color {
        runtime.theme.resolve(props.string("textColor")) ?? runtime.theme.textPrimary
    }
    private var bodyRowMinHeight: CGFloat? {
        props.double("rowHeight").map { CGFloat($0) }
    }
    private var rowBackground: Color? {
        runtime.theme.resolve(props.string("rowBgColor"))
    }
    private var alternateRowBackground: Color? {
        runtime.theme.resolve(props.string("alternateRowColor"))
    }

    /// Header — tap a column to sort (native header idiom).
    private func gridHeader(bodyColumns: [Column], groupCol: Column?) -> some View {
        HStack(spacing: 0) {
            if let groupCol {
                Text(groupCol.label)
                    .font(headerFont)
                    .lineLimit(1)
                    .foregroundColor(headerTextColor)
                    .frame(width: Self.autoGroupColumnWidth, alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
            }
            ForEach(bodyColumns) { column in
                Button {
                    guard sortEnabled else { return }
                    if sortKey == column.key { sortAscending.toggle() } else { sortKey = column.key; sortAscending = true }
                } label: {
                    HStack(spacing: 3) {
                        Text(column.label)
                            .font(headerFont)
                            .lineLimit(1)
                        if sortKey == column.key {
                            Image(systemName: sortAscending ? "arrow.up" : "arrow.down")
                                .font(.caption2)
                        }
                    }
                    .foregroundColor(headerTextColor)
                    .frame(width: columnWidth(column), alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .background(headerBackground)
    }

    /// One displayed row of the flattened grid body — a group summary or a
    /// leaf record. Ids are group-qualified so every item stays unique no
    /// matter how many groups are expanded.
    private enum GridRowItem: Identifiable {
        case group(id: String, value: String, rows: [[String: CmsJSON]], expanded: Bool)
        case leaf(id: String, row: [String: CmsJSON], stripe: Bool, grouped: Bool)
        var id: String {
            switch self {
            case .group(let id, _, _, _): return id
            case .leaf(let id, _, _, _): return id
            }
        }
    }

    /// Flatten (filtered+sorted) rows into the displayed-row list: group
    /// summaries in first-appearance order, each expanded group's leaves
    /// directly beneath it. Stripes restart per group.
    private func gridRowItems(rows: [[String: CmsJSON]], groupCol: Column?, stripes: Bool) -> [GridRowItem] {
        guard let groupCol else {
            return rows.enumerated().map { index, row in
                .leaf(id: "r|\(index)", row: row, stripe: stripes && index % 2 == 1, grouped: false)
            }
        }
        var items: [GridRowItem] = []
        for value in groupedKeys(rows, by: groupCol) {
            let groupRows = rows.filter { $0[groupCol.valueFrom]?.displayString == value }
            let expanded = expandedGroups.contains(value)
            items.append(.group(id: "g|\(value)", value: value, rows: groupRows, expanded: expanded))
            guard expanded else { continue }
            for (index, row) in groupRows.enumerated() {
                items.append(.leaf(id: "r|\(value)|\(index)", row: row,
                                   stripe: stripes && index % 2 == 1, grouped: true))
            }
        }
        return items
    }

    private func gridLeafRow(_ row: [String: CmsJSON], bodyColumns: [Column], allColumns: [Column], grouped: Bool, stripe: Bool) -> some View {
        let selected = isSelected(row)
        return HStack(spacing: 0) {
            if grouped {
                Color.clear
                    .frame(width: Self.autoGroupColumnWidth, height: 1)
                    .padding(.horizontal, 6)
            }
            ForEach(bodyColumns) { column in
                let text = cellText(row, column)
                if column.drillLink && !text.isEmpty {
                    // A drill cell is its own tap target: the Button consumes
                    // the tap so the row's selection gesture doesn't also fire,
                    // scoping the click-through to this cell (web parity).
                    Button { drill(row) } label: {
                        Text(text)
                            .font(bodyFont)
                            .underline()
                            .lineLimit(1)
                            .foregroundColor(drillLinkColor)
                            .frame(width: columnWidth(column), alignment: .leading)
                            .padding(.vertical, 7)
                            .padding(.horizontal, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(text)
                        .font(bodyFont)
                        .lineLimit(1)
                        .foregroundColor(bodyTextColor)
                        .frame(width: columnWidth(column), alignment: .leading)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 6)
                }
            }
        }
        .frame(minHeight: bodyRowMinHeight)
        .background(
            selected ? runtime.theme.primary.opacity(0.15)
                : stripe ? (alternateRowBackground ?? runtime.theme.divider.opacity(0.08))
                : (rowBackground ?? Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if hasDrillLink {
                toggle(row)
            } else {
                rowTapped(row, columns: allColumns)
            }
        }
    }

    // MARK: - Group/total row styling (authored — twin of the web's
    // groupRowStyle/grandTotalStyle getRowStyle lever). Native default:
    // bold group rows so summaries read heavier than their leaves; the
    // grand total inherits the group style, its own props override.

    private func rowWeight(_ raw: String?) -> Font.Weight? {
        switch raw {
        case "normal": return .regular
        case "medium": return .medium
        case "bold": return .bold
        default: return nil
        }
    }

    private var groupRowFont: Font {
        let size = props.double("groupRowFontSize").map { CGFloat($0) } ?? 12
        let weight = rowWeight(props.string("groupRowFontWeight")) ?? .bold
        return runtime.theme.font(exactly: size, weight: weight)
    }
    private var groupRowTextColor: Color {
        runtime.theme.resolve(props.string("groupRowTextColor")) ?? runtime.theme.textPrimary
    }
    private var groupRowBackground: Color {
        runtime.theme.resolve(props.string("groupRowBgColor")) ?? runtime.theme.divider.opacity(0.15)
    }

    private var grandTotalFont: Font {
        let size = props.double("grandTotalFontSize").map { CGFloat($0) }
            ?? props.double("groupRowFontSize").map { CGFloat($0) } ?? 12
        let weight = rowWeight(props.string("grandTotalFontWeight"))
            ?? rowWeight(props.string("groupRowFontWeight")) ?? .bold
        return runtime.theme.font(exactly: size, weight: weight)
    }
    private var grandTotalTextColor: Color {
        runtime.theme.resolve(props.string("grandTotalTextColor"))
            ?? runtime.theme.resolve(props.string("groupRowTextColor"))
            ?? runtime.theme.textPrimary
    }
    private var grandTotalBackground: Color {
        runtime.theme.resolve(props.string("grandTotalBgColor"))
            ?? runtime.theme.resolve(props.string("groupRowBgColor"))
            ?? runtime.theme.divider.opacity(0.15)
    }

    /// Column-aligned group summary row: chevron + value + count in the auto
    /// group column, the group's aggregates under their own columns — the
    /// aligned reading a table exists for. excludeFromTotals only affects
    /// the grand total; group rows keep every aggregate.
    private func gridGroupRow(_ value: String, rows: [[String: CmsJSON]], bodyColumns: [Column], expanded: Bool) -> some View {
        let totals = Self.computeTotals(rows: rows, columns: bodyColumns.filter { $0.aggFunc != nil }.map {
            AggColumn(key: $0.key, valueFrom: $0.valueFrom, fn: $0.aggFunc ?? "")
        })
        return Button {
            guard !groupsLocked else { return }
            withAnimation(.snappy) {
                if expanded { expandedGroups.remove(value) } else { expandedGroups.insert(value) }
            }
        } label: {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if !groupsLocked {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundColor(runtime.theme.textSecondary)
                    }
                    Text(value.isEmpty ? "—" : value)
                        .font(groupRowFont)
                        .foregroundColor(groupRowTextColor)
                        .lineLimit(1)
                    Text("\(rows.count)")
                        .font(runtime.theme.font(.caption2, weight: .medium))
                        .foregroundColor(runtime.theme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(runtime.theme.divider.opacity(0.25)))
                }
                .frame(width: Self.autoGroupColumnWidth, alignment: .leading)
                .padding(.vertical, 7)
                .padding(.horizontal, 6)
                ForEach(bodyColumns) { column in
                    Text(aggregateText(column, totals: totals))
                        .font(groupRowFont)
                        .foregroundColor(groupRowTextColor)
                        .lineLimit(1)
                        .frame(width: columnWidth(column), alignment: .leading)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 6)
                }
            }
            .background(groupRowBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Pinned bottom grand-total row — column-aligned, reading the published
    /// aggregate row (same source as the tile version) and respecting
    /// excludeFromTotals. Sits below the vertical scroll so it stays visible.
    @ViewBuilder
    private func gridTotalRow(bodyColumns: [Column], grouped: Bool) -> some View {
        if let totals = runtime.selections[outputSlug]?.first {
            HStack(spacing: 0) {
                if grouped {
                    Text("Total")
                        .font(grandTotalFont)
                        .foregroundColor(grandTotalTextColor)
                        .frame(width: Self.autoGroupColumnWidth, alignment: .leading)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 6)
                }
                ForEach(Array(bodyColumns.enumerated()), id: \.element.key) { index, column in
                    let value = column.excludeFromTotals ? "" : aggregateText(column, totals: totals)
                    // Without an auto group column the Total label rides the
                    // first column, unless that column carries an aggregate.
                    Text(!value.isEmpty ? value : (!grouped && index == 0 ? "Total" : ""))
                        .font(grandTotalFont)
                        .foregroundColor(grandTotalTextColor)
                        .lineLimit(1)
                        .frame(width: columnWidth(column), alignment: .leading)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 6)
                }
            }
            .background(grandTotalBackground)
        }
    }

    private func aggregateText(_ column: Column, totals: [String: CmsJSON]) -> String {
        guard let fn = column.aggFunc else { return "" }
        let raw = totals["\(column.key)_\(fn)"]?.displayString ?? ""
        if raw.isEmpty { return "" }
        let preFormatted = column.transform.map { CmsFormatValue.applyTransform(raw, transform: $0) } ?? raw
        return column.format.map { CmsFormatValue.apply(preFormatted, pattern: $0) } ?? preFormatted
    }

    private func columnWidth(_ column: Column) -> CGFloat {
        min(max(column.width ?? 120, 64), 320)
    }

    // MARK: - Grand total (from the published aggregate row)

    @ViewBuilder
    private func grandTotalRow(columns: [Column]) -> some View {
        if let totals = runtime.selections[outputSlug]?.first {
            // excludeFromTotals hides a column's aggregate in THIS row only —
            // still computed and published for group rows / KPI bindings.
            let aggCols = columns.filter { $0.aggFunc != nil && !$0.excludeFromTotals && $0.visible }
            if !aggCols.isEmpty {
                // No columns to align under — break summaries across rows
                // as wrapping label/value tiles.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .leading)],
                          alignment: .leading, spacing: 10) {
                    ForEach(aggCols) { column in
                        totalTile(column, totals: totals)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(runtime.theme.divider.opacity(0.15))
                )
            }
        }
    }

    private func totalTile(_ column: Column, totals: [String: CmsJSON]) -> some View {
        let value = totals["\(column.key)_\(column.aggFunc ?? "")"]?.displayString ?? ""
        return VStack(alignment: .leading, spacing: 1) {
            Text(column.label)
                .font(runtime.theme.font(.caption2))
                .foregroundColor(runtime.theme.textSecondary)
                .lineLimit(1)
            let preFormatted = column.transform.map { CmsFormatValue.applyTransform(value, transform: $0) } ?? value
            Text(column.format.map { CmsFormatValue.apply(preFormatted, pattern: $0) } ?? preFormatted)
                .font(runtime.theme.font(.subheadline, weight: .semibold))
        }
    }

    // MARK: - Cells / selection helpers

    private func cellText(_ row: [String: CmsJSON], _ column: Column) -> String {
        // hideDetailValue: the column's meaning lives at group/total level —
        // leaf rows render blank (aggregation still uses the value).
        if column.hideDetailValue { return "" }
        guard let value = row[column.valueFrom], value != .null else { return "" }
        let s = value.displayString
        let t = column.transform.map { CmsFormatValue.applyTransform(s, transform: $0) } ?? s
        if let format = column.format, !format.isEmpty {
            return CmsFormatValue.apply(t, pattern: format)
        }
        return t
    }

    private func isSelected(_ row: [String: CmsJSON]) -> Bool {
        (runtime.selections[querySlug] ?? []).contains(row)
    }

    private func toggle(_ row: [String: CmsJSON]) {
        guard selectionMode != "none" else { return }
        let current = runtime.selections[querySlug] ?? []
        let already = current.contains(row)
        if selectionMode == "single" {
            runtime.setSelectedRows(querySlug, rows: already ? [] : [row])
        } else {
            runtime.setSelectedRows(querySlug, rows: already ? current.filter { $0 != row } : current + [row])
        }
    }

    /// Optional target page to push/navigate to when a row is tapped.
    private var drillPageSlug: String? {
        props.string("drillPageSlug").flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Does any visible column drive a drill, or does the grid navigate to a detail page?
    /// Then a row/cell tap opens the detail, not multi-select.
    private var hasDrillLink: Bool { configuredColumns.contains { $0.drillLink } || drillPageSlug != nil }

    /// Authored link tint (the web `accentColor` fed to DrillLinkCellRenderer),
    /// falling back to the native accent.
    private var drillLinkColor: Color {
        runtime.theme.resolve(props.string("accentColor")) ?? runtime.theme.primary
    }

    /// Drill: publish this row as the query's selection — regardless of
    /// `rowSelectionMode` — so an authored modal/drawer watching `querySlug`
    /// opens. Twin of the web drillLink handler (setSelectedRows(querySlug,[row])).
    /// A row's tap: its record form (`openRowForm`), else a drill, else native
    /// inline editing (`enableCellEditing` + `editMutationSlug`), else a watching
    /// drawer/modal selection, else ordinary row selection.
    private func rowTapped(_ row: [String: CmsJSON], columns: [Column]) {
        if let spec = CmsRowFormSpec(block.props["openRowForm"]) {
            if let offline = CmsRecordFormRequest.offlineQueuedItem(from: row, runtime: runtime) {
                rowForm = offline
                return
            }
            guard spec.applies(to: row) else {
                if let message = spec.unavailableMessage(for: row) { runtime.showNotice(message) }
                return
            }
            rowForm = .opening(spec, row: row, runtime: runtime)
        } else if hasDrillLink {
            drill(row)
        } else if let editMutation {
            openRowEditor(row: row, columns: columns, isInsert: false, mutation: editMutation)
        } else if hasWatchingModal {
            runtime.setSelectedRows(querySlug, rows: [row])
        } else {
            toggle(row)
        }
    }

    private func openRowEditor(row: [String: CmsJSON], columns: [Column], isInsert: Bool, mutation: CmsMutationDef) {
        let specs = columns.map {
            CmsAgGridEditing.ColumnSpec(key: $0.key, valueFrom: $0.valueFrom, label: $0.label,
                                        visible: $0.visible, format: $0.format)
        }
        let table = tableDef
        let insertDefaults = props["insertDefaults"]
        let inputs = CmsAgGridEditing.formInputs(
            mutation: mutation, table: table, columns: specs, row: row,
            isInsert: isInsert, insertDefaults: insertDefaults
        )
        guard !inputs.isEmpty else { return }
        let initial = CmsAgGridEditing.initialValues(
            for: inputs, row: row, table: table, isInsert: isInsert, insertDefaults: insertDefaults
        )
        let title = CmsAgGridEditing.sheetTitle(
            mutation: mutation, table: table, columns: specs, row: row, isInsert: isInsert
        )
        let boundQuery = querySlug
        let deleteMut = isInsert ? nil : deleteMutation
        let rt = runtime
        rowForm = CmsRecordFormRequest(
            mutationSlug: mutation.slug,
            title: title,
            inputs: inputs,
            values: initial,
            deleteMutation: deleteMut,
            deleteLabel: deleteMut == nil ? nil : "Delete",
            editableValues: true,
            onSave: { submitted in
                let payload = CmsAgGridEditing.buildSaveParams(
                    mutation: mutation, inputs: inputs, submitted: submitted,
                    row: row, isInsert: isInsert, insertDefaults: insertDefaults
                )
                switch await rt.runMutation(mutation.slug, params: payload) {
                case .done(_, let message):
                    if !(mutation.invalidateQueries ?? []).contains(boundQuery) {
                        rt.invalidate(boundQuery)
                    }
                    if !message.isEmpty { rt.showNotice(message) }
                    return nil
                case .failed(let reason):
                    return reason
                }
            },
            onDelete: deleteMut.map { del in
                { _ in
                    let payload = CmsAgGridEditing.buildDeleteParams(mutation: del, row: row)
                    switch await rt.runMutation(del.slug, params: payload) {
                    case .done(_, let message):
                        if !(del.invalidateQueries ?? []).contains(boundQuery) {
                            rt.invalidate(boundQuery)
                        }
                        if !message.isEmpty { rt.showNotice(message) }
                        return nil
                    case .failed(let reason):
                        return reason
                    }
                }
            }
        )
    }

    private func drill(_ row: [String: CmsJSON]) {
        runtime.setSelectedRows(querySlug, rows: [row])
        if let slug = drillPageSlug {
            runtime.navigate(toPage: slug)
        }
    }

    // MARK: - Aggregation output (unchanged data role)

    private var stateFingerprint: String {
        guard case .ok(let result) = runtime.state(for: querySlug) else { return "-" }
        let first = result.rows.first.map { CmsRuntime.stableHash($0) } ?? ""
        let last = result.rows.last.map { CmsRuntime.stableHash($0) } ?? ""
        return "\(result.rows.count):\(first.hashValue):\(last.hashValue)"
    }

    struct AggColumn {
        var key: String
        var valueFrom: String
        var fn: String
    }

    private var aggColumns: [AggColumn] {
        guard case .array(let raw) = props["columns"] ?? .null else { return [] }
        return raw.compactMap { entry in
            guard let obj = entry.objectValue,
                  let key = obj.string("key"),
                  let fn = obj.string("aggFunc"), !fn.isEmpty else { return nil }
            return AggColumn(key: key, valueFrom: obj.string("valueFrom") ?? key, fn: fn)
        }
    }

    private func publishAggregates() {
        guard case .ok(let result) = runtime.state(for: querySlug) else { return }
        let columns = aggColumns
        guard !columns.isEmpty else { return }
        var totals = Self.computeTotals(rows: result.rows, columns: columns)
        totals["row_count"] = .number(Double(result.rows.count))

        if let current = runtime.selections[outputSlug]?.first, current == totals { return }
        runtime.setSelectedRows(outputSlug, rows: [totals])
    }

    /// The aggregation fold (twin of computeAggTotals) — shared by the
    /// published output row and per-group summary headers.
    static func computeTotals(rows: [[String: CmsJSON]], columns: [AggColumn]) -> [String: CmsJSON] {
        var totals: [String: CmsJSON] = [:]
        for column in columns {
            var vals: [Double] = []
            var raws: [String] = []
            for row in rows {
                guard let v = row[column.valueFrom], v != .null else { continue }
                let s = v.displayString
                if s.isEmpty { continue }
                raws.append(s)
                if let n = v.doubleValue ?? Double(s) { vals.append(n) }
            }
            let key = "\(column.key)_\(column.fn)"
            switch column.fn {
            case "sum":
                totals[key] = vals.isEmpty ? .null : .number(vals.reduce(0, +))
            case "avg":
                totals[key] = vals.isEmpty ? .null : .number(vals.reduce(0, +) / Double(vals.count))
            case "min":
                totals[key] = vals.min().map { .number($0) } ?? .null
            case "max":
                totals[key] = vals.max().map { .number($0) } ?? .null
            case "count":
                totals[key] = .number(Double(raws.count))
            case "distinctCount":
                totals[key] = .number(Double(Set(raws).count))
            case "first":
                totals[key] = raws.first.map { .string($0) } ?? .null
            case "last":
                totals[key] = raws.last.map { .string($0) } ?? .null
            case "mode":
                var counts: [String: Int] = [:]
                var best: String? = nil
                var bestN = 0
                for r in raws {
                    let n = (counts[r] ?? 0) + 1
                    counts[r] = n
                    if n > bestN { bestN = n; best = r }
                }
                totals[key] = best.map { .string($0) } ?? .null
            default:
                break
            }
        }
        return totals
    }
}

/// Reports the grid body's natural content height (see gridBodyHeight).
private struct GridBodyHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
