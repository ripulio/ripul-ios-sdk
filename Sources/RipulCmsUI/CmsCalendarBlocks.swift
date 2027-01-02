import SwiftUI

/// Native twin of the web `simpleCalendar` block (SimpleCalendarBlock.tsx).
/// Full mirror of behavior — week strip, month grid, slim predicate row,
/// runtime mode toggle, and the complete operator vocabulary — but NOT a
/// pixel port: the slim row uses native `Menu` + compact `DatePicker`
/// instead of imitating the web dropdowns.
///
/// Selection publishes the SAME output row the web block emits under the
/// block's slug (date, date_start, date_end, half-open from/to, raw operator
/// value), so `@slug.column` tokens and bound props resolve identically.
/// An optional iOS period report shares its date range with a sidebar
/// selector and with the data queries bound to the calendar's parameter.
struct CmsSimpleCalendarBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    @State private var anchor = Date()
    @State private var selStart: Date?
    @State private var selEnd: Date?
    @State private var displayMode: String = "grid"
    @State private var operatorValue: CmsRangePredicateOperator = .between
    @State private var configured = false
    @State private var reportPeriod: CmsReportPeriod?
    @State private var choosingRange = false
    @State private var showingKey = false
    @Environment(\.cmsReportFoldSignal) private var foldSignal
    /// Of the room under a month, what rolls up with it.
    private static let rolledRoom: CGFloat = 9
    @State private var revealSignal = 0
    #if os(iOS)
    /// The header arrows' last page, which the pager slides on and settles.
    @State private var pageRequest: CmsCalendarPager.Request?
    /// The height's growth towards a neighbour of other rows, frame by frame
    /// while paging. Held, not observed: only the sizer's padding reads it.
    @State private var growth = CmsCalendarGrowth()
    #endif
    /// Light or dark, in the pages' signature (the pager hands the pages the
    /// rest of the environment).
    @Environment(\.colorScheme) private var colorScheme
    /// Read, so that the calendar is drawn again once midnight has passed.
    @Environment(\.cmsToday) private var today
    /// Set when the calendar is pinned behind the page's list.
    @Environment(\.cmsPinnedLiveResize) private var liveResize
    /// Which slim-row date chip is picking (drives the picker sheet).
    @State private var dateChipTarget: DateChipTarget?
    /// The day whose details are open (`dayDetails`), what to run once their
    /// popover has closed, and the record form a row or the add button opened.
    @State private var detailsDay: DetailsDay?
    #if os(iOS)
    @Environment(\.cmsCalendarPanel) private var panelHost
    @State private var panelOwner = UUID()
    @State private var gridFrame = CmsWindowFrameReader()
    @State private var gridOrigin = CGPoint.zero
    #endif
    @State private var afterDetails: (() -> Void)?
    @State private var detailsForm: CmsRecordFormRequest?
    /// The day grid's width, for `dayFill.size: 'fit'`.
    @State private var gridWidth: CGFloat = 0

    // MARK: - Props

    private var querySlug: String { block.props.string("querySlug") ?? "" }

    // A date supplied by another selector or by a deep link. Other days
    // provide context, without suggesting their data has also been loaded.
    private var scoped: Bool { block.props["fixedDay"] != nil }
    private var fixedDay: Date? {
        guard scoped, let value = runtime.resolvedProps(for: block).string("fixedDay"),
              let date = CmsDatePredicate.date(fromIso: value), CmsDatePredicate.iso(date) == value
        else { return nil }
        return date
    }
    private var dateColumn: String { block.props.string("dateColumn") ?? "" }
    private var isRangeMode: Bool { (block.props.string("selectionMode") ?? "range") == "range" }
    private var monthView: Bool { scoped || (block.props.string("view") ?? "week") == "month" }
    private var showWeekends: Bool { block.props.bool("showWeekends") ?? true }
    /// Month view: other months' days shown or blank, the weeks spanned or six.
    private var gridOptions: CmsCalendarDecorations.MonthGrid {
        CmsCalendarDecorations.monthGrid(outsideDays: block.props["outsideDays"], monthRows: block.props["monthRows"])
    }
    private var allowModeToggle: Bool { block.props.bool("allowModeToggle") ?? true }
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompactWidth: Bool { horizontalSizeClass == .compact }
    #else
    private var isCompactWidth: Bool { false }
    #endif
    /// Web `modeToggleOnMobile`: false hides the toggle on phone widths and
    /// pins the author's mode there (a remembered choice must not strand them).
    private var toggleShown: Bool {
        allowModeToggle && !(isCompactWidth && block.props.bool("modeToggleOnMobile") == false)
    }
    private var dotSize: CGFloat { CGFloat(block.props.double("dotSize") ?? 8) }
    /// Web accent chain: titleTypography colour, else the PORTAL theme
    /// primary (never the system accent). Drives pagers + mode toggle.
    private var accentColor: Color {
        typographyColor("titleTypography") ?? runtime.theme.primary
    }
    /// Selection circle + range band + dots: selectionColor ?? accent.
    private var selectionColor: Color {
        runtime.color(block.props.string("selectionColor")) ?? accentColor
    }
    /// Twin of the web's getContrastText on the selection fill — a light
    /// authored colour gets dark text, not hardcoded white.
    private var selectionContrast: Color {
        CmsCss.contrastText(on: selectionColor)
    }

    private func typographyColor(_ key: String) -> Color? {
        runtime.color(block.props.object(key)?.string("color"))
    }

    // MARK: Surface (`surface: { fill, text, muted }`, palette roles)

    private func surfaceRole(_ key: String) -> Color? {
        block.props.object("surface")?.string(key)
            .flatMap(CmsPaletteRole.init(rawValue:))
            .map { runtime.theme.color(role: $0) }
    }
    /// Behind the whole calendar, its header included.
    private var surfaceFill: Color? { surfaceRole("fill") }
    /// The site's own gradient there, as its mastheads have.
    private var hasGradient: Bool { block.props.object("surface")?.bool("gradient") == true }
    /// Day numbers, the month title and the arrows.
    private var surfaceText: Color? { surfaceRole("text") }
    /// Weekday letters, other months' days and the "Pick a date" line.
    private var surfaceMuted: Color? { surfaceRole("muted") }
    @Environment(\.cmsBleed) private var bleed
    @Environment(\.cmsOverlap) private var overlap

    /// Web type scale, fixed sizes (authored content does not track Dynamic
    /// Type): base = the web default for the element, authored TypographyValue
    /// size/weight override.
    private func typographyFont(_ key: String, base: CGFloat, weight: Font.Weight) -> Font {
        let obj = block.props.object(key)
        return runtime.theme.font(exactly: CmsTypography.size(obj) ?? base,
                                  weight: CmsTypography.weight(obj) ?? weight)
    }

    /// Date numerals: web is 13px, weight 400 with 700 reserved for TODAY
    /// (selection is signalled by the filled circle, not weight); authored
    /// dateTypography size/weight win.
    private func dateFont(today: Bool) -> Font {
        let obj = block.props.object("dateTypography")
        return runtime.theme.font(exactly: CmsTypography.size(obj) ?? 13,
                                  weight: CmsTypography.weight(obj) ?? (today ? .bold : .regular))
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = (block.props.bool("weekStartsOnMonday") ?? true) ? 2 : 1
        return cal
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 10) {
            if headerQuery != nil && report == nil {
                HStack(spacing: 8) {
                    headerActionButtons("leading")
                    selectionTitle
                    Spacer()
                    headerActionButtons("trailing")
                }
            }
            if scoped {
                if let date = fixedDay, calendar.isDate(date, inSameDayAs: anchor), selStart != nil {
                    gridHeader
                    monthGrid
                } else if fixedDay == nil {
                    Text("Choose a day").foregroundStyle(surfaceMuted ?? .secondary)
                }
            } else if let reportPeriod, let report {
                reportBody(reportPeriod, config: report)
            } else if displayMode == "slim" {
                slimRow
            } else if monthView {
                nativeMonthOrFallback
            } else {
                gridHeader
                weekStrip
            }
            if displayMode != "slim" { legend }
        }
        .padding([.horizontal, .top], 12)
        // Most of the room under a month that rolls up goes with it, so the row that stays is near the card under it.
        .padding(.bottom, foldSignal == nil ? 12 : 12 - Self.rolledRoom)
        // A report's header is a row of buttons 40 tall, with room of its own over its icons.
        .padding(.top, reportPeriod == nil || bleed == nil ? 0 : -6)
        // Bleeding under the status bar: the content stays below it.
        .padding(.top, bleed?.underTop ?? 0)
        // `overlap`: empty surface at the bottom for what follows to cover.
        .padding(.bottom, overlap)
        .background {
            let shape = bleed.map { AnyShape($0.shape(radius: 14)) } ?? AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            if hasGradient {
                CmsGradientGround(theme: runtime.theme, blockId: block.id, shape: shape).cmsToScreenSides(bleed != nil)
            } else {
                // The web passes backgroundColor RAW into sx — theme tokens are
                // NOT resolved for this prop and render as no background at all,
                // letting the block frame's fill show through (real portals rely
                // on this: token bg + coloured frame = transparent block on the
                // frame colour). Mirror exactly: CSS literals only, else clear.
                shape.fill(surfaceFill ?? CmsCss.color(block.props.string("backgroundColor")) ?? Color.clear)
                    .cmsToScreenSides(bleed != nil)
            }
        }
        .onAppear {
            runtime.ensureLoaded(querySlug)
            if let query = headerQuery { runtime.ensureLoaded(query) }
            if let details = dayDetailsConfig?.querySlug { runtime.ensureLoaded(details) }
            configureOnce()
        }
        // Another block writing the shared date parameter (a sidebar's
        // period list): the calendar's state and its predicate line follow.
        .onChange(of: sharedParameter) { _, value in adopt(value) }
        // Another job's pay cycles, or none: the one shown is no longer there to be in.
        .onChange(of: cycleList) { _, list in
            guard reportPeriod?.isCycle == true, let list, let shown = reportPeriod.map({ CmsDatePredicate.iso($0.first) }),
                  !list.contains(where: { $0.first == shown }) else { return }
            if let next = CmsReportCycles.underWay(list) { show(next) } else { setPeriod(.init(.thisMonth, at: Date(), calendar: calendar)) }
        }
        .onChange(of: fixedDay) { _, _ in
            if scoped { setFixedDay() }
        }
        // A details row's or the add button's form, once the popover has gone.
        .onChange(of: detailsDay) { _, now in
            guard !usesDayPanel, now == nil, let run = afterDetails else { return }
            afterDetails = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { run() }
        }
        .modifier(CmsRecordFormPresenter(runtime: runtime, request: $detailsForm))
    }

    private var parameterId: String? {
        scoped ? nil : block.props.string("parameterId").flatMap { $0.isEmpty ? nil : $0 }
    }

    private var sharedParameter: CmsJSON? { parameterId.flatMap { runtime.parameters[$0] } }

    /// Opt-in reporting mode. Browsing an ordinary calendar must never
    /// change its selected dates. A report instead follows the page.
    private var report: [String: CmsJSON]? {
        guard monthView, parameterId != nil else { return nil }
        return block.props.object("periodReport")
    }

    private var cycles: CmsReportCycles? { CmsReportCycles(report?["cycles"]) }

    /// The site's own periods; nil until they are known, and none where there are none to have (no job, or several, is chosen).
    private var cycleList: [CmsReportCycles.One]? {
        guard reportPeriod?.isCycle == true, let cycles else { return nil }
        switch runtime.state(for: cycles.query) {
        case .ok(let result): return cycles.list(result.rows)
        case .waiting: return []
        default: return nil
        }
    }

    private func show(_ cycle: CmsReportCycles.One) { setPeriod(.init(parameter: cycle.parameter, calendar: calendar)) }

    /// The one before or after the one that is shown.
    private func cycle(_ step: Int) -> CmsReportCycles.One? {
        guard let reportPeriod, reportPeriod.isCycle, let cycleList else { return nil }
        return CmsReportCycles.beside(CmsDatePredicate.iso(reportPeriod.first), step, in: cycleList)
    }

    private func setPeriod(_ period: CmsReportPeriod) {
        guard let parameterId else { return }
        if period.isCycle, let cycles { runtime.ensureLoaded(cycles.query) }
        if period != reportPeriod {
            reportPeriod = period
            anchor = period.first
            let start = CmsDatePredicate.iso(period.first)
            let end = CmsDatePredicate.iso(period.last)
            let bounds = CmsDatePredicate.boundsForRange(.between, start: start, end: end)
            publishRow(slug: block.slug ?? block.id, date: period.mode == .today ? start : "",
                       start: start, end: end, bounds: bounds, op: period.mode)
        }
        if sharedParameter != period.parameter { runtime.setParameter(parameterId, value: period.parameter) }
    }

    /// A report with nothing for the row over its period: no menu, no name of what it is about, no key and no way back to today.
    static func isBare(_ report: [String: CmsJSON], _ props: [String: CmsJSON]) -> Bool {
        guard report.string("todayIcon") == "none", report["key"] == nil, report.string("titleQuery") == nil, props["headerSelection"] == nil else { return false }
        guard case .array(let actions)? = props["headerActions"] else { return true }
        return actions.isEmpty
    }

    private func reportButtons(_ period: CmsReportPeriod, config: [String: CmsJSON], ink: Color) -> some View {
        HStack(spacing: 8) {
            headerActionButtons("leading", iconSize: 24)
            if headerQuery != nil {
                selectionTitle.padding(.leading, 3)
            } else if let query = config.string("titleQuery"), let words = config.words("title"),
               case .ok(let result) = runtime.state(for: query), let row = result.rows.first, let label = CmsRowWords.said(words, row) {
                reportTitle(label, row: row, config: config)
            }
            Spacer()
            // As large as the two after them.
            headerActionButtons("trailing", iconSize: 22)
            if let key = CmsCalendarReportKey(config["key"], fill: dayFillConfig) {
                Button { showingKey = true } label: {
                    Group {
                        if let picture = key.picture {
                            CmsColumnPicture(candidates: [.url(picture)], size: 24, cornerRadius: 0, isGlyph: true, fit: true)
                        } else {
                            Image(systemName: "info.circle").font(.system(size: 24))
                        }
                    }
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle().inset(by: -4))
                }
                .accessibilityLabel(key.title)
                .cmsInspectorID("Cms.simpleCalendar.key")
                .cmsSheet(isPresented: $showingKey) {
                    CmsCalendarReportKeyView(key: key)
                }
            }
            if config.string("todayIcon") != "none" {
                Button {
                    if foldSignal != nil { revealSignal &+= 1 }
                    if period.isCycle, let now = cycleList.flatMap(CmsReportCycles.underWay) { show(now) } else { setPeriod(period.today(in: config)) }
                } label: {
                    Group {
                        if config.string("todayIcon") == "date" {
                            Text(today, format: .dateTime.day())
                                .font(runtime.theme.font(exactly: 12, weight: .bold))
                                .frame(width: 23, height: 23)
                                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 2) }
                        } else if let page = config.string("todayIcon"), page.hasPrefix("https://") {
                            // A page of the site's own drawing, with the day on it.
                            CmsColumnPicture(candidates: [.url(page)], size: 24, cornerRadius: 0, isGlyph: true, fit: true)
                                .overlay {
                                    Text(today, format: .dateTime.day()).font(runtime.theme.font(exactly: 10, weight: .bold)).offset(y: -1.5)
                                }
                        } else {
                            Image(systemName: "calendar").font(.title3)
                        }
                    }
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle().inset(by: -4))
                }
                .accessibilityLabel("Today")
                .cmsInspectorID("Cms.simpleCalendar.today")
            }
        }
        .padding(CmsCss.insets(config.string("headerPadding")) ?? EdgeInsets())
        .foregroundStyle(ink)
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func reportBody(_ period: CmsReportPeriod, config: [String: CmsJSON]) -> some View {
        let ink = surfaceText ?? runtime.theme.textPrimary
        let accent = runtime.theme.color(role: .accent)
        let titleWords = block.props.object("titleTypography")
        if !Self.isBare(config, block.props) { reportButtons(period, config: config, ink: ink) }
        HStack {
            if period.mode == .between, !period.isCycle {
                Button(period.title) { choosingRange = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .cmsSheet(isPresented: $choosingRange) {
                        CmsCalendarRangePicker(value: period.pickerValue(in: config), tint: runtime.theme.primary, accent: accent,
                                               theme: runtime.theme) { a, b in
                            setPeriod(.init(.between, at: a, through: b, calendar: calendar))
                        }
                    }
            } else {
                pagerButton(systemName: "chevron.left", step: -1, size: 18)
                Text(period.title).frame(maxWidth: .infinity)
                pagerButton(systemName: "chevron.right", step: 1, size: 18)
            }
        }
        .padding(.horizontal, period.mode == .between && !period.isCycle ? 0 : 14.5)
        .frame(minHeight: 40)
        .font(runtime.theme.font(.body, weight: CmsTypography.weight(titleWords) ?? .medium, size: CmsTypography.size(titleWords)))
        .foregroundStyle(ink)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        #if os(iOS)
        if let foldSignal {
            CmsReportFold(period: period, scrollSignal: foldSignal, revealSignal: revealSignal) {
                reportChart(period, config: config, ink: ink, accent: accent).padding(.bottom, Self.rolledRoom)
            }
        } else {
            reportChart(period, config: config, ink: ink, accent: accent)
        }
        #else
        reportChart(period, config: config, ink: ink, accent: accent)
        #endif
    }

    /// The kinds the bars are split into: `daySeries` for days, `monthSeries` for months and years.
    private func reportSeries(_ config: [String: CmsJSON], months: Bool) -> CmsReportPeriod.Series? {
        guard let series = config.object(months ? "monthSeries" : "daySeries") else { return nil }
        if series.string("filterParam") != nil, case .ready(let params) = runtime.resolveParams(for: querySlug) {
            return CmsReportPeriod.Series(series, params: params)
        }
        return CmsReportPeriod.Series(series, params: [:])
    }

    @ViewBuilder
    private func reportChart(_ period: CmsReportPeriod, config: [String: CmsJSON], ink: Color, accent: Color) -> some View {
        switch period.display {
        case .grid:
            monthGrid
        case .date:
            EmptyView()
        case .days, .months:
            let horizontal = period.display == .months
            if case .ok(let result) = runtime.state(for: querySlug) {
                let series = reportSeries(config, months: horizontal)
                let items = series?.items ?? []
                let data = period.buckets(rows: result.rows, dateColumn: dateColumn,
                                          valueColumn: config.string("valueColumn") ?? "value", series: series)
                CmsReportBars(buckets: data, horizontal: horizontal, unit: config.string("unit") ?? "",
                              tint: accent, minimum: config.double(horizontal ? "monthScale" : "dayScale") ?? 0,
                              series: items, colors: items.map { runtime.color($0.color) ?? accent }, theme: runtime.theme)
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
            } else if case .error(let message) = runtime.state(for: querySlug) {
                Text(message).foregroundStyle(ink)
            } else {
                ProgressView().tint(ink).frame(height: horizontal ? 420 : 204)
            }
        }
    }

    @ViewBuilder
    private func reportTitle(_ label: String, row: [String: CmsJSON], config: [String: CmsJSON]) -> some View {
        let open = { runtime.openSidebar(edge: config.string("edge")) }
        if let (style, items) = CmsCalendarDecorations.titleMarkers(config["titleMarkers"], row: row) {
            Button(action: open) {
                HStack(spacing: 8) {
                    markerStack(items, config: style)
                        .padding(CGFloat(style.border?.width ?? 0))
                        .fixedSize()
                    Text(label).font(runtime.theme.font(exactly: 16, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.4)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(label)
            .accessibilityValue(items.markers.count > 1 ? items.markerDescription : "")
            .cmsInspectorID("Cms.simpleCalendar.reportTitle")
        } else {
            Button(label, action: open).lineLimit(1)
        }
    }

    /// Takes the shared parameter's predicate when it differs from the
    /// calendar's own (its own write comes back equal and changes nothing).
    private func adopt(_ value: CmsJSON?) {
        if configured, report != nil {
            setPeriod(.init(parameter: value, calendar: calendar))
            return
        }
        guard configured, let saved = value?.objectValue,
              let op = saved.string("operator").flatMap(CmsRangePredicateOperator.init(rawValue:)) else { return }
        let start = saved.string("start").flatMap(CmsDatePredicate.date(fromIso:))
        let end = saved.string("end").flatMap(CmsDatePredicate.date(fromIso:))
        let same = op == operatorValue
            && start.map(CmsDatePredicate.iso) == selStart.map(CmsDatePredicate.iso)
            && end.map(CmsDatePredicate.iso) == selEnd.map(CmsDatePredicate.iso)
        guard !same else { return }
        operatorValue = op
        selStart = start
        selEnd = end
        if let start { anchor = start } else if op.isPeriod { anchor = Date() }
        publishSelection()
    }

    private func setFixedDay() {
        if detailsDay != nil { setDetails(nil) }
        let day = fixedDay
        if let day { anchor = day }
        selStart = day
        selEnd = nil
        operatorValue = .eq
        publishSelection()
    }

    private func configureOnce() {
        guard !configured else { return }
        configured = true
        if scoped { setFixedDay(); return }
        if let report {
            let fresh = runtime.selectedRow(block.slug ?? block.id) == nil
            setPeriod(.init(parameter: sharedParameter, calendar: calendar, resetRelative: fresh))
            if let query = report.string("titleQuery") { runtime.ensureLoaded(query) }
            return
        }
        // Start from the user's last-chosen mode, persisted per block
        // instance (cmsId + slug) — twin of the web's localStorage mode
        // memory — falling back to the author default.
        let authorMode = block.props.string("displayMode") ?? "grid"
        displayMode = toggleShown
            ? (UserDefaults.standard.string(forKey: modePersistenceKey) ?? authorMode)
            : authorMode
        operatorValue = block.props.string("defaultOperator")
            .flatMap(CmsRangePredicateOperator.init(rawValue:)) ?? .between
        // Two-way parameter binding: restore the user's last predicate
        // (operator + dates) from the shared Parameter — persisted by the
        // runtime across visits — before falling back to author defaults.
        if let parameterId = block.props.string("parameterId"), !parameterId.isEmpty,
           let saved = runtime.parameters[parameterId]?.objectValue,
           let op = saved.string("operator").flatMap(CmsRangePredicateOperator.init(rawValue:)),
           // A saved value with no dates is no choice at all (the web seeds
           // the default whenever the parameter holds none).
           saved.string("start") != nil || saved.string("end") != nil
               || ![.eq, .gt, .gte, .lt, .lte, .between].contains(op) {
            operatorValue = op
            selStart = saved.string("start").flatMap(CmsDatePredicate.date(fromIso:))
            selEnd = saved.string("end").flatMap(CmsDatePredicate.date(fromIso:))
            if let s = selStart { anchor = s }
            publishSelection()
            return
        }
        applyDefaultSelection()
    }

    private var modePersistenceKey: String {
        "io.ripul.cms.calendarMode.\(runtime.cmsId).\(block.slug ?? block.id)"
    }

    // MARK: - Grid header (title + paging + mode toggle)

    /// `headerActions`: icon buttons before the month (`leading`, a ☰ that
    /// opens the sidebar) or after the arrows (`trailing`), in the action
    /// button's fields.
    private func headerActions(_ placement: String) -> [(Int, [String: CmsJSON])] {
        guard case .array(let raw)? = block.props["headerActions"] else { return [] }
        return raw.enumerated().compactMap { index, entry in
            guard let action = entry.objectValue else { return nil }
            let at = action.string("placement") == "trailing" ? "trailing" : "leading"
            return at == placement ? (index, action) : nil
        }
    }

    @ViewBuilder
    private func headerActionButtons(_ placement: String, iconSize: CGFloat = 16) -> some View {
        ForEach(headerActions(placement), id: \.0) { index, action in
            CmsActionButtonBlockView(block: .action(id: "\(block.id).headerAction.\(index)", props: action), chrome: .icon, iconSize: iconSize)
                .foregroundStyle(surfaceText ?? accentColor)
                .tint(surfaceText ?? accentColor)
        }
    }

    private var headerQuery: String? {
        guard let config = block.props.object("headerSelection"),
              let query = config.string("querySlug"), !query.isEmpty,
              config.words("label") != nil else { return nil }
        return query
    }

    @ViewBuilder
    private var selectionTitle: some View {
        if let query = headerQuery, let config = block.props.object("headerSelection"),
           case .ok(let result) = runtime.state(for: query) {
            let value = config.string("selectorSlug").flatMap { runtime.selectedRow($0)?.string("value") }
            if let header = CmsCalendarDecorations.headerSelection(config, rows: result.rows, selection: value) {
                let content = HStack(spacing: 8) {
                    markerStack(header.items, config: header.style).fixedSize()
                    Text(header.label).font(runtime.theme.font(.subheadline, weight: .medium)).lineLimit(1).minimumScaleFactor(0.4)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(header.label)
                if let action = config.object("action"), action.string("actionType") == "openSidebar" {
                    Button { runtime.openSidebar(edge: action.string("edge") == "right" ? "right" : "left") } label: {
                        content
                    }.buttonStyle(.plain)
                } else {
                    content
                }
            }
        }
    }

    private var gridHeader: some View {
        HStack(spacing: 4) {
            if headerQuery == nil { headerActionButtons("leading") }
            Text(monthTitle)
                .font(typographyFont("titleTypography", base: 14, weight: .semibold))
                .foregroundColor(typographyColor("titleTypography") ?? surfaceText ?? runtime.theme.textPrimary)
            Spacer()
            if !scoped {
                if toggleShown { modeToggle }
                pagerButton(systemName: "chevron.left", step: -1)
                pagerButton(systemName: "chevron.right", step: 1)
            }
            if headerQuery == nil { headerActionButtons("trailing") }
        }
    }

    private func pagerButton(systemName: String, step: Int, size: CGFloat = 14) -> some View {
        // Months go on for ever, and a job's pay cycles start and end.
        let isEnd = reportPeriod?.isCycle == true && cycle(step) == nil
        return Button {
            if let next = cycle(step) {
                show(next)
            } else if let reportPeriod, reportPeriod.mode != .thisMonth {
                setPeriod(reportPeriod.moved(step))
            } else {
                page(step)
            }
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(surfaceText ?? accentColor)
        .opacity(isEnd ? 0.35 : 1)
        .disabled(isEnd)
        .accessibilityLabel(step < 0 ? "Previous" : "Next")
    }

    private var modeToggle: some View {
        Button {
            withAnimation(.snappy) { displayMode = displayMode == "slim" ? "grid" : "slim" }
            UserDefaults.standard.set(displayMode, forKey: modePersistenceKey)
        } label: {
            Image(systemName: displayMode == "slim" ? "calendar" : "slider.horizontal.3")
                .font(.system(size: 14))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(surfaceText ?? accentColor)
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.calendar = CmsCalendar.current
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: anchor)
    }

    // MARK: - Week strip

    /// The week, on the pager (`pagedGrid`): the week before and after are
    /// drawn beside it and slide with the finger.
    private var weekStrip: some View {
        dayDetailsGrid
    }

    private func weekDays(around date: Date, cal: Calendar) -> [Date] {
        guard let interval = cal.dateInterval(of: .weekOfYear, for: date) else { return [] }
        let all = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: interval.start) }
        return showWeekends ? all : all.filter { !cal.isDateInWeekend($0) }
    }

    // MARK: - Month view (compact custom grid on the pager)

    /// Month view = the compact custom grid (user decision, after weighing
    /// the UICalendarView trade-off: the system control exposes no
    /// typography/density API, so web-scale density won) — on a paging
    /// scroll view, as the system control pages its months: the surface
    /// follows the finger and the neighbouring months are drawn beside it.
    /// CmsNativeMonthCalendar is kept unused should the system control return
    /// as a designer option.
    @ViewBuilder
    private var nativeMonthOrFallback: some View {
        gridHeader
        monthGrid
        // `showPredicateBar`; unset, only where a tap chooses a date (the web's `resolveShowPredicateBar`).
        if block.props.bool("showPredicateBar") ?? (CmsCalendarDayDetails.tapAction(block.props) != .details) {
            predicateSummary
        }
    }

    /// Caption articulating the active predicate — carries the meaning the
    /// native calendar can't paint (range spans, periods, no-filter).
    private var predicateSummary: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 12))
            Text(predicateDescription)
                .font(typographyFont("predicateTypography", base: 12, weight: .regular))
            Spacer(minLength: 0)
        }
        .foregroundColor(typographyColor("predicateTypography") ?? surfaceMuted ?? .secondary)
    }

    private var predicateDescription: String {
        let formatter = DateFormatter()
        formatter.calendar = CmsCalendar.current
        formatter.dateFormat = "d MMM yyyy"
        let op = operatorValue
        if op == .any { return op.label }
        if op.isPeriod {
            let bounds = CmsDatePredicate.boundsForRange(op, start: "")
            if let from = CmsDatePredicate.date(fromIso: bounds.from),
               let toExclusive = CmsDatePredicate.date(fromIso: bounds.to),
               let to = calendar.date(byAdding: .day, value: -1, to: toExclusive) {
                return "\(op.label) · \(formatter.string(from: from)) – \(formatter.string(from: to))"
            }
            return op.label
        }
        guard let start = selStart else { return "Pick a date" }
        if op == .between || isRangeMode {
            guard let end = selEnd else {
                return "From \(formatter.string(from: start)) — pick an end date"
            }
            return "\(formatter.string(from: min(start, end))) – \(formatter.string(from: max(start, end)))"
        }
        return "\(op.label) · \(formatter.string(from: start))"
    }

    // MARK: - Month grid

    private var monthGrid: some View {
        let weeks = monthWeeks(for: anchor, cal: calendar)
        let names = block.props.object("dayLabelTypography")
        return VStack(spacing: 6) {
            // Weekday header row stays put (the native control's labels
            // don't slide); only the weeks page.
            if let firstWeek = weeks.first {
                HStack(spacing: 6) {
                    ForEach(firstWeek, id: \.self) { day in
                        Text(reportPeriod == nil ? Self.weekdayLabel(day) : day.formatted(CmsCalendar.style.weekday(.abbreviated)))
                            .font(typographyFont("dayLabelTypography", base: 12, weight: .medium))
                            .kerning(CmsTypography.tracking(names) ?? 0.5)
                            .foregroundColor(typographyColor("dayLabelTypography") ?? surfaceMuted ?? .secondary)
                            .frame(maxWidth: .infinity, minHeight: CmsTypography.lineHeight(names, size: CmsTypography.size(names) ?? 12))
                    }
                }
            }
            dayDetailsGrid
        }
        .padding(CmsCss.insets(block.props.string("monthGridPadding")) ?? EdgeInsets())
    }

    // MARK: - Pages (the week or month shown and its neighbours)

    /// The grid's pages. On iOS a paging scroll view (`CmsCalendarPager`)
    /// holds the page before, the page shown and the page after, each fully
    /// drawn (days, fills, rings, markers, today, the selection) as one view,
    /// so a page's days and markers never part. The finger moves UIKit's
    /// scroll alone; the anchor changes once the scroll has come to rest.
    @ViewBuilder
    private var pagedGrid: some View {
        let cal = calendar
        let (look, deco) = decoratedGrid
        let marked = look.markers == nil && look.names == nil ? markedDays : []
        #if os(iOS)
        let common = pageSignatureBase
        let pages = (-1...1).map { offset -> CmsCalendarPager.Page in
            let date = CmsCalendarPaging.pageDate(anchor, offset: offset, months: monthView, calendar: cal)
            let key = CmsCalendarPaging.pageKey(date, months: monthView, calendar: cal)
            let weeks = monthView ? monthWeeks(for: date, cal: cal) : [weekDays(around: date, cal: cal)]
            return CmsCalendarPager.Page(
                key: key,
                signature: pageSignature(key: key, weeks: weeks, common: common, deco: deco, marked: marked),
                rows: weeks.count,
                // The runtime inside; the pager sets the calendar's environment around it.
                view: AnyView(page(date, weeks: weeks, look: look, deco: deco, marked: marked, cal: cal)
                    .environmentObject(runtime)))
        }
        // The page shown's size, measured by SwiftUI without drawing it (one
        // hidden row of cells, as many times as the page has weeks), grown
        // or shrunk as a swipe moves towards a page of other rows; the pager
        // draws over it.
        Group {
            if let grid = look.fixedGrid {
                Color.clear.frame(height: grid.height)
            } else {
                CmsCalendarGrowing(growth: growth) {
                    pageSizer(rows: pages[1].rows, look: look, cal: cal)
                }
            }
        }
        .overlay(alignment: .top) {
            CmsCalendarPager(pages: pages, request: pageRequest, maxRows: monthView ? 6 : 1,
                             padding: look.ringRoom, growth: look.fixedGrid == nil ? growth : nil,
                             live: liveResize, frameReader: usesDayPanel ? gridFrame : nil, onPage: settle)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        #else
        page(anchor, weeks: monthView ? monthWeeks(for: anchor, cal: cal) : [weekDays(around: anchor, cal: cal)],
             look: look, deco: deco, marked: marked, cal: cal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        #endif
    }

    /// One row of cells in their measuring form, hidden, standing for a page
    /// of `rows` rows. A fixed week, so it doesn't change as the pages do.
    private func pageSizer(rows: Int, look: CmsDayLook, cal: Calendar) -> some View {
        CmsRepeatedRowsLayout(rows: rows, spacing: 6, padding: look.ringRoom, growth: sizerGrowth) {
            HStack(spacing: 6) {
                ForEach(weekDays(around: Self.sizingWeek, cal: cal), id: \.self) { day in
                    dayCell(day, dimmed: false, compact: monthView, look: look, marked: [], cal: cal, sizing: true)
                }
            }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    /// Any week will do: every row is as tall.
    private static let sizingWeek = Date(timeIntervalSinceReferenceDate: 0)

    /// Told the row's step by the sizer, for the pager's growth.
    private var sizerGrowth: CmsCalendarGrowth? {
        #if os(iOS)
        growth
        #else
        nil
        #endif
    }

    /// What every page's drawing depends on besides its own days: the
    /// selection, today, the props (typography, colours, styles), the theme,
    /// light or dark, and the grid's width (`fit` sizes).
    private var pageSignatureBase: Int {
        var h = Hasher()
        h.combine(selStart)
        h.combine(selEnd)
        h.combine(operatorValue.rawValue)
        h.combine(CmsCalendarDecorations.dayKey(Date()))
        h.combine(CmsCalendarDecorations.dayKey(today))
        h.combine(gridWidth)
        h.combine(colorScheme == .dark)
        h.combine(String(describing: block.props))
        h.combine(String(describing: runtime.themeConfig))
        return h.finalize()
    }

    /// A page's signature: the base and its own days' decorations.
    private func pageSignature(key: String, weeks: [[Date]], common: Int, deco: [String: CmsCalendarDecorations.Day]?,
                               marked: Set<String>) -> Int {
        var h = Hasher()
        h.combine(key)
        h.combine(common)
        h.combine(weeks.count)
        for day in weeks.joined() {
            let dayKey = CmsCalendarDecorations.dayKey(day)
            h.combine(deco?[dayKey])
            h.combine(marked.contains(dayKey))
        }
        return h.finalize()
    }

    /// One page: a month's weeks or a week's days (`weeks`, its one week).
    @ViewBuilder
    private func page(_ date: Date, weeks: [[Date]], look: CmsDayLook, deco: [String: CmsCalendarDecorations.Day]?,
                      marked: Set<String>, cal: Calendar) -> some View {
        if monthView {
            let hideOutside = gridOptions.outsideDays == .hide
            let step = look.fixedGrid?.step(weeks.count)
            let look = step == nil ? look : look.spaced(for: step)
            VStack(spacing: step == nil && look.minimumDayHeight == nil ? 6 : 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 6) {
                        ForEach(week, id: \.self) { day in
                            let outside = !cal.isDate(day, equalTo: date, toGranularity: .month)
                            let custom = reportPeriod?.mode == .between
                            let hidden = custom ? !(reportPeriod.map { ($0.first...$0.last).contains(day) } ?? false)
                                                : outside && hideOutside
                            if hidden {
                                // `hide`: a blank cell, a day's size so a row of
                                // them (six rows) keeps a row's height; nothing
                                // drawn, loaded or tapped.
                                dayCell(day, dimmed: false, compact: true, look: look, marked: [], cal: cal, sizing: true)
                                    .hidden()
                                    .accessibilityHidden(true)
                            } else {
                                dayCell(day, dimmed: outside && !custom, compact: true, look: look,
                                        decoration: deco?[CmsCalendarDecorations.dayKey(day)], marked: marked, cal: cal)
                            }
                        }
                    }
                    .frame(height: step)
                }
            }
            .padding(.vertical, look.ringRoom)
        } else {
            HStack(spacing: 6) {
                ForEach(weeks.first ?? [], id: \.self) { day in
                    dayCell(day, dimmed: false, look: look, decoration: deco?[CmsCalendarDecorations.dayKey(day)],
                            marked: marked, cal: cal)
                }
            }
            .padding(.vertical, look.ringRoom)
        }
    }

    /// The header's arrows. On iOS the pager slides the page on and settles
    /// as a swipe does; elsewhere the anchor moves at once.
    private func page(_ step: Int) {
        #if os(iOS)
        pageRequest = CmsCalendarPager.Request(id: (pageRequest?.id ?? 0) + 1, step: step)
        #else
        settle(step)
        #endif
    }

    /// A selection calendar only moves the anchor. A report publishes its
    /// new interval once the pager settles (both swipes and arrow taps).
    private func settle(_ step: Int) {
        if let reportPeriod {
            if reportPeriod.mode == .thisMonth { setPeriod(reportPeriod.moved(step)) }
            return
        }
        let next = CmsCalendarPaging.pageDate(anchor, offset: step, months: monthView, calendar: calendar)
        #if os(iOS)
        anchor = next
        #else
        withAnimation(.snappy) { anchor = next }
        #endif
    }

    /// The month's weeks (`monthRows`, `outsideDays`), each the days shown.
    private func monthWeeks(for date: Date, cal: Calendar) -> [[Date]] {
        if let reportPeriod, reportPeriod.mode == .between {
            return reportPeriod.weeks.map { week in week.filter { showWeekends || !cal.isDateInWeekend($0) } }
        }
        return CmsCalendarPaging.weekStarts(ofMonth: date, calendar: cal, grid: gridOptions, showWeekends: showWeekends).map { start in
            let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
            return showWeekends ? days : days.filter { !cal.isDateInWeekend($0) }
        }
    }

    // MARK: - Day cell (shared by strip + month grid)

    /// The day styles, read once per render rather than once per cell.
    private var dayLook: CmsDayLook {
        let fill = dayFillConfig
        let markers = markerConfig
        let columns = CGFloat(showWeekends ? 7 : 5)
        let column = gridWidth > 0 ? (gridWidth - 6 * (columns - 1)) / columns : 38
        let side = CGFloat(CmsCalendarDecorations.shapeSide(fill?.size ?? .fit, columnWidth: Double(column)))
        let size = markers.map { CGFloat(CmsCalendarDecorations.markerSize($0, dotSize: Double(dotSize))) } ?? dotSize
        // Markers never widen a day: in a column too narrow for `max` of them
        // they are drawn smaller, down to three quarters (one scale for the
        // whole calendar), and a day shows fewer (`markerStack`).
        let metrics = markers.map { CmsCalendarDecorations.markerRowMetrics($0, size: Double(size)) }
        let fitWidth: Double
        switch markers?.placement {
        case .below?, .overlap?: fitWidth = gridWidth > 0 ? Double(column) : 0
        case .inside?: fitWidth = gridWidth > 0 ? Double(side) : 0
        case .corner?, nil: fitWidth = 0
        }
        let scale = CGFloat(metrics.map {
            CmsCalendarDecorations.markerScale(cellWidth: fitWidth, max: markers?.max ?? CmsCalendarDecorations.defaultMax, $0)
        } ?? 1)
        var look = CmsDayLook(
            fill: fill, ring: CmsCalendarDecorations.dayRing(block.props["dayRing"]), markers: markers,
            today: CmsCalendarDecorations.todayStyle(block.props["todayStyle"]),
            selection: CmsCalendarDecorations.selectionStyle(block.props["selectionStyle"]),
            side: side, markerSize: size * scale,
            markerDot: (markers.map { CGFloat(CmsCalendarDecorations.markerDot($0, size: Double(size))) } ?? dotSize) * scale,
            markerGap: (markers.map { CGFloat(CmsCalendarDecorations.markerGap($0, size: Double(size))) } ?? 2) * scale,
            request: CmsCalendarDecorations.imageRequestSize(Double(size)),
            markerMetrics: metrics?.scaled(Double(scale)),
            markerFitWidth: fitWidth,
            names: CmsCalendarDecorations.dayNames(block.props),
            narrowNames: column < 64)
        if monthView, reportPeriod?.mode != .between {
            look.fixedGrid = CmsCalendarPaging.FixedGrid(height: block.props.double("monthGridHeight"),
                                                         inset: look.ringRoom, minimumRow: look.minimumStep)
        } else if let height = customRange?.double("minimumDayHeight"), height.isFinite, height > 0 {
            // Let content grow when needed. A short range only occupies
            // its own weeks, and the entire row height is tappable.
            look.minimumDayHeight = max(look.minimumStep, CGFloat(height))
        }
        return look
    }

    private func dayCell(_ day: Date, dimmed: Bool, compact: Bool = false, look: CmsDayLook,
                         decoration: CmsCalendarDecorations.Day? = nil, marked: Set<String>, cal: Calendar,
                         sizing: Bool = false) -> some View {
        let selected = isSelected(day, cal: cal)
        let inRange = isInRange(day, cal: cal)
        let today = cal.isDateInToday(day)
        let style = look.fill?.style ?? .filled
        let dayColor = decoration?.fill.flatMap { runtime.color($0.color) }
        let solid: Color? = style == .filled ? dayColor : nil
        // Selection `auto`: a filled day keeps its colour and gains a ring
        // outside it; any other day is filled with the selection colour
        // (inside a ring day's own ring).
        let selectionRings: Bool
        let selectionFills: Bool
        switch look.selection {
        case .auto: selectionRings = selected && solid != nil; selectionFills = selected && solid == nil
        case .ring: selectionRings = selected; selectionFills = false
        case .fill: selectionRings = false; selectionFills = selected
        }
        let plainText: Color = dimmed
            ? (typographyColor("dateTypography") ?? surfaceMuted ?? Color.secondary).opacity(surfaceMuted == nil ? 0.5 : 1)
            : (typographyColor("dateTypography") ?? surfaceText ?? runtime.theme.textPrimary)
        let authoredText = look.fill?.textColor.flatMap { runtime.color($0) }
        let textColor: Color = selectionFills ? selectionContrast
            : solid.map { authoredText ?? CmsDayLook.autoText(on: $0) }
            ?? (style == .soft && dayColor != nil ? authoredText ?? plainText : plainText)
        var background: Color = .clear
        if selectionFills {
            background = selectionColor
        } else if let dayColor, style == .filled || style == .soft {
            let opacity = (style == .soft ? 0.2 : 1) * (decoration?.fill?.opacity ?? 1)
            background = dayColor.opacity(opacity)
        } else if inRange {
            background = selectionColor.opacity(0.25)
        } else if today && look.today == .fill {
            background = selectionColor.opacity(0.18)
        }
        let ringed: Color? = style == .ring ? dayColor : nil
        let tinted = dayColor != nil && (style == .filled || style == .soft)
        let todayRinged = today && !selected && (look.today == .ring || (look.today == .auto && !tinted))
        let border: Color = ringed ?? (todayRinged ? selectionColor : .clear)
        let ringColor: Color? = decoration?.ring.map { mark in
            mark.color == CmsCalendarDecorations.RingMark.neutral
                ? surfaceText ?? .primary
                : runtime.color(mark.color) ?? CmsCss.color(mark.color) ?? .primary
        }
        let markers = look.markers.map { markerRow(decoration, config: $0, look: look, sizing: sizing) }
        let placement = look.markers?.placement ?? .below
        let accessoryColor = look.markers?.accessoryColor.flatMap { runtime.color($0) }
        let shape = look.shape(outset: 0)

        let number = Text("\(cal.component(.day, from: day))")
            .font(dateFont(today: today))
            .foregroundColor(textColor)
        let face = VStack(spacing: 1) {
            number
            if placement == .inside, let markers { markers }
        }
        .frame(width: look.side, height: look.side)
        .background(shape.fill(background))
        .overlay(shape.strokeBorder(border, lineWidth: ringed == nil ? 1.5 : 2.5))
        .overlay(alignment: .bottom) {
            if style == .underline, let dayColor {
                Capsule().fill(dayColor)
                    .frame(width: look.side * 0.45, height: 3)
                    .padding(.bottom, look.side * 0.1)
            }
        }
        .overlay(alignment: .bottom) {
            // Today's `dot`, under the number.
            if today && look.today == .dot && !selectionFills {
                Circle().fill(selectionColor)
                    .frame(width: 4, height: 4)
                    .padding(.bottom, look.side * 0.12)
            }
        }
        .overlay {
            if let ringColor, let ring = look.ring {
                look.shape(outset: look.ringOutset)
                    .strokeBorder(ringColor, lineWidth: CGFloat(ring.width))
                    .padding(CGFloat(ring.inset(side: Double(look.side))))
            }
        }
        .overlay {
            if selectionRings {
                look.shape(outset: look.selectionOutset)
                    .strokeBorder(selectionColor, lineWidth: 2)
                    .padding(-look.selectionOutset)
            }
        }
        .overlay(alignment: placement == .corner ? .topTrailing : .bottom) {
            if let markers, placement == .overlap {
                markers.offset(y: look.markerSize / 2)
                if let icon = decoration?.accessoryIcon {
                    Image(systemName: CmsNavIcon.symbol(for: icon) ?? icon)
                        .resizable().scaledToFit()
                        .foregroundColor(accessoryColor ?? surfaceText ?? runtime.theme.primary)
                        .frame(width: look.markerSize,
                               height: decoration?.hasMarkers == true ? look.accessorySize : look.markerSize)
                        .offset(y: decoration?.hasMarkers == true
                                ? look.markerSize / 2 + 1 + look.accessorySize : look.markerSize / 2)
                        .accessibilityHidden(true)
                }
            } else if let markers, placement == .corner {
                markers.offset(x: look.markerSize / 2 - look.cornerInset, y: look.cornerInset - look.markerSize / 2)
            }
        }
        .padding(look.ringOutset)
        .opacity(dimmed && (dayColor != nil || ringColor != nil) ? 0.45 : 1)

        return Button {
            tapped(day)
        } label: {
            VStack(spacing: compact ? 2 : 4) {
                if !compact {
                    Text(Self.weekdayLabel(day))
                        .font(typographyFont("dayLabelTypography", base: 12, weight: .medium))
                        .kerning(0.5)
                        .foregroundColor(typographyColor("dayLabelTypography") ?? surfaceMuted ?? .secondary)
                }
                face
                if let markers {
                    // Clear of a selection ring drawn outside a day ring.
                    if placement == .below { markers.padding(.top, look.ring == nil ? 0 : 2) }
                    // Room under a row whose markers hang below the shape.
                    if placement == .overlap {
                        Color.clear.frame(height: max(0, look.markerSize / 2 + look.accessoryRoom - look.ringOutset))
                    }
                } else if look.names == nil {
                    Circle()
                        .fill(marked.contains(CmsCalendarDecorations.dayKey(day)) ? selectionColor : Color.clear)
                        .frame(width: dotSize, height: dotSize)
                }
                if look.names != nil { dayNames(decoration, look: look, dimmed: dimmed) }
            }
            // Every day its column's share, whatever it draws: nothing in a
            // day widens it or the grid.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: look.minimumDayHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.spokenDay.string(from: day))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(([look.markers?.labelColumn == nil ? "" : decoration?.markerDescription ?? ""]
            + (decoration?.ring?.labels ?? []) + (decoration?.spokenNames ?? [])).filter { !$0.isEmpty }.joined(separator: ", "))
        .modifier(CmsCalendarHoldToAdd(enabled: !sizing && (!scoped || selected) && block.props.object("dayDetails")?.bool("holdToAdd") == true) {
            guard let add = dayDetailsConfig?.add else { return }
            openDayForm(add.form, day: CmsCalendarDecorations.dayKey(day))
        })
        .disabled(scoped && !selected)
        .cmsInspectorID("Cms.simpleCalendar.day")
    }

    /// What is on a day, written under its number in the room every day keeps for it: on a phone small and cut off, as the
    /// system's own calendar has it.
    private func dayNames(_ decoration: CmsCalendarDecorations.Day?, look: CmsDayLook, dimmed: Bool) -> some View {
        let narrow = look.narrowNames
        let font = runtime.theme.font(exactly: narrow ? 9.5 : 11.5, weight: .regular)
        return VStack(spacing: look.nameGap) {
            ForEach(Array((decoration?.names ?? []).enumerated()), id: \.offset) { _, name in
                let colour = name.color.flatMap { runtime.color($0) } ?? selectionColor
                Text(name.text)
                    .font(font)
                    .foregroundColor(surfaceText ?? runtime.theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: narrow, vertical: false)
                    .padding(.leading, narrow ? 4 : 8)
                    .padding(.trailing, narrow ? 0 : 4)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .frame(height: look.nameLine)
                    .clipped()
                    .background(colour.opacity(0.14), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(alignment: .leading) {
                        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, style: .continuous)
                            .fill(colour)
                            .frame(width: narrow ? 2 : 3)
                    }
            }
            if let more = decoration?.moreNames, more > 0 {
                Text(narrow ? "+\(more)" : "+\(more) more")
                    .font(font.weight(.semibold))
                    .foregroundColor(surfaceMuted ?? .secondary)
                    .lineLimit(1)
                    .padding(.leading, narrow ? 4 : 8)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .frame(height: look.nameLine)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: look.namesHeight, alignment: .top)
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityHidden(true)
    }

    /// Single-letter day label ("M T W…"), the web's `EEEEE` format.
    private static func weekdayLabel(_ day: Date) -> String {
        weekdayFormatter.string(from: day)
    }

    /// A day as it is said: "Thursday 24 December", in the reader's own order.
    private static let spokenDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = CmsCalendar.current
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()

    /// One formatter for every label (a page draws up to 42 cells).
    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = CmsCalendar.current
        formatter.dateFormat = "EEEEE"
        return formatter
    }()

    // MARK: - Slim predicate row (native Menu + DatePicker, not a web mimic)

    private var slimRow: some View {
        HStack(spacing: 10) {
            RipulMenu { MenuIcons {
                ForEach(CmsRangePredicateOperator.menuOrder, id: \.rawValue) { op in
                    Button {
                        setOperator(op)
                    } label: {
                        if op == operatorValue {
                            Label(op.label, systemImage: "checkmark")
                        } else {
                            Text(op.label)
                        }
                    }
                }
            }} label: {
                HStack(spacing: 4) {
                    Text(operatorValue.label)
                        .font(typographyFont("predicateTypography", base: 14, weight: .regular))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11))
                }
                .foregroundColor(typographyColor("predicateTypography") ?? runtime.theme.textPrimary)
                .padding(.horizontal, lozengeFill == nil ? 0 : 10)
                .frame(minHeight: 32)
                .background {
                    if let fill = lozengeFill {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill)
                    }
                }
                .overlay {
                    if let border = lozengeBorder {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(border)
                    }
                }
            }

            Spacer(minLength: 0)

            if operatorValue.needsDate {
                dateChip(.start, value: selStart, placeholder: operatorValue == .between ? "Start date" : "Pick a date")
                if operatorValue == .between {
                    Text("and")
                        .font(typographyFont("predicateTypography", base: 13, weight: .regular))
                        .foregroundColor(typographyColor("predicateTypography") ?? .secondary)
                    dateChip(.end, value: selEnd, placeholder: "End date")
                }
            }

            if toggleShown { modeToggle }
        }
        .modifier(DateChipPickerPresenter(target: $dateChipTarget) { target in
            dateChipPicker(target)
        })
    }

    // MARK: - Slim date chips (twin of the web's DateDropdown)

    /// The web chip: bordered box on the PORTAL paper colour, `MMM d, yyyy`
    /// in dateDropdownTypography (else text.primary; placeholder disabled),
    /// chevron following the text colour. A compact DatePicker can't take
    /// any of that styling, so the chip is drawn and the tap opens the
    /// native graphical picker — a quick-selection popover per doctrine.
    fileprivate enum DateChipTarget: String, Identifiable {
        case start, end
        var id: String { rawValue }
    }

    /// The block's pill colours (`lozengeBackground` / `lozengeBorderColor`,
    /// SimpleCalendarBlock's LozengeColors): a slim row on a coloured band
    /// draws translucent pills so its light text reads.
    private var lozengeFill: Color? { runtime.color(block.props.string("lozengeBackground")) }
    private var lozengeBorder: Color? { runtime.color(block.props.string("lozengeBorderColor")) }

    private func dateChip(_ target: DateChipTarget, value: Date?, placeholder: String) -> some View {
        let typo = block.props.object("dateDropdownTypography")
        let authored = runtime.color(typo?.string("color"))
        let textColor = authored ?? (value != nil ? runtime.theme.textPrimary : runtime.theme.textSecondary)
        let font = runtime.theme.font(exactly: CmsTypography.size(typo) ?? 14,
                                      weight: CmsTypography.weight(typo) ?? .regular)
        let formatter = DateFormatter()
        formatter.calendar = CmsCalendar.current
        // Phones drop this year's year, as the web's short chips do.
        let thisYear = value.map { calendar.component(.year, from: $0) == calendar.component(.year, from: Date()) } ?? false
        formatter.dateFormat = thisYear ? "MMM d" : "MMM d, yyyy"
        return Button {
            dateChipTarget = target
        } label: {
            HStack(spacing: 4) {
                Text(value.map { formatter.string(from: $0) } ?? placeholder)
                    .font(font)
                    .foregroundColor(textColor)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11))
                    .foregroundColor(textColor)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(lozengeFill ?? runtime.theme.paper)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(lozengeBorder ?? runtime.theme.divider)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Graphical date picker for a chip; picking a date dismisses it (the
    /// web popover closes on pick too). Kept to the picker's natural size —
    /// it presents as an anchored popover card, not a half-screen sheet.
    private func dateChipPicker(_ target: DateChipTarget) -> some View {
        let base = target == .start ? startBinding : endBinding
        let binding = Binding<Date>(
            get: { base.wrappedValue },
            set: { newValue in
                base.wrappedValue = newValue
                dateChipTarget = nil
            }
        )
        return DatePicker("", selection: binding, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding(12)
            .frame(width: 320)
    }

    private var startBinding: Binding<Date> {
        Binding(
            get: { selStart ?? calendar.startOfDay(for: Date()) },
            set: { newValue in
                selStart = calendar.startOfDay(for: newValue)
                publishSelection()
            }
        )
    }

    private var endBinding: Binding<Date> {
        Binding(
            get: { selEnd ?? selStart ?? calendar.startOfDay(for: Date()) },
            set: { newValue in
                selEnd = calendar.startOfDay(for: newValue)
                publishSelection()
            }
        )
    }

    private func setOperator(_ op: CmsRangePredicateOperator) {
        operatorValue = op
        if op != .between { selEnd = nil }
        publishSelection()
    }

    // MARK: - Indicator dots

    /// Days with rows (active period + any cached adjacent pager periods), by local day key.
    private var calendarDisplayRows: [[String: CmsJSON]] {
        let active: [[String: CmsJSON]]
        if case .ok(let result) = runtime.state(for: querySlug) {
            active = result.rows
        } else {
            active = []
        }
        let adjacent = runtime.adjacentCachedRows(for: querySlug)
        return adjacent.isEmpty ? active : active + adjacent
    }

    /// Days with rows, by local day key. A datetime counts on its local
    /// day, as on the web (CmsCalendarDecorations.localDayKey).
    private var markedDays: Set<String> {
        guard !dateColumn.isEmpty else { return [] }
        let rows = calendarDisplayRows
        guard !rows.isEmpty else { return [] }
        return Set(rows.compactMap { CmsCalendarDecorations.localDayKey($0[dateColumn]) })
    }

    // MARK: - Day decorations (dayFill, dayRing, markers, legend)

    private var dayFillConfig: CmsCalendarDecorations.DayFill? { CmsCalendarDecorations.dayFill(block.props["dayFill"]) }
    private var customRange: [String: CmsJSON]? { reportPeriod?.customRange(in: report) }
    private var markerConfig: CmsCalendarDecorations.Markers? {
        CmsCalendarDecorations.markers(customRange?["markers"]) ?? CmsCalendarDecorations.markers(block.props["markers"])
    }

    private var decoratedGrid: (CmsDayLook, [String: CmsCalendarDecorations.Day]?) {
        let look = dayLook
        let days = decorations(look)
        if look.fixedGrid == nil, days?.values.contains(where: { $0.accessoryIcon != nil && $0.hasMarkers }) == true {
            return (look.spaced(for: nil), days)
        }
        return (look, days)
    }

    /// Each day's shape, ring, markers and names, or nil when the block has none of them.
    private func decorations(_ look: CmsDayLook) -> [String: CmsCalendarDecorations.Day]? {
        guard look.fill != nil || look.markers != nil || look.ring != nil || look.names != nil, !dateColumn.isEmpty else { return nil }
        let rows = calendarDisplayRows
        guard !rows.isEmpty else { return nil }
        return CmsCalendarDecorations.decorate(rows: rows, dateColumn: dateColumn, fill: look.fill,
                                               markers: look.markers, ring: look.ring, names: look.names)
    }

    /// One marker per key (an image, else its fallback), then the overflow.
    /// Fixed height so empty days don't move the grid. A negative gap stacks
    /// the markers like coins, each drawn over the one before it; the overflow
    /// keeps its own space after them.
    @ViewBuilder
    private func markerRow(_ decoration: CmsCalendarDecorations.Day?, config: CmsCalendarDecorations.Markers,
                           look: CmsDayLook, sizing: Bool = false) -> some View {
        if sizing {
            // Measuring only: the row's height, nothing to load.
            Color.clear.frame(width: 1, height: look.markerSize)
        } else {
            markerStack(decoration, config: config, look: look)
        }
    }

    private func markerStack(_ decoration: CmsCalendarDecorations.Day?, config: CmsCalendarDecorations.Markers,
                             look: CmsDayLook? = nil) -> some View {
        let size = look?.markerSize ?? CGFloat(CmsCalendarDecorations.markerSize(config, dotSize: Double(dotSize)))
        let markerGap = look?.markerGap ?? CGFloat(CmsCalendarDecorations.markerGap(config, size: Double(size)))
        let dot = look?.markerDot ?? CGFloat(CmsCalendarDecorations.markerDot(config, size: Double(size)))
        // Dates fit the count inside a column. A title adds it after its visible icons.
        let all = decoration?.markers ?? []
        let total = all.count + (decoration?.overflow ?? 0)
        let shown = look?.markerMetrics.map {
            CmsCalendarDecorations.markersShown(count: total, max: all.count, cellWidth: look?.markerFitWidth ?? 0, $0)
        } ?? all.count
        let markers = Array(all.prefix(shown))
        let overflow = total - markers.count
        let overflowColor = surfaceMuted ?? Color.secondary
        let border = config.usesImages ? config.border.map { (CGFloat($0.width), runtime.color($0.color) ?? .clear) } : nil
        let imageBackground = config.imageBackground.flatMap { runtime.color($0) }
        // A count badge is part of the stack. Text after a stack has a 2 pt gap.
        let gap: CGFloat = config.overflow != .badge && markerGap < 0 ? 2 : markerGap
        return HStack(spacing: gap) {
            if !markers.isEmpty {
                HStack(spacing: markerGap) {
                    ForEach(markers, id: \.key) { marker in
                        CmsMarkerView(
                            candidates: marker.images,
                            color: runtime.color(marker.color) ?? CmsCss.color(marker.color) ?? selectionColor,
                            size: size, request: look?.request ?? CmsCalendarDecorations.imageRequestSize(Double(size)),
                            cache: marker.images.isEmpty ? nil : CmsMarkerImageCache.forPage(runtime),
                            fallback: markerFallback(config, marker: marker, dot: dot),
                            background: imageBackground,
                            paper: runtime.theme.paper,
                            holdWhileLoading: config.look == .images,
                            rounded: config.imageShape == .rounded,
                            border: border,
                            letterFace: runtime.theme.bodyFace
                        )
                    }
                }
            }
            if config.overflow == .badge, overflow > 0 {
                Text("+\(overflow)")
                    .font(runtime.theme.font(exactly: size * 0.58, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                    .foregroundColor(config.overflowColor.flatMap { runtime.color($0) } ?? runtime.theme.primary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(imageBackground ?? runtime.theme.paper)
                        .padding(-(border?.0 ?? 0)))
            } else if let text = CmsCalendarDecorations.overflowText(overflow, config.overflow) {
                // The fit rule's fonts: "+" from the dot (the size of a dot, as
                // the web and WAC draw it), "+n" from the marker's size.
                let font = look?.markerMetrics.map { CGFloat(CmsCalendarDecorations.overflowFont($0)) }
                    ?? max(9, (size * 0.8).rounded())
                Text(text)
                    .font(runtime.theme.font(exactly: font, weight: config.overflow == .plus ? .heavy : .medium))
                    .foregroundColor(overflowColor)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(height: size)
        .accessibilityHidden(true)
    }

    /// What a marker draws without an image (the web's rule too). `auto` and
    /// `dots` keep the dot they always drew; `images` takes `imageFallback`.
    private func markerFallback(_ config: CmsCalendarDecorations.Markers, marker: CmsCalendarDecorations.DayMarker,
                                dot: CGFloat) -> CmsMarkerView.Fallback {
        // The row's icon (`iconColumn`): a badge, whatever the look (dots carry none).
        if let icon = marker.icon { return .icon(icon) }
        guard config.look == .images else { return .dot(dot) }
        switch config.imageFallback {
        case .dot: return .disc
        case .initial: return .initial(CmsCalendarDecorations.markerInitial(marker.label))
        case .placeholder:
            // `imageBackground`, else the web's disabled fill (12% of the text colour).
            return .placeholder(config.imageBackground.flatMap { runtime.color($0) } ?? Color.primary.opacity(0.12))
        }
    }

    /// The key to the day shapes' and rings' colours, under the calendar.
    @ViewBuilder
    private var legend: some View {
        let fill = dayFillConfig
        let ring = CmsCalendarDecorations.dayRing(block.props["dayRing"])
        let fills = (fill?.values ?? []).filter { $0.label != nil }
        let rings = (ring?.values ?? []).filter { $0.label != nil }
        if block.props.bool("legend") == true, !fills.isEmpty || !rings.isEmpty {
            CmsStepFlowLayout(spacing: 12) {
                ForEach(fills, id: \.value) { v in
                    legendItem(v, sample: legendSample(runtime.color(v.color) ?? .clear, style: fill?.style ?? .filled))
                }
                ForEach(rings, id: \.value) { v in
                    legendItem(v, sample: Circle().strokeBorder(runtime.color(v.color) ?? .clear, lineWidth: 2).frame(width: 10, height: 10))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func legendItem(_ v: CmsCalendarDecorations.FillValue, sample: some View) -> some View {
        HStack(spacing: 4) {
            sample
            Text(v.label ?? "")
                .font(runtime.theme.font(exactly: 12, weight: .regular))
                .foregroundColor(surfaceMuted ?? .secondary)
        }
    }

    @ViewBuilder
    private func legendSample(_ c: Color, style: CmsCalendarDecorations.FillStyle) -> some View {
        switch style {
        case .ring: Circle().strokeBorder(c, lineWidth: 2).frame(width: 10, height: 10)
        case .soft: Circle().fill(c.opacity(0.35)).frame(width: 10, height: 10)
        case .underline: Capsule().fill(c).frame(width: 10, height: 3).frame(height: 10)
        case .filled, .none: Circle().fill(c).frame(width: 10, height: 10)
        }
    }

    // MARK: - Selection

    private func isSelected(_ day: Date, cal: Calendar) -> Bool {
        if let s = selStart, cal.isDate(day, inSameDayAs: s) { return true }
        if let e = selEnd, cal.isDate(day, inSameDayAs: e) { return true }
        return false
    }

    private func isInRange(_ day: Date, cal: Calendar) -> Bool {
        guard let s = selStart, let e = selEnd else { return false }
        let d = cal.startOfDay(for: day)
        return d > cal.startOfDay(for: s) && d < cal.startOfDay(for: e)
    }

    // MARK: - A day's details (`onDayTap`, `dayDetails`)

    /// The open details' day.
    struct DetailsDay: Identifiable, Equatable {
        /// Its day key (yyyy-MM-dd): the add form's `{day}`.
        let id: String
        let day: Date
    }

    private var usesDayPanel: Bool {
        #if os(iOS)
        dayDetailsConfig?.tiles != nil
        #else
        false
        #endif
    }

    private var dayDetailsConfig: CmsCalendarDayDetails.Config? {
        CmsCalendarDayDetails.Config(block.props["dayDetails"])
    }

    /// A day's rows: the calendar's own query, or the details' own, by the
    /// same local day the decorations use.
    private func detailsRows(for day: Date, config: CmsCalendarDayDetails.Config) -> [[String: CmsJSON]] {
        let slug = config.querySlug ?? querySlug
        let column = config.dateColumn ?? dateColumn
        guard !column.isEmpty, case .ok(let result) = runtime.state(for: slug) else { return [] }
        let key = CmsCalendarDecorations.dayKey(day)
        return result.rows.filter { CmsCalendarDecorations.localDayKey($0[column]) == key }
    }

    /// A day's tap: it selects the day, opens its details, or both (`onDayTap`).
    private func tapped(_ day: Date) {
        let config = dayDetailsConfig
        if customRange?.string("onDayTap") == "add", let add = config?.add {
            openDayForm(add.form, day: CmsCalendarDecorations.dayKey(day))
            return
        }
        let rows = config.map { detailsRows(for: day, config: $0).count } ?? 0
        let outcome = CmsCalendarDayDetails.outcome(CmsCalendarDayDetails.tapAction(block.props), details: config, rows: rows)
        if !scoped && outcome.select { select(day) }
        guard outcome.open else { return }
        setDetails(DetailsDay(id: CmsCalendarDecorations.dayKey(day), day: day))
    }

    private func setDetails(_ item: DetailsDay?) {
        guard usesDayPanel else { detailsDay = item; return }
        #if os(iOS)
        if let panelHost {
            if let item {
                panelHost.wrappedValue = CmsCalendarPanelRequest(owner: panelOwner, view: AnyView(dayPanel(item)))
            } else if panelHost.wrappedValue?.owner == panelOwner {
                panelHost.wrappedValue = nil
            }
            return
        }
        // Where no page holds it, on a phone in Sites: over that phone.
        if let layer = runtime.phoneLayer {
            if let item {
                layer.show(.init(id: panelOwner, slides: false, view: AnyView(dayPanel(item).environmentObject(runtime)), close: { setDetails(nil) }))
            } else {
                layer.take(panelOwner)
                let action = afterDetails
                afterDetails = nil
                action?()
            }
            return
        }
        #endif
        // The panel animates from the date. Its transparent host never slides.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { detailsDay = item }
    }

    #if os(iOS)
    private func dayPanel(_ item: DetailsDay) -> some View {
        // Measure the presenting grid, not a neighbouring page retained by the pager.
        let pager = scoped || reportPeriod?.mode == .between ? nil : gridFrame.frame
        let cell = CmsCalendarDayDetails.panelAnchor(cell: detailsAnchor(for: item.day), pager: pager, gridOrigin: gridOrigin)
        return CmsCalendarDayPanel(cell: cell, isOnGlass: pager != nil && gridFrame.isOnGlass, options: dayDetailsConfig?.popover ?? .init(), dismiss: { setDetails(nil) }) {
            detailsContent(item)
        }
    }
    #endif

    @ViewBuilder
    private var dayDetailsGrid: some View {
        let grid = Group {
            if scoped || reportPeriod?.mode == .between {
                let (look, deco) = decoratedGrid
                page(anchor, weeks: monthWeeks(for: anchor, cal: calendar), look: look,
                     deco: deco, marked: look.markers == nil && look.names == nil ? markedDays : [], cal: calendar)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            } else {
                pagedGrid
            }
        }
        #if os(iOS)
        if usesDayPanel {
            grid
                .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: {
                    gridOrigin = $0
                }
                .onDisappear {
                    if panelHost?.wrappedValue?.owner == panelOwner { panelHost?.wrappedValue = nil }
                }
                // real-screen-ok: a phone in Sites is asked for its own first, where the day is opened
                .fullScreenCover(item: $detailsDay, onDismiss: {
                    let action = afterDetails
                    afterDetails = nil
                    action?()
                }) { item in
                    dayPanel(item).cmsSeeThroughCover()
                }
        } else {
            detailsPopover(grid)
        }
        #else
        detailsPopover(grid)
        #endif
    }

    private func detailsPopover<V: View>(_ grid: V) -> some View {
        let rect = detailsDay.map { detailsAnchor(for: $0.day) } ?? .zero
        return grid.cmsPopover(item: $detailsDay, from: rect) { item in
            detailsContent(item)
        }
    }

    /// The open day's cell, in the grid's own points: its column and week.
    private func detailsAnchor(for day: Date) -> CGRect {
        let cal = calendar
        let columns = CGFloat(showWeekends ? 7 : 5)
        let width = gridWidth > 0 ? (gridWidth - 6 * (columns - 1)) / columns : 38
        let weeks = monthView ? monthWeeks(for: anchor, cal: cal) : [weekDays(around: anchor, cal: cal)]
        #if os(iOS)
        let measured = growth.rowStep > 0 ? growth.rowStep : 50
        #else
        let measured: CGFloat = 50
        #endif
        let look = dayLook
        let step = look.fixedGrid?.step(weeks.count) ?? measured
        for (r, week) in weeks.enumerated() {
            if let c = week.firstIndex(where: { cal.isDate($0, inSameDayAs: day) }) {
                return CGRect(x: CGFloat(c) * (width + 6), y: look.ringRoom + CGFloat(r) * step,
                              width: width, height: look.fixedGrid == nil ? max(1, step - 6) : step)
            }
        }
        return CGRect(x: 0, y: 0, width: max(1, gridWidth), height: step)
    }

    @ViewBuilder
    private func detailsContent(_ item: DetailsDay) -> some View {
        if let config = dayDetailsConfig {
            let rows = detailsRows(for: item.day, config: config)
            CmsCalendarDayDetailsView(
                title: CmsCalendarDayDetails.title(config.title, count: rows.count) { pattern in
                    let formatter = DateFormatter()
                    formatter.calendar = CmsCalendar.current
                    formatter.dateFormat = pattern
                    return formatter.string(from: item.day)
                },
                rows: rows,
                config: config,
                style: CmsResolvedListStyle(config: runtime.themeConfig, block: config.listStyle, theme: runtime.theme),
                tint: runtime.theme.primary,
                accessory: dayLook.markers.flatMap { marks in
                    marks.accessoryIconColumn.map { ($0, marks.accessoryColor.flatMap { runtime.color($0) } ?? runtime.theme.primary) }
                },
                onRow: config.rowTap.map { tap in { row in closeDetails { openDetailsRow(row, tap: tap, config: config) } } },
                onAdd: config.add.map { add in {
                    closeDetails { openDayForm(add.form, day: item.id) }
                } }
            )
            .environmentObject(runtime)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func openDayForm(_ form: CmsRowFormSpec, day: String) {
        var request = CmsRecordFormRequest(spec: form, row: ["day": .string(day)])
        if let choice = customRange?.object("initialChoice") {
            var summary: [String: CmsJSON]?
            if let query = report?.string("titleQuery"), case .ok(let result) = runtime.state(for: query) {
                summary = result.rows.first
            }
            request.initialChoice = .init(choice, summary: summary)
        }
        detailsForm = request
    }

    /// Close the panel before opening a form or a new page.
    private func closeDetails(then action: @escaping () -> Void) {
        #if os(iOS)
        if usesDayPanel, let panelHost {
            guard panelHost.wrappedValue?.owner == panelOwner else { return }
            panelHost.wrappedValue = nil
            action()
            return
        }
        #endif
        afterDetails = action
        setDetails(nil)
    }

    /// A details row's tap: its record's form, or a page with the row (and
    /// the params) as its query's selection, as a card's open does.
    private func openDetailsRow(_ row: [String: CmsJSON], tap: CmsCalendarDayDetails.RowTap, config: CmsCalendarDayDetails.Config) {
        switch tap {
        case .form(let spec):
            if let offline = CmsRecordFormRequest.offlineQueuedItem(from: row, runtime: runtime) {
                detailsForm = offline
                return
            }
            guard spec.applies(to: row) else {
                if let message = spec.unavailableMessage(for: row) { runtime.showNotice(message) }
                return
            }
            detailsForm = .opening(spec, row: row, runtime: runtime)
        case .page(let page, let params):
            var selected = row
            for (name, template) in params {
                let trimmed = template.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
                   trimmed.dropFirst().dropLast().allSatisfy({ $0 != "{" && $0 != "}" && $0 != "|" }) {
                    selected[name] = row[String(trimmed.dropFirst().dropLast())] ?? .null
                } else {
                    selected[name] = .string(CmsFormText.fill(template) { n, _ in row[n].map { CmsCards.text($0) } ?? "" })
                }
            }
            runtime.setSelectedRows(config.querySlug ?? querySlug, rows: [selected])
            runtime.navigate(toPage: page)
        }
    }

    /// Grid tap. Range mode implies `between` (start pick then end pick);
    /// single mode implies the current single-date operator (default `eq`).
    private func select(_ day: Date) {
        // A swipe never reaches here: the pager's scroll cancels the day's touch.
        if isRangeMode {
            operatorValue = .between
        } else if operatorValue == .between || !operatorValue.needsDate {
            operatorValue = .eq
        }
        (selStart, selEnd) = Self.pick(day, start: selStart, end: selEnd, range: isRangeMode, calendar: calendar)
        publishSelection()
    }

    /// A tap's new selection, twin of the web's handleDayClick. Single: the
    /// tapped day, or nothing when it was already the pick. Range: a first tap
    /// starts it, a second completes it (either order), tapping the open start
    /// again clears it, and a tap on a complete range starts a new one. With
    /// nothing picked the block publishes no row, so a list it filters shows
    /// everything again.
    static func pick(_ day: Date, start: Date?, end: Date?, range: Bool, calendar: Calendar) -> (Date?, Date?) {
        let d = calendar.startOfDay(for: day)
        guard range else {
            if let s = start, calendar.isDate(s, inSameDayAs: d) { return (nil, nil) }
            return (d, nil)
        }
        guard let s = start.map({ calendar.startOfDay(for: $0) }) else { return (d, nil) }
        guard end == nil else { return (d, nil) }
        if d == s { return (nil, nil) }
        return d < s ? (d, s) : (s, d)
    }

    private func applyDefaultSelection() {
        guard selStart == nil else { return }
        let now = Date()
        switch block.props.string("defaultSelection") ?? "none" {
        case "today":
            selStart = calendar.startOfDay(for: now)
        case "firstOfMonth":
            selStart = calendar.dateInterval(of: .month, for: now)?.start
            // Range mode: the month's last day as the end, so the default is
            // a full month that fires at once (SimpleCalendarBlock initialEnd).
            if (block.props.string("selectionMode") ?? "single") != "single",
               let interval = calendar.dateInterval(of: .month, for: now) {
                selEnd = calendar.date(byAdding: .day, value: -1, to: interval.end).map { calendar.startOfDay(for: $0) }
            }
        case "lastOfMonth":
            if let interval = calendar.dateInterval(of: .month, for: now) {
                selStart = calendar.date(byAdding: .day, value: -1, to: interval.end).map { calendar.startOfDay(for: $0) }
            }
        case "startOfYear":
            selStart = calendar.dateInterval(of: .year, for: now)?.start
        default:
            break
        }
        publishSelection()
    }

    // MARK: - Output row (exact mirror of the web block's outputRow)

    /// When `parameterId` is set, the block also writes the shared Parameter
    /// (datePredicate kind: operator + start/end) so subscribed queries
    /// re-resolve through the kind's projections — twin of the web's
    /// useParameter write path. The private output row is published either way.
    private func writeParameterIfBound() {
        guard let parameterId else { return }
        let value: CmsJSON = .object([
            "operator": .string(operatorValue.rawValue),
            "start": selStart.map { .string(CmsDatePredicate.iso($0)) } ?? .null,
            "end": selEnd.map { .string(CmsDatePredicate.iso($0)) } ?? .null,
        ])
        runtime.setParameter(parameterId, value: value)
    }

    private func publishSelection() {
        writeParameterIfBound()
        let slug = block.slug ?? block.id
        let op = operatorValue

        // 'any' = no filter: open range regardless of selection.
        if op == .any {
            publishRow(slug: slug, date: "", start: "", end: "",
                       bounds: CmsDateBounds(from: CmsDatePredicate.dateMin, to: CmsDatePredicate.dateMax), op: op)
            return
        }
        // Relative periods resolve from today — no pick needed.
        if op.isPeriod {
            let bounds = CmsDatePredicate.boundsForRange(op, start: "")
            publishRow(slug: slug, date: "", start: bounds.from, end: bounds.to, bounds: bounds, op: op)
            return
        }
        // Waiting for a date pick — publish nothing (web emits null).
        guard let s = selStart else {
            runtime.setSelectedRows(slug, rows: [])
            return
        }
        let useRange = op == .between && selEnd != nil
        let a = s
        let b = useRange ? selEnd! : s
        let lo = min(a, b)
        let hi = max(a, b)
        let loIso = CmsDatePredicate.iso(lo)
        let hiIso = CmsDatePredicate.iso(hi)
        let bounds = CmsDatePredicate.boundsForRange(op, start: loIso, end: useRange ? hiIso : nil)
        publishRow(slug: slug, date: useRange ? "" : loIso, start: loIso, end: hiIso, bounds: bounds, op: op)
    }

    private func publishRow(slug: String, date: String, start: String, end: String, bounds: CmsDateBounds, op: CmsRangePredicateOperator) {
        let row: [String: CmsJSON] = [
            "date": .string(date),
            "date_start": .string(start),
            "date_end": .string(end),
            "from": .string(bounds.from),
            "to": .string(bounds.to),
            "operator": .string(op.rawValue),
        ]
        runtime.setSelectedRows(slug, rows: [row])
    }
}

/// The day styles resolved for one render of the grid: the props parsed once
/// and the sizes every cell shares.
struct CmsDayLook {
    var fill: CmsCalendarDecorations.DayFill?
    var ring: CmsCalendarDecorations.DayRing?
    var markers: CmsCalendarDecorations.Markers?
    var today: CmsCalendarDecorations.TodayStyle
    var selection: CmsCalendarDecorations.SelectionStyle
    /// The day shape's side.
    var side: CGFloat
    var markerSize: CGFloat
    var markerDot: CGFloat
    /// Between markers, stopped at half a marker; negative overlaps them.
    var markerGap: CGFloat
    var request: Int
    /// The markers as the shared fit rule measures them, at the scale drawn
    /// (`markerSize`, `markerGap` and `markerDot` are already at it).
    var markerMetrics: CmsCalendarDecorations.MarkerRowMetrics? = nil
    /// The width a day's markers fit in: its column (below, overlapping),
    /// its shape (inside); 0 for a corner badge or before the grid is measured.
    var markerFitWidth: Double = 0
    var fixedGrid: CmsCalendarPaging.FixedGrid?
    var minimumDayHeight: CGFloat?
    var accessoryRoom: CGFloat = 0
    var accessorySize: CGFloat { min(markerSize, max(0, accessoryRoom - 1)) }
    /// Names written on the days (`nameColumn`), in place of the dots.
    var names: CmsCalendarDecorations.DayNames?
    /// A phone's columns, where a name has room for a word.
    var narrowNames = true
    var nameLine: CGFloat { narrowNames ? 13 : 17 }
    var nameGap: CGFloat { narrowNames ? 1 : 2 }
    /// As tall for a day with nothing on it.
    var namesHeight: CGFloat { names.map { CGFloat($0.lines) * (nameLine + nameGap) - nameGap } ?? 0 }

    private var hasAccessory: Bool { markers?.placement == .overlap && markers?.accessoryIconColumn != nil }
    private var cellHeight: CGFloat {
        let extra: CGFloat
        switch markers?.placement {
        case .overlap: extra = max(0, markerSize / 2 - ringOutset) + 2
        case .below: extra = markerSize + (ring == nil ? 2 : 4)
        case .inside, .corner: extra = 0
        case nil: extra = names == nil ? markerDot + 2 : 0
        }
        return side + ringOutset * 2 + extra + (names == nil ? 0 : namesHeight + 2)
    }
    var minimumStep: CGFloat { cellHeight + (hasAccessory ? 8 : 2) }

    /// Space below the icon stack belongs to the layout, independent of data
    /// being loaded or filtered. Tight weeks use a smaller accessory.
    func spaced(for step: CGFloat?) -> Self {
        guard hasAccessory else { return self }
        var copy = self
        copy.accessoryRoom = min(markerSize + 1, step.map { max(0, $0 - cellHeight) } ?? (markerSize + 1))
        return copy
    }

    var corner: CGFloat { CGFloat(CmsCalendarDecorations.shapeRadius(fill?.shape ?? .circle, side: Double(side))) }

    /// The day's shape, or a ring `outset` points outside it (concentric).
    func shape(outset: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: corner == 0 ? 0 : corner + outset,
                         style: fill?.shape == .rounded ? .continuous : .circular)
    }

    private static func components(_ color: Color) -> (Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        if let srgb = NSColor(color).usingColorSpace(.sRGB) { srgb.getRed(&r, green: &g, blue: &b, alpha: &a) }
        #endif
        return (Double(r), Double(g), Double(b))
    }

    /// `auto` text on a day's fill, and a marker's initial: black or white by
    /// WCAG luminance, as the web.
    static func autoText(on color: Color) -> Color {
        let (r, g, b) = components(color)
        return CmsCalendarDecorations.blackTextOn(r: r, g: g, b: b) ? .black : .white
    }

    /// How far the day ring reaches outside the shape.
    var ringOutset: CGFloat { CGFloat(ring?.outset ?? 0) }

    /// From the shape's bounding corner in to its edge on the diagonal, where a corner badge centres.
    var cornerInset: CGFloat { corner * (1 - 0.7071) }

    /// The selection ring's outer edge beyond the shape: as before without a
    /// day ring; tight outside one (1 pt gap, 2 pt line) so it stays clear of
    /// the markers below.
    var selectionOutset: CGFloat { ring == nil ? 4.5 : ringOutset + 3 }

    /// Room inside the paging clip for rings drawn outside the shape. None
    /// without a day shape or ring, so the grid is as before.
    var ringRoom: CGFloat {
        guard fill != nil || ring != nil else { return 0 }
        return ring == nil ? 4 : selectionOutset
    }
}

/// A marker in a calendar or selector: the first image that loads, else its
/// fallback. An `images` marker shows only its background (and ring) while
/// its image loads, so a fallback never flashes before a logo arrives.
struct CmsMarkerView: View {
    @Environment(\.cmsBadgeImages) private var badgeImages
    @Environment(\.cmsBadgeInk) private var badgeInk
    @Environment(\.cmsBadgeScale) private var badgeScale
    /// A local symbol needs neither a remote image source nor an image cache.
    static func badge(_ name: String, color: Color, size: CGFloat) -> Self {
        Self(candidates: [], color: color, size: size, request: 0, cache: nil, fallback: .icon(name))
    }

    enum Fallback {
        /// The earlier look: a dot of this diameter, centred in the marker's slot.
        case dot(CGFloat)
        /// A full-size disc in the marker's colour.
        case disc
        /// That disc with a letter on it.
        case initial(String)
        /// That disc with an icon on it (an SF Symbol name): a badge.
        case icon(String)
        /// A neutral shape in this colour.
        case placeholder(Color)
    }

    let candidates: [CmsCalendarDecorations.ImageCandidate]
    let color: Color
    let size: CGFloat
    let request: Int
    let cache: CmsMarkerImageCache?
    var fallback: Fallback
    /// The configured `imageBackground`: behind an image and as the marker while it loads.
    var background: Color?
    /// Behind an image when no `imageBackground` is set.
    var paper: Color = .clear
    var holdWhileLoading = false
    var rounded = false
    var border: (CGFloat, Color)?
    /// The family a letter on the marker is drawn in: the site's, or the system's without one.
    var letterFace: CmsFontFace?
    @State private var image: CmsPlatformImage?
    @State private var loading = true
    @State private var localRevision = 0

    private struct TaskKey: Equatable {
        let candidates: [CmsCalendarDecorations.ImageCandidate]
        let localRevision: Int
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: rounded ? (size * 0.25).rounded() : size / 2, style: rounded ? .continuous : .circular)
    }

    private func letterFont(_ points: CGFloat) -> Font {
        letterFace?.font(exactly: points, weight: .semibold) ?? .system(size: points, weight: .semibold)
    }

    /// The border, outside the marker's size (the web's box-shadow), so it
    /// takes no room and a later coin's ring lies over the one before.
    @ViewBuilder
    private var ring: some View {
        if let border {
            let corner = rounded ? (size * 0.25).rounded() : size / 2
            RoundedRectangle(cornerRadius: corner + border.0, style: rounded ? .continuous : .circular)
                .strokeBorder(border.1, lineWidth: border.0)
                .padding(-border.0)
        }
    }

    var body: some View {
        let reactive = cmsCandidatesUseLocalOrSource(candidates)
        Group {
            if let image {
                Image(cmsPlatformImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .background(background ?? paper)
                    .clipShape(shape)
                    .overlay { ring }
            } else if holdWhileLoading, loading, !candidates.isEmpty {
                shape.fill(background ?? .clear)
                    .frame(width: size, height: size)
                    .overlay { ring }
            } else {
                switch fallback {
                case .dot(let diameter):
                    Circle()
                        .fill(color)
                        .frame(width: diameter, height: diameter)
                        .frame(width: diameter, height: size)
                case .disc:
                    shape.fill(color)
                        .frame(width: size, height: size)
                        .overlay { ring }
                case .initial(let letter):
                    shape.fill(color)
                        .frame(width: size, height: size)
                        .overlay {
                            Text(letter)
                                .font(letterFont(max(7, (size * 0.55).rounded())))
                                .foregroundColor(CmsDayLook.autoText(on: color))
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        }
                        .overlay { ring }
                case .icon(let name):
                    let local = badgeImages[name]
                    shape.fill(local == nil ? color : Color.white)
                        .frame(width: size, height: size)
                        .overlay {
                            if let local {
                                local.resizable().scaledToFit().padding(size * 0.12).clipShape(shape)
                            } else {
                                Image(systemName: CmsNavIcon.symbol(for: name) ?? name)
                                    .resizable().scaledToFit().fontWeight(.semibold)
                                    .frame(width: (size * badgeScale).rounded(), height: (size * badgeScale).rounded())
                                    .foregroundColor(badgeInk ?? CmsDayLook.autoText(on: color))
                            }
                        }
                        .overlay { ring }
                case .placeholder(let neutral):
                    shape.fill(neutral)
                        .frame(width: size, height: size)
                        .overlay { ring }
                }
            }
        }
        .task(id: TaskKey(candidates: candidates, localRevision: reactive ? localRevision : 0)) {
            guard let cache, !candidates.isEmpty else { image = nil; loading = false; return }
            loading = true
            image = await cache.resolve(candidates, size: request)
            loading = false
        }
        .onReceive(NotificationCenter.default.publisher(for: CmsLocalImageStore.changedNotification)) { _ in // perf-ok: event-driven notification on local image change
            if reactive { localRevision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: CmsLocalImageStore.preferenceChangedNotification)) { _ in // perf-ok: event-driven notification on preference change
            if reactive { localRevision += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// Presents a slim-row date chip's picker as an ANCHORED POPOVER card —
/// the web Popover reading; `presentationCompactAdaptation(.popover)`
/// keeps the compact card on iPhone (iOS 16.4+) instead of inflating to a
/// half-screen sheet. Older OSes fall back to a sheet.
private struct DateChipPickerPresenter<PickerContent: View>: ViewModifier {
    @Binding var target: CmsSimpleCalendarBlockView.DateChipTarget?
    let picker: (CmsSimpleCalendarBlockView.DateChipTarget) -> PickerContent

    init(target: Binding<CmsSimpleCalendarBlockView.DateChipTarget?>,
         @ViewBuilder picker: @escaping (CmsSimpleCalendarBlockView.DateChipTarget) -> PickerContent) {
        _target = target
        self.picker = picker
    }

    func body(content: Content) -> some View {
        content.cmsPopover(item: $target, arrowEdge: .bottom) { picker($0) }
    }
}
