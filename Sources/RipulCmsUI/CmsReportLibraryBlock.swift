import SwiftUI

/// Native twin of `reportLibrary` (ReportLibraryBlock.tsx): each pay period's
/// kept reconcile report, newest first, to open as the full report or save
/// as a spreadsheet.
///
/// Semantics: `keptFromRow` (a row whose report_json is not a report is
/// skipped), sorted by period end, the period and Reconciled wording.
/// Presentation: a card per report; the full report opens in a sheet drawn
/// natively (CmsReportView), and Spreadsheet hands the CSV to the system
/// share sheet (the web downloads it).
struct CmsReportLibraryBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @State private var open: Kept?

    struct Kept: Identifiable, Equatable {
        var id: String
        var from: String
        var to: String
        var report: CmsReport
        var savedAt: Date?
    }

    private var props: [String: CmsJSON] { block.props }
    private var querySlug: String { props.string("querySlug") ?? "" }

    static func kept(_ r: [String: CmsJSON]) -> Kept? {
        guard let json = r["report_json"]?.displayString, let data = json.data(using: .utf8),
              let report = CmsReport.normalise(try? JSONSerialization.jsonObject(with: data)) else { return nil }
        return Kept(
            id: r["id"]?.displayString ?? UUID().uuidString,
            from: String((r["period_from"]?.displayString ?? "").prefix(10)),
            to: String((r["period_to"]?.displayString ?? "").prefix(10)),
            report: report,
            savedAt: Impact.date(r["saved_at"]?.displayString ?? "")
        )
    }

    /// What the site calls the dates a report covers; blank for the dates alone.
    private var periodLabel: String { props.string("periodLabel") ?? "Pay period" }
    private func dates(_ k: Kept) -> String { "\(Self.day(k.from)) – \(Self.day(k.to, year: true))" }
    private func period(_ k: Kept) -> String { periodLabel.isEmpty ? dates(k) : "\(periodLabel) · \(dates(k))" }

    private static func day(_ iso: String, year: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: iso) else { return iso }
        return year ? d.formatted(CmsCalendar.style.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))
            : d.formatted(CmsCalendar.style.day().month(.abbreviated).locale(Locale(identifier: "en_GB")))
    }

    var body: some View {
        let state = runtime.state(for: querySlug)
        let reports: [Kept]? = {
            guard case .ok(let r) = state else { return nil }
            return r.rows.compactMap(Self.kept).sorted { $0.to > $1.to }
        }()
        VStack(alignment: .leading, spacing: 12) {
            let heading = props.string("heading") ?? "Pay period reports"
            if !heading.isEmpty { Text(heading).font(runtime.theme.font(exactly: 18, weight: .bold)).foregroundStyle(runtime.theme.ink) }
            if let intro = props.string("intro"), !intro.isEmpty {
                Text(intro).font(runtime.theme.font(exactly: 13.5, weight: .regular)).foregroundColor(runtime.theme.textSecondary)
            }
            if case .error(let message) = state {
                CmsQueryErrorView(message: message, querySlug: querySlug)
            } else if let reports {
                if reports.isEmpty {
                    Label(props.string("emptyText") ?? "Each pay period’s report is kept here once it has been reconciled.",
                          systemImage: "doc.text")
                        .font(runtime.theme.font(exactly: 13.5, weight: .regular))
                        .foregroundColor(runtime.theme.textSecondary)
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: runtime.theme.cardRadius).fill(runtime.theme.tint))
                        .overlay(RoundedRectangle(cornerRadius: runtime.theme.cardRadius)
                            .strokeBorder(runtime.theme.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                } else {
                    ForEach(reports) { kept in
                        if let cards = runtime.siteCards { card(kept, as: cards) } else { card(kept) }
                    }
                }
            } else if !querySlug.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(20)
            }
        }
        .onAppear { runtime.ensureLoaded(querySlug) }
        .cmsSheet(item: $open) { kept in
            NavigationStack {
                ScrollView { CmsReportView(report: kept.report).padding(20) }
                    .navigationTitle(period(kept))
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { open = nil } }
                        if kept.report.table != nil {
                            ToolbarItem(placement: .primaryAction) {
                                CmsSpreadsheetButton(report: kept.report) { Image(systemName: "square.and.arrow.up") }
                            }
                        }
                    }
            }
            .tint(runtime.theme.primary)
            .environmentObject(runtime)
        }
    }

    private func title(_ k: Kept) -> String {
        k.report.title.isEmpty ? (periodLabel.isEmpty ? "Report" : "\(periodLabel) report") : k.report.title
    }

    private func reconciled(_ date: Date) -> String {
        "Reconciled \(date.formatted(CmsCalendar.style.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB"))))"
    }

    /// A report as one of the site's own cards: their words, their buttons, and each figure across from its name.
    private func card(_ k: Kept, as style: CmsResolvedCardStyle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: style.number("text", "gap")) {
                Text(style.flag("eyebrow", "uppercase") ? period(k).uppercased() : period(k))
                    .tracking(style.number("eyebrow", "letterSpacing")).modifier(CmsCardWords(style: style, look: "eyebrow"))
                Text(title(k)).modifier(CmsCardWords(style: style, look: "title"))
                if let saved = k.savedAt { Text(reconciled(saved)).modifier(CmsCardWords(style: style, look: "body")) }
            }
            if !k.report.stats.isEmpty {
                VStack(spacing: 6) {
                    ForEach(Array(k.report.stats.enumerated()), id: \.offset) { _, stat in
                        CmsNameAndFigure(name: stat.label, figure: stat.value, style: style)
                    }
                }
            }
            CmsSideBySide(spacing: style.number("buttons", "gap"), wraps: true) {
                Button { open = k } label: { Label("Open full report", systemImage: "doc.richtext") }
                    .buttonStyle(CmsCardButtonStyle(look: "filled", style: style, accent: nil))
                if k.report.table != nil {
                    CmsSpreadsheetButton(report: k.report) { Label("Spreadsheet", systemImage: "tablecells") }
                        .buttonStyle(CmsCardButtonStyle(look: "outlined", style: style, accent: nil))
                }
            }
        }
        .padding(style.number("surface", "padding"))
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsPaperCard(runtime.theme, radius: style.number("surface", "cornerRadius"))
        .overlay {
            if style.number("surface", "border", "width") > 0 {
                RoundedRectangle(cornerRadius: style.number("surface", "cornerRadius"), style: .continuous)
                    .strokeBorder(style.color("surface", "border", "color"), lineWidth: style.number("surface", "border", "width"))
            }
        }
        .cmsInspectorID("Cms.reportLibrary.report")
    }

    private func card(_ k: Kept) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(period(k).uppercased())
                .font(runtime.theme.font(exactly: 11.5, weight: .bold)).tracking(1).foregroundColor(runtime.theme.textSecondary)
            Text(title(k)).font(runtime.theme.font(exactly: 15, weight: .bold)).foregroundStyle(runtime.theme.ink)
            if !k.report.stats.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(k.report.stats.enumerated()), id: \.offset) { _, s in
                            (Text(s.value).font(runtime.theme.font(exactly: 12, weight: .bold)).foregroundColor(runtime.theme.primary) + Text(" \(s.label)"))
                                .font(runtime.theme.font(exactly: 12, weight: .regular))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(runtime.theme.tint))
                        }
                    }
                }
            }
            if let saved = k.savedAt {
                Text(reconciled(saved))
                    .font(runtime.theme.font(exactly: 12, weight: .regular)).foregroundColor(runtime.theme.textSecondary)
            }
            HStack(spacing: 8) {
                Button { open = k } label: { Label("Open full report", systemImage: "doc.richtext") }
                    .buttonStyle(.borderedProminent)
                if k.report.table != nil {
                    CmsSpreadsheetButton(report: k.report) { Label("Spreadsheet", systemImage: "tablecells") }
                        .buttonStyle(.bordered)
                }
            }
            .ripulEvenButtons()
            .controlSize(.small)
            .tint(runtime.theme.primary)
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsPaperCard(runtime.theme)
        .overlay(RoundedRectangle(cornerRadius: runtime.theme.cardRadius, style: .continuous).strokeBorder(runtime.theme.divider))
        .cmsInspectorID("Cms.reportLibrary.report")
    }
}

/// A figure across from what it is, as a card's lines are; under it where larger text leaves no room beside.
private struct CmsNameAndFigure: View {
    let name: String
    let figure: String
    let style: CmsResolvedCardStyle

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) { said; Spacer(minLength: 0); value }
            VStack(alignment: .leading, spacing: 2) { said; value }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var said: some View { Text(name).modifier(CmsCardWords(style: style, look: "body")) }
    private var value: some View {
        Text(figure)
            .modifier(CmsScaledFont(theme: style.theme, size: style.number("body", "size"),
                                    weight: CmsTypography.weight(css: Double(style.number("figures", "valueWeight"))), relativeTo: .body))
            .foregroundStyle(style.color("figures", "valueColor"))
    }
}
