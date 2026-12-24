import SwiftUI

/// A circular floating button that uses Liquid Glass on iOS 26+ and ultraThinMaterial on older versions.
@available(iOS 15.0, macOS 13.0, *)
public struct GlassButton: View {
    public let icon: String
    public var glassStyle: String?
    public let action: () -> Void

    public init(icon: String, glassStyle: String? = "clear", action: @escaping () -> Void) {
        self.icon = icon
        self.glassStyle = glassStyle
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.ripulIcon(size: 18, weight: .semibold))
                .foregroundStyle(.ripul(.text))
                .frame(width: 44, height: 44)
                .modifier(GlassCircleModifier(glassStyle: glassStyle))
        }
    }
}

private struct RipulGlassFrostKey: EnvironmentKey {
    static let defaultValue = 0.0
}

extension EnvironmentValues {
    /// How frosted clear glass circles here are (`ComposerFrost`). `GlassTopBar` sets it for its
    /// buttons, a screen's own among them; everywhere else they are bare glass.
    var ripulGlassFrost: Double {
        get { self[RipulGlassFrostKey.self] }
        set { self[RipulGlassFrostKey.self] = newValue }
    }
}

@available(iOS 15.0, macOS 13.0, *)
public struct GlassCircleModifier: ViewModifier {
    public var glassStyle: String?
    @Environment(\.ripulGlassFrost) private var barFrost

    public init(glassStyle: String? = nil) {
        self.glassStyle = glassStyle
    }

    public func body(content: Content) -> some View {
        let shaped = content.contentShape(Circle())
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if glassStyle == "identity" {
                shaped
            } else if glassStyle == "filled" || glassStyle == "filledMain" {
                // The circle's shape without glass: no backdrop to capture as content moves
                // under it (`NativeChatPerformance.composerFilledButtons`), drawn in the
                // composer's button look (`ComposerButtonLook`).
                shaped.background(ComposerButtonBacking(shape: Circle(), main: glassStyle == "filledMain"))
            } else {
                let frost = glassStyle == "regular" ? 0 : barFrost
                let style: Glass = glassStyle == "regular" || frost > 0 ? .regular : .clear
                shaped
                    .background { ComposerFrost.card(frost, in: Circle()) }
                    .ripulGlassEffect(style, in: .circle, site: "button")
            }
        } else {
            shaped
                .background(.ultraThinMaterial, in: Circle())
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            if glassStyle == "identity" {
                shaped
            } else {
                let style: Glass = glassStyle == "regular" ? .regular : .clear
                shaped
                    .ripulGlassEffect(style, in: .circle, site: "button")
            }
        } else {
            shaped
                .background(.ultraThinMaterial, in: Circle())
        }
        #endif
    }
}

/// Applies `.glassEffectID` on iOS 26+ so glass shapes inside a
/// `GlassEffectContainer` can morph between states. No-op on older versions.
@available(iOS 15.0, macOS 13.0, *)
public struct GlassEffectIDModifier: ViewModifier {
    public let id: String
    public let namespace: Namespace.ID

    public init(id: String, namespace: Namespace.ID) {
        self.id = id
        self.namespace = namespace
    }

    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
        #endif
    }
}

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
    public var tint: Color
    public init(tint: Color) { self.tint = tint }

    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.ripulGlassEffect(.regular.tint(tint.opacity(0.35)), in: .capsule, site: "button")
        } else {
            content.background(tint.opacity(0.16), in: Capsule())
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            content.ripulGlassEffect(.regular.tint(tint.opacity(0.35)), in: .capsule, site: "button")
        } else {
            content.background(tint.opacity(0.16), in: Capsule())
        }
        #endif
    }
}

/// A glass background for a pill whose content can grow TALL.
///
/// `Capsule` derives its corner radius from the height, so a pill that grows
/// into a card balloons into an oval whose corners eat the content. A fixed
/// radius keeps the corner geometry constant while the frame animates — and,
/// because both states are then the same `Shape` type, the glass shape
/// interpolates instead of snapping between two unrelated geometries.
///
/// The style is a parameter because the two endpoints want different ones:
/// `.circular` at r = height/2 IS a capsule (so a contracted pill is
/// geometrically unchanged), while an expanded panel wants `.continuous` at
/// the system panel radius, like every other panel in the app.
@available(iOS 15.0, macOS 13.0, *)
public struct GlassGrowablePillModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let style: RoundedCornerStyle

    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .circular) {
        self.cornerRadius = cornerRadius
        self.style = style
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: style)
        let shaped = content.contentShape(shape)
        #if os(iOS)
        if #available(iOS 26.0, *) {
            shaped
                .background(.clear)
                .ripulGlassEffect(.regular, in: shape, site: "button")
        } else {
            shaped
                .background(.ultraThinMaterial, in: shape)
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            shaped
                .background(.clear)
                .ripulGlassEffect(.regular, in: shape, site: "button")
        } else {
            shaped
                .background(.ultraThinMaterial, in: shape)
        }
        #endif
    }
}

/// A capsule-shaped glass background modifier.
@available(iOS 15.0, macOS 13.0, *)
public struct GlassPillModifier: ViewModifier {
    public var glassStyle: String?

    public init(glassStyle: String? = "regular") {
        self.glassStyle = glassStyle
    }

    public func body(content: Content) -> some View {
        let shaped = content.contentShape(Capsule())
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if glassStyle == "identity" {
                shaped
            } else if glassStyle == "filled" {
                shaped.background(ComposerButtonBacking(shape: Capsule()))
            } else {
                let style: Glass = glassStyle == "clear" ? .clear : .regular
                shaped
                    .background(.clear)
                    .ripulGlassEffect(style, in: .capsule, site: "button")
            }
        } else {
            shaped
                .background(.ultraThinMaterial, in: Capsule())
        }
        #elseif os(macOS)
        if #available(macOS 26.0, *) {
            let style: Glass = glassStyle == "clear" ? .clear : .regular
            shaped
                .background(.clear)
                .ripulGlassEffect(style, in: .capsule, site: "button")
        } else {
            shaped
                .background(.ultraThinMaterial, in: Capsule())
        }
        #endif
    }
}
