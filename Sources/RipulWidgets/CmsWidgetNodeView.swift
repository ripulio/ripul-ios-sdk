#if canImport(WidgetKit) && os(iOS)
import SwiftUI
import WidgetKit

// Draws a resolved tree in a widget: plain SwiftUI, with no runtime, gestures or
// layers, none of which a widget has. CmsPrimitiveView is the pages' renderer.

/// The site's palette and font as the snapshot carries them.
struct CmsWidgetPalette {
    let look: CmsWidgetLook
    let isDark: Bool
    /// The font's face for each weight. One this extension doesn't have is left out, for the system's.
    let faces: [String: String]

    init(look: CmsWidgetLook, isDark: Bool) {
        self.look = look
        self.isDark = isDark
        faces = (look.fonts ?? [:]).filter { UIFont(name: $0.value, size: 12) != nil } // theme-exempt: only asks whether the site's font is here
    }

    /// Before the app has left the site's colours, the system's own.
    func color(_ role: CmsPaletteRole) -> Color {
        let colours = isDark ? look.dark : look.light
        if let color = colours[role.rawValue].flatMap(Color.init(widgetHex:)) { return color }
        // A colour's wash or ink is worked out here: the look holds the colours themselves.
        if let name = CmsColourName(role.rawValue), let variant = name.variant,
           let c = colours[name.role?.rawValue ?? "color.\(name.name)"].flatMap(Color.widgetChannels) {
            let v = variant.of(r: c.r, g: c.g, b: c.b)
            return Color(.sRGB, red: v.r, green: v.g, blue: v.b, opacity: v.a)
        }
        switch role {
        case .primary, .secondary, .accent, .tint: return .accentColor
        case .background, .paper: return Color(uiColor: .systemBackground) // theme-exempt: a widget before the site's colours arrive
        case .surfaceMuted: return Color(uiColor: .secondarySystemBackground) // theme-exempt: as above
        case .divider: return Color(uiColor: .separator) // theme-exempt: as above
        case .text: return .primary // theme-exempt: as above
        case .mutedText: return .secondary // theme-exempt: as above
        case .success: return .green // theme-exempt: as above
        case .warning: return .orange // theme-exempt: as above
        case .error: return .red // theme-exempt: as above
        default:
            switch role.rawValue {
            case "color.common.white": return .white // theme-exempt: the colour the site names
            case "color.common.black": return .black // theme-exempt: the colour the site names
            default: return color(.mutedText) // One the site doesn't have, as on its pages.
            }
        }
    }

    func color(_ spec: CmsPrimitive.ColorSpec?, default role: CmsPaletteRole) -> Color {
        switch spec {
        case .role(let r)?: return color(r)
        case .onFill?: return .white // theme-exempt: ink on a solid tile, as on the pages
        case .hex(let hex)?: return Color(widgetHex: hex) ?? color(role)
        case .tint(let name)?: return Self.tints[name] ?? color(role)
        case nil: return color(role)
        }
    }

    // theme-exempt: named tints are data on the site's rows
    private static let tints: [String: Color] = [
        "blue": .blue, "indigo": .indigo, "purple": .purple, "orange": .orange, "green": .green, "teal": .teal, // theme-exempt: data
        "cyan": .cyan, "mint": .mint, "pink": .pink, "red": .red, "yellow": .yellow, "gray": .gray, "brown": .brown, // theme-exempt: data
    ]
}

extension Color {
    /// `#RRGGBB` or `#RRGGBBAA`.
    init?(widgetHex hex: String) {
        guard let c = Self.widgetChannels(hex) else { return nil }
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }

    static func widgetChannels(_ hex: String) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard hex.hasPrefix("#"), hex.count == 7 || hex.count == 9, let n = UInt64(hex.dropFirst(), radix: 16) else { return nil }
        let v = hex.count == 7 ? (n << 8) | 0xFF : n
        func channel(_ shift: UInt64) -> Double { Double((v >> shift) & 0xFF) / 255 }
        return (channel(24), channel(16), channel(8), channel(0))
    }
}

struct CmsWidgetEntryView: View {
    var entry: CmsWidgetEntry
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetContentMargins) private var margins
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let palette = CmsWidgetPalette(look: entry.look, isDark: scheme == .dark)
        let ground = entry.root?.background
        Group {
            if let root {
                CmsWidgetNodeView(node: root, palette: palette, now: entry.date, linkBase: family == .systemSmall ? nil : entry.linkBase)
            } else {
                // Removed from the site, or no layout for this size.
                Text("Not available").font(.footnote).foregroundStyle(palette.color(.mutedText)) // theme-exempt: a widget has the site's palette, not the host's theme
            }
        }
        // iOS's own margins, unless the layout has its own `padding`.
        .padding(entry.root?.padding == nil ? margins : EdgeInsets())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(entry.linkBase.flatMap { entry.link?.url(base: $0) })
        .containerBackground(for: .widget) {
            palette.color(ground, default: .paper).opacity(ground == nil ? 1 : entry.root?.backgroundOpacity ?? 1)
        }
    }

    /// The outermost node's background is the whole widget's, out to its edges and gone where
    /// iOS removes it (StandBy, a tinted Home Screen), so it isn't drawn again inside the margins. Its
    /// tap is the whole widget's too.
    private var root: CmsPrimitive? {
        var root = entry.root
        root?.background = nil
        root?.tap = nil
        return root
    }
}

struct CmsWidgetNodeView: View {
    let node: CmsPrimitive
    let palette: CmsWidgetPalette
    let now: Date
    /// What the app's links start with. nil in a small widget, where iOS allows no tap but the whole widget's.
    var linkBase: String?
    /// In an overlay, where it may lie behind words.
    var layered = false
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if let link { Link(destination: link) { box } } else { box }
    }

    /// This part's own tap.
    private var link: URL? {
        guard let linkBase, let open = node.tap?.objectValue?["open"] else { return nil }
        return CmsWidgetLink(open, from: node.row ?? [:])?.url(base: linkBase)
    }

    private var box: some View {
        framed
            .background { background }
            .overlay { border }
            .opacity(opacity)
            .accessibilityHidden(node.hidden)
            .modifier(Label(text: node.label))
    }

    private struct Label: ViewModifier {
        var text: String?
        func body(content: Content) -> some View {
            if let text { content.accessibilityElement(children: .ignore).accessibilityLabel(text) } else { content }
        }
    }

    // MARK: The box

    private var framed: some View {
        content
            .padding(EdgeInsets(top: node.padding?.top ?? 0, leading: node.padding?.leading ?? 0,
                                bottom: node.padding?.bottom ?? 0, trailing: node.padding?.trailing ?? 0))
            .frame(width: points(node.width), height: points(node.height), alignment: boxAlignment)
            .frame(maxWidth: node.width == .fill ? .infinity : nil, minHeight: node.minHeight.map { CGFloat($0) },
                   maxHeight: node.height == .fill ? .infinity : nil, alignment: boxAlignment)
    }

    private func points(_ size: CmsPrimitive.Size) -> CGFloat? {
        if case .points(let n) = size { return CGFloat(n) }
        return nil
    }

    private var boxAlignment: Alignment {
        switch node.kind {
        case "text", "time": return Alignment(horizontal: horizontal(node.align), vertical: .center)
        case "stack": return Alignment(horizontal: horizontal(node.align), vertical: .top)
        case "overlay", "shape", "icon": return .center
        default: return .leading
        }
    }

    private var outline: AnyShape {
        if let r = node.radius, r < 999 { return AnyShape(RoundedRectangle(cornerRadius: CGFloat(r), style: .continuous)) }
        return node.radius == nil ? AnyShape(Rectangle()) : AnyShape(Capsule())
    }

    @ViewBuilder
    private var background: some View {
        if let spec = node.background {
            outline.fill(palette.color(spec, default: .surfaceMuted).opacity(ground(node.backgroundOpacity ?? 1)))
        }
    }

    /// On a tinted or clear Home Screen, and the Lock Screen, iOS keeps only how solid a view
    /// is, not its colour: a solid ground would hide what is written on it.
    private func ground(_ opacity: Double) -> Double { mode == .fullColor ? opacity : Swift.min(opacity, 0.22) }

    /// Faint words wash out there, so they are drawn in full.
    private var opacity: Double {
        let words = ["text", "time", "badge", "stack", "row", "grid"].contains(node.kind)
        return mode != .fullColor && words ? 1 : node.opacity ?? 1
    }

    /// What takes the person's tint there: the site's own colours.
    private var branded: Bool { branded(node.color) }
    private func branded(_ color: CmsPrimitive.ColorSpec?) -> Bool {
        guard case .role(let role)? = color else { return false }
        return [.primary, .secondary, .accent, .tint].contains(role)
    }

    @ViewBuilder
    private var border: some View {
        if let spec = node.border {
            outline.stroke(palette.color(spec, default: .divider).opacity(node.borderOpacity ?? 1), lineWidth: node.borderWidth ?? 1)
        }
    }

    // MARK: Each kind

    @ViewBuilder
    private var content: some View {
        switch node.kind {
        case "stack":
            VStack(alignment: horizontal(node.align), spacing: gap) { children }
        case "row":
            HStack(alignment: vertical(node.align), spacing: gap) { children }
        case "grid":
            grid
        case "overlay":
            ZStack(alignment: place(node.align) ?? .center) {
                ForEach(node.children ?? []) { child in
                    if let at = place(child.place) {
                        view(child, layered: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: at)
                    } else {
                        view(child, layered: true)
                    }
                }
            }
        case "spacer":
            Spacer(minLength: CGFloat(node.min ?? 0))
        case "text":
            styled(node.pieces.map(inPieces) ?? Text(node.text ?? ""))
        case "time":
            time
        case "image":
            image
        case "bars":
            bars
        case "icon":
            icon(node.sf, node.name, node.material)
                .font(.system(size: CGFloat(node.size ?? 20))) // theme-exempt: an icon's size is the site's
                .foregroundStyle(palette.color(node.color, default: .text))
                .widgetAccentable(branded)
                .rotationEffect(.degrees(node.rotate ?? 0))
        case "shape":
            shape.fill(palette.color(node.fill, default: .surfaceMuted).opacity(layered ? ground(1) : 1))
                .widgetAccentable(branded(node.fill))
        case "badge":
            badge
        case "divider":
            Rectangle().fill(palette.color(node.color, default: .divider)).frame(height: 0.5)
                .padding(.leading, CGFloat(node.insetLeading ?? 0))
        case "meter":
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.color(node.trackColor, default: .surfaceMuted).opacity(ground(1)))
                    Capsule().fill(palette.color(node.color, default: .primary))
                        .frame(width: box.size.width * CGFloat(node.meterFraction ?? 0))
                }
            }
        default:
            EmptyView()
        }
    }

    private var gap: CGFloat { CGFloat(node.gap ?? 0) }

    private func view(_ child: CmsPrimitive, layered: Bool = false) -> AnyView {
        AnyView(CmsWidgetNodeView(node: child, palette: palette, now: now, linkBase: link == nil ? linkBase : nil, layered: layered))
    }

    /// A spacer has only the room the rest leave: on equal terms it takes a share of the height, and the words
    /// beside it are cut short. In a row, as on a page, what fits its content has its width before what fills.
    private var children: some View {
        ForEach(node.children ?? []) { child in
            view(child).layoutPriority(child.kind == "spacer" ? -1 : node.kind == "row" ? child.rowPriority : 0)
        }
    }

    private var grid: some View {
        let items = node.children ?? [], columns = Swift.max(1, node.columns ?? 2)
        return Grid(alignment: .topLeading, horizontalSpacing: gap, verticalSpacing: CGFloat(node.rowGap ?? node.gap ?? 0)) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(items[start..<Swift.min(start + columns, items.count)]) { child in
                        view(child).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// Ticked by the system, with no reload. A countdown over a day away reads in
    /// days (the timeline has a moment for each), since a clock of "71:04:12" says little.
    @ViewBuilder
    private var time: some View {
        if let moment = node.moment {
            let left = moment.timeIntervalSince(now)
            if node.countsUp {
                styled(Text(moment, style: .timer).monospacedDigit())
            } else if left > 86_400 {
                let days = CmsWidgetTimeline.days(from: now, to: moment)
                styled(Text(days == 1 ? "1 day" : "\(days) days"))
            } else {
                styled(Text(timerInterval: Swift.min(now, moment)...moment, countsDown: true).monospacedDigit())
            }
        }
    }

    private func styled(_ text: Text) -> some View {
        let digits = node.monospacedDigits ? text.monospacedDigit() : text
        return (node.italic ? digits.italic() : digits)
            .font(font(node.style, weight))
            // A widget drew a text style's weight as regular when it came only with the font.
            .fontWeight(palette.faces[weight] == nil && node.pieces == nil ? Self.weights[weight] : nil)
            .foregroundStyle(palette.color(node.color, default: .text))
            .widgetAccentable(branded)
            .multilineTextAlignment(node.align == "center" ? .center : node.align == "trailing" ? .trailing : .leading)
            .lineLimit(node.lines)
            .minimumScaleFactor(CGFloat(node.minScale ?? 1))
    }

    /// A text in pieces, in one run of words: each with the weight, the colour or the line it was given.
    private func inPieces(_ pieces: [CmsPrimitive.TextPiece]) -> Text {
        Text(pieces.reduce(into: AttributedString()) { whole, piece in
            var words = AttributedString(piece.text)
            let own = piece.weight ?? weight, lettering = font(node.style, own)
            let weighed = palette.faces[own] == nil ? lettering.weight(Self.weights[own] ?? .regular) : lettering
            words.font = piece.italic ? weighed.italic() : weighed
            if let colour = piece.color { words.foregroundColor = palette.color(colour, default: .text) }
            if piece.underline { words.underlineStyle = .single }
            if piece.strikethrough { words.strikethroughStyle = .single }
            whole += words
        })
    }

    private static let weights: [String: Font.Weight] = ["regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold]

    private var weight: String {
        if let weight = node.weight, Self.weights[weight] != nil { return weight }
        return node.style == "headline" ? "semibold" : "regular"
    }

    /// The site's own font where it has one, at the size of the system's text style.
    private func font(_ style: String?, _ weight: String) -> Font {
        let (textStyle, size) = Self.textStyle(style)
        if let face = palette.faces[weight] { return .custom(face, size: size, relativeTo: textStyle) } // theme-exempt: the site's font, in a widget
        return style == "display" ? .system(size: size) : .system(textStyle) // theme-exempt: the site's text style, in a widget
    }

    private static func textStyle(_ style: String?) -> (Font.TextStyle, CGFloat) {
        switch style {
        case "display": return (.largeTitle, 56)
        case "largeTitle": return (.largeTitle, 34)
        case "title": return (.title, 28)
        case "title2": return (.title2, 22)
        case "title3": return (.title3, 20)
        case "headline": return (.headline, 17)
        case "callout": return (.callout, 16)
        case "subheadline": return (.subheadline, 15)
        case "footnote": return (.footnote, 13)
        case "caption": return (.caption, 12)
        case "caption2": return (.caption2, 11)
        default: return (.body, 17)
        }
    }

    /// A picture in the extension's own assets. One it doesn't have draws nothing.
    @ViewBuilder
    private var image: some View {
        if let picture = node.asset.flatMap({ UIImage(named: $0) }) {
            let art = Image(uiImage: node.template ? picture.withRenderingMode(.alwaysTemplate) : picture).resizable()
            Group {
                // A tinted Home Screen would make a picture one flat shape.
                if #available(iOS 18, *) { art.widgetAccentedRenderingMode(.desaturated) } else { art }
            }
            .aspectRatio(contentMode: node.fit == "fit" ? .fit : .fill)
            .foregroundStyle(palette.color(node.color, default: .text))
            .clipShape(node.shape == "circle" ? AnyShape(Circle()) : outline)
        }
    }

    /// Each bar stands on its label, and the tallest reaches the top.
    private var bars: some View {
        let width = CGFloat(node.barWidth ?? 4)
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(node.bars.enumerated()), id: \.offset) { _, bar in
                VStack(spacing: 2) {
                    GeometryReader { box in
                        RoundedRectangle(cornerRadius: width / 2, style: .continuous)
                            .fill(palette.color(bar.color, default: .primary))
                            .frame(width: width, height: box.size.height * CGFloat(bar.share))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                    if !bar.label.isEmpty {
                        Text(bar.label)
                            .font(font(node.style, weight))
                            .fontWeight(palette.faces[weight] == nil ? Self.weights[weight] : nil)
                            .foregroundStyle(palette.color(node.titleColor, default: .text))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func icon(_ sf: String?, _ name: String?, _ material: String?) -> some View {
        // A name the table lacks may be an SF Symbol's own; one iOS doesn't know draws nothing.
        if let symbol = sf ?? [name, material].compactMap({ $0 }).first.map({ CmsIconSymbols.table[$0] ?? $0 }) {
            Image(systemName: symbol)
        }
    }

    private var badge: some View {
        let color = palette.color(node.color, default: .primary)
        return HStack(spacing: 4) {
            icon(node.sf, node.icon, node.material)
            Text(node.text ?? "").lineLimit(1)
        }
        .font(font("caption2", "semibold"))
        .fontWeight(palette.faces["semibold"] == nil ? .semibold : nil)
        .foregroundStyle(node.look == "filled" ? Color.white : color) // theme-exempt: ink on a solid badge
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background { Capsule().fill(color.opacity(ground(node.look == "filled" ? 1 : 0.15))) }
    }

    private var shape: AnyShape {
        switch node.shape {
        case "circle": return AnyShape(Circle())
        case "capsule": return AnyShape(Capsule())
        default: return AnyShape(RoundedRectangle(cornerRadius: CGFloat(node.radius ?? 0), style: .continuous))
        }
    }

    // MARK: Alignments

    private func horizontal(_ align: String?) -> HorizontalAlignment {
        align == "center" ? .center : align == "trailing" ? .trailing : .leading
    }

    private func vertical(_ align: String?) -> VerticalAlignment {
        switch align {
        case "top": return .top
        case "bottom": return .bottom
        case "baseline": return .firstTextBaseline
        default: return .center
        }
    }

    private func place(_ name: String?) -> Alignment? {
        switch name {
        case "topLeading": return .topLeading
        case "top": return .top
        case "topTrailing": return .topTrailing
        case "leading": return .leading
        case "center": return .center
        case "trailing": return .trailing
        case "bottomLeading": return .bottomLeading
        case "bottom": return .bottom
        case "bottomTrailing": return .bottomTrailing
        default: return nil
        }
    }
}
#endif
