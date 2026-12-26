import SwiftUI
import RipulThemeKit

/// Optical size scale shared across toolbars, floating editor rails, and inline headers.
@available(iOS 16.0, macOS 14.0, *)
package enum RipulGlassControlSize {
    /// Full 44pt toolbar height matching native iOS 26 navigation glass capsules & circles.
    case regular
    /// 36pt height for tighter secondary rails and small-width fallback layouts.
    case compact
    /// 30pt height for inline message chrome (e.g. chat image header bar).
    case inline

    package var height: CGFloat {
        switch self {
        case .regular: return 42
        case .compact: return 36
        case .inline: return 30
        }
    }

    package var horizontalPadding: CGFloat {
        switch self {
        case .regular: return 12
        case .compact: return 10
        case .inline: return 10
        }
    }

    package var iconSize: CGFloat {
        switch self {
        case .regular: return 15
        case .compact: return 13
        case .inline: return 12
        }
    }

    package func labelFont(weight: Font.Weight) -> Font {
        switch self {
        case .regular: return .ripul(.subheadline, weight: weight)
        case .compact: return .ripul(.caption, weight: weight)
        case .inline: return .ripul(.caption2, weight: weight)
        }
    }

    var segmentInset: CGFloat {
        switch self {
        case .regular: return 4
        case .compact: return 3
        case .inline: return 3
        }
    }
}

/// Applies native interactive Liquid Glass (capsule or circle) with an ultra-thin material
/// fallback on earlier OS versions, respecting `DebugGlass`.
@available(iOS 16.0, macOS 14.0, *)
package struct RipulGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    package let shape: S
    package let interactive: Bool
    package let tint: Color?
    package let liveGlass: Bool

    package func body(content: Content) -> some View {
        if liveGlass, #available(iOS 26.0, macOS 26.0, *) {
            let base: Glass = tint.map { .regular.tint($0) } ?? .regular
            let resolved: Glass = interactive ? base.interactive() : base
            content.ripulGlassEffect(resolved, in: shape, site: "button")
        } else {
            content
                .background {
                    shape.fill(Color.ripul(.text).opacity(0.08))
                    if let tint {
                        shape.fill(tint)
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.ripul(.text).opacity(0.12), lineWidth: 0.5)
                }
        }
    }

    package init(shape: S, interactive: Bool, tint: Color?, liveGlass: Bool) {
        self.shape = shape
        self.interactive = interactive
        self.tint = tint
        self.liveGlass = liveGlass
    }
}

@available(iOS 16.0, macOS 14.0, *)
extension View {
    package func ripulGlassCapsule(interactive: Bool = true, tint: Color? = nil, liveGlass: Bool = true) -> some View {
        modifier(RipulGlassSurfaceModifier(shape: Capsule(), interactive: interactive, tint: tint, liveGlass: liveGlass))
    }

    package func ripulGlassCircle(interactive: Bool = true, tint: Color? = nil, liveGlass: Bool = true) -> some View {
        modifier(RipulGlassSurfaceModifier(shape: Circle(), interactive: interactive, tint: tint, liveGlass: liveGlass))
    }
}

/// Mutually exclusive peer mode/tool switcher rendered inside ONE unified Liquid Glass capsule
/// with a smooth sliding translucent lens on the active option (zero solid-accent pill rows,
/// zero nested glass-inside-glass, full VoiceOver & XCTest identifier support per option).
@available(iOS 16.0, macOS 14.0, *)
package struct RipulGlassSegmentedControl<Option: Hashable>: View {
    package struct Segment {
        let option: Option
        let title: String?
        let systemImage: String?
        let accessibilityLabel: String
        let accessibilityIdentifier: String?

        package init(option: Option, title: String?, systemImage: String?, accessibilityLabel: String, accessibilityIdentifier: String?) {
            (self.option, self.title, self.systemImage) = (option, title, systemImage)
            (self.accessibilityLabel, self.accessibilityIdentifier) = (accessibilityLabel, accessibilityIdentifier)
        }
    }

    @Binding var selection: Option
    let segments: [Segment]
    let size: RipulGlassControlSize
    let equalWidth: Bool
    let liveGlass: Bool
    let denseLabels: Bool

    @Namespace private var lensNamespace

    package init(
        selection: Binding<Option>,
        segments: [Segment],
        size: RipulGlassControlSize = .regular,
        equalWidth: Bool = false,
        liveGlass: Bool = true,
        denseLabels: Bool = false
    ) {
        self._selection = selection
        self.segments = segments
        self.size = size
        self.equalWidth = equalWidth
        self.liveGlass = liveGlass
        self.denseLabels = denseLabels
    }

    private var innerHeight: CGFloat {
        size.height - (size.segmentInset * 2)
    }

    private var segmentHorizontalPad: CGFloat {
        if denseLabels { return 8 }
        switch size {
        case .regular: return 11
        case .compact: return 9
        case .inline: return 8
        }
    }

    private func segmentFont(isSelected: Bool) -> Font {
        let weight: Font.Weight = isSelected ? .semibold : .medium
        return denseLabels ? .ripul(.caption, weight: weight) : size.labelFont(weight: weight)
    }

    package var body: some View {
        HStack(spacing: 2) {
            ForEach(segments, id: \.option) { seg in
                let isSelected = selection == seg.option
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        selection = seg.option
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let systemImage = seg.systemImage {
                            Image(systemName: systemImage)
                                .font(.ripulIcon(size: size.iconSize - 1, weight: isSelected ? .semibold : .medium))
                        }
                        if let title = seg.title {
                            Text(title)
                                .font(segmentFont(isSelected: isSelected))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.ripul(.text) : Color.ripul(.textSecondary))
                    .padding(.horizontal, seg.title == nil ? 0 : segmentHorizontalPad)
                    .frame(
                        minWidth: seg.title == nil ? innerHeight + 4 : nil,
                        maxWidth: equalWidth ? .infinity : nil,
                        minHeight: innerHeight,
                        maxHeight: innerHeight
                    )
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.ripul(.text).opacity(0.15))
                                .overlay {
                                    Capsule()
                                        .strokeBorder(Color.ripul(system: .white).opacity(0.22), lineWidth: 0.5)
                                }
                                .matchedGeometryEffect(id: "ripul-glass-segment-lens", in: lensNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(seg.accessibilityLabel)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .modifier(OptionalAccessibilityIdentifier(id: seg.accessibilityIdentifier))
            }
        }
        .padding(size.segmentInset)
        .frame(height: size.height)
        .ripulGlassCapsule(interactive: false, liveGlass: liveGlass)
    }
}

private struct OptionalAccessibilityIdentifier: ViewModifier {
    let id: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let id {
            content.accessibilityIdentifier(id)
        } else {
            content
        }
    }
}
