import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Swift twin of resolveLayout.ts — maps the CMS layout vocabulary
/// (hug / fill / fixed, container frames, CSS-ish size values) onto SwiftUI.
package enum CmsCss {
    /// SPACING_SCALE in spacingTokens.ts.
    static let spacingScale: [String: CGFloat] = [
        "spacing.xs": 0.5, "spacing.sm": 1, "spacing.md": 2, "spacing.lg": 3, "spacing.xl": 6,
    ]

    /// Parse a CSS length ("12px", "12", "1rem", "spacing.md") to points.
    /// Percentages and other tokens return nil — callers fall back to
    /// natural sizing.
    package static func points(_ value: String?) -> CGFloat? {
        guard var v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        // Spacing tokens (spacingTokens.ts) resolve through theme.spacing (8).
        if let multiple = spacingScale[v] { return multiple * 8 }
        var scale: CGFloat = 1
        if v.hasSuffix("px") { v = String(v.dropLast(2)) }
        else if v.hasSuffix("rem") { v = String(v.dropLast(3)); scale = 16 }
        else if v.hasSuffix("%") { return nil }
        guard let n = Double(v) else { return nil }
        return CGFloat(n) * scale
    }

    /// Parse CSS padding shorthand (1–4 values) into EdgeInsets. Each value may
    /// be a length, a spacing token, or a CSS expression (`max(24px, calc(50% - 580px))`)
    /// read at `width` (percentages are of it) and `height` (`vh`).
    static func insets(_ value: String?, width: CGFloat = 390, height: CGFloat? = nil) -> EdgeInsets? {
        guard let value, !value.isEmpty else { return nil }
        let parts = topLevelParts(value).map { points($0) ?? CmsCssLength.points($0, viewport: width, viewportHeight: height, percentOf: width) ?? 0 }
        switch parts.count {
        case 1: return EdgeInsets(top: parts[0], leading: parts[0], bottom: parts[0], trailing: parts[0])
        case 2: return EdgeInsets(top: parts[0], leading: parts[1], bottom: parts[0], trailing: parts[1])
        case 3: return EdgeInsets(top: parts[0], leading: parts[1], bottom: parts[2], trailing: parts[1])
        case 4: return EdgeInsets(top: parts[0], leading: parts[3], bottom: parts[2], trailing: parts[1])
        default: return nil
        }
    }

    /// A CSS value list split at its top-level spaces, so `max(24px, calc(50% - 580px))` stays one part.
    static func topLevelParts(_ value: String) -> [String] {
        var parts: [String] = [], current = "", depth = 0
        for ch in value {
            if ch == "(" { depth += 1 } else if ch == ")" { depth = max(0, depth - 1) }
            if ch == " " && depth == 0 {
                if !current.isEmpty { parts.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Parse #rgb/#rrggbb/#rrggbbaa hex and rgb()/rgba() colours. Theme
    /// tokens (`color.*`) resolve through `CmsPortalTheme`; named CSS colours
    /// are not resolved natively yet — nil means "no paint".
    package static func color(_ value: String?) -> Color? {
        rgba(value)?.color
    }

    /// Components of a hex or rgb()/rgba() colour (0…1). Shared by `color`
    /// and the theme's MUI colour maths (darken / alpha / contrast).
    static func rgba(_ value: String?) -> CmsRGBA? {
        guard let raw = value?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if raw.hasPrefix("#") {
            var v = String(raw.dropFirst())
            if v.count == 3 || v.count == 4 { v = v.map { "\($0)\($0)" }.joined() }
            guard v.count == 6 || v.count == 8, let bits = UInt64(v, radix: 16) else { return nil }
            let hasAlpha = v.count == 8
            let r = Double((bits >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
            let g = Double((bits >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
            let b = Double((bits >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
            let a = hasAlpha ? Double(bits & 0xFF) / 255 : 1
            return CmsRGBA(r: r, g: g, b: b, a: a)
        }
        let lower = raw.lowercased()
        guard lower.hasPrefix("rgb"), let open = lower.firstIndex(of: "("), lower.hasSuffix(")") else { return nil }
        let inner = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
        let parts = inner
            .replacingOccurrences(of: "/", with: " ")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map(String.init)
        guard parts.count == 3 || parts.count == 4 else { return nil }
        func channel(_ s: String) -> Double? {
            if s.hasSuffix("%") { return Double(s.dropLast()).map { $0 / 100 } }
            return Double(s).map { $0 / 255 }
        }
        guard let r = channel(parts[0]), let g = channel(parts[1]), let b = channel(parts[2]) else { return nil }
        var a = 1.0
        if parts.count == 4 {
            let s = parts[3]
            guard let parsed = s.hasSuffix("%") ? Double(s.dropLast()).map({ $0 / 100 }) : Double(s) else { return nil }
            a = parsed
        }
        return CmsRGBA(r: min(max(r, 0), 1), g: min(max(g, 0), 1), b: min(max(b, 0), 1), a: min(max(a, 0), 1))
    }

    /// Perceived-luminance lightness test (shared by contrastText and the
    /// month calendar's light/dark rendering choice).
    static func isLight(_ color: Color) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return false }
        srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6
    }

    /// Twin of MUI's getContrastText: near-black text on light fills,
    /// white on dark — so an authored light accent stays legible.
    package static func contrastText(on color: Color) -> Color {
        isLight(color) ? Color(white: 0, opacity: 0.87) : .white
    }
}

/// Applies a block's `frame` (BlockFrame): hug/fill/fixed sizing plus
/// padding, background, border and corner radius.
struct CmsBlockFrameModifier: ViewModifier {
    let frame: CmsBlockFrame?
    /// Main axis of the containing stack — fill/fixed act along this axis.
    let axis: Axis
    /// Colour resolver (theme tokens + CSS literals). Defaults to CSS-only.
    var resolve: (String?) -> Color? = { CmsCss.color($0) }
    /// Background fill resolver — `color.gradient` paints the brand
    /// gradient. Defaults to the colour resolver.
    var fill: ((String?) -> AnyShapeStyle?)? = nil
    /// Radius resolver (`radius.*` tokens + CSS lengths). Defaults to CSS-only.
    var radius: (String?) -> CGFloat? = { CmsCss.points($0) }
    /// The shadow for a frame of this colour (`CmsPortalTheme.cardShadow`).
    var shadow: (String?) -> CmsCardShadow? = { _ in nil }
    /// A bleeding block: its corners at the screen's edges square, and its
    /// surface runs under the status bar with the content kept below it.
    @Environment(\.cmsBleed) private var bleed
    @Environment(\.cmsViewportWidth) private var viewportWidth
    @Environment(\.cmsViewportHeight) private var viewportHeight
    /// `overlap`: the frame's own fill grows at the bottom when it has one.
    @Environment(\.cmsOverlap) private var overlap

    @ViewBuilder
    func body(content: Content) -> some View {
        if frame == nil && bleed == nil && overlap == 0 {
            content
        } else {
            framedBody(content)
        }
    }

    private func framedBody(_ content: Content) -> some View {
        var fixedLength: CGFloat? = nil
        if frame?.size == "fixed" {
            fixedLength = CmsCss.points(frame?.fixedValue)
        }
        let fill = frame?.size == "fill"
        let width = CmsCss.points(frame?.width)
        let radius = self.radius(frame?.borderRadius) ?? 0
        let borderWidth = CmsCss.points(frame?.borderWidth) ?? 0
        let borderColor = resolve(frame?.borderColor)
        let background = (self.fill ?? { resolve($0).map { AnyShapeStyle($0) } })(frame?.background)
            ?? AnyShapeStyle(Color.clear)

        let shape = bleed.map { AnyShape($0.shape(radius: radius)) }
            ?? AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // Under the status bar, the room goes to whichever surface draws: the
        // frame's own fill when it has one, else the block's (a card, a calendar).
        let framePaints = frame?.background != nil
        let layeredBackground = CmsCssBackground(frame?.background)
        var inner = bleed
        if framePaints { inner?.underTop = 0 }
        return content
            .environment(\.cmsBleed, inner)
            .environment(\.cmsOverlap, framePaints ? 0 : overlap)
            .padding(CmsCss.insets(frame?.padding, width: viewportWidth, height: viewportHeight) ?? EdgeInsets())
            .padding(.top, framePaints ? bleed?.underTop ?? 0 : 0)
            .padding(.bottom, framePaints ? overlap : 0)
            .frame(
                width: axis == .horizontal ? fixedLength : width,
                height: axis == .vertical ? fixedLength : nil
            )
            .frame(
                maxWidth: (fill && axis == .horizontal) || bleed != nil ? .infinity : nil,
                maxHeight: (fill && axis == .vertical) ? .infinity : nil
            )
            .frame(minHeight: CmsCss.points(frame?.minHeight)
                   ?? CmsCssLength.points(frame?.minHeight, viewport: viewportWidth, viewportHeight: viewportHeight))
            .background {
                // Non-clipping rounded surface when painting a solid/gradient fill so tall
                // blocks never force Core Animation offscreen `roundedClip` passes.
                if framePaints {
                    if let layered = layeredBackground {
                        CmsCssBackgroundView(background: layered, resolve: resolve)
                            .clipShape(shape)
                            .cmsToScreenSides(bleed != nil)
                    } else if radius > 0 || bleed != nil {
                        shape.fill(background).cmsCardShadow(bleed == nil ? shadow(frame?.background) : nil).cmsToScreenSides(bleed != nil)
                    } else {
                        Rectangle().fill(background)
                    }
                }
            }
            .overlay {
                if borderWidth > 0, let borderColor {
                    shape.stroke(borderColor, lineWidth: borderWidth)
                }
            }
            // `align`: a block narrower than its column sits at its centre or end (the web's align-self).
            .frame(maxWidth: Self.alignment(frame?.align) == nil ? nil : .infinity,
                   alignment: Self.alignment(frame?.align) ?? .leading)
            .padding(CmsCss.insets(frame?.margin, width: viewportWidth, height: viewportHeight) ?? EdgeInsets())
    }

    static func alignment(_ align: String?) -> Alignment? {
        switch align {
        case "center": return .center
        case "end", "right", "flex-end": return .trailing
        default: return nil
        }
    }
}

/// A row of nothing but content: each as wide as it wants to be wherever there is room for them all, as in the web's flex
/// row. A stack offers each an equal share first, and so cuts a name in a box beside a short word with room to spare.
struct CmsContentRowLayout<Stack: Layout>: Layout {
    /// An `HStackLayout`.
    let stack: Stack

    static var layoutProperties: LayoutProperties { Stack.layoutProperties }

    func makeCache(subviews: Subviews) -> Stack.Cache { stack.makeCache(subviews: subviews) }
    func updateCache(_ cache: inout Stack.Cache, subviews: Subviews) { stack.updateCache(&cache, subviews: subviews) }
    func spacing(subviews: Subviews, cache: inout Stack.Cache) -> ViewSpacing { stack.spacing(subviews: subviews, cache: &cache) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) -> CGSize {
        stack.sizeThatFits(proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) {
        stack.placeSubviews(in: bounds, proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) -> CGFloat? {
        stack.explicitAlignment(of: guide, in: bounds, proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) -> CGFloat? {
        stack.explicitAlignment(of: guide, in: bounds, proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    /// No width at all where they all fit, so each has its own. Else the width there is, for the stack to share out.
    private func offer(_ proposal: ProposedViewSize, to subviews: Subviews, _ cache: inout Stack.Cache) -> ProposedViewSize {
        guard let width = proposal.width, width.isFinite, width > 0 else { return proposal }
        let own = ProposedViewSize(width: nil, height: proposal.height)
        return stack.sizeThatFits(proposal: own, subviews: subviews, cache: &cache).width <= width + 0.5 ? own : proposal
    }
}

/// A column of nothing but content: each as tall as it wants to be wherever there is room for them all. A row offers its
/// column the very height it asked for, and a stack then shares that out: a list under a heading that wraps was offered half of
/// what was left, less than it needed, so the one line in it that wrapped was cut to "…" and the room for it stayed empty.
struct CmsContentColumnLayout<Stack: Layout>: Layout {
    /// A `VStackLayout`.
    let stack: Stack

    static var layoutProperties: LayoutProperties { Stack.layoutProperties }

    func makeCache(subviews: Subviews) -> Stack.Cache { stack.makeCache(subviews: subviews) }
    func updateCache(_ cache: inout Stack.Cache, subviews: Subviews) { stack.updateCache(&cache, subviews: subviews) }
    func spacing(subviews: Subviews, cache: inout Stack.Cache) -> ViewSpacing { stack.spacing(subviews: subviews, cache: &cache) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) -> CGSize {
        stack.sizeThatFits(proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) {
        stack.placeSubviews(in: bounds, proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) -> CGFloat? {
        stack.explicitAlignment(of: guide, in: bounds, proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Stack.Cache) -> CGFloat? {
        stack.explicitAlignment(of: guide, in: bounds, proposal: offer(proposal, to: subviews, &cache), subviews: subviews, cache: &cache)
    }

    /// No height at all where they all fit, so each has its own. Else the height there is, for the stack to share out: where it
    /// is too little, and where there is more than they need and something in it (a spacer) is there to take the rest.
    private func offer(_ proposal: ProposedViewSize, to subviews: Subviews, _ cache: inout Stack.Cache) -> ProposedViewSize {
        // Nothing and everything are a container asking how far it can bend.
        guard let height = proposal.height, height.isFinite, height > 0 else { return proposal }
        let own = ProposedViewSize(width: proposal.width, height: nil)
        let natural = stack.sizeThatFits(proposal: own, subviews: subviews, cache: &cache).height
        guard natural <= height + 0.5 else { return proposal }
        if height > natural + 0.5 {
            let most = stack.sizeThatFits(proposal: .init(width: proposal.width, height: .infinity), subviews: subviews, cache: &cache).height
            if most > natural + 0.5 { return proposal }
        }
        return own
    }
}

/// Children side by side, wrapping onto the next line when the next one doesn't
/// fit: a CSS flex row with `flex-wrap: wrap`. Each child is offered the whole
/// width, so a line of text keeps one line when it can.
struct CmsFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6
    /// How close they may stand, where that keeps all of them on one line.
    var closest: CGFloat? = nil
    /// Each line in the middle, in place of at the leading side.
    var centred = false

    struct Cache {
        var width: CGFloat = -1
        var rows: [Row] = []
        /// How far apart those on a line stand.
        var gap: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.width = -1
        cache.rows.removeAll(keepingCapacity: true)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let targetWidth = proposal.width ?? .infinity
        let rows: [Row]
        if cache.width == targetWidth, !cache.rows.isEmpty || subviews.isEmpty {
            rows = cache.rows
        } else {
            (rows, cache.gap) = arrange(width: targetWidth, subviews: subviews)
            cache.width = targetWidth
            cache.rows = rows
        }
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let rows: [Row]
        if abs(cache.width - bounds.width) <= 0.5, !cache.rows.isEmpty || subviews.isEmpty {
            rows = cache.rows
        } else {
            (rows, cache.gap) = arrange(width: bounds.width, subviews: subviews)
            cache.width = bounds.width
            cache.rows = rows
        }
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + (centred ? max(0, (bounds.width - row.width) / 2) : 0)
            for (index, size) in row.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + cache.gap
            }
            y += row.height + lineSpacing
        }
    }

    struct Row { var items: [(Int, CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> ([Row], CGFloat) {
        Self.arranged(subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }, within: width, spacing: spacing, closest: closest)
    }

    static func arranged(_ sizes: [CGSize], within width: CGFloat, spacing: CGFloat, closest: CGFloat?) -> (rows: [Row], gap: CGFloat) {
        let usual = rows(sizes, within: width, spacing: spacing)
        guard usual.count > 1, let closest, closest < spacing else { return (usual, spacing) }
        let closer = rows(sizes, within: width, spacing: closest)
        return closer.count == 1 ? (closer, closest) : (usual, spacing)
    }

    private static func rows(_ sizes: [CGSize], within width: CGFloat, spacing: CGFloat) -> [Row] {
        var rows: [Row] = [], row = Row()
        for (index, size) in sizes.enumerated() {
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append((index, size))
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// Applies a container's `frame` (ContainerFrame): padding, background,
/// border, max-width centring (non-full-bleed pages).
struct CmsContainerFrameModifier: ViewModifier {
    let frame: CmsContainerFrame?
    /// Colour resolver (theme tokens + CSS literals). Defaults to CSS-only.
    var resolve: (String?) -> Color? = { CmsCss.color($0) }
    /// Background fill resolver — `color.gradient` paints the brand
    /// gradient. Defaults to the colour resolver.
    var fill: ((String?) -> AnyShapeStyle?)? = nil
    /// Radius resolver (`radius.*` tokens + CSS lengths). Defaults to CSS-only.
    var radius: (String?) -> CGFloat? = { CmsCss.points($0) }
    /// Optional padding override (used by embedded host views whose parent container already pads them).
    var paddingOverride: EdgeInsets? = nil
    @Environment(\.cmsViewportWidth) private var viewportWidth
    @Environment(\.cmsViewportHeight) private var viewportHeight

    func body(content: Content) -> some View {
        let radius = self.radius(frame?.borderRadius) ?? 0
        let borderWidth = CmsCss.points(frame?.borderWidth) ?? 0
        let borderColor = resolve(frame?.borderColor)
        let background = (self.fill ?? { resolve($0).map { AnyShapeStyle($0) } })(frame?.background)
            ?? AnyShapeStyle(Color.clear)

        return content
            .padding(paddingOverride ?? CmsCss.insets(frame?.padding, width: viewportWidth, height: viewportHeight) ?? EdgeInsets())
            .frame(maxWidth: CmsCss.points(frame?.maxWidth))
            .frame(minHeight: CmsCss.points(frame?.minHeight))
            .background(background)
            // Only rounded corners clip: a square container clipping its
            // children cut off a block that bleeds past it (and shadows).
            .modifier(CmsClipWhenRounded(radius: radius))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(borderColor ?? Color.clear, lineWidth: borderWidth)
            )
    }
}

struct CmsClipWhenRounded: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        if radius > 0 {
            // scroll-ok: clips CMS block content when frame sets borderRadius
            content.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
        }
    }
}

extension CmsContainerFrame {
    var stackAxis: Axis { direction == "row" ? .horizontal : .vertical }

    var gapPoints: CGFloat { CmsCss.points(gap) ?? 16 }

    var horizontalAlignment: HorizontalAlignment {
        switch alignItems {
        case "center": return .center
        case "flex-end": return .trailing
        default: return .leading
        }
    }

    var verticalAlignment: VerticalAlignment {
        switch alignItems {
        case "center": return .center
        case "flex-end": return .bottom
        default: return .top
        }
    }
}

/// A CSS `background` with layers, as a site's frame may set it:
/// `linear-gradient(rgba(…), rgba(…)), url('…') center / cover no-repeat`.
/// Layers paint in CSS order: the first on top. Colour-only values stay with the
/// frame's ordinary fill; this handles gradients and pictures.
struct CmsCssBackground: Equatable {
    enum Layer: Equatable {
        /// Stops top to bottom, or along `angle` (CSS degrees).
        case gradient(stops: [String], angle: Double)
        case image(url: String, contain: Bool)
        case colour(String)
    }

    var layers: [Layer]

    /// Nil unless the value has a gradient or a picture.
    init?(_ css: String?) {
        guard let css, css.contains("gradient(") || css.contains("url(") else { return nil }
        layers = Self.split(css, on: ",").compactMap(Self.layer)
        if layers.isEmpty { return nil }
    }

    /// Top-level split, ignoring separators inside parentheses and quotes.
    static func split(_ s: String, on sep: Character) -> [String] {
        var out: [String] = [], cur = "", depth = 0, quote: Character?
        for ch in s {
            if let q = quote { cur.append(ch); if ch == q { quote = nil }; continue }
            if ch == "'" || ch == "\"" { quote = ch; cur.append(ch); continue }
            if ch == "(" { depth += 1 } else if ch == ")" { depth = max(0, depth - 1) }
            if ch == sep && depth == 0 { out.append(cur.trimmingCharacters(in: .whitespaces)); cur = "" } else { cur.append(ch) }
        }
        let last = cur.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { out.append(last) }
        return out
    }

    private static func inner(_ s: String, after prefix: String) -> String? {
        guard let start = s.range(of: prefix) else { return nil }
        var depth = 1, out = ""
        for ch in s[start.upperBound...] {
            if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1; if depth == 0 { return out } }
            out.append(ch)
        }
        return nil
    }

    private static func layer(_ raw: String) -> Layer? {
        if let body = inner(raw, after: "linear-gradient(") {
            var parts = split(body, on: ",")
            var angle = 180.0
            if let first = parts.first {
                if first.hasSuffix("deg"), let a = Double(first.dropLast(3)) { angle = a; parts.removeFirst() }
                else if first.hasPrefix("to ") {
                    let dirs: [String: Double] = ["to top": 0, "to right": 90, "to bottom": 180, "to left": 270]
                    angle = dirs[first] ?? 180
                    parts.removeFirst()
                }
            }
            // A stop's colour, without its position.
            let stops = parts.map { stop -> String in
                if stop.hasPrefix("rgb") || stop.hasPrefix("hsl"), let close = stop.firstIndex(of: ")") { return String(stop[...close]) }
                return String(stop.split(separator: " ").first ?? "")
            }
            return stops.count >= 2 ? .gradient(stops: stops, angle: angle) : nil
        }
        if let body = inner(raw, after: "url(") {
            let url = body.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
            return url.isEmpty ? nil : .image(url: url, contain: raw.contains("contain"))
        }
        return raw.isEmpty ? nil : .colour(raw)
    }
    /// True when the painted surface at the top of a page (status bar region)
    /// is dark enough to require light status-bar content (clock, signal, battery).
    /// Handles solid CSS colors, palette tokens, and top-to-bottom gradient scrims.
    static func isDarkTop(pageFill: String?, topBleedBackground: String?, theme: CmsPortalTheme) -> Bool {
        if let topBleedBackground, !topBleedBackground.trimmingCharacters(in: .whitespaces).isEmpty {
            return isDarkCssTop(topBleedBackground, theme: theme)
        }
        if let pageFill, !pageFill.trimmingCharacters(in: .whitespaces).isEmpty {
            return isDarkCssTop(pageFill, theme: theme)
        }
        if theme.setsPageBackground {
            let c = theme.rgba(role: .background)
            return c.a >= 0.5 && CmsCalendarDecorations.luminance(r: c.r, g: c.g, b: c.b) <= 0.179
        }
        return false
    }

    static func isDarkCssTop(_ css: String, theme: CmsPortalTheme) -> Bool {
        if let bg = CmsCssBackground(css) {
            for layer in bg.layers {
                switch layer {
                case .gradient(let stops, let angle):
                    // For a top-to-bottom (or near-vertical) gradient, inspect the top stop;
                    // for an inverted bottom-to-top gradient (0deg), inspect the last stop.
                    let normalized = ((angle.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
                    let topStop = (normalized <= 45 || normalized >= 315) ? stops.last : stops.first
                    if let topStop, let c = theme.lookup(topStop) ?? CmsCss.rgba(topStop) {
                        return c.a >= 0.35 && CmsCalendarDecorations.luminance(r: c.r, g: c.g, b: c.b) <= 0.179
                    }
                case .colour(let raw):
                    if let c = theme.lookup(raw) ?? CmsCss.rgba(raw) {
                        return c.a >= 0.5 && CmsCalendarDecorations.luminance(r: c.r, g: c.g, b: c.b) <= 0.179
                    }
                case .image:
                    continue
                }
            }
            return false
        }
        guard let c = theme.lookup(css) ?? CmsCss.rgba(css) else { return false }
        return c.a >= 0.5 && CmsCalendarDecorations.luminance(r: c.r, g: c.g, b: c.b) <= 0.179
    }
}

/// Paints a CmsCssBackground: each layer filling the frame, the first on top.
struct CmsCssBackgroundView: View {
    let background: CmsCssBackground
    let resolve: (String?) -> Color?

    var body: some View {
        ZStack {
            ForEach(Array(background.layers.enumerated().reversed()), id: \.offset) { _, layer in
                switch layer {
                case .gradient(let stops, let angle):
                    let points = CmsPortalTheme.gradientPoints(angle: angle)
                    LinearGradient(colors: stops.map { resolve($0) ?? .clear }, startPoint: points.start, endPoint: points.end)
                case .image(let url, let contain):
                    Color.clear.overlay {
                        CmsChainImage(candidates: [.url(url)], fit: contain ? "contain" : "cover", requestSize: 1600)
                    }
                    .clipped()
                case .colour(let value):
                    resolve(value) ?? .clear
                }
            }
        }
        .accessibilityHidden(true)
    }
}
