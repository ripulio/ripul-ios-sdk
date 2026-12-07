import SwiftUI
import RipulThemeKit

// MARK: - Inline ` ```cms-block ` renderer for Native Chat

private actor NativeCmsBlockParser {
    static let shared = NativeCmsBlockParser()

    private final class Box: NSObject {
        let result: CmsChatBlockParseResult
        init(_ result: CmsChatBlockParseResult) { self.result = result }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 128
        return cache
    }()

    nonisolated static func cached(_ source: String) -> CmsChatBlockParseResult? {
        cache.object(forKey: source as NSString)?.result
    }

    func parse(_ source: String) -> CmsChatBlockParseResult {
        if let hit = Self.cached(source) { return hit }
        let result = CmsChatBlocks.parse(source, streaming: false)
        if case .ok = result {
            Self.cache.setObject(Box(result), forKey: source as NSString)
        }
        return result
    }
}

struct NativeMarkdownCmsBlockView: View {
    let source: String
    @Environment(\.colorScheme) private var colorScheme
    @State private var parsed: CmsChatBlockParseResult
    @State private var parsedSource: String
    @NativeRowState("cmsBlock.source") private var showsSource = false
    @NativeRowState("cmsBlock.layout") private var layoutSignature = ""
    @State private var copied = false

    init(source: String) {
        self.source = source
        let cached = NativeCmsBlockParser.cached(source)
        _parsed = State(initialValue: cached ?? .preparing)
        _parsedSource = State(initialValue: cached == nil ? "" : source)
    }

    var body: some View {
        content
            .task(id: source) {
                if let cached = NativeCmsBlockParser.cached(source) {
                    parsed = cached
                    parsedSource = source
                    layoutSignature = String(source.hashValue)
                    return
                }
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                let next = await NativeCmsBlockParser.shared.parse(source)
                guard !Task.isCancelled else { return }
                parsed = next
                parsedSource = source
                layoutSignature = String(source.hashValue)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch parsed {
        case .ok(let block):
            card(for: block)
        case .preparing:
            Text("Preparing block…")
                .font(.ripul(.callout))
                .foregroundStyle(.ripul(.textSecondary))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.preparing")
        case .invalid(let reason):
            // Say why, as the web does, so the person knows what to ask the agent to fix.
            VStack(alignment: .leading, spacing: 4) {
                Text("This block couldn't be drawn: \(reason)")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.invalidReason")
                NativeMarkdownSourceBlock(source: source, language: "json")
            }
        }
    }

    private func card(for block: CmsChatBlock) -> some View {
        let theme = CmsPortalTheme(config: nil, effectiveDark: colorScheme == .dark)
        let title: String? = {
            switch block {
            case .chart(let c): return c.title
            case .kpiStrip(let k): return (k.appearance == .band || k.appearance == .slim) ? nil : k.title
            case .layout(let l): return l.title
            case .bugForm(let b): return b.title ?? (b.bugId == nil ? "File a Bug" : "Edit Bug")
            }
        }()
        let subtitle: String? = {
            switch block {
            case .chart(let c): return c.subtitle
            case .bugForm(let b): return b.subtitle
            default: return nil
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let title, !title.isEmpty {
                        Text(title)
                            .font(.ripul(.headline))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("NativeMarkdown.cmsBlock.title")
                    }
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 12) {
                    Button {
                        NativeMarkdownClipboard.copy(source)
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel(copied ? "Copied block JSON" : "Copy block JSON")
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.copy")

                    Button {
                        showsSource.toggle()
                    } label: {
                        Image(systemName: showsSource ? "chart.bar" : "chevron.left.forwardslash.chevron.right")
                    }
                    .accessibilityLabel(showsSource ? "Show block" : "Show block JSON")
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.source")
                }
                .font(.ripulIcon(.callout))
                .buttonStyle(.borderless)
            }

            if showsSource {
                NativeMarkdownSourceBlock(source: source, language: "json")
            } else {
                blockBody(block, theme: theme)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ripul(.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.ripul(.separator))
        )
        .accessibilityIdentifier("NativeMarkdown.cmsBlock.card")
    }

    @ViewBuilder
    private func blockBody(_ block: CmsChatBlock, theme: CmsPortalTheme) -> some View {
        switch block {
        case .chart(let c):
            CmsChartView(
                chartType: c.chartType,
                xColumn: c.xColumn,
                yColumns: c.yColumns,
                rows: c.data,
                height: CGFloat(c.height),
                xAxisLabel: c.xAxisLabel,
                yAxisLabel: c.yAxisLabel,
                showLegend: c.showLegend ?? true,
                showGrid: c.showGrid ?? true,
                stacked: c.stacked ?? false,
                seriesColors: c.seriesColors,
                theme: theme
            )
            .accessibilityIdentifier("NativeMarkdown.cmsBlock.chart")

        case .kpiStrip(let k):
            CmsStandaloneKpiView(
                items: k.items,
                appearance: k.appearance,
                title: (k.appearance == .band || k.appearance == .slim) ? k.title : nil,
                direction: k.direction ?? "row",
                divider: k.divider ?? "line",
                compact: k.compact ?? false,
                theme: theme
            )
            .accessibilityIdentifier("NativeMarkdown.cmsBlock.kpiStrip")

        case .layout(let l):
            let rowsLookup: (String) -> CmsPrimitiveRows = { slug in
                guard let map = l.rows else { return .loading }
                return .ready(map[slug] ?? [])
            }
            let resolved = CmsPrimitives.resolve(
                l.root,
                row: l.row,
                rows: rowsLookup,
                slot: CmsPrimitiveTree.slot,
                format: CmsPrimitiveTree.format
            )
            if let root = resolved.root {
                CmsPrimitiveView(
                    node: root,
                    theme: theme,
                    hostActions: [],
                    standalone: true,
                    perform: { _, _ in }
                )
                .accessibilityIdentifier("NativeMarkdown.cmsBlock.layout")
            }

        case .bugForm(let form):
            if #available(iOS 26.0, *) {
                CmsBugFormView(form: form, cacheKey: String(source.hashValue))
                    .accessibilityIdentifier("NativeMarkdown.cmsBlock.bugForm")
            } else {
                Text("Bug tracking forms require iOS 26 or newer.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
    }
}
