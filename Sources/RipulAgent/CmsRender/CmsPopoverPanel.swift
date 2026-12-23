import SwiftUI

/// Settings shared by CMS panels that open from a control. Each host supplies
/// its existing defaults, so a site can change either option independently.
public struct CmsPopoverOptions: Codable, Equatable {
    public enum Style: String, Codable { case glass, material }
    public enum Motion: String, Codable { case grow, fade, none }

    public var style: Style?
    public var animation: Motion?

    public init(style: Style? = nil, animation: Motion? = nil) {
        self.style = style
        self.animation = animation
    }

    // A new or unrecognised appearance must never prevent form decoding.
    init(_ value: CmsJSON?) {
        let config = value?.objectValue
        style = config?.string("style").flatMap(Style.init(rawValue:))
        animation = config?.string("animation").flatMap(Motion.init(rawValue:))
    }

    public init(from decoder: Decoder) throws {
        self.init(try CmsJSON(from: decoder))
    }

    func motion(default fallback: Motion, reduceMotion: Bool) -> Motion {
        let choice = animation ?? fallback
        return reduceMotion && choice == .grow ? .fade : choice
    }
}

/// The caller owns the panel's content, size and dismissal rules. Both rects
/// are relative to the same overlay. Changes to the contents never replay the
/// opening transition or reset a draft.
struct CmsPopoverPanel<PanelContent: View>: View {
    let source: CGRect
    let frame: CGRect
    let radius: CGFloat
    let options: CmsPopoverOptions
    let defaultStyle: CmsPopoverOptions.Style
    let defaultAnimation: CmsPopoverOptions.Motion
    var measured = true
    var canDismiss: () -> Bool = { true }
    let dismiss: () -> Void
    @ViewBuilder let panel: (@escaping () -> Void) -> PanelContent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var expanded = false
    @State private var closing = false

    private var motion: CmsPopoverOptions.Motion {
        options.motion(default: defaultAnimation, reduceMotion: reduceMotion)
    }

    var body: some View {
        let visible = expanded || motion == .none
        let collapsed = !visible && motion == .grow
        let rect = collapsed ? source : frame
        ZStack(alignment: .topLeading) {
            Color.black.opacity(visible ? 0.18 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)
            panel(close)
                .frame(width: frame.width, height: frame.height)
                .modifier(Surface(radius: radius, style: options.style ?? defaultStyle, opaque: reduceTransparency))
                .scaleEffect(collapsed ? 0.1 : 1)
                .opacity(visible ? 1 : 0)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(visible && !closing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAction(.escape) { close() }
        .onChange(of: measured, initial: true) { _, ready in
            guard ready, !expanded, !closing else { return }
            switch motion {
            case .grow:
                withAnimation(.spring(duration: 0.42, bounce: 0.18)) { expanded = true }
            case .fade:
                withAnimation(.easeIn(duration: 0.1)) { expanded = true }
            case .none:
                expanded = true
            }
        }
    }

    private func close() {
        guard !closing, canDismiss() else { return }
        closing = true
        guard motion != .none else { dismiss(); return }
        withAnimation(.easeIn(duration: motion == .fade ? 0.1 : 0.22), completionCriteria: .removed) {
            expanded = false
        } completion: { dismiss() }
    }

    private struct Surface: ViewModifier {
        let radius: CGFloat
        let style: CmsPopoverOptions.Style
        let opaque: Bool

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if opaque {
                content.clipShape(shape).background(.background, in: shape)
            } else if #available(iOS 26.0, macOS 26.0, *), style == .glass {
                content.clipShape(shape).glassEffect(.regular, in: shape)
            } else {
                content.clipShape(shape).background(.regularMaterial, in: shape)
            }
        }
    }
}
