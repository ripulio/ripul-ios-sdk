import SwiftUI

/// Opt in by giving each card figure a breakdownColumn. Its query value
/// contains preformatted lines and optionally a second measure, a note,
/// a label override or a placeholder. The figure itself supplies the total.
struct CmsCardBreakdown: Equatable {
    struct Line: Equatable {
        let label: String
        let value: String
        let secondary: String?
    }
    let label: String
    let color: String?
    let caption: String?
    let value: String
    let secondary: String?
    let lines: [Line]
    let note: String?
    let placeholder: String?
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
        lines = (data["lines"]?.arrayValue ?? []).compactMap { entry -> Line? in
            guard let fields = entry.objectValue, let label = fields.string("label"), !label.isEmpty,
                  let value = fields.string("value"), !value.isEmpty else { return nil }
            return Line(label: label, value: value, secondary: fields.string("secondary"))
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

struct CmsCardBreakdowns: View {
    let values: [CmsCardBreakdown]
    let foreground: Color
    /// The site's font, and its colours for a figure whose row names one (`color.recordWorked`).
    var theme: CmsPortalTheme?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(values.indices, id: \.self) { index in
                Figure(item: values[index], foreground: foreground,
                       accent: theme?.resolve(values[index].color) ?? CmsCss.color(values[index].color),
                       theme: theme ?? CmsPortalTheme(config: nil))
            }
        }
    }

    private struct Figure: View {
        let item: CmsCardBreakdown
        let foreground: Color
        let accent: Color?
        let theme: CmsPortalTheme
        @Environment(\.dynamicTypeSize) private var typeSize
        @State private var open = false
        @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 14

        var body: some View {
            Group {
                if let placeholder = item.placeholder {
                    Text(placeholder)
                        .font(.caption)
                        .foregroundStyle(foreground.opacity(0.55))
                } else if item.canOpen {
                    Button { open = true } label: { content }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the breakdown")
                        // A pinned card may be near either edge as the chart folds.
                        // Let the system choose the side with room for the whole breakdown.
                        .popover(isPresented: $open) {
                            breakdown.presentationCompactAdaptation(.popover)
                        }
                        .onChange(of: item) { _, _ in open = false }
                } else {
                    content
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }

        private var content: some View {
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    if let accent { Circle().fill(accent).frame(width: 6, height: 6) }
                    Text(item.label)
                        .font(font(accent == nil ? .semibold : .regular))
                        .foregroundStyle(accent ?? foreground)
                        .cmsWholeWords(item.label)
                    if item.canOpen {
                        Image(systemName: "chevron.right").font(.system(size: size * 0.55))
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

        private var breakdown: some View {
            VStack(alignment: .leading, spacing: 10) {
                (Text(item.label).font(font(.semibold)).foregroundColor(accent ?? .primary)
                 + Text(item.caption.map { " · " + $0 } ?? "").foregroundColor(.secondary))
                    .accessibilityAddTraits(.isHeader)
                if item.lines.count > 6 || size > 22 {
                    ScrollView { rows }.frame(height: typeSize.isAccessibilitySize ? 340 : 230)
                } else {
                    rows
                }
            }
            .multilineTextAlignment(.leading)
            .font(font(.regular))
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(idealWidth: 358, maxWidth: 358)
        }

        private var rows: some View {
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 9) {
                ForEach(item.lines.indices, id: \.self) { index in
                    let line = item.lines[index]
                    row(line.label, line.value, line.secondary)
                        .contentShape(Rectangle())
                        .onTapGesture { open = false }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open = false }
                }
                if let note = item.note {
                    Text(note).foregroundStyle(.secondary).font(theme.font(.footnote))
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                row("Total", item.value, item.secondary, weight: .semibold)
            }
        }

        @ViewBuilder
        private func row(_ label: String, _ value: String, _ secondary: String?, weight: Font.Weight? = nil) -> some View {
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
                    Text(label).font(font(weight ?? .regular)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(value).font(font(weight ?? .medium))
                    if item.secondary != nil {
                        Text(secondary ?? "–").font(font(weight ?? .medium))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }

        /// The site's font at the size that follows the person's text size. Each weight is a face of its
        /// own in a custom family, so it is asked for here rather than laid over with `fontWeight`.
        private func font(_ weight: Font.Weight) -> Font { theme.font(exactly: size, weight: weight) }
    }
}
