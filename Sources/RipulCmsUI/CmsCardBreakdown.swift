import SwiftUI

/// Opt in by giving each card figure a breakdownColumn. Its query value
/// contains preformatted lines and optionally a second measure, a note,
/// a label override or a placeholder. The figure itself supplies the total.
struct CmsCardBreakdown: Equatable {
    struct Line: Equatable {
        let label: String
        let value: String
        let secondary: String?
        /// Whose it is, where the figure has a marker for each (`breakdownMarkers`).
        var marker: CmsCalendarDecorations.DayMarker?
    }
    let label: String
    let color: String?
    let caption: String?
    let value: String
    let secondary: String?
    let lines: [Line]
    let note: String?
    let placeholder: String?
    /// What is behind a marker's picture.
    let markerGround: String?
    var hasMarkers: Bool { lines.contains { $0.marker != nil } }
    var canOpen: Bool { placeholder == nil && (!lines.isEmpty || note != nil) }

    init?(_ figure: CmsCardParts.Figure, row: [String: CmsJSON], value: String?, parameter: CmsJSON?) {
        guard let key = figure.breakdownColumn, let data = row.object(key) else { return nil }
        placeholder = data.string("placeholder").flatMap { $0.isEmpty ? nil : $0 }
        guard value != nil || placeholder != nil else { return nil }
        self.value = value ?? ""
        label = data.string("label") ?? figure.label
        color = data.string("color")
        secondary = data.string("secondary")
        note = data.string("note").flatMap { $0.isEmpty ? nil : $0 }
        let markers = CmsCalendarDecorations.titleMarkers(figure.breakdownMarkers, row: row)
        markerGround = markers?.0.imageBackground
        let marked = Dictionary((markers?.1.markers ?? []).map { ($0.key, $0) }) { first, _ in first }
        lines = (data["lines"]?.arrayValue ?? []).compactMap { entry -> Line? in
            guard let fields = entry.objectValue, let label = fields.string("label"), !label.isEmpty,
                  let value = fields.string("value"), !value.isEmpty else { return nil }
            return Line(label: label, value: value, secondary: fields.string("secondary"), marker: (fields["key"]?.displayString).flatMap { marked[$0] })
        }
        if let text = data.string("caption") {
            caption = text
        } else if let raw = parameter?.objectValue, raw.string("operator") == "between",
                  let start = raw.string("start").flatMap(CmsDatePredicate.date(fromIso:)) {
            var cal = Calendar(identifier: .gregorian)
            // A concrete week carries the first day chosen by its source calendar.
            cal.firstWeekday = cal.component(.weekday, from: start)
            caption = CmsReportPeriod(parameter: parameter, calendar: cal).title
        } else {
            caption = nil
        }
    }
}

extension CmsCardBreakdown {
    /// How tall its lines may be when there are more than half a screen takes, with a heading over them and a total under: nil where they all fit.
    static func room(for lines: Int, each line: CGFloat, screen: CGFloat) -> CGFloat? {
        let limit = screen / 2, rest = line * 2 + 42
        return line * CGFloat(lines) + rest > limit ? max(line * 2, limit - rest) : nil
    }
}

struct CmsCardBreakdowns: View {
    let values: [CmsCardBreakdown]
    let foreground: Color
    /// The site's font, and its colours for a figure whose row names one (`color.recordWorked`).
    var theme: CmsPortalTheme?
    /// Where the pictures of its lines come from.
    var runtime: CmsRuntime?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(values.indices, id: \.self) { index in
                Figure(item: values[index], foreground: foreground,
                       accent: theme?.resolve(values[index].color) ?? CmsCss.color(values[index].color),
                       theme: theme ?? CmsPortalTheme(config: nil), runtime: runtime)
            }
        }
    }

    private struct Figure: View {
        let item: CmsCardBreakdown
        let foreground: Color
        let accent: Color?
        let theme: CmsPortalTheme
        var runtime: CmsRuntime?
        @State private var open = false
        @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 14

        var body: some View {
            Group {
                if let placeholder = item.placeholder {
                    Text(placeholder)
                        .font(theme.font(.caption))
                        .foregroundStyle(foreground.opacity(0.55))
                } else if item.canOpen {
                    Button { open = true } label: { content }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the breakdown")
                        // A pinned card may be near either edge as the chart folds.
                        // Let the system choose the side with room for the whole breakdown.
                        .cmsPopover(isPresented: $open) { CmsBreakdownCard(item: item, accent: accent, theme: theme, runtime: runtime) { open = false } }
                        .onChange(of: item) { _, _ in open = false }
                } else {
                    content
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }

        private var content: some View {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    if let accent { Circle().fill(accent).frame(width: 6, height: 6) }
                    Text(item.label)
                        .font(font(accent == nil ? .semibold : .regular))
                        .foregroundStyle(accent ?? foreground)
                        .cmsWholeWords(item.label)
                    if item.canOpen {
                        Image(systemName: "chevron.right").font(.system(size: size * 0.5, weight: .medium))
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }
                Text(item.value).cmsWholeWords(item.value)
                if let secondary = item.secondary { Text(secondary).cmsWholeWords(secondary) }
            }
            .font(font(.semibold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }

        /// The site's font at the size that follows the person's text size. Each weight is a face of its
        /// own in a custom family, so it is asked for here rather than laid over with `fontWeight`.
        private func font(_ weight: Font.Weight) -> Font { theme.font(exactly: size, weight: weight) }
    }
}

/// What a figure is made of, as its pop-over shows it: a line for each part, and what they come to.
struct CmsBreakdownCard: View {
    let item: CmsCardBreakdown
    let accent: Color?
    let theme: CmsPortalTheme
    var runtime: CmsRuntime?
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.cmsViewportHeight) private var screen
    @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text(item.label).font(font(.semibold)).foregroundColor(accent ?? theme.textPrimary)
             + Text(item.caption.map { " · " + $0 } ?? "").foregroundColor(theme.textSecondary))
                .accessibilityAddTraits(.isHeader)
            if let room {
                // More than half a screen of them: the lines scroll, and what they come to stays in sight under them. Until 1 January 2027 a
                // month of seven jobs had its total under the fold, with nothing to say so.
                ScrollView { lines(rows: true, total: false) }.frame(height: room)
                Divider()
                lines(rows: false, total: true)
            } else {
                lines(rows: true, total: true)
            }
        }
        .multilineTextAlignment(.leading)
        .font(font(.regular))
        .foregroundStyle(theme.textPrimary)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(idealWidth: 358, maxWidth: 358)
    }

    private static let gap: CGFloat = 10, lineGap: CGFloat = 9
    /// A marker, and the room before the words beside it.
    private var markerSize: CGFloat { min(28, size * 20 / 14) }
    private var indent: CGFloat { item.hasMarkers && !typeSize.isAccessibilitySize ? markerSize + 8 : 0 }
    /// Rules between the columns, where there are so many lines that the eye needs them.
    private var isRuled: Bool { item.hasMarkers && item.lines.count > 2 && !typeSize.isAccessibilitySize && room == nil }
    private var ruleColour: Color { theme.textSecondary.opacity(0.45) }

    private var room: CGFloat? {
        let line = max(size * 1.4, item.hasMarkers ? markerSize : 0) * (typeSize.isAccessibilitySize ? 2 : 1) + Self.lineGap
        return CmsCardBreakdown.room(for: item.lines.count + (item.note == nil ? 0 : 1), each: line, screen: screen)
    }

    private func lines(rows: Bool, total: Bool) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: Self.gap, verticalSpacing: Self.lineGap) {
            if rows {
                ForEach(item.lines.indices, id: \.self) { index in
                    let line = item.lines[index]
                    row(line.label, line.value, line.secondary, marker: line.marker)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: close)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(.default, close)
                }
                if let note = item.note { noteRow(note) }
            }
            if rows && total { Rectangle().fill(ruleColour).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
            if total { row("Total", item.value, item.secondary, weight: .semibold) }
        }
        .overlayPreferenceValue(Columns.self) { figures in
            if isRuled {
                // scroll-ok: one over a popover's few lines, to place two rules by its columns
                GeometryReader { place in
                    ForEach(figures.keys.sorted(), id: \.self) { column in
                        // A column begins where the widest of its figures does. An empty row that measured it made the card a third taller than its words.
                        let start = (figures[column] ?? []).map { place[$0].minX }.min() ?? 0
                        Rectangle().fill(ruleColour).frame(width: 1).offset(x: start - Self.gap / 2)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        // A grid offered a height of its own squeezes what could have two lines onto one.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Where each figure is, by its column.
    private struct Columns: PreferenceKey {
        static var defaultValue: [Int: [Anchor<CGRect>]] { [:] }
        static func reduce(value: inout [Int: [Anchor<CGRect>]], nextValue: () -> [Int: [Anchor<CGRect>]]) { value.merge(nextValue(), uniquingKeysWith: +) }
    }

    /// Under the names, and clear of the figures where rules run between them.
    @ViewBuilder private func noteRow(_ note: String) -> some View {
        let words = Text(note).foregroundStyle(theme.textSecondary).font(theme.font(.footnote)).padding(.leading, indent).frame(maxWidth: .infinity, alignment: .leading)
        if isRuled { GridRow { words } } else { words }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String, _ secondary: String?, weight: Font.Weight? = nil, marker: CmsCalendarDecorations.DayMarker? = nil) -> some View {
        if typeSize.isAccessibilitySize {
            // Beside two figures a word would be broken in the middle: they go under it.
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(font(weight ?? .regular))
                HStack {
                    Text(value).font(font(weight ?? .medium))
                    Spacer(minLength: 8)
                    if item.secondary != nil { Text(secondary ?? "–").font(font(weight ?? .medium)) }
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            GridRow {
                Text(label).font(font(weight ?? .regular)).padding(.leading, indent).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) { if let marker { picture(marker) } }
                Text(value).font(font(item.hasMarkers ? .semibold : weight ?? .medium)).anchorPreference(key: Columns.self, value: .bounds) { [0: [$0]] }
                if item.secondary != nil {
                    Text(secondary ?? "–").font(font(item.hasMarkers ? .semibold : weight ?? .medium)).anchorPreference(key: Columns.self, value: .bounds) { [1: [$0]] }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func picture(_ marker: CmsCalendarDecorations.DayMarker) -> some View {
        CmsMarkerView(candidates: marker.images, color: theme.resolve(marker.color) ?? CmsCss.color(marker.color) ?? theme.primary, size: markerSize,
                      request: CmsCalendarDecorations.imageRequestSize(Double(markerSize)),
                      cache: marker.images.isEmpty ? nil : runtime.map { CmsMarkerImageCache.forPage($0) },
                      fallback: marker.icon.map { .icon($0) } ?? .disc, background: item.markerGround.flatMap { theme.resolve($0) }, paper: theme.paper,
                      rounded: true, letterFace: theme.bodyFace)
            .accessibilityHidden(true)
    }

    private func font(_ weight: Font.Weight) -> Font { theme.font(exactly: size, weight: weight) }
}
