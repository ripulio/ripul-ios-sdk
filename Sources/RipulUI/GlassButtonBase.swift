import SwiftUI

/// A slide-in side-panel glass surface (sidebar / drawer). Liquid Glass on
/// 26+, `.ultraThinMaterial` fallback below. Rounds only the interior-facing
/// corners (`roundTrailing` = a left-edge drawer, whose open side faces
/// trailing) so the panel reads as a native sidebar flush to the screen edge.
@available(iOS 15.0, macOS 13.0, *)
public struct GlassSidebarPanelModifier: ViewModifier {
    public var roundTrailing: Bool
    public var radius: CGFloat

    public init(roundTrailing: Bool, radius: CGFloat = 32) {
        self.roundTrailing = roundTrailing
        self.radius = radius
    }

    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            let shape = interiorShape()
            content.ripulGlassEffect(.regular, in: shape, site: "button").clipShape(shape)
        } else {
            // A thin material takes on the colour behind it, and the words on it go with a strong one. Clipped as the glass is: a list
            // draws on into the safe area, below the panel's own edge.
            content.clipShape(interiorShape()).background(.thickMaterial, in: interiorShape())
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            let shape = interiorShape()
            content.ripulGlassEffect(.regular, in: shape, site: "button").clipShape(shape)
        } else {
            content.background(.ultraThinMaterial)
        }
        #endif
    }

    @available(iOS 16.0, macOS 13.0, *)
    private func interiorShape() -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: roundTrailing ? 0 : radius,
            bottomLeadingRadius: roundTrailing ? 0 : radius,
            bottomTrailingRadius: roundTrailing ? radius : 0,
            topTrailingRadius: roundTrailing ? radius : 0,
            style: .continuous
        )
    }
}

/// A selected-row glass lozenge (WAC RecordMenu pattern): a Liquid Glass
/// capsule behind the active row — glass-on-glass depth, lightly tinted so the
/// selection reads. `.ultraThinMaterial` + tint fallback below 26.
@available(iOS 15.0, macOS 13.0, *)
public struct GlassLozengeModifier: ViewModifier {
    /// Nil: clear glass, for a row on a panel that is glass already.
    public var tint: Color?
    public init(tint: Color?) { self.tint = tint }

    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.ripulGlassEffect(.regular.tint(tint?.opacity(0.35)), in: .capsule, site: "button")
        } else {
            content.background(tint.map { AnyShapeStyle($0.opacity(0.16)) } ?? AnyShapeStyle(.thinMaterial), in: Capsule())
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            content.ripulGlassEffect(.regular.tint(tint?.opacity(0.35)), in: .capsule, site: "button")
        } else {
            content.background(tint.map { AnyShapeStyle($0.opacity(0.16)) } ?? AnyShapeStyle(.thinMaterial), in: Capsule())
        }
        #endif
    }
}
