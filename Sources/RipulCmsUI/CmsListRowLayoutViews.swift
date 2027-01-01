import SwiftUI

// MARK: - Drawing a `listRow` (docs/cms-list-styles.md)

/// Opted-in floating actions can cover a value or disclosure arrow even
/// when the page has enough bottom padding to scroll the last row clear.
enum CmsFloatingActionArea: EnvironmentKey {
    static let defaultValue = CGRect.zero
    static let space = "Cms.page.floatingAction"

    static func clearance(row: CGRect, button: CGRect, rightToLeft: Bool) -> CGFloat {
        guard !row.intersection(button).isEmpty else { return 0 }
        let depth = rightToLeft ? button.maxX - row.minX : row.maxX - button.minX
        return min(row.width, ceil(depth))
    }
}

extension EnvironmentValues {
    var cmsFloatingActionFrame: CGRect {
        get { self[CmsFloatingActionArea.self] }
        set { self[CmsFloatingActionArea.self] = newValue }
    }
}

/// Only the intersecting row changes, and only on entering or leaving
/// the button's area. The card background and tap target stay full width.
struct CmsListActionClearance: ViewModifier {
    @Environment(\.cmsFloatingActionFrame) private var button
    @Environment(\.layoutDirection) private var direction
    @State private var inset: CGFloat = 0

    @ViewBuilder func body(content: Content) -> some View {
        if button.isEmpty {
            content
        } else {
            let area = button
            let rtl = direction == .rightToLeft
            content
                .padding(.trailing, inset)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    CmsFloatingActionArea.clearance(row: proxy.frame(in: .named(CmsFloatingActionArea.space)),
                                                    button: area, rightToLeft: rtl)
                } action: { inset = $0 }
        }
    }
}

/// A font in the site's family at a list style's size and weight, scaled
/// with Dynamic Type relative to `textStyle`: at the default text size it is
/// exactly the style's size.
struct CmsScaledFont: ViewModifier {
    let theme: CmsPortalTheme
    let weight: Font.Weight
    let monospaced: Bool
    /// Another of the theme's fonts than the site's own.
    let face: CmsFontFace?
    @ScaledMetric private var size: CGFloat

    init(theme: CmsPortalTheme, size: CGFloat, weight: Font.Weight, relativeTo textStyle: Font.TextStyle, monospaced: Bool = false, face: CmsFontFace? = nil) {
        self.theme = theme
        self.face = face
        self.weight = weight
        self.monospaced = monospaced
        _size = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
    }

    func body(content: Content) -> some View {
        content.font(Self.font(theme, size: size, weight: weight, monospaced: monospaced, face: face))
    }

    static func font(_ theme: CmsPortalTheme, size: CGFloat, weight: Font.Weight, monospaced: Bool, face: CmsFontFace?) -> Font {
        monospaced ? .system(size: size, weight: weight, design: .monospaced) : face?.font(exactly: size, weight: weight) ?? theme.font(exactly: size, weight: weight)
    }
}

extension CmsResolvedListStyle {
    func scaledFont(_ size: Double?, fallback: Double, weight: Double?, relativeTo textStyle: Font.TextStyle) -> CmsScaledFont {
        CmsScaledFont(theme: theme, size: CGFloat(size ?? fallback),
                      weight: CmsTypography.weight(css: weight ?? 400), relativeTo: textStyle)
    }

    // The row layout's parts, from the style (built-ins fill every one).
    var leadingWidth: CGFloat { CGFloat(style.leading?.width ?? 44) }
    var leadingAlignsTop: Bool { style.leading?.align == "top" }
    var linesGap: CGFloat { CGFloat(style.lines?.gap ?? 2) }
    var inlineImageSize: CGFloat { CGFloat(style.inlineImage?.size ?? 16) }
    var inlineImageRadius: CGFloat { CGFloat(style.inlineImage?.cornerRadius ?? 4) }
    /// `center`, `top` or `spread`.
    var trailingAlign: String { style.trailing?.align ?? "center" }
}

/// One row drawn from a grid's `listRow`: leading date block or picture,
/// title, lines, trailing value and chip, then the chevron when it drills.
/// VoiceOver reads it as one element, in that order.
struct CmsLayoutRowContent<Accessory: View>: View {
    let style: CmsResolvedListStyle
    let layout: CmsListRowLayout
    let row: [String: CmsJSON]
    let column: (String) -> CmsColumnPresentation
    var titleColor: Color? = nil
    var navigates: Bool = false
    /// Row-wide styling from `rowWide: true` column style rules (strikethrough, dimmed opacity).
    var rowStyle: CmsColumnPresentation.RowStyle = .none
    /// A row's initial and its disc's colour, drawn in the leading slot when its
    /// leading picture is missing (a Calendar Strip day's details); nil, a
    /// missing picture takes no space.
    var leadingInitial: (([String: CmsJSON]) -> (letter: String, color: Color)?)? = nil
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The leading width grows with the text, as the date in it does.
    @ScaledMetric(relativeTo: .title2) private var leadingScale: CGFloat = 1

    private var isLeadingDot: Bool {
        if case .dot? = layout.leading { return true }
        return false
    }

    private var inlineChip: Bool { layout.chipPosition == "titleTrailing" }

    private func rowColor(_ name: String?) -> Color? {
        guard let name else { return nil }
        return style.theme.resolve(column(name).value(row)?.stringValue)
    }

    private var valueColor: Color { rowColor(layout.trailing?.colorColumn) ?? style.trailingColor }

    var body: some View {
        let title = CmsListRowLayout.fill(layout.title.text, row: row, column: column)
        let titleBadgeChip = layout.titleBadge.flatMap { column($0).chip(row) }
        let badgeChips = layout.badges.compactMap { column($0).chip(row) }
        let lines = layout.lines.compactMap { line -> (CmsListRowLayout.Line, String?)? in
            let words = CmsListRowLayout.fill(line.text, row: row, column: column)
            let picture = line.image.map { column($0).pictureCandidates(row) } ?? []
            return words == nil && picture.isEmpty ? nil : (line, words)
        }
        let trailing = layout.trailing.flatMap { CmsListRowLayout.fill($0.text, row: row, column: column) }
        let chip = layout.chip.flatMap { column($0).chip(row) }
        let accent = rowColor(layout.accentColumn)

        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // At the largest text sizes the parts stack, as iOS's own rows do,
                // so nothing is cut short: the date on one line, then the title
                // and lines, then the value and chip.
                VStack(alignment: .leading, spacing: style.linesGap + 4) {
                    if case .date(let name)? = layout.leading,
                       let parts = CmsListRowLayout.dateParts(column(name).value(row), naiveIsLocal: column(name).naiveIsLocal) {
                        CmsDateBlock(style: style, parts: parts, inline: true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if case .dot(let name)? = layout.leading {
                            Circle()
                                .fill(column(name).dotColor(row, theme: style.theme))
                                .frame(width: 9, height: 9)
                                .accessibilityLabel(column(name).text(row))
                        }
                        if let titleBadgeChip {
                            CmsTitleBadgeView(theme: style.theme, chip: titleBadgeChip)
                        }
                        if let title {
                            Text(title)
                                .modifier(style.scaledFont(style.style.title?.size, fallback: 17,
                                                           weight: style.style.title?.weight, relativeTo: .body))
                                .foregroundStyle(titleColor ?? style.titleColor)
                                .strikethrough(rowStyle.strikethrough)
                        }
                    }
                    if !badgeChips.isEmpty {
                        badgeStrip(badgeChips)
                    }
                    ForEach(lines.indices, id: \.self) { i in
                        lineView(lines[i].0, words: lines[i].1)
                    }
                    HStack(spacing: 8) {
                        if let trailing {
                            Text(trailing)
                                .modifier(style.scaledFont(style.style.trailing?.size, fallback: 17,
                                                           weight: style.style.trailing?.weight, relativeTo: .body))
                                .foregroundStyle(valueColor)
                        }
                        if let chip { CmsChipView(style: style, chip: chip) }
                        Spacer(minLength: 0)
                        accessory()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cmsListRowPadding(style)
                .accessibilityElement(children: .combine)
            } else {
                standard(title: title, titleBadge: titleBadgeChip, badges: badgeChips, lines: lines, trailing: trailing, chip: chip)
            }
        }
        .modifier(CmsListActionClearance())
        .background {
            if let accent {
                accent.opacity(0.1)
                    .overlay(alignment: .leading) {
                        Capsule().fill(accent).frame(width: 4).padding(.vertical, 12).padding(.leading, 5)
                    }
            }
        }
        .opacity(rowStyle.opacity ?? 1.0)
    }

    private func standard(title: String?, titleBadge: CmsColumnPresentation.Chip?,
                          badges: [CmsColumnPresentation.Chip],
                          lines: [(CmsListRowLayout.Line, String?)], trailing: String?,
                          chip: CmsColumnPresentation.Chip?) -> some View {
        let richLayout = isLeadingDot || titleBadge != nil || inlineChip || !badges.isEmpty
        let spacing: CGFloat = isLeadingDot ? 10 : 12
        let footer = lines.last.flatMap { $0.0.spanTrailing ? $0 : nil }
        let lineCount = lines.count - (footer == nil ? 0 : 1)
        let bodyText = Group {
            VStack(alignment: .leading, spacing: richLayout ? max(style.linesGap, 4) : style.linesGap) {
                if title != nil || titleBadge != nil || (inlineChip && chip != nil) {
                    if richLayout {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if let titleBadge {
                                CmsTitleBadgeView(theme: style.theme, chip: titleBadge)
                            }
                            if let title {
                                Text(title)
                                    .modifier(style.scaledFont(style.style.title?.size, fallback: 17,
                                                               weight: style.style.title?.weight, relativeTo: .body))
                                    .foregroundStyle(titleColor ?? style.titleColor)
                                    .strikethrough(rowStyle.strikethrough)
                                    .lineSpacing(1.5)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if inlineChip, let chip {
                                Spacer(minLength: 4)
                                CmsChipView(style: style, chip: chip)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    } else if let title {
                        Text(title)
                            .modifier(style.scaledFont(style.style.title?.size, fallback: 17,
                                                       weight: style.style.title?.weight, relativeTo: .body))
                            .foregroundStyle(titleColor ?? style.titleColor)
                            .strikethrough(rowStyle.strikethrough)
                    }
                }
                if !badges.isEmpty {
                    badgeStrip(badges)
                }
                ForEach(0..<lineCount, id: \.self) { i in
                    lineView(lines[i].0, words: lines[i].1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        let values = trailingColumn(trailing, chip: inlineChip ? nil : chip)
            .fixedSize(horizontal: true, vertical: false)
        return HStack(alignment: isLeadingDot || style.leadingAlignsTop ? .top : .center, spacing: spacing) {
            leading
            if let footer {
                // Share the remaining row width below both columns. Long
                // captions can still wrap at the selected Dynamic Type size.
                VStack(alignment: .leading, spacing: style.linesGap) {
                    HStack(alignment: .top, spacing: spacing) {
                        bodyText
                        values
                    }
                    lineView(footer.0, words: footer.1)
                }
            } else {
                bodyText
                values
            }
            accessory()
            if navigates && style.chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(style.subtitleColor.opacity(0.6))
                    .accessibilityHidden(true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .cmsListRowPadding(style)
        .accessibilityElement(children: .combine)
    }

    private func badgeStrip(_ badges: [CmsColumnPresentation.Chip]) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
                CmsCompactBadgeView(theme: style.theme, chip: badge)
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var leading: some View {
        switch layout.leading {
        case .date(let name)?:
            CmsDateBlock(style: style, parts: CmsListRowLayout.dateParts(column(name).value(row), naiveIsLocal: column(name).naiveIsLocal))
                .frame(width: style.leadingWidth * leadingScale)
        case .image(let name)?:
            CmsColumnPicture(candidates: column(name).pictureCandidates(row),
                             size: style.pictureSize, cornerRadius: style.pictureSize * 0.22,
                             fallback: leadingInitial?(row).map { initialDisc($0.letter, color: $0.color) })
                .frame(width: style.leadingWidth * leadingScale)
        case .dot(let name)?:
            Circle()
                .fill(column(name).dotColor(row, theme: style.theme))
                .frame(width: 9, height: 9)
                .padding(.top, 5)
                .accessibilityLabel(column(name).text(row))
        case nil:
            EmptyView()
        }
    }

    /// An initial in the picture's place, as a marker's `initial` fallback: the
    /// letter on the colour, black or white by its luminance.
    private func initialDisc(_ letter: String, color: Color) -> AnyView {
        let size = style.pictureSize
        return AnyView(
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(color)
                .frame(width: size, height: size)
                .overlay {
                    Text(letter)
                        .font(style.theme.font(exactly: max(7, (size * 0.55).rounded()), weight: .semibold))
                        .foregroundColor(CmsDayLook.autoText(on: color))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .accessibilityHidden(true)
                .cmsInspectorID("Cms.listRow.initial")
        )
    }

    private func lineView(_ line: CmsListRowLayout.Line, words: String?) -> some View {
        HStack(spacing: 6) {
            // A row with no picture draws none (no empty square), as on the web.
            if let image = line.image, !column(image).pictureCandidates(row).isEmpty {
                CmsColumnPicture(candidates: column(image).pictureCandidates(row),
                                 size: style.inlineImageSize, cornerRadius: style.inlineImageRadius)
                    .accessibilityHidden(true)
            } else if let name = line.iconColumn, let icon = column(name).value(row)?.stringValue, !icon.isEmpty {
                CmsMarkerView(candidates: [], color: rowColor(line.colorColumn) ?? style.theme.primary,
                              size: style.inlineImageSize, request: 0, cache: nil, fallback: .icon(icon),
                              rounded: style.inlineImageRadius < style.inlineImageSize / 2)
                    .accessibilityHidden(true)
            }
            if let words {
                Text(words)
                    .modifier(line.caption
                              ? style.scaledFont(style.style.subtitle?.size, fallback: 12,
                                                 weight: style.style.subtitle?.weight, relativeTo: .caption)
                              : style.scaledFont(style.style.lines?.size, fallback: 15,
                                                 weight: style.style.lines?.weight, relativeTo: .subheadline))
                    .foregroundStyle(line.caption ? style.subtitleColor : style.color(style.style.lines?.color) ?? style.subtitleColor)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private func trailingColumn(_ value: String?, chip: CmsColumnPresentation.Chip?) -> some View {
        if value != nil || chip != nil {
            let valueText = value.map { words in
                Text(words)
                    .modifier(style.scaledFont(style.style.trailing?.size, fallback: 17,
                                               weight: style.style.trailing?.weight, relativeTo: .body))
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
            }
            let chipView = chip.map { CmsChipView(style: style, chip: $0) }
            switch style.trailingAlign {
            case "spread":
                VStack(alignment: .trailing, spacing: 6) {
                    valueText
                    Spacer(minLength: 0)
                    chipView
                }
                .frame(maxHeight: .infinity)
            case "top":
                VStack(alignment: .trailing, spacing: 6) {
                    valueText
                    chipView
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
            default:
                VStack(alignment: .trailing, spacing: 6) {
                    valueText
                    chipView
                }
            }
        }
    }
}

/// The date block: the weekday small over the day of the month large.
struct CmsDateBlock: View {
    let style: CmsResolvedListStyle
    let parts: (weekday: String, day: String)?
    /// Side by side ("SUN 25"), for the stacked row at the largest text sizes.
    var inline = false

    var body: some View {
        let top = style.style.leading?.date?.top
        let bottom = style.style.leading?.date?.bottom
        let layout = inline ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                            : AnyLayout(VStackLayout(spacing: 0))
        layout {
            if let parts {
                Text(top?.uppercase == true ? parts.weekday.uppercased() : parts.weekday)
                    .modifier(style.scaledFont(top?.size, fallback: 12, weight: top?.weight, relativeTo: .caption))
                    .tracking(CGFloat(top?.letterSpacing ?? 0))
                    .foregroundStyle(style.color(top?.color) ?? style.subtitleColor)
                Text(parts.day)
                    .modifier(style.scaledFont(bottom?.size, fallback: 22, weight: bottom?.weight, relativeTo: .title2))
                    .foregroundStyle(style.color(bottom?.color) ?? style.titleColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

/// A column's chip: filled, outlined or tinted, with an optional icon.
/// Colour, first that is set: the matching rule's, the lozenge's, the
/// style's `chip.color`, the palette's primary.
struct CmsChipView: View {
    let style: CmsResolvedListStyle
    let chip: CmsColumnPresentation.Chip

    var body: some View {
        let s = style.style.chip
        let colours = CmsChipView.colours(chip, style: style)
        let radius = CGFloat(s?.cornerRadius ?? 999)
        let shape = RoundedRectangle(cornerRadius: min(radius, 999), style: .continuous)
        HStack(spacing: 4) {
            if let symbol = CmsNavIcon.symbol(for: chip.icon) {
                Image(systemName: symbol)
                    .font(.system(size: CGFloat(s?.iconSize ?? 14), weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(chip.text)
                .modifier(style.scaledFont(s?.size, fallback: 12, weight: s?.weight, relativeTo: .caption))
                .lineLimit(1)
        }
        .foregroundStyle(colours.text)
        .padding(.horizontal, CGFloat(s?.paddingHorizontal ?? 8))
        .padding(.vertical, CGFloat(s?.paddingVertical ?? 2))
        .background(shape.fill(colours.fill))
        .overlay {
            if let border = colours.border {
                shape.strokeBorder(border, lineWidth: CGFloat(s?.borderWidth ?? 1))
            }
        }
        .cmsInspectorID("Cms.listRow.chip")
    }

    /// The variant: the column's lozenge, else the style's, else filled.
    static func variant(_ chip: CmsColumnPresentation.Chip, style: CmsResolvedListStyle) -> String {
        chip.variant ?? style.style.chip?.variant ?? "filled"
    }

    /// Fill, text and border colours for a chip.
    static func colours(_ chip: CmsColumnPresentation.Chip, style: CmsResolvedListStyle)
        -> (fill: Color, text: Color, border: Color?) {
        let theme = style.theme
        let base = style.color(style.style.chip?.color) ?? theme.primary
        let fg = theme.resolve(chip.fg)
        let bg = theme.resolve(chip.bg)
        switch variant(chip, style: style) {
        case "outlined":
            let c = fg ?? bg ?? base
            return (.clear, c, c)
        case "tinted":
            let c = fg ?? bg ?? base
            return (c.opacity(0.12), c, nil)
        default:
            let fill = bg ?? fg ?? base
            return (fill, (bg != nil ? fg : nil) ?? .white, nil)
        }
    }
}

/// Compact monospace/neutral record-key capsule shown ahead of a row's title (`listRow.titleBadge`).
struct CmsTitleBadgeView: View {
    let theme: CmsPortalTheme
    let chip: CmsColumnPresentation.Chip

    var body: some View {
        let fg = theme.resolve(chip.fg) ?? theme.textSecondary
        let fill: Color = if let bg = theme.resolve(chip.bg) {
            bg
        } else if let explicitFg = theme.resolve(chip.fg) {
            explicitFg.opacity(0.14)
        } else {
            theme.surfaceMuted
        }
        Text(chip.text)
            .font(.caption.weight(.semibold).monospaced())
            .lineLimit(1)
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background { CmsCapsuleSurface(color: fill) }
            .fixedSize(horizontal: true, vertical: false)
            .cmsInspectorID("Cms.listRow.titleBadge")
    }
}

/// Compact metadata capsule shown in `listRow.badges` (neutral muted pill by default, tinted when a column/rule sets colour).
struct CmsCompactBadgeView: View {
    let theme: CmsPortalTheme
    let chip: CmsColumnPresentation.Chip

    var body: some View {
        let explicitFg = theme.resolve(chip.fg)
        let explicitBg = theme.resolve(chip.bg)
        let fg = explicitFg ?? theme.textSecondary
        let fill: Color = if let explicitBg {
            explicitBg
        } else if let explicitFg {
            explicitFg.opacity(0.14)
        } else {
            theme.surfaceMuted
        }
        let bold = explicitFg != nil || explicitBg != nil || chip.icon != nil
        HStack(spacing: 3) {
            if let symbol = CmsNavIcon.symbol(for: chip.icon) {
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(chip.text)
                .font(.caption2.weight(bold ? .semibold : .regular))
                .lineLimit(1)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background { CmsCapsuleSurface(color: fill) }
        .cmsInspectorID("Cms.listRow.badge")
    }
}

private struct CmsPictureRequest: Equatable {
    let candidates: [CmsCalendarDecorations.ImageCandidate]
    let size: Int
    let runtime: ObjectIdentifier
    let session: UUID?
    let localRevision: Int

    @MainActor init(_ candidates: [CmsCalendarDecorations.ImageCandidate], _ size: Int, _ runtime: CmsRuntime, localRevision: Int = 0) {
        self.candidates = candidates
        self.size = size
        self.runtime = ObjectIdentifier(runtime)
        self.session = runtime.client.launchSession?.id
        self.localRevision = localRevision
    }
}

func cmsCandidatesUseLocalOrSource(_ candidates: [CmsCalendarDecorations.ImageCandidate]) -> Bool {
    candidates.contains {
        switch $0 {
        case .source: return true
        case .url(let u): return u.hasPrefix("cms-local-image://")
        }
    }
}

/// A column's picture: the first of its candidates that loads, through the
/// page's image cache (the calendar's), else an empty rounded square.
struct CmsColumnPicture: View {
    let candidates: [CmsCalendarDecorations.ImageCandidate]
    let size: CGFloat
    let cornerRadius: CGFloat
    /// Drawn instead when there is no picture, so the place is kept; nil, none is.
    var fallback: AnyView? = nil
    /// A glyph: the picture's shape in this colour, fitted whole (an app's own icon).
    var template: Color? = nil
    /// A glyph in the colour of what it stands in, as a symbol is.
    var isGlyph = false
    /// Fitted whole rather than filling the square (an icon with its own colours).
    var fit = false
    @EnvironmentObject private var runtime: CmsRuntime
    @State private var delivered: (CmsPictureRequest, CmsPictureLoad)?
    @State private var localRevision: Int = 0

    var body: some View {
        let reactive = cmsCandidatesUseLocalOrSource(candidates)
        let key = CmsPictureRequest(candidates, CmsCalendarDecorations.imageRequestSize(Double(size)), runtime,
                                    localRevision: reactive ? localRevision : 0)
        let load = delivered?.0 == key ? (delivered?.1 ?? .loading) : .loading
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            switch CmsImageCache.shared.cached(candidates).map(CmsPictureLoad.loaded) ?? load {
            case .loaded(let image):
                if let template {
                    Image(cmsPlatformImage: image).renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(template)
                        .frame(width: size, height: size)
                } else if isGlyph {
                    Image(cmsPlatformImage: image).renderingMode(.template).resizable().scaledToFit()
                        .frame(width: size, height: size)
                } else if fit {
                    Image(cmsPlatformImage: image).resizable().scaledToFit()
                        .frame(width: size, height: size)
                } else {
                    Image(cmsPlatformImage: image).resizable().scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(shape)
                }
            case .loading:
                // Holds the place, invisibly: nothing flashes before a picture.
                Color.clear.frame(width: size, height: size)
            case .none:
                // A 404, a failed load or no candidate: the fallback, else no picture and no space.
                if let fallback { fallback } else { EmptyView() }
            }
        }
        .task(id: key) {
            let image = await CmsMarkerImageCache.forPage(runtime).resolve(candidates, size: key.size)
            if !Task.isCancelled { delivered = (key, CmsPictureLoad(image)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: CmsLocalImageStore.changedNotification)) { _ in // perf-ok: event-driven notification on local image change
            if reactive { localRevision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: CmsLocalImageStore.preferenceChangedNotification)) { _ in // perf-ok: event-driven notification on preference change
            if reactive { localRevision += 1 }
        }
    }
}

/// Where a column's picture is: loading, loaded, or none to draw.
enum CmsPictureLoad {
    case loading
    case loaded(CmsPlatformImage)
    case none

    init(_ image: CmsPlatformImage?) {
        self = image.map(CmsPictureLoad.loaded) ?? .none
    }

    var takesSpace: Bool {
        if case .none = self { return false }
        return true
    }
}

/// A picture field's image from its column's image chain (`image.chain`),
/// filling its frame: the first candidate that loads, else a placeholder.
/// On UIKit, loaded images render through `CmsLeafDataImageView` so rounded/circular
/// photos composite on a single leaf `CALayer` with zero offscreen `roundedClip` passes.
struct CmsChainImage: View {
    let candidates: [CmsCalendarDecorations.ImageCandidate]
    var fit: String = "cover"
    var align: String = "center"
    var cornerRadius: CGFloat = 0
    var isCircle: Bool = false
    /// Nothing drawn while there is no picture, in place of a muted square.
    var clearPlaceholder: Bool = false
    var requestSize: Int = 240
    /// A ground for the picture, drawn once it is there and not before.
    var loadedBackground: Color? = nil
    @EnvironmentObject private var runtime: CmsRuntime
    /// The picture with what it was asked for, so a view given another record never shows the last one's.
    @State private var delivered: (CmsPictureRequest, CmsPlatformImage)?
    @State private var localRevision: Int = 0

    private var singleDirectAvatarURL: String? {
        guard isCircle, candidates.count == 1, case .url(let raw) = candidates[0],
              raw.hasPrefix("https://") || raw.hasPrefix("http://") else { return nil }
        return raw
    }

    private func resolvedImage(_ key: CmsPictureRequest) -> CmsPlatformImage? {
        if let kept = CmsImageCache.shared.cached(candidates) { return kept }
        if delivered?.0 == key { return delivered?.1 }
        return singleDirectAvatarURL.flatMap { RipulAvatarImageCache.shared.cachedImage(for: $0) }
    }

    var body: some View {
        let reactive = cmsCandidatesUseLocalOrSource(candidates)
        let key = CmsPictureRequest(candidates, requestSize, runtime, localRevision: reactive ? localRevision : 0)
        Group {
            if let shown = resolvedImage(key) {
                if let loadedBackground {
                    // In the picture's own shape: a plain colour behind a rounded one showed square corners on a dark page.
                    ground.fill(loadedBackground).overlay { picture(shown) }
                } else {
                    picture(shown)
                }
            } else if clearPlaceholder || loadedBackground != nil {
                Color.clear
            } else {
                runtime.theme.surfaceMuted
            }
        }
        .task(id: key) {
            guard !candidates.isEmpty else { delivered = nil; return }
            let image: CmsPlatformImage?
            if let url = singleDirectAvatarURL {
                if let kept = RipulAvatarImageCache.shared.cachedImage(for: url) {
                    image = kept
                } else {
                    image = await RipulAvatarImageCache.shared.load(urlString: url)
                }
            } else {
                image = await CmsMarkerImageCache.forPage(runtime).resolve(candidates, size: requestSize)
            }
            if !Task.isCancelled { delivered = image.map { (key, $0) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: CmsLocalImageStore.changedNotification)) { _ in // perf-ok: event-driven notification on local image change
            if reactive { localRevision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: CmsLocalImageStore.preferenceChangedNotification)) { _ in // perf-ok: event-driven notification on preference change
            if reactive { localRevision += 1 }
        }
    }

    private var ground: AnyShape { isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)) }

    @ViewBuilder private func picture(_ shown: CmsPlatformImage) -> some View {
        #if canImport(UIKit)
        CmsLeafDataImageView(
            image: shown,
            fit: fit == "contain",
            align: align,
            cornerRadius: cornerRadius,
            isCircle: isCircle
        )
        #else
        if fit == "contain" {
            Image(cmsPlatformImage: shown).resizable().scaledToFit()
        } else {
            Image(cmsPlatformImage: shown).resizable().scaledToFill()
        }
        #endif
    }
}

/// A foreground layer so a missing or pending picture leaves the existing badge intact.
struct CmsBadgePicture: View {
    let row: [String: CmsJSON]
    let chain: [CmsCalendarDecorations.ImageEntry]
    let background: String?
    let size: CGFloat
    let radius: CGFloat
    @EnvironmentObject private var runtime: CmsRuntime

    var body: some View {
        let sources = CmsCalendarDecorations.imageCandidates(row, chain)
        if !sources.isEmpty {
            CmsChainImage(candidates: sources, fit: "contain",
                          clearPlaceholder: true,
                          requestSize: CmsCalendarDecorations.imageRequestSize(Double(size)),
                          loadedBackground: background.flatMap { runtime.color($0) } ?? runtime.theme.paper)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: radius))
                .accessibilityHidden(true)
        }
    }
}
