import SwiftUI

// MARK: - Pure SwiftUI Chart View (NO `import Charts`: avoids host DGCharts collision)

/// Pure data normalization helpers shared by `CmsChartView` and unit tests.
enum CmsChartData {
    struct Point: Equatable {
        let label: String
        let values: [Double?]
    }

    struct PieSlice: Equatable {
        let label: String
        let value: Double
        let fraction: Double
    }

    struct Summary: Equatable {
        let points: [Point]
        let minValue: Double
        let maxValue: Double
    }

    static func numeric(_ value: CmsJSON?) -> Double? {
        switch value {
        case .number(let n)? where n.isFinite: return n
        case .string(let s)?:
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let n = Double(trimmed), n.isFinite { return n }
            return nil
        default: return nil
        }
    }

    static func summarize(
        xColumn: String,
        yColumns: [String],
        rows: [[String: CmsJSON]],
        stacked: Bool
    ) -> Summary {
        let points: [Point] = rows.map { row in
            let xLabel = row[xColumn]?.displayString ?? ""
            let values = yColumns.map { numeric(row[$0]) }
            return Point(label: xLabel, values: values)
        }

        var minV = 0.0
        var maxV = 0.0
        var hasValue = false

        for pt in points {
            if stacked {
                var posSum = 0.0
                var negSum = 0.0
                for v in pt.values.compactMap({ $0 }) {
                    hasValue = true
                    if v >= 0 { posSum += v } else { negSum += v }
                }
                maxV = max(maxV, posSum)
                minV = min(minV, negSum)
            } else {
                for v in pt.values.compactMap({ $0 }) {
                    hasValue = true
                    maxV = max(maxV, v)
                    minV = min(minV, v)
                }
            }
        }

        if !hasValue || maxV == minV {
            maxV = max(1, maxV)
            if maxV == minV { minV = 0 }
        }
        return Summary(points: points, minValue: minV, maxValue: maxV)
    }

    static func pieSlices(
        xColumn: String,
        yColumn: String,
        rows: [[String: CmsJSON]]
    ) -> [PieSlice] {
        let items: [(String, Double)] = rows.compactMap { row in
            guard let v = numeric(row[yColumn]), v > 0 else { return nil }
            let label = row[xColumn]?.displayString ?? ""
            return (label.isEmpty ? "Item" : label, v)
        }
        let total = items.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [] }
        return items.map { PieSlice(label: $0.0, value: $0.1, fraction: $0.1 / total) }
    }

    static func formatTick(_ value: Double) -> String {
        if value == value.rounded() && abs(value) < 1e12 {
            return String(Int64(value))
        }
        if abs(value) >= 100 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}

/// Pure, runtime-free SwiftUI chart drawn with `Canvas` and `Path`.
package struct CmsChartView: View {
    package let chartType: CmsChatChartBlock.ChartType
    package let xColumn: String
    package let yColumns: [String]
    package let rows: [[String: CmsJSON]]
    package var height: CGFloat = 220
    package var xAxisLabel: String? = nil
    package var yAxisLabel: String? = nil
    package var showLegend: Bool = true
    package var showGrid: Bool = true
    package var stacked: Bool = false
    package var seriesColors: [String: String]? = nil
    package var theme: CmsPortalTheme = CmsPortalTheme(config: nil)

    private var defaultPalette: [Color] {
        [theme.primary, theme.secondary, theme.success, theme.warning, theme.error, theme.accent]
    }

    private func colorFor(_ key: String, index: Int) -> Color {
        if let explicit = seriesColors?[key] {
            // A role or one of the site's own, with or without `color.` before it.
            let named = explicit.hasPrefix("color.") ? explicit : "color.\(explicit)"
            if let color = theme.lookup(named)?.color ?? theme.resolve(explicit) { return color }
        }
        let palette = defaultPalette
        return palette[index % palette.count]
    }

    package var body: some View {
        let clampedHeight = min(max(height, 140), 420)
        let summary = CmsChartData.summarize(xColumn: xColumn, yColumns: yColumns, rows: rows, stacked: stacked)

        VStack(alignment: .leading, spacing: 8) {
            if chartType == .pie {
                pieBody(height: clampedHeight)
            } else {
                cartesianBody(summary: summary, height: clampedHeight)
            }

            if showLegend {
                legendView(summary: summary)
            }
        }
    }

    @ViewBuilder
    private func cartesianBody(summary: CmsChartData.Summary, height: CGFloat) -> some View {
        let points = summary.points
        let span = max(summary.maxValue - summary.minValue, 1e-6)
        let yTicks = [summary.maxValue, (summary.maxValue + summary.minValue) / 2, summary.minValue]
        let labelIndices = sampledXIndices(count: points.count)

        HStack(alignment: .top, spacing: 6) {
            if let yAxisLabel, !yAxisLabel.isEmpty {
                Text(yAxisLabel)
                    .font(theme.font(.caption2))
                    .foregroundStyle(theme.textSecondary)
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(width: 14, height: height)
            }

            VStack(alignment: .trailing, spacing: 0) {
                ForEach(Array(yTicks.enumerated()), id: \.offset) { idx, tick in
                    Text(CmsChartData.formatTick(tick))
                        .font(theme.font(.caption2).monospacedDigit())
                        .foregroundStyle(theme.textSecondary)
                    if idx < yTicks.count - 1 { Spacer(minLength: 0) }
                }
            }
            .frame(height: max(40, height - 22))

            VStack(spacing: 4) {
                Canvas { context, size in
                    let plotRect = CGRect(x: 4, y: 6, width: max(1, size.width - 8), height: max(1, size.height - 12))

                    if showGrid {
                        let gridColor = theme.divider.opacity(0.6)
                        for frac in [0.0, 0.5, 1.0] {
                            let y = plotRect.minY + CGFloat(frac) * plotRect.height
                            var p = Path()
                            p.move(to: CGPoint(x: plotRect.minX, y: y))
                            p.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                            context.stroke(p, with: .color(gridColor), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                    }

                    guard !points.isEmpty else { return }
                    func yCoord(_ val: Double) -> CGFloat {
                        let norm = (val - summary.minValue) / span
                        return plotRect.maxY - CGFloat(norm) * plotRect.height
                    }

                    if chartType == .bar {
                        let slotW = plotRect.width / CGFloat(points.count)
                        let groupW = max(4, slotW * 0.72)
                        let seriesCount = max(1, yColumns.count)

                        for (ptIdx, pt) in points.enumerated() {
                            let groupX = plotRect.minX + CGFloat(ptIdx) * slotW + (slotW - groupW) / 2
                            if stacked {
                                var posCursor = 0.0
                                var negCursor = 0.0
                                for (sIdx, _) in yColumns.enumerated() {
                                    guard let v = pt.values[sIdx] else { continue }
                                    let startV = v >= 0 ? posCursor : negCursor
                                    let endV = startV + v
                                    if v >= 0 { posCursor = endV } else { negCursor = endV }
                                    let y1 = yCoord(startV)
                                    let y2 = yCoord(endV)
                                    let rect = CGRect(
                                        x: groupX,
                                        y: min(y1, y2),
                                        width: groupW,
                                        height: max(1, abs(y1 - y2))
                                    )
                                    let color = colorFor(yColumns[sIdx], index: sIdx)
                                    context.fill(RoundedRectangle(cornerRadius: 3).path(in: rect), with: .color(color))
                                }
                            } else {
                                let barGap: CGFloat = seriesCount > 1 ? 2 : 0
                                let barW = max(2, (groupW - barGap * CGFloat(seriesCount - 1)) / CGFloat(seriesCount))
                                let zeroY = yCoord(min(max(0, summary.minValue), summary.maxValue))
                                for (sIdx, _) in yColumns.enumerated() {
                                    guard let v = pt.values[sIdx] else { continue }
                                    let vy = yCoord(v)
                                    let x = groupX + CGFloat(sIdx) * (barW + barGap)
                                    let rect = CGRect(
                                        x: x,
                                        y: min(vy, zeroY),
                                        width: barW,
                                        height: max(1, abs(zeroY - vy))
                                    )
                                    let color = colorFor(yColumns[sIdx], index: sIdx)
                                    context.fill(RoundedRectangle(cornerRadius: 3).path(in: rect), with: .color(color))
                                }
                            }
                        }
                    } else {
                        for (sIdx, col) in yColumns.enumerated() {
                            var path = Path()
                            var coords: [CGPoint] = []
                            for (ptIdx, pt) in points.enumerated() {
                                guard let v = pt.values[sIdx] else { continue }
                                let x: CGFloat
                                if points.count == 1 {
                                    x = plotRect.midX
                                } else {
                                    x = plotRect.minX + (CGFloat(ptIdx) / CGFloat(points.count - 1)) * plotRect.width
                                }
                                let ptCoord = CGPoint(x: x, y: yCoord(v))
                                coords.append(ptCoord)
                                if coords.count == 1 {
                                    path.move(to: ptCoord)
                                } else {
                                    path.addLine(to: ptCoord)
                                }
                            }
                            let color = colorFor(col, index: sIdx)
                            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            if points.count <= 24 {
                                for c in coords {
                                    let dotRect = CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)
                                    context.fill(Path(ellipseIn: dotRect), with: .color(color))
                                }
                            }
                        }
                    }
                }
                .frame(height: max(40, height - 22))

                HStack(spacing: 4) {
                    ForEach(labelIndices, id: \.self) { idx in
                        if idx < points.count {
                            Text(points[idx].label)
                                .font(theme.font(.caption2))
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }

                if let xAxisLabel, !xAxisLabel.isEmpty {
                    Text(xAxisLabel)
                        .font(theme.font(.caption2))
                        .foregroundStyle(theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func pieBody(height: CGFloat) -> some View {
        let yCol = yColumns.first ?? ""
        let slices = CmsChartData.pieSlices(xColumn: xColumn, yColumn: yCol, rows: rows)
        if slices.isEmpty {
            Text("No positive values to chart")
                .font(theme.font(.caption))
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: height * 0.5)
        } else {
            Canvas { context, size in
                let diameter = min(size.width, size.height) * 0.86
                let radius = diameter / 2
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                var angle = -Double.pi / 2
                for (idx, slice) in slices.enumerated() {
                    let delta = slice.fraction * 2 * Double.pi
                    var path = Path()
                    path.move(to: center)
                    path.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .radians(angle),
                        endAngle: .radians(angle + delta),
                        clockwise: false
                    )
                    path.closeSubpath()
                    let color = colorFor(slice.label, index: idx)
                    context.fill(path, with: .color(color))
                    context.stroke(path, with: .color(theme.paper), lineWidth: 1.5)
                    angle += delta
                }
            }
            .frame(height: height)
        }
    }

    @ViewBuilder
    private func legendView(summary: CmsChartData.Summary) -> some View {
        let entries: [(String, Color)] = {
            if chartType == .pie {
                return summary.points.enumerated().map { idx, pt in
                    let label = pt.label.isEmpty ? "Item" : pt.label
                    return (label, colorFor(label, index: idx))
                }
            }
            return yColumns.enumerated().map { idx, col in (col, colorFor(col, index: idx)) }
        }()

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                HStack(spacing: 5) {
                    Circle()
                        .fill(entry.1)
                        .frame(width: 8, height: 8)
                    Text(entry.0)
                        .font(theme.font(.caption2))
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func sampledXIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 6 { return Array(0..<count) }
        let step = max(1, (count - 1) / 4)
        var indices = Array(stride(from: 0, to: count, by: step))
        if indices.last != count - 1 { indices.append(count - 1) }
        return indices
    }

    package init(
        chartType: CmsChatChartBlock.ChartType,
        xColumn: String,
        yColumns: [String],
        rows: [[String: CmsJSON]],
        height: CGFloat = 220,
        xAxisLabel: String? = nil,
        yAxisLabel: String? = nil,
        showLegend: Bool = true,
        showGrid: Bool = true,
        stacked: Bool = false,
        seriesColors: [String: String]? = nil,
        theme: CmsPortalTheme = CmsPortalTheme(config: nil)
    ) {
        self.chartType = chartType
        self.xColumn = xColumn
        self.yColumns = yColumns
        self.rows = rows
        self.height = height
        self.xAxisLabel = xAxisLabel
        self.yAxisLabel = yAxisLabel
        self.showLegend = showLegend
        self.showGrid = showGrid
        self.stacked = stacked
        self.seriesColors = seriesColors
        self.theme = theme
    }
}

// MARK: - CMS Page Block Wrapper (`chart`)

/// Native twin of `ChartBlock.tsx` (`chart`), wired to `CmsRuntime`.
struct CmsChartBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    private var querySlug: String { block.props.string("querySlug") ?? "" }
    private var xColumn: String { block.props.string("xColumn") ?? "" }
    private var yColumns: [String] {
        guard case .array(let arr)? = block.props["yColumns"] else { return [] }
        return arr.compactMap(\.stringValue).filter { !$0.isEmpty }
    }
    private var chartType: CmsChatChartBlock.ChartType {
        block.props.string("chartType").flatMap { CmsChatChartBlock.ChartType(rawValue: $0) } ?? .bar
    }
    private var height: CGFloat {
        if let n = block.props.double("height"), n.isFinite { return CGFloat(n) }
        if let s = block.props.string("height"), let px = CmsCss.points(s) { return px }
        return 260
    }
    private var seriesColors: [String: String]? {
        guard case .object(let obj)? = block.props["seriesColors"] else { return nil }
        let pairs = obj.compactMap { k, v in v.stringValue.map { (k, $0) } }
        return pairs.isEmpty ? nil : Dictionary(uniqueKeysWithValues: pairs)
    }

    var body: some View {
        content
            .onAppear { if !querySlug.isEmpty { runtime.ensureLoaded(querySlug) } }
            .onChange(of: querySlug) { _, next in if !next.isEmpty { runtime.ensureLoaded(next) } }
    }

    @ViewBuilder
    private var content: some View {
        let title = block.props.string("title")
        VStack(alignment: .leading, spacing: 8) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(runtime.theme.font(.headline, weight: .semibold))
                    .foregroundStyle(runtime.theme.textPrimary)
            }
            if querySlug.isEmpty || xColumn.isEmpty || yColumns.isEmpty {
                Text("Pick a query, axis column, and series.")
                    .font(runtime.theme.font(.callout))
                    .foregroundStyle(runtime.theme.textSecondary)
            } else {
                switch runtime.state(for: querySlug) {
                case .idle, .loading:
                    ProgressView("Loading chart…")
                        .frame(maxWidth: .infinity, minHeight: 120)
                case .waiting(let reason):
                    Text(reason)
                        .font(runtime.theme.font(.callout))
                        .foregroundStyle(runtime.theme.textSecondary)
                case .error(let msg):
                    CmsQueryErrorView(message: msg, querySlug: querySlug)
                case .ok(let result):
                    CmsChartView(
                        chartType: chartType,
                        xColumn: xColumn,
                        yColumns: yColumns,
                        rows: result.rows,
                        height: height,
                        xAxisLabel: block.props.string("xAxisLabel"),
                        yAxisLabel: block.props.string("yAxisLabel"),
                        showLegend: block.props.bool("showLegend") ?? true,
                        showGrid: block.props.bool("showGrid") ?? true,
                        stacked: block.props.bool("stacked") ?? false,
                        seriesColors: seriesColors,
                        theme: runtime.theme
                    )
                }
            }
        }
    }
}
