import RipulCmsCore
import SwiftUI

/// Pure, runtime-free KPI view for standalone chat blocks (`strip`, `tiles`, `band`, `slim`).
package struct CmsStandaloneKpiView: View {
    package let items: [CmsChatKpiItem]
    package var appearance: CmsChatKpiStripBlock.Appearance = .tiles
    package var title: String? = nil
    package var direction: String = "row"
    package var divider: String = "line"
    package var compact: Bool = false
    package var theme: CmsPortalTheme = CmsPortalTheme(config: nil)

    private var isRow: Bool { direction != "column" }

    package var body: some View {
        switch appearance {
        case .slim:
            slimView
        case .band:
            bandView
        case .tiles:
            tilesView
        case .strip:
            stripView
        }
    }

    private var slimView: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 6) {
            if let title, !title.isEmpty {
                Text(title.uppercased())
                    .font(theme.font(exactly: 11, weight: .bold))
                    .foregroundStyle(theme.textSecondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let shown = item.formattedValue
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(shown)
                        .font(theme.font(exactly: 15, weight: .heavy))
                        .foregroundStyle(theme.primary)
                    Text([item.label, item.subtitle].compactMap { $0 }.joined(separator: " "))
                        .font(theme.font(exactly: 12.5, weight: .regular))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    if let change = item.changeShown { CmsKpiChangePill(change: change, theme: theme, onFill: true) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.tint, in: RoundedRectangle(cornerRadius: max(theme.inputRadius, 10), style: .continuous))
    }

    private var bandView: some View {
        let fg = theme.primaryContrast
        let muted = fg.opacity(0.78)
        let rule = fg.opacity(0.28)
        let radius = max(theme.inputRadius, 10)
        return VStack(spacing: compact ? 6 : 10) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(theme.font(exactly: 11, weight: .bold))
                    .foregroundStyle(theme.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
                    .background(theme.paper, in: Capsule())
            }
            if isRow {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        if idx > 0 { Rectangle().fill(rule).frame(width: 1) }
                        tileCell(item, fg: fg, muted: muted, align: .center, heavy: true)
                            .padding(.horizontal, 8)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        if idx > 0 { Rectangle().fill(rule).frame(height: 1) }
                        tileCell(item, fg: fg, muted: muted, align: .center, heavy: true)
                    }
                }
            }
        }
        .padding(.vertical, compact ? 8 : 12)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(theme.gradient, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private var tilesView: some View {
        let fg = theme.primaryContrast
        let muted = fg.opacity(0.78)
        let radius = max(theme.inputRadius, 10)
        let colCount = isRow ? min(max(items.count, 1), 3) : 1
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: colCount)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                tileCell(item, fg: fg, muted: muted, align: .center, heavy: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.gradient, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        }
    }

    private var stripView: some View {
        Group {
            if isRow {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        if divider == "line" && idx > 0 {
                            Divider().frame(maxHeight: 54)
                        }
                        tileCell(item, fg: theme.textPrimary, muted: theme.textSecondary, align: .leading, heavy: false)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        if divider == "line" && idx > 0 {
                            Divider()
                        }
                        tileCell(item, fg: theme.textPrimary, muted: theme.textSecondary, align: .leading, heavy: false)
                    }
                }
            }
        }
        .padding(8)
    }

    private func tileCell(_ item: CmsChatKpiItem, fg: Color, muted: Color, align: HorizontalAlignment, heavy: Bool) -> some View {
        VStack(alignment: align, spacing: 3) {
            Text(item.label.uppercased())
                .font(theme.font(exactly: heavy ? 9.5 : 10.5, weight: heavy ? .bold : .semibold))
                .kerning(0.6)
                .foregroundStyle(muted)
                .multilineTextAlignment(align == .center ? .center : .leading)
                .lineLimit(2)
            CmsKpiFigure(change: item.changeShown, theme: theme, alignment: align, onFill: heavy) {
                Text(item.formattedValue)
                    .font(theme.font(exactly: heavy ? (compact ? 20 : 24) : 22, weight: heavy ? .heavy : .bold))
                    .foregroundStyle(fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            if let sub = item.subtitle, !sub.isEmpty {
                Text(sub)
                    .font(theme.font(exactly: 11, weight: .regular))
                    .foregroundStyle(muted)
                    .lineLimit(2)
            }
            if let goal = item.goalShown {
                CmsKpiGoalBar(goal: goal.share, name: item.label, label: goal.label, bar: heavy ? fg : theme.primary,
                              track: (heavy ? fg : theme.textPrimary).opacity(heavy ? 0.28 : 0.1), words: muted, font: theme.font(exactly: 11, weight: .regular))
            }
        }
        .frame(maxWidth: .infinity, alignment: align == .center ? .center : .leading)
    }

    package init(
        items: [CmsChatKpiItem],
        appearance: CmsChatKpiStripBlock.Appearance = .tiles,
        title: String? = nil,
        direction: String = "row",
        divider: String = "line",
        compact: Bool = false,
        theme: CmsPortalTheme = CmsPortalTheme(config: nil)
    ) {
        self.items = items
        self.appearance = appearance
        self.title = title
        self.direction = direction
        self.divider = divider
        self.compact = compact
        self.theme = theme
    }
}
