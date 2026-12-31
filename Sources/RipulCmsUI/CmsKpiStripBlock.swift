import RipulCmsCore
import SwiftUI

/// Native twin of the web `kpiStrip` block (KpiStripBlock.tsx). A row or
/// column of KPI tiles: uppercase label, bold value (format pattern applied
/// after `@slug.column` token resolution), optional subtitle, dividers. A
/// figure can have its change beside it and a goal under it (CmsKpiFigures).
/// With a `querySlug`, `{column}` in any of a figure's words is read from that
/// query's row: the one picked on the page, else the first.
///
/// Typography is the web's, literally: `responsiveText`'s container-query
/// clamps are computed from each tile's measured width (label
/// clamp(9, 8 + 1%w, 11), value clamp(16, 8.8 + 5%w, 32), subtitle
/// clamp(10, 8 + 1.2%w, 12) — px ≡ pt), authored TypographyValue
/// size/weight overrides them, and sizes are FIXED (authored content does
/// not track Dynamic Type). Row + wrap uses an adaptive grid.
/// Pure template-resolution helpers for KPI strips: detect unresolved
/// `@slug.column` or `{column}` placeholders so tiles show a clean skeleton
/// while data loads instead of flashing raw formula strings.
enum CmsKpiTemplate {
    /// True when `text` still contains an unresolved `@slug.column` token
    /// (ignoring email addresses like `user@example.com` where `@` follows an
    /// identifier character).
    static func hasUnresolvedAtToken(_ text: String) -> Bool {
        guard text.contains("@") else { return false }
        guard let regex = try? NSRegularExpression(
            pattern: #"(?:^|[^a-zA-Z0-9_\\])@[a-zA-Z_][a-zA-Z0-9_]*\.[a-zA-Z_][a-zA-Z0-9_]*"#
        ) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    /// True when the raw KPI expression references a dynamic token (`@slug.col`
    /// or `{col}` with a `querySlug`).
    static func isDynamic(raw: String, source: String?) -> Bool {
        if hasUnresolvedAtToken(raw) { return true }
        if source != nil, !CmsListRowLayout.slots(raw).isEmpty { return true }
        return false
    }

    /// True when the KPI value is still waiting for its backing query or
    /// aggregate source to load and should render a skeleton placeholder.
    static func isWaiting(raw: String, resolved: String, source: String?, queryLoading: Bool) -> Bool {
        if hasUnresolvedAtToken(resolved) { return true }
        if source != nil, !CmsListRowLayout.slots(raw).isEmpty, queryLoading { return true }
        return false
    }

    /// Representative placeholder text matching the tile's format so the
    /// `.redacted(reason: .placeholder)` skeleton holds a steady width & height.
    static func skeletonSample(format: String?) -> String {
        guard let format, !format.isEmpty else { return "120" }
        if format.contains("£") { return "£1,200" }
        if format.contains("$") { return "$1,200" }
        if format.contains("€") { return "€1,200" }
        if format.contains("%") { return "45%" }
        if format.contains(",") { return "1,200" }
        return "120"
    }
}

struct CmsKpiStripBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    fileprivate struct KpiItem {
        var label: String
        var value: String
        var subtitle: String
        var change: CmsKpiFigures.Change?
        var goal: CmsKpiFigures.Goal?
        var goalLabel = ""
        var valueLoading = false
        var subtitleLoading = false
    }

    private var isRow: Bool { (block.props.string("direction") ?? "row") == "row" }
    private var wraps: Bool { (block.props.string("wrap") ?? "wrap") == "wrap" }
    private var showDivider: Bool { (block.props.string("divider") ?? "line") == "line" }
    private var shrinkToFit: Bool { block.props.bool("responsiveText") ?? true }
    /// MUI spacing units (×8 px), default 2.
    private var gap: CGFloat { CGFloat(block.props.double("gap") ?? 2) * 8 }

    private var alignment: HorizontalAlignment {
        switch block.props.string("align") ?? "left" {
        case "center": return .center
        case "right": return .trailing
        default: return .leading
        }
    }

    /// Items with direct bindings applied (dot-path `items.N.value` entries —
    /// how KPI values bind to grid aggregate outputs), then inline tokens
    /// resolved and format patterns applied — the twin of the web's upstream
    /// resolveBlockProps + `applyFormatPattern` in render.
    private var items: [KpiItem] {
        let props = runtime.resolvedProps(for: block)
        guard case .array(let raw) = props["items"] ?? .null else { return [] }
        let source = self.source
        let row = source.flatMap { runtime.recordRow(for: $0) }
        let queryLoading: Bool = {
            guard let source else { return false }
            switch runtime.state(for: source) {
            case .idle, .loading: return true
            case .ok, .error, .waiting: return false
            }
        }()
        return raw.compactMap { entry in
            guard let obj = entry.objectValue else { return nil }
            let rawText: (String) -> String = { key in
                guard let v = obj[key], v != .null else { return "" }
                return v.displayString
            }
            // A dot-path binding replaces the whole prop value — often with a
            // NUMBER (grid aggregate), so read via displayString, never the
            // string-only accessor. (Closure, not a nested func — a func
            // would drop the enclosing MainActor isolation.)
            let resolve: (String) -> String = { written in
                guard !written.isEmpty else { return "" }
                return source != nil && written.contains("{") ? Self.fillWords(written, row: row) : runtime.resolveTemplate(written)
            }
            let format = obj.string("format").flatMap { $0.isEmpty ? nil : $0 }
            let shown: (String) -> String = { val in format.map { CmsFormatValue.apply(val, pattern: $0) } ?? val }

            let rawLabel = rawText("label"), resolvedLabel = resolve(rawLabel)
            let rawValue = rawText("value"), resolvedValue = resolve(rawValue)
            let rawSubtitle = rawText("subtitle"), resolvedSubtitle = resolve(rawSubtitle)
            let rawChange = rawText("change"), resolvedChange = resolve(rawChange)
            let rawPrevious = rawText("previous"), resolvedPrevious = resolve(rawPrevious)
            let rawGoal = rawText("goal"), resolvedGoal = resolve(rawGoal)
            let rawGoalLabel = rawText("goalLabel"), resolvedGoalLabel = resolve(rawGoalLabel)

            let valueWaiting = CmsKpiTemplate.isWaiting(
                raw: rawValue, resolved: resolvedValue, source: source, queryLoading: queryLoading
            )
            let subtitleWaiting = CmsKpiTemplate.isWaiting(
                raw: rawSubtitle, resolved: resolvedSubtitle, source: source, queryLoading: queryLoading
            )
            let valueIsDynamic = CmsKpiTemplate.isDynamic(raw: rawValue, source: source)
            let displayValue: String
            if valueWaiting {
                displayValue = CmsKpiTemplate.skeletonSample(format: format)
            } else if valueIsDynamic && resolvedValue.isEmpty {
                // Resolved to null/empty (e.g. 0-row table aggregate or missing field).
                displayValue = "—"
            } else {
                displayValue = shown(resolvedValue)
            }
            let displaySubtitle = subtitleWaiting ? "Loading" : resolvedSubtitle
            let safeChange = (valueWaiting || CmsKpiTemplate.hasUnresolvedAtToken(resolvedChange) || CmsKpiTemplate.hasUnresolvedAtToken(resolvedPrevious))
                ? nil
                : CmsKpiFigures.change(value: resolvedValue, written: resolvedChange, previous: resolvedPrevious, rising: obj.string("rising"))
            let safeGoal = (valueWaiting || CmsKpiTemplate.hasUnresolvedAtToken(resolvedGoal))
                ? nil
                : CmsKpiFigures.goal(value: resolvedValue, goal: resolvedGoal)
            let safeLabel = CmsKpiTemplate.hasUnresolvedAtToken(resolvedLabel) ? "" : resolvedLabel

            return KpiItem(
                label: safeLabel,
                value: displayValue,
                subtitle: displaySubtitle,
                change: safeChange,
                goal: safeGoal,
                goalLabel: resolvedGoalLabel.isEmpty ? "Goal \(shown(resolvedGoal))" : resolvedGoalLabel,
                valueLoading: valueWaiting,
                subtitleLoading: subtitleWaiting
            )
        }
    }

    /// The query the figures come from.
    private var source: String? { block.props.string("querySlug").flatMap { $0.isEmpty ? nil : $0 } }

    /// `{takings}` is the column as it is, for the figure's own format to work on; words with slots in them are filled as a
    /// list row's line is, each slot with its own `|format`.
    static func fillWords(_ written: String, row: [String: CmsJSON]?) -> String {
        guard let row else { return "" }
        let slots = CmsListRowLayout.slots(written)
        if slots.count == 1, written == "{\(slots[0])}", !slots[0].contains("|") {
            return row[slots[0]].flatMap { $0 == .null ? nil : $0.displayString } ?? ""
        }
        return CmsListRowLayout.fill(written, row: row) { slot in
            let parts = slot.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { return CmsColumnPresentation(key: slot, json: nil) }
            return CmsColumnPresentation(key: parts[0], json: ["key": .string(parts[0]), "format": .string(parts[1])])
        } ?? ""
    }

    private var appearance: String { block.props.string("appearance") ?? "strip" }

    /// Tiles and band: the fill (default the brand gradient) and whether text
    /// goes light on it — brand tokens and gradients always, a solid colour by
    /// its contrast (KpiStripBlock `onBrand`).
    private var fill: (style: AnyShapeStyle, light: Bool) {
        let token = block.props.string("tileBackground").flatMap { $0.isEmpty ? nil : $0 } ?? "color.gradient"
        let style = runtime.fill(token) ?? AnyShapeStyle(runtime.theme.gradient)
        if ["color.gradient", "color.primary", "color.accent"].contains(token) || token.contains("gradient(") {
            return (style, true)
        }
        if let solid = runtime.color(token) { return (style, !CmsCss.isLight(solid)) }
        return (style, true)
    }

    var body: some View {
        Group {
            if appearance == "band" || appearance == "tiles" { filled } else { strip }
        }
        .onAppear { if let source { runtime.ensureLoaded(source) } }
    }

    /// `band`: one filled panel, figures centred in equal cells, light rules
    /// between them. `tiles`: each figure on its own filled card. Phones keep
    /// up to three side by side, compact, as the web does.
    private var filled: some View {
        let items = self.items
        let fill = self.fill
        let fg = fill.light ? runtime.theme.primaryContrast : runtime.theme.textPrimary
        let muted = fill.light ? runtime.theme.primaryContrast.opacity(0.75) : runtime.theme.textSecondary
        let rule = fill.light ? runtime.theme.primaryContrast.opacity(0.28) : runtime.theme.divider
        let radius = max(runtime.theme.inputRadius, 10)
        let cell = { (item: KpiItem) in
            KpiTileView(
                item: item, alignment: .center, frameAlignment: .center, responsive: shrinkToFit,
                labelTypography: block.props.object("labelTypography"),
                valueTypography: block.props.object("valueTypography"),
                subtitleTypography: block.props.object("subtitleTypography"),
                labelColor: typographyColor("labelTypography") ?? muted,
                valueColor: typographyColor("valueTypography") ?? fg,
                subtitleColor: typographyColor("subtitleTypography") ?? muted,
                theme: runtime.theme,
                heavy: true,
                onFill: fill.light
            )
        }
        return Group {
            if appearance == "band" {
                // Figures with a goal are taller: then the labels line up, not the middles.
                HStack(alignment: items.contains { $0.goal != nil } ? .top : .center, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Rectangle().fill(rule).frame(width: 1) }
                        cell(item).padding(.horizontal, 8).padding(.vertical, 2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
                .padding(.horizontal, 4)
                .background(fill.style, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .cmsInspectorID("Cms.kpiStrip.band")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(max(items.count, 1), 3)), spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        cell(item)
                            .padding(12)
                            // As tall as the tallest beside it: one with a goal is taller.
                            .frame(maxHeight: .infinity, alignment: .top)
                            .background(fill.style, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    }
                }
            }
        }
    }

    private var strip: some View {
        let items = self.items
        return Group {
            if !isRow {
                VStack(alignment: alignment, spacing: gap) {
                    tiles(items, verticalDividers: false)
                }
            } else if wraps {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: gap, alignment: .top)], spacing: gap) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        tile(item)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: gap) {
                    tiles(items, verticalDividers: true)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func tiles(_ items: [KpiItem], verticalDividers: Bool) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if showDivider && index > 0 {
                if verticalDividers {
                    Divider().frame(maxHeight: 60)
                } else {
                    Divider()
                }
            }
            tile(item)
        }
    }

    private func tile(_ item: KpiItem) -> some View {
        KpiTileView(
            item: item,
            alignment: alignment,
            frameAlignment: frameAlignment,
            responsive: shrinkToFit,
            labelTypography: block.props.object("labelTypography"),
            valueTypography: block.props.object("valueTypography"),
            subtitleTypography: block.props.object("subtitleTypography"),
            labelColor: typographyColor("labelTypography"),
            valueColor: typographyColor("valueTypography"),
            subtitleColor: typographyColor("subtitleTypography"),
            theme: runtime.theme
        )
    }

    private var frameAlignment: Alignment {
        switch block.props.string("align") ?? "left" {
        case "center": return .center
        case "right": return .trailing
        default: return .leading
        }
    }

    private func typographyColor(_ key: String) -> Color? {
        runtime.color(block.props.object(key)?.string("color"))
    }
}

/// One KPI tile. Measures its own width so the web's container-query
/// clamps resolve against the SAME box they do in CSS (each cell is its
/// own container). Web cells stretch to the strip/grid column in every
/// direction mode, so the tile always fills — that also keeps the
/// measurement independent of the font size (no feedback loop).
private struct KpiTileView: View {
    let item: CmsKpiStripBlockView.KpiItem
    let alignment: HorizontalAlignment
    let frameAlignment: Alignment
    let responsive: Bool
    let labelTypography: [String: CmsJSON]?
    let valueTypography: [String: CmsJSON]?
    let subtitleTypography: [String: CmsJSON]?
    let labelColor: Color?
    let valueColor: Color?
    let subtitleColor: Color?
    let theme: CmsPortalTheme
    /// Tiles and band: the web's heavier value (800) and tighter label.
    var heavy = false
    /// On a dark fill: the change has the page's ground and the goal's bar is the words' colour.
    var onFill = false

    @State private var width: CGFloat = 0

    /// clamp(floor, base + coeff·width, cap) — cqi twin (1cqi = 1% width).
    private func fluid(_ floor: CGFloat, _ base: CGFloat, _ coeff: CGFloat, _ cap: CGFloat) -> CGFloat {
        guard width > 0 else { return floor }
        return min(max(base + coeff * width, floor), cap)
    }

    // Authored size wins; else the fluid clamp; responsiveText off = the
    // web's static defaults (label 11, value h4 = 34, subtitle 12).
    private var labelFont: Font {
        theme.font(exactly: CmsTypography.size(labelTypography) ?? (heavy ? 9.5 : (responsive ? fluid(9, 8, 0.01, 11) : 11)),
                weight: CmsTypography.weight(labelTypography) ?? (heavy ? .bold : .semibold))
    }
    private var valueFont: Font {
        theme.font(exactly: CmsTypography.size(valueTypography)
                    ?? (heavy ? (responsive ? fluid(18, 4, 0.17, 26) : 22) : (responsive ? fluid(16, 8.8, 0.05, 32) : 34)),
                weight: CmsTypography.weight(valueTypography) ?? (heavy ? .heavy : .bold))
    }
    private var subtitleFont: Font {
        theme.font(exactly: CmsTypography.size(subtitleTypography) ?? (responsive ? fluid(10, 8, 0.012, 12) : 12),
                weight: CmsTypography.weight(subtitleTypography) ?? .regular)
    }

    var body: some View {
        VStack(alignment: alignment, spacing: 4) {
            if !item.label.isEmpty {
                Text(item.label.uppercased())
                    .font(labelFont)
                    .kerning(heavy ? 0.6 : 0.5)
                    .multilineTextAlignment(heavy ? .center : .leading)
                    .foregroundColor(labelColor ?? .secondary)
            }
            CmsKpiFigure(change: item.change, theme: theme, alignment: alignment, onFill: onFill) {
                Text(item.value)
                    .font(valueFont)
                    .lineLimit(responsive ? 1 : nil)
                    .minimumScaleFactor(responsive ? 0.5 : 1)
                    .foregroundColor(valueColor ?? .primary)
                    .redacted(reason: item.valueLoading ? .placeholder : [])
            }
            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(subtitleFont)
                    .foregroundColor(subtitleColor ?? .secondary)
                    .redacted(reason: item.subtitleLoading ? .placeholder : [])
            }
            if let goal = item.goal {
                CmsKpiGoalBar(goal: goal, name: item.label, label: item.goalLabel,
                              bar: onFill ? valueColor ?? .white : theme.primary,
                              track: onFill ? (valueColor ?? .white).opacity(0.28) : theme.textPrimary.opacity(0.1),
                              words: subtitleColor ?? theme.textSecondary, font: theme.font(exactly: 11, weight: .regular))
            }
        }
        // Its own height, whatever it is offered: a stack shares out a height by the line, and the number, the one that can
        // shrink, gave way to a label on two lines.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .background(GeometryReader { g in
            Color.clear.preference(key: KpiTileWidthKey.self, value: g.size.width)
        })
        .onPreferenceChange(KpiTileWidthKey.self) { new in
            if abs(new - width) > 0.5 { width = new }
        }
        .cmsInspectorID("Cms.kpiStrip.tile")
    }
}

private struct KpiTileWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
