import SwiftUI

/// The `masthead` block, and the band a record form opened as a page sits
/// under: one of the theme's masthead styles (CmsMasthead.swift) with a title,
/// a subtitle and buttons. A page's `masthead` puts one first, bleeding and
/// pinned behind (CmsLevers); the band runs under the status bar there.
/// Buttons are the system's toolbar buttons in the navigation bar, not drawn
/// on the band. docs/cms-masthead.md.
struct CmsMastheadBlockView: View {
    let block: CmsBlock
    /// A page's header, where the block under it may go on with its gradient.
    var goesOn: CmsJoinedHeights?
    /// How tall the header is, for a copy with only a part of it to draw.
    var height: CGFloat?
    /// Told where its row with Back in it ends, from the header's top.
    var rowEnds: ((CGFloat) -> Void)?
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.openURL) private var openURL
    /// The frame's `overlap`: the band grows by it, under what cuts in.
    @Environment(\.cmsOverlap) private var overlap
    private func slot(_ key: String, row: [String: CmsJSON]) -> AnyView? {
        guard let node = block.props[key], node.objectValue != nil else { return nil }
        // One that isn't to be shown takes no place: as a button of the bar it would be an empty one.
        guard Self.shows(node, row: row, runtime: runtime) else { return nil }
        var layout = block
        layout.type = "layout"
        layout.id += "__" + key
        layout.props = ["root": node]
        if let query = block.props.object("record")?["querySlug"] { layout.props["query"] = query }
        return AnyView(CmsLayoutBlockView(block: layout, suppliedRow: row))
    }

    /// Whether the slot's own `when` holds for the row, by the primitives' rules.
    static func shows(_ node: CmsJSON, row: [String: CmsJSON], runtime: CmsRuntime) -> Bool {
        CmsPrimitives.holds(node.objectValue?["when"], row: row, rows: { slug in
            switch runtime.state(for: slug) {
            case .ok(let result): return .ready(result.rows)
            case .error: return .error
            default: return .loading
            }
        })
    }

    /// A top bleed: the band runs under the status bar and keeps its text below it.
    @Environment(\.cmsBleed) private var bleed
    /// The app's own arrow is in the row, and the system's bar is out of sight.
    private var hasOwnBar: Bool {
        #if os(iOS)
        leadingBack != nil
        #else
        false
        #endif
    }
    #if os(iOS)
    @Environment(\.cmsLeadingBack) private var leadingBack
    #endif
    @Environment(\.cmsHeaderPart) private var pagePart
    @Environment(\.cmsJoinedBand) private var joined

    var body: some View {
        // Another masthead further down the page is no part of its header.
        let part = block.id == CmsMasthead.pageBlockId ? pagePart : .whole
        let style = CmsMasthead.style(runtime.themeConfig, named: block.props.string("style"))
            .placingTitle(block.id == CmsMasthead.pageBlockId ? block.props.string("titlePlacement") : nil)
        let actions = Self.actions(block.props["actions"])
        let record = block.props.object("record")
        let row = record.map { CmsMasthead.headerRow(for: $0, runtime: runtime) } ?? [:]
        let bandText = runtime.theme.color(role: style.text)
        // The system's bar has it (`CmsOfflineToolbarContent`), where there is one to see.
        let offlineBadge: AnyView? = style.titleInBar && !hasOwnBar ? nil : AnyView(
            CmsOfflineStatusButton(
                runtime: runtime,
                connectivity: runtime.connectivity,
                outbox: runtime.outbox,
                size: 32,
                foreground: bandText,
                surfaceFill: bandText.opacity(0.18)
            )
        )
        CmsMastheadBand(style: style,
                        theme: runtime.theme,
                        title: record.flatMap { CmsMasthead.says("title", in: $0, row: row) } ?? block.props.string("title"),
                        subtitle: record.flatMap { CmsMasthead.says("subtitle", in: $0, row: row) } ?? block.props.string("subtitle"),
                        topInset: bleed?.underTop ?? 0,
                        extraBottom: overlap,
                        trailingInset: CGFloat(actions.count) * 48 + style.padding,
                        trailingSlot: slot("trailing", row: row),
                        trailingBadge: offlineBadge,
                        bodySlot: slot("body", row: row),
                        bleeds: bleed != nil,
                        goesOn: goesOn ?? (part == .rest ? joined?.heights : nil),
                        part: part,
                        height: height,
                        rowEnds: rowEnds)
            .toolbar {
                if !actions.isEmpty, part != .rest {
                    ToolbarItemGroup(placement: .primaryAction) {
                        ForEach(actions.indices, id: \.self) { i in
                            let action = actions[i]
                            Button {
                                run(action)
                            } label: {
                                if let symbol = CmsNavIcon.symbol(for: action.icon) ?? action.icon.flatMap(Self.systemSymbol) {
                                    Label(action.label, systemImage: symbol)
                                } else {
                                    Text(action.label)
                                }
                            }
                            .cmsInspectorID("Cms.masthead.action")
                            .cmsOnBand(style.lightStatusBar ? bandText : nil)
                        }
                    }
                }
            }
            // Nothing else on the page need read it. Without this a header showed only what is typed (until 29 December 2026).
            .task(id: record?.string("querySlug")) { if let list = record?.string("querySlug"), !list.isEmpty { runtime.ensureLoaded(list) } }
    }

    struct Action {
        var label: String
        var icon: String?
        var actionType: String
        var pageSlug: String?
        var url: String?
        var edge: String?
    }

    static func actions(_ raw: CmsJSON?) -> [Action] {
        guard case .array(let list)? = raw else { return [] }
        return list.compactMap { item in
            guard let o = item.objectValue, let label = o.string("label"), !label.isEmpty, let type = o.string("actionType") else { return nil }
            return Action(label: label, icon: o.string("icon"), actionType: type, pageSlug: o.string("pageSlug"), url: o.string("url"), edge: o.string("edge"))
        }
    }

    /// An SF Symbol name written as the icon, when it is one.
    private static func systemSymbol(_ name: String) -> String? {
        #if canImport(UIKit)
        return UIImage(systemName: name) != nil ? name : nil
        #else
        return nil
        #endif
    }

    private func run(_ action: Action) {
        switch action.actionType {
        case "navigatePage":
            if let slug = action.pageSlug { runtime.navigate(toPage: slug, viewRef: nil) }
        case "openUrl":
            if let url = action.url.flatMap(URL.init(string:)), url.scheme == "https" || url.scheme == "http" { openURL(url) }
        case "openSidebar":
            runtime.openSidebar(edge: action.edge)
        default:
            break
        }
    }
}

extension View {
    /// Before iOS 26 a bar's buttons are bare and in the app's tint, which is lost on a band of that colour: there they take the
    /// band's own `words`. nil where no band is behind the bar.
    @ViewBuilder func cmsOnBand(_ words: Color?) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) { self } else if let words { tint(words) } else { self }
        #else
        self
        #endif
    }
}

/// The system bars are separate from the page colour scheme. A dark band
/// can use light symbols while the fields, tab bar and sheets stay light.
struct CmsMastheadBars: ViewModifier {
    let lightContent: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        if lightContent {
            content.toolbarColorScheme(.dark, for: .navigationBar).cmsLightClock()
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// The band: the style's fill (a palette role, or the brand gradient), its
/// title big and its subtitle muted, leading or centred, at least the style's
/// height, with the style's padding at the sides and under the text.
struct CmsMastheadBand: View {
    #if os(iOS)
    @Environment(\.cmsTopChrome) private var topChrome
    @Environment(\.layoutDirection) private var direction
    #endif
    let style: CmsMasthead.Style
    let theme: CmsPortalTheme
    let title: String?
    let subtitle: String?
    /// Room above the text that the fill runs under: the status bar (a top
    /// bleed), or the status and navigation bars (a page-form, a host screen).
    var topInset: CGFloat = 0
    /// Extra fill under the text that a following surface covers, when the band
    /// isn't a block whose frame grows it (a form opened as a page).
    var extraBottom: CGFloat = 0
    /// A page-form includes the navigation bar in its safe area. A metric
    /// may use the space between Back and the trailing control.
    var sharesNavigationRow = false
    var trailingInset: CGFloat = 0
    #if os(iOS)
    @Environment(\.cmsLeadingBack) private var leadingBack
    @Environment(\.cmsTrailingClose) private var trailingClose
    #endif
    var trailingSlot: AnyView? = nil
    var trailingBadge: AnyView? = nil
    var bodySlot: AnyView? = nil
    /// From side to side of the screen, and not a box with the page's margins around it.
    var bleeds = true
    /// Its gradient may go on in the block under it.
    var goesOn: CmsJoinedHeights?
    /// The whole header, or a copy of a part of it.
    var part = CmsHeaderPart.whole
    /// How tall the whole of it is, for one that draws only its `row`.
    var height: CGFloat?
    /// Told where the app's own row ends, from the band's top.
    var rowEnds: ((CGFloat) -> Void)?

    /// The title in the system's own bar has that bar over the band, and the bar takes every press on it: a button drawn on the band
    /// there did nothing (25 December 2026). So what goes at the trailing edge is a button of the bar, and stays on the band where the
    /// bar is hidden, behind an app's own Back.
    private var trailingInBar: Bool { useBar && style.barTitleLeading && !joined && trailingSlot != nil }

    @ViewBuilder private var titleRow: some View {
        if let trailingSlot, !trailingInBar {
            HStack(spacing: 12) {
                heading.layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if let trailingBadge { trailingBadge.fixedSize() }
                    trailingSlot.fixedSize(horizontal: true, vertical: false)
                }
            }
        } else if let trailingBadge, !style.centred {
            HStack(spacing: 12) {
                heading.layoutPriority(1)
                Spacer(minLength: 0)
                trailingBadge.fixedSize()
            }
        } else if let trailingBadge {
            heading
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) { trailingBadge.fixedSize() }
        } else { heading }
    }
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The arrow's button is 44 points wide, and its picture 16 of them, in the middle.
    static let arrowInset: CGFloat = 14

    private var joined: Bool {
        #if os(iOS)
        leadingBack != nil
        #else
        false
        #endif
    }

    private var closes: Bool {
        #if os(iOS)
        trailingClose != nil
        #else
        false
        #endif
    }

    /// What is above the app's own arrow with the title beside it, and what the clock takes of that row's ends. The row stands the
    /// style's padding under the status bar, as it does over what follows. An iPhone Duo held open has the clock in a corner, and
    /// keeps a strip of 82 points clear for it: iOS puts its own bar in the strip, beside the clock, and so does this. Under the
    /// strip, the header was as much taller (Peter, 31 December 2026).
    private var ownRow: (top: CGFloat, leading: CGFloat, trailing: CGFloat) {
        #if os(iOS)
        guard isAtTop, let status = topChrome.statusBar else { return (topInset, 0, 0) }
        // A shut iPhone Duo has its clock down the side and nothing over a page, yet counts two points of a status bar.
        guard topChrome.top < topChrome.safeTop else { return (status, 0, 0) }
        let sides = topChrome.horizontal(for: direction)
        return (status, sides.leading, sides.trailing)
        #else
        return (topInset, 0, 0)
        #endif
    }

    #if os(iOS)
    /// The band starts at the top of the window: what is kept clear over a page there is the window's own, with the system's bar in it or
    /// not, and on a sheet it is less. Told from that and not from where the band is seen: that is known a frame after it is first drawn,
    /// and a page kept the height its header had in that frame (31 December 2026).
    private var isAtTop: Bool { topInset >= topChrome.safeTop - 1 }
    #endif

    /// A title at the leading side with nothing of the system's over it, as on a tab's own page, has that row too: there is no arrow in
    /// it, and the title starts where one would. Under a bar it is under the bar.
    private var ownTitleRow: (top: CGFloat, leading: CGFloat, trailing: CGFloat) {
        #if os(iOS)
        guard !style.centred, !typeSize.isAccessibilitySize, topInset <= topChrome.safeTop + 1 else { return (topInset, 0, 0) }
        return ownRow
        #else
        return (topInset, 0, 0)
        #endif
    }

    /// Where the title stands when the style says how far from the top of the screen: never under the status bar's own words, nor at
    /// the largest text sizes, which need the room.
    private var fixedTop: CGFloat? {
        #if os(iOS)
        guard let from = style.contentTop, sharesNavigationRow, style.centred, !typeSize.isAccessibilitySize,
              isAtTop, let status = topChrome.statusBar else { return nil }
        return max(CGFloat(from), status + 8)
        #else
        return nil
        #endif
    }

    @ViewBuilder private var leadingRow: some View {
        #if os(iOS)
        if let leadingBack {
            // The arrow's picture starts at the style's padding, and the title 42 points on from there.
            HStack(spacing: 12) {
                leadingBack.foregroundStyle(theme.color(role: style.text))
                titleRow
            }
        } else if let trailingClose {
            HStack(spacing: 12) {
                titleRow
                Spacer(minLength: 0)
                trailingClose
            }
        } else { titleRow }
        #else
        titleRow
        #endif
    }

    /// The app's own arrow over a title too large to stand beside it, in the room iOS's bar would have.
    @ViewBuilder private var arrowRow: some View {
        #if os(iOS)
        if let leadingBack {
            leadingBack.foregroundStyle(theme.color(role: style.text))
                .padding(.leading, -Self.arrowInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { [top = ownTitleRow.top] in top + $0.size.height } action: { rowEnds?($0) }
                .opacity(part == .rest ? 0 : 1).accessibilityHidden(part == .rest).allowsHitTesting(part != .rest)
        }
        #endif
    }

    /// A copy that scrolls has more of its fill above it, for when the page is pulled down.
    private var ground: some View {
        CmsMastheadFill(style: style, theme: theme, goesOn: goesOn, above: part == .rest ? 400 : 0).cmsToScreenSides(bleeds)
    }

    private var useBar: Bool {
        #if os(iOS)
        style.titleInBar && !typeSize.isAccessibilitySize
        #else
        false
        #endif
    }

    var body: some View {
        if useBar && style.barTitleLeading {
            // Keep the full width of the band. Centre both lines as one unit in
            // the same 44pt control row as Back. Newer bars leave space below it.
            let bar = CmsMasthead.backRowInset, own = joined || closes ? ownRow : nil, aside = max(0, style.padding - Self.arrowInset)
            VStack(spacing: 8) {
                CmsLendingRow(height: 44, lent: own == nil ? 0 : max(0, style.padding - 10)) {
                    leadingRow
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 44, alignment: .center)
                        // Of the words, which may be taller than the row they stand in.
                        .onGeometryChange(for: CGFloat.self) { [from = own.map { $0.top + style.padding }] words in from.map { $0 + words.size.height } ?? 0 } action: { rowEnds?($0) }
                }
                    .padding(.leading, own.map { (joined ? aside : CGFloat(style.padding)) + $0.leading } ?? 68)
                    .padding(.trailing, (closes ? aside : max(trailingInset, style.padding)) + (trailingInBar ? 48 : 0) + (own?.trailing ?? 0))
                    // The copy in a page keeps the row's room, under the one that is fixed there.
                    .opacity(part == .rest ? 0 : 1).accessibilityHidden(part == .rest).allowsHitTesting(part != .rest)
                if part != .row { bodySlot?.padding(.horizontal, style.padding) }
            }
                .toolbar {
                    // At its own width: a layout fills what it is given, and the bar gives it the whole of the title's (seen on iOS 26).
                    if trailingInBar, part != .rest, let trailingSlot {
                        ToolbarItem(placement: .primaryAction) { trailingSlot.fixedSize(horizontal: true, vertical: false) }
                    }
                }
                .padding(.top, own.map { $0.top + style.padding } ?? max(0, topInset - bar))
                .padding(.bottom, style.padding + extraBottom + (own == nil ? (bar - 44) + 8 : 0))
                .frame(height: part == .row ? height : nil, alignment: .top)
                .background(ground)
                .cmsInspectorID("Cms.masthead")
        } else if useBar {
            // Keep the native bar and its Back, Save and menu items. The band
            // still paints behind them and provides the cut-in for the first card.
            VStack(spacing: 8) {
                if part != .row {
                    if let trailingSlot {
                        HStack { Spacer(); trailingSlot.fixedSize(horizontal: true, vertical: false) }
                    }
                    bodySlot
                }
            }
                .padding(.horizontal, style.padding)
                .padding(.top, topInset)
                .padding(.bottom, min(12, style.padding) + extraBottom)
                .frame(height: part == .row ? height : nil, alignment: .top)
                .frame(maxWidth: .infinity)
                .background(ground)
                .cmsInspectorID("Cms.masthead")
                .toolbar {
                    if part != .rest { ToolbarItem(placement: .principal) { barHeading } }
                }
        } else {
            let shared = sharesNavigationRow && style.centred && !typeSize.isAccessibilitySize
                ? min(CGFloat(style.navigationOverlap), topInset) : 0
            VStack(alignment: style.centred ? .center : .leading, spacing: 8) {
                arrowRow
                if part != .row {
                    titleRow
                    bodySlot
                }
            }
                .frame(maxWidth: .infinity, minHeight: style.height, alignment: style.centred ? .center : .leading)
                .padding(.horizontal, shared > 0 || fixedTop != nil ? max(64, style.padding) : style.padding)
                .padding(.leading, ownTitleRow.leading)
                .padding(.trailing, ownTitleRow.trailing)
                .padding(.top, fixedTop ?? ownTitleRow.top - shared + (style.centred || joined ? 0 : style.padding))
                .padding(.bottom, style.padding + extraBottom)
                .frame(height: part == .row ? height : nil, alignment: .top)
                .background(ground)
                .cmsInspectorID("Cms.masthead")
        }
    }

    private var barHeading: some View {
        // Reserve the height while a form is still loading its title.
        heading
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44,
                   alignment: style.centred ? .center : .leading)
    }

    private var heading: some View {
        let text = theme.color(role: style.text)
        let titleText = Self.fill(title)
        let subtitleText = Self.fill(subtitle)
        // The system's bar has room for so much. A row of the app's own has the style's sizes, less where there are two lines on it.
        let maxBarSize = subtitleText.isEmpty ? (joined ? style.titleSize : 30) : joined ? 26 : 24
        return VStack(alignment: style.centred ? .center : .leading, spacing: useBar ? 1 : fixedTop == nil ? 4 : 0) {
            if !titleText.isEmpty {
                Text(titleText)
                    // Large already: it grows with the text size as the system's own large titles do, not as body text.
                    .font(theme.titleFont(size: useBar ? min(maxBarSize, style.titleSize) : style.titleSize,
                                          weight: Self.weight(style.titleWeight), relativeTo: .largeTitle))
                    .foregroundStyle(text)
                    .multilineTextAlignment(style.centred ? .center : .leading)
                    // At accessibility sizes the title moves below the bar, so
                    // it can use the measured band height instead of clipping.
                    .lineLimit(style.titleInBar && typeSize.isAccessibilitySize ? 3 : (style.centred && !useBar ? 2 : 1))
                    .minimumScaleFactor(0.5)
                    .accessibilityAddTraits(.isHeader)
                    .cmsInspectorID("Cms.masthead.title")
            }
            if !subtitleText.isEmpty {
                Text(subtitleText)
                    .font(theme.font(size: useBar ? min(joined ? 15 : 14, style.subtitleSize) : style.subtitleSize, weight: .regular))
                    .foregroundStyle(text.opacity(style.subtitleOpacity))
                    .multilineTextAlignment(style.centred ? .center : .leading)
                    .lineLimit(useBar ? 1 : nil)
                    .minimumScaleFactor(useBar && style.barTitleLeading ? 0.75 : 1)
                    .cmsInspectorID("Cms.masthead.subtitle")
            }
        }
    }

    /// `{today}`, `{today|format}` and `{timeOfDay}` filled; other slots stay as written.
    static func fill(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "" }
        let pattern = try? NSRegularExpression(pattern: #"\{([A-Za-z_]+)(?:\|([^}]*))?\}"#)
        let ns = text as NSString
        var out = ""
        var last = 0
        for match in pattern?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let name = ns.substring(with: match.range(at: 1))
            let format = match.range(at: 2).location == NSNotFound ? nil : ns.substring(with: match.range(at: 2))
            out += CmsLevers.builtIn(name, format: format) ?? ns.substring(with: match.range)
            last = match.range.location + match.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    static func weight(_ w: Double) -> Font.Weight {
        switch w {
        case ..<250: return .thin
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }
}

/// The `deviceSetting` block: a choice the viewer makes for this device only,
/// kept in the phone's own settings (`UserDefaults`). `setting:
/// "formPresentation"`: how record forms open, as a system `Picker` row.
/// Shows only when the theme's `formPresentation.viewerChoice` is on.
struct CmsDeviceSettingBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    var body: some View {
        switch block.props.string("setting") {
        case "backButtonStyle":
            #if os(iOS)
            CmsBackButtonSetting(runtime: runtime, props: block.props)
            #endif
        case "rounding":
            CmsRoundingSettingView(
                key: block.props.string("settingKey").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? "rounding",
                label: block.props.string("label") ?? "Time rounding",
                description: block.props.string("description"),
                windowOptions: block.props.string("windowOptions"),
                heading: block.props.string("heading"),
                icons: (block.props.string("icon"), block.props.string("windowIcon")),
                runtime: runtime,
                kept: CmsMutationAfter.Kept(block.props["kept"])
            )
        case "locationTracking":
            CmsLocationTrackingSettingView(
                key: block.props.string("settingKey").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? "location_tracking",
                label: block.props.string("label") ?? "Location tracking",
                description: block.props.string("description"),
                theme: runtime.theme
            )
        case "placeReminders":
            #if os(iOS)
            CmsPlaceReminderSetting(
                key: block.props.string("settingKey").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? "place_reminders",
                label: block.props.string("label") ?? "Remind me at my places",
                description: block.props.string("description"),
                theme: runtime.theme
            )
            #endif
        case "calendarCopies":
            #if os(iOS)
            CmsCalendarCopyBlock(props: block.props, runtime: runtime, theme: runtime.theme)
            #endif
        case "permissions":
            #if os(iOS)
            CmsPermissionsSetting(channels: CmsPermissionChannel.list(block.props.string("permissionChannels")), label: block.props.string("label"),
                                  description: block.props.string("description"), theme: runtime.theme)
            #endif
        case "colorMode":
            CmsColorModeBlock(label: block.props.string("label"), description: block.props.string("description"), runtime: runtime)
        case "preference":
            CmsDevicePreferenceSettingView(
                key: block.props.string("settingKey").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? "cms.preference",
                defaultValue: block.props.bool("defaultValue") ?? true,
                suppressImageSource: block.props.string("suppressImageSource").flatMap { $0.isEmpty ? nil : $0 },
                label: block.props.string("label") ?? "Preference",
                description: block.props.string("description"),
                theme: runtime.theme
            )
        case "localImage":
            #if os(iOS)
            if let itemId = resolvedLocalImageId {
                CmsLocalImageSettingView(
                    itemId: itemId,
                    directory: block.props.string("directory").flatMap { $0.isEmpty ? nil : $0 } ?? "JobIcons",
                    storageKey: block.props.string("settingKey").flatMap { $0.isEmpty ? nil : $0 } ?? "jobIcon.custom.v1",
                    label: block.props.string("label") ?? "Custom photo",
                    description: block.props.string("description"),
                    theme: runtime.theme,
                    cards: runtime.siteCards
                )
            }
            #endif
        case nil, "", "formPresentation":
            if CmsMasthead.viewerChoiceAllowed(runtime.themeConfig) {
                CmsFormPresentationPicker(cmsId: runtime.cmsId,
                                          label: block.props.string("label") ?? "Forms open as",
                                          description: block.props.string("description"), theme: runtime.theme)
            } else if runtime.canDesign {
                Text("Viewers can't choose how forms open: turn on viewerChoice in the theme's formPresentation.")
                    .font(runtime.theme.words(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        default:
            // A setting newer than this app. Drawing another one in its place would change the wrong thing.
            EmptyView()
        }
    }

    private var resolvedLocalImageId: String? {
        if let raw = block.props.string("itemId")?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let resolved = runtime.resolveTemplate(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !resolved.isEmpty && !resolved.hasPrefix("@") { return resolved }
        }
        if let querySlug = block.props.string("querySlug")?.trimmingCharacters(in: .whitespacesAndNewlines), !querySlug.isEmpty {
            let column = block.props.string("idColumn") ?? "id"
            if let row = runtime.selectedRow(querySlug) ?? runtime.rowsShown(querySlug)?.first {
                let text = CmsPrimitives.text(row[column]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
        }
        return nil
    }
}

private struct CmsRoundingSettingView: View {
    let key: String
    let label: String
    let description: String?
    let windows: [Int]
    /// `windowOptions: "1-30"`: every minute from the first to the last, on the system's stepper.
    let range: ClosedRange<Int>?
    /// A small line over the setting.
    let heading: String?
    /// SF Symbols beside the switch and the window.
    let icons: (toggle: String?, window: String?)
    let theme: CmsPortalTheme
    let runtime: CmsRuntime
    /// Where the person's account keeps the choice, on a site that does.
    let kept: CmsMutationAfter.Kept?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var enabled: Bool
    @State private var windowMinutes: Int
    @State private var saving: Task<Void, Never>?

    init(key: String, label: String, description: String?, windowOptions: String?, heading: String? = nil,
         icons: (String?, String?) = (nil, nil), runtime: CmsRuntime, kept: CmsMutationAfter.Kept?) {
        self.key = key
        self.label = label
        self.description = description
        self.heading = heading.flatMap { $0.isEmpty ? nil : $0 }
        self.icons = icons
        self.runtime = runtime
        self.kept = kept
        theme = runtime.theme
        let parsed = (windowOptions ?? "3,5,10,15")
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { (1...60).contains($0) }
        self.windows = parsed.isEmpty ? [3, 5, 10, 15] : parsed
        range = Self.range(windowOptions)
        let current = runtime.rounding(key, kept: kept)
        _enabled = State(initialValue: current.on)
        _windowMinutes = State(initialValue: current.windowMinutes)
    }

    static func range(_ options: String?) -> ClosedRange<Int>? {
        let ends = (options ?? "").split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard ends.count == 2, let first = ends[0], let last = ends[1], max(1, first) < min(60, last) else { return nil }
        return max(1, first)...min(60, last)
    }

    private var window: Binding<Int> {
        Binding(get: { windowMinutes }, set: { next in
            windowMinutes = next
            keep()
        })
    }

    private func keep() {
        let on = enabled, minutes = windowMinutes
        guard kept?.run != nil else {
            CmsMutationAfter.setRounding(key, on: on)
            return CmsMutationAfter.setRoundingWindow(key, minutes: minutes)
        }
        saving?.cancel()
        saving = Task { @MainActor in
            // Several presses of the stepper are one change.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            let saved = await runtime.setRounding(key, on: on, windowMinutes: minutes, kept: kept)
            guard !Task.isCancelled else { return }
            saving = nil
            if !saved { show() }
        }
    }

    private func show() { (enabled, windowMinutes) = runtime.rounding(key, kept: kept) }

    /// A name in the site's accent, as its other controls have it, with its symbol when there is one.
    private func name(_ text: String, _ symbol: String?) -> some View {
        HStack(spacing: 14) {
            if let symbol, !symbol.isEmpty {
                // In the colour of the symbols before the site's other rows.
                Image(systemName: symbol).font(.system(size: 20)) // theme-exempt: an SF Symbol's size, not text
                    .foregroundStyle(theme.secondary).frame(width: 26).accessibilityHidden(true)
            }
            // On one line beside its control on the narrowest iPhone too, a little smaller.
            Text(text).font(theme.font(size: 17, weight: .medium)).foregroundStyle(theme.accent)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let heading {
                Text(heading).font(theme.font(size: 14, weight: .regular)).foregroundStyle(theme.textPrimary)
                    .padding(.bottom, -2)
            }
            Toggle(isOn: Binding(
                get: { enabled },
                set: { next in
                    enabled = next
                    keep()
                }
            )) { name(label, icons.toggle) }
            .tint(theme.accent)
            .cmsInspectorID("Cms.deviceSetting.rounding.toggle")

            if enabled, let range {
                Stepper(value: window, in: range) {
                    HStack(spacing: 8) {
                        name("Snap window", icons.window)
                        Spacer()
                        Text("\(windowMinutes) min").font(theme.font(size: 17, weight: .regular)).monospacedDigit()
                            .foregroundStyle(theme.textSecondary)
                    }
                }
                .cmsInspectorID("Cms.deviceSetting.rounding.window")
            } else if enabled {
                HStack(spacing: 8) {
                    name("Snap window", icons.window)
                    Spacer()
                    Picker("Snap window", selection: window) {
                        ForEach(windows, id: \.self) { m in
                            Text("\(m) min").tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 220)
                }
            }

            if let description, !description.isEmpty {
                Text(description).font(theme.font(size: 13, weight: .regular)).foregroundStyle(theme.textSecondary)
            }
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.paper).shadow(color: .black.opacity(0.08), radius: 10, y: 5) }
        // The account's own choice may come after the page has.
        .onReceive(runtime.queriesDidChange) { if $0 == kept?.query, saving == nil { show() } }
        .cmsInspectorID("Cms.deviceSetting.rounding")
    }
}

private struct CmsLocationTrackingSettingView: View {
    let key: String
    let label: String
    let description: String?
    let theme: CmsPortalTheme
    @State private var enabled: Bool

    init(key: String, label: String, description: String?, theme: CmsPortalTheme) {
        self.key = key
        self.label = label
        self.description = description
        self.theme = theme
        _enabled = State(initialValue: CmsMutationAfter.locationTrackingSetting(key))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(label, isOn: Binding(
                get: { enabled },
                set: { next in
                    enabled = next
                    CmsMutationAfter.setLocationTracking(key, on: next)
                }
            ))
            .font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink)
            .tint(theme.accent)
            .cmsInspectorID("Cms.deviceSetting.locationTracking.toggle")

            if let description, !description.isEmpty {
                Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsSettingCard(theme)
        .cmsInspectorID("Cms.deviceSetting.locationTracking")
    }
}

struct CmsFormPresentationPicker: View {
    let label: String
    let description: String?
    let theme: CmsPortalTheme
    @AppStorage private var stored: String

    init(cmsId: String, label: String, description: String?, theme: CmsPortalTheme) {
        self.label = label
        self.description = description
        self.theme = theme
        _stored = AppStorage(wrappedValue: CmsMasthead.ViewerChoice.site.rawValue, CmsMasthead.storageKey(cmsId: cmsId))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // A menu says only what is chosen, so what it is about goes beside it, or over it where there isn't the room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 0)
                    picker
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    picker
                }
            }
            if let description, !description.isEmpty {
                Text(description).font(theme.words(.footnote)).foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cmsSettingCard(theme)
        .cmsInspectorID("Cms.deviceSetting")
    }

    private var title: some View {
        Text(label).font(theme.words(.body, weight: .semibold)).foregroundStyle(theme.ink).accessibilityHidden(true)
    }

    private var picker: some View {
        RipulPicker(label, selection: Binding(
            get: { CmsMasthead.ViewerChoice(stored: stored) },
            set: { stored = $0.rawValue }
        )) {
            ForEach(CmsMasthead.ViewerChoice.allCases, id: \.self) { choice in
                Text(choice.label).tag(choice)
            }
        }
        .pickerStyle(.menu)
        .tint(theme.accent)
        .font(theme.words(.body))
        .cmsInspectorID("Cms.deviceSetting.picker")
    }
}

/// The viewer's choice of how a site's record forms open, as one row for a
/// host app's own settings screen (WAC Next's Account): a system menu picker,
/// kept in `UserDefaults` under the same key the site's `deviceSetting` block
/// and a form's quick flip use. Offer it only where the site's theme has
/// `formPresentation.viewerChoice` on; elsewhere the choice is ignored.
public struct CmsFormPresentationSetting: View {
    let title: String
    let systemImage: String
    @AppStorage private var stored: String

    public init(cmsId: String, title: String = "Forms open as", systemImage: String = "rectangle.stack") {
        self.title = title
        self.systemImage = systemImage
        _stored = AppStorage(wrappedValue: CmsMasthead.ViewerChoice.site.rawValue, CmsMasthead.storageKey(cmsId: cmsId))
    }

    public var body: some View {
        RipulPicker(selection: Binding(
            get: { CmsMasthead.ViewerChoice(stored: stored) },
            set: { stored = $0.rawValue }
        )) {
            ForEach(CmsMasthead.ViewerChoice.allCases, id: \.self) { choice in
                Text(choice.label).tag(choice)
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .pickerStyle(.menu)
        .cmsInspectorID("Cms.formPresentationSetting")
    }
}

/// A masthead style's fill: a palette role, or the theme's brand gradient.
/// A row of one height, whose words may be taller by as much as the space under it lends them: a title and the line under it fit
/// where a title by itself does, so a site's pages have headers of one height.
private struct CmsLendingRow: Layout {
    let height: CGFloat
    let lent: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(proposal) else { return .zero }
        return CGSize(width: size.width, height: max(height, size.height - lent))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

struct CmsMastheadFill: View {
    let style: CmsMasthead.Style
    let theme: CmsPortalTheme
    /// The gradient may go on in the block under it (`CmsJoinedBand`).
    var goesOn: CmsJoinedHeights?
    /// So much more over its top, as if it had started there.
    var above: CGFloat = 0

    var body: some View {
        fill.background(alignment: .top) {
            if above > 0 {
                // scroll-ok: one over a header, to know the size its gradient is worked out from
                GeometryReader { place in
                    let whole = CGSize(width: place.size.width, height: goesOn.flatMap { $0.below > 0 ? $0.above + $0.below : nil } ?? place.size.height)
                    Rectangle()
                        .fill(style.fill.map { AnyShapeStyle(theme.color(role: $0)) } ?? AnyShapeStyle(theme.gradient(across: whole, from: -above, height: above)))
                        .frame(height: above).offset(y: -above)
                }
            }
        }
    }

    @ViewBuilder private var fill: some View {
        if let role = style.fill {
            if let run = theme.run(role.rawValue) { Rectangle().fill(CmsPortalTheme.fill(theme.color(role: role), to: run)) } else { theme.color(role: role) }
        } else if let goesOn {
            Part(theme: theme, heights: goesOn)
        } else if theme.gradientCorners {
            // scroll-ok: one behind a page, whose size a gradient from corner to corner is worked out from; it doesn't scroll
            GeometryReader { Rectangle().fill(theme.gradient(across: $0.size)) }
        } else { theme.gradient }
    }

    /// As far down as the header goes, of a gradient that ends with the block under it.
    private struct Part: View {
        let theme: CmsPortalTheme
        @ObservedObject var heights: CmsJoinedHeights

        var body: some View {
            // scroll-ok: one behind a page's header, as above
            GeometryReader { place in
                let (width, height) = (place.size.width, place.size.height)
                Rectangle().fill(theme.gradient(across: CGSize(width: width, height: heights.below > 0 ? heights.above + heights.below : height), from: 0, height: height))
            }
        }
    }
}

#if os(iOS)
extension EnvironmentValues {
    /// Where a bar of the app's own stands at the top of its window, and what of it the clock takes. `CmsAppView` reads it once for
    /// all its pages, so that one that slides in has it from its first frame.
    @Entry var cmsTopChrome = WindowTopChromeClearance()
}
#endif

private struct CmsScrollsOverKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// How far what scrolls may go up over the masthead behind it: nothing when it is cut at the band's foot.
    var cmsScrollsOver: CGFloat {
        get { self[CmsScrollsOverKey.self] }
        set { self[CmsScrollsOverKey.self] = newValue }
    }
}

/// The site's masthead behind a scrolling screen (a `List` or `Form`): the band
/// under the status bar (and the navigation bar, when there is one) with the
/// title big in it, the first section starting the style's `overlap` up into
/// it and scrolling over it, and a strip of the band's fill over the status
/// and navigation bars so nothing slides under them uncovered. Page-forms and
/// host screens (`cmsSiteMasthead`) share it.
struct CmsMastheadChrome: ViewModifier {
    let style: CmsMasthead.Style
    let theme: CmsPortalTheme
    let title: String
    let subtitle: String?
    /// A grouped list's own room above its first section, given back so the
    /// first card starts exactly `overlap` into the band.
    var listTopMargin: CGFloat = 0
    /// `under`: the list is cut at the cut-in line (the band's foot less the
    /// overlap), so it goes under the band there and never covers it, as WAC's
    /// record and hub screens do. `rounded` keeps the cards' top corners at the
    /// line (`cutRadius`, the cards `cutInset` from the sides).
    var under = false
    var rounded = true
    var cutInset: CGFloat? = nil
    var cutRadius: CGFloat = CmsMastheadChrome.formRadius
    var pageFill: Color? = nil
    var trailingInset: CGFloat = 0
    @State private var bandHeight: CGFloat = 0
    @State private var safeTop: CGFloat = 0
    @State private var safeSides = EdgeInsets()
    @State private var viewport: CGFloat = 0
    @State private var formInset = CmsMastheadChrome.usualFormInset
    /// Where the band's own row of Back or Close ends, from the top of the screen.
    @State private var row: CGFloat = 0
    /// How far the list has been scrolled, for a band that goes with it. Held, not observed.
    @State private var scroll = CmsScrollTracker()
    @State private var isAway = false
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.cmsLeadingBack) private var leadingBack
    @Environment(\.cmsTrailingClose) private var trailingClose
    #endif

    /// The band has Back or Close in it, and the system's bar is out of sight.
    private var hasOwnBar: Bool {
        #if os(iOS)
        leadingBack != nil || trailingClose != nil
        #else
        false
        #endif
    }

    private func band(_ part: CmsHeaderPart, topInset: CGFloat, rowEnds: ((CGFloat) -> Void)? = nil) -> some View {
        CmsMastheadBand(style: style, theme: theme, title: title, subtitle: subtitle, topInset: topInset, extraBottom: style.overlap,
                        sharesNavigationRow: true, trailingInset: trailingInset, part: part, height: bandHeight + topInset, rowEnds: rowEnds)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height - topInset }) { if part != .row { bandHeight = $0 } }
    }

    /// A system inset grouped list's sides and corners (a Form's cards). Its sides are the system's own margin, which is narrower on a
    /// narrow phone: with one number for all of them, a card there had a step in its sides where the header ends (31 December 2026).
    static let usualFormInset: CGFloat = 20
    @MainActor private static var systemInset: CGFloat {
        #if os(iOS)
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.first?.rootViewController?.systemMinimumLayoutMargins.leading ?? usualFormInset
        #else
        usualFormInset
        #endif
    }
    static var formRadius: CGFloat {
        if #available(iOS 26, macOS 26, *) { return 26 }
        return 10
    }

    func body(content: Content) -> some View {
        // When the band has text between navigation controls, clipping the
        // scrolling content protects it without painting over the text.
        let shared = style.sharesNavigationRow
        // A band too tall for the screen, as with very large text, isn't kept: it goes away with the list, all but its row with Back,
        // as on a page (`CmsFixedPageBand`).
        let fits = viewport == 0 || CmsPinnedGeometry.canKeep(header: safeTop + bandHeight - style.overlap, viewport: viewport,
                                                              largeText: typeSize.isAccessibilitySize, isAway: isAway)
        let scrollsAway = under && !fits, under = under && fits
        let staying = hasOwnBar ? max(safeTop, row) : safeTop
        content
            .modifier(CmsScrollReading(tracker: scroll, isOn: scrollsAway))
            .onChange(of: scrollsAway, initial: true) { isAway = $1 }
            .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.top }) { safeTop = $0 }
            .onGeometryChange(for: EdgeInsets.self, of: { EdgeInsets(top: 0, leading: $0.safeAreaInsets.leading, bottom: 0, trailing: $0.safeAreaInsets.trailing) }) { safeSides = $0 }
            // The whole screen's, keyboard or not.
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom }) { viewport = $0 }
            // The margin goes with the width: a phone that opens or turns has another.
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing }) { _ in formInset = Self.systemInset }
            // A fixed line on the screen: the list scrolls beneath it, so nothing is
            // worked out per frame. Its coordinates are the screen's (the mask ignores
            // the safe area), where the band's foot is the bars plus its height.
            .mask {
                if under {
                    CmsBelowLine(cut: safeTop + bandHeight - style.overlap,
                                 radius: rounded ? cutRadius : 0, inset: cutInset ?? formInset, sides: safeSides)
                        .ignoresSafeArea()
                } else if shared || scrollsAway {
                    CmsBelowLine(cut: staying, radius: 0, inset: 0).ignoresSafeArea()
                } else {
                    Rectangle().ignoresSafeArea()
                }
            }
            #if os(iOS)
            .contentShape(CmsBelowLine(cut: hasOwnBar ? max(0, under ? bandHeight - style.overlap : staying - safeTop) : nil))
            #endif
            .scrollContentBackground(.hidden)
            .environment(\.cmsScrollsOver, under ? 0 : max(0, bandHeight - style.overlap - listTopMargin))
            .contentMargins(.top, max(0, bandHeight - style.overlap - listTopMargin), for: .scrollContent)
            .background(alignment: .top) {
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        ZStack(alignment: .top) {
                            if scrollsAway {
                                band(.rest, topInset: geometry.safeAreaInsets.top).modifier(CmsFollowScroll(tracker: scroll, by: -1))
                            }
                            band(scrollsAway ? .row : .whole, topInset: geometry.safeAreaInsets.top) { row = $0 }
                                .clipShape(CmsAboveLine(cut: scrollsAway ? staying : nil))
                        }
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(edges: .top)
                }
                .background((pageFill ?? theme.groupedGround).ignoresSafeArea())
            }
            // What scrolls up goes under the band's colour at the status and
            // navigation bars, never under the bars uncovered. Not where it is cut off above already: a strip of a gradient
            // isn't the top of the whole one, and showed as a step in it.
            .overlay(alignment: .top) {
                if !shared, !under, !scrollsAway {
                    Color.clear.frame(height: 0)
                        .background(CmsMastheadFill(style: style, theme: theme).ignoresSafeArea(edges: [.top, .horizontal]))
                        .allowsHitTesting(false)
                }
            }
            #if os(iOS)
            .modifier(CmsHostScrollEdgeEffectModifier(hide: true))
            .toolbarBackground(.hidden, for: .navigationBar)
            .modifier(CmsMastheadBars(lightContent: style.lightStatusBar))
            #endif
    }
}

#if os(iOS)
// The site's theme reaches host screens through `cmsSiteTheme`, an iOS-only key (CmsListStyleHost.swift).
public extension View {
    /// The site's masthead on a host app's own screen (a `List` or `Form`),
    /// the same band a CMS page shows: the theme's masthead style (`style`, a
    /// key of the site's `mastheads`; nil = its `defaultMasthead`), `title`
    /// big in it and `subtitle` under it, the list's first section cutting
    /// into it. The navigation bar is hidden at this screen's top. Inside
    /// `CmsAppView` the site's theme reaches host tabs (`cmsSiteTheme`);
    /// elsewhere the built-in style draws in the system's colours. Apply it
    /// before `cmsListStyle`, whose page colour would otherwise cover the band.
    ///
    /// `scroll` (`over` or `under`) and `cut` (`rounded` or `straight`) override
    /// the style's: `under` cuts the list at the cut-in line, so it scrolls under
    /// the band rather than over it, as WAC's screens do.
    ///
    /// `back` is for a screen somebody came to from another: the app's own arrow (`cmsBackArrow`), or iOS's, in the band, beside the title
    /// where the style puts it there. `page` is the colour round the cards of a screen that isn't a grouped list.
    func cmsSiteMasthead(_ title: String, subtitle: String? = nil, style: String? = nil,
                         scroll: String? = nil, cut: String? = nil, page: Color? = nil, back: (() -> Void)? = nil) -> some View {
        modifier(CmsHostMasthead(title: title, subtitle: subtitle, style: style, scroll: scroll, cut: cut, page: page, back: back))
    }
}

private struct CmsHostMasthead: ViewModifier {
    let title: String
    let subtitle: String?
    let style: String?
    let scroll: String?
    let cut: String?
    let page: Color?
    let back: (() -> Void)?
    @Environment(\.cmsSiteTheme) private var config
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.cmsBackArrow) private var arrow
    /// Set by `cmsListStyle` around this modifier: where its cards sit, for the rounded cut.
    @Environment(\.cmsListStyle) private var listStyle

    func body(content: Content) -> some View {
        let named = CmsMasthead.style(config, named: style)
        // Beside its arrow as on a page of the site's, and under it where the letters are too large for both.
        let resolved = back != nil && named.barTitleLeading && !typeSize.isAccessibilitySize ? named.placingTitle("navigationBar") : named
        let how = CmsMasthead.scrolling(resolved, scroll: scroll, cut: cut)
        let cards = listStyle?.layout == .cards
        content
            .modifier(CmsMastheadChrome(style: resolved,
                                        theme: CmsPortalTheme(config: config, effectiveDark: colorScheme == .dark),
                                        title: title, subtitle: subtitle,
                                        under: how.under, rounded: how.rounded,
                                        cutInset: cards ? 16 : nil,
                                        cutRadius: cards ? (listStyle?.cornerRadius ?? 10) : CmsMastheadChrome.formRadius,
                                        pageFill: page ?? (cards ? listStyle?.pageBackground : nil)))
            .environment(\.cmsLeadingBack, back.map { AnyView(CmsBandArrow(image: arrow, action: $0)) })
            .toolbar(.hidden, for: .navigationBar)
    }
}
#endif
