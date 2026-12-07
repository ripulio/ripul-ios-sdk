import SwiftUI

#if os(iOS)

/// How a screen lays out what it lists, as a file browser offers its views (Peter, 26 November 2026: "a toggle between
/// list, small thumbnail, and large thumbnail"): rows, small pictures two across on a phone (`grid`, the name the
/// Artefacts screen first kept), or large pictures one across. The Artefacts screen and the Projects screen each keep
/// their own per device (`artefacts.layout`, `projects.layout`).
public enum RipulCollectionLayout: String, CaseIterable, Sendable {
    case list, grid, large

    public var title: String {
        switch self {
        case .list: "List"
        case .grid: "Small Thumbnails"
        case .large: "Large Thumbnails"
        }
    }

    public var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        case .large: "rectangle.grid.1x2"
        }
    }

    /// Pictures, in either size.
    public var showsPictures: Bool { self != .list }

    /// The narrowest a picture's card may be, so as many fit across as can: small ones two across on a phone and from
    /// 220 points in a wide window, large ones one across on a phone and from 420 points.
    public func cardMinimumWidth(wide: Bool) -> CGFloat {
        self == .large ? (wide ? 420 : 300) : (wide ? 220 : 150)
    }

    /// The room between cards: across, then down.
    public func cardSpacing(wide: Bool) -> (across: CGFloat, down: CGFloat) {
        (wide ? 18 : 14, self == .large ? 22 : 16)
    }

    /// A card's picture, width over height: portrait on a phone (the top of a page, which is what identifies it),
    /// landscape in a wide window. Every card's, so a picture taken for one screen fits another.
    public static func pictureAspect(wide: Bool) -> CGFloat { wide ? 1.6 : 390.0 / 448.0 }
}

/// The view switcher, as a file browser offers its views: a list, small thumbnails or large ones, the one in use ticked.
/// Its button shows the view in use: a glass disc in a screen's top bar, as its other buttons are, or, inside a page (a
/// project's Artefacts tab), a small label naming the view, a finger's height to press.
public struct RipulCollectionLayoutMenu: View {
    @Binding var layout: RipulCollectionLayout
    let compact: Bool
    let identifier: String

    /// `identifier` names the button for tests and agents, such as "Artefacts.layout".
    public init(layout: Binding<RipulCollectionLayout>, compact: Bool = false, identifier: String) {
        _layout = layout
        self.compact = compact
        self.identifier = identifier
    }

    public var body: some View {
        RipulMenu { MenuIcons {
            RipulMenuPicker("View", selection: Binding(get: { layout }, set: { choice in withAnimation(.snappy) { layout = choice } })) {
                ForEach(RipulCollectionLayout.allCases, id: \.self) { choice in
                    Label(choice.title, systemImage: choice.symbol).tag(choice)
                }
            }
        }} label: {
            if compact {
                Label(layout.title, systemImage: layout.symbol)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.tint)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            } else {
                Image(systemName: layout.symbol)
                    .font(.ripulIcon(size: 18, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .frame(width: 44, height: 44)
                    .modifier(GlassCircleModifier(glassStyle: "clear"))
            }
        }
        .accessibilityLabel("View")
        .accessibilityValue(layout.title)
        .uiKitIdentifier(identifier)
    }
}
#endif

public extension View {
    /// Suppresses iOS 26+ automatic scroll-edge blur backdrops under custom top/bottom bars.
    @ViewBuilder
    func ripulHideScrollEdgeEffects() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
