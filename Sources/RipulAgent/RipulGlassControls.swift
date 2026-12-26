import SwiftUI
import RipulThemeKit

// MARK: - 5-Role Native Liquid Glass Control Schema (POC)
//
// A unified, reusable iOS 26 Liquid Glass control grammar designed to replace
// ad-hoc flat grey pills, solid accent tab chips, and opaque black docks:
//
// 1. RipulGlassAction / RipulGlassCircleButton  — Neutral interactive glass actions & menus
// 2. RipulGlassSegmentedControl                 — Single unified glass capsule with sliding lens
// 3. RipulGlassToggle                           — Neutral off, subtle translucent tinted glass on
// 4. RipulGlassCommitButton                     — At most ONE primary finish action per screen
// 5. RipulHUDReadout                            — Quiet non-interactive telemetry (never glass/accent)
//
// Every adjacent glass cluster is grouped in `RipulGlassCluster` (GlassEffectContainer on iOS 26+)
// with zero nested glass-inside-glass.

// MARK: - Glass Container & Surface Helpers

/// Groups adjacent glass controls into one iOS 26 `GlassEffectContainer` so neighbouring
/// buttons morph cleanly without redundant backdrop passes.
@available(iOS 16.0, macOS 14.0, *)
package struct RipulGlassCluster<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    package init(spacing: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    package var body: some View {
        #if os(iOS) || os(macOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                HStack(spacing: spacing) {
                    content()
                }
            }
        } else {
            HStack(spacing: spacing) {
                content()
            }
        }
        #else
        HStack(spacing: spacing) {
            content()
        }
        #endif
    }
}

// MARK: - Role 1: Glass Action (Capsule & Uniform Circle)

/// Standard neutral Liquid Glass action button (capsule with icon + label).
@available(iOS 16.0, macOS 14.0, *)
struct RipulGlassActionButton: View {
    let title: String
    let systemImage: String?
    let size: RipulGlassControlSize
    let destructive: Bool
    let liveGlass: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        systemImage: String? = nil,
        size: RipulGlassControlSize = .regular,
        destructive: Bool = false,
        liveGlass: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.size = size
        self.destructive = destructive
        self.liveGlass = liveGlass
        self.action = action
    }

    private var foregroundColor: Color {
        if !isEnabled { return Color.ripul(.textQuaternary) }
        return destructive ? Color.ripul(.danger) : Color.ripul(.text)
    }

    var body: some View {
        Button(action: action) {
            RipulGlassActionLabel(
                title: title,
                systemImage: systemImage,
                size: size,
                foreground: foregroundColor
            )
            .ripulGlassCapsule(interactive: isEnabled, liveGlass: liveGlass)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Reusable label geometry for both `RipulGlassActionButton` and `Menu` labels inside glass rails.
@available(iOS 16.0, macOS 14.0, *)
struct RipulGlassActionLabel: View {
    let title: String
    let systemImage: String?
    let trailingSystemImage: String?
    let size: RipulGlassControlSize
    let foreground: Color

    init(
        title: String,
        systemImage: String? = nil,
        trailingSystemImage: String? = nil,
        size: RipulGlassControlSize = .regular,
        foreground: Color = Color.ripul(.text)
    ) {
        self.title = title
        self.systemImage = systemImage
        self.trailingSystemImage = trailingSystemImage
        self.size = size
        self.foreground = foreground
    }

    var body: some View {
        HStack(spacing: size == .inline ? 4 : 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.ripulIcon(size: size.iconSize, weight: .semibold))
            }
            Text(title)
                .font(size.labelFont(weight: .semibold))
                .fixedSize(horizontal: true, vertical: false)
            if let trailingSystemImage {
                Image(systemName: trailingSystemImage)
                    .font(.ripulIcon(size: max(9, size.iconSize - 4), weight: .semibold))
                    .foregroundStyle(Color.ripul(.textSecondary))
            }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, size.horizontalPadding)
        .frame(height: size.height)
        .contentShape(Capsule())
    }
}

/// Uniform circular Liquid Glass icon button (44×44 regular, 36×36 compact, 30×30 inline).
@available(iOS 16.0, macOS 14.0, *)
struct RipulGlassCircleButton: View {
    let systemImage: String
    let label: String
    let size: RipulGlassControlSize
    let destructive: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    init(
        systemImage: String,
        label: String,
        size: RipulGlassControlSize = .regular,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.label = label
        self.size = size
        self.destructive = destructive
        self.action = action
    }

    private var foregroundColor: Color {
        if !isEnabled { return Color.ripul(.textQuaternary) }
        return destructive ? Color.ripul(.danger) : Color.ripul(.text)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.ripulIcon(size: size.iconSize + 1, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(width: size.height, height: size.height)
                .contentShape(Circle())
                .ripulGlassCircle(interactive: isEnabled)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Role 2: Glass Segmented Control (Single Unified Capsule + Translucent Lens)

// MARK: - Role 3: Glass Toggle (Neutral Off, Translucent Tinted Glass On)

/// Stateful on/off toggle in Liquid Glass. Neutral glass when off; subtle translucent accent-tinted
/// glass when on — never a heavy opaque solid pill.
@available(iOS 16.0, macOS 14.0, *)
struct RipulGlassToggleButton: View {
    let title: String
    let systemImage: String?
    let isOn: Bool
    let size: RipulGlassControlSize
    let action: () -> Void

    init(
        _ title: String,
        systemImage: String? = nil,
        isOn: Bool,
        size: RipulGlassControlSize = .regular,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isOn = isOn
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            RipulGlassActionLabel(
                title: title,
                systemImage: systemImage,
                size: size,
                foreground: isOn ? Color.accentColor : Color.ripul(.text)
            )
            .ripulGlassCapsule(
                interactive: true,
                tint: isOn ? Color.accentColor.opacity(0.20) : nil
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Role 4: Glass Prominent Commit (Single Primary Action per Screen)

/// Primary confirmation/commit action (`.ripulGlassProminentButtonStyle()` on iOS 26+).
/// Reserved for at most ONE finish action per screen (e.g. "Attach" in Markup).
@available(iOS 16.0, macOS 14.0, *)
struct RipulGlassCommitButton: View {
    let title: String
    let systemImage: String?
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            Button(action: action) {
                labelContent
            }
            .ripulGlassProminentButtonStyle()
        } else {
            Button(action: action) {
                labelContent
            }
            .ripulProminentButtonStyle()
        }
    }

    private var labelContent: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.ripulIcon(size: 13, weight: .semibold))
            }
            Text(title)
                .font(.ripul(.subheadline, weight: .semibold))
        }
    }
}

// MARK: - Role 5: Passive HUD Readout (Quiet, Non-Interactive Telemetry)

/// Non-interactive numeric or status telemetry (e.g. `2 of 3`, `X 593 px · Y 0 px`, `99.96% changed`).
/// Deliberately NOT glass and NOT accent-filled so it never masquerades as a tappable control.
@available(iOS 16.0, macOS 14.0, *)
struct RipulHUDReadout: View {
    enum Surface {
        /// Plain secondary text for navigation bars and bottom rails.
        case plain
        /// Subtle translucent backing for readouts sitting directly over media.
        case overMedia
    }

    let text: String
    let surface: Surface

    init(_ text: String, surface: Surface = .plain) {
        self.text = text
        self.surface = surface
    }

    var body: some View {
        switch surface {
        case .plain:
            Text(text)
                .font(.ripul(.caption, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.ripul(.textSecondary))
                .lineLimit(1)
        case .overMedia:
            Text(text)
                .font(.ripul(.caption2, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.ripul(system: .white).opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.ripul(system: .black).opacity(0.52))
                )
        }
    }
}
