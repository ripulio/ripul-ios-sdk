import RipulCmsCore
import RipulUI
import SwiftUI

// MARK: - Control styles in a site's theme (chrome-extension/docs/architecture/cmsControlStyles.md)

/// How a site's buttons and fields are drawn, never what they do. The iPhone draws the built-in `ios` by itself, so of a site's own
/// style it reads what is written there, and of that the settings below. One left out, or one nobody can draw, is nil: that is drawn
/// as it always was. The names and the words are the web's (`cmsControlStyles.builtin.json`), and a test holds them to it.
struct CmsControlStyle: Equatable {
    /// What an answer that is pressed stands on: a colour, or iOS's own glass. Before iOS 26 there is none, and it is the colour.
    enum Surface: String, CaseIterable { case fill, glass }

    /// A day, a time or a list of durations such as breaks, side by side with others on a form's row (`form.dateTile`).
    struct Tile: Equatable {
        var surface: Surface?
        var cornerRadius: CGFloat?
        var minHeight: CGFloat?
        /// A colour by its name in the theme, and how much of it there is.
        var fill: String?
        var fillOpacity: Double?
        /// A thin line round it.
        var line: Bool?
        var valueSize: CGFloat?
        var valueWeight: Font.Weight?
    }

    /// A form's Save, and the button that goes on to its next step (`save`).
    struct Save: Equatable {
        var height: CGFloat?
        /// Where it is as wide as the page.
        var wideHeight: CGFloat?
        var minWidth: CGFloat?
        var size: CGFloat?
        var weight: Font.Weight?
    }

    static let builtIns = ["material", "ios"]

    var tile = Tile()
    /// Nil where the site says nothing of it: the system's own button.
    var save: Save?
    /// How thick the lines between a form's rows are, in points (`form.separatorWidth`). Nil: as thin as the screen has.
    var lineWidth: CGFloat?
    /// A choice drawn as a capsule that opens its list, and the form's saved copies beside it (`field.capsule`).
    var capsule: Surface?
    /// The chip with a section's name, pressed to fold the section away (`cards.panels`).
    var panel: Surface?
    /// The round button over a page (`button.floating`): how large it is, how far from the page's edges, and how much higher than that it stands over
    /// an app's tab bar.
    var floatingSize: CGFloat = 56
    var floatingInset: CGFloat = 16
    var floatingLift: CGFloat = 0

    init() {}

    init(_ config: CmsPortalThemeConfig?) {
        guard let name = config?.defaultControlStyle, !Self.builtIns.contains(name), let own = config?.controlStyles?[name] else { return }
        func at(_ path: String) -> CmsJSON? { path.split(separator: ".").reduce(own) { json, key in json?.objectValue?[String(key)] } }
        func number(_ path: String) -> Double? { at(path)?.doubleValue.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
        func surface(_ path: String) -> Surface? { at(path)?.stringValue.flatMap(Surface.init) }
        tile.surface = surface("form.dateTile.surface")
        tile.cornerRadius = number("form.dateTile.cornerRadius").map { CGFloat($0) }
        tile.minHeight = number("form.dateTile.minHeight").map { CGFloat($0) }
        tile.fill = at("form.dateTile.fill.color")?.stringValue
        tile.fillOpacity = number("form.dateTile.fill.opacity").flatMap { $0 <= 1 ? $0 : nil }
        tile.line = at("form.dateTile.line")?.boolValue
        tile.valueSize = number("form.dateTile.value.size").flatMap { CmsLettering.sizes.contains($0) ? CGFloat($0) : nil }
        tile.valueWeight = number("form.dateTile.value.weight").map(CmsTypography.weight(css:))
        capsule = surface("field.capsule.surface")
        panel = surface("cards.panels.surface")
        lineWidth = number("form.separatorWidth").map { CGFloat($0) }
        if let size = number("button.floating.size"), (40...80).contains(size) { floatingSize = CGFloat(size) }
        if let inset = number("button.floating.inset"), inset <= 48 { floatingInset = CGFloat(inset) }
        if let lift = number("button.floating.lift"), lift <= 48 { floatingLift = CGFloat(lift) }
        if at("save")?.objectValue?.isEmpty == false {
            save = Save(height: number("save.height").map { CGFloat($0) }, wideHeight: number("save.wideHeight").map { CGFloat($0) },
                        minWidth: number("save.minWidth").map { CGFloat($0) },
                        size: number("save.size").flatMap { CmsLettering.sizes.contains($0) ? CGFloat($0) : nil },
                        weight: number("save.weight").map(CmsTypography.weight(css:)))
        }
    }
}

// MARK: - What they stand on

/// Glass or a colour, in a shape. Both are always there with one of them clear, so that a site's theme can go from one to the other
/// without what is on it being made again.
private struct CmsControlSurface<Outline: InsettableShape>: ViewModifier {
    let isGlass: Bool
    let shape: Outline
    let fill: AnyShapeStyle
    var line = Color.clear

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            content.background { shape.fill(isGlass ? AnyShapeStyle(.clear) : fill) }
                .overlay { shape.stroke(isGlass ? .clear : line, lineWidth: 0.5) }
                .glassEffect(isGlass ? .regular.interactive() : .identity, in: shape) // scroll-ok: a form has a handful, and none is in a long list
        } else {
            coloured(content)
        }
        #else
        coloured(content)
        #endif
    }

    private func coloured(_ content: Content) -> some View {
        content.background { shape.fill(fill) }.overlay { shape.stroke(line, lineWidth: 0.5) }
    }
}

extension View {
    /// Under a day, a time or breaks on a form's row, as the site's theme has them. `isBare`: it has a look of its own, with nothing under it.
    func cmsTile(_ theme: CmsPortalTheme, isBare: Bool = false) -> some View {
        let style = theme.controls.tile
        let fill = style.fill.flatMap { CmsPaletteRole(rawValue: $0).map(theme.color(role:)) ?? theme.resolve($0) } ?? Color.ripul(system: .secondarySystemGroupedBackground)
        return modifier(CmsControlSurface(
            isGlass: !isBare && style.surface == .glass, shape: theme.tileShape,
            fill: AnyShapeStyle(isBare ? .clear : fill.opacity(style.fillOpacity ?? 1)),
            line: isBare || style.line == false ? .clear : Color.ripul(system: .separator)))
    }

    /// Under a capsule that opens a list: glass, as iOS has such buttons, unless the site's theme has them on a colour.
    func cmsCapsule(_ theme: CmsPortalTheme) -> some View {
        let isGlass = theme.controls.capsule != .fill
        return modifier(CmsControlSurface(isGlass: isGlass, shape: Capsule(), fill: isGlass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(theme.surfaceMuted)))
    }

    /// Under the name of a section that folds. It lies over the edge of its card, whose line would show through glass from before iOS 26.
    func cmsPanelChip(_ theme: CmsPortalTheme) -> some View {
        modifier(CmsControlSurface(isGlass: theme.controls.panel == .glass, shape: Capsule(), fill: AnyShapeStyle(theme.paper),
                                   line: theme.formLine(theme.divider).opacity(0.7)))
    }
}

extension CmsPortalTheme {
    /// The outline of a day, a time or breaks on a form's row.
    var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: controls.tile.cornerRadius ?? 14, style: .continuous) }
}

// MARK: - Save

/// A form's Save or Next in the size the site's own style has for it, filled with the site's colour for it (`form.save`).
private struct CmsSaveButtonStyle: ButtonStyle {
    let theme: CmsPortalTheme
    let isWide: Bool
    let isOff: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let save = theme.controls.save ?? .init()
        configuration.label
            .font(theme.font(near: save.size ?? 17, weight: save.weight ?? .semibold))
            .foregroundStyle(theme.formSaveInk)
            .padding(.horizontal, 22)
            .frame(minWidth: isWide ? nil : save.minWidth, maxWidth: isWide ? .infinity : nil,
                   minHeight: (isWide ? save.wideHeight : save.height) ?? 50)
            .background(theme.fill(.formSave, theme.primary).opacity(isEnabled && !isOff ? 1 : 0.5), in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A button that says itself how it looks while it is off.
struct CmsUndimmedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

extension View {
    /// A form's Save or Next: the system's own prominent button, unless the site has a style of its own for it. `isOff`: it isn't ready,
    /// and looks so, but answers a press by saying what is wanting.
    @ViewBuilder
    func cmsFormButton(_ theme: CmsPortalTheme, isWide: Bool = false, isOff: Bool = false) -> some View {
        if theme.controls.save == nil {
            buttonStyle(.borderedProminent).cmsFormSave(theme).controlSize(.large).opacity(isOff ? 0.5 : 1)
        } else {
            buttonStyle(CmsSaveButtonStyle(theme: theme, isWide: isWide, isOff: isOff))
        }
    }
}

// MARK: - A time, as a small button

/// A day or a time in the small tile (`look: "compact"`): its name, the time, and the day under that. It is one button, so all of it
/// is in the answer's colour, and the arrows that say it opens something have a lane of their own at its end.
struct CmsTimeTileFace: View {
    let theme: CmsPortalTheme
    let name: String
    let value: String
    /// Under a time that has a day.
    var day: String?
    let ink: Color
    var showsArrows = true
    let minimumHeight: CGFloat

    /// What the arrows take of the tile's end.
    private static let lane: CGFloat = 16
    private static let side: CGFloat = 14

    var body: some View {
        let style = theme.controls.tile
        // With a day under it there are three lines on the tile, and less room for each.
        let size = max(12, (style.valueSize ?? 17) - (day == nil ? 0 : 2))
        VStack(spacing: 1) {
            Text(name)
                .font(theme.font(near: 12, weight: .semibold))
                // As wide as its room allows, still over the middle of the time: "wac out at" on the smallest phone.
                .padding(.horizontal, -8)
            Text(value).font(theme.font(near: size, weight: style.valueWeight ?? .semibold).monospacedDigit())
            if let day { Text(day).font(theme.font(near: 12, weight: .regular)).opacity(0.75) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(ink)
        .padding(.leading, Self.side)
        .padding(.trailing, Self.side + (showsArrows ? Self.lane : 0))
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: minimumHeight)
        .overlay(alignment: .trailing) {
            if showsArrows {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                    .foregroundStyle(ink.opacity(0.55))
                    .padding(.trailing, Self.side)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(theme.tileShape)
    }
}

extension CmsPortalTheme {
    /// The site's font at a size of its own, growing with the phone's text size as the nearest of the system's sizes does.
    func font(near size: CGFloat, weight: Font.Weight) -> Font {
        let style = CmsPrimitiveDrawnBody.textStyle(CmsLettering.style(near: size))
        return fontFamily == nil ? .system(style, weight: weight) : font(size: size, weight: weight, relativeTo: style)
    }
}
