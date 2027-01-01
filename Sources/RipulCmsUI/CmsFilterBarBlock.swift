import SwiftUI

/// Generic inline filter bar block (`type: "filterBar"`): optional search input,
/// horizontal status/category pill strip, and compact multi-facet filter menus.
/// Publishes its current values as a single selected row under `block.slug` via
/// `runtime.setSelectedRows`, so any query's `paramSources` automatically react.
struct CmsFilterBarBlockView: View {
    let block: CmsBlock
    @EnvironmentObject private var runtime: CmsRuntime

    @State private var values: [String: String] = [:]
    @State private var searchDraft: String = ""
    @State private var initialized = false
    @State private var lastResetToken: String?
    @State private var debounceTask: Task<Void, Never>?

    private var props: [String: CmsJSON] { runtime.resolvedProps(for: block) }
    private var slug: String { block.slug ?? block.id }

    private var searchConfig: (column: String, placeholder: String)? {
        guard let obj = props.object("search") else { return nil }
        let col = obj.string("column") ?? "q"
        let placeholder = obj.string("placeholder") ?? "Search…"
        return (col, placeholder)
    }

    private struct PillItem: Identifiable {
        let value: String
        let label: String
        let color: String?
        var id: String { value }
    }

    private struct PillsConfig {
        let column: String
        let style: String
        let staticItems: [PillItem]
        let optionsQuerySlug: String?
        let valueColumn: String
        let labelColumn: String
    }

    private var pillsConfig: PillsConfig? {
        guard let obj = props.object("pills"),
              let col = obj.string("column"), !col.isEmpty else { return nil }
        let items: [PillItem] = (obj["items"]?.arrayValue ?? []).compactMap { entry in
            guard let o = entry.objectValue,
                  let val = o.string("value"),
                  let label = o.string("label") else { return nil }
            return PillItem(value: val, label: label, color: o.string("color"))
        }
        let oq = obj.object("optionsQuery")
        let oqSlug = oq?.string("querySlug").flatMap { $0.isEmpty ? nil : $0 }
        guard !items.isEmpty || oqSlug != nil else { return nil }
        let style = obj.string("style") == "segmented" ? "segmented" : "pills"
        return PillsConfig(
            column: col,
            style: style,
            staticItems: items,
            optionsQuerySlug: oqSlug,
            valueColumn: oq?.string("valueColumn") ?? "value",
            labelColumn: oq?.string("labelColumn") ?? "label"
        )
    }

    private func pillItems(for pills: PillsConfig) -> [PillItem] {
        if let qSlug = pills.optionsQuerySlug, case .ok(let res) = runtime.state(for: qSlug), !res.rows.isEmpty {
            let dynamic: [PillItem] = res.rows.compactMap { row in
                guard let val = row[pills.valueColumn].map({ CmsCards.text($0) }), !val.isEmpty else { return nil }
                let lbl = row[pills.labelColumn].map({ CmsCards.text($0) })
                return PillItem(value: val, label: (lbl?.isEmpty == false ? lbl! : val), color: row["color"].map { CmsCards.text($0) })
            }
            if !dynamic.isEmpty { return dynamic }
        }
        return pills.staticItems
    }

    private var resetQueryConfig: (querySlug: String, column: String)? {
        guard let obj = props.object("resetQuery"),
              let qSlug = obj.string("querySlug"), !qSlug.isEmpty else { return nil }
        return (qSlug, obj.string("column").flatMap { $0.isEmpty ? nil : $0 } ?? "resetToken")
    }

    private var currentResetToken: String {
        guard let rc = resetQueryConfig,
              case .ok(let res) = runtime.state(for: rc.querySlug),
              let first = res.rows.first,
              let raw = first[rc.column] else { return "" }
        return CmsCards.text(raw)
    }

    private struct FacetConfig: Identifiable {
        let column: String
        let label: String
        let allLabel: String
        let icon: String?
        let hideWhenEmpty: Bool
        let multiSelect: Bool
        let staticOptions: [(value: String, label: String)]
        let optionsQuerySlug: String?
        let valueColumn: String
        let labelColumn: String?
        var id: String { column }
    }

    private var facets: [FacetConfig] {
        guard let arr = props["facets"]?.arrayValue else { return [] }
        return arr.compactMap { entry in
            guard let o = entry.objectValue,
                  let col = o.string("column"), !col.isEmpty else { return nil }
            let label = o.string("label") ?? col
            let allLabel = o.string("allLabel").flatMap { $0.isEmpty ? nil : $0 } ?? "All \(label)"
            let staticOpts: [(String, String)] = (o["options"]?.arrayValue ?? []).compactMap { opt in
                guard let optObj = opt.objectValue, let v = optObj.string("value") else { return nil }
                return (v, optObj.string("label") ?? v)
            }
            let oq = o.object("optionsQuery")
            return FacetConfig(
                column: col,
                label: label,
                allLabel: allLabel,
                icon: o.string("icon"),
                hideWhenEmpty: o.bool("hideWhenEmpty") == true,
                multiSelect: o.bool("multiSelect") == true,
                staticOptions: staticOpts,
                optionsQuerySlug: oq?.string("querySlug"),
                valueColumn: oq?.string("valueColumn") ?? "id",
                labelColumn: oq?.string("labelColumn")
            )
        }
    }

    private var hostAction: String? {
        props.string("hostAction").flatMap { $0.isEmpty ? nil : $0 }
    }

    private var testIdPrefix: String? {
        props.string("testId").flatMap { $0.isEmpty ? nil : $0 }
    }

    private var defaultsMap: [String: String] {
        guard let obj = props.object("defaults") else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj {
            let s = CmsCards.text(v)
            if !s.isEmpty { out[k] = s }
        }
        return out
    }

    private func facetOptions(for facet: FacetConfig) -> [(value: String, label: String)] {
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

    private var hasActiveFilters: Bool {
        let defs = defaultsMap
        for (k, v) in values where !v.isEmpty {
            if defs[k] != v { return true }
        }
        return false
    }

    var body: some View {
        Group {
            if props.string("layout") == "compactToolbar" {
                CmsFilterBarCompactToolbar(
                    block: block,
                    props: props,
                    slug: slug,
                    values: $values,
                    searchDraft: $searchDraft,
                    setValue: { col, val in setValue(col, val) },
                    scheduleSearch: { col, text, ms in scheduleSearchPublish(column: col, text: text, delayMs: ms) }
                )
            } else {
                defaultBody
            }
        }
        .onAppear {
            if let pillsQuery = pillsConfig?.optionsQuerySlug {
                runtime.ensureLoaded(pillsQuery)
            }
            if let rc = resetQueryConfig {
                runtime.ensureLoaded(rc.querySlug)
            }
            for facet in facets {
                if let qSlug = facet.optionsQuerySlug {
                    runtime.ensureLoaded(qSlug)
                }
            }
            if !initialized {
                initialized = true
                lastResetToken = currentResetToken
                var initial = defaultsMap
                if let seeded = runtime.selectedRow(slug) {
                    for (k, v) in seeded {
                        let text = CmsCards.text(v)
                        if !text.isEmpty { initial[k] = text }
                    }
                }
                values = initial
                if let search = searchConfig, let initialSearch = initial[search.column] {
                    searchDraft = initialSearch
                }
                publishSelection(notifyHost: false)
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
                resetFilters(notifyHost: false)
            }
        }
        .onDisappear {
            debounceTask?.cancel()
        }
    }

    @ViewBuilder
    private var defaultBody: some View {
        let hasSearch = searchConfig != nil
        let hasPills = pillsConfig != nil
        let visibleFacets = facets.filter { facet in
            !facet.hideWhenEmpty || !facetOptions(for: facet).isEmpty || !(values[facet.column] ?? "").isEmpty
        }
        let hasFacets = !visibleFacets.isEmpty
        let cardRadius = runtime.theme.cardCorner(20)
        let showBorder = runtime.themeSource != .host
        let isSegmented = pillsConfig?.style == "segmented"
        let standaloneSegmented = isSegmented && !hasSearch && !hasFacets
        let padX: CGFloat = isSegmented ? 16 : 20

        VStack(alignment: .leading, spacing: 0) {
            if let search = searchConfig {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(runtime.theme.textSecondary)
                    TextField(search.placeholder, text: $searchDraft)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onChange(of: searchDraft) { _, newValue in
                            scheduleSearchPublish(column: search.column, text: newValue)
                        }
                    if !searchDraft.isEmpty {
                        Button {
                            searchDraft = ""
                            setValue(search.column, nil)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(runtime.theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, isSegmented ? 0 : 11)
                .padding(.vertical, isSegmented ? 2 : 8)
                .background {
                    if !isSegmented {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(runtime.theme.surfaceMuted)
                    }
                }
                .padding(.horizontal, padX)
                .padding(.vertical, isSegmented ? 11 : 10)
            }

            if hasSearch && (hasPills || hasFacets) {
                Rectangle()
                    .fill(runtime.theme.divider)
                    .frame(height: 1 / RipulScreenMeasures.displayScale)
                    .padding(.horizontal, padX)
            }

            if let pills = pillsConfig {
                let resolvedItems = pillItems(for: pills)
                if pills.style == "segmented" {
                    Picker(pills.column, selection: Binding(
                        get: { values[pills.column] ?? "" },
                        set: { setValue(pills.column, $0) }
                    )) {
                        ForEach(resolvedItems) { item in
                            Text(item.label).tag(item.value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, standaloneSegmented ? 0 : padX)
                    .padding(.vertical, standaloneSegmented ? 0 : 10)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(resolvedItems) { item in
                                let current = values[pills.column] ?? ""
                                let active = current == item.value
                                Button {
                                    setValue(pills.column, active ? (defaultsMap[pills.column] ?? "") : item.value)
                                } label: {
                                    Text(item.label)
                                        .font(runtime.theme.font(size: 12, weight: active ? .semibold : .regular))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(
                                            active ? runtime.theme.primary.opacity(0.16) : runtime.theme.surfaceMuted,
                                            in: Capsule()
                                        )
                                        .foregroundStyle(active ? runtime.theme.primary : runtime.theme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, padX)
                    }
                    .padding(.vertical, 11)
                }
            }

            if hasPills && hasFacets {
                Rectangle()
                    .fill(runtime.theme.divider)
                    .frame(height: 1 / RipulScreenMeasures.displayScale)
                    .padding(.horizontal, padX)
            }

            if hasFacets {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(visibleFacets) { facet in
                            let opts = facetOptions(for: facet)
                            let current = values[facet.column] ?? ""
                            let selectedSet = Set(current.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
                            let activeLabels = opts.filter { selectedSet.contains($0.value) }.map(\.label)
                            let activeLabel: String? = {
                                if facet.multiSelect {
                                    if activeLabels.isEmpty { return nil }
                                    if activeLabels.count == 1 { return activeLabels[0] }
                                    return "\(activeLabels.count) \(facet.label)"
                                }
                                return opts.first(where: { $0.value == current })?.label
                            }()
                            let symbol = CmsNavIcon.symbol(for: facet.icon) ?? facet.icon.flatMap { $0.isEmpty ? nil : $0 }
                            Menu {
                                Button {
                                    setValue(facet.column, nil)
                                } label: {
                                    if current.isEmpty {
                                        Label(facet.allLabel, systemImage: "checkmark")
                                    } else {
                                        Text(facet.allLabel)
                                    }
                                }
                                if facet.multiSelect {
                                    ForEach(opts, id: \.value) { opt in
                                        Toggle(opt.label, isOn: Binding(
                                            get: { selectedSet.contains(opt.value) },
                                            set: { isOn in
                                                var next = selectedSet
                                                if isOn { next.insert(opt.value) } else { next.remove(opt.value) }
                                                let ordered = opts.map(\.value).filter { next.contains($0) }
                                                setValue(facet.column, ordered.count == opts.count ? nil : ordered.joined(separator: ","))
                                            }
                                        ))
                                        .modifier(CmsKeepMenuOpenModifier())
                                    }
                                } else {
                                    ForEach(opts, id: \.value) { opt in
                                        Button {
                                            setValue(facet.column, opt.value)
                                        } label: {
                                            if opt.value == current {
                                                Label(opt.label, systemImage: "checkmark")
                                            } else {
                                                Text(opt.label)
                                            }
                                        }
                                    }
                                }
                            } label: {
                                if isSegmented {
                                    HStack(spacing: 8) {
                                        if let symbol {
                                            Image(systemName: symbol)
                                                .font(.system(size: 16, weight: .regular))
                                                .ripulEvenIcon()
                                        }
                                        Text(activeLabel ?? ((facet.multiSelect || !facet.allLabel.hasPrefix("All ")) ? facet.allLabel : facet.label))
                                            .font(runtime.theme.font(size: 15, weight: activeLabel != nil ? .semibold : .regular))
                                            .lineLimit(1)
                                    }
                                    .padding(.vertical, 2)
                                    .foregroundStyle(runtime.theme.primary)
                                } else {
                                    HStack(spacing: 5) {
                                        if let symbol {
                                            Image(systemName: symbol)
                                                .font(.system(size: 11, weight: .medium))
                                                .ripulEvenIcon()
                                        }
                                        Text(activeLabel ?? ((facet.multiSelect || !facet.allLabel.hasPrefix("All ")) ? facet.allLabel : facet.label))
                                            .font(runtime.theme.font(size: 12, weight: activeLabel != nil ? .semibold : .regular))
                                            .lineLimit(1)
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 9, weight: .semibold))
                                            .opacity(0.7)
                                            .ripulEvenIcon()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        activeLabel != nil ? runtime.theme.primary.opacity(0.14) : runtime.theme.surfaceMuted,
                                        in: Capsule()
                                    )
                                    .foregroundStyle(activeLabel != nil ? runtime.theme.primary : runtime.theme.textSecondary)
                                }
                            }
                        }

                        if hasActiveFilters {
                            Button {
                                resetFilters()
                            } label: {
                                Label("Clear", systemImage: "xmark.circle.fill")
                                    .font(runtime.theme.font(.caption, weight: .semibold))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .foregroundStyle(runtime.theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, padX)
                }
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if !standaloneSegmented {
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(runtime.theme.paper)
            }
        }
        .overlay {
            if showBorder && !standaloneSegmented {
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(runtime.theme.divider, lineWidth: 0.5)
            }
        }
        .cmsInspectorID(testIdPrefix ?? "Cms.filterBar")
    }

    private func scheduleSearchPublish(column: String, text: String, delayMs: Int = 250) {
        debounceTask?.cancel()
        if delayMs <= 0 {
            setValue(column, text.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        debounceTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                setValue(column, text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    private func setValue(_ column: String, _ value: String?) {
        let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleaned.isEmpty {
            values.removeValue(forKey: column)
        } else {
            values[column] = cleaned
        }
        publishSelection(notifyHost: true)
    }

    private func resetFilters(notifyHost: Bool = true) {
        debounceTask?.cancel()
        values = defaultsMap
        searchDraft = searchConfig.flatMap { defaultsMap[$0.column] } ?? ""
        publishSelection(notifyHost: notifyHost)
    }

    private func publishSelection(notifyHost: Bool) {
        var row: [String: CmsJSON] = [:]
        for (k, v) in values where !v.isEmpty {
            row[k] = .string(v)
        }
        runtime.setSelectedRows(slug, rows: row.isEmpty ? [] : [row])
        if notifyHost, let hostAction {
            runtime.invokeHostAction(hostAction, params: row)
        }
    }
}

private struct CmsKeepMenuOpenModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.menuActionDismissBehavior(.disabled)
        #else
        content
        #endif
    }
}
