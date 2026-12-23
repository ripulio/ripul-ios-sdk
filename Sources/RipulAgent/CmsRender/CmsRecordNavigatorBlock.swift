import SwiftUI

/// Native twin of `recordNavigator` (RecordNavigatorBlock.tsx).
///
/// Loads a multi-row query, auto-selects the first row when
/// `autoSelectFirst` is true (the default), and renders a stepper /
/// dropdown toolbar so the user can browse records. Every block on the
/// page that contains `@querySlug.column` tokens resolves them against
/// whichever row is currently selected — so WITHOUT this block, those
/// templates show as literal text.
///
/// Presentation mirrors the web:
///  - `stepper` — prev/next chevron buttons (+ first/last edges)
///  - `dropdown` — a native Menu picker
///  - `both` (default) — stepper controls flanking the picker
///
/// `dirtyGuard` is skipped (native forms are read-only for now).
struct CmsRecordNavigatorBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @ScaledMetric(relativeTo: .subheadline) private var defaultFontSize: CGFloat = 14

    // MARK: - Props

    private var querySlug: String { block.props.string("querySlug") ?? "" }
    private var labelProp: String { block.props.string("label") ?? "" }
    private var presentation: String { block.props.string("presentation") ?? "both" }
    private var keyColumn: String { block.props.string("keyColumn") ?? "" }
    private var labelColumn: String { block.props.string("labelColumn") ?? "" }
    private var autoSelectFirst: Bool { block.props.bool("autoSelectFirst") ?? true }
    private var wrap: Bool { block.props.bool("wrap") ?? false }
    private var showCount: Bool { block.props.bool("showCount") ?? true }
    private var showEdges: Bool { block.props.bool("showEdges") ?? true }
    private var emptyLabel: String { block.props.string("emptyLabel") ?? "No records." }
    private var hideWhenTrivial: Bool { block.props.bool("hideWhenTrivial") ?? false }

    // MARK: - Body

    var body: some View {
        content
            .onAppear { runtime.ensureLoaded(querySlug) }
            .onChange(of: resultFingerprint) { _ in seedSelectionIfNeeded() }
    }

    private var resultFingerprint: String {
        guard case .ok(let result) = runtime.state(for: querySlug) else { return "-" }
        return "\(result.rows.count)|\((runtime.selections[querySlug] ?? []).count)"
    }

    /// Seed the shared selection with the first row as soon as the query
    /// lands — mirrors the web's `autoSelectFirst: true` default. All
    /// `@querySlug.column` tokens on the page resolve immediately after.
    private func seedSelectionIfNeeded() {
        guard autoSelectFirst,
              (runtime.selections[querySlug] ?? []).isEmpty,
              case .ok(let result) = runtime.state(for: querySlug),
              let first = result.rows.first else { return }
        runtime.setSelectedRows(querySlug, rows: [first])
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch runtime.state(for: querySlug) {
        case .idle, .loading:
            if !hideWhenTrivial {
                Text("Loading…")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
        case .waiting:
            EmptyView()
        case .error:
            if !hideWhenTrivial {
                Label("Couldn't load records.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        case .ok(let result):
            let rows = result.rows
            if rows.isEmpty {
                if !hideWhenTrivial {
                    Text(emptyLabel)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
            } else if hideWhenTrivial && rows.count <= 1 {
                EmptyView()
            } else {
                toolbar(rows: rows)
            }
        }
    }

    // MARK: - Toolbar

    @ViewBuilder
    private func toolbar(rows: [[String: CmsJSON]]) -> some View {
        let total = rows.count
        let selection = runtime.selections[querySlug] ?? []
        let idx = currentIndex(rows: rows, selection: selection)
        let typo = block.props.object("typography")
        let navFont = Font.system(
            size: CmsTypography.size(typo) ?? defaultFontSize,
            weight: CmsTypography.weight(typo) ?? .regular
        )
        let showStepper = presentation == "stepper" || presentation == "both"
        let showDropdown = presentation == "dropdown" || presentation == "both"
        let lc = effectiveLabelColumn(rows: rows)

        let caption = Group {
            if !labelProp.isEmpty {
                Text(labelProp).font(navFont).foregroundColor(.secondary)
            }
        }
        let backward = Group {
            if showStepper {
                HStack(spacing: 4) {
                    if showEdges {
                        step("First record", "chevron.backward.to.line", disabled: !wrap && idx == 0) {
                            goTo(index: 0, rows: rows)
                        }
                    }
                    step("Previous record", "chevron.backward", disabled: !wrap && idx == 0) {
                        goTo(index: idx - 1, rows: rows)
                    }
                }
            }
        }
        let picker = Group {
            if showDropdown {
                menu(rows: rows, column: lc, index: max(0, idx))
                    .font(typo == nil ? .body : navFont)
            }
        }
        let count = Group {
            if showCount {
                Text(idx >= 0 ? "\(idx + 1) / \(total)" : "— / \(total)")
                    .font(navFont)
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                    .fixedSize()
            }
        }
        let forward = Group {
            if showStepper {
                HStack(spacing: 4) {
                    step("Next record", "chevron.forward", disabled: !wrap && idx == total - 1) {
                        goTo(index: idx + 1, rows: rows)
                    }
                    if showEdges {
                        step("Last record", "chevron.forward.to.line", disabled: !wrap && idx == total - 1) {
                            goTo(index: total - 1, rows: rows)
                        }
                    }
                }
            }
        }

        // Give the menu its ideal width before attempting to fit it between
        // controls. On narrow screens keep the direction buttons in pairs.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                caption
                backward
                picker
                count
                forward
            }
            .fixedSize()

            VStack(alignment: .leading, spacing: 4) {
                caption
                picker
                if showStepper || showCount {
                    CmsFlowLayout(spacing: 4, lineSpacing: 4) {
                        backward
                        count
                        forward
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // A frame outside a menu-style Picker leaves the actual button at its
    // intrinsic height. Size the native menu's label, keeping picker selection.
    private func menu(rows: [[String: CmsJSON]], column: String, index: Int) -> some View {
        let label = labelProp.isEmpty ? "Choose record" : labelProp
        func title(_ i: Int) -> String {
            let value = column.isEmpty ? "" : (rows[i][column]?.displayString ?? "")
            return value.isEmpty ? "Record \(i + 1)" : value
        }
        return RipulMenu {
            RipulMenuPicker(label, selection: Binding(
                get: { index },
                set: { goTo(index: $0, rows: rows) }
            )) {
                ForEach(rows.indices, id: \.self) { i in
                    Text(title(i)).tag(i)
                }
            }
            .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(title(index))
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(title(index)))
    }

    private func step(_ label: LocalizedStringKey, _ symbol: String, disabled: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(label))
        .disabled(disabled)
    }

    // MARK: - Navigation

    private func goTo(index: Int, rows: [[String: CmsJSON]]) {
        guard !rows.isEmpty else { return }
        let total = rows.count
        let i: Int
        if wrap {
            i = ((index % total) + total) % total
        } else {
            i = max(0, min(index, total - 1))
        }
        runtime.setSelectedRows(querySlug, rows: [rows[i]])
    }

    /// Match the current selection back to its row index using the key
    /// column for stable cross-refetch identity, falling back to equality.
    private func currentIndex(rows: [[String: CmsJSON]], selection: [[String: CmsJSON]]) -> Int {
        guard let selected = selection.first else { return -1 }
        let kc = effectiveKeyColumn(rows: rows)
        if !kc.isEmpty, let keyVal = selected[kc] {
            return rows.firstIndex { $0[kc] == keyVal } ?? -1
        }
        return rows.firstIndex { $0 == selected } ?? -1
    }

    /// Infer key column: authored `keyColumn` prop → column named "id" →
    /// first column whose name ends in "_id". Mirrors the web's primary-key
    /// inference via `inferTableForQuery`.
    private func effectiveKeyColumn(rows: [[String: CmsJSON]]) -> String {
        if !keyColumn.isEmpty { return keyColumn }
        guard let first = rows.first else { return "" }
        if first["id"] != nil { return "id" }
        return first.keys.sorted().first { $0.hasSuffix("_id") } ?? ""
    }

    /// Infer label column: authored `labelColumn` prop → first non-key
    /// string column — mirrors the web's `inferLabelColumn`.
    private func effectiveLabelColumn(rows: [[String: CmsJSON]]) -> String {
        if !labelColumn.isEmpty { return labelColumn }
        guard let first = rows.first else { return "" }
        let kc = effectiveKeyColumn(rows: rows)
        return first.keys.sorted().first { key in
            key != kc && (first[key]?.stringValue != nil)
        } ?? ""
    }
}
